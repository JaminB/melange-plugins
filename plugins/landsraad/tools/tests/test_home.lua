-- The one page (src/91_home.lua), starting a match (src/89_play.lua), the kinds of match (src/31_kinds.lua) and the keyboard ring
-- (src/75_kit.lua): what a player does from F8 to a match, and what stays the way it was left.
local H = require("harness")
local check = H.check
local FORMAT = "melange-rules-1"
local STD = "vanilla/FE.Scheme.Standard"

local function base(w, m)
  m.rules.v21 = true
  m.rules.addMelee()
  m.rules.startApi()
  w.json = require("ai_fakes").json
end

local function key(mock, name, extra)
  local p = {key = name, down = true, ["repeat"] = false, ctrl = false, shift = false, alt = false}
  for k, v in pairs(extra or {}) do p[k] = v end
  mock.emitNow("melange.input.key", p)
  mock.frames(2)
end

-- the match the fake core was told to start begins: rules frozen, a turn running
local function begin(mock)
  local r = mock.rules
  r.matchDoc, r.startPending = r.started[#r.started].doc, false
  mock.setTurn{team = 1, worm = 1, mine = true}
  mock.frames(40)
end
local function finish(mock)
  mock.rules.matchDoc = nil
  mock.setTurn(nil)
  mock.frames(40)
end

-- 1. the first time: nothing is chosen for the player, and looking changes nothing
do
  local _, mock, ns = H.load(base)
  mock.hotkey("F8") mock.frames(15)
  check(H.drawn(mock, "THE NORMAL GAME") and H.region(mock, "home.versus") and not H.region(mock, "home.again"), "the normal game, and one quick start")
  for _, p in ipairs{"match", "rules", "gear", "ai", "more", "map", "home"} do ns.SHELL.go(p) mock.frames(3) end
  check(mock.rules.writes == 0 and mock.rules.active == false and ns.ST.PLAY.choice() == nil, "looking at every page writes nothing")
  H.noErrors(mock, "first")
end

-- 2. "Me against a computer": one press, one person, one Medium computer player; Undo gives the people back
do
  local _, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  mock.hotkey("F8") mock.frames(15)
  check(H.press(mock, "home.versus"), "pressed")
  local s = mock.rules.started[1]
  check(s and s.humans == 1 and s.map == nil and s.active, "started: one person, any map, the rules on")
  check(s and #s.doc.teams.ai == 1 and s.doc.teams.ai[1].level == 3, "against one Medium computer player")
  check(H.drawn(mock, "Starting...") and not H.press(mock, "home.start"), "said, and no second start")
  begin(mock)
  check(not ns.SHELL.isOpen() and ns.ST.PLAY.last().humans == 1, "the match began, and is remembered")
  finish(mock)
  ns.ST.undo()
  check(R.offlineHumans() == 2 and #R.ai(ns.ST.doc()) == 0, "undo: two people again, no computer player")
  H.noErrors(mock, "versus")
end

-- 3. a line-up with everything in it starts as it is on the page; "Same again" does it again after other changes and a restart
do
  local storage
  local _, mock, ns = H.load(base)
  local R, PLAY, ST = ns.ST.ROSTER, ns.ST.PLAY, ns.ST
  mock.hotkey("F8") mock.frames(15)
  ns.SHELL.go("match") mock.frames(12)
  check(H.drawn(mock, "KANLY") and not H.drawn(mock, "KANLY MELEE") and H.region(mock, "match.k2.v2"), "one Kanly card with two versions")
  check(H.press(mock, "match.k2.v2") and ST.modeId() == "kanly/kanly-melee" and ST.matchName(ST.doc()) == "Kanly, Melee", "Melee")
  mock.frames(12)
  check(H.press(mock, "home.person"), "+ Person") mock.frame()
  H.press(mock, "home.person#1") mock.frame()
  check(R.offlineHumans() == 3, "a third person")
  H.press(mock, "home.add") mock.frame()
  check(H.press(mock, H.rowId(ns, "home.r4.lvl.3")), "a computer player, Hard")
  check(not H.region(mock, H.rowId(ns, "home.r4.lvl.4")), "and nothing above Hard")
  ST.setField("WormHealth", 150)
  H.press(mock, "home.map") mock.frames(12)
  check(H.drawn(mock, "Two Towers") and H.press(mock, "map.dunes") and ns.SHELL.tab == "home", "a map")
  mock.frames(12)
  local rows = #ns.SHELL.homePage.rows(ST.view())
  check(H.press(mock, "home.start"), "Start match")
  local s = mock.rules.started[1]
  check(s.humans + #s.doc.teams.ai == rows and rows == 4, "the teams on the page are the teams that start")
  check(s.map == "dunes" and s.doc.mode == "kanly/kanly-melee" and s.doc.scheme.WormHealth == 150 and s.doc.teams.ai[1].level == 5, "map, match, rules and strength")
  begin(mock) finish(mock)
  -- something else meanwhile
  ST.rebase(STD, "reset")
  R.remove(1)
  R.set("humans", 2)
  PLAY.setMap(nil)
  storage = mock.storageData
  mock.frames(60)
  -- the game is started again: the choice and the last match are still there
  local _, m2, n2 = H.load(function(w, m)
    base(w, m)
    for k, v in pairs(storage) do m.storageData[k] = v end
    m.rules.draft = {format = FORMAT, mode = STD}
  end)
  m2.frames(40)
  check(m2.rules.active == true and H.drawn(m2, "Next: Normal Worms, Standard"), "a restart keeps the choice")
  m2.hotkey("F8") m2.frames(15)
  check(H.press(m2, "home.again"), "Same again")
  local a = m2.rules.started[1]
  check(a and a.humans == 3 and a.map == "dunes" and a.doc.mode == "kanly/kanly-melee" and a.doc.scheme.WormHealth == 150 and #a.doc.teams.ai == 1
    and a.doc.teams.ai[1].level == 5, "the same match, people, map and computer player")
  H.noErrors(mock, "start")
  H.noErrors(m2, "again")
end

-- 4. the choice "the normal game" is kept too
do
  local _, mock, ns = H.load(base)
  ns.ST.PLAY.useMatch() ns.ST.PLAY.useNormal()
  local keep = mock.storageData
  local _, m2 = H.load(function(w, m)
    base(w, m)
    for k, v in pairs(keep) do m.storageData[k] = v end
    m.rules.draft = {format = FORMAT, mode = STD}
  end)
  m2.frames(40)
  check(m2.rules.active == false and H.drawn(m2, "Next: the normal game"), "still the normal game after a restart")
end

-- 5. what is in the way is said in words, and Start is off; a start that fails says why
do
  local _, mock, ns = H.load(base)
  ns.ST.PLAY.useMatch()
  ns.ST.ROSTER.set("humans", 1)
  mock.hotkey("F8") mock.frames(15)
  check(H.drawn(mock, "There is nobody to play against") and not H.press(mock, "home.start"), "one person alone")
  ns.ST.ROSTER.set("humans", 2)
  mock.rules.startCan = "wrong_menu"
  mock.frames(40)
  check(H.drawn(mock, "Go back to the main menu first") and not H.press(mock, "home.start"), "another menu")
  mock.rules.startCan = ""
  mock.frames(40)
  check(H.press(mock, "home.start"), "start")
  mock.rules.startPending, mock.rules.startError = false, "timeout"
  mock.frames(60)
  check(H.drawn(mock, "The game took too long to start the match") and not ns.ST.PLAY.starting(), "it failed: said, and ready to try again")
  check(ns.ST.PLAY.last() == nil, "a match that did not begin is not the last one")
  H.noErrors(mock, "blocked")
end

-- 6. an older Melange: no Start, but what to press in the game's own menu; no quick starts and no map
do
  local _, mock, ns = H.load(function(w, m) base(w, m) w.rules.start, w.rules.startStatus, w.rules.maps = nil, nil, nil end)
  ns.ST.PLAY.useMatch()
  mock.hotkey("F8") mock.frames(15)
  check(not H.region(mock, "home.versus") and not H.region(mock, "home.map") and H.drawn(mock, "How to start"), "How to start")
  H.press(mock, "home.start") mock.frames(3)
  check(H.drawn(mock, "choose Local match and pick 2 teams"), "in words")
  H.noErrors(mock, "older")
end

-- 7. hosting: the remembered match counts at once, and the player is told with the way out
do
  local A, B = "76561198000000001", "76561198000000002"
  local _, mock, ns = H.load(base)
  ns.ST.rebase("kanly/kanly", "reset")
  ns.ST.setField("WormHealth", 150)
  check(mock.rules.active, "it is the next match")
  local ms = {{id = A, name = "Sam", me = true, self = true, host = true, owner = true, ack = "ok"}, {id = B, name = "Alex", ack = "ok"}}
  mock.rules.lobby(true, mock.rules.draft, ms)
  mock.setLobby{members = ms, isHost = true, owner = A, me = A}
  mock.frames(60)
  local told
  for _, t in ipairs(ns.MAIN.toasts()) do if t.id == "lobby-plays" then told = t end end
  check(told and told.text == "Your lobby plays Kanly." and told.actions[1][1] == "Play the normal game instead", "told: " .. tostring(told and told.text))
  mock.hotkey("F8") mock.frames(15)
  check(not H.region(mock, "home.start") and not H.region(mock, "home.versus") and H.region(mock, "home.close") and H.drawn(mock, "Alex"), "a lobby starts in the lobby")
  told.actions[1][2]()
  check(mock.rules.active == false, "the way out")
  H.noErrors(mock, "host")
end

-- 8. kinds: versions that are a match's own values are not listed twice; names; an unknown match
do
  local _, _, ns = H.load(base)
  local ks = ns.ST.kinds()
  local function labels(k) local o = {} for i, v in ipairs(k.versions) do o[i] = v.label end return table.concat(o, ", ") end
  check(#ks == 3 and labels(ks[1]) == "Standard, Pro" and labels(ks[2]) == "Original, Melee", "three kinds")
  check(labels(ks[3]) == "Original, Chess, Quick sands" or labels(ks[3]) == "Original, Quick sands", "Sandworms: " .. labels(ks[3]))
  ns.ST.pickMode("sandtide/sandworms", "quick")
  check(ns.ST.matchName(ns.ST.doc()) == "Sandworms, Quick sands", "a version's name: " .. ns.ST.matchName(ns.ST.doc()))
  check(select(2, ns.ST.ruleChanges(ns.ST.doc())) == 0, "what a version sets is not a change of the player's")
  check(ns.ST.matchName{mode = "gone/mode"} == "gone/mode", "a match that is not installed")
end

-- 9. the keyboard: Enter starts, the arrows move a ring, Tab goes on, Enter presses, Esc goes back one step
do
  local _, mock, ns = H.load(base)
  ns.ST.PLAY.useMatch()
  mock.hotkey("F8") mock.frames(15)
  key(mock, "DOWN")
  check(ns.SHELL.kit.at() == "home.start", "the ring begins on Start: " .. tostring(ns.SHELL.kit.at()))
  key(mock, "UP")
  local up = ns.SHELL.kit.at()
  check(up ~= "home.start" and up ~= nil, "up: " .. tostring(up))
  local seen, n = {}, 0
  for _ = 1, 60 do
    key(mock, "TAB")
    local at = ns.SHELL.kit.at()
    if at and not seen[at] then seen[at], n = true, n + 1 end
  end
  for _, id in ipairs{"home.match", "home.rules", "home.add", "home.person", "home.more", "home.start", "home.versus", "shell.gear", H.rowId(ns, "home.r1"), "home.map"} do
    check(seen[id], "Tab reaches " .. id)
  end
  ns.SHELL.kit.focus(H.rowId(ns, "home.r1"))
  key(mock, "RETURN")
  check(ns.SHELL.tab == "team", "Enter on a row opens the team")
  mock.frames(12)
  key(mock, "ESCAPE")
  mock.frames(12)
  ns.SHELL.kit.focus("home.rules")
  key(mock, "RETURN")
  check(ns.SHELL.tab == "rules", "Enter presses what the ring is on")
  mock.frames(12)
  key(mock, "ESCAPE")
  check(ns.SHELL.tab == "home" and ns.SHELL.isOpen(), "Esc: one step back")
  key(mock, "ESCAPE")
  check(not ns.SHELL.isOpen(), "and then out")
  H.noErrors(mock, "keys")
end

-- 9b. no mouse cursor (the game's demo plays behind the menus): the keys still work
do
  local _, mock, ns = H.load(base)
  ns.ST.PLAY.useMatch()
  mock.hotkey("F8") mock.frames(15)
  mock.cursorPos = nil
  mock.frames(5)
  check(ns.W.mx == nil, "no cursor")
  key(mock, "DOWN")
  check(ns.SHELL.kit.at() == "home.start", "the ring shows: " .. tostring(ns.SHELL.kit.at()))
  key(mock, "RETURN")
  check(#mock.rules.started == 1, "and Enter starts")
end

-- 10. what is added shows at once with the way back; everybody on one side cannot start
do
  local _, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  ns.ST.PLAY.useMatch()
  mock.hotkey("F8") mock.frames(15)
  H.press(mock, "home.add") mock.frame()
  check(H.drawn(mock, "Added ") and H.press(mock, "home.msg") and #R.ai(ns.ST.doc()) == 0, "Take it out")
  R.set("humans", 3)
  R.setName(3, "Jo")
  mock.frames(3)
  check(H.drawn(mock, "Jo"), "a person's name")
  R.removePerson(2)
  mock.frames(3)
  check(R.offlineHumans() == 2 and H.drawn(mock, "Jo"), "the names move up when somebody leaves")
  H.noErrors(mock, "added")
end

-- 11. without the Mentat mod the buttons for a computer player say what is missing
do
  local _, mock, ns = H.load(function(w, m) base(w, m) m.rules.noBrain = true end)
  mock.hotkey("F8") mock.frames(15)
  check(H.press(mock, "home.versus") and #mock.rules.started == 0, "nothing starts")
  mock.frames(3)
  check(H.drawn(mock, "Mentat mod, switched on"), "and the reason is said")
  ns.ST.PLAY.useMatch() mock.frames(15)
  H.press(mock, "home.add") mock.frames(3)
  check(#ns.ST.ROSTER.ai(ns.ST.doc()) == 0 and H.drawn(mock, "Mentat mod, switched on"), "the same for + Computer player")
  H.noErrors(mock, "no brain")
end

H.finish("test_home")
