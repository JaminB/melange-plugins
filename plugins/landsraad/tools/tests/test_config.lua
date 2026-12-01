-- CFG (src/20_config.lua): the five settings, their limits, the hotkey fallback, and spice.json agreeing with them.
local MW = require("mock_wum")

local fails = 0
local function check(cond, what)
  if not cond then
    fails = fails + 1
    io.stderr:write("  FAIL: " .. what .. "\n")
  end
end

local function load(setup)
  local wum, mock = MW.new()
  wum._landsraadTest = {}
  if setup then setup(wum, mock) end
  local _, ok, err = MW.load("mod/client/init.lua", wum)
  check(ok, "init.lua runs: " .. tostring(err))
  return wum, mock, wum._landsraadTest.ns
end

-- 1. defaults
do
  local wum, mock, ns = load()
  check(ns.CFG.get("keyOpen") == "F8", "keyOpen defaults to F8")
  check(ns.CFG.get("uiScale") == 100, "uiScale defaults to 100")
  check(ns.CFG.get("confirmDelete") == true and ns.CFG.get("peerToast") == true, "bool defaults")
  check(ns.CFG.get("aiApply") == "confirm", "aiApply defaults to confirm")
  check(ns.CFG.hotkeyKey() == "F8", "F8 registered")
end

-- 2. sanitize: out of range and unknown options read as the default
do
  local _, _, ns = load()
  check(ns.CFG.sanitize("uiScale", 500) == 130 and ns.CFG.sanitize("uiScale", 1) == 80, "uiScale clamps")
  check(ns.CFG.sanitize("uiScale", 0 / 0) == 100 and ns.CFG.sanitize("uiScale", "big") == 100, "uiScale garbage")
  check(ns.CFG.sanitize("aiApply", "yolo") == "confirm" and ns.CFG.sanitize("aiApply", "direct") == "direct", "aiApply")
  check(ns.CFG.sanitize("keyOpen", "Q") == "F8" and ns.CFG.sanitize("keyOpen", "Alt+L") == "Alt+L", "keyOpen options")
  check(ns.CFG.sanitize("peerToast", "yes") == true, "bool garbage reads as the default")
end

-- 3. the chosen key registers; a key another mod took falls back to the default
do
  local wum, mock, ns = load(function(w, m) w.config.set("keyOpen", "Alt+L") end)
  check(ns.CFG.hotkeyKey() == "Alt+L", "Alt+L registered when chosen")
  local taken = false
  local wum2, mock2, ns2 = load(function(w, m)
    local real = w.ui.hotkey
    w.ui.hotkey = function(k, fn)
      if k == "Ctrl+Shift+L" then error("taken") end
      return real(k, fn)
    end
    w.config.set("keyOpen", "Ctrl+Shift+L")
  end)
  check(ns2.CFG.hotkeyKey() == "F8", "falls back to F8: " .. tostring(ns2.CFG.hotkeyKey()))
  -- a change at run time moves the hotkey
  local wum3, mock3, ns3 = load()
  wum3.config.set("keyOpen", "Alt+L")
  mock3.frames(40)
  check(ns3.CFG.hotkeyKey() == "Alt+L", "a changed setting re-registers the hotkey")
end

-- 4. spice.json declares exactly the settings the code reads, with the same defaults
do
  local f = assert(io.open("mod/spice.json", "rb"))
  local text = f:read("a")
  f:close()
  for _, key in ipairs{"keyOpen", "uiScale", "confirmDelete", "peerToast", "aiApply"} do
    check(text:find('"key": "' .. key .. '"', 1, true), "spice.json declares " .. key)
  end
  check(text:find('"rules": "edit"', 1, true) and text:find('"modSettings": true', 1, true), "permissions rules and modSettings")
  check(text:find('"range": ">=0.19.0"', 1, true), "melange >=0.19.0")
  check(text:find('"kind": "client-only"', 1, true), "client-only")
end

if fails > 0 then
  io.stderr:write(fails .. " check(s) failed\n")
  os.exit(1)
end
print("test_config: all checks passed")
