-- Chief Surgeon RPG: Native UIChiefPanel (UIResizable, <= 560x420, mod_transient)
-- 100% strict.lua, persistance.lua, Font01V-safe ASCII, and 4K ui_scale = 3 compliant.
-- Zero closures on buttons: all actions dispatch via class methods + button metadata fields.

local Engine = ModLoader.requireModFile("mode_chief_rpg", "engine.lua")

local col_bg = { red = 40, green = 50, blue = 72 }
local col_header = { red = 52, green = 98, blue = 148 }
local col_card = { red = 52, green = 64, blue = 92 }
local col_inset = { red = 30, green = 38, blue = 56 }
local col_branch_1 = { red = 48, green = 96, blue = 136 }
local col_branch_2 = { red = 132, green = 66, blue = 74 }
local col_branch_3 = { red = 54, green = 114, blue = 84 }
local col_btn = { red = 68, green = 84, blue = 118 }
local col_btn_ready = { red = 48, green = 134, blue = 88 }
local col_btn_gold = { red = 164, green = 122, blue = 38 }
local col_btn_active = { red = 56, green = 128, blue = 176 }
local col_btn_dim = { red = 56, green = 62, blue = 78 }
local col_follow_on = { red = 46, green = 142, blue = 116 }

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
  self:UIResizable(ui, 540, 410, col_bg)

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

  -- Header (y = 8..32)
  local header = self:addBevelPanel(12, 8, 516, 24, col_header)
  header:setLabel("CHIEF SURGEON RPG - HERO COMMAND (Ctrl+Shift+3)", font, "center"):setAutoClip(true)
  header.lowered = true

  -- Hero Profile & XP Bar Card (y = 38..106)
  local hero_box = self:addBevelPanel(12, 38, 516, 68, col_card)
  hero_box.lowered = true

  self.lbl_hero_name = self:addBevelPanel(18, 43, 224, 19, col_inset)
  self.lbl_hero_name:setLabel("", font, "left"):setAutoClip(true)
  self.lbl_hero_name.lowered = true

  self.lbl_rank = self:addBevelPanel(246, 43, 168, 19, col_inset)
  self.lbl_rank:setLabel("", font, "center"):setAutoClip(true)
  self.lbl_rank.lowered = true

  self.lbl_sp = self:addBevelPanel(418, 43, 104, 19, col_inset)
  self.lbl_sp:setLabel("", font, "center"):setAutoClip(true)
  self.lbl_sp.lowered = true

  self.xp_track = self:addBevelPanel(18, 66, 504, 14, col_inset)
  self.xp_track.lowered = true
  self.xp_fill = self:addColourPanel(20, 68, 1, 10, 56, 178, 232)

  self.lbl_xp_status = self:addBevelPanel(18, 84, 504, 18, col_card)
  self.lbl_xp_status:setLabel("", font, "center"):setAutoClip(true)
  self.lbl_xp_status.lowered = true

  -- 3-Branch RPG Skill Tree (y = 112..266)
  local tree_hdr = self:addBevelPanel(12, 112, 516, 18, col_header)
  tree_hdr:setLabel("3-BRANCH RPG SKILL TREE", font, "center"):setAutoClip(true)
  tree_hdr.lowered = true

  -- Branch 1: Diagnostician (x = 12, w = 168)
  local b1_box = self:addBevelPanel(12, 134, 168, 132, col_card)
  b1_box.lowered = true
  local b1_hdr = self:addBevelPanel(17, 138, 158, 18, col_branch_1)
  b1_hdr:setLabel("1. Diagnostician", font, "center"):setAutoClip(true)

  self.lbl_sharp = self:addBevelPanel(17, 159, 158, 34, col_inset)
  self.lbl_sharp:setLabel({ "", "" }, font, "center")
  self.lbl_sharp.lowered = true

  self.btn_sharp_panel = self:addBevelPanel(17, 196, 158, 22, col_btn)
  self.btn_sharp_panel:setLabel("", font, "center"):setAutoClip(true)
  self.btn_sharp = self.btn_sharp_panel:makeButton(0, 0, 158, 22, nil, self.onUpgradeSkill)
  self.btn_sharp.skill_id = "sharp_insight"
  self.btn_sharp:setTooltip("Sharp Insight (Rank 1 to 3): +15%, +30%, or +45% Chief diagnosis certainty.")

  local b1_note = self:addBevelPanel(17, 222, 158, 38, col_card)
  b1_note:setLabel({ "Diag Exam: +15 XP", "Cure: +35 - Surg: +50" }, font, "center")
  b1_note.lowered = true

  -- Branch 2: Master Surgeon (x = 186, w = 168)
  local b2_box = self:addBevelPanel(186, 134, 168, 132, col_card)
  b2_box.lowered = true
  local b2_hdr = self:addBevelPanel(191, 138, 158, 18, col_branch_2)
  b2_hdr:setLabel("2. Master Surgeon", font, "center"):setAutoClip(true)

  self.lbl_scalpel = self:addBevelPanel(191, 158, 158, 28, col_inset)
  self.lbl_scalpel:setLabel({ "", "" }, font, "center")
  self.lbl_scalpel.lowered = true

  self.btn_scalpel_panel = self:addBevelPanel(191, 187, 158, 20, col_btn)
  self.btn_scalpel_panel:setLabel("", font, "center"):setAutoClip(true)
  self.btn_scalpel = self.btn_scalpel_panel:makeButton(0, 0, 158, 20, nil, self.onUpgradeSkill)
  self.btn_scalpel.skill_id = "golden_scalpel"
  self.btn_scalpel:setTooltip("Golden Scalpel (Rank 1 to 3): +15% to +45% Chief cure bonus and +20% cure cash.")

  self.lbl_endurance = self:addBevelPanel(191, 211, 158, 28, col_inset)
  self.lbl_endurance:setLabel({ "", "" }, font, "center")
  self.lbl_endurance.lowered = true

  self.btn_endurance_panel = self:addBevelPanel(191, 240, 158, 20, col_btn)
  self.btn_endurance_panel:setLabel("", font, "center"):setAutoClip(true)
  self.btn_endurance = self.btn_endurance_panel:makeButton(0, 0, 158, 20, nil, self.onUpgradeSkill)
  self.btn_endurance.skill_id = "iron_endurance"
  self.btn_endurance:setTooltip("Iron Endurance (Rank 1 to 2): -30% or -60% Chief fatigue accumulation.")

  -- Branch 3: Hospital Commander (x = 360, w = 168)
  local b3_box = self:addBevelPanel(360, 134, 168, 132, col_card)
  b3_box.lowered = true
  local b3_hdr = self:addBevelPanel(365, 138, 158, 18, col_branch_3)
  b3_hdr:setLabel("3. Commander", font, "center"):setAutoClip(true)

  self.lbl_mentor = self:addBevelPanel(365, 159, 158, 34, col_inset)
  self.lbl_mentor:setLabel({ "", "" }, font, "center")
  self.lbl_mentor.lowered = true

  self.btn_mentor_panel = self:addBevelPanel(365, 196, 158, 22, col_btn)
  self.btn_mentor_panel:setLabel("", font, "center"):setAutoClip(true)
  self.btn_mentor = self.btn_mentor_panel:makeButton(0, 0, 158, 22, nil, self.onUpgradeSkill)
  self.btn_mentor.skill_id = "mentor_aura"
  self.btn_mentor:setTooltip("Mentor Aura (Rank 1 to 3): +15%, +25%, or +35% speed and teaching boost for doctors.")

  self.lbl_stats = self:addBevelPanel(365, 222, 158, 38, col_card)
  self.lbl_stats:setLabel({ "Rsch +10 - Teach +20", "" }, font, "center")
  self.lbl_stats.lowered = true

  -- Active Abilities Row (y = 272..362)
  local ab_hdr = self:addBevelPanel(12, 272, 516, 18, col_header)
  ab_hdr:setLabel("ACTIVE ABILITIES (Click to Cast)", font, "center"):setAutoClip(true)
  ab_hdr.lowered = true

  self.ability_widgets = {}
  local ab_xs = { 12, 186, 360 }
  for i, ab in ipairs(Engine.ABILITIES) do
    local ax = ab_xs[i]
    local box = self:addBevelPanel(ax, 294, 168, 68, col_card)
    box.lowered = true

    local info = self:addBevelPanel(ax + 5, 298, 158, 34, col_inset)
    info:setLabel({ ab.name, ab.short_desc }, font, "center")
    info.lowered = true

    local btn_panel = self:addBevelPanel(ax + 5, 335, 158, 23, col_btn_ready)
    btn_panel:setLabel("", font, "center"):setAutoClip(true)
    local btn = btn_panel:makeButton(0, 0, 158, 23, nil, self.onCastAbility)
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
  self.btn_jump_panel = self:addBevelPanel(12, 370, 168, 28, col_btn)
  self.btn_jump_panel:setLabel("Jump to Chief", font, "center"):setAutoClip(true)
  self.btn_jump = self.btn_jump_panel:makeButton(0, 0, 168, 28, nil, self.onJumpToChief)
  self.btn_jump:setTooltip("Center camera directly on your Chief Surgeon.")

  self.btn_follow_panel = self:addBevelPanel(186, 370, 168, 28, col_btn)
  self.btn_follow_panel:setLabel("Follow Camera: OFF", font, "center"):setAutoClip(true)
  self.btn_follow = self.btn_follow_panel:makeButton(0, 0, 168, 28, nil, self.onToggleFollow)
  self.btn_follow:setTooltip("Toggle continuous camera follow on your Chief Surgeon.")

  local btn_close_panel = self:addBevelPanel(360, 370, 168, 28, col_btn)
  btn_close_panel:setLabel("Close (Esc)", font, "center"):setAutoClip(true)
  btn_close_panel:makeButton(0, 0, 168, 28, nil, self.close)
    :setTooltip("Close the Chief Surgeon RPG panel.")

  self:setPosition(0.5, 0.5)
  self:refresh()
end

local function updatePassiveWidget(lbl, btn_panel, btn, spec, rank, sp)
  local bonus_txt
  if spec.ranks then
    local val = rank > 0 and spec.ranks[rank] or 0
    bonus_txt = string.format("+%d%% Aura (%d of %d)", val, rank, spec.max_rank)
  elseif spec.id == "iron_endurance" then
    bonus_txt = string.format("-%d%% Fat (%d of %d)", rank * spec.per_rank_pct, rank, spec.max_rank)
  elseif spec.id == "golden_scalpel" then
    bonus_txt = string.format("+%d%% Cure (%d of %d)", rank * spec.per_rank_pct, rank, spec.max_rank)
  else
    bonus_txt = string.format("+%d%% Diag (%d of %d)", rank * spec.per_rank_pct, rank, spec.max_rank)
  end
  lbl:setLabel({ spec.name, bonus_txt })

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
  local bar_w = math.floor(500 * pct + 0.5)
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
    "Rsch +10 - Teach +20",
    string.format("D:%d C:%d S:%d", st.stats.diagnosed or 0, st.stats.cured or 0, st.stats.surgeries or 0),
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
  Engine.jumpToChief(self.ui)
end

function UIChiefPanel:onToggleFollow()
  Engine.setFollowCamera(not Engine.isFollowCamera())
  if not self.closed then
    self:refresh()
  end
end

return UIChiefPanel
