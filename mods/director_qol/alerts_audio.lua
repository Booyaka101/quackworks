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

-- Audio/Focus tracking so we strictly restore the exact prior state and never override manual user pauses
local music_paused_by_game = false
local music_paused_by_focus = false
local focus_muted_active = false
local saved_play_sounds = nil
local saved_play_announcements = nil
local focus_paused_active = false
local saved_game_speed = nil

function M.resetWorldState()
  tick_counter = 0
  last_pause_tick = {}
  paused_machines = setmetatable({}, { __mode = "k" })
  focus_paused_active = false
  saved_game_speed = nil

  -- If music was paused solely because the previous game world was paused, resume cleanly
  if music_paused_by_game then
    music_paused_by_game = false
    local audio = TheApp and TheApp.audio
    if audio and audio.background_music and audio.background_paused and not music_paused_by_focus then
      pcall(audio.pauseBackgroundTrack, audio)
    end
  end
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

-- #3140: Sync background music pause state with game pause state.
function M.syncMusicWithPause(world)
  local audio = TheApp and TheApp.audio
  if not audio or not audio.pauseBackgroundTrack then
    return
  end
  local want_pause = state.data.policies.pause_music_on_pause and world and world.isPaused and world:isPaused()
  if want_pause then
    if audio.background_music and not audio.background_paused and not music_paused_by_focus then
      pcall(audio.pauseBackgroundTrack, audio)
      if audio.background_paused then
        music_paused_by_game = true
      end
    end
  else
    if music_paused_by_game then
      music_paused_by_game = false
      if audio.background_music and audio.background_paused and not music_paused_by_focus then
        pcall(audio.pauseBackgroundTrack, audio)
      end
    end
  end
end

-- #2370: Handle SDL window focus gain/loss cleanly without touching mouse capture.
function M.handleWindowFocus(focused, app, ui)
  app = app or TheApp
  if not app then
    return
  end
  local audio = app.audio
  local world = app.world
  local is_editor = (ModLoader and ModLoader.isMapEditor and ModLoader.isMapEditor(ui)) or false

  if not focused then
    -- Focus LOST: optional auto-mute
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
      if audio.background_music and not audio.background_paused then
        pcall(audio.pauseBackgroundTrack, audio)
        if audio.background_paused then
          music_paused_by_focus = true
        end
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
  else
    -- Focus REGAINED: restore exact audio state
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

      if music_paused_by_focus then
        music_paused_by_focus = false
        if audio.background_music and audio.background_paused and not music_paused_by_game then
          pcall(audio.pauseBackgroundTrack, audio)
        end
      end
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
