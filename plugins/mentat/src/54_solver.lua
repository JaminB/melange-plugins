-- SOLVER: shots by simulation. A family is how an item is used; each has a model:
--   SOLVER.register(family, {solve = function(world, shooter, W, target, opt) -> {candidate...} end})
-- mentat-cursor and mentat-walkers register "strike", "homing", "walker" and so on the same way; the planner calls
-- SOLVER.solve and never needs to know the family. solve runs in a coroutine (land queries may yield "budget").
--
--   shooter   {slot, pos, yaw}: where the shot is made from (a stance: the worm need not be there yet)
--   W         PHYS.weapon(...)
--   target    {pos, slot}: slot optional
--   opt       power steps, how many candidates to keep, ... (per family); effort (work units) bounds the search
--   candidate {family, weapon, yaw, pitch, power, hold (ms), fuse (s), t (ms to the blast), pos (of the blast), how, slot,
--              miss (blast to target), effects (SOLVER.effects rows), + the family's own fields}
--             sorted best (smallest miss) first
--   SOLVER.refine(world, shooter, W, target, candidate): opt.plain leaves Assisted Shot out of solve; this adds it to one
do
  local K = PHYS.K
  local FAMILIES = {}
  SOLVER.families = FAMILIES

  function SOLVER.register(family, model)
    assert(type(model) == "table" and type(model.solve) == "function", "a model has a solve function")
    FAMILIES[family] = model
  end

  -- The family of a descriptor; nil when only another task's model (or nothing) can use it.
  function SOLVER.family(W)
    if W.family then return W.family end
    if W.class == "gun" then return "hitscan" end
    if W.class == "melee" then return "melee" end
    if W.class == "sentry" then return "sentry" end
    if W.class ~= "payload" then return nil end
    if not W.powered then return W.basePower > 0 and W.basePower <= 0.05 and "placed" or nil end
    if W.onLand then return "parabolic" end
    if W.onWorm and W.tangential == 0 and W.parallel == 0 then return "parabolic" end   -- an arrow: sticks where it lands
    return "bounce"
  end

  local function better(a, b)
    if a.miss ~= b.miss then return a.miss < b.miss end
    return (a.t or 0) < (b.t or 0)
  end

  function SOLVER.solve(world, shooter, W, target, opt)
    local f = SOLVER.family(W)
    local m = f and FAMILIES[f]
    if not m then return nil, "no model for " .. tostring(f or W.class) end
    local out = m.solve(world, shooter, W, target, opt or {})
    for _, c in ipairs(out) do c.family, c.weapon = f, W.name end
    table.sort(out, better)
    for i = #out, (opt and opt.keep or 12) + 1, -1 do out[i] = nil end
    if m.refine and not (opt and opt.plain) then
      local bad
      for _, c in ipairs(out) do
        m.refine(world, shooter, W, target, c)
        bad = bad or c.miss >= 1e6
      end
      table.sort(out, better)
      while bad and #out > 0 and out[#out].miss >= 1e6 do out[#out] = nil end
    end
    return out
  end

  function SOLVER.refine(world, shooter, W, target, c)
    local m = FAMILIES[c.family]
    if m and m.refine then m.refine(world, shooter, W, target, c) end
    return c
  end

  -- The effect of a candidate on every worm: the blast, the plugin's extra bursts, and the bomblets (expected values over
  -- a fixed spread of throws). Rows {slot, damage, drown, fall, poison}; drowning and falls come from `knocks` flights.
  function SOLVER.effects(world, W, c, knocks)
    if c.rows then return c.rows end
    if not c.pos or c.how == "sea" or c.how == "lies" then return {} end
    local by, order = {}, {}
    local function add(rows, share)
      for _, r in ipairs(rows) do
        local q = by[r.slot]
        if not q then
          q = {slot = r.slot, damage = 0, drown = 0, fall = 0}
          by[r.slot] = q
          order[#order + 1] = q
        end
        q.damage = q.damage + r.damage * share
        q.drown = 1 - (1 - q.drown) * (1 - r.drown * share)
        q.fall = q.fall + r.fall * share
        q.poison = q.poison or r.poison
        q.push = q.push or r.push
      end
    end
    if c.how == "mine" then
      for _, k in ipairs(SOLVER.mineKinds(W)) do add(BLAST.at(world, k, c.pos, knocks), k.share) end
    else
      add(BLAST.at(world, W, c.pos, knocks), 1)
    end
    for _, b in ipairs(W.bursts or {}) do
      add(BLAST.at(world, W, {x = c.pos.x + b.x, y = c.pos.y + b.y, z = c.pos.z + b.z}, 0), 1)
    end
    if c.slot and W.impactDamage > 0 then
      add({{slot = c.slot, damage = W.impactDamage, drown = 0, fall = 0, poison = W.poison and K.poison or nil}}, 1)
    end
    local B = W.bomblets
    if B then
      local N = 8
      for i = 1, N do
        local yaw, tilt = PHYS.halton(i, 2) * 2 * math.pi, PHYS.halton(i, 3) * B.cone
        local s = B.min + (B.max - B.min) * PHYS.halton(i, 5)
        local d = PHYS.dir(yaw, math.pi / 2 - tilt)
        local f = CHAIN.fly(world, B.weapon, {x = c.pos.x, y = c.pos.y + 2, z = c.pos.z}, {x = d.x * s, y = d.y * s, z = d.z * s})
        if f.how == "land" or f.how == "worm" then add(BLAST.at(world, B.weapon, f.pos, 0), B.n / N) end
      end
    end
    for _, q in ipairs(order) do q.damage, q.fall = math.floor(q.damage + 0.5), math.floor(q.fall + 0.5) end
    table.sort(order, function(a, b) return a.slot < b.slot end)
    return order
  end

  local function powers(W, opt)
    local out = {}
    local step = opt.powerStep or 100   -- ms of charge between the powers tried
    for ms = K.step, K.chargeMs, K.step do
      if ms == K.chargeMs or (ms - K.step) % step == 0 then out[#out + 1] = ms / K.chargeMs end
    end
    return out
  end

  -- Flies an aim as the engine would: through Assisted Shot when `exact` (it costs up to 26 sweeps).
  local function fly(world, W, shooter, sol, power, fuse, exact)
    local p, v = BALL.launch(W, shooter.pos, sol.yaw, sol.pitch, power)
    if exact then
      local me = PHYS.worm(world, shooter.slot)
      v = CHAIN.assist(world, W, p, v, shooter.side or me and me.side, fuse)
    end
    return CHAIN.fly(world, W, p, v, {shooter = shooter.slot, fuse = fuse}), v
  end

  local function body(target)
    return {x = target.pos.x, y = target.pos.y + (target.slot and K.wormUp or 0), z = target.pos.z}
  end
  local function shellMiss(W, f, target)
    if f.slot and f.slot == target.slot then return 0 end
    return math.max(0, PHYS.dist(f.pos, target.pos) - K.wormBlast)
  end
  -- Flies a candidate again with Assisted Shot, and replaces what it does.
  local function refine(world, shooter, W, target, c)
    local f, v = fly(world, W, shooter, c, c.power, c.fuse and c.fuse * 1000 or nil, true)
    c.launch = v          -- how it will leave: Assisted Shot may bend the aim
    c.t, c.pos, c.how, c.slot, c.bounces, c.rows = f.t, f.pos, f.how, f.slot, #f.bounces, nil
    c.miss = (f.how == "sea" or f.how == "lies") and 1e6 or shellMiss(W, f, target)
  end

  -- parabolic: goes off where it first touches. Every power, both arcs, then the land and the worms in the way.
  SOLVER.register("parabolic", {solve = function(world, shooter, W, target, opt)
    local out = {}
    for _, power in ipairs(powers(W, opt)) do
      for _, sol in ipairs(BALL.aim(world, W, shooter.pos, body(target), BALL.speed(W, power))) do
        local f = fly(world, W, shooter, sol, power)
        if f.how ~= "sea" then
          out[#out + 1] = {yaw = sol.yaw, pitch = sol.pitch, power = power, hold = BALL.hold(power), t = f.t, pos = f.pos,
            how = f.how, slot = f.slot, miss = shellMiss(W, f, target)}
        end
      end
    end
    return out
  end, refine = refine})

  -- bounce: goes off on its fuse (1-5 s when adjustable), or at rest. Aimed at the target and at points short of it; one
  -- long flight gives every fuse, and each kept fuse is flown again as itself.
  local SHORT = {0, 25, 50, 90, 140}
  SOLVER.register("bounce", {solve = function(world, shooter, W, target, opt)
    local out = {}
    local dx, dz = target.pos.x - shooter.pos.x, target.pos.z - shooter.pos.z
    local range = math.sqrt(dx * dx + dz * dz)
    for _, power in ipairs(powers(W, {powerStep = opt.powerStep or 200})) do
      for _, short in ipairs(opt.short or SHORT) do
        if short < range * 0.8 or short == 0 then
          local k = range > 1 and short / range or 0
          local to = {x = target.pos.x - dx * k, y = target.pos.y, z = target.pos.z - dz * k}
          for _, sol in ipairs(BALL.aim(world, W, shooter.pos, to, BALL.speed(W, power))) do
            local function add(f, fuse)
              if f.how ~= "sea" and f.how ~= "lies" then
                out[#out + 1] = {yaw = sol.yaw, pitch = sol.pitch, power = power, hold = BALL.hold(power), fuse = fuse,
                  bounce = "low", t = f.t, pos = f.pos, how = f.how, slot = f.slot,
                  bounces = #f.bounces, miss = shellMiss(W, f, target)}
              end
            end
            if W.adjustableFuse and opt.look then   -- every fuse, from the one flight
              local f = fly(world, W, shooter, sol, power, 5000)
              for fuse = 1, 5 do
                if f.how ~= "sea" or fuse * 1000 < f.t then
                  add({how = "expiry", t = fuse * 1000, pos = CHAIN.posAt(f, fuse * 1000), bounces = f.bounces}, fuse)
                end
              end
            elseif W.adjustableFuse then
              local f = fly(world, W, shooter, sol, power, 5000)
              local best, bestD
              for fuse = 1, 5 do
                if f.how ~= "sea" or fuse * 1000 < f.t then
                  local d = PHYS.dist(CHAIN.posAt(f, fuse * 1000), target.pos)
                  if not best or d < bestD then best, bestD = fuse, d end
                end
              end
              if best and bestD < W.damageRadius + K.wormBlast + 40 then add(fly(world, W, shooter, sol, power, best * 1000), best) end
            else
              add(fly(world, W, shooter, sol, power), nil)
            end
          end
        end
      end
    end
    return out
  end, refine = refine})

  -- hitscan: a straight ray from the eye. `pellets` = shots of the turn that can be spent on this target.
  SOLVER.register("hitscan", {solve = function(world, shooter, W, target, opt)
    local o = {x = shooter.pos.x, y = shooter.pos.y + K.eye + W.yOff, z = shooter.pos.z}
    local u, d = PHYS.norm(target.pos.x - o.x, body(target).y - o.y, target.pos.z - o.z)
    local pitch = math.asin(u.y)
    if d > W.range or pitch < W.aimMin or pitch > W.aimMax then return {} end
    local hitSlot, hitD = target.slot, d
    for _, w in ipairs(world.worms) do
      if w.slot ~= shooter.slot and w.slot ~= target.slot then
        local x, y, z = w.pos.x - o.x, w.pos.y + K.wormUp - o.y, w.pos.z - o.z
        local along = x * u.x + y * u.y + z * u.z
        local off2 = x * x + y * y + z * z - along * along
        if along > 0 and along < hitD and off2 < (K.wormHit + W.radius) ^ 2 then hitSlot, hitD = w.slot, along end
      end
    end
    local reach = math.max(0, hitD - K.wormHit)
    local t = world.ray(o.x, o.y, o.z, o.x + u.x * reach, o.y + u.y * reach, o.z + u.z * reach)
    local c = {yaw = math.atan(u.x, u.z), pitch = pitch, t = 0, shots = W.shots, slot = hitSlot}
    if t then
      c.how, c.slot = "land", nil
      c.pos = {x = o.x + u.x * reach * t, y = o.y + u.y * reach * t, z = o.z + u.z * reach * t}
    elseif hitSlot then
      local w = PHYS.worm(world, hitSlot)
      local at = w and w.pos or target.pos
      c.how, c.pos = "worm", at
      -- the first hit: full damage, pushed along the ray; later shots hit it again unless it drowns
      local mag = (W.impulseRadius - K.gunPush) * W.impulse * K.falloff / math.max(1, W.impulseRadius)
      local k = opt.knocks == "glance" and BLAST.glance(world, at, u, mag)
        or opt.knocks ~= 0 and BLAST.knock(world, at, u, mag, opt.knocks) or {drown = 0, fall = 0}
      local later = (W.shots - 1) * (1 - k.drown)
      if k.pos and later > 0 then
        local e = k.pos
        if world.ray(o.x, o.y, o.z, e.x, e.y + 10, e.z) then later = later * 0.3 end   -- it lands out of sight
      end
      c.rows = {{slot = hitSlot, damage = math.floor(W.damage * (1 + later) + 0.5), drown = k.drown, fall = math.floor(k.fall + 0.5),
        push = {x = u.x * mag, y = u.y * mag, z = u.z * mag}}}
    else
      c.how, c.pos = "point", target.pos
      c.rows = {}
    end
    c.miss = math.max(0, PHYS.dist(c.pos, target.pos) - (c.how == "worm" and 0 or K.wormHit))
    return {c}
  end})

  -- melee: from right beside the target. MELEE: the hit sphere's forward and up offset, the push's pitch and the accuracy
  -- meter's typical share of the full blow.
  local MELEE = {
    [1] = {fwd = 16, up = -8, pitch = 0.83},   -- bat (aimed 45..50 degrees; the push follows the aim)
    [2] = {fwd = 4, up = 0, pitch = 1.222, sweep = 0},   -- fire punch (hits at 28, misses at 38)
    [3] = {fwd = 20, up = 0, pitch = 0.524},   -- prod
    [4] = {fwd = 0, up = 0, pitch = nil},      -- nails: no push
  }
  SOLVER.MELEE = MELEE
  function SOLVER.meleeReach(W) local m = MELEE[W.melee] or MELEE[1]; return m.fwd + W.radius + (m.sweep or K.meleeSweep) + K.wormHit end
  function SOLVER.meleeHits(W, from, yaw, at)
    local m = MELEE[W.melee] or MELEE[1]
    local fx, fz = math.sin(yaw), math.cos(yaw)
    local cy = from.y + K.eye + W.yOff + m.up
    local x, y, z = at.x - from.x, at.y + K.wormUp - cy, at.z - from.z
    local along = x * fx + z * fz
    local k = math.max(m.fwd, math.min(m.fwd + (m.sweep or K.meleeSweep), along))
    local ox, oz = x - fx * k, z - fz * k
    return ox * ox + y * y + oz * oz <= (W.radius + K.wormHit) ^ 2
  end
  SOLVER.register("melee", {solve = function(world, shooter, W, target, opt)
    local yaw = math.atan(target.pos.x - shooter.pos.x, target.pos.z - shooter.pos.z)
    if not SOLVER.meleeHits(W, shooter.pos, yaw, target.pos) then return {} end
    local m = MELEE[W.melee] or MELEE[1]
    local c = {yaw = yaw, t = 0, how = "worm", slot = target.slot, pos = target.pos, miss = 0}
    local pitch = m.pitch
    if pitch and W.aimed and W.aimMax > W.aimMin then pitch = (W.aimMin + W.aimMax) / 2 end
    c.pitch = W.aimed and pitch or nil
    local k = {drown = 0, fall = 0}
    local push
    if pitch and W.impulse > 0 then
      local u = PHYS.dir(yaw, pitch)
      push = {x = u.x * W.impulse, y = u.y * W.impulse, z = u.z * W.impulse}
      if opt.knocks == "glance" then
        k = BLAST.glance(world, target.pos, u, W.impulse)
      elseif opt.knocks ~= 0 then
        k = BLAST.knock(world, target.pos, u, W.impulse, 1, true)
      end
    end
    c.rows = {{slot = target.slot, damage = W.damage, drown = k.drown, fall = k.fall, push = push, lands = k.pos}}
    return {c}
  end})

  -- A landmine turns out, at random and only when it goes off, plain, a cluster (25 plus five bomblets, about 5 more on a
  -- worm beside it) or a kicker (hardly hurts, throws far): 3, 5 and 2 of 10 in the lab. Effects are the mean.
  function SOLVER.mineKinds(W)
    local third = 1 / 3
    return {
      {damage = W.damage, damageRadius = W.damageRadius, impulse = W.impulse, impulseRadius = W.impulseRadius,
        impulseOffset = W.impulseOffset, land = W.land, share = third},
      {damage = 30, damageRadius = 58, impulse = 0.21, impulseRadius = 85, impulseOffset = W.impulseOffset, land = 40, share = third},
      {damage = 12, damageRadius = 22.4, impulse = 0.5, impulseRadius = 200, impulseOffset = W.impulseOffset, land = 16, share = third},
    }
  end

  -- placed: dropped at the feet, rolls to rest, goes off later (Dynamite) or when a worm comes near (Landmine). The
  -- shooter must be out of the blast by then; `safe` is how far from the blast that is.
  SOLVER.register("placed", {solve = function(world, shooter, W, target, opt)
    local yaw = math.atan(target.pos.x - shooter.pos.x, target.pos.z - shooter.pos.z)
    local p, v = BALL.launch(W, shooter.pos, yaw, 0, 0)
    local mine = W.arming > 0
    local f = CHAIN.fly(world, W, p, v, {shooter = shooter.slot})
    if f.how == "sea" then return {} end
    local c = {yaw = yaw, pitch = 0, t = f.t, pos = f.pos, how = mine and "mine" or "expiry",
      safe = math.max(W.damageRadius + K.wormBlast, W.impulseRadius), arms = mine and W.courtesy or nil, trigger = mine and W.arming or nil,
      miss = math.max(0, PHYS.dist(f.pos, target.pos) - (mine and W.arming or K.wormBlast))}
    return {c}
  end})

  -- sentry: needs near-level ground at five points ahead (table 0x91f9cc); shoots what it can see between its ranges.
  local SENTRY = {{0, 26}, {-10, 16}, {10, 16}, {-10, 36}, {10, 36}}
  SOLVER.register("sentry", {solve = function(world, shooter, W, target, opt)
    local base = math.atan(target.pos.x - shooter.pos.x, target.pos.z - shooter.pos.z)
    local out = {}
    for _, turn in ipairs{0, 0.6, -0.6, 1.2, -1.2} do
      local yaw = base + turn
      local fx, fz = math.sin(yaw), math.cos(yaw)
      local ok, top = true, nil
      for _, q in ipairs(SENTRY) do
        local x, z = shooter.pos.x + fz * q[1] + fx * q[2], shooter.pos.z - fx * q[1] + fz * q[2]
        local t, _, ny = world.ray(x, shooter.pos.y + 20, z, x, shooter.pos.y - 25, z)
        if not t or t <= 0 or ny < 0.7071 then ok = false break end
        if q[1] == 0 then top = {x = x, y = shooter.pos.y + 20 - 45 * t, z = z} end
      end
      if ok then
        local d = PHYS.dist(top, target.pos)
        local seen = d >= W.rangeMin and d <= W.rangeMax
          and not world.ray(top.x, top.y + 15, top.z, target.pos.x, target.pos.y + 8, target.pos.z)
        if seen then
          out[#out + 1] = {yaw = yaw, pitch = 0, t = 0, pos = top, how = "sentry", miss = 0, rows = {}, shotDamage = W.shotDamage,
            range = d}
          break
        end
      end
    end
    return out
  end})
end
