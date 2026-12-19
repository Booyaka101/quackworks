-- Visual Juice & Floating Feedback (id = "visual_juice") - Entry Point
-- Hooks GameUI:draw, Hospital/Patient/Machine/Doctor/Vip gameplay feedback,
-- subscribes to cross-mod "floating_text" events, and wires Ctrl+Shift+J + Mods menu.

local Popups = ModLoader.requireModFile("visual_juice", "popups.lua")
local ShiftCycle = ModLoader.requireModFile("visual_juice", "shift_cycle.lua")
local UIVisualJuice = ModLoader.requireModFile("visual_juice", "ui_visual_juice.lua")

local MOD_ID = "visual_juice"
local hooks_installed = false

-- Weak-keyed guards (zero fields ever stored on Patient!)
local cured_popped = setmetatable({}, { __mode = "k" })
local in_treat_disease = setmetatable({}, { __mode = "k" })
local pending_cure_payout = setmetatable({}, { __mode = "k" })

local function isGameplayUI(ui)
  if ui == nil or not TheApp or TheApp.world == nil then return false end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return false end
  return not ui.map_editor
    and not (TheApp.world.map and TheApp.world.map.level_number == "MAP EDITOR")
end

local function toggleDialog(ui)
  local u = ui or (TheApp and TheApp.ui)
  if not isGameplayUI(u) then return false end
  local existing = u:getWindow(UIVisualJuice)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIVisualJuice(u))
  end
  return true
end

local function installHooks()
  if hooks_installed then return end
  hooks_installed = true
  Popups.loadSettings()
  ShiftCycle.loadSettings()

  -- 1. Render Shift Lighting (order 10) & Floating Popups (order 90) ABOVE the hospital map
  -- and strictly BELOW all UI windows/dialogs.
  if ModLoader.registerWorldCanvasLayer then
    ModLoader.registerWorldCanvasLayer(MOD_ID, {
      id = "shift_lighting",
      order = 10,
      draw = ShiftCycle.draw,
    })
    ModLoader.registerWorldCanvasLayer(MOD_ID, {
      id = "visual_juice_popups",
      order = 90,
      draw = function(canvas, ui)
        Popups.draw(ui, canvas)
      end,
    })
  else
    ModLoader.wrapMethod(Window, "draw", function(orig, self, canvas, x, y, ...)
      if self == (TheApp and TheApp.ui) and isGameplayUI(self) then
        ShiftCycle.draw(canvas, self, TheApp and TheApp.world, TheApp)
        Popups.draw(self, canvas)
      end
      return orig(self, canvas, x, y, ...)
    end, MOD_ID)
  end

  -- 1b. Night Shift Bonus Mode: 0.80x patient arrivals & +15% Doctor/Nurse fatigue
  ModLoader.wrapMethod(World, "updateSpawnDates", function(orig, self, ...)
    if ShiftCycle.isNightBonusActive(self) and self.spawn_rate and self.spawn_rate > 0 then
      local saved_rate = self.spawn_rate
      self.spawn_rate = saved_rate * 0.80
      local ok, r1, r2, r3 = pcall(orig, self, ...)
      self.spawn_rate = saved_rate
      if not ok then error(r1, 0) end
      return r1, r2, r3
    end
    return orig(self, ...)
  end, MOD_ID)

  ModLoader.wrapMethod(Staff, "tire", function(orig, self, amount, ...)
    local w = self.world or (self.hospital and self.hospital.world)
    if amount and amount == amount and amount > 0
        and (class.is(self, Doctor) or class.is(self, Nurse))
        and self.hospital and self.hospital:isPlayerHospital()
        and ShiftCycle.isNightBonusActive(w) then
      amount = amount * 1.15
    end
    return orig(self, amount, ...)
  end, MOD_ID)

  -- 2. Cash payouts (Hospital:receiveMoneyForTreatment) + combined "+$450 CURED!" inside Patient:treatDisease
  -- Measures actual casebook.money_earned delta so Rush bonuses (Insurance Boom,
  -- Flu Surge, VIP Insurance Deals) are reflected accurately regardless of wrap order!
  if Patient.treatDisease then
    ModLoader.wrapMethod(Patient, "treatDisease", function(orig, self, ...)
      in_treat_disease[self] = true
      pending_cure_payout[self] = nil
      local ok, r1, r2 = pcall(orig, self, ...)
      in_treat_disease[self] = nil
      local leftover = pending_cure_payout[self]
      pending_cure_payout[self] = nil
      -- If patient paid but did NOT get cured (e.g. failed treatment), show honest payout without "CURED!"
      if leftover and leftover > 0 then
        Popups.spawn({
          text = "+$" .. Popups.formatNumber(leftover),
          color = "mint",
          entity = self,
          category = "cash",
        })
      end
      if not ok then error(r1, 0) end
      return r1, r2
    end, MOD_ID)
  end

  ModLoader.wrapMethod(Hospital, "receiveMoneyForTreatment", function(orig, self, patient, ...)
    local casebook = nil
    local earned_before = nil
    local pre_amount = 0
    local is_cure = false
    if self:isPlayerHospital() and patient and not (self.world and self.world.free_build_mode) then
      local disease_id = patient:getTreatmentDiseaseId()
      casebook = disease_id and self.disease_casebook and self.disease_casebook[disease_id]
      if casebook then
        is_cure = not casebook.pseudo
        if type(casebook.money_earned) == "number" then
          earned_before = casebook.money_earned
        end
        pre_amount = (patient.pay_amount and patient.pay_amount > 0)
            and patient.pay_amount or self:getTreatmentPrice(disease_id)
        -- Night Shift Bonus Mode: +25% on emergency & night cure payouts
        if ShiftCycle.isNightBonusActive(self.world) and (is_cure or patient.is_emergency) and pre_amount > 0 then
          patient.pay_amount = math.ceil(pre_amount * 1.25)
          pre_amount = patient.pay_amount
        end
      end
    end
    local r1, r2 = orig(self, patient, ...)
    if self.world and self.world.free_build_mode then
      return r1, r2
    end
    local final_amount = 0
    if casebook and earned_before ~= nil then
      final_amount = (casebook.money_earned or earned_before) - earned_before
    end
    if final_amount <= 0 and pre_amount > 0 and (not casebook or earned_before == nil) then
      final_amount = pre_amount
    end
    if final_amount and final_amount > 0 then
      if is_cure and in_treat_disease[patient] then
        -- Hold briefly for Patient:cure() inside treatDisease() to combine into "+$450 CURED!"
        pending_cure_payout[patient] = final_amount
      else
        Popups.spawn({
          text = "+$" .. Popups.formatNumber(final_amount),
          color = is_cure and "green" or "mint",
          entity = patient,
          category = "cash",
        })
      end
    end
    return r1, r2
  end, MOD_ID)

  -- 3. Successful patient cure (Patient:cure) - combines payout into "+$450 CURED!" when inside treatDisease
  ModLoader.wrapMethod(Patient, "cure", function(orig, self, ...)
    local was_cured = self.cured == true
    local r1, r2 = orig(self, ...)
    if not was_cured and self.cured and not cured_popped[self]
        and self.hospital and self.hospital:isPlayerHospital() then
      cured_popped[self] = true
      local paid = pending_cure_payout[self]
      pending_cure_payout[self] = nil
      local label = (paid and paid > 0)
        and ("+$" .. Popups.formatNumber(paid) .. " CURED!")
        or "CURED!"
      Popups.spawn({
        text = label,
        color = "green",
        entity = self,
        category = "cash",
      })
    end
    return r1, r2
  end, MOD_ID)

  -- 4. Machine repaired (Machine:machineRepaired)
  ModLoader.wrapMethod(Machine, "machineRepaired", function(orig, self, room, strength_reducible, ...)
    local r1, r2 = orig(self, room, strength_reducible, ...)
    if self.hospital and self.hospital:isPlayerHospital() then
      Popups.spawn({
        text = "REPAIRED!",
        color = "cyan",
        entity = self,
        category = "repairs",
      })
    end
    return r1, r2
  end, MOD_ID)

  -- 5. Doctor promotion & specialist graduation (Doctor:updateSkill)
  ModLoader.wrapMethod(Doctor, "updateSkill", function(orig, self, trait, amount, ...)
    local prof = self.profile
    local was_junior = prof and prof.is_junior
    local was_cons = prof and prof.is_consultant
    local was_surg = prof and (prof.is_surgeon or 0) >= 1.0
    local was_psych = prof and (prof.is_psychiatrist or 0) >= 1.0
    local was_rsch = prof and (prof.is_researcher or 0) >= 1.0

    local r1, r2 = orig(self, trait, amount, ...)

    if prof and self.hospital and self.hospital:isPlayerHospital() then
      if not was_cons and prof.is_consultant then
        Popups.spawn({ text = "PROMOTED! CONSULTANT", color = "gold", entity = self, category = "staff" })
      elseif was_junior and not prof.is_junior then
        Popups.spawn({ text = "PROMOTED! DOCTOR", color = "gold", entity = self, category = "staff" })
      elseif not was_surg and (prof.is_surgeon or 0) >= 1.0 then
        Popups.spawn({ text = "QUALIFIED: SURGEON!", color = "purple", entity = self, category = "staff" })
      elseif not was_psych and (prof.is_psychiatrist or 0) >= 1.0 then
        Popups.spawn({ text = "QUALIFIED: PSYCHIATRIST!", color = "purple", entity = self, category = "staff" })
      elseif not was_rsch and (prof.is_researcher or 0) >= 1.0 then
        Popups.spawn({ text = "QUALIFIED: RESEARCHER!", color = "cyan", entity = self, category = "staff" })
      end
    end
    return r1, r2
  end, MOD_ID)

  -- 6. VIP award (Vip:onDestroy)
  ModLoader.wrapMethod(Vip, "onDestroy", function(orig, self, ...)
    local hosp = self.last_hospital
    local rating = self.vip_rating
    local reward = self.cash_reward or 0
    local is_free = self.world and self.world.free_build_mode
    local tx, ty = self.tile_x, self.tile_y
    local r1, r2 = orig(self, ...)
    if hosp and hosp:isPlayerHospital() then
      if is_free then
        Popups.spawn({ text = "VIP +20 REP!", color = "gold", tile_x = tx, tile_y = ty, category = "staff" })
      elseif rating and rating <= 7 and reward > 0 then
        Popups.spawn({
          text = "VIP +$" .. Popups.formatNumber(reward) .. "!",
          color = "gold",
          tile_x = tx,
          tile_y = ty,
          category = "staff",
        })
      end
    end
    return r1, r2
  end, MOD_ID)

  -- 7. Track external World:setSpeed calls so Turbo 5x survives Pause/Unpause & stays accurate
  ModLoader.wrapMethod(World, "setSpeed", function(orig, self, new_speed, ...)
    local r1, r2 = orig(self, new_speed, ...)
    Popups.onExternalSetSpeed(self, new_speed)
    local u = TheApp and TheApp.ui
    if u and u.getWindow then
      local dlg = u:getWindow(UIVisualJuice)
      if dlg then dlg:refresh() end
    end
    if ModLoader and ModLoader.refreshHudBar then
      ModLoader.refreshHudBar()
    end
    return r1, r2
  end, MOD_ID)
end

installHooks()

-- Infer crisp Theme Hospital category color for cross-mod events when caller omits color
local function inferCrossModColor(text)
  local up = type(text) == "string" and text:upper() or ""
  if up:find("PRIORITY", 1, true) or up:find("TRIAGE", 1, true) or up:find("CRITICAL", 1, true) then
    return "red"
  elseif up:find("AUTO-REPLACED", 1, true) or up:find("REPAIRED", 1, true) or up:find("MOVED", 1, true)
      or up:find("BLUEPRINT", 1, true) or up:find("FURNISHED", 1, true) then
    return "cyan"
  elseif up:find("+$", 1, true) or up:find("CURED", 1, true) or up:find("GRANT", 1, true) then
    return "green"
  elseif up:find("WAVE", 1, true) or up:find("MUTATOR", 1, true) or up:find("CONTRACT", 1, true)
      or up:find("PATENT", 1, true) then
    return "amber"
  end
  return "gold"
end

-- Cross-mod floating feedback event bus listener (Round 6: AUTO-REPLACED!, PRIORITY!, etc.)
ModLoader.on("floating_text", function(evt)
  if type(evt) == "string" then
    Popups.spawn({ text = evt, color = inferCrossModColor(evt), category = "cross_mod" })
  elseif type(evt) == "table" then
    Popups.spawn({
      text = evt.text,
      color = evt.color or inferCrossModColor(evt.text),
      entity = evt.entity,
      room = evt.room,
      tile_x = evt.tile_x or evt.x,
      tile_y = evt.tile_y or evt.y,
      screen = evt.screen,
      duration = evt.duration,
      category = evt.category or "cross_mod",
    })
  end
end, MOD_ID)

-- Advance popup lifetimes every frame tick (runs smoothly even during pauses)
ModLoader.on("tick", function()
  Popups.onTick()
end, MOD_ID)

ModLoader.on("save_pre", function()
  Popups.onSavePre()
end, MOD_ID)

ModLoader.on("save_post", function()
  Popups.onSavePost()
end, MOD_ID)

ModLoader.on("world_loaded", function()
  Popups.onWorldExited()
end, MOD_ID)

ModLoader.on("world_exited", function()
  Popups.onWorldExited()
  ShiftCycle.onWorldExited()
end, MOD_ID)

-- Register Ctrl+Shift+J hotkey (in-game only)
ModLoader.registerHotkey("j", { "ctrl", "shift" }, "Visual Juice Settings", function(ui)
  return toggleDialog(ui)
end, { ingame_only = true })

-- Register top-bar "Mods" menu entry
ModLoader.addMenuAction("Visual Juice (Ctrl+Shift+J)", function(ui)
  toggleDialog(ui)
end)

-- Register Speed & 1-click Turbo 5x pills on the shared UICorsixQuickBar (top-left)
if ModLoader.registerHudPill then
  ModLoader.registerHudPill(MOD_ID, {
    id = "juice",
    label = "Speed: 1x",
    order = 60,
    get_text = function()
      local mode = Popups.getSpeedMode()
      if mode == "turbo" then return "Speed: 5x" end
      if mode == "slow" then return "Speed: Slow" end
      if mode == "paused" then return "Speed: Pause" end
      return "Speed: 1x"
    end,
    get_alert = function()
      local mode = Popups.getSpeedMode()
      if mode == "turbo" then return "amber" end
      if mode == "slow" then return "active" end
      return false
    end,
    tooltip = function(_, world)
      local sm = ShiftCycle.getMode()
      local sh = ShiftCycle.getCurrentShift(world)
      local shift_str = sm.id == "off" and "Shift OFF"
        or (sh.label .. (sm.id == "night_bonus" and sh.id == "night" and " (Bonus +25%)" or ""))
      return "Visual Juice & Speed (Ctrl+Shift+J) - " .. shift_str .. ". Click for settings."
    end,
    on_click = function(ui)
      toggleDialog(ui)
    end,
  })

  ModLoader.registerHudPill(MOD_ID, {
    id = "turbo_5x",
    label = "5x",
    order = 65,
    get_text = function()
      return Popups.getSpeedMode() == "turbo" and "5x ON" or "5x"
    end,
    get_alert = function()
      return Popups.getSpeedMode() == "turbo" and "gold" or false
    end,
    tooltip = function()
      if Popups.getSpeedMode() == "turbo" then
        return "Turbo 5x Speed Active - Click to return to Normal speed."
      end
      return "Click to toggle Turbo 5x speed in 1 click!"
    end,
    on_click = function(ui)
      local next_mode = Popups.getSpeedMode() == "turbo" and "normal" or "turbo"
      Popups.setSpeedMode(next_mode, ui)
      local u = ui or (TheApp and TheApp.ui)
      if u and u.getWindow then
        local dlg = u:getWindow(UIVisualJuice)
        if dlg then dlg:refresh() end
      end
    end,
  })
end

ModLoader.log(MOD_ID, "Visual Juice & Feedback v1.0.0 initialized (press Ctrl+Shift+J in-game).")
