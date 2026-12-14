-- The Daily Quack: 1997-Style Hospital Gazette & Chronicle Engine
-- Subscribes to cross-mod "gazette_news" events, generates witty Rival Gossip,
-- tracks All-Time Hospital Records, and persists cleanly inside Rivals state.

local Rivals = ModLoader.requireModFile("rival_market", "rivals.lua")

local M = {}

local MAX_FEED = Rivals.MAX_GAZETTE_FEED or 24

-- 12 satirical 1997-style rival scandal & gossip dispatches
-- Each has a crisp short line (<= 34 chars for UI column) and full hilarious story for tooltip!
local GOSSIP_TEMPLATES = {
  {
    short = "%s paints Bloaty Heads",
    full = "%s chief caught painting over Bloaty Head patients with beige emulsion to hide queues.",
  },
  {
    short = "%s bills $400 for mags",
    full = "%s billed an inpatient $400 for reading a 1994 copy of Bedpan Weekly in the lobby.",
  },
  {
    short = "%s calls puddle art",
    full = "%s management insists unmopped corridor puddle is a tranquil indoor water feature.",
  },
  {
    short = "%s uses 8-Ball in GP",
    full = "%s tried replacing junior GP offices with a novelty Magic 8-Ball to slash wages.",
  },
  {
    short = "%s waters fake ferns",
    full = "%s handyman spotted faithfully watering a plastic fern for three consecutive months.",
  },
  {
    short = "%s loves 12hr queues",
    full = "%s spokesman argues twelve-hour benches build sturdy British patient character.",
  },
  {
    short = "%s hides smoky machine",
    full = "%s staff draped a tartan blanket over a smoking Inflator before the VIP arrived.",
  },
  {
    short = "%s serves warm soup",
    full = "%s drinks machines accidentally stocked with lukewarm tomato soup instead of soda.",
  },
  {
    short = "%s lost Invisible VIP",
    full = "%s doctors searched two wards for an Invisible Patient who had already gone home.",
  },
  {
    short = "%s shouts in Psych",
    full = "%s psychiatrist caught shouting RELAX through a brass megaphone to speed up sessions.",
  },
  {
    short = "%s taxes wheelchairs",
    full = "%s finance office caught charging coin-op parking fees inside the fracture ward.",
  },
  {
    short = "%s buys cheap plaster",
    full = "%s bought suspiciously cheap plaster casts that dissolve whenever anyone sneezes.",
  },
}

local function trimFit(s, max_len)
  s = Rivals.safeFontText(s or "")
  if #s <= max_len then return s end
  local cut = s:sub(1, max_len)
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

local function ensureGazette(world)
  local st = Rivals.getState(world)
  if type(st.gazette) ~= "table" then
    st.gazette = {
      edition = 1,
      lead_headline = "REGIONAL MEDICAL MARKET OPENS!",
      lead_body = "Local hospitals brace for fierce competition, cure patents, and medical gossip.",
      lead_tag = "MARKET",
      gossip = {},
      feed = {},
      records = {
        best_day_profit = 0,
        day_start_cash = 0,
        zero_death_days = 0,
        longest_zero_death = 0,
        total_cured_peak = 0,
        staff_legend = "None yet",
      },
    }
  end
  if type(st.gazette.records) ~= "table" then
    st.gazette.records = {
      best_day_profit = 0,
      day_start_cash = 0,
      zero_death_days = 0,
      longest_zero_death = 0,
      total_cured_peak = 0,
      staff_legend = "None yet",
    }
  end
  if type(st.gazette.gossip) ~= "table" then st.gazette.gossip = {} end
  if type(st.gazette.feed) ~= "table" then st.gazette.feed = {} end
  return st.gazette, st
end

function M.getGazette(world)
  local g = ensureGazette(world)
  return g
end

-- Generate 3 crisp rival gossip items referencing REAL level rival names (MULTIVAC, COLOSSUS, HAL, etc.)
function M.refreshRivalGossip(world)
  local g, st = ensureGazette(world)
  g.gossip = {}
  local used = {}
  local rivals = st.rivals or {}
  for i = 1, math.min(3, #rivals) do
    local rv = rivals[i]
    local pick_idx = math.random(1, #GOSSIP_TEMPLATES)
    local tries = 0
    while used[pick_idx] and tries < 20 do
      pick_idx = (pick_idx % #GOSSIP_TEMPLATES) + 1
      tries = tries + 1
    end
    used[pick_idx] = true
    local tpl = GOSSIP_TEMPLATES[pick_idx]
    local rshort = trimFit(rv.short_name or rv.name or "Rival", 12)
    local rfull = Rivals.safeFontText(rv.name or "Rival")
    g.gossip[#g.gossip + 1] = {
      short = trimFit(string.format(tpl.short, rshort), 32),
      full = Rivals.safeFontText(string.format(tpl.full, rfull)),
      rival_id = rv.id or "",
    }
  end
end

-- Compute a lively dynamic lead story grounded in actual hospital & regional metrics
function M.refreshDynamicLead(world)
  local g, st = ensureGazette(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  local hname = hosp and Rivals.safeFontText(Rivals.unwrapStr(hosp.name, "Local Hospital")) or "Local Hospital"
  local rank = Rivals.getPlayerRank(w)
  local cured = math.floor((hosp and hosp.num_cured) or 0)
  local rep = math.floor((hosp and hosp.reputation) or 500)
  local patents = #st.patents
  local roy = Rivals.getTotalMonthlyRoyalties()

  if rank == 1 and cured >= 20 then
    g.lead_headline = trimFit(hname:upper() .. " TOPS REGIONAL CHARTS!", 54)
    g.lead_body = trimFit(string.format(
      "%s leads all 4 rivals with %d cures and %d reputation!", hname, cured, rep), 74)
    g.lead_tag = "RANK 1"
  elseif g.records.zero_death_days >= 20 then
    g.lead_headline = string.format("MIRACLE STREAK: %d DAYS WITH ZERO DEATHS!", g.records.zero_death_days)
    g.lead_body = trimFit(string.format(
      "Patients flock to %s after %d straight fatality-free days!", hname, g.records.zero_death_days), 74)
    g.lead_tag = "RECORD"
  elseif patents >= 2 then
    g.lead_headline = "PATENT EMPIRE FUNDS HEALTHCARE BOOM!"
    g.lead_body = trimFit(string.format(
      "%s collects +%s per mo from %d licensed cure patents!", hname, Rivals.formatCash(roy), patents), 74)
    g.lead_tag = "PATENT"
  else
    local leader = st.rivals and st.rivals[1]
    local lname = (leader and leader.name) or "Rivals"
    g.lead_headline = trimFit(string.format("%s FACES FIERCE RIVALRY FROM %s!", hname:upper(), lname:upper()), 54)
    g.lead_body = trimFit(string.format(
      "Regional clinics battle for reputation (%d) and cures (%d) this month.", rep, cured), 74)
    g.lead_tag = "MARKET"
  end
end

-- Normalize cross-mod "gazette_news" payloads (supports table or plain string!)
local function normalizeTag(raw_tag, raw_source)
  local t = Rivals.safeFontText(raw_tag or raw_source or "NEWS"):upper()
  if t:find("DISEASE") or t:find("SYMPTOM") or t:find("STRANGE") then return "DISEASE" end
  if t:find("STAFF") or t:find("MEDAL") or t:find("PRODIGY") then return "STAFF" end
  if t:find("WING") or t:find("BLUEPRINT") or t:find("EXPAN") then return "WING" end
  if t:find("BOSS") or t:find("RUSH") then return "BOSS" end
  if t:find("SCOOP") or t:find("PR") then return "SCOOP" end
  if t:find("ALLY") or t:find("DIPLO") then return "ALLY" end
  if t:find("TRIAL") then return "TRIAL" end
  if t:find("TV") then return "TV CREW" end
  if t:find("PATENT") then return "PATENT" end
  if t:find("ROGUELI") or t:find("DRAFT") then return "DRAFT" end
  if t:find("TRAUMA") or t:find("911") then return "TRAUMA" end
  if t:find("SYNDIC") or t:find("BLACK") then return "SYNDIC" end
  if #t > 7 then t = t:sub(1, 7) end
  if t == "" then t = "NEWS" end
  return t
end

function M.recordNews(payload, world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w or (w.map and w.map.level_number == "MAP EDITOR") then return false end
  local g = ensureGazette(w)

  local headline, body, tag, is_major, staff_legend
  if type(payload) == "string" then
    headline = Rivals.safeFontText(payload)
    body = headline
    tag = "NEWS"
    is_major = true
  elseif type(payload) == "table" then
    headline = Rivals.safeFontText(payload.headline or payload.title or payload.text or "Hospital News")
    body = Rivals.safeFontText(payload.body or payload.summary or payload.details or payload.text or headline)
    tag = normalizeTag(payload.tag or payload.category, payload.source)
    is_major = payload.is_major ~= false
    if type(payload.staff_legend) == "string" and payload.staff_legend ~= "" then
      staff_legend = Rivals.safeFontText(payload.staff_legend)
    end
  else
    return false
  end

  if headline == "" then return false end

  table.insert(g.feed, 1, {
    stamp = Rivals.formatDateStamp(w),
    tag = tag,
    headline = headline,
    body = body,
  })
  while #g.feed > MAX_FEED do
    table.remove(g.feed)
  end

  if staff_legend then
    g.records.staff_legend = trimFit(staff_legend, 22)
  end

  if is_major then
    g.edition = (g.edition or 1) + 1
    g.lead_headline = trimFit(headline, 54)
    g.lead_body = trimFit(body, 74)
    g.lead_tag = tag
  end

  Rivals.notifyChanged()
  return true
end

-- Find top staff legend fallback (from living_staff or highest-skill Consultant)
function M.resolveStaffLegend(world)
  local g = ensureGazette(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if g.records.staff_legend and g.records.staff_legend ~= "" and g.records.staff_legend ~= "None yet" then
    return g.records.staff_legend
  end
  if hosp and type(hosp.staff) == "table" then
    local best_name = nil
    local best_skill = -1
    for _, s in ipairs(hosp.staff) do
      if s and not s.fired and not s.dead and s.profile then
        local sk = tonumber(s.profile.skill) or 0
        if s.profile.is_consultant then sk = sk + 0.5 end
        if sk > best_skill then
          best_skill = sk
          local role_pfx = (s.profile.humanoid_class == "Doctor") and "Dr. " or ""
          best_name = Rivals.safeFontText(role_pfx .. s.profile:getFullName())
        end
      end
    end
    if best_name then
      return trimFit(best_name, 20)
    end
  end
  return "None yet"
end

function M.onWorldInit(world)
  local g, st = ensureGazette(world)
  local hosp = world and world.getLocalPlayerHospital and world:getLocalPlayerHospital()
  if hosp then
    g.records.day_start_cash = math.floor(tonumber(hosp.balance) or 0)
    g.records.total_cured_peak = math.max(g.records.total_cured_peak or 0, math.floor(tonumber(hosp.num_cured) or 0))
  end
  if #g.gossip == 0 then
    M.refreshRivalGossip(world)
  end
  if #g.feed == 0 then
    local names = {}
    for _, rv in ipairs(st.rivals or {}) do names[#names + 1] = rv.name end
    g.feed[1] = {
      stamp = Rivals.formatDateStamp(world),
      tag = "MARKET",
      headline = "The Daily Quack launches regional coverage!",
      body = "Tracking your hospital alongside " .. table.concat(names, ", ") .. ".",
    }
    M.refreshDynamicLead(world)
  end
end

function M.onEndDay(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  local hosp = w and w.getLocalPlayerHospital and w:getLocalPlayerHospital()
  if not w or not hosp then return end
  local g = ensureGazette(w)
  local rec = g.records

  local cur_cash = math.floor(tonumber(hosp.balance) or 0)
  local delta = cur_cash - (rec.day_start_cash or cur_cash)
  if delta > (rec.best_day_profit or 0) then
    rec.best_day_profit = delta
  end
  rec.day_start_cash = cur_cash

  rec.zero_death_days = (rec.zero_death_days or 0) + 1
  if rec.zero_death_days > (rec.longest_zero_death or 0) then
    rec.longest_zero_death = rec.zero_death_days
  end

  local cured = math.floor(tonumber(hosp.num_cured) or 0)
  if cured > (rec.total_cured_peak or 0) then
    rec.total_cured_peak = cured
  end
end

function M.onPatientDeath(hospital)
  if not hospital or not hospital:isPlayerHospital() then return end
  local w = hospital.world
  local g = ensureGazette(w)
  g.records.zero_death_days = 0
end

function M.onEndMonth(world)
  local w = world or (rawget(_G, "TheApp") and TheApp.world)
  if not w then return end
  local g = ensureGazette(w)
  g.edition = (g.edition or 1) + 1
  M.refreshRivalGossip(w)
  -- Refresh dynamic lead story each month so front page feels alive
  M.refreshDynamicLead(w)
end

return M
