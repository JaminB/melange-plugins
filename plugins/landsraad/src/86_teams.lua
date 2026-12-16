-- teams (86_teams): worms per team (1..8, at most 16 in a match, 32 on a core that offers it) and the safe-spawn
-- switch. The host edits the document's `teams` member ({worms = 8 | {a, b, c, d}, spawns = "safe" | "engine",
-- slots = 32}); a peer sees it read-only. The core clamps and solves; the preview line here asks the core's own
-- wum.rules.teamPlan, so it cannot drift. `slots` is never typed in: TEAMS.wantSlots writes 32 when the counts need
-- it (TEAMS.AUTO_SLOTS, one switch) and only when wum.rules.registry().teams.maxSlots >= 32. The host checks it again
-- (TEAMS.recheck, no undo step) when the lobby's player count changes, the draft moves by a commit or an undo, and a
-- start is held, so a draft made for 4 teams cannot carry a stale key into a smaller lobby (or miss one in a bigger).
-- Watched only when the core has wum.rules.teamPlan (Melange 0.19). Computer players, sides and their document
-- members are 87_roster's (ST.ROSTER, Melange 0.21). The main page (91_home: worms each) and More (92_team) draw this.
do
  local TEAMS = {}
  ST.TEAMS = TEAMS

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
    for _, a in ipairs(ai or {}) do
      if not a.seat then total = total + (U.num(a.worms) or 0) end   -- a seat plays its player's own team
    end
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
    local ok = ST.amend(nd, "Line-up for the lobby")
    if ok then
      U.log("info", "teams", "roster corrected for", tostring(TEAMS.memberCount()), "players")
      if #moved > 0 then
        U.emit("toast", {id = "mentat-moved", kind = "info", life = 8000,
          text = "A player left. Your PC now plays " .. table.concat(moved, ", ")})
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

  ---------------------------------------------------------------- what the pages ask

  -- The number of worms every team has when it is the same everywhere (0 = the lobby's own count); nil when they differ.
  -- Offline a team without a count of its own plays with 4, what a local match brings.
  function TEAMS.common(doc)
    local arr = TEAMS.worms(doc)
    local count = TEAMS.memberCount()
    local n = count or (ST.ROSTER and ST.ROSTER.offlineHumans()) or MAXT
    local v = nil
    for i = 1, U.clamp(n, 1, MAXT) do
      local w = arr[i]
      if w == 0 and not count then w = TEAMS.LOCAL end
      if v == nil then v = w elseif v ~= w then return nil end
    end
    for _, a in ipairs(ST.ROSTER and ST.ROSTER.ai(doc) or {}) do
      if v == 0 then v = a.worms elseif v ~= a.worms then return nil end
    end
    return v
  end
  TEAMS.LOCAL = 4

  -- "Worms each": every team, computer players too, in one step.
  function TEAMS.setEach(n)
    if ST.readonly() then return false, "readonly" end
    n = U.clamp(math.floor(n + 0.5), 1, MAXW)
    local nd = U.copy(ST.doc())
    local spawns = spawnsOf(nd)
    for _, a in ipairs(type(nd.teams) == "table" and type(nd.teams.ai) == "table" and nd.teams.ai or {}) do a.worms = n end
    settle(nd, n, spawns)
    return ST.commit(nd, "Worms each", "teams:each")
  end

  -- What the teams of now would really get: {counts (start order), requested, clamped, total, cap}, or nil when it cannot be
  -- worked out (too many teams, an old core).
  function TEAMS.plan(doc)
    local count = TEAMS.memberCount()
    local n = count or (ST.ROSTER and ST.ROSTER.offlineHumans()) or 2
    local each = count and TEAMS.LOBBY_WORST or TEAMS.LOCAL
    return planOf(type(doc) == "table" and type(doc.teams) == "table" and doc.teams or {}, U.clamp(n, 1, MAXT), {each, each, each, each}), n
  end

  -- What is worth knowing about the worms and the limits, in sentences (the More list shows them all).
  function TEAMS.notes(doc)
    local out = {}
    local arr = TEAMS.worms(doc)
    local count = TEAMS.memberCount()
    if count then
      for _, l in ipairs(TEAMS.preview(doc)) do out[#out + 1] = l end
    else
      -- offline every count is known: say what the match really starts with
      local plan = TEAMS.plan(doc)
      if plan then
        out[#out + 1] = string.format("The teams start with %s worms, %d in all%s.", table.concat(plan.counts, ", "), plan.total,
          plan.clamped and (" (you asked for " .. table.concat(plan.requested, ", ") .. ")") or "")
      end
    end
    for _, l in ipairs(ST.ROSTER and ST.ROSTER.notes(doc) or {}) do out[#out + 1] = l end
    if count and TEAMS.hasWorms(doc) and anyLobby(arr, count and U.clamp(count, 1, MAXT) or MAXT) then
      out[#out + 1] = string.format("A team with the lobby's own count is counted as %d worms, the most it can bring.", TEAMS.LOBBY_WORST)
    end
    local cap = (type(doc.teams) == "table" and doc.teams.slots == 32 and TEAMS.cap32()) and 32 or 16
    out[#out + 1] = string.format("The game holds up to %d worms; more than that is cut down, the largest team first.", cap)
    if count and type(doc.teams) == "table" and doc.teams.slots == 32 then
      out[#out + 1] = "Players on Melange 0.19 or older can't start this match."
    end
    if count then out[#out + 1] = "Online, the game decides who is first, second and so on when the match starts." end
    return out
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
