-- The edges of the one page: a lobby that becomes the player's own, a start that goes wrong, records that are damaged or belong
-- to a match that is gone, long lists on a small screen, and rows that move under an open list.
local H = require("harness")
local check = H.check
local FORMAT = "melange-rules-1"
local STD = "vanilla/FE.Scheme.Standard"
local ME, HOST = "76561198000000001", "76561198000000002"

local function base(w, m)
  m.rules.v21 = true
  m.rules.addMelee()
  m.rules.startApi()
  w.json = require("ai_fakes").json
end
local function mine(w, m)                -- the player left with a match of their own
  base(w, m)
  m.storageData["play.choice"] = "match"
  m.rules.draft = {format = FORMAT, mode = "kanly/kanly"}
end
local function lobby(mock, owner, doc)
  local members = {{id = ME, name = "Me", self = true, owner = owner == ME, ack = "ok"}}
  if owner then members[2] = {id = HOST, name = "Host", owner = owner == HOST, ack = "ok"} end
  mock.rules.lobbyTable = {inLobby = true, owner = owner == ME, hash16 = doc and "aa" or "", mode = doc and doc.mode, doc = doc, members = members}
end
local function toast(ns, text)
  for _, t in ipairs(ns.MAIN.toasts()) do if t.text:find(text, 1, true) then return t end end
end

-- 1. a guest who becomes the host does not publish a match of their own, however they came in
do
  local theirs = {format = FORMAT, mode = STD}
  for _, at in ipairs{"in the menu before", "started by the invite"} do
    local _, mock, ns = H.load(function(w, m)
      mine(w, m)
      if at == "started by the invite" then lobby(m, HOST, theirs) end
    end)
    mock.frames(40)
    if at == "in the menu before" then
      check(mock.rules.active == true, "offline the match of last time is on")
      lobby(mock, HOST, theirs)
      mock.frames(20)
    end
    check(mock.rules.active == false, at .. ": a guest's switch is off before the lobby can become theirs")
    local writes = mock.rules.writes
    lobby(mock, ME)
    for _ = 1, 60 do
      mock.frame()
      if mock.rules.active then break end
    end
    check(mock.rules.active == false and mock.rules.writes == writes, at .. ": host now, and nothing published")
    check(ns.ST.PLAY.choice() == "match", at .. ": the choice itself is kept")
    local t = toast(ns, "You are the host now")
    check(t and t.actions[1][1] == "Play my match", at .. ": the offer")
    mock.hotkey("F8") mock.frames(15)
    check(H.drawn(mock, "THE NORMAL GAME") and H.drawn(mock, "Play my match"), at .. ": and on the page")
    check(H.press(mock, "home.play") and mock.rules.active == true, at .. ": pressed, it is played")
    H.noErrors(mock, at)
  end
  -- leaving brings the own match back; a lobby the player makes gets it at once, with the way out
  local _, mock, ns = H.load(mine)
  mock.frames(40)
  lobby(mock, HOST, theirs) mock.frames(40)
  lobby(mock, ME) mock.frames(40)
  mock.rules.lobbyTable = {inLobby = false} mock.frames(40)
  check(mock.rules.active == true, "out of the lobby: the own match again")
  lobby(mock, nil) mock.frames(1)         -- (who hosts is not known in the first moment)
  mock.rules.lobbyTable.owner, mock.rules.lobbyTable.members[1].owner = true, true
  mock.frames(40)
  check(mock.rules.active == true and toast(ns, "Your lobby plays Kanly"), "a lobby of one's own: as before")
  H.noErrors(mock, "own lobby")
end

-- 1b. a Melange before 0.21 gives missions the rules too: the switch waits there for a lobby of the player's own
do
  local _, mock = H.load(function(w, m)
    mine(w, m)
    w.rules.start, w.rules.startStatus, w.rules.maps = nil, nil, nil
  end)
  mock.frames(60)
  check(mock.rules.active == false, "older Melange: nothing is switched on in the menus")
  lobby(mock, nil)
  mock.rules.lobbyTable.owner, mock.rules.lobbyTable.members[1].owner = true, true
  mock.frames(60)
  check(mock.rules.active == true, "but in the player's own lobby")
  mock.rules.lobbyTable = {inLobby = false}
  mock.frames(60)
  check(mock.rules.active == false, "and off again after it")
end

-- 2. a guest reads everything they agree to
do
  local _, mock, ns = H.load(base)
  local doc = {format = FORMAT, mode = "kanly/kanly", teams = {worms = {8, 2, 2, 2}, spawns = "engine", takeover = {on = true, level = 3, afkTurns = 2}}}
  lobby(mock, HOST, doc)
  mock.frames(40)
  mock.hotkey("F8") mock.frames(15)
  check(H.press(mock, "home.more"), "More is there for a guest")
  mock.frames(12)
  for _, t in ipairs{"Worms by start order", "Safe places at the start", "A computer takes over if someone leaves", "GOOD TO KNOW"} do
    check(H.drawn(mock, t), "a guest sees: " .. t)
  end
  check(not H.drawn(mock, "Most teams in a match"), "a limit the host did not send is not made up from one's own")
  local limits = ns.ST.ROSTER.limits
  ns.ST.ROSTER.limits = function() return 6, 1 end
  mock.frames(2)
  check(H.drawn(mock, "Most teams in a match"), "the host's limits show when they are known")
  local writes, ids = mock.rules.writes, {}
  for _, r in ipairs(mock.regions()) do if r.id:find("^more%.") and r.id ~= "more.done" and r.id ~= "more.notes" then ids[#ids + 1] = r.id end end
  for _, id in ipairs(ids) do H.press(mock, id) end
  check(mock.rules.writes == writes and ns.SHELL.tab == "more", "and can change none of it")
  ns.ST.ROSTER.limits = limits
  mock.hotkey("F8") mock.frames(20)
  local now = {format = FORMAT, mode = "kanly/kanly", teams = {worms = {8, 2, 4, 2}, spawns = "engine", takeover = doc.teams.takeover}}
  lobby(mock, HOST, now)
  mock.rules.lobbyTable.hash16 = "bb"
  mock.frames(40)
  local t = toast(ns, "Host changed")
  check(t and t.actions[1][1] == "Show", "the host changed the worms")
  if t then t.actions[1][2]() end
  mock.frames(15)
  check(ns.SHELL.tab == "more" and H.drawn(mock, "Worms by start order"), "Show leads there: " .. tostring(ns.SHELL.tab))
  H.noErrors(mock, "guest")
end

-- 3. a list never leaves the screen
do
  for _, win in ipairs{{1280, 720}, {1366, 768}, {1280, 1024}, {1920, 1080}, {3440, 1440}} do
    for _, many in ipairs{16, 70} do
      local _, mock, ns = H.load(function(w, m)
        base(w, m)
        m.window = win
        local reg = w.rules.registry
        w.rules.registry = function()
          local r = reg()
          for i = 1, many do table.insert(r.modes, 3, {id = "vanilla/X" .. i, title = "Style " .. i, kind = "vanilla"}) end
          return r
        end
      end)
      mock.hotkey("F8") mock.frames(15)
      ns.SHELL.go("match") mock.frames(12)
      check(H.press(mock, "match.k1.all"), "the list opens")
      mock.frames(2)
      local n, out, rects = 0, 0, {}
      for _, r in ipairs(mock.regions()) do
        if r.id:find("^match%.k1%.all#%d") then
          n, rects[#rects + 1] = n + 1, r
          if r.x0 < 0 or r.y0 < 0 or r.x1 > win[1] or r.y1 > win[2] or r.y1 - r.y0 < 8 then out = out + 1 end
        end
      end
      local over = 0
      for i, a in ipairs(rects) do for j = i + 1, #rects do
        local b = rects[j]
        if a.x0 < b.x1 - 1 and b.x0 < a.x1 - 1 and a.y0 < b.y1 - 1 and b.y0 < a.y1 - 1 then over = over + 1 end
      end end
      local what = win[1] .. "x" .. win[2] .. ", " .. n .. " styles"
      check(n >= many and out == 0 and over == 0, what .. ": " .. out .. " off the screen, " .. over .. " on top of each other")
      local picked = nil
      ns.ST.pickMode = function(id) picked = id end
      check(H.press(mock, "match.k1.all#" .. n) and not ns.W.popoverOpen(), what .. ": the last one can be pressed")
      mock.frames(3)
      check(picked ~= nil and picked == ns.ST.kinds()[1].versions[n].mode, what .. ": and is the one that is played")
      H.noErrors(mock, what)
    end
  end
end

-- 4. the version stays the one that was chosen, whatever is changed in it
do
  local _, mock, ns = H.load(base)
  local ST = ns.ST
  ST.rebase("sandtide/sandworms", "reset", "quick")
  local name = ST.matchName(ST.doc())
  check(ST.versionPreset(ST.doc()) == "quick", "Quick")
  local m, s = ST.mode("sandtide/sandworms"), nil
  for _, p in ipairs(m.presets) do if p.id == "quick" then for k in pairs(p.values) do s = s or ST.setting("sandtide", k) end end end
  check(s ~= nil, "a value of the version")
  ST.MODE.setMatch("sandtide", s, s.default)
  check(ST.matchName(ST.doc()) == name and select(2, ST.ruleChanges(ST.doc())) == 1, "one change, the same version: " .. ST.matchName(ST.doc()))
  -- a restart and a change from outside know it too
  local keep = mock.storageData
  local draft = mock.rules.draft
  local _, m2, n2 = H.load(function(w, k)
    base(w, k)
    for a, b in pairs(keep) do k.storageData[a] = b end
    k.rules.draft = draft
  end)
  m2.frames(5)
  check(n2.ST.matchName(n2.ST.doc()) == name, "after a restart: " .. n2.ST.matchName(n2.ST.doc()))
  ST.undo()
  check(ST.matchName(ST.doc()) == name and select(2, ST.ruleChanges(ST.doc())) == 0, "undo")
  ST.redo()
  local c = ST.ruleChanges(ST.doc())[1]
  check(ST.putBack(c) and select(2, ST.ruleChanges(ST.doc())) == 0 and ST.versionPreset(ST.doc()) == "quick", "put one back")
  ST.undo()
  check(ST.resetToMode() and ST.matchName(ST.doc()) == name and ST.versionPreset(ST.doc()) == "quick", "Put back goes to the chosen version")
  ST.rebase(STD, "reset")
  check(ST.versionPreset(ST.doc()) == nil, "another match has none")
  ST.undo()
  check(ST.matchName(ST.doc()) == name, "and undo knows the one before")
  H.noErrors(mock, "version")
end

-- 5. the match came up without its teams: said, and not what "Same again" starts; 6. Melange decides when a start is over
do
  local _, mock, ns = H.load(base)
  mock.hotkey("F8") mock.frames(15)
  H.press(mock, "home.versus")
  mock.rules.matchDoc = mock.rules.started[1].doc
  mock.setTurn{team = 1, worm = 1, mine = true}
  mock.frames(45)
  check(ns.ST.PLAY.last() == nil and ns.ST.PLAY.starting(), "the match is there, but Melange still looks at it")
  mock.rules.startPending, mock.rules.startError = false, "not_started"
  mock.frames(45)
  check(toast(ns, "did not start the match"), "the player is told")
  mock.frames(60)
  check(ns.ST.PLAY.last() == nil and not ns.ST.PLAY.starting(), "and it is not the last match")
  H.noErrors(mock, "wrong teams")

  local _, m2, n2 = H.load(base)
  m2.hotkey("F8") m2.frames(15)
  H.press(m2, "home.versus")
  m2.frames(60 * 100)
  check(n2.ST.PLAY.starting() and not n2.ST.statusLine() and H.drawn(m2, "Starting..."), "100 s: Melange still waits, so the panel does")
  m2.rules.startPending, m2.rules.startError = false, "timeout"
  m2.frames(45)
  check(not n2.ST.PLAY.starting() and n2.ST.statusLine().text:find("too long", 1, true), "Melange gave up: said")
  -- and one that works is stored as it was started
  m2.rules.startError = ""
  m2.frames(5)
  H.press(m2, "home.start")
  m2.rules.matchDoc, m2.rules.startPending = m2.rules.started[2].doc, false
  m2.setTurn{team = 1, worm = 1, mine = true}
  m2.frames(45)
  check(n2.ST.PLAY.last() and n2.ST.PLAY.last().humans == 1, "a good one is remembered")
end

-- 7. the people of a saved match go with that match, not with its name
do
  local w, mock, ns = H.load(base)
  local ST, PRE, R = ns.ST, ns.ST.PRESETS, ns.ST.ROSTER
  local function friday()
    R.set("humans", 4)
    R.setName(2, "Old")
    check(PRE.saveAs("Friday", true), "saved with four people")
    R.set("humans", 2)
    R.setNames({})
  end
  local text = '{"format":"melange-rules-1","mode":"kanly/kanly","name":"Friday"}'
  friday()
  check(PRE.load("friday") and R.offlineHumans() == 4 and R.nameOf(2) == "Old", "its own people")
  friday()
  mock.rules.presets.friday = nil          -- the file was deleted by hand, and a friend's takes its name
  R.add{}
  local ok, slug = PRE.paste(text)
  check(ok and slug == "friday" and PRE.load(slug), "pasted and used")
  check(R.offlineHumans() == 2 and #R.ai(ST.doc()) == 1, "whoever was there stays: " .. R.offlineHumans())
  -- written over by another program
  friday()
  mock.rules.presets.friday.doc = {format = FORMAT, mode = "kanly/kanly", scheme = {WormHealth = 150}}
  PRE.invalidate()
  check(PRE.load("friday") and R.offlineHumans() == 2, "another match under the old name brings nobody")
  check(select(1, PRE.about(PRE.find("friday"))) ~= "You, Old, Player 3, Player 4", "and the list does not say so either")
  -- by Claude
  friday()
  ns.AI.handlers.preset_delete({id = "friday"}, {})
  check((w.storage.get("saved.people") or {}).friday == nil, "Claude deleted the match: its people are gone too")
  H.noErrors(mock, "people")
end

-- 8. Undo after Take out
do
  local _, mock, ns = H.load(base)
  local R, ST = ns.ST.ROSTER, ns.ST
  R.set("humans", 3) R.setName(2, "Sam") R.setName(3, "Alex")
  R.removePerson(2)
  check(R.offlineHumans() == 2 and R.nameOf(2) == "Alex", "Alex moves up")
  ST.undo()
  check(R.offlineHumans() == 3 and R.nameOf(2) == "Sam" and R.nameOf(3) == "Alex", "undo: both names")
  ST.redo()
  check(R.offlineHumans() == 2 and R.nameOf(2) == "Alex", "redo")
  ST.setField("WormHealth", 150)
  R.setName(2, "Jo")
  ST.undo()
  check(R.nameOf(2) == "Jo", "undo of something else leaves a name alone")
end

-- 9. an open list stays with its team when the rows move
do
  local _, mock, ns = H.load(base)
  local R, ST = ns.ST.ROSTER, ns.ST
  ST.PLAY.useMatch()
  R.add{level = 3} R.add{level = 3} R.add{level = 3}
  mock.hotkey("F8") mock.frames(15)
  local function computers()
    local out = {}
    for i, e in ipairs(ns.SHELL.homePage.rows(ST.doc())) do if e.index then out[#out + 1] = {row = "home.r" .. i .. ".side", index = e.index, name = e.name} end end
    return out
  end
  local c = computers()
  check(H.press(mock, H.rowId(ns, c[2].row)) and ns.W.popoverOpen(), "the sides of the second computer player on the page")
  mock.frame()
  R.remove(c[1].index)                    -- the row above it goes
  mock.frames(2)
  local open = nil
  for _, r in ipairs(mock.regions()) do open = open or r.id:match("^(home%.r.*%.side)#1$") end
  local now = computers()
  check(open ~= nil and now[1].name == c[2].name and open == H.rowId(ns, now[1].row), "still that team's: " .. tostring(open))
  H.noErrors(mock, "rows")
end

-- damaged records
do
  local doc = {format = FORMAT, mode = "kanly/kanly"}
  local bad = {
    many = {doc = doc, humans = 3e6},
    text = {doc = doc, humans = "two", names = "x", map = 7},
    names = {doc = doc, humans = 2, names = {["2"] = {}, [1] = 5}},
    team = {doc = {format = FORMAT, mode = "kanly/kanly", teams = {ai = {1}}}, humans = 1},
    level = {doc = {format = FORMAT, mode = "kanly/kanly", teams = {ai = {{name = "A", level = {}, persona = 4}}}}, humans = 1},
    teams = {doc = {format = FORMAT, mode = "kanly/kanly", teams = 5}, humans = 1},
    mode = {doc = {format = FORMAT, mode = {}}, humans = 1},
    whole = "gone",
  }
  for n, l in pairs(bad) do
    local w, mock, ns = H.load(base)
    ns.ST.PLAY.useMatch()
    w.storage.set("play.last", l)
    mock.frames(30)
    mock.hotkey("F8") mock.frames(15)
    local r = H.region(mock, "home.again")
    if r then mock.cursorPos = {(r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2} end
    local c = os.clock()
    mock.frames(5)
    check(os.clock() - c < 0.5, n .. ": no waiting")
    check(ns.ST.PLAY.who(l.doc, l) ~= false, n .. ": asked directly")
    check((r ~= nil) == (n == "many" or n == "text" or n == "names"), n .. ": offered only when it can be played")
    H.noErrors(mock, n)
  end
end

-- what the old Mode tab did: a search finds the player's own settings too, and a decimal choice shows which one is on
do
  local _, mock, ns = H.load(base)
  mock.hotkey("F8") mock.frames(15)
  ns.SHELL.selectTab("rules") mock.frames(12)
  ns.SHELL.setQuery("volume") mock.frames(3)
  check(H.drawn(mock, "in your own settings") and H.press(mock, "rules.hint"), "the search points to the own settings")
  mock.frames(12)
  check(ns.SHELL.tab == "gear" and H.drawn(mock, "olume"), "and they show: " .. tostring(ns.SHELL.tab))
  local seg, got = ns.SHELL.kit.seg, nil
  ns.SHELL.kit.seg = function(_, _, _, _, _, _, current) got = current end
  ns.ST.MODE.segmented("x", 900, 0, 30, {{"a", 0.1}, {"b", 0.3}}, 0.1 + 0.2, true, 1, 800)
  ns.SHELL.kit.seg = seg
  check(got == 0.3, "0.1 + 0.2 is the 0.3 of the list")
  H.noErrors(mock, "own settings")
end

-- an older Melange without computer players: a person who was taken out can come back
do
  local _, mock, ns = H.load(function(w) w.json = require("ai_fakes").json end)
  ns.ST.setActive(true)
  mock.hotkey("F8") mock.frames(15)
  ns.ST.ROSTER.removePerson(2)
  mock.frames(3)
  check(H.press(mock, "home.person"), "+ Person") mock.frames(2)
  H.press(mock, "home.person#1") mock.frames(2)
  check(ns.ST.ROSTER.offlineHumans() == 2, "two again")
end

H.finish("test_edges")
