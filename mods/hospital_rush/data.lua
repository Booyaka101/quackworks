-- Hospital Rush: Mutators, Perks, Wave Scaling & Formatting Definitions
-- Strictly local module (strict.lua & persistance.lua compliant).

local M = {}

-- 6 distinct quarterly mutators with genuine gameplay effects
M.MUTATORS = {
  {
    id = "flu_surge",
    name = "Flu Surge",
    short_tag = "FLU SURGE",
    accent = { red = 78, green = 148, blue = 98 },
    summary = "+50% patient arrivals, +25% bonus cure payouts!",
    details = "A seasonal outbreak floods reception. Keep queues moving to cash in on hazard cure bonuses.",
    adviser_msg = "Hospital Rush Mutator: FLU SURGE! Patient arrivals +50%, cure payouts +25% this quarter!",
  },
  {
    id = "heatwave",
    name = "Heatwave",
    short_tag = "HEATWAVE",
    accent = { red = 196, green = 98, blue = 58 },
    summary = "Faster heating & thirst buildup, +20% drinks machine revenue!",
    details = "Temperatures soar across the hospital. Dial back radiators and stock up on drinks machines!",
    adviser_msg = "Hospital Rush Mutator: HEATWAVE! Patients get hot & thirsty faster, but drinks machines pay +20%!",
  },
  {
    id = "power_surge",
    name = "Power Surge",
    short_tag = "POWER SURGE",
    accent = { red = 186, green = 144, blue = 46 },
    summary = "Machines wear 50% faster, +$1,500 stipend & faster repairs!",
    details = "Unstable grid voltage strains equipment. Emergency grant awarded; handymen repair faster with +$100 bonus!",
    adviser_msg = "Hospital Rush Mutator: POWER SURGE! +$1,500 maintenance grant! Machines wear faster, repairs are faster + $100 bonus!",
  },
  {
    id = "insurance_boom",
    name = "Insurance Boom",
    short_tag = "INSURANCE BOOM",
    accent = { red = 62, green = 128, blue = 182 },
    summary = "+35% treatment & cure payouts, stricter death reputation penalty!",
    details = "Insurers pay generous premiums, but malpractice scrutiny hits your reputation harder on fatalities.",
    adviser_msg = "Hospital Rush Mutator: INSURANCE BOOM! Treatment income +35%, but patient deaths hit reputation much harder!",
  },
  {
    id = "vip_audit",
    name = "VIP Audit Season",
    short_tag = "VIP AUDIT",
    accent = { red = 146, green = 88, blue = 178 },
    summary = "Bonus VIP inspection scheduled with 2x cash reward for high ratings!",
    details = "Clean the corridors and rest your staff: a bonus VIP will visit this quarter offering double cash!",
    adviser_msg = "Hospital Rush Mutator: VIP AUDIT SEASON! A bonus VIP inspection is scheduled with 2x cash rewards!",
  },
  {
    id = "research_breakthrough",
    name = "Research Breakthrough",
    short_tag = "BREAKTHROUGH",
    accent = { red = 58, green = 158, blue = 166 },
    summary = "+60% research speed across all categories for the quarter!",
    details = "Your research lab is inspired! Staff your Research Department to unlock rooms & upgrades rapidly.",
    adviser_msg = "Hospital Rush Mutator: RESEARCH BREAKTHROUGH! Research speed boosted by +60% all quarter!",
  },
}

M.MUTATOR_BY_ID = {}
for _, mut in ipairs(M.MUTATORS) do
  M.MUTATOR_BY_ID[mut.id] = mut
end

-- 8 stackable perks for the 3-choice Perk Draft dialog (all caps enforced in engine.lua)
M.PERKS = {
  {
    id = "turbo_handymen",
    name = "Turbo Handymen",
    category = "OPS",
    accent = { red = 188, green = 122, blue = 52 },
    effect = "+25% faster repair, watering & cleaning (max +150%) + fast stride",
    flavor = "Caffeinated toolbelts keep machines humming and floors spotless.",
  },
  {
    id = "research_grant",
    name = "Research Grant",
    category = "LAB",
    accent = { red = 56, green = 148, blue = 158 },
    effect = "+30% research points generated per stack (max +150%)",
    flavor = "Federal innovation funding accelerates every discovery and upgrade.",
  },
  {
    id = "ergonomic_chairs",
    name = "Ergonomic Chairs",
    category = "STAFF",
    accent = { red = 84, green = 148, blue = 96 },
    effect = "-25% staff fatigue buildup per stack (max -75%)",
    flavor = "Lumbar support keeps doctors, nurses & handymen fresh far longer.",
  },
  {
    id = "vip_insurance_deals",
    name = "VIP Insurance Deals",
    category = "CASH",
    accent = { red = 72, green = 122, blue = 188 },
    effect = "+15% treatment & cure income per stack (max +75%)",
    flavor = "Negotiated platinum tiers boost every patient payout.",
  },
  {
    id = "heavy_duty_machinery",
    name = "Heavy-Duty Machinery",
    category = "TECH",
    accent = { red = 154, green = 104, blue = 68 },
    effect = "+25% starting strength on new & replaced machines (max +125%)",
    flavor = "Reinforced casings withstand intense rush-wave patient loads.",
  },
  {
    id = "fast_track_residency",
    name = "Fast-Track Residency",
    category = "TRAIN",
    accent = { red = 138, green = 92, blue = 172 },
    effect = "+35% doctor training speed per stack (max +175%)",
    flavor = "Intensive clinical rounds turn juniors into specialists fast.",
  },
  {
    id = "hospital_prestige",
    name = "Hospital Prestige",
    category = "REP",
    accent = { red = 178, green = 142, blue = 54 },
    effect = "-25% reputation loss cushion (max -75%) & +1 bonus rep per cure (max +5)",
    flavor = "Glowing press coverage softens setbacks and rewards every cure.",
  },
  {
    id = "bulk_medical_supply",
    name = "Bulk Medical Supply",
    category = "ECON",
    accent = { red = 92, green = 136, blue = 152 },
    effect = "-20% staff hiring, room building & equipment cost (max -45%)",
    flavor = "Wholesale contracts slash expansion and recruitment expenses.",
  },
}

M.PERK_BY_ID = {}
for _, perk in ipairs(M.PERKS) do
  M.PERK_BY_ID[perk.id] = perk
end

-- Wave spawn pressure multiplier: escalates smoothly each year, capped fairly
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
