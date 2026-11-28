-- NET.src and NET.macro (src/33_src_macro.lua): the macro adapters. Each adapter asks wum.net for one reviewed source
-- (never a host), turns the decoded answer into a plain value and hands it to a callback. Nothing here schedules: the
-- function panels (or the scheduler, NET.addPlanner) call these when they are visible. Results are kept in
-- NET.macro.state[name] = {data, at} so a panel that opens later can draw at once.
--
--   NET.src.call(source, req, cb)       wum.net.fetch with one result shape: cb(res) always runs, res.ok false carries
--                                       res.error ("needs-contact", "consent", "network", "status", ...), res.setup
--                                       true when the player must do something (key, contact, consent)
--                                       ("busy" from the core's 16-per-mod limit waits and retries: SRC.BUSY_WAIT)
--   NET.src.status(source)              -> "ok" | "needs-key" | "needs-contact" | "not-allowed" | "cooldown" | nil
--   NET.macro.fetchCurve(cb)            US Treasury par curve: cb(curve | nil, err)
--   NET.macro.fetchEcbCurve(cb)         euro-area AAA curve (ECB YC)
--   NET.macro.fetchEcbFx(cb)            ECB reference rates (EXR), latest and previous, as an Fx matrix
--   NET.macro.fetchFx(cb)               Frankfurter latest and the previous day, as an Fx matrix
--   NET.macro.fetchRates(cb)            NY Fed SOFR, EFFR, OBFR
--   NET.macro.fetchBills(cb)            Fiscal Data average interest rates (T-bills and the other marketable types)
--   NET.macro.fetchEco(cb)              FRED graph CSV actuals for the ECO series: cb(out | nil, errors)
--   NET.macro.fetchReleaseDates(id, cb) fred-api release dates (needs the player's FRED key)
-- Pure parts (tested on fixtures): parseTreasury, buildCurve, parseEcbCurve, parseEcbFx, fxMatrix, fxChange,
-- parseNyFed, parseBills, parseFred.
do
  local SRC, MAC = {}, {}
  NET.src, NET.macro = SRC, MAC
  MAC.state = {}

  -- cells that are not numbers (nil, JSON null, "", ".") give nil
  local function num(v)
    if type(v) == "number" then return v end
    if type(v) == "string" then return tonumber(v) end
    return nil
  end
  SRC.num = num

  local function str(v)
    if type(v) == "string" then return v end
    return nil
  end
  SRC.str = str

  ---------------------------------------------------------------- one request shape
  local SETUP = {consent = true, ["not-allowed"] = true, disabled = true, offline = true, undeclared = true,
    ["needs-key"] = true, ["needs-contact"] = true, unavailable = true}

  -- The core lets one mod have 16 requests in flight and answers "busy" beyond that (the first ECO + TOP + curve fetch
  -- together is more). A busy request waits here, in order, and is sent again every half second for up to
  -- SRC.BUSY_WAIT seconds before its callback gets the busy error.
  SRC.BUSY_WAIT = 30
  local waiting, pumpTimer = {}, nil

  local function refuse(w, why)
    w.run({ok = false, error = why or "refused", setup = SETUP[why] == true, source = w.source})
  end

  local function pump()
    pumpTimer = nil
    while waiting[1] do
      local w = waiting[1]
      local id, why = wum.net.fetch(w.source, w.req, w.fn)
      if not id and why == "busy" and os.time() - w.since < SRC.BUSY_WAIT then break end
      table.remove(waiting, 1)
      if not id then refuse(w, why) end
    end
    if waiting[1] then pumpTimer = wum.timers.after(0.5, U.guard("src.busy", pump)) end
  end

  function SRC.waiting() return #waiting end

  function SRC.call(source, req, cb)
    local guarded = U.guard("src." .. source, cb)
    local function run(res)
      U.touch()   -- what panels draw may change: their drawing caches key on U.rev
      return guarded(res)
    end
    if not wum.net then
      run({ok = false, error = "unavailable", setup = true, source = source})
      return nil
    end
    req.decode = req.decode or "json"
    local w = {source = source, req = req, run = run, since = os.time()}
    w.fn = function(res)
      if res.ok == false and res.error == "blocked" then res.setup = false end
      run(res)
    end
    if waiting[1] then   -- keep the order: nothing jumps the requests already waiting
      waiting[#waiting + 1] = w
      return nil, "waiting"
    end
    local id, why = wum.net.fetch(source, req, w.fn)
    if not id and why == "busy" then
      waiting[#waiting + 1] = w
      if not pumpTimer then pumpTimer = wum.timers.after(0.5, U.guard("src.busy", pump)) end
      return nil, "waiting"
    end
    if not id then
      refuse(w, why)
      return nil, why
    end
    return id
  end

  function SRC.status(source)
    if not wum.net then return nil end
    local ok, list = pcall(wum.net.sources)
    if not ok or type(list) ~= "table" then return nil end
    for _, s in ipairs(list) do
      if s.id == source then return s.state end
    end
    return nil
  end

  -- Runs `n` jobs {start(done)} and calls final() once when all are done. Jobs start together (the core queue and the
  -- source's own bucket space them).
  function SRC.all(starts, final)
    local left = #starts
    if left == 0 then return final() end
    for _, st in ipairs(starts) do
      local once = false
      st(function()
        if once then return end
        once = true
        left = left - 1
        if left == 0 then final() end
      end)
    end
  end

  local function remember(name, data, now)
    MAC.state[name] = {data = data, at = now or os.time()}
  end

  local function trim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end

  -- index of a header in a csv result: exact, then case-insensitive
  local function col(header, name)
    for i, h in ipairs(header or {}) do
      if h == name then return i end
    end
    local low = name:lower()
    for i, h in ipairs(header or {}) do
      if type(h) == "string" and trim(h):lower() == low then return i end
    end
    return nil
  end
  SRC.col = col

  local function isoDate(t) return os.date("!%Y-%m-%d", t) end

  ---------------------------------------------------------------- US Treasury par curve
  -- The 13 tenors the CSV has (the 1.5 month column is left out), in months.
  MAC.TENORS = {
    {"1M", 1, "1 Mo"}, {"2M", 2, "2 Mo"}, {"3M", 3, "3 Mo"}, {"4M", 4, "4 Mo"}, {"6M", 6, "6 Mo"},
    {"1Y", 12, "1 Yr"}, {"2Y", 24, "2 Yr"}, {"3Y", 36, "3 Yr"}, {"5Y", 60, "5 Yr"}, {"7Y", 84, "7 Yr"},
    {"10Y", 120, "10 Yr"}, {"20Y", 240, "20 Yr"}, {"30Y", 360, "30 Yr"},
  }
  local CURVE_PATH = "/resource-center/data-chart-center/interest-rates/daily-treasury-rates.csv/%d/all"

  -- csv decode {header, rows} -> rows newest first: {date = "2026-11-25", t = utc seconds, y = {[1..13] = % or nil}}
  function MAC.parseTreasury(csv)
    local out = {}
    if type(csv) ~= "table" or type(csv.header) ~= "table" or type(csv.rows) ~= "table" then return out end
    local dc = col(csv.header, "Date")
    if not dc then return out end
    local cols = {}
    for i, tn in ipairs(MAC.TENORS) do
      cols[i] = col(csv.header, tn[3]) or col(csv.header, tn[3]:gsub(" Mo$", " Month"):gsub(" Yr$", " Year"))
    end
    for _, r in ipairs(csv.rows) do
      local t = U.parseUsDate(str(r[dc]) or "")
      if t then
        local y = {}
        for i = 1, #MAC.TENORS do
          if cols[i] then y[i] = num(r[cols[i]]) end
        end
        out[#out + 1] = {date = isoDate(t), t = t, y = y}
      end
    end
    table.sort(out, function(a, b) return a.t > b.t end)
    return out
  end

  -- the date one calendar month before t (clamped to the month's length)
  local function monthsBefore(t, n)
    local y, m, d = U.civilFromDays(t // 86400)
    local total = y * 12 + (m - 1) - n
    local y2, m2 = total // 12, total % 12 + 1
    local dim = ({31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31})[m2]
    if m2 == 2 and (y2 % 4 == 0 and (y2 % 100 ~= 0 or y2 % 400 == 0)) then dim = 29 end
    return U.daysFromCivil(y2, m2, math.min(d, dim)) * 86400
  end
  MAC.monthsBefore = monthsBefore

  -- rows newest first (several years merged): the Curve value of choam.md section 7.
  --   {date, labels, months, y (1..13, nil where the CSV is blank), n = 13,
  --    snapshots = {{key = "1W", date, y}, {key = "1M"...}, {key = "1Y"...}}, spreads = {["2s10s"] = pp, ["3m10y"] = pp}}
  function MAC.buildCurve(rows)
    if #rows == 0 then return nil end
    local seen, list = {}, {}
    for _, r in ipairs(rows) do
      if not seen[r.t] then
        seen[r.t] = true
        list[#list + 1] = r
      end
    end
    table.sort(list, function(a, b) return a.t > b.t end)
    local latest = list[1]
    local c = {date = latest.date, labels = {}, months = {}, y = latest.y, n = #MAC.TENORS, snapshots = {}, spreads = {}}
    for i, tn in ipairs(MAC.TENORS) do
      c.labels[i], c.months[i] = tn[1], tn[2]
    end
    local targets = {{"1W", latest.t - 7 * 86400}, {"1M", monthsBefore(latest.t, 1)}, {"1Y", monthsBefore(latest.t, 12)}}
    for _, tg in ipairs(targets) do
      -- the last trading day on or before the target (weekends and holidays have no row)
      for _, r in ipairs(list) do
        if r.t <= tg[2] then
          if tg[2] - r.t <= 10 * 86400 then c.snapshots[#c.snapshots + 1] = {key = tg[1], date = r.date, y = r.y} end
          break
        end
      end
    end
    local y = latest.y
    if y[7] and y[11] then c.spreads["2s10s"] = y[11] - y[7] end
    if y[3] and y[11] then c.spreads["3m10y"] = y[11] - y[3] end
    return c
  end

  local function thisYear() return U.nyTime(os.time()).year end

  -- this year's CSV and last year's (for the 1 Y snapshot); a missing last year still gives the curve
  -- onPartial(curve), optional: the curve from this year's file alone, as soon as it lands before last year's (the
  -- Treasury host can take 18 s a file, and core fetches one at a time per source); cb still gets the full curve.
  function MAC.fetchCurve(cb, onPartial)
    local year = thisYear()
    local got, errs = {}, {}
    local function final()
      if not got[year] then
        local e = errs[year] or {ok = false, error = "nodata"}
        return cb(nil, e)
      end
      local rows = {}
      for _, y in ipairs{year, year - 1} do
        for _, r in ipairs(got[y] or {}) do rows[#rows + 1] = r end
      end
      local curve = MAC.buildCurve(rows)
      if not curve then return cb(nil, {ok = false, error = "nodata"}) end
      curve.partial = got[year - 1] == nil
      remember("curve", curve)
      cb(curve)
    end
    local starts = {}
    for _, y in ipairs{year, year - 1} do
      starts[#starts + 1] = function(done)
        SRC.call("treasury-rates", {
          path = CURVE_PATH:format(y), decode = "csv", ttl = 3600,
          query = {type = "daily_treasury_yield_curve", field_tdr_date_value = tostring(y), _format = "csv"},
        }, function(res)
          if res.ok then got[y] = MAC.parseTreasury(res.data) else errs[y] = res end
          if onPartial and y == year and got[year] and got[year - 1] == nil and errs[year - 1] == nil then
            local c = MAC.buildCurve(got[year])
            if c then
              c.partial = true
              onPartial(c)
            end
          end
          done()
        end)
      end
    end
    SRC.all(starts, final)
  end

  ---------------------------------------------------------------- ECB
  local ECB_YC_TENORS = {"3M", "6M", "1Y", "2Y", "3Y", "5Y", "7Y", "10Y", "20Y", "30Y"}
  local ECB_YC_MONTHS = {3, 6, 12, 24, 36, 60, 84, 120, 240, 360}
  local function ecbYcKey()
    local parts = {}
    for i, t in ipairs(ECB_YC_TENORS) do parts[i] = "SR_" .. t end
    return "B.U2.EUR.4F.G_N_A.SV_C_YM." .. table.concat(parts, "+")
  end
  MAC.ECB_CCY = {"USD", "JPY", "GBP", "CHF", "CAD", "AUD", "CNY"}

  -- latest observation per tenor: {date, labels, months, y} (y indexed like labels; nil where missing)
  function MAC.parseEcbCurve(csv)
    if type(csv) ~= "table" then return nil end
    local tc, dc, vc = col(csv.header, "DATA_TYPE_FM"), col(csv.header, "TIME_PERIOD"), col(csv.header, "OBS_VALUE")
    if not (tc and dc and vc) then return nil end
    local best = {}
    for _, r in ipairs(csv.rows or {}) do
      local tenor = str(r[tc]) and r[tc]:match("^SR_(%w+)$")
      local d, v = str(r[dc]), num(r[vc])
      if tenor and d and v and (not best[tenor] or d > best[tenor].d) then best[tenor] = {d = d, v = v} end
    end
    local c = {labels = {}, months = {}, y = {}, n = #ECB_YC_TENORS}
    local newest
    for i, t in ipairs(ECB_YC_TENORS) do
      c.labels[i], c.months[i] = t, ECB_YC_MONTHS[i]
      if best[t] then
        c.y[i] = best[t].v
        if not newest or best[t].d > newest then newest = best[t].d end
      end
    end
    if not newest then return nil end
    c.date = newest
    c.spreads = {}
    if c.y[4] and c.y[8] then c.spreads["2s10s"] = c.y[8] - c.y[4] end
    if c.y[1] and c.y[8] then c.spreads["3m10y"] = c.y[8] - c.y[1] end
    return c
  end

  function MAC.fetchEcbCurve(cb)
    SRC.call("ecb-data", {
      path = "/service/data/YC/" .. ecbYcKey(), decode = "csv", ttl = 3600,
      query = {format = "csvdata", lastNObservations = "1"},
    }, function(res)
      if not res.ok then return cb(nil, res) end
      local c = MAC.parseEcbCurve(res.data)
      if not c then return cb(nil, {ok = false, error = "decode", message = "no ECB curve rows"}) end
      c.fetchedAt = res.fetchedAt
      remember("ecbCurve", c)
      cb(c)
    end)
  end

  -- EXR: per currency, latest and previous reference rate, in units per EUR.
  -- -> {base = "EUR", date, rates = {USD = ..., EUR = 1}, prev = {date, rates}}
  function MAC.parseEcbFx(csv)
    if type(csv) ~= "table" then return nil end
    local cc, dc, vc = col(csv.header, "CURRENCY"), col(csv.header, "TIME_PERIOD"), col(csv.header, "OBS_VALUE")
    if not (cc and dc and vc) then return nil end
    local per = {}
    for _, r in ipairs(csv.rows or {}) do
      local c, d, v = str(r[cc]), str(r[dc]), num(r[vc])
      if c and d and v then
        per[c] = per[c] or {}
        per[c][#per[c] + 1] = {d = d, v = v}
      end
    end
    local latestDate
    for _, l in pairs(per) do
      table.sort(l, function(a, b) return a.d > b.d end)
      if not latestDate or l[1].d > latestDate then latestDate = l[1].d end
    end
    if not latestDate then return nil end
    local out = {base = "EUR", date = latestDate, rates = {EUR = 1}, prev = {rates = {EUR = 1}}}
    for c, l in pairs(per) do
      out.rates[c] = l[1].v
      if l[2] then
        out.prev.rates[c] = l[2].v
        if not out.prev.date or l[2].d > out.prev.date then out.prev.date = l[2].d end
      end
    end
    return out
  end

  function MAC.fetchEcbFx(cb)
    SRC.call("ecb-data", {
      path = "/service/data/EXR/D." .. table.concat(MAC.ECB_CCY, "+") .. ".EUR.SP00.A", decode = "csv", ttl = 3600,
      query = {format = "csvdata", lastNObservations = "2"},
    }, function(res)
      if not res.ok then return cb(nil, res) end
      local fx = MAC.parseEcbFx(res.data)
      if not fx then return cb(nil, {ok = false, error = "decode", message = "no ECB rates"}) end
      fx.matrix = MAC.fxMatrix(fx.rates)
      fx.change = MAC.fxChange(fx.rates, fx.prev.rates)
      fx.fetchedAt = res.fetchedAt
      remember("ecbFx", fx)
      cb(fx)
    end)
  end

  ---------------------------------------------------------------- Fx matrix (Frankfurter and ECB)
  MAC.FX_CODES = {"USD", "EUR", "JPY", "GBP", "CHF", "CAD", "AUD", "CNY"}

  -- rates = {code = units of code per unit of the base} (the base itself is 1). cross[a][b] = how many b one a buys.
  -- Built from the one rate vector, so cross[a][b] * cross[b][a] = 1 and cross[a][b] * cross[b][c] = cross[a][c].
  function MAC.fxMatrix(rates, codes)
    codes = codes or MAC.FX_CODES
    local m = {}
    for _, a in ipairs(codes) do
      m[a] = {}
      for _, b in ipairs(codes) do
        local ra, rb = rates[a], rates[b]
        if ra and rb and ra ~= 0 then m[a][b] = rb / ra end
      end
    end
    return m
  end

  -- 1-day change in percent of every cross: (now / before - 1) * 100
  function MAC.fxChange(rates, prevRates, codes)
    codes = codes or MAC.FX_CODES
    local now, before = MAC.fxMatrix(rates, codes), MAC.fxMatrix(prevRates or {}, codes)
    local ch = {}
    for _, a in ipairs(codes) do
      ch[a] = {}
      for _, b in ipairs(codes) do
        local n, p = now[a][b], before[a][b]
        if n and p and p ~= 0 then ch[a][b] = (n / p - 1) * 100 end
      end
    end
    return ch
  end

  local FX_SYMBOLS
  do
    local list = {}
    for _, c in ipairs(MAC.FX_CODES) do
      if c ~= "EUR" then list[#list + 1] = c end
    end
    FX_SYMBOLS = table.concat(list, ",")
  end

  local function frankRates(data)
    if type(data) ~= "table" or type(data.rates) ~= "table" then return nil end
    local r = {[str(data.base) or "EUR"] = 1}
    for k, v in pairs(data.rates) do
      if num(v) then r[k] = num(v) end
    end
    return r, str(data.date)
  end

  -- latest, then the day before its date (the ECB publishes on business days; the dated endpoint gives the last
  -- fixing on or before it)
  function MAC.fetchFx(cb)
    SRC.call("frankfurter", {path = "/v1/latest", query = {base = "EUR", symbols = FX_SYMBOLS}, ttl = 3600},
      function(res)
        if not res.ok then return cb(nil, res) end
        local rates, date = frankRates(res.data)
        local t = date and U.parseDate(date)
        if not (rates and t) then return cb(nil, {ok = false, error = "decode", message = "bad Frankfurter answer"}) end
        local fx = {base = "EUR", date = date, rates = rates, prev = {rates = {}}, fetchedAt = res.fetchedAt}
        fx.matrix = MAC.fxMatrix(rates)
        local function finish()
          if next(fx.prev.rates) then fx.change = MAC.fxChange(rates, fx.prev.rates) end
          remember("fx", fx)
          cb(fx)
        end
        SRC.call("frankfurter", {path = "/v1/" .. isoDate(t - 86400), query = {base = "EUR", symbols = FX_SYMBOLS},
          ttl = 3600}, function(r2)
          if r2.ok then
            local pr, pd = frankRates(r2.data)
            if pr then fx.prev = {rates = pr, date = pd} end
          end
          finish()
        end)
      end)
  end

  ---------------------------------------------------------------- NY Fed
  MAC.NYFED = {
    {id = "SOFR", group = "secured", path = "sofr"},
    {id = "EFFR", group = "unsecured", path = "effr"},
    {id = "OBFR", group = "unsecured", path = "obfr"},
  }

  -- {refRates = {...}} -> {type, date, rate, prev, prevDate, chg, p1, p25, p75, p99, volume, target = {from, to}}
  function MAC.parseNyFed(data)
    if type(data) ~= "table" or type(data.refRates) ~= "table" then return nil end
    local rows = {}
    for _, r in ipairs(data.refRates) do
      if type(r) == "table" and str(r.effectiveDate) and num(r.percentRate) then rows[#rows + 1] = r end
    end
    if #rows == 0 then return nil end
    table.sort(rows, function(a, b) return a.effectiveDate > b.effectiveDate end)
    local a, b = rows[1], rows[2]
    local o = {type = str(a.type), date = a.effectiveDate, rate = num(a.percentRate), p1 = num(a.percentPercentile1),
      p25 = num(a.percentPercentile25), p75 = num(a.percentPercentile75), p99 = num(a.percentPercentile99),
      volume = num(a.volumeInBillions)}
    if num(a.targetRateFrom) and num(a.targetRateTo) then o.target = {from = num(a.targetRateFrom), to = num(a.targetRateTo)} end
    if b then
      o.prev, o.prevDate = num(b.percentRate), b.effectiveDate
      o.chg = o.rate - o.prev
    end
    return o
  end

  -- cb({SOFR = ..., EFFR = ..., OBFR = ...}, errors) once every rate has answered; nil when none did
  function MAC.fetchRates(cb)
    local out, errs, starts = {}, {}, {}
    for _, d in ipairs(MAC.NYFED) do
      starts[#starts + 1] = function(done)
        SRC.call("nyfed-rates", {path = ("/api/rates/%s/%s/last/5.json"):format(d.group, d.path), ttl = 3600},
          function(res)
            if res.ok then
              local r = MAC.parseNyFed(res.data)
              if r then
                r.fetchedAt = res.fetchedAt
                out[d.id] = r
              else
                errs[d.id] = {ok = false, error = "decode"}
              end
            else
              errs[d.id] = res
            end
            done()
          end)
      end
    end
    SRC.all(starts, function()
      if next(out) == nil then return cb(nil, errs) end
      remember("rates", out)
      cb(out, errs)
    end)
  end

  ---------------------------------------------------------------- Fiscal Data: average interest rates by security
  -- {data = {{record_date, security_desc, avg_interest_rate_amt}, ...}} -> {date, bills = {rate, prev}, rates = {[desc] = pct}}
  function MAC.parseBills(data)
    if type(data) ~= "table" or type(data.data) ~= "table" then return nil end
    local byDate = {}
    for _, r in ipairs(data.data) do
      local d, desc, v = type(r) == "table" and str(r.record_date), type(r) == "table" and str(r.security_desc),
        type(r) == "table" and num(r.avg_interest_rate_amt)
      if d and desc and v then
        byDate[d] = byDate[d] or {}
        byDate[d][desc] = v
      end
    end
    local dates = {}
    for d in pairs(byDate) do dates[#dates + 1] = d end
    if #dates == 0 then return nil end
    table.sort(dates, function(a, b) return a > b end)
    local latest, before = byDate[dates[1]], dates[2] and byDate[dates[2]]
    local o = {date = dates[1], rates = latest, bills = {rate = latest["Treasury Bills"]}}
    if before then
      o.prevDate, o.bills.prev = dates[2], before["Treasury Bills"]
    end
    return o
  end

  function MAC.fetchBills(cb)
    SRC.call("treasury-fiscal", {
      path = "/services/api/fiscal_service/v2/accounting/od/avg_interest_rates", ttl = 3600,
      query = {fields = "record_date,security_type_desc,security_desc,avg_interest_rate_amt", sort = "-record_date",
        ["page[size]"] = "60", format = "json"},
    }, function(res)
      if not res.ok then return cb(nil, res) end
      local o = MAC.parseBills(res.data)
      if not o then return cb(nil, {ok = false, error = "decode", message = "no Fiscal Data rows"}) end
      o.fetchedAt = res.fetchedAt
      remember("bills", o)
      cb(o)
    end)
  end

  ---------------------------------------------------------------- FRED graph (ECO actuals)
  MAC.ECO_SERIES = {"CPIAUCSL", "UNRATE", "PAYEMS", "GDPC1", "PCEPI", "FEDFUNDS", "RSAFS"}
  -- FRED release ids for the schedule refresh (fred-api, needs a key): CPI, employment situation, GDP, personal income
  -- and outlays (PCE), retail sales
  MAC.RELEASES = {CPI = 10, NFP = 50, GDP = 53, PCE = 54, RETAIL = 9}

  -- csv {header = {"observation_date" | "DATE", ids...}, rows} -> {[id] = {id, date, value, prev, prevDate, chg, yoy}}
  function MAC.parseFred(csv)
    if type(csv) ~= "table" or type(csv.header) ~= "table" then return nil end
    local dc = col(csv.header, "observation_date") or col(csv.header, "DATE") or 1
    local out, any = {}, false
    for i, id in ipairs(csv.header) do
      if i ~= dc and type(id) == "string" then
        local obs = {}
        for _, r in ipairs(csv.rows or {}) do
          local t, v = U.parseDate(str(r[dc]) or ""), num(r[i])
          if t and v then obs[#obs + 1] = {t = t, v = v} end
        end
        table.sort(obs, function(a, b) return a.t > b.t end)
        if obs[1] then
          local o = {id = id, date = isoDate(obs[1].t), value = obs[1].v}
          if obs[2] then
            o.prev, o.prevDate = obs[2].v, isoDate(obs[2].t)
            o.chg = o.value - o.prev
          end
          -- the observation closest to a year earlier (within 45 days) for a year-on-year change; prevYoy is the same
          -- for the observation before the latest one, prev2 the value two observations back (ECO's "previous")
          local function yoyAt(i)
            local want, best = obs[i].t - 365 * 86400, nil
            for _, ob in ipairs(obs) do
              if math.abs(ob.t - want) <= 45 * 86400 and (not best or math.abs(ob.t - want) < math.abs(best.t - want)) then
                best = ob
              end
            end
            if best and best.v ~= 0 then return (obs[i].v / best.v - 1) * 100 end
          end
          o.yoy = yoyAt(1)
          if obs[2] then o.prevYoy = yoyAt(2) end
          if obs[3] then o.prev2 = obs[3].v end
          out[id] = o
          any = true
        end
      end
    end
    return any and out or nil
  end

  -- One request per series, each with its own window of 26 months (the year-on-year change needs a year back, a
  -- quarterly series needs a few quarters). They cannot share a request: FRED answers a multi-series request that mixes
  -- monthly and quarterly data with a ZIP, and its date window belongs to the first series only. cb(out, errors) once
  -- all have answered; out is nil when none did.
  function MAC.fetchEco(cb)
    local from = isoDate(monthsBefore(os.time(), 26))
    local out, errs, starts = {}, {}, {}
    for _, id in ipairs(MAC.ECO_SERIES) do
      starts[#starts + 1] = function(done)
        SRC.call("fred-graph", {
          path = "/graph/fredgraph.csv", decode = "csv", ttl = 3600, query = {id = id, cosd = from},
        }, function(res)
          if res.ok then
            local o = MAC.parseFred(res.data)
            if o and o[id] then out[id] = o[id] else errs[id] = {ok = false, error = "decode", message = "no FRED rows"} end
          else
            errs[id] = res
          end
          done()
        end)
      end
    end
    SRC.all(starts, function()
      if next(out) == nil then return cb(nil, errs) end
      remember("eco", out)
      cb(out, errs)
    end)
  end

  -- fred-api (a free key the player pastes in SRC): the release dates of one release, newest first, as "YYYY-MM-DD"
  function MAC.fetchReleaseDates(releaseId, cb)
    SRC.call("fred-api", {
      path = "/fred/release/dates", ttl = 3600,
      query = {release_id = tostring(releaseId), file_type = "json", sort_order = "desc", limit = "40",
        include_release_dates_with_no_data = "true"},
    }, function(res)
      if not res.ok then return cb(nil, res) end
      local list = {}
      for _, r in ipairs(type(res.data) == "table" and res.data.release_dates or {}) do
        if type(r) == "table" and str(r.date) and U.parseDate(r.date) then list[#list + 1] = r.date end
      end
      table.sort(list, function(a, b) return a > b end)
      cb(list)
    end)
  end
end
