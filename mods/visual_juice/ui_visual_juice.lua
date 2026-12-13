-- Visual Juice & Floating Feedback: Settings & Quick-Speed Dialog (Ctrl+Shift+J)
-- Native CorsixTH UIResizable dialog, safe at ui_scale = 3 on 4K & 640x480@1x.
-- 100% strict.lua & persistance.lua compliant (zero closures on buttons, mod_transient).

local Popups = ModLoader.requireModFile("visual_juice", "popups.lua")

class "UIVisualJuice" (UIResizable)

---@type UIVisualJuice
local UIVisualJuice = _G["UIVisualJuice"]

local col_bg = { red = 46, green = 54, blue = 78 }
local col_header = { red = 70, green = 84, blue = 122 }
local col_box = { red = 58, green = 68, blue = 96 }
local col_on = { red = 58, green = 142, blue = 86 }
local col_off = { red = 112, green = 68, blue = 74 }
local col_btn = { red = 76, green = 90, blue = 126 }
local col_accent = { red = 154, green = 116, blue = 48 }
local col_turbo = { red = 188, green = 94, blue = 52 }
local col_slow = { red = 62, green = 132, blue = 166 }

local function setPanelColor(panel, col)
  panel:setColour(col)
  if TheApp and TheApp.video then
    panel.lowered_colour = TheApp.video:mapRGB(col.red, col.green, col.blue)
  end
end

function UIVisualJuice:UIVisualJuice(ui)
  self:UIResizable(ui, 460, 356, col_bg)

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
  self.spd_note:setLabel("Popups are 100% transient and auto-clear on save or level exit.", font, "center"):setAutoClip(true)

  -- Section 3: Preview & Footer
  local btn_test_panel = self:addBevelPanel(12, 272, 436, 28, col_accent)
  btn_test_panel:setLabel("Spawn Sample Popups Now", font, "center")
  btn_test_panel:makeButton(0, 0, 436, 28, nil, self.onTestPopups)
    :setTooltip("Preview live floating popups over your hospital immediately.")

  local btn_close_panel = self:addBevelPanel(12, 310, 436, 30, col_btn)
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
