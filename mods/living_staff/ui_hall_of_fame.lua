-- Living Staff: Roster & Hall of Fame Dialog (Ctrl+Shift+T + Mods Menu)
-- Native CorsixTH UIResizable dialog (580x420 logical):
--   - Crisp at 640x480@1x and 3840x2160@3x (ui_scale = 3)
--   - mod_transient = true, zero closures on buttons/scrollbars
--   - Stale-ref-safe click-to-jump camera (ui:scrollMapTo)
--   - Strictly Font01V-safe ASCII (no |, /, [, ], <, >)

local Traits = ModLoader.requireModFile("living_staff", "traits.lua")
local Career = ModLoader.requireModFile("living_staff", "career.lua")

-- Palette
local col_bg = { red = 46, green = 58, blue = 82 }
local col_header = { red = 66, green = 86, blue = 122 }
local col_panel = { red = 56, green = 70, blue = 98 }
local col_row = { red = 52, green = 66, blue = 92 }
local col_row_alt = { red = 44, green = 56, blue = 80 }
local col_row_sel = { red = 72, green = 104, blue = 148 }
local col_shadow = { red = 34, green = 44, blue = 64 }
local col_tab = { red = 62, green = 76, blue = 106 }
local col_tab_active = { red = 78, green = 124, blue = 192 }
local col_btn = { red = 78, green = 118, blue = 176 }
local col_btn_dim = { red = 64, green = 72, blue = 90 }
local col_close = { red = 166, green = 66, blue = 66 }
local col_detail = { red = 38, green = 50, blue = 72 }

local VISIBLE_ROWS = 9
local ROW_HEIGHT = 24
local ROW_STEP = 26

local TABS = {
  { id = "hall_of_fame", label = "Hall of Fame", tooltip = "Top career performers across hospital history" },
  { id = "all",          label = "All Staff",    tooltip = "All active employees in the hospital" },
  { id = "Doctor",       label = "Doctors",      tooltip = "Active Doctors, Consultants, and Specialists" },
  { id = "Nurse",        label = "Nurses",       tooltip = "Active Nurses across Wards and Clinics" },
  { id = "Handyman",     label = "Handymen",     tooltip = "Active Handymen repairing, watering, and sweeping" },
  { id = "Receptionist", label = "Reception",    tooltip = "Active Receptionists greeting patients" },
}

local function setPanelColor(panel, col)
  if not panel or not col then return end
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

class "UIStaffHallOfFame" (UIResizable)

---@type UIStaffHallOfFame
local UIStaffHallOfFame = _G["UIStaffHallOfFame"]

function UIStaffHallOfFame:UIStaffHallOfFame(ui, initial_tab)
  self:UIResizable(ui, 580, 420, col_bg)

  self.ui = ui
  self.hospital = ui.hospital
  self.mod_transient = true
  self.modal_class = "living_staff_hall"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  self.active_tab = initial_tab or "hall_of_fame"
  self.entries = {}
  self.selected_key = nil
  self.refresh_ticks = 0

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.hof_font = font

  -- Header Bar (y = 8, h = 22)
  local title = self:addBevelPanel(10, 8, 452, 22, col_header)
  title:setLabel("LIVING STAFF - ROSTER & HALL OF FAME", font, "center"):setAutoClip(true)
  title.lowered = true

  local btn_ref = self:addBevelPanel(468, 8, 68, 22, col_btn)
  btn_ref:setLabel("Refresh", font, "center")
  btn_ref:makeButton(0, 0, 68, 22, nil, self.onRefreshClick)
    :setTooltip("Refresh roster traits, medals, and career statistics")

  local btn_x = self:addBevelPanel(542, 8, 28, 22, col_close)
  btn_x:setLabel("X", font, "center")
  btn_x:makeButton(0, 0, 28, 22, nil, self.close)
    :setTooltip("Close Living Staff Hall of Fame (Esc)")

  -- Filter Tab Bar (y = 36, h = 22) -> 6 tabs x 90px + 4px gap = 560px
  self.tab_panels = {}
  self.tab_buttons = {}
  for idx, tab in ipairs(TABS) do
    local tx = 10 + (idx - 1) * 94
    local panel = self:addBevelPanel(tx, 36, 90, 22, col_tab)
    panel:setLabel(tab.label, font, "center"):setAutoClip(true)
    local btn = panel:makeButton(0, 0, 90, 22, nil, self.onTabClick)
    btn:setTooltip(tab.tooltip)
    btn.tab_id = tab.id
    self.tab_panels[tab.id] = panel
    self.tab_buttons[tab.id] = btn
  end

  -- Summary Strip (y = 64, h = 22)
  self.summary_panel = self:addBevelPanel(10, 64, 560, 22, col_panel)
  self.summary_panel:setLabel("", font, "center"):setAutoClip(true)
  self.summary_panel.lowered = true

  -- Column Headers (y = 90, h = 18)
  local function addColHeader(x, w, text)
    local p = self:addBevelPanel(x, 90, w, 18, col_header)
    p:setLabel(text, font, "center"):setAutoClip(true)
    p.lowered = true
  end
  addColHeader(10, 72, "Medal")
  addColHeader(86, 138, "Name (Class)")
  addColHeader(228, 142, "Traits")
  addColHeader(374, 112, "Career Stats")
  addColHeader(490, 54, "Map")

  -- Scrollable List Rows (y = 112 .. 344)
  self.rows = {}
  for i = 1, VISIBLE_ROWS do
    local ry = 112 + (i - 1) * ROW_STEP
    local base_col = (i % 2 == 1) and col_row or col_row_alt

    local medal_panel = self:addBevelPanel(10, ry, 72, ROW_HEIGHT, col_btn_dim)
    medal_panel:setLabel("", font, "center"):setAutoClip(true)
    medal_panel.lowered = true

    local name_panel = self:addBevelPanel(86, ry, 138, ROW_HEIGHT, base_col)
    name_panel:setLabel("", font, "left"):setAutoClip(true)
    local name_btn = name_panel:makeButton(0, 0, 138, ROW_HEIGHT, nil, self.onRowSelectClick)
    name_btn.row_index = i

    local traits_panel = self:addBevelPanel(228, ry, 142, ROW_HEIGHT, base_col)
    traits_panel:setLabel("", font, "left"):setAutoClip(true)
    local traits_btn = traits_panel:makeButton(0, 0, 142, ROW_HEIGHT, nil, self.onRowSelectClick)
    traits_btn.row_index = i

    local stats_panel = self:addBevelPanel(374, ry, 112, ROW_HEIGHT, base_col)
    stats_panel:setLabel("", font, "center"):setAutoClip(true)
    stats_panel.lowered = true

    local action_panel = self:addBevelPanel(490, ry, 54, ROW_HEIGHT, col_btn)
    action_panel:setLabel("Go To", font, "center"):setAutoClip(true)
    local action_btn = action_panel:makeButton(0, 0, 54, ROW_HEIGHT, nil, self.onRowJumpClick)
    action_btn.row_index = i

    self.rows[i] = {
      medal_panel = medal_panel,
      name_panel = name_panel,
      name_btn = name_btn,
      traits_panel = traits_panel,
      traits_btn = traits_btn,
      stats_panel = stats_panel,
      action_panel = action_panel,
      action_btn = action_btn,
      base_col = base_col,
    }
  end

  -- Scrollbar (zero closure: static class callback)
  self.scrollbar_base = self:addColourPanel(
    548, 112, 22, ROW_STEP * VISIBLE_ROWS - 2,
    col_shadow.red, col_shadow.green, col_shadow.blue
  )
  self.scrollbar = self.scrollbar_base:makeScrollbar(
    col_tab_active, UIStaffHallOfFame.onStaticScroll, 1, 1, VISIBLE_ROWS, 1
  )

  -- Detail / Medal Legend Strip (y = 350, h = 30)
  self.detail_panel = self:addBevelPanel(10, 350, 560, 30, col_detail)
  self.detail_panel:setLabel({ "", "" }, font, "center")
  self.detail_panel.lowered = true

  -- Bottom Action Bar (y = 386, h = 24)
  self.status_panel = self:addBevelPanel(10, 386, 304, 24, col_header)
  self.status_panel:setLabel("Click row or Go To (Ctrl+Shift+T)", font, "center"):setAutoClip(true)
  self.status_panel.lowered = true

  self.inspect_panel = self:addBevelPanel(320, 386, 118, 24, col_btn_dim)
  self.inspect_panel:setLabel("Inspect Staff", font, "center"):setAutoClip(true)
  self.inspect_btn = self.inspect_panel:makeButton(0, 0, 118, 24, nil, self.onInspectSelected)
  self.inspect_btn:setTooltip("Open the individual Staff dialog for the selected employee")

  local btn_close = self:addBevelPanel(444, 386, 126, 24, col_panel)
  btn_close:setLabel("Close (Esc)", font, "center")
  btn_close:makeButton(0, 0, 126, 24, nil, self.close)
    :setTooltip("Close Living Staff Roster and Hall of Fame")

  self:setDefaultPosition(0.5, 0.5)
  self:selectTab(self.active_tab)
end

-- Static scrollbar callback (zero closures for persistance.lua safety)
function UIStaffHallOfFame.onStaticScroll()
  local app = rawget(_G, "TheApp")
  local ui = app and app.ui
  if not ui or not ui.getWindow then return end
  local win = ui:getWindow(UIStaffHallOfFame)
  if win and not win.closed then
    win:renderRows()
  end
end

function UIStaffHallOfFame:onMouseWheel(x, y)
  if self.scrollbar and y and y ~= 0 then
    local cur = self.scrollbar.value or 1
    local max_v = math.max(1, (#self.entries) - VISIBLE_ROWS + 1)
    local next_v = cur - (y > 0 and 1 or -1)
    if next_v < 1 then next_v = 1 end
    if next_v > max_v then next_v = max_v end
    if next_v ~= cur then
      self.scrollbar:setRange(1, math.max(1, #self.entries), VISIBLE_ROWS, next_v)
      self:renderRows()
      return true
    end
  end
  return UIResizable.onMouseWheel(self, x, y)
end

function UIStaffHallOfFame:selectTab(tab_id)
  self.active_tab = tab_id or "hall_of_fame"
  for _, tab in ipairs(TABS) do
    local p = self.tab_panels[tab.id]
    if p then
      local active = (tab.id == self.active_tab)
      setPanelColor(p, active and col_tab_active or col_tab)
      p.lowered = active
    end
  end
  self:refresh(true)
end

function UIStaffHallOfFame:onTabClick(_, btn)
  if btn and btn.tab_id then
    self:selectTab(btn.tab_id)
  end
end

function UIStaffHallOfFame:onRefreshClick()
  self:refresh(false)
end

function UIStaffHallOfFame:getSelectedEntry()
  if not self.selected_key then
    return nil
  end
  for i = 1, #self.entries do
    if self.entries[i].key == self.selected_key then
      return self.entries[i]
    end
  end
  return nil
end

function UIStaffHallOfFame:refresh(reset_scroll)
  if self.closed then return end
  local hosp = self.hospital or (self.ui and self.ui.hospital)
  self.hospital = hosp

  self.entries = Career.getRosterEntries(hosp, self.active_tab)
  local counts = Career.getSummaryCounts(hosp)

  if counts.total == 0 then
    self.summary_panel:setLabel("No staff hired yet - open Hire Staff to inspect candidate traits!")
  else
    local top_txt = counts.top_name
      and string.format("Top: %s (%d)", counts.top_name, counts.top_score)
      or "No scores yet"
    self.summary_panel:setLabel(string.format(
      "Active: %d - Gold: %d, Silver: %d, Bronze: %d - %s",
      counts.total, counts.gold, counts.silver, counts.bronze, top_txt
    ))
  end

  -- Preserve scroll position if possible
  local total = math.max(1, #self.entries)
  local cur_val = reset_scroll and 1 or (self.scrollbar.value or 1)
  local max_start = math.max(1, total - VISIBLE_ROWS + 1)
  if cur_val > max_start then cur_val = max_start end
  if cur_val < 1 then cur_val = 1 end
  self.scrollbar:setRange(1, total, VISIBLE_ROWS, cur_val)

  -- Auto-select first entry if current selection disappeared
  if not self:getSelectedEntry() then
    self.selected_key = self.entries[1] and self.entries[1].key or nil
  end

  self:renderRows()
  self:renderDetailStrip()
end

function UIStaffHallOfFame:renderRows()
  local offset = (self.scrollbar.value or 1) - 1
  local is_hof = (self.active_tab == "hall_of_fame")

  for i = 1, VISIBLE_ROWS do
    local row = self.rows[i]
    local entry = self.entries[i + offset]
    if entry then
      row.medal_panel:setVisible(true)
      row.name_panel:setVisible(true)
      row.traits_panel:setVisible(true)
      row.stats_panel:setVisible(true)
      row.action_panel:setVisible(true)

      local is_sel = (entry.key == self.selected_key)
      local row_col = is_sel and col_row_sel or row.base_col

      local medal_label = entry.medal.short
      if is_hof and entry.rank then
        medal_label = tostring(entry.rank) .. ". " .. entry.medal.short
      end
      setPanelColor(row.medal_panel, entry.medal.accent)
      row.medal_panel:setLabel(medal_label)

      local name_tip = entry.tooltip
      local rec = entry.record
      if rec then
        if rec.honorific then
          name_tip = name_tip .. " - Title: " .. rec.honorific
        end
        if rec.is_protege and rec.trained_by then
          name_tip = name_tip .. " - Trained by " .. rec.trained_by .. " (+15%)"
        end
        if rec.chemistry_note then
          name_tip = name_tip .. " - Note: " .. rec.chemistry_note
        end
      end

      setPanelColor(row.name_panel, row_col)
      row.name_panel:setLabel(entry.name .. " (" .. entry.short_class .. ")")
      row.name_btn:enable(true)
      row.name_btn:setTooltip(name_tip)

      setPanelColor(row.traits_panel, row_col)
      row.traits_panel:setLabel(entry.trait_short)
      row.traits_btn:enable(true)
      row.traits_btn:setTooltip(entry.trait_effects)

      setPanelColor(row.stats_panel, row_col)
      row.stats_panel:setLabel(entry.stats_summary)

      local alive = entry.is_active and Career.isStaffAliveOnMap(entry.staff, self.hospital)
      if alive then
        setPanelColor(row.action_panel, col_btn)
        row.action_panel:setLabel("Go To")
        row.action_btn:enable(true)
        row.action_btn:setTooltip("Center camera on " .. entry.name)
      else
        setPanelColor(row.action_panel, col_btn_dim)
        row.action_panel:setLabel("Past")
        row.action_btn:enable(false)
        row.action_btn:setTooltip("Former staff member (not on hospital floor)")
      end
    else
      row.medal_panel:setVisible(false)
      row.name_panel:setVisible(false)
      row.traits_panel:setVisible(false)
      row.stats_panel:setVisible(false)
      row.action_panel:setVisible(false)
      row.name_btn:enable(false)
      row.traits_btn:enable(false)
      row.action_btn:enable(false)
    end
  end
end

function UIStaffHallOfFame:renderDetailStrip()
  local entry = self:getSelectedEntry()
  if not entry then
    self.detail_panel:setLabel({
      "Medals: Rookie (0+), Bronze Cross (15+), Silver Cross (45+), Gold Cross (100+)",
      "Hire staff to discover their traits and track their hospital careers!",
    })
    setPanelColor(self.inspect_panel, col_btn_dim)
    self.inspect_btn:enable(false)
    return
  end

  local rec = entry.record
  local line1
  if rec and rec.honorific then
    line1 = string.format(
      "%s - %s (%s) - %s (%d) - %s",
      entry.name, rec.honorific, entry.short_class, entry.medal.name, entry.score, entry.years_str
    )
  else
    line1 = string.format(
      "%s (%s) - %s (Score %d) - Service: %s",
      entry.name, entry.class_name, entry.medal.name, entry.score, entry.years_str
    )
  end

  local line2 = entry.compact_effects or Traits.formatCompactEffects(entry.traits)
  if rec and rec.is_protege and rec.trained_by then
    local badge = "Trained by " .. rec.trained_by .. " (+15%)"
    if #badge + #line2 + 3 <= 74 then
      line2 = badge .. " - " .. line2
    else
      line2 = badge .. " - " .. (entry.trait_short or "")
    end
  elseif rec and rec.chemistry_note and rec.chemistry_note ~= "" then
    if #line2 + #rec.chemistry_note + 3 <= 74 then
      line2 = line2 .. " - " .. rec.chemistry_note
    end
  end
  self.detail_panel:setLabel({ line1, line2 })

  local alive = entry.is_active and Career.isStaffAliveOnMap(entry.staff, self.hospital)
  if alive then
    setPanelColor(self.inspect_panel, col_btn)
    self.inspect_btn:enable(true)
  else
    setPanelColor(self.inspect_panel, col_btn_dim)
    self.inspect_btn:enable(false)
  end
end

function UIStaffHallOfFame:jumpToEntry(entry)
  if not entry then return false end
  if not entry.is_active or not Career.isStaffAliveOnMap(entry.staff, self.hospital) then
    if self.ui and self.ui.playSound then
      self.ui:playSound("Wrong2.wav")
    end
    self:refresh(false)
    return false
  end

  local staff = entry.staff
  local map = self.ui and self.ui.app and self.ui.app.map
  if map and map.WorldToScreen and self.ui.scrollMapTo then
    local sx, sy = map:WorldToScreen(staff.tile_x, staff.tile_y)
    local dx, dy = 0, 0
    if staff.th and staff.th.getPosition then
      local ok, px, py = pcall(staff.th.getPosition, staff.th)
      if ok and px and py then
        dx, dy = px, py
      end
    end
    self.ui:scrollMapTo(sx + dx, sy + dy)
    return true
  end
  return false
end

function UIStaffHallOfFame:onRowSelectClick(_, btn)
  if not btn or not btn.row_index then return end
  local idx = btn.row_index + (self.scrollbar.value or 1) - 1
  local entry = self.entries[idx]
  if not entry then return end
  self.selected_key = entry.key
  self:renderRows()
  self:renderDetailStrip()
  if entry.is_active and Career.isStaffAliveOnMap(entry.staff, self.hospital) then
    self:jumpToEntry(entry)
  end
end

function UIStaffHallOfFame:onRowJumpClick(_, btn)
  if not btn or not btn.row_index then return end
  local idx = btn.row_index + (self.scrollbar.value or 1) - 1
  local entry = self.entries[idx]
  if not entry then return end
  self.selected_key = entry.key
  self:renderRows()
  self:renderDetailStrip()
  self:jumpToEntry(entry)
end

function UIStaffHallOfFame:onInspectSelected()
  local entry = self:getSelectedEntry()
  if not entry or not entry.is_active or not Career.isStaffAliveOnMap(entry.staff, self.hospital) then
    if self.ui and self.ui.playSound then
      self.ui:playSound("Wrong2.wav")
    end
    self:refresh(false)
    return
  end
  local UIStaff = rawget(_G, "UIStaff")
  if UIStaff and self.ui then
    self:jumpToEntry(entry)
    self.ui:addWindow(UIStaff(self.ui, entry.staff))
  end
end

function UIStaffHallOfFame:onTick()
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(self.ui) then
    self:close()
    return
  end
  self.refresh_ticks = self.refresh_ticks + 1
  if self.refresh_ticks >= 50 then
    self.refresh_ticks = 0
    self:refresh(false)
  end
  return UIResizable.onTick(self)
end

function UIStaffHallOfFame:afterLoad(old, new)
  self:close()
  UIResizable.afterLoad(self, old, new)
end

return UIStaffHallOfFame
