-- Live Town Map (UITownMap) Tactical Upgrade & Docked Town Logistics Card.
-- Verified against CorsixTH v0.70.3 Lua/dialogs/fullscreen/town_map.lua.
-- 100% closure-free callbacks, Font01V-safe ASCII, save-safe (mod_transient = true).

local state = ModLoader.requireModFile("director_qol", "state.lua")
local analytics = ModLoader.requireModFile("director_qol", "analytics.lua")

local col_bg = { red = 154, green = 146, blue = 198 }
local col_caption = { red = 114, green = 106, blue = 162 }
local col_panel = { red = 138, green = 130, blue = 182 }
local col_row = { red = 148, green = 140, blue = 192 }
local col_btn = { red = 96, green = 136, blue = 194 }
local col_ok = { red = 52, green = 148, blue = 78 }
local col_warn = { red = 196, green = 142, blue = 36 }
local col_crit = { red = 198, green = 58, blue = 58 }
local col_neutral = { red = 112, green = 112, blue = 144 }

-- Weak-keyed cache of parcel centroids per world.map (never attaches fields to Map)
local plot_centroid_cache = setmetatable({}, { __mode = "k" })
local open_dashboard_fn = nil

local function getPlotCentroids(map)
  if not map or not map.th then
    return {}
  end
  local cached = plot_centroid_cache[map]
  if cached then
    return cached
  end
  local w, h = map.th:size()
  local sums = {}
  local flags = {}
  -- Stride 2 keeps one-time scan instant (<1ms on 128x128) while staying accurate
  for ty = 1, h, 2 do
    for tx = 1, w, 2 do
      map.th:getCellFlags(tx, ty, flags)
      local pid = flags.parcelId
      if pid and pid > 0 then
        local b = sums[pid]
        if not b then
          b = { sx = 0, sy = 0, n = 0 }
          sums[pid] = b
        end
        b.sx = b.sx + tx
        b.sy = b.sy + ty
        b.n = b.n + 1
      end
    end
  end
  local out = {}
  for pid, b in pairs(sums) do
    if b.n > 0 then
      out[pid] = { x = math.floor(b.sx / b.n + 0.5), y = math.floor(b.sy / b.n + 0.5) }
    end
  end
  plot_centroid_cache[map] = out
  return out
end

local function isRoomMissingStaff(room)
  if not room or not room.is_active or room.crashed then
    return false
  end
  if not room.getRequiredStaffCriteria or not room.getMissingStaff then
    return false
  end
  local req = room:getRequiredStaffCriteria()
  if not req or next(req) == nil then
    return false
  end
  local missing = room:getMissingStaff(req)
  local need = false
  for _, cnt in pairs(missing) do
    if cnt > 0 then need = true; break end
  end
  if not need then
    return false
  end
  local qsize = (room.door and room.door.queue and room.door.queue.reportedSize)
      and room.door.queue:reportedSize() or 0
  local waiting = qsize + (room.getPatientCount and room:getPatientCount() or 0)
  return waiting > 0 or (room.room_info and room.room_info.id == "gp")
end

local function getRoomOutlineColor(canvas, room, pulse_on)
  -- Check smoking/critical machine or unstaffed room first
  local has_smoking = false
  if room.objects then
    for obj, _ in pairs(room.objects) do
      if obj.isMachine and obj:isMachine() and obj.strength and obj.strength > 0 then
        local rem = obj.getRemainingUses and obj:getRemainingUses() or (obj.strength - (obj.times_used or 0))
        if rem < 4 then
          has_smoking = true
          break
        end
      end
    end
  end
  if has_smoking or isRoomMissingStaff(room) then
    return pulse_on and canvas:mapRGB(255, 58, 58) or canvas:mapRGB(255, 196, 48)
  end

  local cats = room.room_info and room.room_info.categories
  if cats then
    if cats.diagnosis then
      return canvas:mapRGB(72, 178, 255)
    elseif cats.treatment then
      return canvas:mapRGB(62, 218, 112)
    elseif cats.clinics then
      return canvas:mapRGB(48, 214, 204)
    elseif cats.facilities then
      return canvas:mapRGB(242, 186, 56)
    end
  end
  return canvas:mapRGB(210, 210, 230)
end

local function drawLiveTownMapOverlay(self, canvas, x, y)
  local hospital = self.ui and self.ui.hospital
  local world = hospital and hospital.world
  local map = world and world.map
  if not hospital or not world or not map or not canvas or not canvas.drawRect or not canvas.mapRGB then
    return
  end

  local s = (TheApp and TheApp.config and TheApp.config.ui_scale) or 1
  local ox = self.x * s + x + 227 * s
  local oy = self.y * s + y + 25 * s
  local pulse_on = ((world.tick_count or 0) % 24) < 12

  -- 1. Colored tactical room outlines & smoking/worn machine warning dots
  local warn_dot_col = pulse_on and canvas:mapRGB(255, 224, 48) or canvas:mapRGB(255, 48, 48)
  local warn_border_col = canvas:mapRGB(32, 12, 18)

  if world.rooms then
    for _, room in pairs(world.rooms) do
      if room.hospital == hospital and room.is_active and not room.crashed
          and room.x and room.y and room.width and room.height then
        local rx = ox + (room.x - 1) * 3 * s
        local ry = oy + (room.y - 1) * 3 * s
        local rw = room.width * 3 * s
        local rh = room.height * 3 * s
        local col = getRoomOutlineColor(canvas, room, pulse_on)
        local t = math.max(1, s)
        canvas:drawRect(col, rx, ry, rw, t)
        canvas:drawRect(col, rx, ry + rh - t, rw, t)
        canvas:drawRect(col, rx, ry, t, rh)
        canvas:drawRect(col, rx + rw - t, ry, t, rh)

        -- Smoking / critically worn machine warning dots (<40% or <4 uses)
        if room.objects then
          for obj, _ in pairs(room.objects) do
            if obj.isMachine and obj:isMachine() and not obj.master
                and obj.strength and obj.strength > 0 and obj.tile_x and obj.tile_y then
              local rem = obj.getRemainingUses and obj:getRemainingUses() or (obj.strength - (obj.times_used or 0))
              local pct = math.max(0, rem) / obj.strength * 100
              if rem < 4 or pct < 40 then
                local mx = ox + obj.tile_x * 3 * s - 3 * s
                local my = oy + obj.tile_y * 3 * s - 1 * s
                canvas:drawRect(warn_border_col, mx - s, my - s, 6 * s, 6 * s)
                canvas:drawRect(warn_dot_col, mx, my, 4 * s, 4 * s)
              end
            end
          end
        end
      end
    end
  end

  -- 2. Owned plot numbers (P1, P2, ...) at cached plot centroids
  local centroids = getPlotCentroids(map)
  local pill_bg = canvas:mapRGB(24, 22, 42)
  local font = self.info_font
  if hospital.ownedPlots and font and font.draw then
    for _, pid in ipairs(hospital.ownedPlots) do
      local c = centroids[pid]
      if c then
        local px = ox + (c.x - 1) * 3 * s
        local py = oy + (c.y - 1) * 3 * s
        local lbl = "P" .. tostring(pid)
        canvas:drawRect(pill_bg, px - 2 * s, py - 2 * s, 18 * s, 11 * s)
        font:draw(canvas, lbl, px, py - s)
      end
    end
  end
end

-- ============================================================================
-- UITownLogisticsCard (docked beside UITownMap, sw >= 840)
-- ============================================================================
local HEATMAP_BUTTONS = {
  { id = "thermal", label = "Thermal", tip = "Activate Thermal floor heatmap on the hospital map" },
  { id = "queues", label = "Queues", tip = "Activate Queue and Bottleneck floor heatmap" },
  { id = "hygiene", label = "Hygiene", tip = "Activate Hygiene and Litter floor heatmap" },
  { id = "zones", label = "Zones", tip = "Activate Plot and Zone Coverage floor heatmap" },
  { id = "off", label = "Map OFF", tip = "Turn off any active floor heatmap overlay" },
}

class "UITownLogisticsCard" (UIResizable)

---@type UITownLogisticsCard
local UITownLogisticsCard = _G["UITownLogisticsCard"]

function UITownLogisticsCard:UITownLogisticsCard(ui, host_win)
  self:UIResizable(ui, 212, 314, col_bg)
  self.ui = ui
  self.host_win = host_win
  self.hospital = ui and ui.hospital or nil
  self.default_button_sound = "selectx.wav"
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.mod_transient = true

  -- Header (y = 8, h = 22)
  self:addBevelPanel(8, 8, 196, 22, col_caption)
    :setLabel("Town Logistics"):setAutoClip(true).lowered = true

  -- Per-plot Handyman Coverage rows (4 slots: y = 36 .. 124)
  self.plot_panels = {}
  for i = 1, 4 do
    local py = 36 + (i - 1) * 24
    local p = self:addBevelPanel(8, py, 196, 20, col_row):setAutoClip(true)
    p.lowered = true
    self.plot_panels[i] = p
  end

  -- Active Machine Warnings strip (y = 134, h = 22)
  self.mach_panel = self:addBevelPanel(8, 134, 196, 22, col_ok):setAutoClip(true)
  self.mach_panel.lowered = true

  -- Floor Heatmap section header (y = 162, h = 20)
  self:addBevelPanel(8, 162, 196, 20, col_caption)
    :setLabel("Floor Heatmaps"):setAutoClip(true).lowered = true

  -- 2-column grid of heatmap buttons (y = 186 .. 274)
  self.hm_widgets = {}
  for idx, spec in ipairs(HEATMAP_BUTTONS) do
    local row = math.floor((idx - 1) / 2)
    local col = (idx - 1) % 2
    local bx = 8 + col * 100
    local by = 186 + row * 28
    local bw = (idx == #HEATMAP_BUTTONS and col == 0) and 196 or 96
    local p = self:addBevelPanel(bx, by, bw, 24, col_btn):setLabel(spec.label):setAutoClip(true)
    local b = p:makeButton(0, 0, bw, 24, nil, self.onHeatmapClick):setTooltip(spec.tip)
    b.overlay_id = spec.id
    self.hm_widgets[idx] = { id = spec.id, panel = p, btn = b }
  end

  -- Bottom button: Director F8 (y = 280, h = 26)
  self:addBevelPanel(8, 280, 196, 26, col_btn):setLabel("Director Panel (F8)"):setAutoClip(true)
    :makeButton(0, 0, 196, 26, nil, self.onOpenDashboardClick)
    :setTooltip("Close Town Map and open Hospital Director Dashboard (F8)")

  self:refresh()
end

function UITownLogisticsCard:refresh()
  local hosp = self.hospital
  if not hosp then
    return
  end

  -- Count handymen per assigned parcel
  local Handyman = rawget(_G, "Handyman")
  local hm_per_plot = { [0] = 0 }
  if Handyman and hosp.staff then
    for _, s in ipairs(hosp.staff) do
      if class.is(s, Handyman) and not s.fired then
        local z = s.parcelNr or 0
        hm_per_plot[z] = (hm_per_plot[z] or 0) + 1
      end
    end
  end
  local workloads = analytics.getHandymanPlotWorkloads(hosp)
  local plots = hosp.ownedPlots or { 1 }

  for i = 1, 4 do
    local p = self.plot_panels[i]
    local pid = plots[i]
    if pid then
      p:setVisible(true)
      local wl = workloads[pid] or { repairing = 0, watering = 0, cleaning = 0, total = 0 }
      local hm_n = (hm_per_plot[pid] or 0) + (hm_per_plot[0] or 0)
      p:setLabel(string.format("P%d: %d HM - %dr %dp %dl", pid, hm_n, wl.repairing, wl.watering, wl.cleaning))
      if hm_n == 0 and wl.total > 0 then
        p:setColour(col_crit)
      elseif wl.repairing > 0 then
        p:setColour(col_warn)
      else
        p:setColour(col_row)
      end
    elseif i == 4 and #plots > 4 then
      p:setVisible(true)
      p:setLabel(string.format("+%d more owned plots", #plots - 3))
      p:setColour(col_panel)
    else
      p:setVisible(false)
    end
  end

  -- Count worn / smoking machines
  local worn_n = 0
  local smoking_n = 0
  if hosp.world and hosp.world.rooms then
    for _, room in pairs(hosp.world.rooms) do
      if room.hospital == hosp and room.is_active and not room.crashed and room.objects then
        for obj, _ in pairs(room.objects) do
          if obj.isMachine and obj:isMachine() and not obj.master and obj.strength and obj.strength > 0 then
            local rem = obj.getRemainingUses and obj:getRemainingUses() or (obj.strength - (obj.times_used or 0))
            local pct = math.max(0, rem) / obj.strength * 100
            if rem < 4 then
              smoking_n = smoking_n + 1
              worn_n = worn_n + 1
            elseif pct < 40 then
              worn_n = worn_n + 1
            end
          end
        end
      end
    end
  end
  if smoking_n > 0 then
    self.mach_panel:setLabel(string.format("%d Smoking, %d Worn!", smoking_n, worn_n))
    self.mach_panel:setColour(col_crit)
  elseif worn_n > 0 then
    self.mach_panel:setLabel(string.format("Worn Machines: %d", worn_n))
    self.mach_panel:setColour(col_warn)
  else
    self.mach_panel:setLabel("All Machines Healthy")
    self.mach_panel:setColour(col_ok)
  end

  -- Highlight active floor heatmap button
  local active_ov = ModLoader and ModLoader.getActiveMapOverlay and ModLoader.getActiveMapOverlay() or nil
  for _, w in ipairs(self.hm_widgets) do
    local is_sel = (w.id == "off" and active_ov == nil) or (w.id == active_ov)
    w.panel:setColour(is_sel and col_ok or col_btn)
  end
end

function UITownLogisticsCard:onHeatmapClick(_, btn)
  local oid = btn and btn.overlay_id
  if not oid then
    return
  end
  if ModLoader and ModLoader.setMapOverlay then
    if oid == "off" then
      ModLoader.setMapOverlay(nil)
    else
      ModLoader.setMapOverlay(oid)
    end
  end
  self:refresh()
end

function UITownLogisticsCard:onOpenDashboardClick()
  local ui = self.ui
  if self.host_win and not self.host_win.closed and self.host_win.close then
    self.host_win:close()
  end
  if open_dashboard_fn and ui then
    open_dashboard_fn(ui, "handymen")
  end
end

-- ============================================================================
-- Module API
-- ============================================================================
local M = {}

function M.install(open_dashboard_cb)
  open_dashboard_fn = open_dashboard_cb
  local UITownMap = rawget(_G, "UITownMap")
  if UITownMap then
    ModLoader.wrapMethod(UITownMap, "draw", function(orig, self, canvas, x, y)
      orig(self, canvas, x, y)
      drawLiveTownMapOverlay(self, canvas, x, y)
    end, state.MOD_ID)
  end

  if ModLoader and ModLoader.attachDockCard then
    ModLoader.attachDockCard(state.MOD_ID, {
      host_class = "UITownMap",
      side = "right",
      gap = 8,
      min_screen_width = 840,
      can_dock = function(host_win, ui)
        return host_win ~= nil and ui and ui.hospital ~= nil
      end,
      create_card = function(host_win, ui)
        return UITownLogisticsCard(ui, host_win)
      end,
      sync_card = function(card)
        if card and card.refresh then
          card:refresh()
        end
      end,
    })
  end
end

M.UITownLogisticsCard = UITownLogisticsCard
M.drawLiveTownMapOverlay = drawLiveTownMapOverlay

return M
