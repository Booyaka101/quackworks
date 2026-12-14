-- Hospital Rush: Main Control & Status Window (Ctrl+F7) + Compact HUD Pill
-- Native CorsixTH UIResizable dialogs, safe at ui_scale = 3 on 4K & 640x480@1x.
-- 100% strict.lua & persistance.lua compliant (no closures on buttons, mod_transient).

local Data = ModLoader.requireModFile("hospital_rush", "data.lua")
local Engine = ModLoader.requireModFile("hospital_rush", "engine.lua")
local UIRushPerkDraft = ModLoader.requireModFile("hospital_rush", "ui_perk_draft.lua")

-- Cohesive QuackWorks theme palette (via ModLoader.THEME with clean fallback)
local T = (ModLoader and ModLoader.THEME) or {}
local col_bg = T.bg or { red = 154, green = 146, blue = 198 }
local col_header = T.header or { red = 174, green = 166, blue = 218 }
local col_tile = T.panel or { red = 134, green = 126, blue = 178 }
local col_inset = T.inset or { red = 118, green = 110, blue = 162 }
local col_start = T.btn_primary or { red = 98, green = 158, blue = 118 }
local col_pause = T.warn or { red = 204, green = 152, blue = 68 }
local col_reset = T.danger or { red = 198, green = 84, blue = 90 }
local col_draft = T.warn or { red = 204, green = 152, blue = 68 }
local col_draft_idle = T.accent or { red = 104, green = 148, blue = 192 }
local col_btn = T.btn or { red = 154, green = 146, blue = 198 }
local col_close = T.close_btn or { red = 186, green = 96, blue = 102 }
local col_perk_off = T.neutral or { red = 127, green = 123, blue = 149 }
local col_hud_bg = T.panel or { red = 134, green = 126, blue = 178 }
local col_hud_paused = T.warn or { red = 204, green = 152, blue = 68 }
local col_hud_draft = T.warn or { red = 204, green = 152, blue = 68 }

local function hasOpenFullscreen(ui)
  if not ui or not ui.windows then return false end
  local UIFullscreen = rawget(_G, "UIFullscreen")
  if not UIFullscreen then return false end
  local wins = ui.windows
  for i = 1, #wins do
    local w = wins[i]
    if w and not w.closed and w.visible ~= false and class.is(w, UIFullscreen) then
      return true
    end
  end
  return false
end

local function setPanelColor(panel, col)
  panel:setColour(col)
  if TheApp and TheApp.video then
    panel.lowered_colour = TheApp.video:mapRGB(col.red, col.green, col.blue)
  end
end

--------------------------------------------------------------------------------
-- UIRushPanel: Main Control & Status Window (toggled via Ctrl+F7 or Mods menu)
--------------------------------------------------------------------------------
class "UIRushPanel" (UIResizable)

---@type UIRushPanel
local UIRushPanel = _G["UIRushPanel"]

function UIRushPanel:UIRushPanel(ui)
  self:UIResizable(ui, 480, 414, col_bg)

  self.ui = ui
  self.mod_transient = true
  self.modal_class = "hospital_rush_panel"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.rush_font = font

  -- Header
  local header = self:addBevelPanel(12, 10, 456, 24, col_header)
  header:setLabel("HOSPITAL RUSH - WAVE & MUTATOR MODE", font, "center"):setAutoClip(true)
  header.lowered = true

  -- Row 1: 3 Status / Wave / Score tiles
  self.tile_wave = self:addBevelPanel(12, 40, 146, 46, col_tile)
  self.tile_wave:setLabel({"", ""}, font, "center")
  self.tile_wave.lowered = true

  self.tile_timer = self:addBevelPanel(166, 40, 148, 46, col_tile)
  self.tile_timer:setLabel({"", ""}, font, "center")
  self.tile_timer.lowered = true

  self.tile_score = self:addBevelPanel(322, 40, 146, 46, col_tile)
  self.tile_score:setLabel({"", ""}, font, "center")
  self.tile_score.lowered = true

  -- Row 2: Active Mutator card + Live Quarter Impact telemetry bar
  local mut_box = self:addBevelPanel(12, 94, 456, 108, col_tile)
  mut_box.lowered = true

  self.mut_banner = self:addBevelPanel(18, 100, 444, 22, col_header)
  self.mut_banner:setLabel("", font, "center"):setAutoClip(true)

  self.mut_summary = self:addBevelPanel(18, 125, 444, 20, col_inset)
  self.mut_summary:setLabel("", font, "center"):setAutoClip(true)
  self.mut_summary.lowered = true

  self.mut_details = self:addColourPanel(18, 148, 444, 26, col_tile.red, col_tile.green, col_tile.blue)
  self.mut_details:setLabel({""}, font, "left")

  self.mut_impact = self:addBevelPanel(18, 177, 444, 20, col_inset)
  self.mut_impact:setLabel("", font, "center"):setAutoClip(true)
  self.mut_impact.lowered = true

  -- Row 3: Active Perks (2x4 grid showing all 8 perks with stack badges)
  local perks_box = self:addBevelPanel(12, 210, 456, 116, col_tile)
  perks_box.lowered = true

  self.perks_header = self:addBevelPanel(18, 215, 444, 19, col_header)
  self.perks_header:setLabel("ACTIVE PERKS", font, "center"):setAutoClip(true)
  self.perks_header.lowered = true

  self.perk_panels = {}
  for idx, perk in ipairs(Data.PERKS) do
    local col = (idx - 1) % 2
    local row = math.floor((idx - 1) / 2)
    local px = 18 + col * 226
    local py = 238 + row * 21
    local p = self:addBevelPanel(px, py, 218, 19, col_perk_off)
    p:setLabel(perk.name, font, "left"):setAutoClip(true)
    p:setTooltip(perk.name .. ": " .. perk.effect)
    self.perk_panels[perk.id] = p
  end

  -- Row 4: Primary controls
  self.btn_start_panel = self:addBevelPanel(12, 334, 146, 28, col_start)
  self.btn_start_panel:setLabel("Start Rush", font, "center")
  self.btn_start = self.btn_start_panel:makeButton(0, 0, 146, 28, nil, self.onStartOrPause)
  self.btn_start:setTooltip("Start a Hospital Rush run or Pause or Resume the current wave.")

  self.btn_draft_panel = self:addBevelPanel(166, 334, 148, 28, col_draft_idle)
  self.btn_draft_panel:setLabel("Preview Perks", font, "center")
  self.btn_draft = self.btn_draft_panel:makeButton(0, 0, 148, 28, nil, self.onOpenDraft)
  self.btn_draft:setTooltip("Claim an earned Perk Draft or preview the 3-choice Perk Draft dialog.")

  self.btn_reset_panel = self:addBevelPanel(322, 334, 146, 28, col_reset)
  self.btn_reset_panel:setLabel("Reset Run", font, "center")
  self.btn_reset = self.btn_reset_panel:makeButton(0, 0, 146, 28, nil, self.onResetRun)
  self.btn_reset:setTooltip("End the current Hospital Rush run and clear all active mutators and perks.")

  -- Row 5: HUD toggle & Close
  self.btn_hud_panel = self:addBevelPanel(12, 370, 222, 28, col_btn)
  self.btn_hud_panel:setLabel("HUD Pill: ON", font, "center")
  self.btn_hud = self.btn_hud_panel:makeButton(0, 0, 222, 28, nil, self.onToggleHud)
  self.btn_hud:setTooltip("Show or hide the compact top-right Hospital Rush status pill while active.")

  local btn_close_panel = self:addBevelPanel(244, 370, 224, 28, col_close)
  btn_close_panel:setLabel("Close (Ctrl+F7 or Esc)", font, "center")
  btn_close_panel:makeButton(0, 0, 224, 28, nil, self.close)
    :setTooltip("Close the Hospital Rush control panel.")

  self:setPosition(0.5, 0.5)
  self:refresh()
end

function UIRushPanel:refresh()
  if self.closed then return end
  local st = Engine.getState()
  local mut = Engine.getActiveMutator()
  local world = TheApp and TheApp.world

  -- Status & Wave tile
  if not st.active then
    self.tile_wave:setLabel({ "MODE: STANDBY", "Ready on Any Map" })
    self.tile_timer:setLabel({ "Quarterly Mutators", "Annual Perk Drafts" })
  elseif st.paused then
    self.tile_wave:setLabel({ "STATUS: PAUSED", string.format("Wave %d - Q%d of 4", st.wave, st.quarter) })
    local days = Engine.getDaysRemainingInQuarter(world)
    self.tile_timer:setLabel({ string.format("Next Roll: %dd", days), "Scaling: Paused" })
  else
    local is_boss_now = mut and mut.is_boss
    local w_status = is_boss_now and "BOSS WAVE!" or "STATUS: ACTIVE"
    self.tile_wave:setLabel({ w_status, string.format("Wave %d - Q%d of 4", st.wave, st.quarter) })
    local days = Engine.getDaysRemainingInQuarter(world)
    local spawn_mult = Data.getWaveSpawnMultiplier(st.wave)
    if st.mutator_id == "flu_surge" then
      spawn_mult = spawn_mult * 1.50
    elseif st.mutator_id == "boss_bloaty_blitz" then
      spawn_mult = spawn_mult * 1.80
    end
    self.tile_timer:setLabel({ string.format("Next Roll: %dd", days), string.format("Arrivals: %.2fx", spawn_mult) })
  end

  self.tile_score:setLabel({
    "Score: " .. Data.formatNumber(st.score),
    string.format("Best: %s W%d", Data.formatNumber(Engine.getBestScore()), Engine.getBestWave()),
  })

  -- Mutator card
  if st.active and mut then
    local prefix = st.paused and "(PAUSED) " or (mut.is_boss and "BOSS CRISIS: " or "ACTIVE MUTATOR: ")
    setPanelColor(self.mut_banner, st.paused and col_hud_paused or mut.accent)
    self.mut_banner:setLabel(prefix .. mut.name:upper())
    self.mut_summary:setLabel(mut.summary)
    self.mut_details:setLabel({ mut.details })
  else
    setPanelColor(self.mut_banner, col_header)
    self.mut_banner:setLabel("NO ACTIVE MUTATOR")
    self.mut_summary:setLabel("Press 'Start Rush' to begin Wave 1 + Starter Perk Draft!")
    self.mut_details:setLabel({ "Survive quarterly mutators, Wave 3 Boss Crises, and draft stackable perks!" })
  end
  self.mut_impact:setLabel(Engine.getQuarterImpactText())

  -- Perks grid
  local total_perks = Engine.getTotalPerkCount()
  local trophies = st.boss_trophies or 0
  if trophies > 0 then
    self.perks_header:setLabel(string.format(
      "PERKS (%d) - Trophies: %d - Cured: %d, Deaths: %d",
      total_perks, trophies, st.cured_in_rush, st.deaths_in_rush
    ))
  else
    self.perks_header:setLabel(string.format(
      "PERKS (%d) - Cured: %d, Deaths: %d, Repairs: %d",
      total_perks, st.cured_in_rush, st.deaths_in_rush, st.repairs_in_rush
    ))
  end
  for _, perk in ipairs(Data.PERKS) do
    local p = self.perk_panels[perk.id]
    if p then
      local stacks = (st.perks and st.perks[perk.id]) or 0
      if stacks > 0 then
        setPanelColor(p, perk.accent)
        p:setLabel(string.format("(x%d) %s", stacks, perk.name))
      else
        setPanelColor(p, col_perk_off)
        p:setLabel("(--) " .. perk.name)
      end
    end
  end

  -- Start / Pause / Resume button
  self.btn_start:enable(true)
  if not st.active then
    setPanelColor(self.btn_start_panel, col_start)
    self.btn_start_panel:setLabel("Start Rush")
  elseif st.paused then
    setPanelColor(self.btn_start_panel, col_start)
    self.btn_start_panel:setLabel("Resume Rush")
  else
    setPanelColor(self.btn_start_panel, col_pause)
    self.btn_start_panel:setLabel("Pause Rush")
  end

  -- Draft button (read-only preview when no pending draft so live runs cannot be cheesed)
  self.btn_draft:enable(true)
  if st.active and st.pending_drafts > 0 then
    setPanelColor(self.btn_draft_panel, col_draft)
    self.btn_draft_panel:setLabel(string.format("Claim Perk (%d)!", st.pending_drafts))
  else
    setPanelColor(self.btn_draft_panel, col_draft_idle)
    self.btn_draft_panel:setLabel("Preview Perks")
  end

  -- Reset button
  self.btn_reset:enable(st.active)

  -- HUD toggle button
  self.btn_hud_panel:setLabel(Engine.isHudEnabled() and "HUD Pill: ON" or "HUD Pill: OFF")
end

function UIRushPanel:onStartOrPause()
  local st = Engine.getState()
  if not st.active then
    Engine.startRun(self.ui)
  else
    Engine.togglePause(self.ui)
  end
  if not self.closed then
    self:refresh()
  end
end

function UIRushPanel:onOpenDraft()
  local st = Engine.getState()
  local ui = self.ui
  local existing = ui:getWindow(UIRushPerkDraft)
  if existing then
    existing.suppress_reopen = true
    existing:close()
  end
  -- Close Rush panel cleanly while Perk Draft is open (no peeking behind it!) and reopen afterward
  self:close()
  if st.active and st.pending_drafts > 0 then
    ModLoader.openWindow(ui, UIRushPerkDraft(ui, false, "HOSPITAL RUSH - CLAIM PERK DRAFT", true))
  else
    ModLoader.openWindow(ui, UIRushPerkDraft(ui, true, "PERK DRAFT (PREVIEW ONLY)", true))
  end
end

function UIRushPanel:onResetRun()
  Engine.resetRun(self.ui)
  self:refresh()
end

function UIRushPanel:onToggleHud()
  Engine.setHudEnabled(not Engine.isHudEnabled())
  self:refresh()
end

function UIRushPanel:afterLoad(old, new)
  self:close()
  UIResizable.afterLoad(self, old, new)
end

--------------------------------------------------------------------------------
-- UIRushHud: Compact non-intrusive HUD Pill while Hospital Rush is active
--------------------------------------------------------------------------------
class "UIRushHud" (UIResizable)

---@type UIRushHud
local UIRushHud = _G["UIRushHud"]

function UIRushHud:UIRushHud(ui)
  self:UIResizable(ui, 268, 42, col_hud_bg)
  if self.overrideMinSize and self.setSize then
    self:overrideMinSize(160, 42)
    self:setSize(268, 42)
  end

  self.ui = ui
  self.mod_transient = true
  self.modal_class = "hospital_rush_hud"
  self.esc_closes = false
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.rush_font = font

  self.top_panel = self:addBevelPanel(4, 3, 260, 17, col_header)
  self.top_panel:setLabel("", font, "center"):setAutoClip(true)

  self.bot_panel = self:addBevelPanel(4, 22, 260, 17, col_inset)
  self.bot_panel:setLabel("", font, "center"):setAutoClip(true)
  self.bot_panel.lowered = true

  -- Clickable overlay button on the top banner opens Rush panel (right-click opens draft if pending)
  self.open_btn = self.top_panel:makeButton(0, 0, 260, 36, nil, self.onClickHud, self, self.onRightClickHud)
  self.open_btn:setTooltip("Hospital Rush HUD - Left-click to open Rush Panel (Ctrl+F7). Drag border to move.")

  self:setPosition(-12, 22)
  self:refresh()
  if ModLoader and ModLoader.repositionDockCards then
    ModLoader.repositionDockCards()
  end
end

function UIRushHud:syncVisibility()
  if self.closed then return end
  local want_visible = not hasOpenFullscreen(self.ui)
  if self.visible ~= want_visible then
    self.visible = want_visible
    if ModLoader and ModLoader.repositionDockCards then
      ModLoader.repositionDockCards()
    end
  end
end

function UIRushHud:onTick()
  if UIResizable.onTick then
    UIResizable.onTick(self)
  end
  self:syncVisibility()
end

function UIRushHud:refresh()
  if self.closed then return end
  if not self.ui or self.ui.map_editor or not TheApp or not TheApp.world
      or (TheApp.world.map and TheApp.world.map.level_number == "MAP EDITOR") then
    self:close()
    return
  end
  local st = Engine.getState()
  local mut = Engine.getActiveMutator()
  local world = TheApp and TheApp.world
  local days = Engine.getDaysRemainingInQuarter(world)

  if not st.active then
    self:close()
    return
  end

  self:syncVisibility()

  if st.paused then
    setPanelColor(self.top_panel, col_hud_paused)
    self.top_panel:setLabel(string.format("PAUSED - W%d Q%d - %s", st.wave, st.quarter, mut and mut.short_tag or "NONE"))
  else
    setPanelColor(self.top_panel, mut and mut.accent or col_header)
    self.top_panel:setLabel(string.format("W%d Q%d - %s (%dd)", st.wave, st.quarter, mut and mut.short_tag or "NONE", days))
  end

  if st.pending_drafts > 0 then
    setPanelColor(self.bot_panel, col_hud_draft)
    self.bot_panel:setLabel(string.format("PERK DRAFT READY (%d)!", st.pending_drafts))
  else
    setPanelColor(self.bot_panel, col_inset)
    self.bot_panel:setLabel(string.format(
      "Score: %s - Perks: %d",
      Data.formatNumber(st.score), Engine.getTotalPerkCount()
    ))
  end
end

function UIRushHud:close()
  UIResizable.close(self)
  if ModLoader and ModLoader.repositionDockCards then
    ModLoader.repositionDockCards()
  end
end

function UIRushHud:onClickHud()
  local draft = self.ui:getWindow(UIRushPerkDraft)
  if draft then
    draft.suppress_reopen = true
    draft:close()
  end
  local existing = self.ui:getWindow(UIRushPanel)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(self.ui, UIRushPanel(self.ui))
  end
end

function UIRushHud:onRightClickHud()
  local st = Engine.getState()
  if st.active and st.pending_drafts > 0 then
    local panel = self.ui:getWindow(UIRushPanel)
    local had_panel = panel ~= nil
    if panel then
      panel:close()
    end
    local existing = self.ui:getWindow(UIRushPerkDraft)
    if not existing then
      ModLoader.openWindow(self.ui, UIRushPerkDraft(self.ui, false, "HOSPITAL RUSH - CLAIM PERK DRAFT", had_panel))
    end
  else
    self:onClickHud()
  end
end

function UIRushHud:afterLoad(old, new)
  self:close()
  UIResizable.afterLoad(self, old, new)
end

return {
  UIRushPanel = UIRushPanel,
  UIRushHud = UIRushHud,
}
