-- Native Base-Game Docked Cards for Hospital Director QoL.
-- Docks cleanly onto vanilla UIPatient (#2064 + Live Triage), UIMachine (Auto-Replace),
-- and UIPolicy (Director Automation) via ModLoader.attachDockCard.
-- 100% closure-free callbacks, Font01V-safe ASCII, and save-safe (mod_transient = true).

local state = ModLoader.requireModFile("director_qol", "state.lua")
local triage = ModLoader.requireModFile("director_qol", "triage.lua")
local alerts_audio = ModLoader.requireModFile("director_qol", "alerts_audio.lua")
local unwrapStr = state.unwrapStr
local formatMoney = state.formatMoney

local col_bg = { red = 154, green = 146, blue = 198 }
local col_caption = { red = 114, green = 106, blue = 162 }
local col_panel = { red = 138, green = 130, blue = 182 }
local col_row = { red = 148, green = 140, blue = 192 }
local col_btn = { red = 96, green = 136, blue = 194 }
local col_ok = { red = 52, green = 148, blue = 78 }
local col_warn = { red = 196, green = 142, blue = 36 }
local col_crit = { red = 198, green = 58, blue = 58 }
local col_neutral = { red = 112, green = 112, blue = 144 }
local col_insured = { red = 62, green = 132, blue = 168 }

local open_dashboard_fn = nil

-- ============================================================================
-- 1. UIDirectorPatientCard (docked to vanilla UIPatient: #2064 + Live Triage)
-- ============================================================================
class "UIDirectorPatientCard" (UIResizable)

---@type UIDirectorPatientCard
local UIDirectorPatientCard = _G["UIDirectorPatientCard"]

function UIDirectorPatientCard:UIDirectorPatientCard(ui, host_win)
  self:UIResizable(ui, 212, 226, col_bg)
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

  -- Header (y = 8, h = 20)
  self:addBevelPanel(8, 8, 196, 20, col_caption)
    :setLabel("Director Patient Care"):setAutoClip(true).lowered = true

  -- Payment / Insurance (#2064) (y = 34, h = 22)
  self.pay_panel = self:addBevelPanel(8, 34, 196, 22, col_neutral):setAutoClip(true)
  self.pay_panel.lowered = true
  self.pay_btn = self.pay_panel:makeButton(0, 0, 196, 22, nil, self.onNoOp)
  self.pay_btn:enable(false)

  -- Condition / Disease (y = 60, h = 22)
  self.cond_panel = self:addBevelPanel(8, 60, 196, 22, col_row):setAutoClip(true)
  self.cond_panel.lowered = true

  -- Cure Room Status (y = 86, h = 22)
  self.room_panel = self:addBevelPanel(8, 86, 196, 22, col_panel):setAutoClip(true)
  self.room_panel.lowered = true

  -- Queue Status (y = 112, h = 20)
  self.queue_panel = self:addBevelPanel(8, 112, 196, 20, col_panel):setAutoClip(true)
  self.queue_panel.lowered = true

  -- 1-Click Priority Triage (y = 138, h = 24)
  self.prio_panel = self:addBevelPanel(8, 138, 196, 24, col_btn):setAutoClip(true)
  self.prio_btn = self.prio_panel:makeButton(0, 0, 196, 24, nil, self.onPrioritizeClick)

  -- 1-Click Shortest Queue (y = 166, h = 24)
  self.short_panel = self:addBevelPanel(8, 166, 196, 24, col_btn):setAutoClip(true)
  self.short_btn = self.short_panel:makeButton(0, 0, 196, 24, nil, self.onShortestQueueClick)

  -- Status / Feedback Strip (y = 196, h = 22)
  self.status_panel = self:addBevelPanel(8, 196, 196, 22, col_caption):setAutoClip(true)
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

  -- 1. Payment / Insurance (#2064)
  local ins_idx = patient.insurance_company
  if ins_idx and hosp.insurance and hosp.insurance[ins_idx] then
    local cname = unwrapStr(hosp.insurance[ins_idx], "Insurer " .. tostring(ins_idx))
    self.pay_panel:setLabel("Insured: " .. cname)
    self.pay_panel:setColour(col_insured)
    self.pay_btn:setTooltip("Insured patient: fees billed to " .. cname .. " (paid after 2 months)")
  else
    self.pay_panel:setLabel("Self-Pay (Cash)")
    self.pay_panel:setColour(col_neutral)
    self.pay_btn:setTooltip("Self-paying patient: pays directly at treatment time")
  end

  -- 2. Condition & Cure Room Status
  if patient.dead or patient.going_to_die then
    self.cond_panel:setLabel("Status: Critical")
    self.room_panel:setLabel("Cure: None")
    self.room_panel:setColour(col_crit)
  elseif patient.cured then
    self.cond_panel:setLabel("Status: Cured!")
    self.room_panel:setLabel("Heading home happy")
    self.room_panel:setColour(col_ok)
  elseif patient.diagnosed and patient.disease then
    local dname = unwrapStr(patient.disease.name, patient.disease.id)
    self.cond_panel:setLabel("Dx: " .. dname)
    local req = hosp.checkDiseaseRequirements and hosp:checkDiseaseRequirements(patient.disease.id)
    if not req or ((not req.rooms or #req.rooms == 0) and (not req.staff or next(req.staff) == nil)) then
      self.room_panel:setLabel("Cure Room: BUILT")
      self.room_panel:setColour(col_ok)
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
        self.room_panel:setColour(col_warn)
      else
        self.room_panel:setLabel("Cure Room: UNBUILT!")
        self.room_panel:setColour(col_crit)
      end
    else
      self.room_panel:setLabel("Cure Room: NEEDS STAFF")
      self.room_panel:setColour(col_warn)
    end
  else
    local pct = math.min(100, math.floor((patient.diagnosis_progress or 0) * 100 + 0.5))
    self.cond_panel:setLabel(string.format("Diagnosing... %d%%", pct))
    self.room_panel:setLabel("Awaiting diagnosis")
    self.room_panel:setColour(col_panel)
  end

  -- 3. Queue Context & Action Buttons
  local ctx = triage.getPatientQueueContext(patient)
  if ctx then
    local qname = ctx.room and unwrapStr(ctx.room.room_info and ctx.room.room_info.name, "Room") or "Reception"
    if #qname <= 9 then
      self.queue_panel:setLabel(string.format("Queue: #%d of %d (%s)", ctx.pos, ctx.reported_size, qname))
    else
      self.queue_panel:setLabel(string.format("Queue: #%d of %d", ctx.pos, ctx.reported_size))
    end
  else
    self.queue_panel:setLabel(patient.going_home and "Leaving hospital" or "Not waiting in queue")
  end

  -- Priority Triage button
  if ctx and ctx.can_prioritize then
    self.prio_btn:enable(true)
    self.prio_panel:setLabel("Priority Triage (#1)")
    self.prio_panel:setColour(col_crit)
    self.prio_btn:setTooltip("Promote this patient immediately to front of their current queue")
  elseif ctx and ctx.is_front then
    self.prio_btn:enable(false)
    self.prio_panel:setLabel("Already #1 in Queue")
    self.prio_panel:setColour(col_ok)
    self.prio_btn:setTooltip("This patient is already next in line")
  else
    self.prio_btn:enable(false)
    self.prio_panel:setLabel("Priority Triage")
    self.prio_panel:setColour(col_neutral)
    self.prio_btn:setTooltip("Available when patient is waiting in a queue")
  end

  -- Shortest Queue button
  if ctx and ctx.shorter_room then
    self.short_btn:enable(true)
    self.short_panel:setLabel(string.format("Shortest Queue (Q:%d)", ctx.shorter_load or 0))
    self.short_panel:setColour(col_btn)
    self.short_btn:setTooltip("Move patient to an open identical room with a shorter queue")
  else
    self.short_btn:enable(false)
    self.short_panel:setLabel("No Shorter Queue")
    self.short_panel:setColour(col_neutral)
    self.short_btn:setTooltip("No open identical room has a shorter queue right now")
  end

  -- Feedback strip
  if self.feedback_text ~= "" then
    self.status_panel:setLabel(self.feedback_text)
  else
    local hp = patient.getAttribute and math.floor((patient:getAttribute("health") or 1) * 100 + 0.5) or 100
    self.status_panel:setLabel(string.format("Health: %d%% - Director QoL", hp))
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
-- 2. UIDirectorMachineCard (docked to vanilla UIMachine: Health & Auto-Replace)
-- ============================================================================
class "UIDirectorMachineCard" (UIResizable)

---@type UIDirectorMachineCard
local UIDirectorMachineCard = _G["UIDirectorMachineCard"]

function UIDirectorMachineCard:UIDirectorMachineCard(ui, host_win)
  self:UIResizable(ui, 212, 182, col_bg)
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

  -- Header (y = 8, h = 20)
  self:addBevelPanel(8, 8, 196, 20, col_caption)
    :setLabel("Director Machine Care"):setAutoClip(true).lowered = true

  -- Numeric Health (y = 34, h = 22)
  self.health_panel = self:addBevelPanel(8, 34, 196, 22, col_ok):setAutoClip(true)
  self.health_panel.lowered = true

  -- Replace Cost & Lifetime Uses (y = 60, h = 22)
  self.cost_panel = self:addBevelPanel(8, 60, 196, 22, col_row):setAutoClip(true)
  self.cost_panel.lowered = true

  -- Total Uses / Auto-Replaced Count (y = 86, h = 20)
  self.uses_panel = self:addBevelPanel(8, 86, 196, 20, col_panel):setAutoClip(true)
  self.uses_panel.lowered = true

  -- Call Handyman Button (y = 112, h = 26)
  self.call_panel = self:addBevelPanel(8, 112, 196, 26, col_btn):setAutoClip(true)
  self.call_btn = self.call_panel:makeButton(0, 0, 196, 26, nil, self.onCallHandymanClick)

  -- Auto-Replace <20% Policy Toggle (y = 144, h = 28)
  self.auto_panel = self:addBevelPanel(8, 144, 196, 28, col_neutral):setAutoClip(true)
  self.auto_btn = self.auto_panel:makeButton(0, 0, 196, 28, nil, self.onToggleAutoReplace)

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

  local strength = mach.strength or 1
  local used = mach.times_used or 0
  local rem = mach.getRemainingUses and mach:getRemainingUses() or (strength - used)
  local pct = math.floor(math.max(0, rem) / math.max(1, strength) * 100 + 0.5)

  if rem < 4 then
    self.health_panel:setLabel(string.format("%d of %d (%d%%) SMOKING!", rem, strength, pct))
    self.health_panel:setColour(col_crit)
  elseif pct < 40 then
    self.health_panel:setLabel(string.format("%d of %d uses (%d%%)", rem, strength, pct))
    self.health_panel:setColour(col_warn)
  else
    self.health_panel:setLabel(string.format("%d of %d uses (%d%%)", rem, strength, pct))
    self.health_panel:setColour(col_ok)
  end

  local free_build = hosp.world and hosp.world.free_build_mode
  local prog = hosp.research and hosp.research.research_progress
      and mach.object_type and hosp.research.research_progress[mach.object_type]
  local cost = free_build and 0 or (prog and prog.cost or 0)
  self.cost_panel:setLabel("Replace Cost: " .. formatMoney(cost))

  local total = mach.total_usage or 0
  local auto_n = state.runtime.auto_replaced_count or 0
  self.uses_panel:setLabel(string.format("Lifetime: %d - Auto: %d", total, auto_n))

  if used > 0 then
    self.call_btn:enable(true)
    self.call_panel:setLabel("Call Handyman Now")
    self.call_panel:setColour(rem < 4 and col_crit or col_btn)
    self.call_btn:setTooltip("Dispatch a handyman with high priority to repair this machine")
  else
    self.call_btn:enable(false)
    self.call_panel:setLabel("Machine at Full Health")
    self.call_panel:setColour(col_neutral)
    self.call_btn:setTooltip("No repair needed right now")
  end

  local on = state.data.policies.auto_replace_machines == true
  self.auto_panel:setLabel(on and "Auto-Replace 20%: ON" or "Auto-Replace 20%: OFF")
  self.auto_panel:setColour(on and col_ok or col_neutral)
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
  { key = "pause_music_on_pause", label = "Pause Music #3140", tip = "Pause background music automatically when game pauses" },
}

class "UIDirectorPolicyCard" (UIResizable)

---@type UIDirectorPolicyCard
local UIDirectorPolicyCard = _G["UIDirectorPolicyCard"]

function UIDirectorPolicyCard:UIDirectorPolicyCard(ui, host_win)
  local h = 36 + #POLICY_CARD_ROWS * 28 + 38
  self:UIResizable(ui, 216, h, col_bg)
  self.ui = ui
  self.host_win = host_win
  self.hospital = ui and ui.hospital or nil
  self.default_button_sound = "selectx.wav"
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.mod_transient = true

  -- Header (y = 8, h = 22)
  self:addBevelPanel(8, 8, 200, 22, col_caption)
    :setLabel("Director Automation"):setAutoClip(true).lowered = true

  self.row_widgets = {}
  for i, spec in ipairs(POLICY_CARD_ROWS) do
    local ry = 36 + (i - 1) * 28
    local lp = self:addBevelPanel(8, ry, 146, 24, col_row):setLabel(spec.label, nil, "left"):setAutoClip(true)
    local lb = lp:makeButton(0, 0, 146, 24, nil, self.onPolicyToggleClick):setTooltip(spec.tip)
    lb.policy_key = spec.key

    local tp = self:addBevelPanel(158, ry, 50, 24, col_neutral):setAutoClip(true)
    local tb = tp:makeButton(0, 0, 50, 24, nil, self.onPolicyToggleClick):setTooltip(spec.tip)
    tb.policy_key = spec.key

    self.row_widgets[i] = { key = spec.key, toggle_panel = tp }
  end

  local fy = 36 + #POLICY_CARD_ROWS * 28 + 4
  self:addBevelPanel(8, fy, 200, 26, col_btn):setLabel("Full Dashboard (F8)"):setAutoClip(true)
    :makeButton(0, 0, 200, 26, nil, self.onOpenDashboardClick)
    :setTooltip("Open full Hospital Director Dashboard (F8)")

  self:refresh()
end

function UIDirectorPolicyCard:refresh()
  local pol = state.data.policies
  for _, w in ipairs(self.row_widgets) do
    local on = pol[w.key] == true
    w.toggle_panel:setLabel(on and "ON" or "OFF")
    w.toggle_panel:setColour(on and col_ok or col_neutral)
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
