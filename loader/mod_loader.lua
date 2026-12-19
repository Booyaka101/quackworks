--[[ QuackWorks Mod Loader
  Minimal, fault-isolated, save-game-safe mod loader for CorsixTH v0.70.3 (Lua 5.5).

  Discovers mods in %APPDATA%\CorsixTH\Mods\<id>\ (with mod.lua manifest),
  persists enable/disable state in %APPDATA%\CorsixTH\mods_enabled.lua,
  and exposes the global `ModLoader` API.
--]]

local lfs = require("lfs")
local pathsep = package.config:sub(1, 1)

strict_declare_global "ModLoader"
ModLoader = {}

-- Cohesive CorsixTH-harmonized UI theme palette shared across Quick-Bar, dialogs, and dock cards
ModLoader.THEME = {
  bg          = { red = 154, green = 146, blue = 198 }, -- Colours.PanelDefault
  header      = { red = 174, green = 166, blue = 218 }, -- Colours.Title
  panel       = { red = 134, green = 126, blue = 178 }, -- Colours.Caption
  row         = { red = 144, green = 136, blue = 188 }, -- Standard list/card row
  row_alt     = { red = 133, green = 128, blue = 183 }, -- Alternating row / hover
  inset       = { red = 118, green = 110, blue = 162 }, -- Recessed content well / bar backing
  btn         = { red = 154, green = 146, blue = 198 }, -- Raised bevel button
  btn_primary = { red = 98,  green = 158, blue = 118 }, -- Primary action button
  ok          = { red = 94,  green = 164, blue = 112 }, -- Active / healthy / ON
  warn        = { red = 204, green = 152, blue = 68  }, -- Warning / amber / gold
  danger      = { red = 198, green = 84,  blue = 90  }, -- Alert / critical / error
  neutral     = { red = 127, green = 123, blue = 149 }, -- Muted / OFF / Colours.Disabled
  accent      = { red = 104, green = 148, blue = 192 }, -- Selected / QuackWorks badge accent
  close_btn   = { red = 186, green = 96,  blue = 102 }, -- Compact close button
}

-- Internal state (module-local: never serialized into CorsixTH savegames)
local bootstrapped = false
local user_data_dir = nil
local mods_dir = nil
local mod_data_dir = nil
local enabled_state_path = nil

local discovered_mods = {}       -- ordered array of mod records
local mods_by_id = {}            -- [id] -> mod record
local enabled_map = {}           -- [id] -> boolean (persisted in mods_enabled.lua)
local current_loading_mod = nil  -- id of mod currently executing its entry file
local mod_file_cache = {}        -- ["modId::relPath"] -> packed return values

local event_listeners = {}       -- [eventName] -> array of { fn, mod_id, active }
local registered_hotkeys = {}    -- array of { key, mods, label, fn, ingame_only, mod_id, active }
local registered_menu_actions = {} -- array of { label, fn, check, condition, mod_id, active }
local dock_specs = {}            -- array of registered dock card specs
local active_docks = {}          -- array of { spec, host, card, ui, last_hx, last_hy, last_hw, last_hh }
local dismissed_hosts = setmetatable({}, { __mode = "k" }) -- [host] -> { [spec] = true }
local live_win_scratch = {}      -- reused lookup table (zero per-tick allocs)
local dock_closing_internally = false
local reconciling_docks = false
local dock_tick_counter = 0

local hud_pills = {}             -- array of registered HUD Quick-Bar pill specs
local hud_pills_sorted = {}      -- cached sorted active pills
local hud_pills_dirty = true
local hud_bar_enabled = true     -- persisted in ModData\loader\settings.lua
local hud_bar_expanded = false   -- persisted in ModData\loader\settings.lua (default collapsed/minimal)
local dock_cards_enabled = true  -- persisted in ModData\loader\settings.lua
local hud_bar_settings_loaded = false
local hud_tick_counter = 0

local world_canvas_layers = {}   -- array of { mod_id, id, order, draw, visible_in_fullscreen, active }
local world_canvas_sorted = {}   -- cached sorted active canvas layers
local world_canvas_dirty = true

local map_overlays = {}          -- array of registered floor heatmap specs
local map_overlays_sorted = {}   -- cached sorted active floor overlays
local map_overlays_dirty = true
local active_overlay_id = nil    -- currently selected overlay id (or nil = OFF)
local overlay_pause_tokens = {}  -- [token] -> true (e.g. blueprint stamp/move active)
local overlay_painted_cells = {} -- [key] -> { x, y } painted by loader on layer 4
local overlay_painted_map = nil  -- Map instance that holds overlay_painted_cells
local overlay_was_paused = false
local overlay_tick_counter = 0

local game_modes = {}            -- array of registered Total-Conversion Game Mode specs
local game_modes_sorted = {}     -- cached sorted active modes
local game_modes_dirty = true
local active_game_mode = nil     -- active mode id, or nil for Classic Theme Hospital
local pending_game_mode = nil    -- queued mode id for next App:_loadLevel launch
local pending_game_mode_set = false
local last_active_game_mode_before_exit = nil
local gamemode_snapshots = {}    -- ["levelKey|hospital@year:month:day:hour"] -> mode_id | "classic"
local gamemode_snapshot_order = {}
local gamemode_store_loaded = false
local MAX_GAMEMODE_SNAPSHOTS = 40

local last_exited_world = nil    -- guards against duplicate world_exited fires for the same world
local last_window_focused = nil  -- guards against duplicate window_focus fires
local fallback_clipboard = nil   -- in-memory fallback for clipboard helpers

local MAX_SERIALIZE_DEPTH = 64
local MAX_CLIPBOARD_BYTES = 65536

--------------------------------------------------------------------------------
-- Path & Filesystem Helpers
--------------------------------------------------------------------------------

local function ensureTrailingSep(path)
  if not path or path == "" then return "" end
  if path:sub(-1) ~= pathsep and path:sub(-1) ~= "/" then
    return path .. pathsep
  end
  return path
end

local function stripTrailingSep(path)
  if not path then return "" end
  return (path:gsub("[/\\]+$", ""))
end

local function ensureDir(path)
  path = stripTrailingSep(path)
  if path == "" then return false end
  if lfs.attributes(path, "mode") == "directory" then
    return true
  end
  local parent = path:match("^(.*)[/\\][^/\\]+$")
  if parent and parent ~= path then
    ensureDir(parent)
  end
  local ok = lfs.mkdir(path)
  if ok then return true end
  return lfs.attributes(path, "mode") == "directory"
end

local function resolveUserDataDir()
  if user_data_dir then
    return user_data_dir
  end

  local dir = nil
  local app = rawget(_G, "TheApp")
  if app and type(app.getConfigPath) == "function" then
    local conf_path = app:getConfigPath()
    if type(conf_path) == "string" and conf_path ~= "" then
      dir = conf_path:match("^(.-)[^/\\]*$")
    end
  end

  if not dir or dir == "" then
    local ok, cf = pcall(corsixth.require, "config_finder")
    if ok and type(cf) == "table" and type(cf.config_filename) == "string" then
      dir = cf.config_filename:match("^(.-)[^/\\]*$")
    end
  end

  if not dir or dir == "" then
    local appdata = os.getenv("AppData") or os.getenv("APPDATA")
    if appdata and appdata ~= "" then
      dir = ensureTrailingSep(appdata) .. "CorsixTH" .. pathsep
    else
      dir = "." .. pathsep
    end
  end

  user_data_dir = ensureTrailingSep(dir)
  mods_dir = user_data_dir .. "Mods" .. pathsep
  mod_data_dir = user_data_dir .. "ModData" .. pathsep
  enabled_state_path = user_data_dir .. "mods_enabled.lua"

  ensureDir(user_data_dir)
  ensureDir(mods_dir)
  ensureDir(mod_data_dir)
  return user_data_dir
end

local function sanitizeId(id)
  if type(id) ~= "string" then
    error("modId must be a string", 2)
  end
  if id == "" or id:find("..", 1, true) or id:find("/", 1, true) or id:find("\\", 1, true) then
    error("Invalid modId: " .. tostring(id), 2)
  end
  return id
end

local function sanitizeFilename(filename)
  filename = filename or "data.lua"
  if type(filename) ~= "string" or filename == "" then
    error("filename must be a non-empty string", 2)
  end
  if filename:find("..", 1, true) or filename:find("/", 1, true) or filename:find("\\", 1, true) then
    error("Invalid filename (must not contain path separators): " .. tostring(filename), 2)
  end
  return filename
end

--------------------------------------------------------------------------------
-- Logging & Safe Serialization
--------------------------------------------------------------------------------

function ModLoader.log(modId, msg)
  local prefix = modId and ("[Mod:" .. tostring(modId) .. "] ") or "[ModLoader] "
  print(prefix .. tostring(msg))
end

local function recordModError(modId, context, err)
  local text = tostring(err)
  ModLoader.log(modId, "ERROR (" .. tostring(context) .. "): " .. text)
  if modId and mods_by_id[modId] then
    local rec = mods_by_id[modId]
    if not rec.error then
      rec.error = context .. ": " .. text
    end
    rec.last_error = context .. ": " .. text
  end
end

local function isValidIdentifier(s)
  return type(s) == "string" and s:match("^[A-Za-z_][A-Za-z0-9_]*$") ~= nil
end

local LUA_KEYWORDS = {
  ["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true,
  ["elseif"] = true, ["end"] = true, ["false"] = true, ["for"] = true,
  ["function"] = true, ["goto"] = true, ["if"] = true, ["in"] = true,
  ["local"] = true, ["nil"] = true, ["not"] = true, ["or"] = true,
  ["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
  ["until"] = true, ["while"] = true,
}

local function isFiniteNumber(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function serializeValue(val, indent, seen, depth)
  depth = depth or 0
  local t = type(val)
  if t == "nil" then
    return "nil"
  elseif t == "boolean" then
    return val and "true" or "false"
  elseif t == "number" then
    if not isFiniteNumber(val) then
      return "0"
    end
    return tostring(val)
  elseif t == "string" then
    return string.format("%q", val)
  elseif t == "table" then
    if depth >= MAX_SERIALIZE_DEPTH then
      return "{} --[[max_depth]]"
    end
    if seen[val] then
      return "nil --[[cycle]]"
    end
    seen[val] = true

    local next_indent = indent .. "  "
    local next_depth = depth + 1
    local parts = {}

    -- Contiguous 1..k array part only (prevents sparse-array index shifting!)
    local array_keys = {}
    local idx = 1
    while val[idx] ~= nil do
      local elem = val[idx]
      local et = type(elem)
      if et == "boolean" or et == "number" or et == "string" or et == "table" then
        array_keys[idx] = true
        parts[#parts + 1] = next_indent .. serializeValue(elem, next_indent, seen, next_depth) .. ","
        idx = idx + 1
      else
        break
      end
    end

    -- Hash & non-contiguous numeric keys sorted deterministically
    local keys = {}
    for k in pairs(val) do
      if not array_keys[k] then
        local kt = type(k)
        if kt == "string" or kt == "boolean" or (kt == "number" and isFiniteNumber(k)) then
          keys[#keys + 1] = k
        end
      end
    end
    table.sort(keys, function(a, b)
      local ta, tb = type(a), type(b)
      if ta ~= tb then return ta < tb end
      if ta == "boolean" then return (a and 1 or 0) < (b and 1 or 0) end
      return a < b
    end)

    for _, k in ipairs(keys) do
      local v = val[k]
      if v ~= nil then
        local vt = type(v)
        if vt == "boolean" or vt == "number" or vt == "string" or vt == "table" then
          local key_str
          if isValidIdentifier(k) and not LUA_KEYWORDS[k] then
            key_str = k
          else
            key_str = "[" .. serializeValue(k, next_indent, seen, next_depth) .. "]"
          end
          parts[#parts + 1] = next_indent .. key_str .. " = " .. serializeValue(v, next_indent, seen, next_depth) .. ","
        end
      end
    end

    seen[val] = nil
    if #parts == 0 then
      return "{}"
    end
    return "{\n" .. table.concat(parts, "\n") .. "\n" .. indent .. "}"
  else
    return "nil"
  end
end

local function compileSandboxedLua(content, chunkname)
  if content:sub(1, 3) == "\239\187\191" then
    content = content:sub(4)
  end
  if _VERSION == "Lua 5.1" then
    local chunk, err = loadstring(content, chunkname)
    if chunk then
      setfenv(chunk, {})
    end
    return chunk, err
  else
    return load(content, chunkname, "t", {})
  end
end

local function writeFileRaw(path, content)
  local f, err = io.open(path, "wb")
  if not f then
    return nil, err
  end
  local ok, write_err = f:write(content)
  f:close()
  if not ok then
    return nil, write_err
  end
  return true
end

local function writeLuaTableFile(filepath, tbl)
  local body = "return " .. serializeValue(tbl, "", {}, 0) .. "\n"

  -- Verify serialized Lua compiles cleanly before touching disk
  local check_chunk, check_err = compileSandboxedLua(body, "@verify")
  if not check_chunk then
    return nil, "Serialization produced invalid Lua: " .. tostring(check_err)
  end

  local tmp_path = filepath .. ".tmp"
  local bak_path = filepath .. ".bak"

  local ok_tmp, tmp_err = writeFileRaw(tmp_path, body)
  if not ok_tmp then
    -- Fallback to direct write if .tmp cannot be created
    return writeFileRaw(filepath, body)
  end

  -- Preserve previous existing file as .bak before replacing
  local prev = io.open(filepath, "rb")
  if prev then
    local prev_content = prev:read("*a")
    prev:close()
    if prev_content and prev_content ~= "" then
      writeFileRaw(bak_path, prev_content)
    end
  end

  -- Atomic-ish replace on Windows (os.rename fails if target exists)
  os.remove(filepath)
  local ok, rename_err = os.rename(tmp_path, filepath)
  if not ok then
    local ok_direct, direct_err = writeFileRaw(filepath, body)
    os.remove(tmp_path)
    if not ok_direct then
      return nil, rename_err or direct_err
    end
  end
  return true
end

local function loadSingleLuaDataFile(filepath)
  local f = io.open(filepath, "rb")
  if not f then
    return nil, nil, false -- missing
  end
  local content = f:read("*a")
  f:close()
  if not content or content == "" then
    return nil, "empty file", true
  end

  local chunk, load_err = compileSandboxedLua(content, "@" .. filepath)
  if not chunk then
    return nil, load_err, true
  end

  local ok, result = pcall(chunk)
  if not ok then
    return nil, result, true
  end
  if type(result) ~= "table" then
    return nil, "data file did not return a table", true
  end
  return result, nil, true
end

local function loadLuaDataFile(filepath, allow_bak_recovery)
  local res, err, existed = loadSingleLuaDataFile(filepath)
  if res ~= nil then
    return res
  end

  -- If primary file was missing or corrupt, try recovering from .bak if allowed
  if allow_bak_recovery ~= false then
    local bak_path = filepath .. ".bak"
    local bak_res, _, bak_existed = loadSingleLuaDataFile(bak_path)
    if bak_res ~= nil then
      ModLoader.log(nil, "Recovered corrupt/missing data file from backup: " .. tostring(bak_path))
      return bak_res
    end
    if not existed and not bak_existed then
      return nil
    end
  elseif not existed then
    return nil
  end

  return nil, err
end

--------------------------------------------------------------------------------
-- Public Data Storage API
--------------------------------------------------------------------------------

function ModLoader.getUserDataDir()
  return resolveUserDataDir()
end

function ModLoader.getModsDir()
  resolveUserDataDir()
  return mods_dir
end

function ModLoader.getModDir(modId)
  resolveUserDataDir()
  modId = sanitizeId(modId)
  if mods_by_id[modId] then
    return mods_by_id[modId].dir
  end
  return mods_dir .. modId .. pathsep
end

function ModLoader.getModDataDir(modId)
  resolveUserDataDir()
  modId = sanitizeId(modId)
  local dir = mod_data_dir .. modId .. pathsep
  ensureDir(dir)
  return dir
end

function ModLoader.saveData(modId, tbl, filename)
  local dir = ModLoader.getModDataDir(modId)
  filename = sanitizeFilename(filename)
  if type(tbl) ~= "table" then
    return nil, "saveData expects a table"
  end
  return writeLuaTableFile(dir .. filename, tbl)
end

function ModLoader.loadData(modId, filename)
  local dir = ModLoader.getModDataDir(modId)
  filename = sanitizeFilename(filename)
  return loadLuaDataFile(dir .. filename)
end

function ModLoader.listDataFiles(modId)
  local dir = ModLoader.getModDataDir(modId)
  local files = {}
  local ok, iter, state = pcall(lfs.dir, stripTrailingSep(dir))
  if not ok then
    return files
  end
  for entry in iter, state do
    if entry ~= "." and entry ~= ".." and not entry:match("%.tmp$") and not entry:match("%.bak$") then
      local mode = lfs.attributes(dir .. entry, "mode")
      if mode == "file" then
        files[#files + 1] = entry
      end
    end
  end
  table.sort(files)
  return files
end

function ModLoader.deleteData(modId, filename)
  local dir = ModLoader.getModDataDir(modId)
  filename = sanitizeFilename(filename)
  os.remove(dir .. filename .. ".bak")
  return os.remove(dir .. filename)
end

--------------------------------------------------------------------------------
-- Shared String Unwrap & Context Helpers
--------------------------------------------------------------------------------

--! Safely converts a CorsixTH TH.stringProxy userdata (or plain value) to a Lua string.
function ModLoader.unwrapString(val, fallback)
  if val == nil then
    return fallback or ""
  end
  local t = type(val)
  if t == "string" then
    return val
  end
  if t == "userdata" then
    local ok_th, TH = pcall(require, "TH")
    if ok_th and type(TH) == "table" and TH.stringProxy and type(TH.stringProxy._unwrap) == "function" then
      local ok, unwrapped = pcall(TH.stringProxy._unwrap, val)
      if ok and type(unwrapped) == "string" then
        return unwrapped
      end
    end
    local s = tostring(val)
    local extracted = s:match("Current value:(.*)$")
    if extracted then
      return extracted
    end
    return fallback or s
  end
  if t == "number" or t == "boolean" then
    return tostring(val)
  end
  return fallback or tostring(val)
end

--! Returns true when CorsixTH is currently running the Map Editor.
function ModLoader.isMapEditor(ui)
  local app = rawget(_G, "TheApp")
  local target_ui = ui or (app and app.ui)
  if target_ui and target_ui.map_editor then
    return true
  end
  if app and app.map and app.map.level_number == "MAP EDITOR" then
    return true
  end
  return false
end

--! Sanitizes a string (or TH.stringProxy userdata) so every character renders
--! cleanly in CorsixTH's bitmap Font01V (no #, ^, |, /, [, ], \, <, >, ~, or non-ASCII).
function ModLoader.sanitizeFont01V(str)
  local s = ModLoader.unwrapString(str, "")
  if s == "" then return "" end
  s = s:gsub("#(%d)", "No. %1")
  s = s:gsub("#", "")
  s = s:gsub("%^", "")
  s = s:gsub("%-%>", " to ")
  s = s:gsub("<=", "max ")
  s = s:gsub(">=", "min ")
  s = s:gsub("<", "under ")
  s = s:gsub(">", "over ")
  s = s:gsub(" / ", " - ")
  s = s:gsub("/", "-")
  s = s:gsub("|", "-")
  s = s:gsub("\\", "-")
  s = s:gsub("%[", "(")
  s = s:gsub("%]", ")")
  s = s:gsub("~", "about ")
  -- Strip control chars (preserve \n) and non-ASCII bytes
  s = s:gsub("[\0-\9\11-\31\127-\255]", "")
  return s
end

--! Formats a numeric cash amount cleanly as "$1,234" or "-$1,234".
function ModLoader.formatMoney(amount)
  local n = tonumber(amount)
  if not n or not isFiniteNumber(n) then
    return "$0"
  end
  local neg = n < 0
  if neg then n = -n end
  local rounded = math.floor(n + 0.5)
  local formatted = tostring(rounded)
  while true do
    local updated, k = formatted:gsub("^(%d+)(%d%d%d)", "%1,%2")
    formatted = updated
    if k == 0 then break end
  end
  return (neg and "-$" or "$") .. formatted
end

--------------------------------------------------------------------------------
-- Clipboard Helpers (100% pure-Lua & GUI-safe: zero os.execute / io.popen!)
--------------------------------------------------------------------------------

local function getSdlClipboardFns()
  local ok, sdl = pcall(require, "sdl")
  if not ok or type(sdl) ~= "table" then
    return nil, nil
  end
  local get_fn = sdl.getClipboardText or (sdl.wm and sdl.wm.getClipboardText)
  local set_fn = sdl.setClipboardText or (sdl.wm and sdl.wm.setClipboardText)
  return (type(get_fn) == "function" and get_fn or nil),
         (type(set_fn) == "function" and set_fn or nil)
end

--! Returns the path to the pure-Lua clipboard mirror file (%APPDATA%\CorsixTH\clipboard.txt).
function ModLoader.getClipboardPath()
  return resolveUserDataDir() .. "clipboard.txt"
end

--! Copies plain text to native SDL clipboard (if present) and mirrors it safely
--! to session memory + %APPDATA%\CorsixTH\clipboard.txt (never spawns processes).
function ModLoader.setClipboardText(str)
  if type(str) ~= "string" then
    return false, "expected string"
  end
  -- Strip NUL bytes and enforce a safe size ceiling
  str = str:gsub("%z", "")
  if #str > MAX_CLIPBOARD_BYTES then
    str = str:sub(1, MAX_CLIPBOARD_BYTES)
  end
  fallback_clipboard = str

  local _, sdl_set = getSdlClipboardFns()
  if sdl_set then
    local ok, res = pcall(sdl_set, str)
    if ok and res ~= false then
      pcall(writeFileRaw, ModLoader.getClipboardPath(), str)
      return true
    end
  end

  local ok_w, err_w = writeFileRaw(ModLoader.getClipboardPath(), str)
  if ok_w then
    return true
  end
  return false, "clipboard file write failed (cached in session): " .. tostring(err_w)
end

--! Reads plain text from native SDL clipboard (if present), or %APPDATA%\CorsixTH\clipboard.txt,
--! falling back to session memory. Never spawns external processes.
function ModLoader.getClipboardText()
  local sdl_get = getSdlClipboardFns()
  if sdl_get then
    local ok, text = pcall(sdl_get)
    if ok and type(text) == "string" and text ~= "" then
      if #text > MAX_CLIPBOARD_BYTES then
        text = text:sub(1, MAX_CLIPBOARD_BYTES)
      end
      return text
    end
  end

  local clip_path = ModLoader.getClipboardPath()
  local f = io.open(clip_path, "rb")
  if f then
    local text = f:read(MAX_CLIPBOARD_BYTES)
    f:close()
    if type(text) == "string" and text ~= "" then
      -- Strip UTF-8 BOM (if edited in Notepad) and trailing newline
      if text:sub(1, 3) == "\239\187\191" then
        text = text:sub(4)
      end
      text = text:gsub("\r?\n$", "")
      if text ~= "" then
        fallback_clipboard = text
        return text
      end
    end
  end

  if type(fallback_clipboard) == "string" and fallback_clipboard ~= "" then
    return fallback_clipboard
  end
  return nil
end

--------------------------------------------------------------------------------
-- Multi-file Mod Loader Helper
--------------------------------------------------------------------------------

function ModLoader.requireModFile(modId, relPath)
  modId = sanitizeId(modId)
  if type(relPath) ~= "string" or relPath == "" or relPath:find("..", 1, true) then
    error("Invalid relative mod file path: " .. tostring(relPath), 2)
  end
  local norm = relPath:gsub("[/\\]+", pathsep)
  local cache_key = modId .. "::" .. norm
  local cached = mod_file_cache[cache_key]
  if cached then
    return unpack(cached, 1, cached.n)
  end

  local full_path = ModLoader.getModDir(modId) .. norm
  local chunk, err = loadfile(full_path)
  if not chunk then
    error("Failed to compile mod file '" .. full_path .. "': " .. tostring(err), 2)
  end

  local prev_mod = current_loading_mod
  current_loading_mod = modId
  local results = table.pack(chunk())
  current_loading_mod = prev_mod

  mod_file_cache[cache_key] = results
  return unpack(results, 1, results.n)
end

--------------------------------------------------------------------------------
-- Event Bus
--------------------------------------------------------------------------------

function ModLoader.on(event, fn, modId)
  assert(type(event) == "string", "ModLoader.on: event must be a string")
  assert(type(fn) == "function", "ModLoader.on: fn must be a function")
  local list = event_listeners[event]
  if not list then
    list = {}
    event_listeners[event] = list
  end
  local entry = {
    fn = fn,
    mod_id = modId or current_loading_mod,
    active = true,
  }
  list[#list + 1] = entry
  return function()
    entry.active = false
  end
end

local function emitEvent(event, a, b, c, d, e)
  local list = event_listeners[event]
  if not list then
    return false
  end
  local n = #list
  if n == 0 then
    return false
  end
  local consumed = false
  for i = 1, n do
    local entry = list[i]
    if entry.active then
      local ok, res = xpcall(entry.fn, debug.traceback, a, b, c, d, e)
      if not ok then
        recordModError(entry.mod_id, "event:" .. event, res)
      elseif res == true then
        consumed = true
      end
    end
  end
  return consumed
end

--! Public fault-isolated cross-mod event emitter (e.g. ModLoader.emit("floating_text", payload)).
function ModLoader.emit(event, ...)
  if type(event) ~= "string" or event == "" then
    return false
  end
  local list = event_listeners[event]
  if not list then return false end
  local n = #list
  if n == 0 then return false end
  local consumed = false
  for i = 1, n do
    local entry = list[i]
    if entry.active then
      local ok, res = xpcall(entry.fn, debug.traceback, ...)
      if not ok then
        recordModError(entry.mod_id, "event:" .. event, res)
      elseif res == true then
        consumed = true
      end
    end
  end
  return consumed
end

--------------------------------------------------------------------------------
-- Fault-Isolated Method Wrapping
--------------------------------------------------------------------------------

local function syncAppEventHandlers(orig, replacement)
  local app = rawget(_G, "TheApp")
  if not app or type(app.eventHandlers) ~= "table" then
    return
  end
  for evt, handler in pairs(app.eventHandlers) do
    if handler == orig then
      app.eventHandlers[evt] = replacement
    end
  end
end

function ModLoader.wrapMethod(cls, methodName, wrapperFn, modId)
  assert(type(cls) == "table", "ModLoader.wrapMethod: cls must be a table")
  assert(type(methodName) == "string", "ModLoader.wrapMethod: methodName must be a string")
  assert(type(wrapperFn) == "function", "ModLoader.wrapMethod: wrapperFn must be a function")

  local owner_mod = modId or current_loading_mod
  local orig = cls[methodName]
  assert(type(orig) == "function",
    "ModLoader.wrapMethod: method '" .. methodName .. "' not found on class")

  local active = true

  local function wrapped(self, ...)
    if not active then
      return orig(self, ...)
    end
    local orig_entered = false
    local orig_results = nil

    local function origProxy(...)
      orig_entered = true
      orig_results = table.pack(orig(...))
      return unpack(orig_results, 1, orig_results.n)
    end

    local results = table.pack(xpcall(wrapperFn, debug.traceback, origProxy, self, ...))
    if results[1] then
      return unpack(results, 2, results.n)
    end

    recordModError(owner_mod, "wrap:" .. tostring(methodName), results[2])
    if orig_entered then
      if orig_results then
        return unpack(orig_results, 1, orig_results.n)
      end
      -- orig was already entered and threw mid-call; do not double-invoke side effects
      return nil
    end
    return orig(self, ...)
  end

  cls[methodName] = wrapped
  if cls == rawget(_G, "App") then
    syncAppEventHandlers(orig, wrapped)
  end

  return function()
    active = false
    if cls[methodName] == wrapped then
      cls[methodName] = orig
      if cls == rawget(_G, "App") then
        syncAppEventHandlers(wrapped, orig)
      end
    end
  end
end

--------------------------------------------------------------------------------
-- Hotkey Registry
--------------------------------------------------------------------------------

local MODIFIER_ALIASES = {
  ["ctrl"] = "ctrl",
  ["control"] = "ctrl",
  ["lctrl"] = "ctrl",
  ["rctrl"] = "ctrl",
  ["left ctrl"] = "ctrl",
  ["right ctrl"] = "ctrl",
  ["shift"] = "shift",
  ["lshift"] = "shift",
  ["rshift"] = "shift",
  ["left shift"] = "shift",
  ["right shift"] = "shift",
  ["alt"] = "alt",
  ["lalt"] = "alt",
  ["ralt"] = "alt",
  ["left alt"] = "alt",
  ["right alt"] = "alt",
  ["altgr"] = "alt",
  ["gui"] = "gui",
  ["lgui"] = "gui",
  ["rgui"] = "gui",
  ["meta"] = "gui",
  ["super"] = "gui",
  ["cmd"] = "gui",
}

local IGNORED_MODIFIERS = {
  ["numlockactive"] = true,
  ["numlock"] = true,
  ["capslock"] = true,
  ["caps"] = true,
  ["scrolllock"] = true,
  ["mode"] = true,
}

local function normalizeModifiers(mods)
  local set = {}
  if type(mods) ~= "table" then
    return set
  end
  local function addMod(name)
    local low = name:lower()
    if IGNORED_MODIFIERS[low] then
      return
    end
    local canonical = MODIFIER_ALIASES[low] or low
    set[canonical] = true
  end
  for k, v in pairs(mods) do
    if type(k) == "number" and type(v) == "string" then
      addMod(v)
    elseif type(k) == "string" and v then
      addMod(k)
    end
  end
  return set
end

local function modifiersMatch(a, b)
  for k, v in pairs(a) do
    if v and not b[k] then return false end
  end
  for k, v in pairs(b) do
    if v and not a[k] then return false end
  end
  return true
end

function ModLoader.registerHotkey(key, mods, label, fn, opts)
  assert(type(key) == "string" and key ~= "", "ModLoader.registerHotkey: key must be a non-empty string")
  assert(type(fn) == "function", "ModLoader.registerHotkey: fn must be a function")
  opts = opts or {}
  local entry = {
    key = key:lower(),
    mods = normalizeModifiers(mods),
    label = tostring(label or key),
    fn = fn,
    ingame_only = (opts.ingame_only ~= false),
    mod_id = opts.mod_id or current_loading_mod,
    active = true,
  }
  registered_hotkeys[#registered_hotkeys + 1] = entry
  return function()
    entry.active = false
  end
end

function ModLoader.getModHotkeys(modId)
  local list = {}
  for _, hk in ipairs(registered_hotkeys) do
    if hk.active and hk.mod_id == modId then
      list[#list + 1] = hk
    end
  end
  return list
end

--------------------------------------------------------------------------------
-- Menu Action Registry
--------------------------------------------------------------------------------

local function appendActionToMenu(menu, action)
  local label = "  " .. action.label .. "  "
  if action.check then
    local initial = false
    if type(action.condition) == "function" then
      local ok, res = pcall(action.condition)
      if ok then initial = not not res end
    end
    menu:appendCheckItem(label, initial, function(item)
      local app = rawget(_G, "TheApp")
      local ok, err = xpcall(action.fn, debug.traceback, app and app.ui, app, item.checked)
      if not ok then
        recordModError(action.mod_id, "menu:" .. action.label, err)
      end
    end, nil, action.condition and function()
      local ok, res = pcall(action.condition)
      return ok and not not res
    end or nil)
  else
    menu:appendItem(label, function()
      local app = rawget(_G, "TheApp")
      local ok, err = xpcall(action.fn, debug.traceback, app and app.ui, app)
      if not ok then
        recordModError(action.mod_id, "menu:" .. action.label, err)
      end
    end)
  end
end

function ModLoader.addMenuAction(label, fn, opts)
  assert(type(label) == "string" and label ~= "", "ModLoader.addMenuAction: label must be a string")
  assert(type(fn) == "function", "ModLoader.addMenuAction: fn must be a function")
  opts = opts or {}
  local entry = {
    label = label,
    fn = fn,
    check = not not opts.check,
    condition = opts.condition,
    mod_id = opts.mod_id or current_loading_mod,
    active = true,
  }
  registered_menu_actions[#registered_menu_actions + 1] = entry

  -- If an in-game menu bar is already live, append immediately
  local app = rawget(_G, "TheApp")
  local menu_bar = app and app.ui and app.ui.menu_bar
  if menu_bar and menu_bar._modloader_mods_menu then
    appendActionToMenu(menu_bar._modloader_mods_menu, entry)
  end

  return function()
    entry.active = false
  end
end

--------------------------------------------------------------------------------
-- Save-Safe Window & Notification Helpers
--------------------------------------------------------------------------------

function ModLoader.openWindow(ui, window)
  assert(ui and window, "ModLoader.openWindow: requires (ui, window)")
  window.mod_transient = true
  ui:addWindow(window)
  return window
end

function ModLoader.notify(ui, text)
  text = tostring(text or "")
  if text == "" then return end
  if ui and ui.adviser and type(ui.adviser.say) == "function" then
    local ok = pcall(ui.adviser.say, ui.adviser, { text = text }, false, true)
    if ok then return end
  end
  ModLoader.log(nil, text)
end

local function closeTransientModWindows(ui)
  if not ui or not ui.windows then return end
  -- Snapshot list since :close() mutates ui.windows
  local to_close = {}
  for _, win in ipairs(ui.windows) do
    if win and win.mod_transient then
      to_close[#to_close + 1] = win
    end
  end
  for i = #to_close, 1, -1 do
    pcall(to_close[i].close, to_close[i])
  end
end

--------------------------------------------------------------------------------
-- HUD Safe-Area Helpers
--------------------------------------------------------------------------------

--! Returns logical Y below UICorsixQuickBar if visible (bar.y + bar.height + 10), else 26.
function ModLoader.getHudSafeTopY(ui)
  local app = rawget(_G, "TheApp")
  local target_ui = ui or (app and app.ui)
  if target_ui and type(target_ui.getWindow) == "function" then
    local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
    local bar = UICorsixQuickBar and target_ui:getWindow(UICorsixQuickBar)
    if bar and not bar.closed and bar.visible ~= false then
      return (bar.y or 22) + (bar.height or 26) + 10
    end
  end
  return 26
end

--! Returns logical Y below UIRushHud if open and visible on right edge (hud.y + hud.height + 14), else 26.
function ModLoader.getRightHudSafeTopY(ui)
  local app = rawget(_G, "TheApp")
  local target_ui = ui or (app and app.ui)
  if target_ui and type(target_ui.getWindow) == "function" then
    local UIRushHud = rawget(_G, "UIRushHud")
    local hud = UIRushHud and target_ui:getWindow(UIRushHud)
    if hud and not hud.closed and hud.visible ~= false then
      return (hud.y or 22) + (hud.height or 90) + 14
    end
  end
  return 26
end

--------------------------------------------------------------------------------
-- Shared Dock Manager (ModLoader.attachDockCard)
--------------------------------------------------------------------------------

local function getLogicalViewport()
  local app = rawget(_G, "TheApp")
  local cfg = app and app.config
  local s = (cfg and cfg.ui_scale) or 1
  local sw = (cfg and cfg.width) and math.floor(cfg.width / s) or 640
  local sh = (cfg and cfg.height) and math.floor(cfg.height / s) or 480
  return sw, sh, s
end

local function positionDockCard(rec)
  local host = rec.host
  local card = rec.card
  local spec = rec.spec
  if not host or not card then return end

  local sw, sh = getLogicalViewport()
  local hx = host.x or 0
  local hy = host.y or 0
  local hw = host.width or 0
  local hh = host.height or 0
  local cw = card.width or 180
  local ch = card.height or 160

  local border_pad = (host.border_sprites and 9 or 0) + (card.border_sprites and 9 or 0)
  local gap = spec.gap or 8
  local margin = 8

  local right_x = hx + hw + border_pad + gap
  local left_x = hx - cw - border_pad - gap

  local fits_right = (right_x >= margin) and (right_x + cw <= sw - margin)
  local fits_left = (left_x >= margin) and (left_x + cw <= sw - margin)

  local cx
  if spec.side == "left" then
    if fits_left then
      cx = left_x
    elseif fits_right then
      cx = right_x
    else
      cx = math.max(margin, math.min(sw - cw - margin, left_x))
    end
  else
    if fits_right then
      cx = right_x
    elseif fits_left then
      cx = left_x
    else
      cx = math.max(margin, math.min(sw - cw - margin, right_x))
    end
  end

  local cy = hy + (spec.y_offset or 0)
  local top_bound = 26

  -- Respect visible UICorsixQuickBar horizontal span [bar.x, bar.x + bar.width + 12]
  local ui = rec.ui
  if ui and type(ui.getWindow) == "function" then
    local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
    local bar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
    if bar and not bar.closed and bar.visible ~= false then
      local bx = bar.x or 8
      local br = bx + (bar.width or 0) + 12
      if cx < br and (cx + cw) > bx then
        local safe_top = ModLoader.getHudSafeTopY(ui)
        if safe_top > top_bound then
          top_bound = safe_top
        end
      end
    end

    -- Respect visible UIRushHud on the right edge
    local UIRushHud = rawget(_G, "UIRushHud")
    local rush = UIRushHud and ui:getWindow(UIRushHud)
    if rush and not rush.closed and rush.visible ~= false then
      local rx = (rush.x or (sw - 310)) - 12
      local rr = (rush.x or sw) + (rush.width or 310) + 8
      if (cx + cw) > rx and cx < rr then
        local right_safe_top = ModLoader.getRightHudSafeTopY(ui)
        if right_safe_top > top_bound then
          top_bound = right_safe_top
        end
      end
    end
  end

  local bottom_bound = sh - ch - 56
  if bottom_bound < top_bound then
    bottom_bound = math.max(margin, sh - ch - margin)
    if bottom_bound < top_bound then
      top_bound = bottom_bound
    end
  end
  if cy < top_bound then cy = top_bound end
  if cy > bottom_bound then cy = bottom_bound end

  card:setPosition(cx, cy)
  rec.last_hx = hx
  rec.last_hy = hy
  rec.last_hw = hw
  rec.last_hh = hh
end

local function repositionAllActiveDocks()
  for i = 1, #active_docks do
    local rec = active_docks[i]
    if rec and rec.host and not rec.host.closed and rec.card and not rec.card.closed then
      positionDockCard(rec)
    end
  end
end

function ModLoader.repositionDockCards()
  repositionAllActiveDocks()
end

local function closeDockRecord(idx)
  local rec = active_docks[idx]
  table.remove(active_docks, idx)
  if rec and rec.card and not rec.card.closed then
    dock_closing_internally = true
    pcall(rec.card.close, rec.card)
    dock_closing_internally = false
  end
end

local function closeAllDockCards()
  for i = #active_docks, 1, -1 do
    closeDockRecord(i)
  end
end

local function closeDocksForHost(host_win)
  if not host_win then return end
  for i = #active_docks, 1, -1 do
    if active_docks[i].host == host_win then
      closeDockRecord(i)
    end
  end
end

local function findActiveDock(spec, host)
  for i = 1, #active_docks do
    local rec = active_docks[i]
    if rec.spec == spec and rec.host == host then
      return rec, i
    end
  end
  return nil, nil
end

local function reconcileDocks(ui, force_sync)
  if reconciling_docks then return end
  local app = rawget(_G, "TheApp")
  if not ui or not app or not app.world or ModLoader.isMapEditor(ui) or not ModLoader.isDockCardsEnabled() then
    if #active_docks > 0 then
      closeAllDockCards()
    end
    return
  end

  reconciling_docks = true

  -- Populate reusable live-window lookup set (zero per-tick table allocations)
  for k in pairs(live_win_scratch) do
    live_win_scratch[k] = nil
  end
  local wins = ui.windows
  if wins then
    for i = 1, #wins do
      live_win_scratch[wins[i]] = true
    end
  end

  local sw = getLogicalViewport()
  local UIFullscreen = rawget(_G, "UIFullscreen")

  -- 1. Validate & sync existing docked cards
  for i = #active_docks, 1, -1 do
    local rec = active_docks[i]
    local host = rec.host
    local card = rec.card
    local spec = rec.spec

    local host_gone = (not spec.active) or (rec.ui ~= ui) or (not host) or host.closed or (not live_win_scratch[host])
    if host_gone then
      closeDockRecord(i)
    elseif (not card) or card.closed or (not live_win_scratch[card]) then
      -- Card was closed independently while host remains open: remember dismissal
      local d = dismissed_hosts[host]
      if not d then
        d = {}
        dismissed_hosts[host] = d
      end
      d[spec] = true
      table.remove(active_docks, i)
    else
      local still_ok = true
      local min_sw = spec.min_screen_width
      if min_sw == nil then
        min_sw = (UIFullscreen and class.is(host, UIFullscreen)) and 840 or 0
      end
      if sw < min_sw then
        still_ok = false
      elseif type(spec.can_dock) == "function" then
        local ok, res = xpcall(spec.can_dock, debug.traceback, host, ui)
        if not ok then
          recordModError(spec.mod_id, "dock:can_dock:" .. spec.host_class, res)
          still_ok = false
        elseif not res then
          still_ok = false
        end
      end

      if not still_ok then
        closeDockRecord(i)
      else
        if host.x ~= rec.last_hx or host.y ~= rec.last_hy or host.width ~= rec.last_hw or host.height ~= rec.last_hh then
          positionDockCard(rec)
        end
        if force_sync and type(spec.sync_card) == "function" then
          local ok_s, err_s = xpcall(spec.sync_card, debug.traceback, card, host, ui)
          if not ok_s then
            recordModError(spec.mod_id, "dock:sync_card:" .. spec.host_class, err_s)
          end
        end
      end
    end
  end

  -- 2. Spawn cards for newly-eligible open host windows
  if wins and #dock_specs > 0 then
    for s_idx = 1, #dock_specs do
      local spec = dock_specs[s_idx]
      if spec.active then
        local host_cls = rawget(_G, spec.host_class)
        if host_cls then
          for w_idx = 1, #wins do
            local host = wins[w_idx]
            if host and not host.closed and class.is(host, host_cls) then
              local d = dismissed_hosts[host]
              if not (d and d[spec]) and not findActiveDock(spec, host) then
                local min_sw = spec.min_screen_width
                if min_sw == nil then
                  min_sw = (UIFullscreen and class.is(host, UIFullscreen)) and 840 or 0
                end
                if sw >= min_sw then
                  local allowed = true
                  if type(spec.can_dock) == "function" then
                    local ok_c, res_c = xpcall(spec.can_dock, debug.traceback, host, ui)
                    if not ok_c then
                      recordModError(spec.mod_id, "dock:can_dock:" .. spec.host_class, res_c)
                      allowed = false
                    else
                      allowed = not not res_c
                    end
                  end
                  if allowed then
                    local ok_mk, card = xpcall(spec.create_card, debug.traceback, host, ui)
                    if not ok_mk then
                      recordModError(spec.mod_id, "dock:create_card:" .. spec.host_class, card)
                    elseif card then
                      card.mod_transient = true
                      card.esc_closes = (spec.esc_closes == true)
                      card.draggable = false
                      local rec = {
                        spec = spec,
                        host = host,
                        card = card,
                        ui = ui,
                        last_hx = nil,
                        last_hy = nil,
                        last_hw = nil,
                        last_hh = nil,
                      }
                      positionDockCard(rec)
                      ui:addWindow(card)
                      live_win_scratch[card] = true
                      active_docks[#active_docks + 1] = rec
                      if type(spec.sync_card) == "function" then
                        local ok_s, err_s = xpcall(spec.sync_card, debug.traceback, card, host, ui)
                        if not ok_s then
                          recordModError(spec.mod_id, "dock:sync_card:" .. spec.host_class, err_s)
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  reconciling_docks = false
end

--! Registers a save-safe, zero-orphan dock card for any vanilla CorsixTH dialog class.
function ModLoader.attachDockCard(modId, opts)
  assert(type(opts) == "table", "ModLoader.attachDockCard: opts must be a table")
  assert(type(opts.host_class) == "string" and opts.host_class ~= "",
    "ModLoader.attachDockCard: opts.host_class must be a non-empty string")
  assert(type(opts.create_card) == "function",
    "ModLoader.attachDockCard: opts.create_card must be a function")

  local spec = {
    mod_id = modId or current_loading_mod,
    host_class = opts.host_class,
    side = (opts.side == "left") and "left" or "right",
    gap = tonumber(opts.gap) or 8,
    y_offset = tonumber(opts.y_offset) or 0,
    min_screen_width = opts.min_screen_width, -- nil => auto (840 for UIFullscreen, 0 otherwise)
    can_dock = opts.can_dock,
    create_card = opts.create_card,
    sync_card = opts.sync_card,
    esc_closes = (opts.esc_closes == true),
    active = true,
  }
  dock_specs[#dock_specs + 1] = spec

  local app = rawget(_G, "TheApp")
  if app and app.ui and app.world and not ModLoader.isMapEditor(app.ui) then
    reconcileDocks(app.ui, true)
  end

  return function()
    spec.active = false
    for i = #active_docks, 1, -1 do
      if active_docks[i].spec == spec then
        closeDockRecord(i)
      end
    end
  end
end

--------------------------------------------------------------------------------
-- Shared Native HUD Quick-Bar (ModLoader.registerHudPill)
--------------------------------------------------------------------------------

local function loadLoaderSettings()
  if hud_bar_settings_loaded then return end
  hud_bar_settings_loaded = true
  local data = ModLoader.loadData("loader", "settings.lua")
  if type(data) == "table" then
    if data.hud_bar_enabled ~= nil then
      hud_bar_enabled = not not data.hud_bar_enabled
    else
      hud_bar_enabled = true
    end
    if data.hud_bar_expanded ~= nil then
      hud_bar_expanded = not not data.hud_bar_expanded
    else
      hud_bar_expanded = false
    end
    if data.dock_cards_enabled ~= nil then
      dock_cards_enabled = not not data.dock_cards_enabled
    else
      dock_cards_enabled = true
    end
  else
    hud_bar_enabled = true
    hud_bar_expanded = false
    dock_cards_enabled = true
  end
end

local function saveLoaderSettings()
  ModLoader.saveData("loader", {
    hud_bar_enabled = hud_bar_enabled,
    hud_bar_expanded = hud_bar_expanded,
    dock_cards_enabled = dock_cards_enabled,
  }, "settings.lua")
end

local function ensureHudBar(ui)
  if not ui then return nil end
  local app = rawget(_G, "TheApp")
  if not app or not app.world or ModLoader.isMapEditor(ui) then
    return nil
  end
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  if not UICorsixQuickBar then
    local ok, err = pcall(corsixth.require, "hud_quickbar")
    if not ok then
      ModLoader.log(nil, "Warning: hud_quickbar failed to load: " .. tostring(err))
      return nil
    end
    UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  end
  if not UICorsixQuickBar then return nil end

  local bar = ui:getWindow(UICorsixQuickBar)
  if not bar then
    bar = UICorsixQuickBar(ui)
    ModLoader.openWindow(ui, bar)
  end
  return bar
end

function ModLoader.isHudBarEnabled()
  loadLoaderSettings()
  return hud_bar_enabled
end

local function applyHudBarSetting(enabled, expanded)
  loadLoaderSettings()
  if enabled ~= nil then hud_bar_enabled = not not enabled end
  if expanded ~= nil then hud_bar_expanded = not not expanded end
  saveLoaderSettings()
  ModLoader.refreshHudBar()
  repositionAllActiveDocks()
end

function ModLoader.setHudBarEnabled(enabled)
  applyHudBarSetting(enabled, nil)
end

function ModLoader.isHudBarExpanded()
  loadLoaderSettings()
  return hud_bar_expanded
end

function ModLoader.setHudBarExpanded(expanded)
  applyHudBarSetting(nil, expanded)
end

function ModLoader.isDockCardsEnabled()
  loadLoaderSettings()
  return dock_cards_enabled
end

function ModLoader.setDockCardsEnabled(enabled)
  loadLoaderSettings()
  dock_cards_enabled = not not enabled
  saveLoaderSettings()
  if not dock_cards_enabled then
    closeAllDockCards()
  else
    local app = rawget(_G, "TheApp")
    if app and app.world and app.ui and not ModLoader.isMapEditor(app.ui) then
      reconcileDocks(app.ui, true)
    end
  end
end

function ModLoader.getHudPills()
  if hud_pills_dirty then
    hud_pills_sorted = {}
    for i = 1, #hud_pills do
      if hud_pills[i].active then
        hud_pills_sorted[#hud_pills_sorted + 1] = hud_pills[i]
      end
    end
    table.sort(hud_pills_sorted, function(a, b)
      if a.order ~= b.order then
        return a.order < b.order
      end
      return a.id < b.id
    end)
    hud_pills_dirty = false
  end
  return hud_pills_sorted
end

function ModLoader.refreshHudBar()
  local app = rawget(_G, "TheApp")
  local ui = app and app.ui
  if not ui then return end
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  local bar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
  if not bar and app.world and not ModLoader.isMapEditor(ui) and ModLoader.isHudBarEnabled() then
    bar = ensureHudBar(ui)
  end
  if bar and not bar.closed then
    bar:syncVisibilityAndContent(false)
  end
end

function ModLoader.registerHudPill(modId, opts)
  assert(type(opts) == "table", "ModLoader.registerHudPill: opts must be a table")
  assert(type(opts.id) == "string" and opts.id ~= "",
    "ModLoader.registerHudPill: opts.id must be a non-empty string")
  assert(type(opts.on_click) == "function",
    "ModLoader.registerHudPill: opts.on_click must be a function")

  -- Replace any existing pill with the same id cleanly
  for i = 1, #hud_pills do
    if hud_pills[i].id == opts.id then
      hud_pills[i].active = false
    end
  end

  local spec = {
    mod_id = modId or current_loading_mod,
    id = opts.id,
    label = tostring(opts.label or opts.id),
    get_text = opts.get_text,
    get_alert = opts.get_alert,
    tooltip = opts.tooltip,
    on_click = opts.on_click,
    order = tonumber(opts.order) or 100,
    active = true,
  }
  hud_pills[#hud_pills + 1] = spec
  hud_pills_dirty = true
  ModLoader.refreshHudBar()

  return function()
    spec.active = false
    hud_pills_dirty = true
    ModLoader.refreshHudBar()
  end
end

--------------------------------------------------------------------------------
-- Shared World-Space Canvas Layer (ModLoader.registerWorldCanvasLayer)
--------------------------------------------------------------------------------

local function hasOpenFullscreen(ui)
  if not ui or not ui.windows then return false end
  local UIFullscreen = rawget(_G, "UIFullscreen")
  if not UIFullscreen then return false end
  local wins = ui.windows
  for i = 1, #wins do
    local w = wins[i]
    if w and not w.closed and class.is(w, UIFullscreen) then
      return true
    end
  end
  return false
end

--! Projects fractional world tile coordinates (wx, wy) to screen pixels (sx, sy),
--! accounting for GameUI:WorldToScreen, screen_offset, and zoom_factor.
function ModLoader.worldToScreen(ui, wx, wy)
  if not ui then return nil, nil end
  if type(ui.WorldToScreen) == "function" then
    local ok, sx, sy = pcall(ui.WorldToScreen, ui, wx, wy)
    if ok and type(sx) == "number" and type(sy) == "number" then
      return sx, sy
    end
  end
  local app = ui.app or rawget(_G, "TheApp")
  local map = app and app.map
  if map and type(map.WorldToScreen) == "function" then
    local ok, mx, my = pcall(map.WorldToScreen, map, wx, wy)
    if ok and type(mx) == "number" and type(my) == "number" then
      local zoom = ui.zoom_factor or 1
      local sx = (mx - (ui.screen_offset_x or 0)) * zoom
      local sy = (my - (ui.screen_offset_y or 0)) * zoom
      return sx, sy
    end
  end
  return nil, nil
end

local function getSortedWorldCanvasLayers()
  if world_canvas_dirty then
    world_canvas_sorted = {}
    for i = 1, #world_canvas_layers do
      if world_canvas_layers[i].active then
        world_canvas_sorted[#world_canvas_sorted + 1] = world_canvas_layers[i]
      end
    end
    table.sort(world_canvas_sorted, function(a, b)
      if a.order ~= b.order then
        return a.order < b.order
      end
      return a.id < b.id
    end)
    world_canvas_dirty = false
  end
  return world_canvas_sorted
end

function ModLoader.registerWorldCanvasLayer(modId, opts)
  assert(type(opts) == "table", "ModLoader.registerWorldCanvasLayer: opts must be a table")
  assert(type(opts.id) == "string" and opts.id ~= "",
    "ModLoader.registerWorldCanvasLayer: opts.id must be a non-empty string")
  assert(type(opts.draw) == "function",
    "ModLoader.registerWorldCanvasLayer: opts.draw must be a function")

  for i = 1, #world_canvas_layers do
    if world_canvas_layers[i].id == opts.id then
      world_canvas_layers[i].active = false
    end
  end

  local spec = {
    mod_id = modId or current_loading_mod,
    id = opts.id,
    order = tonumber(opts.order) or 50,
    draw = opts.draw,
    visible_in_fullscreen = (opts.visible_in_fullscreen == true),
    active = true,
  }
  world_canvas_layers[#world_canvas_layers + 1] = spec
  world_canvas_dirty = true

  return function()
    spec.active = false
    world_canvas_dirty = true
  end
end

local function drawWorldCanvasLayers(canvas, ui)
  local layers = getSortedWorldCanvasLayers()
  local n = #layers
  if n == 0 then return end
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  if not world or (ui and ui.map_editor) then return end

  local fs_open = hasOpenFullscreen(ui)
  for i = 1, n do
    local layer = layers[i]
    if layer.active and ((not fs_open) or layer.visible_in_fullscreen) then
      local ok, err = xpcall(layer.draw, debug.traceback, canvas, ui, world, app)
      if not ok then
        recordModError(layer.mod_id, "canvas_layer:" .. layer.id, err)
      end
    end
  end
end

--------------------------------------------------------------------------------
-- Shared Layer-4 Floor Heatmap Registry (ModLoader.registerMapOverlay)
--------------------------------------------------------------------------------

local function getSortedMapOverlays()
  if map_overlays_dirty then
    map_overlays_sorted = {}
    for i = 1, #map_overlays do
      if map_overlays[i].active then
        map_overlays_sorted[#map_overlays_sorted + 1] = map_overlays[i]
      end
    end
    table.sort(map_overlays_sorted, function(a, b)
      if a.order ~= b.order then
        return a.order < b.order
      end
      return a.id < b.id
    end)
    map_overlays_dirty = false
  end
  return map_overlays_sorted
end

local function findMapOverlaySpec(id)
  if not id then return nil end
  local list = getSortedMapOverlays()
  for i = 1, #list do
    if list[i].id == id then
      return list[i]
    end
  end
  return nil
end

local function clearMapOverlayCells()
  local map = overlay_painted_map
  if not map then
    local app = rawget(_G, "TheApp")
    map = app and app.map
  end
  local th = map and map.th
  if th and type(th.setCell) == "function" then
    for _, cell in pairs(overlay_painted_cells) do
      pcall(th.setCell, th, cell.x, cell.y, 4, 0)
    end
  end
  for k in pairs(overlay_painted_cells) do
    overlay_painted_cells[k] = nil
  end
  overlay_painted_map = nil
end

local function isMapOverlayPaused(ui)
  if next(overlay_pause_tokens) ~= nil then
    return true
  end
  if not ui or not ui.windows then
    return false
  end
  local UIEditRoom = rawget(_G, "UIEditRoom")
  local UIPlaceObjects = rawget(_G, "UIPlaceObjects")
  local wins = ui.windows
  for i = 1, #wins do
    local w = wins[i]
    if w and not w.closed then
      if (UIEditRoom and class.is(w, UIEditRoom)) or (UIPlaceObjects and class.is(w, UIPlaceObjects)) then
        return true
      end
    end
  end
  return false
end

local function paintActiveMapOverlay()
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local ui = app and app.ui
  local map = app and app.map
  if not active_overlay_id or not world or not ui or not map or not map.th or ModLoader.isMapEditor(ui) then
    if next(overlay_painted_cells) ~= nil then
      clearMapOverlayCells()
    end
    return
  end

  if isMapOverlayPaused(ui) then
    if not overlay_was_paused or next(overlay_painted_cells) ~= nil then
      clearMapOverlayCells()
      overlay_was_paused = true
      ModLoader.refreshHudBar()
    end
    return
  end
  if overlay_was_paused then
    overlay_was_paused = false
    ModLoader.refreshHudBar()
  end

  local spec = findMapOverlaySpec(active_overlay_id)
  if not spec then
    active_overlay_id = nil
    clearMapOverlayCells()
    ModLoader.refreshHudBar()
    return
  end

  local hospital = ui.hospital or (type(world.getLocalPlayerHospital) == "function" and world:getLocalPlayerHospital()) or nil
  local ok, tiles = xpcall(spec.compute_tiles, debug.traceback, world, hospital, map)
  if not ok then
    recordModError(spec.mod_id, "map_overlay:" .. spec.id, tiles)
    clearMapOverlayCells()
    return
  end

  local th = map.th
  local mw = map.width or 128
  local mh = map.height or 128

  -- Clear stale cells if map changed or cell is no longer in new set
  if overlay_painted_map ~= nil and overlay_painted_map ~= map then
    clearMapOverlayCells()
  end
  overlay_painted_map = map

  local next_cells = {}
  if type(tiles) == "table" then
    for i = 1, #tiles do
      local t = tiles[i]
      if type(t) == "table" then
        local tx, ty, sp = t.x, t.y, t.sprite
        if type(tx) == "number" and type(ty) == "number" and type(sp) == "number" and sp ~= 0 then
          if tx >= 1 and ty >= 1 and tx <= mw and ty <= mh then
            local key = ty * 1024 + tx
            next_cells[key] = { x = tx, y = ty, sprite = sp }
          end
        end
      end
    end
  end

  -- Clear cells that were painted before but not in next_cells
  for key, prev in pairs(overlay_painted_cells) do
    if not next_cells[key] then
      pcall(th.setCell, th, prev.x, prev.y, 4, 0)
      overlay_painted_cells[key] = nil
    end
  end

  -- Paint new or changed cells (skip cells already occupied on layer 4 by non-overlay code)
  for key, cell in pairs(next_cells) do
    local prev = overlay_painted_cells[key]
    if prev then
      if prev.sprite ~= cell.sprite then
        pcall(th.setCell, th, cell.x, cell.y, 4, cell.sprite)
        prev.sprite = cell.sprite
      end
    else
      local existing = 0
      if type(th.getCell) == "function" then
        local ok_g, cur = pcall(th.getCell, th, cell.x, cell.y, 4)
        if ok_g and type(cur) == "number" then existing = cur end
      end
      if existing == 0 then
        pcall(th.setCell, th, cell.x, cell.y, 4, cell.sprite)
        overlay_painted_cells[key] = cell
      end
    end
  end
end

function ModLoader.getMapOverlays()
  return getSortedMapOverlays()
end

function ModLoader.getActiveMapOverlay()
  return active_overlay_id
end

function ModLoader.setMapOverlay(id)
  if id ~= nil and type(id) ~= "string" then
    return active_overlay_id
  end
  if id == "" then id = nil end

  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local ui = app and app.ui

  if id == active_overlay_id then
    if active_overlay_id then
      paintActiveMapOverlay()
    end
    ModLoader.refreshHudBar()
    return active_overlay_id
  end

  local prev_spec = findMapOverlaySpec(active_overlay_id)
  clearMapOverlayCells()
  if prev_spec and type(prev_spec.on_deactivate) == "function" then
    local ok, err = xpcall(prev_spec.on_deactivate, debug.traceback, world, ui)
    if not ok then
      recordModError(prev_spec.mod_id, "map_overlay:deactivate:" .. prev_spec.id, err)
    end
  end

  if id == nil then
    active_overlay_id = nil
    overlay_was_paused = false
    ModLoader.refreshHudBar()
    return nil
  end

  local next_spec = findMapOverlaySpec(id)
  if not next_spec then
    active_overlay_id = nil
    ModLoader.refreshHudBar()
    return nil
  end

  active_overlay_id = next_spec.id
  overlay_was_paused = false
  if type(next_spec.on_activate) == "function" then
    local ok, err = xpcall(next_spec.on_activate, debug.traceback, world, ui)
    if not ok then
      recordModError(next_spec.mod_id, "map_overlay:activate:" .. next_spec.id, err)
    end
  end
  paintActiveMapOverlay()
  ModLoader.refreshHudBar()
  return active_overlay_id
end

function ModLoader.cycleMapOverlay()
  local list = getSortedMapOverlays()
  if #list == 0 then
    return ModLoader.setMapOverlay(nil)
  end
  if not active_overlay_id then
    return ModLoader.setMapOverlay(list[1].id)
  end
  for i = 1, #list do
    if list[i].id == active_overlay_id then
      if i < #list then
        return ModLoader.setMapOverlay(list[i + 1].id)
      else
        return ModLoader.setMapOverlay(nil)
      end
    end
  end
  return ModLoader.setMapOverlay(list[1].id)
end

function ModLoader.refreshMapOverlay()
  if active_overlay_id then
    paintActiveMapOverlay()
  end
end

function ModLoader.pauseMapOverlay(token)
  token = token or "__default__"
  overlay_pause_tokens[token] = true
  if next(overlay_painted_cells) ~= nil then
    clearMapOverlayCells()
  end
  overlay_was_paused = true
  ModLoader.refreshHudBar()
end

function ModLoader.resumeMapOverlay(token)
  token = token or "__default__"
  overlay_pause_tokens[token] = nil
  if active_overlay_id and not isMapOverlayPaused(rawget(_G, "TheApp") and TheApp.ui) then
    overlay_was_paused = false
    paintActiveMapOverlay()
  end
  ModLoader.refreshHudBar()
end

function ModLoader.registerMapOverlay(modId, opts)
  assert(type(opts) == "table", "ModLoader.registerMapOverlay: opts must be a table")
  assert(type(opts.id) == "string" and opts.id ~= "",
    "ModLoader.registerMapOverlay: opts.id must be a non-empty string")
  assert(type(opts.compute_tiles) == "function",
    "ModLoader.registerMapOverlay: opts.compute_tiles must be a function")

  for i = 1, #map_overlays do
    if map_overlays[i].id == opts.id then
      map_overlays[i].active = false
    end
  end

  local spec = {
    mod_id = modId or current_loading_mod,
    id = opts.id,
    name = tostring(opts.name or opts.id),
    short_label = tostring(opts.short_label or opts.name or opts.id),
    order = tonumber(opts.order) or 100,
    color_hint = opts.color_hint or "active",
    compute_tiles = opts.compute_tiles,
    on_activate = opts.on_activate,
    on_deactivate = opts.on_deactivate,
    active = true,
  }
  map_overlays[#map_overlays + 1] = spec
  map_overlays_dirty = true
  ModLoader.refreshHudBar()

  return function()
    spec.active = false
    map_overlays_dirty = true
    if active_overlay_id == spec.id then
      ModLoader.setMapOverlay(nil)
    else
      ModLoader.refreshHudBar()
    end
  end
end

--------------------------------------------------------------------------------
-- Total-Conversion Game Modes Framework (ModLoader.registerGameMode)
--------------------------------------------------------------------------------

local function loadGameModeStore()
  if gamemode_store_loaded then return end
  gamemode_store_loaded = true
  local data = ModLoader.loadData("loader", "gamemode.lua")
  if type(data) == "table" then
    if type(data.snapshots) == "table" then
      gamemode_snapshots = data.snapshots
    end
    if type(data.order) == "table" then
      gamemode_snapshot_order = data.order
    end
  end
end

local function saveGameModeStore()
  loadGameModeStore()
  ModLoader.saveData("loader", {
    version = 1,
    snapshots = gamemode_snapshots,
    order = gamemode_snapshot_order,
  }, "gamemode.lua")
end

local function computeWorldSnapshotParts(world, map)
  local level_part = "unknown"
  if map then
    level_part = tostring(map.level_filename or map.level_number or "unknown")
  elseif world and world.map then
    level_part = tostring(world.map.level_filename or world.map.level_number or "unknown")
  end

  local hname = ""
  if world and type(world.hospitals) == "table" and world.hospitals[1] then
    hname = ModLoader.unwrapString(world.hospitals[1].name, "")
  end

  local y, m, d, h = 0, 0, 0, 0
  if world then
    local dt = nil
    if type(world.date) == "function" then
      local ok, res = pcall(world.date, world)
      if ok and type(res) == "table" then dt = res end
    elseif type(world.game_date) == "table" then
      dt = world.game_date
    end
    if type(dt) == "table" then
      if type(dt.year) == "function" then
        local ok, v = pcall(dt.year, dt)
        if ok and type(v) == "number" then y = v end
      else
        y = tonumber(dt._year or dt.year) or 0
      end
      if type(dt.monthOfYear) == "function" then
        local ok, v = pcall(dt.monthOfYear, dt)
        if ok and type(v) == "number" then m = v end
      elseif type(dt.month) == "function" then
        local ok, v = pcall(dt.month, dt)
        if ok and type(v) == "number" then m = v end
      else
        m = tonumber(dt._month or dt.month) or 0
      end
      if type(dt.dayOfMonth) == "function" then
        local ok, v = pcall(dt.dayOfMonth, dt)
        if ok and type(v) == "number" then d = v end
      elseif type(dt.day) == "function" then
        local ok, v = pcall(dt.day, dt)
        if ok and type(v) == "number" then d = v end
      else
        d = tonumber(dt._day or dt.day) or 0
      end
      if type(dt.hourOfDay) == "function" then
        local ok, v = pcall(dt.hourOfDay, dt)
        if ok and type(v) == "number" then h = v end
      else
        h = tonumber(dt._hour or dt.hour) or 0
      end
    end
  end

  local date_suffix = string.format("@%d:%d:%d:%d", y, m, d, h)
  local canonical = level_part .. "|" .. hname .. date_suffix
  local legacy = level_part .. date_suffix
  return canonical, legacy
end

function ModLoader.getWorldSnapshotKey(world, map)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local canonical = computeWorldSnapshotParts(w, map)
  return canonical
end

local function recordGameModeSnapshot(world, map, mode_id)
  if not world then return end
  loadGameModeStore()
  local key = computeWorldSnapshotParts(world, map)
  local val = (type(mode_id) == "string" and mode_id ~= "") and mode_id or "classic"
  gamemode_snapshots[key] = val

  -- Maintain LRU order up to MAX_GAMEMODE_SNAPSHOTS
  for i = #gamemode_snapshot_order, 1, -1 do
    if gamemode_snapshot_order[i] == key then
      table.remove(gamemode_snapshot_order, i)
    end
  end
  gamemode_snapshot_order[#gamemode_snapshot_order + 1] = key
  while #gamemode_snapshot_order > MAX_GAMEMODE_SNAPSHOTS do
    local oldest = table.remove(gamemode_snapshot_order, 1)
    if oldest then
      gamemode_snapshots[oldest] = nil
    end
  end
  saveGameModeStore()
end

local function lookupGameModeSnapshot(world, map)
  if not world then return nil end
  loadGameModeStore()
  local canonical, legacy = computeWorldSnapshotParts(world, map)
  local val = gamemode_snapshots[canonical]
  if val == nil then
    val = gamemode_snapshots[legacy]
  end
  if type(val) ~= "string" or val == "" or val == "classic" then
    return nil
  end
  return val
end

local function getSortedGameModes()
  if game_modes_dirty then
    game_modes_sorted = {}
    for i = 1, #game_modes do
      if game_modes[i].active then
        game_modes_sorted[#game_modes_sorted + 1] = game_modes[i]
      end
    end
    table.sort(game_modes_sorted, function(a, b)
      if a.order ~= b.order then
        return a.order < b.order
      end
      return a.id < b.id
    end)
    game_modes_dirty = false
  end
  return game_modes_sorted
end

local function findGameModeSpec(id)
  if type(id) ~= "string" or id == "" or id == "classic" then
    return nil
  end
  local list = getSortedGameModes()
  for i = 1, #list do
    if list[i].id == id then
      return list[i]
    end
  end
  return nil
end

local function deactivateCurrentGameMode(world, ui)
  if not active_game_mode then return end
  local prev_id = active_game_mode
  local spec = findGameModeSpec(prev_id)
  active_game_mode = nil
  if spec and type(spec.on_deactivate) == "function" then
    local ok, err = xpcall(spec.on_deactivate, debug.traceback, world, ui)
    if not ok then
      recordModError(spec.mod_id, "gamemode:deactivate:" .. prev_id, err)
    end
  end
  ModLoader.refreshHudBar()
end

local function activateGameModeInternal(id, world, ui, is_new_game)
  if id == "classic" or id == "" then id = nil end

  if active_game_mode and active_game_mode ~= id then
    deactivateCurrentGameMode(world, ui)
  end

  if id == nil then
    active_game_mode = nil
    ModLoader.refreshHudBar()
    return nil
  end

  local spec = findGameModeSpec(id)
  if not spec then
    ModLoader.log(nil, "Warning: unknown Game Mode '" .. tostring(id) .. "', falling back to Classic.")
    active_game_mode = nil
    ModLoader.refreshHudBar()
    return nil
  end

  if active_game_mode == spec.id and not is_new_game then
    ModLoader.refreshHudBar()
    return active_game_mode
  end

  active_game_mode = spec.id
  local hospital = (ui and ui.hospital)
    or (world and type(world.getLocalPlayerHospital) == "function" and world:getLocalPlayerHospital())
    or nil
  if type(spec.on_activate) == "function" then
    local ok, err = xpcall(spec.on_activate, debug.traceback, world, hospital, ui, is_new_game == true)
    if not ok then
      recordModError(spec.mod_id, "gamemode:activate:" .. spec.id, err)
    end
  end
  ModLoader.refreshHudBar()
  return active_game_mode
end

function ModLoader.registerGameMode(modId, opts)
  assert(type(opts) == "table", "ModLoader.registerGameMode: opts must be a table")
  assert(type(opts.id) == "string" and opts.id ~= "" and opts.id ~= "classic",
    "ModLoader.registerGameMode: opts.id must be a non-empty string (and not 'classic')")
  assert(type(opts.name) == "string" and opts.name ~= "",
    "ModLoader.registerGameMode: opts.name must be a non-empty string")
  assert(type(opts.on_activate) == "function",
    "ModLoader.registerGameMode: opts.on_activate must be a function")

  for i = 1, #game_modes do
    if game_modes[i].id == opts.id then
      game_modes[i].active = false
    end
  end

  local spec = {
    mod_id = modId or current_loading_mod,
    id = opts.id,
    name = tostring(opts.name),
    short_label = tostring(opts.short_label or opts.name),
    tagline = tostring(opts.tagline or ""),
    description = tostring(opts.description or ""),
    accent = (type(opts.accent) == "table") and opts.accent or nil,
    hotkey = opts.hotkey and tostring(opts.hotkey) or nil,
    order = tonumber(opts.order) or 100,
    on_activate = opts.on_activate,
    on_deactivate = opts.on_deactivate,
    open_ui = opts.open_ui,
    get_status = opts.get_status,
    active = true,
  }
  game_modes[#game_modes + 1] = spec
  game_modes_dirty = true
  ModLoader.refreshHudBar()

  return function()
    spec.active = false
    game_modes_dirty = true
    if active_game_mode == spec.id then
      local app = rawget(_G, "TheApp")
      deactivateCurrentGameMode(app and app.world, app and app.ui)
    else
      ModLoader.refreshHudBar()
    end
  end
end

function ModLoader.getGameModes()
  return getSortedGameModes()
end

function ModLoader.getGameMode(id)
  return findGameModeSpec(id)
end

function ModLoader.getActiveGameMode()
  return active_game_mode
end

function ModLoader.isGameModeActive(id)
  if type(id) ~= "string" or id == "" then return false end
  return active_game_mode == id
end

function ModLoader.setPendingGameMode(id)
  pending_game_mode_set = true
  if id == nil or id == "" or id == "classic" then
    pending_game_mode = nil
  else
    pending_game_mode = tostring(id)
  end
end

function ModLoader.getPendingGameMode()
  return pending_game_mode
end

function ModLoader.activateGameModeInPlace(id)
  local app = rawget(_G, "TheApp")
  if not app or not app.world or not app.ui or ModLoader.isMapEditor(app.ui) then
    return nil
  end
  if id == "classic" or id == "" then id = nil end
  if id ~= nil and active_game_mode == id then
    -- Already active on this hospital; keep current run state intact
    ModLoader.refreshHudBar()
    return active_game_mode
  end
  return activateGameModeInternal(id, app.world, app.ui, true)
end

function ModLoader.openGameModesMenu(ui, mode)
  if not ui then
    local app = rawget(_G, "TheApp")
    ui = app and app.ui
  end
  if not ui then return end

  local UIGameModesMenu = rawget(_G, "UIGameModesMenu")
  if not UIGameModesMenu then
    local ok, err = pcall(corsixth.require, "game_modes_dialog")
    if not ok then
      ModLoader.log(nil, "Failed to load game_modes_dialog: " .. tostring(err))
      return
    end
    UIGameModesMenu = rawget(_G, "UIGameModesMenu")
  end
  if not UIGameModesMenu then return end

  local existing = ui:getWindow(UIGameModesMenu)
  if existing then
    existing:close()
    return
  end

  local app = rawget(_G, "TheApp")
  mode = mode or ((app and app.world) and "game" or "menu")
  local dlg = UIGameModesMenu(ui, mode)
  if mode == "game" then
    ModLoader.openWindow(ui, dlg)
  else
    dlg.mod_transient = true
    ui:addWindow(dlg)
  end
end

--------------------------------------------------------------------------------
-- Mod Discovery, Enable State & Loading
--------------------------------------------------------------------------------

local function loadEnabledState()
  resolveUserDataDir()
  local loaded = loadLuaDataFile(enabled_state_path)
  if type(loaded) == "table" then
    enabled_map = loaded
  else
    enabled_map = {}
  end
end

local function saveEnabledState()
  resolveUserDataDir()
  local ok, err = writeLuaTableFile(enabled_state_path, enabled_map)
  if not ok then
    ModLoader.log(nil, "Warning: could not save mods_enabled.lua: " .. tostring(err))
  end
  return ok, err
end

function ModLoader.getMods()
  return discovered_mods
end

function ModLoader.getMod(modId)
  return mods_by_id[modId]
end

function ModLoader.isModEnabled(modId)
  local rec = mods_by_id[modId]
  if rec then
    return not not rec.enabled
  end
  return enabled_map[modId] == true
end

function ModLoader.setModEnabled(modId, enabled)
  enabled = not not enabled
  enabled_map[modId] = enabled
  local rec = mods_by_id[modId]
  if rec then
    rec.enabled = enabled
    rec.needs_restart = (rec.enabled ~= rec.initial_enabled)
  end
  saveEnabledState()
end

function ModLoader.hasPendingRestart()
  for _, rec in ipairs(discovered_mods) do
    if rec.enabled ~= rec.initial_enabled then
      return true
    end
  end
  return false
end

local function discoverMods()
  resolveUserDataDir()
  loadEnabledState()

  discovered_mods = {}
  mods_by_id = {}

  local folders = {}
  local ok, iter, state = pcall(lfs.dir, stripTrailingSep(mods_dir))
  if not ok then
    ModLoader.log(nil, "Could not scan Mods directory: " .. tostring(mods_dir))
    return
  end

  for entry in iter, state do
    if entry ~= "." and entry ~= ".." then
      local full = mods_dir .. entry
      if lfs.attributes(full, "mode") == "directory" then
        local manifest_path = full .. pathsep .. "mod.lua"
        if lfs.attributes(manifest_path, "mode") == "file" then
          folders[#folders + 1] = entry
        end
      end
    end
  end
  table.sort(folders)

  local state_dirty = false
  for _, folder in ipairs(folders) do
    local dir = mods_dir .. folder .. pathsep
    local manifest_path = dir .. "mod.lua"
    local manifest, manifest_err = loadLuaDataFile(manifest_path, false)

    local rec
    if type(manifest) ~= "table" then
      rec = {
        id = folder,
        name = folder,
        version = "?",
        author = "Unknown",
        description = "Invalid mod.lua manifest.",
        default_enabled = false,
        entry = "init.lua",
        dir = dir,
        manifest = nil,
        enabled = false,
        initial_enabled = false,
        loaded = false,
        needs_restart = false,
        error = "Manifest error: " .. tostring(manifest_err or "mod.lua did not return a table"),
      }
      ModLoader.log(folder, rec.error)
    else
      local id = (type(manifest.id) == "string" and manifest.id ~= "") and manifest.id or folder
      local default_enabled = (manifest.default_enabled ~= false)
      local enabled = enabled_map[id]
      if enabled == nil then
        enabled = default_enabled
        enabled_map[id] = enabled
        state_dirty = true
      else
        enabled = not not enabled
      end

      rec = {
        id = id,
        name = tostring(manifest.name or id),
        version = tostring(manifest.version or "1.0.0"),
        author = tostring(manifest.author or "Unknown"),
        description = tostring(manifest.description or ""),
        default_enabled = default_enabled,
        entry = tostring(manifest.entry or "init.lua"),
        dir = dir,
        manifest = manifest,
        enabled = enabled,
        initial_enabled = enabled,
        loaded = false,
        needs_restart = false,
        error = nil,
      }
    end

    discovered_mods[#discovered_mods + 1] = rec
    mods_by_id[rec.id] = rec
  end

  if state_dirty or not lfs.attributes(enabled_state_path) then
    saveEnabledState()
  end
end

local function loadEnabledMods()
  for _, rec in ipairs(discovered_mods) do
    if rec.enabled and not rec.error then
      local entry_path = rec.dir .. rec.entry:gsub("[/\\]+", pathsep)
      local chunk, compile_err = loadfile(entry_path)
      if not chunk then
        rec.error = "Compile error: " .. tostring(compile_err)
        rec.loaded = false
        ModLoader.log(rec.id, rec.error)
      else
        current_loading_mod = rec.id
        local ok, run_err = xpcall(chunk, debug.traceback)
        current_loading_mod = nil
        if not ok then
          rec.error = "Runtime error: " .. tostring(run_err)
          rec.loaded = false
          ModLoader.log(rec.id, rec.error)
        else
          rec.loaded = true
          rec.error = nil
          ModLoader.log(rec.id, "Loaded " .. rec.name .. " v" .. rec.version)
        end
      end
    end
  end
end

--------------------------------------------------------------------------------
-- Mod Manager Dialog Opener
--------------------------------------------------------------------------------

function ModLoader.openModManager(ui, mode)
  if not ui then
    local app = rawget(_G, "TheApp")
    ui = app and app.ui
  end
  if not ui then return end

  local UIModManager = rawget(_G, "UIModManager")
  if not UIModManager then
    local ok, err = pcall(corsixth.require, "mod_manager_dialog")
    if not ok then
      ModLoader.log(nil, "Failed to load mod_manager_dialog: " .. tostring(err))
      return
    end
    UIModManager = rawget(_G, "UIModManager")
  end
  if not UIModManager then return end

  -- Toggle if already open
  local existing = ui:getWindow(UIModManager)
  if existing then
    existing:close()
    return
  end

  local app = rawget(_G, "TheApp")
  mode = mode or ((app and app.world) and "game" or "menu")
  local dlg = UIModManager(ui, mode)
  if mode == "game" then
    ModLoader.openWindow(ui, dlg)
  else
    dlg.mod_transient = true
    ui:addWindow(dlg)
  end
end

--------------------------------------------------------------------------------
-- Core CorsixTH Hooks
--------------------------------------------------------------------------------

local function isTextOrHotkeyInputActive(ui)
  if not ui then return false end
  if ui.textboxes then
    for _, box in ipairs(ui.textboxes) do
      if box.enabled and box.active then
        return true
      end
    end
  end
  if ui.hotkeyboxes then
    for _, box in ipairs(ui.hotkeyboxes) do
      if box.enabled and box.active then
        return true
      end
    end
  end
  return false
end

local function installCoreHooks()
  -- Load Mod Manager, HUD Quick-Bar & Game Modes Hub dialog classes upfront (persist.dofile registered!)
  local ok_dlg, err_dlg = pcall(corsixth.require, "mod_manager_dialog")
  if not ok_dlg then
    ModLoader.log(nil, "Warning: mod_manager_dialog failed to load: " .. tostring(err_dlg))
  end
  local ok_hud, err_hud = pcall(corsixth.require, "hud_quickbar")
  if not ok_hud then
    ModLoader.log(nil, "Warning: hud_quickbar failed to load: " .. tostring(err_hud))
  end
  local ok_gm, err_gm = pcall(corsixth.require, "game_modes_dialog")
  if not ok_gm then
    ModLoader.log(nil, "Warning: game_modes_dialog failed to load: " .. tostring(err_gm))
  end
  loadLoaderSettings()
  loadGameModeStore()

  -- Built-in Quick-Bar Mods pill + Ctrl+Shift+B toggle + Mods menu toggle
  ModLoader.registerHudPill("loader", {
    id = "mods",
    label = "Mods",
    order = 900,
    get_text = function()
      for i = 1, #discovered_mods do
        if discovered_mods[i].error then return "Mods!" end
      end
      if ModLoader.hasPendingRestart() then return "Mods*" end
      return "Mods"
    end,
    get_alert = function()
      for i = 1, #discovered_mods do
        if discovered_mods[i].error then return "danger" end
      end
      if ModLoader.hasPendingRestart() then return "warn" end
      return false
    end,
    tooltip = "Open QuackWorks Mod Manager (Ctrl+F9)",
    on_click = function(ui)
      ModLoader.openModManager(ui, "game")
    end,
  })

  ModLoader.registerHotkey("b", { "ctrl", "shift" }, "Expand or Collapse Quick-Bar", function()
    if not ModLoader.isHudBarEnabled() then
      ModLoader.setHudBarEnabled(true)
      ModLoader.setHudBarExpanded(true)
    else
      ModLoader.setHudBarExpanded(not ModLoader.isHudBarExpanded())
    end
  end, { ingame_only = true, mod_id = "loader" })

  ModLoader.addMenuAction("Show HUD Quick-Bar", function()
    ModLoader.setHudBarEnabled(not ModLoader.isHudBarEnabled())
  end, {
    check = true,
    condition = function() return ModLoader.isHudBarEnabled() end,
    mod_id = "loader",
  })

  ModLoader.addMenuAction("Expand Quick-Bar (Ctrl+Shift+B)", function()
    if not ModLoader.isHudBarEnabled() then
      ModLoader.setHudBarEnabled(true)
      ModLoader.setHudBarExpanded(true)
    else
      ModLoader.setHudBarExpanded(not ModLoader.isHudBarExpanded())
    end
  end, {
    check = true,
    condition = function() return ModLoader.isHudBarEnabled() and ModLoader.isHudBarExpanded() end,
    mod_id = "loader",
  })

  ModLoader.addMenuAction("Auto Side Panels", function()
    ModLoader.setDockCardsEnabled(not ModLoader.isDockCardsEnabled())
  end, {
    check = true,
    condition = function() return ModLoader.isDockCardsEnabled() end,
    mod_id = "loader",
  })

  -- Built-in Floor Heatmap Quick-Bar pill (order = 15) + Ctrl+Shift+V hotkey + Mods menu item
  ModLoader.registerHudPill("loader", {
    id = "map_overlay",
    label = "Map: OFF",
    order = 15,
    get_text = function()
      local spec = findMapOverlaySpec(active_overlay_id)
      if not spec then
        return "Map: OFF"
      end
      return "Map: " .. spec.short_label
    end,
    get_alert = function(ui)
      local spec = findMapOverlaySpec(active_overlay_id)
      if not spec then return false end
      if isMapOverlayPaused(ui) then return "warn" end
      return spec.color_hint or "active"
    end,
    tooltip = function(ui)
      local list = getSortedMapOverlays()
      if #list == 0 then
        return "Floor Heatmaps (no overlays registered)"
      end
      local spec = findMapOverlaySpec(active_overlay_id)
      if not spec then
        return "Cycle Floor Heatmaps (Ctrl+Shift+V) - currently OFF"
      end
      if isMapOverlayPaused(ui) then
        return spec.name .. " (paused during placement) - click to cycle"
      end
      return spec.name .. " active - click or Ctrl+Shift+V to cycle"
    end,
    on_click = function()
      ModLoader.cycleMapOverlay()
    end,
  })

  ModLoader.registerHotkey("v", { "ctrl", "shift" }, "Cycle Floor Heatmap", function()
    ModLoader.cycleMapOverlay()
  end, { ingame_only = true, mod_id = "loader" })

  ModLoader.addMenuAction("Cycle Floor Heatmap (Ctrl+Shift+V)", function()
    ModLoader.cycleMapOverlay()
  end, { mod_id = "loader" })

  -- Built-in Game Mode Quick-Bar pill (order = 48) + Mods menu item
  ModLoader.registerHudPill("loader", {
    id = "game_mode",
    label = "Mode: Classic",
    order = 48,
    get_text = function(ui, world)
      local spec = findGameModeSpec(active_game_mode)
      if not spec then
        return "Mode: Classic"
      end
      if type(spec.get_status) == "function" then
        local ok, st, st2 = xpcall(spec.get_status, debug.traceback, ui, world)
        if ok then
          if type(st) == "table" and type(st.text) == "string" and st.text ~= "" then
            return st.text
          elseif type(st) == "string" and st ~= "" then
            return st
          end
        else
          recordModError(spec.mod_id, "gamemode:get_status:" .. spec.id, st)
        end
      end
      return "Mode: " .. spec.short_label
    end,
    get_alert = function(ui, world)
      local spec = findGameModeSpec(active_game_mode)
      if not spec then return false end
      if type(spec.get_status) == "function" then
        local ok, st, st2 = xpcall(spec.get_status, debug.traceback, ui, world)
        if ok then
          if type(st) == "table" and st.alert ~= nil then
            return st.alert
          elseif type(st) == "string" and st2 ~= nil then
            return st2
          end
        end
      end
      return "active"
    end,
    tooltip = function()
      local spec = findGameModeSpec(active_game_mode)
      if not spec then
        return "Classic Mode - click to open Game Modes Hub"
      end
      local hk = spec.hotkey and (" (" .. spec.hotkey .. ")") or ""
      return spec.name .. hk .. " - click to open Mode HUD"
    end,
    on_click = function(ui, app)
      local spec = findGameModeSpec(active_game_mode)
      if spec and type(spec.open_ui) == "function" then
        local ok, err = xpcall(spec.open_ui, debug.traceback, ui, app)
        if not ok then
          recordModError(spec.mod_id, "gamemode:open_ui:" .. spec.id, err)
        end
      else
        ModLoader.openGameModesMenu(ui, "game")
      end
    end,
  })

  ModLoader.addMenuAction("Game Modes Hub...", function(ui)
    ModLoader.openGameModesMenu(ui, "game")
  end, { mod_id = "loader" })

  -- 0. Shared World-Space Canvas Layer hook (Window.draw pre-hook: strictly above map, below all UI windows)
  local Window = rawget(_G, "Window")
  if Window and type(Window.draw) == "function" then
    local orig_window_draw = Window.draw
    Window.draw = function(self, canvas, x, y)
      local app = rawget(_G, "TheApp")
      if app and self == app.ui and app.world and not self.map_editor then
        drawWorldCanvasLayers(canvas, self)
      end
      return orig_window_draw(self, canvas, x, y)
    end
  end

  -- 1. Main Menu: add "Game Modes" and "Mods" buttons cleanly above "Exit"
  local UIMainMenu = rawget(_G, "UIMainMenu")
  if UIMainMenu then
    function UIMainMenu:buttonGameModes()
      ModLoader.openGameModesMenu(self.ui, "menu")
    end

    function UIMainMenu:buttonMods()
      ModLoader.openModManager(self.ui, "menu")
    end

    ModLoader.wrapMethod(UIMainMenu, "UIMainMenu", function(orig, self, ui)
      orig(self, ui)

      local app = rawget(_G, "TheApp")
      local s = (app and app.config and app.config.ui_scale) or 1
      local logical_h = app and app.config and math.floor(app.config.height / s) or 480

      local modes_count = #getSortedGameModes()
      local modes_label = modes_count > 0 and ("Game Modes (" .. modes_count .. ")") or "Game Modes"

      local mods_count = #discovered_mods
      local loaded_count = 0
      for _, m in ipairs(discovered_mods) do
        if m.loaded then loaded_count = loaded_count + 1 end
      end
      local mods_label
      if mods_count == 0 then
        mods_label = "Mods"
      elseif loaded_count == mods_count then
        mods_label = "Mods (" .. loaded_count .. ")"
      else
        mods_label = "Mods (" .. loaded_count .. " of " .. mods_count .. ")"
      end

      local exit_btn = self.buttons and self.buttons[#self.buttons]
      local insert_y = exit_btn and exit_btn.y or (20 + (self.no_menu_entries or 0) * 50)

      if self.height + 100 <= logical_h - 16 then
        -- Full height (e.g. 4K@3x, 1080p@2x): stack full-size "Game Modes" + "Mods" above "Exit"
        local btn_h = 40
        local step = btn_h + 10
        if exit_btn then
          exit_btn:setPosition(exit_btn.x, exit_btn.y + step * 2)
        end
        self:setSize(self.width, self.height + step * 2)

        self:addBevelPanel(20, insert_y, 160, btn_h, { red = 114, green = 158, blue = 132 })
            :setLabel(modes_label)
            :makeButton(0, 0, 160, btn_h, nil, self.buttonGameModes)
            :setTooltip("Launch QuackWorks Total-Conversion Game Modes")

        self:addBevelPanel(20, insert_y + step, 160, btn_h, Colours.PanelDefault)
            :setLabel(mods_label)
            :makeButton(0, 0, 160, btn_h, nil, self.buttonMods)
            :setTooltip("Manage QuackWorks mods (Ctrl+F9)")

        self.no_menu_entries = (self.no_menu_entries or 0) + 2
      else
        -- Compact height (640x480@1x): place "Modes" and "Mods" side-by-side in 1 row above "Exit"
        local btn_h = 30
        local step = btn_h + 8
        if exit_btn then
          exit_btn:setPosition(exit_btn.x, exit_btn.y + step)
        end
        self:setSize(self.width, self.height + step)

        self:addBevelPanel(20, insert_y, 78, btn_h, { red = 114, green = 158, blue = 132 })
            :setLabel("Modes")
            :makeButton(0, 0, 78, btn_h, nil, self.buttonGameModes)
            :setTooltip("Launch QuackWorks Total-Conversion Game Modes")

        self:addBevelPanel(102, insert_y, 78, btn_h, Colours.PanelDefault)
            :setLabel("Mods")
            :makeButton(0, 0, 78, btn_h, nil, self.buttonMods)
            :setTooltip("Manage QuackWorks mods (Ctrl+F9)")

        self.no_menu_entries = (self.no_menu_entries or 0) + 1
      end

      self:setDefaultPosition(0.5, 0.25)

      emitEvent("main_menu_ready", ui, self)
    end)
  end

  -- 2. In-game Menu Bar: add "Mod Manager (Ctrl+F9)" to Options + dedicated "Mods" menu
  local UIMenuBar = rawget(_G, "UIMenuBar")
  local UIMenu = rawget(_G, "UIMenu")
  if UIMenuBar and UIMenu then
    ModLoader.wrapMethod(UIMenuBar, "makeGameMenu", function(orig, self, app)
      orig(self, app)

      -- Also add Mod Manager entry to Options menu (menus[2]) for discoverability
      if self.menus and self.menus[2] and self.menus[2].menu then
        self.menus[2].menu:appendItem("  MOD MANAGER (Ctrl+F9)  ", function()
          ModLoader.openModManager(self.ui, "game")
        end)
      end

      -- Dedicated top-bar Mods menu
      local mods_menu = UIMenu()
      mods_menu:appendItem("  MOD MANAGER (Ctrl+F9)  ", function()
        ModLoader.openModManager(self.ui, "game")
      end)
      for _, action in ipairs(registered_menu_actions) do
        if action.active then
          appendActionToMenu(mods_menu, action)
        end
      end
      self._modloader_mods_menu = mods_menu
      self:addMenu("  MODS  ", mods_menu)
    end)

    -- Map Editor menu bar: expose Mod Manager in Options without injecting gameplay mod actions
    if type(UIMenuBar.makeMapeditorMenu) == "function" then
      ModLoader.wrapMethod(UIMenuBar, "makeMapeditorMenu", function(orig, self, app)
        orig(self, app)
        if self.menus and self.menus[2] and self.menus[2].menu then
          self.menus[2].menu:appendItem("  MOD MANAGER (Ctrl+F9)  ", function()
            ModLoader.openModManager(self.ui, "game")
          end)
        end
      end)
    end
  end

  -- 3. Keyboard dispatch: Ctrl+F9 Mod Manager + registered hotkeys + key_press event
  local UI = rawget(_G, "UI")
  if UI then
    ModLoader.wrapMethod(UI, "onKeyDown", function(orig, self, rawchar, modifiers, is_repeat)
      local app = self.app or rawget(_G, "TheApp")
      if app and app.moviePlayer and app.moviePlayer.playing then
        return orig(self, rawchar, modifiers, is_repeat)
      end
      if isTextOrHotkeyInputActive(self) then
        return orig(self, rawchar, modifiers, is_repeat)
      end

      local rawchar_t, key = self:_determineKeyPressed(rawchar, modifiers)
      if not rawchar_t then
        return orig(self, rawchar, modifiers, is_repeat)
      end

      local mods = normalizeModifiers(modifiers)

      -- Built-in Ctrl+F9 hotkey toggles Mod Manager (leaves unmodified F9 free for vanilla Policy)
      if not is_repeat and key == "f9" and mods.ctrl and not mods.alt and not mods.shift then
        ModLoader.openModManager(self, (app and app.world) and "game" or "menu")
        self.key_press_handled = true
        return true
      end

      -- Clean Escape / Q close when Mod Manager or Game Modes Hub is top-most
      if not is_repeat and (key == "escape" or key == "q") and next(mods) == nil then
        local UIConfirmDialog = rawget(_G, "UIConfirmDialog")
        if not (UIConfirmDialog and self:getWindow(UIConfirmDialog)) then
          local UIModManager = rawget(_G, "UIModManager")
          local UIGameModesMenu = rawget(_G, "UIGameModesMenu")
          local target = (UIGameModesMenu and self:getWindow(UIGameModesMenu))
            or (UIModManager and self:getWindow(UIModManager))
          if target then
            target:close()
            self.key_press_handled = true
            return true
          end
        end
      end

      -- Registered mod hotkeys (ignore key repeats)
      if not is_repeat then
        local in_game = (app and app.world ~= nil and not self.map_editor)
        for i = 1, #registered_hotkeys do
          local hk = registered_hotkeys[i]
          if hk.active and hk.key == key and modifiersMatch(hk.mods, mods) then
            if (not hk.ingame_only) or in_game then
              local ok, res = xpcall(hk.fn, debug.traceback, self, app)
              if not ok then
                recordModError(hk.mod_id, "hotkey:" .. hk.label, res)
              elseif res ~= false then
                self.key_press_handled = true
                return true
              end
            end
          end
        end
      end

      -- Generic key_press listeners
      if emitEvent("key_press", key, mods, self, rawchar, is_repeat) then
        self.key_press_handled = true
        return true
      end

      return orig(self, rawchar, modifiers, is_repeat)
    end)

    -- Window focus hook (SDL active event -> UI/GameUI:onWindowActive)
    if type(UI.onWindowActive) == "function" then
      ModLoader.wrapMethod(UI, "onWindowActive", function(orig, self, gain)
        local res = orig(self, gain)
        local focused = (gain == 1 or gain == true)
        if focused ~= last_window_focused then
          last_window_focused = focused
          emitEvent("window_focus", focused, self.app or rawget(_G, "TheApp"), self)
        end
        return res
      end)
    end

    -- Dock Manager & Quick-Bar window lifecycle hooks (UI:addWindow / UI:removeWindow)
    if type(UI.addWindow) == "function" then
      ModLoader.wrapMethod(UI, "addWindow", function(orig, self, win, ...)
        local res = orig(self, win, ...)
        local app = rawget(_G, "TheApp")
        if not reconciling_docks and app and self == app.ui and app.world and not ModLoader.isMapEditor(self) then
          if not (win and win.mod_transient) then
            reconcileDocks(self, false)
            local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
            local bar = UICorsixQuickBar and self:getWindow(UICorsixQuickBar)
            if bar and not bar.closed then
              bar:syncVisibilityAndContent(false)
            end
          end
        end
        return res
      end)
    end

    if type(UI.removeWindow) == "function" then
      ModLoader.wrapMethod(UI, "removeWindow", function(orig, self, win, ...)
        local res = orig(self, win, ...)
        local app = rawget(_G, "TheApp")
        if not dock_closing_internally and app and self == app.ui then
          if win and not win.mod_transient then
            closeDocksForHost(win)
            local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
            local bar = UICorsixQuickBar and self:getWindow(UICorsixQuickBar)
            if bar and not bar.closed then
              bar:syncVisibilityAndContent(false)
            end
          end
        end
        return res
      end)
    end
  end

  -- 4. App lifecycle hooks
  local function emitWorldExitedOnce(world, app)
    if not world or world == last_exited_world then
      return
    end
    last_exited_world = world
    last_active_game_mode_before_exit = active_game_mode
    deactivateCurrentGameMode(world, app and app.ui)
    clearMapOverlayCells()
    active_overlay_id = nil
    overlay_was_paused = false
    for k in pairs(overlay_pause_tokens) do
      overlay_pause_tokens[k] = nil
    end
    closeAllDockCards()
    dismissed_hosts = setmetatable({}, { __mode = "k" })
    if app and app.ui then
      closeTransientModWindows(app.ui)
    end
    emitEvent("world_exited", world, app)
  end

  local App = rawget(_G, "App")
  if App then
    if type(App.loadMainMenu) == "function" then
      ModLoader.wrapMethod(App, "loadMainMenu", function(orig, self, ...)
        if self.world then
          emitWorldExitedOnce(self.world, self)
        else
          closeAllDockCards()
          if self.ui then
            closeTransientModWindows(self.ui)
          end
        end
        last_active_game_mode_before_exit = nil
        pending_game_mode = nil
        pending_game_mode_set = false
        return orig(self, ...)
      end)
    end

    ModLoader.wrapMethod(App, "_loadLevel", function(orig, self, ...)
      local prev_world = self.world
      local prev_mode = active_game_mode or last_active_game_mode_before_exit
      local results = table.pack(orig(self, ...))
      if self.world and self.ui and self.world ~= prev_world then
        last_exited_world = nil
        local launch_mode = nil
        if pending_game_mode_set then
          launch_mode = pending_game_mode
        elseif prev_world ~= nil then
          launch_mode = prev_mode
        end
        pending_game_mode = nil
        pending_game_mode_set = false
        last_active_game_mode_before_exit = nil
        if ModLoader.isMapEditor(self.ui) then
          active_game_mode = nil
          closeAllDockCards()
          emitEvent("map_editor_ready", self.ui, self.world, self)
        else
          active_game_mode = nil
          emitEvent("world_created", self.world, self)
          emitEvent("game_ui_ready", self.ui, self.world, self)
          if launch_mode then
            activateGameModeInternal(launch_mode, self.world, self.ui, true)
            recordGameModeSnapshot(self.world, self.map, active_game_mode or "classic")
          end
          ensureHudBar(self.ui)
          reconcileDocks(self.ui, true)
        end
      end
      return unpack(results, 1, results.n)
    end)

    ModLoader.wrapMethod(App, "worldExited", function(orig, self, ...)
      if self.world then
        emitWorldExitedOnce(self.world, self)
      end
      return orig(self, ...)
    end)

    -- Hot-path zero-allocation tick wrapper
    local orig_app_tick = App.onTick
    local function hooked_app_tick(self, ...)
      local res = orig_app_tick(self, ...)
      if not (self.moviePlayer and self.moviePlayer.playing) then
        local ui = self.ui
        local world = self.world
        emitEvent("tick", self, world, ui)
        if world and ui and not ui.map_editor then
          -- Smooth 55fps drag tracking for active dock cards (zero allocations per tick)
          local dock_count = #active_docks
          if dock_count > 0 then
            for i = 1, dock_count do
              local rec = active_docks[i]
              local host = rec and rec.host
              local card = rec and rec.card
              if host and not host.closed and card and not card.closed then
                if host.x ~= rec.last_hx or host.y ~= rec.last_hy or host.width ~= rec.last_hw or host.height ~= rec.last_hh then
                  positionDockCard(rec)
                end
              end
            end
          end

          dock_tick_counter = dock_tick_counter + 1
          if dock_tick_counter >= 8 then
            dock_tick_counter = 0
            reconcileDocks(ui, true)
          end

          hud_tick_counter = hud_tick_counter + 1
          if hud_tick_counter >= 15 then
            hud_tick_counter = 0
            local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
            local bar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
            if bar and not bar.closed then
              bar:syncVisibilityAndContent(false)
            end
          end

          if active_overlay_id then
            overlay_tick_counter = overlay_tick_counter + 1
            if overlay_tick_counter >= 15 then
              overlay_tick_counter = 0
              paintActiveMapOverlay()
            end
          end
        end
      end
      return res
    end
    App.onTick = hooked_app_tick
    syncAppEventHandlers(orig_app_tick, hooked_app_tick)
  end

  -- 5. World tick hook (hot-path zero-allocation; respects pause & game speed; skipped in Map Editor)
  local World = rawget(_G, "World")
  if World then
    local orig_world_tick = World.onTick
    World.onTick = function(self, ...)
      local res = orig_world_tick(self, ...)
      local app = rawget(_G, "TheApp")
      local ui = app and app.ui
      if not (ui and ui.map_editor) then
        emitEvent("world_tick", self, app)
      end
      return res
    end
  end

  -- 6. SaveGame / LoadGame hooks (covers Save, QuickSave, Autosave, Load, QuickLoad)
  local orig_save_game = rawget(_G, "SaveGame")
  if type(orig_save_game) == "function" then
    _G["SaveGame"] = function(...)
      local app = rawget(_G, "TheApp")
      if app and app.world and not ModLoader.isMapEditor(app.ui) then
        recordGameModeSnapshot(app.world, app.map, active_game_mode or "classic")
      end
      emitEvent("save_pre", app)
      clearMapOverlayCells()
      closeAllDockCards()
      if app and app.ui then
        closeTransientModWindows(app.ui)
      end
      local ok, res = pcall(orig_save_game, ...)
      emitEvent("save_post", app, ok)
      if app and app.world and app.ui and not ModLoader.isMapEditor(app.ui) then
        ensureHudBar(app.ui)
        reconcileDocks(app.ui, true)
        if active_overlay_id then
          paintActiveMapOverlay()
        end
      end
      if not ok then
        error(res, 0)
      end
      return res
    end
  end

  local orig_load_game = rawget(_G, "LoadGame")
  if type(orig_load_game) == "function" then
    _G["LoadGame"] = function(...)
      local app = rawget(_G, "TheApp")
      local prev_world = app and app.world
      if prev_world then
        emitWorldExitedOnce(prev_world, app)
      end
      last_active_game_mode_before_exit = nil
      pending_game_mode = nil
      pending_game_mode_set = false
      local results = table.pack(orig_load_game(...))
      app = rawget(_G, "TheApp")
      if app and app.world and app.ui and app.world ~= prev_world then
        last_exited_world = nil
        pending_game_mode = nil
        pending_game_mode_set = false
        last_active_game_mode_before_exit = nil
        if ModLoader.isMapEditor(app.ui) then
          active_game_mode = nil
          closeAllDockCards()
          emitEvent("map_editor_ready", app.ui, app.world, app)
        else
          active_game_mode = nil
          local saved_mode = lookupGameModeSnapshot(app.world, app.map)
          emitEvent("world_loaded", app.world, app)
          emitEvent("game_ui_ready", app.ui, app.world, app)
          if saved_mode then
            activateGameModeInternal(saved_mode, app.world, app.ui, false)
          end
          ensureHudBar(app.ui)
          reconcileDocks(app.ui, true)
        end
      end
      return unpack(results, 1, results.n)
    end
  end
end

--------------------------------------------------------------------------------
-- Bootstrap Entrypoint
--------------------------------------------------------------------------------

function ModLoader._bootstrap(app)
  if bootstrapped then return end
  bootstrapped = true

  ModLoader.log(nil, "Bootstrapping QuackWorks Mod Loader...")
  resolveUserDataDir()
  discoverMods()
  installCoreHooks()
  loadEnabledMods()
  emitEvent("app_init", app or rawget(_G, "TheApp"))
  ModLoader.log(nil, "Ready. Discovered " .. #discovered_mods .. " mod(s) in " .. mods_dir)
end

-- Hook into App:init() right after all game classes & dialogs are loaded
-- (App:saveHotkeys runs at the end of App:init right before callback_after_movie -> loadMainMenu / --load).
do
  local App = rawget(_G, "App")
  if App then
    local orig_save_hotkeys = App.saveHotkeys
    App.saveHotkeys = function(self, ...)
      local results = table.pack(orig_save_hotkeys(self, ...))
      if not bootstrapped and self.good_install_folder and rawget(_G, "UIMainMenu") then
        local ok, err = xpcall(ModLoader._bootstrap, debug.traceback, self)
        if not ok then
          print("[ModLoader] FATAL bootstrap error: " .. tostring(err))
        end
      end
      return unpack(results, 1, results.n)
    end
  end
end

return ModLoader
