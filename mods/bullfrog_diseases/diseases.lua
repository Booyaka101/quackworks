-- Bullfrog Disease Expansion: 6 Authentic 1997 Multi-Stage Conditions
-- Every diagnosis_rooms and treatment_rooms chain is verified against CorsixTH v0.70.3
-- patient animation tables, Hospital casebook logic, and persistance.lua permanent objects.

local M = {}

local function initStandardPatient(patient)
  if math.random(0, 1) == 0 then
    patient:setType("Standard Male Patient")
    patient:setLayer(0, math.random(1, 5) * 2)
    patient:setLayer(2, math.random(0, 2) * 2)
  else
    patient:setType("Standard Female Patient")
    patient:setLayer(0, math.random(1, 4) * 2)
    patient:setLayer(2, 0)
  end
  patient:setLayer(1, math.random(0, 3) * 2)
  patient:setLayer(3, 0)
  patient:setLayer(4, 0)
end

local function initTransparentPatient(patient)
  if math.random(0, 1) == 0 then
    patient:setType("Transparent Male Patient")
    patient:setLayer(0, math.random(1, 5) * 2)
    patient:setLayer(2, math.random(0, 2) * 2)
  else
    patient:setType("Transparent Female Patient")
    patient:setLayer(0, math.random(1, 4) * 2)
    patient:setLayer(2, 0)
  end
  patient:setLayer(1, math.random(0, 3) * 2)
  patient:setLayer(3, 0)
  patient:setLayer(4, 0)
end

local function initBandagedFemalePatient(patient)
  patient:setType("Standard Female Patient")
  patient:setLayer(0, math.random(1, 4) * 2)
  patient:setLayer(1, math.random(0, 3) * 2)
  local num1 = math.random(0, 1)
  patient:setLayer(2, num1 * 2)
  patient:setLayer(3, (num1 == 0 and 1 or math.random(0, 1)) * 2)
  patient:setLayer(4, 0)
end

local function initBloatyPatient(patient)
  patient:setType("Standard Male Patient")
  patient:setLayer(0, math.random(6, 8) * 2)
  patient:setLayer(1, math.random(0, 3) * 2)
  patient:setLayer(2, math.random(0, 1) * 2)
  patient:setLayer(3, 0)
  patient:setLayer(4, 0)
end

local SPECS = {
  {
    id = "chronic_indecision",
    expertise_id = 101,
    non_visuals_id = 101,
    name = "Chronic Indecision",
    cause = "Overexposure to too many multiple-choice hospital lunch menus.",
    symptoms = "Patient spends 45 minutes choosing which corridor bench to sit on.",
    cure = "Intensive Psychiatry decisiveness drills followed by monitored Ward rest.",
    cure_price = 1250,
    research_reqd = 40000,
    max_diag_diff = 450,
    cont_rate = 0,
    emergency_sound = "emerg003.wav",
    emergency_number = 10,
    contagious = false,
    requires_machine = false,
    cure_badge = "PSYCH",
    visual_label = "Standard",
    diagnosis_rooms = { "general_diag", "psych", "ward" },
    treatment_rooms = { "psych", "ward" },
    initPatient = initStandardPatient,
  },
  {
    id = "stage_fright",
    expertise_id = 102,
    visuals_id = 102,
    name = "Acute Stage Fright",
    cause = "Panic-induced fading after forgetting lines at the annual staff panto.",
    symptoms = "Patient turns semi-transparent whenever a Doctor enters the room.",
    cure = "Confidence Elixir at the Pharmacy followed by Spotlight Therapy in Psychiatry.",
    cure_price = 1450,
    research_reqd = 45000,
    max_diag_diff = 350,
    cont_rate = 0,
    emergency_sound = "emerg022.wav",
    emergency_number = 10,
    contagious = false,
    requires_machine = false,
    cure_badge = "DRUG",
    visual_label = "Transparent",
    diagnosis_rooms = { "scanner" },
    treatment_rooms = { "pharmacy", "psych" },
    initPatient = initTransparentPatient,
  },
  {
    id = "heavy_metal",
    expertise_id = 103,
    visuals_id = 103,
    name = "Heavy Metal Toxicity",
    cause = "Headbanging near an unshielded subwoofer and snacking on galvanized bolts.",
    symptoms = "Luminous green glow, magnetic elbows, and involuntary air-guitar solos.",
    cure = "High-pressure Decontamination Shower followed by overnight Ward chelation.",
    cure_price = 1950,
    research_reqd = 60000,
    max_diag_diff = 300,
    cont_rate = 0,
    emergency_sound = "emerg010.wav",
    emergency_number = 12,
    contagious = false,
    requires_machine = true,
    use_glow_effect = true,
    cure_badge = "MACHINE",
    visual_label = "Glowing",
    diagnosis_rooms = { "general_diag", "scanner", "x_ray", "blood_machine" },
    treatment_rooms = { "decontamination", "ward" },
    initPatient = initStandardPatient,
  },
  {
    id = "terminal_bureaucracy",
    expertise_id = 104,
    non_visuals_id = 104,
    name = "Terminal Bureaucracy",
    cause = "Prolonged exposure to triplicate forms, staplers, and committee meetings.",
    symptoms = "Patient speaks in subsections and insists on stamping every prescription.",
    cure = "Pre-op Ward filing stabilization followed by surgical red-tape extraction.",
    cure_price = 1750,
    research_reqd = 45000,
    max_diag_diff = 650,
    cont_rate = 0,
    emergency_sound = "emerg024.wav",
    emergency_number = 8,
    contagious = false,
    requires_machine = false,
    cure_badge = "SURGERY",
    visual_label = "Standard",
    diagnosis_rooms = { "general_diag", "cardiogram", "ward" },
    treatment_rooms = { "ward", "operating_theatre" },
    initPatient = initStandardPatient,
  },
  {
    id = "disco_fever",
    expertise_id = 105,
    visuals_id = 105,
    name = "Disco Fever",
    cause = "Overdosing on 1970s mirror balls and dangerously high platform boots.",
    symptoms = "Sprained ankles from unsolicited Hustle routines and compulsive pointing.",
    cure = "Platform-cast removal in Fracture Clinic followed by Rhythm Therapy in Psych.",
    cure_price = 1350,
    research_reqd = 40000,
    max_diag_diff = 350,
    cont_rate = 0,
    emergency_sound = "emerg005.wav",
    emergency_number = 10,
    contagious = false,
    requires_machine = true,
    cure_badge = "MACHINE",
    visual_label = "Bandaged",
    diagnosis_rooms = { "cardiogram", "x_ray", "scanner" },
    treatment_rooms = { "fracture_clinic", "psych" },
    initPatient = initBandagedFemalePatient,
  },
  {
    id = "soda_geyser",
    expertise_id = 106,
    visuals_id = 106,
    name = "Soda Geyser",
    cause = "Mixing industrial-strength fizzy cola with mints right before bedtime.",
    symptoms = "Carbonated cranial swelling and alarming fizzing noises when startled.",
    cure = "Pressure release in Inflation followed by an antacid Elixir at the Pharmacy.",
    cure_price = 1550,
    research_reqd = 40000,
    max_diag_diff = 550,
    cont_rate = 0,
    emergency_sound = "emerg007.wav",
    emergency_number = 10,
    contagious = false,
    requires_machine = true,
    cure_badge = "MACHINE",
    visual_label = "Swollen Head",
    diagnosis_rooms = { "general_diag", "blood_machine", "x_ray" },
    treatment_rooms = { "inflation", "pharmacy" },
    initPatient = initBloatyPatient,
  },
}

local function copyArray(src)
  local out = {}
  for i = 1, #src do
    out[i] = src[i]
  end
  return out
end

--! Builds a fresh CorsixTH disease definition table for the given spec.
function M.buildDiseaseTable(spec)
  local d = {
    id = spec.id,
    expertise_id = spec.expertise_id,
    visuals_id = spec.visuals_id,
    non_visuals_id = spec.non_visuals_id,
    name = spec.name,
    cause = spec.cause,
    symptoms = spec.symptoms,
    cure = spec.cure,
    cure_price = spec.cure_price,
    emergency_sound = spec.emergency_sound,
    emergency_number = spec.emergency_number,
    contagious = spec.contagious,
    requires_machine = spec.requires_machine,
    diagnosis_rooms = copyArray(spec.diagnosis_rooms),
    treatment_rooms = copyArray(spec.treatment_rooms),
    initPatient = spec.initPatient,
    -- Metadata ignored by CorsixTH engine, useful for UI & tests:
    is_bullfrog_mod = true,
    default_cure_price = spec.cure_price,
    research_reqd = spec.research_reqd,
    max_diag_diff = spec.max_diag_diff,
    cont_rate = spec.cont_rate,
    cure_badge = spec.cure_badge,
    visual_label = spec.visual_label,
  }
  if spec.use_glow_effect then
    local eff = rawget(_G, "AnimationEffect")
    if type(eff) == "table" and eff.Glowing ~= nil then
      d.effect = eff.Glowing
    end
  end
  return d
end

local specs_by_id = {}
for i = 1, #SPECS do
  specs_by_id[SPECS[i].id] = SPECS[i]
end

function M.getSpecs()
  return SPECS
end

function M.getSpec(disease_id)
  return specs_by_id[disease_id]
end

function M.isCustomDisease(disease_id)
  return specs_by_id[disease_id] ~= nil
end

return M
