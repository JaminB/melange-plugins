-- main: wires the pieces together. The terminal itself arrives with the shell fragment; the scaffold only loads, reads
-- its settings, registers the open hotkey and answers CHOAM.parse.
do
  U.on("hotkey", function(name)
    if name == "open" then U.dlog("open hotkey pressed (the terminal is not built yet)") end
  end)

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
