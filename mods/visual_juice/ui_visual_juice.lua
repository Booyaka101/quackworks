-- Visual Juice & Floating Feedback: Settings & Quick-Speed Dialog (Ctrl+Shift+J)
-- Native CorsixTH UIResizable dialog, safe at ui_scale = 3 on 4K & 640x480@1x.
-- 100% strict.lua & persistance.lua compliant (zero closures on buttons, mod_transient).

local Popups = ModLoader.requireModFile("visual_juice", "popups.lua")
local ShiftCycle = ModLoader.requireModFile("visual_juice", "shift_cycle.lua")

class "UIVisualJuice" (UIResizable)

---@type UIVisualJuice
local UIVisualJuice = _G["UIVisualJuice"]

local T = (ModLoader and ModLoader.THEME) or {
  bg        = { red = 154, green = 146, blue = 198 },
  header    = { red = 174, green = 166, blue = 218 },
  panel     = { red = 134, green = 126, blue = 178 },
  btn       = { red = 154, green = 146, blue = 198 },
  ok        = { red = 94,  green = 164, blue = 112 },
  warn      = { red = 204, green = 152, blue = 68  },
  danger    = { red = 198, green = 84,  blue = 90  },
  neutral   = { red = 127, green = 123, blue = 149 },
  accent    = { red = 104, green = 148, blue = 192 },
}

local col_bg     = T.bg
local col_header = T.header
local col_box    = T.panel
local col_on     = T.ok
local col_off    = T.neutral
local col_btn    = T.btn
local col_accent = T.warn
local col_turbo  = T.danger
local col_slow   = T.accent

local function setPanelColor(panel, col)
  panel:setColour(col)
  if TheApp and TheApp.video then
    panel.lowered_colour = TheApp.video:mapRGB(col.red, col.green, col.blue)
  end
end

function UIVisualJuice:UIVisualJuice(ui)
  self:UIResizable(ui, 460, 432, col_bg)

  self.ui = ui
  self.mod_transient = true
  self.modal_class = "visual_juice_dialog"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"

  local font = ui.app.gfx:loadFontAndSpriteTable(
    "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true }
  )
  self.vj_font = font

  -- Header
  local header = self:addBevelPanel(12, 10, 436, 24, col_header)
  header:setLabel("VISUAL JUICE & FLOATING FEEDBACK", font, "center"):setAutoClip(true)
  header.lowered = true

  -- Section 1: Master + 4 Category Toggles
  local cat_box = self:addBevelPanel(12, 42, 436, 128, col_box)
  cat_box.lowered = true

  self.btn_master_panel = self:addBevelPanel(18, 48, 424, 24, col_on)
  self.btn_master_panel:setLabel("Floating Popups: ON", font, "center")
  local btn_m = self.btn_master_panel:makeButton(0, 0, 424, 24, nil, self.onToggleKey)
  btn_m.setting_key = "enabled"
  btn_m:setTooltip("Enable or disable all in-world floating feedback popups.")

  self.btn_cash_panel = self:addBevelPanel(18, 78, 208, 24, col_on)
  self.btn_cash_panel:setLabel("Cash & Cures: ON", font, "center")
  local btn_cash = self.btn_cash_panel:makeButton(0, 0, 208, 24, nil, self.onToggleKey)
  btn_cash.setting_key = "show_cash"
  btn_cash:setTooltip("Show floating payout and CURED popups over patients.")

  self.btn_repairs_panel = self:addBevelPanel(234, 78, 208, 24, col_on)
  self.btn_repairs_panel:setLabel("Machine Repairs: ON", font, "center")
  local btn_rep = self.btn_repairs_panel:makeButton(0, 0, 208, 24, nil, self.onToggleKey)
  btn_rep.setting_key = "show_repairs"
  btn_rep:setTooltip("Show floating REPAIRED popups when handymen fix machines.")

  self.btn_staff_panel = self:addBevelPanel(18, 108, 208, 24, col_on)
  self.btn_staff_panel:setLabel("Staff & VIPs: ON", font, "center")
  local btn_staff = self.btn_staff_panel:makeButton(0, 0, 208, 24, nil, self.onToggleKey)
  btn_staff.setting_key = "show_staff_vip"
  btn_staff:setTooltip("Show floating popups for doctor promotions and VIP rewards.")

  self.btn_cross_panel = self:addBevelPanel(234, 108, 208, 24, col_on)
  self.btn_cross_panel:setLabel("Cross-Mod Events: ON", font, "center")
  local btn_cross = self.btn_cross_panel:makeButton(0, 0, 208, 24, nil, self.onToggleKey)
  btn_cross.setting_key = "show_cross_mod"
  btn_cross:setTooltip("Show floating popups from Hospital Rush, Living Staff, Rivals & QoL.")

  self.btn_dur_panel = self:addBevelPanel(18, 138, 208, 24, col_btn)
  self.btn_dur_panel:setLabel("Duration: Normal", font, "center")
  self.btn_dur_panel:makeButton(0, 0, 208, 24, nil, self.onCycleDuration)
    :setTooltip("Cycle floating popup display lifetime (1.0s, 1.4s, or 2.0s).")

  self.btn_scale_panel = self:addBevelPanel(234, 138, 208, 24, col_btn)
  self.btn_scale_panel:setLabel("Style: Normal", font, "center")
  self.btn_scale_panel:makeButton(0, 0, 208, 24, nil, self.onCycleScale)
    :setTooltip("Cycle popup pill padding and rise height (Compact, Normal, or Large).")

  -- Section 2: Quick Speed Controls (Tactical Slow / Normal / Turbo 5x)
  local spd_box = self:addBevelPanel(12, 178, 436, 86, col_box)
  spd_box.lowered = true

  self.spd_header = self:addBevelPanel(18, 184, 424, 20, col_header)
  self.spd_header:setLabel("QUICK SPEED CONTROL - NORMAL", font, "center"):setAutoClip(true)
  self.spd_header.lowered = true

  self.btn_slow_panel = self:addBevelPanel(18, 210, 136, 28, col_btn)
  self.btn_slow_panel:setLabel("Tactical Slow", font, "center")
  local btn_slow = self.btn_slow_panel:makeButton(0, 0, 136, 28, nil, self.onSetSpeed)
  btn_slow.speed_mode = "slow"
  btn_slow:setTooltip("Slow down time for calm emergency and epidemic management.")

  self.btn_norm_panel = self:addBevelPanel(162, 210, 136, 28, col_btn)
  self.btn_norm_panel:setLabel("Normal Speed", font, "center")
  local btn_norm = self.btn_norm_panel:makeButton(0, 0, 136, 28, nil, self.onSetSpeed)
  btn_norm.speed_mode = "normal"
  btn_norm:setTooltip("Restore standard CorsixTH simulation speed.")

  self.btn_turbo_panel = self:addBevelPanel(306, 210, 136, 28, col_btn)
  self.btn_turbo_panel:setLabel("Turbo 5x", font, "center")
  local btn_turbo = self.btn_turbo_panel:makeButton(0, 0, 136, 28, nil, self.onSetSpeed)
  btn_turbo.speed_mode = "turbo"
  btn_turbo:setTooltip("Engage smooth high-speed simulation (2x faster than Max Speed).")

  self.spd_note = self:addColourPanel(18, 242, 424, 18, col_box.red, col_box.green, col_box.blue)
  self.spd_note:setLabel("Popups are transient and clear on save or exit.", font, "center"):setAutoClip(true)

  -- Section 2b: Dynamic Day-Night Shift Lighting Cycle
  local shift_box = self:addBevelPanel(12, 272, 436, 74, col_box)
  shift_box.lowered = true

  self.shift_header = self:addBevelPanel(18, 278, 424, 20, col_header)
  self.shift_header:setLabel("SHIFT CYCLE - DAY SHIFT", font, "center"):setAutoClip(true)
  self.shift_header.lowered = true

  self.btn_shift_mode_panel = self:addBevelPanel(18, 302, 224, 24, col_on)
  self.btn_shift_mode_panel:setLabel("Shift Cycle: Visual Only", font, "center"):setAutoClip(true)
  self.btn_shift_mode_panel:makeButton(0, 0, 224, 24, nil, self.onCycleShiftMode)
    :setTooltip("Cycle Shift Lighting: Visual Only, Night Bonus (+25% night cures), or OFF.")

  self.btn_shift_prev_panel = self:addBevelPanel(250, 302, 192, 24, col_btn)
  self.btn_shift_prev_panel:setLabel("Preview: Auto", font, "center"):setAutoClip(true)
  self.btn_shift_prev_panel:makeButton(0, 0, 192, 24, nil, self.onCycleShiftPreview)
    :setTooltip("Preview Morning, Day, Evening, or Night shift tint immediately (or Auto by date).")

  self.shift_note = self:addColourPanel(18, 328, 424, 16, col_box.red, col_box.green, col_box.blue)
  self.shift_note:setLabel("Morning - Day - Evening - Night lighting below UI.", font, "center"):setAutoClip(true)

  -- Section 3: Preview & Footer
  local btn_test_panel = self:addBevelPanel(12, 354, 436, 28, col_accent)
  btn_test_panel:setLabel("Spawn Sample Popups Now", font, "center")
  btn_test_panel:makeButton(0, 0, 436, 28, nil, self.onTestPopups)
    :setTooltip("Preview live floating popups over your hospital immediately.")

  local btn_close_panel = self:addBevelPanel(12, 390, 436, 30, col_btn)
  btn_close_panel:setLabel("Close (Ctrl+Shift+J or Esc)", font, "center")
  btn_close_panel:makeButton(0, 0, 436, 30, nil, self.close)
    :setTooltip("Close the Visual Juice settings window.")

  self:setPosition(0.5, 0.5)
  self:refresh()
end

function UIVisualJuice:refresh()
  if self.closed then return end
  local s = Popups.getSettings()

  setPanelColor(self.btn_master_panel, s.enabled and col_on or col_off)
  self.btn_master_panel:setLabel(s.enabled and "Floating Popups: ON" or "Floating Popups: OFF")

  setPanelColor(self.btn_cash_panel, s.show_cash and col_on or col_off)
  self.btn_cash_panel:setLabel(s.show_cash and "Cash & Cures: ON" or "Cash & Cures: OFF")

  setPanelColor(self.btn_repairs_panel, s.show_repairs and col_on or col_off)
  self.btn_repairs_panel:setLabel(s.show_repairs and "Machine Repairs: ON" or "Machine Repairs: OFF")

  setPanelColor(self.btn_staff_panel, s.show_staff_vip and col_on or col_off)
  self.btn_staff_panel:setLabel(s.show_staff_vip and "Staff & VIPs: ON" or "Staff & VIPs: OFF")

  setPanelColor(self.btn_cross_panel, s.show_cross_mod and col_on or col_off)
  self.btn_cross_panel:setLabel(s.show_cross_mod and "Cross-Mod Events: ON" or "Cross-Mod Events: OFF")

  self.btn_dur_panel:setLabel("Duration: " .. Popups.getDurationPreset().label)
  self.btn_scale_panel:setLabel("Style: " .. Popups.getScalePreset().label)

  local mode = Popups.getSpeedMode()
  local mode_label = mode == "turbo" and "TURBO 5X"
    or mode == "slow" and "TACTICAL SLOW"
    or mode == "paused" and "PAUSED"
    or "NORMAL"
  self.spd_header:setLabel("QUICK SPEED CONTROL - " .. mode_label)

  setPanelColor(self.btn_slow_panel, mode == "slow" and col_slow or col_btn)
  setPanelColor(self.btn_norm_panel, mode == "normal" and col_on or col_btn)
  setPanelColor(self.btn_turbo_panel, mode == "turbo" and col_turbo or col_btn)

  -- Day/Night Shift Cycle status
  local shift_mode = ShiftCycle.getMode()
  local shift = ShiftCycle.getCurrentShift(TheApp and TheApp.world)
  local prev = ShiftCycle.getPreviewShiftId()
  if shift_mode.id == "off" then
    setPanelColor(self.shift_header, col_header)
    self.shift_header:setLabel("SHIFT CYCLE - DISABLED")
    setPanelColor(self.btn_shift_mode_panel, col_off)
    self.shift_note:setLabel("Enable Visual Only or Night Bonus for shift lighting.")
  else
    setPanelColor(self.shift_header, shift.color)
    local suffix = (shift_mode.id == "night_bonus" and shift.id == "night") and " (BONUS ON!)" or ""
    self.shift_header:setLabel("SHIFT CYCLE - " .. shift.label:upper() .. suffix)
    setPanelColor(self.btn_shift_mode_panel, shift_mode.id == "night_bonus" and col_accent or col_on)
    if shift_mode.id == "night_bonus" then
      self.shift_note:setLabel("Night (Days 21-31): +25% cures, 0.8x flow, +15% tire")
    else
      self.shift_note:setLabel("Morning - Day - Evening - Night tint below UI.")
    end
  end
  self.btn_shift_mode_panel:setLabel("Shift: " .. shift_mode.label)
  local prev_lbl = prev and (prev:sub(1, 1):upper() .. prev:sub(2)) or "Auto"
  self.btn_shift_prev_panel:setLabel("Preview: " .. prev_lbl)
end

function UIVisualJuice:onCycleShiftMode()
  ShiftCycle.cycleMode()
  self:refresh()
end

function UIVisualJuice:onCycleShiftPreview()
  ShiftCycle.cyclePreviewShift()
  self:refresh()
end

function UIVisualJuice:onToggleKey(_, btn)
  if btn and btn.setting_key then
    Popups.toggleSetting(btn.setting_key)
    self:refresh()
  end
end

function UIVisualJuice:onCycleDuration()
  Popups.cycleDuration()
  self:refresh()
end

function UIVisualJuice:onCycleScale()
  Popups.cycleScale()
  self:refresh()
end

function UIVisualJuice:onSetSpeed(_, btn)
  if btn and btn.speed_mode then
    Popups.setSpeedMode(btn.speed_mode, self.ui)
    self:refresh()
  end
end

function UIVisualJuice:onTestPopups()
  Popups.spawnTestPopups()
end

function UIVisualJuice:afterLoad(old, new)
  self:close()
  UIResizable.afterLoad(self, old, new)
end

return UIVisualJuice
