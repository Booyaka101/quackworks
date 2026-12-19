-- Hospital Rush: Core State Engine, Persistence & Gameplay Hooks
-- 100% strict.lua and persistance.lua safe:
--   - Zero custom fields or closures ever stored on World, Hospital, Entity, or GameUI.
--   - All runtime state kept in module-local tables and persisted via ModLoader.saveData.

local Data = ModLoader.requireModFile("hospital_rush", "data.lua")
local TH_ok, TH = pcall(require, "TH")

local MOD_ID = "hospital_rush"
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

-- Persistent cross-session store loaded from ModData/hospital_rush/runs.lua
local store = {
  best_score = 0,
  best_wave = 1,
  show_hud = true,
  snapshot_seq = 0,
  snapshots = {}, -- [levelKey .. "@" .. month .. ":" .. day] = { seq, ...state }
}

-- Active in-memory run state for the current game world (nil when not in a level)
local state = nil
local current_level_key = nil
local hooks_installed = false

-- Weak-keyed guard so a VIP instance's reward can never be doubled twice
local doubled_vips = setmetatable({}, { __mode = "k" })

-- UI hooks registered by init.lua so engine can trigger HUD/Panel/Draft updates cleanly
local ui_callbacks = {
  onStateChanged = nil,
  onOpenPerkDraft = nil,
  onSyncHud = nil,
  onCloseAllDialogs = nil,
}

function M.setUICallbacks(cbs)
  if type(cbs) == "table" then
    ui_callbacks.onStateChanged = cbs.onStateChanged
    ui_callbacks.onOpenPerkDraft = cbs.onOpenPerkDraft
    ui_callbacks.onSyncHud = cbs.onSyncHud
    ui_callbacks.onCloseAllDialogs = cbs.onCloseAllDialogs
  end
end

local function makeDefaultState()
  return {
    active = false,
    paused = false,
    wave = 1,
    quarter = 1,
    months_in_quarter = 0, -- 0, 1, 2 (at 3 -> advance quarter)
    total_months = 0,
    mutator_id = nil,
    score = 0,
    perks = {}, -- [perk_id] = stack_count
    pending_drafts = 0,
    cured_in_rush = 0,
    deaths_in_rush = 0,
    repairs_in_rush = 0,
    vip_days_until_audit = nil, -- countdown days for VIP Audit Season bonus visit
    vip_audit_sent = false,
    starter_perk_granted = false,
    last_mutator_id = nil,
    stipend_paid_quarter_key = nil, -- guards Power Surge $1,500 stipend to once per quarter
    -- Per-quarter live impact telemetry (reset cleanly on every quarter mutator roll)
    quarter_bonus_cash = 0,
    quarter_patients = 0,
    quarter_sodas = 0,
    quarter_repairs = 0,
    quarter_deaths = 0,
    quarter_research_pts = 0,
    quarter_vips_pleased = 0,
    -- Round 7 Boss Wave progression & Trophies
    boss_trophies = 0,
    boss_waves_cleared = 0,
  }
end

local function sanitizeState(raw)
  local s = makeDefaultState()
  if type(raw) ~= "table" then return s end
  s.active = raw.active == true
  s.paused = raw.paused == true
  s.wave = math.max(1, math.floor(tonumber(raw.wave) or 1))
  s.quarter = math.max(1, math.min(4, math.floor(tonumber(raw.quarter) or 1)))
  s.months_in_quarter = math.max(0, math.min(2, math.floor(tonumber(raw.months_in_quarter) or 0)))
  s.total_months = math.max(0, math.floor(tonumber(raw.total_months) or 0))
  if type(raw.mutator_id) == "string" and Data.MUTATOR_BY_ID[raw.mutator_id] then
    s.mutator_id = raw.mutator_id
  end
  if type(raw.last_mutator_id) == "string" and Data.MUTATOR_BY_ID[raw.last_mutator_id] then
    s.last_mutator_id = raw.last_mutator_id
  end
  s.score = math.max(0, math.floor(tonumber(raw.score) or 0))
  if type(raw.perks) == "table" then
    for k, v in pairs(raw.perks) do
      if type(k) == "string" and Data.PERK_BY_ID[k] then
        local count = math.floor(tonumber(v) or 0)
        if count > 0 then
          s.perks[k] = count
        end
      end
    end
  end
  s.pending_drafts = math.max(0, math.floor(tonumber(raw.pending_drafts) or 0))
  s.cured_in_rush = math.max(0, math.floor(tonumber(raw.cured_in_rush) or 0))
  s.deaths_in_rush = math.max(0, math.floor(tonumber(raw.deaths_in_rush) or 0))
  s.repairs_in_rush = math.max(0, math.floor(tonumber(raw.repairs_in_rush) or 0))
  if type(raw.vip_days_until_audit) == "number" then
    s.vip_days_until_audit = math.max(0, math.floor(raw.vip_days_until_audit))
  end
  s.vip_audit_sent = raw.vip_audit_sent == true
  s.starter_perk_granted = raw.starter_perk_granted == true
  if type(raw.stipend_paid_quarter_key) == "number" then
    s.stipend_paid_quarter_key = math.floor(raw.stipend_paid_quarter_key)
  end
  s.quarter_bonus_cash = math.max(0, math.floor(tonumber(raw.quarter_bonus_cash) or 0))
  s.quarter_patients = math.max(0, math.floor(tonumber(raw.quarter_patients) or 0))
  s.quarter_sodas = math.max(0, math.floor(tonumber(raw.quarter_sodas) or 0))
  s.quarter_repairs = math.max(0, math.floor(tonumber(raw.quarter_repairs) or 0))
  s.quarter_deaths = math.max(0, math.floor(tonumber(raw.quarter_deaths) or 0))
  s.quarter_research_pts = math.max(0, math.floor(tonumber(raw.quarter_research_pts) or 0))
  s.quarter_vips_pleased = math.max(0, math.floor(tonumber(raw.quarter_vips_pleased) or 0))
  s.boss_trophies = math.max(0, math.floor(tonumber(raw.boss_trophies) or 0))
  s.boss_waves_cleared = math.max(0, math.floor(tonumber(raw.boss_waves_cleared) or 0))
  return s
end

local function cloneStateForSave(s, seq)
  local perks_copy = {}
  for k, v in pairs(s.perks) do
    perks_copy[k] = v
  end
  return {
    seq = seq,
    active = s.active,
    paused = s.paused,
    wave = s.wave,
    quarter = s.quarter,
    months_in_quarter = s.months_in_quarter,
    total_months = s.total_months,
    mutator_id = s.mutator_id,
    last_mutator_id = s.last_mutator_id,
    score = s.score,
    perks = perks_copy,
    pending_drafts = s.pending_drafts,
    cured_in_rush = s.cured_in_rush,
    deaths_in_rush = s.deaths_in_rush,
    repairs_in_rush = s.repairs_in_rush,
    vip_days_until_audit = s.vip_days_until_audit,
    vip_audit_sent = s.vip_audit_sent,
    starter_perk_granted = s.starter_perk_granted,
    stipend_paid_quarter_key = s.stipend_paid_quarter_key,
    quarter_bonus_cash = s.quarter_bonus_cash,
    quarter_patients = s.quarter_patients,
    quarter_sodas = s.quarter_sodas,
    quarter_repairs = s.quarter_repairs,
    quarter_deaths = s.quarter_deaths,
    quarter_research_pts = s.quarter_research_pts,
    quarter_vips_pleased = s.quarter_vips_pleased,
    boss_trophies = s.boss_trophies,
    boss_waves_cleared = s.boss_waves_cleared,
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
  local w = world or (TheApp and TheApp.world)
  if w and w.game_date and w.game_date.monthOfGame and w.game_date.dayOfMonth then
    local m = w.game_date:monthOfGame()
    local d = w.game_date:dayOfMonth()
    return lk .. "@" .. tostring(m) .. ":" .. tostring(d)
  end
  return lk .. "@0:0"
end

local function computeSnapshotKey(world, level_key)
  local w = world or (TheApp and TheApp.world)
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
    store.best_score = math.max(0, math.floor(tonumber(loaded.best_score) or 0))
    store.best_wave = math.max(1, math.floor(tonumber(loaded.best_wave) or 1))
    if loaded.show_hud ~= nil then
      store.show_hud = loaded.show_hud == true
    end
    store.snapshot_seq = math.max(0, math.floor(tonumber(loaded.snapshot_seq) or 0))
    store.snapshots = type(loaded.snapshots) == "table" and loaded.snapshots or {}
  end
end

-- Save cross-session prefs/records and (when persist_snapshot ~= false) current world snapshot
function M.saveStore(persist_snapshot)
  if persist_snapshot == nil then
    persist_snapshot = true
  end
  if state then
    if state.score > store.best_score then
      store.best_score = state.score
    end
    if state.wave > store.best_wave then
      store.best_wave = state.wave
    end
    if persist_snapshot and current_level_key then
      local snap_key = computeSnapshotKey(TheApp and TheApp.world, current_level_key)
      if snap_key then
        store.snapshot_seq = store.snapshot_seq + 1
        if state.active then
          store.snapshots[snap_key] = cloneStateForSave(state, store.snapshot_seq)
        else
          -- Record explicit inactive marker so resetting & saving overwrites any prior active snapshot on the same day
          store.snapshots[snap_key] = { seq = store.snapshot_seq, active = false }
        end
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
end

local function syncHud()
  if ui_callbacks.onSyncHud then
    pcall(ui_callbacks.onSyncHud)
  end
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

local function emitGazetteNews(headline, summary)
  if ModLoader and ModLoader.emit then
    ModLoader.emit("gazette_news", {
      source = MOD_ID,
      category = "hospital_rush",
      headline = headline,
      body = summary,
      summary = summary,
    })
  end
end

-- Query helpers
function M.getState()
  if not state then
    state = makeDefaultState()
  end
  return state
end

function M.getBestScore()
  local s = state and state.score or 0
  return math.max(store.best_score, s)
end

function M.getBestWave()
  local w = state and state.wave or 1
  return math.max(store.best_wave, w)
end

function M.isHudEnabled()
  return store.show_hud == true
end

function M.setHudEnabled(enabled)
  store.show_hud = enabled == true
  M.saveStore(false)
  syncHud()
  notifyUIChange()
end

function M.isRunning()
  return state ~= nil and state.active and not state.paused
end

function M.getActiveMutator()
  if not state or not state.active or not state.mutator_id then
    return nil
  end
  return Data.MUTATOR_BY_ID[state.mutator_id]
end

function M.isMutatorActive(mutator_id)
  return M.isRunning() and state.mutator_id == mutator_id
end

function M.getPerkStacks(perk_id)
  if not M.isRunning() then return 0 end
  return (state.perks and state.perks[perk_id]) or 0
end

function M.getTotalPerkCount()
  if not state or not state.perks then return 0 end
  local total = 0
  for _, v in pairs(state.perks) do
    total = total + v
  end
  return total
end

-- Human-readable live impact summary for the active quarter mutator (Font01V-safe, <= 52 chars)
function M.getQuarterImpactText()
  if not state or not state.active or not state.mutator_id then
    return "Tip: Start Rush for Wave 1 + a Starter Perk!"
  end
  local id = state.mutator_id
  if id == "flu_surge" then
    local a_lbl = state.quarter_patients == 1 and "1 arrival" or string.format("%d arrivals", state.quarter_patients)
    return string.format("Quarter Impact: %s - +$%s cure bonus",
      a_lbl, Data.formatNumber(state.quarter_bonus_cash))
  elseif id == "heatwave" then
    local s_lbl = state.quarter_sodas == 1 and "1 drink sold" or string.format("%d drinks sold", state.quarter_sodas)
    return string.format("Quarter Impact: %s - +$%s bonus",
      s_lbl, Data.formatNumber(state.quarter_bonus_cash))
  elseif id == "power_surge" then
    local r_lbl = state.quarter_repairs == 1 and "1 repair" or string.format("%d repairs", state.quarter_repairs)
    return string.format("Quarter Impact: %s - +$%s grants",
      r_lbl, Data.formatNumber(state.quarter_bonus_cash))
  elseif id == "insurance_boom" then
    local d_lbl = state.quarter_deaths == 1 and "1 death" or string.format("%d deaths", state.quarter_deaths)
    return string.format("Quarter Impact: +$%s bonus - %s",
      Data.formatNumber(state.quarter_bonus_cash), d_lbl)
  elseif id == "vip_audit" then
    if state.quarter_vips_pleased > 0 then
      local v_lbl = state.quarter_vips_pleased == 1 and "1 VIP pleased" or string.format("%d VIPs pleased", state.quarter_vips_pleased)
      return string.format("Quarter Impact: %s - +$%s bonus",
        v_lbl, Data.formatNumber(state.quarter_bonus_cash))
    elseif state.vip_audit_sent then
      return "Quarter Impact: VIP invited - 2x cash active"
    else
      local d = state.vip_days_until_audit or 5
      return string.format("Quarter Impact: VIP audit in %dd - 2x reward", d)
    end
  elseif id == "research_breakthrough" then
    return string.format("Quarter Impact: +%s bonus research pts",
      Data.formatNumber(state.quarter_research_pts))
  elseif id == "boss_bloaty_blitz" then
    local a_lbl = state.quarter_patients == 1 and "1 arrival" or string.format("%d arrivals", state.quarter_patients)
    return string.format("BOSS Impact: %s - +$%s cure bonus",
      a_lbl, Data.formatNumber(state.quarter_bonus_cash))
  elseif id == "boss_inspector_audit" then
    local chest = state.quarter_deaths == 0 and "$4,000 chest LIVE" or "0-death chest lost"
    return string.format("BOSS Impact: %s - +$%s VIP",
      chest, Data.formatNumber(state.quarter_bonus_cash))
  elseif id == "boss_grid_blackout" then
    local r_lbl = state.quarter_repairs == 1 and "1 repair" or string.format("%d repairs", state.quarter_repairs)
    return string.format("BOSS Impact: %s - +$%s grants",
      r_lbl, Data.formatNumber(state.quarter_bonus_cash))
  end
  return "Quarter Impact: Active"
end

function M.getDaysRemainingInQuarter(world)
  if not state or not state.active then return 0 end
  local w = world or (TheApp and TheApp.world)
  if not w or not w.game_date then
    return (3 - state.months_in_quarter) * 30
  end
  local d = w.game_date
  local rem_this_month = math.max(0, d:lastDayOfMonth() - d:dayOfMonth() + 1)
  local months_after = math.max(0, 2 - state.months_in_quarter)
  local extra_days = 0
  local m = d:monthOfYear()
  for i = 1, months_after do
    local next_m = ((m + i - 1) % 12) + 1
    extra_days = extra_days + Date.daysPerMonth(next_m)
  end
  return rem_this_month + extra_days
end

function M.addScore(points)
  if not M.isRunning() then return end
  local mult = Data.getWaveScoreMultiplier(state.wave)
    * (1.0 + Data.getBossTrophyScoreBonus(state.boss_trophies))
  local delta = math.floor(points * mult + 0.5)
  state.score = math.max(0, state.score + delta)
  if state.score > store.best_score then
    store.best_score = state.score
  end
end

local function refreshWorldSpawnDates(world)
  local w = world or (TheApp and TheApp.world)
  if w and w.updateSpawnDates then
    pcall(w.updateSpawnDates, w)
  end
end

-- Recompute handyman speeds immediately when pausing/resuming/resetting Rush
local function refreshHandymanSpeeds(world)
  local w = world or (TheApp and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not hosp or not hosp.staff then return end
  for _, staff in ipairs(hosp.staff) do
    if class.is(staff, Handyman) and staff.updateSpeed then
      pcall(staff.updateSpeed, staff)
    end
  end
end

-- Check if a VIP is already in the world, awaiting announcement, or queued as a fax invite
local function isVipAlreadyActiveOrPending(world, hosp)
  if hosp and hosp.announce_vip and hosp.announce_vip > 0 then
    return true
  end
  if world and world.entities then
    for _, e in ipairs(world.entities) do
      if class.is(e, Vip) then
        return true
      end
    end
  end
  local bp = world and world.ui and world.ui.bottom_panel
  if bp and type(bp.message_queue) == "table" then
    for _, msg in ipairs(bp.message_queue) do
      if msg and msg.type == "personality" then
        return true
      end
    end
  end
  return false
end

local function getQuarterKey()
  return state.wave * 10 + state.quarter
end

local function applyMutatorEntryEffects(mutator_id, world, ui)
  local w = world or (TheApp and TheApp.world)
  local u = ui or (w and w.ui) or (TheApp and TheApp.ui)
  local hosp = w and w:getLocalPlayerHospital()
  local mut = Data.MUTATOR_BY_ID[mutator_id]
  if not mut then return end

  -- Reset per-quarter VIP audit tracker & live quarter impact telemetry
  state.vip_days_until_audit = nil
  state.vip_audit_sent = false
  state.quarter_bonus_cash = 0
  state.quarter_patients = 0
  state.quarter_sodas = 0
  state.quarter_repairs = 0
  state.quarter_deaths = 0
  state.quarter_research_pts = 0
  state.quarter_vips_pleased = 0

  if mutator_id == "power_surge" then
    local qkey = getQuarterKey()
    if state.stipend_paid_quarter_key ~= qkey then
      state.stipend_paid_quarter_key = qkey
      if hosp and not (w and w.free_build_mode) then
        hosp:receiveMoney(1500, "Power Surge Maintenance Stipend")
        state.quarter_bonus_cash = state.quarter_bonus_cash + 1500
        emitFloating("+$1,500 STIPEND!", "amber")
      end
    end
  elseif mutator_id == "boss_grid_blackout" then
    local qkey = getQuarterKey()
    if state.stipend_paid_quarter_key ~= qkey then
      state.stipend_paid_quarter_key = qkey
      if hosp and not (w and w.free_build_mode) then
        hosp:receiveMoney(3000, "Boss Blackout Emergency Grant")
        state.quarter_bonus_cash = state.quarter_bonus_cash + 3000
        emitFloating("+$3,000 BOSS GRANT!", "amber")
      end
    end
  elseif mutator_id == "vip_audit" or mutator_id == "boss_inspector_audit" then
    state.vip_days_until_audit = math.random(5, 10)
    state.vip_audit_sent = false
  end

  refreshWorldSpawnDates(w)
  if mut.is_boss then
    local boss_tag = (mut.short_tag or mut.name or "CRISIS"):gsub("^BOSS:%s*", "")
    emitFloating("BOSS WAVE: " .. boss_tag, "red")
    emitGazetteNews(
      "BOSS WAVE ALERT: " .. mut.name:upper() .. "!",
      string.format("Wave %d climax hits the hospital: %s", state.wave, mut.summary)
    )
  else
    emitFloating("MUTATOR: " .. mut.short_tag, "amber")
  end

  if u then
    ModLoader.notify(u, mut.adviser_msg)
  end
end

function M.rollQuarterMutator(world, ui)
  if not state then return nil end
  local picked
  -- Every 3rd Wave (Wave 3, 6, 9...) culminates in a Mega-Boss Crisis in Q4!
  if Data.isBossWave(state.wave) and state.quarter == 4 then
    picked = Data.drawBossMutator(state.last_mutator_id)
  else
    local candidates = {}
    for _, mut in ipairs(Data.MUTATORS) do
      if mut.id ~= state.last_mutator_id then
        candidates[#candidates + 1] = mut
      end
    end
    if #candidates == 0 then
      candidates = Data.MUTATORS
    end
    picked = candidates[math.random(1, #candidates)]
  end
  state.mutator_id = picked.id
  state.last_mutator_id = picked.id
  applyMutatorEntryEffects(picked.id, world, ui)
  return picked
end

-- Trigger a Wave 3/6/9 Mega-Boss Crisis cleanly (useful for testing & boss showcase)
function M.triggerBossWave(world, ui, boss_id)
  local w = world or (TheApp and TheApp.world)
  local u = ui or (w and w.ui) or (TheApp and TheApp.ui)
  if not state or not state.active then
    M.startRun(u)
  end
  if not Data.isBossWave(state.wave) then
    state.wave = 3
  end
  state.quarter = 4
  state.months_in_quarter = 0
  state.paused = false
  local picked = (boss_id and Data.MUTATOR_BY_ID[boss_id] and Data.MUTATOR_BY_ID[boss_id].is_boss)
    and Data.MUTATOR_BY_ID[boss_id]
    or Data.drawBossMutator(state.last_mutator_id)
  state.mutator_id = picked.id
  state.last_mutator_id = picked.id
  applyMutatorEntryEffects(picked.id, w, u)
  M.saveStore(true)
  syncHud()
  notifyUIChange()
  return picked
end

-- Start a fresh Hospital Rush run
function M.startRun(ui)
  local world = TheApp and TheApp.world
  if not world or (world.map and world.map.level_number == "MAP EDITOR") then
    return false
  end
  if not current_level_key then
    current_level_key = computeLevelKey(world)
  end
  state = makeDefaultState()
  state.active = true
  state.paused = false
  state.wave = 1
  state.quarter = 1
  state.months_in_quarter = 0
  state.pending_drafts = 1 -- Starter Perk Draft so players feel the fun right away!
  state.starter_perk_granted = true

  M.rollQuarterMutator(world, ui or world.ui)
  M.saveStore(true)
  syncHud()
  notifyUIChange()

  if ui_callbacks.onOpenPerkDraft then
    pcall(ui_callbacks.onOpenPerkDraft, ui or world.ui, false, "Starter Perk Draft")
  end
  return true
end

function M.togglePause(ui)
  if not state or not state.active then return false end
  state.paused = not state.paused
  local world = TheApp and TheApp.world
  refreshWorldSpawnDates(world)
  refreshHandymanSpeeds(world)
  M.saveStore(true)
  if ui then
    if state.paused then
      ModLoader.notify(ui, "Hospital Rush PAUSED. All mutators and perk modifiers are suspended.")
    else
      local mut = M.getActiveMutator()
      ModLoader.notify(ui, "Hospital Rush RESUMED! Active mutator: " .. (mut and mut.name or "None") .. ".")
    end
  end
  syncHud()
  notifyUIChange()
  return true
end

function M.resetRun(ui)
  local world = TheApp and TheApp.world
  state = makeDefaultState()
  refreshWorldSpawnDates(world)
  refreshHandymanSpeeds(world)
  M.saveStore(true)
  if ui then
    ModLoader.notify(ui, "Hospital Rush reset. All wave mutators and perks have been cleared.")
  end
  syncHud()
  notifyUIChange()
  return true
end

function M.selectPerk(perk_id, is_test_mode, ui)
  local perk = Data.PERK_BY_ID[perk_id]
  if not perk then return false end
  if not state then
    state = makeDefaultState()
  end

  -- Preview / test draft is ALWAYS read-only so it can never grant free perks or affect active High Scores
  if is_test_mode then
    if ui then
      local tail = state.active
        and "Preview only - active Rush run perks and score unchanged."
        or "Start a Rush run to draft and stack perks!"
      ModLoader.notify(ui, "Perk Preview: " .. perk.name .. " (" .. perk.effect .. "). " .. tail)
    end
    notifyUIChange()
    return true
  end

  if not state.active or state.pending_drafts <= 0 then
    return false
  end

  state.perks[perk_id] = (state.perks[perk_id] or 0) + 1
  state.pending_drafts = math.max(0, state.pending_drafts - 1)

  if perk_id == "turbo_handymen" then
    refreshHandymanSpeeds(TheApp and TheApp.world)
  end

  local stacks = state.perks[perk_id]
  emitFloating("PERK DRAFTED: " .. perk.name, "gold")
  if ui then
    if ui.playSound then
      pcall(ui.playSound, ui, "cheer.wav")
    end
    ModLoader.notify(ui, string.format("Perk Drafted: %s (x%d)! %s", perk.name, stacks, perk.effect))
  end

  M.saveStore(true)
  syncHud()
  notifyUIChange()
  return true
end

-- World lifecycle hooks called from init.lua
function M.onWorldCreated(world)
  loadStore()
  if world and world.map and world.map.level_number ~= "MAP EDITOR" then
    current_level_key = computeLevelKey(world)
  else
    current_level_key = nil
  end
  -- Fresh level ALWAYS starts cleanly inactive so vanilla gameplay and other levels never leak state
  state = makeDefaultState()
  notifyUIChange()
end

function M.onWorldLoaded(world)
  loadStore()
  if world and world.map and world.map.level_number ~= "MAP EDITOR" then
    current_level_key = computeLevelKey(world)
    local snap_key = computeSnapshotKey(world, current_level_key)
    local legacy_key = computeLegacySnapshotKey(world, current_level_key)
    local saved = (snap_key and store.snapshots[snap_key])
      or (legacy_key and store.snapshots[legacy_key])
    if saved and saved.active == true then
      state = sanitizeState(saved)
      refreshWorldSpawnDates(world)
      refreshHandymanSpeeds(world)
    else
      state = makeDefaultState()
    end
  else
    current_level_key = nil
    state = makeDefaultState()
  end
  syncHud()
  notifyUIChange()
end

function M.onWorldExited()
  -- Persist best_score/best_wave without creating a phantom snapshot for an unsaved exit
  M.saveStore(false)
  if ui_callbacks.onCloseAllDialogs then
    pcall(ui_callbacks.onCloseAllDialogs)
  end
  state = nil
  current_level_key = nil
end

-- Internal helper: compute treatment income multiplier
local function computeTreatmentMultiplier(is_cure)
  if not M.isRunning() then return 1.0 end
  local mult = 1.0
  if is_cure and state.mutator_id == "flu_surge" then
    mult = mult + 0.25
  elseif is_cure and state.mutator_id == "boss_bloaty_blitz" then
    mult = mult + 0.50
  end
  if state.mutator_id == "insurance_boom" then
    mult = mult + 0.35
  end
  local vip_deals = M.getPerkStacks("vip_insurance_deals")
  if vip_deals > 0 then
    mult = mult + Data.getVipInsuranceBonus(vip_deals)
  end
  if is_cure and state.boss_trophies and state.boss_trophies > 0 then
    mult = mult + Data.getBossTrophyCureBonus(state.boss_trophies)
  end
  return mult
end

-- Internal helper: advance quarter/year at end of month
local function handleRushEndMonth(world)
  if not M.isRunning() then return end
  state.total_months = state.total_months + 1
  state.months_in_quarter = state.months_in_quarter + 1

  -- Small monthly survival score
  local hosp = world:getLocalPlayerHospital()
  local rep_bonus = hosp and math.floor((hosp.reputation or 500) / 25) or 0
  M.addScore(50 + rep_bonus)

  if state.months_in_quarter >= 3 then
    local prev_mut = M.getActiveMutator()
    local prev_deaths = state.quarter_deaths or 0
    state.months_in_quarter = 0
    state.quarter = state.quarter + 1
    -- Quarter survived bonus
    M.addScore(150)

    local year_completed = false
    local boss_cleared = false
    local survived_wave = state.wave
    if state.quarter > 4 then
      state.quarter = 1
      state.wave = state.wave + 1
      year_completed = true
      if state.wave > store.best_wave then
        store.best_wave = state.wave
      end

      if Data.isBossWave(survived_wave) or (prev_mut and prev_mut.is_boss) then
        boss_cleared = true
        -- Inspector General's Audit Zero-Death Bonus Chest (+$4,000!)
        if prev_mut and prev_mut.id == "boss_inspector_audit" and prev_deaths == 0
            and hosp and not (world and world.free_build_mode) then
          hosp:receiveMoney(4000, "Inspector General Zero-Death Bonus")
          emitFloating("+$4,000 ZERO-DEATH CHEST!", "gold")
        end
        state.boss_trophies = (state.boss_trophies or 0) + 1
        state.boss_waves_cleared = (state.boss_waves_cleared or 0) + 1
        -- Double wave-clear score + Epic 2-Pick Perk Draft!
        M.addScore(1000 * survived_wave)
        state.pending_drafts = state.pending_drafts + 2
        emitGazetteNews(
          string.format("BOSS WAVE %d CONQUERED - TROPHY %d!", survived_wave, state.boss_trophies),
          string.format("Hospital survived %s and claimed a permanent Boss Trophy (+5%% cures, +10%% score)!",
            prev_mut and prev_mut.name or "Boss Crisis")
        )
      else
        -- Standard year survived big score bonus + 1 Perk Draft
        M.addScore(500 * survived_wave)
        state.pending_drafts = state.pending_drafts + 1
      end
    end

    M.rollQuarterMutator(world, world.ui)

    if year_completed and world.ui then
      if boss_cleared then
        emitFloating(string.format("BOSS WAVE %d CLEARED! TROPHY %d", survived_wave, state.boss_trophies), "gold")
      else
        emitFloating(string.format("WAVE %d COMPLETE!", survived_wave), "gold")
      end
      if world.ui.playSound then
        pcall(world.ui.playSound, world.ui, "cheer.wav")
      end
      if boss_cleared then
        ModLoader.notify(world.ui, string.format(
          "BOSS WAVE %d CONQUERED! Boss Trophy %d earned + EPIC DRAFT (2 Perk Picks)!",
          survived_wave, state.boss_trophies
        ))
        if ui_callbacks.onOpenPerkDraft then
          pcall(ui_callbacks.onOpenPerkDraft, world.ui, false,
            string.format("BOSS WAVE %d CLEARED - EPIC DRAFT (2 PICKS)", survived_wave))
        end
      else
        ModLoader.notify(world.ui, string.format(
          "Hospital Rush Wave %d COMPLETE! Choose 1 of 3 Perks for Wave %d!",
          survived_wave, state.wave
        ))
        if ui_callbacks.onOpenPerkDraft then
          pcall(ui_callbacks.onOpenPerkDraft, world.ui, false,
            string.format("Wave %d Complete - Perk Draft", survived_wave))
        end
      end
    end
  end

  M.saveStore(true)
  notifyUIChange()
end

-- Internal helper: daily tick for VIP Audit Season & Boss Inspector Audit bonus visit
local function handleRushEndDay(world)
  if not state or not state.active then return end
  if M.isRunning() and (state.mutator_id == "vip_audit" or state.mutator_id == "boss_inspector_audit")
      and not state.vip_audit_sent then
    if state.vip_days_until_audit == nil then
      state.vip_days_until_audit = 5
    elseif state.vip_days_until_audit > 0 then
      state.vip_days_until_audit = state.vip_days_until_audit - 1
    end
    if state.vip_days_until_audit <= 0 then
      local hosp = world:getLocalPlayerHospital()
      if hosp and hosp.opened and #world.rooms > 0 and hosp:hasReceptionDesk(true) then
        if isVipAlreadyActiveOrPending(world, hosp) then
          -- Defer cleanly until current VIP visit or invite resolves
          state.vip_days_until_audit = 3
        else
          state.vip_audit_sent = true
          hosp:createVip()
          if world.ui then
            if state.mutator_id == "boss_inspector_audit" then
              ModLoader.notify(world.ui, "Inspector General Audit: The Inspector General is requesting a visit for 2x cash + $4,000 zero-death chest!")
            else
              ModLoader.notify(world.ui, "VIP Audit Season: A bonus VIP inspector is requesting a visit for 2x cash reward!")
            end
          end
        end
      end
    end
  end
  notifyUIChange()
end

-- Install all CorsixTH gameplay hooks via ModLoader.wrapMethod (idempotent)
function M.installHooks()
  if hooks_installed then return end
  hooks_installed = true
  loadStore()

  -- 1. World:updateSpawnDates -> Escalating wave intensity + Flu Surge (+50% spawns)
  ModLoader.wrapMethod(World, "updateSpawnDates", function(orig, self, ...)
    if M.isRunning() and self.spawn_rate and self.spawn_rate > 0 then
      local mult = Data.getWaveSpawnMultiplier(state.wave)
      if state.mutator_id == "flu_surge" then
        mult = mult * 1.50
      elseif state.mutator_id == "boss_bloaty_blitz" then
        mult = mult * 1.80
      end
      local saved_rate = self.spawn_rate
      self.spawn_rate = saved_rate * mult
      local ok, r1, r2, r3 = pcall(orig, self, ...)
      self.spawn_rate = saved_rate
      if not ok then error(r1, 0) end
      return r1, r2, r3
    end
    return orig(self, ...)
  end, MOD_ID)

  -- 2. World:onEndDay -> VIP Audit bonus visit countdown & UI refresh
  ModLoader.wrapMethod(World, "onEndDay", function(orig, self, ...)
    local r1, r2 = orig(self, ...)
    handleRushEndDay(self)
    return r1, r2
  end, MOD_ID)

  -- 3. World:onEndMonth -> Quarter / Wave progression, Mutator rolls, Annual Perk Draft
  ModLoader.wrapMethod(World, "onEndMonth", function(orig, self, ...)
    local ended = orig(self, ...)
    if not ended then
      handleRushEndMonth(self)
    end
    return ended
  end, MOD_ID)

  -- 4. Hospital:receiveMoneyForTreatment -> Flu Surge (+25% cures), Insurance Boom (+35%), VIP Insurance Deals (+15%/stack, max +75%)
  ModLoader.wrapMethod(Hospital, "receiveMoneyForTreatment", function(orig, self, patient, ...)
    if M.isRunning() and self:isPlayerHospital() and patient and not (self.world and self.world.free_build_mode) then
      local disease_id = patient:getTreatmentDiseaseId()
      local casebook = disease_id and self.disease_casebook and self.disease_casebook[disease_id]
      if casebook then
        local is_cure = not casebook.pseudo
        local mult = computeTreatmentMultiplier(is_cure)
        if mult > 1.0 then
          local base = (patient.pay_amount and patient.pay_amount > 0)
              and patient.pay_amount or self:getTreatmentPrice(disease_id)
          local boosted = math.ceil(base * mult)
          patient.pay_amount = boosted
          -- Track live quarter mutator bonus cash (Flu Surge +25% / Bloaty Blitz +50% / Insurance Boom +35%)
          local mut_bonus_rate = 0
          if is_cure and state.mutator_id == "flu_surge" then
            mut_bonus_rate = mut_bonus_rate + 0.25
          elseif is_cure and state.mutator_id == "boss_bloaty_blitz" then
            mut_bonus_rate = mut_bonus_rate + 0.50
          elseif state.mutator_id == "insurance_boom" then
            mut_bonus_rate = mut_bonus_rate + 0.35
          end
          if mut_bonus_rate > 0 then
            state.quarter_bonus_cash = state.quarter_bonus_cash + math.ceil(base * mut_bonus_rate)
          end
        end
      end
    end
    return orig(self, patient, ...)
  end, MOD_ID)

  -- 4b. Hospital:addPatient -> Track Flu Surge quarter arrivals for live impact display
  if Hospital.addPatient then
    ModLoader.wrapMethod(Hospital, "addPatient", function(orig, self, patient, ...)
      local r1, r2 = orig(self, patient, ...)
      if M.isRunning() and self:isPlayerHospital() and patient then
        state.quarter_patients = state.quarter_patients + 1
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 5. Hospital:sellSodaToPatient -> Heatwave (+20% drinks machine revenue)
  ModLoader.wrapMethod(Hospital, "sellSodaToPatient", function(orig, self, patient, ...)
    local r1, r2 = orig(self, patient, ...)
    if M.isMutatorActive("heatwave") and self:isPlayerHospital() and not (self.world and self.world.free_build_mode) then
      local gbv = self.world and self.world.map and self.world.map.level_config and self.world.map.level_config.gbv
      local soda_price = (gbv and gbv.SodaPrice) or 20
      local bonus = math.max(1, math.ceil(soda_price * 0.20))
      self:receiveMoney(bonus, "Heatwave Drinks Bonus")
      state.quarter_sodas = state.quarter_sodas + 1
      state.quarter_bonus_cash = state.quarter_bonus_cash + bonus
      M.addScore(5)
    end
    return r1, r2
  end, MOD_ID)

  -- 6. Humanoid:tickDay -> Heatwave ambient heat surge (+0.032/day; counterable by dialing back radiators)
  ModLoader.wrapMethod(Humanoid, "tickDay", function(orig, self, ...)
    local proceed = orig(self, ...)
    if proceed and M.isMutatorActive("heatwave") and self.hospital and self.hospital:isPlayerHospital() then
      self:changeAttribute("warmth", 0.032)
    end
    return proceed
  end, MOD_ID)

  -- 7. Patient:tickDay -> Heatwave faster thirst buildup (balanced pressure driving drinks machine traffic)
  ModLoader.wrapMethod(Patient, "tickDay", function(orig, self, ...)
    local r1, r2 = orig(self, ...)
    if M.isMutatorActive("heatwave") and self.hospital and self.hospital:isPlayerHospital()
        and not self.is_emergency and not self.going_home and not self.dead then
      self:changeAttribute("thirst", 0.020 + 0.010 * math.random())
    end
    return r1, r2
  end, MOD_ID)

  -- 8. Machine:incrementUsageCounts -> Power Surge (50%) & Boss Grid Blackout (75%) extra wear
  ModLoader.wrapMethod(Machine, "incrementUsageCounts", function(orig, self, total_usage_only, is_earthquake, ...)
    local r1, r2 = orig(self, total_usage_only, is_earthquake, ...)
    if M.isRunning() and not total_usage_only
        and self.hospital and self.hospital:isPlayerHospital() then
      local chance = 0
      if state.mutator_id == "power_surge" then
        chance = 0.50
      elseif state.mutator_id == "boss_grid_blackout" then
        chance = 0.75
      end
      if chance > 0 and math.random() < chance then
        self.times_used = math.max(0, (self.times_used or 0) + 1)
      end
    end
    return r1, r2
  end, MOD_ID)

  -- 9. Machine:createHandymanActions -> Power Surge (+50%), Boss Blackout (+60%) & Turbo Handymen faster repair frames
  ModLoader.wrapMethod(Machine, "createHandymanActions", function(orig, self, handyman, ...)
    local r1, r2 = orig(self, handyman, ...)
    if M.isRunning() and self.hospital and self.hospital:isPlayerHospital() and handyman and handyman.action_queue then
      local speed_mult = 1.0
      if state.mutator_id == "power_surge" then
        speed_mult = speed_mult + 0.50
      elseif state.mutator_id == "boss_grid_blackout" then
        speed_mult = speed_mult + 0.60
      end
      local turbo = M.getPerkStacks("turbo_handymen")
      if turbo > 0 then
        speed_mult = speed_mult + Data.getTurboHandymanBonus(turbo)
      end
      if speed_mult > 1.0 then
        for _, act in ipairs(handyman.action_queue) do
          if act.name == "use_object" and act.object == self and act.min_length then
            act.min_length = math.max(4, math.floor(act.min_length / speed_mult))
          end
        end
      end
    end
    return r1, r2
  end, MOD_ID)

  -- 10. Machine:machineRepaired -> Power Surge (+$100) & Boss Grid Blackout (+$300 triple bonus)
  ModLoader.wrapMethod(Machine, "machineRepaired", function(orig, self, room, strength_reducible, ...)
    local r1, r2 = orig(self, room, strength_reducible, ...)
    if M.isRunning() and self.hospital and self.hospital:isPlayerHospital() then
      state.repairs_in_rush = state.repairs_in_rush + 1
      M.addScore(15)
      local w = self.world or (self.hospital and self.hospital.world)
      if not (w and w.free_build_mode) then
        if state.mutator_id == "power_surge" then
          self.hospital:receiveMoney(100, "Power Surge Repair Bonus")
          state.quarter_repairs = state.quarter_repairs + 1
          state.quarter_bonus_cash = state.quarter_bonus_cash + 100
          M.addScore(20)
          emitFloating("+$100 REPAIR BONUS", "cyan", self)
        elseif state.mutator_id == "boss_grid_blackout" then
          self.hospital:receiveMoney(300, "Boss Blackout Triple Repair Bonus")
          state.quarter_repairs = state.quarter_repairs + 1
          state.quarter_bonus_cash = state.quarter_bonus_cash + 300
          M.addScore(40)
          emitFloating("+$300 BLACKOUT REPAIR", "cyan", self)
        end
      end
    end
    return r1, r2
  end, MOD_ID)

  -- 11. Machine:Machine & Machine:replaceMachine -> Heavy-Duty Machinery (+25% starting strength/stack, max +125%)
  local function applyHeavyDutyStrength(machine)
    if not M.isRunning() then return end
    local stacks = M.getPerkStacks("heavy_duty_machinery")
    if stacks > 0 and machine.strength and machine.hospital and machine.hospital:isPlayerHospital() then
      local boosted = math.ceil(machine.strength * (1.0 + Data.getHeavyDutyBonus(stacks)))
      machine.strength = math.min(50, boosted)
    end
  end

  ModLoader.wrapMethod(Machine, "Machine", function(orig, self, ...)
    orig(self, ...)
    applyHeavyDutyStrength(self)
  end, MOD_ID)

  ModLoader.wrapMethod(Machine, "replaceMachine", function(orig, self, cost, ...)
    local r1, r2 = orig(self, cost, ...)
    applyHeavyDutyStrength(self)
    if self.updateDynamicInfo then
      self:updateDynamicInfo()
    end
    return r1, r2
  end, MOD_ID)

  -- 12. ResearchDepartment:addResearchPoints -> Research Breakthrough (+60%) + Research Grant (+30%/stack, max +150%)
  ModLoader.wrapMethod(ResearchDepartment, "addResearchPoints", function(orig, self, points, ...)
    if M.isRunning() and points and points > 0 and self.hospital and self.hospital:isPlayerHospital() then
      local mult = 1.0
      if state.mutator_id == "research_breakthrough" then
        mult = mult + 0.60
      end
      local grant = M.getPerkStacks("research_grant")
      if grant > 0 then
        mult = mult + Data.getResearchGrantBonus(grant)
      end
      if mult > 1.0 then
        local orig_pts = points
        points = math.ceil(orig_pts * mult)
        if state.mutator_id == "research_breakthrough" then
          state.quarter_research_pts = state.quarter_research_pts + math.ceil(orig_pts * 0.60)
        end
      end
    end
    return orig(self, points, ...)
  end, MOD_ID)

  -- 13. Vip:setVIPRating -> VIP Audit Season 2x cash reward (guarded once per VIP) & Rush score bonus
  ModLoader.wrapMethod(Vip, "setVIPRating", function(orig, self, ...)
    local r1, r2 = orig(self, ...)
    if M.isRunning() and self.hospital and self.hospital:isPlayerHospital() and not doubled_vips[self] then
      doubled_vips[self] = true
      if (state.mutator_id == "vip_audit" or state.mutator_id == "boss_inspector_audit")
          and self.vip_rating and self.vip_rating <= 7
          and self.cash_reward and self.cash_reward > 0 then
        local bonus = self.cash_reward
        self.cash_reward = self.cash_reward * 2
        state.quarter_vips_pleased = state.quarter_vips_pleased + 1
        state.quarter_bonus_cash = state.quarter_bonus_cash + bonus
        M.addScore(250)
      elseif self.vip_rating and self.vip_rating <= 7 then
        M.addScore(100)
      end
    end
    return r1, r2
  end, MOD_ID)

  -- 14. Staff:tire -> Ergonomic Chairs (-25% fatigue/stack, capped at -75%; Receptionists never tire in TH)
  ModLoader.wrapMethod(Staff, "tire", function(orig, self, amount, ...)
    local RecepClass = rawget(_G, "Receptionist")
    if M.isRunning() and amount and amount == amount and amount > 0
        and not (RecepClass and class.is(self, RecepClass))
        and self.hospital and self.hospital:isPlayerHospital() then
      local stacks = M.getPerkStacks("ergonomic_chairs")
      if stacks > 0 then
        amount = amount * Data.getFatigueMultiplier(stacks)
      end
    end
    return orig(self, amount, ...)
  end, MOD_ID)

  -- 15. Staff:updateSpeed & Entity:setTimer & Plant:restoreToFullHealth -> Turbo Handymen (capped at +150%)
  ModLoader.wrapMethod(Staff, "updateSpeed", function(orig, self, ...)
    local r1, r2 = orig(self, ...)
    if M.isRunning() and class.is(self, Handyman) and self.hospital and self.hospital:isPlayerHospital() then
      if M.getPerkStacks("turbo_handymen") > 0 and not self:isCrackUpTired() then
        self.speed = "fast"
        self.slow_animation = false
      end
    end
    return r1, r2
  end, MOD_ID)

  ModLoader.wrapMethod(Entity, "setTimer", function(orig, self, tick_count, f, ...)
    if tick_count and tick_count > 2 and M.isRunning()
        and class.is(self, Handyman) and self.hospital and self.hospital:isPlayerHospital() then
      local stacks = M.getPerkStacks("turbo_handymen")
      if stacks > 0 and self.action_queue and self.action_queue[1] then
        local aname = self.action_queue[1].name
        if aname == "sweep_floor" or aname == "use_object" then
          local speed_mult = 1.0 + Data.getTurboHandymanBonus(stacks)
          tick_count = math.max(1, math.floor(tick_count / speed_mult))
        end
      end
    end
    return orig(self, tick_count, f, ...)
  end, MOD_ID)

  local PlantClass = rawget(_G, "Plant")
  if PlantClass then
    ModLoader.wrapMethod(PlantClass, "restoreToFullHealth", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if M.isRunning() and self.timer_time and self.timer_time > 2
          and self.hospital and self.hospital:isPlayerHospital() then
        local stacks = M.getPerkStacks("turbo_handymen")
        if stacks > 0 then
          local speed_mult = 1.0 + Data.getTurboHandymanBonus(stacks)
          self.timer_time = math.max(1, math.floor(self.timer_time / speed_mult))
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- 16. Doctor:updateSkill -> Fast-Track Residency (+35% doctor training speed/stack, max +175%)
  ModLoader.wrapMethod(Doctor, "updateSkill", function(orig, self, trait, amount, ...)
    if M.isRunning() and amount and amount == amount and amount > 0
        and self.hospital and self.hospital:isPlayerHospital() then
      local stacks = M.getPerkStacks("fast_track_residency")
      if stacks > 0 then
        amount = amount * (1.0 + Data.getFastTrackBonus(stacks))
      end
    end
    return orig(self, trait, amount, ...)
  end, MOD_ID)

  -- 17. Hospital:changeReputation -> Insurance Boom stricter death penalty + Hospital Prestige cushion & cure bonus
  local vanilla_rep_table = {
    cured = 1,
    death = -4,
    kicked = -3,
    emergency_success = 15,
    emergency_failed = -20,
    over_priced = -2,
    under_priced = 1,
    room_crash = -50,
  }

  ModLoader.wrapMethod(Hospital, "changeReputation", function(orig, self, reason, disease, valueChange, ...)
    if M.isRunning() and self:isPlayerHospital() then
      local prestige = M.getPerkStacks("hospital_prestige")
      local insurance_boom = state.mutator_id == "insurance_boom"
      if prestige > 0 or (insurance_boom and reason == "death") then
        local amount = valueChange
        if amount == nil then
          if reason == "autopsy_discovered" then
            local gbv = self.world and self.world.map and self.world.map.level_config and self.world.map.level_config.gbv
            local rep_hit_perc = gbv and gbv.AutopsyRepHitPercent
            amount = rep_hit_perc and math.floor(-self.reputation * rep_hit_perc / 100) or -70
          else
            amount = vanilla_rep_table[reason]
          end
        end
        if type(amount) == "number" then
          if insurance_boom and reason == "death" then
            amount = amount - 3
          end
          if prestige > 0 then
            if reason == "cured" then
              amount = amount + Data.getPrestigeCureBonus(prestige)
            elseif amount < 0 then
              local mult = Data.getPrestigeLossMultiplier(prestige)
              amount = math.min(-1, math.ceil(amount * mult))
            end
          end
          valueChange = amount
        end
      end
    end
    return orig(self, reason, disease, valueChange, ...)
  end, MOD_ID)

  -- 18. Hospital:updateCuredCounts & Hospital:humanoidDeath -> Live Rush Score tracking
  ModLoader.wrapMethod(Hospital, "updateCuredCounts", function(orig, self, patient, ...)
    local r1, r2 = orig(self, patient, ...)
    if M.isRunning() and self:isPlayerHospital() and patient and not patient.is_debug then
      state.cured_in_rush = state.cured_in_rush + 1
      M.addScore(25)
    end
    return r1, r2
  end, MOD_ID)

  ModLoader.wrapMethod(Hospital, "humanoidDeath", function(orig, self, patient, ...)
    local r1, r2 = orig(self, patient, ...)
    if M.isRunning() and self:isPlayerHospital() and patient and not patient.is_debug then
      state.deaths_in_rush = state.deaths_in_rush + 1
      state.quarter_deaths = state.quarter_deaths + 1
      state.score = math.max(0, state.score - 40)
    end
    return r1, r2
  end, MOD_ID)

  -- 19. Hospital:spendMoney -> Bulk Medical Supply (-20% staff hire, room build & equipment cost, capped at -45%)
  ModLoader.wrapMethod(Hospital, "spendMoney", function(orig, self, amount, reason, changeValue, ...)
    if M.isRunning() and amount and amount > 0 and reason ~= nil
        and self:isPlayerHospital() and not (self.world and self.world.free_build_mode) then
      local discount = Data.getBulkSupplyDiscount(M.getPerkStacks("bulk_medical_supply"))
      if discount > 0 then
        local reason_str = unwrapStr(reason)
        local tx = _S and _S.transactions
        local eligible = false
        if reason_str and tx then
          local s_hire = unwrapStr(tx.hire_staff)
          local s_build = unwrapStr(tx.build_room)
          local s_buy = unwrapStr(tx.buy_object)
          if s_hire and reason_str:sub(1, #s_hire) == s_hire then
            eligible = true
          elseif s_build and reason_str:sub(1, #s_build) == s_build then
            eligible = true
          elseif s_buy and reason_str:sub(1, #s_buy) == s_buy then
            eligible = true
          end
        end
        if eligible then
          local discounted = math.max(0, math.floor(amount * (1.0 - discount)))
          if changeValue == amount then
            changeValue = discounted
          end
          amount = discounted
        end
      end
    end
    return orig(self, amount, reason, changeValue, ...)
  end, MOD_ID)
end

return M
