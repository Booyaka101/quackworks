-- Rival Hospitals & Medical Market: Core State, Real AI Rival Sync, Patents, Research Boosts & Headhunting
-- 100% strict.lua and persistance.lua compliant:
--   - Zero custom fields or closures ever stored on World, Hospital, Staff, Patient, Machine, or GameUI.
--   - Syncs simulated stats onto standard vanilla numeric fields of real level AIHospital competitors.
--   - All mod state kept in module-local tables and persisted via ModLoader.saveData (level+date isolated).

local MOD_ID = "rival_market"
local SAVE_FILE = "market.lua"
local MAX_SNAPSHOTS = 40
local MAX_LOG_ENTRIES = 45
local MAX_ACTIVE_PATENTS = 6
local MAX_GAZETTE_FEED = 24
local APEX_BOOST_COST = 3500
local APEX_BOOST_POINTS = 25000
local ALLIANCE_COST = 1500
local COUNTER_PR_COST = 800
local COUNTER_PR_REP_GAIN = 25
local COUNTER_PR_RIVAL_HIT = -15

local M = {}

M.MOD_ID = MOD_ID
M.MAX_ACTIVE_PATENTS = MAX_ACTIVE_PATENTS
M.MAX_GAZETTE_FEED = MAX_GAZETTE_FEED
M.APEX_BOOST_COST = APEX_BOOST_COST
M.APEX_BOOST_POINTS = APEX_BOOST_POINTS
M.ALLIANCE_COST = ALLIANCE_COST
M.COUNTER_PR_COST = COUNTER_PR_COST
M.COUNTER_PR_REP_GAIN = COUNTER_PR_REP_GAIN

-- 3 Satirical Rival Director Archetypes (used with real AIHospital rivals or fallback rivals on sandbox maps)
local RIVAL_ARCHETYPES = {
  {
    id = "st_greed",
    archetype = "luxury",
    archetype_label = "Luxury Private",
    short_tag = "Luxury",
    fallback_name = "St. Greed Private",
    fallback_short = "St. Greed",
    style = "Luxury Private: high prices, aggressive Consultant headhunter, deep cash reserves",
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
    archetype = "budget",
    archetype_label = "Budget Discounter",
    short_tag = "Budget",
    fallback_name = "People Clinic",
    fallback_short = "People Clinic",
    style = "Budget Discounter: high patient volume, frequent overflow crises, modest cash",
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
    archetype = "research",
    archetype_label = "Research Powerhouse",
    short_tag = "Research",
    fallback_name = "Apex Research",
    fallback_short = "Apex Research",
    style = "Research Powerhouse: fast cure discoveries, sells research grants & buys cure patents",
    base_cash = 14000,
    base_rep = 530,
    base_cured = 6,
    cash_mult = 1.10,
    rep_drift = 10,
    cured_rate = 12,
    poach_weight = 2,
  },
}

local ARCHETYPE_BY_ID = {}
local ARCHETYPE_BY_KEY = {}
for _, tpl in ipairs(RIVAL_ARCHETYPES) do
  ARCHETYPE_BY_ID[tpl.id] = tpl
  ARCHETYPE_BY_KEY[tpl.archetype] = tpl
end
M.RIVAL_TEMPLATES = RIVAL_ARCHETYPES
M.RIVAL_BY_ID = ARCHETYPE_BY_ID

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
local store_loaded = false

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
-- Helpers: String Unwrap, Font01V Sanitizer, Money Format, Floating Text
--------------------------------------------------------------------------------

function M.unwrapStr(val, fallback)
  if ModLoader and ModLoader.unwrapString then
    return ModLoader.unwrapString(val, fallback)
  end
  if val == nil then return fallback or "" end
  if type(val) == "string" then return val end
  return tostring(val)
end

-- Sanitize strings for Font01V (delegates to ModLoader.sanitizeFont01V when available, also strips # and ^)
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
    str = str:gsub("%^", "")
    str = str:gsub("[^\32-\126]", "")
  end
  str = str:gsub("#", "")
  str = str:gsub("%^", "")
  return str
end

function M.trimFit(s, max_len)
  s = M.safeFontText(s or "")
  if #s <= max_len then return s end
  local cut = s:sub(1, max_len)
  if s:sub(max_len + 1, max_len + 1) == " " then
    cut = cut:gsub("%s+$", "")
    local tail = cut:sub(-1)
    while tail == "-" or tail == "," or tail == ":" or tail == ";" or tail == " " do
      cut = cut:sub(1, -2)
      tail = cut:sub(-1)
    end
    return cut
  end
  local last_sp = cut:match("^(.*)%s+%S*$")
  if last_sp and #last_sp >= math.floor(max_len * 0.55) then
    last_sp = last_sp:gsub("%s+$", "")
    local tail = last_sp:sub(-1)
    while tail == "-" or tail == "," or tail == ":" or tail == ";" or tail == " " do
      last_sp = last_sp:sub(1, -2)
      tail = last_sp:sub(-1)
    end
    return last_sp
  end
  return cut
end

function M.wrapTwoLines(text, max_len)
  local s = M.safeFontText(text or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if #s <= max_len then
    return s, ""
  end
  local cut = s:sub(1, max_len)
  local line1, rest
  if s:sub(max_len + 1, max_len + 1) == " " then
    line1 = cut:gsub("%s+$", "")
    rest = s:sub(max_len + 2):gsub("^%s+", "")
  else
    local sp = cut:match("^(.*)%s+%S*$")
    if sp and #sp >= math.floor(max_len * 0.45) then
      line1 = sp:gsub("%s+$", "")
      rest = s:sub(#sp + 1):gsub("^%s+", "")
    else
      line1 = cut
      rest = s:sub(max_len + 1):gsub("^%s+", "")
    end
  end
  local line2 = M.trimFit(rest, max_len)
  return line1, line2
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

local function computeLegacySnapshotKey(world, level_key)
  local lk = level_key or computeLevelKey(world)
  if not lk then return nil end
  local m, d = M.getDateTuple(world)
  return lk .. "@" .. tostring(m) .. ":" .. tostring(d)
end

local function computeSnapshotKey(world, level_key)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if w and ModLoader and type(ModLoader.getWorldSnapshotKey) == "function" then
    return ModLoader.getWorldSnapshotKey(w)
  end
  return computeLegacySnapshotKey(w, level_key)
end

--------------------------------------------------------------------------------
-- Real Level AIHospital Discovery & Bidirectional Mirroring
--------------------------------------------------------------------------------

local function collectAIHospitals(world)
  local list = {}
  if not world or type(world.hospitals) ~= "table" then
    return list
  end
  for i = 2, #world.hospitals do
    local h = world.hospitals[i]
    if h and (h.is_in_world == false or (h.isPlayerHospital and not h:isPlayerHospital())) then
      list[#list + 1] = { index = i, hosp = h }
    end
  end
  return list
end

local function makeShortName(name)
  local s = M.safeFontText(name or "Rival")
  if #s <= 14 then return s end
  return s:sub(1, 14)
end

-- Exact IEEE-754 5% steps that multiply by 100 cleanly in Lua 5.5 without decimal tails
local POP_STEPS = { 0.10, 0.15, 0.20, 0.25, 0.30, 0.35, 0.40, 0.45, 0.50 }

local function quantizePopulationShare(raw_ratio)
  local pct = math.floor((tonumber(raw_ratio) or 0.25) * 100 + 0.5)
  local idx = math.floor((pct - 10) / 5 + 0.5) + 1
  idx = math.max(1, math.min(#POP_STEPS, idx))
  return POP_STEPS[idx]
end

-- Mirror simulated rival stats onto real AIHospital standard vanilla scalar fields
-- so Theme Hospital's End-of-Year Annual Report & Progress Report reflect live simulated rivals!
-- (ZERO custom fields added to AIHospital -> 100% vanilla persistance.lua safe.)
function M.syncToAIHospitals(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w or type(w.hospitals) ~= "table" or not state or type(state.rivals) ~= "table" then
    return 0
  end
  local player_hosp = w.hospitals[1]
  local total_rep = math.max(100, (player_hosp and tonumber(player_hosp.reputation)) or 500)
  for _, rv in ipairs(state.rivals) do
    total_rep = total_rep + math.max(50, tonumber(rv.reputation) or 500)
  end

  local synced = 0
  for _, rv in ipairs(state.rivals) do
    local idx = rv.ai_hosp_index
    if idx and w.hospitals[idx] then
      local ai = w.hospitals[idx]
      if ai.is_in_world == false or (ai.isPlayerHospital and not ai:isPlayerHospital()) then
        local cured = math.max(0, math.floor(rv.cured or 0))
        local deaths = math.max(0, math.floor(rv.deaths or math.floor(cured * 0.08)))
        local total_cases = math.max(1, cured + deaths)
        local pct_cured = math.max(0, math.min(100, math.floor(cured * 100 / total_cases + 0.5)))
        local pct_killed = math.max(0, math.min(100, math.floor(deaths * 100 / total_cases + 0.5)))
        local rep = math.max(0, math.min(1000, math.floor(rv.reputation or ai.reputation or 500)))
        local pop_share = quantizePopulationShare(rep / total_rep)

        ai.balance = math.floor(rv.cash or ai.balance or 10000)
        ai.reputation = rep
        ai.num_cured = cured
        local est_visitors = math.max(cured + deaths, math.floor(cured * 1.18 + 2))
        ai.num_visitors = math.max(ai.num_visitors or 0, est_visitors)
        ai.num_deaths = deaths
        ai.percentage_cured = pct_cured
        ai.percentage_killed = pct_killed
        ai.population = pop_share
        ai.value = math.max(20000, math.floor(20000 + ai.balance * 0.65 + cured * 140))
        synced = synced + 1
      end
    end
  end
  return synced
end

-- Reconcile rival names & AIHospital indices against the live world's AI competitors
local function bindRivalsToWorldAI(rivals, world)
  local ai_list = collectAIHospitals(world)
  for slot, rv in ipairs(rivals) do
    local tpl = ARCHETYPE_BY_ID[rv.id] or ARCHETYPE_BY_KEY[rv.archetype] or RIVAL_ARCHETYPES[slot] or RIVAL_ARCHETYPES[1]
    rv.archetype = tpl.archetype
    rv.archetype_label = tpl.archetype_label
    rv.short_tag = tpl.short_tag
    local ai_entry = ai_list[slot]
    if ai_entry then
      local raw_name = M.unwrapStr(ai_entry.hosp.name, tpl.fallback_name)
      local clean_name = M.safeFontText(raw_name)
      if clean_name == "" or clean_name == "NONAME" then
        clean_name = tpl.fallback_name
      end
      rv.name = clean_name
      rv.short_name = makeShortName(clean_name)
      rv.ai_hosp_index = ai_entry.index
      rv.is_real_ai = true
    else
      rv.name = tpl.fallback_name
      rv.short_name = tpl.fallback_short
      rv.ai_hosp_index = nil
      rv.is_real_ai = false
    end
  end
end

--------------------------------------------------------------------------------
-- Default State & Sanitization
--------------------------------------------------------------------------------

local function makeDefaultRivals(world)
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  local p_cash = (hosp and tonumber(hosp.balance)) or 10000
  local p_rep = (hosp and tonumber(hosp.reputation)) or 500
  local p_cured = (hosp and tonumber(hosp.num_cured)) or 0
  local ai_list = collectAIHospitals(world)

  local list = {}
  for slot, tpl in ipairs(RIVAL_ARCHETYPES) do
    local ai_entry = ai_list[slot]
    local ai = ai_entry and ai_entry.hosp
    local start_cash = math.max(tpl.base_cash, math.floor(p_cash * tpl.cash_mult))
    local start_rep = math.max(250, math.min(780, math.floor((tpl.base_rep + p_rep) / 2)))
    local start_cured = math.max(tpl.base_cured, math.floor(p_cured * 0.8 + tpl.base_cured))
    local start_deaths = math.max(0, math.floor(start_cured * 0.08))

    if ai then
      if tonumber(ai.balance) and ai.balance > 0 then
        start_cash = math.max(math.floor(ai.balance), math.floor(start_cash * 0.75))
      end
      if tonumber(ai.num_cured) and ai.num_cured > start_cured then
        start_cured = math.floor(ai.num_cured)
      end
      if tonumber(ai.reputation) and ai.reputation > 0 then
        start_rep = math.max(250, math.min(780, math.floor((ai.reputation + start_rep) / 2)))
      end
    end

    list[#list + 1] = {
      id = tpl.id,
      archetype = tpl.archetype,
      archetype_label = tpl.archetype_label,
      short_tag = tpl.short_tag,
      name = tpl.fallback_name,
      short_name = tpl.fallback_short,
      ai_hosp_index = ai_entry and ai_entry.index or nil,
      is_real_ai = ai_entry ~= nil,
      cash = start_cash,
      reputation = start_rep,
      cured = start_cured,
      deaths = start_deaths,
      patents = (tpl.archetype == "research") and 2 or 1,
      tech_level = (tpl.archetype == "research") and 2 or 1,
      last_delta_cash = 0,
      last_delta_rep = 0,
    }
  end
  bindRivalsToWorldAI(list, world)
  return list
end

local function makeDefaultDiplomacy()
  local d = {}
  for _, tpl in ipairs(RIVAL_ARCHETYPES) do
    d[tpl.id] = {
      allied = false,
      ally_stamp = "",
      last_pr_month = 0,
    }
  end
  return d
end

local function makeDefaultGazette(world)
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  return {
    edition = 1,
    lead_headline = "REGIONAL MEDICAL MARKET OPENS!",
    lead_body = "Local hospitals brace for fierce competition, cure patents, and medical gossip.",
    lead_tag = "MARKET",
    gossip = {},
    feed = {},
    records = {
      best_day_profit = 0,
      day_start_cash = hosp and math.floor(tonumber(hosp.balance) or 0) or 0,
      zero_death_days = 0,
      longest_zero_death = 0,
      total_cured_peak = hosp and math.floor(tonumber(hosp.num_cured) or 0) or 0,
      staff_legend = "None yet",
    },
  }
end

local function makeDefaultState(world)
  local m, d = M.getDateTuple(world)
  return {
    next_id = 1,
    last_sim_month = m,
    last_sim_day = d,
    rivals = makeDefaultRivals(world),
    diplomacy = makeDefaultDiplomacy(),
    gazette = makeDefaultGazette(world),
    patents = {},          -- array of { disease_id, disease_name, rival_id, rival_name, royalty, licensed_stamp }
    headhunt_pool = {},    -- array of class-scaled specialist candidates (3)
    poach_bid = nil,       -- { rival_id, rival_name, staff_name, staff_seed, bonus, days_left }
    active_contracts = {}, -- managed by contracts.lua
    offers = {},           -- managed by contracts.lua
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
        rv.deaths = math.max(0, math.floor(tonumber(saved.deaths) or rv.deaths))
        rv.patents = math.max(0, math.floor(tonumber(saved.patents) or rv.patents))
        rv.tech_level = math.max(1, math.floor(tonumber(saved.tech_level) or rv.tech_level))
        rv.last_delta_cash = math.floor(tonumber(saved.last_delta_cash) or 0)
        rv.last_delta_rep = math.floor(tonumber(saved.last_delta_rep) or 0)
      end
    end
    bindRivalsToWorldAI(s.rivals, world)
  end

  if type(raw.diplomacy) == "table" then
    for _, tpl in ipairs(RIVAL_ARCHETYPES) do
      local rd = raw.diplomacy[tpl.id]
      if type(rd) == "table" then
        s.diplomacy[tpl.id] = {
          allied = rd.allied == true,
          ally_stamp = M.safeFontText(rd.ally_stamp or ""),
          last_pr_month = math.max(0, math.floor(tonumber(rd.last_pr_month) or 0)),
        }
      end
    end
  end

  if type(raw.patents) == "table" then
    for _, p in ipairs(raw.patents) do
      if type(p) == "table" and type(p.disease_id) == "string" and #s.patents < MAX_ACTIVE_PATENTS then
        local rid = type(p.rival_id) == "string" and p.rival_id or "apex_research"
        local max_roy = (s.diplomacy[rid] and s.diplomacy[rid].allied) and 690 or 600
        s.patents[#s.patents + 1] = {
          disease_id = p.disease_id,
          disease_name = M.safeFontText(p.disease_name or p.disease_id),
          rival_id = rid,
          rival_name = M.safeFontText(p.rival_name or "Apex Research"),
          royalty = math.max(250, math.min(max_roy, math.floor(tonumber(p.royalty) or 350))),
          effectiveness = math.max(50, math.min(100, math.floor(tonumber(p.effectiveness) or 90))),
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
          tier = M.safeFontText(c.tier or c.role),
          skill = math.max(0.50, math.min(0.99, tonumber(c.skill) or 0.80)),
          is_surgeon = (tonumber(c.is_surgeon) or 0) >= 1 and 1 or 0,
          is_psychiatrist = (tonumber(c.is_psychiatrist) or 0) >= 1 and 1 or 0,
          is_researcher = (tonumber(c.is_researcher) or 0) >= 1 and 1 or 0,
          rival_id = type(c.rival_id) == "string" and c.rival_id or "st_greed",
          rival_name = M.safeFontText(c.rival_name or "St. Greed"),
          buyout = math.max(250, math.floor(tonumber(c.buyout) or 800)),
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

  if type(raw.gazette) == "table" then
    local rg = raw.gazette
    s.gazette.edition = math.max(1, math.floor(tonumber(rg.edition) or 1))
    if type(rg.lead_headline) == "string" and rg.lead_headline ~= "" then
      s.gazette.lead_headline = M.safeFontText(rg.lead_headline)
    end
    if type(rg.lead_body) == "string" and rg.lead_body ~= "" then
      s.gazette.lead_body = M.safeFontText(rg.lead_body)
    end
    if type(rg.lead_tag) == "string" and rg.lead_tag ~= "" then
      s.gazette.lead_tag = M.safeFontText(rg.lead_tag)
    end
    if type(rg.gossip) == "table" then
      for i = 1, math.min(#rg.gossip, 3) do
        local g = rg.gossip[i]
        if type(g) == "table" and type(g.short) == "string" then
          s.gazette.gossip[#s.gazette.gossip + 1] = {
            short = M.safeFontText(g.short),
            full = M.safeFontText(g.full or g.short),
            rival_id = type(g.rival_id) == "string" and g.rival_id or "",
          }
        end
      end
    end
    if type(rg.feed) == "table" then
      for i = 1, math.min(#rg.feed, MAX_GAZETTE_FEED) do
        local f = rg.feed[i]
        if type(f) == "table" and type(f.headline) == "string" then
          s.gazette.feed[#s.gazette.feed + 1] = {
            stamp = M.safeFontText(f.stamp or "Y1 M1 D1"),
            tag = M.safeFontText(f.tag or "NEWS"),
            headline = M.safeFontText(f.headline),
            body = M.safeFontText(f.body or f.headline),
          }
        end
      end
    end
    if type(rg.records) == "table" then
      local rr = rg.records
      s.gazette.records.best_day_profit = math.max(0, math.floor(tonumber(rr.best_day_profit) or 0))
      s.gazette.records.day_start_cash = math.floor(tonumber(rr.day_start_cash) or s.gazette.records.day_start_cash or 0)
      s.gazette.records.zero_death_days = math.max(0, math.floor(tonumber(rr.zero_death_days) or 0))
      s.gazette.records.longest_zero_death = math.max(0, math.floor(tonumber(rr.longest_zero_death) or 0))
      s.gazette.records.total_cured_peak = math.max(0, math.floor(tonumber(rr.total_cured_peak) or 0))
      if type(rr.staff_legend) == "string" and rr.staff_legend ~= "" then
        s.gazette.records.staff_legend = M.safeFontText(rr.staff_legend)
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
  local diplo_copy = {}
  if type(s.diplomacy) == "table" then
    for rid, rd in pairs(s.diplomacy) do
      if type(rd) == "table" then
        diplo_copy[rid] = shallowCopyScalarTable(rd)
      end
    end
  end
  local gaz_copy = nil
  if type(s.gazette) == "table" then
    local gossip_copy = {}
    for i, g in ipairs(s.gazette.gossip or {}) do
      gossip_copy[i] = shallowCopyScalarTable(g)
    end
    local feed_copy = {}
    for i, f in ipairs(s.gazette.feed or {}) do
      feed_copy[i] = shallowCopyScalarTable(f)
    end
    gaz_copy = {
      edition = s.gazette.edition or 1,
      lead_headline = s.gazette.lead_headline or "",
      lead_body = s.gazette.lead_body or "",
      lead_tag = s.gazette.lead_tag or "MARKET",
      gossip = gossip_copy,
      feed = feed_copy,
      records = s.gazette.records and shallowCopyScalarTable(s.gazette.records) or {},
    }
  end

  return {
    seq = seq,
    next_id = s.next_id,
    last_sim_month = s.last_sim_month,
    last_sim_day = s.last_sim_day,
    rivals = rivals_copy,
    diplomacy = diplo_copy,
    gazette = gaz_copy,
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

local function loadStore(force)
  if store_loaded and not force then return end
  store_loaded = true
  local loaded = ModLoader.loadData(MOD_ID, SAVE_FILE)
  if type(loaded) == "table" then
    store.snapshot_seq = math.max(0, math.floor(tonumber(loaded.snapshot_seq) or 0))
    store.snapshots = type(loaded.snapshots) == "table" and loaded.snapshots or {}
  end
end

function M.saveSnapshot(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not state then return false end
  loadStore(false)
  local lk = current_level_key or computeLevelKey(w)
  if not lk then return false end
  current_level_key = lk
  local snap_key = computeSnapshotKey(w, lk)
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

function M.getRivalByArchetype(archetype)
  local st = M.getState()
  for _, rv in ipairs(st.rivals) do
    if rv.archetype == archetype then
      return rv
    end
  end
  return st.rivals[1]
end

function M.getResearchPartnerName()
  local rv = M.getRivalByArchetype("research")
  return (rv and rv.name) or "Apex Research"
end

--------------------------------------------------------------------------------
-- Realistic Class-Scaled Headhunting Pool & Recruitment
-- Theme Hospital vanilla hire costs:
--   Receptionist ~$50-70 -> Star Receptionist buyout $300-$550
--   Handyman     ~$50-80 -> Master Handyman buyout   $350-$650
--   Nurse        ~$70-110 -> Senior Nurse buyout     $450-$850
--   Doctor      ~$100-200 -> Veteran Doctor buyout   $800-$1,400
--   Consultant  ~$220-350 -> Elite Consultant buyout $1,400-$2,600
--------------------------------------------------------------------------------

local function round50(val)
  return math.floor(val / 50 + 0.5) * 50
end

local function generateCandidateForTier(rival, tier)
  local id = M.nextId()
  local initial = SPECIALIST_FIRST_NAMES[math.random(1, #SPECIALIST_FIRST_NAMES)]
  local surname = SPECIALIST_SURNAMES[math.random(1, #SPECIALIST_SURNAMES)]
  local full_name = initial .. ". " .. surname

  local role = "Doctor"
  local skill = 0.85
  local is_surg, is_psych, is_rsch = 0, 0, 0
  local quals = {}
  local buyout = 1000

  if tier == "consultant" then
    role = "Doctor"
    skill = 0.85 + math.random() * 0.11 -- 0.85 .. 0.96
    if rival.archetype == "research" then
      is_rsch = 1
      if math.random(1, 100) <= 55 then is_psych = 1 end
    elseif rival.archetype == "luxury" then
      is_surg = 1
      if math.random(1, 100) <= 55 then is_psych = 1 end
    else
      is_surg = 1
      if math.random(1, 100) <= 45 then is_rsch = 1 end
    end
    quals[#quals + 1] = "Cons."
    if is_surg == 1 then quals[#quals + 1] = "Surg" end
    if is_psych == 1 then quals[#quals + 1] = "Psych" end
    if is_rsch == 1 then quals[#quals + 1] = "Rsch" end
    local qcount = is_surg + is_psych + is_rsch
    local raw = 1400 + (skill - 0.85) * 5500 + (qcount - 1) * 450 + math.random(0, 150)
    buyout = math.max(1400, math.min(2600, round50(raw)))
  elseif tier == "veteran_doctor" then
    role = "Doctor"
    skill = 0.72 + math.random() * 0.11 -- 0.72 .. 0.83
    local pick = math.random(1, 3)
    if rival.archetype == "research" then pick = 3
    elseif rival.archetype == "luxury" and math.random(1, 2) == 1 then pick = 1 end
    if pick == 1 then is_surg = 1; quals[#quals + 1] = "Dr. Surg"
    elseif pick == 2 then is_psych = 1; quals[#quals + 1] = "Dr. Psych"
    else is_rsch = 1; quals[#quals + 1] = "Dr. Rsch" end
    local raw = 800 + (skill - 0.72) * 4200 + math.random(0, 150)
    buyout = math.max(800, math.min(1400, round50(raw)))
  elseif tier == "senior_nurse" then
    role = "Nurse"
    skill = 0.78 + math.random() * 0.17 -- 0.78 .. 0.95
    quals[#quals + 1] = "Senior Nurse"
    local raw = 450 + (skill - 0.78) * 1900 + math.random(0, 80)
    buyout = math.max(450, math.min(850, round50(raw)))
  elseif tier == "master_handyman" then
    role = "Handyman"
    skill = 0.78 + math.random() * 0.17 -- 0.78 .. 0.95
    quals[#quals + 1] = "Master Handyman"
    local raw = 350 + (skill - 0.78) * 1500 + math.random(0, 60)
    buyout = math.max(350, math.min(650, round50(raw)))
  else
    -- star_receptionist
    tier = "star_receptionist"
    role = "Receptionist"
    skill = 0.78 + math.random() * 0.17 -- 0.78 .. 0.95
    quals[#quals + 1] = "Star Reception"
    local raw = 300 + (skill - 0.78) * 1250 + math.random(0, 50)
    buyout = math.max(300, math.min(550, round50(raw)))
  end

  return {
    id = id,
    name = full_name,
    initial = initial,
    surname = surname,
    role = role,
    tier = tier,
    skill = math.floor(skill * 100 + 0.5) / 100,
    is_surgeon = is_surg,
    is_psychiatrist = is_psych,
    is_researcher = is_rsch,
    rival_id = rival.id,
    rival_name = rival.short_name,
    buyout = buyout,
    quals_label = table.concat(quals, " "),
  }
end

-- Always offer a balanced, exciting 3-slot specialist board:
--   Slot 1: Elite Consultant (high-impact Doctor hire)
--   Slot 2: Veteran Doctor or Senior Nurse
--   Slot 3: Senior Nurse, Master Handyman, or Star Receptionist
function M.refreshHeadhuntPool(world)
  local st = M.getState(world)
  st.headhunt_pool = {}
  local r1 = st.rivals[1] or M.getRivalByArchetype("luxury")
  local r2 = st.rivals[2] or M.getRivalByArchetype("budget")
  local r3 = st.rivals[3] or M.getRivalByArchetype("research")

  local slot1_tier = (math.random(1, 100) <= 75) and "consultant" or "veteran_doctor"
  local slot2_tier = (math.random(1, 100) <= 55) and "veteran_doctor" or "senior_nurse"
  local support_tiers = { "senior_nurse", "master_handyman", "star_receptionist" }
  local slot3_tier = support_tiers[math.random(1, #support_tiers)]

  st.headhunt_pool[1] = generateCandidateForTier(r1, slot1_tier)
  st.headhunt_pool[2] = generateCandidateForTier(r3, slot2_tier)
  st.headhunt_pool[3] = generateCandidateForTier(r2, slot3_tier)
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

  -- 3. Fallback scan over map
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
  local role = cand and cand.role or "Doctor"
  if role == "Doctor" then
    local quals = ((cand and cand.is_surgeon) or 0) + ((cand and cand.is_psychiatrist) or 0) + ((cand and cand.is_researcher) or 0)
    return math.floor(140 + skill * 150 + quals * 35)
  elseif role == "Nurse" then
    return math.floor(70 + skill * 50)
  elseif role == "Handyman" then
    return math.floor(50 + skill * 40)
  else
    return math.floor(45 + skill * 35)
  end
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
    M.syncToAIHospitals(w)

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
    local UIPlaceStaffCls = rawget(_G, "UIPlaceStaff")
    if u and UIPlaceStaffCls then
      if not w.free_build_mode then
        hosp:spendMoney(cand.buyout, "Headhunt Buyout: " .. cand.name)
      end
      local rival = M.getRival(cand.rival_id)
      if rival then
        rival.cash = rival.cash + cand.buyout
        rival.reputation = math.max(100, rival.reputation - 8)
      end
      M.syncToAIHospitals(w)
      table.remove(st.headhunt_pool, idx)
      if #st.headhunt_pool == 0 then
        M.refreshHeadhuntPool(w)
      end
      u:addWindow(UIPlaceStaffCls(u, profile, u.cursor_x or 200, u.cursor_y or 200))
      M.addLog("HEADHUNT", string.format("Headhunted %s from %s for %s.", cand.name, cand.rival_name, M.formatCash(cand.buyout)), w)
      M.notifyChanged()
      return true, profile
    end
    return false, "No open hospital corridor tile found to place specialist."
  end
end

--------------------------------------------------------------------------------
-- Cure Patent Licensing & Research Partner Boost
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

function M.getDiplomacy(rival_id)
  local st = M.getState()
  if not st.diplomacy then
    st.diplomacy = makeDefaultDiplomacy()
  end
  if not st.diplomacy[rival_id] then
    st.diplomacy[rival_id] = { allied = false, ally_stamp = "", last_pr_month = 0 }
  end
  return st.diplomacy[rival_id]
end

function M.isAllied(rival_id)
  if not rival_id then return false end
  local d = M.getDiplomacy(rival_id)
  return d and d.allied == true
end

function M.getAlliedCount()
  local st = M.getState()
  local count = 0
  if type(st.diplomacy) == "table" then
    for _, d in pairs(st.diplomacy) do
      if type(d) == "table" and d.allied then count = count + 1 end
    end
  end
  return count
end

function M.formAlliance(rival_id, ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then
    return false, "Hospital not available."
  end

  local rival = M.getRival(rival_id)
  if not rival then
    return false, "Rival not found."
  end
  local diplo = M.getDiplomacy(rival.id)
  if diplo.allied then
    return false, "Already allied with " .. rival.name .. "."
  end

  if not w.free_build_mode and (hosp.balance or 0) < ALLIANCE_COST then
    local msg = string.format("Need %s to form a Medical Alliance with %s.", M.formatCash(ALLIANCE_COST), rival.name)
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  if not w.free_build_mode then
    hosp:spendMoney(ALLIANCE_COST, "Medical Alliance: " .. rival.name)
  end
  diplo.allied = true
  diplo.ally_stamp = M.formatDateStamp(w)
  rival.cash = rival.cash + ALLIANCE_COST
  rival.reputation = math.min(990, rival.reputation + 10)

  -- Immediately boost existing patents held by this newly allied rival (+15%!)
  local st = M.getState(w)
  for _, pat in ipairs(st.patents) do
    if pat.rival_id == rival.id then
      local cb = hosp.disease_casebook and hosp.disease_casebook[pat.disease_id]
      if cb then
        pat.royalty = M.computeDiseaseRoyalty(cb, rival.id)
      else
        pat.royalty = math.min(690, math.floor(pat.royalty * 1.15 / 25 + 0.5) * 25)
      end
    end
  end

  -- Cancel any active poaching bid from this rival immediately!
  if st.poach_bid and st.poach_bid.rival_id == rival.id then
    st.poach_bid = nil
    poach_target_weak.staff = nil
  end
  M.syncToAIHospitals(w)

  local msg = string.format("Medical Alliance signed with %s! +15%% royalties, +15%% trials, and zero Consultant poaching.",
    rival.name)
  M.addLog("ALLY", msg, w)
  if ModLoader and type(ModLoader.emit) == "function" then
    ModLoader.emit("gazette_news", {
      tag = "ALLY",
      headline = string.format("ALLIANCE SIGNED: %s!", rival.name:upper()),
      body = msg,
      is_major = true,
    })
  end
  if u then
    if u.playSound then pcall(u.playSound, u, "cheer.wav") end
    ModLoader.notify(u, msg)
  end
  M.emitFloatingText("ALLIANCE SIGNED!", "gold", w)
  M.notifyChanged()
  return true
end

local PR_SCOOPS = {
  "%s caught recycling lukewarm bedpans as lobby ashtrays!",
  "%s director admits diagnosis wheel is just a painted dartboard!",
  "%s billed an inpatient $900 for complimentary waiting room air!",
  "%s pharmacists filmed shaking cough syrup to look busy!",
  "%s accused of hiring mannequins to pad corridor staff counts!",
}

function M.launchCounterPR(rival_id, ui, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local u = ui or (w and w.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then
    return false, "Hospital not available."
  end

  local rival = M.getRival(rival_id)
  if not rival then
    return false, "Rival not found."
  end

  local diplo = M.getDiplomacy(rival.id)
  local cur_month = M.getDateTuple(w)
  if diplo.last_pr_month == cur_month and cur_month > 0 then
    local msg = string.format("Already ran a Counter-PR campaign against %s this month.", rival.name)
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  if not w.free_build_mode and (hosp.balance or 0) < COUNTER_PR_COST then
    local msg = string.format("Need %s for a Counter-PR campaign against %s.", M.formatCash(COUNTER_PR_COST), rival.name)
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  if not w.free_build_mode then
    hosp:spendMoney(COUNTER_PR_COST, "Counter-PR vs " .. rival.name)
  end
  diplo.last_pr_month = cur_month
  if hosp.unconditionalChangeReputation then
    hosp:unconditionalChangeReputation(COUNTER_PR_REP_GAIN)
  end
  rival.reputation = math.max(100, rival.reputation + COUNTER_PR_RIVAL_HIT)
  M.syncToAIHospitals(w)

  local scoop_tpl = PR_SCOOPS[math.random(1, #PR_SCOOPS)]
  local scoop_body = string.format(scoop_tpl, rival.name)
  local headline = string.format("SCANDAL ROCKS %s!", rival.name:upper())

  M.addLog("SCOOP", string.format("Counter-PR vs %s (+%d Rep): %s", rival.short_name, COUNTER_PR_REP_GAIN, scoop_body), w)
  if ModLoader and type(ModLoader.emit) == "function" then
    ModLoader.emit("gazette_news", {
      tag = "SCOOP",
      headline = headline,
      body = scoop_body,
      is_major = true,
    })
  end
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, string.format("Counter-PR scoop printed in The Daily Quack! +%d Reputation!", COUNTER_PR_REP_GAIN))
  end
  M.emitFloatingText("+" .. tostring(COUNTER_PR_REP_GAIN) .. " REP PR SCOOP!", "gold", w)
  M.notifyChanged()
  return true, scoop_body
end

-- Royalty scales directly with real cure_effectiveness (rewarding Research Dept!), cure_price, and +15% if allied!
function M.computeDiseaseRoyalty(casebook_entry, rival_id)
  local cure_price = (casebook_entry and casebook_entry.disease and tonumber(casebook_entry.disease.cure_price)) or 800
  local eff = (casebook_entry and tonumber(casebook_entry.cure_effectiveness)) or 90
  eff = math.max(50, math.min(100, eff))
  -- 70% eff -> ~+$0 eff bonus, 85% -> +$90, 95% -> +$150, 100% -> +$180
  local eff_bonus = math.floor((eff - 70) * 6)
  local price_component = math.floor(cure_price * 0.11)
  local raw = 260 + price_component + eff_bonus
  if rival_id and M.isAllied(rival_id) then
    raw = raw * 1.15
  end
  local rounded = math.floor(raw / 25 + 0.5) * 25
  local max_cap = (rival_id and M.isAllied(rival_id)) and 690 or 600
  return math.max(275, math.min(max_cap, rounded))
end

-- Next patent buyer cycles cleanly starting with Research Powerhouse rival
function M.getNextPatentBuyer()
  local st = M.getState()
  local arch_order = { "research", "luxury", "budget" }
  local buyer_arch = arch_order[(#st.patents % #arch_order) + 1]
  return M.getRivalByArchetype(buyer_arch)
end

-- Returns sorted list of genuinely discovered non-pseudo diseases eligible for patent licensing
function M.getLicensableCures(hospital)
  local w = rawget(_G, "TheApp") and TheApp.world
  local h = hospital or (w and w.getLocalPlayerHospital and w:getLocalPlayerHospital())
  local list = {}
  if not h or type(h.disease_casebook) ~= "table" then
    return list
  end
  local next_buyer = M.getNextPatentBuyer()
  local buyer_id = next_buyer and next_buyer.id or nil
  for disease_id, info in pairs(h.disease_casebook) do
    if type(info) == "table" and info.discovered == true and not info.pseudo and info.disease then
      if not M.isDiseasePatented(disease_id) then
        local dname = M.safeFontText(M.unwrapStr(info.disease.name, disease_id))
        list[#list + 1] = {
          disease_id = disease_id,
          disease_name = dname,
          royalty = M.computeDiseaseRoyalty(info, buyer_id),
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

  -- Research Powerhouse rival is primary patent buyer, cycling cleanly with others
  local rival = M.getNextPatentBuyer()
  local cb_entry = hosp.disease_casebook and hosp.disease_casebook[chosen.disease_id]
  local final_royalty = cb_entry and M.computeDiseaseRoyalty(cb_entry, rival.id) or chosen.royalty

  local patent = {
    disease_id = chosen.disease_id,
    disease_name = chosen.disease_name,
    rival_id = rival.id,
    rival_name = rival.name,
    royalty = final_royalty,
    effectiveness = chosen.effectiveness,
    licensed_stamp = M.formatDateStamp(w),
  }
  st.patents[#st.patents + 1] = patent
  rival.patents = rival.patents + 1

  local signing_bonus = patent.royalty
  if not w.free_build_mode then
    hosp:receiveMoney(signing_bonus, "Patent Signing Fee: " .. patent.disease_name)
  end
  rival.cash = math.max(1000, rival.cash - signing_bonus)
  st.total_royalties_earned = st.total_royalties_earned + signing_bonus
  M.syncToAIHospitals(w)

  local msg = string.format("Licensed %s (%d%% eff) to %s for %s + %s per mo!",
    patent.disease_name, patent.effectiveness, rival.short_name,
    M.formatCash(signing_bonus), M.formatCash(patent.royalty))
  M.addLog("PATENT", msg, w)
  if u then
    if u.playSound then pcall(u.playSound, u, "YesX.wav") end
    ModLoader.notify(u, msg)
  end
  M.emitFloatingText("+" .. M.formatCash(signing_bonus) .. " PATENT!", "gold", w)
  M.notifyChanged()
  return true, patent
end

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

  local partner = M.getRivalByArchetype("research")
  local partner_name = (partner and partner.name) or "Apex Research"

  if not M.hasActiveResearch(hosp) then
    local msg = "All research categories are already complete - no boost needed."
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  if not w.free_build_mode and (hosp.balance or 0) < APEX_BOOST_COST then
    local msg = string.format("Need %s to purchase a %s Grant Boost.", M.formatCash(APEX_BOOST_COST), partner_name)
    if u then ModLoader.notify(u, msg) end
    return false, msg
  end

  if not w.free_build_mode then
    hosp:spendMoney(APEX_BOOST_COST, partner_name .. " Research Boost")
  end
  hosp.research:addResearchPoints(APEX_BOOST_POINTS)

  if partner then
    partner.cash = partner.cash + APEX_BOOST_COST
  end
  M.syncToAIHospitals(w)

  local msg = string.format("Bought %s Research Boost for %s - breakthroughs accelerated!",
    partner_name, M.formatCash(APEX_BOOST_COST))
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
  if not hospital or type(hospital.staff) ~= "table" or not bid then
    return nil
  end
  local cached = poach_target_weak.staff
  for _, s in ipairs(hospital.staff) do
    if s and not s.fired and not s.dead and not s.going_home and s.profile
        and s.profile.humanoid_class == "Doctor" and s.profile.is_consultant then
      local fname = M.safeFontText(s.profile:getFullName())
      local seed_ok = (bid.staff_seed == 0 or s.profile.name_seed == bid.staff_seed)
      if fname == bid.staff_name and seed_ok then
        if s == cached then
          return s
        end
        poach_target_weak.staff = s
        return s
      end
    end
  end
  poach_target_weak.staff = nil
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
  -- Never poach from a small hospital with only 0-1 doctors
  if doctor_count < 2 then
    return nil
  end
  return best
end

function M.validatePoachingBid(hospital, world)
  local w = world or (hospital and hospital.world) or (rawget(_G, "TheApp") and TheApp.world)
  local h = hospital or (w and w.getLocalPlayerHospital and w:getLocalPlayerHospital())
  if not state or not state.poach_bid then return nil end
  if state.poach_bid.rival_id and M.isAllied(state.poach_bid.rival_id) then
    state.poach_bid = nil
    poach_target_weak.staff = nil
    return nil
  end
  if not h or type(h.staff) ~= "table" then
    return state.poach_bid
  end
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

  -- Allied rivals NEVER poach your Consultants!
  local candidates = {}
  for _, rv in ipairs(st.rivals) do
    if not M.isAllied(rv.id) then
      local wgt = (rv.archetype == "luxury") and 3 or ((rv.archetype == "research") and 2 or 1)
      for _ = 1, wgt do
        candidates[#candidates + 1] = rv
      end
    end
  end
  if #candidates == 0 then
    return false
  end
  local rival = candidates[math.random(1, #candidates)]

  local wage = tonumber(target.profile.wage) or 250
  local skill = tonumber(target.profile.skill) or 0.85
  local bonus = round50(600 + wage * 1.8 + skill * 500)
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

  local msg = string.format("%s is poaching Consultant %s! Open Rival Market (Ctrl+Shift+M) to pay %s bonus or let them go.",
    rival.name, sname, M.formatCash(bonus))
  M.addLog("POACH", string.format("%s bid for Consultant %s (%s retention).", rival.short_name, sname, M.formatCash(bonus)), w)
  if w.ui then
    ModLoader.notify(w.ui, msg)
  end
  M.notifyChanged()
  return true
end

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
  if staff.setDynamicInfoText then
    pcall(staff.setDynamicInfoText, staff, "Leaving for rival")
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
    M.syncToAIHospitals(w)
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
    display_name = p_name .. " (You)",
    reputation = p_rep,
    cash = p_cash,
    cured = p_cured,
    patents = p_patents,
    score = computeHospitalScore(p_rep, p_cash, p_cured, p_patents),
  }

  for _, rv in ipairs(st.rivals) do
    local tpl = ARCHETYPE_BY_ID[rv.id] or ARCHETYPE_BY_KEY[rv.archetype] or RIVAL_ARCHETYPES[1]
    local allied = M.isAllied(rv.id)
    local dname = rv.name
    local tag = allied and "Ally" or (rv.short_tag or tpl.short_tag)
    if (rv.is_real_ai or allied) and tag and (#dname + #tag + 3) <= 25 then
      dname = dname .. " (" .. tag .. ")"
    end
    rows[#rows + 1] = {
      id = rv.id,
      is_player = false,
      is_real_ai = rv.is_real_ai == true,
      allied = allied,
      name = rv.name,
      display_name = dname,
      archetype = rv.archetype or tpl.archetype,
      archetype_label = rv.archetype_label or tpl.archetype_label,
      reputation = rv.reputation,
      cash = rv.cash,
      cured = rv.cured,
      patents = rv.patents,
      score = computeHospitalScore(rv.reputation, rv.cash, rv.cured, rv.patents),
      style = tpl.style,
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

function M.onEndMonth(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w or not state then return end
  local hosp = w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not hosp then return end

  local m = M.getDateTuple(w)
  local p_rep = tonumber(hosp.reputation) or 500
  local p_cured = tonumber(hosp.num_cured) or 0
  local p_disc = (hosp.discovered_diseases and #hosp.discovered_diseases) or 1

  -- 1. Simulate each rival hospital according to its Director Archetype
  for _, rv in ipairs(state.rivals) do
    local tpl = ARCHETYPE_BY_ID[rv.id] or ARCHETYPE_BY_KEY[rv.archetype] or RIVAL_ARCHETYPES[1]
    local cured_gain = math.max(2, math.floor(tpl.cured_rate * (0.7 + math.random() * 0.6) + p_cured * 0.04))
    rv.cured = rv.cured + cured_gain
    rv.deaths = (rv.deaths or 0) + math.max(0, math.floor(cured_gain * 0.08 + math.random(0, 1)))

    local cash_gain = math.floor(cured_gain * 240 * tpl.cash_mult + math.random(-900, 1400))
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

    if rv.archetype == "research" and math.random(1, 100) <= 35 then
      rv.tech_level = rv.tech_level + 1
      if rv.patents < p_disc + 3 then
        rv.patents = rv.patents + 1
      end
    end
  end

  -- 2. Pay recurring monthly Cure Patent Royalties (dynamically refreshed if cure effectiveness or alliance changed!)
  local total_royalty = 0
  for _, pat in ipairs(state.patents) do
    local cb = hosp.disease_casebook and hosp.disease_casebook[pat.disease_id]
    if cb then
      pat.effectiveness = math.floor(tonumber(cb.cure_effectiveness) or pat.effectiveness or 90)
      pat.royalty = M.computeDiseaseRoyalty(cb, pat.rival_id)
    end
    total_royalty = total_royalty + (pat.royalty or 0)
  end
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

  -- Mirror updated stats onto real level AIHospital instances for End-of-Year Annual Report!
  M.syncToAIHospitals(w)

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
  loadStore(true)
  poach_target_weak.staff = nil
  if world and world.map and world.map.level_number ~= "MAP EDITOR" then
    current_level_key = computeLevelKey(world)
    state = makeDefaultState(world)
    M.syncToAIHospitals(world)
    M.refreshHeadhuntPool(world)
    local names = {}
    for _, rv in ipairs(state.rivals) do names[#names + 1] = rv.name end
    M.addLog("MARKET", "Regional market opened vs " .. table.concat(names, ", ") .. ".", world)
  else
    current_level_key = nil
    state = nil
  end
  M.notifyChanged()
end

function M.onWorldLoaded(world)
  loadStore(true)
  poach_target_weak.staff = nil
  if world and world.map and world.map.level_number ~= "MAP EDITOR" then
    current_level_key = computeLevelKey(world)
    local snap_key = computeSnapshotKey(world, current_level_key)
    local legacy_key = computeLegacySnapshotKey(world, current_level_key)
    local saved = (snap_key and store.snapshots[snap_key])
      or (legacy_key and store.snapshots[legacy_key])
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
    M.syncToAIHospitals(world)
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
