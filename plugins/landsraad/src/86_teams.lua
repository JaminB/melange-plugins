-- teams tab (86_teams): worms per team (1..8, at most 16 in a match) and the safe-spawn switch. The host edits the
-- document's `teams` member ({worms = 8 | {a, b, c, d}, spawns = "safe" | "engine"}); a peer sees it read-only. The
-- core clamps and solves; the preview line here asks the core's own wum.rules.teamPlan, so it cannot drift.
-- Registered only when the core has wum.rules.teamPlan (Melange 0.19).
do
  local C = SKIN.C
  local TEAMS = {}
  ST.TEAMS = TEAMS
  local MODE = ST.MODE

  local scroll = 0
  local MAXW, MAXT = 8, 4

  ---------------------------------------------------------------- the member

  -- The counts of a document as {a, b, c, d} (0 = the lobby's own), and the integer when the all-teams form is used.
  function TEAMS.worms(doc)
    local out, all = {0, 0, 0, 0}, nil
    local t = type(doc) == "table" and doc.teams
    local w = type(t) == "table" and t.worms
    if type(w) == "number" then
      all = w
      for i = 1, MAXT do out[i] = w end
    elseif type(w) == "table" then
      for i = 1, MAXT do out[i] = U.num(w[i]) or 0 end
    end
    return out, all
  end

  -- Safe spawns are on whenever the member is there and does not say "engine".
  function TEAMS.safe(doc)
    local t = type(doc) == "table" and doc.teams
    return type(t) == "table" and t.spawns ~= "engine"
  end

  -- Makes the member canonical: counts that are all 0 are dropped; a member that would change nothing goes.
  local function settle(nd, worms, spawns)
    local any = false
    for i = 1, MAXT do any = any or (type(worms) == "table" and (worms[i] or 0) > 0) or (type(worms) == "number") end
    local t = {}
    if any then t.worms = worms end
    if spawns == "engine" then
      t.spawns = "engine"
      if not any then t = nil end
    else
      t.spawns = "safe"
    end
    nd.teams = t
    return nd
  end

  local function write(label, key, worms, spawns)
    if ST.readonly() then return false, "readonly" end
    local nd = U.copy(ST.doc())
    settle(nd, worms, spawns)
    return ST.commit(nd, label, "teams:" .. key)
  end

  -- a member that is new comes with Safe spawns on (the core's default); an existing one keeps its own
  local function spawnsOf(doc)
    if type(doc.teams) ~= "table" or TEAMS.safe(doc) then return "safe" end
    return "engine"
  end

  function TEAMS.setAll(n)
    n = U.clamp(math.floor(n + 0.5), 1, MAXW)
    return write("All teams worms", "all", n, spawnsOf(ST.doc()))
  end

  function TEAMS.setTeam(i, n)
    local doc = ST.doc()
    local arr = TEAMS.worms(doc)
    arr[i] = U.clamp(math.floor(n + 0.5), 0, MAXW)
    return write("Team " .. i .. " worms", tostring(i), arr, spawnsOf(doc))
  end

  function TEAMS.setSafe(on)
    local doc = ST.doc()
    local t = type(doc.teams) == "table" and doc.teams or {}
    return write("Safe spawns", "spawns", t.worms, on and "safe" or "engine")
  end

  -- Back to the lobby's own counts. The member goes when nothing but a switch would remain; Safe spawns on keeps it.
  function TEAMS.reset()
    local doc = ST.doc()
    return write("Worms to the lobby count", "reset", nil, spawnsOf(doc))
  end

  function TEAMS.hasWorms(doc)
    local t = type(doc) == "table" and doc.teams
    return type(t) == "table" and t.worms ~= nil
  end

  ---------------------------------------------------------------- the lobby

  -- UTF-16 code unit order, as the game sorts the names: a code point above the BMP sorts by its surrogate pair.
  local function units(s)
    local out = {}
    for _, cp in utf8.codes(s, true) do
      if cp >= 0x10000 then
        cp = cp - 0x10000
        out[#out + 1] = 0xD800 + (cp >> 10)
        out[#out + 1] = 0xDC00 + (cp & 0x3FF)
      else
        out[#out + 1] = cp
      end
    end
    return out
  end

  local function nameLess(a, b)
    local ok, ua = pcall(units, a)
    local ok2, ub = pcall(units, b)
    if not (ok and ok2) then return a < b end
    for i = 1, math.min(#ua, #ub) do
      if ua[i] ~= ub[i] then return ua[i] < ub[i] end
    end
    return #ua < #ub
  end
  TEAMS.nameLess = nameLess

  -- The member names of the lobby in start order, or nil outside one.
  function TEAMS.names()
    if type(wum.lobby) ~= "table" or type(wum.lobby.state) ~= "function" then return nil end
    local ok, st = pcall(wum.lobby.state)
    if not ok or type(st) ~= "table" or type(st.members) ~= "table" then return nil end
    local names = {}
    for _, m in ipairs(st.members) do names[#names + 1] = tostring(m.name or "") end
    table.sort(names, nameLess)
    return names
  end

  ---------------------------------------------------------------- the preview

  local function planOf(teams, n)
    if type(wum.rules.teamPlan) ~= "function" then return nil end
    local ok, plan = pcall(wum.rules.teamPlan, teams, n)
    if ok and type(plan) == "table" and type(plan.counts) == "table" then return plan end
    return nil
  end

  -- "With 3 teams: 6/5/5 (asked 8/8/8) - the game holds 16 worms" for n teams.
  function TEAMS.previewLine(doc, n)
    local t = type(doc.teams) == "table" and doc.teams or nil
    if not (t and t.worms ~= nil) then
      return string.format("With %d teams: every team keeps the lobby's count.", n)
    end
    local plan = planOf(t, n)
    if not plan then return nil end
    local arr = TEAMS.worms(doc)
    local got, asked = {}, {}
    for i = 1, n do
      got[i] = arr[i] == 0 and "lobby" or tostring(plan.counts[i])
      asked[i] = arr[i] == 0 and "lobby" or tostring(arr[i])
    end
    if plan.clamped then
      return string.format("With %d teams: %s (asked %s) - the game holds 16 worms.", n, table.concat(got, "/"), table.concat(asked, "/"))
    end
    return string.format("With %d teams: %s (%d worms).", n, table.concat(got, "/"), U.num(plan.total) or 0)
  end

  -- The preview lines: for the teams of the lobby when it is known, else for 2, 3 and 4.
  function TEAMS.preview(doc)
    local names = TEAMS.names()
    local lines = {}
    local list = {2, 3, 4}
    if names and #names >= 1 then list = {U.clamp(#names, 1, MAXT)} end
    for _, n in ipairs(list) do lines[#lines + 1] = TEAMS.previewLine(doc, n) end
    return lines
  end

  ---------------------------------------------------------------- the list

  local function visible(q, ...) return SHELL.matches(q, ...) end

  -- {kind = "section"|"row"|"note"|"reset", ...}
  function TEAMS.items(q)
    local doc = ST.view() or {}
    local items = {}
    local function row(r)
      if visible(q, r.label, r.help, "team", "worms", "spawns") then
        r.kind = "row"
        items[#items + 1] = r
      end
    end
    items[#items + 1] = {kind = "section", title = "TEAMS", reset = TEAMS.hasWorms(doc),
      sub = ST.readonly() and "(the host decides: read-only)" or "(the host decides)"}
    local arr, all = TEAMS.worms(doc)
    local names = TEAMS.names()
    row{id = "teams.all", label = "All teams", help = "The same number of worms in every team (1 to 8).", all = all, arr = arr}
    row{id = "teams.safe", label = "Safe spawns", safe = true,
      help = "Every worm starts on solid ground, away from water and from the others."}
    for i = 1, MAXT do
      local pred
      if names then pred = names[i] and ("predicted: " .. names[i]) or "no player here" end
      row{id = "teams.t" .. i, team = i, label = "Team " .. i .. " (start order)", help = pred or "0 keeps the lobby's own count.",
        dim = names ~= nil and i > #names, value = arr[i], arr = arr}
    end
    if visible(q, "preview", "worms", "teams", "16") then
      for _, l in ipairs(TEAMS.preview(doc)) do
        if l then items[#items + 1] = {kind = "note", text = l} end
      end
      items[#items + 1] = {kind = "note", text = "The game holds 16 worms in all; a bigger total is cut down, the largest team first."}
    end
    local n = 0
    for _, it in ipairs(items) do if it.kind == "row" then n = n + 1 end end
    return items, n
  end

  local HEIGHTS = {section = 52, row = 58, note = 34}

  local function numText(v) return v == 0 and "lobby" or tostring(v) end

  local function drawRow(it, x0, y0, x1, y1, sc, ro, doc, idx)
    local enabled = not ro
    if idx % 2 == 0 then SKIN.rect(x0 + 8 * sc, y0, x1 - 8 * sc, y1 - 2 * sc, C.black, 0.12) end
    local pad = 22 * sc
    local labelW = (x1 - x0) * 0.46
    local col = (it.dim or not enabled) and C.offText or C.cream
    local tx = x0 + pad + 24 * sc
    SKIN.text(tx, y0 + 6 * sc, it.label, 19 * sc, col, {maxWidth = labelW})
    if it.help then SKIN.text(tx, y0 + 31 * sc, it.help, 14 * sc, C.offText, {maxWidth = labelW}) end
    local cx1 = x1 - pad
    local cy0, cy1 = y0 + 8 * sc, y1 - 10 * sc
    local fx = SHELL.fx
    if it.safe then
      local on = TEAMS.safe(doc)
      fx.wash(x0 + 8 * sc, y0, x1 - 8 * sc, y1 - 2 * sc, fx.flash(it.id, on))
      local v = MODE.segmented(it.id, cx1, cy0, cy1, {{"Off", false}, {"On", true}}, on, enabled, sc, (x1 - x0) * 0.42)
      if v ~= nil and v ~= on then TEAMS.setSafe(v) end
    elseif it.all ~= nil or it.id == "teams.all" then
      local cur = it.all
      fx.wash(x0 + 8 * sc, y0, x1 - 8 * sc, y1 - 2 * sc, fx.flash(it.id, cur))
      local dir, mult = MODE.stepper(it.id, cx1, cy0, cy1, cur and tostring(cur) or "-", cur == nil or cur > 1,
        cur == nil or cur < MAXW, enabled, sc)
      if dir ~= 0 then TEAMS.setAll(cur and (cur + dir * mult) or 4) end
    else
      local cur = it.value
      local gold = cur ~= 0
      if gold then
        SKIN.rect(x0 + 8 * sc, y0, x0 + 13 * sc, y1 - 2 * sc, C.seek)
      end
      fx.wash(x0 + 8 * sc, y0, x1 - 8 * sc, y1 - 2 * sc, fx.flash(it.id, cur))
      local dir, mult = MODE.stepper(it.id, cx1, cy0, cy1, numText(cur), cur > 0, cur < MAXW, enabled, sc)
      if dir ~= 0 then TEAMS.setTeam(it.team, cur + dir * mult) end
    end
  end

  local function draw(x0, y0, x1, y1, ctx)
    local sc = SKIN.s
    local items = TEAMS.items(ctx.query)
    local ro = ctx.readonly
    local doc = ST.view() or {}
    local pad = 10 * sc
    local rid = "teams.body"
    W.region(rid, x0, y0, x1, y1, "arrow")
    local total = pad
    for _, it in ipairs(items) do total = total + HEIGHTS[it.kind] * sc end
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
          if it.reset then
            if W.button("teams.reset", x1 - 300 * sc, y + 6 * sc, x1 - 22 * sc, y + h - 8 * sc, "Reset to lobby count",
              {size = 17 * sc, enabled = not ro}) then
              TEAMS.reset()
            end
          end
        elseif it.kind == "note" then
          SKIN.text(x0 + 46 * sc, y, it.text, 18 * sc, C.gold, {vcenter = h, maxWidth = x1 - x0 - 72 * sc})
        else
          n = n + 1
          drawRow(it, x0, y, x1, y + h, sc, ro, doc, n)
        end
      end
      y = y + h
    end
  end

  local function count(q)
    local _, n = TEAMS.items(q)
    return n
  end

  if type(wum.rules) == "table" and type(wum.rules.teamPlan) == "function" then
    SHELL.setTab("teams", {label = "Teams", order = 25, draw = draw, count = count})
  end
end
