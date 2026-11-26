-- The Music tab redesign and the search modal (Holo 1.3, src/87_music_ui.lua and 88_search_ui.lua): the layout at
-- uiScale 80, 100 and 130 (no overlap, inside the panel, hit-testing), the Link bar, Search (sources, radio tags,
-- results, +, Add all, More, the 1.5 s limit), the Spotify modal, repeat, shuffle and volume, and Melange 0.17
-- (no Search; Link still adds YouTube).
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

local function machine(id, phase)
  local wum, mock = MW.new()
  install018(wum, mock, phase or "B")
  wum._holoTest = {}
  local _, ok, err = MW.load("mod/client/init.lua", wum)
  check(ok, id .. ": init.lua runs: " .. tostring(err))
  local m = {id = id, wum = wum, mock = mock, ns = wum._holoTest.ns, sent = 0, events = {}}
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
  for _, s in ipairs(specs) do ms[#ms + 1] = machine(s[1], s.phase) end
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

---------------------------------------------------------------- helpers

local function regions(m)
  local out = {}
  for _, r in ipairs(m.mock.regions()) do out[r.id] = r end
  return out
end
local function clickId(m, id)
  local r = regions(m)[id]
  if not r then return nil end
  return m.mock.click((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2)
end
local function press(m, id, frames)
  local hit = clickId(m, id)
  m.mock.frames(frames or 2)
  return hit == id
end
local function texts(m)
  local out = {}
  for _, c in ipairs(m.mock.drawOf("hudText")) do out[#out + 1] = tostring(c.args[3]) end
  return table.concat(out, "\n")
end
local function has(m, s) return texts(m):find(s, 1, true) ~= nil end

local function open(m, scale)
  m.mock.cursorSource = "frontend"
  m.mock.cursorPos = {2, 2}
  if scale and scale ~= 100 then
    m.wum.config.set("uiScale", scale)
    m.mock.frames(31)
  end
  m.ns.PARTY.setSetup(true)
  m.ns.SETUP.setTab("music")
  m.mock.frames(40)
end

local CONTAINERS = {["setup.panel"] = true, ["music.list"] = true, ["music.search.modal"] = true,
  ["music.search.list"] = true, ["music.spot.modal"] = true, ["music.lib"] = true, ["music.dev"] = true}

-- Every music control sits inside the panel and no two of them overlap (row buttons overlap their row's region only).
local function layoutOk(m, what, prefix)
  local rs = regions(m)
  local p = rs["setup.panel"]
  check(p ~= nil, what .. ": the panel")
  if not p then return end
  local ids = {}
  for id, r in pairs(rs) do
    if id:sub(1, #prefix) == prefix and not CONTAINERS[id] then
      ids[#ids + 1] = id
      check(r.x0 >= p.x0 - 1 and r.x1 <= p.x1 + 1 and r.y0 >= p.y0 - 1 and r.y1 <= p.y1 + 1,
        what .. ": " .. id .. " inside the panel")
    end
  end
  table.sort(ids)
  for i = 1, #ids do
    for j = i + 1, #ids do
      local a, b = rs[ids[i]], rs[ids[j]]
      local over = a.x0 < b.x1 - 0.5 and b.x0 < a.x1 - 0.5 and a.y0 < b.y1 - 0.5 and b.y0 < a.y1 - 0.5
      check(not over, what .. ": " .. ids[i] .. " and " .. ids[j] .. " do not overlap")
    end
  end
end

---------------------------------------------------------------- 1. the Music tab at three scales

for _, scale in ipairs{80, 100, 130} do
  local A = machine("A")
  A.ns.MUSIC.addLocal({{uri = "spotify:track:" .. string.format("%022d", 1), name = "Song 1", artists = "Artist",
    durationMs = 200000}})
  A.ns.MUSIC.addMediaRows({{url = RADIO, title = "Jazz FM", artist = "jazz", live = true}})
  A.mock.frames(2)
  local r = searchOf(A, UUID)
  if r then r.done = true; r.fn({items = {{url = RADIO, title = "Jazz FM", live = true}}}) end
  open(A, scale)
  local tag = "uiScale " .. scale
  layoutOk(A, tag, "music.")
  check(has(A, "Up next (2)") and has(A, "Nothing playing"), tag .. ": the tab draws")
  check(regions(A)["music.search"] ~= nil and regions(A)["music.addlink"] ~= nil and regions(A)["music.spot"] ~= nil
    and regions(A)["music.browse"] ~= nil, tag .. ": Link, Search, Spotify and the library")
  check(regions(A)["music.shuffle"] and regions(A)["music.repeat"] and regions(A)["music.volume"]
    and regions(A)["music.listen"], tag .. ": shuffle, repeat, volume, Mute")
  -- hit-testing: the centre of a control reaches it
  check(press(A, "music.spot"), tag .. ": click the Spotify button")
  check(A.ns.MUI.spotifyOpen() and regions(A)["music.spot.modal"], tag .. ": the Spotify modal opens")
  A.ns.MUI.closeModals()
  A.mock.frames(2)
  check(press(A, "music.repeat") and A.ns.MUSIC.repeatMode() == 1, tag .. ": repeat cycles to all")
  check(press(A, "music.repeat") and A.ns.MUSIC.repeatMode() == 2, tag .. ": then one")
  check(press(A, "music.repeat") and A.ns.MUSIC.repeatMode() == 0, tag .. ": then off")
  check(press(A, "music.shuffle"), tag .. ": click shuffle")
  check(A.ns.MUSIC.shuffled() == true, tag .. ": the queue is shuffled")
  local v = regions(A)["music.volume"]
  A.mock.click(v.x0 + (v.x1 - v.x0) * 0.25, (v.y0 + v.y1) / 2)
  A.mock.frames(2)
  check(math.abs(A.ns.TAPE.volume() - 25) <= 3, tag .. ": volume " .. A.ns.TAPE.volume())
  check(press(A, "music.search"), tag .. ": click Search")
  check(A.ns.MUI.searchOpen() and regions(A)["music.search.modal"], tag .. ": the search modal opens")
  layoutOk(A, tag .. " search", "music.search")
  check(#errors{A} == 0, tag .. ": no errors: " .. table.concat(errors{A}, "; "))
end

---------------------------------------------------------------- 2. Link

do
  local A = machine("A")
  open(A)
  local box = A.ns.MUI.linkBox()
  check(select(1, A.ns.MUI.linkLabel("")) == "Paste a YouTube, SoundCloud, Bandcamp or archive.org link", "empty hint")
  check(select(1, A.ns.MUI.linkLabel(SC_SET)) == "SoundCloud set", "classify: set")
  check(select(1, A.ns.MUI.linkLabel(BC)) == "Bandcamp track", "classify: Bandcamp")
  check(select(1, A.ns.MUI.linkLabel(IA_ITEM)) == "Archive item", "classify: archive item")
  check(select(1, A.ns.MUI.linkLabel("https://example.com/x")) == "Holo cannot play that link", "classify: unsupported")
  check(select(1, A.ns.MUI.linkLabel("https://on.soundcloud.com/abc")) == "Paste the full SoundCloud link, not the short one",
    "classify: short link")
  press(A, "music.link.box")
  check(A.mock.focused(), "the link box takes focus")
  A.mock.emitNow("melange.input.paste", {text = SC})
  A.mock.frames(2)
  check(has(A, "SoundCloud track") and regions(A)["music.addlink"] ~= nil, "the live label names the link")
  check(press(A, "music.addlink"), "click Add")
  check(#A.mock.resolves == 1 and A.mock.resolves[1].url == SC, "the host checks the link")
  check(box.text == "", "the box is cleared")
  finish(A, SC, {items = {{url = SC, title = "A track", duration = 100}}})
  A.mock.frames(2)
  check(A.ns.MUSIC.count() == 1 and has(A, "A track") and has(A, "SC"), "the song is listed with its badge")
  box.text, box.caret = YT[1], #YT[1]
  press(A, "music.link.box")
  A.mock.emitNow("melange.input.key", {key = "RETURN", down = true})
  A.mock.frames(2)
  check(#A.mock.resolves == 2, "Enter adds")
  check(#errors{A} == 0, "no errors")
end

---------------------------------------------------------------- 3. Search

do
  local A = machine("A")
  local probes, base = 0, A.wum.media.search
  A.wum.media.search = function(o, fn)
    if o.source == "jamendo" then probes = probes + 1; return nil, "no-key" end
    return base(o, fn)
  end
  open(A)
  check(press(A, "music.search"), "open Search")
  local S = A.ns.MUI.search()
  check(regions(A)["music.search.src.youtube"] and regions(A)["music.search.src.radio"]
    and regions(A)["music.search.src.archive"] and regions(A)["music.search.src.jamendo"] == nil,
    "tabs: no Jamendo without a client id")
  check(probes == 1, "Jamendo is probed once")
  check(press(A, "music.search.src.radio"), "Radio tab")
  check(regions(A)["music.search.tag.jazz"] ~= nil, "tag chips")
  A.mock.frames(100)                       -- the 1.5 s limit
  check(press(A, "music.search.tag.jazz"), "click jazz")
  local s = A.mock.searches[#A.mock.searches]
  check(s.o.source == "radio" and s.o.tag == "jazz" and s.o.q == "", "a radio tag search")
  s.fn({source = "radio", items = {{url = RADIO, kind = "radio", title = "Jazz FM", artist = "", live = true,
    bitrate = 128, codec = "mp3", country = "DE", tags = "jazz,smooth jazz"}}})
  A.mock.frames(2)
  check(has(A, "Jazz FM") and has(A, "LIVE · 128k MP3 · DE"), "the result row shows LIVE, bitrate, codec and country")
  check(has(A, "jazz, smooth jazz"), "a station's tags stand in for its artist")
  check(press(A, "music.search.add.1"), "click +")
  A.mock.frames(2)
  local u = searchOf(A, UUID)
  check(u ~= nil, "the host checks the station")
  if u then u.done = true; u.fn({items = {{url = RADIO, title = "Jazz FM", tags = "jazz", live = true}}}) end
  local it = A.ns.MUSIC.items()[1]
  check(it and it.k == "rd" and it.live == true, "a LIVE station row is queued")
  A.mock.frames(2)
  check(regions(A)["music.search.add.1"] == nil, "the queued result shows a tick, not a +")
  -- a second search inside 1.5 s waits
  local n = #A.mock.searches
  S.box.text = "chill"
  press(A, "music.search.go")
  check(#A.mock.searches == n, "a search within 1.5 s is refused")
  check(has(A, "Wait a moment between searches"), "and says so")
  A.mock.frames(100)
  press(A, "music.search.go")
  check(#A.mock.searches == n + 1, "later it runs")
  A.mock.searches[#A.mock.searches].fn({error = "network"})
  A.mock.frames(2)
  check(has(A, "Couldn't reach Radio Browser"), "network error text")
  -- archive: licence badges, More, Add all
  press(A, "music.search.src.archive")
  A.mock.frames(100)
  S.box.text = "dead"
  press(A, "music.search.go")
  s = A.mock.searches[#A.mock.searches]
  check(s.o.source == "archive" and s.o.q == "dead", "an archive search")
  s.fn({source = "archive", next = true, items = {
    {url = IA_ITEM, kind = "archive", title = "Live 1977", artist = "Grateful Dead", licence = "", tags = "etree"},
    {url = "https://archive.org/details/other", kind = "archive", title = "Netlabel", artist = "Someone",
      licence = "https://creativecommons.org/licenses/by-nc/4.0/"}}})
  A.mock.frames(2)
  check(has(A, "Etree") and has(A, "CC BY-NC"), "licence badges")
  check(regions(A)["music.search.more"] and regions(A)["music.search.all"], "More and Add all")
  A.mock.frames(100)
  press(A, "music.search.more")
  check(A.mock.searches[#A.mock.searches].o.offset == 20, "More pages by 20")
  check(press(A, "music.search.all"), "click Add all")
  check(#A.mock.resolves >= 2, "both archive items are checked")
  check(press(A, "music.search.close") and not A.ns.MUI.searchOpen(), "close")
  check(#errors{A} == 0, "no errors: " .. table.concat(errors{A}, "; "))
end

---------------------------------------------------------------- 3b. long result lists show whole rows only

for _, scale in ipairs{80, 130} do
  local A = machine("A")
  open(A, scale)
  check(press(A, "music.search"), scale .. ": Search")
  check(press(A, "music.search.src.radio"), scale .. ": Radio tab")
  A.mock.frames(100)
  check(press(A, "music.search.tag.jazz"), scale .. ": jazz")
  local items = {}
  for k = 1, 25 do
    items[k] = {url = string.format("radio:96062a7b-0601-11e8-ae97-%012d", k), kind = "radio", title = "Station " .. k,
      live = true, tags = "jazz"}
  end
  A.mock.searches[#A.mock.searches].fn({source = "radio", items = items, next = true})
  A.mock.frames(2)
  local rs = regions(A)
  local list = rs["music.search.list"]
  local shown, firstShown = 0, nil
  for k = 1, 25 do
    local r = rs["music.search.add." .. k]
    if r then
      shown = shown + 1
      firstShown = firstShown or k
      check(r.y1 <= list.y1 and r.y0 >= list.y0, scale .. ": row " .. k .. "'s + inside the list")
    end
  end
  check(shown >= 4 and firstShown == 1, scale .. ": whole rows from the first (" .. shown .. ")")
  check(has(A, "Station " .. shown .. "\n") and not has(A, "Station " .. (shown + 1) .. "\n"),
    scale .. ": no half row under the last one")
  A.mock.emitNow("melange.input.wheel", {region = "music.search.list", delta = -1})
  A.mock.frames(2)
  check(regions(A)["music.search.add.1"] == nil and regions(A)["music.search.add.2"] ~= nil
    and regions(A)["music.search.add." .. (shown + 1)] ~= nil, scale .. ": the wheel scrolls one row")
  check(#errors{A} == 0, scale .. ": no errors: " .. table.concat(errors{A}, "; "))
end

---------------------------------------------------------------- 4. Melange 0.17: no Search, Link adds YouTube

do
  local A = machine("A", "A17")
  open(A)
  check(regions(A)["music.search"] == nil, "no Search button on 0.17")
  check(A.ns.MUI.searchAvailable() == false, "search is not available")
  check(A.ns.MUI.openSearch() == false and not A.ns.MUI.searchOpen(), "the modal cannot open")
  local box = A.ns.MUI.linkBox()
  box.text, box.caret = YT[1], #YT[1]
  A.mock.frames(2)
  check(has(A, "YouTube video"), "the link is classified")
  check(press(A, "music.addlink"), "Add")
  check(#A.mock.resolves == 1 and A.mock.resolves[1].url == YT[1], "YouTube still adds")
  box.text, box.caret = SC, #SC
  A.mock.frames(2)
  check(has(A, "That needs Melange 0.18"), "a SoundCloud link asks for the update")
  check(#errors{A} == 0, "no errors")
end

---------------------------------------------------------------- 4b. Melange 0.18 with media pack v1: the update link

do
  local A = machine("A", "A")
  local pk = A.mock.pack
  pk.updateAvailable, pk.downloadMB = true, 8
  local installs = 0
  -- 0.18: install() on a ready v1 pack with an update starts the update (state "updating"), from a click only
  A.wum.media.install = function()
    installs = installs + 1
    pk.state, pk.progress = "updating", 0.25
    return true
  end
  open(A)
  check(has(A, "Update the media pack for radio and more (8 MB)"), "the update link shows")
  check(A.ns.MUI.packUpdate() == "offer", "packUpdate offers")
  local box = A.ns.MUI.linkBox()
  box.text, box.caret = SC, #SC
  A.mock.frames(2)
  press(A, "music.addlink")
  A.mock.frames(2)
  check(has(A, "That needs the media pack update"), "a SoundCloud add points at the update")
  check(press(A, "music.packupdate") and installs == 1, "the click starts the update")
  A.mock.frames(2)
  check(has(A, "Updating the media pack 25%") and regions(A)["music.packupdate"] == nil, "the progress replaces the link")
  pk.state, pk.updateAvailable, pk.proto = "ready", nil, 2
  pk.features = {audio = true, sources = true, search = true, radio = true}
  A.mock.frames(2)
  check(not has(A, "Update the media pack") and not has(A, "Updating the media pack") and A.ns.MUI.packUpdate() == nil,
    "nothing once the pack is updated")
  layoutOk(A, "pack update", "music.")
  check(#errors{A} == 0, "no errors: " .. table.concat(errors{A}, "; "))
end

do -- Melange 0.17 (no updateAvailable): no link
  local A = machine("A", "A17")
  open(A)
  check(A.ns.MUI.packUpdate() == nil and regions(A)["music.packupdate"] == nil, "no update link on 0.17")
end

---------------------------------------------------------------- 5. a member

do
  local ms = runLobby{{"A"}, {"B"}}
  local A, B = ms[1], ms[2]
  open(B)
  check(regions(B)["music.prev"] == nil and regions(B)["music.shuffle"] == nil, "a member has no transport")
  check(regions(B)["music.listen"] ~= nil and regions(B)["music.volume"] ~= nil, "but Mute and volume")
  A.ns.MUSIC.addMediaRows({{url = SC, title = "Song", artist = "Art"}})
  step(ms, 3)
  finish(A, SC, {items = {{url = SC, title = "Song", duration = 100}}})
  step(ms, 20)
  B.mock.frames(2)
  check(has(B, "Up next (1)") and has(B, "Song"), "the member lists the host's queue")
  check(#errors(ms) == 0, "no errors: " .. table.concat(errors(ms), "; "))
end

if fails > 0 then
  io.stderr:write("test_musicui: " .. fails .. " check(s) failed\n")
  os.exit(1)
end
print("test_musicui: all checks passed")
