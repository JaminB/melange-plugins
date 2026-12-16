-- play: which match is next, and starting it. What you see is what you play: choosing a match, changing a rule or adding a
-- player means it is played; "Play the normal game instead" is the only opposite. Melange's own switch is off at every start
-- of the game, so the choice is kept in Landsraad's storage and set again.
--
-- A local match starts with wum.rules.start (Melange 0.21): the draft as it is, with the people of the line-up and a map.
-- Without that call the page says what to choose in the game's own menus.
--
-- Storage: play.choice "match" | "normal"; play.map {id, title}; play.last {doc, humans, names, map}: the last local match
-- that really began, for "Same again"; saved.people {<slug> = {humans, names, map}}: who was in a saved match.
do
  local PLAY = {}
  ST.PLAY = PLAY

  local function get(k)
    local ok, v = pcall(wum.storage.get, k)
    if ok then return v end
    return nil
  end
  local function set(k, v)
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

  U.on("state.active", function(on)
    restored = true
    local v = on and "match" or "normal"
    if PLAY.choice() ~= v then set("play.choice", v) end
  end)

  -- A change of the player's own makes the match the next one. (Not a change from outside, and not Undo.)
  U.on("state.changed", function(kind)
    if kind == "commit" and not ST.isActive() then ST.setActive(true) end
  end)

  -- Sets Melange's switch as the player left it, once the rules are there.
  function PLAY.restore()
    if restored or ST.readonly() then return end
    local r = ST.registry()
    if not r or #r.modes == 0 then return end
    restored = true
    if PLAY.choice() ~= "match" or ST.isActive() then return end
    local ok, d = ST.call("draft")
    if ok and type(d) == "table" then ST.setActive(true) end
  end

  -- In your own lobby the remembered match counts at once: say so, with the way out.
  U.on("lobby.entered", function()
    if not LOBBY.isOwner() or not ST.isActive() then return end
    U.emit("toast", {id = "lobby-plays", kind = "info", life = 10000, text = "Your lobby plays " .. ST.matchName(ST.doc()) .. ".",
      actions = {{"Play the normal game instead", PLAY.useNormal}}})
  end)

  ---------------------------------------------------------------- the map

  local maps, mapsAt = nil, -1e9

  function PLAY.canStartHere() return type(wum.rules.start) == "function" end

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
  local started = nil                 -- {seq, at, map}: our start, until the match is there or it failed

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
    if not SHELL.isOpen() then U.emit("toast", {id = "play-start", kind = "error", life = 10000, text = PLAY.reason(code, detail)}) end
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
    started = {seq = poll().seq, at = U.now()}
    U.log("info", "play", "start", ST.matchName(ST.doc()), humans, "people", map and map.id or "any map")
    return true
  end

  -- The last local match that began: {doc, humans, names, map} or nil.
  function PLAY.last()
    local l = get("play.last")
    return type(l) == "table" and type(l.doc) == "table" and ST.mode(l.doc.mode) and l or nil
  end

  local function people(p)
    if type(p) ~= "table" then return end
    local R = ST.ROSTER
    if U.num(p.humans) then R.set("humans", U.clamp(math.floor(p.humans), 1, 4)) end
    R.setNames(p.names)
    PLAY.setMap(type(p.map) == "table" and p.map or nil)
  end

  function PLAY.people()
    local R = ST.ROSTER
    return {humans = R.offlineHumans(), names = R.names(), map = PLAY.map()}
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
    if not same(l.doc, ST.doc()) and not ST.commit(U.copy(l.doc), "same again") then return false end
    people(l)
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
    local n = p and U.num(p.humans)
    local parts = {}
    if n then
      local names = type(p.names) == "table" and p.names or {}
      for i = 1, n do parts[i] = R.defaultName(i, names[i] or names[tostring(i)]) end
    end
    local cpu, phone, level = 0, 0, nil
    for _, a in ipairs(type(doc) == "table" and type(doc.teams) == "table" and type(doc.teams.ai) == "table" and doc.teams.ai or {}) do
      if R.isPhone(a) then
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

  function PLAY.savedPeople(slug)
    local t = get("saved.people")
    local p = type(t) == "table" and t[slug]
    return type(p) == "table" and p or nil
  end
  function PLAY.savePeople(slug, p)
    local t = get("saved.people")
    t = type(t) == "table" and t or {}
    t[slug] = p
    set("saved.people", next(t) ~= nil and t or nil)
  end
  -- Puts the people and the map of a saved match in the line-up (not in a lobby: there the lobby decides).
  function PLAY.takePeople(slug)
    local p = PLAY.savedPeople(slug)
    if not p or LOBBY.inLobby() then return false end
    people(p)
    return true
  end

  ---------------------------------------------------------------- watching

  local seen = false
  function PLAY.watch()
    PLAY.restore()
    local now = LOBBY.inMatch()
    if not now then
      seen = false
      if started then
        local s = poll()
        if not s.pending and type(s.error) == "string" and s.error ~= "" and (s.seq == nil or s.seq == started.seq) then
          failed(s.error, s.detail)
        elseif U.now() - started.at > 60000 then
          failed("timeout")
        end
      end
      return
    end
    if seen or LOBBY.inLobby() then return end
    seen, started = true, nil
    -- a local match of ours began, however it was started: that is what "Same again" means
    local ok, m, _, source = ST.call("match")
    if not ok or type(m) ~= "table" or source ~= "draft" then return end
    local p = PLAY.people()
    p.doc = U.copy(ST.doc())
    set("play.last", p)
  end
  wum.timers.every(0.25, U.guard("play.watch", PLAY.watch))
end
