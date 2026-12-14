-- Native Base-Game Docked Cards for Hospital Director QoL.
-- Docks cleanly onto vanilla UIPatient (Insurance + Live Triage), UIMachine (Auto-Replace),
-- and UIPolicy (Director Automation) via ModLoader.attachDockCard.
-- Uses ModLoader.THEME, header X dismiss buttons, 100% closure-free callbacks, Font01V-safe ASCII.

local state = ModLoader.requireModFile("director_qol", "state.lua")
local triage = ModLoader.requireModFile("director_qol", "triage.lua")
local alerts_audio = ModLoader.requireModFile("director_qol", "alerts_audio.lua")
local unwrapStr = state.unwrapStr
local formatMoney = state.formatMoney

local open_dashboard_fn = nil

-- ============================================================================
-- 1. UIDirectorPatientCard (docked to vanilla UIPatient: 194x172)
-- ============================================================================
class "UIDirectorPatientCard" (UIResizable)

---@type UIDirectorPatientCard
local UIDirectorPatientCard = _G["UIDirectorPatientCard"]

function UIDirectorPatientCard:UIDirectorPatientCard(ui, host_win)
  local T = state.getTheme()
  self:UIResizable(ui, 194, 172, T.bg)
  self.ui = ui
  self.host_win = host_win
  self.patient = host_win and host_win.patient or nil
  self.hospital = ui and ui.hospital or nil
  self.default_button_sound = "selectx.wav"
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.mod_transient = true
  self.feedback_text = ""

  -- Header (y = 6, h = 18) + X dismiss button
  self:addBevelPanel(6, 6, 158, 18, T.header)
    :setLabel("Patient Care"):setAutoClip(true).lowered = true
  self:addBevelPanel(168, 6, 20, 18, T.close_btn):setLabel("X")
    :makeButton(0, 0, 20, 18, nil, self.close)
    :setTooltip("Dismiss Patient Care card for this window")

  -- Payment / Insurance (y = 28, h = 20)
  self.pay_panel = self:addBevelPanel(6, 28, 182, 20, T.neutral):setAutoClip(true)
  self.pay_panel.lowered = true
  self.pay_btn = self.pay_panel:makeButton(0, 0, 182, 20, nil, self.onNoOp)
  self.pay_btn:enable(false)

  -- Condition / Disease (y = 52, h = 20)
  self.cond_panel = self:addBevelPanel(6, 52, 182, 20, T.row):setAutoClip(true)
  self.cond_panel.lowered = true

  -- Cure Room / Diagnosis Stage (y = 76, h = 20)
  self.room_panel = self:addBevelPanel(6, 76, 182, 20, T.panel):setAutoClip(true)
  self.room_panel.lowered = true

  -- Queue Status (y = 100, h = 18)
  self.queue_panel = self:addBevelPanel(6, 100, 182, 18, T.inset):setAutoClip(true)
  self.queue_panel.lowered = true

  -- Side-by-side Action Row: Prioritize + Shortest Q (y = 122, h = 22)
  self.prio_panel = self:addBevelPanel(6, 122, 89, 22, T.btn):setAutoClip(true)
  self.prio_btn = self.prio_panel:makeButton(0, 0, 89, 22, nil, self.onPrioritizeClick)

  self.short_panel = self:addBevelPanel(99, 122, 89, 22, T.btn):setAutoClip(true)
  self.short_btn = self.short_panel:makeButton(0, 0, 89, 22, nil, self.onShortestQueueClick)

  -- Status / Feedback Strip (y = 148, h = 18)
  self.status_panel = self:addBevelPanel(6, 148, 182, 18, T.panel):setAutoClip(true)
  self.status_panel.lowered = true

  self:refresh()
end

function UIDirectorPatientCard:onNoOp()
end

function UIDirectorPatientCard:syncFromHost(host_win)
  if host_win and host_win.patient ~= self.patient then
    self.host_win = host_win
    self.patient = host_win.patient
    self.feedback_text = ""
  end
  self:refresh()
end

function UIDirectorPatientCard:refresh()
  local patient = self.patient
  local hosp = self.hospital or (patient and patient.hospital)
  if not patient or not hosp then
    return
  end
  local T = state.getTheme()

  -- 1. Payment / Insurance
  local ins_idx = patient.insurance_company
  if ins_idx and hosp.insurance and hosp.insurance[ins_idx] then
    local cname = unwrapStr(hosp.insurance[ins_idx], "Insurer " .. tostring(ins_idx))
    self.pay_panel:setLabel("Insured: " .. cname)
    self.pay_panel:setColour(T.accent)
    self.pay_btn:setTooltip("Insured patient: fees billed to " .. cname .. " (paid after 2 months)")
  else
    self.pay_panel:setLabel("Self-Pay (Cash)")
    self.pay_panel:setColour(T.neutral)
    self.pay_btn:setTooltip("Self-paying patient: pays directly at treatment time")
  end

  -- 2. Condition & Cure Room Status
  if patient.dead or patient.going_to_die then
    self.cond_panel:setLabel("Status: Critical")
    self.room_panel:setLabel("Cure: None")
    self.room_panel:setColour(T.danger)
  elseif patient.cured then
    self.cond_panel:setLabel("Status: Cured!")
    self.room_panel:setLabel("Heading home happy")
    self.room_panel:setColour(T.ok)
  elseif patient.diagnosed and patient.disease then
    local dname = unwrapStr(patient.disease.name, patient.disease.id)
    self.cond_panel:setLabel("Dx: " .. dname)
    local req = hosp.checkDiseaseRequirements and hosp:checkDiseaseRequirements(patient.disease.id)
    if not req or ((not req.rooms or #req.rooms == 0) and (not req.staff or next(req.staff) == nil)) then
      self.room_panel:setLabel("Cure Room: BUILT")
      self.room_panel:setColour(T.ok)
    elseif req.rooms and #req.rooms > 0 then
      local any_unres = false
      for _, rid in ipairs(req.rooms) do
        if not (hosp.room_discoveries and hosp.room_discoveries[rid] and hosp:isRoomDiscovered(rid)) then
          any_unres = true
          break
        end
      end
      if any_unres then
        self.room_panel:setLabel("Cure Room: RESEARCH")
        self.room_panel:setColour(T.warn)
      else
        self.room_panel:setLabel("Cure Room: UNBUILT!")
        self.room_panel:setColour(T.danger)
      end
    else
      self.room_panel:setLabel("Cure Room: NEEDS STAFF")
      self.room_panel:setColour(T.warn)
    end
  else
    local raw_prog = patient.diagnosis_progress or 0
    if raw_prog >= 1.0 then
      self.cond_panel:setLabel("Diagnosis Ready (100%)")
      self.room_panel:setLabel("Returning to GP")
      self.room_panel:setColour(T.ok)
    else
      local pct = math.min(99, math.max(0, math.floor(raw_prog * 100 + 0.5)))
      self.cond_panel:setLabel(string.format("Diagnosing... %d%%", pct))
      self.room_panel:setLabel("In diagnosis")
      self.room_panel:setColour(T.panel)
    end
  end

  -- 3. Queue Context & Compact Side-by-Side Action Buttons (zero # glyphs)
  local ctx = triage.getPatientQueueContext(patient)
  if ctx then
    local qname = ctx.room and unwrapStr(ctx.room.room_info and ctx.room.room_info.name, "Room") or "Reception"
    if #qname <= 8 then
      self.queue_panel:setLabel(string.format("Queue: %d of %d (%s)", ctx.pos, ctx.reported_size, qname))
    else
      self.queue_panel:setLabel(string.format("Queue: %d of %d", ctx.pos, ctx.reported_size))
    end
  else
    self.queue_panel:setLabel(patient.going_home and "Leaving hospital" or "Not waiting in queue")
  end

  -- Prioritize button
  if ctx and ctx.can_prioritize then
    self.prio_btn:enable(true)
    self.prio_panel:setLabel("Prioritize")
    self.prio_panel:setColour(T.danger)
    self.prio_btn:setTooltip("Promote this patient immediately to front of their current queue")
  elseif ctx and ctx.is_front then
    self.prio_btn:enable(false)
    self.prio_panel:setLabel("Next in Queue")
    self.prio_panel:setColour(T.ok)
    self.prio_btn:setTooltip("This patient is already next in line")
  else
    self.prio_btn:enable(false)
    self.prio_panel:setLabel("Prioritize")
    self.prio_panel:setColour(T.neutral)
    self.prio_btn:setTooltip("Available when patient is waiting in a queue")
  end

  -- Shortest Queue button
  if ctx and ctx.shorter_room then
    self.short_btn:enable(true)
    self.short_panel:setLabel(string.format("Shortest (%d)", ctx.shorter_load or 0))
    self.short_panel:setColour(T.accent)
    self.short_btn:setTooltip("Move patient to an open identical room with a shorter queue")
  else
    self.short_btn:enable(false)
    self.short_panel:setLabel("Shortest Q")
    self.short_panel:setColour(T.neutral)
    self.short_btn:setTooltip("No open identical room has a shorter queue right now")
  end

  -- Status / Feedback strip
  if self.feedback_text ~= "" then
    self.status_panel:setLabel(self.feedback_text)
  else
    local hp = patient.getAttribute and math.floor((patient:getAttribute("health") or 1) * 100 + 0.5) or 100
    self.status_panel:setLabel(string.format("Health: %d%%", hp))
  end
end

function UIDirectorPatientCard:onPrioritizeClick()
  local ok, msg = triage.prioritizePatient(self.patient)
  self.feedback_text = msg or ""
  if self.ui and self.ui.playSound then
    self.ui:playSound(ok and "selectx.wav" or "wrong2.wav")
  end
  self:refresh()
end

function UIDirectorPatientCard:onShortestQueueClick()
  local ok, msg = triage.movePatientToShortestQueue(self.patient)
  self.feedback_text = msg or ""
  if self.ui and self.ui.playSound then
    self.ui:playSound(ok and "selectx.wav" or "wrong2.wav")
  end
  self:refresh()
end

-- ============================================================================
-- 2. UIDirectorMachineCard (docked to vanilla UIMachine: 194x148)
-- ============================================================================
class "UIDirectorMachineCard" (UIResizable)

---@type UIDirectorMachineCard
local UIDirectorMachineCard = _G["UIDirectorMachineCard"]

function UIDirectorMachineCard:UIDirectorMachineCard(ui, host_win)
  local T = state.getTheme()
  self:UIResizable(ui, 194, 148, T.bg)
  self.ui = ui
  self.host_win = host_win
  self.machine = host_win and host_win.machine or nil
  self.room = host_win and host_win.room or nil
  self.hospital = ui and ui.hospital or nil
  self.default_button_sound = "selectx.wav"
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.mod_transient = true

  -- Header (y = 6, h = 18) + X dismiss button
  self:addBevelPanel(6, 6, 158, 18, T.header)
    :setLabel("Machine Care"):setAutoClip(true).lowered = true
  self:addBevelPanel(168, 6, 20, 18, T.close_btn):setLabel("X")
    :makeButton(0, 0, 20, 18, nil, self.close)
    :setTooltip("Dismiss Machine Care card for this window")

  -- Numeric Health (y = 28, h = 20)
  self.health_panel = self:addBevelPanel(6, 28, 182, 20, T.ok):setAutoClip(true)
  self.health_panel.lowered = true

  -- Replace Cost (y = 52, h = 18)
  self.cost_panel = self:addBevelPanel(6, 52, 182, 18, T.row):setAutoClip(true)
  self.cost_panel.lowered = true

  -- Total Uses & Auto-Replaced Count (y = 74, h = 18)
  self.uses_panel = self:addBevelPanel(6, 74, 182, 18, T.inset):setAutoClip(true)
  self.uses_panel.lowered = true

  -- Call Handyman Button (y = 96, h = 22)
  self.call_panel = self:addBevelPanel(6, 96, 182, 22, T.accent):setAutoClip(true)
  self.call_btn = self.call_panel:makeButton(0, 0, 182, 22, nil, self.onCallHandymanClick)

  -- Auto-Replace under 20% Policy Toggle (y = 122, h = 20)
  self.auto_panel = self:addBevelPanel(6, 122, 182, 20, T.neutral):setAutoClip(true)
  self.auto_btn = self.auto_panel:makeButton(0, 0, 182, 20, nil, self.onToggleAutoReplace)

  self:refresh()
end

function UIDirectorMachineCard:syncFromHost(host_win)
  if host_win then
    self.host_win = host_win
    self.machine = host_win.machine
    self.room = host_win.room
  end
  self:refresh()
end

function UIDirectorMachineCard:refresh()
  local mach = self.machine
  local hosp = self.hospital or (mach and mach.hospital)
  if not mach or not hosp then
    return
  end
  local T = state.getTheme()

  local strength = mach.strength or 1
  local used = mach.times_used or 0
  local rem = mach.getRemainingUses and mach:getRemainingUses() or (strength - used)
  local pct = math.floor(math.max(0, rem) / math.max(1, strength) * 100 + 0.5)

  if rem < 4 then
    self.health_panel:setLabel(string.format("%d of %d (%d%%) SMOKING!", rem, strength, pct))
    self.health_panel:setColour(T.danger)
  elseif pct < 40 then
    self.health_panel:setLabel(string.format("%d of %d uses (%d%%)", rem, strength, pct))
    self.health_panel:setColour(T.warn)
  else
    self.health_panel:setLabel(string.format("%d of %d uses (%d%%)", rem, strength, pct))
    self.health_panel:setColour(T.ok)
  end

  local free_build = hosp.world and hosp.world.free_build_mode
  local prog = hosp.research and hosp.research.research_progress
      and mach.object_type and hosp.research.research_progress[mach.object_type]
  local cost = free_build and 0 or (prog and prog.cost or 0)
  self.cost_panel:setLabel("Replace: " .. formatMoney(cost))

  local total = mach.total_usage or 0
  local auto_n = state.runtime.auto_replaced_count or 0
  self.uses_panel:setLabel(string.format("Uses: %d - Auto: %d", total, auto_n))

  if used > 0 then
    self.call_btn:enable(true)
    self.call_panel:setLabel("Call Handyman")
    self.call_panel:setColour(rem < 4 and T.danger or T.accent)
    self.call_btn:setTooltip("Dispatch a handyman with high priority to repair this machine")
  else
    self.call_btn:enable(false)
    self.call_panel:setLabel("Full Health")
    self.call_panel:setColour(T.neutral)
    self.call_btn:setTooltip("No repair needed right now")
  end

  local on = state.data.policies.auto_replace_machines == true
  self.auto_panel:setLabel(on and "Auto-Replace 20%: ON" or "Auto-Replace 20%: OFF")
  self.auto_panel:setColour(on and T.ok or T.neutral)
  self.auto_btn:setTooltip("Automatically replace idle machines under 20% health (or under 3 uses) when funds allow")
end

function UIDirectorMachineCard:onCallHandymanClick()
  if self.host_win and self.host_win.callHandyman and self.machine and (self.machine.times_used or 0) > 0 then
    self.host_win:callHandyman()
  end
  self:refresh()
end

function UIDirectorMachineCard:onToggleAutoReplace()
  state.data.policies.auto_replace_machines = not state.data.policies.auto_replace_machines
  state.save()
  self:refresh()
end

-- ============================================================================
-- 3. UIDirectorPolicyCard (docked to vanilla UIPolicy fullscreen, sw >= 840)
-- ============================================================================
local POLICY_CARD_ROWS = {
  { key = "auto_queue_rebalance", label = "Queue Rebalance", tip = "Move tail patients to shorter open identical rooms" },
  { key = "emergency_triage", label = "Emergency Triage", tip = "Promote critical under 25% HP and emergency patients" },
  { key = "auto_training", label = "Auto-Training", tip = "Send idle consultants and trainees to Training Room" },
  { key = "auto_raise", label = "Auto-Raise", tip = "Auto-grant reasonable wage raises up to cap" },
  { key = "auto_replace_machines", label = "Auto-Replace 20%", tip = "Auto-replace worn idle machines under 20% health" },
  { key = "auto_send_uncurable", label = "Send Uncurable", tip = "Auto-send home diagnosed patients needing unresearched rooms" },
  { key = "pause_music_on_pause", label = "Pause Music on Pause", tip = "Pause background music automatically when game pauses" },
}

class "UIDirectorPolicyCard" (UIResizable)

---@type UIDirectorPolicyCard
local UIDirectorPolicyCard = _G["UIDirectorPolicyCard"]

function UIDirectorPolicyCard:UIDirectorPolicyCard(ui, host_win)
  local T = state.getTheme()
  local h = 30 + #POLICY_CARD_ROWS * 24 + 32
  self:UIResizable(ui, 206, h, T.bg)
  self.ui = ui
  self.host_win = host_win
  self.hospital = ui and ui.hospital or nil
  self.default_button_sound = "selectx.wav"
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.mod_transient = true

  -- Header (y = 6, h = 18) + X dismiss button
  self:addBevelPanel(6, 6, 170, 18, T.header)
    :setLabel("Director Automation"):setAutoClip(true).lowered = true
  self:addBevelPanel(180, 6, 20, 18, T.close_btn):setLabel("X")
    :makeButton(0, 0, 20, 18, nil, self.close)
    :setTooltip("Dismiss Director Automation card for this window")

  self.row_widgets = {}
  for i, spec in ipairs(POLICY_CARD_ROWS) do
    local ry = 30 + (i - 1) * 24
    local rcol = (i % 2 == 1) and T.row or T.row_alt
    local lp = self:addBevelPanel(6, ry, 146, 20, rcol):setLabel(spec.label, nil, "left"):setAutoClip(true)
    local lb = lp:makeButton(0, 0, 146, 20, nil, self.onPolicyToggleClick):setTooltip(spec.tip)
    lb.policy_key = spec.key

    local tp = self:addBevelPanel(156, ry, 44, 20, T.neutral):setAutoClip(true)
    local tb = tp:makeButton(0, 0, 44, 20, nil, self.onPolicyToggleClick):setTooltip(spec.tip)
    tb.policy_key = spec.key

    self.row_widgets[i] = { key = spec.key, toggle_panel = tp }
  end

  local fy = 30 + #POLICY_CARD_ROWS * 24 + 4
  self:addBevelPanel(6, fy, 194, 22, T.accent):setLabel("Director (Ctrl+F8)"):setAutoClip(true)
    :makeButton(0, 0, 194, 22, nil, self.onOpenDashboardClick)
    :setTooltip("Open full Hospital Director Dashboard (Ctrl+F8)")

  self:refresh()
end

function UIDirectorPolicyCard:refresh()
  local T = state.getTheme()
  local pol = state.data.policies
  for _, w in ipairs(self.row_widgets) do
    local on = pol[w.key] == true
    w.toggle_panel:setLabel(on and "ON" or "OFF")
    w.toggle_panel:setColour(on and T.ok or T.neutral)
  end
end

function UIDirectorPolicyCard:onPolicyToggleClick(_, btn)
  local key = btn and btn.policy_key
  if not key then
    return
  end
  state.data.policies[key] = not state.data.policies[key]
  state.save()
  if key == "pause_music_on_pause" and self.hospital and self.hospital.world then
    alerts_audio.syncMusicWithPause(self.hospital.world)
  end
  self:refresh()
end

function UIDirectorPolicyCard:onOpenDashboardClick()
  local ui = self.ui
  if self.host_win and not self.host_win.closed and self.host_win.close then
    self.host_win:close()
  end
  if open_dashboard_fn and ui then
    open_dashboard_fn(ui, "policies")
  end
end

-- ============================================================================
-- Registration with ModLoader.attachDockCard
-- ============================================================================
local M = {}

function M.install(open_dashboard_cb)
  open_dashboard_fn = open_dashboard_cb
  if not ModLoader or not ModLoader.attachDockCard then
    return
  end

  ModLoader.attachDockCard(state.MOD_ID, {
    host_class = "UIPatient",
    side = "right",
    gap = 8,
    can_dock = function(host_win, ui)
      return host_win and host_win.patient ~= nil and ui and ui.hospital ~= nil
    end,
    create_card = function(host_win, ui)
      return UIDirectorPatientCard(ui, host_win)
    end,
    sync_card = function(card, host_win)
      if card and card.syncFromHost then
        card:syncFromHost(host_win)
      end
    end,
  })

  ModLoader.attachDockCard(state.MOD_ID, {
    host_class = "UIMachine",
    side = "right",
    gap = 8,
    can_dock = function(host_win, ui)
      return host_win and host_win.machine ~= nil and ui and ui.hospital ~= nil
    end,
    create_card = function(host_win, ui)
      return UIDirectorMachineCard(ui, host_win)
    end,
    sync_card = function(card, host_win)
      if card and card.syncFromHost then
        card:syncFromHost(host_win)
      end
    end,
  })

  ModLoader.attachDockCard(state.MOD_ID, {
    host_class = "UIPolicy",
    side = "right",
    gap = 8,
    min_screen_width = 840,
    can_dock = function(host_win, ui)
      return host_win ~= nil and ui and ui.hospital ~= nil
    end,
    create_card = function(host_win, ui)
      return UIDirectorPolicyCard(ui, host_win)
    end,
    sync_card = function(card)
      if card and card.refresh then
        card:refresh()
      end
    end,
  })
end

M.UIDirectorPatientCard = UIDirectorPatientCard
M.UIDirectorMachineCard = UIDirectorMachineCard
M.UIDirectorPolicyCard = UIDirectorPolicyCard

return M
