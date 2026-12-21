-- FLIGHT's executor against a small fake game: one frame is one tick; the worm flies by the model of the test (written here from
-- docs/re/hands-flight.md, with a different integrator order and a press lag the live game shows (3-tick press lag)), on a flat land with a pit of sea at z > 900.
local H = require("harness")
local check = H.check

local function game(opt)
  opt = opt or {}
  local g = {tick = 100, pend = {}, ends = {}, nextId = 0, phase = "intro", keys = {}, util = nil, jet = {fuel = 7500}, ammo = {kUtilityJetpack = 50, kUtilityParachute = 50},
    log = {}}
  local wum, mock, ns = H.load(function(w, m)
    m.testing = true
    m.registry.mods = {}
    m.notes.mentat = {["team.2"] = {persona = opt.persona or "neutral", level = opt.level or 6, seed = 77}}
    g.me = {slot = 8, team = 2, name = "Oskel", alive = true, health = 100, pos = {x = 0, y = 0, z = 0}, vel = {x = 0, y = 0, z = 0}, yaw = 0, aim = 0,
      physicsState = 0, state = "walking"}
    m.worms = {g.me}
    w.json = {encode = function(t) g.json = t g.rows = (g.rows or 0) + 1 return "json" end}
    w.game.tick = function() return g.tick end
    w.game.turn = function() return {index = g.index, team = 2, worm = 8, phase = g.phase, ai = true} end
    w.game.match = function() return {turnMs = 30000, turnMsLeft = 25000, waterLevel = -50} end
    w.game.entities = function(kind) return kind == "mine" and opt.mines or {} end
    w.game.landRay = function(x0, y0, z0, x1, y1, z1)
      -- flat land at y = 0, but for the sea where opt.sea says so
      if opt.sea and opt.sea(x0, z0) then return nil end
      if y0 >= 0 and y1 < 0 then return y0 / (y0 - y1) end
      if y0 < 0 then return 0 end
      return nil
    end
    w.game.sweep = function() return nil end
    w.game.var = function(n) if n == "Gravity" then return -0.00025 end end
    w.game.teams = function() return {{slot = 2, alliance = 1}} end
    if opt.ammo then g.ammo = opt.ammo end
    w.game.ammo = function() return g.ammo end
    w.game.utility = function()
      if not g.util then return nil end
      local u = {kind = g.util, worm = 8, active = g.util == "jetpack" and g.jet.active or g.util == "parachute" and g.chute ~= nil}
      if g.util == "jetpack" then u.fuel = math.floor((2 * g.jet.fuel + 500) / 1000) end
      return u
    end
    local P = {}
    local function call(name, delay, fn, dur)
      P[name] = function(...)
        if g.phase ~= "play" and g.phase ~= "retreat" then return nil, "phase" end
        g.nextId = g.nextId + 1
        local args = table.pack(...)
        g.pend[#g.pend + 1] = {at = g.tick + delay, id = g.nextId, fn = fn, args = args, name = name, dur = dur and dur(table.unpack(args, 1, args.n)) or 0}
        g.calls = g.calls or {}
        g.calls[#g.calls + 1] = {name = name, tick = g.tick}
        return g.nextId
      end
    end
    call("select", 3, function(n) g.util = n == "kUtilityJetpack" and "jetpack" or n == "kUtilityParachute" and "parachute" or nil g.me.weapon = n
      if g.util == "parachute" and g.jet.active then g.jet.active, g.me.physicsState, g.me.state = false, 2, "falling" end
      if g.util == "jetpack" then g.chute = nil end end)
    call("face", 2, function(a) g.me.yaw = a.yaw end)
    call("hold", 3, function(keys, ticks) for _, k in ipairs(type(keys) == "table" and keys or {keys}) do g.keys[#g.keys + 1] = {k, g.tick, g.tick + ticks} end end,
      function(keys, ticks) return ticks end)
    call("sequence", 3, function(steps) for _, s in ipairs(steps) do -- the canopy's press (2 ticks) works on its tick
        local early = 0
        g.keys[#g.keys + 1] = {s[1], g.tick + s.at - early, g.tick + s.at + s.ticks - early} end end,
      function(steps) local m = 0 for _, s in ipairs(steps) do m = math.max(m, s.at + s.ticks) end return m end)
    call("skip", 2, function() g.phase = "settle" end)
    P.ready = function() g.phase = "play" return true end
    P.available = function() return g.phase == "play" or g.phase == "retreat" end
    P.cancel = function() end
    P.signal = function() return true, "sent" end
    w.pilot = P
  end)
  g.wum, g.mock, g.ns = wum, mock, ns
  ns.THINK.start = function(o) return {o = o, t0 = g.tick * 20, frames = 1, ms = 20, plan = {kind = "skip"}, done = true} end
  ns.THINK.step = function() end
  ns.WORLD.capture = function() return nil, "test" end
  local function held(k) for _, e in ipairs(g.keys) do if e[1] == k and g.tick >= e[2] and g.tick < e[3] then return true end end end
  local function step()
    local m = g.me
    local p, v = m.pos, {x = m.vel.x / 1000, y = m.vel.y / 1000, z = m.vel.z / 1000}
    local gy = -0.00025 * 20
    if g.jet.active then
      if held("MoveLeft") then m.yaw = m.yaw + 0.0184 elseif held("MoveRight") then m.yaw = m.yaw - 0.0184 end
      local fire, fwd = held("FireUtil") and g.jet.fuel > 20, held("MoveForward")
      local ax, ay, az = 0, 0, 0
      if fire then
        g.jet.fuel = g.jet.fuel - 20
        local t = 0.008 * math.sin((1 - math.max(0, p.y + 50) / 2000) * math.pi / 2)
        if fwd then ax, ay, az = t * math.sin(0.3) * math.sin(m.yaw), t * math.cos(0.3), t * math.sin(0.3) * math.cos(m.yaw) else ay = t end
      end
      local r = (fwd and v.x * math.sin(m.yaw) + v.z * math.cos(m.yaw) > 0) and 0.999 or 0.95
      v.x, v.z = v.x * r + ax, v.z * r + az
      v.y = v.y + ay + gy
      p.x, p.y, p.z = p.x + v.x * 20, p.y + v.y * 20, p.z + v.z * 20
    elseif g.chute then
      local c = g.chute
      local tx, tz = math.sin(m.yaw) * 0.06 + (opt.wx or 0) * 70, math.cos(m.yaw) * 0.06
      local dx, dy, dz = (tx - v.x) / 2, (-0.0175 - v.y) / 2, (tz - v.z) / 2
      local n = math.sqrt(dx * dx + dy * dy + dz * dz)
      if n > 0.05 then dx, dy, dz = dx * 0.05 / n, dy * 0.05 / n, dz * 0.05 / n end
      v.x, v.y, v.z = v.x + dx, v.y + dy, v.z + dz
      p.x, p.y, p.z = p.x + v.x * 20, p.y + v.y * 20, p.z + v.z * 20
    elseif m.physicsState == 2 then
      p.x, p.y, p.z = p.x + v.x * 20, p.y + v.y * 20 + gy * 10, p.z + v.z * 20
      v.y = v.y + gy
      if held("FireUtil") and g.util == "parachute" and not g.chute and g.opening == nil then g.opening = g.tick end
      if g.opening == nil and v.y < -0.2251 and g.util == "parachute" then g.opening = g.tick end
      if g.opening then g.chute, g.openedAt = {}, g.tick m.state = "parachuting" end
    elseif m.physicsState == 0 and held("FireUtil") and g.util == "jetpack" and g.jet.fuel > 20 then
      g.jet.active, m.physicsState, m.state = true, 5, "jetpacking"
      p.y = p.y + 0.01
      return
    end
    if m.physicsState ~= 0 and p.y <= 0 and v.y < 0 then
      p.y = 0
      v = {x = 0, y = 0, z = 0}
      g.jet.active, g.chute, g.opening, m.physicsState, m.state = false, nil, nil, 0, "walking"
      g.landed = {x = p.x, z = p.z, tick = g.tick}
    end
    m.vel = {x = v.x * 1000, y = v.y * 1000, z = v.z * 1000}
    if m.physicsState == 5 and (g.chute) then m.physicsState = 2 end
  end
  function g.frame(n)
    for _ = 1, n or 1 do
      g.tick = g.tick + 1
      for i = #g.pend, 1, -1 do
        local c = g.pend[i]
        if g.tick >= c.at then
          table.remove(g.pend, i)
          c.fn(table.unpack(c.args, 1, c.args.n))
          g.ends[#g.ends + 1] = {at = g.tick + c.dur, id = c.id}
        end
      end
      for i = #g.ends, 1, -1 do
        if g.tick >= g.ends[i].at then
          mock.emit("melange.pilot", {type = "call", id = g.ends[i].id, ok = true})
          table.remove(g.ends, i)
        end
      end
      step()
      mock.emit("melange.frame", {})
    end
  end
  function g.turn(index)
    g.index, g.phase = index, "intro"
    mock.emit("melange.turn", {index = index, team = 2, worm = 8, ai = true, mine = false, pilot = true})
  end
  return g
end

do   -- a jet flight to a point 350 units off, at God (no error)
  local g = game{level = 6}
  g.mock.env.MENTAT_TEST.exec{flight = {kind = "jet", seed = 5, dist = 400, min = 300}}
  g.turn(1)
  g.frame(1500)
  check(g.json and g.json.kind == "jet", "a flight row is logged")
  check(g.json and g.json.ok == true, "the flight is made: " .. tostring(g.json and g.json.why))
  check(g.json and g.json.miss and g.json.miss < 15, "lands within 15 units: " .. tostring(g.json and g.json.miss))
  check(g.json and g.json.model and g.json.model < 12, "as the model said: " .. tostring(g.json and g.json.model))
  check(#g.mock.logsOf("error") == 0, "no error: " .. tostring(g.mock.logsOf("error")[1]))
  check(g.phase == "settle", "the turn ends")
end

do   -- the jetpack and the canopy: up, the parachute, a glide to a place
  local g = game{level = 6, wx = 4e-5}
  g.mock.env.MENTAT_TEST.exec{flight = {kind = "lift", seed = 14, dist = 600, min = 300, up = 70}}
  g.turn(1)
  g.frame(2500)
  check(g.json and g.json.kind == "lift", "a lift row is logged")
  check(g.json and g.json.ok == true, "the descent is made: " .. tostring(g.json and g.json.why))
  check(g.json and g.json.miss and g.json.miss < 60, "lands within 30 units of the aim, the aim a little short (the fake canopy has no run-on): " .. tostring(g.json and g.json.miss))
  check(g.json and g.json.fall == 0, "no damage")
  check(#g.mock.logsOf("error") == 0, "no error: " .. tostring(g.mock.logsOf("error")[1]))
end

-- a phone's order to a point the legs do not reach: by jetpack (78_phonejet.lua)
local function phoneTurn(opt, order, level, route)
  opt.persona = "companion"
  local g = game(opt)
  g.ns.WORLD.capture = function() return {}, nil end
  g.ns.THINK.start = function(o)
    if o.run == g.ns.REMOTE.route then g.routes = (g.routes or 0) + 1 return {done = true, plan = route and route(g, o) or {}} end
    return {done = true, plan = {kind = "skip", ranked = {}}, t0 = g.tick * 20, frames = 1, ms = 20}
  end
  local go = g.ns.EXEC.go
  g.ns.EXEC.go = function(T, st, untilMs)
    if st.kind ~= "walk" then return go(T, st, untilMs) end
    g.walked = (g.walked or 0) + 1
    g.me.pos = {x = st.pos.x, y = st.pos.y, z = st.pos.z}
    return true
  end
  local function call(name, p) return g.mock.env.MENTAT_TEST and g.ns.REMOTE[name](p) end
  g.turn(1)
  g.frame(60)
  order.turn = g.ns.REMOTE.state().turn
  local r = call("order", order)
  check(r and r.ok, "phone order: " .. tostring(r and r.code))
  call("answer", {turn = order.turn, level = level or 6})
  g.frame(1400)
  check(#g.mock.logsOf("error") == 0, "no error: " .. tostring(g.mock.logsOf("error")[1]))
  return g, g.ns.REMOTE.state().result or {}
end
local function strait(x, z) return z > 60 and z < 250 end            -- water between the worm and the far shore

for level = 1, 6 do
  local g, r = phoneTurn({sea = strait}, {stops = {{0, 0, 400}}, fire = false}, level)
  check(g.landed and math.abs(g.me.pos.z - 400) <= 30 and math.abs(g.me.pos.x) <= 30, "level " .. level .. " flies over: z " .. g.me.pos.z)
  check(r.arrived and r.stops and r.stops[1] and r.reason == "ok", "level " .. level .. " says it arrived: " .. tostring(r.reason))
  check(g.me.weapon == "kWeaponBazooka", "the jetpack is put away: " .. tostring(g.me.weapon))
end
do   -- the legs get there: no flight
  local g, r = phoneTurn({}, {stops = {{0, 0, 200}}, fire = false}, 6, function(g, o)
    return {{id = "n1", kind = "walk", pos = {x = 0, y = 0, z = 200}, dist = 200, ms = 4000}} end)
  check(g.walked == 1 and not g.landed and r.arrived, "walks where it can")
end
do   -- too far from here, near enough from as far as the legs go: walks, then flies
  local g, r = phoneTurn({sea = function(x, z) return z > 160 and z < 500 end}, {stops = {{0, 0, 880}}, fire = false}, 6, function(g, o)
    if g.me.pos.z > 150 then return {} end
    return {{id = "n1", kind = "walk", pos = {x = 0, y = 0, z = 155}, dist = 155, ms = 3000}} end)
  check(g.walked == 1 and g.landed and r.arrived, "walks to the shore, then flies: z " .. g.me.pos.z .. " " .. tostring(r.reason))
end
for what, o in pairs{
  ["no jetpack"] = {sea = strait, ammo = {}},
  ["a mine there"] = {sea = strait, mines = {{pos = {x = 10, y = 0, z = 400}}}},
  ["the sea there"] = {sea = function(x, z) return z > 60 end},
  ["a narrow spit"] = {sea = function(x, z) return z > 60 and (z < 390 or z > 410) end}} do
  local g, r = phoneTurn(o, {stops = {{0, 0, 400}}, fire = false}, 6)
  check(not g.landed and g.jet.fuel == 7500 and g.me.pos.z == 0 and r.reason == "unreachable", what .. ": stays on the ground, " .. tostring(r.reason))
end

H.finish("flight exec")
