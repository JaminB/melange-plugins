-- play: which match is next, and starting it. What you see is what you play: choosing a match, changing a rule or adding a
-- player means it is played; "Play the normal game instead" is the only opposite. Melange's own switch is off at every start
-- of the game, so the choice is kept in Landsraad's storage and set again.
--
-- A local match starts with wum.rules.start (Melange 0.21): the draft as it is, with the people of the line-up and a map.
-- Without that call the page says what to choose in the game's own menus.
--
-- A lobby only gets the match by itself when the player made that lobby. A guest's switch is off, so a lobby that becomes
-- theirs because the host left plays the normal game until they say otherwise.
--
-- Storage: play.choice "match" | "normal"; play.map {id, title}; play.last {doc, version, humans, names, map}: the last local
-- match that really began, for "Same again"; saved.people {<slug> = {humans, names, map, rules}}: who was in a saved match,
-- and the mark of the rules it was saved with (a file that changed since is another match).
do
  local PLAY = {}
  ST.PLAY = PLAY

  local function get(k)
    local ok, v = pcall(wum.storage.get, k)
    if ok then return v end
    return nil
  end
  local lastAt = -1e9                  -- when play.last was read last
  local function set(k, v)
    if k == "play.last" then lastAt = -1e9 end
    local ok, err = pcall(wum.storage.set, k, v)
    if not ok then U.log("warn", "play", "could not store", k, err) end
    return ok
  end

  ---------------------------------------------------------------- the choice

  local restored = false

  -- "match", "normal", or nil before the player chose anything (the normal game then: nobody gets surprise rules).
  function PLAY.choice()
    local v = get("play.choice")
    return (v == "match" or v == "normal") and v or nil
  end

  -- true when the next match is the one on the page
  function PLAY.on()
    if ST.readonly() then return LOBBY.hasRules() end
    return ST.isActive()
  end

  function PLAY.useMatch()
    if ST.readonly() then return false end
    return ST.setActive(true)
  end

  function PLAY.useNormal()
    if ST.readonly() then return false end
    return ST.setActive(false)
  end

  local byItself = false              -- the switch is on because it was put back, not because the player pressed something

  U.on("state.active", function(on)
    restored, byItself = true, false
    local v = on and "match" or "normal"
    if PLAY.choice() ~= v then set("play.choice", v) end
  end)

  -- A change of the player's own makes the match the next one. (Not a change from outside, and not Undo.)
  U.on("state.changed", function(kind)
    if kind == "commit" and not ST.isActive() then ST.setActive(true) end
  end)

  function PLAY.canStartHere() return type(wum.rules.start) == "function" end

  local function tellLobby()
    U.emit("toast", {id = "lobby-plays", kind = "info", life = 10000, text = "Your lobby plays " .. ST.matchName(ST.doc()) .. ".",
      actions = {{"Play the normal game instead", PLAY.useNormal}}})
  end

  -- Sets Melange's switch as the player left it, once the rules are there. Never in a lobby that was somebody else's.
  -- Before 0.21 Melange gives a mission or a challenge the rules too while the switch is on, so there it waits for a lobby.
  function PLAY.restore()
    if restored or ST.readonly() or LOBBY.inherited() then return end
    if not PLAY.canStartHere() and not LOBBY.isOwner() then return end
    local r = ST.registry()
    if not r or #r.modes == 0 then return end
    restored = true
    if PLAY.choice() ~= "match" or ST.isActive() then return end
    local ok, d = ST.call("draft")
    if ok and type(d) == "table" and ST.setActive(true) then
      byItself = true
      if LOBBY.isOwner() then tellLobby() end
    end
  end

  -- Switches off for now; the choice stays, and restore() brings it back when there is a match of the player's own again.
  local function rest()
    if ST.isActive() then ST.call("active", false) end
    restored, byItself = false, false
  end

  -- In your own lobby the remembered match counts at once: say so, with the way out.
  U.on("lobby.entered", function()
    if LOBBY.isPeer() then rest()
    elseif LOBBY.isOwner() and ST.isActive() then tellLobby() end
  end)
  U.on("lobby.left", function()
    if byItself and not PLAY.canStartHere() then rest() end
  end)
  U.on("lobby.inherited", function()
    rest()
    U.emit("toast", {id = "lobby-plays", kind = "info", life = 15000, text = "You are the host now. This lobby plays the normal game.",
      actions = {{"Play my match", PLAY.useMatch}}})
  end)

  ---------------------------------------------------------------- the map

  local maps, mapsAt = nil, -1e9

  -- The maps a local match can use: {{id, title, mod}...}
  function PLAY.maps()
    local n = U.now()
    if maps and n - mapsAt < 10000 then return maps end
    maps, mapsAt = {}, n
    local ok, l = ST.call("maps")
    for _, m in ipairs(ok and type(l) == "table" and l or {}) do
      if type(m) == "table" and type(m.id) == "string" then maps[#maps + 1] = {id = m.id, title = tostring(m.title or m.id), mod = m.mod} end
    end
    table.sort(maps, function(a, b) return a.title:lower() < b.title:lower() end)
    return maps
  end

  -- The chosen map {id, title}, or nil for "Surprise me".
  function PLAY.map()
    local m = get("play.map")
    return type(m) == "table" and type(m.id) == "string" and m or nil
  end
  function PLAY.setMap(m) set("play.map", m and {id = m.id, title = m.title} or nil) end

  ---------------------------------------------------------------- starting

  local CAN = {
    no_rules = "Melange is not ready to start a match yet.",
    busy = "A match is being started already.",
    online = "Leave the online match first.",
    in_match = "End the match that is on first.",
    in_lobby = "You are in a lobby: start the match there.",
    wrong_menu = "Go back to the main menu first, then start.",
    no_teams = "There is nobody to play against: add a computer player or a person.",
    too_many_teams = "That is too many teams for one match: take one out.",
    not_valid = "The match can't be played as it is",
    bad_map = "That map is not installed any more: choose another.",
    not_started = "The game did not start the match. Go to the main menu and try again.",
    timeout = "The game took too long to start the match. Go to the main menu and try again.",
  }
  function PLAY.reason(code, detail)
    local t = CAN[code]
    if not t then return "The match could not start (" .. tostring(code) .. ")." end
    if code == "not_valid" then return t .. (type(detail) == "string" and detail ~= "" and (": " .. detail) or ".") end
    return t
  end

  local status, statusAt = {}, -1e9
  local started = nil                 -- {seq, at, last}: our start, until Melange says that it is done or failed

  local function poll()
    local n = U.now()
    if n - statusAt < 250 then return status end
    statusAt = n
    local ok, s = ST.call("startStatus")
    status = ok and type(s) == "table" and s or {}
    return status
  end

  -- Why Start can't be pressed now, or nil.
  function PLAY.blocked()
    local _, groups = ST.ROSTER.teams(ST.doc())
    if #groups < 2 then
      return #(ST.ROSTER.teams(ST.doc())) < 2 and CAN.no_teams or "Everybody is on one side: put somebody on another side."
    end
    if not PLAY.canStartHere() then return nil end
    local can = poll().can
    if type(can) == "string" and can ~= "" then return PLAY.reason(can) end
    return nil
  end

  function PLAY.starting() return started ~= nil end

  local function failed(code, detail)
    started = nil
    U.log("warn", "play", "start failed", code, detail)
    ST.setStatus("error", PLAY.reason(code, detail))
    if not SHELL.isOpen() or LOBBY.inMatch() then U.emit("toast", {id = "play-start", kind = "error", life = 10000, text = PLAY.reason(code, detail)}) end
    return false, code
  end

  -- Starts the match on the page: the people of the line-up, the computer players, the map. Returns true, or false and a code.
  function PLAY.start()
    if ST.readonly() or started then return false, "busy" end
    if not PLAY.canStartHere() then
      SHELL.howTo()
      return false, "how_to"
    end
    PLAY.useMatch()
    local map = PLAY.map()
    local humans = ST.ROSTER.offlineHumans()
    local ok, done, code, why = ST.call("start", {humans = humans, map = map and map.id or nil})
    if not ok then return failed("not_started", done) end
    if done ~= true then return failed(tostring(code), why) end
    statusAt = -1e9
    started = {seq = poll().seq, at = U.now(), last = PLAY.now()}
    U.log("info", "play", "start", ST.matchName(ST.doc()), humans, "people", map and map.id or "any map")
    return true
  end

  -- People as they were stored, with everything that is not right left out: {humans, names, map, ...}, or nil.
  local function people(p)
    if type(p) ~= "table" then return nil end
    local out, names = {}, {}
    local n = U.num(p.humans)
    if n then out.humans = math.floor(U.clamp(n, 1, ST.ROSTER.MAX_HUMANS)) end
    for k, v in pairs(type(p.names) == "table" and p.names or {}) do
      if type(v) == "string" then names[tostring(k)] = U.trim(v, 24) end
    end
    out.names = names
    local m = p.map
    if type(m) == "table" and type(m.id) == "string" then out.map = {id = m.id, title = type(m.title) == "string" and m.title or m.id} end
    if type(p.version) == "table" then out.version = p.version end
    if type(p.text) == "string" then out.text = p.text end
    if type(p.rules) == "string" then out.rules = p.rules end
    return out
  end

  -- The last local match that began: {doc, version, humans, names, map}, or nil when there is none that can be played here.
  -- Asked every frame: looked at anew four times a second.
  local last = nil
  function PLAY.last()
    if U.now() - lastAt < 250 then return last end
    last, lastAt = nil, U.now()
    local l = get("play.last")
    local d = type(l) == "table" and l.doc
    if type(d) ~= "table" or not ST.mode(d.mode) then return nil end
    local ok, valid = ST.call("validate", d)
    if ok and valid == true then
      last = people(l)
      last.doc = d
    end
    return last
  end

  local function usePeople(p)
    if p.humans then ST.ROSTER.set("humans", p.humans) end
    ST.ROSTER.setNames(p.names)
    PLAY.setMap(p.map)
  end

  function PLAY.people()
    local R = ST.ROSTER
    return {humans = R.offlineHumans(), names = U.copy(R.names()), map = PLAY.map()}
  end
  -- The match on the page with its people: what "Same again" keeps.
  function PLAY.now()
    local p = PLAY.people()
    p.doc, p.version = U.copy(ST.doc()), ST.version()
    return p
  end

  local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
  end

  function PLAY.again()
    local l = PLAY.last()
    if not l or ST.readonly() or started then return false end
    if not same(l.doc, ST.doc()) and not ST.commit(U.copy(l.doc), "same again", nil, ST.ROSTER.offlineHumans(), l.version or {}) then return false end
    usePeople(l)
    return PLAY.start()
  end

  -- This match with one person and one Medium computer player. Undo brings the line-up of before back.
  function PLAY.versus()
    if ST.readonly() or started then return false end
    local R = ST.ROSTER
    if not R.ready() then
      local why = R.refusal() or "Computer players need the Mentat mod, switched on."
      ST.setStatus("error", why)
      U.emit("toast", {id = "no-versus", kind = "error", life = 7000, text = why})
      return false
    end
    if not R.duel() then return false end
    return PLAY.start()
  end

  -- "You and House Quillane (Medium)", for the two quick buttons and the saved matches
  function PLAY.who(doc, p)
    local R = ST.ROSTER
    p = people(p)
    local n = p and p.humans
    local parts = {}
    if n then
      for i = 1, n do parts[i] = R.defaultName(i, p.names[tostring(i)]) end
    end
    local cpu, phone, level = 0, 0, nil
    for _, a in ipairs(type(doc) == "table" and type(doc.teams) == "table" and type(doc.teams.ai) == "table" and doc.teams.ai or {}) do
      if type(a) ~= "table" then
        -- (a damaged record: not a player)
      elseif R.isPhone(a) then
        if not a.seat then phone = phone + 1 end
      else
        cpu, level = cpu + 1, (level == nil or level == a.level) and a.level or false
      end
    end
    if cpu > 0 then parts[#parts + 1] = SHELL.kit.n(cpu, "computer") .. (level and (" (" .. R.levelText(level) .. ")") or "") end
    if phone > 0 then parts[#parts + 1] = SHELL.kit.n(phone, "phone") end
    if #parts == 0 then return nil end
    return table.concat(parts, ", ")
  end

  -- What the menu has to be told by hand on a Melange that can't start a match from here.
  function PLAY.howTo()
    local n = ST.ROSTER.offlineHumans()
    local ai = #ST.ROSTER.ai(ST.doc())
    return string.format("In the game's own menu choose Local match and pick %s. %sAny map and style will do: Landsraad puts this match's rules in.",
      n == 1 and "one team for yourself, and one more if the menu insists" or (n .. " teams, one for each person"),
      ai == 0 and "" or (ai == 1 and "Landsraad adds the other player. " or "Landsraad adds the other players. "))
  end

  ---------------------------------------------------------------- saved people

  -- Who was in the saved match `slug`, whose file holds `doc` now: nil when that is not what was saved with them.
  function PLAY.savedPeople(slug, doc)
    local t = get("saved.people")
    local p = people(type(t) == "table" and t[slug] or nil)
    return p and p.rules ~= nil and p.rules == ST.digest(doc, true) and p or nil
  end
  -- doc: the saved file's own document; without people the record goes.
  function PLAY.savePeople(slug, p, doc)
    if type(slug) ~= "string" then return end
    local t = get("saved.people")
    t = type(t) == "table" and U.copy(t) or {}
    if p then
      p = U.copy(p)
      p.rules = ST.digest(doc, true)
    elseif t[slug] == nil then return end
    t[slug] = p
    set("saved.people", next(t) ~= nil and t or nil)
  end
  -- Puts the people and the map of a saved match in the line-up (not in a lobby: there the lobby decides).
  function PLAY.takePeople(slug, doc)
    local p = PLAY.savedPeople(slug, doc)
    if not p or LOBBY.inLobby() then return false end
    usePeople(p)
    return true
  end

  ---------------------------------------------------------------- watching

  local seen = false                   -- this match was looked at

  -- Melange looks at the teams about a second after the match is there, and has its own limit for the whole start: it is over
  -- when Melange says so. Returns true while it is not.
  local function waiting()
    if not started then return false end
    local s = poll()
    if s.pending == true then return true end
    local ours = s.seq == nil or s.seq == started.seq
    if ours and type(s.error) == "string" and s.error ~= "" then
      failed(s.error, s.detail)
      seen = LOBBY.inMatch()           -- a match that is not the one that was asked for is not "the last match"
    elseif not LOBBY.inMatch() and ours and U.now() - started.at < 5000 then
      return true
    end
    return false
  end

  function PLAY.watch()
    if LOBBY.isPeer() and ST.isActive() then rest() end
    PLAY.restore()
    if waiting() then return end
    if not LOBBY.inMatch() then
      seen, started = false, nil
      return
    end
    if seen or LOBBY.inLobby() then return end
    local was = started
    seen, started = true, nil
    -- a local match of ours began, however it was started: that is what "Same again" means
    local ok, m, _, source = ST.call("match")
    if not ok or type(m) ~= "table" or source ~= "draft" then return end
    set("play.last", was and was.last or PLAY.now())
  end
  wum.timers.every(0.25, U.guard("play.watch", PLAY.watch))
end
