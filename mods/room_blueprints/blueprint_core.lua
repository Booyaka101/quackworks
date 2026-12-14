-- Room Blueprints & Relocator: Core capture, 90-degree rotation, validation, build, and relocation engine
-- Targets CorsixTH v0.70.3 (Lua 5.5). Strictly local; no undeclared globals.

local M = {}

local ok_th, TH = pcall(require, "TH")
if not ok_th then
  TH = nil
end

local WALL_CW = {
  north = "east",
  east = "south",
  south = "west",
  west = "north",
}

local DIR_CW = {
  north = "east",
  east = "south",
  south = "west",
  west = "north",
}

local DIR_OPP = {
  north = "south",
  south = "north",
  east = "west",
  west = "east",
}

-- Unwrap CorsixTH v0.70.3 TH.stringProxy userdata into a plain Lua string.
function M.unwrapString(val, fallback)
  local loader = rawget(_G, "ModLoader")
  if loader and loader.unwrapString then
    return loader.unwrapString(val, fallback)
  end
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

local function getFootprintBounds(obj_def, direction)
  local orient = obj_def and obj_def.orientations and obj_def.orientations[direction]
  local fp = orient and orient.footprint
  if not fp or #fp == 0 then
    return 0, 0, 0, 0
  end
  local min_x, max_x = fp[1][1], fp[1][1]
  local min_y, max_y = fp[1][2], fp[1][2]
  for i = 2, #fp do
    local px, py = fp[i][1], fp[i][2]
    if px < min_x then min_x = px end
    if px > max_x then max_x = px end
    if py < min_y then min_y = py end
    if py > max_y then max_y = py end
  end
  return min_x, max_x, min_y, max_y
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

-- Rotate a blueprint 90 degrees clockwise once, preserving exact multi-tile object bounding boxes.
-- Coordinates map (x, y) in W x H -> (H - 1 - y, x) in H x W.
local function rotateBlueprintOnce90CW(bp)
  local W, H = bp.width, bp.height
  local new_W, new_H = H, W

  -- Rotate door (single or swing)
  local old_d = bp.door
  local new_wall = WALL_CW[old_d.wall] or "north"
  local new_ddx = H - 1 - old_d.dy
  local new_ddy = old_d.dx

  if bp.swing_doors then
    -- Clamp swing-door center to CorsixTH's legal non-corner span (edit_room.lua:830-867)
    if new_wall == "north" then
      local min_c = math.min(3, math.max(1, new_W - 2))
      local max_c = math.max(min_c, new_W - 2)
      if new_ddx < min_c then new_ddx = min_c end
      if new_ddx > max_c then new_ddx = max_c end
      new_ddy = 0
    elseif new_wall == "south" then
      local min_c = math.min(2, math.max(1, new_W - 2))
      local max_c = math.max(min_c, new_W - 2)
      if new_ddx < min_c then new_ddx = min_c end
      if new_ddx > max_c then new_ddx = max_c end
      new_ddy = new_H - 1
    elseif new_wall == "west" then
      local min_c = math.min(2, math.max(1, new_H - 2))
      local max_c = math.max(min_c, new_H - 2)
      if new_ddy < min_c then new_ddy = min_c end
      if new_ddy > max_c then new_ddy = max_c end
      new_ddx = 0
    else -- "east"
      local min_c = math.min(2, math.max(1, new_H - 2))
      local max_c = math.max(min_c, new_H - 2)
      if new_ddy < min_c then new_ddy = min_c end
      if new_ddy > max_c then new_ddy = max_c end
      new_ddx = new_W - 1
    end
  else
    -- Keep single door off corner tiles
    if new_wall == "north" or new_wall == "south" then
      if new_ddx < 1 then new_ddx = 1 end
      if new_ddx > new_W - 2 then new_ddx = new_W - 2 end
      new_ddy = (new_wall == "north") and 0 or (new_H - 1)
    else
      if new_ddy < 1 then new_ddy = 1 end
      if new_ddy > new_H - 2 then new_ddy = new_H - 2 end
      new_ddx = (new_wall == "west") and 0 or (new_W - 1)
    end
  end

  -- Rotate windows (skip any window that would collide with the rotated door span)
  local new_windows = {}
  for _, win in ipairs(bp.windows or {}) do
    local w_wall = WALL_CW[win.wall] or win.wall
    local w_dx = H - 1 - win.dy
    local w_dy = win.dx
    local hits_door = false
    if w_wall == new_wall then
      if bp.swing_doors then
        if w_wall == "north" or w_wall == "south" then
          hits_door = math.abs(w_dx - new_ddx) <= 1
        else
          hits_door = math.abs(w_dy - new_ddy) <= 1
        end
      else
        hits_door = (w_dx == new_ddx and w_dy == new_ddy)
      end
    end
    if not hits_door then
      new_windows[#new_windows + 1] = { dx = w_dx, dy = w_dy, wall = w_wall }
    end
  end

  -- Rotate interior objects using real CorsixTH footprint bounding boxes
  local new_objects = {}
  for i, item in ipairs(bp.objects or {}) do
    local obj_def = TheApp.objects and TheApp.objects[item.id]
    local old_dir = item.direction
    local fp_min_x, fp_max_x, fp_min_y, fp_max_y = getFootprintBounds(obj_def, old_dir)

    -- Current bounding box in blueprint coordinates
    local cur_min_x = item.dx + fp_min_x
    local cur_max_x = item.dx + fp_max_x
    local cur_min_y = item.dy + fp_min_y
    local cur_max_y = item.dy + fp_max_y

    -- Exact 90-degree CW rotated bounding box in new_W x new_H
    local rot_min_x = H - 1 - cur_max_y
    local rot_min_y = cur_min_x

    -- Pick the best available rotated orientation on this object type
    local new_dir = old_dir
    if obj_def and obj_def.orientations then
      local wanted = DIR_CW[old_dir]
      if wanted and obj_def.orientations[wanted] then
        new_dir = wanted
      elseif wanted and obj_def.orientations[DIR_OPP[wanted]] then
        -- 2-way north/east objects swap cleanly between north and east (swapping W <-> H)
        new_dir = DIR_OPP[wanted]
      end
    end

    -- Align new orientation's footprint bbox exactly onto the rotated bbox
    local nfp_min_x, _, nfp_min_y, _ = getFootprintBounds(obj_def, new_dir)
    local new_dx = rot_min_x - nfp_min_x
    local new_dy = rot_min_y - nfp_min_y

    new_objects[i] = {
      id = item.id,
      dx = new_dx,
      dy = new_dy,
      direction = new_dir,
    }
  end

  return {
    name = bp.name,
    room_id = bp.room_id,
    room_name = bp.room_name,
    width = new_W,
    height = new_H,
    swing_doors = bp.swing_doors and true or false,
    door = {
      dx = new_ddx,
      dy = new_ddy,
      wall = new_wall,
    },
    windows = new_windows,
    objects = new_objects,
    estimated_cost = bp.estimated_cost or 0,
  }
end

-- Rotate blueprint by `steps` * 90 degrees clockwise (steps in 0..3).
-- Always returns a fresh blueprint without mutating the input.
function M.rotateBlueprint(bp, steps)
  if not bp then return nil end
  local n = ((steps or 0) % 4 + 4) % 4
  if n == 0 then
    local windows = {}
    for i, w in ipairs(bp.windows or {}) do
      windows[i] = { dx = w.dx, dy = w.dy, wall = w.wall }
    end
    local objects = {}
    for i, o in ipairs(bp.objects or {}) do
      objects[i] = { id = o.id, dx = o.dx, dy = o.dy, direction = o.direction }
    end
    return {
      name = bp.name,
      room_id = bp.room_id,
      room_name = bp.room_name,
      width = bp.width,
      height = bp.height,
      swing_doors = bp.swing_doors and true or false,
      door = { dx = bp.door.dx, dy = bp.door.dy, wall = bp.door.wall },
      windows = windows,
      objects = objects,
      estimated_cost = bp.estimated_cost or 0,
    }
  end

  local cur = bp
  for _ = 1, n do
    cur = rotateBlueprintOnce90CW(cur)
  end
  return cur
end

-- Validate that a (possibly rotated) blueprint's internal objects all fit cleanly within
-- the room walls, respect locked_to_wall constraints, don't collide, and don't block the door.
function M.validateBlueprintLayout(bp)
  if not bp or not bp.width or not bp.height or not bp.door then
    return false, "Invalid blueprint data"
  end
  local w, h = bp.width, bp.height
  local d = bp.door

  -- Collect interior tiles directly inside the door (must stay clear of solid objects)
  local door_interior = {}
  local function tileKey(x, y)
    return y * 256 + x
  end
  if bp.swing_doors then
    local sx = (d.wall == "north" or d.wall == "south") and 1 or 0
    local sy = (d.wall == "west" or d.wall == "east") and 1 or 0
    for off = -1, 1 do
      door_interior[tileKey(d.dx + sx * off, d.dy + sy * off)] = true
    end
  else
    door_interior[tileKey(d.dx, d.dy)] = true
  end

  local occupied_solid = {}

  for _, item in ipairs(bp.objects or {}) do
    local obj_def = TheApp.objects and TheApp.objects[item.id]
    if not obj_def or not obj_def.orientations or not obj_def.orientations[item.direction] then
      return false, "Invalid object orientation: " .. tostring(item.id)
    end

    local orient = obj_def.orientations[item.direction]
    local fp = orient.footprint or {}
    local min_x, max_x, min_y, max_y = getFootprintBounds(obj_def, item.direction)

    -- Check locked_to_wall objects (e.g. op_sink1, x_ray_viewer only mount on North or West walls)
    if obj_def.locked_to_wall then
      local on_north = (obj_def.locked_to_wall.north == item.direction) and (item.dy + min_y == 0)
      local on_west = (obj_def.locked_to_wall.west == item.direction) and (item.dx + min_x == 0)
      if not on_north and not on_west then
        return false, "Wall-mounted item needs North or West wall (press R)"
      end
    end

    -- Check every tile in footprint lies inside the room
    for _, pt in ipairs(fp) do
      local gx = item.dx + pt[1]
      local gy = item.dy + pt[2]
      if gx < 0 or gy < 0 or gx >= w or gy >= h then
        if not pt.optional then
          return false, "Rotated item overflows room bounds (press R)"
        end
      else
        if not pt.only_passable and not pt.only_side then
          local k = tileKey(gx, gy)
          if door_interior[k] then
            return false, "Rotated item blocks room door (press R)"
          end
          if occupied_solid[k] then
            return false, "Rotated items overlap inside room (press R)"
          end
          occupied_solid[k] = true
        end
      end
    end

    local _ = max_x
    local _2 = max_y
  end

  -- BFS reachability from room door interior: guarantees no object's use_position or
  -- required passable footprint tile is sealed off (prevents findObjectNear -> nil crashes).
  local visited = {}
  local queue = {}
  local q_head = 1
  local function enqueue(gx, gy)
    if gx < 0 or gy < 0 or gx >= w or gy >= h then return end
    local k = tileKey(gx, gy)
    if not visited[k] and not occupied_solid[k] then
      visited[k] = true
      queue[#queue + 1] = { gx, gy }
    end
  end

  if bp.swing_doors then
    local sx = (d.wall == "north" or d.wall == "south") and 1 or 0
    local sy = (d.wall == "west" or d.wall == "east") and 1 or 0
    for off = -1, 1 do
      enqueue(d.dx + sx * off, d.dy + sy * off)
    end
  else
    enqueue(d.dx, d.dy)
  end

  while q_head <= #queue do
    local cur = queue[q_head]
    q_head = q_head + 1
    local cx, cy = cur[1], cur[2]
    enqueue(cx, cy - 1)
    enqueue(cx + 1, cy)
    enqueue(cx, cy + 1)
    enqueue(cx - 1, cy)
  end

  for _, item in ipairs(bp.objects or {}) do
    local obj_def = TheApp.objects and TheApp.objects[item.id]
    local orient = obj_def and obj_def.orientations and obj_def.orientations[item.direction]
    if orient then
      local has_passable_fp = false
      for _, pt in ipairs(orient.footprint or {}) do
        if pt.only_passable then
          has_passable_fp = true
          if not pt.optional then
            local ux, uy = item.dx + pt[1], item.dy + pt[2]
            if ux < 0 or uy < 0 or ux >= w or uy >= h or not visited[tileKey(ux, uy)] then
              return false, "Item blocked or unreachable (press R)"
            end
          end
        end
      end
      if has_passable_fp then
        for _, field in ipairs({ "use_position", "use_position_secondary", "handyman_position" }) do
          local up = orient[field]
          if type(up) == "table" then
            local list = (type(up[1]) == "table") and up or { up }
            local checked_any = false
            local any_reachable = false
            for _, u in ipairs(list) do
              if type(u[1]) == "number" and type(u[2]) == "number" then
                checked_any = true
                local ux, uy = item.dx + u[1], item.dy + u[2]
                if ux >= 0 and uy >= 0 and ux < w and uy < h and visited[tileKey(ux, uy)] then
                  any_reachable = true
                  break
                end
              end
            end
            if checked_any and not any_reachable then
              return false, "Item blocked or unreachable (press R)"
            end
          end
        end
      end
    end
  end

  return true, nil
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

  local rname = unwrapString(room_info.name, bp.room_id)
  local disc = hospital.room_discoveries and hospital.room_discoveries[bp.room_id]
  if not disc then
    return false, rname .. " not available on this level"
  end
  if not disc.is_discovered then
    return false, "Needs research: " .. rname
  end

  local cfg_objects = world.map and world.map.level_config and world.map.level_config.objects
  local research_prog = hospital.research and hospital.research.research_progress
  local missing_level = {}
  local missing_research = {}
  local seen_missing = {}
  for _, item in ipairs(bp.objects or {}) do
    local obj_def = TheApp.objects[item.id]
    if not obj_def then
      return false, "Unknown object: " .. tostring(item.id)
    end
    if not seen_missing[item.id] then
      local oname = unwrapString(obj_def.name, item.id)
      if cfg_objects and obj_def.thob and cfg_objects[obj_def.thob]
          and cfg_objects[obj_def.thob].AvailableForLevel == 0 then
        seen_missing[item.id] = true
        missing_level[#missing_level + 1] = oname
      elseif research_prog and research_prog[obj_def] and not research_prog[obj_def].discovered then
        seen_missing[item.id] = true
        missing_research[#missing_research + 1] = oname
      end
    end
  end

  if #missing_level > 0 then
    return false, "Unavailable here: " .. table.concat(missing_level, ", ")
  end
  if #missing_research > 0 then
    return false, "Needs research: " .. table.concat(missing_research, ", ")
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

-- Helper: returns true if an object belongs exclusively to ignore_room (including doors/slaves).
local function isObjectOwnedByRoom(o, room)
  if not o or not room then return false end
  if o == room.door or o == room.door2 then return true end
  if room.door and o == room.door.slave then return true end
  if room.door2 and o == room.door2.slave then return true end
  if room.objects and room.objects[o] then return true end
  if o.master then
    if o.master == room.door or o.master == room.door2 then return true end
    if room.objects and room.objects[o.master] then return true end
  end
  return false
end

-- Helper: returns true if (x, y) is one of ignore_room's door or door-walkable tiles.
local function isIgnoreRoomDoorTile(x, y, ignore_room)
  if not ignore_room then return false end
  local doors = { ignore_room.door, ignore_room.door2 }
  for _, d in ipairs(doors) do
    if d then
      if d.tile_x == x and d.tile_y == y then
        return true
      end
      if d.slave and d.slave.tile_x == x and d.slave.tile_y == y then
        return true
      end
      if d.getWalkableTiles then
        for _, wt in ipairs(d:getWalkableTiles()) do
          if wt[1] == x and wt[2] == y then
            return true
          end
        end
      end
    end
  end
  return false
end

-- Helper: returns true if every non-transient object on (x, y) belongs to ignore_room.
local function isTileOnlyIgnoreRoomObjects(x, y, world, ignore_room)
  if not ignore_room then return false end
  local objs = world:getObjects(x, y)
  if not objs or #objs == 0 then
    return isIgnoreRoomDoorTile(x, y, ignore_room)
  end
  for _, o in ipairs(objs) do
    local oid = o.object_type and o.object_type.id
    if not TRANSIENT_OBJECT_IDS[oid] and not isObjectOwnedByRoom(o, ignore_room) then
      return false
    end
  end
  return true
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
function M.validatePlacement(bp, tx, ty, world, hospital, ignore_room, rotation_steps)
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

  local layout_ok, layout_err = M.validateBlueprintLayout(bp)
  if not layout_ok then
    result.reason = layout_err
    return result
  end

  local room_info = TheApp.rooms[bp.room_id]
  if w < room_info.minimum_size or h < room_info.minimum_size then
    result.reason = "Room smaller than minimum size"
    return result
  end

  -- Prevent no-op move onto exact same coordinates at 0 rotation (rotating in-place IS allowed!)
  local rot_n = ((rotation_steps or 0) % 4 + 4) % 4
  if ignore_room and tx == ignore_room.x and ty == ignore_room.y and rot_n == 0 then
    result.reason = "Pick a new spot or press R to rotate"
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
          local thob = flags.thob or 0
          local blocked_by_obj = thob ~= 0 and thob ~= 62 and thob ~= 64
          if blocked_by_obj and not (ignore_room and isTileOnlyIgnoreRoomObjects(x, y, world, ignore_room)) then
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
      local thob = flags.thob or 0
      local blocked_by_obj = thob ~= 0 and thob ~= 62 and thob ~= 64
      if blocked_by_obj and not (ignore_room and isTileOnlyIgnoreRoomObjects(ox, oy, world, ignore_room)) then
        door_ok = false
        door_reason = "Door entrance blocked by object"
        break
      end
      if not flags.passable then
        if not (ignore_room and isIgnoreRoomDoorTile(ox, oy, ignore_room)
            and isTileFreeOfOtherObjects(ox, oy, world, ignore_room)) then
          door_ok = false
          door_reason = "Door entrance blocked"
          break
        end
      elseif not isTileFreeOfOtherObjects(ox, oy, world, ignore_room) then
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

-- Count humanoids still inside a room or actively walking through its door(s).
function M.countRoomOccupants(room)
  if not room then return 0 end
  local count = 0
  local counted = {}
  if room.humanoids then
    for h in pairs(room.humanoids) do
      counted[h] = true
      count = count + 1
    end
  end
  local doors = { room.door, room.door2 }
  for _, d in ipairs(doors) do
    if d and d.user and not counted[d.user] then
      local cur = d.user.getCurrentAction and d.user:getCurrentAction()
      if cur and cur.is_entering then
        counted[d.user] = true
        count = count + 1
      end
    end
  end
  return count
end

-- Drop all CallsDispatcher calls & handyman tasks referencing objects inside a room,
-- releasing any en-route handymen cleanly so they never walk to a demolished room.
function M.dropRoomObjectCalls(room, world)
  if not room or not world then return end
  local dispatcher = world.dispatcher
  local hosp = room.hospital

  if dispatcher and dispatcher.dropFromQueue then
    dispatcher:dropFromQueue(room)
  end

  local seen = {}
  local function cleanObjectCalls(obj)
    if not obj or seen[obj] then return end
    seen[obj] = true

    if dispatcher and dispatcher.dropFromQueue then
      dispatcher:dropFromQueue(obj)
    end

    if hosp and obj.tile_x and obj.tile_y and hosp.getIndexOfTask and hosp.removeHandymanTask then
      if obj.isMachine and obj:isMachine() then
        local idx = hosp:getIndexOfTask(obj.tile_x, obj.tile_y, "repairing")
        if idx ~= -1 then
          hosp:removeHandymanTask(idx, "repairing")
        end
        if obj.repairing then
          obj.repairing = nil
        end
      elseif class.is(obj, Plant) then
        local idx = hosp:getIndexOfTask(obj.tile_x, obj.tile_y, "watering")
        if idx ~= -1 then
          hosp:removeHandymanTask(idx, "watering")
        end
      end
    end
  end

  if room.objects then
    for obj in pairs(room.objects) do
      cleanObjectCalls(obj)
    end
  end
  for x = room.x, room.x + room.width - 1 do
    for y = room.y, room.y + room.height - 1 do
      local list = world:getObjects(x, y)
      if list then
        for _, obj in ipairs(list) do
          if obj ~= room.door and obj ~= room.door2 then
            cleanObjectCalls(obj)
          end
        end
      end
    end
  end
end

-- Release orphaned object reservations/user locks inside a room (beds, loos, sinks, chairs, machines).
local function releaseOrphanedObjectLocks(room, release_all)
  if not room then return end
  local seen = {}
  local function cleanObj(obj)
    if not obj or seen[obj] or obj == room.door or obj == room.door2 then return end
    seen[obj] = true
    if obj.reserved_for then
      local res = obj.reserved_for
      local still_inside = (not release_all) and room.humanoids and room.humanoids[res]
      if not still_inside then
        if obj.removeReservedUser then
          obj:removeReservedUser(res)
        else
          obj.reserved_for = nil
        end
      end
    end
    if obj.user then
      local u = obj.user
      local still_inside = (not release_all) and room.humanoids and room.humanoids[u]
      if not still_inside then
        if obj.removeUser then
          obj:removeUser(u)
        else
          obj.user = nil
        end
      end
    end
  end

  if room.objects then
    for obj in pairs(room.objects) do
      cleanObj(obj)
    end
  end
  if room.world and room.world.getObjects then
    for x = room.x, room.x + room.width - 1 do
      for y = room.y, room.y + room.height - 1 do
        local list = room.world:getObjects(x, y)
        if list then
          for _, obj in ipairs(list) do
            cleanObj(obj)
          end
        end
      end
    end
  end
end

-- Deactivate a room and safely ask all patients, staff, and handymen inside to leave,
-- handling multi-occupant rooms (Ward, Operating Theatre, Training Room, Toilets),
-- dropping en-route calls, and preventing Triage/SeekRoom from routing new patients in.
function M.evacuateRoom(room)
  if not room then return 0 end
  if room.is_active then
    room:deactivate()
  else
    -- Ensure queue is drained even if already marked inactive mid-evacuation
    if room.door and room.door.queue and room.door.queue.rerouteAllPatients then
      room.door.queue:rerouteAllPatients(room.room_info.id)
    end
  end

  -- Release en-route handymen & cancel pending repair/watering calls for objects in this room
  if room.world then
    M.dropRoomObjectCalls(room, room.world)
  end

  -- Clear reservations on both single and swing doors so nobody outside waits forever
  local doors = { room.door, room.door2 }
  for _, d in ipairs(doors) do
    if d and d.reserved_for then
      local res = d.reserved_for
      if res.isLeaving and not res:isLeaving() then
        if class.is(res, Patient) then
          res:setNextAction(SeekRoomAction(room.room_info.id))
        else
          res:setNextAction(MeanderAction())
        end
      end
      d.reserved_for = nil
    end
  end

  -- Clear orphaned reservations on beds/loos/sinks/chairs/machines from anyone not inside
  releaseOrphanedObjectLocks(room, false)

  local count = 0
  local counted = {}
  for _, d in ipairs(doors) do
    if d and d.user and not counted[d.user] then
      local cur = d.user.getCurrentAction and d.user:getCurrentAction()
      if cur and cur.is_entering then
        counted[d.user] = true
        count = count + 1
      end
    end
  end

  local is_op_theatre = room.room_info and room.room_info.id == "operating_theatre"
  local is_toilets = room.room_info and room.room_info.id == "toilets"

  -- Unblock any Operating Theatre surgeons waiting in operation_standby
  if is_op_theatre and room.staff_member_set then
    for staff, state in pairs(room.staff_member_set) do
      if state ~= "abort" then
        room.staff_member_set[staff] = "abort"
      end
    end
  end

  local HandymanCls = rawget(_G, "Handyman")
  if room.humanoids then
    for humanoid in pairs(room.humanoids) do
      if not humanoid:isLeaving() then
        if class.is(humanoid, Patient) then
          local is_stripped = type(humanoid.humanoid_class) == "string"
              and humanoid.humanoid_class:find("Stripped", 1, true) ~= nil
          if is_stripped and room.makeHumanoidDressIfNecessaryAndThenLeave then
            room:makeHumanoidDressIfNecessaryAndThenLeave(humanoid)
          else
            room:makeHumanoidLeave(humanoid)
          end
          if is_toilets then
            if humanoid.next_room_to_visit and humanoid.next_room_to_visit.room_info then
              humanoid:queueAction(SeekRoomAction(humanoid.next_room_to_visit.room_info.id))
            elseif humanoid.attributes and (humanoid.attributes.toilet_need or 0) > 0.5 then
              humanoid:queueAction(SeekRoomAction("toilets"))
            else
              humanoid:queueAction(MeanderAction())
            end
          else
            humanoid:queueAction(SeekRoomAction(room.room_info.id))
          end
        else
          if humanoid.on_call and humanoid.setCallCompleted then
            humanoid:setCallCompleted()
          end
          humanoid:setNextAction(room:createLeaveAction())
          if HandymanCls and class.is(humanoid, HandymanCls) then
            local AnswerCallCls = rawget(_G, "AnswerCallAction")
            if AnswerCallCls then
              humanoid:queueAction(AnswerCallCls())
            else
              humanoid:queueAction(MeanderAction())
            end
          else
            humanoid:queueAction(MeanderAction())
          end
        end
      end
      if not counted[humanoid] then
        counted[humanoid] = true
        count = count + 1
      end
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

-- Cleanly tear down an evacuated room without leaking entities, dispatcher calls, tasks, or wall artifacts.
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
  M.dropRoomObjectCalls(room, world)
  releaseOrphanedObjectLocks(room, true)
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

-- Remap staff.last_room from a moved old_room to new_room so resting staff return to the relocated room.
function M.remapStaffLastRoom(old_room, new_room, hospital)
  if not old_room or not new_room or not hospital or not hospital.staff then return end
  for _, staff in ipairs(hospital.staff) do
    if staff.last_room == old_room then
      staff.last_room = new_room
    end
  end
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
        -- Only place window if there is no existing wall (preserves external & adjacent walls)
        if map:getCell(wx, wy, wlayer) % 0x100 == 0 then
          tags[k] = "window"
        end
      end
    end
  end

  local door, door2
  local suffixes = { "_left", "_right" }
  local painted_walls = {}

  local function setWallRecorded(x, y, layer, block_id)
    painted_walls[#painted_walls + 1] = { x, y, layer, map:getCell(x, y, layer) }
    map:setCell(x, y, layer, block_id)
  end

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
      setWallRecorded(x, y, layer, flag + wall_type[tiles][dir .. suffixes[2 - num]])
    elseif tag == "nothing" then
      setWallRecorded(x, y, layer, flag + wall_type[tiles][dir .. suffixes[num + 1]])
    else
      setWallRecorded(x, y, layer, flag + wall_type[tiles][dir])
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
    -- Roll back any walls or swing slave door constructed before failure
    if door2 then
      world:destroyEntity(door2)
    end
    for i = #painted_walls, 1, -1 do
      local pw = painted_walls[i]
      map:setCell(pw[1], pw[2], pw[3], pw[4])
    end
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

-- Summarize blueprint objects as a short human-readable list for UI display.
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

--------------------------------------------------------------------------------
-- Factorio-Style Blueprint Share Codes (CTHBP1:<base64url>.<CRC32>)
-- Pure deterministic parser/serializer: NEVER executes load() on user strings.
--------------------------------------------------------------------------------

local B64_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local B64_ENC = {}
local B64_DEC = {}
for i = 1, 64 do
  local ch = B64_ALPHABET:sub(i, i)
  B64_ENC[i - 1] = ch
  B64_DEC[string.byte(ch)] = i - 1
end

local CRC32_TABLE = {}
for i = 0, 255 do
  local c = i
  for _ = 1, 8 do
    if (c & 1) ~= 0 then
      c = 0xEDB88320 ~ (c >> 1)
    else
      c = c >> 1
    end
  end
  CRC32_TABLE[i] = c
end

local function computeCrc32Hex(str)
  local crc = 0xFFFFFFFF
  for i = 1, #str do
    local b = string.byte(str, i)
    crc = CRC32_TABLE[(crc ~ b) & 0xFF] ~ (crc >> 8)
  end
  crc = (crc ~ 0xFFFFFFFF) & 0xFFFFFFFF
  return string.format("%08X", crc)
end

local function base64UrlEncode(data)
  local out = {}
  local len = #data
  local i = 1
  while i <= len do
    local b1 = string.byte(data, i)
    local b2 = (i + 1 <= len) and string.byte(data, i + 1) or nil
    local b3 = (i + 2 <= len) and string.byte(data, i + 2) or nil
    local n = (b1 << 16) | ((b2 or 0) << 8) | (b3 or 0)
    out[#out + 1] = B64_ENC[(n >> 18) & 63]
    out[#out + 1] = B64_ENC[(n >> 12) & 63]
    if b2 then
      out[#out + 1] = B64_ENC[(n >> 6) & 63]
    end
    if b3 then
      out[#out + 1] = B64_ENC[n & 63]
    end
    i = i + 3
  end
  return table.concat(out)
end

local function base64UrlDecode(str)
  local len = #str
  if len == 0 or (len % 4) == 1 then
    return nil, "Invalid share code length"
  end
  local out = {}
  local i = 1
  while i <= len do
    local c1 = B64_DEC[string.byte(str, i)]
    local c2 = B64_DEC[string.byte(str, i + 1)]
    if not c1 or not c2 then
      return nil, "Invalid character in share code"
    end
    local c3, c4
    if i + 2 <= len then
      c3 = B64_DEC[string.byte(str, i + 2)]
      if not c3 then return nil, "Invalid character in share code" end
    end
    if i + 3 <= len then
      c4 = B64_DEC[string.byte(str, i + 3)]
      if not c4 then return nil, "Invalid character in share code" end
    end
    local n = (c1 << 18) | (c2 << 12) | ((c3 or 0) << 6) | (c4 or 0)
    out[#out + 1] = string.char((n >> 16) & 0xFF)
    if c3 then
      out[#out + 1] = string.char((n >> 8) & 0xFF)
    end
    if c4 then
      out[#out + 1] = string.char(n & 0xFF)
    end
    i = i + 4
  end
  return table.concat(out), nil
end

local DIR_TO_SHORT = { north = "n", east = "e", south = "s", west = "w" }
local SHORT_TO_DIR = { n = "north", e = "east", s = "south", w = "west" }

local function hexEncode(s)
  return (s:gsub(".", function(c) return string.format("%02X", string.byte(c)) end))
end

local function hexDecode(h)
  if (#h % 2) ~= 0 or not h:match("^[0-9A-Fa-f]*$") then
    return nil
  end
  return (h:gsub("..", function(pair) return string.char(tonumber(pair, 16)) end))
end

local function sanitizeShareName(name)
  local raw = (ModLoader and ModLoader.sanitizeFont01V)
      and ModLoader.sanitizeFont01V(name)
      or tostring(name or ""):gsub("[%c|/\\[%]]", " ")
  local s = raw:gsub("%s+", " "):match("^%s*(.-)%s*$")
  if #s > 28 then s = s:sub(1, 28) end
  return s
end

-- Export a blueprint table to a deterministic, checksummed CTHBP1 share code string.
function M.exportShareCode(bp)
  if type(bp) ~= "table" or not bp.room_id or not bp.width or not bp.height or not bp.door then
    return nil, "Invalid blueprint data"
  end
  local d_short = DIR_TO_SHORT[bp.door.wall]
  if not d_short then
    return nil, "Invalid door wall"
  end

  local wins = {}
  for _, w in ipairs(bp.windows or {}) do
    local ws = DIR_TO_SHORT[w.wall]
    if ws and w.dx ~= nil and w.dy ~= nil then
      wins[#wins + 1] = { dx = math.floor(w.dx), dy = math.floor(w.dy), ws = ws }
    end
  end
  table.sort(wins, function(a, b)
    if a.dy ~= b.dy then return a.dy < b.dy end
    if a.dx ~= b.dx then return a.dx < b.dx end
    return a.ws < b.ws
  end)
  local win_parts = {}
  for _, w in ipairs(wins) do
    win_parts[#win_parts + 1] = string.format("%d,%d,%s", w.dx, w.dy, w.ws)
  end

  local objs = {}
  for _, o in ipairs(bp.objects or {}) do
    local ds = DIR_TO_SHORT[o.direction]
    if o.id and ds and o.dx ~= nil and o.dy ~= nil then
      objs[#objs + 1] = { id = tostring(o.id), dx = math.floor(o.dx), dy = math.floor(o.dy), ds = ds }
    end
  end
  table.sort(objs, function(a, b)
    if a.id ~= b.id then return a.id < b.id end
    if a.dy ~= b.dy then return a.dy < b.dy end
    if a.dx ~= b.dx then return a.dx < b.dx end
    return a.ds < b.ds
  end)
  local obj_parts = {}
  for _, o in ipairs(objs) do
    obj_parts[#obj_parts + 1] = string.format("%s,%d,%d,%s", o.id, o.dx, o.dy, o.ds)
  end

  local clean_name = sanitizeShareName(bp.name or bp.room_name or bp.room_id)
  local fields = {
    "v=1",
    "r=" .. tostring(bp.room_id),
    "w=" .. tostring(math.floor(bp.width)),
    "h=" .. tostring(math.floor(bp.height)),
    "s=" .. (bp.swing_doors and "1" or "0"),
    string.format("d=%d,%d,%s", math.floor(bp.door.dx), math.floor(bp.door.dy), d_short),
  }
  if #win_parts > 0 then
    fields[#fields + 1] = "W=" .. table.concat(win_parts, ":")
  end
  if #obj_parts > 0 then
    fields[#fields + 1] = "O=" .. table.concat(obj_parts, ":")
  end
  if #clean_name > 0 then
    fields[#fields + 1] = "N=" .. hexEncode(clean_name)
  end

  local payload = table.concat(fields, ";")
  local crc_hex = computeCrc32Hex(payload)
  local encoded = base64UrlEncode(payload)
  return "CTHBP1:" .. encoded .. "." .. crc_hex, nil
end

local function parseStrictInt(s)
  if type(s) ~= "string" or not s:match("^%-?%d+$") then return nil end
  return tonumber(s)
end

-- Import and strictly validate a CTHBP1 share code string into a blueprint table.
function M.importShareCode(raw_str, hospital, world)
  if type(raw_str) ~= "string" then
    return nil, "Share code must be text"
  end
  local cleaned = raw_str:gsub("%s+", "")
  if #cleaned == 0 then
    return nil, "Paste a CTHBP1 blueprint code first"
  end
  if #cleaned > 8192 then
    return nil, "Share code is too long"
  end

  local prefix, body, crc_given = cleaned:match("^(CTHBP1):([A-Za-z0-9%-_]+)%.([0-9A-Fa-f]+)$")
  if not prefix or not body or not crc_given or #crc_given ~= 8 then
    return nil, "Invalid share code format (expected CTHBP1:...)"
  end

  local payload, dec_err = base64UrlDecode(body)
  if not payload then
    return nil, dec_err or "Failed to decode share code"
  end

  local expected_crc = computeCrc32Hex(payload)
  if expected_crc ~= crc_given:upper() then
    return nil, "Corrupted blueprint code (checksum mismatch)"
  end

  local kv = {}
  for token in payload:gmatch("[^;]+") do
    local k, v = token:match("^([A-Za-z])=(.*)$")
    if not k then
      return nil, "Malformed field in blueprint code"
    end
    kv[k] = v
  end

  if kv.v ~= "1" then
    return nil, "Unsupported blueprint code version"
  end

  local room_id = kv.r
  if not room_id or not room_id:match("^[a-z0-9_]+$") then
    return nil, "Invalid room id in blueprint code"
  end
  local room_info = TheApp.rooms and TheApp.rooms[room_id]
  if not room_info then
    return nil, "Unknown room type: " .. tostring(room_id)
  end

  local w = parseStrictInt(kv.w)
  local h = parseStrictInt(kv.h)
  local min_sz = room_info.minimum_size or 3
  if not w or not h or w < min_sz or h < min_sz or w > 40 or h > 40 then
    return nil, "Invalid room dimensions in blueprint code"
  end

  local swing_doors = (kv.s == "1")
  if room_info.swing_doors ~= nil then
    swing_doors = room_info.swing_doors and true or false
  end

  local ddx_s, ddy_s, dw_s = (kv.d or ""):match("^(%-?%d+),(%-?%d+),([nesw])$")
  local ddx = parseStrictInt(ddx_s)
  local ddy = parseStrictInt(ddy_s)
  local dwall = SHORT_TO_DIR[dw_s]
  if not ddx or not ddy or not dwall then
    return nil, "Invalid door data in blueprint code"
  end
  local door_on_wall =
      (dwall == "north" and ddy == 0 and ddx >= 0 and ddx < w) or
      (dwall == "south" and ddy == h - 1 and ddx >= 0 and ddx < w) or
      (dwall == "west" and ddx == 0 and ddy >= 0 and ddy < h) or
      (dwall == "east" and ddx == w - 1 and ddy >= 0 and ddy < h)
  if not door_on_wall then
    return nil, "Door does not lie on room wall"
  end
  if swing_doors then
    if dwall == "north" or dwall == "south" then
      if ddx < 2 or ddx > w - 2 then
        return nil, "Swing door too close to room corner"
      end
    else
      if ddy < 2 or ddy > h - 2 then
        return nil, "Swing door too close to room corner"
      end
    end
  end

  local windows = {}
  if kv.W and #kv.W > 0 then
    for wtok in kv.W:gmatch("[^:]+") do
      local wx_s, wy_s, ww_s = wtok:match("^(%-?%d+),(%-?%d+),([nesw])$")
      local wx = parseStrictInt(wx_s)
      local wy = parseStrictInt(wy_s)
      local wwall = SHORT_TO_DIR[ww_s]
      if not wx or not wy or not wwall then
        return nil, "Invalid window data in blueprint code"
      end
      local on_wall =
          (wwall == "north" and wy == 0 and wx >= 0 and wx < w) or
          (wwall == "south" and wy == h - 1 and wx >= 0 and wx < w) or
          (wwall == "west" and wx == 0 and wy >= 0 and wy < h) or
          (wwall == "east" and wx == w - 1 and wy >= 0 and wy < h)
      if not on_wall then
        return nil, "Window does not lie on room wall"
      end
      windows[#windows + 1] = { dx = wx, dy = wy, wall = wwall }
    end
  end

  local objects = {}
  if kv.O and #kv.O > 0 then
    for otok in kv.O:gmatch("[^:]+") do
      local oid, ox_s, oy_s, od_s = otok:match("^([a-z0-9_]+),(%-?%d+),(%-?%d+),([nesw])$")
      local ox = parseStrictInt(ox_s)
      local oy = parseStrictInt(oy_s)
      local odir = SHORT_TO_DIR[od_s]
      if not oid or not ox or not oy or not odir then
        return nil, "Invalid object data in blueprint code"
      end
      if TRANSIENT_OBJECT_IDS[oid] then
        return nil, "Disallowed transient object: " .. oid
      end
      local obj_def = TheApp.objects and TheApp.objects[oid]
      if not obj_def or not obj_def.orientations or not obj_def.orientations[odir] then
        return nil, "Unknown or invalid object: " .. oid
      end
      objects[#objects + 1] = { id = oid, dx = ox, dy = oy, direction = odir }
    end
  end

  local room_name_str = unwrapString(room_info.name, room_id)
  local bp_name = string.format("%s (%dx%d)", room_name_str, w, h)
  if kv.N and #kv.N > 0 then
    local decoded_name = hexDecode(kv.N)
    if not decoded_name then
      return nil, "Invalid name encoding in blueprint code"
    end
    local clean = sanitizeShareName(decoded_name)
    if #clean > 0 then
      bp_name = clean
    end
  end

  local bp = {
    name = bp_name,
    room_id = room_id,
    room_name = room_name_str,
    width = w,
    height = h,
    swing_doors = swing_doors,
    door = { dx = ddx, dy = ddy, wall = dwall },
    windows = windows,
    objects = objects,
    estimated_cost = 0,
  }

  local ok_layout, layout_err = M.validateBlueprintLayout(bp)
  if not ok_layout then
    return nil, layout_err or "Blueprint layout failed validation"
  end

  local wld = world or (TheApp and TheApp.world)
  local hosp = hospital or (wld and wld.getLocalPlayerHospital and wld:getLocalPlayerHospital())
  if hosp and wld then
    bp.estimated_cost = M.computeCost(bp, hosp, wld)
  end

  return bp, nil
end

-- Return fresh copies of the 6 Pro Starter Templates with live localized names & costs.
function M.getStarterBlueprints(hospital, world)
  local starters_mod = ModLoader.requireModFile("room_blueprints", "starters.lua")
  local list = starters_mod and starters_mod.getAll and starters_mod.getAll() or {}
  local wld = world or (TheApp and TheApp.world)
  local hosp = hospital or (wld and wld.getLocalPlayerHospital and wld:getLocalPlayerHospital())
  for _, bp in ipairs(list) do
    local room_info = TheApp and TheApp.rooms and TheApp.rooms[bp.room_id]
    if room_info and room_info.name then
      bp.room_name = unwrapString(room_info.name, bp.room_name or bp.room_id)
    end
    if hosp and wld then
      bp.estimated_cost = M.computeCost(bp, hosp, wld)
    end
  end
  return list
end

return M
