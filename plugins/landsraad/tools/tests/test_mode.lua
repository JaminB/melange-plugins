-- The Mode tab (src/83_mode.lua): match settings of the host (the mode's own and every mod's, with `when`), the
-- player settings of every active plugin through getFor/setFor, and the peer's read-only view of the first with the
-- second still editable.
local H = require("harness")
local FORMAT = "melange-rules-1"

local function openTab(mock, ns, tab)
  mock.hotkey("F8")
  mock.frame()
  ns.SHELL.selectTab(tab)
  mock.frames(12)
end

-- The Rules view scrolls: presses a control, or finds a text, wherever it is in the list.
local function seek(mock, id, text)
  mock.emitNow("melange.input.wheel", {region = "rules.body", delta = 100})
  mock.frames(2)
  for _ = 1, 20 do
    if id and H.region(mock, id) or text and H.drawn(mock, text) then return true end
    mock.emitNow("melange.input.wheel", {region = "rules.body", delta = -2})
    mock.frames(2)
  end
  return false
end

-- 1. the host: sections, rows, the stepper, reset, `when`, undo
do
  local wum, mock, ns = H.load(function(w, m) m.rules.draft = {format = FORMAT, mode = "sandtide/sandworms"} end)
  openTab(mock, ns, "mode")
  H.check(H.drawn(mock, "Sandworms") and H.region(mock, "rules.own"), "the match's own settings stand first; the player's own are one step away")
  H.check(H.drawn(mock, "Team clock") and H.drawn(mock, "3:00"), "the mode's setting at its default")
  H.check(H.drawn(mock, "How long each team's sand lasts."), "the help line")
  H.check(seek(mock, nil, "Clock size"), "a `when` setting shows while its condition holds")
  H.check(seek(mock, nil, "Slow curse"), "an enum shows its label")
  H.check(not H.drawn(mock, "Idle mod"), "a disabled plugin has no group")
  seek(mock, "mode.m.sandtide.teamClockMs.inc")
  -- the Team clock row exists once (the mode's setting is not repeated in the mod's group)
  local n = 0
  for _, c in ipairs(mock.drawOf("hudText")) do if c.args[3] == "Team clock" then n = n + 1 end end
  H.check(n == 1, "Team clock listed once, saw " .. n)
  -- stepper +: 180000 -> 195000 (step 15000)
  H.check(H.press(mock, "mode.m.sandtide.teamClockMs.inc"), "the + button exists")
  local d = ns.ST.doc()
  H.check(d.mods and d.mods.sandtide and d.mods.sandtide.teamClockMs == 195000, "the draft has 195000")
  H.check(mock.rules.draft.mods.sandtide.teamClockMs == 195000, "and the core got it")
  mock.frame()
  H.check(H.drawn(mock, "3:15"), "the value reads 3:15")
  -- a gold dot and a reset link: reset returns to the default and drops the key
  H.check(H.press(mock, "mode.m.sandtide.teamClockMs.reset"), "Reset appears for a changed value")
  d = ns.ST.doc()
  H.check(d.mods == nil, "reset drops the override and the empty tables")
  -- undo: quick clicks on one setting are one step, a later click is another
  mock.frames(120)
  local depth = ns.ST.undoDepth()
  H.press(mock, "mode.m.sandtide.teamClockMs.inc")
  H.press(mock, "mode.m.sandtide.teamClockMs.inc")
  H.check(ns.ST.undoDepth() == depth + 1, "quick clicks join one undo step")
  H.check(ns.ST.doc().mods.sandtide.teamClockMs == 210000, "both applied")
  mock.frames(120)
  H.press(mock, "mode.m.sandtide.teamClockMs.inc")
  H.check(ns.ST.undoDepth() == depth + 2, "a later click is a new step")
  ns.ST.undo()
  H.check(ns.ST.doc().mods.sandtide.teamClockMs == 210000, "undo goes back one step")
  -- limits: at max the + is disabled
  ns.ST.commit({format = FORMAT, mode = "sandtide/sandworms", mods = {sandtide = {teamClockMs = 600000}}}, "x")
  mock.frame()
  local w0 = mock.rules.writes
  H.press(mock, "mode.m.sandtide.teamClockMs.inc")
  H.check(mock.rules.writes == w0, "no step past the maximum")
  -- `when`: switching the clock off hides Clock size
  seek(mock, "mode.m.sandtide.showClock.1")
  H.check(H.press(mock, "mode.m.sandtide.showClock.1"), "Off for Show the clock")
  mock.frame()
  H.check(not H.drawn(mock, "Clock size"), "the dependent setting is hidden")
  H.check(ns.ST.doc().mods.sandtide.showClock == false, "the value is stored")
  -- a match bool set to false reads as false (it once fell through "and ... or" to the player value, the default)
  H.check(H.region(mock, "mode.m.sandtide.showClock.reset") ~= nil, "a false bool off its default offers Reset")
  H.press(mock, "mode.m.sandtide.showClock.2")
  mock.frame()
  H.check(H.drawn(mock, "Clock size"), "and back")
  H.check(ns.ST.doc().mods.sandtide.showClock == nil, "the default is not stored")
  H.noErrors(mock, "host")
end

-- 2. a mode without settings of its own still lists the mod's match settings; the search filters
do
  local wum, mock, ns = H.load(function(w, m) m.rules.draft = {format = FORMAT, mode = "vanilla/FE.Scheme.Standard"} end)
  openTab(mock, ns, "mode")
  H.check(H.drawn(mock, "Show the clock") and not H.drawn(mock, "Team clock"),
    "Standard lists the mod's match settings, but not those of another mode")
  ns.SHELL.setQuery("curse")
  mock.frame()
  H.check(H.drawn(mock, "Curse style") and not H.drawn(mock, "Team clock"), "search filters rows")
  H.check(ns.SHELL.tabList()[1] ~= nil, "tabs")
  H.noErrors(mock, "standard")
end

-- 3. player settings: getFor/setFor, enum segments, bool, the stepper, a failing write
do
  local wum, mock, ns = H.load()
  openTab(mock, ns, "mode")
  H.check(H.press(mock, "rules.own"), "a link goes to Your settings")
  mock.frame()
  H.check(H.drawn(mock, "Sandtide") and H.drawn(mock, "Bloodsand"), "a group per plugin with player settings")
  H.check(H.drawn(mock, "Amount") and H.drawn(mock, "Heavy"), "a setting with no label gets a readable name, an enum its options")
  -- Bloodsand amount: pick "Absurd"
  H.check(H.press(mock, "mode.p.bloodsand.amount.4"), "the Absurd segment")
  H.check(mock.modConfig["bloodsand/amount"] == "absurd", "setFor wrote the enum")
  mock.frame()
  H.check(ns.ST.MODE.getPlayer("bloodsand", {key = "amount", type = "enum", default = "heavy"}) == "absurd", "and it reads back")
  -- a bool
  H.check(H.press(mock, "mode.p.bloodsand.skin.1"), "Off for skin")
  H.check(mock.modConfig["bloodsand/skin"] == false, "a boolean")
  -- an int stepper: volume 60 -> 61
  H.check(H.press(mock, "mode.p.sandtide.volume.inc"), "the volume +")
  H.check(mock.modConfig["sandtide/volume"] == 61 and math.type(mock.modConfig["sandtide/volume"]) == "integer",
    "an integer went through")
  mock.frame()
  H.check(H.drawn(mock, "61"), "and shows")
  -- a refused write is a status line, not an error
  local before = mock.modConfig["sandtide/volume"]
  mock.modConfig["sandtide/volume"] = 100
  mock.frames(40)
  H.press(mock, "mode.p.sandtide.volume.inc")
  H.check(mock.modConfig["sandtide/volume"] == 100, "the maximum holds")
  H.check(ns.ST.MODE.setPlayer("nobody", {key = "x", type = "bool"}, true) == false, "an unknown mod is refused")
  H.check(ns.ST.statusLine() ~= nil, "with a status line")
  H.noErrors(mock, "player")
end

-- 4. a peer: the match settings are read-only, the player settings stay editable
do
  local doc = {format = FORMAT, mode = "sandtide/sandworms", mods = {sandtide = {teamClockMs = 90000}}}
  local wum, mock, ns = H.load(function(w, m) m.rules.lobby(false, doc, {{id = 1, name = "Host", ack = "ok"}, {id = 2, name = "Me", ack = "ok"}}) end)
  mock.frames(20)
  openTab(mock, ns, "mode")
  H.check(ns.ST.readonly(), "a peer")
  H.check(H.drawn(mock, "The host decides these rules.") or H.drawn(mock, "decides these rules"), "the foot says so")
  H.check(H.drawn(mock, "1:30"), "the host's value shows")
  local w0 = mock.rules.writes
  H.press(mock, "mode.m.sandtide.teamClockMs.inc")
  H.press(mock, "mode.m.sandtide.showClock.1")
  H.check(mock.rules.writes == w0 and ns.ST.view().mods.sandtide.teamClockMs == 90000, "match controls change nothing")
  H.check(H.press(mock, "rules.own"), "the link")
  mock.frame()
  H.check(H.press(mock, "mode.p.bloodsand.amount.1"), "your settings take clicks")
  H.check(mock.modConfig["bloodsand/amount"] == "off", "and write through setFor")
  H.noErrors(mock, "peer")
end

-- 5. long ids stay within the 64-byte region limit
do
  local wum, mock, ns = H.load()
  local id = ns.ST.MODE.shortId("a-very-long-mod-id-that-goes-on-and-on.and-a-very-long-setting-key-too")
  H.check(#id <= 30 and id ~= ns.ST.MODE.shortId("a-very-long-mod-id-that-goes-on-and-on.and-a-very-long-setting-key-two"), "cut and distinct")
end

H.finish("test_mode")
