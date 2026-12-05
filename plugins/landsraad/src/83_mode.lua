-- mode tab (83_mode): "Match settings" (the host decides: the selected mode's settings, then the match settings of every
-- active content mod, with `when` visibility) and "Your settings" (the player settings of every active plugin, read and
-- written through wum.config.getFor / setFor, editable by everyone, peers included).
-- The controls here are small and local to this tab: a stepper that repeats while held, a segmented row, a popover.
do
  local C = SKIN.C
  local MODE = {}
  ST.MODE = MODE

  local scroll = 0
  local playerCache = {}           -- "mod/key" -> {v, at}
  local repeats = {}               -- button id -> {since, last, fired}
  local PLAYER_TTL = 500
  local REPEAT_AFTER, REPEAT_EVERY, FAST_AFTER = 450, 90, 1800

  ---------------------------------------------------------------- values

  -- "cameraInvertY" -> "Camera invert Y" (a player setting that came without a label).
  local function prettify(key)
    local t = tostring(key):gsub("(%l)(%u)", "%1 %2"):gsub("[_%-]+", " ")
    return t:sub(1, 1):upper() .. t:sub(2)
  end

  -- A region id is at most 64 bytes: a long mod id or key is cut and tagged with a hash of the whole.
  local function shortId(text)
    if #text <= 30 then return text end
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return text:sub(1, 20) .. string.format("%08x", h)
  end
  MODE.shortId = shortId

  local function labelOf(s) return (type(s.label) == "string" and s.label ~= "") and s.label or prettify(s.key) end

  local function optionLabel(s, opt)
    for i, o in ipairs(type(s.options) == "table" and s.options or {}) do
      if o == opt then
        local l = type(s.labels) == "table" and s.labels[i]
        if type(l) == "string" and l ~= "" then return l end
      end
    end
    return prettify(opt)
  end

  local function numText(v, unit)
    if unit == "ms" then return ST.seconds(v) end
    if unit == "permille" then return string.format("%g%%", v / 10) end
    if unit == "percent" then return string.format("%g%%", v) end
    return string.format("%g", v)
  end

  local function valueText(s, v)
    if v == nil then return "-" end
    if type(v) == "boolean" then return v and "On" or "Off" end
    if type(v) == "number" then return numText(v, s.unit) end
    return optionLabel(s, v)
  end
  MODE.valueText = valueText

  local function same(a, b)
    if type(a) == "number" and type(b) == "number" then return math.abs(a - b) < 1e-9 end
    return a == b
  end

  ---------------------------------------------------------------- match settings (the document's mods table)

  local function matchValue(doc, mod, s)
    local t = type(doc.mods) == "table" and doc.mods[mod]
    local v = nil
    if type(t) == "table" then v = t[s.key] end   -- (not "and ... or": a stored false is a value)
    if v == nil then v = s.default end
    return v
  end

  -- {{mod, title, sub, settings = {...}}...}: the mode's own settings, then each enabled mod's match settings that no
  -- other mode owns.
  function MODE.matchGroups(doc)
    local reg = ST.registry()
    if not reg or type(doc) ~= "table" then return {} end
    local mode = ST.mode(doc.mode)
    local groups, listed, others = {}, {}, {}
    for _, m in ipairs(reg.modes or {}) do
      if m ~= mode and m.mod then
        for _, s in ipairs(m.settings or {}) do
          others[m.mod] = others[m.mod] or {}
          others[m.mod][s.key] = true
        end
      end
    end
    local function modName(id)
      for _, m in ipairs(reg.mods or {}) do
        if m.id == id then return m.name or id end
      end
      return id
    end
    if mode and mode.mod and type(mode.settings) == "table" and #mode.settings > 0 then
      local g = {mod = mode.mod, title = tostring(mode.title or mode.id), sub = modName(mode.mod), settings = {}}
      for _, s in ipairs(mode.settings) do
        g.settings[#g.settings + 1] = s
        listed[mode.mod .. "/" .. s.key] = true
      end
      groups[#groups + 1] = g
    end
    for _, m in ipairs(reg.mods or {}) do
      if m.enabled ~= false and type(m.match) == "table" then
        local g = {mod = m.id, title = tostring(m.name or m.id), sub = "match settings", settings = {}}
        for _, s in ipairs(m.match) do
          if not listed[m.id .. "/" .. s.key] and not (others[m.id] and others[m.id][s.key]) then
            g.settings[#g.settings + 1] = s
          end
        end
        if #g.settings > 0 then groups[#groups + 1] = g end
      end
    end
    return groups
  end

  -- `when = {key = value}` hides a setting unless every named setting of the same mod has that value (UI only).
  local function visible(doc, group, s)
    if type(s.when) ~= "table" then return true end
    for k, want in pairs(s.when) do
      local other
      for _, o in ipairs(group.settings) do
        if o.key == k then other = o end
      end
      local have
      if other then have = matchValue(doc, group.mod, other)
      else
        local t = type(doc.mods) == "table" and doc.mods[group.mod]
        have = nil
        if type(t) == "table" then have = t[k] end
      end
      if have ~= want then return false end
    end
    return true
  end

  function MODE.setMatch(mod, s, v)
    if ST.readonly() then return false, "readonly" end
    local nd = U.copy(ST.doc())
    nd.mods = type(nd.mods) == "table" and nd.mods or {}
    local t = type(nd.mods[mod]) == "table" and nd.mods[mod] or {}
    nd.mods[mod] = t
    if same(v, s.default) then t[s.key] = nil else t[s.key] = v end
    if next(t) == nil then nd.mods[mod] = nil end
    if next(nd.mods) == nil then nd.mods = nil end
    return ST.commit(nd, labelOf(s), "mod:" .. mod .. "." .. s.key)
  end

  ---------------------------------------------------------------- player settings (getFor / setFor)

  local function asBool(v) return v == true or v == "true" end

  local function normalize(s, v)
    if s.type == "bool" then return asBool(v) end
    if s.type == "int" or s.type == "float" then return U.num(type(v) == "string" and tonumber(v) or v) end
    if v == nil then return nil end
    return tostring(v)
  end

  function MODE.getPlayer(mod, s)
    local k = mod .. "/" .. s.key
    local c, n = playerCache[k], U.now()
    if c and n - c.at < PLAYER_TTL then return c.v end
    local ok, v = pcall(wum.config.getFor, mod, s.key)
    v = ok and normalize(s, v) or nil
    if v == nil then v = normalize(s, s.default) end
    playerCache[k] = {v = v, at = n}
    return v
  end

  function MODE.setPlayer(mod, s, v)
    if s.type == "int" then
      v = math.tointeger(math.floor(v + 0.5))
    elseif s.type == "float" then
      v = math.floor(v * 1000 + 0.5) / 1000
    end
    local ok, done, why = pcall(wum.config.setFor, mod, s.key, v)
    if not ok or done ~= true then
      ST.setStatus("error", "Could not change " .. labelOf(s) .. ": " .. tostring(ok and why or done))
      playerCache[mod .. "/" .. s.key] = nil
      return false
    end
    playerCache[mod .. "/" .. s.key] = {v = v, at = U.now()}
    U.emit("player.changed", mod, s.key, v)
    return true
  end

  -- Landsraad's own player settings with the labels of its spice.json (the registry gives keys only; another
  -- plugin's settings keep their prettified keys). One labelled copy per registry list.
  local labelled = setmetatable({}, {__mode = "k"})

  local function ownSettings(list)
    local hit = labelled[list]
    if hit then return hit end
    hit = {}
    for i, s in ipairs(list) do
      local label = CFG.LABELS and CFG.LABELS[s.key]
      if label and not (type(s.label) == "string" and s.label ~= "") then
        s = U.copy(s)
        s.label = label
      end
      hit[i] = s
    end
    labelled[list] = hit
    return hit
  end

  -- {{mod, title, settings}}: every enabled plugin that has player settings.
  function MODE.playerGroups()
    local reg = ST.registry()
    local groups = {}
    for _, m in ipairs(reg and reg.mods or {}) do
      if m.enabled ~= false and type(m.player) == "table" and #m.player > 0 then
        groups[#groups + 1] = {mod = m.id, title = tostring(m.name or m.id), sub = m.version and ("v" .. m.version) or nil,
          settings = m.id == "landsraad" and ownSettings(m.player) or m.player}
      end
    end
    return groups
  end

  ---------------------------------------------------------------- controls

  -- A button whose hold repeats (after 450 ms, every 90 ms, ten at a time after 1.8 s). Returns the steps to take
  -- (0 or 1) and the multiplier.
  local function holdButton(id, x0, y0, x1, y1, label, enabled, size)
    local clicked = W.button(id, x0, y0, x1, y1, label, {size = size, enabled = enabled})
    local r = repeats[id]
    if enabled and W.held(id) then
      local n = U.now()
      if not r then
        r = {since = n, last = n}
        repeats[id] = r
      end
      if n - r.since > REPEAT_AFTER and n - r.last > REPEAT_EVERY then
        r.last, r.fired = n, true
        return 1, (n - r.since > FAST_AFTER) and 10 or 1
      end
      return 0, 1
    end
    if r then repeats[id] = nil end
    if clicked then
      if r and r.fired then return 0, 1 end
      return 1, 1
    end
    return 0, 1
  end

  -- [-] value [+] ending at x1. Returns -1 / 0 / 1 and the multiplier.
  local function stepper(id, x1, y0, y1, text, canDec, canInc, enabled, s)
    local h = y1 - y0
    local bw, vw = h, 118 * s
    local sx = x1 - bw
    local dir, mult = 0, 1
    local n, m = holdButton(id .. ".inc", sx, y0, x1, y1, "+", enabled and canInc, 22 * s)
    if n > 0 then dir, mult = 1, m end
    SKIN.text(sx - vw / 2, y0, text, 19 * s, enabled and C.title or C.offText,
      {kind = "display", align = "center", vcenter = h, maxWidth = vw})
    n, m = holdButton(id .. ".dec", sx - vw - bw, y0, sx - vw, y1, "-", enabled and canDec, 22 * s)
    if n > 0 then dir, mult = -1, m end
    return dir, mult
  end

  MODE.stepper = stepper

  -- Segmented buttons ending at x1 (an enum or a bool). items = {{label, value}}. Returns the picked value, or nil;
  -- false when the items do not fit in `room`.
  local function segmented(id, x1, y0, y1, items, current, enabled, s, room)
    local widths, total = {}, 0
    for i, it in ipairs(items) do
      widths[i] = math.max(SKIN.measure(it[1], 18 * s, "display") + 30 * s, 62 * s)
      total = total + widths[i]
    end
    if total > room then return nil, false end
    local x, pick = x1 - total, nil
    for i, it in ipairs(items) do
      local on = same(it[2], current)
      if W.button(id .. "." .. i, x, y0, x + widths[i], y1, it[1], {size = 18 * s, enabled = enabled, on = on}) then
        pick = it[2]
      end
      -- the chosen segment wears a gold outline: the pressed look alone is hard to tell from the rest
      if on then wum.draw.hudRect(x + 2 * s, y0 + 2 * s, x + widths[i] - 2 * s, y1 - 2 * s, SKIN.col(C.title, 1), false, math.max(2, 2 * s)) end
      x = x + widths[i]
    end
    return pick, true
  end

  MODE.segmented = segmented

  local function popoverPick(id, x1, y0, y1, items, current, enabled, s, w)
    local shown = items[1] and items[1][1] or "?"
    for _, it in ipairs(items) do
      if same(it[2], current) then shown = it[1] end
    end
    local bx0 = x1 - w
    local picked = MODE._picked and MODE._picked[id]
    if picked ~= nil then
      MODE._picked[id] = nil
      return picked
    end
    if W.button(id, bx0, y0, x1, y1, shown .. "  v", {size = 18 * s, enabled = enabled}) then
      local list = {}
      for _, it in ipairs(items) do list[#list + 1] = {label = it[1], value = it[2], on = same(it[2], current)} end
      W.togglePopover(id, bx0, y0, x1, y1, list, function(v)
        MODE._picked = MODE._picked or {}
        MODE._picked[id] = v
      end)
    end
    W.isOpen(id)
    return nil
  end

  -- Draws the control of one setting ending at x1 and returns the new value when the player changed it.
  local function control(id, s, x1, y0, y1, value, enabled, sc, room)
    local t = s.type
    if t == "bool" then
      local v = segmented(id, x1, y0, y1, {{"Off", false}, {"On", true}}, value == true, enabled, sc, room)
      return v
    elseif t == "enum" then
      local items = {}
      for _, o in ipairs(type(s.options) == "table" and s.options or {}) do items[#items + 1] = {optionLabel(s, o), o} end
      local v, fits = segmented(id, x1, y0, y1, items, value, enabled, sc, room)
      if fits == false then v = popoverPick(id, x1, y0, y1, items, value, enabled, sc, 200 * sc) end
      return v
    elseif t == "int" or t == "float" then
      local lo, hi = U.num(s.min), U.num(s.max)
      local step = U.num(s.step)
      if not step or step <= 0 then
        if t == "float" then step = ((hi or 0) - (lo or 0)) <= 10 and 0.05 or 1
        else step = s.unit == "ms" and 1000 or 1 end
      end
      local cur = U.num(value) or U.num(s.default) or 0
      local dir, mult = stepper(id, x1, y0, y1, numText(cur, s.unit), lo == nil or cur > lo + 1e-9,
        hi == nil or cur < hi - 1e-9, enabled, sc)
      if dir ~= 0 then
        local nv = cur + dir * step * mult
        if lo then nv = math.max(nv, lo) end
        if hi then nv = math.min(nv, hi) end
        if t == "int" then nv = math.floor(nv + 0.5) else nv = math.floor(nv * 1000 + 0.5) / 1000 end
        if nv ~= cur then return nv end
      end
      return nil
    end
    SKIN.text(x1, y0, tostring(value), 19 * sc, C.cream, {align = "right", vcenter = y1 - y0, maxWidth = room})
    return nil
  end

  ---------------------------------------------------------------- the list

  -- The rows of the tab for a query: {kind = "section"|"group"|"row"|"note", ...}.
  function MODE.items(q)
    local items = {}
    local doc, ro = ST.view(), ST.readonly()
    items[#items + 1] = {kind = "section", title = "MATCH SETTINGS",
      sub = ro and "(the host decides: read-only)" or "(the host decides)"}
    local nMatch = 0
    if not doc then
      items[#items + 1] = {kind = "note", text = "The host has not published any rules yet."}
    else
      for _, g in ipairs(MODE.matchGroups(doc)) do
        local rows = {}
        for _, s in ipairs(g.settings) do
          if visible(doc, g, s) and SHELL.matches(q, labelOf(s), s.key, s.help, s.group, g.title, g.sub) then
            rows[#rows + 1] = {kind = "row", src = "match", mod = g.mod, s = s}
          end
        end
        if #rows > 0 then
          items[#items + 1] = {kind = "group", title = g.title, sub = g.sub}
          for _, r in ipairs(rows) do items[#items + 1] = r end
          nMatch = nMatch + #rows
        end
      end
      if nMatch == 0 then
        items[#items + 1] = {kind = "note", text = q ~= "" and ("Nothing matches \"" .. q .. "\".")
          or "This mode has no settings of its own."}
      end
    end
    items[#items + 1] = {kind = "section", title = "YOUR SETTINGS", sub = "(only on this machine)"}
    local nPlayer = 0
    for _, g in ipairs(MODE.playerGroups()) do
      local rows = {}
      for _, s in ipairs(g.settings) do
        if SHELL.matches(q, labelOf(s), s.key, g.title) then rows[#rows + 1] = {kind = "row", src = "player", mod = g.mod, s = s} end
      end
      if #rows > 0 then
        items[#items + 1] = {kind = "group", title = g.title, sub = g.sub}
        for _, r in ipairs(rows) do items[#items + 1] = r end
        nPlayer = nPlayer + #rows
      end
    end
    if nPlayer == 0 then
      items[#items + 1] = {kind = "note", text = q ~= "" and ("Nothing matches \"" .. q .. "\".")
        or "No active plugin has settings to show here."}
    end
    return items, nMatch + nPlayer
  end

  local function countMatches(q)
    local _, n = MODE.items(q)
    return n
  end

  local HEIGHTS = {section = 52, group = 40, row = 58, note = 40}

  local function drawRow(it, x0, y0, x1, y1, sc, ro, doc, idx)
    local s = it.s
    local h = y1 - y0
    local match = it.src == "match"
    local enabled = not (match and ro)
    if idx % 2 == 0 then SKIN.rect(x0 + 8 * sc, y0, x1 - 8 * sc, y1 - 2 * sc, C.black, 0.12) end
    -- (not "and ... or": a match setting set to false must not fall through to the player value)
    local value
    if match then value = matchValue(doc, it.mod, s) else value = MODE.getPlayer(it.mod, s) end
    local differs = match and not same(value, s.default)
    local pad = 22 * sc
    local id = "mode." .. it.src:sub(1, 1) .. "." .. shortId(it.mod .. "." .. s.key)
    -- a match setting off its default wears the gold edge and wash of a changed rule; any value flashes when it changes
    local fx = SHELL.fx
    if differs then
      SKIN.rect(x0 + 8 * sc, y0, x1 - 8 * sc, y1 - 2 * sc, C.seek, 0.07)
      SKIN.rect(x0 + 8 * sc, y0, x0 + 13 * sc, y1 - 2 * sc, C.seek)
    end
    fx.wash(x0 + 8 * sc, y0, x1 - 8 * sc, y1 - 2 * sc, fx.flash(id, value))
    local tx = x0 + pad + 24 * sc
    local labelW = (x1 - x0) * 0.46
    SKIN.text(tx, y0 + 6 * sc, labelOf(s), 19 * sc, enabled and C.cream or C.offText, {maxWidth = labelW})
    local help = type(s.help) == "string" and s.help or ""
    if help ~= "" then SKIN.text(tx, y0 + 31 * sc, help, 14 * sc, C.offText, {maxWidth = labelW}) end
    local cx1 = x1 - pad
    local cy0, cy1 = y0 + 8 * sc, y1 - 10 * sc
    local nv = control(id, s, cx1, cy0, cy1, value, enabled or not match, sc, (x1 - x0) * 0.42)
    if differs and enabled then
      if W.link(id .. ".reset", cx1 - (x1 - x0) * 0.42 - 70 * sc, y0 + 16 * sc, "Reset", 16 * sc) then
        MODE.setMatch(it.mod, s, s.default)
      end
    end
    if nv ~= nil then
      if match then MODE.setMatch(it.mod, s, nv) else MODE.setPlayer(it.mod, s, nv) end
    end
  end

  local function draw(x0, y0, x1, y1, ctx)
    local sc = SKIN.s
    local items = MODE.items(ctx.query)
    local ro = ctx.readonly
    local doc = ST.view()
    local pad = 10 * sc
    local rid = "mode.body"
    W.region(rid, x0, y0, x1, y1, "arrow")
    local total, playerTop = pad, nil
    for _, it in ipairs(items) do
      if it.kind == "section" and it.title == "YOUR SETTINGS" then playerTop = total end
      total = total + HEIGHTS[it.kind] * sc
    end
    local maxScroll = math.max(0, total - (y1 - y0) + pad)
    scroll = U.clamp(scroll - W.wheel(rid) * 58 * sc, 0, maxScroll)
    local y, n = y0 + pad - scroll, 0
    for _, it in ipairs(items) do
      local h = HEIGHTS[it.kind] * sc
      if y + h > y0 and y < y1 then
        if it.kind == "section" then
          SKIN.text(x0 + 22 * sc, y + 8 * sc, it.title, 24 * sc, C.title, {kind = "display", vcenter = h - 8 * sc})
          local tw = SKIN.measure(it.title, 24 * sc, "display")
          SKIN.text(x0 + 22 * sc + tw + 14 * sc, y + 8 * sc, it.sub, 17 * sc, C.gold, {vcenter = h - 8 * sc})
          SKIN.rect(x0 + 18 * sc, y + h - 4 * sc, x1 - 18 * sc, y + h - 3 * sc, C.light2, 0.8)
          if it.title == "MATCH SETTINGS" and playerTop and maxScroll > 0 then
            if W.link("mode.jump", x1 - 24 * sc, y + 14 * sc, "Your settings  v", 17 * sc, {align = "right"}) then
              scroll = U.clamp(playerTop - pad, 0, maxScroll)
            end
          end
        elseif it.kind == "group" then
          SKIN.text(x0 + 22 * sc, y, it.title, 20 * sc, C.cream, {kind = "display", vcenter = h})
          if it.sub then
            local tw = SKIN.measure(it.title, 20 * sc, "display")
            SKIN.text(x0 + 22 * sc + tw + 12 * sc, y, it.sub, 15 * sc, C.offText, {vcenter = h})
          end
          n = 0
        elseif it.kind == "note" then
          SKIN.text(x0 + 24 * sc, y, it.text, 18 * sc, C.offText, {vcenter = h, maxWidth = x1 - x0 - 48 * sc})
        else
          n = n + 1
          drawRow(it, x0, y, x1, y + h, sc, ro, doc, n)
        end
      end
      y = y + h
    end
  end

  SHELL.setTab("mode", {label = "Mode", order = 30, draw = draw, count = countMatches})
end
