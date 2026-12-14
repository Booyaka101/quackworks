-- Smart Auto-Hire & Sandbox Rules Architect for Hospital Director QoL.
-- Verified against CorsixTH v0.70.3 Lua/dialogs/place_staff.lua, Lua/world.lua,
-- Lua/earthquake.lua, Lua/cheats.lua, and living_staff's living_staff_query event.

local state = ModLoader.requireModFile("director_qol", "state.lua")
local unwrapStr = state.unwrapStr

local M = {}

local FLOW_STEPS = { 0.5, 1.0, 1.5, 2.0 }
local STAFF_SPECS = {
  { class_name = "Doctor", policy_key = "auto_hire_min_doctors", max_val = 10 },
  { class_name = "Nurse", policy_key = "auto_hire_min_nurses", max_val = 10 },
  { class_name = "Handyman", policy_key = "auto_hire_min_handymen", max_val = 10 },
  { class_name = "Receptionist", policy_key = "auto_hire_min_receptionists", max_val = 4 },
}

local architect_tick = 0

function M.reset()
  architect_tick = 0
end

-- Query living_staff (if installed) to detect whether a candidate profile has any drawback trait.
function M.profileHasDrawback(profile)
  if not profile or not ModLoader or not ModLoader.emit then
    return false
  end
  local req = { profile = profile }
  ModLoader.emit("living_staff_query", req)
  if req.has_drawback ~= nil then
    return req.has_drawback == true
  end
  if type(req.traits) == "table" then
    for _, t in ipairs(req.traits) do
      if t and (t.is_drawback or t.drawback or t.negative) then
        return true
      end
    end
  end
  return false
end

local function findSpawnTileForStaff(hospital, class_name)
  local world = hospital and hospital.world
  local map_th = world and world.map and world.map.th
  if not world or not map_th then
    return nil, nil
  end
  local player_idx = hospital.getPlayerIndex and hospital:getPlayerIndex() or 1
  local flags = {}

  -- For Receptionist, prefer an unstaffed reception desk tile first
  if class_name == "Receptionist" and world.objects then
    for _, obj_list in pairs(world.objects) do
      for _, obj in ipairs(obj_list) do
        if obj.object_type and obj.object_type.id == "reception_desk"
            and not obj.receptionist and obj.tile_x and obj.tile_y then
          map_th:getCellFlags(obj.tile_x, obj.tile_y, flags)
          if flags.owner == player_idx and flags.hospital then
            return obj.tile_x, obj.tile_y
          end
        end
      end
    end
  end

  -- Try corridor tiles right outside existing hospital rooms (fast & always indoor walkable)
  if world.rooms then
    for _, room in pairs(world.rooms) do
      if room.hospital == hospital and room.is_active and room.getEntranceXY then
        local ex, ey = room:getEntranceXY(false)
        if ex and ey then
          map_th:getCellFlags(ex, ey, flags)
          if flags.owner == player_idx and flags.hospital and flags.passable and flags.roomId == 0 then
            return ex, ey
          end
        end
      end
    end
  end

  -- Fallback: scan map for first walkable indoor corridor tile owned by hospital
  local w, h = map_th:size()
  for ty = 2, h - 1 do
    for tx = 2, w - 1 do
      map_th:getCellFlags(tx, ty, flags)
      if flags.owner == player_idx and flags.hospital and flags.passable and flags.roomId == 0 then
        return tx, ty
      end
    end
  end
  return nil, nil
end

local function countActiveStaffOfClass(hospital, class_name)
  local count = 0
  if not hospital or not hospital.staff then
    return 0
  end
  local Cls = rawget(_G, class_name)
  for _, s in ipairs(hospital.staff) do
    if not s.fired and not s.dead then
      if (Cls and class.is(s, Cls)) or (s.profile and s.profile.humanoid_class == class_name) then
        count = count + 1
      end
    end
  end
  return count
end

-- Smart Auto-Hire: checks target minimums per staff class, avoids drawback traits, respects cash buffer.
function M.runAutoHire(hospital)
  if not state.data.policies.auto_hire_enabled then
    return 0
  end
  if not hospital or not hospital.world or not hospital.world.available_staff then
    return 0
  end
  local world = hospital.world
  local free_build = world.free_build_mode
  local avoid_drawbacks = state.data.policies.auto_hire_avoid_drawbacks == true
  local hired = 0

  for _, spec in ipairs(STAFF_SPECS) do
    local target = state.data.policies[spec.policy_key] or 0
    if target > 0 then
      local current = countActiveStaffOfClass(hospital, spec.class_name)
      if current < target then
        local pool = world.available_staff[spec.class_name]
        if pool and #pool > 0 then
          local best_idx = nil
          local best_score = -1e9
          for idx, prof in ipairs(pool) do
            local wage = prof.wage or 100
            local cash_ok = free_build or ((hospital.balance or 0) >= math.max(1500, wage * 4))
            if cash_ok then
              local has_db = M.profileHasDrawback(prof)
              if (not avoid_drawbacks) or (not has_db) then
                local score = (prof.skill or 0.5) * 100 - wage * 0.05
                if prof.is_consultant then score = score + 15 end
                if (prof.is_surgeon or 0) >= 1.0 then score = score + 8 end
                if (prof.is_psychiatrist or 0) >= 1.0 then score = score + 8 end
                if (prof.is_researcher or 0) >= 1.0 then score = score + 8 end
                if score > best_score then
                  best_score = score
                  best_idx = idx
                end
              end
            end
          end

          if best_idx then
            local tx, ty = findSpawnTileForStaff(hospital, spec.class_name)
            if tx and ty then
              local prof = table.remove(pool, best_idx)
              local entity = world:newEntity(prof.humanoid_class or spec.class_name, 2, 2)
              entity:setProfile(prof)
              entity:setTile(tx, ty)
              hospital:addStaff(entity)
              entity:setHospital(hospital)
              if entity.onPlaceInCorridor then
                entity:onPlaceInCorridor()
              end

              local UIStaffManagement = rawget(_G, "UIStaffManagement")
              if UIStaffManagement and world.ui and world.ui.getWindow then
                local sm = world.ui:getWindow(UIStaffManagement)
                if sm and sm.updateStaffList then
                  sm:updateStaffList()
                end
              end

              hired = hired + 1
              state.runtime.auto_hired_count = (state.runtime.auto_hired_count or 0) + 1
              local sname = unwrapStr(prof.getFullName and prof:getFullName(), spec.class_name)
              state.runtime.auto_hire_last = string.format("%s (%s)", sname, spec.class_name)
              if ModLoader and ModLoader.emit then
                ModLoader.emit("floating_text", {
                  entity = entity,
                  text = "AUTO-HIRED!",
                  color = "green",
                })
              end
            end
          end
        end
      end
    end
  end

  return hired
end

function M.cycleMinStaff(policy_key, max_val)
  local cur = state.data.policies[policy_key] or 0
  local nxt = cur + 1
  if nxt > (max_val or 10) then
    nxt = 0
  end
  state.data.policies[policy_key] = nxt
  state.save()
  return nxt
end

-- ============================================================================
-- Hospital Rules Customizer (Patient Flow, Earthquakes, Emergencies, Unlock Rooms)
-- ============================================================================
function M.applyRulesToWorld(world)
  if not world then
    return
  end
  if world.earthquake then
    world.earthquake.disabled = (state.data.policies.rules_earthquakes == false)
  end
end

function M.cycleFlowMultiplier(world)
  local cur = state.data.policies.rules_flow_mult or 1.0
  local next_val = FLOW_STEPS[1]
  for i, v in ipairs(FLOW_STEPS) do
    if math.abs(v - cur) < 0.01 then
      next_val = FLOW_STEPS[(i % #FLOW_STEPS) + 1]
      break
    end
  end
  state.data.policies.rules_flow_mult = next_val
  state.save()
  if world and world.updateSpawnDates then
    world:updateSpawnDates()
  end
  return next_val
end

function M.getFlowLabel()
  local mult = state.data.policies.rules_flow_mult or 1.0
  return string.format("%.1fx", mult)
end

function M.toggleEarthquakes(world)
  state.data.policies.rules_earthquakes = not state.data.policies.rules_earthquakes
  state.save()
  M.applyRulesToWorld(world)
  return state.data.policies.rules_earthquakes
end

function M.toggleEmergencies()
  state.data.policies.rules_emergencies = not state.data.policies.rules_emergencies
  state.save()
  return state.data.policies.rules_emergencies
end

function M.unlockAllRooms(hospital)
  if not hospital then
    return 0
  end
  if ModLoader and ModLoader.isGameModeActive and ModLoader.isGameModeActive("roguelite_draft") then
    return 0, "roguelite_locked"
  end
  local unlocked = 0
  if hospital.research and hospital.research.research_policy and hospital.research.discoverObject then
    for _, cat in ipairs({ "diagnosis", "cure" }) do
      local guard = 0
      while hospital.research.research_policy[cat]
          and hospital.research.research_policy[cat].current
          and guard < 40 do
        guard = guard + 1
        hospital.research:discoverObject(hospital.research.research_policy[cat].current)
        unlocked = unlocked + 1
      end
    end
  end
  if hospital.room_discoveries then
    for _, disc in pairs(hospital.room_discoveries) do
      if disc and not disc.is_discovered then
        disc.is_discovered = true
        unlocked = unlocked + 1
      end
    end
  end
  if unlocked > 0 and ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
  return unlocked
end

function M.onWorldTick(world)
  if not world then
    return
  end
  architect_tick = architect_tick + 1
  if architect_tick < 90 then
    return
  end
  architect_tick = 0
  if state.data.policies.auto_hire_enabled then
    local hosp = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
    if hosp then
      M.runAutoHire(hosp)
    end
  end
end

function M.installHooks()
  local World = rawget(_G, "World")
  if World then
    -- Patient Flow Multiplier: safe save/restore pcall around spawn_rate (composes cleanly with Rush/Rivals)
    ModLoader.wrapMethod(World, "updateSpawnDates", function(orig, self, ...)
      local mult = state.data.policies.rules_flow_mult or 1.0
      if math.abs(mult - 1.0) < 0.01 or not self.spawn_rate then
        return orig(self, ...)
      end
      local saved = self.spawn_rate
      self.spawn_rate = math.max(1, saved * mult)
      local ok, r1, r2, r3 = pcall(orig, self, ...)
      self.spawn_rate = saved
      if not ok then
        error(r1, 0)
      end
      return r1, r2, r3
    end, state.MOD_ID)
  end

  local PlayerHospital = rawget(_G, "PlayerHospital")
  if PlayerHospital then
    -- Emergencies ON/OFF rule toggle
    ModLoader.wrapMethod(PlayerHospital, "createEmergency", function(orig, self, emergency)
      if state.data.policies.rules_emergencies == false then
        if self.world and self.world.nextEmergency then
          self.world:nextEmergency()
        end
        return "disabled_by_rule"
      end
      return orig(self, emergency)
    end, state.MOD_ID)
  end
end

M.STAFF_SPECS = STAFF_SPECS

return M
