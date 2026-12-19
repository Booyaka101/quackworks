-- Strange Symptoms: UIModDiseases Codex & UICasebookExpansionCard
-- 100% strict.lua, persistance.lua (mod_transient = true, zero closures), and Font01V-safe ASCII.

local Diseases = ModLoader.requireModFile("strange_symptoms", "diseases.lua")
local Engine = ModLoader.requireModFile("strange_symptoms", "engine.lua")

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
  local t = ModLoader and ModLoader.THEME
  if type(t) == "table" then
    return t
  end
  return FALLBACK_THEME
end

local ROW_COUNT = 6

local function setPanelColor(panel, col)
  if not panel or not col then return end
  panel:setColour(col)
  local app = rawget(_G, "TheApp")
  if app and app.video and app.video.mapRGB then
    panel.lowered_colour = app.video:mapRGB(col.red, col.green, col.blue)
  end
end

local function badgeColor(badge, theme)
  if badge == "PSYCH" then return theme.accent end
  if badge == "DRUG" then return theme.ok end
  if badge == "SURGERY" then return theme.danger end
  if badge == "MACHINE" then return theme.warn end
  return theme.neutral
end

local function statusColor(kind, theme)
  if kind == "discovered" then return theme.ok end
  if kind == "active" then return theme.accent end
  if kind == "paused" then return theme.warn end
  return theme.neutral
end

--------------------------------------------------------------------------------
-- UIModDiseases: Browser & Toggle Dialog (Ctrl+Shift+D)
--------------------------------------------------------------------------------

class "UIModDiseases" (UIResizable)

---@type UIModDiseases
local UIModDiseases = _G["UIModDiseases"]

function UIModDiseases:UIModDiseases(ui, initial_disease_id)
  local theme = getTheme()
  self:UIResizable(ui, 580, 420, theme.bg)

  self.ui = ui
  self.hospital = ui.hospital
  self.mod_transient = true
  self.modal_class = "strange_symptoms_dialog"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local specs = Diseases.getSpecs()
  self.selected_id = initial_disease_id or (specs[1] and specs[1].id)
  self.status_message = "Click any condition to inspect its multi-stage cure and cause."
  self.rows = {}

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.codex_font = font

  -- Header Bar (y = 8, h = 22)
  local hdr = self:addBevelPanel(10, 8, 446, 22, theme.header)
  hdr:setLabel("STRANGE SYMPTOMS CODEX (Ctrl+Shift+D)", font, "center"):setAutoClip(true)
  hdr.lowered = true

  local btn_ref_p = self:addBevelPanel(462, 8, 74, 22, theme.btn)
  btn_ref_p:setLabel("Refresh", font, "center")
  btn_ref_p:makeButton(0, 0, 74, 22, nil, self.onRefreshClick)
    :setTooltip("Refresh discovery and hospital status")

  local btn_x_p = self:addBevelPanel(542, 8, 28, 22, theme.close_btn)
  btn_x_p:setLabel("X", font, "center")
  btn_x_p:makeButton(0, 0, 28, 22, nil, self.close)
    :setTooltip("Close Disease Codex (Esc)")

  -- Summary Strip (y = 34, h = 22)
  self.summary_panel = self:addBevelPanel(10, 34, 446, 22, theme.inset)
  self.summary_panel:setLabel("", font, "left"):setAutoClip(true)
  self.summary_panel.lowered = true

  local btn_enable_all_p = self:addBevelPanel(462, 34, 108, 22, theme.btn_primary)
  btn_enable_all_p:setLabel("Enable All 6", font, "center"):setAutoClip(true)
  btn_enable_all_p:makeButton(0, 0, 108, 22, nil, self.onEnableAllClick)
    :setTooltip("Enable all 6 Strange Symptoms diseases for patient spawning")

  -- Column Headers (y = 60, h = 20)
  self:addBevelPanel(10, 60, 166, 20, theme.header):setLabel("Condition", font, "left"):setAutoClip(true).lowered = true
  self:addBevelPanel(180, 60, 54, 20, theme.header):setLabel("Type", font, "center"):setAutoClip(true).lowered = true
  self:addBevelPanel(238, 60, 176, 20, theme.header):setLabel("Multi-Stage Cure", font, "left"):setAutoClip(true).lowered = true
  self:addBevelPanel(418, 60, 96, 20, theme.header):setLabel("Level Status", font, "center"):setAutoClip(true).lowered = true
  self:addBevelPanel(518, 60, 52, 20, theme.header):setLabel("Spawn", font, "center"):setAutoClip(true).lowered = true

  -- 6 Disease Rows (y = 84 .. 238, 24h each, step 26)
  for i = 1, ROW_COUNT do
    local ry = 84 + (i - 1) * 26
    local base_col = (i % 2 == 1) and theme.row or theme.row_alt

    local name_p = self:addBevelPanel(10, ry, 166, 24, base_col)
    name_p:setLabel("", font, "left"):setAutoClip(true)
    local name_btn = name_p:makeButton(0, 0, 166, 24, nil, self.onRowClick)
    name_btn.row_index = i

    local badge_p = self:addBevelPanel(180, ry, 54, 24, theme.neutral)
    badge_p:setLabel("", font, "center"):setAutoClip(true)
    local badge_btn = badge_p:makeButton(0, 0, 54, 24, nil, self.onRowClick)
    badge_btn.row_index = i

    local cure_p = self:addBevelPanel(238, ry, 176, 24, base_col)
    cure_p:setLabel("", font, "left"):setAutoClip(true)
    local cure_btn = cure_p:makeButton(0, 0, 176, 24, nil, self.onRowClick)
    cure_btn.row_index = i

    local status_p = self:addBevelPanel(418, ry, 96, 24, theme.neutral)
    status_p:setLabel("", font, "center"):setAutoClip(true)
    status_p.lowered = true

    local toggle_p = self:addBevelPanel(518, ry, 52, 24, theme.ok)
    toggle_p:setLabel("ON", font, "center"):setAutoClip(true)
    local toggle_btn = toggle_p:makeButton(0, 0, 52, 24, nil, self.onToggleClick)
    toggle_btn.row_index = i

    self.rows[i] = {
      name_p = name_p,
      name_btn = name_btn,
      badge_p = badge_p,
      badge_btn = badge_btn,
      cure_p = cure_p,
      cure_btn = cure_btn,
      status_p = status_p,
      toggle_p = toggle_p,
      toggle_btn = toggle_btn,
    }
  end

  -- Detail Inspector Box (y = 244, h = 138)
  local detail_bg = self:addBevelPanel(10, 244, 560, 138, theme.panel)
  detail_bg.lowered = true

  self.detail_title_p = self:addBevelPanel(14, 248, 398, 20, theme.header)
  self.detail_title_p:setLabel("", font, "left"):setAutoClip(true)
  self.detail_title_p.lowered = true

  self.detail_stats_p = self:addBevelPanel(416, 248, 150, 20, theme.header)
  self.detail_stats_p:setLabel("", font, "center"):setAutoClip(true)
  self.detail_stats_p.lowered = true

  self.detail_cause_p = self:addBevelPanel(14, 271, 552, 24, theme.row)
  self.detail_cause_p:setLabel("", font, "left"):setAutoClip(true)
  self.detail_cause_p.lowered = true

  self.detail_symptoms_p = self:addBevelPanel(14, 298, 552, 24, theme.row_alt)
  self.detail_symptoms_p:setLabel("", font, "left"):setAutoClip(true)
  self.detail_symptoms_p.lowered = true

  self.detail_cure_p = self:addBevelPanel(14, 325, 552, 24, theme.row)
  self.detail_cure_p:setLabel("", font, "left"):setAutoClip(true)
  self.detail_cure_p.lowered = true

  self.detail_diag_p = self:addBevelPanel(14, 352, 398, 24, theme.inset)
  self.detail_diag_p:setLabel("", font, "left"):setAutoClip(true)
  self.detail_diag_p.lowered = true

  self.spawn_p = self:addBevelPanel(416, 352, 150, 24, theme.btn)
  self.spawn_p:setLabel("Spawn Test Patient", font, "center"):setAutoClip(true)
  self.spawn_btn = self.spawn_p:makeButton(0, 0, 150, 24, nil, self.onSpawnClick)

  -- Bottom Status & Close Bar (y = 386, h = 24)
  self.status_panel = self:addBevelPanel(10, 386, 316, 24, theme.inset)
  self.status_panel:setLabel("", font, "left"):setAutoClip(true)
  self.status_panel.lowered = true

  local btn_cb_p = self:addBevelPanel(332, 386, 128, 24, theme.accent)
  btn_cb_p:setLabel("Drug Casebook", font, "center"):setAutoClip(true)
  btn_cb_p:makeButton(0, 0, 128, 24, nil, self.onOpenCasebookClick)
    :setTooltip("Open CorsixTH Drug Casebook")

  local btn_close_p = self:addBevelPanel(466, 386, 104, 24, theme.btn)
  btn_close_p:setLabel("Close (Esc)", font, "center"):setAutoClip(true)
  btn_close_p:makeButton(0, 0, 104, 24, nil, self.close)
    :setTooltip("Close Disease Codex")

  self:setDefaultPosition(0.5, 0.5)
  self:refresh()
end

function UIModDiseases:refresh()
  local theme = getTheme()
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  local hosp = self.hospital or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
  local summary = Engine.getCodexSummary(world, hosp)
  self.codex_items = summary.items

  self.summary_panel:setLabel(ModLoader.sanitizeFont01V(string.format(
    " %d Conditions  -  On Level: %d of %d  -  Discovered: %d of %d  -  Enabled: %d of %d",
    summary.total_count,
    summary.active_count,
    summary.total_count,
    summary.discovered_count,
    summary.total_count,
    summary.enabled_count,
    summary.total_count
  )))

  local selected_item = nil
  for i = 1, ROW_COUNT do
    local row = self.rows[i]
    local item = summary.items[i]
    if item then
      local is_sel = (item.id == self.selected_id)
      if is_sel then
        selected_item = item
      end
      local row_col = is_sel and theme.accent or ((i % 2 == 1) and theme.row or theme.row_alt)
      setPanelColor(row.name_p, row_col)
      setPanelColor(row.cure_p, row_col)
      setPanelColor(row.badge_p, badgeColor(item.cure_badge, theme))
      setPanelColor(row.status_p, statusColor(item.status_kind, theme))
      setPanelColor(row.toggle_p, item.enabled and theme.ok or theme.danger)

      row.name_p:setLabel(" " .. ModLoader.sanitizeFont01V(item.name))
      row.badge_p:setLabel(item.cure_badge)
      row.cure_p:setLabel(" " .. ModLoader.sanitizeFont01V(item.cure_chain))
      row.status_p:setLabel(ModLoader.sanitizeFont01V(item.status_label))
      row.toggle_p:setLabel(item.enabled and "ON" or "OFF")

      row.name_btn.disease_id = item.id
      row.badge_btn.disease_id = item.id
      row.cure_btn.disease_id = item.id
      row.toggle_btn.disease_id = item.id

      row.name_btn:setTooltip(ModLoader.sanitizeFont01V(
        item.name .. " (" .. item.visual_label .. " patient) - Click to inspect"
      ))
      row.cure_btn:setTooltip(ModLoader.sanitizeFont01V("Multi-Stage Cure: " .. item.cure_chain))
      row.toggle_btn:setTooltip(
        item.enabled and "Disable spawning new patients with this disease" or "Enable spawning this disease"
      )
    end
  end

  if not selected_item and summary.items[1] then
    selected_item = summary.items[1]
    self.selected_id = selected_item.id
  end

  if selected_item then
    self.detail_title_p:setLabel(ModLoader.sanitizeFont01V(string.format(
      " %s  (%s)  -  Base Fee: %s",
      selected_item.name,
      selected_item.visual_label,
      ModLoader.formatMoney(selected_item.cure_price)
    )))
    self.detail_stats_p:setLabel(ModLoader.sanitizeFont01V(string.format(
      "Cured %d - Died %d",
      selected_item.recoveries,
      selected_item.fatalities
    )))
    self.detail_cause_p:setLabel(ModLoader.sanitizeFont01V(" Cause: " .. selected_item.spec.cause))
    self.detail_symptoms_p:setLabel(ModLoader.sanitizeFont01V(" Symptoms: " .. selected_item.spec.symptoms))
    self.detail_cure_p:setLabel(ModLoader.sanitizeFont01V(" Cure: " .. selected_item.spec.cure))
    self.detail_diag_p:setLabel(ModLoader.sanitizeFont01V(" Diag: " .. selected_item.diag_list))

    local is_free = world and (world.free_build_mode == true)
    local can_spawn = is_free and selected_item.on_level and hosp and hosp.hasReceptionDesk and hosp:hasReceptionDesk(true)
    if is_free then
      if selected_item.on_level then
        setPanelColor(self.spawn_p, can_spawn and theme.btn_primary or theme.warn)
        self.spawn_p:setLabel("Spawn Test Patient")
        self.spawn_btn:enable(true)
        self.spawn_btn:setTooltip("Spawn a test patient with " .. selected_item.name .. " in Free Build mode")
      else
        setPanelColor(self.spawn_p, theme.neutral)
        self.spawn_p:setLabel("Room Not Unlocked")
        self.spawn_btn:enable(false)
        self.spawn_btn:setTooltip("Requires " .. selected_item.cure_chain .. " on this level")
      end
    else
      setPanelColor(self.spawn_p, theme.neutral)
      self.spawn_p:setLabel("Free Build Only")
      self.spawn_btn:enable(true)
      self.spawn_btn:setTooltip("Patient spawning is available in Free Build mode")
    end
  end

  self.status_panel:setLabel(" " .. ModLoader.sanitizeFont01V(self.status_message))
end

function UIModDiseases:onRefreshClick()
  self.status_message = "Codex refreshed."
  self:refresh()
end

function UIModDiseases:onRowClick(btn)
  local id = btn and btn.disease_id
  if not id and btn and btn.row_index and self.codex_items and self.codex_items[btn.row_index] then
    id = self.codex_items[btn.row_index].id
  end
  if id then
    self.selected_id = id
    local spec = Diseases.getSpec(id)
    self.status_message = "Inspecting " .. ModLoader.sanitizeFont01V(spec and spec.name or id) .. "."
    self:refresh()
  end
end

function UIModDiseases:onToggleClick(btn)
  local id = btn and btn.disease_id
  if not id and btn and btn.row_index and self.codex_items and self.codex_items[btn.row_index] then
    id = self.codex_items[btn.row_index].id
  end
  if not id then return end
  local now_on = Engine.toggleDiseaseEnabled(id)
  local spec = Diseases.getSpec(id)
  local label = spec and spec.name or id
  self.selected_id = id
  self.status_message = label .. (now_on and " enabled for arrivals." or " paused for new arrivals.")
  self:refresh()
  if ModLoader and type(ModLoader.refreshHudBar) == "function" then
    ModLoader.refreshHudBar()
  end
end

function UIModDiseases:onEnableAllClick()
  local specs = Diseases.getSpecs()
  for i = 1, #specs do
    Engine.setDiseaseEnabled(specs[i].id, true)
  end
  self.status_message = "All 6 Strange Symptoms conditions enabled."
  self:refresh()
  if ModLoader and type(ModLoader.refreshHudBar) == "function" then
    ModLoader.refreshHudBar()
  end
end

function UIModDiseases:onSpawnClick()
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  if not world or not world.free_build_mode then
    self.status_message = "Test spawning requires Free Build mode."
    self:refresh()
    self.ui:playSound("Wrong2.wav")
    return
  end
  local pat, err = Engine.spawnTestPatient(world, self.selected_id)
  if pat then
    local spec = Diseases.getSpec(self.selected_id)
    self.status_message = "Spawned test patient: " .. (spec and spec.name or self.selected_id) .. "!"
    self.ui:playSound("selectx.wav")
  else
    self.status_message = err or "Unable to spawn patient."
    self.ui:playSound("Wrong2.wav")
  end
  self:refresh()
end

function UIModDiseases:onOpenCasebookClick()
  local ui = self.ui
  local UICasebook = rawget(_G, "UICasebook")
  if not ui or not UICasebook then return end
  local sel = nil
  local hosp = self.hospital or (ui and ui.hospital)
  if hosp and hosp.disease_casebook and hosp.disease_casebook[self.selected_id] and hosp.disease_casebook[self.selected_id].discovered then
    sel = self.selected_id
  end
  self:close()
  ui:addWindow(UICasebook(ui, sel))
end

--------------------------------------------------------------------------------
-- UICasebookExpansionCard: Docked right of UICasebook via ModLoader.attachDockCard
--------------------------------------------------------------------------------

class "UICasebookExpansionCard" (UIResizable)

---@type UICasebookExpansionCard
local UICasebookExpansionCard = _G["UICasebookExpansionCard"]

function UICasebookExpansionCard:UICasebookExpansionCard(ui, host_win)
  local theme = getTheme()
  self:UIResizable(ui, 224, 228, theme.bg)

  self.ui = ui
  self.hospital = ui.hospital
  self.host_win = host_win
  self.mod_transient = true
  self.esc_closes = false
  self.draggable = false
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )

  -- Header with compact X dismiss button (y = 6, h = 20)
  self:addBevelPanel(6, 6, 188, 20, theme.header)
    :setLabel("MULTI-STAGE CURE GUIDE", font, "center"):setAutoClip(true).lowered = true

  local close_p = self:addBevelPanel(198, 6, 20, 20, theme.close_btn)
  close_p:setLabel("X", font, "center")
  close_p:makeButton(0, 0, 20, 20, nil, self.close)
    :setTooltip("Hide Cure Guide")

  self.name_p = self:addBevelPanel(6, 30, 212, 20, theme.panel)
  self.name_p:setLabel("", font, "center"):setAutoClip(true)
  self.name_p.lowered = true

  self.origin_p = self:addBevelPanel(6, 53, 212, 18, theme.accent)
  self.origin_p:setLabel("", font, "center"):setAutoClip(true)
  self.origin_p.lowered = true

  self.stage1_p = self:addBevelPanel(6, 75, 212, 22, theme.row)
  self.stage1_p:setLabel("", font, "left"):setAutoClip(true)
  self.stage1_p.lowered = true

  self.stage2_p = self:addBevelPanel(6, 100, 212, 22, theme.row_alt)
  self.stage2_p:setLabel("", font, "left"):setAutoClip(true)
  self.stage2_p.lowered = true

  self.diag_p = self:addBevelPanel(6, 125, 212, 20, theme.row)
  self.diag_p:setLabel("", font, "left"):setAutoClip(true)
  self.diag_p.lowered = true

  self.diag2_p = self:addBevelPanel(6, 147, 212, 20, theme.row)
  self.diag2_p:setLabel("", font, "left"):setAutoClip(true)
  self.diag2_p.lowered = true

  self.meta_p = self:addBevelPanel(6, 171, 212, 20, theme.inset)
  self.meta_p:setLabel("", font, "center"):setAutoClip(true)
  self.meta_p.lowered = true

  local codex_p = self:addBevelPanel(6, 196, 212, 26, theme.btn_primary)
  codex_p:setLabel("Open Disease Codex", font, "center"):setAutoClip(true)
  codex_p:makeButton(0, 0, 212, 26, nil, self.onOpenCodexClick)
    :setTooltip("Open Strange Symptoms Codex (Ctrl+Shift+D)")

  self:syncFromHost(host_win, ui)
end

function UICasebookExpansionCard:syncFromHost(host_win, ui)
  local theme = getTheme()
  local host = host_win or self.host_win
  local u = ui or self.ui
  local hosp = self.hospital or (u and u.hospital)
  if not host or not hosp or not hosp.disease_casebook then return end

  local disease_id = host.selected_disease
  local entry = disease_id and hosp.disease_casebook[disease_id]
  local disease = entry and entry.disease
  if not disease then return end

  local dname = ModLoader.sanitizeFont01V(disease.name or disease_id)
  self.name_p:setLabel(dname)

  local is_mod = Diseases.isCustomDisease(disease_id)
  if is_mod then
    setPanelColor(self.origin_p, theme.ok)
    self.origin_p:setLabel("STRANGE SYMPTOMS")
  elseif entry.pseudo then
    setPanelColor(self.origin_p, theme.neutral)
    self.origin_p:setLabel("DIAGNOSTIC PROCEDURE")
  else
    setPanelColor(self.origin_p, theme.accent)
    self.origin_p:setLabel("CLASSIC CONDITION")
  end

  local t_rooms = disease.treatment_rooms
  if t_rooms and #t_rooms > 0 then
    self.stage1_p:setLabel(" 1. " .. Engine.formatRoomName(t_rooms[1]))
    if t_rooms[2] then
      self.stage2_p:setLabel(" 2. " .. Engine.formatRoomName(t_rooms[2]))
    else
      self.stage2_p:setLabel(" 2. (Single-Stage Cure)")
    end
  else
    self.stage1_p:setLabel(" 1. Diagnosis Only")
    self.stage2_p:setLabel(" 2. Return to GP")
  end

  local d_line1, d_line2 = Engine.formatShortDiagLines(disease.diagnosis_rooms, 30)
  self.diag_p:setLabel(" " .. d_line1)
  self.diag2_p:setLabel(d_line2 ~= "" and (" " .. d_line2) or " ")

  local price = 0
  if type(hosp.getTreatmentPrice) == "function" then
    local ok_p, p_val = pcall(hosp.getTreatmentPrice, hosp, disease_id)
    if ok_p and type(p_val) == "number" then
      price = p_val
    end
  end

  self.meta_p:setLabel(ModLoader.sanitizeFont01V(string.format(
    "Cured %d - Died %d - %s",
    entry.recoveries or 0,
    entry.fatalities or 0,
    ModLoader.formatMoney(price)
  )))
end

function UICasebookExpansionCard:onOpenCodexClick()
  local ui = self.ui
  local host = self.host_win
  local sel_id = host and host.selected_disease
  if not Diseases.isCustomDisease(sel_id) then
    sel_id = nil
  end
  if host and not host.closed then
    host:close()
  end
  if ui then
    ModLoader.openWindow(ui, UIModDiseases(ui, sel_id))
  end
end

return {
  UIModDiseases = UIModDiseases,
  UICasebookExpansionCard = UICasebookExpansionCard,
}
