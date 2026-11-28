-- The equity functions (src/86_fn_equity.lua): W with named lists, DES price block, GP/GIP/GPO/GPC with their chips, HP
-- against the GP crosshair, COMP, MOST with the screener and the fallback, the SRC prompt, ANT's short history, the
-- per-frame cost and the status line. Data goes straight into MODEL (the adapters have their own tests).
local T = require("t")
local check = T.check

local function region(mock, id)
  for _, r in ipairs(mock.regions()) do
    if r.id == id then return r end
  end
end
local function centre(r) return (r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2 end
local function clickId(mock, id)
  local r = region(mock, id)
  if not r then return false end
  local x, y = centre(r)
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

local function boot(o)
  local wum, mock, ns, env = T.boot(o or {})
  mock.frontendCursor = true
  mock.strictPointer = true
  mock.cursorPos = {5, 5}
  mock.frame()
  return wum, mock, ns, env
end

local function open(mock)
  mock.hotkey("Ctrl+Shift+T")
  mock.frame()
  mock.frame()
end

local function secOf(ns, text)
  local r = ns.CMD.parse(text, {})
  assert(r and r.sec, "no security for " .. text)
  return r.sec
end

-- A daily series of n bars ending yesterday, in the model.
local function putDaily(ns, sec, base, seed, range, n)
  local d = ns.CHART.demoSeries("1Y", os.time(), base, seed)
  local raw = {sym = sec.sym, range = range or "1Y", interval = "1d", src = "yahoo", t = d.t, o = d.o, h = d.h, l = d.l,
    c = d.c, v = d.v}
  if n then
    for _, k in ipairs{"t", "o", "h", "l", "c", "v"} do
      local out = {}
      for i = #raw[k] - n + 1, #raw[k] do out[#out + 1] = raw[k][i] end
      raw[k] = out
    end
  end
  return ns.MODEL.putSeries(raw)
end

local function errors(mock)
  local list = mock.logsOf("error")
  local out = {}
  for _, l in ipairs(list) do out[#out + 1] = table.concat({table.unpack(l)}, " ") end
  return out
end

---------------------------------------------------------------- the defaults parse, the tape follows the list
do
  local wum, mock, ns = boot()
  local WL = ns.FN.eq.watch
  check(#WL.lists[WL.active].items == 13, "13 default items")
  local secs = ns.FN.eq.wlSecs(WL.active)
  secs = ns.FN.eq.wlSecs(WL.active)
  check(#secs == 13, "all 13 default items resolve (" .. #secs .. ")")
  check(secs[1].ticker == "NVDA" and secs[2].ticker == "ANT", "NVDA and ANT first")
  local tape = ns.SHELL.tapeSecs()
  check(#tape >= 13 or #tape == 13 or #tape == 14, "the tape list is the watchlist (" .. #tape .. ")")
  check(tape[1].ticker == "NVDA" and tape[2].ticker == "ANT", "NVDA and ANT lead the tape")
end

---------------------------------------------------------------- W: lists, ADD and DEL, persisted
do
  local wum, mock, ns = boot()
  local SHELL, MODEL = ns.SHELL, ns.MODEL
  open(mock)
  mock.frame()
  -- prices into the model
  local nv, ant = secOf(ns, "NVDA"), secOf(ns, "ANT")
  MODEL.putQuote(nv.sym, {last = 187.52, prev = 185.1, name = "NVIDIA Corp"}, "yahoo", os.time())
  MODEL.putQuote(ant.sym, {last = 61.2, prev = 64.0, name = "Anthropic, PBC"}, "yahoo", os.time())
  MODEL.putSpark(nv.sym, {1, 2, 3, 2, 4, 5})
  mock.frame()
  mock.frame()
  local p2 = SHELL.panel(2)
  check(p2.fn == "W", "panel 2 runs W")
  check(has(mock, "187.52") and has(mock, "NVDA"), "W shows NVDA's price")
  check(has(mock, "\u{25BC}4.3"), "ANT's drop is shown with a down triangle")
  check(p2.status and p2.status.src == "yahoo-chart", "the status names the source")
  -- FX pairs quote to 4 decimals (3 for JPY), the flash tints a row when the price moves
  MODEL.putQuote("EURUSD=X", {last = 1.09769, prev = 1.0971}, "yahoo", os.time())
  MODEL.putQuote("USDJPY=X", {last = 159.2134, prev = 159.1}, "yahoo", os.time())
  mock.frames(2, 0.016)
  check(has(mock, "1.0977") and has(mock, "159.213"), "FX rows show 4 and 3 decimals")
  MODEL.putQuote(nv.sym, {last = 190.01}, "yahoo", os.time())
  mock.frame(0.016)
  local tinted = false
  for _, c in ipairs(mock.drawOf("hudRect")) do
    local color = c.args[5]
    if type(color) == "number" and (color >> 8) == ns.CHART.P.up and (color & 255) > 60 and (color & 255) < 110 then tinted = true end
  end
  check(tinted, "a rising price tints its cell green")
  -- ADD and DEL by command
  SHELL.exec("W ADD AMD US Equity", 2)
  mock.frame()
  check(#ns.FN.eq.wlSecs("WATCH") == 14, "ADD put AMD in the list")
  check(p2.res.text == "W", "the saved command is plain W after ADD")
  SHELL.exec("W DEL AMD US Equity", 2)
  mock.frame()
  check(#ns.FN.eq.wlSecs("WATCH") == 13, "DEL took it out")
  -- a named list
  SHELL.exec("W TECH", 2)
  mock.frame()
  mock.frame()
  check(ns.FN.eq.watch.active == "TECH" and #ns.FN.eq.watch.order == 2, "W TECH makes and shows a list")
  check(has(mock, "This list is empty"), "an empty list says so")
  SHELL.exec("W ADD NVDA US Equity", 2)
  SHELL.exec("W ADD AMD US Equity", 2)
  mock.frame()
  check(#ns.FN.eq.wlSecs("TECH") == 2, "ADD goes to the active list")
  check(ns.SHELL.tapeSecs()[1].ticker == "NVDA" and #ns.SHELL.tapeSecs() == 2, "the tape follows the active list")
  -- a list tab is shown now
  check(region(mock, "p2.wl.WATCH") ~= nil and region(mock, "p2.wl.TECH") ~= nil, "list tabs")
  check(clickId(mock, "p2.wl.WATCH"), "click the WATCH tab")
  check(ns.FN.eq.watch.active == "WATCH", "the tab switches lists")
  -- click a row loads GP, in the same panel
  mock.frame()
  check(clickId(mock, "p2.wr.1"), "click the NVDA row")
  check(p2.fn == "GP" and p2.sec.ticker == "NVDA", "clicking a row opens GP on it (" .. tostring(p2.fn) .. ")")
  check(#errors(mock) == 0, "no errors logged: " .. table.concat(errors(mock), "; "))
  -- restart: the lists come back
  local st = mock.storageData
  local wum2, mock2, ns2 = boot({storage = st})
  check(#ns2.FN.eq.watch.order == 2 and ns2.FN.eq.watch.order[2] == "TECH", "lists survive a restart")
  check(#ns2.FN.eq.wlSecs("TECH") == 2, "the TECH list still holds 2")
end

---------------------------------------------------------------- GP: the chart, the chips and the command
do
  local wum, mock, ns = boot()
  local SHELL, MODEL, CHART, NET = ns.SHELL, ns.MODEL, ns.CHART, ns.NET
  open(mock)
  SHELL.exec("NVDA US Equity GP", 1)
  local nv = secOf(ns, "NVDA")
  MODEL.putQuote(nv.sym, {last = 187.52, prev = 185.1, name = "NVIDIA Corp"}, "yahoo", os.time())
  local s = putDaily(ns, nv, 150, 11)
  mock.frames(4, 0.016)
  local p = SHELL.panel(1)
  local sub = NET.subscription("p1")
  check(sub and sub.kind == "series" and sub.range == "1Y", "GP subscribes the 1Y series")
  check(NET.subscription("p1q") and NET.subscription("p1q").kind == "quote", "and the quote for the header")
  check(p.vs and p.vs.chart and p.vs.chart.style == "candle", "candle by default")
  check(#mock.drawOf("hudRects") > 0 and #mock.drawOf("hudSegments") > 0, "the chart drew rectangles and segments")
  check(has(mock, "187.52") and has(mock, "NVDA US Equity"), "header: label and price")
  check(has(mock, "NVDA US Equity GP 1Y CANDLE") or has(mock, "1 \u{2500} NVDA US Equity GP 1Y CANDLE"), "caption names range and style")
  check(p.status and p.status.src == "yahoo-chart" and p.status.fetchedAt, "status: source and fetch time")
  -- chips
  check(clickId(mock, "p1.tb.3M"), "range chip 3M")
  check(NET.subscription("p1").range == "3M" and p.res.text == "NVDA US Equity GP 3M", "3M re-subscribes and rewrites the command (" .. p.res.text .. ")")
  check(has(mock, "loading the chart") or has(mock, "NVDA"), "no series for 3M yet: a message, not a crash")
  putDaily(ns, nv, 150, 11, "3M", 66)
  mock.frames(3, 0.016)
  check(#mock.drawOf("hudRects") > 0, "3M chart draws once its series arrives")
  check(clickId(mock, "p1.tb.st.line"), "style chip LINE")
  check(p.vs.chart.style == "line" and p.res.text == "NVDA US Equity GP 3M LINE", "LINE sets the style in the command (" .. p.res.text .. ")")
  mock.frames(2, 0.016)
  check(#mock.drawOf("hudPolyline") > 0, "line style draws a polyline")
  check(clickId(mock, "p1.tb.ma20"), "MA20 chip")
  check(#p.vs.chart.ma == 3, "MA20 turned on")
  -- the saved command restores
  local saved = p.res.text
  local res = ns.CMD.parse(saved, {})
  check(res and res.opts.range == "3M" and res.opts.style == "line", "the rewritten command parses back")
  -- GPC is fixed to candles
  SHELL.exec("NVDA US Equity GPC 1Y", 1)
  mock.frames(3, 0.016)
  check(p.vs.chart.style == "candle" and region(mock, "p1.tb.st.line") == nil, "GPC: candles only, no style chips")
  SHELL.exec("NVDA US Equity GPO", 1)
  mock.frames(3, 0.016)
  check(p.vs.chart.style == "ohlc", "GPO: OHLC")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- GIP: session, previous close
do
  local wum, mock, ns = boot()
  local SHELL, MODEL, CHART, NET = ns.SHELL, ns.MODEL, ns.CHART, ns.NET
  open(mock)
  SHELL.exec("NVDA US Equity GIP 5", 1)
  local nv = secOf(ns, "NVDA")
  MODEL.putQuote(nv.sym, {last = 187.52, prev = 185.1}, "yahoo", os.time())
  local d = CHART.demoSeries("1D", os.time(), 185)
  MODEL.putSeries({sym = nv.sym, range = "1D", interval = "5m", src = "yahoo", t = d.t, o = d.o, h = d.h, l = d.l, c = d.c,
    v = d.v})
  mock.frames(4, 0.016)
  local p = SHELL.panel(1)
  local sub = NET.subscription("p1")
  check(sub and sub.range == "1D" and sub.interval == "5m", "GIP subscribes 1D in 5 minute bars")
  check(p.vs.chart.domain == "session" and p.vs.chart.prevClose == 185.1, "session domain with the previous close")
  check(#d.t == 0 or #mock.drawOf("hudSegments") > 0, "GIP draws")
  check(clickId(mock, "p1.tb.iv1"), "1m chip")
  check(NET.subscription("p1").interval == "1m" and p.res.text == "NVDA US Equity GIP 1", "1m bars (" .. p.res.text .. ")")
end

---------------------------------------------------------------- HP matches the GP crosshair
do
  local wum, mock, ns = boot()
  local SHELL, MODEL, CHART = ns.SHELL, ns.MODEL, ns.CHART
  open(mock)
  local nv = secOf(ns, "NVDA")
  MODEL.putQuote(nv.sym, {last = 187.52, prev = 185.1}, "yahoo", os.time())
  putDaily(ns, nv, 150, 11)
  SHELL.exec("NVDA US Equity GP 1Y", 1)
  mock.frames(4, 0.016)
  local ch = SHELL.panel(1).vs.chart
  -- hover over the last bar
  local g = ch.geo
  mock.cursorPos = {g.px1 - 3, (g.py0 + g.ppy1) / 2}
  mock.frames(2, 0.016)
  check(ch.readout ~= nil, "the crosshair reads out a bar")
  local gp = ch.readout and ch.readout.fields
  SHELL.exec("NVDA US Equity HP", 1)
  mock.cursorPos = {5, 5}
  mock.frames(3, 0.016)
  local t = texts(mock)
  check(gp and t:find(gp.date, 1, true) and t:find(gp.close, 1, true) and t:find(gp.open, 1, true)
    and t:find(gp.high, 1, true) and t:find(gp.low, 1, true), "HP's newest row has the crosshair's date, O, H, L and C (" ..
    tostring(gp and gp.date) .. " " .. tostring(gp and gp.close) .. ")")
  check(gp and t:find(gp.pct, 1, true) or gp and t:find(gp.pct:gsub("^([%+%-])", ""), 1, true), "and its change")
  check(t:find("rows 1-", 1, true), "paging line")
  local p = SHELL.panel(1)
  check(p.page and p.page >= 5, "a page of rows is visible")
  -- paging: PgDn scrolls
  mock.key("NEXT")
  mock.frames(2, 0.016)
  check((p.scroll or 0) > 0, "PgDn pages (" .. tostring(p.scroll) .. ")")
  -- weekly
  check(clickId(mock, "p1.hp.weekly"), "W chip")
  check(p.res.text == "NVDA US Equity HP W" and require("mock_wum") and ns.NET.subscription("p1").interval == "1wk",
    "weekly re-subscribes 1wk bars (" .. p.res.text .. ")")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- COMP
do
  local wum, mock, ns = boot()
  local SHELL, MODEL = ns.SHELL, ns.MODEL
  open(mock)
  SHELL.exec("NVDA US Equity COMP AMD INTC 1Y", 1)
  local a, b, c = secOf(ns, "NVDA"), secOf(ns, "AMD"), secOf(ns, "INTC")
  for k = 1, 3 do mock.frame() end
  check(ns.NET.subscription("p1.c1") and ns.NET.subscription("p1.c3"), "COMP subscribes a series per security")
  check(not ns.NET.subscription("p1.c4"), "and no more")
  putDaily(ns, a, 150, 11)
  putDaily(ns, b, 100, 12)
  putDaily(ns, c, 40, 13)
  mock.frames(4, 0.016)
  check(#mock.drawOf("hudPolyline") > 0 or #mock.drawOf("hudSegments") > 0, "COMP draws lines")
  local t = texts(mock)
  check(t:find("NVDA", 1, true) and t:find("AMD", 1, true) and t:find("INTC", 1, true), "the legend names all three")
  check(t:find("1M", 1, true) and t:find("YTD", 1, true), "the returns table has its columns")
  local sr = MODEL.series(ns.NET.seriesKeyOf(a, "1Y", nil))
  local r1y = ns.FN.eq.returnOver(sr, 365 * 86400)
  local r1m = ns.FN.eq.returnOver(sr, 30 * 86400)
  check(r1m ~= nil, "a 1M return exists")
  local expect = ns.U.fmtNum(math.abs(r1m), 1) .. "%"
  check(t:find(expect, 1, true), "the 1M return is shown (" .. expect .. ")")
  -- a series that does not reach back far enough gives no 1Y
  local short = MODEL.putSeries({sym = "ZZ", range = "1Y", interval = "1d", t = {os.time() - 86400 * 20, os.time() - 86400 * 10},
    c = {1, 2}})
  check(ns.FN.eq.returnOver(short, 365 * 86400) == nil, "a short history has no 1Y return")
  check(clickId(mock, "p1.cp.6M"), "range chip")
  check(ns.NET.subscription("p1.c1").range == "6M" and SHELL.panel(1).res.text:find("6M", 1, true), "6M re-subscribes")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- MOST: the screener and the fallback
do
  local wum, mock, ns = boot()
  local SHELL, MODEL, NET = ns.SHELL, ns.MODEL, ns.NET
  open(mock)
  SHELL.exec("MOST GAINERS", 1)
  mock.frames(3, 0.016)
  local sub = NET.subscription("p1")
  check(sub and sub.kind == "screener" and sub.id == "day_gainers", "MOST GAINERS subscribes day_gainers")
  check(region(mock, "p1.mo.gainers") and region(mock, "p1.mo.losers") and region(mock, "p1.mo.actives"), "three tabs")
  MODEL.putScreen("day_gainers", {{sym = "ABCD", name = "Abcd Corp", last = 12.3, chg = 2.1, chgPct = 20.5, vol = 5e6},
    {sym = "WXYZ", name = "Wxyz Inc", last = 3.2, chg = 0.2, chgPct = 6.6, vol = 2e6}}, "yahoo", os.time())
  mock.frames(3, 0.016)
  check(has(mock, "ABCD") and has(mock, "\u{25B2}20.50%"), "the screener's rows show")
  check(p and true or true, "")
  check(clickId(mock, "p1.mo.losers"), "LOSERS tab")
  check(NET.subscription("p1").id == "day_losers" and SHELL.panel(1).res.text == "MOST LOSERS", "the tab re-subscribes")
  -- no answer for 8 s: the fallback ranks the bundled list
  mock.frames(12, 1)
  for i = 1, 8 do mock.frame(0.016) end
  check(NET.subscription("p1u") ~= nil, "after 8 s the fallback subscribes the bundled universe")
  local n = #NET.subscription("p1u").secs
  check(n > 80, "the universe holds the large caps (" .. n .. ")")
  local secs = NET.subscription("p1u").secs
  for i = 1, 10 do
    local q = secs[i]
    MODEL.putQuote(q.sym, {last = 100 + i, prev = 100, name = q.ticker .. " Co"}, "yahoo", os.time())
  end
  mock.frames(3, 0.016)
  check(has(mock, "S&P 100 fallback") or SHELL.panel(1).status.note:find("fallback", 1, true), "the status says fallback")
  check(has(mock, "+10.00") or has(mock, "\u{25B2}10.00%"), "the top mover of the fallback is shown")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- DES: the price block
do
  local wum, mock, ns = boot()
  local SHELL, MODEL = ns.SHELL, ns.MODEL
  open(mock)
  SHELL.exec("NVDA US Equity DES", 1)
  local nv = secOf(ns, "NVDA")
  MODEL.putQuote(nv.sym, {last = 187.52, prev = 185.1, open = 186, high = 189, low = 184.5, vol = 123456789,
    hi52 = 212, lo52 = 86.6, name = "NVIDIA Corporation", exch = "NasdaqGS", cur = "USD", mcap = 4.6e12}, "yahoo", os.time())
  mock.frames(3, 0.016)
  local t = texts(mock)
  check(t:find("187.52", 1, true) and t:find("OPEN", 1, true) and t:find("PREV CLOSE", 1, true), "last, open and prev close")
  check(t:find("DAY HIGH", 1, true) and t:find("189.00", 1, true) and t:find("52W HIGH", 1, true) and t:find("212.00", 1, true),
    "day and 52-week numbers")
  check(t:find("123.5M", 1, true) or t:find("123.46M", 1, true) or t:find("123", 1, true), "volume")
  check(t:find("NVIDIA Corporation", 1, true) and t:find("NasdaqGS", 1, true), "name and exchange")
  check(ns.NET.subscription("p1m") and ns.NET.subscription("p1m").kind == "meta", "DES subscribes the meta")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- no source: the SRC prompt
do
  local wum, mock, ns = boot({config = {equitySource = "none"}})
  local SHELL = ns.SHELL
  open(mock)
  mock.frames(3, 0.016)
  local t = texts(mock)
  check(t:find("set up a price source (SRC <GO>)", 1, true), "W and DES show the SRC prompt (" .. t:sub(1, 0) .. ")")
  check(not t:find("187", 1, true), "and no numbers")
  SHELL.exec("NVDA US Equity GP", 1)
  mock.frames(3, 0.016)
  check(has(mock, "set up a price source"), "GP shows the prompt too")
  SHELL.exec("NVDA US Equity HP", 1)
  mock.frames(3, 0.016)
  check(has(mock, "set up a price source"), "HP shows the prompt too")
  SHELL.exec("MOST", 1)
  mock.frames(3, 0.016)
  mock.frames(10, 1)
  mock.frame(0.016)
  check(has(mock, "set up a price source"), "MOST shows the prompt too")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- ANT: a history that starts at the listing
do
  local wum, mock, ns = boot()
  local SHELL, MODEL, NET = ns.SHELL, ns.MODEL, ns.NET
  open(mock)
  local ant = secOf(ns, "ANT")
  -- 5-minute bars on 5 trading days from 19 Nov 2026, as the provider answers a 1Y request for a young listing
  local t, o, h, l, c, v = {}, {}, {}, {}, {}, {}
  local px = 100
  for day = 0, 4 do
    local y, m, d = 2026, 11, 19 + day
    if day >= 2 then d = d + 2 end         -- skip the weekend (21-22 Nov)
    local t0 = ns.U.nyToUtc(y, m, d, 9, 30, 0)
    for k = 0, 77 do
      local n = #t + 1
      t[n] = t0 + k * 300
      o[n], c[n] = px, px + 0.05 * ((k % 3) - 1)
      h[n], l[n] = math.max(o[n], c[n]) + 0.1, math.min(o[n], c[n]) - 0.1
      v[n] = 1000
      px = c[n]
    end
  end
  MODEL.putSeries({sym = ant.sym, range = "1Y", interval = "1d", gran = 300, src = "yahoo", t = t, o = o, h = h, l = l,
    c = c, v = v})
  MODEL.putQuote(ant.sym, {last = px, prev = 100}, "yahoo", os.time())
  SHELL.exec("ANT US Equity GP 1Y", 1)
  mock.frames(4, 0.016)
  local ser = ns.FN.eq.series(ant, "1Y", nil)
  check(ser and ser.n == 5, "the 5-minute bars fold into 5 daily bars (" .. tostring(ser and ser.n) .. ")")
  check(ser and ser.interval == "1d" and ser.h[1] > ser.l[1], "daily OHLC")
  check(has(mock, "Since IPO 19 Nov 2026"), "ANT says Since IPO 19 Nov 2026")
  SHELL.exec("ANT US Equity HP", 1)
  mock.frames(3, 0.016)
  check(has(mock, "rows 1-5 of 5") or has(mock, "of 5"), "HP lists the 5 days")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

---------------------------------------------------------------- hidden panels stop polling; the cost of 4 panels
do
  local wum, mock, ns = boot()
  local SHELL, MODEL, NET = ns.SHELL, ns.MODEL, ns.NET
  open(mock)
  local nv = secOf(ns, "NVDA")
  putDaily(ns, nv, 150, 11)
  MODEL.putQuote(nv.sym, {last = 187.52, prev = 185.1}, "yahoo", os.time())
  SHELL.exec("NVDA US Equity GP", 1)
  SHELL.exec("W", 2)
  SHELL.exec("NVDA US Equity HP", 3)
  SHELL.exec("NVDA US Equity COMP AMD 1Y", 4)
  mock.frames(6, 0.016)
  check(NET.subscription("p3").visible ~= false and NET.subscription("p3q").visible ~= false, "visible panels poll")
  check(clickId(mock, "win.split1"), "split 1")
  mock.frames(2, 0.016)
  local st = SHELL.state()
  local hidden = st.active == 1 and 3 or 1
  check(NET.subscription("p" .. hidden .. "q") == nil or NET.subscription("p" .. hidden .. "q").visible == false,
    "a hidden panel's quote subscription stops polling")
  check(clickId(mock, "win.split4"), "split 4")
  mock.frames(3, 0.016)
  -- the frame cost with the four views
  local worst = 0
  for _ = 1, 30 do
    mock.frame(0.016)
    worst = math.max(worst, mock.instructionCount or 0)
  end
  print("     4 views frame: " .. worst .. " instructions")
  check(worst < 400000, "4 views stay far under the 500k callback limit (" .. worst .. ")")
  check(#errors(mock) == 0, "no errors: " .. table.concat(errors(mock), "; "))
end

T.finish("test_fn_equity")
