-- CHART (src/65_chart.lua): nice ticks, the session time axis, candle/OHLC/line/mountain/volume geometry, the cache,
-- the crosshair readout, zoom and pan, and the fallback without the batched draw calls.
local T = require("t")
local wum, mock, ns = T.boot({config = {showChip = false}})
local CHART, U = ns.CHART, ns.U
local check = T.check

local function eq(a, b, what) check(a == b, what .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, eps, what) check(math.abs(a - b) <= (eps or 1e-9), what .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local BATCHED = {hudPolyline = true, hudSegments = true, hudRects = true, hudTris = true}

-- One draw callback that draws whatever `scene` holds: {{ch, series, x0, y0, x1, y1, opts}, ...}.
local scene = {}
wum.draw.on("hud", function()
  for _, d in ipairs(scene) do CHART.draw(d[1], d[2], d[3], d[4], d[5], d[6], d[7]) end
end)
local function frame(list)
  scene = list
  mock.frame()
  return mock.drawCalls()
end
local function callsOf(calls, name)
  local out = {}
  for _, c in ipairs(calls) do if c.fn == name then out[#out + 1] = c end end
  return out
end
local function batchedCount(calls)
  local n = 0
  for _, c in ipairs(calls) do if BATCHED[c.fn] then n = n + 1 end end
  return n
end

---------------------------------------------------------------- nice ticks
local function ticksOk(lo, hi, maxT, want, what)
  local r = CHART.ticks(lo, hi, maxT)
  check(T.eq(r.ticks, want), what .. ": got {" .. table.concat(r.ticks, ", ") .. "}")
  return r
end
local r = ticksOk(0.0123, 0.0456, 6, {0.02, 0.03, 0.04}, "0.0123-0.0456, 6 ticks")
eq(r.step, 0.01, "0.0123-0.0456 step")
eq(r.dec, 2, "0.0123-0.0456 decimals")
r = ticksOk(0.0123, 0.0456, 8, {0.015, 0.02, 0.025, 0.03, 0.035, 0.04, 0.045}, "0.0123-0.0456, 8 ticks")
eq(r.dec, 3, "0.005 step decimals")
r = ticksOk(7000, 7400, 6, {7000, 7100, 7200, 7300, 7400}, "7000-7400, 6 ticks")
eq(r.step, 100, "7000-7400 step")
eq(r.dec, 0, "7000-7400 decimals")
ticksOk(7000, 7400, 4, {7000, 7200, 7400}, "7000-7400, 4 ticks")
ticksOk(7012.5, 7389, 6, {7100, 7200, 7300}, "7012.5-7389")
ticksOk(-3.2, 4.9, 6, {-2, 0, 2, 4}, "negative to positive")
ticksOk(149.3, 149.3, 6, {148, 148.5, 149, 149.5, 150, 150.5}, "a flat range widens by 1 %")
eq(CHART.niceStep(0.00666), 0.01, "niceStep 0.00666")
eq(CHART.niceStep(80), 100, "niceStep 80")
eq(CHART.niceStep(1000), 1000, "niceStep 1000 (log rounding)")
eq(CHART.niceStep(0.001), 0.001, "niceStep 0.001 (log rounding)")
eq(CHART.niceStep(2.1), 5, "niceStep 2.1")
-- properties over many ranges: within [lo, hi], at most maxTicks, at least 2, evenly stepped, 1-2-5 steps
local seed = 7
local function rnd()
  seed = (seed * 1103515245 + 12345) % 2147483648
  return seed / 2147483648
end
local bad = 0
for _ = 1, 400 do
  local scale = 10 ^ math.floor(rnd() * 12 - 5)
  local lo = (rnd() * 2 - 0.5) * scale
  local hi = lo + (0.01 + rnd()) * scale
  local maxT = 4 + math.floor(rnd() * 6)
  local t = CHART.ticks(lo, hi, maxT)
  local ok = #t.ticks >= 2 and #t.ticks <= maxT
  for i, v in ipairs(t.ticks) do
    if v < lo - t.step * 1e-6 or v > hi + t.step * 1e-6 then ok = false end
    if i > 1 and math.abs((v - t.ticks[i - 1]) - t.step) > t.step * 1e-6 then ok = false end
  end
  local m = t.step / 10 ^ math.floor(math.log(t.step, 10) + 1e-9)
  if not (math.abs(m - 1) < 1e-6 or math.abs(m - 2) < 1e-6 or math.abs(m - 5) < 1e-6) then ok = false end
  if not ok then bad = bad + 1 end
end
eq(bad, 0, "random ranges with bad tick sets")

---------------------------------------------------------------- intervals
eq(CHART.intervalSec("5m"), 300, "5m")
eq(CHART.intervalSec("1h"), 3600, "1h")
eq(CHART.intervalSec("1d"), 86400, "1d")
eq(CHART.intervalSec("1wk"), 604800, "1wk")
eq(CHART.intervalSec(60), 60, "seconds")
eq(CHART.intervalSec("x"), nil, "unknown interval")

---------------------------------------------------------------- series builders
-- Intraday 5-minute bars on the given New York days {y, m, d} between hh:mm and hh:mm, as a US equity.
local function intraday(days, from, to, step)
  step = step or 300
  local s = {key = "T:intra", interval = step == 300 and "5m" or (step // 60) .. "m", t = {}, o = {}, h = {}, l = {},
    c = {}, v = {}}
  local px = 100
  for _, d in ipairs(days) do
    local t0 = U.nyToUtc(d[1], d[2], d[3], from[1], from[2], 0)
    local t1 = U.nyToUtc(d[1], d[2], d[3], to[1], to[2], 0)
    for t = t0, t1 - step, step do
      local n = #s.t + 1
      s.t[n], s.o[n], s.c[n] = t, px, px + 0.1
      s.h[n], s.l[n], s.v[n] = px + 0.3, px - 0.2, 1000 + n
      px = px + 0.1
    end
  end
  return s
end

-- Daily bars from explicit {y, m, d, o, h, l, c, v} rows (09:30 New York stamps, as the chart answer gives them).
local function daily(rows)
  local s = {key = "T:daily", interval = "1d", t = {}, o = {}, h = {}, l = {}, c = {}, v = {}}
  for i, r in ipairs(rows) do
    s.t[i] = U.nyToUtc(r[1], r[2], r[3], 9, 30, 0)
    s.o[i], s.h[i], s.l[i], s.c[i], s.v[i] = r[4], r[5], r[6], r[7], r[8]
  end
  return s
end

---------------------------------------------------------------- the session axis: no gap across 16:00-09:30
do
  -- Tuesday 24 Nov 2026 14:00-16:00 and Wednesday 25 Nov 09:30-11:00 (EST)
  local s = intraday({{2026, 11, 24}, {2026, 11, 25}}, {14, 0}, {16, 0})
  local s2 = intraday({{2026, 11, 25}}, {9, 30}, {11, 0})
  for i = 1, #s2.t do
    local n = #s.t + 1
    s.t[n], s.o[n], s.h[n], s.l[n], s.c[n], s.v[n] = s2.t[i], s2.o[i], s2.h[i], s2.l[i], s2.c[i], s2.v[i]
  end
  -- drop the 25th's afternoon bars intraday() added (14:00-16:00 on the 25th), keep the morning ones
  local p = CHART.prepare(s)
  eq(p.mode, "session", "5m US bars use the session axis")
  eq(p.slot, 300, "slot is the interval")
  -- the last bar of Tuesday (15:55) and the first of Wednesday (09:30) are one slot apart, like two bars in a session
  local lastTue, firstWed
  for i = 1, p.n do
    local tt = U.nyTime(p.t[i])
    if tt.day == 24 then lastTue = i end
    if tt.day == 25 and tt.hour == 9 and tt.min == 30 then firstWed = i end
  end
  check(lastTue and firstWed, "found the 15:55 and 09:30 bars")
  if lastTue and firstWed then
    eq(U.nyFormat(p.t[lastTue], "%H:%M"), "15:55", "last Tuesday bar")
    near(p.xs[firstWed] - p.xs[lastTue], 300, 1e-9, "15:55 -> 09:30 is one slot (no overnight gap)")
    near(p.xs[lastTue] - p.xs[lastTue - 1], 300, 1e-9, "15:50 -> 15:55 is one slot")
    -- 16:00 of Tuesday and 09:30 of Wednesday are the same x
    near(p.xs[lastTue] + 150, p.xs[firstWed] - 150, 1e-9, "16:00 Tue == 09:30 Wed on the axis")
  end
  -- the same in pixels: draw it and compare candle centres
  local ch = CHART.new{style = "candle", ma = {}, volume = false}
  local calls = frame{{ch, s, 0, 0, 1000, 400}}
  local g = ch.geo
  local X = g.X
  near(X(p.xs[firstWed]) - X(p.xs[lastTue]), X(p.xs[lastTue]) - X(p.xs[lastTue - 1]), 1e-6,
    "pixel spacing across the night equals spacing inside the session")
  check(#calls > 0, "drew something")
end

-- Friday to Monday intraday (weekend cut out), across the end of daylight time (Sunday 1 Nov 2026).
do
  local s = intraday({{2026, 10, 30}, {2026, 11, 2}}, {9, 30}, {16, 0})
  local p = CHART.prepare(s)
  local nPerDay = 78
  eq(p.n, 2 * nPerDay, "two full sessions of 5-minute bars")
  eq(#p.days, 2, "two session days")
  near(p.xs[nPerDay + 1] - p.xs[nPerDay], 300, 1e-9, "Friday 15:55 -> Monday 09:30 is one slot")
  near(p.days[2].start, 23400, 1e-9, "Monday starts where Friday's 6.5 h session ends")
  -- 09:30 is the session start on both sides of the DST change (13:30 UTC on Friday, 14:30 UTC on Monday)
  eq(p.t[nPerDay + 1] - p.t[1], 3 * 86400 + 3600, "Monday 09:30 EST is 3 days and 1 hour after Friday 09:30 EDT")
  near(p.xs[1], 150, 1e-9, "Friday 09:30 bar centre")
  near(p.xs[nPerDay + 1], 23400 + 150, 1e-9, "Monday 09:30 bar centre")
  near(p.full1, 2 * 23400, 1e-9, "the full domain is two sessions")
end

-- The day after Thanksgiving closes at 13:00: its session is 3.5 h long.
do
  local s = intraday({{2026, 11, 27}, {2026, 11, 30}}, {9, 30}, {13, 0})
  local p = CHART.prepare(s)
  eq(p.days[1].len, 12600, "early close day is 3.5 h")
  near(p.xs[43] - p.xs[42], 300, 1e-9, "Friday 12:55 -> Monday 09:30 is one slot")
end

-- A one-day GIP spans the whole session even before it ends.
do
  local s = intraday({{2026, 11, 25}}, {9, 30}, {11, 0})
  local ch = CHART.new{style = "line", ma = {}, domain = "session", prevClose = 99.5}
  frame{{ch, s, 0, 0, 800, 300}}
  local g = ch.geo
  eq(g.a, 0, "GIP domain starts at the open")
  eq(g.b, 23400, "GIP domain ends at the close")
  -- the last bar (10:55) sits about 23 % of the way across
  local frac = (g.X(ch.p.xs[ch.p.n]) - g.px0) / (g.px1 - g.px0)
  check(frac > 0.2 and frac < 0.25, "10:55 at " .. frac)
  local labels = {}
  for _, t in ipairs(g.timeTicks) do labels[#labels + 1] = t.label end
  check(T.contains(labels, "12:00"), "hour labels: " .. table.concat(labels, " "))
  check(g.prevY ~= nil, "previous close line drawn")
end

-- Daily bars: Friday and Monday are neighbours (no weekend gap), and Thursday's holiday leaves no hole either.
do
  local rows = {
    {2026, 11, 19, 100, 102, 99, 101, 1e6}, {2026, 11, 20, 101, 103, 100, 102, 1e6},  -- Thu, Fri
    {2026, 11, 23, 102, 104, 101, 103, 1e6}, {2026, 11, 24, 103, 104, 101, 102, 1e6}, -- Mon, Tue
    {2026, 11, 25, 102, 105, 101, 104, 1e6}, {2026, 11, 27, 104, 105, 103, 104.5, 1e6}, -- Wed, Fri (Thu holiday)
  }
  local s = daily(rows)
  local p = CHART.prepare(s)
  eq(p.mode, "index", "daily bars use the bar index")
  local ch = CHART.new{style = "candle", ma = {}, volume = false}
  frame{{ch, s, 0, 0, 600, 300}}
  local X = ch.geo.X
  local d1 = X(p.xs[2]) - X(p.xs[1])
  near(X(p.xs[3]) - X(p.xs[2]), d1, 1e-9, "Fri -> Mon spacing equals Thu -> Fri")
  near(X(p.xs[6]) - X(p.xs[5]), d1, 1e-9, "Wed -> Fri over the holiday equals Thu -> Fri")
end

---------------------------------------------------------------- candle geometry
-- 40 alternating bars, each with a wick above and below its body.
local function zigzag(n, start)
  local rows = {}
  local d0 = U.daysFromCivil(2026, 6, 1)
  local px = start or 100
  local days = d0
  while #rows < n do
    local wd = U.weekdayOfDays(days)
    if wd ~= 0 and wd ~= 6 then
      local y, m, d = U.civilFromDays(days)
      local up = #rows % 2 == 0
      local o, c = px, up and px + 2 or px - 1
      rows[#rows + 1] = {y, m, d, o, math.max(o, c) + 1, math.min(o, c) - 1, c, 1e6 + #rows}
      px = c
    end
    days = days + 1
  end
  return daily(rows), rows
end

do
  local s, rows = zigzag(40)
  local ch = CHART.new{style = "candle", ma = {}, volume = true}
  local calls = frame{{ch, s, 0, 0, 1000, 500}}
  local g = ch.geo
  local rects = callsOf(calls, "hudRects")
  -- calls: volume, then the wicks, then the bodies in their black outline
  eq(#rects, 3, "hudRects calls (volume, wicks, inked bodies)")
  local vol, bars, inked = rects[1], rects[2], rects[3]
  eq(#vol.args[1] // 4, 40, "one volume bar per bar")
  eq(#vol.args[2], 40, "one volume colour per bar")
  eq(g.candles, 40, "40 candles")
  check(g.bodyW >= CHART.INKED_FROM, "wide enough for an outline: " .. g.bodyW)
  eq(#inked.args[1] // 4, 40, "every body is in the outlined call")
  eq(#inked.args[2], 40, "one fill colour per body: up and down bodies are both filled")
  eq(inked.args[3] and inked.args[3].outlineWidth, 1, "bodies have a 1 px outline")
  eq(inked.args[3] and inked.args[3].outline, 0x000000FF, "the outline is black")
  local upC, downC = (CHART.P.up << 8) | 255, (CHART.P.down << 8) | 255
  eq(inked.args[2][1], upC, "an up body is green")
  eq(inked.args[2][2], downC, "a down body is red")
  check((CHART.P.up >> 8) & 255 > (CHART.P.up >> 16) + 60, "up is a green")
  check((CHART.P.down >> 16) > ((CHART.P.down >> 8) & 255) + 60, "down is a red")
  eq(#bars.args[1] // 4, 40, "one wick per candle")
  eq(#bars.args[2], 40, "one colour per wick")
  eq(g.bodyW % 2, 1, "odd body width")
  -- wicks are an odd number of pixels wide and centred on their body
  local half = (g.bodyW - 1) // 2
  local arr = bars.args[1]
  local hb = inked.args[1]
  local aligned = 0
  for i = 1, 40 do
    local k = (i - 1) * 4 + 1
    local ww = arr[k + 2] - arr[k]
    eq(ww % 2, 1, "odd wick width")
    check(ww < g.bodyW, "the wick is thinner than the body")
    local cx = arr[k] + (ww - 1) // 2
    if hb[k] + half == cx and hb[k + 2] - hb[k] == g.bodyW then aligned = aligned + 1 end
    check(arr[k + 1] <= hb[k + 1], "the wick starts at or above the body top")
    check(arr[k + 3] >= hb[k + 3] - 2, "the wick ends at or below the body bottom")
    eq(bars.args[2][i], inked.args[2][i], "a wick has its body's colour")
  end
  eq(aligned, 40, "wicks centred on their bodies")
  -- bodies stay inside the price pane, wicks reach the high and the low
  check(arr[2] >= g.ppy0 and arr[2] <= g.ppy1, "first wick inside the price pane")

  -- OHLC: a vertical bar, an open tick and a close tick per bar, in one call
  CHART.set(ch, "style", "ohlc")
  calls = frame{{ch, s, 0, 0, 1000, 500}}
  rects = callsOf(calls, "hudRects")
  eq(#rects, 2, "OHLC: volume + bars")
  eq(#rects[2].args[1] // 4, 120, "OHLC: three rects per bar")
  -- the open tick is left of the bar, the close tick right of it
  local a = rects[2].args[1]
  check(a[5] < a[1] and a[7] == a[1], "open tick on the left")
  check(a[9] == a[1] + 1, "close tick on the right")

  -- Line: one outlined polyline through every close
  CHART.set(ch, "style", "line")
  calls = frame{{ch, s, 0, 0, 1000, 500}}
  local pl = callsOf(calls, "hudPolyline")
  eq(#pl, 1, "line: one polyline")
  eq(#pl[1].args[1] // 2, 40, "line: a point per bar")
  check(pl[1].args[4] and pl[1].args[4].outline, "line has the cartoon outline")
  check(pl[1].args[3] >= 3, "the line is a thick stroke: " .. tostring(pl[1].args[3]))
  -- Mountain: a gradient fill (two triangles per segment, top and bottom colours) under the line
  CHART.set(ch, "style", "mountain")
  calls = frame{{ch, s, 0, 0, 1000, 500}}
  local tris = callsOf(calls, "hudTris")
  check(#tris >= 1, "mountain: a hudTris call")
  local fill = tris[1].args[1]
  eq(#fill // 3, 6 * 39, "mountain: 6 vertices per segment")
  check(fill[3] ~= fill[9], "mountain: top and bottom colours differ (gradient)")
  eq(#callsOf(calls, "hudPolyline"), 1, "mountain: the line on top")
end

-- Narrow bars: candles too thin for an outline are plain filled rects; nothing errors with hundreds of bars in a
-- small rect.
do
  local s = zigzag(260)
  local ch = CHART.new{style = "candle"}
  local calls = frame{{ch, s, 0, 0, 500, 300}}
  check(ch.geo.bodyW < CHART.INKED_FROM, "thin bodies: " .. ch.geo.bodyW)
  eq(#callsOf(calls, "hudRects"), 2, "no outlined call when bodies are thin")
end

---------------------------------------------------------------- the cache: no rebuild on an unchanged frame
do
  local s = zigzag(252)
  local ch = CHART.new{style = "candle", ma = {50, 200}, volume = true}
  local b0 = CHART.stats.builds
  local p0 = CHART.stats.prepares
  local calls = frame{{ch, s, 0, 0, 900, 500}}
  eq(CHART.stats.builds - b0, 1, "first frame builds")
  eq(CHART.stats.prepares - p0, 1, "first frame prepares")
  local first = batchedCount(calls)
  for _ = 1, 5 do calls = frame{{ch, s, 0, 0, 900, 500}} end
  eq(CHART.stats.builds - b0, 1, "five unchanged frames do not rebuild")
  eq(CHART.stats.prepares - p0, 1, "five unchanged frames do not prepare")
  local n = batchedCount(calls)
  eq(n, first, "same calls every frame")
  check(n <= 8, "batched calls per chart: " .. n)
  check(#calls <= 40, "all draw calls per chart: " .. #calls)
  -- the arrays are the same tables every frame (the core reuses the expanded geometry for unchanged arguments)
  local rects1 = callsOf(calls, "hudRects")[2].args[1]
  calls = frame{{ch, s, 0, 0, 900, 500}}
  check(callsOf(calls, "hudRects")[2].args[1] == rects1, "same array handed over again")
  -- a crosshair does not rebuild
  frame{{ch, s, 0, 0, 900, 500, {cursor = {300, 200}}}}
  frame{{ch, s, 0, 0, 900, 500, {cursor = {310, 220}}}}
  eq(CHART.stats.builds - b0, 1, "moving the crosshair does not rebuild")
  -- a new bar, a new rect, a style change: one rebuild each
  local n0 = #s.t
  s.t[n0 + 1], s.o[n0 + 1], s.h[n0 + 1], s.l[n0 + 1], s.c[n0 + 1], s.v[n0 + 1] =
    s.t[n0] + 86400, s.c[n0], s.c[n0] + 1, s.c[n0] - 1, s.c[n0] + 0.5, 1e6
  frame{{ch, s, 0, 0, 900, 500}}
  frame{{ch, s, 0, 0, 900, 500}}
  eq(CHART.stats.builds - b0, 2, "a new bar rebuilds once")
  eq(CHART.stats.prepares - p0, 2, "a new bar prepares once")
  frame{{ch, s, 0, 0, 800, 500}}
  frame{{ch, s, 0, 0, 800, 500}}
  eq(CHART.stats.builds - b0, 3, "a new rect rebuilds once")
  CHART.set(ch, "style", "line")
  frame{{ch, s, 0, 0, 800, 500}}
  frame{{ch, s, 0, 0, 800, 500}}
  eq(CHART.stats.builds - b0, 4, "a style change rebuilds once")
  eq(CHART.stats.prepares - p0, 2, "a style change does not prepare")
  -- the last price changing in place (a live quote on the last bar) rebuilds
  s.c[#s.c] = s.c[#s.c] + 0.25
  frame{{ch, s, 0, 0, 800, 500}}
  eq(CHART.stats.builds - b0, 5, "a changed last close rebuilds")

  -- four charts in one frame, cached: the Lua cost of a frame (instructions counted by the mock's hook)
  local four = {}
  for k = 1, 4 do
    local sk = zigzag(252, 100 + k)
    local ck = CHART.new{style = ({"candle", "line", "mountain", "ohlc"})[k], ma = {50, 200}}
    four[k] = {ck, sk, (k - 1) % 2 * 960, (k - 1) // 2 * 540, (k - 1) % 2 * 960 + 950, (k - 1) // 2 * 540 + 530}
  end
  -- the first frame builds only CHART.buildsPerFrame of them (the core stops a callback at 500k instructions), the
  -- rest wait a frame; the hook counts every 100 instructions, so this is the frame's real Lua cost within 100
  local bBefore, dBefore = CHART.stats.builds, CHART.stats.deferred
  mock.validateBatch = false
  calls = frame(four)
  local firstCost = mock.instructionCount
  eq(CHART.stats.builds - bBefore, CHART.buildsPerFrame, "the first frame builds " .. CHART.buildsPerFrame .. " charts")
  eq(CHART.stats.deferred - dBefore, 4 - CHART.buildsPerFrame, "the others wait")
  check(firstCost < 250000, "instructions of the busiest frame: " .. firstCost)
  frame(four)
  eq(CHART.stats.builds - bBefore, 4, "the second frame builds the rest")
  print("busiest frame (2 builds of 252 bars): " .. firstCost .. " instructions")
  local b1 = CHART.stats.builds
  calls = frame(four)
  mock.validateBatch = true
  eq(CHART.stats.builds, b1, "four cached charts do not rebuild")
  local per = mock.instructionCount
  check(per < 60000, "instructions for 4 cached charts: " .. per)
  print("4 cached charts: " .. per .. " instructions, " .. batchedCount(calls) .. " batched calls, " .. #calls
    .. " draw calls")
end

---------------------------------------------------------------- the time ticks of a daily year
do
  local s = zigzag(252)
  local ch = CHART.new{style = "candle"}
  frame{{ch, s, 0, 0, 1000, 500}}
  local labels = {}
  for _, t in ipairs(ch.geo.timeTicks) do labels[#labels + 1] = t.label end
  check(T.contains(labels, "2027"), "the year starts are labelled: " .. table.concat(labels, " "))
  check(T.contains(labels, "Sep") or T.contains(labels, "Oct"), "months are labelled: " .. table.concat(labels, " "))
  check(#labels <= math.floor((ch.geo.px1 - ch.geo.px0) / (12 * 6.5)), "labels fit")
  local prices = {}
  for _, t in ipairs(ch.geo.priceTicks) do prices[#prices + 1] = t.label end
  check(#prices >= 2, "price labels: " .. table.concat(prices, " "))
end

---------------------------------------------------------------- crosshair readout
do
  local s, rows = zigzag(30)
  local ch = CHART.new{style = "candle", ma = {}}
  frame{{ch, s, 0, 0, 900, 500}}
  local g = ch.geo
  local i = 17
  local x = g.X(ch.p.xs[i])
  frame{{ch, s, 0, 0, 900, 500, {cursor = {x + 1, (g.ppy0 + g.ppy1) / 2}}}}
  check(ch.readout ~= nil, "a readout under the cursor")
  if ch.readout then
    eq(ch.readout.i, i, "the readout is the bar under the cursor")
    local r = rows[i]
    local f = ch.readout.fields
    eq(f.open, U.fmtPrice(r[4]), "readout open")
    eq(f.high, U.fmtPrice(r[5]), "readout high")
    eq(f.low, U.fmtPrice(r[6]), "readout low")
    eq(f.close, U.fmtPrice(r[7]), "readout close")
    eq(f.change, U.fmtChg(r[7] - rows[i - 1][7]), "readout change from the previous close")
    eq(f.date, U.nyFormat(s.t[i], "%a %d %b %Y"), "readout date")
    eq(ch.readout.lines[2], "O " .. f.open .. "  H " .. f.high, "readout line 2")
  end
  -- outside the plot: no crosshair
  frame{{ch, s, 0, 0, 900, 500, {cursor = {g.px1 + 5, 10}}}}
  eq(ch.readout, nil, "no readout on the axis")
end

---------------------------------------------------------------- event flags
do
  local s = zigzag(30)
  local ch = CHART.new{style = "line", ma = {}, events = {{t = s.t[10] + 3600, label = "8-K"}, {t = 1, label = "old"}}}
  frame{{ch, s, 0, 0, 900, 500}}
  eq(#ch.geo.flags, 1, "one flag inside the data")
  near(ch.geo.flags[1].x, math.floor(ch.geo.X(10)) + 0.5, 1e-9, "the flag sits on its day")
end

---------------------------------------------------------------- zoom and pan
do
  local s = zigzag(252)
  local ch = CHART.new{style = "candle"}
  frame{{ch, s, 0, 0, 1000, 500, {region = "t.chart"}}}
  local g = ch.geo
  local regions = mock.regions()
  check(#regions == 1 and regions[1].id == "t.chart", "the plot claims its input region")
  local mid = (g.px0 + g.px1) / 2
  check(CHART.onWheel(ch, {delta = 3, x = mid, y = 100}), "wheel in the plot zooms")
  frame{{ch, s, 0, 0, 1000, 500}}
  local vis = ch.geo.i1 - ch.geo.i0 + 1
  check(vis < 252 and vis > 100, "three notches in shows fewer bars: " .. vis)
  -- the bar under the cursor stays under it
  local before = math.floor((mid - g.px0) / g.kx + g.a + 0.5)
  local after = math.floor((mid - ch.geo.px0) / ch.geo.kx + ch.geo.a + 0.5)
  check(math.abs(before - after) <= 1, "zoom keeps the bar under the cursor: " .. before .. " " .. after)
  for _ = 1, 40 do CHART.onWheel(ch, {delta = 1, x = mid, y = 100}); frame{{ch, s, 0, 0, 1000, 500}} end
  local minVis = ch.geo.i1 - ch.geo.i0 + 1
  check(minVis >= 10 and minVis <= 11, "zoom stops at 10 bars (11 with a partial bar): " .. minVis)
  -- drag: press in the plot, move the cursor, release
  local a0 = ch.geo.a
  check(CHART.onMouse(ch, {button = "left", down = true, x = mid, y = 100}), "press starts a drag")
  frame{{ch, s, 0, 0, 1000, 500, {cursor = {mid, 100}}}}
  frame{{ch, s, 0, 0, 1000, 500, {cursor = {mid + 3 * ch.geo.kx, 100}}}}
  near(ch.geo.a, a0 - 3, 1e-6, "dragging right by 3 bars shows 3 older bars")
  CHART.onMouse(ch, {button = "left", down = false, x = mid + 3 * ch.geo.kx, y = 100})
  eq(ch.drag, nil, "release ends the drag")
  -- pan past the end clamps
  CHART.pan(ch, -1e6)
  frame{{ch, s, 0, 0, 1000, 500}}
  eq(ch.geo.i1, 252, "pan clamps at the newest bar")
  -- zooming all the way out returns to the automatic view; a double click resets too
  CHART.onWheel(ch, {delta = 3, x = mid, y = 100})
  frame{{ch, s, 0, 0, 1000, 500}}
  CHART.onMouse(ch, {button = "left", down = true, double = true, x = mid, y = 100})
  eq(ch.view, nil, "double click resets the view")
  CHART.onWheel(ch, {delta = 2, x = mid, y = 100})
  frame{{ch, s, 0, 0, 1000, 500}}
  CHART.onWheel(ch, {delta = -30, x = mid, y = 100})
  eq(ch.view, nil, "zooming out past the data is the automatic view again")
  -- a wheel outside the plot does nothing
  check(not CHART.onWheel(ch, {delta = 1, x = 999, y = 100}), "wheel on the axis is ignored")
end

---------------------------------------------------------------- indicators
do
  local c = {1, 2, 3, 4, 5, 6}
  local m = CHART.sma(c, 3)
  eq(m[2], nil, "no SMA before n")
  eq(m[3], 2, "SMA 3 at 3")
  eq(m[6], 5, "SMA 3 at 6")
  local bb = CHART.bollinger({2, 2, 2, 2}, 4, 2)
  eq(bb.up[4], 2, "flat Bollinger upper")
  local bb2 = CHART.bollinger({1, 3, 1, 3}, 4, 2)
  eq(bb2.up[4], 4, "Bollinger upper = mid + 2 sd")
  eq(bb2.lo[4], 0, "Bollinger lower = mid - 2 sd")
  -- all overlays on: band fill, band edges and three averages still draw without errors
  local s = zigzag(252)
  local ch = CHART.new{style = "candle", ma = {20, 50, 200}, bb = true}
  local calls = frame{{ch, s, 0, 0, 1000, 500}}
  eq(#callsOf(calls, "hudPolyline"), 3, "three moving averages")
  check(#callsOf(calls, "hudTris") >= 2, "band fill and price tag")
end

---------------------------------------------------------------- data edge cases
do
  -- bars without a close are skipped; missing o/h/l fall back to the close
  local s = {interval = "1d", t = {1, 86401, 172801, 259201}, c = {10, wum.json.null, 0 / 0, 12},
    o = {}, h = {}, l = {}, v = {}}
  local p = CHART.prepare(s)
  eq(p.n, 2, "null and NaN closes dropped")
  eq(p.o[2], 12, "open falls back to the close")
  eq(p.hasVol, false, "no volume")
  -- one bar and no bars
  local ch = CHART.new{style = "line"}
  frame{{ch, {interval = "1d", t = {1}, c = {5}}, 0, 0, 600, 300}}
  check(ch.geo and not ch.geo.empty, "a single bar draws")
  frame{{ch, {interval = "1d", t = {}, c = {}}, 0, 0, 600, 300}}
  check(ch.geo and ch.geo.empty, "no bars: an empty chart, no error")
  -- a rect too small
  local ch2 = CHART.new{}
  frame{{ch2, zigzag(10), 0, 0, 40, 30}}
  check(ch2.geo.empty, "a tiny rect draws nothing")
  -- 24-hour markets use plain time
  local cr = {interval = "1h", session = "24x7", t = {}, c = {}}
  for i = 1, 48 do cr.t[i] = 1795000000 + i * 3600; cr.c[i] = 60000 + i end
  local pc = CHART.prepare(cr)
  eq(pc.mode, "time", "crypto uses plain time")
  local cc = CHART.new{style = "line"}
  frame{{cc, cr, 0, 0, 800, 300}}
  check(#cc.geo.timeTicks >= 2, "crypto time ticks")
  -- the synthetic Yahoo fixture through the mock's net, as the model will hand it over
  mock.net.loadFixtures("tools/tests/fixtures/net")
  local got
  wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA"}, function(res) got = res end)
  mock.net.flush()
  local q = got and got.data and got.data.chart.result[1]
  check(q ~= nil, "fixture loaded")
  if q then
    local quote = q.indicators.quote[1]
    local ys = {interval = "1m", t = q.timestamp, o = quote.open, h = quote.high, l = quote.low, c = quote.close,
      v = quote.volume}
    local py = CHART.prepare(ys)
    eq(py.n, 2, "the null bar of the fixture is dropped")
  end
end

---------------------------------------------------------------- fallback without the batched calls
do
  local wum2, mock2, ns2 = T.boot{noBatch = true}
  local C2 = ns2.CHART
  check(wum2.draw.hudPolyline == nil, "the mock has no batched calls")
  local s = zigzag(60)
  local list = {}
  for k, st in ipairs{"candle", "ohlc", "line", "mountain"} do
    list[k] = C2.new{style = st, ma = {20}, bb = true}
  end
  wum2.draw.on("hud", function()
    for k, ch in ipairs(list) do C2.draw(ch, s, 0, (k - 1) * 250, 900, k * 250 - 10, {cursor = {300, (k - 1) * 250 + 60}}) end
  end)
  local ok, err = pcall(mock2.frames, 3)
  check(ok, "fallback draws without errors: " .. tostring(err))
  local calls = mock2.drawCalls()
  check(batchedCount(calls) == 0, "no batched calls recorded")
  check(#callsOf(calls, "hudLine") > 100 and #callsOf(calls, "hudRect") > 100, "lines and rects drawn instead")
  check(#mock2.logsOf("error") == 0, "no errors logged")
end

---------------------------------------------------------------- the debug sheet
do
  local wum3, mock3, ns3, env3 = T.boot{config = {debug = false, showChip = false}}
  local ok, why = env3.CHOAM.debugChart({charts = {{style = "candle"}}})
  eq(ok, nil, "debugChart needs Debug hooks")
  check(type(why) == "string", "with a reason")
  mock3.configValues.debug = true
  mock3.frames(40, 1 / 60)
  check(env3.CHOAM.debugChart({charts = {{style = "candle", range = "1Y"}, {style = "line", range = "1D"},
    {style = "mountain"}, {style = "ohlc"}}, cursor = {500, 300}}), "debugChart starts")
  mock3.frames(3)
  local rep = env3.CHOAM.debugChart()
  eq(rep.frames, 3, "three frames drawn")
  eq(#rep.charts, 4, "four charts")
  eq(rep.charts[1].n, 252, "a year of demo bars")
  eq(rep.charts[2].mode, "session", "the 1D demo is on the session axis")
  check(rep.charts[1].readout ~= nil, "crosshair readout on chart 1")
  if rep.charts[1].readout then
    local row = rep.charts[1].row
    check(rep.charts[1].readout[3]:find(U.fmtPrice(tonumber(row.c)), 1, true) ~= nil, "readout close equals the row")
  end
  check(#mock3.logsOf("error") == 0, "no errors logged")
  check(env3.CHOAM.debugChart(false), "debugChart off")
  mock3.frame()
  eq(#mock3.drawCalls(), 0, "nothing drawn when off")
end

T.finish("test_chart")
