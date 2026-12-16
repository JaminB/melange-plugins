-- The worms of the teams (src/86_teams.lua: the document's `teams` member): "Worms each" on the main page (91_home), the list More
-- (92_team) with the worms by start order, safe places, the 16- and 32-worm limits, undo and merging, the lobby, a guest's
-- read-only view, and the survival of the member over another match.
local H = require("harness")
local check = H.check
local FORMAT = "melange-rules-1"

local function openTab(mock, ns)
  mock.rules.active = true
  mock.hotkey("F8")
  mock.frame()
  mock.frame()
end

-- presses a control of the page More, or of the main page, and comes back
local function press(mock, ns, id)
  local page = id:match("^(%a+)%.")
  if page == "more" then ns.SHELL.go("more") else ns.SHELL.home() end
  mock.frame()
  return H.press(mock, id)
end

-- is the text among the sentences under "Good to know"?
local function said(mock, ns, text)
  for _, l in ipairs(ns.ST.TEAMS.notes(ns.ST.view())) do if l:find(text, 1, true) then return l end end
  return nil
end
-- the line about n teams, as the lobby's own count or a match of n teams would have it
local function line(ns, n) return ns.ST.TEAMS.previewLine(ns.ST.view(), n) end

-- 1. offline: worms each, one team by start order, safe places, put back, undo
do
  local wum, mock, ns = H.load(function(w, m) m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"} end)
  openTab(mock, ns)
  local T = ns.ST.TEAMS
  check(H.drawn(mock, "Worms each") and H.drawn(mock, "2 teams, 8 worms"), "the main page counts them")
  check(ns.ST.doc().teams == nil and T.common(ns.ST.doc()) == 4, "no member to begin with; a local team brings 4")
  check(press(mock, ns, "home.worms.inc"), "worms each +")
  check(ns.ST.doc().teams and ns.ST.doc().teams.worms == 5 and ns.ST.doc().teams.spawns == "safe", "5, in safe places")
  check(mock.rules.draft.teams.worms == 5, "the core got it")
  for _ = 1, 5 do mock.frames(120); press(mock, ns, "home.worms.inc") end
  check(ns.ST.doc().teams.worms == 8, "8 is the most")
  local w0 = mock.rules.writes
  H.press(mock, "home.worms.inc")
  check(mock.rules.writes == w0, "no step past 8")
  -- one team by its place in the start order
  mock.frames(120)
  ns.SHELL.go("more") mock.frame()
  for _, n in ipairs{"First", "Second", "Third", "Fourth"} do check(H.drawn(mock, n), "a step for the " .. n) end
  check(H.press(mock, "more.w2.dec"), "second team -")
  local w = ns.ST.doc().teams.worms
  check(type(w) == "table" and w[1] == 8 and w[2] == 7 and w[3] == 8 and w[4] == 8, "8/7/8/8")
  ns.SHELL.home() mock.frame()
  check(H.drawn(mock, "mixed") and T.common(ns.ST.doc()) == nil, "the main page says mixed")
  check(H.press(mock, "home.worms.inc") and ns.ST.doc().teams.worms == 4, "and puts everybody on the same number again")
  -- safe places off keeps the counts
  mock.frames(120)
  ns.ST.commit({format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = 8, spawns = "safe"}}, "x")
  check(press(mock, ns, "more.safe.1"), "safe places off")
  check(ns.ST.doc().teams.spawns == "engine" and ns.ST.doc().teams.worms == 8, "counts kept")
  mock.frames(120)
  check(press(mock, ns, "more.safe.2") and ns.ST.doc().teams.spawns == "safe", "and on")
  -- put back
  check(press(mock, ns, "more.reset"), "Put back")
  local t = ns.ST.doc().teams
  check(t and t.worms == nil and t.spawns == "safe", "counts gone, safe places stay on")
  mock.frames(120)
  w0 = mock.rules.writes
  H.press(mock, "more.reset")
  check(mock.rules.writes == w0, "nothing to put back any more")
  ns.ST.commit({format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = {3, 0, 0, 0}, spawns = "engine"}}, "x")
  check(press(mock, ns, "more.reset") and ns.ST.doc().teams == nil, "with both at their defaults the member is dropped")
  ns.ST.undo()
  check(ns.ST.doc().teams and ns.ST.doc().teams.worms[1] == 3, "undo brings the counts back")
  H.noErrors(mock, "host")
end

-- 2. merge: quick clicks on one row are one undo step, another row is another
do
  local wum, mock, ns = H.load(function(w, m) m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"} end)
  openTab(mock, ns)
  local d = ns.ST.undoDepth()
  ns.SHELL.go("more") mock.frame()
  H.press(mock, "more.w1.inc")
  H.press(mock, "more.w1.inc")
  check(ns.ST.undoDepth() == d + 1, "quick clicks join one step")
  H.press(mock, "more.w3.inc")
  check(ns.ST.undoDepth() == d + 2, "another row, another step")
  local w = ns.ST.doc().teams.worms
  check(w[1] == 6 and w[3] == 5, "values: " .. tostring(w[1]) .. "," .. tostring(w[3]))
end

-- 3. survives a mode switch, a reset to the mode and a built-in preset; the texts and counts of the new kind
do
  local wum, mock, ns = H.load(function(w, m)
    m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = {4, 4, 0, 0}, spawns = "safe"}}
  end)
  check(ns.ST.doc().teams ~= nil, "loaded with teams")
  check(ns.ST.rebase("kanly/kanly", "reset"), "rebase reset")
  check(ns.ST.doc().mode == "kanly/kanly" and ns.ST.doc().teams.worms[1] == 4, "reset-rebase keeps teams")
  check(ns.ST.rebase("vanilla/FE.Scheme.Pro", "keep"), "rebase keep")
  check(ns.ST.doc().teams.worms[2] == 4, "keep-rebase keeps teams")
  check(ns.ST.resetToMode(), "reset to mode")
  check(ns.ST.doc().teams and ns.ST.doc().teams.worms[1] == 4, "reset to the mode keeps teams")
  check(ns.ST.rebase("sandtide/sandworms", "reset"), "to Sandworms")
  check(ns.ST.loadBuiltin("quick"), "built-in preset")
  check(ns.ST.doc().teams and ns.ST.doc().teams.worms[2] == 4, "loadBuiltin keeps teams")
  local list = ns.ST.changes(ns.ST.doc())
  local nteams = 0
  for _, c in ipairs(list) do if c.kind == "teams" then nteams = nteams + 1 end end
  check(nteams >= 3, "diff has teams changes: " .. nteams)
  local among = 0
  for _, c in ipairs((ns.ST.ruleChanges(ns.ST.doc()))) do if c.kind == "teams" then among = among + 1 end end
  check(among == 0, "who plays is not counted as a changed rule")
  check(ns.ST.labelText({kind = "teams", key = "worms.2"}) == "Team 2 worms", "label")
  check(ns.ST.valueText({kind = "teams", key = "worms.2"}, 6) == "6" and ns.ST.valueText({kind = "teams", key = "worms.2"}, nil) == "lobby", "value")
  check(ns.ST.labelText({kind = "teams", key = "spawns"}) == "Safe spawns" and ns.ST.valueText({kind = "teams", key = "spawns"}, "safe") == "On", "spawns text")
  local _, counts = ns.ST.condense(list)
  check(ns.ST.countsText(counts):find("team setting", 1, true), "countsText names team settings")
  -- prune (through a keep-rebase): a problem at a teams path drops that member only
  local nd = ns.U.copy(ns.ST.doc())
  nd.teams.worms = {4, 9, 0, 0}
  nd.scheme = {TurnTime = 30000}
  local valid, problems = wum.rules.validate(nd)
  check(valid == false and problems[1].path == "teams.worms[1]", "the mock flags teams.worms[1] (0-based, as the core)")
  -- the core reports a teams problem during a keep-rebase: only the member's bad part goes, the rest stays
  nd.teams = {worms = {4, 9, 0, 0}, spawns = "safe"}
  nd.scheme = {TurnTime = 30000}
  mock.rules.external(nd, "test")
  ns.ST.sync()
  check(ns.ST.rebase("vanilla/FE.Scheme.Standard", "keep"), "keep-rebase with a bad teams path")
  check(ns.ST.doc().teams and ns.ST.doc().teams.worms == nil and ns.ST.doc().teams.spawns == "safe", "worms pruned, spawns kept")
  check(ns.ST.doc().scheme and ns.ST.doc().scheme.TurnTime == 30000, "the scheme is untouched")
  H.noErrors(mock, "survive")
end

-- 4. the lobby: dimmed rows, no predicted names (the game deals the start order: gt-lw-net-pair saw it differ from the
--    name order), the preview for the known team count
do
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = 8}}
  local members = {{id = 1, name = "zed", owner = true, ack = "ok", host = true}, {id = 2, name = "Abe", self = true, me = true, ack = "ok"},
    {id = 3, name = "mia", ack = "ok"}}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.draft = doc
    m.rules.lobby(true, doc, members)
    m.setLobby{members = members, isHost = true, owner = "1"}
  end)
  mock.frames(30)
  openTab(mock, ns)
  local named = false
  for _, c in ipairs(mock.drawOf("hudText")) do
    if type(c.args[3]) == "string" and (c.args[3]:match("^predicted:")) then named = true end
  end
  check(H.drawn(mock, "zed") and H.drawn(mock, "mia") and not named, "the rows name the players, without a place in the start order")
  check(not H.drawn(mock, "8 worms"), "and no worms: who is first is not known yet")
  -- the host's own check on entering: 3 teams of 8 = 24 needs 32, written with no undo step
  check(said(mock, ns, "With 3 teams: 8/8/8 - 24 worms") and not said(mock, ns, "With 4 teams"), "the sentence for the three of the lobby")
  check(ns.ST.doc().teams.slots == 32 and ns.ST.undoDepth() == 0, "slots 32 for 3x8, no undo step")
  check(ns.ST.TEAMS.memberCount() == 3, "three members")
  check(said(mock, ns, "the game decides who is first, second and so on"), "said in a lobby")
  ns.SHELL.go("more") mock.frame()
  check(H.press(mock, "more.w4.dec"), "a step there works for the host too")
  H.noErrors(mock, "lobby")
end

-- 5. a peer sees the host's member, read-only
do
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = {6, 5, 0, 0}, spawns = "engine"}}
  local members = {{id = 1, name = "Host", owner = true, ack = "ok"}, {id = 2, name = "Peer", self = true, ack = "ok"}}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.lobby(false, doc, members)
    m.setLobby{members = members, isHost = false, owner = "1"}
  end)
  mock.frames(30)
  openTab(mock, ns)
  check(ns.ST.readonly(), "a peer")
  check(not H.region(mock, "home.worms.inc"), "no steps on the main page")
  local w0 = mock.rules.writes
  ns.SHELL.go("more") mock.frame()
  check(H.drawn(mock, "Safe places at the start"), "the list can be read")
  H.press(mock, "more.w1.inc")
  H.press(mock, "more.reset")
  H.press(mock, "more.safe.2")
  check(mock.rules.writes == w0 and ns.ST.view().teams.spawns == "engine", "no write from a peer")
  local ok, why = ns.ST.TEAMS.setAll(3)
  check(ok == false and why == "readonly", "setAll refused")
  H.noErrors(mock, "peer")
end

-- 6. an older core without teamPlan
do
  local wum, mock, ns = H.load(function(w, m) w.rules.teamPlan = nil end)
  openTab(mock, ns)
  check(H.drawn(mock, "WHO'S PLAYING") and not H.region(mock, "home.add"), "the page is there, without computer players")
  ns.SHELL.go("more") mock.frame()
  check(not H.region(mock, "more.takeover.1"), "and without what needs them")
  H.noErrors(mock, "gate")
end

-- 7. adversarial: rapid clicks are one undo step, undo and redo restore the exact document
do
  local wum, mock, ns = H.load(function(w, m) m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"} end)
  openTab(mock, ns)
  local before = ns.U.copy(ns.ST.doc())
  local d = ns.ST.undoDepth()
  ns.SHELL.go("more") mock.frame()
  for _ = 1, 4 do H.press(mock, "more.w2.inc") end
  for _ = 1, 3 do H.press(mock, "more.w2.dec") end
  check(ns.ST.undoDepth() == d + 1, "seven quick clicks up and down on one row: one step, depth " .. ns.ST.undoDepth())
  check(ns.ST.doc().teams.worms[2] == 5, "it ends at 5")
  check(ns.ST.undo() and ns.ST.doc().teams == nil, "one undo is back to no member")
  check(ns.U.copy(ns.ST.doc()).teams == before.teams, "the document is what it was")
  check(ns.ST.redo() and ns.ST.doc().teams.worms[2] == 5, "redo brings the end state")
  mock.frames(120)
  -- the all-teams row and a team row are different steps even when quick
  press(mock, ns, "home.worms.inc")
  press(mock, ns, "more.w1.inc")
  check(ns.ST.undoDepth() == d + 3, "all-teams then a team row: two steps")
  press(mock, ns, "more.safe.1")
  check(ns.ST.undoDepth() == d + 4 and ns.ST.doc().teams.spawns == "engine", "the switch is a step")
  H.noErrors(mock, "merge")
end

-- 8. adversarial: the core refuses (a 9, a fraction, a bad switch): the document, the core draft and the undo stack stay,
--    and the status line says why
do
  local wum, mock, ns = H.load(function(w, m)
    m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = {3, 0, 0, 0}, spawns = "safe"}}
  end)
  openTab(mock, ns)
  local base = ns.U.copy(ns.ST.doc())
  local rev, writes, depth = mock.rules.rev, mock.rules.writes, ns.ST.undoDepth()
  for _, bad in ipairs{{worms = 9, spawns = "safe"}, {worms = 4.5, spawns = "safe"}, {worms = {1, 2, 3, 4, 5}}, {worms = {-1}},
    {worms = 3, spawns = "fast"}, {worms = 3, extra = true}} do
    local nd = ns.U.copy(base)
    nd.teams = bad
    local ok, why, problems = ns.ST.commit(nd, "bad")
    check(ok == false and why == "invalid" and type(problems) == "table" and problems[1].path:find("^teams"), "refused: " .. require("mock_rules").dump(bad))
    check(ns.ST.doc().teams.worms[1] == 3 and ns.ST.undoDepth() == depth, "the working document and the undo stack are unchanged")
    check(mock.rules.draft.teams.worms[1] == 3 and mock.rules.rev == rev and mock.rules.writes == writes, "the core draft is unchanged")
    local st = ns.ST.statusLine()
    check(st and st.kind == "error" and tostring(st.text):find("teams", 1, true), "the status line names the problem: " .. tostring(st and st.text))
  end
  -- the UI cannot send a 9 at all: the stepper stops, and the setters clamp
  mock.frames(120)
  for _ = 1, 10 do mock.frames(120); press(mock, ns, "home.worms.inc") end
  check(ns.ST.doc().teams.worms == 8, "the all-teams stepper stops at 8")
  check(ns.ST.TEAMS.setAll(99) and ns.ST.doc().teams.worms == 8, "setAll clamps 99 to 8")
  mock.frames(120)
  check(ns.ST.TEAMS.setTeam(2, -5) and ns.ST.doc().teams.worms[2] == 0, "setTeam clamps below to lobby")
  mock.frames(120)
  check(ns.ST.TEAMS.setTeam(2, 9.4) and ns.ST.doc().teams.worms[2] == 8, "setTeam clamps 9.4 to 8")
  check(ns.ST.statusLine() == nil, "a good change clears the error")
  -- the draft changed behind the plugin's back: the write is refused or applied on the new base, never half-applied
  local ext = ns.U.copy(mock.rules.draft)
  ext.teams = {worms = 2, spawns = "safe"}
  mock.rules.external(ext, "mcp")
  local ok = ns.ST.TEAMS.setAll(6)
  check(ok == false or ns.ST.doc().teams.worms == 6, "a stale write is refused or applied on the new base")
  H.noErrors(mock, "refusal")
end

-- 9. adversarial: the member survives a mode switch and a built-in preset; a core problem at an entry path (0-based,
--    "teams.worms[0]") prunes only the counts
do
  local wum, mock, ns = H.load(function(w, m)
    m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = {2, 3, 4, 5}, spawns = "engine"}}
  end)
  for _, id in ipairs{"kanly/kanly", "sandtide/sandworms", "vanilla/FE.Scheme.Pro", "vanilla/FE.Scheme.Standard"} do
    for _, how in ipairs{"keep", "reset"} do
      check(ns.ST.rebase(id, how), "rebase " .. id .. " " .. how)
      local t = ns.ST.doc().teams
      check(t and t.worms and t.worms[4] == 5 and t.spawns == "engine", "teams survive " .. id .. " " .. how)
      mock.frames(120)
    end
  end
  check(ns.ST.rebase("sandtide/sandworms", "reset") and ns.ST.loadBuiltin("quick") and ns.ST.doc().teams.worms[3] == 4, "built-in preset keeps teams")
  check(ns.ST.resetToMode() and ns.ST.doc().teams.spawns == "engine", "reset to the mode keeps teams")
  local nd = ns.U.copy(ns.ST.doc())
  nd.teams = {worms = {9, 3, 0, 0}, spawns = "engine"}
  nd.scheme = {TurnTime = 30000}
  local valid, probs = wum.rules.validate(nd)
  check(valid == false and probs[1].path == "teams.worms[0]", "the core names entry 0")
  mock.rules.external(nd, "test")
  ns.ST.sync()
  check(ns.ST.rebase("vanilla/FE.Scheme.Pro", "keep"), "keep-rebase over a bad entry 0")
  check(ns.ST.doc().teams and ns.ST.doc().teams.worms == nil and ns.ST.doc().teams.spawns == "engine", "the counts go, the switch stays")
  nd = ns.U.copy(ns.ST.doc())
  nd.teams = {worms = "lots", spawns = "engine"}
  mock.rules.external(nd, "test")
  ns.ST.sync()
  check(ns.ST.rebase("vanilla/FE.Scheme.Standard", "keep"), "keep-rebase over a string worms")
  check(ns.ST.doc().teams == nil or ns.ST.doc().teams.worms == nil, "the bad counts are gone")
  H.noErrors(mock, "survive 2")
end

-- 10. the lobby changes under the open tab: members join and leave
do
  local function mem(...)
    local out = {}
    for i, n in ipairs{...} do out[i] = {id = i, name = n, owner = i == 1, ack = "ok", me = i == 1, self = i == 1, host = i == 1} end
    return out
  end
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = 8}}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.draft = doc
    local ms = mem("b", "a")
    m.rules.lobby(true, doc, ms)
    m.setLobby{members = ms, isHost = true, owner = "1"}
  end)
  mock.frames(30)
  openTab(mock, ns)
  local function line(text) return said(mock, ns, text) end
  local function setMembers(ms)
    mock.rules.lobby(true, doc, ms)
    mock.setLobby{members = ms, isHost = true, owner = "1"}
    mock.frames(30)
  end
  check(line("With 2 teams: 8/8 (16 worms)") and not line("With 3 teams"), "two members: a 2-team preview")
  setMembers(mem("d", "c", "b", "a"))
  check(line("With 4 teams: 8/8/8/8 - 32 worms"), "four join: the preview follows (slots 32 written by the host)")
  check(ns.ST.doc().teams.slots == 32 and mock.rules.draft.teams.slots == 32, "four join: slots 32")
  check(not H.drawn(mock, "predicted:") and ns.ST.TEAMS.memberCount() == 4, "four members, no predicted names")
  setMembers(mem("f", "e", "d", "c", "b", "a"))
  check(line("With 4 teams: 8/8/8/8 - 32 worms"), "six members: capped at four teams")
  setMembers(mem("solo"))
  check(line("With 1 teams: 8 (8 worms)") or line("With 1 team: 8 (8 worms)"), "one member: one team of 8")
  setMembers({{id = 1, owner = true}, {id = 2, name = 7}, {id = 3, name = "Zed"}})
  H.noErrors(mock, "odd names")
  mock.setLobby(nil)
  mock.rules.lobbyTable = {inLobby = false}
  mock.frames(30)
  check(line("The teams start with 8, 8 worms, 16 in all"), "no lobby: what the two people here start with")
  check(not line("Online, the game"), "no lobby note outside a lobby")
  H.noErrors(mock, "lobby changes")
end

-- 11. the hit regions at layout scales 0.64 (80 % of the 0.8 floor), 1.5 and 1.3: inside the panel, not overlapping,
--     and a click lands
for _, case in ipairs{{{1440, 810}, 80, "small"}, {{2880, 1620}, 100, "1.5"}, {{1920, 1080}, 130, "1.3"}} do
  local win, ui, name = case[1], case[2], case[3]
  local wum, mock, ns = H.load(function(w, m)
    m.window = win
    m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"}
    w.config.set("uiScale", ui)
  end)
  mock.frames(30)
  openTab(mock, ns)
  local sc = ns.SHELL.scale()
  local px0, py0, px1, py1 = ns.SHELL.rect(sc)
  local regs = {}
  for _, r in ipairs(mock.regions()) do
    if type(r.id) == "string" and r.id:find("^home%.") then regs[#regs + 1] = r end
  end
  check(#regs >= 4, name .. " (scale " .. sc .. "): teams controls exist: " .. #regs)
  for i, r in ipairs(regs) do
    check(r.x0 >= px0 - 1 and r.x1 <= px1 + 1 and r.y0 >= py0 - 1 and r.y1 <= py1 + 1, name .. ": " .. r.id .. " inside the panel")
    check(r.x1 > r.x0 and r.y1 > r.y0, name .. ": " .. r.id .. " has an area")
    for j = i + 1, #regs do
      local o = regs[j]
      -- a row lies under its own controls; nothing else may overlap
      local row = o.id:find(r.id, 1, true) == 1
      check(row or not (r.x0 < o.x1 - 0.01 and o.x0 < r.x1 - 0.01 and r.y0 < o.y1 - 0.01 and o.y0 < r.y1 - 0.01), name .. ": " .. r.id .. " and " .. o.id .. " do not overlap")
    end
  end
  check(H.press(mock, "home.worms.inc") and ns.ST.doc().teams and ns.ST.doc().teams.worms == 5, name .. ": the + button works")
  mock.frames(120)
  check(press(mock, ns, "more.safe.1") and ns.ST.doc().teams.spawns == "engine", name .. ": the switch works")
  H.noErrors(mock, "scale " .. name)
end

-- 9. 32 worms (Melange 0.20): the key is written by the host when the counts need it, never on a 16-only core, removed
--    again when they no longer do, and a peer only reads it
do
  local wum, mock, ns = H.load(function(w, m) m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"} end)
  openTab(mock, ns)
  local T = ns.ST.TEAMS
  check(T.cap32(), "the mock core holds 32")
  check(T.setAll(4) and ns.ST.doc().teams.slots == nil, "4x4 = 16: no key")
  check(T.setAll(8) and ns.ST.doc().teams.slots == 32, "4x8 = 32: the key is written")
  check(mock.rules.draft.teams.slots == 32, "the core got slots 32")
  check(line(ns, 4) == "With 4 teams: 8/8/8/8 - 32 worms (every player needs Melange 0.20).", "preview 32 on a 32 core")
  check(said(mock, ns, "holds up to 32 worms"), "the note says 32")
  check(not said(mock, ns, "Players on Melange 0.19"), "no 0.19 warning outside a lobby")
  T.setAll(2)
  check(ns.ST.doc().teams.slots == nil and mock.rules.draft.teams.slots == nil, "2x4... 8 worms: the key is removed")
  T.setAll(8)
  check(ns.ST.doc().teams.slots == 32, "key back")
  T.setAll(4)
  check(ns.ST.doc().teams.slots == nil, "counts down to 16: the key is removed")
  -- an explicit list: a lobby team (0) counts as 6, the worst case: 8/8/0/0 = 28 needs it; 4/4/0/0 = 20 too;
  -- 2/2/0/0 = 16 does not; 8/8/1/1 = 18 does
  T.setTeam(1, 8); T.setTeam(2, 8); T.setTeam(3, 0); T.setTeam(4, 0)
  check(ns.ST.doc().teams.slots == 32, "8/8/0/0 = 8+8+6+6 = 28: key")
  T.setTeam(1, 2); T.setTeam(2, 2)
  check(ns.ST.doc().teams.slots == nil, "2/2/0/0 = 2+2+6+6 = 16: no key")
  T.setTeam(1, 3)
  check(ns.ST.doc().teams.slots == 32, "3/2/0/0 = 17: key")
  T.setTeam(1, 8); T.setTeam(2, 8); T.setTeam(3, 1); T.setTeam(4, 1)
  check(ns.ST.doc().teams.slots == 32, "8/8/1/1 = 18: key")
  check(ns.ST.labelText({kind = "teams", key = "slots"}) == "Worm limit" and ns.ST.valueText({kind = "teams", key = "slots"}, 32) == "32"
    and ns.ST.valueText({kind = "teams", key = "slots"}, nil) == "16", "label and value of slots")
  T.AUTO_SLOTS = false
  T.setAll(8)
  check(ns.ST.doc().teams.slots == nil, "the auto switch off: never written")
  H.noErrors(mock, "32 core")
end

-- 10. a 16-only core: no key, and 4x8 previews as 4/4/4/4
do
  local wum, mock, ns = H.load(function(w, m)
    m.rules.maxSlots = 16
    m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"}
  end)
  openTab(mock, ns)
  local T = ns.ST.TEAMS
  check(not T.cap32(), "a 16 core")
  check(T.setAll(8) and ns.ST.doc().teams.slots == nil and mock.rules.draft.teams.slots == nil, "no slots on a 16 core")
  check(line(ns, 4):find("With 4 teams: 4/4/4/4 (asked 8/8/8/8) - the game holds 16 worms", 1, true), "4x8 cut to 4/4/4/4")
  check(said(mock, ns, "holds up to 16 worms") and not said(mock, ns, "Melange 0.20"), "16 texts only")
  H.noErrors(mock, "16 core")
end

-- 11. the lobby: n teams decides the key (3 teams of 5 = 15 stays 16; 4 of 5 = 20 needs 32) and the warning shows
do
  local members = {{id = 1, name = "zed", owner = true, ack = "ok", host = true}, {id = 2, name = "Abe", self = true, me = true, ack = "ok"},
    {id = 3, name = "mia", ack = "ok"}}
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.draft = doc
    m.rules.lobby(true, doc, members)
    m.setLobby{members = members, isHost = true, owner = "1"}
  end)
  mock.frames(30)
  openTab(mock, ns)
  local T = ns.ST.TEAMS
  T.setAll(5)
  check(ns.ST.doc().teams.slots == nil, "3 teams of 5 = 15: no key")
  T.setAll(6)
  check(ns.ST.doc().teams.slots == 32, "3 teams of 6 = 18: key")
  check(said(mock, ns, "Players on Melange 0.19 or older can't start this match"), "the lobby warning")
  check(said(mock, ns, "With 3 teams: 6/6/6 - 18 worms (every player needs Melange 0.20)"), "preview of the lobby")
  H.noErrors(mock, "lobby 32")
end

-- 12. a peer reads slots 32 and writes nothing
do
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", teams = {worms = 8, spawns = "safe", slots = 32}}
  local members = {{id = 1, name = "Host", owner = true, ack = "ok"}, {id = 2, name = "Peer", self = true, ack = "ok"}}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.lobby(false, doc, members)
    m.setLobby{members = members, isHost = false, owner = "1"}
  end)
  mock.frames(30)
  openTab(mock, ns)
  local w0 = mock.rules.writes
  press(mock, ns, "more.w1.dec")
  check(mock.rules.writes == w0 and ns.ST.view().teams.slots == 32, "a peer writes nothing, the key stays")
  check(said(mock, ns, "Players on Melange 0.19 or older can't start this match"), "the peer sees the warning")
  H.noErrors(mock, "peer 32")
end

-- 13. the host keeps slots right for the lobby (owner decision 2026-12-03): recomputed when players join or leave and
--     when a start is held, through ST.amend (no undo step), and a lobby team counts as 6
do
  local function mem(n)
    local out = {}
    for i = 1, n do out[i] = {id = i, name = "p" .. i, owner = i == 1, ack = "ok", me = i == 1, self = i == 1, host = i == 1} end
    return out
  end
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.draft = doc
    m.rules.lobby(true, doc, mem(3))
    m.setLobby{members = mem(3), isHost = true, owner = "1"}
  end)
  mock.frames(30)
  openTab(mock, ns)
  local T = ns.ST.TEAMS
  local function setMembers(n)
    mock.rules.lobby(true, mock.rules.draft, mem(n))
    mock.setLobby{members = mem(n), isHost = true, owner = "1"}
    mock.frames(30)
  end
  T.setAll(5)
  check(ns.ST.doc().teams.worms == 5 and ns.ST.doc().teams.slots == nil, "3 teams of 5 = 15: no key")
  local depth, w0 = ns.ST.undoDepth(), mock.rules.writes
  setMembers(4)
  check(ns.ST.doc().teams.slots == 32 and mock.rules.draft.teams.slots == 32, "a 4th player joins: 20 = slots 32 in the draft")
  check(mock.rules.writes == w0 + 1, "one write for the join")
  check(ns.ST.undoDepth() == depth and ns.ST.redoDepth() == 0, "no undo entry for the recompute")
  check(ns.ST.doc().teams.worms == 5, "the counts are untouched")
  mock.frames(30)
  check(mock.rules.writes == w0 + 1, "no more writes while nothing changes")
  setMembers(3)
  check(ns.ST.doc().teams.slots == nil and mock.rules.draft.teams.slots == nil, "back to 3 players: the key goes")
  check(ns.ST.undoDepth() == depth, "still no undo entry")
  -- undo goes to the step before the last edit, then the host's check fixes the key for the lobby again
  setMembers(4)
  T.setAll(4)
  check(ns.ST.doc().teams.slots == nil, "4x4 = 16 in a 4-lobby: no key")
  check(ns.ST.undo(), "undo the 4")
  mock.frames(30)
  check(ns.ST.doc().teams.worms == 5 and ns.ST.doc().teams.slots == 32, "undo to 4x5 = 20 in a 4-lobby: the key is back")
  -- a start that the core holds asks again: a draft changed behind the panel's back (no lobby event) is corrected
  local nd = ns.U.copy(ns.ST.doc()); nd.teams.slots = nil
  mock.rules.external(nd, "test")
  mock.frames(30)
  check(ns.ST.doc().teams.slots == nil, "an external write is not corrected by itself")
  mock.rules.lobbyTable.heldFrames = 3
  mock.frames(30)
  check(ns.ST.doc().teams.slots == 32 and mock.rules.draft.teams.slots == 32, "a held start: the key is written again")
  -- 0 as 6: 8/8/0/0 in a 4-lobby = 28
  T.setAll(4)
  T.setTeam(1, 8); T.setTeam(2, 8); T.setTeam(3, 0); T.setTeam(4, 0)
  check(ns.ST.doc().teams.slots == 32, "8/8/0/0 with 4 players = 8+8+6+6 = 28: slots 32")
  check(said(mock, ns, "With 4 teams: 8/8/lobby/lobby - up to 28 worms (every player needs Melange 0.20)"), "preview: up to 28")
  check(said(mock, ns, "is counted as 6 worms"), "the lobby note")
  setMembers(2)
  check(ns.ST.doc().teams.slots == nil, "8/8 with 2 players = 16: no key")
  check(said(mock, ns, "With 2 teams: 8/8 (16 worms)") and not said(mock, ns, "is counted as"), "2 players: no lobby team counted")
  -- a peer never corrects
  mock.setLobby{members = mem(4), isHost = false, owner = "2"}
  mock.rules.lobbyTable.owner = false
  local w1 = mock.rules.writes
  mock.frames(30)
  check(mock.rules.writes == w1, "a peer writes nothing")
  H.noErrors(mock, "recompute")
end

-- 14. an offline draft (4 teams assumed) taken into a 2-player lobby: 5 each = 20 had the key, 10 drops it
do
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"}
  local wum, mock, ns = H.load(function(w, m) m.rules.draft = doc end)
  openTab(mock, ns)
  local T = ns.ST.TEAMS
  T.setAll(5)
  check(ns.ST.doc().teams.slots == 32, "offline 4x5 = 20: key")
  local depth = ns.ST.undoDepth()
  local ms = {{id = 1, name = "h", owner = true, ack = "ok", me = true, self = true}, {id = 2, name = "j", ack = "ok"}}
  mock.rules.lobby(true, mock.rules.draft, ms)
  mock.setLobby{members = ms, isHost = true, owner = "1"}
  mock.frames(30)
  check(ns.ST.doc().teams.slots == nil and mock.rules.draft.teams.slots == nil, "a 2-player lobby: 10 drops the key")
  check(ns.ST.undoDepth() == depth, "no undo entry")
  -- the switch off: never corrected
  T.AUTO_SLOTS = false
  local w0 = mock.rules.writes
  local ms4 = {ms[1], ms[2], {id = 3, name = "k", ack = "ok"}, {id = 4, name = "l", ack = "ok"}}
  mock.rules.lobby(true, mock.rules.draft, ms4)
  mock.setLobby{members = ms4, isHost = true, owner = "1"}
  mock.frames(30)
  check(mock.rules.writes == w0, "AUTO_SLOTS off: no recompute")
  H.noErrors(mock, "offline to lobby")
end

H.finish("test_teams")
