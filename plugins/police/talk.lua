-- plugins/police/talk.lua: questions to a stopped driver or a person at a call, and their
-- answers. What they say depends on what is really going on (a drink, a stolen car, something
-- in their pockets), and somebody with something to hide may lie: the breath test or the
-- search shows it later.

local M = {}

local function pick(t) return t[math.random(#t)] end

-------------------------------------------------------------------------------------------
-- a stopped driver

-- What is true about this driver: decided once, the first time it is needed.
-- facts: { drank = per mille, stolen = bool, find = "nothing"/..., wanted = bool, over = km/h or nil }
function M.truth(st, facts)
  if st.truth then return st.truth end
  local hiding = facts.drank > 0 or facts.stolen or facts.find ~= "nothing" or facts.wanted
  local mood
  if hiding then
    mood = math.random() < 0.7 and "nervous" or "hostile"
  else
    mood = math.random() < 0.75 and "calm" or "annoyed"
  end
  st.truth = { drank = facts.drank, stolen = facts.stolen, find = facts.find, wanted = facts.wanted,
    over = facts.over, mood = mood, honest = math.random() < (hiding and 0.3 or 0.95) }
  return st.truth
end

M.STOP_QUESTIONS = {
  { id = "why", text = "Do you know why I stopped you?" },
  { id = "where", text = "Where are you headed?" },
  { id = "drink", text = "Have you had anything to drink today?" },
  { id = "car", text = "Is this your car?" },
  { id = "anything", text = "Anything in the car I should know about?" },
  { id = "search", text = "Mind if I search the vehicle?" },
}

local MOOD = {
  calm = "Calm and polite",
  annoyed = "Annoyed",
  nervous = "Nervous, avoids eye contact",
  hostile = "Hostile",
}
function M.mood_text(t) return MOOD[t.mood] or "" end

-- The answer to question `q` and what it claims (checked later against the facts).
function M.answer_stop(st, q)
  local t = st.truth
  local liar = not t.honest
  if q == "why" then
    if t.over and t.over > 0 then
      return liar and pick({ "No idea. I was doing the limit.", "Because of the car, I guess?" })
        or pick({ "Was I going too fast?", "I think I was a bit quick, sorry." })
    end
    return pick({ "No, officer.", "Is something wrong with my lights?", "Just a routine check?" })
  elseif q == "where" then
    if t.stolen or t.wanted then
      return pick({ "Just... around. Visiting a friend.", "Why do you need to know that?", "Nowhere special." })
    end
    return pick({ "Home from work.", "To the supermarket.", "Picking up my kids from school.",
      "To my mother's.", "To the gym.", "Back from a friend's birthday." })
  elseif q == "drink" then
    if t.drank > 0 then
      if liar then return pick({ "No, nothing at all.", "Only water, officer." }), "sober" end
      return pick({ "Just one beer, hours ago.", "A glass of wine with dinner.", "Two beers. But I'm fine." })
    end
    return pick({ "No, nothing.", "I don't drink.", "No, I'm driving." }), "sober"
  elseif q == "car" then
    if t.stolen then
      return pick({ "A friend lent it to me.", "It's my cousin's. He said I could.", "Yes. Well, sort of." }), "own"
    end
    if st.plate_checked and st.plate_checked.owner ~= st.driver.name then
      return pick({ "It's my brother's.", "My partner's car.", "It's a company car." })
    end
    return pick({ "Yes, it's mine.", "Yes, bought it last year." })
  elseif q == "anything" then
    if t.find ~= "nothing" then
      if liar then return pick({ "No. Nothing.", "What would there be?", "No, officer." }), "clean" end
      return "There's a " .. t.find .. " in my jacket... I can explain."
    end
    return pick({ "No, nothing.", "Just my shopping.", "Only my gym bag." }), "clean"
  elseif q == "search" then
    if t.find ~= "nothing" or t.stolen then
      return pick({ "No, you can't. Do you have a reason?", "I'd rather you didn't.", "...Fine. Go ahead." })
    end
    return pick({ "Sure, go ahead.", "Go ahead, I've got nothing to hide." })
  end
  return "..."
end

-- Whether claim `c` is shown to be false by what the officer now knows about the stop.
function M.caught_lying(st, claim)
  local t = st.truth
  if not t then return false end
  if claim == "sober" then return st.checked ~= nil and (st.checked.alcohol or 0) > 0 end
  if claim == "clean" then return st.searched and st.find ~= "nothing" end
  if claim == "own" then return st.plate_checked ~= nil and st.plate_checked.stolen end
  return false
end

-------------------------------------------------------------------------------------------
-- a person at a call

M.PERSON_QUESTIONS = {
  { id = "what", text = "What happened here?" },
  { id = "who", text = "Did you see who did it?" },
  { id = "drink", text = "Have you been drinking?" },
  { id = "pockets", text = "Anything on you I should know about?" },
}

-- what each kind of call's person says happened (the suspect's own account)
local WHAT = {
  burglary = { "I live here! I lost my keys.", "I was just walking past.", "I heard a noise and came to look." },
  fight = { "He started it!", "Nothing. We were just talking.", "Some guy came at me." },
  drunk = { "I'm fine... just resting.", "Leave me alone, I'm going home.", "What's the problem? I'm fine." },
  shoplifting = { "I was going to pay for it!", "It's a misunderstanding.", "I don't know how that got in my bag." },
  disturbance = { "It's my birthday, we're just having fun.", "The music isn't that loud.", "The neighbours always complain." },
  suspicious = { "I'm waiting for a friend.", "Just getting some air.", "I'm allowed to stand here, aren't I?" },
  missing_person = { "Where am I? I wanted to go home.", "I went for a walk and... I don't know.", "Is it late already?" },
  hit_and_run = { "A dark car hit the cyclist and just drove off!", "It went that way, fast. A silver hatchback.", "I only heard the bang and saw the car leave." },
}

function M.answer_person(c, p, q)
  local hiding = p.find ~= "nothing"
  p.honest = p.honest == nil and (math.random() < (hiding and 0.35 or 0.95)) or p.honest
  if q == "what" then
    local list = WHAT[c.kind.id]
    return list and pick(list) or pick({ "I called you. It's over there.", "I don't really know.", "It all happened very fast." })
  elseif q == "who" then
    if c.kind.witness then return pick({ "A man in a dark jacket, about thirty.", "Didn't see a face. A tall man, I think." }) end
    if hiding then return pick({ "No. Not me, anyway.", "Why are you asking me?" }) end
    return pick({ "No, sorry.", "I didn't see anyone." })
  elseif q == "drink" then
    if c.kind.id == "drunk" then return pick({ "Just a few. Maybe more.", "Not much!" }) end
    return pick({ "No.", "No, nothing." })
  elseif q == "pockets" then
    if hiding then
      if not p.honest then return pick({ "No.", "Nothing. Can I go now?" }), "clean" end
      return "I've got a " .. p.find .. " on me."
    end
    return pick({ "Just my phone and wallet.", "No, nothing." }), "clean"
  end
  return "..."
end

-------------------------------------------------------------------------------------------
-- a pedestrian the officer stopped

M.PED_QUESTIONS = {
  { id = "where", text = "Where are you going?" },
  { id = "id", text = "Do you have ID on you?" },
  { id = "drink", text = "Have you been drinking?" },
  { id = "pockets", text = "Anything on you I should know about?" },
  { id = "why", text = "Why did you look away when you saw me?" },
}

-- What is true about a stopped pedestrian, drawn once.
function M.pedestrian()
  local finds = { "nothing", "nothing", "nothing", "nothing", "nothing", "nothing", "drugs", "knife", "stolen phone" }
  local p = {
    find = finds[math.random(#finds)],
    wanted = math.random() < 0.06,
    drunk = math.random() < 0.12,
    no_id = math.random() < 0.1,
  }
  local hiding = p.find ~= "nothing" or p.wanted
  p.mood = hiding and (math.random() < 0.7 and "nervous" or "hostile") or (math.random() < 0.7 and "calm" or "annoyed")
  p.honest = math.random() < (hiding and 0.3 or 0.95)
  return p
end

function M.answer_ped(p, q)
  local hiding = p.find ~= "nothing" or p.wanted
  if q == "where" then
    if hiding then return pick({ "Nowhere. Just walking.", "Why? Is that illegal now?", "Home. I think." }) end
    return pick({ "Home from work.", "To the bakery.", "To the bus stop.", "Meeting a friend for coffee.", "Walking the long way home." })
  elseif q == "id" then
    if p.no_id then return pick({ "I left it at home, sorry.", "No, I don't carry it." }) end
    if p.wanted and not p.honest then return pick({ "No. Do I need it?", "Not on me." }), "no_id" end
    return pick({ "Yes, here you go.", "Sure, one second." })
  elseif q == "drink" then
    if p.drunk then
      if not p.honest then return pick({ "No! Just tired.", "Nothing, officer." }), "sober" end
      return pick({ "A few beers with friends.", "Some wine. I'm walking, though!" })
    end
    return pick({ "No.", "No, nothing." }), "sober"
  elseif q == "pockets" then
    if p.find ~= "nothing" then
      if not p.honest then return pick({ "No.", "Nothing. Can I go now?", "Just my keys." }), "clean" end
      return "I've got a " .. p.find .. " on me."
    end
    return pick({ "My phone and my wallet.", "Just my keys.", "No, nothing." }), "clean"
  elseif q == "why" then
    if hiding then return pick({ "I didn't look away.", "I don't like the police, that's all.", "...No reason." }) end
    return pick({ "Did I? I didn't notice you.", "I was looking at my phone." })
  end
  return "..."
end

return M
