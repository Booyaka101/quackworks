-- Room Blueprints & Relocator: Multi-Room Wing / Department Blueprints (Plot Architect)
-- Captures multiple rooms + connecting corridor furniture into reusable Wing Blueprints,
-- supports 90-deg CW rotation, multi-room live placement validation & 1-click stamping,
-- 2 built-in Pro Starter Wings, and deterministic checksummed CTHWP1 share codes.

local Core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")

local M = {}

local CORRIDOR_ALLOW = {
  radiator = true,
  bench = true,
  bin = true,
  plant = true,
  drinks_machine = true,
  extinguisher = true,
  reception_desk = true,
}

local DIR_CW = {
  north = "east",
  east  = "south",
  south = "west",
  west  = "north",
}

local DIR_OPP = {
  north = "south",
  east  = "west",
  south = "north",
  west  = "east",
}

local DIR_TO_SHORT = { north = "n", east = "e", south = "s", west = "w" }
local SHORT_TO_DIR = { n = "north", e = "east", s = "south", w = "west" }

-- Pure-Lua Base64url + IEEE CRC32 (matches CTHBP1, zero load() execution)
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
    if b2 then out[#out + 1] = B64_ENC[(n >> 6) & 63] end
    if b3 then out[#out + 1] = B64_ENC[n & 63] end
    i = i + 3
  end
  return table.concat(out)
end

local function base64UrlDecode(str)
  local len = #str
  if len == 0 or (len % 4) == 1 then
    return nil, "Invalid wing share code length"
  end
  local out = {}
  local i = 1
  while i <= len do
    local c1 = B64_DEC[string.byte(str, i)]
    local c2 = B64_DEC[string.byte(str, i + 1)]
    if not c1 or not c2 then return nil, "Invalid character in wing code" end
    local c3, c4
    if i + 2 <= len then
      c3 = B64_DEC[string.byte(str, i + 2)]
      if not c3 then return nil, "Invalid character in wing code" end
    end
    if i + 3 <= len then
      c4 = B64_DEC[string.byte(str, i + 3)]
      if not c4 then return nil, "Invalid character in wing code" end
    end
    local n = (c1 << 18) | (c2 << 12) | ((c3 or 0) << 6) | (c4 or 0)
    out[#out + 1] = string.char((n >> 16) & 0xFF)
    if c3 then out[#out + 1] = string.char((n >> 8) & 0xFF) end
    if c4 then out[#out + 1] = string.char(n & 0xFF) end
    i = i + 4
  end
  return table.concat(out), nil
end

local function hexEncode(s)
  return (s:gsub(".", function(c) return string.format("%02X", string.byte(c)) end))
end

local function hexDecode(h)
  if (#h % 2) ~= 0 or not h:match("^[0-9A-Fa-f]*$") then return nil end
  return (h:gsub("..", function(pair) return string.char(tonumber(pair, 16)) end))
end

local function sanitizeName(name)
  local raw = (ModLoader and ModLoader.sanitizeFont01V)
      and ModLoader.sanitizeFont01V(name)
      or tostring(name or ""):gsub("[%c|/\\[%]]", " ")
  local s = raw:gsub("%s+", " "):match("^%s*(.-)%s*$")
  if #s > 28 then s = s:sub(1, 28) end
  return s
end

local function parseStrictInt(s)
  if type(s) ~= "string" or not s:match("^%-?%d+$") then return nil end
  return tonumber(s)
end

local function getObjFootprintBounds(obj_def, dir)
  local orient = obj_def and obj_def.orientations and obj_def.orientations[dir]
  local fp = orient and orient.footprint
  if not fp or #fp == 0 then return 0, 0, 0, 0 end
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

function M.cloneWing(wing)
  if not wing then return nil end
  local rooms = {}
  for i, r in ipairs(wing.rooms or {}) do
    rooms[i] = {
      dx = r.dx,
      dy = r.dy,
      blueprint = Core.rotateBlueprint(r.blueprint, 0),
    }
  end
  local corr = {}
  for i, c in ipairs(wing.corridor_items or {}) do
    corr[i] = { id = c.id, dx = c.dx, dy = c.dy, direction = c.direction }
  end
  return {
    kind = "wing",
    name = sanitizeName(wing.name or "Hospital Wing"),
    width = wing.width,
    height = wing.height,
    rooms = rooms,
    corridor_items = corr,
    estimated_cost = wing.estimated_cost or 0,
    is_starter = wing.is_starter and true or nil,
  }
end

-- Rotate a Wing Blueprint 90 degrees CW once (immutable).
local function rotateWingOnce90CW(wing)
  local W, H = wing.width, wing.height
  local new_W, new_H = H, W

  local new_rooms = {}
  for i, r in ipairs(wing.rooms or {}) do
    local rbp = r.blueprint
    local rot_bp = Core.rotateBlueprint(rbp, 1)
    local new_rx = H - (r.dy + rbp.height)
    local new_ry = r.dx
    new_rooms[i] = {
      dx = new_rx,
      dy = new_ry,
      blueprint = rot_bp,
    }
  end

  local new_corr = {}
  for i, item in ipairs(wing.corridor_items or {}) do
    local obj_def = TheApp and TheApp.objects and TheApp.objects[item.id]
    local old_dir = item.direction
    local fp_min_x, fp_max_x, fp_min_y, fp_max_y = getObjFootprintBounds(obj_def, old_dir)
    local cur_min_x = item.dx + fp_min_x
    local cur_max_y = item.dy + fp_max_y
    local rot_min_x = H - 1 - cur_max_y
    local rot_min_y = cur_min_x

    local new_dir = old_dir
    if obj_def and obj_def.orientations then
      local wanted = DIR_CW[old_dir]
      if wanted and obj_def.orientations[wanted] then
        new_dir = wanted
      elseif wanted and obj_def.orientations[DIR_OPP[wanted]] then
        new_dir = DIR_OPP[wanted]
      end
    end
    local nfp_min_x, _, nfp_min_y, _ = getObjFootprintBounds(obj_def, new_dir)
    local new_dx = rot_min_x - nfp_min_x
    local new_dy = rot_min_y - nfp_min_y

    -- Keep corridor anchor cleanly inside wing bounds
    if new_dx < 0 then new_dx = 0 end
    if new_dy < 0 then new_dy = 0 end
    if new_dx >= new_W then new_dx = new_W - 1 end
    if new_dy >= new_H then new_dy = new_H - 1 end

    new_corr[i] = {
      id = item.id,
      dx = new_dx,
      dy = new_dy,
      direction = new_dir,
    }
    local _ = fp_max_x
    local _2 = fp_min_y
  end

  return {
    kind = "wing",
    name = wing.name,
    width = new_W,
    height = new_H,
    rooms = new_rooms,
    corridor_items = new_corr,
    estimated_cost = wing.estimated_cost or 0,
    is_starter = wing.is_starter and true or nil,
  }
end

function M.rotateWing(wing, steps)
  if not wing then return nil end
  local n = ((steps or 0) % 4 + 4) % 4
  if n == 0 then
    return M.cloneWing(wing)
  end
  local cur = wing
  for _ = 1, n do
    cur = rotateWingOnce90CW(cur)
  end
  return cur
end

-- Compute total build cost of all rooms + corridor items in a wing.
function M.computeCost(wing, hospital, world)
  if not wing then return 0 end
  if world and world.free_build_mode then return 0 end
  local total = 0
  for _, r in ipairs(wing.rooms or {}) do
    total = total + Core.computeCost(r.blueprint, hospital, world)
  end
  for _, c in ipairs(wing.corridor_items or {}) do
    local cost = (hospital and hospital.getObjectBuildCost) and (hospital:getObjectBuildCost(c.id) or 0) or 0
    total = total + cost
  end
  return total
end

-- Check availability/research across ALL rooms & corridor items in a wing.
function M.checkAvailability(wing, hospital, world)
  if not wing or not wing.rooms or #wing.rooms == 0 then
    return false, "Wing contains no rooms"
  end
  for _, r in ipairs(wing.rooms) do
    local ok, err = Core.checkAvailability(r.blueprint, hospital, world, false)
    if not ok then
      return false, err
    end
  end
  return true, nil
end

-- Summarize a wing for UI display.
function M.summarizeWing(wing)
  local parts = {}
  local room_counts = {}
  local order = {}
  for _, r in ipairs(wing.rooms or {}) do
    local rbp = r.blueprint
    local id = rbp and rbp.room_id or "?"
    if not room_counts[id] then
      room_counts[id] = 0
      order[#order + 1] = id
    end
    room_counts[id] = room_counts[id] + 1
  end
  for _, id in ipairs(order) do
    local rinfo = TheApp and TheApp.rooms and TheApp.rooms[id]
    local label = rinfo and Core.unwrapString(rinfo.name, id) or id
    parts[#parts + 1] = string.format("%dx %s", room_counts[id], label)
  end
  local nc = #(wing.corridor_items or {})
  if nc > 0 then
    parts[#parts + 1] = string.format("+%d corridor items", nc)
  end
  return table.concat(parts, ", ")
end

-- Capture all built rooms whose centers fall inside [x1..x2, y1..y2] + connecting corridor items.
function M.captureBox(x1, y1, x2, y2, world, hospital)
  if not world or not hospital or not world.rooms then
    return nil, "No active hospital world."
  end
  local min_x = math.min(x1, x2)
  local max_x = math.max(x1, x2)
  local min_y = math.min(y1, y2)
  local max_y = math.max(y1, y2)

  local picked_rooms = {}
  for _, room in pairs(world.rooms) do
    if room and room.hospital == hospital and Core.isRoomValidForBlueprint(room) then
      local cx = room.x + (room.width - 1) / 2
      local cy = room.y + (room.height - 1) / 2
      if cx >= min_x and cx <= max_x and cy >= min_y and cy <= max_y then
        picked_rooms[#picked_rooms + 1] = room
      end
    end
  end

  if #picked_rooms == 0 then
    return nil, "No built rooms found inside selection box."
  end

  -- Expand bounding box to cover all captured rooms + any corridor items inside user's box
  local bx1, by1 = min_x, min_y
  local bx2, by2 = max_x, max_y
  for _, r in ipairs(picked_rooms) do
    if r.x < bx1 then bx1 = r.x end
    if r.y < by1 then by1 = r.y end
    if r.x + r.width - 1 > bx2 then bx2 = r.x + r.width - 1 end
    if r.y + r.height - 1 > by2 then by2 = r.y + r.height - 1 end
  end

  -- Trim outer empty margin while preserving all rooms + corridor items inside box
  local t_min_x, t_min_y = bx2, by2
  local t_max_x, t_max_y = bx1, by1
  for _, r in ipairs(picked_rooms) do
    if r.x < t_min_x then t_min_x = r.x end
    if r.y < t_min_y then t_min_y = r.y end
    if r.x + r.width - 1 > t_max_x then t_max_x = r.x + r.width - 1 end
    if r.y + r.height - 1 > t_max_y then t_max_y = r.y + r.height - 1 end
  end

  local map = world.map.th
  local flags = {}
  local seen_corr = {}
  local raw_corr = {}
  for y = by1, by2 do
    for x = bx1, bx2 do
      if world:isOnMap(x, y) then
        map:getCellFlags(x, y, flags)
        if flags.hospital and flags.roomId == 0 and world.getObjects then
          local objs = world:getObjects(x, y)
          if objs then
            for _, obj in ipairs(objs) do
              if obj and not seen_corr[obj] and obj.master == nil then
                local oid = obj.object_type and obj.object_type.id
                if oid and CORRIDOR_ALLOW[oid] and obj.direction then
                  seen_corr[obj] = true
                  raw_corr[#raw_corr + 1] = {
                    id = oid,
                    x = obj.tile_x or x,
                    y = obj.tile_y or y,
                    direction = obj.direction,
                  }
                  local ox, oy = obj.tile_x or x, obj.tile_y or y
                  if ox < t_min_x then t_min_x = ox end
                  if oy < t_min_y then t_min_y = oy end
                  if ox > t_max_x then t_max_x = ox end
                  if oy > t_max_y then t_max_y = oy end
                end
              end
            end
          end
        end
      end
    end
  end

  local w = t_max_x - t_min_x + 1
  local h = t_max_y - t_min_y + 1
  if w > 48 or h > 48 then
    return nil, "Wing selection too large (max 48x48)."
  end

  table.sort(picked_rooms, function(a, b)
    if a.y ~= b.y then return a.y < b.y end
    if a.x ~= b.x then return a.x < b.x end
    return (a.id or 0) < (b.id or 0)
  end)

  local room_entries = {}
  for _, room in ipairs(picked_rooms) do
    local rbp, err = Core.captureRoom(room, world, false)
    if not rbp then
      return nil, "Failed to capture room in wing: " .. tostring(err)
    end
    room_entries[#room_entries + 1] = {
      dx = room.x - t_min_x,
      dy = room.y - t_min_y,
      blueprint = rbp,
    }
  end

  table.sort(raw_corr, function(a, b)
    if a.y ~= b.y then return a.y < b.y end
    if a.x ~= b.x then return a.x < b.x end
    return a.id < b.id
  end)
  local corr_items = {}
  for _, c in ipairs(raw_corr) do
    corr_items[#corr_items + 1] = {
      id = c.id,
      dx = c.x - t_min_x,
      dy = c.y - t_min_y,
      direction = c.direction,
    }
  end

  local wing = {
    kind = "wing",
    name = string.format("Wing %d Rooms (%dx%d)", #room_entries, w, h),
    width = w,
    height = h,
    rooms = room_entries,
    corridor_items = corr_items,
    estimated_cost = 0,
  }
  wing.estimated_cost = M.computeCost(wing, hospital, world)
  return wing, nil
end

-- Capture an entire owned plot's rooms + corridor furniture as a Wing Blueprint.
function M.capturePlot(parcel_id, world, hospital)
  if not world or not hospital or not world.map or not world.map.th then
    return nil, "No active hospital world."
  end
  local map = world.map.th
  local map_w, map_h = world.map.width, world.map.height
  local player_id = hospital:getPlayerIndex()
  local min_x, min_y = map_w, map_h
  local max_x, max_y = 1, 1
  local found = false
  local flags = {}
  for y = 2, map_h - 1 do
    for x = 2, map_w - 1 do
      map:getCellFlags(x, y, flags)
      if flags.hospital and flags.owner == player_id and flags.parcelId == parcel_id then
        found = true
        if x < min_x then min_x = x end
        if y < min_y then min_y = y end
        if x > max_x then max_x = x end
        if y > max_y then max_y = y end
      end
    end
  end
  if not found then
    return nil, "Plot " .. tostring(parcel_id) .. " is not owned."
  end
  local wing, err = M.captureBox(min_x, min_y, max_x, max_y, world, hospital)
  if wing then
    wing.name = string.format("Plot %d Wing (%dx%d)", parcel_id, wing.width, wing.height)
  end
  return wing, err
end

-- Validate internal geometry of a Wing (no room-room overlaps, doors don't open into another wing room).
function M.validateWingLayout(wing)
  if not wing or not wing.rooms or #wing.rooms == 0 or not wing.width or not wing.height then
    return false, "Invalid wing blueprint data"
  end
  local W, H = wing.width, wing.height
  local occupied_room = {}
  local function tk(x, y) return y * 256 + x end

  for i, entry in ipairs(wing.rooms) do
    local rbp = entry.blueprint
    local ok, err = Core.validateBlueprintLayout(rbp)
    if not ok then
      return false, err
    end
    if entry.dx < 0 or entry.dy < 0 or entry.dx + rbp.width > W or entry.dy + rbp.height > H then
      return false, "Wing room out of bounds"
    end
    for dy = 0, rbp.height - 1 do
      for dx = 0, rbp.width - 1 do
        local k = tk(entry.dx + dx, entry.dy + dy)
        if occupied_room[k] then
          return false, "Wing rooms overlap each other"
        end
        occupied_room[k] = i
      end
    end
  end

  -- Check every room's exterior door tile(s) do not collide with another room in the wing
  local door_outside = {}
  for _, entry in ipairs(wing.rooms) do
    local rbp = entry.blueprint
    local dg = Core.getDoorGeometry(rbp, entry.dx, entry.dy)
    local offs = rbp.swing_doors and { -1, 0, 1 } or { 0 }
    for _, off in ipairs(offs) do
      local ox = dg.out_x + dg.step_x * off
      local oy = dg.out_y + dg.step_y * off
      local ok_key = tk(ox, oy)
      if occupied_room[ok_key] then
        return false, "Room door blocked by another room in wing"
      end
      door_outside[ok_key] = true
    end
  end

  -- Check corridor items are valid, outside wing room rectangles, and clear of room door entrances
  for _, item in ipairs(wing.corridor_items or {}) do
    local obj_def = TheApp and TheApp.objects and TheApp.objects[item.id]
    if not obj_def or not obj_def.orientations or not obj_def.orientations[item.direction] then
      return false, "Invalid corridor item: " .. tostring(item.id)
    end
    if item.dx < 0 or item.dy < 0 or item.dx >= W or item.dy >= H then
      return false, "Corridor item out of wing bounds"
    end
    local ik = tk(item.dx, item.dy)
    if occupied_room[ik] then
      return false, "Corridor item overlaps room inside wing"
    end
    if door_outside[ik] then
      return false, "Corridor item blocks room door in wing"
    end
  end

  return true, nil
end

-- Validate placing an entire Wing at map top-left (tx, ty).
function M.validateWingPlacement(wing, tx, ty, world, hospital)
  local cost = M.computeCost(wing, hospital, world)
  local affordable = (world and world.free_build_mode) or ((hospital and hospital.balance or 0) >= cost)
  local result = {
    valid = false,
    reason = nil,
    cost = cost,
    affordable = affordable,
    tile_ok = {},
    room_results = {},
  }

  local avail_ok, avail_err = M.checkAvailability(wing, hospital, world)
  if not avail_ok then
    result.reason = avail_err
    return result
  end

  local layout_ok, layout_err = M.validateWingLayout(wing)
  if not layout_ok then
    result.reason = layout_err
    return result
  end

  local W, H = wing.width, wing.height
  local all_ok = true
  local first_reason = nil

  -- Mark all wing tiles default true first
  for i = 1, W * H do result.tile_ok[i] = true end

  -- Validate every room individually on the real map
  for idx, entry in ipairs(wing.rooms) do
    local rbp = entry.blueprint
    local rx, ry = tx + entry.dx, ty + entry.dy
    local rval = Core.validatePlacement(rbp, rx, ry, world, hospital, nil, 0)
    result.room_results[idx] = rval
    for dy = 0, rbp.height - 1 do
      for dx = 0, rbp.width - 1 do
        local rkey = dy * rbp.width + dx + 1
        local wkey = (entry.dy + dy) * W + (entry.dx + dx) + 1
        if rval.tile_ok[rkey] == false then
          result.tile_ok[wkey] = false
        end
      end
    end
    if not rval.valid then
      -- Ignore individual room affordability-only rejection since we check combined wing affordability
      local is_cash_only = (not rval.affordable) and type(rval.reason) == "string"
          and rval.reason:sub(1, 6) == "Need $"
      if not is_cash_only then
        all_ok = false
        if not first_reason then first_reason = rval.reason end
      end
    end
  end

  -- Validate every corridor item tile
  local map = world.map.th
  local map_w, map_h = world.map.width, world.map.height
  local player_id = hospital:getPlayerIndex()
  local flags = {}
  for _, item in ipairs(wing.corridor_items or {}) do
    local cx, cy = tx + item.dx, ty + item.dy
    local wkey = item.dy * W + item.dx + 1
    local ok = true
    local trea = nil
    if cx < 2 or cy < 2 or cx > map_w - 1 or cy > map_h - 1 then
      ok = false; trea = "Out of map bounds"
    else
      map:getCellFlags(cx, cy, flags)
      if not flags.hospital or flags.owner ~= player_id then
        ok = false; trea = "Outside owned hospital plot"
      elseif flags.roomId ~= 0 then
        ok = false; trea = "Overlaps existing room"
      elseif not flags.passable then
        ok = false; trea = "Corridor tile blocked"
      elseif (flags.thob or 0) ~= 0 and flags.thob ~= 62 and flags.thob ~= 64 then
        ok = false; trea = "Blocked by corridor object"
      end
    end
    if not ok then
      result.tile_ok[wkey] = false
      all_ok = false
      if not first_reason then first_reason = trea end
    end
  end

  if not affordable then
    result.valid = false
    result.reason = string.format("Need $%d (have $%d)", cost, hospital.balance or 0)
    return result
  end

  result.valid = all_ok
  result.reason = first_reason
  return result
end

-- Build all rooms + corridor items of a Wing in one atomic flow.
function M.buildWing(wing, tx, ty, world, hospital, ui)
  local val = M.validateWingPlacement(wing, tx, ty, world, hospital)
  if not val.valid then
    return nil, 0, 0, val.reason or "Invalid wing location"
  end

  local built_rooms = {}
  local total_spent = 0

  for _, entry in ipairs(wing.rooms) do
    local rbp = entry.blueprint
    local rx, ry = tx + entry.dx, ty + entry.dy
    local rcost = Core.computeCost(rbp, hospital, world)
    local room, err = Core.buildRoomFromBlueprint(rbp, rx, ry, world, hospital, ui, {
      is_move = false,
      cost = rcost,
    })
    if not room then
      -- Atomic rollback: remove any previously built rooms and refund spent cash cleanly
      for j = #built_rooms, 1, -1 do
        Core.removeRoomClean(built_rooms[j], world, ui)
      end
      if total_spent > 0 and not world.free_build_mode and hospital and hospital.receiveMoney then
        hospital:receiveMoney(total_spent, "Wing Build Refund", total_spent)
      end
      return nil, 0, 0, "Wing room build failed: " .. tostring(err)
    end
    built_rooms[#built_rooms + 1] = room
    total_spent = total_spent + rcost
  end

  local placed_corr = 0
  for _, item in ipairs(wing.corridor_items or {}) do
    local obj_def = TheApp and TheApp.objects and TheApp.objects[item.id]
    local orient = obj_def and obj_def.orientations and obj_def.orientations[item.direction]
    if obj_def and orient then
      local cx, cy = tx + item.dx, ty + item.dy
      local ccost = (world.free_build_mode) and 0 or (hospital:getObjectBuildCost(item.id) or 0)
      if world.free_build_mode or (hospital.balance or 0) >= ccost then
        if world.prepareFootprintTilesForBuild and orient.footprint then
          world:prepareFootprintTilesForBuild(orient.footprint, cx, cy)
        end
        local obj = world:newObject(item.id, cx, cy, item.direction)
        if obj then
          if not world.free_build_mode and ccost > 0 then
            local buy_prefix = (_S and _S.transactions and _S.transactions.buy_object)
                and Core.unwrapString(_S.transactions.buy_object, "Buy Object") or "Buy Object"
            hospital:spendMoney(ccost, buy_prefix .. ": " .. Core.unwrapString(obj_def.name, item.id), ccost)
          end
          placed_corr = placed_corr + 1
          total_spent = total_spent + ccost
        end
      end
    end
  end

  if world.clearCaches then
    world:clearCaches()
  end

  -- Cross-mod synergy: Visual Juice + The Daily Quack Gazette!
  if ModLoader and ModLoader.emit then
    ModLoader.emit("floating_text", {
      tile_x = tx + math.floor(wing.width / 2),
      tile_y = ty + math.floor(wing.height / 2),
      text = string.format("WING BUILT! (%d ROOMS)", #built_rooms),
      color = "green",
    })
    ModLoader.emit("gazette_news", {
      category = "expansion",
      headline = "NEW HOSPITAL WING OPENS!",
      body = string.format("Hospital opened %s (%d rooms, %d corridor items) for $%d.",
          Core.unwrapString(wing.name, "New Wing"), #built_rooms, placed_corr, total_spent),
    })
  end

  return built_rooms, placed_corr, total_spent, nil
end

--------------------------------------------------------------------------------
-- Wing Share Codes (CTHWP1:<base64url>.<CRC32>) — zero load(), strict parsing!
--------------------------------------------------------------------------------

function M.exportShareCode(wing)
  if type(wing) ~= "table" or not wing.rooms or #wing.rooms == 0 or not wing.width or not wing.height then
    return nil, "Invalid wing blueprint"
  end

  local rooms_sorted = {}
  for _, r in ipairs(wing.rooms) do
    local rcode, rerr = Core.exportShareCode(r.blueprint)
    if not rcode then
      return nil, "Failed to encode room in wing: " .. tostring(rerr)
    end
    rooms_sorted[#rooms_sorted + 1] = {
      dx = math.floor(r.dx),
      dy = math.floor(r.dy),
      body = rcode:sub(8), -- strip "CTHBP1:"
    }
  end
  table.sort(rooms_sorted, function(a, b)
    if a.dy ~= b.dy then return a.dy < b.dy end
    if a.dx ~= b.dx then return a.dx < b.dx end
    return a.body < b.body
  end)
  local room_parts = {}
  for _, r in ipairs(rooms_sorted) do
    room_parts[#room_parts + 1] = string.format("%d,%d,%s", r.dx, r.dy, r.body)
  end

  local corr_sorted = {}
  for _, c in ipairs(wing.corridor_items or {}) do
    local ds = DIR_TO_SHORT[c.direction]
    if c.id and ds then
      corr_sorted[#corr_sorted + 1] = {
        id = tostring(c.id),
        dx = math.floor(c.dx),
        dy = math.floor(c.dy),
        ds = ds,
      }
    end
  end
  table.sort(corr_sorted, function(a, b)
    if a.dy ~= b.dy then return a.dy < b.dy end
    if a.dx ~= b.dx then return a.dx < b.dx end
    return a.id < b.id
  end)
  local corr_parts = {}
  for _, c in ipairs(corr_sorted) do
    corr_parts[#corr_parts + 1] = string.format("%s,%d,%d,%s", c.id, c.dx, c.dy, c.ds)
  end

  local clean_name = sanitizeName(wing.name or "Hospital Wing")
  local fields = {
    "v=1",
    "w=" .. tostring(math.floor(wing.width)),
    "h=" .. tostring(math.floor(wing.height)),
    "R=" .. table.concat(room_parts, ":"),
  }
  if #corr_parts > 0 then
    fields[#fields + 1] = "C=" .. table.concat(corr_parts, ":")
  end
  if #clean_name > 0 then
    fields[#fields + 1] = "N=" .. hexEncode(clean_name)
  end

  local payload = table.concat(fields, ";")
  local crc_hex = computeCrc32Hex(payload)
  return "CTHWP1:" .. base64UrlEncode(payload) .. "." .. crc_hex, nil
end

function M.importShareCode(raw_str, hospital, world)
  if type(raw_str) ~= "string" then
    return nil, "Wing share code must be text"
  end
  local cleaned = raw_str:gsub("%s+", "")
  if #cleaned == 0 then
    return nil, "Paste a CTHWP1 wing share code first"
  end
  if #cleaned > 32768 then
    return nil, "Wing share code is too long"
  end

  local prefix, body, crc_given = cleaned:match("^(CTHWP1):([A-Za-z0-9%-_]+)%.([0-9A-Fa-f]+)$")
  if not prefix or not body or not crc_given or #crc_given ~= 8 then
    return nil, "Invalid wing share code format (expected CTHWP1:...)"
  end

  local payload, dec_err = base64UrlDecode(body)
  if not payload then
    return nil, dec_err or "Failed to decode wing share code"
  end

  if computeCrc32Hex(payload) ~= crc_given:upper() then
    return nil, "Corrupted wing code (checksum mismatch)"
  end

  local kv = {}
  for token in payload:gmatch("[^;]+") do
    local k, v = token:match("^([A-Za-z])=(.*)$")
    if not k then return nil, "Malformed field in wing code" end
    kv[k] = v
  end

  if kv.v ~= "1" then
    return nil, "Unsupported wing code version"
  end

  local w = parseStrictInt(kv.w)
  local h = parseStrictInt(kv.h)
  if not w or not h or w < 4 or h < 4 or w > 48 or h > 48 then
    return nil, "Invalid wing dimensions"
  end

  local rooms = {}
  if not kv.R or #kv.R == 0 then
    return nil, "Wing code contains no rooms"
  end
  for rtok in kv.R:gmatch("[^:]+") do
    local rdx_s, rdy_s, rbody = rtok:match("^(%-?%d+),(%-?%d+),(.+)$")
    local rdx = parseStrictInt(rdx_s)
    local rdy = parseStrictInt(rdy_s)
    if not rdx or not rdy or not rbody then
      return nil, "Invalid room entry in wing code"
    end
    local rbp, rerr = Core.importShareCode("CTHBP1:" .. rbody, hospital, world)
    if not rbp then
      return nil, "Invalid room in wing: " .. tostring(rerr)
    end
    rooms[#rooms + 1] = { dx = rdx, dy = rdy, blueprint = rbp }
  end

  local corr = {}
  if kv.C and #kv.C > 0 then
    for ctok in kv.C:gmatch("[^:]+") do
      local cid, cx_s, cy_s, cd_s = ctok:match("^([a-z0-9_]+),(%-?%d+),(%-?%d+),([nesw])$")
      local cx = parseStrictInt(cx_s)
      local cy = parseStrictInt(cy_s)
      local cdir = SHORT_TO_DIR[cd_s]
      if not cid or not cx or not cy or not cdir or not CORRIDOR_ALLOW[cid] then
        return nil, "Invalid corridor item in wing code"
      end
      local obj_def = TheApp and TheApp.objects and TheApp.objects[cid]
      if not obj_def or not obj_def.orientations or not obj_def.orientations[cdir] then
        return nil, "Unknown corridor item: " .. tostring(cid)
      end
      corr[#corr + 1] = { id = cid, dx = cx, dy = cy, direction = cdir }
    end
  end

  local name = string.format("Imported Wing (%dx%d)", w, h)
  if kv.N and #kv.N > 0 then
    local dec_name = hexDecode(kv.N)
    if not dec_name then return nil, "Invalid name encoding in wing code" end
    local clean = sanitizeName(dec_name)
    if #clean > 0 then name = clean end
  end

  local wing = {
    kind = "wing",
    name = name,
    width = w,
    height = h,
    rooms = rooms,
    corridor_items = corr,
    estimated_cost = 0,
  }

  local ok_layout, layout_err = M.validateWingLayout(wing)
  if not ok_layout then
    return nil, layout_err or "Wing layout failed validation"
  end

  local wld = world or (TheApp and TheApp.world)
  local hosp = hospital or (wld and wld.getLocalPlayerHospital and wld:getLocalPlayerHospital())
  if hosp and wld then
    wing.estimated_cost = M.computeCost(wing, hosp, wld)
  end

  return wing, nil
end

--------------------------------------------------------------------------------
-- 2 Built-In Pro Wing Starter Templates
--------------------------------------------------------------------------------

local STARTER_WINGS = {
  {
    kind = "wing",
    name = "Starter Clinic Wing (8x10)",
    width = 8,
    height = 10,
    is_starter = true,
    rooms = {
      {
        dx = 0, dy = 0,
        blueprint = {
          name = "Pro GP Office (4x4)",
          room_id = "gp",
          room_name = "GP's Office",
          width = 4, height = 4,
          swing_doors = false,
          door = { dx = 1, dy = 3, wall = "south" },
          windows = { { dx = 1, dy = 0, wall = "north" }, { dx = 0, dy = 1, wall = "west" } },
          objects = {
            { id = "desk", dx = 1, dy = 1, direction = "north" },
            { id = "cabinet", dx = 3, dy = 0, direction = "north" },
            { id = "chair", dx = 0, dy = 3, direction = "north" },
            { id = "plant", dx = 3, dy = 3, direction = "north" },
            { id = "radiator", dx = 0, dy = 1, direction = "west" },
            { id = "bin", dx = 0, dy = 2, direction = "east" },
          },
        },
      },
      {
        dx = 4, dy = 0,
        blueprint = {
          name = "Compact Pharmacy (4x4)",
          room_id = "pharmacy",
          room_name = "Pharmacy",
          width = 4, height = 4,
          swing_doors = false,
          door = { dx = 2, dy = 3, wall = "south" },
          windows = { { dx = 2, dy = 0, wall = "north" } },
          objects = {
            { id = "pharmacy_cabinet", dx = 1, dy = 0, direction = "north" },
            { id = "plant", dx = 3, dy = 3, direction = "north" },
            { id = "radiator", dx = 3, dy = 0, direction = "north" },
            { id = "bin", dx = 0, dy = 3, direction = "north" },
          },
        },
      },
      {
        dx = 0, dy = 6,
        blueprint = {
          name = "Compact Toilets (4x4)",
          room_id = "toilets",
          room_name = "Toilets",
          width = 4, height = 4,
          swing_doors = false,
          door = { dx = 1, dy = 0, wall = "north" },
          windows = { { dx = 0, dy = 2, wall = "west" } },
          objects = {
            { id = "loo", dx = 0, dy = 1, direction = "north" },
            { id = "loo", dx = 2, dy = 1, direction = "north" },
            { id = "sink", dx = 3, dy = 1, direction = "north" },
            { id = "radiator", dx = 2, dy = 0, direction = "north" },
            { id = "bin", dx = 0, dy = 3, direction = "north" },
            { id = "plant", dx = 3, dy = 3, direction = "north" },
          },
        },
      },
    },
    corridor_items = {
      { id = "radiator", dx = 3, dy = 4, direction = "north" },
      { id = "bench", dx = 4, dy = 4, direction = "south" },
      { id = "bench", dx = 5, dy = 4, direction = "south" },
      { id = "bin", dx = 7, dy = 4, direction = "north" },
      { id = "plant", dx = 7, dy = 5, direction = "north" },
    },
  },
  {
    kind = "wing",
    name = "Diagnostic Wing (9x12)",
    width = 9,
    height = 12,
    is_starter = true,
    rooms = {
      {
        dx = 0, dy = 0,
        blueprint = {
          name = "General Diagnosis (5x5)",
          room_id = "general_diag",
          room_name = "General Diagnosis",
          width = 5, height = 5,
          swing_doors = false,
          door = { dx = 2, dy = 4, wall = "south" },
          windows = { { dx = 2, dy = 0, wall = "north" }, { dx = 0, dy = 2, wall = "west" } },
          objects = {
            { id = "crash_trolley", dx = 0, dy = 0, direction = "north" },
            { id = "screen", dx = 2, dy = 2, direction = "north" },
            { id = "radiator", dx = 1, dy = 0, direction = "north" },
            { id = "plant", dx = 0, dy = 4, direction = "north" },
            { id = "bin", dx = 4, dy = 4, direction = "north" },
          },
        },
      },
      {
        dx = 5, dy = 0,
        blueprint = {
          name = "Cardiogram (4x5)",
          room_id = "cardiogram",
          room_name = "Cardiogram",
          width = 4, height = 5,
          swing_doors = false,
          door = { dx = 1, dy = 4, wall = "south" },
          windows = { { dx = 2, dy = 0, wall = "north" } },
          objects = {
            { id = "cardio", dx = 1, dy = 0, direction = "north" },
            { id = "screen", dx = 1, dy = 3, direction = "north" },
            { id = "radiator", dx = 2, dy = 0, direction = "north" },
            { id = "extinguisher", dx = 0, dy = 3, direction = "west" },
            { id = "bin", dx = 0, dy = 4, direction = "north" },
          },
        },
      },
      {
        dx = 0, dy = 7,
        blueprint = {
          name = "Psychiatric (5x5)",
          room_id = "psych",
          room_name = "Psychiatric",
          width = 5, height = 5,
          swing_doors = false,
          door = { dx = 2, dy = 0, wall = "north" },
          windows = { { dx = 0, dy = 2, wall = "west" } },
          objects = {
            { id = "couch", dx = 1, dy = 2, direction = "north" },
            { id = "comfortable_chair", dx = 0, dy = 0, direction = "north" },
            { id = "screen", dx = 3, dy = 3, direction = "north" },
            { id = "bookcase", dx = 0, dy = 4, direction = "north" },
            { id = "radiator", dx = 3, dy = 0, direction = "north" },
            { id = "plant", dx = 4, dy = 0, direction = "north" },
            { id = "bin", dx = 0, dy = 0, direction = "north" },
          },
        },
      },
    },
    corridor_items = {
      { id = "radiator", dx = 4, dy = 5, direction = "north" },
      { id = "bench", dx = 7, dy = 5, direction = "south" },
      { id = "bench", dx = 8, dy = 5, direction = "south" },
      { id = "bin", dx = 5, dy = 5, direction = "north" },
      { id = "plant", dx = 8, dy = 6, direction = "north" },
    },
  },
}

function M.getStarterWings(hospital, world)
  local list = {}
  for i, w in ipairs(STARTER_WINGS) do
    local copy = M.cloneWing(w)
    if hospital and world then
      copy.estimated_cost = M.computeCost(copy, hospital, world)
    end
    list[i] = copy
  end
  return list
end

return M
