-- Director Policies: Auto-Training, Auto-Grant Wage Raises (#2649), and VIP Report Capture.
-- Verified against CorsixTH v0.70.3 Lua/rooms/training.lua, Lua/entities/humanoids/staff.lua,
-- Lua/hospitals/player_hospital.lua, and Lua/entities/humanoids/vip.lua.

local state = ModLoader.requireModFile("director_qol", "state.lua")

local M = {}

-- Cosmetic animations whose only timer callback is humanoid:finishAction().
local COSMETIC_PAUSED_ACTIONS = {
  check_watch = true,
  yawn = true,
  tap_foot = true,
  shake_fist = true,
}

-- Weak-keyed tracker so Staff:requestRaise knows a raise was already auto-granted
-- and clears quitting_in / pay_rise mood immediately without attaching fields to Staff.
local auto_granted_staff = setmetatable({}, { __mode = "k" })

-- Weak-keyed queue for patients whose no-cure-room fax was suppressed by Auto-Send Uncurable
-- (executed on the next world_tick after seek_room finishes setting action.done_walk).
local pending_auto_send_home = setmetatable({}, { __mode = "k" })
local policy_tick = 0

function M.reset()
  auto_granted_staff = setmetatable({}, { __mode = "k" })
  pending_auto_send_home = setmetatable({}, { __mode = "k" })
  policy_tick = 0
end

-- Count how many doctors are currently needed by unstaffed GP offices, queued doctor rooms,
-- or unanswered calls in dispatcher.call_queue so Auto-Training never starves clinics.
local function countUnstaffedDoctorDemand(hospital)
  local world = hospital and hospital.world
  if not world then
    return 0
  end
  local demand = 0
  local counted_rooms = {}

  local Room = rawget(_G, "Room")
  if world.dispatcher and world.dispatcher.call_queue then
    for obj, queue in pairs(world.dispatcher.call_queue) do
      if Room and class.is(obj, Room) and obj.hospital == hospital and obj.is_active and not obj.crashed then
        for _, call in pairs(queue) do
          if not call.assigned and not call.dropped then
            local req = obj.room_info and obj.room_info.required_staff
            if req and (req.Doctor or req.Psychiatrist or req.Surgeon or req.Researcher) then
              demand = demand + 1
              counted_rooms[obj] = true
            end
          end
        end
      end
    end
  end

  if world.rooms then
    for _, room in pairs(world.rooms) do
      if room.hospital == hospital and room.is_active and not room.crashed and not counted_rooms[room] then
        local req = room.room_info and room.room_info.required_staff
        if req and (req.Doctor or req.Psychiatrist or req.Surgeon or req.Researcher) then
          local qsize = (room.door and room.door.queue and room.door.queue.reportedSize)
              and room.door.queue:reportedSize() or 0
          local has_waiting = (qsize > 0) or (room.getPatientCount and room:getPatientCount() > 0)
          local is_gp = room.room_info and room.room_info.id == "gp"
          if (is_gp or has_waiting) and room.getMissingStaff and room.getRequiredStaffCriteria then
            local missing = room:getMissingStaff(room:getRequiredStaffCriteria())
            local msum = 0
            for _, cnt in pairs(missing) do
              if cnt > 0 then msum = msum + cnt end
            end
            if msum > 0 then
              demand = demand + msum
            end
          end
        end
      end
    end
  end

  return demand
end

-- Count actual lecture chairs inside a TrainingRoom so we never overfill it.
local function countLectureChairs(room)
  local chairs = 0
  if room and room.objects then
    for obj, _ in pairs(room.objects) do
      if obj.object_type and obj.object_type.id == "lecture_chair" then
        chairs = chairs + 1
      end
    end
  end
  local max_from_cfg = (room and room.maximum_staff and room.maximum_staff.Doctor)
      and math.max(0, room.maximum_staff.Doctor - 1) or 0
  if chairs > 0 and max_from_cfg > 0 then
    return math.min(chairs, max_from_cfg)
  end
  return chairs > 0 and chairs or max_from_cfg
end

-- Collect doctors currently inside or enroute to a TrainingRoom.
local function inspectTrainingRoom(room)
  local Doctor = rawget(_G, "Doctor")
  local has_consultant = false
  local consultant = nil
  local trainee_count = 0
  local assigned_set = {}

  if room.staff_member and Doctor and class.is(room.staff_member, Doctor) and room.staff_member.profile.is_consultant then
    has_consultant = true
    consultant = room.staff_member
    assigned_set[room.staff_member] = true
  end

  if room.humanoids then
    for hum in pairs(room.humanoids) do
      if Doctor and class.is(hum, Doctor) and not assigned_set[hum] then
        assigned_set[hum] = true
        if hum.profile and hum.profile.is_consultant then
          has_consultant = true
          consultant = consultant or hum
        else
          trainee_count = trainee_count + 1
        end
      end
    end
  end

  if room.door and room.door.queue then
    if room.door.queue.expected then
      for hum in pairs(room.door.queue.expected) do
        if Doctor and class.is(hum, Doctor) and not assigned_set[hum] then
          assigned_set[hum] = true
          if hum.profile and hum.profile.is_consultant then
            has_consultant = true
            consultant = consultant or hum
          else
            trainee_count = trainee_count + 1
          end
        end
      end
    end
    for _, hum in ipairs(room.door.queue) do
      if Doctor and class.is(hum, Doctor) and not assigned_set[hum] then
        assigned_set[hum] = true
        if hum.profile and hum.profile.is_consultant then
          has_consultant = true
          consultant = consultant or hum
        else
          trainee_count = trainee_count + 1
        end
      end
    end
  end

  local max_trainees = countLectureChairs(room)
  return has_consultant, consultant, trainee_count, max_trainees, assigned_set
end

local function isEnrouteToAnyTrainingRoom(world, doctor)
  for _, room in pairs(world.rooms) do
    if room.room_info and room.room_info.id == "training" and room.is_active then
      if room.humanoids and room.humanoids[doctor] then
        return true
      end
      if room.door and room.door.queue and room.door.queue.expected and room.door.queue.expected[doctor] then
        return true
      end
    end
  end
  return false
end

local function countSpecialisms(doc)
  local n = 0
  if doc.profile.is_surgeon >= 1.0 then n = n + 1 end
  if doc.profile.is_psychiatrist >= 1.0 then n = n + 1 end
  if doc.profile.is_researcher >= 1.0 then n = n + 1 end
  return n
end

local function canLearnSpecialismFrom(trainee, consultant)
  if not consultant then
    return false
  end
  local traits = { "is_surgeon", "is_psychiatrist", "is_researcher" }
  for _, t in ipairs(traits) do
    if consultant:hasSpecialism(t) and not trainee:hasSpecialism(t) then
      return true
    end
  end
  return false
end

-- Assign a doctor cleanly to a TrainingRoom using CorsixTH's native Room:createEnterAction.
local function sendDoctorToTraining(room, doctor)
  local cur_room = doctor:getRoom()
  if cur_room == room then
    return false
  end
  if cur_room then
    doctor:setNextAction(cur_room:createLeaveAction())
    doctor:queueAction(room:createEnterAction(doctor))
  else
    doctor:setNextAction(room:createEnterAction(doctor))
  end
  if _S and _S.dynamic_info and _S.dynamic_info.staff and _S.dynamic_info.staff.actions then
    doctor:setDynamicInfoText(_S.dynamic_info.staff.actions.heading_for:format(room.room_info.name))
  end
  return true
end

function M.runAutoTraining(hospital)
  if not hospital or not hospital.world or not hospital.staff then
    return 0
  end
  local world = hospital.world
  local Doctor = rawget(_G, "Doctor")
  if not Doctor then
    return 0
  end

  -- Collect active, built, non-editing training rooms belonging to this hospital
  local training_rooms = {}
  for _, room in pairs(world.rooms) do
    if room.hospital == hospital and room.is_active and room.built and not room.crashed
        and not room.is_editing and room.room_info and room.room_info.id == "training" then
      training_rooms[#training_rooms + 1] = room
    end
  end
  if #training_rooms == 0 then
    return 0
  end

  local rest_limit = (hospital.policies and hospital.policies["goto_staffroom"]) or 0.6
  local clinic_demand = countUnstaffedDoctorDemand(hospital)

  -- Never lock up the hospital's sole doctor inside a training room
  local total_doctors = hospital:countStaffOfCategory("Doctor")
  if total_doctors <= 1 then
    return 0
  end

  -- Gather corridor-idle doctors not tired, not mid-action, and not already heading to training
  local idle_consultants = {}
  local idle_trainees = {}

  for _, staff in ipairs(hospital.staff) do
    local act = staff.getCurrentAction and staff:getCurrentAction() or nil
    local busy_action = act and (act.name == "seek_staffroom" or act.name == "pickup"
        or act.name == "use_object" or act.name == "use_screen" or act.name == "answer_call"
        or act.name == "queue" or act.is_entering or act.is_leaving)
    if class.is(staff, Doctor)
        and staff:isIdle()
        and not staff:getRoom()
        and not busy_action
        and not staff.on_call
        and not staff.pickup
        and not staff.fired
        and not staff.dead
        and not staff.going_to_staffroom
        and not staff.staffroom_needed
        and (staff:getAttribute("fatigue") or 0) < (rest_limit - 0.12)
        and not isEnrouteToAnyTrainingRoom(world, staff) then
      if staff.profile and staff.profile.is_consultant then
        idle_consultants[#idle_consultants + 1] = staff
      elseif staff.profile then
        idle_trainees[#idle_trainees + 1] = staff
      end
    end
  end

  -- Sort consultants: most specialisms first, then highest skill
  table.sort(idle_consultants, function(a, b)
    local sa, sb = countSpecialisms(a), countSpecialisms(b)
    if sa ~= sb then
      return sa > sb
    end
    return (a.profile.skill or 0) > (b.profile.skill or 0)
  end)

  local total_idle = #idle_consultants + #idle_trainees
  local assigned = 0

  -- Reserve idle doctors for any unstaffed GP offices or queued doctor clinics
  local min_reserve = clinic_demand

  for _, room in ipairs(training_rooms) do
    local has_consultant, consultant, trainee_count, max_trainees = inspectTrainingRoom(room)

    -- 1. Assign a consultant teacher if room needs one and there are trainees (present or idle)
    if not has_consultant and #idle_consultants > 0 and (trainee_count > 0 or #idle_trainees > 0) then
      if total_idle > min_reserve then
        local teacher = table.remove(idle_consultants, 1)
        if sendDoctorToTraining(room, teacher) then
          has_consultant = true
          consultant = teacher
          total_idle = total_idle - 1
          assigned = assigned + 1
        end
      end
    end

    -- 2. Fill open lecture chairs with idle non-consultant doctors
    -- Prefer trainees who can learn a specialism from this consultant, then those closest to promotion!
    if has_consultant and trainee_count < max_trainees and #idle_trainees > 0 then
      table.sort(idle_trainees, function(a, b)
        local la = canLearnSpecialismFrom(a, consultant)
        local lb = canLearnSpecialismFrom(b, consultant)
        if la ~= lb then
          return la
        end
        return (a.profile.skill or 0) > (b.profile.skill or 0)
      end)

      while trainee_count < max_trainees and #idle_trainees > 0 and total_idle > min_reserve do
        local student = table.remove(idle_trainees, 1)
        if sendDoctorToTraining(room, student) then
          trainee_count = trainee_count + 1
          total_idle = total_idle - 1
          assigned = assigned + 1
        end
      end
    end
  end

  if assigned > 0 then
    state.runtime.auto_train_assigned = state.runtime.auto_train_assigned + assigned
  end
  return assigned
end

function M.getTrainingSummary(hospital)
  if not hospital or not hospital.world then
    return "No training room built"
  end
  local rooms = 0
  local teachers = 0
  local trainees = 0
  local seats = 0
  for _, room in pairs(hospital.world.rooms) do
    if room.hospital == hospital and room.is_active and not room.crashed
        and room.room_info and room.room_info.id == "training" then
      rooms = rooms + 1
      local has_cons, _, t_cnt, max_t = inspectTrainingRoom(room)
      if has_cons then teachers = teachers + 1 end
      trainees = trainees + t_cnt
      seats = seats + max_t
    end
  end
  if rooms == 0 then
    return "No Training Room"
  end
  return string.format("%s, %d tch, %d of %d",
    state.plural(rooms, "rm"), teachers, trainees, seats)
end

-- Cycle the Auto-Grant Wage Raise cap %
local RAISE_CAPS = { 10, 15, 20, 30, 100 }
function M.cycleRaiseCap()
  local cur = state.data.policies.auto_raise_max_pct or 15
  local next_val = RAISE_CAPS[1]
  for i, v in ipairs(RAISE_CAPS) do
    if v == cur then
      next_val = RAISE_CAPS[i + 1] or RAISE_CAPS[1]
      break
    end
  end
  state.data.policies.auto_raise_max_pct = next_val
  state.save()
  return next_val
end

function M.getRaiseCapLabel()
  local cap = state.data.policies.auto_raise_max_pct or 15
  if cap >= 100 then
    return "Cap: Any %"
  end
  return "Cap: +" .. tostring(cap) .. "%"
end

-- Auto-Replace Worn Machines (<20% remaining health or <3 uses) safely outside active use.
function M.runAutoReplaceMachines(hospital)
  if not state.data.policies.auto_replace_machines then
    return 0
  end
  if not hospital or not hospital.world or not hospital.world.rooms then
    return 0
  end
  local world = hospital.world
  local free_build = world.free_build_mode
  local res_prog = hospital.research and hospital.research.research_progress
  local replaced = 0

  for _, room in pairs(world.rooms) do
    if room.hospital == hospital and room.is_active and room.built and not room.crashed
        and not room.is_editing and room.objects then
      -- Match machine.lua:325-326: never replace while a patient is actively using the room
      local pat = room.getPatient and room:getPatient() or nil
      local room_busy = pat and not (pat.isLeaving and pat:isLeaving())
      if not room_busy then
        for obj, _ in pairs(room.objects) do
          if obj.isMachine and obj:isMachine() and not obj.master
              and obj.strength and obj.strength > 0
              and not obj.user and not obj.repairing then
            local used = obj.times_used or 0
            local rem = obj.getRemainingUses and obj:getRemainingUses() or (obj.strength - used)
            if (used / obj.strength) >= 0.80 or rem < 3 then
              local prog = res_prog and obj.object_type and res_prog[obj.object_type]
              if prog and prog.start_strength then
                local cost = free_build and 0 or (prog.cost or 0)
                if free_build or ((hospital.balance or 0) >= cost + 500) then
                  obj:replaceMachine(cost)
                  replaced = replaced + 1
                  state.runtime.auto_replaced_count = (state.runtime.auto_replaced_count or 0) + 1
                  if ModLoader and ModLoader.emit then
                    ModLoader.emit("floating_text", {
                      entity = obj,
                      text = "AUTO-REPLACED!",
                      color = "cyan",
                    })
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  return replaced
end

-- True when a diagnosed patient requires a cure room that is NEITHER built NOR yet researched.
function M.isPatientUncurableUnresearched(hospital, patient)
  if not hospital or not patient or patient.dead or patient.cured or patient.going_home
      or patient.going_to_die or patient.is_emergency then
    return false
  end
  if not patient.diagnosed or not patient.disease or not patient.disease.id then
    return false
  end
  local req = hospital.checkDiseaseRequirements and hospital:checkDiseaseRequirements(patient.disease.id)
  if not req or not req.rooms or #req.rooms == 0 then
    return false
  end
  for _, rid in ipairs(req.rooms) do
    local discovered = hospital.room_discoveries and hospital.room_discoveries[rid]
        and hospital:isRoomDiscovered(rid)
    if not discovered then
      return true
    end
  end
  return false
end

local function sendUncurablePatientHome(hospital, patient)
  if not patient or patient.dead or patient.cured or patient.going_home or patient.going_to_die then
    return false
  end
  if hospital.removeMessage then
    hospital:removeMessage(patient)
  end
  if patient.setMood then
    patient:setMood("patient_wait", "deactivate")
  end
  patient:goHome("kicked")
  if _S and _S.dynamic_info and _S.dynamic_info.patient and _S.dynamic_info.patient.actions
      and _S.dynamic_info.patient.actions.sent_home and patient.setDynamicInfoText then
    patient:setDynamicInfoText(_S.dynamic_info.patient.actions.sent_home)
  end
  state.runtime.auto_sent_uncurable = (state.runtime.auto_sent_uncurable or 0) + 1
  if ModLoader and ModLoader.emit then
    ModLoader.emit("floating_text", {
      entity = patient,
      text = "SENT HOME!",
      color = "amber",
    })
  end
  return true
end

-- Drain queued uncurable patients (and sweep already-waiting uncurable patients if policy enabled).
function M.runAutoSendUncurable(hospital, sweep_waiting)
  if not hospital then
    return 0
  end
  local sent = 0
  local to_send = {}
  for patient, _ in pairs(pending_auto_send_home) do
    if patient.hospital == hospital then
      to_send[#to_send + 1] = patient
    end
  end
  for _, patient in ipairs(to_send) do
    pending_auto_send_home[patient] = nil
    if state.data.policies.auto_send_uncurable and M.isPatientUncurableUnresearched(hospital, patient) then
      if sendUncurablePatientHome(hospital, patient) then
        sent = sent + 1
      end
    end
  end

  if sweep_waiting and state.data.policies.auto_send_uncurable and hospital.patients then
    for _, patient in ipairs(hospital.patients) do
      if patient.waiting and patient.waiting > 0
          and M.isPatientUncurableUnresearched(hospital, patient) then
        if sendUncurablePatientHome(hospital, patient) then
          sent = sent + 1
        end
      end
    end
  end

  return sent
end

function M.onWorldTick(world)
  if not world then
    return
  end
  local hosp = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  if not hosp then
    return
  end
  -- Immediately process patients whose no-cure fax was suppressed on the prior tick
  if next(pending_auto_send_home) ~= nil then
    M.runAutoSendUncurable(hosp, false)
  end

  policy_tick = policy_tick + 1
  if policy_tick % 45 == 0 then
    if state.data.policies.auto_replace_machines then
      M.runAutoReplaceMachines(hosp)
    end
    if state.data.policies.auto_send_uncurable then
      M.runAutoSendUncurable(hosp, true)
    end
  end
end

-- Finish deferred 1-tick/cosmetic actions immediately when picking up staff while paused,
-- or show clear queued-pickup feedback if the staff member is genuinely mid-task.
local function resolvePausedStaffPickup(staff, ui)
  if not staff or not staff.pickup or not staff.world
      or not staff.world.isPaused or not staff.world:isPaused() then
    return
  end

  for _ = 1, 4 do
    local act = staff.getCurrentAction and staff:getCurrentAction() or nil
    if not act or act.name == "pickup" then
      break
    end
    local safe = not act.uninterruptible and not act.after_use and not staff.user_of
        and (((act.name == "idle" or act.name == "walk")
              and staff.timer_function == staff.finishAction and staff.timer_time == 1)
          or COSMETIC_PAUSED_ACTIONS[act.name])
    if not safe then
      break
    end
    if staff.setTimer then
      staff:setTimer(nil)
    end
    staff:finishAction(act)
  end

  local cur = staff.getCurrentAction and staff:getCurrentAction() or nil
  if staff.pickup and (not cur or cur.name ~= "pickup") then
    if staff.setDynamicInfoText then
      staff:setDynamicInfoText("Pickup queued (unpause to grab)")
    end
    local sname = (staff.profile and staff.profile.getFullName
        and state.unwrapStr(staff.profile:getFullName(), "Staff")) or "Staff"
    ModLoader.notify(ui, string.format("%s is mid-task; pickup queued for when you unpause.", sname))
  end
end

function M.installHooks()
  local PlayerHospital = rawget(_G, "PlayerHospital")
  local Staff = rawget(_G, "Staff")
  local Vip = rawget(_G, "Vip")

  -- Auto-Grant Wage Raises (#2649) - composes cleanly with living_staff Penny Pincher
  if PlayerHospital then
    ModLoader.wrapMethod(PlayerHospital, "makeRaiseRequest", function(orig, self, amount, staff)
      if staff and auto_granted_staff[staff] then
        return
      end
      if state.data.policies.auto_raise and staff and not staff.fired and not staff.dead
          and staff.profile and type(amount) == "number" and amount > 0 then
        local free_build = self.world and self.world.free_build_mode
        local min_cash_floor = math.max(1000, amount * 3)
        local cash_ok = free_build or ((self.balance or 0) >= min_cash_floor)
        local wage = staff.profile.wage or 0
        local pct = wage > 0 and (amount / wage * 100) or 0
        local cap = state.data.policies.auto_raise_max_pct or 15
        if cash_ok and (cap >= 100 or pct <= cap) then
          -- Clean up any existing queued raise letter/dialog for this staff member
          if self.removeMessage then
            self:removeMessage(staff)
          end
          staff.message_callback = nil
          local UIStaffRise = rawget(_G, "UIStaffRise")
          if UIStaffRise and self.world and self.world.ui and self.world.ui.getWindows then
            for _, w in ipairs(self.world.ui:getWindows(UIStaffRise)) do
              if w.staff == staff and not w.closed then
                w:close()
              end
            end
          end

          staff:increaseWage(amount)
          auto_granted_staff[staff] = true
          state.runtime.auto_raise_count = state.runtime.auto_raise_count + 1
          local sname = state.unwrapStr(staff.profile:getFullName(), "Staff")
          state.runtime.auto_raise_last = string.format("%s (+$%d)", sname, amount)
          ModLoader.log(state.MOD_ID, "Auto-granted raise to " .. state.runtime.auto_raise_last)
          return
        end
      end
      return orig(self, amount, staff)
    end, state.MOD_ID)

    -- Auto-Send Home Uncurable Patients: suppress fax & queue safe next-tick goHome
    ModLoader.wrapMethod(PlayerHospital, "makeNoTreatmentRoomFax", function(orig, self, patient)
      if state.data.policies.auto_send_uncurable and M.isPatientUncurableUnresearched(self, patient) then
        pending_auto_send_home[patient] = true
        return
      end
      return orig(self, patient)
    end, state.MOD_ID)
  end

  if Staff then
    -- Clear quitting_in & pay_rise mood set right after makeRaiseRequest() in Staff:requestRaise()
    ModLoader.wrapMethod(Staff, "requestRaise", function(orig, self)
      orig(self)
      if auto_granted_staff[self] then
        auto_granted_staff[self] = nil
        self.quitting_in = nil
        self.timer_until_raise = nil
        self:setMood("pay_rise", "deactivate")
      end
    end, state.MOD_ID)

    if type(Staff.setPickup) == "function" then
      ModLoader.wrapMethod(Staff, "setPickup", function(orig, self, ui, window_to_close)
        local res = orig(self, ui, window_to_close)
        resolvePausedStaffPickup(self, ui)
        return res
      end, state.MOD_ID)
    end
  end

  -- Capture VIP audit result when a VIP finishes evaluating the hospital
  if Vip then
    ModLoader.wrapMethod(Vip, "setVIPRating", function(orig, self)
      orig(self)
      if self.hospital and self.hospital.isPlayerHospital and self.hospital:isPlayerHospital() then
        local d = self.world and self.world.game_date
        local report = {
          name = state.unwrapStr(self.name, "VIP"),
          rating = self.vip_rating or 8,
          cash = self.cash_reward or 0,
          rep = self.rep_reward or 0,
          litter = (self.num_vomit_noninducing or 0) + (self.num_vomit_inducing or 0),
          visited = self.num_visited_rooms or 0,
          year = d and d:year() or 1,
          month = d and d:monthOfYear() or 1,
        }
        state.recordVipReport(self.hospital, report)
      end
    end, state.MOD_ID)
  end
end

return M
