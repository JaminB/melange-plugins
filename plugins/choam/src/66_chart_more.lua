-- CHART, the other kinds (src/66_chart_more.lua; choam.md section 8): everything that is not a price chart.
--   CHART.spark(key, values, x, y, w, h, opts)      a cached 48x16 sparkline (W, WEI, CMDTY, CRYPTO, the tape)
--   CHART.heat(o, h, x0, y0, x1, y1, opts)           a diverging red-black-green grid with a legend (FXC, IMAP)
--   CHART.squarify(values, x, y, w, h)               the squarified treemap layout of Bruls, Huizing and van Wijk
--   CHART.treemap(o, tm, ...)                         sectors and stocks by size, coloured by change (IMAP)
--   CHART.yield(o, yc, ...)                           a yield curve on a tenor axis, history dashed, spread table (GC)
--   CHART.bars(o, b, ...)                             grouped bars with negative values (FA, ECO)
--   CHART.steps(o, s, ...)                            a step chart for a funding timeline
--   CHART.comp(o, c, ...)                             up to 5 lines rebased to 100 (COMP)
--   CHART.scatter(o, s, ...)                          an RV scatter with a fit line
-- Every kind builds flat arrays once per (data, rev, rect, alpha, font, o.ver) and hands them to the batched calls of
-- Melange 0.18 each frame, like 65_chart.lua; a build takes a share of CHART.takeBuild's per-frame allowance.
-- Colour is never the only carrier: signs (+ and -), up and down triangles, dash patterns and marker shapes go with it.
-- Objects: local o = CHART.obj{fontSize = 11}; call CHART.touch(o) after changing its options.
do
  local floor, ceil, max, min, abs, sqrt, log = math.floor, math.ceil, math.max, math.min, math.abs, math.sqrt, math.log
  local fmt = string.format
  local P, D, col, text, measure = CHART.P, CHART.D, CHART.col, CHART.text, CHART.measure
  local stats = CHART.stats
  stats.sparkBuilds, stats.moreBuilds = 0, 0

  local GREEN, RED, NEUTRAL, DIM = 0x3CC84A, 0xEB4230, 0x1F5262, 0x123440
  local MON = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}
  -- distinct dash patterns {dash, gap} (a gap of 0 is solid): a line is told apart by pattern as well as by colour
  local DASH = {{1, 0}, {8, 4}, {2, 3}, {14, 4}, {5, 2}}
  local LINE_RGB = {P.amber, P.cyan, P.violet, P.yellow, P.white}
  local HIST_RGB = {0xC9DDE2, 0x9FBCC4, 0x7A9BA5}
  local HIST_DASH = {{6, 4}, {3, 3}, {10, 3}}

  ---------------------------------------------------------------- shared helpers
  local function mix(a, b, t)
    local ar, ag, ab = a >> 16, (a >> 8) & 255, a & 255
    local br, bg, bb = b >> 16, (b >> 8) & 255, b & 255
    return (floor(ar + (br - ar) * t + 0.5) << 16) | (floor(ag + (bg - ag) * t + 0.5) << 8) | floor(ab + (bb - ab) * t + 0.5)
  end
  -- The diverging scale: black at 0, red below, green above, full colour at |v| >= m (eased so small moves show).
  function CHART.divRgb(v, m)
    if not v or v ~= v or not m or not (m > 0) then return NEUTRAL end
    local t = min(1, abs(v) / m) ^ 0.75
    return mix(NEUTRAL, v >= 0 and GREEN or RED, t)
  end
  local divRgb = CHART.divRgb

  function CHART.obj(opts)
    local o = {fontSize = 11, ver = 0}
    for k, v in pairs(opts or {}) do o[k] = v end
    return o
  end
  function CHART.touch(o) o.ver = o.ver + 1 end

  local function run(ops)
    for i = 1, #ops do
      local o = ops[i]
      o[1](o[2], o[3], o[4], o[5], o[6], o[7], o[8], o[9])
    end
  end

  -- A glyph triangle (dir 1 up, -1 down) centred at cx, cy, half size s, appended to the flat vertex list gl.
  local function glyph(gl, cx, cy, s, dir, rgba)
    local n = #gl
    local v
    if dir > 0 then v = {cx, cy - s, rgba, cx - s, cy + s * 0.8, rgba, cx + s, cy + s * 0.8, rgba}
    else v = {cx - s, cy - s * 0.8, rgba, cx + s, cy - s * 0.8, rgba, cx, cy + s, rgba} end
    for i = 1, 9 do gl[n + i] = v[i] end
  end
  CHART.glyph = glyph

  -- "+1.23%" with a glyph before it: a triangle for the sign (none at zero). Returns the width used.
  local function signedText(ops, gl, x, y, s, v, fs, am, rgb, align, glyphRgb)
    local gs = max(3, floor(fs * 0.32))
    local w = measure(s, fs)
    local dir = v and v > 0 and 1 or v and v < 0 and -1 or 0
    local tot = dir ~= 0 and (2 * gs + 3 + w) or w
    local sx = align == "center" and (x - tot / 2) or align == "right" and (x - tot) or x
    if dir ~= 0 then
      glyph(gl, sx + gs, y + fs * 0.5, gs, dir, col(glyphRgb or rgb, 1, am))
      ops[#ops + 1] = {text, sx + 2 * gs + 3, y, s, rgb, fs, "left", am}
    else
      ops[#ops + 1] = {text, sx, y, s, rgb, fs, "left", am}
    end
    return tot
  end

  function CHART.fmtSigned(v, dec, unit)
    return U.fmtChg(v, dec or 2) .. (unit or "")
  end

  -- Dashes along a polyline (flat x, y list) appended to the flat segment list out.
  local function dashed(pts, dash, gap, out)
    if gap <= 0 then
      for i = 1, #pts - 3, 2 do
        local n = #out
        out[n + 1], out[n + 2], out[n + 3], out[n + 4] = pts[i], pts[i + 1], pts[i + 2], pts[i + 3]
      end
      return out
    end
    local on, rem = true, dash
    for i = 1, #pts - 3, 2 do
      local x0, y0, x1, y1 = pts[i], pts[i + 1], pts[i + 2], pts[i + 3]
      local dx, dy = x1 - x0, y1 - y0
      local len = sqrt(dx * dx + dy * dy)
      local pos = 0
      while pos < len - 1e-9 and #out < 16000 do
        local step = min(rem, len - pos)
        if on then
          local n = #out
          out[n + 1], out[n + 2] = x0 + dx * pos / len, y0 + dy * pos / len
          out[n + 3], out[n + 4] = x0 + dx * (pos + step) / len, y0 + dy * (pos + step) / len
        end
        pos, rem = pos + step, rem - step
        if rem <= 1e-9 then
          on = not on
          rem = on and dash or gap
        end
      end
    end
    return out
  end
  CHART.dashed = dashed

  -- Ticks on a date axis between unix seconds t0 and t1 (UTC days): {{t, label, major}}, at most maxN of them.
  function CHART.dateTicks(t0, t1, maxN)
    local d0, d1 = floor(t0 / 86400), floor(t1 / 86400)
    local span = max(1, d1 - d0)
    maxN = max(2, maxN or 6)
    local out = {}
    if span < 62 then
      local step = 28
      for _, s in ipairs({1, 2, 7, 14, 28}) do
        if span / s + 1 <= maxN then step = s break end
      end
      local d = ceil(d0 / step) * step
      while d <= d1 do
        local _, m, dd = U.civilFromDays(d)
        out[#out + 1] = {t = d * 86400, label = dd .. " " .. MON[m], major = dd == 1}
        d = d + step
      end
      return out
    end
    local step = 60
    for _, s in ipairs({1, 2, 3, 6, 12, 24, 60}) do
      if span / 30.44 / s + 1 <= maxN then step = s break end
    end
    local y, m = U.civilFromDays(d0)
    local mi = y * 12 + (m - 1)
    for k = mi, mi + ceil(span / 28) + 2 do
      if k % step == 0 then
        local yy, mm = k // 12, k % 12 + 1
        local d = U.daysFromCivil(yy, mm, 1)
        if d >= d0 and d <= d1 then
          local yearly = step >= 12 or mm == 1
          out[#out + 1] = {t = d * 86400, label = yearly and tostring(yy) or MON[mm], major = mm == 1}
        end
      end
    end
    return out
  end

  -- The shared draw path. weight is the share of this frame's build allowance; builder(o, data, x0, y0, x1, y1, am)
  -- returns the geometry {ops = clipped ops, top = unclipped ops, clip = {x0, y0, x1, y1}, ...}.
  local function draw(o, data, x0, y0, x1, y1, opts, weight, builder)
    stats.batched, stats.calls = 0, 0
    if not data then return nil end
    local am = opts and opts.alpha or 1
    local fs = o.fontSize
    local rev = data.rev
    if not (o.geo and o.data == data and o.rev == rev and o.x0 == x0 and o.y0 == y0 and o.x1 == x1 and o.y1 == y1
        and o.am == am and o.fs == fs and o.vv == o.ver) then
      if CHART.takeBuild(weight) then
        o.geo = builder(o, data, x0, y0, x1, y1, am)
        o.data, o.rev, o.x0, o.y0, o.x1, o.y1, o.am, o.fs, o.vv = data, rev, x0, y0, x1, y1, am, fs, o.ver
        stats.moreBuilds = stats.moreBuilds + 1
      elseif not o.geo then
        return nil
      end
    end
    local g = o.geo
    if opts and opts.region and wum.input and wum.input.region then
      SKIN.inputRegion(opts.region, x0, y0, x1, y1, {cursor = "arrow"})
    end
    -- a chart with a plot sits on the dark screen well, like the price chart
    if g.clip and g.px0 and SKIN.nine then
      local e = max(2, floor(fs * 0.3))
      SKIN.nine("screen", g.px0 - e, g.py0 - e, g.px1 + e, g.py1 + e, {a = am})
    end
    if g.clip and SKIN.D.hudClip then SKIN.D.hudClip(g.clip[1], g.clip[2], g.clip[3], g.clip[4]) end
    run(g.ops)
    if g.clip and SKIN.D.hudClipEnd then SKIN.D.hudClipEnd() end
    run(g.top)
    -- hover: a highlight and a tooltip for the cell, bar or point under the cursor
    local cx, cy
    if opts and opts.cursor then cx, cy = opts.cursor[1], opts.cursor[2]
    elseif wum.input and wum.input.cursor then cx, cy = wum.input.cursor() end
    o.hover = nil
    if g.hit and cx and cx >= x0 and cx <= x1 and cy >= y0 and cy <= y1 then
      local h = g.hit(cx, cy)
      if h then
        o.hover = h
        if not h.w then
          local w = 0
          for _, s in ipairs(h.lines) do w = max(w, (measure(s, fs))) end
          h.w = w + 12
        end
        local lh = fs + 3
        local bw, bh = h.w, #h.lines * lh + 8
        local bx, by = cx + 14, cy + 14
        if bx + bw > x1 then bx = cx - bw - 14 end
        if by + bh > y1 then by = cy - bh - 14 end
        local r = h.rect
        D.segments({r[1], r[2], r[3], r[2], r[3], r[2], r[3], r[4], r[3], r[4], r[1], r[4], r[1], r[4], r[1], r[2]},
          col(P.white, 0.9, am), 1.5)
        if SKIN.nine then
          SKIN.nine("tooltip", bx, by, bx + bw, by + bh, {a = am})
        else
          D.rects({bx, by, bx + bw, by + bh}, col(P.bg, 0.94, am), {outline = col(P.grid, 1, am), outlineWidth = 1})
        end
        for k, s in ipairs(h.lines) do
          text(bx + 6, by + 4 + (k - 1) * lh, s, k == 1 and P.amber or P.white, fs, "left", am)
        end
      end
    end
    return g
  end

  -- Right-side axis ticks and horizontal grid: segs for the grid, ops for the labels.
  local function yAxis(ops, segs, ticks, Y, px0, px1, fs, am, label)
    for _, v in ipairs(ticks) do
      local y = floor(Y(v)) + 0.5
      segs[#segs + 1], segs[#segs + 2], segs[#segs + 3], segs[#segs + 4] = px0, y, px1, y
      ops[#ops + 1] = {text, px1 + 6, y - fs / 2 - 1, label(v), P.off, fs, "left", am}
    end
  end

  ---------------------------------------------------------------- sparklines
  local SP, spN = {}, 0
  -- A sparkline of vals (a list of numbers, oldest first) at x, y, w x h (48 x 16): the line, its last point and a
  -- triangle at the right end that points up or down (last against opts.base, else against the first value). Cached
  -- per key; a build happens when the values, the position or the alpha change. Returns true when something was drawn.
  function CHART.spark(key, vals, x, y, w, h, opts)
    w, h = w or 48, h or 16
    local n = vals and #vals or 0
    if n < 2 then return false end
    local am = opts and opts.alpha or 1
    local base = opts and opts.base
    local rev = (opts and opts.rev) or vals.rev
    local e = SP[key]
    local first, last = vals[1], vals[n]
    if not (e and e.vals == vals and e.n == n and e.first == first and e.last == last and e.rev == rev and e.x == x
        and e.y == y and e.w == w and e.h == h and e.am == am and e.base == base) then
      if not CHART.takeBuild(0.02) then
        if not e then return false end
      else
        if not e then
          spN = spN + 1
          if spN > 600 then SP, spN = {}, 1 end
        end
        local lo, hi, a0
        for i = 1, n do
          local v = vals[i]
          if v and v == v then
            a0 = a0 or v
            if not lo or v < lo then lo = v end
            if not hi or v > hi then hi = v end
          end
        end
        if not a0 then return false end
        local lastV = vals[n]
        if not (lastV and lastV == lastV) then
          for i = n, 1, -1 do
            if vals[i] == vals[i] and vals[i] then lastV = vals[i] break end
          end
        end
        local lineW = w - 8
        local m = min(n, max(2, floor(lineW)))
        local pts = {}
        local prev = a0
        local span = hi - lo
        for k = 1, m do
          local i = 1 + floor((k - 1) * (n - 1) / (m - 1) + 0.5)
          local v = vals[i]
          if not (v and v == v) then v = prev end
          prev = v
          pts[#pts + 1] = x + (k - 1) / (m - 1) * lineW
          pts[#pts + 1] = span > 0 and (y + h - 1.5 - (v - lo) / span * (h - 3)) or (y + h / 2)
        end
        local ref = base or a0
        local dir = lastV > ref and 1 or lastV < ref and -1 or 0
        local rgb = (opts and opts.color) or (dir > 0 and P.up or dir < 0 and P.down or P.off)
        local ops, gl = {}, {}
        ops[1] = {D.polyline, pts, col(rgb, 1, am), 1.3}
        local lx, ly = pts[#pts - 1], pts[#pts]
        ops[2] = {D.rects, {lx - 1.5, ly - 1.5, lx + 1.5, ly + 1.5}, col(P.white, 1, am), nil}
        if dir ~= 0 then glyph(gl, x + w - 3, y + h / 2, 3, dir, col(rgb, 1, am)) end
        if #gl > 0 then ops[3] = {D.tris, gl} end
        e = {vals = vals, n = n, first = first, last = last, rev = rev, x = x, y = y, w = w, h = h, am = am,
          base = base, ops = ops, dir = dir}
        SP[key] = e
        stats.sparkBuilds = stats.sparkBuilds + 1
      end
    end
    stats.batched, stats.calls = 0, 0
    run(e.ops)
    return true, e.dir
  end
  function CHART.sparkClear() SP, spN = {}, 0 end

  ---------------------------------------------------------------- legend for the diverging scale
  local function legend(ops, gl, tris, cx, y, m, fs, am, unit, dec)
    local w, h = 150, 8
    local x0 = cx - w / 2
    local cl, cm, cr = col(RED, 1, am), col(NEUTRAL, 1, am), col(GREEN, 1, am)
    local xm, y1 = x0 + w / 2, y + h
    local v = {x0, y, cl, xm, y, cm, x0, y1, cl, xm, y, cm, xm, y1, cm, x0, y1, cl,
      xm, y, cm, x0 + w, y, cr, xm, y1, cm, x0 + w, y, cr, x0 + w, y1, cr, xm, y1, cm}
    for i = 1, #v do tris[#tris + 1] = v[i] end
    ops[#ops + 1] = {D.rects, {x0, y, x0 + w, y1}, 0, {outline = col(P.grid, 1, am), outlineWidth = 1}}
    local gs = max(3, floor(fs * 0.32))
    glyph(gl, x0 - 8 - gs, y + h / 2, gs, -1, col(P.down, 1, am))
    glyph(gl, x0 + w + 8 + gs, y + h / 2, gs, 1, col(P.up, 1, am))
    ops[#ops + 1] = {text, x0 - 2 * gs - 14, y - 2, "-" .. fmt("%g", m) .. (unit or ""), P.white, fs, "right", am}
    ops[#ops + 1] = {text, xm, y + h + 2, "0", P.white, fs, "center", am}
    ops[#ops + 1] = {text, x0 + w + 2 * gs + 14, y - 2, "+" .. fmt("%g", m) .. (unit or ""), P.white, fs, "left", am}
  end

  ---------------------------------------------------------------- heatmap
  -- h = {rows = {labels}, cols = {labels}, v = {[r] = {[c] = number or nil}}, max = scale (auto: the 1-2-5 step above
  -- the largest |v|), dec = 2, unit = "%", text = {[r] = {[c] = string}} optional, rev}. A nil cell (the diagonal of a
  -- cross matrix) is drawn dark and empty. Each cell shows its signed value with an up or down triangle.
  local function buildHeat(o, h, x0, y0, x1, y1, am)
    local fs = o.fontSize
    local nr, nc = #h.rows, #h.cols
    local unit, dec = h.unit or "%", h.dec or 2
    local m = h.max
    if not m then
      local a = 0
      for r = 1, nr do
        for c = 1, nc do
          local v = h.v[r] and h.v[r][c]
          if v and abs(v) > a then a = abs(v) end
        end
      end
      m = CHART.niceStep(max(a, 1e-9))
    end
    local lw = 0
    for r = 1, nr do lw = max(lw, (measure(h.rows[r], fs))) end
    lw = lw + 8
    local hdr = o.noHeader and 0 or fs + 6
    local legH = o.noLegend and 0 or fs + 16
    local gx0, gy0, gx1, gy1 = x0 + lw, y0 + hdr, x1, y1 - legH
    local cw, ch = (gx1 - gx0) / max(1, nc), (gy1 - gy0) / max(1, nr)
    local ops, top, gl, tris = {}, {}, {}, {}
    local rects, colors = {}, {}
    local cells = {}
    for r = 1, nr do
      top[#top + 1] = {text, x0 + 2, gy0 + (r - 0.5) * ch - fs / 2, h.rows[r], P.white, fs, "left", am}
      for c = 1, nc do
        local v = h.v[r] and h.v[r][c]
        local cx0, cy0 = gx0 + (c - 1) * cw, gy0 + (r - 1) * ch
        local n = #rects
        rects[n + 1], rects[n + 2], rects[n + 3], rects[n + 4] = cx0, cy0, cx0 + cw, cy0 + ch
        colors[#colors + 1] = col(v and divRgb(v, m) or DIM, 1, am)
        cells[#cells + 1] = {r = r, c = c, v = v}
        if v then
          local s = h.text and h.text[r] and h.text[r][c] or U.fmtChg(v, dec) .. unit
          local tw = measure(s, fs)
          if tw + 2 * max(3, floor(fs * 0.32)) + 8 > cw then
            s = U.fmtChg(v, dec)
            tw = measure(s, fs)
          end
          if tw + 4 <= cw and fs + 2 <= ch then
            signedText(top, gl, cx0 + cw / 2, cy0 + ch / 2 - fs / 2, s, v, fs, am, P.white,
              "center")
          elseif ch >= 8 and cw >= 8 then
            glyph(gl, cx0 + cw / 2, cy0 + ch / 2, 3, v >= 0 and 1 or -1, col(P.white, 1, am))
          end
        end
      end
    end
    for c = 1, nc do
      local s = h.cols[c]
      local fit = floor((cw - 2) / (fs * 0.6))
      if #s > fit then s = s:sub(1, max(1, fit)) end
      top[#top + 1] = {text, gx0 + (c - 0.5) * cw, y0 + 1, s, P.white, fs, "center", am}
    end
    ops[1] = {D.rects, rects, colors, {outline = col(P.black, 1, am), outlineWidth = 1}}
    if legH > 0 then legend(top, gl, tris, (gx0 + gx1) / 2, y1 - legH + 6, m, fs, am, unit, dec) end
    if #tris > 0 then top[#top + 1] = {D.tris, tris} end
    if #gl > 0 then top[#top + 1] = {D.tris, gl} end
    local g = {ops = ops, top = top, gx0 = gx0, gy0 = gy0, gx1 = gx1, gy1 = gy1, cw = cw, ch = ch, max = m, cells = cells}
    g.hit = function(px, py)
      if px < gx0 or px >= gx1 or py < gy0 or py >= gy1 then return nil end
      local c, r = floor((px - gx0) / cw) + 1, floor((py - gy0) / ch) + 1
      local v = h.v[r] and h.v[r][c]
      if not v then return nil end
      local cx0, cy0 = gx0 + (c - 1) * cw, gy0 + (r - 1) * ch
      return {r = r, c = c, v = v, rect = {cx0, cy0, cx0 + cw, cy0 + ch},
        lines = {h.rows[r] .. " / " .. h.cols[c], U.fmtChg(v, dec) .. unit .. (v > 0 and " up" or v < 0 and " down" or "")}}
    end
    return g
  end
  function CHART.heat(o, h, x0, y0, x1, y1, opts)
    return draw(o, h, x0, y0, x1, y1, opts, 0.5, buildHeat)
  end

  ---------------------------------------------------------------- squarified treemap
  -- vals: a list of numbers (non-positive and non-finite ones get no cell). Returns out[i] = {x0, y0, x1, y1} for the
  -- i-th value: areas are in proportion to the values, filling the rectangle x, y, w, h exactly.
  function CHART.squarify(vals, x, y, w, h)
    local idx, total = {}, 0
    for i = 1, #vals do
      local v = vals[i]
      if v and v == v and v > 0 and v < math.huge then
        idx[#idx + 1] = i
        total = total + v
      end
    end
    table.sort(idx, function(a, b)
      if vals[a] ~= vals[b] then return vals[a] > vals[b] end
      return a < b
    end)
    local out = {}
    local m = #idx
    if m == 0 or not (w > 0 and h > 0) then return out end
    local scale = w * h / total
    local rx, ry, rw, rh = x, y, w, h
    local i = 1
    while i <= m do
      local side = min(rw, rh)
      local s2 = side * side
      local a1 = vals[idx[i]] * scale
      local sum, j = a1, i
      local worst = max(s2 * a1 / (sum * sum), sum * sum / (s2 * a1))
      while j < m do
        local a = vals[idx[j + 1]] * scale
        local ns = sum + a
        local nw = max(s2 * a1 / (ns * ns), ns * ns / (s2 * a))
        if nw > worst then break end
        sum, j, worst = ns, j + 1, nw
      end
      if rw >= rh then
        local cw = j == m and rw or sum / rh
        local cy = ry
        for k = i, j do
          local hh = rh * (vals[idx[k]] * scale) / sum
          out[idx[k]] = {rx, cy, rx + cw, k == j and ry + rh or cy + hh}
          cy = cy + hh
        end
        rx, rw = rx + cw, rw - cw
      else
        local chh = j == m and rh or sum / rw
        local cx = rx
        for k = i, j do
          local ww = rw * (vals[idx[k]] * scale) / sum
          out[idx[k]] = {cx, ry, k == j and rx + rw or cx + ww, ry + chh}
          cx = cx + ww
        end
        ry, rh = ry + chh, rh - chh
      end
      i = j + 1
    end
    return out
  end

  local function itemValue(it)
    if it.children then
      local s = 0
      for _, c in ipairs(it.children) do
        if c.value and c.value > 0 then s = s + c.value end
      end
      return s
    end
    return it.value or 0
  end
  local function itemChg(it)
    if it.children then
      local s, w = 0, 0
      for _, c in ipairs(it.children) do
        if c.value and c.value > 0 and c.chg then
          s, w = s + c.value * c.chg, w + c.value
        end
      end
      return w > 0 and s / w or nil
    end
    return it.chg
  end

  -- tm = {items = {{label, value, chg, children = {{label, value, chg}, ...}}, ...}, max = 3 (full colour at +-3 %),
  -- dec = 2, unit = "%", rev}. Sectors (items with children) get a header with their weighted change; stocks get their
  -- label and signed change when the cell is big enough.
  local function buildTreemap(o, tm, x0, y0, x1, y1, am)
    local fs = o.fontSize
    local m = tm.max or 3
    local unit, dec = tm.unit or "%", tm.dec or 2
    local legH = o.noLegend and 0 or fs + 16
    local ay1 = y1 - legH
    local vals = {}
    for i, it in ipairs(tm.items) do vals[i] = itemValue(it) end
    local grect = CHART.squarify(vals, x0, y0, x1 - x0, ay1 - y0)
    local ops, top, gl, tris = {}, {}, {}, {}
    local grects, gcols = {}, {}
    local lrects, lcols = {}, {}
    local leaves, groups = {}, {}
    local function leafLabel(it, r, chg)
      local w, h = r[3] - r[1], r[4] - r[2]
      local cx, cy = (r[1] + r[3]) / 2, (r[2] + r[4]) / 2
      local lab = it.label or ""
      local size = min(18, floor(min(w / max(1, #lab * 0.62), h * 0.42)))
      if size < 9 or w < 16 then return end
      local tw = measure(lab, size)
      while tw > w - 3 and size > 9 do
        size = size - 1
        tw = measure(lab, size)
      end
      if tw > w - 3 then return end
      local s = chg and (U.fmtChg(chg, dec) .. unit)
      local two = s and h >= size * 2.3 + 4
      top[#top + 1] = {text, cx, two and (cy - size * 1.1) or (cy - size / 2), lab, P.white, size, "center", am}
      if two then
        local ps = max(9, size - 2)
        if measure(s, ps) + 2 * max(3, floor(ps * 0.32)) + 6 <= w then
          signedText(top, gl, cx, cy + size * 0.05, s, chg, ps, am, P.white, "center")
        else
          s = U.fmtChg(chg, dec)
          if measure(s, ps) + 8 <= w then signedText(top, gl, cx, cy + size * 0.05, s, chg, ps, am, P.white, "center") end
        end
      end
    end
    for gi, it in ipairs(tm.items) do
      local r = grect[gi]
      if r then
        if it.children then
          local gw, gh = r[3] - r[1], r[4] - r[2]
          local hdr = (gh >= 34 and gw >= 44) and (fs + 4) or 0
          local gchg = itemChg(it)
          local n = #grects
          grects[n + 1], grects[n + 2], grects[n + 3], grects[n + 4] = r[1], r[2], r[3], r[4]
          gcols[#gcols + 1] = col(P.well, 1, am)
          groups[#groups + 1] = {item = it, x0 = r[1], y0 = r[2], x1 = r[3], y1 = r[4], chg = gchg}
          if hdr > 0 then
            local label = it.label or ""
            local fit = floor((gw - 6) / (fs * 0.6))
            top[#top + 1] = {text, r[1] + 4, r[2] + 2, #label > fit and label:sub(1, max(1, fit)) or label, P.amber, fs,
              "left", am}
            if gchg then
              local s = U.fmtChg(gchg, dec) .. unit
              local lw = measure(label, fs)
              local sw = measure(s, fs) + 2 * max(3, floor(fs * 0.32)) + 3
              if lw + sw + 14 < gw then signedText(top, gl, r[3] - 4, r[2] + 2, s, gchg, fs, am, P.white, "right") end
            end
          end
          local cvals = {}
          for k, c in ipairs(it.children) do cvals[k] = c.value or 0 end
          local ix0, iy0, ix1, iy1 = r[1] + 1, r[2] + hdr + 1, r[3] - 1, r[4] - 1
          local crect = CHART.squarify(cvals, ix0, iy0, ix1 - ix0, iy1 - iy0)
          for k, c in ipairs(it.children) do
            local cr = crect[k]
            if cr then
              local nn = #lrects
              lrects[nn + 1], lrects[nn + 2], lrects[nn + 3], lrects[nn + 4] = cr[1], cr[2], cr[3], cr[4]
              lcols[#lcols + 1] = col(divRgb(c.chg, m), 1, am)
              leaves[#leaves + 1] = {item = c, group = it, x0 = cr[1], y0 = cr[2], x1 = cr[3], y1 = cr[4]}
              leafLabel(c, cr, c.chg)
            end
          end
        else
          local nn = #lrects
          lrects[nn + 1], lrects[nn + 2], lrects[nn + 3], lrects[nn + 4] = r[1], r[2], r[3], r[4]
          lcols[#lcols + 1] = col(divRgb(it.chg, m), 1, am)
          leaves[#leaves + 1] = {item = it, x0 = r[1], y0 = r[2], x1 = r[3], y1 = r[4]}
          leafLabel(it, r, it.chg)
        end
      end
    end
    if #grects > 0 then ops[#ops + 1] = {D.rects, grects, gcols, {outline = col(P.black, 1, am), outlineWidth = 2}} end
    if #lrects > 0 then ops[#ops + 1] = {D.rects, lrects, lcols, {outline = col(P.black, 1, am), outlineWidth = 1}} end
    if legH > 0 then legend(top, gl, tris, (x0 + x1) / 2, y1 - legH + 6, m, fs, am, unit, dec) end
    if #tris > 0 then top[#top + 1] = {D.tris, tris} end
    if #gl > 0 then top[#top + 1] = {D.tris, gl} end
    local g = {ops = ops, top = top, leaves = leaves, groups = groups, max = m, rect = {x0, y0, x1, ay1}}
    g.hit = function(px, py)
      for k = 1, #leaves do
        local l = leaves[k]
        if px >= l.x0 and px < l.x1 and py >= l.y0 and py < l.y1 then
          local c = l.item
          if not l.lines then
            l.lines = {c.name and (c.label .. "  " .. c.name) or c.label or "?",
              (c.value and ("Size " .. U.fmtCompact(c.value)) or "") .. (l.group and ("  " .. (l.group.label or "")) or ""),
              c.chg and (U.fmtChg(c.chg, dec) .. unit .. (c.chg > 0 and " up" or c.chg < 0 and " down" or "")) or "no change data"}
          end
          return {item = c, group = l.group, rect = {l.x0, l.y0, l.x1, l.y1}, lines = l.lines, w = l.w}
        end
      end
      return nil
    end
    return g
  end
  function CHART.treemap(o, tm, x0, y0, x1, y1, opts)
    return draw(o, tm, x0, y0, x1, y1, opts, 1, buildTreemap)
  end

  ---------------------------------------------------------------- yield curve
  CHART.TENORS = {1, 2, 3, 4, 6, 12, 24, 36, 60, 84, 120, 240, 360}   -- months: the US Treasury par curve
  function CHART.tenorLabel(mo)
    if mo < 12 then return fmt("%dM", mo) end
    return fmt("%dY", mo / 12)
  end
  -- 0..1 along the tenor axis: log(1 + months), so the short end gets room.
  function CHART.tenorFrac(mo, m0, m1)
    return (log(1 + mo) - log(1 + m0)) / (log(1 + m1) - log(1 + m0))
  end
  local function tenorIndex(tenors, mo)
    for i, t in ipairs(tenors) do
      if t == mo then return i end
    end
  end
  -- Spreads in basis points of one curve (y by tenor index): 2s10s = 10Y - 2Y, 3m10y = 10Y - 3M. nil when missing.
  function CHART.spreads(y, tenors)
    tenors = tenors or CHART.TENORS
    local i2, i10, i3 = tenorIndex(tenors, 24), tenorIndex(tenors, 120), tenorIndex(tenors, 3)
    local y10 = i10 and y[i10]
    local s1 = y10 and i2 and y[i2] and (y10 - y[i2]) * 100
    local s2 = y10 and i3 and y[i3] and (y10 - y[i3]) * 100
    return s1, s2
  end

  -- yc = {tenors = months (default CHART.TENORS), curves = {{label, y = {yield % by tenor index}}, ...}} where the
  -- first curve is today (amber, solid) and up to 3 more are history (grey, dashed, a different dash each), dec = 2.
  local function buildYield(o, yc, x0, y0, x1, y1, am)
    local fs = o.fontSize
    local tenors = yc.tenors or CHART.TENORS
    local nt = #tenors
    local curves = {}
    for i = 1, min(4, #yc.curves) do curves[i] = yc.curves[i] end
    local dec = yc.dec or 2
    local rowH = fs + 5
    local tableH = o.noTable and 0 or rowH * 3 + 4
    local legendH = fs + 8
    local px0, px1 = x0 + 4, x1 - 40
    local py0, py1 = y0 + legendH, y1 - tableH - (fs + 8)
    local lo, hi
    for _, c in ipairs(curves) do
      for i = 1, nt do
        local v = c.y[i]
        if v and v == v then
          lo = lo and min(lo, v) or v
          hi = hi and max(hi, v) or v
        end
      end
    end
    local ops, top, gl = {}, {}, {}
    local g = {ops = ops, top = top, clip = {px0, py0, px1, py1}, px0 = px0, py0 = py0, px1 = px1, py1 = py1, xs = {}}
    if not lo then
      top[1] = {text, (x0 + x1) / 2, (y0 + y1) / 2 - 8, "No data", P.off, fs + 2, "center", am}
      return g
    end
    local pad = max((hi - lo) * 0.12, 0.05)
    lo, hi = lo - pad, hi + pad
    local ph = py1 - py0
    local function Y(v) return py1 - (v - lo) / (hi - lo) * ph end
    local ix0, ix1 = px0 + 12, px1 - 12
    local m0, m1 = tenors[1], tenors[nt]
    local X = {}
    for i = 1, nt do X[i] = ix0 + CHART.tenorFrac(tenors[i], m0, m1) * (ix1 - ix0) end
    g.xs = X
    g.Y = Y
    local segs = {}
    local ticks = CHART.ticks(lo, hi, 5)
    yAxis(top, segs, ticks.ticks, Y, px0, px1, fs, am, function(v) return fmt("%." .. max(1, ticks.dec) .. "f", v) end)
    for i = 1, nt do segs[#segs + 1], segs[#segs + 2], segs[#segs + 3], segs[#segs + 4] = floor(X[i]) + 0.5, py0, floor(X[i]) + 0.5, py1 end
    ops[#ops + 1] = {D.segments, segs, col(P.grid, 0.8, am), 1}
    -- tenor labels, skipping any that would touch the previous one
    local lastRight = -1e9
    for i = 1, nt do
      local s = CHART.tenorLabel(tenors[i])
      local w = measure(s, fs)
      if X[i] - w / 2 > lastRight + 4 then
        top[#top + 1] = {text, X[i], py1 + 4, s, P.white, fs, "center", am}
        lastRight = X[i] + w / 2
      end
    end
    -- history first (dashed grey), today last on top
    for ci = #curves, 1, -1 do
      local c = curves[ci]
      local pts = {}
      for i = 1, nt do
        local v = c.y[i]
        if v and v == v then
          pts[#pts + 1] = X[i]
          pts[#pts + 1] = Y(v)
        end
      end
      if #pts >= 4 then
        if ci == 1 then
          ops[#ops + 1] = {D.polyline, pts, col(P.amber, 1, am), 2, {outline = col(P.black, 0.85, am), outlineWidth = 1.5}}
          local mk = {}
          for k = 1, #pts - 1, 2 do
            mk[#mk + 1], mk[#mk + 2], mk[#mk + 3], mk[#mk + 4] = pts[k] - 2.5, pts[k + 1] - 2.5, pts[k] + 2.5, pts[k + 1] + 2.5
          end
          ops[#ops + 1] = {D.rects, mk, col(P.amber, 1, am), {outline = col(P.black, 1, am), outlineWidth = 1}}
        else
          local dd = HIST_DASH[ci - 1]
          ops[#ops + 1] = {D.segments, dashed(pts, dd[1], dd[2], {}), col(HIST_RGB[ci - 1], 1, am), 1.5}
        end
      end
    end
    -- today's values at 3M, 2Y, 10Y and 30Y
    local today = curves[1].y
    for _, mo in ipairs({3, 24, 120, 360}) do
      local i = tenorIndex(tenors, mo)
      if i and today[i] then
        local s = fmt("%." .. dec .. "f", today[i])
        top[#top + 1] = {text, X[i], Y(today[i]) - fs - 6, s, P.amber, fs, "center", am}
      end
    end
    -- legend row: a sample of each line's dash pattern and its label
    local lx = x0 + 4
    for ci, c in ipairs(curves) do
      local dd = ci == 1 and DASH[1] or HIST_DASH[ci - 1]
      local rgb = ci == 1 and P.amber or HIST_RGB[ci - 1]
      local ly = y0 + legendH / 2 - 1
      top[#top + 1] = {D.segments, dashed({lx, ly, lx + 26, ly}, dd[1], dd[2], {}), col(rgb, 1, am), ci == 1 and 2 or 1.5}
      top[#top + 1] = {text, lx + 31, y0 + 1, c.label or "", ci == 1 and P.amber or P.white, fs, "left", am}
      lx = lx + 31 + measure(c.label or "", fs) + 16
    end
    -- the spread table: 2s10s and 3m10y in basis points for every curve, with a sign, a triangle and INV when inverted
    if tableH > 0 then
      local ty = y1 - tableH + 2
      local labW = measure("3m10y", fs) + 12
      local colW = (px1 - px0 - labW) / #curves
      top[#top + 1] = {text, px0, ty, "Spread", P.off, fs, "left", am}
      for ci, c in ipairs(curves) do
        top[#top + 1] = {text, px0 + labW + (ci - 0.5) * colW, ty, c.label or "", ci == 1 and P.amber or P.off, fs, "center", am}
      end
      local s1, s2 = {}, {}
      g.spreads = {}
      for ci, c in ipairs(curves) do
        s1[ci], s2[ci] = CHART.spreads(c.y, tenors)
        g.spreads[ci] = {s2s10s = s1[ci], s3m10y = s2[ci]}
      end
      for ri, row in ipairs({{"2s10s", s1}, {"3m10y", s2}}) do
        local ry = ty + ri * rowH
        top[#top + 1] = {text, px0, ry, row[1], P.white, fs, "left", am}
        for ci = 1, #curves do
          local v = row[2][ci]
          local cx = px0 + labW + (ci - 0.5) * colW
          if v then
            local s = fmt("%+.0f bp", v)
            if v < 0 then s = s .. " INV" end
            signedText(top, gl, cx, ry, s, v, fs, am, v < 0 and P.down or P.up, "center")
          else
            top[#top + 1] = {text, cx, ry, "-", P.off, fs, "center", am}
          end
        end
      end
    end
    if #gl > 0 then top[#top + 1] = {D.tris, gl} end
    return g
  end
  function CHART.yield(o, yc, x0, y0, x1, y1, opts)
    return draw(o, yc, x0, y0, x1, y1, opts, 0.5, buildYield)
  end

  ---------------------------------------------------------------- bars
  -- b = {labels = {category labels}, series = {{name, v = {numbers, nil allowed}, color = rgb, style = "outline"}, ...},
  -- signColor (default: true for one series), fmt = function(v) -> string, rev}. Zero is always on the scale and
  -- negative values hang below it: a solid series draws its negative bars hollow with a minus sign and a down triangle.
  local function buildBars(o, b, x0, y0, x1, y1, am)
    local fs = o.fontSize
    local nc, ns = #b.labels, #b.series
    local fv = b.fmt or U.fmtCompact
    local lo, hi = 0, 0
    for _, s in ipairs(b.series) do
      for i = 1, nc do
        local v = s.v[i]
        if v and v == v then
          lo, hi = min(lo, v), max(hi, v)
        end
      end
    end
    if hi == lo then hi = 1 end
    local ticks = CHART.ticks(lo, hi, 5)
    local ops, top, gl = {}, {}, {}
    local lw = 0
    for _, v in ipairs(ticks.ticks) do lw = max(lw, (measure(fv(v), fs))) end
    local legH = ns > 1 and (fs + 8) or 0
    local px0, px1 = x0 + 4, x1 - lw - 12
    local py0, py1 = y0 + legH + fs + 6, y1 - fs - 8
    local span = hi - lo
    local ph = py1 - py0
    -- headroom: value labels sit outside the bars
    local function Y(v) return py1 - fs - 4 - (v - lo) / span * (ph - 2 * (fs + 4)) end
    local g = {ops = ops, top = top, clip = {px0, py0 - fs - 6, px1, py1 + 1}, px0 = px0, py0 = py0, px1 = px1, py1 = py1,
      Y = Y, bars = {}, lo = lo, hi = hi}
    local segs = {}
    yAxis(top, segs, ticks.ticks, Y, px0, px1, fs, am, fv)
    ops[#ops + 1] = {D.segments, segs, col(P.grid, 0.8, am), 1}
    local y0z = floor(Y(0)) + 0.5
    if lo < 0 then ops[#ops + 1] = {D.segments, {px0, y0z, px1, y0z}, col(P.white, 0.7, am), 1} end
    local slot = (px1 - px0) / max(1, nc)
    local gw = slot * 0.72
    local bw = gw / max(1, ns)
    local signColor = b.signColor
    if signColor == nil then signColor = ns == 1 end
    for si, s in ipairs(b.series) do
      local rgb = s.color or LINE_RGB[si] or P.white
      local solid, sc, hollow = {}, {}, {}
      for i = 1, nc do
        local v = s.v[i]
        if v and v == v then
          local bx = px0 + (i - 1) * slot + (slot - gw) / 2 + (si - 1) * bw
          local bx1 = bx + max(1, bw - (bw > 4 and 1 or 0))
          local ya, yb = Y(max(v, 0)), Y(min(v, 0))
          if yb - ya < 1 then yb = ya + 1 end
          local c = signColor and (v >= 0 and P.up or P.down) or rgb
          g.bars[#g.bars + 1] = {si = si, i = i, v = v, x0 = bx, y0 = ya, x1 = bx1, y1 = yb}
          if s.style == "outline" then
            hollow[#hollow + 1] = {bx, ya, bx1, yb, c}
          elseif v < 0 then
            hollow[#hollow + 1] = {bx, ya, bx1, yb, c}
          else
            local n = #solid
            solid[n + 1], solid[n + 2], solid[n + 3], solid[n + 4] = bx, ya, bx1, yb
            sc[#sc + 1] = col(c, 1, am)
          end
          local str = fv(v)
          local sw = measure(str, fs)
          local gs = max(3, floor(fs * 0.32))
          local withGlyph = v < 0 or signColor
          local need = sw + (withGlyph and 2 * gs + 3 or 0)
          if need <= slot / ns * 1.15 or i == nc then
            local ly = v >= 0 and (Y(v) - fs - 3) or (Y(v) + 3)
            signedText(top, gl, bx + (bx1 - bx) / 2, ly, str, withGlyph and v or 0, fs, am, v < 0 and P.down or P.white,
              "center", v >= 0 and P.up or P.down)
          end
        end
      end
      if #solid > 0 then ops[#ops + 1] = {D.rects, solid, sc, {outline = col(P.black, 0.7, am), outlineWidth = 1}} end
      -- hollow bars (negative values, previous-period series): a faint fill and a full-colour outline, one call per colour
      local byColor = {}
      local order = {}
      for _, hb in ipairs(hollow) do
        local e = byColor[hb[5]]
        if not e then
          e = {}
          byColor[hb[5]] = e
          order[#order + 1] = hb[5]
        end
        local n = #e
        e[n + 1], e[n + 2], e[n + 3], e[n + 4] = hb[1], hb[2], hb[3], hb[4]
      end
      for _, c in ipairs(order) do
        ops[#ops + 1] = {D.rects, byColor[c], col(c, 0.22, am), {outline = col(c, 1, am), outlineWidth = 1.5}}
      end
      -- legend
      if ns > 1 then
        local lx = x0 + 4
        for k = 1, si - 1 do lx = lx + 14 + measure(b.series[k].name or "", fs) + 14 end
        top[#top + 1] = {D.rects, {lx, y0 + 3, lx + 10, y0 + 3 + fs - 2}, s.style == "outline" and col(rgb, 0.22, am) or col(rgb, 1, am),
          {outline = col(rgb, 1, am), outlineWidth = 1.5}}
        top[#top + 1] = {text, lx + 14, y0 + 1, s.name or "", P.white, fs, "left", am}
      end
    end
    local lastRight = -1e9
    for i = 1, nc do
      local s = b.labels[i]
      local w = measure(s, fs)
      local cx = px0 + (i - 0.5) * slot
      if cx - w / 2 > lastRight + 4 then
        top[#top + 1] = {text, cx, py1 + 3, s, P.white, fs, "center", am}
        lastRight = cx + w / 2
      end
    end
    if #gl > 0 then top[#top + 1] = {D.tris, gl} end
    g.hit = function(px, py)
      for k = 1, #g.bars do
        local r = g.bars[k]
        if px >= px0 + (r.i - 1) * slot and px < px0 + r.i * slot then
          if px >= r.x0 - 1 and px <= r.x1 + 1 then
            return {bar = r, rect = {r.x0, r.y0, r.x1, r.y1},
              lines = {b.labels[r.i], (b.series[r.si].name or "") .. "  " .. fv(r.v)}}
          end
        end
      end
      return nil
    end
    return g
  end
  function CHART.bars(o, b, x0, y0, x1, y1, opts)
    return draw(o, b, x0, y0, x1, y1, opts, 0.5, buildBars)
  end

  ---------------------------------------------------------------- step chart (funding timeline)
  -- s = {t = {unix s}, v = {the running total after each event}, labels = {name of each event}, unit = "$", rev,
  -- tEnd = right edge}. The line holds its value until the next event; each event gets a marker, its name and its
  -- signed change with a triangle.
  local function buildSteps(o, s, x0, y0, x1, y1, am)
    local fs = o.fontSize
    local n = #s.t
    local fv = s.fmt or U.fmtCompact
    local ops, top, gl = {}, {}, {}
    local g = {ops = ops, top = top}
    if n == 0 then
      top[1] = {text, (x0 + x1) / 2, (y0 + y1) / 2 - 8, "No data", P.off, fs + 2, "center", am}
      return g
    end
    local vmax = 0
    for i = 1, n do vmax = max(vmax, s.v[i]) end
    if vmax <= 0 then vmax = 1 end
    local tEnd = s.tEnd or (s.t[n] + max((s.t[n] - s.t[1]) * 0.1, 86400 * 90))
    local tA = s.t[1] - (tEnd - s.t[1]) * 0.03
    local top0 = vmax * 1.25
    local ticks = CHART.ticks(0, top0, 5)
    local lw = 0
    for _, v in ipairs(ticks.ticks) do lw = max(lw, (measure((s.unit or "") .. fv(v), fs))) end
    local px0, px1 = x0 + 4, x1 - lw - 12
    local py0, py1 = y0 + 4, y1 - fs - 8
    local function X(t) return px0 + (t - tA) / (tEnd - tA) * (px1 - px0) end
    local function Y(v) return py1 - v / top0 * (py1 - py0) end
    g.px0, g.py0, g.px1, g.py1, g.X, g.Y = px0, py0, px1, py1, X, Y
    g.clip = {px0, py0, px1, py1 + 1}
    local segs = {}
    yAxis(top, segs, ticks.ticks, Y, px0, px1, fs, am, function(v) return (s.unit or "") .. fv(v) end)
    ops[#ops + 1] = {D.segments, segs, col(P.grid, 0.8, am), 1}
    local dt = CHART.dateTicks(tA, tEnd, max(2, floor((px1 - px0) / 70)))
    local vs = {}
    for _, k in ipairs(dt) do
      local x = floor(X(k.t)) + 0.5
      vs[#vs + 1], vs[#vs + 2], vs[#vs + 3], vs[#vs + 4] = x, py0, x, py1
      top[#top + 1] = {text, x, py1 + 4, k.label, k.major and P.white or P.off, fs, "center", am}
    end
    ops[#ops + 1] = {D.segments, vs, col(P.grid, 0.5, am), 1}
    -- the fill under each step, the stepped line, the markers
    local fills, pts = {}, {X(s.t[1]), Y(0)}
    for i = 1, n do
      local xa = X(s.t[i])
      local xb = X(i < n and s.t[i + 1] or tEnd)
      local fn = #fills
      fills[fn + 1], fills[fn + 2], fills[fn + 3], fills[fn + 4] = xa, Y(s.v[i]), xb, Y(0)
      if i > 1 then
        pts[#pts + 1], pts[#pts + 2] = xa, Y(s.v[i - 1])
      end
      pts[#pts + 1], pts[#pts + 2] = xa, Y(s.v[i])
    end
    pts[#pts + 1], pts[#pts + 2] = X(tEnd), Y(s.v[n])
    ops[#ops + 1] = {D.rects, fills, col(P.amber, 0.14, am)}
    ops[#ops + 1] = {D.polyline, pts, col(P.amber, 1, am), 2, {outline = col(P.black, 0.85, am), outlineWidth = 1.5}}
    local mk = {}
    g.events = {}
    local lanes = {-1e9, -1e9}
    for i = 1, n do
      local mx, my = X(s.t[i]), Y(s.v[i])
      mk[#mk + 1], mk[#mk + 2], mk[#mk + 3], mk[#mk + 4] = mx - 3, my - 3, mx + 3, my + 3
      g.events[i] = {x = mx, y = my}
    end
    ops[#ops + 1] = {D.rects, mk, col(P.white, 1, am), {outline = col(P.black, 1, am), outlineWidth = 1}}
    for i = 1, n do
      local mx, my = X(s.t[i]), Y(s.v[i])
      local lab = s.labels and s.labels[i] or ""
      local delta = s.v[i] - (i > 1 and s.v[i - 1] or 0)
      local ds = (s.unit or "") .. U.fmtCompact(abs(delta))
      ds = (delta < 0 and "-" or "+") .. ds
      local w = max(measure(lab, fs), measure(ds, fs) + 2 * max(3, floor(fs * 0.32)) + 3) + 6
      local lane
      for l = 1, 2 do
        if mx - w / 2 > lanes[l] then lane = l break end
      end
      if lane then
        lanes[lane] = mx + w / 2
        local ly = my - 2 * (fs + 3) - 6 - (lane - 1) * (2 * fs + 8)
        if ly < py0 then ly = py0 end
        local cx = U.clamp(mx, px0 + w / 2, px1 - w / 2)
        top[#top + 1] = {text, cx, ly, lab, P.white, fs, "center", am}
        signedText(top, gl, cx, ly + fs + 2, ds, delta, fs, am, delta < 0 and P.down or P.up, "center")
      end
    end
    if #gl > 0 then top[#top + 1] = {D.tris, gl} end
    return g
  end
  function CHART.steps(o, s, x0, y0, x1, y1, opts)
    return draw(o, s, x0, y0, x1, y1, opts, 0.3, buildSteps)
  end

  ---------------------------------------------------------------- comparison rebased to 100
  local function firstAtOrAfter(ts, t)
    local lo, hi = 1, #ts + 1
    while lo < hi do
      local mid = (lo + hi) // 2
      if ts[mid] >= t then hi = mid else lo = mid + 1 end
    end
    return lo
  end
  -- Returns the rebased values of one series from tStart: ts (the times kept) and ys (close / base * 100).
  function CHART.rebase(sr, tStart)
    local i0 = firstAtOrAfter(sr.t, tStart)
    local ts, ys = {}, {}
    local base
    for i = i0, #sr.t do
      local v = sr.c[i]
      if v and v == v and v ~= 0 then
        base = base or v
        ts[#ts + 1], ys[#ys + 1] = sr.t[i], v / base * 100
      end
    end
    return ts, ys
  end

  -- c = {series = {{label, t = {unix s}, c = {closes}}, ...} (the first 5), from = unix s (optional), rev}. Every line
  -- starts at 100 on the latest first date of all series (or c.from). Lines differ by colour AND dash pattern, and the
  -- right gutter lists each last value with its signed change and a triangle.
  local function buildComp(o, c, x0, y0, x1, y1, am)
    local fs = o.fontSize
    local ns = min(5, #c.series)
    local ops, top, gl = {}, {}, {}
    local g = {ops = ops, top = top, lines = {}}
    local tStart = c.from or -math.huge
    local tEnd = -math.huge
    for i = 1, ns do
      local sr = c.series[i]
      if #sr.t > 0 then
        tStart = max(tStart, sr.t[1])
        tEnd = max(tEnd, sr.t[#sr.t])
      end
    end
    if ns == 0 or tEnd == -math.huge or not (tEnd > tStart) then
      top[1] = {text, (x0 + x1) / 2, (y0 + y1) / 2 - 8, "No data", P.off, fs + 2, "center", am}
      return g
    end
    local data = {}
    local lo, hi = 100, 100
    for i = 1, ns do
      local ts, ys = CHART.rebase(c.series[i], tStart)
      data[i] = {ts, ys}
      for _, v in ipairs(ys) do
        lo, hi = min(lo, v), max(hi, v)
      end
    end
    local gut = 0
    local endTxt = {}
    for i = 1, ns do
      local ys = data[i][2]
      local pct = #ys > 0 and ys[#ys] - 100 or nil
      endTxt[i] = pct and U.fmtChg(pct, 1) .. "%" or "-"
      local w = measure(c.series[i].label or "", fs) + measure(endTxt[i], fs) + 2 * max(3, floor(fs * 0.32)) + 36
      gut = max(gut, w)
    end
    local lw = 0
    local pad = (hi - lo) * 0.06
    lo, hi = lo - pad, hi + pad
    local ticks = CHART.ticks(lo, hi, 6)
    for _, v in ipairs(ticks.ticks) do lw = max(lw, (measure(fmt("%.0f", v), fs))) end
    local px0 = x0 + 4
    local px1 = x1 - gut - lw - 10
    local py0, py1 = y0 + 4, y1 - fs - 8
    local function X(t) return px0 + (t - tStart) / (tEnd - tStart) * (px1 - px0) end
    local function Y(v) return py1 - (v - lo) / (hi - lo) * (py1 - py0) end
    g.px0, g.py0, g.px1, g.py1, g.X, g.Y, g.tStart, g.tEnd = px0, py0, px1, py1, X, Y, tStart, tEnd
    g.clip = {px0, py0, px1, py1 + 1}
    local segs = {}
    for _, v in ipairs(ticks.ticks) do
      local y = floor(Y(v)) + 0.5
      segs[#segs + 1], segs[#segs + 2], segs[#segs + 3], segs[#segs + 4] = px0, y, px1, y
      top[#top + 1] = {text, px1 + 6, y - fs / 2 - 1, fmt("%.0f", v), P.off, fs, "left", am}
    end
    ops[#ops + 1] = {D.segments, segs, col(P.grid, 0.8, am), 1}
    local vs = {}
    for _, k in ipairs(CHART.dateTicks(tStart, tEnd, max(2, floor((px1 - px0) / 70)))) do
      local x = floor(X(k.t)) + 0.5
      vs[#vs + 1], vs[#vs + 2], vs[#vs + 3], vs[#vs + 4] = x, py0, x, py1
      top[#top + 1] = {text, x, py1 + 4, k.label, k.major and P.white or P.off, fs, "center", am}
    end
    ops[#ops + 1] = {D.segments, vs, col(P.grid, 0.5, am), 1}
    -- the 100 line
    local y100 = floor(Y(100)) + 0.5
    ops[#ops + 1] = {D.segments, dashed({px0, y100, px1, y100}, 4, 4, {}), col(P.white, 0.6, am), 1}
    local ends = {}
    for i = ns, 1, -1 do
      local ts, ys = data[i][1], data[i][2]
      local cnt = #ys
      if cnt >= 1 then
        local stride = max(1, ceil(cnt / max(1, px1 - px0)))
        local pts = {}
        for k = 1, cnt, stride do
          pts[#pts + 1], pts[#pts + 2] = X(ts[k]), Y(ys[k])
        end
        if (cnt - 1) % stride ~= 0 then pts[#pts + 1], pts[#pts + 2] = X(ts[cnt]), Y(ys[cnt]) end
        local rgb = LINE_RGB[i]
        local dd = DASH[i]
        if #pts >= 4 then
          if dd[2] == 0 then
            ops[#ops + 1] = {D.polyline, pts, col(rgb, 1, am), 2.2, {outline = col(P.black, 0.85, am), outlineWidth = 1.5}}
          else
            ops[#ops + 1] = {D.segments, dashed(pts, dd[1], dd[2], {}), col(rgb, 1, am), 1.8}
          end
        end
        ends[#ends + 1] = {i = i, y = Y(ys[cnt]), pct = ys[cnt] - 100, ys = ys}
        g.lines[i] = {label = c.series[i].label, last = ys[cnt], pct = ys[cnt] - 100, n = cnt, color = rgb, dash = dd}
      end
    end
    -- the gutter: sorted by height and pushed apart so the labels do not overlap
    table.sort(ends, function(a, b) return a.y < b.y end)
    local lh = fs + 4
    local prev = -1e9
    for _, e in ipairs(ends) do
      local ly = max(e.y, prev + lh, py0 + lh / 2)
      e.ly = ly
      prev = ly
    end
    for k = #ends, 1, -1 do
      local e = ends[k]
      local lim = (ends[k + 1] and ends[k + 1].ly - lh or py1 + lh)
      if e.ly > lim then e.ly = lim end
    end
    local gx = px1 + lw + 14
    for _, e in ipairs(ends) do
      local rgb, dd = LINE_RGB[e.i], DASH[e.i]
      top[#top + 1] = {D.segments, dashed({gx, e.ly, gx + 18, e.ly}, dd[1], dd[2], {}), col(rgb, 1, am), 2}
      top[#top + 1] = {text, gx + 22, e.ly - fs / 2 - 1, c.series[e.i].label or "", rgb, fs, "left", am}
      local lx = gx + 22 + measure(c.series[e.i].label or "", fs) + 6
      signedText(top, gl, lx, e.ly - fs / 2 - 1, U.fmtChg(e.pct, 1) .. "%", e.pct, fs, am, e.pct < 0 and P.down or P.up, "left")
    end
    if #gl > 0 then top[#top + 1] = {D.tris, gl} end
    return g
  end
  function CHART.comp(o, c, x0, y0, x1, y1, opts)
    return draw(o, c, x0, y0, x1, y1, opts, 0.7, buildComp)
  end

  ---------------------------------------------------------------- RV scatter
  local GROUP_RGB = {P.cyan, P.violet, P.yellow, P.white, P.off}
  -- A marker shape (kind 1 circle, 2 square, 3 triangle up, 4 triangle down, 5 diamond), radius r, as triangles in gl.
  local function shape(gl, cx, cy, r, kind, rgba)
    local function tri(ax, ay, bx, by, cx2, cy2)
      local n = #gl
      gl[n + 1], gl[n + 2], gl[n + 3] = ax, ay, rgba
      gl[n + 4], gl[n + 5], gl[n + 6] = bx, by, rgba
      gl[n + 7], gl[n + 8], gl[n + 9] = cx2, cy2, rgba
    end
    if kind == 2 then
      tri(cx - r, cy - r, cx + r, cy - r, cx - r, cy + r)
      tri(cx + r, cy - r, cx + r, cy + r, cx - r, cy + r)
    elseif kind == 3 then tri(cx, cy - r, cx - r, cy + r * 0.8, cx + r, cy + r * 0.8)
    elseif kind == 4 then tri(cx - r, cy - r * 0.8, cx + r, cy - r * 0.8, cx, cy + r)
    elseif kind == 5 then
      tri(cx, cy - r, cx + r, cy, cx, cy + r)
      tri(cx, cy - r, cx, cy + r, cx - r, cy)
    else
      local k = 0.7071 * r
      local ring = {cx + r, cy, cx + k, cy + k, cx, cy + r, cx - k, cy + k, cx - r, cy, cx - k, cy - k, cx, cy - r,
        cx + k, cy - k}
      for i = 1, 16, 2 do
        local j = (i + 1) % 16 + 1
        tri(cx, cy, ring[i], ring[i + 1], ring[j], ring[j + 1])
      end
    end
  end

  -- s = {points = {{label, x, y, group = 1..5, subject = true}, ...}, groups = {names}, xlabel, ylabel,
  -- xfmt, yfmt (functions), fit = true (least squares line and R squared), median = true, rev}. Groups differ by
  -- colour and marker shape; the subject is amber and larger; with a fit, the subject's label carries the signed gap
  -- to the line and a triangle (above or below).
  local function buildScatter(o, s, x0, y0, x1, y1, am)
    local fs = o.fontSize
    local pts = s.points
    local n = min(#pts, 120)
    local xf = s.xfmt or function(v) return fmt("%.4g", v) end
    local yf = s.yfmt or function(v) return fmt("%.4g", v) end
    local ops, top, gl = {}, {}, {}
    local g = {ops = ops, top = top, dots = {}}
    local xlo, xhi, ylo, yhi
    for i = 1, n do
      local p = pts[i]
      if p.x and p.y and p.x == p.x and p.y == p.y then
        xlo, xhi = xlo and min(xlo, p.x) or p.x, xhi and max(xhi, p.x) or p.x
        ylo, yhi = ylo and min(ylo, p.y) or p.y, yhi and max(yhi, p.y) or p.y
      end
    end
    if not xlo then
      top[1] = {text, (x0 + x1) / 2, (y0 + y1) / 2 - 8, "No data", P.off, fs + 2, "center", am}
      return g
    end
    local px, py = (xhi - xlo) * 0.08, (yhi - ylo) * 0.08
    if px == 0 then px = max(abs(xlo) * 0.05, 1) end
    if py == 0 then py = max(abs(ylo) * 0.05, 1) end
    xlo, xhi, ylo, yhi = xlo - px, xhi + px, ylo - py, yhi + py
    local yt, xt = CHART.ticks(ylo, yhi, 6), CHART.ticks(xlo, xhi, 7)
    local lw = 0
    for _, v in ipairs(yt.ticks) do lw = max(lw, (measure(yf(v), fs))) end
    local ng = s.groups and #s.groups or 0
    local legH = ng > 0 and (fs + 8) or 0
    local px0, px1 = x0 + 4, x1 - lw - 12
    local py0, py1 = y0 + legH + 4, y1 - 2 * fs - 14
    local function X(v) return px0 + (v - xlo) / (xhi - xlo) * (px1 - px0) end
    local function Y(v) return py1 - (v - ylo) / (yhi - ylo) * (py1 - py0) end
    g.px0, g.py0, g.px1, g.py1, g.X, g.Y = px0, py0, px1, py1, X, Y
    g.clip = {px0, py0, px1, py1}
    local segs = {}
    yAxis(top, segs, yt.ticks, Y, px0, px1, fs, am, yf)
    for _, v in ipairs(xt.ticks) do
      local x = floor(X(v)) + 0.5
      segs[#segs + 1], segs[#segs + 2], segs[#segs + 3], segs[#segs + 4] = x, py0, x, py1
      top[#top + 1] = {text, x, py1 + 4, xf(v), P.off, fs, "center", am}
    end
    ops[#ops + 1] = {D.segments, segs, col(P.grid, 0.8, am), 1}
    if s.xlabel then top[#top + 1] = {text, (px0 + px1) / 2, py1 + fs + 8, s.xlabel, P.white, fs, "center", am} end
    -- the fit
    local sx, sy, sxx, sxy, syy, cnt = 0, 0, 0, 0, 0, 0
    for i = 1, n do
      local p = pts[i]
      if p.x and p.y and p.x == p.x and p.y == p.y then
        sx, sy, sxx, sxy, syy, cnt = sx + p.x, sy + p.y, sxx + p.x * p.x, sxy + p.x * p.y, syy + p.y * p.y, cnt + 1
      end
    end
    local slope, icpt, r2
    if s.fit and cnt >= 3 then
      local den = cnt * sxx - sx * sx
      if abs(den) > 1e-12 then
        slope = (cnt * sxy - sx * sy) / den
        icpt = (sy - slope * sx) / cnt
        local vy = cnt * syy - sy * sy
        r2 = vy > 1e-12 and (cnt * sxy - sx * sy) ^ 2 / (den * vy) or 1
        local fa = {X(xlo), Y(icpt + slope * xlo), X(xhi), Y(icpt + slope * xhi)}
        ops[#ops + 1] = {D.segments, dashed(fa, 8, 4, {}), col(P.white, 0.85, am), 1.5}
        g.fit = {slope = slope, intercept = icpt, r2 = r2}
        top[#top + 1] = {text, px1 - 4, py0 + 3, fmt("fit R2 %.2f", r2), P.white, fs, "right", am}
      end
    end
    if s.median and cnt >= 2 then
      local xs, ys = {}, {}
      for i = 1, n do
        if pts[i].x and pts[i].y then
          xs[#xs + 1], ys[#ys + 1] = pts[i].x, pts[i].y
        end
      end
      table.sort(xs)
      table.sort(ys)
      local mx, my = xs[(#xs + 1) // 2], ys[(#ys + 1) // 2]
      local dm = dashed({X(mx), py0, X(mx), py1}, 2, 4, {})
      dashed({px0, Y(my), px1, Y(my)}, 2, 4, dm)
      ops[#ops + 1] = {D.segments, dm, col(P.off, 0.9, am), 1}
    end
    -- the markers: group shapes first, the subject on top with a dark ring
    local placed = {}
    local order = {}
    for i = 1, n do order[i] = i end
    table.sort(order, function(a, b)
      local sa, sb = pts[a].subject and 1 or 0, pts[b].subject and 1 or 0
      if sa ~= sb then return sa < sb end
      return a < b
    end)
    local tris = {}
    for _, i in ipairs(order) do
      local p = pts[i]
      if p.x and p.y and p.x == p.x and p.y == p.y then
        local cx, cy = X(p.x), Y(p.y)
        local grp = p.group or 1
        local r = p.subject and ceil(fs * 0.55) or ceil(fs * 0.36)
        if p.subject then shape(tris, cx, cy, r + 2, ((grp - 1) % 5) + 1, col(P.black, 1, am)) end
        shape(tris, cx, cy, r, ((grp - 1) % 5) + 1, col(p.subject and P.amber or GROUP_RGB[((grp - 1) % 5) + 1], 1, am))
        g.dots[#g.dots + 1] = {i = i, x = cx, y = cy, r = r + 3}
        placed[#placed + 1] = {cx - r, cy - r, cx + r, cy + r}
      end
    end
    ops[#ops + 1] = {D.tris, tris}
    -- labels, declutterred: right, left, above, below of the marker; the first spot that is free
    local function free(x, y, w, h)
      if x < px0 or x + w > px1 + lw or y < py0 or y + h > py1 then return false end
      for _, r in ipairs(placed) do
        if x < r[3] and x + w > r[1] and y < r[4] and y + h > r[2] then return false end
      end
      return true
    end
    for _, d in ipairs(g.dots) do
      local p = pts[d.i]
      local lab = p.label
      if lab and lab ~= "" then
        local gap = ""
        local dir = 0
        if p.subject and slope then
          local resid = p.y - (icpt + slope * p.x)
          gap = " " .. U.fmtChg(resid, 2)
          dir = resid > 0 and 1 or resid < 0 and -1 or 0
        end
        local w = measure(lab .. gap, fs) + (dir ~= 0 and 2 * max(3, floor(fs * 0.32)) + 3 or 0) + 2
        local h = fs + 2
        local spots = {{d.x + d.r, d.y - h / 2}, {d.x - d.r - w, d.y - h / 2}, {d.x - w / 2, d.y - d.r - h},
          {d.x - w / 2, d.y + d.r}}
        for _, sp in ipairs(spots) do
          if free(sp[1], sp[2], w, h) then
            placed[#placed + 1] = {sp[1], sp[2], sp[1] + w, sp[2] + h}
            if dir ~= 0 then
              top[#top + 1] = {text, sp[1], sp[2], lab, p.subject and P.amber or P.white, fs, "left", am}
              signedText(top, gl, sp[1] + measure(lab, fs) + 4, sp[2], gap:sub(2), dir, fs, am, dir > 0 and P.up or P.down, "left")
            else
              top[#top + 1] = {text, sp[1] + 1, sp[2], lab, p.subject and P.amber or P.white, fs, "left", am}
            end
            break
          end
        end
      end
    end
    -- the legend: each group's marker shape and name
    if ng > 0 then
      local lx = x0 + 4
      for gi = 1, ng do
        shape(gl, lx + 5, y0 + legH / 2, 4, ((gi - 1) % 5) + 1, col(GROUP_RGB[((gi - 1) % 5) + 1], 1, am))
        top[#top + 1] = {text, lx + 13, y0 + 1, s.groups[gi], P.white, fs, "left", am}
        lx = lx + 13 + measure(s.groups[gi], fs) + 14
      end
    end
    if s.ylabel then top[#top + 1] = {text, x1 - 2, y0 + 1, s.ylabel, P.off, fs, "right", am} end
    if #gl > 0 then top[#top + 1] = {D.tris, gl} end
    g.hit = function(cx, cy)
      for _, d in ipairs(g.dots) do
        if abs(cx - d.x) <= d.r and abs(cy - d.y) <= d.r then
          local p = pts[d.i]
          return {point = p, rect = {d.x - d.r, d.y - d.r, d.x + d.r, d.y + d.r},
            lines = {p.label or "?", (s.xlabel or "x") .. " " .. xf(p.x), (s.ylabel or "y") .. " " .. yf(p.y)}}
        end
      end
      return nil
    end
    return g
  end
  function CHART.scatter(o, s, x0, y0, x1, y1, opts)
    return draw(o, s, x0, y0, x1, y1, opts, 0.5, buildScatter)
  end

  ---------------------------------------------------------------- debug: demo data and a sheet
  -- Deterministic demo data for the in-game check (CHOAM.debugMore), never shown to players. Titles say "demo data".
  local function lcg(seed)
    local st = seed
    return function()
      st = (st * 1103515245 + 12345) % 2147483648
      return st / 2147483648
    end
  end
  local DEMO = {}
  CHART.demo2 = DEMO
  local SECTORS = {
    {"Technology", {{"NVDA", 4.3}, {"MSFT", 3.9}, {"AAPL", 3.8}, {"AVGO", 1.4}, {"ORCL", 0.6}, {"CRM", 0.3}, {"AMD", 0.3}, {"CSCO", 0.3}, {"ADBE", 0.2}, {"IBM", 0.25}, {"QCOM", 0.18}, {"TXN", 0.17}}},
    {"Financials", {{"JPM", 0.8}, {"V", 0.65}, {"MA", 0.5}, {"BAC", 0.34}, {"WFC", 0.26}, {"GS", 0.2}, {"MS", 0.2}, {"AXP", 0.2}, {"C", 0.17}, {"BLK", 0.16}}},
    {"Comm. Services", {{"GOOGL", 3.4}, {"META", 1.8}, {"NFLX", 0.5}, {"DIS", 0.2}, {"CMCSA", 0.14}, {"T", 0.2}, {"VZ", 0.18}}},
    {"Cons. Discr.", {{"AMZN", 2.4}, {"TSLA", 1.3}, {"HD", 0.4}, {"MCD", 0.22}, {"NKE", 0.12}, {"LOW", 0.14}, {"BKNG", 0.17}}},
    {"Health Care", {{"LLY", 0.9}, {"JNJ", 0.45}, {"ABBV", 0.38}, {"UNH", 0.3}, {"MRK", 0.22}, {"TMO", 0.2}, {"ABT", 0.22}, {"PFE", 0.14}, {"AMGN", 0.16}}},
    {"Cons. Staples", {{"WMT", 0.75}, {"COST", 0.42}, {"PG", 0.38}, {"KO", 0.3}, {"PEP", 0.2}, {"PM", 0.25}, {"MO", 0.1}}},
    {"Industrials", {{"GE", 0.3}, {"CAT", 0.25}, {"RTX", 0.2}, {"HON", 0.15}, {"UNP", 0.14}, {"BA", 0.14}, {"LMT", 0.12}, {"DE", 0.12}}},
    {"Energy", {{"XOM", 0.5}, {"CVX", 0.28}, {"COP", 0.12}, {"SLB", 0.06}}},
    {"Utilities", {{"NEE", 0.15}, {"SO", 0.1}, {"DUK", 0.09}}},
    {"Materials", {{"LIN", 0.2}, {"SHW", 0.09}, {"FCX", 0.06}}},
    {"Real Estate", {{"PLD", 0.1}, {"AMT", 0.09}, {"EQIX", 0.08}}},
  }
  function DEMO.imap()
    local rnd = lcg(11)
    local items = {}
    for _, sec in ipairs(SECTORS) do
      local ch = {}
      local drift = (rnd() - 0.5) * 2.4
      for _, st in ipairs(sec[2]) do
        ch[#ch + 1] = {label = st[1], value = st[2] * 1e12, chg = drift + (rnd() - 0.5) * 3.6}
      end
      items[#items + 1] = {label = sec[1], children = ch}
    end
    return {items = items, max = 3}
  end
  function DEMO.fxc()
    local cur = {"USD", "EUR", "JPY", "GBP", "CHF", "CAD", "AUD", "CNY"}
    local rnd = lcg(5)
    local mv = {}
    for i = 1, #cur do mv[i] = i == 1 and 0 or (rnd() - 0.5) * 1.6 end
    local v = {}
    for r = 1, #cur do
      v[r] = {}
      for c = 1, #cur do
        if r ~= c then v[r][c] = mv[r] - mv[c] end
      end
    end
    return {rows = cur, cols = cur, v = v, max = 1}
  end
  function DEMO.gc()
    local base = {4.35, 4.33, 4.30, 4.25, 4.12, 3.95, 3.75, 3.70, 3.72, 3.85, 3.98, 4.40, 4.50}
    local function shift(d, tilt)
      local y = {}
      for i, v in ipairs(base) do y[i] = v + d + tilt * (i - 6) / 7 end
      return y
    end
    return {curves = {{label = "Today", y = base}, {label = "1W", y = shift(0.06, 0.05)},
      {label = "1M", y = shift(0.22, -0.04)}, {label = "1Y", y = shift(0.65, -0.52)}}}
  end
  function DEMO.fa(neg)
    local rnd = lcg(3)
    local labels, rev, ni = {}, {}, {}
    local q = {"Q1 25", "Q2 25", "Q3 25", "Q4 25", "Q1 26", "Q2 26", "Q3 26", "Q4 26"}
    for i = 1, 8 do
      labels[i] = q[i]
      rev[i] = (26 + i * 3.4 + rnd() * 2) * 1e9
      ni[i] = rev[i] * (0.48 + rnd() * 0.08)
    end
    if neg then ni[3], ni[6] = -2.2e9, -0.8e9 end
    return {labels = labels, series = {{name = "Revenue", v = rev, color = P.amber}, {name = "Net income", v = ni, color = P.cyan}}}
  end
  function DEMO.eco()
    local labels = {"Jun", "Jul", "Aug", "Sep", "Oct", "Nov"}
    local act = {0.4, -0.3, 0.2, -0.1, 0.3, -0.2}
    local prev = {0.3, 0.4, -0.3, 0.2, -0.1, 0.3}
    return {labels = labels, signColor = false, fmt = function(v) return fmt("%+.1f", v) end,
      series = {{name = "Actual", v = act, color = P.amber}, {name = "Previous", v = prev, color = P.off, style = "outline"}}}
  end
  function DEMO.comp()
    local now = os.time()
    local out = {series = {}}
    for i, d in ipairs({{"NVDA", 120, 20261126}, {"AMD", 140, 77}, {"ANT", 90, 9001}}) do
      local sr = CHART.demoSeries("1Y", now, d[2], d[3])
      out.series[i] = {label = d[1], t = sr.t, c = sr.c}
    end
    return out
  end
  function DEMO.steps()
    local function ts(y, m) return U.nyToUtc(y, m, 15, 12, 0, 0) end
    return {t = {ts(2021, 5), ts(2022, 4), ts(2023, 3), ts(2023, 10), ts(2025, 3), ts(2026, 2)},
      v = {0.12e9, 0.7e9, 1.5e9, 5.5e9, 14e9, 28e9},
      labels = {"Series A", "Series B", "Series C", "Strategic", "Series D", "Series E"}, unit = "$"}
  end
  function DEMO.scatter()
    local rnd = lcg(21)
    local names = {"NVDA", "AMD", "AVGO", "INTC", "QCOM", "TXN", "MU", "ARM", "TSM", "ASML", "AMAT", "LRCX"}
    local pts = {}
    for i, nm in ipairs(names) do
      local g = (i % 3) + 1
      local x = 8 + rnd() * 30
      pts[i] = {label = nm, x = x, y = 5 + x * 0.9 + (rnd() - 0.5) * 14, group = g, subject = nm == "NVDA"}
    end
    return {points = pts, groups = {"Design", "Foundry", "Equipment"}, xlabel = "EV / Sales", ylabel = "Growth %",
      fit = true, median = true, xfmt = function(v) return fmt("%.0fx", v) end, yfmt = function(v) return fmt("%.0f", v) end}
  end
  function DEMO.spark(n, seed)
    local rnd = lcg(seed or 1)
    local v = {}
    local px = 100
    for i = 1, n or 78 do
      px = px * (1 + (rnd() - 0.49) * 0.01)
      v[i] = px
    end
    return v
  end

  local dbg2 = {on = false}
  CHART._dbg2 = dbg2
  local function debugDraw2()
    if not dbg2.on then return end
    local c0 = os.clock()
    local W, H = 1920, 1080
    if wum.render and wum.render.windowSize then W, H = wum.render.windowSize() end
    local r = dbg2.rect or {W * 0.04, H * 0.06, W * 0.96, H * 0.94}
    SKIN.D.hudRect(r[1], r[2], r[3], r[4], col(P.bg, 1), true)
    SKIN.D.hudText(r[1] + 8, r[2] + 5, dbg2.title, col(P.amber), 14, {shadow = false})
    local x0, y0, x1, y1 = floor(r[1] + 8), floor(r[2] + 28), floor(r[3] - 8), floor(r[4] - 8)
    local opts = {region = "choam.dbg2", cursor = dbg2.cursor}
    local k = dbg2.kind
    if k == "spark" then
      -- a W-like list of 48x16 sparklines
      for i = 1, 14 do
        local yy = y0 + (i - 1) * 24
        SKIN.D.hudText(x0, yy + 2, "DEMO" .. i, col(P.white), 12, {shadow = false})
        CHART.spark("dbg" .. i, dbg2.data[i], x0 + 90, yy, 48, 16, opts)
      end
    elseif k == "imap" then dbg2.geo = CHART.treemap(dbg2.o, dbg2.data, x0, y0, x1, y1, opts)
    elseif k == "fxc" then dbg2.geo = CHART.heat(dbg2.o, dbg2.data, x0, y0, x1, y1, opts)
    elseif k == "gc" then dbg2.geo = CHART.yield(dbg2.o, dbg2.data, x0, y0, x1, y1, opts)
    elseif k == "fa" or k == "faneg" or k == "eco" then dbg2.geo = CHART.bars(dbg2.o, dbg2.data, x0, y0, x1, y1, opts)
    elseif k == "comp" then dbg2.geo = CHART.comp(dbg2.o, dbg2.data, x0, y0, x1, y1, opts)
    elseif k == "steps" then dbg2.geo = CHART.steps(dbg2.o, dbg2.data, x0, y0, x1, y1, opts)
    elseif k == "scatter" then dbg2.geo = CHART.scatter(dbg2.o, dbg2.data, x0, y0, x1, y1, opts) end
    dbg2.frames = dbg2.frames + 1
    local ms = (os.clock() - c0) * 1000
    dbg2.msSum = dbg2.msSum + ms
    dbg2.msMax = max(dbg2.msMax, ms)
    dbg2.calls = stats.calls
  end

  -- CHOAM.debugMore{kind = "imap" | "fxc" | "gc" | "fa" | "faneg" | "eco" | "comp" | "steps" | "scatter" | "spark",
  -- fontSize, rect = {x0, y0, x1, y1}, cursor = {x, y}} draws that chart over the screen with demo data until
  -- debugMore(false); debugMore() returns the report (frames, Lua ms, calls, builds, hover).
  function CHOAM.debugMore(spec)
    if not (CFG.get and CFG.get("debug")) then return nil, "turn on the Debug hooks setting first" end
    if spec == false then
      dbg2.on = false
      return true
    end
    if spec == nil then
      local g = dbg2.geo
      local rep = {kind = dbg2.kind, frames = dbg2.frames,
        msAvg = dbg2.frames and dbg2.frames > 0 and dbg2.msSum / dbg2.frames or nil, msMax = dbg2.msMax,
        calls = dbg2.calls, moreBuilds = stats.moreBuilds, sparkBuilds = stats.sparkBuilds, deferred = stats.deferred,
        hover = dbg2.o and dbg2.o.hover and dbg2.o.hover.lines}
      if g and g.spreads then rep.spreads = g.spreads end
      if g and g.lines then
        rep.lines = {}
        for i, l in pairs(g.lines) do rep.lines[i] = {l.label, l.last, l.pct} end
      end
      return rep
    end
    local k = spec.kind or "imap"
    local d = DEMO[k == "faneg" and "fa" or k]
    if not d then return nil, "unknown kind " .. tostring(k) end
    dbg2.kind = k
    dbg2.title = "DEMO " .. k:upper() .. " (demo data)"
    if k == "spark" then
      dbg2.data = {}
      for i = 1, 14 do dbg2.data[i] = DEMO.spark(78, i * 7) end
    else
      dbg2.data = d(k == "faneg")
    end
    dbg2.o = CHART.obj{fontSize = spec.fontSize or 12}
    dbg2.rect, dbg2.cursor = spec.rect, spec.cursor
    dbg2.frames, dbg2.msSum, dbg2.msMax = 0, 0, 0
    if not dbg2.handle then dbg2.handle = wum.draw.on(spec.stage or "hud", U.guard("chart.debug2", debugDraw2)) end
    dbg2.on = true
    return true
  end
end
