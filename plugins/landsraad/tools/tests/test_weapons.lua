-- WPN (src/82_weapons.lua): reading and writing weapon values of a document, the steppers' arithmetic, filters and
-- search, the bulk actions, the keyboard, the cell editor, the grid (panel cells, only visible cells drawn), clones,
-- crate weights and the read-only peer view.
local H = require("harness")
local check = H.check

local function key(mock, name, extra)
  local p = {key = name, down = true, ["repeat"] = false, ctrl = false, shift = false, alt = false}
  for k, v in pairs(extra or {}) do p[k] = v end
  mock.emitNow("melange.input.key", p)
  mock.frame()
end

-- the rect of a stepper ("wpn.<Key>.a" ammo, ".d" delay, ".c" crate) drawn in the last frame, or nil
local NS = nil
local function stepRect(id)
  local k, f = id:match("^wpn%.(.+)%.([adc])$")
  local x0, y0, x1, y1 = NS.WPN.stepperRect(k, f)
  if not x0 then return nil end
  return {x0 = x0, y0 = y0, x1 = x1, y1 = y1}
end

-- a click on the left (dir < 0) or right third of a stepper, then a frame (the cell's mouse region takes it)
local function tap(mock, id, dir)
  local r = stepRect(id)
  if not r then return false end
  local x = dir < 0 and r.x0 + (r.x1 - r.x0) * 0.1 or r.x1 - (r.x1 - r.x0) * 0.1
  mock.click(x, (r.y0 + r.y1) / 2)
  mock.frame()
  return true
end

local function openWeapons(setup)
  local wum, mock, ns = H.load(setup)
  mock.hotkey("F8")
  mock.frame()
  ns.SHELL.selectTab("weapons")
  mock.frame()
  NS = ns
  return wum, mock, ns
end

local function row(ns, k) return ns.ST.weaponRows().byKey[k] end
local function w(mock, k, f)
  local d = mock.rules.draft
  return d and d.weapons and d.weapons[k] and d.weapons[k][f]
end

-- 1. values: effective, inherited, overrides dropped when equal to what is inherited
do
  local _, mock, ns = openWeapons()
  local WPN = ns.WPN
  local doc = {mode = "vanilla/FE.Scheme.Standard"}
  local baz = row(ns, "Bazooka")
  local a, c, d = WPN.effective(doc, baz)
  check(a == 5 and c == 8 and d == 0, "a row without overrides shows the mode's base")
  check(WPN.setValue(doc, baz, "ammo", 1) and doc.weapons.Bazooka.ammo == 1, "an override is written")
  check(WPN.setValue(doc, baz, "ammo", 5) and doc.weapons == nil, "a value equal to the base removes its override and the empty tables")
  doc.weapons = {["*"] = {delay = 2}}
  check(WPN.value(doc, baz, "delay") == 2, "the star entry applies")
  check(WPN.setValue(doc, baz, "delay", 0) and doc.weapons.Bazooka.delay == 0, "a value that differs from the star is kept")
  check(WPN.setValue(doc, baz, "delay", 2) and doc.weapons.Bazooka == nil and doc.weapons["*"].delay == 2,
    "a value equal to the star drops the named override")
  local mys = row(ns, "HealthMystery")
  check(not WPN.setValue(doc, mys, "ammo", 1), "a mystery takes no ammo")
  check(WPN.value(doc, mys, "ammo") == nil, "and has none")
  check(WPN.setValue(doc, mys, "crate", 10) and doc.weapons.HealthMystery.crate == 10, "but a crate weight")
  check(WPN.setValue(doc, baz, "ammo", 500) and doc.weapons.Bazooka.ammo == 99, "values clamp to the catalog range")
end

-- 2. the stepper arithmetic and texts
do
  local _, _, ns = openWeapons()
  local WPN = ns.WPN
  check(WPN.ammoUp(0) == 1 and WPN.ammoUp(8) == 9 and WPN.ammoUp(9) == -1 and WPN.ammoUp(-1) == -1, "ammo: 0..9 then infinite")
  check(WPN.ammoDown(-1) == 9 and WPN.ammoDown(1) == 0 and WPN.ammoDown(0) == 0 and WPN.ammoDown(12) == 9, "ammo down")
  check(WPN.ammoText(0) == "Off" and WPN.ammoText(-1) == "Inf" and WPN.ammoText(4) == "4", "ammo texts")
  check(WPN.delayText(0) == "Now" and WPN.delayText(1) == "Turn 2" and WPN.delayText(2) == "Turn 3", "delay: usable from turn Delay + 1")
end

-- 3. the grid mirrors the panel's cells and draws only what is in view
do
  local _, mock, ns = openWeapons()
  check(H.drawn(mock, "Ripper"), "the current name is drawn")
  do
    local r = H.region(mock, "wpn.cell.Bazooka")
    mock.cursorPos = {r.x0 + 20, r.y0 + 20}
    mock.frame()
    check(H.drawn(mock, "Bazooka: Fires a rocket."), "hovering a renamed cell names the vanilla weapon in the tooltip")
    mock.cursorPos = {5, 5}
    mock.frame()
  end
  local function cell(k) return H.region(mock, "wpn.cell." .. k) end
  local b, g, s3 = cell("Bazooka"), cell("Grenade"), cell("Sheep")
  check(b and g and s3, "cells have regions")
  if b and g and s3 then
    check(math.abs(b.y0 - g.y0) < 0.5 and g.x0 > b.x0 and s3.x0 > g.x0, "cells 0, 1 and 3 share row 0, left to right")
    local air = cell("Airstrike")
    check(air and air.y0 > b.y0 and math.abs(air.x0 - b.x0) < 0.5, "cell 6 sits under cell 0 (6 columns)")
  end
  check(H.drawn(mock, "Acid Spitter"), "a clone shows as a chip under its base")
  check(H.drawn(mock, "(shares)"), "the chip says it shares")
  check(cell("Teleport") == nil, "a cell below the viewport is not drawn and claims no region")
  check(ns.WPN.cellsDrawn() < 12, "only the visible cells are drawn: " .. ns.WPN.cellsDrawn())
  local before = #mock.drawCalls()
  check(before < 700, "a frame of the tab is a few hundred draw calls: " .. before)
  -- the wheel over a cell scrolls the grid
  local v = H.region(mock, "wpn.view")
  for _ = 1, 8 do
    mock.cursorPos = {(v.x0 + v.x1) / 2, (v.y0 + v.y1) / 2}
    mock.emitNow("melange.input.wheel", {region = "wpn.cell.Bazooka", delta = -1})
    mock.frame()
  end
  check(ns.WPN.scroll() > 0, "the wheel over a cell scrolls the grid")
  check(H.region(mock, "wpn.cell.Teleport") ~= nil, "Teleport is drawn once scrolled in")
  H.noErrors(mock, "grid")
end

-- 4. steppers by the mouse: Bazooka ammo 1 delay 0, Grenade off, HHG delay 2, Sheep infinite
do
  local _, mock, ns = openWeapons()
  for _ = 1, 4 do check(tap(mock, "wpn.Bazooka.a", -1), "Bazooka ammo -") end
  check(w(mock, "Bazooka", "ammo") == 1, "Bazooka ammo 1 is in the draft: " .. tostring(w(mock, "Bazooka", "ammo")))
  check(w(mock, "Bazooka", "delay") == nil, "Bazooka delay 0 is the base, not an override")
  for _ = 1, 10 do tap(mock, "wpn.Grenade.a", -1) end
  check(w(mock, "Grenade", "ammo") == 0, "Grenade off (from infinite, down to 9 and then 0)")
  check(tap(mock, "wpn.HolyHandGrenade.d", 1), "HHG delay +")
  check(w(mock, "HolyHandGrenade", "delay") == 2, "HHG delay 2 (base 1)")
  check(tap(mock, "wpn.Sheep.a", 1), "Sheep +")
  check(w(mock, "Sheep", "ammo") == 2, "Sheep ammo 2 differs from base 1")
  for _ = 1, 8 do tap(mock, "wpn.Sheep.a", 1) end
  check(w(mock, "Sheep", "ammo") == -1, "Sheep infinite")
  local n = select(2, ns.ST.changes(ns.ST.doc()))
  check(n == 4, "four changes in the draft: " .. n)
  check(H.drawn(mock, "Off") and H.drawn(mock, "From turn 3"), "the cells show Off and From turn 3")
  H.noErrors(mock, "steppers")
end

-- 5. a run of steps on one value is one undo step
do
  local _, mock, ns = openWeapons()
  for _ = 1, 3 do tap(mock, "wpn.Bazooka.a", -1) end
  check(ns.ST.undoDepth() == 1, "three steps on one value are one undo step: " .. ns.ST.undoDepth())
  tap(mock, "wpn.Sheep.a", -1)
  check(ns.ST.undoDepth() == 2, "another value starts a new step")
  check(ns.ST.undo() and w(mock, "Sheep", "ammo") == nil and w(mock, "Bazooka", "ammo") == 2, "undo goes back one value")
end

-- 6. the keyboard: arrows, +/-, [ ], 0, I
do
  local _, mock, ns = openWeapons()
  local WPN = ns.WPN
  check(WPN.selected() == "Bazooka", "the first cell is selected")
  key(mock, "RIGHT")
  check(WPN.selected() == "Grenade", "right moves to cell 1")
  key(mock, "RIGHT")
  check(WPN.selected() == "HolyHandGrenade", "cell 2")
  key(mock, "RIGHT")
  check(WPN.selected() == "Sheep", "cell 3")
  key(mock, "RIGHT")
  check(WPN.selected() == "Sheep", "cells 4 and 5 hold no weapon (a clone only): stays")
  key(mock, "DOWN")
  check(WPN.selected() == "Sheep", "nothing under cell 3 in the same column: stays")
  key(mock, "LEFT"); key(mock, "LEFT"); key(mock, "LEFT")
  check(WPN.selected() == "Bazooka", "left to cell 0")
  key(mock, "LEFT")
  check(WPN.selected() == "Bazooka", "left at the edge stays")
  key(mock, "DOWN")
  check(WPN.selected() == "Airstrike", "down goes to cell 6")
  key(mock, "UP")
  check(WPN.selected() == "Bazooka", "up goes back")
  key(mock, "MINUS")
  check(w(mock, "Bazooka", "ammo") == 4, "- lowers ammo")
  key(mock, "EQUALS", {shift = true})
  key(mock, "ADD")
  check(WPN.value(ns.ST.doc(), row(ns, "Bazooka"), "ammo") == 6, "two + from 4 is 6")
  key(mock, "I")
  check(w(mock, "Bazooka", "ammo") == -1, "I sets infinite")
  key(mock, "0")
  check(w(mock, "Bazooka", "ammo") == 0, "0 switches it off")
  key(mock, "RBRACKET"); key(mock, "RBRACKET")
  check(w(mock, "Bazooka", "delay") == 2, "] raises the delay")
  key(mock, "LBRACKET")
  check(w(mock, "Bazooka", "delay") == 1, "[ lowers it")
  key(mock, "PERIOD")
  check(w(mock, "Bazooka", "crate") == 9, ". raises the crate weight")
  key(mock, "F", {ctrl = true})
  mock.emitNow("melange.input.key", {key = "I", down = true, ctrl = false, shift = false, alt = false})
  mock.frame()
  check(w(mock, "Bazooka", "ammo") == 0, "with the search box focused the keys are text, not commands")
  H.noErrors(mock, "keyboard")
end

-- 7. the cell editor: exact numbers
do
  local _, mock, ns = openWeapons()
  local WPN = ns.WPN
  key(mock, "RETURN")
  check(WPN.editorOpen(), "Enter opens the editor")
  mock.frame()
  check(H.drawn(mock, "Shots (0 = off") and H.drawn(mock, "Available from turn"), "it asks for exact numbers")
  check(ns.W.focused() ~= nil, "the first box has the keyboard")
  mock.emitNow("melange.input.key", {key = "A", down = true, ctrl = true, shift = false, alt = false})
  mock.emitNow("melange.input.char", {text = "12"})
  mock.frame()
  mock.frame()
  local a = WPN.editorValues()
  check(a == 12, "typing sets ammo 12: " .. tostring(a))
  mock.emitNow("melange.input.key", {key = "RETURN", down = true, ctrl = false, shift = false, alt = false})
  mock.frame()
  mock.frame()
  check(not WPN.editorOpen() and w(mock, "Bazooka", "ammo") == 12, "Enter applies: ammo 12 in the draft")
  -- invalid text blocks Apply
  key(mock, "RETURN")
  mock.frame()
  mock.emitNow("melange.input.key", {key = "A", down = true, ctrl = true, shift = false, alt = false})
  mock.emitNow("melange.input.char", {text = "abc"})
  mock.frame()
  mock.frame()
  local ok, why = WPN.applyEditor()
  check(not ok and why == "invalid", "an invalid number is not applied")
  key(mock, "ESCAPE")
  check(not WPN.editorOpen() and ns.SHELL.isOpen(), "Esc closes the editor and leaves the panel open")
  check(w(mock, "Bazooka", "ammo") == 12, "and keeps the draft")
  H.noErrors(mock, "editor")
end

-- 8. filters, tags and search
do
  local _, mock, ns = openWeapons()
  local WPN = ns.WPN
  local doc = ns.ST.doc()
  local function names(f, t, q)
    local out = {}
    for _, r in ipairs(ns.ST.weaponRows().list) do
      if WPN.rowMatches(r, doc, q or "", f, t or false) then out[#out + 1] = r.key end
    end
    return table.concat(out, ",")
  end
  check(names("weapons") == "Bazooka,Grenade,HolyHandGrenade,Sheep,Airstrike,BaseballBat", "Weapons: " .. names("weapons"))
  check(names("utilities") == "Girder,Teleport,DoubleDamage", "Utilities: " .. names("utilities"))
  check(names("delayed") == "HolyHandGrenade,Airstrike", "Delayed (base delays): " .. names("delayed"))
  check(names("all", "melee") == "BaseballBat", "tag Melee")
  check(names("all", "airstrike") == "Airstrike", "tag Airstrike")
  check(names("off") == "DoubleDamage", "Off (the crate-only utility has ammo 0): " .. names("off"))
  check(names("all", false, "bazooka") == "Bazooka", "search matches the vanilla name")
  check(names("all", false, "ripper") == "Bazooka", "and the display name")
  check(names("all", false, "acid") == "Bazooka", "and a clone's title")
  check(names("all", false, "hallelujah") == "HolyHandGrenade", "and the help text")
  check(names("changed") == "", "nothing changed yet")
  WPN.set(row(ns, "Sheep"), "ammo", 0)
  doc = ns.ST.doc()
  check(names("changed") == "Sheep" and names("off"):find("Sheep", 1, true), "Changed and Off follow the draft")
  check(H.press(mock, "wpn.f.2") and WPN.filter() == "weapons", "the Weapons chip")
  local melee
  for i, t in ipairs(WPN.TAGS) do if t == "melee" then melee = i + 1 end end
  check(H.press(mock, "wpn.type") and ns.W.popoverOpen(), "the type list")
  mock.frame()
  check(H.press(mock, "wpn.type#" .. melee), "Melee")
  mock.frame()
  check(WPN.tag() == "melee", "only the bat")
  H.press(mock, "wpn.type")
  mock.frame()
  H.press(mock, "wpn.type#1")
  mock.frame()
  check(WPN.tag() == nil, "any type again")
  check(H.press(mock, "wpn.f.1") and WPN.filter() == "all", "the All chip")
  ns.SHELL.setQuery("zzzz")
  mock.frame()
  check(ns.WPN.targets(ns.ST.doc(), "zzzz")[1] == nil, "no target matches")
  H.noErrors(mock, "filters")
end

-- 9. bulk: targets are the panel's weapons (not utilities, not mysteries) that match the filter
do
  local _, mock, ns = openWeapons()
  local WPN = ns.WPN
  local n = WPN.bulk("off", nil, "")
  check(n == 6, "All off touches the 6 weapons, not utilities or mysteries: " .. tostring(n))
  local doc = ns.ST.doc()
  check(WPN.value(doc, row(ns, "Girder"), "ammo") == 3, "a utility is left alone")
  check(WPN.value(doc, row(ns, "Grenade"), "ammo") == 0, "a weapon is off")
  check(ns.ST.undoDepth() == 1, "one undo step for the bulk action")
  check(WPN.bulk("inf", nil, "") == 6, "All Inf")
  doc = ns.ST.doc()
  check(WPN.value(doc, row(ns, "Bazooka"), "ammo") == -1 and WPN.value(doc, row(ns, "Grenade"), "ammo") == -1, "all infinite")
  check(WPN.bulk("delay+1", nil, "") == 6, "Delay all +1")
  doc = ns.ST.doc()
  check(WPN.value(doc, row(ns, "Airstrike"), "delay") == 3 and WPN.value(doc, row(ns, "Bazooka"), "delay") == 1, "delays +1")
  WPN.setFilter("utilities")
  check(WPN.bulk("off", nil, "") == 2, "with the Utilities filter the utilities with a cell are the target: Girder, Teleport")
  WPN.setFilter("all")
  check(WPN.bulk("reset", nil, "") == 1 and ns.ST.doc().weapons == nil, "Reset weapons clears weapons")
  check(WPN.bulk("reset", nil, "") == 0, "and does nothing when there is nothing")
  check(WPN.bulk("copy", "kanly/kanly", "") ~= false, "Copy from mode")
  check(WPN.value(ns.ST.doc(), row(ns, "Sheep"), "ammo") == 0, "the copied mode's value is in the draft")
  check(WPN.bulk("nope") == false, "unknown action")
  -- scoped by search
  local _, mock2, ns2 = openWeapons()
  check(ns2.WPN.bulk("off", nil, "bat") == 1, "the search scopes a bulk action")
  check(ns2.WPN.bulk("reset", nil, "bat") == 1 and ns2.ST.doc().weapons == nil, "a scoped reset removes only those rows")
  -- through the buttons
  local _, mock3, ns3 = openWeapons()
  local function bulk(i)
    local there = H.press(mock3, "wpn.bulk")
    mock3.frame()
    there = there and H.press(mock3, "wpn.bulk#" .. i)
    mock3.frame()
    return there
  end
  check(bulk(2), "switch all shown off")
  check(ns3.WPN.value(ns3.ST.doc(), row(ns3, "Bazooka"), "ammo") == 0, "it switched the weapons off")
  check(bulk(5) and ns3.ST.doc().weapons == nil, "put all weapons back")
  check(bulk(4) and ns3.W.popoverOpen(), "Copy from another match opens a list of them")
  H.noErrors(mock3, "bulk")
end

-- 10. crate weights and the strip
do
  local _, mock, ns = openWeapons()
  check(stepRect("wpn.Bazooka.c") == nil, "no crate stepper while the toggle is off")
  check(H.press(mock, "wpn.crate") and ns.WPN.crateShown(), "the Crate weights toggle")
  check(stepRect("wpn.Bazooka.c") ~= nil, "crate steppers appear")
  check(H.drawn(mock, "Crate 8"), "Bazooka's weight 8")
  check(tap(mock, "wpn.Bazooka.c", 1) and w(mock, "Bazooka", "crate") == 9, "a crate step is in the draft")
  for _ = 1, 30 do
    local v = H.region(mock, "wpn.view")
    mock.cursorPos = {(v.x0 + v.x1) / 2, (v.y0 + v.y1) / 2}
    mock.emitNow("melange.input.wheel", {region = "wpn.view", delta = -1})
    mock.frame()
  end
  check(H.drawn(mock, "CRATE CHANCES"), "the crate strip")
  check(H.region(mock, "wpn.HealthMystery.c") ~= nil, "a mystery weight has a stepper")
  check(tap(mock, "wpn.HealthMystery.c", 1) and w(mock, "HealthMystery", "crate") == 41, "its weight is in the draft")
  check(H.region(mock, "wpn.DoubleDamage.c") ~= nil, "so does a crate-only utility")
  H.noErrors(mock, "crate")
end

-- 11. a peer sees the host's weapons, read-only
do
  local _, mock, ns = openWeapons(function(wm, m)
    m.rules.lobby(false, {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard",
      weapons = {Bazooka = {ammo = 1}, Sheep = {ammo = -1}}},
      {{id = 1, name = "Host", owner = true, ack = "ok"}, {id = 2, name = "Me", self = true, ack = "ok"}})
  end)
  mock.frames(10)
  check(ns.ST.readonly(), "a peer is read-only")
  check(ns.WPN.value(ns.ST.view(), row(ns, "Bazooka"), "ammo") == 1, "the host's value shows")
  local before = mock.rules.writes
  tap(mock, "wpn.Bazooka.a", 1)
  H.press(mock, "wpn.bulk")
  key(mock, "MINUS")
  key(mock, "RETURN")
  check(mock.rules.writes == before and not ns.WPN.editorOpen(), "a peer's clicks and keys write nothing")
  key(mock, "RIGHT")
  check(ns.WPN.selected() == "Grenade", "but can move the selection")
  H.noErrors(mock, "peer")
end

-- 11b. the lobby hands a peer the RESOLVED document: every weapon as [ammo, crate, delay] (core rules::Resolve)
do
  local _, mock, ns = openWeapons(function(wm, m)
    m.rules.lobby(false, {format = "melange-rules-1", resolved = 1, mode = "vanilla/FE.Scheme.Standard",
      schemeName = "FE.Scheme.Standard",
      weapons = {Bazooka = {0, 8, 0}, Grenade = {-1, 8, 3}, Sheep = {1, 3, 0}}},
      {{id = 1, name = "Host", owner = true, ack = "ok"}, {id = 2, name = "Me", self = true, ack = "ok"}})
  end)
  mock.frames(10)
  local WPN, doc = ns.WPN, ns.ST.view()
  local a, c, d = WPN.effective(doc, row(ns, "Bazooka"))
  check(a == 0 and c == 8 and d == 0, "a resolved entry's ammo shows (Bazooka off), not the mode's base")
  check(WPN.value(doc, row(ns, "Grenade"), "delay") == 3 and WPN.value(doc, row(ns, "Grenade"), "ammo") == -1,
    "a resolved delay and infinite ammo show")
  check(WPN.isChanged(doc, row(ns, "Bazooka")), "a resolved value that differs from the base counts as changed")
  check(not WPN.isChanged(doc, row(ns, "Sheep")), "a resolved entry equal to the base is not a change")
  check(WPN.rowMatches(row(ns, "Bazooka"), doc, "", "off") and not WPN.rowMatches(row(ns, "Grenade"), doc, "", "off")
    and WPN.rowMatches(row(ns, "Grenade"), doc, "", "delayed"), "the Off and Delayed filters read the resolved values")
  check(WPN.effective(doc, row(ns, "Bazooka")) == 0, "the field view is stable across frames")
  H.noErrors(mock, "peer-resolved")
end

-- 12. the selection follows the keys down the grid
do
  local _, mock, ns = openWeapons()
  key(mock, "DOWN")
  key(mock, "DOWN")
  check(ns.WPN.selected() == "Girder", "down twice reaches cell 12: " .. tostring(ns.WPN.selected()))
  key(mock, "RIGHT")
  check(ns.WPN.selected() == "Girder", "nothing to its right")
  ns.WPN.select("Teleport")
  mock.frame()
  check(H.region(mock, "wpn.cell.Teleport") ~= nil, "the grid scrolled to keep the selection in view")
  check(H.drawn(mock, "slot: Grave Spade"), "a cell another mod's clone takes says so")
end

-- 13. infinite ammo draws one small texture (the sign), not line segments; without the texture it says "Inf"
do
  local _, mock, ns = openWeapons()
  ns.WPN.set(row(ns, "Sheep"), "ammo", -1)
  mock.frame()
  local infTex = nil
  for id, t in pairs(mock.textures or {}) do
    if t.rel == "textures/ui/infinity.png" then infTex = id end
  end
  check(infTex ~= nil, "the infinity texture is loaded")
  local signs, inSheep = 0, 0
  local r = stepRect("wpn.Sheep.a")
  for _, c in ipairs(mock.drawOf("hudImage")) do
    if c.args[5] == infTex then
      signs = signs + 1
      if c.args[1] > r.x0 and c.args[3] < r.x1 and c.args[2] > r.y0 and c.args[4] < r.y1 then inSheep = inSheep + 1 end
    end
  end
  check(inSheep == 1, "the sign sits inside Sheep's ammo stepper")
  local word = H.drawn(mock, "Shots")
  check(word ~= nil and not word:find("Inf", 1, true), "the stepper's text leaves room for the sign")
  -- Grenade's and the bat's bases are infinite too
  check(signs == 3, "one image per infinite cell (Grenade, Sheep, Baseball Bat): " .. signs)
  check(#mock.drawOf("hudLine") < 20, "no line-drawn signs")
  local _, mock2, ns2 = openWeapons(function(_, m) m.missingTextures = {["textures/ui/infinity.png"] = true} end)
  ns2.WPN.set(row(ns2, "Sheep"), "ammo", -1)
  mock2.frame()
  check(H.drawn(mock2, "Inf") ~= nil, "without the texture the stepper says Inf")
  H.noErrors(mock, "infinity")
end

-- 14. one mouse region per cell: a click on a stepper's ends steps and selects; on its middle or elsewhere in the
-- cell it only selects
do
  local _, mock, ns = openWeapons()
  check(H.region(mock, "wpn.Bazooka.a") == nil and H.region(mock, "wpn.cell.Bazooka") ~= nil,
    "the steppers claim no regions of their own")
  local r = stepRect("wpn.Sheep.a")
  mock.click((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2)
  mock.frame()
  check(ns.WPN.selected() == "Sheep" and w(mock, "Sheep", "ammo") == nil, "the middle of a stepper selects only")
  tap(mock, "wpn.Grenade.d", 1)
  check(ns.WPN.selected() == "Grenade" and w(mock, "Grenade", "delay") == 1, "a stepper's end steps and selects")
  local c = H.region(mock, "wpn.cell.HolyHandGrenade")
  mock.click(c.x0 + 4, c.y0 + 4)
  mock.frame()
  check(ns.WPN.selected() == "HolyHandGrenade" and ns.ST.undoDepth() == 1, "the cell's corner selects without a change")
  H.noErrors(mock, "regions")
end

-- 15. the frame budget with a catalog the size of the game's (39 panel cells, clones, 19 strip items)
do
  local rows = {}
  for cell = 0, 41 do
    if cell ~= 4 and cell ~= 5 and cell ~= 23 then
      rows[#rows + 1] = {key = cell == 0 and "Bazooka" or ("W" .. cell), id = cell + 1,
        kind = cell >= 30 and "utility" or "weapon", cell = cell, name = "Weapon " .. cell, vanillaName = "Vanilla " .. cell,
        tags = {"explosive"}, help = "Help " .. cell, base = {ammo = cell % 4 == 0 and -1 or cell % 5, crate = 5, delay = cell % 3},
        clones = cell % 9 == 0 and {{name = "kWeaponClone" .. cell, title = "Clone " .. cell, cell = cell == 0 and 4 or nil}} or nil}
    end
  end
  for i = 1, 19 do
    rows[#rows + 1] = {key = "Strip" .. i, id = 100 + i, kind = i <= 4 and "utility" or "mystery", name = "Strip " .. i,
      tags = {"utility"}, base = {ammo = 0, crate = 10, delay = 0}}
  end
  local _, mock, ns = openWeapons(function(_, m) m.rules.weaponRows = rows end)
  mock.frames(3)
  local calls, regions = #mock.drawCalls(), #mock.regions()
  check(ns.WPN.cellsDrawn() >= 18, "three rows of cells or more are in view: " .. ns.WPN.cellsDrawn())
  check(calls <= 240, "a frame of the full tab stays under 240 draw calls: " .. calls)
  if os.getenv("LANDSRAAD_TEST_VERBOSE") then print("budget: " .. calls .. " calls, " .. regions .. " regions") end
  check(regions <= 64, "and 64 mouse regions: " .. regions)
  ns.WPN.bulk("inf", nil, "")
  mock.frames(2)
  local cells = ns.WPN.cellsDrawn()
  check(#mock.drawCalls() <= calls + 3 * cells, "All Inf adds at most three calls per cell while the change flashes (the sign, the pip, the flash): " .. #mock.drawCalls())
  check(#mock.drawCalls() > calls + cells, "and the changed cells flash")
  mock.frames(60)
  check(#mock.drawCalls() <= calls + 2 * cells + 2, "and two once the flash is over (the sign and the pip; the Weapons tab's count): " .. #mock.drawCalls())
  H.noErrors(mock, "budget")
end

-- 16. Ctrl+Tab and Ctrl+Shift+Tab move between the tabs (the grid is reachable without the mouse)
do
  local _, mock, ns = H.load()
  mock.hotkey("F8")
  mock.frame()
  local order = {}
  for _, t in ipairs(ns.SHELL.tabList()) do order[#order + 1] = t.id end
  local start = ns.SHELL.tab
  key(mock, "TAB", {ctrl = true})
  check(ns.SHELL.tab ~= start, "Ctrl+Tab moves to the next tab")
  local seen = {}
  for _ = 1, #order do
    seen[ns.SHELL.tab] = true
    key(mock, "TAB", {ctrl = true})
  end
  check(seen.weapons and ns.SHELL.tab ~= nil, "Ctrl+Tab reaches the Weapons tab and wraps")
  local before = ns.SHELL.tab
  key(mock, "TAB", {ctrl = true})
  key(mock, "TAB", {ctrl = true, shift = true})
  check(ns.SHELL.tab == before, "Ctrl+Shift+Tab goes back")
  check(mock.rules.writes == 0 or mock.rules.writes == nil, "no rule was written by the keys")
  H.noErrors(mock, "tab keys")
end

-- 17. the help of a cell is in the foot of the page: it covers no cell
do
  local _, mock, ns = openWeapons()
  local checked = 0
  local body = H.region(mock, "wpn.view")
  for _, k in ipairs{"Bazooka", "Grenade", "Airstrike"} do
    local r = H.region(mock, "wpn.cell." .. k)
    mock.cursorPos = {r.x0 + 10, r.y0 + 10}
    mock.frame()
    local tip = ns.SHELL.tip()
    for _, c in ipairs(mock.drawOf("hudText")) do
      if tip and c.args[2] >= body.y1 and tip:find(c.args[3], 1, true) then
        checked = checked + 1
        break
      end
    end
  end
  check(checked == 3, "the help of three cells is under the grid: " .. checked)
  mock.cursorPos = {5, 5}
  H.noErrors(mock, "tooltip")
end

H.finish("test_weapons")
