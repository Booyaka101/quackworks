-- 911 Trauma Command ("DEFCON ER") - Tactical Command UI
-- Native CorsixTH UIResizable dialog (<= 520x390), crisp at 4K ui_scale=3 and 640x480@1x.
-- 100% strict.lua & persistance.lua compliant (mod_transient, zero closures, Font01V-safe ASCII).

local Engine = ModLoader.requireModFile("mode_trauma_911", "engine.lua")

-- Palette harmonized with ModLoader.THEME (ER Crimson accent on native CorsixTH panels)
local T = (ModLoader and ModLoader.THEME) or {
  bg          = { red = 154, green = 146, blue = 198 },
  header      = { red = 174, green = 166, blue = 218 },
  panel       = { red = 134, green = 126, blue = 178 },
  inset       = { red = 118, green = 110, blue = 162 },
  btn         = { red = 154, green = 146, blue = 198 },
  ok          = { red = 94,  green = 164, blue = 112 },
  warn        = { red = 204, green = 152, blue = 68  },
  danger      = { red = 198, green = 84,  blue = 90  },
  neutral     = { red = 127, green = 123, blue = 149 },
  accent      = { red = 104, green = 148, blue = 192 },
}

local col_bg          = T.bg
local col_header      = T.danger
local col_tile        = T.panel
local col_inset       = T.inset
local col_incident    = T.danger
local col_proto_ready = T.ok
local col_proto_cd    = T.neutral
local col_proto_act   = T.accent
local col_trigger     = T.warn
local col_btn         = T.btn

local function setPanelColor(panel, col)
  panel:setColour(col)
  if TheApp and TheApp.video then
    panel.lowered_colour = TheApp.video:mapRGB(col.red, col.green, col.blue)
  end
end

class "UITraumaPanel" (UIResizable)

---@type UITraumaPanel
local UITraumaPanel = _G["UITraumaPanel"]

function UITraumaPanel:UITraumaPanel(ui)
  self:UIResizable(ui, 508, 380, col_bg)

  self.ui = ui
  self.mod_transient = true
  self.modal_class = "trauma_911_panel"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.trauma_font = font

  -- Header
  local header = self:addBevelPanel(12, 10, 484, 24, col_header)
  header:setLabel("911 TRAUMA COMMAND - DEFCON ER", font, "center"):setAutoClip(true)
  header.lowered = true

  -- Row 1: 3 Live KPI Cards
  self.tile_defcon = self:addBevelPanel(12, 40, 156, 46, col_tile)
  self.tile_defcon:setLabel({"", ""}, font, "center")
  self.tile_defcon.lowered = true

  self.tile_triage = self:addBevelPanel(176, 40, 156, 46, col_tile)
  self.tile_triage:setLabel({"", ""}, font, "center")
  self.tile_triage.lowered = true

  self.tile_score = self:addBevelPanel(340, 40, 156, 46, col_tile)
  self.tile_score:setLabel({"", ""}, font, "center")
  self.tile_score.lowered = true

  -- Row 2: Active Incident / Telemetry Banner
  local inc_box = self:addBevelPanel(12, 94, 484, 86, col_tile)
  inc_box.lowered = true

  self.inc_banner = self:addBevelPanel(18, 99, 472, 22, col_incident)
  self.inc_banner:setLabel("", font, "center"):setAutoClip(true)

  self.inc_desc = self:addBevelPanel(18, 124, 472, 22, col_inset)
  self.inc_desc:setLabel("", font, "center"):setAutoClip(true)
  self.inc_desc.lowered = true

  self.inc_telemetry = self:addBevelPanel(18, 149, 472, 24, col_inset)
  self.inc_telemetry:setLabel("", font, "center"):setAutoClip(true)
  self.inc_telemetry.lowered = true

  -- Row 3: 3 Active DEFCON Triage Protocols
  local proto_box = self:addBevelPanel(12, 188, 484, 138, col_tile)
  proto_box.lowered = true

  local proto_hdr = self:addBevelPanel(18, 193, 472, 19, col_header)
  proto_hdr:setLabel("DEFCON TRIAGE PROTOCOLS (CLICK TO DEPLOY)", font, "center"):setAutoClip(true)
  proto_hdr.lowered = true

  -- Protocol 1: Divert Ambulances ($600)
  self.p1_info = self:addBevelPanel(18, 217, 336, 31, col_inset)
  self.p1_info:setLabel("Divert Ambulances ($600) - Delay convoy +10d", font, "left"):setAutoClip(true)
  self.p1_info.lowered = true
  self.p1_btn_panel = self:addBevelPanel(358, 217, 132, 31, col_proto_ready)
  self.p1_btn_panel:setLabel("Deploy ($600)", font, "center"):setAutoClip(true)
  self.p1_btn = self.p1_btn_panel:makeButton(0, 0, 132, 31, nil, self.onDivertAmbulances)
  self.p1_btn:setTooltip("Spend $600 to delay the next incoming 911 disaster convoy by +10 days (15d cooldown).")

  -- Protocol 2: Adrenaline Surge ($800)
  self.p2_info = self:addBevelPanel(18, 252, 336, 31, col_inset)
  self.p2_info:setLabel("Adrenaline Surge ($800) - +25% HP all waiting", font, "left"):setAutoClip(true)
  self.p2_info.lowered = true
  self.p2_btn_panel = self:addBevelPanel(358, 252, 132, 31, col_proto_ready)
  self.p2_btn_panel:setLabel("Deploy ($800)", font, "center"):setAutoClip(true)
  self.p2_btn = self.p2_btn_panel:makeButton(0, 0, 132, 31, nil, self.onAdrenalineSurge)
  self.p2_btn:setTooltip("Spend $800 to restore +25% HP to all waiting and active patients right now (30d cooldown).")

  -- Protocol 3: Code Blue Airlift ($1,200)
  self.p3_info = self:addBevelPanel(18, 287, 336, 31, col_inset)
  self.p3_info:setLabel("Code Blue Airlift ($1,200) - +40% speed 12d", font, "left"):setAutoClip(true)
  self.p3_info.lowered = true
  self.p3_btn_panel = self:addBevelPanel(358, 287, 132, 31, col_proto_ready)
  self.p3_btn_panel:setLabel("Deploy ($1,200)", font, "center"):setAutoClip(true)
  self.p3_btn = self.p3_btn_panel:makeButton(0, 0, 132, 31, nil, self.onCodeBlueAirlift)
  self.p3_btn:setTooltip("Spend $1,200 for +40% hospital-wide staff movement speed for 12 days (35d cooldown).")

  -- Row 4: Action Bar
  self.btn_wave_panel = self:addBevelPanel(12, 336, 238, 32, col_trigger)
  self.btn_wave_panel:setLabel("Trigger Wave Now", font, "center"):setAutoClip(true)
  self.btn_wave = self.btn_wave_panel:makeButton(0, 0, 238, 32, nil, self.onTriggerWaveNow)
  self.btn_wave:setTooltip("Dispatch an immediate 911 Disaster Wave convoy of critical trauma victims!")

  local btn_close_panel = self:addBevelPanel(258, 336, 238, 32, col_btn)
  btn_close_panel:setLabel("Close (Ctrl+Shift+1 or Esc)", font, "center"):setAutoClip(true)
  btn_close_panel:makeButton(0, 0, 238, 32, nil, self.close)
    :setTooltip("Close the 911 Trauma Command panel.")

  self:setPosition(0.5, 0.5)
  self:refresh()
end

function UITraumaPanel:refresh()
  if self.closed then return end
  local st = Engine.getState()
  if not st or not Engine.isActive() then
    self:close()
    return
  end

  local defcon_lbl = Engine.getDefconLabel(st.wave)
  local wave_line = (st.wave > 0) and string.format("%s (W%d)", defcon_lbl, st.wave) or defcon_lbl
  self.tile_defcon:setLabel({
    wave_line,
    string.format("Next Convoy: %dd", st.days_until_wave or 0),
  })

  local active_victims = Engine.getActiveVictimCount()
  self.tile_triage:setLabel({
    string.format("Saved: %d - Lost: %d", st.lives_saved or 0, st.code_blue_deaths or 0),
    string.format("Active Trauma: %d", active_victims),
  })

  self.tile_score:setLabel({
    string.format("Score: %s", ModLoader.formatMoney(st.trauma_score or 0):gsub("%$", "")),
    string.format("Best: %s (W%d)", ModLoader.formatMoney(Engine.getBestScore()):gsub("%$", ""), Engine.getBestWave()),
  })

  local sc = Engine.getScenario(st.scenario_id)
  if sc and st.wave > 0 then
    setPanelColor(self.inc_banner, col_incident)
    self.inc_banner:setLabel(ModLoader.sanitizeFont01V(
      string.format("WAVE %d INCIDENT: %s", st.wave, sc.name:upper())
    ))
    self.inc_desc:setLabel(ModLoader.sanitizeFont01V(sc.desc))
  else
    setPanelColor(self.inc_banner, col_tile)
    self.inc_banner:setLabel("DISPATCH STANDBY - CONVOY INBOUND")
    self.inc_desc:setLabel("Trauma victims spawn at 30-55% HP. Cure fast for 2.5x Golden Hour payouts!")
  end

  local airlift_txt = (st.airlift_days_left and st.airlift_days_left > 0)
    and string.format("Airlift: +%d%% SPD (%dd)", 40, st.airlift_days_left)
    or "Death Penalty: -$250"
  self.inc_telemetry:setLabel(string.format(
    "Golden Hour Cash: +%s - %s",
    ModLoader.formatMoney(st.golden_hour_cash or 0),
    airlift_txt
  ))

  -- Protocol buttons state
  if (st.divert_cd or 0) > 0 then
    setPanelColor(self.p1_btn_panel, col_proto_cd)
    self.p1_btn_panel:setLabel(string.format("CD: %dd", st.divert_cd))
    self.p1_btn:enable(false)
  else
    setPanelColor(self.p1_btn_panel, col_proto_ready)
    self.p1_btn_panel:setLabel("Deploy ($600)")
    self.p1_btn:enable(true)
  end

  if (st.adrenaline_cd or 0) > 0 then
    setPanelColor(self.p2_btn_panel, col_proto_cd)
    self.p2_btn_panel:setLabel(string.format("CD: %dd", st.adrenaline_cd))
    self.p2_btn:enable(false)
  else
    setPanelColor(self.p2_btn_panel, col_proto_ready)
    self.p2_btn_panel:setLabel("Deploy ($800)")
    self.p2_btn:enable(true)
  end

  if (st.airlift_days_left or 0) > 0 then
    setPanelColor(self.p3_btn_panel, col_proto_act)
    self.p3_btn_panel:setLabel(string.format("ACTIVE (%dd)", st.airlift_days_left))
    self.p3_btn:enable(false)
  elseif (st.airlift_cd or 0) > 0 then
    setPanelColor(self.p3_btn_panel, col_proto_cd)
    self.p3_btn_panel:setLabel(string.format("CD: %dd", st.airlift_cd))
    self.p3_btn:enable(false)
  else
    setPanelColor(self.p3_btn_panel, col_proto_ready)
    self.p3_btn_panel:setLabel("Deploy ($1,200)")
    self.p3_btn:enable(true)
  end
end

function UITraumaPanel:onDivertAmbulances()
  Engine.activateDivertAmbulances(self.ui)
  if not self.closed then self:refresh() end
end

function UITraumaPanel:onAdrenalineSurge()
  Engine.activateAdrenalineSurge(self.ui)
  if not self.closed then self:refresh() end
end

function UITraumaPanel:onCodeBlueAirlift()
  Engine.activateCodeBlueAirlift(self.ui)
  if not self.closed then self:refresh() end
end

function UITraumaPanel:onTriggerWaveNow()
  local world = rawget(_G, "TheApp") and TheApp.world
  Engine.triggerDisasterWave(world, self.ui)
  if not self.closed then self:refresh() end
end

function UITraumaPanel:afterLoad(old, new)
  self:close()
  UIResizable.afterLoad(self, old, new)
end

return {
  UITraumaPanel = UITraumaPanel,
}
