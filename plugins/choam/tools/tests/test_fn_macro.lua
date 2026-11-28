-- The macro functions (src/88_fn_macro.lua): market hours at fixed UTC times, the ECO window and values (no actual value
-- without FRED data), the bundled schedule, the FXC / GC / MMKT / CRYPTO / IMAP / WEI / CMDTY / FX views on fixtures
-- (nothing in the placeholder state, no faults), the attributions, and the per-frame cost.
local T = require("t")
local check = T.check

local function at(ns, y, m, d, hh, mm)
  return ns.U.daysFromCivil(y, m, d) * 86400 + hh * 3600 + (mm or 0) * 60
end

local function texts(mock)
  local out = {}
  for _, c in ipairs(mock.drawOf("hudText")) do out[#out + 1] = tostring(c.args[3]) end
  return table.concat(out, "\n")
end

local function boot(extra)
  local cfg = {showChip = false, debug = true}
  for k, v in pairs(extra or {}) do cfg[k] = v end
  local wum, mock, ns, env = T.boot{config = cfg}
  T.loadMacro(mock)
  mock.net.loadFixtures("tools/tests/fixtures/eq")
  return wum, mock, ns, env
end

---------------------------------------------------------------- market hours at fixed UTC times
do
  local wum, mock, ns = boot()
  local M = ns.FN.macro
  local function st(sym, y, m, d, hh, mm) return (M.marketState(sym, at(ns, y, m, d, hh, mm))) end
  local function clock(sym, y, m, d, hh, mm) return select(2, M.marketState(sym, at(ns, y, m, d, hh, mm))) end

  -- Wednesday 25 Nov 2026, 15:00 UTC
  check(st("^GSPC", 2026, 11, 25, 15) == "open" and clock("^GSPC", 2026, 11, 25, 15) == "10:00 EST", "NYSE open at 10:00 New York")
  check(st("^FTSE", 2026, 11, 25, 15) == "open", "London open at 15:00 GMT")
  check(st("^GDAXI", 2026, 11, 25, 15) == "open", "Xetra open at 16:00 CET")
  check(st("^BVSP", 2026, 11, 25, 15) == "open", "B3 open at 12:00 Sao Paulo")
  check(st("^N225", 2026, 11, 25, 15) == "closed", "Tokyo closed at 00:00 the next day")
  check(st("^AXJO", 2026, 11, 25, 15) == "closed", "Sydney closed at 02:00")
  check(st("^MXX", 2026, 11, 25, 15) == "open", "Mexico open at 09:00")
  -- Asia: Tokyo and Hong Kong lunch breaks
  check(st("^N225", 2026, 11, 25, 3) == "lunch" and st("^N225", 2026, 11, 25, 3, 30) == "open", "Tokyo lunch 11:30 to 12:30 JST")
  check(st("^HSI", 2026, 11, 25, 3) == "open" and st("^HSI", 2026, 11, 25, 4, 30) == "lunch", "Hong Kong lunch 12:00 to 13:00")
  check(st("000001.SS", 2026, 11, 25, 3, 30) == "lunch" and st("000001.SS", 2026, 11, 25, 5) == "open", "Shanghai lunch")
  check(st("^BSESN", 2026, 11, 25, 4) == "open" and clock("^BSESN", 2026, 11, 25, 4) == "09:30 IST", "Mumbai at 09:30 IST")
  -- the edges are half open: [open, close)
  check(st("^GDAXI", 2026, 11, 25, 7, 59) == "closed" and st("^GDAXI", 2026, 11, 25, 8) == "open", "Xetra opens 09:00 CET")
  check(st("^GDAXI", 2026, 11, 25, 16, 29) == "open" and st("^GDAXI", 2026, 11, 25, 16, 30) == "closed", "Xetra closes 17:30 CET")
  -- weekend
  for _, sym in ipairs{"^GSPC", "^FTSE", "^N225", "^AXJO", "^BVSP"} do
    check(st(sym, 2026, 11, 28, 15) == "closed" and st(sym, 2026, 11, 29, 4) == "closed", sym .. " closed at the weekend")
  end
  -- NYSE holiday (Thanksgiving) uses the calendar
  check(st("^GSPC", 2026, 11, 26, 15) == "closed", "NYSE closed on Thanksgiving")
  -- summer and winter time
  check(st("^FTSE", 2026, 7, 15, 7, 30) == "open" and clock("^FTSE", 2026, 7, 15, 7, 30) == "08:30 BST", "London opens 08:00 BST")
  check(st("^FTSE", 2026, 1, 15, 7, 30) == "closed", "London at 07:30 GMT is closed")
  check(st("^GDAXI", 2026, 7, 15, 6, 59) == "closed" and st("^GDAXI", 2026, 7, 15, 7) == "open", "Xetra opens 07:00 UTC in summer")
  check(st("^AXJO", 2026, 7, 15, 0, 30) == "open" and clock("^AXJO", 2026, 7, 15, 0, 30) == "10:30 AEST", "Sydney in July is AEST")
  check(clock("^AXJO", 2026, 12, 15, 0, 30) == "11:30 AEDT" and st("^AXJO", 2026, 12, 14, 23, 30) == "open", "Sydney in December is AEDT")
  -- EU changeover days (2026: 29 March and 25 October)
  check(clock("^GDAXI", 2026, 3, 29, 0, 59) == "01:59 CET" and clock("^GDAXI", 2026, 3, 29, 1) == "03:00 CEST", "EU summer time starts 01:00 UTC")
  check(clock("^GDAXI", 2026, 10, 25, 0, 59) == "02:59 CEST" and clock("^GDAXI", 2026, 10, 25, 1) == "02:00 CET", "EU summer time ends 01:00 UTC")
  check(M.marketState("NOPE", 0) == nil, "an unknown symbol has no hours")

  -- every WEI index has hours, and there are at least 20
  local items = M.weiItems()
  check(#items >= 20, "at least 20 indices (" .. #items .. ")")
  local missing = 0
  for _, it in ipairs(items) do
    if not M.MARKETS[it.sym] then missing = missing + 1 end
  end
  check(missing == 0, "every index has trading hours")
  local regions = {}
  for _, it in ipairs(items) do regions[it.region] = (regions[it.region] or 0) + 1 end
  check(regions.Americas and regions.EMEA and regions["Asia-Pacific"], "three regions")
end

---------------------------------------------------------------- the bundled ECO schedule
do
  local wum, mock, ns = boot()
  local M, DATA = ns.FN.macro, ns.DATA
  local rows = DATA.eco.rows
  check(#rows > 100, "the schedule has rows (" .. #rows .. ")")
  local noSrc, hasValue, badSt = 0, 0, 0
  for _, r in ipairs(rows) do
    if type(r.src) ~= "string" or not r.src:find("^https://") then noSrc = noSrc + 1 end
    if r.actual or r.value or r.previous or r.act or r.prev or r.forecast then hasValue = hasValue + 1 end
    if r.st ~= "official" and r.st ~= "est" then badSt = badSt + 1 end
  end
  check(noSrc == 0, "every row carries a source URL")
  check(hasValue == 0, "no row carries an actual or previous value")
  check(badSt == 0, "every row says whether its date is official or estimated")
  local kinds = {}
  for _, r in ipairs(rows) do kinds[r.ev] = true end
  for _, ev in ipairs{"FOMC rate decision", "ECB rate decision", "BoE rate decision", "Nonfarm payrolls", "Unemployment rate",
    "CPI, year on year", "PPI", "Retail sales, month on month", "PCE price index, year on year", "GDP, advance, annualised"} do
    check(kinds[ev], "the schedule has " .. ev)
  end
  -- official dates (the Fed publishes them): 2026 and 2027
  local fomc = {}
  for _, r in ipairs(rows) do
    if r.ev == "FOMC rate decision" then fomc[r.d] = r end
  end
  check(fomc["2026-12-09"] and fomc["2026-12-09"].st == "official" and fomc["2027-12-08"], "FOMC 9 Dec 2026 and 8 Dec 2027")

  -- the window: this week and next, Monday to Sunday New York
  local now = at(ns, 2026, 11, 26, 15)                       -- Thursday 26 Nov 2026 10:00 EST
  local list, from, to = M.ecoWindow(rows, now, 2)
  local days = {}
  for _, e in ipairs(list) do days[#days + 1] = e.row.d .. " " .. e.row.ev end
  local function has(d, ev)
    for _, e in ipairs(list) do
      if e.row.d == d and (not ev or e.row.ev == ev) then return true end
    end
    return false
  end
  check(has("2026-11-27", "PCE price index, year on year"), "next day's PCE is in the window")
  check(has("2026-12-04", "Nonfarm payrolls") and has("2026-12-04", "Unemployment rate"), "payrolls next week are in the window")
  check(not has("2026-11-10") and not has("2026-12-09"), "the week before and two weeks on are not (" .. table.concat(days, "; ") .. ")")
  local sorted = true
  for i = 2, #list do sorted = sorted and list[i - 1].utc <= list[i].utc end
  check(sorted, "the window is in time order")
  check(from == at(ns, 2026, 11, 23, 5) and to == at(ns, 2026, 12, 7, 5), "Monday 23 Nov 00:00 EST to Monday 7 Dec")
  -- a Sunday still belongs to the week that ends on it
  local list2 = M.ecoWindow(rows, at(ns, 2026, 12, 6, 12), 2)
  local okSun = false
  for _, e in ipairs(list2) do
    if e.row.d == "2026-12-04" then okSun = true end
  end
  check(okSun, "on Sunday 6 Dec the week of the 4th is still in the window")
  -- ECB 14:15 Frankfurt is 08:15 New York in winter
  local ecbRow
  for _, r in ipairs(rows) do
    if r.ev == "ECB rate decision" and r.d == "2026-12-17" then ecbRow = r end
  end
  check(ecbRow and M.rowUtc(ecbRow) == at(ns, 2026, 12, 17, 13, 15), "ECB 14:15 CET is 13:15 UTC")
  local fomcRow = fomc["2026-12-09"]
  check(M.rowUtc(fomcRow) == at(ns, 2026, 12, 9, 19), "FOMC 14:00 EST is 19:00 UTC")
end

---------------------------------------------------------------- ECO values come only from FRED data
do
  local wum, mock, ns = boot()
  local M, DATA = ns.FN.macro, ns.DATA
  local function row(ev, d)
    for _, r in ipairs(DATA.eco.rows) do
      if r.ev == ev and r.d == d then return r end
    end
  end
  local nfp = row("Nonfarm payrolls", "2026-12-04")
  local after = at(ns, 2026, 12, 4, 14)
  check(M.ecoValues(nfp, nil, after) == nil, "no data: no actual")
  check(M.ecoValues(nfp, {}, after) == nil, "FRED has not answered for the series: no actual")
  check(M.ecoValues(row("FOMC rate decision", "2026-12-09"), {FEDFUNDS = {date = "2026-11-01", value = 4}}, after) == nil,
    "a row with no FRED series never gets a value")
  local eco = {PAYEMS = {id = "PAYEMS", date = "2026-11-01", value = 159100, prev = 158900, prev2 = 158800}}
  local v = M.ecoValues(nfp, eco, after)
  check(v and v.actual == 200 and v.previous == 100, "payrolls: the change of the month and of the one before")
  check(M.ecoValues(nfp, eco, at(ns, 2026, 12, 4, 12)) == nil, "before the release time: no actual")
  local old = row("Nonfarm payrolls", "2026-11-06")
  check(M.ecoValues(old, eco, after) == nil, "an older release gets nothing (never a value from another month)")
  -- FRED has the month before: the row shows only the previous value
  local eco2 = {PAYEMS = {id = "PAYEMS", date = "2026-10-01", value = 158900, prev = 158800, prev2 = 158500}}
  local v2 = M.ecoValues(nfp, eco2, at(ns, 2026, 12, 3, 12))
  check(v2 and v2.actual == nil and v2.previous == 100, "next release: previous only")
  local v3 = M.ecoValues(nfp, eco2, after)
  check(v3 and v3.actual == nil, "released but FRED has not caught up: no actual")
  -- the other kinds of change
  local cpi = row("CPI, year on year", "2026-12-10")
  local v4 = M.ecoValues(cpi, {CPIAUCSL = {date = "2026-11-01", value = 330, prev = 329, yoy = 3.2, prevYoy = 3.1}}, at(ns, 2026, 12, 10, 14))
  check(v4 and v4.actual == 3.2 and v4.previous == 3.1, "CPI year on year and its previous")
  local un = row("Unemployment rate", "2026-12-04")
  local v5 = M.ecoValues(un, {UNRATE = {date = "2026-11-01", value = 4.3, prev = 4.2, prev2 = 4.2}}, after)
  check(v5 and v5.actual == 4.3 and v5.previous == 4.2, "unemployment: level")
  local gdp
  for _, r in ipairs(DATA.eco.rows) do
    if r.fmt == "qoq" and r.d >= "2027-01" then gdp = gdp or r end
  end
  local v6 = M.ecoValues(gdp, {GDPC1 = {date = gdp.pm .. "-01", value = 101, prev = 100, prev2 = 99}}, M.rowUtc(gdp) + 3600)
  check(v6 and math.abs(v6.actual - ((1.01) ^ 4 - 1) * 100) < 1e-9, "GDP: annualised quarter on quarter")
  local rs = row("Retail sales, month on month", "2026-12-15") or row("Retail sales, month on month", "2026-12-16")
  local v7 = rs and M.ecoValues(rs, {RSAFS = {date = "2026-11-01", value = 102, prev = 100, prev2 = 100}}, M.rowUtc(rs) + 3600)
  check(v7 and math.abs(v7.actual - 2) < 1e-9 and v7.previous == 0, "retail sales: month on month")
  check(M.ecoFormat("chg", 200) == "+200K" and M.ecoFormat("yoy", 3.24) == "3.2%" and M.ecoFormat("level", nil) == "-", "formats")

  -- FRED release dates replace estimated dates only
  local before = {nfp, row("FOMC rate decision", "2026-12-09")}
  local after2 = M.applyDates(before, {NFP = {"2026-12-05"}})
  check(after2[1].d == "2026-12-05" and after2[1].st == "fred" and nfp.d == "2026-12-04", "a FRED date replaces an estimate (copy)")
  check(after2[2] == before[2], "official rows are not touched")
  check(M.applyDates({nfp}, {NFP = {"2027-03-05"}})[1].d == "2026-12-04", "a date far from the estimate is not taken")
end

---------------------------------------------------------------- CoinGecko parser
do
  local wum, mock, ns = boot()
  local M = ns.FN.macro
  local p = M.parseCoinGecko({
    {id = "bitcoin", symbol = "btc", name = "Bitcoin", current_price = 90000, market_cap = 1.8e12, total_volume = 4.2e10,
      price_change_percentage_24h = 1.5, price_change_percentage_7d_in_currency = -2.5,
      sparkline_in_7d = {price = {1, 2, 3}}},
    {id = "x", symbol = "eth", current_price = ns.wum_null},
  })
  check(p and p.BTC and p.BTC.mcap == 1.8e12 and p.BTC.chg24 == 1.5 and p.BTC.chg7d == -2.5 and #p.BTC.spark == 3, "CoinGecko row parsed")
  check(p.ETH and p.ETH.price == nil, "a missing number is nil, not zero")
  check(M.parseCoinGecko({}) == nil and M.parseCoinGecko("x") == nil, "nothing parsed gives nil")
end

---------------------------------------------------------------- IMAP items
do
  local wum, mock, ns = boot()
  local M, DATA = ns.FN.macro, ns.DATA
  local stocks = {
    {sec = {sym = "AAPL"}, ticker = "AAPL", name = "Apple", sector = "Information Technology", mcap = 4e12},
    {sec = {sym = "MSFT"}, ticker = "MSFT", name = "Microsoft", sector = "Information Technology", mcap = 3.8e12},
    {sec = {sym = "XOM"}, ticker = "XOM", name = "Exxon", sector = "Energy", mcap = 4.8e11},
  }
  local items = M.imapItems(stocks, function(sec) if sec.sym == "AAPL" then return {chgPct = 1.2} end end)
  check(#items == 2 and items[1].label == "Information Technology" and #items[1].children == 2, "sectors, largest first")
  check(items[1].children[1].label == "AAPL" and items[1].children[1].chg == 1.2 and items[1].children[2].chg == nil,
    "a stock with no quote has no change")
  local n = 0
  for _, r in ipairs(DATA.universe) do
    if r.k == "EQUITY" and not r.etf and r.t ~= "ANT" then
      n = n + 1
      check(DATA.mcap.b[r.t], r.t .. " has a size")
    end
  end
  check(n >= 100, "about 100 sized names (" .. n .. ")")
  local heat = M.sectorHeat(function(sec) return {chgPct = sec.sym == "SPY" and 0.5 or 1.5} end, {sym = "SPY"})
  check(#heat.rows == 11 and heat.v[1][1] == 1.5 and heat.v[1][2] == 1, "sector heat: day change and the change against SPY")
end

---------------------------------------------------------------- the views on fixtures
local function run(cmd, frames, extra)
  local wum, mock, ns, env = boot(extra)
  mock.net.fixture("coingecko", "^/api/v3/coins/markets$", {
    {id = "bitcoin", symbol = "btc", name = "Bitcoin", current_price = 90000, market_cap = 1.8e12, total_volume = 4.2e10,
      price_change_percentage_24h = 1.5, price_change_percentage_7d_in_currency = -2.5,
      sparkline_in_7d = {price = {88000, 89000, 88500, 90000}}},
    {id = "ethereum", symbol = "eth", name = "Ethereum", current_price = 3000, market_cap = 3.6e11, total_volume = 2e10,
      price_change_percentage_24h = -0.5, price_change_percentage_7d_in_currency = 3.1},
  })
  mock.frame()
  ns.CFG = ns.CFG
  env.CHOAM.split(1)
  local out, why = env.CHOAM.exec(cmd)
  mock.frames(frames or 30, 1)
  return wum, mock, ns, env
end

local PLACEHOLDER = "not in this build yet"

for _, cmd in ipairs{"GC", "CRVF", "FXC", "MMKT", "CRYPTO", "IMAP", "WEI", "WEI EMEA", "CMDTY", "FX", "ECO"} do
  local wum, mock, ns, env = run(cmd)
  local txt = texts(mock)
  check(not txt:find(PLACEHOLDER, 1, true), cmd .. " is not the placeholder")
  check(#mock.logsOf("error") == 0, cmd .. " logs no errors (" .. (mock.logsOf("error")[1] and mock.logsOf("error")[1][2] or "") .. ")")
  check(txt:find("Not investment advice", 1, true), cmd .. " has the footer")
  check(ns.SHELL.panel().fn == (cmd == "CRVF" and "GC" or cmd:match("^%u+")), cmd .. " runs in the panel")
end

-- GC: the 10Y is the Treasury CSV value
do
  local wum, mock, ns, env = run("GC")
  local d = ns.FN.macro.datasets.gc
  check(d and d.data and d.data.us, "the curve dataset arrived")
  check(d.data.us.y[11] == 4.314, "10Y equals the CSV's 10 Yr column (4.314)")
  local txt = texts(mock)
  check(txt:find("US 10Y", 1, true) and txt:find("4.31%", 1, true), "the 10Y strip shows 4.31%")
  check(#d.data.us.snapshots >= 2, "1W and 1M snapshots")
  check(d.data.eu and d.data.eu.y[8] ~= nil, "the euro curve arrived")
  check(txt:find("Euro area AAA", 1, true) and txt:find("US Treasury par", 1, true), "both curves are titled")
  check(#mock.drawOf("hudPolyline") + #mock.drawOf("hudLines") > 0, "the curves draw lines")
  check(env.CHOAM.macro("gc"):find("10Y=4.314", 1, true), "the debug summary agrees")
end

-- FXC: the matrix is Frankfurter's rates
do
  local wum, mock, ns, env = run("FXC")
  local fx = ns.FN.macro.datasets.fxc.data
  check(fx and fx.date == "2026-11-17", "Frankfurter's date")
  check(fx.matrix.EUR.USD == 1.084, "EURUSD is Frankfurter's 1.084")
  check(math.abs(fx.matrix.USD.EUR * fx.matrix.EUR.USD - 1) < 1e-12, "the matrix is consistent both ways")
  local txt = texts(mock)
  check(txt:find("ECB reference, daily", 1, true), "labelled ECB reference, daily")
  check(txt:find("1.0840", 1, true), "EURUSD shows in the matrix")
  check(txt:find("Frankfurter", 1, true) or txt:find("ECB reference rates, daily", 1, true), "the status names the source")
  check(#mock.drawOf("hudRects") > 0, "the heat map draws")
end

-- ECO draws a week of rows; with the fixture's FRED data, an actual shows only for the period FRED has
do
  local wum, mock, ns, env = run("ECO", 30)
  local txt = texts(mock)
  check(txt:find("TIME ET", 1, true) and txt:find("EVENT", 1, true), "ECO header")
  check(txt:find("~", 1, true), "estimated dates carry a ~")
  local d = ns.FN.macro.datasets.eco
  check(d and d.data and d.data.PAYEMS, "FRED data arrived")
end

-- MMKT
do
  local wum, mock, ns, env = run("MMKT")
  local txt = texts(mock)
  check(txt:find("SOFR", 1, true) and txt:find("EFFR", 1, true) and txt:find("OBFR", 1, true), "the three reference rates")
  check(txt:find("Treasury", 1, true), "Treasury averages")
end

-- CRYPTO: BTC from Coinbase, CoinGecko attribution
do
  local wum, mock, ns, env = run("CRYPTO", 40)
  local txt = texts(mock)
  check(txt:find("BTC", 1, true) and txt:find("ETH", 1, true), "coins")
  check(txt:find("Data provided by CoinGecko", 1, true), "the CoinGecko attribution is visible")
  check(txt:find("$1.80T", 1, true) or txt:find("1.80T", 1, true), "market cap from CoinGecko")
  local q = ns.MODEL.quote("BTC-USD")
  -- the fixtures hold only BTC and ETH for Coinbase; the other coins fail there and the scheduler falls back to Kraken
  check(q and q.last and (q.src == "coinbase" or q.src == "kraken"), "BTC has a crypto price (" .. tostring(q and q.src) .. ")")
  -- BTC updates every 30 seconds
  local n0 = q.fetchedAt
  mock.frames(35, 1)
  check(ns.MODEL.quote("BTC-USD").fetchedAt > n0, "BTC refreshed within 35 s")
end

-- setup: with no price source the monitors say so instead of dashes
do
  local wum, mock, ns, env = run("WEI", 20, {equitySource = "none"})
  local txt = texts(mock)
  check(txt:find("set up a price source", 1, true), "no price source: WEI says how to set it up")
  check(not txt:find(PLACEHOLDER, 1, true), "and is not the placeholder")
end

-- WEI with the spark fixture: index rows, state words, sparkline on screen
do
  local wum, mock, ns, env = run("WEI")
  local txt = texts(mock)
  check(txt:find("Americas", 1, true) and txt:find("EMEA", 1, true), "region headers")
  check(txt:find("of ", 1, true) and (txt:find("OPEN", 1, true) or txt:find("SHUT", 1, true)), "open or shut words")
  check(ns.NET.subscription("p1") and #ns.NET.subscription("p1").secs >= 20, "at least 20 indices subscribed")
end

---------------------------------------------------------------- cost
do
  local wum, mock, ns, env = run("IMAP", 40)
  local worst = 0
  for _ = 1, 3 do
    mock.frame()
    worst = math.max(worst, mock.instructionCount)
  end
  check(worst < 200000, "IMAP frame under 200k instructions (" .. worst .. ")")
  print("IMAP frame: " .. worst .. " instructions")
  for _, cmd in ipairs{"WEI", "CRYPTO", "GC", "FXC", "ECO"} do
    local w2, m2, n2, e2 = run(cmd, 40)
    m2.frame()
    local c = m2.instructionCount
    check(c < 150000, cmd .. " frame under 150k instructions (" .. c .. ")")
    print(cmd .. " frame: " .. c .. " instructions")
  end
end

T.finish("test_fn_macro")
