-- mod/sim/main.lua in a fake match: Lua 5.0 (the match VM's kind), and 5.4 with what 5.0 had put back.
local fails = 0
local function check(ok, what)
  if not ok then
    fails = fails + 1
    print("FAIL: " .. what)
  end
end
local getn = table.getn or function(t) return rawlen(t) end
local mod = math.mod or math.fmod

local function run(env)
  if setfenv then
    local f = assert(loadfile("mod/sim/main.lua"))
    setfenv(f, env)
    f()
  else
    assert(loadfile("mod/sim/main.lua", "t", env))()
  end
end

-- A match of 4 teams of 2 worms: slot k * 2 + i. cpus: team -> persona.
local function match(cpus, seed)
  local m = {tick = 0, data = {CurrentTeamIndex = 0, ActiveWormIndex = 0}, worms = {}, log = {}, notes = {}, draws = 0, ons = 0, timers = {}, subs = {},
    weapons = {}}
  for s = 0, 7 do m.worms[s] = {hp = 100, state = 0, x = s * 100, team = math.floor(s / 2)} end
  local rnd = seed or 1
  local function handle(slot)
    local w = m.worms[slot]
    if not w then return nil, "no worm" end
    return {alive = function() return w.hp > 0 and w.state < 7 end, health = function() return w.hp end, state = function() return w.state end,
      team = function() return w.team, 0 end, pos = function() return w.x, 0, 0 end}
  end
  local function log(s) table.insert(m.log, s) end
  local sim = {storage = {}, tick = function() return m.tick end, worm = handle, getData = function(id) return m.data[id] end,
    note = function(k, v) table.insert(m.notes, {k, v}) m.notes[k] = v return true end,
    random = function(n)
      m.draws = m.draws + 1
      rnd = mod(rnd * 137 + 59, 4093)
      return mod(rnd, n) + 1
    end,
    worms = function() return {0, 1, 2, 3, 4, 5, 6, 7}, 8 end,
    after = function(t, f) table.insert(m.timers, {at = m.tick + t, f = f}) m.ons = m.ons + 1 end,
    every = function(t, f) table.insert(m.timers, {at = m.tick + t, f = f, every = t}) m.ons = m.ons + 1 end,
    weapons = {on = function(e, n, f) m.fire = f m.ons = m.ons + 1 end},
    cpu = function(k)
      if not cpus then return nil, "no roster" end
      if k > 3 then return nil, "no team" end
      local p = cpus[k]
      local seat = p == "seat"      -- a person's seat the computer plays: no persona, no seed
      return {isRoster = function() return p ~= nil and not seat end, taken = function() return seat end,
        persona = function() return p ~= nil and not seat and p or "" end, level = function() return 3 end,
        seed = function() return seat and 0 or 7 end}
    end}
  local env = {wum = {sim = sim, log = {info = log, warn = log}, mod = {id = "mentat"},
      events = {on = function(n, f) m.subs[n] = f m.ons = m.ons + 1 return 1 end}},
    math = {mod = mod, floor = math.floor, max = math.max, min = math.min}, string = string, pcall = pcall, pairs = pairs, ipairs = ipairs,
    tostring = tostring, tonumber = tonumber, type = type,
    table = {insert = table.insert, sort = table.sort, getn = getn, concat = table.concat}}
  m.env = env
  run(env)
  function m.go(ticks)
    for _ = 1, ticks do
      m.tick = m.tick + 1
      local n = getn(m.timers)
      for i = 1, n do
        local t = m.timers[i]
        if t.at == m.tick then
          if t.every then t.at = m.tick + t.every end
          t.f()
        end
      end
    end
  end
  function m.turn(team, worm)
    m.data.CurrentTeamIndex, m.data.ActiveWormIndex = team, worm
    m.subs["sim.turnStarted"]()
  end
  function m.said()
    local out = {}
    for i = 1, getn(m.notes) do
      if m.notes[i][1] == "say" then table.insert(out, m.notes[i][2]) end
    end
    return out
  end
  return m
end

-- no roster: nothing at all
do
  local m = match(nil)
  check(m.ons == 0 and m.draws == 0 and getn(m.log) == 0 and getn(m.notes) == 0 and next(m.env.wum.sim.storage) == nil,
    "without a roster the sim does nothing")
end

-- a whole match, twice
local function script(seed)
  local m = match({[1] = "reaver", [2] = "smuggler", [3] = "navigator"}, seed)
  for t = 0, 23 do
    local team = mod(t, 4)
    m.go(60)
    m.turn(team, team * 2)
    m.go(300)
    local v = mod(t * 3 + 1, 8)
    local w = m.worms[v]
    if w.team ~= team and w.hp > 0 then
      w.hp = math.max(0, w.hp - 15 - mod(t, 3) * 20)
      if w.hp == 0 and mod(t, 2) == 0 then w.state = 8 end
    end
    m.go(500)
  end
  return m
end
do
  local a, b, c = script(1), script(1), script(2)
  local la, lb, lc = table.concat(a.log, "\n"), table.concat(b.log, "\n"), table.concat(c.log, "\n")
  check(la == lb and a.draws == b.draws, "the same match gives the same moods and lines")
  check(la ~= lc, "another seed gives others")
  local s = a.said()
  check(getn(s) >= 8, "they talk: " .. getn(s))
  local last, per = -10000, {}
  for i = 1, getn(s) do
    check(s[i].n == i, "numbered from 1")
    check(s[i].team >= 1 and a.worms[s[i].worm].team == s[i].team, "a computer's own worm talks")
    check(s[i].line >= 1 and s[i].line <= 8, "a line of the 8")
  end
  local ticks = {}
  for i = 1, getn(a.log) do
    local _, _, team, tick = string.find(a.log[i], "^mentat: say .*team=(%d+) .*tick=(%d+)$")
    if tick then
      tick = tonumber(tick)
      check(tick - last >= 200 and tick - (per[team] or -10000) >= 400, "rate limits")
      last, per[team] = tick, tick
      table.insert(ticks, tick)
    end
  end
  check(getn(ticks) == getn(s), "every taunt is logged")
end

-- what makes whom say what. Tries seeds, as a taunt is a chance.
local function until_(cpus, want, fn)
  for seed = 1, 40 do
    local m = match(cpus, seed)
    m.go(30)
    fn(m)
    local s = m.said()
    for i = 1, getn(s) do
      if s[i].event == want then return s[i], m end
    end
  end
  check(false, "nobody ever said " .. want)
  return {}, match(cpus)
end
local function hurt(slot, hp, state)
  return function(m)
    m.turn(0, 0)
    m.go(200)
    m.worms[slot].hp = hp
    m.worms[slot].state = state or 0
    m.go(50)
  end
end
do
  local R0, R1 = {[0] = "reaver"}, {[1] = "reaver"}
  local s = until_(R0, "turn", function(m) m.turn(0, 1) m.go(150) end)
  check(s.worm == 1 and s.about == -1, "turn: the active worm")
  s = until_(R0, "kill", hurt(2, 0, 7))
  check(s.worm == 0 and s.about == 1, "kill")
  s = until_(R0, "drown", hurt(2, 100, 8))
  check(s.worm == 0 and s.about == 1, "drown")
  s = until_(R0, "big", hurt(2, 50))
  check(s.about == 1, "big")
  s = until_(R1, "hit", hurt(3, 80))
  check(s.worm == 3 and s.about == 0, "hit: the victim")
  s = until_(R1, "ally", hurt(3, 0, 7))
  check(s.worm == 2, "ally: one that is left")
  s = until_(R1, "miss", function(m) m.turn(0, 0) m.worms[2].x = 250 m.turn(1, 2) end)
  check(s.worm == 2 and s.about == 0, "miss")
  s = until_(R0, "plugin", function(m) m.turn(0, 0) m.fire() end)
  check(s.worm == 0, "plugin")
  s = until_(R0, "exec", function(m) m.turn(0, 0) m.subs["Kindjal.Spade"]("x", "x,1,5,10,20") end)
  check(s.worm == 1 and s.about == 2, "exec")
  s = until_(R1, "cursed", function(m) m.turn(0, 0) m.subs["Sandtide.Curse"]("c", "3,2|300|9|60,175,50|ok|1|1") end)
  check(s.worm == 3, "cursed")
end

-- quiet: the test persona, a human's team, poison, sudden death, the same curse again
do
  local function silent(cpus, what, fn)
    for seed = 1, 20 do
      local m = match(cpus, seed)
      m.go(30)
      fn(m)
      check(getn(m.said()) == 0, what)
    end
  end
  silent({[0] = "neutral"}, "neutral never talks", hurt(2, 0, 7))
  silent({[3] = "reaver"}, "a human's kill is no taunt of anyone's", hurt(2, 0, 7))
  silent({[1] = "reaver"}, "poison", hurt(3, 95))
  silent({[1] = "reaver"}, "sudden death", function(m) m.turn(0, 0) m.go(50) for s = 0, 7 do m.worms[s].hp = 1 end m.go(50) end)
  local m = match({[1] = "reaver"}, 3)
  m.turn(0, 0)
  for i = 1, 60 do
    m.subs["Sandtide.Curse"]("c", "3|300|9|60,175,50|ok|1|1")
    m.go(500)
  end
  check(getn(m.said()) <= 1, "a curse counts once")
end

-- moods
do
  local m = match({[1] = "reaver"}, 1)
  m.go(30)
  m.turn(1, 2)
  local a = m.notes["mood.1"]
  check(a.target == -1 and a.fear == 0 and a.rage == 0 and a.pride == 0, "calm at first")
  check(m.notes["team.1"].persona == "reaver" and m.notes["team.1"].seed == 7 and m.notes["team.0"] == nil, "who it plays for")
  m.turn(2, 4)
  m.worms[2].hp, m.worms[2].state = 0, 7
  m.worms[3].hp = 60
  m.go(50)
  m.turn(3, 6)
  a = m.notes["mood.1"]
  check(a.target == 2 and a.fear == 50 and a.rage == 40 and a.pride == 0, "hurt: " .. a.target .. " " .. a.fear .. " " .. a.rage)
  m.worms[4].hp, m.worms[5].hp = 0, 0
  m.turn(1, 3)
  check(m.notes["mood.1"].target == -1, "no grudge against the dead")
  for s = 0, 7 do
    if s ~= 3 then m.worms[s].hp = 10 end
  end
  m.turn(0, 0)
  a = m.notes["mood.1"]
  check(a.rage == 20 and a.pride > 0, "anger fades, and it is ahead")
end

-- a person's seat the computer plays: noted as taken, and cleared when it is given back
do
  local cpus = {[1] = "reaver", [2] = "seat"}
  local m = match(cpus, 1)
  m.go(30)
  m.turn(1, 2)
  local t = m.notes["team.2"]
  check(t and t.taken == true and t.persona == "" and t.seed == 0 and t.level == 3, "a seat: taken, no persona, no seed")
  check(m.notes["team.1"].taken == false and m.notes["mood.2"], "a roster team is not taken; the seat has a mood")
  cpus[2] = nil
  m.turn(2, 4)
  check(m.notes["team.2"] == nil and m.notes["mood.2"] == nil and m.notes["team.1"], "given back: its notes are cleared, the other's stay")
  local n = getn(m.notes)
  m.turn(3, 6)
  check(m.notes["team.2"] == nil, "and it stays so")
end

if fails > 0 then error(fails .. " checks failed") end
print("sim talk: all checks passed")
