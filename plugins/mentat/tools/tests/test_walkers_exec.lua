-- The walkers' executor against a small fake game: one frame is one tick; the payload moves by a rule of the test.
local H = require("harness")
local check = H.check

local WEAPONS = {
  kWeaponSheep = {BasePower = 0.1, WormDamageMagnitude = 75, WormDamageRadius = 116.8, ImpulseMagnitude = 0.32, ImpulseRadius = 130,
    LifeTime = 30000, DetonatesOnFirePress = true},
  kWeaponSuperSheep = {BasePower = 0.1, WormDamageMagnitude = 75, WormDamageRadius = 111, ImpulseMagnitude = 0.32, ImpulseRadius = 140,
    LifeTime = 25000, DetonatesOnLandImpact = true, FlyingSpeed = 0.2},
  kWeaponOldWoman = {BasePower = 0.03, WormDamageMagnitude = 75, WormDamageRadius = 108, ImpulseMagnitude = 0.31, ImpulseRadius = 110,
    LifeTime = 30000, DetonatesOnFirePress = true},
}

-- a fake game; opt.move(g, e) moves the payload each tick
local function game(opt)
  local g = {tick = 100, calls = {}, pend = {}, nextId = 0, phase = "intro", ents = {}, held = {}}
  local wum, mock, ns = H.load(function(w, m)
    m.weapons = WEAPONS
    m.testing = true
    m.registry.mods = {}
    m.notes.mentat = {["team.2"] = {persona = "neutral", level = opt.level or 6, seed = 77}}
    g.me = {slot = 8, team = 2, name = "Oskel", alive = true, health = 100, pos = {x = 0, y = 0, z = 0}, vel = {x = 0, y = 0, z = 0}, yaw = 0, aim = 0,
      physicsState = 0}
    g.foe = {slot = 0, team = 0, alive = true, health = 100, pos = {x = 400, y = 0, z = 0}, vel = {x = 0, y = 0, z = 0}, yaw = 0}
    m.worms = {g.me, g.foe}
    w.json = {encode = function(t) g.json = t return "json" end}
    w.game.tick = function() return g.tick end
    w.game.turn = function() return {index = g.index, team = 2, worm = 8, phase = g.phase, ai = true} end
    w.game.match = function() return {turnMs = 30000, turnMsLeft = 25000} end
    w.game.entities = function(kinds)
      local out = {}
      for _, e in ipairs(g.ents) do
        out[#out + 1] = {kind = e.kind, handle = e.handle, label = e.label, pos = {x = e.pos.x, y = e.pos.y, z = e.pos.z},
          vel = {x = e.vel.x, y = e.vel.y, z = e.vel.z}}
      end
      return out
    end
    w.game.landRay = function() return nil end
    w.game.sweep = function() return nil end
    w.game.var = function() return nil end
    w.game.teams = function() return {{slot = 0, alliance = 0}, {slot = 2, alliance = 1}} end
    local P = {}
    local function call(name, fn)
      P[name] = function(...)
        g.calls[#g.calls + 1] = {name, ..., tick = g.tick}
        if g.phase ~= "play" and g.phase ~= "retreat" then return nil, "phase" end
        g.nextId = g.nextId + 1
        local n = name == "hold" and select(2, ...) or 0
        g.pend[#g.pend + 1] = {at = g.tick + 2 + n, id = g.nextId, fn = fn, args = {...}}
        return g.nextId
      end
    end
    call("select", function() g.me.weapon = "x" end)
    call("face", function(a) g.me.yaw = a.yaw end)
    call("hold", function(keys, ticks) g.held[#g.held + 1] = {keys = keys, ticks = ticks} if opt.hold then opt.hold(g, keys, ticks) end end)
    call("fire", function() g.phase = "retreat" if opt.launch then opt.launch(g) end end)
    call("detonate", function() g.detonated = (g.detonated or 0) + 1 if opt.detonate then opt.detonate(g) end end)
    call("skip", function() g.phase = "settle" end)
    P.ready = function() g.phase = "play" return true end
    P.available = function() return g.phase == "play" or g.phase == "retreat" end
    P.cancel = function() end
    P.signal = function() return true, "sent" end
    w.pilot = P
  end)
  g.wum, g.mock, g.ns = wum, mock, ns
  g.plan = nil
  ns.THINK.start = function(o)
    local job = {o = o, t0 = g.tick * 20, frames = 3, ms = 60, plan = g.plan, due = g.tick + 3}
    g.job = job
    return job
  end
  ns.THINK.step = function() end
  function g.frame(n)
    for _ = 1, n or 1 do
      g.tick = g.tick + 1
      if g.job and g.tick >= g.job.due then g.job.done = true end
      for _, e in ipairs(g.ents) do if opt.move then opt.move(g, e) end end
      for i = #g.pend, 1, -1 do
        local c = g.pend[i]
        if g.tick >= c.at then
          table.remove(g.pend, i)
          c.fn(table.unpack(c.args))
          mock.emit("melange.pilot", {type = "call", id = c.id, ok = true})
        end
      end
      mock.emit("melange.frame", {})
    end
  end
  function g.turn(index)
    g.index, g.phase = index, "intro"
    mock.emit("melange.turn", {index = index, team = 2, worm = 8, ai = true, mine = false, pilot = true})
  end
  function g.logged(text)
    for _, l in ipairs(mock.logsOf("info")) do if l:find(text, 1, true) then return l end end
  end
  return g
end

local function plan(item, more)
  local p = {kind = "attack", item = item, key = item, family = "walker/flyer", stance = {id = "here", kind = "here"},
    target = {id = "w0", slot = 0, pos = {x = 400, y = 0, z = 0}}, option = {yaw = math.pi / 2, dyaw = 0, prob = 0.8, pos = {x = 400, y = 0, z = 0}},
    score = 30, rows = {}, ranked = {}, why = "best"}
  for k, v in pairs(more or {}) do p[k] = v end
  return p
end

-- a Sheep that walks to the target: set off inside its radius, once
do
  local g
  g = game{level = 6,
    launch = function(g) g.ents[1] = {kind = "walker", handle = 7, label = "Sheep", pos = {x = 5, y = 0, z = 0}, vel = {x = 70, y = 0, z = 0}} end,
    move = function(g, e) e.pos.x = e.pos.x + 70 * 0.02 end,
    detonate = function(g) g.ents = {} end}
  g.plan = plan("kWeaponSheep")
  g.turn(3)
  g.frame(900)
  check(g.detonated == 1, "the sheep is set off once: " .. tostring(g.detonated))
  local w = g.logged("walker: ")
  check(w ~= nil, "and the walk is logged")
  check(g.json and g.json.how == "detonated" and g.json.press == "inside", "inside the radius: " .. tostring(g.json and g.json.press))
  check(g.json and g.json.dist and g.json.dist < 116.8, "within its radius of the target: " .. tostring(g.json and g.json.dist))
  check(#g.mock.logsOf("error") == 0, "no error: " .. tostring(g.mock.logsOf("error")[1]))
end

-- an Old Woman that must turn: steered with MoveLeft/MoveRight, then set off
do
  local g
  g = game{level = 6,
    launch = function(g) g.ents[1] = {kind = "walker", handle = 9, label = "OldWoman", pos = {x = 0, y = 0, z = 8}, vel = {x = 0, y = 0, z = 30}, yaw = 0} end,
    hold = function(g, keys, ticks)
      local e = g.ents[1]
      if not e then return end
      for _, k in ipairs(keys) do
        e.yaw = (e.yaw or 0) + (k == "MoveLeft" and 1 or -1) * 0.0175 * ticks
      end
      e.vel = {x = 30 * math.sin(e.yaw), y = 0, z = 30 * math.cos(e.yaw)}
    end,
    move = function(g, e) e.pos.x, e.pos.z = e.pos.x + e.vel.x * 0.02, e.pos.z + e.vel.z * 0.02 end,
    detonate = function(g) g.ents = {} end}
  g.plan = plan("kWeaponOldWoman")
  g.turn(4)
  g.frame(2500)
  local names = {}
  for _, h in ipairs(g.held) do names[h.keys[1]] = true end
  check(names.MoveLeft and not names.MoveRight, "it turns toward the target (Left raises the yaw: heading 0 to a target at +x)")
  check(g.detonated == 1 and g.json and g.json.how == "detonated", "and is set off: " .. tostring(g.detonated))
  check(g.json and g.json.dist and g.json.dist < 108, "near the target: " .. tostring(g.json and g.json.dist))
  check(#g.mock.logsOf("error") == 0, "no error: " .. tostring(g.mock.logsOf("error")[1]))
end

-- a Super Sheep: takes off with the second press, is steered by Fly keys, flies to the target
do
  local g
  g = game{level = 6,
    launch = function(g) g.ents[1] = {kind = "walker", handle = 3, label = "SuperSheep", pos = {x = 5, y = 15, z = 0}, vel = {x = 70, y = 0, z = 0}} end,
    detonate = function(g)
      if g.ents[1] and g.ents[1].kind == "walker" then
        g.ents[1] = {kind = "flyer", handle = 4, label = "SuperSheep", pos = g.ents[1].pos, vel = {x = 141, y = 141, z = 0}}
      else
        g.ents = {}
      end
    end,
    move = function(g, e)
      if e.kind ~= "flyer" then return end
      local f = g.fly or {}
      e.pos.x, e.pos.y, e.pos.z = e.pos.x + e.vel.x * 0.02, e.pos.y + e.vel.y * 0.02, e.pos.z + e.vel.z * 0.02
      if e.pos.y <= 0 then g.ents = {} g.exploded = {x = e.pos.x, z = e.pos.z} end
    end,
    hold = function(g, keys, ticks)
      local e = g.ents[1]
      if not e or e.kind ~= "flyer" then return end
      local sp = math.sqrt(e.vel.x ^ 2 + e.vel.y ^ 2 + e.vel.z ^ 2)
      local psi, th = math.atan(e.vel.x, e.vel.z), math.asin(e.vel.y / sp)
      for _, k in ipairs(keys) do
        if k == "FlyLeft" then psi = psi + 0.014 * ticks elseif k == "FlyRight" then psi = psi - 0.014 * ticks
        elseif k == "FlyClimb" then th = th + 0.024 * ticks elseif k == "FlyDive" then th = th - 0.024 * ticks end
      end
      e.vel = {x = sp * math.cos(th) * math.sin(psi), y = sp * math.sin(th), z = sp * math.cos(th) * math.cos(psi)}
    end}
  g.plan = plan("kWeaponSuperSheep", {target = {id = "w0", slot = 0, pos = {x = 400, y = 0, z = 0}}})
  g.turn(5)
  g.frame(3000)
  check(g.detonated and g.detonated >= 1, "the second press takes off: " .. tostring(g.detonated))
  check(g.json and g.json.dist and g.json.dist < 111, "it comes down at the target: " .. tostring(g.json and g.json.dist) .. " " .. tostring(g.json and g.json.how))
  check(#g.mock.logsOf("error") == 0, "no error: " .. tostring(g.mock.logsOf("error")[1]))
end

H.finish("walkers exec")
