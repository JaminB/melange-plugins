-- SEATS: the client side of seat takeover (DESIGN 3.12.2). Core does the takeover (wum.seats); this decides and shows.
--
--   The host's policy: a person who is gone is taken over by core at once, and Mentat plays the seat at CPU3 (the EXEC turn loop
--   plays every team the game calls `ai`, a taken seat included, on the machine that has it). A person who is there but does
--   nothing is Mentat's to judge: after takeover.afkTurns idle own turns of that seat the host takes it, and the AFK machine
--   keeps playing it. The host can also take a seat by hand.
--   Back: Take back (a button in Mods > Mentat > Seats, the menu item and F8) is wum.seats.reclaim; pressed while another machine
--   has the turn it is queued, and the button says so.
--   Bubbles say what happened: a seat was taken, a computer team went to another machine, a seat came back.
--
-- SEATS.afkDue(s) is the pure part: the seats of a wum.seats.list() the host takes now.
do
  local LOOK = 1                   -- seconds between two looks at the seats
  local ASK = 8                    -- seconds before the same seat is asked for again (core asks on by itself until it happened)
  local KEY = "F8"                 -- Take back
  local asked = {}                 -- team -> os.clock() of the last ask
  local cool = {}                  -- team -> true: given back, and not to be taken again until its idle turns are below the limit
  local state = {}                 -- team -> what the player was told of its Take back: "sent" or "queued"
  local last = -1e9
  local test = {}                  -- test switches
  SEATS.keys = KEY

  local function seats()
    if not (wum.seats and wum.seats.list) then return nil end
    local s, why = wum.seats.list()
    return s, why
  end

  -- The seats the host takes by AFK now: a person's, here or not gone, not ordered yet, idle for the limit, not just given back.
  function SEATS.afkDue(s)
    local out = {}
    if not (s and s.host and not s.holding) then return out end
    for _, x in ipairs(s.seats or {}) do
      if x.computer or x.gone or x.taking or x.returning then
        -- not a person's, or a move is on
      elseif cool[x.team] and (x.idleTurns or 0) < s.afkTurns then
        cool[x.team] = nil
      elseif not cool[x.team] and (x.idleTurns or 0) >= s.afkTurns then
        out[#out + 1] = x
      end
    end
    return out
  end

  local function name(team)
    for _, t in ipairs(wum.game.teams and wum.game.teams() or {}) do
      if t.slot == team then return t.name or ("team " .. team) end
    end
    return "team " .. team
  end

  -- Takes a seat (the host's call): true, or nil and why.
  function SEATS.take(team, how)
    local ok, why = wum.seats.take(team)
    asked[team] = os.clock()
    U.log("info", string.format("seats: %s take team %d (%s): %s", how or "manual", team, name(team), ok and "asked" or tostring(why)))
    return ok, why
  end

  -- The host's policy, once a second.
  function SEATS.policy()
    if test.policy == false then return end
    local s = seats()
    for _, x in ipairs(SEATS.afkDue(s)) do
      if not asked[x.team] or os.clock() - asked[x.team] >= ASK then
        U.log("info", string.format("seats: team %d (%s) idle for %d own turns (limit %d)", x.team, name(x.team), x.idleTurns, s.afkTurns))
        SEATS.take(x.team, "afk")
      end
    end
  end

  -- Take back, for every seat of this machine's person that the computer plays: how it went, per team.
  function SEATS.takeBack()
    local s, out = seats(), {}
    for _, x in ipairs(s and s.seats or {}) do
      if x.reclaimable then
        local ok, how = wum.seats.reclaim(x.team)
        state[x.team] = ok and how or nil
        out[#out + 1] = {team = x.team, ok = ok, how = how}
        U.log("info", string.format("seats: take back team %d (%s): %s", x.team, name(x.team), ok and how or tostring(how)))
      end
    end
    return out
  end

  -- What the reclaim of a seat of this machine says to its person.
  function SEATS.backText(team)
    if state[team] == "queued" then return "Queued until your next turn" end
    if state[team] == "sent" then return "Sent: you play again after this turn" end
    return nil
  end

  -- The seats this machine's person can take back: {team, name, text}.
  function SEATS.mine()
    local s, out = seats(), {}
    for _, x in ipairs(s and s.seats or {}) do
      if x.reclaimable then out[#out + 1] = {team = x.team, name = name(x.team), text = SEATS.backText(x.team)} end
    end
    return out
  end

  -- ------------------------------------------------------------ bubbles
  local SAY = {
    taken = {"A Mentat plays my seat now.", "The Mentat finishes this for me.", "Someone else holds my reins.", "I am in a Mentat's hands now."},
    moved = {"Another hand holds my reins.", "My master left. I fight on.", "A new hand guides me now."},
    returned = {"I am back. The seat is mine.", "I take the helm again.", "Back to my own hands."},
  }
  local told = 0
  local function pick(kind, team)
    local list = SAY[kind]
    told = told + 1
    return list[(team + told) % #list + 1]
  end

  U.on("melange.seats", function(e)
    if type(e) ~= "table" then return end
    U.log("info", string.format("seats: event %s team %s player %s", tostring(e.type), tostring(e.team), tostring(e.player)))
    if e.type == "returned" then
      state[e.team] = nil
      cool[e.team] = true
    end
    if SAY[e.type] and type(e.team) == "number" and TALK.announce then
      TALK.announce(e.team, pick(e.type, e.team))
    end
  end)

  -- ------------------------------------------------------------ looking
  U.on("melange.frame", function()
    local now = os.clock()
    if now - last < LOOK then return end
    last = now
    if wum.seats and wum.game.turn and wum.game.turn() then SEATS.policy() end
  end)

  local function reset() asked, cool, state, told, last = {}, {}, {}, 0, -1e9 end
  U.on("melange.match.start", reset)
  U.on("melange.match.end", reset)

  -- ------------------------------------------------------------ drawn: the owner's prompt
  local function draw()
    local mine = SEATS.mine()
    if #mine == 0 then return end
    local W, H = wum.render.windowSize()
    local big = math.max(16, H / 34)
    local line = mine[1].name .. " is played by a Mentat"
    local hint = mine[1].text or ("Press " .. KEY .. " to take it back")
    wum.draw.hudText(W / 2, H * 0.17, line, 0xFFF6DFFF, big, {align = "center", shadow = 0x000000C0})
    wum.draw.hudText(W / 2, H * 0.17 + big * 1.3, hint, 0xFFD070FF, big * 0.7, {align = "center", shadow = 0x000000C0})
  end
  if wum.draw and wum.draw.on then wum.draw.on("hud", U.guard("seats", draw)) end

  -- ------------------------------------------------------------ the overlay: Mods > Mentat > Seats
  -- The host's list of seats with Take; this machine's Take back. The buttons are the real thing; F8 is the same.
  function SEATS.panel()
    local s, why = seats()
    if not s then
      wum.ui.text("Seats are not played by the computer in this match" .. (why and why ~= "off" and (" (" .. tostring(why) .. ")") or ""))
      return
    end
    for _, x in ipairs(SEATS.mine()) do
      wum.ui.text(x.name .. " is played by a Mentat.")
      if wum.ui.button("Take back " .. x.name) then SEATS.takeBack() end
      if x.text then wum.ui.text(x.text) end
    end
    if not s.host then
      wum.ui.text("The host can give a seat to a Mentat.")
      return
    end
    wum.ui.text(string.format("A person who does nothing for %d turns is taken over by a Mentat (CPU %d).", s.afkTurns, s.level))
    for _, x in ipairs(s.seats or {}) do
      local label = name(x.team)
      if x.computer then
        wum.ui.text(label .. ": " .. (x.taken and "a Mentat plays this seat" or "computer team"))
      elseif x.gone or x.taking then
        wum.ui.text(label .. ": " .. (x.gone and "the player left" or "being taken over"))
      elseif wum.ui.button("Take " .. label .. "'s seat") then
        SEATS.take(x.team, "manual")
      end
    end
  end
  if wum.ui and wum.ui.panel then pcall(wum.ui.panel, "mentat.seats", "Mentat/Seats", U.guard("seats panel", SEATS.panel), false) end
  if wum.ui and wum.ui.menu then pcall(wum.ui.menu, "Take back my seat", U.guard("take back", SEATS.takeBack)) end
  if wum.ui and wum.ui.hotkey then
    local ok, err = pcall(wum.ui.hotkey, KEY, U.guard("take back", SEATS.takeBack))
    if not ok then U.log("warn", "seats: no hotkey " .. KEY .. ": " .. tostring(err)) end
  end

  -- Test runs only ([Testing] Enabled=1): MENTAT_TEST.seats{policy = false} stops the host's AFK policy, and so tests the manual take.
  MENTAT_TEST = MENTAT_TEST or {}
  function MENTAT_TEST.seats(t)
    if not U.testing() then return false end
    test = {}
    for k, v in pairs(t or {}) do test[k] = v end
    U.log("info", "seats test switches: " .. wum.json.encode(test))
    return true
  end
  MENTAT_TEST.takeBack = function()
    if not U.testing() then return false end
    return SEATS.takeBack()
  end
  MENTAT_TEST.take = function(team)
    if not U.testing() then return false end
    return SEATS.take(team, "test")
  end
end
