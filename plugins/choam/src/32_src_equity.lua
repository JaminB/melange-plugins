-- Equity, index, FX and futures prices: the Yahoo adapter (yahoo-chart: spark, chart, screener) and the Twelve Data
-- adapter (quote, time_series), with the provider switch.
--
-- The `equitySource` setting picks one: "yahoo" (the default, a high-risk source the player turns on), "twelvedata"
-- (a free key the player pastes in core; 8 credits a minute and 800 a day) or "none". With "none", or with the chosen
-- source not allowed, every price cell reads "set up a price source (SRC <GO>)" and the rest of CHOAM (crypto, rates,
-- news, filings) goes on.
--
-- Everything here is parsing and request building. Nothing reaches a host except through the scheduler (30_net),
-- and the quotes and series land in MODEL under the Yahoo form of the symbol whichever provider answered.
do
  -- MODEL (40_model) loads after this fragment, so it is looked up when called.
  local function num(v) return MODEL.num(v) end

  -- CHOAM range -> Yahoo range and interval, Twelve Data interval and bar count.
  NET.RANGES = {
    ["1D"] = {"1d", "5m", "5min", 96},
    ["5D"] = {"5d", "15m", "15min", 130},
    ["1M"] = {"1mo", "1d", "1day", 23},
    ["3M"] = {"3mo", "1d", "1day", 66},
    ["6M"] = {"6mo", "1d", "1day", 130},
    ["YTD"] = {"ytd", "1d", "1day", 260},
    ["1Y"] = {"1y", "1d", "1day", 252},
    ["2Y"] = {"2y", "1d", "1day", 504},
    ["5Y"] = {"5y", "1wk", "1week", 262},
    ["10Y"] = {"10y", "1wk", "1week", 523},
    MAX = {"max", "1mo", "1month", 600},
  }
  -- Yahoo interval -> Twelve Data interval (nil: Twelve Data has none).
  NET.TD_INTERVAL = {["1m"] = "1min", ["5m"] = "5min", ["15m"] = "15min", ["30m"] = "30min", ["60m"] = "1h",
    ["1d"] = "1day", ["1wk"] = "1week", ["1mo"] = "1month"}

  -- The (range, interval) a series spec means: {rangeToken, yahooRange, yahooInterval, tdInterval, tdSize, intraday}.
  function NET.seriesSpec(spec)
    local token = tostring(spec.range or "1Y"):upper()
    local r = NET.RANGES[token] or NET.RANGES["1Y"]
    if not NET.RANGES[token] then token = "1Y" end
    local interval = spec.interval and tostring(spec.interval):lower() or r[2]
    local td = NET.TD_INTERVAL[interval]
    local intraday = interval:match("m$") ~= nil and interval ~= "1mo"
    return {token = token, range = r[1], interval = interval, td = td, tdSize = r[4], intraday = intraday}
  end

  -- The model key a series spec ends up under (charts read MODEL.series(NET.seriesKeyOf(...))).
  function NET.seriesKeyOf(sec, range, interval)
    local s = NET.seriesSpec({range = range, interval = interval})
    return MODEL.seriesKey(sec.sym, s.token, s.interval)
  end

  local function lastNum(arr)
    if type(arr) ~= "table" then return nil end
    for i = #arr, 1, -1 do
      local v = num(arr[i])
      if v ~= nil then return v, i end
    end
  end

  local function closesOf(e)
    local q = type(e.indicators) == "table" and type(e.indicators.quote) == "table" and e.indicators.quote[1]
    if type(q) == "table" then return q, e.timestamp end
    return e, e.timestamp
  end

  ---------------------------------------------------------------- Yahoo
  NET.yahoo = {}
  local Y = NET.yahoo

  -- Spark answers come in two shapes: {SYM = {timestamp, close, previousClose, ...}, ...} (now) and
  -- {spark = {result = {{symbol, response = {{meta, timestamp, indicators}}}}}} (before). Returns
  -- {[sym] = {close = {...}, prev, time}}.
  function Y.sparkEntries(data)
    local out = {}
    if type(data) ~= "table" then return out end
    local sp = data.spark
    if type(sp) == "table" and type(sp.result) == "table" then
      for _, r in ipairs(sp.result) do
        local resp = type(r.response) == "table" and r.response[1]
        if type(r.symbol) == "string" and type(resp) == "table" then
          local q, ts = closesOf(resp)
          local meta = type(resp.meta) == "table" and resp.meta or {}
          out[r.symbol] = {close = q.close, ts = ts, prev = num(meta.previousClose) or num(meta.chartPreviousClose)}
        end
      end
      return out
    end
    for sym, e in pairs(data) do
      if type(sym) == "string" and type(e) == "table" and type(e.close) == "table" then
        out[sym] = {close = e.close, ts = e.timestamp, prev = num(e.previousClose) or num(e.chartPreviousClose)}
      end
    end
    return out
  end

  -- Puts a spark answer into MODEL: last, change against the previous close, the time of the last print and the
  -- spark line. Symbols that were asked for and did not come back are marked in NET.noData.
  function Y.applySpark(data, syms, now)
    local entries = Y.sparkEntries(data)
    local got = 0
    for _, sym in ipairs(syms) do
      local e = entries[sym]
      local last, idx = lastNum(e and e.close)
      if last then
        local t = type(e.ts) == "table" and num(e.ts[idx]) or nil
        MODEL.putQuote(sym, {last = last, prev = e.prev, time = t}, "yahoo", now)
        MODEL.putSpark(sym, e.close)
        NET.noData[sym] = nil
        got = got + 1
      else
        NET.noData[sym] = true
      end
    end
    return got
  end

  -- meta.dataGranularity is seconds in a spark answer and a token ("5m", "1d", "1wk") in a chart answer.
  local UNIT = {m = 60, h = 3600, d = 86400, wk = 604800, mo = 2592000}
  function Y.granSecs(g)
    if type(g) == "number" then return g end
    if type(g) ~= "string" then return nil end
    local n, u = g:match("^(%d+)(%a+)$")
    return n and UNIT[u] and tonumber(n) * UNIT[u] or nil
  end

  -- A chart answer -> raw series arrays plus the meta as quote fields. Returns nil, message when Yahoo says no.
  function Y.parseChart(data, range)
    local c = type(data) == "table" and data.chart
    if type(c) ~= "table" then return nil, "no chart" end
    local r = type(c.result) == "table" and c.result[1]
    if type(r) ~= "table" then
      local msg = type(c.error) == "table" and c.error.description or "no result"
      return nil, msg
    end
    local meta = type(r.meta) == "table" and r.meta or {}
    local q = closesOf(r)
    local prev = num(meta.previousClose)
    if prev == nil and range == "1d" then prev = num(meta.chartPreviousClose) end
    local quote = {last = meta.regularMarketPrice, prev = prev, high = meta.regularMarketDayHigh,
      low = meta.regularMarketDayLow, vol = meta.regularMarketVolume, time = meta.regularMarketTime,
      cur = meta.currency, name = meta.longName or meta.shortName, hi52 = meta.fiftyTwoWeekHigh,
      lo52 = meta.fiftyTwoWeekLow, exch = meta.fullExchangeName or meta.exchangeName}
    local raw = {t = r.timestamp, o = q.open, h = q.high, l = q.low, c = q.close, v = q.volume,
      gran = Y.granSecs(meta.dataGranularity), tz = meta.exchangeTimezoneName, cur = meta.currency}
    return raw, quote
  end

  function Y.parseScreener(data)
    local f = type(data) == "table" and data.finance
    local res = type(f) == "table" and type(f.result) == "table" and f.result[1]
    if type(res) ~= "table" or type(res.quotes) ~= "table" then return nil end
    local rows = {}
    for _, q in ipairs(res.quotes) do
      rows[#rows + 1] = {sym = q.symbol, name = q.shortName or q.longName, last = q.regularMarketPrice,
        chg = q.regularMarketChange, chgPct = q.regularMarketChangePercent, vol = q.regularMarketVolume,
        mcap = q.marketCap}
    end
    return rows
  end

  ---------------------------------------------------------------- Twelve Data
  NET.twelve = {}
  local T = NET.twelve

  -- The Twelve Data symbol of a security, or nil when the free plan does not carry it: US-listed equities and
  -- currency pairs only (indices, futures and foreign exchanges are not offered).
  function T.symbolOf(sec)
    if sec.key == "EQUITY" then
      local ex = DATA.exchanges[sec.exch or "US"]
      if ex and ex[1] == "" and sec.ticker then return (sec.ticker:gsub("%-", ".")) end
    elseif sec.key == "CRNCY" and sec.base and sec.quote then
      return sec.base .. "/" .. sec.quote
    end
  end

  -- "2026-11-25 15:55:00" or "2026-11-25" (UTC, we ask for timezone=UTC) -> unix seconds.
  function T.parseTime(s)
    if type(s) ~= "string" then return nil end
    local d, hh, mm, ss = s:match("^(%d%d%d%d%-%d%d%-%d%d)[ T]?(%d*):?(%d*):?(%d*)")
    local base = d and U.parseDate(d)
    if not base then return nil end
    return base + (tonumber(hh) or 0) * 3600 + (tonumber(mm) or 0) * 60 + (tonumber(ss) or 0)
  end

  -- An error answer {code, message, status = "error"}: kind, retryAfter.
  local function tdError(d)
    local code = num(d.code)
    if code == 429 then return "rate", 60 end
    if code == 401 or code == 403 then return "blocked" end
    return "status"
  end

  -- Applies a /quote answer (flat for one symbol, keyed by symbol for several). `bySym` maps the Twelve Data symbol
  -- to the Yahoo-form key. Returns true, or false, kind, retryAfter when the whole answer is an error.
  function T.applyQuote(data, bySym, now)
    if type(data) ~= "table" then return false, "decode" end
    local entries = {}
    if data.status == "error" then
      -- The whole answer is an error: a rate limit or a bad key backs the source off; anything else (an unknown
      -- symbol in a one-symbol request) just has no data.
      local kind, wait = tdError(data)
      if kind ~= "status" then return false, kind, wait end
      for _, ysym in pairs(bySym) do NET.noData[ysym] = true end
      return true
    elseif type(data.symbol) == "string" then
      entries[data.symbol] = data
    else
      for k, v in pairs(data) do
        if type(k) == "string" and type(v) == "table" then entries[k] = v end
      end
    end
    for tsym, ysym in pairs(bySym) do
      local e = entries[tsym]
      if type(e) ~= "table" or e.status == "error" then
        if type(e) == "table" and num(e.code) == 429 then return false, "rate", 60 end
        NET.noData[ysym] = true
      else
        local w = type(e.fifty_two_week) == "table" and e.fifty_two_week or {}
        MODEL.putQuote(ysym, {last = e.close, prev = e.previous_close, open = e.open, high = e.high, low = e.low,
          vol = e.volume, chg = e.change, chgPct = e.percent_change, cur = e.currency, name = e.name,
          exch = e.exchange, time = e.timestamp or T.parseTime(e.datetime), hi52 = w.high, lo52 = w.low},
          "twelvedata", now)
        NET.noData[ysym] = nil
      end
    end
    return true
  end

  -- A /time_series answer -> raw arrays (newest first in the answer; MODEL puts them in order).
  function T.parseSeries(data)
    if type(data) ~= "table" then return nil, "decode" end
    if data.status == "error" then return nil, tdError(data) end
    local vals = data.values
    if type(vals) ~= "table" then return nil, "no values" end
    local raw = {t = {}, o = {}, h = {}, l = {}, c = {}, v = {}}
    for i, r in ipairs(vals) do
      raw.t[i], raw.o[i], raw.h[i], raw.l[i], raw.c[i], raw.v[i] = T.parseTime(r.datetime), r.open, r.high, r.low,
        r.close, r.volume
    end
    local meta = type(data.meta) == "table" and data.meta or {}
    raw.cur, raw.tz = meta.currency, "UTC"
    return raw
  end

  -- Seconds one full refresh of `n` symbols takes at 8 credits a minute (the status line says so).
  function T.cycleSecs(n)
    local perMin = NET.BUDGET.twelvedata.perMin
    return math.max(60, math.ceil(n / perMin) * 60)
  end

  ---------------------------------------------------------------- routes
  NET.routes.quote = function(sec)
    local p = CFG.get("equitySource")
    if p == "none" then return nil, NET.SETUP_TEXT end
    if p == "twelvedata" then
      if T.symbolOf(sec) then return {"twelvedata"} end
      return nil, "n/a with Twelve Data", "nodata"
    end
    return {"yahoo-chart"}
  end

  ---------------------------------------------------------------- planners
  local function chunks(items, size)
    table.sort(items, function(a, b) return a.sym < b.sym end)
    local out = {}
    for i = 1, #items, size do
      local c = {}
      for j = i, math.min(i + size - 1, #items) do c[#c + 1] = items[j] end
      out[#out + 1] = c
    end
    return out
  end

  local function chunkPlan(c)
    local syms, every, prio = {}, math.huge, "low"
    for _, it in ipairs(c) do
      syms[#syms + 1] = it.sym
      if it.every < every then every = it.every end
      if it.prio == "normal" then prio = "normal" end
    end
    return syms, every, prio
  end

  -- Yahoo: every visible quote is part of one spark request per 20 symbols.
  NET.YAHOO_BATCH = 20
  NET.addPlanner(function(now)
    if CFG.get("equitySource") ~= "yahoo" then return {} end
    local out = {}
    local items = NET.quoteSet(function(sec) return sec.feed == "quote" end)
    for i, c in ipairs(chunks(items, NET.YAHOO_BATCH)) do
      local syms, every, prio = chunkPlan(c)
      out[#out + 1] = {id = "yq:" .. i, source = "yahoo-chart", every = every, prio = prio,
        sig = table.concat(syms, ","), path = "/v8/finance/spark",
        query = {symbols = table.concat(syms, ","), range = "1d", interval = "15m"},
        onData = function(data) Y.applySpark(data, syms, os.time()) end}
    end
    return out
  end)

  -- Twelve Data: up to 8 symbols a request, one credit each, paced by the budget (8 a minute). A closed market
  -- with quotes in hand is polled hourly, which saves the 800 a day.
  NET.TD_BATCH = 8
  NET.addPlanner(function(now)
    if CFG.get("equitySource") ~= "twelvedata" then return {} end
    local items = NET.quoteSet(function(sec) return sec.feed == "quote" and T.symbolOf(sec) ~= nil end)
    local closed = U.marketStatus(now) == "closed"
    local out = {}
    local cycle = T.cycleSecs(#items)
    for i, c in ipairs(chunks(items, NET.TD_BATCH)) do
      local syms, every, prio = chunkPlan(c)
      local tdSyms, bySym, have = {}, {}, true
      for _, it in ipairs(c) do
        local ts = T.symbolOf(it.sec)
        tdSyms[#tdSyms + 1] = ts
        bySym[ts] = it.sym
        if not (MODEL.quote(it.sym) and MODEL.quote(it.sym).last) then have = false end
      end
      every = math.max(every, cycle)
      if closed and have then every = math.max(every, 3600) end
      out[#out + 1] = {id = "tq:" .. i, source = "twelvedata", cost = #c, every = every, prio = prio,
        sig = table.concat(syms, ","), path = "/quote", query = {symbol = table.concat(tdSyms, ",")},
        onData = function(data) return T.applyQuote(data, bySym, os.time()) end}
    end
    return out
  end)

  -- A 404 for one symbol (Yahoo's chart of an unknown or delisted ticker) is that symbol's, not the source failing: it
  -- must not back off every other quote of the source.
  local function ownNotFound(sym)
    return function(res)
      if res.error == "status" and res.status == 404 then
        NET.noData[sym] = true
        return true
      end
    end
  end

  -- Series: one chart or time_series request per subscription.
  NET.maker("series", "quote", function(spec, now)
    local sec = spec.sec
    local s = NET.seriesSpec(spec)
    local key = MODEL.seriesKey(sec.sym, s.token, s.interval)
    local every = spec.every or (s.range == "1d" and NET.refreshSecs(sec) or 900)
    local p = CFG.get("equitySource")
    if p == "yahoo" then
      return {id = "ys:" .. key, source = "yahoo-chart", every = every, sig = key,
        path = "/v8/finance/chart/" .. sec.sym, query = {range = s.range, interval = s.interval},
        onError = ownNotFound(sec.sym),
        onData = function(data)
          local raw, quote = Y.parseChart(data, s.range)
          if not raw then
            NET.noData[sec.sym] = true
            -- Yahoo answered for this symbol (chart.error): it has no data, the source is fine
            if type(data) == "table" and type(data.chart) == "table" then return end
            return false, "nodata"
          end
          raw.sym, raw.range, raw.interval, raw.key, raw.src = sec.sym, s.token, s.interval, key, "yahoo"
          MODEL.putSeries(raw)
          if quote.last then MODEL.putQuote(sec.sym, quote, "yahoo", os.time()) end
          NET.noData[sec.sym] = nil
        end}
    elseif p == "twelvedata" then
      local ts = T.symbolOf(sec)
      if not ts or not s.td then return nil end
      return {id = "ts:" .. key, source = "twelvedata", every = math.max(every, 60), sig = key, path = "/time_series",
        query = {symbol = ts, interval = s.td, outputsize = s.tdSize, timezone = "UTC"},
        onData = function(data)
          local raw, kind, wait = T.parseSeries(data)
          if not raw then
            if kind == "rate" or kind == "blocked" then return false, kind, wait end
            -- an error answer for this symbol (an unknown one, say) is the symbol's, not the source failing
            NET.noData[sec.sym] = true
            if type(data) == "table" and data.status == "error" then return end
            return false, "nodata"
          end
          raw.sym, raw.range, raw.interval, raw.key, raw.src = sec.sym, s.token, s.interval, key, "twelvedata"
          MODEL.putSeries(raw)
          NET.noData[sec.sym] = nil
        end}
    end
  end)

  -- Meta of one security (name, exchange, 52-week range, day range, volume): the DES page.
  NET.maker("meta", "quote", function(spec, now)
    local sec = spec.sec
    local every = spec.every or 3600
    local p = CFG.get("equitySource")
    if p == "yahoo" then
      return {id = "ym:" .. sec.sym, source = "yahoo-chart", every = every, sig = sec.sym,
        path = "/v8/finance/chart/" .. sec.sym, query = {range = "1d", interval = "1d"},
        onError = ownNotFound(sec.sym),
        onData = function(data)
          local raw, quote = Y.parseChart(data, "1d")
          if not raw then
            NET.noData[sec.sym] = true
            -- Yahoo answered for this symbol (chart.error): it has no data, the source is fine
            if type(data) == "table" and type(data.chart) == "table" then return end
            return false, "nodata"
          end
          MODEL.putQuote(sec.sym, quote, "yahoo", os.time())
        end}
    elseif p == "twelvedata" then
      local ts = T.symbolOf(sec)
      if not ts then return nil end
      return {id = "tm:" .. sec.sym, source = "twelvedata", every = math.max(every, 60), sig = sec.sym,
        path = "/quote", query = {symbol = ts},
        onData = function(data) return T.applyQuote(data, {[ts] = sec.sym}, os.time()) end}
    end
  end)

  -- Screener (most active, gainers, losers): Yahoo only. Without it the MOST function ranks the bundled S&P 100 by
  -- spark volume.
  NET.maker("screener", "-", function(spec, now)
    if CFG.get("equitySource") ~= "yahoo" then return nil end
    local id = spec.id or "most_actives"
    local count = spec.count or 25
    return {id = "yx:" .. id, source = "yahoo-chart", every = spec.every or 300, sig = id .. count,
      path = "/v1/finance/screener/predefined/saved", query = {scrIds = id, count = count},
      onData = function(data)
        local rows = Y.parseScreener(data)
        if not rows then return false, "decode" end
        MODEL.putScreen(id, rows, "yahoo", os.time())
        for _, r in ipairs(rows) do
          MODEL.putQuote(r.sym, {last = r.last, chg = r.chg, chgPct = r.chgPct, vol = r.vol, name = r.name,
            mcap = r.mcap}, "yahoo", os.time())
        end
      end}
  end)

  -- A changed provider: ask again at once; the old numbers age out on their own.
  U.on("cfg.changed", function(key)
    if key == "equitySource" then NET.poke() end
  end)
end
