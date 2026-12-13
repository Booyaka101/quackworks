-- Room Blueprints & Relocator: Core capture, validation, build, and relocation engine
-- Targets CorsixTH v0.70.3 (Lua 5.5). Strictly local; no undeclared globals.

local M = {}

local ok_th, TH = pcall(require, "TH")
if not ok_th then
  TH = nil
end

-- Unwrap CorsixTH v0.70.3 TH.stringProxy userdata into a plain Lua string.
function M.unwrapString(val, fallback)
  if val == nil then
    return fallback or ""
  end
  if type(val) == "string" then
    return val
  end
  if type(val) == "userdata" then
    if TH and TH.stringProxy and TH.stringProxy._unwrap then
      local ok, unwrapped = pcall(TH.stringProxy._unwrap, val)
      if ok and type(unwrapped) == "string" then
        return unwrapped
      end
    end
    local s = tostring(val)
    local extracted = s:match("Current value:(.*)$")
    if extracted then
      return extracted
    end
    return s
  end
  return tostring(val)
end

local unwrapString = M.unwrapString

local TRANSIENT_OBJECT_IDS = {
  litter = true,
  rathole = true,
  gates_to_hell = true,
  helicopter = true,
  entrance_left_door = true,
  entrance_right_door = true,
  door = true,
  swing_door_left = true,
  swing_door_right = true,
}

local function getObjectFootprintSize(obj_def)
  if not obj_def or not obj_def.orientations then
    return 0
  end
  local orient = obj_def.orientations.north or obj_def.orientations.east
      or obj_def.orientations.south or obj_def.orientations.west
  if orient and orient.footprint then
    return #orient.footprint
  end
  return 0
end

local function isRoomValidForBlueprint(room)
  return room ~= nil
      and room.built == true
      and not room.crashed
      and room.room_info ~= nil
      and room.door ~= nil
      and room.door.tile_x ~= nil
      and room.door.tile_y ~= nil
end

M.isRoomValidForBlueprint = isRoomValidForBlueprint

-- Convert interior door tile (floor_dx, floor_dy) + wall ("north"|"south"|"east"|"west")
-- into CorsixTH map wall coordinates (door_x, door_y), wall dir ("north"|"west"),
-- outside corridor tile (out_x, out_y), and swing-door axis step (step_x, step_y).
function M.getDoorGeometry(bp, tx, ty)
  local w, h = bp.width, bp.height
  local d = bp.door
  local floor_x = tx + d.dx
  local floor_y = ty + d.dy
  local wall = d.wall
  local door_x, door_y, door_dir, out_x, out_y, step_x, step_y

  if wall == "north" then
    door_x, door_y = floor_x, ty
    door_dir = "north"
    out_x, out_y = floor_x, ty - 1
    step_x, step_y = 1, 0
  elseif wall == "south" then
    door_x, door_y = floor_x, ty + h
    door_dir = "north"
    out_x, out_y = floor_x, ty + h
    step_x, step_y = 1, 0
  elseif wall == "west" then
    door_x, door_y = tx, floor_y
    door_dir = "west"
    out_x, out_y = tx - 1, floor_y
    step_x, step_y = 0, 1
  else -- "east"
    door_x, door_y = tx + w, floor_y
    door_dir = "west"
    out_x, out_y = tx + w, floor_y
    step_x, step_y = 0, 1
  end

  return {
    floor_x = floor_x,
    floor_y = floor_y,
    door_x = door_x,
    door_y = door_y,
    door_dir = door_dir,
    layer = (door_dir == "north") and 2 or 3,
    out_x = out_x,
    out_y = out_y,
    step_x = step_x,
    step_y = step_y,
    wall = wall,
  }
end

-- Capture an existing built room into a serializable blueprint table.
-- If capture_states is true, also returns a parallel array of runtime object states
-- (machine strength/times_used/total_usage, plant hydration state) for intact relocation.
function M.captureRoom(room, world, capture_states)
  if not isRoomValidForBlueprint(room) then
    return nil, "Room must be finished and active."
  end

  local rx, ry = room.x, room.y
  local w, h = room.width, room.height
  local room_info = room.room_info
  local door = room.door

  -- Determine door relative coordinates and wall side
  local door_wall, door_dx, door_dy
  if door.direction == "north" then
    if door.tile_y == ry then
      door_wall = "north"
      door_dx = door.tile_x - rx
      door_dy = 0
    elseif door.tile_y == ry + h then
      door_wall = "south"
      door_dx = door.tile_x - rx
      door_dy = h - 1
    end
  elseif door.direction == "west" then
    if door.tile_x == rx then
      door_wall = "west"
      door_dx = 0
      door_dy = door.tile_y - ry
    elseif door.tile_x == rx + w then
      door_wall = "east"
      door_dx = w - 1
      door_dy = door.tile_y - ry
    end
  end

  if not door_wall then
    return nil, "Could not determine door position for room."
  end

  -- Capture windows on all 4 room walls (excluding corners and external walls)
  local windows = {}
  local map = world.map.th
  local function checkWindowCell(cx, cy, layer, dx, dy, wall_name)
    local block = map:getCell(cx, cy, layer)
    if block == 0 then return end
    if world:getWallIdFromBlockId(block) == "external" then return end
    if world:getWallSetFromBlockId(block) == "window_tiles" then
      windows[#windows + 1] = { dx = dx, dy = dy, wall = wall_name }
    end
  end

  for dx = 1, w - 2 do
    checkWindowCell(rx + dx, ry, 2, dx, 0, "north")
    checkWindowCell(rx + dx, ry + h, 2, dx, h - 1, "south")
  end
  for dy = 1, h - 2 do
    checkWindowCell(rx, ry + dy, 3, 0, dy, "west")
    checkWindowCell(rx + w, ry + dy, 3, w - 1, dy, "east")
  end

  -- Build set of allowed object IDs for this room type
  local allowed_ids = {}
  if room_info.objects_needed then
    for obj_id in pairs(room_info.objects_needed) do
      allowed_ids[obj_id] = true
    end
  end
  if room_info.objects_additional then
    for _, obj_id in ipairs(room_info.objects_additional) do
      allowed_ids[obj_id] = true
    end
  end

  -- Gather all interior objects from both room.objects and tile map scan
  local seen = {}
  local captured = {}

  local function considerObject(obj)
    if not obj or seen[obj] then return end
    seen[obj] = true

    if obj == room.door or obj == room.door2 then return end
    if obj.master ~= nil then return end -- Slaves are auto-spawned by master
    if class.is(obj, Door) then return end

    local otype = obj.object_type
    if not otype or not otype.id then return end
    local oid = otype.id
    if TRANSIENT_OBJECT_IDS[oid] then return end
    if not allowed_ids[oid] and not otype.corridor_object then return end

    local ox, oy = obj.tile_x, obj.tile_y
    if not ox or not oy then return end
    if ox < rx or ox >= rx + w or oy < ry or oy >= ry + h then return end

    local dir = obj.direction
    if not dir or not otype.orientations or not otype.orientations[dir] then return end

    local state_data = nil
    if capture_states then
      state_data = {}
      if obj.getState then
        state_data.obj_state = obj:getState()
      end
      if class.is(obj, Plant) then
        state_data.plant_current_state = obj.current_state
        state_data.plant_days_left = obj.days_left
      end
    end

    captured[#captured + 1] = {
      item = {
        id = oid,
        dx = ox - rx,
        dy = oy - ry,
        direction = dir,
      },
      state = state_data,
      fp_size = getObjectFootprintSize(otype),
    }
  end

  if room.objects then
    for obj in pairs(room.objects) do
      considerObject(obj)
    end
  end
  for x = rx, rx + w - 1 do
    for y = ry, ry + h - 1 do
      local list = world:getObjects(x, y)
      if list then
        for _, obj in ipairs(list) do
          considerObject(obj)
        end
      end
    end
  end

  -- Sort largest footprints first (matching UIPlaceObjects ordering)
  table.sort(captured, function(a, b)
    if a.fp_size ~= b.fp_size then
      return a.fp_size > b.fp_size
    end
    if a.item.dy ~= b.item.dy then
      return a.item.dy < b.item.dy
    end
    if a.item.dx ~= b.item.dx then
      return a.item.dx < b.item.dx
    end
    return a.item.id < b.item.id
  end)

  local objects = {}
  local states = capture_states and {} or nil
  for i, entry in ipairs(captured) do
    objects[i] = entry.item
    if states then
      states[i] = entry.state
    end
  end

  local room_name_str = unwrapString(room_info.name, room_info.id)
  local bp = {
    name = string.format("%s (%dx%d)", room_name_str, w, h),
    room_id = room_info.id,
    room_name = room_name_str,
    width = w,
    height = h,
    swing_doors = room_info.swing_doors and true or false,
    door = {
      dx = door_dx,
      dy = door_dy,
      wall = door_wall,
    },
    windows = windows,
    objects = objects,
    estimated_cost = 0,
  }

  local hosp = room.hospital or world:getLocalPlayerHospital()
  if hosp then
    bp.estimated_cost = M.computeCost(bp, hosp, world)
  end

  return bp, states
end

-- Compute exact vanilla build cost (shell + all objects) for stamping a blueprint.
function M.computeCost(bp, hospital, world)
  if not bp or not hospital or not world then
    return bp and bp.estimated_cost or 0, 0, 0
  end
  if world.free_build_mode then
    return 0, 0, 0
  end

  local room_info = TheApp.rooms[bp.room_id]
  if not room_info then
    return bp.estimated_cost or 0, 0, 0
  end

  local progress = hospital.research and hospital.research.research_progress
  local room_prog = progress and progress[room_info]
  local shell_cost = 0
  if room_prog and room_prog.build_cost then
    shell_cost = room_prog.build_cost
  else
    local cfg_rooms = world.map and world.map.level_config and world.map.level_config.rooms
    if cfg_rooms and room_info.level_config_id and cfg_rooms[room_info.level_config_id] then
      shell_cost = cfg_rooms[room_info.level_config_id].Cost or 0
      -- cfg_rooms.Cost excludes objects_needed, so skip subtracting below
      local objects_cost = 0
      for _, item in ipairs(bp.objects or {}) do
        if TheApp.objects[item.id] then
          objects_cost = objects_cost + hospital:getObjectBuildCost(item.id)
        end
      end
      return shell_cost + objects_cost, shell_cost, objects_cost
    end
  end

  if room_info.objects_needed then
    for obj_id, qty in pairs(room_info.objects_needed) do
      if TheApp.objects[obj_id] then
        shell_cost = shell_cost - qty * hospital:getObjectBuildCost(obj_id)
      end
    end
  end
  if shell_cost < 0 then
    shell_cost = 0
  end

  local objects_cost = 0
  for _, item in ipairs(bp.objects or {}) do
    if TheApp.objects[item.id] then
      objects_cost = objects_cost + hospital:getObjectBuildCost(item.id)
    end
  end

  return shell_cost + objects_cost, shell_cost, objects_cost
end

-- Fair, modest relocation fee for moving an existing room intact (no machine double-charge).
function M.computeMoveFee(bp, hospital, world)
  if not bp or not hospital or not world or world.free_build_mode then
    return 0
  end
  local _, shell_cost = M.computeCost(bp, hospital, world)
  local fee = math.floor(shell_cost * 0.10)
  if fee < 0 then fee = 0 end
  if fee > 250 then fee = 250 end
  return fee
end

-- Check whether a blueprint's room type and all included objects are available in this hospital.
function M.checkAvailability(bp, hospital, world, is_move)
  local room_info = TheApp.rooms[bp.room_id]
  if not room_info then
    return false, "Unknown room type: " .. tostring(bp.room_id)
  end
  if is_move then
    return true, nil
  end

  local disc = hospital.room_discoveries and hospital.room_discoveries[bp.room_id]
  if not disc then
    return false, "Room not available on this level"
  end
  if not disc.is_discovered then
    return false, "Room not yet researched"
  end

  local cfg_objects = world.map and world.map.level_config and world.map.level_config.objects
  local research_prog = hospital.research and hospital.research.research_progress
  for _, item in ipairs(bp.objects or {}) do
    local obj_def = TheApp.objects[item.id]
    if not obj_def then
      return false, "Unknown object: " .. tostring(item.id)
    end
    if cfg_objects and obj_def.thob and cfg_objects[obj_def.thob] then
      if cfg_objects[obj_def.thob].AvailableForLevel == 0 then
        return false, "Item unavailable: " .. unwrapString(obj_def.name, item.id)
      end
    end
    if research_prog and research_prog[obj_def] and not research_prog[obj_def].discovered then
      return false, "Item not researched: " .. unwrapString(obj_def.name, item.id)
    end
  end

  return true, nil
end

-- Helper: returns true if a tile is NOT blocked by any object's exclusive walkable/footprint tile
-- (ignoring objects belonging to ignore_room).
local function isTileFreeOfOtherObjects(x, y, world, ignore_room)
  for o in pairs(world:findAllObjectsNear(x, y, 10)) do
    if o and not o.picked_up then
      local belongs_to_ignored = false
      if ignore_room then
        if o == ignore_room.door or o == ignore_room.door2 then
          belongs_to_ignored = true
        elseif ignore_room.objects and ignore_room.objects[o] then
          belongs_to_ignored = true
        elseif o.master and ignore_room.objects and ignore_room.objects[o.master] then
          belongs_to_ignored = true
        elseif o.tile_x and o.tile_y and world:getRoom(o.tile_x, o.tile_y) == ignore_room then
          belongs_to_ignored = true
        end
      end
      if not belongs_to_ignored then
        if o.footprint then
          for _, fp in ipairs(o.footprint) do
            if fp[1] + o.tile_x == x and fp[2] + o.tile_y == y
                and fp.only_passable and not fp.shareable then
              return false
            end
          end
        elseif o.getWalkableTiles then
          for _, wt in ipairs(o:getWalkableTiles()) do
            if o.object_type and o.object_type.thob ~= 62
                and wt[1] == x and wt[2] == y then
              return false
            end
          end
        end
      end
    end
  end
  return true
end

-- Helper: returns true if (x, y) is one of ignore_room's door walkable tiles.
local function isIgnoreRoomDoorTile(x, y, ignore_room)
  if not ignore_room or not ignore_room.door then return false end
  for _, wt in ipairs(ignore_room.door:getWalkableTiles()) do
    if wt[1] == x and wt[2] == y then
      return true
    end
  end
  return false
end

-- Helper: returns true if the wall at (wx, wy, layer) belongs exclusively to ignore_room
-- (i.e. will be removed when ignore_room is torn down and is not external or shared with another room).
local function isWallOwnedOnlyByIgnoreRoom(wx, wy, layer, world, ignore_room)
  local map = world.map.th
  local block = map:getCell(wx, wy, layer)
  if block % 0x100 == 0 then
    return true -- No wall here at all
  end
  if not ignore_room then
    return false
  end
  if world:getWallIdFromBlockId(block) == "external" then
    return false
  end

  local r_here = world:getRoom(wx, wy)
  local r_other
  if layer == 2 then
    r_other = world:getRoom(wx, wy - 1)
  else
    r_other = world:getRoom(wx - 1, wy)
  end

  local touches_ignore = (r_here == ignore_room) or (r_other == ignore_room)
  local touches_other = (r_here ~= nil and r_here ~= ignore_room)
      or (r_other ~= nil and r_other ~= ignore_room)
  return touches_ignore and not touches_other
end

-- Reachability check mirroring UIEditRoom:checkReachability().
-- Temporarily marks target rect impassable, checks surrounding passable tiles remain connected,
-- and always restores original passable flags.
local function checkCorridorReachability(tx, ty, w, h, world, ignore_room)
  if TheApp.config.blocking_off_areas == 3 then
    return true
  end

  local map = world.map.th
  local saved = {}
  local idx = 0
  for y = ty, ty + h - 1 do
    for x = tx, tx + w - 1 do
      idx = idx + 1
      saved[idx] = map:getCellFlags(x, y).passable
      map:setCellFlags(x, y, { passable = false })
    end
  end

  local ok_run, reachable = pcall(function()
    local prev_x, prev_y
    local flags = {}
    local function checkTile(cx, cy, travel_flag)
      if not world:isOnMap(cx, cy) then return true end
      map:getCellFlags(cx, cy, flags)
      if ignore_room and flags.roomId == ignore_room.id then
        return true
      end
      if flags.passable and flags[travel_flag] then
        if prev_x and not world:getPathDistance(prev_x, prev_y, cx, cy) then
          return false
        end
        prev_x, prev_y = cx, cy
      end
      return true
    end

    for x = tx, tx + w - 1 do
      if not checkTile(x, ty - 1, "travelSouth") then return false end
    end
    for y = ty, ty + h - 1 do
      if not checkTile(tx + w, y, "travelWest") then return false end
    end
    for x = tx + w - 1, tx, -1 do
      if not checkTile(x, ty + h, "travelNorth") then return false end
    end
    for y = ty + h - 1, ty, -1 do
      if not checkTile(tx - 1, y, "travelEast") then return false end
    end
    return true
  end)

  -- Always restore original passable flags
  idx = 0
  for y = ty, ty + h - 1 do
    for x = tx, tx + w - 1 do
      idx = idx + 1
      map:setCellFlags(x, y, { passable = saved[idx] })
    end
  end

  if not ok_run then
    return true
  end
  return reachable
end

-- Validate placing blueprint `bp` at top-left tile (tx, ty).
-- Returns { valid, reason, cost, tile_ok, door_ok, affordable }.
function M.validatePlacement(bp, tx, ty, world, hospital, ignore_room)
  local w, h = bp.width, bp.height
  local is_move = ignore_room ~= nil
  local cost = is_move and M.computeMoveFee(bp, hospital, world) or M.computeCost(bp, hospital, world)
  local affordable = world.free_build_mode or (hospital.balance >= cost)

  local result = {
    valid = false,
    reason = nil,
    cost = cost,
    tile_ok = {},
    door_ok = true,
    affordable = affordable,
  }

  local avail_ok, avail_err = M.checkAvailability(bp, hospital, world, is_move)
  if not avail_ok then
    result.reason = avail_err
    return result
  end

  local room_info = TheApp.rooms[bp.room_id]
  if w < room_info.minimum_size or h < room_info.minimum_size then
    result.reason = "Room smaller than minimum size"
    return result
  end

  -- Prevent moving a room onto its exact same coordinates
  if ignore_room and tx == ignore_room.x and ty == ignore_room.y then
    result.reason = "Select a new location to move room"
    return result
  end

  local map = world.map.th
  local map_w, map_h = world.map.width, world.map.height
  local player_id = hospital:getPlayerIndex()
  local flags = {}
  local all_tiles_ok = true
  local first_reason = nil

  for dy = 0, h - 1 do
    for dx = 0, w - 1 do
      local x, y = tx + dx, ty + dy
      local key = dy * w + dx + 1
      local ok = true
      local tile_reason = nil

      if x < 2 or y < 2 or x > map_w - 1 or y > map_h - 1 then
        ok = false
        tile_reason = "Out of map bounds"
      else
        map:getCellFlags(x, y, flags)
        if not flags.hospital or flags.owner ~= player_id then
          ok = false
          tile_reason = "Outside owned hospital plot"
        elseif flags.roomId ~= 0 and (not ignore_room or flags.roomId ~= ignore_room.id) then
          ok = false
          tile_reason = "Overlaps existing room"
        elseif flags.roomId == 0 then
          if flags.thob ~= 0 and flags.thob ~= 62 and flags.thob ~= 64 then
            ok = false
            tile_reason = "Blocked by corridor object"
          elseif not flags.buildable then
            if not (ignore_room and isIgnoreRoomDoorTile(x, y, ignore_room)
                and isTileFreeOfOtherObjects(x, y, world, ignore_room)) then
              ok = false
              tile_reason = "Tile not buildable"
            end
          elseif not isTileFreeOfOtherObjects(x, y, world, ignore_room) then
            ok = false
            tile_reason = "Blocked by nearby door or object"
          end
        end

        -- Check no walls crossing through the interior of the new room
        if ok and dx > 0 and not isWallOwnedOnlyByIgnoreRoom(x, y, 3, world, ignore_room) then
          ok = false
          tile_reason = "Blocked by existing wall"
        end
        if ok and dy > 0 and not isWallOwnedOnlyByIgnoreRoom(x, y, 2, world, ignore_room) then
          ok = false
          tile_reason = "Blocked by existing wall"
        end
      end

      result.tile_ok[key] = ok
      if not ok then
        all_tiles_ok = false
        if not first_reason then
          first_reason = tile_reason
        end
      end
    end
  end

  -- Validate door wall & outside corridor access (handles both single and swing doors)
  local dg = M.getDoorGeometry(bp, tx, ty)
  local door_offsets = bp.swing_doors and { -1, 0, 1 } or { 0 }
  local door_ok = true
  local door_reason = nil

  for _, off in ipairs(door_offsets) do
    local wx = dg.door_x + dg.step_x * off
    local wy = dg.door_y + dg.step_y * off
    local ox = dg.out_x + dg.step_x * off
    local oy = dg.out_y + dg.step_y * off

    if not world:isOnMap(wx, wy) or not world:isOnMap(ox, oy) then
      door_ok = false
      door_reason = "Door out of bounds"
      break
    end

    if not isWallOwnedOnlyByIgnoreRoom(wx, wy, dg.layer, world, ignore_room) then
      door_ok = false
      door_reason = "Door blocked by wall"
      break
    end

    map:getCellFlags(ox, oy, flags)
    if not flags.hospital or flags.owner ~= player_id then
      door_ok = false
      door_reason = "Door must open into hospital"
      break
    end
    if flags.roomId ~= 0 and (not ignore_room or flags.roomId ~= ignore_room.id) then
      door_ok = false
      door_reason = "Door opens into another room"
      break
    end
    if flags.roomId == 0 then
      if flags.thob ~= 0 and flags.thob ~= 62 and flags.thob ~= 64 then
        door_ok = false
        door_reason = "Door entrance blocked by object"
        break
      end
      if flags.passable and not isTileFreeOfOtherObjects(ox, oy, world, ignore_room) then
        door_ok = false
        door_reason = "Door blocked by nearby object"
        break
      end
    end
  end

  result.door_ok = door_ok
  if not door_ok then
    local door_key = bp.door.dy * w + bp.door.dx + 1
    result.tile_ok[door_key] = false
    if not first_reason then
      first_reason = door_reason
    end
  end

  if not all_tiles_ok or not door_ok then
    result.reason = first_reason or "Invalid placement"
    return result
  end

  -- Check corridor connectivity
  if not checkCorridorReachability(tx, ty, w, h, world, ignore_room) then
    result.reason = "Would block off part of the hospital"
    return result
  end

  if not affordable then
    result.reason = string.format("Need $%d (have $%d)", cost, hospital.balance)
    return result
  end

  result.valid = true
  result.reason = nil
  return result
end

-- Find humanoids currently obscuring the target build area (excluding humanoids inside ignore_room).
-- Gently nudges them out using CorsixTH's standard UIEditRoom:clearArea logic.
function M.findAndNudgeObscuringHumanoids(tx, ty, w, h, world, ignore_room, do_nudge)
  local x1, x2 = tx - 1, tx + w
  local y1, y2 = ty - 1, ty + h
  local list = {}

  if do_nudge then
    world:clearCaches()
  end

  for _, entity in ipairs(world.entities) do
    if class.is(entity, Humanoid) and entity.tile_x and entity.tile_y then
      local in_ignored = ignore_room and ignore_room.humanoids and ignore_room.humanoids[entity]
      if not in_ignored and entity:isObscuringArea(x1, x2, y1, y2) then
        local cur = entity:getCurrentAction()
        if not (cur and cur.name == "die" and not entity.hospital) then
          list[#list + 1] = entity
          if do_nudge and cur then
            local second = entity.action_queue[2]
            if second and second.name == "meander" then
              second.can_idle = false
              local on_interrupt = cur.on_interrupt
              if on_interrupt then
                cur.on_interrupt = nil
                on_interrupt(cur, entity)
              end
            elseif cur.name == "seek_room" or (second and second.name == "seek_room") then
              if cur.name == "seek_room" then
                entity:queueAction(MeanderAction():setCount(1):setMustHappen(true), 0)
              else
                second.done_walk = false
              end
            else
              for _, action in ipairs(entity.action_queue) do
                if action.name == "queue" and action.queue then
                  for _, qh in ipairs(action.queue) do
                    local cbs = action.queue.callbacks and action.queue.callbacks[qh]
                    if cbs and cbs.onChangeQueuePosition then
                      cbs:onChangeQueuePosition(qh)
                    end
                  end
                  break
                end
              end
            end
          end
        end
      end
    end
  end

  return list
end

-- Count humanoids still inside a room or actively walking through its door.
function M.countRoomOccupants(room)
  if not room then return 0 end
  local count = 0
  if room.humanoids then
    for _ in pairs(room.humanoids) do
      count = count + 1
    end
  end
  if room.door and room.door.user then
    local cur = room.door.user.getCurrentAction and room.door.user:getCurrentAction()
    if cur and cur.is_entering then
      count = count + 1
    end
  end
  return count
end

-- Deactivate a room and safely ask all patients and staff inside to leave.
function M.evacuateRoom(room)
  if not room then return 0 end
  if room.is_active then
    room:deactivate()
  end

  local count = 0
  if room.door and room.door.user then
    local cur = room.door.user.getCurrentAction and room.door.user:getCurrentAction()
    if cur and cur.is_entering then
      count = count + 1
    end
  end

  if room.humanoids then
    for humanoid in pairs(room.humanoids) do
      if not humanoid:isLeaving() then
        if class.is(humanoid, Patient) then
          room:makeHumanoidLeave(humanoid)
          humanoid:queueAction(SeekRoomAction(room.room_info.id))
        else
          humanoid:setNextAction(room:createLeaveAction())
          humanoid:queueAction(MeanderAction())
        end
      end
      count = count + 1
    end
  end

  return count
end

-- Safe wall removal helper (handles adjacent rooms, external walls, and swing-door walls).
local function removeWallLine(x, y, step_x, step_y, n_steps, layer, neigh_x, neigh_y, world)
  local map = world.map.th
  local flag = (world.ui and world.ui.transparent_walls) and 1024 or 0
  local fallback_dir = (layer == 2) and "north" or "west"

  for _ = 1, n_steps do
    local existing = map:getCell(x, y, layer)
    if existing ~= 0 and world:getWallIdFromBlockId(existing) ~= "external" then
      local neighbour = world:getRoom(x + neigh_x, y + neigh_y)
      if neighbour then
        if neigh_x ~= 0 or neigh_y ~= 0 then
          local set = world:getWallSetFromBlockId(existing)
          local dir = world:getWallDirFromBlockId(existing)
          if set == "inside_tiles" then
            set = "outside_tiles"
          end
          local wt = world.wall_types[neighbour.room_info.wall_type]
          if wt and set and dir and wt[set] and wt[set][dir] then
            map:setCell(x, y, layer, flag + wt[set][dir])
          elseif wt and wt.outside_tiles and wt.outside_tiles[fallback_dir] then
            map:setCell(x, y, layer, flag + wt.outside_tiles[fallback_dir])
          else
            map:setCell(x, y, layer, 0)
          end
        end
      else
        map:setCell(x, y, layer, 0)
      end
    end
    x = x + step_x
    y = y + step_y
  end
end

-- Cleanly tear down an evacuated room without leaking entities, tasks, or wall artifacts.
function M.removeRoomClean(room, world, ui)
  if not room then return end

  -- Close any open UIMachine or UIQueue dialogs referencing this room
  if ui then
    local UIMachineCls = rawget(_G, "UIMachine")
    if UIMachineCls then
      local mwin = ui:getWindow(UIMachineCls)
      if mwin and mwin.machine and mwin.machine:getRoom() == room then
        mwin:close()
      end
    end
    local UIQueueCls = rawget(_G, "UIQueue")
    if UIQueueCls and room.door and room.door.queue then
      local qwin = ui:getWindow(UIQueueCls)
      if qwin and qwin.queue == room.door.queue then
        qwin:close()
      end
    end
  end

  if room.is_active then
    room:deactivate()
  end
  room.built = false
  if room.door and room.door.queue then
    room.door.queue:rerouteAllPatients(room.room_info.id)
  end

  -- Destroy all interior objects (skipping doors, which are removed next)
  for x = room.x, room.x + room.width - 1 do
    for y = room.y, room.y + room.height - 1 do
      local guard = 0
      while guard < 64 do
        guard = guard + 1
        local obj = world:getObject(x, y, "litter") or world:getObject(x, y)
        if not obj or obj == room.door or obj == room.door2 or class.is(obj, SwingDoor) or class.is(obj, Door) then
          break
        end
        if obj.object_type and obj.object_type.id == "litter" then
          obj:remove()
        else
          world:destroyEntity(obj)
        end
      end
    end
  end

  -- Destroy doors
  if room.door then
    world:destroyEntity(room.door)
  end
  if room.door2 then
    world:destroyEntity(room.door2)
  end

  -- Remove walls and floor markings
  removeWallLine(room.x, room.y, 0, 1, room.height, 3, -1, 0, world)
  removeWallLine(room.x, room.y, 1, 0, room.width, 2, 0, -1, world)
  removeWallLine(room.x + room.width, room.y, 0, 1, room.height, 3, 0, 0, world)
  removeWallLine(room.x, room.y + room.height, 1, 0, room.width, 2, 0, 0, world)

  world.map.th:unmarkRoom(room.x, room.y, room.width, room.height)
  world.rooms[room.id] = nil
  world:resetSideObjects()
  world:clearCaches()
  world.map.th:updateShadows()
end

-- Adjust external window tiles when a new perpendicular wall meets them (mirrors UIEditRoom:finishRoom).
local function checkExternalWindow(x, y, layer, rect, world, ui)
  local map = world.map.th
  local flag = ui.transparent_walls and 1024 or 0

  local function is_wall_and_not(wall_x, wall_y, spr_num)
    return map:getCell(wall_x, wall_y, layer) ~= 0
        and map:getCell(wall_x, wall_y, layer) ~= spr_num
  end
  local function is_one_of_wall(wall_x, wall_y, spr_num1, spr_num2)
    local c = map:getCell(wall_x, wall_y, layer)
    return c == spr_num1 or c == spr_num2
  end

  local block = map:getCell(x, y, layer)
  local dir = world:getWallDirFromBlockId(block)
  local wall_set = world:getWallSetFromBlockId(block)
  local tiles = wall_set and ui.app.walls.external and ui.app.walls.external[wall_set]
  if not dir or not tiles then return end

  if dir == "north_window_1" then
    if x ~= rect.x then
      map:setCell(x, y, layer, flag + tiles.north)
      if map:getCell(x + 1, y, layer) ~= 0 then
        map:setCell(x + 1, y, layer, flag + tiles.north)
      end
    end
  elseif dir == "north_window_2" then
    if x == rect.x then
      if map:getCell(x - 1, y, layer) ~= 0 then
        map:setCell(x - 1, y, layer, flag + tiles.north)
      end
      map:setCell(x, y, layer, flag + tiles.north)
    end
  elseif dir == "west_window_1" then
    if y == rect.y then
      map:setCell(x, y, layer, flag + tiles.west)
      if map:getCell(x, y - 1, layer) ~= 0 then
        map:setCell(x, y - 1, layer, flag + tiles.west)
      end
    end
  elseif dir == "west_window_2" then
    if y ~= rect.y then
      if map:getCell(x, y + 1, layer) ~= 0 then
        map:setCell(x, y + 1, layer, flag + tiles.west)
      end
      map:setCell(x, y, layer, flag + tiles.west)
    end
  elseif dir == "north_window_long" then
    if x == rect.x then
      map:setCell(x, y, layer, flag + tiles.north_window_1)
      if is_wall_and_not(x - 1, y, tiles.north_window_2) then
        if is_one_of_wall(x - 2, y, tiles.north_window_long, tiles.north_window_1) then
          map:setCell(x - 1, y, layer, flag + tiles.north_window_2)
        else
          map:setCell(x - 1, y, layer, flag + tiles.north)
        end
      end
    else
      map:setCell(x, y, layer, flag + tiles.north_window_2)
      if is_wall_and_not(x + 1, y, tiles.north_window_1) then
        if is_one_of_wall(x + 2, y, tiles.north_window_long, tiles.north_window_2) then
          map:setCell(x + 1, y, layer, flag + tiles.north_window_1)
        else
          map:setCell(x + 1, y, layer, flag + tiles.north)
        end
      end
    end
  elseif dir == "west_window_long" then
    if y == rect.y then
      map:setCell(x, y, layer, flag + tiles.west_window_2)
      if is_wall_and_not(x, y - 1, tiles.west_window_1) then
        if is_one_of_wall(x, y - 2, tiles.west_window_long, tiles.west_window_2) then
          map:setCell(x, y - 1, layer, flag + tiles.west_window_1)
        else
          map:setCell(x, y - 1, layer, flag + tiles.west)
        end
      end
    else
      map:setCell(x, y, layer, flag + tiles.west_window_1)
      if is_wall_and_not(x, y + 1, tiles.west_window_2) then
        if is_one_of_wall(x, y + 2, tiles.west_window_long, tiles.west_window_1) then
          map:setCell(x, y + 1, layer, flag + tiles.west_window_2)
        else
          map:setCell(x, y + 1, layer, flag + tiles.west)
        end
      end
    end
  end
end

-- Build walls, door(s), windows, room object, interior objects, charge cost, and finalize room.
-- opts: { is_move = bool, saved_states = table|nil, cost = int|nil }
function M.buildRoomFromBlueprint(bp, tx, ty, world, hospital, ui, opts)
  opts = opts or {}
  local room_info = TheApp.rooms[bp.room_id]
  if not room_info then
    return nil, "Unknown room type"
  end

  local w, h = bp.width, bp.height
  local rect = { x = tx, y = ty, w = w, h = h }
  local wall_type = ui.app.walls[room_info.wall_type]
  local map = world.map.th
  local flag = ui.transparent_walls and 1024 or 0

  -- Build tag lookup for door, swing doors, and windows keyed by "x:y:layer"
  local tags = {}
  local function tagKey(x, y, layer)
    return tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(layer)
  end

  local dg = M.getDoorGeometry(bp, tx, ty)
  if bp.swing_doors then
    tags[tagKey(dg.door_x - dg.step_x, dg.door_y - dg.step_y, dg.layer)] = "swing_slave"
    tags[tagKey(dg.door_x, dg.door_y, dg.layer)] = "swing_master"
    tags[tagKey(dg.door_x + dg.step_x, dg.door_y + dg.step_y, dg.layer)] = "nothing"
  else
    tags[tagKey(dg.door_x, dg.door_y, dg.layer)] = "door"
  end

  for _, win in ipairs(bp.windows or {}) do
    local wx, wy, wlayer
    if win.wall == "north" then
      wx, wy, wlayer = tx + win.dx, ty, 2
    elseif win.wall == "south" then
      wx, wy, wlayer = tx + win.dx, ty + h, 2
    elseif win.wall == "west" then
      wx, wy, wlayer = tx, ty + win.dy, 3
    elseif win.wall == "east" then
      wx, wy, wlayer = tx + w, ty + win.dy, 3
    end
    if wx then
      local k = tagKey(wx, wy, wlayer)
      if not tags[k] then
        -- Only place window if there is no existing wall at this edge
        if map:getCell(wx, wy, wlayer) % 0x100 == 0 then
          tags[k] = "window"
        end
      end
    end
  end

  local door, door2
  local suffixes = { "_left", "_right" }

  local function placeWallSegment(x, y, dir, is_inside)
    local layer = (dir == "north") and 2 or 3
    local tag = tags[tagKey(x, y, layer)]
    local existing_block = map:getCell(x, y, layer)

    if world:getWallIdFromBlockId(existing_block) == "external" then
      if layer == 2 then
        if (x == rect.x or x == rect.x + rect.w - 1) and (y == rect.y or y == rect.y + rect.h) then
          checkExternalWindow(x, y, 2, rect, world, ui)
        end
      else
        if (x == rect.x or x == rect.x + rect.w) and (y == rect.y or y == rect.y + rect.h - 1) then
          checkExternalWindow(x, y, 3, rect, world, ui)
        end
      end
      return
    end

    local existing_set = world:getWallSetFromBlockId(existing_block)
    local tiles
    if is_inside then
      if tag == "nothing" or tag == "swing_slave" then
        tiles = "swing_inside_tiles"
      else
        tiles = "inside_tiles"
      end
    else
      if existing_set and not tag then
        -- Neighboring room already has an interior wall here; preserve it
        return
      end
      if tag == "nothing" or tag == "swing_slave" then
        tiles = "swing_outside_tiles"
      else
        tiles = "outside_tiles"
      end
    end

    if tag == "window" or (existing_set == "window_tiles" and not tag) then
      tiles = "window_tiles"
    end

    local num = (dir == "north") and 1 or 0
    if tag == "door" then
      door = world:newObject("door", x, y, dir)
    elseif tag == "swing_master" then
      door = world:newObject("swing_door_right", x, y, dir)
    elseif tag == "swing_slave" then
      door2 = world:newObject("swing_door_left", x, y, dir)
      map:setCell(x, y, layer, flag + wall_type[tiles][dir .. suffixes[2 - num]])
    elseif tag == "nothing" then
      map:setCell(x, y, layer, flag + wall_type[tiles][dir .. suffixes[num + 1]])
    else
      map:setCell(x, y, layer, flag + wall_type[tiles][dir])
    end
  end

  -- North (inside) and South (outside) walls
  for x = tx, tx + w - 1 do
    placeWallSegment(x, ty, "north", true)
    placeWallSegment(x, ty + h, "north", false)
  end
  -- West (inside) and East (outside) walls
  for y = ty, ty + h - 1 do
    placeWallSegment(tx, y, "west", true)
    placeWallSegment(tx + w, y, "west", false)
  end

  if not door then
    return nil, "Failed to construct room door"
  end

  -- Create and register the Room instance
  local room = world:newRoom(tx, ty, w, h, room_info, door, door2)
  world:resetSideObjects()

  -- Place all interior objects
  local saved_states = opts.saved_states
  for i, item in ipairs(bp.objects or {}) do
    local obj_def = TheApp.objects[item.id]
    if obj_def and obj_def.orientations and obj_def.orientations[item.direction] then
      local ox = tx + item.dx
      local oy = ty + item.dy
      local fp = obj_def.orientations[item.direction].footprint
      if fp then
        world:prepareFootprintTilesForBuild(fp, ox, oy)
      end
      local real_obj = world:newObject(item.id, ox, oy, item.direction)
      if real_obj then
        local st = saved_states and saved_states[i]
        if st then
          if st.obj_state and real_obj.setState then
            real_obj:setState(st.obj_state)
          end
          if st.plant_current_state ~= nil and class.is(real_obj, Plant) then
            real_obj.current_state = st.plant_current_state
            real_obj.days_left = st.plant_days_left or real_obj.days_left
            if real_obj.base_frame and real_obj.th then
              real_obj.th:setFrame(real_obj.base_frame + real_obj.current_state)
            end
          end
        end
        if real_obj.isMachine and real_obj:isMachine() then
          real_obj:setHandymanRepairPosition(item.direction)
          real_obj:placed(room)
          real_obj:updateDynamicInfo()
        end
        room.objects[real_obj] = true
      end
    end
  end

  world:resetSideObjects()
  world:clearCaches()
  map:updateShadows()

  -- Charge exact cost
  local cost = opts.cost
  if cost == nil then
    cost = opts.is_move and M.computeMoveFee(bp, hospital, world)
        or M.computeCost(bp, hospital, world)
  end
  if cost and cost > 0 and not world.free_build_mode then
    local rname = unwrapString(room_info.name, room_info.id)
    if opts.is_move then
      hospital:spendMoney(cost, "Relocate Room: " .. rname, 0)
    else
      local build_tx = unwrapString(_S.transactions.build_room, "Build room")
      hospital:spendMoney(cost, build_tx .. ": " .. rname, cost)
    end
  end

  -- Finalize room (triggers roomFinished, Machine:finalize, casebook discovery, staff/patient dispatch)
  world:markRoomAsBuilt(room)

  -- When relocating a worn/smoking machine, re-queue handyman repair if needed
  if opts.is_move and room.objects then
    for obj in pairs(room.objects) do
      if obj.isMachine and obj:isMachine() and obj.getRemainingUses and obj:getRemainingUses() < 6 then
        obj:callHandymanForRepairIfNecessary(room)
      end
    end
  end

  return room, nil
end

-- Summarize blueprint objects as a short human-readable list of lines for UI display.
function M.summarizeObjects(bp)
  local counts = {}
  local order = {}
  for _, item in ipairs(bp.objects or {}) do
    local id = item.id
    if not counts[id] then
      counts[id] = 0
      order[#order + 1] = id
    end
    counts[id] = counts[id] + 1
  end

  local parts = {}
  for _, id in ipairs(order) do
    local obj_def = TheApp.objects[id]
    local label = (obj_def and obj_def.name) and unwrapString(obj_def.name, id) or id
    parts[#parts + 1] = string.format("%dx %s", counts[id], label)
  end

  if #parts == 0 then
    return "(Empty room)"
  end
  return table.concat(parts, ", ")
end

-- Return a sorted list of all built, active, non-crashed rooms owned by the local player hospital.
function M.listHospitalRooms(world, hospital)
  local list = {}
  if not world or not world.rooms then return list end
  for _, room in pairs(world.rooms) do
    if room and room.hospital == hospital and isRoomValidForBlueprint(room) then
      list[#list + 1] = room
    end
  end
  table.sort(list, function(a, b)
    local na = unwrapString(a.room_info.name, a.room_info.id)
    local nb = unwrapString(b.room_info.name, b.room_info.id)
    if na ~= nb then return na < nb end
    return (a.id or 0) < (b.id or 0)
  end)
  return list
end

return M
