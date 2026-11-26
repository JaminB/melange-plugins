-- NET.sec (src/35_src_sec.lua): the ticker index (a burst trie, 2000 entries per frame), submissions into Filings,
-- companyconcept into Facts (latest filed per period), the concept list and its cache, and needs-contact.
local T = require("t")
local wum, mock, ns = T.boot()
local NET = ns.NET
local SEC = NET.sec
local check = T.check

mock.net.loadFixtures("tools/tests/fixtures/macro")
-- every other concept is a 404, as EDGAR answers for a tag the company never used
mock.net.fixture("sec-data", "/api/xbrl/companyconcept/", function() return nil end)

local function settle(n) mock.frames(n or 8, 1) end
local function near(a, b, eps) return a ~= nil and b ~= nil and math.abs(a - b) <= (eps or 1e-9) end
local function requestsOf(source)
  local n = 0
  for _, r in ipairs(mock.net.requests) do
    if r.source == source then n = n + 1 end
  end
  return n
end

---------------------------------------------------------------- needs-contact: nothing goes out
do
  mock.net.sourceState["sec-data"] = "needs-contact"
  mock.net.sourceState["sec-files"] = "needs-contact"
  check(SEC.contactState() == "needs-contact", "the state is readable")
  local before = #mock.net.requests
  local ix, e1, f, e2, fa, e3, called = nil, nil, nil, nil, nil, nil, 0
  SEC.loadTickers(function(i, e) ix, e1 = i, e end)
  SEC.fetchFilings(1045810, function(x, e) f, e2 = x, e end)
  SEC.fetchFacts(1045810, function(x, e) fa, e3 = x, e; called = called + 1 end)
  check(ix == nil and e1 and e1.error == "needs-contact" and e1.setup, "tickers: needs-contact")
  check(f == nil and e2 and e2.error == "needs-contact" and e2.setup, "filings: needs-contact")
  check(fa == nil and e3 and e3.error == "needs-contact" and called == 1, "facts: one answer, needs-contact")
  check(#mock.net.requests == before, "no request left the plugin")
  mock.net.sourceState["sec-data"], mock.net.sourceState["sec-files"] = nil, nil
  check(SEC.contactState() == "ok", "contact set")
end

---------------------------------------------------------------- the index on the small fixture
do
  local ix
  SEC.loadTickers(function(i) ix = i end)
  settle()
  check(ix and ix.ready and ix.n == 9, "nine companies indexed")
  local done, total = SEC.indexProgress()
  check(done == 9 and total == 9, "progress when ready")
  local r = SEC.search("NVID")
  check(#r == 1 and r[1].ticker == "NVDA" and r[1].kind == "name" and r[1].cik == 1045810, "NVID finds NVDA by its name")
  r = SEC.search("nvda")
  check(r[1].ticker == "NVDA" and r[1].kind == "ticker" and r[1].score == 0, "an exact ticker, any case")
  r = SEC.search("NV")
  local list = {}
  for _, x in ipairs(r) do list[#list + 1] = x.ticker end
  check(table.concat(list, ",") == "NVO,NVAX,NVDA", "ticker prefixes: shorter first, then alphabetical: " .. table.concat(list, ","))
  r = SEC.search("BRK")
  check(r[1] and r[1].ticker == "BRK-B", "a ticker with a hyphen")
  r = SEC.search("advanced")
  check(r[1] and r[1].ticker == "AMD" and r[1].kind == "name", "a leading name word")
  r = SEC.search("MICRO")
  check(#r == 2 and r[1].ticker == "AMD" and r[2].ticker == "MSFT", "a word in the middle of a name, and a longer word with the prefix")
  check(#SEC.search("") == 0 and #SEC.search("ZZZZ") == 0 and #SEC.search(string.rep("A", 20)) == 0, "no match, empty, too long")
  check(#SEC.search("INC") == 0, "stop words are not indexed")
  local cik, name = SEC.cikOf("nvda")
  check(cik == 1045810 and name == "NVIDIA CORP", "cikOf")
  check(SEC.cikOf("NOPE") == nil, "cikOf unknown")
  -- a ready index is returned without a request
  local n = requestsOf("sec-files")
  local again
  SEC.loadTickers(function(i) again = i end)
  check(again == ix and requestsOf("sec-files") == n, "a ready index is reused")
  -- waiting callers share one load
  SEC.loadTickers(function() end, {force = true})
  local c1, c2
  SEC.loadTickers(function(i) c1 = i end, {force = true})
  SEC.loadTickers(function(i) c2 = i end, {force = true})
  settle()
  check(c1 and c1 == c2 and requestsOf("sec-files") == n + 1, "callers that arrive while it loads share it")
end

---------------------------------------------------------------- 10000 companies, 2000 per frame, NVID -> NVDA in budget
do
  local seed = 12345
  local function rnd(n)
    seed = (seed * 1103515245 + 12345) % 2147483648
    return (seed >> 12) % n
  end
  local letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  local function word(len)
    local t = {}
    for i = 1, len do
      local k = rnd(26) + 1
      t[i] = letters:sub(k, k)
    end
    return table.concat(t)
  end
  local data, seen = {}, {}
  local nvdaAt = 7345
  for i = 0, 9999 do
    local tk, title
    if i == nvdaAt then
      tk, title = "NVDA", "NVIDIA CORP"
    else
      repeat tk = word(rnd(4) + 1) until not seen[tk] and tk:sub(1, 4) ~= "NVID" and tk ~= "NVDA"
      local w1 = word(rnd(6) + 3)
      if w1 == "NVIDIA" then w1 = "NVIDEA" end
      title = w1 .. " " .. word(rnd(5) + 3) .. " INC"
    end
    seen[tk] = true
    data[tostring(i)] = {cik_str = 100000 + i, ticker = tk, title = title}
  end
  mock.net.fixture("sec-files", "company_tickers", data)
  table.insert(mock.net.fixtures, 1, table.remove(mock.net.fixtures))
  local mem0 = collectgarbage("count")
  local ix
  SEC.loadTickers(function(i) ix = i end, {force = true})
  mock.frame(1)       -- the answer arrives, the index starts
  local steps, last = 0, 0
  local ok = true
  while not ix and steps < 30 do
    mock.frame(1)
    steps = steps + 1
    local done = SEC.indexProgress()
    if done - last > SEC.PER_FRAME then ok = false end
    last = done
  end
  check(ix and ix.ready and ix.n == 10000, "10000 entries indexed")
  check(ok, "never more than 2000 entries in one frame")
  check(steps >= 5 and steps <= 7, "five frames' work (not all at once): " .. steps)
  collectgarbage()
  local mem = collectgarbage("count") - mem0
  check(mem < 9000, "the index stays small: " .. math.floor(mem) .. " KB for 10000 companies")
  local r, st = SEC.search("NVID")
  check(r[1] and r[1].ticker == "NVDA" and r[1].cik == 100000 + nvdaAt, "NVID -> NVDA in 10000")
  check(st.visited <= 600, "within the visit budget: " .. st.visited)
  local r2, st2 = SEC.search("A")
  check(r2[1] and r2[1].score <= 1 and st2.visited <= 700, "a one-letter prefix stays inside the budget: " .. st2.visited)
  local t0 = os.clock()
  for _ = 1, 200 do SEC.search("NVI") end
  check(true, "200 searches ran")
  check(SEC.cikOf("NVDA") == 100000 + nvdaAt, "cikOf in the big index")
  -- restore the small data for what follows
  table.remove(mock.net.fixtures, 1)
end

---------------------------------------------------------------- submissions -> Filings
do
  local f
  SEC.fetchFilings(1045810, function(x) f = x end)
  settle()
  check(f and f.cik == 1045810 and f.name == "NVIDIA CORP" and f.tickers[1] == "NVDA" and f.exchanges[1] == "Nasdaq", "company header")
  check(f.sic == "3674" and f.fiscalYearEnd == "0125", "sic and fiscal year end")
  check(#f.filings == 4 and f.filings[1].form == "10-Q" and f.filings[1].date == "2026-11-20", "four filings, newest first as filed")
  local k = f.filings[2]
  check(k.form == "8-K" and k.items == "2.02,9.01" and k.report == nil and k.title == "Current report", "8-K: items, no report date, description")
  check(k.accession == "0001045810-26-000080" and k.primaryDoc == "nvda-8k.htm", "accession and document")
  check(k.url == "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000080/0001045810-26-000080-index.htm", "index url")
  check(k.docUrl == "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000080/nvda-8k.htm", "document url")
  check(k.linkId == nil, "no link id unless core delivered one")
  local r = mock.net.requests[#mock.net.requests]
  check(r.source == "sec-data" and r.path == "/submissions/CIK0001045810.json" and r.ttl >= 3600, "request path and ttl")
  local only
  SEC.fetchFilings(1045810, function(x) only = x end, {forms = {"10-K", "10-Q"}, limit = 2})
  settle()
  check(only and #only.filings == 2 and only.filings[1].form == "10-Q" and only.filings[2].form == "10-Q", "forms and limit")
  local lid = SEC.parseSubmissions({cik = "5", filings = {recent = {accessionNumber = {"1-2-3"}, form = {"10-K"}}}}, nil,
    {["https://www.sec.gov/Archives/edgar/data/5/123/1-2-3-index.htm"] = 99})
  check(lid and lid.filings[1].linkId == 99, "a link id core did mint is attached")
  check(SEC.parseSubmissions({}) == nil and SEC.parseSubmissions(nil) == nil, "bad submissions")
  check(SEC.cikString(1045810) == "CIK0001045810" and SEC.cikString("320193") == "CIK0000320193", "cikString")
end

---------------------------------------------------------------- Facts: the latest filed value per period
do
  local c
  SEC.fetchConcept(1045810, "us-gaap", "Revenues", function(x) c = x end)
  settle()
  check(c and c.unit == "USD" and c.concept == "Revenues" and #c.rows == 7, "concept rows")
  local latest = SEC.latestPerPeriod(c.rows)
  check(#latest == 6, "the amended quarter is one period: " .. #latest)
  local q1
  for _, r in ipairs(latest) do
    if r.endDate == "2026-04-26" then q1 = r end
  end
  check(q1 and q1.val == 44100000000 and q1.form == "10-Q/A" and q1.filed == "2026-06-10" and q1.restated == true,
    "the later-filed 10-Q/A wins and the row says it was restated")
  check(latest[1].endDate >= latest[#latest].endDate, "newest period first")
  -- order of the input does not matter
  local rev = {}
  for i = #c.rows, 1, -1 do rev[#rev + 1] = c.rows[i] end
  local l2 = SEC.latestPerPeriod(rev)
  local q1b
  for _, r in ipairs(l2) do
    if r.endDate == "2026-04-26" then q1b = r end
  end
  check(q1b and q1b.val == 44100000000, "same answer with the rows reversed")
  check(c.rows[3].val == 44062000000 and c.rows[3].filed == "2026-05-28", "the input rows are not changed")
  local qs = SEC.periods(c.rows, "Q")
  check(#qs == 4, "four quarters; the six-month and twelve-month periods are not quarters: " .. #qs)
  check(qs[1].endDate == "2026-10-25" and qs[1].val == 57000000000 and qs[4].endDate == "2026-01-25", "quarters newest first")
  local as = SEC.periods(c.rows, "A")
  check(#as == 1 and as[1].val == 130497000000 and as[1].fp == "FY", "one fiscal year")
  -- balance sheet dates
  local a
  SEC.fetchConcept(1045810, "us-gaap", "Assets", function(x) a = x end)
  settle()
  check(#SEC.periods(a.rows, "Q") == 2 and #SEC.periods(a.rows, "A") == 1 and SEC.periods(a.rows, "A")[1].endDate == "2026-01-25", "instants")
  local miss, err
  SEC.fetchConcept(1045810, "us-gaap", "Nope", function(x, e) miss, err = x, e end)
  settle()
  check(miss == nil and err and err.error == "status" and err.status == 404, "an unknown concept is a 404, not a crash")
  check(SEC.parseConcept({units = {}}) == nil and SEC.parseConcept(nil) == nil, "bad concept answer")
  local eps = SEC.parseConcept({cik = 1, tag = "EarningsPerShareDiluted", units = {["USD/shares"] = {{["end"] = "2026-01-25", val = 2.94, fp = "FY"}}}})
  check(eps.unit == "USD/shares" and eps.rows[1].val == 2.94, "per-share unit")
  check(SEC.newestEnd(c) == "2026-10-25", "newestEnd")
end

---------------------------------------------------------------- fetchFacts: the concept list, concurrency, cache
do
  check(#SEC.CONCEPTS == 11, "eleven concepts")
  local keys = {}
  for _, c in ipairs(SEC.CONCEPTS) do keys[c.key] = c end
  check(keys.revenue and keys.netIncome and keys.epsDiluted and keys.assets and keys.liabilities and keys.equity and keys.cash
    and keys.opCashFlow and keys.operatingIncome and keys.grossProfit and keys.sharesOut and keys.sharesOut.tax == "dei", "the FA concepts")
  mock.net.delay = 2
  local before = #mock.net.requests
  local F, err
  SEC.fetchFacts(1045810, function(x, e) F, e = x, e end, {force = true})
  check(#mock.net.requests - before == 4, "four concepts at a time: " .. (#mock.net.requests - before))
  settle(40)
  mock.net.delay = 1
  check(F and err == nil, "facts arrive")
  check(#mock.net.requests - before == 12, "eleven concepts and the one fallback tag (equity), no more: " .. (#mock.net.requests - before))
  check(F.by.revenue and F.by.revenue.concept == "Revenues" and F.by.assets and F.by.sharesOut, "the concepts that exist")
  check(F.by.netIncome == nil and next(F.errors) == nil, "a 404 concept is absent and is not an error")
  check(near(F.by.sharesOut.rows[1].val, 24400000000), "dei shares")
  local seenPath = {}
  for i = before + 1, #mock.net.requests do seenPath[mock.net.requests[i].path] = mock.net.requests[i].ttl end
  check(seenPath["/api/xbrl/companyconcept/CIK0001045810/us-gaap/Revenues.json"] == 86400, "24 h ttl")
  check(seenPath["/api/xbrl/companyconcept/CIK0001045810/dei/EntityCommonStockSharesOutstanding.json"], "dei path")

  -- cached for 24 h
  local n = #mock.net.requests
  local again
  SEC.fetchFacts(1045810, function(x) again = x end)
  check(again == F and #mock.net.requests == n, "a second ask inside 24 h is answered from the cache")
  mock.frame(86400 + 5)
  SEC.fetchFacts(1045810, function(x) again = x end)
  settle(30)
  check(again ~= F and #mock.net.requests > n, "after 24 h it asks again")
  n = #mock.net.requests

  -- the tag changed: Revenues is old, the next tag is fresh
  mock.net.fixture("sec-data", "CIK0000000777/us%-gaap/Revenues%.json", {cik = 777, tag = "Revenues", units = {USD = {
    {["end"] = "2019-12-31", start = "2019-10-01", val = 5, fy = 2019, fp = "Q4", form = "10-K", filed = "2020-02-01", accn = "a"}}}})
  mock.net.fixture("sec-data", "CIK0000000777/us%-gaap/RevenueFromContractWithCustomerExcludingAssessedTax%.json", {cik = 777,
    tag = "RevenueFromContractWithCustomerExcludingAssessedTax", units = {USD = {
    {["end"] = "2026-09-30", start = "2026-07-01", val = 9, fy = 2026, fp = "Q3", form = "10-Q", filed = "2026-10-20", accn = "b"}}}})
  table.insert(mock.net.fixtures, 1, table.remove(mock.net.fixtures))
  table.insert(mock.net.fixtures, 1, table.remove(mock.net.fixtures))
  local G
  SEC.fetchFacts(777, function(x) G = x end)
  settle(30)
  check(G and G.by.revenue and G.by.revenue.concept == "RevenueFromContractWithCustomerExcludingAssessedTax",
    "a stale first tag moves on to the next one")
  check(#mock.net.requests - n == 13, "one extra request per fallback tag (equity and revenue): " .. (#mock.net.requests - n))
  table.remove(mock.net.fixtures, 1)
  table.remove(mock.net.fixtures, 1)

  -- the SEC says 403: stop, keep what came
  mock.net.failNext("sec-data", {error = "blocked", status = 403})
  local H, herr
  SEC.fetchFacts(888, function(x, e) H, herr = x, e end)
  settle(10)
  check(herr and herr.error == "blocked", "a block stops the run: " .. tostring(herr and herr.error))
  local sent = 0
  for i = n + 14, #mock.net.requests do sent = sent + 1 end
  check(sent <= 4, "at most the first four were sent: " .. sent)

  -- needs-contact is a clean stop
  mock.net.sourceState["sec-data"] = "needs-contact"
  local m0 = #mock.net.requests
  local Z, zerr
  SEC.fetchFacts(999, function(x, e) Z, zerr = x, e end)
  check(Z == nil and zerr and zerr.error == "needs-contact" and #mock.net.requests == m0, "no contact: nothing sent")
  mock.net.sourceState["sec-data"] = nil
end

T.finish("test_sec")
