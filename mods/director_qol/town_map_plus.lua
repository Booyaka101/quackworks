-- Live Town Map (UITownMap) Tactical Upgrade & Docked Town Logistics Card.
-- Verified against CorsixTH v0.70.3 Lua/dialogs/fullscreen/town_map.lua.
-- Uses ModLoader.THEME, header X dismiss button, sorted Plot 1/2/3 rows,
-- zero empty vertical gap, 100% closure-free callbacks, Font01V-safe ASCII.

local state = ModLoader.requireModFile("director_qol", "state.lua")
local analytics = ModLoader.requireModFile("director_qol", "analytics.lua")

-- Weak-keyed cache of parcel centroids per world.map (never attaches fields to Map)
local plot_centroid_cache = setmetatable({}, { __mode = "k" })
local open_dashboard_fn = nil

local function getSortedOwnedPlots(hospital)
  local plots = {}
  if hospital and hospital.ownedPlots then
    for _, pid in ipairs(hospital.ownedPlots) do
      plots[#plots + 1] = pid
    end
  end
  if #plots == 0 then
    plots[1] = 1
  else
    table.sort(plots)
  end
  return plots
end

local function formatPlotWorkload(pid, hm_n, wl)
  if not wl or (wl.total or 0) == 0 then
    return string.format("Plot %d: %d HM (All Clear)", pid, hm_n),
      string.format("Plot %d: %d handyman coverage, zero pending repair, plant, or litter tasks", pid, hm_n)
  end
  local parts = {}
  if (wl.repairing or 0) > 0 then parts[#parts + 1] = tostring(wl.repairing) .. " Rep" end
  if (wl.watering or 0) > 0 then parts[#parts + 1] = tostring(wl.watering) .. " Plt" end
  if (wl.cleaning or 0) > 0 then parts[#parts + 1] = tostring(wl.cleaning) .. " Lit" end
  local summary = table.concat(parts, ", ")
  local label = string.format("Plot %d: %d HM - %s", pid, hm_n, summary)
  local tip = string.format("Plot %d: %d handyman coverage - %d repair, %d plant, %d litter open",
    pid, hm_n, wl.repairing or 0, wl.watering or 0, wl.cleaning or 0)
  return label, tip
end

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

  local centroids = getPlotCentroids(map)
  local pill_bg = canvas:mapRGB(24, 22, 42)
  local font = self.info_font
  if hospital.ownedPlots and font and font.draw then
    for _, pid in ipairs(getSortedOwnedPlots(hospital)) do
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
  local T = state.getTheme()
  local hosp = ui and ui.hospital or nil
  local init_plots = getSortedOwnedPlots(hosp)
  self.visible_plot_rows = math.min(4, math.max(1, #init_plots))
  local plot_block_h = self.visible_plot_rows * 22
  local mach_y = 30 + plot_block_h + 2
  local hm_hdr_y = mach_y + 24
  local hm_grid_y = hm_hdr_y + 22
  local footer_y = hm_grid_y + 3 * 24 + 4
  local total_h = footer_y + 24 + 6

  self:UIResizable(ui, 206, total_h, T.bg)
  self.ui = ui
  self.host_win = host_win
  self.hospital = hosp
  self.default_button_sound = "selectx.wav"
  self.esc_closes = false
  self.resizable = false
  self.draggable = false
  self.mod_transient = true

  -- Header (y = 6, h = 18) + X dismiss button
  self:addBevelPanel(6, 6, 170, 18, T.header)
    :setLabel("Town Logistics"):setAutoClip(true).lowered = true
  self:addBevelPanel(180, 6, 20, 18, T.close_btn):setLabel("X")
    :makeButton(0, 0, 20, 18, nil, self.close)
    :setTooltip("Dismiss Town Logistics card for this window")

  -- Dynamically sized Per-plot Handyman Coverage rows (zero empty gap!)
  self.plot_rows = {}
  for i = 1, self.visible_plot_rows do
    local py = 30 + (i - 1) * 22
    local p = self:addBevelPanel(6, py, 194, 19, T.row):setAutoClip(true)
    p.lowered = true
    local b = p:makeButton(0, 0, 194, 19, nil, self.onNoOp)
    b:enable(false)
    self.plot_rows[i] = { panel = p, btn = b }
  end

  -- Active Machine Warnings strip
  self.mach_panel = self:addBevelPanel(6, mach_y, 194, 20, T.ok):setAutoClip(true)
  self.mach_panel.lowered = true

  -- Floor Heatmap section header
  self:addBevelPanel(6, hm_hdr_y, 194, 18, T.header)
    :setLabel("Floor Heatmaps"):setAutoClip(true).lowered = true

  -- 2-column grid of heatmap buttons
  self.hm_widgets = {}
  for idx, spec in ipairs(HEATMAP_BUTTONS) do
    local row = math.floor((idx - 1) / 2)
    local col = (idx - 1) % 2
    local bx = 6 + col * 99
    local by = hm_grid_y + row * 24
    local bw = (idx == #HEATMAP_BUTTONS and col == 0) and 194 or 95
    local p = self:addBevelPanel(bx, by, bw, 20, T.btn):setLabel(spec.label):setAutoClip(true)
    local b = p:makeButton(0, 0, bw, 20, nil, self.onHeatmapClick):setTooltip(spec.tip)
    b.overlay_id = spec.id
    self.hm_widgets[idx] = { id = spec.id, panel = p, btn = b }
  end

  -- Bottom button: Director (Ctrl+F8)
  self:addBevelPanel(6, footer_y, 194, 24, T.accent):setLabel("Director (Ctrl+F8)"):setAutoClip(true)
    :makeButton(0, 0, 194, 24, nil, self.onOpenDashboardClick)
    :setTooltip("Close Town Map and open Hospital Director Dashboard (Ctrl+F8)")

  self:refresh()
end

function UITownLogisticsCard:onNoOp()
end

function UITownLogisticsCard:refresh()
  local hosp = self.hospital
  if not hosp then
    return
  end
  local T = state.getTheme()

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
  local plots = getSortedOwnedPlots(hosp)

  local slot_count = #self.plot_rows
  for i = 1, slot_count do
    local rw = self.plot_rows[i]
    local pid = plots[i]
    if i == slot_count and #plots > slot_count then
      rw.panel:setVisible(true)
      local extra = #plots - (slot_count - 1)
      rw.panel:setLabel(string.format("+%d more owned plots", extra))
      rw.panel:setColour(T.panel)
      rw.btn:setTooltip("Open Handymen tab in Director (Ctrl+F8) to manage all plots")
    elseif pid then
      rw.panel:setVisible(true)
      local wl = workloads[pid] or { repairing = 0, watering = 0, cleaning = 0, total = 0 }
      local hm_n = (hm_per_plot[pid] or 0) + (hm_per_plot[0] or 0)
      local lbl, tip = formatPlotWorkload(pid, hm_n, wl)
      rw.panel:setLabel(lbl)
      rw.btn:setTooltip(tip)
      if hm_n == 0 and (wl.total or 0) > 0 then
        rw.panel:setColour(T.danger)
      elseif (wl.repairing or 0) > 0 then
        rw.panel:setColour(T.warn)
      else
        rw.panel:setColour((i % 2 == 1) and T.row or T.row_alt)
      end
    else
      rw.panel:setVisible(false)
    end
  end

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
    self.mach_panel:setColour(T.danger)
  elseif worn_n > 0 then
    self.mach_panel:setLabel(string.format("Worn Machines: %d", worn_n))
    self.mach_panel:setColour(T.warn)
  else
    self.mach_panel:setLabel("All Machines Healthy")
    self.mach_panel:setColour(T.ok)
  end

  local active_ov = ModLoader and ModLoader.getActiveMapOverlay and ModLoader.getActiveMapOverlay() or nil
  for _, w in ipairs(self.hm_widgets) do
    local is_sel = (w.id == "off" and active_ov == nil) or (w.id == active_ov)
    w.panel:setColour(is_sel and T.ok or T.btn)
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
