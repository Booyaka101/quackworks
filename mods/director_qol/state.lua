-- Persistent configuration and transient runtime state for Hospital Director QoL.
-- Strictly local module state so nothing unserializable ever touches World/Hospital/GameUI.

local MOD_ID = "director_qol"
local DATA_FILE = "settings.lua"

local ok_th, TH = pcall(require, "TH")
local th_string_proxy = (ok_th and type(TH) == "table") and TH.stringProxy or nil

local M = {}

-- Safely unwrap CorsixTH v0.70.3 TH.stringProxy userdata into a plain Lua string.
function M.unwrapStr(val, fallback)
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

local DEFAULT_POLICIES = {
  auto_training = false,
  auto_raise = false,
  auto_raise_max_pct = 15, -- Max % wage increase auto-granted (10, 15, 20, 30, 100)
  urgent_repair_priority = true,
  parcel_zoning_enabled = true,
  casebook_bulk_bar = true,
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
  for _, staff in ipairs(hospital.staff) do
    if class.is(staff, Handyman) then
      -- Respect vanilla persisted parcelNr if already non-zero; otherwise restore saved zone
      if not staff.parcelNr or staff.parcelNr == 0 then
        local skey = M.getHandymanKey(staff)
        local pid = skey and saved[skey] or nil
        if pid and owned[pid] then
          staff.parcelNr = pid
        end
      end
    end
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
