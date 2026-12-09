-- WALK: the walkers and flyers: Sheep, Super Sheep, Old Woman, Scouser (docs/re/hands-walkers.md in Melange).
-- The Starburst is in src/76_utility.lua.
--
-- Planning: a walk model. A Sheep hops, and no hop can be told in advance, so each launch heading is scored over a few made-up
-- hop sequences (fixed low-discrepancy numbers, nothing random: a plan depends on the snapshot alone). A Super Sheep needs
-- a way past the land, found with rays. An Old Woman or a Scouser walks a line, which the land either allows or does not.
-- Playing: closed loop. The live position of the payload (wum.game.entities) is read every frame: a Sheep or an Old Woman is
-- set off when it is inside the blast radius of its target, or has just passed it, or is stuck; a flyer is steered in short
-- holds; the level's error is an aiming error of the launch and of the flight, and a reaction time.
do
  local P = PHYS
  local KIND = {kWeaponSheep = "sheep", kWeaponSuperSheep = "super", kWeaponOldWoman = "old", kWeaponScouser = "scouser"}
  WALK.KIND = KIND

  -- How far each can get before it expires, and the least that is worth it, in units.
  local RANGE = {sheep = 1100, super = 2600, old = 650, scouser = 500}
  local NEAR = {sheep = 0, super = 560, old = 0, scouser = 0}
  local STEP = {old = 8, scouser = 8}
  -- How far above or below the target its way may end: an Old Woman goes off beside it, a Scouser has to touch it.
  local HEIGHT = {old = 40, scouser = 16}
  -- The share of the blast that a plan counts on, besides what its model says.
  local TRUST = {sheep = 0.9, super = 0.85, old = 0.8, scouser = 0.7}
  local DET = 0.4                 -- a Sheep or an Old Woman is set off inside this share of its radius
  local PASSED = 0.9              -- or, once it has passed its nearest point, inside this share
  local LATENCY = 0.1             -- s a press needs to take effect (the sim stamps it ahead)


  local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end
  local function wrap(a) return (a + math.pi) % (2 * math.pi) - math.pi end
  local function horiz(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  local function kindOf(item)
    local k = item.k
    return KIND[k.base or item.name] or (k.aim == "flyer" and "super") or "sheep"
  end
  WALK.kindOf = kindOf

  -- The container's hop numbers, and the blast's.
  local cache = {}
  function WALK.params(W)
    local c = cache[W.name]
    if c then return c end
    local h = wum.game and wum.game.weapon and wum.game.weapon(W.name)
    local function get(f, d)
      local x = h and h:get(f)
      return type(x) == "number" and x or d
    end
    c = {sh = get("SmallJumpHorizontalSpeed", 0.07), sv0 = get("SmallJumpMinVerticalSpeed", 0.06),
      sv1 = get("SmallJumpMaxVerticalSpeed", 0.08), bh = get("BigJumpHorizontalSpeed", 0.1),
      bv0 = get("BigJumpMinVerticalSpeed", 0.17), bv1 = get("BigJumpMaxVerticalSpeed", 0.22), drop = get("MaxDrop", 80),
      launch = get("BasePower", 0.1), life = get("LifeTime", 30000), speed = get("FlyingSpeed", 0.2)}
    cache[W.name] = c
    return c
  end

  -- ------------------------------------------------------------ the sheep: one walk, hop by hop
  -- The hop from p along (dx, dz): the small one, or the big one where the small one would drop too far, find nothing or land at once.
  -- Returns the landing, the velocity and the sweep's start.
  local function hop(world, H, p, dx, dz, i)
    local a = {x = 0, y = world.gravity, z = 0}
    local from = {x = p.x, y = p.y + 1, z = p.z}
    local v = {x = dx * H.sh, y = H.sv0 + (H.sv1 - H.sv0) * P.halton(i, 2), z = dz * H.sh}
    local hit = world.sweep(from, v, a, 3000)
    if not hit or hit.y < p.y - H.drop or hit.t < 100 then
      v = {x = dx * H.bh, y = H.bv0 + (H.bv1 - H.bv0) * P.halton(i, 3), z = dz * H.bh}
      hit = world.sweep(from, v, a, 3000)
    end
    return hit, v, from, a
  end

  -- One walk of a Sheep from `start` (where the worm stands) along yaw, set off the way the player in the game does (EXEC's rule,
  -- below). Returns {how = "reach" | "sea" | "lost" | "stuck" | "time" | "far", dist, pos, ms}.
  function WALK.sheep(world, H, R, start, yaw, tpos, seed)
    local dx, dz = math.sin(yaw), math.cos(yaw)
    local ahead = 3 + 8 * P.halton(seed, 5)       -- no two walks hop from the same places
    local p = {x = start.x + ahead * dx, y = start.y + 15, z = start.z + ahead * dz}
    local t, best, bestAt, blocked = 0, math.huge, nil, 0
    local det = DET * R
    local out = {how = "time", dist = math.huge}
    local far = horiz(start, tpos) + 250
    for i = 1, 90 do
      local hit, v, from, a
      if i == 1 then                -- thrown level, at its launch speed: off a ledge, it flies on
        local u = H.launch or 0.1
        v, from, a = {x = dx * u, y = 0, z = dz * u}, p, {x = 0, y = world.gravity, z = 0}
        hit = world.sweep(from, v, a, 5000)
      else
        hit, v, from, a = hop(world, H, p, dx, dz, seed + i)
      end
      if not hit then out.how = "lost" break end
      if hit.y < world.water - 5 then out.how = "sea" break end
      -- along the flight, every 100 ms
      local n = math.max(1, math.ceil(hit.t / 100))
      local last
      for s = 1, n do
        local u = math.min(hit.t, s * 100)
        local q = P.at(from, v, a, u)
        local d = P.dist(q, tpos)
        if d < best then best, bestAt = d, q end
        if d <= det then
          return {how = "reach", dist = d, pos = q, ms = t + u}
        end
        if best <= PASSED * R and d >= best + 8 then
          return {how = "reach", dist = best, pos = bestAt, ms = t + u}
        end
        last = q
      end
      local moved = horiz(p, hit)
      p = {x = hit.x, y = hit.y, z = hit.z}
      t = t + hit.t
      blocked = moved < 6 and blocked + 1 or 0
      if blocked >= 3 then out.how = "stuck" break end
      if t >= H.life - 500 then break end
      if horiz(start, p) > far + 400 then out.how = "far" break end
    end
    out.dist, out.pos, out.ms = best, bestAt, t
    if out.how == "time" or out.how == "far" or out.how == "stuck" then
      if best <= PASSED * R then out.how = "reach" end
    end
    return out
  end

  -- ------------------------------------------------------------ walking a line (Old Woman, Scouser)
  -- Whether a walker can go from `start` to the target along the straight line: no steep slope, no hole to the sea.
  -- `high`: how far above or below the target it may end.
  function WALK.line(world, start, tpos, step, high)
    local d = horiz(start, tpos)
    if d < 1 then return math.abs(start.y - tpos.y) <= (high or 40), 0, "height" end
    local n = math.max(1, math.ceil(d / step))
    local ux, uz = (tpos.x - start.x) / d, (tpos.z - start.z) / d
    local y = start.y
    local px, pz = start.x, start.z
    for i = 1, n do
      local x, z = start.x + ux * math.min(d, i * step), start.z + uz * math.min(d, i * step)
      local t, _, up = world.ray(x, y + 40, z, x, y - 140, z)
      if t and t <= 0 then return false, i * step, "steep" end        -- the land is over the worm's head: a wall
      if not t then return false, i * step, "hole" end
      local ny = y + 40 - 180 * t
      if ny < world.water - 5 then return false, i * step, "sea" end
      if ny - y > step * 0.95 or (up and up < 0.72 and ny > y) then return false, i * step, "steep" end
      local top = math.max(y, ny) + 8
      if world.ray(px, top, pz, x, top, z) then return false, i * step, "steep" end       -- something stands in the way
      px, pz, y = x, z, ny
    end
    if math.abs(y - tpos.y) > (high or 40) then return false, d, "height" end
    return true, d
  end

  -- ------------------------------------------------------------ flying
  -- The way a flyer goes: waypoints from where it takes off to the target, found with land rays alone. Straight at the target
  -- when the line is clear, else over an apex (a point above the middle of the way, the lowest of a few that clears the land on
  -- both legs); nil when none does. Legs may not climb or dive steeper than STEEP, for a flyer turns only so fast.
  local STEEP = 0.95
  local APEX = {0, 60, 120, 200, 320, 480}
  local function clear(world, a, b) return world.ray(a.x, a.y, a.z, b.x, b.y, b.z) == nil end
  -- The same for a body: rays beside, above and below the line too, which come in on the line towards b. `low`: how far below.
  local function roomy(world, a, b, low)
    if not clear(world, a, b) then return false end
    local h = math.max(1, horiz(a, b))
    local sx, sz = (b.z - a.z) / h * 14, -(b.x - a.x) / h * 14
    local m = {x = a.x + (b.x - a.x) * 0.85, y = a.y + (b.y - a.y) * 0.85, z = a.z + (b.z - a.z) * 0.85}
    for _, o in ipairs{{sx, 0, sz}, {-sx, 0, -sz}, {0, 12, 0}, {0, -low, 0}} do
      if not clear(world, {x = a.x + o[1], y = a.y + o[2], z = a.z + o[3]},
        {x = m.x + o[1] / 2, y = m.y + o[2] / 2, z = m.z + o[3] / 2}) then return false end
    end
    return true
  end
  local function slope(a, b) return math.atan(b.y - a.y, math.max(1, horiz(a, b))) end

  function WALK.route(world, p0, tpos)
    local goal = {x = tpos.x, y = tpos.y + 6, z = tpos.z}
    local top = {x = p0.x, y = p0.y + 8, z = p0.z}
    if math.abs(slope(top, goal)) < STEEP and roomy(world, top, goal, 4) then return {goal}, "direct" end
    for _, f in ipairs{0.5, 0.35, 0.65} do
      for _, h in ipairs(APEX) do
        local apex = {x = top.x + (goal.x - top.x) * f, y = top.y + (goal.y - top.y) * f + h, z = top.z + (goal.z - top.z) * f}
        if math.abs(slope(top, apex)) < STEEP and math.abs(slope(apex, goal)) < STEEP and roomy(world, top, apex, 4)
          and roomy(world, apex, goal, 4) then
          return {apex, goal}, "apex"
        end
      end
    end
    return nil, "blocked"
  end

  -- The keys for a turn of the heading (psi yaw, theta pitch, radians) toward the desired ones. A flyer's turn is an acceleration
  -- (docs/re/hands-walkers.md: the rate grows by Acceleration each ms while the key is down: yaw 1e-6, pitch 4e-6 rad/ms/ms, so
  -- 1 s of yaw key turns 0.5 rad) and, when the key is let go, the rate dies by 0.85 a tick, which coasts on for about 113 ms of
  -- it. So a key is held while what is left to turn, less the coast and the next step's turn, is more than a dead band. st holds
  -- the last sample, which tells the rates (rad/ms).
  local COAST, STEPMS = 113, 80
  function WALK.control(st, psi, theta, psid, thd, tms, lead)
    local wy, wp = 0, 0
    if st.t and tms > st.t then
      local dt = tms - st.t
      wy, wp = wrap(psi - st.psi) / dt, (theta - st.theta) / dt
    end
    if not st.t or tms - st.t >= 40 then st.psi, st.theta, st.t = psi, theta, tms end
    local c = (lead or 1) * COAST
    local ey = wrap(psid - psi) - wy * (c + STEPMS / 2)
    local ep = (thd - theta) - wp * (c + STEPMS / 2)
    local keys = {}
    if ey > 0.04 then keys[#keys + 1] = "FlyLeft" elseif ey < -0.04 then keys[#keys + 1] = "FlyRight" end
    if ep > 0.03 then keys[#keys + 1] = "FlyClimb" elseif ep < -0.03 then keys[#keys + 1] = "FlyDive" end
    -- far off: a longer hold, for every gap between two holds costs a third of the rate; a small pitch error can wait for it
    local long = math.abs(ey) > 0.4
    if long and keys[2] and math.abs(ep) < 0.1 then keys[2] = nil end
    return #keys > 0 and keys or nil, long and 8 or 4
  end

  -- Whether a walker that heads along yaw would only go round a target by turning to it: it is inside the turning circle.
  local TURN = 34                  -- units: 0.6 units and 0.0175 rad a tick
  function WALK.inside(p, yaw, tp)
    local dx, dz = tp.x - p.x, tp.z - p.z
    local f, l = dx * math.sin(yaw) + dz * math.cos(yaw), math.abs(dx * math.cos(yaw) - dz * math.sin(yaw))
    return f * f + (l - TURN) ^ 2 < (TURN - 2) ^ 2
  end

  -- The desired heading toward a waypoint: yaw and pitch (clamped).
  function WALK.toward(p, wp)
    local dx, dz = wp.x - p.x, wp.z - p.z
    return math.atan(dx, dz), clamp(math.atan(wp.y - p.y, math.max(1, math.sqrt(dx * dx + dz * dz))), -1.1, 1.1)
  end

  -- ------------------------------------------------------------ the family model
  local function worth(ctx, item, rows) return (SCORE.effect(ctx, item, rows, nil, true)) end

  local M = {}

  function M.estimate(ctx, item, target)
    local kind = kindOf(item)
    local d = horiz(ctx.me.pos, target.pos)
    if d > RANGE[kind] or d < NEAR[kind] then return nil end
    local rows = BLAST.at(ctx.world, item.W, target.pos, 0)
    local v = worth(ctx, item, rows)
    return v * TRUST[kind] * (1 - 0.5 * d / RANGE[kind])
  end

  -- What each kind's blast does at a place, scaled by the chance it gets there.
  function M.effects(ctx, c, item, knocks)
    if c.rows then return c.rows end
    local rows = BLAST.at(ctx.world, item.W, c.pos, 0)
    for _, r in ipairs(rows) do
      r.damage = r.damage * c.prob
      r.fall, r.drown = 0, 0
    end
    return rows
  end

  local function bearing(a, b) return math.atan(b.x - a.x, b.z - a.z) end

  local function solveSheep(ctx, stance, item, target, effort, near)
    local world, W = ctx.world, item.W
    local H, R = WALK.params(W), W.damageRadius
    local b = bearing(stance.pos, target.pos)
    local offs, S = {0, -0.08, 0.08, -0.2, 0.2, -0.4, 0.4}, 8
    if effort == "scan" then
      offs, S = {0, -0.15, 0.15}, 2
    elseif effort == "full" and near and near.dyaw then
      offs = {near.dyaw, near.dyaw - 0.05, near.dyaw + 0.05}
    end
    local out = {}
    for _, o in ipairs(offs) do
      local reach, dsum, at, ms = 0, 0, {x = 0, y = 0, z = 0}, 0
      for s = 1, S do
        local r = WALK.sheep(world, H, R, stance.pos, b + o, target.pos, s * 17)
        if r.how == "reach" then
          reach = reach + 1
          at = {x = at.x + r.pos.x, y = at.y + r.pos.y, z = at.z + r.pos.z}
          ms = ms + r.ms
        end
        dsum = dsum + math.min(r.dist, 2 * R)
      end
      if reach / S >= 0.5 then
        out[#out + 1] = {family = "walker", how = "sheep", yaw = b + o, dyaw = o, prob = reach / S * TRUST.sheep,
          pos = {x = at.x / reach, y = at.y / reach, z = at.z / reach}, t = ms / reach, miss = dsum / S}
      end
    end
    table.sort(out, function(a, b2)
      if a.prob ~= b2.prob then return a.prob > b2.prob end
      return math.abs(a.dyaw) < math.abs(b2.dyaw)
    end)
    for i = #out, 4, -1 do out[i] = nil end
    return out
  end

  local function solveLine(ctx, stance, item, target, effort, kind)
    local ok, d = WALK.line(ctx.world, stance.pos, target.pos, effort == "scan" and 16 or STEP[kind], HEIGHT[kind])
    if not ok then return {} end
    local b = bearing(stance.pos, target.pos)
    local ux, uz = math.sin(b), math.cos(b)
    for _, w in ipairs(ctx.world.worms) do             -- another worm in the way would stop it
      local x, z = w.pos.x - stance.pos.x, w.pos.z - stance.pos.z
      local along = x * ux + z * uz
      if w.slot ~= ctx.me.slot and w.slot ~= target.slot and w.alive ~= false and along > 0 and along < d - 5
        and math.abs(x * uz - z * ux) < 16 and math.abs(w.pos.y - stance.pos.y) < 120 then
        return {}
      end
    end
    return {{family = "walker", how = kind, yaw = b, dyaw = 0, prob = TRUST[kind] * (1 - d / 1300), pos = target.pos, t = d / 0.03, miss = 0}}
  end

  -- The yaw a flyer takes off along, nearest the bearing, with the land clear on its first climb (45 degrees up, 200 units);
  -- and the route from there. Returns the yaw offset, the route and its kind.
  local TURNS = {0, 0.4, -0.4, 0.8, -0.8, 1.3, -1.3}
  function WALK.launch(world, p0, b, tpos)
    for _, o in ipairs(TURNS) do
      local dx, dz = math.sin(b + o), math.cos(b + o)
      -- it hops on for about 45 units before it takes off
      local p = {x = p0.x + 45 * dx, y = p0.y + 18, z = p0.z + 45 * dz}
      local up = {x = p.x + 130 * dx, y = p.y + 130, z = p.z + 130 * dz}
      if clear(world, {x = p0.x, y = p0.y + 14, z = p0.z}, p) and roomy(world, p, up, 16) then
        local route, how = WALK.route(world, up, tpos)
        if route then return o, route, how end
      end
    end
  end

  local function solveFlyer(ctx, stance, item, target, effort, kind)
    local b = bearing(stance.pos, target.pos)
    local o, route, how = WALK.launch(ctx.world, stance.pos, b, target.pos)
    if not o then return {} end
    return {{family = "walker", how = kind, yaw = b + o, dyaw = o, prob = TRUST[kind] * (how == "direct" and 1 or 0.9)
      * (math.abs(o) > 0.5 and 0.8 or 1) * (horiz(stance.pos, target.pos) > 900 and 0.8 or 1), pos = target.pos,
      t = horiz(stance.pos, target.pos) / 0.2, miss = 0, route = how}}
  end

  function M.solve(ctx, stance, item, target, effort, near)
    local kind = kindOf(item)
    if kind == "sheep" then return solveSheep(ctx, stance, item, target, effort, near) end
    if kind == "old" or kind == "scouser" then return solveLine(ctx, stance, item, target, effort, kind) end
    return solveFlyer(ctx, stance, item, target, effort, kind)
  end

  WALK.model = M
  FAMILY.register("walker/flyer", M)
end

-- ------------------------------------------------------------ playing them (closed loop)
do
  local P = PHYS
  local DET, PASSED, LATENCY = 0.4, 0.9, 0.1
  local KEYS = {left = "MoveLeft", right = "MoveRight"}
  local LEAD = 1                -- seconds of lead in the flyer's controller

  local function ms() return wum.game.tick() * 20 end
  local function wrap(a) return (a + math.pi) % (2 * math.pi) - math.pi end
  local function horiz(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  local function ents()
    local out = {}
    for _, e in ipairs(wum.game.entities and wum.game.entities{"walker", "flyer", "projectile"} or {}) do out[#out + 1] = e end
    return out
  end
  local function handles()
    local out = {}
    for _, e in ipairs(ents()) do out[e.handle] = true end
    return out
  end
  local function byHandle(h)
    for _, e in ipairs(ents()) do
      if e.handle == h then return e end
    end
  end
  -- A new payload since `before`: of the kinds given (nil: either).
  local function newOne(before, kind)
    for _, e in ipairs(ents()) do
      if not before[e.handle] and (not kind or e.kind == kind) then return e end
    end
  end
  local function targetPos(plan)
    local slot = plan.target and plan.target.slot
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.slot == slot and w.alive then return {x = w.pos.x, y = w.pos.y, z = w.pos.z} end
    end
    return plan.target.pos
  end
  local function speedOf(e)
    local v = e.vel or {x = 0, y = 0, z = 0}
    return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  end
  local function ahead(e, v, s)
    return {x = e.pos.x + v.x * s, y = e.pos.y + v.y * s, z = e.pos.z + v.z * s}
  end
  local function still(T)
    local w = EXEC.me(T)
    local v = w.vel
    return (w.physicsState or 0) == 0 and math.abs(v.x) + math.abs(v.y) + math.abs(v.z) < 1
  end
  local function switch(name)
    local s = EXEC.switches and EXEC.switches() or {}
    return s[name]
  end

  local function react(T)
    local e = T.lv.error.walker
    return SKILL.pause(0.04 + 0.5 * e, 0.3, T.hand)
  end

  local function press(T, rec, why)
    EXEC.sleep(react(T))
    local ok, w = EXEC.call(T, "detonate " .. why, "detonate")
    rec.press = why
    rec.pressOk = ok and true or w
    return ok
  end

  -- Reads the payload until it is gone (up to `limit` ms), keeping its last place. fn(e) may return true to stop.
  local function follow(rec, h, limit)
    local t0 = ms()
    while ms() - t0 < limit do
      local e = byHandle(h)
      if not e then return true end
      rec.last = {x = e.pos.x, y = e.pos.y, z = e.pos.z}
      EXEC.sleep(1)
    end
    return false
  end

  -- With the test switch `trace`, the path of the payload every 100 ms, for the lab.
  local function trace(rec, e)
    if not switch("trace") then return end
    local t = ms()
    if rec.next and t < rec.next then return end
    rec.next = t + 100
    rec.path = (rec.path or "") .. string.format("%.0f,%.0f,%.0f;", e.pos.x, e.pos.y, e.pos.z)
  end

  local function finish(T, rec)
    rec.next = nil
    local tp = rec.tpos
    if rec.last and tp then rec.dist = P.dist(rec.last, tp) end
    rec.ms = ms() - rec.t0
    U.log("info", "walker: " .. wum.json.encode(rec))
  end

  -- ------------------------------------------------------------ the loops
  local function sheep(T, plan, W, e, rec)
    local R, h = W.damageRadius, e.handle
    local H = WALK.params(W)
    local best, ref, since = math.huge, e.pos, ms()
    while true do
      local e2 = byHandle(h)
      if not e2 then rec.how = "gone" return end
      rec.last = {x = e2.pos.x, y = e2.pos.y, z = e2.pos.z}
      trace(rec, e2)
      local tp = targetPos(plan)
      local d = P.dist(e2.pos, tp)
      local dp = P.dist(ahead(e2, e2.vel or {x = 0, y = 0, z = 0}, LATENCY), tp)
      best = math.min(best, d)
      if horiz(e2.pos, ref) > 3 then ref, since = e2.pos, ms() end
      local why
      if dp <= DET * R then why = "inside"
      elseif best <= PASSED * R and d >= best + 6 then why = "passed"
      elseif ms() - since > 1500 and d <= 0.95 * R then why = "stuck" end
      if why then
        press(T, rec, why)
        follow(rec, h, 1500)
        rec.how = "detonated"
        rec.min = best
        return
      end
      rec.min = best
      EXEC.sleep(1)
    end
  end

  local function walker(T, plan, W, e, rec, kind)
    local R, h = W.damageRadius, e.handle
    local best, ref, since, tries = math.huge, e.pos, ms(), 0
    local yaw = rec.yaw
    while true do
      local e2 = byHandle(h)
      if not e2 then rec.how = "gone" return end
      rec.last = {x = e2.pos.x, y = e2.pos.y, z = e2.pos.z}
      trace(rec, e2)
      local tp = targetPos(plan)
      local d = P.dist(e2.pos, tp)
      best = math.min(best, d)
      rec.min = best
      local v = e2.vel or {x = 0, y = 0, z = 0}
      if math.sqrt(v.x * v.x + v.z * v.z) > 4 then yaw = math.atan(v.x, v.z) end
      if horiz(e2.pos, ref) > 2 then ref, since = e2.pos, ms() end
      if kind == "old" then
        local why
        if d <= DET * R then why = "inside"
        elseif best <= PASSED * R and d >= best + 5 then why = "passed"
        elseif tries >= 3 and d <= 1.1 * R then why = "stuck" end
        if why then
          press(T, rec, why)
          follow(rec, h, 1500)
          rec.how = "detonated"
          return
        end
      end
      local err = wrap(math.atan(tp.x - e2.pos.x, tp.z - e2.pos.z) - yaw)
      local target = err
      if ms() - since > 900 then          -- not getting on: a hop over what is in the way
        tries = tries + 1
        since = ms()
        EXEC.call(T, "jump", "hold", {"Jump"}, 3)
      elseif WALK.inside(e2.pos, yaw, tp) then   -- on, to get room for the turn
        EXEC.sleep(1)
      elseif math.abs(target) > 0.04 then
        local n = math.max(1, math.min(8, math.floor(math.abs(target) / 0.0175 + 0.5)))
        local key = target > 0 and KEYS.left or KEYS.right
        EXEC.call(T, key .. " " .. n, "hold", {key}, n)
      else
        EXEC.sleep(1)
      end
    end
  end

  local function flyer(T, plan, e, rec)
    local h, lv = e.handle, T.lv
    -- on the ground it hops: the next press takes off (a short while after the launch, as a player would)
    EXEC.sleep(200)
    local ok = press(T, rec, "takeoff")
    local fe, gone
    EXEC.wait(1500, function()
      for _, x in ipairs(ents()) do
        if x.kind == "flyer" then fe = x return true end
      end
      if not byHandle(h) then gone = gone or ms() end
      return gone and ms() - gone > 300
    end)
    if not fe then rec.how = ok and "no-flight" or "takeoff-refused" return end
    h = fe.handle
    local sigma = lv.error.flight * SKILL.ANGLE
    local bias = {yaw = SKILL.normal(T.hand) * sigma, pitch = SKILL.normal(T.hand) * sigma}
    if switch("exact") then bias = {yaw = 0, pitch = 0} end
    rec.bias = bias
    -- the way: from where it flies now
    local x0 = byHandle(h)
    local route
    local wi, looked = 1, ms()
    if x0 then
      local world = P.world()
      route = world and WALK.route(world, x0.pos, targetPos(plan))
    end
    rec.route = route and #route or 0
    local st = {}
    local leads = switch("leads")
    local lead = leads and leads[T.index // 2 % #leads + 1] or switch("lead") or LEAD
    rec.lead = lead
    local best = math.huge
    while true do
      local x = byHandle(h)
      if not x then rec.how = "gone" return end
      rec.last = {x = x.pos.x, y = x.pos.y, z = x.pos.z}
      trace(rec, x)
      local v = x.vel or {x = 0, y = 0, z = 0}
      local sp = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
      local tp = targetPos(plan)
      local d = P.dist(x.pos, tp)
      best, rec.min = math.min(best, d), math.min(best, d)
      local acted
      if sp > 20 then
        local psi, theta = math.atan(v.x, v.z), math.asin(math.max(-1, math.min(1, v.y / sp)))
        if not route and d > 250 and ms() - looked > 600 then        -- no way from there: perhaps from here
          looked = ms()
          local world = P.world()
          route, wi = world and WALK.route(world, x.pos, tp), 1
        end
        local aimp = {x = tp.x, y = tp.y + 6, z = tp.z}
        if route and wi < #route then
          local wp = route[wi]
          if horiz(x.pos, wp) < 100 or ((wp.x - x.pos.x) * v.x + (wp.z - x.pos.z) * v.z) < 0 then wi = wi + 1 end
          if wi < #route then aimp = route[wi] end
        end
        local psid, thd = WALK.toward(x.pos, aimp)
        if d > 220 then               -- land right ahead: up
          local f = 170 / sp
          local t = wum.game.landRay(x.pos.x, x.pos.y, x.pos.z, x.pos.x + v.x * f, x.pos.y + v.y * f, x.pos.z + v.z * f)
          if type(t) == "number" then thd = math.max(thd, theta + 0.35) end
        end
        local keys, ticks = WALK.control(st, psi, theta, psid + bias.yaw, thd + bias.pitch, ms(), lead)
        if keys then
          acted = EXEC.call(T, table.concat(keys, "+"), "hold", keys, ticks)
        end
      end
      if not acted then EXEC.sleep(40) end
    end
  end

  -- ------------------------------------------------------------ the item's turn
  function WALK.model.exec(T, plan)
    local k = KNOW.get(plan.item)
    local kind = WALK.kindOf({k = k, name = plan.item})
    local W = P.weapon(plan.item) or P.weapon(k.base)
    if not W then return nil, "no-weapon" end
    local c, lv = plan.option, T.lv
    local me = EXEC.me(T)
    local tp = targetPos(plan)
    local sigma = kind == "super" and lv.error.flight or lv.error.walker
    sigma = sigma * SKILL.ANGLE
    local err = SKILL.normal(T.hand) * sigma
    if switch("exact") then err = 0 end
    local yaw = math.atan(tp.x - me.pos.x, tp.z - me.pos.z) + (c.dyaw or 0) + err
    for _ = 1, 3 do
      local ok, why = EXEC.call(T, string.format("face %.4f", yaw), "face", {yaw = yaw, tol = 0.001})
      if not ok and (why == "turn-ended" or why == "not-owner" or why == "phase" or why == "time") then return nil, why end
      local w = EXEC.me(T)
      if math.abs(wrap(w.yaw - yaw)) <= 0.003 then break end
    end
    EXEC.sleep(SKILL.beforeFire(lv, T.pace))
    if kind ~= "sheep" and not EXEC.wait(3000, function() return still(T) end) then return nil, "moving" end
    local w = EXEC.me(T)
    local before = handles()
    local rec = {kind = kind, turn = T.index, team = T.team, level = T.level, item = plan.item, yaw = w.yaw, want = yaw, err = err,
      dyaw = c.dyaw, prob = c.prob, ppos = c.pos, pms = c.t, slot = plan.target.slot, tpos = tp, from = {x = w.pos.x, y = w.pos.y, z = w.pos.z}, t0 = ms()}
    local ok, why = EXEC.call(T, "fire 3", "fire", {holdTicks = 3})
    if not ok then return nil, why end
    local e
    EXEC.wait(2500, function()
      e = newOne(before)
      return e ~= nil
    end)
    if not e then
      rec.how = "no-payload"
      finish(T, rec)
      return nil, "no-effect"
    end
    rec.handle, rec.label = e.handle, e.label
    local done, err2 = pcall(function()
      if kind == "sheep" then sheep(T, plan, W, e, rec)
      elseif kind == "old" or kind == "scouser" then walker(T, plan, W, e, rec, kind)
      else flyer(T, plan, e, rec) end
    end)
    if not done then
      rec.how = rec.how or "interrupted"
      finish(T, rec)
      error(err2, 0)
    end
    finish(T, rec)
    return true
  end
end
