-- FLIGHT: the jet and canopy models, the plan search and the steps, on a flat land and on a hill.
local H = require("harness")
local check = H.check
local wum, mock, ns = H.load(function(w, m) m.testing = true end)
local F = ns.FLIGHT

local function flatEnv(extra)
  local e = {ground = function(x, y, z) return 0 end, water = -100, g = -0.00025, wind = {x = 0, z = 0}}
  for k, v in pairs(extra or {}) do e[k] = v end
  return e
end

do   -- the model's own numbers: level thrust climbs 0.003 units/ms a tick; MoveForward keeps the ground speed
  local env = flatEnv()
  local s = {x = 0, y = 0, z = 0, yaw = 0, fuel = 7500, off = 0}
  local up = F.jetFly(s, {up = 20, fwd = 0, coast = 0}, env, {max = 20})
  check(math.abs(up.vy - 0.06) < 0.003, "20 ticks of thrust: vy " .. up.vy)
  local fw = F.jetFly(s, {up = 0, fwd = 40, coast = 0}, env, {max = 40})
  check(fw.vz > 0.07 and fw.vz < 0.1, "forward thrust gains ground speed: " .. fw.vz)
  check(fw.fuel == 7500 - 40 * 20, "fuel: " .. fw.fuel)
  local dry = F.jetFly({x = 0, y = 0, z = 0, yaw = 0, fuel = 100, off = 0}, {up = 30, fwd = 0, coast = 0}, env, {max = 6})
  check(dry.fuel == 20, "a tick needs more than 20 fuel: " .. dry.fuel)
end

do   -- plans land where they are asked, on flat land, from every direction
  local env = flatEnv()
  local worst, n = 0, 0
  for _, d in ipairs{120, 250, 400, 650} do
    for k = 0, 5 do
      local a = k * 1.0 + 0.2
      local t = {x = math.sin(a) * d, z = math.cos(a) * d, y = 0}
      local plan, why = F.jetPlan({x = 0, y = 0, z = 0, yaw = a, fuel = 7250, off = 0}, t, env, {})
      check(plan ~= nil, "a plan for " .. d .. ": " .. tostring(why))
      if plan then
        n = n + 1
        worst = math.max(worst, plan.miss)
        check(plan.land.how == "land", "lands")
        check(plan.fuelTicks <= 7250 / 20, "fuel")
      end
    end
  end
  check(worst < 8, "the worst predicted miss " .. worst)
end

do   -- a hill in the way: the plan climbs over it, or says there is none
  local hill = function(x, y, z) return (z > 100 and z < 140) and 120 or 0 end
  local env = flatEnv({ground = hill})
  local plan, why = F.jetPlan({x = 0, y = 0, z = 0, yaw = 0, fuel = 7250, off = 0}, {x = 0, z = 300, y = 0}, env, {})
  check(plan ~= nil and plan.miss < 8, "over the hill: " .. tostring(why))
  if plan then check(plan.up > 0, "it climbs first: " .. plan.up) end
  local wall = function(x, y, z) return (z > 100 and z < 140) and 5000 or 0 end
  local p2 = F.jetPlan({x = 0, y = 0, z = 0, yaw = 0, fuel = 7250, off = 0}, {x = 0, z = 300, y = 0}, flatEnv({ground = wall}), {})
  check(p2 == nil or p2.miss > 8, "no way over a wall")
end

do   -- the pilot's steps
  local st = F.steps({up = 10, fwd = 30, coast = 20})
  check(#st == 2 and st[1][1] == "FireUtil" and st[1].ticks == 40 and st[2][1] == "MoveForward" and st[2].at == 10 and st[2].ticks == 50, "steps")
  local t = F.steps({turn = -5, up = 0, fwd = 4, coast = 0})
  check(t[1][1] == "MoveRight" and t[1].ticks == 5 and t[2].at == 5, "a turn first")
end

do   -- the canopy: a fall from 200 units, the opening tick moves nothing, the glide is 60 u/s forward and 17.5 u/s down
  local env = flatEnv()
  local r = F.chuteFly({x = 0, y = 200, z = 0, vx = 0, vy = 0, vz = 0}, 0, 0, env)
  check(r.how == "land" and r.opened == 0, "opens at once")
  check(math.abs(r.z / 200 - 3.43) < 0.35, "a glide of 3.4 to 1: " .. r.z / 200)
  check((r.damage or 0) == 0, "no damage")
  local late = F.chuteFly({x = 0, y = 200, z = 0, vx = 0, vy = 0, vz = 0}, 0, 30, env)
  check(late.z < r.z, "later is shorter")
  local auto = F.chuteFly({x = 0, y = 400, z = 0, vx = 0, vy = 0, vz = 0}, 0, nil, env)
  check(auto.opened and auto.opened > 30 and auto.opened < 60, "opens by itself after about 106 units: tick " .. tostring(auto.opened))
  -- the wind pushes it aside
  local wind = F.chuteFly({x = 0, y = 200, z = 0, vx = 0, vy = 0, vz = 0}, 0, 0, flatEnv({wind = {x = 8e-5, z = 0}}))
  check(wind.x > 15, "wind drifts it: " .. wind.x)
end

do   -- the opening tick is found, and the yaw is turned against the wind
  local env = flatEnv({wind = {x = 6e-5, z = 0}})
  local start = {x = 0, y = 250, z = 0, vx = 0, vy = 0, vz = 0}
  local t = {x = 100, z = 500, y = 0}
  local plan = F.chuteOpen(start, nil, t, env, {rounds = 4})
  check(plan ~= nil and plan.miss < 9, "the glide ends on the target: " .. tostring(plan and plan.miss))
  check(plan and plan.yaw < math.atan(100, 500), "turned against the wind")
  local short = F.chuteOpen({x = 0, y = 100, z = 0, vx = 0, vy = 0, vz = 0}, nil, {x = 0, z = 900, y = 0}, flatEnv(), {})
  check(short ~= nil and short.open == 0 and short.miss > 100, "too far: the press at once, and the miss said")
end

do   -- fix-drown: a flight to a crate is only taken to a landing with real ground under it, near the crate, inside the usual miss
  local me = {pos = {x = 0, y = 0, z = 0}}
  local flat0 = flatEnv()
  -- a crate on the ground 400 units off: the flight is offered
  check(F.reach(me, {x = 0, y = 0, z = 400}, flat0, 7250, function() end) ~= nil, "a crate on the ground is reached")
  -- the crate at height 126 with the ground at 53 under it (Diner L5 m1 turn 11): the model lands at 53, the crate is not on it
  local low = flatEnv({ground = function(x, y, z) return 53 end})
  local me2 = {pos = {x = 0, y = 53, z = 0}}
  check(F.reach(me2, {x = 0, y = 126, z = 400}, low, 7250, function() end) == nil, "no flight to a crate with no ground under it")
  check(F.reach(me2, {x = 0, y = 53, z = 400}, low, 7250, function() end) ~= nil, "the same place at ground height is reached")
  -- the soundness itself: miss bound, ground at the landing and at the target
  local plan = {miss = 15.9, land = {how = "land", x = 0, y = 26, z = 0}}
  check(not F.sound(plan, {x = 0, y = 26, z = 0}, flatEnv({ground = function() return 26 end})), "a miss of 15.9 is refused")
  plan.miss = 2
  check(F.sound(plan, {x = 0, y = 26, z = 0}, flatEnv({ground = function() return 26 end})), "a miss of 2 over ground is taken")
  check(not F.sound(plan, {x = 0, y = 126, z = 0}, flatEnv({ground = function() return 26 end})), "the target 100 above the ground is refused")
  check(not F.sound(plan, {x = 0, y = 26, z = 0}, flatEnv({ground = function() return nil end})), "no ground answer is no ground")
  plan.land.crash = true
  check(not F.sound(plan, {x = 0, y = 26, z = 0}, flatEnv({ground = function() return 26 end})), "a landing at a rising path is refused")
end

do   -- fix-god: God (strict) is offered only flights FLIGHT.jet will play (miss <= 4); the other levels keep the looser 8
  local env = flatEnv()
  local me = {pos = {x = 0, y = 0, z = 0}}
  local real = F.jetPlan
  F.jetPlan = function() return {miss = 6, ticks = 100, land = {how = "land", x = 0, y = 0, z = 400}} end
  check(F.reach(me, {x = 0, y = 0, z = 400}, env, 7250, function() end, false) ~= nil, "a miss of 6 is still offered to CPU levels")
  check(F.reach(me, {x = 0, y = 0, z = 400}, env, 7250, function() end, true) == nil, "a miss of 6 is not offered to God")
  F.jetPlan = function() return {miss = 3, ticks = 100, land = {how = "land", x = 0, y = 0, z = 400}} end
  check(F.reach(me, {x = 0, y = 0, z = 400}, env, 7250, function() end, true) ~= nil, "a miss of 3 is offered to God")
  F.jetPlan = real
end

H.finish("flight")
