-- Overhead In-World Room Status Badges & Epidemic Infected Markers.
-- Renders via ModLoader.registerWorldCanvasLayer (order = 50): above map, below all UI windows.
-- 100% Font01V-safe ASCII (no | / [ ] characters), zero allocations on hot path where feasible.

local state = ModLoader.requireModFile("director_qol", "state.lua")

local M = {}

local badge_font = nil
local cached_scale = nil

local function getBadgeFont(app)
  local s = (app and app.config and app.config.ui_scale) or 1
  if badge_font and cached_scale == s then
    return badge_font
  end
  if app and app.gfx and app.gfx.loadFontAndSpriteTable then
    local ok, f = pcall(app.gfx.loadFontAndSpriteTable, app.gfx, "QData", "Font01V", nil, nil, { apply_ui_scale = true })
    if ok and f then
      badge_font = f
      cached_scale = s
      return badge_font
    end
  end
  return nil
end

local function worldToScreen(ui, wx, wy)
  if ModLoader and ModLoader.worldToScreen then
    return ModLoader.worldToScreen(ui, wx, wy)
  end
  if ui and ui.WorldToScreen then
    return ui:WorldToScreen(wx, wy)
  end
  return nil, nil
end

local function drawPill(canvas, font, s, sx, sy, text, bg_r, bg_g, bg_b, sw, sh)
  if not sx or not sy then
    return
  end
  local char_w = 6 * s
  local pw = math.max(46 * s, (#text * char_w) + 12 * s)
  local ph = 13 * s
  local bx = math.floor(sx - pw / 2)
  local by = math.floor(sy - ph)

  -- Skip badges outside visible screen viewport
  if bx + pw < 0 or by + ph < 24 * s or bx > sw or by > sh - 48 * s then
    return
  end

  local border = canvas:mapRGB(24, 18, 36)
  local fill = canvas:mapRGB(bg_r, bg_g, bg_b)
  canvas:drawRect(border, bx - s, by - s, pw + 2 * s, ph + 2 * s)
  canvas:drawRect(fill, bx, by, pw, ph)
  if font and font.draw then
    font:draw(canvas, text, bx, by + 2 * s, pw, 0)
  end
end

local function getRoomAlertBadge(room)
  if not room or not room.is_active or room.crashed or not room.built then
    return nil
  end
  -- 1. Highest priority: smoking machine (<4 uses)
  if room.objects then
    for obj, _ in pairs(room.objects) do
      if obj.isMachine and obj:isMachine() and not obj.master and obj.strength and obj.strength > 0 then
        local rem = obj.getRemainingUses and obj:getRemainingUses() or (obj.strength - (obj.times_used or 0))
        if rem < 4 then
          return "SMOKING!", 198, 42, 42
        end
      end
    end
  end

  -- 2. Unstaffed active room with waiting patients (or GP office)
  local qsize = (room.door and room.door.queue and room.door.queue.reportedSize)
      and room.door.queue:reportedSize() or 0
  if room.getRequiredStaffCriteria and room.getMissingStaff then
    local req = room:getRequiredStaffCriteria()
    if req and next(req) ~= nil then
      local missing = room:getMissingStaff(req)
      local waiting = qsize + (room.getPatientCount and room:getPatientCount() or 0)
      if waiting > 0 or (room.room_info and room.room_info.id == "gp") then
        if (missing.Doctor or 0) > 0 or (missing.Surgeon or 0) > 0
            or (missing.Psychiatrist or 0) > 0 or (missing.Researcher or 0) > 0 then
          return "NO DOC", 204, 118, 22
        elseif (missing.Nurse or 0) > 0 then
          return "NO NURSE", 204, 118, 22
        elseif (missing.Handyman or 0) > 0 or (missing.Receptionist or 0) > 0 then
          return "NO STAFF", 204, 118, 22
        end
      end
    end
  end

  -- 3. Severe queue bottleneck (5+ patients)
  if qsize >= 5 then
    return "QUEUE " .. tostring(qsize), 188, 72, 34
  end

  return nil
end

function M.collectActiveBadges(world, hospital)
  local badges = {}
  if not world or not hospital then
    return badges
  end

  if world.rooms then
    for _, room in pairs(world.rooms) do
      if room.hospital == hospital and room.x and room.y and room.width and room.height then
        local text, r, g, b = getRoomAlertBadge(room)
        if text then
          badges[#badges + 1] = {
            kind = "room",
            wx = room.x + room.width * 0.5,
            wy = room.y + room.height * 0.5,
            text = text,
            r = r, g = g, b = b,
            y_lift = 36,
          }
        end
      end
    end
  end

  -- Epidemic Cover-Up / Revealed Infected Patient Markers
  local ep = hospital.epidemic
  if ep and (ep.coverup_selected or ep.revealed) and ep.infected_patients then
    for _, pat in ipairs(ep.infected_patients) do
      if pat and pat.infected and not pat.vaccinated and not pat.cured and not pat.dead
          and pat.tile_x and pat.tile_y then
        if pat.marked_for_vaccination then
          badges[#badges + 1] = {
            kind = "infected",
            wx = pat.tile_x,
            wy = pat.tile_y,
            text = "VACCINATE!",
            r = 46, g = 148, b = 198,
            y_lift = 44,
          }
        else
          badges[#badges + 1] = {
            kind = "infected",
            wx = pat.tile_x,
            wy = pat.tile_y,
            text = "! INFECTED !",
            r = 212, g = 42, b = 42,
            y_lift = 44,
          }
        end
      end
    end
  end

  return badges
end

function M.drawLayer(canvas, ui, world, app)
  if not state.data.policies.overhead_room_badges then
    return
  end
  if not canvas or not canvas.drawRect or not canvas.mapRGB or not ui or not world then
    return
  end
  local hosp = ui.hospital or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
  if not hosp then
    return
  end

  local badges = M.collectActiveBadges(world, hosp)
  if #badges == 0 then
    return
  end

  local s = (app and app.config and app.config.ui_scale) or 1
  local sw = (app and app.config and app.config.width) or 1920
  local sh = (app and app.config and app.config.height) or 1080
  local font = getBadgeFont(app)

  for _, b in ipairs(badges) do
    local sx, sy = worldToScreen(ui, b.wx, b.wy)
    if sx and sy then
      drawPill(canvas, font, s, sx, sy - b.y_lift * s, b.text, b.r, b.g, b.b, sw, sh)
    end
  end
end

function M.install()
  if ModLoader and ModLoader.registerWorldCanvasLayer then
    ModLoader.registerWorldCanvasLayer(state.MOD_ID, {
      id = "director_room_badges",
      order = 50,
      draw = M.drawLayer,
    })
  end
end

return M
