-- shell: the panel (1280x800 at 1080p) and how one moves in it. It opens on one page (91_home: what we play, who plays, Start);
-- everything else is one step in, with Back: choosing a match and a map (93_match), one team (92_team), rules and weapons, your
-- own settings and Ask Claude (94_pages). A page is registered with SHELL.setPage. The bodies that edit rules and weapons are
-- registered with SHELL.setTab: they are the views of the "rules" page. This file draws the frame, the header, the question box
-- and the compact read-only card of a match.
do
  local C = SKIN.C
  local FX = SHELL.fx
  local KIT = SHELL.kit
  local DESIGN_W, DESIGN_H = 1280, 800
  local MAX_FRACTION = 0.92
  local MIN_TEXT_SCALE = 0.8        -- below 1080p the panel stops shrinking with the window (while it still fits)
  local CARD_ART_ASPECT = 2         -- a match's card PNG is 2:1 (at most 512x256)

  local open = false
  local cardOpen = false            -- the in-match card (F8 in a match)
  local modal = nil                 -- the question in front: see SHELL.ask
  local search = W.newText("shell.search", "")
  local tip = nil                   -- the help of what the cursor is on: {text, x, y}
  local cardTex = {}
  local pages, stack = {}, {{id = "home"}}
  local views = {}
  local openedAt, pageAt = nil, nil -- when the panel opened and when the page changed (their short fades)
  local view = "rules"
  SHELL.tab = "home"                -- the page, or the view of the rules page

  function SHELL.isOpen() return open end

  ---------------------------------------------------------------- pages

  -- def: {title, sub (strings or functions), draw(px, py, x1, y1, s, ctx), first = the id the arrow keys start on,
  --   header(px, py, s, ctx) (optional: instead of the title), back = false for the main page, undo = false to hide Undo,
  --   gear = false, key(key, event) -> true when used, onOpen(arg), esc() -> true when Esc did something in the page}
  function SHELL.setPage(id, def)
    def.id = id
    pages[id] = def
  end

  -- Where the arrow keys start on a page that has more than one face.
  function SHELL.pageSpot(id, first) pages[id].first = first end

  function SHELL.page() return stack[#stack].id, stack[#stack].arg end

  local function arrived()
    local id = SHELL.page()
    local was = SHELL.tab
    SHELL.tab = id == "rules" and view or id
    pageAt = U.now()
    W.closePopover()
    W.blur()
    KIT.focus(pages[id] and pages[id].first or nil)
    if was ~= SHELL.tab then U.emit("shell.tab", SHELL.tab) end
  end

  -- Opens a page on top of the one that shows; one that is open further down comes back to the front.
  function SHELL.go(id, arg)
    if not pages[id] then return false end
    for i, p in ipairs(stack) do
      if p.id == id then
        while #stack > i do table.remove(stack) end
        break
      end
    end
    if stack[#stack].id == id then stack[#stack].arg = arg else stack[#stack + 1] = {id = id, arg = arg} end
    if pages[id].onOpen then pages[id].onOpen(arg) end
    arrived()
    return true
  end

  function SHELL.back()
    if #stack < 2 then return false end
    table.remove(stack)
    arrived()
    return true
  end

  function SHELL.home()
    stack = {{id = "home"}}
    arrived()
  end

  ---------------------------------------------------------------- the views of the rules page

  -- def: {label, order, draw(x0, y0, x1, y1, ctx), count(query) -> n, key(key, event)}
  function SHELL.setTab(id, def)
    def.id = id
    views[id] = def
  end

  function SHELL.tabList()
    local out = {}
    for _, t in pairs(views) do out[#out + 1] = t end
    table.sort(out, function(a, b)
      if (a.order or 50) ~= (b.order or 50) then return (a.order or 50) < (b.order or 50) end
      return a.id < b.id
    end)
    return out
  end

  function SHELL.view() return views[view], view end

  -- Shows something by its short name, for the notices, the phone and the tools: a view of the rules page, a page, or one of the
  -- names of the tabs Landsraad had before.
  local OLD = {teams = "home", presets = "match", mode = "rules", settings = "gear"}
  function SHELL.selectTab(id)
    id = OLD[id] or id
    if views[id] then
      view = id
      if SHELL.page() == "rules" then
        arrived()
        return true
      end
      return SHELL.go("rules")
    end
    if id == "home" then
      SHELL.home()
      return true
    end
    return SHELL.go(id)
  end

  -- The next (1) or previous (-1) view of the rules page, wrapping; from another page it opens that one.
  function SHELL.cycleTab(dir)
    if SHELL.page() ~= "rules" then return SHELL.selectTab(view) end
    local list = SHELL.tabList()
    if #list == 0 then return nil end
    local at = 1
    for i, t in ipairs(list) do if t.id == view then at = i end end
    local t = list[(at - 1 + (dir < 0 and -1 or 1)) % #list + 1]
    SHELL.selectTab(t.id)
    return t.id
  end

  -- Where the arrow keys start on this page.
  function SHELL.firstSpot()
    if modal then return modal.first end
    local p = pages[SHELL.page()]
    return p and p.first
  end

  -- Offers a key to the question in front, the page and the view. true when one used it.
  function SHELL.tabKey(key, e)
    if not open or modal then return false end
    local id = SHELL.page()
    local p = pages[id]
    if p and p.key and p.key(key, e) == true then return true end
    local v = id == "rules" and views[view]
    return v and v.key ~= nil and not KIT.shown() and not W.popoverOpen() and v.key(key, e) == true
  end

  -- Esc: a list, the page's own thing, one step back, and on the main page the panel closes.
  function SHELL.escape()
    if W.popoverOpen() then
      W.closePopover()
    elseif not W.focused() then
      local p = pages[SHELL.page()]
      if p and p.esc and p.esc() then return end
      if not SHELL.back() then SHELL.setOpen(false) end
    end
  end

  ---------------------------------------------------------------- open, close, size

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
      stack = {{id = "home"}}
      KIT.drop()
      arrived()
      openedAt, pageAt = U.now(), nil
      FX.forget()
    else
      modal = nil
      KIT.drop()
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

  ---------------------------------------------------------------- search and help

  -- The help of what the cursor is on. The rules page shows it in its foot (so it never covers a control), other pages beside it.
  function SHELL.setTip(text, x, y)
    if type(text) == "string" and text ~= "" then tip = {text = text, x = x, y = y} end
  end
  function SHELL.tip() return tip and tip.text or nil end

  function SHELL.query()
    return (search.text or ""):lower():match("^%s*(.-)%s*$")
  end

  function SHELL.setQuery(text)
    search.text = text or ""
    search.caret, search.anchor = #search.text, nil
  end
  function SHELL.searchBox() return search end

  -- true when the query is empty or any of the strings contains it (plain, case-insensitive).
  function SHELL.matches(q, ...)
    if q == nil or q == "" then return true end
    for i = 1, select("#", ...) do
      local v = select(i, ...)
      if type(v) == "string" and v:lower():find(q, 1, true) then return true end
    end
    return false
  end

  -- Ctrl+F: the search over rules and weapons, from any page but one with a search of its own.
  function SHELL.focusSearch()
    if modal or not open then return false end
    local p = pages[SHELL.page()]
    if p and p.search then return W.focusText(p.search()) end
    if SHELL.page() ~= "rules" then SHELL.go("rules") end
    return W.focusText(search)
  end

  function SHELL.ctx()
    return {readonly = ST.readonly(), isNew = LOBBY.isNew, query = SHELL.query()}
  end

  -- Jumps to where a change can be seen.
  local PLACE = {weapon = "weapons", teams = "more"}
  function SHELL.showChange(c)
    SHELL.setQuery("")
    -- (who is in the match and on which side is the line-up itself; worms, places, takeover and the limits are under More)
    local who = c.kind == "teams" and (tostring(c.key):find("^ai") or tostring(c.key):find("^sides"))
    SHELL.selectTab(who and "home" or PLACE[c.kind] or "rules")
  end

  ---------------------------------------------------------------- the picture of a match

  local SIGIL = {0x7A3B2E, 0x2E5B7A, 0x5B7A2E, 0x6B2E7A, 0x7A6B2E, 0x2E7A6B}

  local function hashOf(str)
    local h = 0
    for i = 1, #str do h = (h * 31 + str:byte(i)) % 1000003 end
    return h
  end

  -- The card of the normal game shows three of the game's own weapon icons (the core draws them from the game's files at run
  -- time; the plugin ships none). Until they are read, and on a build without them, it shows its initial.
  local NORMAL_ICONS = {"Bazooka", "Grenade", "Sheep"}
  local iconOpts = {state = "normal", fallback = false}

  local function weaponRow(icons, x0, y0, x1, y1)
    local f = wum.draw.weaponIcon
    if type(f) ~= "function" then return false end
    local hh = y1 - y0
    local size = math.min(hh * 0.9, (x1 - x0) * 0.9 / (#icons * 1.3 - 0.3))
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

  -- The picture of a mode in a box: its card art (the middle band of the 2:1 picture), else a drawn sign.
  function SHELL.art(m, title, x0, y0, x1, y1)
    local tex = m and textureOf(m) or nil
    if tex then
      local box = (x1 - x0) / math.max(1, y1 - y0)
      local u0, v0, u1, v1 = 0, 0, 1, 1
      if box > CARD_ART_ASPECT then
        v0 = (1 - CARD_ART_ASPECT / box) / 2
        v1 = 1 - v0
      else
        u0 = (1 - box / CARD_ART_ASPECT) / 2
        u1 = 1 - u0
      end
      wum.draw.hudImageUV(x0, y0, x1, y1, tex, u0, v0, u1, v1, SKIN.col(0xFFFFFF, 1))
    else
      local vanilla = m == nil or m.kind == "vanilla"
      sigil(vanilla and "classic" or m.id, title, x0, y0, x1, y1, vanilla and NORMAL_ICONS or nil)
    end
  end

  ---------------------------------------------------------------- a question in front of the page

  -- q: {kind, title, text, w, h, first = the button Enter presses, buttons = {{key, label, primary}...}, fn(key) -> result,
  --   body(x0, y0, x1, y1, s) (optional)}. Esc answers "cancel".
  function SHELL.ask(q)
    modal = q
    W.closePopover()
    KIT.focus(nil)
    q.first = q.first or ("shell.modal." .. q.buttons[1][1])
  end

  function SHELL.modal() return modal end

  function SHELL.answerModal(choice)
    local m = modal
    if not m then return false end
    modal = nil
    W.blur()
    KIT.focus(nil)
    if m.fn then return m.fn(choice) end
    return true
  end

  -- Keys while a question is in front: Esc cancels (a text box first), Enter presses the ringed button, else the first.
  function SHELL.modalKey(key, e)
    if not modal then return false end
    if key == "ESCAPE" or key == "ESC" then
      if not W.focused() then SHELL.answerModal("cancel") end
    elseif KIT.key(key, e) then
      return true
    elseif (key == "RETURN" or key == "ENTER") and not e["repeat"] and not W.focused() then
      SHELL.answerModal(modal.buttons[1][1])
    end
    return true
  end

  -- "Keep my changes?", when another match is chosen and this one has changes of the player's own.
  function SHELL.askRebase(id, n, presetId)
    local d = ST.versionDoc(id, presetId)
    local name = ST.matchName(d)
    local function answer(choice)
      if choice == "cancel" then return true end
      local ok, dropped = ST.rebase(id, choice, presetId)
      if ok and choice == "keep" and (dropped or 0) > 0 then
        U.emit("toast", {id = "rebase", kind = "info", life = 7000, text = string.format(
          "Kept %d of %d changes; %d can't be used in %s", math.max(n - dropped, 0), n, dropped, name)})
      end
      return ok
    end
    SHELL.ask{kind = "rebase", mode = id, preset = presetId, n = n, title = "Keep " .. (n == 1 and "your change?" or ("your " .. n .. " changes?")),
      text = "You changed " .. KIT.n(n, "rule") .. " yourself. Take " .. (n == 1 and "it" or "them") .. " over to " .. name
        .. ", or start fresh with its own rules? Who's playing stays as it is.",
      buttons = {{"keep", "Keep", true}, {"reset", "Start fresh"}, {"cancel", "Cancel"}}, fn = answer}
  end

  -- What to press in the game's own menu, on a Melange that can't start a match from here.
  function SHELL.howTo()
    SHELL.ask{kind = "howto", title = "How to start", text = ST.PLAY.howTo(), w = 680, h = 270,
      buttons = {{"ok", "Got it", true}}}
  end

  local function drawModal(px, py, x1, y1, s)
    local m = modal
    SKIN.rect(px, py, x1, y1, C.black, 0.45)
    W.region("shell.modal.scrim", px, py, x1, y1, "arrow")
    local w, h = (m.w or 620) * s, (m.h or 250) * s
    local bx0, by0 = (px + x1) / 2 - w / 2, (py + y1) / 2 - h / 2
    W.region("shell.modal", bx0, by0, bx0 + w, by0 + h, "arrow")
    SKIN.nine("panel", bx0, by0, bx0 + w, by0 + h)
    SKIN.text(bx0 + 30 * s, by0 + 20 * s, m.title, 27 * s, C.title, {kind = "display", maxWidth = w - 60 * s})
    if m.text then KIT.para(bx0 + 30 * s, by0 + 70 * s, m.text, 18 * s, C.cream, w - 60 * s, 25 * s, 4) end
    if m.body then m.body(bx0 + 30 * s, by0 + 70 * s, bx0 + w - 30 * s, by0 + h - 88 * s, s) end
    if modal ~= m then return end
    local bh, gap = 48 * s, 14 * s
    local by = by0 + h - bh - 26 * s
    local total, widths = -gap, {}
    for i, b in ipairs(m.buttons) do
      widths[i] = math.max(150 * s, SKIN.measure(b[2], 19 * s, "display") + 44 * s)
      total = total + widths[i] + gap
    end
    local bx = bx0 + (w - total) / 2
    local choice
    for i, b in ipairs(m.buttons) do
      if W.button("shell.modal." .. b[1], bx, by, bx + widths[i], by + bh, b[2], {size = 19 * s, on = b[3] == true,
        enabled = not (b.enabled and not b.enabled())}) then choice = b[1] end
      bx = bx + widths[i] + gap
    end
    if choice then SHELL.answerModal(choice) end
  end

  ---------------------------------------------------------------- the panel

  local function text(v) if type(v) == "function" then return v(select(2, SHELL.page())) end return v end

  local function drawHeader(p, px, py, s, ctx)
    local x = px + 28 * s
    if p.back ~= false then
      if W.button("shell.back", x, py + 14 * s, x + 108 * s, py + 58 * s, "Back", {size = 18 * s, icon = "prev"}) then
        SHELL.back()
        return false
      end
      x = px + 156 * s
    end
    local title, sub = tostring(text(p.title) or ""), text(p.sub)
    SKIN.text(x, py + 14 * s, title, 32 * s, C.title, {kind = "display", vcenter = 46 * s, maxWidth = 620 * s})
    local w = math.min(SKIN.measure(title, 32 * s, "display"), 620 * s)
    if sub then
      SKIN.text(x + w + 16 * s, py + 14 * s, sub, 18 * s, C.gold, {vcenter = 48 * s, maxWidth = (p.subRoom or 400) * s})
    end
    if p.header then p.header(px, py, s, ctx) end
    if not ctx.readonly and p.undo ~= false then
      if W.button("shell.undo", px + 1064 * s, py + 14 * s, px + 1168 * s, py + 58 * s, "Undo", {size = 18 * s,
        enabled = ST.undoDepth() > 0}) then ST.undo() end
    end
    if p.gear ~= false and W.iconButton("shell.gear", "quality", px + 1180 * s, py + 17 * s, 34 * s) then
      SHELL.go("gear")
      return false
    end
    if W.iconButton("shell.close", "close", px + 1226 * s, py + 16 * s, 36 * s) then
      SHELL.setOpen(false)
      return false
    end
    return true
  end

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
    W.active = modal == nil
    local id = SHELL.page()
    local p = pages[id]
    local ctx = SHELL.ctx()
    if p and drawHeader(p, x0, y0, s, ctx) and open and SHELL.page() == id then
      -- a page fades in when it opens
      local body = SKIN.alpha
      local k = FX.ease(pageAt, FX.TAB_MS)
      if k < 1 then SKIN.alpha = body * (0.2 + 0.8 * k) end
      local ok, err = pcall(p.draw, x0, y0, x1, y1, s, ctx)
      SKIN.alpha = body
      if not ok then
        W.active = true
        error(err, 0)
      end
    end
    W.active = true
    if modal and open then drawModal(x0, y0, x1, y1, s) end
    if tip and tip.x and not modal and SHELL.page() ~= "rules" then
      local lines = SKIN.wrap(tip.text, 15 * s, "body", 340 * s, 5)
      local tw = 0
      for _, ln in ipairs(lines) do tw = math.max(tw, SKIN.measure(ln, 15 * s, "body")) end
      local tx = math.min(tip.x, x1 - tw - 40 * s)
      SKIN.nine("tooltip", tx, tip.y, tx + tw + 28 * s, tip.y + #lines * 20 * s + 20 * s)
      for i, ln in ipairs(lines) do
        SKIN.text(tx + 14 * s, tip.y + 10 * s + (i - 1) * 20 * s, ln, 15 * s, C.cream)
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
      return {mode = "The normal game", lines = {"Landsraad changes nothing in this match."}}
    end
    local lines = {}
    local out = {mode = ST.matchName(doc), lines = lines}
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
    if #delayed > 8 then lines[#lines + 1] = "+" .. (#delayed - 8) .. " more that come later" end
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
    SKIN.text(x0 + 20 * s, y0 + 12 * s, info.mode:upper(), 22 * s, C.title,
      {kind = "display", maxWidth = w - 40 * s})
    for i, ln in ipairs(info.lines) do
      SKIN.text(x0 + 20 * s, y0 + 52 * s + (i - 1) * rowH, ln, 17 * s, C.cream, {maxWidth = w - 40 * s})
    end
  end
end
