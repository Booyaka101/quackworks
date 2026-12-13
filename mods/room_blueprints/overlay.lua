-- Room Blueprints & Relocator: Interactive map preview & room picker overlay
-- Transient window (mod_transient = true) auto-closed before save; restores all layer-4 tiles on close.

local Core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")

local FLAG_ALPHA75 = 256 * 8
local TILE_GOOD = 24 + FLAG_ALPHA75
local TILE_BAD = 67 + FLAG_ALPHA75

local DOOR_MARKERS = {
  north = 26,
  east = 27,
  south = 30,
  west = 31,
}

local WINDOW_MARKERS = {
  north = 33,
  east = 34,
  south = 35,
  west = 36,
}

if not rawget(_G, "UIRoomBlueprintOverlay") then
  class "UIRoomBlueprintOverlay" (Window)
end

local UIRoomBlueprintOverlay = _G["UIRoomBlueprintOverlay"]

function UIRoomBlueprintOverlay:UIRoomBlueprintOverlay(ui, mode, payload, controller)
  self:Window()

  self.ui = ui
  self.world = ui.app.world
  self.hospital = ui.hospital
  self.mode = mode
  self.blueprint = payload and payload.blueprint or nil
  self.source_room = payload and payload.source_room or nil
  self.controller = controller

  self.mod_transient = true
  self.apply_ui_scale = false
  self.draggable = false
  self.esc_closes = false
  self.x = 0
  self.y = 0

  self.painted_cells = {}
  self.last_wx = nil
  self.last_wy = nil
  self.last_tx = nil
  self.last_ty = nil
  self.hovered_room = nil
  self.validation = nil
  self.cursor_x = ui.cursor_x or 0
  self.cursor_y = ui.cursor_y or 0

  self.white_font = ui.app.gfx:loadFontAndSpriteTable(
      "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })

  -- Suppress normal entity hit-testing while picking or stamping
  ui:setWorldHitTest(false)
  if mode == "pick_copy" or mode == "pick_move" then
    ui:setCursor(ui.edit_room_cursor or ui.default_cursor)
  else
    ui:setCursor(ui.app.gfx:loadMainCursor("resize_room") or ui.default_cursor)
  end

  self:refreshAtScreenPos(self.cursor_x, self.cursor_y)
end

function UIRoomBlueprintOverlay:clearPreview()
  if not self.painted_cells or #self.painted_cells == 0 then
    return
  end
  local map = self.world and self.world.map and self.world.map.th
  if map then
    for i = 1, #self.painted_cells do
      local c = self.painted_cells[i]
      map:setCell(c[1], c[2], 4, 0)
    end
  end
  self.painted_cells = {}
end

function UIRoomBlueprintOverlay:paintCell(map, x, y, tile_id)
  if x >= 1 and y >= 1 and x <= self.world.map.width and y <= self.world.map.height then
    map:setCell(x, y, 4, tile_id)
    self.painted_cells[#self.painted_cells + 1] = { x, y }
  end
end

function UIRoomBlueprintOverlay:isOverSystemChrome(x, y)
  local ui = self.ui
  if ui.bottom_panel and ui.bottom_panel.visible then
    local s = ui.bottom_panel.apply_ui_scale and TheApp.config.ui_scale or 1
    if ui.bottom_panel:hitTest(x - ui.bottom_panel.x * s, y - ui.bottom_panel.y * s) then
      return true
    end
  end
  if ui.menu_bar and ui.menu_bar.visible then
    local s = ui.menu_bar.apply_ui_scale and TheApp.config.ui_scale or 1
    if ui.menu_bar:hitTest(x - ui.menu_bar.x * s, y - ui.menu_bar.y * s) then
      return true
    end
  end
  return false
end

function UIRoomBlueprintOverlay:refreshAtScreenPos(sx, sy)
  self.cursor_x = sx
  self.cursor_y = sy

  if not self.world or not self.world.map then
    return false
  end

  local wx_f, wy_f = self.ui:ScreenToWorld(sx, sy)
  local wx, wy = math.floor(wx_f), math.floor(wy_f)

  if wx == self.last_wx and wy == self.last_wy then
    return false
  end
  self.last_wx = wx
  self.last_wy = wy

  self:clearPreview()

  local map = self.world.map.th
  if self.mode == "pick_copy" or self.mode == "pick_move" then
    local room = nil
    if self.world:isOnMap(wx, wy) then
      local r = self.world:getRoom(wx, wy)
      if r and r.hospital == self.hospital and Core.isRoomValidForBlueprint(r) then
        room = r
      end
    end
    self.hovered_room = room
    if room then
      for rx = room.x, room.x + room.width - 1 do
        for ry = room.y, room.y + room.height - 1 do
          self:paintCell(map, rx, ry, TILE_GOOD)
        end
      end
    end
    return true
  end

  -- Stamp or Move destination preview
  local bp = self.blueprint
  if not bp then return false end

  local tx = wx - math.floor(bp.width / 2)
  local ty = wy - math.floor(bp.height / 2)
  self.last_tx = tx
  self.last_ty = ty

  local ignore_room = (self.mode == "move") and self.source_room or nil
  local val = Core.validatePlacement(bp, tx, ty, self.world, self.hospital, ignore_room)
  self.validation = val

  local w, h = bp.width, bp.height
  local all_red = (not val.valid) and (not val.affordable or val.reason == "Would block off part of the hospital")

  for dy = 0, h - 1 do
    for dx = 0, w - 1 do
      local key = dy * w + dx + 1
      local tile_ok = (not all_red) and (val.tile_ok[key] ~= false)
      self:paintCell(map, tx + dx, ty + dy, tile_ok and TILE_GOOD or TILE_BAD)
    end
  end

  -- Overlay door & window floor indicators when valid
  if val.valid then
    local d = bp.door
    if d and DOOR_MARKERS[d.wall] then
      self:paintCell(map, tx + d.dx, ty + d.dy, DOOR_MARKERS[d.wall])
    end
    for _, win in ipairs(bp.windows or {}) do
      if WINDOW_MARKERS[win.wall] then
        self:paintCell(map, tx + win.dx, ty + win.dy, WINDOW_MARKERS[win.wall])
      end
    end
  end

  return true
end

function UIRoomBlueprintOverlay:onCursorWorldPositionChange(x, y)
  return self:refreshAtScreenPos(x, y)
end

function UIRoomBlueprintOverlay:onMouseMove(x, y, dx, dy)
  local repaint = self:refreshAtScreenPos(x, y)
  return repaint or Window.onMouseMove(self, x, y, dx, dy)
end

function UIRoomBlueprintOverlay:onMouseDown(button, x, y)
  if button == "right" then
    self.ui:playSound("no4.wav")
    self:close()
    return true
  end

  if button == "left" then
    if self:isOverSystemChrome(x, y) then
      return false
    end

    self:refreshAtScreenPos(x, y)

    if self.mode == "pick_copy" then
      if self.hovered_room then
        local room = self.hovered_room
        self:close()
        if self.controller and self.controller.onRoomPickedForCopy then
          self.controller.onRoomPickedForCopy(self.ui, room)
        end
      else
        self.ui:playSound("wrong2.wav")
      end
      return true
    elseif self.mode == "pick_move" then
      if self.hovered_room then
        local room = self.hovered_room
        self:close()
        if self.controller and self.controller.onRoomPickedForMove then
          self.controller.onRoomPickedForMove(self.ui, room)
        end
      else
        self.ui:playSound("wrong2.wav")
      end
      return true
    elseif self.mode == "stamp" then
      local val = self.validation
      if val and val.valid and self.last_tx and self.last_ty then
        local tx, ty, bp = self.last_tx, self.last_ty, self.blueprint
        local shift_held = TheApp.key_modifiers and TheApp.key_modifiers.shift
        self:clearPreview()
        if not shift_held then
          self:close()
        end
        if self.controller and self.controller.onStampConfirmed then
          self.controller.onStampConfirmed(self.ui, bp, tx, ty)
        end
        if shift_held and not self.closed then
          self.last_wx = nil
          self:refreshAtScreenPos(self.cursor_x, self.cursor_y)
        end
      else
        self.ui:playSound("wrong2.wav")
        if val and val.reason then
          ModLoader.notify(self.ui, "Cannot stamp blueprint: " .. val.reason)
        end
      end
      return true
    elseif self.mode == "move" then
      local val = self.validation
      if val and val.valid and self.last_tx and self.last_ty then
        local tx, ty = self.last_tx, self.last_ty
        local src, bp = self.source_room, self.blueprint
        self:close()
        if self.controller and self.controller.onMoveConfirmed then
          self.controller.onMoveConfirmed(self.ui, src, bp, tx, ty)
        end
      else
        self.ui:playSound("wrong2.wav")
        if val and val.reason then
          ModLoader.notify(self.ui, "Cannot move room here: " .. val.reason)
        end
      end
      return true
    end
  end

  return false
end

function UIRoomBlueprintOverlay:onMouseUp(button, x, y)
  if button == "left" or button == "right" then
    if not self:isOverSystemChrome(x, y) then
      return true
    end
  end
  return Window.onMouseUp(self, button, x, y)
end

function UIRoomBlueprintOverlay:draw(canvas, x, y)
  local s = TheApp.config.ui_scale
  local scr_w = TheApp.config.width
  local scr_h = TheApp.config.height

  local title_line, sub_line, badge_text
  local border_r, border_g, border_b = 96, 156, 224

  if self.mode == "pick_copy" then
    title_line = "COPY BLUEPRINT - Click any built room"
    if self.hovered_room then
      local r = self.hovered_room
      local rname = Core.unwrapString(r.room_info.name, r.room_info.id)
      sub_line = string.format("Room: %s (%dx%d) - Left-click copy, Right-click or Esc cancel",
          rname, r.width, r.height)
      badge_text = string.format("Copy: %s (%dx%d)", rname, r.width, r.height)
      border_r, border_g, border_b = 46, 204, 113
    else
      sub_line = "Hover over a room in your hospital - Right-click or Esc to cancel"
      badge_text = "Pick room to copy"
    end
  elseif self.mode == "pick_move" then
    title_line = "MOVE ROOM INTACT - Click any built room"
    if self.hovered_room then
      local r = self.hovered_room
      local rname = Core.unwrapString(r.room_info.name, r.room_info.id)
      sub_line = string.format("Room: %s (%dx%d) - Left-click relocate, Right-click or Esc cancel",
          rname, r.width, r.height)
      badge_text = string.format("Move: %s (%dx%d)", rname, r.width, r.height)
      border_r, border_g, border_b = 230, 165, 65
    else
      sub_line = "Hover over a room to relocate - Right-click or Esc to cancel"
      badge_text = "Pick room to move"
    end
  else
    local bp = self.blueprint
    local val = self.validation
    local action_word = (self.mode == "move") and "MOVE ROOM" or "STAMP BLUEPRINT"
    local cost_str = (val and val.cost and val.cost > 0) and ("$" .. tostring(val.cost)) or "FREE"
    title_line = string.format("%s: %s (%dx%d) - %s",
        action_word, bp and Core.unwrapString(bp.name, bp.room_name) or "", bp and bp.width or 0, bp and bp.height or 0, cost_str)

    if val and val.valid then
      border_r, border_g, border_b = 46, 204, 113
      if self.mode == "stamp" then
        sub_line = "Left-click: Build - Shift+Click: Multi - Right-click or Esc: Cancel"
        badge_text = string.format("READY  %s", cost_str)
      else
        sub_line = "Left-click: Relocate here - Right-click or Esc: Cancel"
        badge_text = string.format("MOVE HERE  (%s fee)", cost_str)
      end
    else
      border_r, border_g, border_b = 220, 62, 62
      local reason = (val and val.reason) or "Invalid location"
      sub_line = "BLOCKED: " .. reason .. " - Right-click or Esc: Cancel"
      badge_text = "X " .. reason
    end
  end

  -- Top-center HUD banner
  local bw = math.min(math.floor(380 * s), scr_w - 20 * s)
  local bh = math.floor(34 * s)
  local bx = math.floor((scr_w - bw) / 2)
  local by = math.floor(20 * s)

  local col_border = canvas:mapRGB(border_r, border_g, border_b)
  local col_bg = canvas:mapRGB(28, 34, 48)
  local pad = math.max(1, math.floor(2 * s))

  canvas:drawRect(col_border, bx, by, bw, bh)
  canvas:drawRect(col_bg, bx + pad, by + pad, bw - pad * 2, bh - pad * 2)

  self.white_font:draw(canvas, title_line, bx + 6 * s, by + 4 * s, bw - 12 * s, 0, "center")
  self.white_font:draw(canvas, sub_line, bx + 6 * s, by + 18 * s, bw - 12 * s, 0, "center")

  -- Compact cursor badge near mouse pointer
  if badge_text then
    local tw = self.white_font:sizeOf(badge_text)
    local pill_w = tw + 12 * s
    local pill_h = 16 * s
    local px = self.cursor_x + 16 * s
    local py = self.cursor_y + 16 * s
    if px + pill_w > scr_w - 6 * s then
      px = self.cursor_x - pill_w - 10 * s
    end
    if py + pill_h > scr_h - 6 * s then
      py = self.cursor_y - pill_h - 10 * s
    end
    if px < 4 then px = 4 end
    if py < 4 then py = 4 end

    canvas:drawRect(col_border, px, py, pill_w, pill_h)
    canvas:drawRect(col_bg, px + s, py + s, pill_w - 2 * s, pill_h - 2 * s)
    self.white_font:draw(canvas, badge_text, px + 6 * s, py + 3 * s)
  end

  Window.draw(self, canvas, x, y)
end

function UIRoomBlueprintOverlay:close()
  if self.closed then return end
  self:clearPreview()
  if self.ui then
    self.ui:setWorldHitTest(true)
    if self.ui.default_cursor then
      self.ui:setCursor(self.ui.default_cursor)
    end
  end
  if self.controller and self.controller.onOverlayClosed then
    self.controller.onOverlayClosed(self)
  end
  return Window.close(self)
end

return UIRoomBlueprintOverlay
