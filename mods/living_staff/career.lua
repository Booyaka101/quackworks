-- Living Staff: Class-Accurate Career Stats, Service Medals, Hall of Fame & Persistence
-- 100% strict.lua & persistance.lua compliant:
--   - Zero fields or closures ever attached to Staff, StaffProfile, World, Hospital, or GameUI.
--   - All career records stored in module-local tables & persisted via ModLoader.saveData.
--   - Automatic legacy trait migration strips invalid cross-class traits on old saves.

local Traits = ModLoader.requireModFile("living_staff", "traits.lua")

local MOD_ID = Traits.MOD_ID
local SAVE_FILE = "staff_data.lua"
local MAX_LEVELS_SAVED = 24
local MAX_SNAPSHOTS_SAVED = 40
local MAX_RECORDS_PER_LEVEL = 250
local MAX_TRAIT_CACHE_PER_LEVEL = 300

local M = {}

--------------------------------------------------------------------------------
-- Service Medal Tiers
--------------------------------------------------------------------------------

M.MEDALS = {
  {
    tier = 1,
    id = "rookie",
    name = "Rookie",
    short = "ROOKIE",
    min_score = 0,
    color_name = "white",
    accent = { red = 104, green = 112, blue = 136 },
  },
  {
    tier = 2,
    id = "bronze",
    name = "Bronze Cross",
    short = "BRONZE",
    min_score = 15,
    color_name = "bronze",
    accent = { red = 166, green = 108, blue = 58 },
  },
  {
    tier = 3,
    id = "silver",
    name = "Silver Cross",
    short = "SILVER",
    min_score = 45,
    color_name = "silver",
    accent = { red = 128, green = 148, blue = 176 },
  },
  {
    tier = 4,
    id = "gold",
    name = "Gold Cross",
    short = "GOLD",
    min_score = 100,
    color_name = "gold",
    accent = { red = 196, green = 156, blue = 38 },
  },
}

local CURE_MILESTONES = {
  [10] = true,
  [25] = true,
  [50] = true,
  [100] = true,
  [200] = true,
}

-- Class-authentic custom honorific nicknames (100% Font01V-safe ASCII)
M.HONORIFICS = {
  Doctor = { "Dr. Legend", "Chief", "Prodigy", "House Call" },
  Nurse = { "Matron", "Angel", "Head Nurse", "Florence" },
  Handyman = { "Fix-It", "Wrench King", "Mop Master", "Caretaker" },
  Receptionist = { "Gatekeeper", "Front Desk", "VIP Host", "Speed Dial" },
}

M.COMMENDATION_COST = 250

--------------------------------------------------------------------------------
-- Module-Local State
--------------------------------------------------------------------------------

local store = {
  version = 4,
  seq = 0,
  levels = {},    -- [level_key] = { seq, last_day_stamp, records = ..., trait_cache = ... }
  snapshots = {}, -- [level_key .. "@" .. date_stamp] = { seq, last_day_stamp, records = ..., trait_cache = ... }
}
local store_loaded = false

local current_level_key = nil
local current_records = {}     -- [profile_key] -> career record table
local current_trait_cache = {} -- [profile_key] -> { id1 [, id2] }
local last_day_stamp = 0       -- guards against double-counting days_served on same game day
local dirty = false

--------------------------------------------------------------------------------
-- Helpers & Scoring
--------------------------------------------------------------------------------

local function getWorldDateStamp(world)
  if not world then
    return 0
  end
  local d = nil
  if type(world.date) == "function" then
    local ok, res = pcall(world.date, world)
    if ok and type(res) == "table" then
      d = res
    end
  elseif type(world.date) == "table" then
    d = world.date
  end
  if not d then
    return 0
  end
  local y = (type(d.year) == "function" and d:year()) or d._year or 0
  local m = (type(d.monthOfYear) == "function" and d:monthOfYear()) or d._month or 0
  local day = (type(d.dayOfMonth) == "function" and d:dayOfMonth()) or d._day or 0
  y = math.max(0, math.floor(tonumber(y) or 0))
  m = math.max(0, math.floor(tonumber(m) or 0))
  day = math.max(0, math.floor(tonumber(day) or 0))
  if y == 0 and m == 0 and day == 0 then
    return 0
  end
  return y * 10000 + m * 100 + day
end

local function computeLevelKey(world)
  if not world or not world.map then
    return "default"
  end
  if world.map.level_number == "MAP EDITOR" then
    return nil
  end
  local lvl = Traits.unwrapStr(world.map.level_number, "custom")
  local name = Traits.unwrapStr(world.map.level_name, "")
  local raw = lvl .. "_" .. name
  raw = raw:gsub("[^%w_%-]", "_")
  if #raw > 64 then
    raw = raw:sub(1, 64)
  end
  if raw == "" or raw == "_" then
    raw = "default"
  end
  return raw
end

function M.computeScore(rec)
  if type(rec) ~= "table" then
    return 0
  end
  local cured = tonumber(rec.patients_cured) or 0
  local surg = tonumber(rec.surgeries) or 0
  local diag = tonumber(rec.diagnoses) or 0
  local res_pts = tonumber(rec.research_pts) or 0
  local taught = tonumber(rec.trainees_taught) or 0
  local rep = tonumber(rec.machines_repaired) or 0
  local clean = tonumber(rec.litter_cleaned) or 0
  local water = tonumber(rec.plants_watered) or 0
  local desk = tonumber(rec.patients_checked_in) or 0
  local vips = tonumber(rec.vips_greeted) or 0
  local days = tonumber(rec.days_served) or 0
  local comm = math.min(5, tonumber(rec.commendations) or 0)
  return cured * 2
    + surg * 3
    + diag * 1
    + math.floor(res_pts / 1000)
    + taught * 2
    + rep * 3
    + clean * 1
    + water * 1
    + desk * 1
    + vips * 5
    + comm * 5
    + math.floor(days / 30) * 2
end

function M.getMedalForScore(score)
  score = tonumber(score) or 0
  local best = M.MEDALS[1]
  for i = 1, #M.MEDALS do
    if score >= M.MEDALS[i].min_score then
      best = M.MEDALS[i]
    end
  end
  return best
end

function M.getNextMedal(medal)
  if not medal then
    return M.MEDALS[2]
  end
  return M.MEDALS[(medal.tier or 1) + 1]
end

function M.formatYearsServed(days_served)
  local days = math.max(0, math.floor(tonumber(days_served) or 0))
  if days < 30 then
    return string.format("%dd", days)
  elseif days < 365 then
    return string.format("%dm", math.floor(days / 30))
  else
    return string.format("%.1fy", days / 365)
  end
end

function M.formatResearchPts(pts)
  pts = math.max(0, math.floor(tonumber(pts) or 0))
  if pts >= 10000 then
    return string.format("%dk", math.floor(pts / 1000))
  elseif pts >= 1000 then
    return string.format("%.1fk", pts / 1000)
  end
  return tostring(pts)
end

--! Class-accurate compact stats string for Hall of Fame list column (<= 16 chars)
function M.formatCompactStats(rec)
  if type(rec) ~= "table" then
    return "0d"
  end
  local cls = Traits.normalizeClass(rec.class_name)
  if cls == "Doctor" then
    local cured = rec.patients_cured or 0
    local diag = rec.diagnoses or 0
    local surg = rec.surgeries or 0
    if surg > 0 then
      local c_lbl = (cured >= 100 or surg >= 100) and "cur" or "cured"
      return string.format("%d %s, %d surg", cured, c_lbl, surg)
    elseif (rec.research_pts or 0) >= 1000 and cured == 0 then
      return string.format("%s res, %d diag", M.formatResearchPts(rec.research_pts), diag)
    else
      local c_lbl = (cured >= 100 or diag >= 100) and "cur" or "cured"
      return string.format("%d %s, %d diag", cured, c_lbl, diag)
    end
  elseif cls == "Nurse" then
    local cured = rec.patients_cured or 0
    local diag = rec.diagnoses or 0
    local c_lbl = (cured >= 100 or diag >= 100) and "cur" or "cured"
    return string.format("%d %s, %d diag", cured, c_lbl, diag)
  elseif cls == "Handyman" then
    local chores = (rec.litter_cleaned or 0) + (rec.plants_watered or 0)
    return string.format("%d rep, %d clean", rec.machines_repaired or 0, chores)
  elseif cls == "Receptionist" then
    if (rec.vips_greeted or 0) > 0 then
      return string.format("%d desk, %d VIP", rec.patients_checked_in or 0, rec.vips_greeted or 0)
    end
    return string.format("%d check-ins", rec.patients_checked_in or 0)
  end
  return M.formatYearsServed(rec.days_served)
end

local function makeDefaultRecord(key, name, class_name, trait_ids)
  local traits_copy = {}
  if type(trait_ids) == "table" then
    for i = 1, #trait_ids do
      traits_copy[i] = trait_ids[i]
    end
  end
  return {
    key = key,
    name = tostring(name or "Unknown"),
    class_name = Traits.normalizeClass(class_name),
    traits = traits_copy,
    patients_cured = 0,
    surgeries = 0,
    diagnoses = 0,
    research_pts = 0,
    trainees_taught = 0,
    machines_repaired = 0,
    litter_cleaned = 0,
    plants_watered = 0,
    patients_checked_in = 0,
    vips_greeted = 0,
    days_served = 0,
    medal_tier = 1,
    fired = false,
    trained_by = nil,
    trained_by_academic = false,
    is_protege = false,
    commendations = 0,
    honorific = nil,
    chemistry_note = nil,
  }
end

local function sanitizeShortStr(val, max_len)
  if type(val) ~= "string" or val == "" then
    return nil
  end
  local s = val
  if ModLoader and type(ModLoader.sanitizeFont01V) == "function" then
    s = ModLoader.sanitizeFont01V(s)
  end
  if #s > max_len then
    s = s:sub(1, max_len)
  end
  return s ~= "" and s or nil
end

local function sanitizeRecord(key, raw)
  if type(raw) ~= "table" then
    return nil
  end
  local cls = Traits.normalizeClass(raw.class_name)
  -- Strictly sanitize & migrate legacy traits; re-roll deterministically if all legacy traits were invalid for cls
  local clean_traits = Traits.sanitizeTraitIds(raw.traits, cls) or Traits.rollTraitsDeterministic(cls, key)
  local rec = makeDefaultRecord(key, raw.name, cls, clean_traits)
  rec.patients_cured = math.max(0, math.floor(tonumber(raw.patients_cured) or 0))
  rec.surgeries = math.max(0, math.floor(tonumber(raw.surgeries) or 0))
  rec.diagnoses = math.max(0, math.floor(tonumber(raw.diagnoses) or 0))
  rec.research_pts = math.max(0, math.floor(tonumber(raw.research_pts) or 0))
  rec.trainees_taught = math.max(0, math.floor(tonumber(raw.trainees_taught) or 0))
  rec.machines_repaired = math.max(0, math.floor(tonumber(raw.machines_repaired) or 0))
  rec.litter_cleaned = math.max(0, math.floor(tonumber(raw.litter_cleaned) or 0))
  rec.plants_watered = math.max(0, math.floor(tonumber(raw.plants_watered) or 0))
  rec.patients_checked_in = math.max(0, math.floor(tonumber(raw.patients_checked_in) or 0))
  rec.vips_greeted = math.max(0, math.floor(tonumber(raw.vips_greeted) or 0))
  rec.days_served = math.max(0, math.floor(tonumber(raw.days_served) or 0))
  rec.fired = raw.fired == true
  rec.trained_by = sanitizeShortStr(raw.trained_by, 32)
  rec.trained_by_academic = raw.trained_by_academic == true
  rec.is_protege = (raw.is_protege == true) and (rec.trained_by ~= nil)
  rec.commendations = math.max(0, math.floor(tonumber(raw.commendations) or 0))
  rec.honorific = sanitizeShortStr(raw.honorific, 20)
  rec.chemistry_note = sanitizeShortStr(raw.chemistry_note, 48)
  local score = M.computeScore(rec)
  rec.medal_tier = math.max(1, math.min(4, math.floor(tonumber(raw.medal_tier) or M.getMedalForScore(score).tier)))
  return rec
end

local function cloneRecordForSave(rec)
  local traits_copy = {}
  if type(rec.traits) == "table" then
    for i = 1, #rec.traits do
      traits_copy[i] = rec.traits[i]
    end
  end
  return {
    name = rec.name,
    class_name = rec.class_name,
    traits = traits_copy,
    patients_cured = rec.patients_cured,
    surgeries = rec.surgeries,
    diagnoses = rec.diagnoses,
    research_pts = rec.research_pts,
    trainees_taught = rec.trainees_taught,
    machines_repaired = rec.machines_repaired,
    litter_cleaned = rec.litter_cleaned,
    plants_watered = rec.plants_watered,
    patients_checked_in = rec.patients_checked_in,
    vips_greeted = rec.vips_greeted,
    days_served = rec.days_served,
    medal_tier = rec.medal_tier,
    fired = rec.fired == true,
    trained_by = rec.trained_by,
    trained_by_academic = rec.trained_by_academic == true,
    is_protege = rec.is_protege == true,
    commendations = rec.commendations or 0,
    honorific = rec.honorific,
    chemistry_note = rec.chemistry_note,
  }
end

--------------------------------------------------------------------------------
-- Optional Visual Juice & Daily Quack Gazette Emission
--------------------------------------------------------------------------------

local function emitFloatingText(staff, text, color)
  if ModLoader and type(ModLoader.emit) == "function" and staff and text and text ~= "" then
    ModLoader.emit("floating_text", {
      entity = staff,
      text = text,
      color = color or "gold",
    })
  end
end

local function emitGazetteNews(headline, body)
  if ModLoader and type(ModLoader.emit) == "function" and headline and headline ~= "" then
    ModLoader.emit("gazette_news", {
      source = MOD_ID,
      category = "staff",
      headline = headline,
      body = body or headline,
    })
  end
end

--------------------------------------------------------------------------------
-- Disk Persistence via ModLoader.saveData / loadData
--------------------------------------------------------------------------------

function M.loadStoreFromDisk()
  if store_loaded then
    return store
  end
  store_loaded = true
  local loaded = ModLoader and ModLoader.loadData and ModLoader.loadData(MOD_ID, SAVE_FILE)
  if type(loaded) == "table" then
    store.version = tonumber(loaded.version) or 3
    store.seq = math.max(0, math.floor(tonumber(loaded.seq) or 0))
    if type(loaded.levels) == "table" then
      store.levels = loaded.levels
    else
      store.levels = {}
    end
    if type(loaded.snapshots) == "table" then
      store.snapshots = loaded.snapshots
    else
      store.snapshots = {}
    end
  end
  return store
end

local function pruneMapBySeq(map, max_entries)
  local keys = {}
  for k, v in pairs(map) do
    if type(v) == "table" then
      keys[#keys + 1] = { key = k, seq = tonumber(v.seq) or 0 }
    end
  end
  if #keys <= max_entries then
    return
  end
  table.sort(keys, function(a, b) return a.seq < b.seq end)
  local to_drop = #keys - max_entries
  for i = 1, to_drop do
    map[keys[i].key] = nil
  end
end

function M.saveToDisk(world)
  if not current_level_key then
    if world then
      current_level_key = computeLevelKey(world)
    end
  end
  if not current_level_key then
    return false
  end

  M.loadStoreFromDisk()

  if world then
    M.syncWorldStaff(world, false)
  end

  local rec_list = {}
  for k, rec in pairs(current_records) do
    rec_list[#rec_list + 1] = { key = k, rec = rec, score = M.computeScore(rec) }
  end
  table.sort(rec_list, function(a, b)
    if a.rec.fired ~= b.rec.fired then
      return not a.rec.fired
    end
    if a.score ~= b.score then
      return a.score > b.score
    end
    return a.key < b.key
  end)

  local saved_records = {}
  local limit = math.min(#rec_list, MAX_RECORDS_PER_LEVEL)
  for i = 1, limit do
    local entry = rec_list[i]
    saved_records[entry.key] = cloneRecordForSave(entry.rec)
  end

  local saved_traits = {}
  local tcount = 0
  for k, ids in pairs(current_trait_cache) do
    if type(k) == "string" and type(ids) == "table" and #ids > 0 then
      local copy = {}
      for i = 1, #ids do copy[i] = ids[i] end
      saved_traits[k] = copy
      tcount = tcount + 1
      if tcount >= MAX_TRAIT_CACHE_PER_LEVEL then
        break
      end
    end
  end

  store.version = 4
  store.seq = (store.seq or 0) + 1
  local snapshot = {
    seq = store.seq,
    last_day_stamp = last_day_stamp,
    records = saved_records,
    trait_cache = saved_traits,
  }
  store.levels[current_level_key] = snapshot
  local date_stamp = getWorldDateStamp(world)
  if date_stamp > 0 then
    store.snapshots[current_level_key .. "@" .. tostring(date_stamp)] = {
      seq = store.seq,
      last_day_stamp = last_day_stamp,
      records = saved_records,
      trait_cache = saved_traits,
    }
    pruneMapBySeq(store.snapshots, MAX_SNAPSHOTS_SAVED)
  end
  pruneMapBySeq(store.levels, MAX_LEVELS_SAVED)

  dirty = false
  if ModLoader and ModLoader.saveData then
    local ok, err = ModLoader.saveData(MOD_ID, store, SAVE_FILE)
    if not ok then
      ModLoader.log(MOD_ID, "Warning: failed saving staff_data.lua: " .. tostring(err))
      return false
    end
    return true
  end
  return false
end

--------------------------------------------------------------------------------
-- Record Lookup, Sync & Stat Updates
--------------------------------------------------------------------------------

function M.ensureProfileTraitsCached(staff_or_profile)
  local profile = Traits.getProfile(staff_or_profile)
  if not profile then
    return nil
  end
  local key = Traits.getProfileKey(profile)
  local ids = Traits.getTraitIds(profile)
  if key and #ids > 0 then
    current_trait_cache[key] = ids
  end
  return key, ids
end

function M.getOrCreateRecord(staff_or_profile)
  local profile = Traits.getProfile(staff_or_profile)
  if not profile then
    return nil
  end
  local key, ids = M.ensureProfileTraitsCached(profile)
  if not key then
    return nil
  end
  local rec = current_records[key]
  if not rec then
    rec = makeDefaultRecord(key, Traits.getFullName(profile), profile.humanoid_class, ids)
    current_records[key] = rec
    dirty = true
  else
    rec.name = Traits.getFullName(profile)
    rec.class_name = Traits.normalizeClass(profile.humanoid_class)
    if #ids > 0 then
      rec.traits = ids
    end
  end
  return rec
end

function M.getRecord(staff_or_profile)
  local key = Traits.getProfileKey(staff_or_profile)
  if not key then
    return nil
  end
  return current_records[key]
end

local function checkMedalPromotion(rec, staff)
  local score = M.computeScore(rec)
  local medal = M.getMedalForScore(score)
  if medal.tier > (rec.medal_tier or 1) then
    rec.medal_tier = medal.tier
    dirty = true
    if staff then
      emitFloatingText(staff, medal.name:upper() .. "!", medal.color_name)
    end
    if medal.id == "gold" then
      emitGazetteNews(
        rec.name:upper() .. " AWARDED THE GOLD CROSS!",
        string.format("%s (%s) reached legendary Gold Cross status with a career score of %d.", rec.name, rec.class_name, score)
      )
    end
    if ModLoader and ModLoader.log then
      ModLoader.log(MOD_ID, string.format("%s earned %s (score %d)", rec.name, medal.name, score))
    end
    return true, medal
  end
  return false, medal
end

function M.recordCure(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.patients_cured = (rec.patients_cured or 0) + 1
  rec.fired = false
  dirty = true
  local promoted = checkMedalPromotion(rec, staff)
  if not promoted and CURE_MILESTONES[rec.patients_cured] then
    emitFloatingText(staff, tostring(rec.patients_cured) .. " CURED!", "green")
  end
end

function M.recordSurgery(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.surgeries = (rec.surgeries or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordDiagnosis(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.diagnoses = (rec.diagnoses or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordResearchPoints(staff, pts)
  if not staff or type(pts) ~= "number" or pts <= 0 then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.research_pts = (rec.research_pts or 0) + math.floor(pts + 0.5)
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordTraineeSession(consultant)
  if not consultant then return end
  local rec = M.getOrCreateRecord(consultant)
  if not rec then return end
  rec.trainees_taught = (rec.trainees_taught or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, consultant)
end

--! Records a Mentor Apprenticeship when a Consultant teaches a trainee in Training Room.
--! Grants permanent +15% Protege Legacy bonus (diagnosis & cure confidence) + PRODIGY! event.
function M.recordMentorship(trainee, consultant)
  if not trainee or not consultant then return false end
  local rec = M.getOrCreateRecord(trainee)
  if not rec then return false end
  local mentor_name = Traits.getFullName(consultant)
  local was_protege = rec.is_protege == true
  rec.trained_by = mentor_name
  rec.trained_by_academic = Traits.hasTrait(consultant, "born_academic")
  rec.is_protege = true
  rec.fired = false
  dirty = true
  if not was_protege then
    emitFloatingText(trainee, "PRODIGY!", "gold")
    emitGazetteNews(
      "NEW PRODIGY TRAINED BY DR. " .. mentor_name:upper() .. "!",
      string.format("Dr. %s became a Protege under %s, gaining +15%% diagnosis & cure confidence.", rec.name, mentor_name)
    )
  end
  return true
end

function M.notifyProtegePromotion(doctor, new_rank)
  if not doctor then return end
  local rec = M.getRecord(doctor)
  if not rec or not rec.is_protege or not rec.trained_by then return end
  emitFloatingText(doctor, "PRODIGY!", "gold")
  emitGazetteNews(
    "PROTEGE " .. rec.name:upper() .. " PROMOTED TO " .. tostring(new_rank or "DOCTOR"):upper() .. "!",
    string.format("Trained under %s, %s graduated to %s with +15%% Protege confidence.", rec.trained_by, rec.name, tostring(new_rank or "Doctor"))
  )
end

function M.isProtege(staff_or_profile)
  local rec = M.getRecord(staff_or_profile)
  return rec ~= nil and rec.is_protege == true
end

function M.setChemistryNote(staff, note)
  if not staff or type(note) ~= "string" or note == "" then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.chemistry_note = sanitizeShortStr(note, 48)
  dirty = true
end

--! Cycles a staff member's custom persisted honorific nickname (None -> Title1 -> ... -> None).
function M.cycleHonorific(staff)
  if not staff or staff.fired or staff.dead or staff.going_home then return nil end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return nil end
  local cls = Traits.normalizeClass(rec.class_name)
  local list = M.HONORIFICS[cls] or M.HONORIFICS.Doctor
  local cur = rec.honorific
  if not cur then
    rec.honorific = list[1]
  else
    local next_val = nil
    for i = 1, #list do
      if list[i] == cur then
        next_val = list[i + 1] -- nil after last entry resets to None
        break
      end
    end
    rec.honorific = next_val
  end
  dirty = true
  return rec.honorific
end

--! Awards a $250 Gold Bonus & Commendation: boosts morale, logs commendation, emits floating text & gazette.
function M.awardCommendation(staff, hospital, ui)
  if not staff or staff.fired or staff.dead or staff.going_home then
    return false, "Staff unavailable"
  end
  hospital = hospital or staff.hospital
  if not hospital then
    return false, "No hospital"
  end
  if type(hospital.isPlayerHospital) == "function" and not hospital:isPlayerHospital() then
    return false, "Not your hospital"
  end
  local free_build = hospital.world and hospital.world.free_build_mode == true
  local cost = free_build and 0 or M.COMMENDATION_COST
  if cost > 0 and (hospital.balance or 0) < cost then
    return false, "Need $250 for Gold Bonus"
  end

  local rec = M.getOrCreateRecord(staff)
  if not rec then
    return false, "No career record"
  end

  if cost > 0 and type(hospital.spendMoney) == "function" then
    hospital:spendMoney(cost, "Staff Commendation: " .. rec.name)
  end
  if type(staff.changeAttribute) == "function"
      and (not staff.attributes or staff.attributes.happiness ~= nil) then
    staff:changeAttribute("happiness", 0.35)
  end
  rec.commendations = (rec.commendations or 0) + 1
  dirty = true

  if ui and type(ui.playSound) == "function" then
    ui:playSound("bonusal2.wav")
  end
  emitFloatingText(staff, "COMMENDED!", "gold")
  checkMedalPromotion(rec, staff)

  if rec.commendations == 1 or rec.commendations == 3 then
    emitGazetteNews(
      rec.name:upper() .. " EARNS HOSPITAL COMMENDATION!",
      string.format("Management awarded a $250 Gold Bonus to %s (%s) for outstanding service.", rec.name, rec.class_name)
    )
  end
  return true, rec.commendations
end

function M.getCurrentDayStamp(world)
  return getWorldDateStamp(world)
end

--! Returns the top career staff legend for Gazette / cross-mod queries.
function M.getTopLegend(hospital)
  local entries = M.getRosterEntries(hospital, "hall_of_fame")
  local top = entries[1]
  if not top then
    return nil
  end
  return {
    name = top.name,
    class_name = top.class_name,
    honorific = top.record and top.record.honorific or nil,
    medal_name = top.medal and top.medal.name or "Rookie",
    score = top.score or 0,
    summary = top.stats_summary or "",
  }
end

function M.recordRepair(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.machines_repaired = (rec.machines_repaired or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordLitterCleaned(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.litter_cleaned = (rec.litter_cleaned or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordPlantWatered(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.plants_watered = (rec.plants_watered or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordCheckIn(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.patients_checked_in = (rec.patients_checked_in or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordVipGreeted(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.vips_greeted = (rec.vips_greeted or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordDayServed(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.days_served = (rec.days_served or 0) + 1
  rec.fired = false
  dirty = true
  checkMedalPromotion(rec, staff)
end

function M.recordHospitalDayServed(hospital)
  if not hospital or type(hospital.staff) ~= "table" then
    return false
  end
  local stamp = getWorldDateStamp(hospital.world)
  if stamp > 0 then
    if stamp == last_day_stamp then
      return false
    end
    last_day_stamp = stamp
  end
  for i = 1, #hospital.staff do
    local s = hospital.staff[i]
    if s and not s.fired and not s.dead then
      M.recordDayServed(s)
    end
  end
  return true
end

function M.markFired(staff)
  if not staff then return end
  local rec = M.getOrCreateRecord(staff)
  if not rec then return end
  rec.fired = true
  dirty = true
end

function M.syncWorldStaff(world, mark_existing_wages)
  if not world then
    return
  end
  local hosp = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  if hosp and type(hosp.staff) == "table" then
    for _, staff in ipairs(hosp.staff) do
      if staff and staff.profile then
        if mark_existing_wages then
          Traits.markWageDiscountApplied(staff.profile)
        end
        local rec = M.getOrCreateRecord(staff)
        if rec then
          rec.fired = (staff.fired == true) or (staff.dead == true)
        end
      end
    end
  end
  if type(world.available_staff) == "table" then
    for _, pool in pairs(world.available_staff) do
      if type(pool) == "table" then
        for _, profile in ipairs(pool) do
          if profile then
            M.ensureProfileTraitsCached(profile)
            if mark_existing_wages then
              Traits.markWageDiscountApplied(profile)
            end
          end
        end
      end
    end
  end
end

--------------------------------------------------------------------------------
-- World Lifecycle Handlers
--------------------------------------------------------------------------------

function M.onWorldCreated(world)
  Traits.clearRuntimeCaches()
  Traits.clearSavedTraits()
  current_level_key = computeLevelKey(world)
  current_records = {}
  current_trait_cache = {}
  last_day_stamp = 0
  dirty = false
  if current_level_key then
    M.syncWorldStaff(world, false)
  end
end

function M.onWorldLoaded(world)
  Traits.clearRuntimeCaches()
  Traits.clearSavedTraits()
  store_loaded = false
  M.loadStoreFromDisk()

  current_level_key = computeLevelKey(world)
  current_records = {}
  current_trait_cache = {}
  last_day_stamp = 0
  dirty = false

  local date_stamp = getWorldDateStamp(world)
  local lvl_data = nil
  if current_level_key and date_stamp > 0 and type(store.snapshots) == "table" then
    lvl_data = store.snapshots[current_level_key .. "@" .. tostring(date_stamp)]
  end
  if not lvl_data and current_level_key and type(store.levels) == "table" then
    lvl_data = store.levels[current_level_key]
  end

  if type(lvl_data) == "table" then
    last_day_stamp = math.max(0, math.floor(tonumber(lvl_data.last_day_stamp) or 0))
    if type(lvl_data.trait_cache) == "table" then
      for k, ids in pairs(lvl_data.trait_cache) do
        if type(k) == "string" and type(ids) == "table" then
          -- setTraitsForKey infers class from profile_key prefix and strips invalid legacy traits!
          Traits.setTraitsForKey(k, ids)
          local cls_prefix = k:match("^([A-Za-z]+):")
          local clean = cls_prefix and Traits.sanitizeTraitIds(ids, cls_prefix) or nil
          if clean then
            current_trait_cache[k] = clean
          end
        end
      end
    end
    if type(lvl_data.records) == "table" then
      for k, raw in pairs(lvl_data.records) do
        if type(k) == "string" then
          local rec = sanitizeRecord(k, raw)
          if rec then
            current_records[k] = rec
            Traits.setTraitsForKey(k, rec.traits, rec.class_name)
            current_trait_cache[k] = rec.traits
          end
        end
      end
    end
  end

  if current_level_key then
    M.syncWorldStaff(world, true)
  end
end

function M.onWorldExited(world)
  if dirty and current_level_key then
    M.saveToDisk(world)
  end
  current_level_key = nil
  current_records = {}
  current_trait_cache = {}
  last_day_stamp = 0
  dirty = false
  Traits.clearRuntimeCaches()
end

--------------------------------------------------------------------------------
-- Roster & Hall of Fame Queries (for UIStaffHallOfFame)
--------------------------------------------------------------------------------

function M.isStaffAliveOnMap(staff, hospital)
  if type(staff) ~= "table" then
    return false
  end
  if staff.fired or staff.dead or staff.going_home then
    return false
  end
  if not staff.tile_x or not staff.tile_y then
    return false
  end
  if hospital and type(hospital.staff) == "table" then
    local found = false
    for i = 1, #hospital.staff do
      if hospital.staff[i] == staff then
        found = true
        break
      end
    end
    if not found then
      return false
    end
  end
  return true
end

local function buildEntry(key, rec, staff, is_active)
  local score = M.computeScore(rec)
  local medal = M.getMedalForScore(score)
  local trait_defs = {}
  if staff and staff.profile then
    trait_defs = Traits.getTraits(staff.profile)
  elseif type(rec.traits) == "table" then
    local cls = Traits.normalizeClass(rec.class_name)
    local clean_ids = Traits.sanitizeTraitIds(rec.traits, cls) or Traits.rollTraitsDeterministic(cls, key)
    for i = 1, #clean_ids do
      local def = Traits.TRAIT_BY_ID[clean_ids[i]]
      if def then
        trait_defs[#trait_defs + 1] = def
      end
    end
  end

  local t_names = {}
  local t_short = {}
  local t_effects = {}
  for i = 1, #trait_defs do
    t_names[#t_names + 1] = trait_defs[i].name
    t_short[#t_short + 1] = trait_defs[i].short_tag or trait_defs[i].name
    t_effects[#t_effects + 1] = trait_defs[i].name .. ": " .. trait_defs[i].short_effect
  end

  local cls = Traits.normalizeClass(rec.class_name)
  local years_str = M.formatYearsServed(rec.days_served)
  local tooltip = string.format(
    "%s (%s) - %s (Score %d) - %s - Service: %s",
    rec.name, cls, medal.name, score,
    #t_effects > 0 and table.concat(t_effects, "; ") or "No traits",
    years_str
  )

  return {
    key = key,
    staff = is_active and staff or nil,
    record = rec,
    name = rec.name,
    class_name = cls,
    short_class = Traits.getShortClassLabel(cls),
    traits = trait_defs,
    trait_names = #t_names > 0 and table.concat(t_names, ", ") or "None",
    trait_short = #t_short > 0 and table.concat(t_short, ", ") or "None",
    trait_effects = #t_effects > 0 and table.concat(t_effects, " - ") or "No traits",
    compact_effects = Traits.formatCompactEffects(trait_defs),
    medal = medal,
    score = score,
    years_str = years_str,
    stats_summary = M.formatCompactStats(rec),
    tooltip = tooltip,
    is_active = is_active == true,
    rank = nil,
  }
end

function M.getRosterEntries(hospital, tab)
  local active_list = {}
  if hospital and type(hospital.staff) == "table" then
    for _, staff in ipairs(hospital.staff) do
      if staff and staff.profile and not staff.fired and not staff.dead then
        local rec = M.getOrCreateRecord(staff)
        if rec then
          rec.fired = false
          active_list[#active_list + 1] = { key = rec.key, rec = rec, staff = staff }
        end
      end
    end
  end

  local entries = {}
  if tab == "hall_of_fame" then
    local seen = {}
    for _, item in ipairs(active_list) do
      seen[item.key] = true
      entries[#entries + 1] = buildEntry(item.key, item.rec, item.staff, true)
    end
    for k, rec in pairs(current_records) do
      if not seen[k] and M.computeScore(rec) > 0 then
        entries[#entries + 1] = buildEntry(k, rec, nil, false)
      end
    end
    table.sort(entries, function(a, b)
      if a.score ~= b.score then return a.score > b.score end
      local ac = (a.record.patients_cured or 0) + (a.record.surgeries or 0) + (a.record.machines_repaired or 0)
      local bc = (b.record.patients_cured or 0) + (b.record.surgeries or 0) + (b.record.machines_repaired or 0)
      if ac ~= bc then return ac > bc end
      if a.is_active ~= b.is_active then return a.is_active end
      return a.name < b.name
    end)
    for i = 1, #entries do
      entries[i].rank = i
    end
  else
    for _, item in ipairs(active_list) do
      local cls = Traits.normalizeClass(item.rec.class_name)
      if tab == "all" or tab == cls then
        entries[#entries + 1] = buildEntry(item.key, item.rec, item.staff, true)
      end
    end
    table.sort(entries, function(a, b)
      if a.score ~= b.score then return a.score > b.score end
      return a.name < b.name
    end)
  end

  return entries
end

function M.getSummaryCounts(hospital)
  local counts = {
    total = 0,
    gold = 0,
    silver = 0,
    bronze = 0,
    rookie = 0,
    top_name = nil,
    top_score = -1,
  }
  if not hospital or type(hospital.staff) ~= "table" then
    return counts
  end
  for _, staff in ipairs(hospital.staff) do
    if staff and staff.profile and not staff.fired and not staff.dead then
      local rec = M.getOrCreateRecord(staff)
      if rec then
        counts.total = counts.total + 1
        local score = M.computeScore(rec)
        local medal = M.getMedalForScore(score)
        counts[medal.id] = (counts[medal.id] or 0) + 1
        if score > counts.top_score then
          counts.top_score = score
          counts.top_name = rec.name
        end
      end
    end
  end
  return counts
end

return M
