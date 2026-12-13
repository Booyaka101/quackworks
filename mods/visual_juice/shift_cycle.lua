-- Visual Juice & Floating Feedback: Dynamic Day/Night Shift Lighting Cycle
-- Renders subtle, GPU-cheap atmospheric shift tints via TH.sheet + DrawFlags.Alpha75
-- strictly ABOVE the hospital map and strictly BELOW all UI windows & dialogs
-- (registered on ModLoader.registerWorldCanvasLayer at order = 10).
-- 100% strict.lua & persistance.lua compliant (zero fields on engine objects).

local M = {}

local MOD_ID = "visual_juice"
local SETTINGS_FILE = "shift_settings.lua"

local MODES = {
  { id = "visual",      label = "Visual Only", short = "Visual" },
  { id = "night_bonus", label = "Night Bonus", short = "Night Bonus" },
  { id = "off",         label = "OFF",         short = "OFF" },
}

local SHIFTS = {
  morning = {
    id = "morning",
    label = "Morning Shift",
    short = "Morning",
    sprite = 1,
    color = { red = 196, green = 154, blue = 68 },
    desc = "Days 1-5: Warm sunrise glow across the wards.",
  },
  day = {
    id = "day",
    label = "Day Shift",
    short = "Day",
    sprite = nil, -- crystal clear vanilla daylight (0 draw cost)
    color = { red = 68, green = 128, blue = 176 },
    desc = "Days 6-15: Bright clear hospital daylight.",
  },
  evening = {
    id = "evening",
    label = "Evening Shift",
    short = "Evening",
    sprite = 2,
    color = { red = 186, green = 102, blue = 52 },
    desc = "Days 16-20: Warm amber evening lighting.",
  },
  night = {
    id = "night",
    label = "Night Shift",
    short = "Night",
    sprite = 3,
    color = { red = 52, green = 78, blue = 148 },
    desc = "Days 21-31: Cool midnight wards (+25% night cures in Bonus mode).",
  },
}

local PREVIEW_ORDER = { nil, "night", "evening", "morning", "day" }

-- Persisted settings
local mode_idx = 1 -- default: Visual Only

-- Transient runtime state (NEVER persisted onto engine objects)
local preview_idx = 1 -- 1 = Auto (follows world.game_date)
local cached_sheet = nil
local cached_palette = nil
local cached_target = nil
local draw_opts = { flags = 8, scaleFactor = 1 } -- DrawFlags.Alpha75 = 8 (25% opacity)
local last_drawn_shift = nil
local draw_count = 0
local logged_sheet_error = false

local SPRITE_SIZE = 32

function M.loadSettings()
  local loaded = ModLoader.loadData(MOD_ID, SETTINGS_FILE)
  if type(loaded) == "table" and type(loaded.mode) == "string" then
    for i, m in ipairs(MODES) do
      if m.id == loaded.mode then
        mode_idx = i
        break
      end
    end
  end
end

function M.saveSettings()
  local m = MODES[mode_idx] or MODES[1]
  ModLoader.saveData(MOD_ID, { mode = m.id }, SETTINGS_FILE)
end

function M.getMode()
  return MODES[mode_idx] or MODES[1]
end

function M.getModeId()
  return M.getMode().id
end

function M.setMode(id)
  for i, m in ipairs(MODES) do
    if m.id == id then
      mode_idx = i
      M.saveSettings()
      if ModLoader and ModLoader.refreshHudBar then
        ModLoader.refreshHudBar()
      end
      return true
    end
  end
  return false
end

function M.cycleMode()
  mode_idx = (mode_idx % #MODES) + 1
  M.saveSettings()
  local w = TheApp and TheApp.world
  if w and w.updateSpawnDates then
    pcall(w.updateSpawnDates, w)
  end
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
  return M.getMode()
end

function M.getPreviewShiftId()
  return PREVIEW_ORDER[preview_idx]
end

function M.setPreviewShift(shift_id)
  if shift_id == nil then
    preview_idx = 1
  else
    for i = 2, #PREVIEW_ORDER do
      if PREVIEW_ORDER[i] == shift_id then
        preview_idx = i
        break
      end
    end
  end
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
end

function M.cyclePreviewShift()
  preview_idx = (preview_idx % #PREVIEW_ORDER) + 1
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
  return PREVIEW_ORDER[preview_idx]
end

-- Determine current shift from preview override or world.game_date:dayOfMonth()
-- Days 1-5 = Morning, 6-15 = Day, 16-20 = Evening, 21-31 = Night
function M.getCurrentShift(world)
  local ov = PREVIEW_ORDER[preview_idx]
  if ov and SHIFTS[ov] then
    return SHIFTS[ov]
  end
  local w = world or (TheApp and TheApp.world)
  local day = 10
  if w and w.game_date and w.game_date.dayOfMonth then
    local ok, d = pcall(w.game_date.dayOfMonth, w.game_date)
    if ok and type(d) == "number" then
      day = d
    end
  end
  if day <= 5 then
    return SHIFTS.morning
  elseif day <= 15 then
    return SHIFTS.day
  elseif day <= 20 then
    return SHIFTS.evening
  else
    return SHIFTS.night
  end
end

function M.isNightBonusActive(world)
  if M.getModeId() ~= "night_bonus" then return false end
  local shift = M.getCurrentShift(world)
  return shift.id == "night"
end

-- Resolve CorsixTH's native TH C module via require("TH") (not global _G.TH!)
local function getTH()
  local ok, mod = pcall(require, "TH")
  if ok and type(mod) == "table" then
    return mod
  end
  return rawget(_G, "TH")
end

-- Build a Bullfrog complex-chunk solid-color SPRITE_SIZE x SPRITE_SIZE sprite (32 literal pixels per row)
local function buildSolidSpriteData(color_idx)
  local row = string.char(SPRITE_SIZE) .. string.rep(string.char(color_idx), SPRITE_SIZE)
  return string.rep(row, SPRITE_SIZE)
end

-- Lazily construct a tiny 32x32 3-tint TH.sheet in memory (zero external asset files required!)
local function ensureTintSheet(video)
  if not video then return nil end
  if cached_sheet and cached_target == video then
    return cached_sheet
  end
  local th = getTH()
  if not th or not th.palette or not th.sheet then
    return nil
  end
  local ok, sheet_or_err, pal = pcall(function()
    -- 768-byte 6-bit base palette (identical to graphics.lua bootstrap_font.pal) + exact 8-bit setEntry overrides
    local p = th.palette(string.rep("\0\0\0", 256), false)
    p:setEntry(1, 232, 186, 92)      -- Morning Shift: warm sunrise gold
    p:setEntry(2, 208, 108, 42)      -- Evening Shift: warm amber twilight
    p:setEntry(3, 18, 34, 108)       -- Night Shift: cool deep midnight blue
    p:setEntry(255, 0xFF, 0x00, 0xFF) -- Transparent key

    local s1 = buildSolidSpriteData(1)
    local s2 = buildSolidSpriteData(2)
    local s3 = buildSolidSpriteData(3)
    local stride = #s1
    local tab = string.pack("<I4BB", 0, 0, 0)
      .. string.pack("<I4BB", 0, SPRITE_SIZE, SPRITE_SIZE)
      .. string.pack("<I4BB", stride, SPRITE_SIZE, SPRITE_SIZE)
      .. string.pack("<I4BB", stride * 2, SPRITE_SIZE, SPRITE_SIZE)
    local dat = s1 .. s2 .. s3

    local s = th.sheet()
    s:setPalette(p)
    assert(s:load(tab, dat, true, video), "shift_cycle tint sheet load failed")
    return s, p
  end)
  if ok and sheet_or_err then
    cached_sheet = sheet_or_err
    cached_palette = pal
    cached_target = video
    logged_sheet_error = false
    return cached_sheet
  elseif not logged_sheet_error then
    logged_sheet_error = true
    if ModLoader and ModLoader.log then
      ModLoader.log(MOD_ID, "ShiftCycle tint sheet error: " .. tostring(sheet_or_err))
    end
  end
  return nil
end

-- World-space canvas layer callback (order = 10: directly over map, strictly below badges/popups/UI)
function M.draw(canvas, ui, world, app)
  if M.getModeId() == "off" then return end
  if not canvas or not ui or not world or not app or not app.config then return end
  local shift = M.getCurrentShift(world)
  if not shift or not shift.sprite then
    last_drawn_shift = "day"
    return
  end

  local sheet = ensureTintSheet(app.video or canvas)
  if not sheet then return end

  local scr_w = app.config.width or 640
  local scr_h = app.config.height or 480
  local df = rawget(_G, "DrawFlags")
  draw_opts.flags = (df and df.Alpha75) or 8
  draw_opts.scaleFactor = math.max(1, math.ceil(math.max(scr_w, scr_h) / SPRITE_SIZE))

  sheet:draw(canvas, shift.sprite, 0, 0, draw_opts)
  last_drawn_shift = shift.id
  draw_count = draw_count + 1
end

function M.getDrawStats()
  return draw_count, last_drawn_shift
end

function M.onWorldExited()
  preview_idx = 1
  cached_sheet = nil
  cached_palette = nil
  cached_target = nil
  last_drawn_shift = nil
  draw_count = 0
end

return M
