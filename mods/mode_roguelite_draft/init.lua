-- Roguelite Draft Climb (id = "mode_roguelite_draft") - Mod Entry Point
-- Registers Game Mode "roguelite_draft" via ModLoader.registerGameMode, wires Engine,
-- UIRoguelitePanel / UIRogueliteDraft, Ctrl+Shift+4 hotkey, Mods menu & save lifecycle.

local Engine = ModLoader.requireModFile("mode_roguelite_draft", "engine.lua")
local UI = ModLoader.requireModFile("mode_roguelite_draft", "ui_draft.lua")
local UIRoguelitePanel = UI.UIRoguelitePanel
local UIRogueliteDraft = UI.UIRogueliteDraft

local MOD_ID = "mode_roguelite_draft"
local MODE_ID = "roguelite_draft"

local function isGameplayUI(ui)
  local app = rawget(_G, "TheApp")
  if ui == nil or not app or app.world == nil then return false end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return false end
  return not ui.map_editor
    and not (app.world.map and app.world.map.level_number == "MAP EDITOR")
end

local function closeAllDialogs(ui)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not u or not u.getWindow then return end
  local draft = u:getWindow(UIRogueliteDraft)
  if draft then
    draft.suppress_reopen = true
    draft:close()
  end
  local panel = u:getWindow(UIRoguelitePanel)
  if panel then
    panel:close()
  end
end

local function refreshOpenWindows()
  local app = rawget(_G, "TheApp")
  local u = app and app.ui
  if not isGameplayUI(u) then return end
  local panel = u:getWindow(UIRoguelitePanel)
  if panel and not panel.closed then
    panel:refresh()
  end
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
end

local function openDraftDialog(ui, is_test_mode, header_text)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not isGameplayUI(u) or not Engine.isModeActive() then return false end

  local panel = u:getWindow(UIRoguelitePanel)
  local reopen_panel = panel ~= nil
  if panel then
    panel:close()
  end
  local existing = u:getWindow(UIRogueliteDraft)
  if existing then
    reopen_panel = reopen_panel or existing.reopen_panel
    existing.suppress_reopen = true
    existing:close()
  end

  local st = Engine.getState()
  if is_test_mode == nil then
    is_test_mode = not (st and st.pending_drafts and #st.pending_drafts > 0)
  end
  ModLoader.openWindow(u, UIRogueliteDraft(u, is_test_mode, header_text, reopen_panel))
  return true
end

local function toggleRoguelitePanel(ui)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not isGameplayUI(u) or not Engine.isModeActive() then return false end

  local draft = u:getWindow(UIRogueliteDraft)
  if draft then
    draft.suppress_reopen = true
    draft:close()
  end
  local existing = u:getWindow(UIRoguelitePanel)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIRoguelitePanel(u))
  end
  return true
end

local function openModeUI(ui, app)
  local u = ui or (app and app.ui)
  if not isGameplayUI(u) or not Engine.isModeActive() then return false end
  local st = Engine.getState()
  if st and st.pending_drafts and #st.pending_drafts > 0 then
    local existing_panel = u:getWindow(UIRoguelitePanel)
    if existing_panel then
      existing_panel:refresh()
      return true
    end
  end
  local existing = u:getWindow(UIRoguelitePanel)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIRoguelitePanel(u))
  end
  return true
end

Engine.setUICallbacks({
  onStateChanged = refreshOpenWindows,
  onOpenDraft = openDraftDialog,
  onCloseAllDialogs = closeAllDialogs,
})

Engine.installHooks()
ModLoader.on("app_init", function()
  Engine.installHooks()
end, MOD_ID)

if ModLoader.registerGameMode then
  ModLoader.registerGameMode(MOD_ID, {
    id = MODE_ID,
    name = "Roguelite Draft Climb",
    short_label = "Roguelite",
    tagline = "Locked tech tree, Pack Drafts & Relics",
    description = "Start with only GP Office, Staff Room, and Toilets unlocked.\n"
      .. "Patient waves strictly match your unlocked rooms so you never face impossible diseases.\n"
      .. "Draft 1 of 3 Department Packs at run start, on every Stage Clear (10, 15, 20... cures), "
      .. "or every 35 days (1 reroll per draft), plus 8 game-changing Relics every 2nd Stage!",
    accent = { red = 138, green = 94, blue = 186 },
    hotkey = "Ctrl+Shift+4",
    order = 40,
    on_activate = function(world, hospital, ui, is_new_game)
      Engine.installHooks()
      Engine.onActivate(world, hospital, ui, is_new_game)
    end,
    on_deactivate = function(world, ui)
      Engine.onDeactivate(world, ui)
    end,
    open_ui = openModeUI,
    get_status = Engine.getModeStatus,
  })
end

ModLoader.registerHotkey("4", { "ctrl", "shift" }, "Roguelite Draft Panel", function(ui)
  if not Engine.isModeActive() then return false end
  return toggleRoguelitePanel(ui)
end, { ingame_only = true })

ModLoader.addMenuAction("Roguelite Draft Climb (Ctrl+Shift+4)", function(ui)
  if Engine.isModeActive() then
    toggleRoguelitePanel(ui)
  elseif ModLoader.openGameModesMenu then
    ModLoader.openGameModesMenu(ui)
  end
end)

ModLoader.on("save_pre", function()
  local app = rawget(_G, "TheApp")
  local u = app and app.ui
  if u and u.getWindow then
    local draft = u:getWindow(UIRogueliteDraft)
    if draft then
      draft.suppress_reopen = true
    end
  end
  if Engine.isModeActive() then
    Engine.saveStore(true)
  end
end, MOD_ID)

ModLoader.on("save_post", function()
  if Engine.isModeActive() then
    refreshOpenWindows()
  end
end, MOD_ID)

ModLoader.log(MOD_ID, "Roguelite Draft Climb v1.0.0 registered (Ctrl+Shift+4 when mode active).")
