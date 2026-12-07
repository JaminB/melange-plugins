-- teams tab (86_teams): worms per team (1..8, at most 16 in a match, 32 on a core that offers it) and the safe-spawn
-- switch. The host edits the document's `teams` member ({worms = 8 | {a, b, c, d}, spawns = "safe" | "engine",
-- slots = 32}); a peer sees it read-only. The core clamps and solves; the preview line here asks the core's own
-- wum.rules.teamPlan, so it cannot drift. `slots` is never typed in: TEAMS.wantSlots writes 32 when the counts need
-- it (TEAMS.AUTO_SLOTS, one switch) and only when wum.rules.registry().teams.maxSlots >= 32. The host checks it again
-- (TEAMS.recheck, no undo step) when the lobby's player count changes, the draft moves by a commit or an undo, and a
-- start is held, so a draft made for 4 teams cannot carry a stale key into a smaller lobby (or miss one in a bigger).
-- Registered only when the core has wum.rules.teamPlan (Melange 0.19). The Mentat rows, the sides and their document
-- members are 87_roster's (ST.ROSTER, Melange 0.21); the rows "Team 1".."Team 4" stay the players' own teams.
do
  local C = SKIN.C
  local TEAMS = {}
  ST.TEAMS = TEAMS
  local MODE = ST.MODE

  local scroll = 0
  local MAXW, MAXT = 8, 4

  ---------------------------------------------------------------- the 32-worm capability

  -- false: the host never writes `slots`; the member holds only what the user typed (a tester's toggle)
  TEAMS.AUTO_SLOTS = true

  -- true when the core can hold 32 worms (Melange 0.20: registry().teams.maxSlots). A 0.19 core has no such key.
  function TEAMS.cap32()
    if type(wum.rules) ~= "table" or type(wum.rules.registry) ~= "function" then return false end
    local ok, reg = pcall(wum.rules.registry)
    local t = ok and type(reg) == "table" and reg.teams or nil
    return type(t) == "table" and type(t.maxSlots) == "number" and t.maxSlots >= 32
  end

  -- The players' teams that could start: the lobby's, else 4 (with Mentats: what the player says under "Players' teams").
  local function teamsToStart(ai)
    local n = TEAMS.memberCount()
    if n == nil and ai and #ai > 0 then n = ST.ROSTER.offlineHumans() end
    return n and n >= 1 and math.min(n, MAXT) or MAXT
  end

  -- A team left at 0 (the lobby's own count) is counted as this: the most a player's own team can hold (the worst case).
  TEAMS.LOBBY_WORST = 6

  -- The worst-case total of the first n teams: the requested counts, a lobby team (0) as TEAMS.LOBBY_WORST.
  function TEAMS.worstTotal(worms, n)
    local total = 0
    for i = 1, n do
      local c = type(worms) == "number" and worms or (type(worms) == "table" and U.num(worms[i]) or 0)
      if c < 1 then c = TEAMS.LOBBY_WORST end
      total = total + math.min(c, MAXW)
    end
    return total
  end

  -- 32 when the counts of the teams that could start (a lobby team counted as 6) exceed 16 and the core can hold 32;
  -- else nil, which removes the key. The Mentats' worms (ai, the document's teams.ai) count too.
  function TEAMS.wantSlots(worms, ai)
    if not (TEAMS.AUTO_SLOTS and TEAMS.cap32()) then return nil end
    local total = TEAMS.worstTotal(worms, teamsToStart(ai))
    for _, a in ipairs(ai or {}) do total = total + (U.num(a.worms) or 0) end
    return total > 16 and 32 or nil
  end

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

  -- true when the document's teams member has something of the roster's (always false before Melange 0.21)
  local function hasRoster(doc)
    local R = ST.ROSTER
    return R ~= nil and R.visible() and type(doc) == "table" and R.has(doc.teams)
  end

  -- Makes the member canonical: counts that are all 0 are dropped; a member that would change nothing goes. The roster's
  -- members (Mentats, sides) stay.
  local function settle(nd, worms, spawns)
    local any = false
    for i = 1, MAXT do any = any or (type(worms) == "table" and (worms[i] or 0) > 0) or (type(worms) == "number") end
    local t = {}
    local roster = hasRoster(nd)
    if roster then
      t.ai, t.sides, t.max, t.takeover = nd.teams.ai, nd.teams.sides, nd.teams.max, nd.teams.takeover
      ST.ROSTER.tidy(t)
      roster = ST.ROSTER.has(t)
    end
    if any then t.worms = worms end
    if any or t.ai then t.slots = TEAMS.wantSlots(worms, t.ai) end
    if spawns == "engine" then
      t.spawns = "engine"
      if not any and not roster then t = nil end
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

  -- The same for a document whose member is already edited (87_roster).
  function TEAMS.settle(nd)
    local t = type(nd.teams) == "table" and nd.teams or {}
    return settle(nd, t.worms, spawnsOf(nd))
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

  -- The host's own correction of `slots` for the lobby as it is now: the same rule as an edit, applied to the real team
  -- count. Written through ST.amend (no undo step, no merge), so the core publishes it and every peer acks again.
  -- Returns true when it wrote, false when nothing needed to change (or it could not write: a peer, no lobby).
  function TEAMS.recheck()
    if hasRoster(ST.doc()) then return TEAMS.recheckRoster() end
    if not TEAMS.AUTO_SLOTS or not LOBBY.isOwner() or ST.readonly() then return false end
    local doc = ST.doc()
    local t = type(doc.teams) == "table" and doc.teams or nil
    if not (t and t.worms ~= nil) then return false end
    local want = TEAMS.wantSlots(t.worms)
    if t.slots == want then return false end
    local nd = U.copy(doc)
    nd.teams.slots = want
    local ok = ST.amend(nd, "Worm limit for the lobby")
    if ok then U.log("info", "teams", "slots", tostring(want), "for", tostring(TEAMS.memberCount()), "players") end
    return ok == true
  end

  local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
  end

  -- The same with Mentats or sides in the document, offline too: the owners, the sides, `max` and `slots` follow the
  -- players of now.
  function TEAMS.recheckRoster()
    if ST.readonly() then return false end
    local R = ST.ROSTER
    local online = type(wum.lobby) == "table" and wum.lobby.state() ~= nil
    if online ~= LOBBY.inLobby() or (online and not R.myKey()) then return false end   -- still coming in, or going out
    local doc = ST.doc()
    local nd = U.copy(doc)
    local moved = R.adopt(nd.teams)
    TEAMS.settle(nd)
    if same(nd.teams, doc.teams) then return false end
    local ok = ST.amend(nd, "Mentats for the lobby")
    if ok then
      U.log("info", "teams", "roster corrected for", tostring(TEAMS.memberCount()), "players")
      if #moved > 0 then
        U.emit("toast", {id = "mentat-moved", kind = "info", life = 8000,
          text = "A player left: your PC now runs " .. table.concat(moved, ", ")})
      end
    end
    return ok == true
  end

  TEAMS.offlineCheck = function()
    if hasRoster(ST.doc()) then TEAMS.recheckRoster() end
  end

  ---------------------------------------------------------------- the lobby

  -- How many players the lobby has (each plays one team), or nil outside one. Which player becomes team 1 is not
  -- known here: the game deals the start order when the match starts, and a LocalNet game test (gt-lw-net-pair,
  -- 2026-12-01) saw it differ from the member names' order, so the rows say "Team n" and name nobody.
  function TEAMS.memberCount()
    if type(wum.lobby) ~= "table" or type(wum.lobby.state) ~= "function" then return nil end
    local ok, st = pcall(wum.lobby.state)
    if not ok or type(st) ~= "table" or type(st.members) ~= "table" then return nil end
    return #st.members
  end

  ---------------------------------------------------------------- the preview

  -- the worm ceiling a plan or a member means: the plan's own cap, else what the member asks (a 0.19 core says nothing: 16)
  local function capOf(plan)
    return type(plan) == "table" and type(plan.cap) == "number" and plan.cap or 16
  end

  local function planOf(teams, n, lobby)
    if type(wum.rules.teamPlan) ~= "function" then return nil end
    local ok, plan = pcall(wum.rules.teamPlan, teams, n, lobby)
    if ok and type(plan) == "table" and type(plan.counts) == "table" then return plan end
    return nil
  end

  -- true when one of the first n teams is left at the lobby's own count (0)
  local function anyLobby(arr, n)
    for i = 1, n do if arr[i] == 0 then return true end end
    return false
  end

  -- "With 3 teams: 6/5/5 (asked 8/8/8) - the game holds 16 worms" for n teams; "With 4 teams: 8/8/8/8 - 32 worms (every
  -- player needs Melange 0.20)" when the member asks for 32. A lobby team (0) is planned as TEAMS.LOBBY_WORST, the
  -- worst case wantSlots counts too, so the total reads "up to 28 worms".
  function TEAMS.previewLine(doc, n)
    if ST.ROSTER and #ST.ROSTER.ai(doc) > 0 then return ST.ROSTER.previewLine(doc, n) end
    local t = type(doc.teams) == "table" and doc.teams or nil
    if not (t and t.worms ~= nil) then
      return string.format("With %d teams: every team keeps the lobby's count.", n)
    end
    local arr = TEAMS.worms(doc)
    local worst = anyLobby(arr, n)
    local W6 = TEAMS.LOBBY_WORST
    local plan = planOf(t, n, worst and {W6, W6, W6, W6} or nil)
    if not plan then return nil end
    local got, asked = {}, {}
    for i = 1, n do
      got[i] = arr[i] == 0 and "lobby" or tostring(plan.counts[i])
      asked[i] = arr[i] == 0 and "lobby" or tostring(arr[i])
    end
    local total = (worst and "up to " or "") .. tostring(U.num(plan.total) or 0)
    if plan.clamped then
      return string.format("With %d teams: %s (asked %s) - the game holds %d worms.", n, table.concat(got, "/"), table.concat(asked, "/"), capOf(plan))
    end
    if capOf(plan) > 16 then
      return string.format("With %d teams: %s - %s worms (every player needs Melange 0.20).", n, table.concat(got, "/"), total)
    end
    return string.format("With %d teams: %s (%s worms).", n, table.concat(got, "/"), total)
  end

  -- The preview lines: for the teams of the lobby when it is known, else for 2, 3 and 4.
  function TEAMS.preview(doc)
    local count = TEAMS.memberCount()
    local lines = {}
    local list = {2, 3, 4}
    if count and count >= 1 then list = {U.clamp(count, 1, MAXT)}
    elseif ST.ROSTER and #ST.ROSTER.ai(doc) > 0 then list = {ST.ROSTER.offlineHumans()} end
    for _, n in ipairs(list) do lines[#lines + 1] = TEAMS.previewLine(doc, n) end
    return lines
  end

  ---------------------------------------------------------------- the list

  -- Moves the list by px (a wheel does the same; a test without a mouse uses it); drawing keeps it in range.
  function TEAMS.scrollBy(px) scroll = scroll + px end

  local function visible(q, ...) return SHELL.matches(q, ...) end

  -- {kind = "section"|"row"|"note"|"reset", ...}
  function TEAMS.items(q)
    local doc = ST.view() or {}
    local items = {}
    local function row(r)
      if visible(q, r.label, r.help, "team", "worms", "spawns", r.mentats and "mentats") then
        r.kind = "row"
        items[#items + 1] = r
      end
    end
    items[#items + 1] = {kind = "section", title = "TEAMS", reset = TEAMS.hasWorms(doc),
      sub = ST.readonly() and "(the host decides: read-only)" or "(the host decides)"}
    local arr, all = TEAMS.worms(doc)
    local count = TEAMS.memberCount()
    row{id = "teams.all", label = "All teams", help = "The same number of worms in every team (1 to 8).", all = all, arr = arr}
    row{id = "teams.safe", label = "Safe spawns", safe = true,
      help = "Every worm starts on solid ground, away from water and from the others."}
    for i = 1, MAXT do
      local empty = count ~= nil and i > count
      row{id = "teams.t" .. i, team = i, label = "Team " .. i, help = empty and "no player here" or "0 keeps the lobby's own count.",
        dim = empty, value = arr[i], arr = arr}
    end
    if visible(q, "preview", "worms", "teams", "16", "32") then
      for _, l in ipairs(TEAMS.preview(doc)) do
        if l then items[#items + 1] = {kind = "note", text = l} end
      end
      for _, l in ipairs(ST.ROSTER and ST.ROSTER.notes(doc) or {}) do items[#items + 1] = {kind = "note", text = l} end
      if TEAMS.hasWorms(doc) and anyLobby(arr, count and U.clamp(count, 1, MAXT) or MAXT) then
        items[#items + 1] = {kind = "note", text = string.format("A team at lobby counts as %d worms here, the most it can bring.", TEAMS.LOBBY_WORST)}
      end
      local cap = (type(doc.teams) == "table" and doc.teams.slots == 32 and TEAMS.cap32()) and 32 or 16
      items[#items + 1] = {kind = "note", text = string.format("The game holds up to %d worms; a bigger total is cut down, the largest team first.", cap)}
      if count and type(doc.teams) == "table" and doc.teams.slots == 32 then
        items[#items + 1] = {kind = "note", text = "Players on Melange 0.19 or older can't start this match."}
      end
      if count then items[#items + 1] = {kind = "note", text = "Online, the game deals which player is team 1 when the match starts."} end
    end
    if ST.ROSTER then ST.ROSTER.items(items, row, q, doc) end
    local n = 0
    for _, it in ipairs(items) do if it.kind == "row" then n = n + 1 end end
    return items, n
  end

  local HEIGHTS = {section = 52, row = 58, note = 34}

  local function numText(v) return v == 0 and "lobby" or tostring(v) end

  local function drawRow(it, x0, y0, x1, y1, sc, ro, doc, idx)
    if it.draw then return it.draw(it, x0, y0, x1, y1, sc, ro, doc, idx) end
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
          local b = it.button
          if b and W.button(b.id, x1 - 300 * sc, y + 6 * sc, x1 - 22 * sc, y + h - 8 * sc, b.text, {size = 17 * sc, enabled = b.enabled}) then
            b.fn()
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

  ---------------------------------------------------------------- the host keeps `slots` right for the lobby

  -- TEAMS.recheck runs when one of these moves: owner, player count, start attempts held (the core counts them), or
  -- the draft itself through a commit or an undo (an amend is our own write: it does not ask again).
  local seen, dirty = nil, true

  local function signature()
    local st = LOBBY.state()
    return string.format("%s|%s|%s", tostring(LOBBY.isOwner()), tostring(TEAMS.memberCount()),
      tostring(type(st) == "table" and st.heldFrames or 0))
  end

  function TEAMS.watch()
    if not LOBBY.isOwner() then
      seen = nil
      if dirty and not LOBBY.inLobby() then   -- a preset or an undo can bring a lobby's roster into an offline game
        dirty = false
        TEAMS.offlineCheck()
      end
      return
    end
    local sig = signature()
    if sig == seen and not dirty then return end
    seen, dirty = sig, false
    TEAMS.recheck()
  end

  if type(wum.rules) == "table" and type(wum.rules.teamPlan) == "function" then
    SHELL.setTab("teams", {label = "Teams", order = 25, draw = draw, count = count})
    U.on("state.changed", function(kind) 
      if kind == "commit" or kind == "undo" or (kind == "external" and hasRoster(ST.doc())) then dirty = true end
    end)
    local function poke() dirty = true end
    for _, e in ipairs{"melange.lobby.members", "melange.lobby.enter", "melange.lobby.owner"} do
      wum.events.on(e, U.guard("teams." .. e, function()
        poke()
        if LOBBY.poll then LOBBY.poll() end
        TEAMS.watch()
      end))
    end
    wum.timers.every(0.25, U.guard("teams.watch", TEAMS.watch))
  end
end
