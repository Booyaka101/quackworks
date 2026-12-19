-- Roguelite Draft Climb: Core Engine, Tech-Tree Lock, Relics, Stages & Persistence
-- 100% strict.lua and persistance.lua compliant:
--   - Zero custom fields or closures ever stored on World, Hospital, Entity, or GameUI.
--   - All runtime state kept in module-local tables and persisted via ModLoader.saveData.

local Data = ModLoader.requireModFile("mode_roguelite_draft", "data.lua")
local TH_ok, TH = pcall(require, "TH")

local MOD_ID = "mode_roguelite_draft"
local MODE_ID = "roguelite_draft"
local SAVE_FILE = "runs.lua"
local MAX_SNAPSHOTS = 40

local function unwrapStr(val, fallback)
  if ModLoader and ModLoader.unwrapString then
    return ModLoader.unwrapString(val, fallback)
  end
  if val == nil then return fallback end
  if type(val) == "string" then return val end
  if type(val) == "userdata" and TH_ok and TH and TH.stringProxy and TH.stringProxy._unwrap then
    local ok, unwrapped = pcall(TH.stringProxy._unwrap, val)
    if ok and type(unwrapped) == "string" then
      return unwrapped
    end
  end
  return tostring(val)
end

local M = {}

local store = {
  best_stage = 1,
  best_cures = 0,
  snapshot_seq = 0,
  snapshots = {},
}

local state = nil
local baseline = nil
local current_level_key = nil
local hooks_installed = false
local doubled_vips = setmetatable({}, { __mode = "k" })

local ui_callbacks = {
  onStateChanged = nil,
  onOpenDraft = nil,
  onCloseAllDialogs = nil,
}

function M.setUICallbacks(cbs)
  if type(cbs) == "table" then
    ui_callbacks.onStateChanged = cbs.onStateChanged
    ui_callbacks.onOpenDraft = cbs.onOpenDraft
    ui_callbacks.onCloseAllDialogs = cbs.onCloseAllDialogs
  end
end

local function isGameplayWorld(world)
  if not world or not world.map then return false end
  if world.map.level_number == "MAP EDITOR" then return false end
  if world.ui and ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(world.ui) then
    return false
  end
  return true
end

function M.isModeActive()
  if not state or not state.active then return false end
  if not (ModLoader and ModLoader.isGameModeActive and ModLoader.isGameModeActive(MODE_ID)) then
    return false
  end
  local app = rawget(_G, "TheApp")
  if app and app.ui and ModLoader.isMapEditor and ModLoader.isMapEditor(app.ui) then
    return false
  end
  return true
end

local function emitFloating(text, color, entity)
  if ModLoader and ModLoader.emit then
    ModLoader.emit("floating_text", {
      text = text,
      color = color or "gold",
      entity = entity,
      category = "cross_mod",
    })
  end
end

local function emitGazette(headline, summary)
  if ModLoader and ModLoader.emit then
    ModLoader.emit("gazette_news", {
      source = MOD_ID,
      category = MODE_ID,
      headline = headline,
      body = summary,
      summary = summary,
    })
  end
end

local function notifyUI()
  if ui_callbacks.onStateChanged then
    ui_callbacks.onStateChanged()
  end
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
end

local function makeDefaultState()
  return {
    active = true,
    stage = 1,
    stage_goal = Data.getStageGoal(1),
    stage_cures = 0,
    total_cures = 0,
    days_until_draft = Data.TIMER_DRAFT_DAYS,
    draft_number = 1,
    pending_drafts = { "pack" },
    rerolls_left = 1,
    current_choices = nil,
    unlocked_rooms = {
      gp = true,
      staff_room = true,
      toilets = true,
    },
    drafted_packs = {},
    relics = {},
    miracle_applied = {},
    grant_days_left = 30,
    blueprints_applied = false,
  }
end

local function sanitizeState(raw)
  local s = makeDefaultState()
  if type(raw) ~= "table" then return s end
  s.active = raw.active ~= false
  s.stage = math.max(1, math.floor(tonumber(raw.stage) or 1))
  s.stage_goal = math.max(1, math.floor(tonumber(raw.stage_goal) or Data.getStageGoal(s.stage)))
  s.stage_cures = math.max(0, math.floor(tonumber(raw.stage_cures) or 0))
  s.total_cures = math.max(0, math.floor(tonumber(raw.total_cures) or 0))
  s.days_until_draft = math.max(1, math.floor(tonumber(raw.days_until_draft) or Data.TIMER_DRAFT_DAYS))
  s.draft_number = math.max(1, math.floor(tonumber(raw.draft_number) or 1))
  s.rerolls_left = math.max(0, math.min(1, math.floor(tonumber(raw.rerolls_left) or 1)))
  s.grant_days_left = math.max(1, math.floor(tonumber(raw.grant_days_left) or 30))
  s.blueprints_applied = raw.blueprints_applied == true

  s.pending_drafts = {}
  if type(raw.pending_drafts) == "table" then
    for _, kind in ipairs(raw.pending_drafts) do
      if kind == "pack" or kind == "relic" then
        s.pending_drafts[#s.pending_drafts + 1] = kind
      end
    end
  end

  if type(raw.unlocked_rooms) == "table" then
    s.unlocked_rooms = {}
    for k, v in pairs(raw.unlocked_rooms) do
      if type(k) == "string" and v == true then
        s.unlocked_rooms[k] = true
      end
    end
  end
  for starter_id in pairs(Data.CORE_STARTER_ROOMS) do
    s.unlocked_rooms[starter_id] = true
  end

  if type(raw.drafted_packs) == "table" then
    for k, v in pairs(raw.drafted_packs) do
      if type(k) == "string" and Data.PACK_BY_ID[k] and v == true then
        s.drafted_packs[k] = true
      end
    end
  end

  if type(raw.relics) == "table" then
    for k, v in pairs(raw.relics) do
      if type(k) == "string" and Data.RELIC_BY_ID[k] and v == true then
        s.relics[k] = true
      end
    end
  end

  if type(raw.miracle_applied) == "table" then
    for k, v in pairs(raw.miracle_applied) do
      if type(k) == "string" and v == true then
        s.miracle_applied[k] = true
      end
    end
  end

  if type(raw.current_choices) == "table" and #raw.current_choices == 3 then
    local valid = true
    local choices = {}
    for i = 1, 3 do
      local c = raw.current_choices[i]
      if type(c) == "table" and type(c.kind) == "string" and type(c.id) == "string" then
        choices[i] = { kind = c.kind, id = c.id }
      else
        valid = false
        break
      end
    end
    if valid then
      s.current_choices = choices
    end
  end

  return s
end

local function cloneStateForSave(s, seq)
  local pending = {}
  for i, k in ipairs(s.pending_drafts or {}) do
    pending[i] = k
  end
  local rooms = {}
  for k, v in pairs(s.unlocked_rooms or {}) do
    if v then rooms[k] = true end
  end
  local packs = {}
  for k, v in pairs(s.drafted_packs or {}) do
    if v then packs[k] = true end
  end
  local relics = {}
  for k, v in pairs(s.relics or {}) do
    if v then relics[k] = true end
  end
  local miracle = {}
  for k, v in pairs(s.miracle_applied or {}) do
    if v then miracle[k] = true end
  end
  local choices = nil
  if type(s.current_choices) == "table" and #s.current_choices > 0 then
    choices = {}
    for i, c in ipairs(s.current_choices) do
      choices[i] = { kind = c.kind, id = c.id }
    end
  end

  return {
    seq = seq,
    active = s.active,
    stage = s.stage,
    stage_goal = s.stage_goal,
    stage_cures = s.stage_cures,
    total_cures = s.total_cures,
    days_until_draft = s.days_until_draft,
    draft_number = s.draft_number,
    pending_drafts = pending,
    rerolls_left = s.rerolls_left,
    current_choices = choices,
    unlocked_rooms = rooms,
    drafted_packs = packs,
    relics = relics,
    miracle_applied = miracle,
    grant_days_left = s.grant_days_left,
    blueprints_applied = s.blueprints_applied,
  }
end

local function computeLevelKey(world)
  if not world or not world.map then return nil end
  if world.map.level_number == "MAP EDITOR" then return nil end
  local lvl = unwrapStr(world.map.level_number, "unknown")
  local name = unwrapStr(world.map.level_name, "")
  local hosp = world.hospitals and world.hospitals[1]
  local hname = (hosp and unwrapStr(hosp.name, "")) or ""
  return lvl .. "|" .. name .. "|" .. hname
end

local function computeLegacySnapshotKey(world, level_key)
  local lk = level_key or computeLevelKey(world)
  if not lk then return nil end
  local app = rawget(_G, "TheApp")
  local w = world or (app and app.world)
  if w and w.game_date and w.game_date.monthOfGame and w.game_date.dayOfMonth then
    local y = (w.game_date.year and w.game_date:year()) or 1
    local m = w.game_date:monthOfGame()
    local d = w.game_date:dayOfMonth()
    return string.format("%s@%d:%d:%d", lk, y, m, d)
  end
  return lk .. "@0:0:0"
end

local function computeSnapshotKey(world, level_key)
  local app = rawget(_G, "TheApp")
  local w = world or (app and app.world)
  if w and ModLoader and type(ModLoader.getWorldSnapshotKey) == "function" then
    return ModLoader.getWorldSnapshotKey(w)
  end
  return computeLegacySnapshotKey(w, level_key)
end

local function pruneSnapshots()
  local keys = {}
  for k, v in pairs(store.snapshots) do
    if type(v) == "table" then
      keys[#keys + 1] = { key = k, seq = tonumber(v.seq) or 0 }
    else
      store.snapshots[k] = nil
    end
  end
  if #keys <= MAX_SNAPSHOTS then return end
  table.sort(keys, function(a, b) return a.seq < b.seq end)
  local remove_count = #keys - MAX_SNAPSHOTS
  for i = 1, remove_count do
    store.snapshots[keys[i].key] = nil
  end
end

local function loadStore()
  local data = ModLoader.loadData(MOD_ID, SAVE_FILE)
  if type(data) ~= "table" then return end
  store.best_stage = math.max(1, math.floor(tonumber(data.best_stage) or 1))
  store.best_cures = math.max(0, math.floor(tonumber(data.best_cures) or 0))
  store.snapshot_seq = math.max(0, math.floor(tonumber(data.snapshot_seq) or 0))
  store.snapshots = {}
  if type(data.snapshots) == "table" then
    for k, v in pairs(data.snapshots) do
      if type(k) == "string" and type(v) == "table" then
        store.snapshots[k] = v
      end
    end
  end
end

function M.saveStore(save_snapshot)
  if state then
    store.best_stage = math.max(store.best_stage or 1, state.stage or 1)
    store.best_cures = math.max(store.best_cures or 0, state.total_cures or 0)
    if save_snapshot and M.isModeActive() then
      local app = rawget(_G, "TheApp")
      local w = app and app.world
      if isGameplayWorld(w) then
        local snap_key = computeSnapshotKey(w, current_level_key)
        if snap_key then
          store.snapshot_seq = (store.snapshot_seq or 0) + 1
          store.snapshots[snap_key] = cloneStateForSave(state, store.snapshot_seq)
          pruneSnapshots()
        end
      end
    end
  end
  ModLoader.saveData(MOD_ID, store, SAVE_FILE)
end

function M.getState()
  return state
end

function M.getBestStage()
  return store.best_stage or 1
end

function M.getBestCures()
  return store.best_cures or 0
end

function M.hasRelic(relic_id)
  return state ~= nil and state.relics ~= nil and state.relics[relic_id] == true
end

function M.getRelicCount()
  if not state or not state.relics then return 0 end
  local n = 0
  for _, v in pairs(state.relics) do
    if v then n = n + 1 end
  end
  return n
end

function M.isRoomUnlocked(room_id)
  return state ~= nil and state.unlocked_rooms ~= nil and state.unlocked_rooms[room_id] == true
end

--------------------------------------------------------------------------------
-- Baseline Capture & Restoration (Zero Classic Mode Leaks)
--------------------------------------------------------------------------------

local function captureBaseline(world, hospital)
  if not world or not hospital then return end
  if baseline and baseline.world == world then return end

  local orig_diseases = {}
  if type(world.available_diseases) == "table" then
    for _, d in ipairs(world.available_diseases) do
      if type(d) == "table" and d.id then
        orig_diseases[#orig_diseases + 1] = d
      end
    end
  end

  local room_disc = {}
  local room_cost = {}
  local rp = hospital.research and hospital.research.research_progress
  if type(hospital.room_discoveries) == "table" then
    for room_id, disc in pairs(hospital.room_discoveries) do
      room_disc[room_id] = disc.is_discovered == true
      if rp and disc.room and rp[disc.room] and type(rp[disc.room].build_cost) == "number" then
        room_cost[room_id] = rp[disc.room].build_cost
      end
    end
  end

  local obj_disc = {}
  if type(rp) == "table" then
    for key, prog in pairs(rp) do
      if type(key) == "table" and key.thob and key.id and type(prog) == "table" and prog.discovered ~= nil then
        obj_disc[key.id] = prog.discovered == true
      end
    end
  end

  local disease_eff = {}
  if type(hospital.disease_casebook) == "table" then
    for did, entry in pairs(hospital.disease_casebook) do
      if type(entry) == "table" and type(entry.cure_effectiveness) == "number" then
        disease_eff[did] = entry.cure_effectiveness
      end
    end
  end

  baseline = {
    world = world,
    hospital = hospital,
    original_diseases = orig_diseases,
    room_discovered = room_disc,
    object_discovered = obj_disc,
    room_build_cost = room_cost,
    disease_cure_eff = disease_eff,
  }
end

local function restoreBaseline(world, hospital)
  if not baseline then return end
  local w = world or baseline.world
  local h = hospital or baseline.hospital
  if not w or not h then return end

  if type(w.available_diseases) == "table" and type(baseline.original_diseases) == "table" then
    for k in pairs(w.available_diseases) do
      w.available_diseases[k] = nil
    end
    for _, d in ipairs(baseline.original_diseases) do
      w.available_diseases[#w.available_diseases + 1] = d
      w.available_diseases[d.id] = d
    end
  end

  local rp = h.research and h.research.research_progress
  if type(h.room_discoveries) == "table" then
    for room_id, disc in pairs(h.room_discoveries) do
      if baseline.room_discovered[room_id] ~= nil then
        disc.is_discovered = baseline.room_discovered[room_id]
      end
      if rp and disc.room and rp[disc.room] and baseline.room_build_cost[room_id] ~= nil then
        rp[disc.room].build_cost = baseline.room_build_cost[room_id]
      end
    end
  end

  if type(rp) == "table" then
    for key, prog in pairs(rp) do
      if type(key) == "table" and key.thob and key.id and type(prog) == "table"
          and baseline.object_discovered[key.id] ~= nil then
        prog.discovered = baseline.object_discovered[key.id]
      end
    end
  end

  if type(h.disease_casebook) == "table" then
    for did, orig_eff in pairs(baseline.disease_cure_eff) do
      if h.disease_casebook[did] then
        h.disease_casebook[did].cure_effectiveness = orig_eff
      end
    end
  end

  if w.updateSpawnDates then
    pcall(w.updateSpawnDates, w)
  end
end

--------------------------------------------------------------------------------
-- Tech-Tree Lock & Curable Disease Synchronization
--------------------------------------------------------------------------------

local function isDiseaseCurableWithRooms(disease, unlocked_map)
  if type(disease) ~= "table" or disease.pseudo or disease.only_emergency then
    return false
  end
  local tr = disease.treatment_rooms
  if type(tr) ~= "table" or #tr == 0 then
    return false
  end
  for _, room_id in ipairs(tr) do
    if not unlocked_map[room_id] then
      return false
    end
  end
  return true
end

function M.applyTechTreeLock(world, hospital)
  if not state or not hospital then return end

  -- Keep starter rooms unlocked if present on map
  if type(hospital.room_discoveries) == "table" then
    for starter_id in pairs(Data.CORE_STARTER_ROOMS) do
      if hospital.room_discoveries[starter_id] then
        state.unlocked_rooms[starter_id] = true
      end
    end

    local needed_by_unlocked = {}
    for room_id, disc in pairs(hospital.room_discoveries) do
      local unlocked = state.unlocked_rooms[room_id] == true
      disc.is_discovered = unlocked
      if unlocked and disc.room and type(disc.room.objects_needed) == "table" then
        for obj_id in pairs(disc.room.objects_needed) do
          needed_by_unlocked[obj_id] = true
        end
      end
    end

    local rp = hospital.research and hospital.research.research_progress
    if type(rp) == "table" then
      for key, prog in pairs(rp) do
        if type(key) == "table" and key.thob and key.id and type(prog) == "table" and prog.discovered ~= nil then
          if needed_by_unlocked[key.id] then
            prog.discovered = true
          else
            prog.discovered = false
          end
        end
      end
    end
  end

  -- Refresh UIBuildRoom if currently open
  local ui = world and world.ui
  local UIBuildRoomCls = rawget(_G, "UIBuildRoom")
  if ui and UIBuildRoomCls and ui.getWindow then
    local bwin = ui:getWindow(UIBuildRoomCls)
    if bwin and bwin.updateBuildableRooms then
      bwin:updateBuildableRooms()
    end
  end
end

function M.syncAvailableDiseases(world, hospital)
  if not state or not world then return {} end
  local source = (baseline and baseline.original_diseases) or world.available_diseases or {}
  local curable = {}

  for _, d in ipairs(source) do
    if isDiseaseCurableWithRooms(d, state.unlocked_rooms) then
      curable[#curable + 1] = d
    end
  end

  local ss_engine = ModLoader.isModEnabled and ModLoader.isModEnabled("strange_symptoms")
      and ModLoader.requireModFile("strange_symptoms", "engine.lua")
  if ss_engine and type(ss_engine.buildFilteredAvailableDiseases) == "function" and #curable > 0 then
    curable = ss_engine.buildFilteredAvailableDiseases(curable) or curable
  end

  if type(world.available_diseases) == "table" then
    for k in pairs(world.available_diseases) do
      world.available_diseases[k] = nil
    end
    for i, d in ipairs(curable) do
      world.available_diseases[i] = d
      world.available_diseases[d.id] = d
    end
  end

  return curable
end

local function findNextUnownedPlot(world, hospital)
  if not world or not world.map or not world.map.th or not hospital then return nil end
  local map = world.map
  local th = map.th
  local count = (th.getPlotCount and th:getPlotCount()) or 0
  if count <= 1 then return nil end
  local player_idx = (hospital.getPlayerIndex and hospital:getPlayerIndex()) or 1

  -- Prefer directly purchasable adjacent plots first
  if th.isParcelPurchasable then
    for p = 1, count do
      if th:isParcelPurchasable(p, player_idx) then
        return p
      end
    end
  end
  -- Fallback: any unowned non-empty plot
  for p = 1, count do
    local owner = th.getPlotOwner and th:getPlotOwner(p) or 0
    local tiles = (map.getParcelTileCount and map:getParcelTileCount(p)) or 1
    if owner == 0 and tiles > 0 then
      return p
    end
  end
  return nil
end

local function packWouldEnableCures(world, hospital, pack)
  if not baseline or not baseline.original_diseases or not pack or not pack.rooms then
    return false
  end
  local simulated = {}
  for k, v in pairs(state.unlocked_rooms) do
    if v then simulated[k] = true end
  end
  local added_any = false
  for _, r_id in ipairs(pack.rooms) do
    if hospital.room_discoveries and hospital.room_discoveries[r_id] and not simulated[r_id] then
      simulated[r_id] = true
      added_any = true
    end
  end
  if not added_any then return false end

  for _, d in ipairs(baseline.original_diseases) do
    if isDiseaseCurableWithRooms(d, simulated) and not isDiseaseCurableWithRooms(d, state.unlocked_rooms) then
      return true
    end
  end
  return false
end

function M.getEligiblePacks(world, hospital)
  local result = {}
  if not state or not hospital then return result end
  local discs = hospital.room_discoveries or {}

  for _, pack in ipairs(Data.PACKS) do
    if not state.drafted_packs[pack.id] then
      if pack.is_land_grant then
        if findNextUnownedPlot(world, hospital) ~= nil then
          result[#result + 1] = pack
        end
      else
        local has_new_room = false
        for _, r_id in ipairs(pack.rooms) do
          if discs[r_id] and not state.unlocked_rooms[r_id] then
            has_new_room = true
            break
          end
        end
        if has_new_room then
          result[#result + 1] = pack
        end
      end
    end
  end
  return result
end

function M.getEligibleRelics()
  local result = {}
  if not state then return result end
  for _, relic in ipairs(Data.RELICS) do
    if not state.relics[relic.id] then
      result[#result + 1] = relic
    end
  end
  return result
end

--------------------------------------------------------------------------------
-- Relic Immediate Effects
--------------------------------------------------------------------------------

local function applyBlueprintDiscount(hospital)
  if not state or not hospital or state.blueprints_applied then return end
  local rp = hospital.research and hospital.research.research_progress
  if type(rp) == "table" and type(hospital.room_discoveries) == "table" then
    for _, disc in pairs(hospital.room_discoveries) do
      if disc.room and rp[disc.room] and type(rp[disc.room].build_cost) == "number" then
        rp[disc.room].build_cost = math.max(0, math.round(rp[disc.room].build_cost * 0.75))
      end
    end
  end
  state.blueprints_applied = true
end

local function applyMiracleWard(hospital)
  if not state or not hospital or type(hospital.disease_casebook) ~= "table" then return end
  for did, entry in pairs(hospital.disease_casebook) do
    if type(entry) == "table" and entry.discovered and not entry.pseudo
        and not state.miracle_applied[did] and type(entry.cure_effectiveness) == "number" then
      entry.cure_effectiveness = math.min(100, entry.cure_effectiveness + 20)
      state.miracle_applied[did] = true
    end
  end
end

--------------------------------------------------------------------------------
-- Draft Choice Rolling, Rerolls & Selection
--------------------------------------------------------------------------------

local function shuffleArray(arr)
  for i = #arr, 2, -1 do
    local j = math.random(1, i)
    arr[i], arr[j] = arr[j], arr[i]
  end
end

function M.getCurrentDraftKind()
  if not state or not state.pending_drafts or #state.pending_drafts == 0 then
    return "pack"
  end
  return state.pending_drafts[1]
end

function M.rollChoices(force_reroll, kind_override, is_preview)
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hospital = world and world.hospitals and world.hospitals[1]
  if not state then return {} end

  if not is_preview and not force_reroll and type(state.current_choices) == "table" and #state.current_choices == 3 then
    return state.current_choices
  end

  local kind = kind_override or M.getCurrentDraftKind()
  local eligible_packs = M.getEligiblePacks(world, hospital)
  local eligible_relics = M.getEligibleRelics()

  local chosen = {}
  local used = {}

  local function addCard(card_kind, id)
    local key = card_kind .. ":" .. id
    if not used[key] and #chosen < 3 then
      used[key] = true
      chosen[#chosen + 1] = { kind = card_kind, id = id }
    end
  end

  if kind == "pack" then
    local no_curable_yet = (not world or not world.available_diseases or #world.available_diseases == 0)
    if no_curable_yet then
      local cure_packs = {}
      local other_packs = {}
      for _, p in ipairs(eligible_packs) do
        if packWouldEnableCures(world, hospital, p) then
          cure_packs[#cure_packs + 1] = p
        else
          other_packs[#other_packs + 1] = p
        end
      end
      shuffleArray(cure_packs)
      shuffleArray(other_packs)
      -- Guarantee cure-enabling packs first so Starter Draft #1 never leaves 0 curable diseases!
      for _, p in ipairs(cure_packs) do addCard("pack", p.id) end
      for _, p in ipairs(other_packs) do addCard("pack", p.id) end
    else
      shuffleArray(eligible_packs)
      for _, p in ipairs(eligible_packs) do addCard("pack", p.id) end
    end
    -- Fallback to Relics if fewer than 3 packs remain
    if #chosen < 3 then
      shuffleArray(eligible_relics)
      for _, r in ipairs(eligible_relics) do addCard("relic", r.id) end
    end
  else
    shuffleArray(eligible_relics)
    for _, r in ipairs(eligible_relics) do addCard("relic", r.id) end
    if #chosen < 3 then
      shuffleArray(eligible_packs)
      for _, p in ipairs(eligible_packs) do addCard("pack", p.id) end
    end
  end

  -- Final fallback to repeatable Grants if both Packs and Relics are exhausted
  if #chosen < 3 then
    local grants = {}
    for i, g in ipairs(Data.GRANTS) do grants[i] = g end
    shuffleArray(grants)
    for _, g in ipairs(grants) do addCard("grant", g.id) end
  end

  if not is_preview then
    state.current_choices = chosen
  end
  return chosen
end

local function wrapWords(text, max_len)
  local lines = {}
  local cur = ""
  for word in tostring(text or ""):gmatch("%S+") do
    if cur == "" then
      cur = word
    elseif #cur + 1 + #word <= max_len then
      cur = cur .. " " .. word
    else
      lines[#lines + 1] = cur
      cur = word
    end
  end
  if cur ~= "" then
    lines[#lines + 1] = cur
  end
  return lines
end

local function countNewPackDiseases(world, hospital, pack)
  if not baseline or not baseline.original_diseases or not pack or not pack.rooms or not state then
    return 0, nil
  end
  local simulated = {}
  for k, v in pairs(state.unlocked_rooms) do
    if v then simulated[k] = true end
  end
  for _, r_id in ipairs(pack.rooms) do
    if not hospital or not hospital.room_discoveries or hospital.room_discoveries[r_id] then
      simulated[r_id] = true
    end
  end
  local count = 0
  local first_name = nil
  for _, d in ipairs(baseline.original_diseases) do
    if isDiseaseCurableWithRooms(d, simulated) and not isDiseaseCurableWithRooms(d, state.unlocked_rooms) then
      count = count + 1
      if not first_name then
        first_name = unwrapStr(d.name, d.id)
      end
    end
  end
  return count, first_name
end

function M.describeChoice(choice, hospital, world)
  if not choice then return nil end
  if choice.kind == "pack" then
    local p = Data.PACK_BY_ID[choice.id]
    if not p then return nil end
    local room_labels = {}
    local discs = hospital and hospital.room_discoveries
    for _, r_id in ipairs(p.rooms) do
      if (not discs or discs[r_id]) and (not state or not state.unlocked_rooms[r_id]) then
        room_labels[#room_labels + 1] = Data.getRoomShortName(r_id)
      end
    end

    local lines = {}
    if p.is_land_grant then
      local plot_num = findNextUnownedPlot(world, hospital)
      lines[#lines + 1] = plot_num and ("Plot: Free Plot " .. tostring(plot_num)) or "Plot: Next Free Wing"
      lines[#lines + 1] = "Space: Expand Hospital"
      lines[#lines + 1] = "Bonus: +$" .. Data.formatNumber(p.cash_bonus or 0)
    else
      local r_text = (#room_labels > 0) and table.concat(room_labels, ", ") or p.summary
      local wrapped_rooms = wrapWords("Rooms: " .. r_text, 22)
      for i = 1, math.min(2, #wrapped_rooms) do
        lines[#lines + 1] = wrapped_rooms[i]
      end
      local d_count, first_d = countNewPackDiseases(world, hospital, p)
      if d_count == 1 and first_d then
        lines[#lines + 1] = "Disease: " .. first_d
      elseif d_count > 1 then
        lines[#lines + 1] = string.format("Diseases: %d New", d_count)
      elseif p.id == "diagnostics_cardio" then
        lines[#lines + 1] = "Role: Faster Diagnosis"
      elseif p.id == "surgical_suite" then
        lines[#lines + 1] = "Role: Pairs with Ward"
      else
        lines[#lines + 1] = "Role: Dept Upgrade"
      end
      if (p.cash_bonus or 0) > 0 then
        lines[#lines + 1] = "Bonus: +$" .. Data.formatNumber(p.cash_bonus)
      else
        lines[#lines + 1] = "Bonus: Unlocks Dept"
      end
    end

    local eff = table.concat(lines, " - ")
    return {
      kind = "pack",
      id = p.id,
      badge = p.category,
      title = p.name,
      effect_lines = lines,
      effect = eff,
      flavor = p.flavor,
      accent = p.accent,
    }
  elseif choice.kind == "relic" then
    local r = Data.RELIC_BY_ID[choice.id]
    if not r then return nil end
    local lines = wrapWords("Effect: " .. r.effect, 22)
    if #lines < 4 then
      lines[#lines + 1] = "Type: Permanent Relic"
    end
    return {
      kind = "relic",
      id = r.id,
      badge = r.category,
      title = r.name,
      effect_lines = lines,
      effect = r.effect,
      flavor = r.flavor,
      accent = r.accent,
    }
  elseif choice.kind == "grant" then
    local g = Data.GRANT_BY_ID[choice.id]
    if not g then return nil end
    local lines = wrapWords("Reward: " .. g.effect, 22)
    if #lines < 4 then
      lines[#lines + 1] = "Type: Supply Grant"
    end
    return {
      kind = "grant",
      id = g.id,
      badge = g.category,
      title = g.name,
      effect_lines = lines,
      effect = g.effect,
      flavor = g.flavor,
      accent = g.accent,
    }
  end
  return nil
end

function M.rerollCurrentDraft()
  if not state or (state.rerolls_left or 0) <= 0 then
    return nil
  end
  local old_sig = {}
  if type(state.current_choices) == "table" then
    for _, c in ipairs(state.current_choices) do
      old_sig[c.kind .. ":" .. c.id] = true
    end
  end
  state.rerolls_left = state.rerolls_left - 1
  local choices = M.rollChoices(true)
  -- Try once more if roll produced identical 3 cards and more options exist
  local same = true
  for _, c in ipairs(choices) do
    if not old_sig[c.kind .. ":" .. c.id] then
      same = false
      break
    end
  end
  if same then
    choices = M.rollChoices(true)
  end
  M.saveStore(true)
  notifyUI()
  return choices
end

function M.selectDraftChoice(choice_index, is_test_mode, ui)
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hospital = world and world.hospitals and world.hospitals[1]
  local u = ui or (app and app.ui)

  if is_test_mode then
    if u then
      ModLoader.notify(u, "Roguelite Draft preview only. Clear a Stage or wait 35 days for your next Draft!")
    end
    return true
  end

  if not state or not M.isModeActive() then return false end
  if not state.pending_drafts or #state.pending_drafts == 0 then return false end
  local choices = state.current_choices
  local choice = choices and choices[choice_index]
  if not choice then return false end

  local headline = nil
  local summary = nil
  local popup = nil

  if choice.kind == "pack" then
    local pack = Data.PACK_BY_ID[choice.id]
    if not pack then return false end
    state.drafted_packs[pack.id] = true

    local unlocked_names = {}
    local discs = hospital and hospital.room_discoveries
    for _, r_id in ipairs(pack.rooms) do
      if not discs or discs[r_id] then
        if not state.unlocked_rooms[r_id] then
          state.unlocked_rooms[r_id] = true
          unlocked_names[#unlocked_names + 1] = Data.getRoomShortName(r_id)
        end
      end
    end

    if pack.is_land_grant and world and hospital then
      local plot_num = findNextUnownedPlot(world, hospital)
      if plot_num then
        local player_idx = (hospital.getPlayerIndex and hospital:getPlayerIndex()) or 1
        if world.setPlotOwner then
          world:setPlotOwner(plot_num, player_idx)
        elseif world.map and world.map.setPlotOwner then
          world.map:setPlotOwner(plot_num, player_idx)
        end
        if type(hospital.ownedPlots) == "table" then
          local seen = false
          for _, p in ipairs(hospital.ownedPlots) do
            if p == plot_num then seen = true; break end
          end
          if not seen then
            hospital.ownedPlots[#hospital.ownedPlots + 1] = plot_num
          end
        end
        if world.ui and world.ui.applyTransparency then
          pcall(world.ui.applyTransparency, world.ui)
        end
        unlocked_names[#unlocked_names + 1] = "Plot " .. tostring(plot_num)
      end
    end

    if (pack.cash_bonus or 0) > 0 and hospital and hospital.receiveMoney then
      hospital:receiveMoney(pack.cash_bonus, "Roguelite: " .. pack.name)
    end

    M.applyTechTreeLock(world, hospital)
    M.syncAvailableDiseases(world, hospital)

    local detail = (#unlocked_names > 0) and table.concat(unlocked_names, ", ") or pack.summary
    headline = "ROGUELITE DRAFT: " .. pack.name:upper()
    summary = "Unlocked " .. detail .. " for Stage " .. tostring(state.stage) .. "."
    popup = "UNLOCKED: " .. pack.name:upper() .. "!"
    if u and u.adviser and u.adviser.say then
      pcall(u.adviser.say, u.adviser, "Roguelite Draft: " .. pack.name .. " unlocked (" .. detail .. ")!")
    end

  elseif choice.kind == "relic" then
    local relic = Data.RELIC_BY_ID[choice.id]
    if not relic then return false end
    state.relics[relic.id] = true

    if relic.id == "vip_red_carpet" and hospital and hospital.unconditionalChangeReputation then
      hospital:unconditionalChangeReputation(80)
    elseif relic.id == "gov_grant" then
      state.grant_days_left = 30
    elseif relic.id == "instant_blueprints" then
      applyBlueprintDiscount(hospital)
    elseif relic.id == "miracle_ward" then
      applyMiracleWard(hospital)
    elseif relic.id == "patient_magnet" and world and world.updateSpawnDates then
      pcall(world.updateSpawnDates, world)
    end

    headline = "RELIC EQUIPPED: " .. relic.name:upper()
    summary = relic.effect
    popup = "RELIC: " .. relic.name:upper() .. "!"
    if u and u.adviser and u.adviser.say then
      pcall(u.adviser.say, u.adviser, "Relic equipped: " .. relic.name .. " - " .. relic.effect)
    end

  elseif choice.kind == "grant" then
    local grant = Data.GRANT_BY_ID[choice.id]
    if not grant then return false end
    if grant.id == "grant_treasury" and hospital then
      if hospital.receiveMoney then
        hospital:receiveMoney(3500, "Roguelite: " .. grant.name)
      end
      if hospital.unconditionalChangeReputation then
        hospital:unconditionalChangeReputation(25)
      end
    elseif grant.id == "grant_machinery" and world and hospital then
      if world.entities then
        local MachineCls = rawget(_G, "Machine")
        for _, ent in ipairs(world.entities) do
          if MachineCls and class.is(ent, MachineCls) and ent.hospital == hospital
              and ent.strength and not ent.master then
            ent.strength = math.max(1, math.round(ent.strength * 1.2))
            if ent.updateDynamicInfo then ent:updateDynamicInfo() end
          end
        end
      end
      if hospital.receiveMoney then
        hospital:receiveMoney(1000, "Roguelite: " .. grant.name)
      end
    elseif grant.id == "grant_formula" and hospital then
      if type(hospital.disease_casebook) == "table" then
        for _, entry in pairs(hospital.disease_casebook) do
          if type(entry) == "table" and entry.discovered and not entry.pseudo
              and type(entry.cure_effectiveness) == "number" then
            entry.cure_effectiveness = math.min(100, entry.cure_effectiveness + 10)
          end
        end
      end
      if hospital.receiveMoney then
        hospital:receiveMoney(1500, "Roguelite: " .. grant.name)
      end
    end
    headline = "SUPPLY GRANT: " .. grant.name:upper()
    summary = grant.effect
    popup = grant.name:upper() .. "!"
  end

  table.remove(state.pending_drafts, 1)
  state.draft_number = (state.draft_number or 1) + 1
  state.rerolls_left = 1
  state.current_choices = nil

  if popup then emitFloating(popup, "gold") end
  if headline and summary then emitGazette(headline, summary) end

  M.saveStore(true)
  notifyUI()
  return true
end

--------------------------------------------------------------------------------
-- Stage Clear & Daily Timer Progression
--------------------------------------------------------------------------------

local function queueDraft(kind, reason_msg)
  if not state then return end
  state.pending_drafts[#state.pending_drafts + 1] = kind
  if #state.pending_drafts == 1 then
    state.rerolls_left = 1
    state.current_choices = nil
  end
  if reason_msg then
    emitFloating("DRAFT READY!", "gold")
  end
end

local function handleCureRecorded(hospital)
  if not M.isModeActive() or not state or not hospital or not hospital:isPlayerHospital() then
    return
  end
  state.stage_cures = (state.stage_cures or 0) + 1
  state.total_cures = (state.total_cures or 0) + 1

  if state.stage_cures >= (state.stage_goal or 10) then
    local cleared = state.stage
    state.stage = cleared + 1
    state.stage_cures = state.stage_cures - (state.stage_goal or 10)
    state.stage_goal = Data.getStageGoal(state.stage)
    state.days_until_draft = Data.TIMER_DRAFT_DAYS

    queueDraft("pack", true)
    if state.stage % 2 == 0 then
      queueDraft("relic", false)
    end

    emitFloating("STAGE " .. tostring(cleared) .. " CLEAR!", "gold")
    emitGazette(
      "STAGE " .. tostring(cleared) .. " CLEARED!",
      string.format("Entered Stage %d (Goal: %d cures). New Draft Pack unlocked!", state.stage, state.stage_goal)
    )

    local app = rawget(_G, "TheApp")
    local ui = app and app.ui
    if ui and ui.adviser and ui.adviser.say then
      pcall(ui.adviser.say, ui.adviser,
        string.format("Stage %d cleared! Entered Stage %d (%d cures needed). Claim your Draft!", cleared, state.stage, state.stage_goal))
    end

    -- Open Draft automatically if player is not mid-room-editing
    local UIEditRoomCls = rawget(_G, "UIEditRoom")
    local UIPlaceObjCls = rawget(_G, "UIPlaceObjects")
    local busy = ui and ((UIEditRoomCls and ui:getWindow(UIEditRoomCls))
      or (UIPlaceObjCls and ui:getWindow(UIPlaceObjCls)))
    if ui and not busy and ui_callbacks.onOpenDraft then
      ui_callbacks.onOpenDraft(ui, false, nil)
    end
  end

  M.saveStore(false)
  notifyUI()
end

local function handleEndDay(hospital)
  if not M.isModeActive() or not state or not hospital or not hospital:isPlayerHospital() then
    return
  end

  state.days_until_draft = (state.days_until_draft or Data.TIMER_DRAFT_DAYS) - 1
  if state.days_until_draft <= 0 then
    state.days_until_draft = Data.TIMER_DRAFT_DAYS
    queueDraft("pack", true)
    emitGazette("35-DAY DRAFT SUPPLY!", "Timer bonus unlocked a fresh 3-choice Department Pack Draft.")
    local app = rawget(_G, "TheApp")
    local ui = app and app.ui
    if ui and ui.adviser and ui.adviser.say then
      pcall(ui.adviser.say, ui.adviser, "35-Day Roguelite Supply Drop! Open your Roguelite Draft to pick a new Pack.")
    end
  end

  if M.hasRelic("gov_grant") then
    state.grant_days_left = (state.grant_days_left or 30) - 1
    if state.grant_days_left <= 0 then
      state.grant_days_left = 30
      if hospital.receiveMoney then
        hospital:receiveMoney(2500, "Zero-Interest Gov Grant")
      end
      emitFloating("+$2,500 GOV GRANT!", "green")
    end
  end

  notifyUI()
end

--------------------------------------------------------------------------------
-- Game Mode Lifecycle (on_activate / on_deactivate / get_status)
--------------------------------------------------------------------------------

function M.onActivate(world, hospital, ui, is_new_game)
  if not isGameplayWorld(world) then return end
  loadStore()

  local hosp = hospital or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
    or (world.hospitals and world.hospitals[1])
  if not hosp then return end

  current_level_key = computeLevelKey(world)
  captureBaseline(world, hosp)

  if is_new_game then
    state = makeDefaultState()
  else
    local snap_key = computeSnapshotKey(world, current_level_key)
    local legacy_key = computeLegacySnapshotKey(world, current_level_key)
    local saved = (snap_key and store.snapshots[snap_key])
      or (legacy_key and store.snapshots[legacy_key])
    if saved then
      state = sanitizeState(saved)
    else
      state = makeDefaultState()
    end
  end

  M.applyTechTreeLock(world, hosp)
  M.syncAvailableDiseases(world, hosp)

  if M.hasRelic("instant_blueprints") then
    applyBlueprintDiscount(hosp)
  end
  if M.hasRelic("miracle_ward") then
    applyMiracleWard(hosp)
  end
  if M.hasRelic("patient_magnet") and world.updateSpawnDates then
    pcall(world.updateSpawnDates, world)
  end

  M.saveStore(true)
  notifyUI()

  if is_new_game and state.pending_drafts and #state.pending_drafts > 0 and ui and ui_callbacks.onOpenDraft then
    ui_callbacks.onOpenDraft(ui, false, "STARTER DRAFT 1 - PICK DEPARTMENT PACK")
  end
end

function M.onDeactivate(world, ui)
  if ui_callbacks.onCloseAllDialogs then
    ui_callbacks.onCloseAllDialogs(ui)
  end
  restoreBaseline(world, world and world.hospitals and world.hospitals[1])
  state = nil
  baseline = nil
  current_level_key = nil
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
end

function M.getModeStatus(ui, world)
  if not state or not state.active then
    return { text = "Roguelite", alert = false }
  end
  local pending = state.pending_drafts and #state.pending_drafts or 0
  if pending > 0 then
    return {
      text = string.format("DRAFT (%d)!", pending),
      alert = "gold",
    }
  end
  return {
    text = string.format("Stg %d: %d of %d", state.stage or 1, state.stage_cures or 0, state.stage_goal or 10),
    alert = "active",
  }
end

--------------------------------------------------------------------------------
-- CorsixTH Gameplay Hooks (ALL guarded by M.isModeActive())
--------------------------------------------------------------------------------

function M.installHooks()
  if hooks_installed then return end
  loadStore()

  local WorldCls = rawget(_G, "World")
  local HospitalCls = rawget(_G, "Hospital")
  local ResearchCls = rawget(_G, "ResearchDepartment")
  local PatientCls = rawget(_G, "Patient")
  local MachineCls = rawget(_G, "Machine")
  local StaffCls = rawget(_G, "Staff")
  local EntityCls = rawget(_G, "Entity")
  local VipCls = rawget(_G, "Vip")

  if not WorldCls or not HospitalCls then
    return
  end
  hooks_installed = true

  -- 1. Lock non-drafted rooms against automatic/research discovery
  if ResearchCls and type(ResearchCls.discoverObject) == "function" then
    ModLoader.wrapMethod(ResearchCls, "discoverObject", function(orig, self, object, automatic, ...)
      local r1, r2 = orig(self, object, automatic, ...)
      if M.isModeActive() and self.hospital and self.hospital:isPlayerHospital() then
        M.applyTechTreeLock(self.world, self.hospital)
      end
      return r1, r2
    end, MOD_ID)
  end

  if ResearchCls and type(ResearchCls.checkAutomaticDiscovery) == "function" then
    ModLoader.wrapMethod(ResearchCls, "checkAutomaticDiscovery", function(orig, self, month, ...)
      local r1, r2 = orig(self, month, ...)
      if M.isModeActive() and self.hospital and self.hospital:isPlayerHospital() then
        M.applyTechTreeLock(self.world, self.hospital)
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 2. Miracle Ward relic applies +20% cure effectiveness to newly discovered diseases
  if ResearchCls and type(ResearchCls.discoverDisease) == "function" then
    ModLoader.wrapMethod(ResearchCls, "discoverDisease", function(orig, self, disease, ...)
      local r1, r2 = orig(self, disease, ...)
      if M.isModeActive() and M.hasRelic("miracle_ward") and self.hospital and self.hospital:isPlayerHospital() then
        applyMiracleWard(self.hospital)
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 3. Restrict patient spawning cleanly to curable unlocked diseases (zero UIInformation errors!)
  if WorldCls and type(WorldCls.spawnPatient) == "function" then
    ModLoader.wrapMethod(WorldCls, "spawnPatient", function(orig, self, hospital, ...)
      if not M.isModeActive() then
        return orig(self, hospital, ...)
      end
      local hosp = hospital or (self.getLocalPlayerHospital and self:getLocalPlayerHospital())
      local curable = M.syncAvailableDiseases(self, hosp)
      if #curable == 0 then
        return nil
      end
      local patient = orig(self, hospital, ...)
      -- If HoldVisualMonths held back the only curable disease (e.g. Bizarre Clinics in Month 1),
      -- spawn from the curable pool anyway so the hospital never deadlocks!
      if not patient and hosp and hosp.hasReceptionDesk and hosp:hasReceptionDesk(true)
          and self.spawn_points and #self.spawn_points > 0 then
        local disease = curable[math.random(1, #curable)]
        if disease and self.newEntity then
          local spawns = self.spawn_points
          local sp = spawns[math.random(1, #spawns)]
          local SpawnActionCls = rawget(_G, "SpawnAction")
          if sp and SpawnActionCls then
            local p = self:newEntity("Patient", 2, 1)
            p:setDisease(disease)
            p:setNextAction(SpawnActionCls("spawn", sp))
            p:setHospital(hosp)
            return p
          end
        end
      end
      return patient
    end, MOD_ID)
  end

  -- 4. Filter patient diagnosis rooms to unlocked rooms so patients never stall on locked diag rooms
  if PatientCls and type(PatientCls.setDisease) == "function" then
    ModLoader.wrapMethod(PatientCls, "setDisease", function(orig, self, disease, ...)
      local r1, r2 = orig(self, disease, ...)
      if M.isModeActive() and type(self.available_diagnosis_rooms) == "table" then
        local filtered = {}
        for _, r_id in ipairs(self.available_diagnosis_rooms) do
          if state.unlocked_rooms[r_id] then
            filtered[#filtered + 1] = r_id
          end
        end
        self.available_diagnosis_rooms = filtered
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 5. Overclocked GP efficiency + solo-GP diagnosis completion when no diag rooms are unlocked yet
  if PatientCls and type(PatientCls.completeDiagnosticStep) == "function" then
    ModLoader.wrapMethod(PatientCls, "completeDiagnosticStep", function(orig, self, room, ...)
      local before = self.diagnosis_progress or 0
      local r1, r2 = orig(self, room, ...)
      if M.isModeActive() then
        local gained = math.max(0, (self.diagnosis_progress or 0) - before)
        if M.hasRelic("overclocked_gp") and room and room.room_info and room.room_info.id == "gp" then
          local boost = math.max(0.15, gained * 0.40)
          self:modifyDiagnosisProgress(boost)
        end
        if self.hasMoreDiagnosisRoomsAvailable and not self:hasMoreDiagnosisRoomsAvailable()
            and (self.diagnosis_progress or 0) < 1.0 and (self.diagnosis_progress or 0) >= 0.45 then
          self:modifyDiagnosisProgress(1.0 - (self.diagnosis_progress or 0))
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 6. Guard emergencies so undiscovered/locked-room emergencies cannot spawn
  if HospitalCls and type(HospitalCls.createEmergency) == "function" then
    ModLoader.wrapMethod(HospitalCls, "createEmergency", function(orig, self, emergency, ...)
      if not M.isModeActive() then
        return orig(self, emergency, ...)
      end
      local curable = M.syncAvailableDiseases(self.world, self)
      if #curable == 0 then
        return "undiscovered_disease"
      end
      if not emergency then
        local disc_pool = {}
        for _, d in ipairs(curable) do
          if self.disease_casebook and self.disease_casebook[d.id] and self.disease_casebook[d.id].discovered then
            disc_pool[#disc_pool + 1] = d
          end
        end
        if #disc_pool == 0 then
          return "undiscovered_disease"
        end
      end
      return orig(self, emergency, ...)
    end, MOD_ID)
  end

  -- 7. Stage progression on patient cure + daily 35d timer / Gov Grant
  if HospitalCls and type(HospitalCls.updateCuredCounts) == "function" then
    ModLoader.wrapMethod(HospitalCls, "updateCuredCounts", function(orig, self, patient, ...)
      local r1, r2 = orig(self, patient, ...)
      if M.isModeActive() and self:isPlayerHospital() and patient and not patient.is_debug then
        handleCureRecorded(self)
      end
      return r1, r2
    end, MOD_ID)
  end

  if HospitalCls and type(HospitalCls.onEndDay) == "function" then
    ModLoader.wrapMethod(HospitalCls, "onEndDay", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if M.isModeActive() and self:isPlayerHospital() then
        handleEndDay(self)
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 8. Relic: Titanium Parts (+50% machine strength) & Instant Blueprints (-25% replace cost)
  if MachineCls and type(MachineCls.Machine) == "function" then
    ModLoader.wrapMethod(MachineCls, "Machine", function(orig, self, hosp, object_type, ...)
      local r1, r2 = orig(self, hosp, object_type, ...)
      if M.isModeActive() and M.hasRelic("titanium_parts") and self.strength
          and hosp and hosp.isPlayerHospital and hosp:isPlayerHospital() then
        self.strength = math.max(1, math.round(self.strength * 1.5))
      end
      return r1, r2
    end, MOD_ID)
  end

  if MachineCls and type(MachineCls.replaceMachine) == "function" then
    ModLoader.wrapMethod(MachineCls, "replaceMachine", function(orig, self, cost, ...)
      if M.isModeActive() and M.hasRelic("instant_blueprints") and cost
          and self.hospital and self.hospital:isPlayerHospital() then
        cost = math.max(0, math.round(cost * 0.75))
      end
      local r1, r2 = orig(self, cost, ...)
      if M.isModeActive() and M.hasRelic("titanium_parts") and self.strength
          and self.hospital and self.hospital:isPlayerHospital() then
        self.strength = math.max(1, math.round(self.strength * 1.5))
        if self.updateDynamicInfo then
          self:updateDynamicInfo()
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 9. Relic: Overclocked GP (+40% GP consultation speed & fast GP movement)
  if StaffCls and type(StaffCls.updateSpeed) == "function" then
    ModLoader.wrapMethod(StaffCls, "updateSpeed", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if M.isModeActive() and M.hasRelic("overclocked_gp") and self.humanoid_class == "Doctor" then
        local rm = self.getRoom and self:getRoom()
        if rm and rm.room_info and rm.room_info.id == "gp" then
          self.speed = "fast"
          self.slow_animation = false
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  if EntityCls and type(EntityCls.setTimer) == "function" then
    ModLoader.wrapMethod(EntityCls, "setTimer", function(orig, self, tick_count, f, ...)
      if M.isModeActive() and M.hasRelic("overclocked_gp") and self.humanoid_class == "Doctor"
          and type(tick_count) == "number" and tick_count > 1 then
        local rm = self.getRoom and self:getRoom()
        if rm and rm.room_info and rm.room_info.id == "gp" then
          tick_count = math.max(1, math.floor(tick_count / 1.4 + 0.5))
        end
      end
      return orig(self, tick_count, f, ...)
    end, MOD_ID)
  end

  -- 10. Relic: Tax Haven (-35% monthly staff wages)
  if HospitalCls and type(HospitalCls.spendMoney) == "function" then
    ModLoader.wrapMethod(HospitalCls, "spendMoney", function(orig, self, amount, reason, changeValue, ...)
      if M.isModeActive() and amount and amount > 0 and reason ~= nil
          and self:isPlayerHospital() and M.hasRelic("tax_haven") then
        local s_trans = rawget(_G, "_S")
        local wages_label = s_trans and s_trans.transactions and s_trans.transactions.wages
        if wages_label and unwrapStr(reason) == unwrapStr(wages_label) then
          amount = math.max(0, math.round(amount * 0.65))
        end
      end
      return orig(self, amount, reason, changeValue, ...)
    end, MOD_ID)
  end

  -- 11. Relic: Patient Magnet (+35% arrivals & +15% cure cash)
  if WorldCls and type(WorldCls.updateSpawnDates) == "function" then
    ModLoader.wrapMethod(WorldCls, "updateSpawnDates", function(orig, self, ...)
      if M.isModeActive() and M.hasRelic("patient_magnet") and self.spawn_rate and self.spawn_rate > 0 then
        local prev = self.spawn_rate
        self.spawn_rate = prev * 1.35
        local ok, r1, r2 = pcall(orig, self, ...)
        self.spawn_rate = prev
        if not ok then error(r1, 0) end
        return r1, r2
      end
      return orig(self, ...)
    end, MOD_ID)
  end

  if HospitalCls and type(HospitalCls.getTreatmentPrice) == "function" then
    ModLoader.wrapMethod(HospitalCls, "getTreatmentPrice", function(orig, self, disease, ...)
      local price = orig(self, disease, ...)
      if M.isModeActive() and M.hasRelic("patient_magnet") and self:isPlayerHospital()
          and type(price) == "number" then
        return math.round(price * 1.15)
      end
      return price
    end, MOD_ID)
  end

  -- 12. Relic: VIP Red Carpet (2x VIP cash rewards)
  if VipCls and type(VipCls.setVIPRating) == "function" then
    ModLoader.wrapMethod(VipCls, "setVIPRating", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if M.isModeActive() and M.hasRelic("vip_red_carpet") and not doubled_vips[self]
          and self.hospital and self.hospital:isPlayerHospital()
          and type(self.cash_reward) == "number" and self.cash_reward > 0 then
        doubled_vips[self] = true
        self.cash_reward = self.cash_reward * 2
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 13. Relic: Instant Blueprints (-25% object costs)
  if HospitalCls and type(HospitalCls.getObjectBuildCost) == "function" then
    ModLoader.wrapMethod(HospitalCls, "getObjectBuildCost", function(orig, self, name, ...)
      local cost = orig(self, name, ...)
      if M.isModeActive() and M.hasRelic("instant_blueprints") and self:isPlayerHospital()
          and type(cost) == "number" and cost > 0 then
        return math.max(0, math.round(cost * 0.75))
      end
      return cost
    end, MOD_ID)
  end

  -- 14. Relic: Miracle Ward (+20% cure effectiveness on treatment checks)
  if PatientCls and type(PatientCls.isTreatmentEffective) == "function" then
    ModLoader.wrapMethod(PatientCls, "isTreatmentEffective", function(orig, self, ...)
      local ok = orig(self, ...)
      if ok then return true end
      if M.isModeActive() and M.hasRelic("miracle_ward") and self.hospital and self.hospital:isPlayerHospital() then
        -- Non-drug diseases already start at 100 in casebook, so apply Miracle Ward's +20% rescue bonus directly
        local casebook = self.disease and self.hospital.disease_casebook
          and self.hospital.disease_casebook[self.disease.id]
        if casebook and (not casebook.drug or not state.miracle_applied[self.disease.id]) then
          if math.random(1, 100) <= 20 then
            return true
          end
        end
      end
      return false
    end, MOD_ID)
  end
end

return M
