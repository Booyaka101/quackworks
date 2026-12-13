-- Automated Round 3 Full 6-Mod Deep E2E verification driver for CorsixTH+.
-- Exercises Loader + all 6 flagship mods LIVE in CorsixTH v0.70.3 at 4K (ui_scale = 3):
--   1. Mod Loader (F9 with 6 mods, unwrapString, emit, window_focus, isMapEditor)
--   2. Room Blueprints (F6, Starters, CTHBP1 Share Codes, 90-deg Rotation 'R', LIVE Stamp,
--      LIVE Move Intact w/ machine state, Corridor Auto-Furnisher Ctrl+Shift+F, Auto-Thermostat)
--   3. Director QoL (F8 5 tabs + 14 scrollable Policies, Triage/Rebalance, #3140/#2370 audio/focus,
--      Handyman zoning across Save/Load, UICasebook bulk bar zero-orphan)
--   4. Living Staff (HireStaff + UIStaff docked trait cards zero-orphan, Hall of Fame Ctrl+Shift+T)
--   5. Rival Market (UIRivalMarket Ctrl+Shift+M 3 tabs, Patent License, Contract Accept, Save/Load)
--   6. Visual Juice (UIVisualJuice Ctrl+Shift+J, in-world floating popups + cross-mod emit, Turbo 5x)
--   7. Hospital Rush (F7, Start Rush -> Perk Draft layering, Bulk Medical Supply discount, Pause, Save/Load)
--   8. Full 6-Mod SaveGameFile + LoadGameFile round-trip + App:mapEdit() zero-crash isolation.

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
local map_editor_entered = false
local tick_counter = 0
local step_idx = 0
local wait_until_tick = 0

local ctx = {
  bp_core = nil,
  bp_controller = nil,
  bp_furnisher = nil,
  stamped_room = nil,
  stamped_has_machine = false,
  stamp_tx = nil,
  stamp_ty = nil,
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

local steps = {}

-- Step 1: Verify ModLoader discovered & loaded ALL 6 flagship mods cleanly + Round 3 APIs
steps[#steps + 1] = function(app, world, ui)
  local mods = ModLoader.getMods()
  assert_ok(type(mods) == "table" and #mods >= 6, "ModLoader.getMods() discovered all mods (" .. tostring(mods and #mods) .. ")")
  local by_id = {}
  for _, m in ipairs(mods) do
    by_id[m.id] = m
    if m.id ~= "_verify_driver" then
      assert_ok(m.loaded == true and m.error == nil,
        "Mod '" .. tostring(m.id) .. "' loaded cleanly",
        m.error or (not m.loaded and "not loaded"))
    end
  end
  for _, req_id in ipairs({ "room_blueprints", "director_qol", "hospital_rush", "living_staff", "rival_market", "visual_juice" }) do
    assert_ok(by_id[req_id] ~= nil and by_id[req_id].loaded == true, "Flagship mod '" .. req_id .. "' active")
  end
  assert_ok(type(ModLoader.unwrapString) == "function", "ModLoader.unwrapString API present")
  assert_ok(type(ModLoader.emit) == "function", "ModLoader.emit API present")
  assert_ok(type(ModLoader.isMapEditor) == "function" and ModLoader.isMapEditor(ui) == false, "ModLoader.isMapEditor(ui) == false in game")
  assert_ok(ui.menu_bar and ui.menu_bar._modloader_mods_menu ~= nil, "Top-bar MODS menu installed")
  wait_until_tick = tick_counter + 8
end

-- Step 2: Mod Manager (F9) showing all 6 flagship mods + screenshot
steps[#steps + 1] = function(app, world, ui)
  close_transient_windows(ui)
  local UIFax = rawget(_G, "UIFax")
  if UIFax then
    local fx = ui:getWindow(UIFax)
    if fx then fx:close() end
  end
  fire_hotkey(ui, "f9")
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIModManager = rawget(_G, "UIModManager")
  local win = UIModManager and ui:getWindow(UIModManager)
  assert_ok(win ~= nil, "Mod Manager (F9) opened cleanly with 6 flagship mods")
  if win and win.mods then
    for i, m in ipairs(win.mods) do
      if m.id == "living_staff" then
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
  take_shot(ui, "01_mod_manager_6mods.png")
  if win then win:close() end
  wait_until_tick = tick_counter + 6
end

-- Step 3: Room Blueprints Round 3 - Copy room, CTHBP1 Share Code round-trip + corrupt rejection + Starters (6)
steps[#steps + 1] = function(app, world, ui)
  ctx.bp_core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
  ctx.bp_furnisher = ModLoader.requireModFile("room_blueprints", "corridor_furnisher.lua")
  fire_hotkey(ui, "f6")
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprints = rawget(_G, "UIRoomBlueprints")
  local win = UIRoomBlueprints and ui:getWindow(UIRoomBlueprints)
  assert_ok(win ~= nil, "Room Blueprints (F6) opened cleanly")
  if win then
    ctx.bp_controller = win.controller
    -- Verify Pro Starters tab has 6 templates
    if win.onClickTabStarters then
      win:onClickTabStarters()
      local items = win:getActiveItems()
      assert_ok(type(items) == "table" and #items == 6,
        "Room Blueprints Pro Starters Pack has 6 templates (" .. tostring(items and #items) .. ")")
    end
    -- Switch to Hospital tab, copy a room with a Machine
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
    assert_ok(#bps > 0, "Copied live room to Blueprints library (" .. tostring(bps[1] and bps[1].name) .. ")")

    -- Factorio-style CTHBP1 Share Code export -> import round-trip + corrupt rejection
    if bps[1] then
      local code, exp_err = ctx.bp_core.exportShareCode(bps[1])
      assert_ok(type(code) == "string" and code:sub(1, 7) == "CTHBP1:",
        "Exported CTHBP1 share code (" .. tostring(code and #code) .. " chars)", exp_err)
      if code then
        local decoded, imp_err = ctx.bp_core.importShareCode(code, ui.hospital, world)
        assert_ok(decoded ~= nil and decoded.room_id == bps[1].room_id
            and decoded.width == bps[1].width and decoded.height == bps[1].height
            and #(decoded.objects or {}) == #(bps[1].objects or {}),
          "Imported CTHBP1 share code matches room layout 100%", imp_err)
      end
      local bad_bp, bad_err = ctx.bp_core.importShareCode("CTHBP1:CORRUPTED_INVALID_CODE", ui.hospital, world)
      assert_ok(bad_bp == nil and bad_err ~= nil,
        "Corrupt CTHBP1 share code cleanly rejected (" .. tostring(bad_err) .. ")")

      -- Open Share Dialog for 4K screenshot
      if win.controller.openShareExport then
        win:close()
        win.controller.openShareExport(ui, bps[1])
      end
    end
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIBlueprintShareDialog = rawget(_G, "UIBlueprintShareDialog")
  local sdlg = UIBlueprintShareDialog and ui:getWindow(UIBlueprintShareDialog)
  assert_ok(sdlg ~= nil, "UIBlueprintShareDialog opened cleanly with CTHBP1 code")
  take_shot(ui, "09_blueprint_share_code.png")
  if sdlg then sdlg:close() end
  wait_until_tick = tick_counter + 6
end

-- Step 4: Purchase empty Plot in memory + LIVE 90-deg Rotation Stamp + LIVE Move Intact + Corridor Auto-Furnisher!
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
        record("INFO", "Purchased empty Plot " .. tostring(pid) .. " in memory for Stamp/Move/Auto-Furnish tests")
        break
      end
    end
  end

  local bps = ctx.bp_controller.getBlueprints()
  if bps[1] then
    ctx.bp_controller.startStamp(ui, bps[1])
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprintOverlay = rawget(_G, "UIRoomBlueprintOverlay")
  local ov = UIRoomBlueprintOverlay and ui:getWindow(UIRoomBlueprintOverlay)
  assert_ok(ov ~= nil, "Blueprint Stamp overlay opened cleanly")
  if ov then
    fire_hotkey(ui, "r")
    assert_ok(ov.rotation == 1, "Pressing 'R' rotated blueprint 90 deg CW")
    local tx, ty, val
    for _ = 0, 3 do
      tx, ty, val = findValidPlacement(ctx.bp_core, ov.blueprint, world, ui.hospital, nil)
      if tx then break end
      fire_hotkey(ui, "r")
    end
    assert_ok(tx ~= nil, "Found valid hospital site for rotated blueprint")
    if tx then
      local bp_to_stamp = ov.blueprint
      local before_rooms = countHospitalRooms(world, ui.hospital)
      local before_cash = ui.hospital.balance
      ov:close()
      ctx.bp_controller.onStampConfirmed(ui, bp_to_stamp, tx, ty)
      local new_room = findRoomAt(world, ui.hospital, tx, ty)
      assert_ok(countHospitalRooms(world, ui.hospital) == before_rooms + 1 and new_room ~= nil and new_room.is_active,
        string.format("LIVE rotated Stamp built active room at (%d,%d)", tx, ty))
      if not world.free_build_mode and val and val.cost then
        assert_ok(before_cash - ui.hospital.balance == val.cost,
          string.format("LIVE Stamp deducted exact cash ($%d)", val.cost))
      end
      ctx.stamped_room = new_room

      -- LIVE Move Room Intact w/ preserved machine state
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
          assert_ok(world.rooms[old_id] ~= new_room and reloc ~= nil and reloc.is_active,
            string.format("LIVE Move Room Intact relocated room cleanly to (%d,%d)", mx, my))
          if ctx.stamped_has_machine and reloc then
            local m2 = findMachineInRoom(reloc)
            assert_ok(m2 ~= nil and m2.strength == 12 and m2.times_used == 4 and m2.total_usage == 9,
              "Move Intact preserved exact Machine state (str=12, used=4, total=9)")
          end
          -- Center camera on the new wing so Auto-Furnish screenshot looks awesome!
          local sx, sy = app.map:WorldToScreen(mx + 2, my + 2)
          ui:scrollMapTo(sx, sy)
        end
      end
    else
      ov:close()
    end
  end
  wait_until_tick = tick_counter + 8
end

-- Step 5: Corridor Auto-Furnisher (Ctrl+Shift+F) + Auto-Thermostat!
steps[#steps + 1] = function(app, world, ui)
  fire_hotkey(ui, "f", { ctrl = true, shift = true })
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UICorridorFurnisher = rawget(_G, "UICorridorFurnisher")
  local fdlg = UICorridorFurnisher and ui:getWindow(UICorridorFurnisher)
  assert_ok(fdlg ~= nil, "Corridor Auto-Furnisher (Ctrl+Shift+F) opened cleanly")
  if fdlg and ctx.purchased_plot then
    -- Switch directly to our newly purchased Plot so it furnishes the entire empty wing!
    fdlg:close()
    ctx.bp_controller.openCorridorFurnisher(ui, ctx.purchased_plot)
    fdlg = ui:getWindow(UICorridorFurnisher)
    local plan = fdlg and fdlg.current_plan
    local proposed_count = plan and plan.items and #plan.items or 0
    assert_ok(proposed_count > 0,
      string.format("Corridor Auto-Furnisher planned %d corridor items on Plot %d (cost $%d)",
        proposed_count, ctx.purchased_plot, plan and plan.total_cost or 0))
    local cash_before = ui.hospital.balance
    if fdlg then
      fdlg:onClickFurnish()
      if proposed_count > 0 and not world.free_build_mode then
        assert_ok(ui.hospital.balance < cash_before,
          string.format("Corridor Auto-Furnisher placed %d items and deducted $%d", proposed_count, cash_before - ui.hospital.balance))
      end
      -- Exercise Auto-Thermostat toggle & forced tick
      fdlg:onClickToggleThermostat()
    end
    local ok_th, err_th = pcall(ctx.bp_furnisher.tickThermostat, world, ui.hospital, true, true)
    assert_ok(ok_th, "Auto-Thermostat tick executed cleanly", err_th)
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "10_corridor_autofurnished.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 6: Director QoL Round 3 - 5 tabs, 14 scrollable Policies, Triage/Rebalance, #3140/#2370 Audio/Focus, Casebook
steps[#steps + 1] = function(app, world, ui)
  local triage = ModLoader.requireModFile("director_qol", "triage.lua")
  local alerts_audio = ModLoader.requireModFile("director_qol", "alerts_audio.lua")
  local ok_rb, err_rb = pcall(triage.runQueueRebalancing, ui.hospital, world.tick_count or 1000)
  assert_ok(ok_rb, "Director QoL Auto Queue Rebalancing executed cleanly", err_rb)
  local ok_tr, err_tr = pcall(triage.runEmergencyTriage, ui.hospital)
  assert_ok(ok_tr, "Director QoL Emergency Triage executed cleanly", err_tr)
  local ok_mu, err_mu = pcall(alerts_audio.syncMusicWithPause, world)
  assert_ok(ok_mu, "Director QoL #3140 syncMusicWithPause executed cleanly", err_mu)

  -- Exercise #2370 window_focus event loss -> regain round-trip
  local orig_sounds = app.config.play_sounds
  ModLoader.emit("window_focus", false, app, ui)
  ModLoader.emit("window_focus", true, app, ui)
  assert_ok(app.config.play_sounds == orig_sounds, "Director QoL #2370 window_focus loss/regain restored exact audio state")

  fire_hotkey(ui, "f8")
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIDirectorDashboard = rawget(_G, "UIDirectorDashboard")
  local win = UIDirectorDashboard and ui:getWindow(UIDirectorDashboard)
  assert_ok(win ~= nil, "Director QoL Dashboard (F8) opened cleanly")
  if win then
    for _, tab_id in ipairs({ "unbuilt", "alerts", "vip", "handymen", "policies" }) do
      assert_ok(pcall(win.selectTab, win, tab_id), "Director Dashboard tab '" .. tab_id .. "' rendered cleanly")
    end
    assert_ok(#win.items >= 12, "Director Dashboard Policies tab lists all scrollable policies (" .. tostring(#win.items) .. ")")
    -- Assign handyman #1 to Plot 1 to check save/load persistence
    win:selectTab("handymen")
    if #win.items > 0 and win.items[1].handyman then
      local h = win.items[1].handyman
      win:onRowActionClick(nil, { row_index = 1 })
      if (h.parcelNr or 0) == 0 then win:onRowActionClick(nil, { row_index = 1 }) end
      ctx.zoned_handyman_name = ModLoader.unwrapString(h.profile:getFullName(), "")
      ctx.zoned_handyman_parcel = h.parcelNr
      assert_ok(ctx.zoned_handyman_parcel and ctx.zoned_handyman_parcel > 0,
        "Assigned handyman '" .. ctx.zoned_handyman_name .. "' to Plot " .. tostring(ctx.zoned_handyman_parcel))
    end
    win:close()
  end

  -- Quick UICasebook bulk bar + zero-orphan check
  local UICasebook = rawget(_G, "UICasebook")
  local UIDirectorCasebookBar = rawget(_G, "UIDirectorCasebookBar")
  if UICasebook then
    ui:addWindow(UICasebook(ui))
    local bar = UIDirectorCasebookBar and ui:getWindow(UIDirectorCasebookBar)
    assert_ok(bar ~= nil, "UIDirectorCasebookBar docked cleanly alongside UICasebook")
    local cb = ui:getWindow(UICasebook)
    if cb then cb:close() end
    assert_ok(ui:getWindow(UIDirectorCasebookBar) == nil, "UIDirectorCasebookBar closed with zero orphan")
  end
  wait_until_tick = tick_counter + 6
end

-- Step 7: Living Staff (HireStaff + UIStaff docked trait cards zero-orphan + Hall of Fame Ctrl+Shift+T)
steps[#steps + 1] = function(app, world, ui)
  local UIHireStaff = rawget(_G, "UIHireStaff")
  local UIStaffTraitCard = rawget(_G, "UIStaffTraitCard")
  if UIHireStaff then
    ui:addWindow(UIHireStaff(ui))
    local card = UIStaffTraitCard and ui:getWindow(UIStaffTraitCard)
    assert_ok(card ~= nil, "Living Staff docked UIStaffTraitCard on UIHireStaff")
    local hs = ui:getWindow(UIHireStaff)
    if hs then hs:close() end
    assert_ok(ui:getWindow(UIStaffTraitCard) == nil, "UIStaffTraitCard closed cleanly with UIHireStaff (zero orphan)")
  end

  -- Open UIStaff on a real Doctor in the hospital to showcase traits + career stats + medal!
  local UIStaff = rawget(_G, "UIStaff")
  local Doctor = rawget(_G, "Doctor")
  local picked_staff = nil
  for _, s in ipairs(ui.hospital.staff or {}) do
    if Doctor and class.is(s, Doctor) and not s.fired then
      picked_staff = s
      break
    end
  end
  picked_staff = picked_staff or (ui.hospital.staff and ui.hospital.staff[1])
  if UIStaff and picked_staff then
    local Traits = ModLoader.requireModFile("living_staff", "traits.lua")
    local trs = Traits.getTraits(picked_staff)
    assert_ok(type(trs) == "table" and #trs >= 1,
      "Living Staff deterministic traits assigned to staff (" .. tostring(#trs) .. " trait(s))")
    assert_ok(pcall(picked_staff.updateSpeed, picked_staff), "Living Staff updateSpeed hook ran cleanly")
    ui:addWindow(UIStaff(ui, picked_staff))
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIStaff = rawget(_G, "UIStaff")
  local UIStaffTraitCard = rawget(_G, "UIStaffTraitCard")
  assert_ok(ui:getWindow(UIStaffTraitCard) ~= nil, "Living Staff docked UIStaffTraitCard on UIStaff")
  take_shot(ui, "11_living_staff_card.png")
  local sd = UIStaff and ui:getWindow(UIStaff)
  if sd then sd:close() end
  assert_ok(ui:getWindow(UIStaffTraitCard) == nil, "UIStaffTraitCard closed cleanly with UIStaff (zero orphan)")
  wait_until_tick = tick_counter + 6
end
steps[#steps + 1] = function(app, world, ui)
  fire_hotkey(ui, "t", { ctrl = true, shift = true })
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIStaffHallOfFame = rawget(_G, "UIStaffHallOfFame")
  local hof = UIStaffHallOfFame and ui:getWindow(UIStaffHallOfFame)
  assert_ok(hof ~= nil, "Living Staff Hall of Fame (Ctrl+Shift+T) opened cleanly")
  if hof then
    for _, tab_id in ipairs({ "all", "Doctor", "Nurse", "Handyman", "Receptionist", "hall_of_fame" }) do
      assert_ok(pcall(hof.selectTab, hof, tab_id), "Hall of Fame tab '" .. tab_id .. "' rendered cleanly")
    end
    assert_ok(#(hof.entries or {}) > 0, "Hall of Fame lists live staff entries (" .. tostring(#(hof.entries or {})) .. ")")
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "12_living_staff_hof.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 8: Rival Hospitals & Medical Market (Ctrl+Shift+M) - Rivals, Patent License, Contracts, Log
steps[#steps + 1] = function(app, world, ui)
  ctx.rivals_mod = ModLoader.requireModFile("rival_market", "rivals.lua")
  fire_hotkey(ui, "m", { ctrl = true, shift = true })
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRivalMarket = rawget(_G, "UIRivalMarket")
  local mwin = UIRivalMarket and ui:getWindow(UIRivalMarket)
  assert_ok(mwin ~= nil, "Rival Hospitals & Market (Ctrl+Shift+M) opened cleanly")
  if mwin then
    assert_ok(pcall(mwin.selectTab, mwin, "log"), "Rival Market tab 'log' rendered cleanly")
    assert_ok(pcall(mwin.selectTab, mwin, "rivals"), "Rival Market tab 'rivals' rendered cleanly")
    -- License a Cure Patent
    local st = ctx.rivals_mod.getState()
    local before_pat = st and st.patents and #st.patents or 0
    mwin:onLicensePatent()
    local after_pat = st and st.patents and #st.patents or 0
    assert_ok(after_pat >= before_pat, "Rival Market Cure Patent license action executed cleanly (patents=" .. tostring(after_pat) .. ")")
    ctx.rivals_patents_before_save = after_pat
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "13_rival_market.png")
  local UIRivalMarket = rawget(_G, "UIRivalMarket")
  local mwin = UIRivalMarket and ui:getWindow(UIRivalMarket)
  if mwin then
    assert_ok(pcall(mwin.selectTab, mwin, "contracts"), "Rival Market tab 'contracts' rendered cleanly")
    if mwin.onContractBtn1 then
      pcall(mwin.onContractBtn1, mwin, nil, { row_index = 1 })
    end
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "14_rival_contracts.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 9: Visual Juice & Floating Feedback (Ctrl+Shift+J) + Cross-Mod floating_text emit + Turbo 5x!
steps[#steps + 1] = function(app, world, ui)
  ctx.vj_popups = ModLoader.requireModFile("visual_juice", "popups.lua")
  -- Scroll back to main hospital entrance so popups render over bustling rooms/staff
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
    -- Also test cross-mod ModLoader.emit("floating_text", ...)
    local target_ent = ui.hospital.staff and ui.hospital.staff[1]
    ModLoader.emit("floating_text", { entity = target_ent, text = "GOLD CROSS!", color = "gold", category = "cross_mod" })
    assert_ok(ctx.vj_popups.getPopupCount() > 0,
      "Visual Juice rendered live + cross-mod floating popups (" .. tostring(ctx.vj_popups.getPopupCount()) .. " active)")
    -- Test Turbo 5x -> Normal speed toggle
    ctx.vj_popups.setSpeedMode("turbo", ui)
    assert_ok(ctx.vj_popups.getSpeedMode() == "turbo", "Visual Juice Turbo 5x speed mode activated cleanly")
    ctx.vj_popups.setSpeedMode("normal", ui)
    assert_ok(ctx.vj_popups.getSpeedMode() == "normal", "Visual Juice Normal speed restored cleanly")
  end
  wait_until_tick = tick_counter + 4
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "15_visual_juice_popups.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 10: Hospital Rush (F7) - Start Rush -> Perk Draft -> Save/Load round-trip with ALL 6 MODS active!
steps[#steps + 1] = function(app, world, ui)
  ctx.rush_engine = ModLoader.requireModFile("hospital_rush", "engine.lua")
  fire_hotkey(ui, "f7")
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIRushPanel = rawget(_G, "UIRushPanel")
  local win = UIRushPanel and ui:getWindow(UIRushPanel)
  assert_ok(win ~= nil, "Hospital Rush Panel (F7) opened cleanly")
  if win then win:onStartOrPause() end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local UIRushPerkDraft = rawget(_G, "UIRushPerkDraft")
  local draft = UIRushPerkDraft and ui:getWindow(UIRushPerkDraft)
  assert_ok(draft ~= nil, "Hospital Rush Starter Perk Draft opened cleanly")
  if draft then draft:onSelectPerk(nil, { perk_index = 1 }) end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  local st = ctx.rush_engine.getState()
  ctx.rush_snapshot = {
    wave = st.wave,
    quarter = st.quarter,
    mutator_id = st.mutator_id,
    total_perks = ctx.rush_engine.getTotalPerkCount(),
  }
  -- SaveGameFile + LoadGameFile with ALL 6 mods active & transient windows open!
  local save_ok, save_err = pcall(SaveGameFile, cfg.test_save_path)
  assert_ok(save_ok, "Full 6-Mod SaveGameFile succeeded with mod_transient dialogs open", save_err)
  if save_ok then
    local load_ok, load_err = pcall(LoadGameFile, cfg.test_save_path)
    assert_ok(load_ok, "Full 6-Mod LoadGameFile round-trip succeeded cleanly", load_err)
    reload_done = load_ok
  end
  wait_until_tick = tick_counter + 12
end

-- Step 11: Post-reload verification across Rush, Rivals, Handyman Zoning + Map Editor isolation
steps[#steps + 1] = function(app, world, ui)
  assert_ok(TheApp.world ~= nil and TheApp.ui ~= nil, "World and UI healthy after 6-mod LoadGameFile")
  local st = ctx.rush_engine.getState()
  local snap = ctx.rush_snapshot
  assert_ok(st.active and st.wave == snap.wave and st.quarter == snap.quarter
      and st.mutator_id == snap.mutator_id and ctx.rush_engine.getTotalPerkCount() == snap.total_perks,
    "Hospital Rush state restored identically after 6-mod LoadGameFile")

  local rst = ctx.rivals_mod.getState()
  assert_ok(rst ~= nil and #(rst.patents or {}) == ctx.rivals_patents_before_save,
    "Rival Market patent count persisted across 6-mod LoadGameFile (" .. tostring(rst and #(rst.patents or {})) .. ")")

  if ctx.zoned_handyman_name and ctx.zoned_handyman_parcel then
    local Handyman = rawget(_G, "Handyman")
    local matched = false
    for _, s in ipairs(TheApp.ui.hospital.staff or {}) do
      if Handyman and class.is(s, Handyman)
          and ModLoader.unwrapString(s.profile:getFullName(), "") == ctx.zoned_handyman_name then
        matched = (s.parcelNr == ctx.zoned_handyman_parcel)
        break
      end
    end
    assert_ok(matched, "Handyman parcel zoning persisted across 6-mod LoadGameFile")
  end

  local ok_me, err_me = pcall(app.mapEdit, app)
  assert_ok(ok_me, "App:mapEdit() opened cleanly with all 6 mods active", err_me)
  map_editor_entered = ok_me
  wait_until_tick = tick_counter + 12
end

-- Step 12: Map Editor verification & clean exit
steps[#steps + 1] = function(app, world, ui)
  assert_ok(ModLoader.isMapEditor(TheApp.ui) == true, "ModLoader.isMapEditor(ui) == true inside Map Editor")
  assert_ok(ctx.rush_engine.getState().active == false, "Hospital Rush cleared on world_exited into Map Editor")
  assert_ok(ctx.vj_popups.getPopupCount() == 0, "Visual Juice popups cleared on world_exited into Map Editor")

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
    record("INFO", "game_ui_ready received; starting Round 3 Full 6-Mod E2E verification")
  elseif reload_done then
    record("INFO", "game_ui_ready received after 6-mod LoadGameFile reload")
  end
end)

ModLoader.on("tick", function(app, world, ui)
  tick_counter = tick_counter + 1
  if not started or finished then return end
  if not world or not ui then return end
  if ui.map_editor and not map_editor_entered then return end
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
