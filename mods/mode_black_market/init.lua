-- Back-Alley Syndicate (id = "mode_black_market") - Mod Entry Point
-- Registers Total-Conversion Game Mode "black_market" with ModLoader.registerGameMode,
-- binds Ctrl+Shift+2 (only when active), Mods menu action, and save_pre persistence.

local MOD_ID = "mode_black_market"
local MODE_ID = "black_market"

local Engine = ModLoader.requireModFile(MOD_ID, "engine.lua")
local UISyndicatePanel = ModLoader.requireModFile(MOD_ID, "ui_syndicate.lua")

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
  local panel = u:getWindow(UISyndicatePanel)
  if panel then
    panel:close()
  end
end

local function refreshOpenWindows()
  local app = rawget(_G, "TheApp")
  local u = app and app.ui
  if not isGameplayUI(u) then return end
  local panel = u:getWindow(UISyndicatePanel)
  if panel then
    panel:refresh()
  end
end

local function toggleSyndicatePanel(ui)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not isGameplayUI(u) then return false end
  if not ModLoader.isGameModeActive or not ModLoader.isGameModeActive(MODE_ID) then
    return false
  end
  local existing = u:getWindow(UISyndicatePanel)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UISyndicatePanel(u))
  end
  return true
end

-- Wire UI callbacks into Engine
Engine.setUICallbacks({
  onStateChanged = refreshOpenWindows,
  onCloseAllDialogs = function() closeAllDialogs() end,
})

-- Install gameplay hooks (all gated by ModLoader.isGameModeActive("black_market"))
Engine.installHooks()

-- Register Total-Conversion Game Mode 2
if type(ModLoader.registerGameMode) == "function" then
  ModLoader.registerGameMode(MOD_ID, {
    id = MODE_ID,
    name = "Back-Alley Syndicate",
    short_label = "Syndicate",
    tagline = "Smuggled machines, shady drugs, bribes & Ministry Raids",
    description = "Run an underground black-market medical empire! Toggle Smuggled Surplus Gear (-40% machine cost, 65% durability, +5% Heat) and Cut-Rate Experimental Drugs (+55% cure profit, 10% side-effect risk). Bribe VIPs to Top VIP Rating, launder records, take Off-Book VIP contracts (+$3,000), sabotage rivals in The Daily Quack, buy 3 permanent Syndicate upgrades, and survive 15-day Ministry Raids if Heat hits 85%!",
    accent = { red = 166, green = 58, blue = 78 },
    hotkey = "Ctrl+Shift+2",
    order = 20,
    on_activate = function(world, hospital, ui, is_new_game)
      Engine.onActivate(world, hospital, ui, is_new_game)
    end,
    on_deactivate = function(world, ui)
      Engine.onDeactivate(world, ui)
    end,
    open_ui = function(ui, _app)
      toggleSyndicatePanel(ui)
    end,
    get_status = function(ui, world)
      return Engine.getStatus(ui, world)
    end,
  })
else
  ModLoader.log(MOD_ID, "Warning: ModLoader.registerGameMode unavailable; Back-Alley Syndicate requires updated ModLoader.")
end

-- Hotkey Ctrl+Shift+2 (active ONLY when Back-Alley Syndicate Game Mode is active)
ModLoader.registerHotkey("2", { "ctrl", "shift" }, "Back-Alley Syndicate Panel", function(ui)
  if not ModLoader.isGameModeActive or not ModLoader.isGameModeActive(MODE_ID) then
    return false
  end
  return toggleSyndicatePanel(ui)
end, { ingame_only = true, mod_id = MOD_ID })

-- Top-bar Mods menu item
ModLoader.addMenuAction("Back-Alley Syndicate (Ctrl+Shift+2)", function(ui)
  if ModLoader.isGameModeActive and ModLoader.isGameModeActive(MODE_ID) then
    toggleSyndicatePanel(ui)
  elseif type(ModLoader.openGameModesMenu) == "function" then
    ModLoader.notify(ui, "Back-Alley Syndicate is not active. Select it in Game Modes to launch!")
    ModLoader.openGameModesMenu(ui, "game")
  else
    ModLoader.notify(ui, "Back-Alley Syndicate mode is currently inactive.")
  end
end, { mod_id = MOD_ID })

-- Snapshot save before CorsixTH writes a savegame
ModLoader.on("save_pre", function()
  if ModLoader.isGameModeActive and ModLoader.isGameModeActive(MODE_ID) then
    Engine.saveStore(true)
  end
end, MOD_ID)

ModLoader.log(MOD_ID, "Back-Alley Syndicate v1.0.0 registered (Ctrl+Shift+2 when mode active).")
