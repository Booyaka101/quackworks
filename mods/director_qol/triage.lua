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
      if rep_size >= 2 and total_size >= rep_size then
        local first_pat_idx = total_size - rep_size + 1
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
              if f_crit and f_prio >= prio then
                target_idx = target_idx + 1
              else
                break
              end
            end

            if target_idx < idx then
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
