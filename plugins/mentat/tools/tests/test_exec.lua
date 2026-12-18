-- SKILL's samples, and EXEC against a small fake game: one frame is one tick, a pilot call ends two frames later.
local H = require("harness")
local check = H.check

local WEAPONS = {
  kWeaponBazooka = {IsAimedWeapon = true, IsPoweredWeapon = true, BasePower = 0.1, MaxPower = 0.6, MinAimAngle = -1.4, MaxAimAngle = 1.5,
    WormDamageMagnitude = 50, WormDamageRadius = 60, ImpulseMagnitude = 0.3, ImpulseRadius = 80, DetonatesOnLandImpact = true},
  kWeaponGrenade = {IsAimedWeapon = true, IsPoweredWeapon = true, BasePower = 0.1, MaxPower = 0.6, MinAimAngle = -1.4, MaxAimAngle = 1.5,
    WormDamageMagnitude = 50, WormDamageRadius = 60, ImpulseMagnitude = 0.3, ImpulseRadius = 80},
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
    m.notes.mentat = {["team.2"] = {persona = opt.persona or "neutral", level = opt.level or 6, seed = 77}}
    g.me = {slot = 8, team = 2, name = "Oskel", alive = true, health = 100, pos = {x = 0, y = 50, z = 0}, vel = {x = 0, y = 0, z = 0}, yaw = 0, aim = 0,
      physicsState = 0}
    m.worms = {g.me, {slot = 0, team = 0, alive = true, health = 100, pos = {x = 300, y = 50, z = 0}, vel = {x = 0, y = 0, z = 0}, yaw = 0}}
    w.json = {encode = function(t) g.json = t return "json" end}
    w.game.tick = function() return g.tick end
    w.game.turn = function() return {index = g.index, team = g.me.team, worm = g.me.slot, phase = g.phase, ai = true} end
    w.game.match = function()
      if not opt.turnMs then return {turnMs = 30000, turnMsLeft = 25000} end
      if opt.noClock and g.playAt then return {turnMs = opt.turnMs, turnMsLeft = 0} end
      -- a clock that runs from the start of play, and shows the last turn's rest until then
      return {turnMs = opt.turnMs, turnMsLeft = g.playAt and opt.turnMs - (g.tick - g.playAt) * 20 or 1000}
    end
    w.game.entities = function(kind)
      if kind == "crate" then
        local out = {}
        for i, c in pairs(g.crates or {}) do out[#out + 1] = c end
        return out
      end
      if kind == "mine" then return g.mines or {} end
      return g.shells or {}
    end
    w.game.ammo = function() return g.ammo or {} end
    w.game.activeWorm = function() return g.active or g.me.slot end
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
    call("target", function() end)
    call("hold", function(keys, ticks)
      if g.wall then return end
      if keys[1] == "Jump" then       -- a forward jump: 80 units along the facing
        local by = g.jumpBy or 80
        g.me.pos = {x = g.me.pos.x + by * math.sin(g.me.yaw), y = g.me.pos.y, z = g.me.pos.z + by * math.cos(g.me.yaw)}
        g.jumps = (g.jumps or 0) + 1
        return
      end
      local x, z = 0, 0
      for _, k in ipairs(keys) do
        if k == "MoveForward" then z = z + 1 elseif k == "MoveBackward" then z = z - 1 elseif k == "MoveRight" then x = x + 1 else x = x - 1 end
      end
      local a = g.camera + g.sideSign * math.atan(x, z)
      if g.block and g.block(g.me.pos.x + 1.225 * ticks * math.sin(a), g.me.pos.z + 1.225 * ticks * math.cos(a)) then return end
      g.me.pos = {x = g.me.pos.x + 1.225 * ticks * math.sin(a), y = 50, z = g.me.pos.z + 1.225 * ticks * math.cos(a)}
      g.me.yaw = a
      for i, c in pairs(g.crates or {}) do          -- walked into: it is taken, and gives what it gives
        if (c.pos.x - g.me.pos.x) ^ 2 + (c.pos.z - g.me.pos.z) ^ 2 < 400 then
          g.crates[i] = nil
          if c.gives then g.ammo = g.ammo or {} g.ammo[c.gives] = (g.ammo[c.gives] or 0) + 1 end
          if c.heals then g.me.health = g.me.health + c.heals end
        end
      end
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
    if o.run == ns.REMOTE.search then       -- the options: test_remote has the search; here it just answers
      ns.REMOTE.setOptions(o.key, g.options or {{name = "kWeaponBazooka", key = "Bazooka", ammo = -1, targets = {0}},
        {name = "kWeaponGrenade", key = "Grenade", ammo = 2, targets = {0}}})
      return {}
    end
    if o.run == ns.SEEK.find then           -- what an attack order finds: test_seek has the search; here the order from where it stands
      g.seeks = g.seeks or {}
      g.seeks[#g.seeks + 1] = o
      local s
      if g.seek then s = g.seek(o, #g.seeks)
      elseif o.weapon and o.target and not o.no[o.weapon] and not o.bad[ns.SEEK.key(o.weapon, o.target)] then
        s = {item = o.weapon, slot = o.target, step = "order", how = "clear", why = "reach"}
      end
      return {done = true, plan = s}
    end
    if o.run == ns.REMOTE.route then        -- the real way to the point, over the test's graph
      g.route = o
      local crates, mines = {}, {}
      for _, c in pairs(g.crates or {}) do crates[#crates + 1] = {pos = c.pos, kind = "crate"} end
      for _, m in ipairs(g.mines or {}) do mines[#mines + 1] = m.pos end
      local world = {nav = ns.NAV.graph, water = 0, me = {pos = g.me.pos}, crates = crates, mines = mines, pause = function() end}
      return {done = true, plan = o.run(world, o)}
    end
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
    local e = {index = index, team = g.me.team, worm = g.me.slot, ai = true, mine = false, pilot = true}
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
    return function(g) g.mines = {{kind = "mine", pos = {x = x, y = 50, z = z}}} end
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

-- a gun's later shots: the engine waits in "play" for them all, so the turn is ended whatever becomes of them. As measured, a
-- press less than 4 s after a shot that hit is lost, and the play ends a second after the last shot
do
  local Z = {x = 0, y = 0, z = 0}
  -- o: shots, hits (of each shot), kills (by that shot), reach (from this plan on there is no shot), lost (no later press is taken),
  -- refuse (Skip Go is), roof, bystander, team
  local function play(o)
    local g = game{level = 6}
    local foe = g.mock.worms[2]
    g.gun, g.after = {left = o.shots or 2, presses = 0, taken = 0, at = {}}, "play"
    if o.shots then g.mock.weapons = setmetatable({kWeaponShotgun = setmetatable({NumberOfBullets = o.shots}, {__index = WEAPONS.kWeaponShotgun})}, {__index = WEAPONS}) end
    if o.bystander then g.mock.worms[3] = {slot = 5, team = 2, alive = true, health = 100, pos = o.bystander, vel = Z, yaw = 0} end
    if o.roof then g.wum.game.landRay = function(_, y0, _, _, y1) return (not o.open or y1 > y0 + 1300) and o.roof or nil end end
    g.refuse = o.refuse and {skip = "no-ammo"} or nil
    g.plans = {function()
      if not foe.alive or o.reach and #g.specs >= o.reach then return {kind = "skip", ranked = {}} end
      return attack{item = "kWeaponShotgun", key = "Shotgun", family = "hitscan", option = {yaw = 1.5, pitch = 0.1}}
    end}
    g.onFire = function()
      local G = g.gun
      G.presses = G.presses + 1
      if G.hit and g.tick - G.hit < 200 or o.lost and G.taken > 0 then return end
      G.taken, G.left, G.hit, G.at[#G.at + 1] = G.taken + 1, G.left - 1, nil, g.tick
      if o.hits and G.taken <= (o.kills or 9) then
        G.hit, foe.health = g.tick, foe.health - 25
        if o.kills == G.taken then foe.health, foe.alive = 0, false end
      end
      if G.left == 0 then G.over = g.tick + 53 end
    end
    g.turn(1)
    for _ = 1, 3000 do
      g.frame()
      if g.gun.over and g.tick >= g.gun.over then g.phase = "retreat" end
      if g.gun.taken > 0 and g.phase ~= "play" then break end
    end
    g.sec = (g.tick - (g.gun.at[#g.gun.at] or g.tick)) * 0.02
    g.n = g.gun.presses
    g.frame(300)
    g.ok("gun")
    check(g.gun.presses == g.n, "gun: nothing after the turn's end")
    return g
  end
  local function skips(g) local n = 0 for _, c in ipairs(g.calls) do if c[1] == "skip" then n = n + 1 end end return n end

  local g = play{hits = true}
  check(g.gun.taken == 2 and g.n == 2 and skips(g) == 0 and g.gun.at[2] - g.gun.at[1] >= 200 and g.sec < 2,
    "gun, two hits: " .. g.names() .. " " .. g.sec)
  g = play{}
  check(g.gun.taken == 2 and g.n == 2 and skips(g) == 0 and g.gun.at[2] - g.gun.at[1] < 120, "gun, a miss: no long wait: " .. g.gun.at[2] - g.gun.at[1])
  g = play{hits = true, kills = 1}
  check(g.gun.taken == 1 and skips(g) == 1 and g.sec < 6, "gun, dead after the first: " .. g.names() .. " " .. g.sec)
  g = play{hits = true, reach = 2}
  check(g.gun.taken == 1 and skips(g) == 1 and g.sec < 6, "gun, out of reach: " .. g.names() .. " " .. g.sec)
  g = play{lost = true}
  check(g.gun.taken == 1 and g.n == 3 and skips(g) == 1 and g.sec < 10, "gun, presses not taken: " .. g.n .. " " .. g.sec)
  g = play{shots = 3, hits = true}
  check(g.gun.taken == 3 and skips(g) == 0, "gun, three shots: " .. g.names())
  g = play{shots = 3, hits = true, kills = 2}
  check(g.gun.taken == 2 and skips(g) == 1 and g.sec < 6, "gun, three shots, dead after two: " .. g.names())

  -- Skip Go refused: the rest goes into the air, clear of worms; with no such way it does nothing, and ends
  g = play{hits = true, kills = 1, refuse = true}
  check(g.gun.taken == 2 and g.n == 2 and g.me.aim >= 1 and g.sec < 2, "gun, into the air: " .. g.names() .. " " .. g.me.aim)
  local yaw = g.me.yaw
  g = play{hits = true, kills = 1, refuse = true, bystander = {x = 80 * math.sin(yaw), y = 250, z = 80 * math.cos(yaw)}}
  check(g.gun.taken == 2 and math.abs(g.ns.EXEC.wrap(g.me.yaw - yaw)) > 0.5, "gun, not past its own: " .. g.me.yaw .. " " .. yaw)
  g = play{hits = true, kills = 1, refuse = true, bystander = {x = 20, y = 50, z = 20}}
  check(g.gun.taken == 2 and g.sec < 2, "gun, a worm right beside it: " .. g.names())
  g = play{hits = true, kills = 1, refuse = true, roof = 0.01, open = true}
  check(g.gun.taken == 2 and g.me.aim <= 0.4 and g.me.aim >= 0 and g.sec < 2, "gun, a roof overhead: lower: " .. g.me.aim .. " " .. g.names())
  g = play{hits = true, kills = 1, refuse = true, roof = 0.01}
  check(g.gun.taken == 1 and g.n == 1 and skips(g) == 1, "gun, walled in: no shot, no loop: " .. g.names())
  g = play{lost = true, refuse = true}
  check(g.n <= 5 and skips(g) == 1, "gun, no press is taken: it gives up: " .. g.n .. " " .. g.names())
end

-- a shotgun's second shot is aimed anew
do
  local g = game()
  g.after = "play"
  local function gun(o) return attack{item = "kWeaponShotgun", key = "Shotgun", family = "hitscan", option = {yaw = #g.specs, pitch = 0.1}} end
  g.plans = {gun}
  g.onFire = function() if g.fired == 2 then g.phase = "retreat" end end      -- the engine ends the play with the last shot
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

-- ---------------------------------------------------------------- a phone's team
do
  local function walkGraph(g)
    local nodes = {}
    for i = 1, 11 do nodes[i] = {(i - 1) * 30, 50, 0, 0} end
    local links = {}
    for i = 1, 10 do links[i] = {i, i + 1, "walk", 500} end
    g.ns.NAV.graph = g.ns.NAV.index({cell = 30, nodes = nodes, links = links}, function() end)
    g.ns.NAV.step = function() return true end
  end
  local function phone(opt)
    opt = opt or {}
    opt.persona, opt.turnMs, opt.level = "companion", opt.turnMs or 120000, 3
    local g = game(opt)
    walkGraph(g)
    g.plans = {function(o) return attack{item = o.force.weapon, target = {id = "w0", slot = o.force.target or 0}} end}
    function g.call(name, p) return g.mock.methods["mod.mentat." .. name](p) end
    return g
  end
  local function result(g) return g.call("state", {}).result or {} end

  -- the answer in time: nothing is posted before it, then the walk, the chosen weapon at the chosen target, at that level
  local g = phone()
  g.turn(3)
  g.frame(1000)
  check(#g.calls == 0 and g.ready and g.call("state", {}).phase == "ordering", "it waits, with the hot seat ended")
  local key = g.call("state", {}).turn
  check(g.call("order", {turn = key, dest = {150, 50, 0}, weapon = "kWeaponGrenade", target = 0}).ok, "order")
  check(g.call("answer", {turn = key, level = 6}).ok, "answer")
  g.frame(1500)
  g.ok("phone in time")
  local f = find(g, "fire")
  check(f and math.abs(g.me.pos.x - 150) < 3 and g.names():find("hold"), "walked to the point: x " .. g.me.pos.x .. " " .. g.names())
  check(find(g, "select")[2] == "kWeaponGrenade", "the chosen weapon")
  local spec = g.specs[#g.specs]
  check(spec.level == 6 and spec.force.order and spec.force.stance == "here" and spec.force.weapon == "kWeaponGrenade"
    and spec.force.target == 0, "the shot's search: the order, at the answer's level")
  check(g.route.level == 6, "the walk at that level")
  local r = result(g)
  check(r.level == 6 and r.arrived and r.fired and r.weapon == "kWeaponGrenade" and r.reason == "ok", "result: " .. tostring(r.reason))
  check(g.call("state", {}).phase == "done", "done")

  -- late: the wait ends 4 s past the 25 s stop, level 1, and the answer is refused
  g = phone()
  g.turn(3)
  g.frame(60)
  key = g.call("state", {}).turn
  check(g.call("order", {turn = key, dest = {300, 50, 0}, weapon = "kWeaponGrenade", target = 0}).ok, "order")
  g.frame(4600)
  check(#g.calls == 0, "still waiting with more than 25 s left")
  g.frame(1500)
  local first = g.calls[1]
  local left = first and 120000 - (first.tick - g.playAt) * 20
  check(first and left <= 21000 and left > 19000, "stops waiting with 21 s left: " .. tostring(left))
  local late = g.call("answer", {turn = key, level = 6})
  check(late.ok == false and late.code == "too_late", "a late answer: " .. late.code)
  g.frame(900)
  g.ok("phone late")
  r = result(g)
  check(r.level == 1 and r.fired and r.weapon == "kWeaponGrenade", "level 1, the chosen weapon still")
  check(g.me.pos.x > 200 and g.me.pos.x < 245 and not r.arrived and r.reason == "unreachable",
    "250 units and no more: x " .. g.me.pos.x .. " " .. tostring(r.reason))

  -- two phone teams take turns: each its own order, level, shot and result; a turn cut short leaves nothing to the next
  g = phone()
  g.mock.notes.mentat["team.3"] = {persona = "companion", level = 3, seed = 5}
  g.options = {{name = "kWeaponBazooka", key = "Bazooka", ammo = -1, targets = {0, 8, 12}},
    {name = "kWeaponGrenade", key = "Grenade", ammo = 2, targets = {0, 8, 12}}}
  local one, two = g.me, {slot = 12, team = 3, name = "Two", alive = true, health = 100, pos = {x = 0, y = 50, z = 0},
    vel = {x = 0, y = 0, z = 0}, yaw = 0, aim = 0, physicsState = 0}
  g.mock.worms[#g.mock.worms + 1] = two
  g.turn(3)
  g.frame(60)
  key = g.call("state", {}).turn
  check(g.call("order", {turn = "next", team = 3, weapon = "kWeaponGrenade", target = 8}).ok, "two phones: the second's next order")
  check(g.call("order", {turn = key, team = 2, weapon = "kWeaponBazooka", target = 12}).ok, "two phones: the first's order")
  g.call("answer", {turn = key, level = 6})
  g.frame(1500)
  g.ok("two phones, the first")
  r = result(g)
  check(r.team == 2 and r.fired and r.level == 6 and r.weapon == "kWeaponBazooka" and r.target == 12, "two phones: the first's shot")
  g.me, g.playAt, g.calls, g.active = two, nil, {}, nil
  g.turn(4)
  g.frame(60)
  key = g.call("state", {}).turn
  local s2 = g.call("state", {})
  check(#g.calls == 0 and s2.team == 3 and s2.worm == 12 and s2.level == nil and s2.order.target == 8, "two phones: the second is asked anew")
  g.call("answer", {turn = key, level = 2})
  g.frame(1500)
  g.ok("two phones, the second")
  r = result(g)
  check(r.team == 3 and r.fired and r.level == 2 and r.weapon == "kWeaponGrenade" and r.target == 8, "two phones: the second's shot")
  g.me, g.playAt, g.calls = one, nil, {}
  g.turn(5)
  g.frame(60)
  g.call("order", {turn = g.call("state", {}).turn, weapon = "kWeaponGrenade", target = 12})
  g.me = two
  g.turn(6)                                           -- the first's turn was cut short
  s2 = g.call("state", {})
  check(s2.team == 3 and s2.order == nil and s2.results[1].turn == "0:5" and s2.results[1].reason == "turn_ended" and s2.results[2].turn == "0:4",
    "two phones: the cut turn's result is its own team's")

  -- tapped in time and on its way: taken after the stop
  g = phone()
  g.turn(3)
  g.frame(60)
  key = g.call("state", {}).turn
  g.frame(4600 + 200)
  check(#g.calls == 0 and g.call("state", {}).phase == "ordering", "past 25 s left and still listening")
  check(g.call("answer", {turn = key, level = 4}).ok, "the answer is taken")
  g.frame(600)
  check(result(g).level == 4, "at its level: " .. tostring(result(g).level))

  -- never: no order, no answer. It stays, and the bazooka goes to the nearest enemy
  g = phone()
  g.mock.worms[3] = {slot = 1, team = 0, alive = true, health = 100, pos = {x = 90, y = 50, z = 0}, vel = {x = 0, y = 0, z = 0}}
  g.turn(3)
  g.frame(6500)
  g.ok("phone never")
  spec = g.specs[#g.specs]
  check(spec.level == 1 and spec.force.weapon == "kWeaponBazooka" and spec.force.target == 1, "bazooka, the nearest")
  r = result(g)
  check(g.names() == "select aim fire" and r.fired and r.reason == "no_answer" and not r.arrived and r.level == 1, "never: " .. g.names())

  -- a turn whose clock never runs: there is still time to answer, to walk and to shoot, inside the 20 s it lasts
  g = phone{noClock = true}
  g.turn(3)
  g.frame(300)
  check(#g.calls == 0 and g.call("state", {}).phase == "ordering", "no clock: still waiting")
  -- the helper takes 25 s off msLeft: what remains is the time to the stop, 6 s from the start of play
  local told, past = g.call("state", {}).msLeft - 25000, (g.tick - g.playAt) * 20
  check(math.abs(told - (6000 - past)) <= 100, "no clock: the phone is told the time to answer: " .. told .. " at " .. past)
  key = g.call("state", {}).turn
  g.call("order", {turn = key, dest = {150, 50, 0}, weapon = "kWeaponGrenade", target = 0})
  -- the PC screen's puzzle clock is the phone's: to the player's stop
  local st = g.ns.REMOTE.stage(2)
  check(st.stage == "puzzle" and math.abs(st.msLeft - (6000 - past)) <= 100, "no clock: the PC shows the phone's clock: " .. st.msLeft)
  check(g.call("answer", {turn = key, level = 6}).ok, "no clock: the answer is taken")
  g.frame(600)
  g.ok("no clock")
  r = result(g)
  check(r.fired and r.arrived and r.reason == "ok", "no clock: " .. tostring(r.reason))

  g = phone{noClock = true}
  g.turn(3)
  g.frame(1000)
  g.ok("no clock, never")
  f = find(g, "fire")
  check(f and (f.tick - g.playAt) * 20 < 20000 and result(g).reason == "no_answer", "no clock, never: " .. g.names())

  -- the retreat after the shot keeps off a mine too, at a level that would risk a fall
  g = phone()
  g.mines = {{pos = {x = 150, y = 50, z = 0}}}
  g.plans = {attack{retreat = {id = "r", kind = "walk", pos = {x = 300, y = 50, z = 0}}}}
  g.turn(3)
  g.frame(60)
  g.call("answer", {turn = g.call("state", {}).turn, level = 6})
  g.frame(1500)
  g.ok("retreat by a mine")
  check(find(g, "fire") and find(g, "hold") and g.me.pos.x > 40 and g.me.pos.x <= 91,
    "the retreat stops short of the mine: " .. g.me.pos.x)

  -- "then hide here": after the shot the worm runs to the point it was told, instead of a retreat of its own, and says it got there
  local function hideTurn(order, plans)
    g = phone()
    if plans then g.plans = plans end
    g.turn(3)
    g.frame(60)
    local turn = g.call("state", {}).turn
    order.turn = turn
    local reply = g.call("order", order)
    g.call("answer", {turn = turn, level = order.level or 6})
    return reply, turn
  end
  local reply = hideTurn({weapon = "kWeaponGrenade", target = 0, hide = {210, 50, 0}},
    {function(o) return attack{item = o.force.weapon, target = {id = "w0", slot = 0}, retreat = {id = "r", kind = "walk", pos = {x = -90, y = 50, z = 0}}} end})
  check(reply.ok and g.call("state", {}).order.hide[1] == 210, "hide: the order takes it, and the state says it")
  g.frame(2000)
  g.ok("hide")
  local fired = find(g, "fire")
  local walkedAfter = false
  for _, c in ipairs(g.calls) do walkedAfter = walkedAfter or (fired and c.tick > fired.tick and c[1] == "hold") end
  r = result(g)
  check(fired and walkedAfter and math.abs(g.me.pos.x - 210) < 31 and r.hid == true and r.fired, "hide: it runs there after the shot, not to its own retreat: x "
    .. g.me.pos.x .. " hid " .. tostring(r.hid))
  check(g.route and g.route.stops[1].x == 210 and g.route.direct, "hide: by the phone's way, straight there")
  -- a mine on the way: it stops short of it, as far as is safe, and says it did not get there
  hideTurn({weapon = "kWeaponGrenade", target = 0, hide = {270, 50, 0}})
  g.mines = {{pos = {x = 150, y = 50, z = 0}}}
  g.frame(2000)
  g.ok("hide by a mine")
  r = result(g)
  check(find(g, "fire") and g.me.pos.x < 120 and r.hid == false, "hide: short of the mine, and not there: x " .. g.me.pos.x .. " " .. tostring(r.hid))
  -- the same order again is a duplicate; another hiding place is a new order
  g = phone()
  g.turn(3)
  g.frame(60)
  local turn = g.call("state", {}).turn
  check(g.call("order", {turn = turn, weapon = "kWeaponGrenade", target = 0, hide = {90, 50, 0}}).code == "ok"
    and g.call("order", {turn = turn, weapon = "kWeaponGrenade", target = 0, hide = {90, 50, 0}}).code == "duplicate"
    and g.call("order", {turn = turn, weapon = "kWeaponGrenade", target = 0, hide = {120, 50, 0}}).code == "ok", "hide: part of the order")
  check(g.call("order", {turn = turn, weapon = "kWeaponGrenade", target = 0, hide = {1, 2}}).code == "bad_target", "hide: a point or nothing")
  -- a move only has no shot, and so no hiding place; nor has a turn below zero, which walks nowhere
  reply = hideTurn({stops = {{150, 50, 0}}, fire = false, hide = {270, 50, 0}})
  check(reply.ok and g.call("state", {}).order.hide == nil, "hide: a move only keeps none")
  g.frame(2000)
  check(result(g).hid == nil and result(g).move, "hide: and its result says nothing of it")
  -- no order to hide: nothing said
  hideTurn({weapon = "kWeaponGrenade", target = 0})
  g.frame(1500)
  check(result(g).fired and result(g).hid == nil, "hide: not asked, not said")
  -- no way there (the search found nothing to walk, or could not start): it takes its own retreat instead, and has not hid
  local retreatPlan = {function(o) return attack{item = o.force.weapon, target = {id = "w0", slot = 0},
    retreat = {id = "r", kind = "walk", pos = {x = -90, y = 50, z = 0}}} end}
  for _, how in ipairs{"empty", "no world"} do
    hideTurn({weapon = "kWeaponGrenade", target = 0, hide = {210, 50, 0}}, retreatPlan)
    local real = g.ns.THINK.start
    g.ns.THINK.start = function(o)
      if o.run == g.ns.REMOTE.route then
        if how == "empty" then return {done = true, plan = {}} end
        return nil, "no active worm"
      end
      return real(o)
    end
    g.frame(2000)
    g.ok("hide, " .. how)
    r = result(g)
    check(find(g, "fire") and r.fired and g.me.pos.x < -20 and r.hid == false and r.reason == "ok",
      "hide, " .. how .. ": the retreat instead: x " .. g.me.pos.x .. " hid " .. tostring(r.hid) .. " " .. tostring(r.reason))
  end
  -- nothing fired: no shot to hide from, and nothing said of hiding
  hideTurn({weapon = "kWeaponGrenade", target = 0, hide = {210, 50, 0}})
  g.seek = function() return nil end
  g.frame(2000)
  g.ok("hide, no shot")
  r = result(g)
  check(not r.fired and r.hid == nil, "hide: no shot, not said: " .. tostring(r.hid) .. " " .. tostring(r.reason))

  -- a steep shore beside it: the first step of a retreat goes it knows not where, and two ticks of it can be a slide into the sea.
  -- It stays. Nor does a walk start there, and the shot is made from where it stands
  -- A plateau whose steep side begins a few steps off is no such shore: the walk sets out
  for _, c in ipairs{{false, 0}, {true, 0}, {true, 7}} do
    local walk, flat = c[1], c[2]
    g = phone()
    g.wum.game.match = (function(m) return function() local r = m() if r then r.waterLevel = 0 end return r end end)(g.wum.game.match)
    g.wum.game.landRay = function(x, y, z, _, y2)
      local h = 50 - math.max(0, math.abs(z) - flat) * 1.2
      return h > -40 and (y - h) / (y - y2) or nil
    end
    g.plans = {attack{retreat = {id = "r", kind = "walk", pos = {x = 300, y = 50, z = 0}}}}
    g.turn(3)
    g.frame(60)
    local turn = g.call("state", {}).turn
    if walk then g.call("order", {turn = turn, stops = {{150, 50, 0}}, weapon = "kWeaponBazooka", target = 0}) end
    g.call("answer", {turn = turn, level = 6})
    g.frame(2500)
    g.ok("a steep shore")
    check(find(g, "fire") and (find(g, "hold") ~= nil) == (flat > 0) and result(g).fired, "no blind step on a steep shore" .. (walk and ", walk" or ", retreat"))
  end

  -- an answer and no order
  g = phone()
  g.turn(3)
  g.frame(60)
  g.call("answer", {turn = g.call("state", {}).turn, level = 5})
  g.frame(600)
  check(g.names() == "select aim fire" and result(g).reason == "no_order" and result(g).level == 5, "no order: " .. g.names())

  -- an order given before the turn
  g = phone()
  g.call("order", {turn = "next", weapon = "kWeaponGrenade"})
  g.turn(3)
  g.frame(60)
  g.call("answer", {turn = g.call("state", {}).turn, level = 2})
  g.frame(600)
  check(find(g, "select")[2] == "kWeaponGrenade" and result(g).reason == "ok", "the early order: " .. g.names())

  -- the walk fails (a wall): it shoots from where it is
  g = phone()
  g.wall = true
  g.turn(3)
  g.frame(60)
  key = g.call("state", {}).turn
  g.call("order", {turn = key, dest = {150, 50, 0}, weapon = "kWeaponGrenade", target = 0})
  g.call("answer", {turn = key, level = 6})
  g.frame(2000)
  g.ok("failed walk")
  r = result(g)
  check(find(g, "fire") and not r.arrived and r.fired and r.weapon == "kWeaponGrenade" and r.reason == "walk_failed",
    "failed walk: " .. tostring(r.reason) .. " " .. g.names())

  local function crateAt(x, more)
    local c = {handle = x, pos = {x = x, y = 50, z = 0}}
    for k, v in pairs(more or {}) do c[k] = v end
    return c
  end
  local function send(g, order, answer)
    g.turn(3)
    g.frame(60)
    local key = g.call("state", {}).turn
    order.turn = key
    local reply = g.call("order", order)
    check(reply.ok, "order: " .. tostring(reply.code))
    if answer then g.call("answer", {turn = key, level = answer}) end
    return key
  end
  -- no shot for the ordered pair, nor any other: nothing is fired blind, and the turn is skipped
  local function decline(weapons)
    return function(o)
      if weapons[o.force.weapon] then return {kind = "skip", ranked = {}} end
      return attack{item = o.force.weapon}
    end
  end
  local function order(g, weapon)
    g.turn(3)
    g.frame(60)
    local key = g.call("state", {}).turn
    g.call("order", {turn = key, weapon = weapon, target = 0})
    g.call("answer", {turn = key, level = 6})
    g.frame(1500)
  end
  local function searched(g)
    local out = {}
    for _, s in ipairs(g.specs) do
      if s.force then out[#out + 1] = s.force.weapon end
    end
    return table.concat(out, " ")
  end
  g = phone()
  g.plans = {decline{kWeaponGrenade = true}}
  order(g, "kWeaponGrenade")
  g.ok("no shot")
  r = result(g)
  check(not find(g, "fire") and find(g, "skip") and r.fired == false and r.reason == "no_shot" and r.weapon == "kWeaponGrenade",
    "skips, and says why: " .. tostring(r.reason) .. " " .. g.names())
  check(searched(g) == "kWeaponGrenade", "only the order is searched: " .. searched(g))

  -- the same after a walk
  g = phone()
  g.plans = {decline{kWeaponGrenade = true}}
  send(g, {stops = {{150, 50, 0}}, weapon = "kWeaponGrenade", target = 0}, 6)
  g.frame(2000)
  g.ok("walk, no shot")
  r = result(g)
  check(not find(g, "fire") and find(g, "skip") and r.stops[1] and r.reason == "no_shot", "walked, then held fire: " .. g.names())

  -- the game refuses the chosen weapon: another takes the shot, and the player is told
  g = phone()
  g.seek = function(o)
    return {item = o.no.kWeaponGrenade and "kWeaponBazooka" or "kWeaponGrenade", slot = 0, step = "order", how = "clear", why = "reach"}
  end
  local take = g.ns.EXEC.take
  g.ns.EXEC.take = function(T, item)
    if item == "kWeaponGrenade" then return nil, "no-ammo" end
    return take(T, item)
  end
  order(g, "kWeaponGrenade")
  g.ok("refused")
  r = result(g)
  check(find(g, "fire") and not find(g, "skip") and r.reason == "fallback_shot" and r.weapon == "kWeaponBazooka"
    and r.asked.weapon == "kWeaponGrenade" and r.target == 0, "another weapon: " .. tostring(r.reason) .. " " .. g.names())

  -- the target died before the shot
  g = phone()
  g.turn(3)
  g.frame(60)
  key = g.call("state", {}).turn
  g.call("order", {turn = key, weapon = "kWeaponGrenade", target = 0})
  for _, w in ipairs(g.mock.worms) do
    if w.slot == 0 then w.alive = false end
  end
  g.mock.worms[3] = {slot = 1, team = 0, alive = true, health = 100, pos = {x = 90, y = 50, z = 0}, vel = {x = 0, y = 0, z = 0}}
  g.seek = function(o) return o.target == nil and {item = o.weapon, slot = 1, step = "target", how = "clear", why = "reach"} end
  g.call("answer", {turn = key, level = 6})
  g.frame(1500)
  g.ok("target gone")
  r = result(g)
  check(find(g, "fire") and r.reason == "fallback_shot" and r.why == "gone" and r.target == 1 and r.asked.target == 0
    and r.weapon == "kWeaponGrenade", "the same weapon at another: " .. tostring(r.reason))

  -- the same, with nobody else it can hit
  g = phone()
  g.seek = function() end
  g.turn(3)
  g.frame(60)
  key = g.call("state", {}).turn
  g.call("order", {turn = key, weapon = "kWeaponGrenade", target = 0})
  g.mock.worms[2].alive = false
  g.call("answer", {turn = key, level = 6})
  g.frame(1500)
  g.ok("nobody left")
  r = result(g)
  check(not find(g, "fire") and find(g, "skip") and r.reason == "target_gone", "nothing to shoot at: " .. tostring(r.reason))

  -- the shot needs a walk: there, then the shot from where the worm then stands; and "arrived" is not claimed for it
  local function placeAt(n, more)
    local path, kinds = {}, {}
    for i = 2, n do path[#path + 1], kinds[#kinds + 1] = i, "walk" end
    local s = {id = "n" .. n, kind = "walk", node = n, pos = {x = (n - 1) * 30, y = 50, z = 0}, path = path, kinds = kinds, from = 1,
      dist = (n - 1) * 30, ms = (n - 1) * 500, level = 1}
    for k, v in pairs(more or {}) do s[k] = v end
    return s
  end
  g = phone()
  g.seek = function(o, n)
    return {item = o.weapon, slot = 0, stance = n == 1 and placeAt(5) or nil, step = "order", how = "clear", why = "reach"}
  end
  order(g, "kWeaponGrenade")
  g.ok("a walk for the shot")
  r = result(g)
  check(math.abs(g.me.pos.x - 120) < 3 and find(g, "fire") and r.fired and r.reason == "ok" and r.closer and not r.arrived and r.stops == nil
    and r.asked == nil and r.target == 0, "walked, then shot: x " .. g.me.pos.x .. " " .. tostring(r.reason))
  check(g.seeks[1].budget == 1000 and g.seeks[1].level == 6 and g.seeks[1].till - g.tick * 20 < 120000, "inside the level's walk")

  -- a press the game does not take (no shell, the ammo is still there, the turn goes on): the order goes on with something else
  local function dud(after)
    local g = phone()
    g.ammo = {kWeaponGrenade = 1, kWeaponBazooka = -1}
    g.seek = function(o)
      if not o.bad["kWeaponGrenade@0"] then return {item = "kWeaponGrenade", slot = 0, step = "order", how = "clear", why = "reach"} end
      g.dud = false
      return {item = "kWeaponBazooka", slot = 0, step = "weapon", how = "clear", why = "reach"}
    end
    g.dud = true
    g.turn(3)
    g.frame(60)
    local key = g.call("state", {}).turn
    g.call("order", {turn = key, weapon = "kWeaponGrenade", target = 0})
    g.call("answer", {turn = key, level = 6})
    for _ = 1, 1500 do
      g.frame(1)
      if after and find(g, "fire") then after(g) end
    end
    g.ok("a press that does nothing")
    return g, result(g)
  end
  g, r = dud()
  check(r.fired and r.weapon == "kWeaponBazooka" and r.reason == "fallback_shot" and #g.seeks == 2, "a dud press: the next shot: " .. tostring(r.reason) .. " " .. #g.seeks)
  g, r = dud(function(g) g.ammo.kWeaponGrenade = 0 end)
  check(#g.seeks == 1, "but not when it was used up: " .. #g.seeks)

  -- a blow: the last steps go to the very spot beside the enemy
  g = phone()
  g.seek = function(o)
    local s = placeAt(10, {spot = {x = 282, y = 50, z = 0}})
    s.node, s.goal = nil, s.node
    return {item = o.weapon, slot = 0, stance = s, step = "order", how = "clear", why = "reach"}
  end
  order(g, "kWeaponGrenade")
  g.ok("a blow")
  check(math.abs(g.me.pos.x - 282) < 3 and result(g).fired, "beside it: x " .. g.me.pos.x)

  -- no shot there after all: the search goes on from that place, which is not offered again
  g = phone()
  g.plans = {function(o)
    if g.me.pos.x < 80 then return {kind = "skip", ranked = {}} end
    return attack{item = o.force.weapon}
  end}
  g.seek = function(o, n)
    if n == 1 then return {item = o.weapon, slot = 0, stance = placeAt(2), step = "order", how = "clear", why = "reach"} end
    check(o.worse["kWeaponGrenade@0/n2"] and o.budget < 1000, "what failed is told to the next search")
    if n == 2 then return {item = "kWeaponBazooka", slot = 0, stance = placeAt(5, {from = 2, path = {3, 4, 5}, kinds = {"walk", "walk", "walk"}}),
      step = "weapon", how = "clear", why = "reach"} end
  end
  order(g, "kWeaponGrenade")
  g.ok("the second try")
  r = result(g)
  check(r.fired and r.weapon == "kWeaponBazooka" and r.asked.weapon == "kWeaponGrenade" and r.reason == "fallback_shot" and #g.seeks == 2,
    "the second place: " .. tostring(r.reason) .. " " .. #g.seeks)

  -- a walk that ends off its mark loses the shot: one search there and then the next try, for a blow too. The planner's own retry
  -- after a walk (any target, then the same walk again) is for computer teams, and takes none of a phone's time
  for _, item in ipairs{"kWeaponFirePunch", "kWeaponGrenade"} do
    g = phone()
    g.options = {{name = item, key = item:sub(8), ammo = -1, targets = {0}}}
    local asks = {}
    g.plans = {function(o)
      asks[#asks + 1] = {stance = o.force.stance, target = o.force.target, weapon = o.force.weapon, x = g.me.pos.x, tick = g.tick}
      if g.me.pos.x < 80 then return {kind = "skip", ranked = {}} end
      return attack{item = o.force.weapon}
    end}
    g.seek = function(o, n)
      if n == 1 then return {item = o.weapon, slot = 0, stance = placeAt(2), step = "order", how = "clear", why = "reach"} end
      if n == 2 then return {item = o.weapon, slot = 0, stance = placeAt(5, {from = 2, path = {3, 4, 5}, kinds = {"walk", "walk", "walk"}}),
        step = "order", how = "clear", why = "reach"} end
    end
    order(g, item)
    g.ok("one retry, " .. item)
    r = result(g)
    -- (this mock game has no numbers for a blow, so only the grenade is let go)
    check((r.fired and r.weapon == item and r.reason == "ok" and #g.seeks == 2) or item == "kWeaponFirePunch", item .. " after the second walk: " .. tostring(r.reason))
    check(#asks == 2 and asks[1].x < 80 and asks[2].x > 80, item .. ": one look at each place, not " .. #asks)
    for _, a in ipairs(asks) do check(a.stance == "here" and a.target == 0 and a.weapon == item, item .. ": only what was ordered") end
  end

  -- a wall on the way to the shot: the search goes on from where the worm is, and a shot from there is taken
  g = phone()
  g.wall = true
  g.seek = function(o, n)
    if n == 1 then return {item = o.weapon, slot = 0, stance = placeAt(5), step = "order", how = "clear", why = "reach"} end
    return {item = "kWeaponBazooka", slot = 0, step = "weapon", how = "near", why = "reach"}
  end
  order(g, "kWeaponGrenade")
  g.ok("a wall before the shot")
  r = result(g)
  check(r.fired and r.weapon == "kWeaponBazooka" and not r.closer and r.reason == "fallback_shot", "from here then: " .. tostring(r.reason))

  -- searches and walks that come to nothing end in time for the skip
  g = phone{turnMs = 45000}
  g.plans = {function() return {kind = "skip", ranked = {}} end}
  g.seek = function(o, n) return {item = "kWeapon" .. n, slot = 0, stance = placeAt(2 + n % 3), step = "target", how = "near", why = "reach"} end
  order(g, "kWeaponGrenade")
  g.ok("all in vain")
  check(not find(g, "fire") and find(g, "skip") and #g.seeks <= 7, "skips after " .. #g.seeks .. " tries")

  -- a rock the graph knows nothing of, three of its links wide: the worm goes round it, and gets there
  local function grid(g, nx, nz)
    local nodes, links = {}, {}
    for j = 0, nz - 1 do
      for i = 0, nx - 1 do
        nodes[#nodes + 1] = {i * 30, 50, (j - nz // 2) * 30, 0}
        local n = #nodes
        if i > 0 then links[#links + 1] = {n - 1, n, "walk", 500} links[#links + 1] = {n, n - 1, "walk", 500} end
        if j > 0 then links[#links + 1] = {n - nx, n, "walk", 500} links[#links + 1] = {n, n - nx, "walk", 500} end
      end
    end
    g.ns.NAV.graph = g.ns.NAV.index({cell = 30, nodes = nodes, links = links}, function() end)
  end
  g = phone()
  grid(g, 11, 9)
  g.block = function(x, z) return x > 80 and x < 130 and math.abs(z) < 45 end
  send(g, {stops = {{240, 50, 0}}, fire = false}, 6)
  g.frame(4500)
  g.ok("a rock on the way")
  r = result(g)
  check(r.stops[1] and r.arrived and r.reason == "ok", "round the rock: x " .. g.me.pos.x .. " z " .. g.me.pos.z .. " " .. tostring(r.reason))

  -- a jump that comes down well past its mark, off the graph: back to it, and on to the stop
  g = phone()
  g.jumpBy = 130
  g.ns.NAV.graph = g.ns.NAV.index({cell = 30, nodes = {{0, 50, 0, 0}, {30, 50, 0, 0}, {110, 50, 0, 0}, {110, 50, 30, 0}, {110, 50, 60, 0}, {110, 50, 90, 0}},
    links = {{1, 2, "walk", 500}, {2, 3, "jump", 900}, {3, 4, "walk", 500}, {4, 5, "walk", 500}, {5, 6, "walk", 500}}}, function() end)
  send(g, {stops = {{110, 50, 90}}, fire = false}, 6)
  g.frame(4500)
  g.ok("a long jump")
  check(g.jumps == 1 and result(g).stops[1], "past its mark, and still there: x " .. g.me.pos.x .. " z " .. g.me.pos.z)

  -- jumps up a ledge as a real map answered them: how far and how high the arc lands in the middle, 6 units to the left and to the right,
  -- and whether the worm got up there
  g = phone()
  for i, j in ipairs{{62, 35, 65, 31, 24, 42, false}, {57, 42, 63, 35, 57, 43, false}, {62, 36, 64, 33, 34, 50, false}, {61, 37, 61, 37, 62, 37, true},
    {64, 34, 65, 31, 6, 1, true}, {59, 40, 59, 40, 59, 40, true}, {77, 8, 77, 8, 77, 8, true}} do
    g.wum.game.sweep = function(p)
      local k = p.x < -1 and 5 or p.x > 1 and 3 or 1
      return {x = 0, y = 50 + j[k + 1], z = j[k], t = 900}
    end
    local fits = g.ns.EXEC.hopFits("jump", {x = 0, y = 50, z = 0}, 0, {x = 0, y = 50 + j[2], z = j[1]})
    check(fits == j[7], "jump " .. i .. " up a ledge: " .. tostring(fits))
  end

  -- a ledge: the ground beside it is a small drop, but a worm that walks off flies on, over the deep end. A drop of 140 units does
  -- not hurt, but the way goes on up here, so the worm does not take it
  local function cliff(g, beyond)
    g.wum.game.landRay = function(x, y, z, _, y2)
      local h = x < 100 and 50 or x < 125 and 25 or beyond
      return h and (y - h) / (y - y2) or nil
    end
    g.wum.game.sweep = function(p, v, a, maxMs)
      for t = 0, maxMs or 4000, 10 do         -- (the game's own sweep has a limit of its own)
        local x, y = p.x + v.x * t, p.y + v.y * t + a.y * t * t / 2
        local h = x < 100 and 50 or x < 125 and 25 or beyond
        if h and y < h then return {x = x, y = h, z = p.z, t = t} end
      end
    end
  end
  for _, c in ipairs{{-500, "fall"}, {false, "sea"}, {-90, "fall"}, {25}} do
    g = phone()
    cliff(g, c[1])
    send(g, {stops = {{240, 50, 0}}, fire = false}, 6)
    g.frame(4500)
    g.ok("a ledge")
    if c[2] then check(g.me.pos.x < 100 and not result(g).arrived, "stops at the ledge over a " .. c[2] .. ": x " .. g.me.pos.x)
    else check(g.me.pos.x > 230 and result(g).arrived, "a small drop is no bar: x " .. g.me.pos.x) end
  end
  -- when the game has no answer for a look ahead (another search used them up), it looks again rather than trust it
  g = phone()
  cliff(g, -500)
  local see, asked = g.wum.game.landRay, 0
  g.wum.game.landRay = function(...)
    asked = asked + 1
    if asked % 3 ~= 0 then return nil, "budget" end
    return see(...)
  end
  send(g, {stops = {{240, 50, 0}}, fire = false}, 6)
  g.frame(4500)
  g.ok("no answer")
  check(g.me.pos.x < 100 and g.me.pos.x > 60, "looks again: x " .. g.me.pos.x)

  -- "just walk" to where the worm stands is an order to stay: nobody is told it got anywhere
  g = phone()
  g.turn(3)
  g.frame(60)
  key = g.call("state", {}).turn
  g.call("order", {turn = key, stops = {{4, 50, 0}}, fire = false})
  g.call("answer", {turn = key, level = 6})
  g.frame(900)
  g.ok("stay")
  r = result(g)
  check(not find(g, "hold") and find(g, "skip") and r.move and not r.arrived and r.stops == nil and r.reason == "ok", "stays: " .. g.names())

  -- without an order the shot has to be one that hurts none of its own; with none such, nothing is fired
  g = phone()
  g.plans = {function(o)
    if o.force.safe then return {kind = "skip", ranked = {}} end
    return attack{item = o.force.weapon}
  end}
  g.turn(3)
  g.frame(60)
  g.call("answer", {turn = g.call("state", {}).turn, level = 6})
  g.frame(1500)
  g.ok("unsafe")
  r = result(g)
  check(not find(g, "fire") and find(g, "skip") and r.reason == "no_shot", "no order, no harm: " .. g.names())

  -- a weapon that fires with its cursor's or scope's click (sniper, homing, a strike) is told as fired, and nothing follows
  g = phone()
  local of = g.ns.FAMILY.of
  g.ns.FAMILY.of = function(k)
    return {exec = function(T) return g.ns.EXEC.call(T, "scope", "target", {x = 300, y = 50, z = 0, commit = true}) end}, of(k)
  end
  order(g, "kWeaponGrenade")
  g.ok("scope")
  r = result(g)
  check(r.fired and r.weapon == "kWeaponGrenade" and r.reason == "ok" and find(g, "target") and not find(g, "skip"),
    "a scope shot is a shot: " .. tostring(r.reason) .. " " .. g.names())

  -- nothing at all can be fired: still an input
  g = phone()
  g.refuse = {select = "no-ammo"}
  order(g, "kWeaponGrenade")
  g.ok("nothing")
  check(find(g, "skip") and not find(g, "fire") and result(g).fired == false and result(g).reason == "no_shot", "skips: " .. g.names())

  -- the turn ends while waiting: a result all the same, and nothing posted
  g = phone()
  g.turn(3)
  g.frame(100)
  g.phase = "settle"
  g.frame(20)
  g.ok("ended while waiting")
  check(#g.calls == 0 and result(g).reason == "turn_ended" and result(g).fired == false, "turn_ended")

  -- a move only: the walk, then Skip Go, and nothing is fired; with no answer either
  g = phone()
  send(g, {stops = {{150, 50, 0}}, fire = false}, 6)
  g.frame(1500)
  g.ok("move only")
  r = result(g)
  check(not find(g, "fire") and find(g, "skip") and math.abs(g.me.pos.x - 150) < 3, "walks, skips, never fires: " .. g.names())
  check(r.move and r.arrived and r.fired == false and r.weapon == nil and r.reason == "ok" and r.stops[1] == true and #r.stops == 1,
    "move only result: " .. tostring(r.reason))
  g = phone()
  send(g, {stops = {{900, 50, 0}}, fire = false})
  g.frame(6500)
  g.ok("move only, no answer")
  r = result(g)
  check(not find(g, "fire") and find(g, "skip") and not r.arrived and r.stops[1] == false and r.reason == "unreachable" and g.me.pos.x > 200,
    "level 1 reach, still no shot: " .. g.names())
  g = phone()
  g.wall = true
  send(g, {stops = {{150, 50, 0}}, fire = false}, 6)
  g.frame(2000)
  g.ok("move only into a wall")
  check(not find(g, "fire") and find(g, "skip") and result(g).reason == "walk_failed", "a failed walk is no reason to fire")

  -- stops in order, a crate on the way picked up, then the shot
  g = phone()
  g.crates = {crateAt(90, {gives = "kWeaponHolyHandGrenade", heals = 25})}
  send(g, {stops = {{150, 50, 0}, {60, 50, 0}}, weapon = "kWeaponGrenade", target = 0}, 6)
  check(g.call("state", {}).order.stops[2][1] == 60, "the stops are echoed")
  g.frame(3000)
  g.ok("two stops and a shot")
  r = result(g)
  check(r.stops[1] and r.stops[2] and r.arrived and r.fired and r.weapon == "kWeaponGrenade" and r.reason == "ok" and not r.move,
    "both stops, then the shot: " .. tostring(r.reason) .. " x " .. g.me.pos.x)
  check(math.abs(g.me.pos.x - 60) < 6, "the last stop is where it ends: " .. g.me.pos.x)
  check(r.crates == 1 and r.health == 25 and #r.gained == 1 and r.gained[1].id == "kWeaponHolyHandGrenade"
    and r.gained[1].name == "Holy Hand Grenade" and r.gained[1].count == 1, "what was picked up: " .. tostring(r.crates))

  -- a crate that is a stop (tapped on the map), and one too far off the way to be worth it
  g = phone()
  g.crates = {crateAt(150)}
  send(g, {stops = {{150, 50, 0}}, fire = false}, 6)
  g.frame(1500)
  g.ok("a crate as a stop")
  r = result(g)
  check(r.crates == 1 and r.health == nil and r.gained == nil and r.stops[1], "a crate with nothing to show: " .. tostring(r.crates))

  -- no order: no walk, so no crate, as before
  g = phone()
  g.crates = {crateAt(30)}
  g.turn(3)
  g.frame(60)
  g.call("answer", {turn = g.call("state", {}).turn, level = 6})
  g.frame(900)
  r = result(g)
  check(r.crates == nil and r.stops == nil and r.fired and not r.move and not find(g, "hold"), "no order stays put")

  -- a mine on the way: the worm keeps off it and says the stop was not reached
  g = phone()
  g.mines = {{pos = {x = 150, y = 50, z = 0}}}
  send(g, {stops = {{300, 50, 0}}, fire = false}, 6)
  g.frame(1500)
  g.ok("mine")
  r = result(g)
  check(g.me.pos.x <= 91 and g.me.pos.x > 60 and not r.stops[1] and r.reason == "unreachable", "stops short of the mine: " .. g.me.pos.x)

  -- a later shot of a phone's gun goes elsewhere only when its target is gone
  for _, dies in ipairs{false, true} do
    g = phone()
    g.after = "play"
    g.plans = {function(o)
      if o.force.target then
        if #g.specs > 1 then return {kind = "skip", ranked = {}} end      -- no second shot at it from here
        return attack{item = "kWeaponShotgun", key = "Shotgun", family = "hitscan"}
      end
      return attack{item = "kWeaponShotgun", key = "Shotgun", family = "hitscan", target = {id = "w1", slot = 1}}
    end}
    g.mock.worms[3] = {slot = 1, team = 0, alive = true, health = 100, pos = {x = 90, y = 50, z = 0}, vel = {x = 0, y = 0, z = 0}}
    g.onFire = function()
      if g.fired == 2 then g.phase = "retreat" end      -- the engine ends the play with the last shot
      if dies then
        for _, w in ipairs(g.mock.worms) do
          if w.slot == 0 then w.alive = false end
        end
      end
    end
    order(g, "kWeaponShotgun")
    g.frame(600)
    g.ok("second shot")
    check(g.fired == (dies and 2 or 1), "another target only for a dead one: " .. tostring(g.fired) .. " " .. tostring(dies))
    check((find(g, "skip") ~= nil) == not dies, "the shot not made is skipped: " .. g.names())
  end

  -- the worm dies between a gun's shots: the first was fired, and the result says so
  g = phone()
  g.after = "play"
  g.plans = {function() return attack{item = "kWeaponShotgun", key = "Shotgun", family = "hitscan"} end}
  g.onFire = function() g.me.alive = false end
  order(g, "kWeaponShotgun")
  g.ok("died mid-gun")
  r = result(g)
  check(r.fired and r.weapon == "kWeaponShotgun" and r.reason == "turn_ended", "fired, then over: " .. tostring(r.fired))

  -- below zero (an answer of level 0): no walk, whatever the order; the worm fires at its own feet, straight down, at the least
  -- power and the shortest fuse, with no error. The ordered weapon when it can hurt it, else the panel's worst for it, else nothing
  local function zero(panel, opts)
    g = phone()
    local weapons = {}
    for k, v in pairs(WEAPONS) do weapons[k] = v end
    weapons.kWeaponGrenade = {IsAimedWeapon = true, IsPoweredWeapon = true, BasePower = 0.1, MaxPower = 0.6, MinAimAngle = -1.3,
      MaxAimAngle = 1.5, WormDamageMagnitude = 50, WormDamageRadius = 60, DetonatesOnExpiry = true, HasAdjustableFuse = true,
      LifeTime = 3000}
    weapons.kWeaponHolyHandGrenade = {IsAimedWeapon = true, IsPoweredWeapon = true, BasePower = 0.1, MaxPower = 0.6,
      MinAimAngle = -1.4, MaxAimAngle = 1.5, WormDamageMagnitude = 100, WormDamageRadius = 120, DetonatesAtRest = true}
    weapons.kWeaponClusterGrenade = {IsAimedWeapon = true, IsPoweredWeapon = true, BasePower = 0.1, MaxPower = 0.6,
      MinAimAngle = -1.4, MaxAimAngle = 1.5, WormDamageMagnitude = 20, WormDamageRadius = 40, DetonatesOnExpiry = true,
      NumBomblets = 5, BombletWeaponName = "kWeaponClusterBomblet"}
    weapons.kWeaponClusterBomblet = {BasePower = 0.1, WormDamageMagnitude = 30, WormDamageRadius = 40, DetonatesOnLandImpact = true}
    weapons.kWeaponBananaBomb = {IsAimedWeapon = true, IsPoweredWeapon = true, BasePower = 0.1, MaxPower = 0.6,
      MinAimAngle = -1.4, MaxAimAngle = 1.5, WormDamageMagnitude = 80, WormDamageRadius = 100, DetonatesOnExpiry = true,
      NumBomblets = 5, BombletWeaponName = "kWeaponClusterBomblet"}
    weapons.kWeaponDynamite = {BasePower = 0.01, MaxPower = 0.01, WormDamageMagnitude = 75, WormDamageRadius = 100,
      DetonatesOnExpiry = true, LifeTime = 5000, RetreatTimeOverride = 5000}
    g.mock.weapons = weapons
    g.ammo = panel
    g.options = opts
    g.wum.pilot.fuse = function(n)
      g.calls[#g.calls + 1] = {"fuse", n, tick = g.tick, phase = g.phase}
      g.nextId = g.nextId + 1
      g.pend[#g.pend + 1] = {at = g.tick + 2, id = g.nextId, fn = function() g.fuse = n end, args = {}}
      return g.nextId
    end
    g.turn(3)
    g.frame(60)
    return g.call("state", {}).turn
  end

  -- the ordered grenade, with a walk and a target asked for: none of it, but the grenade at its feet on a 1 s fuse
  key = zero({kWeaponBazooka = -1, kWeaponGrenade = 2, kWeaponHolyHandGrenade = 1})
  check(g.call("order", {turn = key, dest = {150, 50, 0}, weapon = "kWeaponGrenade", target = 0, hide = {270, 50, 0}}).ok, "below zero: order")
  local a0 = g.call("answer", {turn = key, level = 0})
  check(a0.ok and a0.code == "ok", "below zero: an answer of 0 is taken")
  check(g.call("answer", {turn = key, level = 0}).code == "duplicate", "below zero: and is the answer")
  g.frame(1500)
  g.ok("below zero, ordered")
  check(not find(g, "hold") and g.me.pos.x == 0 and g.route == nil and #g.specs == 0, "below zero: no walk, nothing searched: " .. g.names())
  check(find(g, "select")[2] == "kWeaponGrenade" and g.fuse == 1, "below zero: the ordered grenade, 1 s fuse: " .. g.names())
  local a = find(g, "aim")[2]
  check(a.pitch == -1.3 and a.yaw == 0 and find(g, "fire")[2].holdTicks == 2, "below zero: straight down, the least power, no error: "
    .. a.yaw .. " " .. a.pitch .. " " .. find(g, "fire")[2].holdTicks)
  r = result(g)
  check(r.hid == nil, "below zero: it never hides, and says nothing of it")
  check(r.level == 0 and r.fired and r.weapon == "kWeaponGrenade" and r.reason == "self_destruct" and not r.arrived,
    "below zero: result " .. tostring(r.reason) .. " " .. tostring(r.level))
  check(logged(g, "below zero: worm fires kWeaponGrenade at its own feet"), "below zero: the log says so")
  check(g.call("state", {}).level == 0, "below zero: the state's level")

  -- a move only, and a gun ordered before: the panel's item whose main blast would hurt it most (the holy hand grenade, 100;
  -- the cluster's 20 and its bomblets are not counted, for those scatter and may land on others)
  key = zero({kWeaponBazooka = -1, kWeaponShotgun = 1, kWeaponHolyHandGrenade = 1, kWeaponClusterGrenade = 1, kWeaponGrenade = 0})
  check(g.call("order", {turn = key, stops = {{150, 50, 0}}, fire = false}).ok, "below zero: move order")
  g.call("answer", {turn = key, level = 0})
  g.frame(1500)
  g.ok("below zero, move")
  r = result(g)
  check(not find(g, "hold") and g.me.pos.x == 0 and r.fired and r.weapon == "kWeaponHolyHandGrenade" and r.reason == "self_destruct",
    "below zero, a move order: no walk, the holy hand grenade: " .. g.names() .. " " .. tostring(r.weapon))
  check(find(g, "aim")[2].pitch == -1.4, "below zero: as low as it goes")
  -- what scatters bomblets comes last, however big its own blast (banana 80 against a grenade's 50)
  key = zero({kWeaponBananaBomb = 1, kWeaponGrenade = 1})
  g.call("answer", {turn = key, level = 0})
  g.frame(1500)
  g.ok("below zero, bomblets last")
  check(result(g).weapon == "kWeaponGrenade", "below zero: the grenade before the banana bomb: " .. tostring(result(g).weapon))
  -- but it is still fired when nothing else will do
  key = zero({kWeaponClusterGrenade = 1, kWeaponShotgun = 1})
  g.call("answer", {turn = key, level = 0})
  g.frame(1500)
  check(result(g).weapon == "kWeaponClusterGrenade" and result(g).fired, "below zero: the cluster when there is nothing else: "
    .. tostring(result(g).weapon))
  -- a panel that cannot be read and no weapon ordered: the bazooka
  key = zero({})
  g.call("answer", {turn = key, level = 0})
  g.frame(1500)
  g.ok("below zero, no panel")
  r = result(g)
  check(r.fired and r.weapon == "kWeaponBazooka" and r.reason == "self_destruct",
    "below zero, no panel, no order: the bazooka: " .. g.names() .. " " .. tostring(r.weapon))

  key = zero({kWeaponShotgun = 1, kWeaponHolyHandGrenade = 1, kWeaponBazooka = 3},
    {{name = "kWeaponShotgun", key = "Shotgun", ammo = 1, targets = {0}}})
  check(g.call("order", {turn = key, weapon = "kWeaponShotgun", target = 0}).ok, "below zero: a gun order")
  g.call("answer", {turn = key, level = 0})
  g.frame(1500)
  r = result(g)
  check(r.weapon == "kWeaponHolyHandGrenade" and r.reason == "self_destruct" and logged(g, "(instead of kWeaponShotgun)"),
    "below zero: a gun cannot do it, the holy hand grenade can: " .. tostring(r.weapon))

  -- dynamite (75) beats a grenade (50): it is put down at its feet, and the worm stays beside it, nothing more after the drop
  key = zero({kWeaponGrenade = 2, kWeaponDynamite = 1, kWeaponShotgun = 1})
  g.call("answer", {turn = key, level = 0})
  g.frame(2500)
  g.ok("below zero, dynamite")
  r = result(g)
  local fired = find(g, "fire")
  local after = {}
  for _, c in ipairs(g.calls) do
    if fired and c.tick > fired.tick then after[#after + 1] = c[1] end
  end
  check(r.fired and r.weapon == "kWeaponDynamite" and r.reason == "self_destruct" and find(g, "select")[2] == "kWeaponDynamite",
    "below zero: dynamite hurts more than a grenade: " .. tostring(r.weapon))
  check(not find(g, "hold") and g.me.pos.x == 0 and g.me.pos.z == 0 and #after == 0,
    "below zero: no retreat from the dynamite: " .. table.concat(after, " "))
  -- the ordered weapon still comes first, though the dynamite would hurt more
  key = zero({kWeaponGrenade = 2, kWeaponDynamite = 1})
  g.call("order", {turn = key, weapon = "kWeaponGrenade", target = 0})
  g.call("answer", {turn = key, level = 0})
  g.frame(1500)
  check(result(g).weapon == "kWeaponGrenade", "below zero: the order first: " .. tostring(result(g).weapon))

  -- nothing in the panel can hurt it: it skips, and says so
  key = zero({kWeaponShotgun = 1, kWeaponBazooka = 0}, {{name = "kWeaponShotgun", key = "Shotgun", ammo = 1, targets = {0}}})
  g.call("order", {turn = key, weapon = "kWeaponShotgun", target = 0})
  g.call("answer", {turn = key, level = 0})
  g.frame(1500)
  g.ok("below zero, nothing")
  r = result(g)
  check(not find(g, "fire") and find(g, "skip") and not r.fired and r.reason == "self_destruct_failed" and r.level == 0,
    "below zero, nothing to fire: " .. g.names() .. " " .. tostring(r.reason))

  -- an AI team that is no phone's plays as before, with its own walk
  g = game()
  g.plans = {attack()}
  g.turn(1)
  g.frame(400)
  check(g.names() == "select aim fire" and #g.mock.published > 0 and not g.mock.methods["mod.mentat.state"]({}).yours, "others")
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
