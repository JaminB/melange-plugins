-- SHELL and MAIN (src/80_shell.lua, src/90_main.lua): the open hotkey, the themed 1280x800 panel, keyboard focus
-- while it is open, Esc and the close button, and no input reaching the game underneath.
local MW = require("mock_wum")

local fails = 0
local function check(cond, what)
  if not cond then
    fails = fails + 1
    io.stderr:write("  FAIL: " .. what .. "\n")
  end
end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 0.6) end

local function load(window)
  local wum, mock = MW.new()
  wum._landsraadTest = {}
  if window then mock.window = window end
  local _, ok, err = MW.load("mod/client/init.lua", wum)
  check(ok, "init.lua runs: " .. tostring(err))
  mock.cursorSource = "frontend"
  mock.cursorPos = {5, 5}
  mock.frame()
  return wum, mock, wum._landsraadTest.ns
end

local function noErrors(mock, what)
  local e = mock.logsOf("error")
  check(#e == 0, what .. ": no errors" .. (e[1] and (" (" .. tostring(e[1][2]) .. ")") or ""))
end

local function key(mock, name, extra)
  local p = {key = name, down = true, ["repeat"] = false, ctrl = false, shift = false, alt = false}
  for k, v in pairs(extra or {}) do p[k] = v end
  mock.emitNow("melange.input.key", p)
  mock.frame()
end

-- closed, only the label in the corner of the menu is there
local function onlyLabel(mock)
  return #mock.regions() == 1 and mock.regions()[1].id == "lobby.pill" and #mock.drawOf("hudText") == 1 and #mock.drawCalls() <= 3
end

-- 1. closed: the corner label, no other region, no focus
do
  local wum, mock, ns = load()
  check(not ns.SHELL.isOpen(), "starts closed")
  check(onlyLabel(mock), "closed draws and claims nothing but the corner label")
  check(not mock.focused(), "closed holds no focus")
  check(mock.hotkeys and next(mock.hotkeys()) ~= nil, "the open hotkey is registered")
  noErrors(mock, "closed")
end

-- 2. F8 opens a 1280x800 themed panel at 1080p, centred, with focus
do
  local wum, mock, ns = load()
  mock.hotkey("F8")
  mock.frame()
  check(ns.SHELL.isOpen(), "F8 opens the panel")
  check(mock.focused(), "the open panel holds keyboard focus")
  local x0, y0, x1, y1 = ns.SHELL.rect(1)
  check(near(x1 - x0, 1280) and near(y1 - y0, 800), "1280x800 at scale 1")
  local nine = mock.drawOf("hudNine")[1]
  check(nine ~= nil, "the panel is a nine-slice from the atlas")
  if nine then
    local r = ns.SKIN.atlas.panels.rects.panel
    check(near(nine.args[1], 320 - r.pad.l * 0.5) and near(nine.args[3], 1600 + r.pad.r * 0.5),
      "centred horizontally: " .. tostring(nine.args[1]))
    check(near(nine.args[2], 140 - r.pad.t * 0.5), "centred vertically: " .. tostring(nine.args[2]))
  end
  local ids = {}
  for _, r in ipairs(mock.regions()) do ids[r.id] = r end
  check(ids["shell.panel"] and ids["shell.close"], "the panel and the close button claim regions")
  noErrors(mock, "open")
end

-- 3. keys do not leak: the panel takes focus and a region covers it; Esc closes and releases focus
do
  local wum, mock, ns = load()
  mock.hotkey("F8"); mock.frame()
  local hit = mock.click(900, 500)
  check(type(hit) == "string" and (hit:sub(1, 6) == "shell." or hit:sub(1, 5) == "home."), "a click inside lands on a region of the panel: " .. tostring(hit))
  check(mock.click(1895, 1075) == nil, "a click far outside hits nothing")
  mock.frame()
  check(ns.SHELL.isOpen(), "a click inside does not close it")
  check(mock.click(10, 10) == nil, "a click outside hits no region of ours")
  key(mock, "ESCAPE")
  check(not ns.SHELL.isOpen(), "Esc closes")
  check(not mock.focused(), "closing releases the focus")
  mock.frame()
  check(onlyLabel(mock), "closed again: only the corner label")
  noErrors(mock, "esc")
end

-- 4. the open key closes it while focused (bare F-key hotkeys do not fire then); a repeat does not; the button closes
do
  local wum, mock, ns = load()
  mock.hotkey("F8"); mock.frame()
  key(mock, "F8", {["repeat"] = true})
  check(ns.SHELL.isOpen(), "an auto-repeat of the key does nothing")
  key(mock, "F8")
  check(not ns.SHELL.isOpen(), "F8 as a key event closes")
  mock.hotkey("F8"); mock.frame()
  local r
  for _, g in ipairs(mock.regions()) do if g.id == "shell.close" then r = g end end
  check(r ~= nil and mock.click((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2) == "shell.close", "the close button is clickable")
  mock.frame()
  check(not ns.SHELL.isOpen(), "the close button closes")
  noErrors(mock, "close")
end

-- 5. a small window: at most 92 % in both directions; the uiScale setting scales it
do
  local wum, mock, ns = load({1024, 600})
  local s = ns.SHELL.scale()
  local x0, y0, x1, y1 = ns.SHELL.rect(s)
  check(x1 - x0 <= 0.92 * 1024 + 0.5 and y1 - y0 <= 0.92 * 600 + 0.5, "fits 92 % of 1024x600")
  check(x0 >= 0 and y0 >= 0 and x1 <= 1024 and y1 <= 600, "inside the window")
  local w2, m2, n2 = load({2560, 1440})
  check(near(n2.SHELL.scale(), 1440 / 1080, 0.001), "scales with the window height")
  w2.config.set("uiScale", 80)
  m2.frames(40)
  check(near(n2.SHELL.scale(), 1440 / 1080 * 0.8, 0.001), "uiScale 80 %")
  noErrors(m2, "scale")
end

-- 6. the focus is taken back when a text box gave it up while the panel is open
do
  local wum, mock, ns = load()
  mock.hotkey("F8"); mock.frame()
  wum.input.focus(false)
  mock.frame()
  check(mock.focused(), "focus restored while open")
  noErrors(mock, "refocus")
end

-- 7. a mode's card art keeps its 2:1 shape: the strip shows its middle band, not a squashed picture
do
  local wum, mock, ns = load()
  mock.hotkey("F8"); mock.frame()
  ns.SHELL.go("match"); mock.frame()
  local tex = mock.rules.cardTextures["kanly/kanly"]
  check(tex ~= nil, "the Kanly card asked the core for its texture")
  local art
  for _, c in ipairs(mock.drawOf("hudImageUV")) do
    if c.args[5] == tex then art = c.args end
  end
  check(art ~= nil, "the card art is drawn")
  if art then
    local w, h = art[3] - art[1], art[4] - art[2]
    local du, dv = art[8] - art[6], art[9] - art[7]
    check(art[7] > 0 and art[9] < 1 and near(art[7], 1 - art[9], 1e-6), "a wide strip crops the art's top and bottom alike")
    check(near((w / h) * dv / du, 2, 0.01), "the shown part of the art is 2:1 like the strip: " .. (w / h) * dv / du)
  end
  noErrors(mock, "card art")
end

if fails > 0 then
  io.stderr:write(fails .. " check(s) failed\n")
  os.exit(1)
end
print("test_shell: all checks passed")
