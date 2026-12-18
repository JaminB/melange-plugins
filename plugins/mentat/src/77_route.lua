-- ROUTE: going to a stance. EXEC.go follows the stance's path of the nav graph by wum.pilot holds, a step at a time, and looks at
-- where the worm is after every one (pure pursuit): walks, drops off an edge, forward jumps and backflips, then the crate the
-- stance is for. What a level may do is checked here again (H1: no forward jump at CPU 1, backflips only at CPU 4 and up), and a
-- worm that is about to take a fall that hurts, or to leave the land, stops, when its level takes no such risk. The sea always
-- stops it: the whole step is looked at, a slope that slides into the sea is not stepped on, a look the game does not answer is no
-- "safe", and a hop up a ledge the worm's width does not fit is not tried.
--
--   EXEC.go(T, stance, untilMs)   true when there, else false, why: "phase", "time", "stuck", "allowance", "fall", "arc", "landing",
--                                 "no-jump", "crate", "sea", "mine" (a step or a landing that closes in on a landmine), "look" (no answer to a look), or a pilot call's refusal
--   EXEC.jumps = true             the planner may plan routes with jumps
--   T.moves                       what the route did: {walk (units), jumps, backflips, falls, hurt (HP the falls cost), crates}
--   T.careful                     a phone's walk: at any level no step or hop that hurts, none towards a landmine ("mine"), none
--                                 that leads far below its way, and with the camera unknown a look all round
--   MENTAT_TEST.exec{route = {...}}   a test turn that only goes to a place: see EXEC.routeTurn
--
-- The model (re-nav, docs/re/hands-nav.md): a worm walks 1.225 units a tick; a forward jump leaves 15 ticks after the press at
-- (JumpDistance 80 / flight time) along its facing, a backflip the same against it with the flip's numbers; a direction held in
-- flight bends the arc, so none is. A fall hurts from a drop of 180 units.
do
  local SPEED = 1.225              -- units a tick
  local G = -0.00025               -- units per ms squared
  local FALL_FROM = 0.3            -- units per ms: a landing faster than this along the normal hurts
  local ARMS = {jump = {vh = 0.063246, vy = 0.158114, sign = 1}, backflip = {vh = 0.031623, vy = 0.2, sign = -1}}
  local TAKEOFF = 2.5              -- how near the takeoff node a hop starts, in units
  local STEPS = {[0] = {"MoveForward"}, {"MoveForward", "MoveRight"}, {"MoveRight"}, {"MoveBackward", "MoveRight"}, {"MoveBackward"},
    {"MoveBackward", "MoveLeft"}, {"MoveLeft"}, {"MoveForward", "MoveLeft"}}
  local side = 1                   -- which way round MoveRight is; learned
  local watch, hurt                -- the worm being watched by the frame; routes whose worm's health is read at the next turn

  EXEC.jumps = true

  local function phase() return EXEC.phase() end
  local function ms() return EXEC.ms() end
  local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  -- The damage of a landing at vertical speed vn (units per ms, negative down): the engine's own.
  function EXEC.fallDamage(vn, ratio)
    if vn >= -FALL_FROM then return 0 end
    return math.floor((-FALL_FROM - vn) * (ratio or 100)) + 1
  end
  -- The damage of a free fall of h units from rest.
  function EXEC.dropDamage(h, ratio)
    if h <= 0 then return 0 end
    return EXEC.fallDamage(-math.sqrt(-2 * G * h), ratio)
  end

  local WALK_V = SPEED / 20        -- units per ms
  -- How far down the ground is under a point: math.huge when there is none (the sea, a pit); nil when the game gave no answer for
  -- a while (a look it refuses over its budget is asked again at the next frame). With no landRay at all, 0.
  local function depth(x, y, z)
    local ray = wum.game.landRay
    if not ray then return 0 end
    for _ = 1, 25 do
      local t, why = ray(x, y + 25, z, x, y - 600, z)
      if t then return t * 625 - 25 end
      if why == nil then return math.huge end
      EXEC.frame()
    end
  end
  -- What lies `len` units along a heading: its depth below the worm (third result), or "sea", "fall" (and its damage: a drop that
  -- hurts), "unsure" (no answer: never read as safe).
  local function perilAt(w, heading, len, water)
    local x, z = w.pos.x + math.sin(heading) * len, w.pos.z + math.cos(heading) * len
    local h = depth(x, w.pos.y, z)
    if not h then return "unsure" end
    if w.pos.y - h < water + 4 then return "sea" end
    if EXEC.dropDamage(h) > 0 then return "fall", EXEC.dropDamage(h) end
    return nil, nil, h
  end
  -- A worm that steps off a ledge keeps its walking speed in the air, and comes down well beyond the edge (a ledge of 18 units: some
  -- 20 units on, over a cliff behind it). Where the flight from `len` units along (the ground there `d` below the worm) comes down:
  -- "sea", "fall" (and its damage) or nil. The game's own sweep follows it; without one nothing is said.
  local function leavesLand(w, heading, len, d, water)
    local sweep = wum.game.sweep
    if not sweep then return nil end
    local p = {x = w.pos.x + math.sin(heading) * len, y = w.pos.y - d + 1, z = w.pos.z + math.cos(heading) * len}
    local v = {x = math.sin(heading) * WALK_V, y = 0, z = math.cos(heading) * WALK_V}
    for _ = 1, 25 do
      local hit, why = sweep(p, v, {x = 0, y = G, z = 0})
      if hit then
        if hit.y < water + 4 then return "sea" end
        local dmg = EXEC.fallDamage(G * hit.t)
        if dmg > 0 then return "fall", dmg end
        return nil, nil, hit                    -- (where it comes down: a careful worm looks how far below its way)
      end
      if not why then return "sea" end          -- no land before the path falls to the sea
      EXEC.frame()
    end
    return "unsure"
  end
  -- Whether a worm that sets foot `foot` units that way slides down a steep shore into the sea: steep there already, and all the
  -- way down. (A cliff some steps further on is no reason not to set out.)
  local function slides(w, heading, water, foot)
    for _, len in ipairs{foot, 10, 20, 30, 45} do
      local h = depth(w.pos.x + math.sin(heading) * len, w.pos.y, w.pos.z + math.cos(heading) * len)
      if not h then return "unsure" end
      if w.pos.y - h < water + 4 then return "sea" end
      if h < 0.8 * len then return false end
    end
    return false
  end
  -- The step that is safe to take: its ticks (fewer by an edge), or nil, why, HP. The whole step is looked at (its middle too), and
  -- the slope beyond it. A look that is not answered is no "safe".
  local function walkStep(T, w, heading, ticks)
    local water = (wum.game.match() or {}).waterLevel or -1e9
    local bad, dmg
    local function ahead(n)
      local len = n * SPEED + 4
      local m = math.ceil(len / 6)                      -- a look every 6 units or so, the end of the step last
      local before = 0                                  -- how far down the ground was at the look before
      bad, dmg = nil, nil
      for k = 1, m do
        local h
        bad, dmg, h = perilAt(w, heading, len * k / m, water)
        if bad then break end
        if h - before > 6 then                          -- an edge between the two looks: the worm goes on in the air
          bad, dmg = leavesLand(w, heading, len * (k - 0.5) / m, before, water)
          if bad then break end
        end
        before = h
      end
      if not bad then bad = slides(w, heading, water, n * SPEED + 1) or nil end
      return bad
    end
    if ahead(ticks) and ticks > 5 then ticks = 5 bad, dmg = nil, nil ahead(ticks) end     -- a shorter step may still be safe
    if bad then return nil, bad, dmg end
    return ticks
  end

  -- A phone's worm looks harder (T.careful), on top of walkStep: what lies to either side of the step (the camera's heading is only
  -- known to some degrees), no way down far below its way (`low`: a cliff of 140 units does not hurt, but leaves the way), and with
  -- the camera unknown, all round it.
  -- What lies `len` units along a heading for a careful worm: perilAt's answer, or "fall" when the ground there, or where a walk
  -- off the edge there comes down, is below `low` (nil: no matter).
  local function carefulAt(w, heading, len, water, low)
    local bad, dmg, h = perilAt(w, heading, len, water)
    if bad then return bad, dmg end
    if low and w.pos.y - h < low then return "fall" end
    if h > 20 then
      local hit
      bad, dmg, hit = leavesLand(w, heading, len, 0, water)
      if bad then return bad, dmg end
      if low and hit and hit.y < low then return "fall" end
    end
  end
  -- The step that is safe to take: its ticks (fewer by an edge), or nil, why, HP.
  local function carefulStep(T, w, heading, ticks, low)
    local water = (wum.game.match() or {}).waterLevel or -1e9
    if not T.camera then             -- it may go any way: the least that shows which, where some way is not safe
      for k = 0, 7 do
        local s = slides(w, k * math.pi / 4, water, 4)
        if s then return nil, s end
      end
      for k = 0, 7 do
        local bad, dmg = carefulAt(w, k * math.pi / 4, 9, water, low)
        if bad and phase() == "retreat" then return nil, bad, dmg end      -- no need to go anywhere: it stays
        if bad then return 2 end
      end
      return ticks
    end
    local n, bad, dmg = walkStep(T, w, heading, ticks)
    if not n then return nil, bad, dmg end
    local function ahead(m, off) return carefulAt(w, heading + off, m * SPEED + 4, water, low) end
    if n > 5 then
      if not ahead(n, 0) and not ahead(n // 2, 0) and not ahead(n, 0.35) and not ahead(n, -0.35) then return n end
      n, bad, dmg = walkStep(T, w, heading, 5)
      if not n then return nil, bad, dmg end
    end
    bad, dmg = ahead(n, 0)
    if bad then return nil, bad, dmg end
    return n
  end
  -- Whether going from `from` to `to` closes in on a landmine: it ends within MINE - 10 of one and nearer than it began (a worm
  -- that starts beside a mine may still walk away from it). A mine on a walk's way blew a worm into the sea (fix-drown).
  local MINE = 60                  -- no nearer a landmine than this (the phone's careful walk uses the same)
  local function mined(from, to)
    for _, e in ipairs(wum.game.entities and wum.game.entities("mine") or {}) do
      local m = e.pos
      if m and math.abs(m.y - from.y) < 60 then
        local d = flat(to, m)
        if d < MINE - 10 and d < flat(from, m) then return true end
      end
    end
    return false
  end

  -- What a worm's own steps are, as a group: a frame of watching tells jumps, flips and falls by the engine's move state.
  local function observe()
    local T = watch
    if not T or not T.moves then return end
    local w
    for _, r in ipairs(wum.game.worms() or {}) do
      if r.slot == T.worm then w = r break end
    end
    if not w then return end
    local st = w.state or ""
    local m, last = T.moves, watch.last
    if st ~= last then
      if st == "jumping" then m.seenJumps = m.seenJumps + 1 end
      if st == "backflipping" then m.seenFlips = m.seenFlips + 1 end
      if st == "falling" then
        watch.fallFrom = w.pos.y
      elseif last == "falling" and watch.fallFrom then
        local h = watch.fallFrom - w.pos.y
        if h > 4 then
          m.falls = m.falls + 1
          m.fallHeight = math.max(m.fallHeight, h)
        end
        watch.fallFrom = nil
      end
      watch.last = st
    end
  end
  U.on("melange.frame", observe)

  -- ------------------------------------------------------------ walking
  -- The Move inputs go by the camera, which a mod cannot read. So each step shows which way its inputs went, and the next takes the
  -- best of the eight directions there are. Before the first one has shown it, the directions are tried in turn.
  -- One step towards x, z. Returns how far it got, or nil and why.
  -- y: how high the way is there (a careful worm steps off no edge that leads far below both ends).
  local function stepTo(T, x, z, ticks, y)
    local w = EXEC.me(T)
    local want, k = math.atan(x - w.pos.x, z - w.pos.z), 0
    local heading = want
    if T.camera then
      k = math.floor(side * EXEC.wrap(want - T.camera) / (math.pi / 4) + 0.5) % 8
      heading = T.camera + side * k * math.pi / 4
    else
      ticks = math.min(ticks, 4)
      k = (T.probe or 0) % 8
    end
    -- an edge the step would go over: a fall that hurts, or the sea
    local n, bad, dmg
    if T.careful then
      n, bad, dmg = carefulStep(T, w, heading, ticks, y and math.min(y, w.pos.y) - 30)
      w = EXEC.me(T)
    else
      n, bad, dmg = walkStep(T, w, heading, ticks)
    end
    ticks = n or ticks
    if bad then
      if bad ~= "fall" or T.careful or T.lv.movement.fallRisk <= 0 then
        T.did[#T.did + 1] = "stopped before " .. bad .. (dmg and (" (" .. dmg .. " HP)") or "")
        return nil, bad == "sea" and "sea" or bad == "unsure" and "look" or "fall"
      end
    end
    local reach = ticks * SPEED + 4
    if mined(w.pos, {x = w.pos.x + math.sin(heading) * reach, z = w.pos.z + math.cos(heading) * reach}) then
      T.did[#T.did + 1] = "stopped before a mine"
      return nil, "mine"
    end
    local x0, z0 = w.pos.x, w.pos.z
    local ok, why = EXEC.call(T, table.concat(STEPS[k], "+") .. " " .. ticks, "hold", STEPS[k], ticks)
    if not ok then return nil, why end
    EXEC.wait(5000, function() return EXEC.still(T) end)
    w = EXEC.me(T)
    local dx, dz = w.pos.x - x0, w.pos.z - z0
    local d = math.sqrt(dx * dx + dz * dz)
    if d > 1 then
      local went, turned = math.atan(dx, dz), k * math.pi / 4
      if T.camera and k % 4 ~= 0 and math.abs(EXEC.wrap(went - T.camera - side * turned)) > 0.6
        and math.abs(EXEC.wrap(went - T.camera + side * turned)) < 0.3 then
        side = -side
      end
      T.camera, T.probe = went - side * turned, nil
    elseif not T.camera then
      T.probe = (T.probe or 0) + 1                  -- that way is blocked: the next of the eight
    end
    T.moves.walk = T.moves.walk + d
    return d
  end

  -- ------------------------------------------------------------ jumps and flips
  -- Where a hop would land (a point of the land, and the damage of the landing), from the worm's place and the yaw it faces. nil
  -- when the game cannot say or no land is met.
  function EXEC.hopLanding(kind, pos, yaw)
    local a = ARMS[kind]
    local sweep = wum.game.sweep
    if not (a and sweep) then return nil end
    local v = {x = math.sin(yaw) * a.vh * a.sign, y = a.vy, z = math.cos(yaw) * a.vh * a.sign}
    local hit = sweep(pos, v, {x = 0, y = G, z = 0}, 4000)
    if not hit then return nil end
    return {x = hit.x, y = hit.y, z = hit.z, t = hit.t, damage = EXEC.fallDamage(a.vy + G * hit.t)}
  end

  -- Whether a jump up a ledge has room for the worm's width: the arc is a line, and a worm whose side meets the lip falls back
  -- (measured on Helter Skelter: 3 such jumps and 4 good ones, arcs 6 units to the left and right of the middle one).
  function EXEC.hopFits(kind, pos, yaw, land)
    if land.y - pos.y < 20 then return true end
    for _, s in ipairs{-6, 6} do
      local p = {x = pos.x + math.cos(yaw) * s, y = pos.y, z = pos.z - math.sin(yaw) * s}
      local side = EXEC.hopLanding(kind, p, yaw)
      if side and flat(side, pos) > 12 and (math.abs(side.y - land.y) > 5 or flat(side, land) > 18) then return false end
    end
    return true
  end

  local function hop(T, kind, to, cell)
    local m = T.lv.movement
    if (kind == "jump" and not m.jump) or (kind == "backflip" and not m.backflip) then return false, "allowance" end
    local w = EXEC.me(T)
    local yaw = math.atan(to.x - w.pos.x, to.z - w.pos.z)
    if kind == "backflip" then yaw = yaw + math.pi end        -- the worm stands with its back to where it goes
    -- the level's own error, as an angle
    if (m.jumpError or 0) > 0 then yaw = yaw + SKILL.normal(T.leg) * m.jumpError * SKILL.ANGLE end
    local land = EXEC.hopLanding(kind, w.pos, yaw)
    if wum.game.sweep then
      T.did[#T.did + 1] = land and string.format("%s arc lands (%.0f %.0f %.0f) for (%.0f %.0f %.0f) from (%.0f %.0f %.0f)", kind, land.x, land.y, land.z,
        to.x, to.y, to.z, w.pos.x, w.pos.y, w.pos.z) or (kind .. " arc: no land")
      if not T.forceArc then          -- (a test can ask for the hop anyway, to see where it really goes)
        if not land then return false, "arc" end
        if flat(land, to) > 1.35 * cell or math.abs(land.y - to.y) > 40 then return false, "arc" end
        if not EXEC.hopFits(kind, w.pos, yaw, land) then return false, "arc" end
        if land.damage > 0 and (T.careful or (m.fallRisk or 0) <= 0) then return false, "fall" end
        if mined(w.pos, land) then return false, "mine" end
        -- a climb that is missed (the worm meets the lip and drops back) comes down short of the ledge: sea or a fall that hurts there
        -- is not a risk a hop takes (a ledge jump over a drop to the sea drowned a worm: fix-drown)
        if land.y - w.pos.y >= 20 then
          local water, dist = (wum.game.match() or {}).waterLevel or -1e9, flat(land, w.pos)
          for _, f in ipairs{0.3, 0.6, 0.9} do
            local bad, dmg = perilAt(w, math.atan(to.x - w.pos.x, to.z - w.pos.z), dist * f, water)
            if bad == "sea" or (bad == "fall" and (T.careful or (m.fallRisk or 0) <= 0)) or bad == "unsure" then
              T.did[#T.did + 1] = string.format("%s: a miss falls to %s (%s HP) %.0f units on", kind, bad, tostring(dmg), dist * f)
              return false, "fall"
            end
          end
        end
      end
    end
    local ok, why = EXEC.call(T, string.format("face %.3f", yaw), "face", {yaw = yaw, tol = 0.004})
    if not ok then return false, why end
    if math.abs(EXEC.wrap(EXEC.me(T).yaw - yaw)) > 0.02 then return false, "face" end
    EXEC.wait(2000, function() return EXEC.still(T) end)
    local before = EXEC.me(T).pos
    if kind == "jump" then
      ok, why = EXEC.call(T, "jump", "hold", {"Jump"}, 3)
      T.moves.jumps = T.moves.jumps + 1
    else
      ok, why = EXEC.call(T, "backflip", "sequence", {{"JumpBack", at = 0, ticks = 3}, {"JumpBack", at = 9, ticks = 3}})
      T.moves.backflips = T.moves.backflips + 1
    end
    if not ok then return false, why end
    EXEC.wait(1500, function() return (EXEC.me(T).physicsState or 0) ~= 0 end)       -- the takeoff is 15 ticks after the press
    EXEC.wait(9000, function() return EXEC.still(T) end)
    w = EXEC.me(T)
    if flat(w.pos, before) < 8 then return false, "no-jump" end
    T.did[#T.did + 1] = string.format("%s landed %.0f from its mark", kind, flat(w.pos, to))
    return true
  end

  -- ------------------------------------------------------------ the route
  local function crateAt(pos)
    local best, bestD = nil, 30
    for _, e in ipairs(wum.game.entities and wum.game.entities("crate") or {}) do
      if e.pos then
        local d = flat(e.pos, pos)
        if d < bestD then best, bestD = e, d end
      end
    end
    return best
  end

  -- Walks to a crate the stance is for, until it is taken.
  local function fetch(T, pos, untilMs)
    local still, stuck = 0, 0
    for _ = 1, 40 do
      local c = crateAt(pos)
      if not c then
        T.moves.crates = T.moves.crates + 1
        return true
      end
      local p = phase()
      if p ~= "play" and p ~= "retreat" then return false, "phase" end
      if ms() >= untilMs then return false, "time" end
      local w = EXEC.me(T)
      local d = flat(w.pos, c.pos)
      if d < 2.5 then
        still = still + 1
        if still > 2 then return false, "crate" end
      end
      local moved, why = stepTo(T, c.pos.x, c.pos.z, math.max(1, math.min(10, math.floor(d / SPEED))))
      if not moved then return false, why end
      stuck = moved < 0.5 and stuck + 1 or 0
      if stuck > 3 then return false, "crate" end
    end
    return false, "crate"
  end

  -- A search in a turn gives up the frame at a full slice: a call has an instruction budget (500000), and one that runs over
  -- is a fault; three of them and Melange silences the mod for the session.
  local function pauser()
    local load = 0
    return function(n)
      load = load + (n or 1)
      if load >= PHYS.K.slice then load = 0; EXEC.frame() end
    end
  end
  local function points(g, path, kinds)
    local pts = {}
    for i, node in ipairs(g and path or {}) do
      local n = g.nodes[node]
      pts[i] = {x = n[1], y = n[2], z = n[3], kind = kinds and kinds[i] or "walk", node = node}
    end
    return pts
  end
  local function isHop(q) return q and (q.kind == "jump" or q.kind == "backflip") end
  local REROUTE = {arc = true, landing = true, fall = true, ["no-jump"] = true, stuck = true, level = true, face = true}

  function EXEC.walk(T, stance, untilMs)
    T.moves = T.moves or {walk = 0, jumps = 0, backflips = 0, falls = 0, fallHeight = 0, crates = 0, seenJumps = 0, seenFlips = 0,
      reroutes = 0}
    T.leg = T.leg or RAND.new(RAND.seed((T.player or {}).seed or 0, T.team or 0, T.index or 0, "leg"))
    watch = T
    watch.last = nil
    local g = NAV.graph
    local cell = g and g.cell or 20
    local m = T.lv.movement
    local pts = points(g, stance.path, stance.kinds)
    if #pts == 0 then pts[1] = {x = stance.pos.x, y = stance.pos.y, z = stance.pos.z, kind = "walk"} end
    local function allowed()          -- a rule of the level, held here too
      for _, q in ipairs(pts) do
        if (q.kind == "jump" and not m.jump) or (q.kind == "backflip" and not m.backflip) then return false end
      end
      return true
    end
    if not allowed() then return false, "allowance" end
    local fromNode, goal = stance.from, stance.goal or stance.node
    local i, stuck, best = 1, 0, nil
    local careful = T.careful
    local banned, reroutes = careful and T.banned or {}, 0        -- a phone's are kept for the rest of its turn
    local function result(ok, why)
      watch = nil
      return ok, why
    end
    -- the way from where the worm is, when the one planned has failed
    local function ban(why)
      local a = pts[i - 1] and pts[i - 1].node or fromNode
      if a and pts[i] and pts[i].node then banned[a * 65536 + pts[i].node] = true end
      -- what stopped it is wider than one link of the graph: a phone's worm goes round the place
      if careful and T.blocked and pts[i] and (why == "stuck" or why == "mine") then 
        local p = EXEC.me(T).pos
        T.blocked[#T.blocked + 1] = {x = pts[i].x, y = pts[i].y, z = pts[i].z, from = {x = p.x, y = p.y, z = p.z}}
      end
    end
    local function reroute(why)
      if reroutes >= (careful and 5 or 3) or not (g and goal) then return false end
      reroutes = reroutes + 1
      local start
      if careful then start = MOVE.start(g, EXEC.me(T).pos, pauser(), T.blocked) else start = NAV.nearest(g, EXEC.me(T).pos, pauser()) end
      if not start then return false end
      local avoid, load = stance.avoid, stance.avoidLoad
      if careful and T.blocked and #T.blocked > 0 then avoid, load = MOVE.around(g, T.blocked, avoid, start), (load or 0) + 0.1 * #T.blocked end
      local water = (wum.game.match() or {}).waterLevel or -1e9
      local R = NAV.reach(g, start, {jump = m.jump, backflip = m.backflip, floor = water + 8, max = 3000, ban = banned, hopMs = 2500, maxDist = stance.limit,
        avoid = avoid, avoidLoad = load, maxDrop = stance.maxDrop}, pauser())
      if not R.ms[goal] then return false end
      pts = points(g, NAV.path(R, goal), NAV.kinds(R, goal))
      fromNode, i, stuck, best = start, 1, 0, nil
      T.moves.reroutes = T.moves.reroutes + 1
      T.did[#T.did + 1] = "another way (" .. why .. ")"
      return true
    end

    -- One move towards pts[i]. nil when it went well, else why not.
    local function step()
      local p = phase()
      if p ~= "play" and p ~= "retreat" then return "phase" end
      if ms() >= untilMs then return "time" end
      local w = EXEC.me(T)
      local q = pts[i]
      if isHop(q) then
        local a = pts[i - 1] or (fromNode and g.nodes[fromNode] and {x = g.nodes[fromNode][1], y = g.nodes[fromNode][2], z = g.nodes[fromNode][3]})
        if a and flat(a, w.pos) > TAKEOFF + 0.5 then       -- the takeoff first: the node before, within a few units
          local d0 = flat(a, w.pos)
          if best and d0 > best - 0.5 then stuck = stuck + 1 else stuck = 0 end
          best = d0
          if stuck == 3 then T.camera = nil end
          if stuck > 7 then return "stuck" end
          local moved, why = stepTo(T, a.x, a.z, math.max(1, math.min(15, d0 // SPEED, (untilMs - ms()) // 20)), a.y)
          return not moved and why or nil
        end
        local ok, why = hop(T, q.kind, q, cell)
        if not ok then return why end
        stuck, best = 0, nil
        w = EXEC.me(T)
        if flat(w.pos, q) > 1.4 * cell or math.abs(w.pos.y - q.y) > 40 then return "landing" end
        i = i + 1
        return nil
      end
      local function far(r) return math.sqrt((r.x - w.pos.x) ^ 2 + (r.z - w.pos.z) ^ 2) end
      for j = math.min(#pts, i + 3), i + 1, -1 do         -- past a point already, for a later one is here
        if not isHop(pts[j]) and far(pts[j]) < 6 and math.abs(pts[j].y - w.pos.y) < 12 then
          i, stuck, best = j, 0, nil
          q = pts[i]
          break
        end
      end
      local d = far(q)
      if d < 60 and w.pos.y < q.y - 30 then return "level" end    -- it has fallen below the route
      local tol = (i == #pts or isHop(pts[i + 1])) and 2.5 or 5
      if d < tol then
        i, stuck, best = i + 1, 0, nil
        return nil
      end
      if best and d > best - 0.5 then stuck = stuck + 1 else stuck, best = 0, d end
      if stuck == 3 then T.camera = nil end             -- look again which way the inputs go
      if stuck > 7 then return "stuck" end
      local ticks = math.max(1, math.min(15, d // SPEED, (untilMs - ms()) // 20))
      local moved, why = stepTo(T, q.x, q.z, math.floor(ticks), q.y)
      return not moved and why or nil
    end

    while i <= #pts do
      local why = step()
      if why then
        if not REROUTE[why] and not (careful and (why == "sea" or why == "mine")) then return result(false, why) end
        ban(why)
        if not reroute(why) then return result(false, why) end
      end
    end
    if stance.cratePos then
      local ok, why = fetch(T, stance.cratePos, untilMs)
      if not ok then return result(false, why) end
    end
    return result(true)
  end
  EXEC.go = EXEC.walk

  -- The last few units to an exact spot, straight and carefully: as near as it gets.
  function EXEC.reach(T, to, untilMs)
    local stuck = 0
    for _ = 1, 14 do
      local d = flat(EXEC.me(T).pos, to)
      if d < 2.5 or stuck > 2 or phase() ~= "play" or ms() >= untilMs then return d < 6 end
      local moved = stepTo(T, to.x, to.z, math.max(1, math.min(8, math.floor(d / SPEED))))
      if not moved then return false end
      stuck = moved < 0.5 and stuck + 1 or 0
    end
    return false
  end
  EXEC.fetch = fetch

  -- ------------------------------------------------------------ a test turn that only goes to a place
  -- MENTAT_TEST.exec{route = {seed = n, dist = reach in units (600), min = shortest route (80), want = "jump" | "backflip" | "crate"
  -- | "any"}}: instead of a plan the worm goes to one of the places its level could reach, with its level's allowances, and the turn
  -- ends there. One line "route: {json}" for each, and "route-after: {json}" with the health at the next turn (a fall hurts then).
  function EXEC.routeTurn(T, s)
    local t0 = ms()
    while not wum.pilot.available() do
      if not T.readied and ms() - t0 >= 600 then T.readied = wum.pilot.ready() end
      EXEC.sleep(20)
    end
    T.start = ms()
    for _ = 1, 600 do
      if NAV.graph then break end
      NAV.step()
      EXEC.sleep(20)
    end
    local world = WORLD.capture()
    local row = {turn = T.index, team = T.team, worm = T.worm, level = T.level, seed = s.seed}
    local function finish(ok, why)
      row.ok, row.why = ok and true or false, why
      local w = EXEC.me(T)
      row.hp1, row.pos1 = w.health, {x = w.pos.x, y = w.pos.y, z = w.pos.z}
      for k, v in pairs(T.moves or {}) do row[k] = v end
      if row.target then row.miss = flat(w.pos, row.target) row.miss3 = PHYS.dist(w.pos, row.target) end
      row.ms = ms() - (row.t0 or ms())
      row.did = T.did
      U.log("info", "route: " .. wum.json.encode(row))
      hurt = hurt or {}
      hurt[#hurt + 1] = {slot = T.worm, hp = row.hp0, team = T.team, turn = T.index, level = T.level, aliveHp = w.health}
      EXEC.call(T, "skip", "skip")
    end
    if not world or not world.nav then return finish(false, "no graph") end
    local me = EXEC.me(T)
    row.hp0, row.pos0 = me.health, {x = me.pos.x, y = me.pos.y, z = me.pos.z}
    local lv = {movement = setmetatable({walkBudget = s.dist or 600, reserveSec = 5}, {__index = T.lv.movement}),
      search = setmetatable({stances = s.count or 40}, {__index = T.lv.search})}
    local stances = MOVE.walk(world, lv)
    if s.flips then                  -- test: the places only a backflip reaches, and the hop made whatever the arc check says
      T.forceArc = true
      local g, st0 = world.nav, NAV.nearest(world.nav, me.pos, world.pause)
      local R = st0 and NAV.reach(g, st0, {jump = false, backflip = true, floor = world.water + 8, maxDist = s.dist or 600, max = 900}, world.pause)
      for _, node in ipairs(R and R.order or {}) do
        if R.via[node] == "backflip" then
          local n = g.nodes[node]
          stances[#stances + 1] = {id = "f" .. node, kind = "walk", node = node, pos = PHYS.v(n[1], n[2], n[3]), ms = R.ms[node], dist = R.dist[node],
            path = NAV.path(R, node), kinds = NAV.kinds(R, node), from = st0}
        end
      end
      row.flipStances = #stances
    end
    local r = RAND.new(RAND.seed(s.seed or 1, T.team, T.index, "route"))
    local want = s.cycle and s.cycle[T.index % #s.cycle + 1] or s.want or "any"
    local function gather(want)
      local pool = {}
      for _, st in ipairs(stances) do
        if st.kind == "walk" and st.path and #st.path > 0 and st.dist >= (s.min or 80) then
          local kinds = table.concat(st.kinds or {}, ",")
          local ok = want == "any" or (want == "crate" and st.crate) or (want == "jump" and kinds:find("jump")) or
            (want == "backflip" and kinds:find("backflip")) or (want == "hop" and (kinds:find("jump") or kinds:find("backflip")))
          if ok then pool[#pool + 1] = st end
        end
      end
      return pool
    end
    local pool = gather(want)
    row.want = want
    if #pool == 0 and want ~= "any" then            -- nothing of that kind in reach: any route will do, and the row says so
      pool, row.fallback = gather("any"), want
    end
    if #pool == 0 then return finish(false, "no route") end
    local st = pool[1 + math.floor(r() * #pool)]
    row.stance, row.kinds, row.dist, row.target = st.id, table.concat(st.kinds or {}, ","), st.dist, st.pos
    row.crate = st.crate and true or nil
    row.t0 = ms()
    local left = (wum.game.match() or {}).turnMsLeft or 30000
    local ok, why = EXEC.go(T, st, ms() + left - 2000)
    EXEC.wait(5000, function() return EXEC.still(T) end)
    return finish(ok, why)
  end

  -- At the next turn: what a route cost (a fall's damage comes at the turn's end).
  U.on("melange.turn", function()
    local list = hurt
    hurt = nil
    if not list then return end
    local now = {}
    for _, w in ipairs(wum.game.worms() or {}) do now[w.slot] = w end
    for _, h in ipairs(list) do
      local w = now[h.slot]
      U.log("info", "route-after: " .. wum.json.encode({team = h.team, turn = h.turn, level = h.level, worm = h.slot, hpBefore = h.hp,
        hpEnd = h.aliveHp, hpNow = w and w.health, alive = w and w.alive}))
    end
  end)
  local function reset()
    side, watch, hurt = 1, nil, nil
  end
  U.on("melange.match.start", reset)
  U.on("melange.match.end", reset)
end
