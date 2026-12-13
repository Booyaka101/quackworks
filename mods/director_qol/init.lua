-- Hospital Director QoL (director_qol) - Main Entry Point
-- Registers hooks, F8 hotkey, Mods menu item, and lifecycle events via ModLoader.

local state = ModLoader.requireModFile("director_qol", "state.lua")
local casebook_bulk = ModLoader.requireModFile("director_qol", "casebook_bulk.lua")
local handyman_ai = ModLoader.requireModFile("director_qol", "handyman_ai.lua")
local policies = ModLoader.requireModFile("director_qol", "policies.lua")
local triage = ModLoader.requireModFile("director_qol", "triage.lua")
local alerts_audio = ModLoader.requireModFile("director_qol", "alerts_audio.lua")
local UIDirectorDashboard = ModLoader.requireModFile("director_qol", "dashboard_dialog.lua")

-- Load persisted settings immediately
state.load()

-- Install class method hooks (fault-isolated and save-safe via ModLoader.wrapMethod)
casebook_bulk.installHooks()
handyman_ai.installHooks()
policies.installHooks()
alerts_audio.installHooks()

-- Toggle the Hospital Director Dashboard (F8 or Mods menu)
local function toggleDashboard(ui)
  if not ui or (ModLoader.isMapEditor and ModLoader.isMapEditor(ui)) or ui.map_editor or not ui.hospital then
    return false
  end
  local existing = ui:getWindow(UIDirectorDashboard)
  if existing then
    existing:close()
    return true
  end
  ModLoader.openWindow(ui, UIDirectorDashboard(ui))
  return true
end

ModLoader.registerHotkey("f8", nil, "Hospital Director Dashboard", function(ui)
  return toggleDashboard(ui)
end, { ingame_only = true })

ModLoader.addMenuAction("Hospital Director Dashboard (F8)", function(ui)
  toggleDashboard(ui)
end)

-- Fresh level starts should not inherit handyman zones from an earlier playthrough
ModLoader.on("world_created", function(world)
  if not world or (world.ui and world.ui.map_editor) then
    return
  end
  local hosp = world:getLocalPlayerHospital()
  if hosp then
    state.clearHospitalZones(hosp)
  end
end, state.MOD_ID)

-- Restore saved handyman parcel zones on savegame load (respecting native parcelNr)
ModLoader.on("world_loaded", function(world)
  if not world or (world.ui and world.ui.map_editor) then
    return
  end
  local hosp = world:getLocalPlayerHospital()
  if hosp then
    state.restoreHandymanZones(hosp)
  end
end, state.MOD_ID)

-- Keep ModData handyman zones synced right before saving
ModLoader.on("save_pre", function(app)
  local world = app and app.world
  if not world then
    return
  end
  local hosp = world:getLocalPlayerHospital()
  if hosp then
    state.syncHandymanZonesFromHospital(hosp)
  end
end, state.MOD_ID)

-- Reset per-level transient state when leaving a world
ModLoader.on("world_exited", function()
  state.resetRuntime()
  triage.reset()
  alerts_audio.resetWorldState()
end, state.MOD_ID)

-- Periodic world_tick checks: Traffic/Triage (~60 ticks), Auto-Pause tick clock, Auto-Training (~120 ticks)
ModLoader.on("world_tick", function(world)
  if not world then
    return
  end
  alerts_audio.onWorldTick()
  triage.onWorldTick(world)

  if not state.data.policies.auto_training then
    return
  end
  state.runtime.auto_train_tick = state.runtime.auto_train_tick + 1
  if state.runtime.auto_train_tick < 120 then
    return
  end
  state.runtime.auto_train_tick = 0
  local hosp = world:getLocalPlayerHospital()
  if hosp then
    policies.runAutoTraining(hosp)
  end
end, state.MOD_ID)

ModLoader.log(state.MOD_ID, "Hospital Director QoL initialized (F8 Dashboard, Bulk Casebook, Traffic/Triage, Auto-Pause, Audio QoL).")
