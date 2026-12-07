-- The shot solver on mock land: flat at y = 70 for x < edge, open sea beyond.
local H = require("harness")
local _, _, ns = H.load()
local PHYS, BALL, CHAIN, BLAST, SOLVER = ns.PHYS, ns.BALL, ns.CHAIN, ns.BLAST, ns.SOLVER
local check = H.check
local function near(a, b, eps, what) check(math.abs(a - b) <= eps, ("%s: %s, want %s"):format(what, a, b)) end

local LAND = 70
local function world(edge, worms, wind)
  edge = edge or 1e9
  local w = {work = 0, water = 0, gravity = -0.00025, slow = -0.00015, wormGravity = -0.00025, fallRatio = 100,
    wind = wind or {x = 0, z = 0}, worms = worms or {}, mines = {}, drums = {}}
  local function fall(p, v, a, h)   -- the last time the arc is at height h
    local q, b, c = a.y / 2, v.y, p.y - h
    if q == 0 then return b < 0 and -c / b or nil end
    local d = b * b - 4 * q * c
    if d < 0 then return nil end
    return (-b - math.sqrt(d)) / (2 * q)
  end
  function w.sweep(p, v, a, maxMs)
    w.work = w.work + 1
    local t = fall(p, v, a, LAND)
    if not t or t < 0 or maxMs and t > maxMs then return nil end
    local x = p.x + v.x * t + a.x * t * t / 2
    if x >= edge then return nil end
    return {t = t, x = x, y = LAND, z = p.z + v.z * t + a.z * t * t / 2}
  end
  function w.ray(x0, y0, z0, x1, y1, z1)
    w.work = w.work + 1
    if y0 < LAND or y1 > LAND or y0 == y1 then return nil end
    local t = (y0 - LAND) / (y0 - y1)
    if x0 + (x1 - x0) * t >= edge then return nil end
    return t, 0, 1, 0
  end
  return w
end
local function worm(slot, team, x, z) return {slot = slot, team = team, side = team, health = 100, pos = PHYS.v(x, LAND, z or 0), yaw = 0} end
local function weapon(f)
  local t = {WormDamageMagnitude = 50, WormDamageRadius = 75, ImpulseMagnitude = 0.2, ImpulseRadius = 90, ImpulseOffset = -30,
    BasePower = 0.01, MaxPower = 0.9, IsPoweredWeapon = true, IsAffectedByWind = true, IsAffectedByGravity = true, Radius = 2,
    MinAimAngle = -1, MaxAimAngle = 1.5, DetonatesOnLandImpact = true, DetonatesOnWormImpact = true, LifeTime = -1}
  for k, v in pairs(f or {}) do t[k] = v end
  return PHYS.describe("kWeaponTest", function(k) return t[k] end)
end
local SHELL = weapon()
local GRENADE = weapon{DetonatesOnLandImpact = false, DetonatesOnWormImpact = false, DetonatesOnExpiry = true, HasAdjustableFuse = true,
  IsLowGravity = true, IsAffectedByWind = false, TangentialMinBounceDamping = 0.7, ParallelMinBounceDamping = 0.35, LifeTime = 5000}

-- families
check(SOLVER.family(SHELL) == "parabolic", "a shell is parabolic")
check(SOLVER.family(GRENADE) == "bounce", "a grenade bounces")
check(SOLVER.family(weapon{IsPoweredWeapon = false}) == "placed", "unpowered is placed")
check(SOLVER.family{class = "other"} == nil and SOLVER.family{class = "other", family = "strike"} == "strike", "another task's family")
check(select(2, SOLVER.solve(world(), {}, {class = "other"}, {})) ~= nil, "no model: says so")
check(not pcall(SOLVER.register, "x", {}), "a model needs solve")

-- power
near(BALL.power(759), 740 / 1500, 1e-9, "power snaps to ticks")
near(BALL.power(4000), 1, 0, "full power")

-- aim: closed form, with wind, both arcs pass through the target
do
  local w = world(nil, nil, {x = 1e-5, z = -2e-5})
  local to = PHYS.v(300, 90, 120)
  local sols = BALL.aim(w, SHELL, PHYS.v(0, LAND, 0), to, BALL.speed(SHELL, 0.6))
  check(#sols == 2 and sols[1].pitch < sols[2].pitch, "two arcs, the flat one first")
  for _, s in ipairs(sols) do
    local p, v = BALL.launch(SHELL, PHYS.v(0, LAND, 0), s.yaw, s.pitch, 0.6)
    near(PHYS.dist(PHYS.at(p, v, BALL.accel(w, SHELL), s.t), to), 0, 1e-6, "the arc meets the target")
  end
  check(#BALL.aim(w, SHELL, PHYS.v(0, LAND, 0), PHYS.v(5000, 70, 0), 0.1) == 0, "out of range")
end

-- bounces
do
  local v = CHAIN.reflect(GRENADE, PHYS.v(0.2, -0.2, 0), PHYS.v(0, 1, 0))
  near(v.x, 0.14, 1e-9, "tangential damping")
  near(v.y, 0.07, 1e-9, "parallel damping")
  check(CHAIN.reflect(GRENADE, PHYS.v(0.01, -0.02, 0), PHYS.v(0, 1, 0)).y == 0, "slower than Bounce.MinSpeed rests")
  local p, vel = BALL.launch(GRENADE, PHYS.v(0, LAND, 0), math.pi / 2, 0.6, 0.4)
  local f = CHAIN.fly(world(), GRENADE, p, vel, {fuse = 3000})
  check(f.how == "expiry" and f.t == 3000 and #f.bounces >= 1, "a grenade bounces and goes off on its fuse")
  near(f.pos.z, 0, 1e-6, "flies straight")
  check(CHAIN.fly(world(30), GRENADE, p, vel, {fuse = 5000}).how == "sea", "off the edge it sinks")
  -- a worm in the way
  local h = CHAIN.fly(world(nil, {worm(1, 1, f.bounces[1].p.x)}), GRENADE, p, vel, {fuse = 3000})
  check(h.bounces[1].slot == 1, "it bounces off a worm")
  local s = CHAIN.fly(world(nil, {worm(1, 1, f.bounces[1].p.x)}), SHELL, p, vel)
  check(s.how == "worm" or s.how == "land", "a shell goes off")
end

-- Assisted Shot bends toward the enemy, never toward the ally, and not at all without one
do
  local p, v = BALL.launch(SHELL, PHYS.v(0, LAND, 0), math.pi / 2, 0.5, 0.5)
  local hit = CHAIN.fly(world(), SHELL, p, v).pos
  local function with(team)
    local w = world(nil, {worm(4, team, hit.x, 40)})
    w.assist = PHYS.ASSIST["AssistedShot.Beginner"]
    return CHAIN.assist(w, SHELL, p, v, 0)
  end
  local e = with(1)
  check(e.z > 0.001, "toward the enemy")
  near(PHYS.dist(e, {x = 0, y = 0, z = 0}), PHYS.dist(v, {x = 0, y = 0, z = 0}), 1e-9, "at the same speed")
  local a = with(0)
  check(a.x == v.x and a.z == v.z, "an ally alone leaves the aim")
end

-- damage and push
check(BLAST.damage(SHELL, 0) == 50 and BLAST.damage(SHELL, 10) == 50, "full damage on contact")
check(BLAST.damage(SHELL, 85) == 0, "nothing past the radius and the worm's own 10")
check(BLAST.damage(SHELL, 60) == math.floor((75 - 50) * 1.2 / 75 * 50), "falloff")
do
  local u, mag = BLAST.push(SHELL, PHYS.v(0, LAND, 0), PHYS.v(20, LAND, 0))
  check(u.x > 0 and u.y > 0 and mag > 0.1, "pushed away and up (the offset is below)")
  check(BLAST.push(SHELL, PHYS.v(0, LAND, 0), PHYS.v(95, LAND, 0)) == nil, "out of the push")
end

-- knockback: a hard push over the edge drowns, inland it does not; the same inputs give the same answer
do
  local u = PHYS.norm(1, 1, 0)
  local wet = BLAST.knock(world(60), PHYS.v(40, LAND, 0), u, 0.3)
  local dry = BLAST.knock(world(2000), PHYS.v(40, LAND, 0), u, 0.3)
  check(wet.drown == 1, "drowns")
  check(dry.drown == 0 and dry.fall == 0, "lands")
  local again = BLAST.knock(world(60), PHYS.v(40, LAND, 0), u, 0.3)
  check(again.drown == wet.drown, "deterministic")
end

-- solve
do
  local w = world(nil, {worm(0, 0, 0), worm(4, 1, 300, 50)})
  local me, foe = {slot = 0, pos = w.worms[1].pos, side = 0}, {slot = 4, pos = w.worms[2].pos}
  local shells = SOLVER.solve(w, me, SHELL, foe)
  check(#shells > 0 and #shells <= 12 and shells[1].miss == 0, "a shell finds its target")
  check(shells[1].hold % 20 == 0 and shells[1].family == "parabolic", "the hold is whole ticks")
  local rows = SOLVER.effects(w, SHELL, shells[1])
  check(#rows == 1 and rows[1].slot == 4 and rows[1].damage == 50, "and hurts it")
  local nades = SOLVER.solve(w, me, GRENADE, foe)
  check(#nades > 0 and nades[1].miss < 20 and nades[1].fuse >= 1 and nades[1].fuse <= 5 and nades[1].bounce == "low", "a grenade gets near")
  local w2 = world(nil, {worm(0, 0, 0), worm(4, 1, 300, 50)})
  local same = SOLVER.solve(w2, me, GRENADE, foe)
  check(#same == #nades and same[1].yaw == nades[1].yaw and same[1].power == nades[1].power and w2.work > 0, "the same plan twice")
end

-- the bursts of a clone's hint
do
  local W = weapon()
  W.bursts = {{x = 40, y = 0, z = 0}}
  local w = world(nil, {worm(4, 1, 110)})
  local one = SOLVER.effects(w, weapon(), {pos = PHYS.v(0, LAND, 0), how = "land"}, 0)
  local two = SOLVER.effects(w, W, {pos = PHYS.v(0, LAND, 0), how = "land"}, 0)
  check(#one == 0 and #two == 1 and two[1].damage > 0, "an extra burst reaches farther")
end

-- a landmine's mean over its kinds
do
  local M = weapon{IsPoweredWeapon = false, DetonatesOnLandImpact = false, DetonatesOnWormImpact = false, ArmingRadius = 45,
    WormDamageMagnitude = 40, WormDamageRadius = 74.6}
  local w = world(nil, {worm(4, 1, 5)})
  local rows = SOLVER.effects(w, M, {pos = PHYS.v(0, LAND, 0), how = "mine"}, 0)
  check(#rows == 1 and rows[1].damage == math.floor((40 + 30 + 12) / 3 + 0.5), "a mine's mean damage")
end

-- hitscan and melee
do
  local gun = PHYS.describe("kWeaponShotgun", function(k)
    return ({NumberOfBullets = 2, BulletRadius = 2, Range = 2000, MinAimAngle = -80, MaxAimAngle = 80, WormDamageMagnitude = 25,
      ImpulseMagnitude = 0.1, ImpulseRadius = 10})[k] end)
  local w = world(nil, {worm(0, 0, 0), worm(4, 1, 200), worm(5, 1, 100)})
  local c = SOLVER.solve(w, {slot = 0, pos = w.worms[1].pos}, gun, {slot = 4, pos = w.worms[2].pos})
  check(#c == 1 and c[1].slot == 5, "the worm in between is hit instead")
  local clear = SOLVER.solve(w, {slot = 0, pos = w.worms[1].pos}, gun, {slot = 5, pos = w.worms[3].pos})
  check(clear[1].how == "worm" and clear[1].rows[1].damage == 50, "two shots on a clear target")
  local prod = PHYS.describe("kWeaponProd", function(k) return ({AccuracyMeter = false, Radius = 10, ImpulseMagnitude = 0.1})[k] end)
  check(SOLVER.family(prod) == "melee" and prod.melee == 3, "the prod is melee")
  check(#SOLVER.solve(w, {slot = 0, pos = w.worms[1].pos}, prod, {slot = 4, pos = w.worms[2].pos}) == 0, "too far to prod")
  local by = world(nil, {worm(0, 0, 0), worm(4, 1, 22)})
  check(#SOLVER.solve(by, {slot = 0, pos = by.worms[1].pos}, prod, {slot = 4, pos = by.worms[2].pos}) == 1, "close enough to prod")
end

H.finish("test_solver")
