-- Back-Alley Syndicate: Core State Engine, Persistence & Gameplay Hooks
-- 100% strict.lua and persistance.lua safe:
--   - Zero custom fields or closures ever stored on World, Hospital, Entity, Vip, Patient, Machine, or GameUI.
--   - All runtime state kept in module-local tables and persisted per level+date snapshot via ModLoader.saveData.
--   - Every hook strictly gated by ModLoader.isGameModeActive("black_market") and not ModLoader.isMapEditor().

local MOD_ID = "mode_black_market"
local MODE_ID = "black_market"
local SAVE_FILE = "syndicate.lua"
local MAX_SNAPSHOTS = 40

local TH_ok, TH = pcall(require, "TH")

local M = {}

-- Operation & Upgrade Constants
M.BRIBE_VIP_COST = 1200
M.BRIBE_VIP_HEAT = -25

M.LAUNDER_COST = 850
M.LAUNDER_HEAT = -25
M.LAUNDER_REP = 20

M.OFFBOOK_REWARD = 3000
M.OFFBOOK_HEAT = 15

M.SABOTAGE_COST = 1400
M.SABOTAGE_RIVAL_REP = -30
M.SABOTAGE_HEAT = 10

M.SMUGGLED_DISCOUNT = 0.40
M.SMUGGLED_DURABILITY = 0.65
M.SMUGGLED_HEAT = 5

M.CUT_RATE_MULT = 1.55
M.CUT_RATE_RISK = 0.10
M.CUT_RATE_HEAT = 4
M.CUT_RATE_REP = -3

M.RAID_TRIGGER_HEAT = 85
M.RAID_SAFE_HEAT = 70
M.RAID_COUNTDOWN_DAYS = 15
M.RAID_FINE = 3500
M.RAID_REP_PENALTY = -40
M.RAID_RESET_HEAT = 35

M.UPGRADES = {
  {
    id = "fake_diplomas",
    name = "Fake Medical Diplomas",
    short_name = "Fake Diplomas",
    cost = 2500,
    effect = "-30% hire & wages",
    tooltip = "Forge credentials to cut staff hiring costs and monthly payroll by 30% permanently.",
  },
  {
    id = "cayman_account",
    name = "Offshore Cayman Account",
    short_name = "Cayman Account",
    cost = 3000,
    effect = "+6% interest (max $2.5k)",
    tooltip = "Earn +6% interest on your positive cash balance every month end, capped at +$2,500 per month.",
  },
  {
    id = "bribed_dispatchers",
    name = "Bribed Dispatchers",
    short_name = "Bribed Dispatchers",
    cost = 2000,
    effect = "-35% Heat gain",
    tooltip = "Ministry insiders scrub 35% of all Heat gained from smuggled gear, shady drugs, contracts, and sabotage.",
  },
}

M.UPGRADE_BY_ID = {}
for _, upg in ipairs(M.UPGRADES) do
  M.UPGRADE_BY_ID[upg.id] = upg
end

-- Persistent cross-session snapshot store (ModData/mode_black_market/syndicate.lua)
local store = {
  snapshot_seq = 0,
  snapshots = {},
}

-- Active in-memory run state for the current game world (nil when mode inactive or outside level)
local state = nil
local current_level_key = nil
local hooks_installed = false

-- Transient weak-keyed entity trackers (never serialized into CorsixTH saves)
local bribed_vips = setmetatable({}, { __mode = "k" })
local offbook_patients = setmetatable({}, { __mode = "k" })
local pending_free_replaces = {}

-- UI callbacks registered by init.lua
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

local function notifyUIChange()
  if type(ui_callbacks.onStateChanged) == "function" then
    pcall(ui_callbacks.onStateChanged)
  end
  if ModLoader and type(ModLoader.refreshHudBar) == "function" then
    pcall(ModLoader.refreshHudBar)
  end
end

--------------------------------------------------------------------------------
-- String, Formatting & Helper Utilities
--------------------------------------------------------------------------------

local function unwrapStr(val, fallback)
  if ModLoader and ModLoader.unwrapString then
    return ModLoader.unwrapString(val, fallback)
  end
  if val == nil then return fallback or "" end
  if type(val) == "string" then return val end
  if type(val) == "userdata" and TH_ok and TH and TH.stringProxy and TH.stringProxy._unwrap then
    local ok, unwrapped = pcall(TH.stringProxy._unwrap, val)
    if ok and type(unwrapped) == "string" then
      return unwrapped
    end
  end
  return tostring(val)
end

function M.safeFontText(str)
  if ModLoader and type(ModLoader.sanitizeFont01V) == "function" then
    str = ModLoader.sanitizeFont01V(str)
  else
    str = unwrapStr(str, "")
    str = str:gsub("|", "-"):gsub("/", "-"):gsub("\\", "-")
    str = str:gsub("%[", "("):gsub("%]", ")"):gsub("[<>~]", "")
    str = str:gsub("[^\32-\126]", "")
  end
  str = str:gsub("#", "")
  return str
end

function M.formatMoney(amount)
  if ModLoader and type(ModLoader.formatMoney) == "function" then
    return ModLoader.formatMoney(amount)
  end
  local n = math.floor((tonumber(amount) or 0) + 0.5)
  local neg = n < 0
  if neg then n = -n end
  local s = tostring(n)
  while true do
    local next_s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2")
    s = next_s
    if k == 0 then break end
  end
  return (neg and "-$" or "$") .. s
end

local function roundHeat(v)
  local n = tonumber(v) or 0
  if n < 0 then n = 0 end
  if n > 100 then n = 100 end
  return math.floor(n * 100 + 0.5) / 100
end

function M.formatHeat(v)
  local n = roundHeat(v)
  if math.abs(n - math.floor(n + 0.5)) < 0.05 then
    return string.format("%d%%", math.floor(n + 0.5))
  end
  return string.format("%.1f%%", n)
end

local function isGameplayWorld(world)
  if not world then return false end
  if world.map and world.map.level_number == "MAP EDITOR" then return false end
  local app = rawget(_G, "TheApp")
  local ui = world.ui or (app and app.ui)
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then
    return false
  end
  return true
end

function M.isModeActive()
  if not ModLoader or type(ModLoader.isGameModeActive) ~= "function" then
    return false
  end
  if not ModLoader.isGameModeActive(MODE_ID) then
    return false
  end
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  return world ~= nil and isGameplayWorld(world) and state ~= nil
end

local function findHospitalAnchor(world, hospital)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local h = hospital or (w and w.getLocalPlayerHospital and w:getLocalPlayerHospital())
  if not h then return nil, nil, nil end
  if h.getReceptionDesks then
    local ok, desks = pcall(h.getReceptionDesks, h, true)
    if ok and type(desks) == "table" and desks[1] then
      return desks[1], desks[1].tile_x, desks[1].tile_y
    end
  end
  if h.staff and h.staff[1] then
    return h.staff[1], h.staff[1].tile_x, h.staff[1].tile_y
  end
  if w and w.rooms then
    for _, room in pairs(w.rooms) do
      if room and room.hospital == h and room.x and room.y then
        return nil, room.x + math.floor((room.width or 2) / 2), room.y + math.floor((room.height or 2) / 2)
      end
    end
  end
  return nil, nil, nil
end

local function emitFloating(text, color, world, entity)
  if not ModLoader or type(ModLoader.emit) ~= "function" then
    return false
  end
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  local anchor, tx, ty = entity, nil, nil
  if anchor and anchor.tile_x and anchor.tile_y then
    tx, ty = anchor.tile_x, anchor.tile_y
  else
    anchor, tx, ty = findHospitalAnchor(w, hosp)
  end
  local payload = {
    text = M.safeFontText(text),
    color = color or "amber",
    source = MOD_ID,
  }
  if anchor then payload.entity = anchor end
  if tx and ty then
    payload.tile_x = tx
    payload.tile_y = ty
  end
  return ModLoader.emit("floating_text", payload)
end

local function emitGazetteNews(tag, headline, body)
  if not ModLoader or type(ModLoader.emit) ~= "function" then
    return false
  end
  return ModLoader.emit("gazette_news", {
    source = MOD_ID,
    tag = M.safeFontText(tag or "SCOOP"),
    headline = M.safeFontText(headline),
    body = M.safeFontText(body or headline),
    is_major = true,
  })
end

--------------------------------------------------------------------------------
-- State Construction, Sanitization & Snapshot Persistence
--------------------------------------------------------------------------------

local function makeDefaultState()
  return {
    heat = 0,
    smuggled_gear = false,
    cut_rate_drugs = false,
    next_vip_bribed = false,
    raid_days_left = nil,
    offbook_contract = nil, -- { disease_id, disease_name, reward, heat, days_elapsed }
    upgrades = {
      fake_diplomas = false,
      cayman_account = false,
      bribed_dispatchers = false,
    },
    dirty_cash_earned = 0,
    smuggled_saved = 0,
    smuggled_count = 0,
    cut_rate_bonus_cash = 0,
    side_effects_count = 0,
    wages_saved = 0,
    cayman_interest_earned = 0,
    contracts_completed = 0,
    vips_bribed = 0,
    records_laundered = 0,
    rivals_sabotaged = 0,
    raids_suffered = 0,
    raids_averted = 0,
  }
end

local function sanitizeState(raw)
  local s = makeDefaultState()
  if type(raw) ~= "table" then return s end
  s.heat = roundHeat(raw.heat)
  s.smuggled_gear = raw.smuggled_gear == true
  s.cut_rate_drugs = raw.cut_rate_drugs == true
  s.next_vip_bribed = raw.next_vip_bribed == true
  if type(raw.raid_days_left) == "number" then
    s.raid_days_left = math.max(0, math.floor(raw.raid_days_left))
  end
  if type(raw.offbook_contract) == "table" and type(raw.offbook_contract.disease_id) == "string" then
    s.offbook_contract = {
      disease_id = raw.offbook_contract.disease_id,
      disease_name = M.safeFontText(raw.offbook_contract.disease_name or raw.offbook_contract.disease_id),
      reward = math.max(0, math.floor(tonumber(raw.offbook_contract.reward) or M.OFFBOOK_REWARD)),
      heat = math.max(0, math.floor(tonumber(raw.offbook_contract.heat) or M.OFFBOOK_HEAT)),
      days_elapsed = math.max(0, math.floor(tonumber(raw.offbook_contract.days_elapsed) or 0)),
    }
  end
  if type(raw.upgrades) == "table" then
    s.upgrades.fake_diplomas = raw.upgrades.fake_diplomas == true
    s.upgrades.cayman_account = raw.upgrades.cayman_account == true
    s.upgrades.bribed_dispatchers = raw.upgrades.bribed_dispatchers == true
  end
  s.dirty_cash_earned = math.max(0, math.floor(tonumber(raw.dirty_cash_earned) or 0))
  s.smuggled_saved = math.max(0, math.floor(tonumber(raw.smuggled_saved) or 0))
  s.smuggled_count = math.max(0, math.floor(tonumber(raw.smuggled_count) or 0))
  s.cut_rate_bonus_cash = math.max(0, math.floor(tonumber(raw.cut_rate_bonus_cash) or 0))
  s.side_effects_count = math.max(0, math.floor(tonumber(raw.side_effects_count) or 0))
  s.wages_saved = math.max(0, math.floor(tonumber(raw.wages_saved) or 0))
  s.cayman_interest_earned = math.max(0, math.floor(tonumber(raw.cayman_interest_earned) or 0))
  s.contracts_completed = math.max(0, math.floor(tonumber(raw.contracts_completed) or 0))
  s.vips_bribed = math.max(0, math.floor(tonumber(raw.vips_bribed) or 0))
  s.records_laundered = math.max(0, math.floor(tonumber(raw.records_laundered) or 0))
  s.rivals_sabotaged = math.max(0, math.floor(tonumber(raw.rivals_sabotaged) or 0))
  s.raids_suffered = math.max(0, math.floor(tonumber(raw.raids_suffered) or 0))
  s.raids_averted = math.max(0, math.floor(tonumber(raw.raids_averted) or 0))
  return s
end

local function cloneStateForSave(s, seq)
  local contract_copy = nil
  if type(s.offbook_contract) == "table" then
    contract_copy = {
      disease_id = s.offbook_contract.disease_id,
      disease_name = s.offbook_contract.disease_name,
      reward = s.offbook_contract.reward,
      heat = s.offbook_contract.heat,
      days_elapsed = s.offbook_contract.days_elapsed,
    }
  end
  return {
    seq = seq,
    heat = roundHeat(s.heat),
    smuggled_gear = s.smuggled_gear == true,
    cut_rate_drugs = s.cut_rate_drugs == true,
    next_vip_bribed = s.next_vip_bribed == true,
    raid_days_left = s.raid_days_left,
    offbook_contract = contract_copy,
    upgrades = {
      fake_diplomas = s.upgrades.fake_diplomas == true,
      cayman_account = s.upgrades.cayman_account == true,
      bribed_dispatchers = s.upgrades.bribed_dispatchers == true,
    },
    dirty_cash_earned = s.dirty_cash_earned,
    smuggled_saved = s.smuggled_saved,
    smuggled_count = s.smuggled_count,
    cut_rate_bonus_cash = s.cut_rate_bonus_cash,
    side_effects_count = s.side_effects_count,
    wages_saved = s.wages_saved,
    cayman_interest_earned = s.cayman_interest_earned,
    contracts_completed = s.contracts_completed,
    vips_bribed = s.vips_bribed,
    records_laundered = s.records_laundered,
    rivals_sabotaged = s.rivals_sabotaged,
    raids_suffered = s.raids_suffered,
    raids_averted = s.raids_averted,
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
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and w.game_date and w.game_date.monthOfGame and w.game_date.dayOfMonth then
    local m = w.game_date:monthOfGame()
    local d = w.game_date:dayOfMonth()
    return lk .. "@" .. tostring(m) .. ":" .. tostring(d)
  end
  return lk .. "@0:0"
end

local function computeSnapshotKey(world, level_key)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and ModLoader and type(ModLoader.getWorldSnapshotKey) == "function" then
    return ModLoader.getWorldSnapshotKey(w)
  end
  return computeLegacySnapshotKey(w, level_key)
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
    store.snapshot_seq = math.max(0, math.floor(tonumber(loaded.snapshot_seq) or 0))
    store.snapshots = type(loaded.snapshots) == "table" and loaded.snapshots or {}
  end
end

function M.saveStore(persist_snapshot)
  if persist_snapshot == nil then
    persist_snapshot = true
  end
  if state and persist_snapshot and current_level_key then
    local app = rawget(_G, "TheApp")
    local snap_key = computeSnapshotKey(app and app.world, current_level_key)
    if snap_key then
      store.snapshot_seq = store.snapshot_seq + 1
      store.snapshots[snap_key] = cloneStateForSave(state, store.snapshot_seq)
      pruneSnapshots()
    end
  end
  ModLoader.saveData(MOD_ID, {
    snapshot_seq = store.snapshot_seq,
    snapshots = store.snapshots,
  }, SAVE_FILE)
end

function M.getState()
  return state or makeDefaultState()
end

--------------------------------------------------------------------------------
-- Heat, Raid Countdown & Off-Book Patient Tracking
--------------------------------------------------------------------------------

local function clearTransientTrackers()
  for k in pairs(bribed_vips) do
    bribed_vips[k] = nil
  end
  for k in pairs(offbook_patients) do
    offbook_patients[k] = nil
  end
  for k in pairs(pending_free_replaces) do
    pending_free_replaces[k] = nil
  end
end

local function rebindOffBookPatientAfterLoad(world)
  if not state or not state.offbook_contract or not world then return end
  local hosp = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  if not hosp or type(hosp.patients) ~= "table" then return end
  local target_did = state.offbook_contract.disease_id
  -- Prefer the most recently arrived matching uncured patient
  for i = #hosp.patients, 1, -1 do
    local p = hosp.patients[i]
    if p and not p.cured and not p.dead and not p.going_home and not p.going_to_die then
      if p.disease and p.disease.id == target_did then
        offbook_patients[p] = true
        return
      end
    end
  end
end

local function hasLiveOffBookPatient()
  for p, active in pairs(offbook_patients) do
    if active and p and not p.cured and not p.dead and not p.going_home and not p.going_to_die then
      return true
    end
  end
  return false
end

local function isOffBookPatient(patient)
  if not patient or not state or not state.offbook_contract then
    return false
  end
  if offbook_patients[patient] then
    return true
  end
  -- Fallback match ONLY if no live off-book patient reference is currently tracked (e.g. post-load)
  if not hasLiveOffBookPatient() and patient.disease and patient.disease.id == state.offbook_contract.disease_id then
    offbook_patients[patient] = true
    return true
  end
  return false
end

local function checkRaidResolutionOrTrigger(world)
  if not state then return end
  local app = rawget(_G, "TheApp")
  local w = world or (app and app.world)
  local ui = (w and w.ui) or (app and app.ui)

  if state.raid_days_left ~= nil and state.heat < M.RAID_SAFE_HEAT then
    state.raid_days_left = nil
    state.raids_averted = (state.raids_averted or 0) + 1
    emitFloating("RAID AVERTED!", "green", w)
    if ui then
      ModLoader.notify(ui, "Ministry Raid averted! Heat cooled below 70%.")
    end
    return
  end

  if state.heat >= M.RAID_TRIGGER_HEAT and state.raid_days_left == nil then
    state.raid_days_left = M.RAID_COUNTDOWN_DAYS
    emitFloating(string.format("RAID IN %d DAYS!", M.RAID_COUNTDOWN_DAYS), "red", w)
    if ui then
      if ui.playSound then pcall(ui.playSound, ui, "wrong2.wav") end
      ModLoader.notify(ui, string.format(
        "MINISTRY RAID ALERT! Heat reached %s! Cool Heat below 70%% within %d days (Bribe or Launder) or face a $3,500 Raid!",
        M.formatHeat(state.heat), M.RAID_COUNTDOWN_DAYS
      ))
    end
  end
end

-- Adjust Ministry Heat; positive gains are reduced by -35% when Bribed Dispatchers is owned.
function M.addHeat(delta, world, _reason)
  if not M.isModeActive() or not state then return 0 end
  local amount = tonumber(delta) or 0
  if amount > 0 and state.upgrades and state.upgrades.bribed_dispatchers then
    amount = amount * 0.65
  end
  local prev = state.heat
  state.heat = roundHeat(prev + amount)
  checkRaidResolutionOrTrigger(world)
  M.saveStore(true)
  notifyUIChange()
  return state.heat - prev
end

local function executeMinistryRaid(world)
  if not state or not world then return end
  local hosp = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  local ui = world.ui or (rawget(_G, "TheApp") and TheApp.ui)
  if not hosp then return end

  if not world.free_build_mode then
    hosp:spendMoney(M.RAID_FINE, "Syndicate: Ministry Raid Fine")
  end
  hosp:unconditionalChangeReputation(M.RAID_REP_PENALTY)

  state.heat = M.RAID_RESET_HEAT
  state.raid_days_left = nil
  state.raids_suffered = (state.raids_suffered or 0) + 1

  local hname = M.safeFontText(unwrapStr(hosp.name, "Hospital"))
  emitFloating("MINISTRY RAID! -$3,500 -40 REP", "red", world)
  emitGazetteNews(
    "SCOOP",
    string.format("MINISTRY RAIDS %s! ($3,500 FINE)", hname:upper()),
    string.format("Ministry inspectors raided %s, seizing $3,500 and slashing -40 Reputation!", hname)
  )
  if ui then
    if ui.playSound then pcall(ui.playSound, ui, "boo.wav") end
    ModLoader.notify(ui, "MINISTRY RAID EXECUTED! -$3,500 fine, -40 Reputation, Heat reset to 35%!")
  end
  M.saveStore(true)
  notifyUIChange()
end

--------------------------------------------------------------------------------
-- Game Mode Lifecycle Handlers (called by ModLoader.registerGameMode)
--------------------------------------------------------------------------------

function M.onActivate(world, _hospital, _ui, is_new_game)
  loadStore()
  clearTransientTrackers()
  if not isGameplayWorld(world) then
    state = nil
    current_level_key = nil
    return
  end
  current_level_key = computeLevelKey(world)
  if is_new_game then
    state = makeDefaultState()
    M.saveStore(true)
  else
    local snap_key = computeSnapshotKey(world, current_level_key)
    local legacy_key = computeLegacySnapshotKey(world, current_level_key)
    local saved = (snap_key and store.snapshots[snap_key])
      or (legacy_key and store.snapshots[legacy_key])
    if type(saved) == "table" then
      state = sanitizeState(saved)
      rebindOffBookPatientAfterLoad(world)
    else
      state = makeDefaultState()
    end
  end
  notifyUIChange()
end

function M.onDeactivate(_world, _ui)
  M.saveStore(false)
  clearTransientTrackers()
  if ui_callbacks.onCloseAllDialogs then
    pcall(ui_callbacks.onCloseAllDialogs)
  end
  state = nil
  current_level_key = nil
  if ModLoader and type(ModLoader.refreshHudBar) == "function" then
    pcall(ModLoader.refreshHudBar)
  end
end

function M.getStatus(_ui, _world)
  if not M.isModeActive() or not state then
    return nil
  end
  if state.raid_days_left ~= nil then
    return {
      text = string.format("RAID %dd!", state.raid_days_left),
      alert = "danger",
    }
  end
  if state.heat >= 60 then
    return {
      text = "Heat " .. M.formatHeat(state.heat),
      alert = "warn",
    }
  end
  return {
    text = "Heat " .. M.formatHeat(state.heat),
    alert = "active",
  }
end

--------------------------------------------------------------------------------
-- Player Actions (Toggles, Underground Ops, Permanent Upgrades)
--------------------------------------------------------------------------------

function M.toggleSmuggledGear(ui)
  if not M.isModeActive() then return false end
  state.smuggled_gear = not state.smuggled_gear
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if u then
    if state.smuggled_gear then
      ModLoader.notify(u, "Smuggled Surplus Gear ON: Machines cost -40%, start at 65% durability, +5% Heat each.")
    else
      ModLoader.notify(u, "Smuggled Surplus Gear OFF: Standard machine pricing and full durability restored.")
    end
  end
  M.saveStore(true)
  notifyUIChange()
  return true
end

function M.toggleCutRateDrugs(ui)
  if not M.isModeActive() then return false end
  state.cut_rate_drugs = not state.cut_rate_drugs
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if u then
    if state.cut_rate_drugs then
      ModLoader.notify(u, "Cut-Rate Experimental Drugs ON: +55% cure profit, 10% risk per cure (+4% Heat, -3 Rep).")
    else
      ModLoader.notify(u, "Cut-Rate Experimental Drugs OFF: Standard pharmacy formulas restored.")
    end
  end
  M.saveStore(true)
  notifyUIChange()
  return true
end

function M.bribeVip(ui)
  if not M.isModeActive() then return false, "Mode inactive" end
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  local u = ui or (world and world.ui) or (app and app.ui)
  if not world or not hosp then return false, "Hospital unavailable" end

  if not world.free_build_mode and (hosp.balance or 0) < M.BRIBE_VIP_COST then
    local msg = "Need " .. M.formatMoney(M.BRIBE_VIP_COST) .. " to bribe the VIP / Inspector."
    if u then
      if u.playSound then pcall(u.playSound, u, "wrong2.wav") end
      ModLoader.notify(u, msg)
    end
    return false, msg
  end

  if not world.free_build_mode then
    hosp:spendMoney(M.BRIBE_VIP_COST, "Syndicate: Bribe VIP Inspector")
  end

  local VipClass = rawget(_G, "Vip")
  local flipped = 0
  if VipClass and type(world.entities) == "table" then
    for _, ent in ipairs(world.entities) do
      if ent and class.is(ent, VipClass) and ent.hospital == hosp then
        bribed_vips[ent] = true
        ent.vip_rating = 1
        ent.cash_reward = 4000
        ent.rep_reward = 50
        ent.vip_message = 1
        flipped = flipped + 1
      end
    end
  end
  if flipped == 0 then
    state.next_vip_bribed = true
  end

  state.vips_bribed = (state.vips_bribed or 0) + 1
  M.addHeat(M.BRIBE_VIP_HEAT, world, "Bribe VIP")

  if flipped > 0 then
    emitFloating("VIP BRIBED! TOP RATING", "gold", world)
    if u then
      ModLoader.notify(u, string.format("Bribed %d active VIP(s) to Top VIP Rating (glowing review!) and cooled -25%% Heat!", flipped))
    end
  else
    emitFloating("INSPECTOR BRIBED! -25% HEAT", "gold", world)
    if u then
      ModLoader.notify(u, "Bribed Ministry Inspector (-25% Heat)! Next VIP visit gets Top VIP Rating.")
    end
  end
  if u and u.playSound then pcall(u.playSound, u, "YesX.wav") end
  M.saveStore(true)
  notifyUIChange()
  return true
end

function M.launderRecords(ui)
  if not M.isModeActive() then return false, "Mode inactive" end
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  local u = ui or (world and world.ui) or (app and app.ui)
  if not world or not hosp then return false, "Hospital unavailable" end

  if not world.free_build_mode and (hosp.balance or 0) < M.LAUNDER_COST then
    local msg = "Need " .. M.formatMoney(M.LAUNDER_COST) .. " to launder clinic records."
    if u then
      if u.playSound then pcall(u.playSound, u, "wrong2.wav") end
      ModLoader.notify(u, msg)
    end
    return false, msg
  end

  if not world.free_build_mode then
    hosp:spendMoney(M.LAUNDER_COST, "Syndicate: Launder Records")
  end
  hosp:unconditionalChangeReputation(M.LAUNDER_REP)
  state.records_laundered = (state.records_laundered or 0) + 1
  M.addHeat(M.LAUNDER_HEAT, world, "Launder Records")

  emitFloating("LAUNDERED! -25% HEAT +20 REP", "cyan", world)
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, "Records laundered! Scrubbed -25% Ministry Heat and gained +20 clean Reputation.")
  end
  M.saveStore(true)
  notifyUIChange()
  return true
end

local function pickOffBookDisease(world, hosp)
  if not world or type(world.available_diseases) ~= "table" or #world.available_diseases == 0 then
    return nil
  end
  local built_rooms = {}
  if type(world.rooms) == "table" then
    for _, r in pairs(world.rooms) do
      if r and r.hospital == hosp and r.is_active and not r.crashed and r.room_info then
        built_rooms[r.room_info.id] = true
      end
    end
  end

  local ready_pool = {}
  local discovered_pool = {}
  for _, dis in ipairs(world.available_diseases) do
    if dis and not dis.pseudo then
      local cb = hosp.disease_casebook and hosp.disease_casebook[dis.id]
      if cb and cb.discovered then
        discovered_pool[#discovered_pool + 1] = dis
      end
      local can_treat = true
      if type(dis.treatment_rooms) == "table" then
        for _, rid in ipairs(dis.treatment_rooms) do
          if not built_rooms[rid] then
            can_treat = false
            break
          end
        end
      end
      if can_treat then
        ready_pool[#ready_pool + 1] = dis
      end
    end
  end

  if #ready_pool > 0 then
    return ready_pool[math.random(1, #ready_pool)]
  end
  if #discovered_pool > 0 then
    return discovered_pool[math.random(1, #discovered_pool)]
  end
  return world.available_diseases[math.random(1, #world.available_diseases)]
end

function M.startOffBookContract(ui)
  if not M.isModeActive() then return false, "Mode inactive" end
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  local u = ui or (world and world.ui) or (app and app.ui)
  if not world or not hosp then return false, "Hospital unavailable" end

  if state.offbook_contract then
    local msg = "Off-Book VIP Contract already active (" .. state.offbook_contract.disease_name .. ")! Cure them first."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  if not hosp:hasReceptionDesk(true) or not world.spawn_points or #world.spawn_points == 0 then
    local msg = "Build and staff a Reception Desk first so the Off-Book VIP client can check in."
    if u then
      if u.playSound then pcall(u.playSound, u, "wrong2.wav") end
      ModLoader.notify(u, msg)
    end
    return false, msg
  end

  local disease = pickOffBookDisease(world, hosp)
  if not disease then
    local msg = "No valid diseases available on this map for an Off-Book VIP Contract."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local spawn_pt = world.spawn_points[math.random(1, #world.spawn_points)]
  local patient = world:newEntity("Patient", 2, 1)
  patient:setDisease(disease)
  local SpawnActionCls = rawget(_G, "SpawnAction")
  if SpawnActionCls then
    patient:setNextAction(SpawnActionCls("spawn", spawn_pt))
  end
  patient:setHospital(hosp)
  offbook_patients[patient] = true

  local dname = M.safeFontText(unwrapStr(disease.name, disease.id))
  state.offbook_contract = {
    disease_id = disease.id,
    disease_name = dname,
    reward = M.OFFBOOK_REWARD,
    heat = M.OFFBOOK_HEAT,
    days_elapsed = 0,
  }

  emitFloating("OFF-BOOK VIP INCOMING!", "amber", world, patient)
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, string.format(
      "Off-Book VIP Contract accepted (%s)! Cure them for +$3,000 Dirty Cash (+15%% Heat).", dname
    ))
  end
  M.saveStore(true)
  notifyUIChange()
  return true
end

-- Complete the active Off-Book VIP Contract (called automatically on patient cure).
function M.completeOffBookContract(world, patient)
  if not M.isModeActive() or not state or not state.offbook_contract then
    return false
  end
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return false end

  local contract = state.offbook_contract
  local reward = contract.reward or M.OFFBOOK_REWARD
  local heat_gain = contract.heat or M.OFFBOOK_HEAT

  if not w.free_build_mode then
    hosp:receiveMoney(reward, "Syndicate: Off-Book VIP Contract")
  end
  state.dirty_cash_earned = (state.dirty_cash_earned or 0) + reward
  state.contracts_completed = (state.contracts_completed or 0) + 1
  state.offbook_contract = nil
  if patient then
    offbook_patients[patient] = nil
  end

  local actual_heat = M.addHeat(heat_gain, w, "Off-Book VIP Contract")
  emitFloating("OFF-BOOK VIP +" .. M.formatMoney(reward) .. "!", "gold", w, patient)
  local ui = w.ui or (rawget(_G, "TheApp") and TheApp.ui)
  if ui then
    ModLoader.notify(ui, string.format(
      "Off-Book VIP Contract COMPLETE! +%s Dirty Cash (+%s Heat).",
      M.formatMoney(reward), M.formatHeat(actual_heat)
    ))
  end
  M.saveStore(true)
  notifyUIChange()
  return true
end

function M.getRivalSummary(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w or type(w.hospitals) ~= "table" then
    return 0, nil
  end
  local count = 0
  local best = nil
  for i = 2, #w.hospitals do
    local h = w.hospitals[i]
    if h then
      count = count + 1
      if not best or (h.reputation or 0) > (best.reputation or 0) then
        best = h
      end
    end
  end
  return count, best
end

function M.sabotageRival(ui)
  if not M.isModeActive() then return false, "Mode inactive" end
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  local u = ui or (world and world.ui) or (app and app.ui)
  if not world or not hosp then return false, "Hospital unavailable" end

  if not world.free_build_mode and (hosp.balance or 0) < M.SABOTAGE_COST then
    local msg = "Need " .. M.formatMoney(M.SABOTAGE_COST) .. " to sabotage a rival clinic."
    if u then
      if u.playSound then pcall(u.playSound, u, "wrong2.wav") end
      ModLoader.notify(u, msg)
    end
    return false, msg
  end

  if not world.free_build_mode then
    hosp:spendMoney(M.SABOTAGE_COST, "Syndicate: Sabotage Rival Clinic")
  end

  local _, target = M.getRivalSummary(world)
  local rival_name = "District Rival Clinic"
  if target then
    rival_name = M.safeFontText(unwrapStr(target.name, "Rival Clinic"))
    if rival_name == "" then rival_name = "Rival Clinic" end
    if type(target.unconditionalChangeReputation) == "function" then
      target:unconditionalChangeReputation(M.SABOTAGE_RIVAL_REP)
    else
      target.reputation = math.max(0, (target.reputation or 500) + M.SABOTAGE_RIVAL_REP)
    end
  end

  state.rivals_sabotaged = (state.rivals_sabotaged or 0) + 1
  M.addHeat(M.SABOTAGE_HEAT, world, "Sabotage Rival")

  emitGazetteNews(
    "SCOOP",
    string.format("%s HIT BY SCANDAL! (-30 REP)", rival_name:upper()),
    string.format(
      "Daily Quack Exclusive: Mystery health inspectors uncovered dubious records and rusty syringes at %s!",
      rival_name
    )
  )
  emitFloating("SABOTAGED " .. rival_name:upper() .. "!", "amber", world)
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, string.format(
      "Sabotaged %s (-30 Rep)! The Daily Quack published a spicy front-page scoop.", rival_name
    ))
  end
  M.saveStore(true)
  notifyUIChange()
  return true
end

function M.buyUpgrade(upgrade_id, ui)
  if not M.isModeActive() then return false, "Mode inactive" end
  local upg = M.UPGRADE_BY_ID[upgrade_id]
  if not upg then return false, "Unknown upgrade" end

  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  local u = ui or (world and world.ui) or (app and app.ui)
  if not world or not hosp then return false, "Hospital unavailable" end

  if state.upgrades[upgrade_id] then
    if u then ModLoader.notify(u, upg.name .. " is already owned for this run.") end
    return false, "Already owned"
  end

  if not world.free_build_mode and (hosp.balance or 0) < upg.cost then
    local msg = "Need " .. M.formatMoney(upg.cost) .. " for " .. upg.name .. "."
    if u then
      if u.playSound then pcall(u.playSound, u, "wrong2.wav") end
      ModLoader.notify(u, msg)
    end
    return false, msg
  end

  if not world.free_build_mode then
    hosp:spendMoney(upg.cost, "Syndicate Upgrade: " .. upg.name)
  end
  state.upgrades[upgrade_id] = true

  emitFloating("UNLOCKED: " .. upg.short_name:upper(), "gold", world)
  if u then
    if u.playSound then pcall(u.playSound, u, "cheer.wav") end
    ModLoader.notify(u, string.format("Syndicate Upgrade Unlocked: %s (%s)!", upg.name, upg.effect))
  end
  M.saveStore(true)
  notifyUIChange()
  return true
end

--------------------------------------------------------------------------------
-- Daily & Monthly Tick Handlers
--------------------------------------------------------------------------------

local function handleEndDay(world)
  if not M.isModeActive() or not state or not world then return end
  local hosp = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  if not hosp then return end

  -- Track Off-Book VIP contract days & verify patient still present
  if state.offbook_contract then
    state.offbook_contract.days_elapsed = (state.offbook_contract.days_elapsed or 0) + 1
    local found_alive = false
    if type(hosp.patients) == "table" then
      for _, p in ipairs(hosp.patients) do
        if p and not p.dead and not p.going_home and not p.going_to_die and isOffBookPatient(p) then
          found_alive = true
          break
        end
      end
    end
    if not found_alive and state.offbook_contract.days_elapsed > 1 then
      -- Patient left without triggering cure/death handler
      state.offbook_contract = nil
      local ui = world.ui or (rawget(_G, "TheApp") and TheApp.ui)
      if ui then
        ModLoader.notify(ui, "Off-Book VIP client left the hospital. Contract closed.")
      end
    end
  end

  -- Ministry Raid 15-day Countdown
  if state.raid_days_left ~= nil then
    if state.heat < M.RAID_SAFE_HEAT then
      checkRaidResolutionOrTrigger(world)
    else
      state.raid_days_left = state.raid_days_left - 1
      if state.raid_days_left <= 0 then
        executeMinistryRaid(world)
      elseif state.raid_days_left == 5 or state.raid_days_left == 1 then
        local ui = world.ui or (rawget(_G, "TheApp") and TheApp.ui)
        if ui then
          ModLoader.notify(ui, string.format(
            "MINISTRY RAID IN %d DAY(S)! Cool Heat below 70%% immediately via Bribe or Launder!",
            state.raid_days_left
          ))
        end
      end
    end
  end

  M.saveStore(true)
  notifyUIChange()
end

local function handleEndMonth(world)
  if not M.isModeActive() or not state or not world then return end
  local hosp = world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  if not hosp then return end

  if state.upgrades and state.upgrades.cayman_account and not world.free_build_mode then
    local bal = tonumber(hosp.balance) or 0
    if bal > 0 then
      local interest = math.min(2500, math.floor(bal * 0.06 + 0.5))
      if interest > 0 then
        hosp:receiveMoney(interest, "Syndicate: Offshore Cayman Interest")
        state.cayman_interest_earned = (state.cayman_interest_earned or 0) + interest
        state.dirty_cash_earned = (state.dirty_cash_earned or 0) + interest
        emitFloating("CAYMAN +" .. M.formatMoney(interest), "green", world)
        local ui = world.ui or (rawget(_G, "TheApp") and TheApp.ui)
        if ui then
          ModLoader.notify(ui, "Offshore Cayman Account paid +" .. M.formatMoney(interest) .. " monthly interest!")
        end
      end
    end
  end

  M.saveStore(true)
  notifyUIChange()
end

--------------------------------------------------------------------------------
-- Reason Matching Helpers for Hospital:spendMoney / Hospital:receiveMoney
--------------------------------------------------------------------------------

local function isMachineObjectName(name)
  if type(name) ~= "string" or name == "" then return false end
  local app = rawget(_G, "TheApp")
  local objects = app and app.objects
  if type(objects) ~= "table" then return false end
  for _, obj_def in pairs(objects) do
    if type(obj_def) == "table" and obj_def.default_strength then
      local def_name = unwrapStr(obj_def.name, "")
      if def_name == name then
        return true
      end
    end
  end
  return false
end

local function isMachinePurchaseReason(reason_str)
  if type(reason_str) ~= "string" or reason_str == "" then return false end
  local tx = rawget(_G, "_S") and _S.transactions
  if tx and tx.machine_replacement then
    local s_repl = unwrapStr(tx.machine_replacement, "")
    if s_repl ~= "" and reason_str == s_repl then
      return true
    end
  end
  if tx and tx.buy_object then
    local s_buy = unwrapStr(tx.buy_object, "")
    if s_buy ~= "" then
      local pfx = s_buy .. ": "
      if reason_str:sub(1, #pfx) == pfx then
        local obj_name = reason_str:sub(#pfx + 1)
        if isMachineObjectName(obj_name) then
          return true
        end
      end
    end
  end
  return false
end

local function isMachineSaleReason(reason_str)
  if type(reason_str) ~= "string" or reason_str == "" then return false end
  local tx = rawget(_G, "_S") and _S.transactions
  if tx and tx.sell_object then
    local s_sell = unwrapStr(tx.sell_object, "")
    if s_sell ~= "" then
      local pfx = s_sell .. ": "
      if reason_str:sub(1, #pfx) == pfx then
        local obj_name = reason_str:sub(#pfx + 1)
        if isMachineObjectName(obj_name) then
          return true
        end
      end
    end
  end
  return false
end

local function isStaffPayrollReason(reason_str)
  if type(reason_str) ~= "string" or reason_str == "" then return false end
  local tx = rawget(_G, "_S") and _S.transactions
  if not tx then return false end
  if tx.wages then
    local s_wages = unwrapStr(tx.wages, "")
    if s_wages ~= "" and reason_str == s_wages then
      return true
    end
  end
  if tx.hire_staff then
    local s_hire = unwrapStr(tx.hire_staff, "")
    if s_hire ~= "" and reason_str:sub(1, #s_hire) == s_hire then
      return true
    end
  end
  return false
end

--------------------------------------------------------------------------------
-- CorsixTH Gameplay Hooks (Strictly Gated by ModLoader.isGameModeActive)
--------------------------------------------------------------------------------

function M.installHooks()
  if hooks_installed then return end
  hooks_installed = true
  loadStore()

  local HospitalCls = rawget(_G, "Hospital")
  local WorldCls = rawget(_G, "World")
  local MachineCls = rawget(_G, "Machine")
  local VipCls = rawget(_G, "Vip")
  local UIPlaceObjectsCls = rawget(_G, "UIPlaceObjects")
  local UIEditRoomCls = rawget(_G, "UIEditRoom")

  -- 0. Track room-edit saved machines so re-placing an existing machine does not add +5% Heat
  if UIPlaceObjectsCls and type(UIPlaceObjectsCls.addObjects) == "function" then
    ModLoader.wrapMethod(UIPlaceObjectsCls, "addObjects", function(orig, self, object_list, pay_for, ...)
      if M.isModeActive() and not pay_for and type(object_list) == "table" then
        for _, item in ipairs(object_list) do
          if type(item) == "table" and item.state ~= nil and item.object
              and item.object.default_strength and item.object.id then
            pending_free_replaces[item.object.id] =
              (pending_free_replaces[item.object.id] or 0) + (tonumber(item.qty) or 1)
          end
        end
      end
      return orig(self, object_list, pay_for, ...)
    end, MOD_ID)
  end

  if UIPlaceObjectsCls and type(UIPlaceObjectsCls.close) == "function" then
    ModLoader.wrapMethod(UIPlaceObjectsCls, "close", function(orig, self, ...)
      for k in pairs(pending_free_replaces) do
        pending_free_replaces[k] = nil
      end
      return orig(self, ...)
    end, MOD_ID)
  end

  if UIEditRoomCls and type(UIEditRoomCls.close) == "function" then
    ModLoader.wrapMethod(UIEditRoomCls, "close", function(orig, self, ...)
      for k in pairs(pending_free_replaces) do
        pending_free_replaces[k] = nil
      end
      return orig(self, ...)
    end, MOD_ID)
  end

  -- 1. Hospital:spendMoney -> Smuggled Gear (-40% machines) + Fake Diplomas (-30% hire & wages)
  if HospitalCls and type(HospitalCls.spendMoney) == "function" then
    ModLoader.wrapMethod(HospitalCls, "spendMoney", function(orig, self, amount, reason, changeValue, ...)
      if M.isModeActive() and state and amount and amount > 0 and reason ~= nil
          and self:isPlayerHospital() and not (self.world and self.world.free_build_mode) then
        local reason_str = unwrapStr(reason, "")
        if state.smuggled_gear and isMachinePurchaseReason(reason_str) then
          local discounted = math.max(0, math.floor(amount * (1.0 - M.SMUGGLED_DISCOUNT) + 0.5))
          state.smuggled_saved = (state.smuggled_saved or 0) + (amount - discounted)
          if changeValue == amount then
            changeValue = discounted
          end
          amount = discounted
        elseif state.upgrades and state.upgrades.fake_diplomas and isStaffPayrollReason(reason_str) then
          local discounted = math.max(0, math.floor(amount * 0.70 + 0.5))
          state.wages_saved = (state.wages_saved or 0) + (amount - discounted)
          amount = discounted
        end
      end
      return orig(self, amount, reason, changeValue, ...)
    end, MOD_ID)
  end

  -- 2. Hospital:receiveMoney -> Fence buyback parity (60% refund when selling machines while Smuggled Gear is ON)
  if HospitalCls and type(HospitalCls.receiveMoney) == "function" then
    ModLoader.wrapMethod(HospitalCls, "receiveMoney", function(orig, self, amount, reason, changeValue, ...)
      if M.isModeActive() and state and state.smuggled_gear and amount and amount > 0 and reason ~= nil
          and self:isPlayerHospital() and not (self.world and self.world.free_build_mode) then
        local reason_str = unwrapStr(reason, "")
        if isMachineSaleReason(reason_str) then
          local adjusted = math.max(0, math.floor(amount * (1.0 - M.SMUGGLED_DISCOUNT) + 0.5))
          if changeValue == amount then
            changeValue = adjusted
          end
          amount = adjusted
        end
      end
      return orig(self, amount, reason, changeValue, ...)
    end, MOD_ID)
  end

  -- 3. Machine:Machine & Machine:replaceMachine -> 65% durability & +5% Ministry Heat when Smuggled Gear is ON
  if MachineCls and type(MachineCls.Machine) == "function" then
    ModLoader.wrapMethod(MachineCls, "Machine", function(orig, self, hospital, object_type, ...)
      orig(self, hospital, object_type, ...)
      local free_cnt = object_type and object_type.id and pending_free_replaces[object_type.id]
      if free_cnt and free_cnt > 0 then
        pending_free_replaces[object_type.id] = (free_cnt > 1) and (free_cnt - 1) or nil
        return
      end
      if M.isModeActive() and state and state.smuggled_gear
          and self.hospital and self.hospital:isPlayerHospital()
          and object_type and object_type.default_strength and self.strength then
        self.strength = math.max(2, math.floor(self.strength * M.SMUGGLED_DURABILITY + 0.5))
        state.smuggled_count = (state.smuggled_count or 0) + 1
        M.addHeat(M.SMUGGLED_HEAT, self.world, "Smuggled Machine")
        emitFloating("SMUGGLED GEAR! +5% HEAT", "amber", self.world, self)
      end
    end, MOD_ID)
  end

  if MachineCls and type(MachineCls.replaceMachine) == "function" then
    ModLoader.wrapMethod(MachineCls, "replaceMachine", function(orig, self, cost, ...)
      local r1, r2 = orig(self, cost, ...)
      if M.isModeActive() and state and state.smuggled_gear
          and self.hospital and self.hospital:isPlayerHospital() and self.strength then
        self.strength = math.max(2, math.floor(self.strength * M.SMUGGLED_DURABILITY + 0.5))
        if self.updateDynamicInfo then
          self:updateDynamicInfo()
        end
        state.smuggled_count = (state.smuggled_count or 0) + 1
        M.addHeat(M.SMUGGLED_HEAT, self.world, "Smuggled Replacement")
        emitFloating("SMUGGLED REPLACE! +5% HEAT", "amber", self.world, self)
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 4. Hospital:receiveMoneyForTreatment -> Cut-Rate Experimental Drugs (+55% cure profit)
  if HospitalCls and type(HospitalCls.receiveMoneyForTreatment) == "function" then
    ModLoader.wrapMethod(HospitalCls, "receiveMoneyForTreatment", function(orig, self, patient, ...)
      if M.isModeActive() and state and state.cut_rate_drugs
          and self:isPlayerHospital() and patient and not (self.world and self.world.free_build_mode) then
        local disease_id = patient:getTreatmentDiseaseId()
        local casebook = disease_id and self.disease_casebook and self.disease_casebook[disease_id]
        if casebook and not casebook.pseudo then
          local base = (patient.pay_amount and patient.pay_amount > 0)
            and patient.pay_amount or self:getTreatmentPrice(disease_id)
          local boosted = math.ceil(base * M.CUT_RATE_MULT)
          patient.pay_amount = boosted
          local extra = boosted - base
          state.cut_rate_bonus_cash = (state.cut_rate_bonus_cash or 0) + extra
          state.dirty_cash_earned = (state.dirty_cash_earned or 0) + extra
        end
      end
      return orig(self, patient, ...)
    end, MOD_ID)
  end

  -- 5. Hospital:updateCuredCounts -> Cut-Rate 10% side-effect (+4% Heat, -3 Rep) & Off-Book VIP completion
  if HospitalCls and type(HospitalCls.updateCuredCounts) == "function" then
    ModLoader.wrapMethod(HospitalCls, "updateCuredCounts", function(orig, self, patient, ...)
      local r1, r2 = orig(self, patient, ...)
      if M.isModeActive() and state and self:isPlayerHospital() and patient and not patient.is_debug then
        if state.cut_rate_drugs and math.random() < M.CUT_RATE_RISK then
          state.side_effects_count = (state.side_effects_count or 0) + 1
          self:unconditionalChangeReputation(M.CUT_RATE_REP)
          M.addHeat(M.CUT_RATE_HEAT, self.world, "Experimental Drug Side-Effect")
          emitFloating("SIDE-EFFECT! +4% HEAT -3 REP", "red", self.world, patient)
        end
        if isOffBookPatient(patient) then
          M.completeOffBookContract(self.world, patient)
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 6. Hospital:humanoidDeath & Hospital:updateNotCuredCounts -> Fail active Off-Book VIP if lost
  if HospitalCls and type(HospitalCls.humanoidDeath) == "function" then
    ModLoader.wrapMethod(HospitalCls, "humanoidDeath", function(orig, self, patient, ...)
      local r1, r2 = orig(self, patient, ...)
      if M.isModeActive() and state and self:isPlayerHospital() and patient and isOffBookPatient(patient) then
        state.offbook_contract = nil
        offbook_patients[patient] = nil
        local ui = self.world and self.world.ui
        if ui then
          ModLoader.notify(ui, "Off-Book VIP client died! Contract voided (no Dirty Cash payout).")
        end
        M.saveStore(true)
        notifyUIChange()
      end
      return r1, r2
    end, MOD_ID)
  end

  if HospitalCls and type(HospitalCls.updateNotCuredCounts) == "function" then
    ModLoader.wrapMethod(HospitalCls, "updateNotCuredCounts", function(orig, self, patient, reason, ...)
      local r1, r2 = orig(self, patient, reason, ...)
      if M.isModeActive() and state and self:isPlayerHospital() and patient and isOffBookPatient(patient) then
        state.offbook_contract = nil
        offbook_patients[patient] = nil
        local ui = self.world and self.world.ui
        if ui then
          ModLoader.notify(ui, "Off-Book VIP client left uncured! Contract voided (no payout).")
        end
        M.saveStore(true)
        notifyUIChange()
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 7. World:spawnVIP & Vip:setVIPRating -> Pre-bribed & Bribed VIPs locked to Rating 1
  if WorldCls and type(WorldCls.spawnVIP) == "function" and VipCls then
    ModLoader.wrapMethod(WorldCls, "spawnVIP", function(orig, self, name, ...)
      local r1, r2 = orig(self, name, ...)
      if M.isModeActive() and state and state.next_vip_bribed and type(self.entities) == "table" then
        local hosp = self:getLocalPlayerHospital()
        for i = #self.entities, 1, -1 do
          local ent = self.entities[i]
          if ent and class.is(ent, VipCls) and ent.hospital == hosp and not ent.going_home then
            bribed_vips[ent] = true
            ent.vip_rating = 1
            ent.cash_reward = 4000
            ent.rep_reward = 50
            ent.vip_message = 1
            state.next_vip_bribed = false
            break
          end
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  if VipCls and type(VipCls.setVIPRating) == "function" then
    ModLoader.wrapMethod(VipCls, "setVIPRating", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if M.isModeActive() and state and self.hospital and self.hospital:isPlayerHospital() then
        if bribed_vips[self] or state.next_vip_bribed then
          bribed_vips[self] = true
          state.next_vip_bribed = false
          self.vip_rating = 1
          self.cash_reward = 4000
          self.rep_reward = 50
          self.vip_message = 1
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 8. World:onEndDay & World:onEndMonth -> Raid countdown & Offshore Cayman Account interest
  if WorldCls and type(WorldCls.onEndDay) == "function" then
    ModLoader.wrapMethod(WorldCls, "onEndDay", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      handleEndDay(self)
      return r1, r2
    end, MOD_ID)
  end

  if WorldCls and type(WorldCls.onEndMonth) == "function" then
    ModLoader.wrapMethod(WorldCls, "onEndMonth", function(orig, self, ...)
      local ended = orig(self, ...)
      if not ended then
        handleEndMonth(self)
      end
      return ended
    end, MOD_ID)
  end
end

return M
