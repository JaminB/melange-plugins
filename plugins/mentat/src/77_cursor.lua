-- CURSOR: the items played with a cursor or a scope: the strikes (Airstrike, Super Airstrike, Concrete Donkey, Fatkins, Alien
-- Abduction), the Homing Missile, the Girder, the Sniper Rifle's scope and the Binoculars (docs/re/hands-cursor.md and
-- hands-girder.md in Melange; docs/cursor-lab.md here for the numbers below).
--
-- Planning: a strike is a few bombs dropped along a heading, each flown from the plane to the land (CHAIN.fly, so wind and slopes
-- count); a homing missile is flown in a model of its three stages with land avoidance; a girder is a box put where it covers
-- a worm from its enemies, closes the gap to a crate, or stands between an enemy and the way to this worm.
-- Playing: wum.pilot.target (the cursor goes to the point, the item is used) or wum.pilot.girder, the level's error added to the
-- point first. What came of it (where the bombs fell, where the missile ended) is logged for the lab.
do
  local K = PHYS.K
  local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end
  local function wrap(a) return (a + math.pi) % (2 * math.pi) - math.pi end
  local function horiz(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  -- Fitted in the lab (docs/cursor-lab.md): the bombs of a strike are released `height` over the point and `speed` (units a ms)
  -- along the heading, spaced `spacing` units apart.
  CURSOR.P = {
    -- y0: the height the bombs are released at (absolute; up: over the point), speed along the heading (units a ms), spacing (units
    -- along the heading). From the first lab run (L-20261208-210407-9858): a bomber's bombs leave at y 681.2 at 0.15, 47.3 apart.
    air = {n = 6, spacing = 47.3, y0 = 681.2, speed = 0.15, lead = -7.4},   -- lead: the bombs land this far along the heading from the model (median of 33)
    super = {n = 3, spacing = 137, y0 = 739, speed = 0, lead = -4.9},
    fat = {n = 1, spacing = 0, y0 = 681.2, speed = 0.15},
    donkey = {n = 1, spacing = 0, up = 1523, speed = 0},
    alien = {radius = 175, share = 0.5},   -- lab: a worm in the beam lost half its health
    heading = 0,            -- where a strike goes when the cursor's view is not turned (the view's default)
    homing = {power = 0.53, ticks = 41, speed = nil},
    girder = {w = 94.1, h = 48.1, lift = 1, reach = 280},
  }
  local P = CURSOR.P

  local KIND = {kWeaponAirstrike = "air", kWeaponSuperAirstrike = "super", kWeaponConcreteDonkey = "donkey", kWeaponFatkins = "fat",
    kWeaponAlienAbduction = "alien", kUtilityBinoculars = "bino"}
  local AIM = {["target-line"] = "air", ["target-point"] = "donkey"}
  CURSOR.KIND = KIND

  local function kindOf(item)
    local k = item.k
    return KIND[k.base or item.name] or AIM[k.aim] or "donkey"
  end
  CURSOR.kindOf = kindOf

  local function switch(name)
    local s = EXEC.switches and EXEC.switches() or {}
    return s[name]
  end

  local function forced(ctx, item)
    local f = ctx.force
    return f and not f.order and f.weapon and (f.weapon == item.name or f.weapon == item.k.key)
  end

  -- Rows of what a bomb of W does at epi, for every worm: merged over the bombs of a run.
  local function blastRows(ctx, W, impacts, knocks)
    local acc = {}
    for _, im in ipairs(impacts) do
      if im.how ~= "sea" then
        local rows = BLAST.at(ctx.world, W, im, knocks)
        if im.slot and (W.impactDamage or 0) > 0 then
          for _, r in ipairs(rows) do
            if r.slot == im.slot then r.damage = r.damage + W.impactDamage end
          end
        end
        acc = SCORE.merge(acc, rows)
      end
    end
    return acc
  end

  -- ------------------------------------------------------------ the strikes
  -- The bombs of a strike on point p along yaw: {x, y, z, how, slot}. land: fly each from the plane (wind, slopes, worms in
  -- the way); else straight down on a flat land at p's height.
  function CURSOR.impacts(world, W, q, p, yaw, land)
    local dx, dz = math.sin(yaw), math.cos(yaw)
    local out = {}
    local g = BALL.accel(world, W).y
    local top = q.y0 and math.max(q.y0, p.y + 80) or p.y + q.up
    local fall = math.sqrt(2 * (top - p.y) / math.abs(g))
    for i = 1, q.n do
      local o = (i - (q.n + 1) / 2) * q.spacing + (q.lead or 0)
      local x, z = p.x + dx * o, p.z + dz * o
      if land then
        local from = {x = x - dx * q.speed * fall, y = top, z = z - dz * q.speed * fall}
        local r = CHAIN.fly(world, W, from, {x = dx * q.speed, y = 0, z = dz * q.speed}, {})
        out[#out + 1] = {x = r.pos.x, y = r.pos.y, z = r.pos.z, how = r.how, slot = r.slot}
      else
        out[#out + 1] = {x = x, y = p.y, z = z, how = "land"}
      end
    end
    return out
  end

  -- The beam takes half the health of each worm within its radius that has open sky over it (lab: 172 in, 185 out; the
  -- worms under a roof of land lost nothing).
  local function alienRows(ctx, p)
    local rows = {}
    for _, w in ipairs(ctx.world.worms) do
      if horiz(w.pos, p) <= P.alien.radius and not ctx.world.ray(w.pos.x, w.pos.y + 25, w.pos.z, w.pos.x, w.pos.y + 900, w.pos.z) then
        rows[#rows + 1] = {slot = w.slot, damage = math.floor(w.health * P.alien.share), drown = 0, fall = 0}
      end
    end
    return rows
  end

  local function rowsOf(ctx, item, kind, c, knocks)
    if kind == "alien" then return alienRows(ctx, c.point) end
    if kind == "bino" then return {} end
    return blastRows(ctx, item.W, c.impacts, knocks)
  end

  local STRIKE = {}

  -- The worms near a point that a line of bombs could reach, other than `slot`.
  local function neighbours(ctx, q, p, slot)
    local reach = q.n * q.spacing / 2 + 60
    local out = {}
    for _, w in ipairs(ctx.world.worms) do
      if w.slot ~= slot and horiz(w.pos, p) <= reach then out[#out + 1] = w end
    end
    return out
  end

  local function nominal(ctx, item, kind, p, yaw)
    local q = P[kind]
    if kind == "alien" or kind == "bino" then return {point = p, yaw = yaw, impacts = {}} end
    return {point = p, yaw = yaw, impacts = CURSOR.impacts(ctx.world, item.W, q, p, yaw, false)}
  end

  local function value(ctx, item, kind, p, yaw)
    local c = nominal(ctx, item, kind, p, yaw)
    return (SCORE.effect(ctx, item, rowsOf(ctx, item, kind, c, 0), nil, true)), c
  end

  -- The headings worth a look for a run of bombs on a worm: towards each other worm near it, and the default.
  local function headings(ctx, item, kind, target)
    local q = P[kind]
    if kind == "alien" or kind == "bino" or q.n < 2 then return {P.heading} end
    if not ctx.lv.search.strikeDirection then return {P.heading} end
    local out = {}
    local function add(h)
      for _, o in ipairs(out) do
        if math.abs(wrap(o - h)) < 0.12 then return end
      end
      out[#out + 1] = h
    end
    add(P.heading)
    for _, w in ipairs(neighbours(ctx, q, target.pos, target.slot)) do add(math.atan(w.pos.x - target.pos.x, w.pos.z - target.pos.z)) end
    for i = 0, 3 do add(i * math.pi / 4) end
    return out
  end

  function STRIKE.estimate(ctx, item, target)
    local kind = kindOf(item)
    if kind == "bino" then return forced(ctx, item) and 1 or nil end
    local best = 0
    for _, h in ipairs(headings(ctx, item, kind, target)) do
      local v = value(ctx, item, kind, target.pos, h)
      if v > best then best = v end
    end
    return best > 0 and best or nil
  end

  -- The places and headings to aim at for a target: the three best, by what they would do on flat land.
  function STRIKE.look(ctx, item, target)
    local kind = kindOf(item)
    local list = {}
    for i, h in ipairs(headings(ctx, item, kind, target)) do
      local v = value(ctx, item, kind, target.pos, h)
      list[#list + 1] = {{id = target.id .. "h" .. i, slot = target.slot, pos = target.pos, yaw = h}, v, i}
    end
    table.sort(list, function(a, b)
      if a[2] ~= b[2] then return a[2] > b[2] end
      return a[3] < b[3]
    end)
    for i = #list, 4, -1 do list[i] = nil end
    if #list == 0 then return {{target, STRIKE.estimate(ctx, item, target) or 0}} end
    return list
  end

  function STRIKE.solve(ctx, stance, item, target, effort, near)
    local kind = kindOf(item)
    local yaw = target.yaw or (near and near.yaw) or P.heading
    local p = target.pos
    local c = nominal(ctx, item, kind, p, yaw)
    if effort ~= "scan" and #c.impacts > 0 then
      c.impacts = CURSOR.impacts(ctx.world, item.W, P[kind], p, yaw, true)
    end
    c.family, c.how, c.kind, c.bombs = "strike", kind, kind, kind == "super" and P.super.n or nil
    c.target = target.slot
    if kind == "bino" then c.flat = 1 end    -- a look has no damage: only a forced turn asks for it
    return {c}
  end

  function STRIKE.effects(ctx, c, item, knocks)
    local kind = c.kind
    c.cache = c.cache or {}
    local key = tostring(knocks)
    if not c.cache[key] then c.cache[key] = rowsOf(ctx, item, kind, c, knocks) end
    return c.cache[key]
  end

  CURSOR.STRIKE = STRIKE
  FAMILY.register("cursor/strike", STRIKE)

  -- ------------------------------------------------------------ the homing missile
  -- Its stages (the container): the launch, the homing, the rest. Read once per container.
  local hcache = {}
  function CURSOR.homingParams(W)
    local c = hcache[W.name]
    if c then return c end
    local h = wum.game and wum.game.weapon and wum.game.weapon(W.name)
    local function get(f, d)
      local x = h and h:get(f)
      return type(x) == "number" and x or d
    end
    c = {s1 = get("Stage1Duration", 500), s2 = get("Stage2Duration", 3000), s3 = get("Stage3Duration", 3000),
      vmax = get("MaxHomingSpeed", 0.5), acc = get("HomingAcceleration", 0.001), avoids = get("AvoidsLand", 1) ~= 0,
      vdist = get("VerticalLandAvoidanceDistance", 40), fdist = get("ForwardLandAvoidanceDistance", 60),
      vforce = get("VerticalLandAvoidanceForce", 0.001), fforce = get("ForwardLandAvoidanceForce", 0.001)}
    hcache[W.name] = c
    return c
  end

  -- A flight of the missile launched from p along (yaw, pitch) at speed, to a locked point. Returns {how = "land" | "sea" | "hit" |
  -- "time", pos, dist, ms}. A coarse model in 40 ms steps (the lab's fit: docs/cursor-lab.md).
  function CURSOR.homing(world, H, p, yaw, pitch, speed, tpos, hitR)
    local dt = 40
    local v = PHYS.dir(yaw, pitch)
    v = {x = v.x * speed, y = v.y * speed, z = v.z * speed}
    local t, best = 0, math.huge
    local g = world.slow or world.gravity
    local total = H.s1 + H.s2 + H.s3
    while t < total + 4000 do
      local q = {x = p.x + v.x * dt, y = p.y + v.y * dt, z = p.z + v.z * dt}
      if t >= H.s1 and t < H.s1 + H.s2 then
        local u, d = PHYS.norm(tpos.x - p.x, tpos.y - p.y, tpos.z - p.z)
        local s = math.min(H.vmax, math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) + H.acc * dt)
        local cur = PHYS.norm(v.x, v.y, v.z)
        local k = clamp(H.acc * dt * 4, 0, 1)
        local n = PHYS.norm(cur.x + (u.x - cur.x) * k, cur.y + (u.y - cur.y) * k, cur.z + (u.z - cur.z) * k)
        v = {x = n.x * s, y = n.y * s, z = n.z * s}
        if H.avoids then
          local r = world.ray(p.x, p.y, p.z, p.x + n.x * H.fdist, p.y + n.y * H.fdist, p.z + n.z * H.fdist)
          if r then v.y = v.y + H.fforce * dt * 4 end
        end
      elseif t >= H.s1 + H.s2 then
        v.y = v.y + g * dt
      end
      local r = world.ray(p.x, p.y, p.z, q.x, q.y, q.z)
      if r and r > 0 then
        q = {x = p.x + (q.x - p.x) * r, y = p.y + (q.y - p.y) * r, z = p.z + (q.z - p.z) * r}
        return {how = "land", pos = q, dist = PHYS.dist(q, tpos), ms = t + dt * r}
      end
      if q.y < world.water - K.seaBelow then return {how = "sea", pos = q, dist = PHYS.dist(q, tpos), ms = t} end
      p = q
      t = t + dt
      local d = PHYS.dist(p, tpos)
      best = math.min(best, d)
      if d <= (hitR or 12) then return {how = "hit", pos = p, dist = d, ms = t} end
    end
    return {how = "time", pos = p, dist = PHYS.dist(p, tpos), ms = t}
  end

  local HOMING = {}
  local RANGE = 2200

  function HOMING.estimate(ctx, item, target)
    local d = horiz(ctx.me.pos, target.pos)
    if d > RANGE then return nil end
    local rows = BLAST.at(ctx.world, item.W, target.pos, 0)
    local v = (SCORE.effect(ctx, item, rows, nil, true))
    return v * 0.7 * (1 - 0.4 * d / RANGE)
  end

  local function launchSpeed(W)
    return BALL.speed(W, P.homing.power)
  end

  function HOMING.solve(ctx, stance, item, target, effort, near)
    local world, W = ctx.world, item.W
    local H = CURSOR.homingParams(W)
    local from = BALL.origin(W, stance.pos, math.atan(target.pos.x - stance.pos.x, target.pos.z - stance.pos.z))
    local bearing = math.atan(target.pos.x - stance.pos.x, target.pos.z - stance.pos.z)
    local pitches = effort == "scan" and {0.5, 1.0} or {0.2, 0.5, 0.8, 1.1, 1.35}
    local yaws = effort == "scan" and {0} or {0, -0.12, 0.12}
    if effort == "full" and near and near.pitch then pitches, yaws = {near.pitch - 0.1, near.pitch, near.pitch + 0.1}, {near.dyaw or 0} end
    local out = {}
    for _, dy in ipairs(yaws) do
      for _, pitch in ipairs(pitches) do
        if pitch >= (W.aimMin or -1.57) and pitch <= (W.aimMax or 1.57) then
          local r = CURSOR.homing(world, H, from, bearing + dy, pitch, launchSpeed(W), target.pos, W.damageRadius * 0.5)
          local prob = r.how == "hit" and 0.9 or (r.dist <= W.damageRadius * 0.8 and r.how ~= "sea") and 0.5 or 0
          if prob > 0 then
            out[#out + 1] = {family = "homing", how = "homing", yaw = bearing + dy, dyaw = dy, pitch = pitch, prob = prob, at = r.pos,
              t = r.ms, miss = r.dist, target = target.slot}
          end
          world.pause(1)
        end
      end
    end
    table.sort(out, function(a, b)
      if a.prob ~= b.prob then return a.prob > b.prob end
      return a.miss < b.miss
    end)
    for i = #out, 3, -1 do out[i] = nil end
    return out
  end

  function HOMING.effects(ctx, c, item, knocks)
    local rows = BLAST.at(ctx.world, item.W, c.at, knocks)
    for _, r in ipairs(rows) do r.damage, r.fall, r.drown = r.damage * c.prob, r.fall * c.prob, r.drown * c.prob end
    return rows
  end

  CURSOR.HOMING = HOMING
  FAMILY.register("homing", HOMING)

  -- ------------------------------------------------------------ the girder
  local GIRDER = {}
  local C = SCORE.C

  local function ground(world, x, y, z, up, down)
    local t = world.ray(x, y + up, z, x, y - down, z)
    if t and t > 0 then return y + up - (up + down) * t end
  end

  -- The height of a girder's centre over x, z: its underside a little over the highest land under its footprint, or nil on a
  -- footprint whose land varies more than a worm climbs.
  local function perch(world, x, z, y)
    local G = P.girder
    local lo, hi
    for _, o in ipairs{{0, 0}, {-G.w / 2, -G.w / 2}, {G.w / 2, -G.w / 2}, {-G.w / 2, G.w / 2}, {G.w / 2, G.w / 2}} do
      local g = ground(world, x + o[1], y, z + o[2], 60, 80)
      if g then
        lo, hi = math.min(lo or g, g), math.max(hi or g, g)
      end
    end
    if not hi or hi - lo > 70 or math.abs(hi - y) > 60 then return nil end
    return hi + G.h / 2 + G.lift
  end

  -- Whether the box at pos (the girder's centre) has the room: nothing of the land in it, none of the worms.
  local function roomAt(world, pos, noLand)
    local G = P.girder
    local hw, hh = G.w / 2, G.h / 2
    for _, w in ipairs(world.worms) do
      if math.abs(w.pos.x - pos.x) < hw + 12 and math.abs(w.pos.z - pos.z) < hw + 12 and w.pos.y > pos.y - hh - 20 and w.pos.y < pos.y + hh + 20 then
        return false
      end
    end
    if noLand then return true end
    for _, o in ipairs{{0, 0}, {-hw + 2, -hw + 2}, {hw - 2, -hw + 2}, {-hw + 2, hw - 2}, {hw - 2, hw - 2}, {0, -hw + 2}, {0, hw - 2}, {-hw + 2, 0}, {hw - 2, 0},
      {-hw / 2, -hw / 2}, {hw / 2, -hw / 2}, {-hw / 2, hw / 2}, {hw / 2, hw / 2}} do
      local x, z = pos.x + o[1], pos.z + o[2]
      local t = world.ray(x, pos.y + hh, z, x, pos.y - hh + 2.5, z)
      if t then return false end
    end
    return true
  end

  -- Whether the segment a-b crosses the box at pos (the slab method).
  local function crosses(pos, a, b)
    local G = P.girder
    local lo = {x = pos.x - G.w / 2, y = pos.y - G.h / 2, z = pos.z - G.w / 2}
    local hi = {x = pos.x + G.w / 2, y = pos.y + G.h / 2, z = pos.z + G.w / 2}
    local t0, t1 = 0, 1
    for _, ax in ipairs{"x", "y", "z"} do
      local d = b[ax] - a[ax]
      if math.abs(d) < 1e-9 then
        if a[ax] < lo[ax] or a[ax] > hi[ax] then return false end
      else
        local u0, u1 = (lo[ax] - a[ax]) / d, (hi[ax] - a[ax]) / d
        if u0 > u1 then u0, u1 = u1, u0 end
        t0, t1 = math.max(t0, u0), math.min(t1, u1)
        if t0 > t1 then return false end
      end
    end
    return true
  end

  local function seen(world, e, pos)
    return not world.ray(e.pos.x, e.pos.y + 15, e.pos.z, pos.x, pos.y + 10, pos.z)
  end

  -- The places for a girder this turn: {id, kind, pos, value, retreat}.
  function GIRDER.targets(ctx, item)
    if ctx.girderSites then return ctx.girderSites end
    local out = {}
    local ok, err = pcall(GIRDER.sites, ctx, out)
    if not ok and err ~= PHYS.SPENT then error(err, 0) end
    ctx.girderSites = out
    return out
  end

  function GIRDER.sites(ctx, out)
    local world, me, G = ctx.world, ctx.me, P.girder
    local drive = ctx.lv.weights.retreatDefensive
    -- cover (and a block when the enemy is near): between this worm and the enemies that see it
    for i = 1, math.min(3, #ctx.nearest) do
      local e = ctx.nearest[i]
      local d = horiz(e.pos, me.pos)
      if d > 40 and d < C.exposedRange then
        local ux, uz = (e.pos.x - me.pos.x) / d, (e.pos.z - me.pos.z) / d
        for _, s in ipairs{60, 85} do
          local x, z = me.pos.x + ux * s, me.pos.z + uz * s
          local py = perch(world, x, z, me.pos.y)
          if py and horiz({x = x, z = z}, e.pos) > G.w / 2 + 15 then
            local pos = {x = x, y = py, z = z}
            if horiz(pos, me.pos) <= G.reach and roomAt(world, pos) then
              local blocks, now = 0, 0
              for j = 1, math.min(3, #ctx.nearest) do
                local f = ctx.nearest[j]
                if horiz(f.pos, me.pos) < C.exposedRange and seen(world, f, me.pos) then
                  now = now + 1
                  if crosses(pos, {x = f.pos.x, y = f.pos.y + 15, z = f.pos.z}, {x = me.pos.x, y = me.pos.y + 10, z = me.pos.z}) then
                    blocks = blocks + 1
                  end
                end
              end
              if blocks > 0 then
                out[#out + 1] = {id = "gc" .. i .. "_" .. s, kind = d < 130 and "block" or "cover", pos = pos, value = blocks * C.exposedTo * drive * 1.5}
                break
              end
            end
          end
        end
      end
    end
    -- the lab (a forced girder turn): one pose toward the nearest enemy, wanted or not, so the use can be measured
    if #out == 0 and EXEC.switches().girderLab and ctx.nearest[1] then
      local e = ctx.nearest[1]
      local d = math.max(horiz(e.pos, me.pos), 1)
      local ux, uz = (e.pos.x - me.pos.x) / d, (e.pos.z - me.pos.z) / d
      for _, turn in ipairs{0, 0.5, -0.5, 1, -1, 2} do
        local c, s = math.cos(turn), math.sin(turn)
        local vx, vz = ux * c - uz * s, ux * s + uz * c
        for _, r in ipairs{70, 100, 50, 130} do
          local x, z = me.pos.x + vx * r, me.pos.z + vz * r
          local py = perch(world, x, z, me.pos.y)
          if py then
            local pos = {x = x, y = py, z = z}
            if roomAt(world, pos) then out[#out + 1] = {id = "gl" .. r, kind = "cover", pos = pos, value = 1} break end
          end
        end
        if #out > 0 then break end
      end
    end
    -- a bridge: a crate no route reaches, over a gap in the way
    local reachable = {}
    for _, st in ipairs(ctx.stances or {}) do
      if st.crate then reachable[st.crate] = true end
    end
    for ci, cr in ipairs(world.crates or {}) do
      local d = horiz(cr.pos, me.pos)
      if not reachable[ci] and d > 30 and d < G.reach and math.abs(cr.pos.y - me.pos.y) < 70 then
        local ux, uz = (cr.pos.x - me.pos.x) / d, (cr.pos.z - me.pos.z) / d
        local gapFrom, gapTo, lastG = nil, nil, me.pos.y
        for s = 10, d, 10 do
          local x, z = me.pos.x + ux * s, me.pos.z + uz * s
          local g = ground(world, x, lastG, z, 40, 60)
          if not g then
            gapFrom = gapFrom or s
          elseif gapFrom then
            gapTo = s
            break
          else
            lastG = g
          end
        end
        if gapFrom and gapTo and gapTo - gapFrom <= G.w - 10 then
          local mid = (gapFrom + gapTo) / 2
          local x, z = me.pos.x + ux * mid, me.pos.z + uz * mid
          local pos = {x = x, y = lastG - G.h / 2 + 2, z = z}
          if roomAt(world, pos, true) then
            out[#out + 1] = {id = "gb" .. ci, kind = "bridge", pos = pos, value = SCORE.crate(ctx, cr), crate = ci,
              retreat = {id = "bridge" .. ci, kind = "walk", pos = cr.pos, ms = d / 0.06, dist = d, crate = ci}}
          end
        end
      end
    end
  end

  function GIRDER.estimate(ctx, item, target) return target.value end

  function GIRDER.solve(ctx, stance, item, target, effort)
    return {{family = "girder", how = "girder", kind = target.kind, at = target.pos, flat = target.value, rows = {}, retreat = target.retreat,
      target = target.slot}}
  end

  function GIRDER.effects() return {} end

  CURSOR.GIRDER = GIRDER
  FAMILY.register("girder", GIRDER)

  -- ------------------------------------------------------------ the sniper's scope
  local base = FAMILY.of({family = "hitscan"})
  local SNIPER = setmetatable({}, {__index = base})
  CURSOR.SNIPER = SNIPER
  FAMILY.register("hitscan", SNIPER, {"SniperRifle"})

  -- ------------------------------------------------------------ playing them
  local function ms() return wum.game.tick() * 20 end
  local function now(handles)
    local out = {}
    for _, e in ipairs(wum.game.entities and wum.game.entities{"projectile", "flyer", "walker"} or {}) do
      if not handles or handles[e.handle] == nil then out[#out + 1] = e end
    end
    return out
  end
  local function handlesNow()
    local out = {}
    for _, e in ipairs(now()) do out[e.handle] = true end
    return out
  end
  local function wormPos(slot)
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.slot == slot and w.alive then return {x = w.pos.x, y = w.pos.y, z = w.pos.z} end
    end
  end

  -- Follows what the item sent out (everything new since `before`) until it is gone: every payload's first reading, its last, and
  -- where its flight meets the land. limit: ms of sim time.
  local function follow(T, before, limit, quiet)
    local seen, order = {}, {}
    local t0, lastNew = ms(), ms()
    while ms() - t0 < limit do
      local alive = 0
      for _, e in ipairs(now()) do
        if not before[e.handle] then
          local s = seen[e.handle]
          if not s then
            s = {handle = e.handle, label = e.label, kind = e.kind, t = ms(), first = {x = e.pos.x, y = e.pos.y, z = e.pos.z},
              vel = e.vel and {x = e.vel.x, y = e.vel.y, z = e.vel.z}, motion = e.motion, p0 = e.p0, v0 = e.v0, a = e.a, t0 = e.t0, path = ""}
            seen[e.handle] = s
            order[#order + 1] = s
            lastNew = ms()
          end
          s.last, s.lastT, s.alive = {x = e.pos.x, y = e.pos.y, z = e.pos.z}, ms(), true
          if switch("trace") and (not s.nextT or ms() >= s.nextT) then
            s.nextT = ms() + 80
            s.path = s.path .. string.format("%.0f,%.0f,%.0f,%.0f;", ms() - s.t, e.pos.x, e.pos.y, e.pos.z)
          end
          alive = alive + 1
        end
      end
      for _, s in ipairs(order) do
        if s.lastT and s.lastT < ms() then s.alive = false end
      end
      if #order > 0 and alive == 0 and ms() - lastNew >= (quiet or 600) then break end
      EXEC.sleep(1)
    end
    return order
  end

  local function pt(p) return p and string.format("%.1f,%.1f,%.1f", p.x, p.y, p.z) or "-" end

  -- A pilot call to its end: ok (true or nil), why, and the event {x, y, z, err, ...} either way.
  local function call(T, what, name, args)
    local ok, a2, a3 = EXEC.call(T, what, name, args)
    if ok then return true, nil, a2 end
    return nil, a2, a3
  end

  -- Every explosion while a use is watched: {t, x, y, z, r (the worm damage radius), blast}.
  local carves

  U.on("Explosion", function(e)
    if not carves or type(e.damageEpicentre) ~= "table" then return end
    local c = e.damageEpicentre
    carves[#carves + 1] = {t = ms(), blast = true, x = c[1], y = c[2], z = c[3], r = e.wormDamageRadius}
  end)

  -- The worms' health when the item was used, kept until the turn ends (damage is booked then): see "cursor-result".
  local pendingHp
  U.on("melange.turn", function()
    if not pendingHp then return end
    local after = {}
    for _, w in ipairs(wum.game.worms() or {}) do after[w.slot] = {h = w.health, alive = w.alive} end
    local out = {}
    for slot, b in pairs(pendingHp.hp) do
      local a = after[slot]
      local d = b.h - (a and a.alive and a.h or 0)
      if d ~= 0 then out[#out + 1] = string.format("%d:%.0f%s", slot, d, (a and a.alive) and "" or "x") end
    end
    table.sort(out)
    U.log("info", "cursor-result: " .. wum.json.encode({kind = pendingHp.kind, turn = pendingHp.turn, team = pendingHp.team, lost = table.concat(out, " ")}))
    pendingHp = nil
  end)

  -- One line for the use, one for its long parts (the log cuts a line at about 8000 characters).
  local function emit(rec)
    local long = {turn = rec.turn, team = rec.team, kind = rec.kind, carves = rec.carves, impacts = rec.impacts, flights = rec.flights}
    rec.carves, rec.impacts, rec.flights = nil, nil, nil
    U.log("info", "cursor: " .. wum.json.encode(rec))
    if long.carves or long.impacts or long.flights then U.log("info", "cursor-detail: " .. wum.json.encode(long)) end
  end

  local function healths()
    local out = {}
    for _, w in ipairs(wum.game.worms() or {}) do out[w.slot] = {h = w.health, alive = w.alive, x = w.pos.x, y = w.pos.y, z = w.pos.z} end
    return out
  end

  local function strikeLog(T, plan, rec, seen)
    rec.impacts = {}
    for _, s in ipairs(seen) do
      if s.kind == "projectile" then
        rec.impacts[#rec.impacts + 1] = {first = s.first, vel = s.vel, last = s.last, p0 = s.p0, v0 = s.v0, a = s.a, t0 = s.t0, path = s.path ~= "" and s.path or nil,
          label = s.label, t = s.t}
      end
    end
    -- where it went off: the main blasts (the biggest radius of the use), else where each flyer was last seen
    local list, rmax = {}, 0
    for _, b in ipairs(rec.carves or {}) do
      if b.blast and b.r and b.r > rmax then rmax = b.r end
    end
    for _, b in ipairs(rec.carves or {}) do
      if b.blast and rmax > 0 and b.r >= rmax * 0.9 then list[#list + 1] = b end
    end
    rec.blasts = #list
    if #list == 0 then
      for _, i in ipairs(rec.impacts) do
        if i.last then list[#list + 1] = i.last end
      end
    end
    local cx, cz = 0, 0
    for _, p in ipairs(list) do cx, cz = cx + p.x / #list, cz + p.z / #list end
    if #list > 0 then rec.centre = {x = cx, z = cz} end
    local pred = plan.option.impacts or {}
    local shift = {x = (rec.aimPt and rec.aimPt.x or plan.option.point.x) - plan.option.point.x, z = (rec.aimPt and rec.aimPt.z or plan.option.point.z) - plan.option.point.z}
    -- each predicted impact against the nearest observed one
    local errs = {}
    for _, q in ipairs(pred) do
      local best
      for _, p in ipairs(list) do
        local d = horiz(p, {x = q.x + shift.x, z = q.z + shift.z})
        if not best or d < best then best = d end
      end
      if best then errs[#errs + 1] = string.format("%.1f", best) end
    end
    rec.predErr = table.concat(errs, ",")    -- the pattern moved by the level's aim error: what the model is asked
    rec.aimPt = nil
    emit(rec)
  end

  local function normal(T) return SKILL.normal(T.hand) end

  function STRIKE.exec(T, plan)
    local item = {k = KNOW.get(plan.item), name = plan.item}
    local kind = kindOf(item)
    local c, lv = plan.option, T.lv
    local sigma = (kind == "alien" or kind == "bino") and 0 or lv.error.strike
    if kind == "alien" then sigma = lv.error.strike * 0.5 end
    local ex, ez = normal(T) * sigma, normal(T) * sigma
    if switch("exact") then ex, ez = 0, 0 end
    local live = plan.target.slot and wormPos(plan.target.slot) or plan.target.pos
    local p = {x = (live or c.point).x + ex, y = (live or c.point).y, z = (live or c.point).z + ez}
    local args = {x = p.x, y = p.y, z = p.z, commit = true, ytol = 0}
    if (kind == "air" or kind == "super" or kind == "fat") and lv.search.strikeDirection then
      args.dir = {x = math.sin(c.yaw), z = math.cos(c.yaw)}
    end
    if kind == "super" then args.bombs = c.bombs or 3 end
    local rec = {kind = kind, turn = T.index, team = T.team, level = T.level, item = plan.item, slot = plan.target.slot, plan = pt(c.point),
      aimPt = p, aim = pt(p), yaw = c.yaw, dir = args.dir ~= nil, err = string.format("%.1f,%.1f", ex, ez), t0 = ms(),
      pred = {}}
    for _, i in ipairs(c.impacts or {}) do rec.pred[#rec.pred + 1] = pt(i) end
    local before, hp = handlesNow(), healths()
    carves = {}
    rec.near = {}
    for slot, h in pairs(hp) do
      local d = horiz(h, p)
      if d < (kind == "alien" and 900 or 260) then rec.near[#rec.near + 1] = string.format("%d:%.0f:%.0f:%.0f", slot, d, h.y - p.y, h.h) end
    end
    local ok, why, e = call(T, string.format("target %s %.0f,%.0f", kind, p.x, p.z), "target", args)
    if e then rec.sent = {x = e.x, y = e.y, z = e.z, err = e.err, ticks = e.ticks, why = e.why} end
    if not ok then
      rec.how = "refused:" .. tostring(why)
      emit(rec)
      return nil, why
    end
    local seen = follow(T, before, kind == "alien" and 9000 or 12000, kind == "alien" and 1500 or 800)
    EXEC.sleep(1500)
    rec.how = "done"
    rec.carves, carves = carves, nil
    pendingHp = {hp = hp, kind = kind, turn = T.index, team = T.team}
    strikeLog(T, plan, rec, seen)
    return true
  end

  function HOMING.exec(T, plan)
    local W = PHYS.weapon(plan.item)
    if not W then return nil, "no-weapon" end
    local c, lv = plan.option, T.lv
    local err = SKILL.miss(lv, W, T.hand)
    if switch("exact") then err.yaw, err.pitch = 0, 0 end
    local yaw, pitch = c.yaw + err.yaw, clamp(c.pitch + err.pitch, W.aimMin or -1.57, W.aimMax or 1.57)
    local live = plan.target.slot and wormPos(plan.target.slot) or plan.target.pos
    local ok, why = EXEC.call(T, string.format("aim %.4f %.4f", yaw, pitch), "aim", {yaw = yaw, pitch = pitch, tol = 0.001})
    if not ok then return nil, why end
    local rec = {kind = "homing", turn = T.index, team = T.team, level = T.level, item = plan.item, slot = plan.target.slot, lock = pt(live),
      yaw = yaw, pitch = pitch, plan = pt(c.at), prob = c.prob, pms = c.t, from = pt(EXEC.me(T).pos), t0 = ms()}
    local before, hp = handlesNow(), healths()
    carves = {}
    local ok2, why2, e = call(T, "target homing", "target", {x = live.x, y = live.y, z = live.z, commit = true})
    if e then rec.sent = {x = e.x, y = e.y, z = e.z, err = e.err, why = e.why} end
    if not ok2 then
      rec.how = "refused:" .. tostring(why2)
      emit(rec)
      return nil, why2
    end
    local seen = follow(T, before, 14000, 1000)
    EXEC.sleep(1000)
    rec.how = "done"
    rec.carves, carves = carves, nil
    pendingHp = {hp = hp, kind = "homing", turn = T.index, team = T.team}
    rec.flights = {}
    for _, s in ipairs(seen) do
      rec.flights[#rec.flights + 1] = {kind = s.kind, label = s.label, first = s.first, vel = s.vel, last = s.last, t = s.t, path = s.path ~= "" and s.path:sub(-2500) or nil}
      if s.last and s.kind == "flyer" then rec.end_ = pt(s.last) rec.dist = PHYS.dist(s.last, live) end
    end
    emit(rec)
    return true
  end

  function GIRDER.exec(T, plan)
    local c = plan.option
    local rec = {kind = "girder", turn = T.index, team = T.team, level = T.level, item = plan.item, use = c.kind, plan = pt(c.at), t0 = ms(),
      from = pt(EXEC.me(T).pos)}
    local ok, why, e
    rec.tries = 0
    for _, up in ipairs{0, 12, 24} do    -- the kit stays up after an overlap: the same place a little higher
      rec.tries = rec.tries + 1
      local at = {x = c.at.x, y = c.at.y + up, z = c.at.z}
      ok, why, e = call(T, string.format("girder %.0f,%.0f,%.0f", at.x, at.y, at.z), "girder", {pos = at})
      rec.asked = pt(at)
      if ok or why ~= "overlap" then break end
    end
    if e then rec.sent = {x = e.x, y = e.y, z = e.z, err = e.err, why = e.why, steps = e.steps, snapped = e.angleSnapped} end
    rec.how = ok and "placed" or ("refused:" .. tostring(why))
    emit(rec)
    if not ok then return nil, why end
    EXEC.sleep(300)
    return true
  end

  function SNIPER.exec(T, plan)
    local W = PHYS.weapon(plan.item)
    if not W then return nil, "no-weapon" end
    local c, lv = plan.option, T.lv
    local err = SKILL.miss(lv, W, T.hand)
    if switch("exact") then err.yaw, err.pitch = 0, 0 end
    local me = EXEC.me(T)
    local from = {x = me.pos.x, y = me.pos.y + K.eye, z = me.pos.z}
    local live = plan.target.slot and wormPos(plan.target.slot) or plan.target.pos
    local d = PHYS.dist(from, live)
    local dir = PHYS.dir(c.yaw + err.yaw, c.pitch + err.pitch)
    local p = {x = from.x + dir.x * d, y = from.y + dir.y * d, z = from.z + dir.z * d}
    local rec = {kind = "sniper", turn = T.index, team = T.team, level = T.level, item = plan.item, slot = plan.target.slot, aim = pt(p),
      at = pt(live), err = string.format("%.4f,%.4f", err.yaw, err.pitch), t0 = ms()}
    local hp = healths()
    local ok, why, e = call(T, string.format("scope %.0f,%.0f,%.0f", p.x, p.y, p.z), "target", {x = p.x, y = p.y, z = p.z, commit = true})
    if e then rec.sent = {err = e.err, why = e.why, x = e.x, y = e.y, z = e.z} end
    rec.how = ok and "done" or ("refused:" .. tostring(why))
    if ok then
      EXEC.sleep(1200)
      pendingHp = {hp = hp, kind = rec.kind, turn = T.index, team = T.team}
    end
    emit(rec)
    if not ok then return nil, why end
    return true
  end
end
