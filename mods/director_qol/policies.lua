-- Director Policies: Auto-Training, Auto-Grant Wage Raises (#2649), and VIP Report Capture.
-- Verified against CorsixTH v0.70.3 Lua/rooms/training.lua, Lua/entities/humanoids/staff.lua,
-- Lua/hospitals/player_hospital.lua, and Lua/entities/humanoids/vip.lua.

local state = ModLoader.requireModFile("director_qol", "state.lua")

local M = {}

-- Weak-keyed tracker so Staff:requestRaise knows a raise was already auto-granted
-- and clears quitting_in / pay_rise mood immediately without attaching fields to Staff.
local auto_granted_staff = setmetatable({}, { __mode = "k" })

-- Check if any room in dispatcher.call_queue currently has an unassigned Doctor/specialist call.
local function hasUnassignedDoctorCall(world)
  if not world or not world.dispatcher or not world.dispatcher.call_queue then
    return false
  end
  local Room = rawget(_G, "Room")
  for obj, queue in pairs(world.dispatcher.call_queue) do
    if Room and class.is(obj, Room) and obj.is_active then
      for _, call in pairs(queue) do
        if not call.assigned and not call.dropped then
          local req = obj.room_info and obj.room_info.required_staff
          if req and (req.Doctor or req.Psychiatrist or req.Surgeon or req.Researcher) then
            return true
          end
        end
      end
    end
  end
  return false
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

  local max_doctors = (room.maximum_staff and room.maximum_staff.Doctor) or 2
  local max_trainees = math.max(0, max_doctors - 1)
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

  -- Collect active training rooms belonging to this hospital
  local training_rooms = {}
  for _, room in pairs(world.rooms) do
    if room.hospital == hospital and room.is_active and not room.crashed
        and room.room_info and room.room_info.id == "training" then
      training_rooms[#training_rooms + 1] = room
    end
  end
  if #training_rooms == 0 then
    return 0
  end

  local rest_limit = (hospital.policies and hospital.policies["goto_staffroom"]) or 0.6
  local pending_calls = hasUnassignedDoctorCall(world)

  -- Gather corridor-idle doctors not tired and not already heading to training
  local idle_consultants = {}
  local idle_trainees = {}

  for _, staff in ipairs(hospital.staff) do
    if class.is(staff, Doctor)
        and staff:isIdle()
        and not staff:getRoom()
        and not staff.on_call
        and not staff.pickup
        and not staff.fired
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

  -- Leave at least 1 idle doctor available if clinics currently have unanswered doctor calls
  local min_reserve = pending_calls and 1 or 0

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
    if has_consultant and trainee_count < max_trainees and #idle_trainees > 0 then
      table.sort(idle_trainees, function(a, b)
        local la = canLearnSpecialismFrom(a, consultant)
        local lb = canLearnSpecialismFrom(b, consultant)
        if la ~= lb then
          return la
        end
        return (a.profile.skill or 0) < (b.profile.skill or 0)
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
    return "No active Training Room built"
  end
  return string.format("%d room(s), %d teacher(s), %d of %d trainees", rooms, teachers, trainees, seats)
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

function M.installHooks()
  local PlayerHospital = rawget(_G, "PlayerHospital")
  local Staff = rawget(_G, "Staff")
  local Vip = rawget(_G, "Vip")

  -- Auto-Grant Wage Raises (#2649)
  if PlayerHospital then
    ModLoader.wrapMethod(PlayerHospital, "makeRaiseRequest", function(orig, self, amount, staff)
      if state.data.policies.auto_raise and staff and staff.profile and amount and amount > 0 then
        local wage = staff.profile.wage or 0
        local pct = wage > 0 and (amount / wage * 100) or 0
        local cap = state.data.policies.auto_raise_max_pct or 15
        if cap >= 100 or pct <= cap then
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
