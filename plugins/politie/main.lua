-- plugins/politie/main.lua: BlueOmsi's police mod, in the spirit of LSPDFR.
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

local ui, fmt = omsi.ui, omsi.fmt
local PANEL, HUD = "meldkamer", "wijzer"
local BLUE = "#2F7BFF"
local LIGHT = "#4D90FF"
local RED = "#E04848"
local GREEN = "#2E9E6A"
local GREY = "#7F8EAB"

local settings = omsi.plugin.settings({
  { key = "callsign", type = "text", label = "Roepnummer", default = "17-01" },
  { key = "rate", type = "number", label = "Meldingen per uur (gemiddeld)", default = 6, min = 1, max = 30, step = 1 },
  { key = "min_dist", type = "number", label = "Meldingen vanaf (m)", default = 400, min = 100, max = 2000, step = 50 },
  { key = "max_dist", type = "number", label = "Meldingen tot (m)", default = 1600, min = 300, max = 4000, step = 100 },
  { key = "auto_status", type = "bool", label = "Status automatisch (aanrijdend / ter plaatse)", default = true },
  { key = "markers", type = "bool", label = "Lichtzuil boven de melding", default = true },
  { key = "hud", type = "bool", label = "Wijzer op het scherm", default = true },
  { key = "sounds", type = "bool", label = "Portofoongeluiden", default = true },
  { key = "need_foot", type = "bool", label = "Papieren alleen te voet bij de bestuurder", default = true },
  { key = "backup_model", type = "text", label = "Model voor assistentie (deel van de bestandsnaam)", default = "Polizei" },
  { key = "key_panel", type = "text", label = "Toets: paneel", default = "Ctrl+KeyP" },
  { key = "key_duty", type = "text", label = "Toets: dienst", default = "Ctrl+KeyD" },
  { key = "key_accept", type = "text", label = "Toets: melding aannemen", default = "Ctrl+KeyA" },
  { key = "key_stop", type = "text", label = "Toets: auto stoppen", default = "Ctrl+KeyS" },
  { key = "key_laser", type = "text", label = "Toets: lasergun", default = "Ctrl+KeyL" },
  { key = "key_release", type = "text", label = "Toets: auto laten gaan", default = "Ctrl+KeyR" },
  { key = "key_check", type = "text", label = "Toets: controleren / aanspreken", default = "Ctrl+KeyK" },
  { key = "key_priority", type = "text", label = "Toets: voorrang (zwaailicht en sirene)", default = "Ctrl+KeyY" },
  { key = "key_backup", type = "text", label = "Toets: assistentie", default = "Ctrl+KeyB" },
}, "Politie")

local HAS_STOP = omsi.traffic.pull_over ~= nil
local HAS_PRIORITY = omsi.traffic.set_priority ~= nil

-------------------------------------------------------------------------------------------
-- state and career

local S = {
  duty = false,
  status = "Uit dienst",   -- Beschikbaar, Aanrijdend, Ter plaatse, Bezet, Uit dienst
  shown = true,
  offer = nil,             -- a call offered, not yet taken
  call = nil,              -- the call being handled
  stop = nil,              -- the traffic stop under way
  laser = nil,             -- the last laser reading
  priority = false,        -- the plugin's request for way (Ctrl+Y)
  backup = nil,            -- the backup unit: {id, arrived}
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
  { 0, "Aspirant" }, { 50, "Surveillant" }, { 150, "Agent" }, { 350, "Hoofdagent" },
  { 700, "Brigadier" }, { 1200, "Inspecteur" }, { 2000, "Hoofdinspecteur" },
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
  ui.toast(text, { title = title or "Meldkamer", icon = "emergency_home", color = color or BLUE, seconds = 7 })
end

local function earn(points, money)
  local before = rank(career.points)
  career.points = career.points + (points or 0)
  career.money = career.money + (money or 0)
  local after = rank(career.points)
  if after ~= before then
    toast("Gefeliciteerd! Je bent bevorderd tot " .. after .. ".", "Bevordering", GREEN)
    sound("meldkamer.wav")
    note("Bevorderd tot " .. after)
  end
  save()
end

-------------------------------------------------------------------------------------------
-- where the player is: in a vehicle, or on foot (the walking camera)

local function me()
  -- walking: the walking camera ("ego") is where the player is, even while the game still
  -- counts the bus as theirs
  local cam = omsi.camera and omsi.camera.get()
  if cam and cam.x and (cam.view == "ego" or not omsi.has_vehicle()) then
    return cam.x, cam.y, cam.z, cam.yaw or 0, true
  end
  if omsi.has_vehicle() then
    local x, y, z, h = omsi.position()
    if x then return x, y, z, h, false end
  end
  if cam and cam.x then return cam.x, cam.y, cam.z, cam.yaw or 0, true end
  return nil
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
  if math.abs(rel) < 20 then where = "recht vooruit"
  elseif math.abs(rel) > 150 then where = "achter je"
  elseif rel > 0 then where = (rel < 80) and "rechtsvoor" or "rechts"
  else where = (rel > -80) and "linksvoor" or "links" end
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
      if not name or name == "" then name = "onbekende weg" end
      return px, py, name, lane.speed_limit
    end
  end
  return nil
end

-------------------------------------------------------------------------------------------
-- priority (lights and siren) and backup

local function set_priority(on)
  if not HAS_PRIORITY then
    toast("Deze versie kan het verkeer niet laten uitwijken (traffic.set_priority ontbreekt).", "Voorrang")
    return
  end
  S.priority = on
  omsi.traffic.set_priority(on)
  sound("piep.wav")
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
  note("Assistentie afgemeld" .. (reason and (" (" .. reason .. ")") or ""))
end

local function backup_toggle()
  if S.backup then backup_off(); toast("Assistentie is weer beschikbaar.", "Assistentie"); return end
  local x, y, z, h = me()
  if not x then return end
  -- a unit comes from behind, some 150 m back along the way the player looks
  local bx, by = props.offset(x, y, h, -150, 0)
  local id = omsi.traffic.spawn({ x = bx, y = by, z = z }, { model = settings.backup_model, speed = 45 })
  if not id then
    id = omsi.traffic.spawn({ x = bx, y = by, z = z }, { speed = 45 })
  end
  if not id then
    toast("Er is geen eenheid beschikbaar in de buurt.", "Assistentie", RED)
    return
  end
  pcall(omsi.set_other_var, id, "TrafficPriority", 1)
  S.backup = { id = id, arrived = false, called = S.t }
  sound("piep.wav")
  toast("Eenheid " .. string.format("17-%02d", math.random(2, 39)) .. " komt assistentie verlenen.", "Assistentie", LIGHT)
  note("Assistentie gevraagd")
end

local function backup_tick()
  local b = S.backup
  if not b then return end
  local car = omsi.traffic.get(b.id)
  if not car then S.backup = nil; note("Assistentie uit het zicht"); return end
  local d = dist_to(car.x, car.y)
  if not b.arrived and d and d < 35 then
    b.arrived = true
    if HAS_STOP then omsi.traffic.pull_over(b.id) end
    props.blue("backup_l", car.x, car.y, 1.9)
    toast("Assistentie is ter plaatse.", "Assistentie", LIGHT)
    sound("piep.wav")
  end
  if b.arrived then
    -- the light follows the car while it pulls up
    props.blue("backup_l", car.x, car.y, 1.9)
  end
  -- a unit that never gets there gives up after five minutes
  if not b.arrived and S.t - b.called > 300 then backup_off("niet aangekomen") end
end

-------------------------------------------------------------------------------------------
-- calls

local KINDS = {
  {
    id = "ongeval", title = "Verkeersongeval", prio = 1, weight = 3,
    text = "Aanrijding tussen twee voertuigen, %s. Mogelijk gewonden.",
    stage = function(c) c.cars = { { offset = 0 }, { offset = 7 } }; c.triangles = true; c.blue = true end,
    statements = 2,
    outcomes = { { id = "pv", text = "Proces-verbaal opgemaakt", pay = 60, points = 15 },
                 { id = "afspraak", text = "Schadeformulier, partijen samen", pay = 35, points = 12 },
                 { id = "sleep", text = "Bergingsbedrijf ingeschakeld", pay = 45, points = 12, tow = true } },
  },
  {
    id = "pech", title = "Voertuig met pech", prio = 2, weight = 3,
    text = "Stilstaand voertuig op de rijbaan, %s.",
    stage = function(c) c.cars = { { offset = 0 } }; c.triangles = true end,
    outcomes = { { id = "veilig", text = "Veiliggesteld, wacht op pechhulp", pay = 25, points = 8 },
                 { id = "sleep", text = "Bergingsbedrijf ingeschakeld", pay = 35, points = 10, tow = true } },
  },
  {
    id = "wegwerk", title = "Afzetting wegwerkzaamheden", prio = 3, weight = 1,
    text = "Ondersteuning gevraagd bij werkzaamheden, %s.",
    stage = function(c) c.cars = { { offset = 0 } }; c.pylons = true end,
    stay = 45,
    outcomes = { { id = "klaar", text = "Afzetting gecontroleerd", pay = 30, points = 8 } },
  },
  {
    id = "controle", title = "Verkeerscontrole", prio = 3, weight = 2,
    text = "Houd een verkeerscontrole op %s. Stop 2 voertuigen.",
    goal = { stops = 2 },
    outcomes = { { id = "klaar", text = "Controle afgerond", pay = 40, points = 12 } },
  },
  {
    id = "snelheid", title = "Klachten over snelheid", prio = 3, weight = 2,
    text = "Buurtbewoners klagen over hardrijders op %s. Meet 3 voertuigen.",
    goal = { lasers = 3 },
    outcomes = { { id = "klaar", text = "Snelheidscontrole afgerond", pay = 40, points = 12 } },
  },
  {
    id = "overlast", title = "Overlast", prio = 2, weight = 2,
    text = "Melding van geluidsoverlast en ruzie, %s.",
    person = { find = { "niets", "niets", "niets", "drugs", "mes" } },
    outcomes = { { id = "waarschuwing", text = "Mondeling gewaarschuwd", pay = 25, points = 8 },
                 { id = "bon", text = "Bekeuring uitgeschreven", pay = 35, points = 10, fine = 100 },
                 { id = "aanhouding", text = "Persoon aangehouden", pay = 70, points = 15, arrest = true } },
  },
  {
    id = "verdacht", title = "Verdachte situatie", prio = 2, weight = 2,
    text = "Persoon kijkt bij auto's naar binnen, %s.",
    person = { find = { "niets", "niets", "inbrekerswerktuig", "drugs", "gestolen telefoon" } },
    outcomes = { { id = "niets", text = "Niets aangetroffen, weggestuurd", pay = 20, points = 6 },
                 { id = "aanhouding", text = "Persoon aangehouden", pay = 80, points = 18, arrest = true } },
  },
}

local function pick_kind()
  local sum = 0
  for _, k in ipairs(KINDS) do sum = sum + k.weight end
  local r = math.random() * sum
  for _, k in ipairs(KINDS) do
    r = r - k.weight
    if r <= 0 then return k end
  end
  return KINDS[1]
end

local call_no = omsi.storage.get("call_no") or 1000

local function schedule_next()
  -- a Poisson process: the wait is drawn from an exponential distribution
  local per_s = settings.rate / 3600
  S.next_call = S.t + math.min(-math.log(1 - math.random()) / per_s, 1800)
end

local function prio_code(k) return (k.prio == 1) and "A1" or ((k.prio == 2) and "A2" or "B") end

local function offer_call()
  local px, py, street, limit = road_point()
  if not px then schedule_next(); return end
  local k = pick_kind()
  call_no = call_no + 1
  omsi.storage.set("call_no", call_no)
  local c = {
    no = call_no, kind = k, x = px, y = py, street = street, limit = limit,
    text = string.format(k.text, street), staged = false, arrived = false,
    stops = 0, lasers = 0, stay_left = k.stay, spawned = {}, offered_at = S.t,
    statements = {}, person = nil,
  }
  if k.stage then k.stage(c) end
  S.offer = c
  toast(string.format("%s - %s\n%s", prio_code(k), k.title, c.text), "Melding " .. c.no, k.prio == 1 and RED or BLUE)
  sound(k.prio == 1 and "a1.wav" or "meldkamer.wav")
  note("Melding " .. c.no .. ": " .. k.title .. " (" .. street .. ")")
end

local function clear_call(c)
  if not c then return end
  for _, id in ipairs(c.spawned) do
    if HAS_STOP then omsi.traffic.release(id) end
    if c.kind.id == "ongeval" or c.kind.id == "pech" then omsi.traffic.remove(id) end
  end
  props.clear("call" .. c.no)
end

local function accept()
  if not S.offer then return end
  if S.call then clear_call(S.call) end
  S.call, S.offer = S.offer, nil
  S.status = "Aanrijdend"
  if settings.markers then props.marker("call" .. S.call.no .. "_m", S.call.x, S.call.y) end
  note("Aangenomen: " .. S.call.kind.title)
  toast("Begrepen, " .. settings.callsign .. " rijdt aan naar " .. S.call.street .. "."
    .. (S.call.kind.prio == 1 and ("\nMet voorrang: " .. keyname(settings.key_priority) .. ".") or ""), "Melding " .. S.call.no)
  sound("piep.wav")
end

local function decline()
  if not S.offer then return end
  note("Geweigerd: melding " .. S.offer.no)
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
  note(string.format("Afgehandeld %d: %s", c.no, outcome.text))
  toast(outcome.text .. ". " .. settings.callsign .. " is weer beschikbaar.", "Melding " .. c.no .. " afgesloten", GREEN)
  sound("piep.wav")
  if outcome.tow and #c.spawned > 0 then
    -- the tow truck comes for the cars: they go in half a minute
    local ids = c.spawned
    c.spawned = {}
    toast("De berger is onderweg en neemt de voertuigen mee.", "Berging")
    omsi.after(30, function()
      for _, id in ipairs(ids) do
        if HAS_STOP then omsi.traffic.release(id) end
        omsi.traffic.remove(id)
      end
    end)
  end
  clear_call(c)
  S.call = nil
  S.status = "Beschikbaar"
  if S.priority then set_priority(false) end
  schedule_next()
end

-- Put a call's cars, people, triangles and lights in the world once the player is near
-- enough for the tiles there to be loaded.
local function stage(c)
  c.staged = true
  local z = omsi.map.ground(c.x, c.y) or 0
  for _, car in ipairs(c.cars or {}) do
    local id = omsi.traffic.spawn({ x = c.x, y = c.y + (car.offset or 0), z = z }, { speed = 0 })
    if id then
      c.spawned[#c.spawned + 1] = id
      if HAS_STOP then omsi.traffic.pull_over(id) end
    end
  end
  if c.kind.person and omsi.people and omsi.people.spawn then
    -- someone on the walkway beside the road
    local lane = omsi.map.lane(c.x, c.y)
    local px, py = c.x + 4, c.y + 2
    local id = omsi.people.spawn({ x = px, y = py, z = z, heading = 0 }, { x = px, y = py, z = z })
    if id then
      local who = names.person()
      c.person = { id = id, who = who, x = px, y = py, identified = false, searched = false,
        find = c.kind.person.find[math.random(#c.kind.person.find)], refuses = math.random() < 0.12 }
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
  return true
end

-------------------------------------------------------------------------------------------
-- traffic stops and the laser

local function stop_car()
  if not omsi.has_vehicle() then toast("Stap eerst in je voertuig.", "Staandehouding"); return end
  if S.stop then toast("Je hebt al een voertuig staande gehouden. " .. keyname(settings.key_release) .. " laat het gaan.", "Staandehouding"); return end
  local car = omsi.traffic.ahead(45)
  if not car then toast("Geen voertuig voor je (binnen 45 m).", "Staandehouding"); return end
  if car.kind == "bus" or car.kind == "timetable_bus" or car.kind == "tram" then
    toast("Een lijnbus of tram stop je niet zomaar.", "Staandehouding"); return
  end
  if S.backup and car.id == S.backup.id then toast("Dat is je eigen assistentie.", "Staandehouding"); return end
  if not HAS_STOP then
    toast("Deze versie kan geen auto's stilzetten (traffic.pull_over ontbreekt).", "Staandehouding"); return
  end
  if not omsi.traffic.pull_over(car.id) then
    toast("Dit voertuig kan niet stoppen.", "Staandehouding"); return
  end
  S.stop = {
    id = car.id, plate = names.plate(), driver = names.person(), model = car.name or "personenauto",
    speed = car.speed, plate_checked = nil, checked = nil, fined = 0, at = S.t,
  }
  if S.laser and S.laser.id == car.id then S.stop.measured = S.laser end
  S.status = "Bezet"
  note("Staandehouding " .. S.stop.plate)
  toast("Volg mij! " .. S.stop.plate .. " (" .. S.stop.model .. ") gaat aan de kant.", "Staandehouding", LIGHT)
  sound("piep.wav")
end

local function release_car(reason)
  local st = S.stop
  if not st then return end
  if HAS_STOP then omsi.traffic.release(st.id) end
  career.stops = career.stops + 1
  earn(3, 0)
  note("Laten gaan: " .. st.plate .. (reason and (" - " .. reason) or ""))
  S.stop = nil
  if S.call and S.call.kind.goal and S.call.kind.goal.stops then
    S.call.stops = S.call.stops + 1
  end
  S.status = S.call and (S.call.arrived and "Ter plaatse" or "Aanrijdend") or (S.duty and "Beschikbaar" or "Uit dienst")
end

-- Whether the player stands on foot beside the stopped car (at its window).
local function at_window()
  local st = S.stop
  if not st then return false end
  if not settings.need_foot then return true end
  if not on_foot() then return false end
  local car = omsi.traffic.get(st.id)
  local d = dist_to_car(car)
  st.foot_dist = d
  return d ~= nil and d < 2.5
end

local function check_plate()
  local st = S.stop
  if not st or st.plate_checked then return end
  local r = names.check()
  st.plate_checked = { apk = r.apk, insured = r.insured, stolen = math.random() < 0.02,
    owner = (math.random() < 0.8) and st.driver.name or names.person().name }
  st.checked_base = r
  sound("piep.wav")
end

local function check_driver()
  local st = S.stop
  if not st or st.checked then return end
  if not at_window() then
    toast("Loop naar de bestuurder: stap uit en ga bij het portier staan.", "Staandehouding"); return
  end
  local r = st.checked_base or names.check()
  if st.plate_checked then r.apk, r.insured = st.plate_checked.apk, st.plate_checked.insured end
  st.checked = r
end

local function fine(amount, text)
  local st = S.stop
  if not st then return end
  st.fined = st.fined + amount
  career.fines = career.fines + 1
  earn(2, 15)
  note(string.format("Bekeuring %s: %s %s", st.plate, text, fmt.money(amount, "EUR")))
  toast(text .. ": " .. fmt.money(amount, "EUR"), "Bekeuring " .. st.plate, LIGHT)
end

local function laser()
  if not omsi.has_vehicle() and not on_foot() then return end
  local car = omsi.traffic.ahead(250)
  if not car then toast("Geen voertuig in het vizier.", "Lasergun"); return end
  local lane = omsi.map.lane(car.x, car.y)
  local limit = lane and lane.speed_limit or 50
  local v = math.floor((car.speed or 0) + 0.5)
  -- the measuring tolerance deducted in the Netherlands: 3 km/h up to 100, else 3 %
  local corrected = (v <= 100) and (v - 3) or math.floor(v * 0.97)
  S.laser = { id = car.id, speed = v, corrected = corrected, limit = limit, distance = car.distance }
  local over = corrected - limit
  toast(string.format("%d km/h gemeten (%d na correctie), maximum %d", v, corrected, limit), "Lasergun", over > 0 and RED or GREEN)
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
      p.identified = true; sound("piep.wav"); return
    end
    local i = call_car_near(c)
    if i and not c.statements[i] then
      c.statements[i] = names.person().name; sound("piep.wav"); return
    end
  end
end

-------------------------------------------------------------------------------------------
-- duty

local function set_duty(on)
  S.duty = on
  if on then
    S.status = "Beschikbaar"
    career.shifts = career.shifts + 1
    save()
    schedule_next()
    toast(settings.callsign .. " is in dienst als " .. rank(career.points) .. ". Fijne dienst!", "Meldkamer")
    sound("meldkamer.wav")
    note("In dienst")
  else
    if S.call then clear_call(S.call); S.call = nil end
    if S.stop then release_car("einde dienst") end
    if S.backup then backup_off("einde dienst") end
    if S.priority then set_priority(false) end
    S.offer = nil
    S.status = "Uit dienst"
    S.next_call = nil
    toast(settings.callsign .. " is uit dienst.", "Meldkamer")
    note("Uit dienst")
  end
end

-------------------------------------------------------------------------------------------
-- the panel

local STATUS_COLOR = { ["Beschikbaar"] = GREEN, ["Aanrijdend"] = RED, ["Ter plaatse"] = LIGHT,
  ["Bezet"] = LIGHT, ["Uit dienst"] = "#3A4660" }

local function btn(id, text, icon, color, key)
  return { type = "button", id = id, text = key and (text .. "  (" .. keyname(key) .. ")") or text, icon = icon, color = color }
end

local function small(text, color) return { type = "text", text = text, size = 12, color = color or GREY } end

local function panel()
  if not S.shown then ui.remove(PANEL); return end
  local kids = {}
  local function add(e) kids[#kids + 1] = e end
  local r, nxt = rank(career.points)

  add({ type = "row", children = {
    { type = "icon", name = "emergency_home", color = LIGHT },
    { type = "text", text = "Meldkamer  ·  " .. settings.callsign, weight = "bold", grow = true },
    { type = "badge", text = S.status, color = STATUS_COLOR[S.status] or BLUE, text_color = "#FFFFFF" },
  } })
  add(small(r .. (nxt and string.format("  ·  %d / %d punten", career.points, nxt[1]) or string.format("  ·  %d punten", career.points))))
  if nxt then add({ type = "bar", value = career.points / nxt[1], color = BLUE, height = 4 }) end

  if not S.duty then
    add({ type = "text", text = "Je bent uit dienst.", size = 13 })
    add(btn("duty", "In dienst gaan", "badge", BLUE, settings.key_duty))
  else
    local pri = S.priority and "aan" or (vehicle_priority() and "aan (voertuig)" or "uit")
    add({ type = "row", children = {
      { type = "badge", text = "Voorrang: " .. pri, color = (S.priority or vehicle_priority()) and RED or "#1C2B4B", text_color = "#FFFFFF" },
      { type = "badge", text = on_foot() and "Te voet" or "In voertuig", color = "#1C2B4B", text_color = "#FFFFFF" },
      { type = "badge", text = S.backup and (S.backup.arrived and "Assistentie ter plaatse" or "Assistentie onderweg") or "Geen assistentie",
        color = S.backup and LIGHT or "#1C2B4B", text_color = "#FFFFFF" },
    } })

    if S.offer then
      local o = S.offer
      add({ type = "box", color = o.kind.prio == 1 and RED or BLUE, children = {
        { type = "text", text = prio_code(o.kind) .. "  ·  melding " .. o.no .. ": " .. o.kind.title, weight = "bold" },
        { type = "text", text = o.text, size = 13 },
        small((direction(o.x, o.y))),
      } })
      add({ type = "row", children = {
        { type = "button", id = "accept", text = "Aannemen (" .. keyname(settings.key_accept) .. ")", icon = "check", grow = true, color = GREEN },
        { type = "button", id = "decline", text = "Weigeren", icon = "close", grow = true },
      } })
    end

    if S.call then
      local c = S.call
      local lines = {
        { type = "text", text = prio_code(c.kind) .. "  ·  melding " .. c.no .. ": " .. c.kind.title, weight = "bold" },
        { type = "text", text = c.text, size = 13 },
        small(c.arrived and "Ter plaatse" or (direction(c.x, c.y))),
      }
      local g = c.kind.goal
      if g and g.stops then lines[#lines + 1] = small(string.format("Staandehoudingen: %d / %d", c.stops, g.stops), "#FFFFFF") end
      if g and g.lasers then lines[#lines + 1] = small(string.format("Metingen: %d / %d", c.lasers, g.lasers), "#FFFFFF") end
      if c.arrived and c.stay_left and c.stay_left > 0 then
        lines[#lines + 1] = small(string.format("Bezig ter plaatse... %d s", math.ceil(c.stay_left)), "#FFFFFF")
      end
      if c.arrived and c.kind.statements and #c.spawned > 0 then
        local n = 0
        for _ in pairs(c.statements) do n = n + 1 end
        lines[#lines + 1] = small(string.format("Verklaringen: %d / %d  -  loop te voet naar de betrokken auto's",
          n, math.min(c.kind.statements, #c.spawned)), "#FFFFFF")
      end
      add({ type = "box", color = LIGHT, children = lines })

      -- the person of the call
      local p, pd = person_near(c)
      if c.arrived and p and not p.gone then
        local rows = {}
        if p.identified then
          if p.refuses and not p.searched then
            rows[#rows + 1] = { type = "text", text = "Weigert zich te identificeren (art. 447e Sr)", size = 13, color = RED }
          else
            rows[#rows + 1] = { type = "text", text = p.who.name .. ", geboren " .. p.who.born .. ", " .. p.who.place, size = 13 }
          end
          if p.searched then
            rows[#rows + 1] = { type = "text", text = "Fouillering: " .. (p.find == "niets" and "niets aangetroffen" or (p.find .. " aangetroffen")),
              size = 13, color = p.find == "niets" and "#FFFFFF" or RED }
          end
        else
          rows[#rows + 1] = small(pd and pd < 4 and on_foot() and "Spreek de persoon aan." or
            ("Er staat iemand bij de melding" .. (pd and (", " .. fmt_dist(pd)) or "") .. ". Loop er te voet naartoe."))
        end
        add({ type = "box", color = BLUE, children = rows })
        if pd and pd < 4 and on_foot() then
          if not p.identified then add(btn("p_id", "Aanspreken en identificeren", "badge", nil, settings.key_check)) end
          if p.identified and not p.searched then add(btn("p_search", "Fouilleren", "back_hand")) end
        end
      end
      local here_car = c.arrived and call_car_near(c)
      if here_car and not c.statements[here_car] then add(btn("statement", "Verklaring opnemen", "edit", nil, settings.key_check)) end

      if call_ready(c) then
        for i, o in ipairs(c.kind.outcomes) do
          local ok = true
          if o.arrest and c.person and not (c.person.refuses or (c.person.searched and c.person.find ~= "niets")) then ok = false end
          if ok then add(btn("out" .. i, o.text, "check_circle")) end
        end
      end
      add({ type = "button", id = "drop", text = "Melding teruggeven", icon = "arrow_back" })
    end

    if S.stop then
      local st = S.stop
      local rows = {
        { type = "text", text = "Staandehouding " .. st.plate, weight = "bold" },
        small(st.model),
      }
      local state = omsi.traffic.stop_state and omsi.traffic.stop_state(st.id)
      if state and not state.standing then rows[#rows + 1] = small("Voertuig gaat aan de kant...") end
      if st.measured then
        rows[#rows + 1] = { type = "text", text = string.format("Gemeten: %d km/h (gecorrigeerd %d, max %d)", st.measured.speed, st.measured.corrected, st.measured.limit), size = 13 }
      end
      if st.plate_checked then
        local k = st.plate_checked
        rows[#rows + 1] = { type = "text", text = "Kenteken: tenaamstelling " .. k.owner .. "  ·  APK " .. (k.apk and "geldig" or "VERLOPEN")
          .. "  ·  WAM " .. (k.insured and "verzekerd" or "ONVERZEKERD"), size = 13, color = (k.apk and k.insured) and "#FFFFFF" or RED }
        if k.stolen then rows[#rows + 1] = { type = "text", text = "GESIGNALEERD: voertuig staat als gestolen geregistreerd!", size = 13, color = RED, weight = "bold" } end
      end
      if st.checked then
        local k = st.checked
        rows[#rows + 1] = { type = "text", text = "Bestuurder " .. st.driver.name .. " (" .. st.driver.born .. ")  ·  rijbewijs " .. k.licence, size = 13,
          color = k.licence == "geldig" and "#FFFFFF" or RED }
        rows[#rows + 1] = { type = "text", text = k.alcohol > 0 and string.format("Blaastest: %.2f promille", k.alcohol) or "Blaastest: 0,00 promille",
          size = 13, color = k.alcohol > 0.5 and RED or "#FFFFFF" }
        if k.wanted then rows[#rows + 1] = { type = "text", text = "SIGNALERING: bestuurder staat gesignaleerd!", size = 13, color = RED, weight = "bold" } end
      elseif st.plate_checked and settings.need_foot then
        local here = at_window()
        rows[#rows + 1] = small(here and "Je staat bij het portier."
          or (not on_foot() and "Stap uit en loop naar het portier van de bestuurder."
          or ("Loop naar het portier" .. (st.foot_dist and string.format(" (nog %.1f m)", st.foot_dist) or "") .. ".")))
      end
      add({ type = "box", color = LIGHT, children = rows })
      if not st.plate_checked then add(btn("plate", "Kenteken bevragen", "search", nil, settings.key_check)) end
      if st.plate_checked and not st.checked and at_window() then add(btn("check", "Rijbewijs en blaastest", "badge", nil, settings.key_check)) end
      if st.measured and st.measured.corrected > st.measured.limit then add(btn("fine_speed", "Bekeuring snelheid", "speed")) end
      local k = st.checked or {}
      local pk = st.plate_checked or {}
      if (st.plate_checked and (not pk.apk or not pk.insured)) or (st.checked and k.licence ~= "geldig") then
        add(btn("fine_papers", "Bekeuring papieren", "description"))
      end
      if pk.stolen or (st.checked and (k.wanted or k.alcohol > 0.5 or k.licence == "ongeldig verklaard")) then
        add(btn("arrest", "Aanhouden", "warning", RED))
      end
      add(btn("release", "Laten gaan", "directions_car", nil, settings.key_release))
    end

    if not S.offer and not S.call and not S.stop then
      add({ type = "text", text = "Beschikbaar. Wachten op een melding...", size = 13, color = GREY })
    end
    if S.laser then add(small(string.format("Laatste meting: %d km/h (max %d)", S.laser.speed, S.laser.limit))) end
    add({ type = "row", children = {
      { type = "button", id = "prio", text = S.priority and "Voorrang uit" or "Voorrang aan", icon = "campaign", grow = true, color = S.priority and RED or nil },
      { type = "button", id = "backup", text = S.backup and "Assistentie af" or "Assistentie", icon = "group", grow = true },
    } })
    add({ type = "divider" })
    for _, line in ipairs(S.log) do add({ type = "text", text = line, size = 11, color = GREY, wrap = false }) end
    add(small(string.format("Totaal: %d meldingen · %d staandehoudingen · %d bekeuringen · %d aanhoudingen",
      career.calls, career.stops, career.fines, career.arrests)))
    add({ type = "button", id = "duty", text = "Uit dienst gaan", icon = "logout" })
  end

  local ok, why = ui.set(PANEL, {
    anchor = "top_right", x = 16, y = 200, width = 370, accent = BLUE,
    background = "#05080FEE", draggable = true, grab = true, children = kids,
  })
  if not ok and why ~= S.panel_error then
    S.panel_error = why
    omsi.message("Politie paneel: " .. tostring(why), 8)
  end
end

-- A marker over what the player is going to: the call, the stopped car, the person.
local function hud()
  if not settings.hud or not S.duty or not omsi.camera or not omsi.camera.project then ui.remove(HUD); return end
  local tx, ty, label
  local c = S.call
  if S.stop then
    local car = omsi.traffic.get(S.stop.id)
    if car then tx, ty, label = car.x, car.y, S.stop.plate end
  elseif c and c.person and c.arrived and not c.person.identified then
    local p = person_near(c)
    if p then tx, ty, label = p.x, p.y, "Persoon" end
  elseif c and not c.arrived then
    tx, ty, label = c.x, c.y, "Melding " .. c.no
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
    omsi.message("Politie wijzer: " .. tostring(why), 8)
  end
end

omsi.on("ui_click", function(p, el)
  if p ~= PANEL or not el then return end
  if el == "duty" then set_duty(not S.duty)
  elseif el == "accept" then accept()
  elseif el == "decline" then decline()
  elseif el == "prio" then set_priority(not S.priority)
  elseif el == "backup" then backup_toggle()
  elseif el == "drop" then
    if S.call then note("Teruggegeven: melding " .. S.call.no); clear_call(S.call); S.call = nil; S.status = "Beschikbaar"; schedule_next() end
  elseif el:sub(1, 3) == "out" and S.call then
    local o = S.call.kind.outcomes[tonumber(el:sub(4))]
    if o then
      if S.call.person and o.arrest then S.call.person.gone = true end
      finish(o)
    end
  elseif el == "p_id" or el == "statement" then act()
  elseif el == "p_search" and S.call and S.call.person then
    S.call.person.searched = true; sound("piep.wav")
  elseif el == "plate" then check_plate()
  elseif el == "check" then check_driver()
  elseif el == "fine_speed" and S.stop and S.stop.measured then
    local m = S.stop.measured
    fine(names.fines.speed(m.corrected - m.limit), string.format("%d km/h te hard", m.corrected - m.limit))
  elseif el == "fine_papers" and S.stop then
    local k, pk, sum = S.stop.checked or {}, S.stop.plate_checked or {}, 0
    if pk.apk == false then sum = sum + names.fines.no_apk end
    if pk.insured == false then sum = sum + names.fines.uninsured end
    if k.licence == "verlopen" then sum = sum + names.fines.licence_expired end
    if sum > 0 then fine(sum, "Papieren niet in orde") end
  elseif el == "arrest" and S.stop then
    career.arrests = career.arrests + 1
    earn(8, 50)
    toast(S.stop.driver.name .. " is aangehouden en wordt overgebracht naar het bureau.", "Aanhouding", RED)
    local id = S.stop.id
    release_car("aangehouden")
    omsi.traffic.remove(id)   -- the car is towed away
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
    note("Melding " .. S.offer.no .. " naar een andere eenheid")
    S.offer = nil
    schedule_next()
  end
  local c = S.call
  if c then
    local _, d = direction(c.x, c.y)
    if d and not c.staged and d < 350 then stage(c) end
    if d and not c.arrived and d < 40 and (on_foot() or (omsi.speed() or 0) < 15) then
      c.arrived = true
      if settings.auto_status then S.status = "Ter plaatse" end
      if S.priority then set_priority(false) end
      note("Ter plaatse: melding " .. c.no)
      sound("piep.wav")
      props.clear("call" .. c.no .. "_m")
    end
    if c.arrived and c.stay_left and c.stay_left > 0 then
      c.stay_left = c.stay_left - 1
    end
  end
  backup_tick()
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
end
bind()
omsi.on("setting", function(key) if key:sub(1, 4) == "key_" then bind() end end)

omsi.on("stop", function()
  if S.call then clear_call(S.call) end
  if S.stop and HAS_STOP then omsi.traffic.release(S.stop.id) end
  if S.backup then backup_off() end
  if S.priority and HAS_PRIORITY then omsi.traffic.set_priority(false) end
  ui.remove(HUD)
  save()
end)

math.randomseed(os.time())
note("Politiemod geladen. " .. keyname(settings.key_duty) .. " = in dienst.")
panel()
