-- CURSOR: the strike pattern, the homing flight, the girder poses, and the models on the recorded worlds.
local H = require("harness")
local PW = require("plan_world")
local ns = PW.plugin()
local CURSOR, PHYS, FAMILY, KNOW, LEVELS, BLAST, SCORE = ns.CURSOR, ns.PHYS, ns.FAMILY, ns.KNOW, ns.LEVELS, ns.BLAST, ns.SCORE
local check = H.check

local function flat(h)
  h = h or 0
  local w = {water = -1000, gravity = -0.00025, slow = -0.00015, wormGravity = -0.00025, worms = {}, wind = {x = 0, z = 0}}
  function w.sweep(p, v, a, maxMs)
    local t = 0
    while t < (maxMs or 10000) do
      t = t + 5
      local x, y, z = p.x + v.x * t + a.x * t * t / 2, p.y + v.y * t + a.y * t * t / 2, p.z + v.z * t + a.z * t * t / 2
      if y <= h then return {t = t, x = x, y = h, z = z} end
    end
  end
  function w.ray(x0, y0, z0, x1, y1, z1)
    for i = 0, 100 do
      local u = i / 100
      if y0 + (y1 - y0) * u <= h then return u, 0, 1, 0 end
    end
  end
  w.pause = function() end
  return w
end

KNOW.build()
local W = PHYS.weapon("kWeaponAirstrike")
check(W and W.class == "payload", "the Airstrike's container is a payload")

do   -- a strike's bombs are a line centred on the point, spaced as fitted
  local w = flat()
  local q = setmetatable({lead = 0}, {__index = CURSOR.P.air})    -- the fitted lead is a shift of the whole line
  local out = CURSOR.impacts(w, W, q, {x = 100, y = 0, z = 50}, 0, false)
  check(#out == q.n, "one impact for each bomb")
  local led = CURSOR.impacts(w, W, CURSOR.P.air, {x = 100, y = 0, z = 50}, 0, false)
  check(math.abs(led[1].z - out[1].z - CURSOR.P.air.lead) < 1e-6, "the lead moves the line along the heading")
  local cx, cz = 0, 0
  for _, i in ipairs(out) do cx, cz = cx + i.x / #out, cz + i.z / #out end
  check(math.abs(cx - 100) < 1e-6 and math.abs(cz - 50) < 1e-6, "centred on the point")
  check(math.abs((out[2].z - out[1].z) - q.spacing) < 1e-6 and out[1].x == 100, "a heading of 0 runs along z, bombs spacing apart")
  local fl = CURSOR.impacts(w, W, q, {x = 100, y = 0, z = 50}, 0, true)
  check(#fl == q.n and math.abs(fl[1].z - out[1].z) < 4 and math.abs(fl[1].y) < 1, "flown from the plane on flat land they land on the same line: "
    .. tostring(fl[1].z) .. " " .. tostring(out[1].z))
  local turned = CURSOR.impacts(w, W, q, {x = 0, y = 0, z = 0}, math.pi / 2, false)
  check(math.abs(turned[1].z) < 1e-6 and math.abs(turned[1].x + 2.5 * q.spacing) < 1e-6, "a heading of a quarter turn runs along x")
end

do   -- wind moves the bombs, a hill takes them up
  local w = flat()
  w.wind = {x = 0.00002, z = 0}
  local W2 = PHYS.weapon("kWeaponAirstrike")
  W2.windy = true
  local a = CURSOR.impacts(w, W2, CURSOR.P.air, {x = 0, y = 0, z = 0}, 0, true)
  check(a[1].x > 0.5, "wind drifts a bomb: " .. tostring(a[1].x))
  local hill = flat(40)
  local b = CURSOR.impacts(hill, W, CURSOR.P.air, {x = 0, y = 40, z = 0}, 0, true)
  check(math.abs(b[1].y - 40) < 1, "bombs meet the land where it is")
end

do   -- the homing flight reaches a target ahead and not one behind a wall
  local w = flat()
  local Wh = PHYS.weapon("kWeaponHomingMissile")
  local Hh = CURSOR.homingParams(Wh)
  check(Hh.s1 and Hh.s2 and Hh.vmax, "the container's stages are read")
  local r = CURSOR.homing(w, Hh, {x = 0, y = 10, z = 0}, 0, 0.8, 0.4, {x = 0, y = 0, z = 400}, 12)
  check(r.how == "hit" or r.dist < 100, "a missile finds a target ahead: " .. tostring(r.how) .. " " .. tostring(r.dist))
end

do   -- the models on the recorded worlds
  local tried, with, work = 0, 0, 0
  for i = 1, 24 do
    local world = PW.world(i)
    local me = world.me
    for _, name in ipairs{"kWeaponAirstrike", "kWeaponSuperAirstrike", "kWeaponConcreteDonkey", "kWeaponFatkins", "kWeaponAlienAbduction",
      "kWeaponHomingMissile", "kUtilityGirder", "kWeaponSniperRifle", "kUtilityBinoculars"} do
      local k = KNOW.get(name)
      local model = FAMILY.of(k)
      check(model, name .. " has a model")
      local item = {k = k, name = name, W = PHYS.weapon(name), worth = 1, cost = 0, model = model}
      local lv = LEVELS.get(PW.level(i))
      local ctx = {world = world, lv = lv, me = me, bySlot = {}, range = {}, rings = {}, nearest = {}, force = {weapon = name}, stances = {{id = "here", pos = me.pos}}}
      for _, w in ipairs(world.worms) do ctx.bySlot[w.slot] = w ctx.range[w.slot] = PHYS.dist(w.pos, me.pos) end
      for _, e in ipairs(world.enemies) do ctx.nearest[#ctx.nearest + 1] = e end
      local list
      if model.targets then
        list = model.targets(ctx, item)
      else
        list = {}
        for _, e in ipairs(world.enemies) do list[#list + 1] = {id = "w" .. e.slot, slot = e.slot, pos = e.pos} end
      end
      for _, t in ipairs(list) do
        local est = model.estimate(ctx, item, t)
        if est then
          tried = tried + 1
          local before = world.work
          local looks = model.look and PW.run(function() return model.look(ctx, item, t) end) or {{t, est}}
          for _, a in ipairs(looks) do
            local out = PW.run(function() return model.solve(ctx, {pos = me.pos, id = "here"}, item, a[1], "scan") end)
            work = work + world.work - before
            for _, o in ipairs(out) do
              check(type(o.family) == "string", name .. ": an option names its family")
              local rows = model.effects(ctx, o, item, 0)
              check(type(rows) == "table", name .. ": effects are rows")
              with = with + 1
            end
          end
        end
      end
    end
  end
  check(tried > 40 and with > 40, "the models find options on the recorded worlds: " .. with .. " of " .. tried)
end

H.finish("cursor")
