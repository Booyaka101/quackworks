-- Rival Hospitals & Medical Market (id = "rival_market") - Mod Entry Point
-- Wires Rivals, Contracts, UIRivalMarket, Ctrl+Shift+M hotkey, Mods menu, gameplay hooks, and save/load lifecycle.

local Rivals = ModLoader.requireModFile("rival_market", "rivals.lua")
local Contracts = ModLoader.requireModFile("rival_market", "contracts.lua")
local Gazette = ModLoader.requireModFile("rival_market", "gazette.lua")
local UIRivalMarket = ModLoader.requireModFile("rival_market", "ui_market.lua")
local UIGazette = ModLoader.requireModFile("rival_market", "ui_gazette.lua")
local Docks = ModLoader.requireModFile("rival_market", "ui_docks.lua")
local UIRivalProgressCard = Docks.UIRivalProgressCard
local UIRivalResearchCard = Docks.UIRivalResearchCard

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
  local gaz = ui:getWindow(UIGazette)
  if gaz and not gaz.closed then
    gaz:refresh()
  end
  local prog_card = ui:getWindow(UIRivalProgressCard)
  if prog_card and not prog_card.closed then
    prog_card:syncWithHost(prog_card.host_win, ui)
  end
  local rsch_card = ui:getWindow(UIRivalResearchCard)
  if rsch_card and not rsch_card.closed then
    rsch_card:syncWithHost(rsch_card.host_win, ui)
  end
  if ModLoader and type(ModLoader.refreshHudBar) == "function" then
    ModLoader.refreshHudBar()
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
  local gaz = u:getWindow(UIGazette)
  if gaz and not gaz.closed then
    gaz:close()
  end
end

local function toggleMarketWindow(ui)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not isGameplayUI(u) then return false end
  local gaz = u:getWindow(UIGazette)
  if gaz and not gaz.closed then gaz:close() end
  local existing = u:getWindow(UIRivalMarket)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIRivalMarket(u, "rivals"))
  end
  return true
end

local function toggleGazetteWindow(ui)
  local app = rawget(_G, "TheApp")
  local u = ui or (app and app.ui)
  if not isGameplayUI(u) then return false end
  local mkt = u:getWindow(UIRivalMarket)
  if mkt and not mkt.closed then mkt:close() end
  local existing = u:getWindow(UIGazette)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIGazette(u))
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
  Gazette.onEndDay(world)
  advanceSimCursorAfterDay(world)
end

local function processMonthTransition(world)
  if not world or (world.map and world.map.level_number == "MAP EDITOR") then return end
  local m = Rivals.getDateTuple(world)
  if last_end_month_key == m then return end
  last_end_month_key = m
  Rivals.onEndMonth(world)
  Contracts.onEndMonth(world)
  Gazette.onEndMonth(world)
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
  local UIProgressReportCls = rawget(_G, "UIProgressReport")

  -- Unlock vanilla UIProgressReport competitor hospital buttons (2..4) for live inspection (#967)
  if UIProgressReportCls and type(UIProgressReportCls.UIProgressReport) == "function" then
    ModLoader.wrapMethod(UIProgressReportCls, "UIProgressReport", function(orig, self, ui, ...)
      local r1, r2 = orig(self, ui, ...)
      if self.closed or not ui or ModLoader.isMapEditor(ui) then
        return r1, r2
      end
      local world = ui.app and ui.app.world
      if not world or type(world.hospitals) ~= "table" then
        return r1, r2
      end
      Rivals.syncToAIHospitals(world)
      local st = Rivals.getState(world)
      local max_h = math.min(#world.hospitals, 4)

      -- Enable all competitor hospital buttons created at (x=265, y=71+(num-1)*25, w=147, h=20)
      -- Note: CorsixTH Button stores (x, y, r, b) where r = x + w and b = y + h!
      if type(self.buttons) == "table" then
        for _, btn in ipairs(self.buttons) do
          local bx = btn and btn.x
          local by = btn and btn.y
          local bw = btn and (btn.w or (btn.r and bx and (btn.r - bx)))
          local bh = btn and (btn.h or (btn.b and by and (btn.b - by)))
          if bx == 265 and bw == 147 and bh == 20 and type(by) == "number" then
            local num = math.floor((by - 71) / 25 + 0.5) + 1
            if num >= 1 and num <= max_h and world.hospitals[num] then
              btn:enable(true)
              if num == 1 then
                btn:setTooltip("Inspect your hospital goals and statistics")
              else
                local ai = world.hospitals[num]
                local rv = nil
                for _, r in ipairs(st.rivals) do
                  if r.ai_hosp_index == num then rv = r; break end
                end
                rv = rv or st.rivals[num - 1]
                local rname = (rv and rv.name) or Rivals.safeFontText(Rivals.unwrapStr(ai.name, "Rival"))
                local arch = (rv and rv.archetype_label) or "Regional Rival"
                btn:setTooltip(Rivals.safeFontText("Inspect " .. rname .. " (" .. arch .. ")"))
              end
            end
          end
        end
      end

      -- Clean up vanilla "(not yet implemented)" text on the population chart tooltip
      if type(self.tooltip_regions) == "table" then
        for _, region in ipairs(self.tooltip_regions) do
          if region and region.x == 433 and region.y == 64 then
            region.text = "Regional patient share percentage for the selected hospital"
          end
        end
      end

      return r1, r2
    end, MOD_ID)
  end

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
      Gazette.onPatientDeath(self)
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
  Gazette.onWorldInit(world)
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
  Gazette.onWorldInit(world)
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
    Gazette.onEndMonth(world)
    st.last_sim_month = m
    st.last_sim_day = d
    Rivals.saveSnapshot(world)
  elseif st.last_sim_month == m and st.last_sim_day and d > st.last_sim_day then
    last_end_day_key = tostring(m) .. ":" .. tostring(d - 1)
    Rivals.onEndDay(world)
    Contracts.onEndDay(world)
    Gazette.onEndDay(world)
    st.last_sim_day = d
  end
end, MOD_ID)

-- Cross-mod "gazette_news" subscriber for The Daily Quack
ModLoader.on("gazette_news", function(payload)
  local app = rawget(_G, "TheApp")
  local world = app and app.world
  if world then
    Gazette.recordNews(payload, world)
  end
end, MOD_ID)

-- Hotkeys: Ctrl+Shift+M (Rival Market) & Ctrl+Shift+N (The Daily Quack Gazette)
ModLoader.registerHotkey("m", { "ctrl", "shift" }, "Rival Hospitals & Market", function(ui)
  return toggleMarketWindow(ui)
end, { ingame_only = true, mod_id = MOD_ID })

ModLoader.registerHotkey("n", { "ctrl", "shift" }, "The Daily Quack Gazette", function(ui)
  return toggleGazetteWindow(ui)
end, { ingame_only = true, mod_id = MOD_ID })

-- Mods menu actions
ModLoader.addMenuAction("Rival Market (Ctrl+Shift+M)", function(ui)
  toggleMarketWindow(ui)
end, { mod_id = MOD_ID })

ModLoader.addMenuAction("The Daily Quack Gazette (Ctrl+Shift+N)", function(ui)
  toggleGazetteWindow(ui)
end, { mod_id = MOD_ID })

-- Round 6: Native Base-Game Dialog Docking (UIProgressReport & UIResearch)
if type(ModLoader.attachDockCard) == "function" then
  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UIProgressReport",
    side = "right",
    gap = 8,
    min_screen_width = 840,
    create_card = function(host_win, ui)
      if not isGameplayUI(ui) then return nil end
      return UIRivalProgressCard(ui, host_win)
    end,
    sync_card = function(card, host_win, ui)
      if card and not card.closed and card.syncWithHost then
        card:syncWithHost(host_win, ui)
      end
    end,
  })

  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UIResearch",
    side = "right",
    gap = 8,
    min_screen_width = 840,
    create_card = function(host_win, ui)
      if not isGameplayUI(ui) then return nil end
      return UIRivalResearchCard(ui, host_win)
    end,
    sync_card = function(card, host_win, ui)
      if card and not card.closed and card.syncWithHost then
        card:syncWithHost(host_win, ui)
      end
    end,
  })
end

-- Round 6: Unified Top-Left HUD Quick-Bar Pill ("Market", order = 40)
if type(ModLoader.registerHudPill) == "function" then
  ModLoader.registerHudPill(MOD_ID, {
    id = "market",
    label = "Market",
    order = 40,
    get_text = function(ui, world)
      if not world then return "Market" end
      local st = Rivals.getState(world)
      local hosp = (ui and ui.hospital) or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      if st.poach_bid and Rivals.validatePoachingBid(hosp, world) then
        return "! Poach Bid"
      end
      local total = #st.active_contracts + #st.offers
      if total > 0 then
        return string.format("Market (%d)", total)
      end
      return "Market"
    end,
    get_alert = function(ui, world)
      if not world then return false end
      local st = Rivals.getState(world)
      local hosp = (ui and ui.hospital) or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      if st.poach_bid and Rivals.validatePoachingBid(hosp, world) then
        return "danger"
      end
      if #st.active_contracts > 0 then
        return "active"
      end
      return false
    end,
    tooltip = function(ui, world)
      if not world then
        return "Open Rival Hospitals & Medical Market (Ctrl+Shift+M)"
      end
      local st = Rivals.getState(world)
      local hosp = (ui and ui.hospital) or (world.getLocalPlayerHospital and world:getLocalPlayerHospital())
      if st.poach_bid and Rivals.validatePoachingBid(hosp, world) then
        return Rivals.safeFontText(string.format(
          "POACHING ALERT: %s is bidding for Consultant %s! Click to respond.",
          st.poach_bid.rival_name, st.poach_bid.staff_name
        ))
      end
      local rank, total_h = Rivals.getPlayerRank(world)
      local roy = Rivals.getTotalMonthlyRoyalties()
      return Rivals.safeFontText(string.format(
        "Rival Market (Ctrl+Shift+M): Rank %d of %d - Royalties +%s per mo - %d active, %d offers",
        rank, total_h, Rivals.formatCash(roy), #st.active_contracts, #st.offers
      ))
    end,
    on_click = function(ui)
      toggleMarketWindow(ui)
    end,
  })
end

ModLoader.log(MOD_ID, "Rival Hospitals & Medical Market initialized (Ctrl+Shift+M).")

return {
  Rivals = Rivals,
  Contracts = Contracts,
  Gazette = Gazette,
  UIRivalMarket = UIRivalMarket,
  UIGazette = UIGazette,
  UIRivalProgressCard = UIRivalProgressCard,
  UIRivalResearchCard = UIRivalResearchCard,
  toggle = toggleMarketWindow,
  toggleGazette = toggleGazetteWindow,
}
