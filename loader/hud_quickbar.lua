--[[ CorsixTH+ Native HUD Quick-Bar (UICorsixQuickBar)
  Compact, toggleable top-left HUD pill bar (x = 8, y = 22) providing 1-click
  access to all CorsixTH+ mods and live status alerts without memorizing hotkeys.

  - Auto-hides on UIFullscreen dialogs, Map Editor, and Main Menu.
  - Toggleable via Ctrl+Shift+B, Mods menu, or Mod Manager (persisted).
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
local PILL_GAP = 4
local BAR_PAD_X = 4
local MIN_PILL_W = 46
local MAX_PILL_W = 128

local COL = {
  bg      = { red = 78,  green = 72,  blue = 116 },
  normal  = { red = 136, green = 128, blue = 184 },
  danger  = { red = 198, green = 84,  blue = 90  },
  warn    = { red = 204, green = 152, blue = 68  },
  active  = { red = 94,  green = 164, blue = 112 },
}

local function alertToColour(alert)
  if not alert then
    return COL.normal, "normal"
  end
  if alert == "warn" or alert == "amber" or alert == "gold" then
    return COL.warn, "warn"
  end
  if alert == "active" or alert == "green" or alert == "ok" then
    return COL.active, "active"
  end
  return COL.danger, "danger"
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
  self:UIResizable(ui, 120, BAR_H, COL.bg, true)
  self:overrideMinSize(40, BAR_H)
  self:setSize(120, BAR_H)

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

  self.pill_entries = {}  -- array of { id, panel, button, last_text, last_alert_key, last_tip, width }
  self.pill_by_id = {}
  self.last_pill_sig = ""

  self:setPosition(BAR_X, BAR_Y)
  self:rebuildPills()
  self:syncVisibilityAndContent(true)
end

function UICorsixQuickBar:measureTextWidth(text)
  local s = (TheApp and TheApp.config and TheApp.config.ui_scale) or 1
  if self.measure_font and type(self.measure_font.sizeOf) == "function" then
    local ok, px = pcall(self.measure_font.sizeOf, self.measure_font, text)
    if ok and type(px) == "number" and px > 0 then
      return math.ceil(px / s) + 14
    end
  end
  return (#text * 7) + 14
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

function UICorsixQuickBar:rebuildPills()
  self:clearPillWidgets()

  local pills = ModLoader.getHudPills()
  local sig_parts = {}
  for i = 1, #pills do
    local p = pills[i]
    sig_parts[#sig_parts + 1] = p.id .. ":" .. tostring(p.order or 100)

    local init_label = ModLoader.sanitizeFont01V(p.label or p.id)
    local panel = self:addBevelPanel(BAR_PAD_X, PILL_Y, 64, PILL_H, COL.normal)
    panel:setLabel(init_label, nil, "center"):setAutoClip(true)
    local btn = panel:makeButton(0, 0, 64, PILL_H, nil, self.onClickPill)
    btn.pill_id = p.id

    local entry = {
      id = p.id,
      spec = p,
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
    self:setSize(40, BAR_H)
    return
  end

  local s = (TheApp and TheApp.config and TheApp.config.ui_scale) or 1
  local sw = (TheApp and TheApp.config and TheApp.config.width) and math.floor(TheApp.config.width / s) or 640
  local max_bar_w = math.max(200, sw - BAR_X * 2)

  local total_w = BAR_PAD_X * 2 + (count - 1) * PILL_GAP
  for i = 1, count do
    local e = entries[i]
    local w = self:measureTextWidth(e.last_text or "")
    if w < MIN_PILL_W then w = MIN_PILL_W end
    if w > MAX_PILL_W then w = MAX_PILL_W end
    e.width = w
    total_w = total_w + w
  end

  -- Shrink proportionally if screen is narrow (e.g. 640x480@1x with 7 pills)
  if total_w > max_bar_w then
    local avail = max_bar_w - BAR_PAD_X * 2 - (count - 1) * PILL_GAP
    local sum_pills = total_w - BAR_PAD_X * 2 - (count - 1) * PILL_GAP
    local scale = avail / math.max(sum_pills, 1)
    total_w = BAR_PAD_X * 2 + (count - 1) * PILL_GAP
    for i = 1, count do
      local e = entries[i]
      local w = math.max(36, math.floor(e.width * scale))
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
    self.visible = false
    return
  end
  self.visible = true

  -- Check if pill registry changed (e.g. late registration/unregistration)
  local pills = ModLoader.getHudPills()
  local needs_rebuild = (#pills ~= #self.pill_entries)
  if not needs_rebuild then
    for i = 1, #pills do
      if not self.pill_entries[i] or self.pill_entries[i].id ~= pills[i].id then
        needs_rebuild = true
        break
      end
    end
  end
  if needs_rebuild then
    self:rebuildPills()
    force = true
  end

  local needs_layout = force == true
  for i = 1, #self.pill_entries do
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

    -- Dynamic alert color
    local alert_val = false
    if type(spec.get_alert) == "function" then
      local ok, res = xpcall(spec.get_alert, debug.traceback, ui, world)
      if ok then
        alert_val = res
      else
        ModLoader.log(spec.mod_id, "ERROR (hud_pill:get_alert:" .. spec.id .. "): " .. tostring(res))
      end
    end
    local col, alert_key = alertToColour(alert_val)
    if alert_key ~= e.last_alert_key or force then
      e.last_alert_key = alert_key
      e.panel:setColour(col)
    end

    -- Tooltip (static string or dynamic function; anchor below bar so it never clips top of screen)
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
        e.button:setTooltip(tip, math.floor(e.button.x + e.width / 2), BAR_H + 18)
      else
        e.button:setTooltip(nil)
      end
    end
  end

  if needs_layout then
    self:layoutPills()
    for i = 1, #self.pill_entries do
      local e = self.pill_entries[i]
      if e.last_tip then
        e.button:setTooltip(e.last_tip, math.floor(e.button.x + e.width / 2), BAR_H + 18)
      end
    end
  end
end

function UICorsixQuickBar:onClickPill(_, btn)
  if not btn or not btn.pill_id then return end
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
