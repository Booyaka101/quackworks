--[[ QuackWorks Mod Manager Dialog
  Native UIResizable dialog for viewing, enabling/disabling, and inspecting
  mods managed by ModLoader.

  Opens from:
    - Main Menu ("Mods" button)
    - In-game Options / Mods menu bar
    - Ctrl+F9 hotkey (anywhere, toggled)

  Designed for clean rendering at both 640x480@1x and 3840x2160@3x (ui_scale = 3).
--]]

class "UIModManager" (UIResizable)

---@type UIModManager
local UIModManager = _G["UIModManager"]

local T = ModLoader and ModLoader.THEME or {}
local COL = {
  bg            = T.bg          or Colours.PanelDefault,
  title         = T.header      or Colours.Title,
  caption       = T.panel       or Colours.Caption,
  scrollbar     = { red = 164, green = 156, blue = 208 },
  row_normal    = T.row         or { red = 144, green = 136, blue = 188 },
  row_selected  = T.inset       or { red = 116, green = 108, blue = 172 },
  row_error     = T.danger      or { red = 186, green = 110, blue = 118 },
  check_on      = T.ok          or { red = 112, green = 174, blue = 128 },
  check_off     = T.neutral     or { red = 142, green = 136, blue = 170 },
  accent        = T.accent      or { red = 104, green = 148, blue = 192 },
  status_ok     = T.ok          or { red = 104, green = 164, blue = 120 },
  status_warn   = T.warn        or { red = 196, green = 162, blue = 92  },
  status_err    = T.danger      or { red = 196, green = 96,  blue = 104 },
  status_off    = T.neutral     or { red = 132, green = 126, blue = 156 },
  desc_bg       = T.row_alt     or { red = 132, green = 124, blue = 174 },
  button        = T.btn         or Colours.PanelDefault,
  button_accent = T.warn        or { red = 188, green = 148, blue = 98  },
}

local WIN_W = 580
local WIN_H = 390
local NUM_ROWS = 8
local ROW_H = 28
local ROW_STEP = 31

local function formatHotkey(hk)
  local parts = {}
  if hk.mods then
    if hk.mods.ctrl then parts[#parts + 1] = "Ctrl" end
    if hk.mods.alt then parts[#parts + 1] = "Alt" end
    if hk.mods.shift then parts[#parts + 1] = "Shift" end
  end
  parts[#parts + 1] = tostring(hk.key or ""):upper()
  return table.concat(parts, "+")
end

local function splitLines(str)
  local lines = {}
  if not str or str == "" then
    return lines
  end
  for line in (str .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    lines[#lines + 1] = line
  end
  return lines
end

function UIModManager:UIModManager(ui, mode)
  self:UIResizable(ui, WIN_W, WIN_H, COL.bg)

  self.default_button_sound = "selectx.wav"
  self.mode = mode or ((TheApp and TheApp.world) and "game" or "menu")
  self.modal_class = self.mode == "menu" and "main menu" or "mod_manager"
  self.on_top = (self.mode == "menu")
  self.esc_closes = true
  self.resizable = false
  self.mod_transient = true
  self:setDefaultPosition(0.5, 0.35)

  self.mods = ModLoader.getMods()
  self.selected_index = (#self.mods > 0) and 1 or nil

  -- Title bar + compact Quick-Bar (Minimal / Full / Hidden) & Side Panels (ON / OFF) toggles
  local title_panel = self:addBevelPanel(15, 12, 280, 22, COL.title)
  title_panel:setLabel("QuackWorks Mod Manager (Ctrl+F9)"):setAutoClip(true)
  title_panel.lowered = true

  self.hudbar_panel = self:addBevelPanel(301, 12, 136, 22, COL.accent)
  self.hudbar_panel:setLabel("Quick-Bar: Minimal"):setAutoClip(true)
  self.btn_hudbar = self.hudbar_panel
    :makeButton(0, 0, 136, 22, nil, self.onToggleHudBar)
    :setTooltip("Cycle Quick-Bar mode: Minimal, Full, or Hidden (Ctrl+Shift+B)")

  self.dock_panel = self:addBevelPanel(443, 12, 122, 22, COL.check_on)
  self.dock_panel:setLabel("Side Panels: ON"):setAutoClip(true)
  self.btn_dock = self.dock_panel
    :makeButton(0, 0, 122, 22, nil, self.onToggleDockCards)
    :setTooltip("Toggle auto-docked QuackWorks side panels on vanilla windows")

  -- Left column: mod rows + scrollbar
  self.row_check_panels = {}
  self.row_check_buttons = {}
  self.row_name_panels = {}
  self.row_name_buttons = {}

  local list_top = 42
  for i = 1, NUM_ROWS do
    local y = list_top + (i - 1) * ROW_STEP

    local chk_panel = self:addBevelPanel(15, y, 28, ROW_H, COL.check_off)
    chk_panel:setLabel("-")
    local chk_btn = chk_panel:makeButton(0, 0, 28, ROW_H, nil, self.onClickToggle)
    chk_btn.row_index = i
    self.row_check_panels[i] = chk_panel
    self.row_check_buttons[i] = chk_btn

    local name_panel = self:addBevelPanel(46, y, 224, ROW_H, COL.row_normal)
    name_panel:setLabel("", nil, "left"):setAutoClip(true)
    local name_btn = name_panel:makeButton(0, 0, 224, ROW_H, nil, self.onClickRow)
    name_btn.row_index = i
    self.row_name_panels[i] = name_panel
    self.row_name_buttons[i] = name_btn
  end

  local sb_h = (NUM_ROWS - 1) * ROW_STEP + ROW_H
  local sb_base = self:addBevelPanel(274, list_top, 18, sb_h, COL.bg)
  sb_base.lowered = true
  self.scrollbar = sb_base:makeScrollbar(
    COL.scrollbar,
    --[[persistable:mod_manager_scrollbar_cb]] function() self:refreshList() end,
    1,
    math.max(#self.mods, 1),
    NUM_ROWS
  )

  -- Right column: details inspector
  local det_x = 302
  local det_w = WIN_W - det_x - 15 -- 263

  self.detail_title = self:addBevelPanel(det_x, 42, det_w, 22, COL.caption)
  self.detail_title:setLabel("No Mod Selected"):setAutoClip(true)
  self.detail_title.lowered = true

  self.detail_meta = self:addBevelPanel(det_x, 68, det_w, 22, COL.desc_bg)
  self.detail_meta:setLabel("", nil, "left"):setAutoClip(true)
  self.detail_meta.lowered = true

  self.detail_status = self:addBevelPanel(det_x, 94, det_w, 24, COL.status_off)
  self.detail_status:setLabel("Status: -", nil, "center"):setAutoClip(true)
  self.detail_status.lowered = true

  self.detail_desc = self:addBevelPanel(det_x, 122, det_w, 165, COL.desc_bg)
  self.detail_desc:setLabel({ "" }, nil, "left")
  self.detail_desc.lowered = true

  -- Notice / status banner
  self.banner_panel = self:addBevelPanel(15, 296, WIN_W - 30, 24, COL.caption)
  self.banner_panel:setLabel("", nil, "center"):setAutoClip(true)
  self.banner_panel.lowered = true

  -- Bottom action buttons (total usable width 550: 15..565)
  local btn_y = 330
  local btn_h = 44

  self.btn_enable_all = self:addBevelPanel(15, btn_y, 96, btn_h, COL.button)
    :setLabel("Enable All")
    :makeButton(0, 0, 96, btn_h, nil, self.onEnableAll)
    :setTooltip("Enable all discovered mods")

  self.btn_disable_all = self:addBevelPanel(117, btn_y, 96, btn_h, COL.button)
    :setLabel("Disable All")
    :makeButton(0, 0, 96, btn_h, nil, self.onDisableAll)
    :setTooltip("Disable all discovered mods")

  self.btn_defaults = self:addBevelPanel(219, btn_y, 92, btn_h, COL.button)
    :setLabel("Defaults")
    :makeButton(0, 0, 92, btn_h, nil, self.onResetDefaults)
    :setTooltip("Reset all mods to manifest defaults")

  self.restart_panel = self:addBevelPanel(317, btn_y, 136, btn_h, COL.button)
  self.restart_panel:setLabel("Restart Game")
  self.btn_restart = self.restart_panel
    :makeButton(0, 0, 136, btn_h, nil, self.onRestartApp)
    :setTooltip("Restart CorsixTH to apply mod changes")

  self.btn_close = self:addBevelPanel(459, btn_y, 106, btn_h, COL.button)
    :setLabel("Close")
    :makeButton(0, 0, 106, btn_h, nil, self.onClose)
    :setTooltip("Close Mod Manager (Esc, Q, or Ctrl+F9)")

  self:refreshAll()
end

function UIModManager:getSavedWindowPositionName()
  if self.mode == "menu" then
    return "mod_manager_menu"
  end
  return "mod_manager_game"
end

function UIModManager:getModAtRow(row_index)
  local offset = (self.scrollbar and self.scrollbar.value or 1) - 1
  local idx = offset + row_index
  return self.mods[idx], idx
end

function UIModManager:onClickToggle(_, btn)
  if not btn or not btn.row_index then return end
  local mod, idx = self:getModAtRow(btn.row_index)
  if not mod then return end
  ModLoader.setModEnabled(mod.id, not mod.enabled)
  self.selected_index = idx
  self:refreshAll()
end

function UIModManager:onClickRow(_, btn)
  if not btn or not btn.row_index then return end
  local mod, idx = self:getModAtRow(btn.row_index)
  if not mod then return end
  self.selected_index = idx
  self:refreshAll()
end

function UIModManager:onEnableAll()
  for _, mod in ipairs(self.mods) do
    ModLoader.setModEnabled(mod.id, true)
  end
  self:refreshAll()
end

function UIModManager:onDisableAll()
  for _, mod in ipairs(self.mods) do
    ModLoader.setModEnabled(mod.id, false)
  end
  self:refreshAll()
end

function UIModManager:onResetDefaults()
  for _, mod in ipairs(self.mods) do
    ModLoader.setModEnabled(mod.id, mod.default_enabled ~= false)
  end
  self:refreshAll()
end

function UIModManager:onToggleHudBar()
  -- Cycle 3 states cleanly: Minimal -> Full -> Hidden -> Minimal
  local enabled = ModLoader.isHudBarEnabled()
  local expanded = ModLoader.isHudBarExpanded()
  if not enabled then
    ModLoader.setHudBarEnabled(true)
    ModLoader.setHudBarExpanded(false)
  elseif not expanded then
    ModLoader.setHudBarExpanded(true)
  else
    ModLoader.setHudBarEnabled(false)
    ModLoader.setHudBarExpanded(false)
  end
  self:refreshBanner()
end

function UIModManager:onToggleDockCards()
  ModLoader.setDockCardsEnabled(not ModLoader.isDockCardsEnabled())
  self:refreshBanner()
end

local function performSafeRestart()
  if TheApp then
    if type(TheApp.saveConfig) == "function" then
      pcall(TheApp.saveConfig, TheApp)
    end
    if type(TheApp.saveHotkeys) == "function" then
      pcall(TheApp.saveHotkeys, TheApp)
    end
    TheApp:reset()
  end
end

function UIModManager:onRestartApp()
  if self.mode == "menu" then
    performSafeRestart()
  else
    self.ui:addWindow(UIConfirmDialog(
      self.ui,
      true,
      "Restart CorsixTH now to apply mod changes? Any unsaved game progress will be lost.",
      --[[persistable:mod_manager_confirm_restart]] function()
        performSafeRestart()
      end
    ))
  end
end

function UIModManager:onClose()
  self:close()
end

function UIModManager:close()
  UIResizable.close(self)
  if self.mode == "menu" then
    self.ui:addWindow(UIMainMenu(self.ui))
  end
end

function UIModManager:onMouseWheel(x, y)
  if not self:hitTest(self.cursor_x, self.cursor_y) then
    return false
  end
  if y == 0 or not self.scrollbar or #self.mods <= NUM_ROWS then
    -- Consume wheel over dialog so the hospital map behind does not zoom
    return true
  end
  local max_start = math.max(1, #self.mods - NUM_ROWS + 1)
  local new_val = math.max(1, math.min(max_start, self.scrollbar.value - y))
  if new_val ~= self.scrollbar.value then
    self.scrollbar:setRange(1, math.max(#self.mods, 1), NUM_ROWS, new_val)
    self:refreshList()
  end
  return true
end

function UIModManager:refreshAll()
  self:refreshList()
  self:refreshDetails()
  self:refreshBanner()
end

function UIModManager:refreshList()
  for i = 1, NUM_ROWS do
    local mod, idx = self:getModAtRow(i)
    local chk_panel = self.row_check_panels[i]
    local chk_btn = self.row_check_buttons[i]
    local name_panel = self.row_name_panels[i]
    local name_btn = self.row_name_buttons[i]

    if mod then
      local is_selected = (idx == self.selected_index)
      chk_btn:enable(true)
      chk_panel:setLabel(mod.enabled and "X" or "-")
      chk_panel:setColour(mod.enabled and COL.check_on or COL.check_off)
      chk_btn:setTooltip(mod.enabled and ("Disable " .. mod.name) or ("Enable " .. mod.name))

      local tag
      if mod.enabled ~= mod.initial_enabled then
        tag = "*"
      elseif mod.error then
        tag = "ERR"
      elseif mod.loaded then
        tag = "OK"
      else
        tag = "OFF"
      end

      local safe_name = ModLoader.sanitizeFont01V(mod.name)
      name_btn:enable(true)
      name_panel:setLabel(" " .. tag .. " - " .. safe_name, nil, "left")
      if mod.error and not is_selected then
        name_panel:setColour(COL.row_error)
      elseif is_selected then
        name_panel:setColour(COL.row_selected)
      else
        name_panel:setColour(COL.row_normal)
      end
      name_btn:setTooltip(safe_name .. " v" .. ModLoader.sanitizeFont01V(mod.version) .. " (" .. ModLoader.sanitizeFont01V(mod.id) .. ")")
    else
      chk_btn:enable(false)
      chk_panel:setLabel("")
      chk_panel:setColour(COL.bg)
      chk_btn:setTooltip(nil)

      name_btn:enable(false)
      name_panel:setLabel("")
      name_panel:setColour(COL.bg)
      name_btn:setTooltip(nil)
    end
  end
end

function UIModManager:refreshDetails()
  local mod = self.selected_index and self.mods[self.selected_index]
  if not mod then
    self.detail_title:setLabel("No Mods Installed")
    self.detail_meta:setLabel("Folder: CorsixTH AppData Mods")
    self.detail_status:setLabel("Status: Empty")
    self.detail_status:setColour(COL.status_off)
    self.detail_desc:setLabel({
      "No mods were found in your CorsixTH Mods folder.",
      "",
      "Run install.ps1 to install QuackWorks mods, then restart CorsixTH.",
    }, nil, "left")
    return
  end

  local safe_name = ModLoader.sanitizeFont01V(mod.name)
  local safe_ver = ModLoader.sanitizeFont01V(mod.version)
  local safe_author = ModLoader.sanitizeFont01V(mod.author)
  local safe_id = ModLoader.sanitizeFont01V(mod.id)
  self.detail_title:setLabel(safe_name)
  self.detail_meta:setLabel("v" .. safe_ver .. " - by " .. safe_author, nil, "left")
  self.detail_meta:setTooltip("Mod ID: " .. safe_id)

  local status_text, status_col
  if mod.enabled ~= mod.initial_enabled then
    status_text = mod.enabled and "Status: Enabled (Restart Required)" or "Status: Disabled (Restart Required)"
    status_col = COL.status_warn
  elseif mod.error then
    status_text = "Status: LOAD ERROR"
    status_col = COL.status_err
  elseif mod.loaded then
    status_text = "Status: Active (Loaded)"
    status_col = COL.status_ok
  else
    status_text = "Status: Disabled"
    status_col = COL.status_off
  end
  self.detail_status:setLabel(status_text, nil, "center")
  self.detail_status:setColour(status_col)

  local lines = {}
  local raw_desc = mod.description ~= "" and mod.description or "No description provided."
  local desc_lines = splitLines(ModLoader.sanitizeFont01V(raw_desc))
  for _, l in ipairs(desc_lines) do
    lines[#lines + 1] = l
  end

  -- Show registered hotkeys for this mod (if any)
  local hotkeys = ModLoader.getModHotkeys(mod.id)
  if #hotkeys > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Hotkeys:"
    for _, hk in ipairs(hotkeys) do
      lines[#lines + 1] = "  " .. formatHotkey(hk) .. " - " .. ModLoader.sanitizeFont01V(hk.label)
    end
  end

  lines[#lines + 1] = ""
  lines[#lines + 1] = "ID: " .. safe_id

  -- Show error details if load or runtime error occurred
  if mod.error then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "ERROR:"
    local err_short = ModLoader.sanitizeFont01V(tostring(mod.error))
    if #err_short > 220 then
      err_short = err_short:sub(1, 217) .. "..."
    end
    local err_lines = splitLines(err_short)
    for _, l in ipairs(err_lines) do
      lines[#lines + 1] = l
    end
  end

  self.detail_desc:setLabel(lines, nil, "left")
end

function UIModManager:refreshBanner()
  if self.hudbar_panel then
    local enabled = ModLoader.isHudBarEnabled()
    local expanded = ModLoader.isHudBarExpanded()
    if not enabled then
      self.hudbar_panel:setLabel("Quick-Bar: Hidden")
      self.hudbar_panel:setColour(COL.check_off)
    elseif expanded then
      self.hudbar_panel:setLabel("Quick-Bar: Full")
      self.hudbar_panel:setColour(COL.check_on)
    else
      self.hudbar_panel:setLabel("Quick-Bar: Minimal")
      self.hudbar_panel:setColour(COL.accent)
    end
  end

  if self.dock_panel then
    local on = ModLoader.isDockCardsEnabled()
    self.dock_panel:setLabel(on and "Side Panels: ON" or "Side Panels: OFF")
    self.dock_panel:setColour(on and COL.check_on or COL.check_off)
  end

  local total = #self.mods
  local loaded = 0
  local errored = 0
  for _, m in ipairs(self.mods) do
    if m.loaded then loaded = loaded + 1 end
    if m.error then errored = errored + 1 end
  end

  local pending = ModLoader.hasPendingRestart()
  if pending then
    self.banner_panel:setLabel("Pending changes! Restart CorsixTH to apply mod changes.")
    self.banner_panel:setColour(COL.status_warn)
    self.btn_restart:enable(true)
    self.restart_panel:setColour(COL.button_accent)
  else
    local msg = string.format("%d of %d mod(s) active", loaded, total)
    if errored > 0 then
      msg = msg .. string.format(" - %d error(s)", errored)
      self.banner_panel:setColour(COL.status_err)
    else
      msg = msg .. " - Toggle checkboxes and restart to apply"
      self.banner_panel:setColour(COL.caption)
    end
    self.banner_panel:setLabel(msg)
    self.btn_restart:enable(true)
    self.restart_panel:setColour(COL.button)
    self.btn_restart:enable(false)
  end
end
