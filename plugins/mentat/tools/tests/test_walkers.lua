-- WALK: the walk model, the flight model and the controller, on a flat world and on the recorded ones.
local H = require("harness")
local PW = require("plan_world")
local ns = PW.plugin()
local WALK, PHYS, FAMILY, KNOW, LEVELS = ns.WALK, ns.PHYS, ns.FAMILY, ns.KNOW, ns.LEVELS
local check = H.check

-- A flat world at y = 0, with an optional step (land rising to `step.h` for x > step.x).
local function flat(step)
  local function height(x) return step and x > step.x and step.h or 0 end
  local w = {water = -1000, gravity = -0.00025, wormGravity = -0.00025, worms = {}}
  function w.sweep(p, v, a, maxMs)
    local t = 0
    while t < (maxMs or 10000) do
      t = t + 5
      local x, y, z = p.x + v.x * t + a.x * t * t / 2, p.y + v.y * t + a.y * t * t / 2, p.z + v.z * t + a.z * t * t / 2
      if y <= height(x) then return {t = t, x = x, y = height(x), z = z} end
    end
  end
  function w.ray(x0, y0, z0, x1, y1, z1)
    for i = 0, 100 do
      local u = i / 100
      if y0 + (y1 - y0) * u <= height(x0 + (x1 - x0) * u) then return u, 0, 1, 0 end
    end
  end
  w.pause = function() end
  return w
end

local PARAM = {sh = 0.07, sv0 = 0.06, sv1 = 0.08, bh = 0.1, bv0 = 0.17, bv1 = 0.22, drop = 80, life = 30000}
local R = 116.8

do   -- a Sheep walks to a target straight ahead, and not to one behind it
  local w = flat()
  local r = WALK.sheep(w, PARAM, R, {x = 0, y = 0, z = 0}, math.pi / 2, {x = 300, y = 0, z = 0}, 1)
  check(r.how == "reach" and r.dist <= R, "a sheep walks to a target ahead: " .. tostring(r.how) .. " " .. tostring(r.dist))
  check(r.ms > 2000 and r.ms < 12000, "and takes its time: " .. tostring(r.ms))
  local b = WALK.sheep(w, PARAM, R, {x = 0, y = 0, z = 0}, -math.pi / 2, {x = 300, y = 0, z = 0}, 1)
  check(b.how ~= "reach", "not to one behind it")
end

do   -- the same sequences give the same walk
  local w = flat()
  local a = WALK.sheep(w, PARAM, R, {x = 0, y = 0, z = 0}, 1.2, {x = 250, y = 0, z = 100}, 3)
  local b = WALK.sheep(w, PARAM, R, {x = 0, y = 0, z = 0}, 1.2, {x = 250, y = 0, z = 100}, 3)
  check(a.how == b.how and a.dist == b.dist and a.ms == b.ms, "a walk is repeatable")
end

do   -- a walker line: free, then a wall
  check(WALK.line(flat(), {x = 0, y = 0, z = 0}, {x = 200, y = 0, z = 0}, 12), "a flat line can be walked")
  local ok, d, why = WALK.line(flat{x = 100, h = 60}, {x = 0, y = 0, z = 0}, {x = 200, y = 0, z = 0}, 12)
  check(not ok and why == "steep" and d >= 96 and d <= 120, "a wall stops it: " .. tostring(why) .. " " .. tostring(d))
end

do   -- a walker's way has to end at the target's height; a target inside the turning circle is not turned to
  local ok, _, why = WALK.line(flat(), {x = 0, y = 0, z = 0}, {x = 200, y = 300, z = 0}, 12, 16)
  check(not ok and why == "height", "a target high over the way's end cannot be reached: " .. tostring(why))
  check(not WALK.line(flat(), {x = 0, y = 0, z = 0}, {x = 0, y = 80, z = 0}, 12, 16), "nor one right overhead")
  check(WALK.inside({x = 0, y = 0, z = 0}, 0, {x = 30, y = 0, z = 0}), "30 units to the side: inside the turning circle")
  check(WALK.inside({x = 0, y = 0, z = 0}, 0, {x = -30, y = 0, z = 5}), "on the other side too")
  check(not WALK.inside({x = 0, y = 0, z = 0}, 0, {x = 0, y = 0, z = 20}), "straight ahead: not")
  check(not WALK.inside({x = 0, y = 0, z = 0}, 0, {x = 100, y = 0, z = 0}), "far to the side: not")
end

do   -- a long hold only for a big turn
  local _, n = WALK.control({}, 0, 0, 0.9, 0, 0)
  local _, n2 = WALK.control({}, 0, 0, 0.2, 0, 0)
  check(n == 8 and n2 == 4, "long hold for a big turn")
end

do   -- the controller: which keys for which error, and the lead
  local function keys(psi, theta, psid, thd, st, t, lead)
    return table.concat(WALK.control(st or {}, psi, theta, psid, thd, t or 0, lead) or {}, "+")
  end
  check(keys(0, 0, 0.3, 0) == "FlyLeft", "target to the left of the heading")
  check(keys(0, 0, -0.3, 0) == "FlyRight", "target to the right")
  check(keys(0, 0, 0, 0.4) == "FlyClimb", "target above")
  check(keys(0, 0.5, 0, 0) == "FlyDive", "target below")
  check(keys(0, 0, 0.3, 0.4) == "FlyLeft+FlyClimb", "both")
  check(keys(0, 0, 0.01, 0.01) == "", "close enough: no key")
  check(keys(3.1, 0, -3.1, 0) == "FlyLeft", "the short way round (3.1 to -3.1 is a turn to the left)")
  -- turning fast toward the mark: let go early (the turn coasts)
  local st = {}
  keys(0, 0, 0, 0, st, 0)
  check(keys(0.04, 0, 0.6, 0, st, 100, 1) == "FlyLeft", "still turning, far from the mark: keep on")
  st = {}
  keys(0, 0, 0, 0, st, 0)
  check(keys(0.1, 0, 0.3, 0, st, 50, 1) == "FlyRight", "turning at 1 rad/s, 0.2 from the mark: it would overshoot, so brake")
  local psid, thd = WALK.toward({x = 0, y = 300, z = 0}, {x = 0, y = 156, z = 500})
  check(math.abs(psid) < 1e-9 and thd < 0 and thd > -0.5, "the heading to a waypoint")
end

do   -- a route for a flyer: direct over flat land, over an apex behind a hill, none inside a wall
  local w = flat()
  local r, how = WALK.route(w, {x = 0, y = 0, z = 0}, {x = 600, y = 0, z = 0})
  check(r and how == "direct" and #r == 1, "direct over flat land: " .. tostring(how))
  local hill = flat{x = 250, h = 180}
  local r2, how2 = WALK.route(hill, {x = 0, y = 0, z = 0}, {x = 240, y = 0, z = 0})
  check(r2, "no way is needed to a target at the foot")
  local r3, how3 = WALK.route(hill, {x = 0, y = 0, z = 0}, {x = 700, y = 180, z = 0})
  check(r3 and how3 == "apex" or how3 == "direct", "over the hill: " .. tostring(how3))
  local r4, how4 = WALK.route(hill, {x = 0, y = 0, z = 0}, {x = 600, y = 0, z = 0})
  check(r4 == nil and how4 == "blocked" or r4, "a target walled in on its side is found or refused: " .. tostring(how4))
end

do   -- a takeoff beside a wall turns away from it
  local wall = flat{x = 60, h = 400}
  local o, r = WALK.launch(wall, {x = 0, y = 0, z = 0}, math.pi / 2, {x = 900, y = 0, z = 0})
  check(o == nil or math.abs(o) >= 0.8, "toward a wall the takeoff turns or is refused: " .. tostring(o))
  local o2 = WALK.launch(flat(), {x = 0, y = 0, z = 0}, math.pi / 2, {x = 900, y = 0, z = 0})
  check(o2 == 0, "on open land it takes off toward the target")
end

do   -- the model on the recorded worlds
  KNOW.build()
  local tried, solved, work = 0, 0, 0
  for i = 1, 12 do
    local world = PW.world(i)
    local me = world.me
    for _, name in ipairs{"kWeaponSheep", "kWeaponSuperSheep", "kWeaponOldWoman", "kWeaponScouser"} do
      local k = KNOW.get(name)
      local model = FAMILY.of(k)
      check(model == WALK.model, name .. " is played by the walkers' model")
      local item = {k = k, name = name, W = PHYS.weapon(name), worth = 1, cost = 0, model = model}
      local ctx = {world = world, lv = LEVELS.get(5), me = me, bySlot = {}, range = {}, rings = {}}
      for _, w in ipairs(world.worms) do ctx.bySlot[w.slot] = w ctx.range[w.slot] = PHYS.dist(w.pos, me.pos) end
      for _, e in ipairs(world.enemies) do
        local t = {id = "w" .. e.slot, slot = e.slot, pos = e.pos}
        local est = model.estimate(ctx, item, t)
        if est then
          tried = tried + 1
          local before = world.work
          local out = PW.run(function() return model.solve(ctx, {pos = me.pos, id = "here"}, item, t, "scan") end)
          work = work + world.work - before
          for _, o in ipairs(out) do
            check(o.prob > 0 and o.prob <= 1 and type(o.yaw) == "number" and o.pos, name .. " option is well formed")
            local rows = model.effects(ctx, o, item, 0)
            check(type(rows) == "table", "effects")
          end
          if #out > 0 then solved = solved + 1 end
        end
      end
    end
  end
  check(tried > 20 and solved > 5, "the model finds shots on the recorded worlds: " .. solved .. " of " .. tried)
  check(work / math.max(1, tried) < 200, "a scan is cheap: " .. string.format("%.0f", work / math.max(1, tried)) .. " queries on average")
end

H.finish("walkers")
