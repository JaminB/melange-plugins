-- UI: the badges, the autopilot marker and the owner's notice. Run by run_tests.py at the plugin folder.
local H = require("harness")

local drawn, texts
local function load(turn)
  local w, m, ns = H.load(function(w, m)
    texts = {}
    w.draw = {on = function(stage, fn) if stage == "hud" then drawn = fn end end, textSize = function(s, n) return #s * n / 2, n end,
      hudRects = function(r, c) H.check(#r == 4 and type(c) == "number", "one rect") return true end,
      hudTris = function() end,
      hudText = function(x, y, s) texts[#texts + 1] = s end}
    w.render = {windowSize = function() return 1280, 720 end, worldToScreen = function() end}
    w.game.teams = function()
      return {{slot = 0, name = "Human", ai = false, alliance = 0}, {slot = 1, name = "House Varkesh", ai = true, alliance = 1},
              {slot = 2, name = "House Ordellan", ai = true, alliance = 2}}
    end
    m.notes.mentat = {["team.1"] = {persona = "fremen", level = 3, seed = 1}, ["team.2"] = {persona = "neutral", level = 6, seed = 2}}
    m.turn = turn
  end)
  m.advance(2)
  return w, m, ns
end
local function has(s)
  for _, t in ipairs(texts) do if t:find(s, 1, true) then return true end end
  return false
end

-- badges on every machine; a spectator sees no notice
do
  local _, mock = load({index = 3, team = 1, ai = true, mine = false, phase = "play"})
  drawn()
  H.check(has("MENTAT CPU 3 Fremen") and has("MENTAT God"), "badges: " .. table.concat(texts, " | "))
  H.check(not has("thinking") and not has("locked"), "no notice on a spectator")
  H.check(#mock.logsOf("error") == 0, "no error")
end

-- a team played from a phone is a person's: no Mentat, no level
do
  local _, mock, ns = load({index = 3, team = 1, ai = true, mine = false, phase = "play"})
  H.check(ns.UI.badge{persona = "companion", level = 1} == "Phone", "the phone's badge")
  H.check(ns.UI.badge{persona = "neutral", level = 6} == "MENTAT God", "a Mentat's")
end

-- the owner: thinking, then playing, with the lock notice
do
  local _, mock, ns = load({index = 3, team = 1, ai = true, mine = false, pilot = true, phase = "play"})
  drawn()
  H.check(has("House Varkesh is thinking...") and has("locked while House Varkesh plays"), "owner: thinking and locked")
  H.check(#mock.logsOf("error") == 0, "no error")
end

-- the autopilot marker: set by the turn event on every machine, cleared by a turn without the flag
do
  local _, mock, ns = load({index = 4, team = 2, ai = true, mine = false, phase = "play"})
  mock.emit("melange.turn", {index = 4, team = 2, ai = true, fallback = true})
  texts = {}
  drawn()
  H.check(has("AUTOPILOT") and ns.UI.fallback()[2], "autopilot shown")
  mock.emit("melange.turn", {index = 5, team = 2, ai = true})
  texts = {}
  drawn()
  H.check(not has("AUTOPILOT"), "and gone when the team plays again")
  mock.emit("melange.turn", {index = 6, team = 2, ai = true, fallback = true})
  mock.emit("melange.match.end", {})
  texts = {}
  drawn()
  H.check(not has("AUTOPILOT"), "a new match starts clean")
end

-- the owner in a fallback turn is told, and still locked
do
  local _, mock = load({index = 4, team = 2, ai = true, pilot = true, fallback = true, phase = "play"})
  drawn()
  H.check(has("House Ordellan is on autopilot") and has("locked"), "owner in the fallback")
end

-- a phone team's turn on the machine that plays it: stage and level only
do
  local _, mock, ns = load({index = 3, team = 1, ai = true, mine = false, pilot = true, phase = "play"})
  local T = {index = 3, team = 1, worm = 4, key = ns.REMOTE.key(3), phone = true}
  mock.notes.mentat["team.1"] = {persona = "companion", level = 3, seed = 1}
  mock.emit("melange.turn", {index = 3, team = 1, worm = 4, ai = true, pilot = true})
  ns.REMOTE.begin(T)
  local function shows(s) texts = {} drawn() return has(s) end
  H.check(shows("House Varkesh: choosing a plan") and has("locked while House Varkesh plays"), "planning: " .. table.concat(texts, " | "))
  H.check(ns.REMOTE.order({turn = T.key, weapon = "kWeaponBazooka"}).ok, "order")
  local st = ns.REMOTE.stage(1)
  H.check(ns.UI.stageText{stage = "puzzle", msLeft = 33100} == "solving the puzzle, 0:34", "the puzzle's clock rounds up")
  H.check(ns.UI.stageText{stage = "puzzle", msLeft = 125000} == "solving the puzzle, 2:05", "minutes")
  H.check(shows("solving the puzzle, "), "puzzle shown")
  H.check(not has("Bazooka") and not has("kWeapon"), "never the weapon")
  H.check(ns.REMOTE.answer({turn = T.key, level = 5}).ok, "answer")
  H.check(shows("House Varkesh: Level 5!"), "level")
  ns.REMOTE.acting(T, 0)
  H.check(shows("House Varkesh: Below zero!"), "below zero")
  H.check(ns.UI.stageText{stage = "level", level = 1, answered = false} == "out of time, level 1", "out of time")
  local V = {index = 5, team = 1, worm = 4, key = ns.REMOTE.key(5), phone = true}
  ns.REMOTE.finish(T)
  mock.emit("melange.turn", {index = 5, team = 1, worm = 4, ai = true, pilot = true})
  ns.REMOTE.begin(V)
  ns.REMOTE.acting(V, 1)
  H.check(shows("House Varkesh: out of time, level 1") and not has("Level 1!"), "unanswered: " .. table.concat(texts, " | "))
  H.check(#mock.logsOf("error") == 0, "no error")
end

-- no computer team: nothing drawn
do
  local _, mock = load({index = 1, team = 0, phase = "play"})
  mock.notes.mentat = {}
  drawn()
  H.check(#texts == 0, "nothing without computer teams")
end
H.finish("ui")
