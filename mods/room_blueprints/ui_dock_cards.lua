-- Room Blueprints & Relocator: Native Vanilla Dialog Dock Cards
-- Docks cleanly alongside UIBuildRoom, UIEditRoom, and UIFurnishCorridor
-- via ModLoader.attachDockCard. Zero button closures; mod_transient = true;
-- 100% Font01V-safe ASCII; zero truncation at 4K ui_scale = 3.

local Core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
local Furnisher = ModLoader.requireModFile("room_blueprints", "corridor_furnisher.lua")

local COL_BG     = { red = 138, green = 148, blue = 186 }
local COL_HEADER = { red = 78,  green = 96,  blue = 142 }
local COL_PANEL  = { red = 104, green = 116, blue = 154 }
local COL_GREEN  = { red = 64,  green = 146, blue = 96  }
local COL_BLUE   = { red = 78,  green = 118, blue = 172 }
local COL_AMBER  = { red = 184, green = 128, blue = 56  }

local function clipLabel(str, max_len)
  local s = Core.unwrapString(str, "")
  if ModLoader and ModLoader.sanitizeFont01V then
    s = ModLoader.sanitizeFont01V(s)
  end
  if #s <= max_len then return s end
  return s:sub(1, math.max(1, max_len - 3)) .. "..."
end

local function isHostConfirmable(host)
  if not host or host.closed then return false end
  if host.phase ~= "objects" then return false end
  if host.confirm_button and not host.confirm_button.enabled then
    return false
  end
  return true
end

--------------------------------------------------------------------------------
-- 1. UIBuildRoomBlueprintsCard (docked right of vanilla UIBuildRoom)
--------------------------------------------------------------------------------

if not rawget(_G, "UIBuildRoomBlueprintsCard") then
  class "UIBuildRoomBlueprintsCard" (UIResizable)
end

local UIBuildRoomBlueprintsCard = _G["UIBuildRoomBlueprintsCard"]

function UIBuildRoomBlueprintsCard:UIBuildRoomBlueprintsCard(ui, host_window, controller)
  self:UIResizable(ui, 198, 250, COL_BG)

  self.ui = ui
  self.world = ui.app.world
  self.hospital = ui.hospital
  self.host_window = host_window
  self.controller = controller
  self.quick_bps = {}
  self.last_bp_count = -1

  self.mod_transient = true
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.default_button_sound = "selectx.wav"

  self.font = ui.app.gfx:loadFontAndSpriteTable(
      "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })

  -- Header
  self:addBevelPanel(8, 8, 182, 22, COL_HEADER)
      :setLabel("Blueprints & Starters", self.font, "center").lowered = true

  -- Summary
  self.summary_panel = self:addBevelPanel(8, 34, 182, 34, COL_PANEL)
      :setLabel({ "Saved: 0 - Starters: 8", "Stamp full rooms in 1 click" }, self.font, "center")
  self.summary_panel.lowered = true

  -- Quick Stamp section
  self:addBevelPanel(8, 72, 182, 18, COL_HEADER)
      :setLabel("Quick Stamp", self.font, "center").lowered = true

  self.quick1_panel = self:addBevelPanel(8, 94, 182, 24, COL_GREEN)
      :setLabel("Pro GP Office (4x4)", self.font, "center")
      :setAutoClip(true)
  self.quick1_btn = self.quick1_panel:makeButton(0, 0, 182, 24, nil, self.onClickQuick1)

  self.quick2_panel = self:addBevelPanel(8, 122, 182, 24, COL_GREEN)
      :setLabel("Compact Pharmacy (4x4)", self.font, "center")
      :setAutoClip(true)
  self.quick2_btn = self.quick2_panel:makeButton(0, 0, 182, 24, nil, self.onClickQuick2)

  -- Action buttons
  self:addBevelPanel(8, 154, 182, 26, COL_BLUE)
      :setLabel("Open Library (F6)", self.font, "center")
      :makeButton(0, 0, 182, 26, nil, self.onClickOpenLibrary)
      :setTooltip("Open the full Room Blueprints & Relocator library (F6)")

  self:addBevelPanel(8, 184, 182, 26, COL_AMBER)
      :setLabel("Pro Starters (8)", self.font, "center")
      :makeButton(0, 0, 182, 26, nil, self.onClickOpenStarters)
      :setTooltip("Browse all 8 built-in authentic Pro Starter room layouts")

  self:addBevelPanel(8, 214, 182, 26, COL_BLUE)
      :setLabel("Import Share Code", self.font, "center")
      :makeButton(0, 0, 182, 26, nil, self.onClickImportCode)
      :setTooltip("Import a CTHBP1 blueprint share code from clipboard or text")

  self:refreshContent(true)
end

function UIBuildRoomBlueprintsCard:refreshContent(force)
  local bps = self.controller.getBlueprints()
  local starters = self.controller.getStarters(self.hospital, self.world)
  if not force and #bps == self.last_bp_count then
    return
  end
  self.last_bp_count = #bps

  self.summary_panel:setLabel({
    string.format("Saved: %d - Starters: %d", #bps, #starters),
    "Stamp full rooms in 1 click",
  }, self.font, "center")

  -- Pick top 2 quick-stamp blueprints (saved first, falling back to GP & Pharmacy starters)
  local picks = {}
  for _, bp in ipairs(bps) do
    if #picks < 2 then
      local ok = Core.checkAvailability(bp, self.hospital, self.world, false)
      if ok then picks[#picks + 1] = bp end
    end
  end
  for _, sbp in ipairs(starters) do
    if #picks < 2 then
      local ok = Core.checkAvailability(sbp, self.hospital, self.world, false)
      if ok then
        local dup = false
        for _, p in ipairs(picks) do
          if p.name == sbp.name then dup = true; break end
        end
        if not dup then picks[#picks + 1] = sbp end
      end
    end
  end
  self.quick_bps = picks

  local function bindQuick(pnl, btn, bp)
    if bp then
      local cost = Core.computeCost(bp, self.hospital, self.world)
      pnl:setLabel(clipLabel(bp.name or bp.room_name, 22), self.font, "center")
      pnl:setColour(COL_GREEN)
      btn:enable(true)
      btn:setTooltip(string.format("Quick-stamp %s ($%d) - press R to rotate",
          Core.unwrapString(bp.name, bp.room_id), cost))
    else
      pnl:setLabel("No Ready Blueprint", self.font, "center")
      pnl:setColour(COL_PANEL)
      btn:enable(false)
      btn:setTooltip("Research a room or save a blueprint first")
    end
  end
  bindQuick(self.quick1_panel, self.quick1_btn, picks[1])
  bindQuick(self.quick2_panel, self.quick2_btn, picks[2])
end

function UIBuildRoomBlueprintsCard:syncWithHost(host_win)
  self.host_window = host_win
  self:refreshContent(false)
end

function UIBuildRoomBlueprintsCard:closeHostSafely()
  local host = self.host_window
  if host and not host.closed then
    host:close()
  end
end

function UIBuildRoomBlueprintsCard:onClickQuick1()
  local bp = self.quick_bps[1]
  if not bp then return end
  local ui, ctrl = self.ui, self.controller
  self:closeHostSafely()
  ctrl.startStamp(ui, bp)
end

function UIBuildRoomBlueprintsCard:onClickQuick2()
  local bp = self.quick_bps[2]
  if not bp then return end
  local ui, ctrl = self.ui, self.controller
  self:closeHostSafely()
  ctrl.startStamp(ui, bp)
end

function UIBuildRoomBlueprintsCard:onClickOpenLibrary()
  local ui, ctrl = self.ui, self.controller
  self:closeHostSafely()
  ctrl.openLibrary(ui, "blueprints")
end

function UIBuildRoomBlueprintsCard:onClickOpenStarters()
  local ui, ctrl = self.ui, self.controller
  self:closeHostSafely()
  ctrl.openLibrary(ui, "starters")
end

function UIBuildRoomBlueprintsCard:onClickImportCode()
  local ui, ctrl = self.ui, self.controller
  self:closeHostSafely()
  ctrl.openShareImport(ui)
end

--------------------------------------------------------------------------------
-- 2. UIEditRoomActionsCard (docked right of vanilla UIEditRoom when editing a room)
--------------------------------------------------------------------------------

if not rawget(_G, "UIEditRoomActionsCard") then
  class "UIEditRoomActionsCard" (UIResizable)
end

local UIEditRoomActionsCard = _G["UIEditRoomActionsCard"]

function UIEditRoomActionsCard:UIEditRoomActionsCard(ui, host_window, controller)
  self:UIResizable(ui, 198, 198, COL_BG)

  self.ui = ui
  self.world = ui.app.world
  self.hospital = ui.hospital
  self.host_window = host_window
  self.controller = controller
  self.last_room = nil
  self.last_confirmable = nil

  self.mod_transient = true
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.default_button_sound = "selectx.wav"

  self.font = ui.app.gfx:loadFontAndSpriteTable(
      "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })

  -- Header
  self:addBevelPanel(8, 8, 182, 22, COL_HEADER)
      :setLabel("Room Blueprints", self.font, "center").lowered = true

  -- Room summary
  self.info_panel = self:addBevelPanel(8, 34, 182, 40, COL_PANEL)
      :setLabel({ "Editing Room", "" }, self.font, "center")
  self.info_panel.lowered = true

  -- Copy Blueprint button
  self.copy_panel = self:addBevelPanel(8, 80, 182, 28, COL_GREEN)
      :setLabel("Copy Blueprint", self.font, "center")
  self.copy_btn = self.copy_panel:makeButton(0, 0, 182, 28, nil, self.onClickCopy)
      :setTooltip("Save this room's layout directly to your Blueprints library")

  -- Move Room Intact button
  self.move_panel = self:addBevelPanel(8, 112, 182, 28, COL_AMBER)
      :setLabel("Move Room Intact", self.font, "center")
  self.move_btn = self.move_panel:makeButton(0, 0, 182, 28, nil, self.onClickMove)
      :setTooltip("Finish edit and relocate this room with all items intact")

  -- Open Library button
  self.lib_panel = self:addBevelPanel(8, 144, 182, 22, COL_BLUE)
      :setLabel("Open Library (F6)", self.font, "center")
  self.lib_btn = self.lib_panel:makeButton(0, 0, 182, 22, nil, self.onClickLibrary)
      :setTooltip("Confirm edit and open Room Blueprints Library")

  -- Status strip
  self.status_panel = self:addBevelPanel(8, 170, 182, 20, COL_HEADER)
      :setLabel("Ready to copy or move.", self.font, "center")
      :setAutoClip(true)
  self.status_panel.lowered = true

  self:syncWithHost(host_window, true)
end

function UIEditRoomActionsCard:setStatus(msg)
  self.status_panel:setLabel(clipLabel(msg, 26), self.font, "center")
end

function UIEditRoomActionsCard:syncWithHost(host_win, force)
  self.host_window = host_win
  local room = host_win and host_win.room or nil
  local can_confirm = isHostConfirmable(host_win)
  if not force and room == self.last_room and can_confirm == self.last_confirmable then
    return
  end
  self.last_room = room
  self.last_confirmable = can_confirm

  if room and room.room_info then
    local rname = Core.unwrapString(room.room_info.name, room.room_info.id)
    local bp = Core.captureRoom(room, self.world, false)
    local fee = bp and Core.computeMoveFee(bp, self.hospital, self.world) or 0
    local n_items = bp and #(bp.objects or {}) or 0
    local fee_str = (self.world and self.world.free_build_mode) and "FREE" or ("$" .. tostring(fee))
    self.info_panel:setLabel({
      clipLabel(string.format("%s (%dx%d)", rname, room.width, room.height), 24),
      string.format("Items: %d - Move: %s", n_items, fee_str),
    }, self.font, "center")
  else
    self.info_panel:setLabel({ "Editing Room", "Finish walls first" }, self.font, "center")
  end

  local valid_room = room ~= nil and Core.isRoomValidForBlueprint(room)
  self.copy_btn:enable(valid_room)
  self.move_btn:enable(valid_room and can_confirm)
  self.lib_btn:enable(can_confirm)
  if valid_room and not can_confirm then
    self.move_btn:setTooltip("Place required room objects before moving")
    self:setStatus("Place required items first.")
  else
    self.move_btn:setTooltip("Finish edit and relocate this room with all items intact")
  end
end

function UIEditRoomActionsCard:onClickCopy()
  local room = self.host_window and self.host_window.room
  if not room then return end
  local ok, msg = self.controller.copyRoomToLibrary(self.ui, room)
  if ok then
    self.ui:playSound("YesX.wav")
    self:setStatus("Copied to library!")
    if ModLoader and ModLoader.emit then
      ModLoader.emit("floating_text", {
        tile_x = room.x + math.floor(room.width / 2),
        tile_y = room.y + math.floor(room.height / 2),
        text = "BLUEPRINT COPIED!",
        color = "green",
      })
    end
    if ModLoader and ModLoader.refreshHudBar then
      ModLoader.refreshHudBar()
    end
  else
    self.ui:playSound("wrong2.wav")
    self:setStatus(msg or "Copy failed.")
  end
end

function UIEditRoomActionsCard:onClickMove()
  local host = self.host_window
  local room = host and host.room
  if not room or not isHostConfirmable(host) then
    self.ui:playSound("wrong2.wav")
    self:setStatus("Place required items first.")
    return
  end
  local ui, ctrl = self.ui, self.controller
  -- UIEditRoom:close() cleanly confirms & re-activates the room when confirm_button is enabled
  host:close()
  ctrl.startMoveRoom(ui, room)
end

function UIEditRoomActionsCard:onClickLibrary()
  local host = self.host_window
  if host and not isHostConfirmable(host) then
    self.ui:playSound("wrong2.wav")
    self:setStatus("Place required items first.")
    return
  end
  local ui, ctrl = self.ui, self.controller
  if host and not host.closed then
    host:close()
  end
  ctrl.openLibrary(ui, "blueprints")
end

--------------------------------------------------------------------------------
-- 3. UIFurnishCorridorPlusCard (docked right of vanilla UIFurnishCorridor)
--------------------------------------------------------------------------------

if not rawget(_G, "UIFurnishCorridorPlusCard") then
  class "UIFurnishCorridorPlusCard" (UIResizable)
end

local UIFurnishCorridorPlusCard = _G["UIFurnishCorridorPlusCard"]

function UIFurnishCorridorPlusCard:UIFurnishCorridorPlusCard(ui, host_window, controller)
  self:UIResizable(ui, 198, 186, COL_BG)

  self.ui = ui
  self.world = ui.app.world
  self.hospital = ui.hospital
  self.host_window = host_window
  self.controller = controller
  self.sync_ticks = 0

  self.mod_transient = true
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.default_button_sound = "selectx.wav"

  self.font = ui.app.gfx:loadFontAndSpriteTable(
      "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })

  -- Header
  self:addBevelPanel(8, 8, 182, 22, COL_HEADER)
      :setLabel("Corridor Helpers", self.font, "center").lowered = true

  -- Warmth & Heat readout
  self.warmth_panel = self:addBevelPanel(8, 34, 182, 42, COL_PANEL)
      :setLabel({ "Heat: 50% - Warmth: --", "Ideal band: 0.24-0.34" }, self.font, "center")
  self.warmth_panel.lowered = true

  -- Auto-Furnish Plot button
  self:addBevelPanel(8, 82, 182, 28, COL_GREEN)
      :setLabel("Auto-Furnish Plot", self.font, "center")
      :makeButton(0, 0, 182, 28, nil, self.onClickAutoFurnish)
      :setTooltip("Preview & auto-place radiators, benches, bins, plants & drinks (Ctrl+Shift+F)")

  -- Auto-Thermostat toggle
  self.thermo_panel = self:addBevelPanel(8, 114, 182, 28, COL_BLUE)
      :setLabel("Thermostat: OFF", self.font, "center")
  self.thermo_btn = self.thermo_panel:makeButton(0, 0, 182, 28, nil, self.onClickToggleThermostat)
      :setTooltip("Smoothly adjust radiator heat to keep patient warmth in 0.24-0.34")

  -- Pick Plot on Map button
  self:addBevelPanel(8, 146, 182, 28, COL_AMBER)
      :setLabel("Pick Plot on Map", self.font, "center")
      :makeButton(0, 0, 182, 28, nil, self.onClickPickPlot)
      :setTooltip("Click any owned plot on the map to auto-furnish its corridors")

  self:refreshContent()
end

function UIFurnishCorridorPlusCard:refreshContent()
  local on = self.controller.isAutoThermostatEnabled()
  local avg, count, heat = Furnisher.getWarmthSnapshot(self.hospital)
  local heat_pct = heat and math.floor(heat * 100 + 0.5) or 50
  local broken = self.hospital and self.hospital.heating and self.hospital.heating.heating_broke
  local line1
  if broken then
    line1 = string.format("Heat: %d%% (Broken)", heat_pct)
  elseif avg and count > 0 then
    line1 = string.format("Heat: %d%% - Warmth: %.2f", heat_pct, avg)
  else
    line1 = string.format("Heat: %d%% - Waiting", heat_pct)
  end
  self.warmth_panel:setLabel({ line1, "Ideal band: 0.24-0.34" }, self.font, "center")
  self.thermo_panel:setLabel(on and "Thermostat: ON" or "Thermostat: OFF", self.font, "center")
  self.thermo_panel:setColour(on and COL_GREEN or COL_BLUE)
end

function UIFurnishCorridorPlusCard:syncWithHost(host_win)
  self.host_window = host_win
  self.sync_ticks = self.sync_ticks + 1
  if (self.sync_ticks % 20) == 0 then
    self:refreshContent()
  end
end

function UIFurnishCorridorPlusCard:closeHostSafely()
  local host = self.host_window
  if host and not host.closed then
    host:close()
  end
end

function UIFurnishCorridorPlusCard:onClickAutoFurnish()
  local ui, ctrl = self.ui, self.controller
  self:closeHostSafely()
  ctrl.openCorridorFurnisher(ui)
end

function UIFurnishCorridorPlusCard:onClickToggleThermostat()
  self.controller.toggleAutoThermostat()
  self.ui:playSound("selectx.wav")
  self:refreshContent()
end

function UIFurnishCorridorPlusCard:onClickPickPlot()
  local ui, ctrl = self.ui, self.controller
  self:closeHostSafely()
  ctrl.startPickPlot(ui)
end

return {
  UIBuildRoomBlueprintsCard = UIBuildRoomBlueprintsCard,
  UIEditRoomActionsCard = UIEditRoomActionsCard,
  UIFurnishCorridorPlusCard = UIFurnishCorridorPlusCard,
}
