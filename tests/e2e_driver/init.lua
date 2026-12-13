-- Automated Round 2 Deep E2E verification driver for CorsixTH+ (temporary test mod only).
-- Exercises:
--   1. Mod Loader (F9, unwrapString, Map Editor isolation)
--   2. Room Blueprints (F6, Copy, 90-deg Rotation 'R', LIVE Stamp, LIVE Move Intact + machine state)
--   3. Director QoL (F8 all 5 tabs, stale-ref safety, Handyman parcel zoning across save/load,
--      UICasebook bulk bar + close/replace zero-orphan checks)
--   4. Hospital Rush (F7, Start Rush -> clean Perk Draft layering, Preview Perks read-only,
--      Bulk Medical Supply live spendMoney discount, Pause hook disable, Save/Load exact restore)
--   5. SaveGameFile + LoadGameFile round-trip + App:mapEdit() zero-crash isolation.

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

-- Cross-step verification context
local ctx = {
  bp_core = nil,
  bp_controller = nil,
  stamped_room = nil,
  stamped_has_machine = false,
  stamp_tx = nil,
  stamp_ty = nil,
  zoned_handyman_name = nil,
  zoned_handyman_parcel = nil,
  rush_engine = nil,
  rush_snapshot = nil,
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
  -- If preferring near a room (for partial self-overlap Move testing), check offsets 1..4 first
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

  -- Full scan of map tiles for a clean unoccupied valid placement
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

-- Step 1: Verify ModLoader discovery, unwrapString, isMapEditor, and top-bar MODS menu
steps[#steps + 1] = function(app, world, ui)
  local mods = ModLoader.getMods()
  assert_ok(type(mods) == "table" and #mods >= 3, "ModLoader.getMods() discovered mods (" .. tostring(mods and #mods) .. ")")
  for _, m in ipairs(mods) do
    if m.id ~= "_verify_driver" then
      assert_ok(m.loaded == true and m.error == nil,
        "Mod '" .. tostring(m.id) .. "' loaded cleanly",
        m.error or (not m.loaded and "not loaded"))
    end
  end
  assert_ok(type(ModLoader.unwrapString) == "function", "ModLoader.unwrapString API present")
  local unwrapped = ModLoader.unwrapString(_S.transactions.build_room, "")
  assert_ok(type(unwrapped) == "string" and #unwrapped > 0 and not unwrapped:find("LocalisedString", 1, true),
    "ModLoader.unwrapString unwraps TH.stringProxy cleanly ('" .. tostring(unwrapped) .. "')")
  assert_ok(ModLoader.isMapEditor(ui) == false, "ModLoader.isMapEditor(ui) is false in normal game")
  assert_ok(ui.menu_bar and ui.menu_bar._modloader_mods_menu ~= nil, "Top-bar MODS menu installed")
  wait_until_tick = tick_counter + 8
end

-- Step 2: Mod Manager (F9) & 4K screenshot (selecting room_blueprints to verify clean meta line)
steps[#steps + 1] = function(app, world, ui)
  close_transient_windows(ui)
  -- Close any stray vanilla fax/letter dialog that happened to be open in the loaded autosave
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

-- Step 3: Room Blueprints (F6) - Copy a room with a Machine, then launch Stamp + 90-deg Rotation ('R')!
steps[#steps + 1] = function(app, world, ui)
  ctx.bp_core = ModLoader.requireModFile("room_blueprints", "blueprint_core.lua")
  fire_hotkey(ui, "f6")
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprints = rawget(_G, "UIRoomBlueprints")
  local win = UIRoomBlueprints and ui:getWindow(UIRoomBlueprints)
  assert_ok(win ~= nil, "Room Blueprints (F6) opened cleanly")
  if win then
    ctx.bp_controller = win.controller
    win:onClickTabRooms()
    assert_ok(#win.hospital_rooms > 0, "Room Blueprints lists built hospital rooms (" .. tostring(#win.hospital_rooms) .. ")")
    -- Prefer selecting a room that contains a Machine (e.g. Cardiogram) for Move Intact machine-state test
    local chosen_idx = 1
    for i, r in ipairs(win.hospital_rooms) do
      if findMachineInRoom(r) then
        chosen_idx = i
        break
      end
    end
    win.selected_index = chosen_idx
    win:updateListRows()
    win:updateInspector()
    win:onClickPrimaryLeft() -- Copy to blueprints library
    win:onClickTabBlueprints()
    local bps = win.controller.getBlueprints()
    assert_ok(#bps > 0, "Copied live room to persistent Blueprints library (" .. tostring(bps[1] and bps[1].name) .. ")")
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "02_room_blueprints.png")
  local UIRoomBlueprints = rawget(_G, "UIRoomBlueprints")
  local win = UIRoomBlueprints and ui:getWindow(UIRoomBlueprints)
  if win then
    -- Click Stamp Blueprint -> opens UIRoomBlueprintOverlay
    win:onClickPrimaryLeft()
  end
  wait_until_tick = tick_counter + 8
end

-- Step 4: Rotate blueprint 90 deg via 'R' key, position overlay on valid site, screenshot, then LIVE STAMP!
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprintOverlay = rawget(_G, "UIRoomBlueprintOverlay")
  local ov = UIRoomBlueprintOverlay and ui:getWindow(UIRoomBlueprintOverlay)
  assert_ok(ov ~= nil, "Blueprint Stamp overlay opened cleanly")
  if ov then
    local orig_w, orig_h = ov.blueprint.width, ov.blueprint.height
    fire_hotkey(ui, "r")
    assert_ok(ov.rotation == 1, "Pressing 'R' rotated blueprint 90 deg CW (rotation=" .. tostring(ov.rotation) .. ")")
    assert_ok(ov.blueprint.width == orig_h and ov.blueprint.height == orig_w,
      string.format("Rotated footprint swapped dimensions (%dx%d -> %dx%d)", orig_w, orig_h, ov.blueprint.width, ov.blueprint.height))

    -- Find a clean valid placement site (try rotation 1 first, then 2/3/0 if tight).
    -- If the loaded late-game hospital's current plots are full, purchase an adjacent empty plot in memory.
    local tx, ty, val
    local function tryFindSite()
      for _ = 0, 3 do
        tx, ty, val = findValidPlacement(ctx.bp_core, ov.blueprint, world, ui.hospital, nil)
        if tx then return true end
        fire_hotkey(ui, "r")
      end
      return false
    end

    if not tryFindSite() then
      local map_th = world.map.th
      local pidx = ui.hospital:getPlayerIndex()
      for pid = 1, 30 do
        if map_th:isParcelPurchasable(pid, pidx) then
          local price = world.map:getParcelPrice(pid) or 0
          if ui.hospital.balance < price + 10000 then
            ui.hospital.balance = price + 15000
          end
          if ui.hospital:purchasePlot(pid) then
            record("INFO", "Purchased empty Plot " .. tostring(pid) .. " in memory for live Stamp/Move test")
            if tryFindSite() then break end
          end
        end
      end
    end
    assert_ok(tx ~= nil, "Found valid hospital placement site for rotated blueprint",
      tx and string.format("(%d,%d) cost=$%d", tx, ty, val.cost) or "no open floor space")

    if tx then
      ctx.stamp_tx, ctx.stamp_ty = tx, ty
      -- Center camera on placement footprint so overlay preview aligns cleanly on screen center
      local cx = tx + math.floor(ov.blueprint.width / 2)
      local cy = ty + math.floor(ov.blueprint.height / 2)
      local sx, sy = app.map:WorldToScreen(cx + 0.5, cy + 0.5)
      ui:scrollMapTo(sx, sy)
      -- Refresh preview at exact screen center
      local mid_x = math.floor(app.config.width / 2)
      local mid_y = math.floor(app.config.height / 2)
      ov.last_wx = nil
      ov:refreshAtScreenPos(mid_x, mid_y)
    end
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRoomBlueprintOverlay = rawget(_G, "UIRoomBlueprintOverlay")
  local ov = UIRoomBlueprintOverlay and ui:getWindow(UIRoomBlueprintOverlay)
  take_shot(ui, "07_blueprint_overlay_rotated.png")

  if ov and ctx.stamp_tx and ctx.stamp_ty then
    local bp_to_stamp = ov.blueprint
    local before_rooms = countHospitalRooms(world, ui.hospital)
    local before_cash = ui.hospital.balance
    local expected_val = ctx.bp_core.validatePlacement(bp_to_stamp, ctx.stamp_tx, ctx.stamp_ty, world, ui.hospital, nil)
    ov:close()
    assert_ok(#(ov.painted_cells or {}) == 0, "Overlay close() cleared all layer-4 highlight tiles")

    ctx.bp_controller.onStampConfirmed(ui, bp_to_stamp, ctx.stamp_tx, ctx.stamp_ty)
    local after_rooms = countHospitalRooms(world, ui.hospital)
    local after_cash = ui.hospital.balance
    local new_room = findRoomAt(world, ui.hospital, ctx.stamp_tx, ctx.stamp_ty)

    assert_ok(after_rooms == before_rooms + 1, "LIVE Stamp created new room (" .. before_rooms .. " -> " .. after_rooms .. ")")
    assert_ok(new_room ~= nil and new_room.is_active == true, "Stamped room is active and built at (" .. ctx.stamp_tx .. "," .. ctx.stamp_ty .. ")")
    if not world.free_build_mode and expected_val and expected_val.cost then
      assert_ok(before_cash - after_cash == expected_val.cost,
        string.format("LIVE Stamp deducted exact cash ($%d)", expected_val.cost),
        string.format("expected -$%d, actual -$%d", expected_val.cost, before_cash - after_cash))
    end
    ctx.stamped_room = new_room
  else
    if ov then ov:close() end
  end
  wait_until_tick = tick_counter + 8
end

-- Step 5: LIVE Move Room Intact on the stamped room (with mutated Machine strength/times_used!)
steps[#steps + 1] = function(app, world, ui)
  local src = ctx.stamped_room
  if not src then
    record("FAIL", "Skipped Move Intact because stamped_room is nil")
    return
  end
  local old_id = src.id
  local old_x, old_y = src.x, src.y
  local m = findMachineInRoom(src)
  local target_str, target_used, target_total = 12, 4, 9
  if m then
    ctx.stamped_has_machine = true
    m.strength = target_str
    m.times_used = target_used
    m.total_usage = target_total
  end

  local move_bp = ctx.bp_core.captureRoom(src, world, false)
  local before_move_rooms = countHospitalRooms(world, ui.hospital)
  local mx, my, mval, was_overlap = findValidPlacement(ctx.bp_core, move_bp, world, ui.hospital, src, old_x, old_y)
  assert_ok(mx ~= nil, "Found valid destination for Move Room Intact" .. (was_overlap and " (partial self-overlap!)" or ""))
  if mx then
    ctx.bp_controller.onMoveConfirmed(ui, src, move_bp, mx, my)
    local relocated = findRoomAt(world, ui.hospital, mx, my)
    local after_move_rooms = countHospitalRooms(world, ui.hospital)
    assert_ok(world.rooms[old_id] ~= src and after_move_rooms == before_move_rooms,
      "Move Intact cleanly replaced old room #" .. tostring(old_id) .. " with zero leak (rooms=" .. tostring(after_move_rooms) .. ")")
    assert_ok(relocated ~= nil and relocated.is_active == true,
      string.format("Move Intact built active relocated room at (%d,%d)", mx, my))
    if ctx.stamped_has_machine and relocated then
      local m2 = findMachineInRoom(relocated)
      assert_ok(m2 ~= nil and m2.strength == target_str and m2.times_used == target_used and m2.total_usage == target_total,
        string.format("Move Intact preserved exact Machine state (str=%d, used=%d, total=%d)", target_str, target_used, target_total),
        m2 and string.format("got str=%s used=%s total=%s", tostring(m2.strength), tostring(m2.times_used), tostring(m2.total_usage)) or "machine missing")
    end
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "08_stamped_moved_room.png")
  wait_until_tick = tick_counter + 4
end

-- Step 6: Director QoL Dashboard (F8) - all 5 tabs, stale-ref safety, Handyman parcel zoning, VIP Audit screenshot
steps[#steps + 1] = function(app, world, ui)
  fire_hotkey(ui, "f8")
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIDirectorDashboard = rawget(_G, "UIDirectorDashboard")
  local win = UIDirectorDashboard and ui:getWindow(UIDirectorDashboard)
  assert_ok(win ~= nil, "Director QoL Dashboard (F8) opened cleanly")
  if win then
    for _, tab_id in ipairs({ "unbuilt", "alerts", "policies", "handymen" }) do
      local ok_tab, err_tab = pcall(win.selectTab, win, tab_id)
      assert_ok(ok_tab, "Director Dashboard tab '" .. tab_id .. "' rendered cleanly", err_tab)
    end
    -- Assign first handyman to an owned plot so we verify parcelNr persistence across Save/Load
    if win.active_tab == "handymen" and #win.items > 0 and win.items[1].handyman then
      local h = win.items[1].handyman
      win:onRowActionClick(nil, { row_index = 1 })
      if (h.parcelNr or 0) == 0 then
        -- If it cycled back to 0, cycle once more to land on Plot 1
        win:onRowActionClick(nil, { row_index = 1 })
      end
      ctx.zoned_handyman_name = ModLoader.unwrapString(h.profile:getFullName(), "")
      ctx.zoned_handyman_parcel = h.parcelNr
      assert_ok(ctx.zoned_handyman_parcel ~= nil and ctx.zoned_handyman_parcel > 0,
        string.format("Assigned handyman '%s' to Plot %s", ctx.zoned_handyman_name, tostring(ctx.zoned_handyman_parcel)))
    end
    -- Stale-ref scroll safety test (demolished room / dead entity must not crash)
    local ok_stale, err_stale = pcall(win.scrollToTarget, win, {
      target_type = "room",
      target = { id = 999999, crashed = true, x = 1, y = 1, width = 2, height = 2 },
    })
    assert_ok(ok_stale, "Director Dashboard stale-target click-to-scroll handled safely", err_stale)

    -- Switch to VIP Audit tab for clean screenshot
    local ok_vip, err_vip = pcall(win.selectTab, win, "vip")
    assert_ok(ok_vip, "Director Dashboard tab 'vip' rendered cleanly", err_vip)
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "03_director_qol.png")
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 7: Drug Casebook + Bulk Price Controls bar + close/replace zero-orphan checks
steps[#steps + 1] = function(app, world, ui)
  local UICasebook = rawget(_G, "UICasebook")
  if UICasebook then ui:addWindow(UICasebook(ui)) end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UICasebook = rawget(_G, "UICasebook")
  local UIDirectorCasebookBar = rawget(_G, "UIDirectorCasebookBar")
  local cb = UICasebook and ui:getWindow(UICasebook)
  local bar = UIDirectorCasebookBar and ui:getWindow(UIDirectorCasebookBar)
  assert_ok(cb ~= nil, "UICasebook opened cleanly")
  assert_ok(bar ~= nil, "UIDirectorCasebookBar docked cleanly alongside UICasebook")
  if bar then
    assert_ok(pcall(bar.onIncreaseAll, bar), "Drug Casebook bulk +10% executed cleanly")
    assert_ok(pcall(bar.onResetAll, bar), "Drug Casebook bulk Reset 100% executed cleanly")
    assert_ok(pcall(bar.onFairMaxAll, bar), "Drug Casebook bulk Fair Max executed cleanly")
  end
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "04_drug_casebook.png")
  local UICasebook = rawget(_G, "UICasebook")
  local UIDirectorCasebookBar = rawget(_G, "UIDirectorCasebookBar")
  local UIBankManager = rawget(_G, "UIBankManager")

  -- Check 1: Direct Casebook close -> zero orphan bar
  local cb = UICasebook and ui:getWindow(UICasebook)
  if cb then cb:close() end
  assert_ok(ui:getWindow(UIDirectorCasebookBar) == nil, "UIDirectorCasebookBar closed with zero orphan on UICasebook:close()")

  -- Check 2: Replace Casebook with another UIFullscreen (UIBankManager) -> zero orphan bar
  if UICasebook and UIBankManager then
    ui:addWindow(UICasebook(ui))
    assert_ok(ui:getWindow(UIDirectorCasebookBar) ~= nil, "UIDirectorCasebookBar re-docked cleanly")
    ui:addWindow(UIBankManager(ui))
    assert_ok(ui:getWindow(UIDirectorCasebookBar) == nil, "UIDirectorCasebookBar auto-closed when replaced by UIBankManager")
    local bm = ui:getWindow(UIBankManager)
    if bm then bm:close() end
  end
  close_transient_windows(ui)
  wait_until_tick = tick_counter + 6
end

-- Step 8: Hospital Rush (F7) - Start Rush -> Perk Draft layering (no peeking panel!) -> Bulk Medical Supply live discount -> Pause check!
steps[#steps + 1] = function(app, world, ui)
  ctx.rush_engine = ModLoader.requireModFile("hospital_rush", "engine.lua")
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
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRushPerkDraft = rawget(_G, "UIRushPerkDraft")
  local UIRushPanel = rawget(_G, "UIRushPanel")
  local draft = UIRushPerkDraft and ui:getWindow(UIRushPerkDraft)
  assert_ok(draft ~= nil, "Hospital Rush Starter Perk Draft opened cleanly")
  assert_ok(ui:getWindow(UIRushPanel) == nil, "UIRushPanel hidden cleanly while UIRushPerkDraft is open (zero peeking!)")
  take_shot(ui, "06_perk_draft.png")
  if draft then
    local ok_pick, err_pick = pcall(draft.onSelectPerk, draft, nil, { perk_index = 1 })
    assert_ok(ok_pick, "Perk Draft selection succeeded cleanly", err_pick)
  end
  wait_until_tick = tick_counter + 10
end
steps[#steps + 1] = function(app, world, ui)
  local UIRushPanel = rawget(_G, "UIRushPanel")
  local UIRushHud = rawget(_G, "UIRushHud")
  local UIRushPerkDraft = rawget(_G, "UIRushPerkDraft")
  local panel = UIRushPanel and ui:getWindow(UIRushPanel)
  local hud = UIRushHud and ui:getWindow(UIRushHud)
  assert_ok(panel ~= nil, "UIRushPanel auto-restored cleanly after Perk Draft")
  assert_ok(hud ~= nil, "Hospital Rush compact HUD Pill visible while active")

  -- Verify Preview Perks is strictly read-only during an active Rush run
  local perks_before = ctx.rush_engine.getTotalPerkCount()
  local score_before = ctx.rush_engine.getState().score
  if panel then
    panel:onOpenDraft()
    local preview = UIRushPerkDraft and ui:getWindow(UIRushPerkDraft)
    assert_ok(preview ~= nil and preview.is_test_mode == true, "Preview Perks opens in strict read-only preview mode")
    if preview then
      preview:onSelectPerk(nil, { perk_index = 1 })
    end
  end
  assert_ok(ctx.rush_engine.getTotalPerkCount() == perks_before and ctx.rush_engine.getState().score == score_before,
    "Preview Perks did not grant free perks or corrupt active Rush score")

  -- Verify Bulk Medical Supply actually discounts Hospital:spendMoney with real TH.stringProxy reason!
  if not world.free_build_mode then
    local st_probe = ctx.rush_engine.getState()
    if ctx.rush_engine.getPerkStacks("bulk_medical_supply") == 0 then
      st_probe.pending_drafts = (st_probe.pending_drafts or 0) + 1
      local drafted_ok = ctx.rush_engine.selectPerk("bulk_medical_supply", false, ui)
      assert_ok(drafted_ok, "Legitimately drafted bulk_medical_supply perk for live spendMoney check")
    end
    local bms_stacks = ctx.rush_engine.getPerkStacks("bulk_medical_supply")
    local expected_disc = math.min(0.45, 1.0 - (0.80 ^ bms_stacks))
    local expected_spend = math.floor(1000 * (1.0 - expected_disc))
    local b1 = ui.hospital.balance
    ui.hospital:spendMoney(1000, _S.transactions.build_room .. ": Rush Discount Check", 0)
    local spent_active = b1 - ui.hospital.balance
    assert_ok(spent_active == expected_spend,
      string.format("Bulk Medical Supply (x%d) discounted live spendMoney(1000) -> $%d with TH.stringProxy reason", bms_stacks, expected_spend),
      "actual spent $" .. tostring(spent_active))

    -- Pause Rush and confirm spendMoney reverts to full $1000
    ctx.rush_engine.togglePause(ui)
    local b2 = ui.hospital.balance
    ui.hospital:spendMoney(1000, _S.transactions.build_room .. ": Rush Paused Check", 0)
    local spent_paused = b2 - ui.hospital.balance
    assert_ok(spent_paused == 1000,
      "Paused Hospital Rush cleanly disables Bulk Medical Supply discount ($1000)",
      "actual spent $" .. tostring(spent_paused))
    -- Resume Rush and refund test probes
    ui.hospital.balance = b1
    ctx.rush_engine.togglePause(ui)
  end

  -- Refresh panel & snapshot state before screenshot + SaveGame
  panel = UIRushPanel and ui:getWindow(UIRushPanel)
  if panel then panel:refresh() end
  local st = ctx.rush_engine.getState()
  ctx.rush_snapshot = {
    wave = st.wave,
    quarter = st.quarter,
    mutator_id = st.mutator_id,
    score = st.score,
    total_perks = ctx.rush_engine.getTotalPerkCount(),
  }
  wait_until_tick = tick_counter + 8
end
steps[#steps + 1] = function(app, world, ui)
  take_shot(ui, "05_hospital_rush.png")
  wait_until_tick = tick_counter + 4
end

-- Step 9: SaveGameFile + LoadGameFile round-trip (with UIRushPanel + UIRushHud OPEN!)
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

-- Step 10: Verify exact Rush state + Handyman parcelNr persisted across Save/Load
steps[#steps + 1] = function(app, world, ui)
  assert_ok(TheApp.world ~= nil and TheApp.ui ~= nil, "World and UI healthy after LoadGameFile")
  local UIRushHud = rawget(_G, "UIRushHud")
  assert_ok(UIRushHud and TheApp.ui:getWindow(UIRushHud) ~= nil, "Hospital Rush HUD restored after LoadGameFile")

  local st = ctx.rush_engine.getState()
  local snap = ctx.rush_snapshot
  assert_ok(st.active and st.wave == snap.wave and st.quarter == snap.quarter
      and st.mutator_id == snap.mutator_id and st.score == snap.score
      and ctx.rush_engine.getTotalPerkCount() == snap.total_perks,
    string.format("Hospital Rush exact state restored (W%d Q%d %s perks=%d)",
      st.wave, st.quarter, tostring(st.mutator_id), ctx.rush_engine.getTotalPerkCount()))

  if ctx.zoned_handyman_name and ctx.zoned_handyman_parcel then
    local Handyman = rawget(_G, "Handyman")
    local matched = false
    for _, s in ipairs(TheApp.ui.hospital.staff or {}) do
      if Handyman and class.is(s, Handyman) then
        if ModLoader.unwrapString(s.profile:getFullName(), "") == ctx.zoned_handyman_name then
          matched = (s.parcelNr == ctx.zoned_handyman_parcel)
          break
        end
      end
    end
    assert_ok(matched,
      string.format("Handyman '%s' Plot %d assignment persisted across Save/Load",
        ctx.zoned_handyman_name, ctx.zoned_handyman_parcel))
  end

  -- Enter Map Editor to verify zero crashes & world_exited state isolation!
  local ok_me, err_me = pcall(app.mapEdit, app)
  assert_ok(ok_me, "App:mapEdit() opened cleanly with all mods active", err_me)
  map_editor_entered = ok_me
  wait_until_tick = tick_counter + 12
end

-- Step 11: Verify Map Editor isolation & clean exit
steps[#steps + 1] = function(app, world, ui)
  assert_ok(ModLoader.isMapEditor(TheApp.ui) == true, "ModLoader.isMapEditor(ui) == true inside Map Editor")
  local st = ctx.rush_engine.getState()
  assert_ok(st.active == false, "Hospital Rush state cleanly isolated/cleared on world_exited into Map Editor")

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
    record("INFO", "game_ui_ready received; starting Round 2 Deep E2E verification sequence")
  elseif reload_done then
    record("INFO", "game_ui_ready received after LoadGameFile reload")
  end
end)

ModLoader.on("tick", function(app, world, ui)
  tick_counter = tick_counter + 1
  if not started or finished then return end
  if not world or not ui then return end
  -- Only run Map Editor final step when inside Map Editor; otherwise require gameplay UI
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
