-- Living Staff: Entrypoint, Gameplay Trait Hooks, Dialog Docking & Lifecycle
-- Flagship Mod 4 for CorsixTH+ (CorsixTH v0.70.3, Lua 5.5)
-- 100% strict.lua, persistance.lua, Map Editor, and Font01V safe.

local Traits = ModLoader.requireModFile("living_staff", "traits.lua")
local Career = ModLoader.requireModFile("living_staff", "career.lua")
local TraitCard = ModLoader.requireModFile("living_staff", "ui_trait_card.lua")
local UIStaffHallOfFame = ModLoader.requireModFile("living_staff", "ui_hall_of_fame.lua")

local MOD_ID = Traits.MOD_ID

-- Transient hook context flags (module-local, never stored on game objects)
local active_mentor_boost = false
local active_machine_room = nil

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
-- Helpers for Trait Checks on Patients & Rooms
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

-- Checks if a patient is currently in a room, room queue, or reception desk queue
-- attended by any staff member with Bedside Manner.
local function isPatientNearBedsideManner(patient)
  if not patient then return false end

  -- 1. Inside a room
  local room = patient.getRoom and patient:getRoom() or patient.in_room
  if room and Traits.roomHasTrait(room, "bedside_manner") then
    return true
  end

  -- 2. In a room or reception desk queue
  if type(patient.action_queue) == "table" then
    for i = 1, #patient.action_queue do
      local act = patient.action_queue[i]
      if act and act.name == "queue" and act.queue then
        local q = act.queue
        -- Check room door queues in world
        local world = patient.world
        if world and type(world.rooms) == "table" then
          for _, r in pairs(world.rooms) do
            if r and r.door and r.door.queue == q then
              if Traits.roomHasTrait(r, "bedside_manner") then
                return true
              end
              return false
            end
          end
        end
        -- Check reception desks in hospital
        local hosp = patient.hospital
        if hosp and type(hosp.reception_desks) == "table" then
          for desk, _ in pairs(hosp.reception_desks) do
            if type(desk) == "table" and desk.queue == q and desk.receptionist then
              if Traits.hasTrait(desk.receptionist, "bedside_manner") then
                return true
              end
              return false
            end
          end
        end
      end
    end
  end

  -- 3. Next room to visit (walking/waiting for a staffed room)
  local next_room = patient.next_room_to_visit
  if type(next_room) == "table" and Traits.roomHasTrait(next_room, "bedside_manner") then
    return true
  end

  return false
end

--------------------------------------------------------------------------------
-- 1. StaffProfile Hooks (Traits, Clumsy -15% Wage, Penny Pincher Rise Amount)
--------------------------------------------------------------------------------

local StaffProfile = rawget(_G, "StaffProfile")
if StaffProfile then
  if type(StaffProfile.randomiseOrganical) == "function" then
    ModLoader.wrapMethod(StaffProfile, "randomiseOrganical", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      Career.ensureProfileTraitsCached(self)
      Traits.applyClumsyWageDiscount(self)
      return r1, r2
    end, MOD_ID)
  end

  if type(StaffProfile.getFairWage) == "function" then
    ModLoader.wrapMethod(StaffProfile, "getFairWage", function(orig, self, ...)
      local wage = orig(self, ...)
      if type(wage) == "number" and wage > 0 then
        local name_str = Traits.unwrapStr(self.name, "")
        if name_str ~= "" and name_str ~= "Initialised" and Traits.hasTrait(self, "clumsy") then
          wage = math.max(1, math.floor(wage * 0.85))
        end
      end
      return wage
    end, MOD_ID)
  end

  if type(StaffProfile.getRiseAmount) == "function" then
    ModLoader.wrapMethod(StaffProfile, "getRiseAmount", function(orig, self, ...)
      local rise = orig(self, ...)
      if type(rise) == "number" and rise > 1 and Traits.hasTrait(self, "penny_pincher") then
        rise = math.max(1, math.floor(rise * 0.65))
      end
      return rise
    end, MOD_ID)
  end
end

--------------------------------------------------------------------------------
-- 2. Staff Hooks (Speed Walker, Caffeine Fiend, Penny Pincher, Fire Tracking)
--------------------------------------------------------------------------------

local Staff = rawget(_G, "Staff")
if Staff then
  -- Speed Walker (+20% movement speed via Staff:updateSpeed)
  if type(Staff.updateSpeed) == "function" then
    ModLoader.wrapMethod(Staff, "updateSpeed", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      if isInGameplay(self) and Traits.hasTrait(self, "speed_walker") then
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
      return r1, r2
    end, MOD_ID)
  end

  -- Caffeine Fiend (-25% fatigue accumulation; finite-guarded for safe stacking with Rush Ergonomic Chairs)
  if type(Staff.tire) == "function" then
    ModLoader.wrapMethod(Staff, "tire", function(orig, self, amount, ...)
      if type(amount) == "number" and amount == amount and amount > 0 and amount < math.huge
          and isInGameplay(self) and Traits.hasTrait(self, "caffeine_fiend") then
        amount = amount * 0.75
      end
      return orig(self, amount, ...)
    end, MOD_ID)
  end

  -- Penny Pincher (-35% pay-rise demand chance)
  if type(Staff.requestRaise) == "function" then
    ModLoader.wrapMethod(Staff, "requestRaise", function(orig, self, ...)
      if isInGameplay(self) and Traits.hasTrait(self, "penny_pincher") then
        if math.random() < 0.35 then
          self.timer_until_raise = nil
          return
        end
      end
      return orig(self, ...)
    end, MOD_ID)
  end

  -- Career fired / death tracking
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

-- Penny Pincher smaller raise asks (-35% raise amount)
local PlayerHospital = rawget(_G, "PlayerHospital")
if PlayerHospital and type(PlayerHospital.makeRaiseRequest) == "function" then
  ModLoader.wrapMethod(PlayerHospital, "makeRaiseRequest", function(orig, self, amount, staff, ...)
    if type(amount) == "number" and amount > 1 and staff and Traits.hasTrait(staff, "penny_pincher") then
      amount = math.max(1, math.floor(amount * 0.65))
    end
    return orig(self, amount, staff, ...)
  end, MOD_ID)
end

--------------------------------------------------------------------------------
-- 3. Doctor Hooks (Mentor +35% Teaching Speed in Training Room)
--------------------------------------------------------------------------------

local Doctor = rawget(_G, "Doctor")
if Doctor then
  if type(Doctor.trainSkills) == "function" then
    ModLoader.wrapMethod(Doctor, "trainSkills", function(orig, self, consultant, room_factor, student_count, ...)
      local prev = active_mentor_boost
      if consultant and isInGameplay(self) and Traits.hasTrait(consultant, "mentor") then
        active_mentor_boost = true
      end
      local ok, r1, r2 = pcall(orig, self, consultant, room_factor, student_count, ...)
      active_mentor_boost = prev
      if not ok then
        error(r1, 0)
      end
      return r1, r2
    end, MOD_ID)
  end

  if type(Doctor.updateSkill) == "function" then
    ModLoader.wrapMethod(Doctor, "updateSkill", function(orig, self, trait, amount, ...)
      if active_mentor_boost and type(amount) == "number" and amount > 0 then
        amount = amount * 1.35
      end
      return orig(self, trait, amount, ...)
    end, MOD_ID)
  end
end

--------------------------------------------------------------------------------
-- 4. Patient & Room Hooks (Steady Hands +15% Cure, Bedside Manner, Career Cures/Surgeries/Diag)
--------------------------------------------------------------------------------

local Patient = rawget(_G, "Patient")
if Patient then
  -- Steady Hands (+15% cure success bonus in treatment rooms)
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
      if room and Traits.roomHasTrait(room, "steady_hands") then
        -- Exact conditional rescue probability for +15 percentage points additive cure bonus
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
        local rescue_prob = math.min(1.0, 15.0 / math.max(1.0, 100.0 - base_chance))
        if math.random() < rescue_prob then
          return true
        end
      end
      return false
    end, MOD_ID)
  end

  -- Track career cures on Patient:treatDisease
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
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Track career diagnoses on Patient:completeDiagnosticStep
  if type(Patient.completeDiagnosticStep) == "function" then
    ModLoader.wrapMethod(Patient, "completeDiagnosticStep", function(orig, self, room, ...)
      local r1, r2 = orig(self, room, ...)
      if room and isInGameplay(self) then
        local staff_list = Traits.getRoomStaffList(room)
        for i = 1, #staff_list do
          Career.recordDiagnosis(staff_list[i])
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Bedside Manner: slower waiting impatience (40% chance per day to hold wait countdown)
  if type(Patient._dailyWaitChecks) == "function" then
    ModLoader.wrapMethod(Patient, "_dailyWaitChecks", function(orig, self, ...)
      if isInGameplay(self) and self.waiting and self.waiting > 1 and not self.going_home then
        if isPatientNearBedsideManner(self) and math.random() < 0.40 then
          return
        end
      end
      return orig(self, ...)
    end, MOD_ID)
  end

  -- Bedside Manner: daily happiness boost when in room or queue of Bedside Manner staff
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
  -- Bedside Manner: warm welcome happiness boost on entering room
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

  -- Bedside Manner happiness boost + Operating Theatre surgery career tracking
  if type(Room.dealtWithPatient) == "function" then
    ModLoader.wrapMethod(Room, "dealtWithPatient", function(orig, self, patient, ...)
      local pat = patient or (self.getPatient and self:getPatient())
      local staff_list = Traits.getRoomStaffList(self)
      local is_surgery = self.room_info and self.room_info.id == "operating_theatre"
        and pat and pat.diagnosed and not pat.going_home and pat.hospital
      local r1, r2 = orig(self, patient, ...)
      if pat and isInGameplay(self) then
        if Traits.roomHasTrait(self, "bedside_manner") and type(pat.changeAttribute) == "function" then
          pat:changeAttribute("happiness", 0.05)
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

-- ReceptionDesk: Bedside Manner happiness boost + Receptionist career check-in tracking
local ReceptionDesk = rawget(_G, "ReceptionDesk")
if ReceptionDesk and type(ReceptionDesk.tick) == "function" then
  ModLoader.wrapMethod(ReceptionDesk, "tick", function(orig, self, ...)
    local front = self.queue and self.queue.front and self.queue:front() or nil
    local had_passed = front and front.has_passed_reception == true
    local recep = self.receptionist
    local r1, r2 = orig(self, ...)
    if recep and front and not had_passed and front.has_passed_reception and isInGameplay(self) then
      Career.recordCheckIn(recep)
      if Traits.hasTrait(recep, "bedside_manner") and type(front.changeAttribute) == "function" then
        front:changeAttribute("happiness", 0.08)
      end
    end
    return r1, r2
  end, MOD_ID)
end

--------------------------------------------------------------------------------
-- 5. Machine, Plant, Litter & Entity Hooks (Careful Operator, Clumsy, Clean Freak, Repairs)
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

  -- Careful Operator (-25% wear chance) and Clumsy (+20% wear chance)
  if type(Machine.incrementUsageCounts) == "function" then
    ModLoader.wrapMethod(Machine, "incrementUsageCounts", function(orig, self, total_usage_only, is_earthquake, ...)
      local cheats = self.hospital and self.hospital.hosp_cheats
      local invuln = cheats and cheats.isCheatActive and cheats:isCheatActive("invulnerable_machines")
      if not total_usage_only and not is_earthquake and not invuln and isInGameplay(self) then
        local room = active_machine_room or (self.getRoom and self:getRoom())
        if room and not room.crashed then
          local careful = Traits.roomHasTrait(room, "careful_operator")
          local clumsy = Traits.roomHasTrait(room, "clumsy")
          if careful and not clumsy then
            if math.random() < 0.25 then
              local r1, r2 = orig(self, true, is_earthquake, ...)
              if type(self.times_used) == "number" and self.times_used < 0 then
                self.times_used = 0
              end
              return r1, r2
            end
          elseif clumsy and not careful then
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

  -- Clean Freak (+25% handyman repair speed)
  if type(Machine.createHandymanActions) == "function" then
    ModLoader.wrapMethod(Machine, "createHandymanActions", function(orig, self, handyman, ...)
      local r1, r2 = orig(self, handyman, ...)
      if handyman and isInGameplay(self) and Traits.hasTrait(handyman, "clean_freak")
          and type(handyman.action_queue) == "table" then
        for i = 1, #handyman.action_queue do
          local act = handyman.action_queue[i]
          if act and act.name == "use_object" and act.object == self and act.min_length then
            act.min_length = math.max(4, math.floor(act.min_length / 1.25))
          end
        end
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Career repairs tracking + Clumsy Handyman (+20% extra wear after repair, never exploding)
  if type(Machine.machineRepaired) == "function" then
    ModLoader.wrapMethod(Machine, "machineRepaired", function(orig, self, room, strength_reducible, ...)
      local repairer = self.repairing
      local r1, r2 = orig(self, room, strength_reducible, ...)
      if repairer and isInGameplay(self) then
        Career.recordRepair(repairer)
        local cheats = self.hospital and self.hospital.hosp_cheats
        local invuln = cheats and cheats.isCheatActive and cheats:isCheatActive("invulnerable_machines")
        if not invuln and not (room and room.crashed)
            and Traits.hasTrait(repairer, "clumsy") and math.random() < 0.20 then
          local max_safe_wear = math.max(0, (self.strength or 2) - 1)
          self.times_used = math.min(max_safe_wear, math.max(0, (self.times_used or 0) + 1))
          if type(self.updateDynamicInfo) == "function" then
            self:updateDynamicInfo()
          end
        end
      end
      return r1, r2
    end, MOD_ID)
  end
end

-- Clean Freak: +25% sweep_floor & use_object efficiency for Handyman (finite & >=1 clamped for Rush stacking)
local Entity = rawget(_G, "Entity")
local Handyman = rawget(_G, "Handyman")
if Entity and Handyman and type(Entity.setTimer) == "function" then
  ModLoader.wrapMethod(Entity, "setTimer", function(orig, self, tick_count, f, ...)
    if type(tick_count) == "number" and tick_count == tick_count
        and tick_count > 2 and tick_count < math.huge
        and class.is(self, Handyman) and isInGameplay(self)
        and Traits.hasTrait(self, "clean_freak")
        and type(self.action_queue) == "table" and self.action_queue[1] then
      local aname = self.action_queue[1].name
      if aname == "sweep_floor" or aname == "use_object" then
        tick_count = math.max(1, math.floor(tick_count / 1.25))
      end
    end
    return orig(self, tick_count, f, ...)
  end, MOD_ID)
end

-- Plant watering tracking + Clean Freak watering efficiency
local Plant = rawget(_G, "Plant")
if Plant and type(Plant.restoreToFullHealth) == "function" then
  ModLoader.wrapMethod(Plant, "restoreToFullHealth", function(orig, self, ...)
    local hm = self.reserved_for or self.user
    local r1, r2 = orig(self, ...)
    if hm and Handyman and class.is(hm, Handyman) and isInGameplay(self) then
      Career.recordPlantWatered(hm)
      if Traits.hasTrait(hm, "clean_freak") then
        if type(self.timer_time) == "number" and self.timer_time > 2 then
          self.timer_time = math.max(1, math.floor(self.timer_time / 1.25))
        end
        if type(self.days_left) == "number" and self.days_left > 0 then
          self.days_left = math.floor(self.days_left * 1.25)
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
-- 6. Hospital Lifecycle Hooks (Hiring, Daily Tenure, Monthly Save)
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
        Career.recordHospitalDayServed(self)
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
-- 7. Docked Companion Card Hooks (UIHireStaff & UIStaff - Zero Orphan!)
--------------------------------------------------------------------------------

local UI = rawget(_G, "UI")
local UIHireStaff = rawget(_G, "UIHireStaff")
local UIStaff = rawget(_G, "UIStaff")

if UI then
  if type(UI.addWindow) == "function" then
    ModLoader.wrapMethod(UI, "addWindow", function(orig, self, window, ...)
      local r1, r2 = orig(self, window, ...)
      if window and not window.closed and not (ModLoader.isMapEditor and ModLoader.isMapEditor(self)) then
        if UIHireStaff and class.is(window, UIHireStaff) then
          TraitCard.openForHire(self, window)
        elseif UIStaff and class.is(window, UIStaff) then
          TraitCard.openForStaff(self, window)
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
            or (UIStaff and class.is(closing_window, UIStaff)) then
          TraitCard.closeForHost(self, closing_window)
        end
      end
      return r1, r2
    end, MOD_ID)
  end
end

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
  if type(UIHireStaff.close) == "function" then
    ModLoader.wrapMethod(UIHireStaff, "close", function(orig, self, ...)
      if self.ui then
        TraitCard.closeForHost(self.ui, self)
      end
      return orig(self, ...)
    end, MOD_ID)
  end
end

if UIStaff then
  if type(UIStaff.close) == "function" then
    ModLoader.wrapMethod(UIStaff, "close", function(orig, self, ...)
      if self.ui then
        TraitCard.closeForHost(self.ui, self)
      end
      return orig(self, ...)
    end, MOD_ID)
  end
end

--------------------------------------------------------------------------------
-- 8. ModLoader Lifecycle Events, Hotkey & Mods Menu
--------------------------------------------------------------------------------

ModLoader.on("world_created", function(world)
  Career.onWorldCreated(world)
end, MOD_ID)

ModLoader.on("world_loaded", function(world)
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
end, MOD_ID)

ModLoader.registerHotkey("t", { "ctrl", "shift" }, "Living Staff: Hall of Fame", function(ui)
  return openOrToggleHallOfFame(ui, false)
end, { ingame_only = true, mod_id = MOD_ID })

ModLoader.addMenuAction("Living Staff: Hall of Fame (Ctrl+Shift+T)", function(ui)
  openOrToggleHallOfFame(ui, false)
end, { mod_id = MOD_ID })

ModLoader.log(MOD_ID, "Living Staff initialized (9 traits, career medals, docked cards, Hall of Fame Ctrl+Shift+T).")
