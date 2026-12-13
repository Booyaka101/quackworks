-- 911 Trauma Command ("DEFCON ER") - Mod Entry Point
-- Registers Total-Conversion Game Mode "trauma_911" via ModLoader.registerGameMode,
-- binds Ctrl+Shift+1 hotkey (active mode only), Mods menu entry, and lifecycle callbacks.

local Engine = ModLoader.requireModFile("mode_trauma_911", "engine.lua")
local TraumaUI = ModLoader.requireModFile("mode_trauma_911", "ui_trauma.lua")
local UITraumaPanel = TraumaUI.UITraumaPanel

local MOD_ID = "mode_trauma_911"
local MODE_ID = "trauma_911"

local function isGameplayUI(ui)
  if ui == nil or not TheApp or TheApp.world == nil then return false end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return false end
  return not ui.map_editor
    and not (TheApp.world.map and TheApp.world.map.level_number == "MAP EDITOR")
end

local function closeTraumaDialogs(ui)
  local u = ui or (rawget(_G, "TheApp") and TheApp.ui)
  if not u or not u.getWindow then return end
  local panel = u:getWindow(UITraumaPanel)
  if panel then
    panel:close()
  end
end

local function refreshTraumaPanel()
  local u = rawget(_G, "TheApp") and TheApp.ui
  if not isGameplayUI(u) then return end
  local panel = u:getWindow(UITraumaPanel)
  if panel and not panel.closed then
    panel:refresh()
  end
end

local function openOrToggleTraumaPanel(ui)
  local u = ui or (rawget(_G, "TheApp") and TheApp.ui)
  if not isGameplayUI(u) then return false end
  if not Engine.isActive() then return false end

  local existing = u:getWindow(UITraumaPanel)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UITraumaPanel(u))
  end
  return true
end

Engine.setUICallbacks({
  onStateChanged = refreshTraumaPanel,
  onCloseAllDialogs = closeTraumaDialogs,
})

Engine.installHooks()

if ModLoader.registerGameMode then
  ModLoader.registerGameMode(MOD_ID, {
    id = MODE_ID,
    name = "911 Trauma Command",
    short_label = "911 ER",
    tagline = "Disaster waves, Golden Hour bonuses & DEFCON triage",
    description = "Every 18-26 days a 911 Disaster Wave floods your ER with low-HP trauma victims (30-55% HP). Cure fast for up to 2.5x Golden Hour payouts, deploy DEFCON protocols (Divert Ambulances, Adrenaline Surge, Code Blue Airlift), and prevent Code Blue malpractice deaths!",
    accent = { red = 212, green = 62, blue = 70 },
    hotkey = "Ctrl+Shift+1",
    order = 10,
    on_activate = Engine.onActivate,
    on_deactivate = Engine.onDeactivate,
    open_ui = function(ui)
      openOrToggleTraumaPanel(ui)
    end,
    get_status = function()
      local st = Engine.getState()
      if not st or not Engine.isActive() then
        return { text = "911 ER", alert = false }
      end
      if (st.airlift_days_left or 0) > 0 then
        return { text = string.format("911 W%d +SPD", st.wave or 0), alert = "active" }
      end
      local victims = Engine.getActiveVictimCount()
      if victims > 0 or (st.days_until_wave or 99) <= 3 then
        return { text = string.format("911 W%d %dd", st.wave or 0, st.days_until_wave or 0), alert = "danger" }
      end
      return { text = string.format("911 W%d (%dd)", st.wave or 0, st.days_until_wave or 0), alert = "warn" }
    end,
  })
end

-- Ctrl+Shift+1 hotkey (only consumes keypress when 911 Trauma Command is active)
ModLoader.registerHotkey("1", { "ctrl", "shift" }, "911 Trauma Command HQ", function(ui)
  if not ModLoader.isGameModeActive or not ModLoader.isGameModeActive(MODE_ID) then
    return false
  end
  return openOrToggleTraumaPanel(ui)
end, { ingame_only = true, mod_id = MOD_ID })

-- Mods menu action
ModLoader.addMenuAction("911 Trauma Command (Ctrl+Shift+1)", function(ui)
  if ModLoader.isGameModeActive and ModLoader.isGameModeActive(MODE_ID) then
    openOrToggleTraumaPanel(ui)
  elseif ModLoader.openGameModesMenu then
    ModLoader.openGameModesMenu(ui, "game")
  elseif ui then
    ModLoader.notify(ui, "Select 911 Trauma Command in the Game Modes menu to play.")
  end
end, { mod_id = MOD_ID })
