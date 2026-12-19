-- Hospital Rush: End-of-Year / Starter / Preview 3-Choice Perk Draft Dialog
-- Native CorsixTH UIResizable dialog, safe at ui_scale = 3 on 4K & 640x480@1x.
-- 100% strict.lua & persistance.lua compliant (no closures on buttons, mod_transient).

local Data = ModLoader.requireModFile("hospital_rush", "data.lua")
local Engine = ModLoader.requireModFile("hospital_rush", "engine.lua")

class "UIRushPerkDraft" (UIResizable)

---@type UIRushPerkDraft
local UIRushPerkDraft = _G["UIRushPerkDraft"]

local T = (ModLoader and ModLoader.THEME) or {}
local col_bg = T.bg or { red = 154, green = 146, blue = 198 }
local col_header = T.header or { red = 174, green = 166, blue = 218 }
local col_sub = T.panel or { red = 134, green = 126, blue = 178 }
local col_card = T.row or { red = 144, green = 136, blue = 188 }
local col_title = T.header or { red = 174, green = 166, blue = 218 }
local col_inset = T.inset or { red = 118, green = 110, blue = 162 }
local col_select = T.btn_primary or { red = 98, green = 158, blue = 118 }
local col_preview = T.accent or { red = 104, green = 148, blue = 192 }
local col_reroll = T.warn or { red = 204, green = 152, blue = 68 }
local col_close = T.close_btn or { red = 186, green = 96, blue = 102 }

function UIRushPerkDraft:UIRushPerkDraft(ui, is_test_mode, header_text, reopen_panel)
  self:UIResizable(ui, 560, 330, col_bg)

  self.ui = ui
  self.mod_transient = true
  self.modal_class = "hospital_rush_draft"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  self.is_test_mode = is_test_mode == true
  self.reopen_panel = reopen_panel == true
  self.suppress_reopen = false
  self.rerolled = false
  self.choice_ids = {}

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.rush_font = font

  -- Header
  local title = header_text or (self.is_test_mode and "PERK DRAFT (PREVIEW ONLY)" or "HOSPITAL RUSH - PERK DRAFT")
  self.header_panel = self:addBevelPanel(12, 10, 536, 24, col_header)
  self.header_panel:setLabel(title, font, "center"):setAutoClip(true)
  self.header_panel.lowered = true

  -- Subtitle
  local st = Engine.getState()
  local sub_text
  if self.is_test_mode then
    sub_text = (st and st.active)
      and "Preview only - active run perks and score are unchanged."
      or "Preview mode - Start a Rush run to draft and keep perks!"
  else
    sub_text = "Choose 1 of 3 stackable perks for your hospital:"
  end
  self.subtitle_panel = self:addBevelPanel(12, 38, 536, 20, col_sub)
  self.subtitle_panel:setLabel(sub_text, font, "center"):setAutoClip(true)
  self.subtitle_panel.lowered = true

  -- 3 side-by-side perk cards
  self.card_badges = {}
  self.card_titles = {}
  self.card_effects = {}
  self.card_flavors = {}
  self.card_buttons = {}

  local btn_col = self.is_test_mode and col_preview or col_select
  local btn_text = self.is_test_mode and "PREVIEW PERK" or "SELECT PERK"
  local btn_tip = self.is_test_mode
    and "Preview this perk description without changing any active run."
    or "Draft this perk and apply its effect immediately."

  for i = 1, 3 do
    local cx = 12 + (i - 1) * 182
    local card = self:addBevelPanel(cx, 66, 172, 212, col_card)
    card.lowered = true

    local badge = self:addBevelPanel(cx + 6, 72, 160, 20, col_header)
    badge:setLabel("", font, "center"):setAutoClip(true)
    self.card_badges[i] = badge

    local ptitle = self:addBevelPanel(cx + 6, 96, 160, 24, col_title)
    ptitle:setLabel("", font, "center"):setAutoClip(true)
    self.card_titles[i] = ptitle

    local eff = self:addBevelPanel(cx + 6, 124, 160, 62, col_inset)
    eff:setLabel({""}, font, "left")
    eff.lowered = true
    self.card_effects[i] = eff

    local flv = self:addColourPanel(cx + 6, 190, 160, 48, col_card.red, col_card.green, col_card.blue)
    flv:setLabel({""}, font, "left")
    self.card_flavors[i] = flv

    local btn_panel = self:addBevelPanel(cx + 12, 244, 148, 26, btn_col)
    btn_panel:setLabel(btn_text, font, "center")
    local btn = btn_panel:makeButton(0, 0, 148, 26, nil, self.onSelectPerk)
    btn.perk_index = i
    btn:setTooltip(btn_tip)
    self.card_buttons[i] = btn
  end

  -- Bottom footer buttons
  local reroll_panel = self:addBevelPanel(12, 288, 170, 28, col_reroll)
  reroll_panel:setLabel("Reroll Choices (1)", font, "center")
  self.reroll_panel = reroll_panel
  self.reroll_btn = reroll_panel:makeButton(0, 0, 170, 28, nil, self.onReroll)
  self.reroll_btn:setTooltip("Draw 3 fresh perk choices (1 free reroll per draft).")

  local close_label = self.is_test_mode and "Close Preview" or "Decide Later (Esc)"
  local close_panel = self:addBevelPanel(378, 288, 170, 28, col_close)
  close_panel:setLabel(close_label, font, "center")
  close_panel:makeButton(0, 0, 170, 28, nil, self.close)
    :setTooltip("Close this dialog. Any earned draft remains available in the Rush panel.")

  self:setPosition(0.5, 0.5)
  self:rollChoices()
end

function UIRushPerkDraft:rollChoices()
  local drawn = Data.drawRandomPerks(3)
  local st = Engine.getState()
  local perks_owned = (st and st.perks) or {}

  self.choice_ids = {}
  for i = 1, 3 do
    local perk = drawn[i]
    if perk then
      self.choice_ids[i] = perk.id
      local cur = perks_owned[perk.id] or 0
      local badge_txt
      if self.is_test_mode then
        badge_txt = cur > 0
          and string.format("(%s) Owned x%d", perk.category, cur)
          or string.format("(%s) PREVIEW", perk.category)
      else
        badge_txt = cur > 0
          and string.format("(%s) Lv.%d to Lv.%d", perk.category, cur, cur + 1)
          or string.format("(%s) NEW PERK", perk.category)
      end

      self.card_badges[i]:setColour(perk.accent)
      self.card_badges[i]:setLabel(badge_txt)
      self.card_titles[i]:setLabel(perk.name)
      self.card_effects[i]:setLabel({perk.effect})
      self.card_flavors[i]:setLabel({perk.flavor})
      self.card_buttons[i]:setTooltip(perk.name .. ": " .. perk.effect)
    end
  end
end

function UIRushPerkDraft:onSelectPerk(_, btn)
  if not btn or not btn.perk_index then return end
  local perk_id = self.choice_ids[btn.perk_index]
  if not perk_id then return end
  Engine.selectPerk(perk_id, self.is_test_mode, self.ui)
  local st = Engine.getState()
  if not self.is_test_mode and st and st.active and (st.pending_drafts or 0) > 0 then
    -- Epic Boss Draft (2 picks) or queued drafts: seamlessly roll next 3 choices!
    self.rerolled = false
    self.reroll_panel:setLabel("Reroll Choices (1)")
    self.reroll_btn:enable(true)
    if self.header_panel then
      self.header_panel:setLabel(string.format("EPIC PERK DRAFT - %d PICK LEFT!", st.pending_drafts))
    end
    if self.subtitle_panel then
      self.subtitle_panel:setLabel("Boss Wave reward! Pick another stackable perk for your hospital:")
    end
    self:rollChoices()
    return
  end
  self:close()
end

function UIRushPerkDraft:onReroll()
  if self.rerolled then return end
  self.rerolled = true
  self:rollChoices()
  self.reroll_panel:setLabel("Reroll Used (0)")
  self.reroll_btn:enable(false)
end

function UIRushPerkDraft:close()
  local should_reopen = self.reopen_panel and not self.suppress_reopen
  self.reopen_panel = false
  UIResizable.close(self)
  if should_reopen and self.ui and not self.ui.map_editor and TheApp and TheApp.world then
    local RushPanelClass = rawget(_G, "UIRushPanel")
    if RushPanelClass and not self.ui:getWindow(RushPanelClass) then
      ModLoader.openWindow(self.ui, RushPanelClass(self.ui))
    end
  end
end

function UIRushPerkDraft:afterLoad(old, new)
  self.suppress_reopen = true
  self:close()
  UIResizable.afterLoad(self, old, new)
end

return UIRushPerkDraft
