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

-- 1. the host's panel: header, cards, tabs, footer
do
  local wum, mock, ns = H.load()
  open(mock)
  check(H.drawn(mock, "LANDSRAAD"), "the header says LANDSRAAD")
  check(H.drawn(mock, "No changes"), "the header counts the changes")
  for _, t in ipairs{"CLASSIC", "KANLY", "SANDWORMS"} do check(H.drawn(mock, t), "a mode card: " .. t) end
  check(H.drawn(mock, "Five minutes, then water."), "a card shows its blurb")
  check(H.drawn(mock, "MOD") and H.drawn(mock, "LOCKS 1"), "badges: content mod, locks")
  for _, t in ipairs{"Rules", "Weapons", "Mode"} do check(H.drawn(mock, t), "a tab: " .. t) end
  check(H.drawn(mock, "Reset to mode") and H.drawn(mock, "Revert to preset") and H.drawn(mock, "Use these rules: OFF"), "the footer")
  check(not H.region(mock, "shell.hint"), "no search hint without a query")
  -- the Classic card opens a popover of the vanilla styles
  check(H.press(mock, "shell.card.classic"), "the Classic card is there")
  check(ns.W.popoverOpen(), "it opens a popover")
  mock.frame()
  check(H.region(mock, "shell.classic#1") and H.region(mock, "shell.classic#2"), "listing Standard and Pro")
  check(H.press(mock, "shell.classic#2"), "pick Pro")
  check(ns.ST.modeId() == "vanilla/FE.Scheme.Pro", "Pro is the mode")
  -- a content mode: a clean draft switches at once
  check(H.press(mock, "shell.card.kanly/kanly") and ns.ST.modeId() == "kanly/kanly", "the Kanly card picks Kanly")
  check(mock.rules.draft and mock.rules.draft.mode == "kanly/kanly", "and the core draft follows")
  -- an edit shows in the header and the Rules tab; the modal asks on the next pick
  local d = ns.U.copy(ns.ST.doc())
  d.scheme = {TurnTime = 30000}
  ns.ST.commit(d, "edit")
  mock.frame()
  check(H.drawn(mock, "1 change"), "the header says 1 change")
  check(H.drawn(mock, "Turn clock") and H.drawn(mock, "30 s"), "the Rules tab shows the changed value under the mode's label")
  check(H.press(mock, "shell.card.sandtide/sandworms"), "the Sandworms card")
  check(ns.SHELL.modal() ~= nil, "asks")
  mock.frame()
  check(H.drawn(mock, "Keep your 1 change on top of Sandworms?"), "the modal text")
  check(H.region(mock, "shell.modal.keep") and H.region(mock, "shell.modal.reset") and H.region(mock, "shell.modal.cancel"), "Keep, Reset, Cancel")
  key(mock, "ESCAPE")
  check(ns.SHELL.modal() == nil and ns.SHELL.isOpen() and ns.ST.modeId() == "kanly/kanly", "Esc cancels the modal and keeps the panel")
  H.press(mock, "shell.card.sandtide/sandworms")
  mock.frame()
  check(H.press(mock, "shell.modal.keep"), "Keep")
  check(ns.ST.modeId() == "sandtide/sandworms" and ns.ST.doc().scheme.TurnTime == 30000, "Keep keeps the changes")
  -- undo button and hotkey
  mock.frame()
  check(H.press(mock, "shell.undo"), "Undo button")
  check(ns.ST.modeId() == "kanly/kanly", "undo went back to Kanly")
  key(mock, "Y", {ctrl = true})
  check(ns.ST.modeId() == "sandtide/sandworms", "Ctrl+Y redoes")
  key(mock, "Z", {ctrl = true})
  check(ns.ST.modeId() == "kanly/kanly", "Ctrl+Z undoes")
  -- the footer switch
  mock.frame()
  check(H.press(mock, "shell.active"), "Use these rules")
  check(mock.rules.active == true, "the switch is on in the core")
  mock.frame()
  check(H.drawn(mock, "Use these rules: ON"), "and says so")
  check(H.press(mock, "shell.reset") and select(2, ns.ST.changes(ns.ST.doc())) == 0, "Reset to mode clears the changes")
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
  check(H.drawn(mock, "1 match in Weapons"), "the hint offers the Weapons tab")
  check(H.press(mock, "shell.hint"), "the hint is a link")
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
  check(H.drawn(mock, "Rules: Sandworms") and H.drawn(mock, "Agreed 2/2"), "the pill reads Agreed 2/2: " .. tostring(H.drawn(mock, "Rules:")))
  check(H.region(mock, "lobby.pill"), "the pill is clickable")
  check(H.press(mock, "lobby.pill") and ns.SHELL.isOpen(), "clicking the pill opens the panel")
  mock.frame()
  check(H.drawn(mock, "HOST'S RULES (read-only)"), "the peer's header")
  check(not H.drawn(mock, "Preset:"), "no preset button for a peer")
  check(H.drawn(mock, "Agreed 2/2"), "the chip in the header")
  -- every control is disabled: a click on a card, undo, reset, the switch changes nothing
  local writes = mock.rules.writes
  H.press(mock, "shell.card.kanly/kanly")
  H.press(mock, "shell.undo")
  H.press(mock, "shell.reset")
  H.press(mock, "shell.active")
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
  check(H.drawn(mock, "(2 new)"), "the header counts them")
  -- after looking, they are no longer new
  key(mock, "ESCAPE")
  mock.frame()
  open(mock)
  check(not ns.LOBBY.isNew("scheme.TurnTime"), "seen changes are not new on the next look")
  check(H.drawn(mock, "Agreed 2/2"), "still agreed")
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
  H.press(mock, "teams.t2.inc")
  H.press(mock, "teams.all.inc")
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
  check(H.drawn(mock, "Agreed 2/3"), "two of three agreed: " .. tostring(H.drawn(mock, "Rules:")))
  mock.rules.lobbyTable.holding = true
  mock.frames(30)
  check(H.drawn(mock, "start held"), "a held start shows on the pill")
  H.noErrors(mock, "owner")
  local w2, m2, n2 = H.load(function(w, m) m.rules.lobby(false, doc, members); m.configValues.peerToast = false end)
  m2.frames(30)
  m2.rules.lobby(false, {format = FORMAT, mode = "kanly/kanly", scheme = {TurnTime = 20000}}, members)
  m2.frames(60)
  check(#n2.MAIN.toasts() == 0, "no toast when the setting is off")
end

-- 5. the local pill, and no pill when there is nothing to say
do
  local wum, mock, ns = H.load()
  check(H.drawn(mock, "Landsraad rules ON") == nil, "no pill while the switch is off")
  mock.rules.active = true
  ns.ST.pickMode("sandtide/sandworms")
  mock.frames(30)
  check(H.drawn(mock, "Landsraad rules ON: Sandworms"), "the local pill")
  open(mock)
  check(H.drawn(mock, "Landsraad rules ON") == nil, "no pill under the open panel")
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
  check(H.drawn(mock, "RULES: SANDWORMS"), "the card names the mode")
  check(H.drawn(mock, "Turn time: 30 s") and H.drawn(mock, "Worm health: 150"), "key numbers")
  check(H.drawn(mock, "Dynamite: Turn 2") and H.drawn(mock, "Ripper: Turn 4"), "weapon delays")
  check(H.drawn(mock, "1 weapon off"), "the off count")
  check(#mock.regions() == 0 and not mock.focused(), "the card claims no region and no focus")
  mock.setTurn{team = 2, worm = 1, mine = true, index = 2}
  mock.frames(3)
  check(H.drawn(mock, "RULES: SANDWORMS") == nil, "hidden on this machine's turn")
  mock.setTurn{team = 1, worm = 2, mine = false, index = 3}
  mock.frames(3)
  check(H.drawn(mock, "RULES: SANDWORMS"), "back on the next opponent turn")
  mock.hotkey("F8")
  mock.frame()
  check(not ns.SHELL.cardOpen() and H.drawn(mock, "RULES: SANDWORMS") == nil, "F8 again hides it")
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
