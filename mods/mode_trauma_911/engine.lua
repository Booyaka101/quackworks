-- 911 Trauma Command ("DEFCON ER") - Core Gameplay Engine
-- 100% strict.lua & persistance.lua compliant:
--   - Zero custom fields or closures on World, Hospital, Patient, Staff, or GameUI.
--   - Active trauma patient tracking uses a module-local weak-keyed table,
--     restored cleanly across save/load via ModData\mode_trauma_911\runs.lua snapshots.
--   - Every hook is strictly gated on ModLoader.isGameModeActive("trauma_911").

local MOD_ID = "mode_trauma_911"
local MODE_ID = "trauma_911"
local SAVE_FILE = "runs.lua"
local MAX_SNAPSHOTS = 40

local DIVERT_COST = 600
local DIVERT_DELAY_DAYS = 10
local DIVERT_COOLDOWN = 15

local ADRENALINE_COST = 800
local ADRENALINE_HEAL = 0.25
local ADRENALINE_COOLDOWN = 30

local AIRLIFT_COST = 1200
local AIRLIFT_DURATION = 12
local AIRLIFT_COOLDOWN = 35

local MALPRACTICE_PENALTY = 250

local M = {}

local SCENARIOS = {
  {
    id = "highway_pileup",
    name = "10-Car Highway Pileup",
    short = "Pileup",
    desc = "Multi-vehicle wreck! Victims arrive in shock with severe trauma.",
    preferred = {
      fractured_bones = true,
      kidney_beans = true,
      broken_wind = true,
      gut_rot = true,
      spare_ribs = true,
    },
  },
  {
    id = "biolab_spill",
    name = "Bio-Lab Chemical Spill",
    short = "Chem Spill",
    desc = "Toxic aerosol containment breach! Acute chemical exposure cases.",
    preferred = {
      serious_radiation = true,
      invisibility = true,
      green_fever = true,
      slack_tongue = true,
      bloaty_head = true,
      hairyitis = true,
    },
  },
  {
    id = "concert_stampede",
    name = "Midnight Concert Stampede",
    short = "Stampede",
    desc = "Stage collapse panic! Surge of critical crush and panic casualties.",
    preferred = {
      king_complex = true,
      golf_stones = true,
      heaped_piles = true,
      sleeping_illness = true,
      transparency = true,
      sweaty_palms = true,
    },
  },
  {
    id = "alien_crash",
    name = "Alien Crash Site",
    short = "Alien Crash",
    desc = "UFO recovery emergency! Anomalous patients needing fast triage.",
    preferred = {
      alien_dna = true,
      transparency = true,
      invisibility = true,
      tv_personalities = true,
      bloaty_head = true,
    },
  },
}

local SCENARIO_BY_ID = {}
for _, sc in ipairs(SCENARIOS) do
  SCENARIO_BY_ID[sc.id] = sc
end

-- Cross-session persisted store (ModData\mode_trauma_911\runs.lua)
local store = {
  best_score = 0,
  best_wave = 0,
  total_lives_saved = 0,
  snapshot_seq = 0,
  snapshots = {},
}

-- Per-run runtime state (nil whenever mode is inactive)
local state = nil
local current_level_key = nil
local hooks_installed = false

-- Module-local weak-keyed tables (zero fields attached to Patient/Staff!)
local trauma_patients = setmetatable({}, { __mode = "k" })
local airlift_accum = setmetatable({}, { __mode = "k" })

local ui_callbacks = {
  onStateChanged = nil,
  onCloseAllDialogs = nil,
}

function M.setUICallbacks(cbs)
  if type(cbs) == "table" then
    ui_callbacks.onStateChanged = cbs.onStateChanged
    ui_callbacks.onCloseAllDialogs = cbs.onCloseAllDialogs
  end
end

local function unwrapStr(val, fallback)
  if ModLoader and ModLoader.unwrapString then
    return ModLoader.unwrapString(val, fallback or "")
  end
  if val == nil then return fallback or "" end
  if type(val) == "string" then return val end
  return fallback or tostring(val)
end

local function safeFontText(s)
  if ModLoader and ModLoader.sanitizeFont01V then
    return ModLoader.sanitizeFont01V(s or "")
  end
  return unwrapStr(s, "")
end

local function isMapEditorContext(ui)
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then
    return true
  end
  local app = rawget(_G, "TheApp")
  if ui and ui.map_editor then return true end
  if app and app.world and app.world.map and app.world.map.level_number == "MAP EDITOR" then
    return true
  end
  return false
end

function M.isActive()
  if not ModLoader or not ModLoader.isGameModeActive then return false end
  if not ModLoader.isGameModeActive(MODE_ID) then return false end
  if not state then return false end
  local app = rawget(_G, "TheApp")
  if not app or not app.world or isMapEditorContext(app.ui) then return false end
  return true
end

local function getAbsDay(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w or not w.game_date then return 0 end
  local gd = w.game_date
  local y = (type(gd.year) == "function") and gd:year() or (gd._year or 1)
  local m = (type(gd.monthOfYear) == "function") and gd:monthOfYear() or (gd._month or 1)
  local d = (type(gd.dayOfMonth) == "function") and gd:dayOfMonth() or (gd._day or 1)
  local DateCls = rawget(_G, "Date")
  local days_before_month = 0
  if DateCls and type(DateCls.daysPerMonth) == "function" then
    for mm = 1, m - 1 do
      days_before_month = days_before_month + DateCls.daysPerMonth(mm)
    end
  else
    days_before_month = (m - 1) * 30
  end
  return (y - 1) * 365 + days_before_month + d
end

local function computeLevelKey(world)
  if not world or not world.map then return nil end
  if world.map.level_number == "MAP EDITOR" then return nil end
  local lvl = unwrapStr(world.map.level_filename or world.map.level_number, "unknown")
  local name = unwrapStr(world.map.level_name, "")
  local hosp = world.hospitals and world.hospitals[1]
  local hname = (hosp and unwrapStr(hosp.name, "")) or ""
  return lvl .. "|" .. name .. "|" .. hname
end

local function computeLegacySnapshotKey(world, level_key)
  local lk = level_key or computeLevelKey(world)
  if not lk then return nil end
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and w.game_date then
    local gd = w.game_date
    local y = (type(gd.year) == "function") and gd:year() or (gd._year or 0)
    local m = (type(gd.monthOfYear) == "function") and gd:monthOfYear() or (gd._month or 0)
    local d = (type(gd.dayOfMonth) == "function") and gd:dayOfMonth() or (gd._day or 0)
    local h = (type(gd.hourOfDay) == "function") and gd:hourOfDay() or (gd._hour or 0)
    return string.format("%s@%d:%d:%d:%d", lk, y, m, d, h)
  end
  return lk .. "@0:0:0:0"
end

local function computeSnapshotKey(world, level_key)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and ModLoader and type(ModLoader.getWorldSnapshotKey) == "function" then
    return ModLoader.getWorldSnapshotKey(w)
  end
  return computeLegacySnapshotKey(w, level_key)
end

local function makeDefaultState()
  return {
    active = true,
    wave = 0,
    defcon = 1,
    days_until_wave = math.random(18, 26),
    scenario_id = nil,
    lives_saved = 0,
    code_blue_deaths = 0,
    trauma_score = 0,
    golden_hour_cash = 0,
    wave_total = 0,
    wave_saved = 0,
    wave_deaths = 0,
    wave_cleared_reported = true,
    divert_cd = 0,
    adrenaline_cd = 0,
    airlift_cd = 0,
    airlift_days_left = 0,
  }
end

local function collectTraumaPatientRefs(world)
  local refs = {}
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not hosp or type(hosp.patients) ~= "table" then
    return refs
  end
  for i, p in ipairs(hosp.patients) do
    local rec = trauma_patients[p]
    if rec and not p.dead and not p.cured then
      refs[#refs + 1] = {
        idx = i,
        disease_id = p.disease and p.disease.id or "",
        wave = rec.wave or 1,
        spawn_day = rec.spawn_day or 0,
        start_hp = rec.start_hp or 0.4,
      }
    end
  end
  return refs
end

local function restoreTraumaPatientRefs(world, refs)
  for k in pairs(trauma_patients) do
    trauma_patients[k] = nil
  end
  if type(refs) ~= "table" then return end
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not hosp or type(hosp.patients) ~= "table" then return end

  local used = {}
  for _, r in ipairs(refs) do
    if type(r) == "table" then
      local idx = tonumber(r.idx)
      local p = idx and hosp.patients[idx]
      local did = r.disease_id or ""
      if p and not used[p] and (did == "" or (p.disease and p.disease.id == did)) then
        used[p] = true
        trauma_patients[p] = {
          wave = tonumber(r.wave) or 1,
          spawn_day = tonumber(r.spawn_day) or 0,
          start_hp = tonumber(r.start_hp) or 0.4,
        }
      elseif did ~= "" then
        for _, cand in ipairs(hosp.patients) do
          if not used[cand] and not cand.dead and not cand.cured and cand.disease and cand.disease.id == did then
            used[cand] = true
            trauma_patients[cand] = {
              wave = tonumber(r.wave) or 1,
              spawn_day = tonumber(r.spawn_day) or 0,
              start_hp = tonumber(r.start_hp) or 0.4,
            }
            break
          end
        end
      end
    end
  end
end

local function sanitizeState(raw)
  local s = makeDefaultState()
  if type(raw) ~= "table" then return s end
  s.active = raw.active ~= false
  s.wave = math.max(0, math.floor(tonumber(raw.wave) or 0))
  s.defcon = math.max(1, math.min(6, math.floor(tonumber(raw.defcon) or 1)))
  s.days_until_wave = math.max(1, math.floor(tonumber(raw.days_until_wave) or 20))
  s.scenario_id = (type(raw.scenario_id) == "string" and SCENARIO_BY_ID[raw.scenario_id]) and raw.scenario_id or nil
  s.lives_saved = math.max(0, math.floor(tonumber(raw.lives_saved) or 0))
  s.code_blue_deaths = math.max(0, math.floor(tonumber(raw.code_blue_deaths) or 0))
  s.trauma_score = math.max(0, math.floor(tonumber(raw.trauma_score) or 0))
  s.golden_hour_cash = math.max(0, math.floor(tonumber(raw.golden_hour_cash) or 0))
  s.wave_total = math.max(0, math.floor(tonumber(raw.wave_total) or 0))
  s.wave_saved = math.max(0, math.floor(tonumber(raw.wave_saved) or 0))
  s.wave_deaths = math.max(0, math.floor(tonumber(raw.wave_deaths) or 0))
  s.wave_cleared_reported = raw.wave_cleared_reported == true
  s.divert_cd = math.max(0, math.floor(tonumber(raw.divert_cd) or 0))
  s.adrenaline_cd = math.max(0, math.floor(tonumber(raw.adrenaline_cd) or 0))
  s.airlift_cd = math.max(0, math.floor(tonumber(raw.airlift_cd) or 0))
  s.airlift_days_left = math.max(0, math.floor(tonumber(raw.airlift_days_left) or 0))
  return s
end

local function cloneStateForSave(s, seq, world)
  return {
    seq = seq,
    active = s.active,
    wave = s.wave,
    defcon = s.defcon,
    days_until_wave = s.days_until_wave,
    scenario_id = s.scenario_id,
    lives_saved = s.lives_saved,
    code_blue_deaths = s.code_blue_deaths,
    trauma_score = s.trauma_score,
    golden_hour_cash = s.golden_hour_cash,
    wave_total = s.wave_total,
    wave_saved = s.wave_saved,
    wave_deaths = s.wave_deaths,
    wave_cleared_reported = s.wave_cleared_reported,
    divert_cd = s.divert_cd,
    adrenaline_cd = s.adrenaline_cd,
    airlift_cd = s.airlift_cd,
    airlift_days_left = s.airlift_days_left,
    trauma_patient_refs = collectTraumaPatientRefs(world),
  }
end

local function pruneSnapshots()
  local count = 0
  for _ in pairs(store.snapshots) do
    count = count + 1
  end
  if count <= MAX_SNAPSHOTS then return end
  local entries = {}
  for k, v in pairs(store.snapshots) do
    entries[#entries + 1] = { key = k, seq = (type(v) == "table" and tonumber(v.seq)) or 0 }
  end
  table.sort(entries, function(a, b) return a.seq < b.seq end)
  local to_remove = #entries - MAX_SNAPSHOTS
  for i = 1, to_remove do
    store.snapshots[entries[i].key] = nil
  end
end

local function loadStore()
  local loaded = ModLoader.loadData(MOD_ID, SAVE_FILE)
  if type(loaded) == "table" then
    store.best_score = math.max(0, math.floor(tonumber(loaded.best_score) or 0))
    store.best_wave = math.max(0, math.floor(tonumber(loaded.best_wave) or 0))
    store.total_lives_saved = math.max(0, math.floor(tonumber(loaded.total_lives_saved) or 0))
    store.snapshot_seq = math.max(0, math.floor(tonumber(loaded.snapshot_seq) or 0))
    store.snapshots = type(loaded.snapshots) == "table" and loaded.snapshots or {}
  end
end

function M.saveStore(persist_snapshot)
  if persist_snapshot == nil then
    persist_snapshot = true
  end
  local world = rawget(_G, "TheApp") and TheApp.world
  if state then
    if state.trauma_score > store.best_score then
      store.best_score = state.trauma_score
    end
    if state.wave > store.best_wave then
      store.best_wave = state.wave
    end
    if persist_snapshot and current_level_key and world then
      local snap_key = computeSnapshotKey(world, current_level_key)
      if snap_key then
        store.snapshot_seq = store.snapshot_seq + 1
        store.snapshots[snap_key] = cloneStateForSave(state, store.snapshot_seq, world)
        pruneSnapshots()
      end
    end
  end
  local ok, err = ModLoader.saveData(MOD_ID, store, SAVE_FILE)
  if not ok then
    ModLoader.log(MOD_ID, "Warning: failed to save runs.lua: " .. tostring(err))
  end
end

local function notifyUIChange()
  if ui_callbacks.onStateChanged then
    pcall(ui_callbacks.onStateChanged)
  end
  if ModLoader and ModLoader.refreshHudBar then
    pcall(ModLoader.refreshHudBar)
  end
end

local function emitFloating(text, color, entity)
  if ModLoader and ModLoader.emit then
    ModLoader.emit("floating_text", {
      text = safeFontText(text),
      color = color or "gold",
      entity = entity,
      screen = (entity == nil),
      category = "cross_mod",
    })
  end
end

local function emitGazette(headline, body, is_major)
  if ModLoader and ModLoader.emit then
    ModLoader.emit("gazette_news", {
      source = "911 ER",
      tag = "TRAUMA",
      headline = safeFontText(headline),
      body = safeFontText(body),
      is_major = (is_major ~= false),
    })
  end
end

local function refreshStaffSpeeds(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w then return end
  local hosp = w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not hosp or type(hosp.staff) ~= "table" then return end
  for _, s in ipairs(hosp.staff) do
    if s and not s.fired and not s.dead and type(s.updateSpeed) == "function" then
      pcall(s.updateSpeed, s)
    end
  end
end

-- Pure helper: Golden Hour multiplier (up to 2.5x cure cash when cured fast)
function M.computeGoldenHourMultiplier(elapsed_days)
  local d = math.max(0, tonumber(elapsed_days) or 0)
  if d <= 5 then
    return 2.5
  elseif d >= 28 then
    return 1.15
  end
  local frac = (d - 5) / 23.0
  local mult = 2.5 - 1.35 * frac
  return math.floor(mult * 100 + 0.5) / 100
end

function M.getWavePatientCount(wave)
  local w = math.max(1, math.floor(tonumber(wave) or 1))
  if w == 1 then return 4
  elseif w == 2 then return 5
  elseif w == 3 then return 6
  elseif w == 4 then return 8
  elseif w == 5 then return 10
  end
  return 10 + math.min(6, (w - 5) * 2)
end

function M.getDefconLabel(wave)
  local w = math.floor(tonumber(wave) or 0)
  if w <= 0 then
    return "DEFCON 1 (STANDBY)"
  elseif w <= 5 then
    return string.format("DEFCON %d", w)
  end
  return "ENDLESS"
end

function M.getActiveVictimCount()
  local count = 0
  for p in pairs(trauma_patients) do
    if p and not p.dead and not p.cured and not p.going_home and not p.going_to_die and p.hospital then
      count = count + 1
    end
  end
  return count
end

function M.isTraumaPatient(patient)
  return patient ~= nil and trauma_patients[patient] ~= nil
end

function M.getState()
  return state
end

function M.getBestScore()
  local cur = state and state.trauma_score or 0
  return math.max(store.best_score or 0, cur)
end

function M.getBestWave()
  local cur = state and state.wave or 0
  return math.max(store.best_wave or 0, cur)
end

function M.getScenario(id)
  return id and SCENARIO_BY_ID[id] or nil
end

function M.getProtocolCosts()
  return {
    divert = DIVERT_COST,
    adrenaline = ADRENALINE_COST,
    airlift = AIRLIFT_COST,
  }
end

local function addScore(points)
  if not state or points <= 0 then return end
  state.trauma_score = state.trauma_score + math.floor(points)
  if state.trauma_score > store.best_score then
    store.best_score = state.trauma_score
  end
end

local function isDiseaseUsable(world, disease, hospital)
  if not disease or disease.only_emergency then return false end
  local level_config = world.map and world.map.level_config
  if not level_config then return true end
  local month = (world.game_date and world.game_date.monthOfGame) and world.game_date:monthOfGame() or 1
  if disease.visuals_id then
    local gbv = level_config.gbv
    if gbv then
      if gbv.HoldVisualMonths and gbv.HoldVisualMonths > month then
        return false
      end
      if gbv.HoldVisualPeepCount and hospital and gbv.HoldVisualPeepCount > (hospital.num_visitors or 0) then
        return false
      end
    end
    local entry = level_config.visuals_available and level_config.visuals_available[disease.visuals_id]
    if entry and entry.Value then
      return entry.Value < month
    end
    return true
  elseif disease.non_visuals_id then
    local entry = level_config.non_visuals_available and level_config.non_visuals_available[disease.non_visuals_id]
    if entry and entry.Value then
      return entry.Value < month
    end
    return true
  end
  return true
end

local function pickScenarioDisease(world, hospital, scenario)
  local avail = world and world.available_diseases
  if type(avail) ~= "table" or #avail == 0 then
    return nil, false
  end

  local usable = {}
  local non_emerg = {}
  for _, d in ipairs(avail) do
    if d and not d.only_emergency then
      non_emerg[#non_emerg + 1] = d
      if isDiseaseUsable(world, d, hospital) then
        usable[#usable + 1] = d
      end
    end
  end

  local pool = (#usable > 0) and usable or ((#non_emerg > 0) and non_emerg or avail)
  if #pool == 0 then return nil, false end

  if scenario and scenario.preferred then
    local matched = {}
    for _, d in ipairs(pool) do
      if d.id and scenario.preferred[d.id] then
        matched[#matched + 1] = d
      end
    end
    if #matched > 0 then
      return matched[math.random(1, #matched)], true
    end
  end

  return pool[math.random(1, #pool)], false
end

local function spawnSingleTraumaPatient(world, hospital, scenario, slot_idx)
  if not world or not hospital then return nil end
  if not world.available_diseases or #world.available_diseases == 0 then return nil end
  if not world.spawn_points or #world.spawn_points == 0 then return nil end

  local disease, is_themed = pickScenarioDisease(world, hospital, scenario)
  if not disease then return nil end

  local patient = nil
  local has_desk = hospital.hasReceptionDesk and hospital:hasReceptionDesk(true)

  -- Use World:spawnPatient when no themed preference overrides and reception exists,
  -- otherwise spawn cleanly with SpawnAction using map-valid world.available_diseases.
  if has_desk and not is_themed and slot_idx == 1 then
    patient = world:spawnPatient(hospital)
  end

  if not patient then
    local spawns = world.spawn_points
    local spawn_point = spawns[math.random(1, #spawns)]
    local offset_val = 2 + ((slot_idx - 1) % 3)
    patient = world:newEntity("Patient", 2, 1)
    if patient then
      patient:setDisease(disease)
      local act = SpawnAction("spawn", spawn_point)
      if act.setOffset then
        act:setOffset({ x = offset_val, y = offset_val })
      end
      patient:setNextAction(act)
      patient:setHospital(hospital)
    end
  end

  if patient then
    local start_hp = 0.30 + math.random() * 0.25 -- 30% to 55% HP
    if patient.attributes then
      patient.attributes["health"] = start_hp
    end
    trauma_patients[patient] = {
      wave = state.wave,
      spawn_day = getAbsDay(world),
      start_hp = start_hp,
    }
  end
  return patient
end

local function checkWaveCompletion(world, hospital)
  if not M.isActive() or not state or state.wave <= 0 then return end
  if state.wave_cleared_reported then return end
  if M.getActiveVictimCount() > 0 then return end

  state.wave_cleared_reported = true
  local sc = M.getScenario(state.scenario_id)
  local sc_name = sc and sc.name or "911 Disaster Wave"
  local wave_bonus = 250 * state.wave
  if state.wave_deaths == 0 and state.wave_saved > 0 then
    wave_bonus = wave_bonus + 300
  end
  addScore(wave_bonus)

  if state.wave_saved > 0 then
    emitFloating(string.format("WAVE %d CLEARED! +%d PTS", state.wave, wave_bonus), "gold")
    emitGazette(
      string.format("911 WAVE %d CLEARED: %s!", state.wave, sc_name:upper()),
      string.format("ER team saved %d trauma victims (%d Code Blue deaths). Score +%d!",
        state.wave_saved, state.wave_deaths, wave_bonus),
      true
    )
  end
end

function M.triggerDisasterWave(world, ui, forced_scenario_id)
  if not M.isActive() then return false end
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return false end
  if not w.available_diseases or #w.available_diseases == 0 then
    if u then
      ModLoader.notify(u, "911 ER: No diseases available on this map to spawn trauma victims.")
    end
    return false
  end
  if not w.spawn_points or #w.spawn_points == 0 then
    if u then
      ModLoader.notify(u, "911 ER: No map spawn points available for ambulance convoy.")
    end
    return false
  end

  -- Pick scenario (avoid repeating same scenario back-to-back)
  local scenario = forced_scenario_id and SCENARIO_BY_ID[forced_scenario_id] or nil
  if not scenario then
    local candidates = {}
    for _, sc in ipairs(SCENARIOS) do
      if sc.id ~= state.scenario_id then
        candidates[#candidates + 1] = sc
      end
    end
    if #candidates == 0 then candidates = SCENARIOS end
    scenario = candidates[math.random(1, #candidates)]
  end

  state.wave = state.wave + 1
  state.defcon = (state.wave <= 5) and state.wave or 6
  state.scenario_id = scenario.id
  state.days_until_wave = math.random(18, 26)
  state.wave_total = 0
  state.wave_saved = 0
  state.wave_deaths = 0
  state.wave_cleared_reported = false

  if state.wave > store.best_wave then
    store.best_wave = state.wave
  end

  local count = M.getWavePatientCount(state.wave)
  local spawned = 0
  for i = 1, count do
    local p = spawnSingleTraumaPatient(w, hosp, scenario, i)
    if p then
      spawned = spawned + 1
    end
  end
  state.wave_total = spawned

  emitFloating(string.format("911 WAVE %d: %s!", state.wave, scenario.short:upper()), "red")
  emitGazette(
    string.format("911 EMERGENCY WAVE %d: %s!", state.wave, scenario.name:upper()),
    string.format("%d critical victims rushed into ER at 30-55%% HP (%s).",
      spawned, M.getDefconLabel(state.wave)),
    state.wave >= 2 or spawned >= 5
  )

  if u then
    if u.playSound then
      pcall(u.playSound, u, "emerg001.wav")
    end
    ModLoader.notify(u, string.format(
      "911 DISASTER WAVE %d (%s): %s! %d critical victims arriving (30-55%% HP). Cure fast for up to 2.5x Golden Hour bonuses!",
      state.wave, M.getDefconLabel(state.wave), scenario.name, spawned
    ))
  end

  M.saveStore(true)
  notifyUIChange()
  return true, spawned
end

-- Protocol 1: Divert Ambulances ($600) - Delay next convoy +10 days
function M.activateDivertAmbulances(ui)
  if not M.isActive() then return false, "inactive" end
  local w = rawget(_G, "TheApp") and TheApp.world
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return false, "no_world" end

  if state.divert_cd > 0 then
    if u then
      ModLoader.notify(u, string.format("Divert Ambulances on cooldown (%dd left).", state.divert_cd))
    end
    return false, "cooldown"
  end

  if not w.free_build_mode and (hosp.balance or 0) < DIVERT_COST then
    if u then
      ModLoader.notify(u, string.format("Need %s to Divert Ambulances.", ModLoader.formatMoney(DIVERT_COST)))
    end
    return false, "funds"
  end

  if not w.free_build_mode then
    hosp:spendMoney(DIVERT_COST, "911 ER: Divert Ambulances")
  end
  state.days_until_wave = state.days_until_wave + DIVERT_DELAY_DAYS
  state.divert_cd = DIVERT_COOLDOWN

  emitFloating(string.format("CONVOY DELAYED +%dd", DIVERT_DELAY_DAYS), "amber")
  if u then
    if u.playSound then pcall(u.playSound, u, "selectx.wav") end
    ModLoader.notify(u, string.format(
      "Divert Ambulances active! Next 911 disaster convoy delayed +%d days (arriving in %dd).",
      DIVERT_DELAY_DAYS, state.days_until_wave
    ))
  end

  M.saveStore(true)
  notifyUIChange()
  return true
end

-- Protocol 2: Adrenaline Surge ($800) - +25% HP to EVERY currently waiting/queued/active patient
function M.activateAdrenalineSurge(ui)
  if not M.isActive() then return false, "inactive" end
  local w = rawget(_G, "TheApp") and TheApp.world
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return false, "no_world" end

  if state.adrenaline_cd > 0 then
    if u then
      ModLoader.notify(u, string.format("Adrenaline Surge on cooldown (%dd left).", state.adrenaline_cd))
    end
    return false, "cooldown"
  end

  if not w.free_build_mode and (hosp.balance or 0) < ADRENALINE_COST then
    if u then
      ModLoader.notify(u, string.format("Need %s for Adrenaline Surge.", ModLoader.formatMoney(ADRENALINE_COST)))
    end
    return false, "funds"
  end

  if not w.free_build_mode then
    hosp:spendMoney(ADRENALINE_COST, "911 ER: Adrenaline Surge")
  end
  state.adrenaline_cd = ADRENALINE_COOLDOWN

  local boosted = 0
  local popups_sent = 0
  if type(hosp.patients) == "table" then
    for _, p in ipairs(hosp.patients) do
      if p and not p.dead and not p.cured and not p.going_home and not p.going_to_die
          and p.attributes and type(p.attributes["health"]) == "number" then
        local before = p.attributes["health"]
        local after = math.min(1.0, before + ADRENALINE_HEAL)
        p.attributes["health"] = after
        if p.set_to_die and after > 0.10 then
          p.set_to_die = false
        end
        if after > 0.22 and type(p.setMood) == "function" then
          for k = 1, 5 do
            p:setMood("dying" .. tostring(k), "deactivate")
          end
        end
        boosted = boosted + 1
        if popups_sent < 4 then
          emitFloating("ADRENALINE!", "green", p)
          popups_sent = popups_sent + 1
        end
      end
    end
  end

  if popups_sent == 0 then
    emitFloating("ADRENALINE! (+25% HP)", "green")
  end

  if u then
    if u.playSound then pcall(u.playSound, u, "cheer.wav") end
    ModLoader.notify(u, string.format(
      "Adrenaline Surge! Restored +25%% HP across %d active hospital patient(s).", boosted
    ))
  end

  M.saveStore(true)
  notifyUIChange()
  return true, boosted
end

-- Protocol 3: Code Blue Airlift ($1,200) - +40% staff movement speed for 12 days
function M.activateCodeBlueAirlift(ui)
  if not M.isActive() then return false, "inactive" end
  local w = rawget(_G, "TheApp") and TheApp.world
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return false, "no_world" end

  if state.airlift_cd > 0 then
    if u then
      ModLoader.notify(u, string.format("Code Blue Airlift on cooldown (%dd left).", state.airlift_cd))
    end
    return false, "cooldown"
  end

  if not w.free_build_mode and (hosp.balance or 0) < AIRLIFT_COST then
    if u then
      ModLoader.notify(u, string.format("Need %s for Code Blue Airlift.", ModLoader.formatMoney(AIRLIFT_COST)))
    end
    return false, "funds"
  end

  if not w.free_build_mode then
    hosp:spendMoney(AIRLIFT_COST, "911 ER: Code Blue Airlift")
  end
  state.airlift_days_left = AIRLIFT_DURATION
  state.airlift_cd = AIRLIFT_COOLDOWN
  refreshStaffSpeeds(w)

  emitFloating("AIRLIFT +40% STAFF SPD!", "cyan")
  if u then
    if u.playSound then pcall(u.playSound, u, "cheer.wav") end
    ModLoader.notify(u, string.format(
      "Code Blue Airlift deployed! All staff gain +40%% movement speed for %d days.",
      AIRLIFT_DURATION
    ))
  end

  M.saveStore(true)
  notifyUIChange()
  return true
end

-- GameMode Lifecycle Callbacks
function M.onActivate(world, hospital, ui, is_new_game)
  loadStore()
  for k in pairs(trauma_patients) do
    trauma_patients[k] = nil
  end
  for k in pairs(airlift_accum) do
    airlift_accum[k] = nil
  end

  if world and not isMapEditorContext(ui) then
    current_level_key = computeLevelKey(world)
    if not is_new_game then
      local snap_key = computeSnapshotKey(world, current_level_key)
      local legacy_key = computeLegacySnapshotKey(world, current_level_key)
      local saved = (snap_key and store.snapshots[snap_key])
        or (legacy_key and store.snapshots[legacy_key])
      if saved and saved.active ~= false then
        state = sanitizeState(saved)
        restoreTraumaPatientRefs(world, saved.trauma_patient_refs)
      else
        state = makeDefaultState()
      end
    else
      state = makeDefaultState()
      M.saveStore(true)
      if ui then
        ModLoader.notify(ui, string.format(
          "911 Trauma Command ACTIVE! First disaster convoy arrives in %d days. Press Ctrl+Shift+1 for Command HQ.",
          state.days_until_wave
        ))
      end
    end
    refreshStaffSpeeds(world)
  else
    current_level_key = nil
    state = nil
  end
  notifyUIChange()
end

function M.onDeactivate(world, ui)
  M.saveStore(false)
  if ui_callbacks.onCloseAllDialogs then
    pcall(ui_callbacks.onCloseAllDialogs, ui)
  end
  state = nil
  current_level_key = nil
  for k in pairs(trauma_patients) do
    trauma_patients[k] = nil
  end
  for k in pairs(airlift_accum) do
    airlift_accum[k] = nil
  end
  refreshStaffSpeeds(world)
  notifyUIChange()
end

function M.installHooks()
  if hooks_installed then return end
  hooks_installed = true

  local World = rawget(_G, "World")
  local Hospital = rawget(_G, "Hospital")
  local Patient = rawget(_G, "Patient")
  local Staff = rawget(_G, "Staff")
  local Entity = rawget(_G, "Entity")

  -- 1. Save hook: persist snapshot right before CorsixTH serializes
  ModLoader.on("save_pre", function()
    if M.isActive() then
      M.saveStore(true)
    end
  end, MOD_ID)

  -- 2. World:onEndDay -> Convoy countdown, protocol cooldowns & Airlift expiration
  if World and type(World.onEndDay) == "function" then
    ModLoader.wrapMethod(World, "onEndDay", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if not M.isActive() then
        return r1, r2
      end

      if state.divert_cd > 0 then
        state.divert_cd = state.divert_cd - 1
      end
      if state.adrenaline_cd > 0 then
        state.adrenaline_cd = state.adrenaline_cd - 1
      end
      if state.airlift_cd > 0 then
        state.airlift_cd = state.airlift_cd - 1
      end
      if state.airlift_days_left > 0 then
        state.airlift_days_left = state.airlift_days_left - 1
        if state.airlift_days_left == 0 then
          refreshStaffSpeeds(self)
          if self.ui then
            ModLoader.notify(self.ui, "Code Blue Airlift expired. Staff movement speed returned to normal.")
          end
        end
      end

      state.days_until_wave = state.days_until_wave - 1
      if state.days_until_wave <= 0 then
        M.triggerDisasterWave(self, self.ui)
      else
        if state.days_until_wave == 3 and self.ui then
          ModLoader.notify(self.ui, "911 DISPATCH WARNING: Incoming disaster convoy in 3 days!")
        end
        notifyUIChange()
      end

      return r1, r2
    end, MOD_ID)
  end

  -- 3. Patient:tickDay -> Trauma patients decay faster while untreated
  if Patient and type(Patient.tickDay) == "function" then
    ModLoader.wrapMethod(Patient, "tickDay", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if M.isActive() and trauma_patients[self]
          and not self.cured and not self.dead
          and not self.going_to_die and not self.going_home then
        local in_cure = self._checkIfCureRoom and self:_checkIfCureRoom(self:getRoom())
        if not in_cure and self.changeAttribute then
          local defcon_tier = math.max(0, math.min(4, (state.defcon or 1) - 1))
          local extra_drain = 0.006 + 0.001 * defcon_tier
          self:changeAttribute("health", -extra_drain)
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 4. Hospital:updateCuredCounts -> Golden Hour speed payouts (up to 2.5x cure cash)
  if Hospital and type(Hospital.updateCuredCounts) == "function" then
    ModLoader.wrapMethod(Hospital, "updateCuredCounts", function(orig, self, patient, ...)
      local r1, r2 = orig(self, patient, ...)
      if M.isActive() and self:isPlayerHospital() and patient and not patient.is_debug then
        local rec = trauma_patients[patient]
        if rec then
          trauma_patients[patient] = nil
          local elapsed = math.max(0, getAbsDay(self.world) - (rec.spawn_day or 0))
          local mult = M.computeGoldenHourMultiplier(elapsed)
          local disease_id = patient.disease and patient.disease.id
          local base_price = 400
          if disease_id and self.disease_casebook and self.disease_casebook[disease_id] and self.getTreatmentPrice then
            local ok_p, p_val = pcall(self.getTreatmentPrice, self, disease_id)
            if ok_p and type(p_val) == "number" and p_val > 0 then
              base_price = p_val
            end
          elseif patient.disease and type(patient.disease.cure_price) == "number" then
            base_price = patient.disease.cure_price
          end

          local bonus_cash = math.max(50, math.floor(base_price * (mult - 1.0) + 0.5))
          if not (self.world and self.world.free_build_mode) then
            self:receiveMoney(bonus_cash, "Golden Hour Trauma Bonus")
          end

          state.lives_saved = state.lives_saved + 1
          store.total_lives_saved = (store.total_lives_saved or 0) + 1
          state.golden_hour_cash = state.golden_hour_cash + bonus_cash
          state.wave_saved = state.wave_saved + 1
          addScore(math.floor(150 * mult + 0.5))

          emitFloating(string.format("+%s GOLDEN HOUR!", ModLoader.formatMoney(bonus_cash)), "gold", patient)
          checkWaveCompletion(self.world, self)
          notifyUIChange()
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 5. Hospital:humanoidDeath -> Malpractice -$250 audit penalty & DEFCON escalation warning
  if Hospital and type(Hospital.humanoidDeath) == "function" then
    ModLoader.wrapMethod(Hospital, "humanoidDeath", function(orig, self, patient, ...)
      local r1, r2 = orig(self, patient, ...)
      if M.isActive() and self:isPlayerHospital() and patient and not patient.is_debug then
        local rec = trauma_patients[patient]
        if rec then
          trauma_patients[patient] = nil
          state.code_blue_deaths = state.code_blue_deaths + 1
          state.wave_deaths = state.wave_deaths + 1
          state.trauma_score = math.max(0, state.trauma_score - 150)

          if not (self.world and self.world.free_build_mode) then
            self:spendMoney(MALPRACTICE_PENALTY, "911 Malpractice Audit Penalty")
          end
          if state.days_until_wave > 2 then
            state.days_until_wave = math.max(1, state.days_until_wave - 2)
          end

          emitFloating(string.format("-%s CODE BLUE!", ModLoader.formatMoney(MALPRACTICE_PENALTY)), "red", patient)
          if self.world and self.world.ui then
            ModLoader.notify(self.world.ui, string.format(
              "CODE BLUE! Trauma patient lost (-%s malpractice penalty). DEFCON pressure accelerates next convoy!",
              ModLoader.formatMoney(MALPRACTICE_PENALTY)
            ))
          end

          checkWaveCompletion(self.world, self)
          notifyUIChange()
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 6. Patient:goHome -> Clear non-cured departures from active wave tracking
  if Patient and type(Patient.goHome) == "function" then
    ModLoader.wrapMethod(Patient, "goHome", function(orig, self, reason, ...)
      if M.isActive() and reason ~= "cured" and trauma_patients[self] then
        trauma_patients[self] = nil
        checkWaveCompletion(self.world, self.hospital)
        notifyUIChange()
      end
      return orig(self, reason, ...)
    end, MOD_ID)
  end

  -- 7. Staff:updateSpeed & Entity:tick -> Code Blue Airlift +40% staff movement speed
  if Staff and type(Staff.updateSpeed) == "function" then
    ModLoader.wrapMethod(Staff, "updateSpeed", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if M.isActive() and state.airlift_days_left > 0
          and self.hospital and self.hospital:isPlayerHospital() then
        if self.speed == "slow" then
          self.speed = "normal"
          self.slow_animation = false
        elseif self.speed == "normal" then
          self.speed = "fast"
          self.slow_animation = false
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  if Entity and type(Entity.tick) == "function" and Staff then
    ModLoader.wrapMethod(Entity, "tick", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if M.isActive() and state.airlift_days_left > 0
          and class.is(self, Staff) and self.hospital and self.hospital:isPlayerHospital()
          and self.world and not self.dead and not self.fired and not self.slow_animation
          and self.action_queue and self.action_queue[1] and self.action_queue[1].name == "walk" then
        local acc = (airlift_accum[self] or 0) + 0.40
        if acc >= 1.0 then
          airlift_accum[self] = acc - 1.0
          if self.world then
            orig(self, ...)
          end
        else
          airlift_accum[self] = acc
        end
      end
      return r1, r2
    end, MOD_ID)
  end
end

return M
