-- ROPE: the Ninja Rope as movement (docs/re/hands-rope.md in Melange; plugins/mentat/docs/rope.md here).
--
-- A worm that wants a place it cannot walk to fires the hook along a line, hangs, pumps the swing, lets go at the tick that sends
-- it to the place, and lands. Everything but the landing is a closed formula (VERIFIED to 0.003 units on swings of the real game),
-- so a plan is a search over the formula: which line to fire, how long to pump, which tick to let go.
--
--   Model     ROPE.hook (the state a hook gives), ROPE.step, ROPE.where, ROPE.letgo, ROPE.fly, ROPE.search
--   Planning  ROPE.stances(world, lv, out): rope stances, for MOVE.extra   {kind = "rope", pos = where it lands, ms, rope = {...}}
--   Playing   ROPE.go(T, stance, untilMs): EXEC.go for a rope stance; the family model of the item ("rope"), for a forced use
--   Tests     MENTAT_TEST.exec{rope = {seed, min, max}}: a turn that only ropes to one of the places the level could (EXEC.ropeTurn)
--
-- State s = {ax, ay, az (the anchor), yaw, L (length), th (angle from straight down), om (its change a tick)}: the game's own
-- numbers (wum.game.utility() reads them). One tick is 20 ms. u is the swing input (+1 = RopeForward, the way the worm faces).
do
  local K = {
    pump = -0.06,         -- om += pump * u / (0.001 r^2 + r)
    damp = 0.99,          -- om *= damp while no swing key is held
    grav = -0.1,          -- om += grav * sin(th) / L at gravity -0.00025 (it follows the world's gravity)
    short = 4,            -- units of length a tick of RopeShorten or RopeLengthen
    minLen = 10, maxLen = 450,
    range = 450,          -- the hook dies this far from the feet
    eye = 15,             -- the hook starts this far over the feet
    tick = 20,            -- ms
    lag = 3,              -- ticks from a sequence's call to the first step that takes its input (calibrated in game)
    shots = 5,
    aimMin = -0.5236, aimMax = 1.5708,
    g = -0.00025,
    robust = 2,           -- ticks either side of the let-go that must also land close
    timeCost = 0.015,     -- units of landing error a tick of waiting is worth (a second is about 1 unit)
    releaseJitter = 12,   -- ticks of error in the let-go for each unit of the level's rope error
    near = 50,            -- a let-go this many ticks ahead is sent with its keys; a later one waits for the next plan
    maxPlanMiss = 12,     -- a plan whose landing (by the game's sweep) is further from the goal than this is not played
    minRelease = 40,      -- no let-go from a rope shorter than this: it whips, and a tick off turns the flight a lot
  }
  ROPE.K = K

  local sin, cos, sqrt, atan = math.sin, math.cos, math.sqrt, math.atan

  function ROPE.copy(s)
    return {ax = s.ax, ay = s.ay, az = s.az, yaw = s.yaw, L = s.L, th = s.th, om = s.om}
  end

  -- The worm's place with the state after a step (th + om, as the game does).
  function ROPE.where(s)
    local f = s.th + s.om
    local h = -s.L * sin(f)
    return {x = s.ax + h * sin(s.yaw), y = s.ay - s.L * cos(f), z = s.az + h * cos(s.yaw)}
  end

  local function kgOf(g) return K.grav * (g or K.g) / K.g end
  ROPE.kg = kgOf

  -- One tick: a length change dl (-1 shorter, +1 longer; refused ones are not modelled), then the swing. Changes s.
  function ROPE.step(s, u, dl, kg)
    s.th = s.th + s.om
    if s.th > math.pi then s.th = s.th - 2 * math.pi elseif s.th < -math.pi then s.th = s.th + 2 * math.pi end
    local L = s.L
    if dl ~= 0 then
      local L2 = math.max(K.minLen, math.min(K.maxLen, L + dl * K.short))
      s.om = s.om * L / L2
      s.L, L = L2, L2
    end
    s.om = s.om + K.pump * u / (0.001 * L * L + L)
    if u == 0 then s.om = s.om * K.damp end
    s.om = s.om + kg * sin(s.th) / L
  end

  local function dir(yaw, pitch)
    local c = cos(pitch)
    return c * sin(yaw), sin(pitch), c * cos(yaw)
  end

  -- The state of a hook fired from feet along yaw and pitch (the aim), or nil and why. world.ray is the land query.
  function ROPE.hook(world, feet, yaw, pitch)
    if pitch < K.aimMin - 1e-6 or pitch > K.aimMax + 1e-6 then return nil, "aim" end
    local dx, dy, dz = dir(yaw, pitch)
    local sx, sy, sz = feet.x, feet.y + K.eye, feet.z
    local t = world.ray(sx, sy, sz, sx + dx * K.range, sy + dy * K.range, sz + dz * K.range)
    if not t then return nil, "no land" end
    local ax, ay, az = sx + dx * K.range * t, sy + dy * K.range * t, sz + dz * K.range * t
    local L = sqrt((ax - feet.x) ^ 2 + (ay - feet.y) ^ 2 + (az - feet.z) ^ 2)
    if L > K.range or L < 30 then return nil, "range" end
    local h = sqrt((ax - sx) ^ 2 + (az - sz) ^ 2)
    return {ax = ax, ay = ay, az = az, yaw = yaw, L = L, th = atan(h, ay - sy), om = 0}
  end

  -- Letting go with the state s and the keys u, dl held: where the worm is, and its speed (units per ms): one more swing step.
  function ROPE.letgo(s, u, dl, kg)
    local p0 = ROPE.where(s)
    local c = ROPE.copy(s)
    ROPE.step(c, u or 0, dl or 0, kg)
    local p1 = ROPE.where(c)
    return p1, {x = (p1.x - p0.x) / K.tick, y = (p1.y - p0.y) / K.tick, z = (p1.z - p0.z) / K.tick}, p0
  end

  -- Where a free flight from p with v (units per ms) is at ms.
  function ROPE.fly(p, v, g, ms)
    return {x = p.x + v.x * ms, y = p.y + v.y * ms + g * ms * ms / 2, z = p.z + v.z * ms}
  end

  -- The time (ms) a flight is down at height y again (the later crossing), and the point; nil when it never gets there.
  function ROPE.cross(p, v, g, y)
    local disc = v.y * v.y - 2 * g * (p.y - y)
    if disc < 0 then return nil end
    local t = (v.y + sqrt(disc)) / -g
    if t < 0 then return nil end
    return t, p.x + v.x * t, p.z + v.z * t
  end

  -- ---------------------------------------------------------------- the search
  -- Pump rule: push with the motion. u = +1 when the worm moves forward (om < 0).
  local function pumpDir(s)
    if s.om < -1e-7 then return 1 elseif s.om > 1e-7 then return -1 end
    return s.th > 0 and 1 or -1
  end

  -- The policies tried: shorten the rope for `short` ticks (a worm hangs off the ground only after that: it is pulled up the line to
  -- the anchor), then pump with the motion for n ticks from `from`.
  ROPE.POLICIES = {}
  for _, short in ipairs{0, 20, 40, 60, 90} do
    for _, n in ipairs{0, 60, 120, 180, 240} do
      ROPE.POLICIES[#ROPE.POLICIES + 1] = {n = n, from = short, short = short > 0 and short or nil}
    end
  end
  -- (the policies of every pump length at the first lift or none)
  ROPE.COARSE = {}
  for _, short in ipairs{0, 40, 90} do
    for _, n in ipairs{0, 120} do ROPE.COARSE[#ROPE.COARSE + 1] = {n = n, from = short, short = short > 0 and short or nil} end
  end

  -- The policies worth trying from a state: all of ROPE.POLICIES, or with noShort (the land refused the last shorten) those without
  -- one. (A let-go from a rope under K.minRelease is never offered: ROPE.search skips those ticks.)
  function ROPE.policiesFor(s, noShort)
    if not noShort then return ROPE.POLICIES end
    local list = {}
    for _, pol in ipairs(ROPE.POLICIES) do
      if not pol.short then list[#list + 1] = pol end
    end
    return list
  end

  -- The inputs of a policy at tick t of state s: u, dl.
  local function inputs(pol, t, s)
    local u, dl = 0, 0
    local from = pol.from or 0
    if t >= from and t < from + pol.n then u = pumpDir(s) end
    if pol.short and t < pol.short then dl = -1 end
    return u, dl
  end
  ROPE.inputs = inputs

  -- Plays the policy from s0 and offers every tick as a release: visit(t, s, u, dl) before that tick's step. Stops when visit
  -- returns true. pause(n) is for the work budget. Returns the state at the end.
  function ROPE.run(s0, pol, kg, maxT, visit, pause)
    local s = ROPE.copy(s0)
    for t = 0, maxT do
      local u, dl = inputs(pol, t, s)
      if visit(t, s, u, dl) then break end
      ROPE.step(s, u, dl, kg)
      if pause and t % 25 == 24 then pause(8) end      -- a tick of this is up to 500 instructions: a unit of work is 2000
    end
    return s
  end

  -- A state advanced by n free ticks (no key held).
  function ROPE.free(s0, n, kg)
    local s = ROPE.copy(s0)
    for _ = 1, n do ROPE.step(s, 0, 0, kg) end
    return s
  end

  -- The best releases to reach goal {x, y, z} from the state s0 (inputs take effect from its first tick): a list of {pol, t, err
  -- (units, flat, at the goal's height), p, v, tland}, best first, at most `keep`. o: kg, g, maxT, pols, pause, keep, safe (the
  -- highest landing speed along y, units per ms), minT (earliest release tick).
  function ROPE.search(s0, goal, o)
    local out = {}
    local g, kg = o.g or K.g, o.kg or kgOf(o.g)
    local keep = o.keep or 3
    local gx, gy, gz = goal.x, goal.y, goal.z
    local yaw = s0.yaw
    local ux, uz = sin(yaw), cos(yaw)
    for pi, pol in ipairs(o.pols or ROPE.POLICIES) do
      local best
      local ent = {}
      local maxT = o.maxT or 700
      if o.limits then maxT = math.min(maxT, o.limits[pol] or -1) end
      ROPE.run(s0, pol, kg, maxT, function(t, s, u, dl)
        if t < (o.minT or 1) then return false end
        if s.L < K.minRelease and s.L < s0.L then return false end
        local p, v = ROPE.letgo(s, 0, 0, kg)        -- the keys end at the tick of the let-go
        local tl, lx, lz = ROPE.cross(p, v, g, gy)
        if tl then
          local vy = v.y + g * tl
          if vy > -(o.safe or 0.27) then
            ent[t] = {pol = pol, t = t, err = sqrt((lx - gx) ^ 2 + (lz - gz) ^ 2), p = p, v = v, tland = tl, vy = vy, u = u, dl = dl, lx = lx, lz = lz}
          end
        end
        return false
      end, o.pause)
      -- a release is only as good as its neighbours: the let-go may be a tick or two off (the rope whips fast at a short length)
      local R = o.robust or K.robust
      local cands = {}
      for t, c in pairs(ent) do
        local rob = c.err
        for d = -R, R do
          local n = ent[t + d]
          if not n then rob = nil break end
          if n.err > rob then rob = n.err end
        end
        if rob then
          c.rob = rob
          cands[#cands + 1] = c
        end
      end
      for _, c in ipairs(cands) do c.err0, c.err = c.err, c.rob end
      table.sort(cands, function(a, b)
        local ca, cb = a.err + K.timeCost * a.t, b.err + K.timeCost * b.t
        if ca ~= cb then return ca < cb end
        return a.t < b.t
      end)
      -- the best `per` releases of the policy, at least 8 ticks apart (other passes of the swing)
      local took = {}
      for _, c in ipairs(cands) do
        if #took >= (o.per or 1) then break end
        local near = false
        for _, x in ipairs(took) do if math.abs(x.t - c.t) < 8 then near = true break end end
        if not near then
          took[#took + 1] = c
          out[#out + 1] = c
        end
      end
    end
    table.sort(out, function(a, b)
      local ca, cb = a.err + K.timeCost * a.t, b.err + K.timeCost * b.t
      if math.abs(ca - cb) > 0.5 then return ca < cb end
      return a.t < b.t
    end)
    for i = #out, keep + 1, -1 do out[i] = nil end
    return out
  end

  -- The keys of a policy and a release as steps for wum.pilot.sequence: {input, at = tick, ticks = n}. Tick 0 is the call.
  -- noRelease: only the keys of ticks 0 .. t - 1 (a first part of the plan).
  function ROPE.script(s0, pol, kg, t, noRelease)
    local open, out = {}, {}
    local function key(name, i)
      local c = open[name]
      if c and c.at + c.ticks == i then
        c.ticks = c.ticks + 1
      else
        c = {name, at = i, ticks = 1}
        open[name] = c
        out[#out + 1] = c
      end
    end
    local s = ROPE.copy(s0)
    for i = 0, t - 1 do
      local u, dl = inputs(pol, i, s)
      if u > 0 then key("RopeForward", i) elseif u < 0 then key("RopeBackward", i) end
      if dl < 0 then key("RopeShorten", i) end
      ROPE.step(s, u, dl, kg)
    end
    if not noRelease then out[#out + 1] = {"FireUtil", at = t, ticks = 3} end
    return out
  end

  -- ---------------------------------------------------------------- checks against the land (queries)
  -- Where a release lands, by the game's own sweep: {x, y, z, t (ms), vn (speed into the land, units per ms), vy}; nil when the flight
  -- meets no land (the sea).
  function ROPE.land(world, p, v, g)
    local hit = world.sweep(p, v, {x = 0, y = g, z = 0}, 10000)
    if not hit then return nil end
    local vy = v.y + g * hit.t
    local nx, ny, nz = 0, 1, 0
    local t, ax, ay, az = world.ray(hit.x, hit.y + 12, hit.z, hit.x, hit.y - 12, hit.z)
    if t and ay and ay > 0.2 then nx, ny, nz = ax, ay, az end
    local vn = -(v.x * nx + vy * ny + v.z * nz)
    return {x = hit.x, y = hit.y, z = hit.z, t = hit.t, vn = vn, vy = vy, ny = ny}
  end

  -- Whether the swing of a plan is free of land: the worm's way (a ray between places every `every` ticks, 9 units over the feet)
  -- and the rope's line. Returns true, or false, the tick it is blocked at and what blocks it ("way", "ground" or "rope").
  function ROPE.clear(world, s0, pol, kg, t, every)
    every = every or 6
    local s = ROPE.copy(s0)
    local last = ROPE.where(s)
    for i = 0, t do
      local u, dl = inputs(pol, i, s)
      if i > 0 and (i % every == 0 or i == t) then
        local p = ROPE.where(s)
        if world.ray(last.x, last.y + 9, last.z, p.x, p.y + 9, p.z) then return false, i, "way" end
        -- a worm on the ground is not hanging: the pump does nothing and the swing the model plans never happens
        if i >= 12 and not pol.short and world.ray(p.x, p.y + 9, p.z, p.x, p.y - 8, p.z) then return false, i, "ground" end
        if (i // every) % 2 == 0 then      -- the rope: from the worm to the anchor; land in its last units is the anchor's own
          local dx, dy, dz = s.ax - p.x, s.ay - p.y - 9, s.az - p.z
          local l = sqrt(dx * dx + dy * dy + dz * dz)
          if l > 20 then
            local h = world.ray(p.x, p.y + 9, p.z, s.ax, s.ay, s.az)
            if h and h * l < l - 12 then return false, i, "rope" end
          end
        end
        last = p
      end
      ROPE.step(s, u, dl, kg)
    end
    return true
  end

  -- How far the swing of a policy stays clear of land (ROPE.clear's tests, every `every` ticks, up to maxT): the last tick that is
  -- known clear, and what blocks it after that (nil when nothing does).
  function ROPE.reach(world, s0, pol, kg, maxT, every)
    every = every or 6
    local s = ROPE.copy(s0)
    local last = ROPE.where(s)
    local good = 0
    for i = 0, maxT do
      local u, dl = inputs(pol, i, s)
      if i > 0 and i % every == 0 then
        local p = ROPE.where(s)
        if world.ray(last.x, last.y + 9, last.z, p.x, p.y + 9, p.z) then return good, "way" end
        if i >= 12 and not pol.short and world.ray(p.x, p.y + 9, p.z, p.x, p.y - 8, p.z) then return good, "ground" end
        if (i // every) % 2 == 0 then
          local dx, dy, dz = s.ax - p.x, s.ay - p.y - 9, s.az - p.z
          local l = sqrt(dx * dx + dy * dy + dz * dz)
          if l > 20 then
            local h = world.ray(p.x, p.y + 9, p.z, s.ax, s.ay, s.az)
            if h and h * l < l - 12 then return good, "rope" end
          end
        end
        last = p
        good = i
      end
      ROPE.step(s, u, dl, kg)
    end
    return maxT
  end

  -- ---------------------------------------------------------------- planning a rope to a place
  local COARSE = ROPE.COARSE
  local function yawTo(a, b) return atan(b.x - a.x, b.z - a.z) end

  -- The hooks along the bearing to goal that can get a worm there, best first: {pitch, yaw, err, t, pol, p, v, s0}. o: pitches (a
  -- list; else a scan of the whole aim), pols, maxT, safe, dyaw (a turn off the bearing), extra (more free ticks before the
  -- first key: the plan's own delay), keep.
  function ROPE.plan(world, feet, goal, o)
    o = o or {}
    local g = world.gravity or K.g
    local kg = kgOf(g)
    local yaw = (o.yaw or yawTo(feet, goal)) + (o.dyaw or 0)
    local pitches = o.pitches
    if not pitches then
      pitches = {}
      for p = 0.05, 1.5, 0.07 do pitches[#pitches + 1] = p end
    end
    local list = {}
    for _, pitch in ipairs(pitches) do
      local s = ROPE.hook(world, feet, yaw, pitch)
      if s then
        local f = ROPE.free(s, K.lag + (o.extra or 0), kg)
        for _, c in ipairs(ROPE.search(f, goal, {kg = kg, g = g, maxT = o.maxT or 500, pols = o.pols or COARSE, pause = world.pause,
          keep = 1, safe = o.safe, minT = o.minT})) do
          c.pitch, c.yaw, c.s0, c.hook = pitch, yaw, f, s
          list[#list + 1] = c
        end
      end
    end
    table.sort(list, function(a, b)
      if math.abs(a.err - b.err) > 0.5 then return a.err < b.err end
      return a.pitch < b.pitch
    end)
    return list
  end

  -- The plan for goal made precise: the best coarse hooks again with every policy and a finer aim, then the land checks (the
  -- landing by the game's sweep, the swing clear of land). Returns the best that passes, with .land, or nil and why.
  function ROPE.best(world, feet, goal, o)
    o = o or {}
    local g = world.gravity or K.g
    local kg = kgOf(g)
    local safe = o.safe or 0.27
    local coarse = o.coarse or ROPE.plan(world, feet, goal, {pols = COARSE, safe = safe, extra = o.extra, pitches = o.pitches, yaw = o.yaw,
      dyaw = o.dyaw, maxT = o.maxT})
    if #coarse == 0 then return nil, "no swing" end
    local seen, picks = {}, {}
    for _, c in ipairs(coarse) do
      local key = math.floor(c.pitch / 0.14)
      if not seen[key] and #picks < (o.top or 3) then
        seen[key] = true
        picks[#picks + 1] = c.pitch
      end
    end
    local fine = {}
    for _, pitch in ipairs(picks) do
      local list = {}
      for d = -0.04, 0.04, 0.02 do list[#list + 1] = pitch + d end
      for _, c in ipairs(ROPE.plan(world, feet, goal, {pitches = list, pols = ROPE.POLICIES, safe = safe, extra = o.extra, yaw = o.yaw,
        dyaw = o.dyaw, maxT = o.maxT or 600})) do
        fine[#fine + 1] = c
      end
    end
    table.sort(fine, function(a, b) return a.err < b.err end)
    local why = "no landing"
    for i = 1, math.min(#fine, o.tries or 6) do
      local c = fine[i]
      local land = ROPE.land(world, c.p, c.v, g)
      if land and land.vn <= safe + 0.03 and land.y > (world.water or -1e9) + 20 then
        local ok, at = ROPE.clear(world, c.s0, c.pol, kg, c.t, o.every)
        if ok then
          c.land = land
          c.miss = sqrt((land.x - goal.x) ^ 2 + (land.z - goal.z) ^ 2)
          if c.miss < (o.tol or 40) then return c end
          why = "sweep lands " .. string.format("%.0f", c.miss) .. " from the goal"
        else
          why = "swing blocked at tick " .. tostring(at)
        end
      elseif land then
        why = "landing too hard or low"
      end
    end
    return nil, why
  end

  -- ---------------------------------------------------------------- stances (the planner's part)
  local BANDS = {110, 190, 270}
  local PUMPS = ROPE.COARSE

  -- Whether this worm may be offered the rope.
  local function available(world)
    return world.nav ~= nil and (world.ammo.kUtilityNinjaRope or 0) ~= 0 and not world.me.anchored
  end
  ROPE.available = available

  -- The rope's places for the planner: appended to `out` (MOVE.extra). Each is a stance {kind = "rope", pos, ms, dist, node, rope}.
  function ROPE.stances(world, lv, out)
    ROPE.last = {avail = available(world) and true or false, rope = world.ammo.kUtilityNinjaRope, nav = world.nav ~= nil}
    if not available(world) then return end
    local maxMs = world.turnMs - lv.movement.reserveSec * 1000
    if world.clock then maxMs = math.min(maxMs, world.clock / 3) end
    if maxMs < 9000 then return end
    local want = math.max(1, lv.search.stances // 3)
    -- The queries here are not the shots' (the work budget is for those): they are not counted, and are few (about 300).
    local limit, work = world.limit, world.work
    world.limit = nil
    local ok, err = pcall(ROPE.offer, world, lv, out, want, maxMs)
    world.limit, world.work = limit, work
    if not ok then error(err, 0) end
  end

  function ROPE.offer(world, lv, out, want, maxMs)
    local g = world.gravity or K.g
    local kg = kgOf(g)
    local feet = world.me.pos
    local safe = lv.movement.fallRisk <= 0 and 0.4 or 0.5
    -- 1. what each hook could carry the worm to, without a land query beyond the hook's own: the first tick that gets a band
    local found = {}
    local stat = ROPE.last
    stat.hooks, stat.ms = 0, maxMs
    for yi = 0, 23 do
      local yaw = yi * math.pi / 12
      local ux, uz = sin(yaw), cos(yaw)
      for _, pitch in ipairs{0.2, 0.4, 0.6, 0.8, 1.0, 1.2, 1.4} do
        local s = ROPE.hook(world, feet, yaw, pitch)
        if s then
          stat.hooks = stat.hooks + 1
          local f = ROPE.free(s, K.lag, kg)
          for _, pol in ipairs(PUMPS) do
            local got = {}
            ROPE.run(f, pol, kg, 450, function(t, st, u, dl)
              if t < 20 then return false end
              local p, v = ROPE.letgo(st, 0, 0, kg)
              local tl, lx, lz = ROPE.cross(p, v, g, feet.y)
              if tl and v.y + g * tl > -safe then
                local d = (lx - feet.x) * ux + (lz - feet.z) * uz
                for bi, b in ipairs(BANDS) do
                  if not got[bi] and d >= b and d < b + 50 then
                    got[bi] = true
                    found[#found + 1] = {yaw = yaw, pitch = pitch, pol = pol, t = t, d = d, f = f, p = p, v = v, key = math.abs(d - 190)}
                  end
                end
              end
              return false
            end, world.pause)
          end
        end
      end
    end
    -- 2. the nearest to the middle band of each bearing first, then the checks with the land
    table.sort(found, function(a, b)
      if a.key ~= b.key then return a.key < b.key end
      if a.yaw ~= b.yaw then return a.yaw < b.yaw end
      return a.pitch < b.pitch
    end)
    local took, usedYaw, tries = 0, {}, 0
    stat.found = #found
    local cell = world.nav.cell
    local cut = {}                     -- hook and policy -> the tick its swing was found blocked at
    local function pass(c)
      if usedYaw[c.yaw] then return false end
      local key = c.yaw .. ":" .. c.pitch .. ":" .. (c.pol.short or 0) .. ":" .. c.pol.n
      if cut[key] and c.t >= cut[key] then return false, true end
      local land = ROPE.land(world, c.p, c.v, g)
      if not land then stat.noland = (stat.noland or 0) + 1 return false end
      if land.vn > safe + 0.03 or land.y <= world.water + 20 then stat.hard = (stat.hard or 0) + 1 return false end
      local pos = PHYS.v(land.x, land.y, land.z)
      for _, st in ipairs(out) do
        if PHYS.dist(st.pos, pos) < 1.5 * cell then return false end
      end
      local okc, at = ROPE.clear(world, c.f, c.pol, kg, c.t, 6)
      if not okc then
        stat.blocked = (stat.blocked or 0) + 1
        cut[key] = math.max(0, (at or 0) - 6)
        return false
      end
      local node = NAV.nearest(world.nav, pos, world.pause)
      if not node then stat.nonode = (stat.nonode or 0) + 1 return false end
      local ms = 700 + (10 + K.lag + c.t) * K.tick + land.t + 1200
      if ms > maxMs then return false end
      usedYaw[c.yaw] = true
      out[#out + 1] = {id = string.format("rope%d_%d", math.floor(c.yaw * 12 / math.pi + 0.5), math.floor(c.pitch * 100)), kind = "rope",
        pos = pos, ms = ms, dist = math.sqrt((pos.x - feet.x) ^ 2 + (pos.z - feet.z) ^ 2), node = node, from = nil,
        rope = {yaw = c.yaw, pitch = c.pitch, pol = c.pol, t = c.t, miss = c.d, land = land}}
      return true
    end
    for _, c in ipairs(found) do
      if took >= want or tries >= 10 * want then break end
      if not usedYaw[c.yaw] then
        local ok, skipped = pass(c)
        if ok then took = took + 1 end
        if not skipped then tries = tries + 1 end
      end
    end
  end

  -- ---------------------------------------------------------------- playing it
  local ITEM = "kUtilityNinjaRope"
  local pending                  -- the ropers whose health is read at the next turn (a fall's damage comes at the turn's end)
  -- a number that is not one (nan, inf) is written as text: the encoder takes none
  local function clean(v)
    if type(v) == "number" then
      if v ~= v then return "nan" elseif v == math.huge then return "inf" elseif v == -math.huge then return "-inf" end
    elseif type(v) == "table" then
      local o = {}
      for k, x in pairs(v) do o[k] = clean(x) end
      return o
    end
    return v
  end
  local function jline(tag, t) U.log("info", tag .. ": " .. tostring(wum.json.encode(clean(t)))) end
  local function fixed(x, n) return x and tonumber(string.format("%." .. (n or 1) .. "f", x)) or nil end

  local function utility()
    local u = wum.game.utility and wum.game.utility()
    if u and u.kind == "rope" then return u end
  end
  local function hanging()
    local u = utility()
    if u and (u.hook == "land" or u.hook == "object") then return u end
  end
  local function stateOf(u, yaw)
    return {ax = u.anchor.x, ay = u.anchor.y, az = u.anchor.z, yaw = yaw, L = u.length, th = u.angle, om = u.spin}
  end

  -- Lets go now. A worm that has only just attached is as good as on the ground.
  local function dropNow(T)
    local ok, why = EXEC.call(T, "let go", "hold", {"FireUtil"}, 3)
    EXEC.wait(6000, function() return EXEC.still(T) end)
    return ok, why
  end

  function ROPE.go(T, stance, untilMs)
    T.moves = T.moves or {walk = 0, jumps = 0, backflips = 0, falls = 0, fallHeight = 0, crates = 0, seenJumps = 0, seenFlips = 0, reroutes = 0}
    T.did = T.did or {}
    local lv = T.lv
    local rec = {turn = T.index, team = T.team, level = T.level, worm = T.worm, stance = stance.id, goal = {x = fixed(stance.pos.x), y = fixed(stance.pos.y),
      z = fixed(stance.pos.z)}, shots = 0}
    local me0 = EXEC.me(T)
    rec.from = {x = fixed(me0.pos.x), y = fixed(me0.pos.y), z = fixed(me0.pos.z)}
    rec.hp0, rec.t0 = me0.health, EXEC.ms()
    local function out(ok, why)
      rec.ok, rec.why = ok and true or false, why
      rec.ms = EXEC.ms() - rec.t0
      jline("rope", rec)
      return ok, why
    end
    local ok, why = EXEC.take(T, ITEM)
    if not ok then return out(false, why) end
    local attached
    for attempt = 1, 2 do
      local world = PHYS.world()
      if not world then return out(false, "no world") end
      local me = EXEC.me(T)
      local r = stance.rope or {}
      local c
      if r.yaw and r.pitch and attempt == 1 and PHYS.dist(me.pos, me0.pos) < 2 then
        -- the stance's own hook: its swing was checked against the land when it was offered (the swing itself is planned again
        -- once it hangs)
        c = {yaw = r.yaw, pitch = r.pitch}
        rec.plan = {yaw = fixed(c.yaw, 4), pitch = fixed(c.pitch, 4), t = r.t, pol = r.pol and r.pol.n, short = r.pol and r.pol.short, from = "stance"}
      else
        local why2
        c, why2 = ROPE.best(world, me.pos, stance.pos, {tol = 60, safe = lv.movement.fallRisk <= 0 and 0.4 or 0.5})
        if not c then return out(false, "no plan: " .. tostring(why2)) end
        rec.plan = {yaw = fixed(c.yaw, 4), pitch = fixed(c.pitch, 4), t = c.t, err = fixed(c.err), pol = c.pol.n, short = c.pol.short, miss = fixed(c.miss),
          vn = fixed(c.land.vn, 3), land = {x = fixed(c.land.x), y = fixed(c.land.y), z = fixed(c.land.z)}}
      end
      -- the level's hand: an error in the aim of the hook
      local sigma = lv.error.rope * SKILL.ANGLE
      local yaw, pitch = c.yaw, c.pitch
      if sigma > 0 and not (EXEC.switches().exact) then
        yaw = yaw + SKILL.normal(T.hand) * sigma
        pitch = math.max(K.aimMin, math.min(K.aimMax, pitch + SKILL.normal(T.hand) * sigma))
      end
      ok, why = EXEC.call(T, string.format("rope aim %.4f %.4f", yaw, pitch), "aim", {yaw = yaw, pitch = pitch, tol = 0.001})
      if not ok then return out(false, why) end
      EXEC.wait(2000, function() return EXEC.still(T) end)
      EXEC.sleep(SKILL.beforeFire(lv, T.pace))
      me = EXEC.me(T)
      rec.aimed = {yaw = fixed(me.yaw, 4), pitch = fixed(me.aim, 4)}
      ok, why = EXEC.call(T, "hook", "hold", {"FireUtil"}, 3)
      if not ok then return out(false, why) end
      rec.shots = rec.shots + 1
      local t0 = EXEC.ms()
      EXEC.wait(1500, function()
        local u = utility()
        return u and (u.hook == "land" or u.hook == "object" or (u.hook == "idle" and EXEC.ms() - t0 > 200))
      end)
      attached = hanging()
      if attached then
        rec.hookYaw, rec.attachAt = me.yaw, EXEC.ms() - t0
        local m = ROPE.hook(world, me.pos, me.yaw, me.aim)
        if m and attached.anchor then
          rec.anchor = {dx = fixed(attached.anchor.x - m.ax, 2), dy = fixed(attached.anchor.y - m.ay, 2), dz = fixed(attached.anchor.z - m.az, 2),
            dL = fixed(attached.length - m.L, 2), dth = fixed(attached.angle - m.th, 4)}
        end
        break
      end
      T.did[#T.did + 1] = "hook missed"
    end
    if not attached then return out(false, "no-attach") end
    if attached.hook == "object" then
      dropNow(T)
      return out(false, "object")
    end
    T.moves.rope = (T.moves.rope or 0) + 1
    return ROPE.swing(T, stance, untilMs, rec, out)
  end

  local FREE = {n = 0, from = 0}

  -- Hanging at the anchor: the swing, the let-go, the landing. `out` closes the record.
  --
  -- A closed loop (receding horizon): the formula is exact only while the worm touches nothing, and a worm that has just
  -- attached stands on the land (a shorten can be refused, a pump does nothing, the hull bounces). So the plan is made from the
  -- state the game shows, only its first part is played (the lift, or up to a second of pumping), and the plan is made again from
  -- the state that part left. Only a let-go that is near (ROPE.K.near ticks) is sent with the keys before it.
  function ROPE.swing(T, stance, untilMs, rec, out)
    local lv = T.lv
    local goal = stance.pos
    local world = PHYS.world()
    if not world then return out(false, "no world") end
    local g = world.gravity or K.g
    local kg = kgOf(g)
    local safe = lv.movement.fallRisk <= 0 and 0.4 or 0.5
    local u0 = hanging()
    if not u0 then return out(false, "gone") end
    local yaw = rec.hookYaw
    local s0 = stateOf(u0, yaw)
    local me = EXEC.me(T)
    local snap = PHYS.dist(ROPE.where(s0), me.pos)
    rec.snap, rec.state0 = fixed(snap), {th = fixed(s0.th, 5), om = fixed(s0.om, 7), L = fixed(s0.L, 3)}
    if snap > 25 then
      dropNow(T)
      return out(false, "state mismatch")
    end
    local diag = {}
    rec.diag, rec.parts = diag, {}
    local noShort = false
    local planTicks = 45              -- ticks a plan takes to make (measured, for the next)
    local tr = EXEC.switches().trace and {} or nil
    local trSteps = {}
    if tr then
      EXEC.tap = function()
        local w = EXEC.me(T)
        local uu = utility()
        tr[#tr + 1] = {wum.game.tick(), uu and fixed(uu.angle, 6) or 0, uu and fixed(uu.spin, 8) or 0, uu and fixed(uu.length, 3) or 0,
          fixed(w.pos.x, 3), fixed(w.pos.y, 3), fixed(w.pos.z, 3), w.physicsState or 0}
      end
    end
    local function closeTrace()
      EXEC.tap = nil
      if tr then jline("rope-trace", {turn = T.index, steps = trSteps, rows = tr}) end
    end
    local function ticksLeft() return (untilMs - EXEC.ms()) // K.tick - 60 end

    -- The plan from state f (inputs from its first tick): the best of the policies by the formula, landed by the game's sweep, its
    -- swing clear of land; the aim moves by the sweep's miss (up to 3 rounds). Returns the plan with .land, .miss, .aim or nil, why.
    local function planFrom(f)
      local maxT = math.min(700, ticksLeft())
      if maxT < 20 then return nil, "no time" end
      local pols = ROPE.policiesFor(f, noShort)
      -- each policy only as far as its swing stays clear of land: the releases searched are all on a free swing
      local limits = {}
      for _, pol in ipairs(pols) do
        local r, kind = ROPE.reach(world, f, pol, kg, maxT, 6)
        limits[pol] = r - K.robust
        if kind then diag[kind] = (diag[kind] or 0) + 1 end
      end
      local chosen, aim, any = nil, goal, false
      -- the landing of a let-go at tick t of the policy, by the game's sweep (nil: the sea)
      local function landAt(pol, t)
        local x = ROPE.copy(f)
        for i = 0, t - 1 do
          local u, dl = ROPE.inputs(pol, i, x)
          ROPE.step(x, u, dl, kg)
        end
        local p, v = ROPE.letgo(x, 0, 0, kg)
        return ROPE.land(world, p, v, g)
      end
      for round = 1, 3 do
        -- several passes of each policy's swing, ranked by the formula at the goal's height; then the best 40 landed by the sweep
        local list = ROPE.search(f, aim, {kg = kg, g = g, maxT = maxT, pols = pols, pause = world.pause, keep = 40, per = 4, safe = safe,
          limits = limits})
        diag.found = (diag.found or 0) + #list
        if #list > 0 then any = true end
        local rbest
        local landed = {}
        for _, c in ipairs(list) do
          local land = ROPE.land(world, c.p, c.v, g)
          if not land then
            diag.noland = (diag.noland or 0) + 1
          elseif land.vn > safe + 0.03 or land.y <= (world.water or -1e9) + 20 then
            diag.hard = (diag.hard or 0) + 1
            diag.vn = fixed(land.vn, 3)
          else
            local ok, at, kind = ROPE.clear(world, f, c.pol, kg, c.t, 6)
            if not ok then
              diag.blocked = (diag.blocked or 0) + 1
              diag.at = at
              diag[kind or "?"] = (diag[kind or "?"] or 0) + 1
            else
              c.land = land
              c.miss = sqrt((land.x - goal.x) ^ 2 + (land.z - goal.z) ^ 2)
              c.aim = aim
              c.limit = limits[c.pol]
              landed[#landed + 1] = c
            end
          end
        end
        -- the best few by the sweep, each as good as its neighbours a tick either side (by the sweep too)
        table.sort(landed, function(a, b) return a.miss + K.timeCost * a.t < b.miss + K.timeCost * b.t end)
        for i = 1, math.min(5, #landed) do
          local c = landed[i]
          local worst = c.miss
          for _, d in ipairs{-1, 1} do
            local l2 = c.t + d >= 1 and landAt(c.pol, c.t + d)
            local m2 = l2 and sqrt((l2.x - goal.x) ^ 2 + (l2.z - goal.z) ^ 2) or 1e9
            if m2 > worst then worst = m2 end
          end
          c.robMiss = worst
          if not rbest or worst + K.timeCost * c.t < rbest.robMiss + K.timeCost * rbest.t then rbest = c end
        end
        if rbest and (not chosen or rbest.robMiss < chosen.robMiss) then chosen = rbest end
        if not rbest or chosen.robMiss < 6 then break end
        aim = {x = aim.x + (goal.x - rbest.land.x), y = aim.y, z = aim.z + (goal.z - rbest.land.z)}
      end
      if chosen and (chosen.miss >= K.maxPlanMiss or chosen.robMiss >= 3 * K.maxPlanMiss) then
        diag.far = fixed(chosen.miss)
        chosen = nil
      end
      if not chosen and not diag.own and stance.rope and stance.rope.pol then
        -- what the stance's own policy does from here (for the log)
        local c = ROPE.search(f, goal, {kg = kg, g = g, maxT = maxT, pols = {stance.rope.pol}, keep = 1, safe = safe, robust = 0})[1]
        if c then
          local land = ROPE.land(world, c.p, c.v, g)
          local ok, at, kind = ROPE.clear(world, f, c.pol, kg, c.t, 6)
          diag.own = {t = c.t, want = stance.rope.t, err = fixed(c.err), ok = ok, at = at, kind = kind, vn = land and fixed(land.vn, 3),
            miss = land and fixed(sqrt((land.x - goal.x) ^ 2 + (land.z - goal.z) ^ 2))}
        else
          diag.own = {none = true}
        end
      end
      if not chosen then return nil, any and "no safe landing" or "no swing" end
      return chosen
    end

    local sent, why0 = false, nil
    for part = 1, 10 do
      if ticksLeft() < 30 then why0 = "no time" break end
      local u = hanging()
      if not u then why0 = "gone" break end
      -- 1. the plan, from where the state will be when the search is done (it takes a few frames; the start is refreshed below)
      -- the plan is for the state D ticks ahead (the search takes about that long; no key is held meanwhile, so the formula knows
      -- that state), and it is sent at exactly that tick when the search is done in time
      local tickPlan = wum.game.tick()
      local sNow = stateOf(u, yaw)
      local D = planTicks
      -- only while the free swing is clear of land: a worm that touches it (as one does when it has just hooked) bounces, and the
      -- formula does not know where it is after that
      local contact = ROPE.reach(world, sNow, FREE, kg, K.lag + D, 3) < K.lag + D
      if contact then D = 3 end
      local fP = ROPE.free(sNow, K.lag + D, kg)
      local chosen, why = planFrom(fP)
      if not chosen then why0 = why break end
      local took = wum.game.tick() - tickPlan
      planTicks = math.max(6, math.min(150, math.floor(took * 1.3) + 4))
      while wum.game.tick() < tickPlan + D do EXEC.frame() end
      -- 2. read the state afresh and send in the same frame, so that the keys start at a known tick
      local done
      for try = 1, 3 do
        u = hanging()
        if not u then break end
        local tick = wum.game.tick()
        local f2 = ROPE.free(stateOf(u, yaw), K.lag, kg)
        local best
        if tick == tickPlan + D and math.abs(f2.th - fP.th) < 2e-3 and math.abs(f2.om - fP.om) < 2e-4 and math.abs(f2.L - fP.L) < 0.5 then
          best, f2 = chosen, fP            -- on time: the plan as it was made
        else
          -- late: the same pass of the swing as the plan's (its let-go tick less the ticks gone since; a worm held by the land, as one
          -- that has just hooked, has not moved on meanwhile)
          local expect = contact and chosen.t or chosen.t - (tick - tickPlan - D)
          best = expect >= 1 and ROPE.search(f2, chosen.aim or goal, {kg = kg, g = g, maxT = math.min(expect + 8, ticksLeft()), minT = math.max(1, expect - 8),
            pols = {chosen.pol}, keep = 1, safe = safe})[1]
        end
        local bland = best and ROPE.land(world, best.p, best.v, g)
        if bland and sqrt((bland.x - goal.x) ^ 2 + (bland.z - goal.z) ^ 2) > chosen.miss + 12 then best = nil end
        if best and best.err <= math.max(chosen.err + 10, 14) then
          local pr = {part = part, tick = tick, late = tick - tickPlan - D, took = took, contact = contact, t = best.t, pol = best.pol.n, short = best.pol.short, err = fixed(best.err), miss = fixed(chosen.miss),
            L = fixed(f2.L, 1), th = fixed(f2.th, 4), om = fixed(f2.om, 6)}
          rec.parts[#rec.parts + 1] = pr
          local steps, chunk
          if best.t <= K.near then
            local t = best.t
            local sigma = lv.error.rope * K.releaseJitter
            if sigma > 0 and not EXEC.switches().exact then t = math.max(1, math.floor(t + SKILL.normal(T.hand) * sigma + 0.5)) end
            pr.jit = t - best.t
            steps = ROPE.script(f2, best.pol, kg, t)
            rec.swing = {pol = best.pol.n, short = best.pol.short, t = best.t, err = fixed(best.err), miss = fixed(chosen.miss), vn = fixed(chosen.land.vn, 3),
              land = {x = fixed(chosen.land.x), y = fixed(chosen.land.y), z = fixed(chosen.land.z)}, parts = part}
            rec.sent = {tick = tick, t = best.t, jit = pr.jit, pol = best.pol.n, err = fixed(best.err), steps = #steps, try = try, part = part}
          else
            -- only the first part: the lift (a shorten is often refused or slowed by the land), or up to 60 ticks of the rest
            chunk = best.pol.short and math.min(best.pol.short, best.t - 20) or math.min(60, best.t - K.near + 15)
            steps = ROPE.script(f2, best.pol, kg, chunk, true)
            pr.chunk = chunk
          end
          for _, st in ipairs(steps) do trSteps[#trSteps + 1] = st[1] .. "@" .. (tick + st.at) .. "+" .. st.ticks end
          local L0 = u.length
          if #steps == 0 then
            EXEC.sleep(chunk * K.tick)
          else
            local ok, why = EXEC.call(T, "swing " .. #steps, "sequence", steps)
            pr.call = ok and "ok" or tostring(why)
            if not ok then
              if why == "turn-ended" or why == "time" then closeTrace() return out(false, why) end
              break
            end
          end
          if chunk then
            local u2 = hanging()
            if u2 and best.pol.short then
              local want = math.min(best.pol.short, chunk) * K.short
              pr.lifted = fixed(L0 - u2.length, 1)
              if L0 - u2.length < want / 2 then noShort = true end
            end
            done = "part"
          else
            done = "sent"
          end
          break
        end
        EXEC.frame()
      end
      if done == "sent" then sent = true break end
      if not done then why0 = why0 or "no start" break end
    end
    if not sent then
      closeTrace()
      if hanging() then dropNow(T) end
      return out(false, why0 or "no let-go")
    end
    local okw, err = pcall(EXEC.wait, 20000, function() return EXEC.still(T) end)
    closeTrace()
    if not okw then
      rec.dead = true
      out(false, "dead")
      error(err, 0)
    end
    local w = EXEC.me(T)
    rec.land = {x = fixed(w.pos.x), y = fixed(w.pos.y), z = fixed(w.pos.z)}
    rec.miss, rec.miss3 = fixed(sqrt((w.pos.x - goal.x) ^ 2 + (w.pos.z - goal.z) ^ 2)), fixed(PHYS.dist(w.pos, goal))
    if rec.swing then
      rec.sweepMiss = fixed(sqrt((w.pos.x - rec.swing.land.x) ^ 2 + (w.pos.z - rec.swing.land.z) ^ 2))
    end
    rec.hp1 = w.health
    pending = pending or {}
    pending[#pending + 1] = {slot = T.worm, hp = rec.hp0, team = T.team, turn = T.index, level = T.level}
    if stance.cratePos and EXEC.fetch then EXEC.fetch(T, stance.cratePos, untilMs) end
    return out(true)
  end

  -- At the next turn: what a rope trip cost (a fall's damage comes at the turn's end).
  U.on("melange.turn", function()
    local list = pending
    pending = nil
    if not list then return end
    local now = {}
    for _, w in ipairs(wum.game.worms() or {}) do now[w.slot] = w end
    for _, h in ipairs(list) do
      local w = now[h.slot]
      jline("rope-after", {team = h.team, turn = h.turn, level = h.level, worm = h.slot, hpBefore = h.hp, hpNow = w and w.health, alive = w and w.alive})
    end
  end)
  U.on("melange.match.start", function() pending = nil end)
  U.on("melange.match.end", function() pending = nil end)

  -- ---------------------------------------------------------------- the item as a family model (a forced use)
  local FORCED = 10000
  local function forced(ctx, item) return ctx.force.weapon ~= nil and (ctx.force.weapon == item.name or ctx.force.weapon == item.k.key) end
  local function bestStance(ctx)
    local best
    for _, s in ipairs(ctx.stances) do
      if s.kind == "rope" and (not best or s.worth > best.worth) then best = s end
    end
    return best
  end
  ROPE.model = {
    targets = function(ctx) return {{id = "self", slot = ctx.me.slot, pos = ctx.me.pos}} end,
    estimate = function(ctx, item) return forced(ctx, item) and bestStance(ctx) and FORCED or nil end,
    solve = function(ctx, stance, item)
      local dest = stance.kind == "here" and forced(ctx, item) and bestStance(ctx)
      if not dest then return {} end
      return {{how = "rope", dest = dest, pos = dest.pos, rows = {}, flat = FORCED, continues = true}}
    end,
    exec = function(T, plan)
      local left = (wum.game.match() or {}).turnMsLeft or 0
      local ok, why = ROPE.go(T, plan.option.dest, EXEC.ms() + math.max(0, left - 1500))
      if not ok then return nil, why end
      return nil, "continue"
    end,
  }
  FAMILY.register("rope", ROPE.model)

  -- ---------------------------------------------------------------- joining the rest
  MOVE.extra(function(world, lv, out)
    ROPE.stances(world, lv, out)
  end)
  local walkGo = EXEC.go
  function EXEC.go(T, stance, untilMs)
    if stance.kind == "rope" then return ROPE.go(T, stance, untilMs) end
    return walkGo(T, stance, untilMs)
  end

  -- A test turn that only goes to one of the places the level could rope to: MENTAT_TEST.exec{rope = {seed = n, min = 100,
  -- max = 300, count = 24}}. One line "rope: {json}" for each (ROPE.go's), "rope-after: {json}" at the next turn.
  function EXEC.ropeTurn(T, s)
    local t0 = EXEC.ms()
    while not wum.pilot.available() do
      if not T.readied and EXEC.ms() - t0 >= 600 then T.readied = wum.pilot.ready() end
      EXEC.sleep(20)
    end
    T.start = EXEC.ms()
    for _ = 1, 600 do
      if NAV.graph then break end
      NAV.step()
      EXEC.sleep(20)
    end
    local world = WORLD.capture()
    local function finish(why)
      if why then jline("rope", {turn = T.index, team = T.team, level = T.level, ok = false, why = why, stat = ROPE.last}) end
      EXEC.call(T, "skip", "skip")
    end
    if not world or not world.nav then return finish("no graph") end
    local lvx = {movement = setmetatable({reserveSec = 5}, {__index = T.lv.movement}),
      search = setmetatable({stances = s.count or 24}, {__index = T.lv.search}), weights = T.lv.weights}
    local list = {}
    ROPE.stances(world, lvx, list)
    local pool = {}
    for _, st in ipairs(list) do
      if st.dist >= (s.min or 100) and st.dist <= (s.max or 300) then pool[#pool + 1] = st end
    end
    if #pool == 0 then return finish("no rope place (" .. #list .. " found)") end
    local r = RAND.new(RAND.seed(s.seed or 1, T.team, T.index, "ropeturn"))
    local st = pool[1 + math.floor(r() * #pool)]
    local left = (wum.game.match() or {}).turnMsLeft or 30000
    EXEC.go(T, st, EXEC.ms() + left - 2000)
    EXEC.wait(5000, function() return EXEC.still(T) end)
    finish(nil)
  end
end
