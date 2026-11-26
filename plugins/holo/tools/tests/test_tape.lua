-- The music lane's media songs (Holo 1.3, design 5; src/47_music.lua and src/48_tape.lua): one mixed queue of
-- Spotify and media songs and its pages, the real Holo 1.2.0 dropping the media songs (its checkWire), the host's
-- check of every media add (resolve, the radio search by uuid, sets and their 50-song cap, failures), repeat and the
-- one-shot shuffle, TAPE following the clock (no hostId on the host, the host's id on a member, the Phase A host by
-- itself), live radio, the probe of a song of unknown length, ICY titles ("mt"), the Phase A arbitration with the
-- video party (MEDIA.claim), the duck, MUSIC.audible() and the game music, and host migration.
local MW = require("mock_wum")

local fails = 0
local function check(cond, what)
  if not cond then
    fails = fails + 1
    io.stderr:write("  FAIL: " .. what .. "\n")
  end
end

local YT = {}
for k = 1, 9 do YT[k] = string.format("https://www.youtube.com/watch?v=tap%08d", k) end
local SC = "https://soundcloud.com/someone/a-track"
local SC_SET = "https://soundcloud.com/someone/sets/a-set"
local BC = "https://artist.bandcamp.com/track/a-song"
local IA = "https://archive.org/details/gd1977-05-08/gd77-05-08d1t01.mp3"
local IA_ITEM = "https://archive.org/details/gd1977-05-08"
local UUID = "96062a7b-0601-11e8-ae97-52543be04c81"
local RADIO = "radio:" .. UUID
local VID = "https://youtu.be/vid00000001"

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

---------------------------------------------------------------- the 0.18 surface on top of the frozen mock

-- classify{audio = true}: the audio kinds of Melange 0.18 (enough of their forms for these tests).
local function audioClassify(base, mock)
  return function(text, opts)
    local c, why = base(text)
    if c or type(opts) ~= "table" or opts.audio ~= true or not mock.audioKinds then return c, why end
    local t = text:match("^%s*(.-)%s*$")
    if t:match("^https://on%.soundcloud%.com/") then return nil, "short-link" end
    if t:match("^https://soundcloud%.com/[%w_-]+/sets/[%w_-]+$") then return {kind = "soundcloud", url = t, list = true} end
    if t:match("^https://soundcloud%.com/[%w_-]+/[%w_-]+$") then return {kind = "soundcloud", url = t, list = false} end
    if t:match("^https://[%w-]+%.bandcamp%.com/track/[%w-]+$") then return {kind = "bandcamp", url = t, list = false} end
    if t:match("^https://[%w-]+%.bandcamp%.com/album/[%w-]+$") then return {kind = "bandcamp", url = t, list = true} end
    if t:match("^https://archive%.org/details/[%w%._-]+/[%w%._%%-]+%.mp3$") then
      return {kind = "archive", url = t, list = false}
    end
    if t:match("^https://archive%.org/details/[%w%._-]+$") then return {kind = "archive", url = t, list = true} end
    if t:match("^https://www%.jamendo%.com/track/%d+$") then return {kind = "jamendo", url = t, list = false} end
    local uuid = t:match("^radio:(%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x)$")
    if uuid then return {kind = "radio", url = t, uuid = uuid, live = true} end
    return nil, "unsupported-url"
  end
end

-- phase: "B" (Melange 0.18, pack v2: two players, one with video), "A" (0.17 or pack v1: one player), "A17" (Melange
-- 0.17: no audio kinds in classify either).
local function install018(wum, mock, phase)
  mock.audioKinds = phase ~= "A17"
  mock.phase = phase
  wum.media.classify = audioClassify(wum.media.classify, mock)
  if phase == "B" then
    mock.pack.proto = 2
    mock.pack.features = {audio = true, sources = true, search = true, radio = true}
  else
    mock.pack.proto = phase == "A" and 1 or nil
    mock.pack.features = phase == "A" and {audio = false, sources = false, search = false, radio = false} or nil
  end
  local baseOpen = wum.media.open
  local nextPid = 0
  wum.media.open = function(o)
    local open, vids = 0, 0
    for _, x in ipairs(mock.players) do
      if not x.closed then
        open = open + 1
        if not x.opts.audioOnly then vids = vids + 1 end
      end
    end
    if mock.phase ~= "B" then
      if o.audioOnly then return nil, "pack-update" end
      if open >= 1 then return nil, "busy" end
    else
      if open >= 2 or (not o.audioOnly and vids >= 1) then return nil, "busy" end
    end
    local p, why = baseOpen(o)
    if not p then return nil, why end
    if mock.phase == "B" then
      nextPid = nextPid + 1
      p._id = nextPid
      function p:id() return self._id end
    end
    -- Melange 0.17: a follow needs the host's id
    local f = p.follow
    p.follow = function(self, st, host)
      if mock.phase ~= "B" and st ~= nil and host == nil then return nil, "invalid" end
      return f(self, st, host)
    end
    return p
  end
  mock.searches = {}
  if phase == "B" then
    function wum.media.search(o, fn)
      mock.searches[#mock.searches + 1] = {o = o, fn = fn}
      return #mock.searches
    end
  end
  local sup = wum.audio.music.suppress
  wum.audio.music.suppress = function(on, o)
    local ok, why = sup(on, o)
    mock.music.level = o and o.level
    return ok, why
  end
end

local function machine(id, phase, old)
  local wum, mock = MW.new()
  install018(wum, mock, phase or "B")
  wum._holoTest = {}
  local _, ok, err = MW.load(old and OLD or "mod/client/init.lua", wum)
  check(ok, id .. ": init.lua runs: " .. tostring(err))
  local m = {id = id, old = old, wum = wum, mock = mock, ns = wum._holoTest.ns, sent = 0, events = {}}
  for _, name in ipairs{"party.toast", "music.addResult"} do
    m.ns.U.on(name, function(a, b, c, d) m.events[#m.events + 1] = {name, a, b, c, d} end)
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

local function runLobby(specs)
  local ms = {}
  for _, s in ipairs(specs) do ms[#ms + 1] = machine(s[1], s.phase, s.old) end
  lobby(ms, ms[1].id)
  step(ms, 1)
  connect(ms)
  step(ms, 8)
  return ms
end

local function errors(ms)
  local out = {}
  for _, m in ipairs(ms) do
    for _, e in ipairs(m.mock.logsOf("error")) do out[#out + 1] = m.id .. ": " .. e end
  end
  return out
end

local function song(n)
  return {uri = "spotify:track:" .. string.format("%022d", n), name = "Song " .. n, artists = "Artist",
    durationMs = 200000}
end

-- The pending lookup (resolve or search) of a url or uuid, newest first.
local function resolveOf(m, url)
  for n = #m.mock.resolves, 1, -1 do
    local r = m.mock.resolves[n]
    if r.url == url and not r.done then return r, n end
  end
end
local function finish(m, url, res)
  local r = resolveOf(m, url)
  check(r ~= nil, "a lookup of " .. url)
  if not r then return end
  r.done = true
  r.fn(res)
end
local function searchOf(m, uuid)
  for n = #m.mock.searches, 1, -1 do
    local s = m.mock.searches[n]
    if s.o.uuid == uuid and not s.done then return s end
  end
end

local function itemOf(m, url)
  for i, it in ipairs(m.ns.MUSIC.items()) do if it.uri == url then return it, i end end
end

local function tapeP(m) return m.ns.TAPE.player() end
local function openPlayers(m)
  local n = 0
  for _, p in ipairs(m.mock.players) do if not p.closed then n = n + 1 end end
  return n
end

---------------------------------------------------------------- 1. checking: success, failure, sets, radio

do
  local A = machine("A")
  local MUSIC = A.ns.MUSIC
  -- a YouTube link goes in at once, checking, and the lookup's answer replaces the hints
  local n = MUSIC.addLink("https://youtu.be/tap00000001")
  check(n == 1, "a host's YouTube link goes in at once: " .. tostring(n))
  local it = itemOf(A, YT[1])
  check(it and it.k == "yt" and it.checking == true and it.title == "YouTube video" and it.durationMs == 0,
    "the new song is checking with the hint title")
  A.mock.frame()
  check(resolveOf(A, YT[1]) ~= nil, "the host checks its own YouTube song with wum.media.resolve")
  finish(A, YT[1], {items = {{url = YT[1], id = "tap00000001", title = "Real title", duration = 212.4,
    artist = "Channel"}}})
  it = itemOf(A, YT[1])
  check(it and it.checking == nil and it.title == "Real title" and it.artists == "Channel"
    and it.durationMs == 212400, "a checked song takes the listing's title, artist and length")
  -- a failure removes it and says why
  MUSIC.addLink(SC)
  A.mock.frame()
  check(itemOf(A, SC) ~= nil, "the SoundCloud track is in while it is checked")
  finish(A, SC, {error = "network"})
  check(itemOf(A, SC) == nil, "a failed check removes the song")
  local e = lastEvent(A, "music.addResult")
  check(e and e[2] == false and e[3] == "network", "the host is told why its song left")
  -- a lookup that only timed out keeps the track, unchecked, with its hints (the player learns its length)
  MUSIC.addMediaRows({{url = BC, title = "Hint BC"}})
  A.mock.frame()
  finish(A, BC, {error = "timeout"})
  local bc = itemOf(A, BC)
  check(bc and not bc.checking and bc.title == "Hint BC" and bc.durationMs == 0, "a timed-out check keeps the track")
  MUSIC.remove(bc.id)
  -- a set expands into at most 50 songs, each classified again; foreign kinds and duplicates are skipped
  local r1, r2 = MUSIC.addLink(SC_SET)
  check(r1 == 0 and r2 == "listing", "a set waits for its listing: " .. tostring(r1) .. " " .. tostring(r2))
  A.mock.frame()
  local list = {{url = BC, title = "not a SoundCloud track"}}
  for k = 1, 60 do list[#list + 1] = {url = "https://soundcloud.com/someone/t" .. k, title = "T" .. k, duration = 100} end
  finish(A, SC_SET, {items = list})
  local scs = 0
  for _, x in ipairs(MUSIC.items()) do if x.k == "sc" then scs = scs + 1 end end
  check(scs == 50, "a set adds at most 50 songs of its own kind: " .. scs)
  e = lastEvent(A, "music.addResult")
  check(e and e[2] == true and e[4] == 50, "the set's outcome is reported")
  check(itemOf(A, BC) == nil, "a track of another kind in a set's listing is skipped")
  -- archive.org: an item is listed, a file goes in as one track
  check(MUSIC.addLink(IA) == 1 and itemOf(A, IA).k == "ia", "an archive.org file is one song")
  check(select(2, MUSIC.addLink("https://on.soundcloud.com/abc")) == "short-link", "a short link asks for the full one")
  -- radio: the title and tags come from the station search by uuid
  check(MUSIC.addLink(RADIO) == 1, "a station goes in")
  A.mock.frame()
  local s = searchOf(A, UUID)
  check(s ~= nil and s.o.source == "radio", "a station is checked with wum.media.search{source = radio, uuid}")
  if s then
    s.done = true
    s.fn({source = "radio", items = {{url = RADIO, kind = "radio", title = "Jazz FM", tags = "jazz, smooth",
      country = "DE", live = true}}})
  end
  it = itemOf(A, RADIO)
  check(it and it.title == "Jazz FM" and it.artists == "jazz, smooth" and it.live == true and it.checking == nil,
    "the station takes its title and tags and is live")
  check(#errors({A}) == 0, "no errors: " .. table.concat(errors({A}), "; "))
end

-- Phase A: YouTube only; the other kinds are refused with pack-update, on 0.17 even before classify knows them
do
  local A = machine("A", "A")
  check(A.ns.MUSIC.addLink(YT[2]) == 1, "Phase A takes YouTube music")
  check(select(2, A.ns.MUSIC.addLink(SC)) == "pack-update", "Phase A refuses SoundCloud (pack-update)")
  local A17 = machine("A17", "A17")
  check(A17.ns.MUSIC.addLink(YT[2]) == 1, "Melange 0.17 takes YouTube music")
  check(select(2, A17.ns.MUSIC.addLink(SC)) == "pack-update", "Melange 0.17 says pack-update for a SoundCloud link")
  check(select(2, A17.ns.MUSIC.addLink("https://example.com/x")) == "unsupported-url", "other links are unsupported")
end

-- The log names the lane once the pack is ready: the Phase A fallback, Phase B, and again after a pack update
do
  local function laneLines(m)
    local out = {}
    for _, l in ipairs(m.mock.logsOf("info")) do
      if l:find("music lane:", 1, true) then out[#out + 1] = l end
    end
    return out
  end
  local A = machine("A", "A")
  A.mock.frames(130)
  local la = laneLines(A)
  check(#la == 1 and la[1]:find("Phase A fallback", 1, true) ~= nil, "Phase A logs its fallback once: " .. #la)
  A.mock.pack.features = {audio = true, sources = true, search = true, radio = false}
  A.mock.pack.version = "2"
  A.mock.frames(130)
  la = laneLines(A)
  check(#la == 2 and la[2]:find("Phase B", 1, true) ~= nil and la[2]:find("radio off", 1, true) ~= nil,
    "a pack update logs Phase B once")
  local N = machine("N", "B")
  N.mock.pack.state = "missing"
  N.mock.frames(130)
  check(#laneLines(N) == 0, "no lane is logged before the pack is ready")
end

---------------------------------------------------------------- 2. the mixed queue between machines; Holo 1.2.0

do
  local ms = runLobby{{"A"}, {"B"}, {"D", phase = "A17", old = true}}
  local A, B, D = ms[1], ms[2], ms[3]
  local MUSIC = A.ns.MUSIC
  local lib = {}
  for k = 1, 40 do lib[#lib + 1] = song(k) end
  MUSIC.addLocal(lib)
  -- 80 long archive.org files: the pages are cut by bytes
  for k = 1, 80 do
    local u = string.format("https://archive.org/details/gd1977-05-08/%s%03d.mp3", string.rep("x", 120), k)
    check(MUSIC.addMedia(MUSIC.classify(u), {ti = "IA " .. k}) == 1, "archive file " .. k)
  end
  MUSIC.addLink(YT[3])
  step(ms, 2)
  for _, r in ipairs(A.mock.resolves) do
    if not r.done then
      r.done = true
      r.fn({items = {{url = r.url, title = "Checked " .. r.url:sub(-6), duration = 180}}})
    end
  end
  step(ms, 60 * 12)                                    -- the pages leave at the outbox's 6 KB a second
  check(#MUSIC.items() == 121, "the host has 121 songs: " .. #MUSIC.items())
  local pages = MUSIC.pages()
  check(#pages >= 2, "a mixed queue of long urls takes several pages: " .. #pages)
  local bi = B.ns.MUSIC.items()
  check(#bi == 121, "the 1.3 member has every song, Spotify and media: " .. #bi)
  local same = #bi == #MUSIC.items()
  for i, it in ipairs(MUSIC.items()) do
    local x = bi[i]
    same = same and x ~= nil and x.id == it.id and x.uri == it.uri and x.k == it.k and x.title == it.title
      and x.durationMs == it.durationMs
  end
  check(same, "the member's copy is the host's queue, in order, kinds and lengths kept")
  -- Holo 1.2.0 keeps only the Spotify songs (its checkWire drops media items)
  local di = D.ns.MUSIC.items()
  local onlySp = #di == 40
  for _, it in ipairs(di) do onlySp = onlySp and it.uri:match("^spotify:track:") ~= nil end
  check(onlySp, "Holo 1.2.0 sees the 40 Spotify songs only: " .. #di)
  -- a media song plays: D asks for the queue ("mneed") but gets the pages again only when the queue changes
  local yt = itemOf(A, YT[3])
  MUSIC.playItem(yt.id, 0)
  local before = #sentOf(A, "mq", "D")
  step(ms, 60 * 20)
  local after = #sentOf(A, "mq", "D")
  check(after - before <= 3, "a 1.2 member's mneed for a song it cannot show does not loop: " .. (after - before))
  check(#D.mock.logsOf("error") == 0, "Holo 1.2.0 runs without errors: " .. table.concat(errors({D}), "; "))
  -- a member's media add: the host trusts only the url and checks it
  check(B.ns.MUSIC.canAddMedia(), "a 1.3 member of a 1.3 host may add media songs (cap mmd)")
  local ok, how = B.ns.MUSIC.addMediaRows({{url = SC, title = "Hint title", artist = "Hint", durationMs = 5}})
  check(ok == true and how == "sent", "the member's media song goes to the host")
  step(ms, 10)
  local it = itemOf(A, SC)
  check(it and it.by == "NB" and it.byId == "B" and it.checking == true and it.title == "Hint title"
    and it.durationMs == 0, "the host shows the hint while it checks the member's song")
  finish(A, SC, {items = {{url = SC, title = "Real track", duration = 61, artist = "Real artist"}}})
  step(ms, 60 * 12)
  local bx = itemOf(B, SC)
  check(bx and bx.title == "Real track" and bx.durationMs == 61000 and not bx.checking,
    "the member sees the checked song")
  -- a member's link that fails: the member hears it later (a late "maddr")
  B.mock.now = B.mock.now + 2
  B.ns.MUSIC.addLink(BC)
  step(ms, 10)
  finish(A, BC, {error = "unavailable"})
  step(ms, 60 * 12)
  check(itemOf(B, BC) == nil and itemOf(A, BC) == nil, "the failed song left both queues")
  local e = lastEvent(B, "music.addResult")
  check(e and e[2] == false and e[3] == "unavailable", "the member is told its song failed the check")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

---------------------------------------------------------------- 3. repeat and shuffle

do
  local ms = runLobby{{"A"}, {"B"}}
  local A, B = ms[1], ms[2]
  local MUSIC = A.ns.MUSIC
  MUSIC.addLocal{song(1), song(2), song(3)}
  for _, it in ipairs(MUSIC.items()) do it.durationMs = 3000 end
  local ids = {}
  for i, it in ipairs(MUSIC.items()) do ids[i] = it.id end
  step(ms, 2)
  -- repeat one: the same song again at a new epoch
  check(MUSIC.setRepeat(2) == true, "repeat one")
  MUSIC.playItem(ids[3], 0)
  local e0 = MUSIC.state().e
  step(ms, 60 * 3 + 10)
  check(MUSIC.state().i == ids[3] and MUSIC.state().e > e0 and MUSIC.state().s == "play",
    "repeat one plays the song again at a new epoch")
  check(B.ns.MUSIC.repeatMode() == 2, "the member sees repeat one (rp)")
  -- repeat all: after the last song, the first
  MUSIC.setRepeat(1)
  step(ms, 60 * 3 + 10)
  check(MUSIC.state().i == ids[1] and MUSIC.state().s == "play", "repeat all goes back to the first song")
  -- off: the end of the queue stops
  MUSIC.setRepeat(0)
  MUSIC.playItem(ids[3], 0)
  step(ms, 60 * 3 + 10)
  check(MUSIC.state().s == "stop", "without repeat the queue ends")
  -- next() past the end with repeat all wraps
  MUSIC.setRepeat(1)
  MUSIC.playItem(ids[3], 0)
  MUSIC.next()
  check(MUSIC.state().i == ids[1], "next on the last song with repeat all wraps round")
  MUSIC.setRepeat(0)
  -- shuffle: only the songs after the current one move; the member's copy follows the new order
  local more = {}
  for k = 4, 12 do more[#more + 1] = song(k) end
  MUSIC.addLocal(more)
  MUSIC.playItem(MUSIC.items()[2].id, 0)
  local before = {}
  for i, it in ipairs(MUSIC.items()) do before[i] = it.id end
  local mv = MUSIC.version()
  local seq = {3, 1, 4, 1, 5, 2, 6, 5, 3, 5, 1}
  local n = 0
  local function rand(k)
    n = n + 1
    return ((seq[(n - 1) % #seq + 1] - 1) % k) + 1
  end
  check(MUSIC.shuffle(rand) == true, "shuffle")
  local after = {}
  for i, it in ipairs(MUSIC.items()) do after[i] = it.id end
  check(after[1] == before[1] and after[2] == before[2], "the current song and those before it stay")
  local moved, set = false, {}
  for i = 3, #after do
    moved = moved or after[i] ~= before[i]
    set[after[i]] = true
  end
  local all = true
  for i = 3, #before do all = all and set[before[i]] == true end
  check(moved and all and #after == #before, "the songs after the current one are a permutation")
  check(MUSIC.version() > mv, "a shuffle is a new queue version")
  step(ms, 40)
  local bi = B.ns.MUSIC.items()
  local same = #bi == #after
  for i = 1, #after do same = same and bi[i] and bi[i].id == after[i] end
  check(same, "the member's copy is in the shuffled order")
  check(B.ns.MUSIC.shuffled() == true, "the member sees sh")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

---------------------------------------------------------------- 4. TAPE follows the clock

do
  local ms = runLobby{{"A"}, {"B"}}
  local A, B = ms[1], ms[2]
  A.ns.MUSIC.addLink(YT[4])
  step(ms, 2)
  finish(A, YT[4], {items = {{url = YT[4], title = "Song", duration = 240}}})
  local id = itemOf(A, YT[4]).id
  A.ns.MUSIC.playItem(id, 30000)
  step(ms, 20)
  local pa, pb = tapeP(A), tapeP(B)
  check(pa and pa.opts.audioOnly == true and pa.opts.url == YT[4] and pa.opts.paused == true,
    "the host's TAPE opens an audio-only player (Phase B)")
  check(pa and pa.following and pa.followHost == nil and pa.following.p >= 30 and pa.following.p < 31
    and pa.following.s == "play" and pa.following.r == 1, "the host follows its own clock: no hostId, seconds")
  check(pb and pb.opts.audioOnly == true and pb.followHost == "A" and pb.following and pb.following.e ==
    A.ns.MUSIC.state().e, "a member follows the host's clock with the host's id")
  check(pa and pa.vol == nil and pa.opts.volume == 60, "the music opens at musicVolume (60)")
  -- a pause reaches the follow, without a reopen
  A.ns.MUSIC.toggle()
  step(ms, 10)
  check(tapeP(B) == pb and pb.following.s == "pause", "a pause is followed, the player stays")
  A.ns.MUSIC.toggle()
  step(ms, 10)
  -- Mute here closes the player; listening again reopens
  B.ns.MUSIC.setListen(false)
  step(ms, 2)
  check(tapeP(B) == nil and B.ns.TAPE.why() == "muted", "Mute here closes the music player")
  B.ns.MUSIC.setListen(true)
  step(ms, 2)
  check(tapeP(B) ~= nil, "Listen opens it again")
  -- the volume setting
  B.ns.TAPE.setVolume(25)
  step(ms, 2)
  check(tapeP(B).vol == 25, "musicVolume reaches the player")
  -- a stop closes it
  A.ns.MUSIC.stop()
  step(ms, 4)
  check(tapeP(A) == nil and tapeP(B) == nil, "stop closes the music players")
  -- a Spotify song is not TAPE's
  A.ns.MUSIC.addLocal{song(1)}
  A.ns.MUSIC.playItem(itemOf(A, song(1).uri).id, 0)
  step(ms, 4)
  check(tapeP(A) == nil, "TAPE leaves Spotify songs alone")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- Phase A host: Melange 0.17 refuses follow without a hostId, so the host seeks and plays by itself, at 360p
do
  local A = machine("A", "A")
  A.ns.MUSIC.addLink(YT[5])
  A.mock.frame()
  finish(A, YT[5], {items = {{url = YT[5], title = "Song", duration = 240}}})
  A.ns.MUSIC.playItem(itemOf(A, YT[5]).id, 20000)
  A.mock.frames(3)
  local p = tapeP(A)
  check(p and p.opts.quality == 360 and not p.opts.audioOnly, "Phase A opens the shared player at 360p")
  local seek, play = false, false
  for _, c in ipairs(p and p.calls or {}) do
    if c[1] == "seek" and c[2] >= 19.9 and c[2] < 21 then seek = true end
    if c[1] == "play" then play = true end
  end
  check(seek and play and A.ns.TAPE.debug().self == true, "the Phase A host seeks and plays by its own clock")
end

-- Live radio: no follow; play and pause are mirrored; the ICY title reaches the members ("mt")
do
  local ms = runLobby{{"A"}, {"B"}}
  local A, B = ms[1], ms[2]
  A.ns.MUSIC.addLink(RADIO)
  step(ms, 2)
  local s = searchOf(A, UUID)
  s.done = true
  s.fn({items = {{url = RADIO, title = "Radio X", live = true}}})
  A.ns.MUSIC.playItem(itemOf(A, RADIO).id, 0)
  step(ms, 20)
  local pa, pb = tapeP(A), tapeP(B)
  check(pa and pb and pa.following == nil and pb.following == nil and pb.opts.start == nil,
    "a live station is not followed, and opens without a start")
  local played = false
  for _, c in ipairs(pb and pb.calls or {}) do played = played or c[1] == "play" end
  check(played, "the member's station plays with the host")
  A.ns.MUSIC.toggle()
  step(ms, 10)
  check(pb.calls[#pb.calls][1] == "pause", "a pause is mirrored")
  A.ns.MUSIC.toggle()
  step(ms, 10)
  check(tapeP(B) ~= pb, "a station that resumes opens again at its live edge")
  pa = tapeP(A)
  pa._st.icyTitle = "Band - Tune"
  step(ms, 10)
  check(A.ns.MUSIC.nowTitle() == "Band - Tune", "the host reads the ICY title")
  check(B.ns.MUSIC.nowTitle() == "Band - Tune", "the member gets it as mt")
  pa._st.icyTitle = "Band - Next"
  step(ms, 10)
  local mts = #sentOf(A, "mt", "B")
  check(mts == 1, "mt at most every 5 s: " .. mts)
  step(ms, 60 * 6)
  check(B.ns.MUSIC.nowTitle() == "Band - Next", "the next title follows within 5 s")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

-- A song of unknown length: the host's muted probe learns it; with the host listening, its own player does
do
  local A = machine("A")
  A.ns.MUSIC.addLink("https://www.jamendo.com/track/123")
  A.mock.frame()
  finish(A, "https://www.jamendo.com/track/123", {items = {{url = "https://www.jamendo.com/track/123", title = "J"}}})
  local it = itemOf(A, "https://www.jamendo.com/track/123")
  check(it and it.durationMs == 0 and not it.live, "a Jamendo track without a length")
  A.ns.MUSIC.setListen(false)
  A.ns.MUSIC.playItem(it.id, 0)
  A.mock.frames(3)
  check(A.ns.TAPE.probing(), "the host, not listening, probes the song")
  local pr = A.mock.players[#A.mock.players]
  check(pr.opts.mute == true and pr.opts.audioOnly == true, "the probe is muted and audio-only")
  A.mock.emitNow("melange.media", {type = "loaded", duration = 95.5, player = pr:id()})
  check(itemOf(A, "https://www.jamendo.com/track/123").durationMs == 95500, "the probe sets the length")
  check(pr.closed and not A.ns.TAPE.probing(), "and closes")
  -- listening: the host's own player reports the end of a song still of unknown length
  A.ns.MUSIC.setListen(true)
  A.ns.MUSIC.addLink("https://www.jamendo.com/track/456")
  A.mock.frame()
  finish(A, "https://www.jamendo.com/track/456", {items = {{url = "https://www.jamendo.com/track/456", title = "K"}}})
  A.ns.MUSIC.addLocal{song(9)}
  local k = itemOf(A, "https://www.jamendo.com/track/456")
  A.ns.MUSIC.playItem(k.id, 0)
  A.mock.frames(3)
  local p = tapeP(A)
  A.mock.emitNow("melange.media", {type = "ended", reason = "eof", player = p:id()})
  check(A.ns.MUSIC.current() and A.ns.MUSIC.current().uri == song(9).uri, "its end moves the clock on")
end

---------------------------------------------------------------- 5. the video party: arbitration, pause, duck

-- Phase A: one player; the party's video always wins and the music waits
do
  local A = machine("A", "A")
  local MUSIC, PARTY, QUEUE, TAPE = A.ns.MUSIC, A.ns.PARTY, A.ns.QUEUE, A.ns.TAPE
  A.ns.CFG.get("musicDuringVideo")
  A.mock.configValues.musicDuringVideo = "play"
  A.mock.frames(40)
  MUSIC.addLink(YT[6])
  A.mock.frame()
  finish(A, YT[6], {items = {{url = YT[6], title = "Music", duration = 600}}})
  MUSIC.playItem(itemOf(A, YT[6]).id, 0)
  A.mock.frames(3)
  local mp = tapeP(A)
  check(mp ~= nil and openPlayers(A) == 1, "the music holds the single player")
  QUEUE.add(VID)
  check(PARTY.start() == true, "the party starts")
  A.mock.frames(3)
  check(mp.closed and tapeP(A) == nil and TAPE.why() == "video", "the video takes the player; the music waits")
  check(PARTY.player() ~= nil and not PARTY.player().closed, "the party's player is open")
  check(MUSIC.state().s == "play", "with musicDuringVideo = play the host's clock keeps running")
  -- the ended item hands the player back
  A.mock.emitNow("melange.media", {type = "loaded", duration = 10})
  A.mock.frames(30)
  A.mock.emitNow("melange.media", {type = "ended", reason = "eof"})
  A.mock.frames(3)
  check(PARTY.phase() == "ended-item" and PARTY.player() == nil, "the ended item's player is handed over")
  check(tapeP(A) ~= nil and openPlayers(A) == 1, "the music plays again")
  PARTY.stop()
  A.mock.frames(3)
  check(tapeP(A) ~= nil, "after the party the music keeps its player")
  check(#errors({A}) == 0, "no errors: " .. table.concat(errors({A}), "; "))
end

-- Phase B: both play; the music ducks to 30 % under an audible video; with "pause" it pauses and resumes 1 s after
do
  local A = machine("A")
  local MUSIC, PARTY, QUEUE, TAPE = A.ns.MUSIC, A.ns.PARTY, A.ns.QUEUE, A.ns.TAPE
  A.mock.configValues.musicDuringVideo = "play"
  A.mock.frames(40)
  MUSIC.addLink(YT[7])
  A.mock.frame()
  finish(A, YT[7], {items = {{url = YT[7], title = "Music", duration = 600}}})
  MUSIC.playItem(itemOf(A, YT[7]).id, 0)
  A.mock.frames(3)
  local mp = tapeP(A)
  QUEUE.add(VID)
  PARTY.start()
  A.mock.frames(2)
  local vp = PARTY.player()
  check(vp and not vp.opts.audioOnly and not mp.closed and openPlayers(A) == 2, "Phase B: video and music together")
  -- the party ignores the music player's events (they carry its player id)
  A.mock.emitNow("melange.media", {type = "ended", reason = "eof", player = mp:id()})
  check(not vp.closed and PARTY.phase() ~= "ended-item", "the party ignores events of TAPE's player")
  A.mock.frames(2)
  mp = tapeP(A)
  A.mock.emitNow("melange.media", {type = "loaded", duration = 10, player = vp:id()})
  A.mock.frames(30)
  check(PARTY.phase() == "playing", "the video plays: " .. PARTY.phase())
  A.mock.frames(2)
  check(tapeP(A) and tapeP(A).vol == 18, "the music ducks to 30 % of 60: " .. tostring(tapeP(A) and tapeP(A).vol))
  PARTY.setMute(true)
  A.mock.frames(2)
  check(tapeP(A).vol == 60, "a muted video does not duck the music")
  PARTY.setMute(false)
  -- "pause": the host's clock pauses for the video and resumes 1 s after it stops
  A.mock.configValues.musicDuringVideo = "pause"
  A.mock.frames(40)
  check(MUSIC.state().s == "pause", "musicDuringVideo = pause pauses the music for the video")
  PARTY.togglePlay()
  A.mock.frames(20)
  check(MUSIC.state().s == "pause", "not yet")
  A.mock.frames(60 + 10)
  check(MUSIC.state().s == "play", "the music resumes 1 s after the video stopped")
  check(#errors({A}) == 0, "no errors: " .. table.concat(errors({A}), "; "))
end

---------------------------------------------------------------- 6. MUSIC.audible() and the game music

do
  local A = machine("A")
  local MUSIC, TAPE = A.ns.MUSIC, A.ns.TAPE
  check(MUSIC.audible() == false, "nothing plays: not audible")
  MUSIC.addLink(YT[8])
  A.mock.frame()
  finish(A, YT[8], {items = {{url = YT[8], title = "S", duration = 600}}})
  MUSIC.playItem(itemOf(A, YT[8]).id, 0)
  A.mock.frames(2)
  local p = tapeP(A)
  check(MUSIC.audible() == false, "an open but paused player is not audible")
  p._st.paused = false
  A.mock.frames(2)
  check(TAPE.audible() and MUSIC.audible(), "TAPE playing: audible")
  check(A.mock.music.requested == true and A.mock.music.level == nil, "the game music is silenced (gameMusic mute)")
  A.mock.configValues.gameMusic = "duck"
  A.mock.frames(40)
  check(A.mock.music.requested == true and A.mock.music.level == 0.25, "gameMusic duck asks for level 0.25")
  A.mock.configValues.gameMusic = "keep"
  A.mock.frames(40)
  check(A.mock.music.requested == false, "gameMusic keep leaves the game music on")
  A.mock.configValues.gameMusic = "mute"
  A.mock.frames(40)
  TAPE.setVolume(0)
  A.mock.frames(2)
  check(MUSIC.audible() == false and A.mock.music.requested == false, "volume 0: not audible, game music back")
  TAPE.setVolume(60)
  A.mock.frames(2)
  MUSIC.toggle()
  A.mock.frames(2)
  check(MUSIC.audible() == false, "paused: not audible")
end

---------------------------------------------------------------- 7. host migration carries the media songs

do
  local ms = runLobby{{"A"}, {"B"}}
  local A, B = ms[1], ms[2]
  A.ns.MUSIC.addLocal{song(1)}
  A.ns.MUSIC.addLink(YT[9])
  A.ns.MUSIC.addLink(RADIO)
  step(ms, 2)
  finish(A, YT[9], {items = {{url = YT[9], title = "Kept", duration = 100}}})
  local s = searchOf(A, UUID)
  s.done = true
  s.fn({items = {{url = RADIO, title = "Station", live = true}}})
  A.ns.MUSIC.addLink(BC)                               -- still checking when the host leaves
  step(ms, 30)
  check(#B.ns.MUSIC.items() == 4, "the member mirrors 4 songs: " .. #B.ns.MUSIC.items())
  -- A leaves: B owns the lobby
  B.mock.setLobby{lobby = "L", me = "B", owner = "B", isHost = true, phase = "lobby",
    members = {{id = "B", name = "NB", peer = true, me = true, host = true}}}
  step({B}, 3)
  local yt, rd = itemOf(B, YT[9]), itemOf(B, RADIO)
  check(#B.ns.MUSIC.items() == 3 and yt and yt.k == "yt" and yt.durationMs == 100000 and rd and rd.k == "rd"
    and rd.live == true and itemOf(B, BC) == nil, "the new host adopts the media songs; one still checking is left out")
  check(B.ns.MUSIC.playItem(yt.id, 0) == true, "and plays them")
  step({B}, 3)
  check(tapeP(B) ~= nil and tapeP(B).followHost == nil, "the new host's TAPE follows its own clock")
end

---------------------------------------------------------------- 8. the wire checks

do
  local A = machine("A")
  local M = A.ns.MUSIC
  check(M.checkWire({id = 1, k = "yt", u = YT[1], ti = "x", d = 0}) ~= nil, "a YouTube song item")
  check(M.checkWire({id = 1, k = "yt", u = "https://youtu.be/tap00000001", ti = "x", d = 0}) == nil,
    "a non-canonical url is refused")
  check(M.checkWire({id = 1, k = "sc", u = SC_SET, ti = "x", d = 0}) == nil, "a set never travels as a song")
  check(M.checkWire({id = 1, k = "ia", u = IA_ITEM, ti = "x", d = 0}) == nil, "an archive.org item neither")
  check(M.checkWire({id = 1, k = "sc", u = YT[1], ti = "x", d = 0}) == nil, "a kind that does not match its url")
  check(M.checkWire({id = 1, k = "zz", u = SC, ti = "x", d = 0}) == nil, "an unknown kind")
  check(M.checkWire({id = 1, k = "sc", u = SC, ti = "x", d = -1}) == nil, "a negative length")
  local r = M.checkWire({id = 1, k = "rd", u = RADIO, ti = "", d = 5000})
  check(r and r.live == true and r.durationMs == 0 and r.title == "Radio station", "a station is live, no length")
  check(M.checkWire({id = 1, u = song(1).uri, ti = "x", d = 0}) == nil, "Spotify keeps its 1 s minimum")
  check(M.checkWire({id = 1, k = "sp", u = song(1).uri, ti = "x", d = 200000}) ~= nil, "k = sp is Spotify")
  -- a Melange 0.17 member keeps a well-formed song of a kind it does not know (it never opens it)
  local O = machine("O", "A17")
  check(O.ns.MUSIC.checkWire({id = 1, k = "sc", u = SC, ti = "x", d = 1000}) ~= nil,
    "0.17 keeps a SoundCloud song in the list")
  check(O.ns.MUSIC.checkWire({id = 1, k = "sc", u = "http://x/ y", ti = "x", d = 1000}) == nil,
    "but only a well-formed https url")
end

-- Frame cost with a playing media song on a member (TAPE's tick stays cheap)
do
  local ms = runLobby{{"A"}, {"B"}}
  local A, B = ms[1], ms[2]
  A.ns.MUSIC.addLink(YT[1])
  step(ms, 2)
  finish(A, YT[1], {items = {{url = YT[1], title = "S", duration = 600}}})
  A.ns.MUSIC.playItem(itemOf(A, YT[1]).id, 0)
  step(ms, 30)
  local worst = 0
  for _ = 1, 30 do
    step(ms, 1)
    worst = math.max(worst, B.mock.instructionCount)
  end
  print("music lane + TAPE per frame (member): worst " .. worst .. " instructions")
  check(worst < 20000, "a member's frame stays cheap: " .. worst)
end

os.remove(OLD)
if fails > 0 then
  io.stderr:write("test_tape: " .. fails .. " check(s) failed\n")
  os.exit(1)
end
print("test_tape: all checks passed")
