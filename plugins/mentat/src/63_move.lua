-- MOVE: where a worm can act from. The planner asks MOVE.provider for stances; mentat-move, mentat-rope and mentat-flight put
-- better ones in with MOVE.set. This first one stands still or walks (and jumps, where the level may) along the nav graph.
--
--   stance   {id, kind = "here" | "walk", pos, ms (to get there), dist (walked), node, path (nodes), kinds (the move into each
--            node of path: walk, drop, jump, backflip), from (the node the path starts at), crate (index, picked up), cratePos}
--            "here" comes first. id names it across two runs of the same decision.
--   MOVE.retreats(world, lv, stance, ms) -> up to 6 stances the worm can get to from there in ms, the farthest first
-- MOVE.jumps = false: no route with jumps (the executor cannot follow one yet).
-- Neither may use a land query (the work budget is for the shots).
do
  local PICK = 20        -- a crate is taken from this close
  local FLOOR = 8        -- a route stays this far over the water

  MOVE.SHARE = 0.4      -- of the level's median think time, for the ways to a place while the plan's deadline is unknown

  local function allowances(world, lv)
    local jumps = MOVE.jumps ~= false
    return {jump = jumps and lv.movement.jump, backflip = jumps and lv.movement.backflip, floor = world.water + FLOOR, hopMs = 2500}
  end
  local function at(g, node)
    local n = g.nodes[node]
    return PHYS.v(n[1], n[2], n[3])
  end
  local function canWalk(me) return not me.anchored and (me.walk == nil or me.walk > 0) end

  function MOVE.walk(world, lv)
    local me, g = world.me, world.nav
    local out = {{id = "here", kind = "here", pos = me.pos, ms = 0, dist = 0}}
    local want = lv.search.stances
    local maxMs = world.turnMs - lv.movement.reserveSec * 1000
    if world.clock then maxMs = math.min(maxMs, world.clock / 3) end
    if not g or want <= 0 or not canWalk(me) or maxMs <= 0 then return out end
    local start = NAV.nearest(g, me.pos, world.pause)
    if not start then return out end
    out[1].node = start
    local o = allowances(world, lv)
    o.maxMs, o.maxDist, o.max = maxMs, lv.movement.walkBudget, 900
    local R = NAV.reach(g, start, o, world.pause)
    -- Sandtide: how many nodes above the line this turn's walk reaches (logged with the decision; the offline bench reads it)
    if world.line then
      local n = 0
      for _, node in ipairs(R.order) do if g.nodes[node][2] >= world.line then n = n + 1 end end
      MOVE.safeReach = {n = n, here = g.nodes[start][2] >= world.line, line = world.line, clock = world.clock}
    end
    local used, low = {[start] = true}, {}
    -- Sandtide: a route ends above the line. A node under it is kept for last, when no other place is to be had.
    local function add(node, crate, anyway)
      if used[node] or #out > want then return end
      if world.line and not crate and not anyway and g.nodes[node][2] < world.line then
        low[#low + 1] = node
        return
      end
      used[node] = true
      out[#out + 1] = {id = "n" .. node, kind = "walk", node = node, pos = at(g, node), ms = R.ms[node], dist = R.dist[node],
        path = NAV.path(R, node), kinds = NAV.kinds(R, node), from = start, crate = crate,
        cratePos = crate and world.crates[crate].pos or nil}
    end
    -- the reachable node, level with pos, whose far(distance) is the smallest under the limit
    local function nearest(pos, up, limit, far)
      local best, bestD = nil, limit
      for i, node in ipairs(R.order) do
        local n = g.nodes[node]
        local d = far(math.sqrt((n[1] - pos.x) ^ 2 + (n[3] - pos.z) ^ 2))
        if d < bestD and math.abs(n[2] - pos.y) < up then best, bestD = node, d end
        if i % 60 == 0 then world.pause(1) end
      end
      return best
    end
    -- at each crate, beside each enemy (a third of the stances), then spread out over the rest
    for ci, c in ipairs(world.crates) do
      local node = nearest(c.pos, 20, PICK, function(d) return d end)
      if node then add(node, ci) end
    end
    local beside = 0
    for _, e in ipairs(world.enemies) do
      if beside * 3 >= want then break end
      if PHYS.dist(e.pos, me.pos) < o.maxDist + 40 then
        local node = nearest(e.pos, 12, 10, function(d) return math.abs(d - 18) end)
        if node then
          add(node)
          beside = beside + 1
        end
      end
    end
    -- where a jump or a backflip leads, one place of each: a route with a hop is no shorter, so nothing else would offer one
    for _, kind in ipairs{"jump", "backflip"} do
      for i, node in ipairs(R.order) do
        if R.via[node] == kind and i > 1 then
          add(node)
          break
        end
        if i % 40 == 0 then world.pause(1) end
      end
    end
    -- an even sample of what can be reached (nearest first, so the stances lie at every distance), then whatever else fits
    local order, at = R.order, {}
    for k = 1, want do at[#at + 1] = math.max(2, math.min(#order, math.floor(k * #order / want + 0.5))) end
    for _, gap in ipairs{4, 2.5, 1.5} do
      local far = (gap * g.cell) ^ 2
      for i, node in ipairs(gap == 4 and (function()
        local o = {}
        for _, k in ipairs(at) do o[#o + 1] = order[k] end
        return o
      end)() or order) do
        if #out > want then break end
        local n, ok = g.nodes[node], true
        for _, s in ipairs(out) do
          if (s.pos.x - n[1]) ^ 2 + (s.pos.z - n[3]) ^ 2 < far then
            ok = false
            break
          end
        end
        if ok then add(node) end
        if i % 10 == 0 then world.pause(1) end
      end
    end
    if world.line and #out <= 1 then
      for i = 1, math.min(#low, 2) do add(low[i], nil, true) end
    end
    return out
  end

  -- ------------------------------------------------------------ a phone's way (73_remote)
  local AT, AT_UP = 30, 40      -- a crate this near a chosen point is what the point is for
  local DETOUR = 150            -- a crate on nobody's order is worth this much extra walk
  local SAFE_DROP = 175         -- a fall hurts from 180
  local MINE = 60               -- no nearer a landmine than this
  MOVE.MINE, MOVE.SAFE_DROP = MINE, SAFE_DROP

  local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  -- The nodes a route keeps off, and what one answer costs (NAV.reach's avoidLoad). One that starts beside a mine may still
  -- walk away from it. It is asked for every way into a node, over and over: each node is worked out once, without a table
  -- made for it.
  local function keepClear(g, mines, from)
    local near = {}           -- {x, y, z, r^2}: a node within r is off
    for _, m in ipairs(mines) do
      local r = math.min(MINE, flat(from, m) - 1)
      if r > 0 then near[#near + 1] = {m.x, m.y, m.z, r * r} end
    end
    if #near == 0 then return nil end
    local known = {}
    return function(i)
      local v = known[i]
      if v ~= nil then return v end
      local n = g.nodes[i]
      local x, y, z = n[1], n[2], n[3]
      v = false
      for k = 1, #near do
        local m = near[k]
        local dx, dz = x - m[1], z - m[3]
        if dx * dx + dz * dz < m[4] and math.abs(y - m[2]) < 60 then
          v = true
          break
        end
      end
      known[i] = v
      return v
    end, 0.1 + 0.02 * #near
  end

  -- Everything a phone's worm can walk to: NAV.reach's table, by the rules of a phone's walk (no mine, no water, no drop that
  -- hurts). o: level (what it may do: jumps), budget (units), maxMs, ban and blocked (T's: see EXEC.walk). nil: nowhere.
  function MOVE.ways(world, o)
    local me, g = world.me, world.nav
    if not g or not canWalk(me) or o.maxMs <= 0 or o.budget <= 0 then return nil end
    local start = MOVE.start(g, me.pos, world.pause, o.blocked)
    if not start then return nil end
    local a = allowances(world, LEVELS.get(o.level))
    a.avoid, a.avoidLoad = keepClear(g, world.mines or {}, me.pos)
    a.avoid = MOVE.around(g, o.blocked, a.avoid, start)
    if o.blocked then a.avoidLoad = (a.avoidLoad or 0) + 0.1 * #o.blocked end
    a.maxDist, a.maxMs, a.max, a.maxDrop, a.ban = o.budget, o.maxMs, #g.nodes, SAFE_DROP, o.ban
    local R = NAV.reach(g, start, a, world.pause)
    R.start, R.avoid, R.avoidLoad, R.budget, R.level = start, a.avoid, a.avoidLoad, o.budget, o.level
    return R
  end
  function MOVE.stanceOf(world, R, node)
    return {id = "n" .. node, kind = "walk", node = node, pos = at(world.nav, node), ms = R.ms[node], dist = R.dist[node],
      path = NAV.path(R, node), kinds = NAV.kinds(R, node), from = R.start, limit = R.budget, avoid = R.avoid, avoidLoad = R.avoidLoad,
      maxDrop = SAFE_DROP, level = R.level}
  end

  -- Places where the worm got stuck ({x, y, z, from = where it stood}) are walked round: off every node beside one that lies
  -- ahead of where it stood. nil: none.
  local function stuckAt(g, blocked)
    if not blocked or #blocked == 0 then return nil end
    local r2 = (1.1 * g.cell) ^ 2
    return function(n)
      for _, p in ipairs(blocked) do
        if (n[1] - p.x) ^ 2 + (n[3] - p.z) ^ 2 < r2 and math.abs(n[2] - p.y) < 30
          and (n[1] - p.from.x) * (p.x - p.from.x) + (n[3] - p.from.z) * (p.z - p.from.z) > 0 then return true end
      end
      return false
    end
  end
  function MOVE.around(g, blocked, avoid, start)
    local off = stuckAt(g, blocked)
    if not off then return avoid end
    return function(i) return (avoid and avoid(i)) or (i ~= start and off(g.nodes[i])) or false end
  end

  -- The node a phone's walk starts from: the nearest, as ever; for a worm that slid or fell off the graph, or stands against
  -- something it got stuck at, the nearest within 3 cells and 40 up or down that is not in that place.
  function MOVE.start(g, pos, pause, blocked)
    local off = stuckAt(g, blocked)
    local near = NAV.nearest(g, pos, pause)
    if near and not (off and off(g.nodes[near])) then return near end
    local best, bestD = nil, (3 * g.cell) ^ 2
    for i, n in ipairs(g.nodes) do
      local d = (n[1] - pos.x) ^ 2 + (n[3] - pos.z) ^ 2
      if d < bestD and math.abs(n[2] - pos.y) < 40 and not (off and off(n)) then best, bestD = i, d end
      if i % 150 == 0 then pause(2) end
    end
    return best or near
  end

  -- A stance planned without a phone's rules, under them: another way to it keeps off the landmines and the drops that hurt.
  function MOVE.safe(stance, from)
    local mines, out = {}, {}
    for _, e in ipairs(wum.game.entities and wum.game.entities("mine") or {}) do mines[#mines + 1] = e.pos end
    for k, v in pairs(stance) do out[k] = v end
    out.avoid, out.maxDrop = NAV.graph and keepClear(NAV.graph, mines, from), SAFE_DROP
    return out
  end

  -- The walk to o.stops[1], with o.stops[2..] still to come: up to three crates that are a small detour, then the stop. A list
  -- of stances, to be walked in order (empty: stay). o: {stops = {pos, ...}, budget (units left), maxMs (left for walking),
  -- direct (no detour), ban and blocked (moves and places an earlier try failed at: EXEC.walk)}.
  -- A detour is taken only when every stop is still in reach and on time after it. No route goes near a mine, into the water
  -- or down a drop that hurts.
  function MOVE.tour(world, lv, o)
    local me, g = world.me, world.nav
    if not g or not canWalk(me) or o.maxMs <= 0 or o.budget <= 0 then return {} end
    local start = MOVE.start(g, me.pos, world.pause, o.blocked)
    if not start then return {} end
    local avoid, avoidLoad = keepClear(g, world.mines or {}, me.pos)
    avoid = MOVE.around(g, o.blocked, avoid, start)
    if o.blocked then avoidLoad = (avoidLoad or 0) + 0.1 * #o.blocked end
    local function reach(node, dist, ms)
      local a = allowances(world, lv)
      a.maxDist, a.maxMs, a.max, a.avoid, a.avoidLoad, a.maxDrop, a.ban = dist, ms, #g.nodes, avoid, avoidLoad, SAFE_DROP, o.ban
      return NAV.reach(g, node, a, world.pause)
    end
    local function closest(R, pos)
      local best, bestD = R.order[1], math.huge
      for i, node in ipairs(R.order) do
        local d = PHYS.dist(at(g, node), pos)
        if d < bestD then best, bestD = node, d end
        if i % 20 == 0 then world.pause(1) end
      end
      return best
    end
    local function near(node, pos) local p = at(g, node) return flat(p, pos) <= AT and math.abs(p.y - pos.y) <= AT_UP end

    -- what each stop is for: the crate lying there, else the point
    local target, crate, taken = {}, {}, {}
    for i, stop in ipairs(o.stops) do
      local best, bestD = nil, AT
      for ci, c in ipairs(world.crates) do
        local d = flat(c.pos, stop)
        if d <= bestD and math.abs(c.pos.y - stop.y) <= AT_UP then best, bestD = ci, d end
      end
      crate[i] = best and world.crates[best].pos
      target[i] = crate[i] or stop
      if best then taken[best] = true end
    end

    local here = reach(start, o.budget, o.maxMs)
    local goal = closest(here, target[1])
    if not crate[1] and PHYS.dist(at(g, goal), target[1]) >= PHYS.dist(me.pos, target[1]) then goal = start end

    -- what is left over once the stops have what they need
    local spare, spareMs = o.budget - here.dist[goal], o.maxMs - here.ms[goal]
    local all, from = near(goal, target[1]), goal
    for i = 2, #o.stops do
      if not all then break end
      local R = reach(from, math.max(0, spare), math.max(0, spareMs))
      local node = closest(R, target[i])
      all, from = near(node, target[i]), node
      spare, spareMs = spare - R.dist[node], spareMs - R.ms[node]
    end

    local out, cur = {}, start
    local function stance(R, node, cratePos)
      return {id = "n" .. node, kind = "walk", node = node, pos = at(g, node), ms = R.ms[node], dist = R.dist[node],
        path = NAV.path(R, node), kinds = NAV.kinds(R, node), from = cur, cratePos = cratePos, limit = o.budget,
        avoid = avoid, avoidLoad = avoidLoad, maxDrop = SAFE_DROP}
    end
    while all and not o.direct and #out < 3 do
      local list = {}
      for ci, c in ipairs(world.crates) do
        if not taken[ci] and not (world.line and c.pos.y < world.line) then
          local node, bestD = nil, PICK
          for i, n in ipairs(here.order) do
            local p = at(g, n)
            local d = flat(p, c.pos)
            if d < bestD and math.abs(p.y - c.pos.y) < 20 then node, bestD = n, d end
            if i % 20 == 0 then world.pause(1) end
          end
          if node and here.dist[node] <= here.dist[goal] + DETOUR then list[#list + 1] = {ci = ci, node = node} end
        end
      end
      table.sort(list, function(a, b)
        if here.dist[a.node] ~= here.dist[b.node] then return here.dist[a.node] < here.dist[b.node] end
        return a.ci < b.ci
      end)
      local best
      for k = 1, math.min(#list, 4) do
        local c = list[k]
        local R = reach(c.node, o.budget, o.maxMs)
        if R.dist[goal] then
          local extra = here.dist[c.node] + R.dist[goal] - here.dist[goal]
          local extraMs = here.ms[c.node] + R.ms[goal] - here.ms[goal]
          -- half as long again: a worm walks slower than the graph's estimate
          if extra <= math.min(DETOUR, spare) and extraMs * 1.5 <= spareMs and (not best or extra < best.extra) then
            best = {ci = c.ci, node = c.node, R = R, extra = extra, extraMs = extraMs}
          end
        end
      end
      if not best then break end
      out[#out + 1] = stance(here, best.node, world.crates[best.ci].pos)
      taken[best.ci] = true
      spare, spareMs = spare - best.extra, spareMs - best.extraMs
      cur, here = best.node, best.R
    end
    if goal ~= cur or crate[1] then out[#out + 1] = stance(here, goal, crate[1]) end
    return out
  end

  -- More ways to a place (rope, flight): MOVE.extra(fn) adds fn(world, lv, out), which appends stances to the list the walk made.
  local extras = {}
  function MOVE.extra(fn) extras[#extras + 1] = fn end
  function MOVE.stances(world, lv)
    local out = MOVE.walk(world, lv)
    -- The anytime rule: a way to a place (rope, flight) is worked out only while there is time. It stops at the deadline less a
    -- reserve for the shots, or, while the deadline is not known yet, at a share of the level's think time; what it has found stands.
    local t0 = world.now and world.now()
    local cap = world.now and math.max(400, MOVE.SHARE * 1000 * lv.pacing.thinkMedianSec)
    local function cut()
      local now = world.now()
      local d = world.deadline
      if d then return now >= d - 300 - 0.2 * (d - (world.t0 or t0)) end
      return now - (world.t0 or t0) >= cap
    end
    for _, fn in ipairs(extras) do
      local a, b = world.now and world.now(), world.work
      world.cut = world.now and cut or nil
      local ok, err = pcall(fn, world, lv, out)
      world.cut = nil
      if not ok and err ~= PHYS.SPENT then error(err, 0) end
      if a then
        world.extraMs = world.extraMs or {}
        world.extraMs[#world.extraMs + 1] = string.format("%d/%d%s", world.now() - a, world.work - b, ok and "" or "cut")
      end
    end
    world.walkMs = t0 and (world.now() - t0)
    return out
  end
  MOVE.provider = MOVE.stances
  function MOVE.set(fn) MOVE.provider = fn or MOVE.stances end

  local function retreats(world, lv, stance, ms)
    local g = world.nav
    if not g or ms <= 0 or not canWalk(world.me) then return {} end
    local start = stance.node or NAV.nearest(g, stance.pos, world.pause)
    if not start then return {} end
    local o = allowances(world, lv)
    o.maxMs, o.max = ms, 120
    local R = NAV.reach(g, start, o, world.pause)
    local out = {}
    for i = #R.order, 2, -1 do
      local node = R.order[i]
      local p, ok = at(g, node), not world.line or g.nodes[node][2] >= world.line or stance.pos.y < world.line
      for _, s in ipairs(out) do
        if PHYS.dist(s.pos, p) < 2 * g.cell then
          ok = false
          break
        end
      end
      if ok then
        out[#out + 1] = {id = "r" .. node, kind = "walk", node = node, pos = p, ms = R.ms[node], dist = R.dist[node],
          path = NAV.path(R, node), kinds = NAV.kinds(R, node), from = start}
        if #out >= 6 then break end
      end
    end
    world.pause(2)
    return out
  end

  function MOVE.retreats(world, lv, stance, ms)     -- worked out once per stance and time
    local cache = world.retreats or {}
    world.retreats = cache
    local key = stance.id .. "/" .. ms
    cache[key] = cache[key] or retreats(world, lv, stance, ms)
    return cache[key]
  end
end
