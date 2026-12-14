-- Room Blueprints & Relocator: Corridor Auto-Furnisher & Auto-Thermostat
-- Analyzes owned plot corridor tiles, proposes a balanced non-blocking layout of
-- radiators, benches, drinks machines, bins, and plants, and smoothly keeps
-- hospital radiator heat inside CorsixTH's ideal 0.24..0.34 patient warmth band.

local M = {}

local WALL_TRAVEL_FLAG = {
  north = "travelNorth",
  east  = "travelEast",
  south = "travelSouth",
  west  = "travelWest",
}

local WALL_BUILD_FLAG = {
  north = "buildableNorth",
  east  = "buildableEast",
  south = "buildableSouth",
  west  = "buildableWest",
}

-- When backing a bench/drinks_machine against a wall, it faces away from that wall.
local WALL_TO_FACING = {
  north = "south",
  east  = "west",
  south = "north",
  west  = "east",
}

local FACING_FRONT_OFFSET = {
  north = { 0, -1 },
  east  = { 1, 0 },
  south = { 0, 1 },
  west  = { -1, 0 },
}

local CARDINALS = {
  { dx = 0, dy = -1, wall = "north", flag = "travelNorth" },
  { dx = 1, dy = 0,  wall = "east",  flag = "travelEast"  },
  { dx = 0, dy = 1,  wall = "south", flag = "travelSouth" },
  { dx = -1, dy = 0, wall = "west",  flag = "travelWest"  },
}

local FURNISH_IDS = { "radiator", "bench", "drinks_machine", "bin", "plant" }

local WARMTH_LOW = 0.24
local WARMTH_HIGH = 0.34
local THERMOSTAT_CHECK_TICKS = 45
local THERMOSTAT_ADJUST_COOLDOWN = 180

-- Module-local throttle state (never persisted on World/Hospital)
local tick_counter = 0
local last_adjust_tick = -9999

local function tileKey(x, y)
  return y * 1024 + x
end

local function dist2(x1, y1, x2, y2)
  local dx = x1 - x2
  local dy = y1 - y2
  return dx * dx + dy * dy
end

local function manhattan(x1, y1, x2, y2)
  return math.abs(x1 - x2) + math.abs(y1 - y2)
end

local function unwrapString(val, fallback)
  if ModLoader and ModLoader.unwrapString then
    local s = ModLoader.unwrapString(val, fallback)
    if type(s) == "string" then return s end
  end
  if val == nil then return fallback or "" end
  return tostring(val)
end

-- Check whether an object id is available and buildable on the current level.
local function isObjectAvailable(obj_id, hospital, world)
  local obj_def = TheApp and TheApp.objects and TheApp.objects[obj_id]
  if not obj_def then return false end
  local cfg_objects = world.map and world.map.level_config and world.map.level_config.objects
  if cfg_objects and obj_def.thob and cfg_objects[obj_def.thob] then
    if cfg_objects[obj_def.thob].AvailableForLevel == 0 then
      return false
    end
  end
  local research_prog = hospital.research and hospital.research.research_progress
  if research_prog and research_prog[obj_def] and not research_prog[obj_def].discovered then
    return false
  end
  return true
end

-- Return a sorted list of owned plots for the player's hospital.
function M.listOwnedPlots(world, hospital)
  local list = {}
  if not world or not world.map or not world.map.th or not hospital then
    return list
  end
  local map = world.map.th
  local map_w, map_h = world.map.width, world.map.height
  local player_id = hospital:getPlayerIndex()
  local by_parcel = {}
  local flags = {}

  for y = 2, map_h - 1 do
    for x = 2, map_w - 1 do
      map:getCellFlags(x, y, flags)
      if flags.hospital and flags.owner == player_id and flags.parcelId and flags.parcelId > 0 then
        local pid = flags.parcelId
        local entry = by_parcel[pid]
        if not entry then
          entry = {
            parcel_id = pid,
            total_tiles = 0,
            corridor_tiles = 0,
            sum_x = 0,
            sum_y = 0,
          }
          by_parcel[pid] = entry
        end
        entry.total_tiles = entry.total_tiles + 1
        entry.sum_x = entry.sum_x + x
        entry.sum_y = entry.sum_y + y
        if flags.roomId == 0 and flags.passable then
          entry.corridor_tiles = entry.corridor_tiles + 1
        end
      end
    end
  end

  for _, entry in pairs(by_parcel) do
    entry.center_x = math.floor(entry.sum_x / math.max(1, entry.total_tiles) + 0.5)
    entry.center_y = math.floor(entry.sum_y / math.max(1, entry.total_tiles) + 0.5)
    entry.sum_x = nil
    entry.sum_y = nil
    list[#list + 1] = entry
  end

  table.sort(list, function(a, b)
    return a.parcel_id < b.parcel_id
  end)
  return list
end

-- Local BFS check: returns true if blocking solid tile (bx, by) leaves all
-- adjacent passable corridor neighbors mutually connected within a 7-tile radius.
local function keepsCorridorConnected(bx, by, passable_set, blocked_solid, world)
  local map = world.map.th
  local neighbors = {}
  local flags = {}
  map:getCellFlags(bx, by, flags)

  for _, dir in ipairs(CARDINALS) do
    if flags[dir.flag] then
      local nx, ny = bx + dir.dx, by + dir.dy
      local nk = tileKey(nx, ny)
      if passable_set[nk] and not blocked_solid[nk] then
        neighbors[#neighbors + 1] = { x = nx, y = ny, k = nk }
      end
    end
  end

  if #neighbors <= 1 then
    return true
  end

  local start = neighbors[1]
  local visited = { [start.k] = true }
  local queue = { start }
  local head = 1
  local target_needed = #neighbors - 1
  local found = 0
  local targets = {}
  for i = 2, #neighbors do
    targets[neighbors[i].k] = true
  end

  local bkey = tileKey(bx, by)
  local nflags = {}
  while head <= #queue do
    local cur = queue[head]
    head = head + 1
    map:getCellFlags(cur.x, cur.y, nflags)
    for _, dir in ipairs(CARDINALS) do
      if nflags[dir.flag] then
        local nx, ny = cur.x + dir.dx, cur.y + dir.dy
        if math.abs(nx - bx) <= 6 and math.abs(ny - by) <= 6 then
          local nk = tileKey(nx, ny)
          if nk ~= bkey and not visited[nk] and passable_set[nk] and not blocked_solid[nk] then
            visited[nk] = true
            if targets[nk] then
              found = found + 1
              if found >= target_needed then
                return true
              end
            end
            queue[#queue + 1] = { x = nx, y = ny, k = nk }
          end
        end
      end
    end
  end

  return false
end

-- Build a smart, non-blocking corridor furnishing plan for the given owned plot.
function M.planPlot(world, hospital, parcel_id)
  if not world or not world.map or not world.map.th or not hospital or not parcel_id then
    return nil, "Invalid hospital or plot"
  end

  local map = world.map.th
  local map_w, map_h = world.map.width, world.map.height
  local player_id = hospital:getPlayerIndex()

  -- Collect room door anchor tiles and protect a clearance buffer around every door
  local protected = {}
  local door_points = {}
  local entrance_points = {}
  local function markProtectedRadius(cx, cy, radius)
    for dy = -radius, radius do
      for dx = -radius, radius do
        protected[tileKey(cx + dx, cy + dy)] = true
      end
    end
  end

  if world.rooms then
    for _, room in pairs(world.rooms) do
      if room and room.hospital == hospital then
        local is_swing = (room.door2 ~= nil) or (room.room_info and room.room_info.swing_doors)
        local door_radius = is_swing and 2 or 1
        local doors = { room.door, room.door2 }
        for _, d in ipairs(doors) do
          if d then
            if d.tile_x and d.tile_y then
              markProtectedRadius(d.tile_x, d.tile_y, door_radius)
              door_points[#door_points + 1] = { x = d.tile_x, y = d.tile_y }
            end
            if d.slave and d.slave.tile_x and d.slave.tile_y then
              markProtectedRadius(d.slave.tile_x, d.slave.tile_y, door_radius)
            end
            if d.getWalkableTiles then
              for _, wt in ipairs(d:getWalkableTiles()) do
                markProtectedRadius(wt[1], wt[2], door_radius)
              end
            end
          end
        end
      end
    end
  end

  -- Protect spawn points & heliport
  if world.spawn_points then
    for _, sp in ipairs(world.spawn_points) do
      if sp.x and sp.y then
        markProtectedRadius(sp.x, sp.y, 2)
      end
    end
  end

  -- Scan corridor tiles in parcel_id (plus adjacent corridor passable_set for BFS connectivity)
  local passable_set = {}
  local corridor_tiles = {}
  local wall_candidates = {} -- { x, y, walls = { "north", ... }, buildable, min_door_dist }
  local existing_by_id = {
    radiator = {},
    bench = {},
    drinks_machine = {},
    bin = {},
    plant = {},
  }
  local flags = {}
  local nflags = {}

  for y = 2, map_h - 1 do
    for x = 2, map_w - 1 do
      map:getCellFlags(x, y, flags)
      if flags.hospital and flags.owner == player_id and flags.roomId == 0 then
        local k = tileKey(x, y)
        if flags.passable then
          passable_set[k] = true
        end

        -- Protect hospital main entrance (any hospital tile with open travel to non-hospital)
        for _, dir in ipairs(CARDINALS) do
          if flags[dir.flag] then
            local nx, ny = x + dir.dx, y + dir.dy
            if world:isOnMap(nx, ny) then
              map:getCellFlags(nx, ny, nflags)
              if not nflags.hospital then
                markProtectedRadius(x, y, 2)
                entrance_points[#entrance_points + 1] = { x = x, y = y }
                break
              end
            end
          end
        end

        -- Protect reception desks (thob 11) and count existing corridor items in target parcel
        if flags.parcelId == parcel_id then
          if flags.thob == 11 then
            markProtectedRadius(x, y, 2)
          end
          local objs = world:getObjects(x, y)
          if objs then
            for _, o in ipairs(objs) do
              local oid = o and o.object_type and o.object_type.id
              if oid == "reception_desk" then
                markProtectedRadius(x, y, 2)
                if o.getWalkableTiles then
                  for _, wt in ipairs(o:getWalkableTiles()) do
                    markProtectedRadius(wt[1], wt[2], 2)
                  end
                end
              elseif oid and existing_by_id[oid] then
                existing_by_id[oid][#existing_by_id[oid] + 1] = { x = x, y = y }
              end
            end
          end
          if flags.passable then
            corridor_tiles[#corridor_tiles + 1] = { x = x, y = y }
          end
        end
      end
    end
  end

  -- Count doors touching or inside this plot to scale bench demand cleanly
  local plot_doors = {}
  for _, dp in ipairs(door_points) do
    local dpid = world.map.getParcelId and world.map:getParcelId(dp.x, dp.y)
    if dpid == parcel_id then
      plot_doors[#plot_doors + 1] = dp
    end
  end

  -- Build wall-adjacent corridor candidate list
  for _, ct in ipairs(corridor_tiles) do
    local x, y = ct.x, ct.y
    local k = tileKey(x, y)
    if not protected[k] then
      map:getCellFlags(x, y, flags)
      local thob = flags.thob or 0
      local free_thob = (thob == 0 or thob == 62 or thob == 64)
      local excl_ok = true
      if world.isTileExclusivelyPassable then
        excl_ok = world:isTileExclusivelyPassable(x, y, 10)
      end
      if free_thob and excl_ok then
        local walls = {}
        local build_walls = {}
        for _, dir in ipairs(CARDINALS) do
          if not flags[dir.flag] then
            walls[#walls + 1] = dir.wall
            if flags[WALL_BUILD_FLAG[dir.wall]] then
              build_walls[dir.wall] = true
            end
          end
        end
        if #walls > 0 then
          local min_dd = 999
          for _, dp in ipairs(plot_doors) do
            local d = manhattan(x, y, dp.x, dp.y)
            if d < min_dd then min_dd = d end
          end
          local min_ed = 999
          for _, ep in ipairs(entrance_points) do
            local d = manhattan(x, y, ep.x, ep.y)
            if d < min_ed then min_ed = d end
          end
          local tile_temp = nil
          if map.getCellTemperature then
            local ok_t, t_val = pcall(map.getCellTemperature, map, x, y)
            if ok_t and type(t_val) == "number" then
              tile_temp = t_val
            end
          end
          wall_candidates[#wall_candidates + 1] = {
            x = x,
            y = y,
            k = k,
            walls = walls,
            build_walls = build_walls,
            buildable = flags.buildable == true,
            min_door_dist = min_dd,
            min_entrance_dist = min_ed,
            temp = tile_temp,
          }
        end
      end
    end
  end

  local used_tile = {}      -- tiles claimed by any planned item
  local blocked_solid = {}  -- tiles claimed by solid full-tile items
  local reserved_front = {} -- passable front tiles needed by planned benches/drinks_machines
  local planned_items = {}
  local counts = {
    radiator = 0,
    bench = 0,
    drinks_machine = 0,
    bin = 0,
    plant = 0,
  }
  local placed_by_id = {
    radiator = {},
    bench = {},
    drinks_machine = {},
    bin = {},
    plant = {},
  }
  for id, arr in pairs(existing_by_id) do
    for i, pt in ipairs(arr) do
      placed_by_id[id][i] = pt
    end
  end

  local function minDistToList(x, y, arr)
    local best = 999999
    for _, pt in ipairs(arr) do
      local d = dist2(x, y, pt.x, pt.y)
      if d < best then best = d end
    end
    return best
  end

  local function itemCost(id)
    if world.free_build_mode then return 0 end
    return hospital:getObjectBuildCost(id) or 0
  end

  local function canPlaceSide(cand, id)
    if used_tile[cand.k] or blocked_solid[cand.k] or reserved_front[cand.k] then
      return nil
    end
    if id == "radiator" then
      for _, w in ipairs(cand.walls) do
        if cand.build_walls[w] then
          return w
        end
      end
      return nil
    elseif id == "bin" then
      -- Bin supports north (north wall) and east (which maps to west wall in CorsixTH!)
      for _, w in ipairs(cand.walls) do
        if w == "north" and cand.build_walls.north then
          return "north"
        elseif w == "west" and cand.build_walls.west then
          return "east"
        end
      end
      return nil
    end
    return nil
  end

  local function countOpenCorridorNeighbors(cx, cy, exclude_key)
    local open_n = 0
    local cf = map:getCellFlags(cx, cy)
    for _, dir in ipairs(CARDINALS) do
      if cf[dir.flag] then
        local nx, ny = cx + dir.dx, cy + dir.dy
        local nk = tileKey(nx, ny)
        if nk ~= exclude_key and passable_set[nk] and not blocked_solid[nk] then
          open_n = open_n + 1
        end
      end
    end
    return open_n
  end

  local function canPlaceSolidWithFront(cand)
    if not cand.buildable or used_tile[cand.k] or blocked_solid[cand.k] or reserved_front[cand.k] then
      return nil
    end
    if not keepsCorridorConnected(cand.x, cand.y, passable_set, blocked_solid, world) then
      return nil
    end
    for _, w in ipairs(cand.walls) do
      local facing = WALL_TO_FACING[w]
      local off = FACING_FRONT_OFFSET[facing]
      local fx, fy = cand.x + off[1], cand.y + off[2]
      local fk = tileKey(fx, fy)
      -- Front tile must be open, non-protected, and retain >= 2 open neighbors (never pinches a 2-tile hall!)
      if passable_set[fk] and not blocked_solid[fk] and not protected[fk] then
        local cflags = map:getCellFlags(cand.x, cand.y)
        local front_travel = WALL_TRAVEL_FLAG[facing]
        if cflags[front_travel] and countOpenCorridorNeighbors(fx, fy, cand.k) >= 2 then
          return facing, fx, fy, fk
        end
      end
    end
    return nil
  end

  local function canPlacePlant(cand)
    if not cand.buildable or used_tile[cand.k] or blocked_solid[cand.k] or reserved_front[cand.k] then
      return false
    end
    return keepsCorridorConnected(cand.x, cand.y, passable_set, blocked_solid, world)
  end

  local function commitItem(id, x, y, dir, is_solid, front_key)
    local k = tileKey(x, y)
    used_tile[k] = true
    if is_solid then
      blocked_solid[k] = true
    end
    if front_key then
      reserved_front[front_key] = true
    end
    local cost = itemCost(id)
    planned_items[#planned_items + 1] = {
      id = id,
      x = x,
      y = y,
      direction = dir,
      cost = cost,
    }
    counts[id] = counts[id] + 1
    placed_by_id[id][#placed_by_id[id] + 1] = { x = x, y = y }
  end

  local n_corr = #corridor_tiles

  -- 1. Radiators: hunt real cold spots (getCellTemperature) + even wall spacing
  if isObjectAvailable("radiator", hospital, world) then
    local target = math.max(2, math.min(12, math.floor(n_corr / 28) + 1))
    local min_d2 = 7 * 7
    while #placed_by_id.radiator < target do
      local best_cand, best_dir, best_score = nil, nil, -999999
      for _, cand in ipairs(wall_candidates) do
        local dir = canPlaceSide(cand, "radiator")
        if dir then
          local d2 = minDistToList(cand.x, cand.y, placed_by_id.radiator)
          if d2 >= min_d2 then
            local cold_bonus = 0
            if cand.temp ~= nil then
              -- Strongly prioritize tiles below 0.34 comfort ceiling (especially cold spots < 0.24)
              cold_bonus = math.max(0, (0.36 - cand.temp) * 140)
            end
            local spread_bonus = math.min(35, math.sqrt(d2))
            local score = cold_bonus + spread_bonus
            if score > best_score then
              best_score = score
              best_cand = cand
              best_dir = dir
            end
          end
        end
      end
      if not best_cand then break end
      commitItem("radiator", best_cand.x, best_cand.y, best_dir, false, nil)
    end
  end

  -- 2. Benches: cluster within 3-6 tiles of room doors where patient queues actually sit
  if isObjectAvailable("bench", hospital, world) then
    local target = math.max(2, math.min(10, math.max(#plot_doors * 2, math.floor(n_corr / 35))))
    local min_d2 = 2 * 2
    while #placed_by_id.bench < target do
      local best_cand, best_dir, best_fk, best_score = nil, nil, nil, -999999
      for _, cand in ipairs(wall_candidates) do
        local dir, _, _, fk = canPlaceSolidWithFront(cand)
        if dir then
          local d2 = minDistToList(cand.x, cand.y, placed_by_id.bench)
          if d2 >= min_d2 then
            local door_bonus = 0
            if cand.min_door_dist >= 2 and cand.min_door_dist <= 6 then
              door_bonus = 55 - math.abs(cand.min_door_dist - 4) * 8
            elseif cand.min_door_dist <= 9 then
              door_bonus = 24 - (cand.min_door_dist - 6) * 5
            end
            local spread_bonus = math.min(18, math.sqrt(d2))
            local score = door_bonus + spread_bonus
            if score > best_score then
              best_score = score
              best_cand = cand
              best_dir = dir
              best_fk = fk
            end
          end
        end
      end
      if not best_cand then break end
      commitItem("bench", best_cand.x, best_cand.y, best_dir, true, best_fk)
    end
  end

  -- 3. Drinks Machines: place near high-traffic waiting corridors (near doors & benches), well spaced
  if isObjectAvailable("drinks_machine", hospital, world) then
    local target = math.max(1, math.min(4, math.floor(n_corr / 85) + 1))
    local min_d2 = 10 * 10
    while #placed_by_id.drinks_machine < target do
      local best_cand, best_dir, best_fk, best_score = nil, nil, nil, -999999
      for _, cand in ipairs(wall_candidates) do
        local dir, _, _, fk = canPlaceSolidWithFront(cand)
        if dir then
          local d2 = minDistToList(cand.x, cand.y, placed_by_id.drinks_machine)
          if d2 >= min_d2 then
            local door_bonus = (cand.min_door_dist <= 8) and (36 - cand.min_door_dist * 3) or 0
            local bench_d = math.sqrt(minDistToList(cand.x, cand.y, placed_by_id.bench))
            local bench_bonus = (bench_d <= 6) and (28 - bench_d * 3) or 0
            local score = door_bonus + bench_bonus + math.min(20, math.sqrt(d2))
            if score > best_score then
              best_score = score
              best_cand = cand
              best_dir = dir
              best_fk = fk
            end
          end
        end
      end
      if not best_cand then break end
      commitItem("drinks_machine", best_cand.x, best_cand.y, best_dir, true, best_fk)
    end
  end

  -- 4. Bins: place right near Drinks Machines & Benches where patients drop cans & litter
  if isObjectAvailable("bin", hospital, world) then
    local target = math.max(2, math.min(10, math.floor(n_corr / 34) + 1))
    local min_d2 = 6 * 6
    while #placed_by_id.bin < target do
      local best_cand, best_dir, best_score = nil, nil, -999999
      for _, cand in ipairs(wall_candidates) do
        local dir = canPlaceSide(cand, "bin")
        if dir then
          local d2 = minDistToList(cand.x, cand.y, placed_by_id.bin)
          if d2 >= min_d2 then
            local drink_d = math.sqrt(minDistToList(cand.x, cand.y, placed_by_id.drinks_machine))
            local drink_bonus = (drink_d <= 5) and (48 - drink_d * 7) or 0
            local bench_d = math.sqrt(minDistToList(cand.x, cand.y, placed_by_id.bench))
            local bench_bonus = (bench_d <= 5) and (28 - bench_d * 4) or 0
            local door_bonus = (cand.min_door_dist <= 7) and (16 - cand.min_door_dist) or 0
            local score = drink_bonus + bench_bonus + door_bonus + math.min(16, math.sqrt(d2))
            if score > best_score then
              best_score = score
              best_cand = cand
              best_dir = dir
            end
          end
        end
      end
      if not best_cand then break end
      commitItem("bin", best_cand.x, best_cand.y, best_dir, false, nil)
    end
  end

  -- 5. Plants: near hospital entrances & main corridors to maximize VIP decor impressions
  if isObjectAvailable("plant", hospital, world) then
    local target = math.max(2, math.min(10, math.floor(n_corr / 38) + 1))
    local min_d2 = 7 * 7
    while #placed_by_id.plant < target do
      local best_cand, best_score = nil, -999999
      for _, cand in ipairs(wall_candidates) do
        if canPlacePlant(cand) then
          local d2 = minDistToList(cand.x, cand.y, placed_by_id.plant)
          if d2 >= min_d2 then
            local ent_bonus = (cand.min_entrance_dist <= 10) and (42 - cand.min_entrance_dist * 3) or 0
            local door_bonus = (cand.min_door_dist <= 8) and (20 - cand.min_door_dist * 2) or 0
            local corner_bonus = (#cand.walls >= 2) and 18 or 0
            local score = ent_bonus + door_bonus + corner_bonus + math.min(20, math.sqrt(d2))
            if score > best_score then
              best_score = score
              best_cand = cand
            end
          end
        end
      end
      if not best_cand then break end
      commitItem("plant", best_cand.x, best_cand.y, "north", true, nil)
    end
  end

  -- Reorder final item list strictly essential-first so partial budgets buy essentials first:
  -- 1. Radiators -> 2. Benches -> 3. Bins -> 4. Plants -> 5. Drinks Machines
  local PRIORITY = {
    radiator = 1,
    bench = 2,
    bin = 3,
    plant = 4,
    drinks_machine = 5,
  }
  for idx, it in ipairs(planned_items) do
    it._seq = idx
  end
  table.sort(planned_items, function(a, b)
    local pa = PRIORITY[a.id] or 9
    local pb = PRIORITY[b.id] or 9
    if pa ~= pb then return pa < pb end
    return a._seq < b._seq
  end)
  for _, it in ipairs(planned_items) do
    it._seq = nil
  end

  -- Tally total & affordable counts
  local total_cost = 0
  local affordable_count = 0
  local affordable_cost = 0
  local running_bal = world.free_build_mode and math.huge or (hospital.balance or 0)
  for _, item in ipairs(planned_items) do
    total_cost = total_cost + item.cost
    if running_bal >= item.cost then
      running_bal = running_bal - item.cost
      affordable_count = affordable_count + 1
      affordable_cost = affordable_cost + item.cost
    end
  end

  return {
    parcel_id = parcel_id,
    corridor_tiles = n_corr,
    items = planned_items,
    counts = counts,
    existing_counts = {
      radiator = #existing_by_id.radiator,
      bench = #existing_by_id.bench,
      drinks_machine = #existing_by_id.drinks_machine,
      bin = #existing_by_id.bin,
      plant = #existing_by_id.plant,
    },
    total_cost = total_cost,
    affordable_count = affordable_count,
    affordable_cost = affordable_cost,
  }, nil
end

-- Place all affordable items from a corridor furnishing plan cleanly into the world.
function M.applyPlan(world, hospital, plan)
  if not world or not hospital or not plan or not plan.items then
    return 0, 0, "Invalid furnishing plan"
  end

  local placed = 0
  local spent = 0
  local placed_counts = {}
  for _, id in ipairs(FURNISH_IDS) do placed_counts[id] = 0 end

  local map = world.map and world.map.th
  local player_id = hospital.getPlayerIndex and hospital:getPlayerIndex() or 1
  local live_flags = {}

  for _, item in ipairs(plan.items) do
    local obj_def = TheApp and TheApp.objects and TheApp.objects[item.id]
    local orient = obj_def and obj_def.orientations and obj_def.orientations[item.direction]
    if obj_def and orient then
      local cost = world.free_build_mode and 0 or (hospital:getObjectBuildCost(item.id) or 0)
      if world.free_build_mode or (hospital.balance or 0) >= cost then
        -- Live safety re-check before spawning (handles unpaused map changes since preview)
        local ok_spawn = true
        if map and map.getCellFlags then
          map:getCellFlags(item.x, item.y, live_flags)
          local thob = live_flags.thob or 0
          local free_thob = (thob == 0 or thob == 62 or thob == 64)
          if not live_flags.hospital or live_flags.owner ~= player_id
              or live_flags.roomId ~= 0 or not live_flags.passable or not free_thob then
            ok_spawn = false
          elseif obj_def.class ~= "SideObject" and not live_flags.buildable then
            ok_spawn = false
          end
        end
        if ok_spawn and obj_def.class ~= "SideObject" and world.wouldNonSideObjectBreakPathfindingIfSpawnedAt then
          local blocks = world:wouldNonSideObjectBreakPathfindingIfSpawnedAt(
              item.x, item.y, obj_def, item.direction, 0)
          if blocks then
            ok_spawn = false
          end
        end
        if ok_spawn then
          if world.prepareFootprintTilesForBuild and orient.footprint then
            world:prepareFootprintTilesForBuild(orient.footprint, item.x, item.y)
          end
          local obj = world:newObject(item.id, item.x, item.y, item.direction)
          if obj then
            if not world.free_build_mode and cost > 0 then
              local buy_prefix = (_S and _S.transactions and _S.transactions.buy_object)
                  and unwrapString(_S.transactions.buy_object, "Buy Object") or "Buy Object"
              local obj_name = unwrapString(obj_def.name, item.id)
              hospital:spendMoney(cost, buy_prefix .. ": " .. obj_name, cost)
            end
            placed = placed + 1
            spent = spent + cost
            placed_counts[item.id] = (placed_counts[item.id] or 0) + 1
          end
        end
      end
    end
  end

  if placed > 0 and world.clearCaches then
    world:clearCaches()
  end

  -- Optional Visual Juice synergy
  if placed > 0 and ModLoader and ModLoader.emit and plan.items[1] then
    ModLoader.emit("floating_text", {
      tile_x = plan.items[1].x,
      tile_y = plan.items[1].y,
      text = string.format("FURNISHED %d ITEMS!", placed),
      color = "green",
    })
  end

  return placed, spent, nil, placed_counts
end

--------------------------------------------------------------------------------
-- Auto-Thermostat: Smoothly keeps patient warmth inside 0.24..0.34 comfort band
--------------------------------------------------------------------------------

function M.resetThermostatThrottle()
  tick_counter = 0
  last_adjust_tick = -9999
end

function M.getWarmthSnapshot(hospital)
  if not hospital then
    return nil, 0, nil
  end
  local sum = 0
  local count = 0
  if hospital.patients then
    for _, p in ipairs(hospital.patients) do
      if p and not p.dead and not p.going_home and p.tile_x and p.attributes and p.attributes.warmth then
        sum = sum + p.attributes.warmth
        count = count + 1
      end
    end
  end
  local avg = (count > 0) and (sum / count) or nil
  local heat = hospital.heating and hospital.heating.radiator_heat or nil
  return avg, count, heat
end

-- Called from world_tick. Returns (adjusted_bool, new_heat, avg_warmth).
function M.tickThermostat(world, hospital, enabled, force_check)
  if not enabled or not world or not hospital or not hospital.heating then
    return false, nil, nil
  end
  if hospital.heating.heating_broke then
    return false, hospital.heating.radiator_heat, nil
  end

  tick_counter = tick_counter + 1
  if not force_check then
    if (tick_counter % THERMOSTAT_CHECK_TICKS) ~= 0 then
      return false, nil, nil
    end
    if (tick_counter - last_adjust_tick) < THERMOSTAT_ADJUST_COOLDOWN then
      return false, nil, nil
    end
  end

  local avg, count = M.getWarmthSnapshot(hospital)
  if not avg or count == 0 then
    return false, hospital.heating.radiator_heat, nil
  end

  local cur_heat = hospital.heating.radiator_heat or 0.5
  local cur_step = math.floor(cur_heat * 10 + 0.5)
  local new_step = cur_step

  if avg < WARMTH_LOW and cur_step < 10 then
    new_step = math.min(10, cur_step + 1)
  elseif avg > WARMTH_HIGH and cur_step > 1 then
    new_step = math.max(1, cur_step - 1)
  end

  if new_step ~= cur_step then
    hospital.heating.radiator_heat = new_step / 10
    last_adjust_tick = tick_counter
    return true, hospital.heating.radiator_heat, avg
  end

  return false, cur_heat, avg
end

return M
