-- FAMILY: who plays an item. Each family task puts its model in:
--
--   FAMILY.register(name, model[, keys])   name: a family of the stock table ("cursor/strike"). keys: only these items of it
--                                          (rules names: {"SkipGo"}), which then go to this model instead of the family's.
--   model = {
--     targets(ctx, item) -> {target...}       what it can be used on: {id, pos, slot}. Default: the nearest enemies.
--     estimate(ctx, item, target) -> points   the best it could be worth there, without a land query; nil: no use
--     look(ctx, item, target) -> {{target, points}...}    (optional) the places worth aiming at for that target, and what each is
--                                             worth, with a few land queries. Without it: the target, at its estimate.
--     solve(ctx, stance, item, target, effort, near) -> {option...}   ways to do it, best first. effort: "scan" (cheap), "full"
--                                             (the scan's option `near` again, precisely) or "all" (everything, precisely; tests)
--     effects(ctx, option, item, knocks) -> rows     what it does (SOLVER.effects rows); default: option.rows
--     exec                                    the executor's part (mentat-exec and the family tasks)
--   }
--   An option is the family's own table, handed to the executor in plan.option. The planner itself reads rows, flat (points
--   besides the rows), pos (the blast, for chain reactions), retreat (a stance the plan needs) and, for the log, yaw, pitch, hold
--   and fuse. ctx (src/66_planner.lua): world, lv (the level's table), me, targets, nearest. item: k (KNOW's), W (PHYS's), worth.
--
-- The solver-backed model below plays everything SOLVER has a model for: shells, grenades, guns, melee, things put down.
do
  local K = PHYS.K
  local byFamily, byKey = {}, {}

  function FAMILY.register(name, model, keys)
    assert(type(model) == "table" and type(model.solve) == "function" and type(model.estimate) == "function",
      "a family model has estimate and solve")
    if keys then
      for _, key in ipairs(keys) do byKey[key] = {name = name, model = model} end
    else
      byFamily[name] = model
    end
  end

  -- The model that plays an item (a KNOW item, or a row of the stock table), and its family's name.
  function FAMILY.of(k)
    local own = byKey[k.share or k.key]
    if own then return own.model, own.name end
    return byFamily[k.family], k.family
  end

  -- The panel items of the stock table nobody plays yet, in name order.
  function FAMILY.unregistered()
    local out = {}
    for name, s in pairs(KNOW.STOCK) do
      if s.cell and not FAMILY.of(s) then out[#out + 1] = name end
    end
    table.sort(out)
    return out
  end

  -- ------------------------------------------------------------ the solver-backed model
  local RETREAT = 3000        -- ms to run after a shot, where the container has no RetreatTimeOverride
  local SOLVED = {}

  -- What an item would do to a worm it hits squarely, before any flight.
  local function direct(ctx, item, target)
    local W = item.W
    if W.class == "gun" then return {{slot = target.slot, damage = W.damage * W.shots, drown = 0, fall = 0}} end
    if W.class == "melee" then
      return {{slot = target.slot, damage = W.damage, drown = 0, fall = 0, kill = item.execute,
        push = W.impulse > 0 and {x = W.impulse, y = 0, z = 0} or nil}}
    end
    local rows = BLAST.at(ctx.world, W, target.pos, 0)
    for _, r in ipairs(rows) do
      if W.bomblets then r.damage = r.damage + BLAST.damage(W.bomblets.weapon, 25) * W.bomblets.n * 0.5 end
      if r.slot == target.slot then r.damage = r.damage + W.impactDamage end
    end
    return rows
  end

  -- A test forces this item (MENTAT_TEST.exec): it is used even where it does nothing (a Prod hurts nobody). Never in a real match.
  local FORCED = 1000
  local function forced(ctx, item)
    local f = ctx.force and not ctx.force.order and ctx.force.weapon     -- a player's order gets no test bonus
    return f ~= nil and f ~= false and (f == item.name or f == item.k.key)
  end

  function SOLVED.estimate(ctx, item, target)
    local f = SOLVER.family(item.W)
    if not f or not SOLVER.families[f] then return nil end
    local v
    if f == "sentry" then
      v = SCORE.flat(item.W.shotDamage) * item.worth - item.cost
    else
      v = (SCORE.effect(ctx, item, direct(ctx, item, target), nil, true))
    end
    if ctx.force and ctx.force.order then return math.max(v, 1) end    -- a player's order: every way to it is looked at
    return forced(ctx, item) and math.max(v, 1) + FORCED or v
  end

  -- The ground round a worm: eight points 20 units away (full damage there, and the push goes the other way), looked up once.
  local RING = 20
  local function ring(ctx, slot)
    local out = ctx.rings[slot]
    if out then return out end
    out = {}
    local p = ctx.bySlot[slot].pos
    for i = 0, 7 do
      local d = PHYS.dir(i * math.pi / 4, 0)
      local x, z = p.x + RING * d.x, p.z + RING * d.z
      local t = ctx.world.ray(x, p.y + 30, z, x, p.y - 30, z)
      if t and t > 0 then out[#out + 1] = {i = i, pos = PHYS.v(x, p.y + 30 - 60 * t, z)} end
    end
    for _, w in ipairs(ctx.world.enemies) do      -- and half way to each worm near it
      local x, z = (p.x + w.pos.x) / 2, (p.z + w.pos.z) / 2
      local d = PHYS.dist(w.pos, p)
      if d > 25 and d < 170 then
        local y = math.max(p.y, w.pos.y) + 40
        local t = ctx.world.ray(x, y, z, x, y - 120, z)
        if t and t > 0 then out[#out + 1] = {i = "w" .. w.slot, pos = PHYS.v(x, y - 120 * t, z)} end
      end
    end
    ctx.rings[slot] = out
    return out
  end

  -- A shell or a grenade can be aimed at the worm or at the ground beside it. Beside it only pays where the push does: near the sea.
  local POINTS = 3
  function SOLVED.look(ctx, item, target)
    local W, world = item.W, ctx.world
    local f = SOLVER.family(W)
    local w = target.slot and ctx.bySlot[target.slot]
    if (f ~= "parabolic" and f ~= "bounce") or not w then return {{target, SOLVED.estimate(ctx, item, target)}} end
    local function worth(pos) return (SCORE.effect(ctx, item, BLAST.at(world, W, pos, "glance"))) end
    local p = w.pos
    local top = worth(PHYS.v(p.x, p.y + 10, p.z))
    local out = {{target, top}}
    if (w.soak or 0) > 0 then
      local list = {}
      for _, q in ipairs(ring(ctx, w.slot)) do
        local v = worth(q.pos)
        out[1][2] = math.max(out[1][2], v)        -- a shell at the worm also comes in from some side
        if v > top then list[#list + 1] = {{id = target.id .. "+" .. q.i, slot = w.slot, pos = q.pos, ground = true}, v} end
      end
      table.sort(list, function(a, b)
        if a[2] ~= b[2] then return a[2] > b[2] end
        return a[1].id < b[1].id
      end)
      for i = 1, math.min(POINTS, #list) do out[#out + 1] = list[i] end
      out[1][2] = math.max(out[1][2], (out[1][2] + (SOLVED.estimate(ctx, item, target) or 0)) / 2)
    end
    return out
  end

  local EFFORT = {
    scan = {parabolic = {powerStep = 100, keep = 12, plain = true}, hitscan = {knocks = "glance"}, melee = {knocks = "glance"},
      bounce = {powerStep = 200, keep = 24, plain = true, look = true, short = {0, 25, 50}}},
    full = {},
    all = {parabolic = {powerStep = 100, keep = 12, plain = true}, bounce = {powerStep = 200, keep = 12, plain = true}},
  }

  -- Whether the executor can set a fuse: without wum.pilot.fuse, a worm throws with the 3 s it starts with.
  function FAMILY.canFuse(n)
    local P = wum.pilot
    return not P or P.fuse ~= nil or n == 3
  end

  function SOLVED.solve(ctx, stance, item, target, effort, near)
    local W, world = item.W, ctx.world
    local f = SOLVER.family(W)
    local shooter = {slot = ctx.me.slot, pos = stance.pos, side = world.side}
    local opt = EFFORT[effort][f] or {}
    local out
    if effort == "full" and near.hold then
      out = {{}}
      for k, v in pairs(near) do out[1][k] = v end
    else
      out = SOLVER.solve(world, shooter, W, target.ground and {pos = target.pos} or target, opt) or {}
    end
    for i = #out, 1, -1 do
      if out[i].fuse and not FAMILY.canFuse(out[i].fuse) then table.remove(out, i) end
    end
    for _, c in ipairs(out) do
      -- Assisted Shot decides where a shell really goes: every option that may be played is flown again with it
      if effort ~= "scan" and c.hold then SOLVER.refine(world, shooter, W, target, c) end
      if c.how == "sentry" then c.flat = SCORE.flat(c.shotDamage) end
      if forced(ctx, item) then c.flat = (c.flat or 0) + FORCED end
      if item.execute and f == "melee" then c.rows[1].kill = item.execute end
      if f == "placed" then      -- the farthest it can run before this goes off
        local ms = item.retreatMs or RETREAT
        local bestD = PHYS.dist(stance.pos, c.pos)
        for _, r in ipairs(MOVE.retreats(world, ctx.lv, stance, math.min(ms, c.arms or ms))) do
          local d = PHYS.dist(r.pos, c.pos)
          if d > bestD then c.retreat, bestD = r, d end
        end
      end
    end
    return out
  end

  function SOLVED.effects(ctx, c, item, knocks)
    local me = ctx.me
    if c.how == "mine" and c.miss > 0 then return {} end   -- nobody near enough to set it off
    local pos = me.pos
    if c.retreat then me.pos = c.retreat.pos end            -- the planner puts it back if the budget ends in here
    local rows = SOLVER.effects(ctx.world, item.W, c, knocks)
    me.pos = pos
    return rows
  end

  for _, name in ipairs{"parabolic", "fuse/bounce", "hitscan", "melee", "placed"} do FAMILY.register(name, SOLVED) end

  -- Skip Go has no target and is worth nothing: the planner falls back on it by itself. Registered so that it counts.
  FAMILY.register("turn utility", {targets = function() return {} end, estimate = function() return nil end,
    solve = function() return {} end}, {"SkipGo"})
end
