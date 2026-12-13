-- Living Staff: Docked Trait, Bio & Career Companion Card for UIHireStaff and UIStaff
-- Native CorsixTH UIResizable companion dialog:
--   - mod_transient = true (auto-closed before save, re-docked cleanly on save_post)
--   - Zero closures on buttons/panels
--   - Zero orphans: tracks host window via UI hooks + onTick guard
--   - Crisp at 640x480@1x and 3840x2160@3x (ui_scale = 3)
--   - Strictly Font01V-safe ASCII (no |, /, [, ], <, >)

local Traits = ModLoader.requireModFile("living_staff", "traits.lua")
local Career = ModLoader.requireModFile("living_staff", "career.lua")

local M = {}

local open_hall_of_fame_fn = nil

function M.setOpenHallOfFameHandler(fn)
  open_hall_of_fame_fn = fn
end

-- Palette
local col_bg = { red = 48, green = 62, blue = 84 }
local col_header = { red = 66, green = 88, blue = 122 }
local col_sub = { red = 58, green = 74, blue = 102 }
local col_bio = { red = 44, green = 56, blue = 78 }
local col_tile = { red = 40, green = 52, blue = 72 }
local col_muted = { red = 70, green = 78, blue = 96 }
local col_btn = { red = 78, green = 116, blue = 166 }
local col_bargain = { red = 152, green = 106, blue = 44 }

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

--------------------------------------------------------------------------------
-- UIStaffTraitCard Class
--------------------------------------------------------------------------------

class "UIStaffTraitCard" (UIResizable)

---@type UIStaffTraitCard
local UIStaffTraitCard = _G["UIStaffTraitCard"]

function UIStaffTraitCard:UIStaffTraitCard(ui, mode, host_window)
  local is_staff = (mode == "staff")
  local w = is_staff and 268 or 264
  local h = is_staff and 318 or 236
  self:UIResizable(ui, w, h, col_bg)

  self.ui = ui
  self.mode = is_staff and "staff" or "hire"
  self.host_window = host_window
  self.mod_transient = true
  self.esc_closes = false
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self.last_host_x = nil
  self.last_host_y = nil
  self.last_profile_key = nil
  self.refresh_ticks = 0

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.card_font = font

  local inner_w = w - 16

  if is_staff then
    -- Header
    local hdr = self:addBevelPanel(8, 8, inner_w, 20, col_header)
    hdr:setLabel("LIVING STAFF PROFILE", font, "center"):setAutoClip(true)
    hdr.lowered = true

    -- Medal badge bar
    self.medal_panel = self:addBevelPanel(8, 32, inner_w, 22, col_sub)
    self.medal_panel:setLabel("", font, "center"):setAutoClip(true)
    self.medal_panel.lowered = true

    -- Bullfrog Personality Bio
    self.bio_panel = self:addBevelPanel(8, 58, inner_w, 22, col_bio)
    self.bio_panel:setLabel("", font, "center"):setAutoClip(true)
    self.bio_panel.lowered = true

    -- Trait 1
    self.trait1_title = self:addBevelPanel(8, 84, inner_w, 20, col_muted)
    self.trait1_title:setLabel("", font, "center"):setAutoClip(true)
    self.trait1_desc = self:addBevelPanel(8, 106, inner_w, 30, col_tile)
    self.trait1_desc:setLabel({ "", "" }, font, "center")
    self.trait1_desc.lowered = true

    -- Trait 2
    self.trait2_title = self:addBevelPanel(8, 140, inner_w, 20, col_muted)
    self.trait2_title:setLabel("", font, "center"):setAutoClip(true)
    self.trait2_desc = self:addBevelPanel(8, 162, inner_w, 30, col_tile)
    self.trait2_desc:setLabel({ "", "" }, font, "center")
    self.trait2_desc.lowered = true

    -- Career stats section
    local shdr = self:addBevelPanel(8, 196, inner_w, 18, col_header)
    shdr:setLabel("CAREER STATS", font, "center"):setAutoClip(true)
    shdr.lowered = true

    local half_w = math.floor((inner_w - 4) / 2)
    self.stat_tiles = {}
    self.stat_tiles[1] = self:addBevelPanel(8, 218, half_w, 26, col_tile)
    self.stat_tiles[2] = self:addBevelPanel(8 + half_w + 4, 218, half_w, 26, col_tile)
    self.stat_tiles[3] = self:addBevelPanel(8, 248, half_w, 26, col_tile)
    self.stat_tiles[4] = self:addBevelPanel(8 + half_w + 4, 248, half_w, 26, col_tile)
    for i = 1, 4 do
      self.stat_tiles[i]:setLabel("", font, "center"):setAutoClip(true)
      self.stat_tiles[i].lowered = true
    end

    -- Open Hall of Fame button (zero closures)
    local btn_panel = self:addBevelPanel(8, 282, inner_w, 26, col_btn)
    btn_panel:setLabel("Hall of Fame (Ctrl+Shift+T)", font, "center"):setAutoClip(true)
    btn_panel:makeButton(0, 0, inner_w, 26, nil, self.onOpenHallOfFame)
      :setTooltip("Open the Living Staff Roster and Hall of Fame window")
  else
    -- Hire mode layout
    local hdr = self:addBevelPanel(8, 8, inner_w, 20, col_header)
    hdr:setLabel("LIVING STAFF - TRAITS", font, "center"):setAutoClip(true)
    hdr.lowered = true

    self.candidate_panel = self:addBevelPanel(8, 32, inner_w, 20, col_sub)
    self.candidate_panel:setLabel("Select a staff category", font, "center"):setAutoClip(true)
    self.candidate_panel.lowered = true

    -- Bullfrog Personality Bio
    self.bio_panel = self:addBevelPanel(8, 56, inner_w, 22, col_bio)
    self.bio_panel:setLabel("Pick a role to meet applicants.", font, "center"):setAutoClip(true)
    self.bio_panel.lowered = true

    -- Trait 1
    self.trait1_title = self:addBevelPanel(8, 82, inner_w, 20, col_muted)
    self.trait1_title:setLabel("", font, "center"):setAutoClip(true)
    self.trait1_desc = self:addBevelPanel(8, 104, inner_w, 30, col_tile)
    self.trait1_desc:setLabel({ "", "" }, font, "center")
    self.trait1_desc.lowered = true

    -- Trait 2
    self.trait2_title = self:addBevelPanel(8, 138, inner_w, 20, col_muted)
    self.trait2_title:setLabel("", font, "center"):setAutoClip(true)
    self.trait2_desc = self:addBevelPanel(8, 160, inner_w, 30, col_tile)
    self.trait2_desc:setLabel({ "", "" }, font, "center")
    self.trait2_desc.lowered = true

    -- Footer note
    self.footer_panel = self:addBevelPanel(8, 196, inner_w, 30, col_sub)
    self.footer_panel:setLabel({ "Browse candidates to inspect", "class-authentic traits & bios" }, font, "center")
    self.footer_panel.lowered = true
  end

  self:syncPosition()
  self:refreshContent()
end

function UIStaffTraitCard:syncPosition()
  local host = self.host_window
  local sw, sh = getLogicalScreenSize(self.ui)
  local margin = 12
  local top_margin = 24
  local bottom_margin = 54
  local gap = 14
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
    y = 60
  end

  if x < margin then x = margin end
  if x + self.width > sw - margin then x = math.max(margin, sw - self.width - margin) end
  if y < top_margin then y = top_margin end
  if y + self.height > sh - bottom_margin then
    y = math.max(top_margin, sh - self.height - bottom_margin)
  end

  self:setPosition(x, y)
end

local function applyTraitSlot(title_panel, desc_panel, def, empty_title, empty_line1, empty_line2)
  if def then
    setPanelColor(title_panel, def.accent)
    local suffix = def.drawback and " (Quirk)" or ""
    title_panel:setLabel(def.name .. suffix)
    local lines = def.card_lines or { def.short_effect or "", "" }
    desc_panel:setLabel(lines)
  else
    setPanelColor(title_panel, col_muted)
    title_panel:setLabel(empty_title)
    desc_panel:setLabel({ empty_line1, empty_line2 })
  end
end

function UIStaffTraitCard:refreshContent()
  if self.closed then
    return
  end

  if self.mode == "hire" then
    local profile = getHireCandidateProfile(self.host_window)
    if not profile then
      local cat = self.host_window and self.host_window.category
      self.last_profile_key = cat and ("__empty_" .. tostring(cat)) or nil
      if cat then
        local cat_label = (cat == "Handyman") and "Handymen" or (tostring(cat) .. "s")
        self.candidate_panel:setLabel("No " .. cat_label .. " Available")
        self.bio_panel:setLabel("Check back next month for recruits.")
        applyTraitSlot(self.trait1_title, self.trait1_desc, nil, "Pool Currently Empty", "All applicants in this group", "have been hired this month.")
        applyTraitSlot(self.trait2_title, self.trait2_desc, nil, "New Applicants Next Month", "Check other staff categories", "or wait for monthly refresh.")
        setPanelColor(self.footer_panel, col_sub)
        self.footer_panel:setLabel({ "Switch category on the left", "to inspect other candidates" })
      else
        self.candidate_panel:setLabel("Select a staff category")
        self.bio_panel:setLabel("Pick a role to meet applicants.")
        applyTraitSlot(self.trait1_title, self.trait1_desc, nil, "No Candidate Selected", "Pick Doctor, Nurse, Handyman,", "or Receptionist on the left.")
        applyTraitSlot(self.trait2_title, self.trait2_desc, nil, "1 to 2 Class Traits Each", "Every trait matches their real", "role and persists on save.")
        setPanelColor(self.footer_panel, col_sub)
        self.footer_panel:setLabel({ "Browse candidates to inspect", "class-authentic traits & bios" })
      end
      return
    end

    Career.ensureProfileTraitsCached(profile)
    local key = Traits.getProfileKey(profile)
    self.last_profile_key = key

    local name = Traits.getFullName(profile)
    local cls = Traits.normalizeClass(profile.humanoid_class)
    self.candidate_panel:setLabel(name .. " (" .. cls .. ")")
    self.bio_panel:setLabel(Traits.getBio(profile))

    local defs = Traits.getTraits(profile)
    applyTraitSlot(self.trait1_title, self.trait1_desc, defs[1], "Trait 1", "No trait assigned", "")
    applyTraitSlot(self.trait2_title, self.trait2_desc, defs[2], "Single Trait Specialist", "Focused on one core trait", "")

    local quirk = Traits.getWageDiscountTrait(profile)
    if quirk then
      setPanelColor(self.footer_panel, col_bargain)
      self.footer_panel:setLabel({ "Bargain Wage: -15% off base pay", quirk.quirk_hint or quirk.short_effect })
    else
      setPanelColor(self.footer_panel, col_sub)
      self.footer_panel:setLabel({ "Traits active immediately on hire", "Earn medals via career milestones" })
    end
  else
    -- Staff mode
    local host = self.host_window
    local staff = host and host.staff
    if not staff or not staff.profile then
      return
    end

    local rec = Career.getOrCreateRecord(staff)
    local score = Career.computeScore(rec)
    local medal = Career.getMedalForScore(score)
    local next_medal = Career.getNextMedal(medal)

    setPanelColor(self.medal_panel, medal.accent)
    if next_medal then
      self.medal_panel:setLabel(string.format("%s - Score %d (Next: %d)", medal.name:upper(), score, next_medal.min_score))
    else
      self.medal_panel:setLabel(string.format("%s - Score %d (MAX TIER)", medal.name:upper(), score))
    end

    self.bio_panel:setLabel(Traits.getBio(staff.profile))

    local defs = Traits.getTraits(staff.profile)
    applyTraitSlot(self.trait1_title, self.trait1_desc, defs[1], "Trait 1", "No trait assigned", "")
    applyTraitSlot(self.trait2_title, self.trait2_desc, defs[2], "Single Trait Specialist", "Focused on one core trait", "")

    local cls = Traits.normalizeClass(staff.profile.humanoid_class)
    local years_str = Career.formatYearsServed(rec and rec.days_served or 0)
    if cls == "Doctor" then
      self.stat_tiles[1]:setLabel("Cured: " .. tostring(rec and rec.patients_cured or 0))
      self.stat_tiles[2]:setLabel("Diag: " .. tostring(rec and rec.diagnoses or 0))
      local surg = rec and rec.surgeries or 0
      local res_pts = rec and rec.research_pts or 0
      local taught = rec and rec.trainees_taught or 0
      if res_pts > 0 and surg == 0 then
        self.stat_tiles[3]:setLabel("Research: " .. Career.formatResearchPts(res_pts))
      elseif taught > 0 and surg == 0 and res_pts == 0 then
        self.stat_tiles[3]:setLabel("Trained: " .. tostring(taught))
      elseif surg > 0 and res_pts > 0 then
        self.stat_tiles[3]:setLabel(string.format("S:%d R:%s", surg, Career.formatResearchPts(res_pts)))
      else
        self.stat_tiles[3]:setLabel("Surgeries: " .. tostring(surg))
      end
      self.stat_tiles[4]:setLabel("Served: " .. years_str)
    elseif cls == "Nurse" then
      self.stat_tiles[1]:setLabel("Cured: " .. tostring(rec and rec.patients_cured or 0))
      self.stat_tiles[2]:setLabel("Diag: " .. tostring(rec and rec.diagnoses or 0))
      self.stat_tiles[3]:setLabel("Score: " .. tostring(score))
      self.stat_tiles[4]:setLabel("Served: " .. years_str)
    elseif cls == "Handyman" then
      self.stat_tiles[1]:setLabel("Repairs: " .. tostring(rec and rec.machines_repaired or 0))
      self.stat_tiles[2]:setLabel("Swept: " .. tostring(rec and rec.litter_cleaned or 0))
      self.stat_tiles[3]:setLabel("Plants: " .. tostring(rec and rec.plants_watered or 0))
      self.stat_tiles[4]:setLabel("Served: " .. years_str)
    else
      self.stat_tiles[1]:setLabel("Check-ins: " .. tostring(rec and rec.patients_checked_in or 0))
      self.stat_tiles[2]:setLabel("VIPs: " .. tostring(rec and rec.vips_greeted or 0))
      self.stat_tiles[3]:setLabel("Score: " .. tostring(score))
      self.stat_tiles[4]:setLabel("Served: " .. years_str)
    end
  end
end

function UIStaffTraitCard:onOpenHallOfFame()
  if type(open_hall_of_fame_fn) == "function" then
    open_hall_of_fame_fn(self.ui)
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

  local target_cls = (self.mode == "staff") and rawget(_G, "UIStaff") or rawget(_G, "UIHireStaff")
  local active_host = target_cls and self.ui.getWindow and self.ui:getWindow(target_cls) or nil
  if not active_host or active_host.closed or active_host ~= host then
    self:close()
    return
  end

  if self.mode == "staff" then
    local st = host.staff
    if not st or st.fired or st.dead then
      self:close()
      return
    end
  end

  if host.x ~= self.last_host_x or host.y ~= self.last_host_y then
    self:syncPosition()
  end

  if self.mode == "hire" then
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
  else
    self.refresh_ticks = self.refresh_ticks + 1
    if self.refresh_ticks >= 25 then
      self.refresh_ticks = 0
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
  local card = UIStaffTraitCard(ui, "hire", hire_window)
  return ModLoader.openWindow(ui, card)
end

function M.openForStaff(ui, staff_window)
  if not ui or not staff_window or staff_window.closed then return nil end
  if not staff_window.staff or staff_window.staff.fired or staff_window.staff.dead then return nil end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return nil end
  M.closeAll(ui, "staff")
  local card = UIStaffTraitCard(ui, "staff", staff_window)
  return ModLoader.openWindow(ui, card)
end

M.UIStaffTraitCard = UIStaffTraitCard

return M
