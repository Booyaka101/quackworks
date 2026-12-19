-- Room Blueprints & Relocator: Corridor Auto-Furnisher & Auto-Thermostat Dialog
-- Native UIResizable modal (460x286 logical px, crisp at 4K ui_scale = 3).
-- Zero closures; mod_transient = true; 100% Font01V-safe ASCII.

local Furnisher = ModLoader.requireModFile("room_blueprints", "corridor_furnisher.lua")

local T = (ModLoader and ModLoader.THEME) or {
  bg          = { red = 154, green = 146, blue = 198 },
  header      = { red = 174, green = 166, blue = 218 },
  panel       = { red = 134, green = 126, blue = 178 },
  btn_primary = { red = 98,  green = 158, blue = 118 },
  ok          = { red = 94,  green = 164, blue = 112 },
  warn        = { red = 204, green = 152, blue = 68  },
  danger      = { red = 198, green = 84,  blue = 90  },
  accent      = { red = 104, green = 148, blue = 192 },
  close_btn   = { red = 186, green = 96,  blue = 102 },
}

local COL_BG     = T.bg
local COL_HEADER = T.header
local COL_PANEL  = T.panel
local COL_GREEN  = T.btn_primary
local COL_OK     = T.ok
local COL_BLUE   = T.accent
local COL_AMBER  = T.warn
local COL_CLOSE  = T.close_btn

if not rawget(_G, "UICorridorFurnisher") then
  class "UICorridorFurnisher" (UIResizable)
end

local UICorridorFurnisher = _G["UICorridorFurnisher"]

function UICorridorFurnisher:UICorridorFurnisher(ui, controller, initial_parcel_id)
  self:UIResizable(ui, 460, 290, COL_BG)

  self.ui = ui
  self.world = ui.app.world
  self.hospital = ui.hospital
  self.controller = controller
  self.plots = Furnisher.listOwnedPlots(self.world, self.hospital)
  self.plot_index = 1
  self.current_plan = nil

  if initial_parcel_id then
    for i, p in ipairs(self.plots) do
      if p.parcel_id == initial_parcel_id then
        self.plot_index = i
        break
      end
    end
  end

  self.mod_transient = true
  self.modal_class = "main"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self:setDefaultPosition(0.5, 0.5)

  self.font = ui.app.gfx:loadFontAndSpriteTable(
      "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })

  -- Header (y = 8, h = 24)
  self:addBevelPanel(10, 8, 404, 24, COL_HEADER)
      :setLabel("Corridor Auto-Furnisher & Thermostat", self.font, "center").lowered = true

  self:addBevelPanel(418, 8, 32, 24, COL_CLOSE)
      :setLabel("X", self.font, "center")
      :makeButton(0, 0, 32, 24, nil, self.close)
      :setTooltip("Close Corridor Auto-Furnisher (Esc)")

  -- Plot selector row (y = 38, h = 24)
  self.prev_plot_btn = self:addBevelPanel(10, 38, 48, 24, COL_BLUE)
      :setLabel("Prev", self.font, "center")
      :makeButton(0, 0, 48, 24, nil, self.onClickPrevPlot)
      :setTooltip("Select previous owned plot")

  self.plot_label_panel = self:addBevelPanel(62, 38, 224, 24, COL_PANEL)
      :setLabel("Plot 1", self.font, "center")
      :setAutoClip(true)
  self.plot_label_panel.lowered = true

  self.next_plot_btn = self:addBevelPanel(290, 38, 48, 24, COL_BLUE)
      :setLabel("Next", self.font, "center")
      :makeButton(0, 0, 48, 24, nil, self.onClickNextPlot)
      :setTooltip("Select next owned plot")

  self.pick_plot_btn = self:addBevelPanel(342, 38, 108, 24, COL_AMBER)
      :setLabel("Pick on Map", self.font, "center")
      :makeButton(0, 0, 108, 24, nil, self.onClickPickPlot)
      :setTooltip("Click any owned plot on the map to preview corridor furnishing")

  -- Preview details panel (y = 68, h = 114)
  self.plan_panel = self:addBevelPanel(10, 68, 440, 114, COL_PANEL)
      :setLabel({ "" }, self.font, "left")
  self.plan_panel.lowered = true

  -- Auto-Thermostat bar (y = 188, h = 28)
  self.thermo_info_panel = self:addBevelPanel(10, 188, 290, 28, COL_PANEL)
      :setLabel("Auto-Thermostat: OFF", self.font, "left")
      :setAutoClip(true)
  self.thermo_info_panel.lowered = true

  self.thermo_btn_panel = self:addBevelPanel(304, 188, 146, 28, COL_BLUE)
      :setLabel("Thermostat: OFF", self.font, "center")
  self.thermo_btn = self.thermo_btn_panel:makeButton(0, 0, 146, 28, nil, self.onClickToggleThermostat)
      :setTooltip("Smoothly adjust radiator heat to keep patient warmth in 0.24-0.34")

  -- Action Row (y = 222, h = 28)
  self.furnish_panel = self:addBevelPanel(10, 222, 180, 28, COL_GREEN)
      :setLabel("Furnish Plot", self.font, "center")
  self.furnish_btn = self.furnish_panel:makeButton(0, 0, 180, 28, nil, self.onClickFurnish)
      :setTooltip("Place all affordable planned corridor items on this plot")

  self.jump_panel = self:addBevelPanel(194, 222, 126, 28, COL_BLUE)
      :setLabel("Jump to Plot", self.font, "center")
  self.jump_btn = self.jump_panel:makeButton(0, 0, 126, 28, nil, self.onClickJumpPlot)
      :setTooltip("Center camera on the selected plot")

  self.back_panel = self:addBevelPanel(324, 222, 126, 28, COL_AMBER)
      :setLabel("Library (Ctrl+F6)", self.font, "center")
      :setAutoClip(true)
  self.back_btn = self.back_panel:makeButton(0, 0, 126, 28, nil, self.onClickLibrary)
      :setTooltip("Return to Room Blueprints Library (Ctrl+F6)")

  -- Status bar (y = 256, h = 24)
  self.status_panel = self:addBevelPanel(10, 256, 440, 24, COL_HEADER)
      :setLabel("Review proposed layout and click Furnish Plot.", self.font, "center")
      :setAutoClip(true)
  self.status_panel.lowered = true

  self:refreshPlan()
end

function UICorridorFurnisher:setStatus(msg)
  self.status_panel:setLabel(tostring(msg or ""), self.font, "center")
end

function UICorridorFurnisher:refreshThermostatBar()
  local on = self.controller.isAutoThermostatEnabled()
  local avg, count, heat = Furnisher.getWarmthSnapshot(self.hospital)
  local heat_pct = heat and math.floor(heat * 100 + 0.5) or 50
  local warmth_str = (avg and count > 0) and string.format("%.2f", avg) or "none"
  local broken = self.hospital and self.hospital.heating and self.hospital.heating.heating_broke
  local info
  if broken then
    info = string.format(" Heat: %d%% (Broken) - Warmth: %s", heat_pct, warmth_str)
  elseif not avg or count == 0 then
    info = string.format(" Heat: %d%% - Warmth: waiting (0.24-0.34)", heat_pct)
  else
    info = string.format(" Heat: %d%% - Warmth: %s (0.24-0.34)", heat_pct, warmth_str)
  end
  self.thermo_info_panel:setLabel(info, self.font, "left")
  self.thermo_btn_panel:setLabel(on and "Thermostat: ON" or "Thermostat: OFF", self.font, "center")
  self.thermo_btn_panel:setColour(on and COL_OK or COL_BLUE)
end

function UICorridorFurnisher:refreshPlan()
  self.plots = Furnisher.listOwnedPlots(self.world, self.hospital)
  local n_plots = #self.plots
  if n_plots == 0 then
    self.plot_index = 0
    self.current_plan = nil
    self.plot_label_panel:setLabel("No Owned Plots", self.font, "center")
    self.prev_plot_btn:enable(false)
    self.next_plot_btn:enable(false)
    self.jump_btn:enable(false)
    self.furnish_btn:enable(false)
    self.plan_panel:setLabel({ "No owned hospital plots found." }, self.font, "left")
    self:refreshThermostatBar()
    return
  end

  if self.plot_index < 1 then self.plot_index = 1 end
  if self.plot_index > n_plots then self.plot_index = n_plots end

  local plot = self.plots[self.plot_index]
  self.prev_plot_btn:enable(n_plots > 1)
  self.next_plot_btn:enable(n_plots > 1)
  self.jump_btn:enable(true)

  self.plot_label_panel:setLabel(
      string.format("Plot %d (%d corridor tiles)", plot.parcel_id, plot.corridor_tiles),
      self.font, "center")

  local plan, err = Furnisher.planPlot(self.world, self.hospital, plot.parcel_id)
  self.current_plan = plan

  if not plan then
    self.plan_panel:setLabel({ "Unable to analyze plot: " .. tostring(err) }, self.font, "left")
    self.furnish_btn:enable(false)
    self:refreshThermostatBar()
    return
  end

  local c = plan.counts
  local e = plan.existing_counts
  local total_n = #plan.items
  local cost_line
  if self.world.free_build_mode then
    cost_line = string.format("Planned: %d items - Cost: FREE (Free Build)", total_n)
  elseif plan.affordable_count < total_n then
    cost_line = string.format("Planned: %d items ($%d) - Affordable now: %d ($%d)",
        total_n, plan.total_cost, plan.affordable_count, plan.affordable_cost)
  else
    cost_line = string.format("Planned: %d items - Total Cost: $%d (Cash: $%d)",
        total_n, plan.total_cost, self.hospital.balance or 0)
  end

  local lines = {
    string.format("  Radiators: +%d (have %d) - Coldest walls first", c.radiator, e.radiator),
    string.format("  Benches: +%d (have %d) - Near room queues", c.bench, e.bench),
    string.format("  Bins: +%d (have %d) - Plants: +%d (have %d)", c.bin, e.bin, c.plant, e.plant),
    string.format("  Drinks: +%d (have %d) - Waiting corridors", c.drinks_machine, e.drinks_machine),
    "  Doors, entrances, reception, and halls stay clear.",
    "  " .. cost_line,
  }
  if total_n == 0 then
    lines[6] = "  This plot is already well furnished!"
  end
  self.plan_panel:setLabel(lines, self.font, "left")

  local can_furnish = (plan.affordable_count > 0)
  self.furnish_btn:enable(can_furnish)
  if can_furnish then
    local lbl = self.world.free_build_mode
        and string.format("Furnish (%d - FREE)", plan.affordable_count)
        or string.format("Furnish (%d - $%d)", plan.affordable_count, plan.affordable_cost)
    self.furnish_panel:setLabel(lbl, self.font, "center")
  else
    self.furnish_panel:setLabel("Nothing to Place", self.font, "center")
  end

  self:refreshThermostatBar()
end

function UICorridorFurnisher:onClickPrevPlot()
  if #self.plots <= 1 then return end
  self.plot_index = self.plot_index - 1
  if self.plot_index < 1 then self.plot_index = #self.plots end
  self:refreshPlan()
end

function UICorridorFurnisher:onClickNextPlot()
  if #self.plots <= 1 then return end
  self.plot_index = self.plot_index + 1
  if self.plot_index > #self.plots then self.plot_index = 1 end
  self:refreshPlan()
end

function UICorridorFurnisher:onClickPickPlot()
  local ui = self.ui
  local ctrl = self.controller
  self:close()
  ctrl.startPickPlot(ui)
end

function UICorridorFurnisher:onClickJumpPlot()
  local plot = self.plots[self.plot_index]
  if not plot then return end
  local sx, sy = self.ui.app.map:WorldToScreen(plot.center_x, plot.center_y)
  self.ui:scrollMapTo(sx, sy)
  self:setStatus(string.format("Centered camera on Plot %d.", plot.parcel_id))
end

function UICorridorFurnisher:onClickToggleThermostat()
  local on = self.controller.toggleAutoThermostat()
  self.ui:playSound("selectx.wav")
  self:refreshThermostatBar()
  self:setStatus(on and "Auto-Thermostat enabled (target warmth 0.24-0.34)."
      or "Auto-Thermostat disabled.")
end

function UICorridorFurnisher:onClickFurnish()
  if not self.current_plan or self.current_plan.affordable_count <= 0 then
    self.ui:playSound("wrong2.wav")
    self:setStatus("No affordable items to place.")
    return
  end
  local placed, spent, err = Furnisher.applyPlan(self.world, self.hospital, self.current_plan)
  if placed > 0 then
    self.ui:playSound("cashreg.wav")
    local pid = self.current_plan and self.current_plan.parcel_id or 0
    self:refreshPlan()
    if self.world.free_build_mode or spent == 0 then
      self:setStatus(string.format("Furnished Plot %d: placed %d items!", pid, placed))
    else
      self:setStatus(string.format("Furnished Plot %d: placed %d items for $%d!", pid, placed, spent))
    end
  else
    self.ui:playSound("wrong2.wav")
    self:setStatus(err or "Could not place items on this plot.")
  end
end

function UICorridorFurnisher:onClickLibrary()
  local ui = self.ui
  local ctrl = self.controller
  self:close()
  ctrl.openLibrary(ui, "blueprints")
end

return UICorridorFurnisher
