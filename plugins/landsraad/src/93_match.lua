-- match: "Choose a match": a card per kind (31_kinds) with its versions on it, the saved matches below, and a line for Claude.
-- Also the question that saves the match on show, and the page that picks a map for a local match.
do
  local C = SKIN.C
  local FX = SHELL.fx
  local KIT = SHELL.kit
  local PRE, PLAY = ST.PRESETS, ST.PLAY

  local search = W.newText("match.search", "")
  local renameBox = W.newText("match.rename", "")
  local renaming, renameFocus = nil, false
  local scroll, across = 0, 0

  local function query() return (search.text or ""):lower():match("^%s*(.-)%s*$") end

  local function modName(id)
    local reg = ST.registry()
    for _, m in ipairs(reg and reg.mods or {}) do if m.id == id then return m.name or id end end
    return id
  end

  local function locks(m)
    local n = 0
    for _ in pairs(m and type(m.lock) == "table" and m.lock or {}) do n = n + 1 end
    return n
  end

  local function pick(v)
    local r = ST.pickMode(v.mode, v.preset)
    if r == "same" or r == "done" then SHELL.home() end
  end

  ---------------------------------------------------------------- the cards

  local CARD_W, CARD_H, STEP = 400, 312, 412

  -- The versions that stand on the card itself; the rest are in a list.
  local function onCard(k)
    if not k.vanilla then return k.versions, nil end
    local out = {}
    for i = 1, math.min(3, #k.versions) do out[i] = k.versions[i] end
    return out, #k.versions > 3 and ("All " .. #k.versions .. " styles") or nil
  end

  local function card(i, k, x, y, s, cur, curVersion)
    local w, h = CARD_W * s, CARD_H * s
    local on = k == cur
    local id = "match.k" .. i
    local shownV = on and curVersion or k.versions[1]
    local m = ST.mode(shownV.mode)
    SKIN.nine(on and "btn_press" or "panel_dark", x, y, x + w, y + h)
    SHELL.art(m, k.title, x + 14 * s, y + 12 * s, x + w - 14 * s, y + 112 * s)
    if on then FX.ring(x, y, x + w, y + h, C.title) end
    SKIN.text(x + 22 * s, y + 116 * s, k.title:upper(), 28 * s, C.title, {kind = "display", maxWidth = 240 * s})
    local from = not k.vanilla and ("From " .. tostring(modName(k.mod))) or nil
    local n = locks(m)
    if n > 0 then from = KIT.n(n, "rule") .. (n == 1 and " is fixed" or " are fixed") end
    if from then SKIN.text(x + w - 22 * s, y + 122 * s, from, 14 * s, C.offText, {align = "right", maxWidth = 130 * s}) end
    KIT.para(x + 22 * s, y + 152 * s, k.blurb, 16 * s, C.cream, w - 44 * s, 20 * s, 2)
    local list, all = onCard(k)
    local bx, by = x + 18 * s, y + 202 * s
    local function place(label, bid, sel)
      local bw = math.min(SKIN.measure(label, 17 * s, "display") + 34 * s, w - 36 * s)
      if bx + bw > x + w - 16 * s then bx, by = x + 18 * s, by + 46 * s end
      local x0, y0 = bx, by
      bx = bx + bw + 8 * s
      local hit = KIT.chip(bid, x0, y0, x0 + bw, y0 + 40 * s, label, sel, 17 * s)
      return hit, x0, y0, x0 + bw, y0 + 40 * s
    end
    if all then
      -- a style from the list stands on the card while it is the one in use
      local shown = false
      for _, v in ipairs(list) do shown = shown or (on and v == curVersion) end
      if on and curVersion and not shown then list = {list[1], list[2], curVersion} end
    end
    for j, v in ipairs(list) do
      -- a card with a single version says what pressing it does
      local label = #k.versions == 1 and "Play this" or v.label
      if place(label, id .. ".v" .. j, on and v == curVersion) then pick(v) end
    end
    if all then
      local lid = id .. ".all"
      local got = KIT.taken(lid)
      if got then pick(k.versions[got]) end
      local hit, x0, y0, bx1, y1 = place(all .. "...", lid, false)
      if hit then
        local items = {}
        for j, v in ipairs(k.versions) do
          items[#items + 1] = {label = v.label .. (v.internal and "  (the game's own)" or ""), value = j, on = on and v == curVersion}
        end
        KIT.list(lid, x0, y0, bx1, y1, items, "Styles of the game")
      end
    end
  end

  local function cards(px, py, s)
    local kinds = ST.kinds()
    local q = query()
    local list = {}
    for _, k in ipairs(kinds) do
      local ok = SHELL.matches(q, k.title, k.blurb)
      for _, v in ipairs(k.versions) do ok = ok or SHELL.matches(q, v.label) end
      if ok then list[#list + 1] = k end
    end
    local x0, y0 = px + 28 * s, py + 78 * s
    local cur, curV = ST.kindOf(ST.doc())
    if #list == 0 then
      FX.empty(x0, y0, px + 1252 * s, y0 + CARD_H * s, nil, q ~= "" and "No match is called that." or "Melange is still reading the rules.", "")
      return
    end
    local most = math.max(0, #list - 3)
    across = U.clamp(across, 0, most)
    if most > 0 then
      if W.iconButton("match.prev", "prev", px + 1172 * s, py + 396 * s, 34 * s, across > 0) then across = across - 1 end
      if W.iconButton("match.next", "next", px + 1214 * s, py + 396 * s, 34 * s, across < most) then across = across + 1 end
      W.region("match.cards", x0, y0, px + 1252 * s, y0 + CARD_H * s, "arrow")
      across = U.clamp(across - (W.wheel("match.cards") + W.wheelPrefix("match.k")), 0, most)
    end
    for n = 1, math.min(3, #list - across) do
      card(n + across, list[n + across], x0 + (n - 1) * STEP * s, y0, s, cur, curV)
      if SHELL.page() ~= "match" then return end
    end
  end

  ---------------------------------------------------------------- the saved matches

  local function beginRename(p)
    local n = tostring(p.name or p.slug)
    renaming, renameFocus = p.slug, true
    renameBox.text, renameBox.caret, renameBox.anchor = n, #n, nil
  end

  local function savedRow(p, x0, y, x1, h, s, i, top, bottom)
    local id = "match.s." .. ST.MODE.shortId(p.slug)
    local valid = p.valid ~= false
    local dark = i % 2 == 0
    local inUse = ST.preset ~= nil and ST.preset.slug == p.slug
    SKIN.rect(x0, y, x1, y + h - 4 * s, dark and C.black or C.light, dark and 0.12 or 0.16)
    local active = W.active
    if y < top - 1 or y + h - 4 * s > bottom + 1 then W.active = false end
    local by0, by1 = y + 9 * s, y + h - 13 * s
    if renaming == p.slug then
      if renameFocus then
        renameFocus = false
        W.focusText(renameBox)
      end
      local r = W.textbox(renameBox, x0 + 14 * s, by0, x0 + 440 * s, by1, {placeholder = "New name", size = 18 * s})
      local ok = W.button(id .. ".ok", x0 + 454 * s, by0, x0 + 554 * s, by1, "OK", {size = 17 * s, on = true})
      if (ok or r == "submit") and PRE.rename(p.slug, renameBox.text) then renaming = nil end
      if W.button(id .. ".cancel", x0 + 562 * s, by0, x0 + 672 * s, by1, "Cancel", {size = 17 * s}) then
        renaming = nil
        W.blur()
      end
      W.active = active
      return
    end
    SKIN.text(x0 + 16 * s, y + 4 * s, tostring(p.name or p.slug), 21 * s, valid and C.cream or C.offText, {kind = "display", maxWidth = 310 * s})
    if valid then
      local ppl, name, n = PRE.about(p)
      SKIN.text(x0 + 16 * s, y + 31 * s, name .. (n > 0 and (", " .. KIT.n(n, "change")) or ""), 15 * s, KIT.SOFT, {maxWidth = 320 * s})
      SKIN.text(x0 + 344 * s, y, ppl or "Rules only, no players", 17 * s, ppl and C.cream or KIT.SOFT, {vcenter = h - 4 * s, maxWidth = 330 * s})
    else
      local first = type(p.errors) == "table" and p.errors[1]
      SKIN.text(x0 + 16 * s, y + 31 * s, "Can't be read: " .. (first and ST.problemText({first}) or "the file is broken"), 15 * s, C.error, {maxWidth = 650 * s})
    end
    SKIN.text(x0 + 760 * s, y, inUse and "In use" or PRE.date(p.modified), 16 * s, inUse and C.seek or C.offText, {vcenter = h - 4 * s, align = "right", maxWidth = 80 * s})
    local key = "del:" .. p.slug
    if PRE.asking(key) then
      if W.button(id .. ".sure", x0 + 774 * s, by0, x0 + 984 * s, by1, "Yes, delete it", {size = 16 * s, on = true}) and PRE.confirmed(key, true) then PRE.delete(p.slug) end
    else
      local what = KIT.pick(id .. ".more", x0 + 774 * s, by0, x0 + 984 * s, by1, "Copy, rename...", function()
        return {{label = "Make a copy", value = "copy", enabled = valid}, {label = "Give it another name", value = "rename"},
          {label = "Save over it with the match on show", value = "over", enabled = not ST.readonly()}, {label = "Delete it", value = "delete"}}
      end, {title = PRE.dir()})
      if what == "copy" then PRE.duplicate(p.slug)
      elseif what == "rename" then beginRename(p)
      elseif what == "over" then SHELL.askSave(p)
      elseif what == "delete" then
        if CFG.get("confirmDelete") then PRE.askAgain(key) else PRE.delete(p.slug) end
      end
    end
    if W.button(id .. ".use", x0 + 994 * s, by0, x1 - 18 * s, by1, "Use it", {size = 18 * s, enabled = valid and not ST.readonly()}) then
      local ok = PRE.load(p.slug)
      W.active = active
      if ok then SHELL.home() end
      return
    end
    W.active = active
  end

  local function saved(px, py, s)
    SKIN.text(px + 32 * s, py + 402 * s, "YOUR SAVED MATCHES", 24 * s, C.title, {kind = "display", vcenter = 32 * s})
    local msg = PRE.message
    if msg and U.now() - msg.at > (msg.lines and 30000 or 9000) then msg = nil end
    if msg then
      SKIN.text(px + 310 * s, py + 402 * s, msg.text, 16 * s, msg.kind == "error" and C.error or (msg.kind == "ok" and C.ok or C.gold), {vcenter = 34 * s, maxWidth = 590 * s})
    end
    if W.link("match.paste", px + (#ST.kinds() > 3 and 1150 or 1248) * s, py + 408 * s, PRE.isArmed() and "Press Ctrl+V now" or "Paste one from a friend", 17 * s, {align = "right"}) then PRE.armPaste() end
    local x0, y0, x1, y1 = px + 28 * s, py + 440 * s, px + 1252 * s, py + 644 * s
    SKIN.nine("panel_dark", x0, y0, x1, y1)
    local top, bottom = y0 + 8 * s, y1 - 8 * s
    W.region("match.list", x0, y0, x1, y1, "arrow")
    SKIN.clip(x0, top, x1, bottom)
    local list = PRE.visible(query())
    local lines = msg and msg.lines or {}
    local rowH, y = 63 * s, top - scroll
    for i, ln in ipairs(lines) do
      SKIN.text(x0 + 24 * s, y + (i - 1) * 22 * s, ln, 16 * s, C.error, {vcenter = 22 * s, maxWidth = x1 - x0 - 48 * s})
    end
    y = y + #lines * 22 * s
    if #list == 0 and #lines == 0 then
      SKIN.text((x0 + x1) / 2, y0 + 64 * s, query() ~= "" and "No saved match is called that." or "Nothing saved yet.", 20 * s, C.gold, {kind = "display", align = "center"})
      if query() == "" then SKIN.text((x0 + x1) / 2, y0 + 96 * s, "Press Save this match on the main page to keep the one you have now.", 17 * s, KIT.SOFT, {align = "center"}) end
    end
    for i, p in ipairs(list) do
      local ry = y + (i - 1) * rowH
      if ry + rowH > top and ry < bottom then savedRow(p, x0 + 8 * s, ry, x1 - 14 * s, rowH, s, i, top, bottom) end
      if SHELL.page() ~= "match" then break end
    end
    SKIN.clipEnd()
    local total = #lines * 22 * s + #list * rowH
    scroll = U.clamp(scroll - (W.wheel("match.list") + W.wheelPrefix("match.s.")) * rowH, 0, math.max(0, total - (bottom - top)))
    KIT.scrollArea("match.list", x0, y0, x1, y1)
    KIT.scrollbar(x1 - 10 * s, top, bottom, scroll, total)
  end

  local function claude(px, py, s)
    SKIN.nine("panel_dark", px + 28 * s, py + 654 * s, px + 1252 * s, py + 776 * s)
    SKIN.text(px + 52 * s, py + 662 * s, "OR SAY WHAT YOU WANT", 22 * s, C.title, {kind = "display"})
    local box = AI.ui.box
    local r = W.textbox(box, px + 48 * s, py + 700 * s, px + 1010 * s, py + 750 * s, {size = 17 * s,
      placeholder = "For example: melee only for 3 turns, then airstrikes, worms with 50 health"})
    if W.button("match.claude", px + 1026 * s, py + 700 * s, px + 1232 * s, py + 750 * s, "Ask Claude", {size = 19 * s}) or r == "submit" then SHELL.go("ai") end
  end

  SHELL.setPage("match", {title = "CHOOSE A MATCH", sub = "Who's playing stays as it is", subRoom = 330, first = "match.k1.v1",
    search = function() return search end,
    onOpen = function()
      search.text, search.caret, search.anchor = "", 0, nil
      renaming, scroll, across = nil, 0, 0
      local cur = ST.kindOf(ST.doc())
      for i, k in ipairs(ST.kinds()) do if k == cur and i > 3 then across = i - 3 end end
    end,
    esc = function()
      if not renaming then return false end
      renaming = nil
      return true
    end,
    header = function(px, py, s)
      if W.textbox(search, px + 800 * s, py + 16 * s, px + 1052 * s, py + 56 * s, {placeholder = "Search", size = 17 * s}) == "submit" then W.blur() end
    end,
    draw = function(px, py, x1, y1, s, ctx)
      if ctx.readonly then
        SHELL.home()
        return
      end
      for _, part in ipairs{cards, saved, claude} do
        part(px, py, s)
        if SHELL.page() ~= "match" or not SHELL.isOpen() then return end
      end
    end})

  ---------------------------------------------------------------- save this match

  local nameBox = W.newText("save.name", "")

  -- over = a saved match to write over, else a new one (with the name of the one in use offered).
  function SHELL.askSave(over)
    local view = ST.view()
    if not view then return false end
    local start = over and tostring(over.name or over.slug) or (not ST.readonly() and ST.preset and ST.preset.name) or ST.matchName(view)
    nameBox.text, nameBox.caret, nameBox.anchor = start, #start, 0
    local with = not LOBBY.inLobby()
    local focus = true
    local note = nil
    local again = over and start:lower() or nil     -- the name that may be written over
    local function save()
      local name = U.trim(nameBox.text, 80)
      local ok, code = PRE.saveAs(name, again ~= nil and again == name:lower(), with)
      if ok then
        ST.setStatus("ok", "Saved as " .. name .. ". You find it under Change match.")
        return true
      end
      local q = {kind = "save"}
      if code == "exists" then
        again = name:lower()
        note = "There is one called " .. name .. " already. Press Save over it, or change the name."
      else
        note = PRE.message and PRE.message.text or "It could not be saved."
      end
      return q
    end
    local ask
    local function answer(choice)
      if choice ~= "save" then return true end
      if save() ~= true then
        focus = false
        ask()
        return false
      end
      return true
    end
    function ask()
      local name = U.trim(nameBox.text, 80)
      SHELL.ask{kind = "save", title = ST.readonly() and "Save a copy for yourself" or "Save this match", w = 700, h = 330, first = "shell.modal.save",
        buttons = {{"save", again ~= nil and again == name:lower() and "Save over it" or "Save", true,
          enabled = function() return U.trim(nameBox.text, 80) ~= "" end}, {"cancel", "Cancel"}}, fn = answer,
        body = function(x0, y0, x1, y1, s)
          SKIN.text(x0, y0, "Name", 18 * s, C.cream, {vcenter = 44 * s})
          if focus then
            focus = false
            W.focusText(nameBox)
          end
          local r = W.textbox(nameBox, x0 + 90 * s, y0, x1, y0 + 44 * s, {placeholder = "Friday night", size = 19 * s})
          local y = y0 + 62 * s
          SKIN.text(x0, y, "Include the players", 18 * s, C.cream, {vcenter = 40 * s})
          local v = KIT.seg("save.with", x0 + 190 * s, y, x0 + 330 * s, y + 40 * s, {{"No", false}, {"Yes", true}}, with, {size = 17 * s})
          if v ~= nil then with = v end
          SKIN.text(x0 + 346 * s, y, with and "Who plays and the map come back too." or "Only the match and its rules.", 16 * s, KIT.SOFT, {vcenter = 40 * s, maxWidth = x1 - x0 - 346 * s})
          if note then SKIN.text(x0, y + 48 * s, note, 16 * s, C.warn, {maxWidth = x1 - x0}) end
          if r == "submit" and U.trim(nameBox.text, 80) ~= "" then SHELL.answerModal("save") end
        end}
    end
    ask()
    return true
  end

  ---------------------------------------------------------------- the map

  local mapSearch = W.newText("map.search", "")
  local mapScroll = 0

  SHELL.setPage("map", {title = "CHOOSE A MAP", sub = "For a match on this PC", first = "map.any",
    search = function() return mapSearch end,
    onOpen = function()
      mapSearch.text, mapSearch.caret, mapSearch.anchor = "", 0, nil
      mapScroll = 0
    end,
    header = function(px, py, s)
      if W.textbox(mapSearch, px + 740 * s, py + 16 * s, px + 1052 * s, py + 56 * s, {placeholder = "Search maps", size = 17 * s}) == "submit" then W.blur() end
    end,
    draw = function(px, py, x1, y1, s)
      local x0, y0, bx1, by1 = px + 28 * s, py + 76 * s, px + 1252 * s, py + 776 * s
      SKIN.nine("panel_dark", x0, y0, bx1, by1)
      local cur = PLAY.map()
      local q = (mapSearch.text or ""):lower():match("^%s*(.-)%s*$")
      local list = {}
      if q == "" then list[1] = {title = "Surprise me", any = true} end
      for _, m in ipairs(PLAY.maps()) do if SHELL.matches(q, m.title, m.id) then list[#list + 1] = m end end
      local top, bottom = y0 + 12 * s, by1 - 12 * s
      W.region("map.list", x0, y0, bx1, by1, "arrow")
      SKIN.clip(x0, top, bx1, bottom)
      local cw, ch = 396 * s, 54 * s
      for i, m in ipairs(list) do
        local cx, cy = x0 + 12 * s + ((i - 1) % 3) * (cw + 6 * s), top + ((i - 1) // 3) * ch - mapScroll
        if cy + ch > top and cy < bottom then
          local id = m.any and "map.any" or ("map." .. ST.MODE.shortId(m.id))
          local on = m.any and cur == nil or (cur ~= nil and m.id == cur.id)
          local active = W.active
          if cy < top - 1 or cy + ch - 8 * s > bottom + 1 then W.active = false end
          local hit = KIT.chip(id, cx, cy, cx + cw, cy + ch - 8 * s, m.title .. (m.mod and "  (from a mod)" or ""), on, 17 * s)
          W.active = active
          if hit then
            PLAY.setMap(not m.any and m or nil)
            SKIN.clipEnd()
            SHELL.back()
            return
          end
        end
      end
      SKIN.clipEnd()
      if #list == 0 then FX.empty(x0, y0, bx1, by1, nil, "No map is called that.", "") end
      local total = math.ceil(#list / 3) * ch
      mapScroll = U.clamp(mapScroll - (W.wheel("map.list") + W.wheelPrefix("map.")) * ch, 0, math.max(0, total - (bottom - top)))
      KIT.scrollArea("map.list", x0, y0, bx1, by1)
      KIT.scrollbar(bx1 - 10 * s, top, bottom, mapScroll, total)
    end})
end
