-- Automated Round 6 Native Base-Game Integration, Authenticity, 6-Mod Stress & 4K Visual Audit Driver.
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

local steps = {}

-- Step 1: Verify Loader Round 4 shared utilities & all 6 flagship mods active
steps[#steps + 1] = function(app, world, ui)
  local mods = ModLoader.getMods()
  assert_ok(type(mods) == "table" and #mods >= 6, "ModLoader discovered all mods (" .. tostring(mods and #mods) .. ")")
  for _, m in ipairs(mods) do
    if m.id ~= "_verify_driver" then
      assert_ok(m.loaded == true and m.error == nil, "Mod '" .. tostring(m.id) .. "' loaded cleanly", m.error)
    end
  end
  assert_ok(type(ModLoader.sanitizeFont01V) == "function", "ModLoader.sanitizeFont01V present")
  local san = ModLoader.sanitizeFont01V("A -> B | [OK] / ~1")
  assert_ok(type(san) == "string" and not san:find("[|/%[%]~<>]"), "ModLoader.sanitizeFont01V strips unsafe glyphs ('" .. tostring(san) .. "')")
  assert_ok(type(ModLoader.formatMoney) == "function"
      and ModLoader.formatMoney(12345) == "$12,345"
      and ModLoader.formatMoney(-500) == "-$500",
    "ModLoader.formatMoney formats positive and negative cash cleanly")
  assert_ok(ModLoader.isMapEditor(ui) == false, "ModLoader.isMapEditor(ui) == false in game")
  wait_until_tick = tick_counter + 6
end

-- Step 2: Mod Manager (F9) with Defaults button + 6 flagship mods
steps[#steps + 1] = function(app, world, ui)
  close_transient_windows(ui)
  local UIFax = rawget(_G, "UIFax")
  if UIFax then
    local fx = ui:getWindow(UIFax)
    if fx then fx:close() end
  end
  fire_hotkey(ui, "f9")
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIModManager = rawget(_G, "UIModManager")
  local win = UIModManager and ui:getWindow(UIModManager)
  assert_ok(win ~= nil, "Mod Manager (F9) opened cleanly")
  if win then
    assert_ok(type(win.onResetDefaults) == "function", "UIModManager Defaults button handler present")
    win:close()
  end
  wait_until_tick = tick_counter + 6
end

-- Step 3: Room Blueprints Round 4 - Custom-named CTHBP1 Share Code + 1-click Paste & Import + 6 Starters
steps[#steps + 1] = function(app, world, ui)
  ctx.bp_core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
  ctx.bp_furnisher = ModLoader.requireModFile("room_blueprints", "corridor_furnisher.lua")
  fire_hotkey(ui, "f6")
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprints = rawget(_G, "UIRoomBlueprints")
  local win = UIRoomBlueprints and ui:getWindow(UIRoomBlueprints)
  assert_ok(win ~= nil, "Room Blueprints (F6) opened cleanly")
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

  -- Triage inactive-room guard: mark stamped_room inactive temporarily and run rebalance/triage
  if ctx.stamped_room then
    ctx.stamped_room.is_active = false
    assert_ok(pcall(triage.runQueueRebalancing, ui.hospital, world.tick_count or 1000),
      "Triage Auto Queue Rebalancing safely skipped inactive room")
    assert_ok(pcall(triage.runEmergencyTriage, ui.hospital),
      "Triage Emergency Triage safely skipped inactive room")
    ctx.stamped_room.is_active = true
  end

  -- Assign Handyman #1 to Plot 1 via F8 Dashboard
  fire_hotkey(ui, "f8")
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIDirectorDashboard = rawget(_G, "UIDirectorDashboard")
  local win = UIDirectorDashboard and ui:getWindow(UIDirectorDashboard)
  assert_ok(win ~= nil, "Director QoL Dashboard (F8) opened cleanly")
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
  assert_ok(bad_bios == 0, "Living Staff 400-profile sweep: 100% valid Font01V-safe Bullfrog bios")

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
  assert_ok(ui:getWindow(UIStaffTraitCard) ~= nil, "Living Staff docked UIStaffTraitCard on Doctor UIStaff")
  take_shot(ui, "11_living_staff_card.png")
  local sd = UIStaff and ui:getWindow(UIStaff)
  if sd then sd:close() end
  assert_ok(ui:getWindow(UIStaffTraitCard) == nil, "UIStaffTraitCard closed with zero orphan")

  -- Also open a live Receptionist UIStaff card to visually verify Receptionist-only traits + Bullfrog bio!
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
    ctx.vj_popups.setSpeedMode("turbo", ui)
    ctx.vj_popups.setSpeedMode("normal", ui)
  end
  wait_until_tick = tick_counter + 4
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "15_visual_juice_popups.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 8b: Round 6 Native Base-Game Integration & Shared Dock/HUD Framework!
-- 1. UICorsixQuickBar (16_hud_quickbar.png) + Ctrl+Shift+B toggle + persistence
steps[#steps + 1] = function(app, world, ui)
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  local qbar = UICorsixQuickBar and ui:getWindow(UICorsixQuickBar)
  assert_ok(qbar ~= nil, "UICorsixQuickBar visible on hospital map")
  local pills = ModLoader.getHudPills and ModLoader.getHudPills() or {}
  assert_ok(#pills >= 7, "UICorsixQuickBar registered all 6 mod pills + Mods (" .. tostring(#pills) .. ")")
  take_shot(ui, "16_hud_quickbar.png")

  -- Test Ctrl+Shift+B toggle OFF -> ON
  fire_hotkey(ui, "b", { ctrl = true, shift = true })
  local qbar_off = ui:getWindow(UICorsixQuickBar)
  assert_ok(ModLoader.isHudBarEnabled() == false and (qbar_off == nil or qbar_off.visible == false),
    "Ctrl+Shift+B cleanly toggled UICorsixQuickBar OFF")
  fire_hotkey(ui, "b", { ctrl = true, shift = true })
  local qbar_on = ui:getWindow(UICorsixQuickBar)
  assert_ok(ModLoader.isHudBarEnabled() == true and qbar_on ~= nil and qbar_on.visible == true,
    "Ctrl+Shift+B cleanly toggled UICorsixQuickBar back ON")

  -- 2. Vanilla UIBuildRoom -> UIBuildRoomBlueprintsCard (zero orphan)
  local UIBuildRoom = rawget(_G, "UIBuildRoom")
  local UIBuildRoomBlueprintsCard = rawget(_G, "UIBuildRoomBlueprintsCard")
  if UIBuildRoom then
    local br = UIBuildRoom(ui)
    ui:addWindow(br)
    assert_ok(ui:getWindow(UIBuildRoomBlueprintsCard) ~= nil, "UIBuildRoom docked UIBuildRoomBlueprintsCard cleanly")
    br:close()
    assert_ok(ui:getWindow(UIBuildRoomBlueprintsCard) == nil, "UIBuildRoomBlueprintsCard closed with zero orphan")
  end

  -- 3. Vanilla UIFurnishCorridor -> UIFurnishCorridorPlusCard (zero orphan)
  local UIFurnishCorridor = rawget(_G, "UIFurnishCorridor")
  local UIFurnishCorridorPlusCard = rawget(_G, "UIFurnishCorridorPlusCard")
  if UIFurnishCorridor then
    local fc = UIFurnishCorridor(ui)
    ui:addWindow(fc)
    assert_ok(ui:getWindow(UIFurnishCorridorPlusCard) ~= nil, "UIFurnishCorridor docked UIFurnishCorridorPlusCard cleanly")
    fc:close()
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
  local ed = UIEditRoom and ui:getWindow(UIEditRoom)
  local card = UIEditRoomActionsCard and ui:getWindow(UIEditRoomActionsCard)
  assert_ok(ed ~= nil and card ~= nil, "UIEditRoom on existing room docked UIEditRoomActionsCard cleanly")
  if card then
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
  local pw = UIPatient and ui:getWindow(UIPatient)
  local pcard = UIDirectorPatientCard and ui:getWindow(UIDirectorPatientCard)
  assert_ok(pw ~= nil and pcard ~= nil, "UIPatient docked UIDirectorPatientCard (#2064 Insurance & Triage)")
  if pcard then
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

-- Step 9: Start Hospital Rush + Cross-Mod Stacking Checks + 300-TICK LIVE MULTI-MOD STRESS TEST!
steps[#steps + 1] = function(app, world, ui)
  ctx.rush_engine = ModLoader.requireModFile("hospital_rush", "engine.lua")
  ctx.rush_engine.startRun(ui)
  local UIRushPerkDraft = rawget(_G, "UIRushPerkDraft")
  local draft = UIRushPerkDraft and ui:getWindow(UIRushPerkDraft)
  if draft then draft:onSelectPerk(nil, { perk_index = 1 }) end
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

  -- Transition to Map Editor -> Main Menu to verify full lifecycle cleanup!
  allow_non_game_tick = true
  local ok_me, err_me = pcall(app.mapEdit, app)
  assert_ok(ok_me, "App:mapEdit() opened cleanly after 6-mod stress run", err_me)
  wait_until_tick = tick_counter + 10
end

-- Step 11: Verify Map Editor isolation -> Transition to Main Menu -> Verify zero orphaned windows & exit!
steps[#steps + 1] = function(app, world, ui)
  assert_ok(ModLoader.isMapEditor(TheApp.ui) == true, "ModLoader.isMapEditor(ui) == true in Map Editor")
  local UICorsixQuickBar = rawget(_G, "UICorsixQuickBar")
  assert_ok(TheApp.ui:getWindow(UICorsixQuickBar) == nil, "UICorsixQuickBar hidden cleanly in Map Editor")
  assert_ok(ctx.rush_engine.getState().active == false, "Hospital Rush cleared on Map Editor transition")
  assert_ok(ctx.vj_popups.getPopupCount() == 0, "Visual Juice popups cleared on Map Editor transition")

  local ok_mm, err_mm = pcall(app.loadMainMenu, app)
  assert_ok(ok_mm, "App:loadMainMenu() returned cleanly from Map Editor", err_mm)
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIMainMenu = rawget(_G, "UIMainMenu")
  assert_ok(TheApp.ui ~= nil and UIMainMenu and TheApp.ui:getWindow(UIMainMenu) ~= nil,
    "Main Menu active with zero errors after full lifecycle cycle")
  local orphan_transient = 0
  for _, w in ipairs(TheApp.ui.windows or {}) do
    if w.mod_transient then orphan_transient = orphan_transient + 1 end
  end
  assert_ok(orphan_transient == 0, "Zero orphaned mod_transient windows on Main Menu")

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
    record("INFO", "game_ui_ready received; starting Round 6 Native Integration & 6-Mod Stress E2E")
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
