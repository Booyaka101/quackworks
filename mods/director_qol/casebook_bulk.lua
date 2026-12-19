-- Bulk Price Controls for Drug Casebook.
-- Docks cleanly to the LEFT of vanilla UICasebook via ModLoader.attachDockCard
-- (never covers vanilla UI or collides with UICasebookExpansionCard on the right).
-- Uses ModLoader.THEME, header X dismiss button, 100% closure-free callbacks, Font01V-safe ASCII.

local state = ModLoader.requireModFile("director_qol", "state.lua")

local M = {}

local function round2(val)
  return math.floor(val * 100 + 0.5) / 100
end

local function clampPrice(val)
  val = round2(val)
  if val < 0.5 then
    return 0.5
  elseif val > 2.0 then
    return 2.0
  end
  return val
end

-- Adjust all discovered diseases (and pseudo diagnoses) in hospital.disease_casebook.
function M.adjustAllPrices(hospital, delta)
  if not hospital or not hospital.disease_casebook then
    return 0, 0
  end
  local changed = 0
  local total = 0
  for _, entry in pairs(hospital.disease_casebook) do
    if entry.discovered then
      total = total + 1
      local old_p = entry.price or 1.0
      local new_p = clampPrice(old_p + delta)
      if math.abs(new_p - old_p) >= 0.001 then
        entry.price = new_p
        changed = changed + 1
      end
    end
  end
  return changed, total
end

function M.resetAllPrices(hospital)
  if not hospital or not hospital.disease_casebook then
    return 0, 0
  end
  local changed = 0
  local total = 0
  for _, entry in pairs(hospital.disease_casebook) do
    if entry.discovered then
      total = total + 1
      if math.abs((entry.price or 1.0) - 1.0) >= 0.001 then
        entry.price = 1.0
        changed = changed + 1
      end
    end
  end
  return changed, total
end

-- Sets each discovered disease to the highest price guaranteed to avoid CorsixTH's over-priced
-- reputation penalty even for unhappy patients (happiness = 0.0 floor).
-- Matches Patient:getPriceDistortion & Hospital:computePriceLevelImpact exactly.
function M.setFairMaxPrices(hospital)
  if not hospital or not hospital.disease_casebook then
    return 0, 0
  end
  local over_thresh = hospital.over_priced_threshold or 0.3
  local hosp_rep = hospital.reputation or 500
  local rep_min = hospital.reputation_min or 0
  local rep_max = hospital.reputation_max or 1000
  local changed = 0
  local total = 0
  for _, entry in pairs(hospital.disease_casebook) do
    if entry.discovered then
      total = total + 1
      local rep = entry.reputation or hosp_rep
      if rep < rep_min then rep = rep_min elseif rep > rep_max then rep = rep_max end
      local eff = entry.cure_effectiveness or 100
      -- Worst-case patient happiness = 0.0 ensures price_distortion < over_priced_threshold for ALL patients
      local expected_min = 0.6 * (rep / 1000) + 0.3 * (eff / 100)
      local target_level = expected_min + over_thresh - 0.01
      -- Invert price_level = ((price - 0.5) / 3) * 2  =>  price = 0.5 + price_level * 1.5
      local raw_price = 0.5 + target_level * 1.5
      -- Floor to exact 1% step so we never round up above the safe ceiling
      local snapped = math.floor(raw_price * 100) / 100
      local new_p = clampPrice(snapped)
      local old_p = entry.price or 1.0
      if math.abs(new_p - old_p) >= 0.001 then
        entry.price = new_p
        changed = changed + 1
      end
    end
  end
  return changed, total
end

function M.getCasebookPriceStats(hospital)
  if not hospital or not hospital.disease_casebook then
    return 0, 100, 0
  end
  local count = 0
  local sum = 0
  local over_count = 0
  local over_thresh = hospital.over_priced_threshold or 0.3
  local hosp_rep = hospital.reputation or 500
  local rep_min = hospital.reputation_min or 0
  local rep_max = hospital.reputation_max or 1000
  for _, entry in pairs(hospital.disease_casebook) do
    if entry.discovered then
      count = count + 1
      local p = entry.price or 1.0
      sum = sum + p
      local rep = entry.reputation or hosp_rep
      if rep < rep_min then rep = rep_min elseif rep > rep_max then rep = rep_max end
      local eff = entry.cure_effectiveness or 100
      -- Evaluate against worst-case patient happiness = 0.0 so "reputation-safe" is strict
      local expected_min = 0.6 * (rep / 1000) + 0.3 * (eff / 100)
      local price_level = ((p - 0.5) / 3) * 2
      if (price_level - expected_min) > over_thresh then
        over_count = over_count + 1
      end
    end
  end
  local avg_pct = count > 0 and math.floor((sum / count) * 100 + 0.5) or 100
  return count, avg_pct, over_count
end

-- Native CorsixTH companion card docked left of UICasebook via ModLoader.attachDockCard
class "UIDirectorCasebookBar" (UIResizable)

---@type UIDirectorCasebookBar
local UIDirectorCasebookBar = _G["UIDirectorCasebookBar"]

function UIDirectorCasebookBar:UIDirectorCasebookBar(ui, casebook_window)
  local T = state.getTheme()
  self:UIResizable(ui, 196, 130, T.bg)
  self.ui = ui
  self.hospital = ui.hospital
  self.casebook_window = casebook_window
  self.default_button_sound = "selectx.wav"
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.mod_transient = true

  -- Header (y = 6, h = 18) + X dismiss button
  self:addBevelPanel(6, 6, 160, 18, T.header)
    :setLabel("Bulk Price Controls"):setAutoClip(true).lowered = true
  self:addBevelPanel(170, 6, 20, 18, T.close_btn):setLabel("X")
    :makeButton(0, 0, 20, 18, nil, self.close)
    :setTooltip("Dismiss Bulk Price Controls for this Casebook window")

  self.summary_panel = self:addBevelPanel(6, 28, 184, 18, T.row)
  self.summary_panel:setAutoClip(true)
  self.summary_panel.lowered = true

  self.warn_panel = self:addBevelPanel(6, 50, 184, 18, T.inset)
  self.warn_panel:setAutoClip(true)
  self.warn_panel.lowered = true

  -- Row 1: -10%, Reset 100%, +10% (y = 74, h = 22)
  self:addBevelPanel(6, 74, 58, 22, T.accent):setLabel("-10%")
    :makeButton(0, 0, 58, 22, nil, self.onDecreaseAll)
    :setTooltip("Lower ALL discovered disease prices by 10% (min 50%)")

  self:addBevelPanel(68, 74, 60, 22, T.warn):setLabel("100%")
    :makeButton(0, 0, 60, 22, nil, self.onResetAll)
    :setTooltip("Reset ALL discovered disease prices to 100%")

  self:addBevelPanel(132, 74, 58, 22, T.accent):setLabel("+10%")
    :makeButton(0, 0, 58, 22, nil, self.onIncreaseAll)
    :setTooltip("Raise ALL discovered disease prices by 10% (max 200%)")

  -- Row 2: Smart Fair Max (y = 100, h = 24)
  self:addBevelPanel(6, 100, 184, 24, T.btn_primary):setLabel("Set Fair Max (Rep-Safe)")
    :makeButton(0, 0, 184, 24, nil, self.onFairMaxAll)
    :setTooltip("Auto-tune every discovered disease to the highest price without over-priced reputation penalties")

  self:refreshSummary()
end

function UIDirectorCasebookBar:refreshSummary()
  local T = state.getTheme()
  local count, avg_pct, over_count = M.getCasebookPriceStats(self.hospital)
  self.summary_panel:setLabel(string.format("%s - Avg: %d%%", state.plural(count, "entry", "entries"), avg_pct))
  if over_count > 0 then
    self.warn_panel:setLabel(string.format("Warn: %d may hurt rep", over_count))
    self.warn_panel:setColour(T.warn)
  else
    self.warn_panel:setLabel("All prices rep-safe")
    self.warn_panel:setColour(T.ok)
  end
end

function UIDirectorCasebookBar:notifyCasebookUpdated(changed)
  local UICasebook = rawget(_G, "UICasebook")
  local cb = UICasebook and self.ui:getWindow(UICasebook) or self.casebook_window
  if cb and not cb.closed then
    cb.percentage_counter = 50
    if self.ui and self.ui.updateTooltip then
      self.ui:updateTooltip()
    end
  end
  if changed == 0 then
    self.ui:playSound("Wrong2.wav")
  end
  self:refreshSummary()
end

function UIDirectorCasebookBar:onDecreaseAll()
  local changed = M.adjustAllPrices(self.hospital, -0.10)
  self:notifyCasebookUpdated(changed)
end

function UIDirectorCasebookBar:onIncreaseAll()
  local changed = M.adjustAllPrices(self.hospital, 0.10)
  self:notifyCasebookUpdated(changed)
end

function UIDirectorCasebookBar:onResetAll()
  local changed = M.resetAllPrices(self.hospital)
  self:notifyCasebookUpdated(changed)
end

function UIDirectorCasebookBar:onFairMaxAll()
  local changed = M.setFairMaxPrices(self.hospital)
  self:notifyCasebookUpdated(changed)
end

function M.installHooks()
  if ModLoader and ModLoader.attachDockCard then
    ModLoader.attachDockCard(state.MOD_ID, {
      host_class = "UICasebook",
      side = "left",
      gap = 8,
      min_screen_width = 840,
      can_dock = function(host_win, ui)
        return state.data.policies.casebook_bulk_bar == true
            and host_win ~= nil and not host_win.closed
            and ui ~= nil and ui.hospital ~= nil
      end,
      create_card = function(host_win, ui)
        return UIDirectorCasebookBar(ui, host_win)
      end,
      sync_card = function(card, host_win)
        if card then
          card.casebook_window = host_win
          if card.refreshSummary then
            card:refreshSummary()
          end
        end
      end,
    })
  end
end

M.UIDirectorCasebookBar = UIDirectorCasebookBar

return M
