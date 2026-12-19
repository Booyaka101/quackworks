-- Configurable Auto-Pause Alerts + Top-Voted Audio & Focus QoL (#3140, #2370).
-- Verified against CorsixTH v0.70.3 Lua/world.lua, Lua/audio.lua, Lua/hospital.lua,
-- Lua/hospitals/player_hospital.lua, Lua/epidemic.lua, Lua/entities/machine.lua.

local state = ModLoader.requireModFile("director_qol", "state.lua")

local M = {}

local AUTOPAUSE_COOLDOWN_TICKS = 60

-- Runtime transient state (never persisted on World/Hospital/Audio)
local tick_counter = 0
local last_pause_tick = {}
local paused_machines = setmetatable({}, { __mode = "k" })

-- Canonical Audio/Focus state machine so #3140 and #2370 compose cleanly in every order
-- without ever overriding a user who manually paused music in Jukebox or disabled music in config.
local music_paused_by_mod = false
local is_window_focused = true
local focus_muted_active = false
local saved_play_sounds = nil
local saved_play_announcements = nil
local focus_paused_active = false
local saved_game_speed = nil

-- Single source of truth for background music pause state across #3140 (game pause) & #2370 (focus mute).
local function reconcileMusicState(app, world)
  app = app or TheApp
  local audio = app and app.audio
  if not audio or not audio.pauseBackgroundTrack then
    return
  end
  -- Never touch music if user disabled music in config or no track is loaded
  if (app.config and app.config.play_music == false) or not audio.background_music then
    music_paused_by_mod = false
    return
  end

  local want_pause_for_focus = (not is_window_focused) and state.data.policies.focus_loss_mute
  local want_pause_for_game = state.data.policies.pause_music_on_pause
      and world and world.isPaused and world:isPaused()
  local want_paused = want_pause_for_focus or want_pause_for_game

  if want_paused then
    if not audio.background_paused then
      pcall(audio.pauseBackgroundTrack, audio)
      if audio.background_paused then
        music_paused_by_mod = true
      end
    end
  else
    if music_paused_by_mod then
      music_paused_by_mod = false
      if audio.background_paused then
        pcall(audio.pauseBackgroundTrack, audio)
      end
    end
  end
end

function M.resetWorldState()
  tick_counter = 0
  last_pause_tick = {}
  paused_machines = setmetatable({}, { __mode = "k" })
  focus_paused_active = false
  saved_game_speed = nil

  -- Reconcile music with no active world (resumes if focused; stays paused if unfocused & focus_loss_mute)
  reconcileMusicState(TheApp, nil)
end

function M.onWorldTick()
  tick_counter = tick_counter + 1
end

local function triggerAutoPause(world, key, label)
  if not world then
    return false
  end
  local ui = world.ui or (TheApp and TheApp.ui)
  if ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui) then
    return false
  end
  if world.isPaused and world:isPaused() then
    return false
  end
  local prev = last_pause_tick[key]
  if prev and (tick_counter - prev) < AUTOPAUSE_COOLDOWN_TICKS then
    return false
  end
  last_pause_tick[key] = tick_counter

  if world.setSpeed then
    world:setSpeed("Pause")
  end
  state.runtime.autopause_count = state.runtime.autopause_count + 1
  state.runtime.autopause_last = label
  if ui then
    ModLoader.notify(ui, "Auto-Paused: " .. label)
  end
  return true
end

-- Sync background music (and focus-mute SFX) when pause or focus-mute policies change.
function M.syncMusicWithPause(world)
  local app = TheApp
  if not state.data.policies.focus_loss_mute and focus_muted_active and app and app.audio then
    focus_muted_active = false
    if app.config and saved_play_announcements ~= nil then
      app.config.play_announcements = saved_play_announcements
    end
    if saved_play_sounds and app.audio.playSoundEffects then
      pcall(app.audio.playSoundEffects, app.audio, true)
    end
    saved_play_sounds = nil
    saved_play_announcements = nil
  end
  reconcileMusicState(app, world)
end

-- #2370: Handle SDL window focus gain/loss cleanly without touching mouse capture.
function M.handleWindowFocus(focused, app, ui)
  app = app or TheApp
  if not app then
    return
  end
  is_window_focused = not not focused
  local audio = app.audio
  local world = app.world
  local is_editor = (ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui)) or false

  if not is_window_focused then
    -- Focus LOST: optional auto-mute (SFX + announcements; music handled by reconcileMusicState)
    if state.data.policies.focus_loss_mute and not focus_muted_active and audio then
      saved_play_sounds = app.config and app.config.play_sounds
      saved_play_announcements = app.config and app.config.play_announcements
      focus_muted_active = true

      if app.config then
        app.config.play_announcements = false
      end
      if saved_play_sounds and audio.playSoundEffects then
        pcall(audio.playSoundEffects, audio, false)
      end
    end

    -- Focus LOST: optional auto-pause
    if state.data.policies.focus_loss_pause and not focus_paused_active
        and world and not is_editor and world.isPaused and not world:isPaused() then
      local cur_speed = world.getCurrentSpeed and world:getCurrentSpeed() or "Normal"
      if cur_speed ~= "Pause" then
        saved_game_speed = cur_speed
        focus_paused_active = true
        world:setSpeed("Pause")
      end
    end

    reconcileMusicState(app, world)
  else
    -- Focus REGAINED: restore exact SFX & announcements state
    if focus_muted_active and audio then
      focus_muted_active = false
      if app.config and saved_play_announcements ~= nil then
        app.config.play_announcements = saved_play_announcements
      end
      if saved_play_sounds and audio.playSoundEffects then
        pcall(audio.playSoundEffects, audio, true)
      end
      saved_play_sounds = nil
      saved_play_announcements = nil
    end

    -- Focus REGAINED: restore exact game speed (unless mustPause window opened)
    if focus_paused_active then
      local restore_speed = saved_game_speed
      focus_paused_active = false
      saved_game_speed = nil
      if world and not is_editor and world.isPaused and world:isPaused()
          and (not world.mustPause or not world:mustPause())
          and restore_speed and restore_speed ~= "Pause" then
        world:setSpeed(restore_speed)
      end
    end

    -- Reconcile music AFTER speed restore so music stays paused if game is still paused under #3140
    reconcileMusicState(app, world)
  end
end

function M.installHooks()
  local World = rawget(_G, "World")
  local Hospital = rawget(_G, "Hospital")
  local PlayerHospital = rawget(_G, "PlayerHospital")
  local Epidemic = rawget(_G, "Epidemic")
  local Machine = rawget(_G, "Machine")

  -- #3140: Pause/resume background music on game pause transitions
  if World then
    ModLoader.wrapMethod(World, "setSpeed", function(orig, self, new_speed)
      local res = orig(self, new_speed)
      M.syncMusicWithPause(self)
      return res
    end, state.MOD_ID)
  end

  -- #2370: Window focus loss auto-mute / auto-pause
  ModLoader.on("window_focus", function(focused, app, ui)
    M.handleWindowFocus(focused, app, ui)
  end, state.MOD_ID)

  -- Auto-Pause: Emergency arrival (Hospital:createEmergency returns nil on success)
  if Hospital then
    ModLoader.wrapMethod(Hospital, "createEmergency", function(orig, self, emergency)
      local err = orig(self, emergency)
      if err == nil and state.data.policies.autopause_emergency
          and self.isPlayerHospital and self:isPlayerHospital() then
        local dname = self.emergency and self.emergency.disease
            and state.unwrapStr(self.emergency.disease.name, "Emergency") or "Emergency"
        triggerAutoPause(self.world, "emergency", "Emergency arrival (" .. dname .. ")")
      end
      return err
    end, state.MOD_ID)
  end

  -- Auto-Pause: Epidemic outbreak
  if Epidemic then
    ModLoader.wrapMethod(Epidemic, "revealEpidemic", function(orig, self)
      local res = orig(self)
      if state.data.policies.autopause_epidemic
          and self.hospital and self.hospital.isPlayerHospital and self.hospital:isPlayerHospital() then
        local dname = self.disease and state.unwrapStr(self.disease.name, "Epidemic") or "Epidemic"
        triggerAutoPause(self.world or self.hospital.world, "epidemic", "Epidemic outbreak (" .. dname .. ")")
      end
      return res
    end, state.MOD_ID)
  end

  -- Auto-Pause: VIP arrival
  if PlayerHospital then
    ModLoader.wrapMethod(PlayerHospital, "onSpawnVIP", function(orig, self)
      local res = orig(self)
      if state.data.policies.autopause_vip then
        triggerAutoPause(self.world, "vip", "VIP visitor arriving")
      end
      return res
    end, state.MOD_ID)
  end

  -- Auto-Pause: Machine starts smoking (<4 remaining uses), once per breakdown cycle
  if Machine then
    ModLoader.wrapMethod(Machine, "callHandymanForRepairIfNecessary", function(orig, self, room)
      local res = orig(self, room)
      if state.data.policies.autopause_smoking_machine
          and self.hospital and self.hospital.isPlayerHospital and self.hospital:isPlayerHospital()
          and self.getRemainingUses and self:getRemainingUses() < 4
          and not paused_machines[self] then
        paused_machines[self] = true
        local mname = state.unwrapStr(self.object_type and self.object_type.name, "Machine")
        triggerAutoPause(self.world or self.hospital.world, "smoking_machine", mname .. " is smoking!")
      end
      return res
    end, state.MOD_ID)

    ModLoader.wrapMethod(Machine, "machineRepaired", function(orig, self, room, strength_reducible)
      paused_machines[self] = nil
      return orig(self, room, strength_reducible)
    end, state.MOD_ID)

    ModLoader.wrapMethod(Machine, "replaceMachine", function(orig, self, cost)
      paused_machines[self] = nil
      return orig(self, cost)
    end, state.MOD_ID)
  end
end

return M
