-- HOUSE (src/89_fn_house.lua): one ticker per team from wum.game.teams and worms at melange.turn: price = total
-- health, change since the turn started, a sparkline per turn, volume = damage dealt last turn, the label, the alert on a
-- drop above 50, and the not-in-a-match state.
local T = require("t")
local check = T.check
local HOTKEY = "Ctrl+Shift+T"

local function boot()
  local wum, mock, ns, env = T.boot({config = {debug = true}})
  mock.frontendCursor, mock.strictPointer, mock.cursorPos = true, true, {5, 5}
  mock.frame()
  return wum, mock, ns, env
end

local function texts(mock)
  local out = {}
  for _, c in ipairs(mock.drawOf("hudText")) do out[#out + 1] = tostring(c.args[3]) end
  return table.concat(out, "\n")
end

local function worm(slot, team, hp) return {slot = slot, team = team, name = "w" .. slot, health = hp, alive = hp > 0} end

local function teamHealth(wum, team)
  local sum = 0
  for _, w in ipairs(wum.game.worms()) do
    if w.team == team and w.alive then sum = sum + w.health end
  end
  return sum
end

local function setup(mock)
  mock.setScene("match")
  mock.teams = {{slot = 0, name = "Atreides"}, {slot = 1, name = "Harkonnen", ai = true}}
  mock.worms = {worm(0, 0, 100), worm(1, 0, 100), worm(2, 1, 100), worm(3, 1, 100)}
end

---------------------------------------------------------------- not in a match
do
  local wum, mock, ns, env = boot()
  mock.hotkey(HOTKEY); mock.frame()
  env.CHOAM.exec("HOUSE", 1)
  mock.frames(3)
  local txt = texts(mock)
  check(txt:find("HOUSE shows a match", 1, true), "outside a match it says so")
  check(not txt:find("ATRE", 1, true), "no teams outside a match")
end

---------------------------------------------------------------- the board in a match
do
  local wum, mock, ns, env = boot()
  local HOUSE = ns.FN.house
  setup(mock)
  mock.setTurn({index = 1, team = 1, worm = 2, mine = false, ai = true})
  mock.frame()
  mock.hotkey(HOTKEY); mock.frame()
  env.CHOAM.exec("HOUSE", 1)
  mock.frames(3, 0.3)
  local txt = texts(mock)
  check(txt:find("ATRE", 1, true) and txt:find("HARK", 1, true), "both teams are tickers: first 4 letters")
  check(txt:find("200", 1, true), "price is total health (200)")
  check(txt:find("GAME BOARD, NOT MARKET DATA", 1, true), "labelled as a game board")
  check(ns.SHELL.panel(1).status.note:find("not market data"), "the status line says it too")
  local a, h = HOUSE.model.houses[0], HOUSE.model.houses[1]
  check(a and h and a.sym == "ATRE" and h.sym == "HARK", "symbols")
  check(a.start == 200 and a.last == 200, "baseline at the turn start")

  -- a hit during Harkonnen's turn: Atreides's price drops by exactly the health lost per wum.game.worms
  local before = teamHealth(wum, 0)
  mock.worms[1].health = 62
  local after = teamHealth(wum, 0)
  mock.frames(2, 0.3)
  check(before - after == 38 and HOUSE.model.houses[0].last == after,
    "price drops by exactly the health lost: " .. HOUSE.model.houses[0].last)
  check(texts(mock):find("%-38"), "the change is -38")
  check(HOUSE.model.houses[0].flashAt == nil, "38 is not above 50: no flash")
  mock.worms[2].health = 48
  mock.frames(2, 0.3)
  check(HOUSE.model.houses[0].flashAt ~= nil, "a drop above 50 flashes")
  check(HOUSE.model.houses[1].flashAt == nil, "the other House does not")

  -- the next turn: the baseline moves, the sparkline grows, volume = damage Harkonnen dealt
  mock.setTurn({index = 2, team = 0, worm = 0, mine = false})
  mock.frames(2, 0.3)
  check(HOUSE.model.houses[0].start == 110 and #HOUSE.model.houses[0].spark == 2, "new baseline and a second point")
  check(HOUSE.model.houses[1].volume == 90, "volume is the damage dealt last turn: " .. HOUSE.model.houses[1].volume)
  check(HOUSE.model.houses[0].volume == 0, "the other House dealt nothing")
  mock.emit("melange.match.start", {})
  mock.frame()
  check(next(HOUSE.model.houses) == nil, "a new match starts a new board")
end

---------------------------------------------------------------- a drop nobody saw is flagged at the next turn
do
  local wum, mock, ns, env = boot()
  local HOUSE = ns.FN.house
  setup(mock)
  mock.setTurn({index = 1, team = 0, worm = 0, mine = true})
  mock.frame()
  HOUSE.sample(true)
  mock.worms[1].health = 20    -- 80 lost with no sample in between (the terminal is collapsed on my turn)
  mock.setTurn({index = 2, team = 1, worm = 2, mine = false})
  mock.frames(2, 0.3)
  check(HOUSE.model.houses[0].flashAt ~= nil, "the unseen drop above 50 flashes at the next turn")
  check(HOUSE.model.houses[1].flashAt == nil, "the other House does not")
end

---------------------------------------------------------------- unique symbols, dead worms
do
  local wum, mock, ns = boot()
  local HOUSE = ns.FN.house
  mock.setScene("match")
  mock.teams = {{slot = 0, name = "Red Team"}, {slot = 1, name = "Red Rum"}, {slot = 2, name = ""}}
  mock.worms = {worm(0, 0, 100), worm(1, 1, 50), worm(2, 2, 25)}
  mock.setTurn({index = 1, team = 0, worm = 0, mine = false})
  mock.frame()
  HOUSE.sample(true)
  local m = HOUSE.model
  check(m.houses[0].sym == "REDT" and m.houses[1].sym == "REDR" and m.houses[2].sym == "T2", "symbols are unique")
  mock.worms[3].health, mock.worms[3].alive = 0, false
  HOUSE.sample(true)
  check(m.houses[2].last == 0, "a dead worm adds nothing")
  -- teams whose first 4 letters collide get initial + last word
  local syms = HOUSE.symbols({[0] = {name = "Team Red"}, [1] = {name = "Team Blue"}, [2] = {name = "Alpha"},
    [3] = {name = "Team Red"}}, {0, 1, 2, 3})
  check(syms[0] == "TRED" and syms[1] == "TBLU" and syms[2] == "ALPH" and syms[3] == "TRE2",
    "colliding prefixes: " .. syms[0] .. " " .. syms[1] .. " " .. syms[2] .. " " .. syms[3])
end

---------------------------------------------------------------- no network
do
  local wum, mock, ns, env = boot()
  setup(mock)
  mock.setTurn({index = 1, team = 1, worm = 2, mine = false, ai = true})
  mock.hotkey(HOTKEY); mock.frame()
  for i = 2, 4 do ns.FN.detach(ns.SHELL.panel(i)) end -- the default panels (WEI and friends) fetch; HOUSE must not
  ns.SHELL.setTapeList({}) -- the quote tape is not HOUSE
  mock.frames(2, 0.3)
  mock.net.requests = {}
  env.CHOAM.exec("HOUSE", 1)
  mock.frames(5, 0.3)
  check(#mock.net.requests == 0, "HOUSE makes no network request: " .. (mock.net.requests[1] and tostring(mock.net.requests[1].url or mock.net.requests[1].source or mock.net.requests[1].id) or ""))
end

T.finish("test_house")
