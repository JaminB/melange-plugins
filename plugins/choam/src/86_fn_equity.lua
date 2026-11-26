-- The equity functions (src/86_fn_equity.lua; choam.md section 9): W (watchlists), DES (the price block), GP, GIP, GPO,
-- GPC (price graphs), HP (historical prices), COMP (comparative returns) and MOST (gainers, losers, actives).
-- Every view reads MODEL and subscribes what it shows through FN.sub (the scheduler polls only visible panels). With no
-- usable price source a view says "set up a price source (SRC <GO>)" and never shows made-up numbers.
-- FN.eq holds the pieces other function files reuse: FN.eq.header (one-line price header), FN.eq.priceBlock (the DES
-- price block: returns the y under it), FN.eq.chip (a small toggle button) and FN.eq.series (the model series a chart
-- should draw).
do
  local C = SKIN.C
  local floor, max, min, abs = math.floor, math.max, math.min, math.abs
  local EQ = {}
  FN.eq = EQ
  local UP, DOWN = "\u{25B2}", "\u{25BC}"
  local IPO_DATE = "19 Nov 2026"                       -- ANT's listing day (choam.md 9.3)
  local IPO_UTC = U.daysFromCivil(2026, 11, 19) * 86400

  ---------------------------------------------------------------- small helpers
  local function dirRgb(v) return (v and v > 0) and C.up or (v and v < 0) and C.down or C.white end
  local function glyph(v) return (v and v > 0) and UP or (v and v < 0) and DOWN or "" end
  local function quoteOf(sec) return sec and sec.sym and MODEL.quote(sec.sym) or nil end

  -- The strings of a quote, formatted once per revision of the quote (a grid draws them every frame; string.format
  -- and the thousands separators were a visible part of the frame). Weak keys: a dropped quote takes its entry along.
  local fxCache = setmetatable({}, {__mode = "k"})
  -- FX pairs (Yahoo symbols end in =X) quote to 4 decimals, 3 when the rate is 10 or more (JPY): 1.0977, 159.213.
  local function isFx(sym) return type(sym) == "string" and sym:sub(-2) == "=X" end
  local function fxDec(v) return (v and v >= 10) and 3 or 4 end
  local function fmtPx(sym, v)
    if v and isFx(sym) then return U.fmtNum(v, fxDec(v)) end
    return U.fmtPrice(v)
  end
  EQ.fmtPx = fmtPx
  local function fx(q)
    local c = fxCache[q]
    if c and c.rev == q.rev then return c end
    local pct = q.chgPct
    c = {rev = q.rev, price = fmtPx(q.sym, q.last),
      chg = q.chg and U.fmtChg(q.chg, isFx(q.sym) and fxDec(q.last) or nil) or "-",
      pct = pct and (glyph(pct) .. U.fmtNum(abs(pct), 2) .. "%") or "-", rgbChg = dirRgb(q.chg or pct),
      rgbPct = dirRgb(pct)}
    c.both = (pct and c.pct or "") .. "  " .. (q.chg and c.chg or "")
    fxCache[q] = c
    return c
  end
  EQ.fx = fx

  -- A tint behind a cell for the 1.2 s after a price changed.
  local function flashBox(sym, x0, y0, x1, y1)
    local f = MODEL.flashOf(sym)
    if f ~= 0 then SKIN.rect(x0, y0, x1, y1, f > 0 and C.up or C.down, 0.32) end
  end

  local SRC_ID = {yahoo = "yahoo-chart", twelvedata = "twelvedata", coinbase = "coinbase", kraken = "kraken"}

  -- The status line of a panel: where the numbers came from, how old they are, and the source's attribution.
  local function setStatus(panel, src, fetchedAt, sec, note)
    local st = panel.status
    if type(st) ~= "table" then
      st = {}
      panel.status = st
    end
    local id = src and (SRC_ID[src] or src) or nil
    st.src = id
    if src == "yahoo" and sec and (sec.key == "EQUITY" or sec.key == "INDEX") then st.delayMin = 15
    elseif src == "coinbase" or src == "kraken" then st.delayMin = 0
    else st.delayMin = nil end
    st.fetchedAt = fetchedAt
    st.stale = fetchedAt ~= nil and (os.time() - fetchedAt) > 600
    st.note = note
    st.attribution = nil
    if FN.srcData and id then
      for _, r in ipairs(FN.srcData().rows or {}) do
        if r.id == id then
          st.attribution = r.attribution
          break
        end
      end
    end
  end
  EQ.setStatus = setStatus

  -- The line of text a security without data shows (setup, loading, cooling down, no data) and its state; nil when the
  -- price state is fine.
  local function stateText(sec)
    local state, text = NET.priceState(sec)
    if state == "ok" then return nil end
    return text or "no data", state
  end

  -- Whether the panel has a security; draws the prompt when not.
  local function needSec(panel, x0, y0, x1, y1)
    if panel.sec then return true end
    FN.message(x0, y0, x1, y1, panel.fn .. " needs a security", C.amber, "For example: NVDA US Equity " .. panel.fn)
    return false
  end

  -- A small toggle button; returns true when clicked.
  local function chip(id, x, y, w, h, label, on, tip, enabled)
    local s = SKIN.s
    W.region(id, x, y, x + w, y + h)
    local st = W.state(id, x, y, x + w, y + h, enabled)
    if on then SKIN.rect(x, y, x + w, y + h, C.amber, 1)
    else SKIN.rect(x, y, x + w, y + h, st == "hover" and C.grid or C.well, 1) end
    SKIN.text(x + w / 2, y, label, 12 * s, on and C.keyInk or (st == "hover" and C.white or C.off),
      {kind = "mono_s", align = "center", vcenter = h})
    if tip then W.tooltip(id, x, y, x + w, y + h, tip) end
    local c = W.clicked(id)
    return enabled ~= false and c ~= nil, c
  end
  EQ.chip = chip

  -- Chips flowing left to right and wrapping: items = {{id, label, on, tip}, ...}. Returns the y under the last row and
  -- the id clicked (or nil). A gap item {gap = true} adds space.
  local function flow(items, x0, y, x1)
    local s = SKIN.s
    local h, gap = 18 * s, 4 * s
    local x = x0
    local hit
    for _, it in ipairs(items) do
      if it.gap then
        x = x + 8 * s
      else
        local w = SKIN.measure(it.label, 12 * s, "mono_s") + 14 * s
        if x + w > x1 and x > x0 then
          x = x0
          y = y + h + gap
        end
        if chip(it.id, x, y, w, h, it.label, it.on, it.tip) then hit = it.id end
        x = x + w + gap
      end
    end
    return y + h + gap, hit
  end
  EQ.flow = flow

  ---------------------------------------------------------------- the one-line price header
  -- label and name at the left; the last price, the change and the percent at the right. Returns the y under it.
  function EQ.header(panel, sec, x0, y0, x1)
    local s = SKIN.s
    local q = quoteOf(sec)
    local h = 26 * s
    SKIN.text(x0 + 2 * s, y0, sec.label or sec.ticker or "?", 15 * s, C.amber, {kind = "tag", vcenter = h})
    local lw = SKIN.measure(sec.label or "", 15 * s, "tag") + 12 * s
    local name = (q and q.name) or sec.name
    local right = x1
    if q and q.last then
      flashBox(sec.sym, x1 - 230 * s, y0 + 2 * s, x1, y0 + h - 2 * s)
      local f = fx(q)
      local cw = SKIN.measure(f.both, 13 * s, "mono_s")
      SKIN.text(x1 - 4 * s, y0, f.both, 13 * s, f.rgbChg, {kind = "mono_s", align = "right", vcenter = h})
      SKIN.text(x1 - 12 * s - cw, y0, f.price, 18 * s, C.white, {kind = "tag", align = "right", vcenter = h})
      right = x1 - 24 * s - cw - SKIN.measure(f.price, 18 * s, "tag")
    else
      local text = stateText(sec)
      if text then
        SKIN.text(x1 - 4 * s, y0, text, 12 * s, C.off, {kind = "mono_s", align = "right", vcenter = h,
          maxWidth = max(40, (x1 - x0) * 0.5)})
        right = x1 - (x1 - x0) * 0.5
      end
    end
    if name and right - (x0 + lw) > 60 * s then
      SKIN.text(x0 + lw, y0, name, 13 * s, C.off, {kind = "mono_s", vcenter = h, maxWidth = right - x0 - lw - 6 * s})
    end
    return y0 + h
  end

  ---------------------------------------------------------------- series for the charts
  local US_EXCH = {US = true, UN = true, UQ = true, UW = true, UA = true, UP = true}
  local US_INDEX = {["^GSPC"] = true, ["^DJI"] = true, ["^IXIC"] = true, ["^RUT"] = true, ["^NDX"] = true,
    ["^VIX"] = true}
  local function sessionOf(sec)
    if not sec then return "us" end
    if sec.key == "EQUITY" then return (sec.exch == nil or US_EXCH[sec.exch]) and "us" or "time" end
    if sec.key == "INDEX" then return US_INDEX[sec.sym or ""] and "us" or "time" end
    return "time"
  end

  -- Intraday bars where the view asked for days (the provider answered with its finest bars for a young listing):
  -- one daily bar per New York day. Cached on the series, rebuilt when its rev changes.
  local function aggregateDaily(s, sec)
    local a = s.agg
    if a and a.srcRev == s.rev and a.n == s.n then return a.series end
    local out = {key = s.key .. "|d", sym = s.sym, interval = "1d", t = {}, o = {}, h = {}, l = {}, c = {}, v = {},
      rev = s.rev, session = s.session, src = s.src, fetchedAt = s.fetchedAt, gran = 86400, dec = s.dec}
    local utc = sec and sec.key == "CRYPTO"
    local offWeek, off = nil, 0
    local lastDay, m = nil, 0
    for i = 1, s.n do
      local t = s.t[i]
      if not utc then
        local wk = (t // 86400 + 3) // 7
        if wk ~= offWeek then offWeek, off = wk, U.nyOffset(t) end
      end
      local day = (t + off) // 86400
      if day ~= lastDay then
        lastDay = day
        m = m + 1
        out.t[m], out.o[m], out.h[m], out.l[m], out.c[m], out.v[m] = t, s.o[i], s.h[i], s.l[i], s.c[i], s.v[i] or 0
      else
        if s.h[i] > out.h[m] then out.h[m] = s.h[i] end
        if s.l[i] < out.l[m] then out.l[m] = s.l[i] end
        out.c[m] = s.c[i]
        out.v[m] = out.v[m] + (s.v[i] or 0)
      end
    end
    out.n = m
    s.agg = {srcRev = s.rev, n = s.n, series = out}
    return out
  end

  -- The model series for (sec, range, interval), ready for CHART (session set, intraday bars folded for day views).
  function EQ.series(sec, range, interval)
    local s = MODEL.series(NET.seriesKeyOf(sec, range, interval))
    if not s or s.n == 0 then return nil end
    if s.session == nil then s.session = sessionOf(sec) end
    if s.dec == nil and isFx(s.sym) then s.dec = fxDec(s.c[s.n]) end
    local iv = CHART.intervalSec(s.interval) or 86400
    if s.gran and s.gran < 80000 and iv >= 86400 then return aggregateDaily(s, sec) end
    return s
  end

  ---------------------------------------------------------------- options kept in the command
  local STYLE_UP = {line = "LINE", mountain = "MOUNTAIN", candle = "CANDLE", ohlc = "OHLC"}
  local FIXED_STYLE = {GPO = "ohlc", GPC = "candle"}

  -- After a click changed an option in place: the canonical command, saved with the panels.
  local function rebuildCommand(panel)
    local res, o = panel.res, panel.opts
    if not res then return end
    local args = {}
    if panel.fn == "GP" then
      if o.range then args[#args + 1] = o.range end
      if o.styleSet then args[#args + 1] = STYLE_UP[o.style] end
    elseif panel.fn == "GPO" or panel.fn == "GPC" then
      if o.range then args[#args + 1] = o.range end
    elseif panel.fn == "GIP" then
      if o.interval then args[#args + 1] = tostring(o.interval) end
    elseif panel.fn == "HP" then
      if o.freq then args[#args + 1] = o.freq:sub(1, 1):upper() end
      if o.range then args[#args + 1] = o.range end
    elseif panel.fn == "COMP" then
      for _, sc in ipairs(o.secs or {}) do args[#args + 1] = sc.label end
      if o.range then args[#args + 1] = o.range end
    end
    res.args = args
    panel.args = args
    res.text = CMD.canonical(res)
    if SHELL.save then SHELL.save() end
  end

  local function rangeOf(panel)
    local o = panel.opts or {}
    if panel.fn == "GIP" then return "1D" end
    return o.range or "1Y"
  end

  local function intervalOf(panel)
    local o = panel.opts or {}
    if panel.fn == "GIP" then return (o.interval == 1) and "1m" or "5m" end
    if panel.fn == "HP" then
      local f = o.freq or "daily"
      return f == "weekly" and "1wk" or f == "monthly" and "1mo" or "1d"
    end
    return nil
  end

  ---------------------------------------------------------------- GP, GIP, GPO, GPC
  local RANGES = {"1D", "5D", "1M", "3M", "6M", "YTD", "1Y", "2Y", "5Y", "10Y", "MAX"}
  local STYLES = {{"line", "LINE"}, {"mountain", "AREA"}, {"candle", "CANDLE"}, {"ohlc", "OHLC"}}
  local charts = {}                 -- region id -> {ch, panel}: the mouse events reach the right chart

  local function subscribeChart(panel)
    local sec = panel.sec
    if not sec then return end
    FN.sub(panel, "q", {kind = "quote", secs = {sec}})
    FN.sub(panel, "", {kind = "series", sec = sec, range = rangeOf(panel), interval = intervalOf(panel)})
  end

  local function startChart(panel)
    local fixed = FIXED_STYLE[panel.fn]
    local o = panel.opts
    local style = fixed or o.style or (panel.fn == "GIP" and "mountain" or "candle")
    o.style = style
    panel.vs = {
      chart = CHART.new{style = style, ma = panel.fn == "GIP" and {} or {50, 200}, volume = true,
        domain = panel.fn == "GIP" and "session" or "data"},
      kind = panel.fn,
    }
    subscribeChart(panel)
  end

  local function setRange(panel, r)
    panel.opts.range = r
    rebuildCommand(panel)
    CHART.resetView(panel.vs.chart)
    subscribeChart(panel)
  end

  local function toggleMa(ch, n)
    local out, had = {}, false
    for _, v in ipairs(ch.ma or {}) do
      if v == n then had = true else out[#out + 1] = v end
    end
    if not had then
      out[#out + 1] = n
      table.sort(out)
    end
    CHART.set(ch, "ma", out)
  end

  local function hasMa(ch, n)
    for _, v in ipairs(ch.ma or {}) do if v == n then return true end end
    return false
  end

  local function toolbar(panel, x0, y, x1)
    local o, ch = panel.opts, panel.vs.chart
    local pre = "p" .. panel.i .. ".tb."
    local items = {}
    if panel.fn == "GIP" then
      for _, n in ipairs{1, 5} do
        items[#items + 1] = {id = pre .. "iv" .. n, label = n .. "m", on = (o.interval or 5) == n,
          tip = n .. " minute bars"}
      end
    else
      for _, r in ipairs(RANGES) do
        items[#items + 1] = {id = pre .. r, label = r, on = rangeOf(panel) == r, tip = "Show " .. r}
      end
    end
    if not FIXED_STYLE[panel.fn] then
      items[#items + 1] = {gap = true}
      for _, st in ipairs(STYLES) do
        items[#items + 1] = {id = pre .. "st." .. st[1], label = st[2], on = ch.style == st[1], tip = "Chart style"}
      end
    end
    if panel.fn ~= "GIP" then
      items[#items + 1] = {gap = true}
      for _, n in ipairs{20, 50, 200} do
        items[#items + 1] = {id = pre .. "ma" .. n, label = "MA" .. n, on = hasMa(ch, n), tip = n .. "-bar moving average"}
      end
      items[#items + 1] = {id = pre .. "bb", label = "BB", on = ch.bb == true, tip = "Bollinger bands (20, 2)"}
    end
    items[#items + 1] = {id = pre .. "vol", label = "VOL", on = ch.volume ~= false, tip = "Volume bars"}
    local y2, hit = flow(items, x0, y, x1)
    if hit then
      local k = hit:sub(#pre + 1)
      if k:match("^iv%d$") then
        o.interval = tonumber(k:sub(3))
        rebuildCommand(panel)
        CHART.resetView(ch)
        subscribeChart(panel)
      elseif k:match("^st%.") then
        local st = k:sub(4)
        CHART.set(ch, "style", st)
        o.style, o.styleSet = st, true
        rebuildCommand(panel)
      elseif k:match("^ma%d+$") then toggleMa(ch, tonumber(k:sub(3)))
      elseif k == "bb" then CHART.set(ch, "bb", not ch.bb)
      elseif k == "vol" then CHART.set(ch, "volume", not ch.volume)
      else setRange(panel, k) end
    end
    return y2
  end

  local function drawChartView(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local vs = panel.vs
    if not vs then return end
    local s = SKIN.s
    local sec = panel.sec
    local ch = vs.chart
    local y = EQ.header(panel, sec, x0, y0, x1)
    y = toolbar(panel, x0, y + 2 * s, x1)
    local range, interval = rangeOf(panel), intervalOf(panel)
    local series = EQ.series(sec, range, interval)
    local q = quoteOf(sec)
    if series then
      setStatus(panel, series.src, series.fetchedAt, sec)
      -- ANT: the history starts at the listing
      if sec.ticker == "ANT" and series.t[1] and series.t[1] >= IPO_UTC - 86400 and series.t[1] < IPO_UTC + 4 * 86400
        and range ~= "1D" and range ~= "5D" then
        SKIN.text(x1 - 4 * s, y, "Since IPO " .. IPO_DATE, 12 * s, C.cyan, {kind = "mono_s", align = "right"})
        y = y + 16 * s
      end
      if vs.kind == "GIP" then
        local prev = q and q.prev
        if ch.prevClose ~= prev then CHART.set(ch, "prevClose", prev) end
      end
      ch.fontSize = max(10, floor(12 * s + 0.5))
      local rid = "p" .. panel.i .. ".chart"
      charts[rid] = {ch = ch, panel = panel}
      local live = W.active and W.mx ~= nil
      local cur = live and {W.mx, W.my} or {-1e6, -1e6}
      if live then
        local d = W.wheel(rid)
        if d ~= 0 then CHART.onWheel(ch, {x = W.mx, y = W.my, delta = d}) end
      end
      CHART.draw(ch, series, x0, y, x1, y1 - 18 * s, {region = live and rid or nil, cursor = cur, alpha = SKIN.alpha})
      FN.footer(x0, y1, x1)
    else
      local text, state = stateText(sec)
      local msg = text or "loading the chart"
      if state == "nodata" or not NET.makers.series[sec.feed or "quote"] then
        msg = "No chart data for " .. (sec.label or "this security")
      end
      FN.message(x0, y + 10 * s, x1, y1, msg, state == "setup" and C.amber or C.off,
        state == "setup" and "Pick the price source in SRC <GO>" or nil)
      FN.footer(x0, y1, x1)
    end
  end

  -- Mouse events for the chart regions: a drag pans, a double click resets the zoom.
  wum.events.on("melange.input.mouse", U.guard("eq.mouse", function(p)
    local r = type(p.region) == "string" and p.region or nil
    local c = r and charts[r]
    if not c then return end
    if p.down and SHELL.setActive then SHELL.setActive(c.panel.i) end
    CHART.onMouse(c.ch, p)
  end))

  local function chartCaption(panel)
    local o = panel.opts or {}
    local sec = panel.sec
    local base = (sec and sec.label or "?") .. " " .. panel.fn
    if panel.fn == "GIP" then return base .. " " .. (o.interval or 5) .. "m" end
    local st = panel.vs and panel.vs.chart and panel.vs.chart.style or o.style
    return base .. " " .. rangeOf(panel) .. (st and (" " .. STYLE_UP[st]) or "")
  end

  local function chartKey(panel, action)
    local ch = panel.vs and panel.vs.chart
    if not ch then return false end
    if action == "pgup" then
      CHART.pan(ch, 80)
      return true
    elseif action == "pgdn" then
      CHART.pan(ch, -80)
      return true
    elseif action == "tab" then
      CHART.resetView(ch)
      return true
    end
    return false
  end

  for _, name in ipairs{"GP", "GIP", "GPO", "GPC"} do
    FN.register(name, {
      subscribe = startChart,
      draw = drawChartView,
      caption = chartCaption,
      onKey = function(panel, action) return chartKey(panel, action) end,
    })
  end

  ---------------------------------------------------------------- HP: historical prices
  local FREQS = {{"daily", "D"}, {"weekly", "W"}, {"monthly", "M"}}

  local function hpRange(panel)
    local o = panel.opts or {}
    if o.range then return o.range end
    local f = o.freq or "daily"
    return f == "weekly" and "5Y" or f == "monthly" and "MAX" or "1Y"
  end

  local function startHp(panel)
    panel.vs = {rows = {}}
    local sec = panel.sec
    if not sec then return end
    FN.sub(panel, "q", {kind = "quote", secs = {sec}})
    FN.sub(panel, "", {kind = "series", sec = sec, range = hpRange(panel), interval = intervalOf(panel)})
  end

  -- key, title, width in characters (the font is monospaced: a row is a few strings, not one text call per cell), the
  -- group it draws with (d date, c close, x change columns in the change colour, n plain numbers) and the priority (what
  -- is dropped first in a narrow panel: 3, then 2).
  local HP_COLS = {
    {"date", "DATE", 17, "d", 1}, {"close", "CLOSE", 11, "c", 1}, {"pct", "CHG%", 10, "x", 1},
    {"change", "CHG", 9, "x", 2}, {"volume", "VOLUME", 9, "n", 2}, {"open", "OPEN", 11, "n", 3},
    {"high", "HIGH", 11, "n", 3}, {"low", "LOW", 11, "n", 3},
  }
  local function padLeft(text, n)
    local len = utf8.len(text) or #text
    if len >= n then return text end
    return string.rep(" ", n - len) .. text
  end
  local function padRight(text, n)
    local len = utf8.len(text) or #text
    if len >= n then return text end
    return text .. string.rep(" ", n - len)
  end

  local function drawHp(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local vs = panel.vs
    if not vs then return end
    local s = SKIN.s
    local sec, o = panel.sec, panel.opts
    local y = EQ.header(panel, sec, x0, y0, x1)
    local items = {}
    for _, f in ipairs(FREQS) do
      items[#items + 1] = {id = "p" .. panel.i .. ".hp." .. f[1], label = f[2], on = (o.freq or "daily") == f[1],
        tip = f[1] .. " bars"}
    end
    items[#items + 1] = {gap = true}
    for _, r in ipairs{"1M", "3M", "6M", "1Y", "5Y", "MAX"} do
      items[#items + 1] = {id = "p" .. panel.i .. ".hp." .. r, label = r, on = hpRange(panel) == r, tip = "Show " .. r}
    end
    local y2, hit = flow(items, x0, y + 2 * s, x1)
    if hit then
      local k = hit:match("^p%d+%.hp%.(.+)$")
      if k == "daily" or k == "weekly" or k == "monthly" then
        o.freq = k
        o.range = nil
      else
        o.range = k
      end
      rebuildCommand(panel)
      panel.scroll = 0
      startHp(panel)
      return
    end
    y = y2
    local series = EQ.series(sec, hpRange(panel), intervalOf(panel))
    if not series then
      local text, state = stateText(sec)
      FN.message(x0, y + 10 * s, x1, y1, text or "loading history", state == "setup" and C.amber or C.off)
      FN.footer(x0, y1, x1)
      return
    end
    if vs.series ~= series or vs.rev ~= series.rev or vs.n ~= series.n then
      vs.series, vs.rev, vs.n = series, series.rev, series.n
      vs.p = CHART.prepare(series)
      vs.rows = {}
    end
    local p = vs.p
    setStatus(panel, series.src, series.fetchedAt, sec)
    -- the columns that fit, by priority; the groups are drawn as one string each
    local cw = SKIN.measure("0", 13 * s, "mono_s")
    local width = x1 - x0 - 14 * s
    local keep, used = {}, 0
    for pri = 1, 3 do
      for _, c in ipairs(HP_COLS) do
        if c[5] == pri and used + c[3] * cw <= width then
          keep[c] = true
          used = used + c[3] * cw
        end
      end
    end
    local order, groups = {}, {}
    local col = 0
    for _, c in ipairs(HP_COLS) do
      if keep[c] then
        order[#order + 1] = c
        local g = groups[#groups]
        if not g or g.cls ~= c[4] then
          g = {cls = c[4], col = col, cols = {}}
          groups[#groups + 1] = g
        end
        g.cols[#g.cols + 1] = c
        col = col + c[3]
      end
    end
    local sig = #order .. ":" .. col
    if vs.sig ~= sig then vs.sig, vs.rows = sig, {} end
    local rowH = 20 * s
    local head = {}
    for _, c in ipairs(order) do head[#head + 1] = c[4] == "d" and padRight(c[2], c[3]) or padLeft(c[2], c[3]) end
    SKIN.text(x0 + 2 * s, y, table.concat(head), 13 * s, C.cyan, {kind = "mono_s"})
    y = y + 18 * s
    local n = p.n
    local first = FN.list(panel, "hp." .. panel.i, x0, y, x1, y1 - 40 * s, n, rowH, function(i, rx0, ry0, rx1, ry1)
      local idx = n - i + 1
      local row = vs.rows[idx]
      if not row then
        local info = CHART.barInfo(p, idx)
        local pct = info.chgPct
        row = {info = info, f = CHART.fields(info), pctText = pct and (glyph(pct) .. U.fmtNum(abs(pct), 2) .. "%") or nil,
          rgb = dirRgb(info.chg)}
        vs.rows[idx] = row
      end
      if i % 2 == 0 then SKIN.rect(rx0, ry0, rx1, ry1, C.well, 0.5) end
      local strs = row.strs
      if not strs then
        strs = {}
        local f = row.f
        for gi, g in ipairs(groups) do
          local parts = {}
          for _, c in ipairs(g.cols) do
            local text = f[c[1]] or "-"
            if c[1] == "pct" and row.pctText then text = row.pctText end
            parts[#parts + 1] = c[4] == "d" and padRight(text, c[3]) or padLeft(text, c[3])
          end
          strs[gi] = table.concat(parts)
        end
        row.strs = strs
      end
      for gi, g in ipairs(groups) do
        local rgb = g.cls == "d" and C.amber or g.cls == "x" and row.rgb or C.white
        SKIN.text(rx0 + 2 * s + g.col * cw, ry0, strs[gi], 13 * s, rgb, {kind = "mono_s", vcenter = rowH})
      end
    end)
    local last = min(n, first + (panel.page or 10) - 1)
    SKIN.text(x0 + 2 * s, y1 - 36 * s, "rows " .. first .. "-" .. last .. " of " .. n ..
      "  (newest first; PgUp/PgDn page)", 12 * s, C.off, {kind = "mono_s", maxWidth = x1 - x0})
    FN.footer(x0, y1, x1)
  end

  FN.register("HP", {
    subscribe = startHp,
    draw = drawHp,
    caption = function(panel)
      local o = panel.opts or {}
      return (panel.sec and panel.sec.label or "?") .. " HP " .. (o.freq or "daily"):sub(1, 1):upper() .. " " .. hpRange(panel)
    end,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
  })

  ---------------------------------------------------------------- COMP: comparative returns
  local function compSecs(panel)
    local list = {panel.sec}
    for _, sc in ipairs(panel.opts and panel.opts.secs or {}) do
      if #list < 5 then list[#list + 1] = sc end
    end
    return list
  end

  local function startComp(panel)
    panel.vs = {obj = CHART.obj{fontSize = 12}}
    if not panel.sec then return end
    local range = rangeOf(panel)
    for k, sc in ipairs(compSecs(panel)) do
      FN.sub(panel, ".c" .. k, {kind = "series", sec = sc, range = range})
    end
  end

  -- The return over a window ending at the last bar: last close / the close at or before (last time - secs) - 1, or nil
  -- when the series does not reach back that far (a gap of 6 days is allowed at the start of a window).
  local function returnOver(sr, secs)
    local n = sr.n
    if not n or n < 2 then return nil end
    local target = sr.t[n] - secs
    if sr.t[1] > target + 6 * 86400 then return nil end
    local i = 1
    for k = n, 1, -1 do
      if sr.t[k] <= target then
        i = k
        break
      end
    end
    local base = sr.c[i]
    if not base or base == 0 then return nil end
    return (sr.c[n] / base - 1) * 100
  end

  -- The return since the last close of the year before (nil when the series starts after it).
  local function returnYtd(sr)
    local n = sr.n
    if not n or n < 2 then return nil end
    local y = U.nyTime(sr.t[n]).year
    local jan1 = U.nyToUtc(y, 1, 1, 0, 0, 0)
    local base
    for k = 1, n do
      if sr.t[k] >= jan1 then
        base = k > 1 and sr.c[k - 1] or nil
        break
      end
    end
    if not base or base == 0 then return nil end
    return (sr.c[n] / base - 1) * 100
  end
  EQ.returnOver, EQ.returnYtd = returnOver, returnYtd

  local function drawComp(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local vs = panel.vs
    if not vs then return end
    local s = SKIN.s
    local secs = compSecs(panel)
    local range = rangeOf(panel)
    local items = {}
    for _, r in ipairs{"1M", "3M", "6M", "YTD", "1Y", "2Y", "5Y"} do
      items[#items + 1] = {id = "p" .. panel.i .. ".cp." .. r, label = r, on = range == r, tip = "Show " .. r}
    end
    local y, hit = flow(items, x0, y0, x1)
    if hit then
      panel.opts.range = hit:match("%.cp%.(.+)$")
      rebuildCommand(panel)
      startComp(panel)
      return
    end
    local series, revs, latest = {}, 0, nil
    local missing, firstText = 0, nil
    for _, sc in ipairs(secs) do
      local sr = EQ.series(sc, range, nil)
      if sr then
        series[#series + 1] = {label = sc.ticker or sc.label, t = sr.t, c = sr.c, sr = sr}
        revs = revs + (sr.rev or 0)
        if not latest or (sr.fetchedAt or 0) > (latest.fetchedAt or 0) then latest = sr end
      else
        missing = missing + 1
        firstText = firstText or stateText(sc)
      end
    end
    if #series == 0 then
      FN.message(x0, y + 10 * s, x1, y1, firstText or "loading prices", firstText and C.amber or C.off)
      FN.footer(x0, y1, x1)
      return
    end
    setStatus(panel, latest.src, latest.fetchedAt, secs[1], missing > 0 and (missing .. " not loaded") or nil)
    local rows = #series
    local tableH = (rows + 1) * 18 * s + 28 * s
    local cy1 = max(y + 80 * s, y1 - tableH)
    local d = vs.data
    if not d then
      d = {series = series, rev = 0}
      vs.data = d
    end
    d.series = series
    if d.revSum ~= revs or d.n ~= rows then
      d.revSum, d.n = revs, rows
      d.rev = d.rev + 1
    end
    vs.obj.fontSize = max(10, floor(12 * s + 0.5))
    CHART.comp(vs.obj, d, x0, y, x1, cy1, {alpha = SKIN.alpha})
    -- the returns table
    local ty = cy1 + 4 * s
    local cw = (x1 - x0 - 110 * s) / 4
    SKIN.text(x0 + 2 * s, ty, "RETURN", 12 * s, C.cyan, {kind = "mono_s"})
    for k, h in ipairs{"1M", "3M", "YTD", "1Y"} do
      SKIN.text(x0 + 110 * s + k * cw - 6 * s, ty, h, 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    end
    ty = ty + 18 * s
    for _, e in ipairs(series) do
      local sr = e.sr
      SKIN.text(x0 + 2 * s, ty, e.label, 13 * s, C.amber, {kind = "mono_s", maxWidth = 104 * s})
      local vals = {returnOver(sr, 30 * 86400), returnOver(sr, 91 * 86400), returnYtd(sr), returnOver(sr, 365 * 86400)}
      for k = 1, 4 do
        local v = vals[k]
        local text = v and (glyph(v) .. U.fmtNum(abs(v), 1) .. "%") or "-"
        SKIN.text(x0 + 110 * s + k * cw - 6 * s, ty, text, 13 * s, v and dirRgb(v) or C.off,
          {kind = "mono_s", align = "right"})
      end
      ty = ty + 18 * s
    end
    FN.footer(x0, y1, x1)
  end

  FN.register("COMP", {
    subscribe = startComp,
    draw = drawComp,
    caption = function(panel)
      local parts = {}
      for _, sc in ipairs(compSecs(panel)) do parts[#parts + 1] = sc and (sc.ticker or sc.label) or "?" end
      return "COMP " .. table.concat(parts, " ") .. " " .. rangeOf(panel)
    end,
  })

  ---------------------------------------------------------------- DES: the price block
  local function stat(x, y, w, label, value, rgb)
    local s = SKIN.s
    SKIN.text(x, y, label, 11 * s, C.off, {kind = "mono_s", maxWidth = w})
    SKIN.text(x, y + 13 * s, value or "-", 15 * s, rgb or C.white, {kind = "mono_s", maxWidth = w})
  end

  -- A low-high bar with a marker at `v`.
  local function rangeBar(x0, y, x1, lo, hi, v, label, sym)
    local s = SKIN.s
    SKIN.text(x0, y, label, 11 * s, C.off, {kind = "mono_s"})
    local by = y + 16 * s
    SKIN.rect(x0, by + 4 * s, x1, by + 7 * s, C.grid, 1)
    if lo and hi and v and hi > lo then
      local mx = x0 + (x1 - x0) * U.clamp((v - lo) / (hi - lo), 0, 1)
      SKIN.rect(mx - 2 * s, by, mx + 2 * s, by + 11 * s, C.amber, 1)
    end
    SKIN.text(x0, by + 12 * s, lo and EQ.fmtPx(sym, lo) or "-", 12 * s, C.white, {kind = "mono_s"})
    SKIN.text(x1, by + 12 * s, hi and EQ.fmtPx(sym, hi) or "-", 12 * s, C.white, {kind = "mono_s", align = "right"})
    return by + 30 * s
  end

  -- Name, the big price with its change, the day's numbers and the ranges. Returns the y under it.
  function EQ.priceBlock(panel, x0, y0, x1, y1)
    local s = SKIN.s
    local sec = panel.sec
    local q = quoteOf(sec)
    local y = y0
    SKIN.text(x0 + 2 * s, y, sec.label or "?", 18 * s, C.amber, {kind = "tag"})
    local name = (q and q.name) or sec.name
    if name then
      SKIN.text(x0 + 2 * s, y + 24 * s, name, 14 * s, C.white, {kind = "mono_s", maxWidth = x1 - x0 - 8 * s})
    end
    local sub = {}
    if q and q.exch then sub[#sub + 1] = q.exch end
    if q and q.cur then sub[#sub + 1] = q.cur end
    if #sub > 0 then
      SKIN.text(x1 - 4 * s, y + 2 * s, table.concat(sub, "  "), 12 * s, C.off, {kind = "mono_s", align = "right"})
    end
    y = y + 46 * s
    if not (q and q.last) then
      local text, state = stateText(sec)
      FN.message(x0, y, x1, y1, text or "loading", state == "setup" and C.amber or C.off,
        state == "setup" and "Pick the price source in SRC <GO>" or nil)
      return y + 40 * s
    end
    local bigH = 38 * s
    flashBox(sec.sym, x0, y, x0 + 260 * s, y + bigH)
    local f = fx(q)
    SKIN.text(x0 + 4 * s, y, f.price, 32 * s, C.white, {kind = "display", vcenter = bigH})
    local bw = SKIN.measure(f.price, 32 * s, "display")
    SKIN.text(x0 + 16 * s + bw, y, f.both, 18 * s, f.rgbChg, {kind = "tag", vcenter = bigH,
      maxWidth = x1 - x0 - bw - 20 * s})
    y = y + bigH + 8 * s
    local cols = max(2, min(4, floor((x1 - x0) / (130 * s))))
    local cw = (x1 - x0) / cols
    if not f.cells then
      f.cells = {
        {"OPEN", q.open and fmtPx(q.sym, q.open)}, {"PREV CLOSE", q.prev and fmtPx(q.sym, q.prev)},
        {"DAY HIGH", q.high and fmtPx(q.sym, q.high)}, {"DAY LOW", q.low and fmtPx(q.sym, q.low)},
        {"VOLUME", q.vol and q.vol > 0 and U.fmtCompact(q.vol)}, {"MARKET CAP", q.mcap and U.fmtCompact(q.mcap)},
        {"52W HIGH", q.hi52 and fmtPx(q.sym, q.hi52)}, {"52W LOW", q.lo52 and fmtPx(q.sym, q.lo52)},
      }
    end
    local cells = f.cells
    for k, c in ipairs(cells) do
      local col, row = (k - 1) % cols, (k - 1) // cols
      stat(x0 + col * cw + 2 * s, y + row * 38 * s, cw - 8 * s, c[1], c[2])
    end
    y = y + math.ceil(#cells / cols) * 38 * s + 4 * s
    if y + 60 * s < y1 then
      y = rangeBar(x0 + 2 * s, y, x1 - 6 * s, q.low, q.high, q.last, "DAY RANGE", q.sym)
      if q.hi52 and q.lo52 and y + 40 * s < y1 then
        y = rangeBar(x0 + 2 * s, y, x1 - 6 * s, q.lo52, q.hi52, q.last, "52 WEEK RANGE", q.sym)
      end
    end
    setStatus(panel, q.src, q.fetchedAt, sec, q.time and ("last trade " .. U.nyFormat(q.time, "%d %b %H:%M") .. " NY") or nil)
    return y
  end

  local function startDes(panel)
    panel.vs = {}
    local sec = panel.sec
    if not sec then return end
    FN.sub(panel, "", {kind = "quote", secs = {sec}})
    FN.sub(panel, "m", {kind = "meta", sec = sec})
  end

  local function drawDes(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local s = SKIN.s
    local y = EQ.priceBlock(panel, x0, y0, x1, y1)
    if y + 30 * s < y1 then
      SKIN.text(x0 + 2 * s, y + 4 * s, "Company facts and filings are not in this build yet.", 12 * s, C.off,
        {kind = "mono_s", maxWidth = x1 - x0 - 8 * s})
    end
    FN.footer(x0, y1, x1)
  end

  FN.register("DES", {subscribe = startDes, draw = drawDes})

  ---------------------------------------------------------------- W: watchlists
  local WKEY = "watch.v1"
  local MAX_LISTS, MAX_ITEMS, TAPE_MAX = 8, 60, 14
  local DEFAULT_LIST = "WATCH"
  local DEFAULT_ITEMS = {"NVDA", "ANT", "SPX", "NDX", "INDU", "VIX", "EURUSD", "USDJPY", "CL1", "GC1", "BTC", "ETH",
    "US10Y"}
  local WL = {order = {DEFAULT_LIST}, lists = {[DEFAULT_LIST] = {items = {}}}, active = DEFAULT_LIST}
  EQ.watch = WL
  EQ.DEFAULT_ITEMS = DEFAULT_ITEMS

  local function wlSave()
    local out = {active = WL.active, order = WL.order, lists = {}}
    for name, l in pairs(WL.lists) do out.lists[name] = l.items end
    local ok, err = pcall(wum.storage.set, WKEY, out)
    if not ok then U.log("warn", "could not save the watchlists", err) end
  end

  do
    for i, t in ipairs(DEFAULT_ITEMS) do WL.lists[DEFAULT_LIST].items[i] = t end
    local ok, v = pcall(wum.storage.get, WKEY)
    if ok and type(v) == "table" and type(v.lists) == "table" and type(v.order) == "table" then
      local order, lists = {}, {}
      for _, name in ipairs(v.order) do
        local items = v.lists[name]
        if type(name) == "string" and #name <= 24 and type(items) == "table" and #order < MAX_LISTS and not lists[name] then
          local clean = {}
          for _, t in ipairs(items) do
            if type(t) == "string" and #t <= 40 and #clean < MAX_ITEMS then clean[#clean + 1] = t end
          end
          order[#order + 1] = name
          lists[name] = {items = clean}
        end
      end
      if #order > 0 then
        WL.order, WL.lists = order, lists
        WL.active = lists[v.active] and v.active or order[1]
      end
    end
  end

  -- The securities of a list, parsed once and kept (the parse is the expensive part); at most 12 new parses per call.
  -- Returns the securities so far and whether every entry has been looked at.
  local function wlSecs(name)
    local l = WL.lists[name]
    if not l then return {}, true end
    l.secs = l.secs or {}
    local parsed, done = 0, true
    for i, text in ipairs(l.items) do
      if l.secs[i] == nil then
        if parsed >= 12 then
          done = false
          break
        end
        parsed = parsed + 1
        local res = CMD.parse(text, {})
        l.secs[i] = (res and res.sec) or false
      end
    end
    local out = {}
    for i = 1, #l.items do
      if l.secs[i] then out[#out + 1] = l.secs[i] end
    end
    return out, done
  end

  local function pushTape()
    local secs, done = wlSecs(WL.active)
    for _ = 1, 6 do
      if done then break end
      secs, done = wlSecs(WL.active)
    end
    local list = {}
    for i = 1, min(#secs, TAPE_MAX) do list[i] = secs[i] end
    if SHELL.setTapeList and #list > 0 then SHELL.setTapeList(list) end
  end

  local function wlTouch(name)
    local l = WL.lists[name]
    if l then l.secs = nil end
    wlSave()
    if name == WL.active then pushTape() end
  end

  local function wlEnsure(name)
    if WL.lists[name] then return true end
    if #WL.order >= MAX_LISTS then return false, "At most " .. MAX_LISTS .. " lists." end
    WL.order[#WL.order + 1] = name
    WL.lists[name] = {items = {}}
    return true
  end

  local function wlAdd(name, sec)
    local l = WL.lists[name]
    if not l then return false end
    for i, t in ipairs(l.items) do
      if t == sec.label or (l.secs and l.secs[i] and l.secs[i].sym == sec.sym) then return true end
    end
    if #l.items >= MAX_ITEMS then return false, "A list holds at most " .. MAX_ITEMS .. " securities." end
    l.items[#l.items + 1] = sec.label
    wlTouch(name)
    return true
  end

  local function wlDel(name, sec)
    local l = WL.lists[name]
    if not l then return false end
    wlSecs(name)
    for i, t in ipairs(l.items) do
      if t == sec.label or (l.secs and l.secs[i] and l.secs[i].sym == sec.sym) then
        table.remove(l.items, i)
        wlTouch(name)
        return true
      end
    end
    return false
  end
  EQ.wlAdd, EQ.wlDel, EQ.wlSecs = wlAdd, wlDel, wlSecs

  local function watchSubscribe(panel)
    local secs = wlSecs(WL.active)
    if panel.vs then panel.vs.subbed = #secs end
    if #secs > 0 then
      FN.sub(panel, "", {kind = "quote", secs = secs})
    elseif NET.unsubscribe then
      NET.unsubscribe(panel.owner)
    end
  end

  local function startWatch(panel)
    local o = panel.opts or {}
    local msg
    if o.list then
      local ok, why = wlEnsure(o.list)
      if ok then
        WL.active = o.list
        wlSave()
        pushTape()
      else
        msg = why
      end
    end
    if o.action == "add" or o.action == "del" then
      for _, sec in ipairs(o.secs or {}) do
        if o.action == "add" then
          local ok, why = wlAdd(WL.active, sec)
          if not ok then msg = why end
        elseif not wlDel(WL.active, sec) then
          msg = (sec.label or "?") .. " is not in " .. WL.active .. "."
        end
      end
      -- the command is done: the panel (and the command saved with it) goes back to the plain list
      panel.opts = {action = "show"}
      panel.res.opts = panel.opts
      panel.res.args = {}
      panel.args = panel.res.args
      panel.res.text = "W"
      panel.res.raw = "W"
      if SHELL.save then SHELL.save() end
    end
    panel.vs = {msg = msg, msgAt = U.now()}
    watchSubscribe(panel)
  end

  local function drawWatch(panel, x0, y0, x1, y1)
    local s = SKIN.s
    local vs = panel.vs
    if not vs then return end
    local name = WL.active
    local secs, done = wlSecs(name)
    local y = y0
    if #WL.order > 1 then
      local items = {}
      for _, n in ipairs(WL.order) do
        items[#items + 1] = {id = "p" .. panel.i .. ".wl." .. n, label = n, on = n == name, tip = "Show this list"}
      end
      local y2, hit = flow(items, x0, y, x1)
      y = y2
      if hit then
        WL.active = hit:match("%.wl%.(.+)$")
        wlSave()
        pushTape()
        panel.scroll = 0
        watchSubscribe(panel)
        return
      end
    end
    if #secs ~= vs.subbed or not done then watchSubscribe(panel) end
    local w = x1 - x0
    local rowH = 24 * s
    local showName = w > 420 * s
    local showSpark = w > 330 * s
    local sparkW = 52 * s
    local cLast = x1 - 16 * s - (showSpark and sparkW + 6 * s or 0) - 150 * s    -- right edge of the last price
    local cChg = cLast + 78 * s
    local cPct = cChg + 72 * s
    local xSpark = cPct + 8 * s
    SKIN.text(x0 + 2 * s, y, "SECURITY", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(cLast, y, "LAST", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(cChg, y, "CHG", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(cPct, y, "CHG%", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    y = y + 18 * s
    if #secs == 0 then
      FN.message(x0, y, x1, y1, "This list is empty", C.amber, "W ADD NVDA US Equity adds a security")
      FN.footer(x0, y1, x1)
      return
    end
    local latest, nextPanel
    local panels = SHELL.panels and SHELL.panels()
    local split = LAYOUT.maximised(SHELL.scene()) and 1 or LAYOUT.split(SHELL.scene())
    if split > 1 and panels then nextPanel = panels[panel.i % split + 1] end
    local msgH = 0
    if vs.msg and U.now() - vs.msgAt < 8000 then
      SKIN.text(x0 + 2 * s, y1 - 36 * s, vs.msg, 12 * s, C.down, {kind = "mono_s", maxWidth = x1 - x0})
      msgH = 18 * s
    end
    FN.list(panel, "w." .. panel.i, x0, y, x1, y1 - 20 * s - msgH, #secs, rowH, function(i, rx0, ry0, rx1, ry1)
      local sec = secs[i]
      local id = "p" .. panel.i .. ".wr." .. i
      W.region(id, rx0, ry0, rx1, ry1)
      local hover = W.active and W.inside(rx0, ry0, rx1, ry1)
      if hover then SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.9) end
      local q = quoteOf(sec)
      if q and q.last then
        flashBox(sec.sym, cLast - 100 * s, ry0 + 1, cPct + 4 * s, ry1 - 1)
        if q.fetchedAt and (not latest or q.fetchedAt > latest.fetchedAt) then latest = q end
      end
      SKIN.text(rx0 + 2 * s, ry0, sec.ticker or "?", 15 * s, C.amber, {kind = "mono_s", vcenter = rowH, maxWidth = 100 * s})
      if showName then
        local nx = rx0 + 100 * s
        SKIN.text(nx, ry0, (q and q.name) or sec.name or "", 13 * s, C.off,
          {kind = "mono_s", vcenter = rowH, maxWidth = cLast - 110 * s - nx})
      end
      if q and q.last then
        local f = fx(q)
        SKIN.text(cLast, ry0, f.price, 15 * s, C.white, {kind = "mono_s", align = "right", vcenter = rowH})
        SKIN.text(cChg, ry0, f.chg, 14 * s, f.rgbChg, {kind = "mono_s", align = "right", vcenter = rowH})
        SKIN.text(cPct, ry0, f.pct, 14 * s, f.rgbPct, {kind = "mono_s", align = "right", vcenter = rowH})
      else
        local text = stateText(sec) or "loading"
        SKIN.text(cPct, ry0, text, 12 * s, C.off, {kind = "mono_s", align = "right", vcenter = rowH,
          maxWidth = cPct - (rx0 + 110 * s)})
      end
      if showSpark then
        local sp = MODEL.spark(sec.sym)
        if sp then
          CHART.spark("w" .. panel.i .. "." .. sec.sym, sp, xSpark, ry0 + (rowH - 16 * s) / 2, sparkW, 16 * s,
            {alpha = SKIN.alpha})
        end
      end
      if hover then
        local bx = rx1 - 18 * s
        W.tooltip(id, rx0, ry0, rx1, ry1, nextPanel and "Click: open. Ctrl+click: open in the next panel."
          or "Click: open the price graph")
        if W.region(id .. ".x", bx, ry0 + 3 * s, bx + 14 * s, ry1 - 3 * s) then
          SKIN.text(bx + 7 * s, ry0, "x", 13 * s, C.down, {kind = "mono_s", align = "center", vcenter = rowH})
          W.tooltip(id .. ".x", bx, ry0, bx + 14 * s, ry1, "Remove from the list")
        end
      end
      local c = W.clicked(id)
      local cx = W.clicked(id .. ".x")
      if cx then
        wlDel(name, sec)
        vs.subbed = nil
      elseif c then
        local target = (W.ctrl and nextPanel) and nextPanel or panel
        U.emit("shell.load", target, sec.label .. " GP", true)
      end
    end)
    if latest then setStatus(panel, latest.src, latest.fetchedAt, secs[1])
    else setStatus(panel, nil, nil, nil, "waiting for prices") end
    FN.footer(x0, y1, x1)
  end

  FN.register("W", {
    subscribe = startWatch,
    draw = drawWatch,
    caption = function() return "W  " .. WL.active end,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
  })

  -- the tape follows the saved list from the start
  pushTape()

  ---------------------------------------------------------------- MOST: gainers, losers, actives
  local TABS = {{"gainers", "GAINERS", "day_gainers"}, {"losers", "LOSERS", "day_losers"},
    {"actives", "ACTIVES", "most_actives"}}
  local FALLBACK_AFTER = 8             -- seconds without a screener answer before the S&P 100 ranking takes over
  local universe                       -- {secs, at}: the bundled US large caps, parsed a few per frame

  local function tabOf(panel)
    local pick = panel.opts and panel.opts.pick or "actives"
    for _, t in ipairs(TABS) do
      if t[1] == pick then return t end
    end
    return TABS[3]
  end

  local function startMost(panel)
    panel.vs = {t0 = os.time(), fb = false}
    FN.sub(panel, "", {kind = "screener", id = tabOf(panel)[3], count = 25})
  end

  local function setTab(panel, key)
    panel.opts.pick = key
    panel.res.args = {key:upper()}
    panel.args = panel.res.args
    panel.res.text = CMD.canonical(panel.res)
    if SHELL.save then SHELL.save() end
    FN.dropSubs(panel)
    startMost(panel)
  end

  local function universeStep()
    if not universe then universe = {secs = {}, at = 1} end
    local list = DATA.universe
    local n = 0
    while universe.at <= #list and n < 20 do
      local e = list[universe.at]
      universe.at = universe.at + 1
      if e.k == "EQUITY" and (e.x == "US" or e.x == nil) then
        local res = CMD.parse(e.t .. " US Equity", {})
        if res and res.sec then universe.secs[#universe.secs + 1] = res.sec end
        n = n + 1
      end
    end
    return universe.at > #list
  end

  -- The fallback table: the bundled US large caps ranked from their spark quotes.
  local function fallbackRows(tab)
    local rows = {}
    for _, sec in ipairs(universe and universe.secs or {}) do
      local q = MODEL.quote(sec.sym)
      if q and q.last and q.chgPct then
        rows[#rows + 1] = {sym = sec.ticker, name = q.name or sec.name, last = q.last, chg = q.chg, chgPct = q.chgPct,
          vol = q.vol, fetchedAt = q.fetchedAt, src = q.src}
      end
    end
    local key = tab[1]
    table.sort(rows, function(a, b)
      if key == "gainers" then return a.chgPct > b.chgPct end
      if key == "losers" then return a.chgPct < b.chgPct end
      return abs(a.chgPct) > abs(b.chgPct)
    end)
    while #rows > 25 do rows[#rows] = nil end
    return rows
  end

  local function drawMost(panel, x0, y0, x1, y1)
    local vs = panel.vs
    if not vs then return end
    local s = SKIN.s
    local tab = tabOf(panel)
    local items = {}
    for _, t in ipairs(TABS) do
      items[#items + 1] = {id = "p" .. panel.i .. ".mo." .. t[1], label = t[2], on = t == tab, tip = "Show " .. t[2]:lower()}
    end
    local y, hit = flow(items, x0, y0, x1)
    if hit then
      setTab(panel, hit:match("%.mo%.(.+)$"))
      return
    end
    local scr = MODEL.screens[tab[3]]
    local rows, note, src, fetched
    if scr and os.time() - (scr.fetchedAt or 0) < 1800 then
      rows, src, fetched = scr.rows, scr.src, scr.fetchedAt
      vs.fb = false
    elseif not vs.fb and (CFG.get("equitySource") ~= "yahoo" or os.time() - vs.t0 >= FALLBACK_AFTER) then
      vs.fb, vs.fbDone = true, false
    elseif not vs.fb then
      SKIN.redrawIn((vs.t0 + FALLBACK_AFTER - os.time()) * 1000)
    end
    if vs.fb then
      if not vs.fbDone then
        vs.fbDone = universeStep()
        if not vs.fbDone then SKIN.redrawIn(0) end   -- parsed a few per frame
        if vs.fbDone then FN.sub(panel, "u", {kind = "quote", secs = universe.secs, every = 120}) end
      end
      rows = fallbackRows(tab)
      note = "S&P 100 fallback" .. (tab[1] == "actives" and ": ranked by size of move (no volume in this feed)" or "")
      local latest
      for _, r in ipairs(rows) do
        if r.fetchedAt and (not latest or r.fetchedAt > latest) then latest = r.fetchedAt end
      end
      src, fetched = rows[1] and rows[1].src, latest
    end
    if not rows or #rows == 0 then
      local probe = (universe and universe.secs[1]) or {feed = "quote", sym = "NVDA"}
      local text, state = stateText(probe)
      FN.message(x0, y + 10 * s, x1, y1, vs.fb and (text or "loading the S&P 100") or "loading the screener",
        state == "setup" and C.amber or C.off, state == "setup" and "Pick the price source in SRC <GO>" or nil)
      FN.footer(x0, y1, x1)
      return
    end
    setStatus(panel, src, fetched, nil, note)
    local w = x1 - x0
    local cPct = x1 - 20 * s
    local cChg = cPct - 74 * s
    local cLast = cChg - 70 * s
    local cVol = cLast - 80 * s
    local showVol = w > 480 * s and not vs.fb
    SKIN.text(x0 + 2 * s, y, "#", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(x0 + 30 * s, y, "SYMBOL", 12 * s, C.cyan, {kind = "mono_s"})
    if showVol then SKIN.text(cVol, y, "VOLUME", 12 * s, C.cyan, {kind = "mono_s", align = "right"}) end
    SKIN.text(cLast, y, "LAST", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(cChg, y, "CHG", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(cPct, y, "CHG%", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    y = y + 18 * s
    local rowH = 22 * s
    FN.list(panel, "mo." .. panel.i, x0, y, x1, y1 - 20 * s, #rows, rowH, function(i, rx0, ry0, rx1, ry1)
      local r = rows[i]
      local id = "p" .. panel.i .. ".mr." .. i
      W.region(id, rx0, ry0, rx1, ry1)
      if W.active and W.inside(rx0, ry0, rx1, ry1) then
        SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.9)
        W.tooltip(id, rx0, ry0, rx1, ry1, "Click: open the price graph")
      end
      SKIN.text(rx0 + 2 * s, ry0, tostring(i), 12 * s, C.off, {kind = "mono_s", vcenter = rowH})
      SKIN.text(rx0 + 30 * s, ry0, r.sym, 14 * s, C.amber, {kind = "mono_s", vcenter = rowH})
      local nx = rx0 + 100 * s
      local nameR = (showVol and cVol or cLast) - 90 * s
      if r.name and nameR - nx > 40 * s then
        SKIN.text(nx, ry0, r.name, 12 * s, C.off, {kind = "mono_s", vcenter = rowH, maxWidth = nameR - nx})
      end
      local f = fxCache[r]
      if not f then
        local pct = r.chgPct
        f = {price = U.fmtPrice(r.last), chg = r.chg and U.fmtChg(r.chg) or "-",
          pct = pct and (glyph(pct) .. U.fmtNum(abs(pct), 2) .. "%") or "-", rgbChg = dirRgb(r.chg or pct),
          rgbPct = dirRgb(pct), vol = r.vol and r.vol > 0 and U.fmtCompact(r.vol) or "-"}
        fxCache[r] = f
      end
      if showVol then
        SKIN.text(cVol, ry0, f.vol, 13 * s, C.white, {kind = "mono_s", align = "right", vcenter = rowH})
      end
      SKIN.text(cLast, ry0, f.price, 14 * s, C.white, {kind = "mono_s", align = "right", vcenter = rowH})
      SKIN.text(cChg, ry0, f.chg, 13 * s, f.rgbChg, {kind = "mono_s", align = "right", vcenter = rowH})
      SKIN.text(cPct, ry0, f.pct, 13 * s, f.rgbPct, {kind = "mono_s", align = "right", vcenter = rowH})
      if W.clicked(id) then U.emit("shell.load", panel, r.sym .. " US Equity GP", true) end
    end)
    FN.footer(x0, y1, x1)
  end

  FN.register("MOST", {
    subscribe = startMost,
    draw = drawMost,
    caption = function(panel) return "MOST  " .. tabOf(panel)[2] end,
    onKey = function(panel, action)
      if action == "tab" then
        local t = tabOf(panel)
        for i, e in ipairs(TABS) do
          if e == t then
            setTab(panel, TABS[i % #TABS + 1][1])
            return true
          end
        end
      end
      return FN.scrollKey(panel, action)
    end,
  })

  ---------------------------------------------------------------- debug hook (the Debug hooks setting)
  -- CHOAM.debugView(i): what panel i (default the active one) is showing, as JSON: the series (key, bars, first and last
  -- bar, last close), the crosshair readout of a chart, and the first HP row. Read-only; for the in-game checks.
  function CHOAM.debugView(i)
    if not CFG.get("debug") then return nil, "turn on the Debug hooks setting first" end
    local p = SHELL.panel(i or SHELL.active())
    if not p then return nil, "no such panel" end
    local out = {fn = p.fn, cmd = p.res and p.res.text, sec = p.sec and p.sec.sym}
    if p.sec and (p.fn == "GP" or p.fn == "GIP" or p.fn == "GPO" or p.fn == "GPC" or p.fn == "HP" or p.fn == "COMP") then
      local sr = EQ.series(p.sec, rangeOf(p), intervalOf(p))
      if sr then
        out.series = {key = sr.key, n = sr.n, interval = sr.interval, gran = sr.gran, src = sr.src,
          first = os.date("!%Y-%m-%d %H:%M", sr.t[1]), last = os.date("!%Y-%m-%d %H:%M", sr.t[sr.n]),
          lastClose = sr.c[sr.n]}
      end
    end
    local vs = p.vs
    if vs and vs.chart and vs.chart.readout then out.readout = vs.chart.readout.fields end
    if vs and vs.p and vs.rows then
      local n = vs.p.n
      local info = CHART.barInfo(vs.p, n)
      out.hpNewest = info and CHART.fields(info)
    end
    return wum.json.encode(out)
  end
end
