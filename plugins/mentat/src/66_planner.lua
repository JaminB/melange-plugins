-- PLAN: chooses what a worm does this turn.
--
--   PLAN.decide(world, o) -> plan      o: level (1..6), persona (id) or style (its vector), mood ({target = team}), seed, recent (the
--                                      rules names of the team's last items), work (instead of the level's)
--
--   o.force: {weapon, target (a slot), stance (an id): only that; ban = {[weapon name] = true}: not those; order = true: a
--            player's choice (the phone): taken whatever the level thinks of it, where it does anything at all}
--
--   PLAN.listing(world, o) -> {{name, key, ammo, targets = {slot...}}...}: every aimed weapon with ammo, at every enemy
--   PLAN.options(world, o) -> the same, each with here = {slot...}: those with a confirmed shot from where the worm stands
--     o.force.safe (with order): only a shot that keeps the worm's own side out of harm (the phone's unordered shot)
--     o.force.kind (with order): only a shot that, as it was flown, hurts none of its own side (every shot of a phone)
--   PLAN.prober(world, o) -> ctx, entries, try: one item at one target from one place at a time (the phone's: 73_seek.lua)
--   o.places: a function(world) -> the stances, in MOVE.provider's place (the phone's: PLAN.here)
--
-- Runs in a coroutine: the search gives up the frame by itself (PHYS.queries). Its budget is work, not time: the same world,
-- level, persona and seed give the same plan at any frame rate. One exception, the anytime rule: when the world has a deadline
-- (world.deadline, in the ms of world.now(): the end of the think time the level drew), the search stops at it, once it has
-- one plan it has checked precisely, and the best of what it has found stands. Only the owner's machine plans, and it plays
-- the plan through replicated inputs, so the time it stopped at is not something the peers must agree on.
--
--   plan = {kind = "attack" | "move" | "skip" | "pass", level, persona, seed, work, stance, score, ...
--     attack: item (weapon name), key (its rules name), family, target {id, slot, pos}, option (the family's own: yaw, pitch,
--             hold, fuse...), retreat (a stance, or nil), rows (what it expects), try (KNOW.markTried it once it is played)
--     move:   walk to the stance and end the turn there. skip: Skip Go. pass: let the turn run out
--     ranked: the best plans it knew, {item, target, stance, score, value}; why: how it chose}
--
-- The search, inside the budget:
--   1. every item against every target: what it could be worth there (no land query)
--   2. from the most promising on, best first: places to aim at, shots, and precisely what the best of those do
--   3. the level's choice among the best of each item and target; before it, God checks what the enemy can answer
do
  local GOD = 0.85                 -- the search's share of God's budget; the rest is for the enemy's answer
  local MAX_TARGETS, KNOCKS = 12, 6
  local SHOTS = 4                  -- shots kept of one aim
  local COVER, PROMISE = 0.15, 0.25     -- how fast the search learns from shots that came to less (luck)
  local HOLD = 120                  -- ms left for the choice, the retreat and the frame it ends in, when a deadline stops the search
  local STOP = 0.35                 -- an idea worth less than this share of the best plan is not looked into

  -- ------------------------------------------------------------ the context of one decision
  local function wanted(force, k)
    if force.ban and force.ban[k.name] then return false end
    return not force.weapon or force.weapon == k.name or force.weapon == k.key
  end

  local function items(ctx)
    local world, lv, out = ctx.world, ctx.lv, {}
    local aw = lv.awareness
    if not KNOW.items then KNOW.build() end
    for _, name in ipairs(KNOW.order) do
      local k = KNOW.items[name]
      local n = world.ammo[name] or 0
      local model, family = FAMILY.of(k)
      if n ~= 0 and model and not k.taken and k.layer ~= "unknown" and wanted(ctx.force, k) then
        local own = not k.clone or aw.derived or (k.hint and aw.hints)
        local W = PHYS.weapon(own and name or k.base, aw.hints and k.hint or nil, own and k.clone and k.base or nil)
        if W then
          local prior = (lv.prior.item[k.share] or 1) * (lv.prior.family[k.family] or 1)
          local item = {k = k, name = name, W = W, model = model, family = family, index = #out + 1}
          item.worth = math.max(0.01, prior) * lv.weights.attack / 2 * LEARN.multiplier(k)
          if ctx.recent[k.share] then item.worth = item.worth * (1 - 0.5 * math.min(1, lv.weights.variety)) end
          item.cost = n > 0 and SCORE.C.ammo / math.min(3, n) or 0
          local rt = k.desc and k.desc.turn and k.desc.turn.retreatMs
          item.retreatMs = type(rt) == "number" and rt > 0 and rt or nil
          local once = k.hint and k.hint.once
          if once and once.effect == "kill" and aw.hints and KNOW.onceLeft(k, world.team) then item.execute = aw.mechanics end
          out[#out + 1] = item
        end
        world.pause(2)
      end
    end
    return out
  end

  local function context(world, o)
    local lv = assert(LEVELS.get(o.level), "no such level")
    local ctx = {world = world, level = o.level, lv = lv, me = world.me, mood = o.mood, recent = {}, bySlot = {}, range = {},
      nearest = {}, targets = {}, tried = 0, rings = {}}
    ctx.force = o.force or {}
    -- A player's order is judged with everything known, as the options that offered it were: the level asked for governs the
    -- walk and the aim, not whether the shot exists.
    if ctx.force.order then
      local all = LEVELS.get(LEVELS.GOD)
      ctx.lv = setmetatable({awareness = all.awareness, weights = all.weights}, {__index = lv})
      lv = ctx.lv
    end
    ctx.style, ctx.persona = o.style or PERSONAS.style(o.persona), o.persona
    for _, key in ipairs(o.recent or {}) do ctx.recent[key] = true end
    for _, w in ipairs(world.worms) do
      ctx.bySlot[w.slot] = w
      ctx.range[w.slot] = PHYS.dist(w.pos, world.me.pos)
    end
    for i, e in ipairs(world.enemies) do ctx.nearest[i] = e end
    table.sort(ctx.nearest, function(a, b)
      if ctx.range[a.slot] ~= ctx.range[b.slot] then return ctx.range[a.slot] < ctx.range[b.slot] end
      return a.slot < b.slot
    end)
    for i = 1, math.min(#ctx.nearest, MAX_TARGETS) do
      local e = ctx.nearest[i]
      ctx.targets[i] = {id = "w" .. e.slot, slot = e.slot, pos = e.pos}
    end
    -- a target that was asked for by name is one, however far down the list it is
    for i = MAX_TARGETS + 1, #ctx.nearest do
      local e = ctx.nearest[i]
      if e.slot == ctx.force.target then ctx.targets[#ctx.targets + 1] = {id = "w" .. e.slot, slot = e.slot, pos = e.pos} end
    end
    return ctx
  end

  local function targetsOf(ctx, item)
    local list, only = item.model.targets and item.model.targets(ctx, item) or ctx.targets, ctx.force.target
    if not only then return list end
    local out = {}
    for _, t in ipairs(list) do
      if t.slot == only then out[#out + 1] = t end
    end
    return out
  end

  -- fn() with the worm standing at the stance. Returns false when the budget ran out in it.
  local function standing(ctx, stance, fn)
    local me = ctx.me
    local home = me.pos
    me.pos = stance.pos
    local ok, err = pcall(fn)
    me.pos = home
    if ok then return true end
    if err == PHYS.SPENT then return false end
    error(err, 0)
  end

  -- One option as a candidate. guess: see SCORE.effect.
  local function weigh(ctx, stance, item, target, option, knocks, guess)
    local rows = item.model.effects and item.model.effects(ctx, option, item, knocks) or option.rows or {}
    rows = SCORE.merge(rows, SCORE.chain(ctx, item, option.pos))
    local v, f, gain, harm = SCORE.effect(ctx, item, rows, option.flat, guess)
    return {kind = "attack", item = item, target = target, stance = stance, option = option, rows = rows, facts = f, gain = gain,
      harm = harm, score = v + stance.worth}
  end

  local function byScore(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.order < b.order
  end
  local function byValue(a, b)
    if a.value ~= b.value then return a.value > b.value end
    if (a.try or false) ~= (b.try or false) then return a.try or false end
    return a.order < b.order
  end

  -- ------------------------------------------------------------ 1. what there is to try
  local function pairsOf(ctx)
    local out = {}
    for _, item in ipairs(ctx.items) do
      for ti, target in ipairs(targetsOf(ctx, item)) do
        local est = item.model.estimate(ctx, item, target)
        if est and est > 0 then out[#out + 1] = {item = item, target = target, est = est, order = item.index * 100 + ti} end
        ctx.world.pause(1)
      end
    end
    table.sort(out, function(a, b)
      if a.est ~= b.est then return a.est > b.est end
      return a.order < b.order
    end)
    ctx.world.pause(4)
    return out
  end

  -- A queue of things with a value v, the highest first (the oldest of equals).
  local function queue()
    local q, heap, n, order = {}, {}, 0, 0
    local function before(a, b)
      if a.v ~= b.v then return a.v > b.v end
      return a.order < b.order
    end
    function q.push(e)
      n, order = n + 1, order + 1
      e.order = e.order or order
      local i = n
      while i > 1 and before(e, heap[i // 2]) do
        heap[i] = heap[i // 2]
        i = i // 2
      end
      heap[i] = e
    end
    function q.pop()
      if n == 0 then return nil end
      local top, e = heap[1], heap[n]
      heap[n] = nil
      n = n - 1
      local i = 1
      while 2 * i <= n do
        local c = 2 * i
        if c < n and before(heap[c + 1], heap[c]) then c = c + 1 end
        if before(e, heap[c]) then break end
        heap[i] = heap[c]
        i = c
      end
      if n > 0 then heap[i] = e end
      return top
    end
    return q
  end

  -- ------------------------------------------------------------ 2. the search
  -- One queue holds every idea, at what it looks to be worth so far. The best is taken out, looked into one step further, and
  -- what comes of it put back: an item and target -> a place to aim at, from each stance -> shots -> a shot flown as the engine
  -- will -> the same with the victims' flights, which is final.
  local function search(ctx, share)
    local world = ctx.world
    local limit, from = world.limit, world.work
    local q, known, best = queue(), {}, 0
    -- the anytime rule: past the deadline (less a little time for the choice, and for God's answer) the search is over
    local function late()
      local d = world.deadline
      if not d or #known == 0 then return false end      -- (an idea has to be known: the first shots are the least it can do)
      local left = d - world.now()
      return left <= 0 or left <= HOLD + (share < 1 and (1 - share) * (d - world.t0) or 0)
    end
    world.halt = function() return best > 0 and late() end
    local list = pairsOf(ctx)
    ctx.pairs = #list
    ctx.stage.pairs = world.now and world.now()
    local here = ctx.stances[1]
    for _, p in ipairs(list) do q.push{item = p.item, target = p.target, est = p.est, v = p.est + here.worth} end
    world.pause(2)

    local function aims(e)
      local look = e.item.model.look
      for _, a in ipairs(look and look(ctx, e.item, e.target) or {{e.target, e.est}}) do
        for _, s in ipairs(ctx.stances) do q.push{item = e.item, target = a[1], stance = s, v = a[2] + s.worth, promise = a[2] + s.worth} end
        world.pause(1)
      end
    end
    -- What became of earlier shots at a target, as a share of what they promised: from the same stance (it may be in cover),
    -- and with the same item (the place looked better than it is).
    local luck = {}
    local function keys(e)
      local t = tostring(e.target.slot or e.target.id)
      return t .. e.stance.id, t .. e.item.name
    end
    local function learn(e, share)
      local a, b = keys(e)
      share = math.max(0, math.min(1, share))
      luck[a] = (luck[a] or 1) + (share - (luck[a] or 1)) * COVER
      luck[b] = (luck[b] or 1) + (share - (luck[b] or 1)) * PROMISE
    end
    local function hope(e)
      local a, b = keys(e)
      return e.promise * (luck[a] or 1) * (luck[b] or 1)
    end
    local function shots(e)
      ctx.tried = ctx.tried + 1
      local top = {}
      for i, o in ipairs(e.item.model.solve(ctx, e.stance, e.item, e.target, "scan")) do
        local c = weigh(ctx, e.stance, e.item, e.target, o, "glance")
        c.order = i
        if c.gain > 0.5 then top[#top + 1] = c end
      end
      table.sort(top, byScore)
      learn(e, top[1] and top[1].score / e.promise or 0)
      for i = 1, math.min(SHOTS, #top) do
        local c = top[i]
        known[#known + 1] = c
        c.order = #known
        q.push{c = c, v = c.score}
      end
      world.pause(1)
    end
    local function further(e)
      local c = e.c
      local d
      if not c.flown then
        local o = c.item.model.solve(ctx, c.stance, c.item, c.target, "full", c.option)[1]
        d = o and weigh(ctx, c.stance, c.item, c.target, o, "glance")
        if d then d.flown = true end
      else
        d = weigh(ctx, c.stance, c.item, c.target, c.option, KNOCKS)
        d.full = true
        best = math.max(best, d.score)
        ctx.hit = ctx.hit or d.gain > 0.5 and (not ctx.force.accept or ctx.force.accept(d))
      end
      if not d or d.gain <= 0.5 then
        c.gain = 0        -- it turned out to do nothing
        return
      end
      d.order = c.order
      known[c.order] = d
      if not d.full then q.push{c = d, v = d.score} end
    end

    while world.work - from < (limit - from) * share and not late() do
      local e = q.pop()
      while e and e.stance do     -- an aim, at what is left of its promise by now
        local v = hope(e)
        if v >= e.v - 1 then break end
        e.v, e.order = v, nil
        q.push(e)
        e = q.pop()
        world.pause(0.4)
      end
      if not e or (not ctx.force.order and e.v < best * STOP) then break end
      world.did(1)
      local step = e.c and further or e.stance and shots or aims
      if not standing(ctx, (e.c or e).stance or here, function() step(e) end) then break end
      if ctx.force.first and ctx.hit then break end
    end

    world.halt = nil
    if best <= 0 and late() then
      -- the time is up and nothing is checked precisely: the best ideas are, one after the other, until one is
      local top = {}
      for _, c in ipairs(known) do
        if c.gain > 0.5 and not c.full then top[#top + 1] = c end
      end
      table.sort(top, byScore)
      world.limit = math.huge
      for i = 1, math.min(4, #top) do
        if best > 0 then break end
        standing(ctx, top[i].stance, function()
          local c = top[i]
          for _ = 1, 2 do
            if c.full or c.gain <= 0.5 then break end
            further{c = c}
            c = known[top[i].order]
          end
        end)
      end
    end
    local out = {}
    for _, c in ipairs(known) do
      if c.gain > 0.5 then out[#out + 1] = c end
    end
    table.sort(out, function(a, b)
      if a.full ~= b.full then return a.full or false end   -- what was never checked comes after what was
      return byScore(a, b)
    end)
    world.pause(4)
    return out
  end

  -- ------------------------------------------------------------ 3. the choice
  -- True when a row of effects does a worm harm. (Only a phone's shots are asked this: computer teams weigh poison in their score.)
  local function bites(w, r)
    return r.damage + (r.fall or 0) > 0.5 or (r.drown or 0) > 0.05 or (r.poison or 0) > 0 and not w.poisoned
  end

  -- True when a candidate could hurt the worm's own side: by what it was flown to do, or because one of them stands so near
  -- where it goes off that the level's aiming error could take the blast there. A shot nobody flew in full is not trusted.
  local function harms(ctx, c)
    if not c.full then return true end
    local side = ctx.world.side
    for _, r in ipairs(c.rows) do
      local w = ctx.bySlot[r.slot]
      if w and w.side == side and bites(w, r) then return true end
    end
    local at = c.option.pos
    if not at then return true end
    local spread = SKILL.spread(ctx.lv, c.item.W)
    local near = (c.item.W.damageRadius or 0) + 30 + PHYS.dist(ctx.me.pos, at) * 2 * (spread.angle + spread.power)
    for _, w in ipairs(ctx.world.worms) do
      if w.side == side and PHYS.dist(w.pos, at) < near then return true end
    end
    return false
  end

  -- True when a candidate, as it was flown, does something to the enemy it was ordered at (not only to others beside it).
  local function strikes(ctx, c)
    local slot = ctx.force.target
    if not slot then return true end
    -- (a sentry gun does nothing as it lands: it is only ever stood where it sees the target, in its range)
    if c.option and c.option.how == "sentry" then return c.target.slot == slot end
    for _, r in ipairs(c.rows or {}) do
      local w = ctx.bySlot[r.slot]
      if r.slot == slot and w and bites(w, r) then return true end
    end
    return false
  end

  -- True when a candidate, as it was flown, hurts the worm's own side: the shot a player asked for is refused only for what is
  -- known, not for what a bad aim might do. One nobody flew in full is not known.
  local function hurts(ctx, c)
    if not c.full then return true end
    for _, r in ipairs(c.rows) do
      local w = ctx.bySlot[r.slot]
      if w and w.side == ctx.world.side and bites(w, r) then return true end
    end
    return false
  end

  -- The best plan of each item and target, with what the level's awareness lets it count for, best first.
  local function choices(ctx, found)
    local out, seen, known = {}, {}, 0
    for _, c in ipairs(found) do
      local k = c.item.k
      if not k.clone or (k.hint and ctx.lv.awareness.hints) then known = math.max(known, c.score) end
    end
    for _, c in ipairs(found) do
      local key = c.item.name .. "@" .. tostring(c.target.slot or c.target.id)
      if not seen[key] and (c.score > 0 or ctx.force.weapon) and not (ctx.force.safe and harms(ctx, c))
        and not (ctx.force.kind and (hurts(ctx, c) or not strikes(ctx, c))) then
        seen[key] = true
        local v, try
        if ctx.force.order then v = c.score else v, try = KNOW.judge(c.item.k, ctx.lv.awareness, c.score, known) end
        if v then
          c.value, c.try = v, try == "try"
          out[#out + 1] = c
        end
      end
    end
    for _, s in ipairs(ctx.stances) do     -- a crate alone can be worth the turn
      if s.crate and s.worth > 0 and not ctx.force.order then
        out[#out + 1] = {kind = "move", stance = s, score = s.worth, value = s.worth, order = 1e6 + s.index}
      end
    end
    if ctx.force.weapon and #out > 0 then      -- a test forced an item: a crate walk does not stand in for it
      local attacks = {}
      for _, c in ipairs(out) do
        if c.kind == "attack" then attacks[#attacks + 1] = c end
      end
      if #attacks > 0 then out = attacks end
    end
    table.sort(out, byValue)
    return out
  end

  -- A level's pick from a list, best first: the softmax at its temperature (a share of the best plan's value), or at 0 the
  -- best, with the style tie-break. rnd() is in [0, 1).
  function PLAN.pick(lv, list, rnd)
    local best = list[1]
    if not best then return nil end
    local tau = lv.choice.temperature
    if tau > 0 then
      local T, sum, p = tau * math.max(best.value, 10), 0, {}
      for i, c in ipairs(list) do
        p[i] = math.exp((c.value - best.value) / T)
        sum = sum + p[i]
      end
      local x = rnd() * sum
      for i, c in ipairs(list) do
        x = x - p[i]
        if x < 0 then return c, "softmax " .. i .. " of " .. #list end
      end
      return best, "softmax"
    end
    if best.try then return best, "try" end
    local pick, flash = best, SCORE.flash(best)
    if lv.choice.styleMargin > 0 then
      for _, c in ipairs(list) do
        if c.value < best.value - math.abs(best.value) * lv.choice.styleMargin then break end
        local f = SCORE.flash(c)
        if f > flash then pick, flash = c, f end
      end
    end
    return pick, pick == best and "best" or "style"
  end

  -- The execution: an item that kills once a team and a worm in its reach (the Grave Spade) is taken where the level knows the
  -- mechanic well enough. The chance is the level's mechanics share squared: CPU1 6 %, CPU2 19 %, CPU3 39 %, CPU4 66 %, CPU5
  -- and God every time (gt-offline-bench O5: at 28 prepared chances CPU5 took 2, the stock-fitted softmax did not know a
  -- once-only kill is worth more than its damage). Returns the candidate, or nil.
  function PLAN.execution(lv, list, seed)
    if not lv.awareness.hints then return nil end
    for _, c in ipairs(list) do
      if c.kind == "attack" and c.item and c.item.execute and c.score > 0 then
        if RAND.new(RAND.seed(seed or 0, "execution"))() < lv.awareness.mechanics ^ 2 then return c end
        return nil
      end
    end
    return nil
  end

  -- God's look one turn ahead: what an enemy's plain shell could do to this worm at a spot, in points.
  local function threat(ctx, pos, dead)
    local world, W, x, n = ctx.world, ctx.shell, 0, 0
    local me, home = ctx.me, ctx.me.pos
    me.pos = pos
    for _, e in ipairs(ctx.nearest) do
      if not dead[e.slot] then
        n = n + 1
        if n > 2 then break end
        local s = SOLVER.solve(world, {slot = e.slot, pos = e.pos, side = e.side}, W, {slot = me.slot, pos = pos},
          {powerStep = 300, keep = 1, plain = true})[1]
        if s and s.miss < W.damageRadius then
          for _, r in ipairs(SOLVER.effects(world, W, s, 2)) do
            if r.slot == me.slot then
              local d = math.min(me.health, r.damage + r.fall)
              local pk = d >= me.health and 1 or r.drown
              x = math.max(x, pk * (me.health + SCORE.C.kill) + (1 - pk) * d)
            end
          end
        end
      end
    end
    me.pos = home
    return x * 0.5
  end

  -- Re-ranks the first plans by what the enemy can answer, and finds where each is best sat out.
  local CHECKED, SPOTS = 3, 4
  local function answer(ctx, list)
    standing(ctx, ctx.stances[1], function()
      for i = 1, math.min(CHECKED, #list) do
        local c = list[i]
        if c.kind == "attack" then
          local dead, spots = {}, {}
          for _, r in ipairs(c.rows) do
            local w = ctx.bySlot[r.slot]
            if r.drown > 0.5 or (w and r.damage + r.fall >= w.health) then dead[r.slot] = true end
          end
          if c.option.retreat then
            spots[1] = c.option.retreat
          else
            spots = MOVE.retreats(ctx.world, ctx.lv, c.stance, c.item.retreatMs or 3000)
            table.insert(spots, 1, {pos = c.stance.pos})
          end
          for j = 1, math.min(SPOTS, #spots) do
            local s = spots[j]
            local t = threat(ctx, s.pos, dead) + (ctx.world.line and s.pos.y < ctx.world.line and SCORE.C.line or 0)
            if not c.threat or t < c.threat - 1 then c.threat, c.safe = t, s.id and s or nil end
            if c.threat <= 0 then break end
          end
        end
      end
    end)
    -- a plan nobody checked counts as the checked ones did on average, so it does not pass them for that alone
    local sum, n = 0, 0
    for _, c in ipairs(list) do
      if c.threat then sum, n = sum + c.threat, n + 1 end
    end
    for _, c in ipairs(list) do c.value = c.value - (c.threat or n > 0 and sum / n or 0) end
    table.sort(list, byValue)
  end

  -- Where a worm waits after its shot: what the plan needs, what God found, or away from the nearest enemy. Away only where it
  -- is worth it: the spot has to be less exposed than the shooter's (stock retreats on about one attack turn in five).
  PLAN.RETREAT = 0.5      -- points of exposure a retreat has to take off
  local function retreat(ctx, c)
    if c.option.retreat or c.safe then return c.option.retreat or c.safe end
    local e = ctx.nearest[1]
    if c.threat or ctx.lv.weights.retreatDefensive <= 0 or not e then return nil end
    local limit, work = ctx.world.limit, ctx.world.work
    ctx.world.limit = nil           -- a score of 20 rays or so: they are not counted against the search's budget
    local ok, best = pcall(function()
      local here = SCORE.exposure(ctx, c.stance.pos)
      local pick, bestD = nil, PHYS.dist(e.pos, c.stance.pos) + 20
      for _, r in ipairs(MOVE.retreats(ctx.world, ctx.lv, c.stance, c.item.retreatMs or 3000)) do
        local d = PHYS.dist(r.pos, e.pos)
        if d > bestD and (not ctx.world.line or r.pos.y >= ctx.world.line) and SCORE.exposure(ctx, r.pos) <= here - PLAN.RETREAT then
          pick, bestD = r, d
        end
      end
      return pick
    end)
    ctx.world.limit, ctx.world.work = limit, work
    if not ok then error(best, 0) end
    return best
  end

  -- Nothing to attack with or at: to the best place, the nearer to an enemy the better; else Skip Go; else wait.
  local function fallback(ctx)
    local e = ctx.nearest[1]
    local best, bestV
    for _, s in ipairs(ctx.stances) do
      local v = s.worth - (e and PHYS.dist(s.pos, e.pos) / 20 or 0)
      if not bestV or v > bestV then best, bestV = s, v end
    end
    local kind = best.kind ~= "here" and "move" or (ctx.world.ammo.kUtilitySkipGo or 0) ~= 0 and "skip" or "pass"
    return {kind = kind, stance = best, score = 0, why = "nothing to attack"}
  end

  -- The context with its items and stances, ready to search.
  local function prepare(world, o)
    local ctx = context(world, o)
    world.limit = o.work or ctx.lv.search.workUnits
    ctx.items = items(ctx)
    ctx.shell = PHYS.weapon("kWeaponBazooka")
    -- (the phone names its places itself: ropes and flights are not looked for, which takes many frames and would not be used)
    ctx.stances = o.places and o.places(world, ctx) or MOVE.provider(world, ctx.lv)
    for i = #ctx.stances, 1, -1 do
      if ctx.force.stance and ctx.stances[i].id ~= ctx.force.stance and #ctx.stances > 1 then table.remove(ctx.stances, i) end
    end
    for i, s in ipairs(ctx.stances) do s.index, s.worth = i, -s.ms * SCORE.C.walk end
    standing(ctx, ctx.stances[1], function()
      for _, s in ipairs(ctx.stances) do s.worth = SCORE.place(ctx, s) end
      for i, t in ipairs(ctx.nearest) do
        if i <= MAX_TARGETS then t.soak = SCORE.soak(world, t) end
      end
    end)
    table.sort(ctx.stances, function(a, b)
      if a.worth ~= b.worth then return a.worth > b.worth end
      return a.index < b.index
    end)
    world.pause(2)
    return ctx
  end

  -- The items the search would consider for this world and level (the static arsenal check: tools/tests/test_arsenal_cover.lua).
  function PLAN.items(world, o) return items(context(world, o)) end

  function PLAN.decide(world, o)
    local stage = {start = o.now and o.now() or world.now and world.now()}
    world.now, world.deadline = o.now or world.now, o.deadline or world.deadline
    if world.now then world.t0 = world.t0 or world.now() end
    local ctx = prepare(world, o)
    ctx.stage = stage
    stage.prepared = world.now and world.now()
    stage.workPrepared, stage.extraMs = world.work, world.extraMs
    local lv = ctx.lv
    local god = lv.search.threatCheck and ctx.shell ~= nil
    local found = search(ctx, god and GOD or 1)
    stage.searched = world.now and world.now()
    local list = choices(ctx, found)
    if god and #list > 0 then answer(ctx, list) end
    local c, why = PLAN.execution(lv, list, o.seed), "execution"
    if not c then c, why = PLAN.pick(lv, list, RAND.new(o.seed or 0)) end
    local plan
    if c then
      plan = {kind = c.kind, stance = c.stance, score = c.score, value = c.value, why = why}
      if c.kind == "attack" then
        plan.item, plan.key, plan.family = c.item.name, c.item.k.share, c.item.family
        plan.target, plan.option, plan.rows, plan.try, plan.full = c.target, c.option, c.rows, c.try, c.full
        plan.retreat, plan.threat = retreat(ctx, c), c.threat
      end
    else
      plan = fallback(ctx)
    end
    stage.done = world.now and world.now()
    plan.stage = stage
    plan.level, plan.persona, plan.seed = o.level, o.persona, o.seed
    plan.work, plan.tried, plan.pairs, plan.stances, plan.nav = world.work, ctx.tried, ctx.pairs, #ctx.stances, world.nav ~= nil
    plan.ranked = {}
    for i = 1, math.min(6, #list) do
      local x = list[i]
      plan.ranked[i] = {item = x.item and x.item.name, target = x.target and x.target.id, stance = x.stance.id, score = x.score,
        value = x.value}
    end
    if o.dump then      -- calibration (shadow replays): every candidate with what a fit needs to re-weigh it
      plan.dump = {}
      for i, x in ipairs(list) do
        if i > 80 then break end
        local it = x.item
        plan.dump[i] = {key = it and it.k.share, name = it and it.name, family = it and it.k.family, model = it and it.family, tgt = x.target and (x.target.slot or x.target.id),
          value = x.value, score = x.score, place = x.stance.worth, harm = x.harm, cost = it and it.cost, worth = it and it.worth, gain = x.gain,
          try = x.try or nil, kind = x.kind}
      end
      plan.dumpPrior = {}
      for _, it in ipairs(ctx.items) do plan.dumpPrior[it.k.share] = it.worth end
    end
    if o.keep then plan.ctx, plan.found = ctx, found end     -- the tests look inside
    return plan
  end

  -- What a player may order: every weapon aimed at an enemy (REMOTE.aimable) that the team has, at every living enemy.
  local function listed(ctx)
    local slots = {}
    for _, e in ipairs(ctx.nearest) do slots[#slots + 1] = e.slot end
    table.sort(slots)
    local out, items = {}, {}
    if #slots == 0 then return out, items end
    for _, item in ipairs(ctx.items) do
      if REMOTE.aimable(item.k) then
        out[#out + 1] = {name = item.name, key = item.k.key, ammo = ctx.world.ammo[item.name], targets = slots}
        items[#out] = item
      end
    end
    return out, items
  end

  -- o.places for a search from where the worm stands, and nowhere else.
  function PLAN.here(world)
    local me = world.me
    return {{id = "here", kind = "here", pos = me.pos, ms = 0, dist = 0,
      node = world.nav and NAV.nearest(world.nav, me.pos, world.pause) or nil}}
  end

  local function fromHere(world, o)
    world.slice = PLAN.SLICE
    local work, forced, places = o.work, o.force, o.places
    o.work, o.force, o.places = math.huge, {stance = "here"}, PLAN.here
    local ctx = prepare(world, o)
    o.work, o.force, o.places = work, forced, places
    ctx.stage = {}
    return ctx
  end

  PLAN.PAIR = 2000
  PLAN.SLICE = 70       -- a smaller slice than a decision's: its pairs are short and heavy, and a call has its budget

  -- The list alone, before any shot is searched: cheap, so the player can choose at once.
  function PLAN.listing(world, o)
    world.slice = PLAN.SLICE
    local forced = o.force
    o.force = nil
    local ctx = context(world, o)
    o.force = forced
    world.limit = math.huge
    ctx.items = items(ctx)
    return (listed(ctx))
  end

  -- For the phone: the context of a search from where the worm stands, what it may order (PLAN.listing's, `items` beside it), and
  -- try(stance, item, slot): nil when that item has no shot at that target from there that hurts none of its own side, else
  -- "clear", or "near" when a poor aim could still hurt them. After nil: whether the only shots there are would hurt its own side,
  -- and whether the try ended at its limit, so that there may be one all the same. A try ends with the first shot it has confirmed, or at PLAN.PAIR.
  function PLAN.prober(world, o)
    local ctx = fromHere(world, o)
    ctx.home = ctx.stances[1]
    local entries, byEntry = listed(ctx)
    local function accept(c) return not hurts(ctx, c) and strikes(ctx, c) end
    local function try(stance, item, slot)
      stance.index, stance.worth = 1, 0
      ctx.items, ctx.stances, ctx.hit = {item}, {stance}, false
      ctx.force = {target = slot, order = true, first = true, accept = accept}
      world.limit = world.work + PLAN.PAIR
      local found = search(ctx, 1)
      local cut = world.work >= world.limit
      world.pause(2)
      if not ctx.hit then
        local own = false
        for _, c in ipairs(found) do own = own or c.full and strikes(ctx, c) or false end
        return nil, own, cut
      end
      local close = item.W.class == "gun" or item.W.class == "melee"      -- no blast to come near with
      for _, c in ipairs(found) do
        if accept(c) and (close or not harms(ctx, c)) then return "clear" end
      end
      return "near"
    end
    return ctx, entries, try, byEntry
  end

  -- The list, with each pair searched as an order is until one confirmed shot is found that hurts none of its own side, or
  -- PLAN.PAIR work is spent. `here` holds the targets that have one from where the worm stands; the others need a walk, if they
  -- can be hit at all (73_seek.lua). each(item, slot, how, own, cut): told of every pair as it is done.
  function PLAN.options(world, o, each)
    local ctx, out, try, byEntry = PLAN.prober(world, o)
    local stance = ctx.stances[1]
    for i, entry in ipairs(out) do
      local here = {}
      for _, t in ipairs(ctx.targets) do
        local how, own, cut = try(stance, byEntry[i], t.slot)
        if how then here[#here + 1] = t.slot end
        if each then each(entry.name, t.slot, how or false, own, cut) end
      end
      table.sort(here)
      entry.here = here
    end
    return out
  end

  -- For the tests: every item, target, stance and charge, precisely. Returns the best candidate (nil: none) and the context.
  function PLAN.exhaustive(world, o)
    o.work = math.huge
    local ctx = prepare(world, o)
    local best
    for _, stance in ipairs(ctx.stances) do
      standing(ctx, stance, function()
        for _, item in ipairs(ctx.items) do
          for _, target in ipairs(targetsOf(ctx, item)) do
            for _, option in ipairs(item.model.solve(ctx, stance, item, target, "all")) do
              local c = weigh(ctx, stance, item, target, option, KNOCKS)
              if c.gain > 0.5 and (not best or c.score > best.score) then best = c end
            end
          end
        end
      end)
    end
    return best, ctx
  end

  -- A candidate's score again, precisely.
  function PLAN.reweigh(ctx, c, knocks)
    local d
    ctx.world.limit = math.huge
    standing(ctx, c.stance, function()
      local o = c.option
      if not c.full and SOLVER.families[o.family] then
        SOLVER.refine(ctx.world, {slot = ctx.me.slot, pos = c.stance.pos, side = ctx.world.side}, c.item.W, c.target, o)
      end
      d = weigh(ctx, c.stance, c.item, c.target, o, knocks or KNOCKS)
    end)
    return d
  end

  -- A plan in one line: the log, and the tests' way to compare two.
  function PLAN.text(p)
    local o = p.option or {}
    local function n(x, f) return x and string.format(f or "%.4f", x) or "-" end
    return string.format("%s %s %s from %s yaw %s pitch %s hold %s fuse %s retreat %s score %s (%s)", p.kind, p.item or "-",
      p.target and p.target.id or "-", p.stance and p.stance.id or "-", n(o.yaw), n(o.pitch), n(o.hold, "%.0f"), n(o.fuse, "%.0f"),
      p.retreat and p.retreat.id or "-", n(p.score, "%.3f"), tostring(p.why))
  end
end
