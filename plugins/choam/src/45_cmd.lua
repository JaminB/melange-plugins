-- CMD (src/45_cmd.lua): the command line. Pure: no wum calls, so tools/tests/test_cmd.lua runs it as it is.
--
--   CMD.parse(text, ctx) -> res | nil, err
--
-- Grammar: [security] [yellow key] [function] [args] <GO>, plus bare functions (TOP, WEI, W ADD NVDA), a lone yellow
-- key (CMDTY, F9), a security alone (opens GP) and "<fn> HELP". Text is case-insensitive; <GO> and angle brackets
-- around a key (NVDA US <EQUITY> GP) are accepted and ignored.
--
-- res = {fn = "GP", sec = {ticker, exch, key, sym, feed, name, label, ...}, args = {normalised tokens}, opts = {...},
--        implicit = true when the function was not typed, text = the canonical command, raw = the input}
-- err = {code, message, token, pos, suggestions = {...}, fixes = {whole corrected commands}}
-- ctx = {sec = the panel's current security}, used by functions that need one (GP alone on NVDA's panel).
-- Everything in res and err is plain data (no functions), so lua.eval can return it.
do
  local MAX_INPUT = 200

  ---------------------------------------------------------------- yellow keys
  -- Word -> key. The key bar maps F2 to F12 the same way (FKEYS).
  local KEYWORDS = {
    EQUITY = "EQUITY", EQ = "EQUITY", EQTY = "EQUITY",
    CMDTY = "CMDTY", COMDTY = "CMDTY", COMMODITY = "CMDTY",
    INDEX = "INDEX", INDX = "INDEX", IDX = "INDEX",
    CRNCY = "CRNCY", CURNCY = "CRNCY", CURRENCY = "CRNCY",
    GOVT = "GOVT", GOV = "GOVT",
    CORP = "CORP", MTGE = "MTGE", MUNI = "MUNI", PFD = "PFD",
    MMKT = "MMKT", ["M-MKT"] = "MMKT",
    CRYPTO = "CRYPTO",
  }
  local FKEYS = {F2 = "GOVT", F3 = "CORP", F4 = "MTGE", F5 = "MMKT", F6 = "MUNI", F7 = "PFD", F8 = "EQUITY",
    F9 = "CMDTY", F10 = "INDEX", F11 = "CRNCY", F12 = "CRYPTO"}
  -- label: how a security prints ("NVDA US Equity"); free: false when there is no free data source.
  local KEYDEF = {
    GOVT = {fkey = "F2", label = "Govt", free = true},
    CORP = {fkey = "F3", label = "Corp", free = false},
    MTGE = {fkey = "F4", label = "Mtge", free = false},
    MMKT = {fkey = "F5", label = "M-Mkt", free = true},
    MUNI = {fkey = "F6", label = "Muni", free = false},
    PFD = {fkey = "F7", label = "Pfd", free = false},
    EQUITY = {fkey = "F8", label = "Equity", free = true},
    CMDTY = {fkey = "F9", label = "Comdty", free = true},
    INDEX = {fkey = "F10", label = "Index", free = true},
    CRNCY = {fkey = "F11", label = "Curncy", free = true},
    CRYPTO = {fkey = "F12", label = "Crypto", free = true},
  }
  -- The F-key bar in order, for the shell to draw: {fkey, key, label, free}.
  local KEYBAR = {}
  for i = 2, 12 do
    local f = "F" .. i
    KEYBAR[#KEYBAR + 1] = {fkey = f, key = FKEYS[f], label = FKEYS[f], free = KEYDEF[FKEYS[f]].free}
  end
  -- What a yellow key typed alone opens.
  local SECTOR_FN = {EQUITY = "MOST", CMDTY = "CMDTY", INDEX = "WEI", CRNCY = "FXC", GOVT = "GC", MMKT = "MMKT",
    CRYPTO = "CRYPTO"}
  CMD.KEYWORDS, CMD.FKEYS, CMD.KEYDEF, CMD.KEYBAR, CMD.SECTOR_FN = KEYWORDS, FKEYS, KEYDEF, KEYBAR, SECTOR_FN

  ---------------------------------------------------------------- mnemonic registry (a stub: later fragments fill in)
  -- title/desc/sample feed HELP. needsSec: true (a security is required), false (none used), "opt" (used when given or
  -- when the panel has one). keys: the yellow keys the function applies to (nil = any). args: the argument parser.
  -- 85_fn_registry.lua adds subscribe/draw/onKey to the same entries with CMD.register.
  local MN = {}
  local ALIAS = {CRVF = "GC"}
  local PRICED = {EQUITY = true, INDEX = true, CRNCY = true, CMDTY = true, CRYPTO = true}
  local SERIES = {EQUITY = true, INDEX = true, CRNCY = true, CMDTY = true, CRYPTO = true, GOVT = true, MMKT = true}
  local EQUITY_ONLY = {EQUITY = true}

  local function def(name, spec)
    spec.name = name
    MN[name] = spec
  end

  def("W", {title = "Watchlist", needsSec = false, sample = "W ADD NVDA US Equity",
    desc = "Your watchlist. W ADD x, W DEL x, W <list name>."})
  def("DES", {title = "Description", needsSec = true, keys = PRICED, sample = "NVDA US Equity DES",
    desc = "Name, exchange, sector, key facts and latest filings."})
  def("GP", {title = "Price graph", needsSec = true, keys = SERIES, sample = "NVDA US Equity GP 1Y CANDLE",
    desc = "Price chart. Ranges 1D to MAX, styles LINE, MOUNTAIN, CANDLE, OHLC."})
  def("GIP", {title = "Intraday graph", needsSec = true, keys = PRICED, sample = "NVDA US Equity GIP 5",
    desc = "Today's chart in 1 or 5 minute bars with the previous close."})
  def("GPO", {title = "Price graph (OHLC)", needsSec = true, keys = SERIES, sample = "NVDA US Equity GPO 6M",
    desc = "GP fixed to OHLC bars."})
  def("GPC", {title = "Price graph (candles)", needsSec = true, keys = SERIES, sample = "NVDA US Equity GPC 6M",
    desc = "GP fixed to candles."})
  def("HP", {title = "Historical prices", needsSec = true, keys = SERIES, sample = "NVDA US Equity HP W",
    desc = "Date, open, high, low, close, volume. D, W or M."})
  def("COMP", {title = "Comparative returns", needsSec = true, keys = PRICED, sample = "NVDA US Equity COMP AMD INTC 1Y",
    desc = "Up to 5 securities rebased to 100."})
  def("FA", {title = "Financial analysis", needsSec = true, keys = EQUITY_ONLY, sample = "NVDA US Equity FA Q",
    desc = "Income statement, balance sheet and cash flow from SEC filings. A (annual) or Q (quarterly)."})
  def("CF", {title = "Company filings", needsSec = true, keys = EQUITY_ONLY, sample = "NVDA US Equity CF 10-K",
    desc = "SEC filings. Click one to open it in your browser."})
  def("N", {title = "News", needsSec = "opt", fallback = "TOP", sample = "NVDA US Equity N",
    desc = "News about a security; top news when there is none."})
  def("CN", {title = "Company news", needsSec = true, keys = EQUITY_ONLY, sample = "NVDA US Equity CN",
    desc = "Headlines that mention the company."})
  def("TOP", {title = "Top news", needsSec = false, sample = "TOP",
    desc = "Markets, economy and central bank headlines."})
  def("WEI", {title = "World equity indices", needsSec = false, sample = "WEI EMEA",
    desc = "Indices by region: AMERICAS, EMEA, ASIA."})
  def("ECO", {title = "Economic calendar", needsSec = false, sample = "ECO",
    desc = "This week and next: releases with actual and previous values."})
  def("FXC", {title = "Cross-currency rates", needsSec = false, sample = "FXC",
    desc = "Matrix of the major currencies with the day's change."})
  def("FX", {title = "FX quote", needsSec = "opt", keys = {CRNCY = true}, defaultSec = "EURUSD CRNCY",
    sample = "EURUSD Curncy FX", desc = "Intraday quote and chart of a currency pair."})
  def("GC", {title = "Yield curves", needsSec = false, sample = "GC",
    desc = "US Treasury and euro area curves against a week, month and year ago. Also CRVF."})
  def("MMKT", {title = "Money markets", needsSec = false, sample = "MMKT",
    desc = "SOFR, EFFR, OBFR and Treasury bill rates."})
  def("CMDTY", {title = "Commodities monitor", needsSec = false, sample = "CMDTY",
    desc = "Energy, metals and agriculture futures."})
  def("CRYPTO", {title = "Crypto monitor", needsSec = false, sample = "CRYPTO",
    desc = "Major coins: price, 24 hour change, volume, market cap."})
  def("MOST", {title = "Most active", needsSec = false, sample = "MOST GAINERS",
    desc = "Most active US stocks. GAINERS, LOSERS or ACTIVES."})
  def("PEER", {title = "Peers", needsSec = true, keys = EQUITY_ONLY, sample = "NVDA US Equity PEER",
    desc = "The company next to its peers: price, valuation and growth."})
  def("RV", {title = "Relative value", needsSec = true, keys = EQUITY_ONLY, sample = "NVDA US Equity RV",
    desc = "The peer set as a scatter with z-scores."})
  def("IMAP", {title = "Sector heat map", needsSec = false, sample = "IMAP",
    desc = "Sector ETFs and the biggest US companies by size and day change."})
  def("HOUSE", {title = "House board", needsSec = false, sample = "HOUSE",
    desc = "In a match only: each team as a ticker. A game board, not market data."})
  def("SRC", {title = "Data sources", needsSec = false, sample = "SRC",
    desc = "Each source's state, attribution and setup."})
  def("HELP", {title = "Help", needsSec = false, sample = "HELP GP",
    desc = "Every function with a sample. HELP <fn> or <fn> HELP shows one."})
  CMD.mnemonics = MN

  -- Adds fields (subscribe, draw, onKey, ...) to a registered mnemonic. Unknown names raise: a typo in a function
  -- file must not create a command nobody can type.
  function CMD.register(name, extra)
    local spec = MN[name]
    if not spec then error("CMD.register: unknown mnemonic " .. tostring(name)) end
    for k, v in pairs(extra) do spec[k] = v end
    return spec
  end

  -- Canonical function name for a typed word (a mnemonic or an alias), or nil.
  local function lookupFn(tok)
    if MN[tok] then return tok end
    return ALIAS[tok]
  end
  CMD.lookup = lookupFn

  local FN_NAMES = {}
  for k in pairs(MN) do FN_NAMES[#FN_NAMES + 1] = k end
  for k in pairs(ALIAS) do FN_NAMES[#FN_NAMES + 1] = k end
  table.sort(FN_NAMES)
  CMD.fnNames = FN_NAMES

  ---------------------------------------------------------------- bundled universe index
  local byKey, byTicker, bySym, SUFFIX = {}, {}, {}, {}
  local EXCH_CODES = {}
  for _, r in ipairs(DATA.universe) do
    local m = byKey[r.k]
    if not m then
      m = {}
      byKey[r.k] = m
    end
    m[r.t] = r
    local l = byTicker[r.t]
    if not l then
      l = {}
      byTicker[r.t] = l
    end
    l[#l + 1] = r
    if r.y then bySym[r.y] = r end
  end
  -- exchange suffix -> code: the first code listed for a suffix wins (GR before GY for .DE)
  for _, code in ipairs(DATA.exchangeOrder) do
    EXCH_CODES[#EXCH_CODES + 1] = code
    local suffix = DATA.exchanges[code][1]
    if suffix ~= "" and not SUFFIX[suffix] then SUFFIX[suffix] = code end
  end
  table.sort(EXCH_CODES)
  local PRIORITY = {"EQUITY", "INDEX", "CRNCY", "CMDTY", "CRYPTO", "GOVT", "MMKT"}
  CMD.index = {byKey = byKey, byTicker = byTicker, bySym = bySym}

  -- A commodity root another venue calls differently.
  local COMDTY_ALIAS = {CO = "BZ", XAU = "GC", XAG = "SI"}
  -- Currencies quoted as XXXUSD (the rest as USDXXX) when a bare code is typed.
  local USD_QUOTED = {EUR = true, GBP = true, AUD = true, NZD = true}
  local CRYPTO_QUOTES = {"USDT", "USD", "EUR", "GBP"}

  ---------------------------------------------------------------- errors and suggestions
  -- Close candidates for a mistyped token: distance 1 (up to 3 characters) or 2, plus candidates it is a prefix of.
  -- Sorted by distance, then in candidate order; at most `limit`.
  local function suggest(tok, cands, limit)
    local cap = #tok <= 3 and 1 or 2
    local out, seen = {}, {}
    for idx, c in ipairs(cands) do
      if c ~= tok and not seen[c] then
        local d = U.lev(tok, c, cap)
        if d <= cap or (#tok >= 2 and #c > #tok and c:sub(1, #tok) == tok) then
          seen[c] = true
          out[#out + 1] = {c, d <= cap and d or cap, idx}
        end
      end
    end
    table.sort(out, function(a, b)
      if a[2] ~= b[2] then return a[2] < b[2] end
      return a[3] < b[3]
    end)
    local res = {}
    for i = 1, math.min(limit or 3, #out) do res[i] = out[i][1] end
    return res
  end

  local function fail(code, msg, tokens, pos, cands)
    local sug = (cands and tokens and tokens[pos]) and suggest(tokens[pos], cands) or {}
    if #sug > 0 then msg = msg .. " Did you mean " .. table.concat(sug, " or ") .. "?" end
    return nil, {code = code, message = msg, token = tokens and tokens[pos], pos = pos, suggestions = sug}
  end

  local function tickersOf(key)
    local l = {}
    for t in pairs(byKey[key] or {}) do l[#l + 1] = t end
    table.sort(l)
    return l
  end

  ---------------------------------------------------------------- securities
  local function mk(sec)
    local ex = sec.exch and (sec.exch .. " ") or ""
    sec.label = sec.ticker .. " " .. ex .. KEYDEF[sec.key].label
    return sec
  end

  local RES = {}

  RES.EQUITY = function(ticker, exch)
    local base, x, sym = ticker, exch, nil
    if not exch then
      local stem, suf = ticker:match("^(.-)(%.[A-Z]+)$")
      local code = suf and SUFFIX[suf]
      if code and #stem > 0 then
        base, x, sym = stem, code, ticker
      else
        x = "US"
        sym = (ticker:gsub("[%./]", "-"))
      end
    else
      local suffix = DATA.exchanges[exch][1]
      if suffix == "" then
        sym = (ticker:gsub("[%./]", "-"))
      else
        local b = (ticker:gsub("/", "-"))
        if exch == "HK" and b:match("^%d+$") then b = string.format("%04d", tonumber(b)) end
        sym = b .. suffix
      end
    end
    local usFamily = DATA.exchanges[x] and DATA.exchanges[x][1] == ""
    local row = usFamily and byKey.EQUITY[base] or nil
    return mk({ticker = base, exch = x, key = "EQUITY", sym = sym, feed = "quote", name = row and row.n,
      sector = row and row.s})
  end

  RES.INDEX = function(ticker, _, tokens, pos)
    local row = byKey.INDEX[ticker] or bySym[ticker]
    if row and row.k == "INDEX" then
      return mk({ticker = row.t, key = "INDEX", sym = row.y, feed = "quote", name = row.n, region = row.region})
    end
    if ticker:sub(1, 1) == "^" then
      return mk({ticker = ticker:sub(2), key = "INDEX", sym = ticker, feed = "quote", guessed = true})
    end
    local sug = suggest(ticker, tickersOf("INDEX"))
    if #sug > 0 and tokens then
      return fail("bad-symbol", ticker .. " is not a known index.", tokens, pos, tickersOf("INDEX"))
    end
    return mk({ticker = ticker, key = "INDEX", sym = "^" .. ticker, feed = "quote", guessed = true})
  end

  RES.CRNCY = function(ticker, _, tokens, pos)
    local t = ticker:gsub("[/%-]", "")
    local base, quote
    if #t == 6 then
      base, quote = t:sub(1, 3), t:sub(4, 6)
    elseif #t == 3 and t ~= "USD" then
      if USD_QUOTED[t] then base, quote = t, "USD" else base, quote = "USD", t end
    end
    local ccy = DATA.currencies
    if not (base and ccy[base] and ccy[quote] and base ~= quote) then
      return fail("bad-symbol", ticker .. " is not a currency pair (like EURUSD).", tokens, pos, tickersOf("CRNCY"))
    end
    local pair = base .. quote
    local row = byKey.CRNCY[pair]
    return mk({ticker = pair, key = "CRNCY", sym = pair .. "=X", feed = "quote",
      name = row and row.n or (ccy[base] .. " / " .. ccy[quote]), base = base, quote = quote})
  end

  RES.CMDTY = function(ticker, _, tokens, pos)
    local root, num = ticker:match("^([A-Z]+)(%d?)$")
    if not root then
      return fail("bad-symbol", ticker .. " is not a futures root (like CL1).", tokens, pos, tickersOf("CMDTY"))
    end
    if num ~= "" and num ~= "1" then
      return fail("nodata", "Only the front month is available: " .. root .. "1.", tokens, pos)
    end
    root = COMDTY_ALIAS[root] or root
    local row = byKey.CMDTY[root .. "1"]
    if not row then
      local ok, e = fail("bad-symbol", ticker .. " is not a known commodity.", tokens, pos, tickersOf("CMDTY"))
      return ok, e
    end
    return mk({ticker = row.t, key = "CMDTY", sym = row.y, feed = "quote", name = row.n, group = row.group})
  end

  RES.CRYPTO = function(ticker, _, tokens, pos)
    local t = ticker:gsub("[/%-]", "")
    local base, quote = t, "USD"
    for _, q in ipairs(CRYPTO_QUOTES) do
      if #t > #q + 1 and t:sub(-#q) == q then
        base, quote = t:sub(1, #t - #q), q
        break
      end
    end
    if not base:match("^[A-Z0-9][A-Z0-9]+$") or #base > 10 then
      return fail("bad-symbol", ticker .. " is not a coin (like BTC).", tokens, pos, tickersOf("CRYPTO"))
    end
    local row = byKey.CRYPTO[base]
    local pair = base .. "-" .. quote
    return mk({ticker = base, key = "CRYPTO", sym = pair, cb = pair, feed = "coinbase", name = row and row.n,
      quote = quote})
  end

  RES.GOVT = function(ticker, _, tokens, pos)
    local n, u = ticker:match("^US[T]?(%d+)([MY])$")
    if not n then n, u = ticker:match("^T(%d+)([MY])$") end
    if not n then n, u = ticker:match("^USGG(%d+)(Y)R$") end
    local row = n and byKey.GOVT["US" .. n .. u]
    if not row then
      return fail("bad-symbol", ticker .. " is not a Treasury tenor (like US10Y).", tokens, pos, tickersOf("GOVT"))
    end
    return mk({ticker = row.t, key = "GOVT", feed = "treasury", name = row.n, tenor = row.tenor, col = row.col})
  end

  RES.MMKT = function(ticker, _, tokens, pos)
    local row = byKey.MMKT[ticker]
    if not row then
      return fail("bad-symbol", ticker .. " is not a money-market rate (SOFR, EFFR, OBFR).", tokens, pos,
        tickersOf("MMKT"))
    end
    return mk({ticker = row.t, key = "MMKT", feed = "nyfed", name = row.n})
  end

  -- The key a bare ticker most likely means.
  local function infer(ticker)
    if ticker:sub(1, 1) == "^" then return "INDEX" end
    if ticker:match("=X$") then return "CRNCY" end
    if ticker:match("=F$") then return "CMDTY" end
    if ticker:match("%-USD[T]?$") or ticker:match("%-EUR$") or ticker:match("%-GBP$") then return "CRYPTO" end
    local rows = byTicker[ticker]
    if rows then
      for _, k in ipairs(PRIORITY) do
        for _, r in ipairs(rows) do
          if r.k == k then return k end
        end
      end
    end
    local ccy = DATA.currencies
    if #ticker == 6 and ccy[ticker:sub(1, 3)] and ccy[ticker:sub(4, 6)] then return "CRNCY" end
    if #ticker == 3 and ccy[ticker] and ticker ~= "USD" then return "CRNCY" end
    if ticker:match("^[A-Z]+1$") and byKey.CMDTY[(COMDTY_ALIAS[ticker:sub(1, -2)] or ticker:sub(1, -2)) .. "1"] then
      return "CMDTY"
    end
    if ticker:match("^US%d+[MY]$") and byKey.GOVT[ticker] then return "GOVT" end
    return "EQUITY"
  end

  local TICKER_PATTERN = "^[A-Z0-9%^][A-Z0-9%.%^=%-/&_]*$"
  local function validTicker(t) return #t <= 20 and t:match(TICKER_PATTERN) ~= nil end

  -- Resolves a security from its typed parts.
  local function resolve(ticker, exch, key, tokens, pos)
    if exch then
      if key and key ~= "EQUITY" then
        return fail("bad-exchange", exch .. " is an equity exchange; a " .. KEYDEF[key].label .. " has none.", tokens,
          pos + 1)
      end
      key = "EQUITY"
    end
    key = key or infer(ticker)
    local f = RES[key]
    if not f then
      return fail("nodata", (KEYDEF[key] and KEYDEF[key].label or key) .. " has no free data source, so it is not " ..
        "available.", tokens, pos)
    end
    return f(ticker, exch, tokens, pos)
  end

  -- The yellow key at a token, or nil. FX counts only when a function follows it (EURUSD FX GP); on its own at the end
  -- it is the function (EURUSD FX).
  local function keyOf(tok, nextTok)
    if not tok then return nil end
    if KEYWORDS[tok] then return KEYWORDS[tok] end
    if FKEYS[tok] then return FKEYS[tok] end
    if tok == "FX" and nextTok and nextTok ~= "FX" and lookupFn(nextTok) then return "CRNCY" end
    return nil
  end

  -- ticker [exchange] [yellow key] at tokens[i]. Returns sec, next index, or nil, err.
  local function parseSec(tokens, i)
    local ticker = tokens[i]
    if not validTicker(ticker) then
      return fail("bad-symbol", "'" .. ticker .. "' is not a security.", tokens, i)
    end
    local j = i + 1
    local exch, key
    if tokens[j] and DATA.exchanges[tokens[j]] then
      exch = tokens[j]
      j = j + 1
    end
    local k = keyOf(tokens[j], tokens[j + 1])
    if k then
      key = k
      j = j + 1
    end
    local sec, err = resolve(ticker, exch, key, tokens, i)
    if not sec then return nil, err end
    return sec, j
  end

  ---------------------------------------------------------------- arguments
  local RANGES = {"1D", "5D", "1M", "3M", "6M", "YTD", "1Y", "2Y", "5Y", "10Y", "MAX"}
  local RANGE_SET = {}
  for _, r in ipairs(RANGES) do RANGE_SET[r] = true end
  local STYLE = {LINE = "line", MOUNTAIN = "mountain", AREA = "mountain", CANDLE = "candle", CANDLES = "candle",
    CS = "candle", OHLC = "ohlc", BAR = "ohlc", BARS = "ohlc"}
  local STYLE_NAMES = {"LINE", "MOUNTAIN", "CANDLE", "OHLC"}
  local FREQ = {D = "daily", DAILY = "daily", W = "weekly", WEEKLY = "weekly", M = "monthly", MONTHLY = "monthly"}
  local FREQ_NAMES = {"D", "W", "M"}

  local function concat(...)
    local out = {}
    for _, l in ipairs({...}) do
      for _, v in ipairs(l) do out[#out + 1] = v end
    end
    return out
  end

  local function noArgs(tokens, i, res)
    if tokens[i] then
      return fail("bad-arg", res.fn .. " takes no arguments.", tokens, i)
    end
    return true
  end

  local function chartArgs(fixed)
    return function(tokens, i, res)
      local range, style
      for k = i, #tokens do
        local t = tokens[k]
        if RANGE_SET[t] then
          range = t
        elseif STYLE[t] then
          style = STYLE[t]
        else
          return fail("bad-arg", "'" .. t .. "' is not a range or a chart style.", tokens, k,
            concat(RANGES, STYLE_NAMES))
        end
      end
      if fixed then
        if style and style ~= fixed then
          return fail("bad-arg", res.fn .. " draws " .. fixed:upper() .. " only. Use GP for other styles.", tokens, i)
        end
        style = fixed
      end
      if range then
        res.opts.range = range
        res.args[#res.args + 1] = range
      end
      if style and not fixed then
        res.opts.style = style
        res.args[#res.args + 1] = style:upper()
      elseif style then
        res.opts.style = style
      end
      return true
    end
  end

  local function hpArgs(tokens, i, res)
    for k = i, #tokens do
      local t = tokens[k]
      if RANGE_SET[t] then
        res.opts.range = t
        res.args[#res.args + 1] = t
      elseif FREQ[t] then
        res.opts.freq = FREQ[t]
        res.args[#res.args + 1] = FREQ[t]:sub(1, 1):upper()
      else
        return fail("bad-arg", "'" .. t .. "' is not D, W, M or a range.", tokens, k, concat(FREQ_NAMES, RANGES))
      end
    end
    return true
  end

  local function gipArgs(tokens, i, res)
    local t = tokens[i]
    if t then
      local n = t:match("^(%d+)MIN$") or t:match("^(%d+)$")
      if not (n == "1" or n == "5") or tokens[i + 1] then
        return fail("bad-arg", "GIP bars are 1 or 5 minutes.", tokens, tokens[i + 1] and i + 1 or i, {"1", "5"})
      end
      res.opts.interval = tonumber(n)
      res.args[#res.args + 1] = n
    end
    return true
  end

  -- Securities (and a range) one after another: "AMD INTC 1Y".
  local function secsAndRange(tokens, i, res, maxSecs)
    local secs = {}
    local k = i
    while tokens[k] do
      if RANGE_SET[tokens[k]] then
        res.opts.range = tokens[k]
        k = k + 1
      else
        local sec, j = parseSec(tokens, k)
        if not sec then return nil, j end
        secs[#secs + 1] = sec
        k = j
      end
    end
    if #secs > maxSecs then
      return fail("bad-arg", "At most " .. maxSecs .. " more securities.", tokens, i)
    end
    res.opts.secs = secs
    for _, s in ipairs(secs) do res.args[#res.args + 1] = s.label end
    if res.opts.range then res.args[#res.args + 1] = res.opts.range end
    return true
  end

  local function compArgs(tokens, i, res)
    local ok, err = secsAndRange(tokens, i, res, 4)
    if not ok then return nil, err end
    if #res.opts.secs == 0 then
      return fail("needs-arg", "COMP needs at least one more security: NVDA US Equity COMP AMD INTC.", tokens, i)
    end
    return true
  end

  local function watchArgs(tokens, i, res)
    local t = tokens[i]
    if not t then
      res.opts.action = "show"
      return true
    end
    if t == "ADD" or t == "DEL" then
      local ok, err = secsAndRange(tokens, i + 1, res, 12)
      if not ok then return nil, err end
      if #res.opts.secs == 0 then
        return fail("needs-arg", "W " .. t .. " needs a security: W " .. t .. " NVDA US Equity.", tokens, i + 1)
      end
      res.opts.range = nil
      res.opts.action = t:lower()
      table.insert(res.args, 1, t)
      -- a range has no meaning here
      for a = #res.args, 1, -1 do
        if RANGE_SET[res.args[a]] then table.remove(res.args, a) end
      end
      return true
    end
    local name = table.concat(tokens, " ", i)
    if #name > 24 or not name:match("^[A-Z0-9][A-Z0-9 _%-]*$") then
      return fail("bad-arg", "A watchlist name is up to 24 letters, digits, spaces and dashes.", tokens, i,
        {"ADD", "DEL"})
    end
    res.opts.action, res.opts.list = "show", name
    res.args[1] = name
    return true
  end

  local FA_PERIOD = {A = "annual", ANNUAL = "annual", Y = "annual", Q = "quarterly", QUARTERLY = "quarterly"}
  local function faArgs(tokens, i, res)
    local t = tokens[i]
    if not t then return true end
    if not FA_PERIOD[t] or tokens[i + 1] then
      return fail("bad-arg", "FA takes A (annual) or Q (quarterly).", tokens, i, {"A", "Q"})
    end
    res.opts.period = FA_PERIOD[t]
    res.args[1] = FA_PERIOD[t]:sub(1, 1):upper()
    return true
  end

  local FORMS = {"10-K", "10-Q", "8-K", "S-1", "S-1/A", "424B4", "DEF14A", "20-F", "6-K", "4", "3", "13F"}
  local FORM_SET = {}
  for _, f in ipairs(FORMS) do FORM_SET[f] = true end
  local function cfArgs(tokens, i, res)
    local t = tokens[i]
    if not t then return true end
    local form = t == "DEF" and tokens[i + 1] == "14A" and "DEF14A" or t
    local used = form == "DEF14A" and t == "DEF" and 2 or 1
    if not FORM_SET[form] or tokens[i + used] then
      return fail("bad-arg", "'" .. t .. "' is not a filing form.", tokens, i, FORMS)
    end
    res.opts.form = form
    res.args[1] = form
    return true
  end

  local function pickArg(label, map, names)
    return function(tokens, i, res)
      local t = tokens[i]
      if not t then return true end
      if not map[t] or tokens[i + 1] then
        return fail("bad-arg", "'" .. t .. "' is not " .. label .. ".", tokens, i, names)
      end
      res.opts.pick = map[t]
      res.args[1] = map[t]:upper()
      return true
    end
  end

  local function helpArgs(tokens, i, res)
    local t = tokens[i]
    if not t then return true end
    local name = lookupFn(t)
    if not name or tokens[i + 1] then
      return fail("bad-arg", "'" .. t .. "' is not a function.", tokens, i, FN_NAMES)
    end
    res.opts.topic = name
    res.args[1] = name
    return true
  end

  MN.GP.args = chartArgs(nil)
  MN.GPO.args = chartArgs("ohlc")
  MN.GPC.args = chartArgs("candle")
  MN.HP.args = hpArgs
  MN.GIP.args = gipArgs
  MN.COMP.args = compArgs
  MN.W.args = watchArgs
  MN.FA.args = faArgs
  MN.CF.args = cfArgs
  MN.MOST.args = pickArg("GAINERS, LOSERS or ACTIVES",
    {GAINERS = "gainers", LOSERS = "losers", ACTIVES = "actives", ACTIVE = "actives"}, {"GAINERS", "LOSERS", "ACTIVES"})
  MN.WEI.args = pickArg("a region",
    {AMERICAS = "americas", EMEA = "emea", ASIA = "asia", APAC = "asia"}, {"AMERICAS", "EMEA", "ASIA"})
  MN.HELP.args = helpArgs

  ---------------------------------------------------------------- parsing
  local function tokenize(text)
    if type(text) ~= "string" then return fail("empty", "Type a command, like NVDA US Equity GP.") end
    if #text > MAX_INPUT * 4 then return fail("too-long", "That is too long for a command.") end
    text = U.trim(text, MAX_INPUT):upper():gsub("[<>]", " ")
    local tokens = {}
    for tok in text:gmatch("%S+") do tokens[#tokens + 1] = tok end
    if #tokens > 1 and tokens[#tokens] == "GO" then tokens[#tokens] = nil end
    if #tokens == 1 and tokens[1] == "GO" then tokens[1] = nil end
    if #tokens == 0 then return fail("empty", "Type a command, like NVDA US Equity GP.") end
    if #tokens > 24 then return fail("too-long", "That is too long for a command.") end
    for i, tok in ipairs(tokens) do
      if not tok:match("^[A-Z0-9%^%.=%-/&_+]+$") then
        return fail("bad-char", "'" .. tok .. "' has a character a command cannot use.", tokens, i)
      end
    end
    return tokens
  end

  -- Function names, keys and exchanges: what can follow a security.
  local FOLLOWERS = {}
  do
    local seen = {}
    local function add(l)
      for _, v in ipairs(l) do
        if not seen[v] then
          seen[v] = true
          FOLLOWERS[#FOLLOWERS + 1] = v
        end
      end
    end
    add(FN_NAMES)
    local kw = {}
    for k in pairs(KEYWORDS) do kw[#kw + 1] = k end
    table.sort(kw)
    add(kw)
    add(EXCH_CODES)
  end

  -- Applies a function to what was parsed: the key check, the arguments, and the security a function needs.
  local function finish(name, sec, tokens, argAt, ctx, implicit)
    local spec = MN[name]
    local res = {fn = name, sec = sec, args = {}, opts = {}, implicit = implicit or nil}
    if sec and spec.keys and not spec.keys[sec.key] then
      local ok = {}
      for k in pairs(spec.keys) do ok[#ok + 1] = KEYDEF[k].label end
      table.sort(ok)
      return fail("bad-key", name .. " works on " .. table.concat(ok, ", ") .. ", not " .. KEYDEF[sec.key].label .. ".",
        tokens, 1)
    end
    local ok, err = (spec.args or noArgs)(tokens, argAt, res)
    if not ok then return nil, err end
    if not res.sec then
      if spec.needsSec == true or spec.needsSec == "opt" then
        local cs = ctx.sec
        if cs and spec.keys and not spec.keys[cs.key] then cs = nil end
        if cs then
          res.sec = cs
        elseif spec.needsSec == "opt" and spec.fallback then
          res.fn = spec.fallback
          res.from = name
        elseif spec.defaultSec then
          local t = {}
          for w in spec.defaultSec:gmatch("%S+") do t[#t + 1] = w end
          res.sec = parseSec(t, 1)
        else
          return fail("needs-security", name .. " needs a security: " .. spec.sample .. ".", tokens, 1)
        end
      end
    end
    return res
  end

  local function parseTokens(tokens, ctx)
    local n = #tokens
    local t1 = tokens[1]
    local f1 = lookupFn(t1)

    -- "<fn> HELP" shows that function's options.
    if n == 2 and tokens[2] == "HELP" and f1 and f1 ~= "HELP" then
      return finish("HELP", nil, {"HELP", t1}, 2, ctx)
    end

    -- Lone tokens: a function, an F-key, a yellow key, or a security.
    if n == 1 then
      if t1 == "F1" then return finish("HELP", nil, tokens, 2, ctx) end
      if f1 then return finish(f1, nil, tokens, 2, ctx) end
      local key = FKEYS[t1] or KEYWORDS[t1]
      if key then
        local fn = SECTOR_FN[key]
        if not fn then
          return fail("nodata", KEYDEF[key].label .. " has no free data source, so it is not available.", tokens, 1)
        end
        local res, err = finish(fn, nil, tokens, 2, ctx)
        if not res then return nil, err end
        res.key = key
        return res
      end
      -- A word one letter off a function and not a listed security is most likely a typo. Any real ticker can still be
      -- typed with its exchange (WEIR LN).
      if #t1 >= 3 and not byTicker[t1] then
        local near = {}
        for _, f in ipairs(FN_NAMES) do
          if #f >= 2 and U.lev(t1, f, 1) <= 1 then near[#near + 1] = f end
        end
        if #near > 0 then
          local _, e = fail("unknown-function", "'" .. t1 .. "' is not a function. Did you mean " ..
            table.concat(near, " or ") .. "? (To look up a ticker, add its exchange: " .. t1 .. " US.)", tokens, 1)
          e.suggestions = near
          return nil, e
        end
      end
    end

    -- A yellow key leads: tell the user where it goes.
    if n > 1 and (KEYWORDS[t1] or FKEYS[t1]) and not f1 then
      return fail("bad-order", "Type the security first, then the key: NVDA US " .. (KEYWORDS[t1] and t1 or "Equity") ..
        " GP.", tokens, 1)
    end

    -- HELP <fn> is never a security.
    if f1 == "HELP" then return finish("HELP", nil, tokens, 2, ctx) end

    -- Security first.
    local sec, j, errB
    if not KEYWORDS[t1] then
      sec, j = parseSec(tokens, 1)
      if not sec then errB = j end
    end
    if sec then
      if j > n then return finish("GP", sec, tokens, n + 1, ctx, true) end
      local name = lookupFn(tokens[j])
      if not name then
        -- not a function after the security: maybe it is one of the functions that take the first word as their own
        if f1 then
          -- fall through to function-first below
        else
          return fail("unknown-function", "'" .. tokens[j] .. "' is not a function.", tokens, j, FOLLOWERS)
        end
      else
        return finish(name, sec, tokens, j + 1, ctx)
      end
    end

    -- Function first: W ADD NVDA US, N NVDA, GP NVDA US 1Y.
    if f1 then
      local spec = MN[f1]
      local sec2, i = nil, 2
      if spec.needsSec ~= false and n >= 2 then
        -- With a current security, "GP 5Y" is arguments for it.
        if ctx.sec then
          local res = finish(f1, nil, tokens, 2, ctx)
          if res then return res end
        end
        if not RANGE_SET[tokens[2]] then
          local s, k = parseSec(tokens, 2)
          if s then
            sec2, i = s, k
          elseif spec.needsSec == true then
            return nil, k
          end
        end
      end
      local res, err = finish(f1, sec2, tokens, i, ctx)
      if res then return res end
      if spec.needsSec == false or not errB then return nil, err end
    end
    return nil, errB or select(2, fail("unknown-token", "I did not understand '" .. t1 .. "'.", tokens, 1, FOLLOWERS))
  end

  function CMD.parse(text, ctx)
    ctx = ctx or {}
    local tokens, err = tokenize(text)
    if not tokens then
      err.input = text
      return nil, err
    end
    local res, e = parseTokens(tokens, ctx)
    if not res then
      e.input = text
      if e.pos and e.suggestions and #e.suggestions > 0 then
        local fixes = {}
        for _, s in ipairs(e.suggestions) do
          local copy = {}
          for i, v in ipairs(tokens) do copy[i] = v end
          copy[e.pos] = s
          fixes[#fixes + 1] = table.concat(copy, " ")
        end
        e.fixes = fixes
      end
      return nil, e
    end
    res.raw = text
    res.text = CMD.canonical(res)
    return res
  end

  -- "NVDA US Equity GP 1Y CANDLE": the command as the panel title and the history show it.
  function CMD.canonical(res)
    local parts = {}
    if res.sec then parts[#parts + 1] = res.sec.label end
    parts[#parts + 1] = res.fn
    for _, a in ipairs(res.args or {}) do parts[#parts + 1] = a end
    return table.concat(parts, " ")
  end

  ---------------------------------------------------------------- autocomplete
  -- Entries that start with the typed word: functions, yellow keys, then bundled securities (ticker prefix first, then
  -- words in the name). {text, label, kind}; kind is "fn", "key" or "sec".
  function CMD.complete(prefix, limit)
    limit = limit or 8
    prefix = U.trim(prefix or "", 40):upper()
    local out = {}
    if prefix == "" then return out end
    local function add(e) out[#out + 1] = e end
    for _, f in ipairs(FN_NAMES) do
      if U.startsWith(f, prefix) and MN[f] then add({text = f, label = MN[f].title, kind = "fn"}) end
    end
    local kw = {}
    for k in pairs(KEYWORDS) do kw[#kw + 1] = k end
    table.sort(kw)
    for _, k in ipairs(kw) do
      if U.startsWith(k, prefix) and not MN[k] then add({text = k, label = KEYWORDS[k], kind = "key"}) end
    end
    local byTick, byName = {}, {}
    local lower = prefix:lower()
    for _, r in ipairs(DATA.universe) do
      if U.startsWith(r.t, prefix) then
        byTick[#byTick + 1] = r
      elseif #prefix >= 3 and r.n:lower():find(lower, 1, true) then
        byName[#byName + 1] = r
      end
    end
    table.sort(byTick, function(a, b)
      if #a.t ~= #b.t then return #a.t < #b.t end
      return a.t < b.t
    end)
    for _, list in ipairs({byTick, byName}) do
      for _, r in ipairs(list) do
        add({text = r.t .. (r.k == "EQUITY" and "" or (" " .. KEYDEF[r.k].label)), label = r.n, kind = "sec"})
      end
    end
    while #out > limit do out[#out] = nil end
    return out
  end

  ---------------------------------------------------------------- history
  -- A per-panel command history: Up and Down walk it, the line being typed is kept as the draft meanwhile.
  function CMD.newHistory(max, items)
    local h = {max = max or 50, items = {}, pos = nil, draft = ""}
    for _, v in ipairs(items or {}) do
      if type(v) == "string" then
        local s = U.trim(v, MAX_INPUT)
        if s ~= "" then h.items[#h.items + 1] = s end
      end
    end
    while #h.items > h.max do table.remove(h.items, 1) end

    function h:push(text)
      text = U.trim(text, MAX_INPUT)
      self.pos, self.draft = nil, ""
      if text == "" or self.items[#self.items] == text then return end
      self.items[#self.items + 1] = text
      if #self.items > self.max then table.remove(self.items, 1) end
    end

    -- Up: the previous entry (the first press keeps `current` as the draft). Stays on the oldest.
    function h:prev(current)
      if #self.items == 0 then return current end
      if not self.pos then
        self.draft = current or ""
        self.pos = #self.items
      elseif self.pos > 1 then
        self.pos = self.pos - 1
      end
      return self.items[self.pos]
    end

    -- Down: the next entry, then the draft.
    function h:next()
      if not self.pos then return nil end
      if self.pos < #self.items then
        self.pos = self.pos + 1
        return self.items[self.pos]
      end
      self.pos = nil
      return self.draft
    end

    function h:reset() self.pos, self.draft = nil, "" end
    function h:list() return U.deepcopy(self.items) end
    return h
  end

  CHOAM.parse = CMD.parse
  CHOAM.complete = CMD.complete
end
