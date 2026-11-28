-- main: wires the pieces together. The open hotkey (Ctrl+Shift+T by default) toggles the terminal; the game's events
-- drive the shell: a turn of this machine's player collapses it to the tape (focus and pointer dropped at once), the
-- pause menu fades it and releases the pointer, a scene change between a match and the menus closes it. One "screen"
-- draw callback runs every surface; a half-second timer keeps the open window's input.
do
  U.on("hotkey", function(name)
    if name == "open" then
      local v = SHELL.toggle()
      U.dlog("open hotkey:", v)
    end
  end)

  wum.events.on("melange.turn", U.guard("main.turn", function(ev)
    if type(ev) == "table" and ev.mine == true then SHELL.myTurnStarted() end
  end))

  wum.events.on("melange.ui", U.guard("main.ui", function(ev)
    if type(ev) == "table" and ev.pause ~= nil then SHELL.setPaused(ev.pause == true) end
  end))

  for _, name in ipairs{"melange.scene", "melange.match.start", "melange.match.end", "melange.lobby.enter",
    "melange.lobby.leave"} do
    wum.events.on(name, U.guard("main.scene", function() SHELL.sceneChanged() end))
  end

  function MAIN.draw()
    local t0 = SHELL.perf and os.clock()
    SKIN.ensure()
    SKIN.s = LAYOUT.scale()
    SKIN.alpha = 1
    W.beginFrame()
    SHELL.draw()
    SKIN.alpha, W.active = 1, true
    W.endFrame()
    if t0 then
      SHELL.perf.frames = (SHELL.perf.frames or 0) + 1
      SHELL.perf.draw = (SHELL.perf.draw or 0) + (os.clock() - t0) * 1000
    end
  end

  SHELL.init()
  wum.draw.on("screen", U.guard("draw", MAIN.draw))
  wum.timers.every(0.5, U.guard("maintain", SHELL.maintain))

  ---------------------------------------------------------------- debug and test hooks
  -- CHOAM.state() is always there (read-only). The others act on the terminal and work only while the "Debug hooks"
  -- setting is on: CHOAM.exec(cmd[, panel]), CHOAM.open(), CHOAM.close(), CHOAM.split(n), CHOAM.type(text) (the
  -- characters as if typed into the active line: the harness's documented fallback where key injection cannot reach
  -- a mod) and CHOAM.key(name[, {ctrl, shift}]) (one key press, e.g. "RETURN", "ESCAPE", "F8").
  function CHOAM.state() return SHELL.state() end
  -- "x0,y0,x1,y1" of a control's region as last drawn (read-only; the harness clicks controls by id).
  function CHOAM.rect(id)
    local x0, y0, x1, y1 = W.rectOf(id)
    if not x0 then return nil end
    return string.format("%.0f,%.0f,%.0f,%.0f", x0, y0, x1, y1)
  end

  local function debugOn()
    if CFG.get("debug") then return true end
    return false, "turn on the Debug hooks setting first"
  end

  -- CHOAM.debugPerf(true) starts timing the draw callback and each panel's view; CHOAM.debugPerf() reports the
  -- milliseconds per frame since it started (os.clock ticks in whole milliseconds, so use many frames); false stops.
  function CHOAM.debugPerf(on)
    local ok, why = debugOn()
    if not ok then return nil, why end
    if on == true then
      SHELL.perf = {}
      return "perf on"
    elseif on == false then
      SHELL.perf = nil
      return "perf off"
    end
    local p = SHELL.perf
    if not p or not p.frames then return "no frames yet" end
    local out = {}
    for k, v in pairs(p) do
      if k ~= "frames" then out[#out + 1] = string.format("%s=%.3f", k, v / p.frames) end
    end
    table.sort(out)
    return "frames=" .. p.frames .. " ms/frame: " .. table.concat(out, " ")
  end

  function CHOAM.exec(text, i)
    local ok, why = debugOn()
    if not ok then return nil, why end
    if SHELL.view() ~= "open" then SHELL.open() end
    local res, err = SHELL.exec(text, i)
    if not res then return nil, err and err.message end
    return res.text
  end

  function CHOAM.open()
    local ok, why = debugOn()
    if not ok then return nil, why end
    return SHELL.open()
  end

  function CHOAM.close()
    local ok, why = debugOn()
    if not ok then return nil, why end
    return SHELL.close()
  end

  -- Stores a window rect for the current scene, as the end of a drag does (the harness cannot hold a mouse button
  -- while it moves the mouse).
  function CHOAM.place(x0, y0, x1, y1)
    local ok, why = debugOn()
    if not ok then return nil, why end
    local a, b, c, d = LAYOUT.setWindowRect(SHELL.scene(), x0, y0, x1, y1)
    return string.format("%.0f,%.0f,%.0f,%.0f", a, b, c, d)
  end

  function CHOAM.split(n)
    local ok, why = debugOn()
    if not ok then return nil, why end
    return LAYOUT.setSplit(SHELL.scene(), n)
  end

  -- Queued like real keyboard events; the next frame applies them (only while the window is open and focused).
  function CHOAM.type(text)
    local ok, why = debugOn()
    if not ok then return nil, why end
    for _, cp in utf8.codes(tostring(text)) do W.inject({kind = "char", text = utf8.char(cp)}) end
    return true
  end

  function CHOAM.key(name, mods)
    local ok, why = debugOn()
    if not ok then return nil, why end
    local m = type(mods) == "table" and mods or {}
    W.inject({kind = "key", key = tostring(name), down = true, ctrl = m.ctrl == true, shift = m.shift == true})
    return true
  end

  -- Debug hook for the data layer before the terminal exists: CHOAM.debugQuotes() subscribes NVDA, ANT, SPX and BTC
  -- (polled while subscribed, even with the terminal closed) and returns one line per security: what the cell would
  -- say, the last price, the change and the age of the data. CHOAM.debugQuotes(false) unsubscribes.
  local dbgAt
  function CHOAM.debugQuotes(on)
    if on == false then
      NET.unsubscribe("debug")
      return "debug quotes off"
    end
    if not NET.subscription("debug") then
      local secs = {}
      for _, text in ipairs{"NVDA", "ANT", "SPX", "BTC"} do
        local r = CMD.parse(text, {})
        if r and r.sec then secs[#secs + 1] = r.sec end
      end
      NET.subscribe("debug", {kind = "quote", secs = secs, always = true, every = 30})
      dbgAt = os.time()
      NET.tick(os.time())
    end
    local now, lines = os.time(), {}
    for _, e in ipairs(NET.subscription("debug").secs) do
      local state, text = NET.priceState(e, now)
      local q = MODEL.quote(e.sym)
      local row = e.ticker .. " " .. state
      if q and q.last then
        row = row .. " " .. U.fmtPrice(q.last) .. " " .. U.fmtPct(q.chgPct) .. " " .. U.fmtAge(now - (q.fetchedAt or now))
          .. " via " .. tostring(q.src)
        if dbgAt and q.firstAt then row = row .. " (first data " .. (q.firstAt - dbgAt) .. " s after subscribe)" end
      elseif text then
        row = row .. " " .. text
      end
      lines[#lines + 1] = row
    end
    return table.concat(lines, "; ")
  end

  if wum.net then
    U.log("info", "CHOAM " .. VERSION .. " started; network feeds available")
  else
    U.log("info", "CHOAM " .. VERSION .. " started; this Melange has no wum.net, so data panels stay empty")
  end
end
