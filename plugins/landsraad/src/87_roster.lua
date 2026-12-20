-- roster (87_roster): who plays besides the people (Melange 0.21): computer-played teams, phones, the sides teams play on, the
-- host's caps, seat takeover, and the requests other players send. On a core without the AI-team layer (0.19, 0.20)
-- ROSTER.visible() is false. This file is the calculations and the edits; the line-up (91_home) and the page of one team
-- (92_team) draw them. The player reads "computer player"; "Mentat" is the mod that plays them and the word of this code.
--
-- The document's `teams` gets four more members, each written only when needed (a document without them hashes as before):
--   ai        the Mentats: {name, level, persona, seed, worms, owner?, side?}. They start after the players' teams.
--   sides     only when a player's team shares a side with another team: lists of player keys ("ST:dbba0"; offline the
--             team numbers 1..4). A side's number is its place in the list; a side of Mentats only comes after them.
--   max       8, only with more than 4 teams
--   takeover  only when the host switches it on
-- A team alone on its side carries no side at all.
--
-- A Phone player is an ai entry of the persona `companion` (Mentat plays its turns from a phone on the owner's PC): level 1
-- (only what plays when the phone does not answer), never picked by Random, and it comes with a 120 s turn.
--
-- Requests. A player who is not the host publishes what it asks for as this plugin's lobby presence (wum.peer, at most 256
-- bytes): {ai = {{id, level, persona, worms, withMe (0 or 1)}, ...}}. The host publishes {c = {Mentats per player, teams
-- in all}, d = {<key without "ST:"> = "12a13d"}}: its caps, and its answers (a approved, d denied) by request id. The player
-- takes an answered request back, and the host then forgets the answer. Nothing of this touches the match: an approved
-- Mentat is an entry of the host's document, which every player agrees to as usual.
do
  local R = {}
  ST.ROSTER = R
  local TEAMS = ST.TEAMS

  local BRAIN = "mentat"
  local MAX_SIDES, MAX_HUMANS = 4, 4
  local MAX_NAME, MAX_SEED = 31, 16777216      -- core: a name's bytes, seeds below 2^24
  local DEF_WORMS, DEF_LEVEL = 4, 3
  local MAX_ASKS = 4                           -- requests one player may have open (the 256 bytes)
  local PRESENCE_MAX = 256
  local PHONE, PHONE_LEVEL, PHONE_TURN = "companion", 1, 120000

  ---------------------------------------------------------------- what this machine can do

  local function regTeams()
    local r = ST.registry()
    local t = r and r.teams
    return type(t) == "table" and t or nil
  end

  -- true on a core whose AI-team layer is in place (Melange 0.21)
  function R.visible()
    local t = regTeams()
    return t ~= nil and t.aiReady == true
  end

  -- The catalogue of the brain mod ({mod, version, levels, personas}), or nil when Mentat is not enabled here.
  function R.brain()
    local r = ST.registry()
    for _, c in ipairs(r and type(r.ai) == "table" and r.ai or {}) do
      if c.mod == BRAIN then return c end
    end
    return nil
  end

  function R.ready() return R.visible() and R.brain() ~= nil end

  -- The teams a match can have here: 8 with the core's 8-team layer, else 4.
  function R.maxTeams()
    local t = regTeams()
    local n = t and U.num(t.maxTeams) or 4
    return R.visible() and U.clamp(math.floor(n), 4, 8) or 4
  end

  function R.has(t)
    return type(t) == "table" and (t.ai ~= nil or t.sides ~= nil or t.max ~= nil or t.takeover ~= nil)
  end

  -- The Mentats of a document ({} when none or when this core has no AI teams). That is the live array, unless seats had
  -- to be left out: then a second value maps each place in the list to its index in teams.ai, which the edits take.
  function R.ai(doc)
    local t = type(doc) == "table" and doc.teams
    if not R.visible() or type(t) ~= "table" or type(t.ai) ~= "table" then return {} end
    -- A `seat` entry (Melange puts one in the lobby's published rules for a player on their phone) plays that player's own
    -- team: it is no Mentat of the roster. Drafts have none, so there the live array comes back.
    for _, a in ipairs(t.ai) do
      if a.seat then
        local out, at = {}, {}
        for i, x in ipairs(t.ai) do
          if not x.seat then
            out[#out + 1], at[#out + 1] = x, i
          end
        end
        return out, at
      end
    end
    return t.ai
  end

  ---------------------------------------------------------------- settings of this machine

  local function sget(k)
    local ok, v = pcall(wum.storage.get, k)
    if ok then return v end
  end

  local function setting(k, def, lo, hi)
    local v = U.num(sget(k))
    return v and U.clamp(math.floor(v), lo, hi) or def
  end

  -- The players' teams of an offline match: the game's set-up screens are not readable from here, so the player says it.
  function R.offlineHumans() return setting("roster.humans", 2, 1, MAX_HUMANS) end
  -- The host's caps: Mentats per player (2 by default), and teams in all (what the core holds by default).
  function R.perPlayer() return setting("roster.per", 2, 0, 7) end
  function R.total() return math.min(setting("roster.total", 8, 2, 8), R.maxTeams()) end

  -- The names of the people on this PC, {["2"] = "Sam"}; the first one is the player.
  function R.names()
    local t = sget("roster.names")
    return type(t) == "table" and t or {}
  end
  function R.defaultName(i, name)
    if type(name) == "string" and name ~= "" then return name end
    return i == 1 and "You" or ("Player " .. i)
  end
  function R.setNames(t)
    local out = {}
    for k, v in pairs(type(t) == "table" and t or {}) do
      if type(v) == "string" then out[tostring(k)] = U.trim(v, 24) end
    end
    pcall(wum.storage.set, "roster.names", next(out) ~= nil and out or nil)
  end
  function R.setName(i, name)
    local t = U.copy(R.names())
    name = U.trim(name, 24)
    t[tostring(i)] = name ~= "" and name or nil
    R.setNames(t)
  end

  -- Writes the number of people and nothing else (Undo, and the edits below that fix the document themselves).
  function R.keepHumans(n) pcall(wum.storage.set, "roster.humans", U.clamp(n, 1, MAX_HUMANS)) end

  local settings = {}
  function R.set(k, v)
    pcall(wum.storage.set, "roster." .. k, v)
    if settings[k] then settings[k]() end
  end
  settings.humans = function() TEAMS.recheck() end

  ---------------------------------------------------------------- the players

  local function lobbyState()
    if type(wum.lobby) ~= "table" or type(wum.lobby.state) ~= "function" then return nil end
    local ok, st = pcall(wum.lobby.state)
    return ok and type(st) == "table" and type(st.members) == "table" and st or nil
  end

  -- A player's key in the game's start data: "ST:" and the low 32 bits of the Steam id in hex.
  function R.keyOf(id)
    local n = math.tointeger(tonumber(id))
    return n and string.format("ST:%x", n & 0xffffffff) or nil
  end

  -- The players' teams as {{ref, name, me, host, id}}, and whether this is a lobby. ref: the player key in a lobby, the
  -- team number offline.
  function R.humans()
    local st = lobbyState()
    local out = {}
    if st then
      for _, m in ipairs(st.members) do
        local key = R.keyOf(m.id)
        if key and #out < MAX_HUMANS then
          local name = type(m.name) == "string" and U.trim(m.name, 24) or ""
          out[#out + 1] = {ref = key, name = name ~= "" and name or key, me = m.me == true, host = m.host == true, id = tostring(m.id)}
        end
      end
      return out, true
    end
    local names = R.names()
    for i = 1, R.offlineHumans() do out[i] = {ref = i, name = R.defaultName(i, names[tostring(i)]), me = i == 1} end
    return out, false
  end

  function R.myKey()
    for _, h in ipairs((R.humans())) do
      if h.me then return h.ref end
    end
    return nil
  end

  function R.nameOf(ref)
    for _, h in ipairs((R.humans())) do
      if h.ref == ref then return h.name end
    end
    if type(ref) == "number" then return R.defaultName(ref, R.names()[tostring(ref)]) end
    return tostring(ref)
  end

  ---------------------------------------------------------------- random picks (the host's own; the document is concrete)

  local rng = nil

  -- A number in 0..n-1. Seeded once from the clock; the seed is logged so a run can be repeated (R.seedRng).
  function R.seedRng(seed)
    rng = math.floor(seed) % 2147483647
    if rng < 1 then rng = 1 end
    U.log("info", "roster", "random seed", rng)
  end

  local function rand(n)
    if not rng then R.seedRng((os and os.time and os.time() or 0) * 1000 + U.now()) end
    rng = rng * 48271 % 2147483647
    return rng % n
  end

  ---------------------------------------------------------------- the catalogue

  -- How good a computer player is, in words (the phone's own set-up says Easy, Medium and Hard for 1, 3 and 5 too).
  local LEVELS = {"Easy", "Easy +", "Medium", "Medium +", "Hard", "Expert"}
  -- The best a computer player can be set to. Expert (6) is held back until it plays better than Hard: nothing offers it, and
  -- a request, a proposal or a saved match that asks for it gets Hard. A phone's team is not held to it.
  R.TOP = 5

  function R.levels()
    local out = {}
    local b = R.brain()
    for _, l in ipairs(b and b.levels or {}) do
      if l.level <= R.TOP then out[#out + 1] = {level = l.level, label = LEVELS[l.level] or l.label or tostring(l.level)} end
    end
    return out
  end

  function R.levelText(n) return LEVELS[n] or tostring(n) end

  local function persona(id)
    local b = R.brain()
    for _, p in ipairs(b and b.personas or {}) do
      if p.id == id then return p end
    end
    return nil
  end

  -- The personas a player may pick, Random last.
  function R.personas()
    local out = {}
    local b = R.brain()
    for _, p in ipairs(b and b.personas or {}) do
      if not p.hidden and p.id ~= "random" and p.id ~= PHONE then out[#out + 1] = {id = p.id, label = p.label or p.id} end
    end
    out[#out + 1] = {id = "random", label = "Surprise me"}
    return out
  end

  function R.personaText(id)
    if id == "random" then return "Surprise me" end
    local p = persona(id)
    return p and p.label or tostring(id)
  end

  local function listedPersona(id)
    for _, p in ipairs(R.personas()) do
      if p.id == id then return true end
    end
    return false
  end

  ---------------------------------------------------------------- the Phone player

  function R.isPhone(a) return type(a) == "table" and a.persona == PHONE end

  -- true when the Mentat plugin here can play a team from a phone
  function R.phoneReady() return R.ready() and persona(PHONE) ~= nil end

  local function phones(doc)
    local out = {}
    for _, a in ipairs(R.ai(doc)) do if R.isPhone(a) then out[#out + 1] = a end end
    return out
  end

  -- "Play my own team from my phone": the index of the entry that stands for the first of the players' teams of a local game
  -- (`seat` without an owner: it adds no team), or nil.
  function R.ownSeat(doc)
    local t = type(doc) == "table" and doc.teams
    for i, a in ipairs(type(t) == "table" and type(t.ai) == "table" and t.ai or {}) do
      if a.seat and a.owner == nil and R.isPhone(a) then return i end
    end
    return nil
  end

  local function hasPhone(doc) return R.ownSeat(doc) ~= nil or #phones(doc) > 0 end

  -- The mode's one clock per team for the whole match, in ms, or nil: it runs while a phone's player plans.
  local CLOCK = "teamClockMs"
  function R.teamClock(doc)
    local m = type(doc) == "table" and ST.mode(doc.mode)
    local s = nil
    for _, d in ipairs(m and m.settings or {}) do if d.key == CLOCK then s = d end end
    if not s then return nil end
    local own = type(doc.mods) == "table" and type(doc.mods[m.mod]) == "table" and doc.mods[m.mod][CLOCK]
    local v = U.num(own) or U.num(s.default)
    return v and v > 0 and v or nil, m.title or "This match", s, m.mod
  end

  local function phoneName(ai)
    local used = {}
    for _, a in ipairs(ai or {}) do used[a.name] = true end
    local name, i = "Phone", 1
    while used[name] do
      i = i + 1
      name = "Phone " .. i
    end
    return name
  end

  local function seconds(ms) return string.format("%d s", math.floor(ms / 1000 + 0.5)) end

  local function turnOf(doc)
    local ok, r = ST.call("resolve", doc)
    return ok and type(r) == "table" and type(r.scheme) == "table" and r.scheme.TurnTime or nil
  end

  -- Gives the document nd the turn a Phone player needs. Returns what to tell the player, or nil when nothing changed.
  function R.phoneTurn(nd)
    if not hasPhone(nd) then return nil end
    local m = ST.mode(nd.mode)
    local locked = m and type(m.lock) == "table" and m.lock.TurnTime
    if locked then
      if locked >= PHONE_TURN then return nil end
      return string.format("This match fixes the turn time at %s, so somebody on a phone has less time than the usual %s.",
        seconds(locked), seconds(PHONE_TURN))
    end
    local was = type(nd.scheme) == "table" and nd.scheme.TurnTime or turnOf(nd)
    if was == PHONE_TURN then return nil end
    nd.scheme = type(nd.scheme) == "table" and nd.scheme or {}
    if turnOf({format = nd.format, mode = nd.mode}) == PHONE_TURN then nd.scheme.TurnTime = nil else nd.scheme.TurnTime = PHONE_TURN end
    if next(nd.scheme) == nil then nd.scheme = nil end
    return string.format("Turn time is now %s%s, so there is time to play on the phone.", seconds(PHONE_TURN),
      was and (" (it was " .. seconds(was) .. ")") or "")
  end

  local function tellTurn(text)
    if text then U.emit("toast", {id = "phone-turn", kind = "info", life = 9000, text = text}) end
  end

  -- Random becomes one of the listed personas, one no other Mentat of the roster has while there is one.
  local function resolvePersona(id, ai)
    if id ~= "random" then return id end
    local used, free, all = {}, {}, {}
    for _, a in ipairs(ai or {}) do used[a.persona] = true end
    for _, p in ipairs(R.personas()) do
      if p.id ~= "random" then
        all[#all + 1] = p.id
        if not used[p.id] then free[#free + 1] = p.id end
      end
    end
    local list = #free > 0 and free or all
    return list[rand(math.max(1, #list)) + 1]
  end

  -- A team name of the persona's pool that the roster does not use yet (and not `but`).
  local function pickName(id, ai, but)
    local used, free = {}, {}
    for _, a in ipairs(ai or {}) do used[a.name] = true end
    if but then used[but] = true end
    local p = persona(id)
    for _, n in ipairs(p and p.teamNames or {}) do
      if not used[n] and #n >= 1 and #n <= MAX_NAME then free[#free + 1] = n end
    end
    if #free > 0 then return free[rand(#free) + 1] end
    local i = 1
    while used["Computer " .. i] do i = i + 1 end
    return "Computer " .. i
  end

  -- A complete roster entry from a request or a click: {level, persona, worms, owner, name}.
  function R.entry(spec, ai)
    if spec.persona == PHONE then
      local name = type(spec.name) == "string" and U.trim(spec.name) or ""
      if name == "" or #name > MAX_NAME then name = phoneName(ai) end
      return {name = name, level = PHONE_LEVEL, persona = PHONE, seed = rand(MAX_SEED),
        worms = U.clamp(math.floor(U.num(spec.worms) or DEF_WORMS), 1, 8), owner = spec.owner}
    end
    local pid = resolvePersona(listedPersona(spec.persona) and spec.persona or "random", ai)
    local name = type(spec.name) == "string" and U.trim(spec.name) or ""
    if name == "" or #name > MAX_NAME then name = pickName(pid, ai) end
    return {name = name, level = U.clamp(math.floor(U.num(spec.level) or DEF_LEVEL), 1, R.TOP), persona = pid, seed = rand(MAX_SEED),
      worms = U.clamp(math.floor(U.num(spec.worms) or DEF_WORMS), 1, 8), owner = spec.owner}
  end

  ---------------------------------------------------------------- sides

  -- The teams of a member in start order: {human = ref | nil, ai = index | nil, side = label | nil}.
  local function loadSides(t, humans)
    local sideOf, teams = {}, {}
    for s, list in ipairs(type(t.sides) == "table" and t.sides or {}) do
      for _, ref in ipairs(type(list) == "table" and list or {}) do sideOf[ref] = s end
    end
    for _, h in ipairs(humans) do teams[#teams + 1] = {human = h.ref, side = sideOf[h.ref]} end
    for i, a in ipairs(t.ai or {}) do
      if not a.seat then teams[#teams + 1] = {ai = i, side = a.side} end
    end
    return teams
  end

  -- The sides of a team list: {{side = label | nil, teams = {...}}} in start order.
  local function sidesOf(teams)
    local out, at = {}, {}
    for _, x in ipairs(teams) do
      local g = x.side and at[x.side]
      if not g then
        g = {side = x.side, teams = {}}
        out[#out + 1] = g
        if x.side then at[x.side] = g end
      end
      g.teams[#g.teams + 1] = x
    end
    return out
  end

  -- Writes the team list back as sides and ai[].side: only sides of two teams or more, those with players first.
  local function storeSides(t, teams)
    local withHuman, mentats = {}, {}
    for _, x in ipairs(teams) do if x.ai then t.ai[x.ai].side = nil end end
    for _, g in ipairs(sidesOf(teams)) do
      if #g.teams > 1 then
        local human = false
        for _, x in ipairs(g.teams) do human = human or x.human ~= nil end
        local list = human and withHuman or mentats
        list[#list + 1] = g
      end
    end
    local sides = {}
    local function number(g, n)
      for _, x in ipairs(g.teams) do
        if x.ai then t.ai[x.ai].side = n end
      end
    end
    for n, g in ipairs(withHuman) do
      local refs = {}
      for _, x in ipairs(g.teams) do if x.human then refs[#refs + 1] = x.human end end
      table.sort(refs)
      sides[n] = refs
      number(g, n)
    end
    for i, g in ipairs(mentats) do number(g, #sides + i) end
    t.sides = #sides > 0 and sides or nil
  end

  local function freeLabel(teams)
    local n = 0
    for _, x in ipairs(teams) do n = math.max(n, x.side or 0) end
    return n + 1
  end

  -- a joins b's side
  local function join(teams, a, b)
    if a == b then return end
    if not b.side then b.side = freeLabel(teams) end
    a.side = b.side
  end

  -- More than 4 teams play on at most 4 sides: the last Mentats that stand alone join their owner's team, else the
  -- smallest side.
  local function fitSides(t, teams)
    if #teams <= MAX_SIDES then return end
    for i = #teams, 1, -1 do
      local groups = sidesOf(teams)
      if #groups <= MAX_SIDES then return end
      local x = teams[i]
      if x.ai then
        local own, alone = nil, true
        for _, y in ipairs(teams) do
          if y ~= x and x.side and y.side == x.side then alone = false end
          if y.human ~= nil and y.human == t.ai[x.ai].owner then own = y end
        end
        if alone then
          local best = nil
          for _, g in ipairs(groups) do
            if g.teams[1] ~= x and (not best or #g.teams < #best.teams) then best = g end
          end
          local to = own or (best and best.teams[1])
          if to then
            x.side = nil
            join(teams, x, to)
          end
        end
      end
    end
  end

  -- The teams and the sides of a document as it would start now.
  function R.teams(doc)
    local t = type(doc) == "table" and type(doc.teams) == "table" and doc.teams or {}
    local teams = loadSides(t, (R.humans()))
    return teams, sidesOf(teams)
  end

  local function teamName(x, t)
    if x.human ~= nil then return R.nameOf(x.human) end
    return tostring(t.ai[x.ai].name)
  end

  ---------------------------------------------------------------- the member, kept right

  -- Makes the roster members of a teams table right for the players of now: sides without players who left, at most 4
  -- sides, `max` only past 4 teams. Called for every write of the `teams` member; a table without a roster is left alone.
  function R.tidy(t)
    if not R.has(t) then return t end
    if type(t.ai) ~= "table" or #t.ai == 0 then t.ai = nil end
    for _, a in ipairs(t.ai or {}) do
      if not R.isPhone(a) and (U.num(a.level) or 0) > R.TOP then a.level = R.TOP end
    end
    local humans = R.humans()
    local teams = loadSides(t, humans)
    fitSides(t, teams)
    if t.ai or t.sides then storeSides(t, teams) end
    t.max = (t.ai and #teams > 4 and R.maxTeams() >= 8) and 8 or nil
    if type(t.takeover) == "table" and t.takeover.on ~= true then t.takeover = nil end
    return t
  end

  -- Every Mentat's owner: in a lobby a member (one whose owner left, or that was made offline, goes to the host), offline
  -- nobody. A Phone player stays its player's, in a lobby and out of one (the draft is often set up before the lobby is):
  -- it is their phone, so it waits for them (the core holds an online start until they are in the lobby, and offline the
  -- owner is not looked at). Returns the names of those that moved because their owner left.
  -- "Play my own team from my phone" is for local games: in a lobby that goes by who joined from a phone.
  function R.adopt(t)
    local moved = {}
    if type(t) ~= "table" or type(t.ai) ~= "table" then return moved end
    local humans, online = R.humans()
    local seat = online and R.ownSeat{teams = t}
    if seat then table.remove(t.ai, seat) end
    local here = {}
    for _, h in ipairs(humans) do here[h.ref] = true end
    local mine = online and R.myKey() or nil
    for _, a in ipairs(t.ai) do
      if not online then
        if not R.isPhone(a) then a.owner = nil end
      elseif mine and not (a.owner and (here[a.owner] or R.isPhone(a))) then
        if a.owner then moved[#moved + 1] = a.name end
        a.owner = mine
      end
    end
    return moved
  end

  ---------------------------------------------------------------- edits (the host, or offline)

  local function commit(nd, label, key)
    TEAMS.settle(nd)
    return ST.commit(nd, label, key and ("teams:" .. key) or nil)
  end

  local function begin()
    local nd = U.copy(ST.doc())
    if type(nd.teams) ~= "table" then nd.teams = {spawns = "safe"} end
    return nd, nd.teams
  end

  -- Why one more Mentat of `owner` (a key; nil offline) cannot join, or nil.
  function R.refusal(owner, doc)
    doc = doc or ST.doc()
    if not R.ready() then return "Computer players need the Mentat mod, switched on" end
    local humans, online = R.humans()
    local ai = R.ai(doc)
    if #humans + #ai + 1 > R.total() then
      return string.format("No room for another team: %d is the most here", R.total())
    end
    if online and owner then
      local n = 0
      for _, a in ipairs(ai) do if a.owner == owner then n = n + 1 end end
      if n >= R.perPlayer() then
        return string.format("%s's PC runs %d computer player%s already, the most allowed", R.nameOf(owner), n, n == 1 and "" or "s")
      end
    end
    return nil
  end

  local function refuse(why)
    ST.setStatus("error", why)
    return false, why
  end

  -- An owner picker lists who was in the lobby when it opened: a Phone player would wait for one who has left since.
  local GONE = "That player is no longer in the lobby"
  local function inLobby(humans, ref)
    for _, h in ipairs(humans) do
      if h.ref == ref then return true end
    end
    return false
  end

  -- Adds a Mentat: spec = {level, persona, worms, owner (a key; me by default), withOwner (on its owner's side), name}.
  function R.add(spec)
    if ST.readonly() then return false, "readonly" end
    spec = U.copy(spec or {})
    local humans, online = R.humans()
    if online then spec.owner = spec.owner or R.myKey() else spec.owner = nil end
    local why = R.refusal(spec.owner)
    if spec.persona == PHONE then
      if online and not inLobby(humans, spec.owner) then why = GONE end
      if not R.phoneReady() then why = "Playing from a phone needs a newer Mentat mod, switched on" end
    end
    if why then return refuse(why) end
    local nd, t = begin()
    t.ai = type(t.ai) == "table" and t.ai or {}
    local e = R.entry(spec, t.ai)
    t.ai[#t.ai + 1] = e
    U.log("info", "roster", "add", e.name, "level", e.level, e.persona, "seed", e.seed)
    if spec.withOwner and spec.owner then
      local teams = loadSides(t, (R.humans()))
      for _, x in ipairs(teams) do
        if x.human == spec.owner then
          join(teams, teams[#teams], x)
          break
        end
      end
      storeSides(t, teams)
    end
    -- only a new Phone player: the host may have set another turn time since the last one
    local told = R.isPhone(e) and R.phoneTurn(nd) or nil
    local ok, code = commit(nd, (R.isPhone(e) and "Phone " or "Computer player ") .. e.name)
    if ok then
      tellTurn(told)
      R.added = {name = e.name, at = U.now(), full = #(select(2, R.teams(nd))) < #(R.teams(nd)) and not spec.withOwner}
    end
    return ok, code
  end

  -- Why the player's own team cannot be played from a phone here, or nil.
  function R.ownRefusal()
    if not R.phoneReady() then return "Playing from a phone needs a newer Mentat mod, switched on" end
    local _, online = R.humans()
    if online then return "In a lobby, host or join from the phone to play your own team there" end
    return nil
  end

  -- "Play my own team from my phone", on or off. One phone plays one team, so a Phone player of this PC gives way to it.
  function R.setOwn(on)
    if ST.readonly() then return false, "readonly" end
    local nd, t = begin()
    local was = R.ownSeat(nd)
    if not on then
      if not was then return true end
      table.remove(t.ai, was)
      if #t.ai == 0 then t.ai = nil end
      return commit(nd, "Own team from the phone")
    end
    if was then return true end
    local why = R.ownRefusal()
    if why then return refuse(why) end
    t.ai = type(t.ai) == "table" and t.ai or {}
    local teams = loadSides(t, (R.humans()))
    for i = #t.ai, 1, -1 do
      if R.isPhone(t.ai[i]) and not t.ai[i].owner then
        table.remove(t.ai, i)
        for j = #teams, 1, -1 do
          if teams[j].ai == i then table.remove(teams, j) elseif teams[j].ai and teams[j].ai > i then teams[j].ai = teams[j].ai - 1 end
        end
      end
    end
    storeSides(t, teams)
    local e = R.entry({persona = PHONE}, t.ai)
    e.seat = true
    t.ai[#t.ai + 1] = e
    local told = R.phoneTurn(nd)
    local ok, code = commit(nd, "Own team from the phone")
    if ok then
      tellTurn(told)
    end
    return ok, code
  end

  -- One field of Mentat i. side: {human = ref} or {ai = index} for "with that team", false for a side of its own.
  function R.update(i, field, v)
    if ST.readonly() then return false, "readonly" end
    local nd, t = begin()
    local a = type(t.ai) == "table" and t.ai[i]
    if not a then return false, "no-mentat" end
    -- a Phone player has no level, persona or name to pick, and no Mentat turns into one here
    if R.isPhone(a) and (field == "persona" or field == "level" or field == "name") then return false, "phone" end
    if field == "persona" and v == PHONE then return false, "phone" end
    if field == "persona" then
      local old = persona(a.persona)
      local others = {}
      for j, o in ipairs(t.ai) do if j ~= i then others[#others + 1] = o end end
      a.persona = resolvePersona(v, others)
      -- a name of the old persona's pool gives way to one of the new
      for _, n in ipairs(old and old.teamNames or {}) do
        if n == a.name then
          a.name = pickName(a.persona, others)
          break
        end
      end
    elseif field == "name" then
      a.name = pickName(a.persona, t.ai, a.name)
    elseif field == "owner" then
      if v == a.owner then return true end
      local humans, online = R.humans()
      if online and not inLobby(humans, v) then return refuse(GONE) end
      local n = 0
      for _, o in ipairs(t.ai) do if o.owner == v then n = n + 1 end end
      if n >= R.perPlayer() then
        return refuse(string.format("%s's PC runs %d computer player%s already, the most allowed", R.nameOf(v), n, n == 1 and "" or "s"))
      end
      a.owner = v
    elseif field == "level" then a.level = U.clamp(math.floor(v), 1, R.TOP)
    elseif field == "worms" then a.worms = U.clamp(math.floor(v), 1, 8)
    else return false, "field" end
    return commit(nd, "Computer player " .. a.name, "m" .. i .. "." .. field)
  end

  function R.remove(i)
    if ST.readonly() then return false, "readonly" end
    local nd, t = begin()
    if not (type(t.ai) == "table" and t.ai[i]) then return false, "no-mentat" end
    local gone = table.remove(t.ai, i)
    if #t.ai == 0 then t.ai = nil end
    return commit(nd, gone.name .. " taken out")
  end

  -- Takes everything of the roster out (Mentats, sides, takeover).
  function R.clear()
    if ST.readonly() then return false, "readonly" end
    local nd, t = begin()
    t.ai, t.sides, t.max, t.takeover = nil, nil, nil, nil   -- the phone's teams too: without Mentat nothing plays them
    return commit(nd, "Computer players taken out")
  end

  -- Puts a team on a side: who = {human = ref} or {ai = index}; with = another such team, or false for a side of its own.
  function R.setSide(who, with)
    if ST.readonly() then return false, "readonly" end
    local nd, t = begin()
    t.ai = type(t.ai) == "table" and t.ai or {}
    local teams = loadSides(t, (R.humans()))
    local function find(w)
      for _, x in ipairs(teams) do
        if (w.human ~= nil and x.human == w.human) or (w.ai and x.ai == w.ai) then return x end
      end
    end
    local a, b = find(who), with and find(with) or nil
    if not a or (with and not b) then return false, "no-team" end
    a.side = nil
    if b then join(teams, a, b) end
    if #teams > MAX_SIDES and #sidesOf(teams) > MAX_SIDES then
      return refuse("There are four sides at most: with more teams than that, some have to play together")
    end
    if #sidesOf(teams) < 2 then return refuse("Then everybody would be on one side: a match needs two") end
    storeSides(t, teams)
    if #t.ai == 0 then t.ai = nil end
    return commit(nd, "Sides", "sides")
  end

  function R.takeover(doc)
    local t = type(doc) == "table" and doc.teams
    return type(t) == "table" and type(t.takeover) == "table" and t.takeover.on == true
  end

  function R.setTakeover(on)
    if ST.readonly() then return false, "readonly" end
    if on and not R.ready() then return refuse("This needs the Mentat mod, switched on") end
    local nd, t = begin()
    t.takeover = on and {on = true, level = 3, afkTurns = 2} or nil
    return commit(nd, "Computer takes over")
  end

  -- Another mode, a reset or a preset brings its own turn time: a Phone player keeps theirs. No undo step of its own.
  -- A turn time that the player's own changes carry over (a mode switch that keeps them, a saved preset) is left alone.
  U.on("state.changed", function(kind, label)
    if kind ~= "commit" or (label ~= "mode" and label ~= "reset" and label ~= "preset" and label ~= "saved preset") then return end
    local nd = U.copy(ST.doc())
    local own = type(nd.scheme) == "table" and nd.scheme.TurnTime
    if own and (label == "mode" or label == "saved preset") then return end
    local told = R.phoneTurn(nd)
    if not told then return end
    local m = ST.mode(nd.mode)
    if m and type(m.lock) == "table" and m.lock.TurnTime then
      tellTurn(told)
    elseif ST.amend(nd, "Turn time for the phone") then
      tellTurn(told)
    end
  end)

  ---------------------------------------------------------------- requests (Landsraad's lobby presence)

  local ch, tried = nil, false
  local published = nil          -- the JSON text published last
  local asks = {}                -- mine: {id, level, persona, worms, withMe}
  local answers = {}             -- host: member id -> {[request id] = "a" | "d"}
  local told = {}                -- host: the requests a toast has told of ("member id/request id")
  local hostCaps = nil           -- what the host publishes: {per player, teams in all}

  local function channel()
    if ch or tried or not R.visible() then return ch end
    tried = true
    local ok, c, why = pcall(wum.peer.open, {version = 1})
    if ok and c then ch = c else U.log("warn", "roster", "no peer channel:", tostring(ok and why or c)) end
    return ch
  end

  local function int(v, lo, hi)
    return math.type(v) == "integer" and v >= lo and v <= hi and v or nil
  end

  -- The requests in a presence table, checked (another machine wrote it): {{id, level, persona, worms, withMe}}.
  local function parseAsks(p)
    local out, seen = {}, {}
    local list = type(p) == "table" and p.ai
    for i, e in ipairs(type(list) == "table" and list or {}) do
      if i > MAX_ASKS then break end
      if type(e) == "table" then
        local id, level, worms = int(e[1], 1, 999), int(e[2], 1, 6), int(e[4], 1, 8)
        if id and level and worms and not seen[id] and listedPersona(e[3]) then
          seen[id] = true
          out[#out + 1] = {id = id, level = math.min(level, R.TOP), persona = e[3], worms = worms, withMe = e[5] == 1}
        end
      end
    end
    return out
  end

  function R.askText(a)
    return string.format("%s, %s, %d worm%s, %s", R.levelText(a.level), R.personaText(a.persona), a.worms, a.worms == 1 and "" or "s",
      a.withMe and "on their side" or "on its own side")
  end

  -- The host's list of what waits for an answer: {{member = {id, name, ref}, id, level, persona, worms, withMe}}.
  function R.pending()
    local out = {}
    if not (ch and LOBBY.isOwner()) then return out end
    for _, h in ipairs((R.humans())) do
      if not h.me then
        local ok, p = pcall(ch.presence, ch, h.id)
        for _, a in ipairs(ok and parseAsks(p) or {}) do
          if not (answers[h.id] and answers[h.id][a.id]) then
            a.member = h
            out[#out + 1] = a
          end
        end
      end
    end
    return out
  end

  local function publish()
    local t
    if LOBBY.isOwner() then
      t = {c = {R.perPlayer(), R.total()}}
      for _, h in ipairs((R.humans())) do
        local list = {}
        for id, v in pairs(answers[h.id] or {}) do list[#list + 1] = string.format("%d%s", id, v) end
        table.sort(list)
        if #list > 0 then
          t.d = t.d or {}
          t.d[h.ref:sub(4)] = table.concat(list)
        end
      end
    elseif LOBBY.isPeer() and #asks > 0 then
      t = {ai = {}}
      for i, a in ipairs(asks) do t.ai[i] = {a.id, a.level, a.persona, a.worms, a.withMe and 1 or 0} end
    end
    local text = t and wum.json.encode(t) or ""
    if text == published then return true end
    if #text > PRESENCE_MAX then return false end
    local ok, done = pcall(ch.setPresence, ch, t)
    if ok and done ~= false then
      published = text
      return true
    end
    return false
  end

  local function answer(req, v)
    local m = answers[req.member.id] or {}
    answers[req.member.id] = m
    m[req.id] = v
    publish()
  end

  -- The limits that count here, teams in all and computer players each: the player's own, for a guest the host's (nil: not told).
  function R.limits()
    if not ST.readonly() then return R.total(), R.perPlayer() end
    if hostCaps then return hostCaps[2], hostCaps[1] end
    return nil
  end

  -- The host's answer to a pending request. Approving adds the Mentat (Random is resolved now), under the caps.
  function R.approve(req)
    if not LOBBY.isOwner() then return false, "not-host" end
    local ok, why = R.add{level = req.level, persona = req.persona, worms = req.worms, owner = req.member.ref, withOwner = req.withMe}
    if ok then
      U.log("info", "roster", "approved", req.member.ref, R.askText(req))
      answer(req, "a")
    end
    return ok, why
  end

  function R.deny(req)
    if not LOBBY.isOwner() then return false, "not-host" end
    U.log("info", "roster", "denied", req.member.ref, R.askText(req))
    answer(req, "d")
    return true
  end

  -- What I ask the host for.
  function R.asks() return asks end

  -- Why I cannot ask for one more now, or nil.
  function R.askRefusal()
    if not R.ready() then return "Computer players need the Mentat mod, switched on" end
    if not LOBBY.isPeer() then return "You are the host: add one yourself" end
    if not channel() then return "Asking is not possible here: Melange's link between players is off" end
    if not hostCaps then return "The host's Landsraad can't take requests" end
    if not R.myKey() then return "You are not in the lobby yet" end
    local doc, mine = LOBBY.doc(), #asks
    local ai = R.ai(doc)
    for _, a in ipairs(ai) do if a.owner == R.myKey() then mine = mine + 1 end end
    if mine >= hostCaps[1] then return string.format("The host allows %d computer player%s each", hostCaps[1], hostCaps[1] == 1 and "" or "s") end
    if #(R.humans()) + #ai + #asks + 1 > hostCaps[2] then return string.format("The host allows %d teams in all", hostCaps[2]) end
    if #asks >= MAX_ASKS then return "You already have " .. MAX_ASKS .. " questions waiting" end
    return nil
  end

  function R.ask(spec)
    local why = R.askRefusal()
    if why then return refuse(why) end
    local id = (setting("roster.ask", 0, 0, 999) % 999) + 1
    pcall(wum.storage.set, "roster.ask", id)
    asks[#asks + 1] = {id = id, level = math.min(int(spec.level, 1, 6) or DEF_LEVEL, R.TOP), persona = listedPersona(spec.persona) and spec.persona or "random",
      worms = int(spec.worms, 1, 8) or DEF_WORMS, withMe = spec.withMe == true}
    if not publish() then
      table.remove(asks)
      publish()
      return refuse("The request could not be sent")
    end
    U.log("info", "roster", "asked", R.askText(asks[#asks]))
    return true
  end

  function R.withdraw(id)
    for i, a in ipairs(asks) do
      if a.id == id then
        table.remove(asks, i)
        publish()
        return true
      end
    end
    return false
  end

  local function pollHost()
    for id, m in pairs(answers) do
      local ok, p = pcall(ch.presence, ch, id)
      local live = {}
      for _, a in ipairs(ok and parseAsks(p) or {}) do live[a.id] = true end
      for rid in pairs(m) do if not live[rid] then m[rid] = nil end end
      if next(m) == nil then answers[id] = nil end
    end
    local waiting = {}
    for _, req in ipairs(R.pending()) do
      local k = req.member.id .. "/" .. req.id
      waiting[k] = true
      if not told[k] then
        U.emit("toast", {id = "mentat-request", text = req.member.name .. " would like a computer player: " .. R.askText(req), kind = "info",
          life = 10000, actions = {{"Show", function()
            SHELL.setOpen(true)
            SHELL.selectTab("teams")
          end}}})
      end
    end
    told = waiting
  end

  local function pollPeer()
    local p = nil
    for _, h in ipairs((R.humans())) do
      if h.host then
        local ok, v = pcall(ch.presence, ch, h.id)
        p = ok and type(v) == "table" and v or nil
      end
    end
    local c = p and type(p.c) == "table" and p.c or nil
    hostCaps = c and int(c[1], 0, 8) and int(c[2], 2, 8) and {c[1], c[2]} or nil
    local key = R.myKey()
    local d = key and p and type(p.d) == "table" and p.d[key:sub(4)]
    if type(d) ~= "string" then return end
    for id, v in d:gmatch("(%d+)([ad])") do
      for _, a in ipairs(asks) do
        if a.id == tonumber(id) then
          U.emit("toast", {id = "mentat-answer", kind = "info", life = 8000,
            text = (v == "a" and "The host added your computer player: " or "The host said no to your computer player: ") .. R.askText(a)})
          R.withdraw(a.id)
          break
        end
      end
    end
  end

  function R.poll()
    if not LOBBY.inLobby() then
      hostCaps = nil
      return
    end
    if not channel() then return end
    if LOBBY.isOwner() then
      if #asks > 0 then asks = {} end
      pollHost()
    else
      answers, told = {}, {}
      pollPeer()
    end
    publish()
  end

  local function forget()
    asks, answers, told, hostCaps = {}, {}, {}, nil
    if ch and published and published ~= "" then
      pcall(ch.setPresence, ch, nil)
    end
    published = nil
  end

  ---------------------------------------------------------------- a local game with a phone

  -- The teams the last local match got from the game's own set-up (learned when it starts; the set-up screens cannot be
  -- read), when that is not what "Players' teams" says. nil: not known, or it fits.
  local brought = nil
  function R.mismatch() return brought ~= R.offlineHumans() and brought or nil end

  function R.mismatchText()
    local n = R.mismatch()
    if not n then return nil end
    return string.format("Your last local match had %s from the game's own menu, but there %s here. Set the same number in both%s.",
      n == 1 and "one person's team" or (n .. " people's teams"), R.offlineHumans() == 1 and "is one person" or ("are " .. R.offlineHumans() .. " people"),
      ST.PLAY and ST.PLAY.canStartHere() and ", or press Start match here" or "")
  end

  local inMatch = false
  function R.watchLocal()
    local now = LOBBY.inMatch()
    if not now then
      inMatch = false
      return
    end
    if inMatch or LOBBY.inLobby() then return end
    local ok, m, _, source = ST.call("match")
    if not ok or type(m) ~= "table" or source ~= "draft" then
      inMatch = true
      return
    end
    local okT, teams = pcall(wum.game.teams)
    if not okT or type(teams) ~= "table" or #teams == 0 then return end   -- still loading: asked again
    inMatch = true
    if not R.has(m.teams) then return end
    local n = #teams - #R.ai(m)
    if n < 1 then return end
    brought = n
    local text = hasPhone(m) and R.mismatchText()
    if text then U.emit("toast", {id = "phone-teams", kind = "info", life = 10000, text = text}) end
  end
  wum.timers.every(0.5, U.guard("roster.local", R.watchLocal))

  U.on("lobby.left", function()
    forget()
    TEAMS.offlineCheck()
  end)
  U.on("lobby.entered", forget)
  wum.timers.every(0.5, U.guard("roster.poll", R.poll))

  ---------------------------------------------------------------- texts

  -- "Turns go round the sides ..." when the sides are not the same size; nil otherwise.
  function R.turnShare(doc)
    local teams, groups = R.teams(doc)
    if #groups < 2 then return nil end
    local lo, hi = 99, 0
    for _, g in ipairs(groups) do lo, hi = math.min(lo, #g.teams), math.max(hi, #g.teams) end
    if hi == lo then return nil end
    local n, parts, seen = #groups, {}, {}
    for _, g in ipairs(groups) do
      local k = #g.teams
      if not seen[k] then
        seen[k] = true
        parts[#parts + 1] = {k, k == 1 and string.format("a team on its own plays 1 turn in %d", n)
          or string.format("each of %d that play together 1 in %d", k, n * k)}
      end
    end
    table.sort(parts, function(a, b) return a[1] < b[1] end)
    local out = {}
    for i, p in ipairs(parts) do out[i] = p[2] end
    return string.format("Sides take turns, %d of them: %s.", n, table.concat(out, ", "))
  end

  -- "With 2 teams + 2 Mentats: 8/8 + 4/4 - 24 worms ...": the core's own plan, n players' teams then the Mentats.
  function R.previewLine(doc, n)
    local t = doc.teams
    local ai = R.ai(doc)
    local p = #phones(doc)
    local head = string.format("With %d team%s", n, n == 1 and "" or "s")
    if #ai > p then head = head .. string.format(" + %d computer player%s", #ai - p, #ai - p == 1 and "" or "s") end
    if p > 0 then head = head .. string.format(" + %d on a phone", p) end
    head = head .. ": "
    local arr = TEAMS.worms(doc)
    local lobby, w6 = false, TEAMS.LOBBY_WORST
    for i = 1, n do lobby = lobby or arr[i] == 0 end
    local ok, plan = pcall(wum.rules.teamPlan, t, n, lobby and {w6, w6, w6, w6} or nil)
    if not ok or type(plan) ~= "table" then
      return head .. string.format("too many. A match here holds %d teams: take one out.", R.maxTeams())
    end
    local got, asked = {{}, {}}, {{}, {}}
    for i = 1, n + #ai do
      local part = i <= n and 1 or 2
      local own = i <= n and arr[i] == 0
      got[part][#got[part] + 1] = (own and not plan.clamped) and "lobby" or tostring(plan.counts[i])
      asked[part][#asked[part] + 1] = own and "lobby" or tostring(plan.requested[i])
    end
    local function line(x) return table.concat(x[1], "/") .. " + " .. table.concat(x[2], "/") end
    if plan.clamped then
      return head .. string.format("%s (asked %s) - the game holds %d worms.", line(got), line(asked), plan.cap or 16)
    end
    return head .. string.format("%s (%s%d worms).", line(got), lobby and "up to " or "", plan.total)
  end

  -- The notes under the preview: the turn share, the per-team maps, and why the start is held.
  function R.notes(doc)
    local out = {}
    local t = type(doc) == "table" and doc.teams
    if not (R.visible() and R.has(t)) then return out end
    local clock, mode = R.teamClock(doc)
    if clock and hasPhone(doc) then
      out[#out + 1] = string.format("%s gives each team %s for the whole match, and that runs on while somebody plans on a phone.",
        mode, ST.seconds(clock))
    end
    if not LOBBY.inLobby() then out[#out + 1] = R.mismatchText() end
    if R.ownSeat(doc) then
      out[#out + 1] = "You play from your phone. On this PC, open Connect phone in Melange and scan the code."
      if #phones(doc) > 0 then out[#out + 1] = "One phone plays one team: take the other phone out." end
    end
    out[#out + 1] = R.turnShare(doc)
    local teams, groups = R.teams(doc)
    if #teams > 1 and #groups < 2 then out[#out + 1] = "Everybody is on one side: a match needs two." end
    if #teams > R.maxTeams() then
      out[#out + 1] = string.format("%d teams are too many: a match here holds %d. Take one out to start.", #teams, R.maxTeams())
    elseif #teams > 4 then
      out[#out + 1] = "Statue Defend and Fort maps hold 4 teams: with more the match can't be played there."
    end
    local s = LOBBY.state()
    if s.inLobby and s.holding and type(s.why) == "string" and s.why ~= "" then out[#out + 1] = "The game can't start: " .. U.trim(s.why, 140) end
    local owners, seen = {}, {}
    local humans, online = R.humans()
    local here = {}
    for _, h in ipairs(humans) do here[h.ref] = true end
    for _, a in ipairs(phones(doc)) do
      local k = online and a.owner or "here"
      if k ~= "here" and not here[k] then
        out[#out + 1] = tostring(a.name) .. ": waiting for its player to join. Take it out to start without them."
      else
        if not seen[k] then owners[#owners + 1] = k end
        seen[k] = (seen[k] or 0) + 1
      end
    end
    for _, k in ipairs(owners) do
      local where = (k == "here" or k == R.myKey()) and "this PC" or (R.nameOf(k) .. "'s PC")
      out[#out + 1] = "Phone: on " .. where .. ", open Connect phone in Melange and scan the code."
      if seen[k] > 1 then out[#out + 1] = string.format("The %d phone teams on %s share one phone: pass it round.", seen[k], where) end
    end
    if #owners > 0 or R.ownSeat(doc) then
      local turn = ST.fieldState("TurnTime").value
      if turn == PHONE_TURN then
        out[#out + 1] = "Turn time is " .. seconds(PHONE_TURN) .. ", so there is time to play on the phone."
      elseif turn then
        out[#out + 1] = string.format("Turn time is %s. On a phone %s is better.", seconds(turn), seconds(PHONE_TURN))
      end
    end
    if LOBBY.inLobby() and R.has(t) then out[#out + 1] = "Every player needs Melange 0.21" .. ((t.ai or t.takeover) and ", Landsraad 1.3 or later and the Mentat mod." or " or later.") end
    return out
  end

  -- One Mentat in words: "House Varkesh (CPU 3, Fremen, 4 worms)".
  function R.mentatText(a)
    if R.isPhone(a) then
      return string.format("%s (on a phone, %d worm%s)", tostring(a.name), a.worms or 0, a.worms == 1 and "" or "s")
    end
    return string.format("%s (%s, %s, %d worm%s)", tostring(a.name), R.levelText(a.level), R.personaText(a.persona), a.worms or 0,
      a.worms == 1 and "" or "s")
  end

  local FIELD = {name = "name", level = "strength", persona = "character", worms = "worms", side = "side", owner = "player", seed = "seed", brain = "brain"}

  -- The label and the value text of a change of a roster member (30_state asks), or nil for the other team keys.
  function R.changeLabel(key)
    key = tostring(key)
    local n, f = key:match("^ai%.(%d+)%.?(%a*)$")
    if n then return "Computer player " .. n .. (FIELD[f] and (" " .. FIELD[f]) or "") end
    n = key:match("^sides%.(%d+)$")
    if n then return "Side " .. n end
    if key == "max" then return "Team limit" end
    if key == "takeover.on" then return "A computer takes over" end
    if key == "takeover.level" then return "Strength of who takes over" end
    if key == "takeover.afkTurns" then return "Turns until it takes over" end
    return nil
  end

  function R.changeValue(key, v)
    key = tostring(key)
    if v == wum.json.null then v = nil end
    local f = key:match("^ai%.%d+%.(%a+)$")
    if f == "side" then return v and ("Side " .. tostring(v)) or "own" end
    if f == "owner" then return v and R.nameOf(v) or "-" end
    if v == nil then return "-" end
    if f == "level" or key == "takeover.level" then return R.levelText(v) end
    if f == "persona" then return R.personaText(v) end
    if f then return tostring(v) end
    if key:find("^sides%.") then
      if type(v) == "string" then v = wum.json.decode(v) or {v} end
      local names = {}
      for i, ref in ipairs(type(v) == "table" and v or {v}) do names[i] = R.nameOf(ref) end
      return table.concat(names, " + ")
    end
    if type(v) == "boolean" then return v and "On" or "Off" end
    return tostring(v)
  end

  ---------------------------------------------------------------- what the pages ask

  -- Where a team can go: a side of its own, or with any other team. Values are strings ("own", "h:<ref>", "a:<index>").
  local function sideList(doc, who)
    local t = doc.teams or {}
    local teams = R.teams(doc)
    local mine = nil
    for _, x in ipairs(teams) do
      if (who.human ~= nil and x.human == who.human) or (who.ai and x.ai == who.ai) then mine = x end
    end
    local shared = false
    for _, x in ipairs(teams) do shared = shared or (mine and x ~= mine and mine.side ~= nil and x.side == mine.side) end
    local out = {{label = "A side of its own", value = "own", on = not shared}}
    for _, x in ipairs(teams) do
      if x ~= mine then
        out[#out + 1] = {label = "With " .. teamName(x, t), value = x.ai and ("a:" .. x.ai) or ("h:" .. tostring(x.human)),
          on = mine ~= nil and mine.side ~= nil and x.side == mine.side}
      end
    end
    return out
  end

  local function sideTarget(v)
    local k, ref = tostring(v):match("^(%a):(.+)$")
    if k == "a" then return {ai = math.tointeger(tonumber(ref))} end
    if k == "h" then return {human = ref:find("^ST:") and ref or math.tointeger(tonumber(ref))} end
    return false
  end

  -- "With Jamin" / "Side 1 (3 teams)" / "Own side" of a team, as the rows show it.
  local function sideText(doc, who)
    local t = doc.teams or {}
    local teams = R.teams(doc)
    local mine, others = nil, {}
    for _, x in ipairs(teams) do
      if (who.human ~= nil and x.human == who.human) or (who.ai and x.ai == who.ai) then mine = x end
    end
    for _, x in ipairs(teams) do
      if mine and x ~= mine and mine.side and x.side == mine.side then others[#others + 1] = x end
    end
    if #others == 0 then return "Own side" end
    return "With " .. teamName(others[1], t) .. (#others > 1 and (" +" .. (#others - 1)) or "")
  end
  R.sideText = sideText

  R.sideList, R.sideTarget = sideList, sideTarget
  R.PHONE, R.PHONE_TURN, R.MAX_HUMANS = PHONE, PHONE_TURN, MAX_HUMANS
  function R.hasPhone(doc) return hasPhone(doc) end
  function R.phones(doc) return phones(doc) end
  function R.phoneName(doc) return phoneName(R.ai(doc)) end

  -- What I want to ask the host for (a player who is not the host).
  R.want = {level = DEF_LEVEL, persona = "random", worms = DEF_WORMS, withMe = true}

  -- The line-up, side by side: {{side = 1..4, joined = true when the one before is on the same side, human = {ref, name, me,
  -- host, id} | nil, ai = entry | nil, index = its place in teams.ai, team = its number in start order}...}, and the sides.
  function R.lineup(doc)
    local t = type(doc) == "table" and type(doc.teams) == "table" and doc.teams or {}
    local humans = R.humans()
    local byRef = {}
    for _, h in ipairs(humans) do byRef[h.ref] = h end
    local teams, groups = R.teams(doc)
    for i, x in ipairs(teams) do x.team = i end
    local out = {}
    for s, g in ipairs(groups) do
      for n, x in ipairs(g.teams) do
        out[#out + 1] = {side = s, joined = n > 1, human = x.human ~= nil and byRef[x.human] or nil, ai = x.ai and t.ai[x.ai] or nil,
          index = x.ai, team = x.team}
      end
    end
    return out, groups
  end

  local function peopleCommit(nd, label, before)
    local ok, why = ST.commit(nd, label, nil, before)
    if not ok then R.keepHumans(before) end
    return ok, why
  end

  -- One more person on this PC.
  function R.addPerson()
    if ST.readonly() then return false, "readonly" end
    local n = R.offlineHumans()
    if n >= MAX_HUMANS then return refuse("Four people on one PC is the most") end
    if n + #R.ai(ST.doc()) + 1 > R.maxTeams() then return refuse(string.format("No room for another team: a match here holds %d", R.maxTeams())) end
    R.keepHumans(n + 1)
    local nd = U.copy(ST.doc())
    if R.has(nd.teams) then TEAMS.settle(nd) end
    local ok, why = peopleCommit(nd, "person", n)
    if ok then R.added = {name = R.nameOf(n + 1), person = n + 1, at = U.now()} end
    return ok, why
  end

  -- Takes person i (2 to 4) out: the ones after move up, with their sides, worms and names.
  function R.removePerson(i)
    if ST.readonly() then return false, "readonly" end
    local n = R.offlineHumans()
    if i < 2 or i > n then return false, "no-person" end
    local nd = U.copy(ST.doc())
    local t = type(nd.teams) == "table" and nd.teams or nil
    if t and type(t.worms) == "table" then
      table.remove(t.worms, i)
      while #t.worms < 4 do t.worms[#t.worms + 1] = 0 end
    end
    for _, side in ipairs(t and type(t.sides) == "table" and t.sides or {}) do
      for k = #side, 1, -1 do
        if side[k] == i then table.remove(side, k) elseif type(side[k]) == "number" and side[k] > i then side[k] = side[k] - 1 end
      end
    end
    local names, kept = R.names(), {}
    for k = 2, n do if k ~= i then kept[tostring(k > i and k - 1 or k)] = names[tostring(k)] end end
    kept["1"] = names["1"]
    R.keepHumans(n - 1)
    if t and R.has(t) then TEAMS.settle(nd) end
    local ok, why = peopleCommit(nd, "person taken out", n)
    if ok then R.setNames(kept) end
    return ok, why
  end

  -- One person against one computer player: one that is there already stays as it is, else a Medium one.
  function R.duel()
    if ST.readonly() then return false, "readonly" end
    if not R.ready() then return refuse(R.refusal() or "Computer players are not ready") end
    local n = R.offlineHumans()
    local nd, t = begin()
    local ai, at = R.ai(nd)
    local keep = nil
    if n == 1 and #ai == 1 and not R.isPhone(ai[1]) then keep = ai[1] end
    if not keep then
      local w = TEAMS.common(nd)
      keep = R.entry({level = DEF_LEVEL, persona = "random", worms = w and w > 0 and w or DEF_WORMS}, {})
    end
    keep.side = nil
    local own = R.ownSeat(nd)
    t.ai = {keep, own and nd.teams.ai[own] or nil}
    t.sides, t.max = nil, nil
    R.keepHumans(1)
    TEAMS.settle(nd)
    return peopleCommit(nd, "me against a computer", n)
  end

  -- Gives the teams of a match with one clock per team more time (somebody plans on a phone): the most its setting allows, up
  -- to 10 minutes.
  function R.longClock()
    local nd = U.copy(ST.doc())
    local _, _, s, mod = R.teamClock(nd)
    if not s or not mod then return false end
    local v = math.min(600000, U.num(s.max) or 600000)
    nd.mods = type(nd.mods) == "table" and nd.mods or {}
    nd.mods[mod] = type(nd.mods[mod]) == "table" and nd.mods[mod] or {}
    nd.mods[mod][CLOCK] = v
    return ST.commit(nd, "clock for the phone")
  end

  -- The turn time a phone needs, as an edit of its own.
  function R.usePhoneTurn()
    local nd = U.copy(ST.doc())
    local told = R.phoneTurn(nd)
    return told ~= nil and ST.commit(nd, "Turn time") == true
  end

  ---------------------------------------------------------------- for the MCP tools (72_ai_tools)

  -- A copy of doc with this roster: spec = {mentats = {{level, persona, worms, owner, with, name}},
  -- takeover = bool}. A member left out stays as it is. Returns the document, or nil and a message.
  function R.apply(doc, spec)
    if not R.ready() then return nil, "Computer players need Melange 0.21 and the Mentat mod, switched on here" end
    local nd = U.copy(doc)
    local t = type(nd.teams) == "table" and nd.teams or {spawns = "safe"}
    nd.teams = t
    local humans, online = R.humans()
    local known = {}
    for _, h in ipairs(humans) do known[h.ref] = h end
    local function refOf(v)
      if known[v] then return v end
      for _, h in ipairs(humans) do
        if h.name == v or tostring(h.ref) == tostring(v) or (not online and v == "Team " .. tostring(h.ref)) then return h.ref end
      end
      return nil
    end
    if type(spec.mentats) == "table" then
      if #humans + #spec.mentats > R.total() then
        return nil, string.format("%d people and %d computer players are more than %d teams", #humans, #spec.mentats, R.total())
      end
      local old = type(t.ai) == "table" and t.ai or {}
      local ai, per = {}, {}
      for i, m in ipairs(spec.mentats) do
        local pid, was = m.persona, nil
        -- a Phone player repeated by name stays one, and stays its player's even while they are out of the lobby
        if pid == nil or pid == PHONE then
          for _, o in ipairs(old) do if o.name == m.name and R.isPhone(o) then pid, was = PHONE, o end end
        end
        local owner = was and was.owner or nil
        if online then
          owner = was and was.owner or R.myKey()
          if m.owner ~= nil then
            owner = was and was.owner and tostring(was.owner) == tostring(m.owner) and was.owner or refOf(m.owner)
            if not owner then return nil, "mentats[" .. i .. "]: no player '" .. tostring(m.owner) .. "' in the lobby" end
          end
          if owner then
            per[owner] = (per[owner] or 0) + 1
            if per[owner] > R.perPlayer() then return nil, string.format("%s's PC would run %d computer players; the host allows %d each", R.nameOf(owner), per[owner], R.perPlayer()) end
          end
        end
        if pid ~= nil and not listedPersona(pid) and not (pid == PHONE and R.phoneReady()) then
          return nil, "mentats[" .. i .. "]: no persona '" .. tostring(pid) .. "'"
        end
        local e = R.entry({level = m.level, persona = pid, worms = m.worms, name = m.name, owner = owner}, ai)
        -- a Mentat kept by name keeps its seed
        for _, o in ipairs(old) do if o.name == e.name then e.seed = o.seed end end
        ai[i] = e
      end
      t.ai = #ai > 0 and ai or nil
      local teams = loadSides(t, humans)
      for i, m in ipairs(spec.mentats) do
        if m.with ~= nil then
          local ref, to = refOf(m.with), nil
          for _, x in ipairs(teams) do
            if (ref ~= nil and x.human == ref) or (x.ai and x.ai ~= i and ai[x.ai].name == m.with) then to = to or x end
          end
          if not to then return nil, "mentats[" .. i .. "].with: no team '" .. tostring(m.with) .. "'" end
          join(teams, teams[#humans + i], to)
        end
      end
      t.ai = t.ai or {}
      storeSides(t, teams)
      -- "Play my own team from my phone" is no Mentat of the list: it stays
      local own = R.ownSeat{teams = {ai = old}}
      if own then t.ai[#t.ai + 1] = U.copy(old[own]) end
      if #t.ai == 0 then t.ai = nil end
    end
    if type(spec.takeover) == "boolean" then t.takeover = spec.takeover and {on = true, level = 3, afkTurns = 2} or nil end
    TEAMS.settle(nd)
    local note = #phones(doc) < #phones(nd) and R.phoneTurn(nd) or nil
    return nd, note
  end

  -- What the roster tool reports.
  function R.describe(doc)
    local humans, online = R.humans()
    local function arr() return wum.json.array({}) end
    local players, levels, personas, mentats, sides, waiting = arr(), arr(), arr(), arr(), arr(), arr()
    for i, h in ipairs(humans) do players[i] = {ref = tostring(h.ref), name = h.name, me = h.me or nil, host = h.host or nil} end
    for i, l in ipairs(R.levels()) do levels[i] = {level = l.level, label = l.label} end
    for i, p in ipairs(R.personas()) do personas[i] = p.id end
    local t = type(doc) == "table" and type(doc.teams) == "table" and doc.teams or {}
    local ai, at = R.ai(doc)
    for i, a in ipairs(ai) do
      mentats[i] = {name = a.name, level = a.level, persona = a.persona, worms = a.worms, owner = a.owner, side = sideText(doc, {ai = at and at[i] or i}),
        phone = R.isPhone(a) or nil}
    end
    local _, groups = R.teams(doc)
    for i, g in ipairs(groups) do
      sides[i] = {}
      for j, x in ipairs(g.teams) do sides[i][j] = teamName(x, t) end
    end
    for i, p in ipairs(R.pending()) do waiting[i] = {player = p.member.name, asks = R.askText(p)} end
    return {available = R.ready(), phoneAvailable = R.phoneReady(), online = online, players = players, levels = levels, personas = personas, mentats = mentats, sides = sides,
      requests = waiting, takeover = R.takeover(doc), caps = {perPlayer = R.perPlayer(), teams = R.total()},
      preview = R.visible() and #R.ai(doc) > 0 and R.previewLine(doc, math.max(1, #humans)) or nil, turns = R.turnShare(doc)}
  end
end
