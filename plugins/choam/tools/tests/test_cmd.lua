-- CMD (src/45_cmd.lua): the command grammar, symbol mapping, errors with suggestions, autocomplete and history.
local T = require("t")
local wum, mock, ns, env = T.boot()
local CMD, DATA = ns.CMD, ns.DATA
local check = T.check

local function P(input, ctx) return CMD.parse(input, ctx) end

-- Expect a parse to work and the listed fields to match. want = {fn=, key=, sym=, ticker=, exch=, label=, text=, ...}.
local function ok(input, want, ctx)
  local res, err = P(input, ctx)
  if not res then
    check(false, input .. " -> error " .. tostring(err and err.code) .. ": " .. tostring(err and err.message))
    return
  end
  check(T.plain(res), input .. ": result is plain data")
  for k, v in pairs(want or {}) do
    local got
    if k == "key" or k == "sym" or k == "ticker" or k == "exch" or k == "label" or k == "feed" or k == "cb"
      or k == "tenor" or k == "col" or k == "name" or k == "quote" then
      got = res.sec and res.sec[k]
    elseif k == "range" or k == "style" or k == "freq" or k == "interval" or k == "period" or k == "form"
      or k == "action" or k == "list" or k == "pick" or k == "topic" then
      got = res.opts[k]
    elseif k == "nsecs" then
      got, v = #(res.opts.secs or {}), v
    elseif k == "nosec" then
      got, v = res.sec == nil, v
    else
      got = res[k]
    end
    check(got == v, input .. ": " .. k .. " = " .. tostring(got) .. ", wanted " .. tostring(v))
  end
  return res
end

-- Expect a parse error with a code; sug = a suggestion that must be listed.
local function bad(input, code, sug, ctx)
  local res, err = P(input, ctx)
  if res then
    check(false, tostring(input) .. " should fail with " .. code .. " but parsed to " .. res.text)
    return
  end
  check(type(err) == "table" and err.code == code,
    tostring(input) .. ": error code " .. tostring(err and err.code) .. ", wanted " .. code)
  check(type(err.message) == "string" and #err.message > 0, tostring(input) .. ": error has a message")
  check(T.plain(err), tostring(input) .. ": error is plain data")
  if sug then
    check(T.contains(err.suggestions, sug), tostring(input) .. ": suggestion " .. sug .. " in {" ..
      table.concat(err.suggestions or {}, ",") .. "}")
  end
  return err
end

---------------------------------------------------------------- the task's own examples
ok("NVDA US <EQUITY> GP", {fn = "GP", key = "EQUITY", ticker = "NVDA", exch = "US", sym = "NVDA",
  label = "NVDA US Equity", text = "NVDA US Equity GP", feed = "quote"})
ok("ant des", {fn = "DES", key = "EQUITY", ticker = "ANT", exch = "US", sym = "ANT", name = "Anthropic, PBC"})
ok("EURUSD Curncy GP", {fn = "GP", key = "CRNCY", ticker = "EURUSD", sym = "EURUSD=X", label = "EURUSD Curncy"})
ok("CL1 Comdty", {fn = "GP", implicit = true, key = "CMDTY", ticker = "CL1", sym = "CL=F", label = "CL1 Comdty"})
ok("BTC Crypto GP", {fn = "GP", key = "CRYPTO", ticker = "BTC", sym = "BTC-USD", cb = "BTC-USD", feed = "coinbase"})
ok("SPX Index", {fn = "GP", implicit = true, key = "INDEX", ticker = "SPX", sym = "^GSPC", label = "SPX Index"})
ok("7203 JP GP", {fn = "GP", key = "EQUITY", ticker = "7203", exch = "JP", sym = "7203.T", label = "7203 JP Equity"})

---------------------------------------------------------------- the exchange-to-Yahoo map
ok("VOD LN GP", {sym = "VOD.L", exch = "LN"})
ok("SAP GR DES", {sym = "SAP.DE", exch = "GR"})
ok("700 HK GP", {sym = "0700.HK", exch = "HK"})
ok("9988 HK GP", {sym = "9988.HK"})
ok("AIR FP GP", {sym = "AIR.PA"})
ok("ENI IM GP", {sym = "ENI.MI"})
ok("RY CT GP", {sym = "RY.TO"})
ok("BHP AU GP", {sym = "BHP.AX"})
ok("005930 KS GP", {sym = "005930.KS"})
ok("NVDA UQ GP", {sym = "NVDA", exch = "UQ"})
ok("BRK.B US Equity GP", {sym = "BRK-B", ticker = "BRK.B"})
ok("BRK/B GP", {sym = "BRK-B", exch = "US"})
ok("VOD.L GP", {sym = "VOD.L", exch = "LN", ticker = "VOD"})
ok("^GSPC GP", {key = "INDEX", ticker = "SPX", sym = "^GSPC"})

---------------------------------------------------------------- securities alone, and default functions
ok("nvda", {fn = "GP", implicit = true, ticker = "NVDA", exch = "US", key = "EQUITY"})
ok("NVDA US Equity", {fn = "GP", implicit = true, text = "NVDA US Equity GP"})
ok("  nvda   us   gp  ", {fn = "GP", ticker = "NVDA", exch = "US"})
ok("NVDA GP <GO>", {fn = "GP"})
ok("NVDA GP GO", {fn = "GP"})
ok("NVDA GP<GO>", {fn = "GP"})

---------------------------------------------------------------- other yellow keys and symbols
ok("EURUSD FX", {fn = "FX", key = "CRNCY", sym = "EURUSD=X"})
ok("EURUSD FX GP", {fn = "GP", key = "CRNCY"})
ok("EUR Curncy", {sym = "EURUSD=X"})
ok("JPY Curncy GP", {sym = "USDJPY=X", ticker = "USDJPY"})
ok("USDJPY GP", {key = "CRNCY", sym = "USDJPY=X"})
ok("EUR/USD Curncy", {sym = "EURUSD=X"})
ok("GC1 Comdty GP", {sym = "GC=F", ticker = "GC1"})
ok("GC Comdty", {sym = "GC=F"})
ok("CO1 Comdty", {sym = "BZ=F", ticker = "BZ1"})
ok("ETH Crypto", {sym = "ETH-USD", quote = "USD"})
ok("BTCUSD Crypto", {ticker = "BTC", sym = "BTC-USD"})
ok("BTC-EUR Crypto", {ticker = "BTC", sym = "BTC-EUR", quote = "EUR"})
ok("BTC/USDT Crypto", {sym = "BTC-USDT"})
ok("US10Y Govt", {key = "GOVT", tenor = "10Y", col = "10 Yr", feed = "treasury"})
ok("US2Y GP", {key = "GOVT", tenor = "2Y", col = "2 Yr"})
ok("UST30Y Govt GP", {tenor = "30Y"})
ok("SOFR", {key = "MMKT", feed = "nyfed", fn = "GP"})
ok("NVDA US F8 GP", {key = "EQUITY", fn = "GP"})
ok("SPX Index GP 1Y", {key = "INDEX", range = "1Y"})
ok("SPX Index DES", {fn = "DES", key = "INDEX"})
ok("FTSEMIB Index", {sym = "FTSEMIB.MI"})

---------------------------------------------------------------- function arguments
ok("NVDA GP 1Y", {fn = "GP", range = "1Y", text = "NVDA US Equity GP 1Y"})
ok("NVDA GP 5Y CANDLE", {range = "5Y", style = "candle", text = "NVDA US Equity GP 5Y CANDLE"})
ok("NVDA GP ohlc ytd", {range = "YTD", style = "ohlc"})
ok("NVDA GP area", {style = "mountain"})
ok("NVDA GPC 6M", {fn = "GPC", style = "candle", range = "6M"})
ok("NVDA GPO", {fn = "GPO", style = "ohlc"})
ok("NVDA HP W", {fn = "HP", freq = "weekly"})
ok("NVDA HP monthly 5Y", {freq = "monthly", range = "5Y"})
ok("NVDA GIP 5", {fn = "GIP", interval = 5})
ok("NVDA GIP 1MIN", {interval = 1})
ok("NVDA COMP AMD INTC 1Y", {fn = "COMP", nsecs = 2, range = "1Y"})
ok("NVDA COMP AMD LN GR", {fn = "COMP"})
ok("NVDA FA Q", {fn = "FA", period = "quarterly", text = "NVDA US Equity FA Q"})
ok("NVDA CF 10-K", {fn = "CF", form = "10-K"})
ok("NVDA CF DEF 14A", {form = "DEF14A"})
ok("NVDA PEER", {fn = "PEER"})
ok("NVDA RV", {fn = "RV"})
ok("NVDA CN", {fn = "CN"})
ok("MOST GAINERS", {fn = "MOST", pick = "gainers"})
ok("WEI emea", {fn = "WEI", pick = "emea", nosec = true})

---------------------------------------------------------------- bare functions, F-keys and yellow keys alone
for _, f in ipairs({"TOP", "ECO", "FXC", "GC", "MMKT", "CMDTY", "CRYPTO", "MOST", "IMAP", "HOUSE", "SRC", "HELP", "WEI",
  "W"}) do
  ok(f, {fn = f, nosec = true})
end
ok("CRVF", {fn = "GC"})
ok("F1", {fn = "HELP"})
ok("F2", {fn = "GC", key = nil})
ok("F5", {fn = "MMKT"})
ok("F8", {fn = "MOST"})
ok("F9", {fn = "CMDTY"})
ok("F10", {fn = "WEI"})
ok("F11", {fn = "FXC"})
ok("F12", {fn = "CRYPTO"})
ok("EQUITY", {fn = "MOST", nosec = true})
ok("INDEX", {fn = "WEI"})
ok("curncy", {fn = "FXC"})
ok("GOVT", {fn = "GC"})
ok("M-MKT", {fn = "MMKT"})
ok("HELP GP", {fn = "HELP", topic = "GP"})
ok("GP HELP", {fn = "HELP", topic = "GP"})
ok("crvf help", {fn = "HELP", topic = "GC"})

---------------------------------------------------------------- the watchlist
ok("W", {fn = "W", action = "show"})
ok("W ADD NVDA US", {action = "add", nsecs = 1, text = "W ADD NVDA US Equity"})
ok("w add nvda amd spx index", {action = "add", nsecs = 3})
ok("W DEL ANT", {action = "del", nsecs = 1})
ok("W MY LIST", {action = "show", list = "MY LIST"})
bad("W ADD", "needs-arg")
bad("W DEL <GO>", "needs-arg")

---------------------------------------------------------------- the panel's current security
local nv = P("NVDA US Equity GP").sec
bad("GP", "needs-security")
ok("GP", {fn = "GP", ticker = "NVDA"}, {sec = nv})
ok("GP 5Y", {range = "5Y", ticker = "NVDA"}, {sec = nv})
ok("DES", {fn = "DES", ticker = "NVDA"}, {sec = nv})
ok("N", {fn = "TOP", from = "N", nosec = true})
ok("N", {fn = "N", ticker = "NVDA"}, {sec = nv})
ok("N NVDA", {fn = "N", ticker = "NVDA"})
ok("GP NVDA US 1Y", {fn = "GP", ticker = "NVDA", range = "1Y"})
ok("FX", {fn = "FX", ticker = "EURUSD", key = "CRNCY"})
ok("FX", {fn = "FX", ticker = "USDJPY"}, {sec = P("USDJPY Curncy").sec})
bad("CN", "needs-security")
bad("PEER", "needs-security", nil, {sec = P("SPX Index").sec})

---------------------------------------------------------------- errors with suggestions
local e = bad("NVDA GPP", "unknown-function", "GP")
check(e and T.contains(e.fixes, "NVDA GP"), "NVDA GPP offers the fixed command: " .. table.concat(e and e.fixes or {}, "|"))
bad("NVDA US Equity DEZ", "unknown-function", "DES")
bad("NVDA EQUTY GP", "unknown-function", "EQUITY")
bad("NVDA XX GP", "unknown-function")
bad("TOPP", "unknown-function", "TOP")
bad("EURUSDD Curncy GP", "bad-symbol", "EURUSD")
bad("EURXYZ Curncy", "bad-symbol")
bad("CL9 Comdty", "nodata")
bad("XYZQ Comdty GP", "bad-symbol")
bad("SPZ Index", "bad-symbol", "SPX")
bad("NVDA GP 7Y", "bad-arg", "1Y")
bad("NVDA GP XX", "bad-arg")
bad("NVDA GP CANDEL", "bad-arg", "CANDLE")
bad("NVDA GPO CANDLE", "bad-arg")
bad("NVDA GIP 15", "bad-arg", "1")
bad("NVDA FA X", "bad-arg", "A")
bad("NVDA CF 99-Z", "bad-arg")
bad("NVDA COMP", "needs-arg")
bad("NVDA COMP A B C D E", "bad-arg")
bad("MOST GAINER", "bad-arg", "GAINERS")
bad("GP 5Y", "needs-security")
bad("TOP NVDA", "bad-arg")
bad("CMDTY FOO", "bad-arg")
bad("HELP XYZ", "bad-arg")
bad("EQUITY GP", "bad-order")
bad("CORP", "nodata")
bad("F3", "nodata")
bad("F6", "nodata")
bad("MUNI", "nodata")
bad("NVDA CORP GP", "nodata")
bad("NVDA US Index GP", "bad-exchange")
bad("SPX Index FA", "bad-key")
bad("EURUSD Curncy FA", "bad-key")
bad("EURUSD Curncy CN", "bad-key")
bad("NVDA, GP", "bad-char")
bad("W FOO!", "bad-char")
bad("", "empty")
bad("   ", "empty")
bad("GO", "empty")
bad("<GO>", "empty")
bad(string.rep("A", 900), "too-long")
bad(string.rep("A ", 30), "too-long")
bad(nil, "empty")

---------------------------------------------------------------- the universe is consistent with the parser
local n = 0
for _, r in ipairs(DATA.universe) do
  local label = CMD.KEYDEF[r.k].label
  local res, err = P(r.t .. (r.k == "EQUITY" and " US" or "") .. " " .. label .. " GP")
  if not res then
    check(false, r.t .. " " .. label .. " does not parse: " .. tostring(err and err.message))
  else
    n = n + 1
    check(res.sec.key == r.k, r.t .. ": key " .. res.sec.key .. " not " .. r.k)
    check(res.sec.name == r.n or r.k == "EQUITY" and r.x ~= "US", r.t .. ": name")
    if r.y then check(res.sec.sym == r.y, r.t .. ": sym " .. tostring(res.sec.sym) .. " not " .. r.y) end
    if r.k == "EQUITY" then
      check(res.sec.sym == (r.t:gsub("%.", "-")), r.t .. ": equity sym " .. tostring(res.sec.sym))
    end
  end
  -- and without the key: the bare ticker finds the same security (equities, indices, pairs, coins, futures)
  local bare = P(r.t)
  if r.k ~= "GOVT" and r.k ~= "MMKT" then
    check(bare and bare.sec.key == r.k and bare.sec.ticker == r.t, r.t .. " alone resolves to " .. r.k)
  end
end
check(n == #DATA.universe, "every universe row parsed (" .. n .. " of " .. #DATA.universe .. ")")
check(#DATA.universe >= 200, "the universe is large enough: " .. #DATA.universe)

---------------------------------------------------------------- the registry
for _, name in ipairs(CMD.fnNames) do
  local spec = CMD.mnemonics[CMD.lookup(name)]
  check(spec and spec.title and spec.desc and spec.sample, name .. ": title, desc and sample")
  local res, err = P(spec.sample)
  check(res and (res.fn == spec.name or res.from == spec.name), "sample of " .. name .. " parses: " ..
    tostring(spec.sample) .. " " .. tostring(err and err.message))
end
check(not pcall(CMD.register, "NOPE", {}), "register refuses an unknown mnemonic")
check(CMD.register("GP", {draw = function() end}).draw ~= nil, "register adds fields to a mnemonic")
for _, banned in ipairs({"LAUNCHPAD", "BI", "IB", "BQL", "BQNT"}) do
  check(CMD.mnemonics[banned] == nil and CMD.lookup(banned) == nil, banned .. " is not a mnemonic")
end
check(#CMD.KEYBAR == 11 and CMD.KEYBAR[1].fkey == "F2" and CMD.KEYBAR[11].key == "CRYPTO", "key bar F2 to F12")
check(CMD.KEYBAR[2].free == false, "F3 (corporate bonds) is marked as having no free source")

---------------------------------------------------------------- the global the game's lua.eval reaches
check(type(env.CHOAM) == "table" and env.CHOAM.parse == CMD.parse, "CHOAM.parse is exported")
local viaGlobal = env.CHOAM.parse("NVDA US Equity GP")
check(viaGlobal and viaGlobal.fn == "GP" and viaGlobal.sec.sym == "NVDA", "CHOAM.parse works through the global")

---------------------------------------------------------------- autocomplete
local function texts(l)
  local out = {}
  for _, e in ipairs(l) do out[#out + 1] = e.text end
  return out
end
check(T.contains(texts(CMD.complete("NV")), "NVDA"), "complete NV finds NVDA")
check(T.contains(texts(CMD.complete("GP")), "GPC") and T.contains(texts(CMD.complete("GP")), "GPO"), "complete GP")
check(T.contains(texts(CMD.complete("anth")), "ANT"), "complete anth finds ANT by name")
check(CMD.complete("nvda")[1].text == "NVDA", "the exact ticker comes first")
check(#CMD.complete("") == 0, "complete of nothing is empty")
check(#CMD.complete("A", 3) == 3, "complete honours the limit")
check(T.contains(texts(CMD.complete("BT")), "BTC Crypto"), "non-equities carry their key")

---------------------------------------------------------------- history
local h = CMD.newHistory(3, {"A", "B"})
check(h:prev("typing") == "B", "prev returns the newest")
check(h:prev() == "A", "prev walks back")
check(h:prev() == "A", "prev stays on the oldest")
check(h:next() == "B", "next walks forward")
check(h:next() == "typing", "next past the newest restores the draft")
check(h:next() == nil, "next with no walk gives nil")
h:push("C")
h:push("C")
check(#h:list() == 3, "a repeat of the last entry is not added")
h:push("D")
check(#h:list() == 3 and h:list()[1] == "B", "history keeps the newest max entries")
h:push("   ")
check(#h:list() == 3, "blank lines are not kept")
local big = CMD.newHistory(50)
for i = 1, 60 do big:push("CMD " .. i) end
check(#big:list() == 50 and big:list()[50] == "CMD 60", "50 entries by default")
local loaded = CMD.newHistory(50, {"X", 5, "", "Y"})
check(#loaded:list() == 2, "loading drops non-strings and blanks")

T.finish("test_cmd")
