--[[ QuackWorks Native HUD Quick-Bar (UICorsixQuickBar)
  Sleek, collapsible top-left HUD pill bar (x = 8, y = 22) using ModLoader.THEME.

  - Default collapsed ("Minimal"): shows compact "QW +" toggle pill PLUS only
    currently active or alert pills (where spec.get_alert returns truthy).
    Idle/OFF pills stay tucked cleanly inside the expanded drawer.
  - Expanded ("Full"): shows "QW -" toggle pill first, followed by all mod pills.
  - Auto-hides on UIFullscreen dialogs, Map Editor, and Main Menu.
  - Toggleable via Ctrl+Shift+B (expand/collapse), Mods menu, or Mod Manager.
  - Save-safe: mod_transient = true (auto-closed on save_pre), zero button closures.
  - 100% Font01V-safe ASCII; crisp at both 640x480@1x and 3840x2160@3x.
--]]

class "UICorsixQuickBar" (UIResizable)

---@type UICorsixQuickBar
local UICorsixQuickBar = _G["UICorsixQuickBar"]

local BAR_X = 8
local BAR_Y = 22
local BAR_H = 26
local PILL_H = 20
local PILL_Y = 3
local PILL_GAP = 3
local ROW_GAP = 3
local BAR_PAD_X = 3
local MIN_PILL_W = 36
local MAX_PILL_W = 114
local TOGGLE_PILL_ID = "__qw_toggle"

local function getTheme()
  return (ModLoader and ModLoader.THEME) or {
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
end

local function alertToColour(alert)
  local T = getTheme()
  if not alert then
    return T.btn, "normal"
  end
  if alert == "warn" or alert == "amber" or alert == "gold" then
    return T.warn, "warn"
  end
  if alert == "active" or alert == "green" or alert == "ok" then
    return T.ok, "active"
  end
  if alert == "accent" or alert == "info" then
    return T.accent, "accent"
  end
  return T.danger, "danger"
end

local function isAnyFullscreenOpen(ui)
  if not ui or not ui.windows then
    return false
  end
  local UIFullscreen = rawget(_G, "UIFullscreen")
  if not UIFullscreen then
    return false
  end
  for i = 1, #ui.windows do
    local w = ui.windows[i]
    if w and not w.closed and class.is(w, UIFullscreen) then
      return true
    end
  end
  return false
end

function UICorsixQuickBar:UICorsixQuickBar(ui)
  local T = getTheme()
  self:UIResizable(ui, 48, BAR_H, T.inset, true)
  self:overrideMinSize(36, BAR_H)
  self:setSize(48, BAR_H)

  self.default_button_sound = "selectx.wav"
  self.esc_closes = false
  self.draggable = false
  self.resizable = false
  self.on_top = false
  self.mod_transient = true
  self.visible = true

  self.measure_font = nil
  if ui and ui.app and ui.app.gfx and type(ui.app.gfx.loadFontAndSpriteTable) == "function" then
    local ok, f = pcall(ui.app.gfx.loadFontAndSpriteTable, ui.app.gfx, "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })
    if ok then self.measure_font = f end
  end

  self.pill_entries = {}  -- array of visible entries: { id, spec, is_toggle, panel, button, last_text, last_alert_key, last_tip, width }
  self.pill_by_id = {}
  self.last_pill_sig = ""
  self.last_bar_w = 0
  self.last_bar_h = 0
  self._alert_cache = {}
  self._visible_specs = {}

  self:setPosition(BAR_X, BAR_Y)
  self:syncVisibilityAndContent(true)
end

function UICorsixQuickBar:measureTextWidth(text)
  local s = (TheApp and TheApp.config and TheApp.config.ui_scale) or 1
  if self.measure_font and type(self.measure_font.sizeOf) == "function" then
    local ok, px = pcall(self.measure_font.sizeOf, self.measure_font, text)
    if ok and type(px) == "number" and px > 0 then
      return math.ceil(px / s) + 10
    end
  end
  return (#text * 7) + 10
end

function UICorsixQuickBar:clearPillWidgets()
  -- Keep background_panel (self.panels[1]) and clear only pill panels/buttons
  if self.panels then
    for i = #self.panels, 2, -1 do
      self.panels[i] = nil
    end
  end
  self.buttons = {}
  self.pill_entries = {}
  self.pill_by_id = {}
end

function UICorsixQuickBar:rebuildVisiblePills(visible_specs, expanded)
  self:clearPillWidgets()
  local T = getTheme()

  -- 1. Leading compact toggle pill ("QW +" when collapsed, "QW -" when expanded)
  local toggle_label = expanded and "QW -" or "QW +"
  local toggle_col = expanded and T.panel or T.accent
  local toggle_panel = self:addBevelPanel(BAR_PAD_X, PILL_Y, 42, PILL_H, toggle_col)
  toggle_panel:setLabel(toggle_label, nil, "center"):setAutoClip(true)
  local toggle_btn = toggle_panel:makeButton(0, 0, 42, PILL_H, nil, self.onClickPill)
  toggle_btn.pill_id = TOGGLE_PILL_ID

  local toggle_entry = {
    id = TOGGLE_PILL_ID,
    spec = nil,
    is_toggle = true,
    panel = toggle_panel,
    button = toggle_btn,
    last_text = toggle_label,
    last_alert_key = expanded and "expanded" or "collapsed",
    last_tip = nil,
    width = 42,
  }
  self.pill_entries[1] = toggle_entry
  self.pill_by_id[TOGGLE_PILL_ID] = toggle_entry

  -- 2. Visible mod pills
  local sig_parts = { expanded and "E" or "C" }
  for i = 1, #visible_specs do
    local p = visible_specs[i]
    sig_parts[#sig_parts + 1] = p.id .. ":" .. tostring(p.order or 100)

    local init_label = ModLoader.sanitizeFont01V(p.label or p.id)
    local panel = self:addBevelPanel(BAR_PAD_X, PILL_Y, 64, PILL_H, T.btn)
    panel:setLabel(init_label, nil, "center"):setAutoClip(true)
    local btn = panel:makeButton(0, 0, 64, PILL_H, nil, self.onClickPill)
    btn.pill_id = p.id

    local entry = {
      id = p.id,
      spec = p,
      is_toggle = false,
      panel = panel,
      button = btn,
      last_text = init_label,
      last_alert_key = "normal",
      last_tip = nil,
      width = 64,
    }
    self.pill_entries[#self.pill_entries + 1] = entry
    self.pill_by_id[p.id] = entry
  end

  self.last_pill_sig = table.concat(sig_parts, ",")
  self:layoutPills()
end

function UICorsixQuickBar:layoutPills()
  local entries = self.pill_entries
  local count = #entries
  if count == 0 then
    self:setSize(36, BAR_H)
    return
  end

  local s = (TheApp and TheApp.config and TheApp.config.ui_scale) or 1
  local sw = (TheApp and TheApp.config and TheApp.config.width) and math.floor(TheApp.config.width / s) or 640
  -- On wide screens (e.g. 4K@3x sw=1280), keep generous room on the right for UIRushHud
  local max_bar_w = (sw >= 960) and math.min(sw - BAR_X * 2, sw - 330) or math.max(200, sw - BAR_X * 2)

  local total_w = BAR_PAD_X * 2 + (count - 1) * PILL_GAP
  for i = 1, count do
    local e = entries[i]
    local w = self:measureTextWidth(e.last_text or "")
    local min_w = e.is_toggle and 36 or MIN_PILL_W
    if w < min_w then w = min_w end
    if w > MAX_PILL_W then w = MAX_PILL_W end
    e.width = w
    total_w = total_w + w
  end

  -- Use 2 compact rows if single-row layout overflows available width with 7+ pills (e.g. 640x480@1x)
  local use_two_rows = (total_w > max_bar_w) and (count >= 7)
  if use_two_rows then
    local split_at = math.ceil(count / 2)
    local row_widths = { BAR_PAD_X * 2, BAR_PAD_X * 2 }
    local row_counts = { split_at, count - split_at }
    for i = 1, count do
      local r = (i <= split_at) and 1 or 2
      row_widths[r] = row_widths[r] + entries[i].width
    end
    for r = 1, 2 do
      if row_counts[r] > 1 then
        row_widths[r] = row_widths[r] + (row_counts[r] - 1) * PILL_GAP
      end
      if row_widths[r] > max_bar_w then
        local avail = max_bar_w - BAR_PAD_X * 2 - math.max(0, row_counts[r] - 1) * PILL_GAP
        local sum_p = row_widths[r] - BAR_PAD_X * 2 - math.max(0, row_counts[r] - 1) * PILL_GAP
        local sc = avail / math.max(sum_p, 1)
        row_widths[r] = BAR_PAD_X * 2 + math.max(0, row_counts[r] - 1) * PILL_GAP
        local s_i = (r == 1) and 1 or (split_at + 1)
        local e_i = (r == 1) and split_at or count
        for i = s_i, e_i do
          entries[i].width = math.max(32, math.floor(entries[i].width * sc))
          row_widths[r] = row_widths[r] + entries[i].width
        end
      end
    end

    local x1, x2 = BAR_PAD_X, BAR_PAD_X
    local y2 = PILL_Y + PILL_H + ROW_GAP
    for i = 1, count do
      local e = entries[i]
      if i <= split_at then
        e.panel:setPosition(x1, PILL_Y)
        e.panel:setSize(e.width, PILL_H)
        e.button:setPosition(x1, PILL_Y)
        e.button:setSize(e.width, PILL_H)
        x1 = x1 + e.width + PILL_GAP
      else
        e.panel:setPosition(x2, y2)
        e.panel:setSize(e.width, PILL_H)
        e.button:setPosition(x2, y2)
        e.button:setSize(e.width, PILL_H)
        x2 = x2 + e.width + PILL_GAP
      end
    end

    local bar_w = math.max(row_widths[1], row_widths[2])
    local bar_h = PILL_Y * 2 + PILL_H * 2 + ROW_GAP
    self:setSize(bar_w, bar_h)
    self:setPosition(BAR_X, BAR_Y)
    if bar_w ~= self.last_bar_w or bar_h ~= self.last_bar_h then
      self.last_bar_w = bar_w
      self.last_bar_h = bar_h
      if ModLoader and type(ModLoader.repositionDockCards) == "function" then
        ModLoader.repositionDockCards()
      end
    end
    return
  end

  -- Single-row layout (proportional shrink if slightly over max_bar_w)
  if total_w > max_bar_w then
    local avail = max_bar_w - BAR_PAD_X * 2 - (count - 1) * PILL_GAP
    local sum_pills = total_w - BAR_PAD_X * 2 - (count - 1) * PILL_GAP
    local scale = avail / math.max(sum_pills, 1)
    total_w = BAR_PAD_X * 2 + (count - 1) * PILL_GAP
    for i = 1, count do
      local e = entries[i]
      local w = math.max(34, math.floor(e.width * scale))
      e.width = w
      total_w = total_w + w
    end
  end

  local x = BAR_PAD_X
  for i = 1, count do
    local e = entries[i]
    e.panel:setPosition(x, PILL_Y)
    e.panel:setSize(e.width, PILL_H)
    e.button:setPosition(x, PILL_Y)
    e.button:setSize(e.width, PILL_H)
    x = x + e.width + PILL_GAP
  end

  self:setSize(total_w, BAR_H)
  self:setPosition(BAR_X, BAR_Y)
  if total_w ~= self.last_bar_w or BAR_H ~= self.last_bar_h then
    self.last_bar_w = total_w
    self.last_bar_h = BAR_H
    if ModLoader and type(ModLoader.repositionDockCards) == "function" then
      ModLoader.repositionDockCards()
    end
  end
end

function UICorsixQuickBar:syncVisibilityAndContent(force)
  local app = rawget(_G, "TheApp")
  local ui = self.ui
  local world = app and app.world

  local should_show = ModLoader.isHudBarEnabled()
    and world ~= nil
    and ui ~= nil
    and not ModLoader.isMapEditor(ui)
    and not isAnyFullscreenOpen(ui)

  if not should_show then
    local was_visible = self.visible
    self.visible = false
    if was_visible and ModLoader and type(ModLoader.repositionDockCards) == "function" then
      ModLoader.repositionDockCards()
    end
    return
  end
  local was_hidden = not self.visible
  self.visible = true

  -- Evaluate alerts across all registered pills and compute currently visible set
  local expanded = ModLoader.isHudBarExpanded()
  local all_pills = ModLoader.getHudPills()
  local alert_cache = self._alert_cache
  local visible_specs = self._visible_specs
  for k in pairs(alert_cache) do alert_cache[k] = nil end
  for i = #visible_specs, 1, -1 do visible_specs[i] = nil end

  for i = 1, #all_pills do
    local spec = all_pills[i]
    local alert_val = false
    if type(spec.get_alert) == "function" then
      local ok, res = xpcall(spec.get_alert, debug.traceback, ui, world)
      if ok then
        alert_val = res or false
      else
        ModLoader.log(spec.mod_id, "ERROR (hud_pill:get_alert:" .. spec.id .. "): " .. tostring(res))
      end
    end
    alert_cache[spec.id] = alert_val
    if expanded or alert_val then
      visible_specs[#visible_specs + 1] = spec
    end
  end

  -- Rebuild widgets only when expanded state or visible pill IDs/order changed
  local expected_count = #visible_specs + 1
  local needs_rebuild = (expected_count ~= #self.pill_entries)
  if not needs_rebuild then
    local first = self.pill_entries[1]
    if not first or not first.is_toggle then
      needs_rebuild = true
    elseif (expanded and first.last_alert_key ~= "expanded") or ((not expanded) and first.last_alert_key ~= "collapsed") then
      needs_rebuild = true
    end
  end
  if not needs_rebuild then
    for i = 1, #visible_specs do
      local e = self.pill_entries[i + 1]
      if not e or e.id ~= visible_specs[i].id then
        needs_rebuild = true
        break
      end
    end
  end

  if needs_rebuild then
    self:rebuildVisiblePills(visible_specs, expanded)
    force = true
  end

  local T = getTheme()
  local needs_layout = (force == true) or was_hidden

  -- Update leading toggle pill tooltip & label
  local toggle_entry = self.pill_entries[1]
  if toggle_entry and toggle_entry.is_toggle then
    local t_label = expanded and "QW -" or "QW +"
    local t_key = expanded and "expanded" or "collapsed"
    local t_tip = expanded
      and "Collapse QuackWorks Quick-Bar (Ctrl+Shift+B)"
      or "Expand QuackWorks Quick-Bar (Ctrl+Shift+B)"
    if toggle_entry.last_text ~= t_label or force then
      toggle_entry.last_text = t_label
      toggle_entry.panel:setLabel(t_label, nil, "center")
      needs_layout = true
    end
    if toggle_entry.last_alert_key ~= t_key or force then
      toggle_entry.last_alert_key = t_key
      toggle_entry.panel:setColour(expanded and T.panel or T.accent)
    end
    if toggle_entry.last_tip ~= t_tip or force then
      toggle_entry.last_tip = t_tip
      toggle_entry.button:setTooltip(t_tip, math.floor(toggle_entry.button.x + toggle_entry.width / 2), (self.height or BAR_H) + 18)
    end
  end

  -- Update visible mod pills
  for i = 2, #self.pill_entries do
    local e = self.pill_entries[i]
    local spec = e.spec

    -- Dynamic text
    local text = spec.label or spec.id
    if type(spec.get_text) == "function" then
      local ok, res = xpcall(spec.get_text, debug.traceback, ui, world)
      if ok and type(res) == "string" and res ~= "" then
        text = res
      elseif not ok then
        ModLoader.log(spec.mod_id, "ERROR (hud_pill:get_text:" .. spec.id .. "): " .. tostring(res))
      end
    end
    text = ModLoader.sanitizeFont01V(text)
    if text ~= e.last_text or force then
      e.last_text = text
      e.panel:setLabel(text, nil, "center")
      needs_layout = true
    end

    -- Dynamic alert color (reusing evaluated alert_cache)
    local alert_val = alert_cache[spec.id] or false
    local col, alert_key = alertToColour(alert_val)
    if alert_key ~= e.last_alert_key or force then
      e.last_alert_key = alert_key
      e.panel:setColour(col)
    end

    -- Tooltip (anchor below bar so it never clips top of screen)
    local tip = spec.tooltip
    if type(tip) == "function" then
      local ok, res = xpcall(tip, debug.traceback, ui, world)
      tip = (ok and type(res) == "string") and res or nil
    end
    if tip then
      tip = ModLoader.sanitizeFont01V(tip)
    end
    if tip ~= e.last_tip or force then
      e.last_tip = tip
      if tip then
        e.button:setTooltip(tip, math.floor(e.button.x + e.width / 2), (self.height or BAR_H) + 18)
      else
        e.button:setTooltip(nil)
      end
    end
  end

  if needs_layout then
    self:layoutPills()
    local tip_y = (self.height or BAR_H) + 18
    for i = 1, #self.pill_entries do
      local e = self.pill_entries[i]
      if e.last_tip then
        e.button:setTooltip(e.last_tip, math.floor(e.button.x + e.width / 2), tip_y)
      end
    end
  end
end

function UICorsixQuickBar:onClickPill(_, btn)
  if not btn or not btn.pill_id then return end
  if btn.pill_id == TOGGLE_PILL_ID then
    ModLoader.setHudBarExpanded(not ModLoader.isHudBarExpanded())
    return
  end
  local entry = self.pill_by_id[btn.pill_id]
  if not entry or not entry.spec or type(entry.spec.on_click) ~= "function" then
    return
  end
  local app = rawget(_G, "TheApp")
  local ok, err = xpcall(entry.spec.on_click, debug.traceback, self.ui, app)
  if not ok then
    ModLoader.log(entry.spec.mod_id, "ERROR (hud_pill:on_click:" .. entry.id .. "): " .. tostring(err))
  end
  if not self.closed then
    self:syncVisibilityAndContent(false)
  end
end

function UICorsixQuickBar:onChangeResolution()
  self:layoutPills()
end

function UICorsixQuickBar:draw(canvas, x, y)
  if not self.visible then return end
  UIResizable.draw(self, canvas, x, y)
end

function UICorsixQuickBar:hitTest(x, y)
  if not self.visible then return false end
  return UIResizable.hitTest(self, x, y)
end
