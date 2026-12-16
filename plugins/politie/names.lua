-- plugins/politie/names.lua: made-up people, number plates and what a check turns up.
-- Every name and plate is invented; none is a real person's or car's.

local M = {}

local first = { "Daan", "Sem", "Lucas", "Milan", "Levi", "Noah", "Finn", "Bram", "Thijs", "Ruben",
  "Emma", "Julia", "Sophie", "Tess", "Sara", "Anna", "Lotte", "Fleur", "Noor", "Eva",
  "Mohamed", "Yusuf", "Ayoub", "Fatima", "Sanne", "Kees", "Henk", "Ria", "Joyce", "Kevin" }
local last = { "de Jong", "Jansen", "de Vries", "van den Berg", "van Dijk", "Bakker", "Janssen",
  "Visser", "Smit", "Meijer", "de Boer", "Mulder", "de Groot", "Bos", "Vos", "Peters",
  "Hendriks", "van Leeuwen", "Dekker", "Brouwer", "de Wit", "Dijkstra", "Smits", "de Graaf",
  "van der Meer", "Kok", "Verhoeven", "El Amrani", "Yilmaz", "Bouzidi" }
local places = { "Rotterdam", "Ridderkerk", "Barendrecht", "Zwijndrecht", "Dordrecht",
  "Hendrik-Ido-Ambacht", "Capelle aan den IJssel", "Schiedam" }

-- letters a Dutch plate may use (no vowels, no C, Q or W)
local L = "BDFGHJKLNPRSTVXZ"

local function pick(t) return t[math.random(#t)] end
local function letters(n)
  local s = ""
  for _ = 1, n do
    local i = math.random(#L)
    s = s .. L:sub(i, i)
  end
  return s
end
local function digits(n)
  local s = ""
  for _ = 1, n do s = s .. tostring(math.random(0, 9)) end
  return s
end

-- A plate in one of the newer Dutch formats: 99-XXX-9, X-999-XX, XX-999-X, 9-XXX-99.
function M.plate()
  local f = math.random(4)
  if f == 1 then return digits(2) .. "-" .. letters(3) .. "-" .. digits(1) end
  if f == 2 then return letters(1) .. "-" .. digits(3) .. "-" .. letters(2) end
  if f == 3 then return letters(2) .. "-" .. digits(3) .. "-" .. letters(1) end
  return digits(1) .. "-" .. letters(3) .. "-" .. digits(2)
end

function M.person()
  return {
    name = pick(first) .. " " .. pick(last),
    born = math.random(1955, 2006),
    place = pick(places),
  }
end

-- What checking a stopped driver and car turns up. Most are in order.
function M.check()
  local r = {}
  local roll = math.random()
  r.licence = (roll < 0.06) and "ongeldig verklaard" or ((roll < 0.10) and "verlopen" or "geldig")
  r.insured = math.random() > 0.04
  r.apk = math.random() > 0.08
  r.wanted = math.random() < 0.02
  r.alcohol = (math.random() < 0.05) and (math.random(30, 140) / 100) or 0 -- promille
  return r
end

-- Fines, as a rough idea of the Dutch amounts (the real list changes every year).
M.fines = {
  speed = function(over)
    if over <= 3 then return 0 end
    return math.floor(25 + over * 11)
  end,
  licence_expired = 150,
  no_apk = 150,
  uninsured = 440,
  phone = 430,
  red_light = 290,
}

return M
