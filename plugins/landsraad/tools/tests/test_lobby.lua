-- SHELL cards, tabs, search, footer, modal; LOBBY peer view, toasts, pill; the match card.
local H = require("harness")
local check = H.check

local FORMAT = "melange-rules-1"
local MEMBERS = {{id = 1, name = "Host", owner = true, ack = "ok"}, {id = 2, name = "Peer", self = true, ack = "ok"}}

local function key(mock, name, extra)
  local p = {key = name, down = true, ["repeat"] = false, ctrl = false, shift = false, alt = false}
  for k, v in pairs(extra or {}) do p[k] = v end
  mock.emitNow("melange.input.key", p)
  mock.frame()
end

local function open(mock)
  mock.hotkey("F8")
  mock.frame()
end

-- 1. the host's panel: the normal game first, the match page, the question, undo, put back
do
  local wum, mock, ns = H.load()
  local S, ST = ns.SHELL, ns.ST
  open(mock)
  check(H.drawn(mock, "LANDSRAAD") and H.drawn(mock, "THE NORMAL GAME"), "nothing chosen yet: the normal game")
  check(H.region(mock, "home.play") and H.region(mock, "home.match") and not H.region(mock, "home.start"), "with two ways to a match")
  check(H.press(mock, "home.match") and S.tab == "match", "Choose a match")
  mock.frame()
  for _, t in ipairs{"NORMAL WORMS", "KANLY", "SANDWORMS"} do check(H.drawn(mock, t), "a card: " .. t) end
  check(H.drawn(mock, "Five minutes, then water.") and H.drawn(mock, "1 rule is fixed"), "a card says what it is and what is fixed")
  check(H.region(mock, "match.k1.v1") and H.region(mock, "match.k1.v2") and H.region(mock, "match.k3.v2"), "the versions stand on the cards")
  check(mock.rules.writes == 0 and mock.rules.active == false, "looking changes nothing")
  check(H.press(mock, "match.k1.v2") and ST.modeId() == "vanilla/FE.Scheme.Pro", "Pro")
  check(mock.rules.active == true and S.tab == "home", "it is the next match, and the page shows it")
  mock.frame()
  check(H.drawn(mock, "NORMAL WORMS") and H.drawn(mock, "Pro") and H.drawn(mock, "Nothing changed from the original."), "the match card")
  -- another match: without changes it switches at once
  S.go("match") mock.frame()
  check(H.press(mock, "match.k2.v1") and ST.modeId() == "kanly/kanly", "Kanly")
  check(mock.rules.draft and mock.rules.draft.mode == "kanly/kanly", "and the core draft follows")
  local d = ns.U.copy(ST.doc())
  d.scheme = {TurnTime = 30000}
  ST.commit(d, "edit")
  mock.frame()
  check(H.drawn(mock, "1 change: Turn time") and H.drawn(mock, "Turn clock") and H.drawn(mock, "30 s"), "the change, under the mode's own label")
  S.go("match") mock.frame()
  check(H.press(mock, "match.k3.v1"), "Sandworms")
  check(S.modal() ~= nil, "asks")
  mock.frame()
  check(H.drawn(mock, "Keep your change?") and H.drawn(mock, "Take it over to Sandworms"), "the question")
  check(H.region(mock, "shell.modal.keep") and H.region(mock, "shell.modal.reset") and H.region(mock, "shell.modal.cancel"), "Keep, Start fresh, Cancel")
  key(mock, "ESCAPE")
  check(S.modal() == nil and S.isOpen() and ST.modeId() == "kanly/kanly", "Esc cancels the question and keeps the panel")
  H.press(mock, "match.k3.v1")
  mock.frame()
  check(H.press(mock, "shell.modal.keep"), "Keep")
  check(ST.modeId() == "sandtide/sandworms" and ST.doc().scheme.TurnTime == 30000, "Keep keeps the changes")
  -- undo button and hotkeys
  mock.frame()
  check(H.press(mock, "shell.undo") and ST.modeId() == "kanly/kanly", "Undo went back to Kanly")
  key(mock, "Y", {ctrl = true})
  check(ST.modeId() == "sandtide/sandworms", "Ctrl+Y redoes")
  key(mock, "Z", {ctrl = true})
  check(ST.modeId() == "kanly/kanly", "Ctrl+Z undoes")
  S.home() mock.frame()
  check(H.press(mock, "home.putback") and select(2, ST.changes(ST.doc())) == 0, "Put back clears the changes")
  -- the switch, as two sentences
  mock.frame()
  check(H.press(mock, "home.normal") and mock.rules.active == false, "Play the normal game instead")
  mock.frame()
  check(H.drawn(mock, "THE NORMAL GAME") and ST.modeId() == "kanly/kanly", "the match is kept")
  check(H.press(mock, "home.play") and mock.rules.active == true, "Play this instead")
  H.noErrors(mock, "host panel")
end

-- 2. search: Ctrl+F focuses it; matches elsewhere are offered
do
  local wum, mock, ns = H.load()
  local d = ns.U.copy(ns.ST.doc())
  d.scheme = {TurnTime = 30000}
  d.weapons = {Bazooka = {ammo = 3}}
  ns.ST.commit(d, "edit")
  open(mock)
  key(mock, "F", {ctrl = true})
  check(ns.W.focused() ~= nil, "Ctrl+F focuses the search box")
  mock.emitNow("melange.input.char", {text = "b"})
  mock.emitNow("melange.input.char", {text = "a"})
  mock.emitNow("melange.input.char", {text = "z"})
  mock.frame()
  mock.frame()
  check(ns.SHELL.query() == "baz", "typing fills the query: " .. ns.SHELL.query())
  check(H.drawn(mock, "Nothing matches"), "the Rules tab has no match")
  check(H.drawn(mock, "1 match in Weapons"), "the hint offers the weapons")
  check(H.press(mock, "rules.hint"), "the hint is a link")
  check(ns.SHELL.tab == "weapons", "it jumps to Weapons")
  mock.frame()
  check(H.drawn(mock, "Ripper"), "the Bazooka cell shows (by its display name)")
  H.noErrors(mock, "search")
end

-- 3. a peer: read-only, highlights, toast within 2 s, the pill
do
  local doc = {format = FORMAT, mode = "sandtide/sandworms"}
  local wum, mock, ns = H.load(function(w, m) m.rules.lobby(false, doc, MEMBERS) end)
  mock.frames(30)
  check(ns.LOBBY.isPeer(), "this player is a peer")
  check(H.drawn(mock, "Next: Sandworms") and H.drawn(mock, "everybody agrees"), "the label names the match: " .. tostring(H.drawn(mock, "Next:")))
  check(H.region(mock, "lobby.pill"), "the pill is clickable")
  check(H.press(mock, "lobby.pill") and ns.SHELL.isOpen(), "clicking the pill opens the panel")
  mock.frame()
  check(H.drawn(mock, "The host sets the rules"), "the peer's header")
  check(not H.region(mock, "shell.undo"), "no Undo for a peer")
  -- nothing of the host's can be pressed
  local writes = mock.rules.writes
  for _, id in ipairs{"home.match", "home.putback", "home.normal", "home.start", "home.add", "home.q.TurnTime.inc"} do
    check(not H.press(mock, id), "a guest has no " .. id)
  end
  ns.SHELL.go("match") mock.frame()
  check(ns.SHELL.tab == "home", "and no page to choose a match")
  check(mock.rules.writes == writes and ns.ST.modeId() ~= "kanly/kanly" and ns.SHELL.modal() == nil and mock.rules.active == false,
    "disabled controls do nothing")
  check(ns.ST.viewMode() and ns.ST.viewMode().id == "sandtide/sandworms", "the host's mode is shown")
  check(ns.ST.commit({format = FORMAT, mode = "kanly/kanly"}, "x") == false, "a peer cannot commit")
  -- close, the host changes the rules: a toast within 2 s
  key(mock, "ESCAPE")
  check(not ns.SHELL.isOpen(), "closed")
  local t0 = mock.now
  local doc2 = {format = FORMAT, mode = "sandtide/sandworms", scheme = {TurnTime = 20000, WormHealth = 150}}
  mock.rules.lobby(false, doc2, MEMBERS)
  local seen
  for _ = 1, 150 do
    mock.frame()
    for _, t in ipairs(ns.MAIN.toasts()) do
      if t.text:find("Host changed", 1, true) then seen = t end
    end
    if seen then break end
  end
  check(seen ~= nil, "the host's edit shows a toast")
  check(mock.now - t0 <= 2, "within 2 s: " .. string.format("%.2f", mock.now - t0))
  check(seen and seen.text:find("Host changed 2 rules: Turn time 20 s, Worm health 150", 1, true), "its text: " .. tostring(seen and seen.text))
  check(seen and seen.actions and seen.actions[1][1] == "Show", "it offers Show")
  mock.frames(20)
  check(H.drawn(mock, "Host changed 2 rules"), "the toast is drawn")
  check(H.press(mock, "main.toast.1.1") and ns.SHELL.isOpen(), "Show opens the panel")
  mock.frame()
  check(ns.LOBBY.isNew("scheme.TurnTime") and ns.LOBBY.isNew("scheme.WormHealth"), "the changed rows are highlighted as new")
  check(H.drawn(mock, "Worm health") and ns.LOBBY.newCount() == 2, "two are new")
  -- after looking, they are no longer new
  key(mock, "ESCAPE")
  mock.frame()
  open(mock)
  check(not ns.LOBBY.isNew("scheme.TurnTime"), "seen changes are not new on the next look")
  -- the host switches the mode: the toast names the mode and the host's own changes, not every value it moved
  key(mock, "ESCAPE")
  local doc3 = {format = FORMAT, mode = "kanly/kanly", scheme = {TurnTime = 20000, WormHealth = 150}}
  mock.rules.lobby(false, doc3, MEMBERS)
  local switched
  for _ = 1, 150 do
    mock.frame()
    for _, t in ipairs(ns.MAIN.toasts()) do
      if t.text:find("Host switched", 1, true) then switched = t end
    end
    if switched then break end
  end
  check(switched and switched.text == "Host switched to Kanly (2 changes)", "a mode switch toast: " .. tostring(switched and switched.text))
  H.noErrors(mock, "peer")
end

-- 3b. a peer: the host's change of one team's worms is a toast, and the Teams tab is read-only
do
  local doc = {format = FORMAT, mode = "sandtide/sandworms", teams = {worms = {4, 4}, spawns = "safe"}}
  local wum, mock, ns = H.load(function(w, m) m.rules.lobby(false, doc, MEMBERS) end)
  mock.frames(30)
  check(ns.LOBBY.isPeer(), "a peer")
  mock.rules.lobby(false, {format = FORMAT, mode = "sandtide/sandworms", teams = {worms = {4, 6}, spawns = "safe"}}, MEMBERS)
  local seen
  for _ = 1, 150 do
    mock.frame()
    for _, t in ipairs(ns.MAIN.toasts()) do
      if t.text:find("Host changed", 1, true) then seen = t end
    end
    if seen then break end
  end
  check(seen and seen.text == "Host changed Team 2 worms: 4 to 6", "toast text: " .. tostring(seen and seen.text) .. " n=" .. #ns.MAIN.toasts())
  local w0 = mock.rules.writes
  mock.hotkey("F8")
  mock.frame()
  ns.SHELL.selectTab("teams")
  mock.frame()
  check(not H.region(mock, "home.worms.inc"), "no worm controls for a peer")
  H.press(mock, "home.more") mock.frames(12)
  check(ns.SHELL.tab == "more", "More opens for a peer, read only")
  H.press(mock, "more.w2.inc")
  check(mock.rules.writes == w0 and ns.ST.view().teams.worms[2] == 6, "the peer cannot change the teams")
  H.noErrors(mock, "peer teams")
end

-- 4. the pill shows the state: a member that has not agreed, a held start; no toast when peerToast is off
do
  local doc = {format = FORMAT, mode = "kanly/kanly"}
  local members = {{id = 1, owner = true, ack = "ok"}, {id = 2, self = true, ack = "ok"}, {id = 3, ack = "none"}}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.lobby(true, doc, members)
    m.configValues.peerToast = false
  end)
  mock.frames(30)
  check(ns.LOBBY.isOwner() and not ns.ST.readonly(), "the host edits")
  check(H.drawn(mock, "Next: Kanly") and ns.LOBBY.pillText():find("2 of 3", 1, true), "two of three agreed: " .. tostring(ns.LOBBY.pillText()))
  mock.rules.lobbyTable.holding = true
  mock.frames(30)
  check(select(2, ns.LOBBY.pillText()) == false, "a held start shows on the label: " .. tostring(ns.LOBBY.pillText()))
  H.noErrors(mock, "owner")
  local w2, m2, n2 = H.load(function(w, m) m.rules.lobby(false, doc, members); m.configValues.peerToast = false end)
  m2.frames(30)
  m2.rules.lobby(false, {format = FORMAT, mode = "kanly/kanly", scheme = {TurnTime = 20000}}, members)
  m2.frames(60)
  check(#n2.MAIN.toasts() == 0, "no toast when the setting is off")
end

-- 5. the label in the corner always says which match is next
do
  local wum, mock, ns = H.load()
  check(H.drawn(mock, "Next: the normal game"), "the normal game")
  ns.ST.pickMode("sandtide/sandworms")
  mock.frames(30)
  check(H.drawn(mock, "Next: Sandworms, 2 teams"), "a match: " .. tostring(H.drawn(mock, "Next:")))
  open(mock)
  check(H.drawn(mock, "Next: S") == nil, "no label under the open panel")
end

-- 6. in a match: the compact card, hidden on this machine's turn, no input taken
do
  local wum, mock, ns = H.load()
  mock.rules.matchDoc = {format = FORMAT, resolved = 1, mode = "sandtide/sandworms",
    scheme = {TurnTime = 30000, RoundTime = 300000, WormHealth = 150, SuddenDeath = 1},
    weapons = {Bazooka = {1, 5, 3}, Sheep = {0, 5, 0}, Dynamite = {1, 5, 1}}}
  mock.setTurn{team = 1, worm = 1, mine = false}
  mock.frames(3)
  mock.hotkey("F8")
  mock.frame()
  check(ns.SHELL.cardOpen() and not ns.SHELL.isOpen(), "F8 in a match opens the card, not the panel")
  check(H.drawn(mock, "SANDWORMS"), "the card names the mode")
  check(H.drawn(mock, "Turn time: 30 s") and H.drawn(mock, "Worm health: 150"), "key numbers")
  check(H.drawn(mock, "Dynamite: Turn 2") and H.drawn(mock, "Ripper: Turn 4"), "weapon delays")
  check(H.drawn(mock, "1 weapon off"), "the off count")
  check(#mock.regions() == 0 and not mock.focused(), "the card claims no region and no focus")
  mock.setTurn{team = 2, worm = 1, mine = true, index = 2}
  mock.frames(3)
  check(H.drawn(mock, "SANDWORMS") == nil, "hidden on this machine's turn")
  mock.setTurn{team = 1, worm = 2, mine = false, index = 3}
  mock.frames(3)
  check(H.drawn(mock, "SANDWORMS"), "back on the next opponent turn")
  mock.hotkey("F8")
  mock.frame()
  check(not ns.SHELL.cardOpen() and H.drawn(mock, "SANDWORMS") == nil, "F8 again hides it")
  H.noErrors(mock, "match card")
end

-- 6b. the menu scene has a demo match behind it: wum.game.turn() answers there, but it is no match
do
  local wum, mock, ns = H.load()
  mock.scene = "menu"
  mock.setTurn{team = 1, worm = 1, mine = false}
  mock.frames(3)
  mock.hotkey("F8")
  mock.frame()
  check(ns.SHELL.isOpen() and not ns.SHELL.cardOpen(), "F8 in the menu opens the panel, whatever runs behind it")
  mock.frames(3)
  check(ns.SHELL.isOpen(), "and the panel stays open")
end

-- 7. a match that starts under the open panel closes it
do
  local wum, mock, ns = H.load()
  open(mock)
  check(ns.SHELL.isOpen(), "open")
  mock.setTurn{team = 1, worm = 1, mine = false}
  mock.frames(3)
  check(not ns.SHELL.isOpen() and not mock.focused(), "closed when a match starts, focus released")
end

H.finish("test_lobby")
