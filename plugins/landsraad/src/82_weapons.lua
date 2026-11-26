-- weapons: the Weapons tab. A 6x7 grid that mirrors the game's weapon panel (cell = row * 6 + col), each cell with the
-- panel icon, the current name, an Ammo stepper (Off, 1..9, infinite), a Delay stepper ("Now", "Turn 3": the weapon is
-- usable from that team turn) and, with the toggle on, a Crate weight; clones as chips under their base; filter chips
-- (kind, state, tags); the bulk bar; the Crate surprises strip; keyboard navigation and a cell editor with exact numbers.
-- The helpers on WPN that read and write a document are plain functions of (document, row) so tests drive them
-- directly. Only the cells inside the scroll viewport are drawn, and only they claim mouse regions.
do
  local C = SKIN.C
  local COLS, ROWS = 6, 7
  local CELL_H, GAP, PAD = 116, 8, 10
  local AMMO_MAX_STEP, DELAY_MAX, CRATE_MAX, STEP_AMMO_MAX = 9, 20, 100, 99

  local filter = "all"              -- all | weapons | utilities | off | delayed | changed
  local tag = nil                   -- one of the tag chips, or nil
  local showCrate = false
  local sel = nil                   -- the selected row's key
  local scroll = 0
  local followSel = false
  local editor = nil                -- {key, ammo, delay, crate} text boxes of the cell editor
  local viewTop, viewBot = 0, 1e9   -- the scroll viewport (the regions of a cell are clamped to it)
  local seenCells = 0               -- cells drawn in the last frame (the frame-cost test reads it)

  WPN.FILTERS = {{"all", "All"}, {"weapons", "Weapons"}, {"utilities", "Utilities"}, {"off", "Off"},
    {"delayed", "Delayed"}, {"changed", "Changed"}}
  WPN.TAGS = {"melee", "airstrike", "explosive", "thrown", "ballistic", "fire", "animal", "movement"}

  function WPN.filter() return filter end
  function WPN.tag() return tag end
  function WPN.selected() return sel end
  function WPN.crateShown() return showCrate end
  function WPN.editorOpen() return editor ~= nil end
  function WPN.cellsDrawn() return seenCells end
  function WPN.scroll() return scroll end

  function WPN.setFilter(f)
    filter = f
  end

  function WPN.setTag(t)
    tag = (t ~= tag) and t or nil
  end

  function WPN.setCrateShown(on) showCrate = on and true or false end

  ---------------------------------------------------------------- reading and writing a document

  local function entry(doc, key)
    local w = type(doc) == "table" and doc.weapons
    local e = type(w) == "table" and w[key]
    return type(e) == "table" and e or nil
  end

  local function isMystery(row) return row.kind == "mystery" end

  -- What a field is without the row's own override: the "*" entry, else the mode's base.
  function WPN.inherited(doc, row, field)
    if isMystery(row) and field ~= "crate" then return nil end
    local star = entry(doc, "*")
    local v = star and star[field]
    if v == nil then v = row.base and row.base[field] end
    return v
  end

  function WPN.value(doc, row, field)
    if isMystery(row) and field ~= "crate" then return nil end
    local e = entry(doc, row.key)
    local v = e and e[field]
    if v == nil then v = WPN.inherited(doc, row, field) end
    return v
  end

  -- ammo, crate, delay of a row in a document (nil where unknown).
  function WPN.effective(doc, row)
    return WPN.value(doc, row, "ammo"), WPN.value(doc, row, "crate"), WPN.value(doc, row, "delay")
  end

  local LIMITS = {ammo = {-1, STEP_AMMO_MAX}, delay = {0, DELAY_MAX}, crate = {0, CRATE_MAX}}

  -- Sets one value of a row in a document (a table the caller owns). A value equal to what the row inherits removes
  -- its override, so a document only holds real changes. false when the field does not apply to the row.
  function WPN.setValue(doc, row, field, v)
    local lim = LIMITS[field]
    if not lim or type(v) ~= "number" then return false end
    if isMystery(row) and field ~= "crate" then return false end
    v = math.floor(U.clamp(v, lim[1], lim[2]))
    local w = doc.weapons
    if type(w) ~= "table" then
      w = {}
      doc.weapons = w
    end
    local e = type(w[row.key]) == "table" and w[row.key] or nil
    if v == WPN.inherited(doc, row, field) then
      if e then
        e[field] = nil
        if next(e) == nil then w[row.key] = nil end
      end
    else
      if not e then
        e = {}
        w[row.key] = e
      end
      e[field] = v
    end
    if next(w) == nil then doc.weapons = nil end
    return true
  end

  function WPN.isChanged(doc, row)
    local base = row.base
    if not base then return false end
    local a, c, d = WPN.effective(doc, row)
    if isMystery(row) then return c ~= nil and c ~= base.crate end
    return (a ~= nil and a ~= base.ammo) or (c ~= nil and c ~= base.crate) or (d ~= nil and d ~= base.delay)
  end

  ---------------------------------------------------------------- the steppers' arithmetic and texts

  -- Ammo runs Off (0), 1..9, then infinite (-1); a value above 9 (a scheme can hold up to 99) steps to infinite
  -- upwards and to 9 downwards.
  function WPN.ammoUp(v)
    if v == nil then return 1 end
    if v < 0 then return -1 end
    if v >= AMMO_MAX_STEP then return -1 end
    return v + 1
  end

  function WPN.ammoDown(v)
    if v == nil then return 0 end
    if v < 0 then return AMMO_MAX_STEP end
    if v > AMMO_MAX_STEP then return AMMO_MAX_STEP end
    return math.max(0, v - 1)
  end

  function WPN.ammoText(v)
    if v == nil then return "?" end
    if v < 0 then return "Inf" end
    if v == 0 then return "Off" end
    return tostring(v)
  end

  function WPN.delayText(v) return ST.delayText(v) end

  function WPN.crateText(v) return v == nil and "?" or ("Crate " .. v) end

  ---------------------------------------------------------------- which rows match

  local function hasTag(row, t)
    for _, x in ipairs(type(row.tags) == "table" and row.tags or {}) do
      if x == t then return true end
    end
    return false
  end

  local function cloneTitles(row)
    local out = {}
    for _, c in ipairs(type(row.clones) == "table" and row.clones or {}) do out[#out + 1] = c.title or c.name end
    return out
  end

  -- true when the search text matches the row's display name, vanilla name, key, help, tags or a clone's title.
  function WPN.queryMatches(row, q)
    if q == nil or q == "" then return true end
    if SHELL.matches(q, row.name, row.vanillaName, row.key, row.help, row.container) then return true end
    for _, t in ipairs(cloneTitles(row)) do
      if SHELL.matches(q, t) then return true end
    end
    for _, t in ipairs(type(row.tags) == "table" and row.tags or {}) do
      if SHELL.matches(q, t) then return true end
    end
    return false
  end

  function WPN.rowMatches(row, doc, q, f, t)
    f = f or filter
    if t == nil then t = tag end
    if not WPN.queryMatches(row, q) then return false end
    if t and not hasTag(row, t) then return false end
    if f == "weapons" then return row.kind == "weapon" end
    if f == "utilities" then return row.kind == "utility" end
    if f == "off" then
      local a = WPN.value(doc, row, "ammo")
      return a == 0
    elseif f == "delayed" then
      local d = WPN.value(doc, row, "delay")
      return type(d) == "number" and d > 0
    elseif f == "changed" then
      return WPN.isChanged(doc, row)
    end
    return true
  end

  -- The rows the bulk bar acts on: the panel's rows that match the filters; utilities only while the Utilities
  -- filter is on (so "All off" never removes Skip Go).
  function WPN.targets(doc, q)
    local out = {}
    for _, r in ipairs(ST.weaponRows().list) do
      if r.cell ~= nil and not isMystery(r) and (r.kind ~= "utility" or filter == "utilities")
        and WPN.rowMatches(r, doc, q) then
        out[#out + 1] = r
      end
    end
    return out
  end

  ---------------------------------------------------------------- committing

  local function labelFor(row, field)
    return (row.name or row.key) .. " " .. field
  end

  -- Sets one value and commits it (a run of steps on one value is one undo step). Returns true or false, reason.
  function WPN.set(row, field, v)
    if ST.readonly() then return false, "readonly" end
    local nd = U.copy(ST.doc())
    if not WPN.setValue(nd, row, field, v) then return false, "not-applicable" end
    return ST.commit(nd, labelFor(row, field), "w:" .. row.key .. ":" .. field)
  end

  function WPN.step(row, field, dir)
    local doc = ST.doc()
    local cur = WPN.value(doc, row, field)
    local nv
    if field == "ammo" then
      nv = dir > 0 and WPN.ammoUp(cur) or WPN.ammoDown(cur)
    else
      nv = (cur or 0) + dir
      local lim = LIMITS[field]
      nv = U.clamp(nv, lim[1], lim[2])
    end
    if nv == cur then return false, "limit" end
    return WPN.set(row, field, nv)
  end

  local function commitAll(doc, label)
    return ST.commit(doc, label)
  end

  -- Bulk actions on the target rows: "inf", "off", "delay+1", "reset", "copy" (arg = a mode id). Returns the number
  -- of rows touched, or false and a reason.
  function WPN.bulk(name, arg, q)
    if ST.readonly() then return false, "readonly" end
    local doc = U.copy(ST.doc())
    local touched = 0
    if name == "inf" or name == "off" then
      for _, r in ipairs(WPN.targets(doc, q)) do
        if WPN.setValue(doc, r, "ammo", name == "inf" and -1 or 0) then touched = touched + 1 end
      end
    elseif name == "delay+1" then
      for _, r in ipairs(WPN.targets(doc, q)) do
        local d = WPN.value(doc, r, "delay") or 0
        if d < DELAY_MAX and WPN.setValue(doc, r, "delay", d + 1) then touched = touched + 1 end
      end
    elseif name == "reset" then
      local rows = ST.weaponRows().list
      local scoped = filter ~= "all" or tag ~= nil or (q or "") ~= ""
      if not scoped then
        touched = doc.weapons and 1 or 0
        doc.weapons = nil
      else
        for _, r in ipairs(rows) do
          if WPN.rowMatches(r, doc, q) and type(doc.weapons) == "table" and doc.weapons[r.key] ~= nil then
            doc.weapons[r.key] = nil
            touched = touched + 1
          end
        end
        if doc.weapons and next(doc.weapons) == nil then doc.weapons = nil end
      end
    elseif name == "copy" then
      local ok, other = ST.call("weapons", arg)
      if not ok or type(other) ~= "table" then return false, "unavailable" end
      doc.weapons = nil
      for _, o in ipairs(other) do
        local r = ST.weaponRows().byKey[o.key]
        if r and type(o.base) == "table" then
          for _, f in ipairs{"ammo", "crate", "delay"} do
            if o.base[f] ~= nil and WPN.setValue(doc, r, f, o.base[f]) then touched = touched + 1 end
          end
        end
      end
    else
      return false, "unknown"
    end
    if touched == 0 then return 0 end
    local ok, why = commitAll(doc, "weapons " .. name)
    if not ok then return false, why end
    return touched
  end

  ---------------------------------------------------------------- the grid's geometry

  -- The cell indexes that have a base row, and the row at (cell).
  local function cellRow(cell) return ST.weaponRows().byCell[cell] end

  local function selectable(cell) return cellRow(cell) ~= nil end

  local function selCell()
    local r = sel and ST.weaponRows().byKey[sel]
    return r and r.cell or nil
  end

  -- The first panel row (lowest cell), the default selection.
  local function firstRow()
    for c = 0, COLS * ROWS - 1 do
      local r = cellRow(c)
      if r then return r end
    end
    return nil
  end

  function WPN.select(key)
    if ST.weaponRows().byKey[key] then
      sel = key
      followSel = true
      return true
    end
    return false
  end

  -- Moves the selection one step: dr rows, dc columns; stays where it is when nothing is that way.
  function WPN.move(dr, dc)
    local cur = selCell()
    if cur == nil then
      local f = firstRow()
      if f then WPN.select(f.key) end
      return f ~= nil
    end
    local r, c = cur // COLS, cur % COLS
    while true do
      r, c = r + dr, c + dc
      if r < 0 or r >= ROWS or c < 0 or c >= COLS then return false end
      local row = cellRow(r * COLS + c)
      if row then
        WPN.select(row.key)
        return true
      end
    end
  end

  ---------------------------------------------------------------- the cell editor

  local function parseAmmo(text)
    local t = U.trim(text or "", 12):lower()
    if t == "inf" or t == "infinite" or t == "i" or t == "-1" or t == "\226\136\158" then return -1 end
    local n = tonumber(t)
    if n and n == math.floor(n) and n >= 0 and n <= STEP_AMMO_MAX then return n end
    return nil
  end

  local function parseInt(text, lo, hi)
    local n = tonumber(U.trim(text or "", 12))
    if n and n == math.floor(n) and n >= lo and n <= hi then return n end
    return nil
  end

  -- The values the editor's boxes hold: ammo, delay (stored: turns greyed), crate; nil for a box that is invalid.
  function WPN.editorValues()
    if not editor then return nil end
    local ammo = (not editor.mystery) and parseAmmo(editor.ammo.text) or nil
    local from = (not editor.mystery) and parseInt(editor.delay.text, 1, DELAY_MAX + 1) or nil
    local crate = parseInt(editor.crate.text, 0, CRATE_MAX)
    return ammo, from and from - 1 or nil, crate
  end

  function WPN.openEditor(key)
    if ST.readonly() then return false end
    local row = ST.weaponRows().byKey[key or sel]
    if not row then return false end
    local a, c, d = WPN.effective(ST.doc(), row)
    local id = "wpn.ed."
    editor = {key = row.key, mystery = isMystery(row),
      ammo = W.newText(id .. "ammo", a ~= nil and (a < 0 and "inf" or tostring(a)) or ""),
      delay = W.newText(id .. "delay", d ~= nil and tostring(d + 1) or "1"),
      crate = W.newText(id .. "crate", c ~= nil and tostring(c) or "")}
    editor.first = editor.mystery and editor.crate or editor.ammo
    editor.focusNext = true
    return true
  end

  function WPN.closeEditor()
    if not editor then return false end
    editor = nil
    W.blur()
    return true
  end

  -- Writes the editor's values (all three in one undo step) and closes it. false and a reason when one is invalid.
  function WPN.applyEditor()
    if not editor then return false, "closed" end
    local row = ST.weaponRows().byKey[editor.key]
    if not row then return WPN.closeEditor() and false, "gone" end
    local ammo, delay, crate = WPN.editorValues()
    if crate == nil or (not editor.mystery and (ammo == nil or delay == nil)) then return false, "invalid" end
    local nd = U.copy(ST.doc())
    if not editor.mystery then
      WPN.setValue(nd, row, "ammo", ammo)
      WPN.setValue(nd, row, "delay", delay)
    end
    WPN.setValue(nd, row, "crate", crate)
    local ok, why = ST.commit(nd, labelFor(row, "values"))
    if ok then WPN.closeEditor() end
    return ok, why
  end

  ---------------------------------------------------------------- the keyboard

  local PLUS = {EQUALS = true, ADD = true, PLUS = true}
  local MINUS = {MINUS = true, SUBTRACT = true}
  local ENTER = {RETURN = true, ENTER = true, NUMPADENTER = true}

  -- A key press while the Weapons tab is open. true when it was used. Edits need a writable view; a read-only view
  -- still moves the selection.
  function WPN.key(key, e)
    key = type(key) == "string" and key:upper() or ""
    e = e or {}
    if editor then
      if key == "ESCAPE" or key == "ESC" then
        WPN.closeEditor()
        return true
      end
      return false
    end
    if e.ctrl or e.alt or W.focused() or W.popoverOpen() then return false end
    local rows = ST.weaponRows()
    if not sel or not rows.byKey[sel] then
      local f = firstRow()
      sel = f and f.key or nil
    end
    if key == "UP" then WPN.move(-1, 0) return true
    elseif key == "DOWN" then WPN.move(1, 0) return true
    elseif key == "LEFT" then WPN.move(0, -1) return true
    elseif key == "RIGHT" then WPN.move(0, 1) return true end
    local row = sel and rows.byKey[sel]
    if not row then return false end
    local edit = not ST.readonly()
    if PLUS[key] then
      if edit then WPN.step(row, "ammo", 1) end
    elseif MINUS[key] then
      if edit then WPN.step(row, "ammo", -1) end
    elseif key == "RBRACKET" then
      if edit and not isMystery(row) then WPN.step(row, "delay", 1) end
    elseif key == "LBRACKET" then
      if edit and not isMystery(row) then WPN.step(row, "delay", -1) end
    elseif key == "PERIOD" then
      if edit then WPN.step(row, "crate", 1) end
    elseif key == "COMMA" then
      if edit then WPN.step(row, "crate", -1) end
    elseif key == "0" or key == "NUMPAD0" then
      if edit then WPN.set(row, "ammo", 0) end
    elseif key == "I" then
      if edit then WPN.set(row, "ammo", -1) end
    elseif ENTER[key] then
      if edit then WPN.openEditor(row.key) end
    else
      return false
    end
    return true
  end

  ---------------------------------------------------------------- drawing: small pieces

  local function clamp(y0, y1) return math.max(y0, viewTop), math.min(y1, viewBot) end

  -- An infinity sign (the baked fonts have no glyph for it), `w` wide, centred on cx, cy: a lemniscate of 12 segments
  -- from unit points computed once.
  local LEMNISCATE = {}
  for i = 0, 12 do
    local t = (i / 12) * 2 * math.pi
    local d = 1 + math.sin(t) ^ 2
    LEMNISCATE[i + 1] = {math.cos(t) / d * 0.625, math.sin(t) * math.cos(t) / d * 0.242}
  end

  local function infinity(cx, cy, w, rgb)
    local col = SKIN.col(rgb)
    local th = math.max(1.5, SKIN.s * 2)
    local px, py
    for i = 1, #LEMNISCATE do
      local x, y = cx + w * LEMNISCATE[i][1] * 2, cy + w * LEMNISCATE[i][2] * 2
      if px then wum.draw.hudLine(px, py, x, y, col, th) end
      px, py = x, y
    end
  end

  -- "-   value   +" as one string whose glyphs sit at the two ends of `width` pixels (spaces fill the gaps; measured
  -- with the cached text sizes, built once per value and width).
  local padCache, nPad = {}, 0
  local function padded(value, width, size, extra)
    local key = value .. "\0" .. math.floor(width) .. "\0" .. math.floor(size * 2) .. "\0" .. (extra or 0)
    local hit = padCache[key]
    if hit then return hit[1], hit[2] end
    local wl, wv = SKIN.measure("-", size, "display"), SKIN.measure(value, size, "display")
    local wr, ws = SKIN.measure("+", size, "display"), math.max(SKIN.measure(" ", size, "display"), 1)
    local gap = math.max(1, math.floor((width - wl - wv - wr - (extra or 0)) / ws / 2))
    local sp = string.rep(" ", gap)
    local tail = (extra or 0) > 0 and string.rep(" ", math.ceil(extra / ws)) or ""
    hit = {"-" .. sp .. value .. tail .. sp .. "+", "-" .. sp}
    if nPad >= 400 then padCache, nPad = {}, 0 end
    padCache[key] = hit
    nPad = nPad + 1
    return hit[1], hit[2]
  end

  -- [-] value [+] in a rect: one line of text (1 draw call, 1 region; o.pill adds a pill behind it). A click on the left or right
  -- third steps. Returns -1, +1 or nil. The region is clamped to the scroll viewport. o: {enabled, canDown, canUp,
  -- infinite (draws the sign after `text`), rgb, size}.
  local function stepper(id, x0, y0, x1, y1, text, o)
    local enabled = o.enabled ~= false
    local h = y1 - y0
    local cy0, cy1 = clamp(y0, y1)
    local vis = cy1 > cy0 + h * 0.5
    local canDown, canUp = enabled and o.canDown ~= false, enabled and o.canUp ~= false
    local third = (x1 - x0) / 3
    local result
    local over = false
    if vis then
      W.region(id, x0, cy0, x1, cy1)
      over = W.active and W.inside(x0, cy0, x1, cy1)
      local c = W.clicked(id)
      if c and c.x then
        if c.x < x0 + third and canDown then result = -1
        elseif c.x >= x1 - third and canUp then result = 1 end
      end
    end
    if o.pill then SKIN.nine(enabled and "btn" or "btn_off", x0, y0, x1, y1) end
    if over then
      local mx = W.mx
      if mx < x0 + third and canDown then SKIN.rect(x0 + h * 0.15, y0 + h * 0.15, x0 + third, y1 - h * 0.2, C.btnHover, 0.8)
      elseif mx >= x1 - third and canUp then SKIN.rect(x1 - third, y0 + h * 0.15, x1 - h * 0.15, y1 - h * 0.2, C.btnHover, 0.8) end
    end
    local size = o.size or h * 0.55
    local rgb = o.rgb or (enabled and C.cream or C.offText)
    local infW = o.infinite and math.min(third * 0.9, h * 1.5) or 0
    local str, prefix = padded(text, x1 - x0 - h * 0.5, size, infW)
    SKIN.text((x0 + x1) / 2, y0 + (h - size * 1.15) / 2, str, size, rgb, {kind = "display", align = "center"})
    if o.infinite then
      -- the sign sits in the spaces after the word: from the string's left end, past "-", the gap and the word
      local left = (x0 + x1) / 2 - SKIN.measure(str, size, "display") / 2
      local at = left + SKIN.measure(prefix, size, "display") + SKIN.measure(text, size, "display")
      infinity(at + 8 * SKIN.s + infW * 0.4, (y0 + y1) / 2, infW * 0.7, rgb)
    end
    return result
  end

  local function iconIn(name, x0, y0, x1, y1, off)
    local f = wum.draw.weaponIcon
    local ok = false
    if type(f) == "function" then
      local good, r = pcall(f, name, x0, y0, x1, y1, {state = off and "off" or "normal", tint = SKIN.col(0xFFFFFF)})
      ok = good and r == true
    end
    return ok
  end

  local function initialsTile(text, x0, y0, x1, y1)
    SKIN.rect(x0, y0, x1, y1, C.dark)
    SKIN.text((x0 + x1) / 2, y0, U.trim(text, 2):upper(), (y1 - y0) * 0.45, C.cream,
      {kind = "display", align = "center", vcenter = y1 - y0})
  end

  ---------------------------------------------------------------- drawing: a cell

  local function cloneChip(row, x, y, s, maxW)
    local clones = type(row.clones) == "table" and row.clones or {}
    if #clones == 0 then return end
    local text = "+ " .. tostring(clones[1].title or clones[1].name) .. (#clones > 1 and (" +" .. (#clones - 1)) or "")
      .. " (shares)"
    SKIN.text(x, y, text, 11 * s, C.seek, {maxWidth = maxW})
  end

  local function drawCell(row, x0, y0, x1, y1, ctx, doc, dim)
    local s = SKIN.s
    local ro = ctx.readonly
    local base = SKIN.alpha
    if dim then SKIN.alpha = base * 0.3 end
    local ammo, crate, delay = WPN.effective(doc, row)
    local off = ammo == 0
    local rid = "wpn.cell." .. row.key
    local cy0, cy1 = clamp(y0, y1)
    if cy1 > cy0 then W.region(rid, x0, cy0, x1, cy1, "hand") end
    local selected = sel == row.key
    local st = (cy1 > cy0) and W.state(rid, x0, cy0, x1, cy1, true) or "normal"
    SKIN.nine(selected and "btn_press" or (st == "hover" and "btn_hover" or "panel_dark"), x0, y0, x1, y1)
    local pad = 6 * s
    local isz = 44 * s
    local ix0, iy0 = x0 + pad, y0 + pad
    if not iconIn(row.key, ix0, iy0, ix0 + isz, iy0 + isz, off) and not row.hasIcon then
      -- weaponIcon already drew the initials for a missing icon; nothing more to do
    end
    local tx = ix0 + isz + 6 * s
    local nameCol = off and C.offText or C.title
    SKIN.text(tx, y0 + pad - 2 * s, row.name or row.key, 16 * s, nameCol, {kind = "display", maxWidth = x1 - tx - pad})
    local chipY = y0 + pad + 20 * s
    if row.takenBy then
      SKIN.text(tx, chipY, "slot: " .. tostring(row.takenBy), 11 * s, C.offText, {maxWidth = x1 - tx - pad})
    else
      cloneChip(row, tx, chipY, s, x1 - tx - pad)
    end
    -- the steppers
    local rh = 25 * s
    local ay0 = y0 + 52 * s
    SKIN.nine(ro and "btn_off" or "btn", x0 + pad, ay0, x1 - pad, ay0 + 2 * rh + 4 * s)
    local newA = ctx.isNew("weapons." .. row.key .. ".ammo")
    local d = stepper("wpn." .. row.key .. ".a", x0 + pad, ay0, x1 - pad, ay0 + rh,
      ammo == -1 and "Ammo" or ("Ammo " .. WPN.ammoText(ammo)),
      {enabled = not ro, canDown = ammo ~= 0, canUp = ammo ~= -1, infinite = ammo == -1, size = 13 * s,
       rgb = newA and C.title or (off and C.offText or (WPN.isChanged(doc, row) and C.gold or nil))})
    if d then sel = row.key WPN.step(row, "ammo", d) end
    local dy0 = ay0 + rh + 4 * s
    local half = (x1 - x0 - 2 * pad - 4 * s) / 2
    local dx1 = showCrate and (x0 + pad + half) or (x1 - pad)
    local newD = ctx.isNew("weapons." .. row.key .. ".delay")
    d = stepper("wpn." .. row.key .. ".d", x0 + pad, dy0, dx1, dy0 + rh, WPN.delayText(delay),
      {enabled = not ro, canDown = (delay or 0) > 0, canUp = (delay or 0) < DELAY_MAX, size = 13 * s,
       rgb = newD and C.title or ((delay or 0) > 0 and C.gold or nil)})
    if d then sel = row.key WPN.step(row, "delay", d) end
    if showCrate then
      local newC = ctx.isNew("weapons." .. row.key .. ".crate")
      d = stepper("wpn." .. row.key .. ".c", x0 + pad + half + 4 * s, dy0, x1 - pad, dy0 + rh, WPN.crateText(crate),
        {enabled = not ro, canDown = (crate or 0) > 0, canUp = (crate or 0) < CRATE_MAX, size = 13 * s,
         rgb = newC and C.title or nil})
      if d then sel = row.key WPN.step(row, "crate", d) end
    end
    if selected then wum.draw.hudRect(x0, y0, x1, y1, SKIN.col(C.title, 1), false, math.max(2, 2.5 * s)) end
    SKIN.alpha = base
    if cy1 > cy0 and st == "hover" then
      local tip = row.help or ""
      if row.name and row.vanillaName and row.name ~= row.vanillaName then
        tip = row.vanillaName .. (tip ~= "" and (": " .. tip) or "")
      end
      SHELL.setTip(tip, x0, math.min(y1 + 6 * s, viewBot - 60 * s))
    end
    if cy1 > cy0 and W.clicked(rid) then WPN.select(row.key) end
  end

  -- A panel cell that only a clone sits in: its icon, the clone's title and who it shares with.
  local function drawGhost(clones, x0, y0, x1, y1, dim)
    local s = SKIN.s
    local base = SKIN.alpha
    SKIN.alpha = base * (dim and 0.2 or 0.55)
    SKIN.nine("panel_dark", x0, y0, x1, y1)
    local c = clones[1]
    local pad, isz = 6 * s, 44 * s
    iconIn(c.name, x0 + pad, y0 + pad, x0 + pad + isz, y0 + pad + isz, false)
    local tx = x0 + pad + isz + 6 * s
    SKIN.text(tx, y0 + pad - 2 * s, tostring(c.title or c.name), 16 * s, C.title,
      {kind = "display", maxWidth = x1 - tx - pad})
    local bname = c.base and (c.base.name or c.base.key) or "?"
    for i, ln in ipairs(SKIN.wrap("shares " .. bname .. "'s settings", 12 * s, "body", x1 - tx - pad, 3)) do
      SKIN.text(tx, y0 + pad + 20 * s + (i - 1) * 14 * s, ln, 12 * s, C.cream)
    end
    SKIN.alpha = base
    local cy0, cy1 = clamp(y0, y1)
    if cy1 > cy0 and c.base then
      local rid = "wpn.ghost." .. tostring(c.name)
      W.region(rid, x0, cy0, x1, cy1, "hand")
      if W.clicked(rid) then WPN.select(c.base.key) end
    end
  end

  ---------------------------------------------------------------- drawing: the strip of crate weights

  local function stripItems()
    local out = {}
    for _, r in ipairs(ST.weaponRows().list) do
      if isMystery(r) or r.cell == nil then out[#out + 1] = r end
    end
    return out
  end

  local function drawStrip(items, x0, y0, x1, ctx, doc, q, s)
    SKIN.text(x0, y0, "CRATE SURPRISES", 17 * s, C.title, {kind = "display"})
    SKIN.text(x0 + 200 * s, y0 + 3 * s, "How often each kind of crate content comes up (weight 0 to 100).", 13 * s, C.offText,
      {maxWidth = x1 - x0 - 210 * s})
    local ncol = 4
    local cw = (x1 - x0 - (ncol - 1) * 10 * s) / ncol
    local rh = 32 * s
    local top = y0 + 30 * s
    for i, r in ipairs(items) do
      local col, rw = (i - 1) % ncol, (i - 1) // ncol
      local ix0 = x0 + col * (cw + 10 * s)
      local iy0 = top + rw * (rh + 6 * s)
      if iy0 + rh > viewTop and iy0 < viewBot then
        local dim = not WPN.rowMatches(r, doc, q)
        local base = SKIN.alpha
        if dim then SKIN.alpha = base * 0.3 end
        SKIN.nine("panel_dark", ix0, iy0, ix0 + cw, iy0 + rh)
        SKIN.text(ix0 + 8 * s, iy0, r.name or r.key, 14 * s, C.cream, {vcenter = rh, maxWidth = cw * 0.5})
        local crate = WPN.value(doc, r, "crate")
        local newC = ctx.isNew("weapons." .. r.key .. ".crate")
        local d = stepper("wpn." .. r.key .. ".c", ix0 + cw * 0.52, iy0 + 3 * s, ix0 + cw - 6 * s, iy0 + rh - 3 * s,
          tostring(crate or "?"), {enabled = not ctx.readonly, canDown = (crate or 0) > 0,
            canUp = (crate or 0) < CRATE_MAX, size = 14 * s,
            rgb = newC and C.title or (WPN.isChanged(doc, r) and C.gold or nil)})
        if d then WPN.step(r, "crate", d) end
        SKIN.alpha = base
      end
    end
  end

  ---------------------------------------------------------------- drawing: the editor

  local function drawEditor(bx0, by0, bx1, by1, s)
    local ed = editor
    local row = ST.weaponRows().byKey[ed.key]
    SKIN.rect(bx0, by0, bx1, by1, C.black, 0.5)
    W.region("wpn.ed.scrim", bx0, by0, bx1, by1, "arrow")
    local w, h = 520 * s, 300 * s
    local x0, y0 = (bx0 + bx1) / 2 - w / 2, (by0 + by1) / 2 - h / 2
    W.region("wpn.ed", x0, y0, x0 + w, y0 + h, "arrow")
    SKIN.nine("panel", x0, y0, x0 + w, y0 + h)
    SKIN.text(x0 + 26 * s, y0 + 18 * s, (row and (row.name or row.key) or ed.key):upper(), 24 * s, C.title,
      {kind = "display", maxWidth = w - 52 * s})
    local ammo, delay, crate = WPN.editorValues()
    local rows = {}
    if not ed.mystery then
      rows[#rows + 1] = {ed.ammo, "Ammo (0 = off, inf)", ammo ~= nil}
      rows[#rows + 1] = {ed.delay, "Available from turn (1 = now)", delay ~= nil}
    end
    rows[#rows + 1] = {ed.crate, "Crate weight (0 to 100)", crate ~= nil}
    if ed.focusNext then
      ed.focusNext = false
      W.focusText(ed.first)
    end
    local submit = false
    for i, r in ipairs(rows) do
      local ry = y0 + 66 * s + (i - 1) * 52 * s
      SKIN.text(x0 + 26 * s, ry, r[2], 17 * s, r[3] and C.cream or C.error, {vcenter = 38 * s, maxWidth = 250 * s})
      if W.textbox(r[1], x0 + 290 * s, ry, x0 + w - 26 * s, ry + 38 * s, {size = 19 * s}) == "submit" then submit = true end
    end
    local ok = ed.mystery and crate ~= nil or (ammo ~= nil and delay ~= nil and crate ~= nil)
    local by = y0 + h - 64 * s
    if W.button("wpn.ed.apply", x0 + w - 330 * s, by, x0 + w - 180 * s, by + 42 * s, "Apply",
      {size = 19 * s, enabled = ok, on = ok}) then submit = true end
    if W.button("wpn.ed.cancel", x0 + w - 166 * s, by, x0 + w - 26 * s, by + 42 * s, "Cancel", {size = 19 * s}) then
      WPN.closeEditor()
      return
    end
    if submit and ok then WPN.applyEditor() end
  end

  ---------------------------------------------------------------- drawing: the tab

  local function drawBody(x0, y0, x1, y1, ctx)
    local s = SKIN.s
    local doc = ST.view()
    local rows = ST.weaponRows()
    if not doc or #rows.list == 0 then
      local msg = not doc and "The host has not published any rules yet." or "The weapon list is not available yet."
      SKIN.text((x0 + x1) / 2, y0 + 40 * s, msg, 20 * s, C.offText, {align = "center", maxWidth = x1 - x0 - 32 * s})
      return
    end
    if not sel or not rows.byKey[sel] then
      local f = firstRow()
      sel = f and f.key or nil
    end
    local q = ctx.query
    local ro = ctx.readonly
    local pad = PAD * s
    local chH = 30 * s
    -- filter chips: text chips in one strip per line (the chosen one gets a pill), flowing over as many lines as they
    -- need. Layout first, then one well per line, then the chips.
    local x, y = x0 + pad, y0 + 8 * s
    local limit = x1 - pad
    local items, lines = {}, {}
    for _, f in ipairs(WPN.FILTERS) do items[#items + 1] = {"wpn.f." .. f[1], f[2], filter == f[1], f[1], false} end
    for _, t in ipairs(WPN.TAGS) do
      items[#items + 1] = {"wpn.t." .. t, t:sub(1, 1):upper() .. t:sub(2), tag == t, t, true}
    end
    local line = nil
    for i, it in ipairs(items) do
      local w = SKIN.measure(it[2], 15 * s, "display") + 22 * s
      if i == #WPN.FILTERS + 1 then x = x + 10 * s end
      if not line or x + w > limit then
        if line then y = y + chH + 6 * s end
        x = x0 + pad
        line = {x = x, y = y, items = {}}
        lines[#lines + 1] = line
      end
      it.x, it.w = x, w
      line.items[#line.items + 1] = it
      line.x1 = x + w
      x = x + w + 2 * s
    end
    for _, ln in ipairs(lines) do
      SKIN.nine("well", ln.x, ln.y, ln.x1, ln.y + chH)
      for _, it in ipairs(ln.items) do
        local cx0, cx1 = it.x, it.x + it.w
        W.region(it[1], cx0, ln.y, cx1, ln.y + chH)
        local st = W.state(it[1], cx0, ln.y, cx1, ln.y + chH, true)
        if it[3] then SKIN.nine("btn_press", cx0, ln.y, cx1, ln.y + chH) end
        SKIN.text((cx0 + cx1) / 2, ln.y + (chH - 15 * s * 1.15) / 2, it[2], 15 * s,
          it[3] and C.title or (st == "hover" and C.title or C.cream), {kind = "display", align = "center"})
        if W.clicked(it[1]) then
          if it[5] then WPN.setTag(it[4]) else filter = it[4] end
        end
      end
    end
    x = x0 + pad
    -- the bulk bar
    y = y + chH + 8 * s
    x = x0 + pad
    local nTargets = #WPN.targets(doc, q)
    local function bulkBtn(id, label, enabled, w)
      local hit = W.button(id, x, y, x + w, y + chH, label, {size = 15 * s, enabled = enabled})
      x = x + w + 6 * s
      return hit
    end
    local can = not ro and nTargets > 0
    if bulkBtn("wpn.b.inf", "All Inf", can, 96 * s) then WPN.bulk("inf", nil, q) end
    if bulkBtn("wpn.b.off", "All off", can, 96 * s) then WPN.bulk("off", nil, q) end
    if bulkBtn("wpn.b.delay", "Delay all +1", can, 140 * s) then WPN.bulk("delay+1", nil, q) end
    if bulkBtn("wpn.b.reset", "Reset weapons", not ro, 150 * s) then WPN.bulk("reset", nil, q) end
    local cx0 = x
    if bulkBtn("wpn.b.copy", "Copy from mode...", not ro, 190 * s) then
      local items = {}
      local cur = ST.modeId()
      for _, m in ipairs(ST.modes()) do
        if m.id ~= cur then items[#items + 1] = {label = m.title or m.id, value = m.id} end
      end
      W.togglePopover("wpn.copy", cx0, y, cx0 + 190 * s, y + chH, items, function(id) WPN.bulk("copy", id, q) end,
        "Copy weapons from")
    end
    W.isOpen("wpn.copy")
    SKIN.text(x + 6 * s, y, (filter ~= "all" or tag or q ~= "") and (nTargets .. " shown") or "", 14 * s, C.offText,
      {vcenter = chH})
    local cw0 = x1 - pad - 190 * s
    if W.button("wpn.crate", cw0, y, x1 - pad, y + chH, "Crate weights", {size = 15 * s, on = showCrate}) then
      showCrate = not showCrate
    end
    y = y + chH + 8 * s
    -- the scroll viewport
    viewTop, viewBot = y, y1 - 2 * s
    local vh = viewBot - viewTop
    local gw = x1 - x0 - 2 * pad
    local gap = GAP * s
    local cw = (gw - (COLS - 1) * gap) / COLS
    local chh = CELL_H * s
    local gridH = ROWS * (chh + gap)
    local items = stripItems()
    local stripRows = math.ceil(#items / 4)
    local stripH = (#items > 0) and (38 * s + stripRows * (32 * s + 6 * s) + 12 * s) or 0
    local total = gridH + stripH
    local maxScroll = math.max(0, total - vh)
    W.region("wpn.view", x0, viewTop, x1, viewBot, "arrow")
    scroll = U.clamp(scroll - (W.wheel("wpn.view") + W.wheelPrefix("wpn.")) * (chh + gap) * 0.5, 0, maxScroll)
    if followSel then
      followSel = false
      local c = selCell()
      if c then
        local top = (c // COLS) * (chh + gap)
        if top < scroll then scroll = top
        elseif top + chh > scroll + vh then scroll = top + chh - vh end
        scroll = U.clamp(scroll, 0, maxScroll)
      end
    end
    SKIN.clip(x0, viewTop, x1, viewBot)
    local gy = viewTop - scroll
    local n = 0
    for r = 0, ROWS - 1 do
      local cy0 = gy + r * (chh + gap)
      if cy0 + chh > viewTop and cy0 < viewBot then
        for c = 0, COLS - 1 do
          local cell = r * COLS + c
          local cx0 = x0 + pad + c * (cw + gap)
          local row = rows.byCell[cell]
          if row then
            n = n + 1
            drawCell(row, cx0, cy0, cx0 + cw, cy0 + chh, ctx, doc, not WPN.rowMatches(row, doc, q))
          elseif rows.clones[cell] then
            n = n + 1
            local cl = rows.clones[cell]
            drawGhost(cl, cx0, cy0, cx0 + cw, cy0 + chh, not WPN.queryMatches(cl[1].base, q))
          else
            local base = SKIN.alpha
            SKIN.alpha = base * 0.25
            SKIN.nine("panel_dark", cx0, cy0, cx0 + cw, cy0 + chh)
            SKIN.alpha = base
          end
        end
      end
    end
    seenCells = n
    if stripH > 0 then
      local sy = gy + gridH + 6 * s
      if sy + stripH > viewTop and sy < viewBot then drawStrip(items, x0 + pad, sy, x1 - pad, ctx, doc, q, s) end
    end
    SKIN.clipEnd()
    if maxScroll > 0 then
      local th = math.max(24 * s, vh * vh / total)
      local ty = viewTop + (vh - th) * (scroll / maxScroll)
      SKIN.rect(x1 - 6 * s, ty, x1 - 3 * s, ty + th, C.light2, 0.8)
    end
    if editor then drawEditor(x0, y0, x1, y1, s) end
  end

  local function countMatches(q)
    local doc = ST.view()
    if not doc then return 0 end
    local n = 0
    for _, r in ipairs(ST.weaponRows().list) do
      if WPN.queryMatches(r, q) then n = n + 1 end
    end
    return n
  end

  SHELL.setTab("weapons", {label = "Weapons", order = 20, draw = drawBody, count = countMatches, key = WPN.key})

  -- A change on the doc behind the panel's back (or another mode) can leave the editor open on a gone row.
  U.on("shell.open", function(open)
    if not open then editor = nil end
  end)
end
