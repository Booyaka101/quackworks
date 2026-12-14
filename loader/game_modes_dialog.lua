--[[ QuackWorks Total-Conversion Game Modes Hub (UIGameModesMenu)
  Native UIResizable launcher accessible from Main Menu ("Game Modes" button),
  Quick-Bar "Mode" pill, and in-game Mods menu.

  - Lists Classic Theme Hospital + all registered Total-Conversion Game Modes.
  - From Main Menu: pick Level 1..12 + Difficulty (Easy/Medium/Hard) and Launch!
  - In-game: switch active Game Mode on current hospital, open Mode HUD, or return to Classic.
  - Save-safe: mod_transient = true, zero button closures, 100% Font01V-safe ASCII.
--]]

class "UIGameModesMenu" (UIResizable)

---@type UIGameModesMenu
local UIGameModesMenu = _G["UIGameModesMenu"]

local T = ModLoader and ModLoader.THEME or {}
local COL = {
  bg            = T.bg          or Colours.PanelDefault,
  title         = T.header      or Colours.Title,
  caption       = T.panel       or Colours.Caption,
  scrollbar     = { red = 164, green = 156, blue = 208 },
  row_normal    = T.row         or { red = 144, green = 136, blue = 188 },
  row_selected  = T.inset       or { red = 112, green = 104, blue = 172 },
  row_active    = T.ok          or { red = 98,  green = 156, blue = 118 },
  desc_bg       = T.row_alt     or { red = 132, green = 124, blue = 174 },
  button        = T.btn         or Colours.PanelDefault,
  btn_launch    = T.btn_primary or { red = 92,  green = 166, blue = 112 },
  btn_selected  = T.accent      or { red = 108, green = 156, blue = 192 },
  btn_warn      = T.warn        or { red = 188, green = 138, blue = 88  },
}

local WIN_W = 580
local WIN_H = 420
local NUM_ROWS = 7
local ROW_H = 34
local ROW_STEP = 38

local DIFFICULTIES = {
  { label = "Easy",   param = "easy" },
  { label = "Medium", param = "full" },
  { label = "Hard",   param = "hard" },
}

local CLASSIC_ENTRY = {
  id = nil,
  is_classic = true,
  name = "Classic Theme Hospital",
  short_label = "Classic",
  tagline = "Original campaign rules with all QuackWorks QoL mods",
  description = "Play standard hospital rules with your enabled QuackWorks mods (Room Blueprints, Director QoL, Living Staff, Rival Market, Strange Symptoms, Visual Juice) and zero total-conversion rule overrides.",
  accent = Colours.Caption,
  hotkey = nil,
}

local function splitLines(str)
  local lines = {}
  if not str or str == "" then return lines end
  for line in (str .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    lines[#lines + 1] = line
  end
  return lines
end

local function getLevelDisplayName(level_num)
  local s_tbl = rawget(_G, "_S")
  local raw = s_tbl and s_tbl.level_names and s_tbl.level_names[level_num]
  local name = raw and ModLoader.unwrapString(raw, nil) or nil
  if name and name ~= "" then
    return string.format("Level %d - %s", level_num, ModLoader.sanitizeFont01V(name))
  end
  return string.format("Level %d", level_num)
end

function UIGameModesMenu:UIGameModesMenu(ui, mode)
  self:UIResizable(ui, WIN_W, WIN_H, COL.bg)

  self.default_button_sound = "selectx.wav"
  self.mode = mode or ((TheApp and TheApp.world) and "game" or "menu")
  self.modal_class = self.mode == "menu" and "main menu" or "game_modes"
  self.on_top = (self.mode == "menu")
  self.esc_closes = true
  self.resizable = false
  self.mod_transient = true
  self.launching_level = false
  self:setDefaultPosition(0.5, 0.35)

  -- Build mode list: Classic first, then all registered total-conversion modes
  self.entries = { CLASSIC_ENTRY }
  local modes = ModLoader.getGameModes()
  for i = 1, #modes do
    self.entries[#self.entries + 1] = modes[i]
  end

  self.selected_index = 1
  local active_id = ModLoader.getActiveGameMode()
  if active_id then
    for i = 2, #self.entries do
      if self.entries[i].id == active_id then
        self.selected_index = i
        break
      end
    end
  elseif #self.entries >= 2 and self.mode == "menu" then
    -- Default focus to first Total-Conversion Mode when opened from Main Menu
    self.selected_index = 2
  end

  self.selected_level = 1
  self.max_level = (TheApp and TheApp.using_demo_files) and 1 or 12
  self.selected_diff = 2 -- Medium ("full")

  -- Title bar
  local title_panel = self:addBevelPanel(15, 12, WIN_W - 30, 22, COL.title)
  title_panel:setLabel("QuackWorks Total-Conversion Game Modes")
  title_panel.lowered = true

  -- Left column: mode list + scrollbar
  self.row_panels = {}
  self.row_buttons = {}
  local list_top = 42
  for i = 1, NUM_ROWS do
    local y = list_top + (i - 1) * ROW_STEP
    local panel = self:addBevelPanel(15, y, 222, ROW_H, COL.row_normal)
    panel:setLabel("", nil, "left"):setAutoClip(true)
    local btn = panel:makeButton(0, 0, 222, ROW_H, nil, self.onClickRow)
    btn.row_index = i
    self.row_panels[i] = panel
    self.row_buttons[i] = btn
  end

  local sb_h = (NUM_ROWS - 1) * ROW_STEP + ROW_H
  local sb_base = self:addBevelPanel(241, list_top, 17, sb_h, COL.bg)
  sb_base.lowered = true
  self.scrollbar = sb_base:makeScrollbar(
    COL.scrollbar,
    --[[persistable:gamemodes_scrollbar_cb]] function() self:refreshList() end,
    1,
    math.max(#self.entries, 1),
    NUM_ROWS
  )

  -- Right column: details & launch options
  local rx = 266
  local rw = WIN_W - rx - 15 -- 299

  self.detail_title = self:addBevelPanel(rx, 42, rw, 24, COL.caption)
  self.detail_title:setLabel("", nil, "center"):setAutoClip(true)
  self.detail_title.lowered = true

  self.detail_tagline = self:addBevelPanel(rx, 70, rw, 22, COL.desc_bg)
  self.detail_tagline:setLabel("", nil, "left"):setAutoClip(true)
  self.detail_tagline.lowered = true

  self.detail_desc = self:addBevelPanel(rx, 96, rw, 152, COL.desc_bg)
  self.detail_desc:setLabel({ "" }, nil, "left")
  self.detail_desc.lowered = true

  -- Launch controls (Main Menu) OR Live Switch status (In-Game)
  if self.mode == "menu" then
    self.btn_prev_lvl = self:addBevelPanel(rx, 254, 42, 26, COL.button)
      :setLabel("Prev")
      :makeButton(0, 0, 42, 26, nil, self.onPrevLevel)
      :setTooltip("Previous campaign level")

    self.level_panel = self:addBevelPanel(rx + 46, 254, rw - 92, 26, COL.desc_bg)
    self.level_panel:setLabel("", nil, "center"):setAutoClip(true)
    self.level_panel.lowered = true

    self.btn_next_lvl = self:addBevelPanel(rx + rw - 42, 254, 42, 26, COL.button)
      :setLabel("Next")
      :makeButton(0, 0, 42, 26, nil, self.onNextLevel)
      :setTooltip("Next campaign level")

    local diff_cap = self:addBevelPanel(rx, 286, 82, 26, COL.caption)
    diff_cap:setLabel("Difficulty:")
    diff_cap.lowered = true

    self.diff_panels = {}
    self.diff_buttons = {}
    local dx = rx + 86
    local dw = 68
    for i = 1, #DIFFICULTIES do
      local dp = self:addBevelPanel(dx, 286, dw, 26, COL.button)
      dp:setLabel(DIFFICULTIES[i].label)
      local db = dp:makeButton(0, 0, dw, 26, nil, self.onSelectDifficulty)
      db.diff_index = i
      self.diff_panels[i] = dp
      self.diff_buttons[i] = db
      dx = dx + dw + 4
    end
  else
    self.live_status_panel = self:addBevelPanel(rx, 254, rw, 26, COL.caption)
    self.live_status_panel:setLabel("", nil, "center"):setAutoClip(true)
    self.live_status_panel.lowered = true

    self.live_hint_panel = self:addBevelPanel(rx, 286, rw, 26, COL.desc_bg)
    self.live_hint_panel:setLabel("Switch active mode on this hospital or open HUD", nil, "center"):setAutoClip(true)
    self.live_hint_panel.lowered = true
  end

  -- Footer banner
  self.banner_panel = self:addBevelPanel(15, 324, WIN_W - 30, 24, COL.caption)
  self.banner_panel:setLabel("", nil, "center"):setAutoClip(true)
  self.banner_panel.lowered = true

  -- Bottom action bar
  local by = 358
  local bh = 46
  if self.mode == "menu" then
    self.btn_mods = self:addBevelPanel(15, by, 146, bh, COL.button)
      :setLabel("Mod Manager")
      :makeButton(0, 0, 146, bh, nil, self.onOpenModManager)
      :setTooltip("Open QuackWorks Mod Manager (Ctrl+F9)")

    self.launch_panel = self:addBevelPanel(266, by, 174, bh, COL.btn_launch)
    self.launch_panel:setLabel("Launch Mode!")
    self.btn_launch = self.launch_panel
      :makeButton(0, 0, 174, bh, nil, self.onLaunchOrActivate)
      :setTooltip("Start a new hospital with the selected Game Mode")

    self.btn_close = self:addBevelPanel(448, by, 117, bh, COL.button)
      :setLabel("Close")
      :makeButton(0, 0, 117, bh, nil, self.onClose)
      :setTooltip("Return to Main Menu (Esc)")
  else
    self.open_hud_panel = self:addBevelPanel(15, by, 144, bh, COL.button)
    self.open_hud_panel:setLabel("Open Mode HUD")
    self.btn_open_hud = self.open_hud_panel
      :makeButton(0, 0, 144, bh, nil, self.onOpenActiveHud)
      :setTooltip("Open the active Game Mode command panel")

    self.launch_panel = self:addBevelPanel(167, by, 180, bh, COL.btn_launch)
    self.launch_panel:setLabel("Activate Mode")
    self.btn_launch = self.launch_panel
      :makeButton(0, 0, 180, bh, nil, self.onLaunchOrActivate)
      :setTooltip("Activate the selected Game Mode on this hospital")

    self.classic_panel = self:addBevelPanel(355, by, 118, bh, COL.btn_warn)
    self.classic_panel:setLabel("Classic Mode")
    self.btn_classic = self.classic_panel
      :makeButton(0, 0, 118, bh, nil, self.onSwitchClassic)
      :setTooltip("Return this hospital to Classic Theme Hospital")

    self.btn_close = self:addBevelPanel(481, by, 84, bh, COL.button)
      :setLabel("Close")
      :makeButton(0, 0, 84, bh, nil, self.onClose)
      :setTooltip("Close Game Modes Hub (Esc)")
  end

  self:refreshAll()
end

function UIGameModesMenu:getSavedWindowPositionName()
  return self.mode == "menu" and "gamemodes_menu" or "gamemodes_game"
end

function UIGameModesMenu:getEntryAtRow(row_index)
  local offset = (self.scrollbar and self.scrollbar.value or 1) - 1
  local idx = offset + row_index
  return self.entries[idx], idx
end

function UIGameModesMenu:onClickRow(_, btn)
  if not btn or not btn.row_index then return end
  local entry, idx = self:getEntryAtRow(btn.row_index)
  if not entry then return end
  self.selected_index = idx
  self:refreshAll()
end

function UIGameModesMenu:onPrevLevel()
  self.selected_level = self.selected_level - 1
  if self.selected_level < 1 then
    self.selected_level = self.max_level
  end
  self:refreshDetails()
end

function UIGameModesMenu:onNextLevel()
  self.selected_level = self.selected_level + 1
  if self.selected_level > self.max_level then
    self.selected_level = 1
  end
  self:refreshDetails()
end

function UIGameModesMenu:onSelectDifficulty(_, btn)
  if not btn or not btn.diff_index then return end
  if DIFFICULTIES[btn.diff_index] then
    self.selected_diff = btn.diff_index
    self:refreshDetails()
  end
end

function UIGameModesMenu:onOpenModManager()
  self.launching_level = true -- do not re-spawn UIMainMenu during close
  self:close()
  ModLoader.openModManager(self.ui, "menu")
end

function UIGameModesMenu:onOpenActiveHud()
  local active_id = ModLoader.getActiveGameMode()
  local spec = active_id and ModLoader.getGameMode(active_id) or nil
  if not spec or type(spec.open_ui) ~= "function" then return end
  local ui = self.ui
  self:close()
  local ok, err = xpcall(spec.open_ui, debug.traceback, ui, TheApp)
  if not ok then
    ModLoader.log(spec.mod_id, "ERROR (gamemode:open_ui:" .. spec.id .. "): " .. tostring(err))
  end
end

function UIGameModesMenu:onSwitchClassic()
  ModLoader.activateGameModeInPlace(nil)
  self.selected_index = 1
  self:refreshAll()
end

function UIGameModesMenu:onLaunchOrActivate()
  local entry = self.entries[self.selected_index]
  if not entry then return end

  if self.mode == "menu" then
    local diff = (DIFFICULTIES[self.selected_diff] and DIFFICULTIES[self.selected_diff].param) or "full"
    local lvl = self.selected_level or 1
    local err_prefix = rawget(_G, "_S") and _S.errors and _S.errors.load_level_prefix or nil
    ModLoader.setPendingGameMode(entry.id)
    self.launching_level = true
    local app = self.ui.app or TheApp
    local ok = app:loadLevel(lvl, diff, nil, nil, nil, nil, err_prefix, nil)
    if ok and app.world then
      if not app.using_demo_files then
        app.world.campaign_info = "TH.campaign"
      end
    else
      -- Failed load: clear pending mode so next launch is clean
      ModLoader.setPendingGameMode(nil)
      self.launching_level = false
    end
  else
    local ui = self.ui
    ModLoader.activateGameModeInPlace(entry.id)
    local spec = entry.id and ModLoader.getGameMode(entry.id) or nil
    if spec and type(spec.open_ui) == "function" then
      self:close()
      local ok, err = xpcall(spec.open_ui, debug.traceback, ui, TheApp)
      if not ok then
        ModLoader.log(spec.mod_id, "ERROR (gamemode:open_ui:" .. spec.id .. "): " .. tostring(err))
      end
    else
      self:refreshAll()
    end
  end
end

function UIGameModesMenu:onClose()
  self:close()
end

function UIGameModesMenu:close()
  UIResizable.close(self)
  if self.mode == "menu" and not self.launching_level then
    self.ui:addWindow(UIMainMenu(self.ui))
  end
end

function UIGameModesMenu:onMouseWheel(x, y)
  if not self:hitTest(self.cursor_x, self.cursor_y) then
    return false
  end
  if y == 0 or not self.scrollbar or #self.entries <= NUM_ROWS then
    return true
  end
  local max_start = math.max(1, #self.entries - NUM_ROWS + 1)
  local new_val = math.max(1, math.min(max_start, self.scrollbar.value - y))
  if new_val ~= self.scrollbar.value then
    self.scrollbar:setRange(1, math.max(#self.entries, 1), NUM_ROWS, new_val)
    self:refreshList()
  end
  return true
end

function UIGameModesMenu:refreshAll()
  self:refreshList()
  self:refreshDetails()
end

function UIGameModesMenu:refreshList()
  local active_id = ModLoader.getActiveGameMode()
  for i = 1, NUM_ROWS do
    local entry, idx = self:getEntryAtRow(i)
    local panel = self.row_panels[i]
    local btn = self.row_buttons[i]
    if entry then
      local is_sel = (idx == self.selected_index)
      local is_act = (self.mode == "game") and (entry.id == active_id)
      local safe_name = ModLoader.sanitizeFont01V(entry.name)
      local label = is_act and (" * " .. safe_name) or (" " .. safe_name)

      btn:enable(true)
      panel:setLabel(label, nil, "left")
      if is_sel then
        panel:setColour(COL.row_selected)
      elseif is_act then
        panel:setColour(COL.row_active)
      else
        panel:setColour(COL.row_normal)
      end
      btn:setTooltip(ModLoader.sanitizeFont01V(entry.tagline or safe_name))
    else
      btn:enable(false)
      panel:setLabel("")
      panel:setColour(COL.bg)
      btn:setTooltip(nil)
    end
  end
end

function UIGameModesMenu:refreshDetails()
  local entry = self.entries[self.selected_index] or CLASSIC_ENTRY
  local safe_name = ModLoader.sanitizeFont01V(entry.name)
  local safe_tag = ModLoader.sanitizeFont01V(entry.tagline or "")

  self.detail_title:setLabel(safe_name)
  self.detail_title:setColour(entry.accent or COL.caption)
  self.detail_tagline:setLabel(" " .. safe_tag, nil, "left")

  local lines = splitLines(ModLoader.sanitizeFont01V(entry.description or ""))
  if entry.hotkey and entry.hotkey ~= "" then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Command Hotkey: " .. ModLoader.sanitizeFont01V(entry.hotkey)
  end
  self.detail_desc:setLabel(lines, nil, "left")

  if self.mode == "menu" then
    self.level_panel:setLabel(getLevelDisplayName(self.selected_level))
    for i = 1, #DIFFICULTIES do
      self.diff_panels[i]:setColour(i == self.selected_diff and COL.btn_selected or COL.button)
    end
    local lbl = entry.is_classic and "Launch Classic" or "Launch Mode!"
    self.launch_panel:setLabel(lbl)
    self.banner_panel:setLabel(string.format("%d Total-Conversion Mode(s) ready - pick a map and click %s",
      math.max(0, #self.entries - 1), lbl))
  else
    local active_id = ModLoader.getActiveGameMode()
    local active_spec = active_id and ModLoader.getGameMode(active_id) or nil
    local active_name = active_spec and ModLoader.sanitizeFont01V(active_spec.name) or "Classic Theme Hospital"
    self.live_status_panel:setLabel("Active: " .. active_name)

    local has_active_hud = active_spec and type(active_spec.open_ui) == "function"
    self.btn_open_hud:enable(true)
    self.open_hud_panel:setColour(has_active_hud and COL.btn_selected or COL.button)
    if not has_active_hud then self.btn_open_hud:enable(false) end

    self.btn_classic:enable(true)
    self.classic_panel:setColour(active_id ~= nil and COL.btn_warn or COL.button)
    if active_id == nil then self.btn_classic:enable(false) end

    local is_same = (entry.id == active_id)
    if entry.is_classic then
      self.launch_panel:setLabel(is_same and "Classic Active" or "Switch to Classic")
    else
      self.launch_panel:setLabel(is_same and "Open Mode HUD" or "Activate Mode")
    end
    self.banner_panel:setLabel("Modes are isolated per savegame - Classic hospitals stay 100% untouched")
  end
end
