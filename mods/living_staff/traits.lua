-- Living Staff: Class-Authentic Personality Traits, Bios & Helpers
-- 100% faithful to Theme Hospital / CorsixTH v0.70.3 simulation:
--   - Receptionists NEVER roll fatigue, walking speed, or machine traits.
--   - Handymen NEVER roll medical machine-operation traits.
--   - Nurses NEVER roll Doctor-only machine, surgery, research, or training traits.
--   - Doctors operate medical machines, diagnose, perform surgery, research, and train.
-- 100% strict.lua & persistance.lua compliant (zero fields/closures on game objects).
-- Strictly Font01V-safe ASCII (no #, /, |, [, ], <, >, ~, ^).

local M = {}

M.MOD_ID = "living_staff"

--------------------------------------------------------------------------------
-- Class-Authentic Trait Roster (21 Traits, Zero Cross-Class Nonsense)
--------------------------------------------------------------------------------

M.TRAITS = {
  -- === RECEPTIONIST-ONLY ===
  {
    id = "fast_typist",
    name = "Fast Typist",
    short_tag = "Typist",
    classes = { Receptionist = true },
    short_effect = "+35% faster patient check-in",
    compact_effect = "+35% check-in",
    badge_label = "Fast Typist: +35% check-in",
    card_lines = { "+35% faster patient check-in", "Clears reception queues fast" },
    detail = "Processes incoming patients 35% faster at Reception Desk.",
    accent = { red = 62, green = 136, blue = 192 },
    drawback = false,
  },
  {
    id = "warm_welcome",
    name = "Warm Welcome",
    short_tag = "Welcome",
    classes = { Receptionist = true },
    short_effect = "+15% patient happiness & calm wait",
    compact_effect = "+15% happy, calm",
    badge_label = "Warm Welcome: +15% happy",
    card_lines = { "+15% happiness on check-in", "Calms waiting impatience" },
    detail = "Incoming patients gain +15% happiness and calmer impatience.",
    accent = { red = 54, green = 148, blue = 142 },
    drawback = false,
  },
  {
    id = "silver_tongue",
    name = "Silver Tongue",
    short_tag = "Charm",
    classes = { Receptionist = true },
    short_effect = "+15% GP price tolerance & VIP charm",
    compact_effect = "+15% GP pay, VIP+",
    badge_label = "Silver Tongue: +15% GP, VIP+",
    card_lines = { "+15% GP price tolerance", "Smoother VIP desk greeting" },
    detail = "Patients accept higher GP prices and VIPs rate higher.",
    accent = { red = 142, green = 104, blue = 186 },
    drawback = false,
  },
  {
    id = "desk_gossip",
    name = "Desk Gossip",
    short_tag = "Gossip",
    classes = { Receptionist = true },
    short_effect = "-15% wage, -20% check-in speed",
    compact_effect = "-15% wage, -20% desk",
    badge_label = "Desk Gossip: -15% pay, -20%",
    card_lines = { "-20% slower desk check-in", "15% cheaper starting wage!" },
    detail = "Chats with patients (-20% check-in speed), 15% cheaper wage.",
    accent = { red = 176, green = 82, blue = 68 },
    drawback = true,
    wage_discount = true,
    quirk_hint = "Chats at the desk (-20% speed)",
  },

  -- === HANDYMAN-ONLY ===
  {
    id = "master_mechanic",
    name = "Master Mechanic",
    short_tag = "Mechanic",
    classes = { Handyman = true },
    short_effect = "+30% repair speed & +15% durability",
    compact_effect = "+30% rep, +str",
    badge_label = "Master Mechanic: +30% rep",
    card_lines = { "+30% faster machine repairs", "Restores +15% bonus strength" },
    detail = "Repairs machines 30% faster and restores +15% durability.",
    accent = { red = 58, green = 134, blue = 184 },
    drawback = false,
  },
  {
    id = "green_thumb",
    name = "Green Thumb",
    short_tag = "Botanist",
    classes = { Handyman = true },
    short_effect = "+35% plant watering & hydration",
    compact_effect = "+35% plants",
    badge_label = "Green Thumb: +35% plants",
    card_lines = { "+35% faster plant watering", "Plants stay hydrated longer" },
    detail = "Waters plants 35% faster and keeps them healthy longer.",
    accent = { red = 54, green = 152, blue = 92 },
    drawback = false,
  },
  {
    id = "spotless_sweeper",
    name = "Spotless Sweeper",
    short_tag = "Sweeper",
    classes = { Handyman = true },
    short_effect = "+35% litter & vomit sweep speed",
    compact_effect = "+35% sweeping",
    badge_label = "Spotless Sweeper: +35% sweep",
    card_lines = { "+35% faster floor sweeping", "Clears litter & vomit fast" },
    detail = "Sweeps corridor litter and vomit 35% faster.",
    accent = { red = 62, green = 148, blue = 128 },
    drawback = false,
  },
  {
    id = "tea_breaker",
    name = "Tea Breaker",
    short_tag = "TeaBreak",
    classes = { Handyman = true },
    short_effect = "-15% wage, tires 20% faster",
    compact_effect = "-15% wage, +tire",
    badge_label = "Tea Breaker: -15% pay, +tire",
    card_lines = { "+20% faster fatigue buildup", "15% cheaper starting wage!" },
    detail = "Loves the staff room (+20% fatigue), 15% cheaper wage.",
    accent = { red = 176, green = 82, blue = 68 },
    drawback = true,
    wage_discount = true,
    quirk_hint = "Loves tea breaks (+20% fatigue)",
  },

  -- === NURSE-ONLY ===
  {
    id = "angel_of_mercy",
    name = "Angel of Mercy",
    short_tag = "Angel",
    classes = { Nurse = true },
    short_effect = "+15% cure rate & extra recovery",
    compact_effect = "+15% cure, +heal",
    badge_label = "Angel of Mercy: +15% cure+",
    card_lines = { "+15% cure in Ward & Clinics", "Extra patient health boost" },
    detail = "+15% cure success in Ward, Pharmacy & Fracture + recovery.",
    accent = { red = 52, green = 152, blue = 104 },
    drawback = false,
  },
  {
    id = "swift_dispenser",
    name = "Swift Dispenser",
    short_tag = "SwiftRx",
    classes = { Nurse = true },
    short_effect = "+25% speed in Ward, Pharmacy & Cast",
    compact_effect = "+25% care speed",
    badge_label = "Swift Dispenser: +25% care",
    card_lines = { "+25% faster patient care", "Ward, Pharmacy & Fracture" },
    detail = "Works 25% faster in Pharmacy, Ward, and Fracture Clinic.",
    accent = { red = 66, green = 132, blue = 192 },
    drawback = false,
  },
  {
    id = "fussy_care",
    name = "Fussy Care",
    short_tag = "Fussy",
    classes = { Nurse = true },
    short_effect = "-15% wage, -15% treatment speed",
    compact_effect = "-15% wage, -15% care",
    badge_label = "Fussy Care: -15% pay, -15%",
    card_lines = { "-15% slower care procedures", "15% cheaper starting wage!" },
    detail = "Double-checks every bandage (-15% speed), 15% cheaper wage.",
    accent = { red = 176, green = 82, blue = 68 },
    drawback = true,
    wage_discount = true,
    quirk_hint = "Double-checks bandages (-15% spd)",
  },

  -- === DOCTOR-ONLY ===
  {
    id = "sharp_diagnostician",
    name = "Sharp Diagnostician",
    short_tag = "Diag+",
    classes = { Doctor = true },
    short_effect = "+20% diagnosis certainty progress",
    compact_effect = "+20% diag",
    badge_label = "Sharp Diag: +20% diagnosis",
    card_lines = { "+20% diagnosis certainty", "Faster GP & diagnosis rooms" },
    detail = "Gains +20% diagnosis certainty in GP and diagnosis rooms.",
    accent = { red = 66, green = 138, blue = 194 },
    drawback = false,
  },
  {
    id = "steady_hands",
    name = "Steady Hands",
    short_tag = "Steady",
    classes = { Doctor = true },
    short_effect = "+15% cure success & surgery skill",
    compact_effect = "+15% cure",
    badge_label = "Steady Hands: +15% cure",
    card_lines = { "+15% cure success bonus", "Cure rooms & Op. Theatre" },
    detail = "+15% cure success bonus in treatment rooms and surgery.",
    accent = { red = 48, green = 148, blue = 98 },
    drawback = false,
  },
  {
    id = "careful_operator",
    name = "Careful Operator",
    short_tag = "Careful",
    classes = { Doctor = true },
    short_effect = "-30% medical machine wear chance",
    compact_effect = "-30% wear",
    badge_label = "Careful Operator: -30% wear",
    card_lines = { "-30% machine wear chance", "Gentler on clinic machines" },
    detail = "30% chance to avoid wear when operating medical machines.",
    accent = { red = 78, green = 132, blue = 168 },
    drawback = false,
  },
  {
    id = "born_academic",
    name = "Born Academic",
    short_tag = "Academic",
    classes = { Doctor = true },
    short_effect = "+25% learn, +35% teach in Training",
    compact_effect = "+train & teach",
    badge_label = "Born Academic: +train, teach",
    card_lines = { "+25% learning as trainee", "+35% teaching as Consultant" },
    detail = "Learns 25% faster in Training Room, teaches 35% faster.",
    accent = { red = 138, green = 98, blue = 186 },
    drawback = false,
  },
  {
    id = "eureka_mind",
    name = "Eureka Mind",
    short_tag = "Eureka",
    classes = { Doctor = true },
    short_effect = "+25% research points in Research",
    compact_effect = "+25% research",
    badge_label = "Eureka Mind: +25% research",
    card_lines = { "+25% research output bonus", "Speeds up Research Dept" },
    detail = "Generates +25% research points in the Research Department.",
    accent = { red = 152, green = 104, blue = 178 },
    drawback = false,
  },
  {
    id = "heavy_handed",
    name = "Heavy-Handed",
    short_tag = "Heavy",
    classes = { Doctor = true },
    short_effect = "-15% wage, +20% machine wear",
    compact_effect = "-15% pay, +20% wear",
    badge_label = "Heavy-Handed: -15% pay, +wear",
    card_lines = { "+20% medical machine wear", "15% cheaper starting wage!" },
    detail = "15% cheaper starting wage, but +20% medical machine wear.",
    accent = { red = 176, green = 78, blue = 68 },
    drawback = true,
    wage_discount = true,
    quirk_hint = "Rough on clinic machines (+20%)",
  },

  -- === SHARED (STRICTLY CLASS-VALID ONLY) ===
  {
    id = "bedside_manner",
    name = "Bedside Manner",
    short_tag = "Bedside",
    classes = { Doctor = true, Nurse = true },
    short_effect = "+Patient happiness & slower wait",
    compact_effect = "+happy, calm",
    badge_label = "Bedside Manner: +happy, calm",
    card_lines = { "+Patient happiness in room", "Slows waiting impatience" },
    detail = "Boosts patient happiness and slows waiting impatience.",
    accent = { red = 62, green = 136, blue = 178 },
    drawback = false,
  },
  {
    id = "brisk_stride",
    name = "Brisk Stride",
    short_tag = "Brisk",
    classes = { Doctor = true, Nurse = true, Handyman = true },
    short_effect = "+20% walking speed across hospital",
    compact_effect = "+20% speed",
    badge_label = "Brisk Stride: +20% speed",
    card_lines = { "+20% walking speed boost", "Faster between rooms & jobs" },
    detail = "Moves faster between rooms, corridors, and hospital tasks.",
    accent = { red = 68, green = 122, blue = 196 },
    drawback = false,
  },
  {
    id = "caffeine_fiend",
    name = "Caffeine Fiend",
    short_tag = "Caffeine",
    classes = { Doctor = true, Nurse = true, Handyman = true },
    short_effect = "-25% fatigue accumulation",
    compact_effect = "-25% fatigue",
    badge_label = "Caffeine Fiend: -25% fatigue",
    card_lines = { "-25% fatigue accumulation", "Works longer between breaks" },
    detail = "Tires 25% slower while working shifts.",
    accent = { red = 178, green = 122, blue = 44 },
    drawback = false,
  },
  {
    id = "thrifty",
    name = "Thrifty",
    short_tag = "Thrifty",
    classes = { Doctor = true, Nurse = true, Handyman = true, Receptionist = true },
    short_effect = "-35% pay-rise chance & smaller asks",
    compact_effect = "-35% raises",
    badge_label = "Thrifty: -35% pay rises",
    card_lines = { "-35% pay-rise demand chance", "Asks for 35% smaller raises" },
    detail = "35% fewer raise demands and asks for 35% smaller raises.",
    accent = { red = 58, green = 146, blue = 128 },
    drawback = false,
  },
}

M.TRAIT_BY_ID = {}
for _, def in ipairs(M.TRAITS) do
  M.TRAIT_BY_ID[def.id] = def
end

-- Mutually exclusive trait pairs (never rolled together on one staff member)
local EXCLUSIVE_PAIRS = {
  careful_operator = { heavy_handed = true },
  heavy_handed = { careful_operator = true },
  fast_typist = { desk_gossip = true },
  desk_gossip = { fast_typist = true },
  caffeine_fiend = { tea_breaker = true },
  tea_breaker = { caffeine_fiend = true },
  swift_dispenser = { fussy_care = true },
  fussy_care = { swift_dispenser = true },
}

-- Legacy trait ID migration map (applied only if the mapped trait is valid for the staff class!)
local LEGACY_MIGRATION = {
  penny_pincher = "thrifty",
  speed_walker = "brisk_stride",
  mentor = "born_academic",
  clean_freak = "spotless_sweeper",
  clumsy = "heavy_handed",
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
-- 1997-Style Class-Authentic Staff Bios (<= 39 chars, 100% Font01V-safe)
--------------------------------------------------------------------------------

local CLASS_BIOS = {
  Doctor = {
    "Reads X-rays upside down for sport.",
    "Believes leeches are due a comeback.",
    "Still owes the medical school library.",
    "Trained on a very convincing mannequin.",
    "Never misses an episode of Casualty.",
    "Insists the stethoscope is just decor.",
    "Hums during delicate brain surgery.",
    "Alphabetises tongue depressors daily.",
    "Passed anatomy with a lucky guess.",
    "Keeps spare scalpel in the tea mug.",
  },
  Nurse = {
    "Can fold hospital corners blindfolded.",
    "Knows every ward gossip since 1994.",
    "Opens stubborn pill caps with a glare.",
    "Runs the pharmacy like a Swiss watch.",
    "Has never lost a patient thermometer.",
    "Brews tea strong enough to cure gout.",
    "Hides emergency chocolate in bed four.",
    "Spots a fake limp from three wards off.",
    "Collects vintage plaster casts at home.",
    "Treats consultants like overgrown kids.",
  },
  Handyman = {
    "Fixes Inflators with one good thump.",
    "Talks to the corridor ferns every noon.",
    "Owns fourteen distinct grades of mop.",
    "Swears duct tape holds the roof on.",
    "Knows every squeaky tile by first name.",
    "Has a personal rivalry with bin day.",
    "Refuses to read any machine manual.",
    "Can smell a smoking scanner from afar.",
    "Keeps spare wrenches in both boots.",
    "Considers puke an artistic challenge.",
  },
  Receptionist = {
    "Types 95 words a minute with one hand.",
    "Never blinks at a Bloaty Head arrival.",
    "Sends queue jumpers back with a smile.",
    "Collects novelty pens from drug reps.",
    "Knows every VIP by their shoe polish.",
    "Can spot an unpaid GP bill from orbit.",
    "Sorts clipboards by mood and weight.",
    "Turns grumpy arrivals into calm fans.",
    "Has memorized every clinic floor plan.",
    "Keeps mints hidden by the desk bell.",
  },
}

--------------------------------------------------------------------------------
-- Module-Local Runtime Caches (never persisted into CorsixTH saves)
--------------------------------------------------------------------------------

local profile_key_cache = setmetatable({}, { __mode = "k" })
local profile_traits_cache = setmetatable({}, { __mode = "k" })
local profile_bio_cache = setmetatable({}, { __mode = "k" })
local wage_discount_applied = setmetatable({}, { __mode = "k" })

local saved_traits_by_key = {}

function M.clearRuntimeCaches()
  profile_key_cache = setmetatable({}, { __mode = "k" })
  profile_traits_cache = setmetatable({}, { __mode = "k" })
  profile_bio_cache = setmetatable({}, { __mode = "k" })
  wage_discount_applied = setmetatable({}, { __mode = "k" })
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

function M.getProfileKey(staff_or_profile)
  local profile = M.getProfile(staff_or_profile)
  if not profile then
    return nil
  end

  local name_str = M.unwrapStr(profile.name, "")
  local initial = M.unwrapStr(profile.initial, "U")
  local seed = math.floor(tonumber(profile.name_seed) or 0)
  local is_initialized = (name_str ~= "" and name_str ~= "Initialised")
  if is_initialized then
    local cached = profile_key_cache[profile]
    if cached and cached.name == name_str and cached.initial == initial and cached.seed == seed then
      return cached.key
    elseif cached then
      -- Profile identity mutated after initial randomisation (e.g. Chief Surgeon RPG hero setup)
      profile_traits_cache[profile] = nil
      profile_bio_cache[profile] = nil
    end
  end

  local cls = M.normalizeClass(profile.humanoid_class)
  local hair = math.floor(tonumber(profile.hair_index) or 0)
  local face = math.floor(tonumber(profile.face_index) or 0)
  local chin = math.floor(tonumber(profile.chin_index) or 0)
  local atd = math.floor((tonumber(profile.attention_to_detail) or 0) * 100000 + 0.5)

  local key = string.format("%s:%s.%s:%d:%d:%d:%d:%d", cls, initial, name_str, seed, hair, face, chin, atd)
  if is_initialized then
    profile_key_cache[profile] = {
      name = name_str,
      initial = initial,
      seed = seed,
      key = key,
    }
  end
  return key
end

--------------------------------------------------------------------------------
-- Deterministic Hashing, Trait Generation & Bio Lookup
--------------------------------------------------------------------------------

local function hashString32(str)
  local h = 2166136261
  local mod32 = 4294967296
  for i = 1, #str do
    local b = string.byte(str, i)
    h = ((h + b * 16777619) * 16777619 + i * 31) % mod32
  end
  return h
end

local function nextRng(state)
  return (state * 1664525 + 1013904223) % 4294967296
end

local function isChiefSurgeonHero(profile)
  if not profile then return false end
  if M.normalizeClass(profile.humanoid_class) ~= "Doctor" then
    return false
  end
  if tonumber(profile.name_seed) ~= 975310 then
    return false
  end
  return ModLoader and ModLoader.isGameModeActive and ModLoader.isGameModeActive("chief_rpg") == true
end

function M.rollTraitsDeterministic(cls, profile_key, no_drawbacks)
  cls = M.normalizeClass(cls)
  local base_pool = CLASS_POOLS[cls] or CLASS_POOLS.Doctor
  local pool = base_pool
  if no_drawbacks then
    pool = {}
    for _, tid in ipairs(base_pool) do
      local def = M.TRAIT_BY_ID[tid]
      if def and not def.drawback then
        pool[#pool + 1] = tid
      end
    end
    if #pool == 0 then
      pool = base_pool
    end
  end
  if #pool == 0 then
    return {}
  end

  local seed = hashString32("v5:" .. tostring(profile_key or cls))
  seed = nextRng(seed)

  local idx1 = (math.floor(seed / 256) % #pool) + 1
  local t1 = pool[idx1]

  -- ~60% get 2 traits, ~40% get 1 trait
  seed = nextRng(seed)
  local roll_second = math.floor(seed / 256) % 100
  if roll_second >= 60 then
    return { t1 }
  end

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

--! Returns a deterministic, class-authentic 1-line satirical bio.
function M.getBio(staff_or_profile)
  local profile = M.getProfile(staff_or_profile)
  if not profile then
    return "Ready for hospital duty."
  end
  local name_str = M.unwrapStr(profile.name, "")
  local seed = math.floor(tonumber(profile.name_seed) or 0)
  local is_hero = isChiefSurgeonHero(profile)
  local is_initialized = (name_str ~= "" and name_str ~= "Initialised")
  if is_initialized then
    local cached = profile_bio_cache[profile]
    if cached and cached.name == name_str and cached.seed == seed and cached.is_hero == is_hero then
      return cached.bio
    end
  end

  local cls = M.normalizeClass(profile.humanoid_class)
  if is_hero then
    local bio = "Appointed Chief Surgeon leading clinical operations across the hospital."
    if is_initialized then
      profile_bio_cache[profile] = { name = name_str, seed = seed, is_hero = true, bio = bio }
    end
    return bio
  end
  local bios = CLASS_BIOS[cls] or CLASS_BIOS.Doctor
  local key = M.getProfileKey(profile) or cls
  local h = hashString32("bio:" .. key)
  local idx = (math.floor(h / 256) % #bios) + 1
  local bio = bios[idx]
  if is_initialized then
    profile_bio_cache[profile] = { name = name_str, seed = seed, is_hero = false, bio = bio }
  end
  return bio
end

--! Validates, migrates legacy IDs, and strictly enforces class eligibility.
--! Strips any trait invalid for `cls` (e.g. caffeine_fiend on Receptionist).
function M.sanitizeTraitIds(trait_ids, cls)
  if type(trait_ids) ~= "table" then
    return nil
  end
  cls = M.normalizeClass(cls)
  local out = {}
  local seen = {}
  for i = 1, #trait_ids do
    local raw_tid = trait_ids[i]
    if type(raw_tid) == "string" then
      local tid = raw_tid
      -- Contextual legacy migrations for pre-Round-5 saves
      if raw_tid == "steady_hands" and cls == "Nurse" then
        tid = "angel_of_mercy"
      elseif raw_tid == "bedside_manner" and cls == "Receptionist" then
        tid = "warm_welcome"
      elseif LEGACY_MIGRATION[raw_tid] then
        tid = LEGACY_MIGRATION[raw_tid]
      end

      local def = M.TRAIT_BY_ID[tid]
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
  end
  if #out == 0 then
    return nil
  end
  return out
end

--! Infers class from profile_key prefix (e.g. "Receptionist:F.BINNTON:...") when cls omitted.
local function inferClassFromKey(profile_key)
  if type(profile_key) ~= "string" then
    return nil
  end
  local prefix = profile_key:match("^([A-Za-z]+):")
  if prefix == "Doctor" or prefix == "Nurse" or prefix == "Handyman" or prefix == "Receptionist" then
    return prefix
  end
  return nil
end

function M.setTraitsForKey(profile_key, trait_ids, cls)
  if type(profile_key) ~= "string" or profile_key == "" then
    return
  end
  local resolved_cls = cls or inferClassFromKey(profile_key)
  local clean
  if resolved_cls then
    clean = M.sanitizeTraitIds(trait_ids, resolved_cls)
  elseif type(trait_ids) == "table" then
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
    profile_traits_cache = setmetatable({}, { __mode = "k" })
  else
    saved_traits_by_key[profile_key] = nil
    profile_traits_cache = setmetatable({}, { __mode = "k" })
  end
end

function M.getTraitIds(staff_or_profile)
  local profile = M.getProfile(staff_or_profile)
  if not profile then
    return {}
  end

  local name_str = M.unwrapStr(profile.name, "")
  local seed = math.floor(tonumber(profile.name_seed) or 0)
  local no_drawbacks = isChiefSurgeonHero(profile)
  local is_initialized = (name_str ~= "" and name_str ~= "Initialised")
  if is_initialized then
    local cached = profile_traits_cache[profile]
    if cached and cached.name == name_str and cached.seed == seed and cached.no_drawbacks == no_drawbacks then
      return cached.ids
    end
  end

  local key = M.getProfileKey(profile)
  local cls = M.normalizeClass(profile.humanoid_class)
  local ids = key and saved_traits_by_key[key]
  if ids then
    -- Always enforce strict class validity on lookup too (defensive migration safety)
    ids = M.sanitizeTraitIds(ids, cls)
    if no_drawbacks and ids then
      local clean = {}
      for i = 1, #ids do
        local def = M.TRAIT_BY_ID[ids[i]]
        if def and not def.drawback then
          clean[#clean + 1] = ids[i]
        end
      end
      ids = (#clean > 0) and clean or nil
    end
    if key then
      saved_traits_by_key[key] = ids
    end
  end
  if not ids then
    ids = M.rollTraitsDeterministic(cls, key, no_drawbacks)
    if is_initialized and key then
      saved_traits_by_key[key] = ids
    end
  end

  if is_initialized then
    profile_traits_cache[profile] = {
      name = name_str,
      seed = seed,
      no_drawbacks = no_drawbacks,
      ids = ids,
    }
  end
  return ids
end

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

-- Public cross-mod friendly aliases
M.getTraitsForProfile = M.getTraits
M.getBioForProfile = M.getBio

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

--! Returns the drawback trait definition if the staff/profile has a -15% starting-wage drawback.
function M.getWageDiscountTrait(staff_or_profile)
  local defs = M.getTraits(staff_or_profile)
  for i = 1, #defs do
    if defs[i].wage_discount then
      return defs[i]
    end
  end
  return nil
end

function M.hasWageDiscountTrait(staff_or_profile)
  return M.getWageDiscountTrait(staff_or_profile) ~= nil
end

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

function M.roomHasTrait(room, trait_id)
  local staff_list = M.getRoomStaffList(room)
  for i = 1, #staff_list do
    if M.hasTrait(staff_list[i], trait_id) then
      return true
    end
  end
  return false
end

--! Applies the -15% starting hire wage discount for drawback traits (idempotent per profile).
function M.applyDrawbackWageDiscount(profile)
  if type(profile) ~= "table" then
    return false
  end
  if wage_discount_applied[profile] then
    return false
  end
  local name_str = M.unwrapStr(profile.name, "")
  if name_str == "" or name_str == "Initialised" then
    return false
  end
  if M.hasWageDiscountTrait(profile) then
    wage_discount_applied[profile] = true
    if type(profile.wage) == "number" and profile.wage > 0 then
      profile.wage = math.max(1, math.floor(profile.wage * 0.85))
      return true
    end
  end
  return false
end

M.applyClumsyWageDiscount = M.applyDrawbackWageDiscount

function M.markWageDiscountApplied(profile)
  if type(profile) == "table" then
    wage_discount_applied[profile] = true
  end
end

M.markClumsyWageApplied = M.markWageDiscountApplied

return M
