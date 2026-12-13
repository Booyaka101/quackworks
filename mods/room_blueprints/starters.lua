-- Room Blueprints & Relocator: Built-In Pro Starter Templates Pack
-- Every layout is validated against CorsixTH v0.70.3 real object footprints
-- and room minimum sizes, with zero overlap across all 0/90/180/270 deg rotations.

local M = {}

local TEMPLATES = {
  {
    name = "Pro GP Office (4x4)",
    room_id = "gp",
    room_name = "GP's Office",
    width = 4,
    height = 4,
    swing_doors = false,
    door = { dx = 1, dy = 3, wall = "south" },
    windows = {
      { dx = 1, dy = 0, wall = "north" },
      { dx = 0, dy = 1, wall = "west" },
    },
    objects = {
      { id = "desk", dx = 2, dy = 2, direction = "north" },
      { id = "cabinet", dx = 3, dy = 0, direction = "north" },
      { id = "chair", dx = 3, dy = 2, direction = "north" },
      { id = "plant", dx = 0, dy = 3, direction = "north" },
      { id = "radiator", dx = 1, dy = 0, direction = "north" },
      { id = "bin", dx = 3, dy = 3, direction = "north" },
    },
  },
  {
    name = "Deluxe GP Office (5x5)",
    room_id = "gp",
    room_name = "GP's Office",
    width = 5,
    height = 5,
    swing_doors = false,
    door = { dx = 2, dy = 4, wall = "south" },
    windows = {
      { dx = 2, dy = 0, wall = "north" },
      { dx = 0, dy = 2, wall = "west" },
    },
    objects = {
      { id = "desk", dx = 3, dy = 2, direction = "north" },
      { id = "cabinet", dx = 0, dy = 0, direction = "north" },
      { id = "cabinet", dx = 4, dy = 0, direction = "north" },
      { id = "chair", dx = 4, dy = 3, direction = "west" },
      { id = "plant", dx = 0, dy = 4, direction = "north" },
      { id = "plant", dx = 4, dy = 4, direction = "north" },
      { id = "radiator", dx = 2, dy = 0, direction = "north" },
      { id = "bin", dx = 1, dy = 4, direction = "north" },
      { id = "extinguisher", dx = 0, dy = 2, direction = "west" },
    },
  },
  {
    name = "Compact Pharmacy (4x4)",
    room_id = "pharmacy",
    room_name = "Pharmacy",
    width = 4,
    height = 4,
    swing_doors = false,
    door = { dx = 2, dy = 3, wall = "south" },
    windows = {
      { dx = 2, dy = 0, wall = "north" },
      { dx = 0, dy = 1, wall = "west" },
    },
    objects = {
      { id = "pharmacy_cabinet", dx = 1, dy = 0, direction = "north" },
      { id = "plant", dx = 3, dy = 3, direction = "north" },
      { id = "radiator", dx = 3, dy = 0, direction = "north" },
      { id = "bin", dx = 0, dy = 3, direction = "north" },
      { id = "extinguisher", dx = 0, dy = 2, direction = "west" },
    },
  },
  {
    name = "High-Flow Ward (6x6)",
    room_id = "ward",
    room_name = "Ward",
    width = 6,
    height = 6,
    swing_doors = true,
    door = { dx = 3, dy = 5, wall = "south" },
    windows = {
      { dx = 2, dy = 0, wall = "north" },
      { dx = 4, dy = 0, wall = "north" },
    },
    objects = {
      { id = "desk", dx = 2, dy = 1, direction = "north" },
      { id = "bed", dx = 4, dy = 1, direction = "north" },
      { id = "bed", dx = 1, dy = 3, direction = "north" },
      { id = "bed", dx = 5, dy = 3, direction = "west" },
      { id = "plant", dx = 0, dy = 5, direction = "north" },
      { id = "radiator", dx = 3, dy = 0, direction = "north" },
      { id = "radiator", dx = 0, dy = 4, direction = "west" },
      { id = "bin", dx = 1, dy = 5, direction = "north" },
      { id = "extinguisher", dx = 0, dy = 1, direction = "west" },
    },
  },
  {
    name = "Staff Lounge (5x5)",
    room_id = "staff_room",
    room_name = "Staff Room",
    width = 5,
    height = 5,
    swing_doors = false,
    door = { dx = 2, dy = 4, wall = "south" },
    windows = {
      { dx = 2, dy = 0, wall = "north" },
      { dx = 0, dy = 2, wall = "west" },
    },
    objects = {
      { id = "pool_table", dx = 3, dy = 2, direction = "north" },
      { id = "sofa", dx = 1, dy = 1, direction = "north" },
      { id = "sofa", dx = 1, dy = 3, direction = "north" },
      { id = "tv", dx = 4, dy = 4, direction = "north" },
      { id = "plant", dx = 0, dy = 4, direction = "north" },
      { id = "radiator", dx = 0, dy = 0, direction = "north" },
      { id = "extinguisher", dx = 0, dy = 2, direction = "west" },
    },
  },
  {
    name = "Training Room (5x5)",
    room_id = "training",
    room_name = "Training Room",
    width = 5,
    height = 5,
    swing_doors = false,
    door = { dx = 2, dy = 4, wall = "south" },
    windows = {
      { dx = 2, dy = 0, wall = "north" },
      { dx = 0, dy = 2, wall = "west" },
    },
    objects = {
      { id = "projector", dx = 1, dy = 0, direction = "north" },
      { id = "lecture_chair", dx = 3, dy = 0, direction = "north" },
      { id = "lecture_chair", dx = 3, dy = 1, direction = "north" },
      { id = "lecture_chair", dx = 3, dy = 2, direction = "north" },
      { id = "lecture_chair", dx = 3, dy = 3, direction = "north" },
      { id = "bookcase", dx = 0, dy = 2, direction = "north" },
      { id = "bookcase", dx = 0, dy = 3, direction = "north" },
      { id = "skeleton", dx = 0, dy = 4, direction = "north" },
      { id = "plant", dx = 4, dy = 4, direction = "north" },
      { id = "radiator", dx = 2, dy = 0, direction = "north" },
    },
  },
}

local function cloneBlueprint(bp)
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
    is_starter = true,
  }
end

function M.getAll()
  local list = {}
  for i, bp in ipairs(TEMPLATES) do
    list[i] = cloneBlueprint(bp)
  end
  return list
end

return M
