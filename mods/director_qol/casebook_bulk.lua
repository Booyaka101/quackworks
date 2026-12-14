-- Bulk Price Controls for Drug Casebook (GitHub #2316).
-- Docks a clean, transient UIResizable companion bar alongside UICasebook with
-- -10%, +10%, Reset 100%, and Fair Max bulk actions respecting CorsixTH bounds & reputation logic.

local state = ModLoader.requireModFile("director_qol", "state.lua")

local M = {}

local col_bg = { red = 78, green = 114, blue = 162 }
local col_caption = { red = 54, green = 88, blue = 136 }
local col_btn = { red = 98, green = 138, blue = 188 }
local col_btn_warn = { red = 182, green = 128, blue = 48 }
local col_btn_good = { red = 56, green = 148, blue = 88 }
local col_info = { red = 62, green = 96, blue = 144 }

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

-- Native CorsixTH companion toolbar for UICasebook (transient: auto-closed on save_pre)
class "UIDirectorCasebookBar" (UIResizable)

---@type UIDirectorCasebookBar
local UIDirectorCasebookBar = _G["UIDirectorCasebookBar"]

function UIDirectorCasebookBar:UIDirectorCasebookBar(ui, casebook_window)
  self:UIResizable(ui, 212, 134, col_bg)
  self.ui = ui
  self.hospital = ui.hospital
  self.casebook_window = casebook_window
  self.default_button_sound = "selectx.wav"
  self.on_top = true
  self.esc_closes = false
  self.resizable = false
  self.mod_transient = true

  self:addBevelPanel(6, 6, 200, 18, col_caption):setLabel("Bulk Price Controls"):setAutoClip(true).lowered = true

  self.summary_panel = self:addBevelPanel(6, 28, 200, 20, col_info)
  self.summary_panel:setAutoClip(true)
  self.summary_panel.lowered = true

  self.warn_panel = self:addBevelPanel(6, 50, 200, 18, col_info)
  self.warn_panel:setAutoClip(true)
  self.warn_panel.lowered = true

  -- Row 1: -10%, Reset 100%, +10%
  self:addBevelPanel(6, 74, 62, 24, col_btn):setLabel("-10%")
    :makeButton(0, 0, 62, 24, nil, self.onDecreaseAll)
    :setTooltip("Lower ALL discovered disease prices by 10% (min 50%)")

  self:addBevelPanel(74, 74, 64, 24, col_btn_warn):setLabel("100%")
    :makeButton(0, 0, 64, 24, nil, self.onResetAll)
    :setTooltip("Reset ALL discovered disease prices to 100%")

  self:addBevelPanel(144, 74, 62, 24, col_btn):setLabel("+10%")
    :makeButton(0, 0, 62, 24, nil, self.onIncreaseAll)
    :setTooltip("Raise ALL discovered disease prices by 10% (max 200%)")

  -- Row 2: Smart Fair Max (reputation-safe)
  self:addBevelPanel(6, 102, 200, 24, col_btn_good):setLabel("Set Fair Max (Rep-Safe)")
    :makeButton(0, 0, 200, 24, nil, self.onFairMaxAll)
    :setTooltip("Auto-tune every discovered disease to the highest price without over-priced reputation penalties")

  -- Dock cleanly on the left spine of UICasebook (does not cover any vanilla UI)
  if casebook_window and casebook_window.x and casebook_window.y then
    self:setPosition(casebook_window.x + 12, casebook_window.y + 18)
  else
    self:setPosition(16, 40)
  end

  self:refreshSummary()
end

function UIDirectorCasebookBar:refreshSummary()
  local count, avg_pct, over_count = M.getCasebookPriceStats(self.hospital)
  self.summary_panel:setLabel(string.format("%s - Avg: %d%%", state.plural(count, "entry", "entries"), avg_pct))
  if over_count > 0 then
    self.warn_panel:setLabel(string.format("Warn: %d may hurt rep", over_count))
    self.warn_panel:setColour(col_btn_warn)
  else
    self.warn_panel:setLabel("All prices rep-safe")
    self.warn_panel:setColour(col_btn_good)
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

function UIDirectorCasebookBar:onTick()
  local UICasebook = rawget(_G, "UICasebook")
  local active_cb = UICasebook and self.ui and self.ui:getWindow(UICasebook) or nil
  if not active_cb or active_cb.closed or (self.casebook_window and active_cb ~= self.casebook_window) then
    self:close()
    return
  end
  return UIResizable.onTick(self)
end

local function closeBarsForCasebook(ui, casebook_window)
  if not ui then
    return
  end
  local bars = ui.getWindows and ui:getWindows(UIDirectorCasebookBar) or nil
  if bars then
    for _, bar in ipairs(bars) do
      if not bar.closed and (not casebook_window or bar.casebook_window == casebook_window) then
        bar:close()
      end
    end
  else
    local bar = ui:getWindow(UIDirectorCasebookBar)
    if bar and not bar.closed and (not casebook_window or bar.casebook_window == casebook_window) then
      bar:close()
    end
  end
end

local function openBarForCasebook(ui, casebook_window)
  if not ui or not casebook_window or casebook_window.closed or not ui.hospital then
    return
  end
  if not state.data.policies.casebook_bulk_bar then
    return
  end
  local existing = ui:getWindow(UIDirectorCasebookBar)
  if existing then
    if existing.casebook_window == casebook_window and not existing.closed then
      return
    end
    existing:close()
  end
  ModLoader.openWindow(ui, UIDirectorCasebookBar(ui, casebook_window))
end

function M.installHooks()
  local UI = rawget(_G, "UI")
  local UICasebook = rawget(_G, "UICasebook")
  if not UICasebook then
    return
  end

  if UI then
    ModLoader.wrapMethod(UI, "addWindow", function(orig, self, window, ...)
      local r1, r2 = orig(self, window, ...)
      if window and not window.closed then
        if class.is(window, UICasebook) then
          openBarForCasebook(self, window)
        elseif window.modal_class == "fullscreen" then
          -- Any other fullscreen dialog replaces UICasebook; ensure no orphaned bar remains
          local active_cb = self:getWindow(UICasebook)
          if not active_cb or active_cb.closed then
            closeBarsForCasebook(self, nil)
          end
        end
      end
      return r1, r2
    end, state.MOD_ID)

    ModLoader.wrapMethod(UI, "removeWindow", function(orig, self, closing_window)
      local res = orig(self, closing_window)
      if closing_window and class.is(closing_window, UICasebook) then
        closeBarsForCasebook(self, closing_window)
      end
      return res
    end, state.MOD_ID)
  end

  ModLoader.wrapMethod(UICasebook, "close", function(orig, self)
    if self.ui then
      closeBarsForCasebook(self.ui, self)
    end
    return orig(self)
  end, state.MOD_ID)

  -- Ensure no orphaned bulk bar ever survives leaving a level
  ModLoader.on("world_exited", function(_, app)
    local ui = app and app.ui or (TheApp and TheApp.ui)
    if ui then
      closeBarsForCasebook(ui, nil)
    end
  end, state.MOD_ID)

  -- Re-dock the transient bulk bar if player saved while Drug Casebook was open
  ModLoader.on("save_post", function(app)
    local ui = app and app.ui
    if not ui then
      return
    end
    local cb = ui:getWindow(UICasebook)
    if cb and not cb.closed then
      openBarForCasebook(ui, cb)
    end
  end, state.MOD_ID)
end

return M
