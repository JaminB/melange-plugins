-- NET (30_net.lua) and the equity, crypto and FX adapters (32, 33) through the wum.net mock, on recorded fixtures:
-- coalescing, back-off, hidden and closed rules, Twelve Data pacing, the provider switch, crypto fallback, series.
local T = require("t")
local MW = require("mock_wum")
local check = T.check

local DIR = "tools/tests/fixtures/eq"

local function boot(config)
  config = config or {}; if config.showChip == nil then config.showChip = false end
  local wum, mock, ns, env = T.boot({config = config})
  mock.net.loadFixtures(DIR)
  -- the shell's default panels (WEI among them) subscribe on their own; these tests drive NET directly
  for i = 1, 4 do ns.FN.detach(ns.SHELL.panel(i)) end
  return wum, mock, ns, env
end

local function secOf(ns, text)
  local r = ns.CMD.parse(text, {})
  assert(r and r.sec, "no security for " .. text)
  return r.sec
end

local function count(mock, source, pathPattern)
  local n = 0
  for _, r in ipairs(mock.net.requests) do
    if r.source == source and (not pathPattern or r.path:find(pathPattern)) then n = n + 1 end
  end
  return n
end

local function failing(mock, source, pattern, err)
  table.insert(mock.net.fixtures, 1, {source = source, pattern = pattern, data = function() return nil, err end})
end

local WATCH = {"NVDA", "ANT", "AMD", "MSFT", "AAPL", "SPX", "NDX", "INDU", "VIX", "EURUSD", "USDJPY", "CL1", "GC1"}

local function watchSecs(ns)
  local secs = {}
  for _, t in ipairs(WATCH) do secs[#secs + 1] = secOf(ns, t) end
  secs[#secs + 1] = {ticker = "TNX", key = "INDEX", sym = "^TNX", feed = "quote"}
  return secs
end

---------------------------------------------------------------------------------------------------------- coalescing
do
  local wum, mock, ns = boot()
  local NET, MODEL = ns.NET, ns.MODEL
  local secs = watchSecs(ns)
  check(#secs == 14 and secs[6].sym == "^GSPC" and secs[12].sym == "CL=F", "the 14 watch symbols resolve to Yahoo symbols")
  NET.subscribe("watch", {kind = "quote", secs = secs})
  NET.setOpen(true)
  mock.frames(5, 1)
  check(count(mock, "yahoo-chart") == 1, "14 watch symbols are 1 request (got " .. count(mock, "yahoo-chart") .. ")")
  local req = mock.net.requests[1]
  check(req.path == "/v8/finance/spark" and req.query.range == "1d", "it is a spark request")
  local n = 0
  for _ in req.query.symbols:gmatch("[^,]+") do n = n + 1 end
  check(n == 14, "carrying all 14 symbols (" .. n .. ")")
  for _, s in ipairs(secs) do
    local q = MODEL.quote(s.sym)
    check(q and q.last and q.src == "yahoo", s.sym .. " has a quote")
    check(NET.priceState(s, os.time and mock.epoch + math.floor(mock.now)) == "ok", s.sym .. " cell is ok")
  end
  local nv = MODEL.quote("NVDA")
  check(nv.last == 149.3 and nv.prev == 155.38 and math.abs(nv.chgPct - (-3.9)) < 0.1, "NVDA last, previous close and change")
  check(#MODEL.spark("NVDA") > 10, "the spark line arrives")
  check(next(NET.noData) == nil, "nothing marked missing")
  mock.frames(130, 1)
  check(count(mock, "yahoo-chart") <= 3, "then one request per refresh period, not per frame (" .. count(mock, "yahoo-chart") .. ")")
  -- a second panel showing the same symbols adds no request
  local before = count(mock, "yahoo-chart")
  NET.subscribe("other", {kind = "quote", secs = {secs[1], secs[2]}})
  mock.frames(2, 1)
  check(count(mock, "yahoo-chart") == before, "a second panel with symbols already watched adds nothing")
  -- 21 symbols are 2 requests (20 + 1)
  local wum2, mock2, ns2 = boot()
  local many = {}
  for i = 1, 21 do many[i] = {ticker = "S" .. i, key = "EQUITY", sym = "S" .. i, feed = "quote", exch = "US"} end
  ns2.NET.subscribe("many", {kind = "quote", secs = many})
  ns2.NET.setOpen(true)
  mock2.frames(3, 1)
  check(count(mock2, "yahoo-chart") == 2, "21 symbols are 2 requests")
  local sizes = {}
  for _, r in ipairs(mock2.net.requests) do
    local c = 0
    for _ in r.query.symbols:gmatch("[^,]+") do c = c + 1 end
    sizes[#sizes + 1] = c
  end
  table.sort(sizes)
  check(sizes[1] == 1 and sizes[2] == 20, "split 20 + 1")
end

---------------------------------------------------------------------------------------------------------- back-off
do
  local wum, mock, ns = boot()
  local NET = ns.NET
  failing(mock, "yahoo-chart", "^/v8/finance/spark$", {ok = false, error = "network", message = "down"})
  NET.subscribe("w", {kind = "quote", secs = {secOf(ns, "NVDA")}})
  NET.setOpen(true)
  local times, seen = {}, 0
  for _ = 1, 4000 do
    mock.frame(1)
    if #mock.net.requests > seen then
      seen = #mock.net.requests
      times[#times + 1] = mock.epoch + math.floor(mock.now)
      if seen == 2 then
        mock.frame(1) -- the second failure arrives
        local st = NET.sourceStatus("yahoo-chart", times[2] + 1)
        check(st.state == "cooling" and st.retryIn and st.retryIn > 100, "after the second failure the source is cooling")
        local state, text = NET.priceState(secOf(ns, "NVDA"), times[2] + 1)
        check(state == "cooling" and text == "source cooling down", "the cell says the source is cooling down")
      end
    end
    if seen >= 8 then break end
  end
  check(seen >= 8, "eight attempts happened")
  local want = {60, 120, 240, 480, 900, 900, 900}
  for i = 1, 7 do
    local d = times[i + 1] - times[i]
    check(d >= want[i] and d <= want[i] + 3, string.format("back-off step %d is %d s (got %d)", i, want[i], d))
  end
  -- recovery
  table.remove(mock.net.fixtures, 1)
  mock.frames(920, 1)
  check(NET.sourceStatus("yahoo-chart", mock.epoch + math.floor(mock.now)).state == "ok", "a success ends the back-off")
  check(ns.MODEL.quote("NVDA") ~= nil, "and the data arrives")
  local before = #mock.net.requests
  mock.frames(130, 1)
  check(#mock.net.requests - before >= 1 and #mock.net.requests - before <= 3, "normal pace again")
end

do -- Retry-After longer than the back-off wins; a rate answer inside a 200 backs off too
  local wum, mock, ns = boot()
  failing(mock, "yahoo-chart", "^/v8/finance/spark$", {ok = false, error = "rate", retryAfter = 300})
  ns.NET.subscribe("w", {kind = "quote", secs = {secOf(ns, "NVDA")}})
  ns.NET.setOpen(true)
  local times, seen = {}, 0
  for _ = 1, 500 do
    mock.frame(1)
    if #mock.net.requests > seen then
      seen = #mock.net.requests
      times[#times + 1] = mock.now
    end
  end
  check(#times == 2 and times[2] - times[1] >= 300, "Retry-After 300 s is honoured (" .. tostring(times[2] and times[2] - times[1]) .. ")")
end

---------------------------------------------------------------------------------------------------------- hidden, closed, my turn
do
  local wum, mock, ns = boot()
  local NET = ns.NET
  local secs = {secOf(ns, "NVDA")}
  NET.subscribe("p", {kind = "quote", secs = secs, visible = false})
  NET.setOpen(true)
  mock.frames(200, 1)
  check(#mock.net.requests == 0, "a hidden panel does not poll")
  NET.setVisible("p", true)
  mock.frames(3, 1)
  check(count(mock, "yahoo-chart") == 1, "it polls once it is visible")
  NET.setOpen(false)
  local n = #mock.net.requests
  mock.frames(300, 1)
  check(#mock.net.requests == n, "a closed terminal does not poll a panel")
  NET.subscribe("tape", {kind = "quote", secs = {secOf(ns, "AMD")}, tape = true})
  mock.frames(3, 1)
  check(#mock.net.requests > n, "a closed terminal polls the tape")
  mock.configValues.tape = "off"
  mock.frames(2, 1)
  n = #mock.net.requests
  mock.frames(300, 1)
  check(#mock.net.requests == n, "with the tape off nothing polls")
  mock.configValues.tape = "others"
  mock.frames(2, 1)
  mock.frames(3, 1)
  check(#mock.net.requests > n, "tape back on, polling again")

  -- my own turn
  local wum2, mock2, ns2 = boot()
  local N2 = ns2.NET
  N2.subscribe("p", {kind = "quote", secs = {secOf(ns2, "NVDA")}})
  N2.subscribe("tape", {kind = "quote", secs = {secOf(ns2, "AMD")}, tape = true})
  N2.setOpen(true)
  mock2.frames(3, 1)
  N2.setVisible("tape", true)   -- the shell hides the tape in a menu scene; this test is about the gate on my turn
  mock2.net.requests = {}
  mock2.setScene("match")
  mock2.frames(3, 1)
  mock2.net.requests = {}
  mock2.setTurn({mine = true, team = 1})
  mock2.frames(250, 1)
  check(#mock2.net.requests > 0, "on my turn the tape still polls")
  local allLow, onlyTape = true, true
  for _, r in ipairs(mock2.net.requests) do
    if r.priority ~= "low" then allLow = false end
    if not r.query.symbols or r.query.symbols:find("NVDA") then onlyTape = false end
  end
  check(allLow, "at low priority")
  check(onlyTape, "and only what the tape needs (the panel's NVDA is left out)")
  mock2.setTurn({mine = false, team = 2})
  mock2.net.requests = {}
  mock2.frames(70, 1)
  local sawPanel = false
  for _, r in ipairs(mock2.net.requests) do if r.query.symbols and r.query.symbols:find("NVDA") then sawPanel = true end end
  check(sawPanel, "off my turn the panel polls again")
end

---------------------------------------------------------------------------------------------------------- Twelve Data pacing
do
  local wum, mock, ns = boot({equitySource = "twelvedata"})
  local NET, MODEL = ns.NET, ns.MODEL
  mock.net.fixtures = {}
  mock.net.fixture("twelvedata", "^/quote$", function(req)
    local out, single = {}, nil
    for sym in req.query.symbol:gmatch("[^,]+") do
      out[sym] = {symbol = sym, close = "10.5", previous_close = "10", open = "10", high = "11", low = "9",
        volume = "1000", currency = "USD", name = sym, timestamp = mock.epoch}
      single = out[sym]
    end
    if select(2, req.query.symbol:gsub(",", "")) == 0 then return single end
    return out
  end)
  local secs = {}
  for i = 1, 12 do secs[i] = {ticker = "T" .. i, key = "EQUITY", sym = "T" .. i, feed = "quote", exch = "US"} end
  NET.subscribe("w", {kind = "quote", secs = secs})
  NET.setOpen(true)
  local log = {}
  local seen = 0
  for _ = 1, 600 do
    mock.frame(1)
    while seen < #mock.net.requests do
      seen = seen + 1
      local r = mock.net.requests[seen]
      local credits = select(2, r.query.symbol:gsub(",", "")) + 1
      log[#log + 1] = {t = mock.now, credits = credits, first = r.query.symbol:match("^[^,]+")}
      check(r.query.apikey == nil and r.query.api_key == nil, "the plugin never sends a key")
    end
  end
  local maxWindow, total = 0, 0
  for i, e in ipairs(log) do
    local sum = 0
    for j = 1, i do
      if e.t - log[j].t < 60 then sum = sum + log[j].credits end
    end
    maxWindow = math.max(maxWindow, sum)
    total = total + e.credits
  end
  check(maxWindow <= 8, "never more than 8 credits in any minute (max " .. maxWindow .. ")")
  check(total >= 12 * 4, "but it keeps going: " .. total .. " credits in 10 minutes")
  -- 12 symbols: two requests (8 and 4), the first refreshes every 2 minutes
  local firsts = {}
  for _, e in ipairs(log) do if e.credits == 8 then firsts[#firsts + 1] = e.t end end
  check(#firsts >= 4 and firsts[2] - firsts[1] >= 118 and firsts[2] - firsts[1] <= 123,
    "12 symbols refresh every 2 minutes (" .. tostring(firsts[2] and firsts[2] - firsts[1]) .. " s)")
  check(MODEL.quote("T1") and MODEL.quote("T1").last == 10.5 and MODEL.quote("T1").src == "twelvedata", "quotes arrive from Twelve Data")
  check(NET.twelve.cycleSecs(12) == 120 and NET.twelve.cycleSecs(8) == 60, "the status line's cycle time")
  local day = wum.storage.get("net.day")
  check(day and day.n.twelvedata == total, "the day's credits are kept in storage (" .. tostring(day and day.n.twelvedata) .. ")")
end

do -- the daily limit
  local wum, mock, ns = boot({equitySource = "twelvedata"})
  local NET = ns.NET
  mock.storageData["net.day"] = {day = os.date("!%Y-%m-%d", mock.epoch), n = {twelvedata = 800}}
  local secs = {}
  for i = 1, 8 do secs[i] = {ticker = "T" .. i, key = "EQUITY", sym = "T" .. i, feed = "quote", exch = "US"} end
  NET.subscribe("w", {kind = "quote", secs = secs})
  NET.setOpen(true)
  mock.frames(200, 1)
  check(count(mock, "twelvedata") == 0, "800 credits a day: the limit is reached, nothing more is requested")
  local state, text = NET.priceState(secs[1], mock.epoch + 200)
  check(state == "cooling" and text == "daily request limit reached", "the cell says so: " .. tostring(text))
end

do -- Twelve Data: what it does not carry, and its answers
  local wum, mock, ns = boot({equitySource = "twelvedata"})
  local NET, MODEL = ns.NET, ns.MODEL
  local state, text = NET.priceState(secOf(ns, "SPX"), mock.epoch)
  check(state == "nodata" and text:find("Twelve Data"), "an index is n/a on Twelve Data")
  check(NET.twelve.symbolOf(secOf(ns, "NVDA")) == "NVDA" and NET.twelve.symbolOf(secOf(ns, "EURUSD")) == "EUR/USD"
    and NET.twelve.symbolOf(secOf(ns, "SPX")) == nil and NET.twelve.symbolOf(secOf(ns, "CL1")) == nil, "symbol mapping")
  check(NET.twelve.symbolOf(secOf(ns, "VOD LN Equity")) == nil, "foreign exchanges are not carried")
  NET.subscribe("w", {kind = "quote", secs = {secOf(ns, "NVDA"), secOf(ns, "AMD"), {ticker = "ZZZZ", key = "EQUITY", sym = "ZZZZ", feed = "quote", exch = "US"}}})
  NET.setOpen(true)
  mock.frames(4, 1)
  check(MODEL.quote("NVDA").last == 149.3 and MODEL.quote("NVDA").hi52 == 190 and MODEL.quote("AMD").chgPct == 1.68,
    "multi-symbol quote answer: strings become numbers, the 52-week range arrives")
  check(NET.noData.ZZZZ == true, "an unknown symbol is marked without failing the source")
  check(NET.sourceStatus("twelvedata", mock.epoch + 4).state == "ok", "and the source is fine")
  -- a rate-limit answer inside a 200
  local wum2, mock2, ns2 = boot({equitySource = "twelvedata"})
  mock2.net.fixtures = {}
  mock2.net.fixture("twelvedata", "^/quote$", {code = 429, message = "run out of API credits", status = "error"})
  ns2.NET.subscribe("w", {kind = "quote", secs = {secOf(ns2, "NVDA")}})
  ns2.NET.setOpen(true)
  mock2.frames(4, 1)
  local st = ns2.NET.sourceStatus("twelvedata", mock2.epoch + 4)
  check(st.state == "cooling" and st.lastError == "rate", "a 429 in the body backs the source off")
end

---------------------------------------------------------------------------------------------------------- provider switch
do
  local wum, mock, ns = boot({equitySource = "none"})
  local NET, MODEL = ns.NET, ns.MODEL
  local nvda, btc = secOf(ns, "NVDA"), secOf(ns, "BTC")
  NET.subscribe("w", {kind = "quote", secs = {nvda, secOf(ns, "SPX"), btc}})
  NET.setOpen(true)
  mock.frames(6, 1)
  check(count(mock, "yahoo-chart") == 0 and count(mock, "twelvedata") == 0, "provider none: no equity request")
  local state, text = NET.priceState(nvda, mock.epoch + 6)
  check(state == "setup" and text == "set up a price source (SRC <GO>)", "the equity cell asks for a price source")
  state = NET.priceState(secOf(ns, "SPX"), mock.epoch + 6)
  check(state == "setup", "so does an index")
  check(MODEL.quote("BTC-USD") and MODEL.quote("BTC-USD").last == 60699.34, "crypto still updates")
  check(NET.priceState(btc, mock.epoch + 6) == "ok", "the crypto cell is ok")
end

do
  local wum, mock, ns = boot()
  local NET, MODEL = ns.NET, ns.MODEL
  mock.net.sourceState["yahoo-chart"] = "not-allowed"
  local nvda, btc = secOf(ns, "NVDA"), secOf(ns, "BTC")
  NET.subscribe("w", {kind = "quote", secs = {nvda, btc}})
  NET.setOpen(true)
  mock.frames(6, 1)
  check(count(mock, "yahoo-chart") == 0, "Yahoo not allowed: no request to it")
  local state, text = NET.priceState(nvda, mock.epoch + 6)
  check(state == "setup" and text == "set up a price source (SRC <GO>)", "the equity cells read 'set up a price source'")
  check(MODEL.quote("BTC-USD") and MODEL.quote("BTC-USD").last, "crypto still updates")
  -- the player allows it: the event makes the scheduler look again
  mock.net.sourceState["yahoo-chart"] = nil
  mock.emit("melange.net", {type = "source", id = "yahoo-chart", state = "allowed"})
  mock.frames(3, 1)
  check(count(mock, "yahoo-chart") == 1 and MODEL.quote("NVDA") ~= nil, "allowed again: quotes arrive")
end

do -- no consent at all
  local wum, mock, ns = boot()
  mock.net.setAvailable(false, "consent")
  ns.NET.subscribe("w", {kind = "quote", secs = {secOf(ns, "NVDA"), secOf(ns, "BTC")}})
  ns.NET.setOpen(true)
  mock.frames(10, 1)
  check(#mock.net.requests == 0, "without consent nothing is requested")
  check(ns.NET.priceState(secOf(ns, "BTC"), mock.epoch + 10) == "setup", "cells say setup")
  mock.net.setAvailable(true)
  mock.emit("melange.net", {type = "consent", state = "allowed"})
  mock.frames(4, 1)
  check(#mock.net.requests > 0, "after the player allows it, polling starts")
end

---------------------------------------------------------------------------------------------------------- crypto
do
  local wum, mock, ns = boot()
  local NET, MODEL, U = ns.NET, ns.MODEL, ns.U
  local btc = secOf(ns, "BTC")
  check(btc.sym == "BTC-USD" and btc.cb == "BTC-USD" and btc.feed == "coinbase", "BTC is a Coinbase security")
  NET.subscribe("c", {kind = "quote", secs = {btc}})
  NET.setOpen(true)
  mock.frames(4, 1)
  check(count(mock, "coinbase", "/ticker$") == 1 and count(mock, "coinbase", "/stats$") == 1, "one ticker and one stats request")
  local q = MODEL.quote("BTC-USD")
  check(q.last == 60699.34 and q.prev == 59000.27 and q.src == "coinbase", "last from the ticker, 24 h open from stats")
  check(q.chgPct and math.abs(q.chgPct - 2.8797) < 0.001 and q.high == 61524.42, "change and the 24 h range")
  check(q.time == U.parseDate("2026-11-26") + 9 * 3600 + 30 * 60 + 20, "the ticker's time is parsed")
  mock.frames(200, 1)
  local tickers = count(mock, "coinbase", "/ticker$")
  check(tickers >= 3 and tickers <= 5, "ticker every refresh, 60 s by default (" .. tickers .. " in 204 s)")
  check(count(mock, "coinbase", "/stats$") <= 2, "stats every 5 min")
  check(count(mock, "kraken") == 0, "no Kraken while Coinbase works")
end

do -- two or more coins: one Kraken batch per refresh instead of a Coinbase ticker per coin
  local wum, mock, ns = boot()
  local NET, MODEL = ns.NET, ns.MODEL
  NET.subscribe("c", {kind = "quote", secs = {secOf(ns, "BTC"), secOf(ns, "ETH")}})
  NET.setOpen(true)
  mock.frames(4, 1)
  check(count(mock, "kraken", "Ticker$") == 1 and count(mock, "coinbase") == 0, "two coins: one Kraken request, no Coinbase")
  local req
  for _, r in ipairs(mock.net.requests) do if r.source == "kraken" then req = r end end
  check(req and req.query.pair == "ETHUSD,XBTUSD", "both pairs in one call (" .. tostring(req and req.query.pair) .. ")")
  local q = MODEL.quote("BTC-USD")
  check(q and q.src == "kraken" and q.last == 60694.1, "BTC is priced from the batch")
  mock.frames(240, 1)
  local n = count(mock, "kraken", "Ticker$")
  check(n >= 4 and n <= 6, "one batch per 60 s refresh (" .. n .. " in 244 s)")
  -- a refused batch (an unknown pair fails the whole call) hands the coins back to Coinbase
  local wum2, mock2, ns2 = boot()
  table.insert(mock2.net.fixtures, 1, {source = "kraken", pattern = "Ticker$",
    data = function() return {error = {"EQuery:Unknown asset pair"}, result = {}} end})
  ns2.NET.subscribe("c", {kind = "quote", secs = {secOf(ns2, "BTC"), secOf(ns2, "ETH")}})
  ns2.NET.setOpen(true)
  mock2.frames(4, 1)
  check(ns2.NET.kraken.batchRefused == true, "the refused batch is noted")
  mock2.frames(70, 1)
  check(count(mock2, "coinbase", "/ticker$") >= 2, "Coinbase prices each coin after a refused batch")
  check(ns2.MODEL.quote("BTC-USD") and ns2.MODEL.quote("BTC-USD").src == "coinbase", "BTC from Coinbase")
end

do -- an unknown product is not the source failing
  local wum, mock, ns = boot()
  failing(mock, "coinbase", "/ticker$", {ok = false, error = "status", status = 404})
  ns.NET.subscribe("c", {kind = "quote", secs = {secOf(ns, "BTC")}})
  ns.NET.setOpen(true)
  mock.frames(4, 1)
  check(ns.NET.noData["BTC-USD"] == true, "404 marks the pair as having no data")
  check(ns.NET.sourceStatus("coinbase", mock.epoch + 4).state == "ok", "and does not cool Coinbase down")
end

do -- Kraken: when Coinbase is not allowed, and when it is cooling down
  local wum, mock, ns = boot()
  local NET, MODEL = ns.NET, ns.MODEL
  mock.net.sourceState.coinbase = "not-allowed"
  NET.subscribe("c", {kind = "quote", secs = {secOf(ns, "BTC")}})
  NET.setOpen(true)
  mock.frames(4, 1)
  check(count(mock, "coinbase") == 0 and count(mock, "kraken") == 1, "Coinbase not allowed: one Kraken request")
  check(mock.net.requests[1].query.pair == "XBTUSD", "the pair is Kraken's XBTUSD")
  local q = MODEL.quote("BTC-USD")
  check(q and q.src == "kraken" and q.last == 60694.1 and q.prev == 60368.6, "the quote comes from Kraken")
  check(NET.priceState(secOf(ns, "BTC"), mock.epoch + 4) == "ok", "the cell is ok")

  local wum2, mock2, ns2 = boot()
  failing(mock2, "coinbase", "^/products/", {ok = false, error = "network"})
  ns2.NET.subscribe("c", {kind = "quote", secs = {secOf(ns2, "BTC")}})
  ns2.NET.setOpen(true)
  mock2.frames(6, 1)
  check(count(mock2, "kraken") >= 1, "Coinbase failing: Kraken takes over")
  check(ns2.MODEL.quote("BTC-USD") and ns2.MODEL.quote("BTC-USD").src == "kraken", "and the quote shows it")
  check(NET.krakenKnown == nil, "no stray globals")
end

---------------------------------------------------------------------------------------------------------- series, meta, screener
do
  local wum, mock, ns = boot()
  local NET, MODEL, U = ns.NET, ns.MODEL, ns.U
  local ant, nvda = secOf(ns, "ANT"), secOf(ns, "NVDA")
  NET.subscribe("gp", {kind = "series", sec = ant, range = "1M"})
  NET.subscribe("gp2", {kind = "series", sec = nvda, range = "1D"})
  NET.setOpen(true)
  mock.frames(4, 1)
  local s = MODEL.series(NET.seriesKeyOf(ant, "1M"))
  check(s and s.n == 5 and U.nyFormat(s.t[1], "%Y-%m-%d") == "2026-11-19", "the ANT series starts 2026-11-19")
  local r
  for _, x in ipairs(mock.net.requests) do if x.path == "/v8/finance/chart/ANT" then r = x end end
  check(r and r.query.range == "1mo" and r.query.interval == "1d", "ANT 1M asks Yahoo for range 1mo, interval 1d")
  local sn = MODEL.series(NET.seriesKeyOf(nvda, "1D"))
  check(sn and sn.n == 11, "the NVDA series has its null bars dropped (n=" .. tostring(sn and sn.n) .. ")")
  check(MODEL.quote("NVDA") and MODEL.quote("NVDA").cur == "USD", "a chart answer also fills the quote")
  -- hidden: no more
  NET.setVisible("gp", false)
  local n = #mock.net.requests
  mock.frames(1000, 1)
  local anyAnt = false
  for i = n + 1, #mock.net.requests do if mock.net.requests[i].path:find("ANT") then anyAnt = true end end
  check(not anyAnt, "a hidden chart does not refresh")

  -- the unknown symbol (Yahoo error answer)
  local wum2, mock2, ns2 = boot()
  mock2.net.fixture("yahoo-chart", "^/v8/finance/chart/NOPE$", {chart = {result = wum2.json.null, error = {code = "Not Found", description = "No data found, symbol may be delisted"}}})
  ns2.NET.subscribe("gp", {kind = "series", sec = {ticker = "NOPE", key = "EQUITY", sym = "NOPE", feed = "quote", exch = "US"}, range = "1Y"})
  ns2.NET.setOpen(true)
  mock2.frames(4, 1)
  check(ns2.NET.noData.NOPE == true and ns2.MODEL.series("NOPE|1Y|1d") == nil, "an error answer gives no series")
end

do -- Twelve Data series
  local wum, mock, ns = boot({equitySource = "twelvedata"})
  local NET, MODEL = ns.NET, ns.MODEL
  local nvda = secOf(ns, "NVDA")
  NET.subscribe("gp", {kind = "series", sec = nvda, range = "1M"})
  NET.setOpen(true)
  mock.frames(4, 1)
  local r = mock.net.requests[1]
  check(r and r.path == "/time_series" and r.query.interval == "1day" and r.query.timezone == "UTC", "a time_series request")
  local s = MODEL.series("NVDA|1M|1d")
  check(s and s.n == 3 and s.src == "twelvedata" and s.c[3] == 149.3, "the series is in the model under the Yahoo-form key")
end

do -- crypto candles, and the fallback
  local wum, mock, ns = boot()
  local NET, MODEL = ns.NET, ns.MODEL
  local btc = secOf(ns, "BTC")
  NET.subscribe("gp", {kind = "series", sec = btc, range = "1D"})
  NET.setOpen(true)
  mock.frames(4, 1)
  local r = mock.net.requests[1]
  check(r and r.path == "/products/BTC-USD/candles" and r.query.granularity == 300, "Coinbase candles at 5 minutes")
  check(r.query.start:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$") and r.query["end"]:match("Z$"), "ISO start and end")
  local s = MODEL.series("BTC-USD|1D|5m")
  check(s and s.n == 24 and s.t[1] < s.t[24] and s.gran == 300, "24 candles, put in ascending order")
  check(s.l[1] <= s.o[1] and s.h[1] >= s.c[1], "candle columns are in the right order")

  local wum2, mock2, ns2 = boot()
  mock2.net.sourceState.coinbase = "not-allowed"
  ns2.NET.subscribe("gp", {kind = "series", sec = secOf(ns2, "BTC"), range = "1D"})
  ns2.NET.setOpen(true)
  mock2.frames(4, 1)
  local r2 = mock2.net.requests[1]
  check(r2 and r2.source == "kraken" and r2.path == "/0/public/OHLC" and r2.query.interval == 5 and r2.query.pair == "XBTUSD",
    "Kraken OHLC when Coinbase is out")
  local s2 = ns2.MODEL.series("BTC-USD|1D|5m")
  check(s2 and s2.n == 24 and s2.src == "kraken", "its rows land in the same series key")
end

do -- screener and meta
  local wum, mock, ns = boot()
  local NET, MODEL = ns.NET, ns.MODEL
  NET.subscribe("most", {kind = "screener", id = "most_actives", count = 5})
  NET.subscribe("des", {kind = "meta", sec = secOf(ns, "NVDA")})
  NET.setOpen(true)
  mock.frames(4, 1)
  local scr = MODEL.screens.most_actives
  check(scr and #scr.rows == 5 and scr.rows[1].sym and scr.rows[1].vol, "screener rows")
  check(MODEL.quote(scr.rows[1].sym) ~= nil, "and their quotes")
  check(mock.net.requests[1].query.scrIds == "most_actives" or mock.net.requests[2].query.scrIds == "most_actives", "scrIds sent")
  local q = MODEL.quote("NVDA")
  check(q and q.hi52 and q.lo52 and q.name == "NVIDIA Corporation", "meta fills the 52-week range and the name")
end

---------------------------------------------------------------------------------------------------------- the debug hook
do
  local wum, mock, ns, env = boot()
  local text = env.CHOAM.debugQuotes()
  check(type(text) == "string", "debugQuotes returns text")
  mock.frames(10, 1)
  text = env.CHOAM.debugQuotes()
  for _, name in ipairs{"NVDA ok", "ANT ok", "SPX ok", "BTC ok"} do
    check(text:find(name, 1, true), "debugQuotes shows '" .. name .. "' in: " .. text)
  end
  env.CHOAM.debugQuotes(false)
  local n = #mock.net.requests
  mock.frames(200, 1)
  check(#mock.net.requests == n, "debugQuotes(false) stops polling")
end

---------------------------------------------------------------------------------------------------------- guard rails
do
  local wum, mock, ns = boot()
  local NET = ns.NET
  check(not pcall(NET.subscribe, 1, {}), "subscribe needs an owner and a kind")
  NET.subscribe("a", {kind = "quote", secs = {}})
  check(NET.unsubscribe("a") == true and NET.unsubscribe("a") == false, "unsubscribe")
  -- a planner that raises does not stop the others
  NET.addPlanner(function() error("boom") end)
  NET.subscribe("w", {kind = "quote", secs = {secOf(ns, "NVDA")}})
  NET.setOpen(true)
  mock.frames(4, 1)
  check(ns.MODEL.quote("NVDA") ~= nil, "a failing planner is skipped")
  check(#mock.logsOf("error") >= 1, "and logged")
  -- a job whose handler raises is a failure, not a crash
  local w3, m3, n3 = boot()
  n3.NET.addPlanner(function()
    return {{id = "bad", source = "coinbase", every = 30, path = "/products/BTC-USD/ticker", query = {}, onData = function() error("bad data") end}}
  end)
  m3.frames(4, 1)
  check(n3.NET.sourceStatus("coinbase", m3.epoch + 4).state == "cooling", "a handler that raises counts as a failure")
end

T.finish("test_net")
