-- pages: "Rules and weapons" (three views with one search: Rules, Weapons, What you changed; the help of a control is in the
-- foot, so it never covers one) and the gear page (the player's own settings of every mod, and Claude's connection).
do
  local C = SKIN.C
  local FX = SHELL.fx
  local KIT = SHELL.kit
  local MODE = ST.MODE

  ---------------------------------------------------------------- what you changed

  local scroll = 0
  local function pathOf(c) return c.path or (c.kind .. "." .. tostring(c.key)) end

  local function rowsOf(q)
    local out = {}
    for _, c in ipairs((ST.ruleChanges(ST.view()))) do
      local label, value = ST.rowTexts(c)
      if SHELL.matches(q, label, tostring(c.key), tostring(c.field), value) then out[#out + 1] = {c, label, value} end
    end
    return out
  end

  local function drawChanges(x0, y0, x1, y1, ctx)
    local s = SKIN.s
    local view = ST.view()
    local rows = rowsOf(ctx.query)
    if #rows == 0 then
      if ctx.query ~= "" then FX.empty(x0, y0, x1, y1, nil, "Nothing matches \"" .. ctx.query .. "\".", "")
      else FX.empty(x0, y0, x1, y1, "check", "Nothing is changed.", view and ("This is " .. ST.matchName(view) .. " as it was made.") or "") end
      return
    end
    local rowH = 44 * s
    local top, bottom = y0 + 8 * s, y1 - 8 * s
    W.region("changes.body", x0, y0, x1, y1, "arrow")
    for i, r in ipairs(rows) do
      local y = top + (i - 1) * rowH - scroll
      if y + rowH > top and y < bottom then
        local c = r[1]
        local fresh = ctx.isNew(pathOf(c))
        local dark = i % 2 == 0
        if fresh then SKIN.rect(x0 + 8 * s, y, x1 - 16 * s, y + rowH - 3 * s, C.gold, 0.22)
        elseif dark then SKIN.rect(x0 + 8 * s, y, x1 - 16 * s, y + rowH - 3 * s, C.black, 0.12) end
        SKIN.rect(x0 + 8 * s, y, x0 + 13 * s, y + rowH - 3 * s, fresh and C.title or C.seek)
        SKIN.text(x0 + 28 * s, y, r[2], 19 * s, fresh and C.title or C.cream, {vcenter = rowH, maxWidth = 480 * s})
        SKIN.text(x0 + 540 * s, y, r[3], 19 * s, C.gold, {vcenter = rowH, maxWidth = 420 * s})
        local active = W.active
        if y < top - 1 or y + rowH > bottom + 1 then W.active = false end
        if W.link("changes.show." .. i, x0 + 1060 * s, y + 11 * s, "Show", 16 * s, {align = "right"}) then
          W.active = active
          SHELL.showChange(c)
          return
        end
        if not ctx.readonly and W.link("changes.back." .. i, x1 - 30 * s, y + 11 * s, "Put back", 16 * s, {align = "right"}) then ST.putBack(c) end
        W.active = active
      end
    end
    local total = #rows * rowH
    scroll = U.clamp(scroll - (W.wheel("changes.body") + W.wheelPrefix("changes.")) * rowH, 0, math.max(0, total - (bottom - top)))
    KIT.scrollArea("changes.body", x0, y0, x1, y1)
    KIT.scrollbar(x1 - 10 * s, top, bottom, scroll, total)
  end

  SHELL.setTab("changes", {label = "What you changed", order = 30, draw = drawChanges, count = function(q) return #rowsOf(q) end})

  ---------------------------------------------------------------- rules and weapons

  local gearSearch = W.newText("gear.search", "")
  local VIEW_W = {widths = {130, 142, 220}}

  SHELL.setPage("rules", {first = "rules.done",
    title = "RULES AND WEAPONS",
    sub = function() return ST.view() and ST.matchName(ST.view()) or nil end,
    draw = function(px, py, x1, y1, s, ctx)
      local def, cur = SHELL.view()
      local list = SHELL.tabList()
      local items = {}
      for i, t in ipairs(list) do items[i] = {t.id == "changes" and ctx.readonly and "What is changed" or t.label, t.id} end
      VIEW_W.size = 18 * s
      local v = KIT.seg("rules.view", px + 28 * s, py + 74 * s, px + 520 * s, py + 116 * s, items, cur, VIEW_W)
      local view = ST.view()
      local n = select(2, ST.ruleChanges(view))
      if n > 0 then FX.count(px + 526 * s, py + 66 * s, n, C.seek) end
      if v then
        SHELL.selectTab(v)
        return
      end
      -- one search over the three; another view says when the matches are there
      local box = SHELL.searchBox()
      if W.textbox(box, px + 852 * s, py + 76 * s, px + 1252 * s, py + 114 * s, {placeholder = "Search rules and weapons", size = 17 * s}) == "submit" then W.blur() end
      local q = ctx.query
      if q ~= "" and def.count(q) == 0 then
        local found = false
        for _, t in ipairs(list) do
          local m = t.id ~= cur and t.id ~= "changes" and t.count(q) or 0
          if m > 0 then
            if W.link("rules.hint", px + 840 * s, py + 84 * s, KIT.n(m, "match", "matches") .. " in " .. t.label, 17 * s, {align = "right"}) then
              SHELL.selectTab(t.id)
              return
            end
            found = true
            break
          end
        end
        local own = not found and select(2, MODE.playerRows(q)) or 0
        if own > 0 and W.link("rules.hint", px + 840 * s, py + 84 * s, KIT.n(own, "match", "matches") .. " in your own settings", 17 * s, {align = "right"}) then
          local text = box.text
          SHELL.go("gear")
          gearSearch.text, gearSearch.caret, gearSearch.anchor = text, #text, nil
          return
        end
      end
      local bx0, by0, bx1, by1 = px + 28 * s, py + 128 * s, px + 1252 * s, py + 694 * s
      SKIN.nine("panel_dark", bx0, by0, bx1, by1)
      SKIN.clip(bx0, by0, bx1, by1)
      local ok, err = pcall(def.draw, bx0, by0, bx1, by1, ctx)
      SKIN.clipEnd()
      if not ok then error(err, 0) end
      if SHELL.page() ~= "rules" or select(2, SHELL.view()) ~= cur then return end
      -- the foot
      local y = py + 708 * s
      local x = px + 32 * s
      local name = view and ST.matchName(view) or ""
      local text = n == 0 and "No changes" or KIT.n(n, "change")
      SKIN.text(x, y, text, 18 * s, n > 0 and C.seek or KIT.SOFT, {vcenter = 60 * s, maxWidth = 130 * s})
      x = px + 170 * s
      if not ctx.readonly then
        if W.button("rules.reset", x, y + 6 * s, x + 170 * s, y + 52 * s, "Put all back", {size = 17 * s, enabled = n > 0}) then ST.resetToMode() end
        x = x + 180 * s
        if ST.preset and ST.preset.name and cur == "changes" then
          local label = "Back to " .. U.trim(ST.preset.name, 24)
          local w = SKIN.measure(label, 17 * s, "display") + 40 * s
          if W.button("rules.revert", x, y + 6 * s, x + w, y + 52 * s, label, {size = 17 * s}) then ST.revertPreset() end
          x = x + w + 10 * s
        end
      end
      local st = ST.statusLine()
      local help, rgb = SHELL.tip(), KIT.SOFT
      if st then help, rgb = st.text, st.kind == "error" and C.error or C.cream
      elseif not help then
        help = ctx.readonly and (SHELL.homePage.hostName() .. " decides these rules.")
          or (cur == "rules" and "Point at a rule to see what it does." or (cur == "weapons" and "Press a weapon to type exact numbers." or ("Compared with " .. name .. ".")))
      end
      local room = px + 1036 * s - x - 10 * s
      local lines = SKIN.wrap(help, 16 * s, "body", room, 2)
      for i, ln in ipairs(lines) do SKIN.text(x + 10 * s, y + (30 - #lines * 10 + (i - 1) * 20) * s, ln, 16 * s, rgb) end
      if cur == "rules" and W.link("rules.own", px + 1252 * s, py + 768 * s, "Your own settings", 15 * s, {align = "right"}) then
        SHELL.go("gear")
        return
      end
      if W.button("rules.done", px + 1052 * s, y + 4 * s, px + 1252 * s, y + 56 * s, "Done", {size = 22 * s, on = true}) then SHELL.back() end
    end})

  ---------------------------------------------------------------- the gear

  local gearScroll = 0

  SHELL.setPage("gear", {title = "YOUR SETTINGS", sub = "Only on this PC, for every mod", gear = false, undo = false, first = "gear.done",
    search = function() return gearSearch end,
    onOpen = function()
      gearSearch.text, gearSearch.caret, gearSearch.anchor = "", 0, nil
      gearScroll = 0
    end,
    header = function(px, py, s)
      if W.textbox(gearSearch, px + 900 * s, py + 16 * s, px + 1200 * s, py + 56 * s, {placeholder = "Search settings", size = 17 * s}) == "submit" then W.blur() end
    end,
    draw = function(px, py, x1, y1, s, ctx)
      local x0, y0, bx1, by1 = px + 28 * s, py + 76 * s, px + 1252 * s, py + 692 * s
      SKIN.nine("panel_dark", x0, y0, bx1, by1)
      local items, n = MODE.playerRows((gearSearch.text or ""):lower():match("^%s*(.-)%s*$"))
      local top, bottom = y0 + 8 * s, by1 - 8 * s
      W.region("gear.body", x0, y0, bx1, by1, "arrow")
      SKIN.clip(x0, top, bx1, bottom)
      local y, total, wheel, i = top - gearScroll, 0, W.wheel("gear.body"), 0
      for _, it in ipairs(items) do
        local h = (it.kind == "group" and 42 or 58) * s
        if y + h > top and y < bottom then
          if it.kind == "group" then
            SKIN.text(x0 + 22 * s, y, it.title, 21 * s, C.title, {kind = "display", vcenter = h})
            if it.sub then SKIN.text(x0 + 34 * s + SKIN.measure(it.title, 21 * s, "display"), y, it.sub, 15 * s, C.offText, {vcenter = h}) end
          else
            wheel = wheel + MODE.drawRow(it, x0, y, bx1 - 10 * s, y + h, s, false, nil, i, top, bottom)
          end
        end
        i = it.kind == "group" and 0 or i + 1
        y, total = y + h, total + h
      end
      SKIN.clipEnd()
      if n == 0 then FX.empty(x0, y0, bx1, by1, nil, "No setting is called that.", "") end
      gearScroll = U.clamp(gearScroll - wheel * 58 * s, 0, math.max(0, total - (bottom - top)))
      KIT.scrollArea("gear.body", x0, y0, bx1, by1)
      KIT.scrollbar(bx1 - 10 * s, top, bottom, gearScroll, total)
      -- Claude's connection
      local chip, good = AI.ui.backendChip()
      SKIN.text(px + 32 * s, py + 708 * s, "Claude: " .. chip, 18 * s, good and C.ok or KIT.SOFT, {vcenter = 60 * s, maxWidth = 330 * s})
      if not ctx.readonly and W.button("gear.claude", px + 370 * s, py + 714 * s, px + 600 * s, py + 760 * s, "Set up Claude", {size = 17 * s}) then
        AI.ui.S.sheet = true
        SHELL.go("ai")
        return
      end
      if W.button("gear.done", px + 1052 * s, py + 712 * s, px + 1252 * s, py + 764 * s, "Done", {size = 22 * s, on = true}) then SHELL.back() end
    end})
end
