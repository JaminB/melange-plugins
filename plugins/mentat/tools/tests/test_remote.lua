-- REMOTE, the phone's side of a turn (Melange docs/phone-protocol.md): the four web methods' checks, what they store and
-- publish, the options search on a recorded world, and the way to a chosen point. EXEC's part is in test_exec.lua.
local H = require("harness")
local check = H.check

local function vec(x, z) return {x = x, y = 50, z = z or 0} end

-- A match of a phone team (2) against team 0; team 3 is another machine's computer.
local function match()
  local g = {turnMs = 120000, left = 90000, serial = nil}
  local wum, mock, ns = H.load(function(w, m)
    m.registry.mods = {}
    m.notes.mentat = {["team.2"] = {persona = "companion", level = 3, seed = 7}, ["team.3"] = {persona = "reaver", level = 3, seed = 1}}
    m.worms = {
      {slot = 0, team = 0, alive = true, health = 100, pos = vec(300)},
      {slot = 1, team = 0, alive = false, health = 0, pos = vec(200)},
      {slot = 8, team = 2, alive = true, health = 100, pos = vec(0)},
      {slot = 9, team = 2, alive = true, health = 100, pos = vec(40)},
    }
    w.game.match = function() return {turnMs = g.turnMs, turnMsLeft = g.left, turnsStarted = 4, matchSerial = g.serial} end
    w.game.ammo = function() return {kWeaponBazooka = -1, kWeaponGrenade = 2, kWeaponDynamite = 0, kUtilitySkipGo = -1} end
  end)
  g.wum, g.mock, g.ns = wum, mock, ns
  g.R = ns.REMOTE
  function g.call(name, p) return mock.methods["mod.mentat." .. name](p or {}) end
  function g.turn(index, team, more)
    mock.turn = {index = index, team = team, worm = team * 4, phase = "intro"}
    local e = {index = index, team = team, worm = team * 4, ai = team >= 2, pilot = team == 2}
    for k, v in pairs(more or {}) do e[k] = v end
    mock.emit("melange.turn", e)
    return {index = index, team = team, worm = team * 4, key = ns.REMOTE.key(index), phone = true}
  end
  function g.published(kind)
    local out
    for _, m in ipairs(mock.published) do if m.kind == kind then out = m end end
    return out
  end
  return g
end

local function is(reply, ok, code) return reply.ok == ok and reply.code == code end

-- the methods, the key, the state outside a turn
do
  local g = match()
  for _, n in ipairs{"state", "options", "order", "answer"} do check(g.mock.methods["mod.mentat." .. n], "method " .. n) end
  local s = g.call("state")
  check(s.v == 1 and s.turn == nil and s.phase == "waiting" and s.yours == false and s.team == 2, "no turn yet")
  g.mock.emit("melange.match.start", {})
  g.turn(1, 0)
  s = g.call("state")
  check(s.turn == "1:1" and s.phase == "waiting" and not s.yours and s.worm == nil and s.msLeft == 120000, "a person's turn: " .. s.turn)
  g.mock.turn.phase = "play"
  check(g.call("state").msLeft == 90000, "the clock, once play has started")
  g.serial = 41
  check(g.R.key(3) == "41:3", "the game's own match serial where it gives one")
  local R = g.ns.REMOTE
  check(R.walkLimit(1) == 250 and R.walkLimit(6) == 1000 and R.walkLimit(3) > R.walkLimit(2), "the walk grows with the level")
  check(R.stopAt(120000) == 25000 and R.stopAt(30000) == 15000 and R.stopAt(0) == 25000, "when the wait ends")
end

-- the turn of a phone team: not-yours, checks, storing, the answer
do
  local g = match()
  local other = g.turn(1, 0)
  check(is(g.call("order", {turn = other.key, weapon = "kWeaponBazooka", target = 0}), false, "not_your_turn"), "order in another's turn")
  check(is(g.call("answer", {turn = other.key, level = 3}), false, "not_your_turn"), "answer in another's turn")
  check(g.call("options", {turn = other.key}).code == "not_your_turn", "options in another's turn")

  local T = g.turn(5, 2)
  check(g.call("order", {turn = T.key, weapon = "kWeaponBazooka"}).ok, "an order in the turn's first frames")
  g.R.begin(T)
  check(g.call("state").order.weapon == "kWeaponBazooka", "is kept")
  g = match()
  g.turn(1, 0)
  other = {key = g.ns.REMOTE.key(1)}
  T = g.turn(5, 2)
  g.R.begin(T)
  local s = g.call("state")
  check(s.yours and s.phase == "ordering" and s.worm == 8 and s.team == 2 and s.level == nil and s.order == nil, "ordering")
  check(g.published("turn").phase == "ordering" and g.published("turn").yours, "published")
  check(is(g.call("answer", {turn = "0:4", level = 3}), false, "stale_turn"), "a stale answer")
  check(is(g.call("answer", {turn = "next", level = 3}), false, "stale_turn"), "no answer to a turn to come")
  check(is(g.call("order", {turn = "0:4", weapon = "kWeaponBazooka"}), false, "stale_turn"), "a stale order")
  check(is(g.call("order", {turn = "7:9"}), false, "stale_turn"), "another match's")
  for _, bad in ipairs{0, 7, 2.5, "3", -1} do
    check(is(g.call("answer", {turn = T.key, level = bad}), false, "bad_level"), "level " .. tostring(bad))
  end
  for _, w in ipairs{"kWeaponNothing", "kUtilitySkipGo", "kWeaponFlood", "kUtilityGirder", "kWeaponDynamite", 4, string.rep("k", 80)} do
    check(is(g.call("order", {turn = T.key, weapon = w}), false, "bad_weapon"), "weapon " .. tostring(w))
  end
  for _, t in ipairs{1, 8, 9, 30, -1, 2.5, "0"} do
    check(is(g.call("order", {turn = T.key, weapon = "kWeaponBazooka", target = t}), false, "bad_target"), "target " .. tostring(t))
  end
  for _, d in ipairs{{1, 2}, {1, 2, "3"}, {1, 2, 0 / 0}, {1, 2, math.huge}, "here"} do
    check(is(g.call("order", {turn = T.key, dest = d}), false, "bad_target"), "dest")
  end
  check(g.call("state").order == nil, "nothing refused is stored")

  local o = {turn = T.key, dest = {100, 50, 0}, weapon = "kWeaponGrenade", target = 0}
  check(is(g.call("order", o), true, "ok"), "an order")
  check(is(g.call("order", o), true, "duplicate"), "the same again")
  local back = g.call("state").order
  check(back.weapon == "kWeaponGrenade" and back.target == 0 and back.dest[1] == 100 and back.turn == T.key, "echoed")

  -- the options, and then orders are held to them
  local reply = g.call("options", {turn = T.key})
  check(reply.ready == false and #reply.weapons == 0 and reply.worm == 8, "not ready yet")
  g.R.setOptions(T.key, {{name = "kWeaponHolyHandGrenade", key = "HolyHandGrenade", ammo = 1, targets = {0}}})
  reply = g.call("options", {turn = T.key})
  check(reply.ready and reply.weapons[1].id == "kWeaponHolyHandGrenade" and reply.weapons[1].name == "Holy Hand Grenade"
    and reply.weapons[1].ammo == 1 and reply.weapons[1].targets[1] == 0, "options: " .. tostring(reply.weapons[1].name))
  check(g.published("options").turn == T.key and g.published("options").ready, "options published")
  check(is(g.call("order", {turn = T.key, weapon = "kWeaponBazooka", target = 0}), false, "bad_weapon"), "not among the options")
  g.R.setOptions("0:1", {})
  check(g.call("options", {turn = T.key}).weapons[1], "another turn's search changes nothing")

  g.R.playing()
  check(g.call("state").msLeft == 90000, "playing")
  check(is(g.call("answer", {turn = T.key, level = 4}), true, "ok") and g.R.answered(T) == 4, "answered")
  check(is(g.call("answer", {turn = T.key, level = 4}), true, "duplicate"), "resent")
  check(is(g.call("answer", {turn = T.key, level = 6}), false, "duplicate") and g.R.answered(T) == 4, "no second answer")
  local order = g.R.acting(T, 4)
  check(order == nil or order.weapon == nil, "a weapon the options never had is dropped")
  check(g.call("state").phase == "acting" and g.call("state").level == 4, "acting")
  check(is(g.call("order", o), false, "too_late"), "an order after the answer")

  T.governed, T.arrived, T.fired, T.reason = 4, true, "kWeaponBazooka", "ok"
  g.R.finish(T)
  g.R.finish(T)
  s = g.call("state")
  check(s.phase == "done" and s.result.turn == T.key and s.result.fired == true and s.result.weapon == "kWeaponBazooka"
    and s.result.arrived == true and s.result.reason == "ok" and s.result.level == 4, "the result")
  check(g.published("result").turn == T.key, "result published")
  g.turn(6, 0)
  s = g.call("state")
  check(s.result.turn == T.key and s.phase == "waiting", "the last result is still there for a client that was away")
end

-- an order before its turn: stored, and checked again when the turn starts
do
  local g = match()
  g.turn(1, 0)
  check(is(g.call("order", {turn = "next", weapon = "kWeaponNothing"}), false, "bad_weapon"), "checked as far as can be")
  check(is(g.call("order", {turn = "next", weapon = "kWeaponGrenade", target = 0, dest = {1, 2, 3}}), true, "ok"), "next")
  local T = g.turn(2, 2)
  g.R.begin(T)
  local o = g.call("state").order
  check(o and o.weapon == "kWeaponGrenade" and o.target == 0, "waiting for the turn")
  g.turn(3, 0)
  check(is(g.call("order", {turn = "0:6", weapon = "kWeaponBazooka", target = 0}), true, "ok"), "a numbered turn to come")
  g.mock.worms[1].alive = false                       -- its target dies in between
  T = g.turn(6, 2)
  g.R.begin(T)
  o = g.call("state").order
  check(o and o.weapon == "kWeaponBazooka" and o.target == nil, "the dead target is dropped")
  g.turn(7, 0)
  g.call("order", {turn = "0:8", weapon = "kWeaponBazooka"})
  T = g.turn(10, 2)                                   -- turn 8 was never this team's
  g.R.begin(T)
  check(g.call("state").order == nil, "an order for a turn that passed is forgotten")
  g.mock.emit("melange.match.end", {})
  check(g.call("state").turn == nil and g.call("state").result == nil, "the match's end forgets")
end

-- another machine's phone team is not this one's
do
  local g = match()
  g.mock.turn = {index = 1, phase = "intro"}
  g.mock.emit("melange.turn", {index = 1, team = 2, worm = 8, ai = true, pilot = false})
  local s = g.call("state")
  check(s.team == nil and not s.yours, "no controller here")
end

-- the way to a chosen point: the nearest the level reaches
do
  local ns = select(3, H.load())
  local nodes = {}
  for i = 1, 41 do nodes[i] = {(i - 1) * 30, 50, 0, 0} end
  local links = {}
  for i = 1, 40 do links[i] = {i, i + 1, "walk", 500} end
  local g = ns.NAV.index({cell = 30, nodes = nodes, links = links}, function() end)
  local function toward(level, x, z, at)
    local world = {nav = g, water = 0, me = {pos = vec(at or 0)}, pause = function() end}
    return ns.MOVE.toward(world, ns.LEVELS.get(level), vec(x, z), ns.REMOTE.walkLimit(level), 60000)
  end
  local s = toward(6, 600)
  check(s.kind == "walk" and s.pos.x == 600 and s.path[#s.path] == s.node and #s.kinds == #s.path, "reached: " .. s.pos.x)
  check(toward(1, 600).pos.x == 240, "level 1 goes 250 units at most: " .. toward(1, 600).pos.x)
  check(toward(6, 5000).pos.x == 990, "level 6 goes 1000 at most: " .. toward(6, 5000).pos.x)
  s = toward(6, 310, 200)
  check(s.pos.x == 300, "a point off the graph: the nearest node")
  check(toward(6, 0).kind == "here" and toward(6, -500).kind == "here", "nowhere nearer: stays")
  check(ns.MOVE.toward({nav = nil, me = {pos = vec(0)}}, ns.LEVELS.get(6), vec(9), 1000, 60000).kind == "here", "no graph yet: stays")
end

-- the options on a recorded world, and every listed pair is one the planner then plays
do
  local PW = require("plan_world")
  local ns = PW.plugin()
  local total, pairs_, worlds = 0, 0, {1, 5, 9, 17}
  local most, frames = 0, 0
  for _, i in ipairs(worlds) do
    local w = PW.world(i)
    for _, n in ipairs{"kWeaponBazooka", "kWeaponGrenade", "kWeaponShotgun", "kWeaponDynamite", "kWeaponFlood", "kUtilitySkipGo"} do
      w.ammo[n] = 3
    end
    local worst = 0
    local list, slices = PW.run(function() return ns.PLAN.options(w, {level = 6, persona = "companion", seed = 1}) end,
      function(co)
        local n = 0
        debug.sethook(co, function() if not PW.inLand then n = n + 1000 end worst = math.max(worst, n) end, "", 1000)
      end)
    most, frames = math.max(most, worst), math.max(frames, slices / 5)
    check(slices > 1, "the search gives up the frame")
    local enemy = {}
    for _, e in ipairs(w.enemies) do enemy[e.slot] = true end
    local bazooka
    for _, e in ipairs(list) do
      check(e.name ~= "kWeaponFlood" and e.name ~= "kUtilitySkipGo", "not aimed at an enemy: " .. e.name)
      check(#e.targets > 0 and e.ammo ~= 0, e.name .. ": targets and ammo")
      for _, slot in ipairs(e.targets) do
        check(enemy[slot], e.name .. " at an enemy")
        total = total + 1
      end
      bazooka = bazooka or (e.name == "kWeaponBazooka" and e)
    end
    if bazooka then
      local again = PW.world(i)
      again.ammo.kWeaponBazooka = 3
      local slot = bazooka.targets[1]
      local p = PW.run(function()
        return ns.PLAN.decide(again, {level = 6, persona = "companion", seed = 1,
          force = {weapon = "kWeaponBazooka", target = slot, order = true}})
      end)
      check(p.kind == "attack" and p.item == "kWeaponBazooka" and p.target.slot == slot and not (p.score > 500),
        "the listed pair is played, with no test bonus: " .. ns.PLAN.text(p))
      pairs_ = pairs_ + 1
    end
  end
  check(total > 0 and pairs_ > 0, "something to choose: " .. total .. " pairs")
  check(most < 250000, "a slice is well inside a call's 500000 instructions: " .. most)
  print(string.format("options: %d pairs over %d worlds, at most %d instructions a slice and %.0f frames", total, #worlds, most, frames))
end

H.finish("remote")
