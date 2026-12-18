-- The planner on the recorded worlds (plan_world.lua), and its rules on made-up ones.
local H = require("harness")
local PW = require("plan_world")
local ns, _, wum = PW.plugin()
local PLAN, SCORE, FAMILY, LEVELS, RAND, NAV, MOVE, PHYS = ns.PLAN, ns.SCORE, ns.FAMILY, ns.LEVELS, ns.RAND, ns.NAV, ns.MOVE, ns.PHYS
local check = H.check

-- ------------------------------------------------------------ RAND
do
  local a, b = RAND.new(5), RAND.new(5)
  local same, lo, hi = true, 1, 0
  for _ = 1, 1000 do
    local x = a()
    same, lo, hi = same and x == b(), math.min(lo, x), math.max(hi, x)
  end
  check(same and lo >= 0 and hi < 1 and hi - lo > 0.9, "a seed gives the same numbers in [0, 1)")
  check(RAND.seed(1, "a") == RAND.seed(1, "a") and RAND.seed(1, "a") ~= RAND.seed("1a"), "seeds")
end

-- ------------------------------------------------------------ NAV: the quickest way, the allowances
do
  local raw = {cell = 20, nodes = {{0, 10, 0, 0}, {20, 10, 0, 0}, {40, 10, 0, 0}, {40, 10, 20, 0}, {200, 3, 0, 0}},
    links = {{1, 2, "walk", 100}, {2, 3, "walk", 100}, {1, 3, "jump", 150}, {3, 4, "backflip", 10}, {3, 5, "walk", 10}}}
  local g = NAV.index(raw, function() end)
  local function reach(o) return NAV.reach(g, 1, o, function() end) end
  check(reach{}.ms[3] == 200 and not reach{}.ms[4], "walks only")
  check(reach{jump = true}.ms[3] == 150, "jumps where it may")
  check(reach{jump = true, backflip = true}.ms[4] == 160, "backflips where it may")
  check(not reach{floor = 8}.ms[5] and reach{}.ms[5] == 210, "stays over the floor")
  check(not reach{maxMs = 150}.ms[3] and not reach{maxDist = 30}.ms[3], "time and distance")
  check(table.concat(NAV.path(reach{}, 5), " ") == "2 3 5", "the path")
end

-- ------------------------------------------------------------ SCORE
local function ctx(style, edit)
  local lv = PW.copy(LEVELS.get(5))
  local me = {slot = 0, side = 0, team = 0, health = 100, pos = PHYS.v(0, 0, 0)}
  local foe = {slot = 4, side = 1, team = 1, health = 100, pos = PHYS.v(100, 0, 0)}
  local pal = {slot = 8, side = 0, team = 2, health = 100, pos = PHYS.v(0, 0, 100)}
  local c = {lv = lv, me = me, style = style, bySlot = {[0] = me, [4] = foe, [8] = pal}, range = {[0] = 0, [4] = 100, [8] = 100},
    nearest = {foe}, world = {side = 0, team = 0, worms = {me, foe, pal}, enemies = {foe}, human = {}, left = {[0] = 2, [1] = 2, [2] = 2},
      sideLeft = {[0] = 3, [1] = 2}, drums = {}, mines = {}}}
  if edit then edit(c) end
  return c
end
local function row(slot, damage, drown) return {slot = slot, damage = damage, drown = drown or 0, fall = 0} end
do
  local item = {k = {family = "parabolic"}, worth = 1, cost = 0}
  local function value(c, ...) return (SCORE.effect(c, item, {...})) end
  local c = ctx()
  check(value(c, row(4, 60)) > value(c, row(4, 30)), "more damage is worth more")
  check(value(c, row(4, 100)) > value(c, row(4, 99)) + 30, "a kill is worth more than its last point")
  check(value(c, row(4, 10, 1)) > value(c, row(4, 50)), "drowning kills")
  check(value(c, row(4, 30), row(8, 30)) < 0 and math.abs(value(c, row(8, 30)) + 90) < 1e-6, "an ally's health counts three times")
  check(value(c, row(0, 30)) < 0, "one's own health counts")
  local no = {}
  for _, k in ipairs(ns.PERSONAS.AXES) do no[k] = 0.5 end
  no.loyalty = 0
  check(SCORE.ally(ctx(no)) == 1.5, "a disloyal persona at 1.5 times, not less")
  check(SCORE.ally(ctx(no, function(x) x.lv.weights.ally = 0.1 end)) == 1.5, "and no level under it")
  -- a persona changes an effect by a half at the most, whatever it is like
  local r, lo, hi = RAND.new(1), 9, 0
  for _ = 1, 500 do
    local s = {}
    for k in pairs(no) do s[k] = r() < 0.5 and 0 or 1 end
    local f = {killed = r() < 0.5 and 1 or 0, weak = r() < 0.5, self = r() < 0.5 and 9 or 0, far = r() < 0.5, revenge = r() < 0.5}
    local k = SCORE.liking(ctx(s), {k = {family = r() < 0.5 and "melee" or "x", clone = r() < 0.5}}, f)
    lo, hi = math.min(lo, k), math.max(hi, k)
  end
  check(lo >= 0.5 and hi <= 1.5 and lo < 0.6 and hi > 1.4, "a persona's liking is 0.5 to 1.5")
  local line = ctx(nil, function(x) x.world.line = 50 x.world.ray = function() return 0 end end)
  local low = SCORE.place(line, {pos = PHYS.v(0, 40, 0), ms = 0})
  check(low < SCORE.place(line, {pos = PHYS.v(0, 60, 0), ms = 0}) - 10, "over Sandtide's line is better")
  local function gap(level)
    local c = ctx(nil, function(x) x.world.line = 50 x.world.water = -1000 x.world.ray = function() return 0 end x.lv = LEVELS.get(level) end)
    return SCORE.place(c, {pos = PHYS.v(0, 60, 0), ms = 0}) - SCORE.place(c, {pos = PHYS.v(0, 40, 0), ms = 0})
  end
  check(gap(3) > 20 and gap(3) < 30, "CPU3 weighs the line as before: " .. gap(3))
  check(gap(5) > 200 and gap(6) > 400 and gap(6) > gap(5), "CPU5 and God weigh it like a kill: " .. gap(5) .. " " .. gap(6))
end

-- ------------------------------------------------------------ the choice
do
  local function list(...)
    local out = {}
    for i, v in ipairs{...} do out[i] = {value = v, score = v, order = i, item = {k = {}}, option = {}, facts = {killed = 0, drown = 0, hurt = 1}} end
    return out
  end
  local god, cpu5 = PW.copy(LEVELS.get(6)), PW.copy(LEVELS.get(5))
  god.choice.temperature, cpu5.choice.temperature = 0, 0       -- the fitted levels pick by luck; these cases are the best-first rule
  local l = list(100, 96, 90)
  l[2].facts.killed, l[3].facts.killed = 1, 2
  check(PLAN.pick(god, l) == l[2], "God: the flashiest within 5 %")
  check(PLAN.pick(cpu5, l) == l[1], "CPU 5: the best")
  check(PLAN.pick(god, {}) == nil, "nothing to choose from")
  local hot = {choice = {temperature = 0.2, styleMargin = 0}}
  local r, n = RAND.new(3), {0, 0, 0}
  l = list(100, 90, 50)
  for _ = 1, 4000 do
    local c = PLAN.pick(hot, l, r)
    n[c.order] = n[c.order] + 1
  end
  -- e^0 : e^-0.5 : e^-2.5
  check(math.abs(n[1] / 4000 - 0.592) < 0.03 and math.abs(n[2] / 4000 - 0.359) < 0.03 and n[3] > 100, "the softmax's shares")
end

-- ------------------------------------------------------------ the recorded worlds
local best = {}
for l in io.lines("tools/tests/fixtures/plan/exhaustive.txt") do
  local i, s = l:match("^(%d+) (%S+)")
  best[tonumber(i)] = tonumber(s)
end
-- The recorded worlds are whole matches (up to 32 worms, 150 item-target pairs): the 3000 units a fitted CPU level plans a duel
-- with are spent before the first shot there, so these worlds plan with 14000 (God's own 10000 stays).
local function WORK(level) return math.max(14000, LEVELS.get(level).search.workUnits) end
local function decide(i, slice, edit, o, each)
  local w = PW.world(i, slice, edit)
  o = o or {level = PW.level(i), persona = "neutral", seed = i, work = WORK(PW.level(i))}
  if o.work == nil then o.work = WORK(o.level) end
  return PW.run(function() return PLAN.decide(w, o) end, each)
end
check(#PW.snaps >= 50 and #best == #PW.snaps, "50 recorded worlds")

local K = PHYS.K.slice
local CALL = 500000          -- the sandbox's InstrPerCall
local slices, most, sum, all, share, under, attacks = 0, 0, 0, 0, 0, {}, 0
for i = 1, #PW.snaps do
  local lv = LEVELS.get(PW.level(i))
  local n = 0
  -- a plan in the budget; no slice near a call's instructions
  local p, k = decide(i, K, nil, {level = PW.level(i), persona = "neutral", seed = i, keep = true, work = WORK(PW.level(i))}, function(co)
    most, n = math.max(most, n), 0
    debug.sethook(co, function() if not PW.inLand then n = n + 500 end end, "", 500)
  end)
  most, slices = math.max(most, n), slices + k
  check(p.work <= WORK(PW.level(i)) + 1 and p.stance, "a plan in the budget, world " .. i)
  -- (a whole match's world can use its budget up before a shot: the fitted levels plan duels with 3000 units)
  if p.kind ~= "attack" then goto skip end
  attacks = attacks + 1
  do
  -- as good as trying everything
  local f = p.found[1]
  local s = f and PLAN.reweigh(p.ctx, f).score or 0
  sum, all, share = sum + s, all + best[i], share + math.min(1, s / best[i])
  if s < 0.9 * best[i] then under[#under + 1] = i .. " (" .. math.floor(100 * s / best[i]) .. " %)" end
  -- the same at any frame rate
  local text = PLAN.text(p)
  check(PLAN.text((decide(i, K / 2))) == text and PLAN.text((decide(i, K * 2))) == text, "the same plan with other slices, world " .. i)
  end
  ::skip::
end
check(attacks >= 20, "attacks among the recorded worlds: " .. attacks)
print(string.format("%d slices, the longest %d instructions", slices, most))
check(slices >= 2000 and most <= CALL / 2, "no slice over half a call's instructions: " .. most)
print(string.format("against trying everything: %.3f in all, %.3f a world at most 1; under 0.9: %s", sum / all, share / #PW.snaps, table.concat(under, ", ")))
check(sum >= 0.9 * all and share >= 0.75 * attacks, "close to trying everything (all worlds 0.9, a world 0.75 on average)")

-- ------------------------------------------------------------ a persona and a mood, and what they leave alone
do
  local a = decide(20, K, nil, {level = 6, persona = "neutral", seed = 1})
  check(PLAN.text((decide(20, K, nil, {level = 6, persona = "neutral", seed = 2}))) == PLAN.text(a), "God's plan has no luck in it")
  check(a.work <= WORK(6) + 1, "God's budget holds with the threat check")
end

-- ------------------------------------------------------------ the anytime rule: a deadline ends the search with its best
-- A duel cut from a recorded world (two teams, three worms each). The deadline is counted in work units here (world.now), which
-- is what the clock is in the game too: it moves as the plan does.
do
  local function duel(s)
    local me
    for _, r in ipairs(s.worms) do if r.slot == s.me then me = r end end
    local foe
    for _, r in ipairs(s.worms) do if r.side ~= me.side then foe = r.team break end end
    local keep, n = {}, {}
    for _, r in ipairs(s.worms) do
      if r.team == me.team or r.team == foe then
        n[r.team] = (n[r.team] or 0) + 1
        if n[r.team] <= 3 or r == me then keep[#keep + 1] = r end
      end
    end
    s.worms = keep
  end
  local function run(i, deadline)
    local w
    local p = PW.run(function()
      w = PW.world(i, K, duel)
      local o = {level = PW.level(i), persona = "neutral", seed = i, work = 30000}
      if deadline then o.deadline, o.now = deadline, function() return w.work end end
      return PLAN.decide(w, o)
    end)
    return p
  end
  local n, late, short, over, same = 0, 0, 0, 0, 0
  for i = 1, 24 do
    local base = run(i)
    if base.kind == "attack" then
      n = n + 1
      local now = run(i, -1)                               -- no time at all: the first plan checked
      if now.kind == "attack" then late = late + 1 end
      check(now.work <= base.work, "no more work than the whole search, world " .. i)
      if now.work < base.work * 0.9 then short = short + 1 end
      local at = math.floor((now.work + base.work) / 2)
      local mid = run(i, at)
      if mid.work > math.max(at, now.work) + 1500 then over = over + 1 print("over", i, at, now.work, mid.work) end
      if PLAN.text(run(i, at)) == PLAN.text(mid) then same = same + 1 end
    end
  end
  print(string.format("anytime: %d attack worlds; %d attack with no time; %d cheaper than the whole search; %d over their deadline", n, late, short, over))
  check(n >= 10, "attacks to test the deadline on: " .. n)
  check(late >= 0.8 * n, "even with no time left there is a plan: " .. late .. " of " .. n)
  check(short >= 0.7 * n, "the deadline saves work: " .. short .. " of " .. n)
  check(over == 0, "plans end at their deadline (within a step and the choice)")
  check(same == n, "the same deadline gives the same plan")
end

-- ------------------------------------------------------------ nothing to do, and no luck
do
  local nothing = function(s) s.ammo = {kUtilitySkipGo = -1} end
  local p = decide(20, K, nothing, {level = 5, persona = "neutral", seed = 1})
  check(p.kind == "move" and p.stance.kind == "walk", "without weapons it walks")
  p = decide(20, K, function(s) nothing(s) s.turnMs = 0 end, {level = 5, persona = "neutral", seed = 1})
  check(p.kind == "skip", "without time it skips")
  p = decide(20, K, function(s) s.ammo, s.turnMs = {}, 0 end, {level = 5, persona = "neutral", seed = 1})
  check(p.kind == "pass", "and without Skip Go it waits")
  p = decide(20, K, nil, {level = 5, persona = "neutral", seed = 1, work = 1})
  check(p.kind and p.stance, "with no budget at all there is still a plan")
  local extras = MOVE.extras
  MOVE.extras = {}                                  -- the flight stances are tested in test_flight
  MOVE.set(function(w) return {{id = "here", kind = "here", pos = w.me.pos, ms = 0, dist = 0}, {id = "x", kind = "walk", pos = w.me.pos, ms = 0, dist = 0}} end)
  check(decide(20, K, nil, {level = 5, persona = "neutral", seed = 1}).stances == 2, "the stances come from MOVE.set's provider")
  MOVE.extras = extras
  MOVE.set()
end

-- ------------------------------------------------------------ the heap: 8 teams, 32 worms, Caldera
do
  local function eight(s)
    s.human = {}
    for i, w in ipairs(s.worms) do
      w.team = (i - 1) // 4
      w.side = w.team // 2
      s.human["t" .. w.team] = true
    end
  end
  PW.world(1)
  local peak = 0
  local p = decide(1, K, eight, {level = 6, persona = "neutral", seed = 1}, function() peak = math.max(peak, collectgarbage("count") - PW.own) end)
  local world = PW.world(1, nil, eight)
  check(#world.worms == 32 and #world.allies == 7 and #world.enemies == 24 and p.kind == "attack", "8 teams")
  print(string.format("heap: peak %.1f MB (the test's own land, %.1f MB, left out)", peak / 1024, PW.own / 1024))
  check(peak <= 12 * 1024, "the heap stays under 12 MB")
end

-- ------------------------------------------------------------ THINK: an error in a plan is a fallback, not a stuck turn
do
  local decided = PLAN.decide
  wum.game.tick = wum.game.tick or function() return 0 end
  local world = ns.WORLD.capture
  ns.WORLD.capture = function() return {ammo = {kUtilitySkipGo = -1}, work = 0} end
  PLAN.decide = function() error("boom") end
  local j = ns.THINK.start{level = 5, seed = 1}
  ns.THINK.step(1)
  check(j.done and j.plan.kind == "skip" and j.plan.why == "error", "an error skips the turn")
  check(ns.THINK.waited(j, 1e6) == 0, "no overrun")
  PLAN.decide = function() while true do coroutine.yield("slice") end end
  j = ns.THINK.start{level = 5, seed = 1}
  for i = 1, 9 do ns.THINK.step((i - 1) % 3 + 1) end
  check(not j.done and j.frames == 3, "a plan over several frames")
  ns.THINK.cancel()
  ns.THINK.step(1)
  check(j.frames == 3, "cancelled")
  PLAN.decide, ns.WORLD.capture = decided, world
end

-- ------------------------------------------------------------ families
do
  local none = FAMILY.unregistered()
  check(FAMILY.of(ns.KNOW.STOCK.kWeaponBazooka) and FAMILY.of(ns.KNOW.STOCK.kUtilitySkipGo), "who plays what")
  local model = {estimate = function() return 1e6 end, solve = function() return {{flat = 1e6}} end}
  local name = none[1]
  if name then          -- (every panel item has a family by now)
    FAMILY.register("test", model, {ns.KNOW.STOCK[name].key})
    check(FAMILY.of(ns.KNOW.STOCK[name]) == model and #FAMILY.unregistered() == #none - 1, "a model for one item")
  end
  check(not pcall(FAMILY.register, "test", {}), "a model without its functions is refused")
end

-- ------------------------------------------------------------ a way to a place that takes too long is cut at the deadline
do
  local spent = false
  ns.MOVE.extra(function(world, lv, out)
    if not world.slowExtra then return end
    while true do
      world.pause(1)           -- a long search of its own: it only stops when the pause says so
      world.tick = world.tick + 1
    end
  end)
  local function run(deadline)
    local w
    local p = PW.run(function()
      w = PW.world(4, K)
      w.slowExtra, w.tick = true, 0
      return PLAN.decide(w, {level = 4, persona = "neutral", seed = 4, work = 3000, deadline = deadline, now = function() return w.tick end})
    end)
    return p, w
  end
  local p, w = run(5000)
  check(w.tick >= 5000 - 300 - 0.2 * 5000 - 5 and w.tick <= 5000, "the extra stopped at the deadline less its reserve: " .. w.tick)
  check(p.kind and p.stance, "and there is a plan")
  local _, w2 = run(nil)
  check(w2.tick > 0 and w2.tick <= 0.4 * 1000 * LEVELS.get(4).pacing.thinkMedianSec + 5, "with no deadline, at a share of the think time: " .. w2.tick)
end

-- ------------------------------------------------------------ the execution (Grave Spade): taken by the level's mechanics share squared
do
  local function list(execute) return {{kind = "attack", item = {execute = nil}, score = 90}, {kind = "attack", item = {execute = execute}, score = 80}} end
  local function share(level, execute, seeds)
    local n = 0
    for seed = 1, seeds do
      if PLAN.execution(LEVELS.get(level), list(execute), seed) then n = n + 1 end
    end
    return n / seeds
  end
  check(share(6, 1, 200) == 1 and share(5, 1, 200) == 1, "God and CPU5 take it every time")
  local s1, s3, s4 = share(1, 0.25, 2000), share(3, 0.625, 2000), share(4, 0.8125, 2000)
  check(s1 > 0.03 and s1 < 0.1, "CPU1 about 6 %: " .. s1)
  check(s3 > 0.33 and s3 < 0.45, "CPU3 about 39 %: " .. s3)
  check(s4 > 0.6 and s4 < 0.72, "CPU4 about 66 %: " .. s4)
  check(PLAN.execution(LEVELS.get(6), {{kind = "attack", item = {}, score = 90}}, 1) == nil, "nothing to execute with")
  check(PLAN.execution(LEVELS.get(6), {{kind = "attack", item = {execute = 1}, score = 0}}, 1) == nil, "a shot that does nothing is not taken")
  local l = list(1)
  check(PLAN.execution(LEVELS.get(6), l, 7) == PLAN.execution(LEVELS.get(6), l, 7) and PLAN.execution(LEVELS.get(6), l, 7) == l[2], "the same seed, the same answer")
end

H.finish("planner")
