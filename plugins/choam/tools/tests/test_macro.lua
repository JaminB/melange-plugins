-- NET.macro (src/33_src_macro.lua): Treasury curve, ECB, Frankfurter, NY Fed, Fiscal Data, FRED on fixtures.
local T = require("t")
local wum, mock, ns = T.boot()
local NET, U = ns.NET, ns.U
local MAC, SRC = NET.macro, NET.src
local check = T.check

T.loadMacro(mock)

local function settle(n) mock.frames(n or 12, 1) end
local function near(a, b, eps) return a ~= nil and b ~= nil and math.abs(a - b) <= (eps or 1e-9) end

---------------------------------------------------------------- the shared request helper
do
  local res
  SRC.call("yahoo-chart", {path = "/v8/finance/chart/NOPE"}, function(r) res = r end)
  settle(3)
  check(res and res.ok == false and res.error == "network", "an unmatched fixture reaches the callback as a failure")
  mock.net.sourceState["fred-api"] = "needs-key"
  local got
  SRC.call("fred-api", {path = "/fred/release/dates"}, function(r) got = r end)
  check(got and got.ok == false and got.error == "needs-key" and got.setup == true, "needs-key is answered at once, as setup")
  mock.net.sourceState["fred-api"] = nil
  mock.net.setAvailable(false, "consent")
  got = nil
  SRC.call("treasury-rates", {path = "/x"}, function(r) got = r end)
  check(got and got.error == "consent" and got.setup, "consent is a setup error")
  mock.net.setAvailable(true)
  check(SRC.status("treasury-rates") == "ok", "SRC.status reads wum.net.sources")
end

---------------------------------------------------------------- "busy" (16 in flight per mod) waits and retries in order
do
  local oldDelay = mock.net.delay
  mock.net.delay = 3                      -- answers take three frames, so 20 requests overrun the 16 slots
  local got = {}
  local before = #mock.net.requests
  for i = 1, 20 do
    SRC.call("frankfurter", {path = "/v1/latest", query = {n = tostring(i)}}, function(r) got[i] = r end)
  end
  check(#mock.net.requests - before == 16 and SRC.waiting() == 4, "16 go out, 4 wait (not failed)")
  check(next(got) == nil, "no callback ran with busy")
  SRC.call("frankfurter", {path = "/v1/latest", query = {n = "21"}}, function(r) got[21] = r end)
  check(SRC.waiting() == 5, "a later request queues behind the waiting ones")
  settle(20)
  local all, okAll = 0, true
  for i = 1, 21 do
    if got[i] then all = all + 1 end
    okAll = okAll and got[i] ~= nil and got[i].error ~= "busy"
  end
  check(all == 21 and okAll and SRC.waiting() == 0, "all 21 answered and none with busy")
  local sent = {}
  for i = before + 1, #mock.net.requests do sent[#sent + 1] = tonumber(mock.net.requests[i].query.n) end
  local inOrder = #sent == 21
  for i = 1, #sent do inOrder = inOrder and sent[i] == i end
  check(inOrder, "the waiting requests went out in their order")
  -- a request still refused after SRC.BUSY_WAIT seconds fails with busy
  mock.net.delay = 100000
  for i = 1, 16 do SRC.call("frankfurter", {path = "/v1/latest", query = {hold = tostring(i)}}, function() end) end
  local late
  SRC.call("frankfurter", {path = "/v1/latest", query = {late = "1"}}, function(r) late = r end)
  check(late == nil and SRC.waiting() == 1, "the 17th waits")
  mock.frames(SRC.BUSY_WAIT + 2, 1)
  check(late ~= nil and late.ok == false and late.error == "busy" and not late.setup, "it gives up with busy after BUSY_WAIT")
  check(SRC.waiting() == 0, "and leaves the queue")
  for _, item in ipairs(mock.net.queue) do item.cancelled = true end
  mock.net.delay = oldDelay
end

---------------------------------------------------------------- Treasury curve: 13 tenors and three snapshots
do
  local curve, err
  MAC.fetchCurve(function(c, e) curve, err = c, e end)
  settle()
  check(curve ~= nil, "the curve arrives: " .. tostring(err and err.error))
  check(curve.n == 13 and #curve.labels == 13 and #curve.months == 13, "13 tenors")
  local ok = true
  for i = 1, 13 do ok = ok and type(curve.y[i]) == "number" end
  check(ok, "every tenor has a yield (the 1.5 month column is not one of them)")
  check(curve.labels[1] == "1M" and curve.labels[13] == "30Y" and curve.months[6] == 12 and curve.months[13] == 360, "labels and months")
  check(curve.date == "2026-11-17", "the latest row is the curve: " .. tostring(curve.date))
  check(#curve.snapshots == 3, "three snapshots")
  local by = {}
  for _, s in ipairs(curve.snapshots) do by[s.key] = s end
  check(by["1W"] and by["1W"].date == "2026-11-10", "1W is a week before: " .. tostring(by["1W"] and by["1W"].date))
  check(by["1M"] and by["1M"].date == "2026-10-16", "1M falls on the Friday before the Saturday target: " .. tostring(by["1M"] and by["1M"].date))
  check(by["1Y"] and by["1Y"].date == "2025-11-17", "1Y comes from last year's CSV: " .. tostring(by["1Y"] and by["1Y"].date))
  check(by["1Y"].y[11] > curve.y[11] + 0.3, "the fake 2025 curve sits above today's")
  check(near(curve.spreads["2s10s"], curve.y[11] - curve.y[7], 1e-12), "2s10s")
  check(near(curve.spreads["3m10y"], curve.y[11] - curve.y[3], 1e-12), "3m10y")
  check(MAC.state.curve and MAC.state.curve.data == curve, "the curve is kept for panels opened later")
  local q = {}
  for _, r in ipairs(mock.net.requests) do
    if r.source == "treasury-rates" then q[#q + 1] = r end
  end
  check(#q == 2 and q[1].query.type == "daily_treasury_yield_curve" and q[1].query._format == "csv", "two CSV requests, this year and last")
end
do -- this year's file first: the partial curve is handed over before last year's file lands
  local realFetch = wum.net.fetch
  local held = {}
  wum.net.fetch = function(source, req, cb)
    if source == "treasury-rates" and tostring(req.path):find("/2025/", 1, true) then
      return realFetch(source, req, function(res) held[#held + 1] = function() cb(res) end end)
    end
    return realFetch(source, req, cb)
  end
  local parts, full = {}, nil
  MAC.fetchCurve(function(c) full = c end, function(c) parts[#parts + 1] = c end)
  settle()
  check(#parts == 1 and parts[1].partial == true and full == nil, "this year alone comes first, marked partial")
  check(#held == 1, "last year's answer is held back")
  for _, f in ipairs(held) do f() end
  check(full and not full.partial and #full.snapshots == 3, "then the full curve with its 1Y snapshot")
  wum.net.fetch = realFetch
end

do
  -- helper: run fn with the fixtures matching `pattern` removed
  local function without(pattern, fn)
    local keep = {}
    for i = #mock.net.fixtures, 1, -1 do
      if mock.net.fixtures[i].pattern == pattern then keep[#keep + 1] = table.remove(mock.net.fixtures, i) end
    end
    fn()
    for _, f in ipairs(keep) do mock.net.fixtures[#mock.net.fixtures + 1] = f end
  end
  local c2
  without("/2025/all$", function()
    MAC.fetchCurve(function(c) c2 = c end)
    settle()
  end)
  check(c2 and c2.partial == true and #c2.snapshots == 2, "last year missing: the curve and the 1W and 1M snapshots, no 1Y")
  local c3, e3
  without("/2026/all$", function()
    MAC.fetchCurve(function(c, e) c3, e3 = c, e end)
    settle()
  end)
  check(c3 == nil and e3 and e3.error == "network", "this year missing: an error, not a half curve")
  local cp
  MAC.fetchCurve(function(c) cp = c end)
  settle()
  check(cp and cp.partial == false, "both years: not partial")
end
do
  -- calendar helper
  local t = U.parseDate("2026-03-31")
  check(U.parseDate("2026-02-28") == MAC.monthsBefore(t, 1), "a month before 31 March clamps to 28 February")
  check(U.parseDate("2025-03-31") == MAC.monthsBefore(t, 12), "a year before")
  check(U.parseDate("2024-02-29") == MAC.monthsBefore(U.parseDate("2024-03-31"), 1), "leap February")
  -- blanks and strings in the CSV
  local rows = MAC.parseTreasury({header = {"Date", "1 Mo", "2 Yr", "10 Yr"}, rows = {
    {"11/17/2026", "", 4.0, 4.5}, {"11/14/2026", 4.1, wum.json.null, "4.4"}}})
  check(#rows == 2 and rows[1].date == "2026-11-17" and rows[1].y[1] == nil and rows[1].y[7] == 4.0 and rows[2].y[11] == 4.4,
    "blank, null and numeric-string cells")
  check(#MAC.parseTreasury({header = {"x"}, rows = {}}) == 0 and #MAC.parseTreasury(nil) == 0, "garbage gives no rows")
  check(MAC.buildCurve({}) == nil, "no rows, no curve")
end

---------------------------------------------------------------- ECB
do
  local c
  MAC.fetchEcbCurve(function(x) c = x end)
  settle()
  check(c and c.n == 10 and c.date == "2026-11-17", "ECB curve: latest date")
  check(c.labels[1] == "3M" and c.labels[10] == "30Y" and near(c.y[1], 1.95) and near(c.y[10], 2.85), "ECB curve: values from the newest day")
  check(near(c.spreads["2s10s"], c.y[8] - c.y[4]), "ECB 2s10s")
  local r = mock.net.requests[#mock.net.requests]
  check(r.source == "ecb-data" and r.path:find("^/service/data/YC/B%.U2%.EUR%.4F%.G_N_A%.SV_C_YM%.SR_3M%+SR_6M") and r.query.format == "csvdata",
    "the YC key lists the tenors with +")
  check(#r.path <= #"/service/data/YC/" + 120, "the series key stays inside the registry's 120 characters")

  local fx
  MAC.fetchEcbFx(function(x) fx = x end)
  settle()
  check(fx and fx.base == "EUR" and fx.date == "2026-11-17" and fx.prev.date == "2026-11-16", "EXR dates")
  check(near(fx.rates.USD, 1.084) and near(fx.rates.EUR, 1) and near(fx.prev.rates.USD, 1.084 * 0.998, 1e-4), "EXR rates")
  check(near(fx.matrix.EUR.USD, 1.084) and near(fx.matrix.USD.EUR, 1 / 1.084, 1e-12), "EXR matrix")
  check(near(fx.change.EUR.USD, (1.084 / fx.prev.rates.USD - 1) * 100, 1e-9), "EXR day change")
  check(MAC.parseEcbCurve({header = {"a"}, rows = {}}) == nil and MAC.parseEcbFx(nil) == nil, "bad ECB input")
end

---------------------------------------------------------------- Frankfurter and the Fx matrix
do
  local fx
  MAC.fetchFx(function(x) fx = x end)
  settle()
  check(fx and fx.date == "2026-11-17" and fx.prev.date == "2026-11-16", "Frankfurter latest and the day before")
  local codes = MAC.FX_CODES
  check(#codes == 8, "eight currencies")
  local worst = 0
  for _, a in ipairs(codes) do
    check(near(fx.matrix[a][a], 1, 1e-12), a .. " against itself is 1")
    for _, b in ipairs(codes) do
      local ab, ba = fx.matrix[a][b], fx.matrix[b][a]
      check(ab and ba, a .. b .. " exists")
      worst = math.max(worst, math.abs(ab * ba - 1))
      for _, c in ipairs(codes) do
        worst = math.max(worst, math.abs(ab * fx.matrix[b][c] - fx.matrix[a][c]))
      end
    end
  end
  check(worst < 1e-6, "crosses are consistent within 1e-6 (worst " .. worst .. ")")
  check(near(fx.matrix.USD.JPY, 165.10 / 1.084, 1e-9), "USDJPY is the cross of the two EUR rates")
  check(fx.change and near(fx.change.EUR.USD, (1.084 / fx.prev.rates.USD - 1) * 100, 1e-9), "1-day change")
  check(fx.change.USD.USD == 0 or near(fx.change.USD.USD, 0, 1e-12), "a currency against itself does not move")
  local req = {}
  for _, r in ipairs(mock.net.requests) do
    if r.source == "frankfurter" then req[#req + 1] = r end
  end
  check(req[#req - 1].path == "/v1/latest" and req[#req].path == "/v1/2026-11-16", "the previous day is the date before the latest")
  check(req[#req].query.base == "EUR" and req[#req].query.symbols == "USD,JPY,GBP,CHF,CAD,AUD,CNY", "base and symbols")
  -- the previous day failing leaves the latest matrix
  local fx2
  for i = #mock.net.fixtures, 1, -1 do
    if mock.net.fixtures[i].pattern == "^/v1/2026%-11%-16$" then table.remove(mock.net.fixtures, i) end
  end
  MAC.fetchFx(function(x) fx2 = x end)
  settle()
  check(fx2 and fx2.change == nil and fx2.matrix.EUR.USD, "no previous day: the matrix without changes")
end

---------------------------------------------------------------- NY Fed
do
  local r, errs
  MAC.fetchRates(function(x, e) r, errs = x, e end)
  settle()
  check(r and r.SOFR and r.EFFR and r.OBFR, "three rates")
  check(r.SOFR.date == "2026-11-17" and near(r.SOFR.rate, 4.05) and r.SOFR.prevDate == "2026-11-16" and near(r.SOFR.prev, 4.035, 0.006),
    "SOFR latest by date (the fixture is not in date order) and the day before")
  check(near(r.SOFR.chg, r.SOFR.rate - r.SOFR.prev, 1e-9) and near(r.SOFR.p99, 4.20) and r.SOFR.volume == 2100, "SOFR fields")
  check(r.EFFR.target and r.EFFR.target.from == 3.75 and r.EFFR.target.to == 4.0, "the EFFR target range")
  check(next(errs) == nil, "no errors")
  local paths = {}
  for _, q in ipairs(mock.net.requests) do
    if q.source == "nyfed-rates" then paths[#paths + 1] = q.path end
  end
  check(paths[#paths - 2] == "/api/rates/secured/sofr/last/5.json" and paths[#paths - 1] == "/api/rates/unsecured/effr/last/5.json",
    "secured and unsecured paths")
  mock.net.failNext("nyfed-rates", {error = "timeout"})
  local part, perr
  MAC.fetchRates(function(x, e) part, perr = x, e end)
  settle()
  check(part and part.EFFR and part.OBFR and part.SOFR == nil and perr.SOFR.error == "timeout", "one rate failing keeps the others")
  check(MAC.parseNyFed({refRates = {}}) == nil and MAC.parseNyFed(nil) == nil, "empty NY Fed answer")
end

---------------------------------------------------------------- Fiscal Data
do
  local b
  MAC.fetchBills(function(x) b = x end)
  settle()
  check(b and b.date == "2026-10-31" and near(b.bills.rate, 3.91) and near(b.bills.prev, 3.96) and b.prevDate == "2026-09-30",
    "bills: latest month and the month before")
  check(near(b.rates["Treasury Notes"], 3.40) and b.rates["Treasury Inflation-Protected Securities (TIPS)"] == 1.0, "other securities")
  local r = mock.net.requests[#mock.net.requests]
  check(r.query.fields == "record_date,security_type_desc,security_desc,avg_interest_rate_amt" and r.query["page[size]"] == "60"
    and r.query.sort == "-record_date", "the query uses only keys the registry lists")
  check(r.query.filter == nil, "no filter: the registry allows only lower-case filter values, the rows are filtered here")
end

---------------------------------------------------------------- FRED graph and fred-api
do
  local eco
  MAC.fetchEco(function(x) eco = x end)
  settle()
  check(eco and eco.CPIAUCSL and eco.UNRATE and eco.PAYEMS and eco.GDPC1 and eco.PCEPI and eco.FEDFUNDS and eco.RSAFS, "seven series")
  local cpi = eco.CPIAUCSL
  check(cpi.date == "2026-10-01" and near(cpi.value, 320 + 0.8 * 13, 1e-9) and near(cpi.prev, 320 + 0.8 * 12, 1e-9), "CPI latest and previous")
  check(cpi.yoy and near(cpi.yoy, ((320 + 0.8 * 13) / (320 + 0.8 * 1) - 1) * 100, 1e-6), "year on year from the observation a year back")
  check(eco.GDPC1.date == "2026-10-01" and near(eco.GDPC1.value, 22000 + 60 * 13), "the quarterly series skips blank months")
  check(near(eco.GDPC1.prev, 22000 + 60 * 10) and eco.GDPC1.prevDate == "2026-07-01", "quarterly previous")
  local ids, cosd = {}, {}
  for _, rq in ipairs(mock.net.requests) do
    if rq.source == "fred-graph" then
      ids[#ids + 1] = rq.query.id
      cosd[rq.query.cosd or "?"] = true
    end
  end
  check(table.concat(ids, ",") == "CPIAUCSL,UNRATE,PAYEMS,GDPC1,PCEPI,FEDFUNDS,RSAFS", "one request per series, never several ids in one")
  check(cosd["2024-09-18"] and next(cosd, "2024-09-18") == nil, "every series starts 26 months back")
  mock.net.failNext("fred-graph", {error = "timeout"})
  local part, perr
  MAC.fetchEco(function(x, e) part, perr = x, e end)
  settle()
  check(part and part.UNRATE and part.CPIAUCSL == nil and perr.CPIAUCSL.error == "timeout", "one series failing keeps the others")
  check(MAC.parseFred({header = {"DATE", "X"}, rows = {{"2026-01-01", "."}}}) == nil, "a series with no values is no result")

  local dates
  MAC.fetchReleaseDates(10, function(d) dates = d end)
  settle()
  check(dates and #dates == 3 and dates[1] == "2026-12-10" and dates[3] == "2026-10-15", "release dates newest first")
  local rq = mock.net.requests[#mock.net.requests]
  check(rq.source == "fred-api" and rq.query.release_id == "10" and rq.query.file_type == "json", "release dates query")
  mock.net.sourceState["fred-api"] = "needs-key"
  local d2, e2
  MAC.fetchReleaseDates(10, function(d, e) d2, e2 = d, e end)
  check(d2 == nil and e2.error == "needs-key" and e2.setup, "release dates without a key")
  mock.net.sourceState["fred-api"] = nil
end

T.finish("test_macro")
