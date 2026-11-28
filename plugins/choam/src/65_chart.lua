-- CHART (src/65_chart.lua): the price chart every equity, index, FX and crypto function draws (choam.md section 8).
--   * scales with "nice" 1-2-5 ticks;
--   * a time axis that knows trading sessions: daily bars sit one per slot (weekends and holidays take no room),
--     intraday US bars sit on 09:30-16:00 New York time (DST from U.nyTime, 13:00 on early-close days) with the night
--     and the weekend cut out, and 24-hour markets (crypto) use plain time;
--   * a right price axis with an amber last-price tag, a grid, and a plot clip, on a dark "screen" well;
--   * Line (a thick outlined polyline), Mountain (a gradient fill), Candle (filled green up and red down bodies in a
--     black outline when they are wide enough to carry one, with wicks) and OHLC;
--   * volume bars, moving averages 20/50/200, Bollinger bands (20, 2) and event flags;
--   * a crosshair with a readout box, wheel zoom and drag pan.
-- Geometry is built into flat arrays once per (series data, rect, view, style, overlays) and handed to the batched
-- wum.draw.hud* calls (through SKIN.D) of Melange 0.18 every frame, so an unchanged chart costs a handful of calls. Without the batched
-- calls (an older core) the same arrays are drawn with hudLine and hudRect loops.
--
-- A series is the model's shape: {key, sym, interval = "1d" | "5m" | seconds, session = "us" | "24x7" | "time",
-- t = {unix s}, o, h, l, c, v = {...}, rev?}. Bars without a finite close are skipped.
--
--   local ch = CHART.new{style = "candle", ma = {50, 200}}
--   CHART.draw(ch, series, x0, y0, x1, y1, {region = "p1.chart"})   -- inside a hud or screen draw callback
--   CHART.onWheel(ch, e) / CHART.onMouse(ch, e)                      -- melange.input.wheel / .mouse for that region
do
  local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
  local fmt = string.format

  -- The chart palette: SKIN.C's values (green up, red down, amber for the series) plus the two only charts use.
  local SC = SKIN.C or {}
  local P = {
    bg = SC.bg or 0x143846, well = SC.well or 0x0E2A35, grid = SC.line or 0x1E4C5C, amber = SC.amber or 0xFFB52E,
    white = SC.white or 0xFFF6E0, cyan = SC.cyan or 0x8FE4FF, up = SC.up or 0x5BE24A, down = SC.down or 0xFF5A47,
    yellow = SC.yellowKey or 0xFFD21F, off = SC.off or 0x8FB0BA, black = 0x000000, ink = SC.keyInk or 0x1A1004,
    violet = 0xD9A6FF,
  }
  CHART.P = P
  local MA_COLOR = {[20] = P.white, [50] = P.cyan, [200] = P.yellow}
  CHART.STYLES = {line = true, mountain = true, candle = true, ohlc = true}
  CHART.INKED_FROM = 5       -- a candle body at least this many pixels wide is drawn in a black outline

  -- Counters the tests and the debug hook read: builds (geometry), prepares (series conversions), batched (the batched
  -- calls of the last CHART.draw) and calls (every wum.draw call of the last CHART.draw).
  CHART.stats = {builds = 0, prepares = 0, batched = 0, calls = 0, deferred = 0}
  local stats = CHART.stats

  -- At most this many charts prepare or build their geometry per frame. A 252-bar chart costs about 100k Lua
  -- instructions to build and the core stops a callback at 500k, so four panels filling at once spread over two
  -- frames; a chart waiting its turn draws its previous geometry (or nothing on its very first frame).
  CHART.buildsPerFrame = 2
  local buildsLeft = CHART.buildsPerFrame
  if wum.events and wum.events.on then
    wum.events.on("melange.frame", function() buildsLeft = CHART.buildsPerFrame end)
  end

  local function alphaOf(a, mul)
    return floor(U.clamp((a or 1) * (mul or 1), 0, 1) * 255 + 0.5)
  end
  local function col(rgb, a, mul) return (rgb << 8) | alphaOf(a, mul) end
  CHART.col = col

  ---------------------------------------------------------------- the draw layer (batched, with the 0.17 fallback)
  -- Each helper counts its call in stats. The fallbacks keep a chart readable on a core without the batched calls; they
  -- are slower (one call per shape) and are capped so a long series never floods the HUD queue.
  local FALLBACK_CAP = 1500
  local D = {}
  CHART.D = D

  local function count(batched)
    stats.calls = stats.calls + 1
    if batched then stats.batched = stats.batched + 1 end
  end

  function D.segments(segs, color, width)
    if #segs == 0 then return end
    count(true)
    if SKIN.D.hudSegments then return SKIN.D.hudSegments(segs, color, width or 1) end
    local n = 0
    for i = 1, #segs - 3, 4 do
      n = n + 1
      if n > FALLBACK_CAP then break end
      SKIN.D.hudLine(segs[i], segs[i + 1], segs[i + 2], segs[i + 3], color, width or 1)
    end
  end

  -- The cartoon stroke: every polyline is drawn STROKE times as wide as its caller asked, and one that ends up
  -- at least OUTLINE_FROM pixels wide gets a black outline when its caller gave none (sparklines stay bare).
  CHART.STROKE, CHART.OUTLINE_FROM = 1.5, 2.2
  local autoOutline = {}
  function D.polyline(pts, color, width, opts)
    if #pts < 4 then return end
    count(true)
    width = (width or 1) * CHART.STROKE
    if not opts and width >= CHART.OUTLINE_FROM then
      local a = color & 0xFF
      opts = autoOutline[a]
      if not opts then
        opts = {outline = floor(a * 0.85), outlineWidth = 1.5}
        autoOutline[a] = opts
      end
    end
    if SKIN.D.hudPolyline then return SKIN.D.hudPolyline(pts, color, width, opts) end
    local step = max(1, floor((#pts / 2) / FALLBACK_CAP))
    local lastX, lastY = pts[1], pts[2]
    for i = 1 + 2 * step, #pts - 1, 2 * step do
      SKIN.D.hudLine(lastX, lastY, pts[i], pts[i + 1], color, width or 1)
      lastX, lastY = pts[i], pts[i + 1]
    end
    if lastX ~= pts[#pts - 1] then SKIN.D.hudLine(lastX, lastY, pts[#pts - 1], pts[#pts], color, width or 1) end
  end

  -- colors: one 0xRRGGBBAA or one per rect. opts.outline / opts.outlineWidth as hudRects.
  function D.rects(rects, colors, opts)
    if #rects == 0 then return end
    count(true)
    if SKIN.D.hudRects then return SKIN.D.hudRects(rects, colors, opts) end
    local per = type(colors) == "table"
    local n = 0
    for i = 1, #rects - 3, 4 do
      n = n + 1
      if n > FALLBACK_CAP then break end
      local c = per and colors[n] or colors
      local x0, y0, x1, y1 = rects[i], rects[i + 1], rects[i + 2], rects[i + 3]
      if (c & 0xFF) ~= 0 then SKIN.D.hudRect(x0, y0, x1, y1, c, true) end
      if opts and opts.outline then SKIN.D.hudRect(x0, y0, x1, y1, opts.outline, false, opts.outlineWidth or 1) end
    end
  end

  -- verts {x, y, rgba, ...}, a triangle list. The fallback draws one vertical line per top edge vertex pair, in the
  -- colour of the first vertex, which is enough for the area fills this file makes.
  function D.tris(verts)
    if #verts < 9 then return end
    count(true)
    if SKIN.D.hudTris then return SKIN.D.hudTris(verts) end
    local n = 0
    for i = 1, #verts - 8, 18 do
      n = n + 1
      if n > FALLBACK_CAP then break end
      SKIN.D.hudLine(verts[i], verts[i + 1], verts[i + 3], verts[i + 4], verts[i + 2], 1)
    end
  end

  local function hudRect(x0, y0, x1, y1, c)
    count(false)
    SKIN.D.hudRect(x0, y0, x1, y1, c, true)
  end

  -- Text through the skin when the art fragment is present (the outlined body face; ink on the amber price tag is
  -- the plain tag face), else the default font.
  local TEXT_OPTS = {align = "left", shadow = 0x000000C0}
  local skinOpts = {}
  local function text(x, y, s, rgb, size, align, a, noShadow)
    count(false)
    if SKIN.text then
      local kind = rgb == P.ink and "tag" or "body"
      local key = kind .. (align or "left")
      local o = skinOpts[key]
      if not o then
        o = {kind = kind, align = align or "left"}
        skinOpts[key] = o
      end
      o.a = a or 1
      return SKIN.text(x, y, s, size, rgb, o)
    end
    TEXT_OPTS.align = align or "left"
    TEXT_OPTS.shadow = not noShadow and 0x000000C0 or false
    SKIN.D.hudText(x, y, s, col(rgb, a), size, TEXT_OPTS)
  end
  local function measure(s, size)
    if SKIN.measure then return SKIN.measure(s, size, "body") end
    local ok, w, h = pcall(wum.draw.textSize, s, size)
    if ok and type(w) == "number" then return w, h or size end
    return #s * size * 0.6, size
  end
  -- For the other chart kinds (66_chart_more.lua): the same text path, and a share of the per-frame build allowance
  -- (weight 1 = one big chart; a cheap object passes a fraction). False when this frame's allowance is spent.
  CHART.text, CHART.measure = text, measure
  function CHART.takeBuild(weight)
    if buildsLeft <= 0 then
      stats.deferred = stats.deferred + 1
      SKIN.redrawIn(0)
      return false
    end
    buildsLeft = buildsLeft - (weight or 1)
    return true
  end

  ---------------------------------------------------------------- scales
  -- The smallest 1, 2 or 5 times a power of ten that is >= raw.
  local function niceStep(raw)
    if not (raw > 0) or raw ~= raw or raw == math.huge then return 1 end
    local e = 10 ^ floor(math.log(raw, 10))
    local f = raw / e
    local nf = f <= 1 + 1e-9 and 1 or f <= 2 + 1e-9 and 2 or f <= 5 + 1e-9 and 5 or 10
    return tonumber(fmt("%.12g", nf * e))
  end
  CHART.niceStep = niceStep

  -- Ticks for a value range: {step, dec, ticks = {...}} with at most maxTicks (default 6) values, all inside [lo, hi],
  -- each a multiple of step, rounded to dec decimals. A flat range is widened by 1 % (or 1) first.
  function CHART.ticks(lo, hi, maxTicks)
    maxTicks = max(2, maxTicks or 6)
    if not (hi > lo) then
      local d = abs(lo) * 0.01
      if d == 0 then d = 1 end
      lo, hi = lo - d, hi + d
    end
    -- the finest 1-2-5 step whose ticks fit: start below the even split and walk up the ladder
    local step = niceStep((hi - lo) / (maxTicks - 1) / 2.5)
    local k0, k1
    for _ = 1, 12 do
      k0, k1 = ceil(lo / step - 1e-9), floor(hi / step + 1e-9)
      if k1 - k0 + 1 <= maxTicks then break end
      step = niceStep(step * 1.01)
    end
    local dec = max(0, -floor(math.log(step, 10) + 1e-9))
    local ticks = {}
    for k = k0, k1 do ticks[#ticks + 1] = tonumber(fmt("%." .. dec .. "f", k * step)) end
    return {step = step, dec = dec, ticks = ticks}
  end

  ---------------------------------------------------------------- intervals and sessions
  local IV_UNITS = {m = 60, h = 3600, d = 86400, wk = 604800, mo = 2592000}
  -- "5m" -> 300, "1h" -> 3600, "1d" -> 86400, "1wk", "1mo", "3mo"; a number is seconds; nil when unknown.
  function CHART.intervalSec(iv)
    if type(iv) == "number" then return iv > 0 and iv or nil end
    if type(iv) ~= "string" then return nil end
    local n, u = iv:match("^(%d+)(%a+)$")
    if not n or not IV_UNITS[u] then return nil end
    return tonumber(n) * IV_UNITS[u]
  end

  local OPEN_SEC, DAY_LEN, EARLY_LEN = 9 * 3600 + 30 * 60, 6 * 3600 + 30 * 60, 3 * 3600 + 30 * 60
  CHART.OPEN_SEC, CHART.DAY_LEN = OPEN_SEC, DAY_LEN

  -- The prepared form of a series: compacted finite bars, x positions in axis units, per-bar calendar data for the
  -- time ticks, and the indicators (lazily). Axis units are the bar number ("index", daily and longer bars), seconds
  -- of US regular session counted only while a session is open ("session", so 16:00 one day and 09:30 the next trading
  -- day are the same x), or plain seconds ("time", markets that never close).
  -- New York local seconds of a UTC instant, with the offset cached per Monday-based UTC week: the offset changes only
  -- early on a Sunday (06:00 or 07:00 UTC), so it is right for every bar from Monday to Saturday and for most of
  -- Sunday. Bars are never stamped in those Sunday hours, and U.nyOffset costs far more than this lookup.
  local offWeek, offVal = nil, 0
  local function nyLocal(t)
    local wk = (t // 86400 + 3) // 7
    if wk ~= offWeek then
      offWeek, offVal = wk, U.nyOffset(t)
    end
    return t + offVal
  end

  local function prepare(s)
    stats.prepares = stats.prepares + 1
    local src = {t = s.t or {}, o = s.o or {}, h = s.h or {}, l = s.l or {}, c = s.c or {}, v = s.v or {}}
    local p = {t = {}, o = {}, h = {}, l = {}, c = {}, v = {}, xs = {}, n = 0, hasVol = false, dec = s.dec}
    local num = U.num
    for i = 1, #src.t do
      local t, c = num(src.t[i]), num(src.c[i])
      if t and c then
        local o = num(src.o[i]) or c
        local h = max(num(src.h[i]) or max(o, c), o, c)
        local l = min(num(src.l[i]) or min(o, c), o, c)
        local v = num(src.v[i]) or 0
        local n = p.n + 1
        p.n = n
        p.t[n], p.o[n], p.h[n], p.l[n], p.c[n], p.v[n] = t, o, h, l, c, v
        if v > 0 then p.hasVol = true end
      end
    end
    local iv = CHART.intervalSec(s.interval)
    if not iv and p.n >= 2 then
      local best
      for i = 2, min(p.n, 40) do
        local d = p.t[i] - p.t[i - 1]
        if d > 0 and (not best or d < best) then best = d end
      end
      iv = best
    end
    iv = iv or 86400
    p.iv = iv
    local session = s.session or "us"
    if iv >= 86400 then
      p.mode = "index"
    elseif session == "us" then
      p.mode = "session"
    else
      p.mode = "time"
    end
    local xs = p.xs
    if p.mode == "index" then
      p.slot = 1
      p.y, p.m, p.d, p.lvl = {}, {}, {}, {}
      local py, pm, pw
      for i = 1, p.n do
        xs[i] = i
        local dn = nyLocal(p.t[i]) // 86400
        local y, m, d
        if dn == p.lastDn then
          y, m, d = py, pm, p.d[i - 1]
        else
          y, m, d = U.civilFromDays(dn)
        end
        p.lastDn = dn
        local w = (dn + 3) // 7                   -- weeks start on Monday (day 0 was a Thursday)
        local lvl = 0
        if py then
          if y ~= py then
            lvl = (y % 5 == 0) and 7 or (y % 2 == 0) and 6 or 5
          elseif (m - 1) // 3 ~= (pm - 1) // 3 then lvl = 4
          elseif m ~= pm then lvl = 3
          elseif w ~= pw then lvl = 2
          else lvl = 1 end
        end
        p.y[i], p.m[i], p.d[i], p.lvl[i] = y, m, d, lvl
        py, pm, pw = y, m, w
      end
      p.full0, p.full1 = 0.5, p.n + 0.5
    elseif p.mode == "session" then
      p.slot = iv
      p.days = {}                                 -- {days = NY day number, start = x, len, label}
      local cur, start = nil, 0
      for i = 1, p.n do
        local loc = nyLocal(p.t[i])
        local dn = loc // 86400
        if dn ~= cur then
          if cur then start = start + p.days[#p.days].len end
          cur = dn
          local tt = U.nyTime(p.t[i])
          local early = U.NYSE_EARLY and U.NYSE_EARLY[U.formatTime(tt, "%Y-%m-%d")]
          p.days[#p.days + 1] = {days = dn, start = start, len = early and EARLY_LEN or DAY_LEN,
            label = U.formatTime(tt, "%a %d"), wday = tt.wday}
        end
        local day = p.days[#p.days]
        local within = loc - dn * 86400 - OPEN_SEC
        within = U.clamp(within, 0, max(0, day.len - iv))
        xs[i] = day.start + within + iv / 2
      end
      local last = p.days[#p.days]
      p.full0, p.full1 = 0, last and (last.start + last.len) or DAY_LEN
    else
      p.slot = iv
      for i = 1, p.n do xs[i] = p.t[i] + iv / 2 end
      p.full0, p.full1 = p.n > 0 and p.t[1] or 0, p.n > 0 and (p.t[p.n] + iv) or 1
    end
    return p
  end
  CHART.prepare = prepare

  -- The x (axis units) of a UTC instant in a prepared series, for event flags; nil outside the data.
  local function xOfTime(p, t)
    if p.n == 0 or t < p.t[1] then return nil end
    local lo, hi = 1, p.n
    while lo < hi do                              -- the last bar whose time is <= t
      local mid = (lo + hi + 1) // 2
      if p.t[mid] <= t then lo = mid else hi = mid - 1 end
    end
    if p.mode == "index" then
      if t - p.t[lo] >= p.iv and lo == p.n then return nil end
      return p.xs[lo]
    end
    if t - p.t[lo] > 4 * 86400 then return nil end
    return p.xs[lo] + min(t - p.t[lo], p.slot) - p.slot / 2
  end
  CHART.xOfTime = xOfTime

  ---------------------------------------------------------------- indicators
  -- Simple moving average of p.c; values from index n on (nil before).
  function CHART.sma(c, n, count)
    local out, sum = {}, 0
    count = count or #c
    for i = 1, count do
      sum = sum + c[i]
      if i > n then sum = sum - c[i - n] end
      if i >= n then out[i] = sum / n end
    end
    return out
  end

  -- Bollinger bands: mid (SMA n), up and lo at k standard deviations (population), from index n on.
  function CHART.bollinger(c, n, k, count)
    n, k, count = n or 20, k or 2, count or #c
    local mid = CHART.sma(c, n, count)
    local up, lo = {}, {}
    for i = n, count do
      local m, ss = mid[i], 0
      for j = i - n + 1, i do
        local d = c[j] - m
        ss = ss + d * d
      end
      local sd = math.sqrt(ss / n)
      up[i], lo[i] = m + k * sd, m - k * sd
    end
    return {mid = mid, up = up, lo = lo}
  end

  local function maOf(p, n)
    p.ma = p.ma or {}
    local m = p.ma[n]
    if not m then
      m = CHART.sma(p.c, n, p.n)
      p.ma[n] = m
    end
    return m
  end
  local function bbOf(p)
    if not p.bb then p.bb = CHART.bollinger(p.c, 20, 2, p.n) end
    return p.bb
  end

  ---------------------------------------------------------------- chart objects
  -- opts: style ("candle" default), ma = {50, 200} (any of 20, 50, 200), bb (false), volume (true), events
  -- ({{t, label, color?}}), prevClose (a dashed reference line, GIP), domain ("data" default, or "session": an intraday
  -- chart spans the full sessions of its days even before they end), crosshair (true), interactive (true).
  function CHART.new(opts)
    opts = opts or {}
    local ch = {
      style = CHART.STYLES[opts.style] and opts.style or "candle",
      ma = opts.ma or {50, 200}, bb = opts.bb or false, volume = opts.volume ~= false,
      events = opts.events, prevClose = opts.prevClose, domain = opts.domain or "data",
      crosshair = opts.crosshair ~= false, interactive = opts.interactive ~= false,
      fontSize = opts.fontSize or 12, alpha = 1, view = nil, gk = {}, rev = 0,
    }
    return ch
  end

  -- Changes a setting (style, ma, bb, volume, events, prevClose); the next draw rebuilds.
  function CHART.set(ch, key, value)
    if key == "style" and not CHART.STYLES[value] then return false end
    ch[key] = value
    ch.rev = ch.rev + 1
    return true
  end

  -- Series identity without building strings: the table, its length, its last bar and its rev.
  local function seriesChanged(ch, s)
    local t, c = s.t or {}, s.c or {}
    local n = #t
    if ch.src == s and ch.srcN == n and ch.srcT == t[n] and ch.srcC == c[n] and ch.srcRev == s.rev
      and ch.srcIv == s.interval then return false end
    ch.src, ch.srcN, ch.srcT, ch.srcC, ch.srcRev, ch.srcIv = s, n, t[n], c[n], s.rev, s.interval
    return true
  end

  -- The domain [a, b] in axis units the chart shows now (the view, else the full data or full sessions).
  local function domainOf(ch, p)
    if ch.view then return ch.view[1], ch.view[2] end
    return p.full0, p.full1
  end

  local function lowerBound(xs, n, x)            -- first i with xs[i] >= x (n + 1 if none)
    local lo, hi = 1, n + 1
    while lo < hi do
      local mid = (lo + hi) // 2
      if xs[mid] < x then lo = mid + 1 else hi = mid end
    end
    return lo
  end

  ---------------------------------------------------------------- time ticks
  -- {x (axis units), label, major} for the visible part, at most `target` of them, the finest calendar level that fits.
  local function indexTicks(p, i0, i1, target)
    local cnt = {0, 0, 0, 0, 0, 0, 0}
    for i = i0, i1 do
      local l = p.lvl[i]
      if l > 0 then cnt[l] = cnt[l] + 1 end
    end
    local level, acc = 7, 0
    for l = 7, 1, -1 do                          -- the finest level whose cumulative count still fits
      acc = acc + cnt[l]
      if acc <= target then level = l else break end
    end
    local out = {}
    for i = i0, i1 do
      local l = p.lvl[i]
      if l >= level and l > 0 then
        local label
        if l >= 5 then label = tostring(p.y[i])
        elseif l >= 3 then label = U.MONTHS[p.m[i]]
        else label = tostring(p.d[i]) end
        out[#out + 1] = {x = p.xs[i] - 0.5, label = label, major = l >= 5}
      end
    end
    return out
  end

  local SESSION_STEPS = {900, 1800, 3600, 7200}
  local function sessionTicks(p, a, b, target)
    local days = p.days
    local visible = {}
    for _, d in ipairs(days) do
      if d.start + d.len > a and d.start < b then visible[#visible + 1] = d end
    end
    local multi = #visible > 1
    local function collect(step)
      local out = {}
      for _, d in ipairs(visible) do
        local x = d.start
        if x >= a and x <= b then
          out[#out + 1] = {x = x, label = multi and d.label or "09:30", major = multi}
        end
        if step then
          local c = (OPEN_SEC // step + 1) * step
          while c < OPEN_SEC + d.len do
            local xx = d.start + c - OPEN_SEC
            if xx >= a and xx <= b then
              out[#out + 1] = {x = xx, label = fmt("%d:%02d", c // 3600, (c // 60) % 60), major = false}
            end
            c = c + step
          end
        end
      end
      return out
    end
    for _, step in ipairs(SESSION_STEPS) do
      local out = collect(step)
      if #out <= target then return out end
    end
    local out = collect(nil)
    if #out <= target then return out end
    local keep, k = {}, ceil(#out / target)
    for i = 1, #out, k do keep[#keep + 1] = out[i] end
    return keep
  end

  local TIME_STEPS = {900, 1800, 3600, 7200, 10800, 21600, 43200, 86400, 172800, 604800, 2592000}
  local function timeTicks(a, b, target)
    local step = TIME_STEPS[#TIME_STEPS]
    for _, s in ipairs(TIME_STEPS) do
      if (b - a) / s <= target then step = s; break end
    end
    local out = {}
    local off = U.nyOffset(a)
    local t = ceil((a + off) / step) * step - off
    while t <= b and #out < 64 do
      local tt = U.nyTime(t)
      local midnight = tt.hour == 0 and tt.min == 0
      out[#out + 1] = {x = t, label = midnight and U.formatTime(tt, "%d %b") or U.formatTime(tt, "%H:%M"),
        major = midnight}
      t = t + step
    end
    return out
  end

  ---------------------------------------------------------------- geometry
  local function snap(v) return floor(v) + 0.5 end

  -- Builds everything that depends on (series, rect, view, style, overlays): the arrays for the batched calls, the
  -- axis labels and the transforms the crosshair uses.
  local function build(ch, p, x0, y0, x1, y1)
    stats.builds = stats.builds + 1
    local fs = ch.fontSize
    local am = ch.alpha
    local g = {calls = {}}
    -- layout: a right axis wide enough for the labels, a bottom axis one text line high
    local axisW = floor(measure("88,888.88", fs) + 14)
    local axisH = floor(fs + 8)
    local px0, py0, px1, py1 = floor(x0) + 1, floor(y0) + 1, floor(x1) - axisW, floor(y1) - axisH
    g.px0, g.py0, g.px1, g.py1, g.axisW, g.axisH = px0, py0, px1, py1, axisW, axisH
    g.edge = max(2, floor(fs * 0.25))           -- the screen well's ink line: the data is clipped inside it
    g.x1, g.y1 = x1, y1
    if px1 - px0 < 20 or py1 - py0 < 20 or p.n == 0 then
      g.empty = true
      return g
    end
    local a, b = domainOf(ch, p)
    if ch.domain == "session" and not ch.view and p.mode == "session" then a, b = p.full0, p.full1 end
    g.a, g.b = a, b
    local kx = (px1 - px0) / (b - a)
    g.kx = kx
    local function X(x) return px0 + (x - a) * kx end
    local slot = p.slot
    local i0 = lowerBound(p.xs, p.n, a - slot * 0.49)
    local i1 = lowerBound(p.xs, p.n, b + slot * 0.51) - 1
    g.i0, g.i1 = i0, i1
    if i1 < i0 then
      g.empty = true
      return g
    end

    -- panes
    local showVol = ch.volume and p.hasVol
    local volH = showVol and floor((py1 - py0) * 0.2) or 0
    local ppy1 = showVol and (py1 - volH - 4) or py1
    g.ppy0, g.ppy1, g.vpy0 = py0, ppy1, py1 - volH

    -- price range over the visible bars (closes for line styles, highs and lows for bars), plus bands when on
    local useHL = ch.style == "candle" or ch.style == "ohlc"
    local lo, hi = math.huge, -math.huge
    for i = i0, i1 do
      local l, h = useHL and p.l[i] or p.c[i], useHL and p.h[i] or p.c[i]
      if l < lo then lo = l end
      if h > hi then hi = h end
    end
    if ch.bb then
      local bb = bbOf(p)
      for i = i0, i1 do
        if bb.up[i] then
          if bb.lo[i] < lo then lo = bb.lo[i] end
          if bb.up[i] > hi then hi = bb.up[i] end
        end
      end
    end
    if ch.prevClose then
      lo, hi = min(lo, ch.prevClose), max(hi, ch.prevClose)
    end
    if not (hi > lo) then
      local d = abs(lo) * 0.005
      if d == 0 then d = 1 end
      lo, hi = lo - d, hi + d
    end
    local pad = (hi - lo) * 0.08
    lo, hi = lo - pad, hi + pad
    g.lo, g.hi = lo, hi
    local ky = (ppy1 - py0) / (hi - lo)
    local function Y(v) return ppy1 - (v - lo) * ky end
    g.ky = ky

    -- ticks and grid
    local ptk = CHART.ticks(lo, hi, max(2, min(8, floor((ppy1 - py0) / (fs * 3.2)))))
    g.priceTicks = {}
    local grid = {}
    for _, v in ipairs(ptk.ticks) do
      local y = snap(Y(v))
      g.priceTicks[#g.priceTicks + 1] = {y = y, label = U.fmtNum(v, ptk.dec)}
      grid[#grid + 1] = px0; grid[#grid + 1] = y; grid[#grid + 1] = px1; grid[#grid + 1] = y
    end
    g.priceDec = max(ptk.dec, 2)
    local target = max(2, floor((px1 - px0) / (fs * 6.5)))
    local tt
    if p.mode == "index" then tt = indexTicks(p, i0, i1, target)
    elseif p.mode == "session" then tt = sessionTicks(p, a, b, target)
    else tt = timeTicks(a, b, target) end
    g.timeTicks = {}
    for _, k in ipairs(tt) do
      local x = snap(X(k.x))
      if x > px0 + 2 and x < px1 - 2 then
        g.timeTicks[#g.timeTicks + 1] = {x = x, label = k.label, major = k.major}
        grid[#grid + 1] = x; grid[#grid + 1] = py0; grid[#grid + 1] = x; grid[#grid + 1] = py1
      end
    end
    if showVol then
      local y = snap(g.vpy0 - 2)
      grid[#grid + 1] = px0; grid[#grid + 1] = y; grid[#grid + 1] = px1; grid[#grid + 1] = y
    end
    local calls = g.calls
    calls[#calls + 1] = {D.segments, grid, col(P.grid, 1, am), 1}

    -- Bollinger band fill and edges
    if ch.bb then
      local bb = bbOf(p)
      local tri, edges = {}, {}
      local fill = col(P.violet, 0.10, am)
      local px, pu, pl
      for i = max(i0, 20), i1 do
        local x, u, l = X(p.xs[i]), Y(bb.up[i]), Y(bb.lo[i])
        if px then
          tri[#tri + 1] = px; tri[#tri + 1] = pu; tri[#tri + 1] = fill
          tri[#tri + 1] = x; tri[#tri + 1] = u; tri[#tri + 1] = fill
          tri[#tri + 1] = x; tri[#tri + 1] = l; tri[#tri + 1] = fill
          tri[#tri + 1] = px; tri[#tri + 1] = pu; tri[#tri + 1] = fill
          tri[#tri + 1] = x; tri[#tri + 1] = l; tri[#tri + 1] = fill
          tri[#tri + 1] = px; tri[#tri + 1] = pl; tri[#tri + 1] = fill
          edges[#edges + 1] = px; edges[#edges + 1] = pu; edges[#edges + 1] = x; edges[#edges + 1] = u
          edges[#edges + 1] = px; edges[#edges + 1] = pl; edges[#edges + 1] = x; edges[#edges + 1] = l
        end
        px, pu, pl = x, u, l
      end
      calls[#calls + 1] = {D.tris, tri}
      calls[#calls + 1] = {D.segments, edges, col(P.violet, 0.75, am), 1}
    end

    -- bar geometry: the slot in pixels, an odd body width so the wick sits on the body's centre pixel
    local barPx = slot * kx
    local bodyW = max(1, floor(barPx * 0.76))
    if bodyW % 2 == 0 then bodyW = bodyW - 1 end
    local half = (bodyW - 1) // 2
    g.barPx, g.bodyW = barPx, bodyW
    local upC, downC = col(P.up, 1, am), col(P.down, 1, am)

    -- volume
    if showVol then
      local vmax = 0
      for i = i0, i1 do if p.v[i] > vmax then vmax = p.v[i] end end
      g.vmax = vmax
      if vmax > 0 then
        local vr, vc = {}, {}
        local vy1 = py1
        local kv = (volH - 1) / vmax
        local vUp, vDown = col(P.up, 0.7, am), col(P.down, 0.7, am)
        local vw = max(1, floor(barPx * 0.8))
        local vhalf = vw // 2
        for i = i0, i1 do
          if p.v[i] > 0 then
            local cx = floor(X(p.xs[i]))
            local h = max(1, floor(p.v[i] * kv + 0.5))
            vr[#vr + 1] = cx - vhalf; vr[#vr + 1] = vy1 - h; vr[#vr + 1] = cx - vhalf + vw; vr[#vr + 1] = vy1
            local prev = i > 1 and p.c[i - 1] or p.o[i]
            vc[#vc + 1] = p.c[i] >= prev and vUp or vDown
          end
        end
        calls[#calls + 1] = {D.rects, vr, vc}
      end
    end

    -- the main series
    local style = ch.style
    g.candles = 0
    if style == "candle" then
      -- the cartoon candle: a filled body, green up and red down, in a black outline once it is wide enough to
      -- carry one (INKED_FROM pixels), on a wick that thickens with it. One call for the wicks and the thin bodies,
      -- one for the outlined bodies.
      local rr, rc, inked, ic = {}, {}, {}, {}
      local inkedOK = bodyW >= CHART.INKED_FROM
      local wick = bodyW >= 9 and 3 or 1
      local wh = (wick - 1) // 2
      for i = i0, i1 do
        local cx = floor(X(p.xs[i]))
        local o, c = p.o[i], p.c[i]
        local up = c >= o
        local cc = up and upC or downC
        local yh, yl = floor(Y(p.h[i])), floor(Y(p.l[i])) + 1
        local yt, yb = floor(Y(max(o, c))), floor(Y(min(o, c))) + 1
        if yb - yt < 1 then yb = yt + 1 end
        local bx0, bx1 = cx - half, cx - half + bodyW
        if yl > yh then
          rr[#rr + 1] = cx - wh; rr[#rr + 1] = yh; rr[#rr + 1] = cx - wh + wick; rr[#rr + 1] = yl; rc[#rc + 1] = cc
        end
        if inkedOK then
          inked[#inked + 1] = bx0; inked[#inked + 1] = yt; inked[#inked + 1] = bx1
          inked[#inked + 1] = max(yb, yt + 3)
          ic[#ic + 1] = cc
        else
          rr[#rr + 1] = bx0; rr[#rr + 1] = yt; rr[#rr + 1] = bx1; rr[#rr + 1] = yb; rc[#rc + 1] = cc
        end
        g.candles = g.candles + 1
      end
      calls[#calls + 1] = {D.rects, rr, rc}
      if #inked > 0 then
        calls[#calls + 1] = {D.rects, inked, ic, {outline = col(P.black, 1, am), outlineWidth = 1}}
      end
      g.rects, g.inked = #rr // 4, #inked // 4
    elseif style == "ohlc" then
      local rr, rc = {}, {}
      local tick = max(1, half)
      for i = i0, i1 do
        local cx = floor(X(p.xs[i]))
        local o, c = p.o[i], p.c[i]
        local cc = c >= o and upC or downC
        local yh, yl = floor(Y(p.h[i])), floor(Y(p.l[i])) + 1
        if yl <= yh then yl = yh + 1 end
        local yo, yc = floor(Y(o)), floor(Y(c))
        rr[#rr + 1] = cx; rr[#rr + 1] = yh; rr[#rr + 1] = cx + 1; rr[#rr + 1] = yl; rc[#rc + 1] = cc
        rr[#rr + 1] = cx - tick; rr[#rr + 1] = yo; rr[#rr + 1] = cx; rr[#rr + 1] = yo + 1; rc[#rc + 1] = cc
        rr[#rr + 1] = cx + 1; rr[#rr + 1] = yc; rr[#rr + 1] = cx + 1 + tick; rr[#rr + 1] = yc + 1; rc[#rc + 1] = cc
        g.candles = g.candles + 1
      end
      calls[#calls + 1] = {D.rects, rr, rc}
      g.rects = #rr // 4
    else
      local pts = {}
      for i = i0, i1 do
        pts[#pts + 1] = X(p.xs[i]); pts[#pts + 1] = Y(p.c[i])
      end
      if #pts == 2 then pts[3], pts[4] = pts[1] + 1, pts[2] end
      if style == "mountain" then
        local tri = {}
        local top, bot = col(P.amber, 0.5, am), col(P.amber, 0.06, am)
        local base = ppy1
        for k = 1, #pts - 3, 2 do
          local xa, ya, xb, yb = pts[k], pts[k + 1], pts[k + 2], pts[k + 3]
          tri[#tri + 1] = xa; tri[#tri + 1] = ya; tri[#tri + 1] = top
          tri[#tri + 1] = xb; tri[#tri + 1] = yb; tri[#tri + 1] = top
          tri[#tri + 1] = xb; tri[#tri + 1] = base; tri[#tri + 1] = bot
          tri[#tri + 1] = xa; tri[#tri + 1] = ya; tri[#tri + 1] = top
          tri[#tri + 1] = xb; tri[#tri + 1] = base; tri[#tri + 1] = bot
          tri[#tri + 1] = xa; tri[#tri + 1] = base; tri[#tri + 1] = bot
        end
        calls[#calls + 1] = {D.tris, tri}
      end
      calls[#calls + 1] = {D.polyline, pts, col(P.amber, 1, am), 2, {outline = col(P.black, 0.85, am),
        outlineWidth = 1.5}}
      g.points = #pts // 2
    end

    -- moving averages
    for _, n in ipairs(ch.ma or {}) do
      if p.n >= n then
        local m = maOf(p, n)
        local pts = {}
        for i = max(i0, n), i1 do
          pts[#pts + 1] = X(p.xs[i]); pts[#pts + 1] = Y(m[i])
        end
        if #pts >= 4 then calls[#calls + 1] = {D.polyline, pts, col(MA_COLOR[n] or P.white, 0.9, am), 1.5} end
      end
    end

    -- previous close (GIP): a dashed line
    if ch.prevClose then
      local y = snap(Y(ch.prevClose))
      local dash = {}
      for x = px0, px1 - 4, 9 do
        dash[#dash + 1] = x; dash[#dash + 1] = y; dash[#dash + 1] = x + 5; dash[#dash + 1] = y
      end
      calls[#calls + 1] = {D.segments, dash, col(P.off, 0.9, am), 1}
      g.prevY = y
    end

    -- event flags: small pennants on the bottom of the price pane
    g.flags = {}
    if ch.events and #ch.events > 0 then
      local tri = {}
      for _, e in ipairs(ch.events) do
        local ex = e.t and xOfTime(p, e.t)
        if ex and ex >= a and ex <= b then
          local x = floor(X(ex)) + 0.5
          local c = col(e.color or P.cyan, 1, am)
          local yb = ppy1 - 2
          tri[#tri + 1] = x; tri[#tri + 1] = yb - 12; tri[#tri + 1] = c
          tri[#tri + 1] = x + 8; tri[#tri + 1] = yb - 9; tri[#tri + 1] = c
          tri[#tri + 1] = x; tri[#tri + 1] = yb - 6; tri[#tri + 1] = c
          tri[#tri + 1] = x - 0.75; tri[#tri + 1] = yb - 12; tri[#tri + 1] = c
          tri[#tri + 1] = x + 0.75; tri[#tri + 1] = yb; tri[#tri + 1] = c
          tri[#tri + 1] = x - 0.75; tri[#tri + 1] = yb; tri[#tri + 1] = c
          g.flags[#g.flags + 1] = {x = x, label = e.label}
        end
      end
      if #tri > 0 then calls[#calls + 1] = {D.tris, tri} end
    end

    -- last price
    local lastC = p.c[p.n]
    g.last = lastC
    g.lastY = (lastC >= lo and lastC <= hi) and Y(lastC) or nil
    if g.lastY then
      -- the tag: a box on the axis with an arrow pointing at the plot, as two triangles plus one
      local th = fs + 6
      local ty0 = floor(g.lastY - th / 2)
      local tx0, tx1, ty1 = px1 + 5, floor(x1), ty0 + th
      local c = col(P.amber, 1, am)
      -- the same shape 2 px larger in black under it is its outline (one call for both)
      local k = col(P.black, 1, am)
      local ox0, oy0, ox1, oy1, my = tx0 - 2, ty0 - 2, tx1, ty1 + 2, ty0 + th / 2
      g.tag = {ox0, oy0, k, ox1, oy0, k, ox1, oy1, k, ox0, oy0, k, ox1, oy1, k, ox0, oy1, k,
        px1 - 3, my, k, ox0, oy0, k, ox0, oy1, k,
        tx0, ty0, c, tx1 - 2, ty0, c, tx1 - 2, ty1, c, tx0, ty0, c, tx1 - 2, ty1, c, tx0, ty1, c,
        px1, my, c, tx0, ty0, c, tx0, ty1, c}
      g.tagY = ty0
    end
    g.Y, g.X = Y, X
    return g
  end

  -- Geometry key compare (no strings): returns true when the cached geometry is still right.
  local function geoFresh(ch, x0, y0, x1, y1)
    local gk = ch.gk
    local va, vb = ch.view and ch.view[1] or false, ch.view and ch.view[2] or false
    if ch.geo and gk[1] == x0 and gk[2] == y0 and gk[3] == x1 and gk[4] == y1 and gk[5] == va and gk[6] == vb
      and gk[7] == ch.rev and gk[8] == ch.alpha and gk[9] == ch.fontSize then return true end
    gk[1], gk[2], gk[3], gk[4], gk[5], gk[6], gk[7], gk[8], gk[9] = x0, y0, x1, y1, va, vb, ch.rev, ch.alpha,
      ch.fontSize
    return false
  end

  ---------------------------------------------------------------- readout
  -- Values of bar i of a prepared series, for the crosshair and for HP: date (the session date), o, h, l, c, v and the
  -- change from the previous bar's close (nil on the first bar).
  function CHART.barInfo(p, i)
    if not p or i < 1 or i > p.n then return nil end
    local prev = i > 1 and p.c[i - 1] or nil
    local info = {i = i, t = p.t[i], o = p.o[i], h = p.h[i], l = p.l[i], c = p.c[i], v = p.v[i], prev = prev, dec = p.dec}
    if prev then
      info.chg = p.c[i] - prev
      info.chgPct = prev ~= 0 and info.chg / prev * 100 or nil
    end
    if p.mode == "index" then
      info.date = U.nyFormat(p.t[i], "%a %d %b %Y")
    else
      info.date = U.nyFormat(p.t[i], "%a %d %b %H:%M")
    end
    return info
  end

  -- The formatted readout fields, the same strings HP shows for that day: {date, open, high, low, close, volume,
  -- change, pct}.
  function CHART.fields(info)
    -- series.dec (set by the caller for FX: 4 decimals) overrides the default price format
    local dec = info.dec
    local function px(v) return dec and U.fmtNum(v, dec) or U.fmtPrice(v) end
    return {
      date = info.date, open = px(info.o), high = px(info.h), low = px(info.l),
      close = px(info.c), volume = info.v and info.v > 0 and U.fmtCompact(info.v) or "-",
      change = U.fmtChg(info.chg), pct = U.fmtPct(info.chgPct),
    }
  end

  function CHART.readoutLines(info)
    local f = CHART.fields(info)
    return {
      f.date,
      "O " .. f.open .. "  H " .. f.high,
      "L " .. f.low .. "  C " .. f.close,
      "Vol " .. f.volume,
      "Chg " .. f.change .. " " .. f.pct,
    }, f
  end

  -- The bar under an x pixel: the nearest visible bar centre.
  local function barAt(ch, g, px)
    local p = ch.p
    if not (g and g.kx and p) then return nil end
    local ax = g.a + (px - g.px0) / g.kx
    local i = lowerBound(p.xs, p.n, ax)
    if i > g.i1 then i = g.i1 end
    if i > g.i0 and abs(p.xs[i - 1] - ax) <= abs(p.xs[i] - ax) then i = i - 1 end
    if i < g.i0 then i = g.i0 end
    return i
  end
  CHART.barAt = function(ch, px) return barAt(ch, ch.geo, px) end

  ---------------------------------------------------------------- view: zoom and pan
  local MIN_BARS = 10

  local function clampView(ch, a, b)
    local p = ch.p
    local f0, f1 = p.full0, p.full1
    local full = f1 - f0
    local span = U.clamp(b - a, min(full, MIN_BARS * p.slot), full)
    if a < f0 then a = f0 end
    if a + span > f1 then a = f1 - span end
    if a <= f0 + 1e-9 and span >= full - 1e-9 then return nil end   -- the whole series: back to auto
    return {a, a + span}
  end

  -- Zoom by wheel notches (positive = in) around the pixel x.
  function CHART.zoom(ch, notches, px)
    local g, p = ch.geo, ch.p
    if not (g and g.kx and p and p.n > 0) then return false end
    local a, b = g.a, g.b
    local anchor = a + U.clamp((px or (g.px0 + g.px1) / 2) - g.px0, 0, g.px1 - g.px0) / g.kx
    local k = 0.85 ^ notches
    ch.view = clampView(ch, anchor - (anchor - a) * k, anchor + (b - anchor) * k)
    return true
  end

  -- Pan by a pixel distance (positive drags the chart right, showing older bars).
  function CHART.pan(ch, dxPx)
    local g, p = ch.geo, ch.p
    if not (g and g.kx and p and p.n > 0) then return false end
    local d = dxPx / g.kx
    ch.view = clampView(ch, g.a - d, g.b - d)
    return true
  end

  function CHART.resetView(ch)
    ch.view = nil
    ch.drag = nil
  end

  local function inPlot(g, x, y)
    return g and not g.empty and x >= g.px0 and x < g.px1 and y >= g.py0 and y < g.py1
  end

  -- melange.input.wheel for the chart's region.
  function CHART.onWheel(ch, e)
    if not (ch.interactive and e and inPlot(ch.geo, e.x or -1, e.y or -1)) then return false end
    return CHART.zoom(ch, e.delta or 0, e.x)
  end

  -- melange.input.mouse for the chart's region: a left press starts a drag, the release ends it, a double click
  -- resets the view.
  function CHART.onMouse(ch, e)
    if not (ch.interactive and e) then return false end
    if e.button ~= "left" then return false end
    if e.down and e.double and inPlot(ch.geo, e.x, e.y) then
      CHART.resetView(ch)
      return true
    end
    if e.down and inPlot(ch.geo, e.x, e.y) then
      ch.drag = {x = e.x}
      return true
    end
    if not e.down and ch.drag then
      ch.drag = nil
      return true
    end
    return false
  end

  ---------------------------------------------------------------- drawing
  local function drawCached(g)
    for _, c in ipairs(g.calls) do c[1](c[2], c[3], c[4], c[5]) end
  end

  local function drawAxes(ch, g)
    local fs = ch.fontSize
    local am = ch.alpha
    local tx = g.px1 + 6
    for _, k in ipairs(g.priceTicks) do
      text(tx, k.y - fs / 2 - 1, k.label, P.off, fs, "left", am)
    end
    local ty = g.py1 + 4
    for _, k in ipairs(g.timeTicks) do
      text(k.x, ty, k.label, k.major and P.white or P.off, fs, "center", am)
    end
    -- the last price tag: an amber box with an arrow on the axis
    if g.tag then
      D.tris(g.tag)
      text(g.px1 + 8, g.tagY + 3, ch.p.dec and U.fmtNum(g.last, ch.p.dec) or U.fmtPrice(g.last), P.ink, fs, "left", am, true)
    end
  end

  local function drawCrosshair(ch, g, cx, cy)
    local i = barAt(ch, g, cx)
    if not i then return end
    local p = ch.p
    local x = snap(g.X(p.xs[i]))
    local y = snap(U.clamp(cy, g.py0, g.py1))
    D.segments({x, g.py0, x, g.py1, g.px0, y, g.px1, y}, col(P.white, 0.55, ch.alpha), 1)
    local fs = ch.fontSize
    local am = ch.alpha
    -- the value at the cursor on the price axis (price pane only)
    if y <= g.ppy1 then
      local v = g.lo + (g.ppy1 - y) / g.ky
      local h = fs + 6
      hudRect(g.px1, y - h / 2, g.x1, y + h / 2, col(P.well, 1, am))
      text(g.px1 + 6, y - h / 2 + 3, U.fmtNum(v, g.priceDec), P.white, fs, "left", am)
    end
    -- the readout strings are kept while the cursor stays on the same bar of the same data and geometry
    local ro = ch.lastReadout
    if not (ro and ro.i == i and ro.p == p and ro.g == g) then
      local info = CHART.barInfo(p, i)
      local lines, f = CHART.readoutLines(info)
      for _, fl in ipairs(g.flags) do
        if abs(fl.x - x) < 1 then lines[#lines + 1] = fl.label end
      end
      local w = 0
      for _, s in ipairs(lines) do w = max(w, measure(s, ch.fontSize)) end
      ro = {i = i, p = p, g = g, lines = lines, fields = f, up = (info.chg or 0) >= 0, w = w + 12}
      ch.lastReadout = ro
    end
    ch.readout = ro
    local lines = ro.lines
    local lh = fs + 3
    local w = ro.w
    local h = #lines * lh + 8
    -- the box sits in the top corner away from the cursor
    local bx = (cx - g.px0 < (g.px1 - g.px0) / 2) and (g.px1 - w - 6) or (g.px0 + 6)
    local by = g.py0 + 6
    if SKIN.nine then
      count(false)
      SKIN.nine("tooltip", bx, by, bx + w, by + h, {a = am})
    else
      hudRect(bx, by, bx + w, by + h, col(P.bg, 0.92, am))
    end
    for k, s in ipairs(lines) do
      local c = P.white
      if k == 1 then c = P.amber
      elseif k == 5 then c = ro.up and P.up or P.down end
      text(bx + 6, by + 4 + (k - 1) * lh, s, c, fs, "left", am)
    end
  end

  -- Draws the chart into (x0, y0)-(x1, y1) (window pixels). Call it from a draw callback every frame. opts:
  -- region (an input region id claimed over the plot, for wheel and drag), cursor (x, y override for tests), alpha.
  -- Returns the geometry table (plot rectangle, scale, labels) or nil when nothing could be drawn.
  function CHART.draw(ch, s, x0, y0, x1, y1, opts)
    stats.batched, stats.calls = 0, 0
    if not s then return nil end
    ch.alpha = opts and opts.alpha or ch.alpha or 1
    if (ch.pending or seriesChanged(ch, s)) then
      if buildsLeft <= 0 then
        ch.pending = true
        SKIN.redrawIn(0)
      else
        ch.pending = nil
        ch.p = prepare(s)
        ch.geo, ch.stale = nil, nil
      end
    end
    if not ch.p then
      stats.deferred = stats.deferred + 1
      SKIN.redrawIn(0)
      return nil
    end
    local fresh = geoFresh(ch, x0, y0, x1, y1)
    -- a drag in progress pans by the cursor's move since the last frame
    local cx, cy
    if opts and opts.cursor then cx, cy = opts.cursor[1], opts.cursor[2]
    elseif wum.input and wum.input.cursor then cx, cy = wum.input.cursor() end
    if ch.drag and ch.geo then
      if not cx then
        ch.drag = nil
      elseif cx ~= ch.drag.x then
        CHART.pan(ch, cx - ch.drag.x)
        ch.drag.x = cx
        fresh = geoFresh(ch, x0, y0, x1, y1)
      end
    end
    if not fresh or ch.pending then
      if buildsLeft > 0 and not ch.pending then
        buildsLeft = buildsLeft - 1
        ch.geo = build(ch, ch.p, x0, y0, x1, y1)
      else
        -- over this frame's allowance: keep the old picture, and forget the key so the next frame builds
        stats.deferred = stats.deferred + 1
        SKIN.redrawIn(0)
        ch.gk[1] = nil
        if not ch.geo then return nil end
      end
    end
    local g = ch.geo
    if g.empty then
      text((x0 + x1) / 2, (y0 + y1) / 2 - 8, ch.p.n == 0 and "No data" or "", P.off, ch.fontSize + 2, "center")
      return g
    end
    if opts and opts.region and ch.interactive and wum.input and wum.input.region then
      count(false)
      SKIN.inputRegion(opts.region, g.px0, g.py0, g.px1, g.py1, {cursor = "arrow"})
    end
    -- the screen: a dark well in an ink line, the data clipped inside the line
    if SKIN.nine then
      count(false)
      SKIN.nine("screen", g.px0, g.py0, g.px1, g.py1, {a = ch.alpha})
    end
    count(false)
    local e = g.edge or 0
    if SKIN.D.hudClip then SKIN.D.hudClip(g.px0 + e, g.py0 + e, g.px1 - e, g.py1 - e) end
    drawCached(g)
    if SKIN.D.hudClipEnd then SKIN.D.hudClipEnd() end
    count(false)
    drawAxes(ch, g)
    ch.readout = nil
    if ch.crosshair and cx and inPlot(g, cx, cy) then drawCrosshair(ch, g, cx, cy) end
    return g
  end

  ---------------------------------------------------------------- debug: demo series and a chart sheet
  -- Deterministic demo data for the in-game chart check (CHOAM.debugChart), never shown to players: a geometric random
  -- walk with a fixed seed on real NYSE trading days (weekends and the holiday table skipped).
  local function lcg(seed)
    local st = seed
    return function()
      st = (st * 1103515245 + 12345) % 2147483648
      return st / 2147483648
    end
  end

  -- kind "1Y": about 252 daily bars ending on the trading day before endUtc; "1D": 5-minute bars of the trading day of
  -- endUtc (or the last one before it), up to its close or endUtc. base: the first price.
  function CHART.demoSeries(kind, endUtc, base, seed)
    local rnd = lcg(seed or 20261126)
    local s = {key = "DEMO:" .. kind, sym = "DEMO", t = {}, o = {}, h = {}, l = {}, c = {}, v = {}, demo = true}
    local px = base or 120
    local function tradingDay(days)
      local y, m, d = U.civilFromDays(days)
      local wd = U.weekdayOfDays(days)
      return wd ~= 0 and wd ~= 6 and not U.NYSE_HOLIDAYS[fmt("%04d-%02d-%02d", y, m, d)], y, m, d
    end
    local endDays = U.nyTime(endUtc).days
    if kind == "1D" then
      s.interval = "5m"
      local days = endDays
      while not tradingDay(days) do days = days - 1 end
      local _, y, m, d = tradingDay(days)
      local open = U.nyToUtc(y, m, d, 9, 30, 0)
      if open > endUtc - 300 then   -- before the first bar of today's session: the last full session
        days = days - 1
        while not tradingDay(days) do days = days - 1 end
        _, y, m, d = tradingDay(days)
        open = U.nyToUtc(y, m, d, 9, 30, 0)
      end
      local early = U.NYSE_EARLY[fmt("%04d-%02d-%02d", y, m, d)]
      local close = open + (early and EARLY_LEN or DAY_LEN)
      local t = open
      while t < close and t <= endUtc - 300 do
        local o = px
        local c = o * (1 + (rnd() - 0.49) * 0.006)
        local hh = max(o, c) * (1 + rnd() * 0.002)
        local ll = min(o, c) * (1 - rnd() * 0.002)
        local n = #s.t + 1
        s.t[n], s.o[n], s.h[n], s.l[n], s.c[n] = t, o, hh, ll, c
        s.v[n] = floor(2e6 + rnd() * 3e6)
        px = c
        t = t + 300
      end
      s.prevClose = (base or 120) * 0.996
      return s
    end
    s.interval = "1d"
    local list = {}
    local days = endDays - 1
    while #list < 252 do
      if tradingDay(days) then list[#list + 1] = days end
      days = days - 1
    end
    for k = #list, 1, -1 do
      local y, m, d = U.civilFromDays(list[k])
      local t = U.nyToUtc(y, m, d, 9, 30, 0)
      local o = px * (1 + (rnd() - 0.5) * 0.01)
      local c = o * (1 + (rnd() - 0.47) * 0.045)
      local hh = max(o, c) * (1 + rnd() * 0.018)
      local ll = min(o, c) * (1 - rnd() * 0.018)
      local n = #s.t + 1
      s.t[n], s.o[n], s.h[n], s.l[n], s.c[n] = t, o, hh, ll, c
      s.v[n] = floor(1.2e8 + rnd() * 1.6e8)
      px = c
    end
    return s
  end

  -- CHOAM.debugChart(spec) (Debug hooks on): draws a sheet of demo charts at the hud stage until debugChart(false).
  -- spec: {charts = {{style, range = "1Y" | "1D", ma, bb, volume, events}, ...} (1 to 4, laid out 2x2), cursor = {x, y}
  -- (a fixed crosshair, else the real cursor), stage = "hud" | "screen", rect = {x0, y0, x1, y1}}. Returns a report:
  -- the plot rectangles, the readouts and the bar values under the crosshair, the stats and the Lua time per frame.
  local dbg = {on = false}
  CHART._dbg = dbg

  local function debugDraw()
    if not dbg.on then return end
    local c0 = os.clock()
    local W, H = 1920, 1080
    if wum.render and wum.render.windowSize then W, H = wum.render.windowSize() end
    local r = dbg.rect or {W * 0.04, H * 0.06, W * 0.96, H * 0.94}
    local n = #dbg.charts
    local cols = n > 1 and 2 or 1
    local rows = n > 2 and 2 or 1
    local cw, chh = (r[3] - r[1]) / cols, (r[4] - r[2]) / rows
    local batched, calls = 0, 0
    for k, d in ipairs(dbg.charts) do
      local cx0 = r[1] + ((k - 1) % cols) * cw
      local cy0 = r[2] + ((k - 1) // cols) * chh
      local x0, y0, x1, y1 = floor(cx0 + 6), floor(cy0 + 26), floor(cx0 + cw - 6), floor(cy0 + chh - 6)
      SKIN.D.hudRect(x0 - 4, y0 - 22, x1 + 4, y1 + 4, col(P.bg, 0.97), true)
      SKIN.D.hudText(x0 + 2, y0 - 19, d.title, col(P.amber), 14, {shadow = false})
      local cursor = d.cursor or (k == dbg.crossOn and dbg.cursor) or nil
      CHART.draw(d.ch, d.series, x0, y0, x1, y1, {region = "choam.dbg." .. k, cursor = cursor})
      batched, calls = batched + stats.batched, calls + stats.calls
      d.calls, d.batched = stats.calls, stats.batched
    end
    dbg.frames = dbg.frames + 1
    local ms = (os.clock() - c0) * 1000
    dbg.msSum = dbg.msSum + ms
    dbg.msMax = max(dbg.msMax, ms)
    dbg.batched, dbg.calls = batched, calls
  end

  -- CHOAM.debugChartView(k, "zoom", notches, px) / (k, "pan", dxPx) / (k, "reset"): the same calls the wheel and drag
  -- handlers make, for the in-game check (the automation has no wheel). Returns the visible bar range.
  function CHOAM.debugChartView(k, what, a, b)
    if not (CFG.get and CFG.get("debug")) then return nil, "turn on the Debug hooks setting first" end
    local d = dbg.charts and dbg.charts[k]
    if not d then return nil, "no chart " .. tostring(k) end
    if what == "zoom" then CHART.zoom(d.ch, a or 1, b)
    elseif what == "pan" then CHART.pan(d.ch, a or 0)
    else CHART.resetView(d.ch) end
    return true
  end

  function CHOAM.debugChart(spec)
    if not (CFG.get and CFG.get("debug")) then return nil, "turn on the Debug hooks setting first" end
    if spec == false then
      dbg.on = false
      return true
    end
    if spec == nil then
      if not dbg.charts then return nil, "no chart sheet" end
      local rep = {frames = dbg.frames, msAvg = dbg.frames > 0 and dbg.msSum / dbg.frames or nil, msMax = dbg.msMax,
        batched = dbg.batched, calls = dbg.calls, builds = stats.builds, prepares = stats.prepares, charts = {}}
      for k, d in ipairs(dbg.charts) do
        local g, ch = d.ch.geo, d.ch
        local c = {title = d.title, calls = d.calls, batched = d.batched, n = ch.p and ch.p.n, mode = ch.p and ch.p.mode,
          drag = ch.drag ~= nil, view = ch.view}
        if g and not g.empty then
          c.plot = {g.px0, g.py0, g.px1, g.py1}
          c.bodyW, c.barPx, c.candles, c.i0, c.i1 = g.bodyW, g.barPx, g.candles, g.i0, g.i1
          c.timeTicks = {}
          for _, t in ipairs(g.timeTicks) do c.timeTicks[#c.timeTicks + 1] = t.label end
          c.priceTicks = {}
          for _, t in ipairs(g.priceTicks) do c.priceTicks[#c.priceTicks + 1] = t.label end
        end
        if ch.readout then
          c.readout = ch.readout.lines
          -- the bar's own values, formatted independently of the readout (what HP prints for that day)
          local p, i = ch.p, ch.readout.i
          c.row = {date = U.nyFormat(p.t[i], "%Y-%m-%d %H:%M"), o = fmt("%.2f", p.o[i]), h = fmt("%.2f", p.h[i]),
            l = fmt("%.2f", p.l[i]), c = fmt("%.2f", p.c[i]), v = p.v[i],
            chg = i > 1 and fmt("%+.2f", p.c[i] - p.c[i - 1]) or nil}
        end
        rep.charts[k] = c
      end
      return rep
    end
    local now = os.time()
    dbg.charts = {}
    for k, cs in ipairs(spec.charts or {{style = "candle"}}) do
      if k > 4 then break end
      local range = cs.range or "1Y"
      local series = CHART.demoSeries(range, cs.endUtc or now, cs.base or 120, cs.seed)
      local ch = CHART.new{style = cs.style or (range == "1D" and "line" or "candle"), ma = cs.ma or
        (range == "1D" and {} or {50, 200}), bb = cs.bb, volume = cs.volume, events = cs.events,
        prevClose = range == "1D" and series.prevClose or nil, domain = range == "1D" and "session" or "data",
        fontSize = cs.fontSize or 12}
      if cs.view then ch.view = cs.view end
      dbg.charts[k] = {ch = ch, series = series, cursor = cs.cursor,
        title = cs.title or ("DEMO " .. range .. " " .. ch.style:upper() .. (range == "1D" and " GIP" or " GP"))}
    end
    dbg.cursor, dbg.crossOn, dbg.rect = spec.cursor, spec.crossOn or 1, spec.rect
    dbg.frames, dbg.msSum, dbg.msMax = 0, 0, 0
    if not dbg.handle then
      dbg.handle = wum.draw.on(spec.stage or "hud", U.guard("chart.debug", debugDraw))
      if wum.events and wum.events.on then
        wum.events.on("melange.input.wheel", function(e)
          if not (dbg.on and e and type(e.region) == "string") then return end
          local k = tonumber(e.region:match("^choam%.dbg%.(%d)$"))
          if k and dbg.charts[k] then CHART.onWheel(dbg.charts[k].ch, e) end
        end)
        wum.events.on("melange.input.mouse", function(e)
          if not (dbg.on and e) then return end
          for k, d in ipairs(dbg.charts) do
            if e.region == "choam.dbg." .. k or (not e.down and d.ch.drag) then CHART.onMouse(d.ch, e) end
          end
        end)
      end
    end
    dbg.on = true
    return true
  end
end
