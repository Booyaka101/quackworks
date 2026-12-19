-- Hospital Director QoL (director_qol) - Main Entry Point
-- Registers hooks, F8 hotkey, Mods menu item, and lifecycle events via ModLoader.

local state = ModLoader.requireModFile("director_qol", "state.lua")
local casebook_bulk = ModLoader.requireModFile("director_qol", "casebook_bulk.lua")
local handyman_ai = ModLoader.requireModFile("director_qol", "handyman_ai.lua")
local policies = ModLoader.requireModFile("director_qol", "policies.lua")
local triage = ModLoader.requireModFile("director_qol", "triage.lua")
local alerts_audio = ModLoader.requireModFile("director_qol", "alerts_audio.lua")
local analytics = ModLoader.requireModFile("director_qol", "analytics.lua")
local UIDirectorDashboard = ModLoader.requireModFile("director_qol", "dashboard_dialog.lua")
local dock_cards = ModLoader.requireModFile("director_qol", "dock_cards.lua")
local town_map_plus = ModLoader.requireModFile("director_qol", "town_map_plus.lua")
local room_badges = ModLoader.requireModFile("director_qol", "room_badges.lua")
local epidemic_radar = ModLoader.requireModFile("director_qol", "epidemic_radar.lua")
local architect = ModLoader.requireModFile("director_qol", "architect.lua")

-- Load persisted settings immediately
state.load()

-- Install class method hooks (fault-isolated and save-safe via ModLoader.wrapMethod)
casebook_bulk.installHooks()
handyman_ai.installHooks()
policies.installHooks()
alerts_audio.installHooks()
epidemic_radar.installHooks()
architect.installHooks()
room_badges.install()

-- Open or toggle the Hospital Director Dashboard (F8, Mods menu, Quick-Bar, or Policy card)
local function openDashboard(ui, initial_tab)
  if not ui or (ModLoader.isMapEditor and ModLoader.isMapEditor(ui)) or ui.map_editor or not ui.hospital then
    return false
  end
  local existing = ui:getWindow(UIDirectorDashboard)
  if existing then
    if initial_tab and existing.active_tab ~= initial_tab and existing.selectTab then
      existing:selectTab(initial_tab)
      return true
    end
    existing:close()
    return true
  end
  ModLoader.openWindow(ui, UIDirectorDashboard(ui, initial_tab))
  return true
end

local function toggleDashboard(ui)
  return openDashboard(ui, nil)
end

-- Install native base-game docked cards (UIPatient, UIMachine, UIPolicy, UITownMap)
dock_cards.install(openDashboard)
town_map_plus.install(openDashboard)

-- Count unbuilt cure/diagnosis rooms with active patients currently waiting (#3132 HUD alert)
local function countActiveUnbuiltRooms(hosp)
  if not hosp then
    return 0
  end
  local unbuilt = analytics.getUnbuiltCureRooms(hosp)
  local waiting_rooms = 0
  for _, item in ipairs(unbuilt) do
    if (item.patient_count or 0) > 0 and item.missing_rooms and #item.missing_rooms > 0 then
      waiting_rooms = waiting_rooms + 1
    end
  end
  return waiting_rooms
end

if ModLoader and ModLoader.registerHudPill then
  ModLoader.registerHudPill(state.MOD_ID, {
    id = "director",
    label = "Director",
    order = 20,
    get_text = function(ui, world)
      local hosp = (ui and ui.hospital) or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local n = countActiveUnbuiltRooms(hosp)
      if n > 0 then
        return string.format("! %d Unbuilt", n)
      end
      return "Director"
    end,
    get_alert = function(ui, world)
      local hosp = (ui and ui.hospital) or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local n = countActiveUnbuiltRooms(hosp)
      if n > 0 then
        return "danger"
      end
      return false
    end,
    tooltip = function(ui, world)
      local hosp = (ui and ui.hospital) or (world and world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local n = countActiveUnbuiltRooms(hosp)
      if n > 0 then
        return string.format("Alert: %s with patients waiting - Click to open Unbuilt Cures (Ctrl+F8)",
          state.plural(n, "unbuilt room"))
      end
      return "Open Hospital Director Dashboard (Ctrl+F8)"
    end,
    on_click = function(ui)
      openDashboard(ui, "unbuilt")
    end,
  })
end

ModLoader.registerHotkey("f8", { "ctrl" }, "Hospital Director Dashboard", function(ui)
  return toggleDashboard(ui)
end, { ingame_only = true })

ModLoader.addMenuAction("Hospital Director Dashboard (Ctrl+F8)", function(ui)
  toggleDashboard(ui)
end)

-- Fresh level starts should not inherit handyman zones from an earlier playthrough
ModLoader.on("world_created", function(world)
  if not world or (world.ui and world.ui.map_editor) then
    return
  end
  architect.applyRulesToWorld(world)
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
  architect.applyRulesToWorld(world)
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
  policies.reset()
  epidemic_radar.reset()
  architect.reset()
  alerts_audio.resetWorldState()
end, state.MOD_ID)

-- Periodic world_tick checks: Traffic/Triage, Auto-Replace/Uncurable, Auto-Hire, Epidemic Radar, Auto-Training
ModLoader.on("world_tick", function(world)
  if not world then
    return
  end
  alerts_audio.onWorldTick()
  triage.onWorldTick(world)
  policies.onWorldTick(world)
  architect.onWorldTick(world)
  if state.data.policies.epidemic_radar and world.tick_count and (world.tick_count % 30 == 0) then
    epidemic_radar.ensureRadarOpen(world)
  end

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

ModLoader.log(state.MOD_ID, "Hospital Director QoL initialized (Ctrl+F8 Dashboard, Bulk Casebook, Traffic/Triage, Auto-Pause, Audio QoL).")
