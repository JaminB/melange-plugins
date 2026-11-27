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

-- A person's typing: a couple of keys a frame at about 40 a second (more than a dozen in a quarter second is read as
-- the game's own burst).
local function typeLine(mock, text)
  local i = 1
  while i <= #text do
    mock.type(text:sub(i, i + 1))
    mock.frame(0.05)
    i = i + 2
  end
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
  -- later in the demo the game sends its control letters again, all in one frame: a burst no person types
  mock.type("adwsqerfzx[]oiqevb")
  mock.frame()
  check(SHELL.panel().line.text == "nvda", "a burst of the demo's letters is dropped (" .. SHELL.panel().line.text .. ")")
  mock.frame(0.4)   -- past the short mute that catches a burst's tail
  typeLine(mock, " g")
  check(SHELL.panel().line.text == "nvda g", "a person's typing still lands")
  mock.key("BACKSPACE")
  mock.frame()
  mock.key("BACKSPACE")
  mock.frame()
  -- leaving the demo
  mock.setUI({attract = false})
  mock.setScene("menu")
  mock.frame(0.6)
  mock.frame()
  check(SHELL.view() == "open" and mock.focused(), "back in the menu, still open")
  -- the menu coming back sends the demo's letters once more, now outside any match
  mock.frame(0.9)
  typeLine(mock, "x")
  local before = SHELL.panel().line.text
  mock.type("adwsqerfzx[]oiqevb")
  mock.frame()
  mock.type("	")
  mock.frame()
  check(SHELL.panel().line.text == before, "the burst as the demo ends is dropped too (" .. SHELL.panel().line.text .. ")")
  -- long after any scene edge, spread over two frames a few ms apart (the loading scene of a demo restart)
  mock.frame(30)
  local before2 = SHELL.panel().line.text
  mock.type("adwsqerfzx")
  mock.frame(0.008)
  mock.type("[]oiqevb")
  mock.frame(0.008)
  check(SHELL.panel().line.text == before2, "a burst spread over two frames is dropped whole, its head too, at any time (" .. SHELL.panel().line.text .. ")")
  -- spread thinner, over three frames of the loading scene, each under BURST alone
  mock.frame(0.5)
  mock.type("adwsqe")
  mock.frame(0.03)
  mock.type("rfzx[]")
  mock.frame(0.03)
  mock.type("oiqevb")
  mock.frame(0.03)
  check(SHELL.panel().line.text == before2, "a burst spread over three frames is dropped whole (" .. SHELL.panel().line.text .. ")")
  mock.frame(0.5)
  typeLine(mock, "y")
  check(SHELL.panel().line.text == before2 .. "y", "and typing works right after (" .. SHELL.panel().line.text .. " vs " .. before2 .. ")")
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

---------------------------------------------------------------- retained drawing: a replayed frame is the live frame
-- The shell records each panel's view and its chrome (SKIN.cached) and replays the record while nothing it reads has
-- changed: the replayed frame must make the same draw calls and claim the same regions as a live one, data and input
-- must draw again, and the 4-panel frame must cost far less than drawing it live.
do
  local wum, mock, ns, env = boot({config = {debug = true}})
  local CHOAM, SKIN, MODEL = env.CHOAM, ns.SKIN, ns.MODEL
  mock.validateBatch = false
  mock.net.loadFixtures("tools/tests/fixtures/eq")
  T.loadMacro(mock)
  CHOAM.open()
  CHOAM.split(4)
  for i, c in ipairs{"NVDA US Equity GP 1Y CANDLE", "W", "WEI", "NVDA US Equity N"} do CHOAM.exec(c, i) end
  for _ = 1, 90 do mock.frame(0.2) end
  local function ser(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. tostring(v[k] == nil and v[tonumber(k)] or v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
  end
  local function snapshot()
    local out = {}
    for _, c in ipairs(mock.drawCalls()) do
      local a = {}
      for i = 1, c.args.n do a[i] = ser(c.args[i]) end
      out[#out + 1] = c.fn .. "(" .. table.concat(a, ";") .. ")"
    end
    local regs = {}
    for _, r in ipairs(mock.regions()) do
      regs[#regs + 1] = string.format("%s %.1f %.1f %.1f %.1f", r.id, r.x0, r.y0, r.x1, r.y1)
    end
    table.sort(regs)
    return table.concat(out, "\n"), table.concat(regs, "\n"), #out, #regs
  end
  -- live (cache off), then two cached frames at the same instant: the first records, the second replays
  SKIN.cacheOn = false
  mock.frame(0)
  local liveDraw, liveRegs, nDraw, nRegs = snapshot()
  local liveInstr = mock.instructionCount
  SKIN.cacheOn = true
  mock.frame(0)
  local h0 = SKIN.cacheStats.hits
  mock.frame(0)
  check(SKIN.cacheStats.hits - h0 >= 8, "the second frame replays the panels and the bands (" .. (SKIN.cacheStats.hits - h0) .. ")")
  local repDraw, repRegs = snapshot()
  check(nDraw > 300 and nRegs > 20, "the 4-panel frame draws " .. nDraw .. " calls and " .. nRegs .. " regions")
  check(repDraw == liveDraw, "a replayed frame makes the same draw calls as a live one")
  check(repRegs == liveRegs, "and claims the same regions")
  if repRegs ~= liveRegs then print("LIVE:" .. liveRegs .. ":REPLAY:" .. repRegs) end
  local repInstr = mock.instructionCount
  check(repInstr * 2 < liveInstr, "replaying costs under half of drawing live (" .. repInstr .. " vs " .. liveInstr .. ")")
  print("4-panel frame live " .. liveInstr .. " instructions, replayed " .. repInstr)
  -- a model write draws again (the W row shows the new price)
  local nv = ns.CMD.parse("NVDA", {}).sec
  MODEL.putQuote(nv.sym, {last = 4321.5, prev = 4000}, "yahoo", os.time())
  mock.frame(0)
  check(texts(mock):find("4,321.50", 1, true) or texts(mock):find("4321.50", 1, true), "a new price shows in the next frame")
  -- a record expires: the clock-driven text draws again within MAX_AGE
  local m0 = SKIN.cacheStats.misses
  mock.frame(0.3)
  mock.frame(SKIN.MAX_AGE / 1000 + 0.3)
  check(SKIN.cacheStats.misses > m0, "records expire after MAX_AGE")
  -- a click on a W row is acted on (the input draws live)
  local r
  for _, x in ipairs(mock.regions()) do if x.id == "p2.wr.1" then r = x end end
  check(r ~= nil, "the replayed W rows keep their regions")
  if r then
    mock.press((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2)
    mock.release((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2)
    mock.frame()
    mock.frame()
    check(ns.SHELL.panel(2).fn == "GP", "a click on a replayed row still opens GP (" .. tostring(ns.SHELL.panel(2).fn) .. ")")
  end
  check(#mock.logsOf("error") == 0, "no errors logged (" .. tostring(mock.logsOf("error")[1]) .. ")")
end

T.finish("test_shell")
