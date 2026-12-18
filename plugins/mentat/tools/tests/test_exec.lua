-- SKILL's samples, and EXEC against a small fake game: one frame is one tick, a pilot call ends two frames later.
local H = require("harness")
local check = H.check

local WEAPONS = {
  kWeaponBazooka = {IsAimedWeapon = true, IsPoweredWeapon = true, BasePower = 0.1, MaxPower = 0.6, MinAimAngle = -1.4, MaxAimAngle = 1.5,
    WormDamageMagnitude = 50, WormDamageRadius = 60, ImpulseMagnitude = 0.3, ImpulseRadius = 80, DetonatesOnLandImpact = true},
  kWeaponShotgun = {IsAimedWeapon = true, NumberOfBullets = 2, Range = 2000, WormDamageMagnitude = 25, MinAimAngle = -80, MaxAimAngle = 80},
}

-- g: the fake game. g.calls: the pilot calls {name, ..., tick = , phase = }.
local function game(opt)
  opt = opt or {}
  local g = {tick = 100, calls = {}, pend = {}, nextId = 0, phase = "intro", camera = 1.1, sideSign = opt.side or 1}
  local wum, mock, ns = H.load(function(w, m)
    m.weapons = WEAPONS
    m.testing = opt.testing
    m.registry.mods = {}
    m.notes.mentat = {["team.2"] = {persona = "neutral", level = opt.level or 6, seed = 77}}
    g.me = {slot = 8, team = 2, name = "Oskel", alive = true, health = 100, pos = {x = 0, y = 50, z = 0}, vel = {x = 0, y = 0, z = 0}, yaw = 0, aim = 0,
      physicsState = 0}
    m.worms = {g.me, {slot = 0, team = 0, alive = true, health = 100, pos = {x = 300, y = 50, z = 0}, vel = {x = 0, y = 0, z = 0}, yaw = 0}}
    w.json = {encode = function(t) g.json = t return "json" end}
    w.game.tick = function() return g.tick end
    w.game.turn = function() return {index = g.index, team = 2, worm = 8, phase = g.phase, ai = true} end
    w.game.match = function() return {turnMs = 30000, turnMsLeft = 25000} end
    w.game.entities = function() return g.shells or {} end
    w.game.ammo = function() return g.ammo or {} end
    w.game.activeWorm = function() return g.active or 8 end
    local P = {}
    local function call(name, fn)
      P[name] = function(...)
        g.calls[#g.calls + 1] = {name, ..., tick = g.tick, phase = g.phase}
        if g.phase ~= "play" and not (g.phase == "retreat" and name ~= "select" and name ~= "skip") then return nil, "phase" end
        if g.refuse and g.refuse[name] then return nil, g.refuse[name] end
        g.nextId = g.nextId + 1
        g.pend[#g.pend + 1] = {at = g.tick + 2 + (name == "hold" and (select(2, ...)) or 0), id = g.nextId, fn = fn, args = {...}}
        return g.nextId
      end
    end
    call("select", function() g.me.weapon = g.weaponId end)
    call("aim", function(a) g.me.yaw, g.me.aim = a.yaw, a.pitch + (g.drift or 0) g.drift = nil end)
    call("face", function(a) g.me.yaw = a.yaw end)
    call("hold", function(keys, ticks)
      if g.wall then return end
      if keys[1] == "Jump" then       -- a forward jump: 80 units along the facing
        g.me.pos = {x = g.me.pos.x + 80 * math.sin(g.me.yaw), y = g.me.pos.y, z = g.me.pos.z + 80 * math.cos(g.me.yaw)}
        g.jumps = (g.jumps or 0) + 1
        return
      end
      local x, z = 0, 0
      for _, k in ipairs(keys) do
        if k == "MoveForward" then z = z + 1 elseif k == "MoveBackward" then z = z - 1 elseif k == "MoveRight" then x = x + 1 else x = x - 1 end
      end
      local a = g.camera + g.sideSign * math.atan(x, z)
      g.me.pos = {x = g.me.pos.x + 1.225 * ticks * math.sin(a), y = 50, z = g.me.pos.z + 1.225 * ticks * math.cos(a)}
      g.me.yaw = a
    end)
    call("fire", function()
      if g.dud then return end
      g.fired = (g.fired or 0) + 1
      if g.onFire then g.onFire() else g.phase = g.after or "retreat" end
    end)
    call("skip", function() g.phase = "settle" end)
    call("sequence", function(steps)  -- a backflip: 50.7 units against the facing
      g.me.pos = {x = g.me.pos.x - 50.7 * math.sin(g.me.yaw), y = g.me.pos.y, z = g.me.pos.z - 50.7 * math.cos(g.me.yaw)}
      g.flips = (g.flips or 0) + 1
    end)
    call("selectWorm", function(slot) g.active = slot end)
    call("detonate", function() g.detonated = (g.detonated or 0) + 1 end)
    P.ready = function() g.ready = g.tick g.phase = "play" g.playAt = g.tick return true end
    P.status = function() return {choosing = g.choosing} end
    P.available = function() return g.phase == "play" end
    P.cancel = function() g.cancelled = true end
    P.signal = function(n, t) g.signals = g.signals or {} table.insert(g.signals, {n, t}) return true, "sent" end
    w.pilot = P
  end)
  g.wum, g.mock, g.ns = wum, mock, ns
  g.plans = {}
  g.specs = {}
  ns.THINK.start = function(o)
    g.specs[#g.specs + 1] = o
    local p = g.plans[#g.specs] or g.plans[#g.plans]
    if type(p) == "function" then p = p(o) end
    local job = {o = o, t0 = g.tick * 20, frames = 3, ms = 60, plan = p}
    g.job = job
    job.due = g.tick + 3
    return job
  end
  ns.THINK.step = function() end
  function g.frame(n)
    for _ = 1, n or 1 do
      g.tick = g.tick + 1
      if g.job and g.tick >= g.job.due then g.job.done = true end
      for i = #g.pend, 1, -1 do
        local c = g.pend[i]
        if g.tick >= c.at then
          table.remove(g.pend, i)
          c.fn(table.unpack(c.args))
          mock.emit("melange.pilot", {type = "call", id = c.id, ok = true})
        end
      end
      mock.emit("melange.frame", {})
    end
  end
  function g.turn(index, more)
    g.index, g.phase = index, "intro"
    local e = {index = index, team = 2, worm = 8, ai = true, mine = false, pilot = true}
    for k, v in pairs(more or {}) do e[k] = v end
    mock.emit("melange.turn", e)
  end
  function g.names()
    local s = {}
    for _, c in ipairs(g.calls) do s[#s + 1] = c[1] end
    return table.concat(s, " ")
  end
  function g.ok(what)
    check(#mock.faults == 0, what .. ": no fault " .. tostring(mock.faults[1]))
    check(#mock.logsOf("error") == 0, what .. ": no error " .. tostring(mock.logsOf("error")[1]))
  end
  return g
end

local function attack(more)
  local p = {kind = "attack", item = "kWeaponBazooka", key = "Bazooka", family = "parabolic", stance = {id = "here", kind = "here"},
    target = {id = "w0", slot = 0}, option = {yaw = 1.5, pitch = 0.6, hold = 840, power = 0.56}, score = 30, rows = {{slot = 0, damage = 40,
    drown = 0.5, fall = 2}}, ranked = {{item = "kWeaponBazooka", target = "w0", stance = "here", score = 30, value = 30}}, why = "best"}
  for k, v in pairs(more or {}) do p[k] = v end
  return p
end
local function find(g, name)
  for _, c in ipairs(g.calls) do if c[1] == name then return c end end
end
local function logged(g, text)
  for _, l in ipairs(g.mock.logsOf("info")) do if l:find(text, 1, true) then return l end end
end

-- the error of a shot
do
  local _, _, ns = H.load()
  local S, R = ns.SKILL, ns.RAND
  local W = {class = "payload", powered = true, basePower = 0.1}
  local lv = ns.LEVELS.get(3)
  local r, n = R.new(R.seed(1, 2, 3, "hand")), 10000
  local sum = {yaw = 0, pitch = 0, power = 0}
  local two = {yaw = 0, pitch = 0, power = 0}
  for _ = 1, n do
    local e = S.miss(lv, W, r)
    for k in pairs(sum) do sum[k], two[k] = sum[k] + e[k], two[k] + e[k] * e[k] end
  end
  local s = S.spread(lv, W)
  for k, sigma in pairs{yaw = s.angle, pitch = s.angle, power = s.power} do
    local sd = math.sqrt(two[k] / n - (sum[k] / n) ^ 2)
    check(sigma > 0 and math.abs(sd / sigma - 1) < 0.03 and math.abs(sum[k] / n) < 0.05 * sigma, "spread of " .. k .. ": " .. sd .. " for " .. sigma)
  end
  local g = S.miss(ns.LEVELS.get(6), W, r)
  check(g.yaw == 0 and g.pitch == 0 and g.power == 0, "God has none")
  check(S.spread(lv, {class = "melee"}).angle == 0 and S.spread(lv, {class = "payload", powered = false, basePower = 0.01}).angle == 0, "nor melee, nor dynamite")
  check(S.spread(lv, {class = "gun", shots = 2}).angle < S.spread(lv, {class = "gun", shots = 50}).angle, "a burst spreads more than a shot")

  -- the think time: lognormal, and never past its share of the turn
  local xs = {}
  for i = 1, 2000 do xs[i] = S.think(lv, R.new(R.seed(5, 2, i, "pace")), 45000) / 1000 end
  table.sort(xs)
  local function cdf(x)      -- of a lognormal, by summing up the density
    local z, t = math.log(x / lv.pacing.thinkMedianSec) / lv.pacing.thinkSpread, 0
    for i = 0, 400 do
      local u = -6 + (z + 6) * (i + 0.5) / 401
      t = t + math.exp(-u * u / 2) * (z + 6) / 401
    end
    return t / math.sqrt(2 * math.pi)
  end
  local D = 0
  for i, x in ipairs(xs) do D = math.max(D, math.abs(cdf(x) - i / #xs), math.abs(cdf(x) - (i - 1) / #xs)) end
  check(D < 1.63 / math.sqrt(#xs), "think times against their distribution, D " .. D)
  check(S.think(lv, R.new(1), 5000) <= 0.4 * 5000, "short turns")
end

-- a plain shot: the order, the aim, the charge, the first input's time, the log
do
  local g = game()
  g.plans = {attack()}
  g.turn(3)
  g.frame(400)
  g.ok("shot")
  check(g.names() == "select aim fire", "calls: " .. g.names())
  local a, f = find(g, "aim")[2], find(g, "fire")[2]
  check(a.yaw == 1.5 and a.pitch == 0.6 and f.holdTicks == 43, "as planned, and the tick the charge starts late")
  local ns = g.ns
  local want = ns.SKILL.think(ns.LEVELS.get(6), ns.RAND.new(ns.RAND.seed(77, 2, 3, "pace")), 30000)
  local took = (g.calls[1].tick - g.playAt) * 20
  check(took >= want and took <= want + 60, "first input " .. took .. " for " .. want)
  check(g.ready and g.ready * 20 >= 600, "the hot seat is ended")
  check(logged(g, "decision: turn 3 team 2 worm 8 level 6") and logged(g, "candidate 1: kWeaponBazooka") and logged(g, "prediction: w0 42 drown 0.50")
    and logged(g, "inputs: turn 3"), "the decision log")
  check(g.specs[1].seed == ns.RAND.seed(77, 2, 3, "plan"), "the plan's seed")
end

-- CPU 3 misses on purpose; the same turn misses the same way; the test switch takes it out
do
  local function once(sw)
    local g = game{level = 3, testing = true}
    if sw then g.mock.env.MENTAT_TEST.exec(sw) end
    g.plans = {attack()}
    g.turn(5)
    g.frame(700)
    g.ok("error")
    return find(g, "aim")[2], find(g, "fire")[2].holdTicks
  end
  local a, ta = once()
  local b, tb = once()
  local c, tc = once{exact = true}
  check(a.yaw ~= 1.5 and a.pitch ~= 0.6 and a.yaw == b.yaw and a.pitch == b.pitch and ta == tb, "a repeatable error")
  check(c.yaw == 1.5 and c.pitch == 0.6 and tc == 43, "exact")
end

-- the aim drifts before the shot: aimed again
do
  local g = game()
  g.plans = {attack()}
  g.drift = 0.05
  g.turn(1)
  g.frame(400)
  check(g.names() == "select aim aim fire", "drift: " .. g.names())
end

-- the worm was moved: solved again from where it is, and no shot when there is none
do
  local g = game()
  g.plans = {attack(), attack{option = {yaw = 0.7, pitch = 0.2, hold = 500}}}
  g.turn(1)
  g.frame(60)
  g.me.pos = {x = 10, y = 50, z = 0}
  g.frame(400)
  g.ok("moved")
  check(find(g, "fire")[2].holdTicks == 26 and g.specs[2].force.weapon == "kWeaponBazooka" and g.specs[2].force.stance == "here", "solved again")

  g = game()
  g.plans = {attack(), {kind = "skip", ranked = {}}}
  g.turn(1)
  g.frame(60)
  g.me.pos = {x = 10, y = 50, z = 0}
  g.frame(600)
  check(not find(g, "fire") and find(g, "skip"), "no plan, no shot: " .. g.names())
end

-- the turn ends in the middle: not a call after it
do
  for _, at in ipairs{20, 60, 120, 145, 160} do
    local g = game()
    g.plans = {attack()}
    g.turn(1)
    g.frame(at)
    g.phase = "settle"
    g.frame(5)
    local n = #g.calls
    g.index = 2
    g.frame(300)
    check(#g.calls <= n, "nothing after the turn's end at " .. at)
    g.ok("ended")
  end
end

-- the weapon is refused: another plan without it
do
  local g = game()
  g.refuse = {select = "no-ammo"}
  g.plans = {attack(), function(o) return o.force.ban.kWeaponBazooka and {kind = "skip", ranked = {}} or attack() end}
  g.turn(1)
  g.frame(500)
  g.ok("refused")
  check(g.names() == "select skip", "refused: " .. g.names())
end

-- the weapon does nothing: another plan without it
do
  local g = game()
  g.dud = true
  g.plans = {attack(), function(o) return o.force.ban.kWeaponBazooka and {kind = "skip", ranked = {}} or attack() end}
  g.turn(1)
  g.frame(700)
  g.ok("dud")
  check(g.names() == "select aim fire skip", "dud: " .. g.names())
end

-- the worm's last weapon again: by way of another
do
  local g = game()
  g.ns.KNOW.held = function() return "kWeaponBazooka" end
  g.plans = {attack()}
  g.turn(1)
  g.frame(500)
  g.ok("held")
  check(g.names() == "select select aim fire" and find(g, "select")[2] == "kUtilitySkipGo", "held: " .. g.names())
end

-- an error in the plan ends in Skip Go, and never in a fault
do
  local g = game()
  g.plans = {attack{option = {}}}
  g.turn(1)
  g.frame(500)
  check(#g.mock.faults == 0 and #g.mock.logsOf("error") == 1 and find(g, "skip") and not find(g, "fire") and g.cancelled, "error: " .. g.names())
  g.calls, g.plans = {}, {attack()}
  g.turn(2)
  g.frame(500)
  check(g.names() == "select aim fire", "the next turn is played: " .. g.names())

  g = game()                      -- nothing can be skipped with: still an input, or the turn is a dead one
  g.refuse = {skip = "no-ammo"}
  g.plans = {{kind = "skip", ranked = {}}}
  g.turn(1)
  g.frame(500)
  check(g.names() == "skip face", "cannot skip: " .. g.names())
end

-- other turns are left alone; a fallback turn says it is back; silence; shadow
do
  local g = game{testing = true}
  g.plans = {attack()}
  g.turn(1, {pilot = false})
  g.frame(400)
  check(#g.calls == 0 and #g.specs == 0, "another machine's turn")
  g.turn(2, {fallback = true})
  g.frame(400)
  check(#g.calls == 0 and g.signals and g.signals[1][1] == "Melange.PilotAlive" and g.signals[1][2] == "2" and #g.signals == 1, "alive")
  check(g.mock.env.MENTAT_TEST.exec{silent = 1}, "switches count in a test run")
  g.turn(3)
  g.frame(400)
  check(#g.calls == 0 and #g.signals == 1 and not g.ready, "silent")
  g.turn(4)
  g.frame(400)
  check(g.names() == "select aim fire", "and no longer")
  g.calls, g.ready = {}, nil
  g.mock.env.MENTAT_TEST.exec{shadow = true, level = 2}
  for i, e in ipairs{{}, {pilot = false}} do
    g.turn(4 + i, e)
    g.frame(400)
  end
  check(#g.calls == 0 and not g.ready and #g.signals == 1 and g.specs[#g.specs].level == 2 and logged(g, "shadow: turn 6"), "shadow posts nothing")
  g.ok("switches")

  g = game()
  check(g.mock.env.MENTAT_TEST.exec{silent = 1} == false, "no switches outside a test run")
end

-- walking by the camera, whichever way round it is
for _, side in ipairs{1, -1} do
  for _, to in ipairs{{60, 40}, {-70, 10}, {5, -80}} do
    local g = game{side = side}
    local st = {id = "n1", kind = "walk", pos = {x = to[1], y = 50, z = to[2]}}
    g.plans = {attack{stance = st}, attack()}
    g.turn(1)
    g.frame(900)
    g.ok("walk")
    local dx, dz = g.me.pos.x - to[1], g.me.pos.z - to[2]
    check(math.sqrt(dx * dx + dz * dz) < 3 and find(g, "fire"), "walked to " .. to[1] .. "," .. to[2] .. " side " .. side .. ": " .. dx .. " " .. dz)
  end
end
do                                -- against a wall: it gives up and shoots from there
  local g = game()
  g.plans = {attack{stance = {id = "n1", kind = "walk", pos = {x = 90, y = 50, z = 0}}}, attack()}
  g.turn(1)
  g.wall = true
  g.frame(900)
  g.ok("wall")
  check(find(g, "fire"), "shoots all the same: " .. g.names())
end

-- routes with jumps and backflips, and what a level may do
do
  local function route(level, kinds, nodes, opt)
    local g = game{level = level}
    g.ns.NAV.graph = {cell = 20, nodes = nodes}
    local path, ks = {}, {}
    for i = 1, #kinds do path[i], ks[i] = i, kinds[i] end
    g.plans = {attack{stance = {id = "n9", kind = "walk", pos = {x = nodes[#kinds][1], y = 50, z = nodes[#kinds][3]}, path = path, kinds = ks,
      from = #nodes, ms = 1000}}, attack()}
    if opt and opt.setup then opt.setup(g) end
    g.turn(1)
    g.frame(1200)
    return g
  end
  -- 0,0 -walk-> 30,0 -jump-> 110,0 -walk-> 140,0   (the start node is node 4)
  local nodes = {{30, 50, 0}, {110, 50, 0}, {140, 50, 0}, {0, 50, 0}}
  local g = route(3, {"walk", "jump", "walk"}, nodes)
  g.ok("jump route")
  check(g.jumps == 1 and math.abs(g.me.pos.x - 140) < 3 and find(g, "fire"), "a jump on the way: x " .. g.me.pos.x .. " " .. g.names())
  check(g.me.yaw ~= nil and find(g, "face"), "it faces the jump first")
  for _, lv in ipairs{2, 3, 4, 5, 6} do
    g = route(lv, {"walk", "jump", "walk"}, nodes)
    check(g.jumps == 1, "level " .. lv .. " jumps")
  end
  g = route(1, {"walk", "jump", "walk"}, nodes)
  g.ok("cpu1")
  check((g.jumps or 0) == 0 and g.me.pos.x < 40, "level 1 never jumps (H1): x " .. g.me.pos.x)
  -- a backflip: 0,0 -walk-> 100,0 -backflip-> 49.3,0
  local back = {{100, 50, 0}, {49.3, 50, 0}, {0, 50, 0}}
  for _, lv in ipairs{1, 2, 3} do
    g = route(lv, {"walk", "backflip"}, back)
    check((g.flips or 0) == 0, "level " .. lv .. " does not backflip (H1)")
  end
  for _, lv in ipairs{4, 5, 6} do
    g = route(lv, {"walk", "backflip"}, back)
    g.ok("backflip")
    check(g.flips == 1 and math.abs(g.me.pos.x - 49.3) < 3, "level " .. lv .. " backflips: x " .. g.me.pos.x)
    local c = find(g, "sequence")
    check(c and c[2][1][1] == "JumpBack" and c[2][2][1] == "JumpBack" and c[2][2].at < 15, "two taps inside the window")
  end
  -- a jump that does not leave the ground
  g = route(3, {"walk", "jump", "walk"}, nodes, {setup = function(g) g.noJump = true end})
  -- the edge of the land: a worm stops before the sea, whatever its level
  for _, lv in ipairs{3, 6} do
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = function(g) g.wum.game.landRay = function() return nil end end})
    check(g.me.pos.x < 4 and not find(g, "hold"), "level " .. lv .. " does not walk into the sea: x " .. g.me.pos.x)
  end
  -- the same, whatever the land beneath is (y at x): land at 50 here, the sea at 0
  local function shape(fn)
    return function(g)
      g.wum.game.match = function() return {turnMs = 30000, turnMsLeft = 25000, waterLevel = 0} end
      g.wum.game.landRay = function(x0, y0, z0, x1, y1, z1)
        local gy = fn(x0, z0)
        if gy == nil then return nil end
        return (y0 - gy) / (y0 - y1), 0, 1, 0
      end
    end
  end
  -- a look the game does not answer is not "safe": a refusal is asked again, and when none comes the worm stays
  for _, lv in ipairs{1, 3, 6} do
    local asked = 0
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = function(g)
      g.wum.game.landRay = function(x0, y0, z0, x1, y1, z1) asked = asked + 1 return nil, "budget" end
    end})
    check(g.me.pos.x < 4 and not find(g, "hold") and asked > 20, "level " .. lv .. " takes no step on no answer: x " .. g.me.pos.x .. " asked " .. asked)
    check(find(g, "fire"), "and still shoots from there")
    local n = 0
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = function(g)
      g.wum.game.landRay = function(x0, y0, z0, x1, y1, z1)
        n = n + 1
        if n % 4 ~= 0 then return nil, "budget" end
        return (y0 - 50) / (y0 - y1), 0, 1, 0
      end
    end})
    g.ok("refusals")
    check(g.me.pos.x > 100, "level " .. lv .. " asks again and goes on: x " .. g.me.pos.x)
  end
  -- sea between here and the end of a step, though the end is land
  for _, lv in ipairs{1, 3, 6} do
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = shape(function(x) if x > 14 and x < 22 then return nil end return 50 end)})
    check(g.me.pos.x < 14, "level " .. lv .. " does not step over a gap of sea: x " .. g.me.pos.x)
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = shape(function(x) return 50 end)})
    check(g.me.pos.x > 100, "level " .. lv .. " walks on dry land: x " .. g.me.pos.x)
  end
  -- a steep shore that slides into the sea (every look shows land), and a gentle one that does not
  for _, lv in ipairs{1, 3, 6} do
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = shape(function(x) return x > 3 and 50 - 1.5 * (x - 3) or 50 end)})
    check(g.me.pos.x < 6, "level " .. lv .. " takes no step onto a slide into the sea: x " .. g.me.pos.x)
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = shape(function(x) return x > 3 and 50 - 0.3 * (x - 3) or 50 end)})
    check(g.me.pos.x > 100, "level " .. lv .. " walks a gentle slope: x " .. g.me.pos.x)
  end
  -- a low ledge (18 units down: no harm) with a cliff behind it: a worm that steps off the ledge goes on in the air at its walking
  -- speed and comes down beyond the cliff's edge; the game's sweep is what says where. Ground by x: 50 at x < 2, 32 up to x 20,
  -- then `bottom`; water at `water`.
  local function cliff(bottom, water)
    return function(g)
      local function ground(x) return x < 2 and 50 or x < 20 and 32 or bottom end
      g.wum.game.match = function() return {turnMs = 30000, turnMsLeft = 25000, waterLevel = water} end
      g.wum.game.landRay = function(x0, y0, z0, x1, y1, z1)
        local gy = ground(x0)
        if gy < y1 then return nil end
        return (y0 - gy) / (y0 - y1), 0, 1, 0
      end
      g.wum.game.sweep = function(p, v, a)
        for t = 0, 8000, 5 do
          local x, y = p.x + v.x * t, p.y + v.y * t + a.y * t * t / 2
          if y < ground(x) then return {t = t, x = x, y = ground(x), z = p.z + v.z * t} end
        end
        return nil
      end
    end
  end
  -- (fallRisk is 0 at level 4 and up: nothing that hurts; at 3 and below the fall is the level's own risk, but the sea is never)
  g = route(6, {"walk", "walk", "walk"}, nodes, {setup = cliff(-240, -400)})
  check(g.me.pos.x < 8, "God does not step off a ledge into a flight over a cliff: x " .. g.me.pos.x)
  g = route(3, {"walk", "walk", "walk"}, nodes, {setup = cliff(-240, -400)})
  check(g.me.pos.x > 100, "CPU 3 takes a fall that hurts: x " .. g.me.pos.x)
  for _, lv in ipairs{3, 6} do
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = cliff(-300, -200)})
    check(g.me.pos.x < 8, "level " .. lv .. " does not step off a ledge into a flight that ends in the sea: x " .. g.me.pos.x)
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = cliff(0, -200)})
    check(g.me.pos.x > 100, "level " .. lv .. " goes on over a drop that does not hurt: x " .. g.me.pos.x)
  end
  -- fix-drown: a landmine on the way (a mine blew a retreating worm into the sea). A step that closes in on one is not taken,
  -- at every level; a mine far to the side or behind the worm does not stop it.
  local function mine(x, z)
    return function(g) g.shells = {{kind = "mine", pos = {x = x, y = 50, z = z}}} end
  end
  for _, lv in ipairs{1, 3, 6} do
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = mine(70, 0)})
    check(g.me.pos.x < 25, "level " .. lv .. " stops before a mine on its way: x " .. g.me.pos.x)
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = mine(70, 300)})
    check(g.me.pos.x > 100, "level " .. lv .. " walks past a mine far to the side: x " .. g.me.pos.x)
    g = route(lv, {"walk", "walk", "walk"}, nodes, {setup = mine(-20, 0)})
    check(g.me.pos.x > 100, "level " .. lv .. " walks away from a mine behind it: x " .. g.me.pos.x)
  end
  -- a ledge: a jump whose side arcs meet the lip is not tried; one that has the room is
  local function ledge(narrow)
    return function(g)
      g.wum.game.sweep = function(p, v, a, maxMs)
        local n = math.sqrt(v.x * v.x + v.z * v.z)
        local reach = (narrow and math.abs(p.z) > 3) and 20 or 80
        return {x = p.x + v.x / n * reach, y = reach == 80 and 75 or 50, z = p.z + v.z / n * reach, t = 1000}
      end
    end
  end
  local up = {{30, 50, 0}, {110, 75, 0}, {140, 75, 0}, {0, 50, 0}}
  for _, lv in ipairs{3, 6} do
    g = route(lv, {"walk", "jump", "walk"}, up, {setup = ledge(true)})
    check((g.jumps or 0) == 0, "level " .. lv .. " does not try a jump its width does not fit ")
    check(find(g, "fire"), "and shoots all the same")
    g = route(lv, {"walk", "jump", "walk"}, up, {setup = ledge(false)})
    check(g.jumps == 1, "level " .. lv .. " jumps where it fits")
  end
  -- fix-drown: a climb over a drop. A jump that meets the lip falls back into the drop: to the sea, or by a fall that hurts, the hop is
  -- not tried (a missed ledge jump drowned a worm). Ground: 50 up to x 40, the drop to x 105, the ledge at 75 beyond.
  local function dropBefore(water)
    return function(g)
      ledge(false)(g)
      g.wum.game.match = function() return {turnMs = 30000, turnMsLeft = 25000, waterLevel = water} end
      g.wum.game.landRay = function(x0, y0, z0, x1, y1, z1)
        local gy = x0 < 40 and 50 or x0 < 105 and -250 or 75
        if gy < y1 then return nil end
        return (y0 - gy) / (y0 - y1), 0, 1, 0
      end
    end
  end
  for _, lv in ipairs{3, 6} do
    g = route(lv, {"walk", "jump", "walk"}, up, {setup = dropBefore(-200)})
    check((g.jumps or 0) == 0, "level " .. lv .. " does not jump a ledge whose miss falls into the sea")
  end
  g = route(6, {"walk", "jump", "walk"}, up, {setup = dropBefore(-1000)})
  check((g.jumps or 0) == 0, "God does not jump a ledge whose miss falls and hurts")
  g = route(3, {"walk", "jump", "walk"}, up, {setup = dropBefore(-1000)})
  check(g.jumps == 1, "CPU 3 takes the risk of a fall that hurts")
  -- a drop of 300 units: God stops before it, CPU 3 takes it
  local function pit(g)
    g.wum.game.landRay = function(x0, y0, z0, x1, y1, z1)
      if x0 > 12 then return (y0 - 50 + 300) / (y0 - y1), 0, 1, 0 end
      return (y0 - 50) / (y0 - y1), 0, 1, 0
    end
  end
  g = route(6, {"walk", "walk", "walk"}, nodes, {setup = pit})
  check(g.me.pos.x < 20, "God stops before a hurting drop: x " .. g.me.pos.x)
  g = route(3, {"walk", "walk", "walk"}, nodes, {setup = pit})
  check(g.me.pos.x > 100, "CPU 3 goes on: x " .. g.me.pos.x)
end

-- a shotgun's second shot is aimed anew
do
  local g = game()
  g.after = "play"
  local function gun(o) return attack{item = "kWeaponShotgun", key = "Shotgun", family = "hitscan", option = {yaw = #g.specs, pitch = 0.1}} end
  g.plans = {gun}
  g.turn(1)
  g.frame(900)
  g.ok("shotgun")
  check(g.names() == "select aim fire aim fire", "shotgun: " .. g.names())
end

-- the planner's forced choices
do
  local PW = require("plan_world")
  local ns = PW.plugin()
  local i = 1
  local function decide(force)
    local w = PW.world(i)
    return PW.run(function() return ns.PLAN.decide(w, {level = 5, persona = "neutral", seed = 1, work = 30000, force = force}) end), w
  end
  local p, w = decide{stance = "here"}
  check(p.kind == "attack" and p.stance.id == "here", "stance: " .. ns.PLAN.text(p))
  local q = decide{stance = "here", ban = {[p.item] = true}}
  check(q.item ~= p.item, "banned")
  local slot = w.enemies[#w.enemies].slot
  q = decide{target = slot, weapon = "kWeaponBazooka"}
  check(q.kind ~= "attack" or (q.target.slot == slot and q.item == "kWeaponBazooka"), "weapon and target: " .. ns.PLAN.text(q))
  q = decide{weapon = "kWeaponGrenade"}
  check(q.kind ~= "attack" or q.item == "kWeaponGrenade", "grenade")
end

-- the turn utilities (src/76_utility.lua): each is used by presses of fire, and what it does is looked for
do
  local function util(item, how, more)
    local o = {how = how, rows = {}, flat = 5}
    for k, v in pairs(more or {}) do o[k] = v end
    return attack{item = item, key = item:gsub("^k%a+", ""), family = "turn utility", option = o}
  end
  -- Change Worm: fire, the selection mode, selectWorm; the new worm then plays the rest of the turn
  local g = game()
  g.after = "play"
  g.onFire = function() g.choosing = true end
  g.ammo = {kUtilityChangeWorm = 2}
  g.plans = {util("kUtilityChangeWorm", "select", {to = 9, continues = true}), {kind = "skip", ranked = {}}}
  g.turn(1)
  g.frame(500)
  g.ok("change worm")
  local sw = find(g, "selectWorm")
  check(g.names():find("select fire selectWorm") and sw and sw[2] == 9 and g.active == 9, "change worm: " .. g.names())
  check(logged(g, "worm 8 -> 9") and g.specs[2].force.ban.kUtilityChangeWorm and g.specs[2].force.stance == "here", "and another plan, without it")

  -- Bubble Trouble: one press, the ammo goes down, the turn goes on with another plan
  g = game()
  g.ammo = {kUtilityBubbleTrouble = 1}
  g.onFire = function() g.onFire, g.ammo.kUtilityBubbleTrouble = nil, 0 end
  g.plans = {util("kUtilityBubbleTrouble", "bubble", {continues = true}), attack()}
  g.turn(1)
  g.frame(900)
  g.ok("bubble")
  check(g.names() == "select fire select aim fire" and find(g, "fire")[2].holdTicks == 6, "bubble then a shot: " .. g.names())

  -- Bubble Trouble that does nothing: given up, banned
  g = game()
  g.after = "play"
  g.ammo = {kUtilityBubbleTrouble = 1}
  g.plans = {util("kUtilityBubbleTrouble", "bubble", {continues = true}), {kind = "skip", ranked = {}}}
  g.turn(1)
  g.frame(900)
  g.ok("bubble dud")
  check(g.specs[2] and g.specs[2].force.ban.kUtilityBubbleTrouble and find(g, "skip"), "a bubble that does not show is not used again: " .. g.names())

  -- Flood: one press; the turn ends
  g = game()
  g.ammo = {kWeaponFlood = 1}
  g.plans = {util("kWeaponFlood", "flood")}
  g.turn(1)
  g.frame(1200)
  g.ok("flood")
  check(g.names() == "select fire" and find(g, "fire")[2].holdTicks == 6 and logged(g, "arsenal: turn 1 team 2 kWeaponFlood"), "flood: " .. g.names())

  -- Surrender
  g = game()
  g.ammo = {kUtilitySurrender = 1}
  g.plans = {util("kUtilitySurrender", "surrender")}
  g.turn(1)
  g.frame(700)
  g.ok("surrender")
  check(g.names() == "select fire" and logged(g, "kUtilitySurrender"), "surrender: " .. g.names())

  -- Redbull: drink, jump, flaps
  g = game()
  g.after = "play"
  g.ammo = {kUtilityRedbull = 1}
  g.onFire = function() g.me.pos = {x = 0, y = 52, z = 0} end
  g.plans = {util("kUtilityRedbull", "redbull", {height = 30, continues = true}), {kind = "skip", ranked = {}}}
  g.turn(1)
  g.frame(900)
  g.ok("redbull")
  check(g.names():find("select fire hold hold") and logged(g, "redbull: climbed"), "redbull: " .. g.names())
end

-- the planner and the utilities: all are played by somebody, forced they are used, unforced they are used when they pay
do
  local PW = require("plan_world")
  local ns = PW.plugin()
  local mine = {"kWeaponFlood", "kUtilitySurrender", "kUtilityChangeWorm", "kUtilityBubbleTrouble", "kUtilityRedbull", "kWeaponStarburst",
    "kUtilitySkipGo"}
  local free = {}
  for _, n in ipairs(ns.FAMILY.unregistered()) do free[n] = true end
  for _, n in ipairs(mine) do check(not free[n], n .. " has a model") end
  for _, n in ipairs{"kWeaponShotgun", "kWeaponSniperRifle", "kWeaponPoisonArrow", "kWeaponDynamite", "kWeaponLandmine", "kWeaponSentryGun",
    "kWeaponNoMoreNails", "kWeaponBaseballBat", "kWeaponFirePunch", "kWeaponProd", "kWeaponGrenade", "kWeaponClusterGrenade",
    "kWeaponHolyHandGrenade", "kWeaponBananaBomb", "kWeaponGasCanister", "kWeaponFactoryWeapon"} do
    check(not free[n], n .. " has a model")
  end
  local used = {}
  for i = 1, 26 do            -- (every level four times; each search is a third of a second)
    for _, it in ipairs(mine) do
      if it ~= "kUtilitySkipGo" then
        local w = PW.world(i, nil, nil, true)
        for k in pairs(ns.KNOW.STOCK) do w.ammo[k] = 5 end
        local p = PW.run(function() return ns.PLAN.decide(w, {level = PW.level(i), persona = "neutral", seed = i, work = 6000,
          force = {weapon = it, stance = "here"}}) end)
        check(p.kind == "attack" and p.item == it, "forced " .. it .. " in world " .. i .. ": " .. ns.PLAN.text(p))
      end
    end
  end
  -- unforced, Surrender only when the side cannot win
  local never = 0
  for i = 1, 52 do
    local w = PW.world(i, nil, nil, true)
    for k in pairs(ns.KNOW.STOCK) do w.ammo[k] = 5 end
    local p = PW.run(function() return ns.PLAN.decide(w, {level = PW.level(i), persona = "neutral", seed = i, work = 6000}) end)
    if p.item == "kUtilitySurrender" then never = never + 1 end
  end
  check(never == 0, "no surrender in a fair fight: " .. never)
  local w = PW.world(1, nil, nil, true)
  check(not ns.UTIL.hopeless(w), "a fair fight is not hopeless")
  for _, r in ipairs(w.worms) do r.health = r.side == w.side and 10 or 100 end
  check(ns.UTIL.hopeless(w), "a side of dying worms against full ones is")
  for _, r in ipairs(w.worms) do r.health = r.side == w.side and 10 or 20 end
  check(not ns.UTIL.hopeless(w), "but not against dying ones")
  for _, r in ipairs(w.worms) do r.health = r.side == w.side and 10 or 100 end
  w.me.health = 60
  check(not ns.UTIL.hopeless(w), "nor with one worm that stands")
  local p = PW.run(function() return ns.PLAN.decide(PW.world(1, nil, nil, true), {level = 3, persona = "neutral", seed = 1, work = 6000}) end)
  local hw = PW.world(1, nil, nil, true)
  for k in pairs(ns.KNOW.STOCK) do hw.ammo[k] = 5 end
  for _, r in ipairs(hw.worms) do r.health = r.side == hw.side and 10 or 100 end
  hw.ammo.kUtilitySkipGo = 0
  p = PW.run(function() return ns.PLAN.decide(hw, {level = 3, persona = "neutral", seed = 1, work = 9000, force = {ban = {}}}) end)
  check(p.kind ~= nil, "a hopeless world is planned")
end

-- Sandtide: a cursed (anchored) worm tears its tail off: JUMP, a gap, the aim into the Rend band, JUMP; levels 1 and 2 never do
do
  local function cursed(level, more)
    local g = game({level = level})
    g.mock.notes.sandtide = {line = {y = 40}}
    g.me.anchored = true
    for k, v in pairs(more or {}) do g.me[k] = v end
    g.plans = {attack()}
    g.turn(3)
    g.frame(700)
    g.ok("break-out")
    return g
  end
  local g = cursed(5, {aim = 0.9})
  local names = g.names()
  check(names:find("^hold aim hold") ~= nil, "CPU5 anchored: jump, aim, jump first: " .. names)
  local h1, h2 = g.calls[1], g.calls[3]
  check(h1[2][1] == "Jump" and h2[2][1] == "Jump", "both presses are JUMP")
  check((h2.tick - h1.tick) * 20 >= 500 and (h2.tick - h1.tick) * 20 <= 4000, "the second press is 25 to 200 ticks after the first: " .. (h2.tick - h1.tick))
  check(g.calls[2][2].pitch >= math.rad(-25) and g.calls[2][2].pitch <= math.rad(10), "the aim lies in a band")
  check(logged(g, "break-out: turn 3 team 2 worm 8 level 5"), "the log says so")
  g = cursed(5)    -- aim 0 is in the band already: no aim call
  check(g.names():find("^hold hold") ~= nil, "no aim when it is in the band: " .. g.names())
  g = cursed(2)
  check(not find(g, "hold") and logged(g, "break-out: not tried: level"), "CPU2 stays as it is")
  g = cursed(5, {health = 20})
  check(not find(g, "hold") and logged(g, "break-out: not tried: weak"), "a weak worm stays as it is")
  g = game({level = 5})
  g.mock.notes.sandtide = {line = {y = 40}}
  g.plans = {attack()}
  g.turn(3)
  g.frame(500)
  check(g.names() == "select aim fire", "a free worm shoots: " .. g.names())
  g = game({level = 5})
  g.me.anchored = true
  g.plans = {attack()}
  g.turn(3)
  g.frame(500)
  check(g.names() == "select aim fire", "anchored without Sandtide: no break-out: " .. g.names())
end

H.finish("exec")
