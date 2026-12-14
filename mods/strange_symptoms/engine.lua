-- Strange Symptoms: Engine Integration, Level Sync, Persistence & Gazette Hooks
-- 100% strict.lua, persistance.lua, and Font01V-safe ASCII.

local Diseases = ModLoader.requireModFile("strange_symptoms", "diseases.lua")

local MOD_ID = "strange_symptoms"
local SETTINGS_FILE = "settings.lua"

local M = {}

local settings_loaded = false
local settings_state = {
  enabled = {},
}

local function initDefaultSettings()
  local specs = Diseases.getSpecs()
  for i = 1, #specs do
    local id = specs[i].id
    if settings_state.enabled[id] == nil then
      settings_state.enabled[id] = true
    end
  end
end

function M.loadSettings()
  if settings_loaded then
    return settings_state
  end
  settings_loaded = true
  local ok, loaded = pcall(ModLoader.loadData, MOD_ID, SETTINGS_FILE)
  if ok and type(loaded) == "table" and type(loaded.enabled) == "table" then
    for k, v in pairs(loaded.enabled) do
      if Diseases.isCustomDisease(k) then
        settings_state.enabled[k] = (v ~= false)
      end
    end
  end
  initDefaultSettings()
  return settings_state
end

function M.saveSettings()
  M.loadSettings()
  pcall(ModLoader.saveData, MOD_ID, settings_state, SETTINGS_FILE)
end

function M.isDiseaseEnabled(disease_id)
  M.loadSettings()
  local v = settings_state.enabled[disease_id]
  if v == nil then return true end
  return v ~= false
end

function M.setDiseaseEnabled(disease_id, enabled)
  if not Diseases.isCustomDisease(disease_id) then
    return false
  end
  M.loadSettings()
  settings_state.enabled[disease_id] = (enabled ~= false)
  M.saveSettings()
  return true
end

function M.toggleDiseaseEnabled(disease_id)
  local cur = M.isDiseaseEnabled(disease_id)
  M.setDiseaseEnabled(disease_id, not cur)
  return not cur
end

function M.hasDisabledCustomDisease()
  M.loadSettings()
  local specs = Diseases.getSpecs()
  for i = 1, #specs do
    if settings_state.enabled[specs[i].id] == false then
      return true
    end
  end
  return false
end

--! Registers all 6 Strange Symptoms diseases into TheApp.diseases (both array and string-keyed
--! so persistance.lua MakePermanentObjectsTable marks every disease & initPatient permanent).
function M.registerDiseases(app)
  local target_app = app or rawget(_G, "TheApp")
  if not target_app or type(target_app.diseases) ~= "table" then
    return 0
  end

  local diseases = target_app.diseases
  local registered = 0
  local specs = Diseases.getSpecs()
  for i = 1, #specs do
    local spec = specs[i]
    local existing = diseases[spec.id]
    if not existing then
      local d = Diseases.buildDiseaseTable(spec)
      diseases[#diseases + 1] = d
      diseases[d.id] = d
      registered = registered + 1
    else
      if spec.use_glow_effect and existing.effect == nil then
        local eff = rawget(_G, "AnimationEffect")
        if type(eff) == "table" and eff.Glowing ~= nil then
          existing.effect = eff.Glowing
        end
      end
    end
  end
  return registered
end

--! Ensures level_config.expertise / visuals_available / non_visuals_available have
--! valid entries for every custom disease (required by Hospital:init, Patient:completeDiagnosticStep,
--! ResearchDepartment:getResearchRequired, and World:spawnPatient).
function M.ensureLevelConfigEntries(world)
  local cfg = world and world.map and world.map.level_config
  if type(cfg) ~= "table" then
    return false
  end

  local specs = Diseases.getSpecs()
  for i = 1, #specs do
    local spec = specs[i]
    if type(cfg.expertise) == "table" and cfg.expertise[spec.expertise_id] == nil then
      cfg.expertise[spec.expertise_id] = {
        StartPrice = spec.cure_price,
        Known = 0,
        RschReqd = spec.research_reqd,
        MaxDiagDiff = spec.max_diag_diff,
        ContRate = spec.cont_rate or 0,
      }
    end
    if spec.visuals_id and type(cfg.visuals_available) == "table" and cfg.visuals_available[spec.visuals_id] == nil then
      cfg.visuals_available[spec.visuals_id] = { Value = 0 }
    end
    if spec.non_visuals_id and type(cfg.non_visuals_available) == "table" and cfg.non_visuals_available[spec.non_visuals_id] == nil then
      cfg.non_visuals_available[spec.non_visuals_id] = { Value = 0 }
    end
  end
  return true
end

local function hasAllRoomsAvailable(world, disease)
  if not world or type(world.available_rooms) ~= "table" then
    return false
  end
  for _, room_id in ipairs(disease.treatment_rooms) do
    if world.available_rooms[room_id] == nil then
      return false
    end
  end
  return true
end

--! Safely unlocks enabled custom diseases on already-saved games whose rooms exist
--! in world.available_rooms (so pre-mod saves also enjoy the expansion seamlessly).
function M.syncWorld(world)
  if not world then return 0 end
  if world.map and world.map.level_number == "MAP EDITOR" then return 0 end

  local app = world.app or rawget(_G, "TheApp")
  M.registerDiseases(app)
  M.ensureLevelConfigEntries(world)

  if type(world.available_diseases) ~= "table" or type(world.available_rooms) ~= "table" then
    return 0
  end

  local cfg = world.map and world.map.level_config
  local gbv = cfg and cfg.gbv
  local added = 0
  local specs = Diseases.getSpecs()

  for i = 1, #specs do
    local spec = specs[i]
    local d = app and app.diseases and app.diseases[spec.id]
    if d and M.isDiseaseEnabled(spec.id) and hasAllRoomsAvailable(world, d) then
      local roguelite_active = ModLoader and ModLoader.isGameModeActive and ModLoader.isGameModeActive("roguelite_draft")
      local hosp0 = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
      local rooms_unlocked = true
      if roguelite_active and hosp0 and hosp0.room_discoveries then
        for _, rid in ipairs(d.treatment_rooms or {}) do
          local disc = hosp0.room_discoveries[rid]
          if not (disc and disc.is_discovered) then
            rooms_unlocked = false
            break
          end
        end
      end
      if rooms_unlocked and not world.available_diseases[d.id] then
        world.available_diseases[#world.available_diseases + 1] = d
        world.available_diseases[d.id] = d
        added = added + 1
      end

      -- Sync cure price from expertise if present
      if cfg and cfg.expertise and cfg.expertise[d.expertise_id] and cfg.expertise[d.expertise_id].StartPrice then
        d.cure_price = cfg.expertise[d.expertise_id].StartPrice
      end

      -- Ensure every hospital in the world has a valid disease_casebook entry
      if type(world.hospitals) == "table" then
        for _, hosp in ipairs(world.hospitals) do
          if hosp and type(hosp.disease_casebook) == "table" and not hosp.disease_casebook[d.id] then
            local drug = d.treatment_rooms and d.treatment_rooms[1] == "pharmacy" or nil
            local drug_eff = (gbv and gbv.StartRating) or 95
            local drug_cost = (gbv and gbv.StartCost) or 100
            local info = {
              reputation = 500,
              price = 1.0,
              money_earned = 0,
              recoveries = 0,
              fatalities = 0,
              turned_away = 0,
              disease = d,
              discovered = false,
              concentrate_research = false,
              cure_effectiveness = drug and drug_eff or 100,
              drug = drug,
              drug_cost = drug and drug_cost,
              psychiatrist = d.treatment_rooms and d.treatment_rooms[1] == "psych" or nil,
              machine = d.requires_machine,
              surgeon = d.treatment_rooms and d.treatment_rooms[2] == "operating_theatre" or nil,
              researcher = d.requires_researcher,
              pseudo = false,
            }
            hosp.disease_casebook[d.id] = info
            if drug and hosp.research and type(hosp.research.research_progress) == "table" then
              hosp.research.research_progress[info] = {
                points = 0,
                effect_imp = 1,
                cost_imp = 1,
              }
            end
          end
        end
      end
    end
  end

  return added
end

--! Builds a filtered copy of world.available_diseases excluding disabled custom diseases.
--! Returns nil if filtering would leave zero diseases (to protect World:spawnPatient).
function M.buildFilteredAvailableDiseases(avail)
  if type(avail) ~= "table" or not M.hasDisabledCustomDisease() then
    return nil
  end
  local filtered = {}
  for i = 1, #avail do
    local d = avail[i]
    if d and (not Diseases.isCustomDisease(d.id) or M.isDiseaseEnabled(d.id)) then
      filtered[#filtered + 1] = d
      filtered[d.id] = d
    end
  end
  if #filtered == 0 then
    return nil
  end
  return filtered
end

function M.getMissingTreatmentRooms(world, disease)
  local missing = {}
  if not world or type(world.available_rooms) ~= "table" or type(disease.treatment_rooms) ~= "table" then
    return missing
  end
  for _, room_id in ipairs(disease.treatment_rooms) do
    if world.available_rooms[room_id] == nil then
      missing[#missing + 1] = room_id
    end
  end
  return missing
end

function M.formatRoomName(room_id)
  local app = rawget(_G, "TheApp")
  if app and app.rooms and app.rooms[room_id] and app.rooms[room_id].name then
    return ModLoader.sanitizeFont01V(app.rooms[room_id].name)
  end
  local fallback = {
    general_diag = "General Diagnosis",
    cardiogram = "Cardiogram",
    scanner = "Scanner",
    x_ray = "X-Ray",
    blood_machine = "Blood Machine",
    ultrascan = "Ultrascan",
    psych = "Psychiatry",
    ward = "Ward",
    pharmacy = "Pharmacy",
    decontamination = "Decontamination",
    operating_theatre = "Operating Theatre",
    fracture_clinic = "Fracture Clinic",
    inflation = "Inflation",
  }
  return fallback[room_id] or tostring(room_id)
end

local SHORT_ROOM_NAMES = {
  general_diag = "Gen. Diag",
  cardiogram = "Cardio",
  scanner = "Scanner",
  x_ray = "X-Ray",
  blood_machine = "Blood",
  ultrascan = "Ultrascan",
  psych = "Psych",
  ward = "Ward",
  pharmacy = "Pharmacy",
  decontamination = "Decon.",
  operating_theatre = "Op. Theatre",
  fracture_clinic = "Fracture",
  inflation = "Inflation",
}

function M.formatShortRoomName(room_id)
  return SHORT_ROOM_NAMES[room_id] or M.formatRoomName(room_id)
end

function M.formatCureChain(treatment_rooms)
  local parts = {}
  for i = 1, #treatment_rooms do
    parts[i] = M.formatRoomName(treatment_rooms[i])
  end
  return table.concat(parts, " to ")
end

function M.formatDiagList(diagnosis_rooms)
  local parts = {}
  for i = 1, #diagnosis_rooms do
    parts[i] = M.formatRoomName(diagnosis_rooms[i])
  end
  return table.concat(parts, ", ")
end

function M.formatShortDiagLines(diagnosis_rooms, max_chars)
  local limit = max_chars or 30
  if type(diagnosis_rooms) ~= "table" or #diagnosis_rooms == 0 then
    return "Diag: GP Office", ""
  end
  local line1 = "Diag:"
  local line2 = ""
  local on_second = false
  for i = 1, #diagnosis_rooms do
    local token = M.formatShortRoomName(diagnosis_rooms[i])
    local sep = (i == 1) and " " or ", "
    if not on_second then
      local cand = line1 .. sep .. token
      if #cand <= limit or i == 1 then
        line1 = cand
      else
        on_second = true
        line2 = "  " .. token
      end
    else
      local cand2 = line2 .. ", " .. token
      if #cand2 <= limit then
        line2 = cand2
      else
        -- Cap cleanly without ellipsis if many vanilla diag rooms
        break
      end
    end
  end
  return line1, line2
end

--! Returns UI summary rows & counters for all 6 custom diseases.
function M.getCodexSummary(world, hospital)
  M.loadSettings()
  local app = rawget(_G, "TheApp")
  local hosp = hospital or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
  local casebook = hosp and hosp.disease_casebook
  local avail = world and world.available_diseases

  local specs = Diseases.getSpecs()
  local items = {}
  local active_count = 0
  local discovered_count = 0
  local enabled_count = 0

  for i = 1, #specs do
    local spec = specs[i]
    local d = (app and app.diseases and app.diseases[spec.id]) or Diseases.buildDiseaseTable(spec)
    local enabled = M.isDiseaseEnabled(spec.id)
    local on_level = avail and (avail[spec.id] ~= nil) or false
    local cb = casebook and casebook[spec.id] or nil
    local discovered = cb and (cb.discovered == true) or false
    local missing_rooms = M.getMissingTreatmentRooms(world, d)

    if enabled then enabled_count = enabled_count + 1 end
    if on_level and enabled then active_count = active_count + 1 end
    if discovered then discovered_count = discovered_count + 1 end

    local status_label
    local status_kind
    if not on_level then
      if #missing_rooms > 0 then
        status_label = "Needs " .. M.formatShortRoomName(missing_rooms[1])
      else
        local roguelite_active = ModLoader and ModLoader.isGameModeActive and ModLoader.isGameModeActive("roguelite_draft")
        local undrafted_room = nil
        if roguelite_active and hosp and type(hosp.room_discoveries) == "table" then
          for _, rid in ipairs(d.treatment_rooms or {}) do
            local disc = hosp.room_discoveries[rid]
            if not (disc and disc.is_discovered) then
              undrafted_room = rid
              break
            end
          end
        end
        if undrafted_room then
          status_label = "Draft " .. M.formatShortRoomName(undrafted_room)
        elseif roguelite_active then
          status_label = "Draft Locked"
        else
          status_label = "Level Locked"
        end
      end
      status_kind = "locked"
    elseif not enabled then
      status_label = "Paused"
      status_kind = "paused"
    elseif discovered then
      status_label = "Discovered"
      status_kind = "discovered"
    else
      status_label = "Undiscovered"
      status_kind = "active"
    end

    items[#items + 1] = {
      spec = spec,
      disease = d,
      id = spec.id,
      name = spec.name,
      cure_badge = spec.cure_badge,
      visual_label = spec.visual_label,
      cure_chain = M.formatCureChain(spec.treatment_rooms),
      diag_list = M.formatDiagList(spec.diagnosis_rooms),
      enabled = enabled,
      on_level = on_level,
      discovered = discovered,
      status_label = status_label,
      status_kind = status_kind,
      missing_rooms = missing_rooms,
      recoveries = cb and cb.recoveries or 0,
      fatalities = cb and cb.fatalities or 0,
      turned_away = cb and cb.turned_away or 0,
      money_earned = cb and cb.money_earned or 0,
      cure_price = d.cure_price or spec.cure_price,
      casebook = cb,
    }
  end

  return {
    items = items,
    total_count = #specs,
    enabled_count = enabled_count,
    active_count = active_count,
    discovered_count = discovered_count,
  }
end

--! Spawns a test patient with the specified custom disease at a valid spawn point.
--! Intended for Free Build sandbox experimentation and automated verification.
function M.spawnTestPatient(world, disease_id)
  if not world then
    return nil, "No active hospital world."
  end
  if world.map and world.map.level_number == "MAP EDITOR" then
    return nil, "Cannot spawn patients in Map Editor."
  end
  local hosp = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  if not hosp then
    return nil, "No player hospital found."
  end

  M.syncWorld(world)
  local app = world.app or rawget(_G, "TheApp")
  local disease = app and app.diseases and app.diseases[disease_id]
  if not disease then
    return nil, "Unknown disease: " .. tostring(disease_id)
  end
  if not hosp.disease_casebook or not hosp.disease_casebook[disease_id] then
    return nil, "Disease unavailable on this level (missing treatment room)."
  end
  if ModLoader and ModLoader.isGameModeActive and ModLoader.isGameModeActive("roguelite_draft")
      and (not world.available_diseases or not world.available_diseases[disease_id]) then
    return nil, "Disease locked in Roguelite Draft until required treatment rooms are drafted."
  end
  if not hosp:hasReceptionDesk(true) then
    return nil, "Build and staff a Reception Desk first."
  end
  if type(world.spawn_points) ~= "table" or #world.spawn_points == 0 then
    return nil, "No valid spawn points on this map."
  end

  local spawns = world.spawn_points
  local spawn_point = spawns[math.random(1, #spawns)]
  if hosp:isPlayerHospital() and not hosp:hadPatients() and world._findClosestSpawnToDesk then
    local closest = world:_findClosestSpawnToDesk(hosp:getReceptionDesks(true), spawns)
    if closest then
      spawn_point = closest
    end
  end

  local patient = world:newEntity("Patient", 2, 1)
  patient:setDisease(disease)
  patient:setNextAction(SpawnAction("spawn", spawn_point))
  patient:setHospital(hosp)
  return patient, nil
end

--! Emits a "gazette_news" story when a Strange Symptoms disease is first discovered.
function M.onDiseaseDiscovered(research_dept, disease)
  if not disease or not Diseases.isCustomDisease(disease.id) then
    return
  end
  local hosp = research_dept and research_dept.hospital
  if not hosp or (hosp.isPlayerHospital and not hosp:isPlayerHospital()) then
    return
  end

  local spec = Diseases.getSpec(disease.id)
  local cure_chain = spec and M.formatCureChain(spec.treatment_rooms) or "Multi-stage treatment"
  local headline = string.format("NEW CONDITION IDENTIFIED: %s!", string.upper(disease.name))
  local body = string.format(
    "%s Medical team prescribes multi-stage cure (%s).",
    ModLoader.sanitizeFont01V(disease.symptoms),
    ModLoader.sanitizeFont01V(cure_chain)
  )

  if ModLoader and type(ModLoader.emit) == "function" then
    ModLoader.emit("gazette_news", {
      source = MOD_ID,
      category = "disease",
      disease_id = disease.id,
      headline = ModLoader.sanitizeFont01V(headline),
      body = ModLoader.sanitizeFont01V(body),
    })
  end
end

return M
