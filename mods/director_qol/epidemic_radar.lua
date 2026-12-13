-- Live Epidemic Containment Radar (UIEpidemicRadar).
-- Verified against CorsixTH v0.70.3 Lua/epidemic.lua.
-- 100% closure-free callbacks, Font01V-safe ASCII, save-safe (mod_transient = true).

local state = ModLoader.requireModFile("director_qol", "state.lua")
local unwrapStr = state.unwrapStr

local col_bg = { red = 154, green = 146, blue = 198 }
local col_caption = { red = 168, green = 52, blue = 52 }
local col_panel = { red = 138, green = 130, blue = 182 }
local col_row = { red = 148, green = 140, blue = 192 }
local col_row_alt = { red = 136, green = 128, blue = 180 }
local col_shadow = { red = 120, green = 112, blue = 166 }
local col_btn = { red = 96, green = 136, blue = 194 }
local col_ok = { red = 52, green = 148, blue = 78 }
local col_warn = { red = 196, green = 142, blue = 36 }
local col_crit = { red = 198, green = 58, blue = 58 }
local col_neutral = { red = 112, green = 112, blue = 144 }

local VISIBLE_ROWS = 5
local ROW_H = 22
local ROW_STEP = 24

-- Weak-keyed tracker so dismissing radar for one epidemic does not respawn it for that same outbreak
local dismissed_epidemics = setmetatable({}, { __mode = "k" })

class "UIEpidemicRadar" (UIResizable)

---@type UIEpidemicRadar
local UIEpidemicRadar = _G["UIEpidemicRadar"]

function UIEpidemicRadar:UIEpidemicRadar(ui)
  self:UIResizable(ui, 236, 266, col_bg)
  self.ui = ui
  self.hospital = ui and ui.hospital or nil
  self.default_button_sound = "selectx.wav"
  self.modal_class = "epidemic_radar"
  self.esc_closes = false
  self.resizable = false
  self.mod_transient = true
  self.items = {}
  self.refresh_tick = 0

  -- Position cleanly on right edge below HUD pill area
  local sw = (TheApp and TheApp.config and TheApp.config.width and TheApp.config.ui_scale)
      and math.floor(TheApp.config.width / TheApp.config.ui_scale) or 640
  self:setPosition(math.max(10, sw - self.width - 14), 66)

  -- Header (y = 8, h = 22)
  self.header_panel = self:addBevelPanel(8, 8, 192, 22, col_caption)
    :setLabel("Epidemic Radar"):setAutoClip(true)
  self.header_panel.lowered = true
  self:addBevelPanel(204, 8, 24, 22, col_crit):setLabel("X")
    :makeButton(0, 0, 24, 22, nil, self.onDismissClick)
    :setTooltip("Hide Epidemic Radar for this outbreak")

  -- Summary strip: Disease + Infected vs Safe (y = 34, h = 22)
  self.summary_panel = self:addBevelPanel(8, 34, 220, 22, col_crit):setAutoClip(true)
  self.summary_panel.lowered = true

  -- Countdown / Status strip (y = 60, h = 20)
  self.timer_panel = self:addBevelPanel(8, 60, 220, 20, col_panel):setAutoClip(true)
  self.timer_panel.lowered = true

  -- Activate Syringe button (y = 84, h = 24)
  self.syringe_panel = self:addBevelPanel(8, 84, 220, 24, col_btn):setAutoClip(true)
  self.syringe_btn = self.syringe_panel:makeButton(0, 0, 220, 24, nil, self.onSyringeClick)

  -- Infected patient jump list (5 rows: y = 114 .. 232)
  self.list_rows = {}
  for i = 1, VISIBLE_ROWS do
    local ry = 114 + (i - 1) * ROW_STEP
    local base_col = (i % 2 == 1) and col_row or col_row_alt
    local mp = self:addBevelPanel(8, ry, 146, ROW_H, base_col):setAutoClip(true)
    local mb = mp:makeButton(0, 0, 146, ROW_H, nil, self.onJumpRowClick)
    mb.row_index = i

    local bp = self:addBevelPanel(158, ry, 48, ROW_H, col_btn):setAutoClip(true)
    local bb = bp:makeButton(0, 0, 48, ROW_H, nil, self.onJumpRowClick)
    bb.row_index = i

    self.list_rows[i] = {
      main_panel = mp, main_btn = mb,
      act_panel = bp, act_btn = bb,
      base_col = base_col,
    }
  end

  self.scrollbar_base = self:addColourPanel(210, 114, 18, ROW_STEP * VISIBLE_ROWS - 2,
    col_shadow.red, col_shadow.green, col_shadow.blue)
  self.scrollbar = self.scrollbar_base:makeScrollbar(col_bg, UIEpidemicRadar.onStaticScroll, 1, 1, VISIBLE_ROWS, 1)

  -- Footer hint (y = 238, h = 20)
  self.footer_panel = self:addBevelPanel(8, 238, 220, 20, col_panel)
    :setLabel("Click any row to jump camera."):setAutoClip(true)
  self.footer_panel.lowered = true

  self:refreshData()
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
  self.summary_panel:setColour(#still_infected > 0 and col_crit or col_ok)

  if ep.inspector then
    self.timer_panel:setLabel("Inspector Arriving!")
    self.timer_panel:setColour(col_warn)
  elseif ep.coverup_selected then
    local rem = (ep.timer and ep.timer.open_timer) or ep.countdown_intervals or 0
    self.timer_panel:setLabel(string.format("Cover-Up Timer: %d", math.max(0, math.floor(rem))))
    self.timer_panel:setColour(col_panel)
  else
    self.timer_panel:setLabel("Open Fax to Decide")
    self.timer_panel:setColour(col_warn)
  end

  if ep.coverup_selected and not ep.inspector then
    self.syringe_btn:enable(true)
    if ep.vaccination_mode_active then
      self.syringe_panel:setLabel("Syringe: ACTIVE (On)")
      self.syringe_panel:setColour(col_ok)
    else
      self.syringe_panel:setLabel("Activate Syringe Mode")
      self.syringe_panel:setColour(col_btn)
    end
    self.syringe_btn:setTooltip("Toggle vaccination syringe cursor to mark infected patients")
  else
    self.syringe_btn:enable(false)
    self.syringe_panel:setLabel(ep.inspector and "Cover-Up Ended" or "Choose Cover-Up First")
    self.syringe_panel:setColour(col_neutral)
    self.syringe_btn:setTooltip("Available during an active Epidemic Cover-Up")
  end

  self.items = {}
  for idx, pat in ipairs(still_infected) do
    local room = pat.getRoom and pat:getRoom() or nil
    local loc = room and unwrapStr(room.room_info and room.room_info.name, "Room") or "Corridor"
    local status = pat.marked_for_vaccination and "Marked" or "Jump"
    self.items[#self.items + 1] = {
      patient = pat,
      text = string.format("#%d %s", idx, loc),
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
      row.act_panel:setColour(item.marked and col_ok or col_btn)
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
