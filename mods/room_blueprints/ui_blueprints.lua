-- Room Blueprints & Relocator: Native UIResizable Library & Relocator Dialog
-- Fits comfortably at both 640x480@1x and 3840x2160@3x (540x360 logical px).
-- Zero anonymous closures; mod_transient = true for 100% vanilla savegame safety.

local Core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")

local COL_BG        = { red = 138, green = 148, blue = 186 }
local COL_HEADER    = { red = 78,  green = 96,  blue = 142 }
local COL_PANEL     = { red = 104, green = 116, blue = 154 }
local COL_ROW       = { red = 122, green = 132, blue = 170 }
local COL_ROW_SEL   = { red = 66,  green = 122, blue = 188 }
local COL_TAB_ON    = { red = 72,  green = 112, blue = 166 }
local COL_TAB_OFF   = { red = 116, green = 126, blue = 162 }
local COL_GREEN     = { red = 64,  green = 146, blue = 96  }
local COL_AMBER     = { red = 184, green = 128, blue = 56  }
local COL_RED       = { red = 176, green = 74,  blue = 74  }
local COL_BLUE      = { red = 78,  green = 118, blue = 172 }
local COL_TEXTBOX   = { red = 84,  green = 94,  blue = 128 }

local NUM_ROWS = 10

local function wrapTextLines(text, max_chars, max_lines)
  local lines = {}
  local cur = ""
  for word in tostring(text or ""):gmatch("%S+") do
    if #cur == 0 then
      cur = word
    elseif #cur + 1 + #word <= max_chars then
      cur = cur .. " " .. word
    else
      lines[#lines + 1] = cur
      cur = word
      if #lines >= max_lines - 1 then
        break
      end
    end
  end
  if #cur > 0 then
    if #lines >= max_lines - 1 and #cur > max_chars then
      cur = cur:sub(1, max_chars - 3) .. "..."
    end
    lines[#lines + 1] = cur
  end
  return lines
end

local function capitalize(str)
  if not str or #str == 0 then return "" end
  return str:sub(1, 1):upper() .. str:sub(2)
end

if not rawget(_G, "UIRoomBlueprints") then
  class "UIRoomBlueprints" (UIResizable)
end

local UIRoomBlueprints = _G["UIRoomBlueprints"]

function UIRoomBlueprints:UIRoomBlueprints(ui, controller, initial_tab, status_msg)
  self:UIResizable(ui, 540, 360, COL_BG)

  self.ui = ui
  self.world = ui.app.world
  self.hospital = ui.hospital
  self.controller = controller

  self.mod_transient = true
  self.modal_class = "main"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self:setDefaultPosition(0.5, 0.5)

  self.font = ui.app.gfx:loadFontAndSpriteTable(
      "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })

  self.active_tab = initial_tab or "blueprints"
  self.scroll_offset = 0
  self.selected_index = 1
  self.status_text = status_msg or "Select a blueprint to stamp, or pick a hospital room."
  self.hospital_rooms = {}

  -- Header bar (y = 8, h = 24)
  self:addBevelPanel(10, 8, 304, 24, COL_HEADER)
      :setLabel("Room Blueprints & Relocator", self.font, "center").lowered = true

  self:addBevelPanel(320, 8, 86, 24, COL_GREEN)
      :setLabel("Pick Copy", self.font, "center")
      :makeButton(0, 0, 86, 24, nil, self.onClickPickCopy)
      :setTooltip("Click any built room on the map to copy its layout (Ctrl+Shift+C)")

  self:addBevelPanel(410, 8, 86, 24, COL_AMBER)
      :setLabel("Pick Move", self.font, "center")
      :makeButton(0, 0, 86, 24, nil, self.onClickPickMove)
      :setTooltip("Click any built room on the map to relocate it intact")

  self:addBevelPanel(500, 8, 30, 24, COL_RED)
      :setLabel("X", self.font, "center")
      :makeButton(0, 0, 30, 24, nil, self.close)
      :setTooltip("Close Blueprints window (Esc)")

  -- Left pane tabs (x = 10, w = 248)
  self.tab_bp_panel = self:addBevelPanel(10, 38, 122, 22, COL_TAB_ON)
      :setLabel("Blueprints (0)", self.font, "center")
  self.tab_bp_btn = self.tab_bp_panel:makeButton(0, 0, 122, 22, nil, self.onClickTabBlueprints)
      :setTooltip("Saved blueprints persisted across saves and levels")

  self.tab_rooms_panel = self:addBevelPanel(136, 38, 122, 22, COL_TAB_OFF)
      :setLabel("Hospital (0)", self.font, "center")
  self.tab_rooms_btn = self.tab_rooms_panel:makeButton(0, 0, 122, 22, nil, self.onClickTabRooms)
      :setTooltip("Rooms currently built in your hospital")

  -- Scrollable 10-row list (y = 66 .. 286, each h = 21, w = 224)
  self.row_panels = {}
  self.row_buttons = {}
  for i = 1, NUM_ROWS do
    local ry = 66 + (i - 1) * 22
    local pnl = self:addBevelPanel(10, ry, 224, 20, COL_ROW)
        :setLabel("", self.font, "left")
        :setAutoClip(true)
    local btn = pnl:makeButton(0, 0, 224, 20, nil, self.onClickListRow)
    btn.row_index = i
    self.row_panels[i] = pnl
    self.row_buttons[i] = btn
  end

  -- Scroll Up / indicator / Down buttons (x = 238, w = 20)
  self.scroll_up_btn = self:addBevelPanel(238, 66, 20, 24, COL_BLUE)
      :setLabel("^", self.font, "center")
      :makeButton(0, 0, 20, 24, nil, self.onScrollUp)
      :setTooltip("Scroll up")

  self.scroll_info_panel = self:addBevelPanel(238, 92, 20, 166, COL_PANEL)
      :setLabel("", self.font, "center")
  self.scroll_info_panel.lowered = true

  self.scroll_down_btn = self:addBevelPanel(238, 260, 20, 24, COL_BLUE)
      :setLabel("v", self.font, "center")
      :makeButton(0, 0, 20, 24, nil, self.onScrollDown)
      :setTooltip("Scroll down")

  -- Bottom-left hotkey hint box
  self.hint_panel = self:addBevelPanel(10, 292, 248, 58, COL_PANEL)
      :setLabel({
        "F6: Toggle Library - R: Rotate 90 deg",
        "Ctrl+Shift+C: Copy hovered room",
        "Shift+Click: Stamp multiple copies",
      }, self.font, "left")
  self.hint_panel.lowered = true

  -- Right pane: Inspector & Actions (x = 266, w = 264)
  self.detail_title_panel = self:addBevelPanel(266, 38, 264, 22, COL_HEADER)
      :setLabel("No Selection", self.font, "center")
      :setAutoClip(true)
  self.detail_title_panel.lowered = true

  -- Rename bar (for Blueprints tab)
  self.rename_panel = self:addBevelPanel(266, 66, 192, 22, COL_TEXTBOX)
      :setLabel("", self.font, "left")
      :setAutoClip(true)
  self.rename_panel.lowered = true
  self.rename_box = self.rename_panel:makeTextbox(nil, nil)
      :allowedInput({ "alpha", "numbers", "misc" })
      :characterLimit(28)

  self.rename_save_panel = self:addBevelPanel(462, 66, 68, 22, COL_BLUE)
      :setLabel("Rename", self.font, "center")
  self.rename_save_btn = self.rename_save_panel:makeButton(0, 0, 68, 22, nil, self.onClickRename)
      :setTooltip("Save new name for the selected blueprint")

  -- Details body panel
  self.detail_body_panel = self:addBevelPanel(266, 94, 264, 158, COL_PANEL)
      :setLabel({ "" }, self.font, "left")
  self.detail_body_panel.lowered = true

  -- Action Row 1 (y = 258, h = 28)
  self.primary_left_panel = self:addBevelPanel(266, 258, 130, 28, COL_GREEN)
      :setLabel("Stamp Blueprint", self.font, "center")
  self.primary_left_btn = self.primary_left_panel:makeButton(0, 0, 130, 28, nil, self.onClickPrimaryLeft)

  self.primary_right_panel = self:addBevelPanel(400, 258, 130, 28, COL_AMBER)
      :setLabel("Move Room", self.font, "center")
  self.primary_right_btn = self.primary_right_panel:makeButton(0, 0, 130, 28, nil, self.onClickPrimaryRight)

  -- Action Row 2 (y = 292, h = 26)
  self.sec_left_panel = self:addBevelPanel(266, 292, 130, 26, COL_RED)
      :setLabel("Delete", self.font, "center")
  self.sec_left_btn = self.sec_left_panel:makeButton(0, 0, 130, 26, nil, self.onClickSecondaryLeft)

  self.sec_right_panel = self:addBevelPanel(400, 292, 130, 26, COL_BLUE)
      :setLabel("Duplicate", self.font, "center")
  self.sec_right_btn = self.sec_right_panel:makeButton(0, 0, 130, 26, nil, self.onClickSecondaryRight)

  -- Status strip (y = 324, h = 26)
  self.status_panel = self:addBevelPanel(266, 324, 264, 26, COL_HEADER)
      :setLabel(self.status_text, self.font, "center")
      :setAutoClip(true)
  self.status_panel.lowered = true

  self:refreshData()
end

function UIRoomBlueprints:getActiveItems()
  if self.active_tab == "blueprints" then
    return self.controller.getBlueprints()
  else
    return self.hospital_rooms
  end
end

function UIRoomBlueprints:setStatus(msg)
  self.status_text = tostring(msg or "")
  self.status_panel:setLabel(self.status_text, self.font, "center")
end

function UIRoomBlueprints:refreshData()
  self.hospital_rooms = Core.listHospitalRooms(self.world, self.hospital)
  local bps = self.controller.getBlueprints()

  self.tab_bp_panel:setLabel(string.format("Blueprints (%d)", #bps), self.font, "center")
  self.tab_rooms_panel:setLabel(string.format("Hospital (%d)", #self.hospital_rooms), self.font, "center")

  if self.active_tab == "blueprints" then
    self.tab_bp_panel:setColour(COL_TAB_ON)
    self.tab_rooms_panel:setColour(COL_TAB_OFF)
  else
    self.tab_bp_panel:setColour(COL_TAB_OFF)
    self.tab_rooms_panel:setColour(COL_TAB_ON)
  end

  local items = self:getActiveItems()
  if #items == 0 then
    self.selected_index = 0
    self.scroll_offset = 0
  else
    if self.selected_index < 1 then self.selected_index = 1 end
    if self.selected_index > #items then self.selected_index = #items end
    local max_scroll = math.max(0, #items - NUM_ROWS)
    if self.scroll_offset > max_scroll then self.scroll_offset = max_scroll end
    if self.scroll_offset < 0 then self.scroll_offset = 0 end
  end

  self:updateListRows()
  self:updateInspector()
end

function UIRoomBlueprints:updateListRows()
  local items = self:getActiveItems()
  local is_bp = (self.active_tab == "blueprints")

  for i = 1, NUM_ROWS do
    local idx = self.scroll_offset + i
    local item = items[idx]
    local pnl = self.row_panels[i]
    local btn = self.row_buttons[i]

    if item then
      local label
      if is_bp then
        local nm = Core.unwrapString(item.name or item.room_name, item.room_id)
        local dim = string.format("(%dx%d)", item.width or 0, item.height or 0)
        if nm:find(dim, 1, true) then
          label = " " .. nm
        else
          label = " " .. nm .. " " .. dim
        end
      else
        label = string.format(" %s (%dx%d) #%d", Core.unwrapString(item.room_info.name, item.room_info.id),
            item.width, item.height, item.id or idx)
      end
      pnl:setLabel(label, self.font, "left")
      pnl:setColour(idx == self.selected_index and COL_ROW_SEL or COL_ROW)
      btn:enable(true)
    else
      pnl:setLabel("", self.font, "left")
      pnl:setColour(COL_PANEL)
      btn:enable(false)
    end
  end

  local max_scroll = math.max(0, #items - NUM_ROWS)
  self.scroll_up_btn:enable(self.scroll_offset > 0)
  self.scroll_down_btn:enable(self.scroll_offset < max_scroll)
end

function UIRoomBlueprints:updateInspector()
  local items = self:getActiveItems()
  local sel = (self.selected_index >= 1) and items[self.selected_index] or nil
  local is_bp = (self.active_tab == "blueprints")

  if self.rename_box.active then
    self.rename_box:setActive(false)
  end

  if is_bp then
    self.rename_panel:setVisible(true)
    self.rename_save_panel:setVisible(true)
    self.rename_box.enabled = (sel ~= nil)
    self.rename_save_btn:enable(sel ~= nil)

    if sel then
      local sel_name = Core.unwrapString(sel.name or sel.room_name, sel.room_id)
      self.detail_title_panel:setLabel(sel_name, self.font, "center")
      self.rename_box:setText(Core.unwrapString(sel.name, ""))

      local room_info = TheApp.rooms[sel.room_id]
      local rname = room_info and Core.unwrapString(room_info.name, sel.room_id)
          or Core.unwrapString(sel.room_name, sel.room_id)
      local cost = Core.computeCost(sel, self.hospital, self.world)
      local avail_ok, avail_err = Core.checkAvailability(sel, self.hospital, self.world, false)
      local door_str = capitalize(sel.door and sel.door.wall or "?")
      if sel.swing_doors then
        door_str = door_str .. " (Swing)"
      end
      local win_count = sel.windows and #sel.windows or 0
      local obj_count = sel.objects and #sel.objects or 0
      local cost_line = self.world.free_build_mode and "Cost: FREE (Free Build)"
          or string.format("Cost: $%d (Cash: $%d)", cost, self.hospital.balance)

      local lines = {
        "Type: " .. rname,
        string.format("Size: %dx%d - Door: %s", sel.width, sel.height, door_str),
        string.format("Windows: %d - Items: %d", win_count, obj_count),
        cost_line,
        avail_ok and "Status: Ready to stamp" or ("Unavailable: " .. tostring(avail_err)),
        "Contents:",
      }
      local summary_lines = wrapTextLines(Core.summarizeObjects(sel), 36, 4)
      for _, sl in ipairs(summary_lines) do
        lines[#lines + 1] = "  " .. sl
      end
      self.detail_body_panel:setLabel(lines, self.font, "left")

      self.primary_left_panel:setLabel("Stamp Blueprint", self.font, "center")
      self.primary_left_panel:setColour(COL_GREEN)
      self.primary_left_btn:enable(avail_ok)
      self.primary_left_btn:setTooltip("Place a complete copy of this room on the hospital map")

      self.primary_right_panel:setLabel("Pick Move", self.font, "center")
      self.primary_right_panel:setColour(COL_AMBER)
      self.primary_right_btn:enable(true)
      self.primary_right_btn:setTooltip("Click any existing room on the map to relocate it intact")

      self.sec_left_panel:setLabel("Delete", self.font, "center")
      self.sec_left_panel:setColour(COL_RED)
      self.sec_left_btn:enable(true)
      self.sec_left_btn:setTooltip("Remove this blueprint from your library")

      self.sec_right_panel:setLabel("Duplicate", self.font, "center")
      self.sec_right_panel:setColour(COL_BLUE)
      self.sec_right_btn:enable(true)
      self.sec_right_btn:setTooltip("Create a copy of this blueprint entry")
    else
      self.detail_title_panel:setLabel("No Saved Blueprints", self.font, "center")
      self.rename_box:setText("")
      self.detail_body_panel:setLabel({
        "Your blueprint library is empty.",
        "",
        "How to save a blueprint:",
        "1. Click 'Pick Copy' above and click",
        "   any built room in your hospital,",
        "2. Hover a room and press Ctrl+Shift+C,",
        "3. Or switch to the 'Hospital' tab.",
        "",
        "Blueprints persist across levels!",
      }, self.font, "left")

      self.primary_left_panel:setLabel("Stamp Blueprint", self.font, "center")
      self.primary_left_panel:setColour(COL_GREEN)
      self.primary_left_btn:enable(false)

      self.primary_right_panel:setLabel("Pick Move", self.font, "center")
      self.primary_right_panel:setColour(COL_AMBER)
      self.primary_right_btn:enable(true)

      self.sec_left_panel:setLabel("Delete", self.font, "center")
      self.sec_left_panel:setColour(COL_RED)
      self.sec_left_btn:enable(false)

      self.sec_right_panel:setLabel("Duplicate", self.font, "center")
      self.sec_right_panel:setColour(COL_BLUE)
      self.sec_right_btn:enable(false)
    end
  else
    -- Hospital Rooms tab
    self.rename_panel:setVisible(false)
    self.rename_save_panel:setVisible(false)
    self.rename_box.enabled = false
    self.rename_save_btn:enable(false)

    if sel then
      local bp = Core.captureRoom(sel, self.world, false)
      local rname = Core.unwrapString(sel.room_info.name, sel.room_info.id)
      self.detail_title_panel:setLabel(string.format("%s #%d", rname, sel.id or 0), self.font, "center")

      local occ = Core.countRoomOccupants(sel)
      local fee = bp and Core.computeMoveFee(bp, self.hospital, self.world) or 0
      local stamp_cost = bp and Core.computeCost(bp, self.hospital, self.world) or 0
      local door_str = bp and capitalize(bp.door.wall) or "?"
      local win_count = bp and #bp.windows or 0
      local obj_count = bp and #bp.objects or 0

      local lines = {
        string.format("Location: (%d, %d) - Size: %dx%d", sel.x, sel.y, sel.width, sel.height),
        string.format("Door: %s - Windows: %d - Items: %d", door_str, win_count, obj_count),
        string.format("Occupants inside: %d", occ),
        string.format("Clone Cost: $%d - Move Fee: $%d", stamp_cost, fee),
        "Machines keep strength & usage on move!",
        "Contents:",
      }
      if bp then
        local summary_lines = wrapTextLines(Core.summarizeObjects(bp), 36, 4)
        for _, sl in ipairs(summary_lines) do
          lines[#lines + 1] = "  " .. sl
        end
      end
      self.detail_body_panel:setLabel(lines, self.font, "left")

      self.primary_left_panel:setLabel("Copy Blueprint", self.font, "center")
      self.primary_left_panel:setColour(COL_GREEN)
      self.primary_left_btn:enable(true)
      self.primary_left_btn:setTooltip("Save this room's layout to your Blueprints library")

      self.primary_right_panel:setLabel("Move Intact", self.font, "center")
      self.primary_right_panel:setColour(COL_AMBER)
      self.primary_right_btn:enable(true)
      self.primary_right_btn:setTooltip("Relocate this room and all its items intact")

      self.sec_left_panel:setLabel("Jump to Room", self.font, "center")
      self.sec_left_panel:setColour(COL_BLUE)
      self.sec_left_btn:enable(true)
      self.sec_left_btn:setTooltip("Center camera on this room")

      self.sec_right_panel:setLabel("Refresh List", self.font, "center")
      self.sec_right_panel:setColour(COL_BLUE)
      self.sec_right_btn:enable(true)
      self.sec_right_btn:setTooltip("Refresh the list of hospital rooms")
    else
      self.detail_title_panel:setLabel("No Built Rooms", self.font, "center")
      self.detail_body_panel:setLabel({
        "No finished rooms found in your",
        "hospital yet.",
        "",
        "Build any room, then come back here",
        "(or press Ctrl+Shift+C while hovering",
        "a room) to copy or relocate it!",
      }, self.font, "left")

      self.primary_left_panel:setLabel("Copy Blueprint", self.font, "center")
      self.primary_left_panel:setColour(COL_GREEN)
      self.primary_left_btn:enable(false)

      self.primary_right_panel:setLabel("Move Intact", self.font, "center")
      self.primary_right_panel:setColour(COL_AMBER)
      self.primary_right_btn:enable(false)

      self.sec_left_panel:setLabel("Jump to Room", self.font, "center")
      self.sec_left_panel:setColour(COL_BLUE)
      self.sec_left_btn:enable(false)

      self.sec_right_panel:setLabel("Refresh List", self.font, "center")
      self.sec_right_panel:setColour(COL_BLUE)
      self.sec_right_btn:enable(true)
    end
  end
end

function UIRoomBlueprints:onClickTabBlueprints()
  self.active_tab = "blueprints"
  self.scroll_offset = 0
  self.selected_index = 1
  self:refreshData()
end

function UIRoomBlueprints:onClickTabRooms()
  self.active_tab = "rooms"
  self.scroll_offset = 0
  self.selected_index = 1
  self:refreshData()
end

function UIRoomBlueprints:onClickListRow(_, btn)
  if not btn or not btn.row_index then return end
  local idx = self.scroll_offset + btn.row_index
  local items = self:getActiveItems()
  if idx >= 1 and idx <= #items then
    self.selected_index = idx
    self:updateListRows()
    self:updateInspector()
  end
end

function UIRoomBlueprints:onScrollUp()
  if self.scroll_offset > 0 then
    self.scroll_offset = self.scroll_offset - 1
    self:updateListRows()
  end
end

function UIRoomBlueprints:onScrollDown()
  local items = self:getActiveItems()
  local max_scroll = math.max(0, #items - NUM_ROWS)
  if self.scroll_offset < max_scroll then
    self.scroll_offset = self.scroll_offset + 1
    self:updateListRows()
  end
end

function UIRoomBlueprints:onMouseWheel(x, y)
  local s = TheApp.config.ui_scale
  if self:hitTest(self.cursor_x, self.cursor_y) then
    if y > 0 then
      self:onScrollUp()
      return true
    elseif y < 0 then
      self:onScrollDown()
      return true
    end
  end
  local _ = s
  return UIResizable.onMouseWheel(self, x, y)
end

function UIRoomBlueprints:onClickPickCopy()
  local ui = self.ui
  local ctrl = self.controller
  self:close()
  ctrl.startPickCopy(ui)
end

function UIRoomBlueprints:onClickPickMove()
  local ui = self.ui
  local ctrl = self.controller
  self:close()
  ctrl.startPickMove(ui)
end

function UIRoomBlueprints:onClickRename()
  if self.active_tab ~= "blueprints" then return end
  local bps = self.controller.getBlueprints()
  local bp = bps[self.selected_index]
  if not bp then return end

  if self.rename_box.active then
    self.rename_box:setActive(false)
  end
  local new_name = tostring(self.rename_box.text or ""):match("^%s*(.-)%s*$")
  if #new_name == 0 then
    self:setStatus("Name cannot be empty.")
    self.ui:playSound("wrong2.wav")
    return
  end
  self.controller.renameBlueprint(self.selected_index, new_name)
  self:setStatus("Renamed to: " .. new_name)
  self:refreshData()
end

function UIRoomBlueprints:onClickPrimaryLeft()
  local items = self:getActiveItems()
  local sel = items[self.selected_index]
  if not sel then return end

  if self.active_tab == "blueprints" then
    local ui = self.ui
    local ctrl = self.controller
    self:close()
    ctrl.startStamp(ui, sel)
  else
    local ok, msg = self.controller.copyRoomToLibrary(self.ui, sel)
    if ok then
      self.ui:playSound("YesX.wav")
      self:setStatus(msg)
      self:refreshData()
    else
      self.ui:playSound("wrong2.wav")
      self:setStatus(msg or "Failed to copy room.")
    end
  end
end

function UIRoomBlueprints:onClickPrimaryRight()
  local ui = self.ui
  local ctrl = self.controller
  if self.active_tab == "blueprints" then
    self:close()
    ctrl.startPickMove(ui)
  else
    local sel = self.hospital_rooms[self.selected_index]
    if not sel then return end
    self:close()
    ctrl.startMoveRoom(ui, sel)
  end
end

function UIRoomBlueprints:onClickSecondaryLeft()
  local items = self:getActiveItems()
  local sel = items[self.selected_index]
  if not sel then return end

  if self.active_tab == "blueprints" then
    local name = Core.unwrapString(sel.name, sel.room_id)
    self.controller.deleteBlueprint(self.selected_index)
    self:setStatus("Deleted: " .. name)
    self:refreshData()
  else
    -- Center camera on the selected hospital room
    local cx = sel.x + sel.width / 2
    local cy = sel.y + sel.height / 2
    local sx, sy = self.ui.app.map:WorldToScreen(cx, cy)
    self.ui:scrollMapTo(sx, sy)
    self:setStatus(string.format("Centered on %s (%d, %d)",
        Core.unwrapString(sel.room_info.name, sel.room_info.id), sel.x, sel.y))
  end
end

function UIRoomBlueprints:onClickSecondaryRight()
  if self.active_tab == "blueprints" then
    local bps = self.controller.getBlueprints()
    local sel = bps[self.selected_index]
    if not sel then return end
    local new_idx = self.controller.duplicateBlueprint(self.selected_index)
    if new_idx then
      self.selected_index = new_idx
      self:setStatus("Duplicated blueprint.")
      self:refreshData()
    end
  else
    self:refreshData()
    self:setStatus("Hospital room list refreshed.")
  end
end

return UIRoomBlueprints
