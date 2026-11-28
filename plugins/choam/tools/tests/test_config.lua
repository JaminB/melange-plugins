-- CFG (src/20_config.lua): the settings table matches mod/spice.json, bad values read as defaults, the open hotkey.
local T = require("t")
local MW = require("mock_wum")
local check = T.check

local function eq(a, b, what) check(a == b, what .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local f = assert(io.open("mod/spice.json", "rb"))
local spice = MW.jsonDecode(f:read("a"))
f:close()

---------------------------------------------------------------- DEFS and spice.json agree
local wum, mock, ns = T.boot()
local CFG, U = ns.CFG, ns.U
local declared = {}
for _, s in ipairs(spice.settings) do
  declared[s.key] = s
  local d = CFG.DEFS[s.key]
  check(d ~= nil, s.key .. " is in CFG.DEFS")
  if d then
    eq(d[1], s.type, s.key .. " type")
    eq(d[2], s.default, s.key .. " default")
    if s.type == "int" then
      eq(d[3], s.min, s.key .. " min")
      eq(d[4], s.max, s.key .. " max")
    elseif s.type == "enum" then
      check(T.eq(d[3], s.options), s.key .. " options")
    end
  end
end
for k in pairs(CFG.DEFS) do check(declared[k], k .. " in DEFS is declared in spice.json") end
eq(CFG.DEFS.keyOpen[2], "Ctrl+Shift+T", "keyOpen defaults to Ctrl+Shift+T")
check(T.eq(CFG.DEFS.keyOpen[3], {"Ctrl+Shift+T", "Alt+T", "Ctrl+Shift+Y"}), "keyOpen options")
eq(declared.debug and declared.debug.label, "Debug hooks", "the debug setting")

---------------------------------------------------------------- values
eq(CFG.get("uiScale"), 100, "default uiScale")
eq(CFG.get("tape"), "others", "default tape")
eq(CFG.get("showChip"), true, "default showChip")
eq(CFG.get("debug"), false, "default debug")
eq(CFG.sanitize("uiScale", 500), 130, "uiScale clamps high")
eq(CFG.sanitize("uiScale", 10), 80, "uiScale clamps low")
eq(CFG.sanitize("uiScale", "x"), 100, "uiScale non-number")
eq(CFG.sanitize("tape", "nonsense"), "others", "enum outside the options reads as the default")
eq(CFG.sanitize("sounds", "yes"), true, "bool non-boolean reads as the default")
eq(CFG.sanitize("unknown", 5), 5, "unknown keys pass through")

---------------------------------------------------------------- the open hotkey
check(T.contains(mock.hotkeys(), "Ctrl+Shift+T"), "Ctrl+Shift+T is registered")
eq(CFG.hotkeyKey("open"), "Ctrl+Shift+T", "hotkeyKey")
local opened = 0
U.on("hotkey", function(name) if name == "open" then opened = opened + 1 end end)
eq(mock.hotkey("Ctrl+Shift+T"), 1, "the hotkey fires")
eq(opened, 1, "the hotkey reaches the bus")

-- changing the setting re-registers it within the poll interval
mock.configValues.keyOpen = "Alt+T"
local changed
U.on("cfg.changed", function(k, v) if k == "keyOpen" then changed = v end end)
mock.frames(45)
eq(changed, "Alt+T", "cfg.changed fires")
check(T.contains(mock.hotkeys(), "Alt+T") and not T.contains(mock.hotkeys(), "Ctrl+Shift+T"), "the hotkey moved")
eq(mock.hotkey("Alt+T"), 1, "the new key fires")

-- a hotkey another mod took falls back to another option
local wum2, mock2, ns2 = (function()
  local MW2 = require("mock_wum")
  local w, m = MW2.new()
  m.hotkeyRefuse = {["Ctrl+Shift+T"] = true}
  w._choamTest = {}
  local _, ok, err = MW2.load("mod/client/init.lua", w)
  T.check(ok, "init runs with a taken hotkey: " .. tostring(err))
  return w, m, w._choamTest.ns
end)()
eq(ns2.CFG.hotkeyKey("open"), "Alt+T", "a taken hotkey falls back to the next option")
check(#mock2.logsOf("warn") >= 1, "the fallback is logged")

---------------------------------------------------------------- bad ini values
local wum3, mock3, ns3 = T.boot({config = {uiScale = 9999, tape = "weird", keyOpen = "F13"}})
eq(ns3.CFG.get("uiScale"), 130, "a hand-edited uiScale is clamped")
eq(ns3.CFG.get("tape"), "others", "a hand-edited enum reads as the default")
eq(ns3.CFG.hotkeyKey("open"), "Ctrl+Shift+T", "an unknown hotkey reads as the default")

---------------------------------------------------------------- debug hooks
local wum4, mock4, ns4 = T.boot()
ns4.U.dlog("hidden")
local function debugLogs(mk)
  local n = 0
  for _, l in ipairs(mk.logs) do if l[2]:find("(debug)", 1, true) then n = n + 1 end end
  return n
end
eq(debugLogs(mock4), 0, "dlog is silent while Debug hooks is off")
mock4.configValues.debug = true
mock4.frames(45)
ns4.U.dlog("shown")
eq(debugLogs(mock4), 1, "dlog logs while Debug hooks is on")

---------------------------------------------------------------- a stored false is not the default
local _, mock5, ns5 = T.boot({config = {sounds = false, showChip = false}})
eq(ns5.CFG.get("sounds"), false, "a bool setting stored as false reads false (its default is true)")
eq(ns5.CFG.get("showChip"), false, "a second bool setting stored as false reads false")

T.finish("test_config")
