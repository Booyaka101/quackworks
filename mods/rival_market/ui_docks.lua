-- Rival Hospitals & Medical Market: Native Docked Cards for UIProgressReport & UIResearch
-- Harmonized with ModLoader.THEME + compact header X dismiss buttons + 1-frame host sync.
-- 100% strict.lua, persistance.lua (mod_transient = true, zero closures), and Font01V-safe ASCII.

local Rivals = ModLoader.requireModFile("rival_market", "rivals.lua")
local UIRivalMarket = ModLoader.requireModFile("rival_market", "ui_market.lua")

local DEFAULT_THEME = {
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

local function getTheme()
  return (ModLoader and type(ModLoader.THEME) == "table") and ModLoader.THEME or DEFAULT_THEME
end

local col_purple = { red = 132, green = 96, blue = 172 }

local function setPanelColor(panel, col)
  if not panel or not col then return end
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video and app.video.mapRGB then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

local trimFit = Rivals.trimFit

local function findRivalByHospitalIndex(world, hosp_index)
  local st = Rivals.getState(world)
  if not st or not st.rivals then return nil end
  for _, rv in ipairs(st.rivals) do
    if rv.ai_hosp_index == hosp_index then
      return rv
    end
  end
  return st.rivals[hosp_index - 1]
end

--------------------------------------------------------------------------------
-- 1. UIRivalProgressCard: Docked right of vanilla UIProgressReport
--------------------------------------------------------------------------------
class "UIRivalProgressCard" (UIResizable)

---@type UIRivalProgressCard
local UIRivalProgressCard = _G["UIRivalProgressCard"]

function UIRivalProgressCard:UIRivalProgressCard(ui, host_win)
  local T = getTheme()
  self:UIResizable(ui, 220, 266, T.bg)

  self.ui = ui
  self.host_win = host_win
  self.mod_transient = true
  self.esc_closes = false
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self.last_selected = nil

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.card_font = font

  -- Header + Dismiss X (y = 6, h = 20)
  local hdr = self:addBevelPanel(6, 6, 184, 20, T.header)
  hdr:setLabel("RIVAL INTELLIGENCE", font, "center"):setAutoClip(true)
  hdr.lowered = true

  local btn_x = self:addBevelPanel(194, 6, 20, 20, T.close_btn)
  btn_x:setLabel("X", font, "center")
  btn_x:makeButton(0, 0, 20, 20, nil, self.close)
    :setTooltip("Dismiss side panel (reopens with Progress Report)")

  -- Hospital Name & Archetype (y = 30, 52)
  self.name_panel = self:addBevelPanel(6, 30, 208, 20, T.accent)
  self.name_panel:setLabel("", font, "center"):setAutoClip(true)

  self.arch_panel = self:addBevelPanel(6, 52, 208, 18, T.inset)
  self.arch_panel:setLabel("", font, "center"):setAutoClip(true)
  self.arch_panel.lowered = true

  -- 5 Live Metric Rows (y = 74 .. 177)
  self.rank_panel = self:addBevelPanel(6, 74, 208, 19, T.row)
  self.rank_panel:setLabel("", font, "left"):setAutoClip(true)

  self.rep_panel = self:addBevelPanel(6, 95, 208, 19, T.row_alt)
  self.rep_panel:setLabel("", font, "left"):setAutoClip(true)

  self.cash_panel = self:addBevelPanel(6, 116, 208, 19, T.row)
  self.cash_panel:setLabel("", font, "left"):setAutoClip(true)

  self.cured_panel = self:addBevelPanel(6, 137, 208, 19, T.row_alt)
  self.cured_panel:setLabel("", font, "left"):setAutoClip(true)

  self.patents_panel = self:addBevelPanel(6, 158, 208, 19, T.row)
  self.patents_panel:setLabel("", font, "left"):setAutoClip(true)

  -- Hint strip (y = 181, h = 18)
  self.hint_panel = self:addBevelPanel(6, 181, 208, 18, T.inset)
  self.hint_panel:setLabel("Click a rival name on left", font, "center"):setAutoClip(true)
  self.hint_panel.lowered = true

  -- Action Buttons (y = 204, 232)
  self.btn_market_p = self:addBevelPanel(6, 204, 208, 24, T.accent)
  self.btn_market_p:setLabel("Open Medical Market", font, "center")
  self.btn_market = self.btn_market_p:makeButton(0, 0, 208, 24, nil, self.onOpenMarket)
    :setTooltip("Open Rival Hospitals & Medical Market (Ctrl+Shift+M)")

  self.btn_contracts_p = self:addBevelPanel(6, 232, 208, 24, T.btn_primary)
  self.btn_contracts_p:setLabel("Contracts & Offers", font, "center")
  self.btn_contracts = self.btn_contracts_p:makeButton(0, 0, 208, 24, nil, self.onOpenContracts)
    :setTooltip("View active side contracts and rival market offers")

  self:syncWithHost(host_win, ui)
end

function UIRivalProgressCard:syncWithHost(host_win, ui)
  if self.closed then return end
  local T = getTheme()
  self.host_win = host_win or self.host_win
  local u = ui or self.ui
  local app = rawget(_G, "TheApp")
  local world = (u and u.app and u.app.world) or (app and app.world)
  if not world then return end

  local sel = (self.host_win and self.host_win.selected) or 1
  self.last_selected = sel
  local st = Rivals.getState(world)
  local lb = Rivals.getLeaderboard(world)

  local total_offers = #st.offers + #st.active_contracts
  self.btn_contracts_p:setLabel(string.format("Contracts (%d)", total_offers))

  if sel == 1 then
    local hosp = world.hospitals and world.hospitals[1]
    local hname = hosp and Rivals.safeFontText(Rivals.unwrapStr(hosp.name, "Your Hospital")) or "Your Hospital"
    local rank = Rivals.getPlayerRank(world)
    local rep = math.floor((hosp and hosp.reputation) or 500)
    local cash = math.floor((hosp and hosp.balance) or 0)
    local cured = math.floor((hosp and hosp.num_cured) or 0)
    local pct = math.floor((hosp and hosp.percentage_cured) or 0)
    local roy = Rivals.getTotalMonthlyRoyalties()

    setPanelColor(self.name_panel, T.accent)
    self.name_panel:setLabel(trimFit(hname .. " (You)", 26))
    self.name_panel:setTooltip("Your Hospital - click competitor names on left to compare")
    self.arch_panel:setLabel("Your Hospital")
    self.rank_panel:setLabel(string.format("Rank: %d of %d", rank, #lb))
    self.rep_panel:setLabel(string.format("Reputation: %d", rep))
    self.cash_panel:setLabel("Cash: " .. Rivals.formatCash(cash))
    self.cured_panel:setLabel(string.format("Cured: %d (%d%%)", cured, pct))
    self.patents_panel:setLabel(trimFit(string.format("Patents: %d (+%s)", #st.patents, Rivals.formatCash(roy)), 26))
    self.patents_panel:setTooltip(string.format(
      "%d of %d active cure patents paying +%s per month.",
      #st.patents, Rivals.MAX_ACTIVE_PATENTS, Rivals.formatCash(roy)
    ))
  else
    local ai = world.hospitals and world.hospitals[sel]
    local rv = findRivalByHospitalIndex(world, sel)
    local rname = (rv and rv.name) or (ai and Rivals.safeFontText(Rivals.unwrapStr(ai.name, "Rival"))) or "Rival"
    local arch = (rv and rv.archetype_label) or "Regional Rival"
    local allied = rv and Rivals.isAllied(rv.id)
    local rank = #lb
    for _, row in ipairs(lb) do
      if rv and row.id == rv.id then rank = row.rank; break end
    end
    local rep = math.floor((rv and rv.reputation) or (ai and ai.reputation) or 500)
    local cash = math.floor((rv and rv.cash) or (ai and ai.balance) or 10000)
    local cured = math.floor((rv and rv.cured) or (ai and ai.num_cured) or 0)
    local pct = math.floor((ai and ai.percentage_cured) or 90)
    local patents = (rv and rv.patents) or 1
    local tpl = rv and Rivals.RIVAL_BY_ID and Rivals.RIVAL_BY_ID[rv.id]
    local tip = (tpl and tpl.style) or (rname .. " - " .. arch)

    setPanelColor(self.name_panel, allied and T.ok or T.warn)
    self.name_panel:setLabel(trimFit(allied and (rname .. " (Ally)") or rname, 26))
    self.name_panel:setTooltip(tip)
    self.arch_panel:setLabel(trimFit(arch, 26))
    self.arch_panel:setTooltip(tip)
    self.rank_panel:setLabel(string.format("Rank: %d of %d", rank, #lb))
    self.rep_panel:setLabel(string.format("Reputation: %d", rep))
    self.cash_panel:setLabel("Cash: " .. Rivals.formatCash(cash))
    self.cured_panel:setLabel(string.format("Cured: %d (%d%%)", cured, pct))
    self.patents_panel:setLabel(string.format("Patents Held: %d", patents))
    self.patents_panel:setTooltip(rname .. " holds " .. tostring(patents) .. " cure patent(s).")
  end
end

function UIRivalProgressCard:onTick()
  if not self.closed and self.host_win and not self.host_win.closed then
    local sel = self.host_win.selected or 1
    if sel ~= self.last_selected then
      self:syncWithHost(self.host_win, self.ui)
    end
  end
  return UIResizable.onTick(self)
end

function UIRivalProgressCard:openMarketTab(tab_id)
  local u = self.ui
  local host = self.host_win
  if host and not host.closed and host.close then
    pcall(host.close, host)
  end
  if not self.closed then
    self:close()
  end
  if u and u.getWindow then
    local existing = u:getWindow(UIRivalMarket)
    if existing then
      existing:selectTab(tab_id)
    else
      ModLoader.openWindow(u, UIRivalMarket(u, tab_id))
    end
  end
end

function UIRivalProgressCard:onOpenMarket()
  self:openMarketTab("rivals")
end

function UIRivalProgressCard:onOpenContracts()
  self:openMarketTab("contracts")
end

--------------------------------------------------------------------------------
-- 2. UIRivalResearchCard: Docked right of vanilla UIResearch (Research Policy)
--------------------------------------------------------------------------------
class "UIRivalResearchCard" (UIResizable)

---@type UIRivalResearchCard
local UIRivalResearchCard = _G["UIRivalResearchCard"]

function UIRivalResearchCard:UIRivalResearchCard(ui, host_win)
  local T = getTheme()
  self:UIResizable(ui, 220, 252, T.bg)

  self.ui = ui
  self.host_win = host_win
  self.mod_transient = true
  self.esc_closes = false
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.card_font = font

  -- Header + Dismiss X (y = 6, h = 20)
  local hdr = self:addBevelPanel(6, 6, 184, 20, T.header)
  hdr:setLabel("PATENTS & GRANTS", font, "center"):setAutoClip(true)
  hdr.lowered = true

  local btn_x = self:addBevelPanel(194, 6, 20, 20, T.close_btn)
  btn_x:setLabel("X", font, "center")
  btn_x:makeButton(0, 0, 20, 20, nil, self.close)
    :setTooltip("Dismiss side panel (reopens with Research Policy)")

  -- Patent Status Rows (y = 30, 50, 70)
  self.patents_panel = self:addBevelPanel(6, 30, 208, 18, T.row)
  self.patents_panel:setLabel("", font, "left"):setAutoClip(true)

  self.royalty_panel = self:addBevelPanel(6, 50, 208, 18, T.row_alt)
  self.royalty_panel:setLabel("", font, "left"):setAutoClip(true)

  self.next_cure_panel = self:addBevelPanel(6, 70, 208, 18, T.inset)
  self.next_cure_panel:setLabel("", font, "left"):setAutoClip(true)
  self.next_cure_panel.lowered = true

  -- 1-Click License Next Cure Patent (y = 92, h = 24)
  self.btn_license_p = self:addBevelPanel(6, 92, 208, 24, T.btn_primary)
  self.btn_license_p:setLabel("License Cure Patent", font, "center")
  self.btn_license = self.btn_license_p:makeButton(0, 0, 208, 24, nil, self.onLicenseCure)
    :setTooltip("License your top discovered cure for a signing bonus plus monthly royalties")

  -- Partner Research Grant Info & Buy Button (y = 120, 140)
  self.partner_panel = self:addBevelPanel(6, 120, 208, 18, T.inset)
  self.partner_panel:setLabel("", font, "left"):setAutoClip(true)
  self.partner_panel.lowered = true

  self.btn_boost_p = self:addBevelPanel(6, 140, 208, 24, col_purple)
  self.btn_boost_p:setLabel("Buy Boost ($3,500)", font, "center")
  self.btn_boost = self.btn_boost_p:makeButton(0, 0, 208, 24, nil, self.onBuyBoost)
    :setTooltip("Pay $3,500 for an instant surge of research points across active categories")

  -- Active Clinical Trial Progress (y = 169, h = 20)
  self.trial_panel = self:addBevelPanel(6, 169, 208, 20, T.row)
  self.trial_panel:setLabel("", font, "left"):setAutoClip(true)
  self.trial_panel.lowered = true

  -- Open Full Market & Contracts (y = 194, h = 24)
  self.btn_market_p = self:addBevelPanel(6, 194, 208, 24, T.accent)
  self.btn_market_p:setLabel("Open Market & Contracts", font, "center")
  self.btn_market = self.btn_market_p:makeButton(0, 0, 208, 24, nil, self.onOpenMarket)
    :setTooltip("Close Research Policy and open Rival Hospitals & Contracts (Ctrl+Shift+M)")

  -- Cash Footer (y = 224, h = 20)
  self.cash_panel = self:addBevelPanel(6, 224, 208, 20, T.header)
  self.cash_panel:setLabel("", font, "center"):setAutoClip(true)
  self.cash_panel.lowered = true

  self:syncWithHost(host_win, ui)
end

function UIRivalResearchCard:syncWithHost(host_win, ui)
  if self.closed then return end
  local T = getTheme()
  self.host_win = host_win or self.host_win
  local u = ui or self.ui
  local app = rawget(_G, "TheApp")
  local world = (u and u.app and u.app.world) or (app and app.world)
  local hosp = (u and u.hospital) or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
  if not world or not hosp then return end

  local st = Rivals.getState(world)
  local roy = Rivals.getTotalMonthlyRoyalties()
  self.patents_panel:setLabel(string.format("Active Patents: %d of %d", #st.patents, Rivals.MAX_ACTIVE_PATENTS))
  self.royalty_panel:setLabel(string.format("Royalties: +%s per mo", Rivals.formatCash(roy)))
  self.cash_panel:setLabel("Hospital Cash: " .. Rivals.formatCash(hosp.balance or 0))

  -- License Cure button
  local cands = Rivals.getLicensableCures(hosp)
  if #st.patents >= Rivals.MAX_ACTIVE_PATENTS then
    self.next_cure_panel:setLabel("Portfolio FULL (6 of 6)")
    self.btn_license_p:setLabel("Patent Cap Reached")
    setPanelColor(self.btn_license_p, T.neutral)
    self.btn_license:enable(false)
  elseif #cands == 0 then
    self.next_cure_panel:setLabel("Discover cures in GP first")
    self.btn_license_p:setLabel("No Cures Ready")
    setPanelColor(self.btn_license_p, T.neutral)
    self.btn_license:enable(false)
  else
    local top = cands[1]
    self.next_cure_panel:setLabel(trimFit(string.format("Top: %s %d%%", top.disease_name, top.effectiveness), 27))
    self.next_cure_panel:setTooltip(string.format(
      "%s (%d%% cure effectiveness) pays +%s per month in royalties.",
      top.disease_name, top.effectiveness, Rivals.formatCash(top.royalty)
    ))
    self.btn_license_p:setLabel(string.format("License (+%s mo)", Rivals.formatCash(top.royalty)))
    setPanelColor(self.btn_license_p, T.btn_primary)
    self.btn_license:enable(true)
  end

  -- Research Boost button
  local partner = Rivals.getResearchPartnerName()
  self.partner_panel:setLabel(trimFit("Grant: " .. partner, 27))
  local has_rsch = Rivals.hasActiveResearch(hosp)
  local can_afford = world.free_build_mode or ((hosp.balance or 0) >= Rivals.APEX_BOOST_COST)
  if not has_rsch then
    self.btn_boost_p:setLabel("Research Complete")
    setPanelColor(self.btn_boost_p, T.neutral)
    self.btn_boost:enable(false)
  else
    self.btn_boost_p:setLabel(string.format("Buy Boost (%s)", Rivals.formatCash(Rivals.APEX_BOOST_COST)))
    setPanelColor(self.btn_boost_p, can_afford and col_purple or T.neutral)
    self.btn_boost:enable(can_afford)
  end

  -- Active Clinical Trial status
  local active_trial = nil
  for _, c in ipairs(st.active_contracts) do
    if c.kind == "clinical_trial" then
      active_trial = c
      break
    end
  end
  if active_trial then
    self.trial_panel:setLabel(string.format(
      "Trial: %d of %d (%dd left)",
      active_trial.cured_so_far or 0, active_trial.target_cures or 0, active_trial.days_left or 0
    ))
    self.trial_panel:setTooltip(string.format(
      "Active Clinical Trial: Cure %d of %d %s (%dd left) for %s + 10%% effectiveness.",
      active_trial.cured_so_far or 0, active_trial.target_cures or 0,
      active_trial.disease_name or "", active_trial.days_left or 0,
      Rivals.formatCash(active_trial.payout or 0)
    ))
    setPanelColor(self.trial_panel, T.accent)
  else
    self.trial_panel:setLabel("No Active Clinical Trial")
    self.trial_panel:setTooltip("Accept a Clinical Trial Grant in Rival Market to earn +10% cure effectiveness!")
    setPanelColor(self.trial_panel, T.row)
  end
end

function UIRivalResearchCard:onLicenseCure()
  local world = self.ui and self.ui.app and self.ui.app.world
  local hosp = self.ui and self.ui.hospital
  local cands = Rivals.getLicensableCures(hosp)
  local ok = cands[1] and Rivals.licenseCurePatent(cands[1].disease_id, self.ui, world)
  if not ok and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:syncWithHost(self.host_win, self.ui)
end

function UIRivalResearchCard:onBuyBoost()
  local world = self.ui and self.ui.app and self.ui.app.world
  local ok = Rivals.buyApexResearchBoost(self.ui, world)
  if ok then
    if self.host_win and not self.host_win.closed and self.host_win.updateCategories then
      pcall(self.host_win.updateCategories, self.host_win)
    end
  elseif self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:syncWithHost(self.host_win, self.ui)
end

function UIRivalResearchCard:onOpenMarket()
  local u = self.ui
  local host = self.host_win
  if host and not host.closed and host.close then
    pcall(host.close, host)
  end
  if not self.closed then
    self:close()
  end
  if u and u.getWindow then
    local existing = u:getWindow(UIRivalMarket)
    if existing then
      existing:selectTab("contracts")
    else
      ModLoader.openWindow(u, UIRivalMarket(u, "contracts"))
    end
  end
end

return {
  UIRivalProgressCard = UIRivalProgressCard,
  UIRivalResearchCard = UIRivalResearchCard,
}
