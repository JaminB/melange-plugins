local H = require("harness")

local drawn, texts, draws
local function load(setup)
  return H.load(function(w, m)
    drawn, texts, draws = nil, {}, {}
    w.draw = {on = function(stage, fn) if stage == "hud" then draws[#draws + 1] = fn drawn = function() for _, f in ipairs(draws) do pcall(f) end end end end, textSize = function(s, n) return #s * n / 2, n end,
      hudTris = function(v) H.check(#v % 9 == 0, "whole triangles") end,
      hudText = function(x, y, s) texts[#texts + 1] = s end}
    w.render = {windowSize = function() return 1280, 720 end, worldToScreen = function(p) if p[1] >= 0 then return p[1], 300, 1 end end}
    w.game.teams = function() return m.teams or {} end
    m.notes.mentat = {["team.2"] = {persona = "fremen", level = 3, seed = 7}}
    m.worms = {{slot = 8, team = 2, name = "Oskel", pos = {x = 640, y = 0, z = 0}, voice = "vothief"}}
    if setup then setup(w, m) end
  end)
end

-- every persona has 8 different lines for every event, short enough for a bubble
do
  local _, mock, ns = load()
  local T = ns.TALK
  H.check(#mock.logsOf("error") == 0, "taunts.lua loads")
  local all, n = {}, 0
  for id in pairs(ns.PERSONAS.data) do
    for _, e in ipairs(T.EVENTS) do
      local list = T.lines[id][e]
      H.check(#list == T.LINES, id .. "." .. e .. ": " .. #list)
      for _, l in ipairs(list) do
        n = n + 1
        H.check(#l <= 60 and not l:find("[^\32-\126]") and not l:find("^%s") and not l:find("%s$"), "the line: " .. l)
        H.check(not all[l], "twice: " .. l)
        all[l] = true
        H.check(#T.wrap(l) <= 4 and table.concat(T.wrap(l), " ") == l, "wrapped: " .. l)
      end
    end
  end
  H.check(n == 640, n .. " lines")
  H.check(#T.load{fremen = {turn = "one", shout = "x"}} > 70, "missing and unknown are reported")

  -- the sim speaks of the same
  local f = io.open("mod/sim/main.lua")
  local sim = f:read("a")
  f:close()
  H.check(sim:find("local LINES = " .. T.LINES .. " ", 1, true), "the sim's line count")
  for _, e in ipairs(T.EVENTS) do H.check(sim:find("\n    " .. e .. " +=  *{ rank"), "the sim's event " .. e) end
  for id in pairs(ns.PERSONAS.data) do H.check(sim:find(id .. " = %d") or sim:find('["' .. id .. '"] = ', 1, true), "the sim's persona " .. id) end
end

-- a bubble is shown once
local function say(n, about, team) return {mod = "mentat", key = "say", value = {n = n, team = team or 2, worm = 8, event = "kill", line = 3, about = about or -1}} end
local function count(mock, what)
  local c = 0
  for _, l in ipairs(mock.logsOf("info")) do if l:find(what, 1, true) then c = c + 1 end end
  return c
end
do
  local _, mock, ns = load()
  drawn()
  mock.emit("melange.note", say(1))
  mock.emit("melange.note", say(1))
  mock.emit("melange.note", {mod = "kindjal", key = "say", value = {}})
  H.check(#ns.TALK.bubbles() == 1 and ns.TALK.bubbles()[1].text == "He walked too loudly.", "one bubble")
  drawn()
  drawn()
  H.check(count(mock, "bubble drawn n=1") == 1 and table.concat(texts, " ", 1, #texts // 2) == "He walked too loudly.", "drawn")
  mock.worms[1].pos.x = -5      -- behind the camera
  texts = {}
  drawn()
  H.check(texts[1] == "Oskel:", "out of sight: with its name")
  mock.worms = {}
  drawn()
  mock.emit("melange.note", say(2))
  H.check(#ns.TALK.bubbles() == 1, "a worm has one bubble")
  mock.emit("melange.match.end", {})
  mock.emit("melange.note", say(1))
  H.check(#ns.TALK.bubbles() == 1, "the next match counts from 1 again")
  ns.TALK.bubbles()[1].t0 = os.clock() - 60
  drawn()
  H.check(#ns.TALK.bubbles() == 0 and #mock.faults == 0 and #mock.logsOf("error") == 0, "and it goes away")
end

-- not at an ally; not for a team that is not the computer's
do
  local _, mock, ns = load(function(_, m) m.teams = {{slot = 0, alliance = 1}, {slot = 1, alliance = 0}, {slot = 2, alliance = 1}} end)
  mock.emit("melange.note", say(1, 0))
  mock.emit("melange.note", say(2, -1, 3))
  H.check(#ns.TALK.bubbles() == 0, "quiet")
  mock.emit("melange.note", say(3, 1))
  H.check(#ns.TALK.bubbles() == 1, "at an enemy")
end

-- the voices
do
  local _, mock = load()
  mock.advance(3)
  mock.emit("melange.note", {mod = "mentat", key = "team.2", value = {}})
  mock.advance(3)
  H.check(count(mock, "voice: team 2 persona fremen speaks with vothief (its own: vothief)") == 1 and count(mock, "voice: 1 speech banks") == 1, "voices")
end

-- a team's and a worm's own style
do
  local _, mock, ns = load()
  local P, AXES = ns.PERSONAS, ns.PERSONAS.AXES
  local function same(a, b)
    for _, k in ipairs(AXES) do if a[k] ~= b[k] then return false end end
    return true
  end
  local base = P.style("fremen")
  H.check(same(P.vector("fremen", 5, 1), P.vector("fremen", 5, 1)), "the same seed, the same style")
  H.check(not same(P.vector("fremen", 5, 1), P.vector("fremen", 6, 1)) and not same(P.vector("fremen", 5, 1), P.vector("fremen", 5, 2)), "others differ")
  H.check(P.vector("neutral", 5, 1) == nil and P.vector("random", 5, 1) == nil, "none for neutral")
  -- the spread, over the axis that is far from the ends
  local n, sum, sq, wsum = 2000, 0, 0, 0
  for i = 1, n do
    local d = P.vector("fremen", i, 1).melee - base.melee
    sum, sq = sum + d, sq + d * d
    wsum = wsum + (P.vector("fremen", 9, i).melee - P.vector("fremen", 9, 1).melee)
    for _, k in ipairs(AXES) do
      local v = P.vector("reaver", i, 1)[k]
      H.check(v >= 0 and v <= 1, "0 to 1")
    end
  end
  H.check(math.abs(sum / n) < 0.01 and math.abs(math.sqrt(sq / n) - 0.0854) < 0.006, "N(0, 0.08) and the worm's own: " .. math.sqrt(sq / n))
  local calm, upset = P.vector("tactician", 5, 1), P.vector("tactician", 5, 1, {target = 0, fear = 100, rage = 100, pride = 100})
  H.check(upset.caution >= calm.caution and upset.aggression > calm.aggression and upset.showmanship > calm.showmanship and upset.melee == calm.melee, "a mood")
  mock.notes.mentat["mood.2"] = {target = 0, fear = 0, rage = 0, pride = 0}
  local p = P.player(2, 8)
  H.check(p.level == 3 and p.persona == "fremen" and p.mood.target == 0 and same(p.style, P.vector("fremen", 7, 8)), "what the planner gets")
  mock.notes.mentat["mood.2"].target = -1
  H.check(P.player(2, 8).mood == nil and P.player(0, 0) == nil, "no grudge; not a computer's team")
  H.check(P.likes("fremen", {name = "kWeaponPoisonArrow"}) and P.likes("navigator", {family = "homing"}) and not P.likes("reaver", {family = "homing"})
    and P.likes("swordmaster", {hint = {once = {effect = "kill"}}}) and not P.likes(nil, {}), "favourites")
end

H.finish("talk")
