-- Smart Handyman Parcel Zoning & Urgent Machine Repair Priority.
-- Grounded in CorsixTH v0.70.3 Lua/entities/humanoids/staff/handyman.lua & Lua/hospital.lua.

local state = ModLoader.requireModFile("director_qol", "state.lua")

local M = {}

local URGENT_STRENGTH_RATIO = 0.30

-- Returns true if a repair task is for a critically worn / smoking machine (<30% remaining or <4 uses).
function M.isUrgentRepairTask(task)
  if not task or not task.object then
    return false
  end
  local obj = task.object
  if obj.isMachine and obj:isMachine() and obj.strength and obj.strength > 0 then
    local rem = obj:getRemainingUses()
    if rem < 4 or (rem / obj.strength) < URGENT_STRENGTH_RATIO then
      return true
    end
  end
  if task.priority and task.priority >= 2 then
    return true
  end
  return false
end

-- Find the closest urgent machine repair task for a handyman.
-- If allow_cross_parcel is false, strictly respects handyman.parcelNr when non-zero.
-- If allow_cross_parcel is true, only considers UNASSIGNED urgent tasks in other parcels.
local function findUrgentRepairIndex(hospital, handyman, allow_cross_parcel)
  if not hospital or not handyman or not handyman.tile_x or not handyman.tile_y then
    return -1
  end
  local subTable = hospital:findHandymanTaskSubtable("repairing")
  if not subTable or #subTable == 0 then
    return -1
  end

  local world = hospital.world
  local parcel_nr = handyman.parcelNr or 0
  local best_idx = -1
  local best_score = 2^30

  for i, task in ipairs(subTable) do
    if M.isUrgentRepairTask(task) then
      if not task.parcelId and task.tile_x and task.tile_y then
        task.parcelId = world.map.th:getCellFlags(task.tile_x, task.tile_y).parcelId
      end

      local same_parcel = (parcel_nr == 0) or (task.parcelId == parcel_nr)
      local parcel_ok = same_parcel or (allow_cross_parcel and not task.assignedHandyman)

      if parcel_ok and task.tile_x and task.tile_y then
        local dist = world:getPathDistance(task.tile_x, task.tile_y, handyman.tile_x, handyman.tile_y)
        if dist ~= false then
          local can_take = true
          if task.assignedHandyman and task.assignedHandyman ~= handyman then
            local other = task.assignedHandyman
            if other.fired or not other.hospital then
              other:unassignTask()
            else
              local target_room = world:getRoom(task.tile_x, task.tile_y)
              if other:getRoom() == target_room then
                can_take = false
              else
                local other_dist = world:getPathDistance(task.tile_x, task.tile_y, other.tile_x, other.tile_y)
                if other_dist ~= false and (dist + 5 > other_dist) then
                  can_take = false
                end
              end
            end
          end

          if can_take then
            -- Strongly favor same-parcel and lower remaining uses
            local rem = 4
            if task.object and task.object.getRemainingUses then
              rem = math.max(0, task.object:getRemainingUses())
            end
            local score = dist + rem * 4 + (same_parcel and 0 or 500)
            if score < best_score then
              best_score = score
              best_idx = i
            end
          end
        end
      end
    end
  end

  return best_idx
end

-- Cycle a handyman's assigned parcel through All Plots (0) and hospital.ownedPlots.
function M.cycleHandymanParcel(hospital, handyman)
  if not hospital or not handyman then
    return 0
  end
  local plots = hospital.ownedPlots or { 1 }
  local current = handyman.parcelNr or 0
  local next_parcel = 0

  if current == 0 then
    next_parcel = plots[1] or 1
  else
    local found_idx = nil
    for i, pid in ipairs(plots) do
      if pid == current then
        found_idx = i
        break
      end
    end
    if found_idx and plots[found_idx + 1] then
      next_parcel = plots[found_idx + 1]
    else
      next_parcel = 0
    end
  end

  handyman.parcelNr = next_parcel
  state.setHandymanZone(hospital, handyman, next_parcel)

  -- If currently heading to a non-urgent task outside their new parcel, reassign cleanly
  if next_parcel ~= 0 and handyman.task and handyman.task.parcelId and handyman.task.parcelId ~= next_parcel then
    local act = handyman:getCurrentAction()
    if act and act.name == "walk" and not M.isUrgentRepairTask(handyman.task) then
      handyman:releaseHandymanFromTask(true)
    end
  end

  return next_parcel
end

function M.getParcelLabel(parcel_nr)
  if not parcel_nr or parcel_nr == 0 then
    return "All Plots"
  end
  return "Plot " .. tostring(parcel_nr)
end

function M.installHooks()
  local Handyman = rawget(_G, "Handyman")
  local Hospital = rawget(_G, "Hospital")

  if Handyman then
    -- Prioritize urgent machine repairs (<30% strength) ahead of watering plants / litter
    ModLoader.wrapMethod(Handyman, "searchForHandymanTask", function(orig, self)
      if state.data.policies.urgent_repair_priority and self.hospital and self:getPriority("repairing") > 0 then
        local urgent_idx = findUrgentRepairIndex(self.hospital, self, false)
        if urgent_idx ~= -1 then
          self.task = nil
          self:assignHandymanTask(urgent_idx, "repairing")
          return true
        end
      end
      return orig(self)
    end, state.MOD_ID)
  end

  if Hospital then
    -- Keep zoned handymen strictly inside their parcel for plants/litter,
    -- while allowing idle zoned handymen to rescue unassigned critical machines if needed.
    ModLoader.wrapMethod(Hospital, "searchForHandymanTask", function(orig, self, handyman, task_type)
      local idx = orig(self, handyman, task_type)
      if idx ~= -1 then
        return idx
      end
      if state.data.policies.parcel_zoning_enabled
          and state.data.policies.urgent_repair_priority
          and task_type == "repairing"
          and handyman and handyman.parcelNr and handyman.parcelNr ~= 0 then
        return findUrgentRepairIndex(self, handyman, true)
      end
      return -1
    end, state.MOD_ID)
  end
end

return M
