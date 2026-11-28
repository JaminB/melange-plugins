-- MODEL (src/40_model.lua): what the adapters learned, in the shapes the panels read.
--
--   Quote   {sym, name, last, chg, chgPct, open, high, low, prev, vol, cur, time, hi52, lo52, exch, src, fetchedAt,
--            firstAt, rev, stale, flash = {dir, at}}
--   Series  {key, sym, range, interval, gran, t = {}, o = {}, h = {}, l = {}, c = {}, v = {}, n, tz, cur, src,
--            fetchedAt, rev}      parallel arrays, ascending in time, one entry per bar
--   Spark   a plain array of closes per symbol (for the little graphs)
--
-- Values are rebuilt only when data arrives, and every record carries a revision number: panels and charts cache
-- their geometry under (series key, series.rev, rect, range, style) and rebuild only when that string changes
-- (MODEL.geomKey). Nothing here draws or fetches.
do
  local FLASH_SECS = 1.2
  local MAX_BARS = 5000
  local MAX_SERIES = 24
  local MAX_SPARK = 400

  MODEL.FLASH_SECS = FLASH_SECS
  MODEL.quotes, MODEL.sparks, MODEL.seriesByKey = {}, {}, {}
  MODEL.rev = 0

  -- The clock the flash runs on. The shell may swap in a smoother one; the default is whole seconds.
  function MODEL.clock() return os.time() end

  -- A usable number: Yahoo and friends send JSON null (a sentinel table) for a bar without trades, and Twelve Data
  -- sends numbers as strings.
  function MODEL.num(v)
    if type(v) == "string" then v = tonumber(v) end
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
  end
  local num = MODEL.num

  local function bump(rec)
    MODEL.rev = MODEL.rev + 1
    rec.rev = MODEL.rev
  end

  ---------------------------------------------------------------- quotes
  local FIELDS = {"name", "last", "chg", "chgPct", "open", "high", "low", "prev", "vol", "cur", "time", "hi52", "lo52",
    "exch", "delayMin", "mcap"}
  local TEXT = {name = true, cur = true, exch = true}

  function MODEL.quote(sym) return MODEL.quotes[sym] end

  -- Merges the fields that are present into the quote of `sym` (a spark answer must not wipe the day's high and
  -- low that a chart answer gave). chg and chgPct are derived from last and prev when missing. A changed last
  -- starts the flash. Returns the quote.
  function MODEL.putQuote(sym, f, src, now)
    local q = MODEL.quotes[sym]
    if not q then
      q = {sym = sym}
      MODEL.quotes[sym] = q
    end
    local oldLast = q.last
    for _, k in ipairs(FIELDS) do
      local v = f[k]
      if TEXT[k] then
        if type(v) == "string" and v ~= "" then q[k] = v end
      else
        v = num(v)
        if v ~= nil then q[k] = v end
      end
    end
    if f.chg == nil and f.chgPct == nil and q.last and q.prev and q.prev ~= 0 then
      q.chg = q.last - q.prev
      q.chgPct = q.chg / q.prev * 100
    elseif q.chgPct == nil and q.chg and q.prev and q.prev ~= 0 then
      q.chgPct = q.chg / q.prev * 100
    elseif q.chg == nil and q.chgPct and q.last then
      q.chg = q.last - q.last / (1 + q.chgPct / 100)
    end
    q.src = src or q.src
    q.fetchedAt = now or os.time()
    q.firstAt = q.firstAt or q.fetchedAt
    q.stale = nil
    if oldLast and q.last and q.last ~= oldLast then
      q.flash = {dir = q.last > oldLast and 1 or -1, at = MODEL.clock()}
    end
    bump(q)
    return q
  end

  -- +1 or -1 while the flash of the last change is running, else 0.
  function MODEL.flashOf(sym, now)
    local q = MODEL.quotes[sym]
    local fl = q and q.flash
    if not fl then return 0 end
    if CFG.get and not CFG.get("flash") then return 0 end
    local age = (now or MODEL.clock()) - fl.at
    if age >= FLASH_SECS then
      q.flash = nil
      return 0
    end
    if SKIN.redrawIn then SKIN.redrawIn((FLASH_SECS - age) * 1000) end
    return fl.dir
  end

  -- True when the quote has not been refreshed for `after` seconds (default 3 refresh periods).
  function MODEL.isOld(sym, now, after)
    local q = MODEL.quotes[sym]
    if not q or not q.fetchedAt then return true end
    return (now or os.time()) - q.fetchedAt > (after or 180)
  end

  -- Snapshot of the last prices, small enough for wum.storage (the tape shows it at start before any data arrives).
  function MODEL.snapshot(syms)
    local out = {}
    for _, s in ipairs(syms) do
      local q = MODEL.quotes[s]
      if q and q.last then out[s] = {last = q.last, chg = q.chg, chgPct = q.chgPct, time = q.time, cur = q.cur} end
    end
    return out
  end

  -- Loads a snapshot. Entries are marked stale and never replace live data.
  function MODEL.restore(snap)
    if type(snap) ~= "table" then return end
    for s, r in pairs(snap) do
      if type(s) == "string" and type(r) == "table" and not MODEL.quotes[s] and num(r.last) then
        local q = {sym = s, last = num(r.last), chg = num(r.chg), chgPct = num(r.chgPct), time = num(r.time),
          cur = type(r.cur) == "string" and r.cur or nil, stale = true}
        bump(q)
        MODEL.quotes[s] = q
      end
    end
  end

  ---------------------------------------------------------------- sparks
  function MODEL.putSpark(sym, closes)
    local out = {}
    for i = 1, #closes do
      local v = num(closes[i])
      if v ~= nil then out[#out + 1] = v end
    end
    if #out > MAX_SPARK then
      local keep = {}
      for i = #out - MAX_SPARK + 1, #out do keep[#keep + 1] = out[i] end
      out = keep
    end
    MODEL.sparks[sym] = out
    return out
  end
  function MODEL.spark(sym) return MODEL.sparks[sym] end

  ---------------------------------------------------------------- screens (most active, gainers, losers)
  MODEL.screens = {}
  -- rows = {{sym, name, last, chg, chgPct, vol, mcap}, ...} in the provider's order.
  function MODEL.putScreen(id, rows, src, now)
    local out = {}
    for _, r in ipairs(rows) do
      if type(r.sym) == "string" then
        out[#out + 1] = {sym = r.sym, name = r.name, last = num(r.last), chg = num(r.chg), chgPct = num(r.chgPct),
          vol = num(r.vol), mcap = num(r.mcap)}
      end
    end
    local scr = {id = id, rows = out, src = src, fetchedAt = now or os.time()}
    bump(scr)
    MODEL.screens[id] = scr
    return scr
  end

  ---------------------------------------------------------------- series
  function MODEL.seriesKey(sym, range, interval)
    return sym .. "|" .. tostring(range) .. "|" .. tostring(interval)
  end

  function MODEL.series(key) return MODEL.seriesByKey[key] end

  -- Builds a Series from raw parallel arrays that may hold nulls and may come newest first.
  --   raw = {t, o, h, l, c, v (arrays; t in unix seconds), sym, range, interval, gran, tz, cur, src, fetchedAt}
  -- A bar with no time or no close is dropped (all of its fields). A bar with a close but no open, high or low gets
  -- the close; a missing volume is 0. Bars are put in ascending time order, a repeated time keeps the later bar.
  -- Returns the stored series, which replaces any earlier one of the same key (its rev goes up).
  function MODEL.putSeries(raw)
    local rows = {}
    local t, o, h, l, c, v = raw.t or {}, raw.o or {}, raw.h or {}, raw.l or {}, raw.c or {}, raw.v or {}
    local n = math.max(#t, #c)
    for i = 1, n do
      local ti, ci = num(t[i]), num(c[i])
      if ti and ci then
        rows[#rows + 1] = {ti, num(o[i]) or ci, num(h[i]) or ci, num(l[i]) or ci, ci, num(v[i]) or 0, i}
      end
    end
    table.sort(rows, function(a, b)
      if a[1] ~= b[1] then return a[1] < b[1] end
      return a[7] < b[7]
    end)
    local s = {key = raw.key or MODEL.seriesKey(raw.sym, raw.range, raw.interval), sym = raw.sym, range = raw.range,
      interval = raw.interval, gran = raw.gran, tz = raw.tz, cur = raw.cur, src = raw.src,
      fetchedAt = raw.fetchedAt or os.time(), t = {}, o = {}, h = {}, l = {}, c = {}, v = {}}
    local m = 0
    for _, r in ipairs(rows) do
      if m > 0 and s.t[m] == r[1] then
        s.o[m], s.h[m], s.l[m], s.c[m], s.v[m] = r[2], r[3], r[4], r[5], r[6]
      else
        m = m + 1
        s.t[m], s.o[m], s.h[m], s.l[m], s.c[m], s.v[m] = r[1], r[2], r[3], r[4], r[5], r[6]
      end
    end
    if m > MAX_BARS then
      local drop = m - MAX_BARS
      for _, a in ipairs{s.t, s.o, s.h, s.l, s.c, s.v} do
        table.move(a, drop + 1, m, 1)
        for i = m, m - drop + 1, -1 do a[i] = nil end
      end
      m = MAX_BARS
    end
    s.n = m
    s.dropped = n - m
    local old = MODEL.seriesByKey[s.key]
    MODEL.rev = MODEL.rev + 1
    s.rev = MODEL.rev
    MODEL.seriesByKey[s.key] = s
    if not old then MODEL.trimSeries() end
    return s
  end

  -- Keeps at most MAX_SERIES series: the least recently fetched go first.
  function MODEL.trimSeries()
    local keys = {}
    for k in pairs(MODEL.seriesByKey) do keys[#keys + 1] = k end
    if #keys <= MAX_SERIES then return end
    table.sort(keys, function(a, b) return MODEL.seriesByKey[a].fetchedAt < MODEL.seriesByKey[b].fetchedAt end)
    for i = 1, #keys - MAX_SERIES do MODEL.seriesByKey[keys[i]] = nil end
  end

  -- The first and last bar time of a series, or nil.
  function MODEL.span(s)
    if not s or s.n == 0 then return nil end
    return s.t[1], s.t[s.n]
  end

  -- The cache key for a chart's geometry: it changes when the data, the rectangle, the range or the style does.
  function MODEL.geomKey(series, w, h, range, style)
    return table.concat({series and series.key or "-", series and series.rev or 0, math.floor(w + 0.5),
      math.floor(h + 0.5), tostring(range), tostring(style)}, "|")
  end

  -- Drops everything (tests, and a provider switch that should not show the old provider's numbers).
  function MODEL.reset()
    MODEL.quotes, MODEL.sparks, MODEL.seriesByKey, MODEL.screens = {}, {}, {}, {}
    MODEL.rev = MODEL.rev + 1
  end
end
