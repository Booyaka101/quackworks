-- Roguelite Draft Climb: UIRoguelitePanel & UIRogueliteDraft
-- Native CorsixTH UIResizable dialogs (<= 580x420), mod_transient = true,
-- zero per-instance closures, Font01V-safe pure ASCII, crisp at 4K ui_scale = 3.

local Data = ModLoader.requireModFile("mode_roguelite_draft", "data.lua")
local Engine = ModLoader.requireModFile("mode_roguelite_draft", "engine.lua")

local T = (ModLoader and ModLoader.THEME) or {}
local col_bg = T.bg or { red = 154, green = 146, blue = 198 }
local col_header = T.header or { red = 174, green = 166, blue = 218 }
local col_sub = T.panel or { red = 134, green = 126, blue = 178 }
local col_tile = T.row or { red = 144, green = 136, blue = 188 }
local col_inset = T.inset or { red = 118, green = 110, blue = 162 }
local col_card = T.row_alt or { red = 133, green = 128, blue = 183 }
local col_title = T.panel or { red = 134, green = 126, blue = 178 }
local col_select = T.btn_primary or { red = 98, green = 158, blue = 118 }
local col_preview = T.accent or { red = 104, green = 148, blue = 192 }
local col_reroll = T.warn or { red = 204, green = 152, blue = 68 }
local col_draft_ready = T.warn or { red = 204, green = 152, blue = 68 }
local col_btn = T.btn or { red = 154, green = 146, blue = 198 }
local col_close = T.close_btn or { red = 186, green = 96, blue = 102 }
local col_relic_off = T.neutral or { red = 127, green = 123, blue = 149 }

local function setPanelColor(panel, col)
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

--------------------------------------------------------------------------------
-- UIRogueliteDraft: 3-Card Department Pack / Relic / Grant Draft Dialog
--------------------------------------------------------------------------------
class "UIRogueliteDraft" (UIResizable)

---@type UIRogueliteDraft
local UIRogueliteDraft = _G["UIRogueliteDraft"]

function UIRogueliteDraft:UIRogueliteDraft(ui, is_test_mode, header_text, reopen_panel)
  self:UIResizable(ui, 580, 344, col_bg)

  self.ui = ui
  self.mod_transient = true
  self.modal_class = "roguelite_draft_choice"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  self.is_test_mode = is_test_mode == true
  self.reopen_panel = reopen_panel == true
  self.suppress_reopen = false

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.draft_font = font

  self.header_panel = self:addBevelPanel(12, 10, 556, 22, col_header)
  self.header_panel:setLabel(header_text or "ROGUELITE DRAFT", font, "center"):setAutoClip(true)
  self.header_panel.lowered = true

  self.subtitle_panel = self:addBevelPanel(12, 36, 556, 18, col_sub)
  self.subtitle_panel:setLabel("", font, "center"):setAutoClip(true)
  self.subtitle_panel.lowered = true

  self.card_badges = {}
  self.card_titles = {}
  self.card_effects = {}
  self.card_flavors = {}
  self.card_buttons = {}
  self.card_btn_panels = {}

  for i = 1, 3 do
    local cx = 12 + (i - 1) * 188
    local card = self:addBevelPanel(cx, 60, 180, 232, col_card)
    card.lowered = true

    local badge = self:addBevelPanel(cx + 6, 66, 168, 18, col_header)
    badge:setLabel("", font, "center"):setAutoClip(true)
    self.card_badges[i] = badge

    local ctitle = self:addBevelPanel(cx + 6, 88, 168, 22, col_title)
    ctitle:setLabel("", font, "center"):setAutoClip(true)
    self.card_titles[i] = ctitle

    local eff = self:addBevelPanel(cx + 6, 114, 168, 70, col_inset)
    eff:setLabel({ "", "", "" }, font, "left")
    eff.lowered = true
    self.card_effects[i] = eff

    local flv = self:addColourPanel(cx + 6, 188, 168, 60, col_card.red, col_card.green, col_card.blue)
    flv:setLabel({""}, font, "left")
    self.card_flavors[i] = flv

    local btn_col = self.is_test_mode and col_preview or col_select
    local btn_panel = self:addBevelPanel(cx + 10, 254, 160, 28, btn_col)
    btn_panel:setLabel(self.is_test_mode and "PREVIEW CARD" or "SELECT CARD", font, "center")
    self.card_btn_panels[i] = btn_panel
    local btn = btn_panel:makeButton(0, 0, 160, 28, nil, self.onSelectCard)
    btn.choice_index = i
    self.card_buttons[i] = btn
  end

  self.reroll_panel = self:addBevelPanel(12, 302, 180, 28, col_reroll)
  self.reroll_panel:setLabel("Reroll Draft (1)", font, "center")
  self.reroll_btn = self.reroll_panel:makeButton(0, 0, 180, 28, nil, self.onReroll)
  self.reroll_btn:setTooltip("Re-draw 3 fresh choices (1 free reroll per draft).")

  self.status_panel = self:addBevelPanel(200, 302, 180, 28, col_inset)
  self.status_panel:setLabel("", font, "center"):setAutoClip(true)
  self.status_panel.lowered = true

  local close_label = self.is_test_mode and "Close Preview" or "Decide Later (Esc)"
  local close_panel = self:addBevelPanel(388, 302, 180, 28, col_close)
  close_panel:setLabel(close_label, font, "center")
  close_panel:makeButton(0, 0, 180, 28, nil, self.close)
    :setTooltip("Close draft dialog. Earned drafts remain available in Roguelite Panel.")

  self:setPosition(0.5, 0.5)
  self:refreshChoices(false)
end

function UIRogueliteDraft:refreshChoices(force_reroll)
  if self.closed then return end
  local st = Engine.getState()
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hosp = world and world.hospitals and world.hospitals[1]
  local kind = Engine.getCurrentDraftKind()

  if self.is_test_mode then
    self.header_panel:setLabel("ROGUELITE DRAFT (PREVIEW ONLY)")
    self.subtitle_panel:setLabel("Preview only - Clear a Stage or wait 35d to claim your next Draft!")
  else
    local kind_label = (kind == "relic") and "RELIC DRAFT" or "DEPARTMENT PACK DRAFT"
    local num = (st and st.draft_number) or 1
    local left = (st and st.pending_drafts and #st.pending_drafts) or 1
    if left > 1 then
      self.header_panel:setLabel(string.format("ROGUELITE DRAFT %d - %s (%d QUEUED)", num, kind_label, left))
    else
      self.header_panel:setLabel(string.format("ROGUELITE DRAFT %d - %s", num, kind_label))
    end
    self.subtitle_panel:setLabel(kind == "relic"
      and "Choose 1 of 3 permanent Relics for your hospital run:"
      or "Choose 1 of 3 Department Packs to unlock new rooms & diseases:")
  end

  local choices = Engine.rollChoices(force_reroll == true, self.is_test_mode and "pack" or nil, self.is_test_mode)
  for i = 1, 3 do
    local info = Engine.describeChoice(choices[i], hosp, world)
    if info then
      local badge = self.is_test_mode and (info.badge .. " - PREVIEW") or info.badge
      setPanelColor(self.card_badges[i], info.accent or col_header)
      self.card_badges[i]:setLabel(badge)
      self.card_titles[i]:setLabel(info.title)
      local eff_lines = info.effect_lines or { info.effect or "" }
      self.card_effects[i]:setLabel(eff_lines)
      self.card_flavors[i]:setLabel({ info.flavor })
      self.card_buttons[i]:enable(true)
      self.card_buttons[i]:setTooltip(info.title .. ": " .. info.effect)
    else
      self.card_badges[i]:setLabel("EMPTY")
      self.card_titles[i]:setLabel("None")
      self.card_effects[i]:setLabel({""})
      self.card_flavors[i]:setLabel({""})
      self.card_buttons[i]:enable(false)
    end
  end

  local rerolls = (st and st.rerolls_left) or 0
  if self.is_test_mode then
    setPanelColor(self.reroll_panel, col_reroll)
    self.reroll_panel:setLabel("Reroll Preview")
    self.reroll_btn:enable(true)
  elseif rerolls > 0 then
    setPanelColor(self.reroll_panel, col_reroll)
    self.reroll_panel:setLabel(string.format("Reroll Draft (%d)", rerolls))
    self.reroll_btn:enable(true)
  else
    setPanelColor(self.reroll_panel, col_btn)
    self.reroll_panel:setLabel("Reroll Used (0)")
    self.reroll_btn:enable(false)
  end

  if st then
    self.status_panel:setLabel(string.format("Stage %d - %d of %d Cures",
      st.stage or 1, st.stage_cures or 0, st.stage_goal or 10))
  else
    self.status_panel:setLabel("Roguelite Draft")
  end
end

function UIRogueliteDraft:onSelectCard(_, btn)
  if not btn or not btn.choice_index then return end
  local ok = Engine.selectDraftChoice(btn.choice_index, self.is_test_mode, self.ui)
  if not ok then return end
  local st = Engine.getState()
  if not self.is_test_mode and st and st.pending_drafts and #st.pending_drafts > 0 then
    self:refreshChoices(false)
    return
  end
  self:close()
end

function UIRogueliteDraft:onReroll()
  if self.is_test_mode then
    self:refreshChoices(true)
    return
  end
  local st = Engine.getState()
  if not st or (st.rerolls_left or 0) <= 0 then return end
  Engine.rerollCurrentDraft()
  self:refreshChoices(false)
end

function UIRogueliteDraft:close()
  local should_reopen = self.reopen_panel and not self.suppress_reopen
  self.reopen_panel = false
  UIResizable.close(self)
  local app = rawget(_G, "TheApp")
  if should_reopen and self.ui and not self.ui.map_editor and app and app.world and Engine.isModeActive() then
    local PanelCls = rawget(_G, "UIRoguelitePanel")
    if PanelCls and not self.ui:getWindow(PanelCls) then
      ModLoader.openWindow(self.ui, PanelCls(self.ui))
    end
  end
end

function UIRogueliteDraft:afterLoad(old, new)
  self.suppress_reopen = true
  self:close()
  UIResizable.afterLoad(self, old, new)
end

--------------------------------------------------------------------------------
-- UIRoguelitePanel: Main Status Window (Stage, Cure Goal Bar, Rooms, Relics)
--------------------------------------------------------------------------------
class "UIRoguelitePanel" (UIResizable)

---@type UIRoguelitePanel
local UIRoguelitePanel = _G["UIRoguelitePanel"]

function UIRoguelitePanel:UIRoguelitePanel(ui)
  self:UIResizable(ui, 560, 410, col_bg)

  self.ui = ui
  self.mod_transient = true
  self.modal_class = "roguelite_draft_panel"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self.progress_frac = 0

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.panel_font = font

  local header = self:addBevelPanel(12, 10, 512, 24, col_header)
  header:setLabel("ROGUELITE DRAFT CLIMB - STAGES, ROOMS & RELICS", font, "center"):setAutoClip(true)
  header.lowered = true

  local x_btn_panel = self:addBevelPanel(528, 10, 20, 24, col_close)
  x_btn_panel:setLabel("X", font, "center")
  x_btn_panel:makeButton(0, 0, 20, 24, nil, self.close):setTooltip("Close panel")

  -- Row 1: 3 KPI tiles
  self.tile_stage = self:addBevelPanel(12, 40, 174, 44, col_tile)
  self.tile_stage:setLabel({"", ""}, font, "center")
  self.tile_stage.lowered = true

  self.tile_timer = self:addBevelPanel(193, 40, 174, 44, col_tile)
  self.tile_timer:setLabel({"", ""}, font, "center")
  self.tile_timer.lowered = true

  self.tile_reroll = self:addBevelPanel(374, 40, 174, 44, col_tile)
  self.tile_reroll:setLabel({"", ""}, font, "center")
  self.tile_reroll.lowered = true

  -- Row 2: Cure Goal Progress Bar
  local goal_box = self:addBevelPanel(12, 90, 536, 40, col_tile)
  goal_box.lowered = true

  self.goal_label = self:addColourPanel(18, 92, 524, 18, col_tile.red, col_tile.green, col_tile.blue)
  self.goal_label:setLabel("", font, "center"):setAutoClip(true)

  local bar_frame = self:addBevelPanel(18, 112, 524, 12, col_inset)
  bar_frame.lowered = true

  -- Row 3: Unlocked Rooms
  local rooms_box = self:addBevelPanel(12, 136, 536, 112, col_tile)
  rooms_box.lowered = true

  self.rooms_header = self:addBevelPanel(18, 141, 524, 18, col_header)
  self.rooms_header:setLabel("UNLOCKED ROOMS", font, "center"):setAutoClip(true)
  self.rooms_header.lowered = true

  self.rooms_list = self:addBevelPanel(18, 162, 524, 80, col_inset)
  self.rooms_list:setLabel({""}, font, "left")
  self.rooms_list.lowered = true

  -- Row 4: Active Relics (2x4 grid)
  local relics_box = self:addBevelPanel(12, 254, 536, 106, col_tile)
  relics_box.lowered = true

  self.relics_header = self:addBevelPanel(18, 258, 524, 18, col_header)
  self.relics_header:setLabel("ACTIVE RELICS (0 of 8)", font, "center"):setAutoClip(true)
  self.relics_header.lowered = true

  self.relic_panels = {}
  for idx, relic in ipairs(Data.RELICS) do
    local col = (idx - 1) % 2
    local row = math.floor((idx - 1) / 2)
    local rx = 18 + col * 265
    local ry = 279 + row * 19
    local rp = self:addBevelPanel(rx, ry, 259, 17, col_relic_off)
    rp:setLabel(relic.name, font, "left"):setAutoClip(true)
    rp:setTooltip(relic.name .. ": " .. relic.effect)
    self.relic_panels[relic.id] = rp
  end

  -- Row 5: Open Draft & Close
  self.btn_draft_panel = self:addBevelPanel(12, 368, 262, 30, col_draft_ready)
  self.btn_draft_panel:setLabel("Open Draft", font, "center")
  self.btn_draft = self.btn_draft_panel:makeButton(0, 0, 262, 30, nil, self.onOpenDraft)
  self.btn_draft:setTooltip("Open the 3-choice Department Pack or Relic Draft dialog.")

  local btn_close_panel = self:addBevelPanel(286, 368, 262, 30, col_btn)
  btn_close_panel:setLabel("Close (Ctrl+Shift+4)", font, "center")
  btn_close_panel:makeButton(0, 0, 262, 30, nil, self.close)
    :setTooltip("Close the Roguelite Draft Climb status panel.")

  self:setPosition(0.5, 0.5)
  self:refresh()
end

function UIRoguelitePanel:draw(canvas, x, y)
  UIResizable.draw(self, canvas, x, y)
  local frac = self.progress_frac or 0
  if frac > 0 then
    local app = rawget(_G, "TheApp")
    if app and app.video then
      local s = app.config.ui_scale or 1
      local bx = self.x * s + x + 20 * s
      local by = self.y * s + y + 114 * s
      local bw = math.max(2 * s, math.floor(520 * math.min(1, frac) * s))
      local bh = 8 * s
      local fill_col = frac >= 0.8 and app.video:mapRGB(88, 198, 118) or app.video:mapRGB(142, 102, 224)
      canvas:drawRect(fill_col, bx, by, bw, bh)
    end
  end
end

function UIRoguelitePanel:refresh()
  if self.closed then return end
  local st = Engine.getState()
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hosp = world and world.hospitals and world.hospitals[1]

  if not st then
    self.tile_stage:setLabel({ "STAGE 1", "Mode Inactive" })
    self.tile_timer:setLabel({ "Timer: 35d", "Drafts: 0" })
    self.tile_reroll:setLabel({ "Rerolls: 1", "Relics: 0 of 8" })
    self.goal_label:setLabel("Activate Roguelite Draft Climb from Game Modes menu!")
    self.progress_frac = 0
    return
  end

  local stage = st.stage or 1
  local cures = st.stage_cures or 0
  local goal = st.stage_goal or Data.getStageGoal(stage)
  local pending = st.pending_drafts and #st.pending_drafts or 0
  local relics_owned = Engine.getRelicCount()

  self.tile_stage:setLabel({
    string.format("STAGE %d (Best: %d)", stage, Engine.getBestStage()),
    string.format("Total Cures: %d", st.total_cures or 0),
  })
  self.tile_timer:setLabel({
    string.format("Next Timer Draft: %dd", st.days_until_draft or 35),
    string.format("Drafts Ready: %d", pending),
  })
  self.tile_reroll:setLabel({
    string.format("Rerolls Left: %d", st.rerolls_left or 0),
    string.format("Relics: %d of %d", relics_owned, #Data.RELICS),
  })

  self.progress_frac = math.max(0, math.min(1, cures / math.max(1, goal)))
  local next_reward = ((stage + 1) % 2 == 0) and "+Pack & +Relic!" or "+Department Pack"
  self.goal_label:setLabel(string.format(
    "Stage %d Cure Goal: %d of %d Cures (%d%%) - Clear Reward: %s",
    stage, cures, goal, math.floor(self.progress_frac * 100), next_reward
  ))

  -- Unlocked rooms breakdown
  local total_map_rooms = 0
  local unlocked_names = {}
  local locked_count = 0
  if hosp and type(hosp.room_discoveries) == "table" then
    local sorted_ids = {}
    for rid in pairs(hosp.room_discoveries) do
      total_map_rooms = total_map_rooms + 1
      sorted_ids[#sorted_ids + 1] = rid
    end
    table.sort(sorted_ids, function(a, b)
      local sa = Data.CORE_STARTER_ROOMS[a] and 0 or 1
      local sb = Data.CORE_STARTER_ROOMS[b] and 0 or 1
      if sa ~= sb then return sa < sb end
      return a < b
    end)
    for _, rid in ipairs(sorted_ids) do
      if st.unlocked_rooms[rid] then
        unlocked_names[#unlocked_names + 1] = Data.getRoomShortName(rid)
      else
        locked_count = locked_count + 1
      end
    end
  else
    for rid, v in pairs(st.unlocked_rooms or {}) do
      if v then unlocked_names[#unlocked_names + 1] = Data.getRoomShortName(rid) end
    end
    total_map_rooms = #unlocked_names
  end

  local curable_count = (world and world.available_diseases and #world.available_diseases) or 0
  self.rooms_header:setLabel(string.format(
    "UNLOCKED ROOMS (%d of %d on Map) - Curable Diseases: %d",
    #unlocked_names, total_map_rooms, curable_count
  ))

  -- Word-wrap room names cleanly across 3-4 lines inside 524px (~70 chars/line)
  local lines = {}
  local cur_line = ""
  for _, rname in ipairs(unlocked_names) do
    local sep = (cur_line == "") and "" or ", "
    if #cur_line + #sep + #rname > 68 then
      lines[#lines + 1] = cur_line
      cur_line = rname
    else
      cur_line = cur_line .. sep .. rname
    end
  end
  if cur_line ~= "" then
    lines[#lines + 1] = cur_line
  end
  if #lines == 0 then
    lines[1] = "None unlocked"
  end
  if locked_count > 0 then
    lines[#lines + 1] = string.format("Locked rooms on map: %d (unlock via Department Packs)", locked_count)
  else
    lines[#lines + 1] = "All map rooms unlocked! Drafts now offer Relics & Grants."
  end
  self.rooms_list:setLabel(lines)

  -- Relics 2x4 grid
  self.relics_header:setLabel(string.format("ACTIVE RELICS (%d of %d)", relics_owned, #Data.RELICS))
  for _, relic in ipairs(Data.RELICS) do
    local rp = self.relic_panels[relic.id]
    if rp then
      if st.relics and st.relics[relic.id] then
        setPanelColor(rp, relic.accent)
        rp:setLabel("(ON) " .. relic.name)
      else
        setPanelColor(rp, col_relic_off)
        rp:setLabel("(--) " .. relic.name)
      end
    end
  end

  -- Open Draft button
  if pending > 0 then
    setPanelColor(self.btn_draft_panel, col_draft_ready)
    self.btn_draft_panel:setLabel(string.format("Open Draft (%d Ready!)", pending))
  else
    setPanelColor(self.btn_draft_panel, col_preview)
    self.btn_draft_panel:setLabel("Preview Draft Cards")
  end
end

function UIRoguelitePanel:onOpenDraft()
  local st = Engine.getState()
  local ui = self.ui
  local existing = ui:getWindow(UIRogueliteDraft)
  if existing then
    existing.suppress_reopen = true
    existing:close()
  end
  self:close()
  local is_preview = not (st and st.pending_drafts and #st.pending_drafts > 0)
  ModLoader.openWindow(ui, UIRogueliteDraft(ui, is_preview, nil, true))
end

function UIRoguelitePanel:afterLoad(old, new)
  self:close()
  UIResizable.afterLoad(self, old, new)
end

return {
  UIRoguelitePanel = UIRoguelitePanel,
  UIRogueliteDraft = UIRogueliteDraft,
}
