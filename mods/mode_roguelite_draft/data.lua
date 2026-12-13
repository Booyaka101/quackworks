-- Roguelite Draft Climb: Static Definitions for Packs, Relics, Fallback Grants & Helpers
-- Pure Font01V-safe ASCII, strict.lua safe, zero game state.

local M = {}

M.CORE_STARTER_ROOMS = {
  gp = true,
  staff_room = true,
  toilets = true,
}

M.CORE_STARTER_ORDER = { "gp", "staff_room", "toilets" }

M.STAGE_BASE_GOAL = 10
M.STAGE_STEP = 5
M.TIMER_DRAFT_DAYS = 35

M.ROOM_SHORT_NAMES = {
  gp = "GP Office",
  staff_room = "Staff Room",
  toilets = "Toilets",
  psych = "Psych",
  pharmacy = "Pharmacy",
  ward = "Ward",
  x_ray = "X-Ray",
  operating_theatre = "Op Theatre",
  inflation = "Inflation",
  hair_restoration = "Hair Clinic",
  slack_tongue = "Slack Tongue",
  general_diag = "Gen Diag",
  cardiogram = "Cardio",
  blood_machine = "Blood Mach",
  scanner = "Scanner",
  research = "Research",
  decontamination = "Decon",
  fracture_clinic = "Fracture",
  ultrascan = "Ultrascan",
  jelly_vat = "Jelly Vat",
  electrolysis = "Electrolysis",
  training = "Training",
  dna_fixer = "DNA Fixer",
}

-- 8 Distinct Department Packs
M.PACKS = {
  {
    id = "psych_counselling",
    name = "Psych & Counselling",
    category = "PACK",
    rooms = { "psych" },
    cash_bonus = 1500,
    enables_standalone_cures = true,
    summary = "Unlocks Psychiatry + Psych diseases + $1,500",
    flavor = "Opens the couch for shrinks, Elvis fans, and odd delusions.",
    accent = { red = 134, green = 88, blue = 172 },
  },
  {
    id = "pharmacy_ward",
    name = "Pharmacy & Ward Wing",
    category = "PACK",
    rooms = { "pharmacy", "ward" },
    cash_bonus = 0,
    enables_standalone_cures = true,
    summary = "Unlocks Pharmacy + Ward + Drug & Ward diseases",
    flavor = "Core dispensary and inpatient beds for high-volume care.",
    accent = { red = 58, green = 138, blue = 110 },
  },
  {
    id = "surgical_suite",
    name = "Surgical Suite",
    category = "PACK",
    rooms = { "x_ray", "operating_theatre" },
    cash_bonus = 0,
    enables_standalone_cures = false, -- Needs Ward for surgical patients
    summary = "Unlocks X-Ray + Operating Theatre + Surgeries",
    flavor = "High-stakes surgical theater (pairs with Ward for ops).",
    accent = { red = 166, green = 74, blue = 82 },
  },
  {
    id = "bizarre_clinics",
    name = "Bizarre Clinics",
    category = "PACK",
    rooms = { "inflation", "hair_restoration", "slack_tongue" },
    cash_bonus = 0,
    enables_standalone_cures = true,
    summary = "Unlocks Inflation, Hair Restorer & Slack Tongue",
    flavor = "Classic 1997 contraptions for outrageous head ailments.",
    accent = { red = 172, green = 114, blue = 48 },
  },
  {
    id = "diagnostics_cardio",
    name = "Diagnostics & Cardio",
    category = "PACK",
    rooms = { "general_diag", "cardiogram", "blood_machine" },
    cash_bonus = 0,
    enables_standalone_cures = false,
    summary = "Unlocks General Diag, Cardiogram & Blood Machine",
    flavor = "Rapid precision diagnostics to prevent misdiagnoses.",
    accent = { red = 66, green = 118, blue = 172 },
  },
  {
    id = "radiation_labs",
    name = "Radiation & Labs",
    category = "PACK",
    rooms = { "scanner", "research", "decontamination" },
    cash_bonus = 2000,
    enables_standalone_cures = false, -- Decon cures serious_radiation when on level
    summary = "Unlocks Scanner, Research & Decon + $2,000",
    flavor = "Lab breakthroughs, Scanner tech, and radiation washdowns.",
    accent = { red = 84, green = 148, blue = 64 },
  },
  {
    id = "fracture_casts",
    name = "Fracture & Casts",
    category = "PACK",
    rooms = { "fracture_clinic", "ultrascan", "jelly_vat" },
    cash_bonus = 0,
    enables_standalone_cures = true,
    summary = "Unlocks Fracture Clinic, Ultrascan & Jelly Vat",
    flavor = "Heavy-duty orthopedic saws, sound scans, and jelly vats.",
    accent = { red = 148, green = 94, blue = 136 },
  },
  {
    id = "land_expansion",
    name = "Land Expansion Grant",
    category = "LAND",
    rooms = {},
    is_land_grant = true,
    cash_bonus = 4500,
    enables_standalone_cures = false,
    summary = "Unlocks next unowned map plot FREE + $4,500 cash",
    flavor = "County council deeds you an adjacent plot and build funds.",
    accent = { red = 152, green = 128, blue = 52 },
  },
}

M.PACK_BY_ID = {}
for _, p in ipairs(M.PACKS) do
  M.PACK_BY_ID[p.id] = p
end

-- 8 Game-Changing Roguelite Relics
M.RELICS = {
  {
    id = "titanium_parts",
    name = "Titanium Parts",
    short_name = "Titanium",
    category = "RELIC",
    effect = "+50% starting strength on all newly built or replaced machines",
    flavor = "Reinforced alloys cut maintenance breakdowns dramatically.",
    accent = { red = 92, green = 138, blue = 172 },
  },
  {
    id = "overclocked_gp",
    name = "Overclocked GP",
    short_name = "Overclock GP",
    category = "RELIC",
    effect = "+40% GP consultation speed & GP staff efficiency",
    flavor = "Streamlined intake desks turn GP queues into express lanes.",
    accent = { red = 62, green = 152, blue = 112 },
  },
  {
    id = "tax_haven",
    name = "Tax Haven",
    short_name = "Tax Haven",
    category = "RELIC",
    effect = "-35% monthly staff wages across your hospital",
    flavor = "Creative Cayman payroll shelters trim every paycheck.",
    accent = { red = 152, green = 124, blue = 48 },
  },
  {
    id = "patient_magnet",
    name = "Patient Magnet",
    short_name = "Magnet",
    category = "RELIC",
    effect = "+35% patient arrivals & +15% cure cash payout",
    flavor = "Bus-stop billboards and premium billing flood your wards.",
    accent = { red = 172, green = 98, blue = 54 },
  },
  {
    id = "vip_red_carpet",
    name = "VIP Red Carpet",
    short_name = "VIP Carpet",
    category = "RELIC",
    effect = "+80 Reputation now & 2x VIP cash rewards",
    flavor = "Champagne greeters ensure visiting dignitaries pay double.",
    accent = { red = 168, green = 72, blue = 112 },
  },
  {
    id = "gov_grant",
    name = "Zero-Interest Gov Grant",
    short_name = "Gov Grant",
    category = "RELIC",
    effect = "+$2,500 emergency grant paid automatically every 30 days",
    flavor = "No-strings Treasury wire drops reliably into your ledger.",
    accent = { red = 68, green = 148, blue = 78 },
  },
  {
    id = "instant_blueprints",
    name = "Instant Blueprints",
    short_name = "Blueprints",
    category = "RELIC",
    effect = "-25% room build & object purchase costs",
    flavor = "Prefab modular walls and wholesale gear slash build prices.",
    accent = { red = 112, green = 96, blue = 176 },
  },
  {
    id = "miracle_ward",
    name = "Miracle Ward",
    short_name = "Miracle Ward",
    category = "RELIC",
    effect = "+20% cure effectiveness across all discovered diseases",
    flavor = "Next-gen recovery protocols rescue borderline treatments.",
    accent = { red = 146, green = 78, blue = 166 },
  },
}

M.RELIC_BY_ID = {}
for _, r in ipairs(M.RELICS) do
  M.RELIC_BY_ID[r.id] = r
end

-- Repeatable fallback grants once all eligible Department Packs and/or Relics are unlocked
M.GRANTS = {
  {
    id = "grant_treasury",
    name = "Ministry Endowment",
    category = "GRANT",
    effect = "+$3,500 cash & +25 Reputation immediately",
    flavor = "Surplus Ministry funding rewards an expanding hospital.",
    accent = { red = 152, green = 128, blue = 52 },
  },
  {
    id = "grant_machinery",
    name = "Precision Calibration",
    category = "GRANT",
    effect = "+20% strength on all active machines + $1,000 cash",
    flavor = "Field engineers tune every machine in your clinic.",
    accent = { red = 84, green = 136, blue = 168 },
  },
  {
    id = "grant_formula",
    name = "Breakthrough Subsidy",
    category = "GRANT",
    effect = "+10% cure effectiveness on discovered diseases + $1,500",
    flavor = "Clinical trials boost treatment reliability across the board.",
    accent = { red = 126, green = 88, blue = 168 },
  },
}

M.GRANT_BY_ID = {}
for _, g in ipairs(M.GRANTS) do
  M.GRANT_BY_ID[g.id] = g
end

function M.getStageGoal(stage)
  local st = math.max(1, math.floor(tonumber(stage) or 1))
  return M.STAGE_BASE_GOAL + (st - 1) * M.STAGE_STEP
end

function M.formatNumber(n)
  local num = math.floor(tonumber(n) or 0)
  local sign = ""
  if num < 0 then
    sign = "-"
    num = -num
  end
  local s = tostring(num)
  local formatted = s
  while true do
    local next_s, k = formatted:gsub("^(%d+)(%d%d%d)", "%1,%2")
    formatted = next_s
    if k == 0 then break end
  end
  return sign .. formatted
end

function M.getRoomShortName(room_id)
  return M.ROOM_SHORT_NAMES[room_id] or tostring(room_id)
end

return M
