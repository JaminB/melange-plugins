-- A phone's way by jetpack: to a chosen point its worm cannot walk to (walkStops in 75_exec.lua asks).
--
--   FLIGHT.canStop(T)                whether there is a jetpack to use, and a land query to plan with
--   FLIGHT.toStop(T, stop, msLeft)   flies to the stop, or to the nearest good ground within `NEAR` of it: true, or nil and why
--
-- It is the phone's walking rule in the air: no way into a wall (the plan's path is cast: only a wall's hit hurts, a jetpack's
-- landing never does, docs/re/hands-flight.md), no landing in or by the sea, near a landmine or on a worm. The
-- level governs the walk and the shot, not the flight: a flight with an aim error is refused as unsound, so it has none.
-- With no such landing the worm does not take off.
do
  local RANGE, LEAST = 800, 90      -- units a flight goes, as the planner's own (78_flight.lua)
  local NEAR, NEAR_UP = 25, 35      -- a landing this near the stop is at the stop (walkStops: 30 and 40)
  local SHORE = 30                  -- dry land this far round the landing: it slides on a few units
  local WORM = 25                   -- units kept from another worm
  local SEARCH = 2000               -- ms of the turn the plan may take
  local FACE, REST = 2500, 2000     -- ms to take the jetpack and turn; to come to rest
  local TRIES = 4                   -- places a plan is made for

  local function ms() return EXEC.ms() end
  local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

  function FLIGHT.canStop(T)
    local ammo = wum.game.ammo and wum.game.ammo(T.team) or {}
    return wum.game.landRay ~= nil and (ammo.kUtilityJetpack or 0) ~= 0 and not EXEC.me(T).anchored
  end

  local function clear(T, p)
    for _, e in ipairs(wum.game.entities and wum.game.entities("mine") or {}) do
      if e.pos and flat(e.pos, p) < MOVE.MINE + 15 and math.abs(e.pos.y - p.y) < 60 then return false end
    end
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.alive and w.slot ~= T.worm and flat(w.pos, p) < WORM and math.abs(w.pos.y - p.y) < 40 then return false end
    end
    return true
  end

  -- Good ground at x, z near the stop's height, or nil.
  local function ground(T, env, stop, x, z)
    local gy = env.ground(x, stop.y + 30, z)
    if not gy or math.abs(gy - stop.y) > NEAR_UP or gy < env.water + 14 or not FLIGHT.flatSpot(env, x, gy, z) then return nil end
    for k = 0, 7 do
      local a = k * math.pi / 4
      local q = env.ground(x + math.sin(a) * SHORE, gy + 30, z + math.cos(a) * SHORE)
      if not q or q < env.water + 8 then return nil end
    end
    local p = {x = x, y = gy, z = z}
    return clear(T, p) and p or nil
  end

  function FLIGHT.toStop(T, stop, msLeft)
    if not FLIGHT.canStop(T) then return nil, "no jetpack" end
    local me = EXEC.me(T)
    local d = flat(me.pos, stop)
    if d < LEAST or d > RANGE then return nil, "distance" end
    local env, pause, t0 = FLIGHT.env(nil, nil, true), FLIGHT.pauser(), ms()
    local dest, plan, tried = nil, nil, 0
    for k = -1, 7 do                -- the stop itself, then round it
      local r, a = k < 0 and 0 or NEAR - 5, k * math.pi / 4
      local p = ground(T, env, stop, stop.x + math.sin(a) * r, stop.z + math.cos(a) * r)
      if p then
        tried = tried + 1
        plan = FLIGHT.reach(me, p, env, nil, pause)
        if plan then dest = p break end
      end
      if tried >= TRIES or ms() - t0 > SEARCH then break end
    end
    if not dest then return nil, tried == 0 and "no landing" or "no flight" end
    if ms() - t0 + FACE + plan.ticks * FLIGHT.K.tick + REST > msLeft then return nil, "time" end
    local ok, info = FLIGHT.jet(T, dest, {err = 0})
    EXEC.take(T, REMOTE.DEFAULT)    -- the jetpack is put away: the next steps are on foot
    if not ok then return nil, info end
    T.camera = nil                  -- the flight turned the worm: the next step looks again which way the inputs go
    T.did[#T.did + 1] = string.format("flew %.0f units", d)
    U.log("info", string.format("remote: turn %s flew %.0f units by jetpack, landed %.0f from its stop, %s HP", T.key, d,
      flat(EXEC.me(T).pos, stop), tostring(info.hp)))
    return true
  end
end
