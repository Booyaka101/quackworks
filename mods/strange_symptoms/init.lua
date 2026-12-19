-- Strange Symptoms (id = "strange_symptoms") - Mod Entry Point
-- Registers 6 original 1997-style multi-stage diseases in TheApp.diseases, hooks level init /
-- spawning / discovery / Casebook dock card, and wires Ctrl+Shift+D + Mods menu + HUD pill.

local Diseases = ModLoader.requireModFile("strange_symptoms", "diseases.lua")
local Engine = ModLoader.requireModFile("strange_symptoms", "engine.lua")
local UI = ModLoader.requireModFile("strange_symptoms", "ui_diseases.lua")
local UIModDiseases = UI.UIModDiseases
local UICasebookExpansionCard = UI.UICasebookExpansionCard

local MOD_ID = "strange_symptoms"
local hooks_installed = false

local function isGameplayUI(ui)
  local app = rawget(_G, "TheApp")
  if ui == nil or not app or app.world == nil then return false end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return false end
  return not ui.map_editor
    and not (app.world.map and app.world.map.level_number == "MAP EDITOR")
end

local function closeDiseasesWindow(ui)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not u or not u.getWindow then return end
  local win = u:getWindow(UIModDiseases)
  if win and not win.closed then
    win:close()
  end
end

local function toggleDiseasesWindow(ui, disease_id)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not isGameplayUI(u) then return false end
  local existing = u:getWindow(UIModDiseases)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIModDiseases(u, disease_id))
  end
  return true
end

local function installHooks()
  if hooks_installed then return end
  hooks_installed = true

  local WorldCls = rawget(_G, "World")
  local HospitalCls = rawget(_G, "Hospital")
  local ResearchCls = rawget(_G, "ResearchDepartment")
  local UICasebookCls = rawget(_G, "UICasebook")

  -- Inject level_config.expertise / visuals_available entries BEFORE World:initLevel or Hospital:Hospital runs
  if WorldCls and type(WorldCls.initLevel) == "function" then
    ModLoader.wrapMethod(WorldCls, "initLevel", function(orig, self, app, avail_rooms, ...)
      Engine.registerDiseases(app)
      Engine.ensureLevelConfigEntries(self)
      return orig(self, app, avail_rooms, ...)
    end, MOD_ID)
  end

  if HospitalCls and type(HospitalCls.Hospital) == "function" then
    ModLoader.wrapMethod(HospitalCls, "Hospital", function(orig, self, world, ...)
      Engine.registerDiseases(world and world.app)
      Engine.ensureLevelConfigEntries(world)
      return orig(self, world, ...)
    end, MOD_ID)
  end

  -- Respect per-disease enable toggles when spawning regular patients
  if WorldCls and type(WorldCls.spawnPatient) == "function" then
    ModLoader.wrapMethod(WorldCls, "spawnPatient", function(orig, self, hospital, ...)
      local filtered = Engine.buildFilteredAvailableDiseases(self.available_diseases)
      if filtered then
        local saved = self.available_diseases
        self.available_diseases = filtered
        local ok, r1, r2 = pcall(orig, self, hospital, ...)
        self.available_diseases = saved
        if not ok then error(r1, 0) end
        return r1, r2
      end
      return orig(self, hospital, ...)
    end, MOD_ID)
  end

  -- Respect per-disease enable toggles when picking random emergencies
  if HospitalCls and type(HospitalCls.createEmergency) == "function" then
    ModLoader.wrapMethod(HospitalCls, "createEmergency", function(orig, self, emergency, ...)
      if not emergency and self.world and self.world.available_diseases then
        local filtered = Engine.buildFilteredAvailableDiseases(self.world.available_diseases)
        if filtered then
          local saved = self.world.available_diseases
          self.world.available_diseases = filtered
          local ok, r1, r2 = pcall(orig, self, emergency, ...)
          self.world.available_diseases = saved
          if not ok then error(r1, 0) end
          return r1, r2
        end
      end
      return orig(self, emergency, ...)
    end, MOD_ID)
  end

  -- Emit "gazette_news" when a Strange Symptoms disease is first discovered
  if ResearchCls and type(ResearchCls.discoverDisease) == "function" then
    ModLoader.wrapMethod(ResearchCls, "discoverDisease", function(orig, self, disease, ...)
      local r1, r2 = orig(self, disease, ...)
      Engine.onDiseaseDiscovered(self, disease)
      local u = self.hospital and self.hospital.world and self.hospital.world.ui
      if u and u.getWindow then
        local codex = u:getWindow(UIModDiseases)
        if codex and not codex.closed and codex.refresh then
          codex:refresh()
        end
      end
      if ModLoader and type(ModLoader.refreshHudBar) == "function" then
        ModLoader.refreshHudBar()
      end
      return r1, r2
    end, MOD_ID)
  end

  -- Keep docked UICasebookExpansionCard synced when user scrolls diseases in UICasebook
  if UICasebookCls and type(UICasebookCls.updateIcons) == "function" then
    ModLoader.wrapMethod(UICasebookCls, "updateIcons", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      local u = self.ui
      if u and u.getWindow then
        local card = u:getWindow(UICasebookExpansionCard)
        if card and not card.closed and card.syncFromHost then
          card:syncFromHost(self, u)
        end
      end
      return r1, r2
    end, MOD_ID)
  end
end

-- Register diseases on app_init (and defensively right now if TheApp.diseases is already up)
ModLoader.on("app_init", function(app)
  Engine.registerDiseases(app)
end, MOD_ID)

Engine.loadSettings()
Engine.registerDiseases(rawget(_G, "TheApp"))
installHooks()

-- Lifecycle events
ModLoader.on("world_created", function(world)
  if not world or (world.map and world.map.level_number == "MAP EDITOR") then return end
  Engine.syncWorld(world)
end, MOD_ID)

ModLoader.on("world_loaded", function(world)
  if not world or (world.map and world.map.level_number == "MAP EDITOR") then return end
  Engine.syncWorld(world)
end, MOD_ID)

ModLoader.on("world_exited", function()
  closeDiseasesWindow()
end, MOD_ID)

ModLoader.on("save_pre", function(app)
  closeDiseasesWindow(app and app.ui)
end, MOD_ID)

-- Hotkey: Ctrl+Shift+D
ModLoader.registerHotkey("d", { "ctrl", "shift" }, "Strange Symptoms Codex", function(ui)
  return toggleDiseasesWindow(ui)
end, { ingame_only = true, mod_id = MOD_ID })

-- Mods menu action
ModLoader.addMenuAction("Strange Symptoms (Ctrl+Shift+D)", function(ui)
  toggleDiseasesWindow(ui)
end, { mod_id = MOD_ID })

-- Dock Multi-Stage Cure Guide card cleanly onto the right of UICasebook
if type(ModLoader.attachDockCard) == "function" then
  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UICasebook",
    side = "right",
    gap = 8,
    min_screen_width = 860,
    can_dock = function(host_win, ui)
      return host_win and not host_win.closed and ui and ui.hospital ~= nil and isGameplayUI(ui)
    end,
    create_card = function(host_win, ui)
      return UICasebookExpansionCard(ui, host_win)
    end,
    sync_card = function(card, host_win, ui)
      if card and not card.closed and card.syncFromHost then
        card:syncFromHost(host_win, ui)
      end
    end,
  })
end

-- Quick-Bar Pill ("Diseases", order = 45)
if type(ModLoader.registerHudPill) == "function" then
  ModLoader.registerHudPill(MOD_ID, {
    id = "diseases",
    label = "Diseases",
    order = 45,
    get_text = function(ui, world)
      if not world then return "Diseases" end
      local hosp = (ui and ui.hospital) or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local sum = Engine.getCodexSummary(world, hosp)
      if sum.discovered_count > 0 then
        return string.format("Diseases (%d of %d)", sum.discovered_count, sum.total_count)
      end
      return "Diseases"
    end,
    get_alert = function(ui, world)
      if not world then return false end
      local hosp = (ui and ui.hospital) or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local sum = Engine.getCodexSummary(world, hosp)
      if sum.discovered_count > 0 then
        return "active"
      end
      return false
    end,
    tooltip = function(ui, world)
      if not world then
        return "Open Strange Symptoms Codex (Ctrl+Shift+D)"
      end
      local hosp = (ui and ui.hospital) or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      local sum = Engine.getCodexSummary(world, hosp)
      return ModLoader.sanitizeFont01V(string.format(
        "Strange Symptoms (Ctrl+Shift+D): %d active on level, %d of %d discovered, %d enabled",
        sum.active_count, sum.discovered_count, sum.total_count, sum.enabled_count
      ))
    end,
    on_click = function(ui)
      toggleDiseasesWindow(ui)
    end,
  })
end

ModLoader.log(MOD_ID, "Strange Symptoms initialized (6 multi-stage conditions, Ctrl+Shift+D).")

return {
  Diseases = Diseases,
  Engine = Engine,
  UIModDiseases = UIModDiseases,
  UICasebookExpansionCard = UICasebookExpansionCard,
  toggle = toggleDiseasesWindow,
}
