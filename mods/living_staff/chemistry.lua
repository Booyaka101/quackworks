-- Living Staff 2.0: Staff Chemistry, Workplace Synergies & Witty Staff Room Logs
-- 100% strict.lua & persistance.lua compliant:
--   - Zero fields or closures ever stored on Staff, StaffProfile, World, Hospital, or Room.
--   - Strictly Font01V-safe ASCII (no |, /, [, ], <, >).

local Traits = ModLoader.requireModFile("living_staff", "traits.lua")

local M = {}

-- Curated Bullfrog-style trait-pair chemistry notes (<= 39 chars, 100% Font01V-safe)
local PAIR_NOTES = {
  ["spotless_sweeper+tea_breaker"] = "Glared at crumbs near the pool table.",
  ["caffeine_fiend+tea_breaker"] = "Debated espresso vs builder's tea.",
  ["born_academic+sharp_diagnostician"] = "Argued over an X-ray during lunch.",
  ["heavy_handed+master_mechanic"] = "Begged not to touch the Inflator.",
  ["bedside_manner+angel_of_mercy"] = "Formed the Bedside Dream Team!",
  ["desk_gossip+warm_welcome"] = "Shared lobby gossip over biscuits.",
  ["swift_dispenser+fussy_care"] = "Raced to fold hospital corners.",
  ["eureka_mind+born_academic"] = "Sketched a cure on a tea napkin.",
  ["careful_operator+master_mechanic"] = "Praised each other's oiled gears.",
  ["fast_typist+silver_tongue"] = "Cleared a lobby rush in seconds.",
  ["green_thumb+spotless_sweeper"] = "Kept the corridor plants spotless.",
  ["steady_hands+angel_of_mercy"] = "Swapped calm clinic war stories.",
  ["brisk_stride+caffeine_fiend"] = "Zoomed laps around the pool table.",
}

local SINGLE_TRAIT_NOTES = {
  thrifty = "Counted the cost of each tea bag.",
  green_thumb = "Named all six corridor ferns aloud.",
  desk_gossip = "Whispered about the rival hospital.",
  heavy_handed = "Broke two mugs in the staff lounge.",
  caffeine_fiend = "Drank three espressos on one break.",
  eureka_mind = "Muttered formulas at the sofa.",
  master_mechanic = "Tuned the lounge arcade cabinet.",
  silver_tongue = "Charmed everyone out of the last tea.",
}

local FALLBACK_NOTES = {
  "Shared a quiet cuppa by the sofa.",
  "Hustled colleagues at the pool table.",
  "Hogged the arcade cabinet on break.",
  "Swapped stories about Bloaty Heads.",
  "Complained about the corridor heat.",
  "Signed a birthday card for reception.",
}

-- Weak-keyed cache so Drinks Machine plot lookups never spam pathfinding/map scans
local drinks_cache = setmetatable({}, { __mode = "k" })
local dream_team_announced = setmetatable({}, { __mode = "k" })

function M.clearCaches()
  drinks_cache = setmetatable({}, { __mode = "k" })
  dream_team_announced = setmetatable({}, { __mode = "k" })
end

--! Bedside Dream Team: true when hospital has BOTH a Bedside Manner Doctor AND an Angel of Mercy Nurse.
function M.isBedsideDreamTeamActive(hospital)
  if not hospital or type(hospital.staff) ~= "table" then
    return false
  end
  local has_doc = false
  local has_nurse = false
  for i = 1, #hospital.staff do
    local s = hospital.staff[i]
    if s and s.profile and not s.fired and not s.dead then
      local cls = Traits.normalizeClass(s.profile.humanoid_class)
      if cls == "Doctor" and Traits.hasTrait(s, "bedside_manner") then
        has_doc = true
      elseif cls == "Nurse" and Traits.hasTrait(s, "angel_of_mercy") then
        has_nurse = true
      end
      if has_doc and has_nurse then
        return true
      end
    end
  end
  return false
end

--! Checks whether a Drinks Machine exists near a Caffeine Fiend staff member (cached per day).
function M.hasDrinksMachineSynergy(staff, day_stamp)
  if not staff or staff.fired or staff.dead or not Traits.hasTrait(staff, "caffeine_fiend") then
    return false
  end
  local cached = drinks_cache[staff]
  if cached and day_stamp and day_stamp > 0 and cached.day == day_stamp then
    return cached.has_drinks
  end

  local world = staff.world or (staff.hospital and staff.hospital.world)
  local found = false
  if world then
    if type(world.findObjectNear) == "function" and staff.tile_x and staff.tile_y then
      local ok, obj = pcall(world.findObjectNear, world, staff, "drinks_machine", 16)
      if ok and obj ~= nil then
        found = true
      end
    end
    -- Fallback: scan hospital/world entities if findObjectNear unavailable in minimal env
    if not found and type(world.entities) == "table" then
      for i = 1, #world.entities do
        local e = world.entities[i]
        if e and e.object_type and e.object_type.id == "drinks_machine"
            and (not staff.hospital or not e.hospital or e.hospital == staff.hospital) then
          found = true
          break
        end
      end
    end
  end

  drinks_cache[staff] = { day = day_stamp or 0, has_drinks = found }
  return found
end

local function lookupPairNote(ids_a, ids_b)
  for i = 1, #ids_a do
    for j = 1, #ids_b do
      local a, b = ids_a[i], ids_b[j]
      local key1 = a .. "+" .. b
      local key2 = b .. "+" .. a
      if PAIR_NOTES[key1] then
        return PAIR_NOTES[key1]
      elseif PAIR_NOTES[key2] then
        return PAIR_NOTES[key2]
      end
    end
  end
  for i = 1, #ids_a do
    if SINGLE_TRAIT_NOTES[ids_a[i]] then
      return SINGLE_TRAIT_NOTES[ids_a[i]]
    end
  end
  for j = 1, #ids_b do
    if SINGLE_TRAIT_NOTES[ids_b[j]] then
      return SINGLE_TRAIT_NOTES[ids_b[j]]
    end
  end
  return nil
end

--! Evaluates staff resting together in Staff Rooms (or active hospital colleagues)
--! and produces witty Bullfrog-style chemistry notes + optional Gazette dispatch.
function M.evaluateDailyChemistry(hospital, career_mod, day_stamp)
  if not hospital or type(hospital.staff) ~= "table" then
    return 0
  end

  local updates = 0

  -- 1. Check Bedside Dream Team gazette announcement (once per hospital)
  if M.isBedsideDreamTeamActive(hospital) and not dream_team_announced[hospital] then
    dream_team_announced[hospital] = true
    if ModLoader and type(ModLoader.emit) == "function" then
      ModLoader.emit("gazette_news", {
        source = "living_staff",
        category = "staff",
        headline = "BEDSIDE DREAM TEAM LIFTS PATIENT SPIRITS!",
        body = "A Bedside Manner Doctor and Angel of Mercy Nurse have teamed up to boost patient happiness across the hospital.",
      })
    end
  end

  -- 2. Apply Caffeine Synergy morale lift (+0.03 happiness/day when Drinks Machine nearby)
  for i = 1, #hospital.staff do
    local s = hospital.staff[i]
    if s and not s.fired and not s.dead and Traits.hasTrait(s, "caffeine_fiend") then
      if M.hasDrinksMachineSynergy(s, day_stamp) and type(s.changeAttribute) == "function" then
        s:changeAttribute("happiness", 0.03)
      end
    end
  end

  -- 3. Staff Room chemistry interactions (group resting staff by staff_room)
  local by_room = {}
  local room_list = {}
  for i = 1, #hospital.staff do
    local s = hospital.staff[i]
    if s and s.profile and not s.fired and not s.dead then
      local room = s.getRoom and s:getRoom() or s.in_room
      if room and room.room_info and room.room_info.id == "staff_room" then
        if not by_room[room] then
          by_room[room] = {}
          room_list[#room_list + 1] = room
        end
        by_room[room][#by_room[room] + 1] = s
      end
    end
  end

  for r_idx = 1, #room_list do
    local group = by_room[room_list[r_idx]]
    if #group >= 2 then
      local s1 = group[1]
      local s2 = group[2]
      local note = lookupPairNote(Traits.getTraitIds(s1), Traits.getTraitIds(s2))
      if not note then
        local f_idx = ((day_stamp or 1) + r_idx) % #FALLBACK_NOTES + 1
        note = FALLBACK_NOTES[f_idx]
      end
      if career_mod and type(career_mod.setChemistryNote) == "function" then
        career_mod.setChemistryNote(s1, note)
        career_mod.setChemistryNote(s2, note)
      end
      updates = updates + 2
    end
  end

  -- 4. If no one rested together yet, seed initial rapport for a pair of colleagues with a trait match
  if updates == 0 and #hospital.staff >= 2 and career_mod and type(career_mod.getRecord) == "function" then
    local unnoted = {}
    for i = 1, #hospital.staff do
      local s = hospital.staff[i]
      if s and s.profile and not s.fired and not s.dead then
        local rec = career_mod.getOrCreateRecord(s)
        if rec and not rec.chemistry_note then
          unnoted[#unnoted + 1] = s
        end
      end
    end
    if #unnoted >= 2 then
      local s1, s2 = unnoted[1], unnoted[2]
      local note = lookupPairNote(Traits.getTraitIds(s1), Traits.getTraitIds(s2))
      if note then
        career_mod.setChemistryNote(s1, note)
        career_mod.setChemistryNote(s2, note)
        updates = updates + 2
      end
    end
  end

  return updates
end

M.PAIR_NOTES = PAIR_NOTES
M.FALLBACK_NOTES = FALLBACK_NOTES

return M
