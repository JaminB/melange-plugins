-- MODEL (40_model.lua) and the parsers that feed it, on recorded fixtures.
local T = require("t")
local MW = require("mock_wum")
local wum, mock, ns = T.boot()
local check = T.check
local MODEL, NET, U = ns.MODEL, ns.NET, ns.U

local function load(name)
  local f = assert(io.open("tools/tests/fixtures/eq/" .. name, "rb"))
  local s = f:read("a")
  f:close()
  return MW.jsonDecode(s)
end

-- quotes: merge, derive, flash --------------------------------------------------------------------------------------
local q = MODEL.putQuote("NVDA", {last = 150, prev = 100, name = "NVIDIA"}, "yahoo", 1000)
check(q.last == 150 and q.chg == 50 and q.chgPct == 50, "chg and chgPct are derived from last and prev")
check(q.flash == nil, "the first price does not flash")
local rev1 = q.rev
local clock = 5000
MODEL.clock = function() return clock end
MODEL.putQuote("NVDA", {last = 151, high = 152, low = 149}, "yahoo", 1001)
q = MODEL.quote("NVDA")
check(q.high == 152 and q.name == "NVIDIA" and q.prev == 100, "a later answer merges and keeps the earlier fields")
check(q.chg == 51, "the change follows the new last")
check(q.rev > rev1, "rev goes up with every put")
check(q.flash and q.flash.dir == 1, "a rise starts an up flash")
check(MODEL.flashOf("NVDA") == 1, "flashOf reports it while it runs")
clock = clock + MODEL.FLASH_SECS + 0.1
check(MODEL.flashOf("NVDA") == 0, "the flash ends")
MODEL.putQuote("NVDA", {last = 150.5}, "yahoo", 1002)
check(MODEL.flashOf("NVDA") == -1, "a fall flashes down")
clock = clock + 10
MODEL.putQuote("NVDA", {last = 150.5}, "yahoo", 1003)
check(MODEL.flashOf("NVDA") == 0, "an unchanged price does not flash")
MODEL.putQuote("NVDA", {last = 151.5}, "yahoo", 1004)
mock.configValues.flash = false
mock.frames(2, 1)
check(MODEL.flashOf("NVDA") == 0, "the flash setting turns it off")
mock.configValues.flash = true
mock.frames(2, 1)
MODEL.putQuote("X", {last = "12.5", prev = "10", vol = wum.json.null, name = 5}, "td", 1)
check(MODEL.quote("X").last == 12.5 and MODEL.quote("X").vol == nil and MODEL.quote("X").name == nil,
  "strings that are numbers count; null and wrong types are ignored")
check(MODEL.isOld("NVDA", 1004 + 500) and not MODEL.isOld("NVDA", 1004 + 10) and MODEL.isOld("nope"), "isOld")

-- snapshot and restore ------------------------------------------------------------------------------------------------
local snap = MODEL.snapshot({"NVDA", "nope"})
check(snap.NVDA and snap.NVDA.last == 151.5 and snap.nope == nil, "snapshot keeps what is known")
check(T.plain(snap), "a snapshot is plain data (wum.storage)")
MODEL.reset()
check(MODEL.quote("NVDA") == nil, "reset forgets")
MODEL.restore(snap)
check(MODEL.quote("NVDA").stale == true and MODEL.quote("NVDA").last == 151.5, "restore marks entries stale")
MODEL.putQuote("NVDA", {last = 160}, "yahoo", 2000)
check(MODEL.quote("NVDA").stale == nil, "live data clears stale")
MODEL.restore(snap)
check(MODEL.quote("NVDA").last == 160, "restore never replaces live data")

-- series: NVDA with null bars dropped --------------------------------------------------------------------------------
local raw, quote = NET.yahoo.parseChart(load("yahoo_chart_nvda_nulls.json"), "1d")
check(raw and #raw.t == 14, "the fixture has 14 bars before cleaning")
raw.sym, raw.range, raw.interval = "NVDA", "1D", "5m"
local s = MODEL.putSeries(raw)
check(s.n == 11 and s.dropped == 3, "NVDA: the 3 null bars are dropped (n=" .. s.n .. ")")
for _, k in ipairs{"t", "o", "h", "l", "c", "v"} do check(#s[k] == 11, "parallel array " .. k .. " has 11 entries") end
local ordered = true
for i = 2, s.n do if s.t[i] <= s.t[i - 1] then ordered = false end end
check(ordered, "bars are in ascending time order")
check(T.plain({s.t, s.o, s.h, s.l, s.c, s.v}) and s.c[1] > 0, "no null sentinel is left in the arrays")
check(s.key == "NVDA|1D|5m" and s.gran == 300 and s.tz == "America/New_York" and s.cur == "USD",
  "series fields: key, granularity, tz")
check(type(quote.last) == "number" and quote.cur == "USD", "chart meta gives quote fields")

-- series: ANT starts 2026-11-19 --------------------------------------------------------------------------------------
local ant, aq = NET.yahoo.parseChart(load("yahoo_chart_ant_1mo.json"), "1mo")
ant.sym, ant.range, ant.interval = "ANT", "1M", "1d"
local as = MODEL.putSeries(ant)
check(as.n == 5, "ANT has 5 daily bars")
check(U.nyFormat(as.t[1], "%Y-%m-%d") == "2026-11-19",
  "ANT's series starts 2026-11-19 (got " .. U.nyFormat(as.t[1], "%Y-%m-%d") .. ")")
local first, last = MODEL.span(as)
check(first == as.t[1] and last == as.t[5], "span")
check(aq.name == "Anthropic, PBC" and aq.prev == nil, "ANT meta: name; no previous close for a 1M range (chartPreviousClose is the range start, not yesterday)")

-- series: Twelve Data comes newest first, as strings ------------------------------------------------------------------
local td = NET.twelve.parseSeries(load("twelvedata_series_nvda_1day.json"))
td.sym, td.range, td.interval = "NVDA", "1M", "1d"
local ts = MODEL.putSeries(td)
check(ts.n == 3 and ts.c[1] == 154.20 and ts.c[3] == 149.30, "Twelve Data bars are reversed into ascending order")
check(ts.t[1] == U.parseDate("2026-11-21"), "its date-only times are UTC midnight")
check(NET.twelve.parseTime("2026-11-25 15:55:00") == U.parseDate("2026-11-25") + 15 * 3600 + 55 * 60, "datetime to unix")

-- series: repair rules ------------------------------------------------------------------------------------------------
local fix = MODEL.putSeries({sym = "T", range = "1D", interval = "5m",
  t = {300, 100, 200, 200, 400, wum.json.null}, c = {3, 1, 2, 2.5, wum.json.null, 6},
  o = {wum.json.null, 1, 2, 2, 4, 6}, h = {}, l = {}, v = {}})
check(fix.n == 3 and fix.t[1] == 100 and fix.t[2] == 200 and fix.t[3] == 300,
  "sorted, duplicates merged, null close or time dropped")
check(fix.c[2] == 2.5, "a repeated time keeps the later bar")
check(fix.o[3] == 3 and fix.h[1] == 1 and fix.l[1] == 1 and fix.v[1] == 0, "missing open/high/low take the close, volume 0")

-- the cache keys --------------------------------------------------------------------------------------------------------
local k1 = MODEL.geomKey(as, 400, 200, "1M", "CANDLE")
check(k1 == MODEL.geomKey(as, 400, 200, "1M", "CANDLE"), "the geometry key is stable")
check(k1 ~= MODEL.geomKey(as, 401, 200, "1M", "CANDLE") and k1 ~= MODEL.geomKey(as, 400, 200, "1M", "LINE")
  and k1 ~= MODEL.geomKey(as, 400, 200, "3M", "CANDLE"), "it changes with the rectangle, style and range")
local as2 = MODEL.putSeries(ant)
check(MODEL.geomKey(as2, 400, 200, "1M", "CANDLE") ~= k1 and as2.rev > as.rev, "and when the data arrives (series.rev)")
check(MODEL.series("ANT|1M|1d") == as2, "series are found by key")
check(NET.seriesKeyOf({sym = "ANT"}, "1M") == "ANT|1M|1d" and NET.seriesKeyOf({sym = "NVDA"}, "1D") == "NVDA|1D|5m",
  "NET.seriesKeyOf gives the model key")

-- limits ------------------------------------------------------------------------------------------------------------------
for i = 1, 30 do
  MODEL.putSeries({sym = "S" .. i, range = "1Y", interval = "1d", t = {1, 2}, c = {1, 2}, fetchedAt = 100 + i})
end
local count = 0
for _ in pairs(MODEL.seriesByKey) do count = count + 1 end
check(count <= 24, "at most 24 series are kept (" .. count .. ")")
check(MODEL.series("S30|1Y|1d") ~= nil and MODEL.series("S1|1Y|1d") == nil, "the least recently fetched go first")
local big = {t = {}, c = {}}
for i = 1, 6000 do big.t[i], big.c[i] = i, i end
big.sym, big.range, big.interval = "BIG", "MAX", "1d"
local bs = MODEL.putSeries(big)
check(bs.n == 5000 and bs.t[1] == 1001 and bs.t[5000] == 6000, "a series keeps its newest 5000 bars")

-- sparks and screens -----------------------------------------------------------------------------------------------------
local sp = MODEL.putSpark("Z", {1, wum.json.null, 3})
check(#sp == 2 and MODEL.spark("Z")[2] == 3, "sparks drop nulls")
local scr = MODEL.putScreen("most_actives",
  {{sym = "NVDA", last = 1, chg = 0.5, chgPct = 1, vol = 10}, {name = "no symbol"}}, "yahoo", 5)
check(#scr.rows == 1 and MODEL.screens.most_actives.rows[1].sym == "NVDA", "screens keep rows with a symbol")

T.finish("test_model")
