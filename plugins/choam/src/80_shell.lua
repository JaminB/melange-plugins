-- SHELL (src/80_shell.lua): the terminal window. The title band (the CHOAM mark, the ticker tape, the split buttons,
-- the New York clock with the market status, close), 1, 2 or 4 panels each with its own command line, history and
-- current security, the status line with sources and attributions, the F-key bar (F3, F4, F6 and F7 grey: no free
-- source) with CANCEL and GO, drag and resize remembered per scene, toasts, and the closed views: the CHOAM chip in
-- menus and lobbies and the tape strip in a match.
--
-- Views: "closed", "open" (the window, with the keyboard and, in a match, the pointer) and "collapsed" (a match on this
-- machine's turn: only the tape and a pill, no input at all, so the player's keys move the worm).
do
  local C = SKIN.C
  local PANELS_KEY = "panels.v1"
  local TAPE_PX_PER_SEC = 60
  local TOAST_MS = 3500
  local DEFAULT_CMDS = {"NVDA US Equity GP 1Y CANDLE", "W", "WEI", "ANT US Equity DES"}
  local TAPE_DEFAULT = {"NVDA", "ANT", "SPX Index", "NDX Index", "INDU Index", "VIX Index", "EURUSD Curncy",
    "USDJPY Curncy", "CL1 Comdty", "GC1 Comdty", "BTC Crypto", "ETH Crypto"}
  SHELL.DEFAULT_CMDS, SHELL.TAPE_DEFAULT = DEFAULT_CMDS, TAPE_DEFAULT

  local view = "closed"
  local scene = "menu"
  local paused = false
  local active = 1
  local panels = {}
  local toasts = {}
  local drag = nil                 -- {kind = "move" | "resize", sx, sy, r0 = {x0, y0, x1, y1}, rect}
  local hasFocus = false           -- we asked for focus and nothing (that we saw) ended it
  local shown = {}                 -- panel index -> shown in the window last frame
  local complete = {items = {}, sel = 0, prefix = ""}
  local tapeSecs = nil
  local tapeShown = false
  local lastFrameStats = {}

  ---------------------------------------------------------------- panels

  local function newPanel(i)
    return {i = i, owner = "p" .. i, line = W.newLine(""), hist = CMD.newHistory(50), back = {}, scroll = 0}
  end
  for i = 1, 4 do panels[i] = newPanel(i) end

  function SHELL.panels() return panels end
  function SHELL.panel(i) return panels[i or active] end
  function SHELL.active() return active end
  function SHELL.view() return view end
  function SHELL.isOpen() return view == "open" end
  function SHELL.scene() return scene end
  function SHELL.paused() return paused end
  function SHELL.hasFocus() return hasFocus end

  local function savePanels()
    local list = {}
    for i, p in ipairs(panels) do
      list[i] = {cmd = p.res and p.res.text or "", hist = p.hist:list()}
    end
    local ok, err = pcall(wum.storage.set, PANELS_KEY, {active = active, list = list})
    if not ok then U.log("warn", "could not save the panels", err) end
  end

  -- Saves the panels' commands (a function that changed its own options in place calls it).
  function SHELL.save() savePanels() end

  -- Runs a parsed command in a panel (no history entry): the panel leaves its old function and joins the new one.
  local function apply(p, res)
    FN.detach(p)
    p.res, p.fn, p.args, p.opts = res, res.fn, res.args, res.opts or {}
    if res.sec then p.sec = res.sec end
    p.scroll, p.status, p.err = 0, nil, nil
    FN.attach(p)
    FN.setVisible(p, view == "open" and shown[p.i] == true)
  end

  local function restorePanels()
    local ok, v = pcall(wum.storage.get, PANELS_KEY)
    local list = ok and type(v) == "table" and type(v.list) == "table" and v.list or nil
    for i = 1, 4 do
      local p = panels[i]
      local e = list and list[i]
      if type(e) == "table" and type(e.hist) == "table" then p.hist = CMD.newHistory(50, e.hist) end
      local cmd = (type(e) == "table" and type(e.cmd) == "string") and e.cmd or (list and "" or DEFAULT_CMDS[i])
      if cmd ~= "" then
        local res = CMD.parse(cmd, {})
        if res then apply(p, res) end
      end
    end
    local a = ok and type(v) == "table" and math.tointeger(v.active)
    active = (a and a >= 1 and a <= 4) and a or 1
  end

  function SHELL.setActive(i)
    i = math.tointeger(i)
    if not (i and panels[i]) or i == active then return end
    active = i
    complete = {items = {}, sel = 0, prefix = ""}
    savePanels()
  end

  ---------------------------------------------------------------- toasts

  function SHELL.toast(text, kind, ms)
    local t = {text = U.trim(tostring(text), 140), kind = kind or "info", at = U.now(), life = ms or TOAST_MS}
    for i, o in ipairs(toasts) do
      if o.text == t.text then
        toasts[i] = t
        return t
      end
    end
    toasts[#toasts + 1] = t
    while #toasts > 4 do table.remove(toasts, 1) end
    return t
  end
  function SHELL.toasts() return toasts end

  ---------------------------------------------------------------- commands

  -- Parses and runs `text` in panel i (default the active one). Returns the parsed command, or nil and the error.
  function SHELL.exec(text, i)
    local p = panels[i or active]
    if not p then return nil, {message = "no such panel"} end
    local res, err = CMD.parse(text, {sec = p.sec})
    if not res then
      p.err = err
      p.errAt = U.now()
      SKIN.sound("alert", 0.4)
      return nil, err
    end
    p.hist:push(res.raw or text)
    if p.res and p.res.text ~= res.text then
      p.back[#p.back + 1] = p.res.text
      while #p.back > 20 do table.remove(p.back, 1) end
    end
    apply(p, res)
    W.lineSet(p.line, "")
    complete = {items = {}, sel = 0, prefix = ""}
    savePanels()
    SKIN.sound("go", 0.5)
    U.emit("shell.exec", p, res)
    return res
  end

  -- Puts a command in a panel's line, and runs it when `run`.
  function SHELL.load(p, text, run)
    if type(p) == "number" then p = panels[p] end
    if not p then return end
    SHELL.setActive(p.i)
    if run then return SHELL.exec(text, p.i) end
    W.lineSet(p.line, text)
  end
  U.on("shell.load", function(p, text, run) SHELL.load(p, text, run) end)
  -- A press anywhere in a panel (its title, line or the function's own controls) makes it the active one.
  U.on("w.press", function(_, owner)
    if view == "open" and owner then SHELL.setActive(owner) end
  end)

  -- CANCEL: clears the line; on an empty line goes back to the panel's previous command.
  function SHELL.cancel()
    local p = panels[active]
    if p.line.text ~= "" then
      W.lineSet(p.line, "")
      complete = {items = {}, sel = 0, prefix = ""}
      return "cleared"
    end
    local prev = table.remove(p.back)
    if prev then
      local res = CMD.parse(prev, {sec = p.sec})
      if res then
        apply(p, res)
        savePanels()
        return "back"
      end
    end
    return "nothing"
  end

  -- A yellow key (F2..F12 or a click on the bar): on an empty line it runs the sector's own function, otherwise the
  -- key word is added to the line (NVDA US <F8> GP). Keys without a free source only say so.
  function SHELL.sectorKey(fkey)
    local key = CMD.FKEYS[fkey]
    if not key then return false end
    local def = CMD.KEYDEF[key]
    if def and def.free == false then
      SHELL.toast(fkey .. " " .. def.label .. ": no free source", "warn")
      SKIN.sound("alert", 0.3)
      return false
    end
    local p = panels[active]
    SKIN.sound("key", 0.4)
    if p.line.text:match("^%s*$") then
      return SHELL.exec(key) ~= nil
    end
    local t = p.line.text
    if not t:match("%s$") then t = t .. " " end
    W.lineSet(p.line, t .. key .. " ")
    return true
  end

  ---------------------------------------------------------------- autocomplete

  local function updateComplete(p)
    local word = p.line.text:match("(%S+)$") or ""
    if p.line.caret ~= #p.line.text or word == "" then
      complete = {items = {}, sel = 0, prefix = ""}
      return
    end
    if word == complete.prefix then return end
    local ok, items = pcall(CMD.complete, word, 6)
    complete = {items = ok and items or {}, sel = 0, prefix = word}
    -- nothing to add when the only match is the word itself
    if #complete.items == 1 and complete.items[1].text:upper() == word:upper() then complete.items = {} end
  end

  local function acceptComplete(p, idx)
    local it = complete.items[idx or (complete.sel > 0 and complete.sel or 1)]
    if not it then return false end
    local head = p.line.text:gsub("(%S+)$", "")
    W.lineSet(p.line, head .. it.text .. " ")
    complete = {items = {}, sel = 0, prefix = ""}
    return true
  end
  function SHELL.completion() return complete end

  ---------------------------------------------------------------- input ownership

  local function pointerActive()
    local ok, on = pcall(wum.input.pointerActive)
    return ok and on == true
  end

  local function myTurn()
    local ok, t = pcall(wum.game.turn)
    return ok and type(t) == "table" and t.mine == true
  end
  SHELL.myTurn = myTurn

  local function pointerOn()
    local o = {release = "manual"}
    local tex, hot = SKIN.cursor()
    if tex then
      o.cursor = tex
      if hot then o.hot = {x = hot.x or hot[1], y = hot.y or hot[2]} end
    end
    local ok, got, why = pcall(wum.input.pointer, true, o)
    if ok and got then return true end
    return false, ok and why or got
  end

  -- Takes the keyboard (and in a match the pointer) for the open window. Nothing while the pause menu is up.
  function SHELL.takeInput()
    if paused or view ~= "open" then return false end
    local ok, got = pcall(wum.input.focus, true)
    hasFocus = ok and got == true
    if LAYOUT.inMatch() and not pointerActive() then
      local pok, why = pointerOn()
      if not pok and why ~= "unavailable" then U.dlog("pointer refused", why) end
    end
    return hasFocus
  end

  function SHELL.releaseInput()
    if hasFocus then pcall(wum.input.focus, false) end
    hasFocus = false
    if pointerActive() then pcall(wum.input.pointer, false) end
    W.dropKeys()
    drag = nil
  end

  local function setView(v)
    if v == view then return end
    local was = view
    view = v
    W.dropKeys()
    W.acceptKeys = v == "open" and not paused
    if v == "open" then
      SHELL.takeInput()
    else
      SHELL.releaseInput()
    end
    for i, p in ipairs(panels) do FN.setVisible(p, v == "open" and shown[i] == true) end
    if (was == "open") ~= (v == "open") then U.emit("terminal", v == "open") end
    U.emit("shell.view", v, was)
  end
  SHELL.setView = setView

  function SHELL.open()
    scene = LAYOUT.scene()
    if scene == "match" and myTurn() then
      setView("collapsed")
      return "collapsed"
    end
    setView("open")
    SKIN.sound("key", 0.4)
    return "open"
  end

  function SHELL.close()
    setView("closed")
    complete = {items = {}, sel = 0, prefix = ""}
    return "closed"
  end

  -- The hotkey: closed -> open (collapsed on my turn); open -> closed, except that an open window that lost its input
  -- (the overlay, Alt+Tab) takes it back first; collapsed -> open on someone else's turn, closed on mine.
  function SHELL.toggle()
    scene = LAYOUT.scene()
    if view == "closed" then return SHELL.open() end
    if view == "collapsed" then
      if scene == "match" and myTurn() then return SHELL.close() end
      setView("open")
      return "open"
    end
    if not paused and not hasFocus then
      SHELL.takeInput()
      return "open"
    end
    return SHELL.close()
  end

  -- This machine's turn started: drop focus and the pointer at once and collapse to the tape.
  function SHELL.myTurnStarted()
    if view == "open" then setView("collapsed") end
  end

  -- The pause menu (or a frontend popup) came up or went away: fade and release, or take the input back.
  function SHELL.setPaused(on)
    on = on == true
    if on == paused then return end
    paused = on
    W.acceptKeys = view == "open" and not on
    if on then
      SHELL.releaseInput()
    elseif view == "open" then
      SHELL.takeInput()
    end
  end

  -- The scene changed (menu, lobby, match): leaving or entering a match closes the terminal, so it never holds the
  -- keyboard of a screen the player did not open it on.
  function SHELL.sceneChanged(newScene)
    newScene = newScene or LAYOUT.scene()
    local was = scene
    scene = newScene
    -- a match starting or ending (the attract demo too) can send the game's own key messages: drop them
    local im = LAYOUT.inMatch()
    if im ~= SHELL._wasInMatch then
      SHELL._wasInMatch = im
      if view == "open" then W.muteKeys(600) end
    end
    if (was == "match") ~= (newScene == "match") and view ~= "closed" then SHELL.close() end
  end

  -- Every half second: keep the open window's input (core ends focus on Alt+Tab, the overlay or Esc).
  function SHELL.maintain()
    local sc = LAYOUT.scene()
    if sc ~= scene or LAYOUT.inMatch() ~= SHELL._wasInMatch then SHELL.sceneChanged(sc) end
    if view ~= "open" or paused then return end
    if scene == "match" and myTurn() then
      setView("collapsed")
      return
    end
    local ok, got = pcall(wum.input.focus, true)
    hasFocus = ok and got == true
    if LAYOUT.inMatch() and not pointerActive() then pointerOn() end
  end

  ---------------------------------------------------------------- keyboard

  local function cyclePanel(dir)
    local split = LAYOUT.split(scene)
    local n = LAYOUT.maximised(scene) and 1 or split
    if n <= 1 then return end
    local i = active + dir
    if i > n then i = 1 elseif i < 1 then i = n end
    SHELL.setActive(i)
  end

  -- Applies the queued keyboard events to the active panel. Esc arrives after core already ended focus (and the
  -- pointer): a line with text is cleared and the input taken back; an empty line closes the terminal.
  -- More key events in one frame than a person types: the game's own key messages. The attract demo sends its control
  -- letters, "adwsqerfzx[]oiqevb" and a Tab, as it starts and again as it ends and the menu comes back (gt-ch-1 and
  -- fx-ch saw them land in the line while the scene loaded and long after the demo was left, so this is checked at
  -- every moment, not only around a match edge). A person sends a few events a frame; more than BURST in one frame, or
  -- in WINDOW_MS across frames, is the game. Keys the debug hook injects are not counted.
  -- A burst spread over frames has its head applied before the window trips: each frame remembers the active line as it
  -- was before its keys, and a trip puts back the line of the oldest frame in the window that held more than one key's
  -- events (HEAD_MIN or more). A person's single keys just before a burst stay.
  SHELL.BURST = 14
  SHELL.WINDOW_MS = 100
  SHELL.HEAD_MIN = 3
  local recent = {}   -- {at, n, panel, text, caret} of the last frames' real key events
  local function gameBurst(q, p)
    local n = 0
    for _, e in ipairs(q) do
      if (e.kind == "char" or (e.kind == "key" and e.down ~= false)) and not e.injected then n = n + 1 end
    end
    local now = U.now()
    local total, keep = n, {}
    for _, r in ipairs(recent) do
      if now - r.at < SHELL.WINDOW_MS then keep[#keep + 1] = r; total = total + r.n end
    end
    if n > 0 then
      keep[#keep + 1] = {at = now, n = n, panel = p, text = p and p.line.text, caret = p and p.line.caret}
    end
    recent = keep
    if total <= SHELL.BURST then return false end
    for _, r in ipairs(keep) do
      if r.n >= SHELL.HEAD_MIN then return true, r end
    end
    return true
  end
  SHELL.gameBurst = gameBurst

  function SHELL.handleKeys()
    local q = W.takeKeys()
    if view ~= "open" or paused then return end
    local p = panels[active]
    local burst, first = gameBurst(q, p)
    if burst then
      U.dlog("dropped a burst of", #q, "key events from the game")
      if first and first.panel and first.text and first.panel.line.text ~= first.text then
        U.dlog("put back the line the burst's head changed")
        first.panel.line.text, first.panel.line.caret = first.text, first.caret
        complete = {items = {}, sel = 0, prefix = ""}
        updateComplete(first.panel)
      end
      recent = {}
      W.muteKeys(400)   -- and the tail of it, should it spill into the next frame
      return
    end
    for _, e in ipairs(q) do
      if view ~= "open" then break end
      if e.kind == "key" and e.down ~= false and e.ctrl and type(e.key) == "string" and e.key:match("^[1-4]$") then
        SHELL.setActive(tonumber(e.key))
        p = panels[active]
      else
        local a = W.lineKey(p.line, e)
        if a == "submit" then
          if complete.sel > 0 then acceptComplete(p)
          elseif p.line.text:match("%S") then SHELL.exec(p.line.text) end
        elseif a == "cancel" then
          if p.line.text ~= "" then
            W.lineSet(p.line, "")
            complete = {items = {}, sel = 0, prefix = ""}
            SHELL.takeInput()
          else
            SHELL.close()
          end
        elseif a == "tab" then
          if e.ctrl then cyclePanel(e.shift and -1 or 1); p = panels[active]
          else acceptComplete(p) end
        elseif a == "up" or a == "down" then
          if #complete.items > 0 then
            local n = #complete.items
            complete.sel = a == "down" and (complete.sel % n) + 1 or ((complete.sel - 2) % n) + 1
          elseif p.line.text == "" and FN.onKey(p, a, e) then
            -- the function scrolled
          elseif a == "up" then
            W.lineSet(p.line, p.hist:prev(p.line.text))
          else
            local nx = p.hist:next()
            if nx then W.lineSet(p.line, nx) end
          end
        elseif a == "pgup" or a == "pgdn" then
          FN.onKey(p, a, e)
        elseif a == "F1" then
          SHELL.exec("HELP")
        elseif a and a:match("^F%d") then
          SHELL.sectorKey(a)
        elseif a == "changed" then
          p.err = nil
        end
        if a == "changed" or a == "submit" or a == "cancel" then updateComplete(p) end
      end
    end
  end

  ---------------------------------------------------------------- the tape

  local tapeCells = nil   -- {key, items, total}: the tape's cells for one model revision and size

  local function tapeList()
    if tapeSecs then return tapeSecs end
    tapeSecs = {}
    for _, t in ipairs(TAPE_DEFAULT) do
      local res = CMD.parse(t, {})
      if res and res.sec then tapeSecs[#tapeSecs + 1] = res.sec end
    end
    return tapeSecs
  end

  -- The tape's securities (the W function sets the player's watchlist here).
  function SHELL.setTapeList(secs)
    tapeSecs = type(secs) == "table" and secs or nil
    if NET.subscribe then pcall(NET.subscribe, "tape", {kind = "quote", secs = tapeList(), tape = true}) end
  end
  function SHELL.tapeSecs() return tapeList() end

  local function quoteOf(sec)
    if MODEL.quote and sec.sym then
      local ok, q = pcall(MODEL.quote, sec.sym)
      if ok and type(q) == "table" then return q end
    end
    return nil
  end

  local function flashOf(sec)
    if MODEL.flashOf and sec.sym then
      local ok, d = pcall(MODEL.flashOf, sec.sym)
      if ok and type(d) == "number" then return d end
    end
    return 0
  end

  -- One scrolling line of the watchlist inside a rect: ticker, last, change with an arrow, green or red, flashing on
  -- a change. Cells without data show a dash; nothing is made up.
  function SHELL.drawTape(x0, y0, x1, y1, size)
    local s = SKIN.s
    tapeShown = true
    local list = tapeList()
    if #list == 0 or x1 - x0 < 40 * s then return end
    size = size or 14 * s
    local h = y1 - y0
    -- the cells only change with the data: built once per model revision (the tape still moves every frame)
    local key = string.format("%s|%d|%.3f|%.4f", tostring(list), MODEL.rev, size, s)
    local items, total
    if tapeCells and tapeCells.key == key then
      items, total = tapeCells.items, tapeCells.total
    else
      items, total = {}, 0
    end
    for _, sec in ipairs(items[1] == nil and list or {}) do
      local q = quoteOf(sec)
      local label = sec.ticker or "?"
      local price, chg, rgb = "-", "", C.white
      if q and q.last then
        price = U.fmtPrice(q.last)
        if q.chgPct then
          chg = (q.chgPct > 0 and "\u{25B2}" or q.chgPct < 0 and "\u{25BC}" or "") .. U.fmtNum(math.abs(q.chgPct), 2) .. "%"
          rgb = q.chgPct > 0 and C.up or q.chgPct < 0 and C.down or C.white
        end
      end
      local wl = SKIN.measure(label .. " ", size, "head")
      local wp = SKIN.measure(price .. " ", size, "head")
      local wc = SKIN.measure(chg, size, "head")
      local w = wl + wp + wc + 28 * s
      items[#items + 1] = {sec = sec, label = label, price = price, chg = chg, rgb = rgb, wl = wl, wp = wp, w = w}
      total = total + w
    end
    tapeCells = {key = key, items = items, total = total}
    local off = (U.now() / 1000 * TAPE_PX_PER_SEC * s) % total
    SKIN.clip(x0, y0, x1, y1)
    local x = x0 - off
    while x < x1 do
      for _, it in ipairs(items) do
        if x + it.w > x0 and x < x1 then
          local fl = flashOf(it.sec)
          if fl ~= 0 then SKIN.rect(x - 4 * s, y0 + 2 * s, x + it.w - 20 * s, y1 - 2 * s, fl > 0 and C.up or C.down, 0.35) end
          SKIN.text(x, y0 - s, it.label, size, C.amber, {kind = "head", vcenter = h})
          SKIN.text(x + it.wl, y0 - s, it.price, size, C.white, {kind = "head", vcenter = h})
          if it.chg ~= "" then SKIN.text(x + it.wl + it.wp, y0 - s, it.chg, size, it.rgb, {kind = "head", vcenter = h}) end
        end
        x = x + it.w
        if x >= x1 then break end
      end
    end
    SKIN.clipEnd()
  end

  ---------------------------------------------------------------- pieces of the window

  -- The CHOAM mark: three interlocking rings (the spice glyph) drawn as strokes, or a diamond without the batched API.
  local function drawMark(x, y, size)
    local r = size * 0.24
    local cx, cy = x + size / 2, y + size / 2
    local centres = {{cx - r * 0.75, cy + r * 0.45}, {cx + r * 0.75, cy + r * 0.45}, {cx, cy - r * 0.8}}
    if SKIN.D.hudPolyline then
      local cols = {C.amber, C.yellowKey, C.cyan}
      for k, c in ipairs(centres) do
        local pts = {}
        for a = 0, 15 do
          local t = a / 16 * math.pi * 2
          pts[#pts + 1] = c[1] + math.cos(t) * r
          pts[#pts + 1] = c[2] + math.sin(t) * r
        end
        pcall(SKIN.D.hudPolyline, pts, SKIN.col(cols[k]), math.max(1.5, size * 0.08),
          {closed = true, outline = SKIN.col(C.black), outlineWidth = math.max(1, size * 0.04)})
      end
    else
      SKIN.text(cx, y, "\u{25C6}", size, C.amber, {align = "center", vcenter = size})
    end
  end
  SHELL.drawMark = drawMark

  local STATUS_RGB = {open = C.up, pre = C.amber, post = C.amber, closed = C.down}

  local function clockText()
    local now = os.time()
    local state, label = U.marketStatus(now)
    return U.nyFormat(now, "%H:%M") .. " NY", "\u{25CF} " .. label, STATUS_RGB[state] or C.white
  end
  SHELL.clockText = clockText

  local function drawTitleBand(x0, y0, x1, y1, wx0, wx1)
    local s = SKIN.s
    local h = y1 - y0
    -- the drag handle first: the buttons claimed after it are on top
    if W.region("drag:title", x0, y0, x1, y1, "arrow") then
      -- a double-click on the window title puts the window back at the scene's default place
      local c = W.clicked("drag:title")
      if c and c.double then
        LAYOUT.resetPlace(scene)
      end
    end
    local mk = h * 0.9
    drawMark(x0 + 12 * s, y0 + (h - mk) / 2, mk)
    local tx = x0 + 16 * s + mk
    SKIN.text(tx, y0 - 2 * s, "CHOAM", 22 * s, C.cream, {kind = "display", vcenter = h})
    tx = tx + SKIN.measure("CHOAM", 22 * s, "display") + 14 * s
    -- right side: close, clock and market status, split buttons
    local is = h * 0.78
    local bx = x1 - 10 * s - is
    if W.iconButton("win.close", "close", bx, y0 + (h - is) / 2, is, {tip = "Close (" .. (CFG.hotkeyKey("open") or "")
      .. " or Esc on an empty line)"}) then SHELL.close() end
    local t1, t2, rgb = clockText()
    local w2 = SKIN.measure(t2, 14 * s, "head")
    local w1 = SKIN.measure(t1 .. "  ", 14 * s, "head")
    bx = bx - 12 * s - w2
    SKIN.text(bx, y0 - s, t2, 14 * s, rgb, {kind = "head", vcenter = h})
    bx = bx - w1
    SKIN.text(bx, y0 - s, t1, 14 * s, C.white, {kind = "head", vcenter = h})
    local split = LAYOUT.split(scene)
    for _, n in ipairs{4, 2, 1} do
      bx = bx - 8 * s - is
      if W.iconButton("win.split" .. n, "split" .. n, bx, y0 + (h - is) / 2, is,
        {on = split == n and not LAYOUT.maximised(scene), tip = n .. (n == 1 and " panel" or " panels")}) then
        LAYOUT.setSplit(scene, n)
        if active > n and n > 1 then SHELL.setActive(1) end
      end
    end
    -- the tape between the wordmark and the buttons: it moves every frame, so the caller draws it (SHELL.drawTape)
    return tx, bx - 14 * s
  end

  local function statusText(p)
    local st = p.status
    if p.err then return p.err.message or "error", C.down end
    if type(st) ~= "table" then
      if p.fn and not FN.implemented(p.fn) then return p.fn .. ": no view in this build", C.off end
      return p.fn and (p.fn .. " ready") or "Type a command and press GO", C.off
    end
    local parts = {}
    if st.src then parts[#parts + 1] = tostring(st.src) end
    if U.num(st.delayMin) then parts[#parts + 1] = st.delayMin == 0 and "real time" or ("D " .. st.delayMin .. "m") end
    if U.num(st.fetchedAt) then parts[#parts + 1] = "fetched " .. U.fmtAge(os.time() - st.fetchedAt) .. " ago" end
    if st.stale then parts[#parts + 1] = "STALE" elseif st.cached then parts[#parts + 1] = "cached" end
    if st.note then parts[#parts + 1] = tostring(st.note) end
    if st.attribution and st.attribution ~= "" then parts[#parts + 1] = tostring(st.attribution) end
    return table.concat(parts, "  \u{00B7}  "), st.stale and C.amber or C.white
  end
  SHELL.statusText = statusText

  local function drawStatus(x0, y0, x1, y1)
    local s = SKIN.s
    local p = panels[active]
    local h = y1 - y0
    local text, rgb = statusText(p)
    local right = active .. "/" .. (LAYOUT.maximised(scene) and 1 or LAYOUT.split(scene))
    local rw = SKIN.measure(right, 13 * s)
    SKIN.text(x0 + 6 * s, y0, text, 13 * s, rgb, {vcenter = h, maxWidth = x1 - x0 - rw - 24 * s})
    SKIN.text(x1 - 6 * s, y0, right, 13 * s, C.cream, {vcenter = h, align = "right"})
  end

  local function drawFkeys(x0, y0, x1, y1)
    local s = SKIN.s
    local keys = {{"F1", "grey", "F1 HELP", true, "HELP <GO>: every function", "HELP"}}
    for _, k in ipairs(CMD.KEYBAR) do
      local def = CMD.KEYDEF[k.key]
      local sector = def and def.label:upper() or k.key
      keys[#keys + 1] = {k.fkey, "yellow", k.fkey .. " " .. sector, k.free,
        k.free and (k.key .. " key") or "no free source", sector}
    end
    local gap = 6 * s
    local extra = 1.25
    local units = #keys + 2 * extra
    local kw = (x1 - x0 - gap * (#keys + 1)) / units
    local size = math.min(17 * s, kw * 0.17)
    -- a narrow window stacks the legends (F8 over EQUITY) instead of shrinking them under a readable size
    local stack = false
    for _, k in ipairs(keys) do
      if SKIN.measure(k[3], 13 * s, SKIN.keyKind(k[2], k[4] and "normal" or "off")) > kw - 16 * s then stack = true end
    end
    if stack then size = math.max(size, 13 * s) end
    local x = x0
    for _, k in ipairs(keys) do
      if W.key("fkey." .. k[1], k[2], x, y0, x + kw, y1, stack and k[1] or k[3], {enabled = k[4], tip = k[5],
        size = size / s, sub = stack and k[6] or nil}) then
        if k[1] == "F1" then SHELL.exec("HELP") else SHELL.sectorKey(k[1]) end
      end
      x = x + kw + gap
    end
    x = x + gap
    local bw = kw * extra
    if W.key("fkey.cancel", "red", x, y0, x + bw, y1, "CANCEL", {size = size / s, tip = "Clear the line (Esc)"}) then
      SKIN.sound("key", 0.4)
      SHELL.cancel()
    end
    x = x + bw + gap
    if W.key("fkey.go", "green", x, y0, math.min(x + bw, x1), y1, "GO", {size = size / s, tip = "Run the line (Enter)"}) then
      local p = panels[active]
      if p.line.text:match("%S") then SHELL.exec(p.line.text) end
    end
  end

  local function drawComplete(p, x0, y0, x1)
    local s = SKIN.s
    local items = complete.items
    if #items == 0 then return end
    local rowH = 24 * s
    local w = math.min(x1 - x0, 520 * s)
    local h = #items * rowH + 8 * s
    SKIN.nine("tooltip", x0, y0, x0 + w, y0 + h)
    for k, it in ipairs(items) do
      local ry = y0 + 4 * s + (k - 1) * rowH
      local id = "complete." .. k
      W.region(id, x0 + 4 * s, ry, x0 + w - 4 * s, ry + rowH)
      if k == complete.sel or (W.inside(x0, ry, x0 + w, ry + rowH) and W.active) then
        SKIN.rect(x0 + 4 * s, ry, x0 + w - 4 * s, ry + rowH, C.hilite, 0.9)
      end
      local on = k == complete.sel
      SKIN.text(x0 + 12 * s, ry, it.text, 14 * s, on and C.keyInk or C.amber, {kind = on and "tag" or "head",
        vcenter = rowH})
      SKIN.text(x0 + 140 * s, ry, it.label or "", 13 * s, on and C.keyInk or C.white,
        {kind = on and "tag" or "head", vcenter = rowH, maxWidth = w - 150 * s})
      if W.clicked(id) then acceptComplete(p, k) end
    end
  end

  -- Everything a panel's view reads besides its data and the clock (SKIN.cached): a change draws it again.
  local function cacheSig(p, r, isActive)
    local mx, my = W.mx, W.my
    if not (mx and W.inside(r[1], r[2], r[3], r[4])) then mx, my = -1, -1 end
    return string.format("%d|%d|%s|%.1f|%.1f|%.1f|%.1f|%.4f|%.3f|%s|%s|%s|%.1f|%.1f", U.rev, MODEL.rev, tostring(p.fn),
      r[1], r[2], r[3], r[4], SKIN.s, SKIN.alpha, tostring(W.active), tostring(isActive), tostring(hasFocus), mx, my)
  end

  -- A panel's frame, title tab, maximise button and command line (cached like its view: the caret asks for its blink).
  local function panelChrome(p, parts, x0, y0, x1, y1, isActive)
    local s = SKIN.s
    W.region("panel." .. p.i, x0, y0, x1, y1, "arrow")
    SKIN.nine(isActive and "frame_on" or "frame", x0, y0, x1, y1)
    -- title tab: amber on the active panel
    local t = parts.title
    local th = t[4] - t[2]
    W.region("ptitle." .. p.i, t[1], t[2], t[3], t[4], "hand")
    SKIN.nine(isActive and "tab_on" or "tab", t[1] + 6 * s, t[2] + 4 * s, t[3] - 6 * s, t[4])
    local is = th * 0.66
    local maxed = LAYOUT.maximised(scene) == p.i
    local title = p.i .. "  " .. FN.title(p)
    SKIN.text(t[1] + 18 * s, t[2] + 3 * s, title, 16 * s, isActive and C.keyInk or C.white,
      {kind = isActive and "tag" or "head", vcenter = th - 4 * s, maxWidth = t[3] - t[1] - is - 40 * s})
    if W.iconButton("pmax." .. p.i, maxed and "split4" or "split1", t[3] - 14 * s - is, t[2] + (th - is) / 2 + 2 * s, is,
      {tip = maxed and "Restore" or "Maximise (or double-click the title)"}) then
      LAYOUT.toggleMax(scene, p.i)
      SHELL.setActive(p.i)
    end
    local c = W.clicked("ptitle." .. p.i)
    if c then
      SHELL.setActive(p.i)
      if c.double then LAYOUT.toggleMax(scene, p.i) end
    end
    -- the command line
    local cm = parts.cmd
    W.region("pcmd." .. p.i, cm[1], cm[2], cm[3], cm[4], "ibeam")
    local hint = nil
    if isActive and p.err and p.err.fixes and p.err.fixes[1] and p.line.text ~= "" then hint = "? " .. p.err.fixes[1] end
    W.drawLine(p.line, cm[1], cm[2], cm[3], cm[4], {focused = isActive and hasFocus and W.active, hint = hint,
      size = 16 * s, placeholder = isActive and (hasFocus and "" or "click here to type") or ""})
    if W.clicked("pcmd." .. p.i) then
      SHELL.setActive(p.i)
      if not hasFocus then SHELL.takeInput() end
    end
    if W.clicked("panel." .. p.i) then SHELL.setActive(p.i) end
  end

  -- The same for the window's bands (title, status line, F-key bar).
  local function chromeSig(r)
    local mx, my = W.mx, W.my
    if not (mx and W.inside(r[1], r[2], r[3], r[4])) then mx, my = -1, -1 end
    return string.format("%d|%d|%.1f|%.1f|%.1f|%.1f|%.4f|%.3f|%s|%s|%.1f|%.1f", U.rev, MODEL.rev, r[1], r[2], r[3], r[4],
      SKIN.s, SKIN.alpha, tostring(W.active), tostring(hasFocus), mx, my)
  end

  local function drawPanel(p, x0, y0, x1, y1)
    local s = SKIN.s
    local isActive = p.i == active
    local parts = LAYOUT.panelParts(x0, y0, x1, y1, s)
    W.owner = p.i
    if W.anyHeld() then
      panelChrome(p, parts, x0, y0, x1, y1, isActive)
    else
      local pr = {x0, y0, x1, y1}
      SKIN.cached("chrome" .. p.i, cacheSig(p, pr, isActive) .. "|" .. tostring(LAYOUT.maximised(scene)) .. "|"
        .. p.line.text, panelChrome, p, parts, x0, y0, x1, y1, isActive)
    end
    -- the function's view
    local ct = parts.content
    if ct[4] - ct[2] > 10 * s then
      SKIN.clip(ct[1], ct[2], ct[3], ct[4])
      local t0 = SHELL.perf and os.clock()
      local ok, err
      if W.anyHeld() then
        ok, err = pcall(FN.draw, p, ct[1], ct[2], ct[3], ct[4])
      else
        ok, err = pcall(SKIN.cached, "panel" .. p.i, cacheSig(p, ct, isActive), FN.draw, p, ct[1], ct[2], ct[3], ct[4])
      end
      if t0 then SHELL.perf[p.fn or "-"] = (SHELL.perf[p.fn or "-"] or 0) + (os.clock() - t0) * 1000 end
      SKIN.clipEnd()
      if not ok then
        p.drawErrors = (p.drawErrors or 0) + 1
        if p.drawErrors <= 3 then U.log("error", "panel", p.i, p.fn, err) end
        FN.message(ct[1], ct[2], ct[3], ct[4], (p.fn or "?") .. " failed to draw", C.down, tostring(err):sub(1, 120))
      end
    end
    -- the error line under the command, over the content
    if p.err and isActive then
      local cm = parts.cmd
      local e = p.err
      local msg = e.message or "error"
      if e.suggestions and e.suggestions[1] then msg = msg .. "  Did you mean " .. e.suggestions[1] .. "?" end
      local ew = math.min(SKIN.measure(msg, 14 * s) + 28 * s, cm[3] - cm[1])
      SKIN.nine("tooltip", cm[1], cm[4] + 2 * s, cm[1] + ew, cm[4] + 30 * s)
      SKIN.text(cm[1] + 14 * s, cm[4] + 1 * s, msg, 14 * s, C.down, {vcenter = 28 * s, maxWidth = ew - 24 * s})
    end
    W.owner = nil
    return parts
  end

  local function windowRect()
    if drag and drag.rect then return drag.rect[1], drag.rect[2], drag.rect[3], drag.rect[4] end
    return LAYOUT.windowRect(scene)
  end
  SHELL.windowRect = windowRect

  -- Moving the window by its title band and resizing it by the corner grip; stored per scene on release.
  local function updateDrag(x0, y0, x1, y1)
    local s = SKIN.s
    local Wd, Hd = LAYOUT.windowSize()
    local hm, hr = W.held("drag:title"), W.held("drag:grip")
    if not drag and (hm or hr) and W.mx and (W.anyHeld()) then
      local h = hm or hr
      drag = {kind = hm and "move" or "resize", sx = h.x or W.mx, sy = h.y or W.my, r0 = {x0, y0, x1, y1}}
    end
    if not drag then return end
    if not (W.held(drag.kind == "move" and "drag:title" or "drag:grip")) then
      if drag.rect and drag.moved then
        LAYOUT.setWindowRect(scene, drag.rect[1], drag.rect[2], drag.rect[3], drag.rect[4], Wd, Hd)
      end
      drag = nil
      return
    end
    if not W.mx then return end
    local dx, dy = W.mx - drag.sx, W.my - drag.sy
    if math.abs(dx) + math.abs(dy) > 3 then drag.moved = true end
    local r = drag.r0
    if drag.kind == "move" then
      local w, h = r[3] - r[1], r[4] - r[2]
      local nx = U.clamp(r[1] + dx, 0, math.max(0, Wd - w))
      local ny = U.clamp(r[2] + dy, 0, math.max(0, Hd - h))
      drag.rect = {nx, ny, nx + w, ny + h}
    else
      local nx1 = U.clamp(r[3] + dx, r[1] + LAYOUT.MIN_W * s, Wd)
      local ny1 = U.clamp(r[4] + dy, r[2] + LAYOUT.MIN_H * s, Hd)
      drag.rect = {r[1], r[2], nx1, ny1}
    end
  end
  function SHELL.dragging() return drag end

  -- The open window.
  function SHELL.drawWindow()
    local s = SKIN.s
    local x0, y0, x1, y1 = windowRect()
    updateDrag(x0, y0, x1, y1)
    x0, y0, x1, y1 = windowRect()
    local tb = SKIN.titleBar(s)
    local b = LAYOUT.bands(x0, y0, x1, y1, s, tb)
    -- the whole window takes the mouse first; everything claimed after it sits on top
    W.region("win", x0, y0, x1, y1, "arrow")
    SKIN.nine("frame_title", x0, y0, x1, y1)
    local bt = b.title
    local tape0, tape1
    if W.anyHeld() then
      tape0, tape1 = drawTitleBand(bt[1], bt[2], bt[3], bt[4], x0, x1)
    else
      -- the clock shows minutes: the band's record lasts at most a second anyway
      tape0, tape1 = SKIN.cached("title", chromeSig(bt) .. "|" .. LAYOUT.split(scene) .. "|"
        .. tostring(LAYOUT.maximised(scene)), drawTitleBand, bt[1], bt[2], bt[3], bt[4], x0, x1)
    end
    if tape0 and tape1 - tape0 > 80 * s then
      SKIN.nine("tape", tape0, bt[2] + 3 * s, tape1, bt[4] - 4 * s)
      SHELL.drawTape(tape0 + 10 * s, bt[2] + 3 * s, tape1 - 10 * s, bt[4] - 4 * s, 14 * s)
    end
    -- panels
    local split = LAYOUT.split(scene)
    local maxi = LAYOUT.maximised(scene)
    if not maxi and split > 1 and active > split then active = 1 end
    local rects = LAYOUT.panelRects(b.body[1], b.body[2], b.body[3], b.body[4], split, maxi, active, LAYOUT.REF.gap * s)
    local now = {}
    local activeParts = nil
    for i = 1, 4 do
      local r = rects[i]
      if r then
        now[i] = true
        local parts = drawPanel(panels[i], r[1], r[2], r[3], r[4])
        if i == active then activeParts = parts end
      end
    end
    for i = 1, 4 do
      if (now[i] == true) ~= (shown[i] == true) then FN.setVisible(panels[i], now[i] == true) end
    end
    shown = now
    local bs, bf = b.status, b.fbar
    if W.anyHeld() then
      drawStatus(bs[1], bs[2], bs[3], bs[4])
      drawFkeys(bf[1], bf[2], bf[3], bf[4])
    else
      -- the status line shows ages in seconds: os.time() is part of its key
      SKIN.cached("status", chromeSig(bs) .. "|" .. active .. "|" .. os.time() .. "|" .. tostring(LAYOUT.split(scene))
        .. "|" .. tostring(LAYOUT.maximised(scene)), drawStatus, bs[1], bs[2], bs[3], bs[4])
      SKIN.cached("fkeys", chromeSig(bf), drawFkeys, bf[1], bf[2], bf[3], bf[4])
    end
    -- the resize grip
    local g = b.grip
    W.region("drag:grip", g[1], g[2], g[3], g[4], "hand")
    local gs = (g[3] - g[1])
    for k = 1, 3 do
      local o = gs * k / 4
      SKIN.D.hudLine(g[3] - o, g[4] - 3 * s, g[3] - 3 * s, g[4] - o, SKIN.col(C.black, 0.9), math.max(2, 2.5 * s))
    end
    -- the autocomplete list over everything else of the window
    if activeParts and hasFocus then
      local cm = activeParts.cmd
      drawComplete(panels[active], cm[1] + 20 * s, cm[4] + 2 * s, cm[3])
    end
    lastFrameStats.window = {x0, y0, x1, y1}
  end

  -- The strip in a match while the terminal is closed or collapsed: the tape and, collapsed, a pill.
  function SHELL.drawStrip(collapsed)
    local s = SKIN.s
    local Wd, Hd = LAYOUT.windowSize()
    local x0, y0, x1, y1 = LAYOUT.tapeRect(Wd, Hd, s)
    local tapeOn = CFG.get("tape") ~= "off"
    if tapeOn then
      SKIN.nine("tape", x0, y0, x1, y1)
      local pill = collapsed and 190 * s or 0
      SHELL.drawTape(x0 + 14 * s, y0, x1 - 14 * s - pill, y1, 15 * s)
    end
    if collapsed then
      local px1 = tapeOn and x1 - 6 * s or (Wd + 190 * s) / 2
      local px0 = px1 - 184 * s
      SKIN.nine("chip", px0, y0 + 3 * s, px1, y1 - 3 * s)
      drawMark(px0 + 8 * s, y0 + 6 * s, (y1 - y0) - 12 * s)
      SKIN.text(px0 + (y1 - y0) + 2 * s, y0 - s, "CHOAM: your turn", 14 * s, C.cream,
        {kind = "head", vcenter = y1 - y0, maxWidth = px1 - px0 - (y1 - y0) - 8 * s})
    end
  end

  -- The chip in menus and lobbies (setting showChip; hidden under a game popup).
  function SHELL.drawChip()
    local s = SKIN.s
    local Wd, Hd = LAYOUT.windowSize()
    local x0, y0, x1, y1 = LAYOUT.chipRect(Wd, Hd, s)
    W.region("chip", x0, y0, x1, y1, "hand")
    local st = W.state("chip", x0, y0, x1, y1, true)
    SKIN.nine("chip", x0, y0, x1, y1, {tint = st == "hover" and 0xFFF2D0 or 0xFFFFFF})
    local h = y1 - y0
    drawMark(x0 + 10 * s, y0 + 5 * s, h - 10 * s)
    SKIN.text(x0 + h + 6 * s, y0 - 2 * s, "CHOAM", 20 * s, st == "hover" and C.yellowKey or C.cream,
      {kind = "head", vcenter = h})
    W.tooltip("chip", x0, y0, x1, y1, "Open the CHOAM terminal (" .. (CFG.hotkeyKey("open") or "") .. ")")
    if W.clicked("chip") then SHELL.open() end
  end

  function SHELL.drawToasts()
    local now = U.now()
    for i = #toasts, 1, -1 do
      if now - toasts[i].at >= toasts[i].life then table.remove(toasts, i) end
    end
    local s = SKIN.s
    local Wd = LAYOUT.windowSize()
    local y = 46 * s
    for i = 1, math.min(#toasts, 3) do
      local t = toasts[i]
      local left = t.life - (now - t.at)
      local base = SKIN.alpha
      SKIN.alpha = base * U.clamp(left / 300, 0, 1) * U.clamp((now - t.at) / 150, 0, 1)
      local size = 20 * s
      local tw = math.min(SKIN.measure(t.text, size, "display"), Wd * 0.6)
      local icon = (t.kind == "warn" or t.kind == "error") and "warning" or nil
      local iw = icon and 30 * s or 0
      local w, h = tw + iw + 44 * s, 50 * s
      local x0 = (Wd - w) / 2
      SKIN.nine("toast", x0, y, x0 + w, y + h)
      local x = x0 + 20 * s
      if icon then
        SKIN.icon(icon, x, y + (h - 24 * s) / 2, 24 * s)
        x = x + iw
      end
      SKIN.text(x, y - 2 * s, t.text, size, t.kind == "error" and C.down or C.white, {kind = "display", vcenter = h,
        maxWidth = tw + 1})
      SKIN.alpha = base
      y = y + h + 6 * s
    end
  end

  -- One frame of every surface for the current view.
  function SHELL.draw()
    tapeShown = false
    -- A match starting or ending (the idle menu's attract demo too) makes the game send key messages of its own
    -- (measured: "adwsqerfzx[]oiqevb" and a Tab as the demo began): they arrive with this frame's events, before
    -- the scene event, so a change seen here drops the queue at once.
    -- Those keys can land a frame or two before the match shows, so each line keeps its last texts and goes back to
    -- the one it had a moment before the change.
    local im = LAYOUT.inMatch()
    if im ~= SHELL._frameInMatch then
      if SHELL._frameInMatch ~= nil then SHELL._matchEdgeAt = U.now() end
      if SHELL._frameInMatch ~= nil and view == "open" then
        W.muteKeys(800)
        local cut = U.now() - 700
        for _, p in ipairs(panels) do
          local keep = nil
          for _, h in ipairs(p.lineLog or {}) do
            if h.at <= cut then keep = h.text end
          end
          if keep and keep ~= p.line.text then W.lineSet(p.line, keep) end
          p.lineLog = nil
        end
      end
      SHELL._frameInMatch = im
    end

    local u = nil
    local okU, ui = pcall(wum.game.ui)
    if okU and type(ui) == "table" then u = ui end
    local pauseNow = u ~= nil and u.pause == true
    if pauseNow ~= paused then SHELL.setPaused(pauseNow) end
    if view == "open" then
      -- Test aid (Debug hooks on): keep the keyboard every frame. Core ends focus on every frame a test instance is
      -- not the foreground window, and the harness's window messages must still find it held.
      if CFG.get("debug") and not paused and not (LAYOUT.inMatch() and myTurn()) then
        local ok, got = pcall(wum.input.focus, true)
        hasFocus = ok and got == true
      end
      SHELL.handleKeys()
      if paused then
        SKIN.alpha, W.active = 0.3, false
      end
      SHELL.drawWindow()
      SKIN.alpha, W.active = 1, true
    elseif scene == "match" then
      local tapeSetting = CFG.get("tape")
      if view == "collapsed" then
        SHELL.drawStrip(true)
      elseif tapeSetting == "always" or (tapeSetting == "others" and not myTurn()) then
        SHELL.drawStrip(false)
      end
    elseif CFG.get("showChip") and not paused then
      SHELL.drawChip()
    end
    SHELL.drawToasts()
    W.drawTooltip()
    -- each line's recent texts, for the revert above (logged after this frame's keys were applied)
    for _, p in ipairs(panels) do
      local log = p.lineLog
      if not log then
        log = {{at = U.now() - 1e6, text = p.line.text}}
        p.lineLog = log
      end
      if log[#log].text ~= p.line.text then
        log[#log + 1] = {at = U.now(), text = p.line.text}
        if #log > 12 then table.remove(log, 1) end
      end
    end

    if NET.setVisible and tapeShown ~= SHELL._tapeWasShown then
      SHELL._tapeWasShown = tapeShown
      pcall(NET.setVisible, "tape", tapeShown)
    end
  end

  -- Hands the shell's state to the debug hook and the tests.
  function SHELL.state()
    local list = {}
    for i, p in ipairs(panels) do
      list[i] = {cmd = p.res and p.res.text or "", line = p.line.text, fn = p.fn, err = p.err and p.err.message or nil,
        shown = shown[i] == true}
    end
    return {view = view, scene = scene, paused = paused, focus = hasFocus, pointer = pointerActive(), active = active,
      split = LAYOUT.split(scene), max = LAYOUT.maximised(scene), panels = list, window = lastFrameStats.window,
      completions = #complete.items, toasts = #toasts}
  end

  function SHELL.init()
    restorePanels()
    scene = LAYOUT.scene()
    SHELL._wasInMatch = LAYOUT.inMatch()
    if NET.subscribe then pcall(NET.subscribe, "tape", {kind = "quote", secs = tapeList(), tape = true, visible = false}) end
  end
end
