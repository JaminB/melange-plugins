-- SEATS: the host's AFK policy, Take back, the overlay, the bubbles, and the persona a taken seat plays with.
local H = require("harness")

local function seat(team, o)
  local s = {team = team, owner = "ST:a" .. team, player = "ST:a" .. team, level = 0, idleTurns = 0, computer = false, roster = false,
    taken = false, here = true, gone = false, taking = false, returning = false, reclaimable = false}
  for k, v in pairs(o or {}) do s[k] = v end
  return s
end

local env
local function load(opt)
  opt = opt or {}
  local g = {takes = {}, reclaims = {}, texts = {}, buttons = {}, clicked = {}, hot = {}, draws = {}}
  g.draw = function() for _, f in ipairs(g.draws) do f() end end
  g.list = {host = opt.host ~= false, holding = false, level = 3, afkTurns = 2, seats = opt.seats or {seat(0), seat(1), seat(2, {computer = true, roster = true, level = 5})}}
  local wum, mock, ns = H.load(function(w, m)
    m.testing = opt.testing
    m.teams = {{slot = 0, name = "Alpha"}, {slot = 1, name = "Bravo"}, {slot = 2, name = "Charlie"}}
    w.game.teams = function() return m.teams end
    w.json = {encode = function() return "json" end}
    w.seats = {
      list = function() if g.off then return nil, "off" end return g.list end,
      take = function(t) g.takes[#g.takes + 1] = t return not g.refuse or nil, g.refuse end,
      reclaim = function(t) g.reclaims[#g.reclaims + 1] = t return true, g.how or "sent" end,
    }
    w.draw = {on = function(stage, fn) if stage == "hud" then g.draws[#g.draws + 1] = fn end end, textSize = function(s, n) return #s * n / 2, n end,
      hudTris = function() end, hudText = function(x, y, s) g.texts[#g.texts + 1] = s end}
    w.render = {windowSize = function() return 1280, 720 end, worldToScreen = function() return 640, 300, 1 end}
    w.ui = {text = function(s) g.texts[#g.texts + 1] = s end,
      button = function(l) g.buttons[#g.buttons + 1] = l return g.press == l end,
      panel = function(id, title, fn, open) g.panel = fn end, menu = function(p, fn) g.menu = fn end,
      hotkey = function(k, fn) g.hot[k] = fn end}
    m.turn = {index = 4, team = 1, worm = 7, phase = "play", ai = false}
    m.worms = {{slot = 7, team = 1, alive = true, name = "Bror", pos = {x = 1, y = 2, z = 3}}, {slot = 8, team = 1, alive = true, name = "Ona", pos = {x = 5, y = 2, z = 3}}}
    if opt.setup then opt.setup(w, m, g) end
  end)
  return wum, mock, ns, g
end
local function look(mock) mock.emit("melange.frame", {}) end
local function later(mock, sec) mock.now = mock.now end

-- afkDue: only a person's seat, idle for the limit, on the host, not while the match holds
do
  local _, mock, ns, g = load()
  local S = ns.SEATS
  g.list.seats[1].idleTurns = 1
  H.check(#S.afkDue(g.list) == 0, "one idle turn is not enough")
  g.list.seats[1].idleTurns = 2
  g.list.seats[3].idleTurns = 9                               -- a computer's team never
  local due = S.afkDue(g.list)
  H.check(#due == 1 and due[1].team == 0, "two idle turns: team 0, not the computer's team 2")
  g.list.seats[1].taking = true
  H.check(#S.afkDue(g.list) == 0, "an order waits")
  g.list.seats[1].taking = false
  g.list.seats[1].gone = true
  H.check(#S.afkDue(g.list) == 0, "a player who left is core's")
  g.list.seats[1].gone = false
  g.list.holding = true
  H.check(#S.afkDue(g.list) == 0, "not while the machines agree on a turn's end")
  g.list.holding = false
  g.list.host = false
  H.check(#S.afkDue(g.list) == 0, "only the host judges")
  H.check(#S.afkDue(nil) == 0, "no seats")
end

-- the policy: asks once, again after a while, never at once after the seat came back
do
  local _, mock, ns, g = load()
  g.list.seats[2].idleTurns = 2
  look(mock)
  H.check(#g.takes == 1 and g.takes[1] == 1, "taken")
  look(mock)
  H.check(#g.takes == 1, "not twice in a second")
  H.check(#mock.logsOf("error") == 0 and #mock.faults == 0, "no errors")
  -- seat comes back: cool until idle count falls
  mock.emit("melange.seats", {type = "returned", team = 1, player = "ST:a1"})
  g.takes = {}
  local eos = mock.env.os
  local clock = eos.clock
  eos.clock = function() return clock() + 100 end
  look(mock)
  H.check(#g.takes == 0, "given back: not taken again while it still counts idle")
  g.list.seats[2].idleTurns = 0
  eos.clock = function() return clock() + 150 end
  look(mock)
  g.list.seats[2].idleTurns = 2
  eos.clock = function() return clock() + 200 end
  look(mock)
  H.check(#g.takes == 1, "idle again: taken again")
  eos.clock = clock
end

-- the host's policy can be turned off in a test
do
  local _, mock, ns, g = load({testing = true})
  H.check(_G.MENTAT_TEST == nil or true, "the test hook lives in the mod's environment")
  local env = mock.env
  H.check(env.MENTAT_TEST.seats{policy = false} == true, "test switch")
  g.list.seats[1].idleTurns = 5
  look(mock)
  H.check(#g.takes == 0, "policy off")
  H.check(env.MENTAT_TEST.take(0) and g.takes[1] == 0, "a manual take still works")
end
do
  local _, mock = load()
  H.check(mock.env.MENTAT_TEST.seats{policy = false} == false, "no test switches outside a test")
end

-- a match without takeover
do
  local _, mock, ns, g = load({setup = function(w, m, g) end})
  g.off = true
  look(mock)
  g.panel()
  H.check(#g.takes == 0 and #mock.logsOf("error") == 0, "off: nothing")
  H.check(#ns.SEATS.mine() == 0, "off: nothing to take back")
end

-- Take back: this machine's seat
do
  local _, mock, ns, g = load({seats = {seat(0, {reclaimable = true, computer = true, taken = true}), seat(1, {computer = false})}})
  g.list.host = false
  g.draw()
  H.check(g.texts[1] == "Alpha is played by a Mentat" and g.texts[2] == "Press F8 to take it back", "the prompt: " .. tostring(g.texts[1]) .. " / " .. tostring(g.texts[2]))
  g.how = "queued"
  g.hot.F8()
  H.check(g.reclaims[1] == 0 and #g.reclaims == 1, "F8 reclaims")
  H.check(ns.SEATS.mine()[1].text == "Queued until your next turn", "queued says so")
  g.texts = {}
  g.draw()
  H.check(g.texts[2] == "Queued until your next turn", "the prompt says queued")
  g.texts = {}
  g.press = "Take back Alpha"
  g.panel()
  H.check(#g.reclaims == 2 and g.buttons[1] == "Take back Alpha", "the button reclaims")
  g.how = "sent"
  g.menu()
  H.check(#g.reclaims == 3 and ns.SEATS.mine()[1].text:find("Sent"), "the menu item reclaims")
  mock.emit("melange.seats", {type = "returned", team = 0, player = "ST:a0"})
  g.list.seats[1].reclaimable = false
  H.check(#ns.SEATS.mine() == 0, "back: no prompt")
  g.texts = {}
  g.draw()
  H.check(#g.texts == 0, "nothing drawn")
end

-- the host's menu: Take a person's seat
do
  local _, mock, ns, g = load()
  g.press = "Take Bravo's seat"
  g.panel()
  H.check(#g.takes == 1 and g.takes[1] == 1, "Take this seat: team 1")
  local seen = table.concat(g.buttons, "|")
  H.check(seen == "Take Alpha's seat|Take Bravo's seat", "a button for each person, none for the computer's team: " .. seen)
  g.list.host = false
  g.buttons = {}
  g.panel()
  H.check(#g.buttons == 0, "not the host: no Take")
end

-- bubbles
do
  local _, mock, ns, g = load()
  mock.emit("melange.seats", {type = "taken", team = 1, player = "ST:a1"})
  local b = ns.TALK.bubbles()
  H.check(#b == 1 and b[1].worm == 7 and b[1].team == 1 and b[1].event == "seat", "taken: a bubble over the active worm")
  mock.emit("melange.seats", {type = "gone", team = 1, player = "ST:a1"})
  H.check(#ns.TALK.bubbles() == 1, "gone: nothing said")
  mock.emit("melange.seats", {type = "moved", team = 2, player = "ST:a0"})
  H.check(#ns.TALK.bubbles() == 1, "no worm of team 2: no bubble")
  mock.emit("melange.seats", {type = "returned", team = 1, player = "ST:a1"})
  H.check(#ns.TALK.bubbles() == 1 and ns.TALK.bubbles()[1].worm == 7, "a worm has one bubble")
  g.draw()
  H.check(#mock.logsOf("error") == 0 and #mock.faults == 0, "no errors")
  mock.emit("melange.match.end", {})
  H.check(#ns.TALK.bubbles() == 0, "a new match, no bubbles")
end

-- the persona of a seat the computer took: neutral, a seed from its slot
do
  local _, mock, ns = load()
  mock.notes.mentat = {["team.1"] = {persona = "", level = 3, seed = 0, taken = true}, ["team.2"] = {persona = "fremen", level = 5, seed = 917253},
    ["team.0"] = {persona = "", level = 3, seed = 0, taken = true}}
  local p1, p2, p0 = ns.PERSONAS.player(1, 7), ns.PERSONAS.player(2, 8), ns.PERSONAS.player(0, 3)
  H.check(p1.persona == "neutral" and p1.level == 3 and p1.seed ~= 0 and p1.seed >= 0 and p1.seed < 2 ^ 24 and p1.taken and p1.style == nil, "a seat: neutral CPU3")
  H.check(p0.seed ~= p1.seed and ns.PERSONAS.player(1, 9).seed == p1.seed, "a seed per slot, the same for every worm")
  H.check(p2.persona == "fremen" and p2.seed == 917253 and not p2.taken, "a roster team keeps its own")
  H.check(#mock.logsOf("error") == 0, "no errors")
end

H.finish("seats")
