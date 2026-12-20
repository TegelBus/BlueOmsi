-- plugins/police/main.lua: BlueOmsi's police mod, in the spirit of LSPDFR.
--
-- Go on duty, take calls from the control room at real streets near you, drive there with
-- priority, step out and handle them on foot: statements at an accident, a person to
-- question and search, a driver to check at the window. Stop cars yourself, measure their
-- speed, ask for backup.
--
-- Keys (all can be changed in the plugin's settings; the panel takes clicks as it is):
--   Ctrl+D  on / off duty                Ctrl+P  the control-room panel on / off
--   Ctrl+A  accept the call offered      Ctrl+Y  priority: the traffic makes way
--   Ctrl+S  stop the car ahead           Ctrl+L  laser: speed of the car ahead
--   Ctrl+K  check papers / question      Ctrl+R  let the stopped car go
--   Ctrl+B  backup on / off
--
-- Needs BlueOmsi's engine functions (traffic.pull_over, traffic.release,
-- traffic.set_priority); without them the calls still work, the rest says it cannot.

local props = require("props")
local names = require("names")
local talk = require("talk")

local ui, fmt = omsi.ui, omsi.fmt
local PANEL, HUD = "dispatch", "marker"
local BLUE = "#2F7BFF"
local LIGHT = "#4D90FF"
local RED = "#E04848"
local GREEN = "#2E9E6A"
local GREY = "#7F8EAB"
local function small(text, color) return { type = "text", text = text, size = 12, color = color or GREY } end

local settings = omsi.plugin.settings({
  { key = "callsign", type = "text", label = "Callsign", default = "17-01" },
  { key = "unit", type = "choice", label = "Unit", choices = { "Emergency Response", "Traffic Police", "Community Policing" }, default = "Emergency Response" },
  { key = "auto_duty", type = "bool", label = "Go on duty when the game starts", default = false },
  { key = "rate", type = "number", label = "Calls per hour (average)", default = 6, min = 1, max = 30, step = 1 },
  { key = "min_dist", type = "number", label = "Calls from (m)", default = 400, min = 100, max = 2000, step = 50 },
  { key = "max_dist", type = "number", label = "Calls up to (m)", default = 1600, min = 300, max = 4000, step = 100 },
  { key = "auto_status", type = "bool", label = "Automatic status (en route / on scene)", default = true },
  { key = "markers", type = "bool", label = "Light column over the call", default = true },
  { key = "hud", type = "bool", label = "On-screen marker", default = true },
  { key = "sounds", type = "bool", label = "Radio sounds", default = true },
  { key = "pursuits", type = "bool", label = "Pursuits (drivers who flee)", default = true },
  { key = "other_units", type = "bool", label = "Other units on patrol and on the radio", default = true },
  { key = "need_foot", type = "bool", label = "Papers only on foot at the driver's window", default = true },
  { key = "backup_model", type = "text", label = "Backup vehicle model (part of the file name)", default = "Polizei" },
  { key = "key_panel", type = "text", label = "Key: panel", default = "Ctrl+KeyP" },
  { key = "key_duty", type = "text", label = "Key: duty", default = "Ctrl+KeyD" },
  { key = "key_accept", type = "text", label = "Key: accept call", default = "Ctrl+KeyA" },
  { key = "key_stop", type = "text", label = "Key: stop vehicle", default = "Ctrl+KeyS" },
  { key = "key_laser", type = "text", label = "Key: speed gun", default = "Ctrl+KeyL" },
  { key = "key_release", type = "text", label = "Key: release vehicle", default = "Ctrl+KeyR" },
  { key = "key_check", type = "text", label = "Key: check / talk", default = "Ctrl+KeyK" },
  { key = "key_priority", type = "text", label = "Key: priority (lights and siren)", default = "Ctrl+KeyY" },
  { key = "key_backup", type = "text", label = "Key: backup", default = "Ctrl+KeyB" },
  { key = "key_out", type = "text", label = "Key: order the driver out", default = "Ctrl+KeyO" },
  { key = "key_force", type = "text", label = "Key: force a call (dispatch one now)", default = "Ctrl+KeyN" },
  { key = "key_ped", type = "text", label = "Key: stop the pedestrian in front of you", default = "Ctrl+KeyH" },
}, "Police")

local HAS_STOP = omsi.traffic.pull_over ~= nil
local HAS_PRIORITY = omsi.traffic.set_priority ~= nil
local HAS_GOALS = omsi.traffic.drive_to ~= nil and omsi.traffic.flee ~= nil
local HAS_NAV = omsi.navigator ~= nil and omsi.navigator.set_destination ~= nil

-- The navigator's route to a place (a call, a suspect), or back to nothing.
local nav_target = nil
local function route_to(x, y, name)
  if not HAS_NAV then return end
  if nav_target and nav_target.name == name and math.abs(nav_target.x - x) < 25 and math.abs(nav_target.y - y) < 25 then return end
  nav_target = { x = x, y = y, name = name }
  omsi.navigator.set_destination(x, y, name)
end
local function route_off()
  if not HAS_NAV or not nav_target then return end
  nav_target = nil
  omsi.navigator.clear_destination()
end

-------------------------------------------------------------------------------------------
-- state and career

local S = {
  duty = false,
  status = "Off duty",   -- Beschikbaar, Aanrijdend, Ter plaatse, Bezet, Uit dienst
  shown = true,
  offer = nil,             -- a call offered, not yet taken
  call = nil,              -- the call being handled
  stop = nil,              -- the traffic stop under way
  laser = nil,             -- the last laser reading
  priority = false,        -- the plugin's request for way (Ctrl+Y)
  backup = nil,            -- the backup unit: {id, arrived}
  chase = nil,             -- a car fleeing from a stop: {id, plate, close, far, ...}
  log = {},
  next_call = nil,
  t = 0,
}
local career = omsi.storage.get("career") or {}
for k, v in pairs({ calls = 0, stops = 0, fines = 0, money = 0, arrests = 0, shifts = 0, points = 0 }) do
  if career[k] == nil then career[k] = v end
end
local function save() omsi.storage.set("career", career) end

local RANKS = {
  { 0, "Cadet" }, { 50, "Probationary Officer" }, { 150, "Officer" }, { 350, "Senior Officer" },
  { 700, "Sergeant" }, { 1200, "Inspector" }, { 2000, "Chief Inspector" },
}
local function rank(points)
  local r, nxt = RANKS[1][2], nil
  for i, e in ipairs(RANKS) do
    if points >= e[1] then r = e[2]; nxt = RANKS[i + 1] end
  end
  return r, nxt
end

-- "Ctrl+KeyD" -> "Ctrl+D", "Shift+Digit1" -> "Shift+1"
local function keyname(k)
  return ((k or ""):gsub("Key(%u)", "%1"):gsub("Digit(%d)", "%1"))
end

local function sound(file)
  if settings.sounds and omsi.audio then pcall(omsi.audio.play, file, { volume = 0.8 }) end
end

local function note(text)
  table.insert(S.log, 1, os.date("%H:%M") .. "  " .. text)
  while #S.log > 4 do table.remove(S.log) end
end

local function toast(text, title, color)
  ui.toast(text, { title = title or "Dispatch", icon = "emergency_home", color = color or BLUE, seconds = 7 })
end

local function earn(points, money)
  local before = rank(career.points)
  career.points = career.points + (points or 0)
  career.money = career.money + (money or 0)
  local after = rank(career.points)
  if after ~= before then
    toast("Congratulations! You have been promoted to " .. after .. ".", "Promotion", GREEN)
    sound("dispatch.wav")
    note("Promoted to " .. after)
  end
  save()
end

-------------------------------------------------------------------------------------------
-- where the player is: in a vehicle, or on foot (the walking camera)

local function me()
  -- walking: the walking camera (view "foot") is where the player is, even while the game still
  -- counts the bus as theirs
  local cam = omsi.camera and omsi.camera.get()
  if cam and cam.x and (cam.view == "foot" or cam.view == "ego" or cam.view == "walk" or not omsi.has_vehicle()) then
    return cam.x, cam.y, cam.z, cam.yaw or 0, true
  end
  if omsi.has_vehicle() then
    local x, y, z, h = omsi.position()
    if x then return x, y, z, h, false end
  end
  if cam and cam.x then return cam.x, cam.y, cam.z, cam.yaw or 0, true end
  return nil
end

-- where the player's own vehicle stands: where they last were in it
local my_car = nil
local function note_my_car()
  if omsi.has_vehicle() then
    local cam = omsi.camera and omsi.camera.get()
    if not (cam and cam.view == "foot") then
      local x, y, z, h = omsi.position()
      if x then my_car = { x = x, y = y, z = z, h = h } end
    end
  end
end

local function on_foot()
  local _, _, _, _, foot = me()
  return foot == true
end

local function fmt_dist(d)
  if d >= 1000 then return string.format("%.1f km", d / 1000) end
  return string.format("%d m", math.floor(d / 10 + 0.5) * 10)
end

local function dist(ax, ay, bx, by) return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end

local function dist_to(px, py)
  local x, y = me()
  if not x then return nil end
  return dist(x, y, px, py)
end

-- How far the player is from the body of AI car `car` (0 inside it): its box, as
-- traffic.list gives it, round the box's own middle.
local function dist_to_car(car)
  local x, y = me()
  if not x or not car then return nil end
  local b = car.bounding_box or {}
  local hw, hl = (b.width or 1.8) / 2, (b.length or 4.5) / 2
  local h = math.rad(b.heading or car.heading or 0)
  local fx, fy = math.sin(h), math.cos(h)
  local rx, ry = fy, -fx
  local mx = car.x + rx * (b.cx or 0) + fx * (b.cy or 0)
  local my = car.y + ry * (b.cx or 0) + fy * (b.cy or 0)
  local dx, dy = x - mx, y - my
  local along, side = dx * fx + dy * fy, dx * rx + dy * ry
  local ox = math.max(math.abs(side) - hw, 0)
  local oy = math.max(math.abs(along) - hl, 0)
  return math.sqrt(ox * ox + oy * oy)
end

-- "rechtsvoor, 850 m": the direction of a point from the player, by the clock face.
local function direction(px, py)
  local x, y, _, h = me()
  if not x then return "-", nil end
  local d = dist(x, y, px, py)
  local b = math.deg(math.atan(px - x, py - y))
  local rel = (b - h + 540) % 360 - 180
  local where
  if math.abs(rel) < 20 then where = "straight ahead"
  elseif math.abs(rel) > 150 then where = "behind you"
  elseif rel > 0 then where = (rel < 80) and "ahead right" or "right"
  else where = (rel > -80) and "ahead left" or "left" end
  return where .. ", " .. fmt_dist(d), d
end

-- A random point on a road between min and max metres from the player, with its street name.
local function road_point()
  local x, y = me()
  if not x then return nil end
  local lo, hi = settings.min_dist, math.max(settings.min_dist + 100, settings.max_dist)
  for _ = 1, 40 do
    local a = math.random() * math.pi * 2
    local r = lo + math.random() * (hi - lo)
    local px, py = x + math.sin(a) * r, y + math.cos(a) * r
    local lane = omsi.map.lane(px, py)
    if lane and lane.distance and lane.distance < 6 then
      local name = lane.name
      if not name or name == "" then
        -- (a map whose lanes carry no street names: the nearest stop names the place)
        local best, bd = nil, 400
        for _, st in ipairs(omsi.map.stops() or {}) do
          local dd = dist(px, py, st.x, st.y)
          if st.name and st.name ~= "" and dd < bd then best, bd = st.name, dd end
        end
        name = best and ("near " .. best) or "unknown road"
      end
      return px, py, name, lane.speed_limit
    end
  end
  return nil
end

-------------------------------------------------------------------------------------------
-- priority (lights and siren) and backup

local function set_priority(on)
  if not HAS_PRIORITY then
    toast("This version cannot make traffic give way (traffic.set_priority is missing).", "Priority")
    return
  end
  S.priority = on
  omsi.traffic.set_priority(on)
  sound("beep.wav")
end

local function vehicle_priority()
  local p = omsi.var and omsi.var("TrafficPriority")
  return p ~= nil and p > 0.5
end

local function backup_off(reason)
  local b = S.backup
  if not b then return end
  if HAS_STOP then omsi.traffic.release(b.id) end
  omsi.traffic.remove(b.id)
  props.clear("backup")
  S.backup = nil
  note("Backup cancelled" .. (reason and (" (" .. reason .. ")") or ""))
end

local function backup_toggle()
  if S.backup then backup_off(); toast("Backup is available again.", "Backup"); return end
  local x, y, z, h = me()
  if not x then return end
  -- a unit comes from behind, some 150 m back along the way the player looks
  local bx, by = props.offset(x, y, h, -150, 0)
  local id = omsi.traffic.spawn({ x = bx, y = by, z = z }, { model = settings.backup_model, speed = 45 })
  if not id then
    id = omsi.traffic.spawn({ x = bx, y = by, z = z }, { speed = 45 })
  end
  if not id then
    toast("No unit is available nearby.", "Backup", RED)
    return
  end
  pcall(omsi.set_other_var, id, "TrafficPriority", 1)
  S.backup = { id = id, arrived = false, called = S.t }
  sound("beep.wav")
  toast("Unit " .. string.format("17-%02d", math.random(2, 39)) .. " is on its way to back you up.", "Backup", LIGHT)
  note("Backup requested")
end

local function backup_tick()
  local b = S.backup
  if not b then return end
  local car = omsi.traffic.get(b.id)
  if not car then S.backup = nil; note("Backup out of range"); return end
  local d = dist_to(car.x, car.y)
  -- it drives to the player (again every two seconds: the player moves)
  if not b.arrived and HAS_GOALS and S.t - (b.routed or -10) > 2 then
    local x, y, z = me()
    if x then omsi.traffic.drive_to(b.id, { x = x, y = y, z = z }) end
    b.routed = S.t
  end
  if not b.arrived and d and d < 35 then
    b.arrived = true
    if HAS_GOALS then omsi.traffic.clear_goal(b.id) end
    if HAS_STOP then omsi.traffic.pull_over(b.id) end
    props.blue("backup_l", car.x, car.y, 1.9)
    toast("Backup is on scene.", "Backup", LIGHT)
    sound("beep.wav")
  end
  if b.arrived then
    -- the light follows the car while it pulls up
    props.blue("backup_l", car.x, car.y, 1.9)
  end
  -- a unit that never gets there gives up after five minutes
  if not b.arrived and S.t - b.called > 300 then backup_off("did not arrive") end
end

-------------------------------------------------------------------------------------------
-- service vehicles that drive in (an ambulance, a tow truck)

local services = {}   -- { id, kind, x, y, call, arrived, since, on_arrive }

local SERVICE_MODELS = {
  ambulance = { "Krankenwagen", "RTW", "Ambulance", "Ambulanz", "KTW" },
  tow = { "Abschlepp", "Tow", "Berger", "ADAC", "Pannenhilfe" },
}
local SERVICE_NAMES = { ambulance = "Ambulance", tow = "Tow truck" }

-- Sends a vehicle of `kind` to (x, y): it appears some 400 m away on a road and drives in
-- with priority; `on_arrive(id)` runs when it is there. False when none could be put on the road.
local function send_service(kind, x, y, c, on_arrive)
  local z = omsi.map.ground(x, y) or 0
  local id
  for _ = 1, 12 do
    local a = math.random() * math.pi * 2
    local r = 300 + math.random() * 200
    local sx, sy = x + math.sin(a) * r, y + math.cos(a) * r
    local lane = omsi.map.lane(sx, sy)
    if lane and lane.distance and lane.distance < 8 then
      for _, model in ipairs(SERVICE_MODELS[kind] or {}) do
        id = omsi.traffic.spawn({ x = sx, y = sy, z = z }, { model = model, speed = 30 })
        if id then break end
      end
      -- (no such model on this map: any vehicle, with its lights by the mod)
      if not id then id = omsi.traffic.spawn({ x = sx, y = sy, z = z }, { speed = 30 }) end
      if id then break end
    end
  end
  if not id then return false end
  if HAS_GOALS then omsi.traffic.drive_to(id, { x = x, y = y, z = z }) end
  pcall(omsi.set_other_var, id, "TrafficPriority", 1)
  services[#services + 1] = { id = id, kind = kind, x = x, y = y, call = c, arrived = false, since = S.t, on_arrive = on_arrive }
  toast(SERVICE_NAMES[kind] .. " is on its way.", SERVICE_NAMES[kind], LIGHT)
  return true
end

local function services_tick()
  for i = #services, 1, -1 do
    local sv = services[i]
    local car = omsi.traffic.get(sv.id)
    if not car then
      table.remove(services, i)
    else
      local d = dist(car.x, car.y, sv.x, sv.y)
      if not sv.arrived and (d < 30 or S.t - sv.since > 240) then
        sv.arrived = true
        if HAS_GOALS then omsi.traffic.clear_goal(sv.id) end
        if HAS_STOP then omsi.traffic.pull_over(sv.id) end
        props.blue("svc" .. sv.id, car.x, car.y, 2.0)
        toast(SERVICE_NAMES[sv.kind] .. " is on scene.", SERVICE_NAMES[sv.kind], LIGHT)
        sound("beep.wav")
        if sv.on_arrive then sv.on_arrive(sv.id) end
      elseif sv.arrived then
        props.blue("svc" .. sv.id, car.x, car.y, 2.0)
      end
    end
  end
end

-- A service vehicle leaves (released, then off the road out of sight).
local function service_leave(id)
  for i, sv in ipairs(services) do
    if sv.id == id then
      table.remove(services, i)
      props.clear("svc" .. id)
      if HAS_STOP then omsi.traffic.release(id) end
      omsi.after(25, function() omsi.traffic.remove(id) end)
      return
    end
  end
end

local function services_clear(c)
  for i = #services, 1, -1 do
    if not c or services[i].call == c then service_leave(services[i].id) end
  end
end

-------------------------------------------------------------------------------------------
-- calls

local KINDS = {
  {
    id = "collision", title = "Traffic collision", prio = 1, weight = 3,
    text = "Collision between two vehicles, %s. Possible injuries.",
    stage = function(c) c.cars = { { offset = 0 }, { offset = 7 } }; c.crash = true; c.triangles = true; c.blue = true end,
    statements = 2,
    outcomes = { { id = "report_filed", text = "Official report filed", pay = 60, points = 15 },
                 { id = "appointment", text = "Accident form, settled between parties", pay = 35, points = 12 },
                 { id = "towed", text = "Tow truck called", pay = 45, points = 12, tow = true } },
  },
  {
    id = "breakdown", title = "Broken-down vehicle", prio = 2, weight = 3,
    text = "Vehicle stopped in the carriageway, %s.",
    stage = function(c) c.cars = { { offset = 0 } }; c.triangles = true end,
    outcomes = { { id = "secured", text = "Secured, waiting for roadside assistance", pay = 25, points = 8 },
                 { id = "towed", text = "Tow truck called", pay = 35, points = 10, tow = true } },
  },
  {
    id = "roadworks", title = "Roadworks closure", prio = 3, weight = 1,
    text = "Support requested at roadworks, %s.",
    stage = function(c) c.cars = { { offset = 0 } }; c.pylons = true end,
    stay = 45,
    outcomes = { { id = "done", text = "Closure checked", pay = 30, points = 8 } },
  },
  {
    id = "traffic_check", title = "Traffic check", prio = 3, weight = 2,
    text = "Hold a traffic check on %s. Stop 2 vehicles.",
    goal = { stops = 2 },
    outcomes = { { id = "done", text = "Check completed", pay = 40, points = 12 } },
  },
  {
    id = "speeding", title = "Speeding complaints", prio = 3, weight = 2,
    text = "Residents complain about speeding on %s. Measure 3 vehicles.",
    goal = { lasers = 3 },
    outcomes = { { id = "done", text = "Speed check completed", pay = 40, points = 12 } },
  },
  {
    id = "disturbance", title = "Disturbance", prio = 2, weight = 2,
    text = "Report of noise and an argument, %s.",
    person = { find = { "nothing", "nothing", "nothing", "drugs", "knife" } },
    outcomes = { { id = "warning", text = "Verbal warning given", pay = 25, points = 8 },
                 { id = "ticket", text = "Ticket issued", pay = 35, points = 10, fine = 100 },
                 { id = "arrest_made", text = "Person arrested", pay = 70, points = 15, arrest = true } },
  },
  {
    id = "suspicious", title = "Suspicious situation", prio = 2, weight = 2,
    text = "Person looking into parked cars, %s.",
    person = { find = { "nothing", "nothing", "burglary tools", "drugs", "stolen phone" } },
    outcomes = { { id = "nothing", text = "Nothing found, sent away", pay = 20, points = 6 },
                 { id = "arrest_made", text = "Person arrested", pay = 80, points = 18, arrest = true } },
  },
  {
    id = "shoplifting", title = "Shoplifting", prio = 2, weight = 2,
    text = "Store detective holding a shoplifter, %s.",
    person = { find = { "stolen goods", "stolen goods", "stolen goods", "nothing" } },
    outcomes = { { id = "fined", text = "Fine and store ban", pay = 40, points = 10, fine = 150 },
                 { id = "arrest_made", text = "Person arrested", pay = 70, points = 15, arrest = true } },
  },
  {
    id = "injury", title = "Injury collision", prio = 1, weight = 1,
    text = "Collision with injuries, %s. Ambulance requested.",
    stage = function(c) c.cars = { { offset = 0 }, { offset = 6 } }; c.crash = true; c.triangles = true; c.blue = true; c.ambulance = true end,
    statements = 2,
    outcomes = { { id = "report_filed", text = "Official report filed, injured taken to hospital", pay = 80, points = 20, tow = true } },
  },
  {
    id = "stolen_vehicle", title = "Stolen vehicle (ANPR hit)", prio = 1, weight = 2,
    text = "Number plate camera hit on a stolen vehicle near %s. Find it and stop it.",
    target = true,
    outcomes = { { id = "arrest_made", text = "Driver arrested, vehicle seized", pay = 90, points = 22, arrest = true } },
  },
  {
    id = "missing_person", title = "Missing person", prio = 2, weight = 1,
    text = "An elderly man with dementia has wandered off, last seen %s. Search the area on foot.",
    person = { find = { "nothing" } }, missing = true,
    outcomes = { { id = "found", text = "Missing person found and brought home", pay = 60, points = 18 } },
  },
  {
    id = "road_rage", title = "Road rage", prio = 2, weight = 1,
    text = "Two drivers fighting after a near miss, %s.",
    stage = function(c) c.cars = { { offset = 0 }, { offset = 6 } } end,
    statements = 2,
    outcomes = { { id = "warning", text = "Both drivers warned", pay = 25, points = 8 },
                 { id = "ticket", text = "Ticket for dangerous driving", pay = 35, points = 10, fine = 260 },
                 { id = "arrest_made", text = "Driver arrested for assault", pay = 70, points = 15, arrest = true } },
  },
  {
    id = "burglary", title = "Burglary in progress", prio = 1, weight = 2,
    text = "Neighbour reports someone breaking into a house, %s.",
    person = { find = { "burglary tools", "burglary tools", "stolen jewellery", "nothing" } },
    outcomes = { { id = "nothing_found", text = "False alarm, resident locked out", pay = 20, points = 6 },
                 { id = "arrest_made", text = "Burglar arrested", pay = 90, points = 22, arrest = true } },
  },
  {
    id = "fight", title = "Fight", prio = 1, weight = 2,
    text = "Several people fighting outside a bar, %s. One stays behind when you arrive.",
    person = { find = { "nothing", "nothing", "knife", "drugs" } },
    outcomes = { { id = "warning", text = "Warned and sent home", pay = 25, points = 8 },
                 { id = "ticket", text = "Ticket for public disorder", pay = 35, points = 10, fine = 140 },
                 { id = "arrest_made", text = "Arrested for assault", pay = 80, points = 18, arrest = true } },
  },
  {
    id = "drunk", title = "Drunk person", prio = 2, weight = 2,
    text = "A drunk man is bothering passers-by, %s.",
    person = { find = { "nothing", "nothing", "drugs" } },
    outcomes = { { id = "home", text = "Brought home safely", pay = 30, points = 10 },
                 { id = "ticket", text = "Ticket for public drunkenness", pay = 35, points = 10, fine = 100 },
                 { id = "arrest_made", text = "Arrested and held to sober up", pay = 50, points = 12, arrest = true } },
  },
  {
    id = "abandoned", title = "Abandoned vehicle", prio = 3, weight = 2,
    text = "A car has been standing with its hazards on for hours, %s.",
    stage = function(c) c.cars = { { offset = 0 } } end,
    statements = 1, check_label = "Inspect the vehicle",
    outcomes = { { id = "owner_found", text = "Owner reached, will collect it", pay = 25, points = 8 },
                 { id = "towed", text = "Vehicle towed away", pay = 35, points = 10, tow = true } },
  },
  {
    id = "hit_and_run", title = "Hit and run", prio = 1, weight = 1,
    text = "A cyclist was hit and the driver drove off, %s. Ambulance requested.",
    person = { find = { "nothing" } }, witness = true,
    stage = function(c) c.ambulance = true; c.blue = true end,
    outcomes = { { id = "report_filed", text = "Report filed, description of the car circulated", pay = 70, points = 18 } },
  },
  {
    id = "animal", title = "Animal on the road", prio = 2, weight = 1,
    text = "A deer is standing on the road, %s. Close the lane until it is gone.",
    stage = function(c) c.pylons = true end,
    stay = 30,
    outcomes = { { id = "done", text = "Animal chased off the road", pay = 25, points = 8 } },
  },
  {
    id = "alcohol", title = "DUI checkpoint", prio = 3, weight = 1,
    text = "Set up an alcohol check on %s. Breath-test 3 drivers.",
    goal = { tests = 3 },
    outcomes = { { id = "done", text = "Alcohol check completed", pay = 45, points = 14 } },
  },
}

-- The calls each unit gets (Emergency Response: all of them).
local UNIT_CALLS = {
  ["Traffic Police"] = { collision = true, breakdown = true, roadworks = true, traffic_check = true, speeding = true, injury = true, stolen_vehicle = true, alcohol = true, road_rage = true, abandoned = true, hit_and_run = true, animal = true },
  ["Community Policing"] = { disturbance = true, suspicious = true, shoplifting = true, traffic_check = true, breakdown = true, missing_person = true, burglary = true, drunk = true, fight = true, abandoned = true },
}

local function pick_kind(no_target)
  local only = UNIT_CALLS[settings.unit or ""]
  local list = {}
  for _, k in ipairs(KINDS) do
    if (not only or only[k.id]) and not (no_target and k.target) then list[#list + 1] = k end
  end
  if #list == 0 then list = KINDS end
  local sum = 0
  for _, k in ipairs(list) do sum = sum + k.weight end
  local r = math.random() * sum
  for _, k in ipairs(list) do
    r = r - k.weight
    if r <= 0 then return k end
  end
  return list[1]
end

local call_no = omsi.storage.get("call_no") or 1000

local function schedule_next()
  -- a Poisson process: the wait is drawn from an exponential distribution
  local per_s = settings.rate / 3600
  S.next_call = S.t + math.min(-math.log(1 - math.random()) / per_s, 1800)
end

local function prio_code(k) return (k.prio == 1) and "A1" or ((k.prio == 2) and "A2" or "B") end

local function offer_call(forced)
  local px, py, street, limit = road_point()
  if not px then
    if forced then toast("No road found near you for a call. Drive on a little and try again.", "Dispatch") end
    schedule_next(); return
  end
  local k = forced or pick_kind()
  call_no = call_no + 1
  omsi.storage.set("call_no", call_no)
  local c = {
    no = call_no, kind = k, x = px, y = py, street = street, limit = limit,
    text = string.format(k.text, street), staged = false, arrived = false,
    stops = 0, lasers = 0, stay_left = k.stay, spawned = {}, offered_at = S.t,
    statements = {}, person = nil,
  }
  if k.stage then k.stage(c) end
  if k.target then
    -- a real car of the traffic, somewhere between the distances asked
    local x, y = me()
    local pool = {}
    for _, car in ipairs(omsi.traffic.list(settings.max_dist) or {}) do
      local d = dist(x, y, car.x, car.y)
      if car.kind == "car" and d > math.min(250, settings.min_dist) and not (S.backup and car.id == S.backup.id) then
        pool[#pool + 1] = car
      end
    end
    if #pool == 0 then
      -- (no car to be the stolen one: another kind of call)
      k = pick_kind(true)
      c.kind, c.stay_left = k, k.stay
      c.text = string.format(k.text, street)
      if k.stage then k.stage(c) end
    end
  end
  if k.target then
    local x, y = me()
    local pool = {}
    for _, car in ipairs(omsi.traffic.list(settings.max_dist) or {}) do
      local d = dist(x, y, car.x, car.y)
      if car.kind == "car" and d > math.min(250, settings.min_dist) and not (S.backup and car.id == S.backup.id) then
        pool[#pool + 1] = car
      end
    end
    local car = pool[math.random(#pool)]
    c.target_id, c.target_plate = car.id, names.plate()
    c.x, c.y = car.x, car.y
    c.text = string.format(k.text, street) .. " Plate " .. c.target_plate .. ", " .. (car.name or "car") .. "."
  end
  S.offer = c
  toast(string.format("%s - %s\n%s", prio_code(k), k.title, c.text), "Call " .. c.no, k.prio == 1 and RED or BLUE)
  sound(k.prio == 1 and "a1.wav" or "dispatch.wav")
  note("Call " .. c.no .. ": " .. k.title .. " (" .. street .. ")")
end

-- A call right now (a kind of call, or any for the unit): from the panel or the key.
local function force_call(k)
  if not S.duty then toast("Go on duty first (" .. keyname(settings.key_duty) .. ").", "Dispatch"); return end
  if S.call then toast("Finish or hand back your current call first.", "Dispatch"); return end
  S.offer, S.next_call, S.pick = nil, nil, false
  offer_call(k)
end

local function clear_call(c)
  if not c then return end
  for _, id in ipairs(c.spawned) do
    if HAS_STOP then omsi.traffic.release(id) end
    -- (crashed cars cannot drive on: they go, as do a collision's and a breakdown's)
    if c.crash or c.kind.id == "collision" or c.kind.id == "breakdown" then omsi.traffic.remove(id) end
  end
  props.clear("call" .. c.no)
  -- the people of the call (they stay until taken away: not those led off or walking away)
  local per = c.person
  if per and per.id and not per.gone and not per.leaving and omsi.people and omsi.people.remove then
    omsi.people.remove(per.id)
  end
end

local function accept()
  if not S.offer then return end
  if S.call then clear_call(S.call) end
  S.call, S.offer = S.offer, nil
  S.status = "En route"
  if settings.markers then props.marker("call" .. S.call.no .. "_m", S.call.x, S.call.y) end
  note("Accepted: " .. S.call.kind.title)
  toast("Copy, " .. settings.callsign .. " responding to " .. S.call.street .. "."
    .. (S.call.kind.prio == 1 and ("\nWith priority: " .. keyname(settings.key_priority) .. ".") or ""), "Call " .. S.call.no)
  sound("beep.wav")
end

local function decline()
  if not S.offer then return end
  note("Declined: call " .. S.offer.no)
  S.offer = nil
  schedule_next()
end

local function finish(outcome)
  local c = S.call
  if not c then return end
  career.calls = career.calls + 1
  if outcome.fine then career.fines = career.fines + 1 end
  if outcome.arrest then career.arrests = career.arrests + 1 end
  earn(outcome.points or 10, outcome.pay or 0)
  note(string.format("Closed %d: %s", c.no, outcome.text))
  toast(outcome.text .. ". " .. settings.callsign .. " is available again.", "Call " .. c.no .. " closed", GREEN)
  sound("beep.wav")
  if outcome.tow and #c.spawned > 0 then
    -- a tow truck drives in; half a minute after it is there, the cars are gone
    local ids = c.spawned
    c.spawned = {}
    local function towed()
      omsi.after(30, function()
        for _, id in ipairs(ids) do
          if HAS_STOP then omsi.traffic.release(id) end
          omsi.traffic.remove(id)
        end
      end)
    end
    if not send_service("tow", c.x, c.y, nil, function(tid) towed(); omsi.after(40, function() service_leave(tid) end) end) then
      toast("The tow truck will take the vehicles.", "Towing")
      towed()
    end
  end
  clear_call(c)
  omsi.after(20, function() services_clear(c) end)
  S.call = nil
  S.status = "Available"
  if S.priority then set_priority(false) end
  schedule_next()
end

-- Put a call's cars, people, triangles and lights in the world once the player is near
-- enough for the tiles there to be loaded.
local function stage(c)
  c.staged = true
  local z = omsi.map.ground(c.x, c.y) or 0
  local first
  for k, car in ipairs(c.cars or {}) do
    -- the second car just behind the first, on its road (a collision: the one ran into the other)
    local sx, sy = c.x, c.y + (car.offset or 0)
    if k > 1 and first then
      sx, sy = props.offset(first.x, first.y, first.heading or 0, 0, -(car.offset or 6) + (c.crash and 1.5 or 0))
    end
    local id = omsi.traffic.spawn({ x = sx, y = sy, z = omsi.map.ground(sx, sy) or z }, { speed = 0 })
    if id then
      c.spawned[#c.spawned + 1] = id
      if k == 1 then first = omsi.traffic.get(id) end
      if c.crash and omsi.traffic.wreck then
        -- knocked off the road at an angle, dented, hazards on (the second one later: it is
        -- placed behind the first once that one stands)
        if k == 1 then
          local h = math.rad(first and first.heading or 0)
          local side = math.random() < 0.5 and -1 or 1
          omsi.traffic.wreck(id, { x = math.sin(h) * 2.5 + math.cos(h) * side * 2.0, y = math.cos(h) * 2.5 - math.sin(h) * side * 2.0 },
            side * (35 + math.random() * 40), 35)
        else
          local cid = id
          omsi.after(0.5, function()
            local car2 = omsi.traffic.get(cid)
            local h = math.rad(car2 and car2.heading or 0)
            local side = math.random() < 0.5 and -1 or 1
            omsi.traffic.wreck(cid, { x = math.sin(h) * 1.5 + math.cos(h) * side * 1.2, y = math.cos(h) * 1.5 - math.sin(h) * side * 1.2 },
              -side * (20 + math.random() * 30), 30)
          end)
        end
      elseif HAS_STOP then
        omsi.traffic.pull_over(id)
      end
    end
  end
  if c.ambulance then
    send_service("ambulance", c.x, c.y, c)
  end
  if c.kind.person and omsi.people and omsi.people.spawn then
    -- someone on the walkway beside the road
    local lane = omsi.map.lane(c.x, c.y)
    local px, py = c.x + 4, c.y + 2
    if c.kind.missing then
      local a = math.random() * math.pi * 2
      local r = 40 + math.random() * 80
      px, py = c.x + math.sin(a) * r, c.y + math.cos(a) * r
    end
    local id = omsi.people.spawn({ x = px, y = py, z = z, heading = 0 }, { x = px, y = py, z = z })
    if id then
      local who = names.person()
      c.person = { id = id, who = who, x = px, y = py, identified = false, searched = false,
        find = c.kind.person.find[math.random(#c.kind.person.find)], refuses = not c.kind.missing and math.random() < 0.12 }
    end
    local _ = lane
  end
  omsi.after(4, function()
    if S.call ~= c then return end
    local first = c.spawned[1] and omsi.traffic.get(c.spawned[1])
    local x, y, hd = c.x, c.y, 0
    if first then x, y, hd = first.x, first.y, first.heading end
    local p = "call" .. c.no
    if c.triangles then
      local tx, ty = props.offset(x, y, hd, -30, 0)
      props.triangle(p .. "_t1", tx, ty, hd)
    end
    if c.pylons then
      for i = 1, 6 do
        local qx, qy = props.offset(x, y, hd, -4 - i * 4, 1.2 - i * 0.25)
        props.pylon(p .. "_p" .. i, qx, qy)
      end
    end
    if c.blue then
      local bx, by = props.offset(x, y, hd, 3, -1.5)
      props.blue(p .. "_b1", bx, by, 1.8)
    end
  end)
end

-- The person of a call, where they stand now, and how far from the player.
local function person_near(c)
  local p = c and c.person
  if not p then return nil end
  local info = omsi.people.get and omsi.people.get(p.id)
  if info and info.x then p.x, p.y = info.x, info.y end
  return p, dist_to(p.x, p.y)
end

-- The call's cars the player stands beside on foot (for statements).
local function call_car_near(c)
  if not on_foot() then return nil end
  for i, id in ipairs(c.spawned) do
    local car = omsi.traffic.get(id)
    if car then
      local d = dist_to_car(car)
      if d and d < 3 then return i, car end
    end
  end
  return nil
end

local function call_ready(c)
  if not c.arrived then return false end
  if c.stay_left and c.stay_left > 0 then return false end
  local g = c.kind.goal
  if g and ((g.stops and c.stops < g.stops) or (g.lasers and c.lasers < g.lasers)) then return false end
  if c.kind.statements and #c.spawned > 0 then
    local n = 0
    for _ in pairs(c.statements) do n = n + 1 end
    if n < math.min(c.kind.statements, #c.spawned) then return false end
  end
  if c.person and not c.person.identified and not c.person.gone then return false end
  if c.target_id and not c.caught then return false end
  if g and g.tests and (c.tests or 0) < g.tests then return false end
  return true
end

-------------------------------------------------------------------------------------------
-- traffic stops and the laser

local function stop_car()
  if not omsi.has_vehicle() then toast("Get in your vehicle first.", "Traffic stop"); return end
  if S.chase then toast("Box the suspect in: stay close while it slows down.", "Pursuit"); return end
  if S.stop then toast("You have already stopped a vehicle. " .. keyname(settings.key_release) .. " lets it go.", "Traffic stop"); return end
  local car = omsi.traffic.ahead(45)
  if not car then toast("No vehicle ahead of you (within 45 m).", "Traffic stop"); return end
  if car.kind == "bus" or car.kind == "timetable_bus" or car.kind == "tram" then
    toast("You can't just stop a service bus or tram.", "Traffic stop"); return
  end
  if S.backup and car.id == S.backup.id then toast("That is your own backup.", "Traffic stop"); return end
  if not HAS_STOP then
    toast("This version cannot stop cars (traffic.pull_over is missing).", "Traffic stop"); return
  end
  if not omsi.traffic.pull_over(car.id) then
    toast("This vehicle cannot stop.", "Traffic stop"); return
  end
  S.stop = {
    id = car.id, plate = names.plate(), driver = names.person(), model = car.name or "car",
    speed = car.speed, plate_checked = nil, checked = nil, fined = 0, at = S.t,
  }
  -- now and then the driver does not stop: a pursuit (a stolen car more often than not)
  local flees = S.call and S.call.target_id == car.id and 0.6 or 0.07
  if settings.pursuits and HAS_GOALS and not S.chase and math.random() < flees then
    S.chase = { id = car.id, plate = S.call and S.call.target_id == car.id and S.call.target_plate or S.stop.plate,
      model = S.stop.model, driver = S.stop.driver, since = S.t, close = 0, far = 0 }
    S.stop = nil
    omsi.traffic.flee(car.id, (function() local x, y, z = me(); return { x = x, y = y, z = z } end)())
    S.status = "Pursuit"
    if not S.priority then set_priority(true) end
    toast("The vehicle " .. S.chase.plate .. " is not stopping! Pursuit started.", "Pursuit", RED)
    if S.shift then S.shift.pursuits = (S.shift.pursuits or 0) + 1 end
    sound("a1.wav")
    note("Pursuit: " .. S.chase.plate)
    return
  end
  if S.laser and S.laser.id == car.id then S.stop.measured = S.laser end
  local c = S.call
  if c and c.target_id == car.id then
    c.caught, c.arrived = true, true
    S.stop.plate = c.target_plate
    S.stop.plate_checked = { inspection = true, insured = false, stolen = true, owner = names.person().name }
    props.clear("call" .. c.no .. "_m")
    toast("You stopped the stolen vehicle " .. c.target_plate .. ". Arrest the driver.", "Call " .. c.no, RED)
  end
  S.status = "Busy"
  note("Traffic stop " .. S.stop.plate)
  toast("Follow me! " .. S.stop.plate .. " (" .. S.stop.model .. ") is pulling over.", "Traffic stop", LIGHT)
  sound("beep.wav")
end

-- The pursuit: the fleeing car is told every second where the player is. It gives up when
-- the player keeps close to it while it is slow (boxed in, stuck), and gets away when the
-- player stays far behind for long.
local function chase_tick()
  local ch = S.chase
  if not ch then return end
  local car = omsi.traffic.get(ch.id)
  if not car then
    S.chase = nil
    toast("The vehicle " .. ch.plate .. " got away.", "Pursuit")
    note("Pursuit lost: " .. ch.plate)
    if S.priority then set_priority(false) end
    S.status = S.call and "En route" or "Available"
    return
  end
  local x, y, z = me()
  if x then omsi.traffic.flee(ch.id, { x = x, y = y, z = z }) end
  local d = dist_to_car(car) or 999
  if d < 12 and (car.speed or 0) < 12 then ch.close = ch.close + 1 else ch.close = math.max(0, ch.close - 0.5) end
  if d > 500 then ch.far = ch.far + 1 else ch.far = 0 end
  if ch.close >= 4 then
    -- boxed in: the driver gives up
    omsi.traffic.clear_goal(ch.id)
    omsi.traffic.pull_over(ch.id)
    S.chase = nil
    S.stop = { id = ch.id, plate = ch.plate, driver = ch.driver, model = ch.model, speed = car.speed,
      plate_checked = nil, checked = nil, fined = 0, at = S.t, fled = true }
    local c = S.call
    if c and c.target_id == ch.id then
      c.caught, c.arrived = true, true
      S.stop.plate_checked = { inspection = true, insured = false, stolen = true, owner = names.person().name }
      props.clear("call" .. c.no .. "_m")
    end
    if S.priority then set_priority(false) end
    S.status = "Busy"
    earn(5, 0)
    toast("The driver of " .. ch.plate .. " gives up. Arrest them.", "Pursuit", GREEN)
    sound("beep.wav")
    note("Pursuit ended: " .. ch.plate)
  elseif ch.far >= 25 then
    omsi.traffic.clear_goal(ch.id)
    S.chase = nil
    toast("You lost sight of " .. ch.plate .. ". Pursuit called off.", "Pursuit")
    note("Pursuit lost: " .. ch.plate)
    if S.priority then set_priority(false) end
    S.status = S.call and "En route" or "Available"
  end
end

local function release_car(reason)
  local st = S.stop
  if not st then return end
  if st.out and reason ~= "arrested" then
    -- back in the car first, then it drives off
    local pid, id, door = st.out, st.id, st.out_door
    st.out = nil
    escort(pid, door.x, door.y, door.z, function()
      if omsi.people.remove then omsi.people.remove(pid) end
      if HAS_STOP then omsi.traffic.release(id) end
    end)
  elseif HAS_STOP then omsi.traffic.release(st.id) end
  career.stops = career.stops + 1
  earn(3, 0)
  note("Released: " .. st.plate .. (reason and (" - " .. reason) or ""))
  S.stop, S.ask, S.book = nil, false, false
  if S.call and S.call.kind.goal and S.call.kind.goal.stops then
    S.call.stops = S.call.stops + 1
  end
  S.status = S.call and (S.call.arrived and "On scene" or "En route") or (S.duty and "Available" or "Off duty")
end

-- Whether the player stands on foot beside the stopped car (at its window).
-- People led somewhere: { pid, x, y, since, done }
local escorts = {}
local function escort(pid, x, y, z, done)
  if not (omsi.people and omsi.people.walk_to) then
    if done then done(pid) end
    return
  end
  omsi.people.walk_to(pid, { x = x, y = y, z = z or omsi.map.ground(x, y) or 0 })
  escorts[#escorts + 1] = { pid = pid, x = x, y = y, since = S.t, done = done }
end
local function escorts_tick()
  for i = #escorts, 1, -1 do
    local e = escorts[i]
    local p = omsi.people.get and omsi.people.get(e.pid)
    local there = not p or not p.x or dist(p.x, p.y, e.x, e.y) < 1.6
    if there or S.t - e.since > 45 then
      table.remove(escorts, i)
      if e.done then e.done(e.pid) end
    end
  end
end

-- Into the back of the player's car: the person walks to it and is gone (taken to the station).
-- The police station a prisoner is taken to: a place on a road some way off, the same one
-- for the whole shift.
local function station()
  if S.station then return S.station end
  local x, y = me()
  if not x then return nil end
  for _ = 1, 60 do
    local a = math.random() * math.pi * 2
    local r = 600 + math.random() * 900
    local px, py = x + math.sin(a) * r, y + math.cos(a) * r
    local lane = omsi.map.lane(px, py)
    if lane and lane.distance and lane.distance < 6 then
      local name = (lane.name and lane.name ~= "") and lane.name or nil
      if not name then
        local best, bd = nil, 500
        for _, st in ipairs(omsi.map.stops() or {}) do
          local dd = dist(px, py, st.x, st.y)
          if st.name and st.name ~= "" and dd < bd then best, bd = st.name, dd end
        end
        name = best
      end
      S.station = { x = px, y = py, name = "Police station" .. (name and (", " .. name) or "") }
      return S.station
    end
  end
  return nil
end

local function into_my_car(pid, name)
  local function gone()
    if pid and omsi.people and omsi.people.remove then omsi.people.remove(pid) end
    sound("beep.wav")
    local st = station()
    if st then
      S.prisoners = S.prisoners or {}
      S.prisoners[#S.prisoners + 1] = name or "the suspect"
      if settings.markers then props.marker("station", st.x, st.y, { 0.2, 0.45, 1.0, 0.35 }) end
      toast((name or "The suspect") .. " is handcuffed and in the back of your car.\nTake them to the " .. st.name .. ".", "Arrest", LIGHT)
    else
      toast((name or "The suspect") .. " is handcuffed and taken away by a transport van.", "Arrest", LIGHT)
    end
  end
  if my_car and pid then
    local rx, ry = props.offset(my_car.x, my_car.y, my_car.h or 0, -0.6, 1.6)
    escort(pid, rx, ry, my_car.z, gone)
  else
    gone()
  end
end

-- The driver of the stopped car steps out on the kerb side and stands behind the car.

-------------------------------------------------------------------------------------------
-- A pedestrian stopped on foot: they stand where they are (held) until let go or arrested.

local function ped_release(reason)
  local pd = S.ped
  if not pd then return end
  S.ped, S.ask = nil, false
  if pd.gone then return end
  -- on their way: some steps on, then out of the story
  local p = omsi.people.get and omsi.people.get(pd.id)
  local x, y = (p and p.x) or pd.x, (p and p.y) or pd.y
  local mx, my = me()
  local a = mx and math.atan(x - mx, y - my) or math.random() * math.pi * 2
  escort(pd.id, x + math.sin(a) * 35, y + math.cos(a) * 35, nil,
    function(pid) if omsi.people.remove then omsi.people.remove(pid) end end)
  if reason then note("Pedestrian let go: " .. reason) end
end

local function stop_ped()
  if not S.duty then toast("Go on duty first (" .. keyname(settings.key_duty) .. ").", "Pedestrian"); return end
  if S.ped then toast("You are already speaking to someone. Let them go first.", "Pedestrian"); return end
  if not on_foot() then toast("Get out of the car first (Ctrl+Shift+G).", "Pedestrian"); return end
  if not (omsi.people and omsi.people.list and omsi.people.walk_to) then
    toast("This version cannot stop pedestrians.", "Pedestrian"); return
  end
  local x, y = me()
  local busy = {}
  if S.call and S.call.person and S.call.person.id then busy[S.call.person.id] = true end
  if S.stop and S.stop.out then busy[S.stop.out] = true end
  local best, bd
  for _, p in ipairs(omsi.people.list() or {}) do
    local free = p.state == "strolling" or p.state == "idle" or p.state == "standing" or p.state == "leaving"
    if free and not p.aboard and p.x and not busy[p.id] then
      local d = dist(x, y, p.x, p.y)
      if d < 7 and (not bd or d < bd) then best, bd = p, d end
    end
  end
  if not best then toast("Nobody close enough. Walk up to a pedestrian (within a few metres).", "Pedestrian"); return end
  if not omsi.people.walk_to(best.id, { x = best.x, y = best.y, z = best.z or omsi.map.ground(best.x, best.y) or 0 }) then
    toast("They walk on: this person cannot be stopped.", "Pedestrian"); return
  end
  local who = names.person()
  S.ped = { id = best.id, x = best.x, y = best.y, who = who, truth = talk.pedestrian(), identified = false, searched = false, talk = {} }
  S.ask = false
  sound("beep.wav")
  toast("\"Police. Stop there, please.\"", "Pedestrian", LIGHT)
  note("Pedestrian stopped")
end

local function ped_action(what)
  local pd = S.ped
  if not pd then return end
  local t = pd.truth
  if what == "id" then
    pd.identified = true
    if t.no_id then
      toast("No ID on them. They give their name: " .. pd.who.name .. ".", "Pedestrian")
    elseif t.wanted then
      toast(pd.who.name .. " (" .. pd.who.born .. ", " .. pd.who.place .. ")\nWANTED: outstanding arrest warrant.", "Records check", RED)
      sound("a1.wav")
    else
      toast(pd.who.name .. " (" .. pd.who.born .. ", " .. pd.who.place .. ")\nNo records.", "Records check", GREEN)
    end
  elseif what == "search" then
    pd.searched = true
    if t.find == "nothing" then
      toast("Nothing found.", "Search", GREEN)
    else
      toast("You find a " .. t.find .. ".", "Search", RED)
    end
  elseif what == "arrest" then
    pd.gone = true
    career.arrests = career.arrests + 1
    local good = t.wanted or (pd.searched and t.find ~= "nothing")
    earn(good and 25 or 5, 0)
    if not good then toast("No grounds for an arrest were found: a complaint may follow.", "Arrest", RED) end
    note("Pedestrian arrested: " .. pd.who.name)
    into_my_car(pd.id, pd.who.name)
    S.ped, S.ask = nil, false
  elseif what == "go" then
    if t.wanted and pd.identified then toast("You let a wanted person go.", "Pedestrian", RED) end
    earn((pd.identified or pd.searched) and 3 or 1, 0)
    ped_release("checked")
  end
end

local function order_out()
  local st = S.stop
  if not st or st.out then return end
  if not (omsi.people and omsi.people.spawn) then toast("This version cannot let drivers out.", "Traffic stop"); return end
  local car = omsi.traffic.get(st.id)
  if not car then return end
  local d = dist_to_car(car)
  if not on_foot() or not d or d > 8 then
    toast("Get out and walk up to the vehicle first.", "Traffic stop"); return
  end
  local h = car.heading or 0
  -- (the driver's door is on the left; they walk round to the kerb behind the car)
  local dx, dy = props.offset(car.x, car.y, h, 0.6, -1.3)
  local tx, ty = props.offset(car.x, car.y, h, -3.6, 1.6)
  local z = omsi.map.ground(dx, dy) or car.z or 0
  local pid = omsi.people.spawn({ x = dx, y = dy, z = z, heading = h - 90 }, { x = tx, y = ty, z = z })
  if not pid then toast("The driver stays in the car (no people on this map right now).", "Traffic stop"); return end
  st.out = pid
  st.out_door = { x = dx, y = dy, z = z }
  sound("beep.wav")
  toast("\"Step out of the vehicle, please.\" " .. st.driver.name .. " gets out.", "Traffic stop", LIGHT)
end

local function at_window()
  local st = S.stop
  if not st then return false end
  if not settings.need_foot then return true end
  if not on_foot() then return false end
  local car = omsi.traffic.get(st.id)
  local d = dist_to_car(car)
  if st.out then
    -- (the driver stands outside: talk to them where they are)
    local p = omsi.people.get and omsi.people.get(st.out)
    if p and p.x then d = math.min(d or 99, math.max(0, (dist_to(p.x, p.y) or 99) - 1.0)) end
  end
  st.foot_dist = d
  return d ~= nil and d < 2.5
end

-- What is really going on with a stopped driver, drawn once (talk, checks and the search agree).
local FINDS = { "nothing", "nothing", "nothing", "nothing", "drugs", "knife", "stolen phone" }
local function stop_truth(st)
  st.checked_base = st.checked_base or names.check()
  st.hidden_find = st.hidden_find or FINDS[math.random(#FINDS)]
  local over = st.measured and (st.measured.corrected - st.measured.limit) or nil
  return talk.truth(st, { drank = st.checked_base.alcohol, stolen = (st.plate_checked and st.plate_checked.stolen) or st.fled or false,
    find = st.hidden_find, wanted = st.checked_base.wanted, over = over })
end

local function check_plate()
  local st = S.stop
  if not st or st.plate_checked then return end
  local r = st.checked_base or names.check()
  st.plate_checked = { inspection = r.inspection, insured = r.insured, stolen = math.random() < 0.02,
    owner = (math.random() < 0.8) and st.driver.name or names.person().name }
  st.checked_base = r
  sound("beep.wav")
end

local function check_driver()
  local st = S.stop
  if not st or st.checked then return end
  if not at_window() then
    toast("Walk to the driver: get out and stand at the door.", "Traffic stop"); return
  end
  local r = st.checked_base or names.check()
  if st.plate_checked then r.inspection, r.insured = st.plate_checked.inspection, st.plate_checked.insured end
  -- at a DUI checkpoint one in eight has had a drink
  if S.call and S.call.kind.goal and S.call.kind.goal.tests then
    S.call.tests = (S.call.tests or 0) + 1
    if r.alcohol == 0 and math.random() < 0.125 then r.alcohol = math.random(25, 120) / 100 end
  end
  st.checked = r
end

local function fine(amount, text)
  local st = S.stop
  if not st then return end
  st.fined = st.fined + amount
  career.fines = career.fines + 1
  earn(2, 15)
  note(string.format("Ticket %s: %s %s", st.plate, text, fmt.money(amount, "EUR")))
  toast(text .. ": " .. fmt.money(amount, "EUR"), "Ticket " .. st.plate, LIGHT)
end

local function laser()
  if not omsi.has_vehicle() and not on_foot() then return end
  local car = omsi.traffic.ahead(250)
  if not car then toast("No vehicle in sight.", "Speed gun"); return end
  local lane = omsi.map.lane(car.x, car.y)
  local limit = lane and lane.speed_limit or 50
  local v = math.floor((car.speed or 0) + 0.5)
  -- the measuring tolerance deducted in Germany: 3 km/h up to 100, else 3 %
  local corrected = (v <= 100) and (v - 3) or math.floor(v * 0.97)
  S.laser = { id = car.id, speed = v, corrected = corrected, limit = limit, distance = car.distance }
  local over = corrected - limit
  toast(string.format("%d km/h measured (%d after tolerance), limit %d", v, corrected, limit), "Speed gun", over > 0 and RED or GREEN)
  if S.call and S.call.kind.goal and S.call.kind.goal.lasers then
    S.call.lasers = S.call.lasers + 1
  end
end

-- One key for "check": the driver at the window, a person to question, a statement.
local function act()
  if S.stop then
    if not S.stop.plate_checked then check_plate(); return end
    check_driver(); return
  end
  local c = S.call
  if c and c.arrived then
    local p, d = person_near(c)
    if p and d and d < 4 and on_foot() and not p.identified then
      p.identified = true; sound("beep.wav"); return
    end
    local i = call_car_near(c)
    if i and not c.statements[i] then
      c.statements[i] = names.person().name; sound("beep.wav"); return
    end
  end
end

-------------------------------------------------------------------------------------------
-- the shift report

local REPORT = "report"
local function shift_report(sh)
  local mins = math.floor((S.t - sh.t) / 60 + 0.5)
  local function diff(k) return (career[k] or 0) - (sh.career[k] or 0) end
  local rows = {
    { "Duration", string.format("%d h %02d min", mins // 60, mins % 60) },
    { "Calls handled", tostring(diff("calls")) },
    { "Traffic stops", tostring(diff("stops")) },
    { "Tickets", tostring(diff("fines")) },
    { "Arrests", tostring(diff("arrests")) },
    { "Pursuits", tostring(sh.pursuits or 0) },
    { "Points", "+" .. tostring(diff("points")) },
    { "Pay", fmt.money(diff("money"), "EUR") },
  }
  local r = rank(career.points)
  local grade = diff("points") >= 60 and "Outstanding shift" or diff("points") >= 25 and "Solid shift" or "Quiet shift"
  ui.set(REPORT, {
    anchor = "center", width = 420, accent = BLUE, background = "#05080FF2", grab = true, children = {
      { type = "row", children = {
        { type = "icon", name = "shield", color = LIGHT, size = 26 },
        { type = "text", text = "SHIFT REPORT  ·  " .. settings.callsign, weight = "bold", size = 18, grow = true },
      } },
      small((settings.unit or "Emergency Response") .. "  ·  " .. r),
      { type = "divider" },
      { type = "table", columns = { "", "" }, rows = rows, widths = { 0.6, 0.4 }, aligns = { "left", "right" }, size = 14 },
      { type = "box", color = GREEN, children = { { type = "text", text = grade .. ". Thank you for your service.", weight = "bold" } } },
      { type = "button", id = "report_close", text = "Close report", icon = "check" },
    },
  })
end

-------------------------------------------------------------------------------------------
-- other units: patrol cars about town and their radio traffic

local RADIO_LINES = {
  "on scene, minor collision, no injuries", "traffic stop completed, driver warned",
  "available again", "en route to a noise complaint", "speed check finished, two tickets",
  "returning to the station", "requesting a tow truck", "suspect detained, transporting",
  "patrolling the town centre", "one in custody, back in twenty",
}
local patrols = {}
local next_radio = 60

local function units_tick()
  if not settings.other_units or not S.duty then return end
  -- the radio
  if S.t > next_radio then
    next_radio = S.t + 70 + math.random() * 110
    local who = string.format("17-%02d", math.random(2, 39))
    if who ~= settings.callsign then
      toast(RADIO_LINES[math.random(#RADIO_LINES)], "Radio  ·  " .. who, "#1C2B4B")
    end
  end
  -- up to two patrol cars near the player
  local x, y, z = me()
  if not x then return end
  for i = #patrols, 1, -1 do
    local car = omsi.traffic.get(patrols[i])
    if not car or dist(x, y, car.x, car.y) > 1500 then
      if car then omsi.traffic.remove(patrols[i]) end
      table.remove(patrols, i)
    end
  end
  if #patrols < 2 and math.random() < 0.02 then
    local a = math.random() * math.pi * 2
    local r = 250 + math.random() * 250
    local id = omsi.traffic.spawn({ x = x + math.sin(a) * r, y = y + math.cos(a) * r, z = z }, { model = settings.backup_model, speed = 40 })
    if id then patrols[#patrols + 1] = id end
  end
end

-------------------------------------------------------------------------------------------
-- duty

local function set_duty(on)
  S.duty = on
  if on then
    S.status = "Available"
    S.shift = { t = S.t, career = { calls = career.calls, stops = career.stops, fines = career.fines,
      arrests = career.arrests, points = career.points, money = career.money }, pursuits = 0 }
    ui.remove(REPORT)
    career.shifts = career.shifts + 1
    save()
    schedule_next()
    toast(settings.callsign .. " (" .. (settings.unit or "Emergency Response") .. ") is on duty as " .. rank(career.points) .. ". Have a good shift!", "Dispatch")
    sound("dispatch.wav")
    note("On duty")
  else
    if S.call then clear_call(S.call); S.call = nil end
    if S.stop then release_car("end of shift") end
    if S.backup then backup_off("end of shift") end
    if S.chase then omsi.traffic.clear_goal(S.chase.id); S.chase = nil end
    if S.priority then set_priority(false) end
    if S.ped then ped_release("off duty") end
    if S.prisoners and #S.prisoners > 0 then
      note("Prisoners handed to a transport van: " .. #S.prisoners)
      S.prisoners = nil
    end
    props.clear("station")
    S.station = nil
    S.offer = nil
    route_off()
    S.status = "Off duty"
    S.next_call = nil
    toast(settings.callsign .. " is off duty.", "Dispatch")
    for _, id in ipairs(patrols) do omsi.traffic.remove(id) end
    patrols = {}
    if S.shift then shift_report(S.shift); S.shift = nil end
    note("Off duty")
  end
end

-------------------------------------------------------------------------------------------
-- the panel

local STATUS_COLOR = { ["Available"] = GREEN, ["En route"] = RED, ["On scene"] = LIGHT,
  ["Busy"] = LIGHT, ["Off duty"] = "#3A4660", ["Pursuit"] = RED }

local function btn(id, text, icon, color, key)
  return { type = "button", id = id, text = key and (text .. "  (" .. keyname(key) .. ")") or text, icon = icon, color = color }
end


local function panel()
  if not S.shown then ui.remove(PANEL); return end
  local kids = {}
  local function add(e) kids[#kids + 1] = e end
  local r, nxt = rank(career.points)

  add({ type = "row", children = {
    { type = "icon", name = "emergency_home", color = LIGHT },
    { type = "text", text = "Dispatch  ·  " .. settings.callsign, weight = "bold", grow = true },
    { type = "badge", text = S.status, color = STATUS_COLOR[S.status] or BLUE, text_color = "#FFFFFF" },
  } })
  add(small(r .. (nxt and string.format("  ·  %d / %d points", career.points, nxt[1]) or string.format("  ·  %d points", career.points))))
  if nxt then add({ type = "bar", value = career.points / nxt[1], color = BLUE, height = 4 }) end

  if not S.duty then
    add({ type = "text", text = "You are off duty.", size = 13 })
    add(btn("duty", "Go on duty", "badge", BLUE, settings.key_duty))
  else
    local pri = S.priority and "on" or (vehicle_priority() and "on (vehicle)" or "off")
    add({ type = "row", children = {
      { type = "badge", text = "Priority: " .. pri, color = (S.priority or vehicle_priority()) and RED or "#1C2B4B", text_color = "#FFFFFF" },
      { type = "badge", text = on_foot() and "On foot" or "In vehicle", color = "#1C2B4B", text_color = "#FFFFFF" },
      { type = "badge", text = S.backup and (S.backup.arrived and "Backup on scene" or "Backup en route") or "No backup",
        color = S.backup and LIGHT or "#1C2B4B", text_color = "#FFFFFF" },
    } })

    if S.offer then
      local o = S.offer
      add({ type = "box", color = o.kind.prio == 1 and RED or BLUE, children = {
        { type = "text", text = prio_code(o.kind) .. "  ·  call " .. o.no .. ": " .. o.kind.title, weight = "bold" },
        { type = "text", text = o.text, size = 13 },
        small((direction(o.x, o.y))),
      } })
      add({ type = "row", children = {
        { type = "button", id = "accept", text = "Accept (" .. keyname(settings.key_accept) .. ")", icon = "check", grow = true, color = GREEN },
        { type = "button", id = "decline", text = "Decline", icon = "close", grow = true },
      } })
    end

    if S.call then
      local c = S.call
      local lines = {
        { type = "text", text = prio_code(c.kind) .. "  ·  call " .. c.no .. ": " .. c.kind.title, weight = "bold" },
        { type = "text", text = c.text, size = 13 },
        small(c.arrived and "On scene" or (direction(c.x, c.y))),
      }
      local g = c.kind.goal
      if g and g.stops then lines[#lines + 1] = small(string.format("Traffic stops: %d / %d", c.stops, g.stops), "#FFFFFF") end
      if g and g.lasers then lines[#lines + 1] = small(string.format("Measurements: %d / %d", c.lasers, g.lasers), "#FFFFFF") end
      if g and g.tests then lines[#lines + 1] = small(string.format("Breath tests: %d / %d", c.tests or 0, g.tests), "#FFFFFF") end
      if c.target_id and not c.caught then lines[#lines + 1] = small("Follow the marker and stop the vehicle (" .. keyname(settings.key_stop) .. ").", "#FFFFFF") end
      if c.arrived and c.stay_left and c.stay_left > 0 then
        lines[#lines + 1] = small(string.format("Working on scene... %d s", math.ceil(c.stay_left)), "#FFFFFF")
      end
      if c.arrived and c.kind.statements and #c.spawned > 0 then
        local n = 0
        for _ in pairs(c.statements) do n = n + 1 end
        lines[#lines + 1] = small(string.format((c.kind.check_label and "Checked: %d / %d  -  walk to the vehicle" or "Statements: %d / %d  -  walk to the vehicles involved"),
          n, math.min(c.kind.statements, #c.spawned)), "#FFFFFF")
      end
      add({ type = "box", color = LIGHT, children = lines })

      -- the person of the call
      local p, pd = person_near(c)
      if c.arrived and p and not p.gone then
        local rows = {}
        if p.identified then
          if p.refuses and not p.searched then
            rows[#rows + 1] = { type = "text", text = "Refuses to show ID", size = 13, color = RED }
          else
            rows[#rows + 1] = { type = "text", text = p.who.name .. ", born " .. p.who.born .. ", " .. p.who.place, size = 13 }
          end
          if p.searched then
            rows[#rows + 1] = { type = "text", text = "Search: " .. (p.find == "nothing" and "nothing found" or (p.find .. " found")),
              size = 13, color = p.find == "nothing" and "#FFFFFF" or RED }
          end
        else
          if c.kind.witness then
            rows[#rows + 1] = small(pd and pd < 4 and on_foot() and "A witness. Take their statement." or "A witness is waiting at the scene. Walk over to them.")
          elseif c.kind.missing then
            rows[#rows + 1] = small(pd and pd < 4 and on_foot() and "That is him. Talk to him." or
              (pd and pd < 40 and "Someone fitting the description is close by." or "Search the area on foot (some 150 m round the marker)."))
          else
            rows[#rows + 1] = small(pd and pd < 4 and on_foot() and "Talk to the person." or
              ("Someone is waiting at the call" .. (pd and (", " .. fmt_dist(pd)) or "") .. ". Walk over to them."))
          end
        end
        if p.talk then
          for i = math.max(1, #p.talk - 3), #p.talk do
            local e = p.talk[i]
            local lie = e.claim == "clean" and p.searched and p.find ~= "nothing"
            rows[#rows + 1] = { type = "text", text = "\"" .. e.a .. "\"" .. (lie and "  - a lie!" or ""), size = 12,
              color = lie and RED or "#D8E2F5" }
          end
        end
        add({ type = "box", color = BLUE, children = rows })
        if pd and pd < 4 and on_foot() then
          if not p.identified then add(btn("p_id", "Talk and ask for ID", "badge", nil, settings.key_check)) end
          if p.identified and not p.searched and not c.kind.missing and not c.kind.witness then add(btn("p_search", "Search", "back_hand")) end
          add({ type = "button", id = "pask", text = S.ask and "Close questions" or "Ask a question", icon = "forum" })
          if S.ask then
            for _, q in ipairs(talk.PERSON_QUESTIONS) do
              if not (p.asked and p.asked[q.id]) then add({ type = "button", id = "pq_" .. q.id, text = q.text }) end
            end
          end
        end
      end
      local here_car = c.arrived and call_car_near(c)
      if here_car and not c.statements[here_car] then add(btn("statement", c.kind.check_label or "Take statement", "edit", nil, settings.key_check)) end

      if call_ready(c) then
        for i, o in ipairs(c.kind.outcomes) do
          local ok = true
          if o.arrest and c.person and not (c.person.refuses or (c.person.searched and c.person.find ~= "nothing")) then ok = false end
          if c.kind.missing and o.id ~= "found" then ok = false end
          if ok then add(btn("out" .. i, o.text, "check_circle")) end
        end
      end
      if c.arrived then
        add({ type = "row", children = {
          { type = "button", id = "req_amb", text = c.amb_sent and "Ambulance sent" or "Request ambulance", icon = "emergency_home", grow = true },
          { type = "button", id = "req_tow", text = c.tow_sent and "Tow truck sent" or "Request tow truck", icon = "directions_car", grow = true },
        } })
      end
      add({ type = "button", id = "drop", text = "Hand back call", icon = "arrow_back" })
    end

    if S.chase then
      local ch = S.chase
      local car = omsi.traffic.get(ch.id)
      local d = car and dist_to_car(car)
      add({ type = "box", color = RED, children = {
        { type = "text", text = "PURSUIT  ·  " .. ch.plate, weight = "bold", color = RED },
        small(ch.model .. (car and string.format("  ·  %d km/h", math.floor((car.speed or 0) + 0.5)) or "")),
        small(d and ("Distance " .. fmt_dist(d) .. ". Stay close while it slows down to box it in.") or "Out of sight", "#FFFFFF"),
        { type = "bar", value = math.min(1, ch.close / 4), color = GREEN, height = 4 },
      } })
    end
    if S.stop then
      local st = S.stop
      local rows = {
        { type = "text", text = "Traffic stop " .. st.plate, weight = "bold" },
        small(st.model),
      }
      local state = omsi.traffic.stop_state and omsi.traffic.stop_state(st.id)
      if state and not state.standing then rows[#rows + 1] = small("Vehicle is pulling over...") end
      if st.measured then
        rows[#rows + 1] = { type = "text", text = string.format("Measured: %d km/h (corrected %d, limit %d)", st.measured.speed, st.measured.corrected, st.measured.limit), size = 13 }
      end
      if st.plate_checked then
        local k = st.plate_checked
        rows[#rows + 1] = { type = "text", text = "Plate: registered to " .. k.owner .. "  ·  TÜV " .. (k.inspection and "valid" or "EXPIRED")
          .. "  ·  insurance " .. (k.insured and "insured" or "UNINSURED"), size = 13, color = (k.inspection and k.insured) and "#FFFFFF" or RED }
        if k.stolen then rows[#rows + 1] = { type = "text", text = "FLAGGED: vehicle reported stolen!", size = 13, color = RED, weight = "bold" } end
      end
      if st.checked then
        local k = st.checked
        rows[#rows + 1] = { type = "text", text = "Driver " .. st.driver.name .. " (" .. st.driver.born .. ")  ·  licence " .. k.licence, size = 13,
          color = k.licence == "valid" and "#FFFFFF" or RED }
        rows[#rows + 1] = { type = "text", text = k.alcohol > 0 and string.format("Breath test: %.2f per mille", k.alcohol) or "Breath test: 0.00 per mille",
          size = 13, color = k.alcohol > 0.5 and RED or "#FFFFFF" }
        if k.wanted then rows[#rows + 1] = { type = "text", text = "WANTED: the driver is wanted!", size = 13, color = RED, weight = "bold" } end
      elseif st.plate_checked and settings.need_foot then
        local here = at_window()
        rows[#rows + 1] = small(here and "You are at the door."
          or (not on_foot() and "Get out and walk to the driver's door."
          or ("Walk to the door" .. (st.foot_dist and string.format(" (%.1f m to go)", st.foot_dist) or "") .. ".")))
      end
      if st.talk and #st.talk > 0 then
        rows[#rows + 1] = small("Driver: " .. talk.mood_text(st.truth), "#FFFFFF")
        for i = math.max(1, #st.talk - 4), #st.talk do
          local e = st.talk[i]
          local lie = e.claim and talk.caught_lying(st, e.claim)
          rows[#rows + 1] = { type = "text", text = "\"" .. e.a .. "\"" .. (lie and "  - a lie!" or ""), size = 12,
            color = lie and RED or "#D8E2F5" }
        end
      end
      if st.tickets and #st.tickets > 0 then
        rows[#rows + 1] = small("Tickets: " .. table.concat(st.tickets, ", "), "#FFFFFF")
      end
      add({ type = "box", color = LIGHT, children = rows })
      if st.out then
        rows[#rows + 1] = small(st.driver.name .. " is standing behind the vehicle.", "#FFFFFF")
        if st.searched then
          rows[#rows + 1] = { type = "text", text = "Search: " .. (st.find == "nothing" and "nothing found" or (st.find .. " found")),
            size = 13, color = st.find == "nothing" and "#FFFFFF" or RED }
        end
      end
      if not st.plate_checked then add(btn("plate", "Run plate", "search", nil, settings.key_check)) end
      if not st.out and on_foot() then add(btn("out", "Order driver out", "person", nil, settings.key_out)) end
      if st.out and not st.searched then add(btn("search_driver", "Search the driver", "back_hand")) end
      if st.plate_checked and not st.checked and at_window() then add(btn("check", "Licence and breath test", "badge", nil, settings.key_check)) end
      local k = st.checked or {}
      local pk = st.plate_checked or {}
      if at_window() then
        add({ type = "row", children = {
          { type = "button", id = "ask", text = S.ask and "Close questions" or "Ask a question", icon = "forum", grow = true },
          { type = "button", id = "book", text = S.book and "Close ticket book" or "Write a ticket", icon = "receipt_long", grow = true },
        } })
        if S.ask then
          for _, q in ipairs(talk.STOP_QUESTIONS) do
            if not (st.asked and st.asked[q.id]) then add({ type = "button", id = "ask_" .. q.id, text = q.text }) end
          end
        end
        if S.book then
          for _, o in ipairs(names.offences) do
            local ok = not (st.issued and st.issued[o.id])
            if o.needs == "measured" then ok = ok and st.measured and st.measured.corrected > st.measured.limit end
            if o.needs == "no_inspection" then ok = ok and st.plate_checked and not pk.inspection end
            if o.needs == "uninsured" then ok = ok and st.plate_checked and not pk.insured end
            if o.needs == "licence" then ok = ok and st.checked and k.licence ~= "valid" end
            if ok then
              local amount = o.amount or (st.measured and names.fines.speed(st.measured.corrected - st.measured.limit)) or 0
              add({ type = "button", id = "tk_" .. o.id, text = string.format("%s  ·  %s%s", o.text, fmt.money(amount, "EUR"),
                o.points and string.format("  ·  %d pt", o.points) or "") })
            end
          end
        end
      end
      if (st.searched and st.find ~= "nothing") or st.fled or pk.stolen or (st.checked and (k.wanted or k.alcohol > 0.5 or k.licence == "revoked")) then
        add(btn("arrest", "Arrest", "warning", RED))
      end
      add(btn("release", "Release", "directions_car", nil, settings.key_release))
    end

    if S.ped then
      local pd = S.ped
      local rows = {
        { type = "text", text = "Pedestrian stopped" .. (pd.identified and (": " .. pd.who.name) or ""), weight = "bold" },
        small(talk.mood_text(pd.truth), "#FFFFFF"),
      }
      for i = math.max(1, #pd.talk - 3), #pd.talk do
        local e = pd.talk[i]
        local lie = (e.claim == "clean" and pd.searched and pd.truth.find ~= "nothing")
          or (e.claim == "no_id" and pd.identified and not pd.truth.no_id)
        rows[#rows + 1] = { type = "text", text = "\"" .. e.a .. "\"" .. (lie and "  - a lie!" or ""), size = 12,
          color = lie and RED or "#D8E2F5" }
      end
      add({ type = "box", color = BLUE, children = rows })
      add({ type = "row", children = {
        { type = "button", id = "ped_ask", text = S.ask and "Close questions" or "Ask a question", icon = "forum", grow = true },
        { type = "button", id = "ped_id", text = pd.identified and "ID checked" or "Check ID", icon = "badge", grow = true },
      } })
      if S.ask then
        for _, q in ipairs(talk.PED_QUESTIONS) do
          if not (pd.asked and pd.asked[q.id]) then add({ type = "button", id = "pedq_" .. q.id, text = q.text }) end
        end
      end
      add({ type = "row", children = {
        { type = "button", id = "ped_search", text = pd.searched and "Searched" or "Search", icon = "back_hand", grow = true },
        { type = "button", id = "ped_arrest", text = "Arrest", icon = "gavel", grow = true },
        { type = "button", id = "ped_go", text = "Let go", icon = "directions_walk", grow = true },
      } })
    end
    if S.prisoners and #S.prisoners > 0 and S.station then
      local x, y = me()
      add({ type = "box", color = BLUE, children = {
        { type = "text", text = "In custody: " .. table.concat(S.prisoners, ", "), weight = "bold" },
        small("Take them to the " .. S.station.name .. (x and (" (" .. fmt_dist(dist(x, y, S.station.x, S.station.y)) .. ")") or "")
          .. " and stop there.", "#FFFFFF"),
      } })
    end
    if not S.offer and not S.call and not S.stop then
      add({ type = "text", text = "Available. Waiting for a call...", size = 13, color = GREY })
    end
    if not S.call then
      add({ type = "row", children = {
        { type = "button", id = "force", text = "Force a call  (" .. keyname(settings.key_force) .. ")", icon = "bolt", grow = true },
        { type = "button", id = "pick", text = S.pick and "Close list" or "Choose a call", icon = "list", grow = true },
      } })
      if S.pick then
        for i = 1, #KINDS, 2 do
          local row = {}
          for j = i, math.min(i + 1, #KINDS) do
            local k = KINDS[j]
            row[#row + 1] = { type = "button", id = "force_" .. k.id, text = prio_code(k) .. "  " .. k.title, grow = true,
              color = k.prio == 1 and RED or nil }
          end
          add({ type = "row", children = row })
        end
      end
    end
    if S.laser then add(small(string.format("Last reading: %d km/h (limit %d)", S.laser.speed, S.laser.limit))) end
    add({ type = "row", children = {
      { type = "button", id = "prio", text = S.priority and "Priority off" or "Priority on", icon = "campaign", grow = true, color = S.priority and RED or nil },
      { type = "button", id = "backup", text = S.backup and "Cancel backup" or "Backup", icon = "group", grow = true },
    } })
    add({ type = "divider" })
    for _, line in ipairs(S.log) do add({ type = "text", text = line, size = 11, color = GREY, wrap = false }) end
    add(small(string.format("Total: %d calls · %d stops · %d tickets · %d arrests",
      career.calls, career.stops, career.fines, career.arrests)))
    add({ type = "button", id = "duty", text = "Go off duty", icon = "logout" })
  end

  local ok, why = ui.set(PANEL, {
    anchor = "top_right", x = 16, y = 200, width = 370, accent = BLUE,
    background = "#05080FEE", draggable = true, grab = true, children = kids,
  })
  if not ok and why ~= S.panel_error then
    S.panel_error = why
    omsi.message("Police panel: " .. tostring(why), 8)
  end
end

-- A marker over what the player is going to: the call, the stopped car, the person.
local function hud()
  if not settings.hud or not S.duty or not omsi.camera or not omsi.camera.project then ui.remove(HUD); return end
  local tx, ty, label
  local c = S.call
  if S.chase then
    local car = omsi.traffic.get(S.chase.id)
    if car then tx, ty, label = car.x, car.y, "Suspect " .. S.chase.plate end
  elseif S.stop then
    local car = omsi.traffic.get(S.stop.id)
    if car then tx, ty, label = car.x, car.y, S.stop.plate end
  elseif c and c.person and c.arrived and not c.person.identified then
    local p, pd = person_near(c)
    if p and (not c.kind.missing or (pd and pd < 40)) then tx, ty, label = p.x, p.y, "Person" end
  elseif c and not c.arrived then
    tx, ty, label = c.x, c.y, "Call " .. c.no
  end
  if not tx then ui.remove(HUD); return end
  local tz = (omsi.map.ground(tx, ty) or 0) + 2.2
  local sx, sy = omsi.camera.project(tx, ty, tz)
  local d = dist_to(tx, ty)
  if not sx or not d or d < 3 then ui.remove(HUD); return end
  local ok, why = ui.set(HUD, {
    anchor = "top_left", x = math.floor(sx - 60), y = math.floor(sy - 44), width = 120, padding = 6, gap = 2,
    background = "#05080FCC", radius = 10, accent = BLUE, children = {
      { type = "row", align = "center", children = {
        { type = "icon", name = "location_on", size = 16, color = LIGHT },
        { type = "text", text = label, size = 12, weight = "bold", wrap = false },
      } },
      { type = "text", text = fmt_dist(d), size = 11, align = "center", color = GREY },
    },
  })
  if not ok and why ~= S.hud_error then
    S.hud_error = why
    omsi.message("Police marker: " .. tostring(why), 8)
  end
end

omsi.on("ui_click", function(p, el)
  if p == REPORT and el == "report_close" then ui.remove(REPORT); return end
  if p ~= PANEL or not el then return end
  if el == "duty" then set_duty(not S.duty)
  elseif el == "accept" then accept()
  elseif el == "decline" then decline()
  elseif el == "force" then force_call()
  elseif el == "ped_ask" then S.ask = not S.ask
  elseif el == "ped_id" then ped_action("id")
  elseif el == "ped_search" then ped_action("search")
  elseif el == "ped_arrest" then ped_action("arrest")
  elseif el == "ped_go" then ped_action("go")
  elseif el:sub(1, 5) == "pedq_" and S.ped then
    local pd, q = S.ped, el:sub(6)
    pd.asked = pd.asked or {}
    if not pd.asked[q] then
      pd.asked[q] = true
      local a, claim = talk.answer_ped(pd.truth, q)
      pd.talk[#pd.talk + 1] = { q = q, a = a, claim = claim }
    end
  elseif el == "pick" then S.pick = not S.pick
  elseif el:sub(1, 6) == "force_" then
    for _, k in ipairs(KINDS) do
      if "force_" .. k.id == el then force_call(k) end
    end
  elseif el == "prio" then set_priority(not S.priority)
  elseif el == "backup" then backup_toggle()
  elseif el == "drop" then
    if S.call then note("Handed back: call " .. S.call.no); clear_call(S.call); S.call = nil; S.status = "Available"; schedule_next() end
  elseif el:sub(1, 3) == "out" and S.call then
    local o = S.call.kind.outcomes[tonumber(el:sub(4))]
    if o then
      local per = S.call.person
      if per and o.arrest then
        per.gone = true
        into_my_car(per.id, per.who and per.who.name)
      elseif per and per.id and omsi.people.walk_to then
        -- the others go on their way
        per.leaving = true
        local x, y = me()
        if x then
          local a = math.random() * math.pi * 2
          escort(per.id, per.x + math.sin(a) * 40, per.y + math.cos(a) * 40, nil,
            function(pid) if omsi.people.remove then omsi.people.remove(pid) end end)
        end
      end
      finish(o)
    end
  elseif el == "req_amb" and S.call and not S.call.amb_sent then
    S.call.amb_sent = send_service("ambulance", S.call.x, S.call.y, S.call)
    if not S.call.amb_sent then toast("No ambulance is available.", "Ambulance", RED) end
  elseif el == "req_tow" and S.call and not S.call.tow_sent then
    local c = S.call
    c.tow_sent = send_service("tow", c.x, c.y, c, function(tid)
      local ids = c.spawned
      c.spawned = {}
      omsi.after(30, function()
        for _, id in ipairs(ids) do
          if HAS_STOP then omsi.traffic.release(id) end
          omsi.traffic.remove(id)
        end
      end)
      omsi.after(40, function() service_leave(tid) end)
    end)
    if not c.tow_sent then toast("No tow truck is available.", "Tow truck", RED) end
  elseif el == "p_id" or el == "statement" then act()
  elseif el == "p_search" and S.call and S.call.person then
    S.call.person.searched = true; sound("beep.wav")
  elseif el == "plate" then check_plate()
  elseif el == "out" then order_out()
  elseif el == "search_driver" and S.stop and S.stop.out then
    stop_truth(S.stop)
    S.stop.searched, S.stop.find = true, S.stop.hidden_find
    sound("beep.wav")
  elseif el == "check" then check_driver()
  elseif el == "ask" or el == "pask" then S.ask = not S.ask; S.book = false
  elseif el:sub(1, 3) == "pq_" and S.call and S.call.person then
    local c, p, q = S.call, S.call.person, el:sub(4)
    p.asked = p.asked or {}
    if not p.asked[q] then
      p.asked[q] = true
      local a, claim = talk.answer_person(c, p, q)
      p.talk = p.talk or {}
      p.talk[#p.talk + 1] = { q = q, a = a, claim = claim }
    end
  elseif el == "book" then S.book = not S.book; S.ask = false
  elseif el:sub(1, 4) == "ask_" and S.stop and at_window() then
    local st, q = S.stop, el:sub(5)
    stop_truth(st)
    st.asked = st.asked or {}
    if not st.asked[q] then
      st.asked[q] = true
      local a, claim = talk.answer_stop(st, q)
      st.talk = st.talk or {}
      st.talk[#st.talk + 1] = { q = q, a = a, claim = claim }
      if q == "anything" and claim == nil and st.hidden_find ~= "nothing" then
        -- (owned up: the search is a formality)
        st.searched, st.find = true, st.hidden_find
      end
    end
  elseif el:sub(1, 3) == "tk_" and S.stop then
    local st, id = S.stop, el:sub(4)
    for _, o in ipairs(names.offences) do
      if o.id == id and not (st.issued and st.issued[id]) then
        st.issued = st.issued or {}
        st.issued[id] = true
        local amount = o.amount
        if id == "speed" and st.measured then amount = names.fines.speed(st.measured.corrected - st.measured.limit) end
        if amount and amount > 0 then
          fine(amount, o.text)
          st.tickets = st.tickets or {}
          st.tickets[#st.tickets + 1] = o.text
          local t = stop_truth(st)
          local said = names.reactions[t.mood] or names.reactions.calm
          st.talk = st.talk or {}
          st.talk[#st.talk + 1] = { q = "ticket", a = said[math.random(#said)] }
        end
      end
    end
  elseif el == "fine_speed" and S.stop and S.stop.measured then
    local m = S.stop.measured
    fine(names.fines.speed(m.corrected - m.limit), string.format("%d km/h over the limit", m.corrected - m.limit))
  elseif el == "fine_papers" and S.stop then
    local k, pk, sum = S.stop.checked or {}, S.stop.plate_checked or {}, 0
    if pk.inspection == false then sum = sum + names.fines.no_inspection end
    if pk.insured == false then sum = sum + names.fines.uninsured end
    if k.licence == "expired" then sum = sum + names.fines.licence_expired end
    if sum > 0 then fine(sum, "Papers not in order") end
  elseif el == "arrest" and S.stop then
    career.arrests = career.arrests + 1
    earn(8, 50)
    local id, pid, name = S.stop.id, S.stop.out, S.stop.driver.name
    if not pid and omsi.people and omsi.people.spawn then
      -- out of the car first
      local car = omsi.traffic.get(id)
      if car then
        local dx, dy = props.offset(car.x, car.y, car.heading or 0, 0.6, -1.3)
        pid = omsi.people.spawn({ x = dx, y = dy, z = omsi.map.ground(dx, dy) or car.z or 0, heading = 0 })
      end
    end
    toast(name .. " is under arrest and is led to your car.", "Arrest", RED)
    S.stop.out = nil
    release_car("arrested")
    -- the car stays and is towed away a little later
    if HAS_STOP then omsi.traffic.pull_over(id) end
    omsi.after(40, function() omsi.traffic.remove(id) end)
    into_my_car(pid, name)
    if S.call and S.call.target_id == id then finish(S.call.kind.outcomes[1]) end
  elseif el == "release" then release_car()
  end
  panel()
end)

-------------------------------------------------------------------------------------------
-- the loop

local function tick()
  if not S.duty then return end
  if not S.offer and not S.call and S.next_call and S.t >= S.next_call then
    S.next_call = nil
    offer_call()
  end
  if S.offer and S.t - S.offer.offered_at > 120 then
    note("Call " .. S.offer.no .. " given to another unit")
    S.offer = nil
    schedule_next()
  end
  local c = S.call
  if c and c.target_id and not c.caught then
    local car = omsi.traffic.get(c.target_id)
    if car then
      c.x, c.y = car.x, car.y
    else
      note("Call " .. c.no .. ": vehicle lost")
      toast("The stolen vehicle is out of sight. Call closed.", "Call " .. c.no)
      clear_call(c); S.call = nil; S.status = "Available"; schedule_next()
      c = nil
    end
  end
  if c then
    local _, d = direction(c.x, c.y)
    if d and not c.staged and not c.target_id and d < 350 then stage(c) end
    if d and not c.arrived and not c.target_id and d < 40 and (on_foot() or (omsi.speed() or 0) < 15) then
      c.arrived = true
      if settings.auto_status then S.status = "On scene" end
      if S.priority then set_priority(false) end
      note("On scene: call " .. c.no)
      sound("beep.wav")
      props.clear("call" .. c.no .. "_m")
    end
    if c.arrived and c.stay_left and c.stay_left > 0 then
      c.stay_left = c.stay_left - 1
    end
  end
  backup_tick()
  chase_tick()
  services_tick()
  units_tick()
  escorts_tick()
  if S.ped then
    local x, y = me()
    local p = omsi.people.get and omsi.people.get(S.ped.id)
    if not p then
      S.ped, S.ask = nil, false
    elseif x and p.x and dist(x, y, p.x, p.y) > 30 then
      toast("You walked away: the pedestrian goes on their way.", "Pedestrian")
      ped_release("left")
    end
  end
  note_my_car()
  -- prisoners booked in at the station: stop there (in the car, nearly standing)
  if S.prisoners and #S.prisoners > 0 and S.station then
    local x, y = me()
    local v = (omsi.has_vehicle() and not on_foot()) and math.abs(omsi.speed() or 0) or 99
    if x and dist(x, y, S.station.x, S.station.y) < 35 and v < 8 then
      local n = #S.prisoners
      career.bookings = (career.bookings or 0) + n
      earn(10 * n, 0)
      toast(table.concat(S.prisoners, ", ") .. (n == 1 and " is" or " are") .. " booked in. Good work.", S.station.name, GREEN)
      note("Booked in at the station: " .. table.concat(S.prisoners, ", "))
      sound("dispatch.wav")
      S.prisoners = nil
      props.clear("station")
    end
  end
  -- the navigator's route: to the suspect, to the call, to the station, or none
  if S.chase then
    local car = omsi.traffic.get(S.chase.id)
    if car then route_to(car.x, car.y, "Suspect " .. S.chase.plate) end
  elseif S.call and not S.call.arrived then
    route_to(S.call.x, S.call.y, "Call " .. S.call.no .. ": " .. S.call.kind.title)
  elseif S.prisoners and #S.prisoners > 0 and S.station then
    route_to(S.station.x, S.station.y, S.station.name)
  else
    route_off()
  end
end

omsi.every(1, function()
  tick()
  panel()
end)
omsi.every(0.1, hud)

omsi.on("frame", function(dt)
  S.t = S.t + dt
  props.flash(S.t)
end)

-- keys
local hot = {}
local function bind()
  for _, id in ipairs(hot) do omsi.cancel(id) end
  hot = {}
  local function on(key, fn) if key and key ~= "" then hot[#hot + 1] = omsi.input.hotkey(key, function() fn(); panel() end) end end
  on(settings.key_panel, function() S.shown = not S.shown end)
  on(settings.key_duty, function() set_duty(not S.duty) end)
  on(settings.key_accept, accept)
  on(settings.key_stop, function() if S.duty then stop_car() end end)
  on(settings.key_laser, function() if S.duty then laser() end end)
  on(settings.key_release, function() release_car() end)
  on(settings.key_check, act)
  on(settings.key_priority, function() if S.duty then set_priority(not S.priority) end end)
  on(settings.key_backup, function() if S.duty then backup_toggle() end end)
  on(settings.key_out, function() if S.duty then order_out() end end)
  on(settings.key_force, function() force_call() end)
  on(settings.key_ped, function() if S.ped then ped_action("go") else stop_ped() end end)
end
bind()
omsi.on("setting", function(key) if key:sub(1, 4) == "key_" then bind() end end)

omsi.on("stop", function()
  if S.call then clear_call(S.call) end
  if S.stop and HAS_STOP then omsi.traffic.release(S.stop.id) end
  if S.backup then backup_off() end
  if S.chase and HAS_GOALS then omsi.traffic.clear_goal(S.chase.id) end
  if S.priority and HAS_PRIORITY then omsi.traffic.set_priority(false) end
  ui.remove(HUD)
  route_off()
  save()
end)

math.randomseed(os.time())
if settings.auto_duty then omsi.after(3, function() if not S.duty then set_duty(true); panel() end end) end
note("Police mod loaded. " .. keyname(settings.key_duty) .. " = on duty.")
panel()
