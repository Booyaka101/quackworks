-- Rival Hospitals & Medical Market: Dynamic Mid-Game Side Contracts & Events
-- 100% strict.lua and persistance.lua compliant (all state lives in Rivals module-local state).

local Rivals = ModLoader.requireModFile("rival_market", "rivals.lua")

local M = {}

local MAX_ACTIVE_CONTRACTS = 2
local MAX_AVAILABLE_OFFERS = 4
local MAX_OVERFLOW_HOSPITAL_PATIENTS = 120
local TV_CREW_DAYS = 45
local TV_CREW_CASH = 3000
local TV_CREW_REP_WIN = 80
local TV_CREW_REP_FAIL = -40
local TRIAL_DAYS = 60
local TRIAL_EFFECTIVENESS_BOOST = 10
local LIQUIDATION_RESEARCH_POINTS = 15000

M.MAX_ACTIVE_CONTRACTS = MAX_ACTIVE_CONTRACTS
M.MAX_AVAILABLE_OFFERS = MAX_AVAILABLE_OFFERS
M.MAX_OVERFLOW_HOSPITAL_PATIENTS = MAX_OVERFLOW_HOSPITAL_PATIENTS

--------------------------------------------------------------------------------
-- Disease, Machine & Spawn Helpers
--------------------------------------------------------------------------------

local function isDiseaseTreatable(hospital, disease)
  if not disease then return false end
  if not hospital or type(hospital.room_discoveries) ~= "table" then
    return true
  end
  if type(disease.treatment_rooms) ~= "table" or #disease.treatment_rooms == 0 then
    return true
  end
  for _, rid in ipairs(disease.treatment_rooms) do
    local disc = hospital.room_discoveries[rid]
    if disc ~= nil and not disc.is_discovered then
      return false
    end
  end
  return true
end

local function isDiseaseBuilt(hospital, disease)
  if not disease or not hospital or type(hospital.countRoomOfType) ~= "function" then
    return false
  end
  if type(disease.treatment_rooms) ~= "table" or #disease.treatment_rooms == 0 then
    return true
  end
  for _, rid in ipairs(disease.treatment_rooms) do
    local ok, cnt = pcall(hospital.countRoomOfType, hospital, rid, 1)
    if not ok or (tonumber(cnt) or 0) < 1 then
      return false
    end
  end
  return true
end

local function getEligibleDiseases(world, hospital, prefer_discovered, prefer_built)
  local discovered_built = {}
  local discovered_treatable = {}
  local discovered_any = {}
  local fallback = {}

  if hospital and type(hospital.disease_casebook) == "table" then
    for disease_id, info in pairs(hospital.disease_casebook) do
      if type(info) == "table" and not info.pseudo and info.disease and not info.disease.only_emergency then
        local treatable = isDiseaseTreatable(hospital, info.disease)
        local built = treatable and isDiseaseBuilt(hospital, info.disease)
        local entry = {
          id = disease_id,
          name = Rivals.safeFontText(Rivals.unwrapStr(info.disease.name, disease_id)),
          disease = info.disease,
          casebook = info,
          effectiveness = math.floor(tonumber(info.cure_effectiveness) or 100),
          treatable = treatable,
          built = built,
        }
        if info.discovered then
          discovered_any[#discovered_any + 1] = entry
          if treatable then
            discovered_treatable[#discovered_treatable + 1] = entry
            if built then
              discovered_built[#discovered_built + 1] = entry
            end
          end
        elseif treatable then
          fallback[#fallback + 1] = entry
        end
      end
    end
  end

  if #discovered_any == 0 and #fallback == 0 and world and type(world.available_diseases) == "table" then
    for _, d in ipairs(world.available_diseases) do
      if type(d) == "table" and not d.pseudo and not d.only_emergency and d.id then
        local treatable = isDiseaseTreatable(hospital, d)
        fallback[#fallback + 1] = {
          id = d.id,
          name = Rivals.safeFontText(Rivals.unwrapStr(d.name, d.id)),
          disease = d,
          casebook = hospital and hospital.disease_casebook and hospital.disease_casebook[d.id],
          effectiveness = 90,
          treatable = treatable,
          built = treatable and isDiseaseBuilt(hospital, d),
        }
      end
    end
  end

  local chosen
  if prefer_built and #discovered_built > 0 then
    chosen = discovered_built
  elseif prefer_discovered ~= false then
    if #discovered_treatable > 0 then
      chosen = discovered_treatable
    elseif #discovered_any > 0 then
      chosen = discovered_any
    else
      chosen = fallback
    end
  else
    chosen = (#discovered_treatable > 0 and discovered_treatable) or (#discovered_any > 0 and discovered_any) or fallback
  end
  table.sort(chosen, function(a, b) return a.id < b.id end)
  return chosen
end

local function refreshWorldSpawnDates(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and type(w.updateSpawnDates) == "function" then
    pcall(w.updateSpawnDates, w)
  end
end

function M.isTvCrewActive(world)
  local st = Rivals.getState(world)
  if not st or type(st.active_contracts) ~= "table" then return false end
  for _, c in ipairs(st.active_contracts) do
    if c.kind == "tv_crew" then return true end
  end
  return false
end

local function findDiseaseObject(world, hospital, disease_id)
  if hospital and hospital.disease_casebook and hospital.disease_casebook[disease_id] then
    local d = hospital.disease_casebook[disease_id].disease
    if d then return d end
  end
  if world and world.available_diseases then
    if world.available_diseases[disease_id] then
      return world.available_diseases[disease_id]
    end
    for _, d in ipairs(world.available_diseases) do
      if d and d.id == disease_id then
        return d
      end
    end
  end
  return nil
end

local function countActiveMachines(world, hospital)
  local list = {}
  if not world or not world.rooms or not hospital then
    return list
  end
  for _, room in pairs(world.rooms) do
    if room and room.hospital == hospital and not room.crashed
        and room.is_active ~= false and room.objects then
      for obj, _ in pairs(room.objects) do
        if obj and not obj.crashed and not obj.waiting_for_finalize
            and obj.strength and obj.times_used ~= nil
            and obj.object_type and obj.object_type.default_strength then
          list[#list + 1] = { machine = obj, room = room }
        end
      end
    end
  end
  return list
end

local function hasActiveTrialForDisease(st, disease_id)
  for _, c in ipairs(st.active_contracts) do
    if c.kind == "clinical_trial" and c.disease_id == disease_id then
      return true
    end
  end
  return false
end

local function hasActiveKind(st, kind)
  for _, c in ipairs(st.active_contracts) do
    if c.kind == kind then return true end
  end
  return false
end

local function hasOfferKind(st, kind)
  for _, o in ipairs(st.offers) do
    if o.kind == kind then return true end
  end
  return false
end

--------------------------------------------------------------------------------
-- Offer Builders (All 4 Dynamic Contract / Event Types)
--------------------------------------------------------------------------------

local function makeOverflowOffer(world, hospital)
  -- Strongly prefer diseases whose cure room is ALREADY built in the player's hospital
  local diseases = getEligibleDiseases(world, hospital, true, true)
  if #diseases == 0 then return nil end
  local d = diseases[math.random(1, #diseases)]
  local count = math.random(5, 8)
  local payout = math.floor((2000 + (count - 5) * 650 + math.random(0, 550)) / 50 + 0.5) * 50
  payout = math.max(2000, math.min(4500, payout))
  local sponsor = (math.random(1, 3) <= 2) and Rivals.getRivalByArchetype("budget") or Rivals.getRivalByArchetype("luxury")
  local needs_build = not d.built
  local warn = needs_build and " (Build cure room first!)" or ""

  return {
    id = Rivals.nextId(),
    kind = "overflow",
    badge = "OVERFLOW",
    title = string.format("%d %s patients", count, d.name),
    summary = string.format("Accept %d %s patients now for %s upfront.%s",
      count, d.name, Rivals.formatCash(payout), warn),
    sponsor_id = sponsor.id,
    sponsor_name = sponsor.name,
    disease_id = d.id,
    disease_name = d.name,
    needs_build = needs_build,
    patient_count = count,
    payout = payout,
    cost = 0,
    days_total = 0,
    expires_days = 35,
  }
end

local function makeClinicalTrialOffer(world, hospital)
  local diseases = getEligibleDiseases(world, hospital, true, true)
  if #diseases == 0 then return nil end
  local st = Rivals.getState(world)
  local non_dup = {}
  for _, d in ipairs(diseases) do
    if not hasActiveTrialForDisease(st, d.id) then
      non_dup[#non_dup + 1] = d
    end
  end
  local base_pool = (#non_dup > 0) and non_dup or diseases
  local sub100 = {}
  for _, d in ipairs(base_pool) do
    if d.effectiveness < 100 then
      sub100[#sub100 + 1] = d
    end
  end
  local pool = (#sub100 > 0) and sub100 or base_pool
  local d = pool[math.random(1, #pool)]
  local target_cures = math.random(4, 6)
  local partner = Rivals.getRivalByArchetype("research")
  local payout = math.floor((3500 + (target_cures - 4) * 900 + math.random(0, 700)) / 50 + 0.5) * 50
  payout = math.max(3500, math.min(6000, payout))
  if partner and Rivals.isAllied(partner.id) then
    payout = math.floor(payout * 1.15 / 50 + 0.5) * 50
  end
  local cur_eff = math.floor(d.effectiveness or 90)
  local target_eff = math.min(100, cur_eff + TRIAL_EFFECTIVENESS_BOOST)

  return {
    id = Rivals.nextId(),
    kind = "clinical_trial",
    badge = "TRIAL",
    title = string.format("Cure %d %s", target_cures, d.name),
    summary = string.format("Cure %d %s (%d%% eff) in %dd for %s + boost to %d%%.",
      target_cures, d.name, cur_eff, TRIAL_DAYS, Rivals.formatCash(payout), target_eff),
    sponsor_id = partner.id,
    sponsor_name = partner.name,
    disease_id = d.id,
    disease_name = d.name,
    current_eff = cur_eff,
    target_cures = target_cures,
    payout = payout,
    cost = 0,
    days_total = TRIAL_DAYS,
    expires_days = 40,
  }
end

local function makeTvCrewOffer()
  local sponsor = Rivals.getRivalByArchetype("luxury")
  return {
    id = Rivals.nextId(),
    kind = "tv_crew",
    badge = "TV CREW",
    title = string.format("TV Audit (%dd, 0 deaths)", TV_CREW_DAYS),
    summary = string.format("0 deaths for %dd (+15%% patient buzz): +%s and +%d Rep (death: %d Rep).",
      TV_CREW_DAYS, Rivals.formatCash(TV_CREW_CASH), TV_CREW_REP_WIN, TV_CREW_REP_FAIL),
    sponsor_id = sponsor.id,
    sponsor_name = "Medical TV Network",
    payout = TV_CREW_CASH,
    rep_win = TV_CREW_REP_WIN,
    rep_fail = TV_CREW_REP_FAIL,
    cost = 0,
    days_total = TV_CREW_DAYS,
    expires_days = 35,
  }
end

local function makeLiquidationOffer(world, hospital, force_subtype)
  local machines = countActiveMachines(world, hospital)
  local can_rsch = Rivals.hasActiveResearch(hospital)
  local subtype = force_subtype
  if not subtype then
    if #machines > 0 and (not can_rsch or math.random(1, 100) <= 60) then
      subtype = "machine_refurb"
    elseif can_rsch then
      subtype = "research_parts"
    else
      subtype = "machine_refurb"
    end
  end

  local sponsor = (subtype == "research_parts")
    and Rivals.getRivalByArchetype("research")
    or Rivals.getRivalByArchetype("luxury")
  if subtype == "machine_refurb" then
    local cost = math.floor((1800 + math.random(0, 700)) / 50 + 0.5) * 50
    return {
      id = Rivals.nextId(),
      kind = "liquidation",
      subtype = "machine_refurb",
      badge = "AUCTION",
      title = string.format("+25%% Machine Refurb (%s)", Rivals.formatCash(cost)),
      summary = string.format("Pay %s to refurbish all hospital machines (+25%% strength, 0 wear).", Rivals.formatCash(cost)),
      sponsor_id = sponsor.id,
      sponsor_name = sponsor.name,
      payout = 0,
      cost = cost,
      days_total = 0,
      expires_days = 30,
    }
  else
    local cost = math.floor((1600 + math.random(0, 550)) / 50 + 0.5) * 50
    return {
      id = Rivals.nextId(),
      kind = "liquidation",
      subtype = "research_parts",
      badge = "AUCTION",
      title = string.format("Research Surplus (%s)", Rivals.formatCash(cost)),
      summary = string.format("Pay %s for bulk discounted rival research data injection.", Rivals.formatCash(cost)),
      sponsor_id = sponsor.id,
      sponsor_name = sponsor.name,
      payout = 0,
      cost = cost,
      days_total = 0,
      expires_days = 30,
    }
  end
end

-- Populate offers cleanly up to MAX_AVAILABLE_OFFERS ensuring variety across all 4 types
function M.generateOffers(world, announce, force_refresh)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return 0 end

  local st = Rivals.getState(w)
  if force_refresh then
    st.offers = {}
  end

  local added = 0
  local kinds = { "overflow", "clinical_trial", "tv_crew", "liquidation" }
  for _, kind in ipairs(kinds) do
    if #st.offers >= MAX_AVAILABLE_OFFERS then break end
    if not hasOfferKind(st, kind) then
      local offer = nil
      if kind == "overflow" then
        offer = makeOverflowOffer(w, hosp)
      elseif kind == "clinical_trial" then
        offer = makeClinicalTrialOffer(w, hosp)
      elseif kind == "tv_crew" then
        if not hasActiveKind(st, "tv_crew") then
          offer = makeTvCrewOffer()
        end
      elseif kind == "liquidation" then
        offer = makeLiquidationOffer(w, hosp)
      end
      if offer then
        st.offers[#st.offers + 1] = offer
        added = added + 1
      end
    end
  end

  -- Fill remaining slot if TV crew was already active
  if #st.offers < MAX_AVAILABLE_OFFERS then
    local extra = makeLiquidationOffer(w, hosp, "research_parts")
    if extra then
      st.offers[#st.offers + 1] = extra
      added = added + 1
    end
  end

  if added > 0 and announce and w.ui then
    ModLoader.notify(w.ui, string.format(
      "New Medical Market contracts available (%d offers)! Press Ctrl+Shift+M to review.",
      #st.offers
    ))
  end

  if added > 0 or force_refresh then
    Rivals.notifyChanged()
  end
  return added
end

function M.refreshOffersOnDemand(ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  if not w then return false end
  local added = M.generateOffers(w, false, true)
  local st = Rivals.getState(w)
  local m = Rivals.getDateTuple(w)
  st.last_refresh_month = m
  Rivals.addLog("MARKET", string.format("Refreshed contract board (%d new offers).", added), w)
  if u and u.playSound then
    pcall(u.playSound, u, "selectx.wav")
  end
  Rivals.notifyChanged()
  return true
end

--------------------------------------------------------------------------------
-- Contract Acceptance & Execution
--------------------------------------------------------------------------------

local function collectValidSpawnPoints(world)
  local raw = world.spawn_points
  if (type(raw) ~= "table" or #raw == 0) and type(world.calculateSpawnTiles) == "function" then
    local ok, computed = pcall(world.calculateSpawnTiles, world)
    if ok and type(computed) == "table" then
      raw = computed
    end
  end
  local valid = {}
  local map_w = (world.map and world.map.width) or 9999
  local map_h = (world.map and world.map.height) or 9999
  if type(raw) == "table" then
    for _, sp in ipairs(raw) do
      if type(sp) == "table" and type(sp.x) == "number" and type(sp.y) == "number"
          and sp.x >= 1 and sp.x <= map_w and sp.y >= 1 and sp.y <= map_h then
        valid[#valid + 1] = sp
      end
    end
  end
  return valid
end

local function executeOverflowTransfer(offer, w, hosp, u)
  if not hosp:hasReceptionDesk(true) then
    local msg = "Build and staff a Reception Desk before accepting Overflow Transfer patients."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end
  local cur_patients = (hosp.patients and #hosp.patients) or 0
  if cur_patients >= MAX_OVERFLOW_HOSPITAL_PATIENTS then
    local msg = string.format("Hospital is at crowd limit (%d+ patients) - clear queues before accepting Overflow Transfers.",
      MAX_OVERFLOW_HOSPITAL_PATIENTS)
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local spawns = collectValidSpawnPoints(w)
  if #spawns == 0 then
    local msg = "No valid map spawn points available to receive transfer patients."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local disease = findDiseaseObject(w, hosp, offer.disease_id)
  if not disease then
    local msg = "Target disease is not available on this level."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local SpawnActionCls = rawget(_G, "SpawnAction")
  if not SpawnActionCls then
    return false, "SpawnAction unavailable."
  end

  local room_left = math.max(1, MAX_OVERFLOW_HOSPITAL_PATIENTS - cur_patients)
  local to_spawn = math.min(offer.patient_count or 5, room_left)
  local spawned = 0
  for i = 1, to_spawn do
    local sp = spawns[((i - 1) % #spawns) + 1]
    local ok_ent, patient = pcall(w.newEntity, w, "Patient", 2, 1)
    if ok_ent and patient then
      local ok_init = pcall(function()
        patient:setDisease(disease)
        patient:setNextAction(SpawnActionCls("spawn", sp))
        patient:setHospital(hosp)
      end)
      if ok_init then
        spawned = spawned + 1
      end
    end
  end

  if spawned == 0 then
    return false, "Failed to spawn transfer patients."
  end

  if not w.free_build_mode then
    hosp:receiveMoney(offer.payout, "Overflow Transfer: " .. offer.disease_name)
  end
  local st = Rivals.getState(w)
  st.contracts_completed = st.contracts_completed + 1
  st.total_contract_earnings = st.total_contract_earnings + offer.payout

  local rival = Rivals.getRival(offer.sponsor_id)
  if rival then
    rival.cash = math.max(1000, rival.cash - offer.payout)
  end
  Rivals.syncToAIHospitals(w)

  local msg = string.format("Overflow Transfer accepted! Received %s upfront - %d %s patients arriving now!",
    Rivals.formatCash(offer.payout), spawned, offer.disease_name)
  Rivals.addLog("CONTRACT", msg, w)
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, msg)
  end
  Rivals.emitFloatingText("+" .. Rivals.formatCash(offer.payout) .. " TRANSFER!", "gold", w)
  return true, spawned
end

local function executeLiquidationAuction(offer, w, hosp, u)
  if not w.free_build_mode and (hosp.balance or 0) < offer.cost then
    local msg = string.format("Need %s to win this Equipment Liquidation Auction.", Rivals.formatCash(offer.cost))
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local st = Rivals.getState(w)
  if offer.subtype == "machine_refurb" then
    local machines = countActiveMachines(w, hosp)
    if #machines == 0 then
      local msg = "No active hospital machines found to refurbish yet."
      if u then ModLoader.notify(u, msg) end
      return false, msg
    end

    if not w.free_build_mode then
      hosp:spendMoney(offer.cost, "Equipment Liquidation Refurb")
    end

    local gbv = w.map and w.map.level_config and w.map.level_config.gbv
    local max_strength = (gbv and tonumber(gbv.MaxObjectStrength)) or 20
    local refurbished = 0

    for _, entry in ipairs(machines) do
      local m = entry.machine
      local room = entry.room
      if not room.crashed and not m.crashed then
        local cur_str = tonumber(m.strength) or 8
        local boosted = math.max(cur_str + 2, math.ceil(cur_str * 1.25))
        m.strength = math.min(math.max(max_strength, cur_str), boosted)
        m.times_used = 0
        -- Clear smoke safely without invoking vanilla's strength_reducible bug
        if m.smokeInfo then
          pcall(m.smokeInfo.setTile, m.smokeInfo, nil)
          m.smokeInfo = nil
        end
        -- Only drop queued repair tasks if no handyman is actively mid-repair (avoids stranding an assigned handyman)
        if not m.repairing then
          if m.removeHandymanRepairTask then
            pcall(m.removeHandymanRepairTask, m)
          end
          if w.dispatcher and w.dispatcher.dropFromQueue then
            pcall(w.dispatcher.dropFromQueue, w.dispatcher, m)
          end
          if room and room.manual_repair and m.removeRepairingStatus then
            pcall(m.removeRepairingStatus, m)
          end
        end
        if m.updateDynamicInfo then
          pcall(m.updateDynamicInfo, m)
        end
        refurbished = refurbished + 1
      end
    end

    st.contracts_completed = st.contracts_completed + 1
    local rival = Rivals.getRival(offer.sponsor_id)
    if rival then rival.cash = rival.cash + offer.cost end
    Rivals.syncToAIHospitals(w)

    local msg = string.format("Liquidation won (%s)! Refurbished %d hospital machine(s) with +25%% strength!",
      Rivals.formatCash(offer.cost), refurbished)
    Rivals.addLog("AUCTION", msg, w)
    if u then
      if u.playSound then pcall(u.playSound, u, "YesX.wav") end
      ModLoader.notify(u, msg)
    end
    Rivals.emitFloatingText("MACHINES +25%!", "cyan", w)
    return true, refurbished
  else
    if not Rivals.hasActiveResearch(hosp) then
      local msg = "All research categories are already finished - no surplus research needed."
      if u then ModLoader.notify(u, msg) end
      return false, msg
    end

    if not w.free_build_mode then
      hosp:spendMoney(offer.cost, "Equipment Liquidation Research")
    end
    hosp.research:addResearchPoints(LIQUIDATION_RESEARCH_POINTS)
    st.contracts_completed = st.contracts_completed + 1
    local rival = Rivals.getRival(offer.sponsor_id)
    if rival then rival.cash = rival.cash + offer.cost end
    Rivals.syncToAIHospitals(w)

    local msg = string.format("Liquidation won (%s)! Bulk surplus data injected into your active research!",
      Rivals.formatCash(offer.cost))
    Rivals.addLog("AUCTION", msg, w)
    if u then
      if u.playSound then pcall(u.playSound, u, "YesX.wav") end
      ModLoader.notify(u, msg)
    end
    Rivals.emitFloatingText("SURPLUS RESEARCH!", "cyan", w)
    return true
  end
end

function M.acceptOffer(offer_id, ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then
    return false, "Hospital not available."
  end

  local st = Rivals.getState(w)
  local idx, offer = nil, nil
  for i, o in ipairs(st.offers) do
    if o.id == offer_id then
      idx = i
      offer = o
      break
    end
  end
  if not offer then
    return false, "Offer is no longer available."
  end

  -- Instant contracts execute immediately
  if offer.kind == "overflow" then
    local ok, res = executeOverflowTransfer(offer, w, hosp, u)
    if ok then
      table.remove(st.offers, idx)
      Rivals.notifyChanged()
    end
    return ok, res
  elseif offer.kind == "liquidation" then
    local ok, res = executeLiquidationAuction(offer, w, hosp, u)
    if ok then
      table.remove(st.offers, idx)
      Rivals.notifyChanged()
    end
    return ok, res
  end

  -- Timed active contracts (clinical_trial, tv_crew)
  if #st.active_contracts >= MAX_ACTIVE_CONTRACTS then
    local msg = string.format("Active contract limit reached (%d max). Complete one first.", MAX_ACTIVE_CONTRACTS)
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end
  if offer.kind == "tv_crew" and hasActiveKind(st, "tv_crew") then
    local msg = "A TV Documentary Crew is already filming in your hospital."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local active = {
    id = offer.id,
    kind = offer.kind,
    badge = offer.badge,
    title = offer.title,
    sponsor_id = offer.sponsor_id,
    sponsor_name = offer.sponsor_name,
    disease_id = offer.disease_id,
    disease_name = offer.disease_name,
    target_cures = offer.target_cures or 0,
    cured_so_far = 0,
    deaths_so_far = 0,
    payout = offer.payout or 0,
    rep_win = offer.rep_win or 0,
    rep_fail = offer.rep_fail or 0,
    days_total = offer.days_total or 45,
    days_left = offer.days_total or 45,
  }
  st.active_contracts[#st.active_contracts + 1] = active
  table.remove(st.offers, idx)

  local msg
  if active.kind == "clinical_trial" then
    msg = string.format("Clinical Trial started! Cure %d %s patients within %d days for %s + %d%% effectiveness!",
      active.target_cures, active.disease_name, active.days_left, Rivals.formatCash(active.payout), TRIAL_EFFECTIVENESS_BOOST)
  else
    refreshWorldSpawnDates(w)
    msg = string.format("TV Documentary Crew now filming (+15%% arrival buzz)! Survive %d days with 0 deaths for %s and +%d Rep!",
      active.days_left, Rivals.formatCash(active.payout), active.rep_win)
  end
  Rivals.addLog("CONTRACT", msg, w)
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, msg)
  end
  Rivals.notifyChanged()
  return true, active
end

function M.declineOffer(offer_id, ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local st = Rivals.getState(w)
  for i, o in ipairs(st.offers) do
    if o.id == offer_id then
      table.remove(st.offers, i)
      Rivals.addLog("MARKET", "Declined offer: " .. o.title, w)
      if u and u.playSound then
        pcall(u.playSound, u, "selectx.wav")
      end
      Rivals.notifyChanged()
      return true
    end
  end
  return false
end

--------------------------------------------------------------------------------
-- Live Gameplay Hooks: Patient Cured, Patient Death, Daily/Monthly Progression
--------------------------------------------------------------------------------

function M.onPatientCured(hospital, patient)
  if not hospital or not hospital:isPlayerHospital() or not patient or patient.is_debug then
    return
  end
  local w = hospital.world
  local st = Rivals.getState(w)
  if not st or #st.active_contracts == 0 then return end

  local disease_id = patient.disease and patient.disease.id
  if not disease_id then return end

  local changed = false
  for i = #st.active_contracts, 1, -1 do
    local c = st.active_contracts[i]
    if c.kind == "clinical_trial" and c.disease_id == disease_id then
      c.cured_so_far = (c.cured_so_far or 0) + 1
      changed = true
      if c.cured_so_far >= c.target_cures then
        -- Clinical Trial COMPLETE!
        if not w.free_build_mode then
          hospital:receiveMoney(c.payout, "Clinical Trial Grant: " .. c.disease_name)
        end
        local cb = hospital.disease_casebook and hospital.disease_casebook[c.disease_id]
        local old_eff = 90
        local new_eff = 100
        if cb then
          old_eff = math.floor(tonumber(cb.cure_effectiveness) or 90)
          new_eff = math.min(100, old_eff + TRIAL_EFFECTIVENESS_BOOST)
          cb.cure_effectiveness = new_eff
        end
        st.contracts_completed = st.contracts_completed + 1
        st.total_contract_earnings = st.total_contract_earnings + c.payout
        table.remove(st.active_contracts, i)

        local msg = string.format("Clinical Trial COMPLETE! Earned %s and %s effectiveness boosted %d%% to %d%%!",
          Rivals.formatCash(c.payout), c.disease_name, old_eff, new_eff)
        Rivals.addLog("TRIAL", msg, w)
        if ModLoader and type(ModLoader.emit) == "function" then
          ModLoader.emit("gazette_news", {
            tag = "TRIAL",
            headline = string.format("%s CURE BREAKTHROUGH (%d%%)!", (c.disease_name or "CURE"):upper(), new_eff),
            body = msg,
            is_major = true,
          })
        end
        if w and w.ui then
          if w.ui.playSound then pcall(w.ui.playSound, w.ui, "cheer.wav") end
          ModLoader.notify(w.ui, msg)
        end
        Rivals.emitFloatingText("+" .. Rivals.formatCash(c.payout) .. " TRIAL WON!", "gold", w, patient)
      end
    end
  end

  if changed then
    Rivals.notifyChanged()
  end
end

function M.onPatientDeath(hospital, patient)
  if not hospital or not hospital:isPlayerHospital() or not patient or patient.is_debug then
    return
  end
  local w = hospital.world
  local st = Rivals.getState(w)
  if not st or #st.active_contracts == 0 then return end

  local changed = false
  for i = #st.active_contracts, 1, -1 do
    local c = st.active_contracts[i]
    if c.kind == "tv_crew" then
      c.deaths_so_far = (c.deaths_so_far or 0) + 1
      st.contracts_failed = st.contracts_failed + 1
      table.remove(st.active_contracts, i)
      changed = true

      local rep_hit = c.rep_fail or TV_CREW_REP_FAIL
      if hospital.unconditionalChangeReputation then
        hospital:unconditionalChangeReputation(rep_hit)
      end
      refreshWorldSpawnDates(w)
      local msg = string.format("TV Documentary DISASTER! A patient died on camera (%d Reputation)!", rep_hit)
      Rivals.addLog("TV CREW", msg, w)
      if ModLoader and type(ModLoader.emit) == "function" then
        ModLoader.emit("gazette_news", {
          tag = "TV CREW",
          headline = "TV CREW FILMS SHOCKING WARD BLUNDER!",
          body = msg,
          is_major = true,
        })
      end
      if w and w.ui then
        if w.ui.playSound then pcall(w.ui.playSound, w.ui, "wrong2.wav") end
        ModLoader.notify(w.ui, msg)
      end
      Rivals.emitFloatingText("TV AUDIT FAILED!", "red", w, patient)
    end
  end

  if changed then
    Rivals.notifyChanged()
  end
end

function M.onEndDay(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return end

  local st = Rivals.getState(w)
  local changed = false

  -- Advance active contract timers
  for i = #st.active_contracts, 1, -1 do
    local c = st.active_contracts[i]
    c.days_left = (c.days_left or 1) - 1
    changed = true
    if c.days_left <= 0 then
      if c.kind == "tv_crew" and (c.deaths_so_far or 0) == 0 then
        -- TV Documentary SUCCESS!
        if not w.free_build_mode then
          hosp:receiveMoney(c.payout, "TV Documentary Bonus")
        end
        if hosp.unconditionalChangeReputation then
          hosp:unconditionalChangeReputation(c.rep_win or TV_CREW_REP_WIN)
        end
        st.contracts_completed = st.contracts_completed + 1
        st.total_contract_earnings = st.total_contract_earnings + c.payout
        table.remove(st.active_contracts, i)
        refreshWorldSpawnDates(w)

        local msg = string.format("TV Documentary AIRED! Zero deaths during filming: +%s and +%d Reputation!",
          Rivals.formatCash(c.payout), c.rep_win or TV_CREW_REP_WIN)
        Rivals.addLog("TV CREW", msg, w)
        if ModLoader and type(ModLoader.emit) == "function" then
          ModLoader.emit("gazette_news", {
            tag = "TV CREW",
            headline = "HIT MEDICAL DOCUMENTARY PRAISES HOSPITAL!",
            body = msg,
            is_major = true,
          })
        end
        if w.ui then
          if w.ui.playSound then pcall(w.ui.playSound, w.ui, "cheer.wav") end
          ModLoader.notify(w.ui, msg)
        end
        Rivals.emitFloatingText("+" .. Rivals.formatCash(c.payout) .. " TV HIT!", "gold", w)
      else
        -- Clinical trial expired
        st.contracts_failed = st.contracts_failed + 1
        table.remove(st.active_contracts, i)
        local msg = string.format("Contract expired: %s (%d of %d cured).",
          c.title or "Clinical Trial", c.cured_so_far or 0, c.target_cures or 0)
        Rivals.addLog("CONTRACT", msg, w)
        if w.ui then
          ModLoader.notify(w.ui, msg)
        end
      end
    end
  end

  -- Expire stale unaccepted offers cleanly
  for i = #st.offers, 1, -1 do
    local o = st.offers[i]
    o.expires_days = (o.expires_days or 30) - 1
    if o.expires_days <= 0 then
      table.remove(st.offers, i)
      changed = true
    end
  end

  if changed then
    Rivals.notifyChanged()
  end
end

function M.onEndMonth(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w then return end
  M.generateOffers(w, true, false)
end

return M
