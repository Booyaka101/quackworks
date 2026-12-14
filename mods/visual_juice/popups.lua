-- Visual Juice & Floating Feedback: Popup Engine, Renderer & Quick-Speed Controller
-- 100% strict.lua & persistance.lua compliant:
--   - All active popups live in a module-local transient array (cleared on world_exited & save_pre).
--   - Zero fields or closures ever stored on World, Hospital, Entity, or GameUI.

local MOD_ID = "visual_juice"
local SETTINGS_FILE = "settings.lua"
local MAX_POPUPS = 8
local MAX_SCREEN_POPUPS = 2
local DEDUP_TICKS = 35
local TICK_SECONDS = 0.018 -- CorsixTH ticks at ~55 Hz (18ms per tick)

local M = {}

-- Distinct Theme Hospital palette (emerald cash, gold promotions/medals, sky-blue repairs, amber mutators/contracts, crimson triage)
local COLORS = {
  green  = { red = 46,  green = 196, blue = 114 }, -- Emerald: cures & cash payouts
  mint   = { red = 62,  green = 190, blue = 154 }, -- Soft emerald: diagnosis fees
  gold   = { red = 242, green = 192, blue = 54  }, -- Gold: promotions, medals, VIP rewards
  cyan   = { red = 66,  green = 186, blue = 236 }, -- Sky-blue: machine repairs & research
  blue   = { red = 84,  green = 152, blue = 236 }, -- Blue: info & upgrades
  amber  = { red = 236, green = 152, blue = 48  }, -- Amber: Rush mutators & Rival contracts
  orange = { red = 236, green = 142, blue = 56  }, -- Orange alias
  purple = { red = 182, green = 118, blue = 232 }, -- Purple: specialist qualifications
  red    = { red = 224, green = 74,  blue = 82  }, -- Crimson: urgent triage & alerts
  white  = { red = 220, green = 226, blue = 240 },
}

local DURATION_PRESETS = {
  { id = "short",  label = "Short (1.0s)",  seconds = 1.0 },
  { id = "normal", label = "Normal (1.4s)", seconds = 1.4 },
  { id = "long",   label = "Long (2.0s)",   seconds = 2.0 },
}

local SCALE_PRESETS = {
  { id = "compact", label = "Compact", pad_x = 5,  pad_y = 2, rise_px = 24, accent_w = 3 },
  { id = "normal",  label = "Normal",  pad_x = 9,  pad_y = 4, rise_px = 34, accent_w = 4 },
  { id = "large",   label = "Large",   pad_x = 13, pad_y = 6, rise_px = 44, accent_w = 5 },
}

-- Persisted user settings
local settings = {
  enabled = true,
  show_cash = true,
  show_repairs = true,
  show_staff_vip = true,
  show_cross_mod = true,
  duration_idx = 2, -- Normal (1.4s)
  scale_idx = 1,    -- Compact
}

-- Transient runtime state (cleared on world_exited & save_pre)
local popups = {}
local recent_texts = {}
local tick_counter = 0
local cached_font = nil
local cached_font_scale = nil
local turbo_5x_active = false
local turbo_paused = false
local turbo_restore_after_save = false
local internal_speed_change = false

-- Safe string unwrap + Font01V character sanitizer (delegates to ModLoader.sanitizeFont01V if available)
local function sanitizeText(val)
  local s
  if ModLoader and ModLoader.unwrapString then
    s = ModLoader.unwrapString(val, "")
  else
    s = val ~= nil and tostring(val) or ""
  end
  if ModLoader and ModLoader.sanitizeFont01V then
    s = ModLoader.sanitizeFont01V(s)
  else
    -- Replace Font01V-unsafe glyphs (|, /, [, ], <, >, ~) cleanly
    s = s:gsub("|", "-"):gsub("/", " "):gsub("%[", "("):gsub("%]", ")"):gsub("[<>~]", "")
  end
  s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if #s > 48 then
    s = s:sub(1, 45) .. "..."
  end
  return s
end

function M.formatNumber(n)
  local val = math.floor(tonumber(n) or 0)
  local neg = val < 0
  if neg then val = -val end
  local s = tostring(val)
  local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return neg and ("-" .. formatted) or formatted
end

function M.loadSettings()
  local loaded = ModLoader.loadData(MOD_ID, SETTINGS_FILE)
  if type(loaded) == "table" then
    if loaded.enabled ~= nil then settings.enabled = loaded.enabled == true end
    if loaded.show_cash ~= nil then settings.show_cash = loaded.show_cash == true end
    if loaded.show_repairs ~= nil then settings.show_repairs = loaded.show_repairs == true end
    if loaded.show_staff_vip ~= nil then settings.show_staff_vip = loaded.show_staff_vip == true end
    if loaded.show_cross_mod ~= nil then settings.show_cross_mod = loaded.show_cross_mod == true end
    local d = math.floor(tonumber(loaded.duration_idx) or 2)
    settings.duration_idx = math.max(1, math.min(#DURATION_PRESETS, d))
    local sc = math.floor(tonumber(loaded.scale_idx) or 1)
    settings.scale_idx = math.max(1, math.min(#SCALE_PRESETS, sc))
  end
end

function M.saveSettings()
  local ok, err = ModLoader.saveData(MOD_ID, {
    enabled = settings.enabled,
    show_cash = settings.show_cash,
    show_repairs = settings.show_repairs,
    show_staff_vip = settings.show_staff_vip,
    show_cross_mod = settings.show_cross_mod,
    duration_idx = settings.duration_idx,
    scale_idx = settings.scale_idx,
  }, SETTINGS_FILE)
  if not ok then
    ModLoader.log(MOD_ID, "Warning: failed to save settings.lua: " .. tostring(err))
  end
end

function M.getSettings()
  return settings
end

function M.getDurationPreset()
  return DURATION_PRESETS[settings.duration_idx] or DURATION_PRESETS[2]
end

function M.getScalePreset()
  return SCALE_PRESETS[settings.scale_idx] or SCALE_PRESETS[1]
end

function M.cycleDuration()
  settings.duration_idx = (settings.duration_idx % #DURATION_PRESETS) + 1
  M.saveSettings()
end

function M.cycleScale()
  settings.scale_idx = (settings.scale_idx % #SCALE_PRESETS) + 1
  M.saveSettings()
end

function M.toggleSetting(key)
  if settings[key] ~= nil and type(settings[key]) == "boolean" then
    settings[key] = not settings[key]
    if key == "enabled" and not settings.enabled then
      M.clearPopups()
    end
    M.saveSettings()
  end
end

local function isCategoryEnabled(category)
  if not settings.enabled then return false end
  if category == "cash" then return settings.show_cash end
  if category == "repairs" then return settings.show_repairs end
  if category == "staff" then return settings.show_staff_vip end
  if category == "cross_mod" then return settings.show_cross_mod end
  return true
end

local function resolveColor(color)
  if type(color) == "string" then
    return COLORS[color:lower()] or COLORS.white
  elseif type(color) == "table" and color.red and color.green and color.blue then
    return {
      red = math.max(0, math.min(255, math.floor(color.red))),
      green = math.max(0, math.min(255, math.floor(color.green))),
      blue = math.max(0, math.min(255, math.floor(color.blue))),
    }
  end
  return COLORS.white
end

local function isFiniteCoord(n)
  return type(n) == "number" and n == n and n > -1e6 and n < 1e6
end

-- Resolve popup anchor (captures pure numeric world tile coords at spawn time so
-- even if the entity leaves or is destroyed mid-flight, the popup finishes cleanly)
local function resolveAnchor(opts)
  if opts.screen == true then
    return nil, nil, true
  end
  local ent = opts.entity
  if type(ent) == "table" then
    if isFiniteCoord(ent.tile_x) and isFiniteCoord(ent.tile_y) then
      return ent.tile_x, ent.tile_y, false
    end
    if ent.getRoom then
      local ok, room = pcall(ent.getRoom, ent)
      if ok and type(room) == "table" and isFiniteCoord(room.x) and isFiniteCoord(room.y)
          and isFiniteCoord(room.width) and isFiniteCoord(room.height) then
        return room.x + room.width * 0.5, room.y + room.height * 0.5, false
      end
    end
  end
  local room = opts.room
  if type(room) == "table" and isFiniteCoord(room.x) and isFiniteCoord(room.y)
      and isFiniteCoord(room.width) and isFiniteCoord(room.height) then
    return room.x + room.width * 0.5, room.y + room.height * 0.5, false
  end
  if isFiniteCoord(opts.tile_x) and isFiniteCoord(opts.tile_y) then
    return opts.tile_x, opts.tile_y, false
  end
  if isFiniteCoord(opts.x) and isFiniteCoord(opts.y) then
    return opts.x, opts.y, false
  end
  return nil, nil, true
end

-- Spawn a floating popup (caps active popups at MAX_POPUPS)
function M.spawn(opts)
  if type(opts) ~= "table" then return false end
  if not TheApp or not TheApp.world or not TheApp.ui then return false end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(TheApp.ui) then return false end
  if TheApp.ui.map_editor then return false end

  local category = opts.category or "cross_mod"
  if not opts.force and not isCategoryEnabled(category) then return false end

  local text = sanitizeText(opts.text)
  if text == "" then return false end
  -- Suppress noisy zero-dollar cash popups (e.g. "+$0", "-$0", "$0")
  if text:match("^[+-]?%$0$") or text:match("^[+-]?%$0%s") then return false end

  local tx, ty, is_screen = resolveAnchor(opts)
  -- Deduplicate identical popup text within DEDUP_TICKS (~0.6s)
  local prev_tick = recent_texts[text]
  if prev_tick and (tick_counter - prev_tick) < DEDUP_TICKS then
    return false
  end
  recent_texts[text] = tick_counter

  local duration_sec = tonumber(opts.duration) or M.getDurationPreset().seconds
  local max_ticks = math.max(20, math.floor(duration_sec / TICK_SECONDS + 0.5))

  -- Cap concurrent screen-banner popups at MAX_SCREEN_POPUPS (drop oldest screen banner)
  if is_screen then
    local screen_count = 0
    for i = 1, #popups do
      if popups[i].is_screen then
        screen_count = screen_count + 1
      end
    end
    while screen_count >= MAX_SCREEN_POPUPS do
      local removed = false
      for i = 1, #popups do
        if popups[i].is_screen then
          table.remove(popups, i)
          screen_count = screen_count - 1
          removed = true
          break
        end
      end
      if not removed then break end
    end
  end

  -- Compute stack offset so simultaneous popups near the same anchor don't overlap
  local stack_slot = 0
  for _, p in ipairs(popups) do
    if p.age < 28 then
      if is_screen and p.is_screen then
        stack_slot = stack_slot + 1
      elseif not is_screen and not p.is_screen and tx and p.tile_x then
        local dx = math.abs(tx - p.tile_x)
        local dy = math.abs(ty - p.tile_y)
        if dx <= 2.5 and dy <= 2.5 then
          stack_slot = stack_slot + 1
        end
      end
    end
  end

  -- Enforce MAX_POPUPS cap cleanly (drop oldest)
  while #popups >= MAX_POPUPS do
    table.remove(popups, 1)
  end

  popups[#popups + 1] = {
    text = text,
    color = resolveColor(opts.color),
    tile_x = tx,
    tile_y = ty,
    is_screen = is_screen,
    age = 0,
    max_age = max_ticks,
    stack_slot = stack_slot,
  }
  return true
end

function M.getPopupCount()
  return #popups
end

function M.getPopups()
  return popups
end

function M.clearPopups()
  popups = {}
  recent_texts = {}
end

function M.onTick()
  tick_counter = tick_counter + 1
  if #popups == 0 then return end
  for i = #popups, 1, -1 do
    local p = popups[i]
    p.age = p.age + 1
    if p.age >= p.max_age then
      table.remove(popups, i)
    end
  end
end

local function getPopupFont(ui)
  local s = (TheApp and TheApp.config and TheApp.config.ui_scale) or 1
  if not cached_font or cached_font_scale ~= s then
    if ui and ui.app and ui.app.gfx and ui.app.gfx.loadFontAndSpriteTable then
      cached_font = ui.app.gfx:loadFontAndSpriteTable(
        "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
      )
      cached_font_scale = s
    end
  end
  return cached_font
end

local function hasFullscreenWindowOpen(ui)
  if not ui or not ui.windows then return false end
  local UIFullscreenClass = rawget(_G, "UIFullscreen")
  if not UIFullscreenClass then return false end
  for _, win in ipairs(ui.windows) do
    if not win.closed and class.is(win, UIFullscreenClass) then
      return true
    end
  end
  return false
end

local function scaleColor(col, factor)
  return math.max(0, math.min(255, math.floor(col.red * factor))),
         math.max(0, math.min(255, math.floor(col.green * factor))),
         math.max(0, math.min(255, math.floor(col.blue * factor)))
end

-- Draw all active popups cleanly on top of the game world
function M.draw(ui, canvas)
  if not settings.enabled or #popups == 0 then return end
  if not ui or not canvas or ui.map_editor then return end
  if hasFullscreenWindowOpen(ui) then return end

  local font = getPopupFont(ui)
  if not font then return end

  local video = TheApp and TheApp.video
  if not video or not video.mapRGB then return end

  local s = (TheApp and TheApp.config and TheApp.config.ui_scale) or 1
  local scr_w = (TheApp and TheApp.config and TheApp.config.width) or 640
  local scr_h = (TheApp and TheApp.config and TheApp.config.height) or 480
  local preset = M.getScalePreset()

  local pad_x = preset.pad_x * s
  local pad_y = preset.pad_y * s
  local accent_w = preset.accent_w * s
  local border = s
  local rise_total = preset.rise_px * s
  local gap_x = 8 * s
  local gap_y = 8 * s
  local min_y = ((ModLoader and ModLoader.getHudSafeTopY and ModLoader.getHudSafeTopY(ui)) or 26) * s
  local max_y = scr_h - 62 * s

  -- Track placed screen rects during this frame so simultaneous popups NEVER overlap
  local placed = {}

  for _, p in ipairs(popups) do
    local t = p.age / math.max(1, p.max_age)
    -- Smooth ease-out rise
    local ease = 1.0 - (1.0 - t) * (1.0 - t)
    local rise = math.floor(ease * rise_total)

    -- Soft dim during final 30% of lifetime
    local fade = 1.0
    if t > 0.70 then
      fade = math.max(0.35, 1.0 - ((t - 0.70) / 0.30) * 0.65)
    end

    local tw, th = font:sizeOf(p.text)
    if not tw or tw <= 0 then tw = #p.text * 7 * s end
    if not th or th <= 0 then th = 12 * s end

    local pill_w = tw + pad_x * 2 + accent_w + border * 2
    local pill_h = th + pad_y * 2 + border * 2

    local cx, cy
    if not p.is_screen and p.tile_x and p.tile_y and ui.WorldToScreen then
      local sx, sy = ui:WorldToScreen(p.tile_x, p.tile_y)
      if isFiniteCoord(sx) and isFiniteCoord(sy) then
        -- Anchor above the entity/room head, scaling cleanly with both zoom_factor and ui_scale
        local zoom = (type(ui.zoom_factor) == "number" and ui.zoom_factor > 0.1) and ui.zoom_factor or 1.0
        cx = math.floor(sx)
        cy = math.floor(sy - 34 * zoom - 6 * s)
      end
    end

    -- Fallback to clean upper-left / upper-center viewport area when screen-anchored or off-screen
    if not cx or not cy or cx < -pill_w or cx > scr_w + pill_w or cy < -pill_h or cy > scr_h + pill_h then
      cx = math.floor(scr_w * 0.5)
      cy = math.floor(scr_h * 0.18)
    end

    local stack_offset = p.stack_slot * (pill_h + gap_y)
    local px = math.floor(cx - pill_w * 0.5)
    local py = math.floor(cy - pill_h * 0.5 - rise - stack_offset)

    -- Clamp cleanly inside viewport (below top menu bar and above bottom panel)
    local clamp_max_y = math.max(min_y, max_y - pill_h)
    if px < 8 * s then px = 8 * s end
    if px + pill_w > scr_w - 8 * s then px = scr_w - 8 * s - pill_w end
    if py < min_y then py = min_y end
    if py > clamp_max_y then py = clamp_max_y end

    -- Resolve any screen-space overlap against already-placed popups (shift upward, or downward if near top)
    for _ = 1, 8 do
      local collided = nil
      for _, other in ipairs(placed) do
        local overlap_x = (px < other.x + other.w + gap_x) and (px + pill_w + gap_x > other.x)
        local overlap_y = (py < other.y + other.h + gap_y) and (py + pill_h + gap_y > other.y)
        if overlap_x and overlap_y then
          collided = other
          break
        end
      end
      if not collided then break end
      local try_up = collided.y - pill_h - gap_y
      if try_up >= min_y then
        py = try_up
      else
        py = math.min(clamp_max_y, collided.y + collided.h + gap_y)
      end
    end
    placed[#placed + 1] = { x = px, y = py, w = pill_w, h = pill_h }

    local shadow_col = video:mapRGB(10, 12, 20)
    local border_r, border_g, border_b = scaleColor(p.color, 0.55 * fade)
    local border_col = video:mapRGB(border_r, border_g, border_b)
    local bg_r = math.floor(24 * fade)
    local bg_g = math.floor(30 * fade)
    local bg_b = math.floor(48 * fade)
    local bg_col = video:mapRGB(bg_r, bg_g, bg_b)
    local acc_r, acc_g, acc_b = scaleColor(p.color, fade)
    local acc_col = video:mapRGB(acc_r, acc_g, acc_b)

    -- Drop shadow
    canvas:drawRect(shadow_col, px + 2 * s, py + 2 * s, pill_w, pill_h)
    -- Colored border
    canvas:drawRect(border_col, px, py, pill_w, pill_h)
    -- Dark interior
    canvas:drawRect(bg_col, px + border, py + border, pill_w - border * 2, pill_h - border * 2)
    -- Left accent bar
    canvas:drawRect(acc_col, px + border, py + border, accent_w, pill_h - border * 2)
    -- Crisp label (vertically centered inside pill interior)
    local inner_h = pill_h - border * 2
    font:draw(canvas, p.text, px + border + accent_w + pad_x, py + border, tw + pad_x, inner_h, "left")
  end
end

-- Spawn sample popups cleanly spread over visible hospital areas around the viewport
function M.spawnTestPopups()
  local ui = TheApp and TheApp.ui
  local scr_w = (TheApp and TheApp.config and TheApp.config.width) or 640
  local scr_h = (TheApp and TheApp.config and TheApp.config.height) or 480

  local function worldPointAt(fx, fy)
    if ui and ui.ScreenToWorld then
      local ok, wx, wy = pcall(ui.ScreenToWorld, ui, scr_w * fx, scr_h * fy)
      if ok and type(wx) == "number" and type(wy) == "number" then
        return wx, wy
      end
    end
    return nil, nil
  end

  local x1, y1 = worldPointAt(0.20, 0.34)
  local x2, y2 = worldPointAt(0.80, 0.34)
  local x3, y3 = worldPointAt(0.20, 0.62)

  M.spawn({ text = "+$450 CURED!", color = "green", tile_x = x1, tile_y = y1, category = "cash", force = true })
  M.spawn({ text = "REPAIRED!", color = "cyan", tile_x = x2, tile_y = y2, category = "repairs", force = true })
  M.spawn({ text = "PROMOTED! CONSULTANT", color = "gold", tile_x = x3, tile_y = y3, category = "staff", force = true })
end

--------------------------------------------------------------------------------
-- Quick Speed Controls (Tactical Slow / Normal / Turbo 5x)
--------------------------------------------------------------------------------
function M.getSpeedMode()
  local world = TheApp and TheApp.world
  if not world then return "normal" end
  if turbo_5x_active and world.hours_per_tick == 2 and world.tick_rate == 1 then
    return "turbo"
  end
  if world.isCurrentSpeed and world:isCurrentSpeed("Slower") then
    return "slow"
  end
  if world.isCurrentSpeed and world:isCurrentSpeed("Pause") then
    return "paused"
  end
  return "normal"
end

function M.setSpeedMode(mode, _ui)
  local world = TheApp and TheApp.world
  if not world or (world.mustPause and world:mustPause()) then
    return false
  end
  internal_speed_change = true
  turbo_paused = false
  if mode == "turbo" then
    world:setSpeed("And then some more")
    world.prev_speed = "And then some more"
    world.hours_per_tick = 2
    world.tick_rate = 1
    turbo_5x_active = true
  elseif mode == "slow" then
    turbo_5x_active = false
    world:setSpeed("Slower")
  else
    turbo_5x_active = false
    world:setSpeed("Normal")
  end
  internal_speed_change = false
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
  return true
end

function M.onExternalSetSpeed(world, new_speed)
  if internal_speed_change then return end
  if new_speed == "Pause" then
    if turbo_5x_active then
      turbo_paused = true
      turbo_5x_active = false
      if world then
        -- World:getCurrentSpeed() returns nil for custom {2, 1}, so restore prev_speed after orig()
        world.prev_speed = "And then some more"
      end
    end
    return
  end
  if turbo_paused and new_speed == "And then some more" then
    turbo_paused = false
    if world then
      world.prev_speed = "And then some more"
      world.hours_per_tick = 2
      world.tick_rate = 1
      turbo_5x_active = true
    end
    return
  end
  turbo_paused = false
  turbo_5x_active = false
end

function M.onSavePre()
  M.clearPopups()
  -- Restore vanilla tick_rate entry before persist.dump so savegame stays 100% vanilla-clean
  local world = TheApp and TheApp.world
  local is_paused = world and world.isPaused and world:isPaused()
  if turbo_5x_active and world and not is_paused then
    turbo_restore_after_save = true
    internal_speed_change = true
    world.hours_per_tick = 1
    world.tick_rate = 1
    internal_speed_change = false
  else
    turbo_restore_after_save = false
  end
end

function M.onSavePost()
  local world = TheApp and TheApp.world
  local is_paused = world and world.isPaused and world:isPaused()
  if turbo_restore_after_save and turbo_5x_active and world and not is_paused
      and not (world.mustPause and world:mustPause()) then
    world.hours_per_tick = 2
    world.tick_rate = 1
  end
  turbo_restore_after_save = false
end

function M.onWorldExited()
  M.clearPopups()
  turbo_5x_active = false
  turbo_paused = false
  turbo_restore_after_save = false
end

return M
