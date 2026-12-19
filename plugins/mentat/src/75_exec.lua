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
-- T, the turn (a phone team's also: phone, key, arrived, want, fired, reason, move, stops (reached, by stop), haul, sabotage (level 0: it
-- fires at its own feet), hide and hid (where it was told to hide after the shot, and whether it got there)): index, team, worm, level, lv (its table), player (PERSONAS.player), spec (PLAN.decide's), plan, from (where its shot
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
        if e.ok then
          -- the item was used: the fire key, or a cursor, scope or homing lock that fires with its click
          if name == "fire" or (name == "target" and (...).commit) then T.pressed = true end
          return true, e
        end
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
  -- A search with the turn's own settings and `more`; nil, why when there is no world to search (no match, no active worm).
  local function start(T, more)
    local o = {}
    for k, v in pairs(T.spec) do o[k] = v end
    for k, v in pairs(more or {}) do o[k] = v end
    local job, why = THINK.start(o)
    if not job then return nil, why end
    job.from = EXEC.me(T).pos
    return job
  end
  local function think(T, more)
    local job, why = start(T, more)
    if not job then error("no plan: " .. tostring(why), 0) end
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
    local force = {weapon = plan.item, target = not any and plan.target and plan.target.slot or nil, stance = "here", order = T.phone,
      safe = (any and T.phone) or T.safe or nil, kind = T.phone}
    local p = planned(T, think(T, {work = RESOLVE, force = force, places = T.phone and PLAN.here or nil}))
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

  -- Each worm's health, by slot.
  local function healths()
    local out = {}
    for _, w in ipairs(wum.game.worms() or {}) do out[w.slot] = w.alive and w.health or 0 end
    return out
  end

  -- One press of fire along the plan's option, with the level's error. True when it was made.
  local function shot(T, plan, W)
    local c = plan.option
    local err = SKILL.miss(T.lv, W, T.hand)
    if switches().exact or T.sabotage then err.yaw, err.pitch, err.power = 0, 0, 0 end   -- (its own feet are not missed)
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
    T.pressAt, T.healths = ms(), W.class == "gun" and healths() or nil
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

  -- Ends a turn that nothing is done with. A worm that cannot skip turns a little: without any input, the turn would count as
  -- that of a dead pilot.
  local function pass(T, skip)
    if skip and EXEC.call(T, "skip", "skip") then return end
    EXEC.call(T, "turn", "face", {yaw = EXEC.me(T).yaw + 0.05})
  end

  -- A gun with two or three shots. The engine ends the turn's play only once all of them are fired: one that is not made has to be
  -- ended here, or everybody waits for the clock. Measured: after a shot that hit a worm, a press 1.1 to 2 s later is lost and one
  -- 4 s later is taken; after a miss one is taken at once; the play ends 1.1 s after the last; Skip Go is taken between two shots.
  local HIT_GAP, MISS_GAP = 4000, 1200      -- ms from one press to the next
  local TAKEN = 2000                        -- ms after the last press in which the play ends

  -- Whether the last press hit somebody.
  local function hurt(T)
    for slot, h in pairs(healths()) do
      if h < (T.healths and T.healths[slot] or h) then return true end
    end
    return false
  end

  -- An aim that hurts nobody: as steeply up as there is a way with no worm near the line or where it hits the land, and no land close by, else lower, down to the
  -- ground some way off. nil: there is none.
  local function away(T, W)
    local me = EXEC.me(T)
    local x, y, z = me.pos.x, me.pos.y + PHYS.K.eye + W.yOff, me.pos.z
    local range = math.min(W.range, 2000)
    local clear, near = W.damageRadius + 60, PHYS.K.wormHit + W.radius + 15      -- from where it hits the land, and from its line
    for _, pitch in ipairs{1.2, 0.8, 0.4, 0, -0.4} do
      pitch = math.max(W.aimMin, math.min(W.aimMax, pitch))
      local best
      for i = 0, 7 do
        local yaw = wrap(me.yaw + i * math.pi / 4)
        local ux, uy, uz = math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch)
        local t = wum.game.landRay and wum.game.landRay(x, y, z, x + ux * range, y + uy * range, z + uz * range)
        local free = t and t * range or range
        local safe = free >= clear
        for _, w in ipairs(wum.game.worms() or {}) do
          if w.alive and w.slot ~= T.worm then
            local dx, dy, dz = w.pos.x - x, w.pos.y + PHYS.K.wormUp - y, w.pos.z - z
            local along = dx * ux + dy * uy + dz * uz          -- (one beside or behind it is in no danger)
            if along > 0 and along < free + near and dx * dx + dy * dy + dz * dz - along * along < near * near then safe = false end
            if t and (dx - free * ux) ^ 2 + (dy - free * uy) ^ 2 + (dz - free * uz) ^ 2 < clear * clear then safe = false end
          end
        end
        if safe and (not best or free > best.free) then best = {yaw = yaw, pitch = pitch, free = free} end
      end
      if best then return best end
    end
    return nil
  end

  -- Ends the play of a gun that still has shots: Skip Go, and where that is refused the shots go where they hurt nobody.
  -- (Another item taken is no way out: the phase reads "retreat" then, and the turn still runs to the end of its clock.)
  local function spend(T, W, left)
    if phase() ~= "play" then return end
    if EXEC.call(T, "skip the rest", "skip") and EXEC.wait(TAKEN, function() return phase() ~= "play" end) then return end
    for _ = 1, left + 1 do
      EXEC.wait(HIT_GAP, function() return phase() ~= "play" or ms() >= T.pressAt + HIT_GAP end)
      if phase() ~= "play" then return end
      local a = away(T, W)
      if not a or not aim(T, a.yaw, a.pitch) then break end
      T.pressAt = ms()
      if not EXEC.call(T, "fire at nobody", "fire", {holdTicks = TAP}) then break end
      if EXEC.wait(TAKEN, function() return phase() ~= "play" end) then return end
    end
    if phase() == "play" then U.log("warn", "gun: the rest of the turn could not be ended") end
  end

  -- Whether every worm is at rest.
  local function calm()
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.alive and math.abs(w.vel.x) + math.abs(w.vel.y) + math.abs(w.vel.z) > 1 then return false end
    end
    return true
  end

  -- Each later shot is aimed anew, for the first throws its victim about.
  local function rest(T, plan, W)
    local left, tries = W.shots - 1, 2 * (W.shots - 1)
    while left > 0 and tries > 0 do
      tries = tries - 1
      EXEC.sleep(math.max(0, T.pressAt + MISS_GAP - ms()))
      EXEC.wait(5000, calm)
      if hurt(T) then                       -- (told up to 1.5 s after the shot)
        EXEC.sleep(math.max(0, T.pressAt + HIT_GAP - ms()))
        EXEC.wait(5000, calm)
      end
      if phase() ~= "play" then return end
      -- (a phone's second shot goes elsewhere only when its target is gone, and then only where it hurts none of its own)
      local p = again(T, plan)
      if not p then
        local w = T.phone and plan.target and REMOTE.enemies(T.team)[plan.target.slot]
        if not (w and w.health > 0) then p = again(T, plan, true) end
      end
      if not p or not shot(T, p, W) then break end
      left = left - 1
      if left == 0 then
        if EXEC.wait(TAKEN, function() return phase() ~= "play" end) then return end
        left = 1                            -- a press was not taken: once more
      end
    end
    spend(T, W, left)
  end

  -- The common items: shells, grenades, guns, melee, things put down. True when the item was used; nil, why when not.
  function EXEC.shoot(T, plan)
    local k, aw = KNOW.get(plan.item), T.lv.awareness
    local hints = aw.hints or T.phone                  -- as the planner knows it (a phone's order: the truth)
    local own = not k.clone or aw.derived or T.phone or (k.hint and hints)
    local W = PHYS.weapon(own and plan.item or k.base, hints and k.hint or nil)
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
      if T.sabotage then
        T.from = EXEC.me(T).pos               -- its feet are wherever it stands: nothing to search again
      else
        plan = again(T, plan)
        if not plan then return nil, "no shot from here" end
      end
    end
    return nil, "moved"
  end

  -- ------------------------------------------------------------ the turn
  -- The retreat itself, once the retreat clock runs.
  local function retire(T, retreat)
    if T.phone then T.careful, retreat = true, MOVE.safe(retreat, EXEC.me(T).pos) end    -- a phone's worm, after its shot too
    local ok, why = EXEC.go(T, retreat, ms() + 12000)
    if not ok then T.did[#T.did + 1] = "retreat: " .. tostring(why) end
  end
  local hide                       -- a phone's "then hide here", instead of a retreat of its own (with the phone's turn, below)
  local function run(T, retreat)
    if T.hide then return hide(T, retreat) end
    if not retreat or not EXEC.wait(4000, function() return phase() ~= "play" end) then return end
    retire(T, retreat)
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

  -- ------------------------------------------------------------ a phone's turn (73_remote): its order and its level
  local ARRIVED, ARRIVED_UP = 30, 40      -- how near the chosen point counts as there
  local WALK_MARGIN = 9000                -- ms of the turn a walk leaves for the shot
  local MOVE_MARGIN = 2500                -- and of a move only, which has nothing to do after it
  local LATE = 3000                       -- with less than this left nothing is searched: there is no time to fire it

  local NOCLOCK = 18000                   -- a turn whose clock never starts (turnMsLeft 0 from play on) still ends, after 20 s
  local NOCLOCK_LEFT = 8000               -- what of it is kept for the shot: the answer is waited for until then
  local noClock                           -- when such a turn is taken to end; nil while the game's clock runs
  local function left()
    if noClock then return math.max(0, noClock - ms()) end
    return (wum.game.match() or {}).turnMsLeft or 0
  end
  local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  -- What a walk took of the level's units: all of it when it was made, else what the worm really went (a hop: a cell and a half).
  local function pace(T)
    local m = T.moves or {}
    return (m.walk or 0) + 45 * ((m.jumps or 0) + (m.backflips or 0))
  end
  local function took(T, stance, ok, before) return ok and stance.dist or math.min(stance.dist, pace(T) - before) end

  local function nearest(T, enemies)
    local me, best, bestD = EXEC.me(T).pos, nil, nil
    for slot, w in pairs(enemies) do
      local d = PHYS.dist(me, w.pos)
      if not bestD or d < bestD or (d == bestD and slot < best) then best, bestD = slot, d end
    end
    return best
  end

  -- One shot tried: true once the press was made (or the turn takes no more).
  local function attempt(T, plan)
    if not plan or plan.kind ~= "attack" then return false end
    T.pressed, T.shooting = false, plan.item   -- should the turn end inside follow, REMOTE.finish tells the press by these
    tell(T, plan)
    local function ammo() return wum.game.ammo and (wum.game.ammo(T.team) or {})[plan.item] end
    local had = ammo()
    local done, why = follow(T, plan)
    T.shooting = nil
    -- a press the game did not take (it stands a sentry gun only on some ground): the turn goes on, and so does the order
    if not done and why == "no-effect" and phase() == "play" and ammo() == had then T.pressed = false end
    if done and T.pressed then
      T.fired = plan.item
    elseif not done then
      U.log("info", "remote: no shot with " .. plan.item .. ": " .. tostring(why))
    end
    return done
  end

  -- An attack order: SEEK finds the shot (that weapon at that target if it can be done, after a walk if need be; else what comes
  -- nearest to it), the worm goes there, and the shot is searched again from where it then stands. What fails is not tried
  -- again, and the search goes on from there, while there is time.
  local TRIES = 7
  local function attack(T, order)
    local enemies = REMOTE.enemies(T.team)
    local asked = order.asked or {weapon = order.weapon, target = order.target}
    T.asked, T.want = asked, asked.weapon or REMOTE.DEFAULT
    local target, gone = order.target, order.gone
    if target and not enemies[target] then target, gone = nil, "target_gone" end
    if not target and not asked.target then target = nearest(T, enemies) end
    local bad, worse, no, fails, long = {}, {}, {}, {}, false
    for _ = 1, TRIES do
      local time = left()
      if time < LATE or phase() ~= "play" then break end
      local note = {}
      local job = think(T, {run = SEEK.find, weapon = (order.weapon or not asked.weapon) and T.want or nil, target = target, level = T.level,
        budget = REMOTE.walkLimit(T.level) - (T.walked or 0), maxMs = time - WALK_MARGIN,
        till = ms() + (long and math.max(500, time - LATE - 2000) or math.max(500, math.min(6000, (time - LATE) / 3))),
        store = REMOTE.scouted(T), bad = bad, worse = worse, no = no, ban = T.banned, blocked = T.blocked, note = note})
      while not job.done do frame() end
      local s = job.plan
      if not s then
        U.log("info", "remote: no shot found" .. (note.cut and " in the time there was" or ""))
        if long or not note.cut then break end
        long = true                            -- once more, with all the time there is
      else
        local key = SEEK.key(s.item, s.slot)
        U.log("info", string.format("remote: %s at w%d (%s, %s) %s", s.item, s.slot, s.step, tostring(s.how),
          s.stance and string.format("from %s, %.0f units away", s.stance.id, s.stance.dist) or "from here"))
        local there = true
        if s.stance then
          local from, before, ok, why = EXEC.me(T).pos, pace(T), nil, nil
          T.careful = true
          ok, why = EXEC.go(T, s.stance, ms() + left() - WALK_MARGIN + 1000)
          if ok and s.stance.spot then EXEC.reach(T, s.stance.spot, ms() + left() - WALK_MARGIN + 1500) end
          T.careful = false
          EXEC.wait(5000, function() return still(T) end)
          T.walked = (T.walked or 0) + took(T, s.stance, ok, before)
          local moved = flat(from, EXEC.me(T).pos) > 5
          T.closer = T.closer or moved
          worse[key .. "/" .. s.stance.id] = true       -- not to that place again
          if moved then bad = {} end                    -- nothing has been tried from here yet
          if not ok then
            T.did[#T.did + 1] = "walk: " .. tostring(why)
            there = false
          end
        end
        -- (a walk that ended early has the search look again, from where it ended)
        if there and left() >= LATE / 2 and phase() == "play" then
          local p = planned(T, think(T, {places = PLAN.here,
            force = {weapon = s.item, target = s.slot, stance = "here", order = true, kind = true}}))
          T.shot = s
          if gone then s.why = "gone" end
          if attempt(T, p) or T.pressed then break end
          T.shot, bad[key] = nil, true
          if p.kind == "attack" then
            fails[s.item] = (fails[s.item] or 0) + 1
            if fails[s.item] >= 2 then no[s.item] = true end     -- the game will not take it
          end
        end
      end
    end
    return not T.fired and (gone or "no_shot") or nil
  end

  -- Without an attack order, the bazooka at the nearest enemy (else at whom it can) from where the worm stands, and only where a
  -- poor aim too hurts none of its own. Nothing is ever fired that was not searched. Returns why nothing was fired, else nil.
  local function shoot(T, order)
    if order and (order.weapon or order.target or order.asked) then return attack(T, order) end
    T.want, T.safe = REMOTE.DEFAULT, true
    for _, t in ipairs{{target = nearest(T, REMOTE.enemies(T.team))}, {}} do
      if left() < LATE or phase() ~= "play" then break end
      local p = planned(T, think(T, {places = PLAN.here, force = {weapon = T.want, target = t.target, stance = "here", order = true, safe = true}}))
      if p.kind ~= "attack" then
        U.log("info", string.format("remote: no safe shot with %s at %s from here", T.want, t.target and ("w" .. t.target) or "anyone"))
      end
      if attempt(T, p) then break end
    end
    return not T.fired and "no_shot" or nil
  end

  -- What the walk brings in, looked at every frame: the crates that go from beside the worm, the health it gains and what
  -- its team's own weapon panel gains. Nothing is read of a crate but that it was there.
  local function panel(T) return wum.game.ammo and wum.game.ammo(T.team) or {} end
  local function haulLook(T)
    local h, me = T.haul, nil
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.slot == T.worm then me = w break end
    end
    if not me then return end
    if me.health > h.hp then h.health = h.health + (me.health - h.hp) end
    h.hp = me.health
    local now = {}
    for _, e in ipairs(wum.game.entities and wum.game.entities("crate") or {}) do
      if e.pos then now[e.handle or e] = {x = e.pos.x, y = e.pos.y, z = e.pos.z} end
    end
    for id, pos in pairs(h.crates) do
      if not now[id] and flat(pos, me.pos) < 40 and math.abs(pos.y - me.pos.y) < 50 then h.count = h.count + 1 end
    end
    h.crates = now
    for k, n in pairs(panel(T)) do
      local had = h.ammo[k] or 0
      if had >= 0 and n > had then h.gained[k] = n - had end
    end
  end
  local function haulStart(T)
    local ammo = {}
    for k, n in pairs(panel(T)) do ammo[k] = n end
    T.haul = {on = true, crates = {}, ammo = ammo, hp = EXEC.me(T).health, health = 0, count = 0, gained = {}}
    haulLook(T)
  end

  -- The stops of an order, in order, as far as the level's walk and the clock allow. Returns why a walk failed, else nil.
  local function walkStops(T, order)
    local stops = order.stops or {order.dest}
    local margin = order.move and MOVE_MARGIN or WALK_MARGIN
    local budget = REMOTE.walkLimit(T.level)
    local why
    T.arrived, T.careful, T.stops = false, true, {}
    for i = 1, #stops do T.stops[i] = false end
    haulStart(T)
    local all = true
    local function at(pos, stop) return flat(pos, stop) <= ARRIVED and math.abs(pos.y - stop.y) <= ARRIVED_UP end
    for i, stop in ipairs(stops) do
      local flights = 0                  -- tries by jetpack, where the legs do not get there: from here, and from as near as they do
      -- a way that fails is planned again from where the worm then is, without the detours and round what stopped it
      for try = 1, 4 do
        local direct = try > 1
        local maxMs = left() - margin
        local jet = flights < 2 and FLIGHT.canStop(T)
        if maxMs <= 0 or budget <= 0 and not jet or phase() ~= "play" then break end
        local job = think(T, {run = REMOTE.route, stops = {table.unpack(stops, i)}, budget = budget, maxMs = maxMs, direct = direct,
          ban = T.banned, blocked = T.blocked})
        while not job.done do frame() end
        if not job.plan then U.log("warn", "remote: the way to stop " .. i .. " was not found (the search failed)") end
        local plan, cut = job.plan or {}, false
        if jet and not at(#plan > 0 and plan[#plan].pos or EXEC.me(T).pos, stop) then
          flights = flights + 1
          local flew, no = FLIGHT.toStop(T, stop, left() - margin)
          if flew then
            flights, plan, cut = 2, {}, true           -- one flight a stop; the rest of the way is planned from where it landed
          else
            U.log("info", string.format("remote: no flight to stop %d: %s", i, tostring(no)))
          end
        end
        for k, st in ipairs(plan) do
          if phase() ~= "play" or left() <= margin then break end
          local before = pace(T)
          local ok, failed = EXEC.go(T, st, ms() + left() - margin)
          EXEC.wait(5000, function() return still(T) end)
          budget = budget - took(T, st, ok, before)
          if not ok then
            why = failed
            T.did[#T.did + 1] = "walk: " .. tostring(failed)
            cut = true
            break
          end
        end
        if not cut and (#plan == 0 or flights ~= 1 or at(EXEC.me(T).pos, stop)) then break end
      end
      T.stops[i] = at(EXEC.me(T).pos, stop)
      all = all and T.stops[i]
    end
    if T.haul.count > 0 then       -- the panel and the health bar take a moment
      EXEC.wait(1500, function() return T.haul.health > 0 or next(T.haul.gained) ~= nil end)
    end
    T.haul.on, T.careful, T.arrived = false, false, all
    T.walked = REMOTE.walkLimit(T.level) - budget
    return not all and why or nil
  end

  -- "Then hide here": after its shot the worm runs to the point its phone chose, by a phone's rules (no step into the water, no
  -- drop that hurts, nowhere near a mine), as far as those and the retreat's clock allow. The way is the shared walking code's
  -- (MOVE.tour, EXEC.go), planned at once, while the shell is still in the air: the retreat is short. It may walk the level's
  -- whole walk again, but the game's retreat clock ends it long before that.
  local HIDE_MS = 10000                   -- planned this far: the clock stops the worm where it has got to, on the way there
  -- A way that is not there (no search, or one that found nothing to walk) or that fails at its first step before the worm has
  -- moved is no hiding place: the worm takes its own retreat instead (as a phone's worm does without one), and has not hid.
  function hide(T, retreat)
    local job, none = start(T, {run = REMOTE.route, stops = {T.hide}, budget = REMOTE.walkLimit(T.level), maxMs = HIDE_MS,
      direct = true, ban = T.banned, blocked = T.blocked})
    if not job then U.log("warn", "remote: the way to the hiding place was not planned: " .. tostring(none)) end
    if not EXEC.wait(4000, function() return phase() ~= "play" end) then return end
    if job then while not job.done do frame() end end
    if job and not job.plan then U.log("warn", "remote: the way to the hiding place was not found (the search failed)") end
    local plan, from, went = job and job.plan or {}, EXEC.me(T).pos, false
    T.careful = true
    for i, st in ipairs(plan) do
      local ok, why = EXEC.go(T, st, ms() + 12000)
      went = true
      if not ok then
        T.did[#T.did + 1] = "hide: " .. tostring(why)
        if i == 1 and flat(from, EXEC.me(T).pos) <= 5 and math.abs(from.y - EXEC.me(T).pos.y) <= 5 then went = false end
        break
      end
    end
    T.careful = false
    if not went then
      T.hid = false
      U.log("info", "remote: turn " .. T.key .. ": no way to the hiding place, " .. (retreat and "its own retreat instead" or "and no retreat"))
      if retreat then retire(T, retreat) end
      return
    end
    local me = EXEC.me(T).pos
    T.hid = flat(me, T.hide) <= ARRIVED and math.abs(me.y - T.hide.y) <= ARRIVED_UP
    U.log("info", string.format("remote: turn %s hid %s, %.0f units from the place", T.key, tostring(T.hid), flat(me, T.hide)))
  end

  -- ------------------------------------------------------------ below zero (level 0): the worm fires at its own feet
  -- The families whose shells go off where they land or on their fuse: a rocket fired into the ground, a grenade dropped, a
  -- stick of dynamite put down at its feet (a sentry gun is placed too, but it is no payload).
  local FEET = {parabolic = true, ["fuse/bounce"] = true, placed = true}

  -- What an item would do to the worm that fires it straight down, or nil when it cannot hurt it that way. W: PHYS's.
  local function selfHarm(name)
    local k = KNOW.get(name)
    if not k or k.layer == "unknown" or k.taken then return nil end
    local model, family = FAMILY.of(k)
    if not FEET[family] or (model and model.exec) then return nil end   -- (one its family plays its own way is not EXEC.shoot's)
    local W = PHYS.weapon(name, k.hint)
    if not W or W.class ~= "payload" then return nil end
    if not (W.onLand or W.onExpiry or W.atRest) then return nil end      -- nothing sets it off at the feet
    -- ranked by its main blast only: bomblets and later bursts scatter, and may land on others (REMOTE.blast's one-blast rule)
    local harm = W.damageRadius > 0 and W.damage or 0
    local b, split = W.bomblets, (W.bomblets or W.bursts) and true or false
    if harm <= 0 and not (b and b.weapon and b.weapon.damageRadius > 0 and b.weapon.damage > 0) then return nil end
    return harm, W, k, split
  end

  -- The items to fire at its feet, the best first: the ordered one when it can do it, then the rest of the panel by the harm
  -- its main blast would do, with those that scatter bomblets or bursts last. A panel that cannot be read holds the ordered
  -- weapon (when there is one) and the bazooka, as an order is checked against it.
  local function feet(T, ordered)
    local ammo, names = panel(T), {}
    if next(ammo) then
      for name, n in pairs(ammo) do
        if n ~= 0 then names[#names + 1] = name end
      end
    else
      if ordered then names[#names + 1] = ordered end
      names[#names + 1] = REMOTE.DEFAULT
    end
    local out, seen = {}, {}
    for _, name in ipairs(names) do
      local harm, W, k, split = selfHarm(name)
      if harm and not seen[name] then
        seen[name] = true
        out[#out + 1] = {item = name, harm = harm, W = W, k = k, split = split, ordered = name == ordered}
      end
    end
    table.sort(out, function(a, b)
      if a.ordered ~= b.ordered then return a.ordered end
      if a.split ~= b.split then return b.split end
      if a.harm ~= b.harm then return a.harm > b.harm end
      return a.item < b.item
    end)
    return out
  end

  -- Straight down, at the least power and the shortest fuse, with no error: a plan of its own, for EXEC.shoot.
  local function downward(T, c)
    local me = EXEC.me(T)
    return {kind = "attack", item = c.item, key = c.k.key, stance = {id = "here", kind = "here"}, why = "self_destruct",
      option = {yaw = me.yaw, pitch = math.max(-1.57, c.W.aimMin or -1.57), hold = 0, fuse = c.W.adjustableFuse and 1 or nil}}
  end

  -- Fires at its own feet with the first item that will go. Nothing is searched and nobody is aimed at, and the worm does not
  -- run from it afterwards: there is no retreat, for what it put down is meant for itself.
  local function selfDestruct(T, order)
    local ordered = order and order.weapon
    T.want = ordered
    local list = feet(T, ordered)
    if #list == 0 then
      U.log("info", "remote: turn " .. T.key .. " below zero: nothing in the panel can hurt the worm, it does nothing")
      return
    end
    for _, c in ipairs(list) do
      if phase() ~= "play" then return end
      U.log("info", string.format("remote: turn %s below zero: worm fires %s at its own feet%s", T.key, c.item,
        c.ordered and " (the weapon it was told to use)" or ordered and " (instead of " .. ordered .. ")" or ""))
      local plan = downward(T, c)
      T.plan, T.from, T.want = plan, EXEC.me(T).pos, c.item
      T.pressed, T.shooting = false, c.item
      local before = {ammo = ammoNow(T, c.item), kinds = kinds()}
      local ok, why = EXEC.take(T, c.item)
      if ok then
        gap(T)
        ok, why = EXEC.shoot(T, plan)
      end
      T.shooting = nil
      if T.pressed then
        T.fired = c.item
        if ok then used(T, plan, before) end
        return
      end
      U.log("info", "remote: below zero, " .. c.item .. " was not fired: " .. tostring(why))
      if ENDED[why] then return end
    end
  end

  local function phone(T)
    T.phone, noClock = true, nil
    REMOTE.begin(T)
    local t0 = ms()
    -- what can be chosen is searched while the phone's player thinks
    local world = THINK.start{run = REMOTE.search, key = T.key, level = LEVELS.GOD, seed = T.spec.seed, persona = T.spec.persona}
    if not world then U.log("warn", "remote: no options this turn") end
    while not wum.pilot.available() do
      if not T.readied and ms() - t0 >= SETTLE then T.readied = wum.pilot.ready() end
      frame()
    end
    T.start = ms()
    -- the turn's clock is only true from here on
    local turnMs = (wum.game.match() or {}).turnMs or 0
    local stopAt = math.max(0, REMOTE.stopAt(turnMs) - REMOTE.GRACE)    -- a move tapped in time may still be coming
    if turnMs > 0 and left() <= 0 then turnMs, stopAt, noClock = NOCLOCK, NOCLOCK_LEFT, T.start + NOCLOCK end
    -- the phone is told of the stand-in clock: its player's stop is GRACE before the wait ends, as with a real one
    REMOTE.playing(noClock and {stop = noClock - NOCLOCK_LEFT - REMOTE.GRACE, ends = noClock})
    local cap = ms() + (turnMs > 0 and turnMs or 120000) - stopAt + 2000
    local level
    repeat
      frame()
      if phase() ~= "play" then error(OVER, 0) end
      level = REMOTE.answered(T)
    until level or (turnMs > 0 and left() <= stopAt) or ms() >= cap
    THINK.cancel()
    local answered = level ~= nil
    level = level or 1
    -- below zero has no table of its own: level 1's paces it, and nothing else of a level is asked for
    T.sabotage = level == 0 or nil
    T.governed, T.level, T.spec.level, T.lv = level, level, level, assert(LEVELS.get(math.max(1, level)), "no such level")
    T.wait = ms() - T.start
    local order = REMOTE.acting(T, level)
    if T.sabotage then                   -- no walk, whatever the order: it fires at its own feet, or ends its turn
      T.arrived, T.move = false, order and order.move or false
      EXEC.wait(5000, function() return still(T) end)
      selfDestruct(T, order)
      if not T.fired and phase() == "play" then pass(T, true) end
      return
    end
    MOVE.jumps = EXEC.jumps
    T.arrived, T.move = true, order and order.move or false
    if order and order.hide and not order.move then T.hide, T.hid = order.hide, false end   -- (never below zero: above)
    local walkWhy
    T.banned, T.blocked = {}, {}         -- moves and places a walk of this turn failed at
    -- an order to move to where the worm stands is one to stay there
    local stay = order and order.move and (not order.stops and order.dest or order.stops and #order.stops == 1 and order.stops[1])
    if stay then stay = flat(EXEC.me(T).pos, stay) <= ARRIVED and math.abs(EXEC.me(T).pos.y - stay.y) <= ARRIVED_UP end
    if order and (order.stops or order.dest) and not stay then walkWhy = walkStops(T, order) end
    EXEC.wait(5000, function() return still(T) end)
    if T.move then                       -- a move only fires nothing, whatever happened on the way
      T.reason = not T.arrived and (phase() ~= "play" and "turn_ended" or walkWhy and "walk_failed" or "unreachable")
        or not answered and "no_answer"
        or "ok"
      if phase() == "play" then pass(T, true) end
      return
    end
    gap(T)
    local why = shoot(T, order)
    local s, a = T.shot, T.asked
    local switched = s and a and (a.weapon and a.weapon ~= s.item or a.target and a.target ~= s.slot)
    T.reason = not T.fired and (phase() == "play" and why or "turn_ended")
      or switched and "fallback_shot"
      or not T.arrived and (walkWhy and "walk_failed" or "unreachable")
      or not answered and "no_answer"
      or not order and "no_order"
      or "ok"
    if not T.fired and phase() == "play" then pass(T, true) end
  end

  local function play(T)
    setup(T)
    if switches().route then return EXEC.routeTurn(T, switches().route) end
    if REMOTE.isPhone(T.player) then return phone(T) end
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
      REMOTE.finish(turn)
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
    if T and T.haul and T.haul.on then haulLook(T) end
    if not T or not co then return end
    local ok, err = coroutine.resume(co)
    if coroutine.status(co) ~= "dead" then return end
    co = nil
    if ok then
      report(T)
      REMOTE.finish(T)
    elseif err == OVER then
      stop()
    else                             -- an error of ours: let go of everything, and skip the turn
      U.log("error", "turn " .. T.index .. ": " .. tostring(err))
      THINK.cancel()
      if T.failed or T.shadow then return stop() end
      T.failed, T.start = true, T.start or ms()
      if T.phone then T.reason = "error" end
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
    local T = {index = e.index, team = e.team, worm = e.worm, did = {}, shadow = s.shadow, key = REMOTE.key(e.index)}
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
