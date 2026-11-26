-- NET.sec (src/35_src_sec.lua): SEC EDGAR through the two registry sources sec-files (the ticker list) and sec-data
-- (submissions and company facts). Both need the player's contact in the core modal (SRC <GO> opens it); until it is set
-- every call answers {error = "needs-contact", setup = true} and nothing goes out.
--
--   NET.sec.contactState()               -> "ok" | "needs-contact" | ... (core's state for sec-data)
--   NET.sec.loadTickers(cb)              company_tickers.json into a prefix index, 2000 entries per frame: cb(index|nil, err)
--   NET.sec.search(prefix, opts)         -> {{ticker, cik, name, kind, score}, ...}, stats   (NVID finds NVDA by its name)
--   NET.sec.cikOf(ticker)                -> cik (number), name
--   NET.sec.fetchFilings(cik, cb, opts)  submissions into Filing rows: cb({cik, name, ..., filings = {...}} | nil, err)
--   NET.sec.fetchFacts(cik, cb, opts)    companyconcept for the FA concept list, cached 24 h: cb(F | nil, err)
--                                        F = {cik, at, by = {revenue = Facts, ...}, errors = {key = res}}
--   NET.sec.periods(rows, kind)          "Q" | "A": one row per period, the latest-filed value of each, newest first
--   NET.sec.fetchFilingLinks(cik, cb, opts)  the browse-edgar Atom feed (sec-files): cb({[accession] = link} | nil, err)
-- A Filing is {form, date, accession, primaryDoc, title, report, items, url (index page), docUrl, linkId}. linkId is
-- core's opaque id for NET openLink. Core mints ids only for links inside a decoded RSS/Atom item, so submissions
-- rows carry none; fetchFilingLinks reads the same filings from EDGAR's Atom feed, whose entry links are the filing
-- index pages, and the caller matches them by accession number.
do
  local SRC = NET.src
  local SEC = {}
  NET.sec = SEC
  local num, str = SRC.num, SRC.str

  SEC.PER_FRAME = 2000
  SEC.FACTS_TTL = 86400

  function SEC.contactState() return SRC.status("sec-data") end

  ---------------------------------------------------------------- the prefix index (a burst trie)
  -- Keys are upper-case tickers and the first words of company names. A node holds a flat list {key, idx, key, idx...}
  -- until it has BURST entries, then splits by the next character. That keeps 10000 companies in a few hundred
  -- tables (the mod has 16 MB). idx > 0 is a ticker key and idx < 0 a name-word key of entry |idx|.
  local BURST = 8
  local STOP = {INC = 1, CORP = 1, CO = 1, LTD = 1, THE = 1, CORPORATION = 1, COMPANY = 1, HOLDINGS = 1, HOLDING = 1,
    GROUP = 1, PLC = 1, LP = 1, LLC = 1, TRUST = 1, NV = 1, SA = 1, AG = 1, OF = 1, AND = 1, CLASS = 1, DE = 1}

  local insert
  local function burst(node, depth)
    node.k = {}
    local old = node.l
    node.l = {}
    for i = 1, #old, 2 do insert(node, old[i], old[i + 1], depth) end
  end

  insert = function(node, key, idx, depth)
    while node.k and depth < #key do
      local c = key:sub(depth + 1, depth + 1)
      local ch = node.k[c]
      if not ch then
        ch = {l = {}}
        node.k[c] = ch
      end
      node, depth = ch, depth + 1
    end
    local l = node.l
    l[#l + 1], l[#l + 2] = key, idx
    if not node.k and #l > 2 * BURST then burst(node, depth) end
  end

  local function sortedChars(k)
    local cs = {}
    for c in pairs(k) do cs[#cs + 1] = c end
    table.sort(cs)
    return cs
  end

  -- the entries of company_tickers.json in key order: a list of {ticker, cik, name} read lazily by position
  local function entryList(data)
    local keys, n = {}, 0
    if type(data) ~= "table" then return keys end
    if #data > 0 then
      for i = 1, #data do keys[i] = i end
      return keys, data
    end
    while data[tostring(n)] ~= nil do
      n = n + 1
      keys[n] = tostring(n - 1)
    end
    if n == 0 then
      local ks = {}
      for k in pairs(data) do ks[#ks + 1] = k end
      table.sort(ks, function(a, b)
        local x, y = tonumber(a), tonumber(b)
        if x and y then return x < y end
        return tostring(a) < tostring(b)
      end)
      return ks, data
    end
    return keys, data
  end

  -- Starts an index over a decoded company_tickers.json. Call SEC.indexStep until it returns true.
  function SEC.beginIndex(data)
    local keys, src = entryList(data)
    return {root = {l = {}}, tickers = {}, ciks = {}, names = {}, byTicker = {}, total = #keys, done = 0, keys = keys,
      src = src or data, n = 0}
  end

  local function addEntry(ix, ticker, cik, name)
    ticker = ticker:upper()
    if #ticker > 12 or ticker == "" or ix.byTicker[ticker] then return end
    local idx = ix.n + 1
    ix.n = idx
    ix.tickers[idx], ix.ciks[idx], ix.names[idx] = ticker, cik, name
    ix.byTicker[ticker] = idx
    insert(ix.root, ticker, idx, 0)
    local seen, words = {}, 0
    for w in name:upper():gmatch("[%w]+") do
      if #w >= 2 and not STOP[w] and not seen[w] and w ~= ticker then
        seen[w] = true
        insert(ix.root, w:sub(1, 12), -idx, 0)
        words = words + 1
        if words >= 4 then break end
      end
    end
  end

  -- Adds up to `per` more entries (default 2000). Returns true when the whole list is in.
  function SEC.indexStep(ix, per)
    per = per or SEC.PER_FRAME
    local stop = math.min(ix.total, ix.done + per)
    for i = ix.done + 1, stop do
      local e = ix.src[ix.keys[i]]
      if type(e) == "table" then
        local t, c = str(e.ticker), num(e.cik_str)
        if t and c then addEntry(ix, t, math.floor(c), str(e.title) or "") end
      end
    end
    ix.done = stop
    return ix.done >= ix.total
  end

  -- {ticker, cik, name, kind = "ticker" | "name", score}, stats = {visited}. `prefix` is matched against tickers and the
  -- leading words of names; opts = {limit = 8, budget = 600} (budget: entries and nodes looked at).
  function SEC.search(prefix, opts, ix)
    opts = opts or {}
    ix = ix or SEC.index
    local stats = {visited = 0}
    prefix = tostring(prefix or ""):upper():gsub("^%s+", ""):gsub("%s+$", "")
    if not ix or prefix == "" or #prefix > 12 then return {}, stats end
    local budget, limit = opts.budget or 600, opts.limit or 8
    local node, depth = ix.root, 0
    while depth < #prefix and node.k do
      node = node.k[prefix:sub(depth + 1, depth + 1)]
      depth = depth + 1
      stats.visited = stats.visited + 1
      if not node then return {}, stats end
    end
    local best = {}
    local function consider(key, idx)
      local entry = math.abs(idx)
      local isTicker = idx > 0
      local score
      if isTicker then score = key == prefix and 0 or 1 else score = key == prefix and 2 or 3 end
      local b = best[entry]
      if not b or score < b.score then
        best[entry] = {ticker = ix.tickers[entry], cik = ix.ciks[entry], name = ix.names[entry],
          kind = isTicker and "ticker" or "name", score = score, len = #ix.tickers[entry]}
      end
    end
    local function walk(nd)
      if stats.visited >= budget then return end
      stats.visited = stats.visited + 1
      local l = nd.l
      for i = 1, #l, 2 do
        stats.visited = stats.visited + 1
        if l[i]:sub(1, #prefix) == prefix then consider(l[i], l[i + 1]) end
      end
      if nd.k then
        for _, c in ipairs(sortedChars(nd.k)) do
          if stats.visited >= budget then return end
          walk(nd.k[c])
        end
      end
    end
    walk(node)
    local out = {}
    for _, b in pairs(best) do out[#out + 1] = b end
    table.sort(out, function(a, b)
      if a.score ~= b.score then return a.score < b.score end
      if a.len ~= b.len then return a.len < b.len end
      return a.ticker < b.ticker
    end)
    for i = #out, limit + 1, -1 do out[i] = nil end
    return out, stats
  end

  function SEC.cikOf(ticker, ix)
    ix = ix or SEC.index
    local i = ix and ix.byTicker[tostring(ticker):upper()]
    if not i then return nil end
    return ix.ciks[i], ix.names[i]
  end

  -- Loads sec-files company_tickers.json (core caches it 24 h) and indexes it over several frames. Callers that arrive
  -- while it loads wait for the same result; a ready index younger than a day is returned at once.
  local loading
  function SEC.loadTickers(cb, opts)
    if SEC.index and SEC.index.ready and not (opts and opts.force) and os.time() - SEC.index.at < 86400 then
      return cb(SEC.index)
    end
    if loading then
      loading[#loading + 1] = cb
      return
    end
    loading = {cb}
    local function finish(ix, err)
      local waiting = loading
      loading = nil
      for _, f in ipairs(waiting) do U.guard("sec.tickers", f)(ix, err) end
    end
    SRC.call("sec-files", {path = "/files/company_tickers.json", ttl = 86400}, function(res)
      if not res.ok then return finish(nil, res) end
      local ix = SEC.beginIndex(res.data)
      if ix.total == 0 then return finish(nil, {ok = false, error = "decode", message = "no tickers"}) end
      ix.at, ix.ready = res.fetchedAt or os.time(), false
      SEC.building = ix
      local function step()
        local done = SEC.indexStep(ix)
        if done then
          ix.ready, ix.keys, ix.src = true, nil, nil
          SEC.index, SEC.building = ix, nil
          finish(ix)
        else
          wum.timers.after(0.01, U.guard("sec.index", step))
        end
      end
      wum.timers.after(0.01, U.guard("sec.index", step))
    end)
  end

  function SEC.indexProgress()
    local ix = SEC.building
    if ix then return ix.done, ix.total end
    if SEC.index then return SEC.index.n, SEC.index.n end
    return 0, 0
  end

  ---------------------------------------------------------------- submissions -> Filings
  function SEC.cikString(cik) return ("CIK%010d"):format(math.floor(tonumber(cik) or 0)) end

  local function indexUrl(cik, acc)
    local flat = acc:gsub("-", "")
    return ("https://www.sec.gov/Archives/edgar/data/%d/%s/%s-index.htm"):format(cik, flat, acc)
  end

  local function docUrl(cik, acc, doc)
    local flat = acc:gsub("-", "")
    return ("https://www.sec.gov/Archives/edgar/data/%d/%s/%s"):format(cik, flat, doc)
  end

  local function nonEmpty(v)
    if type(v) == "string" and v ~= "" then return v end
    return nil
  end

  -- submissions json -> {cik, name, tickers, exchanges, sic, sicDescription, fiscalYearEnd, filings}
  function SEC.parseSubmissions(data, opts, linkIds)
    opts = opts or {}
    if type(data) ~= "table" then return nil end
    local cik = math.floor(num(data.cik) or 0)
    local rec = type(data.filings) == "table" and data.filings.recent
    if cik == 0 or type(rec) ~= "table" or type(rec.accessionNumber) ~= "table" then return nil end
    local want
    if opts.forms then
      want = {}
      for _, f in ipairs(opts.forms) do want[f] = true end
    end
    local out = {cik = cik, name = str(data.name), tickers = {}, exchanges = {}, sic = str(data.sic),
      sicDescription = str(data.sicDescription), fiscalYearEnd = str(data.fiscalYearEnd), filings = {}}
    local biz = type(data.addresses) == "table" and data.addresses.business
    if type(biz) == "table" then
      local city, region = str(biz.city), str(biz.stateOrCountryDescription) or str(biz.stateOrCountry)
      if city and region then out.hq = city .. ", " .. region elseif city or region then out.hq = city or region end
    end
    for _, t in ipairs(type(data.tickers) == "table" and data.tickers or {}) do
      if str(t) then out.tickers[#out.tickers + 1] = t end
    end
    for _, t in ipairs(type(data.exchanges) == "table" and data.exchanges or {}) do
      if str(t) then out.exchanges[#out.exchanges + 1] = t end
    end
    local limit = opts.limit or 120
    for i = 1, #rec.accessionNumber do
      local acc, form = str(rec.accessionNumber[i]), type(rec.form) == "table" and str(rec.form[i])
      if acc and form and (not want or want[form]) then
        local doc = type(rec.primaryDocument) == "table" and str(rec.primaryDocument[i]) or ""
        local url = indexUrl(cik, acc)
        out.filings[#out.filings + 1] = {
          form = form, date = type(rec.filingDate) == "table" and str(rec.filingDate[i]) or nil, accession = acc,
          primaryDoc = doc ~= "" and doc or nil,
          title = type(rec.primaryDocDescription) == "table" and str(rec.primaryDocDescription[i]) or form,
          report = type(rec.reportDate) == "table" and nonEmpty(rec.reportDate[i]) or nil,
          items = type(rec.items) == "table" and nonEmpty(rec.items[i]) or nil, url = url,
          docUrl = doc ~= "" and docUrl(cik, acc, doc) or nil, linkId = linkIds and linkIds[url] or nil}
        if #out.filings >= limit then break end
      end
    end
    return out
  end

  -- opts = {forms = {"10-K", "10-Q", "8-K"}, limit = 120}
  function SEC.fetchFilings(cik, cb, opts)
    SRC.call("sec-data", {path = "/submissions/" .. SEC.cikString(cik) .. ".json", ttl = 3600}, function(res)
      if not res.ok then return cb(nil, res) end
      local out = SEC.parseSubmissions(res.data, opts, res.linkIds)
      if not out then return cb(nil, {ok = false, error = "decode", message = "bad submissions answer"}) end
      out.fetchedAt = res.fetchedAt
      cb(out)
    end)
  end

  ---------------------------------------------------------------- filing links (browse-edgar Atom)
  local function accessionOf(url)
    return type(url) == "string" and url:match("/(%d%d%d%d%d%d%d%d%d%d%-%d%d%-%d%d%d%d%d%d)%-index%.html?$") or nil
  end
  SEC.accessionOf = accessionOf

  -- The decoded feed ({items = {{title, link, linkId, published}}}) -> {[accession] = {linkId, url, title, form,
  -- published}}. An entry's link is the filing index page; core fills its linkId (also in res.linkIds by URL).
  function SEC.parseFilingFeed(data, linkIds)
    if type(data) ~= "table" or type(data.items) ~= "table" then return nil end
    local out, n = {}, 0
    for _, it in ipairs(data.items) do
      if type(it) == "table" then
        local link = str(it.link)
        local acc = accessionOf(link)
        local id = num(it.linkId)
        if not id or id <= 0 then id = linkIds and num(linkIds[link]) or nil end
        if acc and id and id > 0 then
          local title = str(it.title)
          out[acc] = {linkId = math.floor(id), url = link, title = title, published = num(it.published),
            form = title and title:match("^(%S+)") or nil}
          n = n + 1
        end
      end
    end
    return out, n
  end

  local FEED_COUNTS = {10, 20, 40, 80, 100}   -- what the registry allows
  -- opts = {form = "10-K" (EDGAR matches it as a prefix), before = "2024-01-31" (that day and older), count = 40}
  function SEC.feedQuery(cik, opts)
    opts = opts or {}
    local count = 100
    for _, c in ipairs(FEED_COUNTS) do
      if c >= (opts.count or 40) then count = c break end
    end
    local q = {action = "getcompany", CIK = ("%010d"):format(math.floor(tonumber(cik) or 0)), owner = "include",
      count = tostring(count), output = "atom"}
    if type(opts.form) == "string" and opts.form:match("^[A-Z0-9/-]+$") and #opts.form <= 10 then q.type = opts.form end
    if type(opts.before) == "string" then
      local d = opts.before:gsub("-", "")
      if d:match("^%d%d%d%d%d%d%d%d$") then q.dateb = d end
    end
    return q
  end

  function SEC.fetchFilingLinks(cik, cb, opts)
    SRC.call("sec-files", {path = "/cgi-bin/browse-edgar", query = SEC.feedQuery(cik, opts), decode = "rss", ttl = 300},
      function(res)
        if not res.ok then return cb(nil, res) end
        local out = SEC.parseFilingFeed(res.data, res.linkIds)
        if not out then return cb(nil, {ok = false, error = "decode", message = "bad filing feed"}) end
        cb(out)
      end)
  end

  ---------------------------------------------------------------- companyconcept -> Facts
  -- The concepts FA reads (about 12 requests per company, each cached 24 h by core and by SEC.factsCache). `tags` are
  -- tried in order for companies that changed their tag; the first that has data in the last 400 days wins, else the
  -- one with the newest data.
  SEC.CONCEPTS = {
    {key = "revenue", tax = "us-gaap",
      tags = {"Revenues", "RevenueFromContractWithCustomerExcludingAssessedTax", "SalesRevenueNet"}},
    {key = "grossProfit", tax = "us-gaap", tags = {"GrossProfit"}},
    {key = "operatingIncome", tax = "us-gaap", tags = {"OperatingIncomeLoss"}},
    {key = "netIncome", tax = "us-gaap", tags = {"NetIncomeLoss"}},
    {key = "epsDiluted", tax = "us-gaap", tags = {"EarningsPerShareDiluted"}},
    {key = "assets", tax = "us-gaap", tags = {"Assets"}},
    {key = "liabilities", tax = "us-gaap", tags = {"Liabilities"}},
    {key = "equity", tax = "us-gaap",
      tags = {"StockholdersEquity", "StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest"}},
    {key = "cash", tax = "us-gaap", tags = {"CashAndCashEquivalentsAtCarryingValue"}},
    {key = "opCashFlow", tax = "us-gaap", tags = {"NetCashProvidedByUsedInOperatingActivities"}},
    {key = "sharesOut", tax = "dei", tags = {"EntityCommonStockSharesOutstanding"}},
  }
  SEC.FRESH_DAYS = 400
  local UNIT_ORDER = {"USD", "USD/shares", "shares", "pure"}

  -- companyconcept json -> Facts {cik, concept (tag), label, unit, rows = {{fy, fp, form, endDate, start, val, filed,
  -- frame, accn}}}, rows in the order given
  function SEC.parseConcept(data)
    if type(data) ~= "table" or type(data.units) ~= "table" then return nil end
    local unit
    for _, u in ipairs(UNIT_ORDER) do
      if type(data.units[u]) == "table" then
        unit = u
        break
      end
    end
    if not unit then
      local names = {}
      for u, l in pairs(data.units) do
        if type(l) == "table" then names[#names + 1] = u end
      end
      table.sort(names)
      unit = names[1]
    end
    if not unit then return nil end
    local f = {cik = math.floor(num(data.cik) or 0), concept = str(data.tag), label = str(data.label), unit = unit,
      rows = {}}
    for _, r in ipairs(data.units[unit]) do
      if type(r) == "table" and num(r.val) and str(r["end"]) then
        f.rows[#f.rows + 1] = {fy = num(r.fy), fp = str(r.fp), form = str(r.form), endDate = r["end"],
          start = str(r.start), val = num(r.val), filed = str(r.filed), frame = str(r.frame), accn = str(r.accn)}
      end
    end
    return f
  end

  -- One row per period (start..end, or the end alone for a balance sheet date): the latest-filed value (restatements
  -- win over the original filing). Newest period first. The row's `restated` is true when an earlier filing disagreed.
  function SEC.latestPerPeriod(rows)
    local by, list = {}, {}
    for _, r in ipairs(rows) do
      local key = (r.start or "") .. "|" .. r.endDate
      local cur = by[key]
      if not cur then
        cur = {}
        for k, v in pairs(r) do cur[k] = v end
        by[key] = cur
        list[#list + 1] = cur
      else
        local newer = (r.filed or "") > (cur.filed or "") or
          ((r.filed or "") == (cur.filed or "") and (r.accn or "") > (cur.accn or ""))
        if r.val ~= cur.val then cur.restated = true end
        if newer then
          local was = cur.restated
          for k, v in pairs(r) do cur[k] = v end
          cur.restated = was
        end
      end
    end
    table.sort(list, function(a, b)
      if a.endDate ~= b.endDate then return a.endDate > b.endDate end
      return (a.start or "") > (b.start or "")
    end)
    return list
  end

  local function spanDays(r)
    local a, b = U.parseDate(r.start or ""), U.parseDate(r.endDate)
    if not (a and b) then return nil end
    return (b - a) // 86400 + 1
  end

  -- kind "Q": three-month periods (and every balance sheet date); "A": twelve-month periods (and fiscal year ends).
  -- Year-to-date periods (six and nine months) are dropped. Newest first.
  function SEC.periods(rows, kind)
    local out = {}
    for _, r in ipairs(SEC.latestPerPeriod(rows)) do
      if r.start then
        local d = spanDays(r)
        if d and ((kind == "Q" and d >= 80 and d <= 100) or (kind == "A" and d >= 350 and d <= 380)) then
          out[#out + 1] = r
        end
      elseif kind == "Q" or r.fp == "FY" then
        out[#out + 1] = r
      end
    end
    return out
  end

  function SEC.newestEnd(f)
    local best
    for _, r in ipairs(f.rows) do
      if not best or r.endDate > best then best = r.endDate end
    end
    return best
  end

  local function conceptPath(cik, tax, tag)
    return ("/api/xbrl/companyconcept/%s/%s/%s.json"):format(SEC.cikString(cik), tax, tag)
  end

  function SEC.fetchConcept(cik, tax, tag, cb)
    SRC.call("sec-data", {path = conceptPath(cik, tax, tag), ttl = SEC.FACTS_TTL}, function(res)
      if not res.ok then return cb(nil, res) end
      local f = SEC.parseConcept(res.data)
      if not f then return cb(nil, {ok = false, error = "decode", message = tag}) end
      f.concept = f.concept or tag
      f.fetchedAt = res.fetchedAt
      cb(f)
    end)
  end

  SEC.factsCache = {}

  -- Four concepts at a time. A setup or blocked error (needs-contact, consent, 403) stops the rest. cb(F, err): F has
  -- whatever arrived (errors per key), err is the stopping error or nil.
  function SEC.fetchFacts(cik, cb, opts)
    opts = opts or {}
    -- opts.keys: only these concept keys (PEER needs four of the eleven); cached apart from the full set
    local only, ck = nil, cik
    if opts.keys then
      only = {}
      for _, k in ipairs(opts.keys) do only[k] = true end
      ck = tostring(cik) .. ":" .. table.concat(opts.keys, ",")
    end
    local list = SEC.CONCEPTS
    if only then
      list = {}
      for _, c in ipairs(SEC.CONCEPTS) do
        if only[c.key] then list[#list + 1] = c end
      end
    end
    local hit = SEC.factsCache[ck]
    if hit and not opts.force and os.time() - hit.at < SEC.FACTS_TTL then return cb(hit.F) end
    local F = {cik = cik, at = os.time(), by = {}, errors = {}}
    local nextJob, running, stopped, finished = 0, 0, nil, false
    local cutoff = os.time() - SEC.FRESH_DAYS * 86400

    local function finish()
      if finished then return end
      finished = true
      if next(F.by) ~= nil then SEC.factsCache[ck] = {at = F.at, F = F} end
      if stopped and next(F.by) == nil then return cb(nil, stopped) end
      cb(F, stopped)
    end

    local launch
    local function runConcept(c, k, best, after)
      local tag = c.tags[k]
      if not tag or stopped then
        if best then F.by[c.key] = best end
        return after()
      end
      SEC.fetchConcept(cik, c.tax, tag, function(f, err)
        if f then
          local newest = SEC.newestEnd(f)
          if not best or (newest and newest > (SEC.newestEnd(best) or "")) then best = f end
          local t = newest and U.parseDate(newest)
          if t and t >= cutoff then
            F.by[c.key] = best
            return after()
          end
        elseif err and (err.setup or err.error == "blocked" or err.error == "unavailable") then
          stopped = err
          if best then F.by[c.key] = best end
          return after()
        elseif err and not (err.error == "status" and err.status == 404) then
          F.errors[c.key] = err
        end
        runConcept(c, k + 1, best, after)
      end)
    end

    launch = function()
      while running < 4 and not stopped and nextJob < #list do
        nextJob = nextJob + 1
        running = running + 1
        runConcept(list[nextJob], 1, nil, function()
          running = running - 1
          if (stopped or nextJob >= #list) and running == 0 then finish() else launch() end
        end)
      end
      if running == 0 then finish() end
    end
    launch()
  end
end
