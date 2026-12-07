-- BLAST: what an explosion does: damage (0x5ae4f0), and the push, flown to where the worm lands, slides or drowns.
do
  local K = PHYS.K

  function BLAST.damage(W, d)
    local R = W.damageRadius
    d = math.max(0, d - K.wormBlast)
    if d >= R then return 0 end
    local x = math.min(R, (R - d) * K.falloff) / R * W.damage
    if x <= 0 then return 0 end
    return x < 1 and 1 or math.floor(x)
  end

  -- The push on a worm at pos: unit direction and speed (units per ms), or nil outside the radius.
  function BLAST.push(W, epi, pos)
    local R = W.impulseRadius
    local u, d = PHYS.norm(pos.x - epi.x, pos.y - epi.y - (W.impulseOffset or 0), pos.z - epi.z)
    if R <= 0 or d >= R then return nil end
    return u, (R - d) * W.impulse * K.falloff / R
  end

  -- A worm's sweep after a blast: the land within the crater ({x, y, z, r}) is gone, so inside it only its wall stops one.
  local function sweep(world, p, v, a, crater)
    if not crater then return world.sweep(p, v, a) end
    local rr, t = crater.r * crater.r, 0
    local q = p
    local cx, cy, cz = p.x - crater.x, p.y - crater.y, p.z - crater.z
    local vx, vy, vz, ax, ay, az = v.x, v.y, v.z, a.x / 2, a.y / 2, a.z / 2
    while t < 4000 do
      local x, y, z = cx + (vx + ax * t) * t, cy + (vy + ay * t) * t, cz + (vz + az * t) * t
      if x * x + y * y + z * z >= rr then break end
      t = t + 20
    end
    if t == 0 then return world.sweep(p, v, a) end
    q = PHYS.at(p, v, a, t)
    local w = {x = v.x + a.x * t, y = v.y + a.y * t, z = v.z + a.z * t}
    local u = PHYS.norm(w.x, w.y, w.z)
    local inside = world.ray(q.x, q.y, q.z, q.x + u.x, q.y + u.y, q.z + u.z)
    if inside and inside <= 0 then return {t = t, x = q.x, y = q.y, z = q.z, wall = true} end
    local hit = world.sweep(q, w, a)
    return hit and {t = hit.t + t, x = hit.x, y = hit.y, z = hit.z} or nil
  end

  -- One flight of a worm from pos at velocity v. Returns {drowned, pos, fall (damage)}. Walls throw it back, shallow or
  -- fast landings slide.
  function BLAST.flight(world, pos, v, opt)
    local a = {x = 0, y = world.wormGravity, z = 0}
    local p, fall = pos, 0
    local sea = world.water - K.drown
    for leg = 1, 6 do
      -- the worm stands on the land: lift the first leg's start so the sweep does not start inside it
      local start = leg == 1 and {x = p.x, y = p.y + 0.5, z = p.z} or p
      local hit = (leg == 1 and opt and opt.first) or sweep(world, start, v, a, opt and opt.crater)
      if not hit or hit.y < sea then return {drowned = true, pos = p, fall = fall} end
      local vh = {x = v.x, y = v.y + a.y * hit.t, z = v.z}
      p = {x = hit.x, y = hit.y, z = hit.z}
      if hit.wall then   -- the crater's own side: it stays there, or rolls to the bottom
        return {pos = p, fall = fall}
      end
      local n = PHYS.normal(world, p, vh)
      local vn = vh.x * n.x + vh.y * n.y + vh.z * n.z
      if n.y < 0.2 then
        v = {x = vh.x - 1.3 * vn * n.x, y = vh.y - 1.3 * vn * n.y, z = vh.z - 1.3 * vn * n.z}
        if v.x * v.x + v.y * v.y + v.z * v.z < 1e-4 then v = {x = n.x * 0.01, y = 0, z = n.z * 0.01} end
        p = {x = p.x + n.x * 0.5, y = p.y + n.y * 0.5, z = p.z + n.z * 0.5}
      else
        if vn < -K.fallSpeed then fall = fall + math.floor((-K.fallSpeed - vn) * world.fallRatio) + 1 end
        v = {x = vh.x - vn * n.x, y = vh.y - vn * n.y, z = vh.z - vn * n.z}
        local tt = v.x * v.x + v.y * v.y + v.z * v.z
        if tt < vn * vn then
          v = {x = v.x * 0.7071, y = v.y * 0.7071, z = v.z * 0.7071}
          tt = tt / 2
        end
        if n.y > 0.6 and tt < K.slideFrom * K.slideFrom then return {pos = p, fall = fall} end
        local how
        p, v, how = BLAST.slide(world, p, v, n)
        if how == "drowned" then return {drowned = true, pos = p, fall = fall} end
        if how == "stopped" then return {pos = p, fall = fall} end
      end
    end
    return {pos = p, fall = fall}
  end

  -- Slides along the land in 40 ms steps. Returns pos, velocity, "stopped" | "fell" | "drowned".
  function BLAST.slide(world, p, v, n)
    local DT = 40
    local vx, vz, vy = v.x, v.z, v.y
    for _ = 1, K.slide do
      for _ = 1, DT // 20 do
        vx = (vx - 20 * world.wormGravity * n.y * n.x) * 0.95
        vz = (vz - 20 * world.wormGravity * n.y * n.z) * 0.95
      end
      vy = -(vx * n.x + vz * n.z) / math.max(0.2, n.y)
      local s2 = vx * vx + vy * vy + vz * vz
      if n.y > 0.6 and s2 < 0.0036 then return p, v, "stopped" end
      local q = {x = p.x + vx * DT, y = p.y + vy * DT, z = p.z + vz * DT}
      if world.ray(p.x, p.y + 6, p.z, q.x, q.y + 6, q.z) then return p, v, "stopped" end   -- a wall or a step
      local t, nx, ny, nz = world.ray(q.x, q.y + 6, q.z, q.x, q.y - 8, q.z)
      if not t or t <= 0 then
        if not t then return q, {x = vx, y = vy, z = vz}, "fell" end
        return p, v, "stopped"
      end
      p = {x = q.x, y = q.y + 6 - 14 * t, z = q.z}
      n = {x = nx, y = ny, z = nz}
      if p.y < world.water - K.drown then return p, v, "drowned" end
    end
    return p, v, "stopped"
  end

  -- The outcome of a push: {drown = probability, fall = expected damage, pos = the undisturbed landing}. The engine tries
  -- up to four random variations of the push and takes the first that comes down on land; when none does it keeps the
  -- exact push. n variations (default 12) are flown; crater: the hole the blast leaves.
  function BLAST.knock(world, pos, u, mag, n, exact, crater)
    local a = {x = 0, y = world.wormGravity, z = 0}
    local function vel(d, m) return {x = d.x * m, y = d.y * m, z = d.z * m} end
    local start = {x = pos.x, y = pos.y + 0.5, z = pos.z}
    local base = BLAST.flight(world, pos, vel(u, mag), {crater = crater})
    if exact then return {drown = base.drowned and 1 or 0, fall = base.fall, pos = base.pos} end
    n = n or 12
    local miss, wet, fall = 0, 0, 0
    for i = 1, n do
      local d = PHYS.norm(u.x + (PHYS.halton(i, 2) * 2 - 1) * K.perturb, u.y, u.z + (PHYS.halton(i, 3) * 2 - 1) * K.perturb)
      local v = vel(d, mag * (1 + (PHYS.halton(i, 5) * 2 - 1) * K.perturb))
      local hit = sweep(world, start, v, a, crater)
      if not hit or hit.y < world.water - K.drown then
        miss = miss + 1
      else
        local f = BLAST.flight(world, pos, v, {first = hit, crater = crater})
        if f.drowned then wet = wet + 1 end
        fall = fall + f.fall
      end
    end
    local none = (miss / n) ^ K.tries
    local landed = n - miss
    local drown = none * (base.drowned and 1 or 0) + (landed > 0 and (1 - none) * wet / landed or 0)
    return {drown = drown, fall = landed > 0 and fall / landed or 0, pos = base.pos, miss = miss / n}
  end

  -- The same roughly, from a sweep or two: whether the push ends in the sea, or so near it that the worm may slide in.
  function BLAST.glance(world, pos, u, mag, crater)
    if mag < 0.08 then return {drown = 0, fall = 0} end
    local hit = sweep(world, {x = pos.x, y = pos.y + 0.5, z = pos.z}, {x = u.x * mag, y = u.y * mag, z = u.z * mag},
      {x = 0, y = world.wormGravity, z = 0}, crater)
    local sea = world.water - K.drown
    if not hit or hit.y < sea then return {drown = 0.7, fall = 0} end
    local vy = -(u.y * mag + world.wormGravity * hit.t)
    local fall = vy > K.fallSpeed and math.floor((vy - K.fallSpeed) * world.fallRatio) + 1 or 0
    local x, z = hit.x + u.x * mag * 150, hit.z + u.z * mag * 150
    local shore = mag > 0.15 and not hit.wall and not world.ray(x, hit.y + 20, z, x, sea, z)
    return {drown = shore and 0.35 or 0, fall = fall}
  end

  -- The effect on every worm of W going off at epi: rows {slot, damage, drown, fall, poison}. knocks = variations per
  -- pushed worm (0: no flights, damage only; "glance": BLAST.glance).
  function BLAST.at(world, W, epi, knocks)
    local out = {}
    local crater = (W.land or 0) > 0 and {x = epi.x, y = epi.y, z = epi.z, r = W.land} or nil
    local reach = math.max(W.damageRadius + K.wormBlast, W.impulseRadius + math.abs(W.impulseOffset or 0), W.poison and K.cloudRadius or 0)
    for _, w in ipairs(world.worms) do
      local dx, dz = w.pos.x - epi.x, w.pos.z - epi.z
      if dx > reach or dx < -reach or dz > reach or dz < -reach then goto next end
      local dmg = BLAST.damage(W, PHYS.dist(epi, w.pos))
      local row = {slot = w.slot, damage = dmg, drown = 0, fall = 0}
      local u, mag = BLAST.push(W, epi, w.pos)
      if u then
        row.push = {x = u.x * mag, y = u.y * mag, z = u.z * mag}
        if knocks ~= 0 then
          local k = knocks == "glance" and BLAST.glance(world, w.pos, u, mag, crater) or BLAST.knock(world, w.pos, u, mag, knocks, false, crater)
          row.drown, row.fall, row.lands = k.drown, k.fall, k.pos
        end
      end
      if W.poison and PHYS.dist(epi, w.pos) < K.cloudRadius then row.poison = K.poison end
      if dmg > 0 or u or row.poison then out[#out + 1] = row end
      ::next::
    end
    return out
  end
end
