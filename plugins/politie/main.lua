-- plugins/politie/main.lua: a police mod in the spirit of LSPDFR.
--
-- Go on duty, get calls from the control room at real streets near you (an accident, a
-- breakdown, roadworks, a traffic check, speeding complaints, a disturbance), drive there,
-- handle them, and stop cars yourself for a check.
--
-- Keys (all can be changed in the plugin's settings):
--   Ctrl+P  the control-room panel on/off     F10     give the panel the mouse
--   Ctrl+D  go on / off duty                  Ctrl+A  accept the call offered
--   Ctrl+S  stop the car ahead of you         Ctrl+L  laser: speed of the car ahead
--   Ctrl+R  let the stopped car go
--
-- Needs the engine functions traffic.pull_over / traffic.release (this fork) for stopping
-- cars; without them the calls still work but a stop only shows a message.

local props = require("props")
local names = require("names")

local ui, fmt = omsi.ui, omsi.fmt
local PANEL = "meldkamer"
local ACCENT = "#1F4E9C"      -- police blue
local ORANGE = "#F47F30"

local settings = omsi.plugin.settings({
  { key = "callsign", type = "text", label = "Roepnummer", default = "17-01" },
  { key = "rate", type = "number", label = "Meldingen per uur (gemiddeld)", default = 6, min = 1, max = 30, step = 1 },
  { key = "min_dist", type = "number", label = "Meldingen vanaf (m)", default = 400, min = 100, max = 2000, step = 50 },
  { key = "max_dist", type = "number", label = "Meldingen tot (m)", default = 1600, min = 300, max = 4000, step = 100 },
  { key = "auto_status", type = "bool", label = "Status automatisch (aanrijdend / ter plaatse)", default = true },
  { key = "markers", type = "bool", label = "Markering boven de melding", default = true },
  { key = "key_panel", type = "text", label = "Toets: paneel", default = "Ctrl+KeyP" },
  { key = "key_duty", type = "text", label = "Toets: dienst", default = "Ctrl+KeyD" },
  { key = "key_accept", type = "text", label = "Toets: melding aannemen", default = "Ctrl+KeyA" },
  { key = "key_stop", type = "text", label = "Toets: auto stoppen", default = "Ctrl+KeyS" },
  { key = "key_laser", type = "text", label = "Toets: lasergun", default = "Ctrl+KeyL" },
  { key = "key_release", type = "text", label = "Toets: auto laten gaan", default = "Ctrl+KeyR" },
}, "Politie")

local HAS_STOP = omsi.traffic.pull_over ~= nil

-------------------------------------------------------------------------------------------
-- state

local S = {
  duty = false,
  status = "Uit dienst",   -- Beschikbaar, Aanrijdend, Ter plaatse, Bezet, Uit dienst
  shown = true,
  offer = nil,             -- a call offered, not yet taken
  call = nil,              -- the call being handled
  stop = nil,              -- the traffic stop under way
  laser = nil,             -- the last laser reading
  log = {},                -- the last few things that happened, for the panel
  next_call = nil,         -- game seconds when the next call comes
  t = 0,
}
local career = omsi.storage.get("career") or { calls = 0, stops = 0, fines = 0, money = 0, arrests = 0, shifts = 0 }
local function save() omsi.storage.set("career", career) end

local function note(text)
  table.insert(S.log, 1, os.date("%H:%M") .. "  " .. text)
  while #S.log > 5 do table.remove(S.log) end
end

local function toast(text, title, color)
  ui.toast(text, { title = title or "Meldkamer", icon = "local_police", color = color or ACCENT, seconds = 7 })
end

-------------------------------------------------------------------------------------------
-- where things are

local function me()
  local x, y, z, h = omsi.position()
  if not x then return nil end
  return x, y, z, h
end

local function dist(ax, ay, bx, by) return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end

-- "rechtsvoor, 850 m": the direction of a point from the player, by the clock face.
local function direction(px, py)
  local x, y, _, h = me()
  if not x then return "-" end
  local d = dist(x, y, px, py)
  local b = math.deg(math.atan(px - x, py - y))
  local rel = (b - h + 540) % 360 - 180
  local where
  if math.abs(rel) < 20 then where = "recht vooruit"
  elseif math.abs(rel) > 150 then where = "achter je"
  elseif rel > 0 then where = (rel < 80) and "rechtsvoor" or "rechts"
  else where = (rel > -80) and "linksvoor" or "links" end
  local ds = d >= 1000 and string.format("%.1f km", d / 1000) or string.format("%d m", math.floor(d / 10 + 0.5) * 10)
  return where .. ", " .. ds, d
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
-- calls

-- Each kind: a title, its priority (1 = A-melding with lights and siren), how long the player
-- stays when there, what it puts in the world, and the outcomes the player can choose.
local KINDS = {
  {
    id = "ongeval", title = "Verkeersongeval", prio = 1, weight = 3,
    text = "Aanrijding tussen twee voertuigen, %s. Mogelijk gewonden.",
    stage = function(c) c.cars = { { offset = 0 }, { offset = 7 } }; c.triangles = true; c.blue = true end,
    outcomes = { { id = "pv", text = "Proces-verbaal opgemaakt", pay = 60 },
                 { id = "afspraak", text = "Schadeformulier, partijen samen", pay = 35 },
                 { id = "sleep", text = "Bergingsbedrijf ingeschakeld", pay = 45 } },
  },
  {
    id = "pech", title = "Voertuig met pech", prio = 2, weight = 3,
    text = "Stilstaand voertuig op de rijbaan, %s.",
    stage = function(c) c.cars = { { offset = 0 } }; c.triangles = true end,
    outcomes = { { id = "veilig", text = "Veiliggesteld, wacht op pechhulp", pay = 25 },
                 { id = "sleep", text = "Bergingsbedrijf ingeschakeld", pay = 35 } },
  },
  {
    id = "wegwerk", title = "Afzetting wegwerkzaamheden", prio = 3, weight = 1,
    text = "Ondersteuning gevraagd bij werkzaamheden, %s.",
    stage = function(c) c.cars = { { offset = 0 } }; c.pylons = true end,
    stay = 45,
    outcomes = { { id = "klaar", text = "Afzetting gecontroleerd", pay = 30 } },
  },
  {
    id = "controle", title = "Verkeerscontrole", prio = 3, weight = 2,
    text = "Houd een verkeerscontrole op %s. Stop 2 voertuigen.",
    goal = { stops = 2 },
    outcomes = { { id = "klaar", text = "Controle afgerond", pay = 40 } },
  },
  {
    id = "snelheid", title = "Klachten over snelheid", prio = 3, weight = 2,
    text = "Buurtbewoners klagen over hardrijders op %s. Meet 3 voertuigen.",
    goal = { lasers = 3 },
    outcomes = { { id = "klaar", text = "Snelheidscontrole afgerond", pay = 40 } },
  },
  {
    id = "overlast", title = "Overlast", prio = 2, weight = 2,
    text = "Melding van geluidsoverlast en ruzie, %s.",
    stay = 25,
    outcomes = { { id = "waarschuwing", text = "Mondeling gewaarschuwd", pay = 25 },
                 { id = "bon", text = "Bekeuring uitgeschreven", pay = 35, fine = 100 },
                 { id = "aanhouding", text = "Persoon aangehouden", pay = 70, arrest = true } },
  },
  {
    id = "verdacht", title = "Verdachte situatie", prio = 2, weight = 1,
    text = "Persoon kijkt bij auto's naar binnen, %s.",
    stay = 25,
    outcomes = { { id = "niets", text = "Niets aangetroffen", pay = 20 },
                 { id = "aanhouding", text = "Persoon aangehouden", pay = 80, arrest = true } },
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
  }
  if k.stage then k.stage(c) end
  S.offer = c
  local prio = (k.prio == 1) and "A1" or ((k.prio == 2) and "A2" or "B")
  toast(string.format("%s - %s\n%s", prio, k.title, c.text), "Melding " .. c.no, k.prio == 1 and "#D32F2F" or ACCENT)
  note("Melding " .. c.no .. ": " .. k.title .. " (" .. street .. ")")
end

local function clear_call(c)
  if not c then return end
  for _, id in ipairs(c.spawned) do
    if HAS_STOP then omsi.traffic.release(id) end
    -- a crashed car does not drive on: it is towed (taken off the road)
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
  toast("Begrepen, " .. settings.callsign .. " rijdt aan naar " .. S.call.street .. ".", "Melding " .. S.call.no)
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
  career.money = career.money + (outcome.pay or 0)
  if outcome.fine then career.fines = career.fines + 1 end
  if outcome.arrest then career.arrests = career.arrests + 1 end
  save()
  note(string.format("Afgehandeld %d: %s (+%s)", c.no, outcome.text, fmt.money(outcome.pay or 0, "EUR")))
  toast(outcome.text .. ". Weer beschikbaar.", "Melding " .. c.no .. " afgesloten", "#2E7D32")
  clear_call(c)
  S.call = nil
  S.status = "Beschikbaar"
  schedule_next()
end

-- Put a call's cars, triangles and lights on the road once the player is near enough for
-- the tiles there to be loaded.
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
  -- the props go beside the cars once those have stopped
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

-------------------------------------------------------------------------------------------
-- traffic stops and the laser

local function stop_car()
  if not omsi.has_vehicle() then return end
  if S.stop then toast("Je hebt al een voertuig staande gehouden. Ctrl+R laat het gaan.", "Staandehouding"); return end
  local car = omsi.traffic.ahead(45)
  if not car then toast("Geen voertuig voor je (binnen 45 m).", "Staandehouding"); return end
  if car.kind == "bus" or car.kind == "timetable_bus" or car.kind == "tram" then
    toast("Een lijnbus of tram stop je niet zomaar.", "Staandehouding"); return
  end
  if not HAS_STOP then
    toast("Deze openOMSI-versie kan geen auto's stilzetten (traffic.pull_over ontbreekt).", "Staandehouding"); return
  end
  if not omsi.traffic.pull_over(car.id) then
    toast("Dit voertuig kan niet stoppen.", "Staandehouding"); return
  end
  local driver = names.person()
  S.stop = {
    id = car.id, plate = names.plate(), driver = driver, model = car.name or "personenauto",
    speed = car.speed, checked = nil, fined = 0, at = S.t,
  }
  if S.laser and S.laser.id == car.id then S.stop.measured = S.laser end
  S.status = "Bezet"
  note("Staandehouding " .. S.stop.plate)
  toast("Volg mij! " .. S.stop.plate .. " (" .. S.stop.model .. ") gaat aan de kant.", "Staandehouding", ORANGE)
end

local function release_car(reason)
  local st = S.stop
  if not st then return end
  if HAS_STOP then omsi.traffic.release(st.id) end
  career.stops = career.stops + 1
  save()
  note("Laten gaan: " .. st.plate .. (reason and (" - " .. reason) or ""))
  S.stop = nil
  if S.call and S.call.kind.goal and S.call.kind.goal.stops then
    S.call.stops = S.call.stops + 1
  end
  S.status = S.call and "Ter plaatse" or (S.duty and "Beschikbaar" or "Uit dienst")
end

local function check_driver()
  local st = S.stop
  if not st or st.checked then return end
  st.checked = names.check()
end

local function fine(kind, amount, text)
  local st = S.stop
  if not st then return end
  st.fined = st.fined + amount
  career.fines = career.fines + 1
  career.money = career.money + 15
  save()
  note(string.format("Bekeuring %s: %s %s", st.plate, text, fmt.money(amount, "EUR")))
  toast(text .. ": " .. fmt.money(amount, "EUR"), "Bekeuring " .. st.plate, ORANGE)
end

local function laser()
  local car = omsi.traffic.ahead(250)
  if not car then toast("Geen voertuig in het vizier.", "Lasergun"); return end
  local lane = omsi.map.lane(car.x, car.y)
  local limit = lane and lane.speed_limit or 50
  local v = math.floor((car.speed or 0) + 0.5)
  -- the measuring tolerance the Dutch police deducts: 3 km/h up to 100, else 3 %
  local corrected = (v <= 100) and (v - 3) or math.floor(v * 0.97)
  S.laser = { id = car.id, speed = v, corrected = corrected, limit = limit, distance = car.distance }
  local over = corrected - limit
  local col = over > 0 and "#D32F2F" or "#2E7D32"
  toast(string.format("%d km/h gemeten (%d na correctie), maximum %d", v, corrected, limit), "Lasergun", col)
  if S.call and S.call.kind.goal and S.call.kind.goal.lasers then
    S.call.lasers = S.call.lasers + 1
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
    toast(settings.callsign .. " is in dienst. Fijne dienst!", "Meldkamer")
    note("In dienst")
  else
    if S.call then clear_call(S.call); S.call = nil end
    if S.stop then release_car("einde dienst") end
    S.offer = nil
    S.status = "Uit dienst"
    S.next_call = nil
    toast(settings.callsign .. " is uit dienst.", "Meldkamer")
    note("Uit dienst")
  end
end

-------------------------------------------------------------------------------------------
-- the panel

local function siren()
  local p = omsi.var("TrafficPriority")
  if p == nil then return "onbekend" end
  return p > 0.5 and "aan" or "uit"
end

local STATUS_COLOR = { ["Beschikbaar"] = "#2E7D32", ["Aanrijdend"] = "#D32F2F", ["Ter plaatse"] = ORANGE,
  ["Bezet"] = ORANGE, ["Uit dienst"] = "#616161" }

local function panel()
  if not S.shown then ui.remove(PANEL); return end
  local kids = {}
  local function add(e) kids[#kids + 1] = e end

  add({ type = "row", children = {
    { type = "icon", name = "local_police", color = "#8AB4F8" },
    { type = "text", text = "Meldkamer  ·  " .. settings.callsign, weight = "bold", grow = true },
    { type = "badge", text = S.status, color = STATUS_COLOR[S.status] or ACCENT, text_color = "#FFFFFF" },
  } })

  if not S.duty then
    add({ type = "text", text = "Je bent uit dienst.", size = 13 })
    add({ type = "button", id = "duty", text = "In dienst gaan", icon = "login", color = ACCENT })
  else
    add({ type = "text", text = "Zwaailicht/sirene: " .. siren(), size = 12, color = "#B0B0B0" })
    if S.offer then
      local o = S.offer
      local d = direction(o.x, o.y)
      add({ type = "box", color = o.kind.prio == 1 and "#D32F2F" or ACCENT, children = {
        { type = "text", text = "Nieuwe melding " .. o.no .. ": " .. o.kind.title, weight = "bold" },
        { type = "text", text = o.text, size = 13 },
        { type = "text", text = d, size = 12, color = "#B0B0B0" },
      } })
      add({ type = "row", children = {
        { type = "button", id = "accept", text = "Aannemen", icon = "check", grow = true, color = "#2E7D32" },
        { type = "button", id = "decline", text = "Weigeren", icon = "close", grow = true },
      } })
    end
    if S.call then
      local c = S.call
      local d = direction(c.x, c.y)
      local kids2 = {
        { type = "text", text = "Melding " .. c.no .. ": " .. c.kind.title, weight = "bold" },
        { type = "text", text = c.text, size = 13 },
        { type = "text", text = c.arrived and "Ter plaatse" or d, size = 12, color = "#B0B0B0" },
      }
      local g = c.kind.goal
      if g and g.stops then kids2[#kids2 + 1] = { type = "text", text = string.format("Staandehoudingen: %d / %d", c.stops, g.stops), size = 13 } end
      if g and g.lasers then kids2[#kids2 + 1] = { type = "text", text = string.format("Metingen: %d / %d", c.lasers, g.lasers), size = 13 } end
      if c.arrived and c.stay_left and c.stay_left > 0 then
        kids2[#kids2 + 1] = { type = "text", text = string.format("Bezig ter plaatse... %d s", math.ceil(c.stay_left)), size = 13 }
      end
      add({ type = "box", color = ORANGE, children = kids2 })
      local ready = c.arrived and (not c.stay_left or c.stay_left <= 0)
        and (not g or ((not g.stops or c.stops >= g.stops) and (not g.lasers or c.lasers >= g.lasers)))
      if ready then
        for i, o in ipairs(c.kind.outcomes) do
          add({ type = "button", id = "out" .. i, text = o.text, icon = "task_alt" })
        end
      end
      add({ type = "button", id = "drop", text = "Melding teruggeven", icon = "undo" })
    end
    if S.stop then
      local st = S.stop
      local rows = {
        { type = "text", text = "Staandehouding " .. st.plate, weight = "bold" },
        { type = "text", text = st.model .. "  ·  bestuurder " .. st.driver.name .. " (" .. st.driver.born .. ")", size = 13 },
      }
      local state = omsi.traffic.stop_state and omsi.traffic.stop_state(st.id)
      if state and not state.standing then rows[#rows + 1] = { type = "text", text = "Voertuig gaat aan de kant...", size = 12, color = "#B0B0B0" } end
      if st.measured then
        rows[#rows + 1] = { type = "text", text = string.format("Gemeten: %d km/h (gecorrigeerd %d, max %d)", st.measured.speed, st.measured.corrected, st.measured.limit), size = 13 }
      end
      if st.checked then
        local k = st.checked
        rows[#rows + 1] = { type = "text", text = "Rijbewijs: " .. k.licence .. "  ·  APK: " .. (k.apk and "ja" or "verlopen") .. "  ·  WAM: " .. (k.insured and "ja" or "onverzekerd"), size = 13 }
        if k.alcohol > 0 then rows[#rows + 1] = { type = "text", text = string.format("Blaastest: %.2f promille", k.alcohol), size = 13, color = k.alcohol > 0.5 and "#FF5F57" or "#FFFFFF" } end
        if k.wanted then rows[#rows + 1] = { type = "text", text = "SIGNALERING: persoon staat gesignaleerd!", size = 13, color = "#FF5F57", weight = "bold" } end
      end
      add({ type = "box", color = ORANGE, children = rows })
      if not st.checked then add({ type = "button", id = "check", text = "Papieren en blaastest", icon = "badge" }) end
      if st.measured and st.measured.corrected > st.measured.limit then
        add({ type = "button", id = "fine_speed", text = "Bekeuring snelheid", icon = "speed" })
      end
      if st.checked and (not st.checked.apk or not st.checked.insured or st.checked.licence ~= "geldig") then
        add({ type = "button", id = "fine_papers", text = "Bekeuring papieren", icon = "description" })
      end
      if st.checked and (st.checked.wanted or st.checked.alcohol > 0.5 or st.checked.licence == "ongeldig verklaard") then
        add({ type = "button", id = "arrest", text = "Aanhouden", icon = "gavel", color = "#D32F2F" })
      end
      add({ type = "button", id = "release", text = "Laten gaan", icon = "directions_car" })
    end
    if not S.offer and not S.call and not S.stop then
      add({ type = "text", text = "Wachten op een melding...", size = 13, color = "#B0B0B0" })
    end
    if S.laser then
      add({ type = "text", text = string.format("Laatste meting: %d km/h (max %d)", S.laser.speed, S.laser.limit), size = 12, color = "#B0B0B0" })
    end
    add({ type = "divider" })
    for _, line in ipairs(S.log) do add({ type = "text", text = line, size = 11, color = "#9E9E9E", wrap = false }) end
    add({ type = "text", text = string.format("Totaal: %d meldingen · %d staandehoudingen · %d bekeuringen · %d aanhoudingen",
      career.calls, career.stops, career.fines, career.arrests), size = 11, color = "#9E9E9E" })
    add({ type = "button", id = "duty", text = "Uit dienst gaan", icon = "logout" })
  end

  ui.set(PANEL, {
    anchor = "top_right", x = 16, y = 220, width = 360, accent = ACCENT,
    draggable = true, children = kids,
  })
end

omsi.on("ui_click", function(p, el)
  if p ~= PANEL or not el then return end
  if el == "duty" then set_duty(not S.duty)
  elseif el == "accept" then accept()
  elseif el == "decline" then decline()
  elseif el == "drop" then
    if S.call then note("Teruggegeven: melding " .. S.call.no); clear_call(S.call); S.call = nil; S.status = "Beschikbaar"; schedule_next() end
  elseif el:sub(1, 3) == "out" and S.call then
    local o = S.call.kind.outcomes[tonumber(el:sub(4))]
    if o then finish(o) end
  elseif el == "check" then check_driver()
  elseif el == "fine_speed" and S.stop and S.stop.measured then
    local m = S.stop.measured
    fine("speed", names.fines.speed(m.corrected - m.limit), string.format("%d km/h te hard", m.corrected - m.limit))
  elseif el == "fine_papers" and S.stop and S.stop.checked then
    local k, sum = S.stop.checked, 0
    if not k.apk then sum = sum + names.fines.no_apk end
    if not k.insured then sum = sum + names.fines.uninsured end
    if k.licence == "verlopen" then sum = sum + names.fines.licence_expired end
    fine("papers", sum, "Papieren niet in orde")
  elseif el == "arrest" and S.stop then
    career.arrests = career.arrests + 1
    save()
    toast(S.stop.driver.name .. " is aangehouden en wordt overgebracht naar het bureau.", "Aanhouding", "#D32F2F")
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
  -- a new call
  if not S.offer and not S.call and S.next_call and S.t >= S.next_call then
    S.next_call = nil
    offer_call()
  end
  -- an offer not taken goes to another unit after two minutes
  if S.offer and S.t - S.offer.offered_at > 120 then
    note("Melding " .. S.offer.no .. " naar een andere eenheid")
    S.offer = nil
    schedule_next()
  end
  local c = S.call
  if c then
    local _, d = direction(c.x, c.y)
    if d and not c.staged and d < 350 then stage(c) end
    if d and not c.arrived and d < 40 and omsi.speed() < 15 then
      c.arrived = true
      if settings.auto_status then S.status = "Ter plaatse" end
      note("Ter plaatse: melding " .. c.no)
      props.clear("call" .. c.no .. "_m")
    end
    if c.arrived and c.stay_left and c.stay_left > 0 then
      c.stay_left = c.stay_left - 1
    end
  end
end

omsi.every(1, function()
  tick()
  panel()
end)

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
end
bind()
omsi.on("setting", function(key) if key:sub(1, 4) == "key_" then bind() end end)

omsi.on("stop", function()
  if S.call then clear_call(S.call) end
  if S.stop and HAS_STOP then omsi.traffic.release(S.stop.id) end
  save()
end)

math.randomseed(os.time())
note("Politiemod geladen. " .. (settings.key_duty or "Ctrl+KeyD") .. " = in dienst.")
panel()
