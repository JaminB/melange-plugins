-- UTIL: the turn utilities the panel has besides Skip Go (src/64_family.lua): Flood, Surrender, Change Worm, Redbull (the Icarus
-- Potion), Bubble Trouble; and the Starburst. Each is a family model (src/64_family.lua) for its own item, keyed by the rules name.
--
-- Where an item has no stock numbers (what a bubble is worth, how far a flood rises) the value is a rule of thumb, set down as
-- such in docs/arsenal.md. A level's weights still move it, and the planner keeps every item a candidate at every level (a
-- weight never takes one to nothing). A utility that does not end the turn plays and then asks for another plan ("continue");
-- one that ends it (Flood, Surrender, Starburst) is the turn's last act.
--
--   UTIL.RISE         units the sea rises in a Flood (VERIFIED: water 0 -> 43, docs/re/arsenal.md item 14)
--   UTIL.hopeless(world) whether the alliance cannot win any more (Surrender's only use)
do
  local RISE, SOAK = 43, 0.6        -- units the flood climbs; the chance a worm it covers drowns (it can still run up a slope)
  UTIL.RISE = RISE
  local WEAK, WIN = 15, 0.12        -- hopeless: every worm of the side at or under WEAK health, and under WIN of the enemy's health
  local FUEL = 6                    -- flaps the potion's climb is limited to
  local STARBURST_FUSE = 3600       -- ms until the rocket carries the worm (3.5 s, VERIFIED hands-walkers.md)

  local function self(ctx) return {{id = "self", slot = ctx.me.slot, pos = ctx.me.pos}} end
  local function health(world, side, enemy)
    local sum = 0
    for _, w in ipairs(world.worms) do
      if (w.side ~= side) == enemy then sum = sum + w.health end
    end
    return sum
  end

  function UTIL.hopeless(world)
    local mine, theirs = health(world, world.side, false), health(world, world.side, true)
    if theirs <= 0 then return false end
    for _, w in ipairs(world.worms) do
      if w.side == world.side and w.health > WEAK then return false end
    end
    return mine < WIN * theirs
  end

  -- What a worm is worth to the one who owns it, for a rule of thumb: its health and the kill.
  local function stake(w) return w.health + SCORE.C.kill end

  local function here(stance) return stance.kind == "here" end
  -- A test forced this item (MENTAT_TEST.exec{weapon = ...}): it is used wherever it can be, whatever it is worth there.
  local FORCED = 10000
  local function forced(ctx, item) return ctx.force.weapon ~= nil and (ctx.force.weapon == item.name or ctx.force.weapon == item.k.key) end
  local function bonus(ctx, item) return forced(ctx, item) and FORCED or 0 end

  local MODELS = {}
  local function register(key, m)
    m.targets = m.targets or self
    FAMILY.register("turn utility", m, {key})
    MODELS[key] = m
  end

  -- ------------------------------------------------------------ Flood: the sea rises, the low worms drown
  -- A worm whose feet are under the new sea drowns unless it can climb out: SOAK of them do. Rows are as a shell's.
  local function floodRows(ctx)
    local world, rows = ctx.world, {}
    local top = world.water + RISE
    for _, w in ipairs(world.worms) do
      if w.pos.y < top - 8 then rows[#rows + 1] = {slot = w.slot, damage = 0, fall = 0, drown = SOAK} end
    end
    return rows
  end
  register("Flood", {
    estimate = function(ctx, item)
      local gain = bonus(ctx, item)
      for _, r in ipairs(floodRows(ctx)) do
        local w = ctx.bySlot[r.slot]
        if w and w.side ~= ctx.world.side then gain = gain + SOAK * stake(w) end
      end
      return gain
    end,
    solve = function(ctx, stance, item)
      if not here(stance) then return {} end
      return {{how = "flood", rows = floodRows(ctx), yaw = ctx.me.yaw, flat = bonus(ctx, item)}}
    end,
  })

  -- ------------------------------------------------------------ Surrender: only when the side cannot win
  register("Surrender", {
    estimate = function(ctx, item) return (UTIL.hopeless(ctx.world) or forced(ctx, item)) and 1 + bonus(ctx, item) or nil end,
    solve = function(ctx, stance, item)
      if not here(stance) or not (UTIL.hopeless(ctx.world) or forced(ctx, item)) then return {} end
      return {{how = "surrender", rows = {}, flat = 1 + bonus(ctx, item)}}
    end,
  })

  -- ------------------------------------------------------------ Change Worm: a better placed worm of the team plays on
  -- Better placed: nearer the nearest enemy by 150 units or more, with the health to stand there; worth a point a 50 units
  -- (rule of thumb), at most 8. Only when the worm that plays now is weak or far.
  local function switchTo(ctx, item)
    local me, best, bestV = ctx.me, nil, forced(ctx, item) and -1e9 or 0
    local mine = ctx.nearest[1] and ctx.range[ctx.nearest[1].slot] or 0
    for _, w in ipairs(ctx.world.allies) do
      if w.team == me.team and (w.health >= 30 or forced(ctx, item)) then
        local d = math.huge
        for _, e in ipairs(ctx.world.enemies) do d = math.min(d, PHYS.dist(e.pos, w.pos)) end
        local v = math.min(8, (mine - d) / 50) + (me.health < 30 and w.health > me.health * 2 and 2 or 0)
        if v > bestV + 1e-9 then best, bestV = w, v end
      end
    end
    return best, bestV
  end
  register("SelectWorm", {
    estimate = function(ctx, item)
      local w, v = switchTo(ctx, item)
      return w and v + bonus(ctx, item) or nil
    end,
    solve = function(ctx, stance, item)
      if not here(stance) then return {} end
      local w, v = switchTo(ctx, item)
      if not w or (v <= 0.5 and not forced(ctx, item)) then return {} end
      return {{how = "select", to = w.slot, rows = {}, flat = math.max(v, 0) + bonus(ctx, item), continues = true}}
    end,
  })

  -- ------------------------------------------------------------ Bubble Trouble: a shield for the worm that is seen
  local function bubble(ctx, item)
    local me = ctx.me
    local seen = SCORE.exposure(ctx, me.pos, false)
    local v = seen * 0.5 + (me.health < 40 and 3 or 0) + (me.poisoned and 1 or 0)
    if forced(ctx, item) then return math.max(v, 1) + bonus(ctx, item) end
    return v > 0.6 and v or nil
  end
  register("BubbleTrouble", {
    estimate = bubble,
    solve = function(ctx, stance, item)
      local v = here(stance) and bubble(ctx, item)
      return v and {{how = "bubble", rows = {}, flat = v, continues = true}} or {}
    end,
  })

  -- ------------------------------------------------------------ Redbull: wings for a climb the legs cannot make
  -- Worth the crate it reaches (half, for the risk of the fall), or the way out from under Sandtide's line.
  local function climb(ctx, item)
    local me, world = ctx.me, ctx.world
    local best, h, bestV = nil, 0, 0
    for i, c in ipairs(world.crates) do
      local up = c.pos.y - me.pos.y
      local far = math.sqrt((c.pos.x - me.pos.x) ^ 2 + (c.pos.z - me.pos.z) ^ 2)
      if up >= 30 and far <= 150 then
        local v = 0.5 * SCORE.crate(ctx, c)
        if v > bestV then best, h, bestV = i, up + 5, v end
      end
    end
    if world.line and me.pos.y < world.line then
      local v = SCORE.C.line * 0.7 * ctx.lv.awareness.mechanics
      if v > bestV then best, h, bestV = nil, world.line - me.pos.y + 10, v end
    end
    if forced(ctx, item) then return {height = math.max(h, 40), crate = best, flat = bestV + bonus(ctx, item)} end
    return bestV > 0 and {height = h, crate = best, flat = bestV} or nil
  end
  register("Redbull", {
    estimate = function(ctx, item)
      local c = climb(ctx, item)
      return c and c.flat or nil
    end,
    solve = function(ctx, stance, item)
      local c = here(stance) and climb(ctx, item)
      if not c then return {} end
      return {{how = "redbull", height = c.height, rows = {}, flat = c.flat, continues = true}}
    end,
  })

  -- ------------------------------------------------------------ Starburst: the worm rides the rocket into a crowd
  -- The worm dies in it. So it is worth a kill of two or more enemies or one enemy when the side is hopeless; the rows say so.
  local function starburstRows(ctx, target)
    local W = PHYS.weapon("kWeaponStarburst")
    if not W then return nil end
    local rows = BLAST.at(ctx.world, W, target.pos, 0)
    rows[#rows + 1] = {slot = ctx.me.slot, damage = ctx.me.health, fall = 0, drown = 0, kill = 1}
    return rows
  end
  local function clear(ctx, target)
    local me = ctx.me
    return not ctx.world.ray(me.pos.x, me.pos.y + 10, me.pos.z, target.pos.x, target.pos.y + 10, target.pos.z)
  end
  register("Starburst", {
    estimate = function(ctx, item, target)
      local rows = starburstRows(ctx, target)
      if not rows then return nil end
      return math.max(0, (SCORE.effect(ctx, item, rows, 0, false))) + bonus(ctx, item) + (forced(ctx, item) and 1 or 0)
    end,
    solve = function(ctx, stance, item, target)
      if not here(stance) or not clear(ctx, target) then return {} end
      local rows = starburstRows(ctx, target)
      if not rows then return {} end
      local p, t = ctx.me.pos, target.pos
      local d = PHYS.dist(p, t)
      return {{how = "starburst", yaw = math.atan(t.x - p.x, t.z - p.z), pitch = math.asin(math.max(-1, math.min(1, (t.y - p.y) / math.max(d, 1)))),
        pos = t, rows = rows, flat = bonus(ctx, item), fatal = true}}
    end,
  })

  -- ------------------------------------------------------------ the executor's part
  local function ammoOf(T, name)
    local a = wum.game.ammo and wum.game.ammo(T.team)
    return a and a[name]
  end
  local function active() return wum.game.activeWorm and wum.game.activeWorm() end
  local function press(T, what) return EXEC.call(T, what, "fire", {holdTicks = 6}) end
  -- ok: true when the effect was seen, false when it was not, nil for a line that only says what was done
  local function logUse(T, plan, effect, ok)
    U.log("info", string.format("arsenal: turn %d team %d %s: %s level %s%s", T.index, T.team, plan.item, effect, tostring(T.level),
      ok == true and " [ok]" or ok == false and " [no effect seen]" or ""))
  end
  -- EXEC.wait that says so when the turn ends in it (the executor then stops the turn's coroutine by an error: passed on).
  local function watch(T, plan, what, limit, fn)
    local ok, r = pcall(EXEC.wait, limit, fn)
    if not ok then
      logUse(T, plan, what .. ": the turn ended first")
      error(r, 0)
    end
    return r
  end
  -- Whether an item of limited ammo was used: the panel's count went down (it lags a few frames).
  local function spent(T, name, before)
    if before == nil or before < 0 then return true end
    return EXEC.wait(2000, function() return (ammoOf(T, name) or before) < before end)
  end

  function MODELS.Flood.exec(T, plan)
    local before, water = ammoOf(T, plan.item), (wum.game.match() or {}).waterLevel or 0
    local ok, why = press(T, "flood")
    if not ok then return nil, why end
    logUse(T, plan, "flood: pressed")
    local rose = watch(T, plan, "flood", 15000, function() return ((wum.game.match() or {}).waterLevel or 0) > water + 1 end)
    logUse(T, plan, string.format("flood: water %.0f -> %.0f, ammo %s -> %s", water, (wum.game.match() or {}).waterLevel or 0,
      tostring(before), tostring(ammoOf(T, plan.item))), rose)
    return true
  end

  function MODELS.Surrender.exec(T, plan)
    local ok, why = press(T, "surrender")
    if not ok then return nil, why end
    logUse(T, plan, "surrender: pressed")
    local out = watch(T, plan, "surrender", 8000, function()
      for _, w in ipairs(wum.game.worms() or {}) do
        if w.team == T.team and w.alive then return false end
      end
      return true
    end)
    logUse(T, plan, out and "the team is out" or "the team still stands after 8 s", out)
    return true
  end

  function MODELS.SelectWorm.exec(T, plan)
    local to = plan.option.to
    local ok, why = press(T, "change worm")
    if not ok then return nil, why end
    if not EXEC.wait(2000, function() return (wum.pilot.status() or {}).choosing end) then return nil, "no-select" end
    ok, why = EXEC.call(T, "select worm " .. to, "selectWorm", to)
    if not ok then return nil, why end
    EXEC.wait(1500, function() return active() == to end)
    local now = active()
    logUse(T, plan, string.format("worm %s -> %s%s", tostring(T.worm), tostring(now), now == to and "" or " (not taken)"), now == to)
    if now ~= to then return nil, "not-taken" end
    T.worm, T.camera = now, nil
    return nil, "continue"
  end

  function MODELS.BubbleTrouble.exec(T, plan)
    local before = ammoOf(T, plan.item)
    local ok, why = press(T, "bubble trouble")
    if not ok then return nil, why end
    local used = spent(T, plan.item, before)
    logUse(T, plan, string.format("bubble: ammo %s -> %s", tostring(before), tostring(ammoOf(T, plan.item))), used)
    if not used then return nil, "no-effect" end
    return nil, "continue"
  end

  function MODELS.Redbull.exec(T, plan)
    local y0 = EXEC.me(T).pos.y
    local ok, why = press(T, "drink")
    if not ok then return nil, why end
    EXEC.sleep(2700)                      -- the drink takes 2.5 s
    ok, why = EXEC.call(T, "jump", "hold", {"Jump"}, 3)
    if not ok then return nil, why end
    local top = y0
    for _ = 1, FUEL do
      EXEC.sleep(450)
      local y = EXEC.me(T).pos.y
      top = math.max(top, y)
      if y - y0 >= plan.option.height then break end
      EXEC.call(T, "flap", "hold", {"Jump"}, 3)
    end
    EXEC.sleep(450)
    top = math.max(top, EXEC.me(T).pos.y)
    logUse(T, plan, string.format("redbull: climbed %.0f of %.0f", top - y0, plan.option.height), top - y0 >= 5)
    EXEC.wait(8000, function() return EXEC.me(T).physicsState == 0 end)
    if top - y0 < 5 then return nil, "no-effect" end
    return nil, "continue"
  end

  function MODELS.Starburst.exec(T, plan)
    local o = plan.option
    local ok, why = EXEC.call(T, "aim", "aim", {yaw = o.yaw, pitch = o.pitch, tol = 0.01})
    if not ok then return nil, why end
    ok, why = EXEC.call(T, "starburst", "fire", {holdTicks = 3})
    if not ok then return nil, why end
    EXEC.sleep(STARBURST_FUSE)
    local near = math.huge
    for _ = 1, 40 do
      local f
      for _, e in ipairs(wum.game.entities and wum.game.entities{"flyer"} or {}) do f = e end
      if not f or not f.pos then break end
      local d = PHYS.dist(f.pos, o.pos)
      if d < near then near = d end
      if d < 30 or d > near + 15 then break end
      EXEC.sleep(100)
    end
    ok, why = EXEC.call(T, "detonate", "detonate")
    logUse(T, plan, "starburst: closest " .. string.format("%.0f", near) .. ", detonate " .. tostring(ok or why), ok == true)
    return true
  end
end
