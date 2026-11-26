-- The company functions (src/87_fn_fund.lua; choam.md sections 9 and 9.3): DES facts (SEC submissions and dei, a
-- Wikipedia paragraph, the last 5 filings), FA (quarterly and annual columns with "as filed" tooltips and a bar chart),
-- CF (filings, opened with openLink), PEER, RV, and the ANT company page (IPO card, funding steps, model releases, and
-- release flags on ANT's price graphs). Data comes from NET.sec, NET.wiki and the bundled DATA.ant (every item there has
-- a src and a checkedAt). A view without SEC data says why (contact, consent, no filer) and never shows made-up numbers.
-- FN.fund holds the pure pieces the tests use: quarterly, faModel, peerMetrics, zscores.
do
  local C = SKIN.C
  local floor, max, min, abs = math.floor, math.max, math.min, math.abs
  local EQ = FN.eq
  local FUND = {}
  FN.fund = FUND
  local UP, DOWN = "\u{25B2}", "\u{25BC}"
  local ST = {}                  -- panel.owner -> {slots, rows cache}
  local DAY = 86400

  ---------------------------------------------------------------- small helpers
  local function quoteOf(sec) return sec and sec.sym and MODEL.quote(sec.sym) or nil end
  local function isAnt(sec) return sec ~= nil and sec.ticker == "ANT" end
  local function dirRgb(v) return (v and v > 0) and C.up or (v and v < 0) and C.down or C.white end

  local function usd(v)
    if not v then return "-" end
    local t = U.fmtCompact(abs(v))
    return (v < 0 and "-$" or "$") .. t
  end

  local function monthYear(date)
    local t = U.parseDate(date or "")
    return t and os.date("!%b %y", t) or tostring(date)
  end

  local function cikText(cik) return ("%010d"):format(floor(tonumber(cik) or 0)) end

  -- Greedy word wrap by measured width.
  local function wrap(text, width, size, kind)
    local lines, cur = {}, ""
    for word in tostring(text):gmatch("%S+") do
      local try = cur == "" and word or (cur .. " " .. word)
      if cur ~= "" and SKIN.measure(try, size, kind) > width then
        lines[#lines + 1] = cur
        cur = word
      else
        cur = try
      end
    end
    if cur ~= "" then lines[#lines + 1] = cur end
    if #lines == 0 then lines[1] = "" end
    return lines
  end
  FUND.wrap = wrap

  local function errText(err)
    if type(err) ~= "table" then return "no data" end
    local e = err.error
    if e == "needs-contact" or (err.setup and e ~= "consent") then
      return "SEC data needs your contact. Open SRC <GO> and press Set contact."
    elseif e == "consent" then return "Waiting for your answer in Melange's network consent window."
    elseif e == "nocik" then return "No SEC filer found for this security (not a US filer)."
    elseif e == "unavailable" or e == "disabled" or e == "offline" then return "Network feeds are off. SRC <GO> says why."
    elseif e == "busy" then return "Too many requests at once; trying again shortly."
    elseif e == "status" and err.status then return "The SEC answered HTTP " .. tostring(err.status) .. "."
    end
    return "SEC data is not available (" .. tostring(e or "error") .. ")."
  end
  FUND.errText = errText

  ---------------------------------------------------------------- per-panel slots (load once, refresh slowly)
  local function state(panel)
    local st = ST[panel.owner]
    if not st then
      st = {}
      ST[panel.owner] = st
    end
    return st
  end

  -- A loader: start(done(data, err)). Draw calls it every frame; it starts at most one request at a time and keeps the
  -- last good data when a refresh fails. Failed loads retry after 60 s.
  local function want(panel, name, ttl, start)
    local st = state(panel)
    local sl = st[name]
    local now = os.time()
    if sl then
      if sl.busy then return sl end
      if sl.ok and now - sl.at < ttl then return sl end
      if not sl.ok and now - sl.at < 60 then return sl end
    end
    sl = sl or {}
    st[name] = sl
    sl.busy = true
    start(function(data, err)
      if ST[panel.owner] ~= st then return end
      sl.busy = false
      sl.at = os.time()
      if data ~= nil then
        sl.ok, sl.data, sl.err = true, data, nil
      else
        sl.ok, sl.err = false, err or {}
      end
      st.rev = (st.rev or 0) + 1
    end)
    return sl
  end

  local function cikSlot(panel)
    local sec = panel.sec
    return want(panel, "cik", 86400, function(done)
      if isAnt(sec) and DATA.ant then return done(tonumber(DATA.ant.company.cik)) end
      NET.sec.loadTickers(function(ix, err)
        if not ix then return done(nil, err) end
        local cik = NET.sec.cikOf(sec.ticker or "")
        if cik then done(cik) else done(nil, {error = "nocik"}) end
      end)
    end)
  end

  -- The SEC slot `name` for the panel's company once its CIK is known; returns the slot (or the CIK slot while that
  -- is still loading or failed).
  local function secSlot(panel, name, ttl, fetch)
    local c = cikSlot(panel)
    if not (c.ok and c.data) then return c, false end
    return want(panel, name, ttl, function(done) fetch(c.data, done) end), true
  end

  FUND.state = state

  local function resetPanel(panel)
    ST[panel.owner] = nil
    local st = state(panel)
    st.sec = panel.sec
    return st
  end

  ---------------------------------------------------------------- opening a filing
  -- openLink needs an id core minted for that URL. Submissions rows carry none, so the filing index links come from
  -- EDGAR's Atom feed (NET.sec.fetchFilingLinks), kept here by accession for the session. CF and DES prefetch the feed
  -- for what they list; a click on an older filing fetches the feed from that filing's date and opens it when the
  -- answer comes within core's click window (2 s), else the next click opens it.
  local LINKS = {}
  FUND.links = LINKS
  local function noteLinks(map)
    for acc, l in pairs(map or {}) do LINKS[acc] = l end
  end
  local function linkOf(f)
    if not f then return nil end
    if f.linkId then return f.linkId end
    local l = f.accession and LINKS[f.accession]
    return l and l.linkId or nil
  end
  FUND.linkOf = linkOf
  local function filingTip(f)
    if linkOf(f) then return "Open the filing index in your browser" end
    return "Index: " .. tostring(f.url) .. (f.accession and "  (click to get its link from the SEC)" or "")
  end

  local function tryOpen(id)
    local ok, r, why = pcall(wum.net.openLink, id)
    if ok and r then
      SKIN.sound("key", 0.3)
      return true
    end
    return false, ok and why or r
  end

  local function openFiling(f)
    if not f then return false end
    local id = linkOf(f)
    if id then
      local ok, why = tryOpen(id)
      if ok then return true end
      SHELL.toast("Could not open the filing (" .. tostring(why) .. ")", "info")
      return false
    end
    local cik = f.accession and tonumber(tostring(f.url or ""):match("/edgar/data/(%d+)/"))
    if not cik then
      SHELL.toast("Melange gave no link for this filing; its index is " .. tostring(f.url or "unknown"), "info")
      return false
    end
    SHELL.toast("Getting the link for this " .. tostring(f.form or "filing") .. " from the SEC", "info")
    NET.sec.fetchFilingLinks(cik, function(map, err)
      noteLinks(map)
      local got = linkOf(f)
      if not got then
        SHELL.toast(map and ("The SEC feed did not list this filing; its index is " .. tostring(f.url))
          or errText(err), "info")
        return
      end
      if not tryOpen(got) then SHELL.toast("The link is ready: click the filing again to open it.", "info") end
    end, {form = f.form, before = f.date, count = 10})
    return false
  end
  FUND.noteLinks = noteLinks
  FUND.openFiling = openFiling

  ---------------------------------------------------------------- facts: quarterly periods and the FA model
  local FLOW = {revenue = true, grossProfit = true, operatingIncome = true, netIncome = true, opCashFlow = true}

  local function span(r)
    local a, b = U.parseDate(r.start or ""), U.parseDate(r.endDate or "")
    if not (a and b) then return nil end
    return (b - a) // DAY + 1
  end

  local function monthsOf(d)
    if d >= 80 and d <= 100 then return 3 end
    if d >= 170 and d <= 195 then return 6 end
    if d >= 260 and d <= 285 then return 9 end
    if d >= 350 and d <= 380 then return 12 end
    return nil
  end

  -- Quarterly rows, newest first: the direct three-month values plus, for flow concepts, the quarters the 10-Qs give
  -- only as year-to-date totals and the fourth quarter (the year less nine months): {derived = "..."} says how.
  function FUND.quarterly(rows, derive)
    local direct = NET.sec.periods(rows, "Q")
    if not derive then return direct end
    local have, out = {}, {}
    for _, r in ipairs(direct) do
      have[r.endDate] = true
      out[#out + 1] = r
    end
    local groups, order = {}, {}
    for _, r in ipairs(NET.sec.latestPerPeriod(rows)) do
      if r.start then
        local d = span(r)
        local m = d and monthsOf(d)
        if m then
          local g = groups[r.start]
          if not g then
            g = {}
            groups[r.start] = g
            order[#order + 1] = r.start
          end
          g[m] = r
        end
      end
    end
    for _, start in ipairs(order) do
      local g = groups[start]
      local prev = {[6] = 3, [9] = 6, [12] = 9}
      for _, m in ipairs{6, 9, 12} do
        local cur, before = g[m], g[prev[m]]
        if cur and not have[cur.endDate] then
          local val, how
          if before then
            val = cur.val - before.val
            how = ("%s less %s months"):format(m == 12 and "the year" or (m .. " months"), prev[m])
          elseif m == 12 then
            local sum, n = 0, 0
            for _, q in ipairs(direct) do
              if q.start and q.start >= start and q.endDate < cur.endDate then
                sum, n = sum + q.val, n + 1
              end
            end
            if n == 3 then
              val = cur.val - sum
              how = "the year less three quarters"
            end
          end
          if val then
            have[cur.endDate] = true
            out[#out + 1] = {endDate = cur.endDate, start = nil, val = val, form = cur.form, filed = cur.filed,
              fy = cur.fy, fp = "Q" .. (m // 3), accn = cur.accn, derived = how}
          end
        end
      end
    end
    table.sort(out, function(a, b) return a.endDate > b.endDate end)
    return out
  end

  local FA_ROWS = {
    {key = "revenue", label = "Revenue", fmt = "usd"},
    {key = "grossProfit", label = "Gross profit", fmt = "usd"},
    {key = "operatingIncome", label = "Operating income", fmt = "usd"},
    {key = "netIncome", label = "Net income", fmt = "usd"},
    {key = "epsDiluted", label = "EPS (diluted)", fmt = "eps"},
    {key = "grossMargin", label = "Gross margin", fmt = "pct", num = "grossProfit"},
    {key = "opMargin", label = "Operating margin", fmt = "pct", num = "operatingIncome"},
    {key = "netMargin", label = "Net margin", fmt = "pct", num = "netIncome"},
    {key = "revGrowth", label = "Revenue growth, yoy", fmt = "chg", growth = "revenue"},
    {key = "assets", label = "Total assets", fmt = "usd"},
    {key = "liabilities", label = "Total liabilities", fmt = "usd"},
    {key = "equity", label = "Equity", fmt = "usd"},
    {key = "cash", label = "Cash", fmt = "usd"},
    {key = "opCashFlow", label = "Operating cash flow", fmt = "usd"},
  }
  FUND.FA_ROWS = FA_ROWS

  -- F (NET.sec.fetchFacts) -> {kind, cols = {{endDate, label, cells = {key = row}, vals = {key = number}}} oldest first,
  -- rows = FA_ROWS}. n columns (6 quarters, 5 years).
  function FUND.faModel(F, kind, n)
    n = n or (kind == "Q" and 6 or 5)
    local per = {}
    for key, f in pairs(F.by or {}) do
      local list
      if kind == "Q" then list = FUND.quarterly(f.rows, FLOW[key] == true) else list = NET.sec.periods(f.rows, "A") end
      local m = {}
      for _, r in ipairs(list) do
        if not m[r.endDate] then m[r.endDate] = r end
      end
      per[key] = m
    end
    local anchor = per.revenue or per.netIncome or per.assets or {}
    local dates = {}
    for d in pairs(anchor) do dates[#dates + 1] = d end
    table.sort(dates, function(a, b) return a > b end)
    local cols = {}
    for i = min(n, #dates), 1, -1 do
      local d = dates[i]
      local col = {endDate = d, label = monthYear(d), cells = {}, vals = {}}
      for key, m in pairs(per) do
        if m[d] then
          col.cells[key] = m[d]
          col.vals[key] = m[d].val
        end
      end
      cols[#cols + 1] = col
    end
    -- computed rows
    local revBy = per.revenue or {}
    for _, col in ipairs(cols) do
      local rev = col.vals.revenue
      for _, r in ipairs(FA_ROWS) do
        if r.num and rev and rev ~= 0 and col.vals[r.num] then col.vals[r.key] = col.vals[r.num] / rev * 100 end
      end
      if rev then
        local t = U.parseDate(col.endDate)
        for d2, row in pairs(revBy) do
          local t2 = U.parseDate(d2)
          local gap = t and t2 and (t - t2) // DAY
          if gap and gap >= 350 and gap <= 380 and row.val and row.val ~= 0 then
            col.vals.revGrowth = (rev / row.val - 1) * 100
            col.prior = row
          end
        end
      end
    end
    return {kind = kind, cols = cols, rows = FA_ROWS}
  end

  local function cellText(fmt, v)
    if v == nil then return "-" end
    if fmt == "usd" then return usd(v) end
    if fmt == "eps" then return U.fmtNum(v, 2) end
    if fmt == "pct" then return U.fmtNum(v, 1) .. "%" end
    if fmt == "chg" then return U.fmtPct(v, 1) end
    return tostring(v)
  end
  FUND.cellText = cellText

  -- The "as filed" line of a cell: the form, the filing date, the period and the exact value.
  local function cellTip(r, row, col)
    if row.num or row.growth then
      local v = col.vals[row.key]
      if not v then return nil end
      return row.label .. " " .. cellText(row.fmt, v) .. " (computed from filed values)"
    end
    local c = col.cells[row.key]
    if not c then return nil end
    local parts = {}
    parts[#parts + 1] = ("as filed: %s %s"):format(c.form or "?", c.filed and ("filed " .. c.filed) or "")
    if c.fy then parts[#parts + 1] = ("FY%s %s"):format(tostring(c.fy), c.fp or "") end
    parts[#parts + 1] = (c.start and (c.start .. " to ") or "at ") .. c.endDate
    parts[#parts + 1] = row.fmt == "eps" and U.fmtNum(c.val, 2) or ("$" .. U.fmtNum(c.val, 0))
    if c.derived then parts[#parts + 1] = "derived: " .. c.derived end
    if c.restated then parts[#parts + 1] = "restated: an earlier filing differed" end
    return table.concat(parts, "  ")
  end
  FUND.cellTip = cellTip

  ---------------------------------------------------------------- PEER metrics
  local function latestShares(f)
    local best
    if f and f.rows then
      for _, r in ipairs(f.rows) do
        if not best or r.endDate > best.endDate or (r.endDate == best.endDate and (r.filed or "") > (best.filed or "")) then
          best = r
        end
      end
    end
    return best
  end
  FUND.latestShares = latestShares

  -- Annual figures from F: {rev, prevRev, growth, netMargin, eps, endDate, shares}. Everything "FY" (the last filed fiscal
  -- year), so the ratios share one basis.
  function FUND.peerMetrics(F)
    if not (F and F.by and F.by.revenue) then return nil end
    local list = NET.sec.periods(F.by.revenue.rows, "A")
    local r0, r1 = list[1], list[2]
    if not r0 then return nil end
    local m = {rev = r0.val, endDate = r0.endDate, form = r0.form, filed = r0.filed}
    if r1 and r1.val and r1.val ~= 0 then m.growth = (r0.val / r1.val - 1) * 100 end
    local function same(key)
      local f = F.by[key]
      if not f then return nil end
      for _, r in ipairs(NET.sec.periods(f.rows, "A")) do
        if r.endDate == r0.endDate then return r end
      end
    end
    local ni = same("netIncome")
    if ni and r0.val ~= 0 then m.netMargin = ni.val / r0.val * 100 end
    local eps = same("epsDiluted")
    if eps then m.eps = eps.val end
    local sh = latestShares(F.by.sharesOut)
    if sh then m.shares = sh.val end
    return m
  end

  -- {mean, sd} and z-scores of the values (nil entries stay nil). sd is the population deviation.
  function FUND.zscores(vals)
    local sum, n = 0, 0
    for _, v in pairs(vals) do
      sum, n = sum + v, n + 1
    end
    if n < 2 then return {}, nil, nil end
    local mean = sum / n
    local ss = 0
    for _, v in pairs(vals) do ss = ss + (v - mean) ^ 2 end
    local sd = math.sqrt(ss / n)
    local z = {}
    for k, v in pairs(vals) do z[k] = sd > 1e-12 and (v - mean) / sd or 0 end
    return z, mean, sd
  end

  ---------------------------------------------------------------- shared layout pieces
  local function needSec(panel, x0, y0, x1, y1)
    if panel.sec then return true end
    FN.message(x0, y0, x1, y1, panel.fn .. " needs a security", C.amber, "For example: NVDA US Equity " .. panel.fn)
    return false
  end

  local function setArgs(panel, args)
    local res = panel.res
    if not res then return end
    res.args = args
    panel.args = args
    res.text = CMD.canonical(res)
    if SHELL.save then SHELL.save() end
  end

  local function secNote(panel, slot, ok)
    local st = panel.status
    if type(st) ~= "table" then
      st = {}
      panel.status = st
    end
    st.src, st.delayMin = "sec-data", nil
    st.fetchedAt = slot and slot.at or nil
    st.stale = false
    st.note = nil
    st.attribution = "SEC EDGAR, public filings"
  end

  -- The message of a slot that has no data yet.
  local function slotMessage(slot, x0, y0, x1, y1)
    if slot and slot.busy then
      FN.message(x0, y0, x1, y1, "loading from the SEC", C.off)
    elseif slot and slot.err then
      FN.message(x0, y0, x1, y1, errText(slot.err), C.amber)
    else
      FN.message(x0, y0, x1, y1, "loading from the SEC", C.off)
    end
  end

  local function subQuote(panel, secs)
    FN.sub(panel, "", {kind = "quote", secs = secs})
  end

  ---------------------------------------------------------------- DES: facts, about, filings, the ANT tabs
  local FYE = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}
  local function fyeText(s)
    local m, d = tostring(s or ""):match("^(%d%d)(%d%d)$")
    m = tonumber(m)
    if not m or m < 1 or m > 12 then return nil end
    return FYE[m] .. " " .. tonumber(d)
  end

  local function wikiTitle(sec)
    if isAnt(sec) then return "Anthropic" end
    local q = quoteOf(sec)
    return (q and q.name) or sec.name or sec.ticker
  end

  local function startDes(panel)
    local st = resetPanel(panel)
    st.tab = isAnt(panel.sec) and "ipo" or "facts"
    panel.vs = {}
    local sec = panel.sec
    if not sec then return end
    FN.sub(panel, "", {kind = "quote", secs = {sec}})
    FN.sub(panel, "m", {kind = "meta", sec = sec})
  end

  local function addKv(rows, label, value, tip)
    if value == nil or value == "" then return end
    rows[#rows + 1] = {k = "kv", label = label, text = tostring(value), tip = tip}
  end

  -- The rows of DES (and of the ANT tabs) as flat lines, rebuilt when data or width changes.
  local function desRows(panel, st, wpx, s)
    local sec = panel.sec
    local q = quoteOf(sec)
    local rows = {}
    local tab = st.tab
    if tab == "ipo" and DATA.ant then
      rows[#rows + 1] = {k = "h", text = "IPO CARD  (Anthropic, PBC)"}
      if q and q.last then
        local p = 83.0
        for _, it in ipairs(DATA.ant.ipo) do
          if it.key == "price" then p = it.num end
        end
        local pct = (q.last / p - 1) * 100
        rows[#rows + 1] = {k = "kv", label = "Last vs IPO price", text = U.fmtPct(pct, 1), rgb = dirRgb(pct),
          tip = "Quote " .. U.fmtNum(q.last, 2) .. " against the $" .. U.fmtNum(p, 2) .. " IPO price"}
      end
      for _, it in ipairs(DATA.ant.ipo) do
        local lines = wrap(it.value, wpx - 170 * s, 13 * s, "mono_s")
        local tip = "Source: " .. it.src .. "  (checked " .. it.checkedAt .. ")"
        for i, l in ipairs(lines) do
          rows[#rows + 1] = {k = "kv", label = i == 1 and it.label or "", text = l, tip = tip}
        end
      end
      rows[#rows + 1] = {k = "note", text = DATA.ant.company.name .. ", CIK " .. DATA.ant.company.cik ..
        ". Hover a line for its source. Not investment advice."}
      return rows
    elseif tab == "models" and DATA.ant then
      rows[#rows + 1] = {k = "h", text = "MODEL RELEASES  (anthropic.com/news, newest first)"}
      for i = #DATA.ant.models, 1, -1 do
        local m = DATA.ant.models[i]
        rows[#rows + 1] = {k = "kv", label = m.date, text = m.name, tip = "Source: " .. m.src .. "  (checked " .. m.checkedAt .. ")"}
      end
      return rows
    end
    -- FACTS
    rows[#rows + 1] = {k = "h", text = "COMPANY FACTS"}
    local subm, shares, wiki = st.subm, st.shares, st.wiki
    local sd = subm and subm.data
    addKv(rows, "Name", (sd and sd.name) or (q and q.name) or sec.name)
    addKv(rows, "Exchange", (q and q.exch) or (sd and sd.exchanges and sd.exchanges[1]) or nil)
    addKv(rows, "Currency", q and q.cur)
    if sd and sd.sic then
      addKv(rows, "Industry (SIC)", sd.sic .. (sd.sicDescription and (" " .. sd.sicDescription) or ""))
    end
    addKv(rows, "Headquarters", sd and sd.hq)
    addKv(rows, "Fiscal year end", sd and fyeText(sd.fiscalYearEnd))
    local cik = st.cik and st.cik.data
    addKv(rows, "CIK", cik and cikText(cik))
    local sh = shares and shares.data
    if sh then
      addKv(rows, "Shares outstanding", U.fmtNum(sh.val, 0), "SEC dei:EntityCommonStockSharesOutstanding, as of " ..
        sh.endDate .. ", filed " .. tostring(sh.filed))
      if q and q.last and not (q.mcap and q.mcap > 0) then
        addKv(rows, "Market cap", "$" .. U.fmtCompact(sh.val * q.last), "shares outstanding x last price")
      end
    end
    if not sd and st.subm and st.subm.err then
      rows[#rows + 1] = {k = "note", text = errText(st.subm.err), rgb = C.amber}
    elseif not sd and not (st.cik and st.cik.err) then
      rows[#rows + 1] = {k = "note", text = "loading company facts from the SEC", rgb = C.off}
    elseif st.cik and st.cik.err and not sd then
      rows[#rows + 1] = {k = "note", text = errText(st.cik.err), rgb = C.amber}
    end
    -- about
    local w = wiki and wiki.data
    if w then
      rows[#rows + 1] = {k = "h", text = "ABOUT"}
      for _, l in ipairs(wrap(w.extract, wpx - 12 * s, 13 * s, "mono_s")) do
        rows[#rows + 1] = {k = "text", text = l}
      end
      rows[#rows + 1] = {k = "note", text = "Source: " .. (w.license or "Wikipedia") .. (w.url and ("  " .. w.url) or "")}
    end
    -- last 5 filings
    rows[#rows + 1] = {k = "h", text = "LAST 5 FILINGS"}
    local filings = sd and sd.filings
    if filings and #filings > 0 then
      for i = 1, min(5, #filings) do rows[#rows + 1] = {k = "filing", f = filings[i]} end
    elseif isAnt(sec) and DATA.ant then
      for i = #DATA.ant.filings, 1, -1 do
        local f = DATA.ant.filings[i]
        rows[#rows + 1] = {k = "filing", f = {form = f.form, date = f.date, title = "bundled, checked " .. f.checkedAt,
          url = f.src, accession = f.accession}}
      end
    else
      rows[#rows + 1] = {k = "note", text = "no filings loaded", rgb = C.off}
    end
    return rows
  end

  local function drawRows(panel, st, id, x0, y0, x1, y1)
    local s = SKIN.s
    local rows = st.rows
    local rowH = 18 * s
    local lx = 164 * s
    FN.list(panel, id, x0, y0, x1, y1, #rows, rowH, function(i, rx0, ry0, rx1, ry1)
      local r = rows[i]
      local h = ry1 - ry0
      if r.k == "h" then
        SKIN.text(rx0, ry0, r.text, 12 * s, C.cyan, {kind = "mono_s", vcenter = h, maxWidth = rx1 - rx0})
      elseif r.k == "kv" then
        SKIN.text(rx0 + 2 * s, ry0, r.label, 12 * s, C.off, {kind = "mono_s", vcenter = h, maxWidth = lx - 6 * s})
        SKIN.text(rx0 + lx, ry0, r.text, 13 * s, r.rgb or C.white, {kind = "mono_s", vcenter = h, maxWidth = rx1 - rx0 - lx})
        if r.tip and W.inside(rx0, ry0, rx1, ry1) then W.tooltip(id .. "." .. i, rx0, ry0, rx1, ry1, r.tip) end
      elseif r.k == "text" then
        SKIN.text(rx0 + 2 * s, ry0, r.text, 13 * s, C.white, {kind = "mono_s", vcenter = h, maxWidth = rx1 - rx0})
      elseif r.k == "note" then
        SKIN.text(rx0 + 2 * s, ry0, r.text, 11 * s, r.rgb or C.off, {kind = "mono_s", vcenter = h, maxWidth = rx1 - rx0})
      elseif r.k == "filing" then
        local f = r.f
        local rid = id .. ".f." .. i
        W.region(rid, rx0, ry0, rx1, ry1)
        if W.inside(rx0, ry0, rx1, ry1) and W.active then SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.9) end
        SKIN.text(rx0 + 2 * s, ry0, f.date or "-", 12 * s, C.off, {kind = "mono_s", vcenter = h})
        SKIN.text(rx0 + 92 * s, ry0, f.form or "?", 13 * s, C.amber, {kind = "mono_s", vcenter = h})
        SKIN.text(rx0 + 160 * s, ry0, (f.title or "") .. (f.items and ("  items " .. f.items) or ""), 12 * s, C.white,
          {kind = "mono_s", vcenter = h, maxWidth = rx1 - rx0 - 164 * s})
        if W.inside(rx0, ry0, rx1, ry1) then
          W.tooltip(rid, rx0, ry0, rx1, ry1, filingTip(f))
        end
        if W.clicked(rid) then openFiling(f) end
      end
    end)
  end

  -- The funding and valuation steps for ANT: private rounds (post-money) and, after the IPO, the quote's market cap.
  local function fundingModel(sec)
    local t, v, labels = {}, {}, {}
    for _, r in ipairs(DATA.ant.rounds) do
      t[#t + 1] = U.parseDate(r.date)
      v[#v + 1] = r.post * 1e9
      labels[#labels + 1] = r.label .. " " .. r.raised
    end
    local q = quoteOf(sec)
    if q and q.mcap and q.mcap > 0 then
      t[#t + 1] = q.time and floor(q.time) or os.time()
      v[#v + 1] = q.mcap
      labels[#labels + 1] = "ANT quote"
    end
    return {t = t, v = v, labels = labels, unit = "$", rev = #t}
  end
  FUND.fundingModel = fundingModel

  local function desBody(panel, x0, y0, x1, y1)
    local s = SKIN.s
    local st = state(panel)
    local sec = panel.sec
    local y = y0
    st.tab = st.tab or (isAnt(sec) and "ipo" or "facts")
    if isAnt(sec) then
      local items = {}
      for _, t in ipairs{{"ipo", "IPO CARD"}, {"facts", "FACTS"}, {"funding", "FUNDING"}, {"models", "MODELS"}} do
        items[#items + 1] = {id = "p" .. panel.i .. ".dt." .. t[1], label = t[2], on = st.tab == t[1],
          tip = "Show " .. t[2]:lower()}
      end
      local hit
      y, hit = EQ.flow(items, x0, y0, x1)
      if hit then
        st.tab = hit:match("%.dt%.(.+)$")
        st.rowsKey = nil
        panel.scroll = 0
      end
    end
    if st.tab == "facts" or not isAnt(sec) then
      -- the SEC loads
      secSlot(panel, "subm", 3600, function(cik, done) NET.sec.fetchFilings(cik, done, {limit = 60}) end)
      local sub = state(panel).subm
      if sub and sub.ok then   -- the index links of the last filings (the feed is the only source of link ids)
        secSlot(panel, "links", 300, function(cik, done)
          NET.sec.fetchFilingLinks(cik, function(m, e) noteLinks(m) done(m, e) end, {count = 20})
        end)
      end
      if st.cik and st.cik.ok then
        secSlot(panel, "shares", 3600, function(cik, done)
          NET.sec.fetchConcept(cik, "dei", "EntityCommonStockSharesOutstanding", function(f, err)
            local sh = f and latestShares(f)
            if sh then done(sh) else done(nil, err or {error = "empty"}) end
          end)
        end)
      end
      want(panel, "wiki", 3600, function(done) NET.wiki.summary(wikiTitle(sec), done) end)
    end
    if st.tab == "funding" and isAnt(sec) then
      local m = fundingModel(sec)
      st.obj = st.obj or CHART.obj{fontSize = 12}
      st.obj.fontSize = max(10, floor(12 * s + 0.5))
      st.fund = st.fund or {}
      local sig = #m.t .. ":" .. tostring(m.v[#m.v])
      if st.fundSig ~= sig then
        st.fundSig = sig
        st.fundRev = (st.fundRev or 0) + 1
      end
      m.rev = st.fundRev
      SKIN.text(x0 + 2 * s, y, "FUNDING AND VALUATION  (post-money; the last point is the live market cap quote)", 12 * s, C.cyan,
        {kind = "mono_s", maxWidth = x1 - x0})
      CHART.steps(st.obj, m, x0, y + 18 * s, x1, y1 - 34 * s, {alpha = SKIN.alpha})
      local ry = y1 - 32 * s
      for i, r in ipairs(DATA.ant.rounds) do
        local rid = "p" .. panel.i .. ".fund." .. i
        local cx = x0 + (i - 1) * ((x1 - x0) / #DATA.ant.rounds)
        SKIN.text(cx + 2 * s, ry, r.date, 11 * s, C.off, {kind = "mono_s"})
        SKIN.text(cx + 2 * s, ry + 14 * s, "src " .. r.src:gsub("^https?://", ""):sub(1, 40), 10 * s, C.off,
          {kind = "mono_s", maxWidth = (x1 - x0) / #DATA.ant.rounds - 6 * s})
        W.tooltip(rid, cx, ry, cx + (x1 - x0) / #DATA.ant.rounds, ry + 30 * s, "Source: " .. r.src .. "  (checked " .. r.checkedAt .. ")")
      end
      return
    end
    -- rows list
    local key = table.concat({st.tab, tostring(st.rev or 0), tostring(floor(x1 - x0)),
      tostring((quoteOf(sec) or {}).fetchedAt or 0)}, "|")
    if st.rowsKey ~= key then
      st.rowsKey = key
      st.rows = desRows(panel, st, x1 - x0, s)
    end
    drawRows(panel, st, "des." .. panel.i, x0, y + 2 * s, x1, y1)
  end

  local function drawDes(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local s = SKIN.s
    local st = state(panel)
    local wide = (x1 - x0) >= 760 * s
    local by = y1 - 18 * s
    if wide then
      local xm = x0 + (x1 - x0) * 0.44
      EQ.priceBlock(panel, x0, y0, xm - 8 * s, by)
      desBody(panel, xm + 8 * s, y0, x1, by)
    else
      local y = EQ.priceBlock(panel, x0, y0, x1, min(by, y0 + 215 * s))
      desBody(panel, x0, y + 4 * s, x1, by)
    end
    local sub = st.subm
    if sub and sub.ok and st.tab == "facts" then secNote(panel, sub) end
    FN.footer(x0, y1, x1)
  end

  FN.register("DES", {subscribe = startDes, draw = drawDes})

  ---------------------------------------------------------------- FA
  local function faPeriod(panel)
    return (panel.opts and panel.opts.period) == "annual" and "A" or "Q"
  end

  local function startFa(panel)
    resetPanel(panel)
    panel.vs = {obj = CHART.obj{fontSize = 12}, pick = "revenue"}
    if panel.sec then FN.sub(panel, "", {kind = "quote", secs = {panel.sec}}) end
  end

  local function drawFa(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local s = SKIN.s
    local vs = panel.vs
    local st = state(panel)
    local kind = faPeriod(panel)
    local sec = panel.sec
    local y = EQ.header(panel, sec, x0, y0, x1)
    local items = {{id = "p" .. panel.i .. ".fa.Q", label = "QUARTERLY", on = kind == "Q", tip = "Quarterly columns"},
      {id = "p" .. panel.i .. ".fa.A", label = "ANNUAL", on = kind == "A", tip = "Fiscal-year columns"}}
    local hit
    y, hit = EQ.flow(items, x0, y + 2 * s, x1)
    if hit then
      panel.opts.period = hit:sub(-1) == "A" and "annual" or "quarterly"
      setArgs(panel, {hit:sub(-1)})
      st.model = nil
      return
    end
    local slot, got = secSlot(panel, "facts", 86400, function(cik, done) NET.sec.fetchFacts(cik, done) end)
    local F = got and slot.data
    if not F then
      if isAnt(sec) and got and slot.err and slot.err.error ~= "needs-contact" then
        FN.message(x0, y, x1, y1, "ANT has no annual or quarterly filing yet", C.off,
          "Its first 10-Q is due after the IPO. CF lists the S-1 and 424B4.")
      else
        slotMessage(slot, x0, y, x1, y1)
      end
      FN.footer(x0, y1, x1)
      return
    end
    if not st.model or st.model.kind ~= kind or st.modelF ~= F then
      st.model, st.modelF = FUND.faModel(F, kind), F
      vs.rev = (vs.rev or 0) + 1
    end
    local m = st.model
    secNote(panel, slot)
    if #m.cols == 0 then
      FN.message(x0, y, x1, y1, "No filed periods for this company", C.off)
      FN.footer(x0, y1, x1)
      return
    end
    -- the bar chart of the picked row
    local pick = vs.pick
    local prow
    for _, r in ipairs(m.rows) do
      if r.key == pick then prow = r end
    end
    prow = prow or m.rows[1]
    local tableRows = #m.rows
    local rowH = 19 * s
    local tableH = min((tableRows + 1) * rowH, (y1 - y) * 0.55)
    local cy1 = max(y + 100 * s, y1 - 20 * s - tableH)
    local labels, vals = {}, {}
    for i, col in ipairs(m.cols) do
      labels[i] = col.label
      vals[i] = col.vals[prow.key] or 0
    end
    local bars = vs.bars
    if not bars or vs.barsKey ~= prow.key .. kind .. (vs.rev or 0) then
      vs.barsKey = prow.key .. kind .. (vs.rev or 0)
      bars = {labels = labels, series = {{name = prow.label, v = vals}}, signColor = prow.key ~= "revenue",
        rev = 1}
      if prow.fmt == "usd" then bars.fmt = function(v) return usd(v) end
      elseif prow.fmt == "eps" then bars.fmt = function(v) return U.fmtNum(v, 2) end
      else bars.fmt = function(v) return U.fmtNum(v, 1) .. "%" end end
      vs.bars = bars
      CHART.touch(vs.obj)
    end
    vs.obj.fontSize = max(10, floor(12 * s + 0.5))
    SKIN.text(x0 + 2 * s, y, prow.label .. "  (click a row below to chart it)", 12 * s, C.cyan, {kind = "mono_s"})
    CHART.bars(vs.obj, bars, x0, y + 16 * s, x1, cy1, {alpha = SKIN.alpha})
    -- the table
    local ty = cy1 + 2 * s
    local lw = 170 * s
    local nc = #m.cols
    local cw = (x1 - x0 - lw - 16 * s) / nc
    SKIN.text(x0 + 2 * s, ty, kind == "Q" and "QUARTER ENDED" or "FISCAL YEAR ENDED", 11 * s, C.cyan, {kind = "mono_s", maxWidth = lw})
    for i, col in ipairs(m.cols) do
      SKIN.text(x0 + lw + i * cw - 6 * s, ty, col.label, 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    end
    ty = ty + rowH
    FN.list(panel, "fa." .. panel.i, x0, ty, x1, y1 - 20 * s, #m.rows, rowH, function(i, rx0, ry0, rx1, ry1)
      local row = m.rows[i]
      local rid = "fa." .. panel.i .. ".row." .. row.key
      local h = ry1 - ry0
      W.region(rid, rx0, ry0, rx1, ry1)
      if row.key == prow.key then SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.9) end
      SKIN.text(rx0 + 2 * s, ry0, row.label, 13 * s, C.white, {kind = "mono_s", vcenter = h, maxWidth = lw - 6 * s})
      for k, col in ipairs(m.cols) do
        local v = col.vals[row.key]
        local cx1 = rx0 + lw + k * cw - 6 * s
        local rgb = v and ((row.fmt == "chg" or row.key == "netIncome" or row.key == "operatingIncome") and dirRgb(v) or C.white) or C.off
        SKIN.text(cx1, ry0, cellText(row.fmt, v), 13 * s, rgb, {kind = "mono_s", vcenter = h, align = "right"})
        if v and W.inside(rx0 + lw + (k - 1) * cw, ry0, rx0 + lw + k * cw, ry1) then
          W.tooltip(rid .. "." .. k, rx0 + lw + (k - 1) * cw, ry0, rx0 + lw + k * cw, ry1, cellTip(nil, row, col))
        end
      end
      if W.clicked(rid) then
        vs.pick = row.key
        vs.barsKey = nil
      end
    end)
    FN.footer(x0, y1, x1)
  end

  FN.register("FA", {
    subscribe = startFa,
    draw = drawFa,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
  })

  ---------------------------------------------------------------- CF
  local CF_FORMS = {"ALL", "10-K", "10-Q", "8-K", "S-1", "424B4", "DEF14A", "4"}

  local function startCf(panel)
    resetPanel(panel)
    panel.vs = {}
    if panel.sec then FN.sub(panel, "", {kind = "quote", secs = {panel.sec}}) end
  end

  local function drawCf(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local s = SKIN.s
    local st = state(panel)
    local sec = panel.sec
    local form = panel.opts and panel.opts.form
    local y = EQ.header(panel, sec, x0, y0, x1)
    local items = {}
    for _, f in ipairs(CF_FORMS) do
      items[#items + 1] = {id = "p" .. panel.i .. ".cf." .. f, label = f, on = (f == "ALL" and not form) or f == form,
        tip = f == "ALL" and "Every form" or ("Only " .. f)}
    end
    local hit
    y, hit = EQ.flow(items, x0, y + 2 * s, x1)
    if hit then
      local f = hit:match("%.cf%.(.+)$")
      panel.opts.form = f ~= "ALL" and f or nil
      setArgs(panel, f ~= "ALL" and {f} or {})
      panel.scroll = 0
      st.rowsKey = nil
      return
    end
    local slot, got = secSlot(panel, "subm", 3600, function(cik, done) NET.sec.fetchFilings(cik, done, {limit = 400}) end)
    local list
    local sd = got and slot.data
    if sd then
      list = sd.filings
      secNote(panel, slot)
      secSlot(panel, "links." .. (form or "ALL"), 300, function(cik, done)
        local feedForm = form ~= "DEF14A" and form or nil   -- EDGAR's form is "DEF 14A", which its type field refuses
        NET.sec.fetchFilingLinks(cik, function(m, e) noteLinks(m) done(m, e) end, {form = feedForm, count = 100})
      end)
    elseif isAnt(sec) and DATA.ant then
      list = {}
      for i = #DATA.ant.filings, 1, -1 do
        local f = DATA.ant.filings[i]
        list[#list + 1] = {form = f.form, date = f.date, title = "bundled (checked " .. f.checkedAt .. ")", url = f.src,
          accession = f.accession}
      end
      SKIN.text(x0 + 2 * s, y, errText(slot.err), 11 * s, C.amber, {kind = "mono_s", maxWidth = x1 - x0})
      y = y + 16 * s
    else
      slotMessage(slot, x0, y, x1, y1)
      FN.footer(x0, y1, x1)
      return
    end
    local shown = {}
    for _, f in ipairs(list) do
      if not form or (f.form or ""):gsub(" ", "") == form then shown[#shown + 1] = f end
    end
    st.shown = shown
    SKIN.text(x0 + 2 * s, y, "DATE", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(x0 + 100 * s, y, "FORM", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(x0 + 170 * s, y, "DESCRIPTION", 12 * s, C.cyan, {kind = "mono_s"})
    y = y + 18 * s
    if #shown == 0 then
      FN.message(x0, y, x1, y1, form and ("No " .. form .. " filings in the latest list") or "No filings", C.off)
      FN.footer(x0, y1, x1)
      return
    end
    local rowH = 20 * s
    FN.list(panel, "cf." .. panel.i, x0, y, x1, y1 - 20 * s, #shown, rowH, function(i, rx0, ry0, rx1, ry1)
      local f = shown[i]
      local rid = "cf." .. panel.i .. "." .. i
      local h = ry1 - ry0
      W.region(rid, rx0, ry0, rx1, ry1)
      if W.inside(rx0, ry0, rx1, ry1) and W.active then SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.9) end
      SKIN.text(rx0 + 2 * s, ry0, f.date or "-", 13 * s, C.off, {kind = "mono_s", vcenter = h})
      SKIN.text(rx0 + 100 * s, ry0, f.form or "?", 14 * s, C.amber, {kind = "mono_s", vcenter = h})
      SKIN.text(rx0 + 170 * s, ry0, (f.title or "") .. (f.items and ("   items " .. f.items) or ""), 13 * s, C.white,
        {kind = "mono_s", vcenter = h, maxWidth = rx1 - rx0 - 174 * s})
      if W.inside(rx0, ry0, rx1, ry1) then
        W.tooltip(rid, rx0, ry0, rx1, ry1, filingTip(f))
      end
      if W.clicked(rid) then openFiling(f) end
    end)
    FN.footer(x0, y1, x1)
  end

  FN.register("CF", {
    subscribe = startCf,
    draw = drawCf,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
  })

  ---------------------------------------------------------------- PEER and RV
  local peerSecCache = {}
  local function peerSec(t)
    local c = peerSecCache[t]
    if c == nil then
      local ok, r = pcall(CMD.parse, t .. " US Equity", {})
      c = ok and r and r.sec or false
      peerSecCache[t] = c
    end
    return c or nil
  end

  local function peerList(sec)
    local out = {}
    for _, t in ipairs(DATA.peers and DATA.peers[sec.ticker or ""] or {}) do out[#out + 1] = t end
    return out
  end

  local function startPeer(panel)
    local st = resetPanel(panel)
    st.peers = {}
    panel.vs = {obj = CHART.obj{fontSize = 12}}
    local sec = panel.sec
    if not sec then return end
    local secs = {sec}
    for _, t in ipairs(peerList(sec)) do
      local ps = peerSec(t)
      if ps then secs[#secs + 1] = ps end
    end
    subQuote(panel, secs)
  end

  -- Loads the metrics of the subject and its peers one company at a time (about five requests each, cached 24 h).
  local function stepPeers(panel)
    local st = state(panel)
    local sec = panel.sec
    if st.peerBusy or st.peerDone then return end
    if st.peerErr then
      if os.time() < (st.peerRetryAt or 0) then return end
      st.peerErr = nil
    end
    local names = {sec.ticker}
    for _, t in ipairs(peerList(sec)) do names[#names + 1] = t end
    st.peerNames = names
    local function nextOne()
      local pending
      for _, t in ipairs(names) do
        if st.peers[t] == nil then
          pending = t
          break
        end
      end
      if not pending then
        st.peerBusy, st.peerDone = false, true
        st.rev = (st.rev or 0) + 1
        return
      end
      local function set(v)
        if ST[panel.owner] ~= st then return end
        st.peers[pending] = v
        st.rev = (st.rev or 0) + 1
        nextOne()
      end
      if DATA.foreignFilers and DATA.foreignFilers[pending] then return set(false) end
      local cik = (pending == "ANT" and DATA.ant) and tonumber(DATA.ant.company.cik) or NET.sec.cikOf(pending)
      if not cik then return set(false) end
      if pending == "ANT" then return set(false) end   -- no annual filing yet
      NET.sec.fetchFacts(cik, function(F, err)
        if ST[panel.owner] ~= st then return end
        if not F then
          if err and (err.setup or err.error == "needs-contact" or err.error == "consent") then
            st.peerErr, st.peerRetryAt = err, os.time() + 60
            st.peerBusy = false
            return
          end
          return set(false)
        end
        set(FUND.peerMetrics(F) or false)
      end, {keys = {"revenue", "netIncome", "epsDiluted", "sharesOut"}})
    end
    st.peerBusy = true
    NET.sec.loadTickers(function(ix, err)
      if ST[panel.owner] ~= st then return end
      if not ix then
        st.peerErr, st.peerRetryAt, st.peerBusy = err, os.time() + 60, false
        return
      end
      nextOne()
    end)
  end

  -- One table row per company: {t, sec, q, m, pe, ps, mcap}.
  local function peerRows(panel)
    local st = state(panel)
    local rows = {}
    for _, t in ipairs(st.peerNames or {panel.sec.ticker}) do
      local ps = (t == panel.sec.ticker) and panel.sec or peerSec(t)
      local q = ps and quoteOf(ps)
      local m = st.peers and st.peers[t] or nil
      local row = {t = t, sec = ps, q = q, m = m or nil, loaded = st.peers and st.peers[t] ~= nil}
      if q and q.last then
        local mcap = q.mcap and q.mcap > 0 and q.mcap or (m and m.shares and m.shares * q.last) or nil
        row.mcap = mcap
        if m then
          if m.eps and m.eps > 0 then row.pe = q.last / m.eps end
          if mcap and m.rev and m.rev > 0 then row.ps = mcap / m.rev end
        end
      end
      rows[#rows + 1] = row
    end
    return rows
  end
  FUND.peerRows = peerRows

  local function median(list)
    if #list == 0 then return nil end
    table.sort(list)
    local n = #list
    return n % 2 == 1 and list[(n + 1) // 2] or (list[n // 2] + list[n // 2 + 1]) / 2
  end

  local function drawPeer(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local s = SKIN.s
    local st = state(panel)
    local sec = panel.sec
    local y = EQ.header(panel, sec, x0, y0, x1)
    if #peerList(sec) == 0 then
      FN.message(x0, y, x1, y1, "No peer set bundled for " .. (sec.label or "this security"), C.off,
        "PEER knows NVDA and ANT.")
      FN.footer(x0, y1, x1)
      return
    end
    stepPeers(panel)
    local rows = peerRows(panel)
    if st.peerErr then
      SKIN.text(x0 + 2 * s, y + 2 * s, errText(st.peerErr), 12 * s, C.amber, {kind = "mono_s", maxWidth = x1 - x0})
      y = y + 18 * s
    end
    local cols = {{"LAST", 90}, {"CHG %", 80}, {"MKT CAP", 90}, {"P/E", 64}, {"P/S", 64}, {"REV GROWTH", 100},
      {"NET MARGIN", 100}}
    local tw = 0
    for _, c in ipairs(cols) do tw = tw + c[2] * s end
    local nameW = max(70 * s, (x1 - x0) - tw)
    local cx = {}
    local acc = x0 + nameW
    for i, c in ipairs(cols) do
      acc = acc + c[2] * s
      cx[i] = acc - 6 * s
    end
    SKIN.text(x0 + 2 * s, y, "SECURITY", 11 * s, C.cyan, {kind = "mono_s"})
    for i, c in ipairs(cols) do SKIN.text(cx[i], y, c[1], 11 * s, C.cyan, {kind = "mono_s", align = "right"}) end
    y = y + 18 * s
    local rowH = 22 * s
    local function num(v, f) return v and f(v) or "n/a" end
    local peerPE, peerPS, peerG, peerNM = {}, {}, {}, {}
    for _, r in ipairs(rows) do
      if r.t ~= sec.ticker then
        if r.pe then peerPE[#peerPE + 1] = r.pe end
        if r.ps then peerPS[#peerPS + 1] = r.ps end
        if r.m and r.m.growth then peerG[#peerG + 1] = r.m.growth end
        if r.m and r.m.netMargin then peerNM[#peerNM + 1] = r.m.netMargin end
      end
    end
    local total = #rows + 1
    FN.list(panel, "peer." .. panel.i, x0, y, x1, y1 - 20 * s, total, rowH, function(i, rx0, ry0, rx1, ry1)
      local h = ry1 - ry0
      local r = rows[i]
      local vals
      if r then
        local q = r.q
        local m = r.m
        local loading = not r.loaded and not st.peerErr
        local function sec2(v, f) return v and f(v) or (loading and "..." or "n/a") end
        local chg = q and q.chgPct
        vals = {
          {q and q.last and EQ.fmtPx(q.sym, q.last) or "-", C.white},
          {chg and (U.fmtPct(chg, 2)) or "-", dirRgb(chg)},
          {r.mcap and ("$" .. U.fmtCompact(r.mcap)) or "-", C.white},
          {sec2(r.pe, function(v) return U.fmtNum(v, 1) end), C.white},
          {sec2(r.ps, function(v) return U.fmtNum(v, 1) end), C.white},
          {sec2(m and m.growth, function(v) return U.fmtPct(v, 1) end), dirRgb(m and m.growth)},
          {sec2(m and m.netMargin, function(v) return U.fmtNum(v, 1) .. "%" end), dirRgb(m and m.netMargin)},
        }
        local subj = r.t == sec.ticker
        if subj then SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.6) end
        SKIN.text(rx0 + 2 * s, ry0, r.t, 14 * s, subj and C.amber or C.white, {kind = "mono_s", vcenter = h})
        if r.sec and r.sec.name then
          SKIN.text(rx0 + 64 * s, ry0, r.sec.name, 11 * s, C.off, {kind = "mono_s", vcenter = h, maxWidth = nameW - 70 * s})
        end
        local id = "peer." .. panel.i .. "." .. r.t
        W.region(id, rx0, ry0, rx1, ry1)
        if r.m and W.inside(rx0, ry0, rx1, ry1) then
          W.tooltip(id, rx0, ry0, rx1, ry1, ("FY ended %s (%s filed %s): revenue $%s"):format(r.m.endDate, r.m.form or "10-K",
            r.m.filed or "?", U.fmtCompact(r.m.rev)))
        end
        if W.clicked(id) and r.sec then U.emit("shell.load", panel, r.t .. " US Equity DES", false) end
      else
        local pe, ps, g, nm = median(peerPE), median(peerPS), median(peerG), median(peerNM)
        SKIN.text(rx0 + 2 * s, ry0, "PEER MEDIAN", 12 * s, C.cyan, {kind = "mono_s", vcenter = h})
        vals = {{"", C.white}, {"", C.white}, {"", C.white},
          {pe and U.fmtNum(pe, 1) or "-", C.cyan}, {ps and U.fmtNum(ps, 1) or "-", C.cyan},
          {g and U.fmtPct(g, 1) or "-", C.cyan}, {nm and (U.fmtNum(nm, 1) .. "%") or "-", C.cyan}}
      end
      for k, v in ipairs(vals) do
        SKIN.text(cx[k], ry0, v[1], 13 * s, v[2], {kind = "mono_s", vcenter = h, align = "right"})
      end
    end)
    local q = quoteOf(sec)
    if q then EQ.setStatus(panel, q.src, q.fetchedAt, sec, "P/E, P/S, growth and margin use the last filed fiscal year (10-K)") end
    SKIN.text(x0 + 2 * s, y1 - 36 * s, "TSM and ARM file 20-F or 40-F: n/a. Ratios use the last filed fiscal year.", 11 * s, C.off,
      {kind = "mono_s", maxWidth = x1 - x0})
    FN.footer(x0, y1, x1)
  end

  FN.register("PEER", {
    subscribe = startPeer,
    draw = drawPeer,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
  })

  local function drawRv(panel, x0, y0, x1, y1)
    if not needSec(panel, x0, y0, x1, y1) then return end
    local s = SKIN.s
    local vs = panel.vs
    local st = state(panel)
    local sec = panel.sec
    local y = EQ.header(panel, sec, x0, y0, x1)
    if #peerList(sec) == 0 then
      FN.message(x0, y, x1, y1, "No peer set bundled for " .. (sec.label or "this security"), C.off, "RV knows NVDA and ANT.")
      FN.footer(x0, y1, x1)
      return
    end
    stepPeers(panel)
    local rows = peerRows(panel)
    local pts, zin, zg = {}, {}, {}
    local labels = {}
    for _, r in ipairs(rows) do
      if r.ps and r.m and r.m.growth then
        pts[#pts + 1] = {label = r.t, x = r.m.growth, y = r.ps, group = 1, subject = r.t == sec.ticker}
        zin[r.t], zg[r.t] = r.ps, r.m.growth
        labels[#labels + 1] = r.t
      end
    end
    if st.peerErr then
      SKIN.text(x0 + 2 * s, y + 2 * s, errText(st.peerErr), 12 * s, C.amber, {kind = "mono_s", maxWidth = x1 - x0})
      y = y + 18 * s
    end
    if #pts < 3 then
      local msg = st.peerDone and "Not enough peers with SEC data for a scatter"
        or st.peerErr and "No scatter until the SEC answers" or "loading peer filings from the SEC"
      FN.message(x0, y, x1, y1, msg, C.off, "Needs at least 3 companies with a P/S and a revenue growth.")
      FN.footer(x0, y1, x1)
      return
    end
    local wide = (x1 - x0) >= 640 * s
    local cx1 = wide and x1 - 250 * s or x1
    local cy1 = wide and y1 - 22 * s or y + (y1 - y) * 0.6
    local sig = {}
    for _, p in ipairs(pts) do sig[#sig + 1] = p.label .. floor(p.x * 10) .. floor(p.y * 10) end
    local key = table.concat(sig, ",")
    if vs.key ~= key then
      vs.key = key
      vs.rev = (vs.rev or 0) + 1
      vs.data = {points = pts, groups = {"Peer set"}, xlabel = "Revenue growth, last FY", ylabel = "P/S", fit = true,
        median = true, rev = vs.rev, xfmt = function(v) return U.fmtNum(v, 0) .. "%" end,
        yfmt = function(v) return U.fmtNum(v, 1) end}
      CHART.touch(vs.obj)
    end
    vs.obj.fontSize = max(10, floor(12 * s + 0.5))
    local geo = CHART.scatter(vs.obj, vs.data, x0, y, cx1, cy1, {alpha = SKIN.alpha})
    vs.geo = geo
    -- z-scores
    local zp, mp, sp = FUND.zscores(zin)
    local zgr, mg, sg = FUND.zscores(zg)
    local tx, ty = wide and (cx1 + 10 * s) or x0, wide and y or (cy1 + 6 * s)
    SKIN.text(tx, ty, "Z-SCORE  (across this set)", 11 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(tx + 150 * s, ty, "P/S", 11 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(tx + 230 * s, ty, "GROWTH", 11 * s, C.cyan, {kind = "mono_s", align = "right"})
    ty = ty + 18 * s
    for _, t in ipairs(labels) do
      if ty + 16 * s > y1 - 22 * s then break end
      local subj = t == sec.ticker
      SKIN.text(tx, ty, t, 13 * s, subj and C.amber or C.white, {kind = "mono_s"})
      SKIN.text(tx + 150 * s, ty, (zp[t] and (zp[t] > 0 and UP or zp[t] < 0 and DOWN or "") .. U.fmtNum(abs(zp[t]), 2)) or "-", 13 * s,
        C.white, {kind = "mono_s", align = "right"})
      SKIN.text(tx + 230 * s, ty, (zgr[t] and (zgr[t] > 0 and UP or zgr[t] < 0 and DOWN or "") .. U.fmtNum(abs(zgr[t]), 2)) or "-",
        13 * s, C.white, {kind = "mono_s", align = "right"})
      ty = ty + 17 * s
    end
    if mp then
      SKIN.text(tx, ty + 4 * s, ("mean P/S %.1f, growth %.0f%%"):format(mp, mg or 0), 11 * s, C.off, {kind = "mono_s", maxWidth = 250 * s})
    end
    local q = quoteOf(sec)
    if q then EQ.setStatus(panel, q.src, q.fetchedAt, sec, "last filed fiscal year; peers' 10-K data") end
    FN.footer(x0, y1, x1)
  end

  FN.register("RV", {
    subscribe = startPeer,
    draw = drawRv,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
  })

  ---------------------------------------------------------------- ANT: release flags on the price graphs
  -- Flags for ANT's GP, GPO and GPC: every model release (shown when it falls inside the data), the listing day and the
  -- closing of the IPO. Labels are the names from anthropic.com/news.
  function FUND.antEvents()
    local ev = {}
    if not DATA.ant then return ev end
    for _, m in ipairs(DATA.ant.models) do
      local t = U.parseDate(m.date)
      if t then ev[#ev + 1] = {t = t + 16 * 3600, label = m.name, color = C.amber} end
    end
    local listed = U.parseDate("2026-11-19")
    ev[#ev + 1] = {t = listed + 16 * 3600, label = "ANT listed on Nasdaq", color = C.cyan}
    ev[#ev + 1] = {t = listed + DAY + 16 * 3600, label = "IPO closed (full option)", color = C.cyan}
    return ev
  end

  for _, name in ipairs{"GP", "GPO", "GPC"} do
    local sp = CMD.mnemonics[name]
    local base = sp and sp.subscribe
    if base then
      sp.subscribe = function(panel)
        base(panel)
        if isAnt(panel.sec) and panel.vs and panel.vs.chart then CHART.set(panel.vs.chart, "events", FUND.antEvents()) end
      end
    end
  end

  ---------------------------------------------------------------- debug hook
  if CHOAM then
    -- CHOAM.debugFacts(cik, json): hands the FA cache facts in the shape {key = {rows = {{endDate, start, val, fy, fp, form,
    -- filed, accn}}}} and marks the CIK known on every panel showing that company. For checking the views in game when no
    -- SEC contact is set; the values come from the person running the check.
    function CHOAM.debugFacts(cik, json)
      if not CFG.get("debug") then return nil, "turn on the Debug hooks setting first" end
      local by = wum.json.decode(json)
      if type(by) ~= "table" then return nil, "bad json" end
      NET.sec.factsCache[cik] = {at = os.time(), F = {cik = cik, at = os.time(), by = by, errors = {}}}
      local n = 0
      for i = 1, 4 do
        local p = SHELL.panel(i)
        if p and p.sec and ST[p.owner] then
          ST[p.owner].cik = {ok = true, at = os.time(), data = cik}
          ST[p.owner].facts = nil
          n = n + 1
        end
      end
      return n
    end

    -- CHOAM.debugLink(accession, linkId): files a link id under a filing's accession, as the EDGAR feed would, so the
    -- click-to-browser path can be checked in game while the SEC sources need a contact. Core opens only ids it minted
    -- this session (any decoded feed item), so a made-up id answers "unknown".
    function CHOAM.debugLink(acc, id)
      if not CFG.get("debug") then return nil, "turn on the Debug hooks setting first" end
      if type(acc) ~= "string" or type(id) ~= "number" then return nil, "accession and link id" end
      LINKS[acc] = {linkId = math.floor(id), url = "debug"}
      return true
    end

    function CHOAM.debugFund(i)
      if not CFG.get("debug") then return nil, "turn on the Debug hooks setting first" end
      local p = SHELL.panel(i or SHELL.active())
      if not p then return nil, "no such panel" end
      local st = ST[p.owner] or {}
      local out = {fn = p.fn, text = p.res and p.res.text}
      if st.model then
        out.cols = {}
        for _, c in ipairs(st.model.cols) do out.cols[#out.cols + 1] = {end_ = c.endDate, revenue = c.vals.revenue} end
      end
      out.tab = st.tab
      out.rows = st.rows and #st.rows
      out.peers = {}
      for t, m in pairs(st.peers or {}) do out.peers[t] = m and {rev = m.rev, growth = m.growth} or false end
      return wum.json.encode(out)
    end
  end
end
