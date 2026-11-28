-- skin: the generated atlases and fonts of 55_atlas.lua (SKIN.atlas, SKIN.fonts) loaded once without mips, the palette,
-- and the drawing helpers every UI fragment uses: nine-slices that put a shape's visible edge on the given rect (the baked
-- shadow margin goes outside it), keycaps in four colours and four states, toggle pills, atlas icons, text in the four
-- baked fonts with a cached measure, and the two interface sounds. The look is the game frontend's: teal panels in a
-- wobbly black outline with a hard shadow, and the outlined display face for everything but the typed command line. Every helper falls back to plain rects and the default font when
-- an atlas or a font is missing, so a broken file shows an ugly terminal, never no terminal.
-- CHOAM.debugSwatch(true) draws a sheet of every piece (the in-game art check).
do
  -- The palette, 0xRRGGBB (tools/_art.py holds the same values for the atlases): the teal of the game's frontend for
  -- the window (frame), a darker teal for the panels in it (bg) and the wells (well), a blue band for headers and
  -- hovered rows (grid), and the terminal's amber, green and red on top.
  SKIN.C = {
    frame = 0x1D5060, bg = 0x143846, well = 0x0E2A35, grid = 0x265F73, line = 0x1E4C5C, amber = 0xFFB52E,
    white = 0xFFF6E0, cyan = 0x8FE4FF, up = 0x5BE24A, down = 0xFF5A47, yellowKey = 0xFFD21F, cancel = 0xE8221A,
    go = 0x2DBE3C, hilite = 0xFFB52E, title = 0x005372, keyInk = 0x1A1004, off = 0x8FB0BA, black = 0x000000,
    pure = 0xFFFFFF, cream = 0xFEE195,
  }
  local C = SKIN.C
  local STATE = {normal = 1, hover = 2, press = 3, off = 4}
  local KEY_TEXT = {yellow = C.keyInk, red = C.pure, green = C.pure, grey = C.white}
  local KEY_KIND = {yellow = "tag", red = "head", green = "head", grey = "head"}

  local tex = {}             -- panels, keys, icons, cursor -> texture id (false once a load failed)
  local fonts = {}           -- mono, body, tag, display -> font id (false once a load failed)
  local loaded = false
  local uv = {}              -- cached uv rectangles
  local sounds = {}          -- name -> handle (false once a load failed)

  SKIN.alpha = 1             -- multiplies every colour drawn; a caller sets it around a faded surface
  SKIN.s = 1                 -- the layout scale (LAYOUT.scale()), set once per frame by MAIN
  SKIN.fontCalls = 0         -- how many wum.draw.font calls succeeded (the cap is 4 per mod)

  ---------------------------------------------------------------- retained drawing
  -- The terminal draws the same panels every frame, and formatting and laying them out is most of its Lua time.
  -- SKIN.cached(slot, sig, fn, ...) runs fn(...) once while recording the HUD calls it makes (every hud* call goes
  -- through SKIN.D) and the input regions and tooltips it claims (W records them with SKIN.recordOp); later frames
  -- replay that record instead of running fn, while `sig` is unchanged and the record has not expired.
  --   * sig is the caller's string of everything the drawing reads besides the data and the clock: rect, scale,
  --     alpha, focus, the cursor when it is over the rect, U.rev (input, internal events, every fetch answer) and
  --     MODEL.rev (every model write).
  --   * A record lives MAX_AGE ms (plus a random part, so panels do not all redraw in the same frame). Drawing that
  --     changes sooner says so: SKIN.redrawIn(ms) (a spinner, a caret, a flash, a chart still building), and
  --     SKIN.redrawIn(0) draws it live again next frame.
  --   * A press held anywhere draws live (drags read the cursor every frame): the caller leaves it out of the cache.
  -- SKIN.cacheOn = false turns it off (tests compare both).
  SKIN.MAX_AGE = 1000
  SKIN.cacheOn = true
  SKIN.cacheStats = {hits = 0, misses = 0}
  local REAL = wum.draw
  local DRAW_NAMES = {"hudRect", "hudLine", "hudText", "hudImage", "hudImageUV", "hudNine", "hudPolyline", "hudSegments",
    "hudRects", "hudTris", "hudClip", "hudClipEnd"}
  -- the options argument of each call: copied when recorded (callers may reuse one table for many calls)
  local OPTS_AT = {hudText = 6, hudNine = 10, hudPolyline = 4, hudRects = 3, hudTris = 2}
  local rec = nil            -- the record being made: {n = ops, [i] = table.pack(fn, args...), expires}
  local recDraw = {}
  for _, name in ipairs(DRAW_NAMES) do
    if REAL[name] then
      local at = OPTS_AT[name]
      recDraw[name] = function(...)
        local f = REAL[name]
        local r = rec
        if r then
          local op = table.pack(f, ...)
          if at then
            local o = op[at + 1]
            if type(o) == "table" then
              local c = {}
              for k, v in pairs(o) do c[k] = v end
              op[at + 1] = c
            end
          end
          local n = r.n + 1
          r.n, r[n] = n, op
        end
        return f(...)
      end
    end
  end
  SKIN.D = REAL

  function SKIN.recording() return rec ~= nil end

  -- wum.input.region for drawing that claims a region itself (the charts), recorded with the draw calls.
  function SKIN.inputRegion(id, x0, y0, x1, y1, o)
    local r = rec
    if r then
      local n = r.n + 1
      r.n, r[n] = n, table.pack(wum.input.region, id, x0, y0, x1, y1, o)
    end
    return wum.input.region(id, x0, y0, x1, y1, o)
  end

  -- Adds a non-draw call (a region claim, a tooltip) to the record being made.
  function SKIN.recordOp(fn, ...)
    local r = rec
    if not r then return end
    local n = r.n + 1
    r.n, r[n] = n, table.pack(fn, ...)
  end

  -- The drawing being recorded changes in `ms` milliseconds: its record expires then.
  function SKIN.redrawIn(ms)
    local r = rec
    if not r then return end
    local t = U.now() + (ms or 0)
    if t < r.expires then r.expires = t end
  end

  local records = {}
  function SKIN.cached(slot, sig, fn, ...)
    if rec then return fn(...) end             -- nested: part of the outer record
    local now = U.now()
    local e = records[slot]
    if SKIN.cacheOn and e and e.sig == sig and now < e.expires then
      for i = 1, e.n do
        local op = e[i]
        op[1](table.unpack(op, 2, op.n))
      end
      SKIN.cacheStats.hits = SKIN.cacheStats.hits + 1
      return e.ret, e.ret2
    end
    SKIN.cacheStats.misses = SKIN.cacheStats.misses + 1
    records[slot] = nil
    local r = {n = 0, expires = now + SKIN.MAX_AGE + math.random() * 250}
    rec, SKIN.D = r, recDraw
    local ok, ret, ret2 = pcall(fn, ...)
    rec, SKIN.D = nil, REAL
    if not ok then error(ret, 0) end
    if SKIN.cacheOn and r.expires > now then
      r.sig, r.ret, r.ret2 = sig, ret, ret2
      records[slot] = r
    end
    return ret, ret2
  end

  function SKIN.dropCached(slot)
    if slot then records[slot] = nil else records = {} end
  end

  local function loadTex(key)
    local a = SKIN.atlas and SKIN.atlas[key]
    if not a then return false end
    local ok, id, why = pcall(wum.draw.texture, a.file, {mips = false})
    if ok and id then return id end
    U.log("warn", "could not load", a.file, ok and why or id)
    return false
  end

  -- Loads the textures and fonts the first time a frame draws (the draw callback is where the game has a context).
  function SKIN.ensure()
    if loaded then return end
    loaded = true
    for _, k in ipairs{"panels", "keys", "icons", "cursor"} do tex[k] = loadTex(k) end
    for _, k in ipairs{"mono", "body", "tag", "display"} do
      local f = SKIN.fonts and SKIN.fonts[k]
      local ok, id, why = false, nil, nil
      if f and wum.draw.font then ok, id, why = pcall(wum.draw.font, f.png, f.json) end
      fonts[k] = ok and id or false
      if fonts[k] then SKIN.fontCalls = SKIN.fontCalls + 1 end
      if f and not fonts[k] then U.log("warn", "could not load font", f.png, ok and why or id) end
    end
  end

  function SKIN.texture(key) return tex[key] or nil end
  function SKIN.font(key) return fonts[key] or nil end

  -- 0xRRGGBBAA from 0xRRGGBB and an alpha 0..1, times SKIN.alpha.
  function SKIN.col(rgb, a)
    local al = math.floor(U.clamp((a or 1) * SKIN.alpha, 0, 1) * 255 + 0.5)
    return ((rgb or 0xFFFFFF) << 8) | al
  end
  local col = SKIN.col

  local function rectUV(atlas, r)
    return {r.x / atlas.w, r.y / atlas.h, (r.x + r.w) / atlas.w, (r.y + r.h) / atlas.h}
  end

  local function cachedUV(key, atlas, r)
    local u = uv[key]
    if not u then
      u = rectUV(atlas, r)
      uv[key] = u
    end
    return u
  end

  local FALLBACK = {frame = C.bg, frame_on = C.bg, frame_title = C.frame, well = C.well, screen = C.well, tab = C.title,
    tab_on = C.amber, pill = C.title, pill_hover = C.grid, pill_on = C.yellowKey, band = C.title, chip = C.frame,
    toast = C.title, tape = C.well, scrollbar = C.well, scrollbar_thumb = C.cream, tooltip = C.grid}
  local KEY_FALLBACK = {yellow = C.yellowKey, red = C.cancel, green = C.go, grey = 0x5A6670}

  -- A nine-slice from an atlas rect, its visible shape covering x0..x1, y0..y1. The scale is the 2x atlas at the
  -- layout scale, shrunk when the rect is smaller than the corners.
  local function sliced(atlas, texId, cacheKey, r, fallback, x0, y0, x1, y1, o)
    local w, h = x1 - x0, y1 - y0
    if w <= 0 or h <= 0 then return end
    local tint, a = o and o.tint or 0xFFFFFF, o and o.a or 1
    if not r or not texId then
      local fill = tint ~= 0xFFFFFF and tint or fallback or C.bg
      SKIN.D.hudRect(x0, y0, x1, y1, col(fill, a), true)
      SKIN.D.hudRect(x0, y0, x1, y1, col(C.black, a), false, 2)
      return
    end
    local ns = 0.5 * (o and o.s or SKIN.s)
    local pad = r.pad
    local vlr, vtb = (r.l - pad.l) + (r.r - pad.r), (r.t - pad.t) + (r.b - pad.b)
    if vlr > 0 and w < vlr * ns then ns = w / vlr end
    if vtb > 0 and h < vtb * ns then ns = h / vtb end
    local u = cachedUV(cacheKey, atlas, r)
    SKIN.D.hudNine(x0 - pad.l * ns, y0 - pad.t * ns, x1 + pad.r * ns, y1 + pad.b * ns, texId,
      r.l, r.t, r.r, r.b, {scale = ns, uv = u, tint = col(tint, a)})
  end

  -- Nine-slice a panels piece: frame_title (the window), frame and frame_on (a panel and the active one), well,
  -- screen (a chart's well), tab, tab_on, pill, pill_hover, pill_on, band, chip, toast, tape, scrollbar,
  -- scrollbar_thumb, tooltip. o: {tint = 0xRRGGBB, a = alpha, s = scale}.
  function SKIN.nine(name, x0, y0, x1, y1, o)
    local atlas = SKIN.atlas and SKIN.atlas.panels
    local r = atlas and atlas.rects[name]
    sliced(atlas, tex.panels, "p:" .. name, r, FALLBACK[name], x0, y0, x1, y1, o)
  end

  -- The height in pixels of frame_title's title band at the layout scale: content starts this far below its top.
  function SKIN.titleBar(s)
    local atlas = SKIN.atlas and SKIN.atlas.panels
    local r = atlas and atlas.rects.frame_title
    return ((r and r.bar or 68) - (r and r.pad.t or 12)) * 0.5 * (s or SKIN.s)
  end

  -- A toggle pill (a view's range, style and tab chips): yellow with ink text when on, the frontend's button blue
  -- otherwise. state: "normal" | "hover" | "off". The label is centred; size is its text size at scale 1.
  function SKIN.pill(x0, y0, x1, y1, label, on, state, size)
    local off = state == "off"
    SKIN.nine(on and "pill_on" or (state == "hover" and "pill_hover" or "pill"), x0, y0, x1, y1, {a = off and 0.5 or 1})
    if label and label ~= "" then
      if on then
        SKIN.text((x0 + x1) / 2, y0, label, (size or 13) * SKIN.s, C.keyInk, {kind = "tag", align = "center",
          vcenter = y1 - y0})
      else
        SKIN.text((x0 + x1) / 2, y0 - SKIN.s, label, (size or 13) * SKIN.s, off and C.off or (state == "hover" and C.pure
          or C.white), {kind = "head", align = "center", vcenter = y1 - y0})
      end
    end
  end

  -- The header strip of a table section (a region's name, a group of rows).
  function SKIN.band(x0, y0, x1, y1, a)
    SKIN.nine("band", x0, y0, x1, y1, {a = a})
  end

  -- A keycap: color "yellow" | "red" | "green" | "grey", state "normal" | "hover" | "press" | "off". With a label it is
  -- drawn centred: ink in the tag face on yellow, white in the outlined face on the others, dim when off.
  function SKIN.keyKind(color, state) return state == "off" and "head" or KEY_KIND[color] or "head" end
  function SKIN.key(color, state, x0, y0, x1, y1, label, o)
    state = STATE[state or "normal"] and (state or "normal") or "normal"
    local atlas = SKIN.atlas and SKIN.atlas.keys
    local r = atlas and atlas.rects[color] and atlas.rects[color][state]
    sliced(atlas, tex.keys, "k:" .. tostring(color) .. ":" .. state, r, KEY_FALLBACK[color], x0, y0, x1, y1, o)
    if label and label ~= "" then
      local size = (o and o.size or 17) * SKIN.s
      local rgb = state == "off" and C.off or KEY_TEXT[color] or C.white
      local dy = state == "press" and SKIN.s or 0
      local kind = state == "off" and "head" or KEY_KIND[color] or "head"
      -- a label wider than its cap shrinks to fit: a key never shows half a word
      local avail = x1 - x0 - 16 * SKIN.s
      local function fit(text, sz)
        local lw = SKIN.measure(text, sz, kind)
        if lw > avail and avail > 0 then sz = sz * avail / lw end
        return sz
      end
      local sub = o and o.sub
      if sub and sub ~= "" then
        -- a stacked legend, like a real terminal keyboard's: the key's name over its sector
        local h = y1 - y0
        SKIN.text((x0 + x1) / 2, y0 + dy + h * 0.06, label, fit(label, size * 0.9), rgb, {kind = kind, align = "center",
          vcenter = h * 0.42, a = o and o.a})
        SKIN.text((x0 + x1) / 2, y0 + dy + h * 0.42, sub, fit(sub, size), rgb, {kind = kind, align = "center",
          vcenter = h * 0.42, a = o and o.a})
      else
        SKIN.text((x0 + x1) / 2, y0 + dy - 2 * SKIN.s, label, fit(label, size), rgb, {kind = kind, align = "center",
          vcenter = y1 - y0, a = o and o.a})
      end
    end
  end

  -- An icon `size` pixels square at x, y. state: "normal", "hover", "press" or "off".
  function SKIN.icon(name, x, y, size, state, o)
    local icons = SKIN.atlas and SKIN.atlas.icons
    local rs = icons and icons.rects[name]
    local si = STATE[state or "normal"] or 1
    local a = o and o.a or 1
    if not rs or not tex.icons then
      local c = si == 4 and C.off or (si == 2 and C.pure or C.white)
      local inset = size * 0.25
      SKIN.D.hudRect(x + inset, y + inset, x + size - inset, y + size - inset, col(c, a), true)
      return
    end
    local u = cachedUV("i:" .. name .. ":" .. si, icons, rs[si] or rs[1])
    SKIN.D.hudImageUV(x, y, x + size, y + size, tex.icons, u[1], u[2], u[3], u[4], col(o and o.tint or 0xFFFFFF, a))
  end

  -- The cursor arrow `size` pixels square with its tip at x, y (pass the texture to wum.input.pointer({cursor = ...})
  -- instead when the game should draw it). Returns the texture id and the hot spot in texture pixels.
  function SKIN.cursor()
    local c = SKIN.atlas and SKIN.atlas.cursor
    return tex.cursor or nil, c and c.hot or nil
  end

  function SKIN.spinner()
    SKIN.redrawIn(1000 / 12)
    return "spinner" .. (math.floor(os.clock() * 12) % 8 + 1)
  end

  ---------------------------------------------------------------- text

  -- The styles of text:
  --   "body"    the default: the outlined game-style face, for every table, label, ticker and axis. It reads smaller
  --             than a mono face of the same nominal size, so it is drawn a tenth larger and never under MIN_BODY
  --             pixels at scale 1: nothing in the terminal is smaller than that.
  --   "head"    the same outlined face at the size asked (headers, titles, key labels).
  --   "display" the outlined face from the large atlas (the big last price, toasts, the wordmark).
  --   "tag"     the face with no outline: ink on the yellow keycaps and the amber tabs.
  --   "mono"    the mono face: the command line a player types into.
  -- ("mono_s", the small mono face of the first builds, is the body style now.)
  SKIN.MIN_BODY = 13
  SKIN.BODY_GROW = 1.1
  local BIG = 22             -- real pixels from which the outlined face comes from the large atlas
  local function face(kind, size)
    if kind == nil or kind == "body" or kind == "mono_s" then
      size = math.max(size * SKIN.BODY_GROW, SKIN.MIN_BODY * SKIN.s)
      kind = "head"
    end
    if kind == "head" then
      if size >= BIG then return fonts.display or fonts.body or nil, size, "head" end
      return fonts.body or fonts.display or nil, size, "head"
    end
    if kind == "display" then return fonts.display or fonts.body or nil, size, kind end
    if kind == "tag" then return fonts.tag or fonts.display or nil, size, kind end
    return fonts.mono or nil, size, "mono"
  end
  SKIN.face = face
  -- The baked font for a style at a pixel size.
  local function fontFor(kind, size)
    return (face(kind, size))
  end
  SKIN.fontFor = fontFor

  -- Measures are cached per (style, size, text): the grid draws the same strings every frame.
  local MEASURE_CAP = 1500
  local measures, nMeasures = {}, 0

  function SKIN.measure(text, size, kind)
    if type(text) ~= "string" then text = tostring(text) end
    local f
    f, size, kind = face(kind, size)
    size = math.floor(size * 2 + 0.5) / 2
    -- nested tables, not a joined key: the grid asks for hundreds of measures a frame and a concatenation each costs
    local byKind = measures[kind]
    if not byKind then
      byKind = {}
      measures[kind] = byKind
    end
    local bySize = byKind[size]
    if not bySize then
      bySize = {}
      byKind[size] = bySize
    end
    local m = bySize[text]
    if m then return m[1], m[2] end
    local ok, w, h
    if f then ok, w, h = pcall(wum.draw.textSize, text, size, {font = f})
    else ok, w, h = pcall(wum.draw.textSize, text, size) end
    if not ok or type(w) ~= "number" then w, h = #text * size * 0.6, size end
    if type(h) ~= "number" then h = size end
    if nMeasures >= MEASURE_CAP then
      measures, nMeasures = {}, 0
      byKind, bySize = {}, {}
      measures[kind] = byKind
      byKind[size] = bySize
    end
    bySize[text] = {w, h}
    nMeasures = nMeasures + 1
    return w, h
  end

  -- Text whose top-left (or top-centre / top-right with o.align) is x, y. o: {kind = "body"|"head"|"display"|"tag"|
  -- "mono", align, maxWidth (cut with an ellipsis), a, vcenter = a box height to centre the line in}.
  function SKIN.text(x, y, text, size, rgb, o)
    text = tostring(text)
    if text == "" then return end
    local kind = o and o.kind
    if o and o.vcenter then
      local _, h = SKIN.measure(text, size, kind)
      y = y + (o.vcenter - h) / 2
    end
    local f
    f, size = face(kind, size)
    local opts = {align = o and o.align or "left"}
    if f then opts.font = f else opts.shadow = col(C.black, o and o.a or 1) end
    if o and o.maxWidth then
      opts.maxWidth = math.max(1, o.maxWidth)
      opts.ellipsis = true
    end
    SKIN.D.hudText(x, y, text, col(rgb or C.amber, o and o.a or 1), size, opts)
  end

  -- A plain filled rect in the palette (selection bars, volume bars, fills the atlas has no piece for).
  function SKIN.rect(x0, y0, x1, y1, rgb, a)
    if x1 <= x0 or y1 <= y0 then return end
    SKIN.D.hudRect(x0, y0, x1, y1, col(rgb, a), true)
  end

  -- Clips nest at most 4 deep in the core; callers use at most two.
  function SKIN.clip(x0, y0, x1, y1)
    if SKIN.D.hudClip then SKIN.D.hudClip(x0, y0, x1, y1) end
  end
  function SKIN.clipEnd()
    if SKIN.D.hudClipEnd then SKIN.D.hudClipEnd() end
  end

  ---------------------------------------------------------------- sounds

  -- Plays key, go or alert (the "Key and alert sounds" setting; silent when wum.audio is missing or the file did not
  -- load). Returns true when a voice started.
  function SKIN.sound(name, volume)
    if not (wum.audio and wum.audio.load and wum.audio.play) then return false end
    if CFG.get and CFG.get("sounds") == false then return false end
    local h = sounds[name]
    if h == nil then
      local ok, got = pcall(wum.audio.load, "sounds/" .. name .. ".wav")
      h = ok and got or false
      sounds[name] = h
      if not h then U.log("warn", "could not load sound", name) end
    end
    if not h then return false end
    local ok, voice = pcall(wum.audio.play, h, {volume = volume or 0.6})
    return ok and voice ~= nil
  end

  ---------------------------------------------------------------- debug swatch

  local swatchHandle = nil

  local SAMPLE = "NVDA US Equity  187.52 +2.41 (+1.30%) \u{25B2}\u{25BC}\u{25CF}\u{25C6}"
  local ICONS = {"up", "down", "flash", "search", "star", "close", "split1", "split2", "split4", "pin", "link", "news",
    "warning", "crown", "spinner1", "spinner2", "spinner3", "spinner4", "spinner5", "spinner6", "spinner7", "spinner8"}

  -- One sheet showing every piece of the art, at (40, 40) at the layout scale 1: the four fonts in amber, green, red,
  -- cyan and white on the dark frame, every keycap state, the icons, the cursor and the panel pieces.
  local function drawSwatch()
    SKIN.ensure()
    local s = SKIN.s
    local x0, y0 = 40 * s, 40 * s
    local x1, y1 = (40 + 1060) * s, (40 + 680) * s
    SKIN.nine("frame_title", x0, y0, x1, y1)
    SKIN.text(x0 + 18 * s, y0, "CHOAM art swatch", 20 * s, C.white, {kind = "tag", vcenter = SKIN.titleBar(s)})
    local cx = x0 + 20 * s
    local y = y0 + SKIN.titleBar(s) + 14 * s
    -- fonts
    SKIN.text(cx, y, "mono 16 " .. SAMPLE, 16 * s, C.amber, {kind = "mono"}); y = y + 22 * s
    SKIN.text(cx, y, "mono 16 0123456789 ABCDEFG abcdefg \u{E9}\u{FC}\u{142} \u{250C}\u{2500}\u{252C}\u{2510}", 16 * s,
      C.up, {kind = "mono"}); y = y + 22 * s
    SKIN.text(cx, y, "body 16 down -3.20 (-1.10%) \u{2502} \u{B1} \u{2026} \u{2013}", 16 * s, C.down); y = y + 26 * s
    SKIN.text(cx, y, "body 12 1.00 1.05 1.10  Jan Feb Mar  12:00 13:00  vol 12.3M", 12 * s, C.cyan)
    y = y + 18 * s
    SKIN.text(cx, y, "body 14 table row NVDA 187.52 +1.30% 45.2M", 14 * s, C.white)
    y = y + 24 * s
    SKIN.text(cx, y, "tag 22 CHOAM  GO  CANCEL  EQUITY", 22 * s, C.yellowKey, {kind = "tag"}); y = y + 30 * s
    SKIN.text(cx, y, "tag 22 Panel title \u{25B2}\u{25BC}", 22 * s, C.white, {kind = "tag"}); y = y + 38 * s
    SKIN.text(cx, y, "$187.52 \u{25B2} +1.30%", 30 * s, C.up, {kind = "display"}); y = y + 42 * s
    SKIN.text(cx, y, "$41,320.18 \u{25BC} -2.1%", 30 * s, C.down, {kind = "display"}); y = y + 42 * s
    SKIN.text(cx, y, "ALERT  CHOAM", 30 * s, C.amber, {kind = "display"}); y = y + 48 * s
    -- the command well
    local wy = y
    SKIN.nine("well", cx, wy, cx + 460 * s, wy + 40 * s)
    SKIN.text(cx + 12 * s, wy, "NVDA US Equity GP", 16 * s, C.amber, {kind = "mono", vcenter = 40 * s})
    y = wy + 54 * s
    -- tabs, chip, toast, tape, tooltip, scrollbar
    SKIN.nine("tab", cx, y, cx + 90 * s, y + 30 * s)
    SKIN.text(cx + 45 * s, y, "Tab", 15 * s, C.white, {kind = "tag", align = "center", vcenter = 30 * s})
    SKIN.nine("tab_on", cx + 100 * s, y, cx + 190 * s, y + 30 * s)
    SKIN.text(cx + 145 * s, y, "Tab on", 15 * s, C.keyInk, {kind = "tag", align = "center", vcenter = 30 * s})
    SKIN.nine("chip", cx + 210 * s, y + 2 * s, cx + 310 * s, y + 28 * s)
    SKIN.text(cx + 260 * s, y + 2 * s, "CHOAM", 14 * s, C.amber, {kind = "tag", align = "center", vcenter = 26 * s})
    SKIN.nine("scrollbar", cx + 330 * s, y - 4 * s, cx + 342 * s, y + 80 * s)
    SKIN.nine("scrollbar_thumb", cx + 330 * s, y + 8 * s, cx + 342 * s, y + 40 * s)
    y = y + 44 * s
    SKIN.nine("toast", cx, y, cx + 230 * s, y + 52 * s)
    SKIN.text(cx + 115 * s, y, "Price alert!", 22 * s, C.white, {kind = "display", align = "center", vcenter = 52 * s})
    SKIN.nine("tooltip", cx + 250 * s, y, cx + 450 * s, y + 52 * s)
    SKIN.text(cx + 350 * s, y, "Tooltip text", 14 * s, C.cyan, {align = "center", vcenter = 52 * s})
    SKIN.nine("tape", x0 + 20 * s, y1 - 56 * s, x1 - 20 * s, y1 - 22 * s)
    SKIN.text(x0 + 32 * s, y1 - 56 * s, "NVDA 187.52 \u{25B2}1.30%   SPX 6,102.4 \u{25BC}0.22%   EURUSD 1.0831", 14 * s,
      C.amber, {vcenter = 34 * s})
    -- keycaps: one row per colour, one column per state
    local kx = x0 + 560 * s
    local ky = y0 + SKIN.titleBar(s) + 14 * s
    local states = {"normal", "hover", "press", "off"}
    for si, st in ipairs(states) do
      SKIN.text(kx + (si - 1) * 118 * s + 5 * s, ky, st, 12 * s, C.cyan)
    end
    ky = ky + 18 * s
    local labels = {yellow = "F8 EQUITY", red = "CANCEL", green = "GO", grey = "MENU"}
    for ci, color in ipairs({"yellow", "red", "green", "grey"}) do
      for si, st in ipairs(states) do
        local bx = kx + (si - 1) * 118 * s
        local by = ky + (ci - 1) * 50 * s
        SKIN.key(color, st, bx, by, bx + 108 * s, by + 38 * s, labels[color])
      end
    end
    -- icons: normal state, then a hover and an off sample
    local iy = ky + 4 * 50 * s + 16 * s
    for i, name in ipairs(ICONS) do
      local col_, row = (i - 1) % 11, math.floor((i - 1) / 11)
      SKIN.icon(name, kx + col_ * 44 * s, iy + row * 44 * s, 36 * s, "normal")
    end
    iy = iy + 2 * 44 * s + 6 * s
    SKIN.icon("search", kx, iy, 36 * s, "hover")
    SKIN.icon("star", kx + 44 * s, iy, 36 * s, "press")
    SKIN.icon("flash", kx + 88 * s, iy, 36 * s, "off")
    -- the cursor
    local ctex = tex.cursor
    local cur = SKIN.atlas and SKIN.atlas.cursor
    if ctex and cur then
      SKIN.D.hudImageUV(kx + 160 * s, iy - 6 * s, kx + 208 * s, iy + 42 * s, ctex, 0, 0, 1, 1, col(0xFFFFFF, 1))
    end
  end

  -- CHOAM.debugSwatch(true) shows the sheet, (false) hides it, () only reports; returns whether it is shown.
  function SKIN.debugSwatch(on)
    if on == nil then return swatchHandle ~= nil end
    if on and not swatchHandle then
      if not (wum.draw and wum.draw.on) then return false end
      swatchHandle = wum.draw.on("screen", U.guard("swatch", drawSwatch))
    elseif not on and swatchHandle then
      wum.draw.off(swatchHandle)
      swatchHandle = nil
    end
    return swatchHandle ~= nil
  end
  CHOAM.debugSwatch = SKIN.debugSwatch
end
