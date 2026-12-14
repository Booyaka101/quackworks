-- Hospital Director Dashboard (UIResizable, hotkey F8 + Mods menu).
-- Renders cleanly at ui_scale = 1 (640x480) through ui_scale = 3 (3840x2160).
-- 100% closure-free button/scrollbar callbacks & mod_transient = true for save-game safety.

local state = ModLoader.requireModFile("director_qol", "state.lua")
local analytics = ModLoader.requireModFile("director_qol", "analytics.lua")
local handyman_ai = ModLoader.requireModFile("director_qol", "handyman_ai.lua")
local policies = ModLoader.requireModFile("director_qol", "policies.lua")
local alerts_audio = ModLoader.requireModFile("director_qol", "alerts_audio.lua")
local architect = ModLoader.requireModFile("director_qol", "architect.lua")
local unwrapStr = state.unwrapStr
local plural = state.plural
local formatMoney = state.formatMoney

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
  { id = "unbuilt", label = "Unbuilt", tooltip = "Discovered or active diseases missing cure or diagnosis rooms (#3132)" },
  { id = "alerts", label = "Alerts", tooltip = "Queues, unstaffed rooms, worn machines (under 40%), low-health patients" },
  { id = "vip", label = "VIP Audit", tooltip = "Live checklist of CorsixTH VIP rating criteria & last visit summary (#2657)" },
  { id = "handymen", label = "Handymen", tooltip = "Assign handymen to owned hospital plots & inspect tasks" },
  { id = "policies", label = "Policies", tooltip = "Configure Traffic, Triage, Badges, Radar, Auto-Pause & Audio QoL" },
  { id = "rules", label = "Rules", tooltip = "Smart Auto-Hire targets, Patient Flow, Earthquakes, Emergencies & Sandbox" },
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

  -- Tab Bar (y = 36, h = 22): 6 tabs x 90px + 5 gaps x 4px = 560px
  self.tab_panels = {}
  self.tab_buttons = {}
  for idx, tab in ipairs(TABS) do
    local tx = 10 + (idx - 1) * 94
    local panel = self:addBevelPanel(tx, 36, 90, 22, col_tab):setLabel(tab.label):setAutoClip(true)
    local btn = panel:makeButton(0, 0, 90, 22, nil, self.onTabClick):setTooltip(tab.tooltip)
    btn.tab_id = tab.id
    self.tab_panels[tab.id] = panel
    self.tab_buttons[tab.id] = btn
  end

  -- Top Summary Strip (y = 64, h = 22)
  self.summary_panel = self:addBevelPanel(10, 64, 560, 22, col_panel):setAutoClip(true)
  self.summary_panel.lowered = true

  -- Unified Scrollable List View (used by ALL 5 tabs): y = 92 .. 350
  self.list_rows = {}
  for i = 1, VISIBLE_ROWS do
    local ry = 92 + (i - 1) * ROW_STEP
    local base_col = (i % 2 == 1) and col_row or col_row_alt

    local badge_panel = self:addBevelPanel(10, ry, 64, ROW_HEIGHT, col_neutral):setAutoClip(true)
    local badge_btn = badge_panel:makeButton(0, 0, 64, ROW_HEIGHT, nil, self.onRowBadgeClick)
    badge_btn.row_index = i

    local main_panel = self:addBevelPanel(78, ry, 362, ROW_HEIGHT, base_col):setAutoClip(true)
    local main_btn = main_panel:makeButton(0, 0, 362, ROW_HEIGHT, nil, self.onRowMainClick)
    main_btn.row_index = i

    local action_panel = self:addBevelPanel(444, ry, 100, ROW_HEIGHT, col_panel):setAutoClip(true)
    local action_btn = action_panel:makeButton(0, 0, 100, ROW_HEIGHT, nil, self.onRowActionClick)
    action_btn.row_index = i

    self.list_rows[i] = {
      badge_panel = badge_panel,
      badge_btn = badge_btn,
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
  if self:hitTest(self.cursor_x, self.cursor_y) then
    local sb = self.scrollbar
    local max_top = math.max(1, sb.max_value - sb.page_size + 1)
    local new_val = sb.value + (y > 0 and -1 or 1)
    if new_val < 1 then new_val = 1 end
    if new_val > max_top then new_val = max_top end
    if new_val ~= sb.value then
      sb:setRange(1, sb.max_value, sb.page_size, new_val)
      self:renderListRows()
    end
    return true
  end
  return UIResizable.onMouseWheel(self, x, y)
end

local function makePolicyRow(pol, key, label, tooltip, action_kind, action_label, action_tooltip)
  local enabled = not not pol[key]
  return {
    badge = enabled and "ON" or "OFF",
    badge_col = enabled and col_ok or col_neutral,
    clickable_badge = true,
    text = label,
    action_label = action_label or (enabled and "Disable" or "Enable"),
    action_col = action_label and col_btn or (enabled and col_ok or col_neutral),
    clickable_main = true,
    clickable_action = true,
    policy_key = key,
    action_kind = action_kind or "toggle",
    tooltip = tooltip,
    action_tooltip = action_tooltip or tooltip,
  }
end

function UIDirectorDashboard:buildPolicyItems(hosp)
  local pol = state.data.policies
  local rt = state.runtime
  local items = {}

  items[#items + 1] = makePolicyRow(pol, "auto_queue_rebalance",
    string.format("Auto Queue Rebalance - %d moved", rt.rebalanced_count or 0),
    "Reroute back-of-queue patients to shorter staffed rooms of the same type")

  items[#items + 1] = makePolicyRow(pol, "emergency_triage",
    string.format("Emergency Triage Priority - %d rescued", rt.triaged_count or 0),
    "Promote critical (under 25% HP) and emergency patients to the front of queues")

  items[#items + 1] = makePolicyRow(pol, "auto_training",
    "Auto-Training - " .. policies.getTrainingSummary(hosp),
    "Periodically dispatch idle Consultants and trainees to built Training Rooms",
    "auto_train_now", "Assign Now",
    "Immediately check Training Rooms and dispatch idle Consultant and trainees")

  local raise_tip = "Auto-grants pay raises within cap when balance is over $1000"
  if rt.auto_raise_last then
    raise_tip = raise_tip .. " - Last: " .. rt.auto_raise_last
  end
  items[#items + 1] = makePolicyRow(pol, "auto_raise",
    string.format("Auto-Grant Raises (#2649) - %d granted", rt.auto_raise_count or 0),
    raise_tip,
    "cycle_raise_cap", policies.getRaiseCapLabel(),
    "Click to cycle maximum % raise auto-granted (larger requests still prompt)")

  items[#items + 1] = makePolicyRow(pol, "urgent_repair_priority",
    "Urgent Machine Repair (under 30%)",
    "Handymen fix smoking or worn machines before watering plants or sweeping")

  items[#items + 1] = makePolicyRow(pol, "auto_replace_machines",
    string.format("Auto-Replace Machines (under 20%%) - %d done", rt.auto_replaced_count or 0),
    "Automatically replace idle worn machines under 20% health (or under 3 uses) when funds allow")

  items[#items + 1] = makePolicyRow(pol, "auto_send_uncurable",
    string.format("Auto-Send Uncurable - %d sent home", rt.auto_sent_uncurable or 0),
    "Automatically send home diagnosed patients whose cure room is unbuilt and unresearched")

  items[#items + 1] = makePolicyRow(pol, "parcel_zoning_enabled",
    "Smart Handyman Parcel Zoning",
    "Zoned handymen stay in assigned plots (rescue unassigned smoking machines if idle)")

  items[#items + 1] = makePolicyRow(pol, "overhead_room_badges",
    "Overhead Room & Infected Badges",
    "Draw world-space NO DOC, SMOKING, QUEUE 5+ and Epidemic Infected badges")

  items[#items + 1] = makePolicyRow(pol, "epidemic_radar",
    "Live Epidemic Containment Radar",
    "Show non-blocking Epidemic Radar panel with jump-to-patient and syringe controls")

  items[#items + 1] = makePolicyRow(pol, "casebook_bulk_bar",
    "Drug Casebook Bulk Bar (#2316)",
    "Show docked -10%, 100%, +10%, Fair Max bar in Drug Casebook",
    "open_casebook", "Casebook",
    "Open Drug Casebook now to adjust all disease prices")

  items[#items + 1] = makePolicyRow(pol, "autopause_emergency",
    "Auto-Pause: Emergency Arrival",
    "Automatically pause the game once when a new emergency arrives")

  items[#items + 1] = makePolicyRow(pol, "autopause_epidemic",
    "Auto-Pause: Epidemic Outbreak",
    "Automatically pause the game once when an epidemic breaks out")

  items[#items + 1] = makePolicyRow(pol, "autopause_vip",
    "Auto-Pause: VIP Arrival",
    "Automatically pause the game once when a VIP visitor arrives")

  items[#items + 1] = makePolicyRow(pol, "autopause_smoking_machine",
    "Auto-Pause: Machine Smoking",
    "Automatically pause once when a machine drops under 4 uses and starts smoking")

  items[#items + 1] = makePolicyRow(pol, "pause_music_on_pause",
    "Pause Music on Game Pause (#3140)",
    "Automatically pause and resume background music when the game pauses")

  items[#items + 1] = makePolicyRow(pol, "focus_loss_mute",
    "Auto-Mute on Focus Loss (#2370)",
    "Mute game audio when alt-tabbed out and restore exact prior state on return")

  items[#items + 1] = makePolicyRow(pol, "focus_loss_pause",
    "Auto-Pause on Focus Loss (#2370)",
    "Pause the game when alt-tabbed out and restore prior speed on return")

  return items
end

function UIDirectorDashboard:buildRulesItems(hosp)
  local pol = state.data.policies
  local rt = state.runtime
  local items = {}

  local hire_tip = "Automatically hire staff up to your target minimums when funds allow"
  if rt.auto_hire_last then
    hire_tip = hire_tip .. " - Last: " .. rt.auto_hire_last
  end
  items[#items + 1] = makePolicyRow(pol, "auto_hire_enabled",
    string.format("Smart Auto-Hire - %d hired", rt.auto_hired_count or 0),
    hire_tip,
    "auto_hire_now", "Hire Now",
    "Run Auto-Hire check immediately for any staff below target minimum")

  items[#items + 1] = makePolicyRow(pol, "auto_hire_avoid_drawbacks",
    "Auto-Hire: Avoid Drawback Traits",
    "Skip candidates with Living Staff drawback traits when clean applicants exist")

  for _, spec in ipairs(architect.STAFF_SPECS) do
    local target = pol[spec.policy_key] or 0
    items[#items + 1] = {
      badge = target > 0 and ("MIN " .. tostring(target)) or "OFF",
      badge_col = target > 0 and col_ok or col_neutral,
      text = "Auto-Hire Target: " .. spec.class_name .. "s",
      action_label = "Set: " .. tostring(target),
      action_col = col_btn,
      clickable_badge = false,
      clickable_main = true,
      clickable_action = true,
      action_kind = "cycle_min_staff",
      rule_key = spec.policy_key,
      rule_max = spec.max_val,
      tooltip = "Click to cycle minimum " .. spec.class_name .. " count (0 disables)",
      action_tooltip = "Click to increment target minimum (wraps back to 0)",
    }
  end

  items[#items + 1] = {
    badge = architect.getFlowLabel(),
    badge_col = math.abs((pol.rules_flow_mult or 1.0) - 1.0) > 0.01 and col_warn or col_ok,
    text = "Hospital Rule: Patient Flow Multiplier",
    action_label = "Cycle Flow",
    action_col = col_btn,
    clickable_badge = false,
    clickable_main = true,
    clickable_action = true,
    action_kind = "cycle_flow",
    tooltip = "Scale monthly patient arrival rate (0.5x, 1.0x, 1.5x, 2.0x)",
    action_tooltip = "Click to cycle patient flow multiplier and update spawns now",
  }

  local eq_on = pol.rules_earthquakes ~= false
  items[#items + 1] = {
    badge = eq_on and "ON" or "OFF",
    badge_col = eq_on and col_ok or col_neutral,
    text = "Hospital Rule: Earthquakes",
    action_label = eq_on and "Enabled" or "Disabled",
    action_col = eq_on and col_ok or col_neutral,
    clickable_badge = true,
    clickable_main = true,
    clickable_action = true,
    action_kind = "toggle_earthquakes",
    tooltip = "Enable or disable map earthquakes for this hospital",
    action_tooltip = "Click to toggle earthquakes ON or OFF",
  }

  local em_on = pol.rules_emergencies ~= false
  items[#items + 1] = {
    badge = em_on and "ON" or "OFF",
    badge_col = em_on and col_ok or col_neutral,
    text = "Hospital Rule: Emergencies",
    action_label = em_on and "Enabled" or "Disabled",
    action_col = em_on and col_ok or col_neutral,
    clickable_badge = true,
    clickable_main = true,
    clickable_action = true,
    action_kind = "toggle_emergencies",
    tooltip = "Enable or disable incoming helicopter emergency waves",
    action_tooltip = "Click to toggle emergencies ON or OFF",
  }

  items[#items + 1] = {
    badge = "SANDBOX",
    badge_col = col_warn,
    text = "Sandbox: Unlock All Level Rooms",
    action_label = "Unlock All",
    action_col = col_btn,
    clickable_badge = false,
    clickable_main = true,
    clickable_action = true,
    action_kind = "unlock_all_rooms",
    tooltip = "Discover all locked cure and diagnosis rooms on this level for sandbox play",
    action_tooltip = "Click to immediately unlock all rooms on this level",
  }

  return items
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
  self.items = {}

  if tab == "unbuilt" then
    local unbuilt = analytics.getUnbuiltCureRooms(hosp)
    local total_pts = 0
    for _, item in ipairs(unbuilt) do
      total_pts = total_pts + item.patient_count
      local room_names = {}
      local any_researched = false
      for _, mr in ipairs(item.missing_rooms) do
        local rtxt = unwrapStr(mr.name, mr.id)
        if not mr.researched then
          rtxt = rtxt .. " (Res.)"
        elseif mr.build_cost and mr.build_cost > 0 then
          rtxt = rtxt .. " (" .. formatMoney(mr.build_cost) .. ")"
        end
        room_names[#room_names + 1] = rtxt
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
          badge = item.is_diag_only and "DIAG" or "CURE"
          badge_col = item.patient_count > 0 and col_crit or col_warn
        else
          badge = "RES."
          badge_col = col_neutral
        end
      end

      local action_lbl = "0 waiting"
      local action_col = col_panel
      if item.patient_count > 0 then
        action_lbl = tostring(item.patient_count) .. " waiting"
        action_col = col_crit
      elseif (item.turned_away or 0) > 0 then
        action_lbl = tostring(item.turned_away) .. " lost"
        action_col = col_warn
      elseif item.build_cost and item.build_cost > 0 then
        action_lbl = formatMoney(item.build_cost)
      end

      local tip = string.format("%s - %s waiting, %d turned away",
        item.is_diag_only and "Diagnosis Room needed" or "Cure Room needed",
        plural(item.patient_count, "patient"), item.turned_away or 0)
      if item.build_cost and item.build_cost > 0 then
        tip = tip .. ", Cost: " .. formatMoney(item.build_cost)
      end

      self.items[#self.items + 1] = {
        badge = badge,
        badge_col = badge_col,
        text = text,
        action_label = action_lbl,
        action_col = action_col,
        clickable_main = false,
        clickable_action = false,
        tooltip = tip,
      }
    end

    if #unbuilt == 0 then
      self.summary_panel:setLabel("All discovered diseases have cure rooms and staff!")
      self.summary_panel:setColour(col_ok)
    else
      self.summary_panel:setLabel(string.format("%s uncurable - %s affected",
        plural(#unbuilt, "disease"), plural(total_pts, "active patient")))
      self.summary_panel:setColour(total_pts > 0 and col_crit or col_warn)
    end
    self.footer_panel:setLabel("CURE: cure room, DIAG: diag room, RES.: research, STAFF: hire.")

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
    local visit_txt = audit.active_vip and (", VIP: " .. unwrapStr(audit.active_vip.name, "VIP")) or ""
    self.summary_panel:setLabel(string.format("Est. VIP: %d of 15 (1 Best) - %s%s", audit.est_rating, tier, visit_txt))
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

    local workloads = analytics.getHandymanPlotWorkloads(hosp)

    for _, h in ipairs(handymen) do
      local name = unwrapStr(h.profile and h.profile:getFullName(), "Handyman")
      local fatigue = math.floor((h:getAttribute("fatigue") or 0) * 100 + 0.5)
      local status = "Idle"
      if h.going_to_staffroom then
        status = "Resting"
      elseif h.task and h.task.object and h.task.object.object_type then
        status = unwrapStr(h.task.object.object_type.name, h.task.object.object_type.id)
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
      local wl = workloads[zone_nr] or { repairing = 0, watering = 0, cleaning = 0, total = 0 }
      local load_str = string.format("%dr %dp %dl", wl.repairing, wl.watering, wl.cleaning)

      local p_rep = math.floor(((h.getPriority and h:getPriority("repairing")) or 0.33) * 100 + 0.5)
      local p_wat = math.floor(((h.getPriority and h:getPriority("watering")) or 0.33) * 100 + 0.5)
      local p_cln = math.floor(((h.getPriority and h:getPriority("cleaning")) or 0.33) * 100 + 0.5)
      local tip = string.format("%s (%s) - R:%d%% W:%d%% C:%d%% - Zone open: %d rep, %d plt, %d lit",
        name, status, p_rep, p_wat, p_cln, wl.repairing, wl.watering, wl.cleaning)

      self.items[#self.items + 1] = {
        badge = "P" .. tostring(cur_parcel),
        badge_col = (zone_nr ~= 0 and cur_parcel == zone_nr) and col_ok or col_neutral,
        text = string.format("%s (%d%%) - %s - %s", name, fatigue, load_str, status),
        action_label = zone_lbl,
        action_col = zone_nr == 0 and col_btn or col_ok,
        clickable_main = true,
        clickable_action = true,
        target_type = "entity",
        target = h,
        handyman = h,
        tooltip = tip,
        action_tooltip = "Click to cycle assigned plot (All Plots or owned plots)",
      }
    end

    local tot = workloads[0] or { repairing = 0, watering = 0, cleaning = 0, total = 0 }
    local plot_list = {}
    if hosp.ownedPlots then
      for _, pid in ipairs(hosp.ownedPlots) do
        plot_list[#plot_list + 1] = tostring(pid)
      end
    end
    local plot_summary
    if #plot_list == 0 then
      plot_summary = "Plot 1"
    elseif #plot_list <= 4 then
      plot_summary = "Plots " .. table.concat(plot_list, ", ")
    else
      plot_summary = tostring(#plot_list) .. " plots"
    end
    self.summary_panel:setLabel(string.format("%s - Open: %dr %dp %dl (%s)",
      plural(#handymen, "Handyman", "Handymen"), tot.repairing, tot.watering, tot.cleaning, plot_summary))
    self.summary_panel:setColour(col_panel)
    self.footer_panel:setLabel("Zone open: r=rep, p=plant, l=litter. Click Plot or name.")

  elseif tab == "policies" then
    self.items = self:buildPolicyItems(hosp)
    local active_n = 0
    for _, item in ipairs(self.items) do
      if item.policy_key and state.data.policies[item.policy_key] then
        active_n = active_n + 1
      end
    end
    local rt = state.runtime
    self.summary_panel:setLabel(string.format("Policies: %d of %d active - Rebalanced %d, Triaged %d, Auto-Paused %d",
      active_n, #self.items, rt.rebalanced_count or 0, rt.triaged_count or 0, rt.autopause_count or 0))
    self.summary_panel:setColour(col_panel)
    self.footer_panel:setLabel("Click any row to toggle. Scroll for Auto-Pause and Audio QoL.")

  elseif tab == "rules" then
    self.items = self:buildRulesItems(hosp)
    local pol = state.data.policies
    self.summary_panel:setLabel(string.format("Auto-Hire: %s - Flow: %s - Quakes: %s - Emerg: %s",
      pol.auto_hire_enabled and "ON" or "OFF",
      architect.getFlowLabel(),
      pol.rules_earthquakes ~= false and "ON" or "OFF",
      pol.rules_emergencies ~= false and "ON" or "OFF"))
    self.summary_panel:setColour(col_panel)
    self.footer_panel:setLabel("Configure Auto-Hire targets, trait safety, flow rate, and sandbox rules.")
  end

  local max_val = math.max(1, #self.items)
  local max_top = math.max(1, max_val - VISIBLE_ROWS + 1)
  local cur_val = math.min(self.scrollbar.value or 1, max_top)
  self.scrollbar:setRange(1, max_val, VISIBLE_ROWS, cur_val)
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

      row.badge_btn:enable(true)
      row.badge_panel:setLabel(item.badge or "")
      row.badge_panel:setColour(item.badge_col or col_neutral)
      if item.clickable_badge then
        row.badge_panel.lowered = false
        if item.tooltip then
          row.badge_btn:setTooltip(item.tooltip)
        else
          row.badge_btn.tooltip = nil
        end
      else
        row.badge_btn:enable(false)
        row.badge_panel.lowered = true
        row.badge_panel:setColour(item.badge_col or col_neutral)
        row.badge_btn.tooltip = nil
      end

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
      row.badge_btn:enable(false)
      row.main_btn:enable(false)
      row.action_btn:enable(false)
    end
  end
end

function UIDirectorDashboard:togglePolicyKey(key)
  if not key then
    return
  end
  state.data.policies[key] = not state.data.policies[key]
  state.save()
  if (key == "pause_music_on_pause" or key == "focus_loss_mute") and self.hospital and self.hospital.world then
    alerts_audio.syncMusicWithPause(self.hospital.world)
  end
  self:refreshData()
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

function UIDirectorDashboard:onRowBadgeClick(_, btn)
  if not btn or not btn.row_index then
    return
  end
  local idx = btn.row_index + (self.scrollbar.value or 1) - 1
  local item = self.items[idx]
  if not item then
    return
  end
  if self.active_tab == "policies" and item.policy_key then
    self:togglePolicyKey(item.policy_key)
  elseif self.active_tab == "rules" then
    self:handleRuleItemAction(item)
  end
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
  if self.active_tab == "policies" and item.policy_key then
    self:togglePolicyKey(item.policy_key)
  elseif self.active_tab == "rules" then
    self:handleRuleItemAction(item)
  elseif item.clickable_main then
    self:scrollToTarget(item)
  end
end

function UIDirectorDashboard:handleRuleItemAction(item)
  if not item then
    return
  end
  local world = self.hospital and self.hospital.world
  if item.action_kind == "cycle_min_staff" and item.rule_key then
    architect.cycleMinStaff(item.rule_key, item.rule_max)
    self:refreshData()
  elseif item.action_kind == "cycle_flow" then
    architect.cycleFlowMultiplier(world)
    self:refreshData()
  elseif item.action_kind == "toggle_earthquakes" then
    architect.toggleEarthquakes(world)
    self:refreshData()
  elseif item.action_kind == "toggle_emergencies" then
    architect.toggleEmergencies()
    self:refreshData()
  elseif item.action_kind == "unlock_all_rooms" then
    local n, block_reason = architect.unlockAllRooms(self.hospital)
    self:refreshData()
    if ModLoader and ModLoader.notify then
      if block_reason == "roguelite_locked" then
        ModLoader.notify(self.ui, "Unlock All Rooms is disabled during Roguelite Draft mode (draft rooms with Ctrl+Shift+4).")
      elseif n > 0 then
        ModLoader.notify(self.ui, string.format("Sandbox: Unlocked %s on this level!", plural(n, "room")))
      end
    end
  elseif item.policy_key then
    self:togglePolicyKey(item.policy_key)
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
  elseif self.active_tab == "policies" then
    if item.action_kind == "auto_train_now" then
      self:onAutoTrainNow()
    elseif item.action_kind == "cycle_raise_cap" then
      policies.cycleRaiseCap()
      self:refreshData()
    elseif item.action_kind == "open_casebook" then
      self:onOpenCasebook()
    elseif item.policy_key then
      self:togglePolicyKey(item.policy_key)
    end
  elseif self.active_tab == "rules" then
    if item.action_kind == "auto_hire_now" then
      local n = architect.runAutoHire(self.hospital)
      self:refreshData()
      if n > 0 and ModLoader and ModLoader.notify then
        ModLoader.notify(self.ui, string.format("Auto-Hire recruited %s.", plural(n, "staff member")))
      elseif n == 0 then
        self.ui:playSound("Wrong2.wav")
      end
    else
      self:handleRuleItemAction(item)
    end
  end
end

function UIDirectorDashboard:onAutoTrainNow()
  local assigned = policies.runAutoTraining(self.hospital)
  self:refreshData()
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
    self:refreshData()
  end
  return UIResizable.onTick(self)
end

return UIDirectorDashboard
