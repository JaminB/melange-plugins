-- The macro functions (src/88_fn_macro.lua): WEI world equity indices, ECO economic calendar, FXC cross-currency rates,
-- FX pairs, GC / CRVF yield curves, MMKT money markets, CMDTY commodities, CRYPTO and IMAP sector heat map. Each view is
-- registered on 45_cmd's mnemonic with FN.register; prices come from NET (the scheduler, quotes by subscription), the
-- rest from NET.macro (one dataset per source, fetched while a panel that needs it is on screen) and from FRED for the
-- ECO actuals. Nothing here invents a number: a cell with no data says so. Pure parts (market hours, the ECO window and
-- values, the CoinGecko parser, the IMAP items) are on FN.macro for the tests.
do
  local C = SKIN.C
  local M = {}
  FN.macro = M
  local floor, max, min, abs = math.floor, math.max, math.min, math.abs
  local fmt = string.format
  local SRC, MAC = NET.src, NET.macro

  ---------------------------------------------------------------- time zones and trading hours
  -- Sessions are local minutes after midnight. Only the NYSE calendar knows holidays (U.marketStatus); the others are
  -- weekday hours, and the tooltip on a state says so.
  local function lastSunday(year, month)
    local ny, nm = year, month + 1
    if nm == 13 then ny, nm = year + 1, 1 end
    local d = U.daysFromCivil(ny, nm, 1) - 1
    return d - U.weekdayOfDays(d)
  end
  local function firstSunday(year, month)
    local d = U.daysFromCivil(year, month, 1)
    return d + (7 - U.weekdayOfDays(d)) % 7
  end
  local function euDst(utc)
    local year = U.civilFromDays(floor(utc / 86400))
    return utc >= lastSunday(year, 3) * 86400 + 3600 and utc < lastSunday(year, 10) * 86400 + 3600
  end
  local function auDst(utc)   -- Sydney: first Sunday of October 02:00 AEST to first Sunday of April 03:00 AEDT
    local year = U.civilFromDays(floor(utc / 86400))
    return utc >= firstSunday(year, 10) * 86400 + 2 * 3600 - 10 * 3600
      or utc < firstSunday(year, 4) * 86400 + 3 * 3600 - 11 * 3600
  end
  M.ZONES = {
    NY = function(utc) return U.nyOffset(utc), U.nyIsDst(utc) and "EDT" or "EST" end,
    UK = function(utc) if euDst(utc) then return 3600, "BST" end return 0, "GMT" end,
    EU = function(utc) if euDst(utc) then return 7200, "CEST" end return 3600, "CET" end,
    BR = function() return -3 * 3600, "BRT" end,
    MX = function() return -6 * 3600, "CST" end,
    JP = function() return 9 * 3600, "JST" end,
    KR = function() return 9 * 3600, "KST" end,
    HK = function() return 8 * 3600, "HKT" end,
    CN = function() return 8 * 3600, "CST" end,
    TW = function() return 8 * 3600, "CST" end,
    SG = function() return 8 * 3600, "SGT" end,
    IN = function() return 19800, "IST" end,
    AU = function(utc) if auDst(utc) then return 11 * 3600, "AEDT" end return 10 * 3600, "AEST" end,
  }
  function M.offsetOf(zone, utc)
    local f = M.ZONES[zone] or M.ZONES.NY
    return f(utc)
  end

  -- Local wall-clock time to UTC (the repeated or skipped hour of a change does not matter for a schedule).
  function M.localToUtc(zone, y, mo, d, hh, mm)
    local naive = U.daysFromCivil(y, mo, d) * 86400 + hh * 3600 + (mm or 0) * 60
    local off = M.offsetOf(zone, naive - M.offsetOf(zone, naive))
    return naive - off
  end

  -- A broken-down local time: {hour, min, wday (0 = Sunday), mins (after midnight), abbr}.
  function M.localTime(zone, utc)
    local off, abbr = M.offsetOf(zone, utc)
    local loc = floor(utc) + off
    local days = loc // 86400
    local rem = loc - days * 86400
    return {hour = rem // 3600, min = (rem // 60) % 60, wday = U.weekdayOfDays(days), mins = rem // 60, abbr = abbr}
  end

  local US = {zone = "NY", nyse = true, sessions = {{570, 960}}}
  M.MARKETS = {
    ["^GSPC"] = US, ["^NDX"] = US, ["^DJI"] = US, ["^IXIC"] = US, ["^RUT"] = US, ["^VIX"] = US,
    ["^GSPTSE"] = {zone = "NY", sessions = {{570, 960}}},
    ["^BVSP"] = {zone = "BR", sessions = {{600, 1020}}},
    ["^MXX"] = {zone = "MX", sessions = {{510, 900}}},
    ["^FTSE"] = {zone = "UK", sessions = {{480, 990}}},
    ["^GDAXI"] = {zone = "EU", sessions = {{540, 1050}}},
    ["^FCHI"] = {zone = "EU", sessions = {{540, 1050}}},
    ["^STOXX50E"] = {zone = "EU", sessions = {{540, 1050}}},
    ["^IBEX"] = {zone = "EU", sessions = {{540, 1050}}},
    ["FTSEMIB.MI"] = {zone = "EU", sessions = {{540, 1050}}},
    ["^SSMI"] = {zone = "EU", sessions = {{540, 1050}}},
    ["^N225"] = {zone = "JP", sessions = {{540, 690}, {750, 930}}},
    ["^HSI"] = {zone = "HK", sessions = {{570, 720}, {780, 960}}},
    ["000001.SS"] = {zone = "CN", sessions = {{570, 690}, {780, 900}}},
    ["^AXJO"] = {zone = "AU", sessions = {{600, 960}}},
    ["^KS11"] = {zone = "KR", sessions = {{540, 930}}},
    ["^BSESN"] = {zone = "IN", sessions = {{555, 930}}},
    ["^TWII"] = {zone = "TW", sessions = {{540, 810}}},
    ["^STI"] = {zone = "SG", sessions = {{540, 1020}}},
  }

  -- "open" | "closed" | "lunch" at a UTC instant, with the local clock text "HH:MM ABBR".
  function M.marketState(sym, utc)
    local mk = M.MARKETS[sym]
    if not mk then return nil end
    local t = M.localTime(mk.zone, utc)
    local clock = fmt("%02d:%02d %s", t.hour, t.min, t.abbr)
    if mk.nyse then
      local st = U.marketStatus(utc)
      return st == "open" and "open" or "closed", clock
    end
    if t.wday == 0 or t.wday == 6 then return "closed", clock end
    local s = mk.sessions
    for i, ses in ipairs(s) do
      if t.mins >= ses[1] and t.mins < ses[2] then return "open", clock end
    end
    if #s == 2 and t.mins >= s[1][2] and t.mins < s[2][1] then return "lunch", clock end
    return "closed", clock
  end

  ---------------------------------------------------------------- datasets: fetched while a panel that shows them draws
  local DS = {}
  M.datasets = DS
  local function ds(name)
    local d = DS[name]
    if not d then
      d = {fails = 0, nextAt = 0}
      DS[name] = d
    end
    return d
  end

  -- Starts the loader when the data is older than `every` seconds (or missing) and no load runs. loader(cb) calls
  -- cb(data) or cb(nil, err). A failure waits 60 s, 2 min, ... at most 15 min before the next try; the old data stays.
  local function pull(name, every, loader)
    local d = ds(name)
    local now = os.time()
    if d.loading and now - (d.startedAt or now) > 120 then d.loading = false end
    if d.loading then return d end
    if d.nextAt > now then return d end
    if d.data ~= nil and d.at and now - d.at < every then return d end
    d.loading, d.startedAt = true, now
    -- a loader may hand over a first part early (progress): drawn while the rest still loads
    loader(function(data, err)
      d.loading = false
      if data ~= nil then
        d.data, d.at, d.err, d.fails, d.nextAt = data, os.time(), nil, 0, 0
        d.rev = (d.rev or 0) + 1
      else
        d.err = err or {error = "nodata"}
        d.fails = d.fails + 1
        d.nextAt = os.time() + min(900, 60 * (1 << min(d.fails - 1, 4)))
      end
    end, function(part)
      if part ~= nil and d.loading then
        d.data, d.at = part, os.time()
        d.rev = (d.rev or 0) + 1
      end
    end)
    return d
  end
  M.pull = pull

  local ERR_TEXT = {
    ["needs-key"] = "needs a key", ["needs-contact"] = "needs a contact", ["not-allowed"] = "is not allowed",
    consent = "is waiting for your consent", disabled = "network feeds are off", offline = "you chose Keep offline",
    unavailable = "network feeds are not available", undeclared = "is not declared", cooldown = "is cooling down",
    network = "did not answer", status = "answered with an error", decode = "answered with something unreadable",
    nodata = "has no data", busy = "is busy", blocked = "was blocked",
  }
  local function errText(err, name)
    name = name or "source"
    if type(err) ~= "table" then return name .. " has no data yet" end
    local why = ERR_TEXT[err.error] or tostring(err.error or "error")
    if err.setup then return name .. " " .. why .. " (SRC <GO>)" end
    return name .. " " .. why
  end
  M.errText = errText

  -- The attribution lines core carries for these sources, joined.
  local function attrOf(ids)
    local rows = FN.srcData and FN.srcData().rows or {}
    local out = {}
    for _, id in ipairs(ids) do
      for _, r in ipairs(rows) do
        if r.id == id and type(r.attribution) == "string" and r.attribution ~= "" then
          out[#out + 1] = r.attribution
          break
        end
      end
    end
    return table.concat(out, "; ")
  end
  M.attrOf = attrOf

  -- panel.status for the status line, refreshed once a second.
  local function setStatus(panel, st)
    local now = os.time()
    if panel._stAt == now then return end
    panel._stAt = now
    panel.status = st
  end

  ---------------------------------------------------------------- quote cells
  local function secOf(text)
    local r = CMD.parse(text, {})
    return r and r.sec or nil
  end

  -- {last, chg, pct, q, state, text} for a security; the price text of a cell that has no quote is in `text`.
  local function cellOf(sec)
    local q = MODEL.quote(sec.sym)
    if q and q.last then return {q = q, last = q.last, chg = q.chg, pct = q.chgPct, stale = q.stale} end
    local state, text = NET.priceState(sec)
    return {state = state, text = text}
  end

  local function signRgb(v)
    if not v or v == 0 then return C.white end
    return v > 0 and C.up or C.down
  end

  local function priceText(v)
    if not v then return "-" end
    local a = abs(v)
    if a >= 1000 then return U.fmtNum(v, 2) end
    return U.fmtPrice(v)
  end

  local function noDataText(cell)
    if cell.state == "wait" then return "..." end
    if cell.state == "nodata" then return "n/a" end
    return "-"
  end

  -- Whether none of the rows has a quote and the reason is a missing setup: one message instead of a screen of dashes.
  local function setupMessage(rows, cellFn)
    local first
    for _, it in ipairs(rows) do
      if it.sec then
        local c = cellFn(it)
        if c.q then return nil end
        first = first or c
      end
    end
    if first and (first.state == "setup" or first.state == "cooling") then return first.text, first.state end
  end

  ---------------------------------------------------------------- generic monitor (WEI, CMDTY, FX, CRYPTO)
  -- cols: {id, label, w (pixels at scale 1; flex = true takes the rest), prio (lower stays longer), align}.
  local function pickCols(cols, width, s)
    local chosen = {}
    local used = 0
    local flexMin = 90 * s
    for prio = 1, 9 do
      for _, c in ipairs(cols) do
        if c.prio == prio and not chosen[c.id] then
          local w = c.flex and flexMin or c.w * s
          if used + w <= width then
            chosen[c.id] = true
            used = used + w
          end
        end
      end
    end
    local list, fixed, flex = {}, 0, nil
    for _, c in ipairs(cols) do
      if chosen[c.id] then
        list[#list + 1] = c
        if c.flex then flex = c else fixed = fixed + c.w * s end
      end
    end
    local flexW = max(0, width - fixed)
    if not flex and #list > 0 then flexW = 0 end
    local x = 0
    for _, c in ipairs(list) do
      c.x0 = x
      c.pw = c.flex and flexW or c.w * s
      x = x + c.pw
    end
    return list
  end

  local function drawHeaderRow(list, x0, y, s)
    for _, c in ipairs(list) do
      if c.label ~= "" then
        local cx0, cx1 = x0 + c.x0, x0 + c.x0 + c.pw
        if c.align == "right" then
          SKIN.text(cx1 - 6 * s, y, c.label, 11 * s, C.cyan, {kind = "mono_s", align = "right", maxWidth = c.pw - 8 * s})
        else
          SKIN.text(cx0 + 4 * s, y, c.label, 11 * s, C.cyan, {kind = "mono_s", maxWidth = c.pw - 8 * s})
        end
      end
    end
  end

  -- rows: {hdr = "Americas", right = "09:31 EST"} or {sec, ticker, name, ...}. cell(id, it, cx0, y0, cx1, y1, s) draws
  -- one cell. Clicking an item loads "<ticker> <key> GP".
  local function monitor(panel, id, x0, y0, x1, y1, rows, cols, cell, opts)
    local s = SKIN.s
    local list = pickCols(cols, x1 - x0 - 16 * s, s)
    drawHeaderRow(list, x0, y0 + 2 * s, s)
    local rowH = 22 * s
    local top = y0 + 20 * s
    FN.list(panel, id .. "." .. panel.i, x0, top, x1, y1 - 2 * s, #rows, rowH, function(i, rx0, ry0, rx1, ry1)
      local it = rows[i]
      if it.hdr then
        SKIN.rect(rx0, ry0 + 1, rx1, ry1 - 1, C.grid, 0.9)
        SKIN.text(rx0 + 4 * s, ry0, it.hdr, 13 * s, C.amber, {kind = "tag", vcenter = ry1 - ry0})
        if it.right then
          SKIN.text(rx1 - 6 * s, ry0, it.right, 12 * s, it.rightRgb or C.off, {kind = "mono_s", align = "right",
            vcenter = ry1 - ry0})
        end
        return
      end
      local rid = id .. "." .. panel.i .. "." .. i
      local hover = W.inside(rx0, ry0, rx1, ry1) and W.active
      if hover then SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.7) end
      if it.sec then
        W.region(rid, rx0, ry0, rx1, ry1)
        local fl = MODEL.flashOf(it.sec.sym)
        if fl ~= 0 then SKIN.rect(rx0, ry0 + 1, rx1, ry1 - 1, fl > 0 and C.up or C.down, 0.22) end
        local c = W.clicked(rid)
        if c then
          local key = CMD.KEYDEF and CMD.KEYDEF[it.sec.key] and CMD.KEYDEF[it.sec.key].label or it.sec.key
          U.emit("shell.load", panel, it.sec.ticker .. " " .. key .. " GP", false)
        end
      end
      for _, col in ipairs(list) do
        cell(col.id, it, rx0 + col.x0, ry0, rx0 + col.x0 + col.pw, ry1, s, col)
      end
    end)
  end

  -- Shared cells: ticker, name, last, chg, pct, spark, drawn from the item's quote.
  local function textCell(col, x0, y0, x1, y1, s, str, rgb, size)
    if col.align == "right" then
      SKIN.text(x1 - 6 * s, y0, str, (size or 14) * s, rgb, {align = "right", vcenter = y1 - y0, maxWidth = x1 - x0 - 8 * s})
    else
      SKIN.text(x0 + 4 * s, y0, str, (size or 14) * s, rgb, {vcenter = y1 - y0, maxWidth = x1 - x0 - 8 * s})
    end
  end

  -- FX prices need their own decimals: 1.0975, 19.680, 159.26.
  local function fxPrice(v)
    if not v then return "-" end
    local a = abs(v)
    return U.fmtNum(v, a >= 100 and 2 or a >= 10 and 3 or 4)
  end

  local function quoteCell(id, it, x0, y0, x1, y1, s, col)
    if not it.sec then return false end
    local c = cellOf(it.sec)
    if id == "tick" then
      textCell(col, x0, y0, x1, y1, s, it.ticker, C.amber)
    elseif id == "name" then
      textCell(col, x0, y0, x1, y1, s, it.name or "", C.white, 13)
    elseif id == "last" then
      textCell(col, x0, y0, x1, y1, s, c.last and (it.fx and fxPrice(c.last) or priceText(c.last)) or noDataText(c),
        c.stale and C.off or C.white)
    elseif id == "chg" then
      textCell(col, x0, y0, x1, y1, s, c.last and U.fmtChg(c.chg, abs(c.last or 0) < 10 and 4 or 2) or "", signRgb(c.chg))
    elseif id == "pct" then
      textCell(col, x0, y0, x1, y1, s, c.last and U.fmtPct(c.pct) or "", signRgb(c.pct))
    elseif id == "spark" then
      local vals = MODEL.spark(it.sec.sym)
      if vals and #vals > 1 then
        CHART.spark(it.sec.sym .. "|" .. (it.pid or ""), vals, x0 + 4 * s, y0 + 3 * s, 48 * s, 16 * s,
          {base = c.q and c.q.prev})
      end
    else
      return false
    end
    return true
  end

  local function quoteStatus(panel, src, secs, delay, extra)
    local newest
    for _, sec in ipairs(secs) do
      local q = MODEL.quote(sec.sym)
      if q and q.fetchedAt and (not newest or q.fetchedAt > newest) then newest = q.fetchedAt end
    end
    setStatus(panel, {src = src, delayMin = delay, fetchedAt = newest, attribution = extra})
  end

  local function secsOfRows(rows)
    local out = {}
    for _, it in ipairs(rows) do
      if it.sec then out[#out + 1] = it.sec end
    end
    return out
  end

  local function universeOf(key)
    local out = {}
    for _, r in ipairs(DATA.universe) do
      if r.k == key then out[#out + 1] = r end
    end
    return out
  end

  ---------------------------------------------------------------- WEI
  M.WEI_REGIONS = {americas = "Americas", emea = "EMEA", asia = "Asia-Pacific"}
  local REGION_ORDER = {"Americas", "EMEA", "Asia-Pacific"}
  local PICK = {americas = "Americas", emea = "EMEA", asia = "Asia-Pacific"}
  M.ytd = {}          -- sym -> {pct, at}
  local weiPanels = {}

  -- The index list: every INDEX in the universe that has a region and trading hours (VIX is a volatility gauge, not an
  -- equity index, and stays out).
  function M.weiItems()
    local out = {}
    for _, r in ipairs(universeOf("INDEX")) do
      if r.region and r.y ~= "^VIX" then
        out[#out + 1] = {ticker = r.t, name = r.n, sym = r.y, region = r.region}
      end
    end
    return out
  end

  local function weiRows(pick)
    local items = M.weiItems()
    local rows, secs = {}, {}
    for _, region in ipairs(REGION_ORDER) do
      if not pick or PICK[pick] == region then
        local hdr = {hdr = region, region = region, group = true}
        rows[#rows + 1] = hdr
        for _, it in ipairs(items) do
          if it.region == region then
            local sec = secOf(it.ticker .. " Index")
            if sec then
              rows[#rows + 1] = {sec = sec, ticker = it.ticker, name = it.name, region = region, pid = "wei"}
              secs[#secs + 1] = sec
            end
          end
        end
      end
    end
    return rows, secs
  end

  local function weiCell(id, it, x0, y0, x1, y1, s, col)
    if id == "ytd" then
      local y = M.ytd[it.sec.sym]
      textCell(col, x0, y0, x1, y1, s, y and U.fmtPct(y.pct) or "-", y and signRgb(y.pct) or C.off)
    elseif id == "state" then
      local st, clock = M.marketState(it.sec.sym, os.time())
      if st then
        local label = st == "open" and "OPEN" or st == "lunch" and "LUNCH" or "SHUT"
        local rgb = st == "open" and C.up or st == "lunch" and C.amber or C.off
        -- the state is a word and a shape, never only a colour: a filled square for open, hollow for the rest
        local sq = 7 * s
        local cy = (y0 + y1) / 2
        SKIN.rect(x0 + 5 * s, cy - sq / 2, x0 + 5 * s + sq, cy + sq / 2, rgb, st == "open" and 1 or 0.35)
        SKIN.text(x0 + 16 * s, y0, label, 11 * s, rgb, {kind = "mono_s", vcenter = y1 - y0})
        SKIN.text(x1 - 6 * s, y0, clock, 11 * s, C.off, {kind = "mono_s", align = "right", vcenter = y1 - y0,
          maxWidth = x1 - x0 - 60 * s})
      end
    else
      quoteCell(id, it, x0, y0, x1, y1, s, col)
    end
  end

  local WEI_COLS = {
    {id = "tick", label = "INDEX", w = 78, prio = 1},
    {id = "last", label = "LAST", w = 92, prio = 1, align = "right"},
    {id = "pct", label = "%CHG", w = 74, prio = 1, align = "right"},
    {id = "state", label = "OPEN / LOCAL TIME", w = 190, prio = 3},
    {id = "spark", label = "1D", w = 58, prio = 2},
    {id = "ytd", label = "YTD", w = 72, prio = 4, align = "right"},
    {id = "chg", label = "CHG", w = 92, prio = 5, align = "right"},
    {id = "name", label = "NAME", w = 160, prio = 6, flex = true},
  }

  local function weiPrepare(panel)
    if panel.macro and panel.macro.pick == (panel.opts and panel.opts.pick) then return panel.macro end
    local rows, secs = weiRows(panel.opts and panel.opts.pick)
    panel.macro = {rows = rows, secs = secs, pick = panel.opts and panel.opts.pick}
    return panel.macro
  end

  FN.register("WEI", {
    subscribe = function(panel)
      panel.macro = nil
      local m = weiPrepare(panel)
      weiPanels[panel.owner] = true
      NET.subscribe(panel.owner, {kind = "quote", secs = m.secs, every = 60})
    end,
    unsubscribe = function(panel)
      weiPanels[panel.owner] = nil
      NET.unsubscribe(panel.owner)
      panel.macro = nil
    end,
    caption = function(panel)
      local p = panel.opts and panel.opts.pick
      return "WEI  World Equity Indices" .. (p and (" - " .. PICK[p]) or "")
    end,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
    draw = function(panel, x0, y0, x1, y1)
      local m = weiPrepare(panel)
      local now = os.time()
      -- region headers carry the region's local time and how many of its markets are open
      for _, it in ipairs(m.rows) do
        if it.group then
          local n, open = 0, 0
          for _, r in ipairs(m.rows) do
            if r.sec and r.region == it.region then
              n = n + 1
              local st = M.marketState(r.sec.sym, now)
              if st == "open" then open = open + 1 end
            end
          end
          local first
          for _, r in ipairs(m.rows) do
            if r.sec and r.region == it.region then first = r.sec.sym break end
          end
          local _, clock = M.marketState(first, now)
          it.right = fmt("%d of %d open   %s", open, n, clock or "")
          it.rightRgb = open > 0 and C.up or C.off
        end
      end
      local msg, st = setupMessage(m.rows, function(it) return cellOf(it.sec) end)
      if msg then
        FN.message(x0, y0, x1, y1, msg, C.amber, "Indices need a price source. Open SRC <GO> to set one up.")
        FN.footer(x0, y1, x1)
        return
      end
      monitor(panel, "wei", x0, y0, x1, y1 - 18 * SKIN.s, m.rows, WEI_COLS, weiCell)
      quoteStatus(panel, "Yahoo Finance", m.secs, 15, "Market hours are weekdays; holidays only for NYSE")
      FN.footer(x0, y1, x1)
    end,
  })

  -- YTD for the indices on screen: one extra spark request (range ytd, daily) per 20 symbols, hourly. The change is
  -- against the close before the first bar of the year when Yahoo says it, else the first close of the year.
  local function ytdPct(data, sym)
    local e, base, closes
    if type(data) ~= "table" then return nil end
    if type(data.spark) == "table" and type(data.spark.result) == "table" then
      for _, r in ipairs(data.spark.result) do
        if r.symbol == sym and type(r.response) == "table" and type(r.response[1]) == "table" then
          local resp = r.response[1]
          local meta = type(resp.meta) == "table" and resp.meta or {}
          base = MODEL.num(meta.chartPreviousClose)
          local q = resp.indicators and resp.indicators.quote and resp.indicators.quote[1]
          closes = type(q) == "table" and q.close or nil
        end
      end
    else
      e = data[sym]
      if type(e) == "table" then
        base, closes = MODEL.num(e.chartPreviousClose), e.close
      end
    end
    if type(closes) ~= "table" then return nil end
    local first, last
    for i = 1, #closes do
      local v = MODEL.num(closes[i])
      if v then
        first = first or v
        last = v
      end
    end
    base = base or first
    if not (last and base and base ~= 0) then return nil end
    return (last / base - 1) * 100
  end
  M.ytdPct = ytdPct

  NET.addPlanner(function(now)
    if CFG.get("equitySource") ~= "yahoo" then return {} end
    local wanted = {}
    for owner in pairs(weiPanels) do
      local sub = NET.subscription(owner)
      if sub then
        for _, sec in ipairs(sub.secs or {}) do wanted[sec.sym] = true end
      end
    end
    if next(wanted) == nil then return {} end
    -- only what an active WEI subscription holds (the scheduler's gate: visible panels, an open terminal)
    local items = NET.quoteSet(function(sec) return wanted[sec.sym] == true end)
    local out, syms = {}, {}
    for _, it in ipairs(items) do syms[#syms + 1] = it.sym end
    for i = 1, #syms, 20 do
      local chunk = {}
      for j = i, min(i + 19, #syms) do chunk[#chunk + 1] = syms[j] end
      out[#out + 1] = {id = "wei.ytd:" .. i, source = "yahoo-chart", every = 3600, ttl = 1800, prio = "low",
        sig = table.concat(chunk, ","), path = "/v8/finance/spark",
        query = {symbols = table.concat(chunk, ","), range = "ytd", interval = "1d"},
        onData = function(data)
          for _, sym in ipairs(chunk) do
            local p = ytdPct(data, sym)
            if p then M.ytd[sym] = {pct = p, at = os.time()} end
          end
        end}
    end
    return out
  end)

  ---------------------------------------------------------------- CMDTY and FX monitors
  local GROUP_NAMES = {energy = "Energy", metals = "Metals", ags = "Agriculture"}
  local cmdtyCache

  local function cmdtyRows()
    if cmdtyCache then return cmdtyCache.rows, cmdtyCache.secs end
    local rows, secs = {}, {}
    for _, g in ipairs{"energy", "metals", "ags"} do
      rows[#rows + 1] = {hdr = GROUP_NAMES[g]}
      for _, r in ipairs(universeOf("CMDTY")) do
        if r.group == g then
          local sec = secOf(r.t .. " Comdty")
          if sec then
            rows[#rows + 1] = {sec = sec, ticker = r.t, name = r.n, pid = "cm"}
            secs[#secs + 1] = sec
          end
        end
      end
    end
    cmdtyCache = {rows = rows, secs = secs}
    return rows, secs
  end

  local COMMON_COLS = {
    {id = "tick", label = "SYMBOL", w = 78, prio = 1},
    {id = "last", label = "LAST", w = 100, prio = 1, align = "right"},
    {id = "pct", label = "%CHG", w = 76, prio = 1, align = "right"},
    {id = "spark", label = "1D", w = 58, prio = 2},
    {id = "chg", label = "CHG", w = 92, prio = 3, align = "right"},
    {id = "name", label = "NAME", w = 160, prio = 4, flex = true},
  }

  local function monitorView(name, rowsFn, caption, srcText, hint, idp)
    FN.register(name, {
      subscribe = function(panel)
        local _, secs = rowsFn(panel)
        NET.subscribe(panel.owner, {kind = "quote", secs = secs, every = 60})
      end,
      caption = caption,
      onKey = function(panel, action) return FN.scrollKey(panel, action) end,
      draw = function(panel, x0, y0, x1, y1)
        local rows, secs = rowsFn(panel)
        local msg = setupMessage(rows, function(it) return cellOf(it.sec) end)
        if msg then
          FN.message(x0, y0, x1, y1, msg, C.amber, hint)
          FN.footer(x0, y1, x1)
          return
        end
        monitor(panel, idp, x0, y0, x1, y1 - 18 * SKIN.s, rows, COMMON_COLS, quoteCell)
        quoteStatus(panel, srcText, secs, 15)
        FN.footer(x0, y1, x1)
      end,
    })
  end

  monitorView("CMDTY", cmdtyRows, function() return "CMDTY  Commodities" end, "Yahoo Finance (futures)",
    "Futures need a price source. Open SRC <GO> to set one up.", "cmdty")

  -- FX: every pair of the universe; "EURUSD Curncy FX" puts that pair first with a bigger spark.
  local fxCache
  local function fxRows(panel)
    if not fxCache then
      local rows, secs = {}, {}
      for _, r in ipairs(universeOf("CRNCY")) do
        local sec = secOf(r.t .. " Curncy")
        if sec then
          rows[#rows + 1] = {sec = sec, ticker = r.t, name = r.n, pid = "fx", fx = true}
          secs[#secs + 1] = sec
        end
      end
      fxCache = {rows = rows, secs = secs}
    end
    -- "EURUSD Curncy FX" puts that pair first
    local pick = panel and panel.sec and panel.sec.sym
    if pick and fxCache.pick ~= pick then
      local rows = {}
      for _, it in ipairs(fxCache.base or fxCache.rows) do rows[#rows + 1] = it end
      fxCache.base = fxCache.base or fxCache.rows
      for i, it in ipairs(rows) do
        if it.sec.sym == pick then
          table.remove(rows, i)
          table.insert(rows, 1, it)
          break
        end
      end
      fxCache.rows, fxCache.pick = rows, pick
    end
    return fxCache.rows, fxCache.secs
  end
  monitorView("FX", fxRows, function(panel)
    return "FX  " .. (panel.sec and panel.sec.ticker or "Currency pairs")
  end, "Yahoo Finance (FX)", "FX needs a price source. Open SRC <GO> to set one up.", "fx")

  ---------------------------------------------------------------- CRYPTO
  M.COINS = {"BTC", "ETH", "SOL", "XRP", "ADA", "DOGE", "AVAX", "LINK", "DOT", "LTC"}
  local cryptoCache

  local function cryptoRows()
    if cryptoCache then return cryptoCache.rows, cryptoCache.secs end
    local rows, secs = {}, {}
    for _, t in ipairs(M.COINS) do
      local sec = secOf(t .. " Crypto")
      if sec then
        local name
        for _, r in ipairs(universeOf("CRYPTO")) do
          if r.t == t then name = r.n end
        end
        rows[#rows + 1] = {sec = sec, ticker = t, name = name, pid = "cr"}
        secs[#secs + 1] = sec
      end
    end
    cryptoCache = {rows = rows, secs = secs}
    return rows, secs
  end

  -- CoinGecko /coins/markets -> {[SYMBOL] = {price, mcap, vol, chg24, chg7d, spark = {...7 days, hourly}, name}}.
  function M.parseCoinGecko(data)
    if type(data) ~= "table" then return nil end
    local out, n = {}, 0
    for _, r in ipairs(data) do
      if type(r) == "table" and type(r.symbol) == "string" then
        local sp = type(r.sparkline_in_7d) == "table" and r.sparkline_in_7d.price
        local e = {price = MODEL.num(r.current_price), mcap = MODEL.num(r.market_cap), vol = MODEL.num(r.total_volume),
          chg24 = MODEL.num(r.price_change_percentage_24h_in_currency) or MODEL.num(r.price_change_percentage_24h),
          chg7d = MODEL.num(r.price_change_percentage_7d_in_currency), name = type(r.name) == "string" and r.name or nil}
        if type(sp) == "table" then
          local pts = {}
          for i = 1, #sp do
            local v = MODEL.num(sp[i])
            if v then pts[#pts + 1] = v end
          end
          if #pts > 1 then e.spark = pts end
        end
        local sym = r.symbol:upper()
        if not out[sym] then
          out[sym] = e
          n = n + 1
        end
      end
    end
    return n > 0 and out or nil
  end

  function M.fetchCoinGecko(cb)
    SRC.call("coingecko", {
      path = "/api/v3/coins/markets", ttl = 300,
      query = {vs_currency = "usd", order = "market_cap_desc", per_page = "100", page = "1", sparkline = "true",
        price_change_percentage = "24h,7d"},
    }, function(res)
      if not res.ok then return cb(nil, res) end
      local o = M.parseCoinGecko(res.data)
      if not o then return cb(nil, {ok = false, error = "decode"}) end
      o.fetchedAt = res.fetchedAt
      cb(o)
    end)
  end

  local function cryptoCell(id, it, x0, y0, x1, y1, s, col)
    local c = cellOf(it.sec)
    local g = DS.coingecko and DS.coingecko.data and DS.coingecko.data[it.ticker]
    if id == "tick" then
      textCell(col, x0, y0, x1, y1, s, it.ticker, C.amber)
    elseif id == "name" then
      textCell(col, x0, y0, x1, y1, s, it.name or "", C.white, 13)
    elseif id == "last" then
      if c.last then textCell(col, x0, y0, x1, y1, s, priceText(c.last), c.stale and C.off or C.white)
      elseif g and g.price then textCell(col, x0, y0, x1, y1, s, priceText(g.price), C.off)
      else textCell(col, x0, y0, x1, y1, s, noDataText(c), C.off) end
    elseif id == "pct" then
      local v = c.last and c.pct or (g and g.chg24)
      textCell(col, x0, y0, x1, y1, s, v and U.fmtPct(v) or "-", signRgb(v))
    elseif id == "chg7" then
      textCell(col, x0, y0, x1, y1, s, g and g.chg7d and U.fmtPct(g.chg7d) or "-", signRgb(g and g.chg7d))
    elseif id == "vol" then
      local v = g and g.vol or (c.q and c.q.vol and c.q.last and c.q.vol * c.q.last)
      textCell(col, x0, y0, x1, y1, s, v and ("$" .. U.fmtCompact(v)) or "-", C.white)
    elseif id == "mcap" then
      textCell(col, x0, y0, x1, y1, s, g and g.mcap and ("$" .. U.fmtCompact(g.mcap)) or "-", C.white)
    elseif id == "spark" then
      local vals = g and g.spark
      if vals then
        CHART.spark(it.ticker .. "|cg", vals, x0 + 4 * s, y0 + 3 * s, 48 * s, 16 * s, {base = vals[1], rev = DS.coingecko.rev})
      else
        local v = MODEL.spark(it.sec.sym)
        if v and #v > 1 then CHART.spark(it.ticker .. "|cb", v, x0 + 4 * s, y0 + 3 * s, 48 * s, 16 * s) end
      end
    end
  end

  local CRYPTO_COLS = {
    {id = "tick", label = "COIN", w = 64, prio = 1},
    {id = "last", label = "PRICE (USD)", w = 112, prio = 1, align = "right"},
    {id = "pct", label = "24H", w = 72, prio = 1, align = "right"},
    {id = "spark", label = "7D", w = 58, prio = 2},
    {id = "vol", label = "VOLUME 24H", w = 96, prio = 3, align = "right"},
    {id = "mcap", label = "MKT CAP", w = 96, prio = 3, align = "right"},
    {id = "chg7", label = "7D %", w = 72, prio = 4, align = "right"},
    {id = "name", label = "NAME", w = 120, prio = 5, flex = true},
  }

  FN.register("CRYPTO", {
    subscribe = function(panel)
      local _, secs = cryptoRows()
      NET.subscribe(panel.owner, {kind = "quote", secs = secs, every = 30})
    end,
    caption = function() return "CRYPTO  Coins" end,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
    draw = function(panel, x0, y0, x1, y1)
      local s = SKIN.s
      local rows, secs = cryptoRows()
      local cg = pull("coingecko", 300, M.fetchCoinGecko)
      local msg = setupMessage(rows, function(it) return cellOf(it.sec) end)
      if msg then
        FN.message(x0, y0, x1, y1, msg, C.amber, "Crypto prices come from Coinbase or Kraken. Open SRC <GO> to allow one.")
        FN.footer(x0, y1, x1)
        return
      end
      monitor(panel, "crypto", x0, y0, x1, y1 - 18 * s, rows, CRYPTO_COLS, cryptoCell)
      local note
      if not cg.data and cg.err then note = "CoinGecko: " .. errText(cg.err, "CoinGecko"):gsub("^CoinGecko ", "") end
      quoteStatus(panel, "Coinbase", secs, 0, (attrOf{"coingecko"} ~= "" and attrOf{"coingecko"} or "Data provided by CoinGecko")
        .. (note and ("  " .. note) or ""))
      FN.footer(x0, y1, x1)
    end,
  })

  ---------------------------------------------------------------- MMKT
  local function mmktLoader(cb)
    local out, errs, left = {}, {}, 2
    local function done()
      left = left - 1
      if left > 0 then return end
      if out.rates or out.bills then return cb(out) end
      cb(nil, errs.rates or errs.bills)
    end
    MAC.fetchRates(function(r, e)
      out.rates, errs.rates = r, e and next(e) and select(2, next(e)) or nil
      done()
    end)
    MAC.fetchBills(function(b, e)
      out.bills, errs.bills = b, e
      done()
    end)
  end

  local function mmktRows(data)
    local rows = {}
    local r = data and data.rates
    if r then
      rows[#rows + 1] = {hdr = "Overnight reference rates (NY Fed)"}
      for _, d in ipairs(MAC.NYFED) do
        local x = r[d.id]
        if x then
          rows[#rows + 1] = {kind = "rate", id = d.id, x = x}
        else
          rows[#rows + 1] = {kind = "rate", id = d.id}
        end
      end
    end
    local b = data and data.bills
    if b then
      rows[#rows + 1] = {hdr = "Average interest rates on Treasury securities", right = b.date}
      local names = {}
      for desc in pairs(b.rates or {}) do names[#names + 1] = desc end
      table.sort(names)
      for _, n in ipairs(names) do rows[#rows + 1] = {kind = "avg", id = n, v = b.rates[n]} end
    end
    return rows
  end
  M.mmktRows = mmktRows

  local mmktCache

  FN.register("MMKT", {
    subscribe = function(panel) DS.mmkt = DS.mmkt or {fails = 0, nextAt = 0} end,
    caption = function() return "MMKT  Money markets" end,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
    draw = function(panel, x0, y0, x1, y1)
      local s = SKIN.s
      local d = pull("mmkt", 3600, mmktLoader)
      if not d.data then
        if d.err then FN.message(x0, y0, x1, y1, errText(d.err, "Money-market data"), C.amber, "SRC <GO> shows each source's state.")
        else FN.message(x0, y0, x1, y1, "Loading money-market rates...", C.white) end
        setStatus(panel, {src = "NY Fed, Treasury Fiscal Data"})
        FN.footer(x0, y1, x1)
        return
      end
      if not mmktCache or mmktCache.rev ~= d.rev then mmktCache = {rev = d.rev, rows = mmktRows(d.data)} end
      local rows = mmktCache.rows
      local cx = {0, 150, 260, 350, 450, 560, 660}
      SKIN.text(x0 + 4 * s, y0 + 2 * s, "RATE", 11 * s, C.cyan, {kind = "mono_s"})
      for i, lab in ipairs{"% ", "CHG BP", "DATE", "P25 - P75", "VOLUME $B", "TARGET"} do
        if x0 + cx[i + 1] * s < x1 - 60 * s then SKIN.text(x0 + cx[i + 1] * s, y0 + 2 * s, lab, 11 * s, C.cyan, {kind = "mono_s"}) end
      end
      FN.list(panel, "mmkt." .. panel.i, x0, y0 + 20 * s, x1, y1 - 20 * s, #rows, 22 * s, function(i, rx0, ry0, rx1, ry1)
        local it = rows[i]
        local h = ry1 - ry0
        if it.hdr then
          SKIN.rect(rx0, ry0 + 1, rx1, ry1 - 1, C.grid, 0.9)
          SKIN.text(rx0 + 4 * s, ry0, it.hdr, 13 * s, C.amber, {kind = "tag", vcenter = h, maxWidth = rx1 - rx0 - 120 * s})
          if it.right then SKIN.text(rx1 - 6 * s, ry0, it.right, 12 * s, C.off, {kind = "mono_s", align = "right", vcenter = h}) end
        elseif it.kind == "rate" then
          local x = it.x
          SKIN.text(rx0 + 4 * s, ry0, it.id, 15 * s, C.amber, {vcenter = h})
          if x then
            SKIN.text(rx0 + cx[2] * s, ry0, fmt("%.2f%%", x.rate), 15 * s, C.white, {vcenter = h})
            local bp = x.chg and x.chg * 100
            SKIN.text(rx0 + cx[3] * s, ry0, bp and fmt("%+.0f", bp) or "-", 14 * s, signRgb(bp), {vcenter = h})
            SKIN.text(rx0 + cx[4] * s, ry0, x.date or "", 13 * s, C.off, {kind = "mono_s", vcenter = h})
            if x.p25 and x.p75 and rx0 + cx[5] * s < rx1 - 60 * s then
              SKIN.text(rx0 + cx[5] * s, ry0, fmt("%.2f - %.2f", x.p25, x.p75), 13 * s, C.white, {vcenter = h})
            end
            if x.volume and rx0 + cx[6] * s < rx1 - 60 * s then
              SKIN.text(rx0 + cx[6] * s, ry0, U.fmtNum(x.volume, 0), 13 * s, C.white, {vcenter = h})
            end
            if x.target and rx0 + cx[7] * s < rx1 - 60 * s then
              SKIN.text(rx0 + cx[7] * s, ry0, fmt("%.2f - %.2f", x.target.from, x.target.to), 13 * s, C.cyan, {vcenter = h})
            end
          else
            SKIN.text(rx0 + cx[2] * s, ry0, "no data", 13 * s, C.off, {vcenter = h})
          end
        else
          SKIN.text(rx0 + 4 * s, ry0, it.id, 13 * s, C.white, {vcenter = h, maxWidth = (cx[2] + 150) * s})
          SKIN.text(rx0 + (cx[2] + 170) * s, ry0, fmt("%.3f%%", it.v), 14 * s, C.white, {vcenter = h})
        end
      end)
      local fa = d.data.rates and d.data.rates.SOFR and d.data.rates.SOFR.fetchedAt or d.at
      setStatus(panel, {src = "NY Fed, Treasury Fiscal Data", fetchedAt = fa or d.at, stale = d.err ~= nil,
        note = d.err and errText(d.err, "refresh") or "Daily rates, published once a day",
        attribution = attrOf{"nyfed-rates", "treasury-fiscal"}})
      FN.footer(x0, y1, x1)
    end,
  })

  ---------------------------------------------------------------- GC / CRVF
  local function gcLoader(cb, progress)
    local out, left = {}, 2
    local firstErr
    local function part()
      if progress and left > 0 and (out.us or out.eu) then progress({us = out.us, eu = out.eu}) end
    end
    local function done()
      left = left - 1
      if left > 0 then return end
      if out.us or out.eu then return cb(out) end
      cb(nil, firstErr)
    end
    MAC.fetchCurve(function(c, e)
      out.us = c or out.us
      firstErr = firstErr or e
      done()
    end, function(c)
      out.us = c
      part()
    end)
    MAC.fetchEcbCurve(function(c, e)
      out.eu = c
      firstErr = firstErr or e
      if left > 1 then part() end
      done()
    end)
  end

  -- The chart data of the two curves: US today against 1W, 1M and 1Y, and the euro AAA curve.
  function M.gcCharts(data)
    local out = {}
    local us = data and data.us
    if us then
      local curves = {{label = "Today " .. us.date:sub(6), y = us.y}}
      for _, sn in ipairs(us.snapshots or {}) do curves[#curves + 1] = {label = sn.key .. " ago", y = sn.y} end
      out.us = {tenors = us.months, curves = curves, title = "US Treasury par yield curve " .. us.date}
    end
    local eu = data and data.eu
    if eu then
      out.eu = {tenors = eu.months, curves = {{label = "Today " .. eu.date:sub(6), y = eu.y}},
        title = "Euro area AAA yield curve " .. eu.date}
    end
    return out
  end

  local gcCache
  local gcChart = {}

  FN.register("GC", {
    subscribe = function(panel) panel.gcView = panel.gcView or "both" end,
    caption = function() return "GC  Yield curves" end,
    onKey = function(panel, action)
      if action == "tab" then
        panel.gcView = panel.gcView == "us" and "eu" or panel.gcView == "eu" and "both" or "us"
        return true
      end
      return false
    end,
    draw = function(panel, x0, y0, x1, y1)
      local s = SKIN.s
      local d = pull("gc", 3600, gcLoader)
      if not d.data then
        if d.err then FN.message(x0, y0, x1, y1, errText(d.err, "The curve source"), C.amber, "SRC <GO> shows each source's state.")
        else FN.message(x0, y0, x1, y1, "Loading yield curves...", C.white) end
        setStatus(panel, {src = "U.S. Treasury, ECB"})
        FN.footer(x0, y1, x1)
        return
      end
      if not gcCache or gcCache.rev ~= d.rev then gcCache = {rev = d.rev, charts = M.gcCharts(d.data)} end
      local ch = gcCache.charts
      local us = d.data.us
      -- the 10Y strip: the number the Treasury CSV has
      local y = y0
      if us and us.y[11] then
        local w1 = us.snapshots and us.snapshots[1]
        SKIN.text(x0 + 4 * s, y, "US 10Y", 13 * s, C.cyan, {kind = "mono_s", vcenter = 20 * s})
        SKIN.text(x0 + 70 * s, y, fmt("%.2f%%", us.y[11]), 17 * s, C.white, {kind = "tag", vcenter = 20 * s})
        local x = x0 + 150 * s
        for _, sn in ipairs(us.snapshots or {}) do
          if sn.y[11] then
            local dv = (us.y[11] - sn.y[11]) * 100
            local txt = fmt("vs %s %+.0f bp", sn.key, dv)
            SKIN.text(x, y, txt, 12 * s, signRgb(dv), {kind = "mono_s", vcenter = 20 * s})
            x = x + 130 * s
          end
        end
        if d.data.eu and d.data.eu.y[8] and x1 - x > 150 * s then
          SKIN.text(x1 - 6 * s, y, fmt("EUR AAA 10Y %.2f%%", d.data.eu.y[8]), 12 * s, C.white,
            {kind = "mono_s", align = "right", vcenter = 20 * s})
        end
      end
      y = y + 24 * s
      local view = panel.gcView or "both"
      local both = ch.us and ch.eu and view == "both"
      local w, h = x1 - x0, y1 - 20 * s - y
      local rects = {}
      if both then
        if w > h * 1.5 then
          rects = {{"us", x0, y, x0 + w * 0.5 - 3 * s, y + h}, {"eu", x0 + w * 0.5 + 3 * s, y, x1, y + h}}
        else
          rects = {{"us", x0, y, x1, y + h * 0.5 - 2 * s}, {"eu", x0, y + h * 0.5 + 2 * s, x1, y + h}}
        end
      else
        local which = (view == "eu" and ch.eu) and "eu" or (ch.us and "us" or "eu")
        rects = {{which, x0, y, x1, y + h}}
      end
      for _, r in ipairs(rects) do
        local data = ch[r[1]]
        gcChart[r[1]] = gcChart[r[1]] or CHART.obj{fontSize = 11}
        if data then
          data.rev = d.rev
          SKIN.text(r[2] + 4 * s, r[3], data.title, 12 * s, C.amber, {kind = "mono_s", maxWidth = r[4] - r[2] - 8 * s})
          CHART.yield(gcChart[r[1]], data, r[2], r[3] + 16 * s, r[4], r[5], {alpha = SKIN.alpha})
        end
      end
      local note = "Tab switches US / euro / both"
      if d.err then note = errText(d.err, "refresh") end
      local usOnly = us and us.partial and "1Y ago missing: last year's file did not load" or nil
      setStatus(panel, {src = "U.S. Treasury, ECB", fetchedAt = d.at, stale = d.err ~= nil, note = usOnly or note,
        attribution = attrOf{"treasury-rates", "ecb-data"}})
      FN.footer(x0, y1, x1)
    end,
  })

  ---------------------------------------------------------------- FXC
  local FX_DEC = function(v) return v >= 100 and "%.2f" or v >= 10 and "%.3f" or "%.4f" end

  local fxcState = {obj = CHART.obj{fontSize = 12}}

  local function fxcLoader(cb) MAC.fetchFx(cb) end

  -- The heat map data of the day's change: rows are the base currency, columns the quote.
  function M.fxHeat(fx)
    local codes = MAC.FX_CODES
    local v = {}
    for r, a in ipairs(codes) do
      v[r] = {}
      for c, b in ipairs(codes) do
        if a ~= b and fx.change and fx.change[a] then v[r][c] = fx.change[a][b] end
      end
    end
    return {rows = codes, cols = codes, v = v, max = 1, dec = 2, unit = "%"}
  end

  FN.register("FXC", {
    subscribe = function(panel) panel.fxcView = panel.fxcView or "auto" end,
    caption = function() return "FXC  Cross-currency rates" end,
    onKey = function(panel, action)
      if action == "tab" then
        panel.fxcView = panel.fxcView == "matrix" and "heat" or "matrix"
        return true
      end
      return false
    end,
    draw = function(panel, x0, y0, x1, y1)
      local s = SKIN.s
      local d = pull("fxc", 3600, fxcLoader)
      if not d.data then
        if d.err then FN.message(x0, y0, x1, y1, errText(d.err, "Frankfurter"), C.amber, "SRC <GO> shows each source's state.")
        else FN.message(x0, y0, x1, y1, "Loading ECB reference rates...", C.white) end
        setStatus(panel, {src = "ECB reference rates (Frankfurter)"})
        FN.footer(x0, y1, x1)
        return
      end
      local fx = d.data
      SKIN.text(x0 + 4 * s, y0, "ECB reference, daily  " .. tostring(fx.date) .. "   1 row currency = n column currency",
        12 * s, C.amber, {kind = "mono_s", vcenter = 18 * s, maxWidth = x1 - x0 - 8 * s})
      local top = y0 + 22 * s
      local h = y1 - 20 * s - top
      local codes = MAC.FX_CODES
      local need = (#codes + 1) * 20 * s
      local view = panel.fxcView or "auto"
      local showMatrix, showHeat = true, true
      if view == "auto" then
        if h < need * 1.8 then
          view = (x1 - x0) > h * 1.6 and "side" or "matrix"
        else
          view = "stack"
        end
      end
      if view == "matrix" then showHeat = false elseif view == "heat" then showMatrix = false end
      local mx0, mx1, my0, my1 = x0, x1, top, y1 - 20 * s
      local hx0, hx1, hy0, hy1 = x0, x1, top, y1 - 20 * s
      if view == "side" then
        mx1 = x0 + (x1 - x0) * 0.5 - 3 * s
        hx0 = x0 + (x1 - x0) * 0.5 + 3 * s
      elseif view == "stack" then
        my1 = top + need
        hy0 = my1 + 6 * s
      end
      if showMatrix then
        local cw = (mx1 - mx0 - 40 * s) / #codes
        local rh = min(22 * s, (my1 - my0) / (#codes + 1))
        local size = min(13 * s, rh * 0.8, cw / 5.4)
        for c, b in ipairs(codes) do
          SKIN.text(mx0 + 40 * s + (c - 0.5) * cw, my0, b, size, C.cyan, {kind = "mono_s", align = "center"})
        end
        for r, a in ipairs(codes) do
          local ry = my0 + r * rh
          SKIN.text(mx0 + 4 * s, ry, a, size, C.amber, {kind = "mono_s"})
          for c, b in ipairs(codes) do
            local v = fx.matrix[a] and fx.matrix[a][b]
            local cx = mx0 + 40 * s + (c - 0.5) * cw
            if a == b then
              SKIN.text(cx, ry, "-", size, C.off, {kind = "mono_s", align = "center"})
            elseif v then
              local chg = fx.change and fx.change[a] and fx.change[a][b]
              SKIN.text(cx, ry, fmt(FX_DEC(v), v), size, signRgb(chg), {kind = "mono_s", align = "center", maxWidth = cw})
            end
          end
        end
      end
      if showHeat then
        local data = M.fxHeat(fx)
        data.rev = d.rev
        CHART.heat(fxcState.obj, data, hx0 + 2 * s, hy0, hx1 - 2 * s, hy1, {alpha = SKIN.alpha})
      end
      local note = d.err and errText(d.err, "refresh") or (view ~= "stack" and "Tab switches matrix / heat map" or nil)
      setStatus(panel, {src = "ECB reference rates, daily", fetchedAt = d.at, stale = d.err ~= nil, note = note,
        attribution = attrOf{"frankfurter"}})
      FN.footer(x0, y1, x1)
    end,
  })

  ---------------------------------------------------------------- IMAP
  M.SECTOR_ETF = {
    {"XLK", "Information Technology"}, {"XLF", "Financials"}, {"XLV", "Health Care"}, {"XLY", "Consumer Discretionary"},
    {"XLP", "Consumer Staples"}, {"XLE", "Energy"}, {"XLI", "Industrials"}, {"XLB", "Materials"}, {"XLU", "Utilities"},
    {"XLRE", "Real Estate"}, {"XLC", "Communication Services"},
  }
  local imapCache

  local function imapSecs()
    if imapCache then return imapCache end
    local secs, stocks = {}, {}
    for _, e in ipairs(M.SECTOR_ETF) do
      local sec = secOf(e[1] .. " Equity")
      if sec then secs[#secs + 1] = sec end
    end
    local spy = secOf("SPY Equity")
    if spy then secs[#secs + 1] = spy end
    for _, r in ipairs(universeOf("EQUITY")) do
      if not r.etf and r.s and DATA.mcap.b[r.t] then
        local sec = secOf(r.t .. " Equity")
        if sec then
          secs[#secs + 1] = sec
          stocks[#stocks + 1] = {sec = sec, ticker = r.t, name = r.n, sector = r.s, mcap = DATA.mcap.b[r.t] * 1e9}
        end
      end
    end
    imapCache = {secs = secs, stocks = stocks, spy = spy}
    return imapCache
  end

  -- The treemap items: sectors of the bundled S&P 100 names, each sized by its rough market cap, coloured by the
  -- live day change (nil until a quote arrives).
  function M.imapItems(stocks, quoteOf)
    local order, bySector = {}, {}
    for _, st in ipairs(stocks) do
      local g = bySector[st.sector]
      if not g then
        g = {label = st.sector, children = {}, total = 0}
        bySector[st.sector] = g
        order[#order + 1] = g
      end
      local q = quoteOf(st.sec)
      g.children[#g.children + 1] = {label = st.ticker, name = st.name, value = st.mcap, chg = q and q.chgPct or nil}
      g.total = g.total + st.mcap
    end
    table.sort(order, function(a, b) return a.total > b.total end)
    for _, g in ipairs(order) do
      table.sort(g.children, function(a, b) return a.value > b.value end)
      g.total = nil
    end
    return order
  end

  -- The sector ETF heat map: the day change and the change against SPY.
  function M.sectorHeat(quoteOf, spySec)
    local rows, v = {}, {}
    local spy = spySec and quoteOf(spySec)
    for i, e in ipairs(M.SECTOR_ETF) do
      rows[i] = e[2]
      local q = quoteOf(secOf(e[1] .. " Equity"))
      v[i] = {}
      if q and q.chgPct then
        v[i][1] = q.chgPct
        if spy and spy.chgPct then v[i][2] = q.chgPct - spy.chgPct end
      end
    end
    return {rows = rows, cols = {"Day %", "vs SPY"}, v = v, max = 2, dec = 2, unit = "%"}
  end

  local imapState = {heat = CHART.obj{fontSize = 11}, tree = CHART.obj{fontSize = 11}, rev = -1, at = -1e9, data = {}}

  FN.register("IMAP", {
    subscribe = function(panel)
      local c = imapSecs()
      NET.subscribe(panel.owner, {kind = "quote", secs = c.secs, every = 300})
    end,
    caption = function() return "IMAP  Sector heat map" end,
    draw = function(panel, x0, y0, x1, y1)
      local s = SKIN.s
      local c = imapSecs()
      local quoteOf = function(sec) return sec and MODEL.quote(sec.sym) end
      local st = imapState
      local now = os.time()
      if st.rev ~= MODEL.rev and now - st.at < 2 then SKIN.redrawIn((2 - (now - st.at)) * 1000) end
      if (st.rev ~= MODEL.rev and now - st.at >= 2) or not st.data.tree then
        st.rev, st.at = MODEL.rev, now
        st.dataRev = (st.dataRev or 0) + 1
        st.data = {tree = {items = M.imapItems(c.stocks, quoteOf), max = 3, rev = st.dataRev, dec = 2, unit = "%"},
          heat = M.sectorHeat(quoteOf, c.spy)}
        st.data.heat.rev = st.dataRev
        local n = 0
        for _, sec in ipairs(c.secs) do
          if MODEL.quote(sec.sym) and MODEL.quote(sec.sym).last then n = n + 1 end
        end
        st.have = n
      end
      if st.have == 0 then
        local state, text = NET.priceState(c.secs[1])
        if state == "setup" or state == "cooling" then
          FN.message(x0, y0, x1, y1, text, C.amber, "The heat map needs a price source. Open SRC <GO> to set one up.")
          FN.footer(x0, y1, x1)
          return
        end
      end
      local bottom = y1 - 20 * s
      local w, h = x1 - x0, bottom - y0
      local hx0, hy0, hx1, hy1, tx0, ty0, tx1, ty1
      if w > h * 1.25 then
        local split = x0 + max(210 * s, w * 0.28)
        hx0, hy0, hx1, hy1 = x0, y0 + 18 * s, split - 4 * s, bottom
        tx0, ty0, tx1, ty1 = split + 4 * s, y0 + 18 * s, x1, bottom
      else
        local split = y0 + h * 0.32
        hx0, hy0, hx1, hy1 = x0, y0 + 18 * s, x1, split - 2 * s
        tx0, ty0, tx1, ty1 = x0, split + 20 * s, x1, bottom
      end
      SKIN.text(hx0 + 4 * s, y0, "SECTOR ETFs", 12 * s, C.amber, {kind = "mono_s"})
      SKIN.text(tx0 + 4 * s, ty0 - 18 * s, "S&P 100 BY SECTOR (size: rough market cap; colour: day change)", 12 * s, C.amber,
        {kind = "mono_s", maxWidth = tx1 - tx0 - 8 * s})
      CHART.heat(st.heat, st.data.heat, hx0, hy0, hx1, hy1, {alpha = SKIN.alpha})
      CHART.treemap(st.tree, st.data.tree, tx0, ty0, tx1, ty1, {alpha = SKIN.alpha})
      local secs = c.secs
      quoteStatus(panel, "Yahoo Finance", secs, 15, "Sizes are approximate and bundled (as of " .. DATA.mcap.asOf .. ")")
      FN.footer(x0, y1, x1)
    end,
  })

  ---------------------------------------------------------------- ECO
  -- A row's release instant (UTC) from its local date, time and zone.
  function M.rowUtc(row)
    local y, mo, d = row.d:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
    local hh, mm = row.t:match("^(%d%d):(%d%d)$")
    return M.localToUtc(row.tz or "NY", tonumber(y), tonumber(mo), tonumber(d), tonumber(hh), tonumber(mm))
  end

  -- The rows of this week and next (Monday 00:00 New York to the Monday two weeks on), in time order.
  function M.ecoWindow(rows, now, weeks)
    local t = U.nyTime(now)
    local monday = t.days - (t.wday + 6) % 7
    local y0, m0, d0 = U.civilFromDays(monday)
    local y1, m1, d1 = U.civilFromDays(monday + 7 * (weeks or 2))
    local from, to = U.nyToUtc(y0, m0, d0, 0, 0, 0), U.nyToUtc(y1, m1, d1, 0, 0, 0)
    local out = {}
    for _, r in ipairs(rows) do
      local u = M.rowUtc(r)
      if u >= from and u < to then out[#out + 1] = {row = r, utc = u} end
    end
    table.sort(out, function(a, b)
      if a.utc ~= b.utc then return a.utc < b.utc end
      return a.row.ev < b.row.ev
    end)
    return out, from, to
  end

  local function monthIndex(pm)
    local y, m = tostring(pm or ""):match("^(%d%d%d%d)-(%d%d)")
    if not y then return nil end
    return tonumber(y) * 12 + tonumber(m) - 1
  end

  local function convert(kind, now, prev, prev2, yoy, prevYoy)
    if kind == "yoy" then return yoy, prevYoy end
    if kind == "level" then return now, prev end
    if kind == "chg" then
      return prev and (now - prev) or nil, (prev and prev2) and (prev - prev2) or nil
    end
    if kind == "mom" then
      return (prev and prev ~= 0) and (now / prev - 1) * 100 or nil,
        (prev and prev2 and prev2 ~= 0) and (prev / prev2 - 1) * 100 or nil
    end
    if kind == "qoq" then
      local a = (prev and prev ~= 0 and now > 0 and prev > 0) and ((now / prev) ^ 4 - 1) * 100 or nil
      local b = (prev and prev2 and prev2 > 0 and prev > 0) and ((prev / prev2) ^ 4 - 1) * 100 or nil
      return a, b
    end
  end

  -- The actual and previous values of a row, only ever from FRED data (eco[series] = a MAC.parseFred record) and only
  -- when the data is for the row's period and the release time has passed. Returns {actual, previous} (either may be
  -- nil) or nil.
  function M.ecoValues(row, eco, now)
    if not (row.fred and type(eco) == "table") then return nil end
    local o = eco[row.fred]
    if type(o) ~= "table" or type(o.date) ~= "string" then return nil end
    local have, want = monthIndex(o.date), monthIndex(row.pm)
    if not (have and want) then return nil end
    local step = row.fmt == "qoq" and 3 or 1
    local a, p = convert(row.fmt, o.value, o.prev, o.prev2, o.yoy, o.prevYoy)
    if have == want and M.rowUtc(row) <= now then
      return {actual = a, previous = p}
    end
    if want == have + step then
      -- the next release: its previous value is the latest one FRED has
      local latest = convert(row.fmt, o.value, o.prev, o.prev2, o.yoy, o.prevYoy)
      return {actual = nil, previous = latest}
    end
    return nil
  end

  function M.ecoFormat(kind, v)
    if v == nil then return "-" end
    if kind == "chg" then return fmt("%+.0fK", v) end
    if kind == "level" then return fmt("%.1f%%", v) end
    return fmt("%.1f%%", v)
  end

  -- The release dates of a FRED release replace the estimated date of the rows of that release: each est row takes the
  -- date within 12 days of its own estimate. dates: {REL = {"YYYY-MM-DD", ...}}. Returns a new list.
  function M.applyDates(rows, dates)
    local out = {}
    for i, r in ipairs(rows) do
      local nr = r
      if r.st == "est" and r.rel and dates and type(dates[r.rel]) == "table" then
        local est = U.parseDate(r.d)
        local best, bd
        for _, ds in ipairs(dates[r.rel]) do
          local t = U.parseDate(ds)
          if t and abs(t - est) <= 12 * 86400 and (not best or abs(t - est) < abs(best - est)) then best, bd = t, ds end
        end
        if bd and bd ~= r.d then
          nr = {}
          for k, v in pairs(r) do nr[k] = v end
          nr.d, nr.st = bd, "fred"
        elseif bd then
          nr = {}
          for k, v in pairs(r) do nr[k] = v end
          nr.st = "fred"
        end
      end
      out[i] = nr
    end
    return out
  end

  local function ecoLoader(cb) MAC.fetchEco(cb) end
  local function ecoDatesLoader(cb)
    local out, left, any = {}, 0, false
    for rel in pairs(MAC.RELEASES) do left = left + 1 end
    for rel, id in pairs(MAC.RELEASES) do
      MAC.fetchReleaseDates(id, function(list)
        if list then
          out[rel] = list
          any = true
        end
        left = left - 1
        if left == 0 then
          if any then cb(out) else cb(nil, {ok = false, error = "nodata"}) end
        end
      end)
    end
  end

  local ecoCache

  local function ecoRows(now)
    local d = ds("ecoDates")
    local key = (d.rev or 0) .. ":" .. U.nyFormat(now, "%Y-%m-%d")
    if ecoCache and ecoCache.key == key then return ecoCache.list, ecoCache.from end
    local rows = DATA.eco.rows
    if d.data then rows = M.applyDates(rows, d.data) end
    local list, from = M.ecoWindow(rows, now, 2)
    ecoCache = {key = key, list = list, from = from}
    return list, from
  end

  local function dots(x, y, n, s)
    local sz = 6 * s
    for i = 1, 3 do
      local x0 = x + (i - 1) * (sz + 2 * s)
      if i <= n then SKIN.rect(x0, y, x0 + sz, y + sz, C.amber, 1) else SKIN.rect(x0, y, x0 + sz, y + sz, C.off, 0.35) end
    end
  end

  local ECO_COLS = {
    {id = "time", label = "TIME ET", w = 78, prio = 1},
    {id = "cc", label = "", w = 36, prio = 1},
    {id = "ev", label = "EVENT", w = 100, prio = 1, flex = true},
    {id = "imp", label = "IMP", w = 52, prio = 2},
    {id = "act", label = "ACTUAL", w = 82, prio = 2, align = "right"},
    {id = "prev", label = "PREVIOUS", w = 88, prio = 3, align = "right"},
    {id = "per", label = "PERIOD", w = 62, prio = 4},
  }

  FN.register("ECO", {
    subscribe = function(panel) ds("eco") end,
    caption = function() return "ECO  Economic calendar" end,
    onKey = function(panel, action) return FN.scrollKey(panel, action) end,
    draw = function(panel, x0, y0, x1, y1)
      local s = SKIN.s
      local now = os.time()
      local list = ecoRows(now)
      local d = pull("eco", 3600, ecoLoader)
      if SRC.status("fred-api") == "ok" then pull("ecoDates", 6 * 3600, ecoDatesLoader) end
      local eco = d.data
      -- day headers and event rows in one list
      local rows, lastDay = {}, nil
      local today = U.nyFormat(now, "%Y-%m-%d")
      for _, e in ipairs(list) do
        if e.row.d ~= lastDay then
          lastDay = e.row.d
          local t = U.nyTime(e.utc)
          rows[#rows + 1] = {hdr = U.formatTime(t, "%a %d %b"), right = e.row.d == today and "TODAY" or nil, day = e.row.d}
        end
        rows[#rows + 1] = {e = e}
      end
      local cols = ECO_COLS
      local lst = pickCols(cols, x1 - x0 - 16 * s, s)
      drawHeaderRow(lst, x0, y0 + 2 * s, s)
      local pastCount = 0
      FN.list(panel, "eco." .. panel.i, x0, y0 + 20 * s, x1, y1 - 20 * s, #rows, 22 * s, function(i, rx0, ry0, rx1, ry1)
        local it = rows[i]
        local h = ry1 - ry0
        if it.hdr then
          SKIN.rect(rx0, ry0 + 1, rx1, ry1 - 1, C.grid, 0.9)
          SKIN.text(rx0 + 4 * s, ry0, it.hdr, 13 * s, C.amber, {kind = "tag", vcenter = h})
          if it.right then SKIN.text(rx1 - 6 * s, ry0, it.right, 12 * s, C.cyan, {kind = "mono_s", align = "right", vcenter = h}) end
          return
        end
        local r, utc = it.e.row, it.e.utc
        local past = utc <= now
        local ink = past and C.off or C.white
        local rid = "eco." .. panel.i .. "." .. i
        W.region(rid, rx0, ry0, rx1, ry1, "arrow")
        W.tooltip(rid, rx0, ry0, rx1, ry1, (r.st == "est" and "Estimated date (the usual pattern). " or "") .. "Source: " .. r.src)
        local vals = M.ecoValues(r, eco, now)
        for _, col in ipairs(lst) do
          local cx0, cx1 = rx0 + col.x0, rx0 + col.x0 + col.pw
          if col.id == "time" then
            local t = U.nyTime(utc)
            SKIN.text(cx0 + 4 * s, ry0, (r.st == "est" and "~" or "") .. fmt("%02d:%02d", t.hour, t.min), 13 * s, ink,
              {kind = "mono_s", vcenter = h})
          elseif col.id == "cc" then
            SKIN.text(cx0 + 4 * s, ry0, r.cc, 12 * s, C.cyan, {kind = "mono_s", vcenter = h})
          elseif col.id == "ev" then
            SKIN.text(cx0 + 4 * s, ry0, r.ev, 14 * s, ink, {vcenter = h, maxWidth = col.pw - 8 * s})
          elseif col.id == "imp" then
            dots(cx0 + 6 * s, ry0 + (h - 6 * s) / 2, r.imp, s)
          elseif col.id == "act" then
            local txt = vals and vals.actual ~= nil and M.ecoFormat(r.fmt, vals.actual) or (past and "-" or "")
            SKIN.text(cx1 - 6 * s, ry0, txt, 14 * s, C.white, {align = "right", vcenter = h})
          elseif col.id == "prev" then
            SKIN.text(cx1 - 6 * s, ry0, vals and vals.previous ~= nil and M.ecoFormat(r.fmt, vals.previous) or "-", 14 * s, C.off,
              {align = "right", vcenter = h})
          elseif col.id == "per" then
            SKIN.text(cx0 + 4 * s, ry0, r.per or "", 12 * s, C.off, {kind = "mono_s", vcenter = h})
          end
        end
      end)
      local note
      if d.err and not eco then note = "actuals: " .. errText(d.err, "FRED") end
      setStatus(panel, {src = "FRED (actuals), bundled schedule", fetchedAt = d.at, stale = d.err ~= nil and eco ~= nil,
        note = note or "~ = estimated date; official for FOMC, ECB and BoE", attribution = nil})
      FN.footer(x0, y1, x1)
    end,
  })

  ---------------------------------------------------------------- debug hook
  -- CHOAM.macro(name) returns a plain summary of a dataset for the in-game check (Debug hooks setting).
  function CHOAM.macro(name)
    if not CFG.get("debug") then return nil, "turn on the Debug hooks setting first" end
    local d = DS[name]
    if name == "state" or not name then
      local out = {}
      for k, v in pairs(DS) do out[#out + 1] = k .. ":" .. (v.data and "data" or v.err and ("err " .. tostring(v.err.error)) or "none") end
      table.sort(out)
      return table.concat(out, " ")
    end
    if name == "wei" then
      local n, withQuote, withSpark, open = 0, 0, 0, 0
      for _, it in ipairs(M.weiItems()) do
        n = n + 1
        local q = MODEL.quote(it.sym)
        if q and q.last then withQuote = withQuote + 1 end
        local sp = MODEL.spark(it.sym)
        if sp and #sp > 1 then withSpark = withSpark + 1 end
        if M.marketState(it.sym, os.time()) == "open" then open = open + 1 end
      end
      local ytd = 0
      for _ in pairs(M.ytd) do ytd = ytd + 1 end
      local spx = MODEL.quote("^GSPC")
      return fmt("indices=%d quotes=%d sparks=%d open=%d ytd=%d SPX=%s ytdSPX=%s", n, withQuote, withSpark, open, ytd,
        spx and spx.last, M.ytd["^GSPC"] and M.ytd["^GSPC"].pct)
    elseif name == "crypto" then
      local q = MODEL.quote("BTC-USD")
      return fmt("BTC last=%s src=%s fetchedAt=%s now=%s", q and q.last, q and q.src, q and q.fetchedAt, os.time())
    elseif name == "imap" then
      local c = imapSecs()
      local n = 0
      for _, sec in ipairs(c.secs) do
        local q = MODEL.quote(sec.sym)
        if q and q.last then n = n + 1 end
      end
      return fmt("secs=%d quotes=%d stocks=%d", #c.secs, n, #c.stocks)
    end
    if not d or not d.data then return nil, d and d.err and tostring(d.err.error) or "no data" end
    if name == "gc" then
      local us = d.data.us
      local snaps = {}
      for _, sn in ipairs(us and us.snapshots or {}) do snaps[#snaps + 1] = sn.key .. "=" .. tostring(sn.y[11]) end
      return fmt("US %s 10Y=%s 2Y=%s 3M=%s; %s; EUR %s 10Y=%s", us and us.date, us and us.y[11], us and us.y[7], us and us.y[3],
        table.concat(snaps, " "), d.data.eu and d.data.eu.date, d.data.eu and d.data.eu.y[8])
    elseif name == "fxc" then
      local fx = d.data
      return fmt("%s EURUSD=%s USDJPY=%s EURGBP=%s", fx.date, fx.matrix.EUR.USD, fx.matrix.USD.JPY, fx.matrix.EUR.GBP)
    elseif name == "coingecko" then
      local b = d.data.BTC
      return fmt("BTC price=%s mcap=%s vol=%s", b and b.price, b and b.mcap, b and b.vol)
    end
    return "ok"
  end
end
