-- Automated QuackWorks v1.0.0 (11-Mod + 4 Total-Conversion Game Modes) E2E Verification & 4K Showcase Driver.
-- Runs LIVE in CorsixTH v0.70.3 at 4K (ui_scale = 3) with all 6 flagship mods active:
--   1. Loader shared utilities (unwrapString, sanitizeFont01V, formatMoney, emit, isMapEditor)
--   2. Room Blueprints (1-click Paste & Import CTHBP1 w/ custom name, 6 Starters, 90-deg Rotation,
--      LIVE Stamp, LIVE Move Intact w/ Machine state, Corridor Auto-Furnisher + Auto-Thermostat)
--   3. Director QoL (5 tabs, 14 Policies, Triage inactive-room guard, #3140+#2370 combined state machine)
--   4. Living Staff (HireStaff + UIStaff docked cards zero-orphan, Hall of Fame 6 tabs zero-truncation)
--   5. Rival Market (3 tabs zero-truncation, Patent License, Contract Accept)
--   6. Visual Juice (centered settings + spaced margin popups, Turbo 5x)
--   7. Hospital Rush + Cross-Mod Stacking (Speed Walker + Turbo Handymen + Pause, Fatigue/Machine finite guards)
--   8. 300-Tick LIVE Multi-Mod Simulation Stress Test -> SaveGameFile -> LoadGameFile -> 60 Post-Load Ticks
--      -> App:mapEdit() -> App:loadMainMenu() with ZERO errors & ZERO NaN/negative values!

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
local allow_non_game_tick = false
local tick_counter = 0
local step_idx = 0
local wait_until_tick = 0

local ctx = {
  bp_core = nil,
  bp_controller = nil,
  bp_furnisher = nil,
  stamped_room = nil,
  stamped_has_machine = false,
  purchased_plot = nil,
  zoned_handyman_name = nil,
  zoned_handyman_parcel = nil,
  rivals_mod = nil,
  rivals_patents_before_save = nil,
  rush_engine = nil,
  rush_snapshot = nil,
  vj_popups = nil,
}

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
  -- Render a fresh frame and read pixels BEFORE endFrame()/Present() so D3D11
  -- swapchain flip-discard never returns partially discarded/speckled pixels.
  ui.app.video:startFrame()
  ui:draw(ui.app.video)
  local ok, err = ui.app.video:takeScreenshot(path)
  ui.app.video:endFrame()
  assert_ok(ok ~= false and err == nil, "Screenshot " .. filename, err)
end

local function close_transient_windows(ui)
  if not ui or not ui.windows then return end
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  local to_close = {}
  for _, w in ipairs(ui.windows) do
    if w.mod_transient and (not UICorsixQuickBar or not class.is(w, UICorsixQuickBar)) then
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

local function countHospitalRooms(world, hospital)
  local n = 0
  for _, r in pairs(world.rooms) do
    if r and r.hospital == hospital and not r.crashed then
      n = n + 1
    end
  end
  return n
end

local function findValidPlacement(Core, bp, world, hospital, ignore_room, prefer_near_x, prefer_near_y)
  local map = world.map
  if prefer_near_x and prefer_near_y then
    local offsets = {
      { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
      { 2, 0 }, { -2, 0 }, { 0, 2 }, { 0, -2 },
      { 1, 1 }, { -1, -1 }, { 1, -1 }, { -1, 1 },
    }
    for _, off in ipairs(offsets) do
      local tx, ty = prefer_near_x + off[1], prefer_near_y + off[2]
      local val = Core.validatePlacement(bp, tx, ty, world, hospital, ignore_room)
      if val and val.valid then
        local blockers = Core.findAndNudgeObscuringHumanoids(tx, ty, bp.width, bp.height, world, ignore_room, false)
        if #blockers == 0 then
          return tx, ty, val, true
        end
      end
    end
  end

  for ty = 2, map.height - bp.height - 1 do
    for tx = 2, map.width - bp.width - 1 do
      local flags = map.th:getCellFlags(tx, ty)
      if flags and flags.buildable and flags.hospital and flags.owner == hospital:getPlayerIndex() then
        local val = Core.validatePlacement(bp, tx, ty, world, hospital, ignore_room)
        if val and val.valid then
          local blockers = Core.findAndNudgeObscuringHumanoids(tx, ty, bp.width, bp.height, world, ignore_room, false)
          if #blockers == 0 then
            return tx, ty, val, false
          end
        end
      end
    end
  end
  return nil, nil, nil, false
end

local function findRoomAt(world, hospital, tx, ty)
  local r = world:getRoom(tx, ty)
  if r and r.hospital == hospital and r.x == tx and r.y == ty then
    return r
  end
  return nil
end

local function findMachineInRoom(room)
  if not room or not room.objects then return nil end
  for obj in pairs(room.objects) do
    if obj and obj.isMachine and obj:isMachine() then
      return obj
    end
  end
  return nil
end

local function isFinite(x)
  return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function rectsOverlap(a, b)
  if not a or not b then return false end
  local ax, ay, aw, ah = a.x or 0, a.y or 0, a.width or 0, a.height or 0
  local bx, by, bw, bh = b.x or 0, b.y or 0, b.width or 0, b.height or 0
  if aw <= 0 or ah <= 0 or bw <= 0 or bh <= 0 then return false end
  return ax < (bx + bw) and (ax + aw) > bx and ay < (by + bh) and (ay + ah) > by
end

local function fmtRect(w)
  if not w then return "nil" end
  return string.format("(%d,%d %dx%d)",
    math.floor(w.x or 0), math.floor(w.y or 0),
    math.floor(w.width or 0), math.floor(w.height or 0))
end

local function assertNoOverlap(a, b, label)
  local ok = (a ~= nil and b ~= nil and not rectsOverlap(a, b))
  assert_ok(ok, label, string.format("A=%s B=%s", fmtRect(a), fmtRect(b)))
  return ok
end

local steps = {}

-- Step 1: Verify Loader Round 4 shared utilities & all 6 flagship mods active
steps[#steps + 1] = function(app, world, ui)
  local mods = ModLoader.getMods()
  assert_ok(type(mods) == "table" and #mods >= 11, "ModLoader discovered all 11 flagship mods + driver (" .. tostring(mods and #mods) .. ")")
  local gmodes = ModLoader.getGameModes and ModLoader.getGameModes() or {}
  assert_ok(#gmodes == 4, "ModLoader registered all 4 Total-Conversion Game Modes (" .. tostring(#gmodes) .. ")")
  assert_ok(ModLoader.getActiveGameMode and ModLoader.getActiveGameMode() == nil,
    "Loaded Classic save starts in Classic Mode (zero Game Mode leakage)")
  for _, m in ipairs(mods) do
    if m.id ~= "_verify_driver" then
      assert_ok(m.loaded == true and m.error == nil, "Mod '" .. tostring(m.id) .. "' loaded cleanly", m.error)
    end
  end
  assert_ok(type(ModLoader.sanitizeFont01V) == "function", "ModLoader.sanitizeFont01V present")
  local san = ModLoader.sanitizeFont01V("A -> B | [OK] / ~1 #3 ^up")
  assert_ok(type(san) == "string" and not san:find("[|/%[%]~<>#^]") and san:find("No. 3", 1, true) ~= nil,
    "ModLoader.sanitizeFont01V strips unsafe glyphs incl. # and ^ ('" .. tostring(san) .. "')")
  assert_ok(type(ModLoader.THEME) == "table" and ModLoader.THEME.bg ~= nil and ModLoader.THEME.close_btn ~= nil,
    "ModLoader.THEME exported with cohesive palette")
  assert_ok(type(ModLoader.getHudSafeTopY) == "function" and type(ModLoader.getRightHudSafeTopY) == "function",
    "ModLoader HUD safe-area helpers exported")
  assert_ok(type(ModLoader.formatMoney) == "function"
      and ModLoader.formatMoney(12345) == "$12,345"
      and ModLoader.formatMoney(-500) == "-$500",
    "ModLoader.formatMoney formats positive and negative cash cleanly")
  assert_ok(ModLoader.isMapEditor(ui) == false, "ModLoader.isMapEditor(ui) == false in game")

  -- Phase 3 check (a): Quick-Bar starts collapsed by default with compact width <= 260 logical px
  local UIFax0 = rawget(_G, "UIFax")
  local fx0 = UIFax0 and ui:getWindow(UIFax0)
  if fx0 then fx0:close() end
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  local init_bar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
  assert_ok(ModLoader.isHudBarExpanded and ModLoader.isHudBarExpanded() == false
      and init_bar ~= nil and init_bar.visible ~= false and (init_bar.width or 999) <= 260,
    "UICorsixQuickBar starts collapsed by default (width=" .. tostring(init_bar and init_bar.width) .. " <= 260)")
  wait_until_tick = tick_counter + 6
end

-- Step 2: Mod Manager (Ctrl+F9) + Vanilla F6/F7/F8/F9 non-collision + Ctrl+F7 Hospital Rush
steps[#steps + 1] = function(app, world, ui)
  close_transient_windows(ui)
  local UIFax = rawget(_G, "UIFax")
  if UIFax then
    local fx = ui:getWindow(UIFax)
    if fx then fx:close() end
  end
  fire_hotkey(ui, "f9", { ctrl = true })
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIModManager = rawget(_G, "UIModManager")
  local win = UIModManager and ui:getWindow(UIModManager)
  assert_ok(win ~= nil, "Mod Manager (Ctrl+F9) opened cleanly")
  if win then
    assert_ok(type(win.onResetDefaults) == "function", "UIModManager Defaults button handler present")
    win:close()
  end

  -- Phase 3 check (e): Unmodified vanilla F6 / F7 / F8 / F9 must NOT open mod dialogs
  -- and MUST open vanilla Research / Status (UIProgressReport) / Charts (UIGraphs) / Policy (UIPolicy)!
  local UIRoomBlueprints = rawget(_G, "UIRoomBlueprints")
  local UIRushPanel = rawget(_G, "UIRushPanel")
  local UIDirectorDashboard = rawget(_G, "UIDirectorDashboard")
  local UIResearch = rawget(_G, "UIResearch")
  local UIProgressReport = rawget(_G, "UIProgressReport")
  local UIGraphs = rawget(_G, "UIGraphs")
  local UIPolicy = rawget(_G, "UIPolicy")

  -- Bare F6 -> vanilla Research (not UIRoomBlueprints)
  fire_hotkey(ui, "f6")
  local f6_mod = UIRoomBlueprints and ui:getWindow(UIRoomBlueprints)
  local f6_van = UIResearch and ui:getWindow(UIResearch)
  local f6_ok = (f6_mod == nil) and ((not ui.hospital.research_dep_built) or (f6_van ~= nil))
  assert_ok(f6_ok, "Bare F6 did not open UIRoomBlueprints (vanilla Research preserved)",
    string.format("mod=%s van=%s res_built=%s", tostring(f6_mod ~= nil), tostring(f6_van ~= nil), tostring(ui.hospital.research_dep_built)))
  if f6_van then f6_van:close() end
  if f6_mod then f6_mod:close() end

  -- Bare F7 -> vanilla Status / UIProgressReport (not UIRushPanel)
  fire_hotkey(ui, "f7")
  local f7_mod = UIRushPanel and ui:getWindow(UIRushPanel)
  local f7_van = UIProgressReport and ui:getWindow(UIProgressReport)
  assert_ok(f7_mod == nil and f7_van ~= nil, "Bare F7 opened vanilla UIProgressReport (not UIRushPanel)",
    string.format("mod=%s van=%s", tostring(f7_mod ~= nil), tostring(f7_van ~= nil)))
  if f7_van then f7_van:close() end
  if f7_mod then f7_mod:close() end

  -- Bare F8 -> vanilla Charts / UIGraphs (not UIDirectorDashboard)
  fire_hotkey(ui, "f8")
  local f8_mod = UIDirectorDashboard and ui:getWindow(UIDirectorDashboard)
  local f8_van = UIGraphs and ui:getWindow(UIGraphs)
  assert_ok(f8_mod == nil and f8_van ~= nil, "Bare F8 opened vanilla UIGraphs (not UIDirectorDashboard)",
    string.format("mod=%s van=%s", tostring(f8_mod ~= nil), tostring(f8_van ~= nil)))
  if f8_van then f8_van:close() end
  if f8_mod then f8_mod:close() end

  -- Bare F9 -> vanilla Policy / UIPolicy (not UIModManager)
  fire_hotkey(ui, "f9")
  local f9_mod = UIModManager and ui:getWindow(UIModManager)
  local f9_van = UIPolicy and ui:getWindow(UIPolicy)
  assert_ok(f9_mod == nil and f9_van ~= nil, "Bare F9 opened vanilla UIPolicy (not UIModManager)",
    string.format("mod=%s van=%s", tostring(f9_mod ~= nil), tostring(f9_van ~= nil)))
  if f9_van then f9_van:close() end
  if f9_mod then f9_mod:close() end

  -- Ctrl+F7 -> Hospital Rush Panel
  fire_hotkey(ui, "f7", { ctrl = true })
  local rush_w = UIRushPanel and ui:getWindow(UIRushPanel)
  assert_ok(rush_w ~= nil, "Hospital Rush Panel (Ctrl+F7) opened cleanly")
  if rush_w then rush_w:close() end

  wait_until_tick = tick_counter + 6
end

-- Step 3: Room Blueprints Round 4 - Custom-named CTHBP1 Share Code + 1-click Paste & Import + 8 Starters
steps[#steps + 1] = function(app, world, ui)
  ctx.bp_core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
  ctx.bp_furnisher = ModLoader.requireModFile("room_blueprints", "corridor_furnisher.lua")
  fire_hotkey(ui, "f6", { ctrl = true })
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprints = rawget(_G, "UIRoomBlueprints")
  local win = UIRoomBlueprints and ui:getWindow(UIRoomBlueprints)
  assert_ok(win ~= nil, "Room Blueprints (Ctrl+F6) opened cleanly")
  if win then
    ctx.bp_controller = win.controller
    win:onClickTabStarters()
    local starters = win:getActiveItems()
    assert_ok(#starters == 8, "Pro Starters Pack has 8 authentic templates (" .. tostring(#starters) .. ")")
    local has_research, has_theatre = false, false
    local rot_failures = 0
    for _, sbp in ipairs(starters) do
      if sbp.room_id == "research" then has_research = true end
      if sbp.room_id == "operating_theatre" then has_theatre = true end
      for deg = 0, 270, 90 do
        local rbp = (deg == 0) and sbp or ctx.bp_core.rotateBlueprint(sbp, deg)
        if not rbp or not rbp.door or not rbp.objects or #rbp.objects == 0 then
          rot_failures = rot_failures + 1
        end
      end
    end
    assert_ok(has_research and has_theatre, "Pro Starters include Research Dept & Operating Theatre")
    assert_ok(rot_failures == 0, "All 8 Pro Starters rotate cleanly across 0/90/180/270 deg")
    take_shot(ui, "02_room_blueprints.png")
    win:onClickTabRooms()
    local chosen_idx = 1
    for i, r in ipairs(win.hospital_rooms) do
      if findMachineInRoom(r) then chosen_idx = i; break end
    end
    win.selected_index = chosen_idx
    win:updateListRows()
    win:updateInspector()
    win:onClickPrimaryLeft()
    win:onClickTabBlueprints()
    local bps = win.controller.getBlueprints()
    assert_ok(#bps > 0, "Copied live room to library")
    if bps[1] then
      win.controller.renameBlueprint(1, "Pro Cardio Suite")
      local code, exp_err = ctx.bp_core.exportShareCode(bps[1])
      assert_ok(type(code) == "string" and code:sub(1, 7) == "CTHBP1:", "Exported custom-named CTHBP1 code", exp_err)
      if code then
        local decoded, imp_err = ctx.bp_core.importShareCode(code, ui.hospital, world)
        assert_ok(decoded ~= nil and decoded.name == "Pro Cardio Suite",
          "CTHBP1 Share Code preserved custom name ('" .. tostring(decoded and decoded.name) .. "')", imp_err)
        -- Exercise 1-click Paste & Import via UIBlueprintShareDialog
        if ModLoader.setClipboardText then
          local set_ok, set_err = ModLoader.setClipboardText(code)
          local got_clip = ModLoader.getClipboardText()
          record("INFO", string.format("Clipboard probe: set_ok=%s set_err=%s got_len=%s match=%s",
            tostring(set_ok), tostring(set_err), tostring(got_clip and #got_clip), tostring(got_clip == code)))
          win:close()
          ctx.bp_controller.openShareImport(ui)
          local UIBlueprintShareDialog = rawget(_G, "UIBlueprintShareDialog")
          local sdlg = UIBlueprintShareDialog and ui:getWindow(UIBlueprintShareDialog)
          assert_ok(sdlg ~= nil, "UIBlueprintShareDialog opened in Import mode")
          if sdlg then
            local count_before = #ctx.bp_controller.getBlueprints()
            local clip_before_click = ModLoader.getClipboardText()
            sdlg:onClickLeft() -- Paste & Import
            local count_after = #ctx.bp_controller.getBlueprints()
            assert_ok(count_after >= count_before + 1,
              "1-click Paste & Import imported blueprint from clipboard",
              string.format("before=%d after=%d mode=%s code_len=%d clip2_len=%s sdlg_len=%s eq_code=%s status=%s tail=%s",
                count_before, count_after, tostring(sdlg.mode), #code,
                tostring(clip_before_click and #clip_before_click),
                tostring(sdlg.share_code and #sdlg.share_code),
                tostring(sdlg.share_code == code),
                tostring(sdlg.status_panel and sdlg.status_panel.label),
                tostring(sdlg.share_code and sdlg.share_code:sub(-24))))
            if not sdlg.closed then sdlg:close() end
          end
        end
      end
    end
  end
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 4: Purchase empty Plot + LIVE rotated Stamp + LIVE Move Intact + Corridor Auto-Furnisher (10_corridor_autofurnished.png)
steps[#steps + 1] = function(app, world, ui)
  local map_th = world.map.th
  local pidx = ui.hospital:getPlayerIndex()
  for pid = 1, 30 do
    if map_th:isParcelPurchasable(pid, pidx) then
      local price = world.map:getParcelPrice(pid) or 0
      if ui.hospital.balance < price + 25000 then
        ui.hospital.balance = price + 30000
      end
      if ui.hospital:purchasePlot(pid) then
        ctx.purchased_plot = pid
        break
      end
    end
  end
  local bps = ctx.bp_controller.getBlueprints()
  if bps[1] then ctx.bp_controller.startStamp(ui, bps[1]) end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprintOverlay = rawget(_G, "UIRoomBlueprintOverlay")
  local ov = UIRoomBlueprintOverlay and ui:getWindow(UIRoomBlueprintOverlay)
  assert_ok(ov ~= nil, "Blueprint Stamp overlay opened cleanly")
  if ov then
    fire_hotkey(ui, "r")
    local tx, ty, val
    for _ = 0, 3 do
      tx, ty, val = findValidPlacement(ctx.bp_core, ov.blueprint, world, ui.hospital, nil)
      if tx then break end
      fire_hotkey(ui, "r")
    end
    assert_ok(tx ~= nil, "Found valid hospital site for rotated blueprint")
    if tx then
      local bp_to_stamp = ov.blueprint
      ov:close()
      ctx.bp_controller.onStampConfirmed(ui, bp_to_stamp, tx, ty)
      local new_room = findRoomAt(world, ui.hospital, tx, ty)
      assert_ok(new_room ~= nil and new_room.is_active, "LIVE rotated Stamp succeeded")
      if new_room then
        local old_id = new_room.id
        local m = findMachineInRoom(new_room)
        if m then
          ctx.stamped_has_machine = true
          m.strength, m.times_used, m.total_usage = 12, 4, 9
        end
        local move_bp = ctx.bp_core.captureRoom(new_room, world, false)
        local mx, my = findValidPlacement(ctx.bp_core, move_bp, world, ui.hospital, new_room, new_room.x, new_room.y)
        if mx then
          ctx.bp_controller.onMoveConfirmed(ui, new_room, move_bp, mx, my)
          local reloc = findRoomAt(world, ui.hospital, mx, my)
          assert_ok(world.rooms[old_id] ~= new_room and reloc ~= nil and reloc.is_active, "LIVE Move Intact succeeded")
          if ctx.stamped_has_machine and reloc then
            local m2 = findMachineInRoom(reloc)
            assert_ok(m2 ~= nil and m2.strength == 12 and m2.times_used == 4 and m2.total_usage == 9,
              "Move Intact preserved exact Machine state")
          end
          ctx.stamped_room = reloc
          local sx, sy = app.map:WorldToScreen(mx + 2, my + 2)
          ui:scrollMapTo(sx, sy)
        end
      end
    else
      ov:close()
    end
  end
  wait_until_tick = tick_counter + 6
end
steps[#steps + 1] = function(app, world, ui)
  if ctx.purchased_plot then
    ctx.bp_controller.openCorridorFurnisher(ui, ctx.purchased_plot)
  else
    fire_hotkey(ui, "f", { ctrl = true, shift = true })
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UICorridorFurnisher = rawget(_G, "UICorridorFurnisher")
  local fdlg = UICorridorFurnisher and ui:getWindow(UICorridorFurnisher)
  assert_ok(fdlg ~= nil, "UICorridorFurnisher opened cleanly")
  if fdlg then
    local plan = fdlg.current_plan
    local count = plan and plan.items and #plan.items or 0
    assert_ok(count > 0, "Corridor Auto-Furnisher planned " .. tostring(count) .. " items")
    fdlg:onClickFurnish()
    if not ctx.bp_controller.isAutoThermostatEnabled() then
      fdlg:onClickToggleThermostat()
    end
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "10_corridor_autofurnished.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 5: Director QoL Round 4 - #3140+#2370 combined Pause/Alt-Tab state machine + Triage inactive-room guard + Policies ON
steps[#steps + 1] = function(app, world, ui)
  local qol_state = ModLoader.requireModFile("director_qol", "state.lua")
  local triage = ModLoader.requireModFile("director_qol", "triage.lua")
  local alerts_audio = ModLoader.requireModFile("director_qol", "alerts_audio.lua")

  -- Enable Auto-Rebalancing, Emergency Triage, Auto-Training, Auto-Raise, #3140, #2370 for our live stress run
  qol_state.data.policies.auto_queue_rebalance = true
  qol_state.data.policies.emergency_triage = true
  qol_state.data.policies.auto_training = true
  qol_state.data.policies.auto_raise = true
  qol_state.data.policies.pause_music_on_pause = true
  qol_state.data.policies.focus_loss_mute = true
  qol_state.data.policies.focus_loss_pause = true

  -- Test combined #3140 + #2370 state machine:
  -- Manual Pause -> Alt-Tab Out -> Alt-Tab Back In (MUST stay paused!) -> Unpause!
  local orig_speed = world.tick_rate == 0 and (world.prev_speed or "Normal") or "Normal"
  world:setSpeed("Pause")
  ModLoader.emit("window_focus", false, app, ui)
  ModLoader.emit("window_focus", true, app, ui)
  assert_ok(world:isPaused() == true, "#3140+#2370: Alt-Tab return preserved user's manual Pause")
  world:setSpeed(orig_speed)
  assert_ok(world:isPaused() == false, "#3140+#2370: Unpause restored running speed cleanly")
  assert_ok(pcall(alerts_audio.syncMusicWithPause, world), "#3140 syncMusicWithPause ran cleanly")

  -- Paused staff pickup QoL: idle/cosmetic staff grab immediately at 0 ticks; busy/uninterruptible staff show queued hint
  local UIPlaceStaff = rawget(_G, "UIPlaceStaff")
  local orig_allow_paused = app.config.allow_user_actions_while_paused
  app.config.allow_user_actions_while_paused = true
  world:setSpeed("Pause")
  assert_ok(world:isPaused() == true and world.user_actions_allowed == true,
    "Paused staff pickup: world paused with user actions allowed")

  local idle_target = nil
  for _, s in ipairs(ui.hospital.staff or {}) do
    if s and not s.fired and not s.dead and not s.user_of and not s.pickup then
      local cur = s.getCurrentAction and s:getCurrentAction() or nil
      if cur and cur.name == "idle" and not cur.after_use and not cur.uninterruptible then
        idle_target = s
        break
      end
    end
  end
  if not idle_target then
    for _, s in ipairs(ui.hospital.staff or {}) do
      if s and not s.fired and not s.dead and not s.user_of and not s.pickup and not (s.getRoom and s:getRoom()) then
        s:setNextAction(IdleAction():setCount(20))
        idle_target = s
        break
      end
    end
  end
  assert_ok(idle_target ~= nil and UIPlaceStaff ~= nil, "Paused staff pickup: found live idle staff target")
  if idle_target and UIPlaceStaff then
    idle_target:setPickup(ui, nil)
    local pw = ui:getWindow(UIPlaceStaff)
    local cur1 = idle_target:getCurrentAction()
    assert_ok(pw ~= nil and idle_target.pickup == true and cur1 ~= nil and cur1.name == "pickup",
      "Paused staff pickup: first grab opens UIPlaceStaff immediately (0 ticks)")
    if pw then pw:close() end
    assert_ok(idle_target.pickup == false and ui:getWindow(UIPlaceStaff) == nil,
      "Paused staff pickup: closing UIPlaceStaff releases pickup flag cleanly")

    -- Re-grab immediately while still paused (MeanderAction rolls either IdleAction or a truncatable WalkAction;
    -- CorsixTH's high-priority pickup interrupt finishes both immediately at 0 ticks).
    local cur_before_regrab = idle_target:getCurrentAction()
    idle_target:setPickup(ui, nil)
    local pw2 = ui:getWindow(UIPlaceStaff)
    local cur2 = idle_target:getCurrentAction()
    if cur_before_regrab and cur_before_regrab.name == "walk" and pw2 == nil then
      assert_ok(idle_target.pickup == true and idle_target.dynamic_text == "Pickup queued (unpause to grab)",
        "Paused staff pickup: second grab on non-truncatable walk shows queued hint safely",
        string.format("pickup=%s cur=%s dyn=%s", tostring(idle_target.pickup),
          tostring(cur2 and cur2.name), tostring(idle_target.dynamic_text)))
      idle_target.pickup = false
      if idle_target.setDynamicInfoText then idle_target:setDynamicInfoText("") end
      if ui.adviser and ui.adviser.clear then pcall(ui.adviser.clear, ui.adviser) end
    else
      assert_ok(pw2 ~= nil and idle_target.pickup == true and cur2 ~= nil and cur2.name == "pickup",
        "Paused staff pickup: second grab opens UIPlaceStaff immediately (0 ticks)",
        string.format("prev=%s pw=%s pickup=%s cur=%s dyn=%s",
          tostring(cur_before_regrab and cur_before_regrab.name),
          tostring(pw2 ~= nil), tostring(idle_target.pickup),
          tostring(cur2 and cur2.name), tostring(idle_target.dynamic_text)))
      if pw2 then pw2:close() end
    end

    -- Busy/uninterruptible guard while paused: must not force-finish, must surface queued hint
    local busy_act = IdleAction():setCount(5)
    busy_act.uninterruptible = true
    idle_target:setNextAction(busy_act)
    idle_target:setPickup(ui, nil)
    local pw_busy = ui:getWindow(UIPlaceStaff)
    local cur_busy = idle_target:getCurrentAction()
    assert_ok(pw_busy == nil and idle_target.pickup == true
      and idle_target.dynamic_text == "Pickup queued (unpause to grab)",
      "Paused staff pickup: uninterruptible staff keeps task safe and shows queued hint",
      string.format("pw=%s pickup=%s cur=%s dyn=%s",
        tostring(pw_busy ~= nil), tostring(idle_target.pickup),
        tostring(cur_busy and cur_busy.name), tostring(idle_target.dynamic_text)))
    if pw_busy then pw_busy:close() end
    busy_act.uninterruptible = false
    idle_target.pickup = false
    idle_target:setNextAction(MeanderAction())
    if idle_target:getCurrentAction() == busy_act and idle_target.setTimer then
      idle_target:setTimer(1, idle_target.finishAction)
    end
    if idle_target.setDynamicInfoText then idle_target:setDynamicInfoText("") end
    if ui.adviser and ui.adviser.clear then pcall(ui.adviser.clear, ui.adviser) end
  end

  app.config.allow_user_actions_while_paused = orig_allow_paused
  world:setSpeed(orig_speed)
  assert_ok(world:isPaused() == false, "Paused staff pickup: unpaused cleanly after test")

  -- Triage inactive-room guard: mark stamped_room inactive temporarily and run rebalance/triage
  if ctx.stamped_room then
    ctx.stamped_room.is_active = false
    assert_ok(pcall(triage.runQueueRebalancing, ui.hospital, world.tick_count or 1000),
      "Triage Auto Queue Rebalancing safely skipped inactive room")
    assert_ok(pcall(triage.runEmergencyTriage, ui.hospital),
      "Triage Emergency Triage safely skipped inactive room")
    ctx.stamped_room.is_active = true
  end

  -- Assign Handyman #1 to Plot 1 via Ctrl+F8 Dashboard
  fire_hotkey(ui, "f8", { ctrl = true })
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIDirectorDashboard = rawget(_G, "UIDirectorDashboard")
  local win = UIDirectorDashboard and ui:getWindow(UIDirectorDashboard)
  assert_ok(win ~= nil, "Director QoL Dashboard (Ctrl+F8) opened cleanly")
  if win then
    local qol_analytics = ModLoader.requireModFile("director_qol", "analytics.lua")
    local unbuilt = qol_analytics.getUnbuiltCureRooms(ui.hospital)
    local illegal_unbuilt = 0
    for _, item in ipairs(unbuilt or {}) do
      if item.disease_id and world.available_diseases and not world.available_diseases[item.disease_id] then
        illegal_unbuilt = illegal_unbuilt + 1
      end
    end
    assert_ok(illegal_unbuilt == 0, "Director QoL Unbuilt Cures only flags level-available diseases")
    local vip_audit = qol_analytics.getVipAuditBreakdown(ui.hospital)
    assert_ok(vip_audit ~= nil and #(vip_audit.checks or {}) == 10 and isFinite(vip_audit.est_rating),
      "Director QoL VIP Audit matches all 10 vip.lua criteria cleanly")
    local hm_work = qol_analytics.getHandymanPlotWorkloads(ui.hospital)
    assert_ok(type(hm_work) == "table" and hm_work[0] ~= nil and isFinite(hm_work[0].total),
      "Director QoL Handymen tab computes live plot workloads")

    win:selectTab("handymen")
    if #win.items > 0 and win.items[1].handyman then
      local h = win.items[1].handyman
      win:onRowActionClick(nil, { row_index = 1 })
      if (h.parcelNr or 0) == 0 then win:onRowActionClick(nil, { row_index = 1 }) end
      ctx.zoned_handyman_name = ModLoader.unwrapString(h.profile:getFullName(), "")
      ctx.zoned_handyman_parcel = h.parcelNr
    end
    win:close()
  end
  wait_until_tick = tick_counter + 6
end

-- Step 6: Living Staff Round 5 - 400-Profile Class-Authenticity Sweep + Legacy Migration + Doctor & Receptionist Cards + HoF
steps[#steps + 1] = function(app, world, ui)
  local ls_traits = ModLoader.requireModFile("living_staff", "traits.lua")
  local ALLOWED = {
    Receptionist = { fast_typist = true, warm_welcome = true, silver_tongue = true, thrifty = true, desk_gossip = true },
    Handyman = { master_mechanic = true, green_thumb = true, spotless_sweeper = true, brisk_stride = true, caffeine_fiend = true, thrifty = true, tea_breaker = true },
    Nurse = { angel_of_mercy = true, swift_dispenser = true, bedside_manner = true, brisk_stride = true, caffeine_fiend = true, thrifty = true, fussy_care = true },
    Doctor = { sharp_diagnostician = true, steady_hands = true, careful_operator = true, born_academic = true, eureka_mind = true, bedside_manner = true, brisk_stride = true, caffeine_fiend = true, thrifty = true, heavy_handed = true },
  }
  local bad_traits, bad_bios = 0, 0
  local first_bad = nil
  for cls, allowed_set in pairs(ALLOWED) do
    for idx = 1, 100 do
      local fake_prof = {
        humanoid_class = cls,
        name = string.format("Test%s_%03d", cls, idx),
        initial = "T",
        wage = 100,
        skill = 0.5,
      }
      local tlist = ls_traits.getTraits(fake_prof)
      if type(tlist) ~= "table" or #tlist < 1 or #tlist > 2 then
        bad_traits = bad_traits + 1
        first_bad = first_bad or (cls .. " got empty/invalid traits")
      else
        for _, t in ipairs(tlist) do
          local tid = (type(t) == "table") and t.id or t
          if not allowed_set[tid] then
            bad_traits = bad_traits + 1
            first_bad = first_bad or (cls .. " illegally rolled " .. tostring(tid))
          end
        end
      end
      local bio = ls_traits.getBio(fake_prof)
      if type(bio) ~= "string" or #bio < 10 or #bio > 45 or bio:find("[|/\\[%]]") then
        bad_bios = bad_bios + 1
      end
    end
  end
  assert_ok(bad_traits == 0, "Living Staff 400-profile sweep: 100% class-authentic traits across all 4 classes", first_bad)
  assert_ok(bad_bios == 0, "Living Staff 400-profile sweep: 100% valid Font01V-safe retro bios")

  -- Legacy invalid trait migration checks
  local mig_rec = ls_traits.sanitizeTraitIds({ "caffeine_fiend", "speed_walker" }, "Receptionist")
  assert_ok(mig_rec == nil, "Legacy migration strips fatigue/speed traits from Receptionist")
  local mig_hm = ls_traits.sanitizeTraitIds({ "clumsy", "clean_freak" }, "Handyman")
  assert_ok(mig_hm ~= nil and #mig_hm == 1 and mig_hm[1] == "spotless_sweeper",
    "Legacy migration strips clumsy and migrates clean_freak -> spotless_sweeper on Handyman")

  -- Also verify EVERY live staff member in the loaded hospital obeys class authenticity!
  local live_bad = 0
  for _, s in ipairs(ui.hospital.staff or {}) do
    if s and s.profile and not s.fired then
      local cls = ls_traits.normalizeClass(s.profile.humanoid_class)
      local allowed_set = ALLOWED[cls]
      local tlist = ls_traits.getTraits(s.profile)
      if allowed_set and tlist then
        for _, t in ipairs(tlist) do
          local tid = (type(t) == "table") and t.id or t
          if not allowed_set[tid] then live_bad = live_bad + 1 end
        end
      end
    end
  end
  assert_ok(live_bad == 0, "All live hospital staff hold strictly class-authentic traits")

  local UIStaff = rawget(_G, "UIStaff")
  local Doctor = rawget(_G, "Doctor")
  local picked = nil
  for _, s in ipairs(ui.hospital.staff or {}) do
    if Doctor and class.is(s, Doctor) and not s.fired then picked = s; break end
  end
  picked = picked or (ui.hospital.staff and ui.hospital.staff[1])
  if UIStaff and picked then
    ui:addWindow(UIStaff(ui, picked))
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIStaff = rawget(_G, "UIStaff")
  local UIStaffTraitCard = rawget(_G, "UIStaffTraitCard")
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  local scard = UIStaffTraitCard and ui:getWindow(UIStaffTraitCard)
  local qbar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
  assert_ok(scard ~= nil, "Living Staff docked UIStaffTraitCard on Doctor UIStaff")
  if qbar and qbar.visible ~= false and scard then
    assertNoOverlap(qbar, scard, "Quick-Bar <-> UIStaffTraitCard non-overlap")
  end
  take_shot(ui, "11_living_staff_card.png")
  local sd = UIStaff and ui:getWindow(UIStaff)
  if sd then sd:close() end
  assert_ok(ui:getWindow(UIStaffTraitCard) == nil, "UIStaffTraitCard closed with zero orphan")

  -- Also open a live Receptionist UIStaff card to visually verify Receptionist-only traits + bio!
  local Receptionist = rawget(_G, "Receptionist")
  local rec = nil
  for _, s in ipairs(ui.hospital.staff or {}) do
    if Receptionist and class.is(s, Receptionist) and not s.fired then rec = s; break end
  end
  if UIStaff and rec then
    ui:addWindow(UIStaff(ui, rec))
    ctx.opened_receptionist_card = true
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIStaff = rawget(_G, "UIStaff")
  local UIStaffTraitCard = rawget(_G, "UIStaffTraitCard")
  if ctx.opened_receptionist_card then
    assert_ok(ui:getWindow(UIStaffTraitCard) ~= nil, "Living Staff docked UIStaffTraitCard on Receptionist UIStaff")
    take_shot(ui, "11b_living_staff_receptionist.png")
    local sd = UIStaff and ui:getWindow(UIStaff)
    if sd then sd:close() end
  end
  wait_until_tick = tick_counter + 4
end
steps[#steps + 1] = function(app, world, ui)
  fire_hotkey(ui, "t", { ctrl = true, shift = true })
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIStaffHallOfFame = rawget(_G, "UIStaffHallOfFame")
  local hof = UIStaffHallOfFame and ui:getWindow(UIStaffHallOfFame)
  assert_ok(hof ~= nil and #(hof.entries or {}) > 0, "Living Staff Hall of Fame opened with live staff")
  take_shot(ui, "12_living_staff_hof.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 7: Rival Market Round 4 - Rivals (13_rival_market.png) & Contracts (14_rival_contracts.png) zero-truncation
steps[#steps + 1] = function(app, world, ui)
  ctx.rivals_mod = ModLoader.requireModFile("rival_market", "rivals.lua")
  fire_hotkey(ui, "m", { ctrl = true, shift = true })
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIRivalMarket = rawget(_G, "UIRivalMarket")
  local mwin = UIRivalMarket and ui:getWindow(UIRivalMarket)
  assert_ok(mwin ~= nil, "Rival Market (Ctrl+Shift+M) opened cleanly")
  if mwin then
    local st0 = ctx.rivals_mod.getState()
    -- Verify real AIHospital competitor sync when world.hospitals has AI rivals
    local real_ai_names = {}
    for i = 2, #(world.hospitals or {}) do
      local ah = world.hospitals[i]
      if ah and not ah:isPlayerHospital() and ah.name then
        real_ai_names[ModLoader.unwrapString(ah.name, "")] = true
      end
    end
    if next(real_ai_names) ~= nil then
      local matched_ai = 0
      for _, rv in ipairs(st0 and st0.rivals or {}) do
        if real_ai_names[rv.name] then matched_ai = matched_ai + 1 end
      end
      assert_ok(matched_ai >= 1, "Rival Market synced real level AIHospital competitor names (" .. tostring(matched_ai) .. ")")
    end
    -- Verify class-scaled Headhunting buyout pricing bounds
    local bad_buyout = 0
    for _, cand in ipairs(st0 and st0.candidates or {}) do
      local fee = tonumber(cand.fee) or 0
      if cand.class == "Handyman" and (fee < 250 or fee > 750) then bad_buyout = bad_buyout + 1 end
      if cand.class == "Receptionist" and (fee < 200 or fee > 650) then bad_buyout = bad_buyout + 1 end
      if cand.class == "Nurse" and (fee < 350 or fee > 950) then bad_buyout = bad_buyout + 1 end
      if cand.class == "Doctor" and (fee < 700 or fee > 2800) then bad_buyout = bad_buyout + 1 end
    end
    assert_ok(bad_buyout == 0, "Rival Market Headhunting buyouts obey realistic class-scaled ranges")

    mwin:onLicensePatent()
    local st = ctx.rivals_mod.getState()
    ctx.rivals_patents_before_save = #(st and st.patents or {})
    assert_ok(ctx.rivals_patents_before_save >= 1, "Licensed Cure Patent cleanly")
  end
  wait_until_tick = tick_counter + 6
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "13_rival_market.png")
  local UIRivalMarket = rawget(_G, "UIRivalMarket")
  local mwin = UIRivalMarket and ui:getWindow(UIRivalMarket)
  if mwin then
    mwin:selectTab("contracts")
    pcall(mwin.onContractBtn1, mwin, nil, { row_index = 1 })
  end
  wait_until_tick = tick_counter + 6
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "14_rival_contracts.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 8: Visual Juice Round 4 - Centered Settings + Spaced Margin Popups (15_visual_juice_popups.png)
steps[#steps + 1] = function(app, world, ui)
  ctx.vj_popups = ModLoader.requireModFile("visual_juice", "popups.lua")
  if ui.hospital.staff and ui.hospital.staff[1] and ui.hospital.staff[1].tile_x then
    local s1 = ui.hospital.staff[1]
    local sx, sy = app.map:WorldToScreen(s1.tile_x, s1.tile_y)
    ui:scrollMapTo(sx, sy)
  end
  fire_hotkey(ui, "j", { ctrl = true, shift = true })
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIVisualJuice = rawget(_G, "UIVisualJuice")
  local vj = UIVisualJuice and ui:getWindow(UIVisualJuice)
  assert_ok(vj ~= nil, "Visual Juice Settings (Ctrl+Shift+J) opened cleanly")
  if vj then
    vj:onTestPopups()
    -- Phase 3 check (f): Speed changes must NOT emit "Visual Juice:" Adviser spam!
    local adv = ui.adviser
    local prev_speech = adv and adv.speech or nil
    local prev_q_len = (adv and adv.queued_messages) and #adv.queued_messages or 0
    local prev_hist_len = (adv and adv.message_history) and #adv.message_history or 0
    ctx.vj_popups.setSpeedMode("turbo", ui)
    ctx.vj_popups.setSpeedMode("slow", ui)
    ctx.vj_popups.setSpeedMode("normal", ui)
    local has_spam, spam_detail = false, nil
    if adv then
      if adv.speech ~= prev_speech and type(adv.speech) == "string" and adv.speech:find("Visual Juice:", 1, true) then
        has_spam, spam_detail = true, "speech=" .. adv.speech
      end
      if not has_spam then
        for i = prev_q_len + 1, #(adv.queued_messages or {}) do
          local qm = adv.queued_messages[i]
          local s = type(qm) == "table" and qm.speech or qm
          if type(s) == "string" and s:find("Visual Juice:", 1, true) then
            has_spam, spam_detail = true, "queued=" .. s
            break
          end
        end
      end
      if not has_spam then
        local hist = adv.message_history or {}
        local added = #hist - prev_hist_len
        for i = 1, math.min(math.max(0, added), #hist) do
          local s = hist[i]
          if type(s) == "string" and s:find("Visual Juice:", 1, true) then
            has_spam, spam_detail = true, "history=" .. s
            break
          end
        end
      end
    end
    assert_ok(not has_spam, "Visual Juice speed mode changes emit zero Adviser spam", spam_detail)
  end
  wait_until_tick = tick_counter + 4
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "15_visual_juice_popups.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 8b: Round 6 + Phase 3 Native Base-Game Integration & Shared Dock/HUD Framework!
-- 1. UICorsixQuickBar (16_hud_quickbar.png) collapsed default + Ctrl+Shift+B expand/collapse + hide/show
steps[#steps + 1] = function(app, world, ui)
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  local qbar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
  assert_ok(qbar ~= nil and qbar.visible ~= false, "UICorsixQuickBar visible on hospital map")
  local pills = ModLoader.getHudPills and ModLoader.getHudPills() or {}
  assert_ok(#pills >= 7, "UICorsixQuickBar registered all 6 mod pills + Mods (" .. tostring(#pills) .. ")")

  -- Phase 3 check (a): Collapsed default (<= 260px) -> Ctrl+Shift+B expand/collapse -> setHudBarEnabled hide/restore
  local collapsed_w = qbar and qbar.width or 999
  assert_ok(ModLoader.isHudBarExpanded() == false and collapsed_w <= 260,
    "UICorsixQuickBar collapsed default width <= 260 (" .. tostring(collapsed_w) .. ")")
  take_shot(ui, "16_hud_quickbar.png")

  fire_hotkey(ui, "b", { ctrl = true, shift = true })
  local qbar_exp = ui:getWindow(UICorsixQuickBar)
  local expanded_w = qbar_exp and qbar_exp.width or 0
  assert_ok(ModLoader.isHudBarExpanded() == true and qbar_exp ~= nil and qbar_exp.visible ~= false
      and expanded_w > collapsed_w,
    string.format("Ctrl+Shift+B expanded UICorsixQuickBar cleanly (%d -> %d)", collapsed_w, expanded_w))

  fire_hotkey(ui, "b", { ctrl = true, shift = true })
  local qbar_col = ui:getWindow(UICorsixQuickBar)
  local recollapsed_w = qbar_col and qbar_col.width or 999
  assert_ok(ModLoader.isHudBarExpanded() == false and qbar_col ~= nil and qbar_col.visible ~= false
      and recollapsed_w <= 260,
    "Ctrl+Shift+B collapsed UICorsixQuickBar cleanly (width=" .. tostring(recollapsed_w) .. " <= 260)")

  ModLoader.setHudBarEnabled(false)
  local qbar_off = ui:getWindow(UICorsixQuickBar)
  assert_ok(ModLoader.isHudBarEnabled() == false and (qbar_off == nil or qbar_off.visible == false),
    "ModLoader.setHudBarEnabled(false) cleanly hid UICorsixQuickBar")
  ModLoader.setHudBarEnabled(true)
  local qbar_on = ui:getWindow(UICorsixQuickBar)
  assert_ok(ModLoader.isHudBarEnabled() == true and qbar_on ~= nil and qbar_on.visible == true,
    "ModLoader.setHudBarEnabled(true) cleanly restored UICorsixQuickBar")

  -- 2. Vanilla UIBuildRoom -> UIBuildRoomBlueprintsCard: non-overlap (collapsed & expanded) + X dismissal check (g)
  local UIBuildRoom = rawget(_G, "UIBuildRoom")
  local UIBuildRoomBlueprintsCard = rawget(_G, "UIBuildRoomBlueprintsCard")
  if UIBuildRoom then
    local br = UIBuildRoom(ui)
    ui:addWindow(br)
    local brcard = ui:getWindow(UIBuildRoomBlueprintsCard)
    assert_ok(brcard ~= nil, "UIBuildRoom docked UIBuildRoomBlueprintsCard cleanly")
    if brcard and qbar_on then
      assertNoOverlap(qbar_on, brcard, "Quick-Bar (collapsed) <-> UIBuildRoomBlueprintsCard non-overlap")
      -- Also verify non-overlap when Quick-Bar is expanded full-width!
      ModLoader.setHudBarExpanded(true)
      local qbar_wide = ui:getWindow(UICorsixQuickBar)
      assertNoOverlap(qbar_wide, brcard, "Quick-Bar (expanded) <-> UIBuildRoomBlueprintsCard non-overlap")
      ModLoader.setHudBarExpanded(false)
      -- Phase 3 check (g1): Closing dock card (header X) keeps host open and marks host dismissed!
      brcard:close()
      assert_ok(ui:getWindow(UIBuildRoom) ~= nil and ui:getWindow(UIBuildRoomBlueprintsCard) == nil,
        "Dock card X close left UIBuildRoom host open and dismissed card")
      if ModLoader.repositionDockCards then ModLoader.repositionDockCards() end
      assert_ok(ui:getWindow(UIBuildRoomBlueprintsCard) == nil,
        "Dismissed UIBuildRoomBlueprintsCard stayed closed on host")
    end
    br:close()
    assert_ok(ui:getWindow(UIBuildRoomBlueprintsCard) == nil, "UIBuildRoomBlueprintsCard closed with zero orphan")
  end

  -- 3. Vanilla UIFurnishCorridor -> UIFurnishCorridorPlusCard + global Side Panels toggle check (g2)
  local UIFurnishCorridor = rawget(_G, "UIFurnishCorridor")
  local UIFurnishCorridorPlusCard = rawget(_G, "UIFurnishCorridorPlusCard")
  if UIFurnishCorridor then
    local fc = UIFurnishCorridor(ui)
    ui:addWindow(fc)
    assert_ok(ui:getWindow(UIFurnishCorridorPlusCard) ~= nil, "UIFurnishCorridor docked UIFurnishCorridorPlusCard cleanly")
    -- Toggle global Side Panels OFF -> active dock card closes immediately while host stays open
    ModLoader.setDockCardsEnabled(false)
    assert_ok(ModLoader.isDockCardsEnabled() == false
        and ui:getWindow(UIFurnishCorridor) ~= nil
        and ui:getWindow(UIFurnishCorridorPlusCard) == nil,
      "ModLoader.setDockCardsEnabled(false) closed active dock card cleanly")
    fc:close()
    -- Re-open host while Side Panels OFF -> no dock card spawns
    local fc2 = UIFurnishCorridor(ui)
    ui:addWindow(fc2)
    assert_ok(ui:getWindow(UIFurnishCorridorPlusCard) == nil,
      "ModLoader.setDockCardsEnabled(false) prevented new dock card spawn")
    -- Toggle global Side Panels back ON -> dock card restores cleanly!
    ModLoader.setDockCardsEnabled(true)
    assert_ok(ModLoader.isDockCardsEnabled() == true
        and ui:getWindow(UIFurnishCorridorPlusCard) ~= nil,
      "ModLoader.setDockCardsEnabled(true) restored dock card cleanly")
    fc2:close()
    assert_ok(ui:getWindow(UIFurnishCorridorPlusCard) == nil, "UIFurnishCorridorPlusCard closed with zero orphan")
  end

  -- 4. Vanilla UIEditRoom on a real room -> UIEditRoomActionsCard (20_edit_room_blueprints.png) + Move Intact handoff
  local UIEditRoom = rawget(_G, "UIEditRoom")
  local edit_target = ctx.stamped_room
  if not edit_target or not world.rooms[edit_target.id] or edit_target.crashed then
    for _, r in pairs(world.rooms or {}) do
      if r and r.hospital == ui.hospital and r.is_active and not r.crashed then
        edit_target = r
        break
      end
    end
  end
  if UIEditRoom and edit_target then
    ctx.edit_target_room = edit_target
    local sx, sy = app.map:WorldToScreen(edit_target.x + 2, edit_target.y + 2)
    ui:scrollMapTo(sx, sy)
    ui:addWindow(UIEditRoom(ui, edit_target))
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIEditRoom = rawget(_G, "UIEditRoom")
  local UIEditRoomActionsCard = rawget(_G, "UIEditRoomActionsCard")
  local UIRoomBlueprintOverlay = rawget(_G, "UIRoomBlueprintOverlay")
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  local ed = UIEditRoom and ui:getWindow(UIEditRoom)
  local card = UIEditRoomActionsCard and ui:getWindow(UIEditRoomActionsCard)
  local qbar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
  assert_ok(ed ~= nil and card ~= nil, "UIEditRoom on existing room docked UIEditRoomActionsCard cleanly")
  if card then
    if qbar and qbar.visible ~= false then
      assertNoOverlap(qbar, card, "Quick-Bar <-> UIEditRoomActionsCard non-overlap")
    end
    take_shot(ui, "20_edit_room_blueprints.png")
    card:onClickMove()
    local ov = UIRoomBlueprintOverlay and ui:getWindow(UIRoomBlueprintOverlay)
    assert_ok(ov ~= nil and ui:getWindow(UIEditRoom) == nil and ui:getWindow(UIEditRoomActionsCard) == nil,
      "UIEditRoom Move Room Intact closed edit dialog and launched Move overlay cleanly")
    if ov then ov:close() end
    -- Ensure target room remained intact (not aborted!)
    assert_ok(ctx.edit_target_room and world.rooms[ctx.edit_target_room.id] ~= nil,
      "UIEditRoom Move Room Intact preserved source room cleanly")
  elseif ed then
    ed:close()
  end
  wait_until_tick = tick_counter + 6
end

-- 5. Vanilla UIPatient -> UIDirectorPatientCard (#2064 Insurance + Live Priority Triage, 17_patient_insurance_triage.png)
steps[#steps + 1] = function(app, world, ui)
  local UIPatient = rawget(_G, "UIPatient")
  local picked_pat = nil
  for _, p in ipairs(ui.hospital.patients or {}) do
    if p and not p.dead and not p.going_home and p.insurance_company then
      picked_pat = p; break
    end
  end
  if not picked_pat then
    for _, p in ipairs(ui.hospital.patients or {}) do
      if p and not p.dead and not p.going_home then picked_pat = p; break end
    end
  end
  if UIPatient and picked_pat then
    ctx.picked_patient = picked_pat
    ui:addWindow(UIPatient(ui, picked_pat))
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIPatient = rawget(_G, "UIPatient")
  local UIDirectorPatientCard = rawget(_G, "UIDirectorPatientCard")
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  local pw = UIPatient and ui:getWindow(UIPatient)
  local pcard = UIDirectorPatientCard and ui:getWindow(UIDirectorPatientCard)
  local qbar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
  assert_ok(pw ~= nil and pcard ~= nil, "UIPatient docked UIDirectorPatientCard (Insurance & Triage)")
  if pcard then
    if qbar and qbar.visible ~= false then
      assertNoOverlap(qbar, pcard, "Quick-Bar <-> UIDirectorPatientCard non-overlap")
    end
    take_shot(ui, "17_patient_insurance_triage.png")
    pcall(pcard.onPrioritizeClick, pcard)
  end
  if pw then pw:close() end
  assert_ok(ui:getWindow(UIDirectorPatientCard) == nil, "UIDirectorPatientCard closed with zero orphan")

  -- 6. Vanilla UIMachine -> UIDirectorMachineCard + live Auto-Replace <20% policy trigger!
  local UIMachine = rawget(_G, "UIMachine")
  local UIDirectorMachineCard = rawget(_G, "UIDirectorMachineCard")
  local qol_state = ModLoader.requireModFile("director_qol", "state.lua")
  local qol_policies = ModLoader.requireModFile("director_qol", "policies.lua")
  local mach, mach_room = nil, nil
  for _, r in pairs(world.rooms or {}) do
    if r and r.hospital == ui.hospital and r.is_active and not r.crashed and not r:getPatient() then
      local m = findMachineInRoom(r)
      if m and not m.user then
        mach, mach_room = m, r
        break
      end
    end
  end
  if UIMachine and mach and mach_room then
    local mw = UIMachine(ui, mach, mach_room)
    ui:addWindow(mw)
    local mcard = UIDirectorMachineCard and ui:getWindow(UIDirectorMachineCard)
    assert_ok(mcard ~= nil, "UIMachine docked UIDirectorMachineCard cleanly")
    if mcard then
      if not qol_state.data.policies.auto_replace_machines then
        mcard:onToggleAutoReplace()
      end
      assert_ok(qol_state.data.policies.auto_replace_machines == true,
        "UIDirectorMachineCard toggled Auto-Replace <20% ON cleanly")
      -- Wear this idle machine to 90% used and trigger runAutoReplaceMachines!
      mach.strength = 10
      mach.times_used = 9
      if ui.hospital.balance < 10000 then ui.hospital.balance = 15000 end
      local replaced_before = qol_state.runtime.auto_replaced_count or 0
      qol_policies.runAutoReplaceMachines(ui.hospital)
      assert_ok((qol_state.runtime.auto_replaced_count or 0) > replaced_before and mach.times_used == 0,
        "Auto-Replace <20% cleanly replaced worn idle machine")
    end
    mw:close()
    assert_ok(ui:getWindow(UIDirectorMachineCard) == nil, "UIDirectorMachineCard closed with zero orphan")
  end

  -- 7. Vanilla UIPolicy -> UIDirectorPolicyCard + Auto-Send Uncurable toggle + Quick-Bar fullscreen auto-hide
  local UIPolicy = rawget(_G, "UIPolicy")
  local UIDirectorPolicyCard = rawget(_G, "UIDirectorPolicyCard")
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  if UIPolicy then
    local polw = UIPolicy(ui)
    ui:addWindow(polw)
    local polcard = UIDirectorPolicyCard and ui:getWindow(UIDirectorPolicyCard)
    assert_ok(polcard ~= nil, "UIPolicy docked UIDirectorPolicyCard cleanly")
    local qbar_pol = ui:getWindow(UICorsixQuickBar)
    assert_ok(qbar_pol == nil or qbar_pol.visible == false, "UICorsixQuickBar auto-hid during fullscreen UIPolicy")
    if polcard then
      polcard:onPolicyToggleClick(nil, { policy_key = "auto_send_uncurable" })
      assert_ok(qol_state.data.policies.auto_send_uncurable == true,
        "UIDirectorPolicyCard toggled Auto-Send Uncurable ON cleanly")
    end
    polw:close()
    assert_ok(ui:getWindow(UIDirectorPolicyCard) == nil, "UIDirectorPolicyCard closed with zero orphan")
    local qbar_restored = ui:getWindow(UICorsixQuickBar)
    assert_ok(qbar_restored ~= nil and qbar_restored.visible == true, "UICorsixQuickBar auto-restored after closing UIPolicy")
  end

  -- 8. Vanilla UIResearch -> UIRivalResearchCard (zero orphan)
  local UIResearch = rawget(_G, "UIResearch")
  local UIRivalResearchCard = rawget(_G, "UIRivalResearchCard")
  if UIResearch then
    local rw = UIResearch(ui)
    ui:addWindow(rw)
    assert_ok(ui:getWindow(UIRivalResearchCard) ~= nil, "UIResearch docked UIRivalResearchCard cleanly")
    rw:close()
    assert_ok(ui:getWindow(UIRivalResearchCard) == nil, "UIRivalResearchCard closed with zero orphan")
  end

  -- 9. Vanilla UIStaffManagement (F3) -> docked Living Staff Inspector (19_staff_management_traits.png)
  local UIStaffManagement = rawget(_G, "UIStaffManagement")
  if UIStaffManagement then
    ui:addWindow(UIStaffManagement(ui))
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIStaffManagement = rawget(_G, "UIStaffManagement")
  local UIStaffTraitCard = rawget(_G, "UIStaffTraitCard")
  local sm = UIStaffManagement and ui:getWindow(UIStaffManagement)
  local smcard = UIStaffTraitCard and ui:getWindow(UIStaffTraitCard)
  assert_ok(sm ~= nil and smcard ~= nil, "UIStaffManagement (F3) docked Living Staff Inspector cleanly")
  if sm then
    if sm.selectIndex then pcall(sm.selectIndex, sm, 1) end
    take_shot(ui, "19_staff_management_traits.png")
    sm:close()
  end
  assert_ok(ui:getWindow(UIStaffTraitCard) == nil, "UIStaffManagement docked card closed with zero orphan")

  -- 10. Vanilla UIProgressReport -> Unlocked Competitor Buttons 2..4 + Docked Rival Intelligence (18_progress_report_rivals.png)
  local UIProgressReport = rawget(_G, "UIProgressReport")
  if UIProgressReport then
    ui:addWindow(UIProgressReport(ui))
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIProgressReport = rawget(_G, "UIProgressReport")
  local UIRivalProgressCard = rawget(_G, "UIRivalProgressCard")
  local pr = UIProgressReport and ui:getWindow(UIProgressReport)
  local prcard = UIRivalProgressCard and ui:getWindow(UIRivalProgressCard)
  assert_ok(pr ~= nil and prcard ~= nil, "UIProgressReport docked UIRivalProgressCard cleanly")
  if pr then
    -- Verify competitor hospital buttons 2..4 (y = 96, 121, 146; player #1 is y = 71) are ENABLED and clicking #2 selects rival!
    local comp_btn = nil
    for _, b in ipairs(pr.buttons or {}) do
      if b.x == 265 and b.r - b.x == 147 and b.b - b.y == 20 and b.y > 80 and b.enabled then
        comp_btn = b
        break
      end
    end
    assert_ok(comp_btn ~= nil, "UIProgressReport unlocked competitor hospital buttons (2..4)")
    if comp_btn and comp_btn.on_click then
      comp_btn.on_click(pr)
      assert_ok(pr.selected and pr.selected >= 2,
        "Clicking competitor in UIProgressReport switched live selection to rival #" .. tostring(pr.selected))
    end
    -- Trigger sync so docked card updates to selected rival before screenshot
    if prcard and prcard.syncWithHost then pcall(prcard.syncWithHost, prcard, pr) end
    take_shot(ui, "18_progress_report_rivals.png")
    pr:close()
  end
  assert_ok(ui:getWindow(UIRivalProgressCard) == nil, "UIRivalProgressCard closed with zero orphan")
  wait_until_tick = tick_counter + 6
end

-- Step 8c: Strange Symptoms & Director's Cut Feature Showcase!
-- 1. Strange Symptoms (6 diseases, MakePermanentObjectsTable, UICasebook + 25_strange_symptoms_casebook.png)
steps[#steps + 1] = function(app, world, ui)
  local bd_engine = ModLoader.requireModFile("strange_symptoms", "engine.lua")
  local expected_ids = {
    "chronic_indecision", "stage_fright", "heavy_metal",
    "terminal_bureaucracy", "disco_fever", "soda_geyser",
  }
  local reg_ok = true
  for _, did in ipairs(expected_ids) do
    if not (TheApp.diseases and TheApp.diseases[did]) then
      reg_ok = false
      break
    end
  end
  assert_ok(reg_ok, "Strange Symptoms registered all 6 custom conditions in TheApp.diseases")

  -- Open UIModDiseases (Ctrl+Shift+D) cleanly
  fire_hotkey(ui, "d", { ctrl = true, shift = true })
  local UIModDiseases = rawget(_G, "UIModDiseases")
  local dwin = UIModDiseases and ui:getWindow(UIModDiseases)
  assert_ok(dwin ~= nil, "Strange Symptoms Codex (Ctrl+Shift+D) opened cleanly")
  if dwin then dwin:close() end

  -- Discover a custom disease on this hospital & spawn a real live patient (also tests Save/Load!)
  local target_disease = TheApp.diseases.chronic_indecision
  if target_disease and ui.hospital.research and ui.hospital.research.discoverDisease then
    pcall(ui.hospital.research.discoverDisease, ui.hospital.research, target_disease)
  end
  local pat, perr = bd_engine.spawnTestPatient(world, "chronic_indecision")
  assert_ok(pat ~= nil and pat.disease and pat.disease.id == "chronic_indecision",
    "Spawned live Strange Symptoms patient (Chronic Indecision) for Save/Load & Casebook test", perr)
  ctx.custom_disease_patient = pat

  -- Open vanilla Drug Casebook directly on Chronic Indecision -> docked UICasebookExpansionCard
  local UICasebook = rawget(_G, "UICasebook")
  if UICasebook then
    ui:addWindow(UICasebook(ui, "chronic_indecision"))
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UICasebook = rawget(_G, "UICasebook")
  local UICasebookExpansionCard = rawget(_G, "UICasebookExpansionCard")
  local UIDirectorCasebookBar = rawget(_G, "UIDirectorCasebookBar")
  local cb = UICasebook and ui:getWindow(UICasebook)
  local cbcard = UICasebookExpansionCard and ui:getWindow(UICasebookExpansionCard)
  local cbbar = UIDirectorCasebookBar and ui:getWindow(UIDirectorCasebookBar)
  assert_ok(cb ~= nil and cbcard ~= nil and cbbar ~= nil,
    "UICasebook displays Strange Symptoms & dual-docked UIDirectorCasebookBar (left) + UICasebookExpansionCard (right)")
  -- Phase 3 check (d): Dual-dock zero bounding-box overlap against UICasebook and each other!
  if cb and cbbar and cbcard then
    assertNoOverlap(cbbar, cb, "UIDirectorCasebookBar <-> UICasebook non-overlap")
    assertNoOverlap(cbcard, cb, "UICasebookExpansionCard <-> UICasebook non-overlap")
    assertNoOverlap(cbbar, cbcard, "UIDirectorCasebookBar <-> UICasebookExpansionCard non-overlap")
    assert_ok((cbbar.x + cbbar.width) <= cb.x and cbcard.x >= (cb.x + cb.width),
      string.format("UICasebook dual-dock flanking cleanly (left=%s host=%s right=%s)",
        fmtRect(cbbar), fmtRect(cb), fmtRect(cbcard)))
  end
  take_shot(ui, "25_strange_symptoms_casebook.png")
  if cb then cb:close() end
  assert_ok(ui:getWindow(UICasebookExpansionCard) == nil and ui:getWindow(UIDirectorCasebookBar) == nil,
    "UICasebook dual-dock cards both closed with zero orphan")

  -- 2. Unified Floor Heatmaps (ModLoader.registerMapOverlay): Thermal -> Queues -> Hygiene -> Zones -> OFF
  local overlays = ModLoader.getMapOverlays and ModLoader.getMapOverlays() or {}
  assert_ok(#overlays >= 4, "ModLoader registered all 4 Floor Heatmaps (" .. tostring(#overlays) .. ")")
  -- Scroll to main clinic so thermal heatmap looks rich
  if ui.hospital.staff and ui.hospital.staff[1] and ui.hospital.staff[1].tile_x then
    local s1 = ui.hospital.staff[1]
    local sx, sy = app.map:WorldToScreen(s1.tile_x, s1.tile_y)
    ui:scrollMapTo(sx, sy)
  end
  ModLoader.setMapOverlay("thermal")
  assert_ok(ModLoader.getActiveMapOverlay() == "thermal", "Activated Thermal Floor Heatmap cleanly")
  wait_until_tick = tick_counter + 6
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "21_thermal_heatmap.png")
  -- Cycle through all remaining heatmaps -> OFF and verify zero layer-4 leaks!
  ModLoader.cycleMapOverlay()
  assert_ok(ModLoader.getActiveMapOverlay() == "queues", "Cycled to Queues Floor Heatmap")
  ModLoader.cycleMapOverlay()
  assert_ok(ModLoader.getActiveMapOverlay() == "hygiene", "Cycled to Hygiene Floor Heatmap")
  ModLoader.cycleMapOverlay()
  assert_ok(ModLoader.getActiveMapOverlay() == "zones", "Cycled to Zones Floor Heatmap")
  ModLoader.cycleMapOverlay()
  assert_ok(ModLoader.getActiveMapOverlay() == nil, "Cycled Floor Heatmaps back to OFF with zero leaks")

  -- 3. Multi-Room Wing Blueprints: capture, CTHWP1 share code round-trip, 90-deg rotation, LIVE multi-room stamp!
  local Wing = ModLoader.requireModFile("room_blueprints", "wing_blueprints.lua")
  local cap_wing, cap_err = Wing.capturePlot(1, world, ui.hospital)
  assert_ok(cap_wing ~= nil and #(cap_wing.rooms or {}) >= 2,
    "Wing Blueprint captured live multi-room hospital wing (" .. tostring(cap_wing and #(cap_wing.rooms or {})) .. " rooms)", cap_err)
  if cap_wing then
    local wcode, wexp_err = Wing.exportShareCode(cap_wing)
    assert_ok(type(wcode) == "string" and wcode:sub(1, 7) == "CTHWP1:", "Exported CTHWP1 multi-room Wing Share Code", wexp_err)
    if wcode then
      local wdec, wimp_err = Wing.importShareCode(wcode, ui.hospital, world)
      assert_ok(wdec ~= nil and #(wdec.rooms or {}) == #(cap_wing.rooms or {}),
        "CTHWP1 Wing Share Code imported cleanly with exact room count", wimp_err)
    end
  end

  -- Purchase an extra clean plot if available so we have huge open room for a Starter Clinic Wing!
  local map_th = world.map.th
  local pidx = ui.hospital:getPlayerIndex()
  for pid = 1, 30 do
    if pid ~= ctx.purchased_plot and map_th:isParcelPurchasable(pid, pidx) then
      local price = world.map:getParcelPrice(pid) or 0
      if ui.hospital.balance < price + 40000 then ui.hospital.balance = price + 50000 end
      if ui.hospital:purchasePlot(pid) then
        ctx.wing_plot = pid
        break
      end
    end
  end
  if ui.hospital.balance < 30000 then ui.hospital.balance = 45000 end

  local starter_wings = Wing.getStarterWings(ui.hospital, world)
  assert_ok(#starter_wings >= 2, "Built-in Pro Starter Wings present (" .. tostring(#starter_wings) .. ")")
  local wing_to_stamp = starter_wings[1]
  local w_rot = Wing.rotateWing(wing_to_stamp, 1)
  local wtx, wty = nil, nil
  for _, cand_wing in ipairs({ w_rot, wing_to_stamp }) do
    for ty = 2, world.map.height - cand_wing.height - 1 do
      for tx = 2, world.map.width - cand_wing.width - 1 do
        local fl = map_th:getCellFlags(tx, ty)
        if fl and fl.buildable and fl.hospital and fl.owner == pidx then
          local v = Wing.validateWingPlacement(cand_wing, tx, ty, world, ui.hospital)
          if v and v.valid then
            wtx, wty, wing_to_stamp = tx, ty, cand_wing
            break
          end
        end
      end
      if wtx then break end
    end
    if wtx then break end
  end
  assert_ok(wtx ~= nil, "Found valid hospital site for multi-room Wing Blueprint")
  if wtx then
    local built_rooms, berr = Wing.buildWing(wing_to_stamp, wtx, wty, world, ui.hospital, ui)
    assert_ok(type(built_rooms) == "table" and #built_rooms >= 2,
      "LIVE Multi-Room Wing Blueprint stamped cleanly (" .. tostring(built_rooms and #built_rooms) .. " rooms + corridor)", berr)
    local sx, sy = app.map:WorldToScreen(wtx + math.floor(wing_to_stamp.width / 2), wty + math.floor(wing_to_stamp.height / 2))
    ui:scrollMapTo(sx, sy)
  end
  wait_until_tick = tick_counter + 6
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "22_wing_blueprint_stamped.png")

  -- 4. Live Town Map Upgrade (UITownMap + UITownLogisticsCard + 23_town_map_live.png)
  local UITownMap = rawget(_G, "UITownMap")
  if UITownMap then
    ui:addWindow(UITownMap(ui))
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UITownMap = rawget(_G, "UITownMap")
  local UITownLogisticsCard = rawget(_G, "UITownLogisticsCard")
  local tm = UITownMap and ui:getWindow(UITownMap)
  local tmcard = UITownLogisticsCard and ui:getWindow(UITownLogisticsCard)
  assert_ok(tm ~= nil and tmcard ~= nil, "UITownMap docked UITownLogisticsCard with live tactical overlays")
  take_shot(ui, "23_town_map_live.png")
  if tm then tm:close() end
  assert_ok(ui:getWindow(UITownLogisticsCard) == nil, "UITownLogisticsCard closed with zero orphan")

  -- 5. Living Staff 2.0 (Mentor Apprenticeship + Staff Chemistry + Honorifics & $250 Commendation + Architect drawback query)
  local ls_career = ModLoader.requireModFile("living_staff", "career.lua")
  local ls_chem = ModLoader.requireModFile("living_staff", "chemistry.lua")
  local qol_arch = ModLoader.requireModFile("director_qol", "architect.lua")
  local Doctor = rawget(_G, "Doctor")
  local docs = {}
  for _, s in ipairs(ui.hospital.staff or {}) do
    if Doctor and class.is(s, Doctor) and not s.fired then docs[#docs + 1] = s end
  end
  if #docs >= 2 then
    ls_career.recordMentorship(docs[1], docs[2])
    local qreq = { staff = docs[1] }
    ModLoader.emit("living_staff_query", qreq)
    assert_ok(qreq.is_protege == true and type(qreq.trained_by) == "string" and #qreq.trained_by > 0,
      "Living Staff 2.0 Mentor Apprenticeship recorded Protege legacy ('Trained by " .. tostring(qreq.trained_by) .. "')")
    local hon = ls_career.cycleHonorific(docs[1])
    assert_ok(type(hon) == "string" and #hon > 0, "Living Staff 2.0 cycled custom honorific ('" .. tostring(hon) .. "')")
    local comm_ok = ls_career.awardCommendation(docs[1], ui.hospital, ui)
    assert_ok(comm_ok == true, "Living Staff 2.0 awarded $250 Gold Commendation cleanly")
  end
  assert_ok(pcall(ls_chem.isBedsideDreamTeamActive, ui.hospital), "Living Staff 2.0 Chemistry evaluation ran cleanly")
  assert_ok(pcall(qol_arch.profileHasDrawback, docs[1] and docs[1].profile), "Director QoL Auto-Hire drawback query ran cleanly")

  -- 6. Rival Diplomacy (Medical Alliance + Counter-PR) & "The Daily Quack" Gazette (24_daily_quack_gazette.png)
  local rst = ctx.rivals_mod.getState()
  if rst and rst.rivals and rst.rivals[1] then
    local rid = rst.rivals[1].id
    if ui.hospital.balance < 10000 then ui.hospital.balance = 20000 end
    local aok = ctx.rivals_mod.formAlliance(rid, ui, world)
    assert_ok(aok == true, "Formed Rival Medical Alliance cleanly with " .. tostring(rst.rivals[1].name))
    if rst.rivals[2] then
      local prok = ctx.rivals_mod.launchCounterPR(rst.rivals[2].id, ui, world)
      assert_ok(prok == true, "Launched Counter-PR Campaign cleanly against " .. tostring(rst.rivals[2].name))
    end
  end
  fire_hotkey(ui, "n", { ctrl = true, shift = true })
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIGazette = rawget(_G, "UIGazette")
  local gaz_mod = ModLoader.requireModFile("rival_market", "gazette.lua")
  local gwin = UIGazette and ui:getWindow(UIGazette)
  local gdata = gaz_mod.getGazette(world)
  assert_ok(gwin ~= nil and gdata ~= nil and #(gdata.feed or {}) >= 3,
    "The Daily Quack Gazette (Ctrl+Shift+N) opened with live cross-mod Chronicle feed (" .. tostring(gdata and #(gdata.feed or {})) .. " stories)")
  take_shot(ui, "24_daily_quack_gazette.png")
  if gwin then gwin:close() end

  -- 7. Day/Night Shift Cycle (Night Shift Tint) + Overhead Room Status Badges + Rush Boss Wave (26_night_shift_badges.png)
  local shift_mod = ModLoader.requireModFile("visual_juice", "shift_cycle.lua")
  shift_mod.setMode("night_bonus")
  shift_mod.setPreviewShift("night")
  assert_ok(shift_mod.isNightBonusActive(world) == true, "Visual Juice Night Shift Bonus Mode active cleanly")

  -- Make one machine smoking (<4 uses) & scroll onto it so overhead SMOKING! room badge draws cleanly
  local smoke_room = nil
  for _, r in pairs(world.rooms or {}) do
    if r and r.hospital == ui.hospital and r.is_active and not r.crashed then
      local m = findMachineInRoom(r)
      if m and m.strength and m.strength >= 4 then
        m.times_used = m.strength - 2
        smoke_room = r
        break
      end
    end
  end
  if smoke_room then
    local sx, sy = app.map:WorldToScreen(smoke_room.x + 2, smoke_room.y + 2)
    ui:scrollMapTo(sx, sy)
  end

  ctx.rush_engine = ModLoader.requireModFile("hospital_rush", "engine.lua")
  ctx.rush_engine.startRun(ui)
  local UIRushPerkDraft = rawget(_G, "UIRushPerkDraft")
  local d0 = UIRushPerkDraft and ui:getWindow(UIRushPerkDraft)
  if d0 then d0:onSelectPerk(nil, { perk_index = 1 }) end
  local boss_picked = ctx.rush_engine.triggerBossWave(world, ui, "bloaty_blitz")
  assert_ok(type(boss_picked) == "table" and boss_picked.is_boss == true,
    "Hospital Rush triggered Wave 3 Mega-Boss Crisis cleanly (" .. tostring(boss_picked and boss_picked.name) .. ")")
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local shift_mod = ModLoader.requireModFile("visual_juice", "shift_cycle.lua")
  take_shot(ui, "26_night_shift_badges.png")
  local dcnt, dshift = shift_mod.getDrawStats()
  assert_ok(dcnt > 0 and dshift == "night",
    "Visual Juice Day/Night Shift lighting actually rendered Night Shift tint (draws=" .. tostring(dcnt) .. ", shift=" .. tostring(dshift) .. ")")
  -- Restore Shift Cycle preview to Auto (Visual Only)
  shift_mod.setPreviewShift("auto")
  shift_mod.setMode("visual")

  -- 8. Live Epidemic Containment Radar (UIEpidemicRadar + ! INFECTED ! markers + 27_epidemic_radar.png)
  local EpidemicCls = rawget(_G, "Epidemic")
  local ep_pat = nil
  for _, p in ipairs(ui.hospital.patients or {}) do
    if p and not p.dead and not p.going_home and not p.cured and p.disease and p.tile_x then
      ep_pat = p
      break
    end
  end
  if EpidemicCls and ep_pat then
    if not ui.hospital.epidemic then
      ui.hospital.epidemic = EpidemicCls(ui.hospital, ep_pat)
    end
    local ep = ui.hospital.epidemic
    if ep then
      ep.ready_to_reveal = true
      pcall(ep.revealEpidemic, ep)
      if ep.startCoverUp then
        pcall(ep.startCoverUp, ep)
      end
      local ep_radar = ModLoader.requireModFile("director_qol", "epidemic_radar.lua")
      ep_radar.ensureRadarOpen(world)
      local sx, sy = app.map:WorldToScreen(ep_pat.tile_x, ep_pat.tile_y)
      ui:scrollMapTo(sx, sy)
      ctx.triggered_epidemic = true
    end
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIEpidemicRadar = rawget(_G, "UIEpidemicRadar")
  local UIRushHud = rawget(_G, "UIRushHud")
  if ctx.triggered_epidemic then
    local er = UIEpidemicRadar and ui:getWindow(UIEpidemicRadar)
    local rh = UIRushHud and ui:getWindow(UIRushHud)
    assert_ok(er ~= nil, "Live Epidemic auto-opened UIEpidemicRadar cleanly")
    -- Phase 3 check (c): Zero UIRushHud <-> UIEpidemicRadar collision (radar below Rush HUD)!
    if er and rh and rh.visible ~= false then
      assertNoOverlap(rh, er, "UIRushHud <-> UIEpidemicRadar non-overlap")
      assert_ok((er.y or 0) >= ((rh.y or 0) + (rh.height or 0)),
        string.format("UIEpidemicRadar clears UIRushHud vertically (radar.y=%d >= rush_bottom=%d)",
          math.floor(er.y or 0), math.floor((rh.y or 0) + (rh.height or 0))))
    else
      assert_ok(false, "Both UIRushHud and UIEpidemicRadar visible for collision check",
        string.format("rh=%s er=%s", fmtRect(rh), fmtRect(er)))
    end
    take_shot(ui, "27_epidemic_radar.png")
    -- Clean up epidemic cleanly before stress test & verify radar closes!
    if ui.hospital.epidemic and ui.hospital.epidemic.cancelEpidemic then
      ui.hospital.epidemic:cancelEpidemic()
      ui.hospital.epidemic = nil
    end
    local ep_radar = ModLoader.requireModFile("director_qol", "epidemic_radar.lua")
    ep_radar.ensureRadarOpen(world)
    assert_ok(ui:getWindow(UIEpidemicRadar) == nil, "UIEpidemicRadar auto-closed cleanly when Epidemic ended")
  end
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 9: Start Hospital Rush + Cross-Mod Stacking Checks + 300-TICK LIVE MULTI-MOD STRESS TEST!
steps[#steps + 1] = function(app, world, ui)
  ctx.rush_engine = ctx.rush_engine or ModLoader.requireModFile("hospital_rush", "engine.lua")
  if not ctx.rush_engine.getState().active then
    ctx.rush_engine.startRun(ui)
    local UIRushPerkDraft = rawget(_G, "UIRushPerkDraft")
    local draft = UIRushPerkDraft and ui:getWindow(UIRushPerkDraft)
    if draft then draft:onSelectPerk(nil, { perk_index = 1 }) end
  end
  local st = ctx.rush_engine.getState()
  st.pending_drafts = st.pending_drafts + 2
  ctx.rush_engine.selectPerk("turbo_handymen", false, ui)
  ctx.rush_engine.selectPerk("ergonomic_chairs", false, ui)

  local impact_txt = ctx.rush_engine.getQuarterImpactText and ctx.rush_engine.getQuarterImpactText() or ""
  assert_ok(type(impact_txt) == "string" and #impact_txt > 0 and not impact_txt:find("[|/\\[%]]"),
    "Hospital Rush quarter impact telemetry renders Font01V-safe string ('" .. tostring(impact_txt) .. "')")

  -- Cross-mod stacking probe: Staff:updateSpeed, Staff:tire, Machine:incrementUsageCounts
  local Handyman = rawget(_G, "Handyman")
  local Receptionist = rawget(_G, "Receptionist")
  local tested_hm, tested_doc = false, false
  for _, s in ipairs(ui.hospital.staff or {}) do
    if Handyman and class.is(s, Handyman) and not s.fired and not tested_hm then
      s:updateSpeed()
      s:tire(0.05)
      local f = s:getAttribute("fatigue")
      assert_ok(isFinite(f) and f >= 0, "Cross-mod Handyman speed + fatigue stacking finite & non-negative")
      tested_hm = true
    elseif (not Receptionist or not class.is(s, Receptionist)) and not tested_doc and not s.fired then
      s:tire(0.05)
      local f = s:getAttribute("fatigue")
      assert_ok(isFinite(f) and f >= 0, "Cross-mod Staff fatigue stacking finite & non-negative")
      tested_doc = true
    end
  end

  if ctx.stamped_room then
    local m = findMachineInRoom(ctx.stamped_room)
    if m then
      m:incrementUsageCounts(false, false)
      assert_ok(isFinite(m.times_used) and m.times_used >= 0, "Cross-mod Machine wear stacking finite & non-negative")
    end
  end

  -- REAL 300-TICK LIVE SIMULATION STRESS TEST WITH ALL 6 MODS ACTIVE SIMULTANEOUSLY!
  if world:isPaused() then world:setSpeed("Normal") end
  local stress_ok, stress_err = pcall(function()
    for _ = 1, 300 do
      world:onTick()
    end
  end)
  assert_ok(stress_ok, "300-tick live 6-mod simulation stress test completed with 0 errors", stress_err)
  assert_ok(isFinite(ui.hospital.balance) and isFinite(ui.hospital.reputation),
    string.format("Post-stress hospital financials finite (bal=$%d, rep=%d)",
      math.floor(ui.hospital.balance), math.floor(ui.hospital.reputation)))

  -- Verify no tiring staff has NaN/negative fatigue and no machine has negative times_used
  local bad_vals = 0
  for _, s in ipairs(ui.hospital.staff or {}) do
    if not s.isTiring or s:isTiring() then
      local f = s:getAttribute("fatigue")
      if f ~= nil and (not isFinite(f) or f < -0.001) then bad_vals = bad_vals + 1 end
    end
  end
  for _, r in pairs(world.rooms or {}) do
    if r and r.objects then
      for o in pairs(r.objects) do
        if o and o.isMachine and o:isMachine() and (not isFinite(o.times_used) or o.times_used < 0) then
          bad_vals = bad_vals + 1
        end
      end
    end
  end
  assert_ok(bad_vals == 0, "Zero NaN/negative staff fatigue or machine usage values after 300 ticks")

  ctx.rush_snapshot = {
    wave = st.wave,
    quarter = st.quarter,
    mutator_id = st.mutator_id,
    total_perks = ctx.rush_engine.getTotalPerkCount(),
  }
  wait_until_tick = tick_counter + 6
end

-- Step 10: Full 6-Mod SaveGameFile -> LoadGameFile -> 60 Post-Load Live Ticks!
steps[#steps + 1] = function(app, world, ui)
  local save_ok, save_err = pcall(SaveGameFile, cfg.test_save_path)
  assert_ok(save_ok, "Post-stress 6-Mod SaveGameFile succeeded with mod_transient dialogs open", save_err)
  if save_ok then
    local load_ok, load_err = pcall(LoadGameFile, cfg.test_save_path)
    assert_ok(load_ok, "Post-stress 6-Mod LoadGameFile round-trip succeeded cleanly", load_err)
    reload_done = load_ok
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  assert_ok(TheApp.world ~= nil and TheApp.ui ~= nil, "World and UI healthy after LoadGameFile")
  local st = ctx.rush_engine.getState()
  local snap = ctx.rush_snapshot
  assert_ok(st.active and st.wave == snap.wave and st.quarter == snap.quarter
      and st.mutator_id == snap.mutator_id and ctx.rush_engine.getTotalPerkCount() == snap.total_perks,
    "Hospital Rush exact state restored after stress Save/Load")
  local rst = ctx.rivals_mod.getState()
  assert_ok(rst ~= nil and #(rst.patents or {}) == ctx.rivals_patents_before_save,
    "Rival Market patents restored after stress Save/Load")

  local post_ok, post_err = pcall(function()
    for _ = 1, 60 do
      TheApp.world:onTick()
    end
  end)
  assert_ok(post_ok, "60 post-load live simulation ticks ran cleanly with 0 errors", post_err)

  -- Round 8: Test Total-Conversion Game Modes 1, 2, 3 (in-place activation, live gameplay, 4K showcase, Save/Load!)
  -- Mode 1: 911 Trauma Command ("trauma_911") + 29_mode_trauma_911.png
  local trauma_eng = ModLoader.requireModFile("mode_trauma_911", "engine.lua")
  ModLoader.activateGameModeInPlace("trauma_911")
  assert_ok(ModLoader.isGameModeActive("trauma_911") == true and ModLoader.isGameModeActive("black_market") == false,
    "Activated Game Mode 1: 911 Trauma Command exclusively")
  if ui.hospital.balance < 15000 then ui.hospital.balance = 25000 end
  local w_ok = trauma_eng.triggerDisasterWave(TheApp.world, TheApp.ui)
  assert_ok(w_ok ~= false and trauma_eng.getActiveVictimCount() >= 1,
    "911 Trauma Command spawned live disaster wave victims (" .. tostring(trauma_eng.getActiveVictimCount()) .. ")")
  assert_ok(trauma_eng.computeGoldenHourMultiplier(0) >= 2.0,
    "911 Trauma Command Golden Hour multiplier active (>= 2.0x)")
  local adr_ok = trauma_eng.activateAdrenalineSurge(TheApp.ui)
  assert_ok(adr_ok ~= false, "911 Trauma Command Adrenaline Surge protocol fired cleanly")
  ModLoader.getGameMode("trauma_911").open_ui(TheApp.ui, app)
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UITraumaPanel = rawget(_G, "UITraumaPanel")
  local trauma_eng = ModLoader.requireModFile("mode_trauma_911", "engine.lua")
  assert_ok(ui:getWindow(UITraumaPanel) ~= nil, "UITraumaPanel opened cleanly")
  take_shot(ui, "29_mode_trauma_911.png")
  ctx.trauma_wave_before_save = trauma_eng.getState().wave
  local ok_s1, err_s1 = pcall(SaveGameFile, cfg.test_save_path)
  assert_ok(ok_s1, "911 Trauma Command SaveGameFile succeeded", err_s1)
  if ok_s1 then
    local ok_l1, err_l1 = pcall(LoadGameFile, cfg.test_save_path)
    assert_ok(ok_l1, "911 Trauma Command LoadGameFile succeeded", err_l1)
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local trauma_eng = ModLoader.requireModFile("mode_trauma_911", "engine.lua")
  assert_ok(ModLoader.isGameModeActive("trauma_911") == true
      and trauma_eng.getState().wave == ctx.trauma_wave_before_save,
    "911 Trauma Command active mode & wave restored cleanly after Save/Load")

  -- Mode 2: Back-Alley Syndicate ("black_market") + 30_mode_black_market.png
  local bm_eng = ModLoader.requireModFile("mode_black_market", "engine.lua")
  ModLoader.activateGameModeInPlace("black_market")
  assert_ok(ModLoader.isGameModeActive("black_market") == true and ModLoader.isGameModeActive("trauma_911") == false,
    "Switched cleanly to Game Mode 2: Back-Alley Syndicate (Trauma deactivated)")
  if ui.hospital.balance < 25000 then ui.hospital.balance = 35000 end
  bm_eng.toggleSmuggledGear(ui)
  bm_eng.toggleCutRateDrugs(ui)
  local up_ok = bm_eng.buyUpgrade("cayman_account", ui)
  assert_ok(up_ok == true, "Back-Alley Syndicate bought Offshore Cayman Account upgrade")
  local sab_ok = bm_eng.sabotageRival(ui)
  assert_ok(sab_ok == true, "Back-Alley Syndicate sabotaged rival clinic & emitted Daily Quack scoop")
  bm_eng.addHeat(90, world, "E2E Ministry Audit")
  local bm_st = bm_eng.getState()
  assert_ok(bm_st.heat >= 85 and (bm_st.raid_days_left or 0) > 0,
    "Back-Alley Syndicate Heat >= 85% triggered Ministry Raid countdown cleanly (" .. tostring(bm_st.raid_days_left) .. "d)")
  ModLoader.getGameMode("black_market").open_ui(ui, app)
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UISyndicatePanel = rawget(_G, "UISyndicatePanel")
  local bm_eng = ModLoader.requireModFile("mode_black_market", "engine.lua")
  assert_ok(ui:getWindow(UISyndicatePanel) ~= nil, "UISyndicatePanel opened cleanly")
  take_shot(ui, "30_mode_black_market.png")
  ctx.bm_heat_before_save = bm_eng.getState().heat
  local ok_s2, err_s2 = pcall(SaveGameFile, cfg.test_save_path)
  assert_ok(ok_s2, "Back-Alley Syndicate SaveGameFile succeeded", err_s2)
  if ok_s2 then
    local ok_l2, err_l2 = pcall(LoadGameFile, cfg.test_save_path)
    assert_ok(ok_l2, "Back-Alley Syndicate LoadGameFile succeeded", err_l2)
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local bm_eng = ModLoader.requireModFile("mode_black_market", "engine.lua")
  local bm_st = bm_eng.getState()
  assert_ok(ModLoader.isGameModeActive("black_market") == true
      and bm_st.heat == ctx.bm_heat_before_save
      and bm_st.upgrades and bm_st.upgrades.cayman_account == true,
    "Back-Alley Syndicate Heat & Upgrades restored cleanly after Save/Load")

  -- Mode 3: Chief Surgeon RPG ("chief_rpg") + 31_mode_chief_rpg.png
  local chief_eng = ModLoader.requireModFile("mode_chief_rpg", "engine.lua")
  ModLoader.activateGameModeInPlace("chief_rpg")
  assert_ok(ModLoader.isGameModeActive("chief_rpg") == true and ModLoader.isGameModeActive("black_market") == false,
    "Switched cleanly to Game Mode 3: Chief Surgeon RPG")
  local chief_doc = chief_eng.getChief()
  assert_ok(chief_doc ~= nil and chief_eng.isChiefAlive(chief_doc) == true,
    "Chief Surgeon RPG spawned live physical Chief Doctor avatar in hospital")
  chief_eng.grantXP(160, "E2E Emergency Surgery")
  local cst = chief_eng.getState()
  assert_ok(cst.level >= 2 and cst.skill_points >= 1,
    "Chief Surgeon RPG leveled up cleanly (Lv " .. tostring(cst.level) .. ", SP " .. tostring(cst.skill_points) .. ")")
  local sk_ok = chief_eng.upgradeSkill("sharp_insight")
  assert_ok(sk_ok == true and chief_eng.getSkillRank("sharp_insight") >= 1,
    "Chief Surgeon RPG upgraded Sharp Insight skill cleanly")
  local ab1 = chief_eng.castAbility("miracle_diagnosis", ui)
  local ab2 = chief_eng.castAbility("field_rescue", ui)
  assert_ok(ab1 == true and ab2 == true,
    "Chief Surgeon RPG cast Miracle Diagnosis & Field Rescue active abilities cleanly")
  chief_eng.jumpToChief(ui)
  ModLoader.getGameMode("chief_rpg").open_ui(ui, app)
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIChiefPanel = rawget(_G, "UIChiefPanel")
  local chief_eng = ModLoader.requireModFile("mode_chief_rpg", "engine.lua")
  assert_ok(ui:getWindow(UIChiefPanel) ~= nil, "UIChiefPanel opened cleanly")
  take_shot(ui, "31_mode_chief_rpg.png")
  ctx.chief_lv_before_save = chief_eng.getState().level
  local ok_s3, err_s3 = pcall(SaveGameFile, cfg.test_save_path)
  assert_ok(ok_s3, "Chief Surgeon RPG SaveGameFile succeeded", err_s3)
  if ok_s3 then
    local ok_l3, err_l3 = pcall(LoadGameFile, cfg.test_save_path)
    assert_ok(ok_l3, "Chief Surgeon RPG LoadGameFile succeeded", err_l3)
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local chief_eng = ModLoader.requireModFile("mode_chief_rpg", "engine.lua")
  assert_ok(ModLoader.isGameModeActive("chief_rpg") == true
      and chief_eng.getState().level == ctx.chief_lv_before_save
      and chief_eng.getSkillRank("sharp_insight") >= 1
      and chief_eng.getChief() ~= nil,
    "Chief Surgeon RPG preserved Chief identity, Level & Skills after Save/Load")

  -- Transition to Map Editor -> Main Menu to verify full lifecycle cleanup & launch Mode 4 from Main Menu Hub!
  allow_non_game_tick = true
  local ok_me, err_me = pcall(app.mapEdit, app)
  assert_ok(ok_me, "App:mapEdit() opened cleanly after 11-mod & 3-mode run", err_me)
  wait_until_tick = tick_counter + 10
end

-- Step 11: Verify Map Editor isolation -> Transition to Main Menu -> Open UIGameModesMenu (28_gamemodes_menu.png) -> Launch Roguelite Draft Climb!
steps[#steps + 1] = function(app, world, ui)
  assert_ok(ModLoader.isMapEditor(TheApp.ui) == true, "ModLoader.isMapEditor(ui) == true in Map Editor")
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  assert_ok(TheApp.ui:getWindow(UICorsixQuickBar) == nil, "UICorsixQuickBar hidden cleanly in Map Editor")
  assert_ok(ModLoader.getActiveGameMode() == nil, "Game Mode deactivated cleanly in Map Editor")
  assert_ok(ctx.rush_engine.getState().active == false, "Hospital Rush cleared on Map Editor transition")
  assert_ok(ctx.vj_popups.getPopupCount() == 0, "Visual Juice popups cleared on Map Editor transition")

  local ok_mm, err_mm = pcall(app.loadMainMenu, app)
  assert_ok(ok_mm, "App:loadMainMenu() returned cleanly from Map Editor", err_mm)
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIMainMenu = rawget(_G, "UIMainMenu")
  local mm = TheApp.ui and UIMainMenu and TheApp.ui:getWindow(UIMainMenu)
  assert_ok(mm ~= nil, "Main Menu active with zero errors after full lifecycle cycle")
  -- Verify Main Menu has both Game Modes & Mods buttons
  local has_gm_btn, has_mods_btn = false, false
  for _, p in ipairs(mm and mm.panels or {}) do
    local lbl = type(p.label) == "string" and p.label or ""
    if lbl:find("Game Modes", 1, true) or lbl == "Modes" then has_gm_btn = true end
    if lbl:find("Mods", 1, true) then has_mods_btn = true end
  end
  assert_ok(has_gm_btn and has_mods_btn, "Main Menu displays both Game Modes and Mods buttons")

  -- Open UIGameModesMenu on Main Menu, select Roguelite Draft Climb, capture 28_gamemodes_menu.png!
  ModLoader.openGameModesMenu(TheApp.ui, "menu")
  wait_until_tick = tick_counter + 6
end
steps[#steps + 1] = function(app, world, ui)
  local UIGameModesMenu = rawget(_G, "UIGameModesMenu")
  local gm = TheApp.ui and UIGameModesMenu and TheApp.ui:getWindow(UIGameModesMenu)
  assert_ok(gm ~= nil and #(gm.entries or {}) == 5,
    "UIGameModesMenu opened on Main Menu with Classic + 4 Total-Conversion Modes")
  if gm then
    -- Select Roguelite Draft Climb entry
    local rog_idx = 5
    for i, e in ipairs(gm.entries or {}) do
      if e.id == "roguelite_draft" then rog_idx = i; break end
    end
    gm:onClickRow(nil, { row_index = rog_idx })
    take_shot(TheApp.ui, "28_gamemodes_menu.png")
    -- Launch Level 1 directly from Main Menu via Launch Mode! button!
    gm:onLaunchOrActivate()
  end
  wait_until_tick = tick_counter + 18
end

-- Step 12: Verify Mode 4 (Roguelite Draft Climb) launched fresh from Main Menu -> Tech-Tree Lock -> Starter Draft #1 (32_mode_roguelite_draft.png) -> Save/Load -> Classic Isolation -> Main Menu Exit!
steps[#steps + 1] = function(app, world, ui)
  local rog_eng = ModLoader.requireModFile("mode_roguelite_draft", "engine.lua")
  local UIRogueliteDraft = rawget(_G, "UIRogueliteDraft")
  assert_ok(TheApp.world ~= nil and TheApp.ui ~= nil and ModLoader.isGameModeActive("roguelite_draft") == true,
    "Main Menu Launch Mode! started Level 1 directly in Roguelite Draft Climb")
  assert_ok(rog_eng.isRoomUnlocked("gp") and rog_eng.isRoomUnlocked("staff_room") and rog_eng.isRoomUnlocked("toilets")
      and not rog_eng.isRoomUnlocked("inflation"),
    "Roguelite Draft Climb locked non-starter tech tree cleanly (only GP/Staff/Toilets unlocked)")
  -- Close Level 1 intro UIInformation/UIFax popup if present so Starter Draft shines cleanly
  local UIInformation = rawget(_G, "UIInformation")
  local info_w = UIInformation and TheApp.ui:getWindow(UIInformation)
  if info_w then info_w:close() end
  local UIFax = rawget(_G, "UIFax")
  local fx = UIFax and TheApp.ui:getWindow(UIFax)
  if fx then fx:close() end
  local draft = UIRogueliteDraft and TheApp.ui:getWindow(UIRogueliteDraft)
  if not draft then
    ModLoader.getGameMode("roguelite_draft").open_ui(TheApp.ui, app)
    local UIRoguelitePanel = rawget(_G, "UIRoguelitePanel")
    local rp = UIRoguelitePanel and TheApp.ui:getWindow(UIRoguelitePanel)
    if rp then rp:onOpenDraft() end
    draft = UIRogueliteDraft and TheApp.ui:getWindow(UIRogueliteDraft)
  end
  local rog_st = rog_eng.getState()
  local rolled = (draft and draft.current_choices) or (rog_st and rog_st.current_choices) or {}
  assert_ok(draft ~= nil and #rolled == 3,
    "Roguelite Starter Draft #1 opened with 3 Department Pack choices (" .. tostring(#rolled) .. ")")
  take_shot(TheApp.ui, "32_mode_roguelite_draft.png")
  if draft then
    local unlocked_before = 0
    for _, v in pairs(rog_eng.getState().unlocked_rooms or {}) do if v then unlocked_before = unlocked_before + 1 end end
    draft:onSelectCard(nil, { choice_index = 1 })
    local unlocked_after = 0
    for _, v in pairs(rog_eng.getState().unlocked_rooms or {}) do if v then unlocked_after = unlocked_after + 1 end end
    assert_ok(unlocked_after > unlocked_before,
      "Selecting Roguelite Department Pack unlocked new rooms (" .. tostring(unlocked_before) .. " -> " .. tostring(unlocked_after) .. ")")
    ctx.rog_unlocked_before_save = unlocked_after
  end
  local ok_s4, err_s4 = pcall(SaveGameFile, cfg.test_save_path)
  assert_ok(ok_s4, "Roguelite Draft Climb SaveGameFile succeeded", err_s4)
  if ok_s4 then
    local ok_l4, err_l4 = pcall(LoadGameFile, cfg.test_save_path)
    assert_ok(ok_l4, "Roguelite Draft Climb LoadGameFile succeeded", err_l4)
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local rog_eng = ModLoader.requireModFile("mode_roguelite_draft", "engine.lua")
  local unlocked_restored = 0
  for _, v in pairs(rog_eng.getState().unlocked_rooms or {}) do if v then unlocked_restored = unlocked_restored + 1 end end
  assert_ok(ModLoader.isGameModeActive("roguelite_draft") == true
      and unlocked_restored == ctx.rog_unlocked_before_save,
    "Roguelite Draft Climb restored active mode & unlocked rooms after Save/Load")

  -- Cross-mod check 1: Font01V clean labels across ALL registered HUD pills (zero / | [ ] < >)
  local pills = ModLoader.getHudPills and ModLoader.getHudPills() or {}
  local bad_pill = nil
  local bd_pill_txt = nil
  for _, p in ipairs(pills) do
    local txt = type(p.get_text) == "function" and p.get_text(TheApp.ui, TheApp.world) or (p.label or p.id)
    txt = tostring(txt or "")
    if txt:find("[/|%[%]<>]") then
      bad_pill = tostring(p.id) .. "=" .. txt
    end
    if p.id == "diseases" then
      bd_pill_txt = txt
    end
  end
  assert_ok(bad_pill == nil, "All HUD pills use Font01V-safe ASCII (no / | [ ] < >)", bad_pill)
  assert_ok(bd_pill_txt ~= nil and not bd_pill_txt:find("/", 1, true),
    "Strange Symptoms pill text uses Font01V-safe format (" .. tostring(bd_pill_txt) .. ")")

  -- Cross-mod check 2: Canonical snapshot key includes hospital name & varies by hourOfDay on same day
  local snap_k1 = ModLoader.getWorldSnapshotKey(TheApp.world)
  local gd = TheApp.world and TheApp.world.game_date
  local snap_k2 = snap_k1
  if gd and gd._hour ~= nil then
    local saved_h = gd._hour
    gd._hour = (saved_h + 1) % 24
    snap_k2 = ModLoader.getWorldSnapshotKey(TheApp.world)
    gd._hour = saved_h
  end
  local hosp_name = TheApp.world and TheApp.world.hospitals and TheApp.world.hospitals[1]
    and ModLoader.unwrapString(TheApp.world.hospitals[1].name, "") or ""
  assert_ok(type(snap_k1) == "string" and snap_k1 ~= snap_k2
      and (hosp_name == "" or snap_k1:find(hosp_name, 1, true) ~= nil),
    "Canonical ModLoader.getWorldSnapshotKey distinguishes same-day hours & hospital name")

  -- Cross-mod check 3: Roguelite x Director QoL (unlockAllRooms blocked), Room/Wing Blueprints, Strange Symptoms syncWorld
  local qol_arch = ModLoader.requireModFile("director_qol", "architect.lua")
  local locked_rid = nil
  for rid, disc in pairs(TheApp.ui.hospital.room_discoveries or {}) do
    if disc and not rog_eng.isRoomUnlocked(rid) then
      locked_rid = rid
      break
    end
  end
  local unl_n, unl_reason = qol_arch.unlockAllRooms(TheApp.ui.hospital)
  assert_ok(unl_n == 0 and unl_reason == "roguelite_locked"
      and (not locked_rid or not rog_eng.isRoomUnlocked(locked_rid)),
    "Director QoL unlockAllRooms cleanly blocked during Roguelite Draft mode")

  local bp_core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
  local Wing = ModLoader.requireModFile("room_blueprints", "wing_blueprints.lua")
  local bp_room_id = locked_rid or "operating_theatre"
  local locked_bp = { room_id = bp_room_id, width = 4, height = 4, objects = {}, doors = {} }
  local bp_ok = bp_core.checkAvailability(locked_bp, TheApp.ui.hospital, TheApp.world, false)
  local wing_locked = {
    kind = "wing", name = "Locked Wing", width = 6, height = 6,
    rooms = { { dx = 0, dy = 0, blueprint = locked_bp } }, corridor_items = {},
  }
  local wing_ok = Wing.checkAvailability(wing_locked, TheApp.ui.hospital, TheApp.world)
  assert_ok(bp_ok == false and wing_ok == false,
    "Room Blueprints & Wing Blueprints both block undrafted rooms in Roguelite Draft (" .. tostring(bp_room_id) .. ")")

  local bd_engine = ModLoader.requireModFile("strange_symptoms", "engine.lua")
  bd_engine.syncWorld(TheApp.world)
  assert_ok(TheApp.world.available_diseases["disco_fever"] == nil
      and TheApp.world.available_diseases["heavy_metal"] == nil,
    "Strange Symptoms syncWorld does not unlock gated diseases while Roguelite Draft is active")

  -- Classic Mode Isolation check: switch back to Classic and verify ZERO Game Modes active!
  ModLoader.activateGameModeInPlace(nil)
  assert_ok(ModLoader.getActiveGameMode() == nil
      and not ModLoader.isGameModeActive("trauma_911")
      and not ModLoader.isGameModeActive("black_market")
      and not ModLoader.isGameModeActive("chief_rpg")
      and not ModLoader.isGameModeActive("roguelite_draft"),
    "Classic Mode switch cleanly deactivated all 4 Total-Conversion Game Modes")

  -- Cross-mod check 4: Gazette News tag & summary->body fallback (DRAFT/TRAUMA/SYNDIC)
  local rm_gazette = ModLoader.requireModFile("rival_market", "gazette.lua")
  ModLoader.emit("gazette_news", {
    source = "mode_roguelite_draft",
    category = "roguelite_draft",
    headline = "E2E DRAFT HEADLINE",
    summary = "Unique E2E Draft Body Summary",
  })
  local g_data = rm_gazette.getGazette(TheApp.world)
  local top_story = g_data and g_data.feed and g_data.feed[1]
  assert_ok(top_story ~= nil and top_story.tag == "DRAFT"
      and top_story.body == "Unique E2E Draft Body Summary",
    "Gazette normalized DRAFT tag & mapped summary->body cleanly (" .. tostring(top_story and top_story.tag) .. ")")

  -- Level 1 (0 AI rivals) compatibility across Back-Alley Syndicate, 911 Trauma, Chief RPG
  local bm_eng = ModLoader.requireModFile("mode_black_market", "engine.lua")
  ModLoader.activateGameModeInPlace("black_market")
  if TheApp.ui.hospital.balance < 10000 then TheApp.ui.hospital.balance = 15000 end
  local l1_sab = bm_eng.sabotageRival(TheApp.ui)
  assert_ok(l1_sab == true, "Level 1 Back-Alley Syndicate sabotage works cleanly with 0 AI rivals")

  local trauma_eng = ModLoader.requireModFile("mode_trauma_911", "engine.lua")
  ModLoader.activateGameModeInPlace("trauma_911")
  local l1_wave = trauma_eng.triggerDisasterWave(TheApp.world, TheApp.ui)
  assert_ok(l1_wave ~= false and trauma_eng.getActiveVictimCount() >= 1,
    "Level 1 911 Trauma Command spawned disaster convoy cleanly")

  local chief_eng = ModLoader.requireModFile("mode_chief_rpg", "engine.lua")
  local ls_traits = ModLoader.requireModFile("living_staff", "traits.lua")
  ModLoader.activateGameModeInPlace("chief_rpg")
  local chief_l1 = chief_eng.getChief()
  local chief_tr = chief_l1 and ls_traits.getTraits(chief_l1) or {}
  local has_drawback = false
  for _, tr in ipairs(chief_tr) do
    if tr and tr.drawback then has_drawback = true end
  end
  assert_ok(chief_l1 ~= nil and #chief_tr >= 1 and not has_drawback,
    "Level 1 Chief Surgeon hero spawned with positive Living Staff traits (0 drawbacks)")

  -- Chief RPG Miracle Diagnosis & Golden Scalpel hook chain preserves orig + executes cleanly
  chief_eng.grantXP(160, "E2E Chain Check")
  chief_eng.upgradeSkill("golden_scalpel")
  chief_eng.castAbility("miracle_diagnosis", TheApp.ui)
  local ls_career = ModLoader.requireModFile("living_staff", "career.lua")
  local chief_rec = ls_career.getRecord(chief_l1)
  local ls_diag_before = (chief_rec and chief_rec.diagnoses) or 0
  local d1 = TheApp.world.available_diseases and TheApp.world.available_diseases[1]
  local chain_ok = false
  if d1 and TheApp.world.spawn_points and TheApp.world.spawn_points[1] then
    local tp = TheApp.world:newEntity("Patient", 2, 1)
    tp:setDisease(d1)
    tp:setNextAction(SpawnAction("spawn", TheApp.world.spawn_points[1]))
    tp:setHospital(TheApp.ui.hospital)
    tp.diagnosis_progress = 0.05
    local mock_room = {
      staff_member = chief_l1,
      hospital = TheApp.ui.hospital,
      room_info = { id = "gp" },
      getStaffServiceQuality = function() return 0.5 end,
    }
    local diag_before = chief_eng.getState().stats.diagnosed or 0
    local ok_diag, err_diag = pcall(tp.completeDiagnosticStep, tp, mock_room)
    tp.getRoom = function() return mock_room end
    local ok_eff, err_eff = pcall(tp.isTreatmentEffective, tp)
    tp.getRoom = nil
    local chief_rec_after = ls_career.getRecord(chief_l1)
    local ls_diag_after = (chief_rec_after and chief_rec_after.diagnoses) or 0
    chain_ok = ok_diag and ok_eff and (tp.diagnosis_progress or 0) >= 1.0
      and (chief_eng.getState().stats.diagnosed or 0) > diag_before
      and ls_diag_after > ls_diag_before
    if not ok_diag then record("INFO", "Chief diag hook error: " .. tostring(err_diag)) end
    if not ok_eff then record("INFO", "Chief eff hook error: " .. tostring(err_eff)) end
  end
  assert_ok(chain_ok == true,
    "Chief RPG completeDiagnosticStep & isTreatmentEffective chain cleanly with Living Staff")

  -- Campaign Level Advance / Restart Mode Continuity: Level 1 -> Level 2 while Chief RPG active!
  local adv_ok, adv_err = pcall(app.loadLevel, app, 2, "full", nil, nil, nil, nil, nil, "TH.campaign")
  assert_ok(adv_ok, "Level advance (Level 1 -> Level 2) started cleanly while Chief RPG active", adv_err)
  wait_until_tick = tick_counter + 15
end
steps[#steps + 1] = function(app, world, ui)
  local chief_eng = ModLoader.requireModFile("mode_chief_rpg", "engine.lua")
  assert_ok(TheApp.world ~= nil and TheApp.world.map.level_number == 2
      and ModLoader.isGameModeActive("chief_rpg") == true
      and chief_eng.getChief() ~= nil,
    "Active Game Mode (Chief RPG) carried cleanly across Level 1 -> Level 2 advance")

  local ok_mm2, err_mm2 = pcall(app.loadMainMenu, app)
  assert_ok(ok_mm2, "Returned cleanly to Main Menu after Level 2 continuity check", err_mm2)
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  assert_ok(ModLoader.getActiveGameMode() == nil, "Main Menu cleared active Game Mode")
  -- Launch fresh Level 1 without pending mode -> must start in Classic Mode (zero leak)
  local c_ok, c_err = pcall(app.loadLevel, app, 1, "full", nil, nil, nil, nil, nil, "TH.campaign")
  assert_ok(c_ok, "Classic Level 1 launch after Main Menu succeeded cleanly", c_err)
  wait_until_tick = tick_counter + 15
end
steps[#steps + 1] = function(app, world, ui)
  assert_ok(TheApp.world ~= nil and ModLoader.getActiveGameMode() == nil
      and not ModLoader.isGameModeActive("chief_rpg")
      and not ModLoader.isGameModeActive("roguelite_draft"),
    "Fresh Classic Level 1 after Main Menu has zero leaked Game Modes")

  local ok_mm3, err_mm3 = pcall(app.loadMainMenu, app)
  assert_ok(ok_mm3, "Returned cleanly to final Main Menu", err_mm3)
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local orphan_transient = 0
  for _, w in ipairs(TheApp.ui.windows or {}) do
    if w.mod_transient then orphan_transient = orphan_transient + 1 end
  end
  assert_ok(orphan_transient == 0, "Zero orphaned mod_transient windows on final Main Menu")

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
  if ModLoader.isMapEditor(ui) then return end
  if not started then
    started = true
    step_idx = 0
    wait_until_tick = tick_counter + 15
  record("INFO", "game_ui_ready received; starting QuackWorks v1.0.0 11-Mod + 4 Game Modes Verification E2E")
  elseif reload_done then
    record("INFO", "game_ui_ready received after post-stress LoadGameFile reload")
  end
end)

ModLoader.on("tick", function(app, world, ui)
  tick_counter = tick_counter + 1
  if not started or finished then return end
  if not allow_non_game_tick then
    if not world or not ui or ui.map_editor then return end
  end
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
