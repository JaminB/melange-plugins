-- The polish layer (src/74_fx.lua and what uses it): the flash of a changed value, condensed change lists, the scale
-- floor of a small window, the counts on the tabs, the marks of a changed rule, the peer's story of what the host
-- changed, and Landsraad's own settings under their labels.
local H = require("harness")
local check = H.check

local FORMAT = "melange-rules-1"
local STD = "vanilla/FE.Scheme.Standard"
local MEMBERS = {{id = 1, name = "Host", owner = true, ack = "ok"}, {id = 2, name = "Peer", self = true, ack = "ok"}}

local function open(mock)
  mock.hotkey("F8")
  mock.frame()
  mock.frame()
end

local function key(mock, name)
  mock.emitNow("melange.input.key", {key = name, down = true, ["repeat"] = false, ctrl = false, shift = false, alt = false})
  mock.frame()
end

-- 1. FX.flash: silent on the first sight, strong at a change, gone after FLASH_MS, silent after a gap in the frames
do
  local _, mock, ns = H.load()
  local FX = ns.SHELL.fx
  check(FX.flash("k", 1) == 0, "the first sight of a key does not flash")
  mock.frame()
  check(FX.flash("k", 1) == 0, "an unchanged value does not flash")
  mock.frame()
  local f = FX.flash("k", 2)
  check(f > 0.9, "a change flashes at full strength: " .. f)
  for _ = 1, 20 do mock.frame(); f = FX.flash("k", 2) end
  check(f > 0 and f < 0.6, "it fades: " .. f)
  for _ = 1, 40 do mock.frame(); f = FX.flash("k", 2) end
  check(f == 0, "it is over after " .. FX.FLASH_MS .. " ms: " .. f)
  -- not asked about for a few frames (scrolled away, the panel closed), then seen with another value: no flash
  mock.frames(5)
  check(FX.flash("k", 3) == 0, "a value that changed while nobody looked does not flash")
  check(FX.ease(nil, 100) == 1, "a motion that never began is over")
  local t0 = ns.U.now()
  check(FX.ease(t0, 100) == 0, "a motion starts at 0")
  mock.frames(3)
  local e = FX.ease(t0, 100)
  check(e > 0.5 and e < 1, "and eases out: " .. e)
  mock.frames(6)
  check(FX.ease(t0, 100) == 1, "to 1")
  H.noErrors(mock, "flash")
end

-- 2. ST.condense: weapons that get the same value are one row; counts and the one-line form
do
  local _, mock, ns = H.load()
  local ST = ns.ST
  local list = {
    {kind = "scheme", key = "WormHealth", path = "scheme.WormHealth", from = 100, to = 50},
    {kind = "weapon", key = "Bazooka", field = "delay", path = "weapons.Bazooka.delay", from = 0, to = 3},
    {kind = "weapon", key = "Grenade", field = "delay", path = "weapons.Grenade.delay", from = 0, to = 3},
    {kind = "weapon", key = "Sheep", field = "delay", path = "weapons.Sheep.delay", from = 2, to = 3},
    {kind = "weapon", key = "Airstrike", field = "delay", path = "weapons.Airstrike.delay", from = 4, to = 3},
    {kind = "weapon", key = "Sheep", field = "ammo", path = "weapons.Sheep.ammo", from = 1, to = -1},
    {kind = "weapon", key = "Girder", field = "ammo", path = "weapons.Girder.ammo", from = 2, to = 0},
  }
  local rows, counts = ST.condense(list)
  check(#rows == 4, "one rule row, one group, two single weapon rows: " .. #rows)
  check(rows[1].label == "Worm health" and rows[1].from == "100 hp" and rows[1].to == "50 hp", "the rule row comes first: " .. rows[1].label)
  check(rows[2].label == "4 weapons: delay" and rows[2].to == "Turn 4" and rows[2].n == 4, "four delays are one row: " .. rows[2].label .. " " .. rows[2].to)
  check(rows[2].from == nil, "the old values differed, so the row names none")
  check(rows[2].names[1] == "Ripper" and #rows[2].names == 4, "the row carries the weapons' display names: " .. tostring(rows[2].names[1]))
  check(rows[3].label == "Sheep ammo" and rows[3].to == "Inf" and rows[4].label == "Girder ammo" and rows[4].to == "Off", "fewer than three stay single rows")
  check(counts.scheme == 1 and counts.weapon == 5 and counts.setting == 0, "counts: weapons are counted once each: " .. counts.weapon)
  check(ST.countsText(counts) == "1 rule, 5 weapons", "the counts as text: " .. ST.countsText(counts))
  local same = ST.condense({list[2], list[3], {kind = "weapon", key = "Girder", field = "delay", from = 0, to = 3}})
  check(#same == 1 and same[1].from == "Now" and same[1].to == "Turn 4", "a shared old value is kept: " .. tostring(same[1].from))
  local line, n = ST.changesLine(list, 2)
  check(line == "Worm health 50 hp, 4 weapons: delay Turn 4, +2 more" and n == 4, "the one-line form: " .. line)
  check(ST.changesLine({list[1]}, 3) == "Worm health 50 hp", "one change, no tail")
  check(#ST.condense(nil) == 0 and ST.countsText(select(2, ST.condense({}))) == "", "nothing in, nothing out")
  H.noErrors(mock, "condense")
end

-- 3. a 1280x720 window: the scale stops at 0.8 (readable text), still inside 92 % of the window
do
  local wum, mock, ns = H.load(function(_, m) m.window = {1280, 720} end)
  local s = ns.SHELL.scale()
  check(math.abs(s - 0.8) < 0.001, "1280x720 draws at 0.8, not 0.667: " .. s)
  local x0, y0, x1, y1 = ns.SHELL.rect(s)
  check(x1 - x0 <= 0.92 * 1280 + 0.5 and y1 - y0 <= 0.92 * 720 + 0.5 and x0 >= 0 and y0 >= 0, "and fits 92 % of the window")
  local _, m2, n2 = H.load(function(_, m) m.window = {1600, 900} end)
  check(math.abs(n2.SHELL.scale() - 900 / 1080) < 0.001, "1600x900 keeps following the window: " .. n2.SHELL.scale())
  local _, m3, n3 = H.load(function(_, m) m.window = {1024, 600} end)
  check(n3.SHELL.scale() <= 0.92 * 600 / 800 + 0.001, "1024x600 is held by the 92 % limit: " .. n3.SHELL.scale())
  H.noErrors(mock, "scale")
end

-- 4. the tabs count the changes behind them; a changed rule says what it was; its group counts it
do
  local wum, mock, ns = H.load()
  open(mock)
  local ST = ns.ST
  check(next(ns.SHELL.tabCounts((ST.changes(ST.view())))) == nil, "no counts without changes")
  ST.setField("TurnTime", 30000)
  ST.setField("WormHealth", 150)
  ns.WPN.set(ST.weaponRows().byKey.Sheep, "ammo", 3)
  mock.frame()
  local counts = ns.SHELL.tabCounts((ST.changes(ST.view())))
  check(counts.rules == 2 and counts.weapons == 1 and counts.mode == nil, "two rules, one weapon: " .. tostring(counts.rules) .. "/" .. tostring(counts.weapons))
  local two, one = false, false
  for _, c in ipairs(mock.drawOf("hudText")) do
    if c.args[3] == "2" then two = true end
    if c.args[3] == "1" then one = true end
  end
  check(two and one, "the counts are drawn on the tabs")
  check(H.drawn(mock, "was 45 s") and H.drawn(mock, "was 100 hp"), "a changed row says the mode's value")
  check(H.drawn(mock, "1 changed"), "a group's header counts its changed rows")
  ST.setField("TurnTime", nil)
  mock.frame()
  check(not H.drawn(mock, "was 45 s"), "and no longer after a reset")
  H.noErrors(mock, "marks")
end

-- 5. the chosen segment of a choice wears an outline (a read-only row draws its segments alike)
do
  local doc = {format = FORMAT, mode = STD, scheme = {SuddenDeath = 2}}
  local wum, mock, ns = H.load(function(_, m) m.rules.lobby(false, doc, MEMBERS) end)
  mock.frames(30)
  open(mock)
  local r = H.region(mock, "rules.SuddenDeath.o3")
  check(r ~= nil, "the third option of Sudden death is on screen")
  local outlined = 0
  for _, c in ipairs(mock.drawOf("hudRect")) do
    if r and c.args[6] == false and math.abs(c.args[1] - r.x0) < 4 and math.abs(c.args[2] - r.y0) < 4 then outlined = outlined + 1 end
  end
  check(outlined == 1, "the chosen option (Draw round) is outlined for a peer: " .. outlined)
  H.noErrors(mock, "chosen")
end

-- 6. a peer: one change is told whole in the toast; the footer says what is new; the row is marked as new
do
  local doc = {format = FORMAT, mode = STD}
  local wum, mock, ns = H.load(function(_, m) m.rules.lobby(false, doc, MEMBERS) end)
  mock.frames(30)
  mock.rules.lobby(false, {format = FORMAT, mode = STD, scheme = {WormHealth = 150}}, MEMBERS)
  local seen
  for _ = 1, 150 do
    mock.frame()
    for _, t in ipairs(ns.MAIN.toasts()) do
      if t.text:find("Host changed", 1, true) then seen = t end
    end
    if seen then break end
  end
  check(seen and seen.text == "Host changed Worm health: 100 hp to 150 hp", "one change reads from and to: " .. tostring(seen and seen.text))
  open(mock)
  check(ns.LOBBY.newLine(2) == "Worm health 150 hp", "the new changes in one line: " .. tostring(ns.LOBBY.newLine(2)))
  check(H.drawn(mock, "New from the host: Worm health 150 hp"), "the footer tells what is new")
  key(mock, "ESCAPE")
  mock.frame()
  open(mock)
  check(ns.LOBBY.newLine(2) == nil and H.drawn(mock, "Read-only: the host decides these rules."), "seen once, the footer is back to read-only")
  -- many weapons at once read as one part of the toast
  key(mock, "ESCAPE")
  mock.rules.lobby(false, {format = FORMAT, mode = STD, scheme = {WormHealth = 150},
    weapons = {Bazooka = {delay = 3}, Grenade = {delay = 3}, Sheep = {delay = 3}, Airstrike = {delay = 3}}}, MEMBERS)
  local many
  for _ = 1, 150 do
    mock.frame()
    for _, t in ipairs(ns.MAIN.toasts()) do
      if t.text:find("Host changed 4", 1, true) then many = t end
    end
    if many then break end
  end
  check(many and many.text == "Host changed 4 rules: 4 weapons: delay Turn 4", "four delays are one part: " .. tostring(many and many.text))
  H.noErrors(mock, "peer story")
end

-- 6b. the host turning its rules on or off is told as that; a peer's footer has no buttons it can never use
do
  local none = {inLobby = true, owner = false, hash16 = "", members = MEMBERS, holding = false, status = ""}
  local wum, mock, ns = H.load(function(_, m) m.rules.lobbyTable = none end)
  mock.frames(30)
  check(ns.LOBBY.isPeer() and not ns.LOBBY.hasRules(), "a peer in a lobby without rules")
  local function lastToast()
    local t = ns.MAIN.toasts()
    return t[#t] and t[#t].text or nil
  end
  mock.rules.lobby(false, {format = FORMAT, mode = "sandtide/sandworms"}, MEMBERS)
  mock.frames(30)
  check(lastToast() == "Host turned its rules on: Sandworms, the mode's own values", "rules on, no changes: " .. tostring(lastToast()))
  mock.rules.lobbyTable = none
  mock.frames(30)
  check(lastToast() == "Host turned its rules off: the standard rules apply", "rules off: " .. tostring(lastToast()))
  mock.rules.lobby(false, {format = FORMAT, mode = STD, scheme = {WormHealth = 150, TurnTime = 20000}}, MEMBERS)
  mock.frames(30)
  check(lastToast() == "Host turned its rules on: Standard, 2 changes: Turn time 20 s, Worm health 150 hp",
    "rules on with changes: " .. tostring(lastToast()))
  open(mock)
  check(H.region(mock, "shell.reset") == nil and H.region(mock, "shell.revert") == nil, "a peer's footer has no Reset or Revert button")
  check(H.region(mock, "shell.active") ~= nil and H.drawn(mock, "The host's rules apply"), "it still says whose rules apply")
  -- opening the panel took the host's-change toast away, and a change under the open panel makes none: the panel
  -- itself tells it
  local function hostToasts()
    local n = 0
    for _, t in ipairs(ns.MAIN.toasts()) do if t.id == "host-changed" then n = n + 1 end end
    return n
  end
  check(hostToasts() == 0, "the open panel has no host-changed toast over it")
  mock.rules.lobby(false, {format = FORMAT, mode = STD, scheme = {WormHealth = 200, TurnTime = 20000}}, MEMBERS)
  mock.frames(30)
  local told = H.drawn(mock, "New from the host:")
  -- (this player last looked while the host played Sandworms: the footer names the mode, not each value it moved)
  check(hostToasts() == 0 and told == "New from the host: the mode is now Standard (2 changes)",
    "a change under the open panel is told by the footer, not a toast: " .. tostring(told))
  key(mock, "ESCAPE")
  mock.frame()
  open(mock)
  mock.rules.lobby(false, {format = FORMAT, mode = STD, scheme = {WormHealth = 250, TurnTime = 20000}}, MEMBERS)
  mock.frames(30)
  told = H.drawn(mock, "New from the host:")
  check(hostToasts() == 0 and told == "New from the host: Worm health 250 hp", "and a value changed in the same mode by its name: " .. tostring(told))
  -- any other toast sits under the open panel, never over it
  ns.MAIN.toast("something else", "info", 5000)
  mock.frames(20)
  local _, _, _, py1 = ns.SHELL.rect(ns.SHELL.scale())
  local ty
  for _, c in ipairs(mock.drawOf("hudText")) do
    if c.args[3] == "something else" then ty = c.args[2] end
  end
  check(ty ~= nil and ty >= py1, "a toast is drawn under the open panel: " .. tostring(ty) .. " >= " .. py1)
  H.noErrors(mock, "on and off")
end

-- 6c. condensed rows: the biggest group first, single weapons last
do
  local _, mock, ns = H.load()
  local list = {
    {kind = "weapon", key = "Airstrike", field = "delay", from = 4, to = 6},
    {kind = "weapon", key = "Bazooka", field = "delay", from = 0, to = 1},
    {kind = "weapon", key = "Grenade", field = "delay", from = 0, to = 1},
    {kind = "weapon", key = "Sheep", field = "delay", from = 0, to = 1},
  }
  local rows = ns.ST.condense(list)
  check(#rows == 2 and rows[1].n == 3 and rows[1].label == "3 weapons: delay" and rows[1].from == "Now" and rows[2].label == "Air Strike delay",
    "the group of three comes before the single weapon that the list names first: " .. tostring(rows[1].label))
  check(ns.ST.changesLine(list, 1) == "3 weapons: delay Turn 2, +1 more", "and leads the one-line form: " .. ns.ST.changesLine(list, 1))
  H.noErrors(mock, "condense order")
end

-- 7. Landsraad's own settings show under the labels of its spice.json; another plugin's keep their keys
do
  local wum, mock, ns = H.load(function(w)
    local reg = w.rules.registry
    w.rules.registry = function()
      local r = reg()
      r.mods[#r.mods + 1] = {id = "landsraad", name = "Landsraad", version = "1.0.0", enabled = true, match = {},
        player = {{key = "uiScale", type = "int", min = 80, max = 130, default = "100"},
          {key = "peerToast", type = "bool", default = "true"}}}
      return r
    end
  end)
  mock.hotkey("F8")
  mock.frame()
  ns.SHELL.selectTab("mode")
  mock.frames(12)
  local own
  for _, g in ipairs(ns.ST.MODE.playerGroups()) do
    if g.mod == "landsraad" then own = g end
  end
  check(own and own.settings[1].label == "Panel size (%)" and own.settings[2].label == "Tell me when the host changes the rules",
    "the labels of spice.json: " .. tostring(own and own.settings[1].label))
  for _, g in ipairs(ns.ST.MODE.playerGroups()) do
    if g.mod == "sandtide" then check(g.settings[1].label == nil, "another plugin's settings are untouched") end
  end
  -- every label of the manifest is known to the plugin
  local f = assert(io.open("mod/spice.json", "rb"))
  local spice = f:read("a")
  f:close()
  for k, label in pairs(ns.CFG.LABELS) do
    check(spice:find('"key": "' .. k .. '"', 1, true) ~= nil and spice:find('"label": "' .. label .. '"', 1, true) ~= nil,
      "CFG.LABELS matches spice.json: " .. k)
  end
  H.noErrors(mock, "labels")
end

-- 8. the open panel fades in and a tab's body fades when the tab changes; nothing moves (regions stay put)
do
  local wum, mock, ns = H.load()
  mock.hotkey("F8")
  mock.frame()
  local function panelAlpha()
    local nine = mock.drawOf("hudNine")[1]
    return nine and nine.args[10] and (nine.args[10].tint & 0xFF) or -1
  end
  local a1 = panelAlpha()
  check(a1 >= 0 and a1 < 255, "the panel's first frame is not opaque yet: " .. a1)
  local r1 = H.region(mock, "shell.close")
  mock.frames(12)
  check(panelAlpha() == 255, "it is opaque after the fade: " .. panelAlpha())
  local r2 = H.region(mock, "shell.close")
  check(r1 and r2 and r1.x0 == r2.x0 and r1.y0 == r2.y0, "the fade moves nothing")
  H.noErrors(mock, "motion")
end

H.finish("test_fx")
