-- CHOAM.probe (src/36_probe.lua): a debug hook for live checks of the data adapters. With "Debug hooks" on,
--   lua.eval @choam CHOAM.probe("curve")        starts one adapter
--   lua.eval @choam CHOAM.probed.curve          reads its one-line result later ("pending" until it answers)
-- Names: curve ecb ecbfx fx rates bills eco dates top gdelt hn company wiki tickers search filings facts sec.
-- Read-only, and it goes through the same wum.net calls as the panels do, so the consent and key rules still apply.
do
  local P = {}
  CHOAM.probed = P

  local function fail(name, err)
    P[name] = "error: " .. tostring(err and err.error) .. (err and err.status and (" " .. err.status) or "") ..
      (err and err.message and (" (" .. tostring(err.message):sub(1, 80) .. ")") or "")
  end

  local function f(v, d) return v and string.format("%." .. (d or 3) .. "f", v) or "-" end

  local RUN = {}
  function RUN.curve(name)
    NET.macro.fetchCurve(function(c, e)
      if not c then return fail(name, e) end
      local snaps = {}
      for _, s in ipairs(c.snapshots) do snaps[#snaps + 1] = s.key .. "=" .. s.date end
      P[name] = ("ok date=%s tenors=%d 3M=%s 2Y=%s 10Y=%s 30Y=%s 2s10s=%s snaps=%s"):format(c.date, c.n, f(c.y[3]),
        f(c.y[7]), f(c.y[11]), f(c.y[13]), f(c.spreads["2s10s"]), table.concat(snaps, ","))
    end)
  end
  function RUN.ecb(name)
    NET.macro.fetchEcbCurve(function(c, e)
      if not c then return fail(name, e) end
      P[name] = ("ok date=%s 3M=%s 2Y=%s 10Y=%s 30Y=%s"):format(c.date, f(c.y[1]), f(c.y[4]), f(c.y[8]), f(c.y[10]))
    end)
  end
  function RUN.ecbfx(name)
    NET.macro.fetchEcbFx(function(x, e)
      if not x then return fail(name, e) end
      P[name] = ("ok date=%s prev=%s EURUSD=%s USDJPY=%s"):format(x.date, tostring(x.prev.date), f(x.matrix.EUR.USD, 4),
        f(x.matrix.USD.JPY, 3))
    end)
  end
  function RUN.fx(name)
    NET.macro.fetchFx(function(x, e)
      if not x then return fail(name, e) end
      P[name] = ("ok date=%s prev=%s EURUSD=%s USDJPY=%s chg(EURUSD)=%s%%"):format(x.date, tostring(x.prev.date),
        f(x.matrix.EUR.USD, 4), f(x.matrix.USD.JPY, 3), x.change and f(x.change.EUR.USD, 3) or "-")
    end)
  end
  function RUN.rates(name)
    NET.macro.fetchRates(function(r, e)
      if not r then return fail(name, next(e) and select(2, next(e))) end
      local parts = {}
      for _, id in ipairs{"SOFR", "EFFR", "OBFR"} do
        parts[#parts + 1] = id .. "=" .. (r[id] and (f(r[id].rate, 2) .. "@" .. r[id].date) or "missing")
      end
      P[name] = "ok " .. table.concat(parts, " ")
    end)
  end
  function RUN.bills(name)
    NET.macro.fetchBills(function(b, e)
      if not b then return fail(name, e) end
      P[name] = ("ok date=%s bills=%s prev=%s"):format(b.date, f(b.bills.rate), f(b.bills.prev))
    end)
  end
  function RUN.eco(name)
    NET.macro.fetchEco(function(o, e)
      if not o then return fail(name, select(2, next(e))) end
      local parts = {}
      for _, id in ipairs(NET.macro.ECO_SERIES) do
        parts[#parts + 1] = id .. "=" .. (o[id] and (f(o[id].value, 2) .. "@" .. o[id].date) or "missing")
      end
      P[name] = "ok " .. table.concat(parts, " ")
    end)
  end
  function RUN.dates(name, arg)
    NET.macro.fetchReleaseDates(tonumber(arg) or NET.macro.RELEASES.CPI, function(d, e)
      if not d then return fail(name, e) end
      P[name] = "ok n=" .. #d .. " newest=" .. tostring(d[1])
    end)
  end
  local function newsLine(items, status)
    local st = {}
    for k, v in pairs(status or {}) do st[#st + 1] = k .. "=" .. v end
    table.sort(st)
    local first = items[1]
    return ("ok items=%d %s first=%s"):format(#items, table.concat(st, " "),
      first and ((first.source or "?") .. ": " .. (first.title or ""):sub(1, 50)) or "-")
  end
  function RUN.top(name)
    NET.news.fetchTop(function(items, status) P[name] = newsLine(items, status) end)
  end
  function RUN.gdelt(name, arg)
    NET.news.gdelt(NET.news.gdeltQuery(arg or "NVIDIA"), {max = 10}, function(items, e)
      if not items then return fail(name, e) end
      P[name] = ("ok items=%d first=%s"):format(#items, items[1] and (items[1].source .. ": " .. items[1].title:sub(1, 50)) or "-")
    end)
  end
  function RUN.hn(name, arg)
    NET.news.hn(arg or "NVIDIA", function(items, e)
      if not items then return fail(name, e) end
      P[name] = ("ok items=%d first=%s"):format(#items, items[1] and items[1].title:sub(1, 50) or "-")
    end)
  end
  function RUN.company(name, arg)
    NET.news.fetchCompany({name = arg or "NVIDIA", names = {(arg or "NVIDIA"):lower()}}, function(items, status)
      P[name] = newsLine(items, status)
    end)
  end
  function RUN.wiki(name, arg)
    NET.wiki.summary(arg or "Nvidia", function(s, e)
      if not s then return fail(name, e) end
      P[name] = "ok " .. s.title .. ": " .. s.extract:sub(1, 60)
    end)
  end
  function RUN.tickers(name)
    NET.sec.loadTickers(function(ix, e)
      if not ix then return fail(name, e) end
      local cik = NET.sec.cikOf("NVDA")
      P[name] = ("ok entries=%d NVDA cik=%s NVID->%s"):format(ix.n, tostring(cik), tostring((NET.sec.search("NVID")[1] or {}).ticker))
    end)
  end
  function RUN.search(name, arg)
    local r, st = NET.sec.search(arg or "NVID")
    local t = {}
    for _, x in ipairs(r) do t[#t + 1] = x.ticker end
    P[name] = "ok " .. table.concat(t, ",") .. " visited=" .. st.visited
  end
  function RUN.filings(name, arg)
    NET.sec.fetchFilings(tonumber(arg) or 1045810, function(x, e)
      if not x then return fail(name, e) end
      P[name] = ("ok %s filings=%d newest=%s %s"):format(tostring(x.name), #x.filings, tostring(x.filings[1] and x.filings[1].form),
        tostring(x.filings[1] and x.filings[1].date))
    end)
  end
  function RUN.facts(name, arg)
    NET.sec.fetchFacts(tonumber(arg) or 1045810, function(F, e)
      if not F then return fail(name, e) end
      local n = 0
      for _ in pairs(F.by) do n = n + 1 end
      local q = F.by.revenue and NET.sec.periods(F.by.revenue.rows, "Q")[1]
      P[name] = ("ok concepts=%d revenue(Q)=%s@%s"):format(n, q and tostring(q.val) or "-", q and q.endDate or "-")
    end)
  end
  function RUN.sec(name)
    P[name] = "sec-data=" .. tostring(NET.src.status("sec-data")) .. " sec-files=" .. tostring(NET.src.status("sec-files"))
  end

  function CHOAM.probe(name, arg)
    if not CFG.get("debug") then return false, "Debug hooks is off" end
    local run = RUN[name]
    if not run then return false, "unknown probe" end
    P[name] = "pending"
    run(name, arg)
    return true
  end
end
