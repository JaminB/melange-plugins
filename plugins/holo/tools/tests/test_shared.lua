-- Shared control (Holo 1.3, design 4, src/40_party.lua, 45_queue.lua and 47_music.lua): anyone removes (whoRemoves),
-- the playing item is a skip, removal notices ("rmn") and refusals ("rmr"), the undo ring, the host's member lock,
-- the token buckets and the rate lock, the staging queue before Start ("sq"), and compatibility both ways with the
-- real Holo 1.2.0 (its init.lua from the holo-v1.2.0 tag): a 1.2 member never gets sq or rmn and its "mneed" does not
-- loop; a 1.3 member of a 1.2 host falls back to removing its own items only.
local MW = require("mock_wum")

local fails = 0
local function check(cond, what)
  if not cond then
    fails = fails + 1
    io.stderr:write("  FAIL: " .. what .. "\n")
  end
end

local VID = {}
for k = 1, 30 do VID[k] = string.format("https://youtu.be/vid%08d", k) end
local function canon(k) return string.format("https://www.youtube.com/watch?v=vid%08d", k) end

-- Holo 1.2.0 as released, for the mixed-version tests.
local OLD
do
  local f = io.popen("git show holo-v1.2.0:plugins/holo/mod/client/init.lua")
  local src = f and f:read("a") or ""
  if f then f:close() end
  check(#src > 100000 and src:find('VERSION = "1.2.0"', 1, true), "Holo 1.2.0 from the holo-v1.2.0 tag (git show)")
  OLD = os.tmpname()
  local out = assert(io.open(OLD, "wb"))
  out:write(src)
  out:close()
end

-- A machine runs this Holo, or Holo 1.2.0 with old = true.
local function machine(id, old)
  local wum, mock = MW.new()
  wum._holoTest = {}
  local _, ok, err = MW.load(old and OLD or "mod/client/init.lua", wum)
  check(ok, id .. ": init.lua runs: " .. tostring(err))
  mock.cursorSource = "frontend"
  mock.cursorPos = {2, 2}
  local m = {id = id, old = old, wum = wum, mock = mock, ns = wum._holoTest.ns, sent = 0, events = {}}
  for _, name in ipairs{"party.toast", "party.notice", "party.removeResult", "party.addResult", "music.addResult"} do
    m.ns.U.on(name, function(a, b, c) m.events[#m.events + 1] = {name, a, b, c} end)
  end
  return m
end

local function eventsOf(m, name)
  local out = {}
  for _, e in ipairs(m.events) do if e[1] == name then out[#out + 1] = e end end
  return out
end
local function lastEvent(m, name)
  local l = eventsOf(m, name)
  return l[#l]
end

local function lobby(ms, owner)
  local members = {}
  for _, m in ipairs(ms) do members[#members + 1] = {id = m.id, name = "N" .. m.id, peer = true} end
  for _, m in ipairs(ms) do
    local mem = MW.deepcopy(members)
    for _, x in ipairs(mem) do
      x.me = x.id == m.id
      x.host = x.id == owner
    end
    m.mock.setLobby{lobby = "L", me = m.id, owner = owner, isHost = m.id == owner, phase = "lobby", members = mem}
  end
end

local function connect(ms)
  for _, m in ipairs(ms) do
    local others = {}
    for _, o in ipairs(ms) do if o ~= m then others[#others + 1] = o.id end end
    m.mock.setPeers(others)
    for _, o in ipairs(ms) do
      if o ~= m then m.mock.channel.clocks[o.id] = {offset = 0, rtt = 20, samples = 5} end
    end
  end
end

local function step(ms, n)
  for _ = 1, n or 1 do
    for _, m in ipairs(ms) do m.mock.frame() end
    for _, m in ipairs(ms) do
      for _, o in ipairs(ms) do
        if o ~= m and m.mock.channel then o.mock.channel.presences[m.id] = MW.deepcopy(m.mock.channel.presenceMine) end
      end
    end
    for _, m in ipairs(ms) do
      while m.sent < #m.mock.peerSent do
        m.sent = m.sent + 1
        local r = m.mock.peerSent[m.sent]
        for _, o in ipairs(ms) do
          if o.id == r.to and o.mock.channel then
            o.mock.peerDeliver(m.id, MW.deepcopy(r.tbl), {reliable = not (r.opts and r.opts.reliable == false)})
          end
        end
      end
    end
  end
end

local function sentOf(m, t, to)
  local out = {}
  for _, r in ipairs(m.mock.peerSent) do
    if r.tbl.t == t and (not to or r.to == to) then out[#out + 1] = r end
  end
  return out
end

local function regions(m)
  local out = {}
  for _, r in ipairs(m.mock.regions()) do out[r.id] = r end
  return out
end

local function clickRegion(m, id)
  local r = regions(m)[id]
  if not r then return nil end
  local hit = m.mock.click((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2)
  m.mock.frame()
  return hit
end

local function hasText(m, needle)
  for _, c in ipairs(m.mock.drawOf("hudText")) do
    if tostring(c.args[3]):find(needle, 1, true) then return true end
  end
  return false
end

local function errors(ms)
  local out = {}
  for _, m in ipairs(ms) do
    for _, e in ipairs(m.mock.logsOf("error")) do out[#out + 1] = m.id .. ": " .. e end
  end
  return out
end

local function player(m) return m.mock.players[#m.mock.players] end

-- specs: ids, or {id, old = true}. A lobby owned by the first, every member said hi.
local function runLobby(specs)
  local ms = {}
  for _, s in ipairs(specs) do
    if type(s) == "table" then ms[#ms + 1] = machine(s[1], s.old) else ms[#ms + 1] = machine(s) end
  end
  lobby(ms, ms[1].id)
  step(ms, 1)
  connect(ms)
  step(ms, 8)
  return ms
end

-- The host queues videos 1..n and starts; every member joins.
local function runParty(specs, n)
  local ms = runLobby(specs)
  for k = 1, n or 3 do ms[1].ns.QUEUE.add(VID[k]) end
  check(ms[1].ns.PARTY.start() == true, "party started")
  step(ms, 20)
  return ms
end

local function idOf(m, k)
  for _, it in ipairs(m.ns.QUEUE.items()) do if it.url == canon(k) then return it.id end end
end
local function indexOfUrl(m, k)
  for i, it in ipairs(m.ns.QUEUE.items()) do if it.url == canon(k) then return i end end
end

local function rmrOf(m, to)
  local l = sentOf(m, "rmr", to)
  return l[#l] and l[#l].tbl
end

local function song(n)
  return {uri = "spotify:track:" .. string.format("%022d", n), name = "Song " .. n, artists = "Artist",
    durationMs = 200000}
end

-- 1. The staging queue: B (1.3) sees the host's queue before Start and adds to it; D (Holo 1.2.0) gets no "sq";
-- Start carries the staging queue into the party with its attribution.
do
  local ms = runLobby{"A", "B", {"D", old = true}}
  local A, B, D = ms[1], ms[2], ms[3]
  local cap = sentOf(A, "cap", "B")
  cap = cap[#cap] and cap[#cap].tbl
  check(cap and cap.pv == 2 and cap.rm == "anyone" and cap.mrm == "anyone" and cap.pre == true and cap.mmd == false
    and cap.lock == false and cap.add == false, "the cap of a 1.3 host before Start")
  check(A.ns.PARTY.memberPv("B") and not A.ns.PARTY.memberPv("D"), "the host knows who speaks pv 2")
  check(B.ns.PARTY.stagingHere() and B.ns.PARTY.canAdd() and not D.ns.PARTY.canAdd(), "B may add before Start, D not")
  A.ns.QUEUE.add(VID[1])
  step(ms, 40)
  check(B.ns.QUEUE.count() == 1 and B.ns.QUEUE.items()[1].url == canon(1), "B sees the host's staging queue")
  check(#sentOf(A, "sq", "B") >= 1 and #sentOf(A, "sq", "D") == 0 and #sentOf(A, "q", "D") == 0, "no sq for D")
  check(D.ns.QUEUE.count() == 0, "D's queue is untouched")
  local ok, why = B.ns.QUEUE.add(VID[2])
  check(ok == true and why == "sent", "B's add goes to the host")
  step(ms, 80)
  local q = A.ns.QUEUE.items()
  check(#q == 2 and q[2].url == canon(2) and q[2].byId == "B" and q[2].by == "NB", "the host staged it for B")
  check(B.ns.QUEUE.count() == 2 and B.ns.QUEUE.items()[2].byId == "B", "B's mirror shows it")
  check(B.ns.PARTY.role() == "none" and not B.ns.PARTY.partyRunning(), "staging is not a running party")
  local res = lastEvent(B, "party.addResult")
  check(res and res[2] == true, "B was told it went in")
  -- B's own staged item can be removed before Start, and the host's too (whoRemoves anyone)
  A.ns.QUEUE.add(VID[3])
  step(ms, 40)
  check(B.ns.PARTY.requestRemove(idOf(B, 3)) == true, "B removes the host's staged item")
  step(ms, 40)
  check(A.ns.QUEUE.count() == 2 and not idOf(A, 3), "the host removed it")
  check(#sentOf(A, "rmn", "B") == 1 and #sentOf(A, "rmn", "D") == 0, "the notice goes to B, not to D")
  -- Start: the staging queue is the party queue
  check(A.ns.PARTY.start() == true, "Start")
  step(ms, 40)
  check(B.ns.PARTY.role() == "peer" and D.ns.PARTY.role() == "peer", "both joined")
  check(D.ns.QUEUE.count() == 2 and D.ns.QUEUE.items()[2].byId == "B" and D.ns.QUEUE.items()[2].by == "NB",
    "D gets the party's queue (q) with B's staged item")
  check(B.ns.QUEUE.count() == 2 and B.ns.QUEUE.items()[2].id == A.ns.QUEUE.items()[2].id, "B's mirror is the same")
  check(#sentOf(A, "sq", "D") == 0 and #sentOf(A, "rmn", "D") == 0, "D never got sq or rmn")
  -- the party ends: the queue is staging again for B
  A.ns.PARTY.stop()
  step(ms, 40)
  check(B.ns.PARTY.stagingHere() and B.ns.PARTY.canAdd(), "after the party B may add to the staging queue again")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 2. After Start: B removes A's item, both get the notice, A undoes it and it returns at its index; B removes the
-- playing video and both skip within 2 s.
do
  local ms = runParty({"A", "B", {"D", old = true}}, 4)
  local A, B, D = ms[1], ms[2], ms[3]
  local id2 = idOf(A, 2)
  check(B.ns.PARTY.removeWhyNot("v", B.ns.QUEUE.find(id2)) == nil, "whoRemoves anyone: B may remove A's item")
  check(B.ns.PARTY.requestRemove(id2) == true, "B asks to remove A's item")
  step(ms, 30)
  check(A.ns.QUEUE.count() == 3 and not idOf(A, 2) and B.ns.QUEUE.count() == 3, "removed on both")
  local na, nb = A.ns.PARTY.notice(), B.ns.PARTY.notice()
  check(na and na.text == 'NB removed "YouTube video" (added by you)' and na.un == true, "A's notice: " ..
    tostring(na and na.text))
  check(nb and nb.text == 'You removed "YouTube video" (added by NA)' and nb.un == false, "B's notice: " ..
    tostring(nb and nb.text))
  check(lastEvent(A, "party.toast")[2] == na.text and lastEvent(B, "party.toast")[2] == nb.text, "both as a toast")
  check(#sentOf(A, "rmn", "D") == 0, "D (1.2) gets no notice")
  check(B.ns.PARTY.undoLeft() == nil and A.ns.PARTY.undoLeft() == 20, "only A can undo, 20 s")
  -- A undoes from the panel's Undo link
  A.ns.PARTY.setSetup(true)
  step(ms, 2)
  check(hasText(A, 'NB removed "YouTube video"') and regions(A)["setup.undo"], "A's status line has the notice + Undo")
  clickRegion(A, "setup.undo")
  step(ms, 40)
  check(indexOfUrl(A, 2) == 2 and A.ns.QUEUE.count() == 4 and idOf(A, 2) ~= id2, "back at index 2 with a new id")
  check(indexOfUrl(B, 2) == 2 and indexOfUrl(D, 2) == 2, "and on B and D")
  nb = B.ns.PARTY.notice()
  check(nb and nb.text == 'NA put back "YouTube video"', "B is told: " .. tostring(nb and nb.text))
  -- skip: B removes the playing video
  local cur = A.ns.PARTY.currentId()
  check(cur == idOf(A, 1) and B.ns.PARTY.currentId() == cur, "item 1 plays on both")
  check(B.ns.PARTY.requestRemove(cur) == true, "B removes the playing video")
  local frames = 0
  repeat
    step(ms, 1)
    frames = frames + 1
  until (A.ns.PARTY.currentId() ~= cur and B.ns.PARTY.currentId() == A.ns.PARTY.currentId()
    and D.ns.PARTY.currentId() == A.ns.PARTY.currentId()) or frames > 600
  check(frames <= 120, "A, B and D skip within 2 s: " .. frames .. " frames")
  check(A.ns.PARTY.currentId() == idOf(A, 2) and player(A).opts.url == canon(2), "the next item plays")
  check(player(B).opts.url == canon(2) and player(D).opts.url == canon(2), "B and D opened it")
  na = A.ns.PARTY.notice()
  check(na and na.text == 'NB skipped "YouTube video" (added by you)', "a skip notice: " .. tostring(na and na.text))
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 3. Undo rules: the adder (B) or the host may undo within 20 s; the remover (C) may not; at most one a second;
-- the ring keeps the last 10.
do
  local ms = runParty({"A", "B", "C"}, 1)
  local A, B, C = ms[1], ms[2], ms[3]
  for k = 2, 4 do
    B.ns.QUEUE.add(VID[k])
    step(ms, 70)
  end
  check(A.ns.QUEUE.count() == 4 and A.ns.QUEUE.items()[3].byId == "B", "B added three")
  local id3 = idOf(A, 3)
  check(C.ns.PARTY.requestRemove(id3) == true, "C removes B's item")
  step(ms, 30)
  local nb, nc = B.ns.PARTY.notice(), C.ns.PARTY.notice()
  check(nb and nb.un == true and nb.text == 'NC removed "YouTube video" (added by you)', "B may undo: " ..
    tostring(nb and nb.text))
  check(nc and nc.un == false and C.ns.PARTY.undoLeft() == nil, "C, the remover, may not")
  -- the remover's raw undo is refused
  check(C.ns.PARTY.undo("v", id3) == true, "C's undo goes to the host")
  step(ms, 30)
  local r = rmrOf(A, "C")
  check(r and r.why == "own-only" and r.u == true and idOf(A, 3) == nil, "refused for C: " .. tostring(r and r.why))
  local rr = lastEvent(C, "party.removeResult")
  check(rr and rr[2] == "v" and rr[3] == "own-only" and rr[4] == true, "C hears why")
  -- too late: after 20 s the adder cannot undo
  step(ms, 21 * 60)
  check(B.ns.PARTY.notice() == nil and B.ns.PARTY.undoLeft() == nil, "the notice is gone after 20 s")
  check(B.ns.PARTY.undo("v", id3) == true, "a late raw undo goes")
  step(ms, 30)
  r = rmrOf(A, "B")
  check(r and r.why == "unknown" and idOf(A, 3) == nil, "too late: unknown")
  -- in time: the adder undoes, the item returns at its index with its attribution
  local id4, i4 = idOf(A, 4), indexOfUrl(A, 4)
  step(ms, 60)                                    -- (B's raw undo above was its one for this second)
  check(C.ns.PARTY.requestRemove(id4) == true, "C removes another")
  step(ms, 30)
  check(B.ns.PARTY.undoLast() == true, "B undoes")
  local ok, why = B.ns.PARTY.undo("v", id4)
  check(ok == nil and why == "rate", "a second undo inside a second: rate")
  step(ms, 30)
  check(indexOfUrl(A, 4) == i4 and A.ns.QUEUE.items()[i4].byId == "B" and A.ns.QUEUE.items()[i4].by == "NB",
    "back at index " .. i4 .. " with B's attribution")
  check(indexOfUrl(B, 4) == i4 and indexOfUrl(C, 4) == i4, "and in every mirror")
  -- the host undoes a member's removal of the host's own item
  local id1 = idOf(A, 1)
  step(ms, 4 * 60)                                -- C's others-bucket refills
  check(C.ns.PARTY.requestRemove(id1) == true, "C removes A's playing item (skip)")
  step(ms, 30)
  check(A.ns.PARTY.undoLast() == true and indexOfUrl(A, 1) == 1, "the host puts it back at index 1")
  -- the ring keeps the last 10: the host removes 11 of B's items, the oldest can no longer be undone
  for k = 10, 20 do A.ns.QUEUE.addFor(A.wum.media.classify(VID[k]), {by = "NB", byId = "B"}, function() end) end
  local first
  for k = 10, 20 do
    local id = idOf(A, k)
    first = first or id
    A.ns.QUEUE.remove(id)
  end
  step(ms, 30)
  check(select(2, A.ns.PARTY.undo("v", first)) == "unknown", "the 11th removal pushed the first out of the ring")
  check(A.ns.PARTY.undo("v", idOf(B, 20) or -1) == nil, "a never-removed id is unknown")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 4. The host locks a member: every add, remove and undo is refused with "locked"; the member's panel says so; the
-- Lock link in the players list toggles it; a new owner starts without locks.
do
  local ms = runParty({"A", "B", "C"}, 3)
  local A, B, C = ms[1], ms[2], ms[3]
  for _, m in ipairs(ms) do m.ns.MUSIC.add({song(1)}) end
  step(ms, 120)
  A.ns.PARTY.setSetup(true)
  step(ms, 2)
  check(regions(A)["setup.lock.B"] and hasText(A, "Lock"), "the host has a Lock link per member")
  clickRegion(A, "setup.lock.B")
  step(ms, 20)
  check(A.ns.PARTY.locked("B") and B.ns.PARTY.lockedHere(), "B is locked")
  local cap = sentOf(A, "cap", "B")
  cap = cap[#cap].tbl
  check(cap.lock == true and cap.add == false and cap.madd == false, "B's cap says lock (and add = madd = false)")
  check(not B.ns.PARTY.canAdd() and B.ns.PARTY.addWhyNot() == "locked", "B cannot add")
  check(not B.ns.MUSIC.canAdd() and B.ns.MUSIC.addWhyNot() == "locked", "nor add music")
  check(select(2, B.ns.PARTY.requestRemove(idOf(B, 2))) == "locked", "nor remove")
  check(select(2, B.ns.MUSIC.requestRemove(B.ns.MUSIC.items()[1].id)) == "locked", "nor remove music")
  check(C.ns.PARTY.canAdd() and not C.ns.PARTY.lockedHere(), "C is not locked")
  B.ns.PARTY.setSetup(true)
  step(ms, 2)
  check(hasText(B, "The host locked your edits"), "B's panel says so")
  check(not regions(B)["setup.rm." .. idOf(B, 2)], "B's rows have no remove")
  -- raw requests are refused by the host
  A.mock.peerDeliver("B", {t = "add", n = 77, u = VID[9]})
  A.mock.peerDeliver("B", {t = "rm", id = idOf(A, 2)})
  step(ms, 20)
  local addr
  for _, x in ipairs(sentOf(A, "addr", "B")) do if x.tbl.n == 77 then addr = x.tbl end end
  check(addr and addr.ok == false and addr.why == "locked", "a raw add: locked")
  local r = rmrOf(A, "B")
  check(r and r.why == "locked" and idOf(A, 2) ~= nil, "a raw rm: locked")
  A.mock.peerDeliver("B", {t = "madd", n = 5, items = {{u = song(9).uri, ti = "x", ar = "y", d = 100000}}})
  step(ms, 20)
  local maddr = sentOf(A, "maddr", "B")
  check(maddr[#maddr].tbl.why == "locked", "a raw madd: locked")
  A.mock.peerDeliver("B", {t = "un", w = "v", id = 1})
  step(ms, 20)
  r = rmrOf(A, "B")
  check(r and r.why == "locked" and r.u == true, "a raw undo: locked")
  -- unlock with the link
  clickRegion(A, "setup.lock.B")
  step(ms, 20)
  check(not A.ns.PARTY.locked("B") and not B.ns.PARTY.lockedHere() and B.ns.PARTY.canAdd(), "unlocked")
  -- a new owner starts with no locks
  A.ns.PARTY.setLock("C", true)
  step(ms, 20)
  check(C.ns.PARTY.lockedHere(), "C locked")
  lobby(ms, "B")
  step(ms, 60)
  check(not A.ns.PARTY.locked("C") and not B.ns.PARTY.locked("C"), "the owner changed: no locks")
  check(not C.ns.PARTY.lockedHere(), "C's lock is gone with the old owner")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 5. The buckets: own items 3 at once then one per 0.4 s; others' items 2 at once then one per 3 s; 12 removes of
-- others' items within 60 s pause the member's removes for 60 s, and the host is told.
do
  local ms = runParty({"A", "B"}, 20)
  local A, B = ms[1], ms[2]
  for k = 21, 24 do
    B.ns.QUEUE.add(VID[k])
    step(ms, 70)
  end
  check(A.ns.QUEUE.count() == 24, "B added four")
  -- own: four at once, three go in
  for k = 21, 24 do A.mock.peerDeliver("B", {t = "rm", id = idOf(A, k)}) end
  step(ms, 10)
  check(A.ns.QUEUE.count() == 21 and idOf(A, 24) ~= nil, "own items: three at once")
  local r = rmrOf(A, "B")
  check(r and r.why == "rate" and r.w == "v", "the fourth: rate")
  step(ms, 30)
  A.mock.peerDeliver("B", {t = "rm", id = idOf(A, 24)})
  step(ms, 5)
  check(idOf(A, 24) == nil, "after 0.4 s the next goes")
  -- others: three at once, two go in
  for k = 2, 4 do A.mock.peerDeliver("B", {t = "rm", id = idOf(A, k)}) end
  step(ms, 10)
  check(idOf(A, 2) == nil and idOf(A, 3) == nil and idOf(A, 4) ~= nil, "others' items: two at once")
  check(rmrOf(A, "B").why == "rate", "the third: rate")
  step(ms, 60)
  A.mock.peerDeliver("B", {t = "rm", id = idOf(A, 4)})
  step(ms, 5)
  check(idOf(A, 4) ~= nil, "one second later still none")
  step(ms, 2 * 60)
  A.mock.peerDeliver("B", {t = "rm", id = idOf(A, 4)})
  step(ms, 5)
  check(idOf(A, 4) == nil, "after 3 s one more")
  -- keep going, one per 3 s: the 12th within the minute locks the member's removes for 60 s
  local k = 5
  local removed = 3
  while removed < 12 do
    step(ms, 3 * 60)
    A.mock.peerDeliver("B", {t = "rm", id = idOf(A, k)})
    step(ms, 5)
    if idOf(A, k) == nil then removed = removed + 1 end
    k = k + 1
  end
  local told = false
  for _, e in ipairs(eventsOf(A, "party.toast")) do
    told = told or (e[2]:find("NB removed 12 items in a minute", 1, true) ~= nil and e[3] == "warn")
  end
  check(told, "the host is told")
  step(ms, 3 * 60)
  A.mock.peerDeliver("B", {t = "rm", id = idOf(A, k)})
  step(ms, 5)
  check(idOf(A, k) ~= nil and rmrOf(A, "B").why == "rate", "the 13th within the lock: rate")
  step(ms, 58 * 60)
  A.mock.peerDeliver("B", {t = "rm", id = idOf(A, k)})
  step(ms, 5)
  check(idOf(A, k) == nil, "after the minute removes work again")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 6. The policy: whoRemoves "own" refuses others' items ("own-only"), "host" refuses all ("host-only"); members are
-- told through the cap and refuse locally first.
do
  local ms = runParty({"A", "B"}, 2)
  local A, B = ms[1], ms[2]
  B.ns.QUEUE.add(VID[5])
  step(ms, 70)
  A.wum.config.set("whoRemoves", "own")
  step(ms, 40)
  check(B.ns.PARTY.hostCaps().rm == "own" and B.ns.PARTY.hostCaps().mrm == "own", "the cap says own")
  check(select(2, B.ns.PARTY.requestRemove(idOf(B, 2))) == "not-yours", "B: not its item")
  check(B.ns.PARTY.removeWhyNot("v", B.ns.QUEUE.find(idOf(B, 5))) == nil, "its own is fine")
  A.mock.peerDeliver("B", {t = "rm", id = idOf(A, 2)})
  step(ms, 10)
  check(rmrOf(A, "B").why == "own-only" and idOf(A, 2) ~= nil, "a raw rm of the host's item: own-only")
  A.wum.config.set("whoRemoves", "host")
  step(ms, 40)
  check(select(2, B.ns.PARTY.requestRemove(idOf(B, 5))) == "host-only", "host: B removes nothing")
  A.mock.peerDeliver("B", {t = "rm", id = idOf(A, 5)})
  step(ms, 10)
  check(rmrOf(A, "B").why == "host-only" and idOf(A, 5) ~= nil, "a raw rm: host-only")
  B.ns.PARTY.setSetup(true)
  step(ms, 2)
  check(not regions(B)["setup.rm." .. idOf(B, 5)], "no remove button")
  A.mock.peerDeliver("B", {t = "rm", id = 99999})
  A.wum.config.set("whoRemoves", "anyone")
  step(ms, 40)
  A.mock.peerDeliver("B", {t = "rm", id = 99999})
  step(ms, 10)
  check(rmrOf(A, "B").why == "unknown", "an unknown id: unknown")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 7. Music: B removes the host's playing song (a skip on every listener's clock within 2 s), the notice, the undo;
-- a Holo 1.2.0 member's "mneed" for a song it cannot show is answered only when the queue changed.
do
  local ms = runLobby{"A", "B", {"D", old = true}}
  local A, B, D = ms[1], ms[2], ms[3]
  A.ns.MUSIC.addLocal({song(1), song(2), song(3)})
  A.ns.MUSIC.toggle()
  step(ms, 60)
  local M = A.ns.MUSIC
  local cur = M.state().i
  check(cur == M.items()[1].id and B.ns.MUSIC.state().i == cur and D.ns.MUSIC.state().i == cur, "song 1 plays")
  check(B.ns.MUSIC.requestRemove(cur) == true, "B removes the playing song")
  local frames = 0
  repeat
    step(ms, 1)
    frames = frames + 1
  until (B.ns.MUSIC.state().i ~= cur and D.ns.MUSIC.state().i == B.ns.MUSIC.state().i) or frames > 600
  check(frames <= 120 and M.state().i == M.items()[1].id and M.state().s == "play", "a skip within 2 s: " .. frames)
  local na = A.ns.PARTY.notice()
  check(na and na.w == "m" and na.text == 'NB skipped "Song 1" (added by you)', "A's notice: " .. tostring(na and na.text))
  check(#sentOf(A, "rmn", "D") == 0 and #sentOf(A, "rmn", "B") == 1, "rmn to B only")
  A.ns.PARTY.setSetup(true)
  A.ns.SETUP.setTab("music")
  step(ms, 2)
  check(regions(A)["music.undo"] ~= nil, "the Music tab's status line has the Undo link")
  clickRegion(A, "music.undo")
  step(ms, 30)
  check(M.items()[1].uri == song(1).uri and B.ns.MUSIC.items()[1].uri == song(1).uri and M.count() == 3,
    "song 1 is back at index 1")
  check(M.state().i == M.items()[2].id, "the undo does not interrupt what plays")
  -- the playing row's control reads Skip (host and member)
  B.ns.PARTY.setSetup(true)
  B.ns.SETUP.setTab("music")
  step(ms, 2)
  check(hasText(A, "Skip") and hasText(B, "Skip"), "the playing song's remove reads Skip")
  -- a Holo 1.2 member and a song it cannot show (a non-Spotify kind of design 5)
  local bad = M.items()[3]
  bad.uri = "radio:station-0001"
  M.move(bad.id, -1)
  step(ms, 120)
  M.playItem(bad.id, 0)
  step(ms, 120)
  local needs0, mq0 = #sentOf(D, "mneed", "A"), #sentOf(A, "mq", "D")
  step(ms, 30 * 60)
  local needs = #sentOf(D, "mneed", "A") - needs0
  check(needs >= 5, "D asks again and again (Holo 1.2 behaviour): " .. needs)
  check(#sentOf(A, "mq", "D") == mq0, "the host sends D no pages while nothing changed: " .. (#sentOf(A, "mq", "D") - mq0))
  M.addLocal({song(4)})
  step(ms, 180)
  check(#sentOf(A, "mq", "D") > mq0 and D.ns.MUSIC.count() == 3, "a real change reaches D once")
  local mq1 = #sentOf(A, "mq", "D")
  step(ms, 20 * 60)
  check(#sentOf(A, "mq", "D") == mq1, "and the loop stays quiet")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 8. A Holo 1.2.0 host: its cap has no pv, so a 1.3 member falls back to 1.2's rules (own items only, no adds
-- before Start) and its panel offers no more.
do
  local ms = runLobby{{"A", old = true}, "B"}
  local A, B = ms[1], ms[2]
  A.ns.QUEUE.add(VID[1])
  step(ms, 40)
  local caps = B.ns.PARTY.hostCaps()
  check(caps and not caps.pv and caps.rm == nil and not caps.pre and not caps.lock, "no pv from a 1.2 host")
  check(B.ns.QUEUE.count() == 0 and not B.ns.PARTY.stagingHere(), "no staging queue")
  check(not B.ns.PARTY.canAdd() and B.ns.PARTY.addWhyNot() == "not-running", "no adds before Start")
  check(A.ns.PARTY.start() == true, "the 1.2 host starts")
  step(ms, 30)
  check(B.ns.PARTY.role() == "peer" and B.ns.PARTY.canAdd(), "B joined and adds while it runs")
  B.ns.QUEUE.add(VID[2])
  step(ms, 70)
  check(A.ns.QUEUE.count() == 2 and A.ns.QUEUE.items()[2].byId == "B", "the 1.2 host took B's add")
  local host1, mine = B.ns.QUEUE.items()[1], B.ns.QUEUE.items()[2]
  check(select(2, B.ns.PARTY.requestRemove(host1.id)) == "not-yours", "B may not remove the host's item")
  B.ns.PARTY.setSetup(true)
  step(ms, 2)
  check(not regions(B)["setup.rm." .. host1.id] and regions(B)["setup.rm." .. mine.id], "the cross on B's own only")
  A.ns.MUSIC.addLocal({song(1)})
  step(ms, 60)
  check(select(2, B.ns.MUSIC.requestRemove(B.ns.MUSIC.items()[1].id)) == "not-yours", "nor the host's song")
  check(B.ns.PARTY.requestRemove(mine.id) == true, "B removes its own")
  step(ms, 40)
  check(A.ns.QUEUE.count() == 1, "the 1.2 host removed it")
  check(select(2, B.ns.PARTY.undo("v", mine.id)) == "old-host", "no undo with a 1.2 host")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 9. The lobby changes hands before Start: the new owner adopts the staging queue (new ids, attribution kept) and
-- sends it to the members; the undo ring is the old owner's and is gone.
do
  local ms = runLobby{"A", "B", "C"}
  local A, B, C = ms[1], ms[2], ms[3]
  A.ns.QUEUE.add(VID[1])
  A.ns.QUEUE.add(VID[2])
  step(ms, 30)
  C.ns.QUEUE.add(VID[3])
  step(ms, 80)
  check(B.ns.QUEUE.count() == 3 and C.ns.QUEUE.count() == 3, "everyone sees the staging queue")
  local removed = idOf(A, 1)
  check(B.ns.PARTY.requestRemove(removed) == true, "B removes A's item")
  step(ms, 40)
  lobby(ms, "B")
  step(ms, 120)
  local q = B.ns.QUEUE.items()
  check(#q == 2 and q[1].url == canon(2) and q[2].url == canon(3) and q[2].byId == "C" and q[2].by == "NC",
    "B adopted the staging queue with its attribution")
  check(q[1].id ~= q[2].id and B.ns.QUEUE.find(q[1].id) == q[1], "with ids of its own")
  check(C.ns.QUEUE.count() == 2 and C.ns.QUEUE.items()[2].id == q[2].id, "C mirrors the new owner's queue")
  check(select(2, B.ns.PARTY.undo("v", removed)) == "unknown", "no undo of the old owner's ring")
  check(C.ns.PARTY.stagingHere() and C.ns.PARTY.canAdd(), "C may add to B's staging queue")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- 10. An item removed before its title lookup finished and then put back gets its title (found in game: it stayed
-- "YouTube video" when the lookup ended while the item was out of the queue).
do
  local ms = runParty({"A", "B"}, 1)
  local A, B = ms[1], ms[2]
  A.ns.QUEUE.add(VID[2])
  step(ms, 30)
  local n0 = #A.mock.resolves
  local id = idOf(A, 2)
  check(A.ns.QUEUE.find(id).untitled, "its title is still coming")
  check(B.ns.PARTY.requestRemove(id) == true, "B removes it")
  step(ms, 30)
  A.mock.resolveDone({items = {{title = "Late Title", duration = 61}}}, n0)   -- the lookup ends while it is out
  check(A.ns.PARTY.undoLast() == true, "the host puts it back")
  step(ms, 5)
  check(#A.mock.resolves == n0 + 1 and A.mock.resolves[n0 + 1].url == canon(2), "a new title lookup")
  A.mock.resolveDone({items = {{title = "Late Title", duration = 61}}})
  step(ms, 40)
  local it = A.ns.QUEUE.items()[indexOfUrl(A, 2)]
  check(it.title == "Late Title" and not it.untitled and B.ns.QUEUE.items()[indexOfUrl(B, 2)].title == "Late Title",
    "the put-back item has its title on both")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

os.remove(OLD)
if fails > 0 then
  io.stderr:write("test_shared: " .. fails .. " check(s) failed\n")
  os.exit(1)
end
print("test_shared: all checks passed")
