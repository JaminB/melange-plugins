-- The shell (src/50_layout.lua, 70_widgets.lua, 80_shell.lua, 85_fn_registry.lua, 90_main.lua): opening from the chip
-- and the hotkey, typing and running commands, Esc, the F-key bar, splits, drag and resize kept per scene across a
-- restart, the match rules (pointer and focus on others' turns, collapse to the tape on mine, the pause menu), HELP and
-- SRC, the debug hooks, and the per-frame cost with 4 panels.
local T = require("t")
local check = T.check

local HOTKEY = "Ctrl+Shift+T"

local function region(mock, id)
  for _, r in ipairs(mock.regions()) do
    if r.id == id then return r end
  end
end

local function centre(r) return (r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2 end

local function clickId(mock, id, o)
  local r = region(mock, id)
  if not r then return false end
  local x, y = centre(r)
  mock.press(x, y, o)
  mock.release(x, y)
  mock.frame()
  return true
end

local function texts(mock)
  local out = {}
  for _, c in ipairs(mock.drawOf("hudText")) do out[#out + 1] = tostring(c.args[3]) end
  return table.concat(out, "\n")
end

local function boot(o)
  o = o or {}
  local wum, mock, ns, env = T.boot(o)
  mock.frontendCursor = true
  mock.strictPointer = true
  mock.cursorPos = {5, 5}
  mock.frame()
  return wum, mock, ns, env
end

local function typeLine(mock, text)
  mock.type(text)
  mock.frame()
end

---------------------------------------------------------------- the menu: chip, hotkey, typing HELP, Esc
do
  local wum, mock, ns = boot()
  local SHELL = ns.SHELL
  check(SHELL.view() == "closed", "starts closed")
  check(region(mock, "chip") ~= nil, "the chip claims its rect in the menu")
  check(T.contains(mock.hotkeys(), HOTKEY), "the open hotkey is " .. HOTKEY)
  check(clickId(mock, "chip"), "chip clicked")
  check(SHELL.view() == "open", "the chip opens the terminal")
  check(mock.focused(), "open in the menu takes the keyboard")
  check(not mock.pointerActive(), "no pointer mode in the menu (the frontend cursor works)")
  mock.frame()
  check(region(mock, "win") ~= nil and region(mock, "fkey.go") ~= nil, "the window and its keys claim regions")
  check(region(mock, "chip") == nil, "no chip while open")
  -- type HELP by keys
  typeLine(mock, "help")
  check(SHELL.panel().line.text == "help", "typed text lands in the active line")
  mock.key("RETURN")
  mock.frame()
  mock.frame()
  check(SHELL.panel().fn == "HELP", "HELP <GO> runs HELP in the active panel (" .. tostring(SHELL.panel().fn) .. ")")
  check(SHELL.panel().line.text == "", "the line clears after GO")
  local txt = texts(mock)
  check(txt:find("Company filings", 1, true) and txt:find("Commodities monitor", 1, true), "HELP lists the functions")
  check(txt:find("Not investment advice", 1, true), "HELP has the footer")
  -- Esc with text clears and keeps the keyboard; Esc on an empty line closes
  typeLine(mock, "nvda")
  mock.key("ESCAPE")
  mock.frame()
  check(SHELL.view() == "open" and SHELL.panel().line.text == "", "Esc clears a line with text")
  check(mock.focused(), "and takes the keyboard back")
  mock.key("ESCAPE")
  mock.frame()
  check(SHELL.view() == "closed", "Esc on an empty line closes")
  check(not mock.focused(), "closed holds no focus")
  -- the hotkey toggles
  mock.hotkey(HOTKEY)
  mock.frame()
  check(SHELL.view() == "open" and mock.focused(), "the hotkey opens")
  mock.hotkey(HOTKEY)
  mock.frame()
  check(SHELL.view() == "closed" and not mock.focused(), "the hotkey closes")
end

---------------------------------------------------------------- commands, errors, history, F-keys, autocomplete
do
  local wum, mock, ns = boot()
  local SHELL = ns.SHELL
  mock.hotkey(HOTKEY)
  mock.frame()
  typeLine(mock, "NVDA US EQUITY GPX")
  mock.key("RETURN")
  mock.frame()
  local p = SHELL.panel()
  check(p.err and p.err.message, "a bad command shows an error")
  check(texts(mock):find(p.err.message, 1, true), "the error is drawn")
  mock.key("BACK"); mock.key("BACK"); mock.key("BACK")
  typeLine(mock, "GP")
  mock.key("RETURN")
  mock.frame()
  check(p.fn == "GP" and p.sec and p.sec.ticker == "NVDA", "NVDA US Equity GP runs")
  check(p.err == nil, "the error clears")
  -- history
  mock.key("UP")
  mock.frame()
  check(p.line.text:upper():find("NVDA", 1, true), "Up recalls the last command (" .. p.line.text .. ")")
  mock.key("ESCAPE")
  mock.frame()
  -- the F-key bar: a grey key only says so; F8 on an empty line runs the sector function; after a ticker it adds the key
  mock.key("F3")
  mock.frame()
  check(#SHELL.toasts() >= 1 and SHELL.toasts()[#SHELL.toasts()].text:find("no free source", 1, true), "F3: no free source")
  check(p.fn == "GP", "a grey key changes nothing")
  typeLine(mock, "AMD US")
  mock.key("F8")
  mock.frame()
  check(p.line.text == "AMD US EQUITY ", "F8 after a ticker adds EQUITY (" .. p.line.text .. ")")
  typeLine(mock, "DES")
  mock.key("RETURN")
  mock.frame()
  check(p.fn == "DES" and p.sec.ticker == "AMD", "AMD US <F8> DES runs DES on AMD")
  mock.key("F9")
  mock.frame()
  check(p.fn == "CMDTY", "F9 on an empty line opens the commodities monitor (" .. tostring(p.fn) .. ")")
  -- the GO and CANCEL keys of the bar
  typeLine(mock, "WEI")
  check(clickId(mock, "fkey.go"), "GO key")
  check(p.fn == "WEI", "the GO key runs the line")
  check(clickId(mock, "fkey.cancel"), "CANCEL key")
  check(p.fn == "CMDTY", "CANCEL on an empty line goes back (" .. tostring(p.fn) .. ")")
  check(clickId(mock, "fkey.F3") and p.fn == "CMDTY", "a grey key on the bar does nothing")
  -- autocomplete
  typeLine(mock, "NV")
  check(#SHELL.completion().items > 0, "completions for NV")
  mock.key("TAB")
  mock.frame()
  check(p.line.text == "NVDA ", "Tab takes the first completion (" .. p.line.text .. ")")
  -- F1
  mock.key("ESCAPE")
  mock.frame()
  mock.key("F1")
  mock.frame()
  check(p.fn == "HELP", "F1 is HELP")
  typeLine(mock, "HELP GP")
  mock.key("RETURN")
  mock.frame()
  mock.frame()
  check(p.opts.topic == "GP" and texts(mock):find("Ranges 1D to MAX", 1, true), "HELP GP shows the topic")
end

---------------------------------------------------------------- splits, maximise, drag and resize, kept across a restart
local saved
do
  local wum, mock, ns = boot()
  local SHELL, LAYOUT = ns.SHELL, ns.LAYOUT
  mock.hotkey(HOTKEY)
  mock.frame()
  check(LAYOUT.split("menu") == 4, "4 panels by default")
  local st = SHELL.state()
  check(st.panels[1].shown and st.panels[4].shown, "4 panels shown")
  check(st.panels[1].cmd:find("GP", 1, true) and st.panels[2].cmd == "W", "first-launch commands (" .. st.panels[1].cmd .. ")")
  check(clickId(mock, "win.split2"), "split 2 button")
  mock.frame()
  st = SHELL.state()
  check(st.split == 2 and st.panels[2].shown and not st.panels[3].shown, "split 2 shows panels 1 and 2")
  check(clickId(mock, "win.split1"), "split 1 button")
  mock.frame()
  st = SHELL.state()
  check(st.split == 1 and st.panels[1].shown and not st.panels[2].shown, "split 1 shows the active panel")
  check(clickId(mock, "win.split4"), "split 4 button")
  mock.frame()
  -- double-click a panel title to maximise
  check(clickId(mock, "ptitle.3", {double = true}), "panel 3 title")
  mock.frame()
  st = SHELL.state()
  check(st.max == 3 and st.active == 3 and st.panels[3].shown and not st.panels[1].shown, "double-click maximises panel 3")
  check(clickId(mock, "ptitle.3", {double = true}), "again")
  mock.frame()
  check(SHELL.state().max == nil, "and restores")
  check(clickId(mock, "win.split2"), "split 2 again")
  mock.frame()
  -- drag the window by its title band
  local w0 = SHELL.state().window
  local t = region(mock, "drag:title")
  local x, y = t.x0 + 400, (t.y0 + t.y1) / 2
  mock.press(x, y)
  mock.frame()
  mock.move(x - 50, y + 10)
  mock.frame()
  mock.move(x - 60, y + 30)
  mock.frame()
  mock.release(x - 60, y + 30)
  mock.frame()
  mock.frame()
  local w1 = SHELL.state().window
  check(math.abs((w1[1] - w0[1]) - (-60)) < 1 and math.abs((w1[2] - w0[2]) - 30) < 1,
    string.format("the window moved by the drag (%.0f, %.0f)", w1[1] - w0[1], w1[2] - w0[2]))
  -- resize by the corner grip
  local g = region(mock, "drag:grip")
  local gx, gy = centre(g)
  mock.press(gx, gy)
  mock.frame()
  mock.move(gx - 200, gy - 100)
  mock.frame()
  mock.release(gx - 200, gy - 100)
  mock.frame()
  mock.frame()
  local w2 = SHELL.state().window
  check(math.abs((w2[3] - w2[1]) - ((w1[3] - w1[1]) - 200)) < 1, "the grip resizes the width")
  check(math.abs((w2[4] - w2[2]) - ((w1[4] - w1[2]) - 100)) < 1, "and the height")
  -- a command in panel 2
  check(clickId(mock, "pcmd.2"), "panel 2's line")
  check(SHELL.active() == 2, "a click on panel 2's line makes it active")
  typeLine(mock, "TOP")
  mock.key("RETURN")
  mock.frame()
  check(SHELL.panel(2).fn == "TOP", "panel 2 runs its own command")
  saved = {storage = mock.storageData, window = w2}
  check(mock.storageData["layout.v1"] and mock.storageData["panels.v1"], "layout and panels stored")
end

do
  -- a restart: a fresh mock over the same storage
  local wum, mock, ns = boot({storage = saved.storage})
  local SHELL = ns.SHELL
  mock.hotkey(HOTKEY)
  mock.frame()
  local st = SHELL.state()
  check(st.split == 2, "the split survives a restart")
  local w = st.window
  local same = true
  for k = 1, 4 do same = same and math.abs(w[k] - saved.window[k]) < 1 end
  check(same, "the window place and size survive a restart")
  check(st.panels[2].cmd == "TOP" and st.active == 2,
    "the panels' commands and the active panel survive (" .. st.panels[2].cmd .. ", " .. st.active .. ")")
  -- the match has its own placement
  mock.hotkey(HOTKEY)
  mock.setScene("match")
  mock.setTurn({team = 1, worm = 1, mine = false, ai = true})
  mock.frame()
  mock.hotkey(HOTKEY)
  mock.frame()
  local wm = SHELL.state().window
  check(SHELL.state().scene == "match" and math.abs((wm[3] - wm[1]) - 1920 * 0.70) < 2, "the match placement is its own")
end

---------------------------------------------------------------- the match: others' turns, my turn, pause, scene change
do
  local wum, mock, ns = boot()
  local SHELL = ns.SHELL
  mock.setScene("match")
  mock.setTurn({team = 1, worm = 1, mine = false, ai = true})
  mock.frame()
  check(region(mock, "chip") == nil, "no chip in a match")
  local txt = texts(mock)
  check(txt:find("NVDA", 1, true), "the tape shows during the CPU's turn (setting others)")
  mock.hotkey(HOTKEY)
  mock.frame()
  check(SHELL.view() == "open", "the hotkey opens on the CPU's turn")
  check(mock.focused() and mock.pointerActive(), "with focus and pointer mode")
  check(mock.pointerOpts and mock.pointerOpts.release == "manual", "the pointer is released manually")
  check(mock.pointerOpts.cursor ~= nil and mock.pointerOpts.hot ~= nil, "with CHOAM's cursor and its hot spot")
  typeLine(mock, "wasd")
  check(SHELL.panel().line.text == "wasd", "typed keys go to the line")
  -- my turn: collapse, no input at all
  mock.setTurn({team = 0, worm = 0, mine = true})
  mock.frame()
  mock.frame()
  check(SHELL.view() == "collapsed", "my turn collapses the terminal")
  check(not mock.focused() and not mock.pointerActive(), "and drops focus and the pointer")
  check(not mock.key("W"), "a key no longer reaches CHOAM (the game gets it)")
  txt = texts(mock)
  check(txt:find("your turn", 1, true), "the pill says so")
  check(#mock.regions() == 0, "nothing claims the mouse on my turn")
  mock.frame(0.6)
  mock.frame()
  check(SHELL.view() == "collapsed" and not mock.focused(), "the maintain timer does not take it back on my turn")
  -- the hotkey on my turn closes; again shows the collapsed view
  mock.hotkey(HOTKEY)
  mock.frame()
  check(SHELL.view() == "closed", "the hotkey on my turn closes")
  mock.hotkey(HOTKEY)
  mock.frame()
  check(SHELL.view() == "collapsed" and not mock.focused(), "and opens collapsed, without input")
  -- the CPU's turn again: the hotkey expands it
  mock.setTurn({team = 1, worm = 2, mine = false, ai = true})
  mock.frame()
  mock.hotkey(HOTKEY)
  mock.frame()
  check(SHELL.view() == "open" and mock.focused() and mock.pointerActive(), "expanded on the CPU's turn")
  -- the pause menu: fade, release, claim nothing; then back
  mock.setUI({pause = true})
  mock.frame()
  mock.frame()
  check(SHELL.paused() and not mock.pointerActive() and not mock.focused(), "the pause menu releases pointer and focus")
  check(#mock.regions() == 0, "a faded terminal claims no regions")
  local faded = false
  for _, c in ipairs(mock.drawOf("hudNine")) do
    local tint = c.args[10] and c.args[10].tint
    if tint and (tint & 0xFF) < 0x80 then faded = true end
  end
  check(faded, "the window is drawn faded")
  mock.setUI({pause = false})
  mock.frame()
  mock.frame()
  check(mock.focused() and mock.pointerActive(), "input comes back after the pause menu")
  -- Esc in a match: the first clears "wasd", the second closes
  mock.key("ESCAPE")
  mock.frame()
  check(SHELL.view() == "open" and SHELL.panel().line.text == "" and mock.pointerActive(),
    "Esc with text clears it and keeps pointer and focus")
  mock.key("ESCAPE")
  mock.frame()
  check(SHELL.view() == "closed", "Esc on an empty line closes in a match too")
  -- leaving the match closes
  mock.hotkey(HOTKEY)
  mock.frame()
  mock.setScene("menu")
  mock.frame()
  check(SHELL.view() == "closed" and not mock.focused(), "the match ending closes the terminal")
  -- the tape setting
  mock.setScene("match")
  mock.configValues.tape = "off"
  ns.CFG.poll()
  mock.frame()
  check(not texts(mock):find("NVDA", 1, true), "tape off: no tape")
end

---------------------------------------------------------------- the attract demo behind an open terminal; stale keys
do
  local wum, mock, ns = boot()
  local SHELL = ns.SHELL
  mock.hotkey(HOTKEY)
  mock.frame()
  typeLine(mock, "nv")
  mock.frame(1)
  -- the idle menu starts the CPU demo: the terminal stays open, takes the pointer, and drops the demo's own keys,
  -- even those that came a frame before the match showed
  mock.type("adwsqe")
  mock.frame()
  check(SHELL.panel().line.text == "nvadwsqe", "the demo's keys first land in the line")
  mock.setUI({attract = true})
  mock.setScene("match")
  mock.frame()
  check(SHELL.view() == "open" and SHELL.state().scene == "menu", "the attract demo keeps the terminal open (menu place)")
  mock.type("zx")
  mock.frame()
  check(SHELL.panel().line.text == "nv", "keys right after the demo starts are dropped (" .. SHELL.panel().line.text .. ")")
  mock.frame(0.9)
  mock.frame()
  check(mock.pointerActive(), "the demo has no frontend cursor: pointer mode")
  typeLine(mock, "da")
  check(SHELL.panel().line.text == "nvda", "typing works again after the mute")
  -- leaving the demo
  mock.setUI({attract = false})
  mock.setScene("menu")
  mock.frame(0.6)
  mock.frame()
  check(SHELL.view() == "open" and mock.focused(), "back in the menu, still open")
  mock.frame(0.9)
  -- keys that arrive while closed are never replayed on the next open
  mock.key("ESCAPE")
  mock.frame()
  mock.key("ESCAPE")
  mock.frame()
  check(SHELL.view() == "closed", "closed")
  wum.input.focus(true)          -- another path gave focus (or a late event): nothing may queue while closed
  mock.type("junk")
  wum.input.focus(false)
  mock.hotkey(HOTKEY)
  mock.frame()
  mock.frame()
  check(SHELL.panel().line.text == "", "no stale keys after reopening (" .. SHELL.panel().line.text .. ")")
end

---------------------------------------------------------------- my turn at the moment of opening
do
  local wum, mock, ns = boot()
  mock.setScene("match")
  mock.setTurn({team = 0, worm = 0, mine = true})
  mock.frame()
  mock.hotkey(HOTKEY)
  mock.frame()
  check(ns.SHELL.view() == "collapsed" and not mock.focused() and not mock.pointerActive(), "opening on my turn collapses")
end

---------------------------------------------------------------- SRC and the debug hooks
do
  local wum, mock, ns, env = boot()
  local SHELL, CHOAM = ns.SHELL, env.CHOAM
  check(CHOAM.exec("SRC") == nil, "CHOAM.exec needs the Debug hooks setting")
  mock.configValues.debug = true
  ns.CFG.poll()
  check(CHOAM.exec("SRC") == "SRC", "CHOAM.exec runs a command")
  mock.frame()
  mock.frame()
  local txt = texts(mock)
  check(txt:find("yahoo-chart", 1, true) and txt:find("frankfurter", 1, true), "SRC lists the declared sources")
  check(txt:find("Not investment advice", 1, true), "SRC has the footer")
  mock.net.setAvailable(false, "offline")
  mock.frame(0.6)
  mock.frame()
  check(texts(mock):find("Keep offline", 1, true), "SRC says why the network is off")
  check(CHOAM.type("help") and true, "CHOAM.type")
  mock.frame()
  check(SHELL.panel().line.text == "help", "CHOAM.type fills the line")
  CHOAM.key("RETURN")
  mock.frame()
  check(SHELL.panel().fn == "HELP", "CHOAM.key RETURN runs it")
  local st = CHOAM.state()
  check(T.plain(st) and st.view == "open", "CHOAM.state is plain data")
end

---------------------------------------------------------------- cost of a frame with 4 panels
do
  local wum, mock, ns, env = boot({config = {debug = true}})
  local CHOAM = env.CHOAM
  mock.hotkey(HOTKEY)
  mock.frame()
  for i, c in ipairs{"HELP", "SRC", "HELP GP", "W"} do CHOAM.exec(c, i) end
  mock.frames(3)
  mock.frame()
  check(mock.instructionCount < 150000, "a 4-panel frame stays under 150k instructions (" .. mock.instructionCount .. ")")
  print("4-panel frame: " .. mock.instructionCount .. " instructions")
  local logs = mock.logsOf("error")
  check(#logs == 0, "no errors logged (" .. tostring(logs[1]) .. ")")
end

T.finish("test_shell")
