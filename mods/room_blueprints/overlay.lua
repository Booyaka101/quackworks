-- Room Blueprints & Relocator: Interactive map preview & room picker overlay
-- Supports 90-degree clockwise rotation (R key or HUD Rotate button) for Stamp & Move.
-- Transient window (mod_transient = true) auto-closed before save; restores all layer-4 tiles on close.

local Core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
local Wing = ModLoader.requireModFile("room_blueprints", "wing_blueprints.lua")

local OVERLAY_PAUSE_TOKEN = "room_blueprints_overlay"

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

local function capitalize(str)
  if not str or #str == 0 then return "" end
  return str:sub(1, 1):upper() .. str:sub(2)
end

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
  self.base_blueprint = payload and payload.blueprint or nil
  self.base_wing = payload and payload.wing or nil
  self.rotation = 0
  self.blueprint = self.base_blueprint and Core.rotateBlueprint(self.base_blueprint, 0) or nil
  self.wing = self.base_wing and Wing.rotateWing(self.base_wing, 0) or nil
  self.source_room = payload and payload.source_room or nil
  self.controller = controller
  self.drag_x1 = nil
  self.drag_y1 = nil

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
  self.hovered_parcel_id = nil
  self.validation = nil
  self.cursor_x = ui.cursor_x or 0
  self.cursor_y = ui.cursor_y or 0
  self.rotate_btn_rect = nil
  self._cleaned_up = false

  self.white_font = ui.app.gfx:loadFontAndSpriteTable(
      "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })

  -- Pause any active Floor Heatmap while painting blueprint placement tiles
  if ModLoader and ModLoader.pauseMapOverlay then
    ModLoader.pauseMapOverlay(OVERLAY_PAUSE_TOKEN)
  end

  -- Suppress normal entity hit-testing while picking or stamping
  ui:setWorldHitTest(false)
  if mode == "pick_copy" or mode == "pick_move" or mode == "pick_plot" or mode == "pick_wing" then
    ui:setCursor(ui.edit_room_cursor or ui.default_cursor)
  else
    ui:setCursor(ui.app.gfx:loadMainCursor("resize_room") or ui.default_cursor)
  end

  self:refreshAtScreenPos(self.cursor_x, self.cursor_y)
end

function UIRoomBlueprintOverlay:rotate90()
  if self.mode == "stamp_wing" and self.base_wing then
    self.rotation = (self.rotation + 1) % 4
    self.wing = Wing.rotateWing(self.base_wing, self.rotation)
    self.last_wx = nil
    self.last_wy = nil
    if self.ui then
      self.ui:playSound("swoosh.wav")
    end
    self:refreshAtScreenPos(self.cursor_x, self.cursor_y)
    return true
  end
  if (self.mode ~= "stamp" and self.mode ~= "move") or not self.base_blueprint then
    return false
  end
  self.rotation = (self.rotation + 1) % 4
  self.blueprint = Core.rotateBlueprint(self.base_blueprint, self.rotation)
  self.last_wx = nil
  self.last_wy = nil
  if self.ui then
    self.ui:playSound("swoosh.wav")
  end
  self:refreshAtScreenPos(self.cursor_x, self.cursor_y)
  return true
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

function UIRoomBlueprintOverlay:hitTestRotateButton(x, y)
  local r = self.rotate_btn_rect
  if not r then return false end
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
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
  elseif self.mode == "pick_plot" then
    local parcel_id = nil
    if self.world:isOnMap(wx, wy) then
      local flags = map:getCellFlags(wx, wy)
      local player_id = self.hospital and self.hospital:getPlayerIndex() or 1
      if flags.hospital and flags.owner == player_id and flags.parcelId and flags.parcelId > 0 then
        parcel_id = flags.parcelId
      end
    end
    self.hovered_parcel_id = parcel_id
    if parcel_id then
      local map_w, map_h = self.world.map.width, self.world.map.height
      local player_id = self.hospital and self.hospital:getPlayerIndex() or 1
      local flags = {}
      for py = 2, map_h - 1 do
        for px = 2, map_w - 1 do
          map:getCellFlags(px, py, flags)
          if flags.hospital and flags.owner == player_id and flags.parcelId == parcel_id
              and flags.roomId == 0 and flags.passable then
            self:paintCell(map, px, py, TILE_GOOD)
          end
        end
      end
    end
    return true
  elseif self.mode == "pick_wing" then
    if self.drag_x1 and self.drag_y1 then
      local x1 = math.min(self.drag_x1, wx)
      local x2 = math.max(self.drag_x1, wx)
      local y1 = math.min(self.drag_y1, wy)
      local y2 = math.max(self.drag_y1, wy)
      for py = y1, y2 do
        for px = x1, x2 do
          self:paintCell(map, px, py, TILE_GOOD)
        end
      end
    elseif self.world:isOnMap(wx, wy) then
      self:paintCell(map, wx, wy, TILE_GOOD)
    end
    return true
  elseif self.mode == "stamp_wing" then
    local wing = self.wing
    if not wing then return false end
    local tx = wx - math.floor(wing.width / 2)
    local ty = wy - math.floor(wing.height / 2)
    self.last_tx = tx
    self.last_ty = ty
    local val = Wing.validateWingPlacement(wing, tx, ty, self.world, self.hospital)
    self.validation = val
    local w, h = wing.width, wing.height
    local all_red = (not val.valid) and (not val.affordable)
    for _, entry in ipairs(wing.rooms or {}) do
      local rbp = entry.blueprint
      for dy = 0, rbp.height - 1 do
        for dx = 0, rbp.width - 1 do
          local wkey = (entry.dy + dy) * w + (entry.dx + dx) + 1
          local ok = (not all_red) and (val.tile_ok[wkey] ~= false)
          self:paintCell(map, tx + entry.dx + dx, ty + entry.dy + dy, ok and TILE_GOOD or TILE_BAD)
        end
      end
      if val.valid and rbp.door and DOOR_MARKERS[rbp.door.wall] then
        self:paintCell(map, tx + entry.dx + rbp.door.dx, ty + entry.dy + rbp.door.dy,
            DOOR_MARKERS[rbp.door.wall])
      end
    end
    for _, item in ipairs(wing.corridor_items or {}) do
      local wkey = item.dy * w + item.dx + 1
      local ok = (not all_red) and (val.tile_ok[wkey] ~= false)
      self:paintCell(map, tx + item.dx, ty + item.dy, ok and TILE_GOOD or TILE_BAD)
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
  local val = Core.validatePlacement(bp, tx, ty, self.world, self.hospital, ignore_room, self.rotation)
  self.validation = val

  local w, h = bp.width, bp.height
  local all_red = (not val.valid) and (
      not val.affordable
      or val.reason == "Would block off part of the hospital"
      or (val.reason and val.reason:find("press R", 1, true) ~= nil)
  )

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
  if self.closed then return false end
  if button == "right" then
    self.ui:playSound("no4.wav")
    self:close()
    return true
  end

  if button == "left" then
    -- Check clickable HUD Rotate button before map click
    if (self.mode == "stamp" or self.mode == "move" or self.mode == "stamp_wing")
        and self:hitTestRotateButton(x, y) then
      self:rotate90()
      return true
    end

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
    elseif self.mode == "pick_plot" then
      if self.hovered_parcel_id then
        local pid = self.hovered_parcel_id
        self:close()
        if self.controller and self.controller.onPlotPicked then
          self.controller.onPlotPicked(self.ui, pid)
        end
      else
        self.ui:playSound("wrong2.wav")
      end
      return true
    elseif self.mode == "pick_wing" then
      if self.last_wx and self.last_wy then
        self.drag_x1 = self.last_wx
        self.drag_y1 = self.last_wy
        self.last_wx = nil
        self:refreshAtScreenPos(x, y)
      end
      return true
    elseif self.mode == "stamp_wing" then
      local val = self.validation
      if val and val.valid and self.last_tx and self.last_ty and self.wing then
        local tx, ty, wing = self.last_tx, self.last_ty, self.wing
        self:close()
        if self.controller and self.controller.onWingStampConfirmed then
          self.controller.onWingStampConfirmed(self.ui, wing, tx, ty)
        end
      else
        self.ui:playSound("wrong2.wav")
        if val and val.reason then
          ModLoader.notify(self.ui, "Cannot stamp wing: " .. val.reason)
        end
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
        local src, bp, rot = self.source_room, self.blueprint, self.rotation
        self:close()
        if self.controller and self.controller.onMoveConfirmed then
          self.controller.onMoveConfirmed(self.ui, src, bp, tx, ty, rot)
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
  if self.closed then return false end
  if button == "left" and self.mode == "pick_wing" and self.drag_x1 and self.drag_y1 then
    self:refreshAtScreenPos(x, y)
    local x1, y1 = self.drag_x1, self.drag_y1
    local x2, y2 = self.last_wx or x1, self.last_wy or y1
    self.drag_x1 = nil
    self.drag_y1 = nil
    self:close()
    if self.controller and self.controller.onWingBoxCaptured then
      self.controller.onWingBoxCaptured(self.ui, x1, y1, x2, y2)
    end
    return true
  end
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
  local show_rotate = (self.mode == "stamp" or self.mode == "move" or self.mode == "stamp_wing")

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
  elseif self.mode == "pick_plot" then
    title_line = "CORRIDOR AUTO-FURNISHER - Click an owned plot"
    if self.hovered_parcel_id then
      sub_line = string.format("Plot %d highlighted - Left-click to preview layout, Right-click or Esc cancel",
          self.hovered_parcel_id)
      badge_text = string.format("Furnish Plot %d", self.hovered_parcel_id)
      border_r, border_g, border_b = 46, 204, 113
    else
      sub_line = "Hover over an owned hospital plot - Right-click or Esc to cancel"
      badge_text = "Pick owned plot"
    end
  elseif self.mode == "pick_wing" then
    title_line = "CAPTURE WING - Drag box across hospital rooms"
    if self.drag_x1 and self.drag_y1 and self.last_wx and self.last_wy then
      local bw = math.abs(self.last_wx - self.drag_x1) + 1
      local bh = math.abs(self.last_wy - self.drag_y1) + 1
      sub_line = string.format("Selection: %dx%d - Release left mouse to capture rooms & corridor items", bw, bh)
      badge_text = string.format("Wing Box: %dx%d", bw, bh)
      border_r, border_g, border_b = 46, 204, 113
    else
      sub_line = "Click and drag over 1 or more built rooms - Right-click or Esc to cancel"
      badge_text = "Drag box to capture wing"
    end
  elseif self.mode == "stamp_wing" then
    local wing = self.wing
    local val = self.validation
    local cost_str = (val and val.cost and val.cost > 0) and ("$" .. tostring(val.cost)) or "FREE"
    local deg = (self.rotation or 0) * 90
    title_line = string.format("STAMP WING: %s (%dx%d) - %s (%d deg)",
        wing and Core.unwrapString(wing.name, "Wing") or "",
        wing and wing.width or 0, wing and wing.height or 0, cost_str, deg)
    if val and val.valid then
      border_r, border_g, border_b = 46, 204, 113
      sub_line = string.format("Left-click: Build %d rooms - Rotate: R (%d deg) - Esc: Cancel",
          wing and #(wing.rooms or {}) or 0, deg)
      badge_text = string.format("READY WING %s (%d deg)", cost_str, deg)
    else
      border_r, border_g, border_b = 220, 62, 62
      local reason = (val and val.reason) or "Invalid wing location"
      sub_line = "BLOCKED: " .. reason .. " - Press R to rotate"
      badge_text = "X " .. reason
    end
  else
    local bp = self.blueprint
    local val = self.validation
    local action_word = (self.mode == "move") and "MOVE" or "STAMP"
    local cost_str = (val and val.cost and val.cost > 0) and ("$" .. tostring(val.cost)) or "FREE"
    local door_dir = capitalize(bp and bp.door and bp.door.wall or "north")
    local deg = (self.rotation or 0) * 90
    title_line = string.format("%s: %s (%dx%d) - %s - Door: %s (%d deg)",
        action_word,
        bp and Core.unwrapString(bp.name, bp.room_name) or "",
        bp and bp.width or 0, bp and bp.height or 0,
        cost_str, door_dir, deg)

    if val and val.valid then
      border_r, border_g, border_b = 46, 204, 113
      if self.mode == "stamp" then
        sub_line = "Left-click: Build - Rotate: R (" .. door_dir .. ") - Shift: Multi - Esc: Cancel"
        badge_text = string.format("READY %s (%s)", cost_str, door_dir)
      else
        sub_line = "Left-click: Move here - Rotate: R (" .. door_dir .. ") - Right-click or Esc: Cancel"
        badge_text = string.format("MOVE %s (%s)", cost_str, door_dir)
      end
    else
      border_r, border_g, border_b = 220, 62, 62
      local reason = (val and val.reason) or "Invalid location"
      sub_line = "BLOCKED: " .. reason .. " - Rotate: R (" .. door_dir .. ")"
      badge_text = "X " .. reason
    end
  end

  -- Top-center HUD banner (with integrated clickable Rotate button in Stamp/Move modes)
  local rot_btn_w = show_rotate and math.floor(74 * s) or 0
  local gap = show_rotate and math.floor(6 * s) or 0
  local main_bw = math.min(math.floor(410 * s), scr_w - 20 * s - rot_btn_w - gap)
  local bh = math.floor(34 * s)
  local total_w = main_bw + gap + rot_btn_w
  local bx = math.floor((scr_w - total_w) / 2)
  local by = math.floor(20 * s)

  local col_border = canvas:mapRGB(border_r, border_g, border_b)
  local col_bg = canvas:mapRGB(28, 34, 48)
  local pad = math.max(1, math.floor(2 * s))

  canvas:drawRect(col_border, bx, by, main_bw, bh)
  canvas:drawRect(col_bg, bx + pad, by + pad, main_bw - pad * 2, bh - pad * 2)

  self.white_font:draw(canvas, title_line, bx + 6 * s, by + 4 * s, main_bw - 12 * s, 0, "center")
  self.white_font:draw(canvas, sub_line, bx + 6 * s, by + 18 * s, main_bw - 12 * s, 0, "center")

  if show_rotate then
    local rx = bx + main_bw + gap
    local ry = by
    local hovered = self.cursor_x >= rx and self.cursor_x < rx + rot_btn_w
        and self.cursor_y >= ry and self.cursor_y < ry + bh
    local col_btn_bg = hovered and canvas:mapRGB(78, 128, 196) or canvas:mapRGB(56, 86, 134)
    local col_btn_bdr = canvas:mapRGB(146, 190, 245)
    canvas:drawRect(col_btn_bdr, rx, ry, rot_btn_w, bh)
    canvas:drawRect(col_btn_bg, rx + pad, ry + pad, rot_btn_w - pad * 2, bh - pad * 2)
    self.white_font:draw(canvas, "Rotate (R)", rx + 4 * s, ry + 11 * s, rot_btn_w - 8 * s, 0, "center")
    self.rotate_btn_rect = { x = rx, y = ry, w = rot_btn_w, h = bh }
  else
    self.rotate_btn_rect = nil
  end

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

function UIRoomBlueprintOverlay:cleanup()
  if self._cleaned_up then return end
  self._cleaned_up = true
  self:clearPreview()
  self.rotate_btn_rect = nil
  if ModLoader and ModLoader.resumeMapOverlay then
    ModLoader.resumeMapOverlay(OVERLAY_PAUSE_TOKEN)
  end
  if self.ui then
    if self.ui.setWorldHitTest then
      self.ui:setWorldHitTest(true)
    end
    if self.ui.default_cursor and self.ui.setCursor then
      self.ui:setCursor(self.ui.default_cursor)
    end
  end
  if self.controller and self.controller.onOverlayClosed then
    self.controller.onOverlayClosed(self)
  end
end

function UIRoomBlueprintOverlay:close()
  self:cleanup()
  if self.closed then return end
  return Window.close(self)
end

return UIRoomBlueprintOverlay
