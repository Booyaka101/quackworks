-- Chief Surgeon RPG (id = "mode_chief_rpg") - Mod Entry Point
-- Registers Total-Conversion Game Mode "chief_rpg", hotkey, menu action, and lifecycle hooks.

local Engine = ModLoader.requireModFile("mode_chief_rpg", "engine.lua")
local UIChiefPanel = ModLoader.requireModFile("mode_chief_rpg", "ui_chief.lua")

local MOD_ID = "mode_chief_rpg"
local MODE_ID = "chief_rpg"

local function isGameplayUI(ui)
  if not ui or not TheApp or not TheApp.world then return false end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return false end
  return not ui.map_editor
end

local function closePanel(ui)
  local u = ui or (TheApp and TheApp.ui)
  if not u or not u.getWindow then return end
  local win = u:getWindow(UIChiefPanel)
  if win then
    win:close()
  end
end

local function refreshPanel()
  local u = TheApp and TheApp.ui
  if not isGameplayUI(u) then return end
  local win = u:getWindow(UIChiefPanel)
  if win and not win.closed then
    win:refresh()
  end
end

local function toggleChiefPanel(ui)
  local u = ui or (TheApp and TheApp.ui)
  if not isGameplayUI(u) then return false end
  if not ModLoader.isGameModeActive(MODE_ID) then
    return false
  end
  local existing = u:getWindow(UIChiefPanel)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIChiefPanel(u))
  end
  return true
end

Engine.setUICallbacks({
  onStateChanged = refreshPanel,
  onOpenPanel = function(ui)
    toggleChiefPanel(ui)
  end,
  onClosePanel = closePanel,
})

Engine.installHooks()

ModLoader.registerGameMode(MOD_ID, {
  id = MODE_ID,
  name = "Chief Surgeon RPG",
  short_label = "Chief RPG",
  tagline = "Play as a hero Doctor: XP, levels, skill tree and active powers",
  description = "Become your hospital's Chief Surgeon! Your hero doctor spawns at the hospital entrance, never quits, and earns XP from diagnosing (+15), curing (+35), surgery (+50), research (+10), and teaching juniors (+20). Level from Lv 1 to Lv 20 to unlock ranks from Intern to Medical Legend and invest Skill Points across Diagnostician, Master Surgeon, and Commander branches with 3 active cooldown abilities.",
  accent = { red = 62, green = 166, blue = 224 },
  hotkey = "Ctrl+Shift+3",
  order = 30,
  on_activate = function(world, hospital, ui, is_new_game)
    Engine.onActivate(world, hospital, ui, is_new_game)
  end,
  on_deactivate = function(world, ui)
    Engine.onDeactivate(world, ui)
  end,
  open_ui = function(ui)
    toggleChiefPanel(ui)
  end,
  get_status = function()
    if not ModLoader.isGameModeActive(MODE_ID) then
      return nil
    end
    local st = Engine.getState()
    local sp = st.skill_points or 0
    if sp > 0 then
      return {
        text = string.format("Chief Lv%d (+%d SP)", st.level or 1, sp),
        alert = "gold",
      }
    end
    local mir = (st.active_timers and st.active_timers.miracle_diagnosis) or 0
    local shf = (st.active_timers and st.active_timers.shift_24h) or 0
    if mir > 0 or shf > 0 then
      return {
        text = string.format("Chief Lv%d!", st.level or 1),
        alert = "active",
      }
    end
    return {
      text = string.format("Chief Lv%d", st.level or 1),
      alert = "active",
    }
  end,
})

ModLoader.registerHotkey("3", { "ctrl", "shift" }, "Chief Surgeon RPG Panel", function(ui)
  if not ModLoader.isGameModeActive(MODE_ID) then
    return false
  end
  return toggleChiefPanel(ui)
end, { ingame_only = true, mod_id = MOD_ID })

ModLoader.addMenuAction("Chief Surgeon RPG (Ctrl+Shift+3)", function(ui)
  if not ModLoader.isGameModeActive(MODE_ID) then
    if ModLoader.openGameModesMenu then
      ModLoader.openGameModesMenu(ui, "game")
    else
      ModLoader.notify(ui, "Activate Chief Surgeon RPG from Game Modes Hub first.")
    end
    return
  end
  toggleChiefPanel(ui)
end, { mod_id = MOD_ID })

ModLoader.on("tick", function(app, world, ui)
  if not ModLoader.isGameModeActive(MODE_ID) then return end
  Engine.onTick(app, world, ui)
end, MOD_ID)

ModLoader.on("save_pre", function(app)
  if not ModLoader.isGameModeActive(MODE_ID) then return end
  Engine.saveSnapshot(app and app.world)
end, MOD_ID)

ModLoader.on("world_exited", function(world, app)
  Engine.onDeactivate(world, app and app.ui)
end, MOD_ID)

ModLoader.log(MOD_ID, "Chief Surgeon RPG v1.0.0 registered (Ctrl+Shift+3 when active).")
