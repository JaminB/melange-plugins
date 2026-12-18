-- CHAIN: a payload's whole flight: land sweeps, bounces, worm contacts, the sea, the fuse.
do
  local K = PHYS.K
  local MAX_BOUNCES = 60

  -- The first worm the arc comes within `reach` of before tEnd: slot row, time.
  local function wormOnArc(world, p, v, a, tEnd, reach, skip, skipMs)
    local bestT, best
    local n = 0
    -- the arc's box: its ends, and its turning point in height (wind bends x and z little; the margin covers it)
    local e = PHYS.at(p, v, a, tEnd)
    local m = PHYS.at(p, v, a, tEnd / 2)
    local x0, x1 = math.min(p.x, e.x, m.x) - reach - 10, math.max(p.x, e.x, m.x) + reach + 10
    local z0, z1 = math.min(p.z, e.z, m.z) - reach - 10, math.max(p.z, e.z, m.z) + reach + 10
    local top = a.y < 0 and v.y > 0 and p.y + v.y * math.min(tEnd, -v.y / a.y) or math.max(p.y, e.y)
    local y0, y1 = math.min(p.y, e.y) - reach - K.wormUp, top + reach
    for _, w in ipairs(world.worms) do
      local t, step = 0, 0
      local q = w.pos
      if w.slot == skip then t = skipMs or tEnd + 1 end
      if q.x < x0 or q.x > x1 or q.z < z0 or q.z > z1 or q.y < y0 or q.y > y1 then t = tEnd + 1 end
      while t <= (bestT or tEnd) do
        local h = t * t / 2
        local dx, dy, dz = p.x + v.x * t + a.x * h - w.pos.x, p.y + v.y * t + a.y * h - w.pos.y - K.wormUp, p.z + v.z * t + a.z * h - w.pos.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        if d <= reach then
          bestT, best = t, w
          break
        end
        -- nothing within d - reach of here: skip ahead by the time the payload needs for that, at its fastest
        local vx, vy, vz = v.x + a.x * t, v.y + a.y * t, v.z + a.z * t
        local s = math.sqrt(vx * vx + vy * vy + vz * vz) + 0.1
        step = math.max(5, (d - reach) / s)
        t = t + step
        n = n + 1
      end
    end
    if n > 20 and world.pause then world.pause(n / 20) end
    return best, bestT
  end

  function CHAIN.reflect(W, v, n)
    local vn = v.x * n.x + v.y * n.y + v.z * n.z
    local T, P = W.tangential, W.parallel
    local r
    if T == 0 and P == 0 then return {x = 0, y = 0, z = 0} end
    if vn > 0 then   -- already leaving (a corner): thrown straight out
      local s = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) * P
      r = {x = n.x * s, y = n.y * s, z = n.z * s}
    else r = {x = T * (v.x - n.x * vn) - P * n.x * vn, y = T * (v.y - n.y * vn) - P * n.y * vn, z = T * (v.z - n.z * vn) - P * n.z * vn} end
    if r.x * r.x + r.y * r.y + r.z * r.z < K.minBounce * K.minBounce then return {x = 0, y = 0, z = 0} end
    return r
  end

  -- Assisted Shot (0x583d40): the velocity the engine really launches with. Every direction of a small grid round the aim
  -- is scored by the worms within 100 of its first event (land, sea or fuse): enemies for, allies against, weighted by
  -- health, plus mines behind a worm and oil drums; the best above 0 wins, else the aim stays. fuse in ms or nil.
  function CHAIN.assist(world, W, p, v, side, fuse)
    local A = world.assist
    if not A or not W.powered then return v end
    local a = BALL.accel(world, W)
    local life = W.onExpiry and (fuse or W.life > 0 and W.life) or nil
    local floor = world.water + (W.radius or 0)
    local function event(q)
      local sea = BALL.fallTime(p, q, a, world.water - K.seaBelow)
      local hit = world.sweep(p, q, a, life and math.max(1, math.min(life, sea or life)) or nil)
      local wet = BALL.fallTime(p, q, a, floor)
      local t = hit and hit.t or math.huge
      if wet and wet < t then t, hit = wet, nil end
      if life and life < t then t, hit = life, nil end
      if hit then return hit end
      if t == math.huge then return p end
      return PHYS.at(p, q, a, t)
    end
    local base = event(v)
    local reach = 130 + 0.2 * PHYS.dist(base, p) + 0.1 * math.abs(base.y - p.y)
    local near = {}
    local enemy = false
    for _, w in ipairs(world.worms) do
      if w.slot < 16 and PHYS.dist(w.pos, base) < reach then
        near[#near + 1] = w
        enemy = enemy or w.side ~= side
      end
    end
    local drums = {}
    for _, d in ipairs(world.drums or {}) do if PHYS.dist(d, base) < reach then drums[#drums + 1] = d end end
    if not enemy and #drums == 0 then return v end
    local function score(e)
      local s, extra = 0, 0
      for _, w in ipairs(near) do
        local d = PHYS.dist(e, w.pos)
        if d < 100 then
          local sign = w.side ~= side and 1 or -1
          s = s + sign * (100 - d) * w.health * 1e-4
          local u = PHYS.norm(w.pos.x - e.x, w.pos.y - e.y, w.pos.z - e.z)
          for _, m in ipairs(world.mines or {}) do
            local x, dm = PHYS.norm(m.x - w.pos.x, m.y - w.pos.y, m.z - w.pos.z)
            if dm < 200 and x.x * u.x + x.y * u.y + x.z * u.z >= 0.8 then
              extra = extra + sign * 0.6
              break
            end
          end
        end
      end
      local total, oil = s * 0.6 + extra, 0
      for _, o in ipairs(drums) do
        local d = PHYS.dist(o, e)
        if d < 100 then
          oil = oil + (100 - d) * 0.01
          for _, w in ipairs(near) do
            local dw = PHYS.dist(w.pos, o)
            if dw < 100 then oil = oil + (w.side ~= side and 1 or -1) * (100 - dw) * w.health * 1e-4 end
          end
          total = total + s * 0.6
        end
      end
      return total + oil * 0.2
    end
    local best, bestV = 0, v
    for i = -A.n, A.n do
      local A1 = A.angle * i / A.n
      local ca, sa = math.cos(A1), math.sin(A1)
      for j = -A.n, A.n do
        local B1 = A.angle * j / A.n
        local cb, sb = math.cos(B1), math.sin(B1)
        local q = {x = v.x * ca * cb + v.y * sa - v.z * sb, y = v.y * ca - v.x * sa, z = v.x * sb + v.z * cb}
        local k = score(event(q))
        if k > best then best, bestV = k, q end
      end
    end
    return bestV, best
  end

  -- Flies W from p with velocity v. opt: fuse (ms, overrides LifeTime), shooter (slot not hit at first), from (ms already
  -- flown). Returns {how, t, pos, slot, segs, bounces}: how = "land" | "worm" (it goes off there), "expiry", "rest" (goes
  -- off there after W.rest, at t), "lies" (came to rest and never goes off by itself) or "sea".
  function CHAIN.fly(world, W, p, v, opt)
    opt = opt or {}
    local skip, skipMs = opt.shooter, 500
    local timed = W.onExpiry and (opt.fuse or W.life > 0)
    local life = timed and (opt.fuse or W.life) or 10000
    local a = BALL.accel(world, W)
    local r = {segs = {}, bounces = {}}
    local t = 0
    local function done(how, pos, slot)
      r.how, r.t, r.pos, r.slot = how, t, pos, slot
      return r
    end
    for _ = 1, MAX_BOUNCES do
      local left = life - t
      local sea = BALL.seaTime(world, p, v, a)
      local maxMs = timed and math.min(left, sea or left) or nil
      if maxMs and maxMs < 1 then
        t = life
        return done(sea and sea < left and "sea" or "expiry", p)
      end
      local hit = world.sweep(p, v, a, maxMs and math.min(10000, maxMs))
      local tEnd = hit and hit.t or math.min(left, sea or left)
      local worm, tw
      -- the thrower is inside the contact radius at launch: not a hit until the payload has cleared it
      worm, tw = wormOnArc(world, p, v, a, tEnd, K.wormHit + W.radius, skip, skipMs)
      skip, skipMs = nil, 0
      r.segs[#r.segs + 1] = {t0 = t, p = p, v = v, a = a, t1 = t + (worm and tw or tEnd)}
      if worm and (W.onWorm or not W.onExpiry and not W.atRest) then
        t = t + tw
        return done("worm", PHYS.at(p, v, a, tw), worm.slot)
      end
      if worm then   -- bounces off it
        local vh = {x = v.x + a.x * tw, y = v.y + a.y * tw, z = v.z + a.z * tw}
        t = t + tw
        p = PHYS.at(p, v, a, tw)
        local n = PHYS.norm(p.x - worm.pos.x, p.y - worm.pos.y - K.wormUp, p.z - worm.pos.z)
        v = CHAIN.reflect(W, vh, n)
        r.bounces[#r.bounces + 1] = {t = t, p = p, n = n, v = v, slot = worm.slot}
        if v.x == 0 and v.y == 0 and v.z == 0 then break end
        skip, skipMs = worm.slot, 300
      elseif not hit then
        if sea and sea <= left then
          local vx, vy, vz = v.x + a.x * sea, v.y + a.y * sea, v.z + a.z * sea
          local s = math.sqrt(vx * vx + vy * vy + vz * vz)
          t = t + sea
          p = PHYS.at(p, v, a, sea)
          if W.skims and s >= W.skimSpeed and vy / s > W.skimAngle then
            local k = W.skimDamping
            v = {x = vx * k.x, y = vy * k.y, z = vz * k.z}
            p.y = world.water - K.seaBelow + 0.5
          else
            return done("sea", p)
          end
        else
          t = life
          return done(W.onExpiry and "expiry" or "lies", PHYS.at(p, v, a, left))
        end
      else
        local vh = {x = v.x + a.x * hit.t, y = v.y + a.y * hit.t, z = v.z + a.z * hit.t}
        t = t + hit.t
        p = {x = hit.x, y = hit.y, z = hit.z}
        if W.onLand or not (W.onExpiry or W.atRest) then return done("land", p) end
        if hit.t < 1 and #r.bounces > 0 then break end   -- wedged: the engine counts whole ms and rests a payload at 0 (0x576580)
        local n = PHYS.normal(world, p, vh)
        v = CHAIN.reflect(W, vh, n)
        r.bounces[#r.bounces + 1] = {t = t, p = p, n = n, v = v}
        if v.x == 0 and v.y == 0 and v.z == 0 then break end
      end
    end
    r.restT = t
    if W.atRest then
      t = t + W.rest
      return done("rest", p)
    end
    if W.onExpiry then
      t = life
      return done("expiry", p)
    end
    return done("lies", p)
  end

  -- Where the payload of a finished chain is at time t.
  function CHAIN.posAt(r, t)
    for _, s in ipairs(r.segs) do
      if t <= s.t1 then return PHYS.at(s.p, s.v, s.a, math.max(0, t - s.t0)) end
    end
    return r.pos
  end
  CHAIN.wormOnArc = wormOnArc
end
