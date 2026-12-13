-- The Daily Quack: Native 1997 Bullfrog Hospital Gazette UIResizable Dialog (Ctrl+Shift+N)
-- Dimensions: 580x420 logical pixels (crisp at ui_scale = 1, 2, 3 on 4K).
-- 100% strict.lua, persistance.lua (mod_transient = true, zero closures), and Font01V-safe ASCII.

local Rivals = ModLoader.requireModFile("rival_market", "rivals.lua")
local Gazette = ModLoader.requireModFile("rival_market", "gazette.lua")
local UIRivalMarket = ModLoader.requireModFile("rival_market", "ui_market.lua")

-- Vintage 1997 Bullfrog Newsprint Palette (high-contrast dark sepia/burgundy for white Font01V text)
local col_bg = { red = 62, green = 52, blue = 42 }
local col_masthead = { red = 112, green = 38, blue = 38 }
local col_dateline = { red = 48, green = 40, blue = 32 }
local col_lead_hdr = { red = 138, green = 48, blue = 40 }
local col_lead_body = { red = 76, green = 64, blue = 52 }
local col_col_hdr = { red = 88, green = 72, blue = 56 }
local col_row = { red = 72, green = 60, blue = 48 }
local col_row_alt = { red = 60, green = 50, blue = 40 }
local col_gossip = { red = 78, green = 62, blue = 48 }
local col_record = { red = 54, green = 46, blue = 38 }
local col_shadow = { red = 40, green = 32, blue = 26 }

local col_btn = { red = 76, green = 112, blue = 166 }
local col_ok = { red = 56, green = 136, blue = 78 }
local col_warn = { red = 172, green = 118, blue = 38 }
local col_crit = { red = 158, green = 52, blue = 52 }
local col_purple = { red = 116, green = 76, blue = 152 }
local col_cyan = { red = 46, green = 124, blue = 138 }
local col_neutral = { red = 86, green = 76, blue = 66 }

local FEED_ROWS = 7
local FEED_ROW_H = 26
local FEED_ROW_STEP = 29

local function setPanelColor(panel, col)
  if not panel or not col then return end
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video and app.video.mapRGB then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

local function trimFit(s, max_len)
  s = Rivals.safeFontText(s or "")
  if #s <= max_len then return s end
  local cut = s:sub(1, max_len)
  local last_sp = cut:match("^(.*)%s+%S*$")
  if last_sp and #last_sp >= math.floor(max_len * 0.55) then
    last_sp = last_sp:gsub("%s+$", "")
    local tail = last_sp:sub(-1)
    while tail == "-" or tail == "," or tail == ":" or tail == ";" or tail == " " do
      last_sp = last_sp:sub(1, -2)
      tail = last_sp:sub(-1)
    end
    return last_sp
  end
  return cut
end

local function tagColor(tag)
  if tag == "DISEASE" then return col_purple end
  if tag == "STAFF" then return col_ok end
  if tag == "WING" then return col_cyan end
  if tag == "BOSS" or tag == "SCOOP" then return col_crit end
  if tag == "ALLY" or tag == "PATENT" then return col_warn end
  if tag == "TRIAL" or tag == "TV CREW" then return col_btn end
  return col_neutral
end

class "UIGazette" (UIResizable)

---@type UIGazette
local UIGazette = _G["UIGazette"]

function UIGazette:UIGazette(ui)
  self:UIResizable(ui, 580, 420, col_bg)

  self.ui = ui
  self.hospital = ui.hospital
  self.mod_transient = true
  self.modal_class = "daily_quack_gazette"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self.feed_items = {}
  self.refresh_tick = 0

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.news_font = font

  -- Masthead (y = 8, h = 26)
  local mast = self:addBevelPanel(10, 8, 446, 26, col_masthead)
  mast:setLabel("THE DAILY QUACK - MEDICAL CHRONICLE", font, "center"):setAutoClip(true)
  mast.lowered = true

  self.edition_panel = self:addBevelPanel(460, 8, 78, 26, col_col_hdr)
  self.edition_panel:setLabel("Ed. 1", font, "center"):setAutoClip(true)
  self.edition_panel.lowered = true

  local btn_x = self:addBevelPanel(542, 8, 28, 26, col_crit)
  btn_x:setLabel("X", font, "center")
  btn_x:makeButton(0, 0, 28, 26, nil, self.close)
    :setTooltip("Close The Daily Quack (Esc)")

  -- Dateline Subheader (y = 38, h = 18)
  self.dateline_panel = self:addBevelPanel(10, 38, 560, 18, col_dateline)
  self.dateline_panel:setLabel("", font, "center"):setAutoClip(true)
  self.dateline_panel.lowered = true

  -- Front-Page Lead Headline & Subhead (y = 60, 86)
  self.lead_hdr_panel = self:addBevelPanel(10, 60, 560, 24, col_lead_hdr)
  self.lead_hdr_panel:setLabel("", font, "center"):setAutoClip(true)

  self.lead_body_panel = self:addBevelPanel(10, 86, 560, 22, col_lead_body)
  self.lead_body_panel:setLabel("", font, "center"):setAutoClip(true)
  self.lead_body_panel.lowered = true

  -- Left Column: Chronicle Dispatches Feed (x = 10..324, y = 114..352)
  local feed_hdr = self:addBevelPanel(10, 114, 314, 18, col_col_hdr)
  feed_hdr:setLabel("LATEST MEDICAL DISPATCHES", font, "center"):setAutoClip(true)
  feed_hdr.lowered = true

  self.feed_rows = {}
  for i = 1, FEED_ROWS do
    local ry = 136 + (i - 1) * FEED_ROW_STEP
    local rcol = (i % 2 == 1) and col_row or col_row_alt

    local tag_p = self:addBevelPanel(10, ry, 62, FEED_ROW_H, col_neutral)
    tag_p:setLabel("", font, "center"):setAutoClip(true)
    tag_p.lowered = true

    local txt_p = self:addBevelPanel(76, ry, 226, FEED_ROW_H, rcol)
    txt_p:setLabel("", font, "left"):setAutoClip(true)

    self.feed_rows[i] = {
      tag_panel = tag_p,
      text_panel = txt_p,
    }
  end

  self.feed_sb_base = self:addColourPanel(306, 136, 18, FEED_ROW_STEP * FEED_ROWS - 3,
    col_shadow.red, col_shadow.green, col_shadow.blue)
  self.feed_sb = self.feed_sb_base:makeScrollbar(
    col_col_hdr, UIGazette.onStaticScroll, 1, 1, FEED_ROWS, 1
  )

  -- Right Column Top: Rival Gossip & Scandals (x = 332..570, y = 114..224)
  local gos_hdr = self:addBevelPanel(332, 114, 238, 18, col_col_hdr)
  gos_hdr:setLabel("RIVAL GOSSIP & SCANDALS", font, "center"):setAutoClip(true)
  gos_hdr.lowered = true

  self.gossip_panels = {}
  for i = 1, 3 do
    local gy = 136 + (i - 1) * 30
    local gp = self:addBevelPanel(332, gy, 238, 26, (i % 2 == 1) and col_gossip or col_row_alt)
    gp:setLabel("", font, "left"):setAutoClip(true)
    self.gossip_panels[i] = gp
  end

  -- Right Column Bottom: All-Time Hospital Records (x = 332..570, y = 230..352)
  local rec_hdr = self:addBevelPanel(332, 230, 238, 18, col_col_hdr)
  rec_hdr:setLabel("ALL-TIME HOSPITAL RECORDS", font, "center"):setAutoClip(true)
  rec_hdr.lowered = true

  self.record_panels = {}
  for i = 1, 5 do
    local ry = 252 + (i - 1) * 20
    local rp = self:addBevelPanel(332, ry, 238, 18, (i % 2 == 1) and col_record or col_row_alt)
    rp:setLabel("", font, "left"):setAutoClip(true)
    rp.lowered = true
    self.record_panels[i] = rp
  end

  -- Footer Hint (y = 360, h = 20)
  local foot = self:addBevelPanel(10, 360, 560, 20, col_dateline)
  foot:setLabel("Hover any headline for full story. Press Ctrl+Shift+N to read anytime!", font, "center"):setAutoClip(true)
  foot.lowered = true

  -- Bottom Action Bar (y = 386, h = 24)
  local btn_mkt_p = self:addBevelPanel(10, 386, 176, 24, col_btn)
  btn_mkt_p:setLabel("Open Rival Market", font, "center")
  btn_mkt_p:makeButton(0, 0, 176, 24, nil, self.onOpenMarket)
    :setTooltip("Switch to Rival Hospitals & Medical Market (Ctrl+Shift+M)")

  local btn_dip_p = self:addBevelPanel(192, 386, 176, 24, col_warn)
  btn_dip_p:setLabel("Diplomacy & PR", font, "center")
  btn_dip_p:makeButton(0, 0, 176, 24, nil, self.onOpenDiplomacy)
    :setTooltip("Sign Medical Alliances or publish Counter-PR scoops against rivals")

  local btn_cls_p = self:addBevelPanel(374, 386, 196, 24, col_col_hdr)
  btn_cls_p:setLabel("Close Paper (Esc)", font, "center")
  btn_cls_p:makeButton(0, 0, 196, 24, nil, self.close)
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
  ), 76))

  -- Lead Headline & Body
  self.lead_hdr_panel:setLabel(trimFit(g.lead_headline or "MEDICAL CHRONICLE", 74))
  self.lead_hdr_panel:setTooltip(g.lead_body or g.lead_headline or "")
  self.lead_body_panel:setLabel(trimFit(g.lead_body or "", 76))
  self.lead_body_panel:setTooltip(g.lead_body or "")

  -- Feed items
  self.feed_items = g.feed or {}
  local max_val = math.max(1, #self.feed_items)
  self.feed_sb:setRange(1, max_val, FEED_ROWS, math.min(self.feed_sb.value or 1, max_val))
  self:renderFeedRows()

  -- Rival Gossip (3 rows)
  if not g.gossip or #g.gossip == 0 then
    Gazette.refreshRivalGossip(world)
  end
  for i = 1, 3 do
    local gp = self.gossip_panels[i]
    local item = g.gossip and g.gossip[i]
    if item then
      gp:setLabel(trimFit(item.short, 32))
      gp:setTooltip(item.full)
    else
      gp:setLabel("Quiet week at rival clinics")
      gp:setTooltip("Rival hospitals are keeping a low profile this month.")
    end
  end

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
  local offset = (self.feed_sb.value or 1) - 1
  for i = 1, FEED_ROWS do
    local row = self.feed_rows[i]
    local item = self.feed_items[i + offset]
    if item then
      row.tag_panel:setVisible(true)
      row.text_panel:setVisible(true)
      row.tag_panel:setLabel(trimFit(item.tag or "NEWS", 7))
      setPanelColor(row.tag_panel, tagColor(item.tag))
      row.text_panel:setLabel(trimFit(item.headline or "", 29))
      row.text_panel:setTooltip(string.format("%s - %s: %s",
        item.stamp or "", item.headline or "", item.body or ""))
    else
      row.tag_panel:setVisible(false)
      row.text_panel:setVisible(false)
    end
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
