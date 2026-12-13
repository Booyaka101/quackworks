-- Living Staff: Personality Traits Registry, Deterministic Assignment & Helpers
-- 100% strict.lua & persistance.lua compliant:
--   - Zero custom fields or closures ever stored on Staff, StaffProfile, World, Hospital, or GameUI.
--   - All runtime caches live in weak-keyed module-local tables cleared on world_exited.
--   - All visible strings use Font01V-safe ASCII only (no |, /, [, ], <, >).

local M = {}

M.MOD_ID = "living_staff"

--------------------------------------------------------------------------------
-- 9 Real Gameplay Traits
--------------------------------------------------------------------------------

M.TRAITS = {
  {
    id = "steady_hands",
    name = "Steady Hands",
    short_tag = "Steady",
    classes = { Doctor = true, Nurse = true },
    short_effect = "+15% cure success in treatment rooms",
    compact_effect = "+15% cure",
    detail = "+15% cure success bonus when treating patients.",
    accent = { red = 48, green = 148, blue = 98 },
    drawback = false,
  },
  {
    id = "bedside_manner",
    name = "Bedside Manner",
    short_tag = "Bedside",
    classes = { Doctor = true, Nurse = true, Receptionist = true },
    short_effect = "+Patient happiness & slower impatience",
    compact_effect = "+happy, calm",
    detail = "Boosts patient happiness and slows waiting impatience.",
    accent = { red = 62, green = 136, blue = 178 },
    drawback = false,
  },
  {
    id = "speed_walker",
    name = "Speed Walker",
    short_tag = "Speed",
    classes = { Doctor = true, Nurse = true, Handyman = true, Receptionist = true },
    short_effect = "+20% movement speed across hospital",
    compact_effect = "+20% speed",
    detail = "Moves faster between rooms, corridors, and tasks.",
    accent = { red = 68, green = 122, blue = 196 },
    drawback = false,
  },
  {
    id = "mentor",
    name = "Mentor",
    short_tag = "Mentor",
    classes = { Doctor = true },
    short_effect = "+35% teaching speed in Training Room",
    compact_effect = "+35% teach",
    detail = "Trains junior doctors 35% faster as a Consultant.",
    accent = { red = 138, green = 98, blue = 186 },
    drawback = false,
  },
  {
    id = "caffeine_fiend",
    name = "Caffeine Fiend",
    short_tag = "Caffeine",
    classes = { Doctor = true, Nurse = true, Handyman = true, Receptionist = true },
    short_effect = "-25% fatigue accumulation",
    compact_effect = "-25% fatigue",
    detail = "Tires 25% slower while working shifts.",
    accent = { red = 178, green = 122, blue = 44 },
    drawback = false,
  },
  {
    id = "penny_pincher",
    name = "Penny Pincher",
    short_tag = "Thrifty",
    classes = { Doctor = true, Nurse = true, Handyman = true, Receptionist = true },
    short_effect = "-35% pay-rise chance & smaller asks",
    compact_effect = "-35% raises",
    detail = "35% fewer raise demands and asks for 35% smaller raises.",
    accent = { red = 58, green = 146, blue = 128 },
    drawback = false,
  },
  {
    id = "clean_freak",
    name = "Clean Freak",
    short_tag = "Clean",
    classes = { Handyman = true },
    short_effect = "+25% litter, plant & repair speed",
    compact_effect = "+25% chores",
    detail = "Sweeps litter, waters plants, and repairs 25% faster.",
    accent = { red = 64, green = 152, blue = 112 },
    drawback = false,
  },
  {
    id = "careful_operator",
    name = "Careful Operator",
    short_tag = "Careful",
    classes = { Doctor = true, Nurse = true },
    short_effect = "-25% machine wear chance",
    compact_effect = "-25% wear",
    detail = "25% chance to avoid wear when using room machines.",
    accent = { red = 78, green = 132, blue = 168 },
    drawback = false,
  },
  {
    id = "clumsy",
    name = "Clumsy",
    short_tag = "Clumsy",
    classes = { Doctor = true, Nurse = true, Handyman = true },
    short_effect = "+20% machine wear, -15% hire wage",
    compact_effect = "+20% wear, -15% wage",
    detail = "15% lower starting wage, but 20% extra machine wear.",
    accent = { red = 176, green = 78, blue = 68 },
    drawback = true,
  },
}

M.TRAIT_BY_ID = {}
for _, def in ipairs(M.TRAITS) do
  M.TRAIT_BY_ID[def.id] = def
end

-- Mutually exclusive trait pairs (never rolled together on one staff member)
local EXCLUSIVE_PAIRS = {
  careful_operator = { clumsy = true },
  clumsy = { careful_operator = true },
}

-- Precomputed eligible trait pools per staff class
local CLASS_POOLS = {}
for _, cls in ipairs({ "Doctor", "Nurse", "Handyman", "Receptionist" }) do
  local pool = {}
  for _, def in ipairs(M.TRAITS) do
    if def.classes[cls] then
      pool[#pool + 1] = def.id
    end
  end
  CLASS_POOLS[cls] = pool
end

--------------------------------------------------------------------------------
-- Module-Local Runtime Caches (never persisted into CorsixTH saves)
--------------------------------------------------------------------------------

-- Weak-keyed caches keyed by StaffProfile tables
local profile_key_cache = setmetatable({}, { __mode = "k" })
local profile_traits_cache = setmetatable({}, { __mode = "k" })
local clumsy_wage_applied = setmetatable({}, { __mode = "k" })

-- Persisted / loaded trait overrides keyed by deterministic profile_key string
local saved_traits_by_key = {}

function M.clearRuntimeCaches()
  profile_key_cache = setmetatable({}, { __mode = "k" })
  profile_traits_cache = setmetatable({}, { __mode = "k" })
  clumsy_wage_applied = setmetatable({}, { __mode = "k" })
end

function M.clearSavedTraits()
  saved_traits_by_key = {}
  profile_traits_cache = setmetatable({}, { __mode = "k" })
end

--------------------------------------------------------------------------------
-- String & Class Normalization Helpers
--------------------------------------------------------------------------------

function M.unwrapStr(val, fallback)
  if ModLoader and ModLoader.unwrapString then
    return ModLoader.unwrapString(val, fallback)
  end
  if val == nil then
    return fallback or ""
  end
  if type(val) == "string" then
    return val
  end
  return tostring(val)
end

function M.normalizeClass(raw_cls)
  local s = M.unwrapStr(raw_cls, "")
  if s == "Surgeon" or s == "Doctor" then
    return "Doctor"
  elseif s == "Nurse" then
    return "Nurse"
  elseif s == "Handyman" then
    return "Handyman"
  elseif s == "Receptionist" then
    return "Receptionist"
  end
  return "Doctor"
end

function M.getShortClassLabel(raw_cls)
  local cls = M.normalizeClass(raw_cls)
  if cls == "Doctor" then return "Dr"
  elseif cls == "Nurse" then return "Nurse"
  elseif cls == "Handyman" then return "Handy"
  elseif cls == "Receptionist" then return "Recep"
  end
  return cls
end

function M.getProfile(staff_or_profile)
  if type(staff_or_profile) ~= "table" then
    return nil
  end
  if type(staff_or_profile.profile) == "table" then
    return staff_or_profile.profile
  end
  if staff_or_profile.humanoid_class ~= nil then
    return staff_or_profile
  end
  return nil
end

function M.getFullName(staff_or_profile)
  local profile = M.getProfile(staff_or_profile)
  if not profile then
    return "Unknown"
  end
  local initial = M.unwrapStr(profile.initial, "")
  local name = M.unwrapStr(profile.name, "Unknown")
  if initial ~= "" then
    return initial .. ". " .. name
  end
  if type(profile.getFullName) == "function" then
    local ok, full = pcall(profile.getFullName, profile)
    if ok and full then
      return M.unwrapStr(full, name)
    end
  end
  return name
end

--! Deterministic identity key for a StaffProfile that matches on Hire Staff,
--! after hiring as a Staff entity, and across save/load cycles.
function M.getProfileKey(staff_or_profile)
  local profile = M.getProfile(staff_or_profile)
  if not profile then
    return nil
  end

  local name_str = M.unwrapStr(profile.name, "")
  -- Only cache once the profile has been organically named (randomiseOrganical finished)
  local is_initialized = (name_str ~= "" and name_str ~= "Initialised")
  if is_initialized then
    local cached = profile_key_cache[profile]
    if cached then
      return cached
    end
  end

  local cls = M.normalizeClass(profile.humanoid_class)
  local initial = M.unwrapStr(profile.initial, "U")
  local seed = math.floor(tonumber(profile.name_seed) or 0)
  local hair = math.floor(tonumber(profile.hair_index) or 0)
  local face = math.floor(tonumber(profile.face_index) or 0)
  local chin = math.floor(tonumber(profile.chin_index) or 0)
  local atd = math.floor((tonumber(profile.attention_to_detail) or 0) * 100000 + 0.5)

  local key = string.format("%s:%s.%s:%d:%d:%d:%d:%d", cls, initial, name_str, seed, hair, face, chin, atd)
  if is_initialized then
    profile_key_cache[profile] = key
  end
  return key
end

--------------------------------------------------------------------------------
-- Deterministic Hashing & Trait Generation (Pure Lua 5.5)
--------------------------------------------------------------------------------

-- Pure modular FNV-1a-inspired 32-bit hash (deterministic across all platforms/runs)
local function hashString32(str)
  local h = 2166136261
  local mod32 = 4294967296
  for i = 1, #str do
    local b = string.byte(str, i)
    -- Mix byte with prime multiplier in 32-bit unsigned range
    h = ((h + b * 16777619) * 16777619 + i * 31) % mod32
  end
  return h
end

local function nextRng(state)
  -- Classic 32-bit LCG (Numerical Recipes constants, exact in IEEE 754 double & Lua 5.5 int)
  state = (state * 1664525 + 1013904223) % 4294967296
  return state
end

--! Deterministically rolls 1 or 2 valid traits for a given class and profile key.
function M.rollTraitsDeterministic(cls, profile_key)
  cls = M.normalizeClass(cls)
  local pool = CLASS_POOLS[cls] or CLASS_POOLS.Doctor
  if #pool == 0 then
    return {}
  end

  local seed = hashString32(tostring(profile_key or cls))
  seed = nextRng(seed)

  -- Pick first trait
  local idx1 = (math.floor(seed / 256) % #pool) + 1
  local t1 = pool[idx1]

  -- Decide whether to grant a 2nd trait (~60% get 2 traits, ~40% get 1 trait)
  seed = nextRng(seed)
  local roll_second = (math.floor(seed / 256) % 100)
  if roll_second >= 60 then
    return { t1 }
  end

  -- Build filtered pool for 2nd trait (no duplicates, no mutually exclusive pairs)
  local excl = EXCLUSIVE_PAIRS[t1]
  local pool2 = {}
  for _, tid in ipairs(pool) do
    if tid ~= t1 and not (excl and excl[tid]) then
      pool2[#pool2 + 1] = tid
    end
  end
  if #pool2 == 0 then
    return { t1 }
  end

  seed = nextRng(seed)
  local idx2 = (math.floor(seed / 256) % #pool2) + 1
  local t2 = pool2[idx2]
  return { t1, t2 }
end

--! Validates and sanitizes an array of trait IDs for a given class.
function M.sanitizeTraitIds(trait_ids, cls)
  if type(trait_ids) ~= "table" then
    return nil
  end
  cls = M.normalizeClass(cls)
  local out = {}
  local seen = {}
  for i = 1, #trait_ids do
    local tid = trait_ids[i]
    local def = type(tid) == "string" and M.TRAIT_BY_ID[tid]
    if def and def.classes[cls] and not seen[tid] then
      local conflict = false
      local excl = EXCLUSIVE_PAIRS[tid]
      if excl then
        for prev in pairs(seen) do
          if excl[prev] then
            conflict = true
            break
          end
        end
      end
      if not conflict then
        seen[tid] = true
        out[#out + 1] = tid
        if #out >= 2 then
          break
        end
      end
    end
  end
  if #out == 0 then
    return nil
  end
  return out
end

--! Registers persisted trait IDs for a profile_key (restored from ModData or tests).
function M.setTraitsForKey(profile_key, trait_ids, cls)
  if type(profile_key) ~= "string" or profile_key == "" then
    return
  end
  local clean = cls and M.sanitizeTraitIds(trait_ids, cls) or nil
  if not clean and type(trait_ids) == "table" then
    clean = {}
    local seen = {}
    for i = 1, #trait_ids do
      local tid = trait_ids[i]
      if type(tid) == "string" and M.TRAIT_BY_ID[tid] and not seen[tid] then
        seen[tid] = true
        clean[#clean + 1] = tid
        if #clean >= 2 then break end
      end
    end
    if #clean == 0 then clean = nil end
  end
  if clean then
    saved_traits_by_key[profile_key] = clean
    -- Invalidate weak cache so next lookup picks up the updated list
    profile_traits_cache = setmetatable({}, { __mode = "k" })
  end
end

--! Returns array of trait ID strings for a Staff or StaffProfile.
function M.getTraitIds(staff_or_profile)
  local profile = M.getProfile(staff_or_profile)
  if not profile then
    return {}
  end

  local name_str = M.unwrapStr(profile.name, "")
  local is_initialized = (name_str ~= "" and name_str ~= "Initialised")
  if is_initialized then
    local cached = profile_traits_cache[profile]
    if cached then
      return cached
    end
  end

  local key = M.getProfileKey(profile)
  local cls = M.normalizeClass(profile.humanoid_class)
  local ids = key and saved_traits_by_key[key]
  if not ids then
    ids = M.rollTraitsDeterministic(cls, key)
    if is_initialized and key then
      saved_traits_by_key[key] = ids
    end
  end

  if is_initialized then
    profile_traits_cache[profile] = ids
  end
  return ids
end

--! Returns array of trait definition tables for a Staff or StaffProfile.
function M.getTraits(staff_or_profile)
  local ids = M.getTraitIds(staff_or_profile)
  local defs = {}
  for i = 1, #ids do
    local def = M.TRAIT_BY_ID[ids[i]]
    if def then
      defs[#defs + 1] = def
    end
  end
  return defs
end

--! Returns true if the given Staff or StaffProfile has the specified trait ID.
function M.hasTrait(staff_or_profile, trait_id)
  if not staff_or_profile or not trait_id then
    return false
  end
  local ids = M.getTraitIds(staff_or_profile)
  for i = 1, #ids do
    if ids[i] == trait_id then
      return true
    end
  end
  return false
end

--! Returns a compact Font01V-safe string listing trait names (e.g. "Steady Hands, Mentor").
function M.formatTraitNames(staff_or_profile)
  local defs = M.getTraits(staff_or_profile)
  if #defs == 0 then
    return "None"
  end
  local parts = {}
  for i = 1, #defs do
    parts[i] = defs[i].name
  end
  return table.concat(parts, ", ")
end

--! Returns a very compact Font01V-safe tag string for tight list columns.
function M.formatShortTraitTags(staff_or_profile)
  local defs = M.getTraits(staff_or_profile)
  if #defs == 0 then
    return "None"
  end
  local parts = {}
  for i = 1, #defs do
    parts[i] = defs[i].short_tag or defs[i].name
  end
  return table.concat(parts, ", ")
end

--! Returns a concise Font01V-safe trait summary guaranteed to fit on one detail line.
function M.formatCompactEffects(trait_defs)
  if type(trait_defs) ~= "table" or #trait_defs == 0 then
    return "No traits assigned"
  end
  local parts = {}
  for i = 1, #trait_defs do
    local d = trait_defs[i]
    if d then
      parts[#parts + 1] = d.name .. " (" .. (d.compact_effect or d.short_effect or "") .. ")"
    end
  end
  return table.concat(parts, " - ")
end

--! Returns all currently serving staff members in a Room (handles both single & multi-staff rooms).
function M.getRoomStaffList(room)
  local list = {}
  if not room then
    return list
  end
  if type(room.staff_member_set) == "table" then
    for member, _ in pairs(room.staff_member_set) do
      if type(member) == "table" and not member.fired and not member.dead then
        list[#list + 1] = member
      end
    end
  end
  if #list == 0 and type(room.staff_member) == "table"
      and not room.staff_member.fired and not room.staff_member.dead then
    list[1] = room.staff_member
  end
  return list
end

--! Returns true if any serving staff member in the room has the specified trait.
function M.roomHasTrait(room, trait_id)
  local staff_list = M.getRoomStaffList(room)
  for i = 1, #staff_list do
    if M.hasTrait(staff_list[i], trait_id) then
      return true
    end
  end
  return false
end

--! Applies the Clumsy -15% starting hire wage discount cleanly (once per profile).
function M.applyClumsyWageDiscount(profile)
  if type(profile) ~= "table" then
    return false
  end
  if clumsy_wage_applied[profile] then
    return false
  end
  local name_str = M.unwrapStr(profile.name, "")
  if name_str == "" or name_str == "Initialised" then
    return false
  end
  if M.hasTrait(profile, "clumsy") then
    clumsy_wage_applied[profile] = true
    if type(profile.wage) == "number" and profile.wage > 0 then
      profile.wage = math.max(1, math.floor(profile.wage * 0.85))
      return true
    end
  end
  return false
end

function M.markClumsyWageApplied(profile)
  if type(profile) == "table" then
    clumsy_wage_applied[profile] = true
  end
end

return M
