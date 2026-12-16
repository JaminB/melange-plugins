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
