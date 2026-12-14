-- Room Blueprints & Relocator: Share & Import Blueprint Code Dialog (CTHBP1)
-- Native UIResizable modal (460x220 logical px, crisp at 4K ui_scale = 3).
-- Zero closures; mod_transient = true; 100% Font01V-safe ASCII.

local Core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
local Wing = ModLoader.requireModFile("room_blueprints", "wing_blueprints.lua")

local T = (ModLoader and ModLoader.THEME) or {
  bg          = { red = 154, green = 146, blue = 198 },
  header      = { red = 174, green = 166, blue = 218 },
  panel       = { red = 134, green = 126, blue = 178 },
  inset       = { red = 118, green = 110, blue = 162 },
  btn_primary = { red = 98,  green = 158, blue = 118 },
  warn        = { red = 204, green = 152, blue = 68  },
  accent      = { red = 104, green = 148, blue = 192 },
  close_btn   = { red = 186, green = 96,  blue = 102 },
}

local COL_BG      = T.bg
local COL_HEADER  = T.header
local COL_PANEL   = T.panel
local COL_TEXTBOX = T.inset
local COL_GREEN   = T.btn_primary
local COL_BLUE    = T.accent
local COL_AMBER   = T.warn
local COL_CLOSE   = T.close_btn

local function wrapFixed(str, width, max_lines)
  local lines = {}
  local s = tostring(str or "")
  if #s == 0 then return { "(Empty - click Paste Clipboard or type CTHBP1:...)" } end
  local pos = 1
  while pos <= #s and #lines < max_lines do
    local chunk = s:sub(pos, pos + width - 1)
    if #lines == max_lines - 1 and pos + width - 1 < #s then
      chunk = chunk:sub(1, math.max(1, width - 3)) .. "..."
    end
    lines[#lines + 1] = chunk
    pos = pos + width
  end
  return lines
end

if not rawget(_G, "UIBlueprintShareDialog") then
  class "UIBlueprintShareDialog" (UIResizable)
end

local UIBlueprintShareDialog = _G["UIBlueprintShareDialog"]

-- mode: "export" or "import"
function UIBlueprintShareDialog:UIBlueprintShareDialog(ui, controller, mode, blueprint)
  self:UIResizable(ui, 460, 224, COL_BG)

  self.ui = ui
  self.world = ui.app.world
  self.hospital = ui.hospital
  self.controller = controller
  self.mode = (mode == "export" and blueprint) and "export" or "import"
  self.blueprint = blueprint
  self.share_code = ""
  self.reopen_library_on_close = true

  self.mod_transient = true
  self.modal_class = "main"
  self.esc_closes = true
  self.resizable = false
  self.default_button_sound = "selectx.wav"
  self:setDefaultPosition(0.5, 0.5)

  self.font = ui.app.gfx:loadFontAndSpriteTable(
      "QData", "Font01V", nil, nil, { ttf_shadow = true, apply_ui_scale = true })

  -- Header
  self.title_panel = self:addBevelPanel(10, 8, 404, 24, COL_HEADER)
      :setLabel("Blueprint Share Code", self.font, "center")
  self.title_panel.lowered = true

  self:addBevelPanel(418, 8, 32, 24, COL_CLOSE)
      :setLabel("X", self.font, "center")
      :makeButton(0, 0, 32, 24, nil, self.close)
      :setTooltip("Close Share Code dialog (Esc)")

  -- Subtitle & instructions
  self.info_panel = self:addBevelPanel(10, 38, 440, 22, COL_PANEL)
      :setLabel("", self.font, "left")
      :setAutoClip(true)
  self.info_panel.lowered = true

  -- Editable single-line Textbox (supports typing or clipboard paste)
  self.code_panel = self:addBevelPanel(10, 66, 440, 24, COL_TEXTBOX)
      :setLabel("", self.font, "left")
      :setAutoClip(true)
  self.code_panel.lowered = true
  self.code_box = self.code_panel:makeTextbox(nil, nil)
      :allowedInput("all")
      :characterLimit(8192)

  -- Wrapped code preview panel (so full CTHBP1 code is readable at a glance)
  self.preview_panel = self:addBevelPanel(10, 96, 440, 56, COL_PANEL)
      :setLabel({ "" }, self.font, "left")
  self.preview_panel.lowered = true

  -- Action buttons row (y = 158, h = 26)
  self.btn_left_panel = self:addBevelPanel(10, 158, 144, 26, COL_GREEN)
      :setLabel("Copy Clipboard", self.font, "center")
  self.btn_left = self.btn_left_panel:makeButton(0, 0, 144, 26, nil, self.onClickLeft)

  self.btn_mid_panel = self:addBevelPanel(158, 158, 144, 26, COL_BLUE)
      :setLabel("Switch to Import", self.font, "center")
  self.btn_mid = self.btn_mid_panel:makeButton(0, 0, 144, 26, nil, self.onClickMiddle)

  self.btn_right_panel = self:addBevelPanel(306, 158, 144, 26, COL_AMBER)
      :setLabel("Back to Library", self.font, "center")
  self.btn_right = self.btn_right_panel:makeButton(0, 0, 144, 26, nil, self.onClickBack)

  -- Status strip (y = 190, h = 24)
  self.status_panel = self:addBevelPanel(10, 190, 440, 24, COL_HEADER)
      :setLabel("Ready.", self.font, "center")
      :setAutoClip(true)
  self.status_panel.lowered = true

  self:refreshMode()
end

function UIBlueprintShareDialog:setStatus(msg)
  self.status_panel:setLabel(tostring(msg or ""), self.font, "center")
end

function UIBlueprintShareDialog:refreshPreview(code_str)
  self.preview_panel:setLabel(wrapFixed(code_str, 54, 3), self.font, "left")
end

function UIBlueprintShareDialog:refreshMode()
  if self.code_box.active then
    self.code_box:setActive(false)
  end

  if self.mode == "export" and self.blueprint then
    local is_wing = (self.blueprint.kind == "wing")
    local code, err
    if is_wing then
      code, err = Wing.exportShareCode(self.blueprint)
    else
      code, err = Core.exportShareCode(self.blueprint)
    end
    self.share_code = code or ""
    local nm = Core.unwrapString(self.blueprint.name or self.blueprint.room_name, self.blueprint.room_id or "Wing")
    self.title_panel:setLabel(is_wing and "Export Wing Code (CTHWP1)" or "Export Blueprint Code (CTHBP1)",
        self.font, "center")
    self.info_panel:setLabel(" Share: " .. nm, self.font, "left")
    self.code_box:setText(self.share_code)
    self:refreshPreview(self.share_code)

    self.btn_left_panel:setLabel("Copy Clipboard", self.font, "center")
    self.btn_left_panel:setColour(COL_GREEN)
    self.btn_left:enable(#self.share_code > 0)
    self.btn_left:setTooltip("Copy this share code to your clipboard")

    self.btn_mid_panel:setLabel("Import a Code", self.font, "center")
    self.btn_mid_panel:setColour(COL_BLUE)
    self.btn_mid:enable(true)
    self.btn_mid:setTooltip("Switch to Import mode to paste a CTHBP1 or CTHWP1 code")

    if err then
      self:setStatus("Export error: " .. tostring(err))
    else
      self:setStatus(string.format("Code ready (%d chars) - click Copy Clipboard.", #self.share_code))
    end
  else
    self.mode = "import"
    self.title_panel:setLabel("Import Code (CTHBP1 or CTHWP1)", self.font, "center")
    self.info_panel:setLabel(" Click Paste & Import, or type a CTHBP1 or CTHWP1 code:", self.font, "left")
    self.code_box:setText(self.share_code or "")
    self:refreshPreview(self.share_code or "")

    self.btn_left_panel:setLabel("Paste & Import", self.font, "center")
    self.btn_left_panel:setColour(COL_GREEN)
    self.btn_left:enable(true)
    self.btn_left:setTooltip("Read a CTHBP1 code from clipboard and import it in one click")

    self.btn_mid_panel:setLabel("Import Box", self.font, "center")
    self.btn_mid_panel:setColour(COL_BLUE)
    self.btn_mid:enable(true)
    self.btn_mid:setTooltip("Validate and import the CTHBP1 code shown in the textbox")

    self:setStatus("Copy a CTHBP1 code and click Paste & Import.")
  end
end

function UIBlueprintShareDialog:setCodeText(str)
  self.share_code = tostring(str or "")
  if self.code_box.active then
    self.code_box:setActive(false)
  end
  self.code_box:setText(self.share_code)
  self:refreshPreview(self.share_code)
end

function UIBlueprintShareDialog:runImport(raw_str)
  local cleaned = tostring(raw_str or ""):gsub("%s+", "")
  self:setCodeText(cleaned)

  local ok, res_or_err, target_tab = self.controller.importShareCode(self.ui, cleaned)
  if ok then
    self.ui:playSound("YesX.wav")
    local ui = self.ui
    local ctrl = self.controller
    self.reopen_library_on_close = false
    self:close()
    ctrl.openLibrary(ui, target_tab or "blueprints", res_or_err)
    return true
  else
    self.ui:playSound("wrong2.wav")
    self:setStatus(tostring(res_or_err or "Invalid blueprint code"))
    return false
  end
end

function UIBlueprintShareDialog:onClickLeft()
  if self.mode == "export" then
    local code = self.share_code
    if not code or #code == 0 then
      self.ui:playSound("wrong2.wav")
      self:setStatus("Nothing to copy.")
      return
    end
    local ok = false
    if ModLoader and ModLoader.setClipboardText then
      ok = ModLoader.setClipboardText(code)
    end
    if ok then
      self.ui:playSound("YesX.wav")
      self:setStatus("Copied share code to clipboard!")
    else
      self.ui:playSound("selectx.wav")
      self:setStatus("Clipboard unavailable - copy code from box above.")
    end
  else
    local text = nil
    if ModLoader and ModLoader.getClipboardText then
      text = ModLoader.getClipboardText()
    end
    if type(text) == "string" and #text > 0 then
      self:runImport(text)
    else
      self.ui:playSound("wrong2.wav")
      self:setStatus("Clipboard empty - type code and click Import Box.")
    end
  end
end

function UIBlueprintShareDialog:onClickMiddle()
  if self.mode == "export" then
    self.mode = "import"
    self.share_code = ""
    self:refreshMode()
    return
  end

  if self.code_box.active then
    self.code_box:setActive(false)
  end
  local raw = tostring(self.code_box.text or self.share_code or "")
  self:runImport(raw)
end

function UIBlueprintShareDialog:onClickBack()
  local ui = self.ui
  local ctrl = self.controller
  self.reopen_library_on_close = false
  self:close()
  ctrl.openLibrary(ui, "blueprints")
end

function UIBlueprintShareDialog:close()
  if self.code_box and self.code_box.active then
    self.code_box:setActive(false)
  end
  UIResizable.close(self)
end

return UIBlueprintShareDialog
