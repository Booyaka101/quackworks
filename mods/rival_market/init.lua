-- Rival Hospitals & Medical Market (id = "rival_market") - Mod Entry Point
-- Wires Rivals, Contracts, UIRivalMarket, Ctrl+Shift+M hotkey, Mods menu, gameplay hooks, and save/load lifecycle.

local Rivals = ModLoader.requireModFile("rival_market", "rivals.lua")
local Contracts = ModLoader.requireModFile("rival_market", "contracts.lua")
local UIRivalMarket = ModLoader.requireModFile("rival_market", "ui_market.lua")

local MOD_ID = "rival_market"
local hooks_installed = false

-- Guard against double-processing the same in-game day or month across world_tick & wrapped hooks
local last_end_day_key = nil
local last_end_month_key = nil

local function isGameplayUI(ui)
  local app = rawget(_G, "TheApp")
  if ui == nil or not app or app.world == nil then return false end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return false end
  return not ui.map_editor
    and not (app.world.map and app.world.map.level_number == "MAP EDITOR")
end

local function refreshOpenMarket()
  local app = rawget(_G, "TheApp")
  local ui = app and app.ui
  if not isGameplayUI(ui) or not ui.getWindow then return end
  local win = ui:getWindow(UIRivalMarket)
  if win and not win.closed then
    win:refresh()
  end
end

local function closeMarketWindow(ui)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not u or not u.getWindow then return end
  local win = u:getWindow(UIRivalMarket)
  if win and not win.closed then
    win:close()
  end
end

local function toggleMarketWindow(ui)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not isGameplayUI(u) then return false end
  local existing = u:getWindow(UIRivalMarket)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIRivalMarket(u, "rivals"))
  end
  return true
end

local function advanceSimCursorAfterDay(world)
  local st = Rivals.getState(world)
  if world and world.game_date and world.game_date.plusDays then
    local nxt = world.game_date:plusDays(1)
    st.last_sim_month = nxt:monthOfGame()
    st.last_sim_day = nxt:dayOfMonth()
  else
    local m, d = Rivals.getDateTuple(world)
    st.last_sim_month = m
    st.last_sim_day = d + 1
  end
end

local function processDayTransition(world)
  if not world or (world.map and world.map.level_number == "MAP EDITOR") then return end
  local m, d = Rivals.getDateTuple(world)
  local dkey = tostring(m) .. ":" .. tostring(d)
  if last_end_day_key == dkey then return end
  last_end_day_key = dkey
  Rivals.onEndDay(world)
  Contracts.onEndDay(world)
  advanceSimCursorAfterDay(world)
end

local function processMonthTransition(world)
  if not world or (world.map and world.map.level_number == "MAP EDITOR") then return end
  local m = Rivals.getDateTuple(world)
  if last_end_month_key == m then return end
  last_end_month_key = m
  Rivals.onEndMonth(world)
  Contracts.onEndMonth(world)
  local st = Rivals.getState(world)
  st.last_sim_month = m + 1
  st.last_sim_day = 1
  Rivals.saveSnapshot(world)
end

local function installHooks()
  if hooks_installed then return end
  hooks_installed = true

  local WorldCls = rawget(_G, "World")
  local HospitalCls = rawget(_G, "Hospital")

  if WorldCls and type(WorldCls.updateSpawnDates) == "function" then
    ModLoader.wrapMethod(WorldCls, "updateSpawnDates", function(orig, self, ...)
      if Contracts.isTvCrewActive(self) and self.spawn_rate and self.spawn_rate > 0 then
        local saved_rate = self.spawn_rate
        self.spawn_rate = saved_rate * 1.15
        local ok, r1, r2, r3 = pcall(orig, self, ...)
        self.spawn_rate = saved_rate
        if not ok then error(r1, 0) end
        return r1, r2, r3
      end
      return orig(self, ...)
    end, MOD_ID)
  end

  if WorldCls and type(WorldCls.onEndDay) == "function" then
    ModLoader.wrapMethod(WorldCls, "onEndDay", function(orig, self, ...)
      local r1, r2 = orig(self, ...)
      processDayTransition(self)
      return r1, r2
    end, MOD_ID)
  end

  if WorldCls and type(WorldCls.onEndMonth) == "function" then
    ModLoader.wrapMethod(WorldCls, "onEndMonth", function(orig, self, ...)
      local ended = orig(self, ...)
      if not ended then
        processMonthTransition(self)
      end
      return ended
    end, MOD_ID)
  end

  if HospitalCls and type(HospitalCls.updateCuredCounts) == "function" then
    ModLoader.wrapMethod(HospitalCls, "updateCuredCounts", function(orig, self, patient, ...)
      local r1, r2 = orig(self, patient, ...)
      Contracts.onPatientCured(self, patient)
      return r1, r2
    end, MOD_ID)
  end

  if HospitalCls and type(HospitalCls.humanoidDeath) == "function" then
    ModLoader.wrapMethod(HospitalCls, "humanoidDeath", function(orig, self, patient, ...)
      local r1, r2 = orig(self, patient, ...)
      Contracts.onPatientDeath(self, patient)
      return r1, r2
    end, MOD_ID)
  end
end

-- Register UI refresh callback
Rivals.setStateChangedCallback(refreshOpenMarket)

-- Install gameplay method hooks
installHooks()

-- Lifecycle events
ModLoader.on("world_created", function(world)
  if world and world.ui and ModLoader.isMapEditor(world.ui) then return end
  if world and world.map and world.map.level_number == "MAP EDITOR" then return end
  last_end_day_key = nil
  last_end_month_key = nil
  Rivals.onWorldCreated(world)
  Contracts.generateOffers(world, false, true)
end, MOD_ID)

ModLoader.on("world_loaded", function(world)
  if world and world.ui and ModLoader.isMapEditor(world.ui) then return end
  if world and world.map and world.map.level_number == "MAP EDITOR" then return end
  last_end_day_key = nil
  last_end_month_key = nil
  Rivals.onWorldLoaded(world)
  local st = Rivals.getState(world)
  local m, d = Rivals.getDateTuple(world)
  st.last_sim_month = m
  st.last_sim_day = d
  if #st.offers == 0 then
    Contracts.generateOffers(world, false, false)
  end
end, MOD_ID)

ModLoader.on("world_exited", function()
  closeMarketWindow()
  last_end_day_key = nil
  last_end_month_key = nil
  Rivals.onWorldExited()
end, MOD_ID)

ModLoader.on("save_pre", function(app)
  closeMarketWindow(app and app.ui)
  local world = app and app.world
  if world and not (world.map and world.map.level_number == "MAP EDITOR") then
    Rivals.saveSnapshot(world)
  end
end, MOD_ID)

-- Fallback date-change detector on world_tick (catches time jumps if onEndDay/onEndMonth were bypassed)
ModLoader.on("world_tick", function(world)
  if not world or (world.map and world.map.level_number == "MAP EDITOR") then return end
  local st = Rivals.getState(world)
  local m, d = Rivals.getDateTuple(world)
  if st.last_sim_month and m > st.last_sim_month then
    last_end_month_key = m - 1
    Rivals.onEndMonth(world)
    Contracts.onEndMonth(world)
    st.last_sim_month = m
    st.last_sim_day = d
    Rivals.saveSnapshot(world)
  elseif st.last_sim_month == m and st.last_sim_day and d > st.last_sim_day then
    last_end_day_key = tostring(m) .. ":" .. tostring(d - 1)
    Rivals.onEndDay(world)
    Contracts.onEndDay(world)
    st.last_sim_day = d
  end
end, MOD_ID)

-- Hotkey: Ctrl+Shift+M
ModLoader.registerHotkey("m", { "ctrl", "shift" }, "Rival Hospitals & Market", function(ui)
  return toggleMarketWindow(ui)
end, { ingame_only = true, mod_id = MOD_ID })

-- Mods menu action
ModLoader.addMenuAction("Rival Market (Ctrl+Shift+M)", function(ui)
  toggleMarketWindow(ui)
end, { mod_id = MOD_ID })

ModLoader.log(MOD_ID, "Rival Hospitals & Medical Market initialized (Ctrl+Shift+M).")

return {
  Rivals = Rivals,
  Contracts = Contracts,
  UIRivalMarket = UIRivalMarket,
  toggle = toggleMarketWindow,
}
