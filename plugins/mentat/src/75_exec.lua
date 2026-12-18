-- EXEC: plays this machine's computer turns: a plan becomes wum.pilot calls, timed in sim time.
--
-- A turn runs as a coroutine, one step a frame: end the hot seat, think (the plan is searched meanwhile), go to the plan's
-- stance, aim, look again, fire, run. It stops at the turn's end, and wum.pilot refuses whatever would come later. An error
-- ends in Skip Go, never in a fault. A shot is fired only from a plan: without one the turn is skipped.
--
-- The other tasks' parts:
--   FAMILY model.exec(T, plan)         plays an item of that family instead of EXEC.shoot; true when it was used, else nil, why
--   EXEC.go(T, stance, untilMs)        goes to a stance (77_route.lua: walks, jumps, backflips); true when there, else false, why
--   EXEC.jumps                         whether EXEC.go can follow a route with jumps (the planner asks for none until then)
--   EXEC.call, EXEC.take, EXEC.sleep, EXEC.wait, EXEC.me   what those are made of
--
-- T, the turn: index, team, worm, level, lv (its table), player (PERSONAS.player), spec (PLAN.decide's), plan, from (where its shot
-- was solved), pace and hand (RAND sources: pauses, errors), start and first (ms of the play's start and of the first input), did
-- (the inputs, for the log).
do
  local OVER = {}                  -- raised when the turn is over
  local SETTLE = 600               -- ms of the hot seat before it is ended
  local NEAR = 1                   -- a worm farther than this from where a shot was solved has to solve it again
  local AIM_OK = 0.003             -- rad an aim may be off before the shot
  local TAP = 4                    -- ticks of a press that charges nothing
  local TOP = 5                    -- candidates in the log
  local KEEP = 3                   -- last items of a team, for variety
  local RESOLVE = 4000             -- the work budget to solve one shot again

  local turn, co                   -- the turn being played
  local results = {}               -- wum.pilot call id -> its end
  local recent = {}                -- team -> rules names of its last items
  local test = {}                  -- the test switches
  local tally = {}                 -- test: level and item -> turns it was used in

  -- The turn this machine plays, for the screen: team, and whether it has made its first input yet. nil between turns.
  function EXEC.current()
    if not turn or turn.shadow then return nil end
    return {team = turn.team, index = turn.index, started = turn.first ~= nil}
  end

  local function switches() return U.testing() and test or {} end
  EXEC.switches = switches
  local function ms() return wum.game.tick() * 20 end
  local function wrap(a) return (a + math.pi) % (2 * math.pi) - math.pi end

  -- ------------------------------------------------------------ inside a turn's coroutine
  local function phase() return (wum.game.turn() or {}).phase end
  EXEC.phase, EXEC.ms, EXEC.wrap = phase, ms, wrap
  local frame
  function frame()
    coroutine.yield()
    local t = wum.game.turn()
    if not (turn and t and t.index == turn.index) then error(OVER, 0) end
  end
  EXEC.frame = frame

  -- Waits until fn(), at most `limit` ms of sim time. False: it ran out.
  function EXEC.wait(limit, fn)
    local till = ms() + limit
    while not fn() do
      if ms() >= till then return false end
      frame()
    end
    return true
  end
  function EXEC.sleep(t)
    local till = ms() + t
    while ms() < till do frame() end
  end

  -- The worm that plays. Its death is the turn's end.
  function EXEC.me(T)
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.slot == T.worm and w.alive then return w end
    end
    error(OVER, 0)
  end
  local function still(T)
    local w = EXEC.me(T)
    local v = w.vel
    return (w.physicsState or 0) == 0 and math.abs(v.x) + math.abs(v.y) + math.abs(v.z) < 1
  end
  EXEC.still = still

  -- One wum.pilot call, to its end: true, or nil and why. It waits while the game or the network is paused. what: for the log.
  function EXEC.call(T, what, name, ...)
    while true do
      local id, why = wum.pilot[name](...)
      if id then
        T.first = T.first or ms()
        local n = #T.did + 1
        T.did[n] = string.format("%.2fs %s", (ms() - (T.start or ms())) / 1000, what)
        local frames = 0
        while not results[id] do
          frames = frames + 1
          if frames > 3000 then return nil, "no-result" end
          if EXEC.tap then EXEC.tap() end
          frame()
        end
        local e = results[id]
        results[id] = nil
        if e.ok then return true, e end
        T.did[n] = T.did[n] .. " (" .. tostring(e.why) .. ")"
        return nil, e.why, e
      end
      if why ~= "paused" and why ~= "menu" then
        T.did[#T.did + 1] = what .. " refused (" .. tostring(why) .. ")"
        return nil, why
      end
      frame()
    end
  end

  -- Reasons that no other plan can do anything about.
  local ENDED = {phase = true, ["not-owner"] = true, time = true, ["turn-ended"] = true, ["input-off"] = true, replay = true,
    fallback = true}

  local function gap(T) EXEC.sleep(SKILL.gap(T.lv, T.pace)) end

  -- ------------------------------------------------------------ thinking
  local function think(T, more)
    local o = {}
    for k, v in pairs(T.spec) do o[k] = v end
    for k, v in pairs(more or {}) do o[k] = v end
    local job, why = THINK.start(o)
    if not job then error("no plan: " .. tostring(why), 0) end
    job.from = EXEC.me(T).pos
    return job
  end
  local function planned(T, job)
    while not job.done do frame() end
    T.plan, T.from = job.plan, job.from
    return job.plan
  end

  -- The decision's log: the plan, the best candidates, what it expects.
  local function tell(T, plan)
    U.log("info", string.format("decision: turn %d team %d worm %d level %d persona %s seed %s: %s", T.index, T.team, T.worm, T.level,
      tostring(T.player.persona), tostring(T.spec.seed), PLAN.text(plan)))
    for i, c in ipairs(plan.ranked or {}) do
      if i > TOP then break end
      U.log("info", string.format("candidate %d: %s at %s from %s, score %.2f, value %.2f", i, tostring(c.item), tostring(c.target),
        tostring(c.stance), c.score or 0, c.value or 0))
    end
    if MOVE.safeReach then
      local r = MOVE.safeReach
      U.log("info", string.format("safe: turn %d team %d reach %d here %s line %.1f clock %s", T.index, T.team, r.n, tostring(r.here), r.line, tostring(r.clock)))
      MOVE.safeReach = nil
    end
    if plan.dump then U.log("info", "dump: " .. wum.json.encode({turn = T.index, team = T.team, level = T.level, tau = T.lv.choice.temperature,
      cand = plan.dump, prior = plan.dumpPrior, base = EXEC.shadowBase, picked = plan.item, pickedTarget = plan.target and (plan.target.slot or plan.target.id), why = plan.why})) end
    if plan.rows then
      local s = {}
      for _, r in ipairs(plan.rows) do
        s[#s + 1] = string.format("w%d %.0f", r.slot, r.damage + (r.fall or 0))
          .. ((r.drown or 0) > 0 and string.format(" drown %.2f", r.drown) or "") .. (r.kill and " kill" or "")
      end
      U.log("info", "prediction: " .. (#s > 0 and table.concat(s, ", ") or "nothing"))
    end
  end

  -- The plan's item (at its target, unless `any`) from where the worm stands now; nil when there is no such shot.
  local function again(T, plan, any)
    local force = {weapon = plan.item, target = not any and plan.target and plan.target.slot or nil, stance = "here"}
    local p = planned(T, think(T, {work = RESOLVE, force = force}))
    if p.kind ~= "attack" then return nil end
    p.retreat = p.retreat or plan.retreat
    U.log("info", "again: " .. PLAN.text(p))
    return p
  end

  -- ------------------------------------------------------------ shooting
  -- What was launched, for the log: how it left against how it was meant to. Looked for over the next frames.
  local watch

  local function shells()
    local out = {}
    for _, e in ipairs(wum.game.entities and wum.game.entities{"projectile", "walker", "flyer"} or {}) do out[e.handle] = e end
    return out
  end
  local function angles(v)
    local s = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    if s < 1e-9 then return nil end
    return math.atan(v.x, v.z), math.asin(v.y / s), s
  end
  local function look()
    if ms() > watch.till then
      watch = nil
      return
    end
    for h, e in pairs(shells()) do
      if not watch.before[h] and (e.v0 or e.vel) then
        local r = watch.row
        r.yaw, r.pitch, r.speed = angles(e.v0 or {x = e.vel.x / 1000, y = e.vel.y / 1000, z = e.vel.z / 1000})
        if r.yaw then
          U.log("info", "launch: " .. wum.json.encode(r))
          watch = nil
          return
        end
      end
    end
  end

  local function offBy(T, yaw, pitch)
    local w = EXEC.me(T)
    return math.max(yaw and math.abs(wrap(w.yaw - yaw)) or 0, pitch and math.abs((w.aim or pitch) - pitch) or 0)
  end
  -- Turns to an aim and looks whether it is there: true, or nil and why.
  local function aim(T, yaw, pitch)
    local why
    for _ = 1, 3 do
      local ok
      if pitch then
        ok, why = EXEC.call(T, string.format("aim %.4f %.4f", yaw, pitch), "aim", {yaw = yaw, pitch = pitch, tol = 0.001})
      else
        ok, why = EXEC.call(T, string.format("face %.4f", yaw), "face", {yaw = yaw, tol = 0.001})
      end
      if ENDED[why] then return nil, why end
      if offBy(T, yaw, pitch) <= AIM_OK then return true end
      why = why or "off"
    end
    return nil, why
  end

  -- One press of fire along the plan's option, with the level's error. True when it was made.
  local function shot(T, plan, W)
    local c = plan.option
    local err = SKILL.miss(T.lv, W, T.hand)
    if switches().exact then err.yaw, err.pitch, err.power = 0, 0, 0 end
    local dropped = W.class == "sentry" or W.class == "payload" and not W.powered and W.basePower <= 0.05
    local yaw, pitch = c.yaw + err.yaw, nil
    if c.pitch and not dropped then
      pitch = math.max(-1.57, W.aimMin or -1.57, math.min(1.57, W.aimMax or 1.57, c.pitch + err.pitch))
    end
    local planTicks, ticks = c.hold and W.powered and c.hold // 20 or TAP, TAP
    if c.hold and W.powered then
      local full = PHYS.K.chargeMs // 20
      ticks = math.max(1, math.min(full, math.floor(c.hold / 20 + err.power * full + 0.5)))
    end
    local ok, why = aim(T, yaw, pitch)
    if not ok then return nil, why end
    EXEC.sleep(SKILL.beforeFire(T.lv, T.pace))
    -- the last look, right before the press
    for try = 1, 4 do
      if not EXEC.wait(3000, function() return still(T) end) or try == 4 then return nil, "moving" end
      if offBy(T, yaw, pitch) <= AIM_OK then break end
      ok, why = aim(T, yaw, pitch)
      if not ok then return nil, why end
    end
    local w = EXEC.me(T)
    if PHYS.dist(w.pos, T.from) > NEAR then return nil, "moved" end
    local bentYaw, bentPitch
    if c.launch then bentYaw, bentPitch = angles(c.launch) end
    local before = shells()
    -- the engine's charge starts a tick after the press
    local had = W.class == "sentry" and wum.game.ammo and (wum.game.ammo(T.team) or {})[plan.item]
    ok, why = EXEC.call(T, "fire " .. ticks, "fire", {holdTicks = c.hold and W.powered and ticks + 1 or ticks})
    if not ok then return nil, why end
    -- The game stands a sentry gun only on flat, free ground in front of the worm: turn until it is taken.
    if had then
      local function count() return (wum.game.ammo(T.team) or {})[plan.item] end
      local function taken() return count() ~= had or phase() ~= "play" end
      for _, turn in ipairs{0, 0.8, -0.8, 1.6, -1.6, 2.4, -2.4, 3.1} do
        if turn ~= 0 then
          ok, why = EXEC.call(T, string.format("face %.2f", yaw + turn), "face", {yaw = yaw + turn, tol = 0.05})
          if ok then ok, why = EXEC.call(T, "fire " .. ticks, "fire", {holdTicks = ticks}) end
          if not ok then return nil, why end
        end
        if EXEC.wait(700, taken) then return true end
      end
      return nil, "no-effect"
    end
    if W.class == "payload" then
      watch = {before = before, till = ms() + 4000, row = {turn = T.index, team = T.team, level = T.level, item = plan.item,
        planYaw = c.yaw, planPitch = c.pitch, planTicks = planTicks, errYaw = err.yaw, errPitch = err.pitch, spread = err.spread.angle,
        wantYaw = yaw, wantPitch = pitch, sawYaw = w.yaw, sawPitch = w.aim, ticks = ticks, bentYaw = bentYaw, bentPitch = bentPitch,
        base = W.basePower, max = W.maxPower}}
      if not EXEC.wait(3000, function() return not watch or phase() ~= "play" end) then return nil, "no-effect" end
    end
    return true
  end

  -- A gun with two or three shots: each later one is aimed anew, for the first throws its victim about.
  local function rest(T, plan, W)
    for _ = 2, W.shots do
      EXEC.sleep(1200)
      EXEC.wait(5000, function()
        for _, w in ipairs(wum.game.worms() or {}) do
          if w.alive and math.abs(w.vel.x) + math.abs(w.vel.y) + math.abs(w.vel.z) > 1 then return false end
        end
        return true
      end)
      if phase() ~= "play" then return end
      local p = again(T, plan) or again(T, plan, true)
      if not p or not shot(T, p, W) then return end
    end
  end

  -- The common items: shells, grenades, guns, melee, things put down. True when the item was used; nil, why when not.
  function EXEC.shoot(T, plan)
    local k, aw = KNOW.get(plan.item), T.lv.awareness
    local own = not k.clone or aw.derived or (k.hint and aw.hints)
    local W = PHYS.weapon(own and plan.item or k.base, aw.hints and k.hint or nil)
    if not W then return nil, "no-weapon" end
    if plan.option.fuse and wum.pilot.fuse then
      local ok, why = EXEC.call(T, "fuse " .. plan.option.fuse, "fuse", plan.option.fuse)
      if not ok then return nil, why end
    end
    -- the settings only some weapons have; refused for the others, which is no harm. The game has only the low bounce.
    if W.adjustableBounce and wum.pilot.bounce then pcall(wum.pilot.bounce, "lo") end   -- answers at once, no call id
    if W.adjustableHerd and wum.pilot.herd then
      local n = (wum.game.ammo and wum.game.ammo(T.team) or {})[plan.item] or 1
      EXEC.call(T, "herd", "herd", math.max(1, math.min(5, n < 0 and 5 or n)))
    end
    for _ = 1, 3 do
      local ok, why = shot(T, plan, W)
      if ok then
        if W.class == "gun" and W.shots > 1 and W.shots <= 3 then rest(T, plan, W) end
        return true
      end
      if why ~= "moved" then return nil, why end
      plan = again(T, plan)
      if not plan then return nil, "no shot from here" end
    end
    return nil, "moved"
  end

  -- ------------------------------------------------------------ the turn
  -- Ends a turn that nothing is done with. A worm that cannot skip turns a little: without any input, the turn would count as
  -- that of a dead pilot.
  local function pass(T, skip)
    if skip and EXEC.call(T, "skip", "skip") then return end
    EXEC.call(T, "turn", "face", {yaw = EXEC.me(T).yaw + 0.05})
  end

  local function run(T, retreat)
    if not retreat or not EXEC.wait(4000, function() return phase() ~= "play" end) then return end
    local ok, why = EXEC.go(T, retreat, ms() + 12000)
    if not ok then T.did[#T.did + 1] = "retreat: " .. tostring(why) end
  end

  -- Takes a weapon. A worm's data still names its last one while its hands are empty, and then wum.pilot.select (0.21) does
  -- nothing and a press of fire has no effect; so that one is taken by way of another.
  function EXEC.take(T, item)
    if KNOW.held(EXEC.me(T)) == item then
      for _, other in ipairs{"kUtilitySkipGo", "kWeaponBazooka", "kWeaponGrenade"} do
        if other ~= item and EXEC.call(T, "select " .. other, "select", other) then break end
      end
      EXEC.sleep(100)
    end
    return EXEC.call(T, "select " .. item, "select", item)
  end

  -- What a use of an item leaves, for the log: the panel's count of it, and the objects that appeared (looked for a little while).
  local function kinds()
    local n = {}
    for _, e in ipairs(wum.game.entities and wum.game.entities() or {}) do n[e.kind] = (n[e.kind] or 0) + 1 end
    return n
  end
  local function ammoNow(T, item) return (wum.game.ammo and wum.game.ammo(T.team) or {})[item] end
  local function used(T, plan, before)
    local function changed()
      local now = kinds()
      for k, n in pairs(now) do
        if n > (before.kinds[k] or 0) then return k end
      end
      local a = ammoNow(T, plan.item)
      return before.ammo and a and a >= 0 and a < before.ammo and "ammo"
    end
    local seen = select(2, pcall(EXEC.wait, 2500, function() return changed() end)) and changed()
    U.log("info", string.format("used: turn %d team %d %s ammo %s -> %s, appeared: %s level %s [%s]", T.index, T.team, plan.item,
      tostring(before.ammo), tostring(ammoNow(T, plan.item)), tostring(seen or "nothing"), tostring(T.level), seen and "ok" or "no effect seen"))
  end

  -- Plays a plan. True when the turn is done with; nil, why when it needs another plan.
  local function follow(T, plan)
    if plan.kind == "skip" or plan.kind == "pass" then
      pass(T, plan.kind == "skip")
      return true
    end
    local st, retreat = plan.stance, plan.retreat
    if st and st.kind ~= "here" then
      local left = (wum.game.match() or {}).turnMsLeft or 0
      local there, why = EXEC.go(T, st, ms() + math.max(0, left - (plan.kind == "attack" and 8000 or 1500)))
      EXEC.wait(5000, function() return still(T) end)
      if not there then T.did[#T.did + 1] = "walk: " .. tostring(why) end
      if plan.kind == "move" then
        pass(T, true)
        return true
      end
      gap(T)
      local first = plan
      plan = again(T, first)                   -- a worm never stands quite where it was meant to
      local W = PHYS.weapon(first.item)
      if not plan and W and (W.class == "sentry" or W.class == "melee" or T.spec.force.weapon) then
        -- a sentry gun needs level ground in five places ahead and a melee blow an enemy in reach: a landing a few units off its mark can lose both. Any target
        -- will do, and a second try at the mark; the game still decides where the gun stands. (A test that forces an item gets the same
        -- for every item: a walk that ended a few units off its node must not use the turn up.)
        plan = again(T, first, true)
        if not plan then
          local left = (wum.game.match() or {}).turnMsLeft or 0
          EXEC.go(T, st, ms() + math.max(0, left - 8000))
          EXEC.wait(5000, function() return still(T) end)
          gap(T)
          plan = again(T, first) or again(T, first, true)
        end
      end
      if not plan then
        local me, near = EXEC.me(T), nil
        for _, w in ipairs(wum.game.worms() or {}) do
          if w.alive and w.team ~= T.team then
            local d = PHYS.dist(w.pos, me.pos)
            if not near or d < near.d then near = {d = d, slot = w.slot, dy = w.pos.y - me.pos.y} end
          end
        end
        U.log("info", string.format("no shot from here: worm at %.0f %.0f %.0f, nearest enemy %s", me.pos.x, me.pos.y, me.pos.z,
          near and string.format("w%s %.0f away (dy %.0f)", tostring(near.slot), near.d, near.dy) or "-"))
        return nil, "no shot from here"
      end
    end
    local before = {ammo = ammoNow(T, plan.item), kinds = kinds()}
    local ok, why = EXEC.take(T, plan.item)
    if ok then
      gap(T)
      local model = FAMILY.of(KNOW.get(plan.item))
      ok, why = (model and model.exec or EXEC.shoot)(T, plan)
      if ok and not (model and model.exec) then used(T, plan, before) end
    end
    if not ok then
      if ENDED[why] then return true end
      T.spec.force.ban[plan.item] = true
      return nil, why
    end
    local r = recent[T.team] or {}
    recent[T.team] = r
    table.insert(r, 1, plan.key)
    r[KEEP + 1] = nil
    if T.order then tally[T.level .. plan.item] = (tally[T.level .. plan.item] or 0) + 1 end
    if plan.try then KNOW.markTried(plan.item) end
    run(T, retreat)
    return true
  end

  -- ------------------------------------------------------------ Sandtide: tearing a cursed tail off
  -- A cursed worm is anchored for the match unless it breaks out: on its own turn JUMP opens a window (200 ticks), the aim picks
  -- a technique (every band tears the same: the worm walks again at a share of its speed, for half its health), and JUMP again,
  -- at least 25 ticks after the first, tears. The mechanic's hint (sandtide.breakout) is the plugin's own; this follows it. The
  -- turn ends at once, so success is the turn's end (OVER).
  EXEC.BREAK = {minHealth = 30,      -- it loses half: a worm that would be left with less than 15 stays as it is
    shotWorth = 60,                  -- a plan worth more than this (a kill) is played first
    minLevel = 3,                    -- CPU1 and CPU2 never think of it
    waitMs = 700, pitch = 0}         -- the gap between the presses (the hint's minimum is 500 ms), and the aim of the Rend band

  -- Whether this worm is to break out now: true, or false and why.
  function EXEC.wantsBreakOut(T, plan)
    local B = EXEC.BREAK
    local me = EXEC.me(T)
    if not me.anchored then return false, "free" end
    if not KNOW.fact("sandtide.line") then return false, "no sandtide" end
    if T.level < B.minLevel then return false, "level" end
    if (me.health or 0) < B.minHealth then return false, "weak" end
    if plan and plan.kind == "attack" and (plan.score or 0) >= B.shotWorth then return false, "shot first" end
    return true
  end

  -- Presses JUMP, aims into the Rend band, presses JUMP again. True when the press was made (the turn then ends by itself);
  -- nil, why when the worm had to give it up.
  function EXEC.breakOut(T)
    local B = EXEC.BREAK
    local me = EXEC.me(T)
    U.log("info", string.format("break-out: turn %d team %d worm %d level %d health %s: opening the window", T.index, T.team, T.worm,
      T.level, tostring(me.health)))
    local ok, why = EXEC.call(T, "break-out jump", "hold", {"Jump"}, 3)
    if not ok then return nil, why end
    EXEC.sleep(B.waitMs)
    me = EXEC.me(T)
    if not me.anchored then return nil, "free" end
    if me.aim and (me.aim > math.rad(10) or me.aim < math.rad(-25)) then
      ok, why = EXEC.call(T, "break-out aim", "aim", {yaw = me.yaw, pitch = B.pitch, tol = 0.01})
      if not ok then return nil, why end
      EXEC.sleep(200)
    end
    ok, why = EXEC.call(T, "break-out jump again", "hold", {"Jump"}, 3)
    if not ok then return nil, why end
    EXEC.wait(4000, function() return false end)     -- the turn ends under the press (OVER); this is the wait for it
    return nil, "no break"
  end

  -- What the plan is made from: the roster's facts (the sim notes them a tick after the turn's start) and the test switches.
  local function setup(T)
    for _ = 1, 100 do
      T.player = PERSONAS.player(T.team, T.worm)
      if T.player then break end
      frame()
    end
    local s, p = switches(), T.player or {persona = "neutral", level = 3, seed = 0}
    T.player, T.level = p, s.level or p.level
    T.lv = assert(LEVELS.get(T.level), "no such level")
    T.pace = RAND.new(RAND.seed(p.seed, T.team, T.index, "pace"))
    T.hand = RAND.new(RAND.seed(p.seed, T.team, T.index, "hand"))
    T.spec = {level = T.level, persona = p.persona, style = p.style, mood = p.mood, seed = RAND.seed(p.seed, T.team, T.index, "plan"),
      recent = recent[T.team], force = {weapon = s.weaponBy and s.weaponBy[tostring(T.team)] or s.weapon
      or (s.weapons and s.weapons[T.index // 2 % #s.weapons + 1]), target = s.target, stance = s.stance, ban = {}}, dump = s.dump}
    if s.quota then
      local left, all = {}, {}
      for i, name in ipairs(s.weapons or {}) do
        local n = tally[T.level .. name] or 0
        local e = {name = name, n = n * 100 + i}
        all[#all + 1] = e
        if n < s.quota then left[#left + 1] = e end
      end
      T.order = #left > 0 and left or all
      table.sort(T.order, function(a, b) return a.n < b.n end)
      T.spec.force.weapon = table.remove(T.order, 1).name
    end
    MOVE.jumps = EXEC.jumps
  end

  local function play(T)
    setup(T)
    if switches().route then return EXEC.routeTurn(T, switches().route) end
    if switches().flight then return EXEC.flightTurn(T, switches().flight) end
    if switches().rope then return EXEC.ropeTurn(T, switches().rope) end
    local job, t0 = think(T), ms()
    while not wum.pilot.available() do          -- in a match's first turn the phase alone would say "play" too early
      if not T.readied and ms() - t0 >= SETTLE then T.readied = wum.pilot.ready() end
      frame()
    end
    T.start = ms()
    T.wait = SKILL.think(T.lv, T.pace, (wum.game.match() or {}).turnMs)
    THINK.deadline(job, T.start + T.wait)
    EXEC.sleep(T.wait)
    local plan = planned(T, job)
    while T.order and T.order[1] and plan.kind ~= "attack" do
      T.spec.force.weapon = table.remove(T.order, 1).name
      plan = planned(T, think(T))
    end
    T.over = THINK.waited(job, T.wait + T.start - job.t0)
    local want, whyNot = EXEC.wantsBreakOut(T, plan)
    if want then
      local _, why = EXEC.breakOut(T)
      U.log("info", "break-out: not done: " .. tostring(why))
    elseif whyNot ~= "free" and whyNot ~= "no sandtide" then
      U.log("info", "break-out: not tried: " .. tostring(whyNot))
    end
    for try = 1, 4 do
      tell(T, plan)
      local done, why = follow(T, plan)
      if done then return end
      U.log("info", "another plan: " .. tostring(why))
      if try == 4 then break end
      T.spec.force.stance = "here"
      plan = planned(T, think(T))
    end
    pass(T, true)
  end

  -- ------------------------------------------------------------ shadow: plans a turn and says what it would do, nothing more
  local function shadow(T)
    setup(T)
    local job = think(T)
    tell(T, planned(T, job))
    U.log("info", string.format("shadow: turn %d team %d worm %d, planned in %d ms", T.index, T.team, T.worm, job.ms))
  end

  -- A recorded stock team's inventory cannot be read: the game style's stands in. And the `assist` switch.
  local capture = WORLD.capture
  function WORLD.capture()
    local w, why = capture()
    local s = switches()
    if w and s.shadow and next(w.ammo) == nil then
      EXEC.shadowBase = {}
      for _, r in ipairs(wum.rules.weapons() or {}) do
        if r.container and r.cell and r.base and r.base.ammo ~= 0 and r.base.delay == 0 then
          w.ammo[r.container] = r.base.ammo
          EXEC.shadowBase[#EXEC.shadowBase + 1] = r.container
        end
        -- the calibration's decision fit: every panel item is a candidate; the fit keeps the ones the stock team really held
        if s.shadowAll and r.container and r.cell and not w.ammo[r.container] then w.ammo[r.container] = 3 end
      end
      U.log("info", "shadow: this team's ammo cannot be read; the game style's is used")
    end
    if w and s.assist then w.assist = PHYS.ASSIST[s.assist] end
    return w, why
  end

  -- ------------------------------------------------------------ running it
  local function report(T)
    if T.reported or not T.start then return end
    T.reported = true
    U.log("info", string.format("inputs: turn %d team %d level %d think %.0f first %s overrun %.0f: %s", T.index, T.team, T.level or 0,
      T.wait or 0, T.first and string.format("%.0f", T.first - T.start) or "-", T.over or 0, table.concat(T.did, "; ")))
  end

  local function stop()
    if turn then
      report(turn)
      THINK.cancel()
    end
    turn, co, watch, results = nil, nil, nil, {}
  end

  local function start(T, fn)
    turn, co = T, coroutine.create(function() return fn(T) end)
  end

  local function step()
    if watch then look() end
    local T = turn
    if not T or not co then return end
    local ok, err = coroutine.resume(co)
    if coroutine.status(co) ~= "dead" then return end
    co = nil
    if ok then
      report(T)
    elseif err == OVER then
      stop()
    else                             -- an error of ours: let go of everything, and skip the turn
      U.log("error", "turn " .. T.index .. ": " .. tostring(err))
      THINK.cancel()
      if T.failed or T.shadow then return stop() end
      T.failed, T.start = true, T.start or ms()
      wum.pilot.cancel()
      start(T, function()
        EXEC.wait(15000, function() return (wum.pilot.available()) end)
        pass(T, true)
      end)
    end
  end

  U.on("melange.pilot", function(e)
    if e.type == "call" then results[e.id] = e end
  end)

  U.on("melange.turn", function(e)
    stop()
    local ui = wum.game.ui and wum.game.ui()
    if not wum.pilot or not e.ai or not e.team or not e.worm or (ui and ui.attract) then return end
    THINK.want = true                -- the routes, for the turns to come
    local s = switches()
    local T = {index = e.index, team = e.team, worm = e.worm, did = {}, shadow = s.shadow}
    if s.shadow then return start(T, shadow) end
    if not e.pilot then return end
    if (s.silent or 0) > 0 and not e.fallback then
      s.silent = s.silent - 1
      U.log("info", string.format("silent (test): turn %d team %d, %d more", e.index, e.team, s.silent))
      return
    end
    if e.fallback then               -- the game's own AI plays, for this one was silent; but it is back
      local ok, how = wum.pilot.signal("Melange.PilotAlive", tostring(e.team))
      U.log("info", string.format("alive: team %d turn %d: %s %s", e.team, e.index, ok and "ok" or "refused", tostring(how)))
      return
    end
    start(T, play)
  end)

  U.on("melange.frame", step)

  local function reset()
    stop()
    recent, THINK.want = {}, nil
  end
  U.on("melange.match.start", reset)
  U.on("melange.match.end", reset)

  -- Test runs only ([Testing] Enabled=1), through the mod's environment. False outside one. Each call sets all of them:
  --   MENTAT_TEST.exec{weapon = "kWeaponBazooka" (weaponBy = {["2"] = "kUtilitySurrender"}: by team, over weapon;
  --     or weapons = {names}: the turn's index picks one; with
  --     quota = n: the least used by the level so far that has a target, up to n times each), target = a slot, stance = "here", level = 1 to 6, silent = turns to post nothing
  --     in, route = {seed, dist, min, want, count} (a turn that only goes to a place: 77_route.lua), flight = {kind, seed, dist, min, up} (a turn that only flies: 78_flight.lua), rope = {seed, min, max, count} (the same by
  --     rope: 78_rope.lua), trace = true (the rope's per-frame trace), shadow = true (plan and log every computer turn, post nothing; a replay's too), shadowAll = true (shadow: every panel item counts as held), dump = true (the decision's every candidate, one "dump:" line a turn: the calibration's decision fit), exact = true (no aiming error),
  --     assist = "AssistedShot.Pro" (the style's level, where wum.rules cannot say: offline, under local rules)}
  MENTAT_TEST = MENTAT_TEST or {}
  function MENTAT_TEST.exec(t)
    if not U.testing() then return false end
    test = {}
    for k, v in pairs(t or {}) do test[k] = v end
    U.log("info", "test switches: " .. wum.json.encode(test))
    return true
  end
end
