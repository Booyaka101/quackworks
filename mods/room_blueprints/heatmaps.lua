-- Room Blueprints & Relocator: 4 Live In-World Floor Heatmaps
-- Registered via ModLoader.registerMapOverlay (zero layer-4 leaks, auto-paused
-- during Blueprint/Wing placement and vanilla room editing).

local M = {}

local FLAG_ALPHA50 = 256 * 4
local FLAG_ALPHA75 = 256 * 8

-- Vivid Theme Hospital VBlk-0 floor sprites + alpha flags:
-- 24 = bright blueprint blue, 2 = bright outdoor green, 67 = bright invalid red, 1 = deep green
local SPR_FREEZING = 24 + FLAG_ALPHA50
local SPR_COOL     = 24 + FLAG_ALPHA75
local SPR_IDEAL    = 2  + FLAG_ALPHA50
local SPR_WARM     = 67 + FLAG_ALPHA75
local SPR_HOT      = 67 + FLAG_ALPHA50

local SPR_GOOD     = 2  + FLAG_ALPHA75
local SPR_WARN     = 67 + FLAG_ALPHA75
local SPR_ALERT    = 67 + FLAG_ALPHA50
local SPR_HALO     = 67 + FLAG_ALPHA75
local SPR_DRY      = 24 + FLAG_ALPHA50

local ZONE_FILL = {
  24 + FLAG_ALPHA75,
  2  + FLAG_ALPHA75,
  67 + FLAG_ALPHA75,
  1  + FLAG_ALPHA75,
  24 + FLAG_ALPHA50,
}
local ZONE_EDGE = {
  24 + FLAG_ALPHA50,
  2  + FLAG_ALPHA50,
  67 + FLAG_ALPHA50,
  1  + FLAG_ALPHA50,
  67 + FLAG_ALPHA50,
}

--------------------------------------------------------------------------------
-- 1. Thermal Heatmap ("thermal")
-- Reads live map.th:getCellTemperature(x, y) across owned hospital tiles.
--------------------------------------------------------------------------------
function M.computeThermalTiles(world, hospital, map)
  local map_th = (map and map.th) or (world and world.map and world.map.th) or map
  if not world or not hospital or not map_th or not world.map then
    return nil
  end
  local tiles = {}
  local map_w, map_h = world.map.width, world.map.height
  local player_id = hospital:getPlayerIndex()
  local flags = {}
  local has_temp = (type(map_th.getCellTemperature) == "function")

  for y = 2, map_h - 1 do
    for x = 2, map_w - 1 do
      map_th:getCellFlags(x, y, flags)
      if flags.hospital and flags.owner == player_id
          and (flags.roomId > 0 or flags.passable or flags.buildable) then
        local temp = 0.29
        if has_temp then
          local ok, val = pcall(map_th.getCellTemperature, map_th, x, y)
          if ok and type(val) == "number" then
            temp = val
          end
        end
        local spr
        if temp < 0.22 then
          spr = SPR_FREEZING
        elseif temp < 0.25 then
          spr = SPR_COOL
        elseif temp <= 0.34 then
          spr = SPR_IDEAL
        elseif temp <= 0.42 then
          spr = SPR_WARM
        else
          spr = SPR_HOT
        end
        tiles[#tiles + 1] = { x = x, y = y, sprite = spr }
      end
    end
  end
  return tiles
end

--------------------------------------------------------------------------------
-- 2. Bottleneck & Queue Heatmap ("queues")
-- Green = smooth/idle, Amber = queue 2-3 or worn machine, Red = queue 4+,
-- unstaffed room with waiting patients, or smoking machine (< 4 uses).
--------------------------------------------------------------------------------
local function getRoomQueueSize(room)
  local q = room and room.door and room.door.queue
  if not q then return 0 end
  if q.reportedSize then return q:reportedSize() end
  if q.size then return q:size() end
  return 0
end

local function roomHasStaff(room)
  if room.staff_member then return true end
  if room.staff_member_set and next(room.staff_member_set) ~= nil then
    return true
  end
  return false
end

local function getRoomMinMachineUses(room)
  if not room or not room.objects then return 999 end
  local min_uses = 999
  for obj in pairs(room.objects) do
    if obj and obj.isMachine and obj:isMachine() then
      local rem
      if obj.getRemainingUses then
        rem = obj:getRemainingUses()
      elseif obj.strength and obj.times_used then
        rem = obj.strength - obj.times_used
      end
      if rem and rem < min_uses then
        min_uses = rem
      end
    end
  end
  return min_uses
end

function M.computeQueueTiles(world, hospital)
  if not world or not hospital or not world.rooms then
    return nil
  end
  local tiles = {}
  for _, room in pairs(world.rooms) do
    if room and room.hospital == hospital and room.built and not room.crashed then
      local qsize = getRoomQueueSize(room)
      local needs_staff = room.room_info and room.room_info.required_staff ~= nil
          and next(room.room_info.required_staff) ~= nil
      local unstaffed_waiting = needs_staff and room.is_active and (not roomHasStaff(room)) and qsize > 0
      local min_uses = getRoomMinMachineUses(room)

      local spr = SPR_GOOD
      if qsize >= 4 or unstaffed_waiting or min_uses < 4 then
        spr = SPR_ALERT
      elseif qsize >= 2 or min_uses < 6 then
        spr = SPR_WARN
      end

      for ry = room.y, room.y + room.height - 1 do
        for rx = room.x, room.x + room.width - 1 do
          tiles[#tiles + 1] = { x = rx, y = ry, sprite = spr }
        end
      end
    end
  end
  return tiles
end

--------------------------------------------------------------------------------
-- 3. Hygiene & Litter Heatmap ("hygiene")
-- Highlights litter, vomit, rat holes (red + halo), dry plants (amber),
-- and healthy plants (green).
--------------------------------------------------------------------------------
function M.computeHygieneTiles(world, hospital, map)
  local map_th = (map and map.th) or (world and world.map and world.map.th) or map
  if not world or not hospital or not map_th or not world.map then
    return nil
  end
  local tiles = {}
  local priority = {} -- key -> { x, y, prio, sprite }
  local map_w, map_h = world.map.width, world.map.height
  local player_id = hospital:getPlayerIndex()
  local flags = {}
  local PlantCls = rawget(_G, "Plant")

  local function mark(tx, ty, prio, spr)
    if tx < 2 or ty < 2 or tx > map_w - 1 or ty > map_h - 1 then return end
    local k = ty * 1024 + tx
    local cur = priority[k]
    if not cur or prio > cur.prio then
      priority[k] = { x = tx, y = ty, prio = prio, sprite = spr }
    end
  end

  for y = 2, map_h - 1 do
    for x = 2, map_w - 1 do
      map_th:getCellFlags(x, y, flags)
      if flags.hospital and flags.owner == player_id then
        local thob = flags.thob or 0
        if thob == 62 or thob == 64 then
          mark(x, y, 3, SPR_ALERT)
          mark(x - 1, y, 1, SPR_HALO)
          mark(x + 1, y, 1, SPR_HALO)
          mark(x, y - 1, 1, SPR_HALO)
          mark(x, y + 1, 1, SPR_HALO)
        end
        if world.getObjects then
          local objs = world:getObjects(x, y)
          if objs then
            for _, obj in ipairs(objs) do
              local oid = obj and obj.object_type and obj.object_type.id
              if oid == "litter" or oid == "vomit" or oid == "rathole" then
                mark(x, y, 3, SPR_ALERT)
                mark(x - 1, y, 1, SPR_HALO)
                mark(x + 1, y, 1, SPR_HALO)
                mark(x, y - 1, 1, SPR_HALO)
                mark(x, y + 1, 1, SPR_HALO)
              elseif oid == "plant" or (PlantCls and class.is(obj, PlantCls)) then
                local st = obj.current_state or 0
                if st >= 2 then
                  mark(x, y, 2, SPR_DRY)
                else
                  mark(x, y, 1, SPR_GOOD)
                end
              end
            end
          end
        end
      end
    end
  end

  for _, entry in pairs(priority) do
    tiles[#tiles + 1] = { x = entry.x, y = entry.y, sprite = entry.sprite }
  end
  return tiles
end

--------------------------------------------------------------------------------
-- 4. Plot & Zone Coverage ("zones")
-- Colors each owned parcel with a distinct tint + bold border outline.
--------------------------------------------------------------------------------
function M.computeZoneTiles(world, hospital, map)
  local map_th = (map and map.th) or (world and world.map and world.map.th) or map
  if not world or not hospital or not map_th or not world.map then
    return nil
  end
  local tiles = {}
  local map_w, map_h = world.map.width, world.map.height
  local player_id = hospital:getPlayerIndex()
  local flags = {}
  local nflags = {}

  for y = 2, map_h - 1 do
    for x = 2, map_w - 1 do
      map_th:getCellFlags(x, y, flags)
      if flags.hospital and flags.owner == player_id and flags.parcelId and flags.parcelId > 0 then
        local pid = flags.parcelId
        local idx = ((pid - 1) % #ZONE_FILL) + 1
        local is_edge = false
        local dirs = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
        for _, d in ipairs(dirs) do
          local nx, ny = x + d[1], y + d[2]
          if nx < 2 or ny < 2 or nx > map_w - 1 or ny > map_h - 1 then
            is_edge = true
            break
          end
          map_th:getCellFlags(nx, ny, nflags)
          if not nflags.hospital or nflags.owner ~= player_id or nflags.parcelId ~= pid then
            is_edge = true
            break
          end
        end
        tiles[#tiles + 1] = {
          x = x,
          y = y,
          sprite = is_edge and ZONE_EDGE[idx] or ZONE_FILL[idx],
        }
      end
    end
  end
  return tiles
end

function M.registerAll(mod_id)
  if not ModLoader or not ModLoader.registerMapOverlay then
    return
  end

  ModLoader.registerMapOverlay(mod_id, {
    id = "thermal",
    name = "Thermal Heatmap",
    short_label = "Thermal",
    order = 10,
    color_hint = "active",
    compute_tiles = M.computeThermalTiles,
  })

  ModLoader.registerMapOverlay(mod_id, {
    id = "queues",
    name = "Bottleneck & Queue Heatmap",
    short_label = "Queues",
    order = 20,
    color_hint = "warn",
    compute_tiles = M.computeQueueTiles,
  })

  ModLoader.registerMapOverlay(mod_id, {
    id = "hygiene",
    name = "Hygiene & Litter Heatmap",
    short_label = "Hygiene",
    order = 30,
    color_hint = "warn",
    compute_tiles = M.computeHygieneTiles,
  })

  ModLoader.registerMapOverlay(mod_id, {
    id = "zones",
    name = "Plot & Zone Coverage",
    short_label = "Zones",
    order = 40,
    color_hint = "active",
    compute_tiles = M.computeZoneTiles,
  })
end

return M
