-- Hospital Rush: Mutators, Perks, Wave Scaling & Formatting Definitions
-- Authentic Theme Hospital (1997) mechanics, exact 1:1 math & Bullfrog tone.
-- Strictly local module (strict.lua & persistance.lua compliant).

local M = {}

-- 6 distinct quarterly mutators with 1:1 matching mechanics in engine.lua
M.MUTATORS = {
  {
    id = "flu_surge",
    name = "Flu Surge",
    short_tag = "FLU SURGE",
    accent = { red = 78, green = 148, blue = 98 },
    summary = "+50% patient arrivals, +25% bonus cure payouts!",
    details = "Ministry flu alert! 50% more level-valid visitors arrive; every cure earns a +25% hazard bonus.",
    adviser_msg = "Hospital Rush Mutator: FLU SURGE! Arrivals +50% (level-valid diseases only), cure payouts +25% this quarter!",
  },
  {
    id = "heatwave",
    name = "Heatwave",
    short_tag = "HEATWAVE",
    accent = { red = 196, green = 98, blue = 58 },
    summary = "Faster heating & thirst, +20% drinks revenue!",
    details = "A freak heatwave bakes the wards. Dial back radiators and cash in on +20% Drinks Machine sales.",
    adviser_msg = "Hospital Rush Mutator: HEATWAVE! Turn down radiators to stay cool, and earn +20% on Drinks Machine sales!",
  },
  {
    id = "power_surge",
    name = "Power Surge",
    short_tag = "POWER SURGE",
    accent = { red = 186, green = 144, blue = 46 },
    summary = "50% faster machine wear, +$1,500 grant & repairs!",
    details = "Dodgy mains voltage strains machines! $1,500 grant paid; Handymen repair 50% faster + $100 bonus.",
    adviser_msg = "Hospital Rush Mutator: POWER SURGE! +$1,500 maintenance grant! Machines wear 50% faster, repairs are 50% faster + $100 bonus!",
  },
  {
    id = "insurance_boom",
    name = "Insurance Boom",
    short_tag = "INSURANCE BOOM",
    accent = { red = 62, green = 128, blue = 182 },
    summary = "+35% treatment payouts, -3 extra rep on deaths!",
    details = "Insurers pay +35% across all bills, but malpractice lawyers add -3 extra reputation penalty per death.",
    adviser_msg = "Hospital Rush Mutator: INSURANCE BOOM! Treatment income +35%, but patient deaths cost -3 extra reputation!",
  },
  {
    id = "vip_audit",
    name = "VIP Audit Season",
    short_tag = "VIP AUDIT",
    accent = { red = 146, green = 88, blue = 178 },
    summary = "Bonus VIP visit scheduled with 2x cash reward!",
    details = "Ministry inspectors are on patrol! Keep corridors clean and staff rested for 2x VIP cash grants.",
    adviser_msg = "Hospital Rush Mutator: VIP AUDIT SEASON! A bonus VIP inspection is scheduled with 2x cash rewards!",
  },
  {
    id = "research_breakthrough",
    name = "Research Breakthrough",
    short_tag = "BREAKTHROUGH",
    accent = { red = 58, green = 158, blue = 166 },
    summary = "+60% research speed across all lab categories!",
    details = "Late-night lab espresso pays off! Your Research Dept generates +60% points across all categories.",
    adviser_msg = "Hospital Rush Mutator: RESEARCH BREAKTHROUGH! Research Dept speed boosted by +60% all quarter!",
  },
}

M.MUTATOR_BY_ID = {}
for _, mut in ipairs(M.MUTATORS) do
  M.MUTATOR_BY_ID[mut.id] = mut
end

-- 3 Iconic Bullfrog Mega-Boss Crises (triggered on Q4 climax of every 3rd Wave: Wave 3, 6, 9...)
M.BOSS_MUTATORS = {
  {
    id = "boss_bloaty_blitz",
    name = "The Great Bloaty Blitz",
    short_tag = "BOSS: BLITZ",
    is_boss = true,
    accent = { red = 198, green = 64, blue = 78 },
    summary = "BOSS WAVE! +80% arrivals, +50% cure bonus + Trophy!",
    details = "Bloaty mayhem! +80% patient arrivals hit the wards; every cure pays +50% hazard cash. Survive for Trophy & 2 Perks!",
    adviser_msg = "BOSS WAVE: THE GREAT BLOATY BLITZ! Arrivals +80%, cure payouts +50%! Survive this quarter for a Boss Trophy & 2 Perk Picks!",
  },
  {
    id = "boss_inspector_audit",
    name = "Inspector General Audit",
    short_tag = "BOSS: AUDIT",
    is_boss = true,
    accent = { red = 156, green = 74, blue = 196 },
    summary = "BOSS WAVE! 2x VIP audit + $4,000 zero-death chest!",
    details = "Whitehall sends the Inspector General! 2x VIP cash reward PLUS a $4,000 bonus chest if you finish with 0 deaths!",
    adviser_msg = "BOSS WAVE: INSPECTOR GENERAL AUDIT! 2x VIP reward + $4,000 zero-death chest on completion + Boss Trophy & 2 Perk Picks!",
  },
  {
    id = "boss_grid_blackout",
    name = "Grid Overload Blackout",
    short_tag = "BOSS: BLACKOUT",
    is_boss = true,
    accent = { red = 204, green = 110, blue = 38 },
    summary = "BOSS WAVE! Heavy wear, +$3,000 grant & $300 repairs!",
    details = "National Grid meltdown! 75% extra wear per use, +$3,000 emergency grant, +60% repair speed & $300 triple repair bonus!",
    adviser_msg = "BOSS WAVE: GRID OVERLOAD BLACKOUT! +$3,000 grant paid! Heavy machine wear, +60% repair speed & +$300 triple repair bonuses!",
  },
}

for _, bmut in ipairs(M.BOSS_MUTATORS) do
  M.MUTATOR_BY_ID[bmut.id] = bmut
end

function M.isBossWave(wave)
  local w = math.max(1, math.floor(tonumber(wave) or 1))
  return (w % 3) == 0
end

function M.drawBossMutator(last_id)
  local pool = {}
  for _, bm in ipairs(M.BOSS_MUTATORS) do
    if bm.id ~= last_id then
      pool[#pool + 1] = bm
    end
  end
  if #pool == 0 then
    pool = M.BOSS_MUTATORS
  end
  return pool[math.random(1, #pool)]
end

function M.getBossTrophyCureBonus(trophies)
  local n = math.max(0, math.floor(tonumber(trophies) or 0))
  return math.min(0.25, 0.05 * n)
end

function M.getBossTrophyScoreBonus(trophies)
  local n = math.max(0, math.floor(tonumber(trophies) or 0))
  return math.min(0.50, 0.10 * n)
end

-- 8 stackable perks with exact 1:1 math caps & Bullfrog 1997 Theme Hospital flavor
M.PERKS = {
  {
    id = "turbo_handymen",
    name = "Turbo Handymen",
    category = "OPS",
    accent = { red = 188, green = 122, blue = 52 },
    effect = "+25% faster repairs, watering & cleaning (max +150%) + fast walk",
    flavor = "Triple-shot thermos flasks turn every Handyman into a one-man maintenance hurricane.",
  },
  {
    id = "research_grant",
    name = "Research Grant",
    category = "LAB",
    accent = { red = 56, green = 148, blue = 158 },
    effect = "+30% Research Dept points per stack (max +150%)",
    flavor = "Whitehall paperwork finally cleared. More funding for dubious potions and shiny gadgets.",
  },
  {
    id = "ergonomic_chairs",
    name = "Ergonomic Chairs",
    category = "STAFF",
    accent = { red = 84, green = 148, blue = 96 },
    effect = "-25% fatigue for Doctors, Nurses & Handymen (max -75%)",
    flavor = "Plush lumbar support keeps clinicians spry. Receptionists already sit all day.",
  },
  {
    id = "vip_insurance_deals",
    name = "VIP Insurance Deals",
    category = "CASH",
    accent = { red = 72, green = 122, blue = 188 },
    effect = "+15% treatment & cure payouts per stack (max +75%)",
    flavor = "Platinum policy clauses ensure every Bloated Head and Slack Tongue pays top dollar.",
  },
  {
    id = "heavy_duty_machinery",
    name = "Heavy-Duty Machinery",
    category = "TECH",
    accent = { red = 154, green = 104, blue = 68 },
    effect = "+25% starting durability on new & replaced machines (max +125%)",
    flavor = "Cast-iron casings keep Inflators and Scanners from turning rooms into smoking craters.",
  },
  {
    id = "fast_track_residency",
    name = "Fast-Track Residency",
    category = "TRAIN",
    accent = { red = 138, green = 92, blue = 172 },
    effect = "+35% Doctor training & skill gain per stack (max +175%)",
    flavor = "Accelerated skeleton lectures turn fresh Juniors into Consultants before lunch.",
  },
  {
    id = "hospital_prestige",
    name = "Hospital Prestige",
    category = "REP",
    accent = { red = 178, green = 142, blue = 54 },
    effect = "-25% rep loss cushion (max -75%) & +1 rep per cure (max +5)",
    flavor = "Glowing tabloid coverage softens bad press and makes every cured patient sing your praises.",
  },
  {
    id = "bulk_medical_supply",
    name = "Bulk Medical Supply",
    category = "ECON",
    accent = { red = 92, green = 136, blue = 152 },
    effect = "-20% staff hire, room build & object cost (max -45%)",
    flavor = "Fell off the back of a medical lorry? No questions asked, just tidy wholesale discounts.",
  },
}

M.PERK_BY_ID = {}
for _, perk in ipairs(M.PERKS) do
  M.PERK_BY_ID[perk.id] = perk
end

-- Wave spawn pressure multiplier: escalates smoothly each year, capped fairly at 2.05x
function M.getWaveSpawnMultiplier(wave)
  local w = math.max(1, tonumber(wave) or 1)
  return 1.0 + math.min(0.15 * (w - 1), 1.05)
end

-- Rush score multiplier by wave (capped cleanly at 5.0x)
function M.getWaveScoreMultiplier(wave)
  local w = math.max(1, tonumber(wave) or 1)
  return 1.0 + math.min(0.25 * (w - 1), 4.0)
end

-- Perk scaling helpers (clean caps for stacks x1..x5+)
function M.getTurboHandymanBonus(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  return math.min(1.50, 0.25 * n)
end

function M.getResearchGrantBonus(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  return math.min(1.50, 0.30 * n)
end

function M.getFatigueMultiplier(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  if n <= 0 then return 1.0 end
  return math.max(0.25, 0.75 ^ n)
end

function M.getVipInsuranceBonus(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  return math.min(0.75, 0.15 * n)
end

function M.getHeavyDutyBonus(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  return math.min(1.25, 0.25 * n)
end

function M.getFastTrackBonus(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  return math.min(1.75, 0.35 * n)
end

function M.getPrestigeCureBonus(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  return math.min(5, n)
end

function M.getPrestigeLossMultiplier(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  if n <= 0 then return 1.0 end
  return math.max(0.25, 0.75 ^ n)
end

function M.getBulkSupplyDiscount(stacks)
  local n = math.max(0, math.floor(tonumber(stacks) or 0))
  if n <= 0 then return 0 end
  return math.min(0.45, 1.0 - (0.80 ^ n))
end

-- Draw N distinct random perks from M.PERKS
function M.drawRandomPerks(count)
  local pool = {}
  for i = 1, #M.PERKS do
    pool[i] = M.PERKS[i]
  end
  local result = {}
  local n = math.min(count or 3, #pool)
  for _ = 1, n do
    local idx = math.random(1, #pool)
    result[#result + 1] = pool[idx]
    table.remove(pool, idx)
  end
  return result
end

-- Format integer with thousands commas (e.g. 12500 -> "12,500")
function M.formatNumber(n)
  local val = math.floor(tonumber(n) or 0)
  local neg = val < 0
  if neg then val = -val end
  local s = tostring(val)
  local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return neg and ("-" .. formatted) or formatted
end

return M
