-- FN (src/85_fn_registry.lua): the function registry the panels run, on top of 45_cmd's mnemonic table (title, desc,
-- sample, needsSec, keys, args). A function file adds its view with FN.register(name, impl):
--
--   impl.subscribe(panel)            the panel now shows this function: NET.subscribe(panel.owner, ...) what it needs
--   impl.unsubscribe(panel)          optional; the default is NET.unsubscribe(panel.owner)
--   impl.draw(panel, x0, y0, x1, y1) draws the content area (the shell has set SKIN.s and a clip to the rect)
--   impl.onKey(panel, action, e)     optional: "up" "down" "pgup" "pgdn" "tab" while the command line is empty;
--                                    return true to take the key
--   impl.caption(panel)              optional: the panel title (default: the canonical command); `title` stays the
--                                    mnemonic's name in HELP
--
-- A panel is {i, owner = "p<i>", res (the parsed command), fn, sec, args, opts, line, hist, scroll, status, err}; it
-- may set panel.status = {src, delayMin, fetchedAt, cached, stale, attribution, note} for the status line.
-- This file also holds the two functions the shell itself needs: HELP and SRC. Both end with the footer
-- "Information only. Delayed public data. Not investment advice."
do
  local C = SKIN.C
  FN.FOOTER = "Information only. Delayed public data. Not investment advice."

  function FN.spec(name) return CMD.mnemonics[name] end

  function FN.register(name, impl) return CMD.register(name, impl) end

  function FN.implemented(name)
    local sp = CMD.mnemonics[name]
    return sp ~= nil and type(sp.draw) == "function"
  end

  -- The panel now shows its command's function: subscribe what it needs.
  function FN.attach(panel)
    local sp = panel.fn and CMD.mnemonics[panel.fn]
    if sp and type(sp.subscribe) == "function" then
      local ok, err = pcall(sp.subscribe, panel)
      if not ok then U.log("error", "subscribe", panel.fn, err) end
    end
  end

  -- The panel leaves its function (another command, or the terminal is being torn down).
  function FN.detach(panel)
    local sp = panel.fn and CMD.mnemonics[panel.fn]
    if sp and type(sp.unsubscribe) == "function" then
      local ok, err = pcall(sp.unsubscribe, panel)
      if not ok then U.log("error", "unsubscribe", panel.fn, err) end
    elseif NET.unsubscribe then
      pcall(NET.unsubscribe, panel.owner)
    end
    FN.dropSubs(panel)
  end

  -- A subscription of a panel under its own owner name plus a suffix (a panel may need a quote, a series and a meta at
  -- once; the scheduler keeps one subscription per owner). "" is the panel's own owner. They follow the panel: hidden
  -- panels stop polling and a new command drops them.
  function FN.sub(panel, suffix, spec)
    if not NET.subscribe then return nil end
    local owner = panel.owner .. (suffix or "")
    panel.subs = panel.subs or {}
    panel.subs[owner] = true
    local ok, s = pcall(NET.subscribe, owner, spec)
    if not ok then U.log("error", "subscribe", owner, s) return nil end
    if panel.visible == false then pcall(NET.setVisible, owner, false) end
    return s
  end

  function FN.dropSubs(panel)
    if not (panel.subs and NET.unsubscribe) then return end
    for owner in pairs(panel.subs) do pcall(NET.unsubscribe, owner) end
    panel.subs = nil
  end

  -- Whether a panel's subscriptions may poll (it is shown and the terminal is open).
  function FN.setVisible(panel, visible)
    panel.visible = visible
    if NET.setVisible then
      pcall(NET.setVisible, panel.owner, visible)
      for owner in pairs(panel.subs or {}) do pcall(NET.setVisible, owner, visible) end
    end
  end

  function FN.title(panel)
    local sp = panel.fn and CMD.mnemonics[panel.fn]
    if sp and type(sp.caption) == "function" then
      local ok, t = pcall(sp.caption, panel)
      if ok and type(t) == "string" then return t end
    end
    if panel.res and panel.res.text then return panel.res.text end
    return "Empty"
  end

  -- A key for the function (the command line is empty): true when it took it.
  function FN.onKey(panel, action, e)
    local sp = panel.fn and CMD.mnemonics[panel.fn]
    if sp and type(sp.onKey) == "function" then
      local ok, took = pcall(sp.onKey, panel, action, e)
      if ok then return took == true end
      U.log("error", "onKey", panel.fn, took)
    end
    return false
  end

  ---------------------------------------------------------------- drawing helpers for function views

  -- A scrolling list of n rows of rowH pixels: wheel over it, PgUp/PgDn through FN.scrollBy, and a scrollbar when it
  -- overflows. drawRow(i, x0, y0, x1, y1) draws row i. Returns the first visible row.
  function FN.list(panel, id, x0, y0, x1, y1, n, rowH, drawRow)
    local s = SKIN.s
    local visible = math.max(1, math.floor((y1 - y0) / rowH))
    local maxTop = math.max(0, n - visible)
    W.region(id, x0, y0, x1, y1, "arrow")
    local d = W.wheel(id)
    if d ~= 0 then panel.scroll = (panel.scroll or 0) - d * 3 end
    panel.scroll = U.clamp(math.floor(panel.scroll or 0), 0, maxTop)
    panel.page = visible
    local bar = n > visible
    local rx1 = bar and x1 - 14 * s or x1
    for k = 0, visible - 1 do
      local i = panel.scroll + k + 1
      if i > n then break end
      local ry = y0 + k * rowH
      drawRow(i, x0, ry, rx1, ry + rowH)
    end
    if bar then
      SKIN.nine("scrollbar", x1 - 11 * s, y0, x1 - 1 * s, y1)
      local th = math.max(24 * s, (y1 - y0) * visible / n)
      local ty = y0 + (y1 - y0 - th) * (maxTop > 0 and panel.scroll / maxTop or 0)
      SKIN.nine("scrollbar_thumb", x1 - 11 * s, ty, x1 - 1 * s, ty + th)
    end
    return panel.scroll + 1
  end

  -- Page and line scrolling for list views (PgUp/PgDn always, Up/Down when the line is empty).
  function FN.scrollKey(panel, action)
    local page = math.max(1, (panel.page or 10) - 1)
    if action == "pgdn" then panel.scroll = (panel.scroll or 0) + page
    elseif action == "pgup" then panel.scroll = (panel.scroll or 0) - page
    elseif action == "down" then panel.scroll = (panel.scroll or 0) + 1
    elseif action == "up" then panel.scroll = (panel.scroll or 0) - 1
    else return false end
    if panel.scroll < 0 then panel.scroll = 0 end
    return true
  end

  -- A one-line message in the middle of a content area (no data, setup needed, not in this build).
  function FN.message(x0, y0, x1, y1, text, rgb, sub)
    local s = SKIN.s
    local cy = (y0 + y1) / 2
    -- the mark over the words, when there is room: an empty panel still looks like CHOAM
    if y1 - y0 > 150 * s and SHELL.drawMark then
      local mk = 46 * s
      local base = SKIN.alpha
      SKIN.alpha = base * 0.85
      SHELL.drawMark((x0 + x1) / 2 - mk / 2, cy - 32 * s - mk, mk)
      SKIN.alpha = base
    end
    SKIN.text((x0 + x1) / 2, cy - 28 * s, text, 20 * s, rgb or C.amber,
      {kind = "head", align = "center", maxWidth = x1 - x0 - 20 * s})
    if sub then
      SKIN.text((x0 + x1) / 2, cy + 4 * s, sub, 13 * s, C.white, {align = "center", maxWidth = x1 - x0 - 20 * s})
    end
  end

  -- The view of a function whose file is not in this build: says so, never shows made-up data.
  local function placeholder(panel, x0, y0, x1, y1)
    local sp = CMD.mnemonics[panel.fn] or {}
    FN.message(x0, y0, x1, y1, panel.fn .. ": " .. (sp.title or "function"),
      C.amber, "This view is not in this build yet. HELP <GO> lists every function.")
  end

  function FN.draw(panel, x0, y0, x1, y1)
    local sp = panel.fn and CMD.mnemonics[panel.fn]
    if not sp then
      FN.message(x0, y0, x1, y1, "Type a command, then GO", C.amber, "For example: NVDA US Equity GP, or HELP")
      return
    end
    if type(sp.draw) == "function" then
      sp.draw(panel, x0, y0, x1, y1)
    else
      placeholder(panel, x0, y0, x1, y1)
    end
  end

  local function footer(x0, y1, x1)
    local s = SKIN.s
    SKIN.text(x0, y1 - 16 * s, FN.FOOTER, 12 * s, C.off, {kind = "mono_s", maxWidth = x1 - x0})
  end
  FN.footer = footer

  ---------------------------------------------------------------- HELP

  -- Functions in HELP order: the mnemonic table sorted, aliases folded into their target's line.
  local function helpRows()
    local rows = {}
    for _, name in ipairs(CMD.fnNames) do
      local sp = CMD.mnemonics[name]
      if sp then rows[#rows + 1] = sp end
    end
    return rows
  end
  FN.helpRows = helpRows

  local function keyList(sp)
    if not sp.keys then return "any" end
    local out = {}
    for k in pairs(sp.keys) do out[#out + 1] = CMD.KEYDEF[k] and CMD.KEYDEF[k].label or k end
    table.sort(out)
    return table.concat(out, ", ")
  end

  local function drawHelpTopic(panel, sp, x0, y0, x1, y1)
    local s = SKIN.s
    local y = y0 + 4 * s
    SKIN.text(x0, y, sp.name .. "  " .. (sp.title or ""), 22 * s, C.cream, {kind = "head", maxWidth = x1 - x0})
    y = y + 34 * s
    local lines = {
      {"What", sp.desc or ""},
      {"Try", sp.sample or ""},
      {"Security", sp.needsSec == true and "required" or sp.needsSec == "opt" and "optional" or "none"},
      {"Keys", keyList(sp)},
      {"View", FN.implemented(sp.name) and "in this build" or "not in this build yet"},
    }
    for _, l in ipairs(lines) do
      SKIN.text(x0, y, l[1], 14 * s, C.cyan)
      SKIN.text(x0 + 110 * s, y, l[2], 14 * s, l[1] == "Try" and C.amber or C.white, {maxWidth = x1 - x0 - 110 * s})
      y = y + 24 * s
    end
    footer(x0, y1, x1)
  end

  local function drawHelp(panel, x0, y0, x1, y1)
    local s = SKIN.s
    local topic = panel.opts and panel.opts.topic
    if topic and topic ~= "HELP" and CMD.mnemonics[topic] then
      drawHelpTopic(panel, CMD.mnemonics[topic], x0, y0, x1, y1)
      return
    end
    local rows = helpRows()
    local head = 22 * s
    SKIN.text(x0, y0, "FUNCTION", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(x0 + 80 * s, y0, "WHAT", 12 * s, C.cyan, {kind = "mono_s"})
    local sampleX = x0 + math.max(330 * s, (x1 - x0) * 0.52)
    if x1 - sampleX > 140 * s then SKIN.text(sampleX, y0, "TRY", 12 * s, C.cyan, {kind = "mono_s"}) end
    local rowH = 22 * s
    local ly1 = y1 - 22 * s
    FN.list(panel, "help." .. panel.i, x0, y0 + head, x1, ly1, #rows, rowH, function(i, rx0, ry0, rx1, ry1)
      local sp = rows[i]
      local id = "help." .. panel.i .. "." .. sp.name
      W.region(id, rx0, ry0, rx1, ry1)
      if W.inside(rx0, ry0, rx1, ry1) and W.active then SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.9) end
      SKIN.text(rx0 + 2 * s, ry0, sp.name, 15 * s, C.amber, {vcenter = ry1 - ry0})
      local wx1 = (rx1 - sampleX > 140 * s) and sampleX - 10 * s or rx1
      SKIN.text(rx0 + 80 * s, ry0, sp.title or "", 15 * s, C.white, {vcenter = ry1 - ry0, maxWidth = wx1 - rx0 - 80 * s})
      if rx1 - sampleX > 140 * s then
        SKIN.text(sampleX, ry0, sp.sample or "", 13 * s, C.off, {kind = "mono_s", vcenter = ry1 - ry0,
          maxWidth = rx1 - sampleX})
      end
      W.tooltip(id, rx0, ry0, rx1, ry1, sp.desc)
      if W.clicked(id) then U.emit("shell.load", panel, sp.sample or sp.name, false) end
    end)
    footer(x0, y1, x1)
  end

  FN.register("HELP", {
    draw = drawHelp,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
    caption = function(panel)
      local t = panel.opts and panel.opts.topic
      return t and ("HELP " .. t) or "HELP  Functions"
    end,
  })

  ---------------------------------------------------------------- SRC

  local STATE_TEXT = {ok = "OK", ["needs-key"] = "NEEDS KEY", ["needs-contact"] = "NEEDS CONTACT",
    ["not-allowed"] = "NOT ALLOWED", cooldown = "COOLING DOWN", unknown = "UNKNOWN"}
  local STATE_RGB = {ok = C.up, cooldown = C.amber}
  local AVAIL_TEXT = {
    disabled = "Network feeds are off ([NetFeeds] Enabled=0).",
    unavailable = "Melange's network module did not start.",
    undeclared = "None of CHOAM's sources is in this Melange's registry.",
    consent = "Waiting for your answer in Melange's network consent window.",
    offline = "You chose Keep offline. Review it in the overlay: Thumper > Network.",
  }
  FN.SRC_STATE_TEXT = STATE_TEXT

  local srcCache = {at = -1e9}

  -- wum.net.sources() and stats(), at most twice a second (the table is drawn every frame).
  local function srcData()
    local n = U.now()
    if n - srcCache.at < 500 then
      SKIN.redrawIn(500 - (n - srcCache.at))   -- the table follows these at most twice a second
      return srcCache
    end
    SKIN.redrawIn(500)
    srcCache = {at = n, rows = {}, stats = {}, avail = false, reason = "no wum.net"}
    if not wum.net then return srcCache end
    local okA, a, why = pcall(wum.net.available)
    srcCache.avail, srcCache.reason = okA and a == true, okA and why or tostring(a)
    local okS, list = pcall(wum.net.sources)
    if okS and type(list) == "table" then srcCache.rows = list end
    local okT, st = pcall(wum.net.stats)
    if okT and type(st) == "table" then srcCache.stats = st.perSource or {} end
    return srcCache
  end
  FN.srcData = srcData

  local srcMsg = nil       -- {text, rgb, until} the outcome of the last setup click

  local function setupClick(kind, id)
    local ok, r, why
    if kind == "paste" then ok, r, why = pcall(wum.net.pasteKey, id)
    elseif kind == "clear" then ok, r, why = pcall(wum.net.clearKey, id)
    else ok, r, why = pcall(wum.net.setContact, "sec") end
    local text
    if not ok then text = "Error: " .. tostring(r)
    elseif r == nil or r == false then text = "Not done: " .. tostring(why)
    elseif kind == "paste" then text = "Key stored for " .. id .. (type(r) == "table" and r.hint and (" (" .. r.hint .. ")") or "")
    elseif kind == "clear" then text = "Key removed for " .. id
    else text = "Melange's contact window is open" end
    srcMsg = {text = text, rgb = (ok and r) and C.up or C.down, untilAt = U.now() + 6000}
    srcCache.at = -1e9
  end

  local function drawSrc(panel, x0, y0, x1, y1)
    local s = SKIN.s
    if not wum.net then
      FN.message(x0, y0, x1, y1, "This Melange has no network feeds", C.amber, "CHOAM's data needs Melange 0.18.0 or later.")
      footer(x0, y1, x1)
      return
    end
    local d = srcData()
    local y = y0
    if not d.avail then
      SKIN.text(x0, y, AVAIL_TEXT[d.reason] or ("Network: " .. tostring(d.reason)), 14 * s, C.down, {maxWidth = x1 - x0})
    else
      SKIN.text(x0, y, "Network allowed. Every source is fetched by Melange, cached and rate-limited.", 14 * s, C.up,
        {maxWidth = x1 - x0})
    end
    y = y + 22 * s
    if srcMsg and U.now() < srcMsg.untilAt then
      SKIN.text(x0, y, srcMsg.text, 13 * s, srcMsg.rgb, {kind = "mono_s", maxWidth = x1 - x0})
    end
    y = y + 18 * s
    local cols = {0, 150, 300, 360}
    local hostX = x0 + 360 * s
    SKIN.text(x0, y, "SOURCE", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(x0 + cols[2] * s, y, "STATE", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(x0 + cols[3] * s, y, "RISK", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(hostX, y, "HOST / ATTRIBUTION / LAST ERROR", 12 * s, C.cyan, {kind = "mono_s", maxWidth = x1 - hostX})
    y = y + 20 * s
    local rowH = 24 * s
    local rows = d.rows
    FN.list(panel, "src." .. panel.i, x0, y, x1, y1 - 22 * s, #rows, rowH, function(i, rx0, ry0, rx1, ry1)
      local r = rows[i]
      local h = ry1 - ry0
      local st = d.stats[r.id] or {}
      SKIN.text(rx0, ry0, r.id or "?", 14 * s, C.amber, {vcenter = h, maxWidth = 145 * s})
      SKIN.text(rx0 + cols[2] * s, ry0, STATE_TEXT[r.state] or tostring(r.state), 13 * s, STATE_RGB[r.state] or C.down,
        {kind = "mono_s", vcenter = h, maxWidth = 145 * s})
      SKIN.text(rx0 + cols[3] * s, ry0, r.risk == "high" and "HIGH" or "low", 13 * s, r.risk == "high" and C.down or C.off,
        {kind = "mono_s", vcenter = h})
      -- setup buttons at the right end
      local bx1 = rx1 - 4 * s
      local bw = 96 * s
      local buttons = {}
      if r.needsKey then
        buttons[#buttons + 1] = r.hasKey and {"Clear key", "clear"} or {"Paste key", "paste"}
      end
      if r.needsContact and not r.hasContact then buttons[#buttons + 1] = {"Set contact", "contact"} end
      for j = #buttons, 1, -1 do
        local b = buttons[j]
        local bid = "src." .. panel.i .. "." .. r.id .. "." .. b[2]
        if W.textButton(bid, bx1 - bw, ry0 + 2 * s, bx1, ry1 - 2 * s, b[1], {size = 13 * s,
          tip = b[2] == "paste" and "Copy the key first: Melange reads it from the clipboard" or
            b[2] == "contact" and "The SEC asks for a contact; Melange sends it only to sec.gov" or nil}) then
          setupClick(b[2], r.id)
        end
        bx1 = bx1 - bw - 6 * s
      end
      local note = r.host or ""
      if st.lastError and st.lastError ~= "" then note = note .. "  last error: " .. tostring(st.lastError)
      elseif r.attribution and r.attribution ~= "" then note = note .. "  " .. r.attribution end
      SKIN.text(rx0 + cols[4] * s, ry0, note, 12 * s, C.white, {kind = "mono_s", vcenter = h,
        maxWidth = math.max(10, bx1 - rx0 - cols[4] * s - 6 * s)})
    end)
    footer(x0, y1, x1)
  end

  FN.register("SRC", {
    draw = drawSrc,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
    caption = function() return "SRC  Data sources" end,
  })
end
