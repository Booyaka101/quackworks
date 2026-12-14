-- Chief Surgeon RPG: Core Engine, Hero Avatar, Skill Tree, Abilities & Persistence
-- 100% strict.lua and persistance.lua compliant:
--   - Zero custom fields or closures ever stored on Staff, StaffProfile, World, Hospital, or GameUI.
--   - All runtime state kept in module-local tables and persisted to ModData/mode_chief_rpg/chief_rpg.lua.

local MOD_ID = "mode_chief_rpg"
local MODE_ID = "chief_rpg"
local SAVE_FILE = "chief_rpg.lua"
local MAX_SNAPSHOTS = 40
local MAX_LEVEL = 20

local M = {}

M.RANKS = {
  { min_level = 1,  name = "Intern" },
  { min_level = 4,  name = "Resident" },
  { min_level = 8,  name = "Attending" },
  { min_level = 12, name = "Chief Surgeon" },
  { min_level = 17, name = "Medical Legend" },
}

M.PASSIVES = {
  {
    id = "sharp_insight",
    branch = "diagnostician",
    name = "Sharp Insight",
    max_rank = 3,
    per_rank_pct = 15,
    summary = "+15% Chief Diag per Rank",
    desc = "Boosts Chief diagnosis certainty by +15%, +30%, or +45%.",
  },
  {
    id = "golden_scalpel",
    branch = "surgeon",
    name = "Golden Scalpel",
    max_rank = 3,
    per_rank_pct = 15,
    summary = "+15% Cure & +20% Cash",
    desc = "Boosts Chief cure chance by +15%, +30%, or +45% and adds +20% cure cash.",
  },
  {
    id = "iron_endurance",
    branch = "surgeon",
    name = "Iron Endurance",
    max_rank = 2,
    per_rank_pct = 30,
    summary = "-30% Fatigue per Rank",
    desc = "Reduces Chief fatigue accumulation by 30% at Rank 1 or 60% at Rank 2.",
  },
  {
    id = "mentor_aura",
    branch = "commander",
    name = "Mentor Aura",
    max_rank = 3,
    ranks = { 15, 25, 35 },
    summary = "+15-35% Doc Spd & Train",
    desc = "Grants +15%, +25%, or +35% speed and teaching boost to hospital doctors.",
  },
}

M.PASSIVE_BY_ID = {}
for _, p in ipairs(M.PASSIVES) do
  M.PASSIVE_BY_ID[p.id] = p
end

M.ABILITIES = {
  {
    id = "miracle_diagnosis",
    branch = "diagnostician",
    name = "Miracle Diagnosis",
    cooldown = 25,
    duration = 12,
    short_desc = "12d: 100% Diag on spot",
    desc = "For 12 days, every patient the Chief examines hits 100% diagnosis certainty.",
  },
  {
    id = "shift_24h",
    branch = "surgeon",
    name = "24-Hour Shift",
    cooldown = 30,
    duration = 15,
    short_desc = "0% Fat +50% Spd 15d",
    desc = "Resets Chief fatigue to 0% immediately and grants +50% Chief speed for 15 days.",
  },
  {
    id = "field_rescue",
    branch = "commander",
    name = "Field Rescue",
    cooldown = 25,
    duration = 0,
    short_desc = "Pts +35%HP +20%Happy",
    desc = "Restores +35% HP and +20% happiness to every waiting patient in the hospital.",
  },
}

M.ABILITY_BY_ID = {}
for _, a in ipairs(M.ABILITIES) do
  M.ABILITY_BY_ID[a.id] = a
end

-- Persistent snapshot store loaded from ModData/mode_chief_rpg/chief_rpg.lua
local store = {
  snapshot_seq = 0,
  snapshots = {},
}
local store_loaded = false

-- Active runtime state (nil when Chief RPG mode is not active)
local state = nil
local chief_staff = nil
local current_level_key = nil
local follow_camera = false
local hooks_installed = false

-- Transient accumulators (never serialized into savegames)
local speed_accumulators = setmetatable({}, { __mode = "k" })
local speed_extra_tick_guard = false
local mentor_training_depth = 0
local last_teach_xp_day = nil
local last_research_xp_day = nil

local ui_callbacks = {
  onStateChanged = nil,
  onOpenPanel = nil,
  onClosePanel = nil,
}

function M.setUICallbacks(cbs)
  if type(cbs) == "table" then
    ui_callbacks.onStateChanged = cbs.onStateChanged
    ui_callbacks.onOpenPanel = cbs.onOpenPanel
    ui_callbacks.onClosePanel = cbs.onClosePanel
  end
end

local function isModeActive()
  return ModLoader and ModLoader.isGameModeActive and ModLoader.isGameModeActive(MODE_ID)
end

local function sanitizeAscii(val, fallback)
  local s = ModLoader.sanitizeFont01V(val or fallback or "")
  s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then
    return fallback or ""
  end
  return s
end

function M.getRankForLevel(level)
  local lv = math.max(1, math.floor(tonumber(level) or 1))
  local rank_name = M.RANKS[1].name
  for _, r in ipairs(M.RANKS) do
    if lv >= r.min_level then
      rank_name = r.name
    end
  end
  return rank_name
end

function M.getXpNeeded(level)
  local lv = math.max(1, math.floor(tonumber(level) or 1))
  return lv * 100
end

local function makeDefaultState()
  return {
    level = 1,
    xp = 0,
    total_xp = 0,
    skill_points = 0,
    rank = M.getRankForLevel(1),
    hero_initial = "Dr",
    hero_name = "Chief",
    hero_full_name = "Dr. Chief",
    hero_seed = 975310,
    hero_sex = "M",
    skills = {
      sharp_insight = 0,
      golden_scalpel = 0,
      iron_endurance = 0,
      mentor_aura = 0,
    },
    cooldowns = {
      miracle_diagnosis = 0,
      shift_24h = 0,
      field_rescue = 0,
    },
    active_timers = {
      miracle_diagnosis = 0,
      shift_24h = 0,
    },
    stats = {
      diagnosed = 0,
      cured = 0,
      surgeries = 0,
      researched_days = 0,
      taught_days = 0,
      rescued = 0,
      bonus_cash = 0,
    },
  }
end

local function sanitizeState(raw)
  local s = makeDefaultState()
  if type(raw) ~= "table" then
    return s
  end
  s.level = math.max(1, math.min(MAX_LEVEL, math.floor(tonumber(raw.level) or 1)))
  s.xp = math.max(0, math.floor(tonumber(raw.xp) or 0))
  s.total_xp = math.max(0, math.floor(tonumber(raw.total_xp) or 0))
  s.skill_points = math.max(0, math.floor(tonumber(raw.skill_points) or 0))
  s.rank = M.getRankForLevel(s.level)

  if type(raw.hero_initial) == "string" and raw.hero_initial ~= "" then
    s.hero_initial = sanitizeAscii(raw.hero_initial, "Dr")
  end
  if type(raw.hero_name) == "string" and raw.hero_name ~= "" then
    s.hero_name = sanitizeAscii(raw.hero_name, "Chief")
  end
  if type(raw.hero_full_name) == "string" and raw.hero_full_name ~= "" then
    s.hero_full_name = sanitizeAscii(raw.hero_full_name, s.hero_initial .. ". " .. s.hero_name)
  else
    s.hero_full_name = s.hero_initial .. ". " .. s.hero_name
  end
  if type(raw.hero_seed) == "number" then
    s.hero_seed = math.floor(raw.hero_seed)
  end
  if raw.hero_sex == "F" or raw.hero_sex == "M" then
    s.hero_sex = raw.hero_sex
  end

  if type(raw.skills) == "table" then
    for id, spec in pairs(M.PASSIVE_BY_ID) do
      local r = math.floor(tonumber(raw.skills[id]) or 0)
      s.skills[id] = math.max(0, math.min(spec.max_rank, r))
    end
  end
  if type(raw.cooldowns) == "table" then
    for id, _ in pairs(s.cooldowns) do
      s.cooldowns[id] = math.max(0, math.floor(tonumber(raw.cooldowns[id]) or 0))
    end
  end
  if type(raw.active_timers) == "table" then
    for id, _ in pairs(s.active_timers) do
      s.active_timers[id] = math.max(0, math.floor(tonumber(raw.active_timers[id]) or 0))
    end
  end
  if type(raw.stats) == "table" then
    for k, _ in pairs(s.stats) do
      s.stats[k] = math.max(0, math.floor(tonumber(raw.stats[k]) or 0))
    end
  end
  return s
end

local function cloneStateForSave(s, seq)
  local skills = {}
  for k, v in pairs(s.skills) do skills[k] = v end
  local cooldowns = {}
  for k, v in pairs(s.cooldowns) do cooldowns[k] = v end
  local active_timers = {}
  for k, v in pairs(s.active_timers) do active_timers[k] = v end
  local stats = {}
  for k, v in pairs(s.stats) do stats[k] = v end
  return {
    seq = seq,
    level = s.level,
    xp = s.xp,
    total_xp = s.total_xp,
    skill_points = s.skill_points,
    rank = s.rank,
    hero_initial = s.hero_initial,
    hero_name = s.hero_name,
    hero_full_name = s.hero_full_name,
    hero_seed = s.hero_seed,
    hero_sex = s.hero_sex,
    skills = skills,
    cooldowns = cooldowns,
    active_timers = active_timers,
    stats = stats,
  }
end

local function computeLevelKey(world)
  if not world or not world.map then return nil end
  if world.map.level_number == "MAP EDITOR" then return nil end
  local level_part = tostring(world.map.level_filename or world.map.level_number or "unknown")
  local hosp = world.hospitals and world.hospitals[1]
  local hname = (hosp and ModLoader.unwrapString(hosp.name, "")) or ""
  return level_part .. "|" .. hname
end

local function getWorldDateTuple(world)
  local y, m, d = 0, 0, 0
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w then return y, m, d end
  if type(w.date) == "function" then
    local ok, dt = pcall(w.date, w)
    if ok and type(dt) == "table" then
      y = tonumber(dt._year or (dt.year and dt:year())) or 0
      m = tonumber(dt._month or (dt.monthOfYear and dt:monthOfYear())) or 0
      d = tonumber(dt._day or (dt.dayOfMonth and dt:dayOfMonth())) or 0
      return y, m, d
    end
  end
  if type(w.game_date) == "table" then
    local gd = w.game_date
    y = tonumber(gd._year) or 0
    m = tonumber(gd._month) or 0
    d = tonumber(gd._day) or 0
  end
  return y, m, d
end

local function computeLegacySnapshotKey(world, level_key)
  local lk = level_key or computeLevelKey(world)
  if not lk then return nil end
  local y, m, d = getWorldDateTuple(world)
  return string.format("%s@%d:%d:%d", lk, y, m, d)
end

local function computeSnapshotKey(world, level_key)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and ModLoader and type(ModLoader.getWorldSnapshotKey) == "function" then
    return ModLoader.getWorldSnapshotKey(w)
  end
  return computeLegacySnapshotKey(w, level_key)
end

local function getDayStamp(world)
  local y, m, d = getWorldDateTuple(world)
  return string.format("%d:%d:%d", y, m, d)
end

local function loadStore()
  if store_loaded then return end
  store_loaded = true
  local loaded = ModLoader.loadData(MOD_ID, SAVE_FILE)
  if type(loaded) == "table" then
    store.snapshot_seq = math.max(0, math.floor(tonumber(loaded.snapshot_seq) or 0))
    if type(loaded.snapshots) == "table" then
      store.snapshots = loaded.snapshots
    end
  end
end

local function pruneSnapshots()
  local entries = {}
  for k, v in pairs(store.snapshots) do
    entries[#entries + 1] = { key = k, seq = (type(v) == "table" and tonumber(v.seq)) or 0 }
  end
  if #entries <= MAX_SNAPSHOTS then return end
  table.sort(entries, function(a, b) return a.seq < b.seq end)
  for i = 1, #entries - MAX_SNAPSHOTS do
    store.snapshots[entries[i].key] = nil
  end
end

function M.saveSnapshot(world)
  if not state or not isModeActive() then return end
  loadStore()
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local lk = current_level_key or computeLevelKey(w)
  if not lk then return end
  local snap_key = computeSnapshotKey(w, lk)
  if not snap_key then return end
  store.snapshot_seq = store.snapshot_seq + 1
  store.snapshots[snap_key] = cloneStateForSave(state, store.snapshot_seq)
  pruneSnapshots()
  local ok, err = ModLoader.saveData(MOD_ID, store, SAVE_FILE)
  if not ok then
    ModLoader.log(MOD_ID, "Warning: failed to save snapshot: " .. tostring(err))
  end
end

local function notifyUIChange()
  if ui_callbacks.onStateChanged then
    pcall(ui_callbacks.onStateChanged)
  end
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
end

local function emitFloating(text, color, entity, screen)
  if ModLoader and ModLoader.emit then
    ModLoader.emit("floating_text", {
      text = text,
      color = color or "gold",
      entity = entity,
      screen = screen,
      category = "cross_mod",
      force = true,
    })
  end
end

local function emitGazette(headline, body)
  if ModLoader and ModLoader.emit then
    ModLoader.emit("gazette_news", {
      source = MOD_ID,
      category = "STAFF",
      tag = "STAFF",
      headline = headline,
      body = body,
      is_major = true,
    })
  end
end

function M.getState()
  if not state then
    state = makeDefaultState()
  end
  return state
end

function M.isChiefAlive(staff)
  if not staff or staff.fired or staff.dead then
    return false
  end
  if staff.tile_x == nil or staff.tile_y == nil then
    return false
  end
  return true
end

-- Locate existing Chief Doctor inside hospital.staff using persisted identity (zero custom fields!)
local function findChiefInHospital(hospital)
  if not hospital or not hospital.staff or not state then return nil end
  local DoctorClass = rawget(_G, "Doctor")
  local by_seed = nil
  local by_full_name = nil
  for _, st in ipairs(hospital.staff) do
    if st and not st.fired and not st.dead and st.profile and (not DoctorClass or class.is(st, DoctorClass)) then
      local prof = st.profile
      if state.hero_seed and prof.name_seed == state.hero_seed and prof.name == state.hero_name then
        return st
      end
      if not by_seed and state.hero_seed and prof.name_seed == state.hero_seed then
        by_seed = st
      end
      local full = prof.getFullName and prof:getFullName() or (tostring(prof.initial) .. ". " .. tostring(prof.name))
      if not by_full_name and state.hero_full_name and full == state.hero_full_name then
        by_full_name = st
      end
    end
  end
  return by_seed or by_full_name
end

-- Guarantee a valid passable corridor tile near hospital entrance / camera start
local function findHospitalEntranceTile(world, hospital)
  local th = world and world.map and world.map.th
  if not th then return nil, nil end
  local mw, mh = th:size()
  local player_idx = (hospital.getPlayerIndex and hospital:getPlayerIndex()) or 1
  local cx, cy = th:getCameraTile(player_idx)
  cx = math.max(1, math.min(mw, math.floor(tonumber(cx) or math.floor(mw / 2))))
  cy = math.max(1, math.min(mh, math.floor(tonumber(cy) or math.floor(mh / 2))))

  local flags = {}
  local function isGoodTile(x, y, require_corridor)
    if x < 1 or y < 1 or x > mw or y > mh then return false end
    if not hospital:isInHospital(x, y) then return false end
    th:getCellFlags(x, y, flags)
    if not flags.passable then return false end
    if require_corridor and flags.roomId ~= 0 then return false end
    return true
  end

  local function searchRings(ax, ay, max_r, require_corridor)
    for r = 0, max_r do
      for dx = -r, r do
        for dy = -r, r do
          if math.abs(dx) == r or math.abs(dy) == r then
            local tx, ty = ax + dx, ay + dy
            if isGoodTile(tx, ty, require_corridor) then
              return tx, ty
            end
          end
        end
      end
    end
    return nil, nil
  end

  -- 1. Try around hospital camera/entrance tile (corridor first, then any passable hospital tile)
  local tx, ty = searchRings(cx, cy, 14, true)
  if tx then return tx, ty end
  tx, ty = searchRings(cx, cy, 14, false)
  if tx then return tx, ty end

  -- 2. Try near existing reception desk or staff member
  if hospital.getReceptionDesks then
    local desks = hospital:getReceptionDesks(false)
    if desks and desks[1] and desks[1].tile_x then
      tx, ty = searchRings(desks[1].tile_x, desks[1].tile_y, 8, true)
      if tx then return tx, ty end
    end
  end
  if hospital.staff then
    for _, st in ipairs(hospital.staff) do
      if st and st.tile_x and st.tile_y then
        tx, ty = searchRings(st.tile_x, st.tile_y, 6, true)
        if tx then return tx, ty end
      end
    end
  end

  -- 3. Full-map fallback scan for any passable corridor tile inside hospital
  for y = 1, mh do
    for x = 1, mw do
      if isGoodTile(x, y, true) then
        return x, y
      end
    end
  end
  for y = 1, mh do
    for x = 1, mw do
      if isGoodTile(x, y, false) then
        return x, y
      end
    end
  end
  return cx, cy
end

local function syncChiefProfileToLevel()
  if not state or not M.isChiefAlive(chief_staff) or not chief_staff.profile then return end
  local prof = chief_staff.profile
  local target_skill = math.min(1.0, 0.72 + (state.level - 1) * 0.015)
  if (prof.skill or 0) < target_skill then
    prof.skill = target_skill
    if prof.parseSkillLevel then
      prof:parseSkillLevel()
    end
  end
  prof.is_consultant = 1
  prof.is_surgeon = 1
  prof.is_researcher = 1
  prof.is_psychiatrist = 1
  if chief_staff.updateStaffTitle then
    chief_staff:updateStaffTitle()
  end
  if chief_staff.updateDynamicInfo then
    chief_staff:updateDynamicInfo()
  end
end

local function spawnChiefDoctor(world, hospital)
  if not world or not hospital then return nil end
  local app = world.app or rawget(_G, "TheApp")
  local raw_player_name = (app and app.config and app.config.player_name)
    or (hospital.name)
    or "Chief"
  local clean_name = sanitizeAscii(raw_player_name, "Chief")
  if #clean_name > 18 then
    clean_name = clean_name:sub(1, 18)
  end

  local StaffProfileClass = rawget(_G, "StaffProfile")
  if not StaffProfileClass then return nil end

  local profile = StaffProfileClass(world, "Doctor", _S.staff_class["doctor"])
  local start_skill = math.min(1.0, 0.72 + ((state and state.level or 1) - 1) * 0.015)
  profile:initDoctor(1, 1, 1, nil, 1, start_skill)
  profile.initial = "Dr"
  profile.name = clean_name
  if state and state.hero_seed then
    profile.name_seed = state.hero_seed
  end
  profile.desc = "Hero Chief Surgeon leading hospital care in Chief RPG mode."

  local tx, ty = findHospitalEntranceTile(world, hospital)
  if not tx or not ty then
    return nil
  end

  local staff = world:newEntity("Doctor", 2, 2)
  staff:setProfile(profile)
  staff:setTile(tx, ty)
  staff:setHospital(hospital)
  hospital:addStaff(staff)
  staff:onPlaceInCorridor()

  if state then
    state.hero_initial = profile.initial
    state.hero_name = profile.name
    state.hero_full_name = profile:getFullName()
    state.hero_seed = profile.name_seed
  end
  return staff
end

-- Designate an existing senior doctor if spawning isn't desired/possible, or spawn a fresh hero
function M.ensureChiefDoctor(world, hospital, allow_rebind_existing)
  if not isModeActive() then return nil end
  local app = rawget(_G, "TheApp")
  local w = world or (app and app.world)
  local h = hospital or (w and w.getLocalPlayerHospital and w:getLocalPlayerHospital())
  if not w or not h then return nil end
  if not state then
    state = makeDefaultState()
  end

  if M.isChiefAlive(chief_staff) and chief_staff.hospital == h then
    return chief_staff
  end

  local found = findChiefInHospital(h)
  if found then
    chief_staff = found
    if found.profile then
      state.hero_initial = found.profile.initial or state.hero_initial
      state.hero_name = found.profile.name or state.hero_name
      state.hero_full_name = found.profile:getFullName()
      state.hero_seed = found.profile.name_seed or state.hero_seed
    end
    syncChiefProfileToLevel()
    return chief_staff
  end

  -- Try spawning physical Chief Doctor at the hospital entrance
  local spawned = spawnChiefDoctor(w, h)
  if spawned then
    chief_staff = spawned
    syncChiefProfileToLevel()
    return chief_staff
  end

  -- Fallback: designate highest-skill existing Doctor
  if allow_rebind_existing ~= false and h.staff then
    local DoctorClass = rawget(_G, "Doctor")
    local best = nil
    local best_skill = -1
    for _, st in ipairs(h.staff) do
      if M.isChiefAlive(st) and st.profile and (not DoctorClass or class.is(st, DoctorClass)) then
        if (st.profile.skill or 0) > best_skill then
          best = st
          best_skill = st.profile.skill or 0
        end
      end
    end
    if best then
      chief_staff = best
      state.hero_initial = best.profile.initial or "Dr"
      state.hero_name = best.profile.name or "Chief"
      state.hero_full_name = best.profile:getFullName()
      state.hero_seed = best.profile.name_seed or state.hero_seed
      syncChiefProfileToLevel()
      return chief_staff
    end
  end
  return nil
end

function M.getChief()
  if not isModeActive() then return nil end
  if M.isChiefAlive(chief_staff) then
    return chief_staff
  end
  return M.ensureChiefDoctor(nil, nil, true)
end

function M.isChief(staff)
  if not staff or not isModeActive() then return false end
  if chief_staff and staff == chief_staff then
    return true
  end
  if state and staff.profile then
    if state.hero_seed and staff.profile.name_seed == state.hero_seed and staff.profile.name == state.hero_name then
      chief_staff = staff
      return true
    end
  end
  return false
end

function M.isFollowCamera()
  return follow_camera == true
end

function M.setFollowCamera(enabled)
  follow_camera = (enabled == true)
  if follow_camera then
    M.jumpToChief(rawget(_G, "TheApp") and TheApp.ui)
  end
  notifyUIChange()
  return follow_camera
end

function M.jumpToChief(ui)
  local app = rawget(_G, "TheApp")
  local target_ui = ui or (app and app.ui)
  local chief = M.getChief()
  if not target_ui or not chief or not M.isChiefAlive(chief) then
    return false
  end
  local map = target_ui.app and target_ui.app.map
  if map and map.WorldToScreen and target_ui.scrollMapTo then
    local sx, sy = map:WorldToScreen(chief.tile_x, chief.tile_y)
    local px, py = 0, 0
    if chief.th and chief.th.getPosition then
      local ok, rx, ry = pcall(chief.th.getPosition, chief.th)
      if ok and type(rx) == "number" and type(ry) == "number" then
        px, py = rx, ry
      end
    end
    target_ui:scrollMapTo(sx + px, sy + py)
    return true
  end
  return false
end

function M.grantXP(amount, reason)
  if not isModeActive() then return false end
  if not state then state = makeDefaultState() end
  local gain = math.floor(tonumber(amount) or 0)
  if gain <= 0 then return false end

  state.total_xp = state.total_xp + gain
  local chief = M.getChief()
  local leveled_up = false

  if state.level < MAX_LEVEL then
    state.xp = state.xp + gain
    while state.level < MAX_LEVEL do
      local needed = M.getXpNeeded(state.level)
      if state.xp >= needed then
        state.xp = state.xp - needed
        state.level = state.level + 1
        state.skill_points = state.skill_points + 1
        state.rank = M.getRankForLevel(state.level)
        leveled_up = true
      else
        break
      end
    end
    if state.level >= MAX_LEVEL then
      state.xp = 0
    end
  end

  if leveled_up then
    syncChiefProfileToLevel()
    local hero_title = state.hero_full_name or "Chief Surgeon"
    emitFloating("LEVEL UP! Lv " .. tostring(state.level), "gold", chief, chief == nil)
    local app = rawget(_G, "TheApp")
    if app and app.ui then
      if app.ui.playSound then
        pcall(app.ui.playSound, app.ui, "bonusal2.wav")
      end
      ModLoader.notify(app.ui, string.format(
        "%s reached Level %d (%s)! +1 Skill Point earned.",
        hero_title, state.level, state.rank
      ))
    end
    emitGazette(
      string.format("%s PROMOTED TO LV %d (%s)!", hero_title:upper(), state.level, state.rank:upper()),
      string.format("%s gained +1 Skill Point in Chief Surgeon RPG mode.", hero_title)
    )
  elseif chief then
    local label = reason and string.format("+%d XP (%s)", gain, reason) or string.format("+%d XP", gain)
    emitFloating(label, "cyan", chief, false)
  end

  notifyUIChange()
  return true
end

function M.getSkillRank(skill_id)
  if not isModeActive() or not state or not state.skills then
    return 0
  end
  return state.skills[skill_id] or 0
end

function M.upgradeSkill(skill_id)
  if not isModeActive() or not state then return false, "Mode inactive" end
  local spec = M.PASSIVE_BY_ID[skill_id]
  if not spec then return false, "Unknown skill" end
  local cur = state.skills[skill_id] or 0
  if cur >= spec.max_rank then
    return false, "Already maxed"
  end
  if (state.skill_points or 0) <= 0 then
    return false, "No skill points"
  end
  state.skill_points = state.skill_points - 1
  state.skills[skill_id] = cur + 1
  local chief = M.getChief()
  if chief and chief.updateSpeed then
    chief:updateSpeed()
  end
  emitFloating(spec.name .. " R" .. tostring(cur + 1) .. "!", "purple", chief, chief == nil)
  notifyUIChange()
  return true
end

function M.castAbility(ability_id, ui)
  if not isModeActive() or not state then return false, "Mode inactive" end
  local spec = M.ABILITY_BY_ID[ability_id]
  if not spec then return false, "Unknown ability" end
  local cd = state.cooldowns[ability_id] or 0
  if cd > 0 then
    return false, "On cooldown (" .. tostring(cd) .. "d)"
  end

  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hospital = (ui and ui.hospital) or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
  local chief = M.getChief()
  if not world or not hospital then
    return false, "No active hospital"
  end

  state.cooldowns[ability_id] = spec.cooldown

  if ability_id == "miracle_diagnosis" then
    state.active_timers.miracle_diagnosis = spec.duration
    emitFloating("MIRACLE DIAGNOSIS!", "cyan", chief, chief == nil)
    ModLoader.notify(ui or (app and app.ui), "Miracle Diagnosis active for 12 days! Chief exams hit 100% certainty.")
  elseif ability_id == "shift_24h" then
    state.active_timers.shift_24h = spec.duration
    if M.isChiefAlive(chief) then
      if chief.wake then
        chief:wake(1.0)
      else
        chief:setAttribute("fatigue", 0)
      end
      chief:setMood("tired", "deactivate")
      if chief.setCrazy then
        chief:setCrazy(false)
      end
      chief.staffroom_needed = nil
      if chief.updateSpeed then
        chief:updateSpeed()
      end
      if chief.updateDynamicInfo then
        chief:updateDynamicInfo()
      end
    end
    emitFloating("24-HOUR SHIFT!", "gold", chief, chief == nil)
    ModLoader.notify(ui or (app and app.ui), "24-Hour Shift! Chief fatigue reset to 0% and +50% speed for 15 days.")
  elseif ability_id == "field_rescue" then
    local healed_count = 0
    if hospital.patients then
      for _, p in ipairs(hospital.patients) do
        if p and not p.dead and not p.going_home and not p.going_to_die and not p.cured then
          p:changeAttribute("health", 0.35)
          p:changeAttribute("happiness", 0.20)
          if p.updateDynamicInfo then
            p:updateDynamicInfo()
          end
          healed_count = healed_count + 1
        end
      end
    end
    state.stats.rescued = (state.stats.rescued or 0) + healed_count
    emitFloating("FIELD RESCUE!", "green", chief, chief == nil)
    ModLoader.notify(ui or (app and app.ui), string.format(
      "FIELD RESCUE! Restored +35%% HP and +20%% happiness to %d waiting patient(s).", healed_count
    ))
  end

  if app and app.ui and app.ui.playSound then
    pcall(app.ui.playSound, app.ui, "selectx.wav")
  end
  notifyUIChange()
  return true
end

function M.getMentorAuraBonusPct()
  local r = M.getSkillRank("mentor_aura")
  if r <= 0 then return 0 end
  local tbl = M.PASSIVE_BY_ID.mentor_aura.ranks
  return tbl[r] or 0
end

local function tickCooldownsAndTimers(world)
  if not isModeActive() or not state then return end
  for id, val in pairs(state.cooldowns) do
    if val > 0 then
      state.cooldowns[id] = val - 1
    end
  end
  for id, val in pairs(state.active_timers) do
    if val > 0 then
      state.active_timers[id] = val - 1
    end
  end
  -- Keep Chief alive & happiness stable so they stay dedicated to the hospital
  local chief = M.getChief()
  if M.isChiefAlive(chief) then
    if (chief:getAttribute("happiness") or 1) < 0.35 then
      chief:changeAttribute("happiness", 0.25)
    end
    if chief.updateSpeed then
      chief:updateSpeed()
    end
  end
  notifyUIChange()
end

local function roomHasChief(room)
  if not room then return false end
  if room.staff_member and M.isChief(room.staff_member) then
    return true
  end
  if room.staff_member_set then
    for st, _ in pairs(room.staff_member_set) do
      if M.isChief(st) then
        return true
      end
    end
  end
  return false
end

function M.installHooks()
  if hooks_installed then return end
  hooks_installed = true

  -- 1. Protect Chief from quitting or being fired
  local Staff = rawget(_G, "Staff")
  if Staff then
    if type(Staff.requestRaise) == "function" then
      ModLoader.wrapMethod(Staff, "requestRaise", function(orig, self, ...)
        if isModeActive() and M.isChief(self) then
          self.timer_until_raise = nil
          return
        end
        return orig(self, ...)
      end, MOD_ID)
    end

    if type(Staff.checkIfWaitedTooLongForRaise) == "function" then
      ModLoader.wrapMethod(Staff, "checkIfWaitedTooLongForRaise", function(orig, self, ...)
        if isModeActive() and M.isChief(self) then
          self.quitting_in = nil
          return
        end
        return orig(self, ...)
      end, MOD_ID)
    end

    if type(Staff.fire) == "function" then
      ModLoader.wrapMethod(Staff, "fire", function(orig, self, ...)
        if isModeActive() and M.isChief(self) then
          local app = rawget(_G, "TheApp")
          ModLoader.notify(app and app.ui, "Your Chief Surgeon cannot be fired in Chief RPG mode!")
          return
        end
        return orig(self, ...)
      end, MOD_ID)
    end

    -- Iron Endurance (-30% / -60% fatigue accumulation) & 24-Hour Shift protection
    if type(Staff.tire) == "function" then
      ModLoader.wrapMethod(Staff, "tire", function(orig, self, amount, ...)
        if isModeActive() and M.isChief(self) and type(amount) == "number" and amount > 0 then
          if state and state.active_timers and (state.active_timers.shift_24h or 0) > 0 then
            return orig(self, 0, ...)
          end
          local rank = M.getSkillRank("iron_endurance")
          if rank == 1 then
            amount = amount * 0.70
          elseif rank >= 2 then
            amount = amount * 0.40
          end
        end
        return orig(self, amount, ...)
      end, MOD_ID)
    end

    -- Speed upgrades for 24-Hour Shift (+50% Chief speed) & Mentor Aura (+15/+25/+35% doc speed)
    if type(Staff.updateSpeed) == "function" then
      ModLoader.wrapMethod(Staff, "updateSpeed", function(orig, self, ...)
        local r1, r2 = orig(self, ...)
        if not isModeActive() then return r1, r2 end
        local DoctorClass = rawget(_G, "Doctor")
        if DoctorClass and not class.is(self, DoctorClass) then return r1, r2 end
        if M.isChief(self) then
          if state and state.active_timers and (state.active_timers.shift_24h or 0) > 0 then
            self.speed = "fast"
            self.slow_animation = false
            return r1, r2
          end
        end
        local aura_pct = M.getMentorAuraBonusPct()
        if aura_pct >= 25 and not self:isCrackUpTired() then
          self.speed = "fast"
          self.slow_animation = false
        elseif aura_pct > 0 and self.speed == "slow" and not self:isCrackUpTired() then
          self.speed = "normal"
          self.slow_animation = false
        end
        return r1, r2
      end, MOD_ID)
    end
  end

  local PlayerHospital = rawget(_G, "PlayerHospital")
  if PlayerHospital and type(PlayerHospital.makeRaiseRequest) == "function" then
    ModLoader.wrapMethod(PlayerHospital, "makeRaiseRequest", function(orig, self, amount, staff, ...)
      if isModeActive() and M.isChief(staff) then
        return
      end
      return orig(self, amount, staff, ...)
    end, MOD_ID)
  end

  -- 2. Doctor daily XP (Researching +10 XP, Teaching juniors +20 XP) & Speed extra-tick bonus
  local Doctor = rawget(_G, "Doctor")
  local Entity = rawget(_G, "Entity")
  if Doctor then
    if type(Doctor.tickDay) == "function" then
      ModLoader.wrapMethod(Doctor, "tickDay", function(orig, self, ...)
        local res = orig(self, ...)
        if not isModeActive() or not state then return res end
        if res == false then return res end

        local day_stamp = getDayStamp(self.world)
        if M.isChief(self) then
          if self:isResearching() and last_research_xp_day ~= day_stamp then
            last_research_xp_day = day_stamp
            state.stats.researched_days = (state.stats.researched_days or 0) + 1
            M.grantXP(10, "Research")
          end
        elseif self:isLearning() then
          local room = self:getRoom()
          local consultant = room and room.staff_member
          if consultant and M.isChief(consultant) and last_teach_xp_day ~= day_stamp then
            last_teach_xp_day = day_stamp
            state.stats.taught_days = (state.stats.taught_days or 0) + 1
            M.grantXP(20, "Teach")
          end
        end
        return res
      end, MOD_ID)
    end

    if type(Doctor.trainSkills) == "function" then
      ModLoader.wrapMethod(Doctor, "trainSkills", function(orig, self, consultant, room_factor, student_count, ...)
        if not isModeActive() then
          return orig(self, consultant, room_factor, student_count, ...)
        end
        mentor_training_depth = mentor_training_depth + 1
        local res = table.pack(pcall(orig, self, consultant, room_factor, student_count, ...))
        mentor_training_depth = math.max(0, mentor_training_depth - 1)
        if not res[1] then
          error(res[2], 0)
        end
        return table.unpack(res, 2, res.n)
      end, MOD_ID)
    end

    if type(Doctor.updateSkill) == "function" then
      ModLoader.wrapMethod(Doctor, "updateSkill", function(orig, self, trait, amount, ...)
        if isModeActive() and mentor_training_depth > 0 and type(amount) == "number" and amount > 0 then
          local aura_pct = M.getMentorAuraBonusPct()
          if aura_pct > 0 then
            amount = amount * (1 + aura_pct / 100)
          end
        end
        return orig(self, trait, amount, ...)
      end, MOD_ID)
    end

    if type(Doctor.tick) == "function" then
      ModLoader.wrapMethod(Doctor, "tick", function(orig, self, ...)
        local r1, r2 = orig(self, ...)
        if speed_extra_tick_guard or not isModeActive() or not state then return r1, r2 end
        if self.fired or self.pickup or not self.hospital or self.dead then return r1, r2 end
        local bonus = M.getMentorAuraBonusPct() / 100
        if M.isChief(self) and (state.active_timers.shift_24h or 0) > 0 then
          bonus = bonus + 0.50
        end
        if bonus <= 0 then return r1, r2 end
        local acc = (speed_accumulators[self] or 0) + bonus
        if acc >= 1.0 then
          acc = acc - 1.0
          if Entity and type(Entity.tick) == "function" then
            speed_extra_tick_guard = true
            pcall(Entity.tick, self)
            speed_extra_tick_guard = false
          end
        end
        speed_accumulators[self] = acc
        return r1, r2
      end, MOD_ID)
    end
  end

  -- 3. Diagnosis certainty (Sharp Insight + Miracle Diagnosis) & +15 XP
  local Patient = rawget(_G, "Patient")
  if Patient then
    if type(Patient.completeDiagnosticStep) == "function" then
      ModLoader.wrapMethod(Patient, "completeDiagnosticStep", function(orig, self, room, ...)
        local before_prog = self.diagnosis_progress or 0
        local r1, r2 = orig(self, room, ...)
        if not isModeActive() or not state or not room or not M.isChief(room.staff_member) then
          return r1, r2
        end

        if (state.active_timers.miracle_diagnosis or 0) > 0 then
          local stop_proc = (self.hospital and self.hospital.policies and self.hospital.policies["stop_procedure"]) or 1.0
          local target = math.max(1.0, stop_proc)
          local cur_prog = self.diagnosis_progress or 0
          if cur_prog < target then
            if self.modifyDiagnosisProgress then
              self:modifyDiagnosisProgress(target - cur_prog)
            end
            if (self.diagnosis_progress or 0) < target then
              self.diagnosis_progress = target
            end
          end
          local ui = self.world and self.world.ui
          local UIPatient = rawget(_G, "UIPatient")
          if ui and UIPatient then
            local win = ui:getWindow(UIPatient)
            if win and win.patient == self and win.updateInformation then
              win:updateInformation()
            end
          end
          if self.updateDynamicInfo then
            self:updateDynamicInfo()
          end
          emitFloating("100% MIRACLE!", "cyan", self, false)
        else
          local sharp_rank = M.getSkillRank("sharp_insight")
          if sharp_rank > 0 then
            local gained = math.max(0, (self.diagnosis_progress or 0) - before_prog)
            if gained > 0 and self.modifyDiagnosisProgress then
              self:modifyDiagnosisProgress(gained * (0.15 * sharp_rank))
            end
          end
        end

        state.stats.diagnosed = (state.stats.diagnosed or 0) + 1
        M.grantXP(15, "Diag")
        return r1, r2
      end, MOD_ID)
    end

    -- Golden Scalpel cure bonus (+15% / +30% / +45%) preserving inner wrappers
    if type(Patient.isTreatmentEffective) == "function" then
      ModLoader.wrapMethod(Patient, "isTreatmentEffective", function(orig, self, ...)
        local effective = orig(self, ...)
        if effective then
          return true
        end
        if not isModeActive() or not state then
          return false
        end
        local room = self.getRoom and self:getRoom() or nil
        local gs_rank = M.getSkillRank("golden_scalpel")
        if gs_rank > 0 and roomHasChief(room) and self.disease and self.hospital then
          local casebook = self.hospital.disease_casebook and self.hospital.disease_casebook[self.disease.id]
          if casebook then
            local base_chance = (casebook.cure_effectiveness or 100) * (self.diagnosis_progress or 1)
            local min_impact = 20
            local service_base = math.max(100 - base_chance, min_impact)
            local service_factor = ((room:getStaffServiceQuality() or 0.5) - 0.5) * 0.2
            base_chance = math.max(0, math.min(99, base_chance + (service_base * service_factor)))
            local rescue_pct = math.min(100, (15 * gs_rank) * 100 / math.max(1, 100 - base_chance))
            return math.random(1, 100) <= rescue_pct
          end
        end
        return false
      end, MOD_ID)
    end

    -- Curing a patient (+35 XP for non-surgery rooms)
    if type(Patient.treatDisease) == "function" then
      ModLoader.wrapMethod(Patient, "treatDisease", function(orig, self, ...)
        local room = isModeActive() and (self.getRoom and self:getRoom()) or nil
        local has_chief = room and roomHasChief(room) or false
        local is_op = room and room.room_info and room.room_info.id == "operating_theatre" or false
        local was_cured = (self.cured == true)
        local r1, r2 = orig(self, ...)
        if isModeActive() and state and has_chief and not was_cured and self.cured and not is_op then
          state.stats.cured = (state.stats.cured or 0) + 1
          M.grantXP(35, "Cure")
        end
        return r1, r2
      end, MOD_ID)
    end
  end

  -- 4. Surgery completion (+50 XP)
  local Room = rawget(_G, "Room")
  if Room and type(Room.dealtWithPatient) == "function" then
    ModLoader.wrapMethod(Room, "dealtWithPatient", function(orig, self, patient, ...)
      local p = patient or (self.getPatient and self:getPatient())
      local valid_patient = p and p.hospital and not p.going_home
      local is_op = self.room_info and self.room_info.id == "operating_theatre"
      local has_chief = isModeActive() and valid_patient and is_op and roomHasChief(self)
      local r1, r2 = orig(self, patient, ...)
      if has_chief and state then
        state.stats.surgeries = (state.stats.surgeries or 0) + 1
        M.grantXP(50, "Surgery")
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 5. Golden Scalpel +20% cure cash bonus
  local Hospital = rawget(_G, "Hospital")
  if Hospital and type(Hospital.receiveMoneyForTreatment) == "function" then
    ModLoader.wrapMethod(Hospital, "receiveMoneyForTreatment", function(orig, self, patient, ...)
      if not isModeActive() or not state or not patient or not patient.diagnosed then
        return orig(self, patient, ...)
      end
      local gs_rank = M.getSkillRank("golden_scalpel")
      local room = patient.getRoom and patient:getRoom() or nil
      if gs_rank <= 0 or not room or not roomHasChief(room) or (self.world and self.world.free_build_mode) then
        return orig(self, patient, ...)
      end
      local disease_id = patient:getTreatmentDiseaseId()
      local base_price = 0
      if disease_id then
        base_price = (patient.pay_amount and patient.pay_amount > 0) and patient.pay_amount
          or (self.getTreatmentPrice and self:getTreatmentPrice(disease_id)) or 0
      end
      local r1, r2 = orig(self, patient, ...)
      local bonus = math.floor(base_price * 0.20 + 0.5)
      if bonus > 0 and self.receiveMoney then
        self:receiveMoney(bonus, "Golden Scalpel Bonus (+20%)")
        state.stats.bonus_cash = (state.stats.bonus_cash or 0) + bonus
        emitFloating("+$" .. tostring(bonus) .. " SCALPEL!", "green", patient, false)
        notifyUIChange()
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 6. Daily cooldowns & active timers
  local World = rawget(_G, "World")
  if World and type(World.onEndDay) == "function" then
    ModLoader.wrapMethod(World, "onEndDay", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if isModeActive() then
        tickCooldownsAndTimers(self)
      end
      return r1, r2
    end, MOD_ID)
  end
end

function M.onActivate(world, hospital, ui, is_new_game)
  if ModLoader.isMapEditor(ui) then return end
  loadStore()
  current_level_key = computeLevelKey(world)
  follow_camera = false
  chief_staff = nil
  last_teach_xp_day = nil
  last_research_xp_day = nil
  speed_accumulators = setmetatable({}, { __mode = "k" })

  if is_new_game then
    state = makeDefaultState()
    M.ensureChiefDoctor(world, hospital, true)
    M.saveSnapshot(world)
    local hero_title = state.hero_full_name or "Dr. Chief"
    emitFloating(hero_title .. " REPORTING!", "gold", chief_staff, chief_staff == nil)
    ModLoader.notify(ui, hero_title .. " enters service! Open Chief RPG (Ctrl+Shift+3) to view skills.")
  else
    local snap_key = computeSnapshotKey(world, current_level_key)
    local legacy_key = computeLegacySnapshotKey(world, current_level_key)
    local saved = (snap_key and store.snapshots[snap_key])
      or (legacy_key and store.snapshots[legacy_key])
      or nil
    state = sanitizeState(saved)
    M.ensureChiefDoctor(world, hospital, true)
  end
  notifyUIChange()
end

function M.onDeactivate(world, ui)
  follow_camera = false
  chief_staff = nil
  state = nil
  current_level_key = nil
  last_teach_xp_day = nil
  last_research_xp_day = nil
  speed_accumulators = setmetatable({}, { __mode = "k" })
  if ui_callbacks.onClosePanel then
    pcall(ui_callbacks.onClosePanel, ui)
  end
end

local function hasFullscreenOpen(ui)
  if not ui or not ui.windows then return false end
  local UIFullscreen = rawget(_G, "UIFullscreen")
  if not UIFullscreen then return false end
  for i = 1, #ui.windows do
    local w = ui.windows[i]
    if w and not w.closed and class.is(w, UIFullscreen) then
      return true
    end
  end
  return false
end

function M.onTick(app, world, ui)
  if not isModeActive() or not state or not world or not ui or ModLoader.isMapEditor(ui) then
    return
  end
  if follow_camera and not ui.drag_mouse_move and not hasFullscreenOpen(ui) then
    M.jumpToChief(ui)
  end
end

return M
