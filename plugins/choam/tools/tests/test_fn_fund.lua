-- The company functions (src/87_fn_fund.lua): DES facts, FA, CF, PEER, RV and the ANT page. Facts come from the SEC
-- fixtures (synthetic, in the shape of the decoded answers) and from the bundled DATA.ant.
local T = require("t")
local check = T.check

local function region(mock, id)
  for _, r in ipairs(mock.regions()) do
    if r.id == id then return r end
  end
end
local function clickId(mock, id)
  local r = region(mock, id)
  if not r then return false end
  local x, y = (r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2
  mock.press(x, y)
  mock.release(x, y)
  mock.frame()
  mock.frame()
  return true
end
local function texts(mock)
  local out = {}
  for _, c in ipairs(mock.drawOf("hudText")) do out[#out + 1] = tostring(c.args[3]) end
  return table.concat(out, "\n")
end
local function has(mock, s) return texts(mock):find(s, 1, true) ~= nil end
local function errors(mock)
  local out = {}
  for _, l in ipairs(mock.logsOf("error")) do out[#out + 1] = table.concat({table.unpack(l)}, " ") end
  return out
end
local function boot(o)
  local wum, mock, ns, env = T.boot(o or {})
  mock.frontendCursor = true
  mock.strictPointer = true
  mock.cursorPos = {5, 5}
  mock.frame()
  mock.net.loadFixtures("tools/tests/fixtures/macro")
  mock.net.mintLinks = true
  return wum, mock, ns, env
end
-- every ticker the PEER sets need, so their CIKs resolve
local function allTickers(mock)
  local data = {_note = "test"}
  local list = {{1045810, "NVDA", "NVIDIA CORP"}, {2488, "AMD", "ADVANCED MICRO DEVICES INC"}, {1730168, "AVGO", "BROADCOM INC"},
    {50863, "INTC", "INTEL CORP"}, {804328, "QCOM", "QUALCOMM INC"}, {723125, "MU", "MICRON TECHNOLOGY INC"},
    {1046179, "TSM", "TAIWAN SEMICONDUCTOR"}, {1973239, "ARM", "ARM HOLDINGS PLC"}}
  for i, e in ipairs(list) do data[tostring(i - 1)] = {cik_str = e[1], ticker = e[2], title = e[3]} end
  table.insert(mock.net.fixtures, 1, {source = "sec-files", pattern = "company_tickers", data = data})
end

local function open(mock)
  mock.hotkey("Ctrl+Shift+T")
  mock.frame()
  mock.frame()
end
local function settle(mock, n) mock.frames(n or 12, 1) end

---------------------------------------------------------------- the bundled ANT data: every item has a source
do
  local wum, mock, ns = boot()
  local A = ns.DATA.ant
  check(A and A.company.cik == "0002130357" and A.company.src:find("sec.gov", 1, true), "ANT CIK and its EDGAR source")
  local n = 0
  for _, sec in ipairs{"ipo", "filings", "rounds", "models"} do
    for _, it in ipairs(A[sec]) do
      n = n + 1
      check(type(it.src) == "string" and it.src:find("^https://") and type(it.checkedAt) == "string",
        sec .. " item has src and checkedAt")
    end
  end
  check(n >= 25, "enough items (" .. n .. ")")
  local price
  for _, it in ipairs(A.ipo) do
    if it.key == "price" then price = it end
  end
  check(price and price.value == "$83.00", "the IPO price is the 424B4/press release one")
  local last = ""
  for _, m in ipairs(A.models) do
    check(m.date > last, "models are in date order: " .. m.date)
    last = m.date
  end
end

---------------------------------------------------------------- quarterly derivation (pure)
do
  local wum, mock, ns = boot()
  local F = ns.FN.fund
  local rows = {
    {start = "2025-01-27", endDate = "2025-04-27", val = 100, form = "10-Q", filed = "2025-05-28"},
    {start = "2025-01-27", endDate = "2025-07-27", val = 230, form = "10-Q", filed = "2025-08-27"},   -- six months
    {start = "2025-01-27", endDate = "2025-10-26", val = 390, form = "10-Q", filed = "2025-11-20"},   -- nine months
    {start = "2025-01-27", endDate = "2026-01-25", val = 580, form = "10-K", filed = "2026-02-26"},   -- the year
  }
  local q = F.quarterly(rows, true)
  local by = {}
  for _, r in ipairs(q) do by[r.endDate] = r end
  check(#q == 4, "four quarters from year-to-date figures (" .. #q .. ")")
  check(by["2025-04-27"] and by["2025-04-27"].val == 100 and not by["2025-04-27"].derived, "Q1 is direct")
  check(by["2025-07-27"] and by["2025-07-27"].val == 130 and by["2025-07-27"].derived, "Q2 = six months less Q1")
  check(by["2025-10-26"] and by["2025-10-26"].val == 160, "Q3 = nine months less six")
  check(by["2026-01-25"] and by["2026-01-25"].val == 190 and by["2026-01-25"].derived:find("year"),
    "Q4 = the year less nine months")
  check(q[1].endDate == "2026-01-25", "newest first")
  check(#F.quarterly(rows, false) == 1, "a non-flow concept keeps only the direct three-month row")
  local r2 = {
    {start = "2025-01-27", endDate = "2025-04-27", val = 10}, {start = "2025-04-28", endDate = "2025-07-27", val = 20},
    {start = "2025-07-28", endDate = "2025-10-26", val = 30}, {start = "2025-01-27", endDate = "2026-01-25", val = 100}}
  local q2 = F.quarterly(r2, true)
  check(#q2 == 4 and q2[1].val == 40, "Q4 = the year less three direct quarters")
  local z, mean = F.zscores({A = 1, B = 2, C = 3})
  check(math.abs(mean - 2) < 1e-9 and math.abs(z.A + z.C) < 1e-9 and z.B == 0 and z.C > 1.2 and z.C < 1.3, "z-scores")
  local z0 = F.zscores({A = 5, B = 5})
  check(z0.A == 0, "equal values: z is 0")
  local ps = F.peerMetrics({by = {
    revenue = {rows = {{start = "2024-01-29", endDate = "2025-01-26", val = 100, form = "10-K"},
      {start = "2025-01-27", endDate = "2026-01-25", val = 130, form = "10-K"}}},
    netIncome = {rows = {{start = "2025-01-27", endDate = "2026-01-25", val = 65}}},
    epsDiluted = {rows = {{start = "2025-01-27", endDate = "2026-01-25", val = 2.5}}},
    sharesOut = {rows = {{endDate = "2026-02-20", val = 24e9, filed = "2026-02-26"}}}}})
  check(ps and math.abs(ps.growth - 30) < 1e-9 and math.abs(ps.netMargin - 50) < 1e-9 and ps.eps == 2.5 and ps.shares == 24e9, "peer metrics from FY rows")
  check(F.peerMetrics({by = {}}) == nil, "no revenue: no metrics")
end

---------------------------------------------------------------- DES on NVDA: facts, the paragraph, the last 5 filings
do
  local wum, mock, ns = boot()
  local SHELL, MODEL = ns.SHELL, ns.MODEL
  open(mock)
  SHELL.exec("NVDA US Equity DES", 1)
  local nv = ns.CMD.parse("NVDA US Equity", {}).sec
  MODEL.putQuote(nv.sym, {last = 187.52, prev = 185.1, name = "NVIDIA Corporation", exch = "NasdaqGS", cur = "USD",
    mcap = 4.6e12}, "yahoo", os.time())
  settle(mock)
  check(has(mock, "COMPANY FACTS"), "facts heading")
  check(has(mock, "Semiconductors"), "SIC from the submissions")
  check(has(mock, "0001045810"), "the CIK")
  check(has(mock, "Jan 25"), "fiscal year end")
  check(has(mock, "Shares outstanding"), "shares outstanding (dei)")
  check(has(mock, "ABOUT") and has(mock, "Wikipedia"), "a Wikipedia paragraph with its licence")
  check(has(mock, "LAST 5 FILINGS"), "last filings heading")
  local sh = ns.SHELL.panel(1)
  check(sh.status and sh.status.src == "sec-data", "the status names the SEC")
  check(has(mock, "Information only. Delayed public data. Not investment advice."), "the footer")
  local n = 0
  for _, r in ipairs(ns.FN.fund.state(sh).rows or {}) do
    if r.k == "filing" then n = n + 1 end
  end
  check(n >= 3 and n <= 5, "up to five filing rows (" .. n .. ")")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- DES without a SEC contact says so
do
  local wum, mock, ns = boot()
  mock.net.sourceState["sec-data"], mock.net.sourceState["sec-files"] = "needs-contact", "needs-contact"
  open(mock)
  ns.SHELL.exec("NVDA US Equity DES", 1)
  settle(mock)
  check(has(mock, "needs your contact"), "needs-contact is explained")
  check(not has(mock, "0001045810"), "and no CIK is made up")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- ANT: the IPO card, tabs and flags
do
  local wum, mock, ns = boot()
  mock.net.sourceState["sec-data"], mock.net.sourceState["sec-files"] = "needs-contact", "needs-contact"
  local SHELL, MODEL = ns.SHELL, ns.MODEL
  open(mock)
  SHELL.exec("ANT US Equity DES", 1)
  local ant = ns.CMD.parse("ANT US Equity", {}).sec
  MODEL.putQuote(ant.sym, {last = 91.0, prev = 97.17, name = "Anthropic PBC", exch = "NasdaqGS", cur = "USD"}, "yahoo",
    os.time())
  settle(mock)
  check(has(mock, "IPO CARD"), "the IPO card is the first tab")
  check(has(mock, "$83.00") and has(mock, "Nasdaq Global Select Market"), "the IPO price and listing")
  check(has(mock, "980,000,000"), "shares offered, as the release states")
  local all = {}
  for _, r in ipairs(ns.FN.fund.state(SHELL.panel(1)).rows) do all[#all + 1] = tostring(r.text) end
  all = table.concat(all, " ")
  check(all:find("$111.50", 1, true) and all:find("$97.17", 1, true), "first-day open and close are on the card")
  check(all:find("313,253,007", 1, true), "the private placement")
  check(has(mock, "Last vs IPO price"), "last against the IPO price")
  check(not has(mock, "needs your contact"), "the card needs no SEC contact")
  check(clickId(mock, "p1.dt.models"), "MODELS tab")
  check(has(mock, "Claude Opus 5.5") and has(mock, "2026-11-09"), "model releases with dates")
  check(clickId(mock, "p1.dt.funding"), "FUNDING tab")
  check(has(mock, "FUNDING AND VALUATION"), "the funding chart")
  local fm = ns.FN.fund.fundingModel(ant)
  check(#fm.t == 3 and fm.v[3] == 380e9, "three rounds in the step data (no quote market cap yet)")
  MODEL.putQuote(ant.sym, {last = 91.0, prev = 97.17, mcap = 1.2e12}, "yahoo", os.time())
  fm = ns.FN.fund.fundingModel(ant)
  check(#fm.t == 4 and fm.v[4] == 1.2e12, "the market cap quote is the last step")
  SHELL.exec("ANT US Equity GP", 1)
  settle(mock, 4)
  local p = SHELL.panel(1)
  local ev = p.vs and p.vs.chart and p.vs.chart.events
  check(ev and #ev >= 13, "ANT GP carries the release and listing flags (" .. tostring(ev and #ev) .. ")")
  local listed
  for _, e in ipairs(ev or {}) do
    if e.label:find("listed") then listed = e end
  end
  check(listed, "the listing flag")
  SHELL.exec("NVDA US Equity GP", 1)
  settle(mock, 4)
  check(not (SHELL.panel(1).vs.chart.events), "NVDA GP has no ANT flags")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- FA
local function conceptFixture(mock)
  -- FY and quarterly rows for any company, scaled by its CIK
  local function rowsFor(base, flow)
    local out = {}
    local function add(start, e, v, fp, form, filed, fy)
      out[#out + 1] = {start = start, ["end"] = e, val = v, fy = fy, fp = fp, form = form, filed = filed, accn = "a-" .. e}
    end
    if flow then
      add("2024-01-29", "2025-01-26", base * 100, "FY", "10-K", "2025-02-26", 2025)
      add("2025-01-27", "2025-04-27", base * 20, "Q1", "10-Q", "2025-05-28", 2026)
      add("2025-01-27", "2025-07-27", base * 45, "Q2", "10-Q", "2025-08-27", 2026)
      add("2025-04-28", "2025-07-27", base * 25, "Q2", "10-Q", "2025-08-27", 2026)
      add("2025-01-27", "2025-10-26", base * 72, "Q3", "10-Q", "2025-11-20", 2026)
      add("2025-07-28", "2025-10-26", base * 27, "Q3", "10-Q", "2025-11-20", 2026)
      add("2025-01-27", "2026-01-25", base * 130, "FY", "10-K", "2026-02-26", 2026)
    else
      add(nil, "2025-01-26", base * 200, "FY", "10-K", "2025-02-26", 2025)
      add(nil, "2026-01-25", base * 300, "FY", "10-K", "2026-02-26", 2026)
    end
    return out
  end
  local function conc(tag, base, flow)
    return function(req)
      local cik = tonumber(req.path:match("CIK(%d+)")) or 1
      return {cik = cik, tag = tag, units = {USD = rowsFor((cik % 7 + 1) * base, flow)}}
    end
  end
  local function front(pattern, data) table.insert(mock.net.fixtures, 1, {source = "sec-data", pattern = pattern, data = data}) end
  front("/us%-gaap/Revenues%.json$", conc("Revenues", 1e8, true))
  front("/us%-gaap/NetIncomeLoss%.json$", conc("NetIncomeLoss", 2e7, true))
  front("/us%-gaap/Assets%.json$", conc("Assets", 1e8, false))
  front("/us%-gaap/EarningsPerShareDiluted%.json$", function()
    return {cik = 1, tag = "EarningsPerShareDiluted", units = {["USD/shares"] = {
      {start = "2024-01-29", ["end"] = "2025-01-26", val = 2.5, fy = 2025, fp = "FY", form = "10-K", filed = "2025-02-26", accn = "x"},
      {start = "2025-01-27", ["end"] = "2026-01-25", val = 3.2, fy = 2026, fp = "FY", form = "10-K", filed = "2026-02-26", accn = "y"}}}}
  end)
end

do
  local wum, mock, ns = boot()
  conceptFixture(mock)
  local SHELL = ns.SHELL
  open(mock)
  SHELL.exec("NVDA US Equity FA Q", 1)
  settle(mock, 16)
  local p = SHELL.panel(1)
  check(has(mock, "Revenue") and has(mock, "Net income") and has(mock, "EPS (diluted)"), "the row labels")
  check(has(mock, "QUARTER ENDED"), "quarterly columns")
  local F = ns.NET.sec.factsCache[1045810] and ns.NET.sec.factsCache[1045810].F
  check(F ~= nil, "the facts are loaded and cached")
  local model = ns.FN.fund.faModel(F, "Q")
  check(#model.cols == 4, "four quarters (Q1, Q2, Q3 and the derived Q4): " .. #model.cols)
  local last = model.cols[#model.cols]
  local scale = (1045810 % 7 + 1) * 1e8
  check(last.endDate == "2026-01-25" and math.abs(last.vals.revenue - scale * 58) < 1,
    "Q4 revenue is the year less nine months: " .. tostring(last.vals.revenue))
  check(last.cells.revenue.derived, "and says it is derived")
  check(model.cols[1].vals.revenue == scale * 20, "Q1 as filed")
  local tip = ns.FN.fund.cellTip(nil, model.rows[1], model.cols[1])
  check(tip:find("as filed: 10-Q filed 2025-05-28", 1, true) and tip:find("FY2026 Q1", 1, true),
    "the as-filed tooltip: " .. tostring(tip))
  check(model.cols[#model.cols].vals.netMargin ~= nil, "computed margin")
  check(clickId(mock, "p1.fa.A"), "the annual chip")
  check(p.res.text == "NVDA US Equity FA A", "the command is rewritten: " .. p.res.text)
  settle(mock, 6)
  check(has(mock, "FISCAL YEAR ENDED"), "annual columns")
  local fy = ns.FN.fund.faModel(F, "A")
  check(#fy.cols == 2 and math.abs(fy.cols[2].vals.revenue - scale * 130) < 1, "annual revenue is the FY value")
  check(math.abs(fy.cols[2].vals.revGrowth - 30) < 1e-6, "growth against the year before: " .. tostring(fy.cols[2].vals.revGrowth))
  check(clickId(mock, "fa.1.row.netIncome"), "click the net income row")
  check(p.vs.pick == "netIncome", "it is charted")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- FA without contact
do
  local wum, mock, ns = boot()
  mock.net.sourceState["sec-data"], mock.net.sourceState["sec-files"] = "needs-contact", "needs-contact"
  open(mock)
  ns.SHELL.exec("NVDA US Equity FA", 1)
  settle(mock)
  check(has(mock, "needs your contact"), "FA says the contact is needed")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- the filing links: EDGAR's Atom feed
-- The feed as core decodes it, made from the submissions fixture. Without dateb it lists only filings from Aug 2026 on
-- (so the 10-K of Feb 2026 needs a fetch on click); with dateb, the filings of that day and older.
local SUBM = {{"10-Q", "2026-11-20", "0001045810-26-000100"}, {"8-K", "2026-11-01", "0001045810-26-000080"},
  {"10-Q", "2026-08-28", "0001045810-26-000050"}, {"10-K", "2026-02-26", "0001045810-26-000010"}}
local function feedFixture(mock)
  table.insert(mock.net.fixtures, 1, {source = "sec-files", pattern = "browse%-edgar", data = function(req)
    local q = req.query or {}
    local items = {}
    for _, f in ipairs(SUBM) do
      local d = f[2]:gsub("-", "")
      local okDate
      if q.dateb then okDate = d <= q.dateb else okDate = d >= "20260801" end
      if okDate and (not q.type or f[1]:sub(1, #q.type) == q.type) then
        local flat = f[3]:gsub("-", "")
        items[#items + 1] = {title = f[1] .. "  - filing", published = 0,
          link = ("https://www.sec.gov/Archives/edgar/data/1045810/%s/%s-index.htm"):format(flat, f[3])}
      end
    end
    items[#items + 1] = {title = "not a filing", link = "https://www.sec.gov/cgi-bin/browse-edgar?action=getcompany"}
    return {title = "NVIDIA CORP (0001045810)", items = items}
  end})
end
local function feedRequests(mock)
  local out = {}
  for _, r in ipairs(mock.net.requests) do
    if r.source == "sec-files" and r.path == "/cgi-bin/browse-edgar" then out[#out + 1] = r end
  end
  return out
end

do
  local wum, mock, ns = boot()
  local SEC = ns.NET.sec
  -- the parser: ids from the items, or from res.linkIds by URL; links that are no index page are skipped
  local u1 = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000100/0001045810-26-000100-index.htm"
  local u2 = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000080/0001045810-26-000080-index.html"
  local u3 = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000101/0001045810-26-000101-index.htm"
  local m, n = SEC.parseFilingFeed({items = {{title = "10-Q  - Quarterly report", link = u1, linkId = 7},
    {title = "8-K  - Current report", link = u2, linkId = 0}, {title = "x", link = "https://www.sec.gov/", linkId = 9},
    {title = "no id", link = u3}}}, {[u2] = 12})
  check(n == 2 and m["0001045810-26-000100"].linkId == 7 and m["0001045810-26-000100"].form == "10-Q",
    "the item's own link id, and the form from the title")
  check(m["0001045810-26-000080"] and m["0001045810-26-000080"].linkId == 12, "an id from res.linkIds by URL")
  check(m["0001045810-26-000101"] == nil, "an entry without an id is left out")
  check(SEC.parseFilingFeed(nil) == nil and SEC.parseFilingFeed({}) == nil, "a bad answer gives nil")
  check(SEC.accessionOf(u1) == "0001045810-26-000100" and SEC.accessionOf("https://x/y.htm") == nil, "accessionOf")
  -- the query stays inside the registry's patterns
  local q = SEC.feedQuery(1045810, {form = "10-K", before = "2026-02-26", count = 30})
  check(q.action == "getcompany" and q.CIK == "0001045810" and q.type == "10-K" and q.dateb == "20260226"
    and q.count == "40" and q.output == "atom" and q.owner == "include", "the feed query")
  check(SEC.feedQuery(1, {form = "DEF 14A", count = 500}).type == nil and SEC.feedQuery(1, {count = 500}).count == "100",
    "a form with a space is left out (EDGAR's pattern), and count is capped at 100")
  check(SEC.feedQuery(1, {before = "soon"}).dateb == nil, "a bad date is left out")
end

---------------------------------------------------------------- CF: filings, filter, open
do
  local wum, mock, ns = boot()
  feedFixture(mock)
  local opened = {}
  wum.net.openLink = function(id) opened[#opened + 1] = id return true end
  open(mock)
  ns.SHELL.exec("NVDA US Equity CF", 1)
  settle(mock)
  local p = ns.SHELL.panel(1)
  check(has(mock, "DESCRIPTION") and has(mock, "10-K"), "the filings list")
  local reqs = feedRequests(mock)
  check(#reqs == 1 and reqs[1].query.count == "100" and reqs[1].query.type == nil and reqs[1].decode == "rss",
    "CF prefetches the Atom feed for its list: " .. #reqs)
  check(ns.FN.fund.links["0001045810-26-000100"] ~= nil, "the feed's link ids are kept by accession")
  check(clickId(mock, "cf.1.1"), "click the first filing")
  local want = ns.FN.fund.links["0001045810-26-000100"].linkId
  check(#opened == 1 and opened[1] == want and mock.net.links[want]:find("0001045810-26-000100-index.htm", 1, true),
    "openLink got the minted id of that filing's index page: " .. tostring(opened[1]))
  -- the 10-K (Feb 2026) is older than the prefetched feed: the click fetches the feed from its date, then opens it
  check(ns.FN.fund.links["0001045810-26-000010"] == nil, "the old 10-K has no link yet")
  check(clickId(mock, "cf.1.4"), "click the old 10-K")
  settle(mock, 4)
  reqs = feedRequests(mock)
  local last = reqs[#reqs]
  check(last.query.type == "10-K" and last.query.dateb == "20260226" and last.query.count == "10",
    "the click asked for that filing's date and form")
  check(#opened == 2 and mock.net.links[opened[2]]:find("0001045810-26-000010-index.htm", 1, true),
    "and opened it when the answer came")
  -- core refusing (the click window is over): the toast asks for another click
  wum.net.openLink = function() return nil, "gesture" end
  ns.FN.fund.links["0001045810-26-000010"] = nil
  check(clickId(mock, "cf.1.4"), "click again")
  mock.frames(3)
  local toasts = ns.SHELL.toasts()
  check(#toasts >= 1 and tostring(toasts[#toasts].text):find("click the filing again", 1, true),
    "the link came too late for the click: " .. tostring(toasts[#toasts] and toasts[#toasts].text))
  wum.net.openLink = function(id) opened[#opened + 1] = id return true end
  check(clickId(mock, "cf.1.4") and #opened == 3, "the next click opens it")
  ns.SHELL.exec("NVDA US Equity CF 10-K", 1)
  settle(mock, 6)
  check(p.opts.form == "10-K", "the form argument")
  reqs = feedRequests(mock)
  check(reqs[#reqs].query.type == "10-K", "the 10-K list prefetches the 10-K feed")
  check(clickId(mock, "p1.cf.8-K"), "the 8-K chip")
  check(p.res.text == "NVDA US Equity CF 8-K", "the chip rewrites the command: " .. p.res.text)
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- CF when the feed is refused: nothing opens, a toast
do
  local wum, mock, ns = boot()
  table.insert(mock.net.fixtures, 1, {source = "sec-files", pattern = "browse%-edgar", data = function()
    return nil, {ok = false, error = "blocked", status = 403}
  end})
  local opened
  wum.net.openLink = function(id) opened = id return true end
  open(mock)
  ns.SHELL.exec("NVDA US Equity CF", 1)
  settle(mock)
  check(clickId(mock, "cf.1.1"), "click a filing")
  mock.frames(3)
  local toasts = ns.SHELL.toasts()
  check(opened == nil and #toasts >= 1, "nothing opens without a link id")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- CF: DEF 14A rows match the DEF14A chip
do
  local wum, mock, ns = boot()
  feedFixture(mock)
  open(mock)
  local orig = ns.NET.sec.fetchFilings
  ns.NET.sec.fetchFilings = function(cik, cb, o)
    orig(cik, function(r, e)
      if r then r.filings[#r.filings + 1] = {form = "DEF 14A", date = "2026-05-01", title = "proxy", url = "x"} end
      cb(r, e)
    end, o)
  end
  ns.SHELL.exec("NVDA US Equity CF DEF14A", 1)
  settle(mock)
  check(has(mock, "DEF 14A") and has(mock, "proxy"), "the proxy is listed under DEF14A")
  local reqs = feedRequests(mock)
  check(#reqs >= 1 and reqs[#reqs].query.type == nil, "no type for EDGAR when the form has a space")
  ns.NET.sec.fetchFilings = orig
end

---------------------------------------------------------------- CF for ANT with no contact: the bundled filings
do
  local wum, mock, ns = boot()
  mock.net.sourceState["sec-data"], mock.net.sourceState["sec-files"] = "needs-contact", "needs-contact"
  open(mock)
  ns.SHELL.exec("ANT US Equity CF", 1)
  settle(mock)
  check(has(mock, "424B4") and has(mock, "S-1") and has(mock, "2026-11-19"), "S-1 and 424B4 from the bundle")
  check(has(mock, "needs your contact"), "and the reason the live list is missing")
end

---------------------------------------------------------------- PEER and RV
do
  local wum, mock, ns = boot()
  conceptFixture(mock)
  allTickers(mock)
  open(mock)
  local SHELL, MODEL = ns.SHELL, ns.MODEL
  SHELL.exec("NVDA US Equity PEER", 1)
  for _, t in ipairs{"NVDA", "AMD", "AVGO", "INTC", "TSM", "QCOM", "ARM", "MU"} do
    local s = ns.CMD.parse(t .. " US Equity", {}).sec
    MODEL.putQuote(s.sym, {last = 100 + #t, prev = 99, mcap = 3e11 + #t * 1e9, name = t .. " Inc"}, "yahoo", os.time())
  end
  settle(mock, 40)
  local rows = ns.FN.fund.peerRows(SHELL.panel(1))
  check(#rows == 8, "NVDA and seven peers (" .. #rows .. ")")
  local loaded = 0
  for _, r in ipairs(rows) do
    if r.m then loaded = loaded + 1 end
  end
  check(loaded >= 5, "SEC metrics for at least 5 (" .. loaded .. ")")
  for _, r in ipairs(rows) do
    if r.t == "TSM" or r.t == "ARM" then check(r.m == nil and r.loaded, r.t .. " is a foreign filer: n/a") end
  end
  check(has(mock, "PEER MEDIAN") and has(mock, "n/a"), "median row and n/a cells")
  check(has(mock, "AMD") and has(mock, "AVGO") and has(mock, "MU"), "peer names")
  local with = 0
  for _, r in ipairs(rows) do
    if r.ps then with = with + 1 end
  end
  check(with >= 5, "P/S on at least 5 rows (" .. with .. ")")
  SHELL.exec("NVDA US Equity RV", 1)
  settle(mock, 40)
  check(has(mock, "Z-SCORE"), "z-score table")
  check(has(mock, "Peer set") and has(mock, "P/S"), "the scatter legend and axis")
  check(SHELL.panel(1).vs.geo ~= nil, "scatter geometry exists")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- PEER without contact; no peer set
do
  local wum, mock, ns = boot()
  mock.net.sourceState["sec-data"], mock.net.sourceState["sec-files"] = "needs-contact", "needs-contact"
  open(mock)
  ns.SHELL.exec("NVDA US Equity PEER", 1)
  settle(mock, 6)
  check(has(mock, "needs your contact"), "PEER explains the missing contact")
  ns.SHELL.exec("NVDA US Equity RV", 1)
  settle(mock, 6)
  check(has(mock, "No scatter until the SEC answers") and not has(mock, "loading peer filings"),
    "RV says why there is no scatter, not that it is loading")
  ns.SHELL.exec("AAPL US Equity PEER", 1)
  settle(mock, 4)
  check(has(mock, "No peer set bundled"), "no peer set for AAPL")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- the frame cost with the views
do
  local wum, mock, ns = boot()
  conceptFixture(mock)
  open(mock)
  ns.SHELL.exec("NVDA US Equity DES", 1)
  ns.SHELL.exec("NVDA US Equity FA", 2)
  ns.SHELL.exec("NVDA US Equity CF", 3)
  ns.SHELL.exec("NVDA US Equity PEER", 4)
  settle(mock, 30)
  local worst = 0
  for _ = 1, 20 do
    mock.frame(0.016)
    worst = math.max(worst, mock.instructionCount or 0)
  end
  print("     4 company views frame: " .. worst .. " instructions")
  check(worst < 400000, "under the callback limit (" .. worst .. ")")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

T.finish("test_fn_fund")
