-- shell: the panel frame (1280x800 at 1080p): the header (title, preset, change count, the agreed chip, undo, close),
-- the mode cards, the tabs with the global search, the tab body, the footer, the re-base modal, and the compact
-- read-only card of a match. The tab bodies are registered with SHELL.setTab, so the fragments that edit rules, weapons
-- and settings plug in without touching this file; until then each tab lists the changes made to its kind of value.
do
  local C = SKIN.C
  local FX = SHELL.fx
  local DESIGN_W, DESIGN_H = 1280, 800
  local MAX_FRACTION = 0.92
  local MIN_TEXT_SCALE = 0.8        -- below 1080p the panel stops shrinking with the window (while it still fits)
  local CARD_W, CARD_H, CARD_GAP = 180, 96, 12
  local CARD_ART_ASPECT = 2         -- a mode's card PNG is 2:1 (at most 512x256)

  local open = false
  local cardOpen = false            -- the in-match card (F8 in a match)
  local modal = nil                 -- {kind = "rebase", mode, n}
  local modeScroll, scrollTo = 0, true
  local search = W.newText("shell.search", "")
  local bodyScroll = {}
  local tip = nil                   -- a tooltip to draw last: {text, x, y}
  local cardTex = {}
  local lastMode = nil
  local openedAt, tabAt = nil, nil  -- when the panel opened and when the tab changed (their short fades)
  local pickedAt = nil              -- when the mode changed while the panel was open (the selected card's pop)

  SHELL.tab = "rules"

  function SHELL.isOpen() return open end

  -- A tooltip for this frame (the tab bodies call it while the cursor is over a row): drawn last, over everything.
  function SHELL.setTip(text, x, y)
    tip = {text = text, x = x, y = y}
  end

  function SHELL.setOpen(on)
    on = on and true or false
    if on == open then return open end
    open = on
    if on then
      ST.refresh()
      ST.doc()
      ST.sync()
      cardTex = {}
      if not LOBBY.hasBaseline() then LOBBY.markSeen() end
      scrollTo = true
      openedAt, tabAt, pickedAt = U.now(), nil, nil
      FX.forget()
    else
      modal = nil
      LOBBY.markSeen()
    end
    U.emit("shell.open", open)
    return open
  end

  function SHELL.toggle() return SHELL.setOpen(not open) end

  -- The layout scale: the window height over 1080 times the uiScale setting, kept so the panel is at most 92 % of
  -- the window in both directions. Below 1080p the scale stops following the window at 0.8, so the text of a
  -- 1280x720 window stays readable (the panel then fills more of the window instead of shrinking with it).
  function SHELL.scale()
    local ww, wh = wum.render.windowSize()
    local base = U.clamp(wh / 1080, MIN_TEXT_SCALE, 2.5) * CFG.get("uiScale") / 100
    return math.min(base, MAX_FRACTION * wh / DESIGN_H, MAX_FRACTION * ww / DESIGN_W)
  end

  -- x0, y0, x1, y1 of the panel, centred.
  function SHELL.rect(s)
    s = s or SHELL.scale()
    local ww, wh = wum.render.windowSize()
    local w, h = DESIGN_W * s, DESIGN_H * s
    local x0, y0 = math.floor((ww - w) / 2), math.floor((wh - h) / 2)
    return x0, y0, x0 + w, y0 + h
  end

  ---------------------------------------------------------------- tabs and search

  local tabs = {}

  -- def: {label, order, draw(x0, y0, x1, y1, ctx), count(query) -> n (optional), show() -> bool (optional)}
  function SHELL.setTab(id, def)
    def.id = id
    tabs[id] = def
  end

  function SHELL.tabList()
    local out = {}
    for _, t in pairs(tabs) do
      if not t.show or t.show() then out[#out + 1] = t end
    end
    table.sort(out, function(a, b)
      if (a.order or 50) ~= (b.order or 50) then return (a.order or 50) < (b.order or 50) end
      return a.id < b.id
    end)
    return out
  end

  -- A tooltip drawn last, above everything: text near x, y (a tab uses it for a cell's help).
  function SHELL.setTip(text, x, y)
    if type(text) == "string" and text ~= "" then tip = {text = text, x = x, y = y} end
  end

  -- Offers a key to the current tab (def.key(name, event) -> true when it used it). The panel calls it for every key
  -- press while no modal is open.
  function SHELL.tabKey(key, e)
    local t = tabs[SHELL.tab]
    if not (open and t and t.key) or modal then return false end
    return t.key(key, e) == true
  end

  function SHELL.selectTab(id)
    if tabs[id] then
      if SHELL.tab ~= id then tabAt = U.now() end
      SHELL.tab = id
      U.emit("shell.tab", id)
    end
  end

  -- The next (dir 1) or previous (dir -1) shown tab, wrapping: Ctrl+Tab and Ctrl+Shift+Tab reach every tab without
  -- the mouse.
  function SHELL.cycleTab(dir)
    local list = SHELL.tabList()
    if #list == 0 then return nil end
    local at = 1
    for i, t in ipairs(list) do
      if t.id == SHELL.tab then at = i end
    end
    local t = list[(at - 1 + (dir < 0 and -1 or 1)) % #list + 1]
    SHELL.selectTab(t.id)
    return t.id
  end

  function SHELL.query()
    return (search.text or ""):lower():match("^%s*(.-)%s*$")
  end

  function SHELL.setQuery(text)
    search.text = text or ""
    search.caret, search.anchor = #search.text, nil
  end

  -- true when the query is empty or any of the strings contains it (plain, case-insensitive).
  function SHELL.matches(q, ...)
    if q == nil or q == "" then return true end
    for i = 1, select("#", ...) do
      local v = select(i, ...)
      if type(v) == "string" and v:lower():find(q, 1, true) then return true end
    end
    return false
  end

  function SHELL.focusSearch()
    if modal or not open then return false end
    return W.focusText(search)
  end

  function SHELL.ctx()
    return {readonly = ST.readonly(), isNew = LOBBY.isNew, query = SHELL.query()}
  end

  -- Jumps to the tab a change belongs on.
  function SHELL.showChange(c)
    SHELL.setQuery("")
    SHELL.selectTab(ST.TAB_OF[c.kind] or "rules")
  end

  ---------------------------------------------------------------- the default tab bodies: a list of changes

  local function pathOf(c) return c.path or (c.kind .. "." .. tostring(c.key)) end

  local function rowsOf(kinds, q)
    local rows = {}
    for _, c in ipairs((ST.changes(ST.view()))) do
      if kinds[c.kind] then
        local label, value = ST.rowTexts(c)
        if SHELL.matches(q, label, tostring(c.key), tostring(c.field), value) then rows[#rows + 1] = {c, label, value} end
      end
    end
    return rows
  end

  local function changesBody(id, kinds, emptyText)
    return function(x0, y0, x1, y1, ctx)
      local s = SKIN.s
      local rows = rowsOf(kinds, ctx.query)
      local rowH, pad = 38 * s, 16 * s
      local rid = "shell.body." .. id
      W.region(rid, x0, y0, x1, y1, "arrow")
      if #rows == 0 then
        local msg = emptyText
        if ctx.query ~= "" then msg = "Nothing matches \"" .. ctx.query .. "\"."
        elseif not ST.view() then msg = "The host has not published any rules yet." end
        SKIN.text((x0 + x1) / 2, y0 + 40 * s, msg, 20 * s, C.offText, {align = "center", maxWidth = x1 - x0 - 2 * pad})
        return
      end
      local total = #rows * rowH
      local maxScroll = math.max(0, total - (y1 - y0) + pad)
      local sc = U.clamp((bodyScroll[id] or 0) - W.wheel(rid) * rowH, 0, maxScroll)
      bodyScroll[id] = sc
      for i, r in ipairs(rows) do
        local ry = y0 + pad * 0.5 + (i - 1) * rowH - sc
        if ry + rowH > y0 and ry < y1 then
          local c, label, value = r[1], r[2], r[3]
          local new = ctx.isNew(pathOf(c))
          if new then SKIN.rect(x0 + pad * 0.5, ry, x1 - pad * 0.5, ry + rowH - 2 * s, C.gold, 0.22)
          elseif i % 2 == 0 then SKIN.rect(x0 + pad * 0.5, ry, x1 - pad * 0.5, ry + rowH - 2 * s, C.black, 0.12) end
          local dot = 10 * s
          SKIN.rect(x0 + pad, ry + (rowH - dot) / 2, x0 + pad + dot, ry + (rowH + dot) / 2, new and C.title or C.gold)
          SKIN.text(x0 + pad + 24 * s, ry, label, 19 * s, new and C.title or C.cream,
            {vcenter = rowH, maxWidth = (x1 - x0) * 0.5})
          SKIN.text(x1 - pad - 6 * s, ry, value, 19 * s, new and C.title or C.gold,
            {align = "right", vcenter = rowH, maxWidth = (x1 - x0) * 0.4})
        end
      end
    end
  end

  local function defaultTab(id, label, order, kinds, emptyText)
    SHELL.setTab(id, {label = label, order = order, draw = changesBody(id, kinds, emptyText),
      count = function(q) return #rowsOf(kinds, q) end})
  end

  defaultTab("rules", "Rules", 10, {mode = true, scheme = true}, "No rule changes: the mode's own values apply.")
  defaultTab("weapons", "Weapons", 20, {weapon = true}, "No weapon changes: the mode's own weapons apply.")
  defaultTab("mode", "Mode", 30, {setting = true}, "No mode setting changes.")

  ---------------------------------------------------------------- mode cards

  local SIGIL = {0x7A3B2E, 0x2E5B7A, 0x5B7A2E, 0x6B2E7A, 0x7A6B2E, 0x2E7A6B}

  local function hashOf(str)
    local h = 0
    for i = 1, #str do h = (h * 31 + str:byte(i)) % 1000003 end
    return h
  end

  -- The Classic card shows three of the game's own weapon icons (the core draws them from the game's files at run
  -- time; the plugin ships none). Until they are read, and on a build without them, it shows its initial.
  local CLASSIC_ICONS = {"Bazooka", "Grenade", "Sheep"}
  local iconOpts = {state = "normal", fallback = false}

  local function weaponRow(icons, x0, y0, x1, y1)
    local f = wum.draw.weaponIcon
    if type(f) ~= "function" then return false end
    local hh = y1 - y0
    local size = hh * 0.9
    local gap = size * 0.3
    local x = (x0 + x1) / 2 - (#icons * size + (#icons - 1) * gap) / 2
    local y = y0 + (hh - size) / 2
    local drawn = 0
    iconOpts.tint = SKIN.col(0xFFFFFF)
    for _, name in ipairs(icons) do
      local ok, r = pcall(f, name, x, y, x + size, y + size, iconOpts)
      if ok and r == true then drawn = drawn + 1 end
      x = x + size + gap
    end
    return drawn > 0
  end

  -- The card art of a mode with no card picture: a tinted field, three strokes and the initial (or `icons`).
  local function sigil(id, title, x0, y0, x1, y1, icons)
    local h = hashOf(id)
    SKIN.rect(x0, y0, x1, y1, SIGIL[h % #SIGIL + 1])
    SKIN.rect(x0, y0, x1, y0 + (y1 - y0) * 0.35, 0xFFFFFF, 0.08)
    local line = SKIN.col(0xFFFFFF, 0.18)
    local w, hh = x1 - x0, y1 - y0
    for i = 0, 2 do
      local k = (h // (i + 1)) % 5
      wum.draw.hudLine(x0 + w * (0.1 + 0.25 * i), y1, x0 + w * (0.3 + 0.25 * i + k * 0.04), y0, line,
        math.max(1, SKIN.s * 2))
    end
    if icons and weaponRow(icons, x0, y0, x1, y1) then return end
    local initial = U.trim(title, 1)
    if #initial == 1 then initial = initial:upper() end
    SKIN.text((x0 + x1) / 2, y0, initial == "" and "?" or initial, hh * 0.78, C.cream,
      {kind = "display", align = "center", vcenter = hh})
  end

  local function textureOf(m)
    if not m.hasCard then return nil end
    local v = cardTex[m.id]
    if v == nil then
      v = false
      local f = wum.rules.cardTexture
      if type(f) == "function" then
        local ok, id = pcall(f, m.id)
        if ok and id then v = id end
      end
      cardTex[m.id] = v
    end
    return v or nil
  end

  local function lockCount(m)
    local n = 0
    for _ in pairs(type(m.lock) == "table" and m.lock or {}) do n = n + 1 end
    return n
  end

  -- {classic = true} for the Classic card (when any vanilla style exists), then one {mode} per other mode.
  local function strip()
    local list = {}
    for _, m in ipairs(ST.modes()) do
      if m.kind == "vanilla" then
        list[1] = {classic = true}
        break
      end
    end
    for _, m in ipairs(ST.modes()) do
      if m.kind ~= "vanilla" then list[#list + 1] = {mode = m} end
    end
    return list
  end

  local function drawCard(c, x0, y0, x1, y1, selected, enabled, curMode)
    local s = SKIN.s
    local id = "shell.card." .. (c.classic and "classic" or c.mode.id)
    W.region(id, x0, y0, x1, y1, enabled and "hand" or "arrow")
    local st = W.state(id, x0, y0, x1, y1, enabled)
    -- a card under the cursor lifts a little (its region stays where it is)
    if st == "hover" and not selected then
      y0, y1 = y0 - 3 * s, y1 - 3 * s
    end
    local title, blurb, m
    if c.classic then
      title = "CLASSIC"
      if curMode and curMode.kind == "vanilla" then blurb = curMode.title or "Standard" else blurb = "Standard and more" end
    else
      m = c.mode
      title = tostring(m.title or m.id):upper()
      blurb = m.blurb or ""
    end
    SKIN.nine(selected and "btn_press" or (st == "hover" and "btn_hover" or "panel_dark"), x0, y0, x1, y1)
    local ax0, ay0, ax1, ay1 = x0 + 6 * s, y0 + 6 * s, x1 - 6 * s, y0 + 44 * s
    local tex = m and textureOf(m) or nil
    if tex then
      -- a card is 2:1 (at most 512x256): show its middle band at the strip's shape instead of squashing it
      local box = (ax1 - ax0) / math.max(1, ay1 - ay0)
      local u0, v0, u1, v1 = 0, 0, 1, 1
      if box > CARD_ART_ASPECT then
        v0 = (1 - CARD_ART_ASPECT / box) / 2
        v1 = 1 - v0
      else
        u0 = (1 - box / CARD_ART_ASPECT) / 2
        u1 = 1 - u0
      end
      wum.draw.hudImageUV(ax0, ay0, ax1, ay1, tex, u0, v0, u1, v1, SKIN.col(0xFFFFFF, 1))
    else
      sigil(c.classic and "classic" or m.id, c.classic and "C" or (m.title or m.id), ax0, ay0, ax1, ay1,
        c.classic and CLASSIC_ICONS or nil)
    end
    if m then
      local bx = ax0 + 4 * s
      if m.kind == "declared" then bx = bx + SKIN.badge(bx, ay0 + 3 * s, "MOD", 10 * s, C.seek) + 4 * s end
      local locks = lockCount(m)
      if locks > 0 then SKIN.badge(bx, ay0 + 3 * s, "LOCKS " .. locks, 10 * s, C.gold) end
    end
    SKIN.text(x0 + 10 * s, y0 + 44 * s, title, 17 * s, enabled and C.title or C.offText,
      {kind = "display", maxWidth = (x1 - x0) - 20 * s, vcenter = 22 * s})
    for i, ln in ipairs(SKIN.wrap(blurb, 12 * s, "body", (x1 - x0) - 20 * s, 2)) do
      SKIN.text(x0 + 10 * s, y0 + 64 * s + (i - 1) * 14 * s, ln, 12 * s, enabled and C.cream or C.offText)
    end
    if selected then
      -- the ring pops outwards when the mode was just picked, then settles on the card
      local grow = (1 - FX.ease(pickedAt, FX.POP_MS)) * 7 * s
      FX.ring(x0 - grow, y0 - grow, x1 + grow, y1 + grow, C.title)
    end
    if (st == "hover" or (not enabled and W.inside(x0, y0, x1, y1))) and blurb ~= "" then
      tip = {text = (c.classic and "Vanilla game styles. " or "") .. blurb, x = x0, y = y1 + 8 * s}
    end
    return W.clicked(id) ~= nil and enabled
  end

  local function pickClassic(x0, y0, x1, y1, curId)
    local items = {}
    for _, m in ipairs(ST.modes()) do
      if m.kind == "vanilla" then
        items[#items + 1] = {label = m.title or m.id, value = m.id, on = m.id == curId}
      end
    end
    W.togglePopover("shell.classic", x0, y0, x1, y1, items, function(id) ST.pickMode(id) end, "Game styles")
  end

  local function drawModes(px, py, s, ro)
    local x0, y0 = px + 28 * s, py + 84 * s
    local x1 = px + (DESIGN_W - 28) * s
    local curMode, curId = ST.viewMode()
    local cards = strip()
    if #cards == 0 then
      SKIN.text(x0, y0 + 30 * s, "The rules registry is not ready yet.", 20 * s, C.offText)
      return
    end
    local arrow = 34 * s
    local vx0, vx1 = x0 + arrow + 6 * s, x1 - arrow - 6 * s
    local step = (CARD_W + CARD_GAP) * s
    local maxScroll = math.max(0, #cards * step - CARD_GAP * s - (vx1 - vx0))
    local selected = 1
    for i, c in ipairs(cards) do
      if (c.classic and curMode and curMode.kind == "vanilla") or (c.mode and c.mode.id == curId) then selected = i end
    end
    if curId ~= lastMode then
      if lastMode ~= nil then pickedAt = U.now() end
      lastMode = curId
      scrollTo = true
    end
    if scrollTo then
      scrollTo = false
      local cx0 = (selected - 1) * step
      if cx0 < modeScroll then modeScroll = cx0
      elseif cx0 + CARD_W * s > modeScroll + (vx1 - vx0) then modeScroll = cx0 + CARD_W * s - (vx1 - vx0) end
    end
    W.region("shell.modes", vx0, y0, vx1, y0 + CARD_H * s, "arrow")
    modeScroll = U.clamp(modeScroll - W.wheel("shell.modes") * step, 0, maxScroll)
    local ay = y0 + (CARD_H * s - arrow) / 2
    if W.iconButton("shell.modes.prev", "prev", x0, ay, arrow, modeScroll > 0) then
      modeScroll = U.clamp(modeScroll - step, 0, maxScroll)
    end
    if W.iconButton("shell.modes.next", "next", x1 - arrow, ay, arrow, modeScroll < maxScroll) then
      modeScroll = U.clamp(modeScroll + step, 0, maxScroll)
    end
    SKIN.clip(vx0 - 4 * s, y0 - 8 * s, vx1 + 4 * s, y0 + CARD_H * s + 12 * s)
    for i, c in ipairs(cards) do
      local cx0 = vx0 + (i - 1) * step - modeScroll
      local cx1 = cx0 + CARD_W * s
      if cx1 > vx0 - 4 * s and cx0 < vx1 + 4 * s then
        if drawCard(c, cx0, y0, cx1, y0 + CARD_H * s, i == selected, not ro, curMode) then
          if c.classic then pickClassic(cx0, y0, cx1, y0 + CARD_H * s, curId) else ST.pickMode(c.mode.id) end
        end
      end
    end
    SKIN.clipEnd()
    W.isOpen("shell.classic")
  end

  ---------------------------------------------------------------- header, tabs, footer

  local function countText(n)
    return n == 0 and "No changes" or (n .. (n == 1 and " change" or " changes"))
  end

  local function drawHeader(px, py, s, ro)
    local title = ro and "HOST'S RULES (read-only)" or "LANDSRAAD"
    SKIN.text(px + 28 * s, py + 14 * s, title, (ro and 28 or 34) * s, C.title, {kind = "display", maxWidth = 420 * s})
    local view = ST.view()
    if not ro then
      -- the preset loaded or saved last names the draft (a Save as leaves the draft's own name unchanged)
      local pname = (ST.preset and ST.preset.name) or (view and view.name)
      local label = "Preset: " .. (pname and tostring(pname) or "none")
      local bx0, by0, bx1, by1 = px + 450 * s, py + 14 * s, px + 720 * s, py + 58 * s
      if W.button("shell.preset", bx0, by0, bx1, by1, label, {size = 18 * s}) then
        local items = {}
        for _, p in ipairs(ST.builtinPresets()) do
          items[#items + 1] = {label = "Built-in: " .. tostring(p.label or p.id), value = "b:" .. p.id,
            on = ST.preset ~= nil and ST.preset.builtin == p.id}
        end
        for _, p in ipairs(ST.userPresets()) do
          items[#items + 1] = {label = tostring(p.name or p.slug), value = "u:" .. tostring(p.slug),
            on = ST.preset ~= nil and ST.preset.slug == p.slug, enabled = p.valid ~= false}
        end
        if #items == 0 then items[1] = {label = "No presets yet", value = "", enabled = false} end
        W.togglePopover("shell.preset", bx0, by0, bx1, by1, items, function(v)
          if v:sub(1, 2) == "b:" then ST.loadBuiltin(v:sub(3)) elseif v:sub(1, 2) == "u:" then ST.loadPreset(v:sub(3)) end
        end, "Presets")
      end
      W.isOpen("shell.preset")
    end
    local _, n = ST.changes(view)
    -- (a peer has no preset button: its count sits next to the title and has room for "(3 new)")
    local cx, dot = px + (ro and 470 or 736) * s, 12 * s
    -- the dot swells for a moment when the count changes
    local bump = FX.flash("shell.count", n) * 5 * s
    SKIN.rect(cx - bump, py + 28 * s - bump, cx + dot + bump, py + 28 * s + dot + bump, n > 0 and C.gold or C.light2)
    local ctext = countText(n)
    if ro then
      local fresh = LOBBY.newCount()
      if fresh > 0 then ctext = ctext .. " (" .. fresh .. " new)" end
    end
    SKIN.text(cx + 20 * s, py + 14 * s, ctext, 19 * s, n > 0 and C.gold or C.cream,
      {kind = "display", vcenter = 44 * s, maxWidth = (ro and 440 or 170) * s})
    if LOBBY.inLobby() then
      local a, m = LOBBY.agreed()
      SKIN.badge(px + 940 * s, py + 22 * s, "Agreed " .. a .. "/" .. m, 17 * s, a == m and C.ok or C.warn)
    end
    if W.button("shell.undo", px + 1100 * s, py + 14 * s, px + 1206 * s, py + 58 * s, "Undo",
      {size = 18 * s, enabled = not ro and ST.undoDepth() > 0}) then
      ST.undo()
    end
  end

  -- How many changes sit behind each tab, per change list (the list of a document is cached by ST.changes).
  local tabCounts = setmetatable({}, {__mode = "k"})

  function SHELL.tabCounts(list)
    local hit = tabCounts[list]
    if hit then return hit end
    hit = {}
    for _, c in ipairs(list) do
      local id = ST.TAB_OF[c.kind] or "rules"
      hit[id] = (hit[id] or 0) + 1
    end
    tabCounts[list] = hit
    return hit
  end

  local function drawTabs(px, py, s)
    local list = SHELL.tabList()
    local cur = tabs[SHELL.tab] and SHELL.tab or (list[1] and list[1].id)
    SHELL.tab = cur
    local counts = SHELL.tabCounts((ST.changes(ST.view())))
    local x = px + 28 * s
    for _, t in ipairs(list) do
      if W.button("shell.tab." .. t.id, x, py + 206 * s, x + 128 * s, py + 250 * s, t.label,
        {size = 19 * s, on = t.id == cur}) then
        SHELL.selectTab(t.id)
      end
      -- the changes behind the tab, on its corner
      local n = counts[t.id]
      if n then FX.count(x + 132 * s, py + 198 * s, n, C.seek) end
      x = x + 136 * s
    end
    local sx0, sx1 = px + 900 * s, px + 1252 * s
    local r = W.textbox(search, sx0, py + 208 * s, sx1, py + 248 * s, {placeholder = "Search...  (Ctrl+F)", size = 18 * s})
    if r == "submit" then W.blur() end
    -- another tab has matches when this one has none
    local q = SHELL.query()
    if q ~= "" and tabs[cur] and (not tabs[cur].count or tabs[cur].count(q) == 0) then
      for _, t in ipairs(list) do
        local n = (t.id ~= cur and t.count) and t.count(q) or 0
        if n > 0 then
          if W.link("shell.hint", sx0 - 12 * s, py + 218 * s, n .. (n == 1 and " match in " or " matches in ") .. t.label,
            17 * s, {align = "right"}) then
            SHELL.selectTab(t.id)
          end
          break
        end
      end
    end
    return cur
  end

  local function drawFooter(px, py, s, ro)
    local y0, y1 = py + 736 * s, py + 784 * s
    local _, n = ST.changes(ST.view())
    -- a peer can never reset or revert: its footer is the story of what the host changed instead
    if not ro then
      if W.button("shell.reset", px + 28 * s, y0, px + 198 * s, y1, "Reset to mode", {size = 18 * s, enabled = n > 0}) then
        ST.resetToMode()
      end
      if W.button("shell.revert", px + 208 * s, y0, px + 398 * s, y1, "Revert to preset",
        {size = 18 * s, enabled = ST.preset ~= nil}) then
        ST.revertPreset()
      end
    end
    local text, rgb
    local st, lob = ST.statusLine(), LOBBY.state()
    if st then
      text, rgb = st.text, st.kind == "error" and C.error or C.cream
    elseif lob.holding and lob.why then
      text, rgb = "Start held: " .. tostring(lob.why), C.warn
    elseif ro and AI.ui and AI.ui.peerBanner() then
      text, rgb = AI.ui.peerBanner(), C.title
    elseif ro then
      local fresh = LOBBY.newLine and LOBBY.newLine(3)
      if fresh then text, rgb = "New from the host: " .. fresh, C.title
      else text, rgb = "Read-only: the host decides these rules.", C.gold end
    else
      local m = ST.viewMode()
      text, rgb = countText(n) .. " from " .. (m and m.title or "the mode") .. ".", C.cream
    end
    if ro then
      SKIN.text(px + 32 * s, y0, text, 18 * s, rgb, {vcenter = y1 - y0, maxWidth = 950 * s})
    else
      SKIN.text(px + 416 * s, y0, text, 18 * s, rgb, {vcenter = y1 - y0, maxWidth = 570 * s})
    end
    local on = ST.isActive()
    local label = ro and "The host's rules apply" or ("Use these rules: " .. (on and "ON" or "OFF"))
    if W.button("shell.active", px + 1000 * s, y0, px + 1252 * s, y1, label, {size = 18 * s, enabled = not ro, on = on}) then
      ST.setActive(not on)
    end
  end

  ---------------------------------------------------------------- the re-base modal

  function SHELL.askRebase(id, n)
    modal = {kind = "rebase", mode = id, n = n}
  end

  function SHELL.modal() return modal end

  -- "keep", "reset" or "cancel".
  function SHELL.answerModal(choice)
    local m = modal
    if not m then return false end
    modal = nil
    if choice == "cancel" then return true end
    local ok, dropped = ST.rebase(m.mode, choice)
    if ok and choice == "keep" and (dropped or 0) > 0 then
      local mode = ST.mode(m.mode)
      U.emit("toast", {id = "rebase", kind = "info", life = 7000, text = string.format(
        "Kept %d of %d changes; %d do not apply to %s", math.max(m.n - dropped, 0), m.n, dropped,
        mode and mode.title or m.mode)})
    end
    return ok
  end

  local function drawModal(px, py, x1, y1, s)
    local m = modal
    SKIN.rect(px, py, x1, y1, C.black, 0.45)
    W.region("shell.modal.scrim", px, py, x1, y1, "arrow")
    local w, h = 600 * s, 250 * s
    local bx0, by0 = (px + x1) / 2 - w / 2, (py + y1) / 2 - h / 2
    W.region("shell.modal", bx0, by0, bx0 + w, by0 + h, "arrow")
    SKIN.nine("panel", bx0, by0, bx0 + w, by0 + h)
    local mode = ST.mode(m.mode)
    local name = mode and mode.title or m.mode
    SKIN.text(bx0 + 30 * s, by0 + 22 * s, "Change the mode to " .. name .. "?", 26 * s, C.title,
      {kind = "display", maxWidth = w - 60 * s})
    local msg = string.format("Keep your %d change%s on top of %s? Reset starts from the mode's own values.", m.n,
      m.n == 1 and "" or "s", name)
    for i, ln in ipairs(SKIN.wrap(msg, 19 * s, "body", w - 60 * s, 3)) do
      SKIN.text(bx0 + 30 * s, by0 + 72 * s + (i - 1) * 26 * s, ln, 19 * s, C.cream)
    end
    local bw, bh, gap = 150 * s, 46 * s, 16 * s
    local by = by0 + h - bh - 30 * s
    local bx = bx0 + (w - (3 * bw + 2 * gap)) / 2
    local choice
    if W.button("shell.modal.keep", bx, by, bx + bw, by + bh, "Keep", {size = 20 * s, on = true}) then choice = "keep" end
    if W.button("shell.modal.reset", bx + bw + gap, by, bx + 2 * bw + gap, by + bh, "Reset", {size = 20 * s}) then
      choice = "reset"
    end
    if W.button("shell.modal.cancel", bx + 2 * (bw + gap), by, bx + 3 * bw + 2 * gap, by + bh, "Cancel",
      {size = 20 * s}) then
      choice = "cancel"
    end
    if choice then SHELL.answerModal(choice) end
  end

  ---------------------------------------------------------------- the panel

  function SHELL.draw()
    if not open then return end
    local s = SKIN.s
    local x0, y0, x1, y1 = SHELL.rect(s)
    tip = nil
    -- the panel fades in over a light scrim, so it reads against a busy menu or lobby
    local alpha = SKIN.alpha
    local shown = FX.ease(openedAt, FX.OPEN_MS)
    if shown < 1 then SKIN.alpha = alpha * shown end
    local ww, wh = wum.render.windowSize()
    SKIN.rect(0, 0, ww, wh, C.black, 0.2)
    -- one region over the whole panel: a click inside it never reaches the menu underneath
    W.region("shell.panel", x0, y0, x1, y1, "arrow")
    SKIN.nine("panel", x0, y0, x1, y1)
    local ro = ST.readonly()
    W.active = modal == nil
    drawHeader(x0, y0, s, ro)
    local size = 36 * s
    if W.iconButton("shell.close", "close", x1 - size - 18 * s, y0 + 14 * s, size) then SHELL.setOpen(false) end
    drawModes(x0, y0, s, ro)
    local cur = drawTabs(x0, y0, s)
    local bx0, by0, bx1, by1 = x0 + 28 * s, y0 + 262 * s, x1 - 28 * s, y0 + 722 * s
    SKIN.nine("panel_dark", bx0, by0, bx1, by1)
    local t = tabs[cur]
    if t then
      -- a tab's body fades in when the tab changes
      local body = SKIN.alpha
      local k = FX.ease(tabAt, FX.TAB_MS)
      if k < 1 then SKIN.alpha = body * (0.2 + 0.8 * k) end
      SKIN.clip(bx0, by0, bx1, by1)
      local ok, err = pcall(t.draw, bx0, by0, bx1, by1, SHELL.ctx())
      SKIN.clipEnd()
      SKIN.alpha = body
      if not ok then error(err, 0) end
    end
    drawFooter(x0, y0, s, ro)
    W.active = true
    if modal then drawModal(x0, y0, x1, y1, s) end
    if tip and not modal then
      local lines = SKIN.wrap(tip.text, 15 * s, "body", 300 * s, 4)
      local tw = 0
      for _, ln in ipairs(lines) do tw = math.max(tw, SKIN.measure(ln, 15 * s, "body")) end
      SKIN.nine("tooltip", tip.x, tip.y, tip.x + tw + 28 * s, tip.y + #lines * 20 * s + 20 * s)
      for i, ln in ipairs(lines) do
        SKIN.text(tip.x + 14 * s, tip.y + 10 * s + (i - 1) * 20 * s, ln, 15 * s, C.cream)
      end
    end
    SKIN.alpha = alpha
  end

  ---------------------------------------------------------------- the card in a match

  function SHELL.cardOpen() return cardOpen end
  function SHELL.setCard(on) cardOpen = on and true or false end

  function SHELL.toggleCard()
    cardOpen = not cardOpen
    return cardOpen
  end

  -- Shown while the player asked for it, in a match, on a turn that is not this machine's.
  function SHELL.cardVisible()
    if not cardOpen then return false end
    local inMatch, turn = LOBBY.inMatch()
    if not inMatch then return false end
    return not (type(turn) == "table" and turn.mine == true)
  end

  local KEYS = {"TurnTime", "RoundTime", "WormHealth", "SuddenDeath", "Wins"}

  local function weaponCells(w)
    if type(w) ~= "table" then return nil end
    return w.ammo or w[1], w.crate or w[2], w.delay or w[3]
  end

  -- {mode = text, lines = {text...}} of the frozen rules of the match.
  function SHELL.cardLines()
    local ok, doc = ST.call("match")
    if not ok or type(doc) ~= "table" then
      return {mode = "Standard", lines = {"No custom rules are active in this match."}}
    end
    local mode = ST.mode(doc.mode)
    local lines = {}
    local out = {mode = mode and mode.title or tostring(doc.mode or "?"), lines = lines}
    for _, k in ipairs(KEYS) do
      local v = type(doc.scheme) == "table" and doc.scheme[k]
      if v ~= nil then
        local f = ST.field(k)
        lines[#lines + 1] = (f and f.label or k) .. ": " .. ST.valueText({kind = "scheme", key = k}, v)
      end
    end
    local delayed, off = {}, 0
    for key, w in pairs(type(doc.weapons) == "table" and doc.weapons or {}) do
      local ammo, _, delay = weaponCells(w)
      if ammo == 0 then off = off + 1 end
      if type(delay) == "number" and delay > 0 then delayed[#delayed + 1] = {key, delay} end
    end
    table.sort(delayed, function(a, b)
      if a[2] ~= b[2] then return a[2] < b[2] end
      return a[1] < b[1]
    end)
    for i = 1, math.min(8, #delayed) do
      local wr = ST.weapon(delayed[i][1])
      lines[#lines + 1] = (wr and wr.name or delayed[i][1]) .. ": " .. ST.delayText(delayed[i][2])
    end
    if #delayed > 8 then lines[#lines + 1] = "+" .. (#delayed - 8) .. " more delayed" end
    if off > 0 then lines[#lines + 1] = off .. " weapon" .. (off == 1 and "" or "s") .. " off" end
    return out
  end

  function SHELL.drawCard()
    if not SHELL.cardVisible() then return end
    local s = SKIN.s
    local info = SHELL.cardLines()
    local ww = wum.render.windowSize()
    local w, rowH = 330 * s, 24 * s
    local h = 70 * s + #info.lines * rowH
    local x1, y0 = ww - 24 * s, 110 * s
    local x0 = x1 - w
    SKIN.nine("panel", x0, y0, x1, y0 + h)
    SKIN.text(x0 + 20 * s, y0 + 12 * s, "RULES: " .. info.mode:upper(), 22 * s, C.title,
      {kind = "display", maxWidth = w - 40 * s})
    for i, ln in ipairs(info.lines) do
      SKIN.text(x0 + 20 * s, y0 + 52 * s + (i - 1) * rowH, ln, 17 * s, C.cream, {maxWidth = w - 40 * s})
    end
  end
end
