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
  for _, bad in ipairs{7, 2.5, "3", -1, -0.5} do    -- (0 is "below zero": test_exec)
    check(is(g.call("answer", {turn = T.key, level = bad}), false, "bad_level"), "level " .. tostring(bad))
  end
  for _, w in ipairs{"kWeaponNothing", "kUtilitySkipGo", "kWeaponFlood", "kUtilityGirder", "kUtilityJetpack", "kUtilityParachute", "kUtilityNinjaRope", "kWeaponDynamite", 4, string.rep("k", 80)} do
    check(is(g.call("order", {turn = T.key, weapon = w}), false, "bad_weapon"), "weapon " .. tostring(w))
  end
  check(not g.R.aimable(g.ns.KNOW.STOCK.kWeaponStarburst) and g.R.aimable(g.ns.KNOW.STOCK.kWeaponSentryGun), "no Starburst: it kills the worm that rides it")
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
  -- what a walk gets a shot for, as the search goes on
  local store = g.ns.SEEK.store{x = 0, y = 0, z = 0}
  local list = {{name = "kWeaponGrenade", key = "Grenade", ammo = 1, targets = {0}, here = {}}}
  g.R.setOptions(T.key, list, true, store)
  reply = g.call("options", {turn = T.key})
  check(reply.finds and reply.searched == nil and #reply.weapons[1].walk == 0 and #reply.weapons[1].none == 0, "not known yet")
  store.walk["kWeaponGrenade@0"], store.done, store.work = {stance = {}, level = 4}, true, 1
  g.R.setOptions(T.key, list, true, store)
  reply = g.call("options", {turn = T.key})
  check(reply.searched and reply.weapons[1].walk[1] == 0 and reply.weapons[1].walkLevel[1] == 4, "a walk, and its level")
  store.walk["kWeaponGrenade@0"] = false
  g.R.setOptions(T.key, list, true, store)
  check(g.call("options", {turn = T.key}).weapons[1].none[1] == 0, "or none")
  store.walk["kWeaponGrenade@0"] = nil        -- the search ended before it knew
  g.R.setOptions(T.key, list, true, store)
  reply = g.call("options", {turn = T.key})
  check(reply.searched and #reply.weapons[1].walk == 0 and #reply.weapons[1].none == 0, "not found is not the same as impossible")
  g.R.setOptions(T.key, {{name = "kWeaponHolyHandGrenade", key = "HolyHandGrenade", ammo = 1, targets = {0}}})
  g.R.setOptions("0:1", {})
  check(g.call("options", {turn = T.key}).weapons[1], "another turn's search changes nothing")

  g.R.playing()
  check(g.call("state").msLeft == 90000, "playing")
  check(is(g.call("answer", {turn = T.key, level = 4}), true, "ok") and g.R.answered(T) == 4, "answered")
  check(is(g.call("answer", {turn = T.key, level = 4}), true, "duplicate"), "resent")
  check(is(g.call("answer", {turn = T.key, level = 6}), false, "duplicate") and g.R.answered(T) == 4, "no second answer")
  local order = g.R.acting(T, 4)
  check(order.weapon == nil and order.gone == "weapon_gone", "a weapon the list no longer has is dropped, and said why")
  check(g.call("state").phase == "acting" and g.call("state").level == 4, "acting")
  check(is(g.call("order", o), false, "too_late"), "an order after the answer")

  T.governed, T.arrived, T.stops, T.fired, T.reason = 4, true, {true}, "kWeaponBazooka", "fallback_shot"
  T.asked, T.shot, T.closer = {weapon = "kWeaponGrenade", target = 0}, {item = "kWeaponBazooka", slot = 0, why = "reach"}, true
  g.R.finish(T)
  g.R.finish(T)
  s = g.call("state")
  check(s.phase == "done" and s.result.turn == T.key and s.result.fired == true and s.result.weapon == "kWeaponBazooka"
    and s.result.arrived == true and s.result.reason == "fallback_shot" and s.result.level == 4, "the result")
  check(s.result.asked.weapon == "kWeaponGrenade" and s.result.asked.target == 0 and s.result.target == 0 and s.result.why == "reach"
    and s.result.closer == true, "what was asked, what was shot at, and that it walked for it")
  check(g.published("result").turn == T.key, "result published")
  g.turn(6, 0)
  s = g.call("state")
  check(s.result.turn == T.key and s.phase == "waiting", "the last result is still there for a client that was away")
end

-- the rings on the phone's map: each level's walk, and the radius of a weapon's one blast (none for a gun, bomblets or a strike)
do
  local g = match()
  local shell = {IsAimedWeapon = true, IsPoweredWeapon = true, BasePower = 0.1, MaxPower = 0.6, WormDamageMagnitude = 50}
  local function with(t)
    local out = {}
    for k, v in pairs(shell) do out[k] = v end
    for k, v in pairs(t) do out[k] = v end
    return out
  end
  g.mock.weapons = {
    kWeaponGrenade = with{WormDamageRadius = 60.4, DetonatesOnExpiry = true},
    kWeaponDynamite = with{WormDamageRadius = 100, DetonatesOnExpiry = true},
    kWeaponClusterGrenade = with{WormDamageRadius = 40, DetonatesOnExpiry = true, NumBomblets = 5, BombletWeaponName = "kWeaponClusterBomblet"},
    kWeaponClusterBomblet = with{WormDamageRadius = 40, DetonatesOnLandImpact = true},
    kWeaponShotgun = {IsAimedWeapon = true, NumberOfBullets = 2, Range = 2000, WormDamageMagnitude = 25, WormDamageRadius = 10},
    kWeaponAirstrike = with{WormDamageRadius = 50, DetonatesOnLandImpact = true},
    kWeaponBazooka = with{WormDamageRadius = 0, DetonatesOnLandImpact = true},
  }
  local R = g.R
  check(R.blast("kWeaponGrenade") == 60 and R.blast("kWeaponDynamite") == 100, "one blast: its radius, in whole units")
  check(R.blast("kWeaponClusterGrenade") == nil and R.blast("kWeaponShotgun") == nil and R.blast("kWeaponAirstrike") == nil,
    "no ring for bomblets, a gun or a strike")
  check(R.blast("kWeaponBazooka") == nil and R.blast("kWeaponNothing") == nil, "nor for no blast, or an item not known")
  local T = g.turn(5, 2)
  R.begin(T)
  R.setOptions(T.key, {{name = "kWeaponGrenade", key = "Grenade", ammo = 2, targets = {0}},
    {name = "kWeaponShotgun", key = "Shotgun", ammo = 1, targets = {0}}})
  local reply = g.call("options", {turn = T.key})
  check(reply.weapons[1].blast == 60 and reply.weapons[2].blast == nil, "the options carry the blast: " .. tostring(reply.weapons[1].blast))
  check(#reply.reach == 6 and reply.reach[1] == 250 and reply.reach[6] == 1000 and reply.reach[3] == R.walkLimit(3),
    "and each level's walk")
  check(g.published("options").reach[6] == 1000, "published too")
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

-- a fallback turn is the game AI's: nothing is taken from the phone, and the turn is told as not yours
do
  local g = match()
  local T = g.turn(1, 2, {fallback = true})
  local s = g.call("state")
  check(s.team == 2 and not s.yours and s.phase == "waiting", "a fallback turn: " .. tostring(s.phase))
  check(is(g.call("answer", {turn = T.key, level = 3}), false, "not_your_turn"), "no answer to it")
  check(g.published("turn") and g.published("turn").turn == T.key, "and it is published")
end

-- online every computer's team reads as not local: `pilot` names this machine's, before its first turn too
do
  for _, here in ipairs{true, false} do
    local g = match()
    g.wum.game.teams = function() return {{slot = 0, ["local"] = true}, {slot = 2, ["local"] = false, pilot = here or nil}} end
    check(g.call("state").team == (here and 2 or nil), "the phone team of this machine, online: " .. tostring(here))
  end
end

-- several phone teams on this machine (section 15): who is who, whose turn, and nothing of one team's in another's turn
local function seats(teams)
  local g = match()
  for _, k in ipairs(teams) do
    g.mock.notes.mentat["team." .. k] = {persona = "companion", level = 1, seed = k}
    if k ~= 2 then g.mock.worms[#g.mock.worms + 1] = {slot = k * 4, team = k, alive = true, health = 100, pos = vec(k * 50)} end
  end
  function g.play(index, team, how)          -- a phone team's turn, played to its end
    local T = g.turn(index, team, {pilot = true})
    g.R.begin(T)
    if how then how(T) end
    g.R.acting(T, 3)
    T.governed, T.reason = 3, "ok"
    g.R.finish(T)
    return T
  end
  function g.phones() return table.concat(g.call("state").phones, " ") end
  return g
end
do
  -- one phone team: what an old helper reads is as it was
  local g = match()
  local s = g.call("state")
  check(s.team == 2 and #s.phones == 1 and s.phones[1] == 2 and s.turnTeam == nil and s.results == nil, "one phone team")
  g.turn(1, 0)
  s = g.call("state")
  check(s.team == 2 and s.turnTeam == 0 and not s.yours, "a person's turn: whose")
  check(g.published("turn").team == 2 and g.published("turn").turnTeam == 0, "published too")
  check(is(g.call("order", {turn = "next", team = 2, weapon = "kWeaponGrenade"}), true, "ok"), "named, though there is only one")
  check(is(g.call("order", {turn = "next", weapon = "kWeaponGrenade"}), true, "duplicate"), "or not: the same order")
  g.R.begin(g.turn(2, 2))
  check(g.call("state").order.weapon == "kWeaponGrenade", "and kept")

  -- no phone team known yet
  g = match()
  g.mock.notes.mentat = {}
  s = g.call("state")
  check(s.team == nil and #s.phones == 0, "none yet")
  check(is(g.call("order", {turn = "next", team = 2, weapon = "kWeaponGrenade"}), false, "not_your_turn"), "a team that is none")
  check(g.call("order", {turn = "next", weapon = "kWeaponGrenade"}).ok, "for whoever it will be")
  g.R.begin(g.turn(1, 2))
  check(g.call("state").order.weapon == "kWeaponGrenade", "the only one")
  g = match()
  g.mock.notes.mentat = {}
  g.call("order", {turn = "next", weapon = "kWeaponGrenade"})
  for _, k in ipairs{2, 3} do g.mock.notes.mentat["team." .. k] = {persona = "companion"} end
  g.R.begin(g.turn(1, 2))
  check(g.call("state").order == nil, "but nobody's when there are two")
end
do
  -- two: the turns go round, person by person, with a computer's between
  local g = seats{2, 3}
  check(g.phones() == "2 3" and g.call("state").team == 2, "two phone teams: the first is next")
  g.turn(1, 0)
  check(is(g.call("order", {turn = "next", team = 3, weapon = "kWeaponGrenade", target = 0}), true, "ok"), "the second's next order")
  check(is(g.call("order", {turn = "next", team = 2, weapon = "kWeaponBazooka", target = 12}), true, "ok"), "the first's, at the second")
  check(is(g.call("order", {turn = "next", team = 3, weapon = "kWeaponBazooka", target = 12}), false, "bad_target"), "not at its own worm")
  for _, bad in ipairs{0, 1, 5, 2.5, "3", -1, {}} do
    check(is(g.call("order", {turn = "next", team = bad, weapon = "kWeaponGrenade"}), false, "not_your_turn"), "no phone team: " .. tostring(bad))
  end
  local first = g.play(2, 2, function(T)
    local s = g.call("state")
    check(s.team == 2 and s.turnTeam == 2 and s.yours and s.order.target == 12, "the first's own order")
    check(g.published("turn").team == 2 and g.published("turn").turnTeam == 2, "its event")
    check(is(g.call("order", {turn = T.key, team = 3, weapon = "kWeaponGrenade"}), false, "not_your_turn"), "another team in this turn")
    check(is(g.call("order", {turn = T.key, team = 2, weapon = "kWeaponGrenade", target = 0}), true, "ok"), "this one")
    check(g.call("order", {turn = "next", weapon = "kWeaponBazooka", target = 0}).ok, "next, unnamed: the team whose turn it is")
    g.R.setOptions(T.key, {{name = "kWeaponGrenade", key = "Grenade", ammo = 2, targets = {0}}})
    check(g.published("options").team == 2 and g.call("options", {turn = T.key}).team == 2, "the options say their team")
    check(g.call("answer", {turn = T.key, level = 3}).ok, "its answer")
  end)
  local s = g.call("state")
  check(s.result.team == 2 and #s.results == 1 and s.results[1].team == 2 and g.published("result").team == 2, "its result")
  g.play(3, 3, function(T)
    s = g.call("state")
    check(s.team == 3 and s.worm == 12 and s.order.weapon == "kWeaponGrenade" and s.level == nil, "the second's own order")
    check(is(g.call("answer", {turn = first.key, level = 6}), false, "stale_turn"), "no answer to the first's turn")
    check(is(g.call("order", {turn = first.key, weapon = "kWeaponGrenade"}), false, "stale_turn"), "no order either")
    check(#g.call("options", {turn = T.key}).weapons == 0 and g.R.scouted(T) == nil, "nothing of the first's options or shots")
    check(g.R.stage(3).stage == "puzzle" and g.R.stage(2) == nil, "the PC screen tells of the second")
    g.call("order", {turn = "next", team = 2, weapon = "kWeaponBazooka", target = 0})
  end)
  s = g.call("state")
  check(s.result.team == 3 and #s.results == 2 and s.results[1].turn == first.key and s.results[2].team == 3, "both results, by slot")
  g.turn(4, 0)
  check(g.call("state").team == 2, "round to the first again")
  g.play(5, 2, function() check(g.call("state").order.weapon == "kWeaponBazooka", "the first's was kept through the second's turn") end)
  g.play(6, 3, function() check(g.call("state").order == nil, "an order is used once, by its own team") end)
  g.mock.emit("melange.match.end", {})
  check(g.call("state").results == nil, "the match's end forgets them")
end
do
  -- a missed turn never hands an order on; a numbered one is for its team; many of one team's push out no other's
  local g = seats{2, 3, 5}
  check(g.phones() == "2 3 5", "three")
  g.turn(1, 0)
  g.call("order", {turn = "next", team = 2, weapon = "kWeaponGrenade"})
  g.call("order", {turn = "0:9", team = 5, weapon = "kWeaponGrenade"})
  for i = 10, 30 do g.call("order", {turn = "0:" .. i, team = 3, weapon = "kWeaponBazooka"}) end
  g.turn(2, 2, {fallback = true})
  check(g.call("state").team == 2 and not g.call("state").yours, "the game's own AI plays the first's turn")
  g.play(3, 5, function() check(g.call("state").order == nil, "not the first's order") end)
  g.play(9, 3, function() check(g.call("state").order == nil, "nor the third's, though it was that turn's number") end)
  g.play(31, 2, function() check(g.call("state").order.weapon == "kWeaponGrenade", "it is still the first's") end)

  -- a team dies: the list stays as it was (it says who plays what), and it is not waited for
  g.turn(32, 2, {pilot = true})
  for _, w in ipairs(g.mock.worms) do if w.team == 3 then w.alive = false end end
  g.turn(33, 0)
  check(g.phones() == "2 3 5" and g.call("state").team == 2, "dead, and still in the list")
  g.turn(34, 4, {pilot = false})
  check(g.call("state").team == 5 and g.call("state").turnTeam == 4, "the next by slot")
  g.play(35, 2)
  g.turn(36, 1)
  check(g.call("state").team == 2, "from below")
  g.mock.notes.mentat["team.3"] = nil             -- whatever the notes say of it then
  check(g.phones() == "2 3 5", "also when nothing is noted of it any more")
  for _, w in ipairs(g.mock.worms) do if w.team == 2 then w.alive = false end end
  check(g.call("state").team == 5, "the one left")
  for _, w in ipairs(g.mock.worms) do w.alive = false end
  check(g.call("state").team == 2 and g.call("state").phones[3] == 5, "none left")

  -- a team of another machine is not in the list
  g = seats{2, 3}
  g.turn(1, 3, {pilot = false})
  check(g.phones() == "2", "another machine plays it")
end

-- orders with stops and move only: what is taken, what is refused
do
  local g = match()
  local T = g.turn(5, 2)
  g.R.begin(T)
  local two = {{100, 50, 0}, {200, 50, 0}}
  for _, bad in ipairs{{turn = T.key, fire = false}, {turn = T.key, fire = false, stops = {}}, {turn = T.key, stops = 3},
    {turn = T.key, stops = {{1, 2}}}, {turn = T.key, stops = {{1, 2, 3}, {1, 2, 3}, {1, 2, 3}, {1, 2, 3}}}} do
    check(is(g.call("order", bad), false, "bad_target"), "bad stops")
  end
  check(is(g.call("order", {turn = T.key, fire = false, stops = two, weapon = "kWeaponNothing", target = 99}), true, "ok"),
    "a move only names no weapon, whatever else came")
  local o = g.call("state").order
  check(o.fire == false and o.weapon == nil and o.target == nil and #o.stops == 2 and o.stops[2][1] == 200, "echoed as a move")
  check(is(g.call("order", {turn = T.key, fire = false, stops = two}), true, "duplicate"), "the same move again")
  check(is(g.call("order", {turn = T.key, fire = false, stops = {two[2], two[1]}}), true, "ok"), "the other order of stops is another")
  check(is(g.call("order", {turn = T.key, stops = two, weapon = "kWeaponGrenade", target = 0}), true, "ok"), "and back to an attack")
  check(g.call("state").order.fire == nil, "an attack order says nothing of fire")
  check(g.call("options", {turn = T.key}).stops == 3, "the options say how many stops")
end

-- the walk to the chosen points: reach, crates on the way, mines, drops
do
  local ns = select(3, H.load())
  -- a straight line along x, with a side branch at x = 300 going to z = 60
  local nodes, links = {}, {}
  for i = 1, 41 do nodes[i] = {(i - 1) * 30, 50, 0, 0} end
  for i = 1, 40 do links[i] = {i, i + 1, "walk", 500} end
  nodes[42], nodes[43] = {300, 50, 30, 0}, {300, 50, 60, 0}
  links[41], links[42] = {11, 42, "walk", 500}, {42, 43, "walk", 500}
  local g = ns.NAV.index({cell = 30, nodes = nodes, links = links}, function() end)
  local function tour(stops, opt)
    opt = opt or {}
    local world = {nav = g, water = 0, me = {pos = vec(opt.at or 0)}, crates = opt.crates or {}, mines = opt.mines or {},
      pause = function() end}
    local level = opt.level or 6
    return ns.MOVE.tour(world, ns.LEVELS.get(level), {stops = stops, budget = opt.budget or ns.REMOTE.walkLimit(level),
      maxMs = opt.maxMs or 60000})
  end
  local t = tour{vec(600)}
  check(#t == 1 and t[1].pos.x == 600 and t[1].path[#t[1].path] == t[1].node and #t[1].kinds == #t[1].path, "reached: " .. t[1].pos.x)
  check(tour({vec(600)}, {level = 1})[1].pos.x == 240, "level 1 goes 250 units at most")
  check(tour({vec(5000)})[1].pos.x == 990, "level 6 goes 1000 at most")
  check(tour({vec(310)}, {at = 200})[1].pos.x == 300, "a point off the graph: the nearest node")
  check(#tour{vec(0)} == 0 and #tour{vec(-500)} == 0, "nowhere nearer: stays")
  check(#ns.MOVE.tour({nav = nil, me = {pos = vec(0)}}, ns.LEVELS.get(6), {stops = {vec(9)}, budget = 1000, maxMs = 60000}) == 0,
    "no graph yet: stays")

  local beside = {{pos = vec(300, 60), kind = "crate"}}      -- 120 units of extra walk
  t = tour({vec(600)}, {crates = beside})
  check(#t == 2 and t[1].cratePos.z == 60 and t[2].pos.x == 600 and t[2].from == t[1].node and not t[2].cratePos,
    "a crate a little off the way, then the stop")
  check(#tour({vec(600)}, {crates = beside, budget = 650}) == 1, "not when the reach would not last to the stop")
  check(#tour({vec(330), vec(630)}, {crates = beside, budget = 700}) == 1, "nor when a later stop would not be reached")
  check(#tour({vec(600)}, {crates = beside, maxMs = 11000}) == 1, "nor when the clock would not allow it")
  check(#tour({vec(600)}, {crates = {{pos = vec(900, 0), kind = "crate"}}}) == 1, "a crate far beyond is left")
  t = tour({vec(300, 60)}, {crates = beside})
  check(#t == 1 and t[1].cratePos.z == 60, "a crate at the stop is what the stop is for")

  check(tour({vec(600)}, {mines = {vec(300)}})[1].pos.x == 240, "no nearer a mine than 60")
  check(tour({vec(600)}, {mines = {vec(300, 90)}})[1].pos.x == 600, "a mine aside is no bar")
  check(tour({vec(600)}, {at = 300, mines = {vec(270)}})[1].pos.x == 600, "it may walk away from one")

  -- a drop that hurts is no way down
  local low = ns.NAV.index({cell = 30, nodes = {{0, 400, 0, 0}, {30, 400, 0, 0}, {60, 100, 0, 0}},
    links = {{1, 2, "walk", 500}, {2, 3, "drop", 800}}}, function() end)
  local world = {nav = low, water = 0, me = {pos = {x = 0, y = 400, z = 0}}, crates = {}, mines = {}, pause = function() end}
  t = ns.MOVE.tour(world, ns.LEVELS.get(3), {stops = {{x = 60, y = 100, z = 0}}, budget = 500, maxMs = 60000})
  check(#t == 0 or t[#t].pos.y == 400, "stays up")
end

-- the walk to a phone's stops gives up the frame in time on the real maps, mines and all. Each slice of THINK is a call of its
-- own with 500000 instructions; a walk search that ran over died, its walk was nothing, and the worm fired from where it stood
-- (the tour asked whether each way into a node was beside a mine and charged nothing for it: up to 580000 in one slice).
do
  local PW = require("plan_world")
  local ns = PW.plugin()
  local most, tours, mined = 0, 0, 0
  for _, i in ipairs{16, 19, 35, 45} do
    local probe = PW.world(i)
    local g, me = probe.nav, probe.me.pos
    local function node(d)        -- the graph's node about d units away
      local best, bestD
      for _, n in ipairs(g.nodes) do
        local dd = math.abs(math.sqrt((n[1] - me.x) ^ 2 + (n[3] - me.z) ^ 2) - d)
        if not bestD or dd < bestD then best, bestD = n, dd end
      end
      return {x = best[1], y = best[2], z = best[3]}
    end
    if #probe.mines > 0 then mined = mined + 1 end
    for _, stops in ipairs{{node(300)}, {node(200), node(400), node(600)}} do
      local w = PW.world(i)
      local t = PW.run(function()
        return ns.MOVE.tour(w, ns.LEVELS.get(6), {stops = stops, budget = ns.REMOTE.walkLimit(6), maxMs = 40000})
      end, function(co)
        local n = 0
        debug.sethook(co, function() if not PW.inLand then n = n + 1000 end most = math.max(most, n) end, "", 1000)
      end)
      tours = tours + 1
      check(#t >= 1 and #t[#t].path > 0, "world " .. i .. ": a way towards the first stop")
    end
  end
  check(mined >= 3, "the worlds have mines: " .. mined)
  check(most < 250000, "a walk search's slice is well inside a call's 500000 instructions: " .. most)
  print(string.format("walks: %d tours over recorded maps, at most %d instructions a slice", tours, most))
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
    for _, e in ipairs(list) do
      check(e.name ~= "kWeaponFlood" and e.name ~= "kUtilitySkipGo", "not aimed at an enemy: " .. e.name)
      check(#e.targets > 0 and e.ammo ~= 0, e.name .. ": targets and ammo")
      local all = 0
      for _ in pairs(enemy) do all = all + 1 end
      check(#e.targets == all, e.name .. ": every enemy can be ordered")
      for _, slot in ipairs(e.targets) do check(enemy[slot], e.name .. " at an enemy") end
      for _, slot in ipairs(e.here) do
        check(enemy[slot], e.name .. " from here at an enemy")
        total = total + 1
      end
    end
    local listing = PW.run(function() return ns.PLAN.listing(w, {level = 6, persona = "companion", seed = 1}) end)
    check(#listing == #list and listing[1].name == list[1].name and listing[1].here == nil, "the list is there before the shots")
    -- what is offered can be shot from where the worm stands, as an order without stops is played: at any level asked for
    for _, e in ipairs(list) do
      for _, level in ipairs(e.here[1] and {1, 6} or {}) do
        local again = PW.world(i)
        for _, x in ipairs(list) do again.ammo[x.name] = 3 end
        local slot = e.here[1]
        local p = PW.run(function()
          return ns.PLAN.decide(again, {level = level, persona = "companion", seed = 1,
            places = ns.PLAN.here, force = {weapon = e.name, target = slot, stance = "here", order = true}})
        end)
        check(p.kind == "attack" and p.item == e.name and p.target.slot == slot and p.stance.id == "here" and not (p.score > 500),
          "world " .. i .. " level " .. level .. ": the listed pair " .. e.name .. " at w" .. slot .. " is played: " .. ns.PLAN.text(p))
        pairs_ = pairs_ + 1
      end
    end
  end
  check(total > 0 and pairs_ > 0, "something to choose: " .. total .. " pairs")
  check(most < 250000, "a slice is well inside a call's 500000 instructions: " .. most)
  print(string.format("options: %d pairs over %d worlds, at most %d instructions a slice and %.0f frames", total, #worlds, most, frames))
end

-- the unordered shot of a phone team: whatever is taken hurts none of the worm's own side
do
  local PW = require("plan_world")
  local ns = PW.plugin()
  local taken, tried = 0, 0
  for i = 1, 24 do
    local w = PW.world(i)
    w.ammo.kWeaponBazooka = -1
    for _, level in ipairs{1, 3} do
      local again = PW.world(i)
      again.ammo.kWeaponBazooka = -1
      local p = PW.run(function()
        return ns.PLAN.decide(again, {level = level, persona = "companion", seed = 1,
          places = ns.PLAN.here, force = {weapon = "kWeaponBazooka", stance = "here", order = true, safe = true}})
      end)
      tried = tried + 1
      if p.kind == "attack" then
        taken = taken + 1
        local side = {}
        for _, x in ipairs(again.worms) do side[x.slot] = x.side end
        for _, r in ipairs(p.rows) do
          check(side[r.slot] ~= again.side or r.damage + (r.fall or 0) <= 0.5, "world " .. i .. ": hurts its own: " .. ns.PLAN.text(p))
        end
        for _, x in ipairs(again.worms) do
          check(x.side ~= again.side or ns.PHYS.dist(x.pos, p.option.pos) >= 30, "world " .. i .. ": lands on its own")
        end
      end
    end
  end
  check(taken > 0, "there is still something to shoot: " .. taken .. " of " .. tried)
  print(string.format("unordered shots: %d of %d turns had a safe one", taken, tried))
end

-- the PC screen's view of a phone turn: the stage and the level only, nothing of the plan
do
  local g = match()
  g.mock.emit("melange.match.start", {})
  check(g.R.stage() == nil, "no turn, no stage")
  g.turn(1, 0)
  check(g.R.stage() == nil, "a person's turn has none")
  local T = g.turn(2, 2)
  g.R.begin(T)
  local st = g.R.stage(2)
  check(st.stage == "planning" and st.weapon == nil and st.target == nil, "no order yet: planning")
  check(g.R.stage(3) == nil, "not another team's")
  check(g.call("order", {turn = T.key, weapon = "kWeaponBazooka"}).ok, "an order")
  st = g.R.stage(2)
  check(st.stage == "puzzle" and type(st.msLeft) == "number", "an order is in: the puzzle")
  -- the phone's clock: the time to the player's stop, not to the turn's end
  check(st.msLeft == math.max(0, g.call("state").msLeft - g.R.stopAt(g.turnMs)), "the puzzle's clock is the phone's: " .. st.msLeft)
  for k in pairs(st) do check(k == "stage" or k == "msLeft", "nothing of the order leaks: " .. k) end
  check(g.call("answer", {turn = T.key, level = 5}).ok, "answered")
  st = g.R.stage(2)
  check(st.stage == "level" and st.level == 5 and st.answered == true, "the level, as soon as it is chosen")
  for k in pairs(st) do check(k == "stage" or k == "level" or k == "answered", "nothing of the order leaks: " .. k) end
  g.R.acting(T, 5)
  check(g.R.stage(2).level == 5 and g.R.stage(2).answered == true, "and while acting")
  g.R.finish(T)
  check(g.R.stage(2) == nil, "gone when the turn is done")
  -- below zero
  local U = g.turn(3, 2)
  g.R.begin(U)
  check(g.call("answer", {turn = U.key, level = 0}).ok and g.R.stage(2).level == 0, "below zero is level 0")
  g.R.acting(U, 0)
  -- no answer in time: acting at level 1 (EXEC's own default)
  local V = g.turn(4, 2)
  g.R.begin(V)
  g.R.acting(V, 1)
  check(g.R.stage(2).level == 1 and g.R.stage(2).answered == false, "an unanswered turn plays level 1, and says it was not answered")
  -- a fallback turn is the game's own AI: no stage
  g.turn(5, 2, {fallback = true})
  check(g.R.stage(2) == nil, "fallback has no stage")
end

H.finish("remote")
