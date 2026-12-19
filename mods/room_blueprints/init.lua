-- Room Blueprints & Relocator (Flagship Mod 1 for QuackWorks)
-- Entry point: manages persistent blueprint library, hotkeys, menu actions,
-- interactive map overlays, and safe room evacuation/relocation lifecycle.

local MOD_ID = "room_blueprints"
local DATA_FILE = "blueprints.lua"

local Core = ModLoader.requireModFile(MOD_ID, "blueprint_core.lua")
local Furnisher = ModLoader.requireModFile(MOD_ID, "corridor_furnisher.lua")
local Heatmaps = ModLoader.requireModFile(MOD_ID, "heatmaps.lua")
local Wing = ModLoader.requireModFile(MOD_ID, "wing_blueprints.lua")
local UIRoomBlueprintOverlay = ModLoader.requireModFile(MOD_ID, "overlay.lua")
local UIRoomBlueprints = ModLoader.requireModFile(MOD_ID, "ui_blueprints.lua")
local UIBlueprintShareDialog = ModLoader.requireModFile(MOD_ID, "ui_share_dialog.lua")
local UICorridorFurnisher = ModLoader.requireModFile(MOD_ID, "ui_furnish_dialog.lua")
local DockCards = ModLoader.requireModFile(MOD_ID, "ui_dock_cards.lua")

-- Module-local state (never attached to World/Hospital/Room for 100% save safety)
local blueprints = {}
local wings = {}
local auto_thermostat = false
local active_overlay = nil
local pending_op = nil
local saveLibrary

local function sanitizeSavedString(s, fallback)
  local str = Core.unwrapString(s, fallback)
  local cleaned = str:gsub("LocalisedString%s+Current value:", "")
  return cleaned
end

local function cloneBlueprint(bp)
  local windows = {}
  for i, w in ipairs(bp.windows or {}) do
    windows[i] = { dx = w.dx, dy = w.dy, wall = w.wall }
  end
  local objects = {}
  for i, o in ipairs(bp.objects or {}) do
    objects[i] = { id = o.id, dx = o.dx, dy = o.dy, direction = o.direction }
  end
  return {
    name = sanitizeSavedString(bp.name or bp.room_name or bp.room_id, "Blueprint"),
    room_id = bp.room_id,
    room_name = sanitizeSavedString(bp.room_name or bp.room_id, ""),
    width = bp.width,
    height = bp.height,
    swing_doors = bp.swing_doors and true or false,
    door = {
      dx = bp.door.dx,
      dy = bp.door.dy,
      wall = bp.door.wall,
    },
    windows = windows,
    objects = objects,
    estimated_cost = bp.estimated_cost or 0,
  }
end

local function loadLibrary()
  local data = ModLoader.loadData(MOD_ID, DATA_FILE)
  local dirty = false
  if type(data) == "table" then
    if type(data.auto_thermostat) == "boolean" then
      auto_thermostat = data.auto_thermostat
    end
    if type(data.blueprints) == "table" then
      blueprints = {}
      for _, bp in ipairs(data.blueprints) do
        if type(bp) == "table" and bp.room_id and bp.width and bp.height and bp.door then
          local cloned = cloneBlueprint(bp)
          if cloned.name ~= bp.name or cloned.room_name ~= bp.room_name then
            dirty = true
          end
          blueprints[#blueprints + 1] = cloned
        end
      end
    else
      blueprints = {}
    end
    if type(data.wings) == "table" then
      wings = {}
      for _, w in ipairs(data.wings) do
        if type(w) == "table" and type(w.rooms) == "table" and #w.rooms > 0 and w.width and w.height then
          wings[#wings + 1] = Wing.cloneWing(w)
        end
      end
    else
      wings = {}
    end
  else
    blueprints = {}
    wings = {}
  end
  if dirty then
    saveLibrary()
  end
end

saveLibrary = function()
  local ok, err = ModLoader.saveData(MOD_ID, {
    version = 3,
    blueprints = blueprints,
    wings = wings,
    auto_thermostat = auto_thermostat,
  }, DATA_FILE)
  if not ok then
    ModLoader.log(MOD_ID, "Failed to save blueprints: " .. tostring(err))
  end
  if ModLoader and ModLoader.refreshHudBar then
    ModLoader.refreshHudBar()
  end
end

local function makeUniqueName(base_name)
  local exists = {}
  for _, bp in ipairs(blueprints) do
    exists[bp.name] = true
  end
  if not exists[base_name] then
    return base_name
  end
  local n = 2
  while exists[base_name .. " " .. n] do
    n = n + 1
  end
  return base_name .. " " .. n
end

local function isGameplayUI(ui)
  if not ui or not ui.app or not ui.app.world or not ui.hospital then
    return false
  end
  if ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then
    return false
  end
  return not ui.map_editor
end

local function closeOverlay()
  local ov = active_overlay
  active_overlay = nil
  if not ov then return end
  if not ov.closed and ov.close then
    ov:close()
  elseif ov.cleanup then
    ov:cleanup()
  end
end

local function reactivateRoomClean(world, room)
  if not world or not room then return end
  if world.rooms and world.rooms[room.id] == room and not room.is_active and not room.crashed then
    if room.staff_member_set then
      for staff, state in pairs(room.staff_member_set) do
        if state == "abort" then
          room.staff_member_set[staff] = "ready"
        end
      end
    end
    world:markRoomAsBuilt(room)
  end
end

local function cancelPendingOp(restore_room)
  if not pending_op then return end
  local op = pending_op
  pending_op = nil
  if restore_room and op.kind == "move" and op.source_room and op.world then
    reactivateRoomClean(op.world, op.source_room)
  end
end

local function executeStampNow(ui, bp, tx, ty)
  local world = ui.app.world
  local hospital = ui.hospital
  local val = Core.validatePlacement(bp, tx, ty, world, hospital, nil)
  if not val.valid then
    ui:playSound("wrong2.wav")
    ModLoader.notify(ui, "Cannot stamp blueprint: " .. tostring(val.reason or "invalid location"))
    return false
  end

  local room, err = Core.buildRoomFromBlueprint(bp, tx, ty, world, hospital, ui, {
    is_move = false,
    cost = val.cost,
  })
  if not room then
    ui:playSound("wrong2.wav")
    ModLoader.notify(ui, "Stamp failed: " .. tostring(err))
    return false
  end

  ui:playSound("YesX.wav")
  local cost_str = (val.cost > 0 and not world.free_build_mode) and (" ($" .. tostring(val.cost) .. ")") or ""
  ModLoader.notify(ui, "Stamped " .. Core.unwrapString(bp.name, bp.room_id) .. cost_str .. "!")
  return true
end

local function executeMoveNow(ui, source_room, bp, tx, ty, rotation_steps)
  local world = ui.app.world
  local hospital = ui.hospital
  local rot_n = ((rotation_steps or 0) % 4 + 4) % 4

  -- Verify source room still exists and is intact
  if not source_room or not world.rooms[source_room.id] or source_room.crashed then
    ModLoader.notify(ui, "Move cancelled: source room no longer exists.")
    return false
  end

  local val = Core.validatePlacement(bp, tx, ty, world, hospital, source_room, rot_n)
  if not val.valid then
    reactivateRoomClean(world, source_room)
    ui:playSound("wrong2.wav")
    ModLoader.notify(ui, "Cannot move room: " .. tostring(val.reason or "invalid destination"))
    return false
  end

  -- Re-capture exact object states (machine strength/times_used, plant state) right before teardown
  local fresh_bp, saved_states = Core.captureRoom(source_room, world, true)
  if not fresh_bp then
    reactivateRoomClean(world, source_room)
    ui:playSound("wrong2.wav")
    ModLoader.notify(ui, "Move failed: could not capture room state.")
    return false
  end

  local final_bp = (rot_n ~= 0) and Core.rotateBlueprint(fresh_bp, rot_n) or fresh_bp

  local old_x, old_y = source_room.x, source_room.y
  Core.removeRoomClean(source_room, world, ui)

  local new_room, err = Core.buildRoomFromBlueprint(final_bp, tx, ty, world, hospital, ui, {
    is_move = true,
    saved_states = saved_states,
    cost = val.cost,
  })
  if not new_room then
    -- Attempt clean rollback to original coordinates
    ModLoader.log(MOD_ID, "Move build failed (" .. tostring(err) .. "), rolling back to original position.")
    local restored = Core.buildRoomFromBlueprint(fresh_bp, old_x, old_y, world, hospital, ui, {
      is_move = true,
      saved_states = saved_states,
      cost = 0,
    })
    if restored then
      Core.remapStaffLastRoom(source_room, restored, hospital)
    end
    ui:playSound("wrong2.wav")
    ModLoader.notify(ui, "Move failed and was restored cleanly.")
    return false
  end

  Core.remapStaffLastRoom(source_room, new_room, hospital)

  ui:playSound("YesX.wav")
  local fee_str = (val.cost > 0 and not world.free_build_mode) and (" ($" .. tostring(val.cost) .. " relocation fee)") or ""
  ModLoader.notify(ui, "Relocated " .. Core.unwrapString(fresh_bp.room_name, fresh_bp.room_id) .. " intact" .. fee_str .. "!")
  return true
end

local function tryFinishPendingOp()
  if not pending_op then return end
  local op = pending_op
  local world = op.world

  if op.kind == "move" then
    if not op.source_room or not world.rooms[op.source_room.id] or op.source_room.crashed then
      pending_op = nil
      return
    end
    local occupants = Core.countRoomOccupants(op.source_room)
    local blockers = Core.findAndNudgeObscuringHumanoids(
        op.tx, op.ty, op.bp.width, op.bp.height, world, op.source_room, false)
    if occupants == 0 and #blockers == 0 then
      pending_op = nil
      executeMoveNow(op.ui, op.source_room, op.bp, op.tx, op.ty, op.rotation)
    end
  elseif op.kind == "stamp" then
    local blockers = Core.findAndNudgeObscuringHumanoids(
        op.tx, op.ty, op.bp.width, op.bp.height, world, nil, false)
    if #blockers == 0 then
      pending_op = nil
      executeStampNow(op.ui, op.bp, op.tx, op.ty)
    end
  end
end

-- Forward declaration for controller methods
local Controller = {}

function Controller.getBlueprints()
  return blueprints
end

function Controller.copyRoomToLibrary(ui, room)
  if not isGameplayUI(ui) then
    return false, "Must be in-game to copy a room."
  end
  local bp, err = Core.captureRoom(room, ui.app.world, false)
  if not bp then
    return false, err or "Could not capture room."
  end
  bp.name = makeUniqueName(bp.name)
  table.insert(blueprints, 1, bp)
  saveLibrary()
  return true, "Saved blueprint: " .. bp.name
end

function Controller.renameBlueprint(index, new_name)
  local bp = blueprints[index]
  if not bp then return false end
  bp.name = new_name
  saveLibrary()
  return true
end

function Controller.deleteBlueprint(index)
  if not blueprints[index] then return false end
  table.remove(blueprints, index)
  saveLibrary()
  return true
end

function Controller.duplicateBlueprint(index)
  local bp = blueprints[index]
  if not bp then return nil end
  local copy = cloneBlueprint(bp)
  copy.name = makeUniqueName(copy.name)
  table.insert(blueprints, index + 1, copy)
  saveLibrary()
  return index + 1
end

local function closeConflictingWindows(ui)
  closeOverlay()
  local UIFullscreenCls = rawget(_G, "UIFullscreen")
  if UIFullscreenCls then
    local fs = ui:getWindow(UIFullscreenCls)
    if fs then fs:close() end
  end
  local existing_lib = ui:getWindow(UIRoomBlueprints)
  if existing_lib then
    existing_lib:close()
  end
  local existing_share = ui:getWindow(UIBlueprintShareDialog)
  if existing_share then
    existing_share:close()
  end
  local existing_furn = ui:getWindow(UICorridorFurnisher)
  if existing_furn then
    existing_furn:close()
  end
end

function Controller.getStarters(hospital, world)
  return Core.getStarterBlueprints(hospital, world)
end

function Controller.saveStarterToLibrary(starter_bp)
  if not starter_bp then return false, "Invalid starter blueprint." end
  local copy = cloneBlueprint(starter_bp)
  copy.name = makeUniqueName(copy.name)
  table.insert(blueprints, 1, copy)
  saveLibrary()
  return true, "Saved starter to library: " .. copy.name
end

function Controller.loadAllStarters(hospital, world)
  local starters = Core.getStarterBlueprints(hospital, world)
  local existing_names = {}
  for _, bp in ipairs(blueprints) do
    existing_names[bp.name] = true
  end
  local added = 0
  for i = #starters, 1, -1 do
    local s = starters[i]
    if not existing_names[s.name] then
      local copy = cloneBlueprint(s)
      table.insert(blueprints, 1, copy)
      existing_names[copy.name] = true
      added = added + 1
    end
  end
  if added > 0 then
    saveLibrary()
  end
  return added
end

function Controller.importShareCode(ui, raw_str)
  local world = ui and ui.app and ui.app.world or nil
  local hospital = ui and ui.hospital or nil
  local cleaned = tostring(raw_str or ""):gsub("%s+", "")
  if cleaned:sub(1, 7) == "CTHWP1:" then
    local wing, err = Wing.importShareCode(cleaned, hospital, world)
    if not wing then
      return false, err or "Invalid wing share code."
    end
    wing.is_starter = nil
    table.insert(wings, 1, wing)
    saveLibrary()
    return true, "Imported wing: " .. wing.name, "wings"
  end

  local bp, err = Core.importShareCode(cleaned, hospital, world)
  if not bp then
    return false, err or "Invalid blueprint share code."
  end
  bp.name = makeUniqueName(bp.name)
  table.insert(blueprints, 1, bp)
  saveLibrary()
  return true, "Imported blueprint: " .. bp.name, "blueprints"
end

function Controller.getWings()
  return wings
end

function Controller.getAllWings(hospital, world)
  local list = {}
  for i, w in ipairs(wings) do
    local copy = Wing.cloneWing(w)
    copy.is_starter = false
    copy._saved_index = i
    if hospital and world then
      copy.estimated_cost = Wing.computeCost(copy, hospital, world)
    end
    list[#list + 1] = copy
  end
  for _, sw in ipairs(Wing.getStarterWings(hospital, world)) do
    sw.is_starter = true
    list[#list + 1] = sw
  end
  return list
end

function Controller.saveWingToLibrary(wing_bp)
  if not wing_bp then return false, "Invalid wing." end
  local copy = Wing.cloneWing(wing_bp)
  copy.is_starter = nil
  table.insert(wings, 1, copy)
  saveLibrary()
  return true, "Saved wing: " .. copy.name
end

function Controller.deleteWing(index)
  if not wings[index] then return false end
  table.remove(wings, index)
  saveLibrary()
  return true
end

function Controller.startPickWing(ui)
  if not isGameplayUI(ui) then return end
  closeConflictingWindows(ui)
  active_overlay = UIRoomBlueprintOverlay(ui, "pick_wing", nil, Controller)
  ModLoader.openWindow(ui, active_overlay)
end

function Controller.onWingBoxCaptured(ui, x1, y1, x2, y2)
  if not isGameplayUI(ui) then return end
  local wing, err = Wing.captureBox(x1, y1, x2, y2, ui.app.world, ui.hospital)
  if not wing then
    ui:playSound("wrong2.wav")
    ModLoader.notify(ui, err or "Could not capture wing.")
    return
  end
  table.insert(wings, 1, wing)
  saveLibrary()
  ui:playSound("YesX.wav")
  local msg = string.format("Saved %s (%d rooms)!", wing.name, #(wing.rooms or {}))
  ModLoader.notify(ui, msg)
  Controller.openLibrary(ui, "wings", msg)
end

function Controller.startStampWing(ui, wing)
  if not isGameplayUI(ui) or not wing then return end
  closeConflictingWindows(ui)
  active_overlay = UIRoomBlueprintOverlay(ui, "stamp_wing", { wing = wing }, Controller)
  ModLoader.openWindow(ui, active_overlay)
end

function Controller.onWingStampConfirmed(ui, wing, tx, ty)
  if not isGameplayUI(ui) or not wing then return end
  local built_rooms, placed_corr, spent, err = Wing.buildWing(wing, tx, ty, ui.app.world, ui.hospital, ui)
  if err or not built_rooms or #built_rooms == 0 then
    ui:playSound("wrong2.wav")
    ModLoader.notify(ui, "Wing stamp failed: " .. tostring(err or "invalid location"))
    return
  end
  ui:playSound("cashreg.wav")
  local cost_part = (spent > 0 and not ui.app.world.free_build_mode) and (", $" .. tostring(spent)) or ""
  ModLoader.notify(ui, string.format("Stamped %s (%d rooms, %d items%s)!",
      Core.unwrapString(wing.name, "Wing"), #built_rooms, placed_corr, cost_part))
end

function Controller.openShareExport(ui, bp)
  if not isGameplayUI(ui) or not bp then return end
  closeConflictingWindows(ui)
  local dlg = UIBlueprintShareDialog(ui, Controller, "export", bp)
  ModLoader.openWindow(ui, dlg)
end

function Controller.openShareImport(ui)
  if not isGameplayUI(ui) then return end
  closeConflictingWindows(ui)
  local dlg = UIBlueprintShareDialog(ui, Controller, "import", nil)
  ModLoader.openWindow(ui, dlg)
end

function Controller.openCorridorFurnisher(ui, parcel_id)
  if not isGameplayUI(ui) then return end
  closeConflictingWindows(ui)
  local dlg = UICorridorFurnisher(ui, Controller, parcel_id)
  ModLoader.openWindow(ui, dlg)
end

function Controller.startPickPlot(ui)
  if not isGameplayUI(ui) then return end
  closeConflictingWindows(ui)
  active_overlay = UIRoomBlueprintOverlay(ui, "pick_plot", nil, Controller)
  ModLoader.openWindow(ui, active_overlay)
end

function Controller.onPlotPicked(ui, parcel_id)
  if not isGameplayUI(ui) or not parcel_id then return end
  ui:playSound("YesX.wav")
  Controller.openCorridorFurnisher(ui, parcel_id)
end

function Controller.isAutoThermostatEnabled()
  return auto_thermostat == true
end

function Controller.setAutoThermostatEnabled(val)
  auto_thermostat = val and true or false
  saveLibrary()
  return auto_thermostat
end

function Controller.toggleAutoThermostat()
  return Controller.setAutoThermostatEnabled(not auto_thermostat)
end

function Controller.openLibrary(ui, initial_tab, status_msg)
  if not isGameplayUI(ui) then return end
  closeOverlay()
  local existing = ui:getWindow(UIRoomBlueprints)
  if existing then
    if initial_tab then
      existing.active_tab = initial_tab
    end
    if status_msg then
      existing:setStatus(status_msg)
    end
    existing:refreshData()
    existing:bringToTop()
    return
  end
  local dlg = UIRoomBlueprints(ui, Controller, initial_tab, status_msg)
  ModLoader.openWindow(ui, dlg)
end

function Controller.toggleLibrary(ui)
  if not isGameplayUI(ui) then return end
  local existing = ui:getWindow(UIRoomBlueprints)
  if existing then
    existing:close()
    return
  end
  Controller.openLibrary(ui)
end

function Controller.startPickCopy(ui)
  if not isGameplayUI(ui) then return end
  closeConflictingWindows(ui)
  active_overlay = UIRoomBlueprintOverlay(ui, "pick_copy", nil, Controller)
  ModLoader.openWindow(ui, active_overlay)
end

function Controller.startPickMove(ui)
  if not isGameplayUI(ui) then return end
  closeConflictingWindows(ui)
  active_overlay = UIRoomBlueprintOverlay(ui, "pick_move", nil, Controller)
  ModLoader.openWindow(ui, active_overlay)
end

function Controller.startStamp(ui, bp)
  if not isGameplayUI(ui) or not bp then return end
  closeConflictingWindows(ui)
  active_overlay = UIRoomBlueprintOverlay(ui, "stamp", { blueprint = bp }, Controller)
  ModLoader.openWindow(ui, active_overlay)
end

function Controller.startMoveRoom(ui, room)
  if not isGameplayUI(ui) or not Core.isRoomValidForBlueprint(room) then
    if ui then
      ModLoader.notify(ui, "Select a finished, active room to move.")
    end
    return
  end
  local bp, err = Core.captureRoom(room, ui.app.world, false)
  if not bp then
    ModLoader.notify(ui, "Cannot move room: " .. tostring(err))
    return
  end
  closeConflictingWindows(ui)
  active_overlay = UIRoomBlueprintOverlay(ui, "move", {
    blueprint = bp,
    source_room = room,
  }, Controller)
  ModLoader.openWindow(ui, active_overlay)
end

function Controller.onOverlayClosed(overlay)
  if active_overlay == overlay then
    active_overlay = nil
  end
end

function Controller.onRoomPickedForCopy(ui, room)
  local ok, msg = Controller.copyRoomToLibrary(ui, room)
  if ok then
    ui:playSound("YesX.wav")
    ModLoader.notify(ui, msg)
    Controller.openLibrary(ui, "blueprints", msg)
  else
    ui:playSound("wrong2.wav")
    ModLoader.notify(ui, msg or "Failed to copy room.")
  end
end

function Controller.onRoomPickedForMove(ui, room)
  Controller.startMoveRoom(ui, room)
end

function Controller.onStampConfirmed(ui, bp, tx, ty)
  local world = ui.app.world
  local blockers = Core.findAndNudgeObscuringHumanoids(tx, ty, bp.width, bp.height, world, nil, true)
  if #blockers == 0 then
    executeStampNow(ui, bp, tx, ty)
  else
    cancelPendingOp(true)
    pending_op = {
      kind = "stamp",
      ui = ui,
      world = world,
      hospital = ui.hospital,
      bp = cloneBlueprint(bp),
      tx = tx,
      ty = ty,
      ticks = 0,
      max_ticks = 450,
    }
    if world:isPaused() then
      ModLoader.notify(ui, "Unpause briefly so people can step out of the build area.")
    else
      ModLoader.notify(ui, "Clearing people from build area before stamping...")
    end
  end
end

function Controller.onMoveConfirmed(ui, source_room, bp, tx, ty, rotation_steps)
  local world = ui.app.world
  cancelPendingOp(true)
  local rot_n = ((rotation_steps or 0) % 4 + 4) % 4

  local occupants = Core.countRoomOccupants(source_room)
  local blockers = Core.findAndNudgeObscuringHumanoids(
      tx, ty, bp.width, bp.height, world, source_room, true)

  if occupants == 0 and #blockers == 0 then
    executeMoveNow(ui, source_room, bp, tx, ty, rot_n)
  else
    Core.evacuateRoom(source_room)
    pending_op = {
      kind = "move",
      ui = ui,
      world = world,
      hospital = ui.hospital,
      source_room = source_room,
      bp = cloneBlueprint(bp),
      tx = tx,
      ty = ty,
      rotation = rot_n,
      ticks = 0,
      max_ticks = 900,
    }
    if world:isPaused() then
      ModLoader.notify(ui, "Unpause briefly so staff and patients can exit before moving room.")
    else
      ModLoader.notify(ui, "Evacuating " .. Core.unwrapString(source_room.room_info.name, source_room.room_info.id) .. " before relocating...")
    end
  end
end

local function quickCopyHoveredOrPick(ui)
  if not isGameplayUI(ui) then return false end
  local world = ui.app.world
  if ui.cursor_x and ui.cursor_y then
    local wx, wy = ui:ScreenToWorld(ui.cursor_x, ui.cursor_y)
    wx, wy = math.floor(wx), math.floor(wy)
    if world:isOnMap(wx, wy) then
      local room = world:getRoom(wx, wy)
      if room and room.hospital == ui.hospital and Core.isRoomValidForBlueprint(room) then
        local ok, msg = Controller.copyRoomToLibrary(ui, room)
        if ok then
          ui:playSound("YesX.wav")
          ModLoader.notify(ui, msg)
          local lib = ui:getWindow(UIRoomBlueprints)
          if lib then
            lib:setStatus(msg)
            lib:refreshData()
          end
          return true
        end
      end
    end
  end
  Controller.startPickCopy(ui)
  return true
end

-- Load saved blueprints on startup
loadLibrary()

-- Intercept Room:enterEditMode during pending room relocation so evacuating a room
-- completes our Move instead of popping open CorsixTH's vanilla UIEditRoom.
ModLoader.wrapMethod(Room, "enterEditMode", function(orig, self, ...)
  if pending_op and pending_op.kind == "move" and pending_op.source_room == self then
    tryFinishPendingOp()
    return
  end
  return orig(self, ...)
end, MOD_ID)

-- Poll pending evacuations / area clears AND Auto-Thermostat on world ticks
ModLoader.on("world_tick", function(world)
  if auto_thermostat and world and world.ui and isGameplayUI(world.ui) then
    Furnisher.tickThermostat(world, world.ui.hospital, true, false)
  end

  if not pending_op then return end
  if pending_op.world ~= world then
    pending_op = nil
    return
  end

  pending_op.ticks = pending_op.ticks + 1
  if pending_op.ticks % 25 == 0 then
    local op = pending_op
    Core.findAndNudgeObscuringHumanoids(
        op.tx, op.ty, op.bp.width, op.bp.height, world, op.source_room, true)
    if op.kind == "move" and op.source_room then
      Core.evacuateRoom(op.source_room)
    end
  end

  tryFinishPendingOp()

  if pending_op and pending_op.ticks >= pending_op.max_ticks then
    local op = pending_op
    cancelPendingOp(true)
    if op.ui then
      op.ui:playSound("wrong2.wav")
      ModLoader.notify(op.ui, "Room action timed out waiting for area to clear.")
    end
  end
end, MOD_ID)

-- Escape cancels active overlay; R rotates 90 degrees clockwise ONLY during Stamp/Move/Wing Stamp
ModLoader.on("key_press", function(key, modifiers)
  if not active_overlay or active_overlay.closed then
    return
  end
  if key == "escape" then
    if active_overlay.ui then
      active_overlay.ui:playSound("no4.wav")
    end
    closeOverlay()
    return true
  end
  if key == "r" and (not modifiers or (not modifiers.ctrl and not modifiers.alt and not modifiers.shift)) then
    local mode = active_overlay.mode
    if (mode == "stamp" or mode == "move" or mode == "stamp_wing") and active_overlay:rotate90() then
      return true
    end
  end
end, MOD_ID)

-- Guarantee overlay cleanup on fullscreen / conflicting window open or external UI:removeWindow
if type(rawget(_G, "UI")) == "table" then
  local UICls = _G["UI"]
  if type(UICls.addWindow) == "function" then
    ModLoader.wrapMethod(UICls, "addWindow", function(orig, self, win, ...)
      if active_overlay and not active_overlay.closed and win ~= active_overlay and self == active_overlay.ui then
        local UIFullscreenCls = rawget(_G, "UIFullscreen")
        local UIBuildRoomCls = rawget(_G, "UIBuildRoom")
        local UIEditRoomCls = rawget(_G, "UIEditRoom")
        local UIFurnishCorridorCls = rawget(_G, "UIFurnishCorridor")
        local conflicts = (UIFullscreenCls and class.is(win, UIFullscreenCls))
            or (UIBuildRoomCls and class.is(win, UIBuildRoomCls))
            or (UIEditRoomCls and class.is(win, UIEditRoomCls))
            or (UIFurnishCorridorCls and class.is(win, UIFurnishCorridorCls))
        if conflicts then
          closeOverlay()
        end
      end
      return orig(self, win, ...)
    end, MOD_ID)
  end
  if type(UICls.removeWindow) == "function" then
    ModLoader.wrapMethod(UICls, "removeWindow", function(orig, self, win, ...)
      if active_overlay and win == active_overlay then
        local ov = active_overlay
        active_overlay = nil
        if ov.cleanup then
          ov:cleanup()
        end
      end
      return orig(self, win, ...)
    end, MOD_ID)
  end
end

-- Save-game safety: always close overlays (clearing layer 4) and restore any pending room before persist.dump
ModLoader.on("save_pre", function()
  closeOverlay()
  cancelPendingOp(true)
end, MOD_ID)

-- Reset transient state when leaving a level
ModLoader.on("world_exited", function()
  closeOverlay()
  pending_op = nil
  Furnisher.resetThermostatThrottle()
end, MOD_ID)

-- Register hotkeys (Ctrl+F6 preserves vanilla F6 Research screen!)
ModLoader.registerHotkey("f6", { "ctrl" }, "Room Blueprints & Relocator", function(ui)
  if not isGameplayUI(ui) then return false end
  Controller.toggleLibrary(ui)
  return true
end, { ingame_only = true })

ModLoader.registerHotkey("c", { "ctrl", "shift" }, "Copy Room Blueprint", function(ui)
  return quickCopyHoveredOrPick(ui)
end, { ingame_only = true })

ModLoader.registerHotkey("f", { "ctrl", "shift" }, "Corridor Auto-Furnisher", function(ui)
  if not isGameplayUI(ui) then return false end
  Controller.openCorridorFurnisher(ui)
  return true
end, { ingame_only = true })

-- Register Mods menu actions
ModLoader.addMenuAction("Room Blueprints Library (Ctrl+F6)", function(ui)
  Controller.openLibrary(ui, "blueprints")
end)

ModLoader.addMenuAction("Pro Starter Templates", function(ui)
  Controller.openLibrary(ui, "starters")
end)

ModLoader.addMenuAction("Wing Blueprints & Architect", function(ui)
  Controller.openLibrary(ui, "wings")
end)

ModLoader.addMenuAction("Capture Hospital Wing", function(ui)
  Controller.startPickWing(ui)
end)

ModLoader.addMenuAction("Import Blueprint or Wing Code", function(ui)
  Controller.openShareImport(ui)
end)

ModLoader.addMenuAction("Copy Room Blueprint (Ctrl+Shift+C)", function(ui)
  Controller.startPickCopy(ui)
end)

ModLoader.addMenuAction("Move Room Intact", function(ui)
  Controller.startPickMove(ui)
end)

ModLoader.addMenuAction("Corridor Auto-Furnisher (Ctrl+Shift+F)", function(ui)
  Controller.openCorridorFurnisher(ui)
end)

ModLoader.addMenuAction("Toggle Auto-Thermostat", function(ui)
  if not isGameplayUI(ui) then return end
  local on = Controller.toggleAutoThermostat()
  ModLoader.notify(ui, on and "Auto-Thermostat enabled (target warmth 0.24-0.34)."
      or "Auto-Thermostat disabled.")
end)

-- Register native base-game dialog dock cards (UIBuildRoom, UIEditRoom, UIFurnishCorridor)
if ModLoader.attachDockCard then
  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UIBuildRoom",
    side = "right",
    gap = 8,
    create_card = function(host_win, ui)
      if not isGameplayUI(ui) then return nil end
      return DockCards.UIBuildRoomBlueprintsCard(ui, host_win, Controller)
    end,
    sync_card = function(card, host_win)
      if card and card.syncWithHost then
        card:syncWithHost(host_win)
      end
    end,
  })

  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UIEditRoom",
    side = "right",
    gap = 8,
    can_dock = function(host_win)
      return host_win ~= nil
          and host_win.room ~= nil
          and host_win.phase == "objects"
          and Core.isRoomValidForBlueprint(host_win.room)
    end,
    create_card = function(host_win, ui)
      if not isGameplayUI(ui) then return nil end
      return DockCards.UIEditRoomActionsCard(ui, host_win, Controller)
    end,
    sync_card = function(card, host_win)
      if card and card.syncWithHost then
        card:syncWithHost(host_win, false)
      end
    end,
  })

  ModLoader.attachDockCard(MOD_ID, {
    host_class = "UIFurnishCorridor",
    side = "right",
    gap = 8,
    can_dock = function(host_win)
      return host_win ~= nil and not host_win.edit_dialog
    end,
    create_card = function(host_win, ui)
      if not isGameplayUI(ui) then return nil end
      return DockCards.UIFurnishCorridorPlusCard(ui, host_win, Controller)
    end,
    sync_card = function(card, host_win)
      if card and card.syncWithHost then
        card:syncWithHost(host_win)
      end
    end,
  })
end

-- Register Rooms pill on shared top-left UICorsixQuickBar
if ModLoader.registerHudPill then
  ModLoader.registerHudPill(MOD_ID, {
    id = "rooms",
    label = "Rooms",
    order = 10,
    get_text = function()
      return string.format("Rooms (%d)", #blueprints)
    end,
    tooltip = "Room Blueprints, Pro Starters & Corridor Auto-Furnisher (Ctrl+F6)",
    on_click = function(ui)
      if not isGameplayUI(ui) then return end
      Controller.openLibrary(ui, "blueprints")
    end,
  })
end

-- Register 4 Live Floor Heatmaps via shared ModLoader map overlay registry
Heatmaps.registerAll(MOD_ID)

ModLoader.log(MOD_ID, string.format("Loaded (%d saved blueprints, %d wings, thermostat=%s).",
    #blueprints, #wings, auto_thermostat and "ON" or "OFF"))
