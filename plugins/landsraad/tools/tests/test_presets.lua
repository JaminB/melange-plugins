-- The saved matches (src/84_presets.lua) on the page Choose a match (src/93_match.lua): the list with validity, the question that
-- saves (with or without the players), use, rename, copy, delete (asks again), and one from the clipboard (checked, the errors
-- listed by path).
local H = require("harness")
local FORMAT = "melange-rules-1"

local function typeText(mock, text)
  for ch in text:gmatch(".") do mock.emitNow("melange.input.char", {text = ch}) end
  mock.frame()
  mock.frame()
end

local function setup(extra)
  local wum, mock, ns = H.load(function(w, m)
    m.rules.draft = {format = FORMAT, mode = "sandtide/sandworms", scheme = {TurnTime = 20000}}
    m.rules.active = true
    if extra then extra(w, m) end
  end)
  mock.hotkey("F8")
  mock.frame()
  ns.SHELL.selectTab("presets")
  mock.frame()
  return wum, mock, ns
end

-- one entry of the "Copy, rename..." list of a saved match
local COPY, RENAME, OVER, DELETE = 1, 2, 3, 4
local function more(mock, slug, what)
  H.press(mock, "match.s." .. slug .. ".more")
  mock.frame()
  local ok = H.press(mock, "match.s." .. slug .. ".more#" .. what)
  mock.frames(2)
  return ok
end

-- "Save this match" on the main page, a name, Save; the page with the list again
local function save(mock, ns, name, again)
  ns.SHELL.home()
  mock.frame()
  H.press(mock, "home.save")
  mock.frames(2)
  mock.emitNow("melange.input.key", {key = "A", down = true, ctrl = true, shift = false, alt = false})
  typeText(mock, name)
  H.press(mock, "shell.modal.save")
  mock.frame()
  if again then
    H.check(H.drawn(mock, "Save over it") ~= nil, "it asks before it writes over " .. name)
    again()
    H.press(mock, "shell.modal.save")
    mock.frame()
  end
  ns.SHELL.go("match")
  mock.frame()
end

local function names(mock)
  local out = {}
  for slug in pairs(mock.rules.presets) do out[#out + 1] = slug end
  table.sort(out)
  return table.concat(out, ",")
end

-- 1. empty, save, save over it, use
do
  local wum, mock, ns = setup()
  H.check(H.drawn(mock, "Nothing saved yet."), "an empty list says so")
  -- an empty name cannot be saved
  ns.SHELL.home() mock.frame()
  H.press(mock, "home.save") mock.frames(2)
  H.check(H.drawn(mock, "Save this match") and ns.W.focused() ~= nil, "the question, ready to type a name")
  mock.emitNow("melange.input.key", {key = "A", down = true, ctrl = true, shift = false, alt = false})
  mock.emitNow("melange.input.key", {key = "BACKSPACE", down = true, ctrl = false, shift = false, alt = false})
  mock.frames(2)
  H.press(mock, "shell.modal.save")
  H.check(#mock.rules.presetsLog == 0 and ns.SHELL.modal() ~= nil, "a name is needed")
  ns.SHELL.answerModal("cancel")
  save(mock, ns, "ld-test-a")
  H.check(names(mock) == "ld-test-a", "saved ld-test-a: " .. names(mock))
  H.check(H.drawn(mock, "ld-test-a") and H.drawn(mock, "In use"), "listed and marked as the one in use")
  H.check(H.drawn(mock, "Sandworms, 1 change"), "the match and its changes")
  H.check(ns.ST.preset and ns.ST.preset.slug == "ld-test-a", "remembered")
  -- change it and save over it: asked first
  ns.ST.commit({format = FORMAT, mode = "sandtide/sandworms", scheme = {TurnTime = 20000, WormHealth = 150}}, "x")
  save(mock, ns, "ld-test-a", function()
    H.check(mock.rules.presets["ld-test-a"].doc.scheme.WormHealth == nil, "the first press only asks")
  end)
  H.check(mock.rules.presets["ld-test-a"].doc.scheme.WormHealth == 150, "the second writes over it")
  -- another name, then delete the first (two steps)
  save(mock, ns, "ld-test-b")
  H.check(names(mock) == "ld-test-a,ld-test-b", "both saved: " .. names(mock))
  H.check(more(mock, "ld-test-a", DELETE), "Delete it")
  H.check(names(mock) == "ld-test-a,ld-test-b" and H.drawn(mock, "Yes, delete it"), "asks first")
  H.press(mock, "match.s.ld-test-a.sure")
  H.check(names(mock) == "ld-test-b", "the second press deleted a only: " .. names(mock))
  -- the question runs out
  mock.frame()
  more(mock, "ld-test-b", DELETE)
  mock.frames(400)
  H.check(not H.region(mock, "match.s.ld-test-b.sure") and names(mock) == "ld-test-b", "a question left alone goes away")
  -- Use it puts its rules in the draft
  ns.ST.commit({format = FORMAT, mode = "kanly/kanly"}, "x")
  mock.frame()
  H.press(mock, "match.s.ld-test-b.use")
  H.check(ns.ST.doc().mode == "sandtide/sandworms" and ns.ST.doc().scheme.WormHealth == 150 and ns.SHELL.tab == "home", "Use it, and back on the main page")
  H.noErrors(mock, "basic")
end

-- 2. "Save over it with the match on show" from the list asks too
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.presets["ld-test-a"] = {name = "ld-test-a", doc = {format = FORMAT, mode = "kanly/kanly"}}
  end)
  H.check(H.drawn(mock, "ld-test-a") and H.drawn(mock, "Rules only, no players"), "listed")
  H.check(more(mock, "ld-test-a", OVER) and ns.SHELL.modal() ~= nil, "the question")
  H.check(mock.rules.presets["ld-test-a"].doc.mode == "kanly/kanly", "not at once")
  H.press(mock, "shell.modal.save")
  H.check(mock.rules.presets["ld-test-a"].doc.mode == "sandtide/sandworms", "Save over it")
  H.noErrors(mock, "overwrite")
end

-- 3. another name, and a copy
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.presets["ld-test-a"] = {name = "ld-test-a", doc = {format = FORMAT, mode = "kanly/kanly"}}
  end)
  more(mock, "ld-test-a", COPY)
  H.check(names(mock) == "ld-test-a,ld-test-a-copy", "a copy: " .. names(mock))
  more(mock, "ld-test-a", COPY)
  H.check(names(mock) == "ld-test-a,ld-test-a-copy,ld-test-a-copy-2", "and again: " .. names(mock))
  more(mock, "ld-test-a", RENAME)
  H.check(ns.W.focused() ~= nil, "a name box with the keyboard")
  mock.emitNow("melange.input.key", {key = "A", down = true, ctrl = true, shift = false, alt = false})
  typeText(mock, "ld-test-z")
  H.press(mock, "match.s.ld-test-a.ok")
  H.check(mock.rules.presets["ld-test-z"] and not mock.rules.presets["ld-test-a"], "renamed: " .. names(mock))
  H.check(mock.rules.presets["ld-test-z"] and mock.rules.presets["ld-test-z"].name == "ld-test-z", "with its display name")
  -- cancel leaves it
  mock.frame()
  more(mock, "ld-test-z", RENAME)
  typeText(mock, "x")
  H.press(mock, "match.s.ld-test-z.cancel")
  H.check(mock.rules.presets["ld-test-z"] ~= nil, "Cancel keeps the name")
  H.noErrors(mock, "rename")
end

-- 4. Paste preset: invalid lists the path errors, valid is saved
do
  local wum, mock, ns = setup()
  H.press(mock, "match.paste")
  mock.frame()
  H.check(H.drawn(mock, "Press Ctrl+V"), "armed")
  mock.emitNow("melange.input.paste", {text = '{"format":"melange-rules-1","mode":"kanly/kanly","scheme":{"Wins":3,"Bogus":1}}'})
  mock.frame()
  H.check(names(mock) == "", "an invalid preset is not saved")
  H.check(H.drawn(mock, "not a match Landsraad can read"), "the message")
  H.check(H.drawn(mock, "locked by the mode"), "a path error is listed: " .. table.concat(ns.ST.PRESETS.message.lines, "; "))
  H.check(H.drawn(mock, "unknown field"), "all of them")
  -- not JSON at all
  mock.emitNow("melange.input.paste", {text = "hello there"})
  mock.frame()
  H.check(H.drawn(mock, "not valid JSON"), "text that is not JSON")
  -- valid, with its own name
  mock.emitNow("melange.input.paste", {text = '{"format":"melange-rules-1","mode":"kanly/kanly","name":"ld-test-p","scheme":{"TurnTime":20000}}'})
  mock.frame()
  H.check(names(mock) == "ld-test-p", "saved: " .. names(mock))
  mock.frame()
  H.check(H.drawn(mock, "Saved as \"ld-test-p\""), "says so")
  -- the same again gets a unique name
  mock.emitNow("melange.input.paste", {text = '{"format":"melange-rules-1","mode":"kanly/kanly","name":"ld-test-p"}'})
  mock.frame()
  H.check(names(mock) == "ld-test-p,ld-test-p-2", "unique: " .. names(mock))
  -- paste on another tab goes elsewhere (nothing saved)
  ns.SHELL.selectTab("rules")
  mock.emitNow("melange.input.paste", {text = '{"format":"melange-rules-1","mode":"kanly/kanly","name":"ld-test-q"}'})
  mock.frame()
  H.check(names(mock) == "ld-test-p,ld-test-p-2", "only the page with the list takes a paste")
  H.noErrors(mock, "paste")
end

-- 5. an invalid file is listed with its error and cannot be loaded
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.presets["bad-one"] = {name = "bad-one", doc = {format = FORMAT, mode = "kanly/kanly", scheme = {Wins = 4}}}
  end)
  H.check(H.drawn(mock, "Can't be read: ") and H.drawn(mock, "locked by the mode"), "the error shows")
  local w0 = mock.rules.writes
  H.press(mock, "match.s.bad-one.use")
  H.check(mock.rules.writes == w0, "an invalid preset does not load")
  H.noErrors(mock, "invalid")
end

-- 6. confirmDelete off: one click; search filters; the date
do
  local wum, mock, ns = setup(function(w, m)
    m.configValues.confirmDelete = false
    m.rules.presets["ld-test-a"] = {name = "ld-test-a", doc = {format = FORMAT, mode = "kanly/kanly"}, modified = 1700000000}
    m.rules.presets["other"] = {name = "other", doc = {format = FORMAT, mode = "kanly/kanly"}}
  end)
  H.check(H.drawn(mock, " Nov"), "a date")
  mock.emitNow("melange.input.key", {key = "F", down = true, ctrl = true, shift = false, alt = false})
  typeText(mock, "test")
  H.check(H.drawn(mock, "ld-test-a") and not H.drawn(mock, "other"), "search filters the list")
  mock.emitNow("melange.input.key", {key = "ESCAPE", down = true, ctrl = false, shift = false, alt = false})
  mock.frame()
  more(mock, "ld-test-a", DELETE)
  H.check(names(mock) == "other", "deleted at once when asking is off: " .. names(mock))
end

-- 7. a guest: the list is the host's business, but a copy of the host's match can be kept
do
  local doc = {format = FORMAT, mode = "sandtide/sandworms", scheme = {TurnTime = 20000}}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.lobby(false, doc, {{id = 1, name = "Host", ack = "ok"}, {id = 2, name = "Me", ack = "ok"}})
  end)
  mock.frames(20)
  mock.hotkey("F8")
  mock.frame()
  H.check(ns.ST.readonly() and H.drawn(mock, "Save a copy for yourself"), "a guest")
  H.press(mock, "home.save") mock.frames(2)
  mock.emitNow("melange.input.key", {key = "A", down = true, ctrl = true, shift = false, alt = false})
  typeText(mock, "ld-test-h")
  H.press(mock, "shell.modal.save")
  H.check(mock.rules.presets["ld-test-h"] and mock.rules.presets["ld-test-h"].doc.scheme.TurnTime == 20000, "the host's rules are kept")
  H.check(mock.rules.writes == 0 and ns.ST.preset == nil, "and nothing else changes")
  H.noErrors(mock, "peer")
end

-- 8. the worms come back with a saved match
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.draft = {format = FORMAT, mode = "sandtide/sandworms", teams = {worms = {8, 8}, spawns = "safe"}}
  end)
  save(mock, ns, "ld-test-t")
  local saved = mock.rules.presets["ld-test-t"]
  H.check(saved and saved.doc.teams and saved.doc.teams.worms[1] == 8 and saved.doc.teams.worms[2] == 8
    and saved.doc.teams.spawns == "safe", "saved with the worms")
  ns.ST.commit({format = FORMAT, mode = "sandtide/sandworms"}, "clear")
  mock.frame()
  H.press(mock, "match.s.ld-test-t.use")
  mock.frame()
  local t = ns.ST.view().teams
  H.check(t and t.worms[1] == 8 and t.worms[2] == 8 and t.spawns == "safe", "and back again")
  H.noErrors(mock, "teams preset")
end

-- 9. who plays comes back too: the people, their names, the computer players and the map; a match saved without them, or by an
--    older Landsraad, leaves the line-up as it is
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.v21 = true
    m.rules.startApi()
    w.json = require("ai_fakes").json
  end)
  local R, PRE, PLAY = ns.ST.ROSTER, ns.ST.PRESETS, ns.ST.PLAY
  R.addPerson()
  R.setName(3, "Alex")
  R.add{level = 6, persona = "smuggler"}
  PLAY.setMap{id = "dunes", title = "Dunes"}
  save(mock, ns, "Friday night")
  H.check(mock.rules.presets["friday-night"].doc.humans == nil, "the file holds nothing an older version would refuse")
  H.check(H.drawn(mock, "You, Player 2, Alex, 1 computer (Expert)"), "the list says who plays")
  H.check(PRE.saveAs("rules only", false, false) and mock.rules.presets["rules-only"].doc.teams.ai == nil, "and one without players")
  R.remove(1)
  R.removePerson(3)
  PLAY.setMap(nil)
  H.check(R.offlineHumans() == 2 and #R.ai(ns.ST.doc()) == 0, "another line-up meanwhile")
  H.check(PRE.load("friday-night"), "use it")
  H.check(R.offlineHumans() == 3 and R.defaultName(3, R.names()["3"]) == "Alex" and R.ai(ns.ST.doc())[1].level == 6 and PLAY.map().id == "dunes", "everybody is back")
  H.check(PRE.load("rules-only") and R.offlineHumans() == 3 and #R.ai(ns.ST.doc()) == 1, "the other leaves the line-up alone")
  -- saved as two people and nobody else: the computer player of now does not stay
  R.remove(1)
  H.check(PRE.saveAs("only us"), "saved without a computer player")
  R.add{}
  H.check(PRE.load("only-us") and #R.ai(ns.ST.doc()) == 0, "exactly who was saved")
  -- the record follows a new name and a copy, and goes with the file
  local _, copy = PRE.duplicate("friday-night")
  local function kept(slug)
    local d = mock.rules.presets[slug]
    return PLAY.savedPeople(slug, d and d.doc)
  end
  H.check(kept(copy).humans == 3, "a copy has them too")
  PRE.rename("friday-night", "Saturday")
  H.check(kept("saturday") and not kept("friday-night"), "renamed")
  PRE.delete("saturday")
  H.check(not kept("saturday") and not (wum.storage.get("saved.people") or {}).saturday, "deleted")
  H.noErrors(mock, "players")
end

H.finish("test_presets")
