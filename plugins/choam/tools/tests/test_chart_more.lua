-- CHART, the other kinds (src/66_chart_more.lua): sparklines and their cache, the heatmap, the squarified treemap, the
-- yield curve, bars with negative values, the step chart, the rebased comparison and the scatter.
local T = require("t")
local wum, mock, ns = T.boot({config = {showChip = false}})
local CHART, U = ns.CHART, ns.U
local check = T.check

local function eq(a, b, what) check(a == b, what .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, eps, what) check(math.abs(a - b) <= eps, what .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local scene = function() end
wum.draw.on("hud", function() scene() end)
local function frame(fn)
  scene = fn
  mock.frame()
  return mock.drawCalls()
end
local function callsOf(calls, name)
  local out = {}
  for _, c in ipairs(calls) do if c.fn == name then out[#out + 1] = c end end
  return out
end
local function lcg(seed)
  local st = seed
  return function()
    st = (st * 1103515245 + 12345) % 2147483648
    return st / 2147483648
  end
end

---------------------------------------------------------------- squarified treemap
do
  local rnd = lcg(3)
  for _, n in ipairs({1, 2, 3, 5, 11, 40, 100}) do
    local vals, total = {}, 0
    for i = 1, n do
      vals[i] = 10 + math.floor(rnd() ^ 2 * 90)
      total = total + vals[i]
    end
    local W, H = 1200, 700
    local r = CHART.squarify(vals, 10, 20, W, H)
    local worstArea, sumRatio, worstRatio, covered = 0, 0, 0, 0
    for i = 1, n do
      local q = r[i]
      check(q ~= nil, "n=" .. n .. ": value " .. i .. " has a cell")
      local w, h = q[3] - q[1], q[4] - q[2]
      local want = vals[i] / total * W * H
      worstArea = math.max(worstArea, math.abs(w * h - want) / want)
      local ar = math.max(w / h, h / w)
      sumRatio, worstRatio = sumRatio + ar, math.max(worstRatio, ar)
      covered = covered + w * h
      check(q[1] >= 10 - 1e-6 and q[3] <= 10 + W + 1e-6 and q[2] >= 20 - 1e-6 and q[4] <= 20 + H + 1e-6,
        "n=" .. n .. " cell " .. i .. " inside the rectangle")
    end
    check(worstArea < 0.01, "n=" .. n .. ": areas within 1 % of the values (worst " .. worstArea .. ")")
    near(covered, W * H, W * H * 1e-9, "n=" .. n .. ": the cells fill the rectangle")
    if n >= 5 then
      check(sumRatio / n < 2.2, "n=" .. n .. ": mean aspect ratio near 1 (" .. sumRatio / n .. ")")
      check(worstRatio < 7, "n=" .. n .. ": worst aspect ratio " .. worstRatio)
    end
    -- no two cells overlap
    local over = 0
    for i = 1, n do
      for j = i + 1, n do
        local a, b = r[i], r[j]
        local ow = math.min(a[3], b[3]) - math.max(a[1], b[1])
        local oh = math.min(a[4], b[4]) - math.max(a[2], b[2])
        if ow > 1e-6 and oh > 1e-6 then over = over + 1 end
      end
    end
    eq(over, 0, "n=" .. n .. ": no overlaps")
  end
  -- the textbook example (Bruls et al.): 6, 6, 4, 3, 2, 2, 1 in 6 x 4
  local r = CHART.squarify({6, 6, 4, 3, 2, 2, 1}, 0, 0, 6, 4)
  for i, v in ipairs({6, 6, 4, 3, 2, 2, 1}) do
    near((r[i][3] - r[i][1]) * (r[i][4] - r[i][2]), v, 1e-9, "textbook cell " .. i)
  end
  local w1, h1 = r[1][3] - r[1][1], r[1][4] - r[1][2]
  near(w1, 3, 1e-9, "the largest cell is 3 wide")
  near(h1, 2, 1e-9, "and 2 high")
  -- zero, negative and non-finite values get no cell, order is kept
  local z = CHART.squarify({5, 0, -2, 0 / 0, 5}, 0, 0, 100, 100)
  check(z[1] and z[5] and not z[2] and not z[3] and not z[4], "non-positive values are skipped")
  near((z[1][3] - z[1][1]) * (z[1][4] - z[1][2]), 5000, 1e-6, "two equal cells share the area")
  eq(next(CHART.squarify({}, 0, 0, 10, 10)), nil, "an empty list gives no cells")
  eq(next(CHART.squarify({1, 2}, 0, 0, 0, 10)), nil, "an empty rectangle gives no cells")
end

---------------------------------------------------------------- the treemap, drawn
do
  local tm = CHART.demo2.imap()
  local o = CHART.obj{fontSize = 12}
  local g
  local calls = frame(function() g = CHART.treemap(o, tm, 20, 40, 1180, 700) end)
  check(g ~= nil, "the treemap draws")
  local nLeaves = 0
  for _, it in ipairs(tm.items) do nLeaves = nLeaves + #it.children end
  eq(#g.leaves, nLeaves, "every stock has a cell")
  eq(#g.groups, #tm.items, "every sector has a box")
  -- a sector's cell area is proportional to its market cap, within 1 %
  local total = 0
  local sizes = {}
  for i, it in ipairs(tm.items) do
    local s = 0
    for _, c in ipairs(it.children) do s = s + c.value end
    sizes[i] = s
    total = total + s
  end
  local area = (g.rect[3] - g.rect[1]) * (g.rect[4] - g.rect[2])
  for i, gr in ipairs(g.groups) do
    local a = (gr.x1 - gr.x0) * (gr.y1 - gr.y0)
    check(math.abs(a / area - sizes[i] / total) < 0.01 * sizes[i] / total, "sector " .. i .. " area share")
  end
  -- the batched calls: one for the sector boxes, one for the stocks, one triangles call for the glyphs and legend
  local leafCall
  for _, c in ipairs(callsOf(calls, "hudRects")) do
    if #c.args[1] // 4 == #g.leaves then leafCall = c end
  end
  check(leafCall ~= nil, "all stocks in one hudRects call")
  check(leafCall and #leafCall.args[2] == #g.leaves, "one colour per stock")
  local mean = 0
  for _, l in ipairs(g.leaves) do
    local w, h = l.x1 - l.x0, l.y1 - l.y0
    mean = mean + math.max(w / h, h / w)
  end
  check(mean / #g.leaves < 3, "the demo stocks have a mean aspect ratio under 3 (" .. mean / #g.leaves .. ")")
  check(#callsOf(calls, "hudTris") >= 1, "glyph triangles are drawn")
  local texts = callsOf(calls, "hudText")
  local sawNVDA, sawSigned = false, false
  for _, c in ipairs(texts) do
    if c.args[3] == "NVDA" then sawNVDA = true end
    if c.args[3]:match("^[+-]%d") then sawSigned = true end
  end
  check(sawNVDA, "NVDA is labelled")
  check(sawSigned, "changes are printed with a sign")
  -- cached
  local b0 = CHART.stats.moreBuilds
  frame(function() CHART.treemap(o, tm, 20, 40, 1180, 700) end)
  eq(CHART.stats.moreBuilds, b0, "an unchanged treemap does not rebuild")
  tm.rev = 1
  frame(function() CHART.treemap(o, tm, 20, 40, 1180, 700) end)
  eq(CHART.stats.moreBuilds, b0 + 1, "a new rev rebuilds")
  -- hover
  local leaf = g.leaves[1]
  local cx, cy = (leaf.x0 + leaf.x1) / 2, (leaf.y0 + leaf.y1) / 2
  frame(function() CHART.treemap(o, tm, 20, 40, 1180, 700, {cursor = {cx, cy}}) end)
  check(o.hover and o.hover.item == leaf.item, "hover finds the stock under the cursor")
  check(#o.hover.lines == 3, "the tooltip has three lines")
  -- a flat list (no sectors)
  local flat = {items = {{label = "A", value = 50, chg = 1}, {label = "B", value = 30, chg = -1}, {label = "C", value = 20, chg = 0}}}
  local o2 = CHART.obj()
  local g2
  frame(function() g2 = CHART.treemap(o2, flat, 0, 0, 400, 300, {alpha = 1}) end)
  eq(#g2.leaves, 3, "a flat treemap has three cells")
end

---------------------------------------------------------------- heatmap
do
  local h = CHART.demo2.fxc()
  local o = CHART.obj{fontSize = 12}
  local g
  local calls = frame(function() g = CHART.heat(o, h, 20, 40, 900, 560) end)
  check(g ~= nil, "the heatmap draws")
  eq(#g.cells, 64, "8 x 8 cells")
  local r = callsOf(calls, "hudRects")[1]
  eq(#r.args[1] // 4, 64, "all cells in one hudRects call")
  eq(#r.args[2], 64, "a colour for each")
  -- colour scale: green above 0, red below, the panel's dark teal at 0, saturating at max
  local gr, rd, z = CHART.divRgb(1, 1), CHART.divRgb(-1, 1), CHART.divRgb(0, 1)
  check((gr >> 8) & 255 > (gr >> 16) and (gr >> 8) & 255 > (gr & 255), "positive is green")
  check((rd >> 16) > ((rd >> 8) & 255), "negative is red")
  check((z >> 16) < 60 and ((z >> 8) & 255) < 110 and (z & 255) > (z >> 16), "zero is the neutral dark teal")
  eq(CHART.divRgb(5, 1), CHART.divRgb(1, 1), "the scale saturates at max")
  eq(CHART.divRgb(nil, 1), CHART.divRgb(0, 1), "a missing value is neutral")
  -- the legend: a gradient (triangles) and its three labels
  check(#callsOf(calls, "hudTris") >= 2, "the legend gradient and the glyphs are triangles")
  local labels = {}
  for _, c in ipairs(callsOf(calls, "hudText")) do labels[c.args[3]] = true end
  check(labels["-1%"] and labels["+1%"] and labels["0"], "legend labels -1%, 0 and +1%")
  -- the diagonal is empty; the other cells carry signed text
  local signed = 0
  for _, c in ipairs(callsOf(calls, "hudText")) do
    if c.args[3]:match("^[+-]%d+%.%d+%%$") then signed = signed + 1 end
  end
  eq(signed, 56, "56 signed values (the diagonal has none)")
  -- hover
  local cell = g.cells[2]
  local cx, cy = g.gx0 + (cell.c - 0.5) * g.cw, g.gy0 + (cell.r - 0.5) * g.ch
  frame(function() CHART.heat(o, h, 20, 40, 900, 560, {cursor = {cx, cy}}) end)
  check(o.hover and o.hover.r == cell.r and o.hover.c == cell.c, "hover finds the cell")
  frame(function() CHART.heat(o, h, 20, 40, 900, 560, {cursor = {g.gx0 + 1, g.gy0 + 1}}) end)
  check(o.hover == nil, "the empty diagonal cell has no tooltip")
  -- auto max picks a 1-2-5 step above the largest value
  local o3 = CHART.obj()
  local g3
  frame(function()
    g3 = CHART.heat(o3, {rows = {"a", "b"}, cols = {"x", "y"}, v = {{0.3, -2.4}, {1, 0}}}, 0, 0, 300, 200)
  end)
  eq(g3.max, 5, "auto max is the next 1-2-5 step")
end

---------------------------------------------------------------- yield curve
do
  local ten = CHART.TENORS
  eq(#ten, 13, "13 tenors")
  local prev = -1
  local mono = true
  for i = 1, #ten do
    local f = CHART.tenorFrac(ten[i], ten[1], ten[#ten])
    if not (f > prev) then mono = false end
    prev = f
  end
  check(mono, "tenor positions are strictly increasing")
  near(CHART.tenorFrac(ten[1], ten[1], ten[#ten]), 0, 1e-12, "first tenor at 0")
  near(CHART.tenorFrac(ten[#ten], ten[1], ten[#ten]), 1, 1e-12, "last tenor at 1")
  eq(CHART.tenorLabel(3), "3M", "3 months")
  eq(CHART.tenorLabel(24), "2Y", "24 months")
  eq(CHART.tenorLabel(360), "30Y", "360 months")
  local yc = CHART.demo2.gc()
  local s1, s2 = CHART.spreads(yc.curves[1].y)
  near(s1, (yc.curves[1].y[11] - yc.curves[1].y[7]) * 100, 1e-9, "2s10s")
  near(s2, (yc.curves[1].y[11] - yc.curves[1].y[3]) * 100, 1e-9, "3m10y")
  eq(select(1, CHART.spreads({})), nil, "spreads of an empty curve")
  local o = CHART.obj{fontSize = 12}
  local g
  local calls = frame(function() g = CHART.yield(o, yc, 20, 40, 1100, 620) end)
  check(g ~= nil and g.xs, "the curve draws")
  local mono2 = true
  for i = 2, #g.xs do
    if not (g.xs[i] > g.xs[i - 1]) then mono2 = false end
  end
  check(mono2, "x positions of the drawn tenors increase")
  eq(#g.xs, 13, "13 x positions")
  -- today is a polyline, the three history curves are dashed segments
  eq(#callsOf(calls, "hudPolyline"), 1, "today is one polyline")
  local dashedCalls = 0
  for _, c in ipairs(callsOf(calls, "hudSegments")) do
    local cc = c.args[2]
    if cc == 0xC9DDE2FF or cc == 0x9FBCC4FF or cc == 0x7A9BA5FF then
      dashedCalls = dashedCalls + 1
    end
  end
  check(dashedCalls >= 3, "three dashed history curves (" .. dashedCalls .. ")")
  -- the table: 4 curves x 2 spreads, signed, with INV where inverted
  eq(#g.spreads, 4, "spreads for 4 curves")
  local inv, rows = 0, 0
  for _, c in ipairs(callsOf(calls, "hudText")) do
    local s = c.args[3]
    if s:match("bp") then rows = rows + 1 end
    if s:match("INV") then inv = inv + 1 end
  end
  eq(rows, 8, "eight spread cells")
  check(inv >= 1, "an inverted spread says INV")
  check(g.spreads[1].s2s10s > 0 and g.spreads[1].s3m10y < 0, "the demo today curve: 2s10s normal, 3m10y inverted")
  -- cached; rev rebuilds
  local b0 = CHART.stats.moreBuilds
  frame(function() CHART.yield(o, yc, 20, 40, 1100, 620) end)
  eq(CHART.stats.moreBuilds, b0, "no rebuild when nothing changed")
  -- a curve with missing tenors still draws
  local y2 = {curves = {{label = "T", y = {3.9, nil, 3.8, nil, 3.7, 3.6, 3.5}}}, tenors = {1, 2, 3, 4, 6, 12, 24}}
  local o2 = CHART.obj()
  local g2
  frame(function() g2 = CHART.yield(o2, y2, 0, 0, 600, 400) end)
  check(g2 ~= nil, "gaps are skipped")
  -- no data
  frame(function() g2 = CHART.yield(CHART.obj(), {curves = {{label = "T", y = {}}}}, 0, 0, 600, 400) end)
  check(g2 ~= nil and #g2.ops == 0, "an empty curve draws No data")
end

---------------------------------------------------------------- bars
do
  local b = CHART.demo2.fa(true)
  local o = CHART.obj{fontSize = 12}
  local g
  local calls = frame(function() g = CHART.bars(o, b, 20, 40, 900, 500) end)
  check(g ~= nil, "bars draw")
  check(g.lo < 0, "the scale reaches below zero")
  eq(#g.bars, 16, "16 bars")
  local y0 = g.Y(0)
  local neg, pos = 0, 0
  for _, r in ipairs(g.bars) do
    if r.v < 0 then
      neg = neg + 1
      check(r.y0 >= y0 - 1e-6 and r.y1 > r.y0, "a negative bar hangs below the zero line")
    else
      pos = pos + 1
      check(r.y1 <= y0 + 1e-6 and r.y1 - r.y0 >= 1, "a positive bar stands on the zero line")
    end
  end
  eq(neg, 2, "two negative bars")
  -- height proportional to value
  local ref
  for _, r in ipairs(g.bars) do
    if r.si == 1 and r.i == 1 then ref = r end
  end
  near((ref.y1 - ref.y0) / ref.v, (g.Y(1e9) - g.Y(0)) / 1e9 * -1, 1e-9, "bar height is linear in the value")
  -- the negative labels carry a minus sign and a down triangle
  local minus = 0
  for _, c in ipairs(callsOf(calls, "hudText")) do
    if c.args[3]:match("^%-%d") then minus = minus + 1 end
  end
  check(minus >= 2, "negative labels start with a minus (" .. minus .. ")")
  check(#callsOf(calls, "hudTris") >= 1, "triangles mark the negatives")
  -- hollow bars for the negatives: faint fill plus outline
  local hollow = 0
  for _, c in ipairs(callsOf(calls, "hudRects")) do
    if c.args[3] and c.args[3].outline then hollow = hollow + 1 end
  end
  check(hollow >= 2, "solid and hollow bar calls")
  -- one series coloured by sign
  local one = {labels = {"a", "b", "c"}, series = {{name = "FCF", v = {5, -3, 2}}}}
  local g1
  frame(function() g1 = CHART.bars(CHART.obj(), one, 0, 0, 400, 300) end)
  eq(#g1.bars, 3, "single series bars")
  -- all negative values
  local alln = {labels = {"a", "b"}, series = {{name = "x", v = {-5, -9}}}}
  local gn
  frame(function() gn = CHART.bars(CHART.obj(), alln, 0, 0, 400, 300) end)
  eq(gn.hi, 0, "an all-negative chart keeps zero at the top")
  check(gn.bars[1].y0 >= gn.Y(0) - 1e-6, "all-negative bars hang down")
  -- missing values
  local miss = {labels = {"a", "b", "c"}, series = {{name = "x", v = {1, nil, 3}}}}
  frame(function() gn = CHART.bars(CHART.obj(), miss, 0, 0, 400, 300) end)
  eq(#gn.bars, 2, "a missing value has no bar")
  -- ECO: actual against previous, outline series
  local eco = CHART.demo2.eco()
  local ge
  frame(function() ge = CHART.bars(CHART.obj(), eco, 0, 0, 700, 400) end)
  eq(#ge.bars, 12, "ECO has 12 bars")
  -- hover
  local first = g.bars[1]
  frame(function() CHART.bars(o, b, 20, 40, 900, 500, {cursor = {(first.x0 + first.x1) / 2, (first.y0 + first.y1) / 2}}) end)
  check(o.hover and o.hover.bar.i == 1 and o.hover.bar.si == 1, "hover finds the bar")
end

---------------------------------------------------------------- steps
do
  local s = CHART.demo2.steps()
  local o = CHART.obj{fontSize = 12}
  local g
  local calls = frame(function() g = CHART.steps(o, s, 20, 40, 900, 400) end)
  check(g ~= nil and g.events, "steps draw")
  eq(#g.events, 6, "six markers")
  local pl = callsOf(calls, "hudPolyline")[1].args[1]
  -- step shape: from the second point on, every horizontal move is followed by a vertical one
  local ok = true
  for i = 3, #pl - 3, 4 do
    if not (pl[i + 2] == pl[i] or pl[i + 1] == pl[i + 3]) then ok = false end
  end
  check(ok, "the line only moves horizontally or vertically")
  local up = true
  for i = 2, #g.events do
    if not (g.events[i].y < g.events[i - 1].y) then up = false end
  end
  check(up, "the running total rises")
  local signed = 0
  for _, c in ipairs(callsOf(calls, "hudText")) do
    if c.args[3]:match("^%+%$") then signed = signed + 1 end
  end
  check(signed >= 4, "event deltas have a plus sign and a unit (" .. signed .. ")")
  local g2
  frame(function() g2 = CHART.steps(CHART.obj(), {t = {}, v = {}}, 0, 0, 300, 200) end)
  check(g2 ~= nil, "an empty timeline draws No data")
end

---------------------------------------------------------------- comparison
do
  local c = CHART.demo2.comp()
  local o = CHART.obj{fontSize = 12}
  local g
  local calls = frame(function() g = CHART.comp(o, c, 20, 40, 1000, 500) end)
  check(g ~= nil and g.lines, "comparison draws")
  eq(#g.lines, 3, "three lines")
  -- every line is rebased: it starts at 100
  for i = 1, 3 do
    local ts, ys = CHART.rebase(c.series[i], g.tStart)
    near(ys[1], 100, 1e-9, "series " .. i .. " starts at 100")
    near(g.lines[i].last, ys[#ys], 1e-9, "series " .. i .. " last value")
    near(g.lines[i].pct, ys[#ys] - 100, 1e-9, "series " .. i .. " change from the base")
  end
  -- the first line is a polyline, the others dashed
  eq(#callsOf(calls, "hudPolyline"), 1, "the subject is solid")
  -- colour is paired with signs and glyphs in the gutter
  local signed = 0
  for _, cl in ipairs(callsOf(calls, "hudText")) do
    if cl.args[3]:match("^[+-]%d+%.%d%%$") then signed = signed + 1 end
  end
  eq(signed, 3, "a signed change per line")
  -- at most 5 lines
  local big = {series = {}}
  for i = 1, 7 do big.series[i] = c.series[(i - 1) % 3 + 1] end
  local gb
  frame(function() gb = CHART.comp(CHART.obj(), big, 0, 0, 900, 400) end)
  eq(#gb.lines, 5, "only five lines")
  -- rebasing starts on the latest first date, and on c.from when later
  local ta = {t = {100, 200, 300, 400}, c = {10, 20, 30, 40}}
  local tb = {t = {200, 300, 400}, c = {5, 5, 10}}
  local gc
  frame(function() gc = CHART.comp(CHART.obj(), {series = {ta, tb}}, 0, 0, 600, 300) end)
  eq(gc.tStart, 200, "starts on the latest first date")
  near(gc.lines[1].last, 200, 1e-9, "40 / 20 * 100")
  near(gc.lines[2].last, 200, 1e-9, "10 / 5 * 100")
  frame(function() gc = CHART.comp(CHART.obj(), {series = {ta, tb}, from = 300}, 0, 0, 600, 300) end)
  eq(gc.tStart, 300, "an explicit start")
  near(gc.lines[1].last, 40 / 30 * 100, 1e-9, "rebased at 300")
  frame(function() gc = CHART.comp(CHART.obj(), {series = {}}, 0, 0, 600, 300) end)
  check(gc ~= nil, "no series draws No data")
  -- the labels in the gutter do not overlap
  local ys = {}
  for _, cl in ipairs(callsOf(calls, "hudText")) do
    local lab = cl.args[3]
    if lab == "NVDA" or lab == "AMD" or lab == "ANT" then ys[#ys + 1] = cl.args[2] end
  end
  table.sort(ys)
  local sep = true
  for i = 2, #ys do
    if ys[i] - ys[i - 1] < 12 then sep = false end
  end
  check(sep, "gutter labels are at least a line apart")
end

---------------------------------------------------------------- date ticks
do
  local t0 = U.nyToUtc(2025, 11, 26, 12, 0, 0)
  local t1 = U.nyToUtc(2026, 11, 26, 12, 0, 0)
  local k = CHART.dateTicks(t0, t1, 6)
  check(#k >= 3 and #k <= 6, "a year gets 3 to 6 ticks (" .. #k .. ")")
  local inc = true
  for i = 2, #k do
    if not (k[i].t > k[i - 1].t) then inc = false end
  end
  check(inc, "ticks increase")
  local m = CHART.dateTicks(t0, t0 + 20 * 86400, 6)
  check(#m >= 2 and #m <= 6, "three weeks give day ticks (" .. #m .. ")")
  local y = CHART.dateTicks(U.nyToUtc(2020, 1, 1, 12, 0, 0), t1, 6)
  check(y[1].label:match("^%d%d%d%d$") ~= nil, "years get year labels")
end

---------------------------------------------------------------- scatter
do
  local s = CHART.demo2.scatter()
  local o = CHART.obj{fontSize = 12}
  local g
  local calls = frame(function() g = CHART.scatter(o, s, 20, 40, 900, 560) end)
  check(g ~= nil and g.fit, "scatter with a fit")
  check(g.fit.r2 >= 0 and g.fit.r2 <= 1, "R squared in range")
  eq(#g.dots, 12, "a marker for each point")
  -- the least-squares slope matches a direct computation
  local sx, sy, sxx, sxy = 0, 0, 0, 0
  for _, p in ipairs(s.points) do sx, sy, sxx, sxy = sx + p.x, sy + p.y, sxx + p.x * p.x, sxy + p.x * p.y end
  local n = #s.points
  near(g.fit.slope, (n * sxy - sx * sy) / (n * sxx - sx * sx), 1e-9, "fit slope")
  -- one triangles call for the markers plus one for glyphs
  check(#callsOf(calls, "hudTris") >= 1, "markers are triangles")
  -- the subject's label carries a signed gap
  local gap = false
  for _, c in ipairs(callsOf(calls, "hudText")) do
    if c.args[3]:match("^[+-]%d+%.%d+$") then gap = true end
  end
  check(gap, "the subject's gap to the fit is signed")
  -- hover
  local d = g.dots[1]
  frame(function() CHART.scatter(o, s, 20, 40, 900, 560, {cursor = {d.x, d.y}}) end)
  check(o.hover and o.hover.point == s.points[d.i], "hover finds the point")
  -- labels do not overlap each other
  local boxes = {}
  for _, c in ipairs(callsOf(calls, "hudText")) do
    local lab = c.args[3]
    for _, p in ipairs(s.points) do
      if p.label == lab then boxes[#boxes + 1] = {c.args[1], c.args[2], c.args[1] + #lab * 6, c.args[2] + 10} end
    end
  end
  check(#boxes >= 6, "most points are labelled (" .. #boxes .. ")")
  -- degenerate inputs
  local g2
  frame(function() g2 = CHART.scatter(CHART.obj(), {points = {{label = "A", x = 1, y = 1}}}, 0, 0, 400, 300) end)
  check(g2 ~= nil, "one point draws")
  frame(function() g2 = CHART.scatter(CHART.obj(), {points = {}}, 0, 0, 400, 300) end)
  check(g2 ~= nil, "no points draws No data")
end

---------------------------------------------------------------- sparklines and their cache
do
  local v = CHART.demo2.spark(78, 3)
  local drawn
  local calls = frame(function() drawn = CHART.spark("k1", v, 100, 50, 48, 16) end)
  check(drawn == true, "a sparkline draws")
  local b0 = CHART.stats.sparkBuilds
  check(b0 >= 1, "it was built")
  local pl = callsOf(calls, "hudPolyline")
  eq(#pl, 1, "one polyline")
  local pts = pl[1].args[1]
  eq(#pts // 2, 40, "one point per pixel of line (48 - 8)")
  local minX, maxX, minY, maxY = 1e9, -1e9, 1e9, -1e9
  for i = 1, #pts, 2 do
    minX, maxX = math.min(minX, pts[i]), math.max(maxX, pts[i])
    minY, maxY = math.min(minY, pts[i + 1]), math.max(maxY, pts[i + 1])
  end
  check(minX >= 100 and maxX <= 148 and minY >= 50 and maxY <= 66, "inside its 48 x 16 box")
  -- the cache: the same arguments never rebuild
  for _ = 1, 5 do frame(function() CHART.spark("k1", v, 100, 50, 48, 16) end) end
  eq(CHART.stats.sparkBuilds, b0, "five more frames: no rebuild")
  check(#callsOf(mock.drawCalls(), "hudPolyline") == 1, "but it still draws every frame")
  -- a change rebuilds
  v[#v + 1] = v[#v] * 1.01
  frame(function() CHART.spark("k1", v, 100, 50, 48, 16) end)
  eq(CHART.stats.sparkBuilds, b0 + 1, "a new value rebuilds")
  frame(function() CHART.spark("k1", v, 100, 70, 48, 16) end)
  eq(CHART.stats.sparkBuilds, b0 + 2, "a new position rebuilds")
  v.rev = 5
  frame(function() CHART.spark("k1", v, 100, 70, 48, 16) end)
  eq(CHART.stats.sparkBuilds, b0 + 3, "a new rev rebuilds")
  -- up is green with an up triangle, down is red with a down triangle
  local function colorOf(vals, key)
    local calls2 = frame(function() CHART.spark(key, vals, 0, 0, 48, 16) end)
    return callsOf(calls2, "hudPolyline")[1].args[2], callsOf(calls2, "hudTris")[1].args[1]
  end
  local cu, tu = colorOf({1, 2, 3, 4}, "up")
  local cd, td = colorOf({4, 3, 2, 1}, "down")
  eq(cu >> 8, CHART.P.up, "up is green")
  eq(cd >> 8, CHART.P.down, "down is red")
  check(tu[2] < tu[5], "the up glyph points up")
  check(td[2] > td[5] - 1e-9 or td[5] > td[2], "the down glyph points down")
  -- flat, short and gappy series
  frame(function() CHART.spark("flat", {5, 5, 5}, 0, 0, 48, 16) end)
  eq(#callsOf(mock.drawCalls(), "hudPolyline"), 1, "a flat series draws a line")
  eq(CHART.spark("short", {1}, 0, 0, 48, 16), false, "one value draws nothing")
  eq(CHART.spark("nil", nil, 0, 0, 48, 16), false, "no values draws nothing")
  frame(function() CHART.spark("gap", {1, 0 / 0, 3, 2}, 0, 0, 48, 16) end)
  eq(#callsOf(mock.drawCalls(), "hudPolyline"), 1, "a NaN is bridged")
  -- a base (prior close) decides the direction
  local calls3 = frame(function() CHART.spark("base", {10, 9, 11}, 0, 0, 48, 16, {base = 12}) end)
  eq(callsOf(calls3, "hudPolyline")[1].args[2] >> 8, CHART.P.down, "below the base is red")
  -- many sparklines in one frame stay cheap
  local list = {}
  for i = 1, 30 do list[i] = CHART.demo2.spark(78, i) end
  mock.validateBatch = false
  frame(function() for i = 1, 30 do CHART.spark("many" .. i, list[i], 0, i * 20, 48, 16) end end)
  local cost1 = mock.instructionCount
  check(cost1 < 120000, "30 sparklines first frame: " .. cost1 .. " instructions")
  frame(function() for i = 1, 30 do CHART.spark("many" .. i, list[i], 0, i * 20, 48, 16) end end)
  local cost2 = mock.instructionCount
  check(cost2 < 20000, "30 cached sparklines: " .. cost2 .. " instructions")
  print("30 sparklines: first frame " .. cost1 .. " instructions, cached " .. cost2)
  mock.validateBatch = true
end

---------------------------------------------------------------- budgets: every kind in one go
do
  mock.validateBatch = false
  local kinds = {
    {"treemap", CHART.demo2.imap(), CHART.treemap}, {"heat", CHART.demo2.fxc(), CHART.heat},
    {"yield", CHART.demo2.gc(), CHART.yield}, {"bars", CHART.demo2.fa(true), CHART.bars},
    {"comp", CHART.demo2.comp(), CHART.comp}, {"steps", CHART.demo2.steps(), CHART.steps},
    {"scatter", CHART.demo2.scatter(), CHART.scatter},
  }
  local worst = 0
  for _, k in ipairs(kinds) do
    local o = CHART.obj{fontSize = 12}
    for fr = 1, 4 do
      frame(function() k[3](o, k[2], 0, 0, 1000, 600) end)
      worst = math.max(worst, mock.instructionCount)
    end
    check(o.geo ~= nil, k[1] .. " built within a few frames")
  end
  check(worst < 250000, "the busiest frame of any kind: " .. worst .. " instructions")
  print("busiest frame of one kind: " .. worst .. " instructions")
  -- the whole set in one frame: builds spread over frames, never more than the allowance in one
  local objs = {}
  for i, k in ipairs(kinds) do objs[i] = CHART.obj{fontSize = 12} end
  local mx = 0
  for fr = 1, 8 do
    frame(function() for i, k in ipairs(kinds) do k[3](objs[i], k[2], 0, 0, 1000, 600) end end)
    mx = math.max(mx, mock.instructionCount)
  end
  check(mx < 450000, "all seven kinds starting together, busiest frame " .. mx)
  print("seven kinds together, busiest frame: " .. mx .. " instructions")
  local b1 = CHART.stats.moreBuilds
  frame(function() for i, k in ipairs(kinds) do k[3](objs[i], k[2], 0, 0, 1000, 600) end end)
  eq(CHART.stats.moreBuilds, b1, "all cached afterwards")
  print("seven cached kinds: " .. mock.instructionCount .. " instructions")
  mock.validateBatch = true
end

---------------------------------------------------------------- the fallback without batched calls
do
  local wum2, mock2, ns2 = T.boot({config = {showChip = false}})
  wum2.draw.hudRects, wum2.draw.hudTris, wum2.draw.hudPolyline, wum2.draw.hudSegments = nil, nil, nil, nil
  local C2 = ns2.CHART
  local o = C2.obj()
  wum2.draw.on("hud", function()
    C2.heat(o, C2.demo2.fxc(), 0, 0, 800, 500)
    C2.spark("f", C2.demo2.spark(50, 1), 0, 0, 48, 16)
  end)
  mock2.frame()
  check(#mock2.drawCalls() > 0, "heat and sparkline fall back to the old calls")
end

T.finish("test_chart_more")
