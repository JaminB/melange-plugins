-- Crypto prices: Coinbase Exchange (public ticker, 24 h stats and candles) with Kraken as the fallback when Coinbase
-- is cooling down or not allowed. Both are low-risk sources that need no key. Quotes land in MODEL under the product
-- name ("BTC-USD"), the key CMD gives a crypto security as `sym`.
--
-- Coinbase has no batch call, so each coin is one ticker request per refresh plus one stats request every 5 min (the
-- 24 h open for the change). Kraken answers a whole batch of pairs in one call, so two or more coins on screen are one
-- Kraken request per refresh (its change is since midnight UTC), and Coinbase prices a single coin, the coins Kraken
-- has no pair for, and everything once a batch was refused (an unknown pair fails the whole call).
do
  local function num(v) return MODEL.num(v) end

  NET.coinbase, NET.kraken = {}, {}
  local C, K = NET.coinbase, NET.kraken
  NET.CRYPTO_TEXT = "crypto source not available (SRC <GO>)"

  -- "2026-11-26T09:30:01.643802905Z" -> unix seconds (UTC), or nil.
  function NET.parseIso(s)
    if type(s) ~= "string" then return nil end
    local d, hh, mm, ss = s:match("^(%d%d%d%d%-%d%d%-%d%d)T(%d%d):(%d%d):(%d%d)")
    local base = d and U.parseDate(d)
    if not base then return nil end
    return base + tonumber(hh) * 3600 + tonumber(mm) * 60 + tonumber(ss)
  end

  function NET.isoTime(t) return os.date("!%Y-%m-%dT%H:%M:%SZ", t) end

  ---------------------------------------------------------------- Coinbase
  function C.applyTicker(data, sym, now)
    if type(data) ~= "table" then return false, "decode" end
    local last = num(data.price)
    if not last then return false, "decode" end
    MODEL.putQuote(sym, {last = last, time = NET.parseIso(data.time), vol = data.volume, cur = sym:match("%-(%a+)$")},
      "coinbase", now)
    NET.noData[sym] = nil
    return true
  end

  function C.applyStats(data, sym, now)
    if type(data) ~= "table" then return false, "decode" end
    if not num(data.open) then return false, "decode" end
    -- prev is the 24 h open: the change is against it
    MODEL.putQuote(sym, {prev = data.open, high = data.high, low = data.low, vol = data.volume}, "coinbase", now)
    return true
  end

  -- A candle is [time, low, high, open, close, volume], newest first.
  function C.parseCandles(data)
    if type(data) ~= "table" then return nil end
    local raw = {t = {}, o = {}, h = {}, l = {}, c = {}, v = {}}
    for i, r in ipairs(data) do
      if type(r) == "table" then
        raw.t[i], raw.l[i], raw.h[i], raw.o[i], raw.c[i], raw.v[i] = r[1], r[2], r[3], r[4], r[5], r[6]
      end
    end
    return raw
  end

  ---------------------------------------------------------------- Kraken
  local KRAKEN_BASE = {BTC = "XBT", DOGE = "XDG"}
  local KRAKEN_QUOTES = {USD = true, EUR = true, GBP = true, USDT = true, USDC = true}

  -- The Kraken pair name of a crypto security, then its base and quote, or nil.
  function K.pairOf(sec)
    local base, quote = sec.ticker, sec.quote or "USD"
    if not (base and KRAKEN_QUOTES[quote]) then return nil end
    local kb = KRAKEN_BASE[base] or base
    return kb .. quote, kb, quote
  end

  -- The entry of a Kraken result for a pair (the answer's keys are Kraken's own names: XXBTZUSD, XETHZUSD, SOLUSD).
  local function findPair(result, kbase, quote)
    local direct = {kbase .. quote, "X" .. kbase .. "Z" .. quote, "X" .. kbase .. "X" .. quote}
    for _, k in ipairs(direct) do
      if type(result[k]) == "table" then return result[k] end
    end
    for k, v in pairs(result) do
      if type(v) == "table" and k ~= "last" and k:find(kbase, 1, true) and k:sub(-#quote) == quote then return v end
    end
  end

  -- Reads the error list; returns nil when fine, else kind, retryAfter.
  local function krakenError(data)
    local errs = type(data) == "table" and data.error
    if type(errs) ~= "table" or #errs == 0 then return nil end
    local first = tostring(errs[1])
    if first:find("Too many", 1, true) or first:find("rate limit", 1, true) then return "rate", 60 end
    return "status"
  end

  local function nth(t, i)
    if type(t) == "table" then return t[i] end
  end

  -- entries = {{sym, kbase, quote}, ...}. Kraken's "o" is today's open (UTC), so the change is since midnight UTC.
  function K.applyTicker(data, entries, now)
    if type(data) ~= "table" then return false, "decode" end
    local kind, wait = krakenError(data)
    if kind == "rate" then return false, kind, wait end
    local result = type(data.result) == "table" and data.result or {}
    for _, e in ipairs(entries) do
      local r = findPair(result, e.kbase, e.quote)
      local last = r and num(nth(r.c, 1))
      if last then
        MODEL.putQuote(e.sym, {last = last, prev = r.o, high = nth(r.h, 2), low = nth(r.l, 2), vol = nth(r.v, 2),
          cur = e.quote}, "kraken", now)
        NET.noData[e.sym] = nil
      else
        NET.noData[e.sym] = true
      end
    end
    return true
  end

  -- OHLC rows are [time, open, high, low, close, vwap, volume, count], oldest first.
  function K.parseOhlc(data, kbase, quote)
    if type(data) ~= "table" or krakenError(data) then return nil end
    local result = type(data.result) == "table" and data.result or {}
    local rows = findPair(result, kbase, quote)
    if type(rows) ~= "table" then return nil end
    local raw = {t = {}, o = {}, h = {}, l = {}, c = {}, v = {}}
    for i, r in ipairs(rows) do
      if type(r) == "table" then
        raw.t[i], raw.o[i], raw.h[i], raw.l[i], raw.c[i], raw.v[i] = r[1], r[2], r[3], r[4], r[5], r[7]
      end
    end
    return raw
  end

  ---------------------------------------------------------------- routes and planners
  NET.routes.coinbase = function(sec)
    local out = {"coinbase"}
    if K.pairOf(sec) then out[2] = "kraken" end
    return out, NET.CRYPTO_TEXT
  end

  local function coinbaseOk(now) return NET.sourceStatus("coinbase", now).state == "ok" end

  -- 404: this product does not exist on Coinbase. That is not the source failing.
  local function ownNotFound(sym)
    return function(res)
      if res.error == "status" and res.status == 404 then
        NET.noData[sym] = true
        return true
      end
    end
  end

  NET.COINBASE_STATS_EVERY = 300
  NET.KRAKEN_BATCH = 10
  K.batchRefused = false   -- a batch answered with an error that is not a rate limit: Coinbase per coin from then on

  local function krakenOk(now) return NET.sourceStatus("kraken", now).state == "ok" end

  -- Kraken batches of up to 10 pairs for the items it has pairs for; returns the jobs and the items left over.
  local function krakenJobs(items, out)
    local ks, rest = {}, {}
    for _, it in ipairs(items) do
      local pair, kbase, quote = K.pairOf(it.sec)
      if pair then
        ks[#ks + 1] = {sym = it.sym, pair = pair, kbase = kbase, quote = quote, every = it.every, prio = it.prio}
      else
        rest[#rest + 1] = it
      end
    end
    table.sort(ks, function(a, b) return a.pair < b.pair end)
    for i = 1, #ks, NET.KRAKEN_BATCH do
      local batch, names, every, prio = {}, {}, math.huge, "low"
      for j = i, math.min(i + NET.KRAKEN_BATCH - 1, #ks) do
        batch[#batch + 1] = ks[j]
        names[#names + 1] = ks[j].pair
        if ks[j].every < every then every = ks[j].every end
        if ks[j].prio == "normal" then prio = "normal" end
      end
      out[#out + 1] = {id = "kq:" .. ((i - 1) // NET.KRAKEN_BATCH + 1), source = "kraken", every = every,
        prio = prio, sig = table.concat(names, ","), path = "/0/public/Ticker",
        query = {pair = table.concat(names, ",")}, onData = function(data)
          -- an error that is not a rate limit (an unknown pair fails the whole batch): Coinbase per coin from now on
          if krakenError(data) == "status" then K.batchRefused = true end
          return K.applyTicker(data, batch, os.time())
        end}
    end
    return rest
  end

  NET.addPlanner(function(now)
    local items = NET.quoteSet(function(sec) return sec.feed == "coinbase" and sec.cb ~= nil end)
    local out = {}
    if #items == 0 then return out end
    local cbOk = coinbaseOk(now)
    if cbOk and #items >= 2 and not K.batchRefused and krakenOk(now) then items = krakenJobs(items, out) end
    if cbOk then
      for _, it in ipairs(items) do
        local pair = it.sec.cb
        local path = "/products/" .. pair
        out[#out + 1] = {id = "cb:" .. pair, source = "coinbase", every = it.every, prio = it.prio, sig = pair,
          path = path .. "/ticker", query = {}, onError = ownNotFound(it.sym),
          onData = function(data) return C.applyTicker(data, it.sym, os.time()) end}
        out[#out + 1] = {id = "cs:" .. pair, source = "coinbase", every = NET.COINBASE_STATS_EVERY, prio = "low",
          sig = pair, path = path .. "/stats", query = {}, onError = ownNotFound(it.sym),
          onData = function(data) return C.applyStats(data, it.sym, os.time()) end}
      end
      return out
    end
    -- Coinbase cooling or not allowed: Kraken, batches of up to 10 pairs.
    krakenJobs(items, out)
    return out
  end)

  -- Series: Coinbase candles (at most 300 a request), else Kraken OHLC. Granularity in seconds and the span the
  -- range means.
  local YGRAN = {["1m"] = 60, ["5m"] = 300, ["15m"] = 900, ["60m"] = 3600, ["1d"] = 86400}
  local RANGE_GRAN = {["1D"] = {300, 86400}, ["5D"] = {3600, 5 * 86400}, ["1M"] = {21600, 30 * 86400},
    ["3M"] = {86400, 90 * 86400}, ["6M"] = {86400, 180 * 86400}}
  local DAY = 86400

  local function candleWindow(spec, s, now)
    local gran, span
    if spec.interval and YGRAN[s.interval] then
      gran = YGRAN[s.interval]
      span = gran * 300
    else
      local r = RANGE_GRAN[s.token]
      if r then
        gran, span = r[1], r[2]
      elseif s.token == "YTD" then
        local y = U.nyTime(now).year
        gran = DAY
        span = math.min(300 * DAY, now - (U.parseDate(y .. "-01-01") or now - 300 * DAY))
      else
        gran, span = DAY, 300 * DAY
      end
    end
    local stop = (now // gran + 1) * gran
    return gran, stop - span, stop
  end

  local KRAKEN_INTERVAL = {[60] = 1, [300] = 5, [900] = 15, [1800] = 30, [3600] = 60, [21600] = 240, [86400] = 1440}

  NET.maker("series", "coinbase", function(spec, now)
    local sec = spec.sec
    if not sec.cb then return nil end
    local s = NET.seriesSpec(spec)
    local key = MODEL.seriesKey(sec.sym, s.token, s.interval)
    local every = spec.every or (s.range == "1d" and NET.refreshSecs(sec) or 900)
    local gran, from, stop = candleWindow(spec, s, now)
    local function put(raw, src)
      raw.sym, raw.range, raw.interval, raw.key, raw.src, raw.gran = sec.sym, s.token, s.interval, key, src, gran
      MODEL.putSeries(raw)
      NET.noData[sec.sym] = nil
    end
    if coinbaseOk(now) then
      return {id = "cc:" .. key, source = "coinbase", every = every, sig = key .. "|" .. gran,
        path = "/products/" .. sec.cb .. "/candles",
        query = {granularity = gran, start = NET.isoTime(from), ["end"] = NET.isoTime(stop)},
        onError = ownNotFound(sec.sym),
        onData = function(data)
          local raw = C.parseCandles(data)
          if not raw then return false, "decode" end
          put(raw, "coinbase")
        end}
    end
    local pair, kbase, quote = K.pairOf(sec)
    local kint = KRAKEN_INTERVAL[gran]
    if not (pair and kint) then return nil end
    return {id = "kc:" .. key, source = "kraken", every = every, sig = key .. "|" .. gran, path = "/0/public/OHLC",
      query = {pair = pair, interval = kint, since = from},
      onData = function(data)
        local raw = K.parseOhlc(data, kbase, quote)
        if not raw then return false, "decode" end
        put(raw, "kraken")
      end}
  end)
end
