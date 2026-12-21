-- The roster (src/87_roster.lua): Mentat rows, sides, caps, takeover, requests over the lobby presence, the correction when
-- players come and go, the MCP tools, the gate on older cores, and that documents without Mentats are still 1.2.0's.
local H = require("harness")
local check = H.check
local dump = require("mock_rules").dump
local FORMAT = "melange-rules-1"
local A, B, C3, D = "76561198000000001", "76561198000000002", "76561198000000003", "76561198000000004"

local function key(id) return string.format("ST:%x", math.tointeger(tonumber(id)) & 0xffffffff) end

local function base(w, m)
  m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"}
  m.rules.v21 = true
  w.json = require("ai_fakes").json
end

local function lobby(mock, ids, me, owner)
  local ms = {}
  for i, id in ipairs(ids) do
    ms[i] = {id = id, name = "Player" .. id:sub(-1), me = id == me, self = id == me, host = id == owner, owner = id == owner, melange = true, ack = "ok"}
  end
  mock.rules.lobby(me == owner, mock.rules.draft, ms)
  mock.setLobby{members = ms, isHost = me == owner, owner = owner, me = me}
end

local function openTab(mock, ns)
  mock.rules.active = true
  mock.hotkey("F8")
  mock.frames(12)
end

-- presses a control of the main page
local function press(mock, ns, id)
  if ns.SHELL.tab ~= "home" then ns.SHELL.home() end
  mock.frames(2)
  return H.press(mock, H.rowId(ns, id))
end

-- presses a row of the line-up where its name is
local function openRow(mock, ns, i)
  if ns.SHELL.tab ~= "home" then ns.SHELL.home() end
  mock.frames(2)
  local r = H.region(mock, H.rowId(ns, "home.r" .. i))
  if not r then return false end
  mock.click(r.x0 + 180, (r.y0 + r.y1) / 2)
  mock.frames(12)
  return ns.SHELL.tab == "team"
end

-- an entry of the "+ Person" list
local function person(mock, ns, i)
  if not press(mock, ns, "home.person") then return false end
  mock.frame()
  local ok = H.press(mock, "home.person#" .. i)
  mock.frames(2)
  return ok
end

-- is the text on the main page, or among the sentences under "Good to know"?
local function anywhere(mock, ns, text)
  if ns.SHELL.tab ~= "home" then ns.SHELL.home() end
  mock.frames(2)
  if H.drawn(mock, text) then return true end
  for _, l in ipairs(ns.ST.TEAMS.notes(ns.ST.view())) do if l:find(text, 1, true) then return true end end
  return false
end

-- 1. documents without Mentats: what 1.2.0 wrote, byte for byte (on a 0.20 core and on a 0.21 one)
do
  local want = require("v12_expected")
  local V = require("v12_docs")
  for _, v21 in ipairs{false, true} do
    local got = V.run("mod/client/init.lua", function(w, m)
      m.rules.v21 = v21
      w.json = require("ai_fakes").json
    end)
    check(#got == #want and #want > 300, "as many documents as 1.2.0: " .. #got)
    local wrong = 0
    for i, w in ipairs(want) do
      if got[i] ~= w then
        wrong = wrong + 1
        if wrong <= 3 then check(false, "differs from 1.2.0: " .. w .. " / " .. tostring(got[i])) end
      end
    end
    check(wrong == 0, wrong .. " documents differ from 1.2.0's, v21 " .. tostring(v21))
  end
end

-- 2. a 0.20 core: nothing of it shows, no peer channel
do
  local wum, mock, ns = H.load(function(w, m) m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"} end)
  lobby(mock, {A, B}, A, A)
  mock.frames(120)
  openTab(mock, ns)
  check(not ns.ST.ROSTER.visible() and not H.region(mock, "home.add") and not H.region(mock, "home.person"), "0.20: no computer players")
  check(mock.channel == nil, "0.20: no peer channel")
  check(ns.ST.ROSTER.add() == false and ns.ST.doc().teams == nil, "0.20: nothing is written")
  H.noErrors(mock, "0.20")
end

-- 3. offline: add, edit, sides, worms, remove
do
  local wum, mock, ns = H.load(base)
  openTab(mock, ns)
  local R = ns.ST.ROSTER
  check(press(mock, ns, "home.add"), "+ Computer player")
  local t = ns.ST.doc().teams
  check(t and #t.ai == 1 and t.max == nil and t.sides == nil and t.takeover == nil and t.slots == nil, "one Mentat, no other member: " .. dump(t))
  local a = t.ai[1]
  check(a.owner == nil and a.side == nil and a.level == 3 and a.worms == 4 and a.persona ~= "random" and a.persona ~= "neutral", "its values: " .. dump(a))
  check(math.type(a.seed) == "integer" and a.seed >= 0 and a.seed < 16777216 and #a.name > 0, "seed and name")
  check(mock.rules.draft.teams.ai[1].name == a.name, "the core took it")
  check(press(mock, ns, "home.add"), "another")
  t = ns.ST.doc().teams
  check(#t.ai == 2 and t.ai[1].name ~= t.ai[2].name and t.ai[1].persona ~= t.ai[2].persona, "two different ones")
  check(anywhere(mock, ns, "4 teams, 16 worms") and anywhere(mock, ns, "You, Player 2 and 2 computers. All against all."), "the page counts them")
  -- the row: strength in one press, its side from the letter; everything else one step in
  check(press(mock, ns, "home.r3.lvl.1") and ns.ST.doc().teams.ai[1].level == 1, "Easy on the row")
  check(press(mock, ns, "home.r3.side") and ns.W.popoverOpen(), "its side from the letter")
  mock.click(3, 3) mock.frames(40)
  check(openRow(mock, ns, 3), "the row opens the team")
  check(H.press(mock, "team.lvl.4") and ns.ST.doc().teams.ai[1].level == 4, "all five strengths there")
  check(H.press(mock, "team.worms.inc") and ns.ST.doc().teams.ai[1].worms == 5, "its worms")
  local was = ns.ST.doc().teams.ai[1].name
  check(H.press(mock, "team.rename") and ns.ST.doc().teams.ai[1].name ~= was, "another name")
  mock.frame()
  check(H.press(mock, "team.who.1") and H.region(mock, "team.side.1"), "character and side")
  check(H.press(mock, "team.out") and #ns.ST.doc().teams.ai == 1 and ns.SHELL.tab == "home", "Take out")
  ns.ST.undo()
  check(#ns.ST.doc().teams.ai == 2, "undo brought it back")
  -- a strength between two of the four stays what it is
  ns.SHELL.home() mock.frames(12)
  check(H.drawn(mock, "Medium +") and ns.ST.doc().teams.ai[1].level == 4, "4 of 6 shows as Medium + and is not changed by looking")
  R.update(1, "level", 2) mock.frame()
  check(H.drawn(mock, "Easy +") and ns.ST.doc().teams.ai[1].level == 2, "and 2 as Easy +")
  R.update(1, "level", 6)
  R.update(1, "worms", 8)
  R.update(2, "persona", "smuggler")
  t = ns.ST.doc().teams
  check(t.ai[1].level == 5 and t.ai[1].worms == 8 and t.ai[2].persona == "smuggler", "fields edited")
  check(t.ai[2].name == "Night Cargo" or t.ai[2].name == "Dune Runners", "the name follows the persona: " .. t.ai[2].name)
  R.update(2, "persona", "random")
  check(ns.ST.doc().teams.ai[2].persona ~= "random", "random is resolved")
  check(not anywhere(mock, ns, "Expert") and not anywhere(mock, ns, "God"), "Expert is offered nowhere")
  check(#R.levels() == 5 and R.levels()[5].label == "Hard", "nor listed for the tools")
  local kept = R.tidy{ai = {{name = "Old", level = 6, persona = "smuggler", seed = 1, worms = 4}, {name = "Phone", level = 6, persona = "companion", seed = 1, worms = 4}}}
  check(kept.ai[1].level == 5 and kept.ai[2].level == 6, "a saved Expert loads as Hard, a phone's team is left alone")
  -- slots: 2 players at the lobby's (6 each) + 8 + 4 = 24 > 16
  check(t.slots == 32, "slots 32 past 16 worms")
  R.update(1, "worms", 1)
  R.update(2, "worms", 2)
  check(ns.ST.doc().teams.slots == nil, "and gone again at 15")
  -- the cut
  ns.ST.TEAMS.setAll(8)
  R.update(1, "worms", 8)
  R.update(2, "worms", 8)
  mock.frame()
  check(ns.ST.doc().teams.slots == 32 and anywhere(mock, ns, "4 teams, 32 worms"), "32 worms fit")
  -- five teams: max 8, and at most 4 sides
  check(press(mock, ns, "home.add"), "a third")
  t = ns.ST.doc().teams
  check(t.max == 8 and #t.ai == 3, "max 8 with five teams")
  check(wum.rules.validate(ns.ST.doc()) == true and select(2, R.teams(ns.ST.doc())) and #select(2, R.teams(ns.ST.doc())) <= 4, "on 4 sides")
  mock.frame()
  check(anywhere(mock, ns, "Fort maps hold 4 teams"), "the per-team maps note")
  check(anywhere(mock, ns, "The game holds 32 worms, so the teams start with"), "the cut is said")
  for _ = 1, 3 do R.add{} end
  t = ns.ST.doc().teams
  check(#t.ai == 6 and wum.rules.validate(ns.ST.doc()) == true, "eight teams are valid")
  check(R.add{} == false and #ns.ST.doc().teams.ai == 6, "no ninth")
  while #(ns.ST.doc().teams.ai or {}) > 2 do R.remove(3) end
  t = ns.ST.doc().teams
  check(t.max == nil, "max goes with the fifth team")
  -- sides
  R.setSide({ai = 1}, false)
  R.setSide({ai = 2}, false)
  check(ns.ST.doc().teams.sides == nil and ns.ST.doc().teams.ai[1].side == nil, "each its own: no sides member")
  check(R.setSide({ai = 1}, {human = 1}), "Mentat 1 with team 1")
  t = ns.ST.doc().teams
  check(dump(t.sides) == "{1={1=1}}" and t.ai[1].side == 1 and t.ai[2].side == nil, "the side: " .. dump(t.sides))
  check(R.turnShare(ns.ST.doc()):find("3 of them: a team on its own plays 1 turn in 3, each of 2 that play together 1 in 6", 1, true), "turn share: " .. tostring(R.turnShare(ns.ST.doc())))
  check(R.setSide({ai = 2}, {human = 2}), "Mentat 2 with team 2")
  check(dump(ns.ST.doc().teams.sides) == "{1={1=1},2={1=2}}" and ns.ST.doc().teams.ai[2].side == 2 and R.turnShare(ns.ST.doc()) == nil, "even sides, no note")
  check(R.setSide({human = 1}, {human = 2}) and dump(ns.ST.doc().teams.sides) == "{1={1=1,2=2}}", "two players on a side")
  check(R.setSide({ai = 1}, {ai = 2}) == false, "never all on one side")
  R.setSide({human = 1}, false)
  R.setSide({ai = 2}, false)
  R.setSide({ai = 1}, {ai = 2})
  t = ns.ST.doc().teams
  check(t.sides == nil and t.ai[1].side == 1 and t.ai[2].side == 1, "a side of Mentats only: " .. dump(t))
  -- the Teams tab's own edits keep the roster
  ns.ST.TEAMS.setTeam(1, 3)
  ns.ST.TEAMS.setSafe(false)
  check(#ns.ST.doc().teams.ai == 2 and ns.ST.doc().teams.spawns == "engine", "worms and spawns keep the Mentats")
  ns.ST.TEAMS.reset()
  check(#ns.ST.doc().teams.ai == 2, "Reset to lobby count keeps them")
  -- takeover, texts
  check(R.setTakeover(true) and dump(ns.ST.doc().teams.takeover) == "{afkTurns=2,level=3,on=true}", "takeover defaults")
  R.setTakeover(false)
  check(ns.ST.doc().teams.takeover == nil, "takeover goes")
  check(ns.ST.labelText{kind = "teams", key = "ai.1.level"} == "Computer player 1 strength" and ns.ST.valueText({kind = "teams", key = "ai.1.level"}, 6) == "Expert", "texts of a change")
  check(ns.ST.labelText{kind = "teams", key = "max"} == "Team limit", "max text")
  for _, c in ipairs(ns.ST.changes(ns.ST.doc())) do ns.ST.rowTexts(c) end
  R.clear()
  t = ns.ST.doc().teams
  check(t == nil or (t.ai == nil and t.sides == nil), "cleared")
  H.noErrors(mock, "offline")
end

-- 4. a core that holds four teams
do
  local wum, mock, ns = H.load(function(w, m) base(w, m) m.rules.maxTeams = 4 end)
  local R = ns.ST.ROSTER
  check(R.add{} and R.add{} and R.add{} == false, "2 players + 2 Mentats, then full")
  check(ns.ST.doc().teams.max == nil, "never max 8")
  R.set("humans", 3)
  mock.frames(60)
  openTab(mock, ns)
  check(anywhere(mock, ns, "5 teams are too many"), "a third player's team: said")
  H.noErrors(mock, "four teams")
end

-- 5. the host of a lobby: caps, owners, requests, approve and deny, members leaving
do
  local wum, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  lobby(mock, {A, B, C3}, A, A)
  mock.frames(120)
  check(mock.channel ~= nil and dump(mock.channel.presenceMine) == "{c={1=2,2=8}}", "the host publishes its caps: " .. dump(mock.channel and mock.channel.presenceMine))
  check(R.add{} and R.add{} and ns.ST.doc().teams.ai[2].owner == key(A), "the host's own two")
  check(R.add{} == false, "two per player")
  R.remove(2)
  R.remove(1)
  mock.channel.presences[B] = {ai = {{7, 5, "random", 6, 1}, {8, 2, "smuggler", 3, 0}, {9, 9, "smuggler", 3, 0}, {10, 2, "neutral", 3, 0}, "x"}}
  mock.frames(120)
  local p = R.pending()
  check(#p == 2 and p[1].id == 7 and p[1].withMe and p[2].persona == "smuggler", "two good requests, the bad ones dropped: " .. #p)
  openTab(mock, ns)
  check(anywhere(mock, ns, "Player2 asks for a computer player"), "the request row")
  check(press(mock, ns, "home.r4.yes"), "Yes")
  local t = ns.ST.doc().teams
  check(t.ai and #t.ai == 1 and t.ai[1].owner == key(B) and t.ai[1].level == 5 and t.ai[1].worms == 6 and t.ai[1].persona ~= "random", "approved: " .. dump(t))
  check(dump(t.sides) == dump({{key(B)}}) and t.ai[1].side == 1, "on its player's side")
  check(press(mock, ns, "home.r5.no"), "No")
  check(#R.pending() == 0 and #ns.ST.doc().teams.ai == 1, "denied: gone, nothing added")
  check(mock.channel.presenceMine.d[key(B):sub(4)] == "7a8d", "the answers are published: " .. dump(mock.channel.presenceMine))
  mock.channel.presences[B] = nil
  mock.frames(120)
  check(mock.channel.presenceMine.d == nil, "and forgotten once the player took them back")
  -- caps at approval
  R.set("per", 1)
  mock.channel.presences[B] = {ai = {{11, 3, "smuggler", 4, 0}}}
  mock.frames(120)
  check(R.approve(R.pending()[1]) == false and #R.pending() == 1 and #ns.ST.doc().teams.ai == 1, "the cap holds at approval; the request stays")
  mock.channel.presences[B] = nil
  -- the owner leaves: the Mentat goes to the host, the side goes
  local depth = ns.ST.undoDepth()
  lobby(mock, {A, C3}, A, A)
  mock.frames(120)
  t = ns.ST.doc().teams
  check(t.ai[1].owner == key(A) and t.sides == nil and t.ai[1].side == nil, "the host takes it: " .. dump(t))
  check(ns.ST.undoDepth() == depth and wum.rules.validate(ns.ST.doc()) == true, "no undo step, a valid document")
  -- a fifth team by a joining player: max follows
  R.set("per", 2)
  R.add{}
  check(ns.ST.doc().teams.max == nil, "four teams")
  lobby(mock, {A, B, C3}, A, A)
  mock.frames(120)
  t = ns.ST.doc().teams
  check(t.max == 8 and wum.rules.validate(ns.ST.doc()) == true, "a fifth team: max 8")
  lobby(mock, {A, C3}, A, A)
  mock.frames(120)
  check(ns.ST.doc().teams.max == nil, "and back")
  -- leaving the lobby: no keys stay behind
  R.setSide({ai = 1}, {human = key(C3)})
  mock.setLobby(nil)
  mock.rules.lobbyTable = {inLobby = false}
  mock.frames(180)
  t = ns.ST.doc().teams
  check(t.sides == nil and t.ai[1].owner == nil, "offline: no player keys: " .. dump(t))
  H.noErrors(mock, "host")
end

-- 6. a player who is not the host: asks, waits, is answered
do
  local wum, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  lobby(mock, {A, B}, B, A)
  mock.frames(120)
  check(R.askRefusal() ~= nil, "no request before the host's caps are known")
  mock.channel.presences[A] = {c = {2, 8}}
  mock.frames(120)
  openTab(mock, ns)
  check(anywhere(mock, ns, "Ask for a computer player"), "the button")
  check(not H.region(mock, "home.add"), "no Add button")
  check(press(mock, ns, "home.ask") and ns.SHELL.tab == "team", "Ask for a computer player")
  mock.frames(12)
  check(H.press(mock, "team.ask"), "Ask the host")
  local mine = mock.channel.presenceMine
  check(mine and #mine.ai == 1 and mine.ai[1][3] == "random" and mine.ai[1][5] == 1, "the presence: " .. dump(mine))
  check(R.ask{level = 6, persona = "smuggler", worms = 8, withMe = false}, "a second")
  check(R.ask{} == false and #R.asks() == 2, "two per player")
  check(#wum.json.encode(mock.channel.presenceMine) <= 256, "within the 256 bytes")
  check(anywhere(mock, ns, "Waiting for Player1"), "waiting")
  local id1, id2 = R.asks()[1].id, R.asks()[2].id
  mock.channel.presences[A] = {c = {2, 8}, d = {[key(B):sub(4)] = id1 .. "a"}}
  mock.frames(120)
  check(#R.asks() == 1 and R.asks()[1].id == id2, "approved: taken back")
  check(press(mock, ns, "home.r3.back"), "Take back")
  mock.frames(60)
  check(#R.asks() == 0 and mock.channel.presenceMine == nil, "nothing published")
  check(R.add{} == false and R.setTakeover(true) == false and mock.rules.writes == 0, "a peer writes no rules")
  -- the host's document is shown read-only
  local d = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {spawns = "safe",
    ai = {{name = "Night Cargo", level = 6, persona = "smuggler", seed = 1, worms = 8, owner = key(B), side = 1}}, sides = {{key(B)}}}}
  mock.rules.lobbyTable.doc, mock.rules.lobbyTable.hash16 = d, "ff"
  mock.frames(120)
  check(anywhere(mock, ns, "Night Cargo") and #ns.SHELL.homePage.rows(d) == 3, "the host's Mentat and its side")
  check(not H.region(mock, H.rowId(ns, "home.r2") .. ".side"), "read-only")
  H.noErrors(mock, "peer")
end

-- 7. four requests fit the 256 bytes with the longest persona id
do
  local t = {ai = {}}
  for i = 1, 4 do t.ai[i] = {999, 6, "bene-gesserit", 8, 1} end
  check(#require("ai_fakes").json.encode(t) <= 256, "four requests fit")
end

-- 8. no brain mod: said, nothing added, an old roster can be removed
do
  local wum, mock, ns = H.load(function(w, m) base(w, m) m.rules.noBrain = true end)
  openTab(mock, ns)
  check(not H.press(mock, "home.add") or ns.ST.doc().teams == nil, "nothing is added")
  check(ns.ST.ROSTER.add{} == false, "no Mentat without Mentat")
  H.noErrors(mock, "no brain")
end

-- 9. the MCP side: apply and describe
do
  local wum, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  lobby(mock, {A, B}, A, A)
  mock.frames(60)
  local doc = ns.ST.doc()
  local nd, why = R.apply(doc, {mentats = {{level = 6, worms = 8, with = "Player2"}, {owner = "Player2", persona = "smuggler"}}, takeover = true})
  check(nd and nd.teams.ai[1].level == 5, "a proposal for Expert gets Hard")
  check(nd and wum.rules.validate(nd) == true, "applies: " .. tostring(why))
  check(nd.teams.ai[1].owner == key(A) and nd.teams.ai[1].side == 1 and nd.teams.ai[2].owner == key(B) and nd.teams.ai[2].side == nil, dump(nd.teams))
  check(nd.teams.takeover.on and nd.teams.slots == 32 and doc.teams == nil, "takeover, slots; the source is untouched")
  check(R.apply(doc, {mentats = {{persona = "nobody"}}}) == nil and R.apply(doc, {mentats = {{owner = "Zed"}}}) == nil, "bad input is refused")
  local keep = R.apply(nd, {mentats = {{name = nd.teams.ai[1].name}}})
  check(keep and #keep.teams.ai == 1 and keep.teams.ai[1].seed == nd.teams.ai[1].seed, "kept by name")
  local d = R.describe(nd)
  check(d.available and #d.mentats == 2 and #d.players == 2 and d.preview:find("2 computer players", 1, true) and d.takeover, "describe")
  check(#d.sides == 3 and #d.personas == 4, "sides and personas")
  H.noErrors(mock, "mcp")
end

-- 10. a Phone player, offline: one click, fixed values, the 120 s turn and what is said about it
do
  local wum, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  local function turn() return ns.ST.fieldState("TurnTime").value end
  local function told(text)
    for _, l in ipairs(mock.logsOf("info")) do if l:find(text, 1, true) then return true end end
    return false
  end
  openTab(mock, ns)
  check(turn() == 45000, "the mode's turn")
  check(press(mock, ns, "home.person") and anywhere(mock, ns, "start a phone party from your phone"), "the list says how more people play on phones")
  mock.frame()
  H.press(mock, "home.person#4")
  mock.frames(2)
  check(ns.W.popoverOpen() and ns.ST.doc().teams == nil, "which is a hint, not a choice")
  check(press(mock, ns, "home.person") and not ns.W.popoverOpen(), "closed again")
  check(person(mock, ns, 2), "Someone on a phone")
  local a = ns.ST.doc().teams.ai[1]
  check(a.persona == "companion" and a.level == 1 and a.name == "Phone" and a.owner == nil and a.worms == 4, "the entry: " .. dump(a))
  check(turn() == 120000 and wum.rules.validate(ns.ST.doc()) == true, "a 120 s turn")
  mock.frame()
  check(told("Turn time is now 120 s (it was 45 s)"), "said so")
  ns.ST.undo()
  check(ns.ST.doc().teams == nil and turn() == 45000, "one undo step takes both back")
  ns.ST.redo()
  mock.frames(5)
  check(anywhere(mock, ns, "open Connect phone") and anywhere(mock, ns, "Scan the code on this PC"), "how to connect")
  check(anywhere(mock, ns, "You, Player 2 and 1 on a phone."), "the summary")
  check(not H.region(mock, H.rowId(ns, "home.r3") .. ".lvl.1") and openRow(mock, ns, 3), "its row")
  check(not H.region(mock, "team.lvl.1") and not H.region(mock, "team.who.1") and not H.region(mock, "team.rename") and H.region(mock, "team.side.1"), "no strength, character or name to pick")
  for _, c in ipairs{"level", "persona", "name"} do check(R.update(1, c, c == "level" and 6 or "smuggler") == false, c .. " is fixed") end
  R.add{persona = "smuggler"}
  check(R.update(2, "persona", "companion") == false, "a Mentat does not turn into one")
  for _ = 1, 40 do
    R.update(2, "persona", "random")
    check(ns.ST.doc().teams.ai[2].persona ~= "companion", "Random never picks it")
  end
  for _, p in ipairs(R.personas()) do check(p.id ~= "companion", "not in the persona list") end
  -- the host changes the turn: respected, said, and one button puts it back
  ns.ST.setField("TurnTime", 60000)
  check(turn() == 60000, "a manual change stays")
  check(anywhere(mock, ns, "That is short for somebody on a phone."), "said")
  check(press(mock, ns, "home.msg") and turn() == 120000, "put back")
  -- another mode, a reset and a preset keep the Phone player's turn
  check(ns.ST.rebase("vanilla/FE.Scheme.Pro", "reset") and turn() == 120000, "mode switch")
  check(ns.ST.resetToMode() and turn() == 120000, "reset to the mode")
  check(ns.ST.rebase("sandtide/sandworms", "reset") and ns.ST.loadBuiltin("quick") and turn() == 120000, "preset")
  check(wum.rules.validate(ns.ST.doc()) == true, "still valid")
  -- a turn the host chose stays through a mode switch that keeps changes, and through a saved preset
  ns.ST.setField("TurnTime", 60000)
  check(ns.ST.rebase("vanilla/FE.Scheme.Pro", "keep") and turn() == 60000, "kept changes keep the turn")
  local saved = ns.ST.doc()
  check(ns.ST.rebase("sandtide/sandworms", "reset") and turn() == 120000, "back to 120 s")
  wum.rules.presets.load = function() return saved, "Short turns" end
  check(ns.ST.loadPreset("short-turns") and turn() == 60000, "a saved preset keeps its turn")
  check(ns.ST.rebase("sandtide/sandworms", "reset") and turn() == 120000, "and a reset switch does not")
  -- the roster tool offline keeps the player a Phone player waits for
  local away = ns.U.copy(ns.ST.doc())
  away.teams.ai[1].owner = key(B)
  local nd = R.apply(away, {mentats = {{name = "Phone"}, {name = "House X", level = 5}}})
  check(nd and nd.teams.ai[1].owner == key(B) and nd.teams.ai[2].owner == nil, "offline apply keeps the owner")
  -- a second one shares the phone
  R.add{persona = "companion"}
  check(ns.ST.doc().teams.ai[3].name == "Phone 2", "names differ")
  check(anywhere(mock, ns, "share one phone"), "said")
  H.noErrors(mock, "phone offline")
end

-- 11. in a lobby the host picks whose PC; a peer cannot ask for one; the MCP side keeps it
do
  local wum, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  lobby(mock, {A, B}, A, A)
  mock.frames(120)
  openTab(mock, ns)
  check(press(mock, ns, "home.person") and ns.W.popoverOpen() and ns.ST.doc().teams == nil, "the list asks whose PC")
  mock.click(3, 3)
  mock.frames(40)
  check(R.add{persona = "companion", owner = key(B)}, "on Player2's PC")
  check(ns.ST.doc().teams.ai[1].owner == key(B), "owned by Player2")
  check(anywhere(mock, ns, "on Player2's PC, open Connect phone"), "told where")
  mock.channel.presences[B] = {ai = {{3, 1, "companion", 4, 0}}}
  mock.frames(120)
  check(#R.pending() == 0, "requests do not carry Phone players")
  local nd = R.apply(ns.ST.doc(), {mentats = {{name = "Phone", owner = "Player2"}}})
  check(nd and nd.teams.ai[1].persona == "companion" and nd.teams.ai[1].level == 1, "kept by name alone")
  local nd2, note = R.apply({format = FORMAT, mode = "vanilla/FE.Scheme.Standard"}, {mentats = {{persona = "companion", level = 6}}})
  check(nd2 and nd2.teams.ai[1].level == 1 and nd2.scheme.TurnTime == 120000 and note:find("120 s", 1, true), "added by the tool: " .. tostring(note))
  local d = R.describe(nd2)
  check(d.phoneAvailable and d.mentats[1].phone, "described")
  H.noErrors(mock, "phone lobby")
end

-- 12. a Phone player whose player is not in the lobby yet waits for them; Mentats of a player who is not there move on
do
  local wum, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  lobby(mock, {A}, A, A)
  mock.frames(120)
  openTab(mock, ns)
  local t = {ai = {{name = "Phone", persona = "companion", level = 1, worms = 4, owner = key(B)},
    {name = "Stilgar", persona = "fremen", level = 3, worms = 4, owner = key(B)}}}
  local moved = R.adopt(t)
  check(t.ai[1].owner == key(B), "the Phone player stays its player's")
  check(t.ai[2].owner == key(A) and #moved == 1 and moved[1] == "Stilgar", "the Mentat goes to the host")
  -- also while no lobby is up yet: the draft is often set up before it
  mock.lobby = nil
  local humans = R.humans
  R.humans = function() return {}, false end
  R.adopt(t)
  R.humans = humans
  check(t.ai[1].owner == key(B) and t.ai[2].owner == nil, "offline too")
  check(R.add{persona = "companion", owner = key(A)}, "one here")
  local doc = ns.ST.doc()
  doc.teams.ai[#doc.teams.ai + 1] = {name = "Away", persona = "companion", level = 1, seed = 1, worms = 4, owner = key(B)}
  local said = table.concat(R.notes(doc), "\n")
  check(said:find("Away: waiting for its player", 1, true), "said: " .. said)
  -- a published document's seats are no Mentats of the roster
  local seat = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard",
    teams = {ai = {{name = "Phone 1", persona = "companion", level = 1, worms = 4, owner = key(A), seat = true}}}}
  check(#R.ai(seat) == 0 and #R.teams(seat) == 1, "a seat adds no team")
  -- the roster tool repeats it by name: it stays the absent player's, with or without that player's key
  lobby(mock, {A}, A, A)
  mock.frames(120)
  for _, m in ipairs{{name = "Away"}, {name = "Away", owner = tostring(key(B))}, {name = "Away", persona = "companion"}} do
    local nd, why = R.apply(doc, {mentats = {m, {name = "House X", level = 5}}})
    check(nd and nd.teams.ai[1].owner == key(B) and nd.teams.ai[2].owner == key(A), "kept: " .. tostring(why))
  end
  local moved2 = R.apply(doc, {mentats = {{name = "Away", owner = tostring(key(A))}}})
  check(moved2 and moved2.teams.ai[1].owner == key(A), "a given owner still moves it")
  -- a stale pick of a player who has left adds nothing
  local n = #ns.ST.doc().teams.ai
  check(R.add{persona = "companion", owner = key(B)} == false and #ns.ST.doc().teams.ai == n, "gone from the lobby")
  check(R.update(1, "owner", key(B)) == false and ns.ST.doc().teams.ai[1].owner == key(A), "nor moves one there")
  -- a Mentat added after the host chose another turn leaves it alone; another Phone player brings 120 s back
  lobby(mock, {A, B}, A, A)
  mock.frames(120)
  ns.ST.setField("TurnTime", 60000)
  check(R.add{owner = key(B)} and ns.ST.fieldState("TurnTime").value == 60000, "the host's turn stays")
  check(R.add{persona = "companion", owner = key(A)} and ns.ST.fieldState("TurnTime").value == 120000, "a new Phone player")
end

-- 13. a seat ahead of the Mentats (a hand-written document): a row edits and reports its own entry, not the seat's
do
  local wum, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {spawns = "safe", sides = {{1}}, ai = {
    {name = "Phone 1", persona = "companion", level = 1, seed = 1, worms = 4, seat = true},
    {name = "Stilgar", persona = "smuggler", level = 3, seed = 2, worms = 4, side = 1}}}}
  local ok, why, problems = ns.ST.commit(doc, "Seat first")
  check(ok, "committed: " .. tostring(why) .. " " .. dump(problems))
  check(R.describe(doc).mentats[1].side == "With You", "described: " .. R.describe(doc).mentats[1].side)
  openTab(mock, ns)
  check(openRow(mock, ns, 2) and H.press(mock, "team.out"), "Take out")
  local ai = ns.ST.doc().teams.ai
  check(#ai == 1 and ai[1].seat == true, "the Mentat went, the seat stayed")
  H.noErrors(mock, "seat first")
end

-- 14. "Play my own team from my phone": no team is added, one phone plays one team, and the rules go on
do
  local wum, mock, ns = H.load(base)
  local R = ns.ST.ROSTER
  openTab(mock, ns)
  local function ai() return (ns.ST.doc().teams or {}).ai or {} end
  check(R.add{persona = "smuggler"} and wum.rules.isActive(), "a change of the player's own makes it the next match")
  check(R.add{persona = "companion"} and wum.rules.isActive(), "a Phone player turns the rules on")
  check(R.setSide({ai = 2}, {human = 1}), "and plays with Team 1")
  wum.rules.active(false)
  mock.frame()
  check(H.drawn(mock, "THE NORMAL GAME"), "the page says when the match is not the next one")
  check(R.setOwn(true) and wum.rules.isActive(), "on")
  check(#ai() == 2 and ai()[1].persona == "smuggler" and ai()[2].seat == true and ai()[2].owner == nil, "the Phone player gave way: " .. dump(ai()))
  check(ns.ST.doc().teams.sides == nil and wum.rules.validate(ns.ST.doc()) == true, "valid, with no side left over")
  check(ns.ST.fieldState("TurnTime").value == 120000, "a 120 s turn")
  check(anywhere(mock, ns, "3 teams, 12 worms"), "no team added")
  check(anywhere(mock, ns, "Your team, from your phone"), "said which team")
  check(R.setOwn(true) and #ai() == 2, "twice is once")
  local nd = R.apply(ns.ST.doc(), {mentats = {{name = "House X", level = 5}}})
  check(nd and #nd.teams.ai == 2 and nd.teams.ai[2].seat == true, "the roster tool leaves it alone")
  check(ns.ST.rebase("sandtide/sandworms", "reset") and anywhere(mock, ns, "gives each team 3:00 for the whole match"), "a team clock is warned about")
  check(ns.ST.rebase("vanilla/FE.Scheme.Standard", "reset") and not anywhere(mock, ns, "for the whole match"), "only there")
  check(R.setOwn(false) and #ai() == 1 and not ai()[1].seat, "off")
  check(R.setOwn(true), "on again")
  lobby(mock, {A, B}, A, A)
  mock.frames(120)
  check(#ai() == 1 and not ai()[1].seat, "a lobby takes it out: " .. dump(ai()))
  check(R.setOwn(true) == false, "and it is for local games")
  H.noErrors(mock, "own team")
end

-- 15. the game started again: the draft is there, the switch is off; and what a match got from the game's own set-up
do
  local teams = {}
  local wum, mock, ns = H.load(function(w, m)
    base(w, m)
    m.rules.draft.teams = {spawns = "safe", ai = {{name = "Phone", persona = "companion", level = 1, seed = 1, worms = 4, seat = true}, {name = "House X", persona = "smuggler", level = 3, seed = 2, worms = 4}}}
    w.game.teams = function() return teams end
  end)
  local R = ns.ST.ROSTER
  mock.frames(60)
  check(H.drawn(mock, "Next: the normal game"), "the corner says what is next")
  local frozen, source = ns.U.copy(ns.ST.doc()), "draft"
  wum.rules.match = function() return frozen, "hash", source end
  ns.LOBBY.inMatch = function() return #teams > 0 end
  source, teams = "phone", {{slot = 0}, {slot = 1}, {slot = 2}, {slot = 3}}
  R.watchLocal()
  check(R.mismatch() == nil, "a match started on the phone says nothing about the set-up")
  teams = {}
  R.watchLocal()
  source, teams = "draft", {{slot = 0}, {slot = 1}}
  R.watchLocal()
  check(R.mismatch() == 1 and R.mismatchText():find("had one person's team from", 1, true), "one team came, two were expected")
  R.set("humans", 1)
  check(R.mismatch() == nil, "put right")
  H.noErrors(mock, "local")
end

H.finish("test_roster")
