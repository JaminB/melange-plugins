-- weapons: the Weapons tab. A 6x7 grid that mirrors the game's weapon panel (cell = row * 6 + col), each cell with the
-- panel icon, the current name, an Ammo stepper (Off, 1..9, infinite), a Delay stepper ("Now", "Turn 3": the weapon is
-- usable from that team turn) and, with the toggle on, a Crate weight; clones as chips under their base; filter chips
-- (kind, state, tags); the bulk bar; the Crate surprises strip; keyboard navigation and a cell editor with exact numbers.
-- The helpers on WPN that read and write a document are plain functions of (document, row) so tests drive them
-- directly. Only the cells inside the scroll viewport are drawn, and only they claim mouse regions (one per cell).
do
  local C = SKIN.C
  local FX = SHELL.fx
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

  -- A resolved document (what a peer reads from the lobby) writes every weapon as [ammo, crate, delay]; the authoring
  -- form writes {ammo, crate, delay}. Read both: a peer's grid used to show the mode's base values for the host's
  -- resolved weapons. The field view of an array is made once per array table.
  local asFields = setmetatable({}, {__mode = "k"})

  local function entry(doc, key)
    local w = type(doc) == "table" and doc.weapons
    local e = type(w) == "table" and w[key]
    if type(e) ~= "table" then return nil end
    if e[1] ~= nil and e.ammo == nil and e.crate == nil and e.delay == nil then
      local f = asFields[e]
      if not f then
        f = {ammo = e[1], crate = e[2], delay = e[3]}
        asFields[e] = f
      end
      return f
    end
    return e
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

  -- ammo, crate, delay of a row in a document (nil where unknown): WPN.value of the three fields, with the two
  -- entries looked up once (every visible cell asks this every frame).
  function WPN.effective(doc, row)
    local e, star = entry(doc, row.key), entry(doc, "*")
    local b = row.base
    local c = e and e.crate
    if c == nil then c = star and star.crate end
    if c == nil then c = b and b.crate end
    if isMystery(row) then return nil, c, nil end
    local a = e and e.ammo
    if a == nil then a = star and star.ammo end
    if a == nil then a = b and b.ammo end
    local d = e and e.delay
    if d == nil then d = star and star.delay end
    if d == nil then d = b and b.delay end
    return a, c, d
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
  -- The grid is drawn every frame, so the drawing keeps garbage and draw calls down: one mouse region per cell (its
  -- steppers are hit-tested from the cell's click), strings built once per row and per value, option tables reused,
  -- and what depends only on the document, the search and the filters computed when one of them changes.

  local function clamp(y0, y1) return math.max(y0, viewTop), math.min(y1, viewBot) end

  -- The infinity sign: one small texture (tools/make_infinity.py; the baked fonts have no glyph for it), loaded the
  -- first time a frame needs it. Without it the stepper writes "Inf".
  local infTex = nil                -- nil: not tried yet; false: the load failed
  local function infinityTex()
    if infTex == nil then
      local ok, id, why = pcall(wum.draw.texture, "textures/ui/infinity.png", {mips = false})
      infTex = (ok and id) or false
      if not infTex then U.log("warn", "could not load textures/ui/infinity.png", ok and why or id) end
    end
    return infTex or nil
  end
  local INF_ASPECT = 96 / 40

  -- "-   value   +" as one string whose glyphs sit at the two ends of `width` pixels (spaces fill the gaps; measured
  -- with the cached text sizes, built once per value and size). `extra` pixels of spaces follow the value (room for the
  -- infinity sign). Returns the string and its part before the value.
  local padCache, nPad = {}, 0
  local function padded(value, width, size, extra)
    extra = extra or 0
    local k = math.floor(width) * 1e6 + math.floor(size * 2) * 1e3 + math.floor(extra)
    local byText = padCache[value]
    local hit = byText and byText[k]
    if hit then return hit[1], hit[2] end
    local wl, wv = SKIN.measure("-", size, "display"), SKIN.measure(value, size, "display")
    local wr, ws = SKIN.measure("+", size, "display"), math.max(SKIN.measure(" ", size, "display"), 1)
    local gap = math.max(1, math.floor((width - wl - wv - wr - extra) / ws / 2))
    local sp = string.rep(" ", gap)
    local tail = extra > 0 and string.rep(" ", math.ceil(extra / ws)) or ""
    hit = {"-" .. sp .. value .. tail .. sp .. "+", "-" .. sp}
    if nPad >= 400 then padCache, nPad = {}, 0 end
    byText = padCache[value]
    if not byText then
      byText = {}
      padCache[value] = byText
    end
    byText[k] = hit
    nPad = nPad + 1
    return hit[1], hit[2]
  end

  local O_STEP = {kind = "display", align = "center"}

  -- [-] value [+] in a rect: one line of text. A click (a {x, y} from the region it lies in, or nil) on the left or
  -- right third steps: returns -1, +1 or nil. A hovered end lights up. `inf` draws the infinity sign after `text`.
  local function stepper(x0, y0, x1, y1, text, enabled, canDown, canUp, inf, size, rgb, click)
    local h = y1 - y0
    canDown, canUp = enabled and canDown, enabled and canUp
    local third = (x1 - x0) / 3
    local result = nil
    if click and click.x and click.y and click.y >= y0 and click.y < y1 and click.x >= x0 and click.x < x1 then
      if click.x < x0 + third and canDown then result = -1
      elseif click.x >= x1 - third and canUp then result = 1 end
    end
    if enabled and W.active then
      local cy0, cy1 = clamp(y0, y1)
      if W.inside(x0, cy0, x1, cy1) then
        local mx = W.mx
        if mx < x0 + third and canDown then
          SKIN.rect(x0 + h * 0.15, y0 + h * 0.15, x0 + third, y1 - h * 0.2, C.btnHover, 0.8)
        elseif mx >= x1 - third and canUp then
          SKIN.rect(x1 - third, y0 + h * 0.15, x1 - h * 0.15, y1 - h * 0.2, C.btnHover, 0.8)
        end
      end
    end
    rgb = rgb or (enabled and C.cream or C.offText)
    local tex = inf and infinityTex() or nil
    local infW = tex and math.min(third * 0.9, h * 1.5) or 0
    local str, prefix = padded(tex and text or (inf and (text .. " Inf") or text), x1 - x0 - h * 0.5, size, infW)
    SKIN.text((x0 + x1) / 2, y0 + (h - size * 1.15) / 2, str, size, rgb, O_STEP)
    if tex then
      -- the sign fills the spaces after the word: from the string's left end, past "-", the gap and the word
      local left = (x0 + x1) / 2 - SKIN.measure(str, size, "display") / 2
      local at = left + SKIN.measure(prefix, size, "display") + SKIN.measure(text, size, "display")
      local iw = infW - 4 * SKIN.s
      local ih = iw / INF_ASPECT
      local ix = at + 3 * SKIN.s
      local iy = (y0 + y1) / 2 - ih / 2
      wum.draw.hudImage(ix, iy, ix + iw, iy + ih, tex, SKIN.col(rgb))
    end
    return result
  end

  local iconOpts = {normal = {state = "normal"}, off = {state = "off"}}
  local function iconIn(name, x0, y0, x1, y1, off)
    local f = wum.draw.weaponIcon
    if type(f) ~= "function" then return false end
    local o = iconOpts[off and "off" or "normal"]
    o.tint = SKIN.col(0xFFFFFF)
    local good, r = pcall(f, name, x0, y0, x1, y1, o)
    return good and r == true
  end

  ---------------------------------------------------------------- drawing: what is cached

  -- Per row (the rows are rebuilt now and then, so the table forgets old ones): the strings a cell draws or asks with,
  -- and where its steppers were drawn last.
  local rowInfo = setmetatable({}, {__mode = "k"})
  local function info(row)
    local i = rowInfo[row]
    if i then return i end
    local clones = type(row.clones) == "table" and row.clones or {}
    local chip = nil
    if row.takenBy then
      chip = "slot: " .. tostring(row.takenBy)
    elseif #clones > 0 then
      chip = "+ " .. tostring(clones[1].title or clones[1].name) .. (#clones > 1 and (" +" .. (#clones - 1)) or "")
        .. " (shares)"
    end
    local tip = row.help or ""
    if row.name and row.vanillaName and row.name ~= row.vanillaName then
      tip = row.vanillaName .. (tip ~= "" and (": " .. tip) or "")
    end
    local k = row.key
    i = {rid = "wpn.cell." .. k, pa = "weapons." .. k .. ".ammo", pd = "weapons." .. k .. ".delay",
      pc = "weapons." .. k .. ".crate", sid = "wpn." .. k .. ".c", name = row.name or k, chip = chip,
      taken = row.takenBy ~= nil, tip = tip, rect = {}}
    rowInfo[row] = i
    return i
  end

  -- The texts of a value, built once per value.
  local AMMO_LABEL, DELAY_LABEL, CRATE_LABEL, NUM_LABEL = {}, {}, {}, {}
  local function label(cache, v, make)
    if v == nil then return make(nil) end
    local s = cache[v]
    if not s then
      s = make(v)
      cache[v] = s
    end
    return s
  end
  local function ammoLabel(v) return "Ammo " .. WPN.ammoText(v) end
  local function crateLabel(v) return WPN.crateText(v) end
  local function numLabel(v) return tostring(v or "?") end

  -- Which rows match the search, the filter and the tag (and the search alone), and how many rows the bulk bar would
  -- touch: computed again only when the document, the rows, the search, the filter or the tag change.
  local ms = {set = {}, qset = {}, n = 0}
  local function matchState(doc, rows, q)
    if ms.doc == doc and ms.rows == rows and ms.q == q and ms.f == filter and ms.t == tag then return ms end
    ms.doc, ms.rows, ms.q, ms.f, ms.t = doc, rows, q, filter, tag
    local set, qset, n = {}, {}, 0
    for _, r in ipairs(rows.list) do
      local ok = WPN.rowMatches(r, doc, q)
      set[r] = ok
      qset[r] = WPN.queryMatches(r, q)
      if ok and r.cell ~= nil and not isMystery(r) and (r.kind ~= "utility" or filter == "utilities") then n = n + 1 end
    end
    ms.set, ms.qset, ms.n = set, qset, n
    return ms
  end

  -- The rows of the Crate surprises strip (mysteries and crate-only items), per row list.
  local stripFor, stripList = nil, {}
  local function stripItems(rows)
    if stripFor ~= rows then
      stripFor, stripList = rows, {}
      for _, r in ipairs(rows.list) do
        if isMystery(r) or r.cell == nil then stripList[#stripList + 1] = r end
      end
    end
    return stripList
  end

  -- The stepper rows of a cell: Ammo spans the cell; Delay takes all of the row below, or its left half while the
  -- crate weights show (Crate the right half). Returns lx, rx, ammo y0, y1, delay y0, y1, delay x1, crate x0.
  local function stepRects(x0, y0, x1, y1, s)
    local pad, rh = 6 * s, 25 * s
    local ay0 = y0 + 52 * s
    local dy0 = ay0 + rh + 4 * s
    local half = (x1 - x0 - 2 * pad - 4 * s) / 2
    local dx1 = showCrate and (x0 + pad + half) or (x1 - pad)
    return x0 + pad, x1 - pad, ay0, ay0 + rh, dy0, dy0 + rh, dx1, x0 + pad + half + 4 * s
  end

  local frameNo = 0

  -- Where a row's stepper was drawn in the last frame: x0, y0, x1, y1, or nil. field: "a" ammo, "d" delay, "c" crate.
  function WPN.stepperRect(key, field)
    local row = ST.weaponRows().byKey[key]
    local i = row and rowInfo[row]
    local r = i and i.rect
    if not r or r.frame ~= frameNo then return nil end
    if r.strip then
      if field ~= "c" then return nil end
      return r[1], r[2], r[3], r[4]
    end
    local lx, rx, ay0, ay1, dy0, dy1, dx1, cx0 = stepRects(r[1], r[2], r[3], r[4], r.s)
    if field == "a" then return lx, ay0, rx, ay1 end
    if field == "d" then return lx, dy0, dx1, dy1 end
    if field == "c" and r.crate then return cx0, dy0, rx, dy1 end
    return nil
  end

  ---------------------------------------------------------------- drawing: a cell

  local O_NAME = {kind = "display"}
  local O_CHIP = {}

  local function drawCell(row, x0, y0, x1, y1, ro, isNew, doc, dim)
    local s = SKIN.s
    local inf = info(row)
    local base = SKIN.alpha
    if dim then SKIN.alpha = base * 0.3 end
    local ammo, crate, delay = WPN.effective(doc, row)
    local b = row.base
    -- which of the three values differ from the mode's: each is written in a stronger gold, the cell wears a pip
    local aCh = b ~= nil and ammo ~= nil and ammo ~= b.ammo
    local dCh = b ~= nil and delay ~= nil and delay ~= b.delay
    local cCh = b ~= nil and crate ~= nil and crate ~= b.crate
    local changed = aCh or dCh or cCh
    local off = ammo == 0
    local cy0, cy1 = clamp(y0, y1)
    local shown = cy1 > cy0
    local click = nil
    if shown then
      W.region(inf.rid, x0, cy0, x1, cy1, "hand")
      click = W.clicked(inf.rid)
    end
    local rect = inf.rect
    rect[1], rect[2], rect[3], rect[4] = x0, y0, x1, y1
    rect.s, rect.frame, rect.crate, rect.strip = s, frameNo, showCrate, false
    local selected = sel == row.key
    local st = shown and W.state(inf.rid, x0, cy0, x1, cy1, true) or "normal"
    SKIN.nine(selected and "btn_press" or (st == "hover" and "btn_hover" or "panel_dark"), x0, y0, x1, y1)
    local pad, isz = 6 * s, 44 * s
    -- a value that just changed (a step, Undo, a preset, the host) flashes the cell
    FX.wash(x0 + pad, y0 + pad, x1 - pad, y1 - pad,
      FX.flash(inf.rid, ((ammo or 0) + 1) * 100000 + (delay or 0) * 1000 + (crate or 0)))
    local ix0, iy0 = x0 + pad, y0 + pad
    iconIn(row.key, ix0, iy0, ix0 + isz, iy0 + isz, off)
    local tx = ix0 + isz + 6 * s
    local tw = x1 - tx - pad
    if changed then
      -- the pip of a cell that differs from the mode's, in its top right corner
      SKIN.rect(x1 - pad - 11 * s, y0 + pad + 2 * s, x1 - pad - 2 * s, y0 + pad + 11 * s, C.seek)
      tw = tw - 14 * s
    end
    O_NAME.maxWidth = tw
    SKIN.text(tx, y0 + pad - 2 * s, inf.name, 16 * s, off and C.offText or C.title, O_NAME)
    if inf.chip then
      O_CHIP.maxWidth = x1 - tx - pad
      SKIN.text(tx, y0 + pad + 20 * s, inf.chip, 12 * s, inf.taken and C.offText or C.seek, O_CHIP)
    end
    -- the steppers, in one well
    local lx, rx, ay0, ay1, dy0, dy1, dx1, cx0 = stepRects(x0, y0, x1, y1, s)
    SKIN.nine(ro and "btn_off" or "btn", lx, ay0, rx, dy1 + 4 * s)
    local en = not ro
    local size = 15 * s
    local newA, newD, newC = ro and isNew(inf.pa), ro and isNew(inf.pd), ro and showCrate and isNew(inf.pc)
    local rgb = newA and C.title or (off and C.offText or (aCh and C.seek or nil))
    local da = stepper(lx, ay0, rx, ay1, ammo == -1 and "Ammo" or label(AMMO_LABEL, ammo, ammoLabel), en,
      ammo ~= 0, ammo ~= -1, ammo == -1, size, rgb, click)
    rgb = newD and C.title or (dCh and C.seek or ((delay or 0) > 0 and C.gold or nil))
    -- Delay shares its row with Crate while the crate weights show: the half rows keep the smaller text
    local half = showCrate and 13 * s or size
    local dd = stepper(lx, dy0, dx1, dy1, label(DELAY_LABEL, delay, ST.delayText), en, (delay or 0) > 0,
      (delay or 0) < DELAY_MAX, false, half, rgb, click)
    local dc = nil
    if showCrate then
      rgb = newC and C.title or (cCh and C.seek or nil)
      dc = stepper(cx0, dy0, rx, dy1, label(CRATE_LABEL, crate, crateLabel), en, (crate or 0) > 0,
        (crate or 0) < CRATE_MAX, false, half, rgb, click)
    end
    if selected then
      FX.ring(x0, y0, x1, y1, C.title)
    elseif newA or newD or newC then
      -- what the host changed since the player last looked breathes
      FX.ring(x0, y0, x1, y1, C.title, 0.35 + 0.65 * FX.pulse())
    end
    SKIN.alpha = base
    if shown and st == "hover" and inf.tip ~= "" then
      -- under the cell when it fits in the grid, else above it (never over the hovered cell's own steppers; the
      -- gap above leaves room for the tooltip's baked shadow)
      local th = #SKIN.wrap(inf.tip, 15 * s, "body", 300 * s, 4) * 20 * s + 20 * s
      SHELL.setTip(inf.tip, x0, (y1 + 6 * s + th <= viewBot) and (y1 + 6 * s) or (y0 - 16 * s - th))
    end
    if click then
      if da then
        sel = row.key
        WPN.step(row, "ammo", da)
      elseif dd then
        sel = row.key
        WPN.step(row, "delay", dd)
      elseif dc then
        sel = row.key
        WPN.step(row, "crate", dc)
      else
        WPN.select(row.key)
      end
    end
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
    O_NAME.maxWidth = x1 - tx - pad
    SKIN.text(tx, y0 + pad - 2 * s, tostring(c.title or c.name), 16 * s, C.title, O_NAME)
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

  local O_STRIP = {}

  local function drawStrip(items, x0, y0, x1, ro, isNew, doc, m, s)
    SKIN.text(x0, y0, "CRATE SURPRISES", 17 * s, C.title, {kind = "display"})
    SKIN.text(x0 + 200 * s, y0 + 3 * s, "How often each kind of crate content comes up (weight 0 to 100).", 13 * s,
      C.offText, {maxWidth = x1 - x0 - 210 * s})
    local ncol = 4
    local cw = (x1 - x0 - (ncol - 1) * 10 * s) / ncol
    local rh = 32 * s
    local top = y0 + 30 * s
    for i, r in ipairs(items) do
      local col, rw = (i - 1) % ncol, (i - 1) // ncol
      local ix0 = x0 + col * (cw + 10 * s)
      local iy0 = top + rw * (rh + 6 * s)
      if iy0 + rh > viewTop and iy0 < viewBot then
        local inf = info(r)
        local base = SKIN.alpha
        if not m.set[r] then SKIN.alpha = base * 0.3 end
        SKIN.nine("panel_dark", ix0, iy0, ix0 + cw, iy0 + rh)
        O_STRIP.vcenter, O_STRIP.maxWidth = rh, cw * 0.5
        SKIN.text(ix0 + 8 * s, iy0, inf.name, 14 * s, C.cream, O_STRIP)
        local crate = WPN.value(doc, r, "crate")
        local sx0, sy0, sx1, sy1 = ix0 + cw * 0.52, iy0 + 3 * s, ix0 + cw - 6 * s, iy0 + rh - 3 * s
        local rect = inf.rect
        rect[1], rect[2], rect[3], rect[4] = sx0, sy0, sx1, sy1
        rect.s, rect.frame, rect.strip = s, frameNo, true
        local cy0, cy1 = clamp(sy0, sy1)
        local click = nil
        if cy1 > cy0 + (sy1 - sy0) * 0.5 then
          W.region(inf.sid, sx0, cy0, sx1, cy1)
          click = W.clicked(inf.sid)
        end
        local b = r.base
        local rgb = (ro and isNew(inf.pc)) and C.title or ((b and crate ~= nil and crate ~= b.crate) and C.gold or nil)
        local d = stepper(sx0, sy0, sx1, sy1, label(NUM_LABEL, crate, numLabel), not ro, (crate or 0) > 0,
          (crate or 0) < CRATE_MAX, false, 14 * s, rgb, click)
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

  -- The filter and tag chips: {id, label, value, isTag}, then their layout (text chips in one well per line, flowing
  -- over as many lines as they need), laid out again only when the width or the scale changes.
  local CHIPS = {}
  for _, f in ipairs(WPN.FILTERS) do CHIPS[#CHIPS + 1] = {"wpn.f." .. f[1], f[2], f[1], false} end
  for _, t in ipairs(WPN.TAGS) do CHIPS[#CHIPS + 1] = {"wpn.t." .. t, t:sub(1, 1):upper() .. t:sub(2), t, true} end
  local chipLayout = {}

  local function layoutChips(x0, x1, s)
    local L = chipLayout
    if L.x0 == x0 and L.x1 == x1 and L.s == s then return L end
    L.x0, L.x1, L.s = x0, x1, s
    local pad, chH = PAD * s, 30 * s
    local x, y = x0 + pad, 8 * s       -- y relative to the body's top
    local limit = x1 - pad
    local lines, line = {}, nil
    for i, it in ipairs(CHIPS) do
      local w = SKIN.measure(it[2], 15 * s, "display") + 22 * s
      if i == #WPN.FILTERS + 1 then x = x + 10 * s end
      if not line or x + w > limit then
        if line then y = y + chH + 6 * s end
        x = x0 + pad
        line = {x = x, y = y, items = {}}
        lines[#lines + 1] = line
      end
      line.items[#line.items + 1] = {it = it, x = x, w = w}
      line.x1 = x + w
      x = x + w + 2 * s
    end
    L.lines, L.bottom = lines, y + chH
    return L
  end

  local O_CHIPTEXT = {kind = "display", align = "center"}

  local function drawChips(x0, y0, x1, s)
    local chH = 30 * s
    local L = layoutChips(x0, x1, s)
    for _, ln in ipairs(L.lines) do
      local ly = y0 + ln.y
      SKIN.nine("well", ln.x, ly, ln.x1, ly + chH)
      for _, c in ipairs(ln.items) do
        local it = c.it
        local cx0, cx1 = c.x, c.x + c.w
        local on = (it[4] and tag == it[3]) or (not it[4] and filter == it[3])
        W.region(it[1], cx0, ly, cx1, ly + chH)
        local st = W.state(it[1], cx0, ly, cx1, ly + chH, true)
        if on then SKIN.nine("btn_press", cx0, ly, cx1, ly + chH) end
        SKIN.text((cx0 + cx1) / 2, ly + (chH - 15 * s * 1.15) / 2, it[2], 15 * s,
          (on or st == "hover") and C.title or C.cream, O_CHIPTEXT)
        if W.clicked(it[1]) then
          if it[4] then WPN.setTag(it[3]) else filter = it[3] end
        end
      end
    end
    return y0 + L.bottom
  end

  local function noNew() return false end

  local function drawBody(x0, y0, x1, y1, ctx)
    local s = SKIN.s
    local doc = ST.view()
    local rows = ST.weaponRows()
    if not doc or #rows.list == 0 then
      if not doc then
        FX.empty(x0, y0, x1, y1, "people", "The host has not published any rules yet.",
          "The standard weapons of the game style apply until the host turns its own rules on.")
      else
        FX.empty(x0, y0, x1, y1, nil, "The weapon list is not available yet.", "")
      end
      return
    end
    frameNo = frameNo + 1
    if not sel or not rows.byKey[sel] then
      local f = firstRow()
      sel = f and f.key or nil
    end
    local q = ctx.query or ""
    local ro = ctx.readonly
    local isNew = ro and ctx.isNew or noNew
    local m = matchState(doc, rows, q)
    local pad = PAD * s
    local chH = 30 * s
    -- the filter chips, then the bulk bar
    local y = drawChips(x0, y0, x1, s) + 8 * s
    local x = x0 + pad
    local function bulkBtn(id, label, enabled, w)
      local hit = W.button(id, x, y, x + w, y + chH, label, {size = 15 * s, enabled = enabled})
      x = x + w + 6 * s
      return hit
    end
    local can = not ro and m.n > 0
    if bulkBtn("wpn.b.inf", "All Inf", can, 96 * s) then WPN.bulk("inf", nil, q) end
    if bulkBtn("wpn.b.off", "All off", can, 96 * s) then WPN.bulk("off", nil, q) end
    if bulkBtn("wpn.b.delay", "Delay all +1", can, 140 * s) then WPN.bulk("delay+1", nil, q) end
    if bulkBtn("wpn.b.reset", "Reset weapons", not ro, 150 * s) then WPN.bulk("reset", nil, q) end
    local cx0 = x
    if bulkBtn("wpn.b.copy", "Copy from mode...", not ro, 190 * s) then
      local items = {}
      local cur = ST.modeId()
      for _, md in ipairs(ST.modes()) do
        if md.id ~= cur then items[#items + 1] = {label = md.title or md.id, value = md.id} end
      end
      W.togglePopover("wpn.copy", cx0, y, cx0 + 190 * s, y + chH, items, function(id) WPN.bulk("copy", id, q) end,
        "Copy weapons from")
    end
    W.isOpen("wpn.copy")
    if filter ~= "all" or tag or q ~= "" then
      SKIN.text(x + 6 * s, y, m.n .. " shown", 14 * s, C.offText, {vcenter = chH})
    end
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
    local items = stripItems(rows)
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
          local cx = x0 + pad + c * (cw + gap)
          local row = rows.byCell[cell]
          if row then
            n = n + 1
            drawCell(row, cx, cy0, cx + cw, cy0 + chh, ro, isNew, doc, not m.set[row])
          elseif rows.clones[cell] then
            n = n + 1
            local cl = rows.clones[cell]
            drawGhost(cl, cx, cy0, cx + cw, cy0 + chh, not (cl[1].base and m.qset[cl[1].base]))
          else
            local base = SKIN.alpha
            SKIN.alpha = base * 0.25
            SKIN.nine("panel_dark", cx, cy0, cx + cw, cy0 + chh)
            SKIN.alpha = base
          end
        end
      end
    end
    seenCells = n
    if stripH > 0 then
      local sy = gy + gridH + 6 * s
      if sy + stripH > viewTop and sy < viewBot then drawStrip(items, x0 + pad, sy, x1 - pad, ro, isNew, doc, m, s) end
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
