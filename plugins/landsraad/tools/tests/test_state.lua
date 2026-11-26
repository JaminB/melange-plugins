-- ST (src/30_state.lua): the working document, re-base to another mode (Keep / Reset / Cancel), the undo stack of 50,
-- conflicts and external changes, presets, value texts.
local H = require("harness")
local check = H.check

local function edit(ns, scheme)
  local d = ns.U.copy(ns.ST.doc())
  d.scheme = d.scheme or {}
  for k, v in pairs(scheme) do d.scheme[k] = v end
  return ns.ST.commit(d, "edit")
end

-- 1. the starting document: the style the frontend picked
do
  local wum, mock, ns = H.load(function(w, m) m.rules.frontend = "FE.Scheme.Pro" end)
  check(ns.ST.modeId() == "vanilla/FE.Scheme.Pro", "starts on the frontend's style: " .. tostring(ns.ST.modeId()))
  check(select(2, ns.ST.changes(ns.ST.doc())) == 0, "a fresh document has no changes")
  check(mock.rules.writes == 0, "nothing is written until the player changes something")
  local _, m2, n2 = H.load(function(w, m)
    m.rules.draft = {format = "melange-rules-1", mode = "kanly/kanly"}
    m.rules.rev = 4
  end)
  check(n2.ST.modeId() == "kanly/kanly" and n2.ST.rev() == 4, "an existing core draft is adopted")
end

-- 2. commit, counting, the draft in the core
do
  local wum, mock, ns = H.load()
  check(edit(ns, {TurnTime = 30000, WormHealth = 150}), "a valid edit commits")
  check(select(2, ns.ST.changes(ns.ST.doc())) == 2, "two changes")
  check(mock.rules.draft.scheme.TurnTime == 30000, "the core draft holds the edit")
  check(ns.ST.undoDepth() == 1, "one undo step")
  local ok, why = edit(ns, {TurnTime = 1})
  check(not ok and why == "invalid", "an out of range edit is refused: " .. tostring(why))
  check(ns.ST.doc().scheme.TurnTime == 30000, "a refused edit leaves the document alone")
  check(ns.ST.statusLine() and ns.ST.statusLine().kind == "error", "a refused edit sets an error status")
  check(ns.ST.undoDepth() == 1, "a refused edit is no undo step")
end

-- 3. undo and redo
do
  local wum, mock, ns = H.load()
  edit(ns, {TurnTime = 30000})
  edit(ns, {WormHealth = 150})
  check(ns.ST.undo(), "undo")
  check(ns.ST.doc().scheme.WormHealth == nil and ns.ST.doc().scheme.TurnTime == 30000, "undo restores the earlier document")
  check(mock.rules.draft.scheme.WormHealth == nil, "undo writes the core draft")
  check(ns.ST.redoDepth() == 1, "one redo step")
  check(ns.ST.redo() and ns.ST.doc().scheme.WormHealth == 150, "redo")
  ns.ST.undo()
  edit(ns, {Wins = 3})
  check(ns.ST.redoDepth() == 0, "a new edit empties the redo stack")
  check(ns.ST.undo() and ns.ST.undo() and not ns.ST.undo(), "undo stops at the start")
  check(next(ns.ST.doc().scheme or {}) == nil, "back at the start the document is clean")
end

-- 4. the undo stack holds 50
do
  local wum, mock, ns = H.load()
  for i = 1, 60 do edit(ns, {TurnTime = 10000 + i * 1000}) end
  check(ns.ST.undoDepth() == 50, "the stack is capped at 50: " .. ns.ST.undoDepth())
  local n = 0
  while ns.ST.undo() do n = n + 1 end
  check(n == 50, "50 steps back")
  check(ns.ST.doc().scheme.TurnTime == 20000, "the oldest step kept is the 10th edit: " .. tostring(ns.ST.doc().scheme.TurnTime))
  check(ns.ST.redoDepth() == 50, "and 50 steps forward")
end

-- 5. re-base: a clean draft switches at once; one with changes asks
do
  local wum, mock, ns = H.load()
  check(ns.ST.pickMode("vanilla/FE.Scheme.Standard") == "same", "the same mode is a no-op")
  check(ns.ST.pickMode("kanly/kanly") == "done" and ns.ST.modeId() == "kanly/kanly", "a clean draft re-bases at once")
  edit(ns, {TurnTime = 30000})
  check(ns.ST.pickMode("sandtide/sandworms") == "ask", "changes ask first")
  local m = ns.SHELL.modal()
  check(m and m.mode == "sandtide/sandworms" and m.n == 1, "the modal knows the mode and the count")
  check(ns.ST.modeId() == "kanly/kanly", "nothing changed yet")
  ns.SHELL.answerModal("cancel")
  check(ns.ST.modeId() == "kanly/kanly" and ns.SHELL.modal() == nil, "Cancel keeps everything")
  ns.ST.pickMode("sandtide/sandworms")
  ns.SHELL.answerModal("keep")
  check(ns.ST.modeId() == "sandtide/sandworms" and ns.ST.doc().scheme.TurnTime == 30000, "Keep keeps the changes on the new mode")
  edit(ns, {WormHealth = 200})
  ns.ST.pickMode("kanly/kanly")
  ns.SHELL.answerModal("reset")
  check(ns.ST.modeId() == "kanly/kanly" and ns.ST.doc().scheme == nil, "Reset starts clean on the new mode")
  check(ns.ST.undo() and ns.ST.modeId() == "sandtide/sandworms" and ns.ST.doc().scheme.WormHealth == 200,
    "a re-base is undoable")
end

-- 6. Keep drops what the new mode locks, and says so
do
  local wum, mock, ns = H.load()
  edit(ns, {TurnTime = 30000, WormHealth = 150, Wins = 4})
  ns.ST.pickMode("kanly/kanly")
  ns.SHELL.answerModal("keep")
  check(ns.ST.modeId() == "kanly/kanly", "re-based on Kanly")
  check(ns.ST.doc().scheme.Wins == nil, "the locked Wins was dropped")
  check(ns.ST.doc().scheme.TurnTime == 30000 and ns.ST.doc().scheme.WormHealth == 150, "the rest stayed")
  local seen
  for _, t in ipairs(ns.MAIN.toasts()) do
    if t.text:find("Kept 2 of 3", 1, true) then seen = t end
  end
  check(seen ~= nil, "a toast says how many changes were kept")
end

-- 7. a conflict adopts the core's draft; an external change is adopted and undoable
do
  local wum, mock, ns = H.load()
  edit(ns, {TurnTime = 30000})
  mock.rules.draft = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard", scheme = {WormHealth = 120}}
  mock.rules.rev = mock.rules.rev + 1
  local ok, why = edit(ns, {Wins = 3})
  check(not ok and why == "conflict", "a stale baseRev conflicts")
  check(ns.ST.doc().scheme.WormHealth == 120 and ns.ST.doc().scheme.Wins == nil, "the core's draft was adopted")
  mock.rules.external({format = "melange-rules-1", mode = "kanly/kanly", scheme = {TurnTime = 20000}}, "MCP")
  mock.frames(3)
  check(ns.ST.modeId() == "kanly/kanly", "an external change is adopted")
  local toast
  for _, t in ipairs(ns.MAIN.toasts()) do
    if t.text == "Rules changed by MCP" then toast = t end
  end
  check(toast ~= nil and toast.actions and toast.actions[1][1] == "Undo", "a toast offers Undo")
  check(ns.ST.undo() and ns.ST.doc().scheme.WormHealth == 120, "Undo restores the draft from before")
end

-- 8. presets
do
  local wum, mock, ns = H.load()
  ns.ST.pickMode("sandtide/sandworms")
  check(ns.ST.loadBuiltin("quick"), "a built-in preset loads")
  check(ns.ST.doc().mods.sandtide.teamClockMs == 90000 and ns.ST.doc().name == "Quick sands", "its values and name")
  edit(ns, {TurnTime = 15000})
  check(ns.ST.revertPreset(), "Revert to preset reloads it")
  check(ns.ST.doc().scheme == nil and ns.ST.doc().mods.sandtide.teamClockMs == 90000, "and drops the edit")
  mock.rules.presets.fri = {name = "Friday", doc = {format = "melange-rules-1", mode = "kanly/kanly", scheme = {WormHealth = 80}}}
  check(ns.ST.loadPreset("fri") and ns.ST.modeId() == "kanly/kanly" and ns.ST.doc().name == "Friday", "a user preset loads")
  check(not ns.ST.loadPreset("nope"), "a missing preset fails with a status")
end

-- 9. value texts
do
  local wum, mock, ns = H.load()
  local ST = ns.ST
  check(ST.valueText({kind = "scheme", key = "TurnTime"}, 30000) == "30 s", "30000 ms is 30 s")
  check(ST.valueText({kind = "scheme", key = "RoundTime"}, 300000) == "5:00", "300000 ms is 5:00")
  check(ST.valueText({kind = "weapon", field = "ammo"}, -1) == "Inf" and ST.valueText({kind = "weapon", field = "ammo"}, 0) == "Off", "ammo")
  check(ST.valueText({kind = "weapon", field = "delay"}, 3) == "Turn 4" and ST.valueText({kind = "weapon", field = "delay"}, 0) == "Now", "delay")
  check(ST.changeText({kind = "scheme", key = "TurnTime", to = 30000}) == "Turn time 30 s", "a change text")
  check(ST.valueText({kind = "setting", mod = "sandtide", key = "teamClockMs"}, 90000) == "1:30", "a setting with a time unit")
  check(ST.valueText({kind = "scheme", key = "SuddenDeath"}, 1) == "Raise water", "an enum shows its option's label: "
    .. tostring(ST.valueText({kind = "scheme", key = "SuddenDeath"}, 1)))
  -- a problem's path is not repeated when the core's message already starts with it
  check(ST.problemText({{path = "scheme.TurnTime", message = "scheme.TurnTime outside 5000..300000"}})
    == "scheme.TurnTime outside 5000..300000", "no doubled path")
  check(ST.problemText({{path = "scheme.Bogus", message = "'Bogus' is not an editable game style field"}})
    == "scheme.Bogus: 'Bogus' is not an editable game style field", "the path leads a message without it")
end

H.finish("test_state")
