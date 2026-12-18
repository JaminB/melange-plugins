-- FLIGHT: the Jetpack and the Parachute (docs/re/hands-flight.md in Melange; plugins/mentat/docs/flight.md).
--
-- The models are the game's own, from re-flight: a jet flight is a thrust schedule that the planner searches in a port of the
-- per-tick model (held-out error 3.3 units), and is played as ONE logic-timed `wum.pilot.sequence`, so the thrust and the lean
-- are on the exact ticks the model assumed. A parachute descent is a free fall, the tick of the opening press, and a straight
-- glide (60 units a second forward, 17.5 down); the press is timed from the live fall.
--
--   FLIGHT.env(world)                         the land and sea the models need: {ground(x, y, z), water, g, wind}
--   FLIGHT.jetFly(s, plan, env, opt)          one jet flight, tick by tick: {x, y, z, t (ticks), fuel, how = "land" | "sea" | "time"}
--   FLIGHT.jetPlan(s, target, env, opt)       the plan {up, fwd, coast, turn} that lands on the target, or nil, why
--   FLIGHT.steps(plan)                        the plan as wum.pilot.sequence steps
--   FLIGHT.chuteFly(s, yaw, openAt, env)      one descent: {x, y, z, t, opened (tick), vy, damage}
--   FLIGHT.chuteOpen(s, yaw, target, env)     the tick (from now) to press at, so the glide ends on the target
--   FLIGHT.jet(T, dest, opt)                  plays a jet flight to dest {x, y, z}: true, info; or nil, why
--   FLIGHT.descend(T, target, opt)            opens the parachute at the right tick of a fall and glides to the target
--   FLIGHT.go(T, stance, untilMs)             EXEC.go for a stance of kind "fly"
--   MENTAT_TEST.exec{flight = {kind = "jet" | "chute" | "lift", seed, dist, min, ...}}   a turn that only flies (EXEC.flightTurn)
do
  local sin, cos, sqrt, atan, floor, ceil, min, max, abs = math.sin, math.cos, math.sqrt, math.atan, math.floor, math.ceil, math.min,
    math.max, math.abs

  local K = {
    tick = 20,                 -- ms of a tick
    thrust = 0.008,            -- units/ms a tick of thrust adds at the water's level (2 x Jetpack.ThrustScale), VERIFIED
    tilt = 0.3,                -- Jetpack.FwdThrustRotation: how far the thrust leans with MoveForward
    turn = 0.0184,             -- rad a tick of MoveLeft / MoveRight turns the worm in the air
    ceil = 2000,               -- Jetpack.MaxAltitude: no thrust at that height over the water
    dragNo = 0.95, dragFwd = 0.999,   -- Jetpack.XZWindResNoThrust and ...Thrust, a tick
    fuelTick = 20,             -- the fuel a tick of thrust burns; a tick needs more than that left
    fuelFull = 7500,           -- Jetpack.Fuel at a pick-up
    sink = 70,                 -- the canopy's sink and the wind's pull are gravity and the wind times this
    glide = 0.06,              -- the canopy's forward speed, units/ms
    auto = -0.2251,            -- the canopy opens by itself below this vertical speed (units/ms)
    hang = 40,                 -- the worm hangs this far under its canopy
    relax = 0.05,              -- the most the canopy's speed changes in a tick
    lookVy = -0.125,           -- the press is first worked out below this fall speed (nearer the apex the canopy lift is not modelled: s43 looks at -0.09 to -0.1 missed by 35 and 142)
    selectLag = 3,            -- ticks of fall between the end of the thrust's apex and the first look of the press (select the canopy)
    pressLag = 3,              -- ticks from the posting of a sequence to its first step: measured, see docs/flight.md
    reserve = 6,               -- ticks of thrust a plan leaves unburnt
    openLift = 8,              -- the worm is this much higher after the canopy opens than the free fall puts it (s22: 5 to 9 units, every descent)
    run = 0,                   -- units aimed short of the target for the landing slide (God, g2/g3: 0 gives 33 of 34 within 20; 4 left 5 to 8 short)
    slide = 7,                 -- units a landing runs on past the model's touch-down, along the flight
    landed = 24,               -- a jet flight is only said to be down this far from the tick its model lands (ticks)
  }
  FLIGHT.K = K

  -- ------------------------------------------------------------ the land
  -- The surface under a point, for a flight that is up in the air. ray: x0, y0, z0, x1, y1, z1 -> t (a share of the segment). raw:
  -- the live land query, not the planner's counted one (the planner's budget is for the shots).
  -- Cached on 6-unit columns, and by 64-unit bands of height (an overhang shows from under it only).
  function FLIGHT.env(world, ray, raw)
    local m = not (world and world.water) and wum.game.match and wum.game.match() or {}
    local water = world and world.water or m.waterLevel or 0
    local g = world and world.gravity or (wum.game.var and wum.game.var("Gravity")) or -0.00025
    local wind = world and world.wind or {x = 0, z = 0}
    local R = ray or ((not raw or not wum.game.landRay) and world and world.ray) or function(x0, y0, z0, x1, y1, z1)
      while true do
        local t, why = wum.game.landRay(x0, y0, z0, x1, y1, z1)
        if type(t) == "number" then return t end
        if not why then return nil end
        if not coroutine.isyieldable() then return nil end
        coroutine.yield("budget")
      end
    end
    local low = water - 80
    local cache = {}
    local function ground(x, y, z)
      local key = ((floor(x / 6) + 2048) * 4096 + floor(z / 6) + 2048) * 128 + floor(y / 64) % 128
      local v = cache[key]
      if v == nil then
        local y0 = y + 25
        local t = y0 > low and R(x, y0, z, x, low, z) or nil
        if t == nil then
          v = false
        elseif t <= 0 then
          -- the start is inside land: a roof above the worm (the surface under the worm is looked for from the worm itself), or
          -- the worm is in the land
          local t2 = y + 2 > low and R(x, y + 2, z, x, low, z) or nil
          if t2 == nil then v = false
          elseif t2 <= 0 then v = y + 2
          else v = (y + 2) + t2 * (low - (y + 2)) end
        else
          v = y0 + t * (low - y0)
        end
        cache[key] = v
      end
      return v or nil
    end
    -- the highest surface within the worm's reach of a point (a collider of about 7 units): a cliff beside the path is touched
    local function near(x, y, z)
      local a = ground(x, y, z) or -1e9
      return max(a, ground(x + 7, y, z) or -1e9, ground(x - 7, y, z) or -1e9, ground(x, y, z + 7) or -1e9, ground(x, y, z - 7) or -1e9)
    end
    return {ground = ground, near = near, water = water, g = g, wind = wind, ray = R}
  end

  -- ------------------------------------------------------------ the jetpack
  -- One flight of the worm from s = {x, y, z, vx, vy, vz (units/ms), yaw, fuel, off} by plan = {turn (ticks, + to the left), up
  -- (ticks of thrust straight up), fwd (ticks of thrust and MoveForward), coast (ticks of MoveForward without thrust)}.
  -- Thrust: while there is fuel, for the first up + fwd ticks after the turn; MoveForward: from the end of `up` for fwd + coast.
  -- opt.max: ticks at most (700); opt.path: a list that gets x, y, z of every tick.
  function FLIGHT.jetFly(s, plan, env, opt)
    opt = opt or {}
    local x, y, z, vx, vy, vz, yaw, fuel = s.x, s.y, s.z, s.vx or 0, s.vy or 0, s.vz or 0, s.yaw, s.fuel or K.fuelFull
    local off = s.off or 0
    local g = env.g * K.tick
    local nt, td = abs(plan.turn or 0), (plan.turn or 0) >= 0 and 1 or -1
    local up, fwd, coast = plan.up or 0, plan.fwd or 0, plan.coast or 0
    local tEnd, fEnd = up + fwd, up + fwd + coast
    local ground, water, path = env.ground, env.water, opt.path
    local sTilt, cTilt = sin(K.tilt), cos(K.tilt)
    local drag = {K.dragNo, K.dragFwd}
    local lastY = y
    for i = 0, (opt.max or 700) - 1 do
      local thrusting, key = false, false
      if i < nt then
        yaw = yaw + td * K.turn
      else
        local j = i - nt
        thrusting, key = j < tEnd and fuel > K.fuelTick, j >= up and j < fEnd
      end
      local sy, cy = sin(yaw), cos(yaw)
      local ax, ay, az = 0, 0, 0
      if thrusting then
        fuel = fuel - K.fuelTick
        local h = y - water
        local t = K.thrust
        if h < K.ceil then t = t * sin((1 - max(0, h) / K.ceil) * 1.5707963) else t = 0 end
        if key then
          ax, ay, az = t * sTilt * sy, t * cTilt, t * sTilt * cy
        else
          ay = t
        end
      end
      local r = (key and vx * sy + vz * cy > 0) and K.dragFwd or K.dragNo
      vx, vz = vx * r + ax, vz * r + az
      vy = vy + ay + g
      x, y, z = x + vx * K.tick, y + vy * K.tick, z + vz * K.tick
      if path then path[#path + 1] = {x, y, z} end
      local gy = ground(x, y, z)
      if gy and vy < 0 and i >= 8 and y - gy < 40 and env.near then
        local gn = env.near(x, y, z)
        if gn > gy then gy = gn end
      end
      if gy == nil then
        if y <= water then return {x = x, y = y, z = z, t = i + 1, fuel = fuel, how = "sea", vx = vx, vy = vy, vz = vz} end
      elseif i >= 3 and y <= gy + off then
        return {x = x, y = gy + off, z = z, t = i + 1, fuel = fuel, how = gy + off < water + 4 and "sea" or "land", vx = vx, vy = vy,
          vz = vz, crash = vy >= 0}
      end
      lastY = y
    end
    return {x = x, y = y, z = z, t = opt.max or 700, fuel = fuel, how = "time", vx = vx, vy = vy, vz = vz}
  end

  local function flat(a, b) return sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  -- Does the flight of the plan run into land on the way (a wall, a ledge, an overhang)? The model only knows the surface under the
  -- worm, so a straight segment of every 3 ticks is cast against the land; the last ticks (the landing) are not.
  function FLIGHT.castPath(path, env, pause, from, canopy)
    local ray = env.ray
    if not ray then return false end
    local n = #path
    local px, py, pz
    -- the worm is about 14 units across and tall: its centre and the points 8 and 14 units to either side and above and below
    local offs = {{0, 6}, {8, 6}, {-8, 6}, {14, 6}, {-14, 6}, {0, 16}, {0, 26}, {0, 2}}
    if canopy then   -- the open canopy rides this far above the worm (K.hang) and stops on a ledge (s34: landed 100 short against a cliff)
      for _, o in ipairs({{0, 40}, {10, 40}, {-10, 40}, {0, 52}, {16, 44}, {-16, 44}}) do offs[#offs + 1] = o end
    end
    for i = from or 10, n - 2, 2 do
      local p = path[i]
      if px then
        local dx, dz = p[1] - px, p[3] - pz
        local dl = sqrt(dx * dx + dz * dz)
        local sx, sz = dl > 0 and -dz / dl or 0, dl > 0 and dx / dl or 0
        for _, o in ipairs(offs) do
          local t = ray(px + sx * o[1], py + o[2], pz + sz * o[1], p[1] + sx * o[1], p[2] + o[2], p[3] + sz * o[1])
          if pause then pause(1) end
          if type(t) == "number" and t < 1 then return true end
        end
      end
      px, py, pz = p[1], p[2], p[3]
    end
    return false
  end

  function FLIGHT.blocked(base, plan, env, pause)
    if not env.ray then return false end
    local path = {}
    FLIGHT.jetFly(base, plan, env, {path = path, max = 520})
    return FLIGHT.castPath(path, env, pause, 10)
  end

  -- A place to land on: open above (no overhang) and level about it (a ledge's edge touches the cliff on the way down).
  function FLIGHT.flatSpot(env, x, gy, z)
    if abs((env.ground(x, gy + 30, z) or -1e9) - gy) >= 8 then return false end     -- nothing over it
    for k = 0, 7 do
      local q = env.ground(x + sin(k * 0.7854) * 16, gy + 40, z + cos(k * 0.7854) * 16) or -1e9
      if abs(q - gy) > 7 then return false end
    end
    return true
  end

  -- The pilot's steps for a plan.
  function FLIGHT.steps(plan)
    local steps, nt = {}, abs(plan.turn or 0)
    if nt > 0 then steps[#steps + 1] = {(plan.turn > 0) and "MoveLeft" or "MoveRight", at = 0, ticks = nt} end
    local thrust = (plan.up or 0) + (plan.fwd or 0)
    if thrust > 0 then steps[#steps + 1] = {"FireUtil", at = nt, ticks = thrust} end
    local key = (plan.fwd or 0) + (plan.coast or 0)
    if key > 0 then steps[#steps + 1] = {"MoveForward", at = nt + (plan.up or 0), ticks = key} end
    return steps
  end

  -- The plan that lands the worm on the target. s: {x, y, z, yaw, fuel (units, a lower bound), off}; the worm stands still on
  -- the land, facing the target (the caller turns it first: `yaw` is where it faces). target: {x, z}. opt: ups (list of ticks of
  -- thrust straight up to try), tol (units), reserve (ticks of fuel to leave).
  -- Returns the plan with .land (where it ends) and .miss (units), or nil, why.
  local UPS = {0, 12, 25, 45, 70, 100}
  function FLIGHT.jetPlan(s, target, env, opt)
    opt = opt or {}
    local dx, dz = target.x - s.x, target.z - s.z
    local d = sqrt(dx * dx + dz * dz)
    if d < 20 then return nil, "near" end
    local yaw = s.yaw
    local fuelTicks = floor(((s.fuel or K.fuelFull) - K.fuelTick) / K.fuelTick) - (opt.reserve or K.reserve)
    local base = {x = s.x, y = s.y, z = s.z, vx = 0, vy = 0, vz = 0, yaw = yaw, fuel = s.fuel or K.fuelFull, off = s.off}
    -- the worm's range along its facing: a plan's landing is compared with the target by its distance
    local pause = opt.pause
    local function fly(plan)
      local r = FLIGHT.jetFly(base, plan, env, {max = opt.max or 520})
      if pause then pause(r.t / 10) end
      return r
    end
    local function miss(r) return flat(r, target) end
    local best
    local function consider(plan, r)
      if r.how ~= "land" then return end
      local m = miss(r)
      local cost = m + 0.02 * ((plan.up or 0) + (plan.fwd or 0)) + (r.crash and 50 or 0)
      if (not best or cost < best.cost) and opt.clear ~= false and FLIGHT.blocked(base, plan, env, pause) then return end
      if not best or cost < best.cost then
        best = {up = plan.up, fwd = plan.fwd, coast = plan.coast, turn = 0, land = r, miss = m, cost = cost, ticks = r.t,
          fuelTicks = (plan.up or 0) + (plan.fwd or 0)}
      end
    end
    for _, up in ipairs(opt.ups or UPS) do
      local hi = fuelTicks - up
      if hi >= 2 then
        local function far(k1) return flat(fly({up = up, fwd = k1, coast = 600}), base) end
        if far(hi) >= d - 1 then
          -- the least thrust that goes far enough when it coasts on
          local lo = 1
          local top = hi
          while lo < top do
            local mid = (lo + top) // 2
            if far(mid) >= d - 1 then top = mid else lo = mid + 1 end
          end
          for k1 = max(1, top - 1), top do
            local full = fly({up = up, fwd = k1, coast = 600})
            local coastMax = max(0, full.t - up - k1)
            -- the least coast (before the brake: no key at all) that lands as far as the target
            local a, b = 0, coastMax
            while a < b do
              local mid = (a + b) // 2
              if flat(fly({up = up, fwd = k1, coast = mid}), base) >= d - 1 then b = mid else a = mid + 1 end
            end
            for k2 = max(0, a - 1), a do
              local plan = {up = up, fwd = k1, coast = k2}
              consider(plan, fly(plan))
            end
          end
        end
      end
      if best and best.miss <= (opt.tol or 3) and up >= (opt.stopAt or 0) then break end
    end
    if not best then return nil, "no-plan" end
    return best
  end

  -- Whether a plan's landing is one to fly to (fix-drown): near the target (MISS, the bound the destinations are picked by), on land
  -- that is there (the model's touch-down is not a crash into a roof, and the land under the landing and under the target is at
  -- the height they are said to be at), and not in the sea. A crate that hangs in the air, or sits where the cast finds no ground
  -- under it, lands the worm at its height in the model and drops it into the sea in the game (Diner: planned y 120, ground y 53).
  -- Returns true, or false and why.
  FLIGHT.MISS, FLIGHT.HEIGHT = 4, 24
  function FLIGHT.sound(plan, dest, env)
    local land = plan.land
    if not land or land.how ~= "land" or land.crash then return false, "no landing" end
    if plan.miss > FLIGHT.MISS then return false, string.format("miss %.1f", plan.miss) end
    if land.y < env.water + 8 then return false, "low landing" end
    local gl = env.ground(land.x, land.y + 30, land.z)
    if not gl or abs(gl - land.y) > FLIGHT.HEIGHT then return false, "no ground at the landing" end
    if dest.y then
      local gd = env.ground(dest.x, dest.y + 30, dest.z)
      if not gd or abs(gd - dest.y) > FLIGHT.HEIGHT then return false, "no ground at the target" end
      if abs(land.y - dest.y) > FLIGHT.HEIGHT then return false, "landing height" end
    end
    return true
  end

  -- ------------------------------------------------------------ the parachute
  -- One fall and glide. s: {x, y, z, vx, vy, vz (units/ms)}; yaw: where the canopy faces once open; openAt: the tick (from the
  -- start; 0 = the first) at which a press opens it (nil: it opens by itself). The canopy opens at a press or below K.auto, and
  -- the opening tick moves nothing. Once open the worm hangs under it and the speed relaxes toward (yaw * glide + wind, sink).
  function FLIGHT.chuteFly(s, yaw, openAt, env, opt)
    opt = opt or {}
    local x, y, z, vx, vy, vz = s.x, s.y, s.z, s.vx or 0, s.vy or 0, s.vz or 0
    local g = env.g
    local wx, wz = env.wind.x * K.sink, env.wind.z * K.sink
    local gy0 = g * K.sink
    local sinY, cosY = sin(yaw), cos(yaw)
    local tx, tz = sinY * K.glide + wx, cosY * K.glide + wz
    local ground, path = env.ground, opt.path
    local opened, cx, cy, cz
    local openTick
    for i = 0, (opt.max or 1500) - 1 do
      if not opened and ((openAt and i >= openAt) or vy < K.auto) then
        opened, openTick = true, i
        -- the canopy lifts the worm by up to K.openLift units, none from a fall slower than 0.6 units a tick (s22, s25)
        cx, cy, cz = x, y + K.hang + min(K.openLift, max(0, 9 * (-vy * K.tick - 0.6))), z
      else
        if opened then
          local dx, dy, dz = tx - vx, gy0 - vy, tz - vz
          dx, dy, dz = dx / 2, dy / 2, dz / 2
          local n = sqrt(dx * dx + dy * dy + dz * dz)
          if n > K.relax then
            local f = K.relax / n
            dx, dy, dz = dx * f, dy * f, dz * f
          end
          vx, vy, vz = vx + dx, vy + dy, vz + dz
          cx, cy, cz = cx + vx * K.tick, cy + vy * K.tick, cz + vz * K.tick
          x, y, z = cx, cy - K.hang, cz
        else
          x, y, z = x + vx * K.tick, y + vy * K.tick + g * K.tick * K.tick / 2, z + vz * K.tick
          vy = vy + g * K.tick
        end
        if path then path[#path + 1] = {x, y, z} end
        local gy = ground(x, y, z)
        if gy == nil then
          if y <= env.water then return {x = x, y = y, z = z, t = i + 1, opened = openTick, vy = vy, how = "sea"} end
        elseif y <= gy and vy < 0 then
          local dmg = EXEC.fallDamage and EXEC.fallDamage(vy) or 0
          return {x = x, y = gy, z = z, t = i + 1, opened = openTick, vy = vy, damage = dmg, how = gy < env.water + 4 and "sea" or "land"}
        end
      end
    end
    return {x = x, y = y, z = z, t = opt.max or 1500, opened = openTick, vy = vy, how = "time"}
  end

  -- The tick (from now, 0 = press at once) whose opening ends the glide on the target; nil, why when none does. Later is lower, so
  -- shorter. Also the yaw: it is turned until the landing is along the target's bearing (the wind pushes it aside).
  function FLIGHT.chuteOpen(s, yaw0, target, env, opt)
    opt = opt or {}
    local dx, dz = target.x - s.x, target.z - s.z
    local d = sqrt(dx * dx + dz * dz)
    -- the worm runs on after it touches down (13 flights: 14 to 62 units, median 27): aim short of the target
    local run = d > 100 and (opt.run or K.run) or 0
    if run > 0 then
      target = {x = target.x - dx / d * run, y = target.y, z = target.z - dz / d * run}
      dx, dz = target.x - s.x, target.z - s.z
      d = sqrt(dx * dx + dz * dz)
    end
    local yaw = yaw0 or atan(dx, dz)
    local pause = opt.pause
    local function at(n, yw)
      local r = FLIGHT.chuteFly(s, yw, n, env, {max = opt.max or 1200})
      if pause then pause(r.t / 10) end
      return r
    end
    local best
    for _ = 1, opt.rounds or 3 do
      -- the range falls with the tick: the latest opening that still reaches d
      local r0 = at(0, yaw)
      local n, r
      if r0.how ~= "land" then return nil, "no-land-" .. tostring(r0.how) end
      local rangeAt = function(res) return flat(res, s) end
      if rangeAt(r0) < d then
        n, r = 0, r0
      else
        local lo, hi = 0, opt.latest or 400           -- hi: opens by itself well before
        local rh = at(hi, yaw)
        if rangeAt(rh) >= d then
          n, r = hi, rh
        else
          while hi - lo > 1 do
            local mid = (lo + hi) // 2
            if rangeAt(at(mid, yaw)) >= d then lo = mid else hi = mid end
          end
          n, r = lo, at(lo, yaw)
          local rn = at(lo + 1, yaw)
          if abs(rangeAt(rn) - d) < abs(rangeAt(r) - d) then n, r = lo + 1, rn end
        end
      end
      -- aside: the landing's offset from the bearing
      local bx, bz = dx / d, dz / d
      local rx, rz = r.x - s.x, r.z - s.z
      local along = rx * bx + rz * bz
      local side = rz * bx - rx * bz
      best = {yaw = yaw, open = n, land = r, miss = flat(r, target), along = along - d, side = side}
      if abs(side) < 1.5 then break end
      yaw = yaw + atan(side, max(along, 20))
    end
    return best
  end

  -- ------------------------------------------------------------ playing it
  -- A search in a turn gives up the frame at a full slice: a call has an instruction budget (500000), and one that runs over is a
  -- fault; three of them and Melange silences the mod for the session. pause(n): n of load (a rollout of t ticks is t / 10).
  local function pauser()
    local load = 0
    return function(n)
      load = load + (n or 1)
      if load >= PHYS.K.slice then
        load = 0
        EXEC.frame()
      end
    end
  end
  FLIGHT.pauser = pauser

  local res = {}                 -- wum.pilot call id -> its end (melange.pilot)
  U.on("melange.pilot", function(e)
    if e.type == "call" and e.id then res[e.id] = e end
  end)

  local function ms() return wum.game.tick() * K.tick end
  local function tick() return wum.game.tick() end
  local function utility() return wum.game.utility and wum.game.utility() or nil end
  local function ammoOf(T, name)
    local a = wum.game.ammo and wum.game.ammo(T.team)
    return a and a[name]
  end
  local function me(T) return EXEC.me(T) end
  local function wrap(a) return (a + math.pi) % (2 * math.pi) - math.pi end

  local function log(T, what, info)
    U.log("info", string.format("flight: turn %s team %s %s: %s", tostring(T.index), tostring(T.team), what, info and wum.json.encode(info) or ""))
  end

  -- The fuel a worm has, as a lower bound in units: what its HUD number shows (floor((2 * fuel + 500) / 1000)) says it has.
  local function fuelBound(u)
    if u and u.kind == "jetpack" and type(u.fuel) == "number" then
      return max(0, u.fuel * 500 - 250)
    end
    return K.fuelFull - 250
  end

  -- One wum.pilot.<name> call that is not waited for; its end comes in `res`.
  local function post(T, name, ...)
    local id, why = wum.pilot[name](...)
    if id then
      T.first = T.first or ms()
      T.did[#T.did + 1] = string.format("%.2fs %s", (ms() - (T.start or ms())) / 1000, name)
    end
    return id, why
  end

  local function sample(T, rows, t0)
    local w = me(T)
    local u = utility()
    rows[#rows + 1] = string.format("%d:%.0f,%.0f,%.0f/%s/%s", tick() - t0, w.pos.x, w.pos.y, w.pos.z, tostring(w.physicsState),
      u and u.kind == "jetpack" and tostring(u.fuel) or "-")
  end

  -- Plays a jet flight to dest {x, y, z}. opt: plan (one already made), err (yaw error, rad), wait (ms of sim time the whole may take).
  -- Returns true and a table (miss, ticks, ...) or nil and why.
  function FLIGHT.jet(T, dest, opt)
    opt = opt or {}
    local w = me(T)
    local world = opt.world
    if (ammoOf(T, "kUtilityJetpack") or 0) == 0 then return nil, "no-ammo" end
    local ok, why = EXEC.take(T, "kUtilityJetpack")
    if not ok then return nil, why end
    EXEC.wait(1200, function() local u = utility() return u and u.kind == "jetpack" end)
    local env = FLIGHT.env(world)
    local u = utility()
    w = me(T)
    local gy = env.ground(w.pos.x, w.pos.y + 4, w.pos.z)
    local s = {x = w.pos.x, y = w.pos.y, z = w.pos.z, yaw = 0, fuel = fuelBound(u), off = gy and max(-1, min(4, w.pos.y - gy)) or 0}
    local bearing = atan(dest.x - s.x, dest.z - s.z)
    local err = opt.err or 0
    local faceTo = bearing + err
    ok, why = EXEC.call(T, string.format("face %.4f", faceTo), "face", {yaw = faceTo, tol = 0.004})
    if not ok then return nil, why end
    EXEC.wait(2000, function() return EXEC.still(T) end)
    w = me(T)
    s.x, s.y, s.z, s.yaw = w.pos.x, w.pos.y, w.pos.z, w.yaw
    local camYaw
    do
      local okc, cam = pcall(function() return wum.render and wum.render.gameCamera and wum.render.gameCamera() end)
      if okc and cam and cam.fwd then
        local f = cam.fwd
        camYaw = atan(f.x or f[1] or 0, f.z or f[3] or 0)
      end
    end
    local po = {}
    for k, v in pairs(opt.plan or {}) do po[k] = v end
    po.pause = pauser()
    -- the worm slides on after it touches down: flights measured 7 units short of the plan along the way (s4, s5)
    local pdest = dest
    do
      local ex, ez = dest.x - s.x, dest.z - s.z
      local ed = sqrt(ex * ex + ez * ez)
      if ed > 100 then pdest = {x = dest.x + ex / ed * K.slide, y = dest.y, z = dest.z + ez / ed * K.slide} end
    end
    local plan, pwhy = FLIGHT.jetPlan(s, pdest, env, po)
    if not plan then return nil, pwhy end
    if not opt.anyLanding then
      local sound, swhy = FLIGHT.sound(plan, dest, env)
      if not sound then return nil, "unsound landing: " .. swhy end
    end
    local steps = FLIGHT.steps(plan)
    local lastY = w.pos.y
    local info = {camYaw = camYaw, from = {x = s.x, y = s.y, z = s.z}, to = {x = dest.x, y = dest.y, z = dest.z}, yaw = s.yaw, face = faceTo, fuel = s.fuel,
      plan = {up = plan.up, fwd = plan.fwd, coast = plan.coast}, predicted = {x = plan.land.x, y = plan.land.y, z = plan.land.z,
      ticks = plan.land.t, miss = plan.miss}}
    do
      local mp = {}
      FLIGHT.jetFly({x = s.x, y = s.y, z = s.z, vx = 0, vy = 0, vz = 0, yaw = s.yaw, fuel = s.fuel, off = s.off}, plan, env, {path = mp, max = 700})
      local out = {}
      for i = 5, #mp, 5 do out[#out + 1] = string.format("%d:%.0f,%.0f,%.0f", i, mp[i][1], mp[i][2], mp[i][3]) end
      info.mpath = table.concat(out, ";")
    end
    local id, sw = post(T, "sequence", steps)
    if not id then return nil, sw end
    local t0, took = tick(), nil
    local rows, seen, landedAt = {}, false, nil
    local limit = t0 + plan.land.t + 220
    local lastSample = -10
    local keyEnd, braked, extended, trims = nil, false, 0, {}
    local trimPause = pauser()
    local ux, uz = dest.x - s.x, dest.z - s.z
    local ud = sqrt(ux * ux + uz * uz)
    ux, uz = ux / ud, uz / ud
    while true do
      EXEC.frame()
      local ww = me(T)
      local now = tick()
      if now - lastSample >= 5 then
        lastSample = now
        sample(T, rows, t0)
      end
      if ww.physicsState ~= 0 or ww.state == "jetpacking" then
        if not seen then keyEnd = now + plan.up + plan.fwd + plan.coast end
        seen = seen or now
      end
      -- the trim: once the thrust is over, where would it land if the forward key went on for c more ticks? The key goes on for
      -- c* (more than planned: a press is added; fewer: the keys are let go when c* is 0)
      if opt.trim == true and seen and not braked and not landedAt and ww.state == "jetpacking" and now >= seen + plan.up + plan.fwd + 2 then
        local st = {x = ww.pos.x, y = ww.pos.y, z = ww.pos.z, vx = ww.vel.x / 1000, vy = ww.vel.y / 1000, vz = ww.vel.z / 1000, yaw = ww.yaw, fuel = 0,
          off = s.off}
        local function signed(c)
          local r = FLIGHT.jetFly(st, {up = 0, fwd = 0, coast = c}, env, {max = 400})
          trimPause(r.t / 10)
          return (r.x - dest.x) * ux + (r.z - dest.z) * uz, r
        end
        local lo, hi = 0, 260
        local f0, fh = signed(0), signed(hi)
        local c
        if f0 >= 0 then c = 0 elseif fh <= 0 then c = hi else
          while hi - lo > 1 do
            local mid = (lo + hi) // 2
            if signed(mid) < 0 then lo = mid else hi = mid end
          end
          c = (abs(signed(lo)) <= abs(signed(hi))) and lo or hi
        end
        local rem = keyEnd - now
        if c <= 0 and rem > 0 then
          wum.pilot.cancel()
          braked = true
          trims[#trims + 1] = string.format("%d:brake(rem %d)", now - t0, rem)
        elseif c > rem + 1 and extended < 12 then
          local id2 = wum.pilot.hold("MoveForward", c - rem)
          if id2 then keyEnd = now + c extended = extended + 1 trims[#trims + 1] = string.format("%d:+%d", now - t0, c - rem) end
        end
      end
      if seen and not landedAt and (ww.physicsState or 0) == 0 and now - seen > 3 then landedAt = now end
      if landedAt and now - landedAt >= 2 then break end
      if now > limit then info.timeout = true break end
      if EXEC.phase() ~= "play" and EXEC.phase() ~= "retreat" then info.phase = EXEC.phase() break end
    end
    EXEC.wait(2000, function() return EXEC.still(T) end)
    w = me(T)
    local e = res[id]
    res[id] = nil
    info.ended = e and (e.ok and "ok" or e.why) or "?"
    info.landed = {x = w.pos.x, y = w.pos.y, z = w.pos.z}
    info.ticks = (landedAt or tick()) - t0
    info.takeoff = seen and seen - t0 or nil
    info.miss = flat(w.pos, dest)
    info.model = flat(w.pos, plan.land)
    info.hp = w.health
    info.path = table.concat(rows, ";")
    info.trims = table.concat(trims, " ")
    return true, info
  end

  -- A descent. The worm is in the air (state 2 or the jet), the Parachute is taken or is taken here. target: {x, y, z}. opt.yaw:
  -- the facing to hold (it is not turned); opt.open: false to leave the opening to the game. Returns true, info; or nil, why.
  function FLIGHT.descend(T, target, opt)
    opt = opt or {}
    local world = opt.world
    local env = FLIGHT.env(world)
    local w = me(T)
    local ok, why
    if (ammoOf(T, "kUtilityParachute") or 0) == 0 then return nil, "no-ammo" end
    local held = utility()
    if not (held and held.kind == "parachute") then
      local id, sw = post(T, "select", "kUtilityParachute")
      if not id then return nil, sw end
      EXEC.wait(1500, function() local u = utility() return u and u.kind == "parachute" end)
    end
    local t0 = tick()
    local info = {target = {x = target.x, y = target.y, z = target.z}, ammo = ammoOf(T, "kUtilityParachute")}
    local rows, lastSample, opened, pressed = {}, -10, nil, nil
    local lag = opt.lag or K.pressLag
    local falling = 0
    local pending                      -- the press posted: its tick
    local planned
    while true do
      local ww = me(T)
      local now = tick()
      if now - lastSample >= 5 then
        lastSample = now
        sample(T, rows, t0)
      end
      local u = utility()
      if u and u.kind == "parachute" and u.active and not opened then
        opened = now
        info.openedAt = now - t0
      end
      if opened and (ww.physicsState or 0) == 0 and now - opened > 5 then break end
      if not opened and (ww.physicsState or 0) == 0 and now - t0 > 25 then info.grounded = true break end
      if EXEC.phase() ~= "play" and EXEC.phase() ~= "retreat" then info.phase = EXEC.phase() break end
      if now - t0 > 1600 then info.timeout = true break end
      -- the press: once the worm falls, work out the tick of the press and post it as a sequence step, which is exact in ticks
      if not opened and not pressed and ww.pos and (ww.physicsState or 0) ~= 0 and opt.open ~= false then
        local s = {x = ww.pos.x, y = ww.pos.y, z = ww.pos.z, vx = ww.vel.x / 1000, vy = ww.vel.y / 1000, vz = ww.vel.z / 1000}
        if s.vy < K.lookVy or opt.anyway then   -- near the apex the canopy lift is not known (s23-s25: misses of 30 to 260 only from there)
          -- worked out over several frames from the state of this tick; the press is counted from it
          local plan = FLIGHT.chuteOpen(s, ww.yaw, target, env, {rounds = 1, latest = 150, pause = pauser()})
          -- the fall is followed until the press is a few ticks away: the model's drift over a long fall is then not in the plan
          info.looks = (info.looks or 0) + 1
          if plan and not info.look1 then info.look1 = string.format("t%d vy%.3f open%d miss%.0f pos %.0f,%.0f,%.0f v %.3f,%.3f yaw %.2f", now - t0, s.vy, plan.open, plan.miss, s.x, s.y, s.z, s.vx, s.vz, ww.yaw or 0) end
          if plan then info.lookN = string.format("t%d now%d tick%d open%d lag%d", now - t0, now, tick(), plan.open, lag) end
          if plan and now + plan.open - tick() > lag + 8 then plan = nil end
          if plan then
            local at = max(0, now + plan.open - lag - tick())
            local id, why2 = post(T, "sequence", {{"FireUtil", at = at, ticks = 2}})
            pressed = {tick = now, at = at, id = id}
            do
              local mp, out = {}, {}
              local rr = FLIGHT.chuteFly(s, plan.yaw, plan.open, env, {max = 1200, path = mp})
              for i = 5, #mp, 5 do out[#out + 1] = string.format("%d:%.0f,%.0f,%.0f", i, mp[i][1], mp[i][2], mp[i][3]) end
              info.mpath = table.concat(out, ";")
              info.glideBlocked = FLIGHT.castPath(mp, env, pauser(), 2, true) or nil   -- an obstacle on the planned glide (s34: a ledge 100 short)
              info.mland = string.format("%.0f,%.0f,%.0f t%d %s", rr.x, rr.y, rr.z, rr.t, rr.how)
              info.tgy = env.ground(target.x, target.y + 30, target.z)
              info.yawPlan = plan.yaw
              info.wind = string.format("%.3e,%.3e", env.wind.x or 0, env.wind.z or 0)
            end
            info.press = {tick = now - t0, at = at, plan = {open = plan.open, miss = plan.miss, along = plan.along, side = plan.side,
              how = plan.land.how, t = plan.land.t}, state = {x = s.x, y = s.y, z = s.z, vy = s.vy}, why = why2}
          end
        end
      end
      EXEC.frame()
    end
    EXEC.wait(2500, function() return EXEC.still(T) end)
    w = me(T)
    info.landed = {x = w.pos.x, y = w.pos.y, z = w.pos.z}
    info.miss = flat(w.pos, target)
    info.hp = w.health
    info.ticks = tick() - t0
    info.path = table.concat(rows, ";")
    return true, info
  end

  -- ------------------------------------------------------------ a stance of kind "fly"
  -- The stance's pos is where the flight ends (a point of the land). A crate stance has the crate's place as well.
  function FLIGHT.go(T, stance, untilMs)
    local lv = T.lv
    local sigma = lv.error.flight * SKILL.ANGLE
    T.fly = T.fly or RAND.new(RAND.seed((T.player or {}).seed or 0, T.team or 0, T.index or 0, "fly"))
    local err = SKILL.normal(T.fly) * sigma
    local dest = stance.cratePos or stance.pos
    local ok, info = FLIGHT.jet(T, {x = dest.x, y = dest.y, z = dest.z}, {err = err})
    if not ok then return false, info end
    T.moves = T.moves or {walk = 0, jumps = 0, backflips = 0, falls = 0, fallHeight = 0, crates = 0, seenJumps = 0, seenFlips = 0, reroutes = 0}
    T.moves.flights = (T.moves.flights or 0) + 1
    log(T, "jet", {miss = info.miss, model = info.model, ticks = info.ticks, hp = info.hp, err = err, crate = stance.crate and true or nil})
    return true
  end

  local walkGo = EXEC.go
  function EXEC.go(T, stance, untilMs)
    if stance.kind == "fly" then return FLIGHT.go(T, stance, untilMs) end
    return walkGo(T, stance, untilMs)
  end

  -- ------------------------------------------------------------ test turns
  -- MENTAT_TEST.exec{flight = {kind = "jet" | "chute" | "lift", seed, dist (600), min (120), tries}}. The turn only flies, and ends.
  --   jet: to a spot of the land `min` to `dist` units away that a plan reaches.
  --   lift: the jetpack straight up `up` ticks, then the Parachute, glided to a spot in its reach (a jet and a canopy, as a person does).
  --   chute: the worm falls from a ledge ... (not yet: use lift)
  local function candidates(T, env, r, w, lo, hi, count)
    local out = {}
    for _ = 1, count do
      local a, d = r() * 2 * math.pi, lo + r() * (hi - lo)
      local x, z = w.pos.x + sin(a) * d, w.pos.z + cos(a) * d
      local gy = env.ground(x, w.pos.y + 150, z)
      if gy and gy > env.water + 14 then
        local flatOk = FLIGHT.flatSpot(env, x, gy, z)
        if flatOk then out[#out + 1] = {x = x, y = gy, z = z, a = a, d = d} end
      end
    end
    return out
  end

  local function wait(T)
    local t0 = ms()
    while not wum.pilot.available() do
      if not T.readied and ms() - t0 >= 600 then T.readied = wum.pilot.ready() end
      EXEC.sleep(20)
    end
    T.start = ms()
  end

  local function finish(T, row)
    row.did = T.did
    U.log("info", "flight: " .. wum.json.encode(row))
    EXEC.call(T, "skip", "skip")
  end

  function EXEC.flightTurn(T, s)
    wait(T)
    local kind = s.kind or "jet"
    local row = {turn = T.index, team = T.team, worm = T.worm, level = T.level, kind = kind, seed = s.seed}
    local r = RAND.new(RAND.seed(s.seed or 1, T.team, T.index, "flight"))
    local w = me(T)
    row.hp0, row.pos0 = w.health, {x = w.pos.x, y = w.pos.y, z = w.pos.z}
    local world = WORLD.capture()
    local env = FLIGHT.env(world)
    if kind == "jet" then
      local list = candidates(T, env, r, w, s.min or 120, s.dist or 600, 90)
      local base = {x = w.pos.x, y = w.pos.y, z = w.pos.z, yaw = 0, fuel = K.fuelFull - 250}
      local pause = pauser()
      local pick
      for _, c in ipairs(list) do
        local plan = FLIGHT.jetPlan({x = base.x, y = base.y, z = base.z, yaw = atan(c.x - base.x, c.z - base.z), fuel = base.fuel}, c, env, {pause = pause, ups = {0, 30, 70}, tol = 4})
        if plan and plan.miss <= 4 and plan.land.y > env.water + 8 then pick = c break end
      end
      if not pick then
        row.ok, row.why = false, "no destination"
        return finish(T, row)
      end
      row.target = {x = pick.x, y = pick.y, z = pick.z}
      row.dist = pick.d
      local sigma = T.lv.error.flight * SKILL.ANGLE
      local err = SKILL.normal(T.hand) * sigma
      row.err = err
      local ok, info = FLIGHT.jet(T, pick, {err = err, world = world})
      row.ok = ok and true or false
      if ok then for k, v in pairs(info) do row[k] = v end else row.why = info end
      return finish(T, row)
    elseif kind == "lift" then
      local ok, info = EXEC.flightLift(T, s, r, w, env, world)
      row.ok = ok and true or false
      if ok then for k, v in pairs(info) do row[k] = v end else row.why = info end
      return finish(T, row)
    end
    row.ok, row.why = false, "unknown kind"
    return finish(T, row)
  end

  -- Straight up with the jetpack `up` ticks, the Parachute, a glide to a place that is in reach.
  function EXEC.flightLift(T, s, r, w, env, world)
    if (ammoOf(T, "kUtilityJetpack") or 0) == 0 or (ammoOf(T, "kUtilityParachute") or 0) == 0 then return nil, "no-ammo" end
    local ok, why = EXEC.take(T, "kUtilityJetpack")
    if not ok then return nil, why end
    EXEC.wait(1200, function() local u = utility() return u and u.kind == "jetpack" end)
    local fuel = fuelBound(utility())
    local base = {x = w.pos.x, y = w.pos.y, z = w.pos.z, yaw = 0, fuel = fuel, off = 0}
    local gy = env.ground(w.pos.x, w.pos.y + 4, w.pos.z)
    base.off = gy and max(-1, min(4, w.pos.y - gy)) or 0
    local up = s.up or (50 + floor(r() * 30))
    -- where the climb ends: the model's state when the thrust has stopped, and a few ticks more (the pick-up of the canopy)
    local climb = {}
    local fl = FLIGHT.jetFly(base, {up = up, fwd = 0, coast = 0}, env, {max = up + 120, path = climb})
    local apex = fl
    -- a roof or a ledge above the worm stops the climb: nothing is flown from there
    local up30 = {}
    for k = 1, min(#climb, up + 40) do up30[k] = climb[k] end
    if FLIGHT.castPath(up30, env, pauser(), 2) then return nil, "blocked climb" end
    -- the glide's reach from there, for a target: tried over places in all directions
    local best
    for _ = 1, s.tries or 400 do
      local a, d = r() * 2 * math.pi, (s.min or 120) + r() * ((s.dist or 600) - (s.min or 120))
      local t = {x = w.pos.x + sin(a) * d, z = w.pos.z + cos(a) * d}
      t.y = env.ground(t.x, w.pos.y + 150, t.z)
      if t.y and t.y > env.water + 14 and abs(t.y - w.pos.y) < 60 then
        -- from the state some ticks after the thrust (the pick-up takes about 30 ticks)
        -- the live press waits for a fall of 0.09 units/ms (descend): the plan starts from the same state (s27: planned 15 to 50
        -- ticks of fall, lived 0 to 10, and a press that cannot come earlier than the lag opens late and lands 30 to 60 short)
        local j = up + 30
        for k = up + 2, #climb do
          if (climb[k][2] - climb[k - 1][2]) / K.tick < K.lookVy then j = k break end
        end
        j = min(#climb, j + (K.selectLag or 10))   -- the Parachute is taken in the fall (select + wait): s29 pressed at 0.19 units/ms
        local st = climb[j]
        local vy = (climb[j][2] - climb[j - 1][2]) / K.tick
        local plan = FLIGHT.chuteOpen({x = st[1], y = st[2], z = st[3], vx = 0, vy = vy, vz = 0}, atan(t.x - w.pos.x, t.z - w.pos.z), t, env, {rounds = 3, latest = 150, pause = pauser()})
        if plan and plan.miss <= 9 and plan.land.how == "land" and plan.open >= 9 and plan.open <= 60 and FLIGHT.flatSpot(env, t.x, t.y, t.z) then
          local gp = {}
          FLIGHT.chuteFly({x = st[1], y = st[2], z = st[3], vx = 0, vy = vy, vz = 0}, plan.yaw, plan.open, env, {max = 1200, path = gp})
          if not FLIGHT.castPath(gp, env, pauser(), 2, true) then
            best = {t = t, plan = plan, d = d}
            break
          end
        end
      end
    end
    if not best then return nil, "no destination" end
    local info = {target = {x = best.t.x, y = best.t.y, z = best.t.z}, up = up, wantYaw = best.plan.yaw, dist = best.d,
      planned = {open = best.plan.open, miss = best.plan.miss}}
    local sigma = T.lv.error.flight * SKILL.ANGLE
    local err = SKILL.normal(T.hand) * sigma
    ok, why = EXEC.call(T, string.format("face %.4f", best.plan.yaw + err), "face", {yaw = best.plan.yaw + err, tol = 0.004})
    if not ok then return nil, why end
    EXEC.wait(2000, function() return EXEC.still(T) end)
    local hp0 = me(T).health
    local id, sw = post(T, "sequence", {{"FireUtil", at = 0, ticks = up}})
    if not id then return nil, sw end
    local t0 = tick()
    EXEC.wait(2000, function() return res[id] end)
    res[id] = nil
    local ok2, d = FLIGHT.descend(T, best.t, {world = world})
    if not ok2 then return nil, d end
    for k, v in pairs(d) do info[k] = v end
    info.hp0 = hp0
    info.fall = hp0 - (info.hp or hp0)
    info.t0 = t0
    -- the climb stopped short (a roof the casts missed): the live plan from the real state could not reach the target. The worm
    -- still lands on the canopy; the flight is reported as not made, so the caller flies on from where it is.
    local lp = info.press and info.press.plan
    if lp and lp.miss > 25 then return nil, string.format("climb stopped short (live plan miss %.0f, landed %.0f off)", lp.miss, info.miss or -1) end
    return true, info
  end


  -- ------------------------------------------------------------ the planner's part
  -- Where a flight could end, besides the places a walk reaches: a crate, and a spot beside an enemy (in the open, in sight of it).
  local RANGE, NEARMIN = 800, 90           -- units a flight goes at most; at least (a shorter one is a walk)
  local EYE = 15
  local function dist3(a, b) return sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end

  -- A cheap look whether a flight from the worm's place reaches a point: the plan, or nil.
  -- strict (God: lv.search.threatCheck): only a flight FLIGHT.jet will play (miss within FLIGHT.MISS), not the looser 8 the other levels offer.
  local function reach(me, dest, env, fuel, pause, strict)
    local s = {x = me.pos.x, y = me.pos.y, z = me.pos.z, yaw = atan(dest.x - me.pos.x, dest.z - me.pos.z), fuel = fuel or K.fuelFull - 250, off = 0}
    local plan = FLIGHT.jetPlan(s, dest, env, {ups = {0, 30, 70}, tol = 6, max = 420, pause = pause})
    if plan and plan.miss <= (strict and FLIGHT.MISS or 8) and plan.land.how == "land" and not plan.land.crash and FLIGHT.sound({land = plan.land, miss = 0}, dest, env) then return plan end
  end

  FLIGHT.reach = reach

  local function spots(world, me, env, e)
    local out = {}
    for k = 0, 7 do
      local a = k * math.pi / 4
      local x, z = e.pos.x + sin(a) * 90, e.pos.z + cos(a) * 90
      local gy = env.ground(x, e.pos.y + 120, z)
      if gy and gy > env.water + 14 and abs(gy - e.pos.y) < 70 then
        local p = {x = x, y = gy, z = z}
        local t = world.ray(p.x, p.y + EYE, p.z, e.pos.x, e.pos.y + 10, e.pos.z)
        if not t then       -- nothing between: the enemy is in sight from there
          out[#out + 1] = {pos = p, up = gy - e.pos.y, near = dist3(p, me.pos)}
        end
      end
    end
    table.sort(out, function(a, b)
      if abs(a.up - b.up) > 4 then return a.up > b.up end
      return a.near < b.near
    end)
    return out
  end

  -- The cost of a flight to a level, in points: a flight is a thing a good player does when it clearly pays.
  function FLIGHT.cost(lv) return max(2, 14 - 2 * (lv.movement.flightLookAhead or 0)) end

  MOVE.extra(function(world, lv, out)
    local me = world.me
    local ammo = world.ammo and world.ammo.kUtilityJetpack
    if not ammo or ammo == 0 or lv.search.stances <= 0 or me.anchored or world.flightOff then return end
    local env = FLIGHT.env(world, nil, true)
    local fuel = K.fuelFull - 250
    local have = {}
    local pcallOk, err = pcall(function()
    for _, s in ipairs(out) do if s.crate then have[s.crate] = true end end
    local list = {}
    for ci, c in ipairs(world.crates) do
      local d = flat(c.pos, me.pos)
      if not have[ci] and d >= NEARMIN and d <= RANGE then list[#list + 1] = {pos = c.pos, crate = ci, d = d} end
    end
    table.sort(list, function(a, b) return a.d < b.d end)
    local made = 0
    for i = 1, min(#list, 2) do
      local c = list[i]
      local plan = reach(me, c.pos, env, fuel, world.pause, lv.search.threatCheck)
      if plan then
        out[#out + 1] = {id = "fc" .. c.crate, kind = "fly", pos = PHYS.v(c.pos.x, c.pos.y, c.pos.z), crate = c.crate, cratePos = c.pos,
          ms = 1500 + plan.ticks * K.tick, dist = c.d, taste = -FLIGHT.cost(lv), plan = plan}
        made = made + 1
      end
    end
    local near = {}
    for _, e in ipairs(world.enemies) do
      local d = flat(e.pos, me.pos)
      if d >= NEARMIN + 60 and d <= RANGE then near[#near + 1] = {e = e, d = d} end
    end
    table.sort(near, function(a, b)
      if a.d ~= b.d then return a.d < b.d end
      return a.e.slot < b.e.slot
    end)
    for i = 1, min(#near, 2) do
      local e = near[i].e
      for _, sp in ipairs(spots(world, me, env, e)) do
        local plan = reach(me, sp.pos, env, fuel, world.pause, lv.search.threatCheck)
        if plan then
          out[#out + 1] = {id = "fe" .. e.slot, kind = "fly", pos = PHYS.v(sp.pos.x, sp.pos.y, sp.pos.z), ms = 1500 + plan.ticks * K.tick,
            dist = near[i].d, taste = -FLIGHT.cost(lv), plan = plan}
          made = made + 1
          break
        end
      end
    end
    world.pause(2)
    end)
    if not pcallOk and err ~= PHYS.SPENT then error(err, 0) end
  end)

  -- ------------------------------------------------------------ the items as a family
  -- Jetpack: worth a crate the legs cannot reach (half of its worth: there is a flight to make), and a way out from under
  -- Sandtide's line. Parachute: worth nothing to use alone; only a test forces it (and the fall guard below plays it).
  local function forced(ctx, item) return ctx.force.weapon ~= nil and (ctx.force.weapon == item.name or ctx.force.weapon == item.k.key) end
  local FORCED = 10000

  local function selfTarget(ctx) return {{id = "self", slot = ctx.me.slot, pos = ctx.me.pos}} end

  local function jetOptions(ctx, item, query)
    local world, me = ctx.world, ctx.me
    local env = FLIGHT.env(world, nil, true)
    local best, bestV = nil, nil
    local have = {}
    for _, s in ipairs(ctx.stances or {}) do if s.crate and s.kind ~= "fly" then have[s.crate] = true end end
    for ci, c in ipairs(world.crates) do
      local d = flat(c.pos, me.pos)
      if not have[ci] and d >= NEARMIN and d <= RANGE then
        local v = 0.5 * SCORE.crate(ctx, c)
        if (not bestV or v > bestV) and v > 0 and (not query or reach(me, c.pos, env, nil, world.pause, ctx.lv.search.threatCheck)) then best, bestV = {pos = c.pos, crate = ci}, v end
      end
    end
    if not best and forced(ctx, item) and query then
      -- anywhere dry, 150 to 450 units off, on the best-placed ring spot
      for _, d in ipairs{300, 200, 400, 150} do
        for k = 0, 11 do
          local a = k * math.pi / 6 + 0.3
          local x, z = me.pos.x + sin(a) * d, me.pos.z + cos(a) * d
          local gy = env.ground(x, me.pos.y + 150, z)
          if gy and gy > env.water + 14 and abs(gy - me.pos.y) < 80 and reach(me, {x = x, y = gy, z = z}, env, nil, world.pause) then
            best, bestV = {pos = {x = x, y = gy, z = z}}, 0
            break
          end
        end
        if best then break end
      end
    end
    return best, bestV
  end

  FAMILY.register("flight", {
    targets = selfTarget,
    estimate = function(ctx, item)
      if item.k.key ~= "Jetpack" then return forced(ctx, item) and FORCED or nil end
      local best, v = jetOptions(ctx, item, false)           -- no land query here: solve looks whether the flight can be made
      if best or forced(ctx, item) then return (v or 0) + (forced(ctx, item) and FORCED or 0) end
      return nil
    end,
    solve = function(ctx, stance, item)
      if stance.kind ~= "here" then return {} end
      if item.k.key == "Jetpack" then
        local best, v = jetOptions(ctx, item, true)
        if not best then return {} end
        return {{how = "fly", dest = best.pos, crate = best.crate, rows = {}, flat = (v or 0) + (forced(ctx, item) and FORCED or 0), continues = true}}
      end
      if not forced(ctx, item) then return {} end
      return {{how = "chute", rows = {}, flat = FORCED, continues = true}}
    end,
    exec = function(T, plan)
      local o = plan.option
      if o.how == "fly" then
        local sigma = T.lv.error.flight * SKILL.ANGLE
        T.fly = T.fly or RAND.new(RAND.seed((T.player or {}).seed or 0, T.team or 0, T.index or 0, "fly"))
        local err = SKILL.normal(T.fly) * sigma
        local ok, info = FLIGHT.jet(T, o.dest, {err = err})
        if not ok then return nil, info end
        log(T, "jet item", {miss = info.miss, model = info.model, ticks = info.ticks, hp = info.hp, err = err, crate = o.crate})
        return nil, "continue"
      end
      local r = RAND.new(RAND.seed((T.player or {}).seed or 0, T.team or 0, T.index or 0, "lift"))
      local w = me(T)
      local ok, info = EXEC.flightLift(T, {min = 120, dist = 450}, r, w, FLIGHT.env(nil, nil, true), nil)
      if not ok then return nil, info end
      log(T, "chute item", {miss = info.miss, hp = info.hp, fall = info.fall, open = info.openedAt})
      return nil, "continue"
    end,
  })

  -- ------------------------------------------------------------ a fall that would hurt
  -- A worm that falls far (a drop of FALL units or more) with the Parachute in the panel takes it and opens it, at the levels that
  -- look ahead (flightLookAhead 3 or more). The canopy opens by itself below -0.2251 units/ms, so this makes it a little sooner.
  local FALL = 150
  local guard = {}
  local function reset() guard = {} end
  U.on("melange.match.start", reset)
  U.on("melange.match.end", reset)
  U.on("melange.frame", function()
    local cur = EXEC.current and EXEC.current()
    if not cur then return end
    local t = wum.game.turn()
    if not t or (t.phase ~= "play") then return end
    local slot = wum.game.activeWorm and wum.game.activeWorm()
    local w
    for _, r in ipairs(wum.game.worms() or {}) do
      if r.slot == slot then w = r break end
    end
    if not w or not w.alive or w.state ~= "falling" or (w.vel and w.vel.y or 0) > -60 then return end
    local g = guard[cur.index]
    if g and g.done then return end
    local pl = PERSONAS.player and PERSONAS.player(cur.team, slot)
    local lv = pl and LEVELS.get(EXEC.switches().level or pl.level)
    if not lv or (lv.movement.flightLookAhead or 0) < 3 then return end
    if (ammoOf({team = cur.team}, "kUtilityParachute") or 0) == 0 then return end
    local t0, why = nil, nil
    local ray = function(x0, y0, z0, x1, y1, z1) return wum.game.landRay(x0, y0, z0, x1, y1, z1) end
    local low = (wum.game.match() or {}).waterLevel or 0
    local tt = ray(w.pos.x, w.pos.y, w.pos.z, w.pos.x, low - 100, w.pos.z)
    local h = type(tt) == "number" and tt * (w.pos.y - low + 100) or nil
    if not h or h < FALL then return end
    local damage = EXEC.dropDamage and EXEC.dropDamage(h) or 1
    if damage <= 0 then return end
    g = g or {}
    guard[cur.index] = g
    if not g.select then
      local id, why2 = wum.pilot.select("kUtilityParachute")
      g.select = id and tick() or false
      U.log("info", string.format("flight: turn %d team %d a fall of %.0f units (%d HP): parachute %s", cur.index, cur.team, h, damage, id and "taken" or tostring(why2)))
      if not id then g.done = true end
      return
    end
    local u = utility()
    if u and u.kind == "parachute" then
      if u.active then
        g.done = true
      elseif not g.pressed then
        local id = wum.pilot.hold("FireUtil", 2)
        g.pressed = id and true or false
        U.log("info", string.format("flight: turn %d team %d parachute opened at %.0f units up", cur.index, cur.team, h))
      end
    end
  end)

  FLIGHT.fuelBound = fuelBound
end
