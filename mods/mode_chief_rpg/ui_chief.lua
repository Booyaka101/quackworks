-- Chief Surgeon RPG: Native UIChiefPanel (UIResizable, <= 560x420, mod_transient)
-- 100% strict.lua, persistance.lua, Font01V-safe ASCII, and 4K ui_scale = 3 compliant.
-- Zero closures on buttons: all actions dispatch via class methods + button metadata fields.

local Engine = ModLoader.requireModFile("mode_chief_rpg", "engine.lua")

local T = (ModLoader and ModLoader.THEME) or {}
local col_bg         = T.bg          or { red = 154, green = 146, blue = 198 }
local col_header     = T.header      or { red = 174, green = 166, blue = 218 }
local col_card       = T.panel       or { red = 134, green = 126, blue = 178 }
local col_inset      = T.inset       or { red = 118, green = 110, blue = 162 }
local col_btn        = T.btn         or { red = 154, green = 146, blue = 198 }
local col_btn_ready  = T.btn_primary or { red = 98,  green = 158, blue = 118 }
local col_btn_gold   = T.warn        or { red = 204, green = 152, blue = 68  }
local col_btn_active = T.accent      or { red = 104, green = 148, blue = 192 }
local col_btn_dim    = T.neutral     or { red = 127, green = 123, blue = 149 }
local col_follow_on  = T.ok          or { red = 94,  green = 164, blue = 112 }
local col_close      = T.close_btn   or { red = 186, green = 96,  blue = 102 }

local col_branch_1   = T.accent      or { red = 104, green = 148, blue = 192 }
local col_branch_2   = T.danger      or { red = 198, green = 84,  blue = 90  }
local col_branch_3   = T.ok          or { red = 94,  green = 164, blue = 112 }

local function setPanelColor(panel, col)
  panel:setColour(col)
  if TheApp and TheApp.video then
    panel.lowered_colour = TheApp.video:mapRGB(col.red, col.green, col.blue)
  end
end

class "UIChiefPanel" (UIResizable)

---@type UIChiefPanel
local UIChiefPanel = _G["UIChiefPanel"]

function UIChiefPanel:UIChiefPanel(ui)
  self:UIResizable(ui, 556, 412, col_bg)

  self.ui = ui
  self.mod_transient = true
  self.modal_class = "chief_rpg_panel"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.chief_font = font

  -- Header (y = 8..32) + compact X close button
  local header = self:addBevelPanel(10, 8, 510, 24, col_header)
  header:setLabel("CHIEF SURGEON RPG - HERO COMMAND (Ctrl+Shift+3)", font, "center"):setAutoClip(true)
  header.lowered = true

  local btn_x_panel = self:addBevelPanel(524, 8, 22, 24, col_close)
  btn_x_panel:setLabel("X", font, "center")
  btn_x_panel:makeButton(0, 0, 22, 24, nil, self.close)
    :setTooltip("Close Chief Surgeon RPG")

  -- Hero Profile & XP Bar Card (y = 38..106)
  local hero_box = self:addBevelPanel(10, 38, 536, 68, col_card)
  hero_box.lowered = true

  self.lbl_hero_name = self:addBevelPanel(16, 43, 232, 19, col_inset)
  self.lbl_hero_name:setLabel("", font, "left"):setAutoClip(true)
  self.lbl_hero_name.lowered = true

  self.lbl_rank = self:addBevelPanel(252, 43, 174, 19, col_inset)
  self.lbl_rank:setLabel("", font, "center"):setAutoClip(true)
  self.lbl_rank.lowered = true

  self.lbl_sp = self:addBevelPanel(430, 43, 110, 19, col_inset)
  self.lbl_sp:setLabel("", font, "center"):setAutoClip(true)
  self.lbl_sp.lowered = true

  self.xp_track = self:addBevelPanel(16, 66, 524, 14, col_inset)
  self.xp_track.lowered = true
  self.xp_fill = self:addColourPanel(18, 68, 1, 10, 94, 186, 234)

  self.lbl_xp_status = self:addBevelPanel(16, 84, 524, 18, col_card)
  self.lbl_xp_status:setLabel("", font, "center"):setAutoClip(true)
  self.lbl_xp_status.lowered = true

  -- 3-Branch RPG Skill Tree (y = 112..266)
  local tree_hdr = self:addBevelPanel(10, 112, 536, 18, col_header)
  tree_hdr:setLabel("3-BRANCH RPG SKILL TREE", font, "center"):setAutoClip(true)
  tree_hdr.lowered = true

  -- Branch 1: Diagnostician (x = 10, w = 174)
  local b1_box = self:addBevelPanel(10, 134, 174, 132, col_card)
  b1_box.lowered = true
  local b1_hdr = self:addBevelPanel(15, 138, 164, 18, col_branch_1)
  b1_hdr:setLabel("1. Diagnostician", font, "center"):setAutoClip(true)

  self.lbl_sharp = self:addBevelPanel(15, 159, 164, 30, col_inset)
  self.lbl_sharp:setLabel({ "", "" }, font, "center")
  self.lbl_sharp.lowered = true

  self.btn_sharp_panel = self:addBevelPanel(15, 192, 164, 21, col_btn)
  self.btn_sharp_panel:setLabel("", font, "center"):setAutoClip(true)
  self.btn_sharp = self.btn_sharp_panel:makeButton(0, 0, 164, 21, nil, self.onUpgradeSkill)
  self.btn_sharp.skill_id = "sharp_insight"
  self.btn_sharp:setTooltip("Sharp Insight (Rank 1 to 3): +15%, +30%, or +45% Chief diagnosis certainty.")

  local b1_note = self:addBevelPanel(15, 217, 164, 44, col_card)
  b1_note:setLabel({ "XP: Diag +15, Cure +35", "Surgery +50, Rsch +10" }, font, "center")
  b1_note.lowered = true

  -- Branch 2: Master Surgeon (x = 191, w = 174)
  local b2_box = self:addBevelPanel(191, 134, 174, 132, col_card)
  b2_box.lowered = true
  local b2_hdr = self:addBevelPanel(196, 138, 164, 18, col_branch_2)
  b2_hdr:setLabel("2. Master Surgeon", font, "center"):setAutoClip(true)

  self.lbl_scalpel = self:addBevelPanel(196, 159, 164, 28, col_inset)
  self.lbl_scalpel:setLabel({ "", "" }, font, "center")
  self.lbl_scalpel.lowered = true

  self.btn_scalpel_panel = self:addBevelPanel(196, 188, 164, 20, col_btn)
  self.btn_scalpel_panel:setLabel("", font, "center"):setAutoClip(true)
  self.btn_scalpel = self.btn_scalpel_panel:makeButton(0, 0, 164, 20, nil, self.onUpgradeSkill)
  self.btn_scalpel.skill_id = "golden_scalpel"
  self.btn_scalpel:setTooltip("Golden Scalpel (Rank 1 to 3): +15% to +45% Chief cure bonus and +20% cure cash.")

  self.lbl_endurance = self:addBevelPanel(196, 212, 164, 28, col_inset)
  self.lbl_endurance:setLabel({ "", "" }, font, "center")
  self.lbl_endurance.lowered = true

  self.btn_endurance_panel = self:addBevelPanel(196, 241, 164, 20, col_btn)
  self.btn_endurance_panel:setLabel("", font, "center"):setAutoClip(true)
  self.btn_endurance = self.btn_endurance_panel:makeButton(0, 0, 164, 20, nil, self.onUpgradeSkill)
  self.btn_endurance.skill_id = "iron_endurance"
  self.btn_endurance:setTooltip("Iron Endurance (Rank 1 to 2): -30% or -60% Chief fatigue accumulation.")

  -- Branch 3: Hospital Commander (x = 372, w = 174)
  local b3_box = self:addBevelPanel(372, 134, 174, 132, col_card)
  b3_box.lowered = true
  local b3_hdr = self:addBevelPanel(377, 138, 164, 18, col_branch_3)
  b3_hdr:setLabel("3. Commander", font, "center"):setAutoClip(true)

  self.lbl_mentor = self:addBevelPanel(377, 159, 164, 30, col_inset)
  self.lbl_mentor:setLabel({ "", "" }, font, "center")
  self.lbl_mentor.lowered = true

  self.btn_mentor_panel = self:addBevelPanel(377, 192, 164, 21, col_btn)
  self.btn_mentor_panel:setLabel("", font, "center"):setAutoClip(true)
  self.btn_mentor = self.btn_mentor_panel:makeButton(0, 0, 164, 21, nil, self.onUpgradeSkill)
  self.btn_mentor.skill_id = "mentor_aura"
  self.btn_mentor:setTooltip("Mentor Aura (Rank 1 to 3): +15%, +25%, or +35% speed and teaching boost for doctors.")

  self.lbl_stats = self:addBevelPanel(377, 217, 164, 44, col_card)
  self.lbl_stats:setLabel({ "Teach Junior: +20 XP", "" }, font, "center")
  self.lbl_stats.lowered = true

  -- Active Abilities Row (y = 272..362)
  local ab_hdr = self:addBevelPanel(10, 272, 536, 18, col_header)
  ab_hdr:setLabel("ACTIVE ABILITIES (Click to Cast)", font, "center"):setAutoClip(true)
  ab_hdr.lowered = true

  self.ability_widgets = {}
  local ab_xs = { 10, 191, 372 }
  for i, ab in ipairs(Engine.ABILITIES) do
    local ax = ab_xs[i]
    local box = self:addBevelPanel(ax, 294, 174, 68, col_card)
    box.lowered = true

    local info = self:addBevelPanel(ax + 5, 298, 164, 34, col_inset)
    info:setLabel({ ab.name, ab.short_desc }, font, "center")
    info.lowered = true

    local btn_panel = self:addBevelPanel(ax + 5, 335, 164, 23, col_btn_ready)
    btn_panel:setLabel("", font, "center"):setAutoClip(true)
    local btn = btn_panel:makeButton(0, 0, 164, 23, nil, self.onCastAbility)
    btn.ability_id = ab.id
    btn:setTooltip(ab.desc)

    self.ability_widgets[ab.id] = {
      spec = ab,
      info = info,
      panel = btn_panel,
      btn = btn,
    }
  end

  -- Footer Controls (y = 370..398)
  self.btn_jump_panel = self:addBevelPanel(10, 370, 174, 28, col_btn)
  self.btn_jump_panel:setLabel("Jump to Chief", font, "center"):setAutoClip(true)
  self.btn_jump = self.btn_jump_panel:makeButton(0, 0, 174, 28, nil, self.onJumpToChief)
  self.btn_jump:setTooltip("Center camera directly on your Chief Surgeon.")

  self.btn_follow_panel = self:addBevelPanel(191, 370, 174, 28, col_btn)
  self.btn_follow_panel:setLabel("Follow Camera: OFF", font, "center"):setAutoClip(true)
  self.btn_follow = self.btn_follow_panel:makeButton(0, 0, 174, 28, nil, self.onToggleFollow)
  self.btn_follow:setTooltip("Toggle continuous camera follow on your Chief Surgeon.")

  local btn_close_panel = self:addBevelPanel(372, 370, 174, 28, col_btn)
  btn_close_panel:setLabel("Close (Esc)", font, "center"):setAutoClip(true)
  btn_close_panel:makeButton(0, 0, 174, 28, nil, self.close)
    :setTooltip("Close the Chief Surgeon RPG panel.")

  self:setPosition(0.5, 0.5)
  self:refresh()
end

local function formatPassiveEffect(spec, rank)
  local next_rank = math.min(spec.max_rank, rank + 1)
  if spec.ranks then
    local now_v = rank > 0 and spec.ranks[rank] or 0
    if rank >= spec.max_rank then
      return string.format("Max +%d%% Doc Boost", now_v)
    end
    local nxt_v = spec.ranks[next_rank]
    return string.format("Now +%d%%, Next +%d%%", now_v, nxt_v)
  elseif spec.id == "iron_endurance" then
    local now_v = rank * spec.per_rank_pct
    if rank >= spec.max_rank then
      return string.format("Max -%d%% Fatigue", now_v)
    end
    return string.format("Now -%d%%, Next -%d%%", now_v, next_rank * spec.per_rank_pct)
  elseif spec.id == "golden_scalpel" then
    local now_v = rank * spec.per_rank_pct
    if rank >= spec.max_rank then
      return string.format("+%d%% Cure +20%% Cash", now_v)
    end
    if rank > 0 then
      return string.format("+%d%% to +%d%% Cure", now_v, next_rank * spec.per_rank_pct)
    end
    return string.format("Now +0%%, Next +%d%%", next_rank * spec.per_rank_pct)
  else
    local now_v = rank * spec.per_rank_pct
    if rank >= spec.max_rank then
      return string.format("Max +%d%% Chief Diag", now_v)
    end
    return string.format("Now +%d%%, Next +%d%%", now_v, next_rank * spec.per_rank_pct)
  end
end

local function updatePassiveWidget(lbl, btn_panel, btn, spec, rank, sp)
  local title_txt = string.format("%s (%d of %d)", spec.name, rank, spec.max_rank)
  local bonus_txt = formatPassiveEffect(spec, rank)
  lbl:setLabel({ title_txt, bonus_txt })

  if rank >= spec.max_rank then
    setPanelColor(btn_panel, col_btn_dim)
    btn_panel:setLabel("MAXED (" .. tostring(rank) .. " of " .. tostring(spec.max_rank) .. ")")
    btn:enable(false)
  elseif sp > 0 then
    setPanelColor(btn_panel, col_btn_gold)
    btn_panel:setLabel("Upgrade (1 SP)")
    btn:enable(true)
  else
    setPanelColor(btn_panel, col_btn_dim)
    btn_panel:setLabel("Need 1 SP")
    btn:enable(false)
  end
end

function UIChiefPanel:refresh()
  if self.closed then return end
  local st = Engine.getState()
  local chief = Engine.getChief()
  local hero_title = ModLoader.sanitizeFont01V(st.hero_full_name or "Dr. Chief")
  local level = st.level or 1
  local xp = st.xp or 0
  local needed = Engine.getXpNeeded(level)
  local sp = st.skill_points or 0

  self.lbl_hero_name:setLabel(string.format(" %s - Lv %d", hero_title, level))
  self.lbl_rank:setLabel("Rank: " .. tostring(st.rank or "Intern"))

  if sp > 0 then
    setPanelColor(self.lbl_sp, col_btn_gold)
    self.lbl_sp:setLabel(string.format("SP: %d READY", sp))
  else
    setPanelColor(self.lbl_sp, col_inset)
    self.lbl_sp:setLabel("SP: 0")
  end

  local pct = (level >= 20) and 1.0 or math.max(0, math.min(1, xp / math.max(1, needed)))
  local bar_w = math.floor(520 * pct + 0.5)
  if bar_w <= 0 then
    self.xp_fill:setVisible(false)
  else
    self.xp_fill:setVisible(true)
    self.xp_fill:setSize(bar_w, 10)
  end

  local fat_pct = 0
  local loc_label = "On Duty"
  if Engine.isChiefAlive(chief) then
    fat_pct = math.floor(((chief:getAttribute("fatigue") or 0) * 100) + 0.5)
    local rm = chief.getRoom and chief:getRoom() or nil
    if rm and rm.room_info and rm.room_info.name then
      loc_label = ModLoader.sanitizeFont01V(rm.room_info.name)
    else
      loc_label = "Corridor"
    end
  else
    loc_label = "Off Map"
  end

  if level >= 20 then
    self.lbl_xp_status:setLabel(string.format(
      "MAX LEVEL 20 (Total XP: %d) - Fatigue: %d%% - %s", st.total_xp or 0, fat_pct, loc_label
    ))
  else
    self.lbl_xp_status:setLabel(string.format(
      "XP: %d of %d (%d%%) - Fatigue: %d%% - %s", xp, needed, math.floor(pct * 100), fat_pct, loc_label
    ))
  end

  -- Skill Tree widgets
  updatePassiveWidget(self.lbl_sharp, self.btn_sharp_panel, self.btn_sharp,
    Engine.PASSIVE_BY_ID.sharp_insight, st.skills.sharp_insight or 0, sp)
  updatePassiveWidget(self.lbl_scalpel, self.btn_scalpel_panel, self.btn_scalpel,
    Engine.PASSIVE_BY_ID.golden_scalpel, st.skills.golden_scalpel or 0, sp)
  updatePassiveWidget(self.lbl_endurance, self.btn_endurance_panel, self.btn_endurance,
    Engine.PASSIVE_BY_ID.iron_endurance, st.skills.iron_endurance or 0, sp)
  updatePassiveWidget(self.lbl_mentor, self.btn_mentor_panel, self.btn_mentor,
    Engine.PASSIVE_BY_ID.mentor_aura, st.skills.mentor_aura or 0, sp)

  self.lbl_stats:setLabel({
    "Teach Junior: +20 XP",
    string.format("Diag:%d Cure:%d Surg:%d", st.stats.diagnosed or 0, st.stats.cured or 0, st.stats.surgeries or 0),
  })

  -- Active Abilities
  for id, w in pairs(self.ability_widgets) do
    local active_days = (st.active_timers and st.active_timers[id]) or 0
    local cd_days = (st.cooldowns and st.cooldowns[id]) or 0
    if active_days > 0 then
      setPanelColor(w.panel, col_btn_active)
      w.panel:setLabel(string.format("ACTIVE: %dd (CD %dd)", active_days, cd_days))
      w.btn:enable(false)
    elseif cd_days > 0 then
      setPanelColor(w.panel, col_btn_dim)
      w.panel:setLabel(string.format("Cooldown: %dd", cd_days))
      w.btn:enable(false)
    else
      setPanelColor(w.panel, col_btn_ready)
      w.panel:setLabel("CAST (" .. tostring(w.spec.cooldown) .. "d CD)")
      w.btn:enable(true)
    end
  end

  -- Footer camera controls
  local alive = Engine.isChiefAlive(chief)
  self.btn_jump:enable(alive)
  setPanelColor(self.btn_jump_panel, alive and col_btn or col_btn_dim)

  local following = Engine.isFollowCamera()
  setPanelColor(self.btn_follow_panel, following and col_follow_on or col_btn)
  self.btn_follow_panel:setLabel(following and "Follow Camera: ON" or "Follow Camera: OFF")
end

function UIChiefPanel:onUpgradeSkill(_, btn)
  if not btn or not btn.skill_id then return end
  Engine.upgradeSkill(btn.skill_id)
  if not self.closed then
    self:refresh()
  end
end

function UIChiefPanel:onCastAbility(_, btn)
  if not btn or not btn.ability_id then return end
  Engine.castAbility(btn.ability_id, self.ui)
  if not self.closed then
    self:refresh()
  end
end

function UIChiefPanel:onJumpToChief()
  if not Engine.jumpToChief(self.ui) and self.ui and self.ui.playSound then
    pcall(self.ui.playSound, self.ui, "Wrong2.wav")
  end
end

function UIChiefPanel:onToggleFollow()
  Engine.setFollowCamera(not Engine.isFollowCamera())
  if not self.closed then
    self:refresh()
  end
end

return UIChiefPanel
