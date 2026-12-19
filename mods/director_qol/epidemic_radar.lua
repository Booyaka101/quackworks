-- Live Epidemic Containment Radar (UIEpidemicRadar).
-- Verified against CorsixTH v0.70.3 Lua/epidemic.lua.
-- Uses ModLoader.THEME, positions dynamically below ModLoader.getRightHudSafeTopY(ui)
-- so it NEVER overlaps UIRushHud, 100% closure-free callbacks, Font01V-safe ASCII (zero #).

local state = ModLoader.requireModFile("director_qol", "state.lua")
local unwrapStr = state.unwrapStr

local VISIBLE_ROWS = 5
local ROW_H = 22
local ROW_STEP = 24

-- Weak-keyed tracker so dismissing radar for one epidemic does not respawn it for that same outbreak
local dismissed_epidemics = setmetatable({}, { __mode = "k" })

class "UIEpidemicRadar" (UIResizable)

---@type UIEpidemicRadar
local UIEpidemicRadar = _G["UIEpidemicRadar"]

function UIEpidemicRadar:UIEpidemicRadar(ui)
  local T = state.getTheme()
  self:UIResizable(ui, 232, 260, T.bg)
  self.ui = ui
  self.hospital = ui and ui.hospital or nil
  self.default_button_sound = "selectx.wav"
  self.modal_class = "epidemic_radar"
  self.esc_closes = false
  self.resizable = false
  self.mod_transient = true
  self.items = {}
  self.refresh_tick = 0

  self:updateSafePosition()

  -- Header (y = 6, h = 20) + X dismiss button
  self.header_panel = self:addBevelPanel(6, 6, 196, 20, T.danger)
    :setLabel("Epidemic Radar"):setAutoClip(true)
  self.header_panel.lowered = true
  self:addBevelPanel(206, 6, 20, 20, T.close_btn):setLabel("X")
    :makeButton(0, 0, 20, 20, nil, self.onDismissClick)
    :setTooltip("Hide Epidemic Radar for this outbreak")

  -- Summary strip: Infected vs Safe (y = 30, h = 20)
  self.summary_panel = self:addBevelPanel(6, 30, 220, 20, T.danger):setAutoClip(true)
  self.summary_panel.lowered = true

  -- Countdown / Status strip (y = 54, h = 20)
  self.timer_panel = self:addBevelPanel(6, 54, 220, 20, T.panel):setAutoClip(true)
  self.timer_panel.lowered = true

  -- Activate Syringe button (y = 78, h = 24)
  self.syringe_panel = self:addBevelPanel(6, 78, 220, 24, T.accent):setAutoClip(true)
  self.syringe_btn = self.syringe_panel:makeButton(0, 0, 220, 24, nil, self.onSyringeClick)

  -- Infected patient jump list (5 rows: y = 108 .. 226)
  self.list_rows = {}
  for i = 1, VISIBLE_ROWS do
    local ry = 108 + (i - 1) * ROW_STEP
    local base_col = (i % 2 == 1) and T.row or T.row_alt
    local mp = self:addBevelPanel(6, ry, 146, ROW_H, base_col):setAutoClip(true)
    local mb = mp:makeButton(0, 0, 146, ROW_H, nil, self.onJumpRowClick)
    mb.row_index = i

    local bp = self:addBevelPanel(156, ry, 48, ROW_H, T.accent):setAutoClip(true)
    local bb = bp:makeButton(0, 0, 48, ROW_H, nil, self.onJumpRowClick)
    bb.row_index = i

    self.list_rows[i] = {
      main_panel = mp, main_btn = mb,
      act_panel = bp, act_btn = bb,
      base_col = base_col,
    }
  end

  self.scrollbar_base = self:addColourPanel(208, 108, 18, ROW_STEP * VISIBLE_ROWS - 2,
    T.inset.red, T.inset.green, T.inset.blue)
  self.scrollbar = self.scrollbar_base:makeScrollbar(T.bg, UIEpidemicRadar.onStaticScroll, 1, 1, VISIBLE_ROWS, 1)

  -- Footer hint (y = 232, h = 20)
  self.footer_panel = self:addBevelPanel(6, 232, 220, 20, T.panel)
    :setLabel("Click any row to jump camera."):setAutoClip(true)
  self.footer_panel.lowered = true

  self:refreshData()
end

function UIEpidemicRadar:updateSafePosition()
  local sw = (TheApp and TheApp.config and TheApp.config.width and TheApp.config.ui_scale)
      and math.floor(TheApp.config.width / TheApp.config.ui_scale) or 640
  local sh = (TheApp and TheApp.config and TheApp.config.height and TheApp.config.ui_scale)
      and math.floor(TheApp.config.height / TheApp.config.ui_scale) or 480
  local safe_y = 26
  if ModLoader and ModLoader.getRightHudSafeTopY then
    safe_y = ModLoader.getRightHudSafeTopY(self.ui) or 26
  end
  local px = math.max(10, sw - self.width - 14)
  local py = math.min(safe_y, math.max(26, sh - self.height - 56))
  if self.x ~= px or self.y ~= py then
    self:setPosition(px, py)
  end
end

function UIEpidemicRadar.onStaticScroll(sb)
  if sb and sb.parent and sb.parent.renderRows then
    sb.parent:renderRows()
  end
end

function UIEpidemicRadar:onDismissClick()
  local ep = self.hospital and self.hospital.epidemic
  if ep then
    dismissed_epidemics[ep] = true
  end
  self:close()
end

function UIEpidemicRadar:refreshData()
  local hosp = self.hospital
  local ep = hosp and hosp.epidemic
  if not ep or not ep.revealed then
    self:close()
    return
  end

  -- Keep cleanly below UIRushHud if it appears, moves, or hides
  self:updateSafePosition()

  local T = state.getTheme()
  local still_infected = {}
  local safe_count = 0
  if ep.infected_patients then
    for _, pat in ipairs(ep.infected_patients) do
      if pat and not pat.dead then
        if pat.infected and not pat.vaccinated and not pat.cured then
          still_infected[#still_infected + 1] = pat
        else
          safe_count = safe_count + 1
        end
      end
    end
  end

  local dname = unwrapStr(ep.disease and ep.disease.name, "Epidemic")
  self.header_panel:setLabel("Radar: " .. dname)
  self.summary_panel:setLabel(string.format("%d Infected, %d Safe", #still_infected, safe_count))
  self.summary_panel:setColour(#still_infected > 0 and T.danger or T.ok)

  if ep.inspector then
    self.timer_panel:setLabel("Inspector Arriving!")
    self.timer_panel:setColour(T.warn)
  elseif ep.coverup_selected then
    local rem = (ep.timer and ep.timer.open_timer) or ep.countdown_intervals or 0
    self.timer_panel:setLabel(string.format("Cover-Up Timer: %d", math.max(0, math.floor(rem))))
    self.timer_panel:setColour(T.panel)
  else
    self.timer_panel:setLabel("Open Fax to Decide")
    self.timer_panel:setColour(T.warn)
  end

  if ep.coverup_selected and not ep.inspector then
    self.syringe_btn:enable(true)
    if ep.vaccination_mode_active then
      self.syringe_panel:setLabel("Syringe: ACTIVE (On)")
      self.syringe_panel:setColour(T.ok)
    else
      self.syringe_panel:setLabel("Activate Syringe Mode")
      self.syringe_panel:setColour(T.accent)
    end
    self.syringe_btn:setTooltip("Toggle vaccination syringe cursor to mark infected patients")
  else
    self.syringe_btn:enable(false)
    self.syringe_panel:setLabel(ep.inspector and "Cover-Up Ended" or "Choose Cover-Up First")
    self.syringe_panel:setColour(T.neutral)
    self.syringe_btn:setTooltip("Available during an active Epidemic Cover-Up")
  end

  self.items = {}
  for idx, pat in ipairs(still_infected) do
    local room = pat.getRoom and pat:getRoom() or nil
    local loc = room and unwrapStr(room.room_info and room.room_info.name, "Room") or "Corridor"
    local status = pat.marked_for_vaccination and "Marked" or "Jump"
    self.items[#self.items + 1] = {
      patient = pat,
      text = string.format("%d. %s", idx, loc),
      status = status,
      marked = pat.marked_for_vaccination == true,
      tooltip = "Click to center camera on this infected patient",
    }
  end

  local max_val = math.max(1, #self.items)
  local max_top = math.max(1, max_val - VISIBLE_ROWS + 1)
  local cur_val = math.min(self.scrollbar.value or 1, max_top)
  self.scrollbar:setRange(1, max_val, VISIBLE_ROWS, cur_val)
  self:renderRows()
end

function UIEpidemicRadar:renderRows()
  local T = state.getTheme()
  local offset = (self.scrollbar.value or 1) - 1
  for i = 1, VISIBLE_ROWS do
    local row = self.list_rows[i]
    local item = self.items[i + offset]
    if item then
      row.main_panel:setVisible(true)
      row.act_panel:setVisible(true)
      row.main_btn:enable(true)
      row.act_btn:enable(true)
      row.main_panel:setLabel(item.text, nil, "left")
      row.main_panel:setColour(row.base_col)
      row.main_btn:setTooltip(item.tooltip)
      row.act_panel:setLabel(item.status)
      row.act_panel:setColour(item.marked and T.ok or T.accent)
      row.act_btn:setTooltip(item.tooltip)
    else
      row.main_panel:setVisible(false)
      row.act_panel:setVisible(false)
      row.main_btn:enable(false)
      row.act_btn:enable(false)
    end
  end
end

function UIEpidemicRadar:onSyringeClick()
  local ep = self.hospital and self.hospital.epidemic
  if ep and ep.coverup_selected and not ep.inspector and ep.toggleVaccinationMode then
    ep:toggleVaccinationMode()
  end
  self:refreshData()
end

function UIEpidemicRadar:onJumpRowClick(_, btn)
  if not btn or not btn.row_index then
    return
  end
  local item = self.items[btn.row_index + (self.scrollbar.value or 1) - 1]
  local pat = item and item.patient
  if not pat or pat.dead or not pat.tile_x or not pat.tile_y then
    self:refreshData()
    return
  end
  if self.ui and self.ui.app and self.ui.app.map and self.ui.scrollMapTo then
    local sx, sy = self.ui.app.map:WorldToScreen(pat.tile_x, pat.tile_y)
    self.ui:scrollMapTo(sx, sy)
  end
end

function UIEpidemicRadar:onTick()
  self.refresh_tick = self.refresh_tick + 1
  if self.refresh_tick >= 20 then
    self.refresh_tick = 0
    self:refreshData()
  end
  return UIResizable.onTick(self)
end

-- ============================================================================
-- Module API
-- ============================================================================
local M = {}

function M.ensureRadarOpen(world)
  if not state.data.policies.epidemic_radar then
    return false
  end
  if not world or not world.ui then
    return false
  end
  local ui = world.ui
  if (ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui)) or ui.map_editor then
    return false
  end
  local hosp = ui.hospital or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
  local ep = hosp and hosp.epidemic
  if not ep or not ep.revealed then
    local existing = ui:getWindow(UIEpidemicRadar)
    if existing then
      existing:close()
    end
    return false
  end
  if dismissed_epidemics[ep] then
    return false
  end
  local existing = ui:getWindow(UIEpidemicRadar)
  if existing then
    existing:refreshData()
    return true
  end
  if ModLoader and ModLoader.openWindow then
    ModLoader.openWindow(ui, UIEpidemicRadar(ui))
  else
    ui:addWindow(UIEpidemicRadar(ui))
  end
  return true
end

function M.reset()
  dismissed_epidemics = setmetatable({}, { __mode = "k" })
end

function M.installHooks()
  local Epidemic = rawget(_G, "Epidemic")
  if not Epidemic then
    return
  end
  ModLoader.wrapMethod(Epidemic, "revealEpidemic", function(orig, self)
    orig(self)
    if self.hospital and self.hospital.isPlayerHospital and self.hospital:isPlayerHospital() then
      M.ensureRadarOpen(self.world or self.hospital.world)
    end
  end, state.MOD_ID)

  ModLoader.wrapMethod(Epidemic, "startCoverUp", function(orig, self)
    orig(self)
    if self.hospital and self.hospital.isPlayerHospital and self.hospital:isPlayerHospital() then
      dismissed_epidemics[self] = nil
      M.ensureRadarOpen(self.world or self.hospital.world)
    end
  end, state.MOD_ID)
end

M.UIEpidemicRadar = UIEpidemicRadar

return M
