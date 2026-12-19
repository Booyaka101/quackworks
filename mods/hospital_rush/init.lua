-- Hospital Rush (id = "hospital_rush") - Mod Entry Point
-- Wires Engine, UI dialogs, Ctrl+F7 hotkey, Mods menu actions, and save/load lifecycle.

local Data = ModLoader.requireModFile("hospital_rush", "data.lua")
local Engine = ModLoader.requireModFile("hospital_rush", "engine.lua")
local UIRushPerkDraft = ModLoader.requireModFile("hospital_rush", "ui_perk_draft.lua")
local RushUI = ModLoader.requireModFile("hospital_rush", "ui_rush_panel.lua")
local UIRushPanel = RushUI.UIRushPanel
local UIRushHud = RushUI.UIRushHud

local MOD_ID = "hospital_rush"

local function isGameplayUI(ui)
  if ui == nil or not TheApp or TheApp.world == nil then return false end
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then return false end
  return not ui.map_editor
    and not (TheApp.world.map and TheApp.world.map.level_number == "MAP EDITOR")
end

local function closeAllDialogs(ui)
  local u = ui or (TheApp and TheApp.ui)
  if not u or not u.getWindow then return end
  local draft = u:getWindow(UIRushPerkDraft)
  if draft then
    draft.suppress_reopen = true
    draft:close()
  end
  local panel = u:getWindow(UIRushPanel)
  if panel then
    panel:close()
  end
  local hud = u:getWindow(UIRushHud)
  if hud then
    hud:close()
  end
end

local function syncHud(ui)
  local u = ui or (TheApp and TheApp.ui)
  if not isGameplayUI(u) then return end
  local st = Engine.getState()
  local hud = u:getWindow(UIRushHud)
  if st.active and Engine.isHudEnabled() then
    if hud then
      hud:refresh()
    else
      ModLoader.openWindow(u, UIRushHud(u))
    end
  else
    if hud then
      hud:close()
    end
  end
end

local function refreshOpenWindows()
  local u = TheApp and TheApp.ui
  if not isGameplayUI(u) then return end
  local panel = u:getWindow(UIRushPanel)
  if panel then
    panel:refresh()
  end
  local hud = u:getWindow(UIRushHud)
  if hud then
    hud:refresh()
  end
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
end

local function toggleRushPanel(ui)
  local u = ui or (TheApp and TheApp.ui)
  if not isGameplayUI(u) then return false end
  -- Never overlap RushPanel and PerkDraft
  local draft = u:getWindow(UIRushPerkDraft)
  if draft then
    draft.suppress_reopen = true
    draft:close()
  end
  local existing = u:getWindow(UIRushPanel)
  if existing then
    existing:close()
  else
    ModLoader.openWindow(u, UIRushPanel(u))
  end
  return true
end

local function openPerkDraft(ui, is_test_mode, header_text)
  local u = ui or (TheApp and TheApp.ui)
  if not isGameplayUI(u) then return false end
  -- Hide/close UIRushPanel while PerkDraft is open so it never peeks behind it,
  -- and remember to restore UIRushPanel cleanly once PerkDraft closes.
  local panel = u:getWindow(UIRushPanel)
  local reopen_panel = panel ~= nil
  if panel then
    panel:close()
  end
  local existing = u:getWindow(UIRushPerkDraft)
  if existing then
    reopen_panel = reopen_panel or existing.reopen_panel
    existing.suppress_reopen = true
    existing:close()
  end
  local st = Engine.getState()
  if is_test_mode == nil then
    is_test_mode = not (st.active and st.pending_drafts > 0)
  end
  ModLoader.openWindow(u, UIRushPerkDraft(u, is_test_mode, header_text, reopen_panel))
  return true
end

-- Register UI callbacks on Engine
Engine.setUICallbacks({
  onStateChanged = refreshOpenWindows,
  onOpenPerkDraft = openPerkDraft,
  onSyncHud = function() syncHud() end,
  onCloseAllDialogs = function() closeAllDialogs() end,
})

-- Install gameplay method hooks
Engine.installHooks()

-- Register Ctrl+F7 hotkey (in-game only, leaving bare F7 free for vanilla Status)
ModLoader.registerHotkey("f7", { "ctrl" }, "Hospital Rush Panel", function(ui)
  return toggleRushPanel(ui)
end, { ingame_only = true })

-- Register top-bar "Mods" menu actions
ModLoader.addMenuAction("Hospital Rush (Ctrl+F7)", function(ui)
  toggleRushPanel(ui)
end)

ModLoader.addMenuAction("Hospital Rush: Perk Draft", function(ui)
  openPerkDraft(ui, nil, nil)
end)

-- Register Hospital Rush pill on the shared UICorsixQuickBar (top-left)
if ModLoader.registerHudPill then
  ModLoader.registerHudPill(MOD_ID, {
    id = "rush",
    label = "Rush: OFF",
    order = 50,
    get_text = function()
      local st = Engine.getState()
      if not st or not st.active then
        return "Rush: OFF"
      end
      if st.pending_drafts and st.pending_drafts > 0 then
        return "DRAFT READY!"
      end
      if st.paused then
        return "Rush: PAUSED"
      end
      local mut = Engine.getActiveMutator()
      if mut and mut.is_boss then
        return string.format("BOSS W%d Q%d!", st.wave or 3, st.quarter or 4)
      end
      return string.format("Rush: W%d Q%d", st.wave or 1, st.quarter or 1)
    end,
    get_alert = function()
      local st = Engine.getState()
      if not st or not st.active then
        return false
      end
      if st.pending_drafts and st.pending_drafts > 0 then
        return "gold"
      end
      if st.paused then
        return "amber"
      end
      local mut = Engine.getActiveMutator()
      if mut and mut.is_boss then
        return "danger"
      end
      return "active"
    end,
    tooltip = function()
      local st = Engine.getState()
      if not st or not st.active then
        return "Hospital Rush (Ctrl+F7) - Click to start Wave, Mutator & Perk Draft mode."
      end
      if st.pending_drafts and st.pending_drafts > 0 then
        return string.format("Hospital Rush: %d Perk Draft ready! Click to choose 1 of 3 perks.", st.pending_drafts)
      end
      local mut = Engine.getActiveMutator()
      return string.format("Hospital Rush W%d Q%d - %s (Score: %s). Click to open Panel (Ctrl+F7).",
        st.wave or 1, st.quarter or 1, mut and mut.name or "Active", Data.formatNumber(st.score or 0))
    end,
    on_click = function(ui)
      local st = Engine.getState()
      if st and st.active and st.pending_drafts and st.pending_drafts > 0 then
        openPerkDraft(ui, false, "HOSPITAL RUSH - CLAIM PERK DRAFT")
      else
        toggleRushPanel(ui)
      end
    end,
  })
end

-- Lifecycle events
ModLoader.on("world_created", function(world)
  Engine.onWorldCreated(world)
end, MOD_ID)

ModLoader.on("world_loaded", function(world)
  Engine.onWorldLoaded(world)
end, MOD_ID)

ModLoader.on("game_ui_ready", function(ui)
  if not isGameplayUI(ui) then return end
  syncHud(ui)
end, MOD_ID)

ModLoader.on("world_exited", function()
  Engine.onWorldExited()
end, MOD_ID)

ModLoader.on("save_pre", function()
  -- Prevent PerkDraft:close() from spawning UIRushPanel when ModLoader auto-closes mod_transient windows!
  local u = TheApp and TheApp.ui
  if u and u.getWindow then
    local draft = u:getWindow(UIRushPerkDraft)
    if draft then
      draft.suppress_reopen = true
    end
  end
  -- Persist Rush state cleanly into ModData/hospital_rush/runs.lua before persist.dump
  Engine.saveStore(true)
end, MOD_ID)

ModLoader.on("save_post", function()
  -- Re-open the compact HUD pill if Rush is active and HUD is enabled
  local u = TheApp and TheApp.ui
  if isGameplayUI(u) then
    syncHud(u)
  end
end, MOD_ID)

ModLoader.log(MOD_ID, "Hospital Rush v1.0.0 initialized (press Ctrl+F7 in-game to open).")
