-- fx: Landsraad's own motion and marking helpers (the vendored kit in 55, 60 and 70 stays as Holo ships it). The
-- eased progress of a timed motion, the flash of a value that just changed, the slow pulse of what is new from the
-- host, the rounded gold ring of a selected card or cell, a count badge, an empty state, and the condensed form of a
-- change list (many weapons that got the same value read as one line). Everything here is cheap on purpose: a marker
-- is one draw call, and a motion that has ended costs a table lookup.
do
  local C = SKIN.C
  local FX = {}
  SHELL.fx = FX

  FX.OPEN_MS, FX.TAB_MS, FX.FLASH_MS, FX.POP_MS = 140, 130, 750, 260

  -- 0..1 of a motion that began at t0 (U.now() ms) and lasts dur ms, eased out; 1 when it never began.
  function FX.ease(t0, dur)
    if not t0 then return 1 end
    local t = (U.now() - t0) / dur
    if t >= 1 then return 1 end
    if t <= 0 then return 0 end
    local k = 1 - t
    return 1 - k * k * k
  end

  -- 0..1, slow and smooth (a period of about 1.6 s): what is new from the host breathes until the player has seen it.
  function FX.pulse()
    return 0.5 + 0.5 * math.sin(U.now() / 260)
  end

  ---------------------------------------------------------------- the flash of a changed value

  -- FX.flash(key, value) -> 0..1: how strongly the thing `key` shows that its value just changed (1 at the change,
  -- 0 from FLASH_MS on, and 0 the first time a key is seen). Whoever changed it: a stepper, Undo, a preset, Claude's
  -- proposal, the host. The caller draws a gold wash of that strength.
  local seen = {}
  local frame = 0

  -- Once per drawn frame (MAIN): a key that was not asked about in the frame before starts over without a flash, so
  -- a row that scrolls back into view, or the panel opening again, never flashes for an old change.
  function FX.tick() frame = frame + 1 end

  function FX.flash(key, value)
    local e = seen[key]
    if not e or e.f < frame - 1 then
      if not e then
        e = {}
        seen[key] = e
      end
      e.v, e.at, e.f = value, nil, frame
      return 0
    end
    e.f = frame
    if e.v ~= value then e.v, e.at = value, U.now() end
    local at = e.at
    if not at then return 0 end
    local t = (U.now() - at) / FX.FLASH_MS
    if t >= 1 then
      e.at = nil
      return 0
    end
    return (1 - t) * (1 - t)
  end

  -- Nothing flashes for what changed while nobody looked.
  function FX.forget() seen = {} end

  -- A gold wash over a rect, `k` strong (0..1).
  function FX.wash(x0, y0, x1, y1, k, rgb)
    if k > 0.01 then SKIN.rect(x0, y0, x1, y1, rgb or C.seek, 0.34 * k) end
  end

  ---------------------------------------------------------------- markers

  -- The ring of a selected card or cell: the kit's rounded white frame tinted gold, its hole over the shape, so the
  -- corners follow the card instead of cutting across it. One draw call (a plain outline without the atlas).
  function FX.ring(x0, y0, x1, y1, rgb, a)
    local s = SKIN.s
    local rects = SKIN.atlas and SKIN.atlas.panels and SKIN.atlas.panels.rects
    if rects and rects.frame_corner and SKIN.texture("panels") then
      local g = 5 * s
      SKIN.frameAround("frame_corner", x0 + g, y0 + g, x1 - g, y1 - g, {tint = rgb or C.title, a = a})
    else
      wum.draw.hudRect(x0, y0, x1, y1, SKIN.col(rgb or C.title, a or 1), false, math.max(2, 2.5 * s))
    end
  end

  -- The thin gold outline of the chosen segment of a row of choices (the pressed look alone is hard to tell from the
  -- rest, and a read-only row draws every segment alike).
  function FX.chosen(x0, y0, x1, y1, rgb)
    local s = SKIN.s
    wum.draw.hudRect(x0 + 2 * s, y0 + 2 * s, x1 - 2 * s, y1 - 2 * s, SKIN.col(rgb or C.title, 1), false, math.max(2, 2 * s))
  end

  -- A small round count on the corner of a control (the changes behind a tab). Returns its width.
  local countText = {}
  function FX.count(xr, y, n, rgb)
    local s = SKIN.s
    local t = countText[n]
    if not t then
      t = n > 99 and "99+" or tostring(n)
      countText[n] = t
    end
    local size = 13 * s
    local w = math.max(SKIN.measure(t, size, "body") + size * 1.1, size * 1.7)
    local h = size * 1.7
    SKIN.nine("bar_fill", xr - w, y, xr, y + h, {tint = rgb or C.white})
    SKIN.text(xr - w / 2, y, t, size, C.ink, {align = "center", vcenter = h})
    return w
  end

  ---------------------------------------------------------------- an empty state

  -- A centred "nothing here" for a tab body: an atlas icon, a title and a line or two of what to do about it.
  function FX.empty(x0, y0, x1, y1, icon, title, text)
    local s = SKIN.s
    local cx = (x0 + x1) / 2
    local w = math.min((x1 - x0) - 80 * s, 640 * s)
    local lines = (text and text ~= "") and SKIN.wrap(text, 18 * s, "body", w, 3) or {}
    local isz = icon and 56 * s or 0
    local total = isz + (icon and 10 * s or 0) + 34 * s + #lines * 24 * s
    local y = math.max(y0 + 16 * s, y0 + ((y1 - y0) - total) * 0.42)
    if icon then
      SKIN.icon(icon, cx - isz / 2, y, isz, "normal", {a = 0.85})
      y = y + isz + 10 * s
    end
    SKIN.text(cx, y, title, 24 * s, C.gold, {kind = "display", align = "center", maxWidth = (x1 - x0) - 40 * s})
    y = y + 34 * s
    for i, ln in ipairs(lines) do
      SKIN.text(cx, y + (i - 1) * 24 * s, ln, 18 * s, C.offText, {align = "center"})
    end
    return y + #lines * 24 * s
  end

  ---------------------------------------------------------------- condensed changes

  local FIELD_WORD = {ammo = "ammo", delay = "delay", crate = "crate weight"}

  local function rowOf(c)
    return {label = ST.labelText(c), from = ST.valueText(c, c.from), to = ST.valueText(c, c.to), kind = c.kind, change = c}
  end

  -- Rows for people from a change list: {label, from, to, kind, change, n, names}. A mode, scheme or setting change
  -- is one row each and comes first. Weapon changes that give minGroup (3) or more weapons the same value of the same
  -- field are one row ("12 weapons: delay", names = theirs, from = the old value when they shared one), so "melee
  -- only for three turns" reads as two lines instead of forty; the biggest groups come first, single weapons last.
  -- Returns the rows and the counts by kind.
  function ST.condense(list, minGroup)
    minGroup = minGroup or 3
    local rows, groups, order = {}, {}, {}
    local counts = {mode = 0, scheme = 0, weapon = 0, setting = 0, teams = 0}
    local weapons = {}
    for _, c in ipairs(type(list) == "table" and list or {}) do
      if c.kind == "weapon" then
        if not weapons[c.key] then
          weapons[c.key] = true
          counts.weapon = counts.weapon + 1
        end
      elseif counts[c.kind] then
        counts[c.kind] = counts[c.kind] + 1
      end
      if c.kind == "weapon" and c.field then
        local k = c.field .. "\0" .. ST.valueText(c, c.to)
        local g = groups[k]
        if not g then
          g = {field = c.field, items = {}}
          groups[k] = g
          order[#order + 1] = g
        end
        g.items[#g.items + 1] = c
      else
        rows[#rows + 1] = rowOf(c)
      end
    end
    -- the groups that tell most come first (the biggest; ties keep the order of the list)
    for i, g in ipairs(order) do g.at = i end
    table.sort(order, function(x, y)
      if #x.items ~= #y.items then return #x.items > #y.items end
      return x.at < y.at
    end)
    for _, g in ipairs(order) do
      if #g.items >= minGroup then
        local first = rowOf(g.items[1])
        local names, same = {}, true
        for i, c in ipairs(g.items) do
          local w = ST.weapon(c.key)
          names[i] = w and w.name or tostring(c.key)
          if ST.valueText(c, c.from) ~= first.from then same = false end
        end
        rows[#rows + 1] = {label = #g.items .. " weapons: " .. (FIELD_WORD[g.field] or g.field), from = same and first.from or nil,
          to = first.to, kind = "weapon", change = g.items[1], n = #g.items, names = names}
      else
        for _, c in ipairs(g.items) do rows[#rows + 1] = rowOf(c) end
      end
    end
    return rows, counts
  end

  -- "2 rules, 12 weapons, 1 mode setting" from the counts of ST.condense ("" when nothing changed).
  function ST.countsText(counts)
    local parts = {}
    local function add(n, one, many)
      if n > 0 then parts[#parts + 1] = n .. " " .. (n == 1 and one or many) end
    end
    if counts.mode > 0 then parts[#parts + 1] = "the mode" end
    add(counts.scheme, "rule", "rules")
    add(counts.weapon, "weapon", "weapons")
    add(counts.setting, "mode setting", "mode settings")
    add(counts.teams or 0, "team setting", "team settings")
    return table.concat(parts, ", ")
  end

  -- "Worm health 150 hp, 12 weapons: delay Turn 3, ..." for a toast or a status line: at most `max` condensed rows.
  function ST.changesLine(list, max)
    local rows = ST.condense(list)
    max = max or 3
    local parts = {}
    for i = 1, math.min(max, #rows) do parts[i] = rows[i].label .. " " .. rows[i].to end
    local more = #rows - #parts
    return table.concat(parts, ", ") .. (more > 0 and (", +" .. more .. " more") or ""), #rows, rows
  end
end
