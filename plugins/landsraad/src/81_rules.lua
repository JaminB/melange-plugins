-- rules: the Rules view. The match's own settings first (83_mode draws those rows), then the catalog's scheme fields in collapsible groups, two columns, scrolled with the wheel. A
-- row is a label with a control: a stepper with its unit ("30 s", "4:00", "150 hp"), a segmented choice for an
-- enum, a toggle for a bool; Objects is two toggles (mines, oil drums). A value that differs from the mode's wears a
-- gold edge and a light gold wash and says what it was ("was 100 hp"); a "reset" link puts it back, and its group's
-- header counts it. A value flashes when it changes, whoever changed it. The chosen one of a choice is raised and
-- bright. A field the mode pins shows a lock and cannot change; a field read before
-- the match starts is greyed with "can't be changed yet". The mode's featured fields come first under the mode's own
-- labels. Hovering a row shows the field's help. A value the core refuses shows its message under the row in red.
-- The pure part (rows, values, steps, clamping, writing) lives on ST so it is tested without a draw.
do
  local C = SKIN.C
  local FX = SHELL.fx
  local GROUPS = {"time", "worms", "suddendeath", "crates", "objects", "match", "special"}
  local GROUP_TITLE = {time = "Time", worms = "Worms", suddendeath = "Sudden death", crates = "Crates",
    objects = "Mines, barrels and wind", match = "Match", special = "Special", featured = "Most used"}
  local NOT_YET = "can't be changed yet"
  local OBJECT_BITS = {{bit = 1, label = "Mines"}, {bit = 2, label = "Oil drums"}}
  local HOLD_MS, REPEAT_MS = 450, 90

  ---------------------------------------------------------------- values

  local function optionOf(f, v)
    for _, o in ipairs(type(f.options) == "table" and f.options or {}) do
      if type(o) == "table" and (o.value == v or (o.key ~= nil and o.key == v)) then return o end
    end
    return nil
  end

  local function isBool(f) return f.type == "bool" end
  local function isEnum(f) return f.type == "enum" or f.type == "strenum" end

  -- The text of a value of catalog field f: an option's label, On / Off, or a number with its unit.
  function ST.formatField(f, v)
    if v == nil then return "-" end
    if type(v) == "boolean" then return v and "On" or "Off" end
    local o = isEnum(f) and optionOf(f, v)
    if o and o.label and o.label ~= "" then return tostring(o.label) end
    if type(v) ~= "number" then return tostring(v) end
    if isBool(f) then return v ~= 0 and "On" or "Off" end
    local unit = f.unit
    if unit == "ms" then return ST.seconds(v) end
    if unit == "hp" then return string.format("%d hp", v) end
    if unit == "s" then return v < 0 and "Random" or string.format("%d s", v) end
    if unit == "%" then return string.format("%g%%", v) end
    if unit == "permille" then return string.format("%g%%", v / 10) end
    return tostring(v)
  end

  -- v kept in the field's range and on its step grid (counted from the minimum); a non-number becomes the minimum.
  function ST.clampField(f, v)
    v = U.num(v) or f.min or 0
    local lo, hi = f.min or v, f.max or v
    local step = f.step or 1
    if step > 1 then v = lo + math.floor((v - lo) / step + 0.5) * step end
    return math.floor(U.clamp(v, lo, hi) + 0.5)
  end

  -- How far one click of a stepper moves a value at v: bigger on wide ranges (a round time of 4:00 is not 240
  -- clicks of a second away), never below the field's own step.
  local function sizeAt(f, v)
    local base = f.step or 1
    local span = (f.max or 0) - (f.min or 0)
    local size = base
    if f.unit == "ms" then
      if span > 60000 then size = v < 60000 and 5000 or (v < 600000 and 15000 or 60000) end
    elseif f.unit == "hp" or span >= 200 then
      size = 10
    elseif span >= 50 then
      size = 5
    end
    return math.max(size, base)
  end

  -- The next value from v: dir +1 or -1, one coarse step (or one field step when `fine`), kept on the grid. A value
  -- between two steps lands on the next one in that direction.
  function ST.stepValue(f, v, dir, fine)
    v = U.num(v) or f.min or 0
    local size = fine and (f.step or 1) or sizeAt(f, dir > 0 and v or v - 1)
    local nv
    if dir > 0 then nv = (math.floor(v / size) + 1) * size else nv = (math.ceil(v / size) - 1) * size end
    return ST.clampField(f, nv)
  end

  local resolvedBy = setmetatable({}, {__mode = "k"})
  local problemsBy = setmetatable({}, {__mode = "k"})
  local indexBy = setmetatable({}, {__mode = "k"})

  local function resolvedScheme(d)
    local hit = resolvedBy[d]
    if hit == nil then
      local ok, r = ST.call("resolve", d)
      hit = (ok and type(r) == "table" and type(r.scheme) == "table") and r.scheme or false
      resolvedBy[d] = hit
    end
    return hit or nil
  end

  -- path -> message of what the core refuses in the document (validate has no side effects).
  function ST.problemsOf(d)
    if type(d) ~= "table" then return {} end
    local hit = problemsBy[d]
    if hit then return hit end
    hit = {}
    local ok, good, errors = ST.call("validate", d)
    if ok and good ~= true and type(errors) == "table" then
      for _, p in ipairs(errors) do
        if type(p) == "table" and p.path and not hit[p.path] then hit[p.path] = tostring(p.message or p.code or "invalid") end
      end
    end
    problemsBy[d] = hit
    return hit
  end

  local function changeIndex(d)
    local hit = indexBy[d]
    if hit then return hit end
    hit = {}
    for _, c in ipairs((ST.changes(d))) do
      if c.path then hit[c.path] = c end
    end
    indexBy[d] = hit
    return hit
  end

  -- The pinned value of a field in the shown document's mode, or nil.
  function ST.lockOf(name)
    local m = ST.viewMode()
    local lock = m and type(m.lock) == "table" and m.lock or nil
    return lock and lock[name] or nil
  end

  -- {value, base, modified, locked, problem} of a scheme field in the shown document. base is the mode's own value.
  function ST.fieldState(name)
    local d = ST.view()
    local st = {}
    if type(d) ~= "table" then return st end
    local locked = ST.lockOf(name)
    local ov = type(d.scheme) == "table" and d.scheme[name] or nil
    local rs = resolvedScheme(d)
    local v = ov
    if v == nil and rs then v = rs[name] end
    local c = changeIndex(d)["scheme." .. name]
    st.base = c and c.from or v
    if locked ~= nil then v, st.locked = locked, true end
    st.value = v
    st.modified = c ~= nil and not st.locked
    st.problem = ST.problemsOf(d)["scheme." .. name]
    return st
  end

  -- Writes a value of a scheme field into the draft (nil resets it to the mode's). A value equal to the mode's is no
  -- override. One undo step per field while the player keeps working on it.
  function ST.setField(name, value)
    local f = ST.field(name)
    if not f or ST.readonly() then return false, "readonly" end
    if ST.lockOf(name) ~= nil then return false, "locked" end
    local st = ST.fieldState(name)
    local nd = U.copy(ST.doc())
    nd.scheme = type(nd.scheme) == "table" and nd.scheme or {}
    if value ~= nil and not isEnum(f) and not isBool(f) then value = ST.clampField(f, value) end
    if value == nil or value == st.base then nd.scheme[name] = nil else nd.scheme[name] = value end
    if next(nd.scheme) == nil then nd.scheme = nil end
    return ST.commit(nd, ST.labelText({kind = "scheme", key = name}), "scheme." .. name)
  end

  -- A field's value as the integer a bit toggle reads (true / false of a bool field count as 1 / 0).
  local function asInt(v)
    if v == true then return 1 end
    if v == false or v == nil then return 0 end
    return U.num(v) or 0
  end

  function ST.setBit(name, bit, on)
    local st = ST.fieldState(name)
    local cur = asInt(st.value)
    local nv = on and (cur | bit) or (cur & ~bit)
    if nv == cur then return true end
    return ST.setField(name, nv)
  end

  -- Puts the bit back to the mode's own.
  function ST.resetBit(name, bit)
    local st = ST.fieldState(name)
    return ST.setBit(name, bit, (asInt(st.base) & bit) ~= 0)
  end

  ---------------------------------------------------------------- rows

  local function titleOf(g)
    return GROUP_TITLE[g] or (g:sub(1, 1):upper() .. g:sub(2))
  end

  -- one row {name, f, label, kind = "stepper" | "choice" | "toggle" | "bit", bit, featured}
  local function rowsOfField(f, label, featured)
    if f.name == "Objects" and f.type == "enum" and f.max == 3 then
      local out = {}
      for _, b in ipairs(OBJECT_BITS) do
        out[#out + 1] = {name = f.name, f = f, label = b.label, kind = "bit", bit = b.bit, featured = featured}
      end
      return out
    end
    local kind = isBool(f) and "toggle" or (isEnum(f) and "choice" or "stepper")
    return {{name = f.name, f = f, label = label or f.label or f.name, kind = kind, featured = featured}}
  end

  -- True when the row matches the search words: label, field name, group, option labels.
  local function rowMatches(q, row, group)
    if q == "" then return true end
    local parts = {row.label, row.name, row.f.label, titleOf(group)}
    for _, o in ipairs(type(row.f.options) == "table" and row.f.options or {}) do parts[#parts + 1] = o.label end
    return SHELL.matches(q, table.unpack(parts))
  end

  -- The groups of the tab: {{id, title, rows}}, the mode's featured fields first (under the mode's labels), then the
  -- catalog's groups in their order. Fields the catalog calls not editable (and a field with no range, "Special")
  -- are left out. q filters the rows; a group with no row left is dropped.
  function ST.ruleGroups(q)
    q = q or ""
    local reg = ST.registry()
    local mode = ST.viewMode()
    local byGroup, order = {}, {}
    local featured, taken = {}, {}
    for _, fe in ipairs(mode and type(mode.featured) == "table" and mode.featured or {}) do
      local f = ST.field(fe.field)
      if f and f.editable ~= false and not taken[f.name] then
        taken[f.name] = true
        for _, r in ipairs(rowsOfField(f, fe.label, true)) do
          if rowMatches(q, r, "featured") then featured[#featured + 1] = r end
        end
      end
    end
    for _, f in ipairs(reg and reg.fields or {}) do
      if f.editable ~= false and not taken[f.name] and not (f.type == "int" and (f.max or 0) <= (f.min or 0)) then
        local g = f.group ~= nil and f.group ~= "" and f.group or "match"
        if not byGroup[g] then byGroup[g], order[#order + 1] = {}, g end
        for _, r in ipairs(rowsOfField(f)) do
          if rowMatches(q, r, g) then byGroup[g][#byGroup[g] + 1] = r end
        end
      end
    end
    local out = {}
    if #featured > 0 then
      out[#out + 1] = {id = "featured", title = "Most used", rows = featured}
    end
    local seen = {}
    local function add(g)
      if byGroup[g] and not seen[g] and #byGroup[g] > 0 then
        seen[g] = true
        out[#out + 1] = {id = g, title = titleOf(g), rows = byGroup[g]}
      end
    end
    for _, g in ipairs(GROUPS) do add(g) end
    for _, g in ipairs(order) do add(g) end
    return out
  end

  function ST.ruleRowCount(q)
    local n = 0
    for _, g in ipairs(ST.ruleGroups(q)) do n = n + #g.rows end
    return n
  end

  ---------------------------------------------------------------- drawing

  local allGroups
  local collapsed = {}             -- group id -> true
  local scroll = 0
  local hold = {}                  -- region id -> {since, last, repeated}
  local ROW_H, HEAD_H, ERR_H, GAP = 46, 38, 20, 16
  local OWN_H = 58                 -- a setting of the match itself has its help under its name

  local function now() return U.now() end

  local function lockGlyph(x, y, size, rgb)
    local u = size / 16
    local col = SKIN.col(rgb)
    wum.draw.hudRect(x + 2 * u, y + 7 * u, x + 14 * u, y + 15 * u, col, true)
    wum.draw.hudRect(x + 4.5 * u, y + 1.5 * u, x + 11.5 * u, y + 9 * u, col, false, math.max(1.5, 1.6 * u))
  end

  -- A "-" or "+" button that also repeats while held. dir = -1 or +1. Returns true when a step is due.
  local function stepButton(id, x0, y0, x1, y1, label, enabled)
    local clicked = W.button(id, x0, y0, x1, y1, label, {size = 24 * SKIN.s, enabled = enabled, kind = "display"})
    local h = hold[id]
    if enabled and W.held(id) then
      local t = now()
      if not h then
        h = {since = t, last = t}
        hold[id] = h
      elseif t - h.since >= HOLD_MS and t - h.last >= REPEAT_MS then
        h.last, h.repeated = t, true
        return true, true
      end
    else
      if h and not clicked then hold[id] = nil end
    end
    if clicked then
      local rep = h and h.repeated
      hold[id] = nil
      if rep then return false end
      return true
    end
    return false
  end

  local function wheelOf(...)
    local n = 0
    for i = 1, select("#", ...) do n = n + W.wheel((select(i, ...))) end
    return n
  end

  local function drawStepper(row, st, x1, y0, h, enabled, rowId)
    local s = SKIN.s
    local f = row.f
    local bw, vw = 40 * s, 132 * s
    local bx0 = x1 - (bw * 2 + vw)
    local by0, by1 = y0 + (h - 36 * s) / 2, y0 + (h + 36 * s) / 2
    local v = U.num(st.value)
    local mid0, mid1 = bx0 + bw, bx0 + bw + vw
    SKIN.nine("panel_dark", mid0, by0, mid1, by1)
    SKIN.text((mid0 + mid1) / 2, by0, ST.formatField(f, v), 20 * s, enabled and (st.modified and C.title or C.cream) or C.offText,
      {align = "center", vcenter = by1 - by0, maxWidth = vw - 8 * s})
    local down = stepButton(rowId .. ".dn", bx0, by0, bx0 + bw, by1, "-", enabled and v ~= nil and v > f.min)
    local up = stepButton(rowId .. ".up", mid1, by0, mid1 + bw, by1, "+", enabled and v ~= nil and v < f.max)
    local wheel = wheelOf(rowId .. ".dn", rowId .. ".up")
    if down or up then
      ST.setField(row.name, ST.stepValue(f, v, down and -1 or 1))
    end
    return wheel
  end

  local function choiceWidth(n, s) return math.min(104 * s * n, 330 * s) end

  local function drawChoice(row, st, x1, y0, h, enabled, rowId)
    local s = SKIN.s
    local f = row.f
    local opts = type(f.options) == "table" and f.options or {}
    local n = math.max(#opts, 1)
    local by0, by1 = y0 + (h - 36 * s) / 2, y0 + (h + 36 * s) / 2
    local items, cur = {}, nil
    for i, o in ipairs(opts) do
      items[i] = {o.label or tostring(o.value), i}
      if o.value == st.value or (o.key ~= nil and o.key == st.value) then cur = i end
    end
    local pick = SHELL.kit.seg(rowId .. ".o", x1 - choiceWidth(n, s), by0, x1, by1, items, cur, {size = 15 * s, enabled = enabled})
    if pick then
      local o = opts[pick]
      ST.setField(row.name, f.type == "strenum" and (o.key or o.value) or o.value)
    end
    return W.wheelPrefix(rowId .. ".o")
  end

  local ON_OFF = {{"Off", false}, {"On", true}}
  local function drawToggle(row, on, x1, y0, h, enabled, rowId, set)
    local s = SKIN.s
    local by0, by1 = y0 + (h - 36 * s) / 2, y0 + (h + 36 * s) / 2
    local pick = SHELL.kit.seg(rowId .. ".t", x1 - 128 * s, by0, x1, by1, ON_OFF, on, {size = 16 * s, enabled = enabled})
    if pick ~= nil then set(pick) end
    return W.wheelPrefix(rowId .. ".t")
  end

  local function tipText(row, st)
    local f = row.f
    local parts = {}
    if row.kind == "bit" then
      parts[1] = row.label == "Mines" and "Land mines are placed when the level is built." or "Oil drums are placed when the level is built."
    elseif f.help and f.help ~= "" then
      parts[1] = f.help
    end
    if st.locked then parts[#parts + 1] = "Fixed by " .. ST.matchName(ST.view()) .. " at " .. ST.formatField(f, st.value) .. "." end
    if f.earlyRead then parts[#parts + 1] = "This can't be changed yet: the game reads it before the match starts."
    elseif st.modified then parts[#parts + 1] = ST.matchName(ST.view()) .. " has " .. ST.formatField(f, st.base) .. "." end
    return row.label .. ": " .. table.concat(parts, " ")
  end

  -- One row at x0..x1, y0. Returns its height and the wheel notches seen over its controls.
  local function drawRow(row, x0, x1, y0, by0, by1, ro, ctx)
    local s = SKIN.s
    local h = ROW_H * s
    local f = row.f
    local st = ST.fieldState(row.name)
    local rowId = "rules." .. row.name .. (row.bit and ("." .. row.bit) or "")
    local errText = st.problem
    local rh = h + (errText and ERR_H * s or 0)
    local early = f.earlyRead == true
    local enabled = not ro and not st.locked and not early
    local ry0, ry1 = math.max(y0, by0), math.min(y0 + h, by1)
    -- the row's own region first: controls claimed after it sit on top of it
    if ry1 > ry0 then W.region(rowId .. ".row", x0, ry0, x1, ry1, "arrow") end
    local hover = ry1 > ry0 and W.inside(x0, ry0, x1, ry1)
    if hover then SKIN.rect(x0, y0, x1, y0 + h - 2 * s, C.light, 0.18)
    elseif row.i and row.i % 2 == 0 then SKIN.rect(x0, y0, x1, y0 + h - 2 * s, C.black, 0.1) end
    -- the marks of a value that differs from the mode's: a gold edge and a light wash; what is new from the host
    -- breathes; a value that just changed flashes
    local modified = st.modified
    local shown = st.value
    if row.kind == "bit" then
      shown = asInt(st.value) & row.bit
      if modified then modified = shown ~= (asInt(st.base) & row.bit) end
    end
    local isNew = ctx.isNew("scheme." .. row.name)
    if isNew then
      SKIN.rect(x0, y0, x1, y0 + h - 2 * s, C.title, 0.1 + 0.14 * FX.pulse())
    elseif modified then
      SKIN.rect(x0, y0, x1, y0 + h - 2 * s, C.seek, 0.07)
    end
    FX.wash(x0, y0, x1, y0 + h - 2 * s, FX.flash(rowId, shown))
    if modified or isNew then
      SKIN.rect(x0, y0, x0 + 5 * s, y0 + h - 2 * s, isNew and C.title or C.seek)
    end
    local lx = x0 + 26 * s
    local dim = early or ro
    SKIN.text(lx, y0, row.label, 19 * s, dim and C.offText or (modified and C.title or C.cream),
      {vcenter = h, maxWidth = (x1 - x0) * 0.4})
    local cx1 = x1 - 66 * s
    -- what the mode's own value is, between the label and the control when there is room
    if modified and not early and not st.locked then
      local cw = 128 * s
      if row.kind == "stepper" then
        cw = 212 * s
      elseif row.kind == "choice" then
        local n = math.max(#(type(f.options) == "table" and f.options or {}), 1)
        cw = choiceWidth(n, s)
      end
      local lw = math.min(SKIN.measure(row.label, 19 * s, "body"), (x1 - x0) * 0.4)
      local wx = cx1 - cw - 12 * s
      local room = wx - (lx + lw + 14 * s)
      if room >= 60 * s then
        local base = st.base
        if row.kind == "bit" then base = (asInt(st.base) & row.bit) ~= 0 end
        if row.wasFor ~= base or not row.wasText then
          row.wasFor, row.wasText = base, "was " .. ST.formatField(f, base)
        end
        SKIN.text(wx, y0, row.wasText, 15 * s, C.offText, {align = "right", vcenter = h, maxWidth = room})
      end
    end
    local wheel = 0
    if early then
      SKIN.text(cx1, y0, NOT_YET, 17 * s, C.offText, {align = "right", vcenter = h, maxWidth = (x1 - x0) * 0.46})
    elseif st.locked then
      SKIN.text(cx1 - 26 * s, y0, ST.formatField(f, st.value) .. ", fixed by " .. ST.matchName(ST.view()), 17 * s, C.offText,
        {align = "right", vcenter = h, maxWidth = (x1 - x0) * 0.5})
      lockGlyph(cx1 - 20 * s, y0 + (h - 18 * s) / 2, 18 * s, C.gold)
    elseif row.kind == "stepper" then
      wheel = drawStepper(row, st, cx1, y0, h, enabled, rowId)
    elseif row.kind == "choice" then
      wheel = drawChoice(row, st, cx1, y0, h, enabled, rowId)
    elseif row.kind == "toggle" then
      local on = st.value == true or (type(st.value) == "number" and st.value ~= 0)
      wheel = drawToggle(row, on, cx1, y0, h, enabled, rowId, function(nv) ST.setField(row.name, nv and true or false) end)
    elseif row.kind == "bit" then
      local on = (asInt(st.value) & row.bit) ~= 0
      wheel = drawToggle(row, on, cx1, y0, h, enabled, rowId, function(nv) ST.setBit(row.name, row.bit, nv) end)
    end
    if modified and enabled then
      local lw = SKIN.measure("reset", 15 * s, "body")
      if W.link(rowId .. ".reset", x1 - 10 * s - lw, y0 + (h - 20 * s) / 2, "reset", 15 * s) then
        if row.kind == "bit" then ST.resetBit(row.name, row.bit) else ST.setField(row.name, nil) end
      end
    end
    if errText then
      SKIN.text(lx, y0 + h - 4 * s, errText, 15 * s, C.error, {maxWidth = x1 - lx - 10 * s})
    end
    wheel = wheel + W.wheel(rowId .. ".row") + (W.wheel(rowId .. ".reset"))
    if hover and not W.popoverOpen() and W.my and W.my >= by0 and W.my < by1 then
      local text = tipText(row, st)
      if #text > #row.label + 2 then SHELL.setTip(text, x0 + 26 * s, math.min(y0 + h, by1 - 24 * s)) end
    end
    return rh, wheel
  end

  -- How many rows of a group differ from the mode's values, per document (asked for every header every frame).
  local changedBy = setmetatable({}, {__mode = "k"})
  local CHANGED = {}

  local function changedIn(g, d)
    local t = changedBy[d]
    if not t then
      t = {}
      changedBy[d] = t
    end
    local n = t[g.id]
    if n == nil then
      n = 0
      for _, r in ipairs(g.own and {} or g.rows) do
        local st = ST.fieldState(r.name)
        local m = st.modified
        if m and r.kind == "bit" then m = (asInt(st.value) & r.bit) ~= (asInt(st.base) & r.bit) end
        if m then n = n + 1 end
      end
      for _, r in ipairs(g.own and g.rows or {}) do if ST.MODE.differs(d, r) then n = n + 1 end end
      t[g.id] = n
    end
    return n
  end

  local function drawGroup(g, x0, x1, y0, by0, by1, ro, ctx, forceOpen)
    local s = SKIN.s
    local open = forceOpen or not collapsed[g.id]
    local hh = HEAD_H * s
    local hy0, hy1 = math.max(y0, by0), math.min(y0 + hh, by1)
    local wheel = 0
    local id = "rules.group." .. g.id
    if hy1 > hy0 then W.region(id, x0, hy0, x1, hy1) end
    local st = W.state(id, x0, y0, x1, y0 + hh, true)
    SKIN.rect(x0, y0, x1, y0 + hh - 2 * s, st == "hover" and C.btnHover or C.btn, 0.9)
    -- a chevron while open, a plus while folded
    local isz = 22 * s
    SKIN.icon(open and "down" or "add", x0 + 8 * s, y0 + (hh - 2 * s - isz) / 2, isz, st == "hover" and "hover" or "normal")
    SKIN.text(x0 + 36 * s, y0, g.title, 20 * s, C.title, {kind = "display", vcenter = hh})
    -- the rows that differ from the mode's (not while a search trims the group), else how many rows there are
    local d = ST.view()
    local n = (not forceOpen and type(d) == "table") and changedIn(g, d) or 0
    if n > 0 then
      local t = CHANGED[n]
      if not t then
        t = n .. " changed"
        CHANGED[n] = t
      end
      SKIN.text(x1 - 12 * s, y0, t, 16 * s, C.seek, {kind = "display", align = "right", vcenter = hh})
    else
      SKIN.text(x1 - 12 * s, y0, tostring(#g.rows), 16 * s, C.offText, {align = "right", vcenter = hh})
    end
    if W.clicked(id) and not forceOpen then collapsed[g.id] = open or nil end
    wheel = W.wheel(id)
    local y = y0 + hh
    if open then
      for i, r in ipairs(g.rows) do
        r.i = i
        local rh, w
        if g.own then
          rh, w = OWN_H * s, 0
          if y + rh > by0 and y < by1 then w = ST.MODE.drawRow(r, x0, y, x1, y + rh, s, ro, d, i, by0, by1) end
        else
          rh, w = drawRow(r, x0, x1, y, by0, by1, ro, ctx)
        end
        wheel = wheel + w
        y = y + rh
      end
    end
    return y - y0, wheel
  end

  -- The height of a group without drawing it.
  local function heightOf(g, open, hasErr)
    local s = SKIN.s
    local h = HEAD_H * s
    if open and g.own then
      h = h + #g.rows * OWN_H * s
    elseif open then
      for _, r in ipairs(g.rows) do
        h = h + ROW_H * s + (hasErr(r) and ERR_H * s or 0)
      end
    end
    return h
  end

  -- The groups of the view: the match's own settings, the rules, then what other mods add to a match.
  function allGroups(q)
    local out = ST.ruleGroups(q)
    local own = ST.MODE.matchRows(ST.view(), q)
    for i, g in ipairs(own) do
      if g.first then table.insert(out, 1, g) else out[#out + 1] = g end
    end
    return out
  end

  local function drawBody(x0, y0, x1, y1, ctx)
    local s = SKIN.s
    local q = ctx.query
    local groups = allGroups(q)
    local pad = 16 * s
    W.region("rules.body", x0, y0, x1, y1, "arrow")
    local d = ST.view()
    if type(d) ~= "table" or not ST.registry() then
      if d then
        FX.empty(x0, y0, x1, y1, nil, "Melange is still reading the rules.", "")
      else
        FX.empty(x0, y0, x1, y1, "people", "The host plays the normal game.",
          "Its rules show here when the host chooses a match.")
      end
      return
    end
    if #groups == 0 then
      if q ~= "" then
        FX.empty(x0, y0, x1, y1, nil, "Nothing matches \"" .. q .. "\".", "Try another word, or look under Weapons.")
      else
        FX.empty(x0, y0, x1, y1, nil, "There are no rules to change here.", "")
      end
      return
    end
    local problems = ST.problemsOf(d)
    local function hasErr(r) return problems["scheme." .. r.name] ~= nil end
    local forceOpen = q ~= ""
    -- two columns: each group goes under the shorter one
    local colW = (x1 - x0 - pad * 3) / 2
    local cols = {{x = x0 + pad, y = 0, list = {}}, {x = x0 + pad * 2 + colW, y = 0, list = {}}}
    for _, g in ipairs(groups) do
      local c = cols[1].y <= cols[2].y and cols[1] or cols[2]
      c.list[#c.list + 1] = {g = g, y = c.y}
      c.y = c.y + heightOf(g, forceOpen or not collapsed[g.id], hasErr) + GAP * s
    end
    local total = math.max(cols[1].y, cols[2].y)
    local maxScroll = math.max(0, total - (y1 - y0) + pad)
    scroll = U.clamp(scroll, 0, maxScroll)
    local wheel = W.wheel("rules.body")
    local ro = ctx.readonly
    for _, c in ipairs(cols) do
      for _, e in ipairs(c.list) do
        local gy = y0 + pad * 0.5 + e.y - scroll
        local gh = heightOf(e.g, forceOpen or not collapsed[e.g.id], hasErr)
        if gy + gh > y0 and gy < y1 then
          local _, w = drawGroup(e.g, c.x, c.x + colW, gy, y0, y1, ro, ctx, forceOpen)
          wheel = wheel + w
        end
      end
    end
    scroll = U.clamp(scroll - wheel * ROW_H * s, 0, maxScroll)
    SHELL.kit.scrollArea("rules.body", x0, y0, x1, y1)
    SHELL.kit.scrollbar(x1 - 10 * s, y0 + 8 * s, y1 - 8 * s, scroll, total + pad)
  end

  SHELL.setTab("rules", {label = "Rules", order = 10, draw = drawBody, count = function(q)
    local n = 0
    for _, g in ipairs(allGroups(q)) do n = n + #g.rows end
    return n
  end})

  function ST.rulesTabReset()
    scroll = 0
    collapsed = {}
  end
  function ST.rulesCollapsed(id) return collapsed[id] == true end
end
