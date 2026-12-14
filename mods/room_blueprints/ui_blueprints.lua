-- Room Blueprints & Relocator: Native UIResizable Library, Starters & Relocator Dialog
-- Fits comfortably at both 640x480@1x and 3840x2160@3x (560x382 logical px).
-- Zero anonymous closures; mod_transient = true for 100% vanilla savegame safety.

local Core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
local Wing = ModLoader.requireModFile("room_blueprints", "wing_blueprints.lua")

local T = (ModLoader and ModLoader.THEME) or {
  bg          = { red = 154, green = 146, blue = 198 },
  header      = { red = 174, green = 166, blue = 218 },
  panel       = { red = 134, green = 126, blue = 178 },
  row         = { red = 144, green = 136, blue = 188 },
  row_alt     = { red = 133, green = 128, blue = 183 },
  inset       = { red = 118, green = 110, blue = 162 },
  btn         = { red = 154, green = 146, blue = 198 },
  btn_primary = { red = 98,  green = 158, blue = 118 },
  ok          = { red = 94,  green = 164, blue = 112 },
  warn        = { red = 204, green = 152, blue = 68  },
  danger      = { red = 198, green = 84,  blue = 90  },
  neutral     = { red = 127, green = 123, blue = 149 },
  accent      = { red = 104, green = 148, blue = 192 },
  close_btn   = { red = 186, green = 96,  blue = 102 },
}

local COL_BG        = T.bg
local COL_HEADER    = T.header
local COL_PANEL     = T.panel
local COL_ROW       = T.row
local COL_ROW_SEL   = T.accent
local COL_TAB_ON    = T.accent
local COL_TAB_OFF   = T.neutral
local COL_GREEN     = T.btn_primary
local COL_OK        = T.ok
local COL_AMBER     = T.warn
local COL_RED       = T.danger
local COL_CLOSE     = T.close_btn
local COL_BLUE      = T.accent
local COL_TEXTBOX   = T.inset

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
  self:UIResizable(ui, 560, 382, COL_BG)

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
  self.status_text = status_msg or "Pick a blueprint, Starter, or Furnish."
  self.hospital_rooms = {}
  self.starter_blueprints = {}
  self.wing_items = {}

  -- Header bar (y = 8, h = 24)
  self:addBevelPanel(10, 8, 240, 24, COL_HEADER)
      :setLabel("Room Blueprints & Relocator", self.font, "center").lowered = true

  self:addBevelPanel(254, 8, 78, 24, COL_GREEN)
      :setLabel("Pick Copy", self.font, "center")
      :makeButton(0, 0, 78, 24, nil, self.onClickPickCopy)
      :setTooltip("Click any built room on the map to copy its layout (Ctrl+Shift+C)")

  self:addBevelPanel(336, 8, 78, 24, COL_AMBER)
      :setLabel("Pick Move", self.font, "center")
      :makeButton(0, 0, 78, 24, nil, self.onClickPickMove)
      :setTooltip("Click any built room on the map to relocate it intact")

  self:addBevelPanel(418, 8, 98, 24, COL_BLUE)
      :setLabel("Import Code", self.font, "center")
      :makeButton(0, 0, 98, 24, nil, self.onClickImportCode)
      :setTooltip("Import a CTHBP1 blueprint share code from clipboard or text")

  self:addBevelPanel(520, 8, 30, 24, COL_CLOSE)
      :setLabel("X", self.font, "center")
      :makeButton(0, 0, 30, 24, nil, self.close)
      :setTooltip("Close Blueprints window (Esc)")

  -- Left pane 4 tabs (x = 10 .. 274, total w = 264: 64+2+64+2+66+2+64 = 264)
  self.tab_bp_panel = self:addBevelPanel(10, 38, 64, 22, COL_TAB_ON)
      :setLabel("Saved(0)", self.font, "center")
  self.tab_bp_btn = self.tab_bp_panel:makeButton(0, 0, 64, 22, nil, self.onClickTabBlueprints)
      :setTooltip("Saved single-room blueprints persisted across levels")

  self.tab_rooms_panel = self:addBevelPanel(76, 38, 64, 22, COL_TAB_OFF)
      :setLabel("Rooms(0)", self.font, "center")
  self.tab_rooms_btn = self.tab_rooms_panel:makeButton(0, 0, 64, 22, nil, self.onClickTabRooms)
      :setTooltip("Rooms currently built in your hospital")

  self.tab_starters_panel = self:addBevelPanel(142, 38, 66, 22, COL_TAB_OFF)
      :setLabel("Start(8)", self.font, "center")
  self.tab_starters_btn = self.tab_starters_panel:makeButton(0, 0, 66, 22, nil, self.onClickTabStarters)
      :setTooltip("8 built-in authentic Pro Starter room layouts")

  self.tab_wings_panel = self:addBevelPanel(210, 38, 64, 22, COL_TAB_OFF)
      :setLabel("Wings(2)", self.font, "center")
  self.tab_wings_btn = self.tab_wings_panel:makeButton(0, 0, 64, 22, nil, self.onClickTabWings)
      :setTooltip("Multi-room Wing Blueprints & Pro Starter Wings (CTHWP1)")

  -- Scrollable 10-row list (y = 66 .. 286, each h = 20, w = 236)
  self.row_panels = {}
  self.row_buttons = {}
  for i = 1, NUM_ROWS do
    local ry = 66 + (i - 1) * 22
    local pnl = self:addBevelPanel(10, ry, 236, 20, COL_ROW)
        :setLabel("", self.font, "left")
        :setAutoClip(true)
    local btn = pnl:makeButton(0, 0, 236, 20, nil, self.onClickListRow)
    btn.row_index = i
    self.row_panels[i] = pnl
    self.row_buttons[i] = btn
  end

  -- Scroll Up / indicator / Down buttons (x = 250, w = 24)
  self.scroll_up_btn = self:addBevelPanel(250, 66, 24, 24, COL_BLUE)
      :setLabel("Up", self.font, "center")
      :makeButton(0, 0, 24, 24, nil, self.onScrollUp)
      :setTooltip("Scroll up")

  self.scroll_info_panel = self:addBevelPanel(250, 92, 24, 166, COL_PANEL)
      :setLabel("", self.font, "center")
  self.scroll_info_panel.lowered = true

  self.scroll_down_btn = self:addBevelPanel(250, 260, 24, 24, COL_BLUE)
      :setLabel("Dn", self.font, "center")
      :makeButton(0, 0, 24, 24, nil, self.onScrollDown)
      :setTooltip("Scroll down")

  -- Bottom-left utility bar: Corridor Auto-Furnisher + Auto-Thermostat (y = 292, h = 26)
  self.furnish_panel = self:addBevelPanel(10, 292, 128, 26, COL_GREEN)
      :setLabel("Auto-Furnish", self.font, "center")
  self.furnish_btn = self.furnish_panel:makeButton(0, 0, 128, 26, nil, self.onClickAutoFurnish)
      :setTooltip("Auto-furnish an owned plot's corridors (Ctrl+Shift+F)")

  self.thermo_panel = self:addBevelPanel(142, 292, 132, 26, COL_BLUE)
      :setLabel("Thermostat: OFF", self.font, "center")
  self.thermo_btn = self.thermo_panel:makeButton(0, 0, 132, 26, nil, self.onClickToggleThermostat)
      :setTooltip("Auto-Thermostat: keep patient warmth in ideal 0.24-0.34 band")

  -- Bottom-left compact hotkey hint box (y = 322, h = 50)
  self.hint_panel = self:addBevelPanel(10, 322, 264, 50, COL_PANEL)
      :setLabel({
        "Ctrl+F6: Library - R: Rotate 90 deg",
        "Ctrl+Shift+C: Copy - Ctrl+Shift+F: Furnish",
        "Shift+Click: Stamp multiple copies",
      }, self.font, "left")
  self.hint_panel.lowered = true

  -- Right pane: Inspector & Actions (x = 282, w = 268)
  self.detail_title_panel = self:addBevelPanel(282, 38, 268, 22, COL_HEADER)
      :setLabel("No Selection", self.font, "center")
      :setAutoClip(true)
  self.detail_title_panel.lowered = true

  -- Rename bar (for Saved Blueprints tab, y = 66, h = 22)
  self.rename_panel = self:addBevelPanel(282, 66, 196, 22, COL_TEXTBOX)
      :setLabel("", self.font, "left")
      :setAutoClip(true)
  self.rename_panel.lowered = true
  self.rename_box = self.rename_panel:makeTextbox(nil, nil)
      :allowedInput({ "alpha", "numbers", "misc" })
      :characterLimit(28)

  self.rename_save_panel = self:addBevelPanel(482, 66, 68, 22, COL_BLUE)
      :setLabel("Rename", self.font, "center")
  self.rename_save_btn = self.rename_save_panel:makeButton(0, 0, 68, 22, nil, self.onClickRename)
      :setTooltip("Save new name for the selected blueprint")

  -- Details body panel (y = 94, h = 176)
  self.detail_body_panel = self:addBevelPanel(282, 94, 268, 176, COL_PANEL)
      :setLabel({ "" }, self.font, "left")
  self.detail_body_panel.lowered = true

  -- Action Row 1 (y = 276, h = 28)
  self.primary_left_panel = self:addBevelPanel(282, 276, 132, 28, COL_GREEN)
      :setLabel("Stamp Blueprint", self.font, "center")
  self.primary_left_btn = self.primary_left_panel:makeButton(0, 0, 132, 28, nil, self.onClickPrimaryLeft)

  self.primary_right_panel = self:addBevelPanel(418, 276, 132, 28, COL_AMBER)
      :setLabel("Share Code", self.font, "center")
  self.primary_right_btn = self.primary_right_panel:makeButton(0, 0, 132, 28, nil, self.onClickPrimaryRight)

  -- Action Row 2 (y = 310, h = 26)
  self.sec_left_panel = self:addBevelPanel(282, 310, 132, 26, COL_RED)
      :setLabel("Delete", self.font, "center")
  self.sec_left_btn = self.sec_left_panel:makeButton(0, 0, 132, 26, nil, self.onClickSecondaryLeft)

  self.sec_right_panel = self:addBevelPanel(418, 310, 132, 26, COL_BLUE)
      :setLabel("Duplicate", self.font, "center")
  self.sec_right_btn = self.sec_right_panel:makeButton(0, 0, 132, 26, nil, self.onClickSecondaryRight)

  -- Status strip (y = 342, h = 30)
  self.status_panel = self:addBevelPanel(282, 342, 268, 30, COL_HEADER)
      :setLabel(self.status_text, self.font, "center")
      :setAutoClip(true)
  self.status_panel.lowered = true

  self:refreshData()
end

function UIRoomBlueprints:getActiveItems()
  if self.active_tab == "blueprints" then
    return self.controller.getBlueprints()
  elseif self.active_tab == "starters" then
    return self.starter_blueprints
  elseif self.active_tab == "wings" then
    return self.wing_items
  else
    return self.hospital_rooms
  end
end

function UIRoomBlueprints:setStatus(msg)
  self.status_text = tostring(msg or "")
  self.status_panel:setLabel(self.status_text, self.font, "center")
end

function UIRoomBlueprints:refreshThermostatButton()
  local on = self.controller.isAutoThermostatEnabled and self.controller.isAutoThermostatEnabled() or false
  self.thermo_panel:setLabel(on and "Thermostat: ON" or "Thermostat: OFF", self.font, "center")
  self.thermo_panel:setColour(on and COL_OK or COL_BLUE)
end

function UIRoomBlueprints:refreshData()
  self.hospital_rooms = Core.listHospitalRooms(self.world, self.hospital)
  self.starter_blueprints = self.controller.getStarters
      and self.controller.getStarters(self.hospital, self.world)
      or Core.getStarterBlueprints(self.hospital, self.world)
  self.wing_items = self.controller.getAllWings
      and self.controller.getAllWings(self.hospital, self.world)
      or Wing.getStarterWings(self.hospital, self.world)
  local bps = self.controller.getBlueprints()

  self.tab_bp_panel:setLabel(string.format("Saved(%d)", #bps), self.font, "center")
  self.tab_rooms_panel:setLabel(string.format("Rooms(%d)", #self.hospital_rooms), self.font, "center")
  self.tab_starters_panel:setLabel(string.format("Start(%d)", #self.starter_blueprints), self.font, "center")
  self.tab_wings_panel:setLabel(string.format("Wings(%d)", #self.wing_items), self.font, "center")

  self.tab_bp_panel:setColour(self.active_tab == "blueprints" and COL_TAB_ON or COL_TAB_OFF)
  self.tab_rooms_panel:setColour(self.active_tab == "rooms" and COL_TAB_ON or COL_TAB_OFF)
  self.tab_starters_panel:setColour(self.active_tab == "starters" and COL_TAB_ON or COL_TAB_OFF)
  self.tab_wings_panel:setColour(self.active_tab == "wings" and COL_TAB_ON or COL_TAB_OFF)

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

  self:refreshThermostatButton()
  self:updateListRows()
  self:updateInspector()
end

function UIRoomBlueprints:updateListRows()
  local items = self:getActiveItems()
  local is_rooms = (self.active_tab == "rooms")

  for i = 1, NUM_ROWS do
    local idx = self.scroll_offset + i
    local item = items[idx]
    local pnl = self.row_panels[i]
    local btn = self.row_buttons[i]

    if item then
      local label
      if not is_rooms then
        local nm = Core.unwrapString(item.name or item.room_name, item.room_id)
        local dim = string.format("(%dx%d)", item.width or 0, item.height or 0)
        if nm:find(dim, 1, true) then
          label = " " .. nm
        else
          label = " " .. nm .. " " .. dim
        end
      else
        label = string.format(" %s (%dx%d) (%d)", Core.unwrapString(item.room_info.name, item.room_info.id),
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

function UIRoomBlueprints:renderBlueprintDetails(sel, is_starter)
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
  }
  if avail_ok then
    lines[#lines + 1] = is_starter and "Pro Starter - Ready to stamp!" or "Status: Ready to stamp"
  else
    local err_lines = wrapTextLines("Locked: " .. tostring(avail_err), 34, 2)
    for _, el in ipairs(err_lines) do
      lines[#lines + 1] = el
    end
  end
  lines[#lines + 1] = "Contents:"
  local summary_lines = wrapTextLines(Core.summarizeObjects(sel), 33, 3)
  for _, sl in ipairs(summary_lines) do
    lines[#lines + 1] = "  " .. sl
  end
  self.detail_body_panel:setLabel(lines, self.font, "left")
  return avail_ok
end

function UIRoomBlueprints:updateInspector()
  local items = self:getActiveItems()
  local sel = (self.selected_index >= 1) and items[self.selected_index] or nil

  if self.rename_box.active then
    self.rename_box:setActive(false)
  end

  if self.active_tab == "blueprints" then
    self.rename_panel:setVisible(true)
    self.rename_save_panel:setVisible(true)
    self.rename_box.enabled = (sel ~= nil)
    self.rename_save_btn:enable(sel ~= nil)

    if sel then
      local sel_name = Core.unwrapString(sel.name or sel.room_name, sel.room_id)
      self.detail_title_panel:setLabel(sel_name, self.font, "center")
      self.rename_box:setText(Core.unwrapString(sel.name, ""))
      local avail_ok = self:renderBlueprintDetails(sel, false)

      self.primary_left_panel:setLabel("Stamp Blueprint", self.font, "center")
      self.primary_left_panel:setColour(COL_GREEN)
      self.primary_left_btn:enable(avail_ok)
      self.primary_left_btn:setTooltip("Place a complete copy of this room on the hospital map")

      self.primary_right_panel:setLabel("Share Code", self.font, "center")
      self.primary_right_panel:setColour(COL_BLUE)
      self.primary_right_btn:enable(true)
      self.primary_right_btn:setTooltip("Export a CTHBP1 share code to copy and share with friends")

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
        "Quick ways to get started:",
        string.format("1. Click 'Starters (%d)' to stamp or load", #self.starter_blueprints),
        "   validated Pro Starter rooms!",
        "2. Click 'Import Code' for CTHBP1 codes,",
        "3. Or click 'Pick Copy' on any room.",
        "",
        "Blueprints persist across all levels!",
      }, self.font, "left")

      self.primary_left_panel:setLabel("Load Starters", self.font, "center")
      self.primary_left_panel:setColour(COL_GREEN)
      self.primary_left_btn:enable(true)
      self.primary_left_btn:setTooltip(
          string.format("Add all %d Pro Starter Templates to your saved library", #self.starter_blueprints))

      self.primary_right_panel:setLabel("Import Code", self.font, "center")
      self.primary_right_panel:setColour(COL_BLUE)
      self.primary_right_btn:enable(true)
      self.primary_right_btn:setTooltip("Paste a CTHBP1 share code to import a blueprint")

      self.sec_left_panel:setLabel("Delete", self.font, "center")
      self.sec_left_panel:setColour(COL_RED)
      self.sec_left_btn:enable(false)

      self.sec_right_panel:setLabel("Duplicate", self.font, "center")
      self.sec_right_panel:setColour(COL_BLUE)
      self.sec_right_btn:enable(false)
    end
  elseif self.active_tab == "starters" then
    self.rename_panel:setVisible(false)
    self.rename_save_panel:setVisible(false)
    self.rename_box.enabled = false
    self.rename_save_btn:enable(false)

    if sel then
      local sel_name = Core.unwrapString(sel.name or sel.room_name, sel.room_id)
      self.detail_title_panel:setLabel(sel_name, self.font, "center")
      local avail_ok = self:renderBlueprintDetails(sel, true)

      self.primary_left_panel:setLabel("Stamp Starter", self.font, "center")
      self.primary_left_panel:setColour(COL_GREEN)
      self.primary_left_btn:enable(avail_ok)
      self.primary_left_btn:setTooltip("Stamp this Pro Starter directly onto your hospital map")

      self.primary_right_panel:setLabel("Save to Library", self.font, "center")
      self.primary_right_panel:setColour(COL_AMBER)
      self.primary_right_btn:enable(true)
      self.primary_right_btn:setTooltip("Save this starter template into your editable Saved library")

      self.sec_left_panel:setLabel(string.format("Load All (%d)", #self.starter_blueprints), self.font, "center")
      self.sec_left_panel:setColour(COL_BLUE)
      self.sec_left_btn:enable(true)
      self.sec_left_btn:setTooltip("Add all missing Pro Starter templates to your Saved library")

      self.sec_right_panel:setLabel("Share Code", self.font, "center")
      self.sec_right_panel:setColour(COL_BLUE)
      self.sec_right_btn:enable(true)
      self.sec_right_btn:setTooltip("Export this starter template as a CTHBP1 share code")
    end
  elseif self.active_tab == "wings" then
    self.rename_panel:setVisible(false)
    self.rename_save_panel:setVisible(false)
    self.rename_box.enabled = false
    self.rename_save_btn:enable(false)

    if sel then
      local wname = Core.unwrapString(sel.name, "Hospital Wing")
      self.detail_title_panel:setLabel(wname, self.font, "center")
      local cost = Wing.computeCost(sel, self.hospital, self.world)
      local avail_ok, avail_err = Wing.checkAvailability(sel, self.hospital, self.world)
      local n_rooms = #(sel.rooms or {})
      local n_corr = #(sel.corridor_items or {})
      local cost_line = self.world.free_build_mode and "Cost: FREE (Free Build)"
          or string.format("Cost: $%d (Cash: $%d)", cost, self.hospital.balance or 0)
      local tag = sel.is_starter and "Pro Starter Wing - Ready!" or "Saved Multi-Room Wing"
      local lines = {
        string.format("Footprint: %dx%d - Rooms: %d", sel.width or 0, sel.height or 0, n_rooms),
        string.format("Corridor Furniture: %d items", n_corr),
        cost_line,
      }
      if avail_ok then
        lines[#lines + 1] = tag
      else
        local err_lines = wrapTextLines("Locked: " .. tostring(avail_err), 34, 2)
        for _, el in ipairs(err_lines) do lines[#lines + 1] = el end
      end
      lines[#lines + 1] = "Wing Layout:"
      local sum_lines = wrapTextLines(Wing.summarizeWing(sel), 33, 3)
      for _, sl in ipairs(sum_lines) do lines[#lines + 1] = "  " .. sl end
      self.detail_body_panel:setLabel(lines, self.font, "left")

      self.primary_left_panel:setLabel("Stamp Wing", self.font, "center")
      self.primary_left_panel:setColour(COL_GREEN)
      self.primary_left_btn:enable(avail_ok)
      self.primary_left_btn:setTooltip("Stamp this entire multi-room wing (press R to rotate 90 deg)")

      self.primary_right_panel:setLabel("Capture Wing", self.font, "center")
      self.primary_right_panel:setColour(COL_AMBER)
      self.primary_right_btn:enable(true)
      self.primary_right_btn:setTooltip("Drag a box across hospital rooms + corridor furniture to save as a Wing")

      self.sec_left_panel:setLabel("Share Wing", self.font, "center")
      self.sec_left_panel:setColour(COL_BLUE)
      self.sec_left_btn:enable(true)
      self.sec_left_btn:setTooltip("Export this Wing as a CTHWP1 share code")

      if sel.is_starter then
        self.sec_right_panel:setLabel("Save Wing", self.font, "center")
        self.sec_right_panel:setColour(COL_BLUE)
        self.sec_right_btn:enable(true)
        self.sec_right_btn:setTooltip("Copy this Pro Starter Wing into your saved wings")
      else
        self.sec_right_panel:setLabel("Delete Wing", self.font, "center")
        self.sec_right_panel:setColour(COL_RED)
        self.sec_right_btn:enable(true)
        self.sec_right_btn:setTooltip("Delete this saved Wing Blueprint")
      end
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
      self.detail_title_panel:setLabel(string.format("%s (%d)", rname, sel.id or 0), self.font, "center")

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
        "Try the Starters tab to stamp a ready",
        "GP Office or Pharmacy immediately, or",
        "build any room and copy it here!",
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

function UIRoomBlueprints:onClickTabStarters()
  self.active_tab = "starters"
  self.scroll_offset = 0
  self.selected_index = 1
  self:refreshData()
end

function UIRoomBlueprints:onClickTabWings()
  self.active_tab = "wings"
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

function UIRoomBlueprints:onClickImportCode()
  local ui = self.ui
  local ctrl = self.controller
  self:close()
  ctrl.openShareImport(ui)
end

function UIRoomBlueprints:onClickAutoFurnish()
  local ui = self.ui
  local ctrl = self.controller
  self:close()
  ctrl.openCorridorFurnisher(ui)
end

function UIRoomBlueprints:onClickToggleThermostat()
  local on = self.controller.toggleAutoThermostat()
  self.ui:playSound("selectx.wav")
  self:refreshThermostatButton()
  self:setStatus(on and "Auto-Thermostat ON (0.24-0.34)."
      or "Auto-Thermostat OFF.")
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

  if self.active_tab == "blueprints" then
    if sel then
      local ui = self.ui
      local ctrl = self.controller
      self:close()
      ctrl.startStamp(ui, sel)
    else
      -- Empty library shortcut: Load All Starters!
      local added = self.controller.loadAllStarters(self.hospital, self.world)
      self.ui:playSound("YesX.wav")
      self:setStatus(string.format("Loaded %d Pro Starter templates!", added))
      self:refreshData()
    end
  elseif self.active_tab == "starters" then
    if not sel then return end
    local ui = self.ui
    local ctrl = self.controller
    self:close()
    ctrl.startStamp(ui, sel)
  elseif self.active_tab == "wings" then
    if not sel then return end
    local ui = self.ui
    local ctrl = self.controller
    self:close()
    ctrl.startStampWing(ui, sel)
  else
    if not sel then return end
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
  local items = self:getActiveItems()
  local sel = items[self.selected_index]

  if self.active_tab == "blueprints" then
    self:close()
    if sel then
      ctrl.openShareExport(ui, sel)
    else
      ctrl.openShareImport(ui)
    end
  elseif self.active_tab == "starters" then
    if not sel then return end
    local ok, msg = ctrl.saveStarterToLibrary(sel)
    self.ui:playSound(ok and "YesX.wav" or "selectx.wav")
    self:setStatus(msg)
    self:refreshData()
  elseif self.active_tab == "wings" then
    self:close()
    ctrl.startPickWing(ui)
  else
    if not sel then return end
    self:close()
    ctrl.startMoveRoom(ui, sel)
  end
end

function UIRoomBlueprints:onClickSecondaryLeft()
  local items = self:getActiveItems()
  local sel = items[self.selected_index]

  if self.active_tab == "blueprints" then
    if not sel then return end
    local name = Core.unwrapString(sel.name, sel.room_id)
    self.controller.deleteBlueprint(self.selected_index)
    self:setStatus("Deleted: " .. name)
    self:refreshData()
  elseif self.active_tab == "starters" then
    local added = self.controller.loadAllStarters(self.hospital, self.world)
    self.ui:playSound("YesX.wav")
    if added > 0 then
      self:setStatus(string.format("Added %d Pro Starters to Saved!", added))
    else
      self:setStatus(string.format("All %d Starters already saved.", #self.starter_blueprints))
    end
    self:refreshData()
  elseif self.active_tab == "wings" then
    if not sel then return end
    local ui = self.ui
    local ctrl = self.controller
    self:close()
    ctrl.openShareExport(ui, sel)
  else
    if not sel then return end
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
  elseif self.active_tab == "starters" then
    local sel = self.starter_blueprints[self.selected_index]
    if not sel then return end
    local ui = self.ui
    local ctrl = self.controller
    self:close()
    ctrl.openShareExport(ui, sel)
  elseif self.active_tab == "wings" then
    local sel = self.wing_items[self.selected_index]
    if not sel then return end
    if sel.is_starter then
      local ok, msg = self.controller.saveWingToLibrary(sel)
      self.ui:playSound(ok and "YesX.wav" or "wrong2.wav")
      self:setStatus(msg or "Saved wing.")
      self:refreshData()
    else
      local saved_idx = sel._saved_index
      if saved_idx and self.controller.deleteWing(saved_idx) then
        self:setStatus("Deleted wing blueprint.")
        self:refreshData()
      end
    end
  else
    self:refreshData()
    self:setStatus("Hospital room list refreshed.")
  end
end

return UIRoomBlueprints
