-- Living Staff: Sleek Compact Docked Trait, Bio, Career & Action Companion Card
-- Supports three native CorsixTH dialogs:
--   1. UIHireStaff ("hire", 224x182) - candidate bio, traits & bargain wage notice
--   2. UIStaff ("staff", 226x256) - live profile, career stats & 1-click actions
--   3. UIStaffManagement ("management", F3, 226x248) - live inspector tracking selected_staff
--
-- 100% strict.lua & persistance.lua compliant:
--   - mod_transient = true, zero closures on buttons/panels
--   - Uses ModLoader.THEME (with clean fallback) + header X dismiss button
--   - Works cleanly with ModLoader.attachDockCard (and standalone fallback)
--   - Crisp at 640x480@1x and 3840x2160@3x (ui_scale = 3)
--   - Strictly Font01V-safe ASCII (no #, /, |, [, ], <, >, ~, ^)

local Traits = ModLoader.requireModFile("living_staff", "traits.lua")
local Career = ModLoader.requireModFile("living_staff", "career.lua")
local Chemistry = ModLoader.requireModFile("living_staff", "chemistry.lua")

local M = {}

local open_hall_of_fame_fn = nil

function M.setOpenHallOfFameHandler(fn)
  open_hall_of_fame_fn = fn
end

-- Cohesive CorsixTH-harmonized palette via ModLoader.THEME (with clean fallback)
local FALLBACK_THEME = {
  bg          = { red = 154, green = 146, blue = 198 },
  header      = { red = 174, green = 166, blue = 218 },
  panel       = { red = 134, green = 126, blue = 178 },
  row         = { red = 144, green = 136, blue = 188 },
  row_alt     = { red = 133, green = 128, blue = 183 },
  inset       = { red = 118, green = 110, blue = 162 },
  btn         = { red = 154, green = 146, blue = 198 },
  btn_primary = { red = 98,  green = 158, blue = 118 },
  ok          = { red = 94,  green = 164, blue = 112 },
  warn        = { red = 204, green = 152, blue = 68  },
  danger      = { red = 198, green = 84,  blue = 90  },
  neutral     = { red = 127, green = 123, blue = 149 },
  accent      = { red = 104, green = 148, blue = 192 },
  close_btn   = { red = 186, green = 96,  blue = 102 },
}

local function getTheme()
  if ModLoader and type(ModLoader.THEME) == "table" then
    return ModLoader.THEME
  end
  return FALLBACK_THEME
end

local col_legacy  = { red = 128, green = 92,  blue = 168 }
local col_synergy = { red = 62,  green = 132, blue = 128 }

-- Handyman priority presets (Font01V-safe, zero slashes)
local HANDYMAN_MODES = {
  {
    id = "balanced",
    label = "Prio: Balanced",
    tooltip = "Cycle Handyman focus - Balanced: 33% Clean, 33% Water, 33% Repair",
    cleaning = 0.333,
    watering = 0.333,
    repairing = 0.334,
  },
  {
    id = "repairs",
    label = "Prio: Repairs",
    tooltip = "Cycle Handyman focus - Repairs: 60% Repair, 20% Clean, 20% Water",
    cleaning = 0.20,
    watering = 0.20,
    repairing = 0.60,
  },
  {
    id = "clean",
    label = "Prio: Clean",
    tooltip = "Cycle Handyman focus - Clean & Water: 45% Clean, 40% Water, 15% Repair",
    cleaning = 0.45,
    watering = 0.40,
    repairing = 0.15,
  },
}

local function setPanelColor(panel, col)
  if not panel or not col then return end
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

local function getLogicalScreenSize(ui)
  local app = (ui and ui.app) or rawget(_G, "TheApp")
  if app and app.config then
    local s = app.config.ui_scale or 1
    if s < 1 then s = 1 end
    local w = math.floor((app.config.width or 640) / s)
    local h = math.floor((app.config.height or 480) / s)
    return w, h
  end
  return 640, 480
end

local function getHireCandidateProfile(hire_win)
  if not hire_win or hire_win.closed then
    return nil
  end
  local cat = hire_win.category
  local idx = hire_win.current_index
  local world = hire_win.world
  if not cat or not idx or not world or not world.available_staff then
    return nil
  end
  local pool = world.available_staff[cat]
  if type(pool) ~= "table" then
    return nil
  end
  return pool[idx]
end

local function getManagementSelectedStaff(mgmt_win)
  if not mgmt_win or mgmt_win.closed then
    return nil
  end
  local cat = mgmt_win.category
  local idx = mgmt_win.selected_staff
  local map = mgmt_win.staff_members
  if not cat or not idx or type(map) ~= "table" then
    return nil
  end
  local list = map[cat]
  if type(list) ~= "table" then
    return nil
  end
  local staff = list[idx]
  if type(staff) ~= "table" or staff.fired or staff.dead or staff.going_home then
    return nil
  end
  return staff
end

--------------------------------------------------------------------------------
-- Actionable Staff Control Helpers (Training, Rest, Handyman Priority, Desk)
--------------------------------------------------------------------------------

local function getHandymanModeIndex(staff)
  if not staff then return 1 end
  local get_p = staff.getPriority or staff.getAttribute
  if type(get_p) ~= "function" then return 1 end
  local rep = tonumber(get_p(staff, "repairing")) or 0.333
  local cln = tonumber(get_p(staff, "cleaning")) or 0.333
  local wat = tonumber(get_p(staff, "watering")) or 0.333
  if rep >= 0.50 then
    return 2 -- Repairs
  elseif cln >= 0.40 and wat >= 0.35 then
    return 3 -- Clean & Water
  end
  return 1 -- Balanced
end

local function findBestTrainingRoom(staff)
  if not staff or not staff.hospital or not staff.hospital.world then
    return nil, "No hospital"
  end
  local world = staff.hospital.world
  if type(world.rooms) ~= "table" then
    return nil, "Build a Training Room first"
  end
  local is_con = staff.profile and staff.profile.is_consultant
  local best_room = nil
  local best_score = -1

  for _, room in pairs(world.rooms) do
    if room and room.hospital == staff.hospital and room.built and room.is_active
        and not room.crashed and room.room_info and room.room_info.id == "training" then
      if is_con then
        if not room.staff_member then
          best_room = room
          break
        end
      else
        local fits = true
        if type(room.staffFitsInRoom) == "function" then
          local ok, res = pcall(room.staffFitsInRoom, room, staff)
          if ok and res == false then
            fits = false
          end
        end
        if fits then
          local score = room.staff_member and 10 or 1
          if score > best_score then
            best_score = score
            best_room = room
          end
        end
      end
    end
  end

  if not best_room then
    if is_con then
      return nil, "No open Training Room needs a Consultant"
    end
    return nil, "No Training Room with open seats"
  end
  return best_room, nil
end

function M.sendDoctorToTraining(staff, ui)
  if not staff or staff.fired or staff.dead or staff.going_home or staff.pickup then
    return false, "Staff unavailable"
  end
  local cur_room = staff.getRoom and staff:getRoom() or staff.in_room
  if cur_room and cur_room.room_info then
    if cur_room.room_info.id == "training" then
      return false, "Already in Training Room"
    end
    if cur_room.room_info.id == "operating_theatre" then
      return false, "Busy in Operating Theatre"
    end
  end
  if staff.dealing_with_patient or (cur_room and cur_room.getPatient and cur_room:getPatient()) then
    return false, "Finish current patient first"
  end

  local room, err = findBestTrainingRoom(staff)
  if not room then
    return false, err
  end

  if type(room.createEnterAction) ~= "function" then
    return false, "Cannot enter room"
  end

  if cur_room and type(cur_room.createLeaveAction) == "function" then
    cur_room.staff_leaving = true
    staff:setNextAction(cur_room:createLeaveAction())
    staff:queueAction(room:createEnterAction(staff))
  else
    staff:setNextAction(room:createEnterAction(staff))
  end

  local S = rawget(_G, "_S")
  if S and S.dynamic_info and S.dynamic_info.staff and S.dynamic_info.staff.actions
      and S.dynamic_info.staff.actions.heading_for and staff.setDynamicInfoText then
    pcall(staff.setDynamicInfoText, staff, S.dynamic_info.staff.actions.heading_for:format(room.room_info.name))
  end
  if ModLoader and type(ModLoader.emit) == "function" then
    ModLoader.emit("floating_text", { entity = staff, text = "TRAINING!", color = "cyan" })
  end
  return true, nil
end

function M.sendStaffToRest(staff, ui)
  if not staff or staff.fired or staff.dead or staff.going_home or staff.pickup then
    return false, "Staff unavailable"
  end
  local cls = Traits.normalizeClass(staff.profile and staff.profile.humanoid_class)
  if cls == "Receptionist" then
    return false, "Receptionists do not need rest"
  end
  if staff.isResting and staff:isResting() then
    return false, "Already resting in Staff Room"
  end
  if staff.going_to_staffroom then
    return false, "Already heading to Staff Room"
  end
  local cur_room = staff.getRoom and staff:getRoom() or staff.in_room
  if cur_room and cur_room.room_info and cur_room.room_info.id == "operating_theatre" then
    return false, "Busy in Operating Theatre"
  end
  if staff.dealing_with_patient or (cur_room and cur_room.getPatient and cur_room:getPatient()) then
    return false, "Finish current patient first"
  end

  local world = staff.world or (staff.hospital and staff.hospital.world)
  local built_sr = false
  if world and type(world.rooms) == "table" then
    for _, r in pairs(world.rooms) do
      if r and r.hospital == staff.hospital and r.built and r.is_active
          and not r.crashed and r.room_info and r.room_info.id == "staff_room" then
        built_sr = true
        break
      end
    end
  end

  local has_sr = built_sr
  if world and type(world.findRoomNear) == "function" then
    local ok, sr = pcall(world.findRoomNear, world, staff, "staff_room")
    if ok and sr ~= nil then
      has_sr = true
    elseif built_sr then
      return false, "Staff Room unreachable"
    else
      has_sr = false
    end
  end
  if not has_sr then
    return false, "Build a Staff Room first"
  end

  if type(staff.goToStaffRoom) ~= "function" then
    return false, "Cannot go to Staff Room"
  end
  staff:goToStaffRoom()
  if ModLoader and type(ModLoader.emit) == "function" then
    ModLoader.emit("floating_text", { entity = staff, text = "RESTING!", color = "cyan" })
  end
  return true, nil
end

function M.cycleHandymanPriority(staff)
  if not staff or staff.fired or staff.dead or staff.going_home then
    return nil
  end
  local cls = Traits.normalizeClass(staff.profile and staff.profile.humanoid_class)
  if cls ~= "Handyman" then
    return nil
  end
  local cur_idx = getHandymanModeIndex(staff)
  local next_idx = (cur_idx % #HANDYMAN_MODES) + 1
  local mode = HANDYMAN_MODES[next_idx]
  if type(staff.setPriority) == "function" then
    staff:setPriority("cleaning", mode.cleaning)
    staff:setPriority("watering", mode.watering)
    staff:setPriority("repairing", mode.repairing)
  elseif type(staff.attributes) == "table" then
    staff.attributes["cleaning"] = mode.cleaning
    staff.attributes["watering"] = mode.watering
    staff.attributes["repairing"] = mode.repairing
  end
  return mode
end

--------------------------------------------------------------------------------
-- UIStaffTraitCard Class
--------------------------------------------------------------------------------

class "UIStaffTraitCard" (UIResizable)

---@type UIStaffTraitCard
local UIStaffTraitCard = _G["UIStaffTraitCard"]

function UIStaffTraitCard:UIStaffTraitCard(ui, mode, host_window, managed_by_loader)
  local T = getTheme()
  local is_staff = (mode == "staff")
  local is_mgmt = (mode == "management")
  local w = (is_staff or is_mgmt) and 226 or 224
  local h
  if is_staff then
    h = 256
  elseif is_mgmt then
    h = 248
  else
    h = 182
  end
  self:UIResizable(ui, w, h, T.bg)

  self.ui = ui
  self.mode = is_staff and "staff" or (is_mgmt and "management" or "hire")
  self.host_window = host_window
  self.managed_by_loader = managed_by_loader == true
  self.mod_transient = true
  self.esc_closes = false
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self.last_host_x = nil
  self.last_host_y = nil
  self.last_profile_key = nil
  self.last_staff_ref = nil
  self.refresh_ticks = 0

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.card_font = font

  local inner_w = w - 16
  local half_w = math.floor((inner_w - 4) / 2)
  local close_w = 20
  local hdr_w = inner_w - close_w - 4

  -- Shared Header + Compact X Dismiss Button (zero closures!)
  self.hdr_panel = self:addBevelPanel(8, 6, hdr_w, 18, T.header)
  self.hdr_panel:setLabel(
    is_staff and "STAFF PROFILE" or (is_mgmt and "STAFF INSPECTOR" or "APPLICANT TRAITS"),
    font, "center"
  ):setAutoClip(true)
  self.hdr_panel.lowered = true

  local close_panel = self:addBevelPanel(8 + hdr_w + 4, 6, close_w, 18, T.close_btn)
  close_panel:setLabel("X", font, "center")
  self.close_btn = close_panel:makeButton(0, 0, close_w, 18, nil, self.close)
  self.close_btn:setTooltip("Dismiss Living Staff side card")

  if is_staff then
    -- Medal badge bar (y = 27, h = 18)
    self.medal_panel = self:addBevelPanel(8, 27, inner_w, 18, T.panel)
    self.medal_panel:setLabel("", font, "center"):setAutoClip(true)
    self.medal_panel.lowered = true

    -- Compact Bio strip (y = 48, h = 18)
    self.bio_panel = self:addBevelPanel(8, 48, inner_w, 18, T.inset)
    self.bio_panel:setLabel("", font, "center"):setAutoClip(true)
    self.bio_panel.lowered = true

    -- Mentor Legacy / Chemistry / Synergy strip (y = 69, h = 18)
    self.legacy_panel = self:addBevelPanel(8, 69, inner_w, 18, T.panel)
    self.legacy_panel:setLabel("", font, "center"):setAutoClip(true)
    self.legacy_panel.lowered = true

    -- Single-Row Color-Coded Trait Badges (y = 91, y = 114, h = 20; full text on hover tooltip)
    self.trait1_panel = self:addBevelPanel(8, 91, inner_w, 20, T.neutral)
    self.trait1_panel:setLabel("", font, "center"):setAutoClip(true)
    self.trait1_panel.lowered = true
    self.trait1_title = self.trait1_panel

    self.trait2_panel = self:addBevelPanel(8, 114, inner_w, 20, T.neutral)
    self.trait2_panel:setLabel("", font, "center"):setAutoClip(true)
    self.trait2_panel.lowered = true
    self.trait2_title = self.trait2_panel

    -- Compact 2-Row Career Summary (y = 138, y = 160, h = 19)
    self.stat_tiles = {}
    self.stat_tiles[1] = self:addBevelPanel(8, 138, half_w, 19, T.inset)
    self.stat_tiles[2] = self:addBevelPanel(8 + half_w + 4, 138, half_w, 19, T.inset)
    self.stat_tiles[3] = self:addBevelPanel(8, 160, half_w, 19, T.inset)
    self.stat_tiles[4] = self:addBevelPanel(8 + half_w + 4, 160, half_w, 19, T.inset)
    for i = 1, 4 do
      self.stat_tiles[i]:setLabel("", font, "center"):setAutoClip(true)
      self.stat_tiles[i].lowered = true
    end

    -- Class-Specific Action Row (y = 184, h = 21): zero closures!
    self.status_full_panel = self:addBevelPanel(8, 184, inner_w, 21, T.panel)
    self.status_full_panel:setLabel("", font, "center"):setAutoClip(true)
    self.status_full_panel.lowered = true
    self.status_full_panel:setVisible(false)

    self.act1_panel = self:addBevelPanel(8, 184, half_w, 21, T.accent)
    self.act1_panel:setLabel("", font, "center"):setAutoClip(true)
    self.act1_btn = self.act1_panel:makeButton(0, 0, half_w, 21, nil, self.onPrimaryAction)

    self.act2_panel = self:addBevelPanel(8 + half_w + 4, 184, half_w, 21, T.btn)
    self.act2_panel:setLabel("Send Rest", font, "center"):setAutoClip(true)
    self.act2_btn = self.act2_panel:makeButton(0, 0, half_w, 21, nil, self.onRestAction)
    self.act2_btn:setTooltip("Send this employee to rest in a built Staff Room")

    -- Commendation & Honorific Row (y = 208, h = 21): zero closures!
    self.bonus_panel = self:addBevelPanel(8, 208, half_w, 21, T.warn)
    self.bonus_panel:setLabel("Bonus $250", font, "center"):setAutoClip(true)
    self.bonus_btn = self.bonus_panel:makeButton(0, 0, half_w, 21, nil, self.onAwardCommendation)
    self.bonus_btn:setTooltip("Award $250 Gold Bonus & Commendation (+35% happiness, logs in career)")

    self.title_panel = self:addBevelPanel(8 + half_w + 4, 208, half_w, 21, T.accent)
    self.title_panel:setLabel("Title: None", font, "center"):setAutoClip(true)
    self.title_btn = self.title_panel:makeButton(0, 0, half_w, 21, nil, self.onCycleHonorific)
    self.title_btn:setTooltip("Cycle custom honorific nickname shown on profile and Hall of Fame")

    -- Hall of Fame Button (y = 232, h = 19)
    local btn_panel = self:addBevelPanel(8, 232, inner_w, 19, T.btn_primary)
    btn_panel:setLabel("Hall of Fame (Ctrl+Shift+T)", font, "center"):setAutoClip(true)
    btn_panel:makeButton(0, 0, inner_w, 19, nil, self.onOpenHallOfFame)
      :setTooltip("Open the Living Staff Roster and Hall of Fame window")

  elseif is_mgmt then
    -- UIStaffManagement (F3) Compact Live Inspector Layout (226x248)
    self.name_panel = self:addBevelPanel(8, 27, inner_w, 18, T.panel)
    self.name_panel:setLabel("Select an employee", font, "center"):setAutoClip(true)
    self.name_panel.lowered = true

    self.medal_panel = self:addBevelPanel(8, 48, inner_w, 18, T.panel)
    self.medal_panel:setLabel("", font, "center"):setAutoClip(true)
    self.medal_panel.lowered = true

    self.bio_panel = self:addBevelPanel(8, 69, inner_w, 18, T.inset)
    self.bio_panel:setLabel("Click any row to inspect traits.", font, "center"):setAutoClip(true)
    self.bio_panel.lowered = true

    self.legacy_panel = self:addBevelPanel(8, 90, inner_w, 18, T.panel)
    self.legacy_panel:setLabel("Mentor Legacy & Chemistry", font, "center"):setAutoClip(true)
    self.legacy_panel.lowered = true

    -- Single-Row Color-Coded Trait Badges (y = 112, y = 135, h = 20)
    self.trait1_panel = self:addBevelPanel(8, 112, inner_w, 20, T.neutral)
    self.trait1_panel:setLabel("", font, "center"):setAutoClip(true)
    self.trait1_panel.lowered = true
    self.trait1_title = self.trait1_panel

    self.trait2_panel = self:addBevelPanel(8, 135, inner_w, 20, T.neutral)
    self.trait2_panel:setLabel("", font, "center"):setAutoClip(true)
    self.trait2_panel.lowered = true
    self.trait2_title = self.trait2_panel

    -- Compact 2-Row Career Summary (y = 160, y = 185, h = 22)
    self.stat_tiles = {}
    self.stat_tiles[1] = self:addBevelPanel(8, 160, half_w, 22, T.inset)
    self.stat_tiles[2] = self:addBevelPanel(8 + half_w + 4, 160, half_w, 22, T.inset)
    self.stat_tiles[3] = self:addBevelPanel(8, 185, half_w, 22, T.inset)
    self.stat_tiles[4] = self:addBevelPanel(8 + half_w + 4, 185, half_w, 22, T.inset)
    for i = 1, 4 do
      self.stat_tiles[i]:setLabel("", font, "center"):setAutoClip(true)
      self.stat_tiles[i].lowered = true
    end

    -- Open Hall of Fame button (y = 214, h = 24)
    local btn_panel = self:addBevelPanel(8, 214, inner_w, 24, T.btn_primary)
    btn_panel:setLabel("Hall of Fame (Ctrl+Shift+T)", font, "center"):setAutoClip(true)
    btn_panel:makeButton(0, 0, inner_w, 24, nil, self.onOpenHallOfFame)
      :setTooltip("Close Staff List and open the Living Staff Hall of Fame")

  else
    -- Compact Hire Mode Layout (224x182)
    self.candidate_panel = self:addBevelPanel(8, 28, inner_w, 18, T.panel)
    self.candidate_panel:setLabel("Select a staff category", font, "center"):setAutoClip(true)
    self.candidate_panel.lowered = true

    self.bio_panel = self:addBevelPanel(8, 49, inner_w, 18, T.inset)
    self.bio_panel:setLabel("Pick a role to meet applicants.", font, "center"):setAutoClip(true)
    self.bio_panel.lowered = true

    -- Single-Row Color-Coded Trait Badges (y = 72, y = 98, h = 22)
    self.trait1_panel = self:addBevelPanel(8, 72, inner_w, 22, T.neutral)
    self.trait1_panel:setLabel("", font, "center"):setAutoClip(true)
    self.trait1_panel.lowered = true
    self.trait1_title = self.trait1_panel

    self.trait2_panel = self:addBevelPanel(8, 98, inner_w, 22, T.neutral)
    self.trait2_panel:setLabel("", font, "center"):setAutoClip(true)
    self.trait2_panel.lowered = true
    self.trait2_title = self.trait2_panel

    -- Compact Bargain / Summary Footer (y = 126, h = 46)
    self.footer_panel = self:addBevelPanel(8, 126, inner_w, 46, T.inset)
    self.footer_panel:setLabel({ "Hover trait badges for details", "Traits persist across saves" }, font, "center")
    self.footer_panel.lowered = true
  end

  if not self.managed_by_loader then
    self:syncPosition()
  end
  self:refreshContent()
end

function UIStaffTraitCard:syncPosition()
  local host = self.host_window
  local sw, sh = getLogicalScreenSize(self.ui)
  local margin = 12
  local top_margin = (ModLoader and ModLoader.getHudSafeTopY and ModLoader.getHudSafeTopY(self.ui)) or 26
  local bottom_margin = 56
  local gap = 10
  local x, y

  if host and type(host.x) == "number" and type(host.y) == "number" then
    local hw = host.width or 220
    local left_x = host.x - self.width - gap
    local right_x = host.x + hw + gap
    local left_fits = (left_x >= margin)
    local right_fits = (right_x + self.width <= sw - margin)

    if self.mode == "staff" then
      if left_fits then
        x = left_x
      elseif right_fits then
        x = right_x
      else
        local space_left = host.x - margin
        local space_right = (sw - margin) - (host.x + hw)
        x = (space_right >= space_left) and (sw - self.width - margin) or margin
      end
      y = host.y + 4
    else
      if right_fits then
        x = right_x
      elseif left_fits then
        x = left_x
      else
        local space_left = host.x - margin
        local space_right = (sw - margin) - (host.x + hw)
        x = (space_right >= space_left) and (sw - self.width - margin) or margin
      end
      y = host.y + 6
    end
    self.last_host_x = host.x
    self.last_host_y = host.y
  else
    x = math.floor((sw - self.width) / 2)
    y = top_margin + 12
  end

  if x < margin then x = margin end
  if x + self.width > sw - margin then x = math.max(margin, sw - self.width - margin) end
  if y < top_margin then y = top_margin end
  if y + self.height > sh - bottom_margin then
    y = math.max(top_margin, sh - self.height - bottom_margin)
  end

  self:setPosition(x, y)
end

local function applyTraitBadge(panel, def, empty_label, empty_tip)
  local T = getTheme()
  if def then
    setPanelColor(panel, def.accent or T.accent)
    local badge = def.badge_label or (def.name .. ": " .. (def.compact_effect or def.short_effect or ""))
    panel:setLabel(badge)
    local kind = def.drawback and " (Quirk)" or ""
    panel:setTooltip(def.name .. kind .. " - " .. (def.detail or def.short_effect or ""))
  else
    setPanelColor(panel, T.neutral)
    panel:setLabel(empty_label)
    panel:setTooltip(empty_tip or "")
  end
end

local function populateLegacyBanner(panel, staff, rec)
  if not panel then return end
  local T = getTheme()
  if rec and rec.is_protege and rec.trained_by then
    setPanelColor(panel, col_legacy)
    panel:setLabel("Trained by " .. rec.trained_by .. " (+15%)")
    panel:setTooltip("Mentor Protege: permanent +15% diagnosis certainty and cure confidence.")
    return
  end
  if rec and rec.chemistry_note and rec.chemistry_note ~= "" then
    setPanelColor(panel, col_synergy)
    panel:setLabel(rec.chemistry_note)
    panel:setTooltip("Staff Chemistry Note: " .. rec.chemistry_note)
    return
  end
  if staff and staff.hospital then
    local cls = Traits.normalizeClass(staff.profile and staff.profile.humanoid_class)
    if (cls == "Doctor" or cls == "Nurse") and Chemistry.isBedsideDreamTeamActive(staff.hospital)
        and (Traits.hasTrait(staff, "bedside_manner") or Traits.hasTrait(staff, "angel_of_mercy")) then
      setPanelColor(panel, col_synergy)
      panel:setLabel("Synergy: Bedside Dream Team!")
      panel:setTooltip("Bedside Manner Doctor + Angel of Mercy Nurse: extra patient happiness on cures & wards.")
      return
    end
    if Traits.hasTrait(staff, "caffeine_fiend") then
      local day_stamp = Career.getCurrentDayStamp(staff.world or (staff.hospital and staff.hospital.world))
      if Chemistry.hasDrinksMachineSynergy(staff, day_stamp) then
        setPanelColor(panel, col_synergy)
        panel:setLabel("Synergy: Caffeine Rush Active!")
        panel:setTooltip("Nearby Drinks Machine grants extra speed and daily morale to Caffeine Fiends.")
        return
      end
    end
  end
  setPanelColor(panel, T.panel)
  panel:setLabel("Shift Rapport: Building")
  panel:setTooltip("Staff develop chemistry notes in Staff Rooms and earn Protege bonuses via training.")
end

local function populateCareerTiles(tiles, staff, rec, score)
  local cls = Traits.normalizeClass(staff.profile.humanoid_class)
  local years_str = Career.formatYearsServed(rec and rec.days_served or 0)
  if cls == "Doctor" then
    tiles[1]:setLabel("Cured: " .. tostring(rec and rec.patients_cured or 0))
    tiles[2]:setLabel("Diag: " .. tostring(rec and rec.diagnoses or 0))
    local surg = rec and rec.surgeries or 0
    local res_pts = rec and rec.research_pts or 0
    local taught = rec and rec.trainees_taught or 0
    if res_pts > 0 and surg == 0 then
      tiles[3]:setLabel("Res: " .. Career.formatResearchPts(res_pts))
    elseif taught > 0 and surg == 0 and res_pts == 0 then
      tiles[3]:setLabel("Trained: " .. tostring(taught))
    elseif surg > 0 and res_pts > 0 then
      tiles[3]:setLabel(string.format("S:%d R:%s", surg, Career.formatResearchPts(res_pts)))
    else
      tiles[3]:setLabel("Surg: " .. tostring(surg))
    end
    tiles[4]:setLabel("Served: " .. years_str)
  elseif cls == "Nurse" then
    tiles[1]:setLabel("Cured: " .. tostring(rec and rec.patients_cured or 0))
    tiles[2]:setLabel("Diag: " .. tostring(rec and rec.diagnoses or 0))
    tiles[3]:setLabel("Score: " .. tostring(score))
    tiles[4]:setLabel("Served: " .. years_str)
  elseif cls == "Handyman" then
    tiles[1]:setLabel("Repairs: " .. tostring(rec and rec.machines_repaired or 0))
    tiles[2]:setLabel("Swept: " .. tostring(rec and rec.litter_cleaned or 0))
    tiles[3]:setLabel("Plants: " .. tostring(rec and rec.plants_watered or 0))
    tiles[4]:setLabel("Served: " .. years_str)
  else
    tiles[1]:setLabel("Desk: " .. tostring(rec and rec.patients_checked_in or 0))
    tiles[2]:setLabel("VIPs: " .. tostring(rec and rec.vips_greeted or 0))
    tiles[3]:setLabel("Score: " .. tostring(score))
    tiles[4]:setLabel("Served: " .. years_str)
  end
end

function UIStaffTraitCard:refreshStaffActionRow(staff)
  local T = getTheme()
  local cls = Traits.normalizeClass(staff.profile.humanoid_class)
  if cls == "Receptionist" then
    self.act1_panel:setVisible(false)
    self.act2_panel:setVisible(false)
    self.act1_btn:enable(false)
    self.act2_btn:enable(false)
    self.status_full_panel:setVisible(true)

    local desk = staff.associated_desk
    if desk and desk.receptionist == staff then
      setPanelColor(self.status_full_panel, T.ok)
      self.status_full_panel:setLabel("Desk Status: Staffed")
    elseif desk and desk.reserved_for == staff then
      setPanelColor(self.status_full_panel, T.accent)
      self.status_full_panel:setLabel("Desk Status: Walking")
    else
      setPanelColor(self.status_full_panel, T.warn)
      self.status_full_panel:setLabel("Desk Status: Needs Desk")
    end
    return
  end

  self.status_full_panel:setVisible(false)
  self.act1_panel:setVisible(true)
  self.act2_panel:setVisible(true)

  -- Right button: Send to Rest (for Doctor, Nurse, Handyman)
  local resting = staff.isResting and staff:isResting()
  local going_sr = staff.going_to_staffroom == true
  if resting then
    setPanelColor(self.act2_panel, T.neutral)
    self.act2_panel:setLabel("Resting")
    self.act2_btn:enable(false)
  elseif going_sr then
    setPanelColor(self.act2_panel, T.neutral)
    self.act2_panel:setLabel("To Lounge")
    self.act2_btn:enable(false)
  else
    setPanelColor(self.act2_panel, T.btn)
    self.act2_panel:setLabel("Send Rest")
    self.act2_btn:enable(true)
  end

  -- Left button: class-specific primary action
  if cls == "Doctor" then
    local cur_room = staff.getRoom and staff:getRoom() or staff.in_room
    local in_train = cur_room and cur_room.room_info and cur_room.room_info.id == "training"
    if staff.profile.is_consultant then
      if in_train then
        setPanelColor(self.act1_panel, T.ok)
        self.act1_panel:setLabel("Teaching")
        self.act1_btn:enable(false)
        self.act1_btn:setTooltip("Currently teaching junior doctors in Training Room")
      else
        local tr = findBestTrainingRoom(staff)
        setPanelColor(self.act1_panel, tr and T.accent or T.neutral)
        self.act1_panel:setLabel("Teach Class")
        self.act1_btn:enable(tr ~= nil)
        self.act1_btn:setTooltip(tr and "Send Consultant to teach in Training Room" or "No Training Room needs a Consultant")
      end
    else
      if in_train then
        setPanelColor(self.act1_panel, T.ok)
        self.act1_panel:setLabel("In Training")
        self.act1_btn:enable(false)
        self.act1_btn:setTooltip("Currently training in the Training Room")
      else
        local tr = findBestTrainingRoom(staff)
        setPanelColor(self.act1_panel, tr and T.accent or T.neutral)
        self.act1_panel:setLabel("Send Train")
        self.act1_btn:enable(tr ~= nil)
        self.act1_btn:setTooltip(tr and "Send doctor to an active Training Room" or "Build a Training Room with open seats")
      end
    end
  elseif cls == "Handyman" then
    local mode = HANDYMAN_MODES[getHandymanModeIndex(staff)]
    setPanelColor(self.act1_panel, T.accent)
    self.act1_panel:setLabel(mode.label)
    self.act1_btn:enable(true)
    self.act1_btn:setTooltip(mode.tooltip)
  else
    -- Nurse: live Energy readout on left tile
    local fat = (staff.getAttribute and staff:getAttribute("fatigue")) or 0
    local energy = math.max(0, math.min(100, math.floor((1 - fat) * 100 + 0.5)))
    setPanelColor(self.act1_panel, energy < 35 and T.warn or T.panel)
    self.act1_panel:setLabel(string.format("Energy: %d%%", energy))
    self.act1_panel.lowered = true
    self.act1_btn:enable(false)
    self.act1_btn:setTooltip("Nurse remaining energy before needing Staff Room rest")
  end
end

function UIStaffTraitCard:refreshContent()
  if self.closed then
    return
  end
  local T = getTheme()

  if self.mode == "hire" then
    local profile = getHireCandidateProfile(self.host_window)
    if not profile then
      local cat = self.host_window and self.host_window.category
      self.last_profile_key = cat and ("__empty_" .. tostring(cat)) or nil
      if cat then
        local cat_label = (cat == "Handyman") and "Handymen" or (tostring(cat) .. "s")
        self.candidate_panel:setLabel("No " .. cat_label .. " Left")
        self.bio_panel:setLabel("Check back next month.")
        self.bio_panel:setTooltip("New applicants arrive each month.")
        applyTraitBadge(self.trait1_panel, nil, "Pool Empty This Month", "All applicants in this role were hired.")
        applyTraitBadge(self.trait2_panel, nil, "Try Another Category", "Switch roles on the left panel.")
        setPanelColor(self.footer_panel, T.inset)
        self.footer_panel:setLabel({ "Switch category on the left", "or wait for monthly refresh" })
      else
        self.candidate_panel:setLabel("Select a staff category")
        self.bio_panel:setLabel("Pick a role to inspect traits.")
        self.bio_panel:setTooltip("Click Doctor, Nurse, Handyman, or Receptionist.")
        applyTraitBadge(self.trait1_panel, nil, "1 to 2 Class Traits Each", "Every candidate rolls authentic traits for their role.")
        applyTraitBadge(self.trait2_panel, nil, "Hover Badges for Details", "Full trait descriptions appear on hover.")
        setPanelColor(self.footer_panel, T.inset)
        self.footer_panel:setLabel({ "Browse applicants on the left", "Traits persist across saves" })
      end
      return
    end

    Career.ensureProfileTraitsCached(profile)
    local key = Traits.getProfileKey(profile)
    self.last_profile_key = key

    local name = Traits.getFullName(profile)
    local cls = Traits.normalizeClass(profile.humanoid_class)
    local bio = Traits.getBio(profile)
    local full_cand = name .. " (" .. cls .. ")"
    self.candidate_panel:setLabel(#full_cand <= 28 and full_cand or (name .. " (" .. Traits.getShortClassLabel(cls) .. ")"))
    self.bio_panel:setLabel(bio)
    self.bio_panel:setTooltip(bio)

    local defs = Traits.getTraits(profile)
    applyTraitBadge(self.trait1_panel, defs[1], "No Trait Assigned", "")
    applyTraitBadge(self.trait2_panel, defs[2], "Single-Trait Specialist", "Focused on one core class trait.")

    local quirk = Traits.getWageDiscountTrait(profile)
    if quirk then
      setPanelColor(self.footer_panel, T.warn)
      self.footer_panel:setLabel({ "Bargain Wage: -15% off pay", quirk.quirk_hint or quirk.short_effect })
    else
      setPanelColor(self.footer_panel, T.inset)
      self.footer_panel:setLabel({ "Traits active on hire", "Earn medals via career stats" })
    end
    return
  end

  if self.mode == "management" then
    local staff = getManagementSelectedStaff(self.host_window)
    self.last_staff_ref = staff
    if not staff or not staff.profile then
      local cat = self.host_window and self.host_window.category or "Staff"
      local list = self.host_window and self.host_window.staff_members and self.host_window.staff_members[cat]
      local count = type(list) == "table" and #list or 0
      self.name_panel:setLabel(string.format("%s Roster (%d)", tostring(cat), count))
      setPanelColor(self.medal_panel, T.panel)
      self.medal_panel:setLabel("Select an employee row")
      self.bio_panel:setLabel("Click a row to inspect traits.")
      self.bio_panel:setTooltip("Click any employee row in Staff Management.")
      setPanelColor(self.legacy_panel, T.panel)
      self.legacy_panel:setLabel("Mentor Legacy & Chemistry")
      applyTraitBadge(self.trait1_panel, nil, "Living Staff Traits", "Select an employee on the left to inspect traits.")
      applyTraitBadge(self.trait2_panel, nil, "Hover Badges for Details", "Full trait effects appear on hover.")
      for i = 1, 4 do
        self.stat_tiles[i]:setLabel("--")
      end
      return
    end

    local rec = Career.getOrCreateRecord(staff)
    local score = Career.computeScore(rec)
    local medal = Career.getMedalForScore(score)
    local next_medal = Career.getNextMedal(medal)
    local cls = Traits.normalizeClass(staff.profile.humanoid_class)
    local bio = Traits.getBio(staff.profile)

    if rec and rec.honorific then
      self.name_panel:setLabel(Traits.getFullName(staff.profile) .. " - " .. rec.honorific)
    else
      local full_name = Traits.getFullName(staff.profile) .. " (" .. cls .. ")"
      self.name_panel:setLabel(#full_name <= 28 and full_name or (Traits.getFullName(staff.profile) .. " (" .. Traits.getShortClassLabel(cls) .. ")"))
    end
    setPanelColor(self.medal_panel, medal.accent)
    if next_medal then
      self.medal_panel:setLabel(string.format("%s - %d pts (Next %d)", medal.short, score, next_medal.min_score))
    else
      self.medal_panel:setLabel(string.format("%s - %d pts (MAX)", medal.short, score))
    end

    self.bio_panel:setLabel(bio)
    self.bio_panel:setTooltip(bio)
    populateLegacyBanner(self.legacy_panel, staff, rec)

    local defs = Traits.getTraits(staff.profile)
    applyTraitBadge(self.trait1_panel, defs[1], "No Trait Assigned", "")
    applyTraitBadge(self.trait2_panel, defs[2], "Single-Trait Specialist", "Focused on one core class trait.")
    populateCareerTiles(self.stat_tiles, staff, rec, score)
    return
  end

  -- Individual UIStaff mode
  local host = self.host_window
  local staff = host and host.staff
  if not staff or not staff.profile then
    return
  end

  local rec = Career.getOrCreateRecord(staff)
  local score = Career.computeScore(rec)
  local medal = Career.getMedalForScore(score)
  local next_medal = Career.getNextMedal(medal)
  local bio = Traits.getBio(staff.profile)

  if self.hdr_panel then
    if rec and rec.honorific then
      self.hdr_panel:setLabel("PROFILE - " .. rec.honorific:upper())
    else
      self.hdr_panel:setLabel("STAFF PROFILE")
    end
  end

  setPanelColor(self.medal_panel, medal.accent)
  if next_medal then
    self.medal_panel:setLabel(string.format("%s - %d pts (Next %d)", medal.short, score, next_medal.min_score))
  else
    self.medal_panel:setLabel(string.format("%s - %d pts (MAX)", medal.short, score))
  end

  self.bio_panel:setLabel(bio)
  self.bio_panel:setTooltip(bio)
  populateLegacyBanner(self.legacy_panel, staff, rec)

  local defs = Traits.getTraits(staff.profile)
  applyTraitBadge(self.trait1_panel, defs[1], "No Trait Assigned", "")
  applyTraitBadge(self.trait2_panel, defs[2], "Single-Trait Specialist", "Focused on one core class trait.")
  populateCareerTiles(self.stat_tiles, staff, rec, score)
  self:refreshStaffActionRow(staff)

  -- Refresh Commendation & Honorific Row
  if self.bonus_panel and self.bonus_btn then
    local hosp = staff.hospital or (self.ui and self.ui.hospital)
    local free_build = hosp and hosp.world and hosp.world.free_build_mode == true
    local can_afford = free_build or (hosp and (hosp.balance or 0) >= Career.COMMENDATION_COST)
    local comms = (rec and rec.commendations) or 0
    if free_build then
      self.bonus_panel:setLabel(comms > 0 and string.format("Commend x%d", comms) or "Commend Free")
    else
      self.bonus_panel:setLabel(comms > 0 and string.format("Bonus $250 x%d", comms) or "Bonus $250")
    end
    setPanelColor(self.bonus_panel, can_afford and T.warn or T.neutral)
    self.bonus_btn:enable(can_afford == true)
  end
  if self.title_panel then
    if rec and rec.honorific then
      self.title_panel:setLabel("Title: " .. rec.honorific)
    else
      self.title_panel:setLabel("Title: None")
    end
  end
end

function UIStaffTraitCard:onAwardCommendation()
  if self.mode ~= "staff" then return end
  local staff = self.host_window and self.host_window.staff
  if not staff then return end
  local hosp = staff.hospital or (self.ui and self.ui.hospital)
  local ok, res = Career.awardCommendation(staff, hosp, self.ui)
  if not ok then
    if self.ui and self.ui.playSound then self.ui:playSound("Wrong2.wav") end
    if res and ModLoader and ModLoader.notify then
      ModLoader.notify(self.ui, res)
    end
  end
  self:refreshContent()
end

function UIStaffTraitCard:onCycleHonorific()
  if self.mode ~= "staff" then return end
  local staff = self.host_window and self.host_window.staff
  if not staff then return end
  Career.cycleHonorific(staff)
  self:refreshContent()
end

function UIStaffTraitCard:onPrimaryAction()
  if self.mode ~= "staff" then return end
  local staff = self.host_window and self.host_window.staff
  if not staff or not staff.profile then return end
  local cls = Traits.normalizeClass(staff.profile.humanoid_class)
  if cls == "Doctor" then
    local ok, err = M.sendDoctorToTraining(staff, self.ui)
    if not ok then
      if self.ui and self.ui.playSound then self.ui:playSound("Wrong2.wav") end
      if err and ModLoader and ModLoader.notify then
        ModLoader.notify(self.ui, err)
      end
    end
    self:refreshContent()
  elseif cls == "Handyman" then
    M.cycleHandymanPriority(staff)
    self:refreshContent()
  end
end

function UIStaffTraitCard:onRestAction()
  if self.mode ~= "staff" then return end
  local staff = self.host_window and self.host_window.staff
  if not staff then return end
  local ok, err = M.sendStaffToRest(staff, self.ui)
  if not ok then
    if self.ui and self.ui.playSound then self.ui:playSound("Wrong2.wav") end
    if err and ModLoader and ModLoader.notify then
      ModLoader.notify(self.ui, err)
    end
  end
  self:refreshContent()
end

function UIStaffTraitCard:onOpenHallOfFame()
  local ui = self.ui
  if self.mode == "management" and self.host_window and not self.host_window.closed then
    self.host_window:close()
  end
  if type(open_hall_of_fame_fn) == "function" then
    open_hall_of_fame_fn(ui)
  end
end

function UIStaffTraitCard:onTick()
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(self.ui) then
    self:close()
    return
  end

  local host = self.host_window
  if not host or host.closed or not self.ui then
    self:close()
    return
  end

  if not self.managed_by_loader then
    local target_name = (self.mode == "staff") and "UIStaff"
      or ((self.mode == "management") and "UIStaffManagement" or "UIHireStaff")
    local target_cls = rawget(_G, target_name)
    local active_host = target_cls and self.ui.getWindow and self.ui:getWindow(target_cls) or nil
    if not active_host or active_host.closed or active_host ~= host then
      self:close()
      return
    end
    if host.x ~= self.last_host_x or host.y ~= self.last_host_y then
      self:syncPosition()
    end
  end

  if self.mode == "staff" then
    local st = host.staff
    if not st or st.fired or st.dead or st.going_home then
      self:close()
      return
    end
    self.refresh_ticks = self.refresh_ticks + 1
    if self.refresh_ticks >= 25 then
      self.refresh_ticks = 0
      self:refreshContent()
    end
  elseif self.mode == "management" then
    local cur_staff = getManagementSelectedStaff(host)
    if cur_staff ~= self.last_staff_ref then
      self:refreshContent()
    else
      self.refresh_ticks = self.refresh_ticks + 1
      if self.refresh_ticks >= 30 then
        self.refresh_ticks = 0
        self:refreshContent()
      end
    end
  else
    local profile = getHireCandidateProfile(host)
    local key
    if profile then
      key = Traits.getProfileKey(profile)
    else
      key = host.category and ("__empty_" .. tostring(host.category)) or nil
    end
    if key ~= self.last_profile_key then
      self:refreshContent()
    end
  end

  return UIResizable.onTick(self)
end

function UIStaffTraitCard:afterLoad(old, new)
  self:close()
  UIResizable.afterLoad(self, old, new)
end

--------------------------------------------------------------------------------
-- Lifecycle Controller Helpers (Zero-Orphan Management)
--------------------------------------------------------------------------------

local function getOpenCards(ui)
  if not ui then return {} end
  if ui.getWindows then
    return ui:getWindows(UIStaffTraitCard) or {}
  end
  local single = ui.getWindow and ui:getWindow(UIStaffTraitCard)
  return single and { single } or {}
end

function M.closeAll(ui, mode_filter)
  if not ui then return end
  local cards = getOpenCards(ui)
  for i = #cards, 1, -1 do
    local card = cards[i]
    if card and not card.closed and (not mode_filter or card.mode == mode_filter) then
      card:close()
    end
  end
end

function M.closeForHost(ui, host_window)
  if not ui then return end
  local cards = getOpenCards(ui)
  for i = #cards, 1, -1 do
    local card = cards[i]
    if card and not card.closed and (not host_window or card.host_window == host_window) then
      card:close()
    end
  end
end

function M.refreshForHost(ui, host_window)
  if not ui then return end
  local cards = getOpenCards(ui)
  for i = 1, #cards do
    local card = cards[i]
    if card and not card.closed and card.host_window == host_window then
      card:refreshContent()
    end
  end
end

function M.openForHire(ui, hire_window)
  if not ui or not hire_window or hire_window.closed then return nil end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return nil end
  M.closeAll(ui, "hire")
  local card = UIStaffTraitCard(ui, "hire", hire_window, false)
  return ModLoader.openWindow(ui, card)
end

function M.openForStaff(ui, staff_window)
  if not ui or not staff_window or staff_window.closed then return nil end
  if not staff_window.staff or staff_window.staff.fired or staff_window.staff.dead or staff_window.staff.going_home then
    return nil
  end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return nil end
  M.closeAll(ui, "staff")
  local card = UIStaffTraitCard(ui, "staff", staff_window, false)
  return ModLoader.openWindow(ui, card)
end

function M.openForManagement(ui, mgmt_window)
  if not ui or not mgmt_window or mgmt_window.closed then return nil end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return nil end
  M.closeAll(ui, "management")
  local card = UIStaffTraitCard(ui, "management", mgmt_window, false)
  return ModLoader.openWindow(ui, card)
end

M.UIStaffTraitCard = UIStaffTraitCard
M.HANDYMAN_MODES = HANDYMAN_MODES

return M
