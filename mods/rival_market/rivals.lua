-- Rival Hospitals & Medical Market: Core State, Rival Simulation, Patents, Research Boosts & Headhunting
-- 100% strict.lua and persistance.lua compliant:
--   - Zero custom fields or closures ever stored on World, Hospital, Staff, Patient, Machine, or GameUI.
--   - All runtime state kept in module-local tables and persisted via ModLoader.saveData (level+date isolated).

local MOD_ID = "rival_market"
local SAVE_FILE = "market.lua"
local MAX_SNAPSHOTS = 40
local MAX_LOG_ENTRIES = 45
local MAX_ACTIVE_PATENTS = 6
local APEX_BOOST_COST = 3500
local APEX_BOOST_POINTS = 25000

local M = {}

M.MOD_ID = MOD_ID
M.MAX_ACTIVE_PATENTS = MAX_ACTIVE_PATENTS
M.APEX_BOOST_COST = APEX_BOOST_COST
M.APEX_BOOST_POINTS = APEX_BOOST_POINTS

-- Static rival templates
local RIVAL_TEMPLATES = {
  {
    id = "st_greed",
    name = "St. Greed Private",
    short_name = "St. Greed",
    style = "High prices, aggressive headhunter, deep cash reserves",
    base_cash = 18500,
    base_rep = 510,
    base_cured = 4,
    cash_mult = 1.35,
    rep_drift = 6,
    cured_rate = 10,
    poach_weight = 3,
  },
  {
    id = "people_clinic",
    name = "People Clinic",
    short_name = "People Clinic",
    style = "High patient volume, frequent overflow crises, modest cash",
    base_cash = 9500,
    base_rep = 490,
    base_cured = 8,
    cash_mult = 0.85,
    rep_drift = 8,
    cured_rate = 17,
    poach_weight = 1,
  },
  {
    id = "apex_research",
    name = "Apex Research",
    short_name = "Apex Research",
    style = "Fast cure discoveries, sells research boosts & buys patents",
    base_cash = 14000,
    base_rep = 530,
    base_cured = 6,
    cash_mult = 1.10,
    rep_drift = 10,
    cured_rate = 12,
    poach_weight = 2,
  },
}

local RIVAL_BY_ID = {}
for _, tpl in ipairs(RIVAL_TEMPLATES) do
  RIVAL_BY_ID[tpl.id] = tpl
end
M.RIVAL_TEMPLATES = RIVAL_TEMPLATES
M.RIVAL_BY_ID = RIVAL_BY_ID

local SPECIALIST_FIRST_NAMES = {
  "A", "B", "C", "D", "E", "F", "G", "H", "J", "K", "L", "M", "N", "P", "R", "S", "T", "V", "W",
}
local SPECIALIST_SURNAMES = {
  "Vance", "Sterling", "Mercer", "Kovacs", "Halloway", "Sato", "Delgado",
  "Bramwell", "Okafor", "Lindqvist", "Thorne", "Vargas", "Patel", "Sinclair",
  "Moreau", "Kensington", "Ashford", "Chen", "Whitmore", "Gallagher",
}

-- Cross-session snapshot store persisted via ModLoader.saveData
local store = {
  snapshot_seq = 0,
  snapshots = {},
}

-- Active in-memory market state for the current game world
local state = nil
local current_level_key = nil

-- Weak-keyed runtime reference for an active consultant poaching target (never serialized)
local poach_target_weak = setmetatable({}, { __mode = "v" })

-- Optional UI change callback registered by init.lua
local on_state_changed = nil

function M.setStateChangedCallback(fn)
  on_state_changed = fn
end

function M.notifyChanged()
  if type(on_state_changed) == "function" then
    pcall(on_state_changed)
  end
end

--------------------------------------------------------------------------------
-- Helpers: String Unwrap, Formatting, Floating Text, Level/Date Keys
--------------------------------------------------------------------------------

function M.unwrapStr(val, fallback)
  if ModLoader and ModLoader.unwrapString then
    return ModLoader.unwrapString(val, fallback)
  end
  if val == nil then return fallback or "" end
  if type(val) == "string" then return val end
  return tostring(val)
end

-- Sanitize strings for Font01V (strip | / [ ] \ < > ~ # and non-ASCII which are missing/blank in Font01V)
function M.safeFontText(str)
  if ModLoader and type(ModLoader.sanitizeFont01V) == "function" then
    str = ModLoader.sanitizeFont01V(str)
  else
    if type(str) ~= "string" then
      str = tostring(str or "")
    end
    str = str:gsub("|", "-")
    str = str:gsub("/", " ")
    str = str:gsub("\\", " ")
    str = str:gsub("%[", "(")
    str = str:gsub("%]", ")")
    str = str:gsub("<", "(")
    str = str:gsub(">", ")")
    str = str:gsub("~", "-")
    str = str:gsub("[^\32-\126]", "")
  end
  -- '#' renders as an empty gap in Font01V; remove cleanly
  str = str:gsub("#", "")
  return str
end

function M.formatCash(amount)
  if ModLoader and type(ModLoader.formatMoney) == "function" then
    return ModLoader.formatMoney(amount)
  end
  local n = math.floor(tonumber(amount) or 0)
  local sign = ""
  if n < 0 then
    sign = "-"
    n = -n
  end
  local s = tostring(n)
  local out = s
  while true do
    local next_s, k = out:gsub("^(%d+)(%d%d%d)", "%1,%2")
    out = next_s
    if k == 0 then break end
  end
  return sign .. "$" .. out
end

function M.formatDateStamp(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and w.game_date then
    local y = w.game_date:year()
    local m = w.game_date:monthOfYear()
    local d = w.game_date:dayOfMonth()
    return string.format("Y%d M%d D%d", y, m, d)
  end
  return "Y1 M1 D1"
end

function M.getDateTuple(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and w.game_date and w.game_date.monthOfGame and w.game_date.dayOfMonth then
    return w.game_date:monthOfGame(), w.game_date:dayOfMonth()
  end
  return 1, 1
end

-- Find a sensible world-space anchor (entity or tile) for Visual Juice floating popups
function M.findHospitalAnchor(world, hospital)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local h = hospital or (w and w.getLocalPlayerHospital and w:getLocalPlayerHospital())
  if not h then return nil, nil, nil end
  if h.getReceptionDesks then
    local ok, desks = pcall(h.getReceptionDesks, h, true)
    if ok and type(desks) == "table" and desks[1] then
      local desk = desks[1]
      return desk, desk.tile_x, desk.tile_y
    end
  end
  if h.staff and h.staff[1] then
    local st = h.staff[1]
    return st, st.tile_x, st.tile_y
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

function M.emitFloatingText(text, color, world, entity)
  if not ModLoader or type(ModLoader.emit) ~= "function" then
    return false
  end
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  local anchor, tx, ty = entity, nil, nil
  if anchor and anchor.tile_x and anchor.tile_y then
    tx, ty = anchor.tile_x, anchor.tile_y
  else
    anchor, tx, ty = M.findHospitalAnchor(w, hosp)
  end
  local payload = {
    text = M.safeFontText(text),
    color = color or "gold",
    source = MOD_ID,
  }
  if anchor then
    payload.entity = anchor
  end
  if tx and ty then
    payload.tile_x = tx
    payload.tile_y = ty
  end
  return ModLoader.emit("floating_text", payload)
end

local function computeLevelKey(world)
  if not world or not world.map then return nil end
  if world.map.level_number == "MAP EDITOR" then return nil end
  local lvl = M.unwrapStr(world.map.level_number, "unknown")
  local name = M.unwrapStr(world.map.level_name, "")
  local hosp = world.hospitals and world.hospitals[1]
  local hname = (hosp and M.unwrapStr(hosp.name, "")) or ""
  return lvl .. "|" .. name .. "|" .. hname
end

local function computeSnapshotKey(world, level_key)
  local lk = level_key or computeLevelKey(world)
  if not lk then return nil end
  local m, d = M.getDateTuple(world)
  return lk .. "@" .. tostring(m) .. ":" .. tostring(d)
end

--------------------------------------------------------------------------------
-- Default State & Sanitization
--------------------------------------------------------------------------------

local function makeDefaultRivals(hosp)
  local p_cash = (hosp and tonumber(hosp.balance)) or 10000
  local p_rep = (hosp and tonumber(hosp.reputation)) or 500
  local p_cured = (hosp and tonumber(hosp.num_cured)) or 0
  local list = {}
  for _, tpl in ipairs(RIVAL_TEMPLATES) do
    local start_cash = math.max(tpl.base_cash, math.floor(p_cash * tpl.cash_mult))
    local start_rep = math.max(250, math.min(780, math.floor((tpl.base_rep + p_rep) / 2)))
    local start_cured = math.max(tpl.base_cured, math.floor(p_cured * 0.8 + tpl.base_cured))
    list[#list + 1] = {
      id = tpl.id,
      name = tpl.name,
      short_name = tpl.short_name,
      cash = start_cash,
      reputation = start_rep,
      cured = start_cured,
      patents = (tpl.id == "apex_research") and 2 or 1,
      tech_level = (tpl.id == "apex_research") and 2 or 1,
      last_delta_cash = 0,
      last_delta_rep = 0,
    }
  end
  return list
end

local function makeDefaultState(world)
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  local m, d = M.getDateTuple(world)
  return {
    next_id = 1,
    last_sim_month = m,
    last_sim_day = d,
    rivals = makeDefaultRivals(hosp),
    patents = {},          -- array of { disease_id, disease_name, rival_id, rival_name, royalty, licensed_stamp }
    headhunt_pool = {},    -- array of candidate records (2-3)
    poach_bid = nil,       -- { rival_id, rival_name, staff_name, staff_seed, bonus, days_left }
    active_contracts = {}, -- managed by contracts.lua, stored here for unified persistence
    offers = {},           -- managed by contracts.lua, stored here for unified persistence
    contracts_completed = 0,
    contracts_failed = 0,
    total_contract_earnings = 0,
    total_royalties_earned = 0,
    last_refresh_month = 0,
    selected_patent_idx = 1,
    market_log = {},       -- newest first: { stamp, tag, text }
  }
end

local function sanitizeState(raw, world)
  local s = makeDefaultState(world)
  if type(raw) ~= "table" then return s end

  s.next_id = math.max(1, math.floor(tonumber(raw.next_id) or 1))
  s.last_sim_month = math.max(0, math.floor(tonumber(raw.last_sim_month) or s.last_sim_month))
  s.last_sim_day = math.max(0, math.floor(tonumber(raw.last_sim_day) or s.last_sim_day))
  s.contracts_completed = math.max(0, math.floor(tonumber(raw.contracts_completed) or 0))
  s.contracts_failed = math.max(0, math.floor(tonumber(raw.contracts_failed) or 0))
  s.total_contract_earnings = math.max(0, math.floor(tonumber(raw.total_contract_earnings) or 0))
  s.total_royalties_earned = math.max(0, math.floor(tonumber(raw.total_royalties_earned) or 0))
  s.last_refresh_month = math.max(0, math.floor(tonumber(raw.last_refresh_month) or 0))
  s.selected_patent_idx = math.max(1, math.floor(tonumber(raw.selected_patent_idx) or 1))

  if type(raw.rivals) == "table" and #raw.rivals > 0 then
    local by_id = {}
    for _, rv in ipairs(raw.rivals) do
      if type(rv) == "table" and type(rv.id) == "string" then
        by_id[rv.id] = rv
      end
    end
    for _, rv in ipairs(s.rivals) do
      local saved = by_id[rv.id]
      if saved then
        rv.cash = math.floor(tonumber(saved.cash) or rv.cash)
        rv.reputation = math.max(50, math.min(990, math.floor(tonumber(saved.reputation) or rv.reputation)))
        rv.cured = math.max(0, math.floor(tonumber(saved.cured) or rv.cured))
        rv.patents = math.max(0, math.floor(tonumber(saved.patents) or rv.patents))
        rv.tech_level = math.max(1, math.floor(tonumber(saved.tech_level) or rv.tech_level))
        rv.last_delta_cash = math.floor(tonumber(saved.last_delta_cash) or 0)
        rv.last_delta_rep = math.floor(tonumber(saved.last_delta_rep) or 0)
      end
    end
  end

  if type(raw.patents) == "table" then
    for _, p in ipairs(raw.patents) do
      if type(p) == "table" and type(p.disease_id) == "string" and #s.patents < MAX_ACTIVE_PATENTS then
        s.patents[#s.patents + 1] = {
          disease_id = p.disease_id,
          disease_name = M.safeFontText(p.disease_name or p.disease_id),
          rival_id = type(p.rival_id) == "string" and p.rival_id or "apex_research",
          rival_name = M.safeFontText(p.rival_name or "Apex Research"),
          royalty = math.max(300, math.min(600, math.floor(tonumber(p.royalty) or 350))),
          licensed_stamp = M.safeFontText(p.licensed_stamp or "Y1 M1 D1"),
        }
      end
    end
  end

  if type(raw.headhunt_pool) == "table" then
    for _, c in ipairs(raw.headhunt_pool) do
      if type(c) == "table" and type(c.id) == "number" and type(c.role) == "string" then
        s.headhunt_pool[#s.headhunt_pool + 1] = {
          id = math.floor(c.id),
          name = M.safeFontText(c.name or "A. Specialist"),
          initial = M.safeFontText(c.initial or "A"),
          surname = M.safeFontText(c.surname or "Specialist"),
          role = c.role,
          skill = math.max(0.50, math.min(0.99, tonumber(c.skill) or 0.80)),
          is_surgeon = (tonumber(c.is_surgeon) or 0) >= 1 and 1 or 0,
          is_psychiatrist = (tonumber(c.is_psychiatrist) or 0) >= 1 and 1 or 0,
          is_researcher = (tonumber(c.is_researcher) or 0) >= 1 and 1 or 0,
          rival_id = type(c.rival_id) == "string" and c.rival_id or "st_greed",
          rival_name = M.safeFontText(c.rival_name or "St. Greed"),
          buyout = math.max(500, math.floor(tonumber(c.buyout) or 1800)),
          quals_label = M.safeFontText(c.quals_label or c.role),
        }
      end
    end
  end

  if type(raw.poach_bid) == "table" and type(raw.poach_bid.staff_name) == "string" then
    s.poach_bid = {
      rival_id = type(raw.poach_bid.rival_id) == "string" and raw.poach_bid.rival_id or "st_greed",
      rival_name = M.safeFontText(raw.poach_bid.rival_name or "St. Greed Private"),
      staff_name = M.safeFontText(raw.poach_bid.staff_name),
      staff_seed = math.floor(tonumber(raw.poach_bid.staff_seed) or 0),
      bonus = math.max(400, math.floor(tonumber(raw.poach_bid.bonus) or 1000)),
      days_left = math.max(1, math.floor(tonumber(raw.poach_bid.days_left) or 15)),
    }
  end

  if type(raw.active_contracts) == "table" then
    for _, c in ipairs(raw.active_contracts) do
      if type(c) == "table" and type(c.kind) == "string" then
        local copy = {}
        for k, v in pairs(c) do
          if type(v) == "string" or type(v) == "number" or type(v) == "boolean" then
            copy[k] = v
          end
        end
        s.active_contracts[#s.active_contracts + 1] = copy
      end
    end
  end

  if type(raw.offers) == "table" then
    for _, o in ipairs(raw.offers) do
      if type(o) == "table" and type(o.kind) == "string" then
        local copy = {}
        for k, v in pairs(o) do
          if type(v) == "string" or type(v) == "number" or type(v) == "boolean" then
            copy[k] = v
          end
        end
        s.offers[#s.offers + 1] = copy
      end
    end
  end

  if type(raw.market_log) == "table" then
    for i = 1, math.min(#raw.market_log, MAX_LOG_ENTRIES) do
      local e = raw.market_log[i]
      if type(e) == "table" and type(e.text) == "string" then
        s.market_log[#s.market_log + 1] = {
          stamp = M.safeFontText(e.stamp or "Y1 M1 D1"),
          tag = M.safeFontText(e.tag or "MARKET"),
          text = M.safeFontText(e.text),
        }
      end
    end
  end

  return s
end

local function shallowCopyScalarTable(t)
  local out = {}
  for k, v in pairs(t) do
    local vt = type(v)
    if vt == "string" or vt == "number" or vt == "boolean" then
      out[k] = v
    end
  end
  return out
end

local function cloneStateForSave(s, seq)
  local rivals_copy = {}
  for i, rv in ipairs(s.rivals) do
    rivals_copy[i] = shallowCopyScalarTable(rv)
  end
  local patents_copy = {}
  for i, p in ipairs(s.patents) do
    patents_copy[i] = shallowCopyScalarTable(p)
  end
  local pool_copy = {}
  for i, c in ipairs(s.headhunt_pool) do
    pool_copy[i] = shallowCopyScalarTable(c)
  end
  local active_copy = {}
  for i, c in ipairs(s.active_contracts) do
    active_copy[i] = shallowCopyScalarTable(c)
  end
  local offers_copy = {}
  for i, o in ipairs(s.offers) do
    offers_copy[i] = shallowCopyScalarTable(o)
  end
  local log_copy = {}
  for i, e in ipairs(s.market_log) do
    log_copy[i] = shallowCopyScalarTable(e)
  end

  return {
    seq = seq,
    next_id = s.next_id,
    last_sim_month = s.last_sim_month,
    last_sim_day = s.last_sim_day,
    rivals = rivals_copy,
    patents = patents_copy,
    headhunt_pool = pool_copy,
    poach_bid = s.poach_bid and shallowCopyScalarTable(s.poach_bid) or nil,
    active_contracts = active_copy,
    offers = offers_copy,
    contracts_completed = s.contracts_completed,
    contracts_failed = s.contracts_failed,
    total_contract_earnings = s.total_contract_earnings,
    total_royalties_earned = s.total_royalties_earned,
    last_refresh_month = s.last_refresh_month,
    selected_patent_idx = s.selected_patent_idx,
    market_log = log_copy,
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
    store.snapshot_seq = math.max(0, math.floor(tonumber(loaded.snapshot_seq) or 0))
    store.snapshots = type(loaded.snapshots) == "table" and loaded.snapshots or {}
  end
end

function M.saveSnapshot(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not state or not current_level_key then return false end
  local snap_key = computeSnapshotKey(w, current_level_key)
  if not snap_key then return false end
  store.snapshot_seq = store.snapshot_seq + 1
  store.snapshots[snap_key] = cloneStateForSave(state, store.snapshot_seq)
  pruneSnapshots()
  local ok, err = ModLoader.saveData(MOD_ID, store, SAVE_FILE)
  if not ok then
    ModLoader.log(MOD_ID, "Warning: failed to save market.lua: " .. tostring(err))
    return false
  end
  return true
end

function M.getState(world)
  if not state then
    state = makeDefaultState(world)
  end
  return state
end

function M.nextId()
  local st = M.getState()
  local id = st.next_id
  st.next_id = id + 1
  return id
end

function M.addLog(tag, text, world)
  local st = M.getState(world)
  table.insert(st.market_log, 1, {
    stamp = M.formatDateStamp(world),
    tag = M.safeFontText(tag or "MARKET"),
    text = M.safeFontText(text or ""),
  })
  while #st.market_log > MAX_LOG_ENTRIES do
    table.remove(st.market_log)
  end
end

function M.getRival(rival_id)
  local st = M.getState()
  for _, rv in ipairs(st.rivals) do
    if rv.id == rival_id then
      return rv
    end
  end
  return st.rivals[1]
end

--------------------------------------------------------------------------------
-- Headhunting Pool Generation & Recruitment
--------------------------------------------------------------------------------

local function generateCandidate(rival)
  local id = M.nextId()
  local initial = SPECIALIST_FIRST_NAMES[math.random(1, #SPECIALIST_FIRST_NAMES)]
  local surname = SPECIALIST_SURNAMES[math.random(1, #SPECIALIST_SURNAMES)]
  local full_name = initial .. ". " .. surname

  local roll = math.random(1, 100)
  local role = "Doctor"
  local skill = 0.76 + math.random() * 0.20 -- 0.76 .. 0.96
  local is_surg, is_psych, is_rsch = 0, 0, 0
  local quals = {}

  if roll <= 65 then
    role = "Doctor"
    if rival.id == "apex_research" then
      is_rsch = 1
      if math.random(1, 100) <= 45 then is_psych = 1 end
    elseif rival.id == "st_greed" then
      is_surg = 1
      if math.random(1, 100) <= 40 then is_psych = 1 end
    else
      local pick = math.random(1, 3)
      if pick == 1 then is_surg = 1
      elseif pick == 2 then is_psych = 1
      else is_rsch = 1 end
    end
    if skill >= 0.85 then quals[#quals + 1] = "Cons." end
    if is_surg == 1 then quals[#quals + 1] = "Surg" end
    if is_psych == 1 then quals[#quals + 1] = "Psych" end
    if is_rsch == 1 then quals[#quals + 1] = "Rsch" end
  elseif roll <= 85 then
    role = "Nurse"
    skill = 0.78 + math.random() * 0.19
    quals[#quals + 1] = "Elite Nurse"
  else
    role = "Handyman"
    skill = 0.78 + math.random() * 0.19
    quals[#quals + 1] = "Master Handyman"
  end

  local qual_count = is_surg + is_psych + is_rsch
  local base_fee = (role == "Doctor") and (1600 + qual_count * 550) or 1100
  local rival_mult = (rival.id == "st_greed") and 1.15 or 1.0
  local buyout = math.floor((base_fee + skill * 1200) * rival_mult / 50 + 0.5) * 50

  return {
    id = id,
    name = full_name,
    initial = initial,
    surname = surname,
    role = role,
    skill = math.floor(skill * 100 + 0.5) / 100,
    is_surgeon = is_surg,
    is_psychiatrist = is_psych,
    is_researcher = is_rsch,
    rival_id = rival.id,
    rival_name = rival.short_name,
    buyout = buyout,
    quals_label = (#quals > 0) and table.concat(quals, " ") or role,
  }
end

function M.refreshHeadhuntPool(world)
  local st = M.getState(world)
  st.headhunt_pool = {}
  for _, rv in ipairs(st.rivals) do
    st.headhunt_pool[#st.headhunt_pool + 1] = generateCandidate(rv)
  end
end

-- Find a safe walkable corridor tile owned by the player's hospital for spawning headhunted staff.
-- Prefers uncrowded corridor tiles near a reception desk, falling back safely if reception is crowded.
local function findHospitalCorridorTile(world, hospital)
  if not world or not world.map or not world.map.th then
    return nil, nil
  end
  local map_th = world.map.th
  local owner_idx = hospital.getPlayerIndex and hospital:getPlayerIndex() or 1
  local flags = {}
  local map_w, map_h = world.map.width or 0, world.map.height or 0

  local function isGoodTile(x, y)
    if x < 1 or y < 1 or x > map_w or y > map_h then
      return false
    end
    map_th:getCellFlags(x, y, flags)
    return flags.hospital and flags.passable and flags.owner == owner_idx and (flags.roomId or 0) == 0
  end

  local function isUncrowded(x, y)
    local em = world.entity_map
    if not em or type(em.getHumanoidsAtCoordinate) ~= "function" then
      return true
    end
    local ok, list = pcall(em.getHumanoidsAtCoordinate, em, x, y)
    return (not ok) or type(list) ~= "table" or #list == 0
  end

  local fallback_x, fallback_y = nil, nil

  local function checkTile(x, y)
    if isGoodTile(x, y) then
      if isUncrowded(x, y) then
        return true
      end
      if not fallback_x then
        fallback_x, fallback_y = x, y
      end
    end
    return false
  end

  -- 1. Try near a reception desk first (best player visibility!)
  if hospital.getReceptionDesks then
    local ok, desks = pcall(hospital.getReceptionDesks, hospital, false)
    if ok and type(desks) == "table" then
      for _, desk in ipairs(desks) do
        if desk and desk.tile_x and desk.tile_y then
          for r = 1, 6 do
            for dx = -r, r do
              for dy = -r, r do
                if math.abs(dx) == r or math.abs(dy) == r then
                  if checkTile(desk.tile_x + dx, desk.tile_y + dy) then
                    return desk.tile_x + dx, desk.tile_y + dy
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  -- 2. Try near an existing staff member
  if hospital.staff then
    for _, s in ipairs(hospital.staff) do
      if s and s.tile_x and s.tile_y and not s.fired and not s.dead then
        for r = 0, 5 do
          for dx = -r, r do
            for dy = -r, r do
              if checkTile(s.tile_x + dx, s.tile_y + dy) then
                return s.tile_x + dx, s.tile_y + dy
              end
            end
          end
        end
      end
    end
  end

  -- 3. Fallback scan over map for any uncrowded corridor tile
  for y = 2, map_h - 1 do
    for x = 2, map_w - 1 do
      if checkTile(x, y) then
        return x, y
      end
    end
  end
  return fallback_x, fallback_y
end

local function buildStaffProfile(world, cand)
  local StaffProfileCls = rawget(_G, "StaffProfile")
  if not StaffProfileCls then
    return nil, "StaffProfile class unavailable"
  end
  local S = rawget(_G, "_S")
  local prof_key = cand.role:lower()
  local prof_str = (S and S.staff_class and S.staff_class[prof_key]) or cand.role

  local profile = StaffProfileCls(world, cand.role, prof_str)
  if cand.role == "Doctor" then
    profile:initDoctor(
      cand.is_psychiatrist or 0,
      cand.is_surgeon or 0,
      cand.is_researcher or 0,
      nil,
      nil,
      cand.skill
    )
  else
    profile:init(cand.skill)
  end
  -- Apply candidate's scouted name and deterministic positive seed for seamless living_staff trait hashing
  profile.initial = cand.initial or profile.initial or "A"
  profile.name = cand.surname or profile.name or "Specialist"
  if not profile.name_seed or profile.name_seed <= 0 then
    profile.name_seed = ((cand.id or 1) * 97) % 1009 + 1
  end
  if not profile.desc or profile.desc == "" then
    profile.desc = "Recruited specialist from " .. (cand.rival_name or "a rival hospital") .. "."
  end
  return profile
end

function M.estimateCandidateWage(cand, world)
  if world and world.free_build_mode then
    return 0
  end
  local skill = tonumber(cand and cand.skill) or 0.80
  local base = (cand and cand.role == "Doctor") and 175 or 110
  local quals = ((cand and cand.is_surgeon) or 0) + ((cand and cand.is_psychiatrist) or 0) + ((cand and cand.is_researcher) or 0)
  return math.floor(base + skill * 140 + quals * 35)
end

function M.hireHeadhuntCandidate(cand_id, ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then
    return false, "Hospital not available."
  end

  local st = M.getState(w)
  local idx, cand = nil, nil
  for i, c in ipairs(st.headhunt_pool) do
    if c.id == cand_id then
      idx = i
      cand = c
      break
    end
  end
  if not cand then
    return false, "Candidate is no longer available."
  end

  local profile, perr = buildStaffProfile(w, cand)
  if not profile then
    return false, perr or "Could not create staff profile."
  end

  local total_needed = cand.buyout + (profile.wage or 0)
  if not w.free_build_mode and (hosp.balance or 0) < total_needed then
    local msg = string.format("Need %s (buyout + first wage) to headhunt %s.", M.formatCash(total_needed), cand.name)
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local tx, ty = findHospitalCorridorTile(w, hosp)
  if tx and ty then
    -- Charge buyout fee first, then spawn via CorsixTH's real staff spawn sequence
    if not w.free_build_mode then
      hosp:spendMoney(cand.buyout, "Headhunt Buyout: " .. cand.name)
    end
    local entity = w:newEntity(profile.humanoid_class, 2, 2)
    entity:setProfile(profile)
    entity:setTile(tx, ty)
    hosp:addStaff(entity)
    entity:setHospital(hosp)
    local entity_room = entity.getRoom and entity:getRoom()
    if entity_room and entity_room.onHumanoidEnter then
      entity_room:onHumanoidEnter(entity)
    elseif entity.onPlaceInCorridor then
      entity:onPlaceInCorridor()
    end
    local UIStaffMgmt = rawget(_G, "UIStaffManagement")
    if u and UIStaffMgmt and u.getWindow then
      local mgmt = u:getWindow(UIStaffMgmt)
      if mgmt and mgmt.updateStaffList then
        pcall(mgmt.updateStaffList, mgmt, entity)
      end
    end

    local rival = M.getRival(cand.rival_id)
    if rival then
      rival.cash = rival.cash + cand.buyout
      rival.reputation = math.max(100, rival.reputation - 8)
    end
    table.remove(st.headhunt_pool, idx)
    if #st.headhunt_pool == 0 then
      M.refreshHeadhuntPool(w)
    end

    local log_txt = string.format("Headhunted %s (%s %d%%) from %s for %s.",
      cand.name, cand.quals_label, math.floor(cand.skill * 100), cand.rival_name, M.formatCash(cand.buyout))
    M.addLog("HEADHUNT", log_txt, w)
    if u then
      if u.playSound then pcall(u.playSound, u, "YesX.wav") end
      ModLoader.notify(u, log_txt .. " Reporting for duty in your corridor!")
    end
    M.emitFloatingText("HIRED " .. cand.name .. "!", "cyan", w, entity)
    M.notifyChanged()
    return true, entity
  else
    -- Fallback to UIPlaceStaff if map has no detected corridor tile
    local UIPlaceStaffCls = rawget(_G, "UIPlaceStaff")
    if u and UIPlaceStaffCls then
      if not w.free_build_mode then
        hosp:spendMoney(cand.buyout, "Headhunt Buyout: " .. cand.name)
      end
      table.remove(st.headhunt_pool, idx)
      u:addWindow(UIPlaceStaffCls(u, profile, u.cursor_x or 200, u.cursor_y or 200))
      M.addLog("HEADHUNT", string.format("Headhunted %s from %s for %s.", cand.name, cand.rival_name, M.formatCash(cand.buyout)), w)
      M.notifyChanged()
      return true, profile
    end
    return false, "No open hospital corridor tile found to place specialist."
  end
end

--------------------------------------------------------------------------------
-- Cure Patent Licensing & Apex Research Boost
--------------------------------------------------------------------------------

function M.isDiseasePatented(disease_id)
  local st = M.getState()
  for _, p in ipairs(st.patents) do
    if p.disease_id == disease_id then
      return true
    end
  end
  return false
end

function M.getTotalMonthlyRoyalties()
  local st = M.getState()
  local sum = 0
  for _, p in ipairs(st.patents) do
    sum = sum + (p.royalty or 0)
  end
  return sum
end

function M.computeDiseaseRoyalty(casebook_entry)
  local cure_price = (casebook_entry and casebook_entry.disease and tonumber(casebook_entry.disease.cure_price)) or 800
  local eff = (casebook_entry and tonumber(casebook_entry.cure_effectiveness)) or 90
  local raw = 280 + math.floor(cure_price * 0.14) + math.floor((eff - 70) * 3)
  local rounded = math.floor(raw / 25 + 0.5) * 25
  return math.max(300, math.min(600, rounded))
end

-- Returns sorted list of discovered non-pseudo diseases eligible for patent licensing
function M.getLicensableCures(hospital)
  local w = rawget(_G, "TheApp") and TheApp.world
  local h = hospital or (w and w.getLocalPlayerHospital and w:getLocalPlayerHospital())
  local list = {}
  if not h or type(h.disease_casebook) ~= "table" then
    return list
  end
  for disease_id, info in pairs(h.disease_casebook) do
    if type(info) == "table" and info.discovered and not info.pseudo and info.disease then
      if not M.isDiseasePatented(disease_id) then
        local dname = M.safeFontText(M.unwrapStr(info.disease.name, disease_id))
        list[#list + 1] = {
          disease_id = disease_id,
          disease_name = dname,
          royalty = M.computeDiseaseRoyalty(info),
          effectiveness = math.floor(tonumber(info.cure_effectiveness) or 100),
        }
      end
    end
  end
  table.sort(list, function(a, b)
    if a.royalty ~= b.royalty then return a.royalty > b.royalty end
    return a.disease_name < b.disease_name
  end)
  return list
end

function M.licenseCurePatent(disease_id, ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then
    return false, "Hospital not available."
  end

  local st = M.getState(w)
  if #st.patents >= MAX_ACTIVE_PATENTS then
    local msg = string.format("Patent cap reached (%d active patents max).", MAX_ACTIVE_PATENTS)
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local candidates = M.getLicensableCures(hosp)
  if #candidates == 0 then
    local msg = "No unlicensed discovered cures available to patent yet."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  local chosen = nil
  if disease_id then
    for _, c in ipairs(candidates) do
      if c.disease_id == disease_id then
        chosen = c
        break
      end
    end
  end
  if not chosen then
    local idx = ((st.selected_patent_idx - 1) % #candidates) + 1
    chosen = candidates[idx]
  end

  -- Apex Research is primary buyer; alternates with St. Greed / People Clinic for flavor
  local buyer_order = { "apex_research", "st_greed", "people_clinic" }
  local buyer_id = buyer_order[(#st.patents % #buyer_order) + 1]
  local rival = M.getRival(buyer_id)

  local patent = {
    disease_id = chosen.disease_id,
    disease_name = chosen.disease_name,
    rival_id = rival.id,
    rival_name = rival.name,
    royalty = chosen.royalty,
    licensed_stamp = M.formatDateStamp(w),
  }
  st.patents[#st.patents + 1] = patent
  rival.patents = rival.patents + 1

  -- Immediate signing bonus equal to 1 month's royalty so licensing feels instantly rewarding
  local signing_bonus = patent.royalty
  if not w.free_build_mode then
    hosp:receiveMoney(signing_bonus, "Patent Signing Fee: " .. patent.disease_name)
  end
  rival.cash = math.max(1000, rival.cash - signing_bonus)
  st.total_royalties_earned = st.total_royalties_earned + signing_bonus

  local msg = string.format("Licensed %s patent to %s for %s signing + %s per mo!",
    patent.disease_name, rival.short_name, M.formatCash(signing_bonus), M.formatCash(patent.royalty))
  M.addLog("PATENT", msg, w)
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, msg)
  end
  M.emitFloatingText("+" .. M.formatCash(signing_bonus) .. " PATENT!", "gold", w)
  M.notifyChanged()
  return true, patent
end

-- Check if hospital.research has any unfinished research category
function M.hasActiveResearch(hospital)
  if not hospital or not hospital.research or not hospital.research.research_policy then
    return false
  end
  local pol = hospital.research.research_policy
  if (pol.total or 0) <= 0 then
    return false
  end
  for _, cat in ipairs({ "cure", "diagnosis", "drugs", "improvements", "specialisation" }) do
    local info = pol[cat]
    if type(info) == "table" and info.current and not info.current.dummy and (info.frac or 0) > 0 then
      return true
    end
  end
  return false
end

function M.buyApexResearchBoost(ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then
    return false, "Hospital not available."
  end

  if not M.hasActiveResearch(hosp) then
    local msg = "All research categories are already complete - no boost needed."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  if not w.free_build_mode and (hosp.balance or 0) < APEX_BOOST_COST then
    local msg = string.format("Need %s to purchase an Apex Research Boost.", M.formatCash(APEX_BOOST_COST))
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  if not w.free_build_mode then
    hosp:spendMoney(APEX_BOOST_COST, "Apex Research Grant Boost")
  end
  hosp.research:addResearchPoints(APEX_BOOST_POINTS)

  local apex = M.getRival("apex_research")
  if apex then
    apex.cash = apex.cash + APEX_BOOST_COST
  end

  local msg = string.format("Purchased Apex Research Boost for %s - research breakthroughs accelerated!",
    M.formatCash(APEX_BOOST_COST))
  M.addLog("RESEARCH", msg, w)
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, msg)
  end
  M.emitFloatingText("RESEARCH BOOST!", "cyan", w)
  M.notifyChanged()
  return true
end

--------------------------------------------------------------------------------
-- Rival Poaching Bids on Player's Top Consultants
--------------------------------------------------------------------------------

local function findConsultantByBid(hospital, bid)
  if not hospital or not hospital.staff or not bid then
    return nil
  end
  -- Check weak reference first
  local cached = poach_target_weak.staff
  if cached and not cached.fired and not cached.dead and not cached.going_home and cached.hospital == hospital then
    return cached
  end
  -- Fallback match by profile full name and name_seed
  for _, s in ipairs(hospital.staff) do
    if s and not s.fired and not s.dead and not s.going_home and s.profile then
      local fname = M.safeFontText(s.profile:getFullName())
      if fname == bid.staff_name and (bid.staff_seed == 0 or s.profile.name_seed == bid.staff_seed) then
        poach_target_weak.staff = s
        return s
      end
    end
  end
  return nil
end

local function findTopConsultant(hospital)
  if not hospital or not hospital.staff then return nil end
  local doctor_count = 0
  local best = nil
  local best_skill = -1
  for _, s in ipairs(hospital.staff) do
    if s and not s.fired and not s.dead and not s.going_home and s.profile
        and s.profile.humanoid_class == "Doctor" then
      doctor_count = doctor_count + 1
      if s.profile.is_consultant then
        local sk = tonumber(s.profile.skill) or 0
        if sk > best_skill then
          best_skill = sk
          best = s
        end
      end
    end
  end
  -- Never poach from a small hospital with only 0-1 doctors (prevents soft-locking GP/treatment!)
  if doctor_count < 2 then
    return nil
  end
  return best
end

-- Validate active poaching bid; clears cleanly if targeted doctor was fired, died, or quit
function M.validatePoachingBid(hospital, world)
  local w = world or (hospital and hospital.world) or (rawget(_G, "TheApp") and TheApp.world)
  local h = hospital or (w and w.getLocalPlayerHospital and w:getLocalPlayerHospital())
  if not state or not state.poach_bid then return nil end
  local staff = findConsultantByBid(h, state.poach_bid)
  if not staff then
    local old_name = state.poach_bid.staff_name
    state.poach_bid = nil
    poach_target_weak.staff = nil
    M.addLog("POACH", "Poaching bid cancelled - " .. old_name .. " already left.", w)
    return nil
  end
  return state.poach_bid
end

function M.triggerPoachingBid(world, force)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return false end

  local st = M.getState(w)
  if st.poach_bid then return false end

  local target = findTopConsultant(hosp)
  if not target then return false end

  if not force and math.random(1, 100) > 30 then
    return false
  end

  -- Weighted toward St. Greed Private (aggressive headhunter)
  local r_roll = math.random(1, 6)
  local rival_id = (r_roll <= 3) and "st_greed" or ((r_roll <= 5) and "apex_research" or "people_clinic")
  local rival = M.getRival(rival_id)

  local wage = tonumber(target.profile.wage) or 250
  local skill = tonumber(target.profile.skill) or 0.85
  local bonus = math.floor((600 + wage * 1.8 + skill * 500) / 50 + 0.5) * 50
  bonus = math.max(800, math.min(2000, bonus))

  local sname = M.safeFontText(target.profile:getFullName())
  st.poach_bid = {
    rival_id = rival.id,
    rival_name = rival.name,
    staff_name = sname,
    staff_seed = tonumber(target.profile.name_seed) or 0,
    bonus = bonus,
    days_left = 20,
  }
  poach_target_weak.staff = target

  local msg = string.format("%s is poaching Consultant %s! Open Rival Market (Ctrl+Shift+M) to pay %s retention bonus or let them go.",
    rival.name, sname, M.formatCash(bonus))
  M.addLog("POACH", string.format("%s bid for Consultant %s (%s retention).", rival.short_name, sname, M.formatCash(bonus)), w)
  if w.ui then
    ModLoader.notify(w.ui, msg)
  end
  M.notifyChanged()
  return true
end

-- Release a poached consultant cleanly without severance or firing reputation hit
local function releasePoachedStaff(staff, world)
  if not staff or staff.fired or staff.dead then return end
  local u = world and world.ui
  local UIStaffCls = rawget(_G, "UIStaff")
  if u and UIStaffCls and u.getWindow then
    local sw = u:getWindow(UIStaffCls)
    if sw and sw.staff == staff then
      sw:close()
    end
  end
  if staff.removeQueuedStaffMessage then
    pcall(staff.removeQueuedStaffMessage, staff)
  end
  if staff.setMood then
    pcall(staff.setMood, staff, "exit", "activate")
  end
  staff.fired = true
  staff.going_home = true
  staff.hover_cursor = nil
  if staff.despawn then
    pcall(staff.despawn, staff)
  elseif staff.hospital and staff.hospital.removeStaff then
    pcall(staff.hospital.removeStaff, staff.hospital, staff)
  end
  if staff.unregisterCallbacks then
    pcall(staff.unregisterCallbacks, staff)
  end
  local UIStaffMgmt = rawget(_G, "UIStaffManagement")
  if u and UIStaffMgmt and u.getWindow then
    local mgmt = u:getWindow(UIStaffMgmt)
    if mgmt and mgmt.updateStaffList then
      pcall(mgmt.updateStaffList, mgmt, staff)
    end
  end
end

function M.resolvePoachingBid(pay_bonus, ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return false, "Hospital not available." end

  local st = M.getState(w)
  local bid = st.poach_bid
  if not bid then
    return false, "No active poaching bid."
  end

  local staff = findConsultantByBid(hosp, bid)
  if not staff then
    st.poach_bid = nil
    poach_target_weak.staff = nil
    M.notifyChanged()
    return true, "Consultant is no longer employed; poaching bid closed."
  end

  if pay_bonus then
    if not w.free_build_mode and (hosp.balance or 0) < bid.bonus then
      local msg = string.format("Need %s to pay retention bonus for %s.", M.formatCash(bid.bonus), bid.staff_name)
      if u then ModLoader.notify(u, msg) end
      return false, msg
    end
    if not w.free_build_mode then
      hosp:spendMoney(bid.bonus, "Retention Bonus: " .. bid.staff_name)
    end
    if staff.changeAttribute then
      pcall(staff.changeAttribute, staff, "happiness", 0.25)
    end
    st.poach_bid = nil
    poach_target_weak.staff = nil
    local msg = string.format("Paid %s retention bonus - %s stays on your team!", M.formatCash(bid.bonus), bid.staff_name)
    M.addLog("POACH", msg, w)
    if u then
      if u.playSound then pcall(u.playSound, u, "YesX.wav") end
      ModLoader.notify(u, msg)
    end
    M.emitFloatingText("RETAINED " .. bid.staff_name .. "!", "green", w, staff)
    M.notifyChanged()
    return true
  else
    releasePoachedStaff(staff, w)
    local rival = M.getRival(bid.rival_id)
    if rival then
      rival.reputation = math.min(990, rival.reputation + 15)
    end
    st.poach_bid = nil
    poach_target_weak.staff = nil
    local msg = string.format("%s left to join %s.", bid.staff_name, bid.rival_name)
    M.addLog("POACH", msg, w)
    if u then
      ModLoader.notify(u, msg)
    end
    M.notifyChanged()
    return true
  end
end

--------------------------------------------------------------------------------
-- Leaderboard & Monthly Simulation
--------------------------------------------------------------------------------

local function computeHospitalScore(rep, cash, cured, patents)
  return math.floor((rep or 0) * 10 + (cured or 0) * 18 + (patents or 0) * 250 + math.max(0, cash or 0) / 100)
end

-- Returns sorted 4-entry leaderboard: player hospital + 3 rivals
function M.getLeaderboard(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  local st = M.getState(w)

  local rows = {}
  local p_name = hosp and M.safeFontText(M.unwrapStr(hosp.name, "Your Hospital")) or "Your Hospital"
  local p_rep = math.floor((hosp and hosp.reputation) or 500)
  local p_cash = math.floor((hosp and hosp.balance) or 0)
  local p_cured = math.floor((hosp and hosp.num_cured) or 0)
  local p_patents = #st.patents

  rows[#rows + 1] = {
    id = "player",
    is_player = true,
    name = p_name .. " (You)",
    reputation = p_rep,
    cash = p_cash,
    cured = p_cured,
    patents = p_patents,
    score = computeHospitalScore(p_rep, p_cash, p_cured, p_patents),
  }

  for _, rv in ipairs(st.rivals) do
    rows[#rows + 1] = {
      id = rv.id,
      is_player = false,
      name = rv.name,
      reputation = rv.reputation,
      cash = rv.cash,
      cured = rv.cured,
      patents = rv.patents,
      score = computeHospitalScore(rv.reputation, rv.cash, rv.cured, rv.patents),
      style = RIVAL_BY_ID[rv.id] and RIVAL_BY_ID[rv.id].style or "",
    }
  end

  table.sort(rows, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    if a.reputation ~= b.reputation then return a.reputation > b.reputation end
    return a.name < b.name
  end)

  for i, r in ipairs(rows) do
    r.rank = i
  end
  return rows
end

function M.getPlayerRank(world)
  local rows = M.getLeaderboard(world)
  for _, r in ipairs(rows) do
    if r.is_player then return r.rank, #rows end
  end
  return 1, #rows
end

-- Daily tick for poaching countdown
function M.onEndDay(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w or not state then return end

  if state.poach_bid then
    local hosp = w.getLocalPlayerHospital and w:getLocalPlayerHospital()
    local valid_bid = M.validatePoachingBid(hosp, w)
    if valid_bid then
      valid_bid.days_left = valid_bid.days_left - 1
      if valid_bid.days_left <= 0 then
        M.resolvePoachingBid(false, w.ui, w)
      end
    end
  end
end

-- Monthly simulation: evolve 3 rivals synced with player progress, pay patent royalties, refresh headhunts, roll poaching
function M.onEndMonth(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w or not state then return end
  local hosp = w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not hosp then return end

  local m = M.getDateTuple(w)

  local p_rep = tonumber(hosp.reputation) or 500
  local p_cured = tonumber(hosp.num_cured) or 0
  local p_disc = (hosp.discovered_diseases and #hosp.discovered_diseases) or 1

  -- 1. Simulate each rival hospital
  for _, rv in ipairs(state.rivals) do
    local tpl = RIVAL_BY_ID[rv.id] or RIVAL_TEMPLATES[1]
    local cured_gain = math.max(2, math.floor(tpl.cured_rate * (0.7 + math.random() * 0.6) + p_cured * 0.04))
    rv.cured = rv.cured + cured_gain

    local cash_gain = math.floor(cured_gain * 240 * tpl.cash_mult + math.random(-900, 1400))
    -- Gentle rubber-band toward healthy competitive balance
    if rv.cash < 4000 then
      cash_gain = math.abs(cash_gain) + 1200
    end
    rv.cash = math.max(1500, rv.cash + cash_gain)
    rv.last_delta_cash = cash_gain

    local rep_pull = math.floor((p_rep - rv.reputation) * 0.08)
    local rep_delta = math.random(-12, 18) + math.floor(tpl.rep_drift * 0.4) + rep_pull
    local new_rep = math.max(120, math.min(980, rv.reputation + rep_delta))
    rv.last_delta_rep = new_rep - rv.reputation
    rv.reputation = new_rep

    if rv.id == "apex_research" and math.random(1, 100) <= 35 then
      rv.tech_level = rv.tech_level + 1
      if rv.patents < p_disc + 3 then
        rv.patents = rv.patents + 1
      end
    end
  end

  -- 2. Pay recurring monthly Cure Patent Royalties
  local total_royalty = M.getTotalMonthlyRoyalties()
  if total_royalty > 0 then
    if not w.free_build_mode then
      hosp:receiveMoney(total_royalty, "Cure Patent Royalties")
    end
    state.total_royalties_earned = state.total_royalties_earned + total_royalty
    for _, pat in ipairs(state.patents) do
      local rv = M.getRival(pat.rival_id)
      if rv then
        rv.cash = math.max(1500, rv.cash - pat.royalty)
      end
    end
    local rmsg = string.format("Collected %s in monthly Cure Patent royalties (%d active).",
      M.formatCash(total_royalty), #state.patents)
    M.addLog("ROYALTY", rmsg, w)
    if w.ui then
      ModLoader.notify(w.ui, rmsg)
    end
    M.emitFloatingText("+" .. M.formatCash(total_royalty) .. " ROYALTIES!", "gold", w)
  end

  -- 3. Refresh headhunting pool monthly
  M.refreshHeadhuntPool(w)

  -- 4. Occasional rival poaching bid on player's top Consultant (after month 2)
  if m >= 2 and not state.poach_bid then
    M.triggerPoachingBid(w, false)
  end

  M.notifyChanged()
end

--------------------------------------------------------------------------------
-- World Lifecycle (Level & Save Isolation)
--------------------------------------------------------------------------------

function M.onWorldCreated(world)
  loadStore()
  poach_target_weak.staff = nil
  if world and world.map and world.map.level_number ~= "MAP EDITOR" then
    current_level_key = computeLevelKey(world)
    state = makeDefaultState(world)
    M.refreshHeadhuntPool(world)
    M.addLog("MARKET", "Regional medical market opened with 3 rival hospitals.", world)
  else
    current_level_key = nil
    state = nil
  end
  M.notifyChanged()
end

function M.onWorldLoaded(world)
  loadStore()
  poach_target_weak.staff = nil
  if world and world.map and world.map.level_number ~= "MAP EDITOR" then
    current_level_key = computeLevelKey(world)
    local snap_key = computeSnapshotKey(world, current_level_key)
    local saved = snap_key and store.snapshots[snap_key]
    if type(saved) == "table" then
      state = sanitizeState(saved, world)
      if #state.headhunt_pool == 0 then
        M.refreshHeadhuntPool(world)
      end
    else
      state = makeDefaultState(world)
      M.refreshHeadhuntPool(world)
      M.addLog("MARKET", "Regional medical market synced for loaded hospital.", world)
    end
  else
    current_level_key = nil
    state = nil
  end
  M.notifyChanged()
end

function M.onWorldExited()
  poach_target_weak.staff = nil
  state = nil
  current_level_key = nil
end

return M
