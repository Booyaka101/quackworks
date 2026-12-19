-- Smart Patient Flow & Triage:
-- 1. Auto Queue Rebalancing (moves back-of-queue patients to shorter identical staffed rooms).
-- 2. Emergency Triage Priority (promotes critical <25% HP & emergency patients ahead of healthy ones).
-- Verified against CorsixTH v0.70.3 Lua/queue.lua, Lua/humanoid_actions/queue.lua, Lua/humanoid_actions/seek_room.lua.

local state = ModLoader.requireModFile("director_qol", "state.lua")

local M = {}

local REBALANCE_INTERVAL = 60
local REBALANCE_COOLDOWN_TICKS = 420
local MAX_REBALANCE_DISTANCE = 45
local CRITICAL_HEALTH_THRESHOLD = 0.25

local NON_CLINIC_ROOMS = {
  toilets = true,
  staff_room = true,
  training = true,
  research = true,
}

-- Weak-keyed runtime trackers (never attached to Patient/Queue, cleared on world_exited)
local rebalance_cooldown = setmetatable({}, { __mode = "k" })
local triaged_in_queue = setmetatable({}, { __mode = "k" })
local internal_tick = 0
local room_buckets = {}

function M.reset()
  rebalance_cooldown = setmetatable({}, { __mode = "k" })
  triaged_in_queue = setmetatable({}, { __mode = "k" })
  internal_tick = 0
  for k in pairs(room_buckets) do
    room_buckets[k] = nil
  end
end

local function isPatientSafeToRebalance(patient, queue, now_tick)
  local Patient = rawget(_G, "Patient")
  if not Patient or not class.is(patient, Patient) then
    return false
  end
  if patient.dead or patient.cured or patient.going_home or patient.going_to_die then
    return false
  end
  if patient.is_emergency then
    -- Keep emergency wave patients in their priority slot rather than pushing to another room's tail
    return false
  end
  local hp = patient.getAttribute and patient:getAttribute("health") or nil
  if hp and hp < CRITICAL_HEALTH_THRESHOLD then
    -- Never pull a critically ill patient out of line to walk across the hospital
    return false
  end
  if patient.getRoom and patient:getRoom() then
    return false
  end
  if not patient.tile_x or not patient.tile_y then
    return false
  end
  local last_tick = rebalance_cooldown[patient]
  if last_tick and (now_tick - last_tick) < REBALANCE_COOLDOWN_TICKS then
    return false
  end

  -- Verify patient is actually waiting in this queue (standing idle or sitting on bench, not mid-drink/leaving)
  local cb = queue.callbacks and queue.callbacks[patient]
  if not cb or not cb.is_in_queue or cb.is_leaving then
    return false
  end
  local act = patient.getCurrentAction and patient:getCurrentAction() or nil
  if not act then
    return false
  end
  if act.name == "idle" then
    return true
  end
  if act.name == "use_object" and act.object and act.object.object_type
      and act.object.object_type.id == "bench" then
    return true
  end
  return false
end

local function isRoomOpenAndStaffed(room)
  if not room or not room.is_active or not room.built or room.crashed or room.manual_repair or room.is_editing then
    return false
  end
  if not room.door or not room.door.queue then
    return false
  end
  if room.door.queue.isFull and room.door.queue:isFull() then
    return false
  end
  if room.getRequiredStaffCriteria and room.testStaffCriteria then
    local req = room:getRequiredStaffCriteria()
    if req and next(req) ~= nil and not room:testStaffCriteria(req) then
      return false
    end
  end
  return true
end

-- Auto Queue Rebalancing: moves at most 1 back-of-queue patient per overcrowded room per pass.
function M.runQueueRebalancing(hospital, now_tick)
  if not hospital or not hospital.world or not hospital.world.rooms then
    return 0
  end
  local world = hospital.world
  -- Reuse room_buckets to minimize per-pass table allocations on large hospitals
  for k, list in pairs(room_buckets) do
    for i = #list, 1, -1 do list[i] = nil end
  end

  for _, room in pairs(world.rooms) do
    if room.hospital == hospital and room.is_active and room.built and not room.crashed
        and not room.is_editing and not room.manual_repair
        and room.room_info and room.room_info.id and not NON_CLINIC_ROOMS[room.room_info.id]
        and room.door and room.door.queue then
      local rid = room.room_info.id
      local list = room_buckets[rid]
      if not list then
        list = {}
        room_buckets[rid] = list
      end
      list[#list + 1] = room
    end
  end

  local moved = 0
  for _, rooms in pairs(room_buckets) do
    if #rooms >= 2 then
      for _, src in ipairs(rooms) do
        local sq = src.door.queue
        local src_rep = sq:reportedSize()
        if src_rep >= 3 then
          local first_pat_idx = sq:size() - src_rep + 1
          -- Pick the last safe non-front patient (leave index first_pat_idx alone)
          local candidate = nil
          for idx = sq:size(), math.max(first_pat_idx + 1, 2), -1 do
            local p = sq[idx]
            if p and src.door.reserved_for ~= p and isPatientSafeToRebalance(p, sq, now_tick) then
              candidate = p
              break
            end
          end

          if candidate then
            local best_dst = nil
            local best_score = 2^30
            for _, dst in ipairs(rooms) do
              if dst ~= src and dst.room_info and src.room_info and dst.room_info.id == src.room_info.id
                  and isRoomOpenAndStaffed(dst) then
                local dq = dst.door.queue
                local dst_load = dq:reportedSize() + dq:expectedSize()
                if (src_rep - dst_load) >= 2 then
                  local dx, dy = dst:getEntranceXY(false)
                  if dx and dy then
                    local dist = world:getPathDistance(candidate.tile_x, candidate.tile_y, dx, dy)
                    if dist ~= false and dist <= MAX_REBALANCE_DISTANCE then
                      local score = dst_load * 18 + dist
                      if score < best_score then
                        best_score = score
                        best_dst = dst
                      end
                    end
                  end
                end
              end
            end

            if best_dst then
              local enter_action = best_dst:createEnterAction(candidate)
              candidate:setNextAction(enter_action)
              candidate.next_room_to_visit = best_dst
              if _S and _S.dynamic_info and _S.dynamic_info.patient and _S.dynamic_info.patient.actions
                  and _S.dynamic_info.patient.actions.on_my_way_to and best_dst.room_info then
                candidate:setDynamicInfoText(_S.dynamic_info.patient.actions.on_my_way_to
                  :format(best_dst.room_info.name))
              end
              if src.door.updateDynamicInfo then src.door:updateDynamicInfo() end
              if best_dst.door.updateDynamicInfo then best_dst.door:updateDynamicInfo() end

              rebalance_cooldown[candidate] = now_tick
              moved = moved + 1
            end
          end
        end
      end
    end
  end

  if moved > 0 then
    state.runtime.rebalanced_count = state.runtime.rebalanced_count + moved
  end
  return moved
end

local function isCriticalPatient(patient)
  local Patient = rawget(_G, "Patient")
  if not Patient or not class.is(patient, Patient) then
    return false, 0
  end
  if patient.dead or patient.cured or patient.going_home or patient.going_to_die then
    return false, 0
  end
  if patient.is_emergency then
    return true, 2 -- Highest triage priority
  end
  local hp = patient.getAttribute and patient:getAttribute("health") or nil
  if hp and hp < CRITICAL_HEALTH_THRESHOLD then
    return true, 1
  end
  return false, 0
end

-- Emergency Triage Priority: moves critical (<25% HP) and emergency patients ahead of healthy
-- non-emergency patients inside queues without breaking queue.callbacks or leaving/staff slots.
function M.runEmergencyTriage(hospital)
  if not hospital or not hospital.world or not hospital.world.rooms then
    return 0
  end
  local world = hospital.world
  local triaged = 0

  for _, room in pairs(world.rooms) do
    if room.hospital == hospital and room.is_active and room.built and not room.crashed
        and not room.is_editing and not room.manual_repair
        and room.door and room.door.queue then
      local q = room.door.queue
      local rep_size = q:reportedSize()
      local total_size = q:size()
      if rep_size >= 2 and total_size >= rep_size and q.move then
        local first_pat_idx = total_size - rep_size + 1
        -- Never displace a patient at the front who already has the room door reserved
        while first_pat_idx <= total_size and room.door.reserved_for == q[first_pat_idx] do
          first_pat_idx = first_pat_idx + 1
        end
        -- Scan patient slice [first_pat_idx .. total_size]
        for idx = first_pat_idx, total_size do
          local hum = q[idx]
          local hum_cb = hum and q.callbacks and q.callbacks[hum] or nil
          local can_move_hum = hum and hum_cb and hum_cb.is_in_queue and not hum_cb.is_leaving
              and room.door.reserved_for ~= hum
          local crit, prio = false, 0
          if can_move_hum then
            crit, prio = isCriticalPatient(hum)
          end
          if crit then
            -- Find first slot in patient slice with strictly lower priority (preserves FIFO among equals)
            local target_idx = first_pat_idx
            while target_idx < idx do
              local front_hum = q[target_idx]
              local f_crit, f_prio = isCriticalPatient(front_hum)
              if (room.door.reserved_for == front_hum) or (f_crit and f_prio >= prio) then
                target_idx = target_idx + 1
              else
                break
              end
            end

            if target_idx < idx and q[idx] == hum then
              q:move(idx, target_idx)
              -- Notify affected queued humanoids safely so standing/bench positions stay valid
              if q.callbacks then
                for k = target_idx, idx do
                  local moved_hum = q[k]
                  local cb = moved_hum and q.callbacks[moved_hum]
                  if cb and cb.is_in_queue and cb.onChangeQueuePosition then
                    pcall(cb.onChangeQueuePosition, cb, moved_hum)
                  end
                end
              end
              if triaged_in_queue[hum] ~= q then
                triaged_in_queue[hum] = q
                triaged = triaged + 1
                if ModLoader and ModLoader.emit then
                  ModLoader.emit("floating_text", {
                    entity = hum,
                    text = hum.is_emergency and "EMERGENCY TRIAGE!" or "TRIAGE!",
                    color = "red",
                  })
                end
              end
            end
          end
        end
      end
    end
  end

  if triaged > 0 then
    state.runtime.triaged_count = state.runtime.triaged_count + triaged
  end
  return triaged
end

-- Find a patient's current queue context (works for both room queues and reception desk queues).
function M.getPatientQueueContext(patient)
  if not patient or patient.dead or patient.cured or patient.going_home or patient.going_to_die then
    return nil
  end
  local q = nil
  if patient.action_queue then
    for _, act in ipairs(patient.action_queue) do
      if act.name == "queue" and act.queue then
        q = act.queue
        break
      end
    end
  end
  if not q then
    return nil
  end

  local idx = nil
  local total_size = q:size()
  for i = 1, total_size do
    if q[i] == patient then
      idx = i
      break
    end
  end
  if not idx then
    return nil
  end

  local rep_size = q.reportedSize and q:reportedSize() or total_size
  local first_pat_idx = math.max(1, total_size - rep_size + 1)

  -- Find matching room if this queue belongs to a room door
  local room = nil
  local hosp = patient.hospital
  local world = hosp and hosp.world
  if world and world.rooms then
    for _, r in pairs(world.rooms) do
      if r.door and r.door.queue == q then
        room = r
        break
      end
    end
  end

  -- Advance front slot past any patient who already has the room door reserved
  local target_front_idx = first_pat_idx
  if room and room.door and room.door.reserved_for then
    while target_front_idx <= total_size and room.door.reserved_for == q[target_front_idx] do
      target_front_idx = target_front_idx + 1
    end
  end
  local pos_in_patients = math.max(1, idx - first_pat_idx + 1)

  local cb = q.callbacks and q.callbacks[patient] or nil
  local in_q = cb and cb.is_in_queue and not cb.is_leaving
  local reserved = room and room.door and room.door.reserved_for == patient
  local can_prioritize = in_q and not reserved and q.move ~= nil and (idx > target_front_idx)

  -- Verify patient is safely standing/sitting in queue (not mid-drink/walk/entering) before offering Shortest Queue
  local act = patient.getCurrentAction and patient:getCurrentAction() or nil
  local safe_waiting_act = (act == nil) or (act.name == "idle")
      or (act.name == "use_object" and act.object and act.object.object_type and act.object.object_type.id == "bench")

  -- Check if an identical open/staffed room has a strictly shorter queue
  local shorter_room = nil
  local shorter_load = nil
  if room and not reserved and safe_waiting_act and not (patient.getRoom and patient:getRoom())
      and room.room_info and room.room_info.id and not NON_CLINIC_ROOMS[room.room_info.id]
      and in_q and patient.tile_x and patient.tile_y and world and world.rooms then
    local my_ahead = pos_in_patients - 1
    local best_score = 2^30
    for _, dst in pairs(world.rooms) do
      if dst ~= room and dst.hospital == hosp
          and dst.room_info and dst.room_info.id == room.room_info.id
          and isRoomOpenAndStaffed(dst) then
        local dq = dst.door.queue
        local dload = (dq.reportedSize and dq:reportedSize() or dq:size())
            + (dq.expectedSize and dq:expectedSize() or 0)
        if dload < my_ahead then
          local dx, dy = dst:getEntranceXY(false)
          if dx and dy then
            local dist = world:getPathDistance(patient.tile_x, patient.tile_y, dx, dy)
            if dist ~= false and dist <= MAX_REBALANCE_DISTANCE * 2 then
              local score = dload * 20 + dist
              if score < best_score then
                best_score = score
                shorter_room = dst
                shorter_load = dload
              end
            end
          end
        end
      end
    end
  end

  return {
    queue = q,
    index = idx,
    first_pat_idx = target_front_idx,
    pos = pos_in_patients,
    reported_size = rep_size,
    room = room,
    is_front = idx <= target_front_idx,
    can_prioritize = can_prioritize,
    shorter_room = shorter_room,
    shorter_load = shorter_load,
  }
end

-- 1-Click Priority Triage for a specific patient (from docked UIDirectorPatientCard).
function M.prioritizePatient(patient)
  local ctx = M.getPatientQueueContext(patient)
  if not ctx then
    return false, "Not in a queue"
  end
  if ctx.is_front then
    return false, "Already next in queue"
  end
  if not ctx.can_prioritize then
    return false, "Cannot move right now"
  end
  local q = ctx.queue
  if q[ctx.index] ~= patient then
    return false, "Queue changed"
  end
  q:move(ctx.index, ctx.first_pat_idx)
  if q.callbacks then
    for k = ctx.first_pat_idx, ctx.index do
      local moved_hum = q[k]
      local cb = moved_hum and q.callbacks[moved_hum]
      if cb and cb.is_in_queue and cb.onChangeQueuePosition then
        pcall(cb.onChangeQueuePosition, cb, moved_hum)
      end
    end
  end
  state.runtime.triaged_count = (state.runtime.triaged_count or 0) + 1
  if ModLoader and ModLoader.emit then
    ModLoader.emit("floating_text", {
      entity = patient,
      text = "PRIORITY!",
      color = "red",
    })
  end
  return true, "Promoted to front!"
end

-- 1-Click Shortest Queue move for a specific patient (from docked UIDirectorPatientCard).
function M.movePatientToShortestQueue(patient)
  local ctx = M.getPatientQueueContext(patient)
  if not ctx or not ctx.room then
    return false, "Not in a room queue"
  end
  local dst = ctx.shorter_room
  if not dst then
    return false, "No shorter open room"
  end
  local enter_action = dst:createEnterAction(patient)
  patient:setNextAction(enter_action)
  patient.next_room_to_visit = dst
  if _S and _S.dynamic_info and _S.dynamic_info.patient and _S.dynamic_info.patient.actions
      and _S.dynamic_info.patient.actions.on_my_way_to and dst.room_info then
    patient:setDynamicInfoText(_S.dynamic_info.patient.actions.on_my_way_to:format(dst.room_info.name))
  end
  if ctx.room.door and ctx.room.door.updateDynamicInfo then
    ctx.room.door:updateDynamicInfo()
  end
  if dst.door and dst.door.updateDynamicInfo then
    dst.door:updateDynamicInfo()
  end
  state.runtime.rebalanced_count = (state.runtime.rebalanced_count or 0) + 1
  if ModLoader and ModLoader.emit then
    ModLoader.emit("floating_text", {
      entity = patient,
      text = "SHORTER QUEUE!",
      color = "cyan",
    })
  end
  return true, string.format("Moved to Q:%d!", ctx.shorter_load or 0)
end

function M.onWorldTick(world)
  if not world then
    return
  end
  internal_tick = internal_tick + 1
  local pol = state.data.policies
  if not pol.auto_queue_rebalance and not pol.emergency_triage then
    return
  end
  state.runtime.triage_tick = state.runtime.triage_tick + 1
  if state.runtime.triage_tick < REBALANCE_INTERVAL then
    return
  end
  state.runtime.triage_tick = 0

  local hosp = world:getLocalPlayerHospital()
  if not hosp then
    return
  end
  if pol.emergency_triage then
    M.runEmergencyTriage(hosp)
  end
  if pol.auto_queue_rebalance then
    M.runQueueRebalancing(hosp, internal_tick)
  end
end

return M
