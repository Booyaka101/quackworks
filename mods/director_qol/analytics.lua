-- Pure hospital analytics for the Director Dashboard.
-- Verified against CorsixTH v0.70.3 Lua scripts (hospital.lua, vip.lua, machine.lua, room.lua).

local state = ModLoader.requireModFile("director_qol", "state.lua")
local unwrapStr = state.unwrapStr
local plural = state.plural
local formatMoney = state.formatMoney

local M = {}

-- Exact CorsixTH utility.lua rangeMapLookup semantics (number <= bucket.upper).
local function lookupRange(val, buckets)
  for _, b in ipairs(buckets) do
    if not b.upper or val <= b.upper then
      return b.value
    end
  end
  return 0
end

local WARMTH_RANGEMAP = {
  { upper = 0.22, value = 2 },
  { upper = 0.36, value = -1 },
  { value = 2 },
}

local HAPPY_RANGEMAP = {
  { upper = 0.20, value = 3 },
  { upper = 0.40, value = 2 },
  { upper = 0.60, value = 1 },
  { upper = 0.80, value = 0 },
  { value = -1 },
}

local DEATH_RATIO_RANGEMAP = {
  { upper = 2, value = 4 },
  { upper = 4, value = 3 },
  { upper = 8, value = 2 },
  { upper = 12, value = 1 },
  { value = 0 },
}

local CURE_RATIO_RANGEMAP = {
  { upper = 2, value = -1 },
  { upper = 3, value = 0 },
  { upper = 4, value = 1 },
  { upper = 5, value = 2 },
  { value = 3 },
}

local QUEUE_RANGEMAP = {
  { upper = 3, value = -1 },
  { upper = 6, value = 0 },
  { upper = 9, value = 1 },
  { value = 2 },
}

local ROOM_EVAL_RANGEMAP = {
  { upper = 1.5, value = 3 },
  { upper = 2, value = 1 },
  { upper = 3, value = 0 },
  { value = -1 },
}

-- Compute exact room build cost matching Hospital:Hospital (hospital.lua:269-274).
local function getRoomBuildCost(hospital, room_id)
  if not hospital or not room_id then
    return 0
  end
  if hospital.world and hospital.world.free_build_mode then
    return 0
  end
  local room_def = TheApp and TheApp.rooms and TheApp.rooms[room_id]
  if room_def and hospital.research and hospital.research.research_progress then
    local prog = hospital.research.research_progress[room_def]
    if prog and type(prog.build_cost) == "number" then
      return prog.build_cost
    end
  end
  return 0
end

-- Helper: count all litter / vomit objects belonging to the hospital.
local function countHospitalLitter(hospital)
  local count = 0
  local vomit = 0
  local world = hospital.world
  if not world or not world.objects then
    return 0, 0
  end
  for _, obj_list in pairs(world.objects) do
    for _, obj in ipairs(obj_list) do
      if obj.object_type and obj.object_type.id == "litter" then
        local tx, ty = obj.tile_x, obj.tile_y
        if tx and ty and hospital:isInHospital(tx, ty) then
          count = count + 1
          if obj.anyLitter and not obj:anyLitter() then
            vomit = vomit + 1
          end
        end
      end
    end
  end
  return count, vomit
end

-- Helper: evaluate a room's decor/condition identically to Vip:evaluateRoom (vip.lua:188-223).
local function computeRoomVipEval(room)
  local score = 0
  local room_extinguisher = 0
  local room_plant = 0
  local room_bin = 0
  if not room.objects then
    return 0
  end
  for obj, _ in pairs(room.objects) do
    if obj.object_type then
      local oid = obj.object_type.id
      if oid == "extinguisher" and room_extinguisher == 0 then
        score = score + 1
        room_extinguisher = 1
      elseif oid == "plant" then
        if obj.isDying and obj:isDying() then
          room_plant = room_plant - 1
        else
          room_plant = room_plant + 1
        end
      elseif oid == "bin" and room_bin == 0 then
        score = score + 1
        room_bin = 1
      elseif obj.isMachine and obj:isMachine() then
        if obj.isBreaking and obj:isBreaking() then
          score = score - 1
        else
          score = score + 1
        end
      end
    end
  end
  if room_plant < 0 then
    score = score - 1
  elseif room_plant > 0 then
    score = score + 1
  end
  return score
end

-- 1. Unbuilt Cure & Diagnosis Rooms (#3132)
-- Scans discovered diseases AND any disease carried by active patients in the hospital.
function M.getUnbuiltCureRooms(hospital)
  local results = {}
  if not hospital or not hospital.world or not hospital.disease_casebook then
    return results
  end

  local world = hospital.world
  local casebook = hospital.disease_casebook
  local active_counts = {}
  local undiag_counts = {}

  if hospital.patients then
    for _, patient in ipairs(hospital.patients) do
      if patient.disease and not patient.dead and not patient.cured and not patient.going_home then
        local did = patient.disease.id
        active_counts[did] = (active_counts[did] or 0) + 1
        if not patient.diagnosed then
          undiag_counts[did] = (undiag_counts[did] or 0) + 1
        end
      end
    end
  end

  for disease_id, entry in pairs(casebook) do
    local pcount = active_counts[disease_id] or 0
    local turned_away = entry.turned_away or 0
    -- Strictly level-accurate: only diseases available on this level that have been discovered or seen
    if not entry.pseudo and (entry.discovered or pcount > 0 or turned_away > 0) then
      if world.available_diseases and world.available_diseases[disease_id] then
        local req = hospital:checkDiseaseRequirements(disease_id)
        local missing_rooms = {}
        local missing_staff = {}
        local has_researched_unbuilt = false
        local total_build_cost = 0

        if req then
          for _, room_id in ipairs(req.rooms) do
            local researched = false
            if hospital.room_discoveries and hospital.room_discoveries[room_id] then
              researched = hospital:isRoomDiscovered(room_id)
            end
            if researched then
              has_researched_unbuilt = true
            end
            local room_def = TheApp.rooms and TheApp.rooms[room_id]
            local bcost = getRoomBuildCost(hospital, room_id)
            total_build_cost = total_build_cost + bcost
            missing_rooms[#missing_rooms + 1] = {
              id = room_id,
              name = unwrapStr(room_def and room_def.name, room_id),
              researched = researched,
              build_cost = bcost,
              kind = "cure",
            }
          end

          local StaffProfile = rawget(_G, "StaffProfile")
          for sclass, amount in pairs(req.staff) do
            local label = unwrapStr(StaffProfile and StaffProfile.translateStaffClass(sclass), sclass)
            missing_staff[#missing_staff + 1] = label .. " x" .. tostring(amount)
          end
        end

        -- Also check if undiagnosed patients have NO built diagnosis rooms for this disease
        local missing_diag_only = false
        if #missing_rooms == 0 and #missing_staff == 0 and (undiag_counts[disease_id] or 0) > 0 then
          local diag_rooms = entry.disease and entry.disease.diagnosis_rooms
          if diag_rooms and #diag_rooms > 0 then
            local any_diag_built = false
            for _, dr in ipairs(diag_rooms) do
              if hospital:countRoomOfType(dr, 1) > 0 then
                any_diag_built = true
                break
              end
            end
            if not any_diag_built then
              missing_diag_only = true
              for _, dr in ipairs(diag_rooms) do
                if hospital.room_discoveries and hospital.room_discoveries[dr] then
                  local researched = hospital:isRoomDiscovered(dr)
                  if researched then
                    has_researched_unbuilt = true
                  end
                  local room_def = TheApp.rooms and TheApp.rooms[dr]
                  local bcost = getRoomBuildCost(hospital, dr)
                  if total_build_cost == 0 or (bcost > 0 and bcost < total_build_cost) then
                    total_build_cost = bcost
                  end
                  missing_rooms[#missing_rooms + 1] = {
                    id = dr,
                    name = unwrapStr(room_def and room_def.name, dr),
                    researched = researched,
                    build_cost = bcost,
                    kind = "diagnosis",
                  }
                end
              end
            end
          end
        end

        if #missing_rooms > 0 or #missing_staff > 0 then
          table.sort(missing_staff)
          results[#results + 1] = {
            disease_id = disease_id,
            disease_name = unwrapStr(entry.disease and entry.disease.name, disease_id),
            patient_count = pcount,
            turned_away = turned_away,
            build_cost = total_build_cost,
            missing_rooms = missing_rooms,
            missing_staff = missing_staff,
            has_researched_unbuilt = has_researched_unbuilt,
            is_diag_only = missing_diag_only,
          }
        end
      end
    end
  end

  table.sort(results, function(a, b)
    if a.patient_count ~= b.patient_count then
      return a.patient_count > b.patient_count
    end
    if a.turned_away ~= b.turned_away then
      return a.turned_away > b.turned_away
    end
    if a.has_researched_unbuilt ~= b.has_researched_unbuilt then
      return a.has_researched_unbuilt
    end
    return a.disease_name < b.disease_name
  end)

  return results
end

-- 2. Bottlenecks & Alerts
-- Returns ranked list of: worn machines (<40%), unstaffed active rooms, worst room queues, low-health patients.
function M.getBottlenecksAndAlerts(hospital)
  local alerts = {}
  if not hospital or not hospital.world then
    return alerts
  end
  local world = hospital.world

  -- Rooms: queues, unstaffed rooms, worn machines
  for _, room in pairs(world.rooms) do
    if room.hospital == hospital and room.is_active and not room.crashed then
      local rname = unwrapStr(room.room_info and room.room_info.name, "Room")
      local qsize = 0
      if room.door and room.door.queue then
        qsize = room.door.queue:reportedSize()
      end

      -- Queue bottlenecks
      if qsize >= 3 then
        local crit = qsize >= 6
        alerts[#alerts + 1] = {
          severity = crit and 1 or 2,
          badge = crit and "CRIT" or "WARN",
          category = "Queue",
          sort_weight = 1000 + qsize * 10,
          title = rname .. " - Queue: " .. tostring(qsize),
          detail = crit and "Severe backlog! Consider a 2nd room." or "Growing patient queue.",
          target_type = "room",
          target = room,
        }
      end

      -- Unstaffed active rooms
      if room.getRequiredStaffCriteria and room.getMissingStaff then
        local req_criteria = room:getRequiredStaffCriteria()
        if req_criteria and next(req_criteria) ~= nil then
          local missing = room:getMissingStaff(req_criteria)
          local missing_parts = {}
          for attr, cnt in pairs(missing) do
            if cnt > 0 then
              missing_parts[#missing_parts + 1] = tostring(attr) .. (cnt > 1 and (" x" .. cnt) or "")
            end
          end
          if #missing_parts > 0 then
            table.sort(missing_parts)
            local waiting = qsize + room:getPatientCount()
            if waiting > 0 or (room.room_info and room.room_info.id == "gp") then
              local crit = waiting >= 2
              alerts[#alerts + 1] = {
                severity = crit and 1 or 2,
                badge = crit and "CRIT" or "WARN",
                category = "Staff",
                sort_weight = 1500 + waiting * 15,
                title = rname .. " - Needs " .. table.concat(missing_parts, ", "),
                detail = waiting > 0 and (plural(waiting, "patient") .. " waiting") or "Unstaffed room",
                target_type = "room",
                target = room,
              }
            end
          end
        end
      end

      -- Critically worn machines (<40% remaining strength or <4 uses)
      if room.objects then
        for obj, _ in pairs(room.objects) do
          if obj.isMachine and obj:isMachine() and obj.strength and obj.strength > 0 then
            local rem = obj:getRemainingUses()
            local pct = math.floor(math.max(0, rem) / obj.strength * 100 + 0.5)
            if pct < 40 or rem < 4 then
              local crit = rem < 4 or pct < 30
              local mname = unwrapStr(obj.object_type and obj.object_type.name, rname)
              alerts[#alerts + 1] = {
                severity = crit and 1 or 2,
                badge = crit and "CRIT" or "WARN",
                category = "Machine",
                sort_weight = 2500 + (100 - pct) * 10,
                title = mname .. " (" .. tostring(pct) .. "%, " .. tostring(rem) .. " of " .. tostring(obj.strength) .. ")",
                detail = rem < 4 and "SMOKING! Urgent repair needed!" or "Worn machine - schedule repair.",
                target_type = "entity",
                target = obj,
              }
            end
          end
        end
      end
    end
  end

  -- Low-health waiting patients (<35% health)
  if hospital.patients then
    for _, patient in ipairs(hospital.patients) do
      if not patient.dead and not patient.cured and not patient.going_home and not patient.going_to_die then
        local health = patient:getAttribute("health")
        if health and health < 0.35 then
          local hp_pct = math.floor(health * 100 + 0.5)
          local crit = health < 0.20
          local dname = unwrapStr(patient.disease and patient.disease.name, "Undiagnosed")
          alerts[#alerts + 1] = {
            severity = crit and 1 or 2,
            badge = crit and "CRIT" or "WARN",
            category = "Patient",
            sort_weight = 2000 + (100 - hp_pct) * 12,
            title = "Low Health (" .. tostring(hp_pct) .. "%) - " .. dname,
            detail = patient.diagnosed and "Diagnosed, awaiting treatment" or "Still undergoing diagnosis",
            target_type = "entity",
            target = patient,
          }
        end
      end
    end
  end

  table.sort(alerts, function(a, b)
    if a.severity ~= b.severity then
      return a.severity < b.severity
    end
    if a.sort_weight ~= b.sort_weight then
      return a.sort_weight > b.sort_weight
    end
    return a.title < b.title
  end)

  return alerts
end

-- 3. VIP Audit Breakdown (#2657)
-- Mirrors CorsixTH v0.70.3 Lua/entities/humanoids/vip.lua Vip:setVIPRating() verbatim.
function M.getVipAuditBreakdown(hospital, last_vip_report)
  local checks = {}
  local est_delta = 0 -- Relative to CorsixTH's base roll of 7..12 (avg 9.5)
  local active_vip = nil

  if not hospital or not hospital.world then
    return { checks = checks, est_rating = 9, active_vip = nil, last_report = last_vip_report }
  end

  local world = hospital.world
  local Vip = rawget(_G, "Vip")
  if Vip and world.entities then
    for _, e in ipairs(world.entities) do
      if class.is(e, Vip) and not e.going_home and not e.vip_message then
        active_vip = e
        break
      end
    end
  end

  -- 1. Litter & Vomit (vip.lua:259)
  local litter_count, vomit_count = countHospitalLitter(hospital)
  local eval_litter = litter_count
  local litter_val = string.format("%d total (%d vomit), max 10", litter_count, vomit_count)
  if active_vip then
    local seen = (active_vip.num_vomit_noninducing or 0) + (active_vip.num_vomit_inducing or 0)
    eval_litter = seen
    litter_val = string.format("VIP saw %d (%d total), max 10", seen, litter_count)
  end
  local litter_ok = eval_litter <= 10
  local litter_delta = litter_ok and -1 or 1
  est_delta = est_delta + litter_delta
  checks[#checks + 1] = {
    name = "Litter & Vomit",
    status = litter_ok and "PASS" or "FAIL",
    value = litter_val,
    impact = litter_delta,
  }

  -- 2. Staff Tiredness (vip.lua:267-286)
  local count_staff = hospital.staff and #hospital.staff or 0
  local staff_status, staff_val, staff_delta
  if count_staff <= 1 then
    staff_status = "FAIL"
    staff_val = tostring(count_staff) .. " staff (need 2+)"
    staff_delta = 4
  else
    local very_tired = 0
    for _, s in ipairs(hospital.staff) do
      if s.isVeryTired and s:isVeryTired() then
        very_tired = very_tired + 1
      end
    end
    local avg_tired = hospital:getAverageStaffAttribute("fatigue", 1)
    staff_delta = (very_tired > 0 and 2 or 0) + (avg_tired >= 0.5 and 1 or -1)
    if very_tired > 0 then
      staff_status = "FAIL"
    elseif avg_tired >= 0.5 then
      staff_status = "WARN"
    else
      staff_status = "PASS"
    end
    staff_val = string.format("Avg %d%%, Very tired: %d", math.floor(avg_tired * 100 + 0.5), very_tired)
  end
  est_delta = est_delta + staff_delta
  checks[#checks + 1] = {
    name = "Staff Tiredness",
    status = staff_status,
    value = staff_val,
    impact = staff_delta,
  }

  -- Patient group is skipped in vip.lua:290-291 when patients_this_visit == 0
  local cur_patients = hospital.patients and #hospital.patients or 0
  local visitors = hospital.num_visitors or 0
  local eval_patients = visitors
  local eval_cured = hospital.num_cured or 0
  local eval_deaths = hospital.num_deaths or 0
  if active_vip then
    eval_patients = (active_vip.enter_patients or 0) + visitors - (active_vip.enter_visitors or 0)
    eval_cured = eval_cured - (active_vip.enter_cures or 0)
    eval_deaths = eval_deaths - (active_vip.enter_deaths or 0)
  end
  local has_patients = active_vip and (eval_patients > 0) or ((cur_patients > 0) or (visitors > 0))

  -- 3. Patient Health (vip.lua:293-298)
  local health_status, health_val, health_delta
  if not has_patients then
    health_status, health_val, health_delta = "OK", "No patients yet", 0
  else
    local avg_health = hospital:getAveragePatientAttribute("health", 0.19)
    local health_ok = avg_health >= 0.20
    health_status = health_ok and "PASS" or "FAIL"
    health_delta = health_ok and -1 or 1
    health_val = string.format("Avg %d%% (target 20%%+)", math.floor(avg_health * 100 + 0.5))
  end
  est_delta = est_delta + health_delta
  checks[#checks + 1] = {
    name = "Patient Health",
    status = health_status,
    value = health_val,
    impact = health_delta,
  }

  -- 4. Warmth & Comfort (vip.lua:301-310, exact rangeMapLookup <= boundaries)
  local avg_warmth = has_patients and hospital:getAveragePatientAttribute("warmth", nil) or nil
  local warmth_status, warmth_val, warmth_delta
  if not has_patients then
    warmth_status, warmth_val, warmth_delta = "OK", "No patients yet", 0
  elseif not avg_warmth then
    warmth_status = "OK"
    warmth_val = "Too few patients (under 4)"
    warmth_delta = 0
  else
    warmth_delta = lookupRange(avg_warmth, WARMTH_RANGEMAP)
    local wpct = math.floor(avg_warmth * 100 + 0.5)
    if avg_warmth <= 0.22 then
      warmth_status = "FAIL"
      warmth_val = string.format("Too Cold (%d%%), ideal 22-36%%", wpct)
    elseif avg_warmth <= 0.36 then
      warmth_status = "PASS"
      warmth_val = string.format("Ideal (%d%%), range 22-36%%", wpct)
    else
      warmth_status = "FAIL"
      warmth_val = string.format("Too Hot (%d%%), ideal 22-36%%", wpct)
    end
  end
  est_delta = est_delta + warmth_delta
  checks[#checks + 1] = {
    name = "Warmth & Comfort",
    status = warmth_status,
    value = warmth_val,
    impact = warmth_delta,
  }

  -- 5. Patient Happiness (vip.lua:313-323, exact rangeMapLookup <= boundaries)
  local avg_happy = has_patients and hospital:getAveragePatientAttribute("happiness", nil) or nil
  local happy_status, happy_val, happy_delta
  if not has_patients then
    happy_status, happy_val, happy_delta = "OK", "No patients yet", 0
  elseif not avg_happy then
    happy_status = "OK"
    happy_val = "Too few patients (under 4)"
    happy_delta = 0
  else
    local hpct = math.floor(avg_happy * 100 + 0.5)
    happy_delta = lookupRange(avg_happy, HAPPY_RANGEMAP)
    if happy_delta >= 2 then
      happy_status = "FAIL"
    elseif happy_delta == 1 then
      happy_status = "WARN"
    elseif happy_delta == 0 then
      happy_status = "OK"
    else
      happy_status = "PASS"
    end
    happy_val = string.format("Avg %d%% (target over 80%%)", hpct)
  end
  est_delta = est_delta + happy_delta
  checks[#checks + 1] = {
    name = "Patient Happiness",
    status = happy_status,
    value = happy_val,
    impact = happy_delta,
  }

  -- 6. Cure & Death Rate (vip.lua:326-353: BOTH death_ratio AND cure_ratio impact rating!)
  local cure_pct = hospital.percentage_cured or 0
  local cure_status, cure_delta, cure_val
  if not has_patients or eval_patients <= 0 then
    cure_status, cure_delta = "OK", 0
    cure_val = "No visitors yet"
  else
    local death_delta = 0
    if eval_deaths > 0 then
      death_delta = lookupRange(eval_patients / eval_deaths, DEATH_RATIO_RANGEMAP)
    end
    local c_delta
    if eval_cured > 0 then
      c_delta = lookupRange(eval_patients / eval_cured, CURE_RATIO_RANGEMAP)
    else
      c_delta = 3
    end
    cure_delta = death_delta + c_delta
    if cure_delta <= -1 then
      cure_status = "PASS"
    elseif cure_delta == 0 then
      cure_status = "OK"
    elseif cure_delta <= 2 then
      cure_status = "WARN"
    else
      cure_status = "FAIL"
    end
    if active_vip then
      cure_val = string.format("Visit: %d cured, %s", eval_cured, plural(eval_deaths, "death"))
    else
      cure_val = string.format("%d%% cured (%d), %s", cure_pct, eval_cured, plural(eval_deaths, "death"))
    end
  end
  est_delta = est_delta + cure_delta
  checks[#checks + 1] = {
    name = "Cure & Death Rate",
    status = cure_status,
    value = cure_val,
    impact = cure_delta,
  }

  -- 7. Bench Seating Ratio (vip.lua:356-363)
  local sitting, standing = hospital:countSittingStanding()
  local seat_status, seat_delta, seat_val
  if not has_patients or sitting + standing == 0 then
    seat_status, seat_delta = "OK", 0
    seat_val = "No waiting patients"
  elseif sitting >= standing or standing == 0 then
    seat_status, seat_delta = "PASS", -1
    seat_val = string.format("%d sitting, %d standing", sitting, standing)
  else
    seat_status, seat_delta = "WARN", 1
    seat_val = string.format("%d sitting, %d standing", sitting, standing)
  end
  est_delta = est_delta + seat_delta
  checks[#checks + 1] = {
    name = "Seating Ratio",
    status = seat_status,
    value = seat_val,
    impact = seat_delta,
  }

  -- 8. Max Queue Pressure & 10. Room Decor (vip.lua:247-256, 366-376, 400-417)
  local count_rooms = 0
  local active_rooms = 0
  local max_queue = 0
  local total_room_eval = 0
  for _, room in pairs(world.rooms) do
    if room.hospital == hospital then
      if not room.crashed then
        count_rooms = count_rooms + 1
      end
      if room.door and room.door.queue then
        local qs = room.door.queue:size()
        if qs > max_queue then
          max_queue = qs
        end
      end
      if room.is_active and not room.crashed then
        active_rooms = active_rooms + 1
        total_room_eval = total_room_eval + computeRoomVipEval(room)
      end
    end
  end

  local q_status, q_delta
  if not has_patients then
    q_status, q_delta = "OK", 0
  else
    q_delta = (max_queue == 0) and -1 or lookupRange(max_queue, QUEUE_RANGEMAP)
    if q_delta <= -1 then q_status = "PASS"
    elseif q_delta == 0 then q_status = "OK"
    elseif q_delta == 1 then q_status = "WARN"
    else q_status = "FAIL"
    end
  end
  est_delta = est_delta + q_delta
  checks[#checks + 1] = {
    name = "Queue Pressure",
    status = q_status,
    value = string.format("Longest queue: %d (max 3 best)", max_queue),
    impact = q_delta,
  }

  -- 9. Doctor Seniority (vip.lua:381-396)
  local num_docs = hospital:countStaffOfCategory("Doctor")
  local num_cons = hospital:countStaffOfCategory("Consultant")
  local num_juniors = hospital:countStaffOfCategory("Junior")
  local doc_status, doc_val, doc_delta
  if num_docs == 0 then
    doc_status, doc_delta = "FAIL", 4
    doc_val = "No doctors hired!"
  elseif num_cons / num_docs > 0.5 then
    doc_status, doc_delta = "PASS", -1
    doc_val = string.format("%d of %d Consultants (over 50%%)", num_cons, num_docs)
  elseif num_juniors / num_docs > 0.5 then
    doc_status, doc_delta = "WARN", 1
    doc_val = string.format("%d of %d Juniors (over 50%%)", num_juniors, num_docs)
  else
    doc_status, doc_delta = "OK", 0
    doc_val = string.format("%d Cons, %d Jun of %s", num_cons, num_juniors, plural(num_docs, "Doc"))
  end
  est_delta = est_delta + doc_delta
  checks[#checks + 1] = {
    name = "Doctor Seniority",
    status = doc_status,
    value = doc_val,
    impact = doc_delta,
  }

  -- 10. Room Decor & Reputation (vip.lua:400-417, exact rangeMapLookup <= boundaries)
  local room_status, room_val, room_delta
  if count_rooms < 1 then
    room_status, room_delta = "FAIL", 4
    room_val = "0 rooms, Rep " .. tostring(hospital.reputation or 0)
  else
    local avg_eval = active_rooms > 0 and (total_room_eval / active_rooms) or 0
    local has_eval = active_rooms > 0
    if active_vip and (active_vip.num_visited_rooms or 0) > 0 then
      avg_eval = (active_vip.room_eval or 0) / active_vip.num_visited_rooms
      has_eval = true
    end
    local decor_delta = has_eval and lookupRange(avg_eval, ROOM_EVAL_RANGEMAP) or 0
    room_delta = (count_rooms < 3 and 1 or 0) + decor_delta
    if room_delta <= -1 then
      room_status = "PASS"
    elseif room_delta == 0 then
      room_status = "OK"
    elseif room_delta == 1 then
      room_status = "WARN"
    else
      room_status = "FAIL"
    end
    room_val = string.format("Decor %.1f (%s), Rep %d", avg_eval, plural(count_rooms, "rm"), hospital.reputation or 0)
  end
  est_delta = est_delta + room_delta
  checks[#checks + 1] = {
    name = "Rooms, Decor & Rep",
    status = room_status,
    value = room_val,
    impact = room_delta,
  }

  -- VIP starts at 12 - math.random(0, 5) (average 9.5; live VIP uses its rolled vip_rating) and clamps to [1, 15].
  local base_rating = (active_vip and active_vip.vip_rating) or 9.5
  local est_rating = math.floor(base_rating + est_delta + 0.5)
  if est_rating < 1 then est_rating = 1 end
  if est_rating > 15 then est_rating = 15 end

  return {
    checks = checks,
    est_rating = est_rating,
    active_vip = active_vip,
    last_report = last_vip_report,
    reputation = hospital.reputation or 0,
  }
end

-- 4. Handyman Plot Workload Breakdown
-- Counts open repairing / watering / cleaning tasks per parcelId plus hospital-wide total (key 0).
function M.getHandymanPlotWorkloads(hospital)
  local totals = { [0] = { repairing = 0, watering = 0, cleaning = 0, total = 0 } }
  if not hospital or not hospital.findHandymanTaskSubtable then
    return totals
  end
  local map_th = hospital.world and hospital.world.map and hospital.world.map.th
  local task_types = { "repairing", "watering", "cleaning" }
  for _, ttype in ipairs(task_types) do
    local sub = hospital:findHandymanTaskSubtable(ttype)
    if sub then
      for _, task in ipairs(sub) do
        local pid = task.parcelId
        if (not pid or pid == 0) and map_th and task.tile_x and task.tile_y then
          pid = map_th:getCellFlags(task.tile_x, task.tile_y).parcelId or 0
        end
        pid = pid or 0
        totals[0][ttype] = totals[0][ttype] + 1
        totals[0].total = totals[0].total + 1
        if pid ~= 0 then
          local bucket = totals[pid]
          if not bucket then
            bucket = { repairing = 0, watering = 0, cleaning = 0, total = 0 }
            totals[pid] = bucket
          end
          bucket[ttype] = bucket[ttype] + 1
          bucket.total = bucket.total + 1
        end
      end
    end
  end
  return totals
end

return M
