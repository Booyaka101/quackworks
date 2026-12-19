-- The Daily Quack: Native 1997 Hospital Gazette UIResizable Dialog (Ctrl+Shift+N)
-- Dimensions: 580x420 logical pixels (crisp at ui_scale = 1, 2, 3 on 4K).
-- Features clickable Chronicle Dispatches & Rival Gossip with a full 2-line Story Reader Strip.
-- 100% strict.lua, persistance.lua (mod_transient = true, zero closures), and Font01V-safe ASCII.

local Rivals = ModLoader.requireModFile("rival_market", "rivals.lua")
local Gazette = ModLoader.requireModFile("rival_market", "gazette.lua")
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
local col_cyan   = { red = 68,  green = 146, blue = 160 }
local col_shadow = { red = 96,  green = 88,  blue = 138 }

local FEED_ROWS = 6
local FEED_ROW_H = 28
local FEED_ROW_STEP = 31

local function setPanelColor(panel, col)
  if not panel or not col then return end
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video and app.video.mapRGB then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

local trimFit = Rivals.trimFit
local wrapTwoLines = Rivals.wrapTwoLines

local function tagColor(tag)
  local T = getTheme()
  if tag == "DISEASE" or tag == "CHIEF" then return col_purple end
  if tag == "STAFF" or tag == "DRAFT" then return T.ok end
  if tag == "WING" then return col_cyan end
  if tag == "BOSS" or tag == "SCOOP" or tag == "TRAUMA" or tag == "SYNDIC" then return T.danger end
  if tag == "ALLY" or tag == "PATENT" then return T.warn end
  if tag == "TRIAL" or tag == "TV CREW" then return T.accent end
  return T.neutral
end

class "UIGazette" (UIResizable)

---@type UIGazette
local UIGazette = _G["UIGazette"]

function UIGazette:UIGazette(ui)
  local T = getTheme()
  self:UIResizable(ui, 580, 420, T.bg)

  self.ui = ui
  self.hospital = ui.hospital
  self.mod_transient = true
  self.modal_class = "daily_quack_gazette"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self.feed_items = {}
  self.gossip_items = {}
  self.selected_kind = "feed"
  self.selected_index = 1
  self.refresh_tick = 0

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.news_font = font

  -- Masthead (y = 6, h = 22)
  local mast = self:addBevelPanel(10, 6, 446, 22, T.danger)
  mast:setLabel("THE DAILY QUACK - MEDICAL CHRONICLE", font, "center"):setAutoClip(true)
  mast.lowered = true

  self.edition_panel = self:addBevelPanel(460, 6, 78, 22, T.header)
  self.edition_panel:setLabel("Ed. 1", font, "center"):setAutoClip(true)
  self.edition_panel.lowered = true

  local btn_x = self:addBevelPanel(542, 6, 28, 22, T.close_btn)
  btn_x:setLabel("X", font, "center")
  btn_x:makeButton(0, 0, 28, 22, nil, self.close)
    :setTooltip("Close The Daily Quack (Esc)")

  -- Dateline Subheader (y = 30, h = 18)
  self.dateline_panel = self:addBevelPanel(10, 30, 560, 18, T.inset)
  self.dateline_panel:setLabel("", font, "center"):setAutoClip(true)
  self.dateline_panel.lowered = true

  -- Front-Page Lead Headline & Subhead (y = 50, 72)
  self.lead_hdr_panel = self:addBevelPanel(10, 50, 560, 20, T.header)
  self.lead_hdr_panel:setLabel("", font, "center"):setAutoClip(true)

  self.lead_body_panel = self:addBevelPanel(10, 72, 560, 18, T.panel)
  self.lead_body_panel:setLabel("", font, "center"):setAutoClip(true)
  self.lead_body_panel.lowered = true

  -- Left Column: Clickable Chronicle Dispatches (x = 10..324, y = 94..299)
  local feed_hdr = self:addBevelPanel(10, 94, 314, 18, T.header)
  feed_hdr:setLabel("LATEST MEDICAL DISPATCHES", font, "center"):setAutoClip(true)
  feed_hdr.lowered = true

  self.feed_rows = {}
  for i = 1, FEED_ROWS do
    local ry = 116 + (i - 1) * FEED_ROW_STEP
    local rcol = (i % 2 == 1) and T.row or T.row_alt

    local tag_p = self:addBevelPanel(10, ry, 58, FEED_ROW_H, T.neutral)
    tag_p:setLabel("", font, "center"):setAutoClip(true)
    tag_p.lowered = true

    local txt_p = self:addBevelPanel(72, ry, 230, FEED_ROW_H, rcol)
    txt_p:setLabel("", font, "left"):setAutoClip(true)
    local txt_btn = txt_p:makeButton(0, 0, 230, FEED_ROW_H, nil, self.onSelectFeedRow)
    txt_btn.row_index = i

    self.feed_rows[i] = {
      tag_panel = tag_p,
      text_panel = txt_p,
      text_btn = txt_btn,
      base_col = rcol,
    }
  end

  self.feed_sb_base = self:addColourPanel(306, 116, 18, FEED_ROW_STEP * FEED_ROWS - 3,
    col_shadow.red, col_shadow.green, col_shadow.blue)
  self.feed_sb = self.feed_sb_base:makeScrollbar(
    T.header, UIGazette.onStaticScroll, 1, 1, FEED_ROWS, 1
  )

  -- Right Column Top: Clickable Rival Gossip & Scandals (x = 332..570, y = 94..186)
  local gos_hdr = self:addBevelPanel(332, 94, 238, 18, T.header)
  gos_hdr:setLabel("RIVAL GOSSIP & SCANDALS", font, "center"):setAutoClip(true)
  gos_hdr.lowered = true

  self.gossip_panels = {}
  self.gossip_buttons = {}
  for i = 1, 3 do
    local gy = 116 + (i - 1) * 24
    local gcol = (i % 2 == 1) and T.row or T.row_alt
    local gp = self:addBevelPanel(332, gy, 238, 22, gcol)
    gp:setLabel("", font, "left"):setAutoClip(true)
    local gb = gp:makeButton(0, 0, 238, 22, nil, self.onSelectGossipRow)
    gb.slot_index = i
    self.gossip_panels[i] = gp
    self.gossip_buttons[i] = gb
  end

  -- Right Column Bottom: All-Time Hospital Records (x = 332..570, y = 190..304)
  local rec_hdr = self:addBevelPanel(332, 190, 238, 18, T.header)
  rec_hdr:setLabel("ALL-TIME HOSPITAL RECORDS", font, "center"):setAutoClip(true)
  rec_hdr.lowered = true

  self.record_panels = {}
  for i = 1, 5 do
    local ry = 210 + (i - 1) * 19
    local rp = self:addBevelPanel(332, ry, 238, 18, (i % 2 == 1) and T.inset or T.panel)
    rp:setLabel("", font, "left"):setAutoClip(true)
    rp.lowered = true
    self.record_panels[i] = rp
  end

  -- Bottom 2-Line Story Reader Strip (y = 309..372, full 560px width)
  self.reader_hdr = self:addBevelPanel(10, 309, 560, 18, T.header)
  self.reader_hdr:setLabel("STORY READER - Click any dispatch or gossip above", font, "left"):setAutoClip(true)
  self.reader_hdr.lowered = true

  self.reader_line1 = self:addBevelPanel(10, 329, 560, 21, T.inset)
  self.reader_line1:setLabel("", font, "left"):setAutoClip(true)
  self.reader_line1.lowered = true

  self.reader_line2 = self:addBevelPanel(10, 352, 560, 21, T.inset)
  self.reader_line2:setLabel("", font, "left"):setAutoClip(true)
  self.reader_line2.lowered = true

  -- Bottom Action Bar (y = 381, h = 28)
  local btn_mkt_p = self:addBevelPanel(10, 381, 176, 28, T.accent)
  btn_mkt_p:setLabel("Open Rival Market", font, "center")
  btn_mkt_p:makeButton(0, 0, 176, 28, nil, self.onOpenMarket)
    :setTooltip("Switch to Rival Hospitals & Medical Market (Ctrl+Shift+M)")

  local btn_dip_p = self:addBevelPanel(192, 381, 176, 28, T.warn)
  btn_dip_p:setLabel("Diplomacy & PR", font, "center")
  btn_dip_p:makeButton(0, 0, 176, 28, nil, self.onOpenDiplomacy)
    :setTooltip("Sign Medical Alliances or publish Counter-PR scoops against rivals")

  local btn_cls_p = self:addBevelPanel(374, 381, 196, 28, T.btn)
  btn_cls_p:setLabel("Close Paper (Esc)", font, "center")
  btn_cls_p:makeButton(0, 0, 196, 28, nil, self.close)
    :setTooltip("Close The Daily Quack")

  self:setDefaultPosition(0.5, 0.5)
  self:refresh()
end

function UIGazette.onStaticScroll()
  local app = rawget(_G, "TheApp")
  local ui = app and app.ui
  if not ui or not ui.getWindow then return end
  local win = ui:getWindow(UIGazette)
  if win and not win.closed then
    win:renderFeedRows()
  end
end

function UIGazette:onMouseWheel(x, y)
  if self:hitTest(self.cursor_x, self.cursor_y) and self.feed_sb then
    local sb = self.feed_sb
    local max_top = math.max(1, sb.max_value - sb.page_size + 1)
    local new_val = sb.value + (y > 0 and -1 or 1)
    if new_val < 1 then new_val = 1 end
    if new_val > max_top then new_val = max_top end
    if new_val ~= sb.value then
      sb:setRange(1, sb.max_value, sb.page_size, new_val)
      self:renderFeedRows()
      return true
    end
  end
  return UIResizable.onMouseWheel(self, x, y)
end

function UIGazette:refresh()
  if self.closed then return end
  local app = rawget(_G, "TheApp")
  local world = (self.ui and self.ui.app and self.ui.app.world) or (app and app.world)
  local hosp = self.hospital or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
  if not world or not hosp then return end
  self.hospital = hosp

  local g = Gazette.getGazette(world)
  local st = Rivals.getState(world)
  local hname = Rivals.safeFontText(Rivals.unwrapStr(hosp.name, "Hospital"))

  self.edition_panel:setLabel("Ed. " .. tostring(g.edition or 1))
  self.dateline_panel:setLabel(trimFit(string.format(
    "%s - %s Regional Edition - Price: 10p - 4 Hospitals",
    Rivals.formatDateStamp(world), hname
  ), 74))

  -- Lead Headline & Body
  self.lead_hdr_panel:setLabel(trimFit(g.lead_headline or "MEDICAL CHRONICLE", 74))
  self.lead_hdr_panel:setTooltip(g.lead_body or g.lead_headline or "")
  self.lead_body_panel:setLabel(trimFit(g.lead_body or "", 76))
  self.lead_body_panel:setTooltip(g.lead_body or "")

  -- Feed items
  self.feed_items = g.feed or {}
  local max_val = math.max(1, #self.feed_items)
  self.feed_sb:setRange(1, max_val, FEED_ROWS, math.min(self.feed_sb.value or 1, max_val))

  -- Rival Gossip (3 clickable rows)
  if not g.gossip or #g.gossip == 0 then
    Gazette.refreshRivalGossip(world)
  end
  self.gossip_items = g.gossip or {}

  -- Keep selection valid
  if self.selected_kind == "feed" then
    if #self.feed_items == 0 then
      self.selected_index = 1
    elseif self.selected_index > #self.feed_items or self.selected_index < 1 then
      self.selected_index = 1
    end
  elseif self.selected_kind == "gossip" then
    if #self.gossip_items == 0 then
      self.selected_kind = "feed"
      self.selected_index = 1
    elseif self.selected_index > #self.gossip_items or self.selected_index < 1 then
      self.selected_index = 1
    end
  end

  self:renderFeedRows()
  self:renderGossipRows()
  self:renderReaderStrip()

  -- All-Time Hospital Records (5 rows, <= 31 chars each!)
  local rec = g.records or {}
  local roy = Rivals.getTotalMonthlyRoyalties()
  local cured_now = math.max(rec.total_cured_peak or 0, math.floor(tonumber(hosp.num_cured) or 0))
  local legend = Gazette.resolveStaffLegend(world)

  self.record_panels[1]:setLabel(trimFit("Best Day Profit: " .. Rivals.formatCash(rec.best_day_profit or 0), 31))
  self.record_panels[2]:setLabel(trimFit(string.format(
    "Zero-Death: %dd (Best %dd)", rec.zero_death_days or 0, rec.longest_zero_death or 0
  ), 31))
  self.record_panels[3]:setLabel(trimFit(string.format("Total Cured: %d patients", cured_now), 31))
  self.record_panels[4]:setLabel(trimFit(string.format("Patents: %d (+%s mo)", #st.patents, Rivals.formatCash(roy)), 31))
  self.record_panels[5]:setLabel(trimFit("Staff Legend: " .. legend, 31))
  self.record_panels[5]:setTooltip("Top hospital staff legend: " .. legend)
end

function UIGazette:renderFeedRows()
  local T = getTheme()
  local offset = (self.feed_sb.value or 1) - 1
  for i = 1, FEED_ROWS do
    local row = self.feed_rows[i]
    local item_idx = i + offset
    local item = self.feed_items[item_idx]
    if item then
      row.tag_panel:setVisible(true)
      row.text_panel:setVisible(true)
      row.text_btn:enable(true)
      row.tag_panel:setLabel(trimFit(item.tag or "NEWS", 7))
      setPanelColor(row.tag_panel, tagColor(item.tag))
      row.text_panel:setLabel(trimFit(item.headline or "", 31))
      local is_sel = (self.selected_kind == "feed" and self.selected_index == item_idx)
      setPanelColor(row.text_panel, is_sel and T.accent or row.base_col)
      local tip = string.format("%s - %s: %s (Click to read below)",
        item.stamp or "", item.headline or "", item.body or "")
      row.text_panel:setTooltip(tip)
      row.text_btn:setTooltip(tip)
    else
      row.tag_panel:setVisible(false)
      row.text_panel:setVisible(false)
      row.text_btn:enable(false)
    end
  end
end

function UIGazette:renderGossipRows()
  local T = getTheme()
  for i = 1, 3 do
    local gp = self.gossip_panels[i]
    local gb = self.gossip_buttons[i]
    local item = self.gossip_items[i]
    local base_col = (i % 2 == 1) and T.row or T.row_alt
    if item then
      gp:setLabel(trimFit(item.short, 32))
      local is_sel = (self.selected_kind == "gossip" and self.selected_index == i)
      setPanelColor(gp, is_sel and T.accent or base_col)
      local tip = item.full .. " (Click to read below)"
      gp:setTooltip(tip)
      gb:enable(true)
      gb:setTooltip(tip)
    else
      gp:setLabel("Quiet week at rival clinics")
      setPanelColor(gp, base_col)
      gp:setTooltip("Rival hospitals are keeping a low profile this month.")
      gb:enable(false)
    end
  end
end

function UIGazette:renderReaderStrip()
  local hdr_text, body_text
  if self.selected_kind == "gossip" and self.gossip_items[self.selected_index] then
    local item = self.gossip_items[self.selected_index]
    hdr_text = "RIVAL GOSSIP - " .. (item.short or "Scandal")
    body_text = item.full or item.short or ""
  elseif self.feed_items[self.selected_index] then
    local item = self.feed_items[self.selected_index]
    hdr_text = string.format("%s %s - %s", item.tag or "NEWS", item.stamp or "", item.headline or "")
    body_text = item.body or item.headline or ""
  else
    hdr_text = "THE DAILY QUACK - Click any headline or gossip row to read full story"
    body_text = "Press Ctrl+Shift+N anytime to inspect hospital milestones, scoops, and records."
  end

  local l1, l2 = wrapTwoLines(body_text, 76)
  if l2 == "" then
    l2 = "Click any dispatch or gossip above to read full story. Hotkey: Ctrl+Shift+N"
  end

  self.reader_hdr:setLabel(trimFit(hdr_text, 76))
  self.reader_hdr:setTooltip(hdr_text .. " - " .. body_text)
  self.reader_line1:setLabel(l1)
  self.reader_line1:setTooltip(body_text)
  self.reader_line2:setLabel(l2)
  self.reader_line2:setTooltip(body_text)
end

function UIGazette:onSelectFeedRow(_, btn)
  if not btn or not btn.row_index then return end
  local idx = btn.row_index + (self.feed_sb.value or 1) - 1
  if self.feed_items[idx] then
    self.selected_kind = "feed"
    self.selected_index = idx
    self:renderFeedRows()
    self:renderGossipRows()
    self:renderReaderStrip()
  end
end

function UIGazette:onSelectGossipRow(_, btn)
  if not btn or not btn.slot_index then return end
  if self.gossip_items[btn.slot_index] then
    self.selected_kind = "gossip"
    self.selected_index = btn.slot_index
    self:renderFeedRows()
    self:renderGossipRows()
    self:renderReaderStrip()
  end
end

function UIGazette:openMarketTab(tab_id)
  local u = self.ui
  self:close()
  if u and u.getWindow then
    local existing = u:getWindow(UIRivalMarket)
    if existing then
      existing:selectTab(tab_id)
    else
      ModLoader.openWindow(u, UIRivalMarket(u, tab_id))
    end
  end
end

function UIGazette:onOpenMarket()
  self:openMarketTab("rivals")
end

function UIGazette:onOpenDiplomacy()
  self:openMarketTab("diplomacy")
end

function UIGazette:onTick()
  self.refresh_tick = self.refresh_tick + 1
  if self.refresh_tick >= 60 then
    self.refresh_tick = 0
    self:refresh()
  end
  return UIResizable.onTick(self)
end

return UIGazette
