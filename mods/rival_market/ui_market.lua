-- Rival Hospitals & Medical Market: Native UIResizable Dialog (Ctrl+Shift+M + Mods menu)
-- Dimensions: 580x420 logical pixels (crisp at ui_scale = 1, 2, 3 on 4K).
-- 100% strict.lua, persistance.lua (mod_transient = true, zero closures), and Font01V-safe ASCII.

local Rivals = ModLoader.requireModFile("rival_market", "rivals.lua")
local Contracts = ModLoader.requireModFile("rival_market", "contracts.lua")

-- Palette harmonized with ModLoader.THEME (with clean fallback if ModLoader.THEME is nil)
local T = (ModLoader and type(ModLoader.THEME) == "table") and ModLoader.THEME or {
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

local col_bg = T.bg
local col_header = T.header
local col_subhdr = T.panel
local col_panel = T.inset
local col_row = T.row
local col_row_alt = T.row_alt
local col_player_row = T.accent
local col_shadow = { red = 96, green = 88, blue = 138 }

local col_tab = T.panel
local col_tab_active = T.accent

local col_btn = T.btn
local col_ok = T.btn_primary
local col_warn = T.warn
local col_crit = T.danger
local col_purple = { red = 132, green = 96, blue = 172 }
local col_cyan = { red = 68, green = 146, blue = 160 }
local col_neutral = T.neutral

local LIST_ROWS = 9
local LIST_ROW_H = 26
local LIST_ROW_STEP = 29

local TABS = {
  { id = "rivals",    label = "Rivals",    tooltip = "Live leaderboard, cure patents, research boosts, and specialist headhunting" },
  { id = "diplomacy", label = "Diplomacy", tooltip = "Sign Medical Alliances (+15% royalties, no poaching) or run Counter-PR campaigns" },
  { id = "contracts", label = "Contracts", tooltip = "Active timed contracts and available rival offers" },
  { id = "log",       label = "Log",       tooltip = "Timestamped history of royalties, contracts, headhunts, and poaching events" },
}

local function setPanelColor(panel, col)
  if not panel or not col then return end
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video and app.video.mapRGB then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

local function badgeColorForTag(tag)
  if tag == "ROYALTY" or tag == "PATENT" or tag == "ALLY" then return col_warn end
  if tag == "TRIAL" or tag == "ACTIVE" then return col_ok end
  if tag == "TV CREW" then return col_purple end
  if tag == "OVERFLOW" then return col_cyan end
  if tag == "AUCTION" or tag == "RESEARCH" then return col_btn end
  if tag == "POACH" or tag == "SCOOP" then return col_crit end
  if tag == "HEADHUNT" then return col_cyan end
  if tag == "CONTRACT" then return col_ok end
  return col_neutral
end

class "UIRivalMarket" (UIResizable)

---@type UIRivalMarket
local UIRivalMarket = _G["UIRivalMarket"]

function UIRivalMarket:UIRivalMarket(ui, initial_tab)
  self:UIResizable(ui, 580, 420, col_bg)

  self.ui = ui
  self.hospital = ui.hospital
  self.mod_transient = true
  self.modal_class = "rival_market_dialog"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  self.active_tab = initial_tab or "rivals"
  self.refresh_tick = 0
  self.contract_items = {}
  self.log_items = {}

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.market_font = font

  -- Header Bar (y = 8, h = 22)
  local hdr = self:addBevelPanel(10, 8, 372, 22, col_header)
  hdr:setLabel("RIVAL HOSPITALS & MEDICAL MARKET", font, "center"):setAutoClip(true)
  hdr.lowered = true

  local btn_gaz_p = self:addBevelPanel(386, 8, 72, 22, col_warn)
  btn_gaz_p:setLabel("Gazette", font, "center")
  btn_gaz_p:makeButton(0, 0, 72, 22, nil, self.onOpenGazette)
    :setTooltip("Read The Daily Quack hospital newspaper (Ctrl+Shift+N)")

  local btn_ref_p = self:addBevelPanel(462, 8, 74, 22, col_btn)
  btn_ref_p:setLabel("Refresh", font, "center")
  btn_ref_p:makeButton(0, 0, 74, 22, nil, self.onRefreshClick)
    :setTooltip("Refresh market leaderboard, offers, and live counters")

  local btn_x_p = self:addBevelPanel(542, 8, 28, 22, T.close_btn)
  btn_x_p:setLabel("X", font, "center")
  btn_x_p:makeButton(0, 0, 28, 22, nil, self.close)
    :setTooltip("Close Rival Market (Esc)")

  -- Tab Bar (y = 34, h = 22, 4 crisp tabs across 10..570)
  self.tab_panels = {}
  self.tab_buttons = {}
  for idx, tab in ipairs(TABS) do
    local tx = 10 + (idx - 1) * 141
    local tw = (idx == #TABS) and 137 or 136
    local panel = self:addBevelPanel(tx, 34, tw, 22, col_tab)
    panel:setLabel(tab.label, font, "center"):setAutoClip(true)
    local btn = panel:makeButton(0, 0, tw, 22, nil, self.onTabClick):setTooltip(tab.tooltip)
    btn.tab_id = tab.id
    self.tab_panels[tab.id] = panel
    self.tab_buttons[tab.id] = btn
  end

  -- Top Summary Strip (y = 60, h = 22)
  self.summary_panel = self:addBevelPanel(10, 60, 446, 22, col_panel)
  self.summary_panel:setLabel("", font, "left"):setAutoClip(true)
  self.summary_panel.lowered = true

  self.summary_action_panel = self:addBevelPanel(462, 60, 108, 22, col_btn)
  self.summary_action_panel:setLabel("New Offers", font, "center"):setAutoClip(true)
  self.summary_action_btn = self.summary_action_panel:makeButton(0, 0, 108, 22, nil, self.onSummaryActionClick)

  -- Build all 4 tab views cleanly
  self.rivals_widgets = {}
  self.poach_widgets = {}
  self.diplo_widgets = {}
  self.contract_widgets = {}
  self.log_widgets = {}

  self:buildRivalsView(font)
  self:buildDiplomacyView(font)
  self:buildContractsView(font)
  self:buildLogView(font)

  -- Footer Hint Strip (y = 362, h = 20)
  self.footer_panel = self:addBevelPanel(10, 362, 560, 20, col_panel)
  self.footer_panel:setLabel("", font, "center"):setAutoClip(true)
  self.footer_panel.lowered = true

  -- Bottom Status & Close Bar (y = 386, h = 24)
  self.status_panel = self:addBevelPanel(10, 386, 426, 24, col_header)
  self.status_panel:setLabel("", font, "left"):setAutoClip(true)
  self.status_panel.lowered = true

  local btn_close_p = self:addBevelPanel(442, 386, 128, 24, col_btn)
  btn_close_p:setLabel("Close (Esc)", font, "center")
  btn_close_p:makeButton(0, 0, 128, 24, nil, self.close)
    :setTooltip("Close Rival Hospitals & Medical Market")

  self:setDefaultPosition(0.5, 0.5)
  self:selectTab(self.active_tab)
end

--------------------------------------------------------------------------------
-- Widget Builders
--------------------------------------------------------------------------------

function UIRivalMarket:trackWidget(bucket, panel, btn)
  bucket[#bucket + 1] = { panel = panel, btn = btn }
  return panel, btn
end

function UIRivalMarket:buildRivalsView(font)
  local rw = self.rivals_widgets

  -- Leaderboard Header Row (y = 86, h = 18)
  local cols = {
    { x = 10,  w = 40,  label = "Rank",     align = "center" },
    { x = 52,  w = 196, label = "Hospital", align = "left" },
    { x = 250, w = 64,  label = "Rep",      align = "center" },
    { x = 316, w = 104, label = "Cash",     align = "center" },
    { x = 422, w = 72,  label = "Cured",    align = "center" },
    { x = 496, w = 74,  label = "Patents",  align = "center" },
  }
  for _, c in ipairs(cols) do
    local p = self:addBevelPanel(c.x, 86, c.w, 18, col_subhdr)
    p:setLabel(c.label, font, c.align):setAutoClip(true)
    p.lowered = true
    self:trackWidget(rw, p)
  end

  -- 4 Leaderboard Data Rows (y = 106, 128, 150, 172, h = 20)
  self.lb_rows = {}
  for i = 1, 4 do
    local ry = 106 + (i - 1) * 22
    local base_col = (i % 2 == 1) and col_row or col_row_alt
    local r = {}
    local fields = { "rank", "name", "rep", "cash", "cured", "patents" }
    for ci, c in ipairs(cols) do
      local p = self:addBevelPanel(c.x, ry, c.w, 20, base_col)
      p:setLabel("", font, c.align):setAutoClip(true)
      r[fields[ci]] = p
      self:trackWidget(rw, p)
    end
    self.lb_rows[i] = r
  end

  -- Row A: Cure Patent Licensing (y = 196, h = 22)
  self.patent_info_panel = self:addBevelPanel(10, 196, 368, 22, col_panel)
  self.patent_info_panel:setLabel("", font, "left"):setAutoClip(true)
  self.patent_info_panel.lowered = true
  self:trackWidget(rw, self.patent_info_panel)

  self.btn_patent_next_p = self:addBevelPanel(382, 196, 58, 22, col_btn)
  self.btn_patent_next_p:setLabel("Next", font, "center")
  self.btn_patent_next = self.btn_patent_next_p:makeButton(0, 0, 58, 22, nil, self.onCyclePatent)
    :setTooltip("Cycle through your researched cures eligible for patent licensing")
  self:trackWidget(rw, self.btn_patent_next_p, self.btn_patent_next)

  self.btn_patent_lic_p = self:addBevelPanel(444, 196, 126, 22, col_ok)
  self.btn_patent_lic_p:setLabel("License Cure", font, "center")
  self.btn_patent_lic = self.btn_patent_lic_p:makeButton(0, 0, 126, 22, nil, self.onLicensePatent)
    :setTooltip("License this researched cure to a rival for a signing fee plus monthly passive royalties")
  self:trackWidget(rw, self.btn_patent_lic_p, self.btn_patent_lic)

  -- Row B: Apex Research Boost (y = 222, h = 22)
  self.boost_info_panel = self:addBevelPanel(10, 222, 430, 22, col_panel)
  self.boost_info_panel:setLabel("", font, "left"):setAutoClip(true)
  self.boost_info_panel.lowered = true
  self:trackWidget(rw, self.boost_info_panel)

  self.btn_boost_p = self:addBevelPanel(444, 222, 126, 22, col_purple)
  self.btn_boost_p:setLabel("Buy ($3,500)", font, "center")
  self.btn_boost = self.btn_boost_p:makeButton(0, 0, 126, 22, nil, self.onBuyResearchBoost)
    :setTooltip("Pay $3,500 to Apex Research for an instant burst of points into active research")
  self:trackWidget(rw, self.btn_boost_p, self.btn_boost)

  -- Headhunting / Poaching Section Header (y = 248, h = 18)
  self.headhunt_hdr = self:addBevelPanel(10, 248, 560, 18, col_subhdr)
  self.headhunt_hdr:setLabel("HEADHUNTING - RECRUITABLE RIVAL SPECIALISTS", font, "center"):setAutoClip(true)
  self.headhunt_hdr.lowered = true
  self:trackWidget(rw, self.headhunt_hdr)

  -- Poaching Alert Row (overlays slot 1 at y = 268 when a rival is poaching your consultant)
  local pw = self.poach_widgets
  self.poach_info_panel = self:addBevelPanel(10, 268, 366, 22, col_warn)
  self.poach_info_panel:setLabel("", font, "left"):setAutoClip(true)
  self:trackWidget(pw, self.poach_info_panel)

  self.poach_pay_p = self:addBevelPanel(380, 268, 96, 22, col_ok)
  self.poach_pay_p:setLabel("Pay Bonus", font, "center")
  self.poach_pay_btn = self.poach_pay_p:makeButton(0, 0, 96, 22, nil, self.onPoachPayBonus)
    :setTooltip("Pay retention bonus to keep your Consultant and boost happiness")
  self:trackWidget(pw, self.poach_pay_p, self.poach_pay_btn)

  self.poach_letgo_p = self:addBevelPanel(480, 268, 90, 22, col_crit)
  self.poach_letgo_p:setLabel("Let Go", font, "center")
  self.poach_letgo_btn = self.poach_letgo_p:makeButton(0, 0, 90, 22, nil, self.onPoachLetGo)
    :setTooltip("Allow your Consultant to resign and join the rival hospital")
  self:trackWidget(pw, self.poach_letgo_p, self.poach_letgo_btn)

  -- 3 Headhunt Specialist Rows (y = 268, 292, 316, h = 22)
  self.headhunt_rows = {}
  for i = 1, 3 do
    local hy = 268 + (i - 1) * 24
    local base_col = (i % 2 == 1) and col_row or col_row_alt
    local info_p = self:addBevelPanel(10, hy, 448, 22, base_col)
    info_p:setLabel("", font, "left"):setAutoClip(true)

    local hire_p = self:addBevelPanel(462, hy, 108, 22, col_cyan)
    hire_p:setLabel("Hire", font, "center")
    local hire_btn = hire_p:makeButton(0, 0, 108, 22, nil, self.onHireCandidate)
    hire_btn.slot_index = i

    self.headhunt_rows[i] = {
      info_panel = info_p,
      hire_panel = hire_p,
      hire_btn = hire_btn,
    }
    self:trackWidget(rw, info_p)
    self:trackWidget(rw, hire_p, hire_btn)
  end

  -- Active Patents Strip (y = 340, h = 18)
  self.active_patents_panel = self:addBevelPanel(10, 340, 560, 18, col_panel)
  self.active_patents_panel:setLabel("", font, "left"):setAutoClip(true)
  self.active_patents_panel.lowered = true
  self:trackWidget(rw, self.active_patents_panel)
end

function UIRivalMarket:buildDiplomacyView(font)
  local dw = self.diplo_widgets

  -- 3 Rival Diplomacy Cards (y = 88, 162, 236, each 68px tall)
  self.diplo_cards = {}
  for i = 1, 3 do
    local cy = 88 + (i - 1) * 74
    local box = self:addBevelPanel(10, cy, 560, 68, (i % 2 == 1) and col_row or col_row_alt)
    box.lowered = true
    self:trackWidget(dw, box)

    local hdr_p = self:addBevelPanel(16, cy + 6, 304, 22, col_subhdr)
    hdr_p:setLabel("", font, "left"):setAutoClip(true)
    hdr_p.lowered = true
    self:trackWidget(dw, hdr_p)

    local stat_p = self:addBevelPanel(16, cy + 34, 304, 26, col_panel)
    stat_p:setLabel("", font, "left"):setAutoClip(true)
    stat_p.lowered = true
    self:trackWidget(dw, stat_p)

    local ally_p = self:addBevelPanel(326, cy + 14, 116, 40, col_ok)
    ally_p:setLabel("Ally ($1,500)", font, "center")
    local ally_btn = ally_p:makeButton(0, 0, 116, 40, nil, self.onFormAlliance)
    ally_btn.slot_index = i
    self:trackWidget(dw, ally_p, ally_btn)

    local pr_p = self:addBevelPanel(448, cy + 14, 116, 40, col_crit)
    pr_p:setLabel("PR ($800)", font, "center")
    local pr_btn = pr_p:makeButton(0, 0, 116, 40, nil, self.onLaunchCounterPR)
    pr_btn.slot_index = i
    self:trackWidget(dw, pr_p, pr_btn)

    self.diplo_cards[i] = {
      hdr_panel = hdr_p,
      stat_panel = stat_p,
      ally_panel = ally_p,
      ally_btn = ally_btn,
      pr_panel = pr_p,
      pr_btn = pr_btn,
    }
  end

  -- Bottom Gazette Press Banner inside Diplomacy tab (y = 314, h = 40)
  local gaz_banner = self:addBevelPanel(10, 314, 372, 40, col_panel)
  gaz_banner:setLabel("The Daily Quack: Press scoops, gossip & records", font, "left"):setAutoClip(true)
  gaz_banner.lowered = true
  self:trackWidget(dw, gaz_banner)

  local gaz_open_p = self:addBevelPanel(388, 314, 182, 40, col_warn)
  gaz_open_p:setLabel("Read Daily Quack", font, "center"):setAutoClip(true)
  local gaz_open_btn = gaz_open_p:makeButton(0, 0, 182, 40, nil, self.onOpenGazette)
    :setTooltip("Open The Daily Quack 1997 hospital newspaper (Ctrl+Shift+N)")
  self:trackWidget(dw, gaz_open_p, gaz_open_btn)
end

function UIRivalMarket:buildContractsView(font)
  local cw = self.contract_widgets
  self.contract_rows = {}
  for i = 1, LIST_ROWS do
    local ry = 88 + (i - 1) * LIST_ROW_STEP
    local base_col = (i % 2 == 1) and col_row or col_row_alt

    local badge_p = self:addBevelPanel(10, ry, 68, LIST_ROW_H, col_neutral)
    badge_p:setLabel("", font, "center"):setAutoClip(true)
    badge_p.lowered = true

    local main_p = self:addBevelPanel(82, ry, 338, LIST_ROW_H, base_col)
    main_p:setLabel("", font, "left"):setAutoClip(true)

    local btn1_p = self:addBevelPanel(424, ry, 60, LIST_ROW_H, col_ok)
    btn1_p:setLabel("", font, "center"):setAutoClip(true)
    local btn1 = btn1_p:makeButton(0, 0, 60, LIST_ROW_H, nil, self.onContractBtn1)
    btn1.row_index = i

    local btn2_p = self:addBevelPanel(488, ry, 58, LIST_ROW_H, col_crit)
    btn2_p:setLabel("", font, "center"):setAutoClip(true)
    local btn2 = btn2_p:makeButton(0, 0, 58, LIST_ROW_H, nil, self.onContractBtn2)
    btn2.row_index = i

    self.contract_rows[i] = {
      badge_panel = badge_p,
      main_panel = main_p,
      btn1_panel = btn1_p,
      btn1 = btn1,
      btn2_panel = btn2_p,
      btn2 = btn2,
      base_col = base_col,
    }
    self:trackWidget(cw, badge_p)
    self:trackWidget(cw, main_p)
    self:trackWidget(cw, btn1_p, btn1)
    self:trackWidget(cw, btn2_p, btn2)
  end

  self.contracts_sb_base = self:addColourPanel(550, 88, 20, LIST_ROW_STEP * LIST_ROWS - 3,
    col_shadow.red, col_shadow.green, col_shadow.blue)
  self.contracts_sb = self.contracts_sb_base:makeScrollbar(
    col_header, UIRivalMarket.onStaticScroll, 1, 1, LIST_ROWS, 1
  )
  self:trackWidget(cw, self.contracts_sb_base)
end

function UIRivalMarket:buildLogView(font)
  local lw = self.log_widgets
  self.log_rows = {}
  for i = 1, LIST_ROWS do
    local ry = 88 + (i - 1) * LIST_ROW_STEP
    local base_col = (i % 2 == 1) and col_row or col_row_alt

    local stamp_p = self:addBevelPanel(10, ry, 78, LIST_ROW_H, col_subhdr)
    stamp_p:setLabel("", font, "center"):setAutoClip(true)
    stamp_p.lowered = true

    local tag_p = self:addBevelPanel(92, ry, 74, LIST_ROW_H, col_neutral)
    tag_p:setLabel("", font, "center"):setAutoClip(true)
    tag_p.lowered = true

    local text_p = self:addBevelPanel(170, ry, 376, LIST_ROW_H, base_col)
    text_p:setLabel("", font, "left"):setAutoClip(true)

    self.log_rows[i] = {
      stamp_panel = stamp_p,
      tag_panel = tag_p,
      text_panel = text_p,
      base_col = base_col,
    }
    self:trackWidget(lw, stamp_p)
    self:trackWidget(lw, tag_p)
    self:trackWidget(lw, text_p)
  end

  self.log_sb_base = self:addColourPanel(550, 88, 20, LIST_ROW_STEP * LIST_ROWS - 3,
    col_shadow.red, col_shadow.green, col_shadow.blue)
  self.log_sb = self.log_sb_base:makeScrollbar(
    col_header, UIRivalMarket.onStaticScroll, 1, 1, LIST_ROWS, 1
  )
  self:trackWidget(lw, self.log_sb_base)
end

--------------------------------------------------------------------------------
-- Static Scrollbar Callback & Mouse Wheel (Zero Closures)
--------------------------------------------------------------------------------

function UIRivalMarket.onStaticScroll()
  local app = rawget(_G, "TheApp")
  local ui = app and app.ui
  if not ui or not ui.getWindow then return end
  local win = ui:getWindow(UIRivalMarket)
  if win and not win.closed then
    if win.active_tab == "contracts" then
      win:renderContractRows()
    elseif win.active_tab == "log" then
      win:renderLogRows()
    end
  end
end

function UIRivalMarket:onMouseWheel(x, y)
  if self:hitTest(self.cursor_x, self.cursor_y) then
    local sb = nil
    if self.active_tab == "contracts" then
      sb = self.contracts_sb
    elseif self.active_tab == "log" then
      sb = self.log_sb
    end
    if sb then
      local max_top = math.max(1, sb.max_value - sb.page_size + 1)
      local new_val = sb.value + (y > 0 and -1 or 1)
      if new_val < 1 then new_val = 1 end
      if new_val > max_top then new_val = max_top end
      if new_val ~= sb.value then
        sb:setRange(1, sb.max_value, sb.page_size, new_val)
        if self.active_tab == "contracts" then
          self:renderContractRows()
        else
          self:renderLogRows()
        end
        return true
      end
    end
  end
  return UIResizable.onMouseWheel(self, x, y)
end

--------------------------------------------------------------------------------
-- Tab Switching & Rendering
--------------------------------------------------------------------------------

local function setBucketVisible(bucket, vis)
  for _, w in ipairs(bucket) do
    if w.panel then w.panel:setVisible(vis) end
    if w.btn then w.btn:enable(vis) end
  end
end

local function setScrollbarVisible(sb, base_panel, vis)
  if base_panel then
    base_panel:setVisible(vis)
  end
  if sb then
    sb.visible = vis
    sb.enabled = vis
    if sb.slider and sb.slider.setVisible then
      sb.slider:setVisible(vis)
    elseif sb.slider then
      sb.slider.visible = vis
    end
  end
end

function UIRivalMarket:selectTab(tab_id)
  self.active_tab = tab_id or "rivals"
  for _, tab in ipairs(TABS) do
    local p = self.tab_panels[tab.id]
    if p then
      setPanelColor(p, (tab.id == self.active_tab) and col_tab_active or col_tab)
    end
  end

  setBucketVisible(self.rivals_widgets, self.active_tab == "rivals")
  setBucketVisible(self.poach_widgets, false)
  setBucketVisible(self.diplo_widgets, self.active_tab == "diplomacy")
  setBucketVisible(self.contract_widgets, self.active_tab == "contracts")
  setBucketVisible(self.log_widgets, self.active_tab == "log")

  setScrollbarVisible(self.contracts_sb, self.contracts_sb_base, self.active_tab == "contracts")
  setScrollbarVisible(self.log_sb, self.log_sb_base, self.active_tab == "log")

  self:refresh()
end

function UIRivalMarket:refresh()
  if self.closed then return end
  local app = rawget(_G, "TheApp")
  local world = (self.ui and self.ui.app and self.ui.app.world) or (app and app.world)
  local hosp = self.hospital or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
  if not world or not hosp then return end
  self.hospital = hosp

  local st = Rivals.getState(world)

  -- Dynamic tab counts (compact for 136px tabs)
  local offer_n = #st.offers + #st.active_contracts
  self.tab_panels["contracts"]:setLabel(string.format("Contracts (%d)", offer_n))
  self.tab_panels["log"]:setLabel(string.format("Log (%d)", #st.market_log))

  -- Bottom status bar (compact so Cash + Rep + Patents + Royalties never clip at 4K)
  local royalties = Rivals.getTotalMonthlyRoyalties()
  self.status_panel:setLabel(string.format(
    "Cash: %s - Rep: %d - Patents: %d (+%s per mo)",
    Rivals.formatCash(hosp.balance or 0),
    math.floor(hosp.reputation or 0),
    #st.patents,
    Rivals.formatCash(royalties)
  ))

  if self.active_tab == "rivals" then
    self:renderRivalsTab(world, hosp, st)
  elseif self.active_tab == "diplomacy" then
    self:renderDiplomacyTab(world, hosp, st)
  elseif self.active_tab == "contracts" then
    self:renderContractsTab(world, hosp, st)
  else
    self:renderLogTab(world, hosp, st)
  end
end

function UIRivalMarket:renderRivalsTab(world, hosp, st)
  local rank, total_h = Rivals.getPlayerRank(world)
  local royalties = Rivals.getTotalMonthlyRoyalties()
  self.summary_panel:setLabel(string.format(
    "Rank %d of %d - Royalties: +%s per mo - Earned: %s",
    rank, total_h, Rivals.formatCash(royalties), Rivals.formatCash(st.total_royalties_earned)
  ))
  self.summary_action_panel:setVisible(true)
  setPanelColor(self.summary_action_panel, col_btn)
  self.summary_action_panel:setLabel("Scout Staff")
  self.summary_action_btn:enable(true)
  self.summary_action_btn:setTooltip("Scout a fresh batch of 3 rival specialist candidates")

  -- 1. Leaderboard (4 rows)
  local rows = Rivals.getLeaderboard(world)
  for i = 1, 4 do
    local ui_row = self.lb_rows[i]
    local data = rows[i]
    if ui_row and data then
      local rcol = data.is_player and col_player_row or ((i % 2 == 1) and col_row or col_row_alt)
      setPanelColor(ui_row.rank, rcol)
      setPanelColor(ui_row.name, rcol)
      setPanelColor(ui_row.rep, rcol)
      setPanelColor(ui_row.cash, rcol)
      setPanelColor(ui_row.cured, rcol)
      setPanelColor(ui_row.patents, rcol)

      ui_row.rank:setLabel(tostring(data.rank))
      ui_row.name:setLabel(data.display_name or data.name)
      ui_row.rep:setLabel(tostring(data.reputation))
      ui_row.cash:setLabel(Rivals.formatCash(data.cash))
      ui_row.cured:setLabel(tostring(data.cured))
      ui_row.patents:setLabel(tostring(data.patents))

      if data.style and data.style ~= "" then
        ui_row.name:setTooltip(data.name .. " - " .. data.style)
      else
        ui_row.name:setTooltip("Your Hospital - compete on Reputation, Cures, Cash, and Patents")
      end
    end
  end

  -- 2. Cure Patent Licensing Row
  local candidates = Rivals.getLicensableCures(hosp)
  if #st.patents >= Rivals.MAX_ACTIVE_PATENTS then
    self.patent_info_panel:setLabel(string.format(
      "Patents FULL (%d of %d) - +%s per mo",
      #st.patents, Rivals.MAX_ACTIVE_PATENTS, Rivals.formatCash(royalties)
    ))
    self.btn_patent_next:enable(false)
    self.btn_patent_lic:enable(false)
    setPanelColor(self.btn_patent_lic_p, col_neutral)
    self.btn_patent_lic_p:setLabel("Cap Reached")
  elseif #candidates == 0 then
    self.patent_info_panel:setLabel("Cure Patent: Discover new diseases in GP to license")
    self.btn_patent_next:enable(false)
    self.btn_patent_lic:enable(false)
    setPanelColor(self.btn_patent_lic_p, col_neutral)
    self.btn_patent_lic_p:setLabel("No Cures")
  else
    if st.selected_patent_idx > #candidates or st.selected_patent_idx < 1 then
      st.selected_patent_idx = 1
    end
    local cand = candidates[st.selected_patent_idx]
    self.patent_info_panel:setLabel(string.format(
      "Patent (%d of %d): %s %d%% (+%s)",
      st.selected_patent_idx, #candidates, cand.disease_name, cand.effectiveness, Rivals.formatCash(cand.royalty)
    ))
    self.patent_info_panel:setTooltip(string.format(
      "%s (%d%% cure effectiveness) pays +%s per month in royalties. Higher effectiveness increases royalties!",
      cand.disease_name, cand.effectiveness, Rivals.formatCash(cand.royalty)
    ))
    self.btn_patent_next:enable(#candidates > 1)
    self.btn_patent_lic:enable(true)
    setPanelColor(self.btn_patent_lic_p, col_ok)
    self.btn_patent_lic_p:setLabel("License Cure")
  end

  -- 3. Research Powerhouse Grant Boost Row
  local has_rsch = Rivals.hasActiveResearch(hosp)
  local can_afford_boost = world.free_build_mode or ((hosp.balance or 0) >= Rivals.APEX_BOOST_COST)
  local r_partner = Rivals.getResearchPartnerName()
  if has_rsch then
    self.boost_info_panel:setLabel(string.format("%s Grant: Instant boost into active tech", r_partner))
    self.boost_info_panel:setTooltip(string.format(
      "Pay %s to %s for an instant surge of research points across active categories.",
      Rivals.formatCash(Rivals.APEX_BOOST_COST), r_partner
    ))
    self.btn_boost:enable(can_afford_boost)
    setPanelColor(self.btn_boost_p, can_afford_boost and col_purple or col_neutral)
    self.btn_boost_p:setLabel(string.format("Buy (%s)", Rivals.formatCash(Rivals.APEX_BOOST_COST)))
  else
    self.boost_info_panel:setLabel(string.format("%s Grant: All level research is complete", r_partner))
    self.btn_boost:enable(false)
    setPanelColor(self.btn_boost_p, col_neutral)
    self.btn_boost_p:setLabel("Maxed Out")
  end

  -- 4. Headhunting & Poaching Alert Section (auto-clears if targeted consultant left)
  local bid = Rivals.validatePoachingBid(hosp, world)
  if bid then
    setPanelColor(self.headhunt_hdr, col_crit)
    self.headhunt_hdr:setLabel(string.format(
      "POACHING ALERT - %s BIDDING FOR %s (%dd LEFT)",
      bid.rival_name:upper(), bid.staff_name:upper(), bid.days_left
    ))
    setBucketVisible(self.poach_widgets, true)
    self.poach_info_panel:setLabel(string.format(
      "Keep %s? Pay %s or Let Go (%dd)",
      bid.staff_name, Rivals.formatCash(bid.bonus), bid.days_left
    ))
    self.poach_pay_p:setLabel("Pay " .. Rivals.formatCash(bid.bonus))
    local can_pay = world.free_build_mode or ((hosp.balance or 0) >= bid.bonus)
    self.poach_pay_btn:enable(can_pay)
    setPanelColor(self.poach_pay_p, can_pay and col_ok or col_neutral)

    -- Hide headhunt slot 1 (occupied by poaching banner); show slots 2 & 3
    self.headhunt_rows[1].info_panel:setVisible(false)
    self.headhunt_rows[1].hire_panel:setVisible(false)
    self.headhunt_rows[1].hire_btn:enable(false)

    for slot = 2, 3 do
      local cand = st.headhunt_pool[slot - 1]
      self:renderHeadhuntSlot(slot, cand, world, hosp)
    end
  else
    setPanelColor(self.headhunt_hdr, col_subhdr)
    self.headhunt_hdr:setLabel("HEADHUNTING - RECRUITABLE RIVAL SPECIALISTS")
    setBucketVisible(self.poach_widgets, false)
    for slot = 1, 3 do
      self:renderHeadhuntSlot(slot, st.headhunt_pool[slot], world, hosp)
    end
  end

  -- 5. Active Patents Summary Strip (never truncates even with 6 active patents)
  if #st.patents == 0 then
    self.active_patents_panel:setLabel("Active Patents: None yet - license a cure above for monthly income!")
    self.active_patents_panel:setTooltip("Licensed cures pay automatic royalties every month.")
  else
    local names = {}
    for _, p in ipairs(st.patents) do
      names[#names + 1] = string.format("%s (+$%d)", p.disease_name, p.royalty)
    end
    local full_list = "Active Patents: " .. table.concat(names, ", ")
    self.active_patents_panel:setTooltip(full_list)
    if #full_list <= 68 then
      self.active_patents_panel:setLabel(full_list)
    else
      self.active_patents_panel:setLabel(string.format(
        "Active Patents (%d of %d): +%s per mo - Hover to list all",
        #st.patents, Rivals.MAX_ACTIVE_PATENTS, Rivals.formatCash(royalties)
      ))
    end
  end

  self.footer_panel:setLabel("Rivals evolve monthly. License cures for royalties or headhunt staff!")
end

function UIRivalMarket:renderHeadhuntSlot(slot, cand, world, hosp)
  local row = self.headhunt_rows[slot]
  if not row then return end
  if not cand then
    row.info_panel:setVisible(true)
    row.hire_panel:setVisible(true)
    row.info_panel:setLabel("No candidate in slot - click Scout Staff to refresh")
    row.hire_panel:setLabel("--")
    setPanelColor(row.hire_panel, col_neutral)
    row.hire_btn:enable(false)
    row.hire_btn.cand_id = nil
    return
  end

  row.info_panel:setVisible(true)
  row.hire_panel:setVisible(true)
  local pct = math.floor((cand.skill or 0.8) * 100 + 0.5)
  -- Buyout price is shown right on the Hire button, keeping the row text crisp and never clipped
  row.info_panel:setLabel(string.format(
    "%s - %s (%d%%) - From %s",
    cand.name, cand.quals_label, pct, cand.rival_name
  ))
  row.info_panel:setTooltip(string.format(
    "Headhunt %s (%s, %d%% skill) from %s. Buyout: %s plus first month salary.",
    cand.name, cand.quals_label, pct, cand.rival_name, Rivals.formatCash(cand.buyout)
  ))

  local est_total = cand.buyout + Rivals.estimateCandidateWage(cand, world)
  local can_afford = world.free_build_mode or ((hosp.balance or 0) >= est_total)
  row.hire_panel:setLabel("Hire " .. Rivals.formatCash(cand.buyout))
  setPanelColor(row.hire_panel, can_afford and col_cyan or col_neutral)
  row.hire_btn:enable(can_afford)
  row.hire_btn.cand_id = cand.id
  row.hire_btn:setTooltip("Pay buyout fee plus first salary and spawn specialist into your corridor")
end

function UIRivalMarket:renderDiplomacyTab(world, hosp, st)
  local allied_n = Rivals.getAlliedCount()
  self.summary_panel:setLabel(string.format(
    "Alliances: %d of 3 - Allied Royalties +15%% - Zero Poaching", allied_n
  ))
  self.summary_action_panel:setVisible(true)
  setPanelColor(self.summary_action_panel, col_warn)
  self.summary_action_panel:setLabel("Open Gazette")
  self.summary_action_btn:enable(true)
  self.summary_action_btn:setTooltip("Read The Daily Quack hospital newspaper (Ctrl+Shift+N)")

  local cur_month = Rivals.getDateTuple(world)
  local can_ally_cash = world.free_build_mode or ((hosp.balance or 0) >= Rivals.ALLIANCE_COST)
  local can_pr_cash = world.free_build_mode or ((hosp.balance or 0) >= Rivals.COUNTER_PR_COST)

  for i = 1, 3 do
    local card = self.diplo_cards[i]
    local rv = st.rivals and st.rivals[i]
    if card and rv then
      local diplo = Rivals.getDiplomacy(rv.id)
      local status_str = diplo.allied and "ALLIED" or "RIVAL"
      card.hdr_panel:setLabel(string.format("%s - %s (%s)", rv.name, rv.short_tag or "Rival", status_str))
      setPanelColor(card.hdr_panel, diplo.allied and col_player_row or col_subhdr)

      if diplo.allied then
        card.stat_panel:setLabel(string.format("Rep %d - Allied: +15%% royalties & trials", rv.reputation))
      else
        card.stat_panel:setLabel(string.format("Rep %d - Cash %s - Cured %d", rv.reputation, Rivals.formatCash(rv.cash), rv.cured))
      end

      if diplo.allied then
        card.ally_panel:setLabel("ALLIED")
        setPanelColor(card.ally_panel, col_player_row)
        card.ally_btn:enable(false)
        card.ally_btn:setTooltip(rv.name .. " is allied: +15% patent royalties, +15% trials, and zero Consultant poaching.")
      else
        card.ally_panel:setLabel("Ally (" .. Rivals.formatCash(Rivals.ALLIANCE_COST) .. ")")
        setPanelColor(card.ally_panel, can_ally_cash and col_ok or col_neutral)
        card.ally_btn:enable(can_ally_cash)
        card.ally_btn:setTooltip("Pay $1,500 to form a Medical Alliance: +15% royalties, +15% trials, and stops poaching!")
      end

      local pr_cooldown = (diplo.last_pr_month == cur_month and cur_month > 0)
      if pr_cooldown then
        card.pr_panel:setLabel("PR Used")
        setPanelColor(card.pr_panel, col_neutral)
        card.pr_btn:enable(false)
        card.pr_btn:setTooltip("Already published a Counter-PR scoop against " .. rv.name .. " this month.")
      else
        card.pr_panel:setLabel("PR (" .. Rivals.formatCash(Rivals.COUNTER_PR_COST) .. ")")
        setPanelColor(card.pr_panel, can_pr_cash and col_crit or col_neutral)
        card.pr_btn:enable(can_pr_cash)
        card.pr_btn:setTooltip("Pay $800 for +25 Rep, -15 rival Rep, and a spicy scoop in The Daily Quack!")
      end
    end
  end

  self.footer_panel:setLabel("Form Medical Alliances for +15% royalties or launch Counter-PR scoops!")
end

function UIRivalMarket:renderContractsTab(world, hosp, st)
  self.summary_panel:setLabel(string.format(
    "Active: %d of %d - Offers: %d - Done: %d - Earned: %s",
    #st.active_contracts, Contracts.MAX_ACTIVE_CONTRACTS, #st.offers,
    st.contracts_completed, Rivals.formatCash(st.total_contract_earnings)
  ))
  self.summary_action_panel:setVisible(true)
  setPanelColor(self.summary_action_panel, col_btn)
  self.summary_action_panel:setLabel("New Offers")
  self.summary_action_btn:enable(true)
  self.summary_action_btn:setTooltip("Refresh the board with new side contracts and liquidation auctions")

  self.contract_items = {}

  -- Active contracts first (compact labels sized for 338px row with zero truncation)
  for _, c in ipairs(st.active_contracts) do
    local status_text, prog_text, tip
    if c.kind == "clinical_trial" then
      status_text = string.format("Cure %d of %d %s (%dd left)",
        c.cured_so_far or 0, c.target_cures or 0, c.disease_name or "", c.days_left or 0)
      prog_text = string.format("%d of %d", c.cured_so_far or 0, c.target_cures or 0)
      tip = string.format("Cure %d %s patients within %d days to win %s plus +10%% cure effectiveness.",
        c.target_cures or 0, c.disease_name or "", c.days_left or 0, Rivals.formatCash(c.payout or 0))
    else
      local total_d = c.days_total or 45
      local left_d = c.days_left or 0
      local day_num = math.max(1, math.min(total_d, total_d - left_d + 1))
      status_text = string.format("Day %d of %d - 0 deaths (+15%% buzz)", day_num, total_d)
      prog_text = string.format("%dd", left_d)
      tip = string.format("Filming Day %d of %d (+15%% patient arrivals). Keep 0 deaths for %s and +%d Rep!",
        day_num, total_d, Rivals.formatCash(c.payout or 0), c.rep_win or 80)
    end
    self.contract_items[#self.contract_items + 1] = {
      is_active = true,
      badge = c.badge or "ACTIVE",
      badge_col = badgeColorForTag(c.badge or "ACTIVE"),
      text = status_text,
      tooltip = tip,
      btn1_label = prog_text,
      btn1_col = col_ok,
      btn2_label = "LIVE",
      btn2_col = col_warn,
    }
  end

  -- Available offers next (compact labels fit 100% cleanly; full sponsor & details in tooltip)
  for _, o in ipairs(st.offers) do
    local main_txt
    if o.kind == "overflow" then
      if o.needs_build then
        main_txt = string.format("%d %s (+%s, Build Room!)",
          o.patient_count or 5, o.disease_name or "patients", Rivals.formatCash(o.payout))
      else
        main_txt = string.format("%d %s (+%s upfront)",
          o.patient_count or 5, o.disease_name or "patients", Rivals.formatCash(o.payout))
      end
    elseif o.kind == "clinical_trial" then
      local eff = o.current_eff
      if not eff and hosp.disease_casebook and o.disease_id and hosp.disease_casebook[o.disease_id] then
        eff = math.floor(tonumber(hosp.disease_casebook[o.disease_id].cure_effectiveness) or 90)
      end
      main_txt = string.format("Cure %d %s %d%% (+%s)",
        o.target_cures or 4, o.disease_name or "", eff or 90, Rivals.formatCash(o.payout))
    elseif o.kind == "tv_crew" then
      main_txt = string.format("0 deaths %dd (+%s, +%d Rep)",
        o.days_total or 45, Rivals.formatCash(o.payout), o.rep_win or 80)
    elseif o.subtype == "machine_refurb" then
      main_txt = string.format("+25%% Machine Refurb (%s)", Rivals.formatCash(o.cost))
    else
      main_txt = string.format("Bulk Research Surplus (%s)", Rivals.formatCash(o.cost))
    end
    self.contract_items[#self.contract_items + 1] = {
      is_active = false,
      offer_id = o.id,
      badge = o.badge or "OFFER",
      badge_col = badgeColorForTag(o.badge or "OFFER"),
      text = main_txt,
      tooltip = (o.summary or o.title) .. " Sponsor: " .. (o.sponsor_name or "Rival"),
      btn1_label = (o.kind == "liquidation") and "Buy" or "Accept",
      btn1_col = col_ok,
      btn2_label = "Decline",
      btn2_col = col_crit,
    }
  end

  if #self.contract_items == 0 then
    self.contract_items[1] = {
      is_empty = true,
      badge = "EMPTY",
      badge_col = col_neutral,
      text = "No contracts available - click New Offers!",
      tooltip = "Click New Offers to generate fresh rival contracts",
    }
  end

  local max_val = math.max(1, #self.contract_items)
  self.contracts_sb:setRange(1, max_val, LIST_ROWS, math.min(self.contracts_sb.value or 1, max_val))
  self:renderContractRows()

  self.footer_panel:setLabel("Accept Overflow Transfers, Clinical Trials, TV Audits, or discounted Auctions!")
end

function UIRivalMarket:renderContractRows()
  local offset = (self.contracts_sb.value or 1) - 1
  for i = 1, LIST_ROWS do
    local row = self.contract_rows[i]
    local item = self.contract_items[i + offset]
    if item then
      row.badge_panel:setVisible(true)
      row.main_panel:setVisible(true)
      row.badge_panel:setLabel(item.badge or "")
      setPanelColor(row.badge_panel, item.badge_col or col_neutral)

      row.main_panel:setLabel(item.text or "", self.market_font, "left")
      setPanelColor(row.main_panel, item.is_active and col_player_row or row.base_col)
      row.main_panel:setTooltip(item.tooltip or item.text or "")

      if item.is_empty then
        row.btn1_panel:setVisible(false)
        row.btn2_panel:setVisible(false)
        row.btn1:enable(false)
        row.btn2:enable(false)
      elseif item.is_active then
        row.btn1_panel:setVisible(true)
        row.btn2_panel:setVisible(true)
        row.btn1_panel:setLabel(item.btn1_label or "")
        setPanelColor(row.btn1_panel, item.btn1_col or col_ok)
        row.btn1:enable(false)
        row.btn2_panel:setLabel(item.btn2_label or "LIVE")
        setPanelColor(row.btn2_panel, item.btn2_col or col_warn)
        row.btn2:enable(false)
      else
        row.btn1_panel:setVisible(true)
        row.btn2_panel:setVisible(true)
        row.btn1_panel:setLabel(item.btn1_label or "Accept")
        setPanelColor(row.btn1_panel, item.btn1_col or col_ok)
        row.btn1:enable(true)
        row.btn1:setTooltip(item.tooltip or "Accept this contract")
        row.btn2_panel:setLabel(item.btn2_label or "Decline")
        setPanelColor(row.btn2_panel, item.btn2_col or col_crit)
        row.btn2:enable(true)
        row.btn2:setTooltip("Decline and remove this contract offer")
      end
    else
      row.badge_panel:setVisible(false)
      row.main_panel:setVisible(false)
      row.btn1_panel:setVisible(false)
      row.btn2_panel:setVisible(false)
      row.btn1:enable(false)
      row.btn2:enable(false)
    end
  end
end

function UIRivalMarket:renderLogTab(world, hosp, st)
  self.summary_panel:setLabel(string.format(
    "Log: %d events - Won: %d - Royalties: %s",
    #st.market_log, st.contracts_completed, Rivals.formatCash(st.total_royalties_earned)
  ))
  self.summary_action_panel:setVisible(false)
  self.summary_action_btn:enable(false)

  self.log_items = {}
  for _, e in ipairs(st.market_log) do
    self.log_items[#self.log_items + 1] = e
  end
  if #self.log_items == 0 then
    self.log_items[1] = {
      stamp = Rivals.formatDateStamp(world),
      tag = "MARKET",
      text = "No market transactions logged yet.",
    }
  end

  local max_val = math.max(1, #self.log_items)
  self.log_sb:setRange(1, max_val, LIST_ROWS, math.min(self.log_sb.value or 1, max_val))
  self:renderLogRows()

  self.footer_panel:setLabel("All rival deals, royalties, trials, and poaching events are logged here.")
end

function UIRivalMarket:renderLogRows()
  local offset = (self.log_sb.value or 1) - 1
  for i = 1, LIST_ROWS do
    local row = self.log_rows[i]
    local item = self.log_items[i + offset]
    if item then
      row.stamp_panel:setVisible(true)
      row.tag_panel:setVisible(true)
      row.text_panel:setVisible(true)

      row.stamp_panel:setLabel(item.stamp or "")
      row.tag_panel:setLabel(item.tag or "MARKET")
      setPanelColor(row.tag_panel, badgeColorForTag(item.tag))
      row.text_panel:setLabel(item.text or "", self.market_font, "left")
      row.text_panel:setTooltip(item.text or "")
    else
      row.stamp_panel:setVisible(false)
      row.tag_panel:setVisible(false)
      row.text_panel:setVisible(false)
    end
  end
end

--------------------------------------------------------------------------------
-- Button Callbacks (100% Class Methods - Zero Closures)
--------------------------------------------------------------------------------

function UIRivalMarket:onTabClick(_, btn)
  if btn and btn.tab_id then
    self:selectTab(btn.tab_id)
  end
end

function UIRivalMarket:onRefreshClick()
  self:refresh()
end

function UIRivalMarket:onSummaryActionClick()
  local world = self.ui and self.ui.app and self.ui.app.world
  if self.active_tab == "rivals" then
    Rivals.refreshHeadhuntPool(world)
    Rivals.addLog("HEADHUNT", "Scouted 3 fresh specialist candidates from rival hospitals.", world)
    self:refresh()
  elseif self.active_tab == "diplomacy" then
    self:onOpenGazette()
  elseif self.active_tab == "contracts" then
    Contracts.refreshOffersOnDemand(self.ui, world)
    self:refresh()
  end
end

function UIRivalMarket:onFormAlliance(_, btn)
  if not btn or not btn.slot_index then return end
  local world = self.ui and self.ui.app and self.ui.app.world
  local st = Rivals.getState(world)
  local rv = st.rivals and st.rivals[btn.slot_index]
  if not rv then return end
  local ok = Rivals.formAlliance(rv.id, self.ui, world)
  if not ok and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:refresh()
end

function UIRivalMarket:onLaunchCounterPR(_, btn)
  if not btn or not btn.slot_index then return end
  local world = self.ui and self.ui.app and self.ui.app.world
  local st = Rivals.getState(world)
  local rv = st.rivals and st.rivals[btn.slot_index]
  if not rv then return end
  local ok = Rivals.launchCounterPR(rv.id, self.ui, world)
  if not ok and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:refresh()
end

function UIRivalMarket:onOpenGazette()
  local u = self.ui
  local UIGazetteCls = rawget(_G, "UIGazette")
  if not u or not UIGazetteCls then return end
  self:close()
  local existing = u:getWindow(UIGazetteCls)
  if existing then
    existing:refresh()
  else
    ModLoader.openWindow(u, UIGazetteCls(u))
  end
end

function UIRivalMarket:onCyclePatent()
  local world = self.ui and self.ui.app and self.ui.app.world
  local st = Rivals.getState(world)
  local cands = Rivals.getLicensableCures(self.hospital)
  if #cands > 1 then
    st.selected_patent_idx = (st.selected_patent_idx % #cands) + 1
  end
  self:refresh()
end

function UIRivalMarket:onLicensePatent()
  local world = self.ui and self.ui.app and self.ui.app.world
  local ok = Rivals.licenseCurePatent(nil, self.ui, world)
  if not ok and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:refresh()
end

function UIRivalMarket:onBuyResearchBoost()
  local world = self.ui and self.ui.app and self.ui.app.world
  local ok = Rivals.buyApexResearchBoost(self.ui, world)
  if not ok and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:refresh()
end

function UIRivalMarket:onHireCandidate(_, btn)
  if not btn or not btn.cand_id then return end
  local world = self.ui and self.ui.app and self.ui.app.world
  local ok = Rivals.hireHeadhuntCandidate(btn.cand_id, self.ui, world)
  if not ok and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:refresh()
end

function UIRivalMarket:onPoachPayBonus()
  local world = self.ui and self.ui.app and self.ui.app.world
  local ok = Rivals.resolvePoachingBid(true, self.ui, world)
  if not ok and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:refresh()
end

function UIRivalMarket:onPoachLetGo()
  local world = self.ui and self.ui.app and self.ui.app.world
  Rivals.resolvePoachingBid(false, self.ui, world)
  self:refresh()
end

function UIRivalMarket:onContractBtn1(_, btn)
  if not btn or not btn.row_index then return end
  local idx = btn.row_index + (self.contracts_sb.value or 1) - 1
  local item = self.contract_items[idx]
  if not item or item.is_active or item.is_empty or not item.offer_id then return end
  local world = self.ui and self.ui.app and self.ui.app.world
  local ok = Contracts.acceptOffer(item.offer_id, self.ui, world)
  if not ok and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "wrong2.wav")
  end
  self:refresh()
end

function UIRivalMarket:onContractBtn2(_, btn)
  if not btn or not btn.row_index then return end
  local idx = btn.row_index + (self.contracts_sb.value or 1) - 1
  local item = self.contract_items[idx]
  if not item or item.is_active or item.is_empty or not item.offer_id then return end
  local world = self.ui and self.ui.app and self.ui.app.world
  Contracts.declineOffer(item.offer_id, self.ui, world)
  self:refresh()
end

function UIRivalMarket:onTick()
  self.refresh_tick = self.refresh_tick + 1
  if self.refresh_tick >= 50 then
    self.refresh_tick = 0
    self:refresh()
  end
  return UIResizable.onTick(self)
end

return UIRivalMarket
