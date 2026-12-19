-- Living Staff: Entrypoint, Class-Authentic Trait Hooks, Dialog Docking & Lifecycle
-- Flagship Mod 4 for QuackWorks (CorsixTH v0.70.3, Lua 5.5)
-- 100% strict.lua, persistance.lua, Map Editor, and Font01V safe.

local Traits = ModLoader.requireModFile("living_staff", "traits.lua")
local Career = ModLoader.requireModFile("living_staff", "career.lua")
local Chemistry = ModLoader.requireModFile("living_staff", "chemistry.lua")
local TraitCard = ModLoader.requireModFile("living_staff", "ui_trait_card.lua")
local UIStaffHallOfFame = ModLoader.requireModFile("living_staff", "ui_hall_of_fame.lua")

local MOD_ID = Traits.MOD_ID

-- Transient hook context & weak-keyed caches (module-local, never stored on game objects)
local active_training_mult = 1.0
local active_diag_mult = 1.0
local active_machine_room = nil
local active_researcher = nil
local active_reception_desk = nil

local silver_tongue_vips = setmetatable({}, { __mode = "k" })
local warm_welcomed_patients = setmetatable({}, { __mode = "k" })

--------------------------------------------------------------------------------
-- Hall of Fame Opener & Toggle
--------------------------------------------------------------------------------

local function openOrToggleHallOfFame(ui, force_open)
  if not ui then
    local app = rawget(_G, "TheApp")
    ui = app and app.ui
  end
  if not ui or not ui.hospital then
    return false
  end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then
    return false
  end

  local existing = ui.getWindow and ui:getWindow(UIStaffHallOfFame)
  if existing and not existing.closed then
    if force_open then
      existing:refresh(false)
      return true
    end
    existing:close()
    return true
  end

  ModLoader.openWindow(ui, UIStaffHallOfFame(ui, "hall_of_fame"))
  return true
end

TraitCard.setOpenHallOfFameHandler(function(ui)
  openOrToggleHallOfFame(ui, true)
end)

--------------------------------------------------------------------------------
-- Helpers for Trait Checks on Patients, Rooms & Desks
--------------------------------------------------------------------------------

local function isPlayerHospital(hosp)
  if not hosp then return false end
  if type(hosp.isPlayerHospital) == "function" then
    return hosp:isPlayerHospital() == true
  end
  return true
end

local function isInGameplay(obj)
  local app = rawget(_G, "TheApp")
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(app and app.ui) then
    return false
  end
  if obj and obj.hospital then
    return isPlayerHospital(obj.hospital)
  end
  return true
end

local function isFinitePos(n)
  return type(n) == "number" and n == n and n > 0 and n < math.huge
end

local function roomHasProtege(room)
  local list = Traits.getRoomStaffList(room)
  for i = 1, #list do
    if Career.isProtege(list[i]) then
      return true
    end
  end
  return false
end

-- Checks if a patient is currently in a room or room queue staffed by Bedside Manner (Doctor/Nurse).
local function isPatientNearBedsideManner(patient)
  if not patient then return false end

  local room = patient.getRoom and patient:getRoom() or patient.in_room
  if room and Traits.roomHasTrait(room, "bedside_manner") then
    return true
  end

  if type(patient.action_queue) == "table" then
    for i = 1, #patient.action_queue do
      local act = patient.action_queue[i]
      if act and act.name == "queue" and act.queue then
        local q = act.queue
        local world = patient.world
        if world and type(world.rooms) == "table" then
          for _, r in pairs(world.rooms) do
            if r and r.door and r.door.queue == q then
              return Traits.roomHasTrait(r, "bedside_manner")
            end
          end
        end
      end
    end
  end

  local next_room = patient.next_room_to_visit
  if type(next_room) == "table" and Traits.roomHasTrait(next_room, "bedside_manner") then
    return true
  end

  return false
end

-- Checks if a patient is waiting at a ReceptionDesk staffed by Warm Welcome.
local function isPatientAtWarmWelcomeDesk(patient)
  if not patient or type(patient.action_queue) ~= "table" then
    return false
  end
  local hosp = patient.hospital
  if not hosp or type(hosp.reception_desks) ~= "table" then
    return false
  end
  for i = 1, #patient.action_queue do
    local act = patient.action_queue[i]
    if act and act.name == "queue" and act.queue then
      local q = act.queue
      for desk, _ in pairs(hosp.reception_desks) do
        if type(desk) == "table" and desk.queue == q and desk.receptionist then
          return Traits.hasTrait(desk.receptionist, "warm_welcome")
        end
      end
    end
  end
  return false
end

--------------------------------------------------------------------------------
-- 1. StaffProfile Hooks (Traits, Drawback -15% Starting Wage, Thrifty Rise Amount)
--------------------------------------------------------------------------------

local StaffProfile = rawget(_G, "StaffProfile")
if StaffProfile then
  if type(StaffProfile.randomiseOrganical) == "function" then
    ModLoader.wrapMethod(StaffProfile, "randomiseOrganical", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      Career.ensureProfileTraitsCached(self)
      Traits.applyDrawbackWageDiscount(self)
      return r1, r2
    end, MOD_ID)
  end

  if type(StaffProfile.getFairWage) == "function" then
    ModLoader.wrapMethod(StaffProfile, "getFairWage", function(orig, self, ...)
      local wage = orig(self, ...)
      if isFinitePos(wage) then
        local name_str = Traits.unwrapStr(self.name, "")
        if name_str ~= "" and name_str ~= "Initialised" and Traits.hasWageDiscountTrait(self) then
          wage = math.max(1, math.floor(wage * 0.85))
        end
      end
      return wage
    end, MOD_ID)
  end

  if type(StaffProfile.getRiseAmount) == "function" then
    ModLoader.wrapMethod(StaffProfile, "getRiseAmount", function(orig, self, ...)
      local rise = orig(self, ...)
      if type(rise) == "number" and rise > 1 and Traits.hasTrait(self, "thrifty") then
        rise = math.max(1, math.floor(rise * 0.65))
      end
      return rise
    end, MOD_ID)
  end
end

--------------------------------------------------------------------------------
-- 2. Staff Hooks (Brisk Stride, Caffeine Fiend, Tea Breaker, Thrifty, Fire/Die)
--------------------------------------------------------------------------------

local Staff = rawget(_G, "Staff")
if Staff then
  -- Brisk Stride (+20% walk speed) & Caffeine Fiend Drinks Machine Synergy speed lift
  if type(Staff.updateSpeed) == "function" then
    ModLoader.wrapMethod(Staff, "updateSpeed", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if isInGameplay(self) then
        local speed_boost = Traits.hasTrait(self, "brisk_stride")
        if not speed_boost and Traits.hasTrait(self, "caffeine_fiend") then
          local day_stamp = Career.getCurrentDayStamp(self.world or (self.hospital and self.hospital.world))
          speed_boost = Chemistry.hasDrinksMachineSynergy(self, day_stamp)
        end
        if speed_boost then
          local room = self.getRoom and self:getRoom() or nil
          local is_training_doc = room and room.room_info and room.room_info.id == "training"
            and self.fulfillsCriterion and self:fulfillsCriterion("Doctor")
          local crack_up = self.isCrackUpTired and self:isCrackUpTired()
          if not is_training_doc and not crack_up then
            if self.speed == "slow" then
              self.speed = "normal"
              self.slow_animation = false
            elseif self.speed == "normal" then
              self.speed = "fast"
              self.slow_animation = false
            end
          end
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Caffeine Fiend (-25% fatigue) & Tea Breaker (+20% fatigue, Handyman drawback)
  if type(Staff.tire) == "function" then
    ModLoader.wrapMethod(Staff, "tire", function(orig, self, amount, ...)
      if isFinitePos(amount) and isInGameplay(self) then
        if Traits.hasTrait(self, "caffeine_fiend") then
          amount = amount * 0.75
        elseif Traits.hasTrait(self, "tea_breaker") then
          amount = amount * 1.20
        end
      end
      return orig(self, amount, ...)
    end, MOD_ID)
  end

  -- Thrifty (All classes): -35% pay-rise demand chance
  if type(Staff.requestRaise) == "function" then
    ModLoader.wrapMethod(Staff, "requestRaise", function(orig, self, ...)
      if isInGameplay(self) and Traits.hasTrait(self, "thrifty") then
        if math.random() < 0.35 then
          self.timer_until_raise = nil
          return
        end
      end
      return orig(self, ...)
    end, MOD_ID)
  end

  if type(Staff.fire) == "function" then
    ModLoader.wrapMethod(Staff, "fire", function(orig, self, ...)
      local was_fired = self.fired
      local r1, r2 = orig(self, ...)
      if not was_fired and self.fired and isInGameplay(self) then
        Career.markFired(self)
      end
      return r1, r2
    end, MOD_ID)
  end

  if type(Staff.die) == "function" then
    ModLoader.wrapMethod(Staff, "die", function(orig, self, ...)
      local was_dead = self.dead
      local r1, r2 = orig(self, ...)
      if not was_dead and self.dead and isInGameplay(self) then
        Career.markFired(self)
      end
      return r1, r2
    end, MOD_ID)
  end
end

-- Thrifty smaller raise asks (-35%)
local PlayerHospital = rawget(_G, "PlayerHospital")
if PlayerHospital and type(PlayerHospital.makeRaiseRequest) == "function" then
  ModLoader.wrapMethod(PlayerHospital, "makeRaiseRequest", function(orig, self, amount, staff, ...)
    if type(amount) == "number" and amount > 1 and staff and Traits.hasTrait(staff, "thrifty") then
      amount = math.max(1, math.floor(amount * 0.65))
    end
    return orig(self, amount, staff, ...)
  end, MOD_ID)
end

--------------------------------------------------------------------------------
-- 3. Doctor Hooks (Born Academic +25% Learn / +35% Teach, Eureka Mind +25% Research)
--------------------------------------------------------------------------------

local Doctor = rawget(_G, "Doctor")
if Doctor then
  if type(Doctor.trainSkills) == "function" then
    ModLoader.wrapMethod(Doctor, "trainSkills", function(orig, self, consultant, room_factor, student_count, ...)
      local prev = active_training_mult
      local mult = 1.0
      if isInGameplay(self) then
        if consultant and Traits.hasTrait(consultant, "born_academic") then
          mult = mult * 1.35
        end
        if Traits.hasTrait(self, "born_academic") then
          mult = mult * 1.25
        end
      end
      if consultant and isInGameplay(self) then
        Career.recordMentorship(self, consultant)
      end
      active_training_mult = mult
      local ok, r1, r2 = pcall(orig, self, consultant, room_factor, student_count, ...)
      active_training_mult = prev
      if not ok then
        error(r1, 0)
      end
      if consultant and isInGameplay(self) then
        Career.recordTraineeSession(consultant)
      end
      return r1, r2
    end, MOD_ID)
  end

  if type(Doctor.updateSkill) == "function" then
    ModLoader.wrapMethod(Doctor, "updateSkill", function(orig, self, trait, amount, ...)
      if active_training_mult > 1.0 and isFinitePos(amount) then
        amount = amount * active_training_mult
      end
      local was_junior = self.profile and self.profile.is_junior
      local was_consultant = self.profile and self.profile.is_consultant
      local r1, r2 = orig(self, trait, amount, ...)
      if trait == "skill" and self.profile and isInGameplay(self) then
        if was_junior and not self.profile.is_junior then
          Career.notifyProtegePromotion(self, "Doctor")
        elseif not was_consultant and self.profile.is_consultant then
          Career.notifyProtegePromotion(self, "Consultant")
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Track active researching doctor for Eureka Mind (+25% research points)
  if type(Doctor.tickDay) == "function" then
    ModLoader.wrapMethod(Doctor, "tickDay", function(orig, self, ...)
      local prev = active_researcher
      local researching = self.isResearching and self:isResearching()
      if researching and isInGameplay(self) then
        active_researcher = self
      end
      local ok, r1, r2 = pcall(orig, self, ...)
      active_researcher = prev
      if not ok then
        error(r1, 0)
      end
      return r1, r2
    end, MOD_ID)
  end
end

local ResearchDepartment = rawget(_G, "ResearchDepartment")
if ResearchDepartment and type(ResearchDepartment.addResearchPoints) == "function" then
  ModLoader.wrapMethod(ResearchDepartment, "addResearchPoints", function(orig, self, points, ...)
    if isFinitePos(points) and self.hospital and isPlayerHospital(self.hospital) then
      if active_researcher then
        if Traits.hasTrait(active_researcher, "eureka_mind") then
          points = math.ceil(points * 1.25)
        end
        Career.recordResearchPoints(active_researcher, points)
      elseif type(self.hospital.staff) == "table" then
        -- Desk/computer/analyser points inside ResearchRoom: check active researchers in room
        local res_docs = {}
        local eureka_n = 0
        for i = 1, #self.hospital.staff do
          local s = self.hospital.staff[i]
          if s and not s.fired and not s.dead and s.isResearching and s:isResearching() then
            res_docs[#res_docs + 1] = s
            if Traits.hasTrait(s, "eureka_mind") then
              eureka_n = eureka_n + 1
            end
          end
        end
        if #res_docs > 0 then
          if eureka_n > 0 then
            points = math.ceil(points * (1.0 + 0.25 * (eureka_n / #res_docs)))
          end
          local share = math.floor(points / #res_docs)
          if share > 0 then
            for i = 1, #res_docs do
              Career.recordResearchPoints(res_docs[i], share)
            end
          end
        end
      end
    end
    return orig(self, points, ...)
  end, MOD_ID)
end

--------------------------------------------------------------------------------
-- 4. Nurse & Patient & Room Hooks
--    (Sharp Diagnostician, Steady Hands, Angel of Mercy, Swift Dispenser, Fussy Care, Bedside Manner)
--------------------------------------------------------------------------------

local WardRoom = rawget(_G, "WardRoom")
if WardRoom and type(WardRoom.updateHealingAmount) == "function" then
  ModLoader.wrapMethod(WardRoom, "updateHealingAmount", function(orig, self, ...)
    local r1, r2 = orig(self, ...)
    if isInGameplay(self) and isFinitePos(self.healing_amount) then
      local nurses = Traits.getRoomStaffList(self)
      if #nurses > 0 then
        local mult_sum = 0
        for i = 1, #nurses do
          local m = 1.0
          if Traits.hasTrait(nurses[i], "swift_dispenser") then
            m = 1.25
          elseif Traits.hasTrait(nurses[i], "fussy_care") then
            m = 0.85
          end
          mult_sum = mult_sum + m
        end
        self.healing_amount = self.healing_amount * (mult_sum / #nurses)
      end
    end
    return r1, r2
  end, MOD_ID)
end

local Patient = rawget(_G, "Patient")
if Patient then
  -- Steady Hands (Doctor), Angel of Mercy (Nurse) & Mentor Protege (+15% additive cure confidence)
  if type(Patient.isTreatmentEffective) == "function" then
    ModLoader.wrapMethod(Patient, "isTreatmentEffective", function(orig, self, ...)
      local effective = orig(self, ...)
      if effective then
        return true
      end
      if not isInGameplay(self) then
        return false
      end
      local room = self.getRoom and self:getRoom() or nil
      if room then
        local has_trait = Traits.roomHasTrait(room, "steady_hands") or Traits.roomHasTrait(room, "angel_of_mercy")
        local has_protege = roomHasProtege(room)
        local bonus = (has_trait and 15.0 or 0.0) + (has_protege and 15.0 or 0.0)
        if bonus > 0 then
          local base_chance = 0
          if self.hospital and self.hospital.disease_casebook and self.disease then
            local entry = self.hospital.disease_casebook[self.disease.id]
            if entry and entry.cure_effectiveness then
              base_chance = entry.cure_effectiveness * (self.diagnosis_progress or 1)
              if room.getStaffServiceQuality then
                local min_impact = 20
                local service_base = math.max(100 - base_chance, min_impact)
                local service_factor = (room:getStaffServiceQuality() - 0.5) * 0.2
                base_chance = base_chance + service_base * service_factor
              end
            end
          end
          base_chance = math.max(0, math.min(99, base_chance))
          local rescue_prob = math.min(1.0, bonus / math.max(1.0, 100.0 - base_chance))
          if math.random() < rescue_prob then
            return true
          end
        end
      end
      return false
    end, MOD_ID)
  end

  -- Track career cures on Patient:treatDisease + Bedside Dream Team happiness lift
  if type(Patient.treatDisease) == "function" then
    ModLoader.wrapMethod(Patient, "treatDisease", function(orig, self, ...)
      local room = self.getRoom and self:getRoom() or nil
      local staff_list = Traits.getRoomStaffList(room)
      local was_cured = self.cured == true
      local r1, r2 = orig(self, ...)
      if not was_cured and self.cured and isInGameplay(self) then
        for i = 1, #staff_list do
          Career.recordCure(staff_list[i])
        end
        if Chemistry.isBedsideDreamTeamActive(self.hospital) and type(self.changeAttribute) == "function" then
          self:changeAttribute("happiness", 0.08)
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Sharp Diagnostician (+20%) & Mentor Protege (+15%) diagnosis certainty + career diagnosis tracking
  if type(Patient.completeDiagnosticStep) == "function" then
    ModLoader.wrapMethod(Patient, "completeDiagnosticStep", function(orig, self, room, ...)
      local prev = active_diag_mult
      local mult = 1.0
      if room and isInGameplay(self) then
        if Traits.roomHasTrait(room, "sharp_diagnostician") then
          mult = mult * 1.20
        end
        if roomHasProtege(room) then
          mult = mult * 1.15
        end
      end
      active_diag_mult = mult
      local ok, r1, r2 = pcall(orig, self, room, ...)
      active_diag_mult = prev
      if not ok then
        error(r1, 0)
      end
      if room and isInGameplay(self) then
        local staff_list = Traits.getRoomStaffList(room)
        for i = 1, #staff_list do
          Career.recordDiagnosis(staff_list[i])
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  if type(Patient.modifyDiagnosisProgress) == "function" then
    ModLoader.wrapMethod(Patient, "modifyDiagnosisProgress", function(orig, self, inc, ...)
      if active_diag_mult > 1.0 and isFinitePos(inc) then
        inc = inc * active_diag_mult
      end
      return orig(self, inc, ...)
    end, MOD_ID)
  end

  -- Silver Tongue (Receptionist): +15% GP price tolerance at Reception Desk
  if type(Patient.agreesToPay) == "function" then
    ModLoader.wrapMethod(Patient, "agreesToPay", function(orig, self, disease_id, ...)
      local agrees = orig(self, disease_id, ...)
      if agrees then
        return true
      end
      if disease_id == "diag_gp" and active_reception_desk
          and active_reception_desk.receptionist and isInGameplay(self)
          and Traits.hasTrait(active_reception_desk.receptionist, "silver_tongue") then
        local hosp = self.hospital
        local casebook = hosp and hosp.disease_casebook and hosp.disease_casebook[disease_id]
        local price_mult = casebook and tonumber(casebook.price) or 1.0
        local overprice = math.max(0, price_mult - 1.0)
        local rescued = false
        if overprice <= 0.15 then
          rescued = true
        else
          local orig_p = math.exp(-4.0 * overprice)
          local new_p = math.exp(-4.0 * (overprice - 0.15))
          local cond_p = math.min(1.0, math.max(0.0, (new_p - orig_p) / math.max(0.0001, 1.0 - orig_p)))
          if math.random() < cond_p then
            rescued = true
          end
        end
        if rescued then
          if hosp and type(hosp.getTreatmentPrice) == "function" then
            self.pay_amount = hosp:getTreatmentPrice(disease_id)
          end
          return true
        end
      end
      return false
    end, MOD_ID)
  end

  -- Bedside Manner (Doctor/Nurse) & Warm Welcome (Receptionist): calmer waiting impatience
  if type(Patient._dailyWaitChecks) == "function" then
    ModLoader.wrapMethod(Patient, "_dailyWaitChecks", function(orig, self, ...)
      if isInGameplay(self) and self.waiting and self.waiting > 1 and not self.going_home then
        if isPatientNearBedsideManner(self) and math.random() < 0.40 then
          return
        end
        if isPatientAtWarmWelcomeDesk(self) and math.random() < 0.45 then
          return
        end
        local warm_rem = warm_welcomed_patients[self]
        if warm_rem and warm_rem > 0 and math.random() < 0.25 then
          warm_welcomed_patients[self] = warm_rem - 1
          return
        end
      end
      return orig(self, ...)
    end, MOD_ID)
  end

  -- Bedside Manner: daily happiness boost in room/queue
  if type(Patient.tickDay) == "function" then
    ModLoader.wrapMethod(Patient, "tickDay", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if isInGameplay(self) and not self.going_home and not self.dead then
        if isPatientNearBedsideManner(self) and type(self.changeAttribute) == "function" then
          self:changeAttribute("happiness", 0.025)
        end
      end
      return r1, r2
    end, MOD_ID)
  end
end

local Room = rawget(_G, "Room")
if Room then
  if type(Room.commandEnteringPatient) == "function" then
    ModLoader.wrapMethod(Room, "commandEnteringPatient", function(orig, self, humanoid, ...)
      local r1, r2 = orig(self, humanoid, ...)
      if humanoid and isInGameplay(self) and Traits.roomHasTrait(self, "bedside_manner") then
        if type(humanoid.changeAttribute) == "function" then
          humanoid:changeAttribute("happiness", 0.06)
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  if type(Room.dealtWithPatient) == "function" then
    ModLoader.wrapMethod(Room, "dealtWithPatient", function(orig, self, patient, ...)
      local pat = patient or (self.getPatient and self:getPatient())
      local staff_list = Traits.getRoomStaffList(self)
      local is_surgery = self.room_info and self.room_info.id == "operating_theatre"
        and pat and pat.diagnosed and not pat.going_home and pat.hospital
      local has_bedside = Traits.roomHasTrait(self, "bedside_manner")
      local has_angel = Traits.roomHasTrait(self, "angel_of_mercy")
      local r1, r2 = orig(self, patient, ...)
      if pat and isInGameplay(self) then
        if has_bedside and type(pat.changeAttribute) == "function" then
          pat:changeAttribute("happiness", 0.05)
        end
        if has_angel and type(pat.changeAttribute) == "function" and not pat.dead and not pat.going_to_die then
          pat:changeAttribute("happiness", 0.10)
          pat:changeAttribute("health", 0.12)
        end
        if self.room_info and self.room_info.id == "ward" and not pat.dead and not pat.going_to_die
            and Chemistry.isBedsideDreamTeamActive(self.hospital) and type(pat.changeAttribute) == "function" then
          pat:changeAttribute("happiness", 0.08)
        end
        if is_surgery then
          for i = 1, #staff_list do
            Career.recordSurgery(staff_list[i])
          end
        end
      end
      return r1, r2
    end, MOD_ID)
  end
end

--------------------------------------------------------------------------------
-- 5. ReceptionDesk Hooks (Fast Typist, Desk Gossip, Warm Welcome, Silver Tongue, VIPs)
--------------------------------------------------------------------------------

local ReceptionDesk = rawget(_G, "ReceptionDesk")
local Vip = rawget(_G, "Vip")
if ReceptionDesk and type(ReceptionDesk.tick) == "function" then
  ModLoader.wrapMethod(ReceptionDesk, "tick", function(orig, self, ...)
    local front = self.queue and self.queue.front and self.queue:front() or nil
    local had_passed = front and front.has_passed_reception == true
    local recep = self.receptionist
    local in_game = isInGameplay(self)

    -- Fast Typist (+35% check-in speed) / Desk Gossip (-20% check-in speed)
    if in_game and recep and front and type(front.getCurrentAction) == "function" then
      local cur = front:getCurrentAction()
      if cur and cur.name == "idle" then
        if Traits.hasTrait(recep, "fast_typist") then
          self.queue_advance_timer = (self.queue_advance_timer or 0) + 0.35
        elseif Traits.hasTrait(recep, "desk_gossip") then
          self.queue_advance_timer = math.max(0, (self.queue_advance_timer or 0) - 0.20)
        end
      end
    end

    local prev_desk = active_reception_desk
    active_reception_desk = self
    local ok, r1, r2 = pcall(orig, self, ...)
    active_reception_desk = prev_desk
    if not ok then
      error(r1, 0)
    end

    if in_game and recep and front and not had_passed and front.has_passed_reception then
      local is_vip = Vip and class.is(front, Vip)
      if is_vip then
        Career.recordVipGreeted(recep)
        -- Silver Tongue smoother VIP greeting (lower vip_rating is better in CorsixTH!)
        if Traits.hasTrait(recep, "silver_tongue") and not silver_tongue_vips[front] then
          silver_tongue_vips[front] = true
          if type(front.vip_rating) == "number" then
            front.vip_rating = math.max(1, front.vip_rating - 2)
          end
        end
      else
        Career.recordCheckIn(recep)
        if Traits.hasTrait(recep, "warm_welcome") then
          if type(front.changeAttribute) == "function" then
            front:changeAttribute("happiness", 0.15)
          end
          warm_welcomed_patients[front] = 4
        end
      end
    end
    return r1, r2
  end, MOD_ID)
end

--------------------------------------------------------------------------------
-- 6. Machine, Plant, Litter & Entity Hooks
--    (Doctor: Careful Operator, Heavy-Handed; Handyman: Master Mechanic, Green Thumb, Spotless Sweeper;
--     Nurse: Swift Dispenser, Fussy Care)
--------------------------------------------------------------------------------

local Machine = rawget(_G, "Machine")
if Machine then
  if type(Machine.machineUsed) == "function" then
    ModLoader.wrapMethod(Machine, "machineUsed", function(orig, self, room, earthquake_activated, ...)
      local prev = active_machine_room
      active_machine_room = room
      local ok, r1, r2 = pcall(orig, self, room, earthquake_activated, ...)
      active_machine_room = prev
      if not ok then
        error(r1, 0)
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Doctor-only Careful Operator (-30% wear) and Heavy-Handed (+20% wear)
  if type(Machine.incrementUsageCounts) == "function" then
    ModLoader.wrapMethod(Machine, "incrementUsageCounts", function(orig, self, total_usage_only, is_earthquake, ...)
      local cheats = self.hospital and self.hospital.hosp_cheats
      local invuln = cheats and cheats.isCheatActive and cheats:isCheatActive("invulnerable_machines")
      if not total_usage_only and not is_earthquake and not invuln and isInGameplay(self) then
        local room = active_machine_room or (self.getRoom and self:getRoom())
        if room and not room.crashed then
          local careful = Traits.roomHasTrait(room, "careful_operator")
          local heavy = Traits.roomHasTrait(room, "heavy_handed")
          if careful and not heavy then
            if math.random() < 0.30 then
              local r1, r2 = orig(self, true, is_earthquake, ...)
              if type(self.times_used) == "number" and self.times_used < 0 then
                self.times_used = 0
              end
              return r1, r2
            end
          elseif heavy and not careful then
            local r1, r2 = orig(self, total_usage_only, is_earthquake, ...)
            if math.random() < 0.20 then
              self.times_used = math.max(0, (self.times_used or 0) + 1)
            end
            return r1, r2
          end
        end
      end
      return orig(self, total_usage_only, is_earthquake, ...)
    end, MOD_ID)
  end

  -- Master Mechanic (Handyman): +30% repair speed
  if type(Machine.createHandymanActions) == "function" then
    ModLoader.wrapMethod(Machine, "createHandymanActions", function(orig, self, handyman, ...)
      local r1, r2 = orig(self, handyman, ...)
      if handyman and isInGameplay(self) and Traits.hasTrait(handyman, "master_mechanic")
          and type(handyman.action_queue) == "table" then
        for i = 1, #handyman.action_queue do
          local act = handyman.action_queue[i]
          if act and act.name == "use_object" and act.object == self and act.min_length then
            act.min_length = math.max(4, math.floor(act.min_length / 1.30))
          end
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Career repairs + Master Mechanic (+15% bonus strength/durability restoration)
  if type(Machine.machineRepaired) == "function" then
    ModLoader.wrapMethod(Machine, "machineRepaired", function(orig, self, room, strength_reducible, ...)
      local repairer = self.repairing or self.user
      local r1, r2 = orig(self, room, strength_reducible, ...)
      if repairer and isInGameplay(self) and (not Handyman or class.is(repairer, Handyman)) then
        Career.recordRepair(repairer)
        if not (room and room.crashed) and Traits.hasTrait(repairer, "master_mechanic")
            and type(self.strength) == "number" and self.strength > 0 then
          local base_str = self.strength
          local progress = self.hospital and self.hospital.research
            and self.hospital.research.research_progress
            and self.object_type and self.hospital.research.research_progress[self.object_type]
          local ref_str = (progress and tonumber(progress.start_strength)) or base_str
          local max_boosted = math.min(50, math.ceil(ref_str * 1.15))
          local bonus = math.max(1, math.floor(ref_str * 0.15 + 0.5))
          local new_str = math.min(max_boosted, base_str + bonus)
          if new_str > self.strength then
            self.strength = new_str
            if type(self.updateDynamicInfo) == "function" then
              self:updateDynamicInfo()
            end
          end
        end
      end
      return r1, r2
    end, MOD_ID)
  end
end

-- Entity:setTimer speed modifiers for Handymen (Master Mechanic, Green Thumb, Spotless Sweeper)
-- and Nurses in Pharmacy/Fracture Clinic (Swift Dispenser +25%, Fussy Care -15%)
local Entity = rawget(_G, "Entity")
local Handyman = rawget(_G, "Handyman")
local Nurse = rawget(_G, "Nurse")
local NURSE_CARE_ROOMS = { pharmacy = true, fracture_clinic = true, ward = true }

if Entity and type(Entity.setTimer) == "function" then
  ModLoader.wrapMethod(Entity, "setTimer", function(orig, self, tick_count, f, ...)
    if isFinitePos(tick_count) and tick_count > 2 and isInGameplay(self)
        and type(self.action_queue) == "table" and self.action_queue[1] then
      local act = self.action_queue[1]
      local aname = act.name

      -- Handyman task-specific speed traits
      if Handyman and class.is(self, Handyman) then
        if aname == "sweep_floor" and Traits.hasTrait(self, "spotless_sweeper") then
          tick_count = math.max(1, math.floor(tick_count / 1.35))
        elseif aname == "use_object" then
          if act.watering_plant and Traits.hasTrait(self, "green_thumb") then
            tick_count = math.max(1, math.floor(tick_count / 1.35))
          elseif act.object and act.object.isMachine and act.object:isMachine()
              and Traits.hasTrait(self, "master_mechanic") then
            tick_count = math.max(1, math.floor(tick_count / 1.30))
          end
        end

      -- Nurse treatment speed traits in Pharmacy / Fracture Clinic / Ward
      elseif (aname == "multi_use_object" or aname == "use_object") then
        local nurse_staff = nil
        if Nurse and class.is(self, Nurse) then
          local room = self.getRoom and self:getRoom() or self.in_room
          if room and room.room_info and NURSE_CARE_ROOMS[room.room_info.id] then
            nurse_staff = self
          end
        elseif Patient and class.is(self, Patient) then
          local room = self.getRoom and self:getRoom() or self.in_room
          if room and room.room_info and NURSE_CARE_ROOMS[room.room_info.id] then
            local slist = Traits.getRoomStaffList(room)
            for i = 1, #slist do
              if Nurse and class.is(slist[i], Nurse) then
                nurse_staff = slist[i]
                break
              end
            end
          end
        end
        if nurse_staff then
          if Traits.hasTrait(nurse_staff, "swift_dispenser") then
            tick_count = math.max(1, math.floor(tick_count / 1.25))
          elseif Traits.hasTrait(nurse_staff, "fussy_care") then
            tick_count = math.max(2, math.ceil(tick_count * 1.15))
          end
        end
      end
    end
    return orig(self, tick_count, f, ...)
  end, MOD_ID)
end

-- Plant watering tracking + Green Thumb (+35% watering speed & hydration duration)
local Plant = rawget(_G, "Plant")
if Plant and type(Plant.restoreToFullHealth) == "function" then
  ModLoader.wrapMethod(Plant, "restoreToFullHealth", function(orig, self, ...)
    local hm = self.user or self.reserved_for
    local r1, r2 = orig(self, ...)
    if hm and Handyman and class.is(hm, Handyman) and isInGameplay(self) then
      Career.recordPlantWatered(hm)
      if Traits.hasTrait(hm, "green_thumb") then
        if type(self.timer_time) == "number" and self.timer_time > 2 then
          self.timer_time = math.max(1, math.floor(self.timer_time / 1.35))
        end
        if type(self.days_left) == "number" and self.days_left > 0 then
          self.days_left = math.floor(self.days_left * 1.35)
        end
      end
    end
    return r1, r2
  end, MOD_ID)
end

-- Litter sweeping career tracking
local Litter = rawget(_G, "Litter")
if Litter and type(Litter.remove) == "function" then
  ModLoader.wrapMethod(Litter, "remove", function(orig, self, ...)
    local sweeper = nil
    if self.hospital and type(self.hospital.staff) == "table" and isInGameplay(self) then
      for i = 1, #self.hospital.staff do
        local s = self.hospital.staff[i]
        if s and s.user_of == self and (not Handyman or class.is(s, Handyman)) then
          sweeper = s
          break
        end
      end
    end
    local r1, r2 = orig(self, ...)
    if sweeper then
      Career.recordLitterCleaned(sweeper)
    end
    return r1, r2
  end, MOD_ID)
end

--------------------------------------------------------------------------------
-- 7. Hospital Lifecycle Hooks (Hiring, Daily Tenure, Monthly Save)
--------------------------------------------------------------------------------

local Hospital = rawget(_G, "Hospital")
if Hospital then
  if type(Hospital.addStaff) == "function" then
    ModLoader.wrapMethod(Hospital, "addStaff", function(orig, self, staff, ...)
      local r1, r2 = orig(self, staff, ...)
      if staff and isPlayerHospital(self) then
        local rec = Career.getOrCreateRecord(staff)
        if rec then
          rec.fired = false
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  if type(Hospital.onEndDay) == "function" then
    ModLoader.wrapMethod(Hospital, "onEndDay", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if isPlayerHospital(self) then
        local advanced = Career.recordHospitalDayServed(self)
        if advanced then
          Chemistry.evaluateDailyChemistry(self, Career, Career.getCurrentDayStamp(self.world))
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  if type(Hospital.onEndMonth) == "function" then
    ModLoader.wrapMethod(Hospital, "onEndMonth", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if isPlayerHospital(self) and self.world then
        Career.saveToDisk(self.world)
      end
      return r1, r2
    end, MOD_ID)
  end
end

--------------------------------------------------------------------------------
-- 8. Docked Companion Card Hooks (UIHireStaff, UIStaff & UIStaffManagement F3)
--------------------------------------------------------------------------------

local UI = rawget(_G, "UI")
local UIHireStaff = rawget(_G, "UIHireStaff")
local UIStaff = rawget(_G, "UIStaff")
local UIStaffManagement = rawget(_G, "UIStaffManagement")

local using_shared_dock = (type(ModLoader.attachDockCard) == "function")

if using_shared_dock then
  -- 1. Hire Staff candidate traits & personality bio card
  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UIHireStaff",
    side = "right",
    gap = 8,
    y_offset = 6,
    create_card = function(host_win, ui)
      return TraitCard.UIStaffTraitCard(ui, "hire", host_win, true)
    end,
    sync_card = function(card)
      if card and not card.closed then
        card:refreshContent()
      end
    end,
  })

  -- 2. Individual Employee (UIStaff) profile, career & actionable controls card
  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UIStaff",
    side = "left",
    gap = 8,
    y_offset = 4,
    can_dock = function(host_win)
      local st = host_win and host_win.staff
      return st ~= nil and not st.fired and not st.dead and not st.going_home
    end,
    create_card = function(host_win, ui)
      return TraitCard.UIStaffTraitCard(ui, "staff", host_win, true)
    end,
    sync_card = function(card)
      if card and not card.closed then
        card:refreshContent()
      end
    end,
  })

  -- 3. Staff Management (F3 fullscreen) Live Living Staff Inspector card
  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UIStaffManagement",
    side = "right",
    gap = 10,
    y_offset = 24,
    min_screen_width = 840,
    create_card = function(host_win, ui)
      return TraitCard.UIStaffTraitCard(ui, "management", host_win, true)
    end,
    sync_card = function(card)
      if card and not card.closed then
        card:refreshContent()
      end
    end,
  })
else
  -- Standalone fallback when running outside Round 6 loader
  if UI then
    if type(UI.addWindow) == "function" then
      ModLoader.wrapMethod(UI, "addWindow", function(orig, self, window, ...)
        local r1, r2 = orig(self, window, ...)
        if window and not window.closed and not (ModLoader.isMapEditor and ModLoader.isMapEditor(self)) then
          if UIHireStaff and class.is(window, UIHireStaff) then
            TraitCard.openForHire(self, window)
          elseif UIStaff and class.is(window, UIStaff) then
            TraitCard.openForStaff(self, window)
          elseif UIStaffManagement and class.is(window, UIStaffManagement) then
            TraitCard.openForManagement(self, window)
          elseif window.modal_class == "main" then
            local active_hire = UIHireStaff and self.getWindow and self:getWindow(UIHireStaff)
            if not active_hire or active_hire.closed then
              TraitCard.closeAll(self, "hire")
            end
          elseif window.modal_class == "humanoid_info" then
            local active_staff = UIStaff and self.getWindow and self:getWindow(UIStaff)
            if not active_staff or active_staff.closed then
              TraitCard.closeAll(self, "staff")
            end
          elseif window.modal_class == "fullscreen" then
            local active_hire = UIHireStaff and self.getWindow and self:getWindow(UIHireStaff)
            if not active_hire or active_hire.closed then
              TraitCard.closeAll(self, "hire")
            end
            local active_staff = UIStaff and self.getWindow and self:getWindow(UIStaff)
            if not active_staff or active_staff.closed then
              TraitCard.closeAll(self, "staff")
            end
            local active_mgmt = UIStaffManagement and self.getWindow and self:getWindow(UIStaffManagement)
            if not active_mgmt or active_mgmt.closed then
              TraitCard.closeAll(self, "management")
            end
          end
        end
        return r1, r2
      end, MOD_ID)
    end

    if type(UI.removeWindow) == "function" then
      ModLoader.wrapMethod(UI, "removeWindow", function(orig, self, closing_window, ...)
        local r1, r2 = orig(self, closing_window, ...)
        if closing_window then
          if (UIHireStaff and class.is(closing_window, UIHireStaff))
              or (UIStaff and class.is(closing_window, UIStaff))
              or (UIStaffManagement and class.is(closing_window, UIStaffManagement)) then
            TraitCard.closeForHost(self, closing_window)
          end
        end
        return r1, r2
      end, MOD_ID)
    end
  end

  if UIHireStaff and type(UIHireStaff.close) == "function" then
    ModLoader.wrapMethod(UIHireStaff, "close", function(orig, self, ...)
      if self.ui then TraitCard.closeForHost(self.ui, self) end
      return orig(self, ...)
    end, MOD_ID)
  end

  if UIStaff and type(UIStaff.close) == "function" then
    ModLoader.wrapMethod(UIStaff, "close", function(orig, self, ...)
      if self.ui then TraitCard.closeForHost(self.ui, self) end
      return orig(self, ...)
    end, MOD_ID)
  end

  if UIStaffManagement and type(UIStaffManagement.close) == "function" then
    ModLoader.wrapMethod(UIStaffManagement, "close", function(orig, self, ...)
      if self.ui then TraitCard.closeForHost(self.ui, self) end
      return orig(self, ...)
    end, MOD_ID)
  end
end

-- Instant zero-frame refresh hooks on UIHireStaff & UIStaffManagement selection changes
if UIHireStaff then
  if type(UIHireStaff.setCategory) == "function" then
    ModLoader.wrapMethod(UIHireStaff, "setCategory", function(orig, self, name, ...)
      local r1, r2 = orig(self, name, ...)
      TraitCard.refreshForHost(self.ui, self)
      return r1, r2
    end, MOD_ID)
  end
  if type(UIHireStaff.moveBy) == "function" then
    ModLoader.wrapMethod(UIHireStaff, "moveBy", function(orig, self, n, ...)
      local r1, r2 = orig(self, n, ...)
      TraitCard.refreshForHost(self.ui, self)
      return r1, r2
    end, MOD_ID)
  end
  if type(UIHireStaff.hire) == "function" then
    ModLoader.wrapMethod(UIHireStaff, "hire", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if self.ui then
        if self.closed then
          TraitCard.closeForHost(self.ui, self)
        else
          TraitCard.refreshForHost(self.ui, self)
        end
      end
      return r1, r2
    end, MOD_ID)
  end
end

if UIStaffManagement then
  if type(UIStaffManagement.setCategory) == "function" then
    ModLoader.wrapMethod(UIStaffManagement, "setCategory", function(orig, self, name, ...)
      local r1, r2 = orig(self, name, ...)
      TraitCard.refreshForHost(self.ui, self)
      return r1, r2
    end, MOD_ID)
  end
  if type(UIStaffManagement.selectIndex) == "function" then
    ModLoader.wrapMethod(UIStaffManagement, "selectIndex", function(orig, self, idx, ...)
      local r1, r2 = orig(self, idx, ...)
      TraitCard.refreshForHost(self.ui, self)
      return r1, r2
    end, MOD_ID)
  end
end

--------------------------------------------------------------------------------
-- 9. ModLoader Lifecycle Events, Cross-Mod Query, Hotkey & Mods Menu
--------------------------------------------------------------------------------

ModLoader.on("world_created", function(world)
  Chemistry.clearCaches()
  Career.onWorldCreated(world)
end, MOD_ID)

ModLoader.on("world_loaded", function(world)
  Chemistry.clearCaches()
  Career.onWorldLoaded(world)
end, MOD_ID)

ModLoader.on("world_exited", function(world, app)
  local ui = (app and app.ui) or (rawget(_G, "TheApp") and TheApp.ui)
  if ui then
    TraitCard.closeAll(ui)
    local hof = ui.getWindow and ui:getWindow(UIStaffHallOfFame)
    if hof and not hof.closed then
      hof:close()
    end
  end
  silver_tongue_vips = setmetatable({}, { __mode = "k" })
  warm_welcomed_patients = setmetatable({}, { __mode = "k" })
  Chemistry.clearCaches()
  Career.onWorldExited(world)
end, MOD_ID)

ModLoader.on("save_pre", function(app)
  local ui = app and app.ui
  if ui then
    TraitCard.closeAll(ui)
    local hof = ui.getWindow and ui:getWindow(UIStaffHallOfFame)
    if hof and not hof.closed then
      hof:close()
    end
  end
  if app and app.world and not (ModLoader.isMapEditor and ModLoader.isMapEditor(ui)) then
    Career.saveToDisk(app.world)
  end
end, MOD_ID)

ModLoader.on("save_post", function(app)
  if using_shared_dock then
    return
  end
  local ui = app and app.ui
  if not ui or (ModLoader.isMapEditor and ModLoader.isMapEditor(ui)) then
    return
  end
  if UIHireStaff then
    local hw = ui.getWindow and ui:getWindow(UIHireStaff)
    if hw and not hw.closed then
      TraitCard.openForHire(ui, hw)
    end
  end
  if UIStaff then
    local sw = ui.getWindow and ui:getWindow(UIStaff)
    if sw and not sw.closed then
      TraitCard.openForStaff(ui, sw)
    end
  end
  if UIStaffManagement then
    local mw = ui.getWindow and ui:getWindow(UIStaffManagement)
    if mw and not mw.closed then
      TraitCard.openForManagement(ui, mw)
    end
  end
end, MOD_ID)

-- Register "Staff" pill on UICorsixQuickBar (order = 30)
if type(ModLoader.registerHudPill) == "function" then
  ModLoader.registerHudPill(MOD_ID, {
    id = "staff",
    label = "Staff",
    order = 30,
    get_text = function(ui, world)
      local hosp = (ui and ui.hospital) or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local counts = Career.getSummaryCounts(hosp)
      local medals = (counts.gold or 0) + (counts.silver or 0) + (counts.bronze or 0)
      if medals > 0 then
        return string.format("Staff (%d) %dM", counts.total or 0, medals)
      end
      return string.format("Staff (%d)", counts.total or 0)
    end,
    get_alert = function(ui, world)
      local hosp = (ui and ui.hospital) or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local counts = Career.getSummaryCounts(hosp)
      if (counts.gold or 0) > 0 then
        return "gold"
      end
      return false
    end,
    tooltip = function(ui, world)
      local hosp = (ui and ui.hospital) or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local counts = Career.getSummaryCounts(hosp)
      return string.format(
        "Living Staff Roster & Hall of Fame (Ctrl+Shift+T) - Active: %d (Gold: %d, Silver: %d, Bronze: %d)",
        counts.total or 0, counts.gold or 0, counts.silver or 0, counts.bronze or 0
      )
    end,
    on_click = function(ui)
      openOrToggleHallOfFame(ui, false)
    end,
  })
end

-- Decoupled cross-mod query hook (director_qol Auto-Hire drawback check, rival_market Gazette, etc.)
ModLoader.on("living_staff_query", function(req)
  if type(req) ~= "table" then
    return
  end
  local handled = false
  local target = req.profile or req.staff
  if target then
    req.traits = Traits.getTraits(target)
    req.bio = Traits.getBio(target)
    req.has_drawback = Traits.hasWageDiscountTrait(target)
    local rec = Career.getRecord(target)
    req.record = rec
    req.is_protege = (rec ~= nil and rec.is_protege == true)
    req.trained_by = rec and rec.trained_by or nil
    req.honorific = rec and rec.honorific or nil
    req.chemistry_note = rec and rec.chemistry_note or nil
    handled = true
  end
  if req.hospital then
    req.top_staff = Career.getTopLegend(req.hospital)
    req.dream_team = Chemistry.isBedsideDreamTeamActive(req.hospital)
    handled = true
  end
  if handled then
    return true
  end
end, MOD_ID)

ModLoader.registerHotkey("t", { "ctrl", "shift" }, "Living Staff: Hall of Fame", function(ui)
  return openOrToggleHallOfFame(ui, false)
end, { ingame_only = true, mod_id = MOD_ID })

ModLoader.addMenuAction("Living Staff: Hall of Fame (Ctrl+Shift+T)", function(ui)
  openOrToggleHallOfFame(ui, false)
end, { mod_id = MOD_ID })

ModLoader.log(MOD_ID, "Living Staff 2.0 initialized (21 class traits, Mentor Apprenticeships, Staff Chemistry, Commendations, Hall of Fame Ctrl+Shift+T).")
