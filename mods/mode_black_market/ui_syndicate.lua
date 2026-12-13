-- Back-Alley Syndicate: Native UISyndicatePanel (UIResizable, <= 560x410)
-- Crisp at 4K (ui_scale = 3) and 640x480@1x.
-- 100% strict.lua, persistance.lua (mod_transient = true, zero closures), and Font01V-safe ASCII.

local Engine = ModLoader.requireModFile("mode_black_market", "engine.lua")

-- Palette (dark noir underground clinic)
local col_bg = { red = 42, green = 36, blue = 52 }
local col_header = { red = 92, green = 42, blue = 62 }
local col_section = { red = 54, green = 46, blue = 68 }
local col_inset = { red = 34, green = 30, blue = 46 }
local col_ok = { red = 52, green = 136, blue = 84 }
local col_warn = { red = 186, green = 128, blue = 42 }
local col_danger = { red = 176, green = 56, blue = 64 }
local col_btn = { red = 80, green = 66, blue = 110 }
local col_btn_off = { red = 62, green = 56, blue = 78 }
local col_gold = { red = 148, green = 110, blue = 42 }
local col_owned = { red = 48, green = 114, blue = 78 }
local col_cyan = { red = 48, green = 126, blue = 142 }

local function setPanelColor(panel, col)
  if not panel or not col then return end
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video and app.video.mapRGB then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

class "UISyndicatePanel" (UIResizable)

---@type UISyndicatePanel
local UISyndicatePanel = _G["UISyndicatePanel"]

function UISyndicatePanel:UISyndicatePanel(ui)
  self:UIResizable(ui, 556, 406, col_bg)

  self.ui = ui
  self.hospital = ui.hospital
  self.mod_transient = true
  self.modal_class = "black_market_syndicate"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.syndicate_font = font

  -- Header Bar (y = 8, h = 24)
  local hdr = self:addBevelPanel(10, 8, 502, 24, col_header)
  hdr:setLabel("BACK-ALLEY SYNDICATE - SHADY CLINIC & MINISTRY HEAT", font, "center"):setAutoClip(true)
  hdr.lowered = true

  local btn_x_p = self:addBevelPanel(518, 8, 28, 24, col_danger)
  btn_x_p:setLabel("X", font, "center")
  btn_x_p:makeButton(0, 0, 28, 24, nil, self.close)
    :setTooltip("Close Back-Alley Syndicate Panel (Esc or Ctrl+Shift+2)")

  -- Row 1: 3 KPI Cards (y = 38, h = 48)
  self.card_heat = self:addBevelPanel(10, 38, 186, 48, col_ok)
  self.card_heat:setLabel({"", ""}, font, "center"):setAutoClip(true)
  self.card_heat.lowered = true

  self.card_rep = self:addBevelPanel(202, 38, 168, 48, col_section)
  self.card_rep:setLabel({"", ""}, font, "center"):setAutoClip(true)
  self.card_rep.lowered = true

  self.card_ledger = self:addBevelPanel(376, 38, 170, 48, col_section)
  self.card_ledger:setLabel({"", ""}, font, "center"):setAutoClip(true)
  self.card_ledger.lowered = true

  -- Row 2: Shady Clinic Toggles (y = 92, h = 68)
  local tog_box = self:addBevelPanel(10, 92, 536, 68, col_section)
  tog_box.lowered = true

  local tog_hdr = self:addBevelPanel(16, 96, 524, 18, col_header)
  tog_hdr:setLabel("SHADY CLINIC TOGGLES (RISK VS REWARD)", font, "center"):setAutoClip(true)
  tog_hdr.lowered = true

  self.btn_smuggled_p = self:addBevelPanel(16, 118, 258, 36, col_btn_off)
  self.btn_smuggled_p:setLabel({"", ""}, font, "center"):setAutoClip(true)
  self.btn_smuggled = self.btn_smuggled_p:makeButton(0, 0, 258, 36, nil, self.onToggleSmuggled)
  self.btn_smuggled:setTooltip("Toggle Smuggled Surplus Gear: -40% machine cost, 65% starting durability, +5% Ministry Heat per machine.")

  self.btn_drugs_p = self:addBevelPanel(282, 118, 258, 36, col_btn_off)
  self.btn_drugs_p:setLabel({"", ""}, font, "center"):setAutoClip(true)
  self.btn_drugs = self.btn_drugs_p:makeButton(0, 0, 258, 36, nil, self.onToggleCutRate)
  self.btn_drugs:setTooltip("Toggle Cut-Rate Experimental Drugs: +55% cure revenue, 10% chance per cure of side-effect (+4% Heat, -3 Rep).")

  -- Row 3: Underground Operations & Bribes (y = 166, h = 104)
  local ops_box = self:addBevelPanel(10, 166, 536, 104, col_section)
  ops_box.lowered = true

  local ops_hdr = self:addBevelPanel(16, 170, 524, 18, col_header)
  ops_hdr:setLabel("UNDERGROUND OPERATIONS & BRIBES", font, "center"):setAutoClip(true)
  ops_hdr.lowered = true

  self.btn_bribe_p = self:addBevelPanel(16, 192, 258, 34, col_gold)
  self.btn_bribe_p:setLabel({"Bribe VIP - Inspector ($1,200)", "Force Rating 1 & -25% Heat"}, font, "center"):setAutoClip(true)
  self.btn_bribe = self.btn_bribe_p:makeButton(0, 0, 258, 34, nil, self.onBribeVip)
  self.btn_bribe:setTooltip("Pay $1,200 to flip any active VIP to Rating 1 (or lock the next VIP) and cool -25% Ministry Heat.")

  self.btn_launder_p = self:addBevelPanel(282, 192, 258, 34, col_cyan)
  self.btn_launder_p:setLabel({"Launder Records ($850)", "-25% Heat & +20 Clean Rep"}, font, "center"):setAutoClip(true)
  self.btn_launder = self.btn_launder_p:makeButton(0, 0, 258, 34, nil, self.onLaunderRecords)
  self.btn_launder:setTooltip("Pay $850 to scrub -25% Ministry Heat and gain +20 clean Hospital Reputation.")

  self.btn_offbook_p = self:addBevelPanel(16, 230, 258, 34, col_btn)
  self.btn_offbook_p:setLabel({"Off-Book VIP Contract", "+$3,000 Dirty Cash, +15% Heat"}, font, "center"):setAutoClip(true)
  self.btn_offbook = self.btn_offbook_p:makeButton(0, 0, 258, 34, nil, self.onOffBookContract)
  self.btn_offbook:setTooltip("Summon an off-book VIP patient. Cure them for +$3,000 Dirty Cash (+15% Heat on completion).")

  self.btn_sabotage_p = self:addBevelPanel(282, 230, 258, 34, col_danger)
  self.btn_sabotage_p:setLabel({"Sabotage Rival ($1,400)", "-30 Rival Rep & Quack Scoop"}, font, "center"):setAutoClip(true)
  self.btn_sabotage = self.btn_sabotage_p:makeButton(0, 0, 258, 34, nil, self.onSabotageRival)
  self.btn_sabotage:setTooltip("Pay $1,400 to hit a rival hospital with -30 Rep, publish a Daily Quack scoop, and add +10% Heat.")

  -- Row 4: 3 Permanent Syndicate Upgrades (y = 276, h = 86)
  local upg_box = self:addBevelPanel(10, 276, 536, 86, col_section)
  upg_box.lowered = true

  local upg_hdr = self:addBevelPanel(16, 280, 524, 18, col_header)
  upg_hdr:setLabel("PERMANENT SYNDICATE UPGRADES (BUY ONCE PER RUN)", font, "center"):setAutoClip(true)
  upg_hdr.lowered = true

  self.upgrade_panels = {}
  self.upgrade_buttons = {}
  for idx, upg in ipairs(Engine.UPGRADES) do
    local ux = 16 + (idx - 1) * 176
    local uw = 172
    local p = self:addBevelPanel(ux, 302, uw, 54, col_btn)
    p:setLabel({upg.short_name, Engine.formatMoney(upg.cost), upg.effect}, font, "center"):setAutoClip(true)
    local b = p:makeButton(0, 0, uw, 54, nil, self.onBuyUpgrade)
    b.upgrade_id = upg.id
    b:setTooltip(upg.name .. " (" .. Engine.formatMoney(upg.cost) .. "): " .. upg.tooltip)
    self.upgrade_panels[upg.id] = p
    self.upgrade_buttons[upg.id] = b
  end

  -- Footer Strip & Close (y = 368, h = 28)
  self.footer_panel = self:addBevelPanel(10, 368, 398, 28, col_inset)
  self.footer_panel:setLabel("", font, "left"):setAutoClip(true)
  self.footer_panel.lowered = true

  local btn_close_p = self:addBevelPanel(414, 368, 132, 28, col_btn)
  btn_close_p:setLabel("Close (Esc)", font, "center")
  btn_close_p:makeButton(0, 0, 132, 28, nil, self.close)
    :setTooltip("Close Back-Alley Syndicate Panel (Esc or Ctrl+Shift+2)")

  self:setPosition(0.5, 0.5)
  self:refresh()
end

function UISyndicatePanel:refresh()
  if self.closed then return end
  local st = Engine.getState()
  local app = rawget(_G, "TheApp")
  local world = (self.ui and self.ui.app and self.ui.app.world) or (app and app.world)
  local hosp = (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()) or self.hospital

  -- Card 1: Ministry Heat & Raid Status
  local heat_str = Engine.formatHeat(st.heat)
  if st.raid_days_left ~= nil then
    setPanelColor(self.card_heat, col_danger)
    self.card_heat:setLabel({
      string.format("HEAT %s - RAID %dd!", heat_str, st.raid_days_left),
      "Cool under 70% or -$3,500!",
    })
  elseif st.heat >= 60 then
    setPanelColor(self.card_heat, col_warn)
    self.card_heat:setLabel({
      "MINISTRY HEAT: " .. heat_str,
      "Raid triggers at 85%+",
    })
  else
    setPanelColor(self.card_heat, col_ok)
    self.card_heat:setLabel({
      "MINISTRY HEAT: " .. heat_str,
      "Safe (Raid at 85%+)",
    })
  end

  -- Card 2: Reputation & Cash
  local rep = hosp and math.floor(tonumber(hosp.reputation) or 0) or 0
  local cash = hosp and math.floor(tonumber(hosp.balance) or 0) or 0
  local rival_cnt, best_rival = Engine.getRivalSummary(world)
  local rival_line
  if rival_cnt > 0 and best_rival then
    rival_line = string.format("Rivals: %d (Top Rep %d)", rival_cnt, math.floor(tonumber(best_rival.reputation) or 0))
  else
    rival_line = "Cash: " .. Engine.formatMoney(cash)
  end
  self.card_rep:setLabel({
    string.format("Rep: %d  %s", rep, Engine.formatMoney(cash)),
    rival_line,
  })

  -- Card 3: Syndicate Ledger
  self.card_ledger:setLabel({
    "Dirty Cash: " .. Engine.formatMoney(st.dirty_cash_earned or 0),
    string.format("Saved: %s  Raids: %d", Engine.formatMoney((st.smuggled_saved or 0) + (st.wages_saved or 0)), st.raids_suffered or 0),
  })

  -- Shady Toggles
  if st.smuggled_gear then
    setPanelColor(self.btn_smuggled_p, col_warn)
    self.btn_smuggled_p:setLabel({
      "Smuggled Surplus Gear: ON",
      "-40% Machine Cost, 65% HP, +5% Heat",
    })
  else
    setPanelColor(self.btn_smuggled_p, col_btn_off)
    self.btn_smuggled_p:setLabel({
      "Smuggled Surplus Gear: OFF",
      "Click to buy -40% off machines",
    })
  end

  if st.cut_rate_drugs then
    setPanelColor(self.btn_drugs_p, col_warn)
    self.btn_drugs_p:setLabel({
      "Cut-Rate Exp. Drugs: ON",
      "+55% Cure Cash, 10% Risk (+4%H -3R)",
    })
  else
    setPanelColor(self.btn_drugs_p, col_btn_off)
    self.btn_drugs_p:setLabel({
      "Cut-Rate Exp. Drugs: OFF",
      "Click for +55% cure profit",
    })
  end

  -- Operations Buttons
  local can_bribe = (world and world.free_build_mode) or (cash >= Engine.BRIBE_VIP_COST)
  setPanelColor(self.btn_bribe_p, can_bribe and col_gold or col_btn_off)
  if st.next_vip_bribed then
    self.btn_bribe_p:setLabel({
      "Bribe VIP - Inspector ($1,200)",
      "Next VIP Locked! (-25% Heat)",
    })
  else
    self.btn_bribe_p:setLabel({
      "Bribe VIP - Inspector ($1,200)",
      "Rating 1 & -25% Ministry Heat",
    })
  end

  local can_launder = (world and world.free_build_mode) or (cash >= Engine.LAUNDER_COST)
  setPanelColor(self.btn_launder_p, can_launder and col_cyan or col_btn_off)

  if st.offbook_contract then
    setPanelColor(self.btn_offbook_p, col_warn)
    self.btn_offbook_p:setLabel({
      "Off-Book VIP: ACTIVE",
      Engine.safeFontText(st.offbook_contract.disease_name) .. " (+$3,000)",
    })
  else
    setPanelColor(self.btn_offbook_p, col_btn)
    self.btn_offbook_p:setLabel({
      "Off-Book VIP Contract",
      "Secret Patient (+$3,000, +15% Heat)",
    })
  end

  local can_sabotage = (world and world.free_build_mode) or (cash >= Engine.SABOTAGE_COST)
  setPanelColor(self.btn_sabotage_p, can_sabotage and col_danger or col_btn_off)

  -- Permanent Upgrades
  for _, upg in ipairs(Engine.UPGRADES) do
    local p = self.upgrade_panels[upg.id]
    local b = self.upgrade_buttons[upg.id]
    local owned = st.upgrades and st.upgrades[upg.id] == true
    if p and b then
      if owned then
        setPanelColor(p, col_owned)
        p:setLabel({ upg.short_name, "OWNED", upg.effect })
        b:enable(false)
      else
        local can_buy = (world and world.free_build_mode) or (cash >= upg.cost)
        setPanelColor(p, can_buy and col_btn or col_btn_off)
        p:setLabel({ upg.short_name, Engine.formatMoney(upg.cost), upg.effect })
        b:enable(true)
      end
    end
  end

  -- Footer strip
  if st.raid_days_left ~= nil then
    self.footer_panel:setLabel(string.format(
      "  RAID IN %dd! Bribe ($1,200) or Launder ($850)!",
      st.raid_days_left
    ))
  elseif st.offbook_contract then
    self.footer_panel:setLabel(string.format(
      "  VIP Contract: Cure %s (+$3,000, +15%% Heat)",
      Engine.safeFontText(st.offbook_contract.disease_name)
    ))
  elseif st.upgrades and st.upgrades.bribed_dispatchers then
    self.footer_panel:setLabel("  Bribed Dispatchers: -35% Heat gain on shady ops")
  else
    self.footer_panel:setLabel(string.format(
      "  Ops: %d bribed, %d laundered, %d sabotaged, %d VIPs",
      st.vips_bribed or 0, st.records_laundered or 0, st.rivals_sabotaged or 0, st.contracts_completed or 0
    ))
  end
end

function UISyndicatePanel:onToggleSmuggled()
  Engine.toggleSmuggledGear(self.ui)
  self:refresh()
end

function UISyndicatePanel:onToggleCutRate()
  Engine.toggleCutRateDrugs(self.ui)
  self:refresh()
end

function UISyndicatePanel:onBribeVip()
  Engine.bribeVip(self.ui)
  self:refresh()
end

function UISyndicatePanel:onLaunderRecords()
  Engine.launderRecords(self.ui)
  self:refresh()
end

function UISyndicatePanel:onOffBookContract()
  Engine.startOffBookContract(self.ui)
  self:refresh()
end

function UISyndicatePanel:onSabotageRival()
  Engine.sabotageRival(self.ui)
  self:refresh()
end

function UISyndicatePanel:onBuyUpgrade(_, btn)
  if btn and btn.upgrade_id then
    Engine.buyUpgrade(btn.upgrade_id, self.ui)
    self:refresh()
  end
end

return UISyndicatePanel
