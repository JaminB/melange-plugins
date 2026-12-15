-- NAV: routes over wum.game.nav(). The graph is asked for from the match's start, so it is ready long before most first turns;
-- a decision made before that plans without it.
--
--   NAV.graph = {cell, nodes = {{x, y, z, flags}}, links, head, nxt}; NAV.link(graph, i) -> a, b, kind, ms
--   NAV.reach(...).via[node] = the kind of the link that reached it; NAV.kinds(reach, node) lists them along NAV.path
do
  local CODE, NEEDS = {walk = 0, drop = 1, jump = 2, backflip = 3}, {[2] = "jump", [3] = "backflip"}
  local KIND = {[0] = "walk", "drop", "jump", "backflip"}

  -- A link as one integer: rows would take megabytes of the mod's memory, and Melange keeps the table for the whole match.
  local function pack(l) return l[1] | l[2] << 16 | CODE[l[3]] << 32 | math.floor(l[4] + 0.5) << 34 end
  function NAV.link(g, i)
    local v = g.links[i]
    return v & 0xffff, v >> 16 & 0xffff, KIND[v >> 32 & 3], v >> 34
  end

  -- The graph of wum.game.nav(), whose links it packs in place: for every node also the list of the half links that leave it.
  -- Half link 2i - 1 is link i from a to b, 2i its way back (walks only). pause(n): see PHYS.queries.
  function NAV.index(raw, pause)
    local head, nxt = {}, {}
    local nodes, links = raw.nodes, raw.links
    for i = 1, #nodes do head[i] = 0 end
    for i = 1, #links do
      local l = links[i]
      if type(l) ~= "table" then
        local a, b, kind, t = NAV.link(raw, i)
        l = {a, b, kind, t}
      end
      links[i] = pack(l)
      nxt[2 * i - 1] = head[l[1]]
      head[l[1]] = 2 * i - 1
      if l[3] == "walk" then
        nxt[2 * i] = head[l[2]]
        head[l[2]] = 2 * i
      else
        nxt[2 * i] = 0
      end
      if i % 200 == 0 then pause(8) end
    end
    return {cell = raw.cell, nodes = nodes, links = links, head = head, nxt = nxt}
  end

  -- The node at a worm's feet, or nil: at most 1.5 cells away and 25 up or down.
  function NAV.nearest(g, pos, pause)
    local best, bestD = nil, (1.5 * g.cell) ^ 2
    for i, n in ipairs(g.nodes) do
      local dx, dz = n[1] - pos.x, n[3] - pos.z
      local d = dx * dx + dz * dz
      if d < bestD and math.abs(n[2] - pos.y) < 25 then best, bestD = i, d end
      if i % 150 == 0 then pause(2) end
    end
    return best
  end

  -- Everything within reach of a node, nearest (in time) first: {order = {node...}, ms = {}, dist = {}, from = {}} by node.
  -- opt: maxMs, maxDist, jump, backflip (allowances), floor (a node under it is out), max (nodes), start (ms before the first step),
  -- ban ({[a * 65536 + b] = true}: moves from node a to node b that are not to be used), avoid (function(node): true for a node
  -- not to be entered; asked once a node), avoidLoad (what one answer of avoid costs, in pause units: 0.5 when not given),
  -- maxDrop (a move that ends more than this below where it starts is out).
  -- pause(n) is told the work as it goes, 0.5 a node and avoidLoad an answer: a search that runs in a frame's call must give it
  -- up well inside the call's instruction budget.
  function NAV.reach(g, node, opt, pause)
    local ms, dist, from, done, order, via = {[node] = opt.start or 0}, {[node] = 0}, {}, {}, {}, {}
    local avoid, avoidLoad, kept, owed = opt.avoid, opt.avoidLoad or 0.5, {}, 0
    local function off(b)
      local v = kept[b]
      if v == nil then
        v = avoid(b) and true or false
        kept[b], owed = v, owed + avoidLoad
      end
      return v
    end
    local heap, key, n = {node}, {ms[node]}, 1
    local function less(x, kx, i)   -- ties by number, so the order never depends on anything else
      if kx ~= key[i] then return kx < key[i] end
      return x < heap[i]
    end
    local function push(x, k)
      n = n + 1
      local i = n
      while i > 1 and less(x, k, i // 2) do
        heap[i], key[i] = heap[i // 2], key[i // 2]
        i = i // 2
      end
      heap[i], key[i] = x, k
    end
    local function pop()
      local top, x, k = heap[1], heap[n], key[n]
      heap[n], key[n] = nil, nil
      n = n - 1
      local i = 1
      while 2 * i <= n do
        local c = 2 * i
        if c < n and less(heap[c + 1], key[c + 1], c) then c = c + 1 end
        if less(x, k, c) then break end
        heap[i], key[i] = heap[c], key[c]
        i = c
      end
      if n > 0 then heap[i], key[i] = x, k end
      return top
    end
    while n > 0 and #order < (opt.max or 400) do
      local a = pop()
      if not done[a] then
        done[a] = true
        order[#order + 1] = a
        local p = g.nodes[a]
        local e = g.head[a]
        while e ~= 0 do
          local l = g.links[(e + 1) // 2]
          local b = e % 2 == 1 and l >> 16 & 0xffff or l & 0xffff
          local need = NEEDS[l >> 32 & 3]      -- a walk, or a drop off an edge, needs nothing
          local q = g.nodes[b]
          if not done[b] and (not need or opt[need]) and q[2] > (opt.floor or -1e9) and not (opt.ban and opt.ban[a * 65536 + b])
            and not (opt.maxDrop and p[2] - q[2] > opt.maxDrop) and not (avoid and off(b)) then
            local t = ms[a] + (l >> 34) + (need and opt.hopMs or 0)      -- a hop is a risk: a walk round it is worth a little time
            local d = dist[a] + math.sqrt((p[1] - q[1]) ^ 2 + (p[3] - q[3]) ^ 2)
            if t <= (opt.maxMs or 1e9) and d <= (opt.maxDist or 1e9) and (not ms[b] or t < ms[b]) then
              ms[b], dist[b], from[b], via[b] = t, d, a, KIND[l >> 32 & 3]
              push(b, t)
            end
          end
          e = g.nxt[e]
        end
        owed = owed + 0.5
        if owed >= 2 then
          pause(owed)
          owed = 0
        end
      end
    end
    return {order = order, ms = ms, dist = dist, from = from, via = via}
  end

  -- The nodes from the start of a reach to a node of it, the start left out.
  function NAV.path(reach, node)
    local out = {}
    while reach.from[node] do
      table.insert(out, 1, node)
      node = reach.from[node]
    end
    return out
  end

  -- The kind of each move of NAV.path(reach, node): "walk", "drop", "jump" or "backflip".
  function NAV.kinds(reach, node)
    local out = {}
    while reach.from[node] do
      table.insert(out, 1, reach.via[node] or "walk")
      node = reach.from[node]
    end
    return out
  end

  -- ------------------------------------------------------------ this match's graph
  local co
  local function build()
    while true do
      local raw, why = wum.game.nav()
      if raw then
        local load = 0
        NAV.graph = NAV.index(raw, function(n)
          load = load + n
          if load >= PHYS.K.slice then
            load = 0
            coroutine.yield()
          end
        end)
        return
      end
      if why == "unavailable" then return end
      coroutine.yield()
    end
  end
  local function forget() NAV.graph, co = nil, nil end

  -- One frame of building; true once there is nothing more to do.
  function NAV.step()
    if NAV.graph or not (wum.game and wum.game.nav) then return true end
    if not co then co = coroutine.create(build) end
    if coroutine.status(co) == "dead" then return true end
    local ok, err = coroutine.resume(co)
    if not ok then U.log("error", "nav", tostring(err)) end
    return coroutine.status(co) == "dead"
  end
  U.on("melange.match.start", forget)
  U.on("melange.match.end", forget)
end
