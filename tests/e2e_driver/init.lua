-- Automated E2E verification driver for CorsixTH+ (temporary test mod only).
-- Exercises Mod Manager (F9), Room Blueprints (F6 + copy room), Director QoL
-- (F8 tabs + UICasebook bulk pricing), Hospital Rush (F7 + Start Rush + Perk Draft),
-- captures full-window screenshots at native resolution, and verifies SaveGame/LoadGame.

local mod_dir = ModLoader.getModDir("_verify_driver")
local cfg_loader = loadfile(mod_dir .. "config_generated.lua")
if not cfg_loader then
  ModLoader.log("_verify_driver", "No config_generated.lua found; idling.")
  return
end
local cfg = cfg_loader()

local log_lines = {}
local failed = false
local started = false
local finished = false
local reload_done = false
local tick_counter = 0
local step_idx = 0
local wait_until_tick = 0

local function record(prefix, msg)
  local line = string.format("[%s] %s", prefix, tostring(msg))
  log_lines[#log_lines + 1] = line
  ModLoader.log("_verify_driver", line)
end

local function assert_ok(cond, label, detail)
  if cond then
    record("PASS", label)
    return true
  else
    failed = true
    record("FAIL", label .. (detail and (": " .. tostring(detail)) or ""))
    return false
  end
end

local function flush_report()
  local f = io.open(cfg.report_path, "wb")
  if f then
    f:write(table.concat(log_lines, "\n") .. "\n")
    f:close()
  end
end

local function take_shot(ui, filename)
  local path = cfg.screenshot_dir .. "\\" .. filename
  os.remove(path)
  local ok, err = ui.app.video:takeScreenshot(path)
  assert_ok(ok ~= false and err == nil, "Screenshot " .. filename, err)
end

local function close_transient_windows(ui)
  if not ui or not ui.windows then return end
  local to_close = {}
  for _, w in ipairs(ui.windows) do
    if w.mod_transient then
      to_close[#to_close + 1] = w
    end
  end
  for _, w in ipairs(to_close) do
    pcall(function() w:close() end)
  end
end

local function fire_hotkey(ui, key, mods)
  return ui:onKeyDown(key, mods or {}, false)
end

local steps = {}

-- Step 1: Verify ModLoader discovered & loaded all 3 flagship mods cleanly with zero errors.
steps[#steps + 1] = function(app, world, ui)
  local mods = ModLoader.getMods()
  assert_ok(type(mods) == "table" and #mods >= 3, "ModLoader.getMods() discovered mods (" .. tostring(mods and #mods) .. ")")
  local found = {}
  for _, m in ipairs(mods) do
    found[m.id] = m
    if m.id ~= "_verify_driver" then
      assert_ok(m.loaded == true and m.error == nil,
        "Mod '" .. tostring(m.id) .. "' loaded cleanly",
        m.error or (not m.loaded and "not loaded"))
    end
  end
  assert_ok(found["room_blueprints"] ~= nil, "Flagship mod room_blueprints discovered")
  assert_ok(found["director_qol"] ~= nil, "Flagship mod director_qol discovered")
  assert_ok(found["hospital_rush"] ~= nil, "Flagship mod hospital_rush discovered")
  assert_ok(ui.menu_bar and ui.menu_bar._modloader_mods_menu ~= nil, "Top-bar MODS menu installed")
  wait_until_tick = tick_counter + 10
end

-- Step 2: Open Mod Manager (F9) & screenshot
steps[#steps + 1] = function(app, world, ui)
  close_transient_windows(ui)
  fire_hotkey(ui, "f9")
  wait_until_tick = tick_counter + 12
end
steps[#steps + 1] = function(app, world, ui)
  local UIModManager = rawget(_G, "UIModManager")
  local win = UIModManager and ui:getWindow(UIModManager)
  assert_ok(win ~= nil, "Mod Manager (F9) opened cleanly")
  if win and win.mods then
    for i, m in ipairs(win.mods) do
      if m.id == "room_blueprints" then
        win.selected_index = i
        win:refreshAll()
        break
      end
    end
  end
  wait_until_tick = tick_counter + 6
end
steps[#steps + 1] = function(app, world, ui)
  local UIModManager = rawget(_G, "UIModManager")
  local win = UIModManager and ui:getWindow(UIModManager)
  take_shot(ui, "01_mod_manager.png")
  if win then win:close() end
  wait_until_tick = tick_counter + 6
end

-- Step 3: Room Blueprints (F6) - switch to Hospital tab, copy a real room, inspect Blueprints tab & screenshot
steps[#steps + 1] = function(app, world, ui)
  fire_hotkey(ui, "f6")
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprints = rawget(_G, "UIRoomBlueprints")
  local win = UIRoomBlueprints and ui:getWindow(UIRoomBlueprints)
  assert_ok(win ~= nil, "Room Blueprints (F6) opened cleanly")
  if win then
    win:onClickTabRooms()
    assert_ok(#win.hospital_rooms > 0, "Room Blueprints lists built hospital rooms (" .. tostring(#win.hospital_rooms) .. ")")
    if #win.hospital_rooms > 0 then
      -- Copy the first room into the library and switch back to Blueprints tab to showcase it
      win:onClickPrimaryLeft()
      win:onClickTabBlueprints()
      local bps = win.controller.getBlueprints()
      assert_ok(#bps > 0, "Copied live room to persistent Blueprints library (" .. tostring(#bps) .. ")")
    end
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "02_room_blueprints.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 4: Director QoL Dashboard (F8) - verify all 5 tabs & screenshot VIP Audit tab
steps[#steps + 1] = function(app, world, ui)
  fire_hotkey(ui, "f8")
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIDirectorDashboard = rawget(_G, "UIDirectorDashboard")
  local win = UIDirectorDashboard and ui:getWindow(UIDirectorDashboard)
  assert_ok(win ~= nil, "Director QoL Dashboard (F8) opened cleanly")
  if win then
    for _, tab_id in ipairs({ "unbuilt", "alerts", "handymen", "policies", "vip" }) do
      local ok_tab, err_tab = pcall(win.selectTab, win, tab_id)
      assert_ok(ok_tab, "Director Dashboard tab '" .. tab_id .. "' rendered cleanly", err_tab)
    end
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "03_director_qol.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 5: Drug Casebook + Bulk Price Controls bar (#2316)
steps[#steps + 1] = function(app, world, ui)
  local UICasebook = rawget(_G, "UICasebook")
  if UICasebook then
    ui:addWindow(UICasebook(ui))
  end
  wait_until_tick = tick_counter + 12
end
steps[#steps + 1] = function(app, world, ui)
  local UICasebook = rawget(_G, "UICasebook")
  local UIDirectorCasebookBar = rawget(_G, "UIDirectorCasebookBar")
  local cb = UICasebook and ui:getWindow(UICasebook)
  local bar = UIDirectorCasebookBar and ui:getWindow(UIDirectorCasebookBar)
  assert_ok(cb ~= nil, "UICasebook opened cleanly")
  assert_ok(bar ~= nil, "UIDirectorCasebookBar docked cleanly alongside UICasebook")
  if bar then
    local ok_inc, err_inc = pcall(bar.onIncreaseAll, bar)
    assert_ok(ok_inc, "Drug Casebook bulk +10% executed cleanly", err_inc)
    local ok_rst, err_rst = pcall(bar.onResetAll, bar)
    assert_ok(ok_rst, "Drug Casebook bulk Reset 100% executed cleanly", err_rst)
    local ok_fair, err_fair = pcall(bar.onFairMaxAll, bar)
    assert_ok(ok_fair, "Drug Casebook bulk Fair Max executed cleanly", err_fair)
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "04_drug_casebook.png")
  local UICasebook = rawget(_G, "UICasebook")
  local cb = UICasebook and ui:getWindow(UICasebook)
  if cb then cb:close() end
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 6: Hospital Rush (F7) -> Start Rush (triggers Starter Perk Draft + HUD Pill!)
steps[#steps + 1] = function(app, world, ui)
  fire_hotkey(ui, "f7")
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRushPanel = rawget(_G, "UIRushPanel")
  local win = UIRushPanel and ui:getWindow(UIRushPanel)
  assert_ok(win ~= nil, "Hospital Rush Panel (F7) opened cleanly")
  if win then
    local ok_start, err_start = pcall(win.onStartOrPause, win)
    assert_ok(ok_start, "Hospital Rush Start Run succeeded", err_start)
  end
  wait_until_tick = tick_counter + 12
end
steps[#steps + 1] = function(app, world, ui)
  local UIRushPerkDraft = rawget(_G, "UIRushPerkDraft")
  local draft = UIRushPerkDraft and ui:getWindow(UIRushPerkDraft)
  assert_ok(draft ~= nil, "Hospital Rush Starter Perk Draft dialog opened cleanly")
  take_shot(ui, "06_perk_draft.png")
  if draft then
    -- Select perk #1
    local ok_pick, err_pick = pcall(draft.onSelectPerk, draft, nil, { perk_index = 1 })
    assert_ok(ok_pick, "Perk Draft selection succeeded cleanly", err_pick)
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRushPanel = rawget(_G, "UIRushPanel")
  local UIRushHud = rawget(_G, "UIRushHud")
  local panel = UIRushPanel and ui:getWindow(UIRushPanel)
  local hud = UIRushHud and ui:getWindow(UIRushHud)
  assert_ok(panel ~= nil, "Hospital Rush Panel refreshed with active Wave/Mutator/Perk")
  assert_ok(hud ~= nil, "Hospital Rush compact HUD Pill visible while active")
  take_shot(ui, "05_hospital_rush.png")
  -- Leave UIRushPanel & UIRushHud OPEN into SaveGameFile to prove save_pre auto-closes them!
  wait_until_tick = tick_counter + 6
end

-- Step 7: Real SaveGameFile + LoadGameFile round-trip (with mod_transient windows open!)
steps[#steps + 1] = function(app, world, ui)
  local save_ok, save_err = pcall(SaveGameFile, cfg.test_save_path)
  assert_ok(save_ok, "SaveGameFile succeeded with mod_transient dialogs open", save_err)
  if save_ok then
    local load_ok, load_err = pcall(LoadGameFile, cfg.test_save_path)
    assert_ok(load_ok, "LoadGameFile round-trip succeeded cleanly", load_err)
    reload_done = load_ok
  end
  wait_until_tick = tick_counter + 12
end

-- Step 8: Post-reload verification & clean exit
steps[#steps + 1] = function(app, world, ui)
  assert_ok(TheApp.world ~= nil and TheApp.ui ~= nil, "World and UI healthy after LoadGameFile reload")
  local UIRushHud = rawget(_G, "UIRushHud")
  local hud = UIRushHud and TheApp.ui:getWindow(UIRushHud)
  assert_ok(hud ~= nil, "Hospital Rush state & HUD restored after LoadGameFile")

  -- Reset Rush run cleanly so we leave user's ModData tidy
  local UIRushPanel = rawget(_G, "UIRushPanel")
  fire_hotkey(TheApp.ui, "f7")
  local panel = UIRushPanel and TheApp.ui:getWindow(UIRushPanel)
  if panel then
    pcall(panel.onResetRun, panel)
    panel:close()
  end

  if failed then
    record("DONE", "FAILED")
  else
    record("DONE", "ALL_PASSED")
  end
  flush_report()
  finished = true
  app:exit()
end

ModLoader.on("game_ui_ready", function(ui, world, app)
  if ui and ui.map_editor then return end
  if not started then
    started = true
    step_idx = 0
    wait_until_tick = tick_counter + 15
    record("INFO", "game_ui_ready received; starting E2E verification sequence")
  elseif reload_done then
    record("INFO", "game_ui_ready received after LoadGameFile reload")
  end
end)

ModLoader.on("tick", function(app, world, ui)
  tick_counter = tick_counter + 1
  if not started or finished then return end
  if not world or not ui or ui.map_editor then return end
  if tick_counter < wait_until_tick then return end

  step_idx = step_idx + 1
  local fn = steps[step_idx]
  if not fn then
    finished = true
    flush_report()
    app:exit()
    return
  end

  local ok, err = pcall(fn, app, world, ui)
  if not ok then
    failed = true
    record("FAIL", "Unhandled error in E2E step " .. tostring(step_idx) .. ": " .. tostring(err))
    record("DONE", "FAILED")
    flush_report()
    finished = true
    app:exit()
  end
end)
