-- plugins/police/names.lua: made-up people, number plates and what a check turns up.
-- Every name and plate is invented; none is a real person's or car's.

local M = {}

local first = { "Lukas", "Leon", "Finn", "Jonas", "Paul", "Felix", "Max", "Elias", "Noah", "Tim",
  "Emma", "Mia", "Hannah", "Sophie", "Lena", "Lea", "Marie", "Anna", "Laura", "Julia",
  "Thomas", "Michael", "Andreas", "Stefan", "Sabine", "Petra", "Mehmet", "Ayşe", "Dennis", "Kevin" }
local last = { "Müller", "Schmidt", "Schneider", "Fischer", "Weber", "Meyer", "Wagner", "Becker",
  "Schulz", "Hoffmann", "Koch", "Richter", "Klein", "Wolf", "Schröder", "Neumann", "Schwarz",
  "Zimmermann", "Braun", "Krüger", "Hofmann", "Hartmann", "Lange", "Schmitt", "Werner",
  "Krause", "Lehmann", "Kaya", "Yilmaz", "Nowak" }
-- (the towns and their plate codes: the maps BlueOmsi is played on, and around)
local places = { { "Berlin", "B" }, { "Potsdam", "P" }, { "Aachen", "AC" }, { "Düren", "DN" },
  { "Köln", "K" }, { "Hamburg", "HH" }, { "München", "M" }, { "Spandau", "B" } }

local function pick(t) return t[math.random(#t)] end
local A = "ABCDEFGHJKLMNPRSTUVWXYZ"
local function letters(n)
  local s = ""
  for _ = 1, n do
    local i = math.random(#A)
    s = s .. A:sub(i, i)
  end
  return s
end

-- A German plate: the town's code, one or two letters, one to four digits ("B-KL 1234").
function M.plate()
  local code = pick(places)[2]
  local n = math.random(#code == 1 and 1 or 1, 2)
  return code .. "-" .. letters(n) .. " " .. tostring(math.random(1, (#code + n) >= 4 and 999 or 9999))
end

function M.person()
  return {
    name = pick(first) .. " " .. pick(last),
    born = math.random(1955, 2006),
    place = pick(places)[1],
  }
end

-- What checking a stopped driver and car turns up. Most are in order.
function M.check()
  local r = {}
  local roll = math.random()
  r.licence = (roll < 0.06) and "revoked" or ((roll < 0.10) and "expired" or "valid")
  r.insured = math.random() > 0.04
  r.inspection = math.random() > 0.08 -- TÜV
  r.wanted = math.random() < 0.02
  r.alcohol = (math.random() < 0.05) and (math.random(30, 140) / 100) or 0 -- per mille
  return r
end

-- Fines, roughly the German catalogue (Bußgeldkatalog) for in town; it changes now and then.
M.fines = {
  speed = function(over)
    if over <= 3 then return 0 end
    local steps = { { 10, 30 }, { 15, 50 }, { 20, 70 }, { 25, 115 }, { 30, 180 }, { 40, 260 },
      { 50, 400 }, { 60, 560 }, { 70, 700 } }
    for _, s in ipairs(steps) do
      if over <= s[1] then return s[2] end
    end
    return 800
  end,
  licence_expired = 150,
  no_inspection = 60,
  uninsured = 500,
  phone = 100,
  red_light = 90,
}

-- The ticket book: what a driver can be written up for, with the fine and the points in
-- the driving register (Flensburg). Speeding takes its amount from the measurement.
M.offences = {
  { id = "speed", text = "Speeding", points = 1, needs = "measured" },
  { id = "red_light", text = "Running a red light", amount = 90, points = 1 },
  { id = "phone", text = "Using a phone while driving", amount = 100, points = 1 },
  { id = "belt", text = "Not wearing a seat belt", amount = 30 },
  { id = "tailgating", text = "Tailgating", amount = 75, points = 1 },
  { id = "indicator", text = "Not using the indicator", amount = 10 },
  { id = "lights", text = "Driving without lights", amount = 20 },
  { id = "inspection", text = "Overdue vehicle inspection (TÜV)", amount = 60, needs = "no_inspection" },
  { id = "no_licence_on_me", text = "Driving licence not carried", amount = 10 },
  { id = "licence_expired", text = "Licence not valid", amount = 150, points = 1, needs = "licence" },
  { id = "uninsured", text = "Driving without insurance", amount = 500, points = 3, needs = "uninsured" },
}

-- What a driver says when handed a ticket.
M.reactions = {
  calm = { "Fair enough. Sorry, officer.", "Okay, I understand.", "Thank you, have a good day." },
  annoyed = { "Seriously? For that?", "Don't you have real criminals to catch?", "Fine. Whatever." },
  nervous = { "Okay, okay. Can I go now?", "Yes, sorry, sorry.", "Right... thanks." },
  hostile = { "I'll see you in court.", "This is ridiculous!", "I'm not paying that." },
}

return M
