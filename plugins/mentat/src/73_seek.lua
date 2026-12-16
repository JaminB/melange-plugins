-- SEEK: finds a phone's attack order its shot (73_remote.lua). The weapon and the target the player chose come first: from where
-- the worm stands, else from a place it can walk to. Only when neither will do does another weapon take the shot at that target, and
-- only when none can, another enemy is shot at. Never one that is known to hurt the worm's own side.
--
--   SEEK.scout(world, o, store, tell)   while the player plans: which pairs of weapon and enemy have a shot after a walk. Into
--                                       store (SEEK.store), as it goes; tell() every few seconds and at the end
--   SEEK.find(world, o) -> shot         when the turn is played: {item, slot, stance (a walk first; nil: from here), step, why}, or nil
--
-- Both run in THINK's coroutine, a slice at a time, inside a limit of time and work of their own. Computer teams never come here.
do
  SEEK.PLAN_MS = 14000          -- the search while the player plans ends after this much sim time,
  SEEK.PLAN_WORK = 150000       -- or this much work (about 1.5 times what it takes on the recorded maps)
  SEEK.TELL_MS = 3000           -- what was found meanwhile is told this often
  SEEK.PLACES = 12              -- places tried for one weapon at one enemy, where trying every place would take too long
  local GAP = 2.2               -- cells: one place in every cube of this size is looked at for a clear line to the enemies
  local ROLL = 100              -- how far from a worm something put down may still reach it, besides its blast
  local PACE = 1.5              -- a worm walks slower than the graph's estimate
  local BESIDE = {18, 14, 22}   -- how far from a worm one stands beside it

  function SEEK.key(item, slot) return item .. "@" .. slot end
  -- What is known of a turn's shots. here: key -> "clear" | "near" | false. walk: key -> {stance, level}, or false when there is
  -- none from any place (every one was tried); nil: not known. own: key -> true when the only shots there are would hurt the worm's
  -- own side. cut: key -> true when a try ended at its limit, so that nothing found proves nothing.
  function SEEK.store(pos) return {pos = {x = pos.x, y = pos.y, z = pos.z}, here = {}, walk = {}, own = {}, cut = {}} end

  local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  -- The lowest level whose worm may walk this far, with these hops.
  local function levelOf(dist, kinds)
    for level = 1, LEVELS.COUNT do
      local m, ok = LEVELS.get(level).movement, dist <= REMOTE.walkLimit(level)
      for _, k in ipairs(kinds) do
        if (k == "jump" and not m.jump) or (k == "backflip" and not m.backflip) then ok = false end
      end
      if ok then return level end
    end
  end

  -- The way to a node out of several reaches, the first that has it.
  local function way(world, reaches, node)
    for _, R in ipairs(reaches) do
      if R.ms[node] then
        local s = MOVE.stanceOf(world, R, node)
        s.level = levelOf(s.dist, s.kinds)
        return s.level and s or nil
      end
    end
  end

  local function byTime(a, b)
    if a.ms ~= b.ms then return a.ms < b.ms end
    return (a.node or a.goal) < (b.node or b.goal)
  end

  -- A node as a place to look at; its way is made when it is tried (candidate).
  local function place(world, R, node)
    local p = world.nav.nodes[node]
    return {node = node, x = p[1], y = p[2], z = p[3], ms = R.ms[node], low = R.level == 1}
  end

  -- Places spread over everything within reach: in every cube of GAP cells the soonest reached.
  local function spread(world, reaches)
    local out, size, used, n = {}, GAP * world.nav.cell, {}, 0
    for _, R in ipairs(reaches) do
      for i = 2, #R.order do
        local p = world.nav.nodes[R.order[i]]
        local key = (p[1] // size) .. "," .. (p[2] // size) .. "," .. (p[3] // size)
        if not used[key] then
          used[key] = true
          out[#out + 1] = place(world, R, R.order[i])
        end
        n = n + 1
        if n % 16 == 0 then world.pause(1) end
      end
    end
    return out
  end

  -- What a search knows of its places: the spread, and for each enemy which of them see it.
  local function atlas(world, reaches)
    return {reaches = reaches, spread = spread(world, reaches), lists = {}, seen = {}, ways = {}}
  end

  -- A sorted list in another order: its middle, its end, the quarters, and so on, so that a few of them are from all over it.
  local function strewn(list)
    local out, used, step = {}, {}, #list
    while step >= 1 do
      for i = step, #list, step do
        if not used[i] then used[i], out[#out + 1] = true, list[i] end
      end
      step = step == 1 and 0 or (step + 1) // 2
    end
    return out
  end

  -- Whether a place sees an enemy: for a gun along the line it shoots, so that no line is no shot. The second value: the shot goes
  -- into the land, but so near the enemy that its blast is felt there.
  local function sees(world, item, p, enemy)
    local to, K = enemy.pos, PHYS.K
    if item.W.class ~= "gun" then return not world.ray(p.x, p.y + 20, p.z, to.x, to.y + 12, to.z) end
    local y = p.y + K.eye + item.W.yOff
    local dx, dy, dz = to.x - p.x, to.y + K.wormUp - y, to.z - p.z
    local k = math.max(0, 1 - K.wormHit / math.max(1, math.sqrt(dx * dx + dy * dy + dz * dz)))      -- as far as the worm's edge
    local t = world.ray(p.x, y, p.z, p.x + dx * k, y + dy * k, p.z + dz * k)
    local W, len = item.W, math.sqrt(dx * dx + dy * dy + dz * dz)
    return not t, t and len * (1 - k * t) < math.max((W.damageRadius or 0) + K.wormBlast, W.impulseRadius or 0) + 5
  end

  -- For a weapon with range: first the soonest places that see the enemy, then some from all over those that do, with a few that do
  -- not in between; as many that every level gets to as of those only the best do. A gun's are only those with a line.
  local function ranked(world, A, item, enemy)
    local gun = item.W.class == "gun"
    local key = (gun and "gun" .. item.W.yOff or "any") .. "/" .. enemy.slot
    if A.lists[key] then return A.lists[key] end
    local low, high, blind, list = {}, {}, {}, {}
    for _, p in ipairs(A.spread) do
      local to = not sees(world, item, p, enemy) and blind or p.low and low or high
      to[#to + 1] = p
    end
    for _, l in ipairs{low, high, blind} do
      world.pause(20)
      table.sort(l, byTime)
    end
    world.pause(20)
    local function take(l, n)
      for _ = 1, n do if l[1] then list[#list + 1] = table.remove(l, 1) end end
    end
    take(low, 2)
    take(high, 1)
    if not gun then take(blind, 1) end
    low, high, blind = strewn(low), strewn(high), gun and {} or strewn(blind)
    local i, j, k = 1, 1, 1
    while low[i] or high[j] or blind[k] do
      for _ = 1, 2 do
        list[#list + 1], i = low[i], i + 1
        list[#list + 1], j = high[j], j + 1
      end
      list[#list + 1], k = blind[k], k + 1
    end
    list.every = false            -- (there are more places than these)
    A.lists[key] = list
    return list
  end

  -- A gun that had no shot from any of those: every other node with a line to the enemy, or to the land at its feet.
  local function finer(world, A, item, enemy, list)
    local had, more = {}, {}
    for _, p in ipairs(list) do had[p.node] = true end
    for _, R in ipairs(A.reaches) do
      for i = 2, #R.order do
        local node = R.order[i]
        if not had[node] then
          had[node] = true
          local p = place(world, R, node)
          local clear, beside = sees(world, item, p, enemy)
          if clear or beside then more[#more + 1] = p end
        end
      end
    end
    world.pause(20)
    table.sort(more, byTime)
    world.pause(20)
    for _, p in ipairs(strewn(more)) do list[#list + 1] = p end
    list.every = true
  end

  -- For a blow: beside the enemy, on ground level with it, where the blow lands. The way goes to the nearest node and on by `spot`.
  local function beside(world, A, item, enemy)
    local key = item.name .. "/" .. enemy.slot
    if A.lists[key] then return A.lists[key] end
    local g, W, out = world.nav, item.W, {}
    local near = SOLVER.meleeReach(W) + 2 * g.cell
    local n = 0
    local used = {}
    for _, R in ipairs(A.reaches) do
      for _, node in ipairs(R.order) do
        n = n + 1
        if n % 60 == 0 then world.pause(1) end
        local p = g.nodes[node]
        local at = {x = p[1], y = p[2], z = p[3]}
        local d = flat(at, enemy.pos)
        if not used[node] and d < near and d > 1 and math.abs(p[2] - enemy.pos.y) < 25 then
          used[node] = true
          for _, want in ipairs(BESIDE) do
            local k = want / d
            local x, z = enemy.pos.x + (p[1] - enemy.pos.x) * k, enemy.pos.z + (p[3] - enemy.pos.z) * k
            local t = world.ray(x, p[2] + 20, z, x, p[2] - 20, z)
            local spot = t and t > 0 and PHYS.v(x, p[2] + 20 - 40 * t, z)
            if spot and SOLVER.meleeHits(W, spot, math.atan(enemy.pos.x - x, enemy.pos.z - z), enemy.pos) then
              local s = way(world, A.reaches, node)
              if s then
                s.id, s.pos, s.spot, s.node, s.goal, s.want = s.id .. "+" .. want, spot, spot, nil, node, want
                out[#out + 1] = s
              end
            end
          end
        end
      end
    end
    table.sort(out, function(a, b)
      if a.ms ~= b.ms or a.goal ~= b.goal then return byTime(a, b) end
      return a.want < b.want
    end)
    out.every = true
    A.lists[key] = out
    return out
  end

  -- For what is put down: near the enemy, the soonest first and then from all round. Farther off than `far` it does nothing.
  local function close(world, A, item, enemy)
    local key = item.name .. "/" .. enemy.slot
    if A.lists[key] then return A.lists[key] end
    local W = item.W
    local far = math.max((W.damageRadius or 0) + PHYS.K.wormBlast, W.impulseRadius or 0) + ROLL
    local near, rest, used, n = {}, {}, {}, 0
    for _, R in ipairs(A.reaches) do
      for i = 2, #R.order do
        local node = R.order[i]
        n = n + 1
        if n % 60 == 0 then world.pause(1) end
        if not used[node] then
          used[node] = true
          local p = world.nav.nodes[node]
          local d = math.sqrt((p[1] - enemy.pos.x) ^ 2 + (p[3] - enemy.pos.z) ^ 2)
          if d < far then
            local to = d < 45 and math.abs(p[2] - enemy.pos.y) < 30 and near or rest
            to[#to + 1] = place(world, R, node)
          end
        end
      end
    end
    world.pause(20)
    table.sort(near, byTime)
    table.sort(rest, byTime)
    world.pause(20)
    local list = {every = true}
    for _ = 1, 4 do list[#list + 1] = table.remove(near, 1) end
    for _, l in ipairs{strewn(near), strewn(rest)} do
      for _, p in ipairs(l) do list[#list + 1] = p end
    end
    A.lists[key] = list
    return list
  end

  -- The k-th place to try an item at an enemy from: a stance; false when no level gets there; nil when there are no more, and then
  -- whether those were all there are.
  local function candidate(world, A, item, enemy, k)
    local melee = item.W.class == "melee"
    local list = melee and beside(world, A, item, enemy) or item.family == "placed" and close(world, A, item, enemy) or ranked(world, A, item, enemy)
    if not list[k] and not list.every and item.W.class == "gun" then finer(world, A, item, enemy, list) end
    local p = list[k]
    if not p then return nil, list.every end
    if melee then return p end
    if A.ways[p.node] == nil then A.ways[p.node] = way(world, A.reaches, p.node) or false end
    return A.ways[p.node]
  end

  -- ------------------------------------------------------------ while the player plans
  function SEEK.scout(world, o, store, tell)
    local ctx, entries, try, items = PLAN.prober(world, o)
    local till = world.now and world.now() + SEEK.PLAN_MS
    world.limit = math.huge
    local from = world.work
    local reaches = {}
    for _, level in ipairs{1, LEVELS.GOD} do      -- what every level can reach, then what only the best can
      reaches[#reaches + 1] = MOVE.ways(world, {level = level, budget = REMOTE.walkLimit(level), maxMs = 40000})
    end
    local open = {}
    for _, e in ipairs(ctx.nearest) do
      for i, entry in ipairs(entries) do
        local key = SEEK.key(entry.name, e.slot)
        if store.here[key] == false then open[#open + 1] = {key = key, item = items[i], enemy = e, name = entry.name} end
      end
    end
    local out, told, news = false, world.now and world.now() or 0, false
    local A = #reaches > 0 and atlas(world, reaches) or nil
    local k = 0
    while #open > 0 and not out do
      k = k + 1
      local rest = {}
      for _, p in ipairs(open) do
        out = out or world.work - from >= SEEK.PLAN_WORK or (till and world.now() >= till) or false
        if out then break end
        world.limit = math.huge
        local stance, every
        if A then stance, every = candidate(world, A, p.item, p.enemy, k) else every = true end
        if stance then
          local how, own, cut = try(stance, p.item, p.enemy.slot)
          if how then
            store.walk[p.key], news = {stance = stance, level = stance.level, how = how}, true
          else
            store.own[p.key] = store.own[p.key] or own
            store.cut[p.key] = store.cut[p.key] or cut
          end
        end
        if stance == nil then
          if every and not store.cut[p.key] then store.walk[p.key] = false end      -- from nowhere; else it is not known
        elseif not store.walk[p.key] and (k < SEEK.PLACES or p.item.W.class == "gun" or p.item.W.class == "melee") then
          rest[#rest + 1] = p
        end
        if tell and news and world.now and world.now() - told >= SEEK.TELL_MS then
          told, news = world.now(), false
          tell()
        end
      end
      open = rest
    end
    store.done, store.work = true, world.work - from
    if tell then tell() end
    return store
  end

  -- ------------------------------------------------------------ when the turn is played
  -- o: weapon, target (a slot), level, budget (units the worm may still walk), maxMs (for walking), till (sim ms the search ends at),
  --    store (the scout's, or nil), bad (key -> true: not from here), worse (key/place -> true: not from there), no (weapon -> true),
  --    ban, blocked (EXEC.walk's), note (its `cut` is set when the time ended the search before its end)
  function SEEK.find(world, o)
    local ctx, _, try, items = PLAN.prober(world, o)
    world.limit = math.huge
    local store = o.store
    if store and PHYS.dist(store.pos, world.me.pos) > 1 then store = nil end
    local bad, worse, no = o.bad or {}, o.worse or {}, o.no or {}
    local t0 = world.now and world.now() or 0
    local all = (o.till or math.huge) - t0
    local till = math.huge
    local function share(x) till = t0 + all * x end       -- each step of the search may use the time up to this share of it
    local function late()
      local is = world.now ~= nil and world.now() >= till
      if is and o.note then o.note.cut = true end
      return is
    end

    local known, mine = {}, nil
    for _, item in pairs(items) do
      if not no[item.name] then
        known[#known + 1] = item
        if item.name == o.weapon then mine = item end
      end
    end
    table.sort(known, function(a, b) return a.index < b.index end)
    local enemies, target = {}, nil
    for _, e in ipairs(ctx.nearest) do
      if e.slot == o.target then target = e else enemies[#enemies + 1] = e end
    end

    local ownOnly = false
    local function here(item, e)
      local key = SEEK.key(item.name, e.slot)
      if bad[key] then return nil end
      local how = store and store.here[key]
      if how == nil then
        if late() then return nil end
        local own
        how, own = try(ctx.home, item, e.slot)
        if item == mine and e == target then ownOnly = own or false end
      elseif item == mine and e == target then
        ownOnly = store.own[key] or false
      end
      return how or nil
    end

    local A
    local function walk(item, e, most)
      if o.budget < 10 or o.maxMs < 500 then return nil end
      local key = SEEK.key(item.name, e.slot)
      local w = store and store.walk[key]
      if w and w.level <= o.level and w.stance.dist <= o.budget and w.stance.ms * PACE <= o.maxMs and not worse[key .. "/" .. w.stance.id] then
        return w.how, w.stance
      end
      if late() or (w == false and store.done and not next(worse)) then return nil end     -- no level gets it a shot
      if A == nil then
        local R = MOVE.ways(world, {level = o.level, budget = o.budget, maxMs = o.maxMs / PACE, ban = o.ban, blocked = o.blocked})
        A = R and atlas(world, {R}) or false
      end
      if not A then return nil end
      world.limit = math.huge
      local tried = 0
      for k = 1, math.huge do
        if tried >= most or late() then return nil end
        local stance = candidate(world, A, item, e, k)
        if stance == nil then return nil end
        if stance and not worse[key .. "/" .. stance.id] then
          tried = tried + 1
          local how = try(stance, item, e.slot)
          if how then return how, stance end
          world.limit = math.huge
        end
      end
    end

    -- What stands in for the player's weapon: what there is no end of before what runs out, and of those what does most there.
    local function others(e)
      local list = {}
      world.limit = math.huge
      ctx.force = {order = true, target = e.slot}
      for _, item in ipairs(known) do
        if item ~= mine then
          local est = item.model.estimate(ctx, item, {id = "w" .. e.slot, slot = e.slot, pos = e.pos})
          if est and est > 0 then
            list[#list + 1] = {item = item, est = est, endless = (world.ammo[item.name] or 0) < 0}
          end
        end
        world.pause(1)
      end
      table.sort(list, function(a, b)
        if a.endless ~= b.endless then return a.endless end
        if a.est ~= b.est then return a.est > b.est end
        return a.item.index < b.item.index
      end)
      return list
    end
    -- The first of a list that keeps its own side well clear, else the first that has a shot at all.
    local function first(list, e, look, most)
      local near
      for _, x in ipairs(list) do
        local how, stance = look(x.item, e, most)
        if how == "clear" then return {item = x.item.name, slot = e.slot, stance = stance, how = how} end
        if how and not near then near = {item = x.item.name, slot = e.slot, stance = stance, how = how} end
      end
      return near
    end
    local function done(shot, step)
      shot.step, shot.why = step, ownOnly and "own" or "reach"
      return shot
    end

    local shot
    if target and mine then
      share(0.15)
      shot = first({{item = mine}}, target, here)
      if shot then return done(shot, "order") end
      share(0.5)
      shot = first({{item = mine}}, target, walk, 24)
      if shot then return done(shot, "order") end
    end
    if target then
      local list = others(target)
      share(0.7)
      shot = first(list, target, here)
      if shot then return done(shot, "weapon") end
      share(0.8)
      shot = first(list, target, walk, 3)
      if shot then return done(shot, "weapon") end
    end
    -- another enemy, the nearest that can be hit: from here, else after a walk; with the player's weapon if that will do
    share(0.95)
    local lists = {}
    for _, look in ipairs{here, walk} do
      for i, e in ipairs(enemies) do
        shot = mine and first({{item = mine}}, e, look, 3)
        if not shot then
          lists[i] = lists[i] or others(e)
          shot = first(lists[i], e, look, 2)
        end
        if shot then return done(shot, "target") end
        if late() then break end
      end
      share(1)
    end
    return nil
  end
end
