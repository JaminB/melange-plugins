-- SCORE: what a plan is worth, in points: one point is one health of an enemy worm. The level's weights (the stock tweaks of
-- client/levels.lua) come in as shares of the value every stock level has (REF), so a fit moves them freely.
--
-- A plan's score = the effect (what the shot does to worms) + the place (what standing there is worth).
--   effect   for enemies: health lost, kills (drowning is a chance), poison, times the item's prior, its learned multiplier, the
--            variety rule and the persona; against it, the same loss of allies times weights.ally (never under 1.5) and
--            one's own times 1 + wormExchange; and a little for an item that runs out
--   place    a crate picked up, Sandtide's line and clock, the walk; against it, how exposed the worm ends
--
-- Weights that no term reads yet: teleport, retreatOffensive, strikeSecondary, distance,
-- punchThroughLand, multipleUse, nearbyWorms, wormValue. They belong to the movement and family tasks.
do
  local REF = {damage = 0.04, kill = 200}
  local C = {
    kill = 50,            -- a worm out of the match, besides its health
    last = 0.25,          -- more for the last of a team, per lastInTeam over 1
    vital = 12,           -- winning the match with it, per tenfold of wormVital
    selfKill = 1.5,       -- one's own worm, against any other
    near = 6, nearRange = 500,   -- nearbyTargets: for a target right here, fading to none at the range
    poison = 10,          -- health a turn
    ammo = 6,             -- the last of an item; a share of it for one of several
    crate = 12,           -- per tenfold of weights.crate over 100
    exposedTo = 3, exposedRange = 800,   -- an enemy that sees the spot
    reached = 4,          -- and one close enough to bat
    mine = 8, mineRange = 60,
    edge = 10,            -- the sea all round
    line = 40,            -- under Sandtide's line at the turn's end
    lineTop = 6, lineGod = 12,   -- times that, for CPU5 and for God
    walk = 1 / 3000,      -- a point per 3 s of walking
    moveFirst = 0.25,     -- a point per point of weights.moveIfNotMoved, for any place but here (calibrated: stock's S2 move share)
    clock = 1 / 1000,     -- per ms of walking, when Sandtide's clock is nearly out
    drum = {damage = 40, damageRadius = 70, impulse = 0.15, impulseRadius = 90, impulseOffset = 0},   -- a guess, not measured
    persona = 0.5,        -- the most a persona changes an effect's value, up or down (gt-offline-bench O8: at a quarter no pair of 8 personas
                          -- differed over 100 turns each, the strike items won every plan; neutral has no style and is not touched)
    personaGain = 2,      -- the liking's terms are this many times their face value
  }
  SCORE.C = C

  local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end
  local function lean(ctx, axis) return ctx.style and ctx.style[axis] - 0.5 or 0 end   -- -0.5 .. 0.5; 0 without a persona

  -- The cost of an ally's health: the level's weight, moved by loyalty, never under 1.5.
  function SCORE.ally(ctx) return math.max(1.5, ctx.lv.weights.ally * (1 + lean(ctx, "loyalty"))) end

  -- A persona's liking for an effect, 0.5 .. 1.5. f: what the plan is like (SCORE.effect).
  function SCORE.liking(ctx, item, f)
    if not ctx.style then return 1 end
    local x = 0
    if item.k.family == "melee" then
      x = x + lean(ctx, "melee") * 0.5
    else
      x = x - lean(ctx, "melee") * 0.1
    end
    if item.k.clone then x = x + lean(ctx, "novelty") * 0.4 end
    x = x + (PERSONAS.likes(ctx.persona, item.k) and 0.15 or 0)
    if f.killed > 0.5 then x = x + lean(ctx, "aggression") * 0.2 + lean(ctx, "cruelty") * 0.2 end
    if f.weak then x = x + lean(ctx, "cruelty") * 0.2 end
    if f.self > 0 then x = x - lean(ctx, "caution") * 0.3 end
    if f.far then x = x + lean(ctx, "patience") * 0.3 - lean(ctx, "aggression") * 0.2 end
    if (f.drown or 0) > 0.5 or (f.hurt or 0) > 1 then x = x + lean(ctx, "showmanship") * 0.2 end
    if f.revenge then x = x + ctx.style.vengeance * 0.2 end
    return clamp(1 + x * C.personaGain, 1 - C.persona, 1 + C.persona)
  end

  -- What rows do: the score, what the plan is like, and the gain and harm in it. guess: a drowning no one has flown yet counts
  -- by the best a push can do to that worm (SCORE.soak).
  function SCORE.effect(ctx, item, rows, flat, guess)
    local u, world, me = ctx.lv.weights, ctx.world, ctx.me
    local gain, harm = 0, 0
    local f = {killed = 0, self = 0, hurt = 0, drown = 0}
    for _, r in ipairs(rows) do
      local w = ctx.bySlot[r.slot]
      if w then
        local hp = w.health
        local d = math.min(hp, r.damage + r.fall)
        local pk = math.max(r.drown, r.kill or 0)
        if guess and r.push and w.soak and w ~= me then
          local m = math.sqrt(r.push.x ^ 2 + r.push.y ^ 2 + r.push.z ^ 2)
          if m > 0.1 then pk = math.max(pk, w.soak) end
        end
        if d >= hp then pk = 1 end
        local loss = pk * hp + (1 - pk) * d
        if w.side ~= world.side then
          local v = loss * u.damage / REF.damage
          v = v + pk * C.kill * u.kill / REF.kill * (world.left[w.team] == 1 and 1 + C.last * math.max(0, u.lastInTeam - 1) or 1)
          if world.sideLeft[w.side] == 1 then v = v + pk * C.vital * math.log(1 + u.wormVital, 10) end
          if r.poison and not w.poisoned then v = v + (1 - pk) * math.min(hp - d, C.poison * u.poisoned / REF.damage) end
          if world.human[w.team] then v = v * (0.5 + 0.5 * u.humans) end
          if loss > 0 then
            v = v + C.near * u.nearbyTargets * math.max(0, 1 - ctx.range[w.slot] / C.nearRange) * math.min(1, loss / 20)
            f.hurt = f.hurt + 1
            f.weak = f.weak or hp <= 30
            f.far = f.far or ctx.range[w.slot] > 400
            f.revenge = f.revenge or (ctx.mood and ctx.mood.target == w.team)
          end
          f.killed, f.drown = f.killed + pk, math.max(f.drown, r.drown)
          gain = gain + v
        elseif w == me then
          f.self = loss
          harm = harm + (loss + pk * C.kill * C.selfKill) * (1 + u.wormExchange)
        else
          harm = harm + (loss + pk * C.kill) * SCORE.ally(ctx)
        end
      end
    end
    gain = gain + (flat or 0)
    if gain <= 0 then return -harm, f, gain, harm end
    return gain * item.worth * SCORE.liking(ctx, item, f) - harm - item.cost, f, gain, harm
  end

  -- What damage without a blast of its own (a sentry's shots to come) counts for.
  function SCORE.flat(damage) return 0.5 * (damage or 0) end

  -- The drums a blast sets off: their rows, as a share (the level's explosiveSecondary).
  function SCORE.chain(ctx, item, pos)
    local share = math.min(1, ctx.lv.weights.explosiveSecondary)
    local out = {}
    if share <= 0 or not pos or (item.W.damageRadius or 0) <= 0 or item.W.class ~= "payload" then return out end
    for _, d in ipairs(ctx.world.drums) do
      if PHYS.dist(d, pos) < item.W.damageRadius then
        for _, r in ipairs(BLAST.at(ctx.world, C.drum, d, 0)) do
          r.damage = r.damage * share
          out[#out + 1] = r
        end
      end
    end
    return out
  end

  -- Two lists of rows as one, with one row per worm. Never changes either.
  function SCORE.merge(rows, more)
    if #more == 0 then return rows end
    local by, out = {}, {}
    for _, list in ipairs{rows, more} do
      for _, r in ipairs(list) do
        local q = by[r.slot]
        if q then
          q.damage, q.fall, q.drown = q.damage + r.damage, q.fall + r.fall, 1 - (1 - q.drown) * (1 - r.drown)
          q.poison, q.kill, q.push = q.poison or r.poison, q.kill or r.kill, q.push or r.push
        else
          q = {slot = r.slot, damage = r.damage, fall = r.fall, drown = r.drown, poison = r.poison, kill = r.kill, push = r.push}
          by[r.slot] = q
          out[#out + 1] = q
        end
      end
    end
    return out
  end

  -- How much of the sea is round a spot, 0..1: the share of eight directions with no dry land 80 units out.
  function SCORE.edge(world, pos)
    local wet = 0
    for i = 0, 7 do
      local x, z = pos.x + 80 * math.cos(i * math.pi / 4), pos.z + 80 * math.sin(i * math.pi / 4)
      local y0, y1 = pos.y + 60, world.water - 5
      if y0 <= y1 or not world.ray(x, y0, z, x, y1, z) then wet = wet + 1 end
    end
    return wet / 8
  end

  -- How likely a blast beside a worm is to drown it, at the best: pushed as such a blast does, in eight directions.
  function SCORE.soak(world, w)
    local best = 0
    for i = 0, 7 do
      best = math.max(best, BLAST.glance(world, w.pos, PHYS.dir(i * math.pi / 4, 1), 0.3).drown)
      if best >= 0.7 then break end
    end
    return best
  end

  -- How exposed a worm is at a spot, in points. edge: look for the sea too.
  function SCORE.exposure(ctx, pos, edge)
    local world, x = ctx.world, 0
    for i = 1, math.min(3, #ctx.nearest) do
      local e = ctx.nearest[i]
      local d = PHYS.dist(e.pos, pos)
      if d < C.exposedRange and not world.ray(e.pos.x, e.pos.y + 15, e.pos.z, pos.x, pos.y + 10, pos.z) then x = x + C.exposedTo end
      if d < 45 then x = x + C.reached end
    end
    for _, m in ipairs(world.mines) do
      if PHYS.dist(m, pos) < C.mineRange then x = x + C.mine * math.min(1, ctx.lv.weights.explosiveThreat) end
    end
    if edge then x = x + C.edge * SCORE.edge(world, pos) end
    return x * ctx.lv.weights.retreatDefensive * (1 + lean(ctx, "caution"))
  end

  -- What a crate is worth.
  function SCORE.crate(ctx, crate)
    local u, me = ctx.lv.weights, ctx.me
    local v = C.crate * math.log(1 + u.crate / 100, 10)
    if crate.kind == "health" then
      v = v * u.crateHealth * (me.poisoned and u.crateHealthPoisoned or me.health < ctx.lv.movement.healthCrateBelow and 1.5 or 1)
    elseif crate.kind == "utility" then
      v = v * u.crateUtility
    else
      v = v * u.crateWeapon
    end
    return v * (1 + lean(ctx, "greed"))
  end

  -- What ending the turn at a stance is worth.
  function SCORE.place(ctx, stance)
    local world, lv = ctx.world, ctx.lv
    -- weights.move scales the cost of walking (10 = the cost above; calibrated: stock's S2 walk distance)
    local s = -SCORE.exposure(ctx, stance.pos, lv.search.threatCheck) - stance.ms * C.walk * (PERSONAS.WALK[ctx.persona] or 1) * (lv.weights.move / 10)
    if stance.crate then s = s + SCORE.crate(ctx, world.crates[stance.crate]) end
    if stance.kind ~= "here" then s = s + lv.weights.moveIfNotMoved * C.moveFirst end
    s = s + (stance.taste or 0)       -- a kind of move's own cost or liking (a flight's)
    if stance.kind == "rope" then s = s + lv.movement.ropeTaste end    -- the rope: calibrated like the hops (stock never roped)
    if stance.kinds then      -- a level's taste for jumping and flipping (a calibration value: stock's S3 rates)
      local j, f = false, false
      for _, k in ipairs(stance.kinds) do j, f = j or k == "jump", f or k == "backflip" end
      s = s + (j and lv.movement.hopJump or 0) + (f and lv.movement.hopFlip or 0)
    end
    local m = lv.awareness.mechanics
    if world.line and stance.pos.y < world.line then
      -- CPU5 and God (mechanics 1) weigh the line like a kill, God twice that: at 40 a plan worth 150 or more won over it and CPU5
      -- ended under the line on 38 % of the turns that had a way above it, God on 19 % (gt-offline-bench O6: 80 % and 95 % are asked)
      s = s - C.line * m * (m >= 1 and (lv.search.threatCheck and C.lineGod or C.lineTop) or 1)
    end
    if world.clock and world.clock < 30000 then s = s - stance.ms * C.clock * m end
    return s
  end

  -- How flashy a plan is: God's tie-break.
  function SCORE.flash(c)
    local f, o = c.facts, c.option
    if not f then return 0 end
    return 3 * f.killed + 2 * f.drown + f.hurt + math.min(3, o.bounces or 0) * 0.5 + ((o.pitch or 0) > 0.9 and 0.5 or 0)
      + (c.item.k.clone and 1 or 0) + (c.item.execute and 2 or 0)
  end
end
