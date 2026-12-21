-- PHYS: the engine's physics constants, one world snapshot per decision, and weapon descriptors read from the live
-- containers. Units: world units, milliseconds. Addresses are in WormsMayhem.exe #1077. Evidence and fits: docs/physics-lab.md.
do
  PHYS.K = {
    eye = 15,              -- Worm.EyeLevelOffset: launches and gun rays start this far over the worm
    chargeMs = 1500,       -- Tweaks.MaxPowerUpTime
    slice = 110,           -- how much a search does in one frame (PHYS.queries)
    step = 20,             -- sim tick
    seaBelow = 5,          -- a payload sinks at Water.Level - 5
    slide = 60,            -- steps of 40 ms a landed worm's slide is followed for
    slideFrom = 0.2,       -- a worm landing slower than this along the land stops where it is
    drown = 7,             -- a worm drowns at Water.Level - 7 (observed: alive at -6.9, drowned at -7.2)
    minBounce = 0.03,      -- Bounce.MinSpeed: a payload slower than this after a bounce rests (0x57ef80)
    wormBlast = 10,        -- an explosion reaches a worm this much farther (0x5ae4f0)
    falloff = 1.2,         -- damage = min(R, (R - d) * 1.2) / R * magnitude
    wormHit = 10,          -- a worm's collider: a sphere of this radius, wormUp over its position (fitted to bounces off worms)
    wormUp = 7.2,
    perturb = 0.15,        -- knockback: the spread of each random try, and of its strength
    tries = 4,
    fallSpeed = 0.3,       -- a landing faster than this along the normal hurts
    gunPush = 2,           -- a bullet's impulse comes from this far in front of the worm
    meleeSweep = 10,
    poison = 10,           -- per turn
    cloudRadius = 50,
  }
  local K = PHYS.K

  function PHYS.v(x, y, z) return {x = x, y = y, z = z} end
  function PHYS.dist(a, b)
    local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(x * x + y * y + z * z)
  end
  function PHYS.dir(yaw, pitch)
    local c = math.cos(pitch)
    return {x = c * math.sin(yaw), y = math.sin(pitch), z = c * math.cos(yaw)}
  end
  function PHYS.norm(x, y, z)
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-9 then return {x = 0, y = 1, z = 0}, 0 end
    return {x = x / l, y = y / l, z = z / l}, l
  end
  function PHYS.at(p, v, a, t)
    local h = t * t / 2
    return {x = p.x + v.x * t + a.x * h, y = p.y + v.y * t + a.y * h, z = p.z + v.z * t + a.z * h}
  end
  -- The i-th point of a fixed low-discrepancy sequence in 0..1 (base 2, 3, 5): the solver's only "randomness", so a plan
  -- depends on nothing but the snapshot.
  function PHYS.halton(i, base)
    local f, r = 1, 0
    while i > 0 do
      f = f / base
      r = r + f * (i % base)
      i = i // base
    end
    return r
  end

  -- The game style's Assisted Shot: the engine bends every human-flagged team's launch (a Mentat team's too) toward enemies,
  -- trying +-angle in steps of angle / n (0x583d40; the values are the AssistedShot.* containers').
  PHYS.ASSIST = {["AssistedShot.Beginner"] = {angle = 0.06, n = 2}, ["AssistedShot.Intermediate"] = {angle = 0.04, n = 1},
    ["AssistedShot.Pro"] = {angle = 0.015, n = 1}}
  function PHYS.assist()
    local R = wum.rules
    local ok, doc = pcall(function() return R and R.match and R.resolve and R.match() and R.resolve((R.match())) end)
    local level = ok and doc and doc.scheme and doc.scheme.AssistedShotLevel
    return PHYS.ASSIST[level] or PHYS.ASSIST["AssistedShot.Intermediate"]   -- the Standard style's
  end

  -- A world: the numbers of one decision plus the land queries. Both queries wait a frame (yield "budget") when the
  -- frame's shared budget is used up and the caller runs in a coroutine; `work` counts them, the planner's work units.
  function PHYS.world()
    local G = wum.game
    local m = G.match()
    if not m then return nil, "not in a match" end
    local wind = m.wind or {speed = 0, dir = 0}
    local w = {water = m.waterLevel or 0, gravity = (G.var("Gravity") or -0.00025) * (G.var("Low.Gravity.Multiplier") or 1),
      slow = (G.var("Gravity.Slow") or -0.00015) * (G.var("Low.Gravity.Multiplier") or 1),
      fallRatio = G.var("Worm.FallDamageRatio") or 100,
      wind = {x = wind.speed * math.cos(wind.dir), z = wind.speed * math.sin(wind.dir)}, worms = {}}
    w.wormGravity = w.gravity
    w.assist = PHYS.assist()
    local side = {}
    for _, t in ipairs(G.teams() or {}) do side[t.slot] = t.alliance end
    w.mines, w.drums = {}, {}
    for _, e in ipairs(G.entities and G.entities({"mine", "barrel"}) or {}) do
      local l = e.kind == "mine" and w.mines or w.drums
      if e.pos then l[#l + 1] = PHYS.v(e.pos.x, e.pos.y, e.pos.z) end
    end
    for _, r in ipairs(G.worms() or {}) do
      if r.alive then
        w.worms[#w.worms + 1] = {slot = r.slot, team = r.team, side = side[r.team] or r.team, health = r.health, pos = PHYS.v(r.pos.x, r.pos.y, r.pos.z),
          yaw = r.yaw, aim = r.aim,
          poisoned = r.poisoned, anchored = r.anchored, walk = r.moveScale and r.moveScale.walk}
      end
    end
    return PHYS.queries(w, G.sweep, G.landRay)
  end

  -- What a query raises when the search's work budget is spent. A search catches it; what it has found so far stands.
  PHYS.SPENT = {spent = true}

  -- Adds the land queries to a world: w.sweep and w.ray, over the raw functions (wum.game's, or a test's).
  --   w.work    queries done so far, plus what w.did counts (a candidate)
  --   w.limit   the work budget: at this much work a query raises PHYS.SPENT instead of running
  --   w.halt    nil, or a function: when it returns true a query raises PHYS.SPENT too (the plan's think-time deadline)
  --   w.cut     nil, or a function: while it returns true a pause raises PHYS.SPENT (the ways to a place are worked out in time)
  --   w.slice   how much load a frame takes: a query is 1, and w.pause(n) adds n for other work. At a full slice the search
  --             gives up the frame (yield "slice"), well inside a call's instruction budget. Nothing is decided by it.
  function PHYS.queries(w, sweep, ray)
    w.work, w.load, w.slice = w.work or 0, 0, w.slice or K.slice
    function w.pause(n)
      if w.cut and w.cut() then error(PHYS.SPENT, 0) end
      w.load = w.load + n
      if w.load >= w.slice and coroutine.isyieldable() then
        w.load = 0
        coroutine.yield("slice")
      end
    end
    local function enter()
      if (w.limit and w.work >= w.limit) or (w.halt and w.halt()) then error(PHYS.SPENT, 0) end
      w.work = w.work + 1
      w.pause(0.5 + #w.worms / 32)      -- most of what goes with a query is looking at every worm
    end
    local function wait(why)
      if why ~= "budget" then error("land query: " .. tostring(why), 0) end
      if not coroutine.isyieldable() then error("land query: budget", 0) end
      w.load = 0
      coroutine.yield("budget")
    end
    function w.did(n) w.work = w.work + n end
    function w.sweep(p, v, a, maxMs)
      enter()
      while true do
        local hit, why = sweep(p, v, a, maxMs)
        if hit or not why then return hit end
        wait(why)
      end
    end
    function w.ray(x0, y0, z0, x1, y1, z1)
      enter()
      while true do
        local t, nx, ny, nz = ray(x0, y0, z0, x1, y1, z1)
        if type(t) == "number" then return t, nx, ny, nz end
        if not nx then return nil end
        wait(nx)
      end
    end
    return w
  end

  function PHYS.worm(world, slot)
    for _, r in ipairs(world.worms) do if r.slot == slot then return r end end
  end

  -- The outward land normal at p, met along direction d: the engine's own (landRay returns it), else the plane through
  -- three rays around p.
  function PHYS.normal(world, p, d)
    local u = PHYS.norm(d.x, d.y, d.z)
    local r = 1.5
    local t, nx, ny, nz = world.ray(p.x - u.x * r, p.y - u.y * r, p.z - u.z * r, p.x + u.x * r, p.y + u.y * r, p.z + u.z * r)
    if t and nx and nx * u.x + ny * u.y + nz * u.z < 0 then return {x = nx, y = ny, z = nz} end
    -- two axes across d
    local ax = math.abs(u.y) < 0.9 and PHYS.norm(-u.z, 0, u.x) or {x = 1, y = 0, z = 0}
    local bx = PHYS.norm(u.y * ax.z - u.z * ax.y, u.z * ax.x - u.x * ax.z, u.x * ax.y - u.y * ax.x)
    local q = {}
    for i = 0, 2 do
      local c, s = 2 * math.cos(i * 2.0944), 2 * math.sin(i * 2.0944)
      local ox, oy, oz = p.x + ax.x * c + bx.x * s, p.y + ax.y * c + bx.y * s, p.z + ax.z * c + bx.z * s
      local h = world.ray(ox - u.x * 8, oy - u.y * 8, oz - u.z * 8, ox + u.x * 8, oy + u.y * 8, oz + u.z * 8)
      if not h then return {x = 0, y = 1, z = 0} end
      local k = 16 * h - 8
      q[i + 1] = {x = ox + u.x * k, y = oy + u.y * k, z = oz + u.z * k}
    end
    local ux, uy, uz = q[2].x - q[1].x, q[2].y - q[1].y, q[2].z - q[1].z
    local vx, vy, vz = q[3].x - q[1].x, q[3].y - q[1].y, q[3].z - q[1].z
    local n = PHYS.norm(uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx)
    if n.x * u.x + n.y * u.y + n.z * u.z > 0 then n = {x = -n.x, y = -n.y, z = -n.z} end
    return n
  end

  local GUNS_DEG = math.pi / 180

  -- The descriptor of a weapon container. get(field) reads a field (wum.game.weapon(name):get); hint is the plugin's
  -- spice.json ai.weapons entry, if any. bomb(name) returns the getter of a bomblet's container.
  function PHYS.describe(name, get, hint, bomb)
    local function num(f, d)
      local x = get(f)
      return type(x) == "number" and x or d or 0
    end
    local function flag(f)
      local x = get(f)
      return x == true or (type(x) == "number" and x ~= 0)
    end
    local W = {name = name, damage = num("WormDamageMagnitude"), damageRadius = num("WormDamageRadius"),
      impulse = num("ImpulseMagnitude"), impulseRadius = num("ImpulseRadius"), yOff = num("LogicalLaunchYOffset")}
    W.aimed = flag("IsAimedWeapon")
    if get("AccuracyMeter") ~= nil then
      W.class, W.radius = "melee", num("Radius")
      -- MeleeType is an enum the read API does not give: 2 the worm itself is the weapon, 1 aimed, 3 pushes, 4 nails
      W.melee = flag("WormIsWeapon") and 2 or W.aimed and 1 or W.impulse > 0 and 3 or 4
      W.aimMin, W.aimMax = num("MinAimAngle") * GUNS_DEG, num("MaxAimAngle") * GUNS_DEG
      return W
    elseif get("NumberOfBullets") ~= nil then
      W.class, W.radius, W.shots = "gun", num("BulletRadius"), num("NumberOfBullets", 1)
      W.range = num("Range", 9999)
      W.aimMin, W.aimMax = num("MinAimAngle") * GUNS_DEG, num("MaxAimAngle") * GUNS_DEG
      return W
    elseif get("MaxWeaponRange") ~= nil then
      W.class, W.zOff, W.rangeMin, W.rangeMax = "sentry", num("LogicalLaunchZOffset"), num("MinWeaponRange"), num("MaxWeaponRange")
      W.shotDamage = num("ShotWormDamageMagnitude")
      return W
    elseif get("BasePower") == nil then
      W.class = "other"
      return W
    end
    W.class = "payload"
    W.radius = num("Radius")
    W.land = num("LandDamageRadius")
    W.impulseOffset = num("ImpulseOffset")
    W.basePower, W.maxPower, W.powered = num("BasePower"), num("MaxPower"), flag("IsPoweredWeapon")
    W.low, W.windy, W.falls = flag("IsLowGravity"), flag("IsAffectedByWind"), flag("IsAffectedByGravity")
    W.zOff = num("LogicalLaunchZOffset")
    W.aimMin, W.aimMax = num("MinAimAngle", -1.57), num("MaxAimAngle", 1.57)
    W.onLand, W.onWorm = flag("DetonatesOnLandImpact"), flag("DetonatesOnWormImpact")
    W.onExpiry, W.atRest = flag("DetonatesOnExpiry"), flag("DetonatesAtRest")
    W.impactDamage = num("WormImpactDamage")
    W.life, W.rest = num("LifeTime", -1), num("PreDetonationTime")
    W.adjustableFuse = flag("HasAdjustableFuse")
    W.adjustableBounce, W.adjustableHerd = flag("HasAdjustableBounce"), flag("HasAdjustableHerd")
    W.tangential, W.parallel = num("TangentialMinBounceDamping"), num("ParallelMinBounceDamping")   -- the high bounce has no input
    W.arming, W.courtesy = num("ArmingRadius"), num("ArmingCourtesyTime")
    W.skims, W.skimSpeed, W.skimAngle = flag("SkimsOnWater"), num("MinSpeedForSkim"), num("MaxAngleForSkim")
    local sd = get("SkimDamping")
    W.skimDamping = type(sd) == "table" and sd.x and sd or {x = 0.5, y = -0.5, z = 0.5}
    local n, bn = num("NumBomblets"), get("BombletWeaponName")
    if n > 0 and type(bn) == "string" and bn ~= "" and bomb then
      local bg = bomb(bn)
      if bg then
        W.bomblets = {n = n, cone = num("BombletMaxConeAngle"), min = num("BombletMinSpeed"), max = num("BombletMaxSpeed"),
          weapon = PHYS.describe(bn, bg)}
      end
    end
    W.poison = (hint and hint.poison == true) or name == "kWeaponPoisonArrow" or name == "kWeaponGasCanister"
    if hint and type(hint.extraBursts) == "table" then
      W.bursts = {}
      for i, b in ipairs(hint.extraBursts) do W.bursts[i] = {x = b[1], y = b[2], z = b[3]} end
    end
    if hint and hint.fuse == "impact" then W.onLand, W.onWorm = true, true end
    return W
  end

  -- base: the container a clone was made from. A field the clone does not give is read from it, so a clone of the bat (the Grave
  -- Spade) is a melee weapon even where its own container does not list the accuracy meter (gt-offline-bench O5/O8: no clone and
  -- no melee item was ever a candidate).
  function PHYS.weapon(name, hint, base)
    local function getter(n)
      local h = wum.game.weapon(n)
      return h and function(f)
        local x = h:get(f)
        return x
      end
    end
    local g = getter(name)
    if not g then return nil, "unknown weapon" end
    local b = base and base ~= name and getter(base)
    if b then
      local own = g
      g = function(f)
        local x = own(f)
        if x == nil then return b(f) end
        return x
      end
    end
    return PHYS.describe(name, g, hint, getter)
  end
end
