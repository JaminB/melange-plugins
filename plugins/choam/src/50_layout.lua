-- LAYOUT (src/50_layout.lua): where the terminal sits. The scale, the scene key the placement is remembered under
-- (menu, lobby, match), the window rect per scene (fractions of the game window in wum.storage, so a resolution change
-- keeps it), the split (1, 2 or 4 panels) and the maximised panel, and the pure rect arithmetic the shell draws from:
-- the title band, the panel grid, the status strip and the F-key bar. It never draws and never claims regions.
do
  local STORE_KEY = "layout.v1"
  local SPLITS = {[1] = true, [2] = true, [4] = true}
  -- The default window per scene, as fractions of the game window: about 92 % in menus and lobbies, 70 % in a match
  -- (choam.md 6.2).
  local DEFAULT = {
    menu = {x = 0.04, y = 0.04, w = 0.92, h = 0.92},
    lobby = {x = 0.04, y = 0.04, w = 0.92, h = 0.92},
    match = {x = 0.15, y = 0.12, w = 0.70, h = 0.74},
  }
  local MIN_W, MIN_H = 560, 380            -- reference pixels (1080p, scale 1)
  LAYOUT.MIN_W, LAYOUT.MIN_H = MIN_W, MIN_H
  -- Reference sizes (1080p, scale 1) of the fixed bands.
  LAYOUT.REF = {pad = 12, gap = 8, status = 24, fbar = 50, panelTitle = 30, cmd = 34, grip = 22, tape = 36}

  -- A millisecond clock for animations, the caret and double-click timing (os.clock is wall time in the game).
  function U.now() return os.clock() * 1000 end

  -- Below 1080p the terminal stops shrinking at 0.8 (1280x720 would be 0.67): its smallest text stays above 10
  -- real pixels, and the panels show a little less instead.
  LAYOUT.MIN_SCALE = 0.8
  local function baseScale(h) return U.clamp((h or 1080) / 1080, LAYOUT.MIN_SCALE, 2.5) end
  LAYOUT.baseScale = baseScale

  function LAYOUT.windowSize()
    local ok, w, h = pcall(wum.render.windowSize)
    if not ok or type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then return 1920, 1080 end
    return w, h
  end

  -- The layout scale: the window height against 1080p, times the "Terminal size" setting.
  function LAYOUT.scale()
    local _, h = LAYOUT.windowSize()
    return baseScale(h) * (CFG.get("uiScale") or 100) / 100
  end

  ---------------------------------------------------------------- scene

  -- A match runs (the attract demo included): no frontend cursor, so the window needs pointer mode to be clicked.
  function LAYOUT.inMatch()
    local okM, inMatch = pcall(wum.game.inMatch)
    if okM and inMatch then return true end
    local okS, sc = pcall(wum.game.scene)
    return okS and sc == "match"
  end

  -- The attract demo the idle main menu starts by itself.
  function LAYOUT.attract()
    local ok, u = pcall(wum.game.ui)
    return ok and type(u) == "table" and u.attract == true
  end

  -- "match" (a real match), "lobby" (an online session outside the match) or "menu" (the frontend: the main menu and
  -- the local game screens, and the attract demo the idle menu starts behind an open terminal). The placement is
  -- remembered per scene key.
  function LAYOUT.scene()
    if LAYOUT.inMatch() then return LAYOUT.attract() and "menu" or "match" end
    local okO, online = pcall(wum.game.online)
    if okO and online then return "lobby" end
    return "menu"
  end

  ---------------------------------------------------------------- stored placement

  local saved = nil

  local function sanitizePlace(p, def)
    local out = {}
    for _, k in ipairs{"x", "y", "w", "h"} do
      local v = type(p) == "table" and U.num(p[k]) or nil
      out[k] = v and U.clamp(v, 0, 1) or def[k]
    end
    out.w = U.clamp(out.w, 0.2, 1)
    out.h = U.clamp(out.h, 0.2, 1)
    out.x = U.clamp(out.x, 0, 1 - out.w)
    out.y = U.clamp(out.y, 0, 1 - out.h)
    local sp = type(p) == "table" and math.tointeger(p.split) or nil
    out.split = (sp and SPLITS[sp]) and sp or nil
    local mx = type(p) == "table" and math.tointeger(p.max) or nil
    out.max = (mx and mx >= 1 and mx <= 4) and mx or nil
    return out
  end

  local function load()
    if saved then return saved end
    local ok, v = pcall(wum.storage.get, STORE_KEY)
    saved = {}
    for scene, def in pairs(DEFAULT) do
      saved[scene] = sanitizePlace(ok and type(v) == "table" and v[scene] or nil, def)
    end
    return saved
  end

  local function store()
    local ok, err = pcall(wum.storage.set, STORE_KEY, saved)
    if not ok then U.log("warn", "could not save the layout", err) end
  end

  -- Forgets the cached copy (tests, and a hot reload reading the file again).
  function LAYOUT.reload() saved = nil end

  -- The placement of a scene: {x, y, w, h (fractions), split, max}. split falls back to the "Panels when the
  -- terminal opens" setting.
  function LAYOUT.place(scene)
    local p = load()[scene or "menu"] or load().menu
    return p
  end

  function LAYOUT.split(scene)
    local p = LAYOUT.place(scene)
    return p.split or tonumber(CFG.get("panelsDefault")) or 4
  end

  function LAYOUT.setSplit(scene, n)
    n = math.tointeger(n)
    if not (n and SPLITS[n]) then return false end
    local p = LAYOUT.place(scene)
    p.split, p.max = n, nil
    store()
    return true
  end

  function LAYOUT.maximised(scene) return LAYOUT.place(scene).max end

  -- Maximise panel i, or restore (i = nil, or the panel already maximised).
  function LAYOUT.toggleMax(scene, i)
    local p = LAYOUT.place(scene)
    if i == nil or p.max == i then p.max = nil else p.max = i end
    store()
    return p.max
  end

  -- The window rect of a scene in pixels for a game window of W x H, kept inside it and at least the minimum size.
  function LAYOUT.windowRect(scene, W, H, s)
    if not W then W, H = LAYOUT.windowSize() end
    s = s or LAYOUT.scale()
    local p = LAYOUT.place(scene)
    local w = math.min(math.max(p.w * W, MIN_W * s), W)
    local h = math.min(math.max(p.h * H, MIN_H * s), H)
    local x = U.clamp(p.x * W, 0, W - w)
    local y = U.clamp(p.y * H, 0, H - h)
    return x, y, x + w, y + h
  end

  -- Stores a window rect in pixels (after a drag or a resize) for a scene.
  function LAYOUT.setWindowRect(scene, x0, y0, x1, y1, W, H)
    if not W then W, H = LAYOUT.windowSize() end
    local p = LAYOUT.place(scene)
    local np = sanitizePlace({x = x0 / W, y = y0 / H, w = (x1 - x0) / W, h = (y1 - y0) / H, split = p.split,
      max = p.max}, DEFAULT[scene] or DEFAULT.menu)
    for k, v in pairs(np) do p[k] = v end
    p.split, p.max = np.split, np.max
    store()
    return LAYOUT.windowRect(scene, W, H)
  end

  -- Back to the default placement of a scene (keeps the split).
  function LAYOUT.resetPlace(scene)
    local p = LAYOUT.place(scene)
    local def = DEFAULT[scene] or DEFAULT.menu
    p.x, p.y, p.w, p.h, p.max = def.x, def.y, def.w, def.h, nil
    store()
  end

  ---------------------------------------------------------------- rect arithmetic (pure)

  -- The bands of a window rect: {title = {..}, body = {..}, status = {..}, fbar = {..}, grip = {..}} each {x0, y0, x1,
  -- y1}. tb is the title band height (SKIN.titleBar(s)).
  function LAYOUT.bands(x0, y0, x1, y1, s, tb)
    local R = LAYOUT.REF
    local pad = R.pad * s
    local t = {x0, y0, x1, y0 + tb}
    local fb = {x0 + pad, y1 - pad - R.fbar * s, x1 - pad, y1 - pad}
    local st = {x0 + pad, fb[2] - R.gap * s - R.status * s, x1 - pad, fb[2] - R.gap * s}
    local body = {x0 + pad, y0 + tb + pad, x1 - pad, st[2] - R.gap * s}
    local g = R.grip * s
    local grip = {x1 - g, y1 - g, x1, y1}
    return {title = t, body = body, status = st, fbar = fb, grip = grip}
  end

  -- The panel rects inside a body rect: {[i] = {x0, y0, x1, y1}} for the panels shown. split 1 shows the active
  -- panel; 2 shows panels 1 and 2 side by side; 4 shows a 2 x 2 grid. A maximised panel takes the whole body alone.
  function LAYOUT.panelRects(bx0, by0, bx1, by1, split, max, active, gap)
    gap = gap or 0
    local out = {}
    if max then
      out[max] = {bx0, by0, bx1, by1}
      return out
    end
    if split == 1 then
      out[active or 1] = {bx0, by0, bx1, by1}
    elseif split == 2 then
      local mx = (bx0 + bx1) / 2
      out[1] = {bx0, by0, mx - gap / 2, by1}
      out[2] = {mx + gap / 2, by0, bx1, by1}
    else
      local mx, my = (bx0 + bx1) / 2, (by0 + by1) / 2
      out[1] = {bx0, by0, mx - gap / 2, my - gap / 2}
      out[2] = {mx + gap / 2, by0, bx1, my - gap / 2}
      out[3] = {bx0, my + gap / 2, mx - gap / 2, by1}
      out[4] = {mx + gap / 2, my + gap / 2, bx1, by1}
    end
    return out
  end

  -- Inside a panel rect: the title tab, the command well and the content area.
  function LAYOUT.panelParts(x0, y0, x1, y1, s)
    local R = LAYOUT.REF
    local inset = 10 * s
    local title = {x0, y0, x1, y0 + R.panelTitle * s}
    local cmd = {x0 + inset, title[4] + 5 * s, x1 - inset, title[4] + 5 * s + R.cmd * s}
    local content = {x0 + inset, cmd[4] + 6 * s, x1 - inset, y1 - inset}
    return {title = title, cmd = cmd, content = content}
  end

  -- The tape strip while the terminal is closed or collapsed in a match: centred at the top of the game window.
  function LAYOUT.tapeRect(W, H, s)
    local w = math.min(W * 0.62, 1200 * s)
    local h = LAYOUT.REF.tape * s
    local x0 = (W - w) / 2
    local y0 = 6 * s
    return x0, y0, x0 + w, y0 + h
  end

  -- The CHOAM chip in menus and lobbies: the top-right corner.
  function LAYOUT.chipRect(W, H, s)
    local w, h = 132 * s, 40 * s
    return W - w - 16 * s, 14 * s, W - 16 * s, 14 * s + h
  end
end
