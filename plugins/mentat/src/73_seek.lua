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
  local KEPT = 30               -- places kept for one weapon at one enemy; a gun's and a blow's are all kept
  local AHEAD = 30              -- how far ahead of the worm a sentry gun is stood (26, and a little)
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

  -- What a search knows of its places. A place is a node's number, nothing more: a big map has thousands within reach, and a
  -- plugin's memory is small. The way to one is made when it is tried (candidate), and forgotten again.
  local function atlas(world, reaches)
    local A = {reaches = reaches, nodes = world.nav.nodes, lists = {}}
    function A.low(node) return reaches[1].level == 1 and reaches[1].ms[node] ~= nil end
    -- the spread: in every cube of GAP cells the soonest reached
    local out, size, used, n = {}, GAP * world.nav.cell, {}, 0
    for _, R in ipairs(reaches) do
      for i = 2, #R.order do
        local p = A.nodes[R.order[i]]
        local key = ((p[1] // size) * 4096 + p[2] // size) * 4096 + p[3] // size
        if not used[key] then used[key], out[#out + 1] = true, R.order[i] end
        n = n + 1
        if n % 16 == 0 then world.pause(1) end
      end
    end
    A.spread = out
    return A
  end

  -- fn(node, its point) for every place within reach, once each: those of the lowest level first, the soonest reached first (the
  -- order a reach has). So no list here is ever sorted, which on a big map would be too much for one slice.
  local function each(world, A, fn)
    local n = 0
    for r, R in ipairs(A.reaches) do
      for i = 2, #R.order do
        local node = R.order[i]
        n = n + 1
        if n % 60 == 0 then world.pause(1) end
        local had = false
        for q = 1, r - 1 do had = had or A.reaches[q].ms[node] ~= nil end
        if not had then fn(node, A.nodes[node]) end
      end
    end
  end

  -- A list in another order: its middle, its end, the quarters, and so on, so that a few of them are from all over it.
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

  -- Ends a list after what can ever be tried of it, and notes whether it still has every place there is.
  local function ended(list, every)
    list.every = every and #list <= KEPT
    for i = #list, KEPT + 1, -1 do list[i] = nil end
    return list
  end

  -- How far from where a shot lands its blast is still felt.
  local function blast(W) return math.max((W.damageRadius or 0) + PHYS.K.wormBlast, W.impulseRadius or 0) end

  -- Whether a place sees an enemy: for a gun along the line it shoots, so that no line is no shot. The second value: the shot goes
  -- into the land, but so near the enemy that its blast is felt there.
  local function sees(world, item, p, enemy)
    local to, K, W = enemy.pos, PHYS.K, item.W
    if W.class ~= "gun" then return not world.ray(p[1], p[2] + 20, p[3], to.x, to.y + 12, to.z) end
    local y = p[2] + K.eye + W.yOff
    local dx, dy, dz = to.x - p[1], to.y + K.wormUp - y, to.z - p[3]
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    local k = math.max(0, 1 - K.wormHit / math.max(1, len))      -- as far as the worm's edge
    local t = world.ray(p[1], y, p[3], p[1] + dx * k, y + dy * k, p[3] + dz * k)
    return not t, t and len * (1 - k * t) < blast(W) + 5
  end

  -- For a weapon with range: first the soonest places that see the enemy, then some from all over those that do, with a few that do
  -- not in between; as many that every level gets to as of those only the best do. A gun's are only those with a line (guns share a list
  -- when they shoot from the same height with the same blast), a sentry gun's only those it has the range from.
  local function ranked(world, A, item, enemy)
    local gun = item.W.class == "gun"
    local far = item.W.class == "sentry" and item.W.rangeMax + AHEAD or nil
    local key = (gun and "gun" .. item.W.yOff .. "+" .. blast(item.W) or far and "sentry" .. far or "any") .. "/" .. enemy.slot
    if A.lists[key] then return A.lists[key] end
    local low, high, blind, list = {}, {}, {}, {}
    local function within(p) return not far or (p[1] - enemy.pos.x) ^ 2 + (p[3] - enemy.pos.z) ^ 2 <= far * far end
    for _, node in ipairs(A.spread) do
      local p = A.nodes[node]
      if within(p) then
        local to = not sees(world, item, p, enemy) and blind or A.low(node) and low or high
        to[#to + 1] = node
      end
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
    if not gun then ended(list, false) end       -- (there are more places than these)
    if far and #list == 0 then
      local any = false
      each(world, A, function(_, p) any = any or within(p) end)
      list.every = not any                        -- nowhere in range: that is proof
    end
    A.lists[key] = list
    return list
  end

  -- A gun that had no shot from any of those: every other node with a line to the enemy, or to the land at its feet.
  local function finer(world, A, item, enemy, list)
    local had, more = {}, {}
    for _, node in ipairs(list) do had[node] = true end
    each(world, A, function(node, p)
      if had[node] then return end
      local clear, near = sees(world, item, p, enemy)
      if clear or near then more[#more + 1] = node end
    end)
    world.pause(20)
    for _, node in ipairs(strewn(more)) do list[#list + 1] = node end
    list.every = true
  end

  -- For a blow: beside the enemy, on ground level with it, where the blow lands. The way goes to the nearest node and on by `spot`.
  local function beside(world, A, item, enemy)
    local key = item.name .. "/" .. enemy.slot
    if A.lists[key] then return A.lists[key] end
    local W, out, to = item.W, {every = true}, enemy.pos
    local near = SOLVER.meleeReach(W) + 2 * world.nav.cell
    each(world, A, function(node, p)
      local d = math.sqrt((p[1] - to.x) ^ 2 + (p[3] - to.z) ^ 2)
      if d >= near or d <= 1 or math.abs(p[2] - to.y) >= 25 then return end
      for _, want in ipairs(BESIDE) do
        local x, z = to.x + (p[1] - to.x) * want / d, to.z + (p[3] - to.z) * want / d
        local t = world.ray(x, p[2] + 20, z, x, p[2] - 20, z)
        local spot = t and t > 0 and PHYS.v(x, p[2] + 20 - 40 * t, z)
        if spot and SOLVER.meleeHits(W, spot, math.atan(to.x - x, to.z - z), to) then out[#out + 1] = {node = node, want = want, spot = spot} end
      end
    end)
    A.lists[key] = out
    return out
  end

  -- For what is put down: near the enemy, the soonest first and then from all round. Farther off than `far` it does nothing.
  local function close(world, A, item, enemy)
    local key = item.name .. "/" .. enemy.slot
    if A.lists[key] then return A.lists[key] end
    local W, to = item.W, enemy.pos
    local far = blast(W) + ROLL
    local near, rest = {}, {}
    each(world, A, function(node, p)
      local d = math.sqrt((p[1] - to.x) ^ 2 + (p[3] - to.z) ^ 2)
      if d < far then
        local l = d < 45 and math.abs(p[2] - to.y) < 30 and near or rest
        l[#l + 1] = node
      end
    end)
    world.pause(20)
    local list = {}
    for _ = 1, 4 do list[#list + 1] = table.remove(near, 1) end
    for _, l in ipairs{strewn(near), strewn(rest)} do
      for _, node in ipairs(l) do list[#list + 1] = node end
    end
    A.lists[key] = ended(list, true)
    return list
  end

  -- The k-th place to try an item at an enemy from: a stance; false when no level gets there; nil when there are no more, and then
  -- whether those were all there are.
  local function candidate(world, A, item, enemy, k)
    local melee = item.W.class == "melee"
    local list = melee and beside(world, A, item, enemy) or item.family == "placed" and item.W.class ~= "sentry" and close(world, A, item, enemy) or ranked(world, A, item, enemy)
    if not list[k] and not list.every and item.W.class == "gun" then finer(world, A, item, enemy, list) end
    local p = list[k]
    if not p then return nil, list.every end
    local s = way(world, A.reaches, melee and p.node or p)
    if s and melee then s.id, s.pos, s.spot, s.node, s.goal = s.id .. "+" .. p.want, p.spot, p.spot, nil, p.node end
    return s or false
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
