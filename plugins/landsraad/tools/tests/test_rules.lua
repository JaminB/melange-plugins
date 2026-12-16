-- The Rules tab (src/81_rules.lua): value texts with units, clamping and steps, the groups of the catalog, the
-- featured fields of a mode, locks, early-read fields, Objects as two toggles, reset, hover help, inline errors,
-- search, and the read-only view of a peer.
local H = require("harness")
local check = H.check

local FORMAT = "melange-rules-1"

local function open(setup)
  local wum, mock, ns = H.load(setup)
  mock.hotkey("F8")
  ns.SHELL.selectTab("rules")
  mock.frame()
  mock.frame()
  return wum, mock, ns
end

-- 1. units, clamping, steps (pure)
do
  local _, mock, ns = H.load()
  local ST = ns.ST
  local turn, round, hp = ST.field("TurnTime"), ST.field("RoundTime"), ST.field("WormHealth")
  check(ST.formatField(turn, 30000) == "30 s", "30000 ms is 30 s: " .. ST.formatField(turn, 30000))
  check(ST.formatField(round, 240000) == "4:00", "240000 ms is 4:00: " .. ST.formatField(round, 240000))
  check(ST.formatField(round, 90000) == "1:30", "90000 ms is 1:30")
  check(ST.formatField(hp, 150) == "150 hp", "150 is 150 hp")
  check(ST.formatField(ST.field("RandomCrateChancePerTurn"), 40) == "40%", "40 is 40%")
  check(ST.formatField(ST.field("MineFuse"), -1) == "Random", "a mine fuse of -1 is Random")
  check(ST.formatField(ST.field("SuddenDeath"), 1) == "Raise water", "an enum shows its label")
  check(ST.formatField(ST.field("AssistedShotLevel"), "AssistedShot.Pro") == "Pro", "a string enum shows its label")
  check(ST.formatField(ST.field("MineFactoryOn"), true) == "On", "a bool shows On")

  check(ST.clampField(turn, 1) == 5000 and ST.clampField(turn, 9e9) == 300000, "clamped to the range")
  check(ST.clampField(turn, 30400) == 30000 and ST.clampField(turn, 30600) == 31000, "snapped to the step grid")
  check(ST.clampField(hp, "x") == 1, "a non-number becomes the minimum")
  check(ST.clampField(ST.field("MineFuse"), -5) == -1, "below the minimum")

  check(ST.stepValue(turn, 45000, -1) == 40000, "45 s steps down to 40 s: " .. ST.stepValue(turn, 45000, -1))
  check(ST.stepValue(turn, 30000, 1) == 35000, "30 s steps up to 35 s")
  check(ST.stepValue(turn, 5000, -1) == 5000, "the minimum stays")
  check(ST.stepValue(turn, 300000, 1) == 300000, "the maximum stays")
  check(ST.stepValue(turn, 45000, 1, true) == 46000, "a fine step is the field's own")
  check(ST.stepValue(round, 300000, -1) == 285000, "a round time moves by 15 s: " .. ST.stepValue(round, 300000, -1))
  check(ST.stepValue(round, 900000, 1) == 960000, "and by a minute above ten")
  check(ST.stepValue(hp, 100, 1) == 110 and ST.stepValue(hp, 1, 1) == 10, "health by 10")
  check(ST.stepValue(hp, 1, -1) == 1, "health keeps its minimum")
  check(ST.stepValue(ST.field("MineFuse"), 0, -1) == -1, "a fuse steps down to Random")
end

-- 2. groups
do
  local _, mock, ns = H.load()
  local ST = ns.ST
  local gs = ST.ruleGroups("")
  local ids = {}
  for _, g in ipairs(gs) do ids[#ids + 1] = g.id end
  check(table.concat(ids, ",") == "time,worms,suddendeath,crates,objects,match", "groups in order, no Special: " .. table.concat(ids, ","))
  local obj
  for _, g in ipairs(gs) do if g.id == "objects" then obj = g end end
  local labels = {}
  for _, r in ipairs(obj.rows) do labels[#labels + 1] = r.label .. ":" .. r.kind end
  check(table.concat(labels, ",") == "Mines:bit,Oil drums:bit,Mine fuse:stepper,Mine factories:toggle",
    "Objects is two toggles: " .. table.concat(labels, ","))
  local q = ST.ruleGroups("health")
  local names = {}
  for _, g in ipairs(q) do for _, r in ipairs(g.rows) do names[#names + 1] = r.name end end
  table.sort(names)
  check(table.concat(names, ",") == "HealthInCrates,SuddenDeath,WormHealth",
    "search 'health' finds name and option label matches: " .. table.concat(names, ","))
  check(ST.ruleRowCount("zzz") == 0 and #ST.ruleGroups("zzz") == 0, "nothing matches")

  ST.pickMode("sandtide/sandworms")
  local f = ST.ruleGroups("")[1]
  check(f.id == "featured" and f.title == "Most used", "featured first: " .. tostring(f.title))
  check(f.rows[1].name == "SuddenDeath" and f.rows[2].name == "WormHealth", "the featured fields in the mode's order")
  local again = 0
  for _, g in ipairs(ST.ruleGroups("")) do for _, r in ipairs(g.rows) do if r.name == "WormHealth" then again = again + 1 end end end
  check(again == 1, "a featured field is not listed twice")
  ST.pickMode("kanly/kanly")
  check(ST.ruleGroups("")[1].rows[1].label == "Turn clock", "the mode's own label")
end

-- 3. the stepper edits the draft; one undo step per field; reset
do
  local wum, mock, ns = open()
  local ST = ns.ST
  check(H.drawn(mock, "45 s"), "Turn time shows 45 s")
  check(H.region(mock, "rules.TurnTime.dn") and H.region(mock, "rules.TurnTime.up"), "- and + claim regions")
  check(H.press(mock, "rules.TurnTime.dn"), "click -")
  check(ST.doc().scheme and ST.doc().scheme.TurnTime == 40000, "45 s -> 40 s")
  check(H.press(mock, "rules.TurnTime.dn") and H.press(mock, "rules.TurnTime.dn"), "two more")
  check(ST.doc().scheme.TurnTime == 30000, "30 s: " .. tostring(ST.doc().scheme.TurnTime))
  check(mock.rules.draft.scheme.TurnTime == 30000, "the core draft follows")
  check(ST.undoDepth() == 1, "one undo step for the run: " .. ST.undoDepth())
  mock.frame()
  check(H.drawn(mock, "30 s") and H.region(mock, "rules.TurnTime.reset"), "the value and the reset link show")
  check(H.press(mock, "rules.TurnTime.reset"), "reset")
  check(ST.doc().scheme == nil and select(2, ST.changes(ST.doc())) == 0, "back to the mode's value, no override left")
  -- stepping back to the mode's value also removes the override
  H.press(mock, "rules.TurnTime.dn")
  H.press(mock, "rules.TurnTime.up")
  check(ST.doc().scheme == nil, "equal to the mode's value is no override")
  -- the case in the task: 30 s, round 4:00, 150 hp, sudden death 1 health
  local function click(id, n) for _ = 1, n do H.press(mock, id) end end
  click("rules.TurnTime.dn", 3)
  mock.frames(200)  -- past the merge window
  click("rules.RoundTime.dn", 1)
  for _ = 1, 4 do
    if ST.doc().scheme.RoundTime and ST.doc().scheme.RoundTime <= 240000 then break end
    click("rules.RoundTime.dn", 1)
  end
  local d = ST.doc()
  check(d.scheme.TurnTime == 30000, "turn time 30 s")
  check(d.scheme.RoundTime >= 240000 and d.scheme.RoundTime < 300000, "round time moved down by 15 s steps: " .. tostring(d.scheme.RoundTime))
  click("rules.WormHealth.up", 5)
  check(ST.doc().scheme.WormHealth == 150, "worm health 150: " .. tostring(ST.doc().scheme.WormHealth))
  check(H.press(mock, "rules.SuddenDeath.o.1"), "sudden death: 1 health")
  H.noErrors(mock, "stepper")
end

-- 3b. the exact values through setField
do
  local _, mock, ns = open()
  local ST = ns.ST
  check(ST.setField("TurnTime", 30000) and ST.setField("RoundTime", 240000) and ST.setField("WormHealth", 150), "exact edits")
  check(ST.setField("SuddenDeath", 0), "sudden death 1 health (same as the mode: no override)")
  local s = ST.doc().scheme
  check(s.TurnTime == 30000 and s.RoundTime == 240000 and s.WormHealth == 150 and s.SuddenDeath == nil, "the draft holds the values")
  check(ST.setField("TurnTime", 31234) and ST.doc().scheme.TurnTime == 31000, "an off-grid value snaps")
  check(ST.setField("TurnTime", 1) and ST.doc().scheme.TurnTime == 5000, "and clamps")
end

-- 4. hold-repeat: a held button steps again after a pause, and the release does not step once more
do
  local _, mock, ns = open()
  local r = H.region(mock, "rules.WormHealth.up")
  local x, y = (r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2
  mock.cursorPos = {x, y}
  mock.emitNow("melange.input.mouse", {region = "rules.WormHealth.up", button = "left", down = true, x = x, y = y})
  mock.frame()
  check((ns.ST.doc().scheme or {}).WormHealth == nil, "pressed: nothing yet")
  mock.frames(40)       -- about 0.67 s
  local v = ns.ST.doc().scheme and ns.ST.doc().scheme.WormHealth
  check(v and v > 110, "held: it repeated: " .. tostring(v))
  mock.emitNow("melange.input.mouse", {region = "rules.WormHealth.up", button = "left", down = false, x = x, y = y})
  mock.frame()
  mock.frame()
  check(ns.ST.doc().scheme.WormHealth == v or ns.ST.doc().scheme.WormHealth == v + 10, "the release adds at most one more step")
  check(ns.ST.undoDepth() == 1, "a held run is one undo step")
end

-- 5. Objects as two toggles
do
  local _, mock, ns = open()
  local ST = ns.ST
  mock.frame()
  check(H.region(mock, "rules.Objects.1.t.1") and H.region(mock, "rules.Objects.2.t.1"), "two toggles")
  check(H.press(mock, "rules.Objects.1.t.1"), "mines off")
  check(ST.doc().scheme.Objects == 2, "mines off leaves the drums: " .. tostring(ST.doc().scheme.Objects))
  mock.frame()
  check(H.press(mock, "rules.Objects.2.t.1"), "drums off")
  check(ST.doc().scheme.Objects == 0, "none")
  mock.frame()
  check(H.press(mock, "rules.Objects.1.reset"), "reset the mines bit")
  check(ST.doc().scheme.Objects == 1, "mines back, drums still off: " .. tostring(ST.doc().scheme.Objects))
  mock.frame()
  check(H.press(mock, "rules.MineFactoryOn.t.2") and ST.doc().scheme.MineFactoryOn == true, "a bool toggle writes true")
end

-- 6. a segmented enum (string enum too)
do
  local _, mock, ns = open()
  mock.frames(2)
  local sc = ns.SHELL
  check(H.region(mock, "rules.SuddenDeath.o.2"), "the enum has a button per option")
  check(H.press(mock, "rules.SuddenDeath.o.2") and ns.ST.doc().scheme.SuddenDeath == 1, "Raise water")
  check(H.drawn(mock, "Raise water"), "its label shows")
end

-- 7. locks and early-read fields
do
  local _, mock, ns = open(function(w, m) m.rules.frontend = "FE.Scheme.Standard" end)
  local ST = ns.ST
  ST.pickMode("sandtide/sandworms")
  mock.frames(2)
  check(ST.lockOf("SuddenDeath") == 1, "Sandworms pins sudden death")
  check(not H.region(mock, "rules.SuddenDeath.o.1"), "a locked field has no controls")
  check(H.drawn(mock, "Raise water"), "it shows the pinned value")
  local ok, why = ST.setField("SuddenDeath", 0)
  check(ok == false and why == "locked", "and cannot be written: " .. tostring(why))
  check(ST.doc().scheme == nil, "the draft is untouched")
  -- Wins is read early: greyed, no stepper
  check(H.drawn(mock, "can't be changed yet"), "an early-read field says so")
  check(not H.region(mock, "rules.Wins.up"), "and has no stepper")
  local before = ST.doc()
  ST.setField("Wins", 3)
  check(true, "setField on an early-read field does not crash")
  H.noErrors(mock, "locks")
end

-- 8. hover help
do
  local _, mock, ns = open()
  local r = H.region(mock, "rules.WormHealth.row")
  mock.cursorPos = {r.x0 + 40, (r.y0 + r.y1) / 2}
  mock.frame()
  mock.frame()
  check(H.drawn(mock, "Starting health of every worm"), "hovering a row shows its help")
  mock.cursorPos = {5, 5}
  mock.frame()
  check(not H.drawn(mock, "Starting health of every worm"), "and the tooltip goes away")
end

-- 9. errors from an external edit show inline in red
do
  local _, mock, ns = open()
  mock.rules.external({format = FORMAT, mode = "vanilla/FE.Scheme.Standard", scheme = {TurnTime = 1000}}, "mcp")
  mock.frames(3)
  ns.ST.sync()
  mock.frames(2)
  check(H.drawn(mock, "out of range"), "the refusal shows under the row")
  H.noErrors(mock, "inline error")
end

-- 10. search and collapsing
do
  local _, mock, ns = H.load()
  mock.window = {1280, 400}
  mock.hotkey("F8")
  ns.SHELL.selectTab("rules")
  mock.frames(2)
  check(H.region(mock, "rules.group.time") and H.region(mock, "rules.TurnTime.dn"), "the Time group is open")
  H.press(mock, "rules.group.time")
  mock.frame()
  check(ns.ST.rulesCollapsed("time") and not H.region(mock, "rules.TurnTime.dn"), "a collapsed group hides its rows")
  H.press(mock, "rules.group.time")
  mock.frame()
  check(H.region(mock, "rules.TurnTime.dn"), "and opens again")
  ns.SHELL.setQuery("health")
  mock.frames(2)
  check(H.region(mock, "rules.WormHealth.up") and not H.region(mock, "rules.TurnTime.dn"), "search filters the rows")
  ns.SHELL.setQuery("")
  mock.frame()
  -- the wheel scrolls the body
  local before = H.region(mock, "rules.TurnTime.dn").y0
  mock.emitNow("melange.input.wheel", {region = "rules.body", delta = -3})
  mock.frames(2)
  local after = H.region(mock, "rules.TurnTime.dn")
  check(after == nil or after.y0 < before, "the wheel scrolls the body")
end

-- 11. a peer sees the host's rules read-only
do
  local doc = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard", scheme = {TurnTime = 30000}}
  local members = {{id = "1", name = "Host", ack = "ok"}, {id = "2", name = "Me", ack = "ok"}}
  local _, mock, ns = open(function(w, m) m.rules.lobby(false, doc, members) end)
  mock.frames(2)
  check(H.drawn(mock, "30 s"), "the host's value shows")
  local r = H.region(mock, "rules.TurnTime.dn")
  if r then
    local before = mock.rules.writes
    H.press(mock, "rules.TurnTime.dn")
    check(mock.rules.writes == before, "a click on a disabled button writes nothing")
  end
  check(not H.region(mock, "rules.TurnTime.reset"), "no reset links for a peer")
  check(ns.ST.setField("TurnTime", 20000) == false, "setField refuses")
  H.noErrors(mock, "peer")
end

if H.fails > 0 then
  io.stderr:write("test_rules: " .. H.fails .. " check(s) failed\n")
  os.exit(1)
end
print("test_rules: all checks passed")
