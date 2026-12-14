-- Persistent configuration and transient runtime state for Hospital Director QoL.
-- Strictly local module state so nothing unserializable ever touches World/Hospital/GameUI.

local MOD_ID = "director_qol"
local DATA_FILE = "settings.lua"

local ok_th, TH = pcall(require, "TH")
local th_string_proxy = (ok_th and type(TH) == "table") and TH.stringProxy or nil

local M = {}

local FALLBACK_THEME = {
  bg          = { red = 154, green = 146, blue = 198 },
  header      = { red = 174, green = 166, blue = 218 },
  panel       = { red = 134, green = 126, blue = 178 },
  row         = { red = 144, green = 136, blue = 188 },
  row_alt     = { red = 133, green = 128, blue = 183 },
  inset       = { red = 118, green = 110, blue = 162 },
  btn         = { red = 154, green = 146, blue = 198 },
  btn_primary = { red = 98,  green = 158, blue = 118 },
  ok          = { red = 94,  green = 164, blue = 112 },
  warn        = { red = 204, green = 152, blue = 68  },
  danger      = { red = 198, green = 84,  blue = 90  },
  neutral     = { red = 127, green = 123, blue = 149 },
  accent      = { red = 104, green = 148, blue = 192 },
  close_btn   = { red = 186, green = 96,  blue = 102 },
}

-- Shared QuackWorks theme helper with clean fallback if ModLoader.THEME is unavailable.
function M.getTheme()
  return (ModLoader and ModLoader.THEME) or FALLBACK_THEME
end

-- Safely unwrap CorsixTH v0.70.3 TH.stringProxy userdata into a plain Lua string.
function M.unwrapStr(val, fallback)
  if ModLoader and ModLoader.unwrapString then
    return ModLoader.unwrapString(val, fallback)
  end
  if val == nil then
    return fallback or ""
  end
  local t = type(val)
  if t == "string" then
    return val
  end
  if t == "userdata" and th_string_proxy and th_string_proxy._unwrap then
    local ok, res = pcall(th_string_proxy._unwrap, val)
    if ok and type(res) == "string" then
      return res
    end
  end
  return tostring(val)
end

-- Clean singular/plural formatting helper.
function M.plural(n, singular, plural_form)
  if n == 1 then
    return tostring(n) .. " " .. singular
  end
  return tostring(n) .. " " .. (plural_form or (singular .. "s"))
end

-- Crisp comma-formatted money helper (delegates to ModLoader.formatMoney when present).
function M.formatMoney(amount)
  if ModLoader and ModLoader.formatMoney then
    return ModLoader.formatMoney(amount)
  end
  local n = tonumber(amount) or 0
  if n ~= n or n == math.huge or n == -math.huge then
    return "$0"
  end
  local neg = n < 0
  local s = tostring(math.floor(math.abs(n) + 0.5))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return (neg and "-$" or "$") .. out
end

local DEFAULT_POLICIES = {
  auto_training = false,
  auto_raise = false,
  auto_raise_max_pct = 15, -- Max % wage increase auto-granted (10, 15, 20, 30, 100)
  urgent_repair_priority = true,
  parcel_zoning_enabled = true,
  casebook_bulk_bar = true,
  -- Round 3: Smart Traffic & Triage
  auto_queue_rebalance = false,
  emergency_triage = false,
  -- Round 3: Configurable Auto-Pause Alerts
  autopause_emergency = false,
  autopause_epidemic = false,
  autopause_vip = false,
  autopause_smoking_machine = false,
  -- Round 3: Audio & Focus QoL (#3140, #2370)
  pause_music_on_pause = false,
  focus_loss_mute = false,
  focus_loss_pause = false,
  -- Round 6: Native Base-Game Automation Policies
  auto_replace_machines = false,
  auto_send_uncurable = false,
  -- Round 7: World Badges, Epidemic Radar, Auto-Hire & Sandbox Rules
  overhead_room_badges = true,
  epidemic_radar = true,
  auto_hire_enabled = false,
  auto_hire_avoid_drawbacks = true,
  auto_hire_min_doctors = 0,
  auto_hire_min_nurses = 0,
  auto_hire_min_handymen = 0,
  auto_hire_min_receptionists = 0,
  rules_flow_mult = 1.0,
  rules_earthquakes = true,
  rules_emergencies = true,
}

M.MOD_ID = MOD_ID

-- Persisted user data loaded from ModData/director_qol/settings.lua
M.data = {
  policies = {},
  handyman_zones = {},
  last_vip_reports = {},
}

-- Per-world transient state (cleared on world_exited)
M.runtime = {
  auto_raise_count = 0,
  auto_raise_last = nil,
  auto_train_assigned = 0,
  auto_train_tick = 0,
  last_vip = nil,
  rebalanced_count = 0,
  triaged_count = 0,
  triage_tick = 0,
  autopause_count = 0,
  autopause_last = nil,
  auto_replaced_count = 0,
  auto_sent_uncurable = 0,
  auto_hired_count = 0,
  auto_hire_last = nil,
}

local function copyDefaults()
  if type(M.data.policies) ~= "table" then
    M.data.policies = {}
  end
  for k, v in pairs(DEFAULT_POLICIES) do
    if M.data.policies[k] == nil then
      M.data.policies[k] = v
    end
  end
  if type(M.data.handyman_zones) ~= "table" then
    M.data.handyman_zones = {}
  end
  if type(M.data.last_vip_reports) ~= "table" then
    M.data.last_vip_reports = {}
  end
end

function M.load()
  local loaded = ModLoader.loadData(MOD_ID, DATA_FILE)
  if type(loaded) == "table" then
    M.data = loaded
  else
    M.data = {
      policies = {},
      handyman_zones = {},
      last_vip_reports = {},
    }
  end
  copyDefaults()
end

function M.save()
  copyDefaults()
  ModLoader.saveData(MOD_ID, M.data, DATA_FILE)
end

function M.resetRuntime()
  M.runtime.auto_raise_count = 0
  M.runtime.auto_raise_last = nil
  M.runtime.auto_train_assigned = 0
  M.runtime.auto_train_tick = 0
  M.runtime.last_vip = nil
  M.runtime.rebalanced_count = 0
  M.runtime.triaged_count = 0
  M.runtime.triage_tick = 0
  M.runtime.autopause_count = 0
  M.runtime.autopause_last = nil
  M.runtime.auto_replaced_count = 0
  M.runtime.auto_sent_uncurable = 0
  M.runtime.auto_hired_count = 0
  M.runtime.auto_hire_last = nil
end

function M.getHospitalKey(hospital)
  if not hospital or not hospital.world or not hospital.world.map then
    return "default"
  end
  local lvl = tostring(hospital.world.map.level_number or "custom")
  local name = M.unwrapStr(hospital.name, "PLAYER")
  return lvl .. ":" .. name
end

function M.getHandymanKey(staff)
  if not staff or not staff.profile then
    return nil
  end
  local full_name = M.unwrapStr(staff.profile:getFullName(), "")
  if full_name == "" then
    return nil
  end
  return full_name
end

function M.setHandymanZone(hospital, staff, parcel_id)
  local hkey = M.getHospitalKey(hospital)
  local skey = M.getHandymanKey(staff)
  if not skey then
    return
  end
  if type(M.data.handyman_zones[hkey]) ~= "table" then
    M.data.handyman_zones[hkey] = {}
  end
  if parcel_id == 0 then
    M.data.handyman_zones[hkey][skey] = nil
  else
    M.data.handyman_zones[hkey][skey] = parcel_id
  end
  M.save()
end

function M.clearHospitalZones(hospital)
  if not hospital then
    return
  end
  local hkey = M.getHospitalKey(hospital)
  if M.data.handyman_zones[hkey] then
    M.data.handyman_zones[hkey] = nil
    M.save()
  end
end

function M.removeHandymanZone(hospital, staff)
  if not hospital or not staff then
    return
  end
  local hkey = M.getHospitalKey(hospital)
  local saved = M.data.handyman_zones[hkey]
  if type(saved) ~= "table" then
    return
  end
  local skey = M.getHandymanKey(staff)
  if skey and saved[skey] ~= nil then
    saved[skey] = nil
    M.save()
  end
end

function M.syncHandymanZonesFromHospital(hospital)
  if not hospital or not hospital.staff then
    return
  end
  local Handyman = rawget(_G, "Handyman")
  if not Handyman then
    return
  end
  local hkey = M.getHospitalKey(hospital)
  local fresh = {}
  local any = false
  for _, staff in ipairs(hospital.staff) do
    if class.is(staff, Handyman) and not staff.fired and not staff.dead then
      local pid = staff.parcelNr or 0
      if pid ~= 0 then
        local skey = M.getHandymanKey(staff)
        if skey then
          fresh[skey] = pid
          any = true
        end
      end
    end
  end
  M.data.handyman_zones[hkey] = any and fresh or nil
  M.save()
end

function M.restoreHandymanZones(hospital)
  if not hospital or not hospital.staff then
    return
  end
  local hkey = M.getHospitalKey(hospital)
  local saved = M.data.handyman_zones[hkey]
  if type(saved) ~= "table" then
    return
  end

  local owned = {}
  if hospital.ownedPlots then
    for _, pid in ipairs(hospital.ownedPlots) do
      owned[pid] = true
    end
  end

  local Handyman = rawget(_G, "Handyman")
  if not Handyman then
    return
  end
  local live_keys = {}
  for _, staff in ipairs(hospital.staff) do
    if class.is(staff, Handyman) and not staff.fired and not staff.dead then
      local skey = M.getHandymanKey(staff)
      if skey then
        live_keys[skey] = true
        -- Respect native persisted parcelNr if non-zero; otherwise restore saved zone if plot is owned
        if not staff.parcelNr or staff.parcelNr == 0 then
          local pid = saved[skey]
          if pid and owned[pid] then
            staff.parcelNr = pid
          end
        else
          -- Keep ModData in sync with native save value
          saved[skey] = staff.parcelNr
        end
      end
    end
  end
  -- Prune stale entries for fired/removed handymen
  local changed = false
  for skey, pid in pairs(saved) do
    if not live_keys[skey] or not owned[pid] then
      saved[skey] = nil
      changed = true
    end
  end
  if changed then
    M.save()
  end
end

function M.recordVipReport(hospital, report)
  M.runtime.last_vip = report
  local hkey = M.getHospitalKey(hospital)
  M.data.last_vip_reports[hkey] = report
  M.save()
end

function M.getLastVipReport(hospital)
  if M.runtime.last_vip then
    return M.runtime.last_vip
  end
  local hkey = M.getHospitalKey(hospital)
  return M.data.last_vip_reports[hkey]
end

copyDefaults()

return M
