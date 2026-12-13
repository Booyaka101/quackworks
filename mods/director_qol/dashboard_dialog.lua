-- Hospital Director Dashboard (UIResizable, hotkey F8 + Mods menu).
-- Renders cleanly at ui_scale = 1 (640x480) through ui_scale = 3 (3840x2160).
-- 100% closure-free button/scrollbar callbacks & mod_transient = true for save-game safety.

local state = ModLoader.requireModFile("director_qol", "state.lua")
local analytics = ModLoader.requireModFile("director_qol", "analytics.lua")
local handyman_ai = ModLoader.requireModFile("director_qol", "handyman_ai.lua")
local policies = ModLoader.requireModFile("director_qol", "policies.lua")
local unwrapStr = state.unwrapStr
local plural = state.plural

local col_bg = { red = 154, green = 146, blue = 198 }
local col_caption = { red = 114, green = 106, blue = 162 }
local col_panel = { red = 138, green = 130, blue = 182 }
local col_row = { red = 148, green = 140, blue = 192 }
local col_row_alt = { red = 136, green = 128, blue = 180 }
local col_shadow = { red = 120, green = 112, blue = 166 }

local col_tab = { red = 134, green = 126, blue = 178 }
local col_tab_active = { red = 78, green = 124, blue = 196 }

local col_btn = { red = 96, green = 136, blue = 194 }
local col_ok = { red = 52, green = 148, blue = 78 }
local col_warn = { red = 196, green = 142, blue = 36 }
local col_crit = { red = 198, green = 58, blue = 58 }
local col_neutral = { red = 112, green = 112, blue = 144 }

local VISIBLE_ROWS = 10
local ROW_HEIGHT = 24
local ROW_STEP = 26

local TABS = {
  { id = "unbuilt", label = "Unbuilt Cures", tooltip = "Discovered or active diseases missing cure or diagnosis rooms (#3132)" },
  { id = "alerts", label = "Bottlenecks", tooltip = "Queues, unstaffed rooms, worn machines (under 40%), low-health patients" },
  { id = "vip", label = "VIP Audit", tooltip = "Live checklist of CorsixTH VIP rating criteria & last visit summary (#2657)" },
  { id = "handymen", label = "Handymen", tooltip = "Assign handymen to owned hospital plots & inspect tasks" },
  { id = "policies", label = "Policies", tooltip = "Configure Auto-Training, Auto-Grant Raises (#2649), and Handyman AI" },
}

class "UIDirectorDashboard" (UIResizable)

---@type UIDirectorDashboard
local UIDirectorDashboard = _G["UIDirectorDashboard"]

function UIDirectorDashboard:UIDirectorDashboard(ui, initial_tab)
  self:UIResizable(ui, 580, 420, col_bg)
  self.ui = ui
  self.hospital = ui.hospital
  self.default_button_sound = "selectx.wav"
  self.modal_class = "director_dashboard"
  self.esc_closes = true
  self.resizable = false
  self.mod_transient = true

  self.active_tab = initial_tab or "unbuilt"
  self.items = {}
  self.refresh_tick = 0

  -- Header Bar (y = 8, h = 22)
  self:addBevelPanel(10, 8, 446, 22, col_caption):setLabel("Hospital Director Dashboard (F8)"):setAutoClip(true).lowered = true

  self:addBevelPanel(462, 8, 74, 22, col_btn):setLabel("Refresh")
    :makeButton(0, 0, 74, 22, nil, self.onRefreshClick)
    :setTooltip("Refresh all hospital diagnostics immediately")

  self:addBevelPanel(542, 8, 28, 22, col_crit):setLabel("X")
    :makeButton(0, 0, 28, 22, nil, self.close)
    :setTooltip("Close Hospital Director Dashboard (Esc)")

  -- Tab Bar (y = 36, h = 22)
  self.tab_panels = {}
  self.tab_buttons = {}
  for idx, tab in ipairs(TABS) do
    local tx = 10 + (idx - 1) * 113
    local panel = self:addBevelPanel(tx, 36, 108, 22, col_tab):setLabel(tab.label):setAutoClip(true)
    local btn = panel:makeButton(0, 0, 108, 22, nil, self.onTabClick):setTooltip(tab.tooltip)
    btn.tab_id = tab.id
    self.tab_panels[tab.id] = panel
    self.tab_buttons[tab.id] = btn
  end

  -- Top Summary Strip (y = 64, h = 22)
  self.summary_panel = self:addBevelPanel(10, 64, 560, 22, col_panel):setAutoClip(true)
  self.summary_panel.lowered = true

  -- List View (used by unbuilt, alerts, vip, handymen): y = 92 .. 350
  self.list_rows = {}
  for i = 1, VISIBLE_ROWS do
    local ry = 92 + (i - 1) * ROW_STEP
    local base_col = (i % 2 == 1) and col_row or col_row_alt

    local badge_panel = self:addBevelPanel(10, ry, 64, ROW_HEIGHT, col_neutral):setAutoClip(true)
    badge_panel.lowered = true

    local main_panel = self:addBevelPanel(78, ry, 362, ROW_HEIGHT, base_col):setAutoClip(true)
    local main_btn = main_panel:makeButton(0, 0, 362, ROW_HEIGHT, nil, self.onRowMainClick)
    main_btn.row_index = i

    local action_panel = self:addBevelPanel(444, ry, 100, ROW_HEIGHT, col_panel):setAutoClip(true)
    local action_btn = action_panel:makeButton(0, 0, 100, ROW_HEIGHT, nil, self.onRowActionClick)
    action_btn.row_index = i

    self.list_rows[i] = {
      badge_panel = badge_panel,
      main_panel = main_panel,
      main_btn = main_btn,
      action_panel = action_panel,
      action_btn = action_btn,
      base_col = base_col,
    }
  end

  self.scrollbar_base = self:addColourPanel(550, 92, 20, ROW_STEP * VISIBLE_ROWS - 2,
    col_shadow.red, col_shadow.green, col_shadow.blue)
  self.scrollbar = self.scrollbar_base:makeScrollbar(col_bg, UIDirectorDashboard.onStaticScroll, 1, 1, VISIBLE_ROWS, 1)

  -- Policies View (used by policies tab): y = 92 .. 354
  self.policy_widgets = {}
  self:buildPoliciesView()

  -- Footer Hint / Last VIP Strip (y = 360, h = 22)
  self.footer_panel = self:addBevelPanel(10, 360, 560, 22, col_panel):setAutoClip(true)
  self.footer_panel.lowered = true

  -- Bottom Status & Close Bar (y = 388, h = 24)
  self.status_panel = self:addBevelPanel(10, 388, 434, 24, col_caption):setAutoClip(true)
  self.status_panel.lowered = true

  self:addBevelPanel(450, 388, 120, 24, col_bg):setLabel("Close (Esc)")
    :makeButton(0, 0, 120, 24, nil, self.close)
    :setTooltip("Close Hospital Director Dashboard")

  self:setDefaultPosition(0.5, 0.5)
  self:selectTab(self.active_tab)
end

-- Helper to register a policy widget (panel + optional button) for clean show/hide toggling
function UIDirectorDashboard:trackPolicyWidget(panel, btn)
  self.policy_widgets[#self.policy_widgets + 1] = { panel = panel, btn = btn }
  return panel, btn
end

function UIDirectorDashboard:buildPoliciesView()
  -- Card 1: Auto-Training (y = 94, h = 48)
  local p1 = self:addBevelPanel(10, 94, 560, 48, col_row)
  p1.lowered = true
  self:trackPolicyWidget(p1)

  local l1a = self:addBevelPanel(16, 98, 336, 18, col_row):setLabel("Auto-Training (Assign Idle Consultant & Trainees)", nil, "left"):setAutoClip(true)
  l1a.lowered = true
  self:trackPolicyWidget(l1a)

  self.pol_train_info = self:addBevelPanel(16, 118, 336, 18, col_panel):setLabel("", nil, "left"):setAutoClip(true)
  self.pol_train_info.lowered = true
  self:trackPolicyWidget(self.pol_train_info)

  local t1p = self:addBevelPanel(358, 102, 98, 30, col_ok):setLabel("OFF")
  local t1b = t1p:makeButton(0, 0, 98, 30, nil, self.onPolicyToggle)
    :setTooltip("Periodically assign idle Consultants & trainees to built Training Rooms")
  t1b.policy_key = "auto_training"
  self.pol_train_panel = t1p
  self:trackPolicyWidget(t1p, t1b)

  local a1p = self:addBevelPanel(462, 102, 102, 30, col_btn):setLabel("Assign Now")
  local a1b = a1p:makeButton(0, 0, 102, 30, nil, self.onAutoTrainNow)
    :setTooltip("Immediately check Training Rooms and dispatch idle Consultant and trainees")
  self:trackPolicyWidget(a1p, a1b)

  -- Card 2: Auto-Grant Wage Raises #2649 (y = 148, h = 48)
  local p2 = self:addBevelPanel(10, 148, 560, 48, col_row_alt)
  p2.lowered = true
  self:trackPolicyWidget(p2)

  local l2a = self:addBevelPanel(16, 152, 336, 18, col_row_alt):setLabel("Auto-Grant Wage Raises (#2649)", nil, "left"):setAutoClip(true)
  l2a.lowered = true
  self:trackPolicyWidget(l2a)

  self.pol_raise_info = self:addBevelPanel(16, 172, 336, 18, col_panel):setLabel("", nil, "left"):setAutoClip(true)
  self.pol_raise_info.lowered = true
  self:trackPolicyWidget(self.pol_raise_info)

  local t2p = self:addBevelPanel(358, 156, 98, 30, col_ok):setLabel("OFF")
  local t2b = t2p:makeButton(0, 0, 98, 30, nil, self.onPolicyToggle)
    :setTooltip("Auto-grants pay raises within cap when hospital balance is over $1000")
  t2b.policy_key = "auto_raise"
  self.pol_raise_panel = t2p
  self:trackPolicyWidget(t2p, t2b)

  local c2p = self:addBevelPanel(462, 156, 102, 30, col_btn):setLabel("Cap: +15%")
  local c2b = c2p:makeButton(0, 0, 102, 30, nil, self.onCycleRaiseCap)
    :setTooltip("Click to cycle maximum % raise auto-granted (larger requests still prompt)")
  self.pol_raise_cap_panel = c2p
  self:trackPolicyWidget(c2p, c2b)

  -- Card 3: Urgent Machine Repair Priority (y = 202, h = 46)
  local p3 = self:addBevelPanel(10, 202, 560, 46, col_row)
  p3.lowered = true
  self:trackPolicyWidget(p3)

  local l3a = self:addBevelPanel(16, 206, 440, 18, col_row):setLabel("Urgent Machine Repair Priority (under 30% Strength)", nil, "left"):setAutoClip(true)
  l3a.lowered = true
  self:trackPolicyWidget(l3a)

  local l3b = self:addBevelPanel(16, 226, 440, 16, col_panel):setLabel("Handymen fix smoking or worn machines before watering plants or sweeping.", nil, "left"):setAutoClip(true)
  l3b.lowered = true
  self:trackPolicyWidget(l3b)

  local t3p = self:addBevelPanel(462, 210, 102, 30, col_ok):setLabel("ON")
  local t3b = t3p:makeButton(0, 0, 102, 30, nil, self.onPolicyToggle)
    :setTooltip("Prioritize urgent machine repairs ahead of watering plants")
  t3b.policy_key = "urgent_repair_priority"
  self.pol_repair_panel = t3p
  self:trackPolicyWidget(t3p, t3b)

  -- Card 4: Smart Handyman Parcel Zoning (y = 254, h = 46)
  local p4 = self:addBevelPanel(10, 254, 560, 46, col_row_alt)
  p4.lowered = true
  self:trackPolicyWidget(p4)

  local l4a = self:addBevelPanel(16, 258, 440, 18, col_row_alt):setLabel("Smart Handyman Parcel Zoning", nil, "left"):setAutoClip(true)
  l4a.lowered = true
  self:trackPolicyWidget(l4a)

  local l4b = self:addBevelPanel(16, 278, 440, 16, col_panel):setLabel("Zoned handymen stay in their assigned plot (rescue unassigned smoking machines if idle).", nil, "left"):setAutoClip(true)
  l4b.lowered = true
  self:trackPolicyWidget(l4b)

  local t4p = self:addBevelPanel(462, 262, 102, 30, col_ok):setLabel("ON")
  local t4b = t4p:makeButton(0, 0, 102, 30, nil, self.onPolicyToggle)
    :setTooltip("Enable smart parcel zoning behavior (assign zones in the Handymen tab)")
  t4b.policy_key = "parcel_zoning_enabled"
  self.pol_zone_panel = t4p
  self:trackPolicyWidget(t4p, t4b)

  -- Card 5: Drug Casebook Bulk Bar #2316 (y = 306, h = 46)
  local p5 = self:addBevelPanel(10, 306, 560, 46, col_row)
  p5.lowered = true
  self:trackPolicyWidget(p5)

  local l5a = self:addBevelPanel(16, 310, 336, 18, col_row):setLabel("Drug Casebook Bulk Price Controls (#2316)", nil, "left"):setAutoClip(true)
  l5a.lowered = true
  self:trackPolicyWidget(l5a)

  local l5b = self:addBevelPanel(16, 330, 336, 16, col_panel):setLabel("Show docked -10%, 100%, +10%, Fair Max bar in Drug Casebook.", nil, "left"):setAutoClip(true)
  l5b.lowered = true
  self:trackPolicyWidget(l5b)

  local t5p = self:addBevelPanel(358, 314, 98, 30, col_ok):setLabel("ON")
  local t5b = t5p:makeButton(0, 0, 98, 30, nil, self.onPolicyToggle)
    :setTooltip("Toggle the bulk pricing companion toolbar in the Drug Casebook")
  t5b.policy_key = "casebook_bulk_bar"
  self.pol_casebook_panel = t5p
  self:trackPolicyWidget(t5p, t5b)

  local o5p = self:addBevelPanel(462, 314, 102, 30, col_btn):setLabel("Open Casebook")
  local o5b = o5p:makeButton(0, 0, 102, 30, nil, self.onOpenCasebook)
    :setTooltip("Open Drug Casebook now to adjust all disease prices")
  self:trackPolicyWidget(o5p, o5b)
end

function UIDirectorDashboard:setViewMode(is_policies)
  -- Show/hide list rows & scrollbar
  for i = 1, VISIBLE_ROWS do
    local row = self.list_rows[i]
    row.badge_panel:setVisible(not is_policies)
    row.main_panel:setVisible(not is_policies)
    row.action_panel:setVisible(not is_policies)
    if is_policies then
      row.main_btn:enable(false)
      row.action_btn:enable(false)
    end
  end
  self.scrollbar_base:setVisible(not is_policies)
  self.scrollbar.slider:setVisible(not is_policies)
  self.scrollbar.visible = not is_policies
  self.scrollbar.enabled = not is_policies

  -- Show/hide policy cards
  for _, w in ipairs(self.policy_widgets) do
    w.panel:setVisible(is_policies)
    if w.btn then
      w.btn:enable(is_policies)
    end
  end
end

function UIDirectorDashboard:selectTab(tab_id)
  self.active_tab = tab_id
  for _, tab in ipairs(TABS) do
    local panel = self.tab_panels[tab.id]
    local active = (tab.id == tab_id)
    panel:setColour(active and col_tab_active or col_tab)
    panel.lowered = active
  end
  self.scrollbar:setRange(1, 1, VISIBLE_ROWS, 1)
  self:refreshData()
end

function UIDirectorDashboard:onTabClick(_, btn)
  if btn and btn.tab_id then
    self:selectTab(btn.tab_id)
  end
end

function UIDirectorDashboard:onRefreshClick()
  self:refreshData()
end

function UIDirectorDashboard.onStaticScroll()
  local ui = TheApp and TheApp.ui
  if not ui then
    return
  end
  local win = ui:getWindow(UIDirectorDashboard)
  if win and not win.closed then
    win:renderListRows()
  end
end

function UIDirectorDashboard:onMouseWheel(x, y)
  if self.active_tab ~= "policies" and self:hitTest(self.cursor_x, self.cursor_y) then
    local sb = self.scrollbar
    local max_top = math.max(1, sb.max_value - sb.page_size + 1)
    local new_val = sb.value + (y > 0 and -1 or 1)
    if new_val < 1 then new_val = 1 end
    if new_val > max_top then new_val = max_top end
    if new_val ~= sb.value then
      sb:setRange(1, sb.max_value, sb.page_size, new_val)
      self:renderListRows()
      return true
    end
  end
  return UIResizable.onMouseWheel(self, x, y)
end

function UIDirectorDashboard:refreshData()
  local hosp = self.hospital
  if not hosp then
    return
  end

  -- Update bottom quick status bar
  local bal = math.floor(hosp.balance or 0)
  local rep = math.floor(hosp.reputation or 0)
  local staff_n = hosp.staff and #hosp.staff or 0
  local pat_n = hosp:countPatients()
  self.status_panel:setLabel(string.format("Balance: $%d - Rep: %d - Staff: %d - Patients: %d", bal, rep, staff_n, pat_n))

  local tab = self.active_tab
  if tab == "policies" then
    self:setViewMode(true)
    self:renderPoliciesTab()
    return
  end

  self:setViewMode(false)
  self.items = {}

  if tab == "unbuilt" then
    local unbuilt = analytics.getUnbuiltCureRooms(hosp)
    local total_pts = 0
    for _, item in ipairs(unbuilt) do
      total_pts = total_pts + item.patient_count
      local room_names = {}
      local any_researched = false
      for _, mr in ipairs(item.missing_rooms) do
        room_names[#room_names + 1] = unwrapStr(mr.name, mr.id) .. (mr.researched and "" or " (Research)")
        if mr.researched then
          any_researched = true
        end
      end
      local text = unwrapStr(item.disease_name, item.disease_id) .. ": "
      if #room_names > 0 then
        text = text .. table.concat(room_names, ", ")
      end
      if #item.missing_staff > 0 then
        if #room_names > 0 then text = text .. " - " end
        text = text .. "Hire: " .. table.concat(item.missing_staff, ", ")
      end

      local badge = "STAFF"
      local badge_col = col_warn
      if #item.missing_rooms > 0 then
        if any_researched then
          badge = item.is_diag_only and "DIAG" or "BUILD"
          badge_col = item.patient_count > 0 and col_crit or col_warn
        else
          badge = "RES."
          badge_col = col_neutral
        end
      end

      self.items[#self.items + 1] = {
        badge = badge,
        badge_col = badge_col,
        text = text,
        action_label = item.patient_count > 0 and (tostring(item.patient_count) .. " waiting") or "0 waiting",
        action_col = item.patient_count > 0 and col_crit or col_panel,
        clickable_main = false,
        clickable_action = false,
      }
    end

    if #unbuilt == 0 then
      self.summary_panel:setLabel("All discovered & active diseases have required cure rooms & staff!")
      self.summary_panel:setColour(col_ok)
    else
      self.summary_panel:setLabel(string.format("%s uncurable - %s affected",
        plural(#unbuilt, "disease"), plural(total_pts, "active patient")))
      self.summary_panel:setColour(total_pts > 0 and col_crit or col_warn)
    end
    self.footer_panel:setLabel("BUILD: build room, RES.: research needed, STAFF: hire specialist.")

  elseif tab == "alerts" then
    local alerts = analytics.getBottlenecksAndAlerts(hosp)
    local crit_n, warn_n = 0, 0
    for _, a in ipairs(alerts) do
      if a.severity == 1 then crit_n = crit_n + 1 else warn_n = warn_n + 1 end
      self.items[#self.items + 1] = {
        badge = a.badge,
        badge_col = a.severity == 1 and col_crit or col_warn,
        text = "(" .. a.category .. ") " .. a.title,
        action_label = "Locate",
        action_col = col_btn,
        clickable_main = true,
        clickable_action = true,
        target_type = a.target_type,
        target = a.target,
        tooltip = a.detail .. " (Click to jump camera)",
      }
    end

    if #alerts == 0 then
      self.summary_panel:setLabel("Hospital running smoothly - zero bottlenecks or machine alerts!")
      self.summary_panel:setColour(col_ok)
    else
      self.summary_panel:setLabel(string.format("%d Critical, %d Warning (Queues, Staff, Machines under 40%%, Low HP)", crit_n, warn_n))
      self.summary_panel:setColour(crit_n > 0 and col_crit or col_warn)
    end
    self.footer_panel:setLabel("Click any row or Locate to jump camera to room, machine, or patient.")

  elseif tab == "vip" then
    local audit = analytics.getVipAuditBreakdown(hosp, state.getLastVipReport(hosp))
    for _, c in ipairs(audit.checks) do
      local bcol = col_neutral
      if c.status == "PASS" then bcol = col_ok
      elseif c.status == "OK" then bcol = col_btn
      elseif c.status == "WARN" then bcol = col_warn
      elseif c.status == "FAIL" then bcol = col_crit
      end
      local imp_str
      if c.impact < 0 then
        imp_str = string.format("%d (Good)", c.impact)
      elseif c.impact == 0 then
        imp_str = "0 (Even)"
      else
        imp_str = string.format("+%d (Bad)", c.impact)
      end
      self.items[#self.items + 1] = {
        badge = c.status,
        badge_col = bcol,
        text = c.name .. ": " .. c.value,
        action_label = imp_str,
        action_col = bcol,
        clickable_main = false,
        clickable_action = false,
      }
    end

    local tier = audit.est_rating <= 7 and "Award Tier (1-7)" or "Below Award (8-15)"
    local visit_txt = audit.active_vip and (", VIP ON SITE: " .. unwrapStr(audit.active_vip.name, "VIP")) or ""
    self.summary_panel:setLabel(string.format("Est. VIP Rating: %d of 15 (1 Best) - %s%s", audit.est_rating, tier, visit_txt))
    self.summary_panel:setColour(audit.est_rating <= 7 and col_ok or (audit.est_rating <= 10 and col_warn or col_crit))

    local last = audit.last_report
    if last then
      self.footer_panel:setLabel(string.format("Last VIP: %s - %d of 15, +$%d, Rep %+d, Litter %d (Y%d M%d)",
        unwrapStr(last.name, "VIP"), last.rating, last.cash, last.rep, last.litter or 0, last.year or 1, last.month or 1))
    else
      self.footer_panel:setLabel("No VIP visits yet. Rating 1-7 wins cash and rep (1 is best).")
    end

  elseif tab == "handymen" then
    local Handyman = rawget(_G, "Handyman")
    local handymen = {}
    if Handyman and hosp.staff then
      for _, s in ipairs(hosp.staff) do
        if class.is(s, Handyman) and not s.fired then
          handymen[#handymen + 1] = s
        end
      end
    end

    for _, h in ipairs(handymen) do
      local name = unwrapStr(h.profile and h.profile:getFullName(), "Handyman")
      local fatigue = math.floor((h:getAttribute("fatigue") or 0) * 100 + 0.5)
      local status = "Idle"
      if h.going_to_staffroom then
        status = "Resting"
      elseif h.task and h.task.object and h.task.object.object_type then
        status = "Task: " .. unwrapStr(h.task.object.object_type.name, h.task.object.object_type.id)
      elseif h.dynamic_text then
        local dtxt = unwrapStr(h.dynamic_text, "")
        if dtxt ~= "" then
          status = dtxt
        end
      end

      local cur_parcel = 0
      if h.tile_x and h.tile_y and hosp.world and hosp.world.map then
        cur_parcel = hosp.world.map.th:getCellFlags(h.tile_x, h.tile_y).parcelId or 0
      end

      local zone_nr = h.parcelNr or 0
      local zone_lbl = handyman_ai.getParcelLabel(zone_nr)

      self.items[#self.items + 1] = {
        badge = "P" .. tostring(cur_parcel),
        badge_col = (zone_nr ~= 0 and cur_parcel == zone_nr) and col_ok or col_neutral,
        text = string.format("%s - Fat %d%% - %s", name, fatigue, status),
        action_label = zone_lbl,
        action_col = zone_nr == 0 and col_btn or col_ok,
        clickable_main = true,
        clickable_action = true,
        target_type = "entity",
        target = h,
        handyman = h,
        tooltip = "Click to scroll camera to " .. name,
        action_tooltip = "Click to cycle assigned plot (All Plots or owned plots)",
      }
    end

    local plot_list = {}
    if hosp.ownedPlots then
      for _, pid in ipairs(hosp.ownedPlots) do
        plot_list[#plot_list + 1] = tostring(pid)
      end
    end
    local urgent_str = state.data.policies.urgent_repair_priority and "ON" or "OFF"
    self.summary_panel:setLabel(string.format("%s - Owned Plots: %s - Urgent Repair: %s",
      plural(#handymen, "Handyman", "Handymen"), #plot_list > 0 and table.concat(plot_list, ", ") or "1", urgent_str))
    self.summary_panel:setColour(col_panel)
    self.footer_panel:setLabel("Click Plot button to cycle zone, or click name to jump camera.")
  end

  local max_val = math.max(1, #self.items)
  self.scrollbar:setRange(1, max_val, VISIBLE_ROWS, math.min(self.scrollbar.value or 1, max_val))
  self:renderListRows()
end

function UIDirectorDashboard:renderListRows()
  local offset = (self.scrollbar.value or 1) - 1
  for i = 1, VISIBLE_ROWS do
    local row = self.list_rows[i]
    local item = self.items[i + offset]
    if item then
      row.badge_panel:setVisible(true)
      row.main_panel:setVisible(true)
      row.action_panel:setVisible(true)

      row.badge_panel:setLabel(item.badge or "")
      row.badge_panel:setColour(item.badge_col or col_neutral)

      row.main_btn:enable(true)
      row.main_panel:setLabel(item.text or "", nil, "left")
      row.main_panel:setColour(row.base_col)
      if item.tooltip then
        row.main_btn:setTooltip(item.tooltip)
      else
        row.main_btn.tooltip = nil
      end
      if not item.clickable_main then
        row.main_btn:enable(false)
        row.main_panel:setColour(row.base_col)
      end

      row.action_btn:enable(true)
      row.action_panel:setLabel(item.action_label or "")
      row.action_panel:setColour(item.action_col or col_panel)
      if item.action_tooltip then
        row.action_btn:setTooltip(item.action_tooltip)
      else
        row.action_btn.tooltip = nil
      end
      if not item.clickable_action then
        row.action_btn:enable(false)
        row.action_panel:setColour(item.action_col or col_panel)
      end
    else
      row.badge_panel:setVisible(false)
      row.main_panel:setVisible(false)
      row.action_panel:setVisible(false)
      row.main_btn:enable(false)
      row.action_btn:enable(false)
    end
  end
end

local function styleToggle(panel, enabled)
  panel:setLabel(enabled and "ON" or "OFF")
  panel:setColour(enabled and col_ok or col_neutral)
end

function UIDirectorDashboard:renderPoliciesTab()
  local pol = state.data.policies
  styleToggle(self.pol_train_panel, pol.auto_training)
  styleToggle(self.pol_raise_panel, pol.auto_raise)
  styleToggle(self.pol_repair_panel, pol.urgent_repair_priority)
  styleToggle(self.pol_zone_panel, pol.parcel_zoning_enabled)
  styleToggle(self.pol_casebook_panel, pol.casebook_bulk_bar)

  self.pol_train_info:setLabel(policies.getTrainingSummary(self.hospital), nil, "left")
  self.pol_raise_cap_panel:setLabel(policies.getRaiseCapLabel())

  local raise_txt = string.format("Auto-granted this session: %d", state.runtime.auto_raise_count or 0)
  if state.runtime.auto_raise_last then
    raise_txt = raise_txt .. " (Last: " .. state.runtime.auto_raise_last .. ")"
  end
  self.pol_raise_info:setLabel(raise_txt, nil, "left")

  local active_n = 0
  if pol.auto_training then active_n = active_n + 1 end
  if pol.auto_raise then active_n = active_n + 1 end
  if pol.urgent_repair_priority then active_n = active_n + 1 end
  if pol.parcel_zoning_enabled then active_n = active_n + 1 end
  if pol.casebook_bulk_bar then active_n = active_n + 1 end

  self.summary_panel:setLabel(string.format("Director Policies: %d of 5 enabled (saved automatically)", active_n))
  self.summary_panel:setColour(col_panel)
  self.footer_panel:setLabel("Settings auto-save via ModLoader without modifying vanilla saves.")
end

function UIDirectorDashboard:scrollToTarget(item)
  if not item or not item.target or not self.ui or not self.ui.app or not self.ui.app.map then
    return false
  end
  local target = item.target
  local world = self.hospital and self.hospital.world
  if item.target_type == "room" then
    local room_alive = target.x and target.y and target.width and target.height and not target.crashed
    if room_alive and world and world.rooms then
      local found = (target.id and world.rooms[target.id] == target)
      if not found then
        for _, r in pairs(world.rooms) do
          if r == target then found = true; break end
        end
      end
      room_alive = found
    end
    if not room_alive then
      self.ui:playSound("Wrong2.wav")
      self:refreshData()
      return false
    end
    local sx, sy = self.ui.app.map:WorldToScreen(target.x + target.width / 2, target.y + target.height / 2)
    self.ui:scrollMapTo(sx, sy)
    return true
  elseif item.target_type == "entity" then
    local ent_alive = target.tile_x and target.tile_y and not target.dead and not target.fired and not target.destroyed
    if ent_alive and target.hospital ~= nil and target.hospital ~= self.hospital then
      ent_alive = false
    end
    if not ent_alive then
      self.ui:playSound("Wrong2.wav")
      self:refreshData()
      return false
    end
    local sx, sy = self.ui.app.map:WorldToScreen(target.tile_x, target.tile_y)
    local px, py = 0, 0
    if target.th and target.th.getSecondaryMarker then
      local ok, mx, my = pcall(target.th.getSecondaryMarker, target.th)
      if ok then
        px, py = mx or 0, my or 0
      end
    end
    self.ui:scrollMapTo(sx + px, sy + py)
    return true
  end
  return false
end

function UIDirectorDashboard:onRowMainClick(_, btn)
  if not btn or not btn.row_index then
    return
  end
  local idx = btn.row_index + (self.scrollbar.value or 1) - 1
  local item = self.items[idx]
  if not item then
    return
  end
  if item.clickable_main then
    self:scrollToTarget(item)
  end
end

function UIDirectorDashboard:onRowActionClick(_, btn)
  if not btn or not btn.row_index then
    return
  end
  local idx = btn.row_index + (self.scrollbar.value or 1) - 1
  local item = self.items[idx]
  if not item then
    return
  end
  if self.active_tab == "handymen" and item.handyman then
    local hm = item.handyman
    if hm.fired or hm.dead or hm.hospital ~= self.hospital then
      self.ui:playSound("Wrong2.wav")
      self:refreshData()
      return
    end
    handyman_ai.cycleHandymanParcel(self.hospital, hm)
    self:refreshData()
  elseif self.active_tab == "alerts" then
    self:scrollToTarget(item)
  end
end

function UIDirectorDashboard:onPolicyToggle(_, btn)
  if not btn or not btn.policy_key then
    return
  end
  local key = btn.policy_key
  state.data.policies[key] = not state.data.policies[key]
  state.save()
  self:renderPoliciesTab()
end

function UIDirectorDashboard:onCycleRaiseCap()
  policies.cycleRaiseCap()
  self:renderPoliciesTab()
end

function UIDirectorDashboard:onAutoTrainNow()
  local assigned = policies.runAutoTraining(self.hospital)
  self:renderPoliciesTab()
  if assigned > 0 then
    ModLoader.notify(self.ui, string.format("Auto-Training dispatched %s to Training Room.", plural(assigned, "doctor")))
  else
    self.ui:playSound("Wrong2.wav")
  end
end

function UIDirectorDashboard:onOpenCasebook()
  local UICasebook = rawget(_G, "UICasebook")
  if UICasebook and self.ui then
    self:close()
    self.ui:addWindow(UICasebook(self.ui))
  end
end

function UIDirectorDashboard:onTick()
  self.refresh_tick = self.refresh_tick + 1
  -- Refresh live metrics roughly once per second (~50 UI ticks)
  if self.refresh_tick >= 50 then
    self.refresh_tick = 0
    if self.active_tab ~= "policies" then
      self:refreshData()
    else
      self:renderPoliciesTab()
    end
  end
  return UIResizable.onTick(self)
end

return UIDirectorDashboard
