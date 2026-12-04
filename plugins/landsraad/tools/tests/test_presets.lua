-- The Presets tab (src/84_presets.lua): the list with validity, Save as, Save (asks again), Load, Rename, Duplicate,
-- Delete (asks again), Paste preset (validated, the path errors listed) and the folder path.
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
    if extra then extra(w, m) end
  end)
  mock.hotkey("F8")
  mock.frame()
  ns.SHELL.selectTab("presets")
  mock.frame()
  return wum, mock, ns
end

local function names(mock)
  local out = {}
  for slug in pairs(mock.rules.presets) do out[#out + 1] = slug end
  table.sort(out)
  return table.concat(out, ",")
end

-- 1. empty, the folder, Save as, Save (asks again), Load
do
  local wum, mock, ns = setup()
  H.check(H.drawn(mock, "No presets yet"), "an empty list says so")
  H.check(H.drawn(mock, "Folder: C:/Docs/Melange/rules/presets"), "the folder path is shown")
  H.check(not H.drawn(mock, "Overwrite?"), "no confirm yet")
  -- an empty name cannot be saved
  local before = #mock.rules.presetsLog
  H.press(mock, "presets.saveas")
  H.check(#mock.rules.presetsLog == before, "Save as needs a name")
  -- type a name and save
  H.press(mock, "presets.name")
  typeText(mock, "ld-test-a")
  H.press(mock, "presets.saveas")
  H.check(names(mock) == "ld-test-a", "saved ld-test-a: " .. names(mock))
  mock.frame()
  H.check(H.drawn(mock, "ld-test-a") and H.drawn(mock, "LOADED"), "listed and marked loaded")
  H.check(H.drawn(mock, "Sandworms | 1 change"), "mode and change count: " .. tostring(H.drawn(mock, "Sandworms |")))
  H.check(ns.ST.preset and ns.ST.preset.slug == "ld-test-a", "the loaded preset is remembered")
  H.check(H.drawn(mock, "Preset: ld-test-a"), "the header names the preset just saved: " .. tostring(H.drawn(mock, "Preset: ")))
  -- modify, then Save: it asks first
  ns.ST.commit({format = FORMAT, mode = "sandtide/sandworms", scheme = {TurnTime = 20000, WormHealth = 150}}, "x")
  mock.frame()
  H.press(mock, "presets.save")
  H.check(mock.rules.presets["ld-test-a"].doc.scheme.WormHealth == nil, "the first click only asks")
  mock.frame()
  H.check(H.drawn(mock, "Overwrite?"), "the button says Overwrite?")
  H.press(mock, "presets.save")
  H.check(mock.rules.presets["ld-test-a"].doc.scheme.WormHealth == 150, "the second click overwrites")
  -- Save as another name, then delete the first (two steps)
  H.press(mock, "presets.name")
  typeText(mock, "ld-test-b")
  H.press(mock, "presets.saveas")
  H.check(names(mock) == "ld-test-a,ld-test-b", "both saved: " .. names(mock))
  mock.frame()
  H.press(mock, "presets.r.ld-test-a.del")
  H.check(names(mock) == "ld-test-a,ld-test-b", "the first Delete click deletes nothing")
  mock.frame()
  H.check(H.drawn(mock, "Sure?"), "it asks")
  H.press(mock, "presets.r.ld-test-a.del")
  H.check(names(mock) == "ld-test-b", "the second click deleted a only: " .. names(mock))
  -- the confirm runs out
  mock.frame()
  H.press(mock, "presets.r.ld-test-b.del")
  mock.frames(400)
  H.press(mock, "presets.r.ld-test-b.del")
  H.check(names(mock) == "ld-test-b", "a late second click only asks again")
  -- Load b puts its rules in the draft
  mock.frame()
  ns.ST.commit({format = FORMAT, mode = "kanly/kanly"}, "x")
  mock.frame()
  H.press(mock, "presets.r.ld-test-b.load")
  H.check(ns.ST.doc().mode == "sandtide/sandworms" and ns.ST.doc().scheme.WormHealth == 150, "Load applies the preset")
  H.noErrors(mock, "basic")
end

-- 2. Save as over an existing name asks before it overwrites
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.presets["ld-test-a"] = {name = "ld-test-a", doc = {format = FORMAT, mode = "kanly/kanly"}}
  end)
  H.check(H.drawn(mock, "ld-test-a"), "listed")
  H.press(mock, "presets.name")
  typeText(mock, "LD-Test-A")
  H.press(mock, "presets.saveas")
  H.check(mock.rules.presets["ld-test-a"].doc.mode == "kanly/kanly", "not overwritten at once")
  mock.frame()
  H.check(H.drawn(mock, "exists"), "the message says it exists")
  H.check(H.drawn(mock, "Overwrite?"), "the button asks")
  H.press(mock, "presets.saveas")
  H.check(mock.rules.presets["ld-test-a"].doc.mode == "sandtide/sandworms", "the second click overwrites")
  H.noErrors(mock, "overwrite")
end

-- 3. Rename and Duplicate
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.presets["ld-test-a"] = {name = "ld-test-a", doc = {format = FORMAT, mode = "kanly/kanly"}}
  end)
  H.press(mock, "presets.r.ld-test-a.copy")
  H.check(names(mock) == "ld-test-a,ld-test-a-copy", "duplicate: " .. names(mock))
  mock.frame()
  H.press(mock, "presets.r.ld-test-a.copy")
  H.check(names(mock) == "ld-test-a,ld-test-a-copy,ld-test-a-copy-2", "and again: " .. names(mock))
  mock.frame()
  H.press(mock, "presets.r.ld-test-a.rename")
  mock.frame()
  H.check(ns.W.focused() ~= nil, "Rename focuses a name box")
  typeText(mock, "ld-test-z")
  H.press(mock, "presets.r.ld-test-a.ok")
  H.check(mock.rules.presets["ld-test-z"] and not mock.rules.presets["ld-test-a"], "renamed: " .. names(mock))
  H.check(mock.rules.presets["ld-test-z"] and mock.rules.presets["ld-test-z"].name == "ld-test-z", "with its display name")
  -- cancel leaves it
  mock.frame()
  H.press(mock, "presets.r.ld-test-z.rename")
  mock.frame()
  typeText(mock, "x")
  H.press(mock, "presets.r.ld-test-z.cancel")
  H.check(mock.rules.presets["ld-test-z"] ~= nil, "cancel keeps the name")
  H.noErrors(mock, "rename")
end

-- 4. Paste preset: invalid lists the path errors, valid is saved
do
  local wum, mock, ns = setup()
  H.press(mock, "presets.paste")
  H.check(H.drawn(mock, "Press Ctrl+V"), "armed")
  mock.emitNow("melange.input.paste", {text = '{"format":"melange-rules-1","mode":"kanly/kanly","scheme":{"Wins":3,"Bogus":1}}'})
  mock.frame()
  H.check(names(mock) == "", "an invalid preset is not saved")
  H.check(H.drawn(mock, "not a valid preset"), "the message")
  H.check(H.drawn(mock, "scheme.Wins: locked by the mode"), "a path error is listed")
  H.check(H.drawn(mock, "scheme.Bogus: unknown field"), "all of them")
  -- not JSON at all
  mock.emitNow("melange.input.paste", {text = "hello there"})
  mock.frame()
  H.check(H.drawn(mock, "format: not valid JSON"), "text that is not JSON")
  -- valid, with its own name
  mock.emitNow("melange.input.paste", {text = '{"format":"melange-rules-1","mode":"kanly/kanly","name":"ld-test-p","scheme":{"TurnTime":20000}}'})
  mock.frame()
  H.check(names(mock) == "ld-test-p", "saved: " .. names(mock))
  mock.frame()
  H.check(H.drawn(mock, "Pasted preset saved as"), "says so")
  -- the same again gets a unique name
  mock.emitNow("melange.input.paste", {text = '{"format":"melange-rules-1","mode":"kanly/kanly","name":"ld-test-p"}'})
  mock.frame()
  H.check(names(mock) == "ld-test-p,ld-test-p-2", "unique: " .. names(mock))
  -- paste on another tab goes elsewhere (nothing saved)
  ns.SHELL.selectTab("rules")
  mock.emitNow("melange.input.paste", {text = '{"format":"melange-rules-1","mode":"kanly/kanly","name":"ld-test-q"}'})
  mock.frame()
  H.check(names(mock) == "ld-test-p,ld-test-p-2", "only the Presets tab takes a paste")
  H.noErrors(mock, "paste")
end

-- 5. an invalid file is listed with its error and cannot be loaded
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.presets["bad-one"] = {name = "bad-one", doc = {format = FORMAT, mode = "kanly/kanly", scheme = {Wins = 4}}}
  end)
  H.check(H.drawn(mock, "Invalid: scheme.Wins: locked by the mode"), "the error shows")
  local w0 = mock.rules.writes
  H.press(mock, "presets.r.bad-one.load")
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
  H.check(H.drawn(mock, "2023-11-1"), "a date: " .. tostring(H.drawn(mock, "Kanly")))
  ns.SHELL.setQuery("test")
  mock.frame()
  H.check(H.drawn(mock, "ld-test-a") and not H.drawn(mock, "other"), "search filters the list")
  ns.SHELL.setQuery("")
  mock.frame()
  H.press(mock, "presets.r.ld-test-a.del")
  H.check(names(mock) == "other", "deleted at once when asking is off: " .. names(mock))
end

-- 7. a peer: Load is off, Save as keeps the host's rules
do
  local doc = {format = FORMAT, mode = "sandtide/sandworms", scheme = {TurnTime = 20000}}
  local wum, mock, ns = H.load(function(w, m)
    m.rules.lobby(false, doc, {{id = 1, name = "Host", ack = "ok"}, {id = 2, name = "Me", ack = "ok"}})
    m.rules.presets["ld-test-a"] = {name = "ld-test-a", doc = {format = FORMAT, mode = "kanly/kanly"}}
  end)
  mock.frames(20)
  mock.hotkey("F8")
  mock.frame()
  ns.SHELL.selectTab("presets")
  mock.frame()
  H.check(ns.ST.readonly(), "a peer")
  local w0 = mock.rules.writes
  H.press(mock, "presets.r.ld-test-a.load")
  H.check(mock.rules.writes == w0 and ns.ST.view().mode == "sandtide/sandworms", "Load does nothing on a peer")
  H.press(mock, "presets.name")
  typeText(mock, "ld-test-h")
  H.press(mock, "presets.saveas")
  H.check(mock.rules.presets["ld-test-h"] and mock.rules.presets["ld-test-h"].doc.scheme.TurnTime == 20000,
    "Save as stores the host's rules")
  H.noErrors(mock, "peer")
end

-- 8. a preset with teams saves and loads back
do
  local wum, mock, ns = setup(function(w, m)
    m.rules.draft = {format = FORMAT, mode = "sandtide/sandworms", teams = {worms = {8, 8}, spawns = "safe"}}
  end)
  H.press(mock, "presets.name")
  typeText(mock, "ld-test-t")
  H.press(mock, "presets.saveas")
  local saved = mock.rules.presets["ld-test-t"]
  H.check(saved and saved.doc.teams and saved.doc.teams.worms[1] == 8 and saved.doc.teams.worms[2] == 8
    and saved.doc.teams.spawns == "safe", "Save as keeps the teams member")
  ns.ST.commit({format = FORMAT, mode = "sandtide/sandworms"}, "clear")
  mock.frame()
  H.check(ns.ST.view().teams == nil, "the teams are gone")
  mock.frame()
  H.press(mock, "presets.r.ld-test-t.load")
  mock.frame()
  local t = ns.ST.view().teams
  H.check(t and t.worms[1] == 8 and t.worms[2] == 8 and t.spawns == "safe", "Load brings the teams back")
  H.noErrors(mock, "teams preset")
end

H.finish("test_presets")
