-- music (Holo 1.1): the party's Spotify music lane. Its host is the lobby owner (or this machine without a lobby),
-- with or without a video party. The host keeps the music queue and an abstract clock ms = {e, i, s, p, a} (epoch,
-- item id, "play"|"pause"|"stop", position ms, the host's U.now() at which p holds) and needs no Spotify itself.
-- Every machine that listens, the host included, follows that clock on its OWN Spotify device (SPOT); the others see
-- what plays. Hiding or minimising the player, closing the panel, a video ending or a video party ending never stop
-- the music: only Stop, the end of the music queue, leaving the lobby or the lobby changing hands do (nothing here
-- listens to PARTY's end, LAYOUT or the setup panel).
-- Wire (all ignored by Holo 1.0.x): "mq" queue pages and "ms" state (host -> all), "madd" / "mrm" / "mneed"
-- (member -> host), "maddr" (host -> member). Bus events: "music.changed", "music.addResult" (ok, why, count),
-- "music.detached" (the user took over in Spotify; offer "Follow again").
-- Shared control (Holo 1.3): "mrm" follows the host's whoRemoves through PARTY (the policy, lock, rates, notices and
-- undo of design 4 are PARTY's); removing the playing song skips to the next. A Holo 1.2 member's "mneed" is answered
-- only when the queue changed since its last copy, so a song it cannot show never starts a page loop.
-- Media music (Holo 1.3, design 5): one mixed queue. An item's k is nil for Spotify ("sp" or absent on the wire) or
-- "yt", "sc", "bc", "ia", "jm", "rd" for a wum.media link (YouTube, SoundCloud, Bandcamp, archive.org, Jamendo, a
-- Radio Browser station), played by TAPE (48_tape.lua) on every listener with the media pack; lv marks a live item and
-- d = 0 an unknown length. Holo 1.2's checkWire drops them, which is the intended degradation. The host checks every
-- media add itself (MUSIC.addMedia: classify, then wum.media.resolve, or the radio search by uuid); sets, albums,
-- archive.org items and YouTube playlists expand into at most 50 songs, and a failed check removes the item. The clock
-- gains rp (repeat: 0 off, 1 all, 2 one) and sh (the queue is as the last shuffle left it); "mt" {i, nt} carries a
-- radio's now-playing title from the host's own player.
do
  local MAX_ITEMS, MEMBER_MAX = 200, 50
  local TITLE, ARTISTS, BY = 80, 80, 32
  local MAX_DUR, MIN_DUR = 7200000, 1000
  local PAGE_BYTES, MAX_PAGES = 7000, 64
  local ADD_CHUNK = 20
  local HEARTBEAT = 5000             -- host: unreliable "ms" while playing
  local MQ_DEBOUNCE = 300
  local MADD_EVERY, MADD_BURST = 400, 3   -- host, per member: a "madd" token per 0.4 s, at most 3 saved
  local MNEED_ACCEPT = 5000          -- host, per member
  local REPLY_BACKLOG = 16           -- host: no more "maddr" to a member while this many unkeyed messages wait for it
  local RATE_TRIES = 5               -- peer: a chunk the host refused for the rate is sent again this many times
  local ADD_TOAST_EVERY = 3000
  local NEED_EVERY = 3000            -- peer: "mneed" at most this often
  local ADD_EVERY = 1000             -- peer: one MUSIC.add per second
  local CHUNK_EVERY = 600            -- peer: one "madd" chunk per 0.6 s (the host takes one per 0.4 s, 3 at once)
  local ADD_WAIT = 45000
  local POLL_PLAY, POLL_PAUSE = 3000, 10000
  local DRIFT_MAX, SEEK_HOLD = 1500, 8000
  local OVERRIDE_GRACE = 4000        -- ms after Holo's own action before a different playback counts as the user's
  local END_SLACK = 250
  local RESUME_AFTER = 1000          -- host: the video must be off this long before auto-paused music resumes
  local PLAY_TRIES = 3               -- follower: plays of one song that failed for a passing reason, then it waits
  local PAUSE_RETRY, PAUSE_GIVEUP = 1500, 15000   -- follower: a pause that did not go through is sent again
  local PAUSE_BUSY_GIVEUP = 35000    -- ... longer while Holo's request cap is full (SPOT frees a slot within 30 s)
  -- Request errors that pass: the request is worth sending again later ("busy" also when Holo's own cap is full).
  local PASSING = {busy = true, rate = true, network = true, timeout = true, server = true}
  MUSIC.MAX_ITEMS, MUSIC.MEMBER_MAX, MUSIC.ADD_CHUNK = MAX_ITEMS, MEMBER_MAX, ADD_CHUNK
  local KIND_OF = {youtube = "yt", soundcloud = "sc", bandcamp = "bc", archive = "ia", jamendo = "jm", radio = "rd"}
  local KIND_NAME = {}
  for name, k in pairs(KIND_OF) do KIND_NAME[k] = name end
  local KIND_TITLE = {yt = "YouTube video", sc = "SoundCloud track", bc = "Bandcamp track", ia = "Archive track",
    jm = "Jamendo track", rd = "Radio station"}
  local URL_MAX = 1024
  local SET_MAX = 50                 -- a set, album, archive.org item or YouTube playlist adds at most this many songs
  local VERIFY_OWN = 2               -- host: its own media checks (wum.media.resolve or search) in flight
  local VERIFY_WAIT = 60000          -- host: a check that found no free lookup for this long fails
  local MEMBER_SETS = 3              -- host: a member's sets waiting for their listing at once
  local MT_EVERY = 5000              -- host: the radio's now-playing title ("mt") at most this often
  MUSIC.KIND_OF, MUSIC.KIND_NAME, MUSIC.KIND_TITLE, MUSIC.SET_MAX = KIND_OF, KIND_NAME, KIND_TITLE, SET_MAX

  local items, mv, nextId = {}, 0, 1
  local partial = nil
  local epoch = 0
  local ms = {e = 0, i = 0, s = "stop", p = 0, a = U.now(), rp = 0}
  local dirtyAt, lastBeat = nil, -1e9
  local repeatMode, shuffledMv = 0, nil   -- host: rp, and the queue version the last shuffle made
  local verify, verifyOwn, gen = {}, 0, 0 -- host: media checks waiting or in flight; gen drops answers of a past lobby
  local nowTitle, mtAt, mtDirty = nil, -1e9, false   -- {i, nt}: the radio's now-playing title
  local members = {}                 -- host: id -> {addAt, rmAt, needAt, toastAt}
  local autoPaused, override, vidWas, vidOffAt = false, nil, false, nil
  -- peer
  local lastNeed, lastAdd = -1e9, -1e9
  local pendingAdds, nextAddN, chunks, lastChunk = {}, 1, {}, -1e9
  -- follower
  local owned = nil                  -- {uri, e, at, playing}: the track Holo started on this machine's device
  local issued = nil                 -- {e, uri}: the state Holo last acted on (no retry within one epoch)
  local lastPb, lastPoll, polling = nil, -1e9, false
  local lastSeek, lastAction = -1e9, -1e9
  local detached, notPremium, lastError, backoffUntil = false, false, nil, -1e9
  local playTry = nil                -- {e, uri, n, at}: the last play failed for a passing reason; again at `at`
  local wantPause = nil              -- {since, next, giveup}: a pause of Holo's track that has not gone through yet
  local wasFollow = false

  local function toast(text, kind) U.emit("party.toast", text, kind or "info") end
  local function changed() U.emit("music.changed") end

  ---------------------------------------------------------------- reads

  function MUSIC.items() return items end
  function MUSIC.count() return #items end
  function MUSIC.version() return mv end
  function MUSIC.state() return ms end
  function MUSIC.isHost() return NET.isHost() end

  function MUSIC.indexOf(id)
    for i, it in ipairs(items) do
      if it.id == id then return i end
    end
  end

  function MUSIC.find(id)
    local i = MUSIC.indexOf(id)
    return i and items[i]
  end

  -- The item of ms.i, or nil. Cached per (items table, version, id): the follower, the chip and the game-music check
  -- read it every frame.
  local curItems, curMv, curI, curIt = nil, nil, nil, nil
  function MUSIC.current()
    if ms.i == 0 then return nil end
    if curItems ~= items or curMv ~= mv or curI ~= ms.i then
      curItems, curMv, curI, curIt = items, mv, ms.i, MUSIC.find(ms.i)
    end
    return curIt
  end

  -- Position of a state in ms at this machine's now; hostOffset turns this machine's clock into the host's.
  function MUSIC.pos(st, hostOffset)
    if st.s == "play" then return st.p + (U.now() + (hostOffset or 0) - st.a) end
    return st.p
  end

  -- This machine's clock to the host's (ms), or nil before the peer bus has a clock sample of the host: the two
  -- clocks are unrelated until then, so nothing plays or seeks by them.
  local function hostOffset()
    if NET.isHost() then return 0 end
    local c = NET.clock(NET.hostId())
    return c and U.num(c.offset) or nil
  end

  -- The current position in ms, inside the current item (the state's own position until the host's clock is known).
  function MUSIC.position()
    local it = MUSIC.current()
    local off = hostOffset()
    local p = off and MUSIC.pos(ms, off) or ms.p
    if it and it.durationMs > 0 then p = math.min(p, it.durationMs) end
    return math.max(0, p)
  end
  MUSIC.hostOffset = hostOffset

  ---------------------------------------------------------------- items and their wire form

  -- A Spotify track URI: "spotify:track:" and a 22-character base-62 id.
  function MUSIC.validUri(u)
    return type(u) == "string" and #u == 36 and u:match("^spotify:track:[0-9A-Za-z]+$") ~= nil
  end

  -- True for a Spotify item (k absent), false for a media item.
  function MUSIC.isSpotify(it) return it ~= nil and it.k == nil end

  -- wum.media.classify with the audio kinds (Melange 0.18); an older Melange ignores the option and knows YouTube and
  -- magnet links only. Never raises.
  local function classifyAudio(u)
    if type(u) ~= "string" or #u > 4096 then return nil, "unsupported-url" end
    local ok, c, why = pcall(wum.media.classify, u, {audio = true})
    if not ok then return nil, "unsupported-url" end
    if type(c) ~= "table" then return nil, type(why) == "string" and why or "unsupported-url" end
    return c
  end
  MUSIC.classify = classifyAudio

  -- Whether this machine's Melange classifies the audio kinds (0.18); probed once with a well-formed station.
  local knowsAudio = nil
  local function coreKnowsAudio()
    if knowsAudio == nil then
      knowsAudio = classifyAudio("radio:00000000-0000-4000-8000-000000000000") ~= nil
    end
    return knowsAudio
  end

  -- A link of the audio kinds as Melange before 0.18 sees it: the user can be told to update, not "unsupported".
  local AUDIO_HOSTS = {"^https?://[%w%.]*soundcloud%.com/", "^https?://[%w%-]+%.bandcamp%.com/",
    "^https?://[%w%.]*archive%.org/details/", "^https?://[%w%.]*jamendo%.com/"}
  function MUSIC.looksAudio(text)
    if type(text) ~= "string" then return false end
    text = text:match("^%s*(.-)%s*$"):lower()
    for _, pat in ipairs(AUDIO_HOSTS) do
      if text:match(pat) then return true end
    end
    return false
  end

  -- A checked media item {k, uri, title, artists, durationMs, live} or nil. u must be the canonical form of one
  -- track (a set, an album or a playlist is listed by the host before it enters the queue). A Melange that does not
  -- know a kind (before 0.18) keeps a well-formed item for the list but never opens it (TAPE checks the pack first).
  function MUSIC.checkMedia(k, u, ti, ar, d, lv)
    local kind = KIND_NAME[k]
    if not kind or type(u) ~= "string" or #u < 8 or #u > URL_MAX then return nil end
    if math.type(d) ~= "integer" or d < 0 or d > MAX_DUR then return nil end
    local c = classifyAudio(u)
    if c then
      if c.kind ~= kind or c.url ~= u or c.list == true then return nil end
      if kind == "youtube" and not c.id then return nil end
    elseif kind == "youtube" or coreKnowsAudio() then
      return nil
    elseif kind == "radio" then
      if not u:match("^radio:%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") then return nil end
    elseif not u:match("^https://[%w%.%-]+/[%w%-%._~/%%]+$") then
      return nil
    end
    local title = U.trim(ti, TITLE)
    if title == "" then title = KIND_TITLE[k] end
    local live = lv == true or (c ~= nil and c.live == true) or kind == "radio"
    return {k = k, uri = u, title = title, artists = U.trim(ar, ARTISTS), durationMs = live and 0 or d,
      live = live or nil}
  end

  -- A checked item {uri, title, artists, durationMs[, k, live]} or nil: Spotify without k (or "sp"), else media.
  function MUSIC.checkItem(u, ti, ar, d, k, lv)
    if k ~= nil and k ~= "sp" then return MUSIC.checkMedia(k, u, ti, ar, d, lv) end
    if not MUSIC.validUri(u) then return nil end
    if math.type(d) ~= "integer" or d < MIN_DUR or d > MAX_DUR then return nil end
    local title = U.trim(ti, TITLE)
    if title == "" then title = "Spotify track" end
    return {uri = u, title = title, artists = U.trim(ar, ARTISTS), durationMs = d}
  end

  local function toWire(it)
    return {id = it.id, u = it.uri, ti = it.title, ar = it.artists, d = it.durationMs, b = it.by, bi = it.byId,
      k = it.k, lv = it.live or nil, ck = it.checking or nil}
  end

  -- A copy of an item under a new id (adoption, undo), attribution kept.
  local function copyItem(x, id)
    return {id = id, uri = x.uri, title = x.title, artists = x.artists, durationMs = x.durationMs, by = x.by,
      byId = x.byId, k = x.k, live = x.live}
  end

  function MUSIC.checkWire(w)
    if type(w) ~= "table" or math.type(w.id) ~= "integer" or w.id < 1 then return nil end
    local it = MUSIC.checkItem(w.u, w.ti, w.ar, w.d, w.k, w.lv)
    if not it then return nil end
    it.id = w.id
    if it.k and w.ck == true then it.checking = true end
    local b = U.trim(w.b, BY)
    if b ~= "" then it.by = b end
    if type(w.bi) == "string" and #w.bi > 0 and #w.bi <= 32 then it.byId = w.bi end
    return it
  end

  local function countBy(id)
    local n = 0
    for _, it in ipairs(items) do
      if it.byId == id then n = n + 1 end
    end
    return n
  end

  local function hasUri(uri)
    for _, it in ipairs(items) do
      if it.uri == uri then return true end
    end
    return false
  end

  local function queueChanged()
    mv = mv + 1
    dirtyAt = dirtyAt or U.now()
    changed()
  end

  function MUSIC.pages()
    local pages, page, bytes = {}, {}, 0
    for _, it in ipairs(items) do
      local w = toWire(it)
      local b = NET.sizeOf(w)
      if #page > 0 and (bytes + b > PAGE_BYTES or #page >= 100) then
        pages[#pages + 1] = page
        page, bytes = {}, 0
      end
      page[#page + 1] = w
      bytes = bytes + b
    end
    pages[#pages + 1] = page
    local out = {}
    for i, p in ipairs(pages) do
      out[i] = {t = "mq", mv = mv, page = i, pages = #pages, items = p, cur = ms.i}
    end
    return out
  end

  -- Peer: one "mq" page; true once a whole version arrived (the mirror is swapped), false while pages are missing,
  -- nil for a bad or stale page.
  function MUSIC.acceptPage(m)
    local v, page, pages = m.mv, m.page, m.pages
    if math.type(v) ~= "integer" or math.type(page) ~= "integer" or math.type(pages) ~= "integer" then return nil end
    if pages < 1 or pages > MAX_PAGES or page < 1 or page > pages or type(m.items) ~= "table" then return nil end
    if v == mv and not partial then return nil end
    if not partial or partial.mv ~= v or partial.pages ~= pages then
      partial = {mv = v, pages = pages, got = {}, n = 0}
    end
    if not partial.got[page] then
      local list = {}
      for _, w in ipairs(m.items) do
        local it = MUSIC.checkWire(w)
        if it then list[#list + 1] = it end
        if #list >= MAX_ITEMS then break end
      end
      partial.got[page], partial.n = list, partial.n + 1
    end
    if partial.n < pages then return false end
    local new, seen = {}, {}
    for p = 1, pages do
      for _, it in ipairs(partial.got[p]) do
        if #new < MAX_ITEMS and not seen[it.id] then
          seen[it.id] = true
          new[#new + 1] = it
        end
      end
    end
    items, mv, partial = new, v, nil
    changed()
    return true
  end

  ---------------------------------------------------------------- state messages

  local function msMsg(st)
    return {t = "ms", e = st.e, i = st.i, s = st.s, p = st.p, a = st.a, rp = (st.rp or 0) ~= 0 and st.rp or nil,
      sh = st.sh or nil}
  end

  local STATES = {play = true, pause = true, stop = true}
  function MUSIC.checkMs(m)
    if type(m) ~= "table" then return nil end
    local e, i, p, a = m.e, m.i, U.num(m.p), U.num(m.a)
    if math.type(e) ~= "integer" or e < 0 or math.type(i) ~= "integer" or i < 0 then return nil end
    if not STATES[m.s] or not p or p < 0 or p > 86400000 or not a then return nil end
    local rp = (m.rp == 1 or m.rp == 2) and m.rp or 0
    return {e = e, i = i, s = m.s, p = p, a = a, rp = rp, sh = m.sh == true or nil}
  end

  local function newer(a, b)
    if not b then return true end
    if a.e ~= b.e then return a.e > b.e end
    return a.a >= b.a
  end

  -- A member whose Holo has the music lane (it said hi as 1.1 or later, or sent a music message); Holo 1.0.x
  -- ignores "mq", so it never gets the pages.
  local function musicPeer(id)
    local m = members[id]
    return m ~= nil and m.music == true
  end

  -- Posts the queue pages to `id` (asked: mneed, hi) or to every music member whose copy is older. A member whose
  -- outbox still holds pages gets them first: replacing them with a newer version would restart its download, and
  -- steady edits would then never let one finish. The queue stays dirty and goes out once those pages left.
  local function sendQueue(id)
    local pages, wait = nil, false
    for _, p in ipairs(id and {id} or NET.peers()) do
      if musicPeer(p) and (id or members[p].mv ~= mv) then
        if NET.holds(p, "^mq%d") then
          if members[p].mv ~= mv then wait = true end
        else
          pages = pages or MUSIC.pages()
          for _, page in ipairs(pages) do NET.post(p, page, "mq" .. page.page) end
          members[p].mv = mv
        end
      end
    end
    if wait then dirtyAt = dirtyAt or U.now() end
  end

  local function sendAll(id)
    sendQueue(id)
    NET.post(id, msMsg(ms), "ms")
    if nowTitle and nowTitle.i == ms.i then NET.post(id, {t = "mt", i = nowTitle.i, nt = nowTitle.nt}, "mt") end
  end

  ---------------------------------------------------------------- the follower (every machine, the host too)

  local function listenPref() return U.pref("musicListen", CFG.get("musicFollow")) ~= false end

  function MUSIC.listening() return listenPref() end
  function MUSIC.detached() return detached end
  function MUSIC.notPremium() return notPremium end
  function MUSIC.lastError() return lastError end
  function MUSIC.playback() return lastPb end
  function MUSIC.owned() return owned end

  -- An account not known as Free (Premium, or not known yet: Melange learns it from the first play) follows.
  local function following()
    local it = MUSIC.current()
    return it ~= nil and it.k == nil and SPOT.mayPlay() and not notPremium and listenPref() and not detached
  end
  MUSIC.following = following

  -- True while this machine follows and its Spotify device plays the party's track.
  local function spotAudible()
    if owned == nil or ms.s ~= "play" or not following() then return false end
    if lastPb and lastPb.at >= owned.at and lastPb.playing ~= true then return false end
    return true
  end
  MUSIC.spotAudible = spotAudible

  -- True while the party's music plays on this machine, on Spotify or through TAPE (the game music then stays silent).
  function MUSIC.audible()
    return spotAudible() or (TAPE.audible ~= nil and TAPE.audible() == true)
  end

  -- Sends the pause of wantPause; a passing failure (Holo's request cap full, rate, network...) is sent again from
  -- the tick, so Stop, Mute and leaving never leave the music playing. It gives up after PAUSE_GIVEUP, but never
  -- before a wait Spotify asked for (rate) is over or while Holo's own cap may still free a slot (busy).
  local function retryPause(w, why, wait)
    w.next = U.now() + wait
    if why == "rate" then w.giveup = math.max(w.giveup, w.next + PAUSE_RETRY) end
    if why == "busy" then w.giveup = math.max(w.giveup, w.since + PAUSE_BUSY_GIVEUP) end
  end

  local function sendPause()
    local w = wantPause
    if not w then return end
    w.next = math.huge                                           -- waiting for the answer
    local rid, why = SPOT.pause(function(res)
      if wantPause ~= w then return end
      if res.error and PASSING[res.error] then
        retryPause(w, res.error, res.error == "rate" and (U.num(res.retryAfter) or 5) * 1000 or PAUSE_RETRY)
      else
        wantPause = nil
      end
    end)
    if not rid then
      if PASSING[why] then retryPause(w, why, PAUSE_RETRY) else wantPause = nil end
    end
  end

  local function pauseOwned()
    if owned and owned.playing then
      owned.playing = false
      local now = U.now()
      lastAction = now
      wantPause = {since = now, next = now, giveup = now + PAUSE_GIVEUP}
      sendPause()
    end
  end

  -- Stops following on this machine: pauses what Holo started, forgets it.
  local function release()
    pauseOwned()
    owned, issued = nil, nil
  end

  local function playNow(it)
    local off = hostOffset()
    if not off then                                               -- no clock sample yet: the tick tries again
      issued = nil
      return
    end
    local target = MUSIC.pos(ms, off) + SPOT.latency()
    if target >= it.durationMs - END_SLACK then return end      -- it is about to end: the next state plays the next
    local e, uri, now = ms.e, it.uri, U.now()
    issued = {e = e, uri = uri}
    owned = {uri = uri, e = e, at = now, playing = true}
    wantPause = nil                                               -- playing again: an older pause is moot
    lastSeek, lastAction = now, now
    -- still the play this machine wants: Stop, Mute, leaving, a new song or a takeover cancel it
    local function wanted() return issued ~= nil and issued.e == e and issued.uri == uri and following() end
    local rid, why = SPOT.playTrack(uri, math.max(0, math.floor(target)), function(res)
      if res.error == "cancelled" then return end
      if not res.error then
        if not wanted() then
          -- stopped while the play was on its way (Stop, Mute, leaving): pause it unless something newer plays
          if owned == nil and not detached then SPOT.pause() end
          return
        end
        -- Holo's track: owned again in case a poll in between (no device yet) dropped it
        owned = {uri = uri, e = e, at = U.now(), playing = true}
        lastError = nil
        if playTry and playTry.e == e then playTry = nil end
        changed()
        return
      end
      if owned and owned.e == e and owned.uri == uri then owned = nil end
      if res.error == "premium" then
        notPremium = true
      elseif res.error == "rate" then
        backoffUntil = U.now() + (U.num(res.retryAfter) or 5) * 1000
      end
      -- a passing failure plays the same song again a little later (a few times), not only at the next song
      if PASSING[res.error] and issued and issued.e == e and issued.uri == uri then
        local n = (playTry and playTry.e == e and playTry.uri == uri) and playTry.n + 1 or 1
        if n <= PLAY_TRIES then
          local wait = res.error == "rate" and (U.num(res.retryAfter) or 5) * 1000 or 2000 * n
          playTry = {e = e, uri = uri, n = n, at = U.now() + wait}
          issued = nil
        end
      end
      lastError = res.error
      changed()
    end, wanted)
    if not rid then
      owned = nil
      lastError = why
      if why == "busy" then issued = nil end                     -- try again next frame
    end
  end

  -- React to the state: a new epoch plays, pauses or stops this machine's device.
  local function onState()
    -- no song (Clear, or the playing song removed), or a media song (TAPE's): what Holo started on Spotify stops
    local cur = MUSIC.current()
    if owned and ((cur == nil and ms.s ~= "play") or (cur ~= nil and cur.k ~= nil)) then
      issued = {e = ms.e}
      release()
      return
    end
    if not following() then return end
    local it = MUSIC.current()
    if ms.s == "play" and it then
      if issued and issued.e == ms.e and issued.uri == it.uri then return end   -- this epoch: drift only
      if playTry and playTry.e == ms.e and playTry.uri == it.uri and U.now() < playTry.at then return end
      playNow(it)
    elseif ms.s == "pause" then
      issued = {e = ms.e}
      pauseOwned()
    else
      issued = {e = ms.e}
      release()
    end
  end

  local function setDetached()
    detached = true
    owned, issued = nil, nil
    changed()
    U.emit("music.detached")
  end

  -- Clears "detached" and plays along again (the "Follow again" action, or Listen pressed).
  function MUSIC.followAgain()
    detached, issued, lastError = false, nil, nil
    onState()
    changed()
  end

  -- The user moved the music to another Spotify device (the device picker). The move's brief pause must not count
  -- as a takeover (OVERRIDE_GRACE runs from lastAction), and when nothing played here the song plays on the new one.
  function MUSIC.deviceChanged()
    lastAction = U.now()
    if lastError == "no-device" then lastError = nil end
    if following() and ms.s == "play" and owned == nil then issued = nil end
    changed()
  end

  -- Listen / Mute here: this machine plays the party's music on its Spotify, or not (off pauses what Holo started).
  function MUSIC.setListen(on)
    on = on == true
    U.setPref("musicListen", on)
    if on then
      MUSIC.followAgain()
    else
      release()
      changed()
    end
  end

  local function onPlayback(res)
    polling = false
    if res.error then
      if res.error == "rate" then backoffUntil = U.now() + (U.num(res.retryAfter) or 5) * 1000 end
      return
    end
    local at = U.num(res.at) or U.now()
    lastPb = {active = res.active == true, playing = res.playing == true, uri = res.uri, at = at,
      positionMs = U.num(res.positionMs) or 0, durationMs = U.num(res.durationMs),
      linkedFrom = MUSIC.validUri(res.linkedFrom) and res.linkedFrom or nil,
      device = type(res.device) == "table" and {name = U.trim(res.device.name, 40),
        type = type(res.device.type) == "string" and U.trim(res.device.type, 32) or nil} or nil}
    if not following() or not owned or ms.s ~= "play" then return end
    if lastPb.at < owned.at then return end
    local now = U.now()
    if not lastPb.active then
      -- Holo's own play may still be on its way (a device being woken or picked): not yet
      if now - lastAction <= OVERRIDE_GRACE then return end
      -- the device went away: show the device hint; the next epoch (or Listen) tries again
      owned, lastError = nil, "no-device"
      changed()
      return
    end
    local off = hostOffset()
    local it = MUSIC.current()
    if not off or not it then return end
    local want = MUSIC.pos(ms, off)
    -- around the end of a song the device stops (or moves on) before the host's next state arrives: not the user
    if want >= it.durationMs - 5000 then return end
    local drift = (lastPb.positionMs + (now - lastPb.at)) - want
    -- Spotify relinked the song for this account's country: the same song under another id. Melange reports what
    -- was asked for (linkedFrom: every Melange with the Spotify module sends it); any other id is the user's choice.
    if lastPb.uri ~= owned.uri and lastPb.playing and MUSIC.validUri(lastPb.uri) and lastPb.linkedFrom == owned.uri then
      owned.uri = lastPb.uri
    end
    if lastPb.uri ~= owned.uri or not lastPb.playing then
      if now - lastAction > OVERRIDE_GRACE then setDetached() end
      return
    end
    lastError = nil
    if math.abs(drift) > DRIFT_MAX and now - lastSeek > SEEK_HOLD then
      lastSeek, lastAction = now, now
      SPOT.seek(math.floor(want + SPOT.latency()))
    end
  end

  local function followTick(now)
    local f = following()
    if f ~= wasFollow then
      wasFollow = f
      if f then onState() end
    end
    if not f then return end
    if ms.s == "play" and issued == nil then onState() end
    if polling and now - lastPoll > 20000 then polling = false end   -- an answer that never came
    if polling or now < backoffUntil or ms.s == "stop" then return end
    local every = ms.s == "play" and POLL_PLAY or POLL_PAUSE
    if now - lastPoll < every then return end
    lastPoll = now
    if SPOT.playback(onPlayback) then polling = true end
  end

  ---------------------------------------------------------------- host: state changes

  local function setMs(s, i, p)
    epoch = math.max(epoch, ms.e) + 1
    local now = U.now()
    if i ~= ms.i then detached = false end
    ms = {e = epoch, i = i or 0, s = s, p = math.max(0, math.floor(p or 0)), a = now, rp = repeatMode,
      sh = shuffledMv ~= nil and shuffledMv == mv or nil}
    lastBeat = now
    if NET.inSession() then NET.postAll(msMsg(ms), "ms") end
    onState()
    changed()
  end

  local function hostOnly()
    if not NET.isHost() then return nil, "not-host" end
    return true
  end

  local function vidNow() return PARTY.role() ~= "none" and PARTY.phase() == "playing" end

  -- Host: appends checked items {uri, title, artists, durationMs, by?, byId?}; returns how many and a reason for
  -- the ones left out ("full", "member-full", "dup").
  local function append(list, by, byId)
    local c, why = 0, nil
    for _, x in ipairs(list) do
      if #items >= MAX_ITEMS then
        why = "full"
        break
      end
      if byId and countBy(byId) >= MEMBER_MAX then
        why = "member-full"
        break
      end
      if hasUri(x.uri) then
        why = why or "dup"
      else
        local it = copyItem(x, nextId)
        it.by, it.byId = by, byId
        items[#items + 1] = it
        nextId = nextId + 1
        c = c + 1
      end
    end
    if c > 0 then queueChanged() end
    return c, why
  end

  -- A library song {uri, name, artists, durationMs} as an item, or nil.
  local function fromLibrary(x)
    if type(x) ~= "table" then return nil end
    local d = U.num(x.durationMs)
    return MUSIC.checkItem(x.uri, x.name or x.title, x.artists, d and math.tointeger(math.floor(d)))
  end

  -- Host: adds library songs straight to the queue (no "by").
  function MUSIC.addLocal(list)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    local clean = {}
    for _, x in ipairs(list) do clean[#clean + 1] = fromLibrary(x) end
    local c, w = append(clean)
    if c == 0 then return nil, w or "invalid" end
    return c, w
  end

  -- A start position inside an item: a live item has none, one of unknown length (d = 0) only a lower bound.
  local function within(it, posMs)
    posMs = math.max(0, U.num(posMs) or 0)
    if it.live then return 0 end
    if it.durationMs <= 0 then return posMs end
    return U.clamp(posMs, 0, math.max(0, it.durationMs - 1000))
  end

  function MUSIC.playItem(id, posMs)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    local it = MUSIC.find(id)
    if not it then return nil, "unknown" end
    autoPaused = false
    if vidNow() then override = PARTY.currentId() end
    setMs("play", it.id, within(it, posMs))
    return true
  end

  function MUSIC.toggle()
    local ok, why = hostOnly()
    if not ok then return nil, why end
    if ms.s == "play" then
      autoPaused = false
      setMs("pause", ms.i, MUSIC.position())
    elseif ms.s == "pause" and MUSIC.current() then
      autoPaused = false
      if vidNow() then override = PARTY.currentId() end
      setMs("play", ms.i, ms.p)
    else
      local it = MUSIC.current() or items[1]
      if not it then return nil, "empty" end
      return MUSIC.playItem(it.id, 0)
    end
    return true
  end

  function MUSIC.stop()
    local ok, why = hostOnly()
    if not ok then return nil, why end
    autoPaused = false
    setMs("stop", ms.i, 0)
    return true
  end

  function MUSIC.next()
    local ok, why = hostOnly()
    if not ok then return nil, why end
    local i = MUSIC.indexOf(ms.i)
    local nxt = i and items[i + 1] or (not i and items[1]) or nil
    if not nxt and repeatMode == 1 and items[1] then nxt = items[1] end   -- repeat all: round again
    if not nxt then
      autoPaused = false
      setMs("stop", ms.i, 0)
      toast("The music queue finished")
      return true
    end
    return MUSIC.playItem(nxt.id, 0)
  end

  function MUSIC.prev()
    local ok, why = hostOnly()
    if not ok then return nil, why end
    local i = MUSIC.indexOf(ms.i)
    if not i then return MUSIC.toggle() end
    if MUSIC.position() > 3000 or i == 1 then
      if ms.s == "stop" then return MUSIC.playItem(ms.i, 0) end
      setMs(ms.s, ms.i, 0)
      return true
    end
    return MUSIC.playItem(items[i - 1].id, 0)
  end

  function MUSIC.seek(posMs)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    local it = MUSIC.current()
    posMs = U.num(posMs)
    if not it or ms.s == "stop" or not posMs or it.live or it.durationMs <= 0 then return nil, "seek" end
    setMs(ms.s, ms.i, within(it, posMs))
    return true
  end

  -- The current song came to its end on the host's clock (or, for a song of unknown length, on the host's own
  -- player): repeat one plays it again at a new epoch, else the next song (repeat all wraps round).
  local function songEnded()
    if repeatMode == 2 and MUSIC.current() then return setMs("play", ms.i, 0) end
    return MUSIC.next()
  end

  -- The same state at a new timestamp (no new epoch): a change of rp or sh reaches the members without a seek.
  local function restamp()
    local now = U.now()
    ms = {e = ms.e, i = ms.i, s = ms.s, p = math.floor(MUSIC.pos(ms, 0)), a = now, rp = repeatMode,
      sh = shuffledMv ~= nil and shuffledMv == mv or nil}
    lastBeat = now
    if NET.inSession() then NET.postAll(msMsg(ms), "ms") end
    changed()
  end

  -- Host: repeat 0 (off), 1 (the whole queue) or 2 (the current song).
  function MUSIC.setRepeat(n)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    if n ~= 0 and n ~= 1 and n ~= 2 then return nil, "invalid" end
    if repeatMode == n then return true end
    repeatMode = n
    restamp()
    return true
  end
  function MUSIC.cycleRepeat() return MUSIC.setRepeat((MUSIC.repeatMode() + 1) % 3) end
  function MUSIC.repeatMode() return NET.isHost() and repeatMode or (ms.rp or 0) end
  function MUSIC.shuffled() return ms.sh == true end

  -- Host, one shot (design 4.5): Fisher-Yates over the songs after the current one (all of them when nothing is on),
  -- as a new queue version, so the wire order stays the play order. rand(n) -> 1..n (math.random by default).
  function MUSIC.shuffle(rand)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    rand = rand or math.random
    local i = ms.s ~= "stop" and MUSIC.indexOf(ms.i) or nil
    local from = (i or 0) + 1
    if #items - from < 1 then return false end
    for j = #items, from + 1, -1 do
      local r = from - 1 + rand(j - from + 1)
      items[j], items[r] = items[r], items[j]
    end
    queueChanged()
    shuffledMv = mv
    restamp()
    return true
  end

  local removeFor

  local function removeAt(i)
    local it, nxt = items[i], items[i + 1]
    -- the playing song goes and none follows: stop it while every listener still knows it
    if it.id == ms.i and ms.s ~= "stop" and not nxt then setMs("stop", ms.i, 0) end
    table.remove(items, i)
    queueChanged()
    if it.id == ms.i then
      if nxt and ms.s ~= "stop" then
        setMs(ms.s == "pause" and "pause" or "play", nxt.id, 0)
      else
        setMs("stop", 0, 0)
      end
    end
    return true
  end

  -- Removes the song at i for `by` (a member's id, or nil: the host) and tells PARTY, which announces a removal of
  -- someone else's song and keeps it for an undo. The playing song is a skip.
  function removeFor(i, by)
    local it = items[i]
    local skipped = it.id == ms.i and ms.s ~= "stop"
    removeAt(i)
    PARTY.removed("m", it, i, by, skipped)
    return true
  end

  function MUSIC.remove(id)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    local i = MUSIC.indexOf(id)
    if not i then return nil, "unknown" end
    return removeFor(i, nil)
  end

  -- Host: puts a removed song back at `index` (an undo) with its attribution and a new id. Returns the new item, or
  -- nil and "full" | "dup" | "not-host".
  function MUSIC.reinsert(it, index)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    if #items >= MAX_ITEMS then return nil, "full" end
    if hasUri(it.uri) then return nil, "dup" end
    local n = copyItem(it, nextId)
    nextId = nextId + 1
    table.insert(items, U.clamp(math.tointeger(index) or #items + 1, 1, #items + 1), n)
    queueChanged()
    return n
  end

  function MUSIC.move(id, delta)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    local i = MUSIC.indexOf(id)
    if not i then return nil, "unknown" end
    local j = U.clamp(i + delta, 1, #items)
    if j == i then return false end
    table.insert(items, j, table.remove(items, i))
    queueChanged()
    return true
  end

  function MUSIC.clear()
    local ok, why = hostOnly()
    if not ok then return nil, why end
    if #items == 0 then return true end
    if ms.s ~= "stop" then setMs("stop", ms.i, 0) end            -- stopped while every listener still knows the song
    items = {}
    queueChanged()
    if ms.i ~= 0 then setMs("stop", 0, 0) end
    return true
  end

  ---------------------------------------------------------------- media songs: the host's check (design 5.3)

  local function toMs(sec)
    sec = U.num(sec)
    if not sec or sec <= 0 then return 0 end
    return math.tointeger(math.floor(math.min(sec * 1000, MAX_DUR))) or 0
  end

  local function dropVerify(v)
    for k = #verify, 1, -1 do
      if verify[k] == v then table.remove(verify, k) end
    end
  end

  -- The outcome of a media add that finished after its first answer: the host's own on the bus, a member's as a late
  -- "maddr" (n = 0, late) that it reports by itself.
  local function lateResult(v, ok, why, c)
    if not v.byId then return U.emit("music.addResult", ok, why, c, v.title) end
    if not (NET.inSession() and NET.reachable(v.byId)) then return end
    if not ok and NET.pending(v.byId, true) >= REPLY_BACKLOG then return end
    NET.post(v.byId, {t = "maddr", n = 0, late = true, ok = ok, why = why, c = c, ti = U.trim(v.title, 60)})
  end

  -- A check failed: its song leaves the queue (a skip if it was already playing) and the adder is told.
  local function verifyFail(v, why)
    if v.id then
      local i = MUSIC.indexOf(v.id)
      if i then removeAt(i) end
    end
    lateResult(v, false, why or "unplayable", 0)
  end

  -- One track: the listing's title, artist, length and live flag replace the adder's hints.
  local function verifiedTrack(v, r)
    local it = MUSIC.find(v.id)
    if not it then return end
    local title, ar = U.trim(r.title, TITLE), U.trim(r.artist, ARTISTS)
    if title ~= "" then it.title = title end
    if ar ~= "" then it.artists = ar end
    if r.live == true then it.live, it.durationMs = true, 0 end
    if not it.live then it.durationMs = toMs(r.duration) end
    it.checking = nil
    queueChanged()
  end

  -- A set, an album, an archive.org item or a YouTube playlist: its tracks (at most SET_MAX, the room the queue and
  -- the member have) go in at the end, each classified again.
  local function verifiedSet(v, res)
    local room = math.min(SET_MAX, MAX_ITEMS - #items)
    local roomWhy = "full"
    if v.byId and MEMBER_MAX - countBy(v.byId) < room then room, roomWhy = MEMBER_MAX - countBy(v.byId), "member-full" end
    local n, why = 0, nil
    for _, r in ipairs(res.items) do
      if n >= room then
        why = why or roomWhy
        break
      end
      local c = type(r) == "table" and classifyAudio(r.url) or nil
      if c and KIND_OF[c.kind] == v.k and c.list ~= true and (c.kind ~= "youtube" or c.id) then
        if hasUri(c.url) then
          why = why or "dup"
        else
          local it = MUSIC.checkMedia(v.k, c.url, r.title, r.artist, toMs(r.duration), r.live == true)
          if it then
            it.id, it.by, it.byId = nextId, v.by, v.byId
            nextId = nextId + 1
            items[#items + 1] = it
            n = n + 1
          end
        end
      end
    end
    if n == 0 then return verifyFail(v, why or "empty") end
    queueChanged()
    lateResult(v, true, why, n)
  end

  local function verified(v, res)
    dropVerify(v)
    if v.own then verifyOwn = math.max(0, verifyOwn - 1) end
    if v.gen ~= gen or not NET.isHost() then return end          -- the lobby changed hands meanwhile
    -- A lookup that only ran out of time (yt-dlp can take longer than the helper's 30 s on a busy PC) says nothing
    -- against the link: a track stays, classified and canonical, with the hints; its length is learnt by playing it.
    if type(res) == "table" and res.error == "timeout" and not v.list and v.k ~= "rd" then
      local it = MUSIC.find(v.id)
      if it and it.checking then
        it.checking = nil
        queueChanged()
      end
      return
    end
    if type(res) ~= "table" or res.error ~= nil or type(res.items) ~= "table" or type(res.items[1]) ~= "table" then
      local e = type(res) == "table" and type(res.error) == "string" and U.trim(res.error, 24) or nil
      return verifyFail(v, e or "unplayable")
    end
    if v.k == "rd" then
      local r = res.items[1]
      local it = MUSIC.find(v.id)
      if not it then return end
      local title = U.trim(r.title, TITLE)
      if title ~= "" then it.title = title end
      local tags = type(r.tags) == "table" and table.concat(r.tags, ", ") or r.tags
      local ar = U.trim(r.artist, ARTISTS)
      if ar == "" then ar = U.trim(tags, ARTISTS) end
      if ar == "" then ar = U.trim(r.country, ARTISTS) end
      it.artists, it.live, it.durationMs, it.checking = ar, true, 0, nil
      queueChanged()
    elseif v.list then
      verifiedSet(v, res)
    else
      verifiedTrack(v, res.items[1])
    end
  end

  -- Starts the check of v: a member's through QUEUE's member lookups (they share the 2 slots members have), the
  -- host's own with at most VERIFY_OWN in flight, a station through wum.media.search by uuid. nil, "wait" while no
  -- lookup is free.
  local function startVerify(v)
    local fn = U.guard("music.verify", function(res) verified(v, res) end)
    if v.k == "rd" then
      if verifyOwn >= VERIFY_OWN then return nil, "wait" end
      local ok, id, why = pcall(wum.media.search, {source = "radio", uuid = v.uuid, limit = 1}, fn)
      if not ok then return nil, "invalid" end
      if id then v.own, verifyOwn = true, verifyOwn + 1 end
      return id, (why == "busy" or why == "rate") and "wait" or why
    end
    if v.byId then
      local id, why = QUEUE.memberResolve(v.byId, v.uri, fn, not v.list)
      return id, (why == "host-busy" or why == "busy") and "wait" or why
    end
    if verifyOwn >= VERIFY_OWN then return nil, "wait" end
    local ok, id, why = pcall(wum.media.resolve, v.uri, fn)
    if not ok then return nil, "invalid" end
    if id then v.own, verifyOwn = true, verifyOwn + 1 end
    return id, why == "busy" and "wait" or why
  end

  local function pumpVerify(now)
    if #verify == 0 then return end
    for _, v in ipairs({table.unpack(verify)}) do
      if not v.started then
        local id, why = startVerify(v)
        if id then
          v.started = true
        elseif why ~= "wait" then
          dropVerify(v)
          verifyFail(v, why or "unplayable")
        elseif now - v.at > VERIFY_WAIT then
          dropVerify(v)
          verifyFail(v, "host-busy")
        end
      end
    end
  end

  -- Host: adds a classified media link (classify{audio = true} kinds) for `by`/`byId` (nil: this machine). A track
  -- goes in at once, marked checking, with the hint title; a set waits for its listing (SET_MAX tracks). Returns the
  -- count added now (0 and "listing" for a set), or nil and "pack" | "pack-update" | "full" | "member-full" | "dup" |
  -- "host-busy" | "unsupported-url" | "invalid" | "not-host". hints: {ti | title, ar | artist}.
  function MUSIC.addMedia(c, hints, by, byId)
    local ok, why = hostOnly()
    if not ok then return nil, why end
    if type(c) ~= "table" then return nil, "invalid" end
    local k = KIND_OF[c.kind]
    if not k then return nil, "unsupported-url" end
    why = TAPE.kindWhyNot(c.kind)
    if why then return nil, why end
    if #items >= MAX_ITEMS then return nil, "full" end
    if byId and countBy(byId) >= MEMBER_MAX then return nil, "member-full" end
    hints = type(hints) == "table" and hints or {}
    local list = c.list == true or (c.kind == "youtube" and not c.id)
    local v = {k = k, uri = c.url, uuid = c.uuid, list = list or nil, by = by, byId = byId, at = U.now(), gen = gen,
      title = U.trim(hints.ti or hints.title, TITLE)}
    if v.title == "" then v.title = KIND_TITLE[k] end
    if list then
      if byId then
        local n = 0
        for _, x in ipairs(verify) do if x.byId == byId and x.list then n = n + 1 end end
        if n >= MEMBER_SETS then return nil, "host-busy" end
      end
      verify[#verify + 1] = v
      return 0, "listing"
    end
    if hasUri(c.url) then return nil, "dup" end
    local it = MUSIC.checkMedia(k, c.url, v.title, hints.ar or hints.artist, 0, c.live == true)
    if not it then return nil, "invalid" end
    it.id, it.by, it.byId, it.checking = nextId, by, byId, true
    nextId = nextId + 1
    items[#items + 1] = it
    v.id = it.id
    if k == "rd" and type(wum.media.search) ~= "function" then
      it.checking = nil                  -- this Melange cannot look stations up: the station stays as added
    else
      verify[#verify + 1] = v
    end
    queueChanged()
    return 1
  end

  -- Host: the length of a song of unknown length (d = 0), learnt from the host's own player or a probe.
  function MUSIC.setDuration(id, durMs)
    if not NET.isHost() then return nil, "not-host" end
    local it = MUSIC.find(id)
    durMs = math.tointeger(math.floor(U.num(durMs) or 0))
    if not it or not it.k or it.live or it.durationMs > 0 or not durMs or durMs < MIN_DUR then return false end
    it.durationMs = math.min(durMs, MAX_DUR)
    queueChanged()
    return true
  end

  -- Host: a song of unknown length came to its end on the host's own player (its clock cannot tell).
  function MUSIC.mediaEnded(id)
    if not NET.isHost() or ms.i ~= id or ms.s ~= "play" then return false end
    local it = MUSIC.current()
    if not it or not it.k or it.live or it.durationMs > 0 then return false end
    songEnded()
    return true
  end

  -- Host: a song that cannot be played even on the host (its probe or its player failed) leaves the queue.
  function MUSIC.dropBroken(id)
    if not NET.isHost() then return false end
    local i = MUSIC.indexOf(id)
    if not i then return false end
    local it = items[i]
    removeAt(i)
    toast("Can't play \"" .. U.trim(it.title, 60) .. "\"; it left the music queue", "warn")
    return true
  end

  -- The radio's now-playing line (ICY title) for item i, from this machine's player; the host passes it on ("mt").
  function MUSIC.setIcy(i, text)
    text = U.trim(text, 80)
    if text == "" then text = nil end
    if not text and not NET.isHost() then return end   -- a member keeps the host's "mt" when its own stream says none
    if (nowTitle and nowTitle.i == i and nowTitle.nt == text) or (not nowTitle and not text) then return end
    nowTitle = text and {i = i, nt = text} or nil
    if NET.isHost() then mtDirty = true end
    changed()
  end
  function MUSIC.nowTitle() return nowTitle and nowTitle.i == ms.i and ms.i ~= 0 and nowTitle.nt or nil end

  -- Media checks still waiting or in flight on the host (for the UI and tests).
  function MUSIC.checking() return #verify end

  ---------------------------------------------------------------- members add and remove

  -- True if this machine may add songs now: it hosts the lane, or the lobby owner's Holo 1.1 accepts music adds.
  function MUSIC.canAdd()
    if NET.isHost() then return true end
    local caps = PARTY.hostCaps()
    return caps ~= nil and caps.music == true and caps.madd == true and caps.lock ~= true
      and NET.reachable(NET.hostId())
  end

  -- Why a member cannot add: "no-host" | "old-host" | "locked" | "host-only" | nil.
  function MUSIC.addWhyNot()
    if MUSIC.canAdd() then return nil end
    if not NET.inSession() then return nil end
    if not NET.reachable(NET.hostId()) then return "no-host" end
    local caps = PARTY.hostCaps()
    if not caps then return PARTY.hostAcked() and "old-host" or "no-host" end
    if caps.lock == true then return "locked" end
    if caps.music ~= true then return "old-host" end
    if caps.madd ~= true then return "host-only" end
    return "no-host"
  end

  -- True if the lobby owner runs a Holo without the music lane.
  function MUSIC.oldHost() return MUSIC.addWhyNot() == "old-host" end

  -- Adds library songs {uri, name, artists, durationMs}: straight to the queue on the host, else sent to the host in
  -- chunks of 20 (the answers come as "music.addResult"). Returns a count (host) or "sent", or nil and a reason.
  function MUSIC.add(list)
    if type(list) ~= "table" or #list == 0 then return nil, "invalid" end
    if NET.isHost() then return MUSIC.addLocal(list) end
    if not MUSIC.canAdd() then return nil, MUSIC.addWhyNot() or "no-host" end
    local now = U.now()
    if now - lastAdd < ADD_EVERY then return nil, "rate" end
    local wire = {}
    for _, x in ipairs(list) do
      local it = fromLibrary(x)
      if it then wire[#wire + 1] = {u = it.uri, ti = it.title, ar = it.artists, d = it.durationMs} end
    end
    if #wire == 0 then return nil, "invalid" end
    lastAdd = now
    for i = 1, #wire, ADD_CHUNK do
      local chunk = {}
      for j = i, math.min(#wire, i + ADD_CHUNK - 1) do chunk[#chunk + 1] = wire[j] end
      chunks[#chunks + 1] = {items = chunk, tries = 0}
    end
    return true, "sent"
  end

  -- True if this machine may add media songs: it hosts the lane, or the host's Holo 1.3 takes them (cap mmd).
  function MUSIC.canAddMedia()
    if NET.isHost() then return true end
    local caps = PARTY.hostCaps()
    return MUSIC.canAdd() and caps ~= nil and caps.mmd == true
  end

  function MUSIC.mediaWhyNot()
    if MUSIC.canAddMedia() then return nil end
    if not MUSIC.canAdd() then return MUSIC.addWhyNot() or "no-host" end
    return "old-host"
  end

  -- Adds media songs {url, title, artist, durationMs, live} (search results, a typed link): checked on the host, sent
  -- to the host in chunks of 20 from a member (the host classifies each again and keeps only the url). Returns a
  -- count (host; 0 and "listing" while a set is listed), true and "sent" (member), or nil and a reason.
  function MUSIC.addMediaRows(rows)
    if type(rows) ~= "table" or #rows == 0 then return nil, "invalid" end
    local cs, why = {}, nil
    for _, r in ipairs(rows) do
      local c, w = nil, "invalid"
      if type(r) == "table" then c, w = classifyAudio(r.url) end
      if c and KIND_OF[c.kind] then cs[#cs + 1] = {c = c, r = r} else why = why or w or "unsupported-url" end
    end
    if #cs == 0 then return nil, why end
    if NET.isHost() then
      local n, listing, last = 0, false, nil
      for _, x in ipairs(cs) do
        local got, w = MUSIC.addMedia(x.c, {ti = x.r.title, ar = x.r.artist})
        if got then
          n = n + got
          listing = listing or w == "listing"
        else
          last = last or w
        end
      end
      if n == 0 and not listing then return nil, last or "invalid" end
      return n, listing and n == 0 and "listing" or last
    end
    if not MUSIC.canAddMedia() then return nil, MUSIC.mediaWhyNot() end
    local now = U.now()
    if now - lastAdd < ADD_EVERY then return nil, "rate" end
    lastAdd = now
    local wire = {}
    for _, x in ipairs(cs) do
      local d = math.tointeger(math.floor(U.clamp(U.num(x.r.durationMs) or 0, 0, MAX_DUR))) or 0
      wire[#wire + 1] = {k = KIND_OF[x.c.kind], u = x.c.url, ti = U.trim(x.r.title, TITLE),
        ar = U.trim(x.r.artist, ARTISTS), d = d, lv = (x.c.live == true or x.r.live == true) or nil}
    end
    for i = 1, #wire, ADD_CHUNK do
      local chunk = {}
      for j = i, math.min(#wire, i + ADD_CHUNK - 1) do chunk[#chunk + 1] = wire[j] end
      chunks[#chunks + 1] = {items = chunk, tries = 0}
    end
    return true, "sent"
  end

  -- Adds what the user typed or pasted in the music add bar: a link of any kind classify{audio = true} takes (the
  -- host then lists sets and albums). "pack-update" for a SoundCloud, Bandcamp, archive.org or Jamendo link that this
  -- Melange (before 0.18) does not know.
  function MUSIC.addLink(text)
    local c, why = classifyAudio(text)
    if not c then
      if why ~= "short-link" and MUSIC.looksAudio(text) then why = "pack-update" end
      return nil, why or "unsupported-url"
    end
    if not KIND_OF[c.kind] then return nil, "unsupported-url" end
    return MUSIC.addMediaRows({{url = c.url}})
  end

  -- Member: asks the host to remove a song (PARTY.removeWhyNot says which: with a Holo 1.2 host only its own); the
  -- playing one is a skip.
  function MUSIC.requestRemove(id)
    if NET.isHost() then return MUSIC.remove(id) end
    local why = PARTY.removeWhyNot("m", MUSIC.find(id))
    if why then return nil, why end
    local caps = PARTY.hostCaps()
    if caps and caps.pv then
      if not NET.reachable(NET.hostId()) then return nil, "no-host" end
    elseif not MUSIC.canAdd() then
      return nil, MUSIC.addWhyNot() or "no-host"
    end
    NET.post(NET.hostId(), {t = "mrm", id = id})
    return true
  end

  local function member(id)
    local m = members[id]
    if not m then
      m = {addAt = U.now(), addTokens = MADD_BURST, rmAt = -1e9, needAt = -1e9, toastAt = -1e9}
      members[id] = m
    end
    return m
  end

  -- Host: one "madd" token per MADD_EVERY, up to MADD_BURST saved, so chunks that arrive together (a resent packet,
  -- a slow frame) still go in. false: refused for the rate.
  local function takeAdd(mi, now)
    mi.addTokens = math.min(MADD_BURST, mi.addTokens + (now - mi.addAt) / MADD_EVERY)
    mi.addAt = now
    if mi.addTokens < 1 then return false end
    mi.addTokens = mi.addTokens - 1
    return true
  end

  local function fromMember(from, m)
    local t = m.t
    local now = U.now()
    if t == "madd" or t == "mrm" or t == "mneed" then member(from).music = true end   -- it runs the music lane
    if t == "madd" then
      local n = m.n
      if math.type(n) ~= "integer" or n < 1 or n > 2147483647 then return end
      -- answers carry no key, so nothing replaces them: a member that floods gets no more refusals once some wait for
      -- it. A success is always answered (its songs are in the queue); successes are bounded by the member's cap.
      local function reply(ok, why, c)
        if not ok and NET.pending(from, true) >= REPLY_BACKLOG then return end
        NET.post(from, {t = "maddr", n = n, ok = ok, why = why, c = c})
      end
      local mi = member(from)
      if not takeAdd(mi, now) then return reply(false, "rate") end
      if PARTY.locked(from) then return reply(false, "locked") end
      if CFG.get("whoAdds") ~= "anyone" then return reply(false, "host-only") end
      if type(m.items) ~= "table" or #m.items < 1 then return reply(false, "invalid") end
      if #m.items > ADD_CHUNK then return reply(false, "too-many") end
      -- Spotify songs as before; media songs (k other than "sp") are classified again and checked by the host
      -- (MUSIC.addMedia): only their url is trusted, the hints are shown until the check is done
      local clean, media, bad = {}, {}, 0
      for k = 1, #m.items do
        local w = m.items[k]
        if type(w) == "table" and w.k ~= nil and w.k ~= "sp" then
          local c = KIND_NAME[w.k] and type(w.u) == "string" and #w.u <= URL_MAX and classifyAudio(w.u) or nil
          if c and KIND_OF[c.kind] == w.k then media[#media + 1] = {c = c, w = w} else bad = bad + 1 end
        else
          local it = type(w) == "table" and MUSIC.checkItem(w.u, w.ti, w.ar, w.d) or nil
          if it then clean[#clean + 1] = it else bad = bad + 1 end
        end
      end
      if #clean == 0 and #media == 0 then return reply(false, "invalid") end
      local name = U.trim(NET.name(from), BY)
      local c, why = 0, nil
      if #clean > 0 then c, why = append(clean, name, from) end
      local listing, first = false, clean[1] and clean[1].title
      for _, x in ipairs(media) do
        local got, w = MUSIC.addMedia(x.c, {ti = x.w.ti, ar = x.w.ar}, name, from)
        if got then
          c = c + got
          listing = listing or w == "listing"
          if got > 0 then first = first or (U.trim(x.w.ti, TITLE) ~= "" and x.w.ti or KIND_TITLE[KIND_OF[x.c.kind]]) end
        else
          why = why or w
        end
      end
      if c == 0 and not why and bad > 0 then why = "invalid" end
      reply(c > 0 or listing, (c == 0 and listing) and "listing" or why, c)
      if c > 0 and now - mi.toastAt >= ADD_TOAST_EVERY then
        mi.toastAt = now
        toast(name .. " added " .. (c > 1 and (c .. " songs") or U.trim(first, 60)))
      end
    elseif t == "mrm" then
      if math.type(m.id) ~= "integer" then return end
      local i = MUSIC.indexOf(m.id)
      local ok, why = PARTY.checkRemove(from, "m", i and items[i])
      if not ok then return PARTY.refuseRemove(from, "m", m.id, why) end
      removeFor(i, from)
    elseif t == "mneed" then
      local mi = member(from)
      if now - mi.needAt < MNEED_ACCEPT then return end
      -- a Holo 1.2 member asks every 3 s while the playing song is not in its copy (a song it cannot show): it gets
      -- the pages again only when the queue changed since its last copy (design 4.4)
      if not mi.pv and mi.mv == mv then return end
      mi.needAt = now
      sendAll(from)
    end
  end

  local function needQueue()
    if ms.i == 0 or MUSIC.find(ms.i) then return end
    local now = U.now()
    if now - lastNeed < NEED_EVERY then return end
    lastNeed = now
    NET.post(NET.hostId(), {t = "mneed", mv = mv})
  end

  local function fromHost(from, m)
    local t = m.t
    if t == "mq" then
      if MUSIC.acceptPage(m) then
        onState()
        needQueue()
      end
    elseif t == "ms" then
      local st = MUSIC.checkMs(m)
      if not st or not newer(st, ms) then return end
      local newItem = st.i ~= ms.i
      ms = st
      if newItem and st.e > 0 then detached = false end
      needQueue()
      onState()
      changed()
    elseif t == "mt" then
      if math.type(m.i) ~= "integer" or m.i < 1 then return end
      local nt = U.trim(m.nt, 80)
      nowTitle = nt ~= "" and {i = m.i, nt = nt} or nil
      changed()
    elseif t == "maddr" and m.late == true then
      -- a media add the host finished checking later (a set listed, a link that does not play)
      U.emit("music.addResult", m.ok == true, type(m.why) == "string" and U.trim(m.why, 24) or nil,
        math.type(m.c) == "integer" and m.c or nil, type(m.ti) == "string" and U.trim(m.ti, 60) or nil)
    elseif t == "maddr" then
      local p = pendingAdds[m.n]
      if not p then return end
      pendingAdds[m.n] = nil
      if m.ok ~= true and m.why == "rate" and p.chunk and p.chunk.tries < RATE_TRIES then
        -- the host took chunks too close together: this one goes again, first, after the usual wait
        p.chunk.tries = p.chunk.tries + 1
        table.insert(chunks, 1, p.chunk)
        lastChunk = U.now()
        return
      end
      U.emit("music.addResult", m.ok == true, type(m.why) == "string" and U.trim(m.why, 24) or nil,
        math.type(m.c) == "integer" and m.c or nil)
    end
  end

  U.on("net.msg", function(from, m)
    if from == NET.hostId() and not NET.isHost() then
      fromHost(from, m)
    elseif NET.isHost() and NET.inSession() then
      fromMember(from, m)
    end
  end)

  -- A member said hi (Holo 1.1 sends the caps then): it gets the music queue and state if there is any.
  local function greet(id)
    if not (NET.isHost() and NET.inSession()) then return end
    if #items > 0 or ms.s ~= "stop" then sendAll(id) end
  end
  -- True for a Holo version string of 1.1 or later (the music lane).
  function MUSIC.hasLane(holo)
    local a, b = tostring(holo):match("^(%d+)%.(%d+)")
    a, b = tonumber(a), tonumber(b)
    return a ~= nil and (a > 1 or (a == 1 and b >= 1))
  end
  U.on("party.memberHi", function(id, holo, pv)
    if not (NET.isHost() and NET.inSession()) then return end
    member(id).music = MUSIC.hasLane(holo)
    member(id).pv = pv == true
    greet(id)
  end)
  U.on("net.peer", function(id, up)
    if not up and members[id] then members[id].mv = nil end   -- its outbox is gone: the next send is in full
    if up and NET.isHost() then greet(id) end
  end)

  ---------------------------------------------------------------- lobby lifecycle

  local wasHost = NET.isHost()       -- whether this machine hosted the lane before the last lobby event

  -- Forgets the mirror (a member) or everything (keep = false). mv = -1 so the next host's pages are taken whatever
  -- their number.
  local function resetMirror()
    items, partial, mv = {}, nil, -1
    ms = {e = 0, i = 0, s = "stop", p = 0, a = U.now(), rp = 0}
    pendingAdds, chunks, members = {}, {}, {}
    lastPb, polling, autoPaused, override = nil, false, false, nil
    detached = false
    verify, gen, nowTitle, mtDirty, repeatMode, shuffledMv = {}, gen + 1, nil, false, 0, nil
  end

  -- This machine left the lobby: what Holo started on its device pauses. A host keeps its songs, stopped.
  U.on("net.leave", function()
    release()
    if wasHost then
      if ms.s ~= "stop" then setMs("stop", ms.i, 0) end
      members, chunks, pendingAdds = {}, {}, {}
    else
      resetMirror()
    end
    wasHost = true
    changed()
  end)

  U.on("net.owner", function(owner, isHost)
    if owned then
      release()
      toast("The host left; the party music stopped", "warn")
    end
    owned, issued = nil, nil
    local old, e = items, ms.e
    resetMirror()
    if isHost then
      -- the new owner adopts the songs, media ones too (new ids, attribution kept), stopped; it does not play them by
      -- itself. A song the old host was still checking is left out: nobody vouches for it. The old host's own songs
      -- (no adder) are credited to it.
      local prevId, prevName = NET.prevOwner()
      for _, it in ipairs(old) do
        if not it.checking then
          local n = copyItem(it, nextId)
          if n.byId == nil and prevId then n.by, n.byId = n.by or prevName, prevId end
          items[#items + 1] = n
          nextId = nextId + 1
        end
      end
      epoch = math.max(epoch, e) + 1
      ms = {e = epoch, i = 0, s = "stop", p = 0, a = U.now(), rp = 0}
      mv = math.max(mv, 0) + 1
    end
    wasHost = isHost == true
    changed()
  end)

  U.on("net.enter", function()
    wasHost = NET.isHost()
    if wasHost then return end
    -- a solo lane ends when this machine joins someone else's lobby
    local had = #items > 0 or ms.s ~= "stop"
    release()
    resetMirror()
    if had then toast("Your party music ended: you joined a lobby") end
    changed()
  end)

  -- The "Play the party's music on my Spotify" setting: it replaces what Listen / Mute here remembered, and acts now.
  U.on("cfg.changed", function(key, v)
    if key ~= "musicFollow" then return end
    U.setPref("musicListen", nil)
    if v == false then
      release()
      changed()
    else
      MUSIC.followAgain()
    end
  end)

  U.on("spot.status", function()
    if not SPOT.connected() or SPOT.premium() then notPremium = false end
    changed()
  end)

  ---------------------------------------------------------------- tick

  local function hostTick(now)
    local it = MUSIC.current()
    -- (a) the song ended: the next one (repeat one: the same again). A live song or one of unknown length never ends
    -- by the clock (TAPE reports the end of the latter, MUSIC.mediaEnded).
    if ms.s == "play" and it and it.durationMs > 0 and not it.live
      and MUSIC.pos(ms, 0) >= it.durationMs - END_SLACK then
      songEnded()
    elseif ms.s ~= "stop" and ms.i ~= 0 and not it then
      setMs("stop", 0, 0)
    end
    pumpVerify(now)
    if mtDirty and (not NET.inSession() or not nowTitle) then mtDirty = false end
    if mtDirty and now - mtAt >= MT_EVERY then
      mtDirty, mtAt = false, now
      NET.postAll({t = "mt", i = nowTitle.i, nt = nowTitle.nt}, "mt")
    end
    if NET.inSession() then
      -- (b) heartbeat
      if ms.s == "play" and now - lastBeat >= HEARTBEAT then
        lastBeat = now
        local m = msMsg(ms)
        for _, id in ipairs(NET.peers()) do NET.send(id, m, {reliable = false}) end
      end
      -- (c) the queue, debounced
      if dirtyAt and now - dirtyAt >= MQ_DEBOUNCE then
        dirtyAt = nil
        sendQueue()
      end
    else
      dirtyAt = nil
    end
    -- (d) a party video plays: pause the music (setting), resume once the video stops
    local ph = PARTY.role() ~= "none" and PARTY.phase() or "idle"
    local vid = ph == "playing" or ph == "buffering" or (vidWas and ph == "loading")
    vidWas = vid
    if CFG.get("musicDuringVideo") ~= "pause" then
      autoPaused = false
      return
    end
    if vid then
      vidOffAt = nil
      if ms.s == "play" and override ~= PARTY.currentId() then
        setMs("pause", ms.i, MUSIC.position())
        autoPaused = true
      end
    elseif autoPaused then
      vidOffAt = vidOffAt or now
      if ms.s ~= "pause" then
        autoPaused = false
      elseif now - vidOffAt >= RESUME_AFTER then
        autoPaused, vidOffAt = false, nil
        setMs("play", ms.i, ms.p)
      end
    end
  end

  local function peerTick(now)
    local host = NET.hostId()
    if chunks[1] and now - lastChunk >= CHUNK_EVERY then
      lastChunk = now
      local n = nextAddN
      nextAddN = nextAddN + 1
      local chunk = table.remove(chunks, 1)
      pendingAdds[n] = {at = now, chunk = chunk}
      NET.post(host, {t = "madd", n = n, items = chunk.items}, "madd" .. n)
    end
    for n, p in pairs(pendingAdds) do
      if now - p.at >= ADD_WAIT then
        pendingAdds[n] = nil
        NET.drop(host, "^madd" .. n .. "$")              -- told it failed: it must not go out after all
        U.emit("music.addResult", false, "no-answer")
      end
    end
  end

  function MUSIC.tick()
    local now = U.now()
    if wantPause then
      if now > wantPause.giveup then
        wantPause = nil
      elseif now >= wantPause.next then
        sendPause()
      end
    end
    if NET.isHost() then
      hostTick(now)
    elseif NET.inSession() then
      peerTick(now)
    end
    followTick(now)
  end

  -- Test hook: the host's internal flags.
  function MUSIC.debug()
    return {autoPaused = autoPaused, override = override, epoch = epoch, issued = issued, playTry = playTry,
      wantPause = wantPause, repeatMode = repeatMode, verify = #verify, verifyOwn = verifyOwn,
      nowTitle = nowTitle and nowTitle.nt}
  end

  wum.timers.every(0, U.guard("music", MUSIC.tick))
end
