-- tape (Holo 1.3, design 5.2 and 5.5): the follower of the music lane's media songs (YouTube, SoundCloud, Bandcamp,
-- archive.org, Jamendo, radio) on every listener, the host included. TAPE owns the music wum.media player:
--   Phase B (Melange 0.18 with media pack v2, pack().features.audio): a second, audio-only player (no frame section).
--   Phase A (older Melange, or pack v1): the mod's single player, shared with the video party by MEDIA.claim (the
--     video always wins), YouTube only, opened at 360p and never drawn here.
-- A non-live song follows the host's clock with p:follow (the host follows its own clock: no hostId on 0.18; a Phase A
-- host, whose Melange refuses that, seeks and plays by itself). A live song (radio) only mirrors play and pause. The
-- host never waits for a listener; "ended" never reaches the host's clock except for a song of unknown length, which
-- the host's own player (or a muted probe when the host does not listen) measures. Volume is the listener's
-- musicVolume, ducked to 30 % while the party's video is audible here; "Mute here" (MUSIC.setListen) closes it.
-- MEDIA.claim(owner): "video" before the party opens its player, "music" before TAPE opens one.
do
  local RETRY = 1500                 -- ms before a failed open of the same song is tried again
  local TRIES = 3                    -- opens of one song (per epoch) before TAPE gives up on it here
  local DUCK = 0.3                   -- the music's share of its volume while the party's video is audible
  local PROBE_WAIT = 30000           -- host: a probe that learnt nothing in this long is closed
  local SELF_DRIFT, SELF_EVERY = 1.5, 2000   -- Phase A host: seek beyond this drift (s), checked this often (ms)
  local FEATURE = {soundcloud = "sources", bandcamp = "sources", archive = "sources", jamendo = "sources",
    radio = "radio"}

  local p, pid, cur = nil, nil, nil  -- the player, its p:id() (Melange 0.18), {i, uri, live, B, fe, fa, s, self}
  local pst = nil                    -- p:state() of this frame
  local loaded = false
  local why = nil                    -- why no song plays here: TAPE.why()
  local fail = nil                   -- {i, e, n, at}: opens of this song failed
  local dead = {}                    -- "i:e" -> true: this song failed here for this epoch; not again
  local probe = nil                  -- host: {i, p, pid, at}
  local probed = {}                  -- host: item id -> true (one probe per song)
  local applied = {}                 -- the volume sent to the player
  local vfail = nil                  -- {want, mode, at}: p:video(want) was refused (nothing is asked again at once)
  local vwhy = nil                   -- why the picture is not on: "busy", "party" or nil
  local sized = nil                  -- the last p:size sent: "wxh"
  local selfAt = -1e9

  local function pack()
    local ok, pk = pcall(wum.media.pack)
    return ok and type(pk) == "table" and pk or nil
  end

  -- Phase B: this machine's Melange and media pack play audio-only players and the new sources.
  function TAPE.phaseB()
    local pk = pack()
    return pk ~= nil and type(pk.features) == "table" and pk.features.audio == true
  end

  -- Why this machine cannot play (or, as the host, check) songs of a classify kind: nil, "pack" (no media pack
  -- ready) or "pack-update" (the kind needs Melange 0.18 and media pack v2).
  function TAPE.kindWhyNot(kind)
    local pk = pack()
    if not pk or pk.state ~= "ready" then return "pack" end
    if kind == "youtube" then return nil end
    local f = type(pk.features) == "table" and pk.features or {}
    if FEATURE[kind] and f.audio == true and f[FEATURE[kind]] == true then return nil end
    return "pack-update"
  end

  local function playerId(x)
    if x and x.id then
      local ok, id = pcall(x.id, x)
      if ok then return id end
    end
    return nil
  end

  ---------------------------------------------------------------- arbitration (Phase A)

  local function closeProbe()
    if probe then pcall(probe.p.close, probe.p) end
    probe = nil
  end

  local function close(reason)
    if p then pcall(p.close, p) end
    p, pid, cur, pst, loaded, applied, sized, vwhy = nil, nil, nil, nil, false, {}, nil, nil
    if reason then why = reason end
  end

  -- Closes the music player and the probe (the party's video needs the single player, or the lane stopped).
  function TAPE.release(reason)
    closeProbe()
    close(reason)
  end

  -- True if `owner` may hold a player now. "video" always may: on Phase A the music player is closed first.
  -- "music" may unless, on Phase A, a party video item is open (any phase but none and ended: an ended item's player
  -- is handed over).
  function MEDIA.claim(owner)
    if owner == "video" then
      if not TAPE.phaseB() and (p or probe) then TAPE.release("video") end
      -- Phase B: the picture is one per mod, so the music's goes back before the party's video opens
      if TAPE.phaseB() and p and cur and cur.vid then
        if pcall(p.video, p, false) then cur.vid, sized = false, nil end
      end
      return true
    end
    if TAPE.phaseB() then return true end
    if PARTY.role() == "none" or not PARTY.player() then return true end
    if PARTY.phase() == "ended-item" and PARTY.yieldPlayer then
      PARTY.yieldPlayer()
      return PARTY.player() == nil
    end
    return false
  end

  ---------------------------------------------------------------- volume

  function TAPE.volume()
    return math.floor(U.clamp(U.num(U.pref("musicVolume", CFG.get("musicVolume"))) or 60, 0, 100))
  end

  function TAPE.setVolume(v)
    v = U.num(v)
    if not v then return nil, "volume" end
    U.setPref("musicVolume", math.floor(U.clamp(v, 0, 100) + 0.5))
    return true
  end

  -- True while the party's video is audible here: the music ducks under it.
  function TAPE.ducked() return PARTY.videoAudible ~= nil and PARTY.videoAudible() == true end

  local function effVolume()
    local v = TAPE.volume()
    if TAPE.ducked() then v = math.floor(v * DUCK + 0.5) end
    return v
  end

  ---------------------------------------------------------------- background video (design 5.6)

  local VMODES = {off = true, tile = true, backdrop = true}

  -- The per-listener pref musicVideo: "off" (default, audio-only on Phase B), "tile" or "backdrop".
  function TAPE.videoMode()
    local m = U.pref("musicVideo", CFG.get("musicVideo"))
    return VMODES[m] and m or "off"
  end

  function TAPE.setVideoMode(m)
    if not VMODES[m] then return nil, "mode" end
    U.setPref("musicVideo", m)
    vfail = nil
    return true
  end

  -- The video modes only apply to YouTube songs; the other kinds have no picture.
  function TAPE.videoItem(it)
    return it ~= nil and it.k ~= nil and MUSIC.KIND_NAME[it.k] == "youtube"
  end

  local function partyVideo() return PARTY.active() and PARTY.player() ~= nil end

  -- Should the music player show a picture now? Not while the party's video holds the picture.
  local function wantsVideo(it)
    return TAPE.videoMode() ~= "off" and TAPE.videoItem(it) and not partyVideo()
  end

  -- True while the music player has a picture (Phase A: always, for YouTube; Phase B: after p:video(true)).
  function TAPE.hasVideo()
    if not p or not cur or cur.live then return false end
    return cur.B and cur.vid == true or (not cur.B and TAPE.videoItem(MUSIC.current()))
  end

  -- "party" while the party's video is open and a mode other than off wants the picture; "busy" when Melange
  -- refused it; nil otherwise.
  function TAPE.videoWhy()
    if TAPE.videoMode() == "off" or not TAPE.videoItem(MUSIC.current()) then return nil end
    if partyVideo() then return "party" end
    return vwhy
  end
  TAPE.VIDEO_LINES = {party = "Video is in use by the party", busy = "Video is in use by the party"}

  -- Tells the decoder the drawn size (p:size), once per change.
  function TAPE.size(w, h)
    if not p or not TAPE.hasVideo() then return end
    w, h = math.floor(w + 0.5), math.floor(h + 0.5)
    local key = w .. "x" .. h
    if key == sized or w < 2 or h < 2 then return end
    sized = key
    pcall(p.size, p, w, h)
  end

  -- Draws the picture into a rect; returns the contained picture rect, or nil without a frame yet.
  function TAPE.drawVideo(x0, y0, x1, y1, o)
    if not p or not TAPE.hasVideo() or not wum.draw.media then return nil end
    local ok, a, b, c, d = pcall(wum.draw.media, p, x0, y0, x1, y1, o or {fit = "cover"})
    if ok and type(a) == "number" then return a, b, c, d end
    return nil
  end

  -- Phase B: switches the picture with p:video when the mode or the song changed.
  local function videoTick(it, now)
    if not (p and cur and cur.B and not cur.live) then return end
    local want = wantsVideo(it)
    if want == (cur.vid == true) then vwhy = nil; return end
    local mode = TAPE.videoMode()
    if vfail and vfail.want == want and vfail.mode == mode and vfail.i == cur.i and now - vfail.at < RETRY then return end
    local ok, r = pcall(p.video, p, want)
    if ok and r then
      cur.vid, vwhy, vfail, sized = want, nil, nil, nil
    else
      vfail = {want = want, mode = mode, i = cur.i, at = now}
      vwhy = "busy"
    end
  end

  ---------------------------------------------------------------- reads

  function TAPE.player() return p end
  function TAPE.playerId() return pid end
  function TAPE.state() return pst end
  function TAPE.why() return why end
  function TAPE.probing() return probe ~= nil end
  function TAPE.loaded() return loaded end

  -- True while TAPE plays the party's song audibly here (MUSIC.audible: the game music stays silent).
  function TAPE.audible()
    if not p or not pst or pst.paused ~= false or MUSIC.state().s ~= "play" then return false end
    return (applied.v or 0) > 0
  end

  -- A line for the now-playing chip and card about the media song `it` here.
  local LINES = {
    muted = "Muted here",
    pack = "Download the media pack in the watch party panel to listen",
    ["pack-update"] = "Update to Melange 0.18 and its media pack to hear this",
    video = "Music waits while a video is open",
    error = "Can't play this song here",
    clock = "Syncing with the host",
    helper = "The media player is restarting",
    busy = "Another player is in use",
  }
  TAPE.LINES = LINES
  function TAPE.line(it)
    if MUSIC.state().s == "pause" then return "Paused" end
    local nt = MUSIC.nowTitle()
    if TAPE.audible() then
      if nt then return nt end
      return (it and it.artists ~= "" and it.artists) or "Playing"
    end
    if why and LINES[why] then return LINES[why] end
    if p and not loaded then return "Loading" end
    return nt or (it and it.artists) or ""
  end

  ---------------------------------------------------------------- following

  local function fst(st) return {e = st.e, i = st.i, s = st.s, p = st.p / 1000, r = 1, a = st.a} end

  -- Phase A host (its Melange answers p:follow without a hostId with "invalid"): seek and play by itself.
  local function selfSync(st, force)
    local want = MUSIC.pos(st, 0) / 1000
    local t = pst and U.num(pst.time)
    if force or (t and math.abs(t - want) > SELF_DRIFT) then p:seek(math.max(0, want)) end
    if st.s == "play" then p:play() else p:pause() end
  end

  local function follow(st)
    cur.fe, cur.fa = st.e, st.a
    if cur.live then
      if cur.s ~= st.s then
        cur.s = st.s
        if st.s == "play" then p:play() else p:pause() end
      end
      return
    end
    if cur.self then return selfSync(st, true) end
    local ok, r
    if NET.isHost() then
      ok, r = pcall(p.follow, p, fst(st))
      if not (ok and r) then
        cur.self = true                   -- a Melange before 0.18: this machine's own clock needs a hostId
        selfSync(st, true)
      end
    else
      p:follow(fst(st), NET.hostId())
    end
  end

  local function keyOf(st) return st.i .. ":" .. st.e end

  local function open(it, st)
    local B = TAPE.phaseB()
    local live = it.live == true
    local o = {url = it.uri, paused = true, volume = effVolume(), mute = false}
    local vid = B and not live and wantsVideo(it)
    if B then o.audioOnly = not vid else o.quality = 360 end
    if not live then o.start = math.max(0, MUSIC.position() / 1000) end
    local np, w = wum.media.open(o)
    if not np then
      local n = (fail and fail.i == st.i and fail.e == st.e) and fail.n + 1 or 1
      fail = {i = st.i, e = st.e, n = n, at = U.now()}
      if n >= TRIES then dead[keyOf(st)] = true end
      why = (w == "busy" or w == "helper" or w == "pack" or w == "pack-update") and w or "error"
      return
    end
    p, pid, loaded, pst = np, playerId(np), false, nil
    cur = {i = it.id, uri = it.uri, live = live, B = B, e = st.e, s = nil, vid = vid or false}
    applied = {v = o.volume}
    sized, vfail, vwhy = nil, nil, nil
    why = nil
    fail = nil
    follow(st)
  end

  -- What should play here now: the current media song, or nil and why not (nil: not a media song at all).
  local function wanted(st)
    local it = MUSIC.current()
    if not it or not it.k or st.s == "stop" then return nil, nil end
    if not MUSIC.listening() then return nil, "muted" end
    local w = TAPE.kindWhyNot(MUSIC.KIND_NAME[it.k])
    if w then return nil, w end
    if dead[keyOf(st)] then return nil, "error" end
    if not NET.isHost() and not MUSIC.hostOffset() then return nil, "clock" end
    if not MEDIA.claim("music") then return nil, "video" end
    return it
  end

  ---------------------------------------------------------------- the host's probe of a song of unknown length

  local function probeTick(now, st)
    local it = MUSIC.current()
    if probe then
      if not it or it.id ~= probe.i or it.durationMs > 0 or now - probe.at > PROBE_WAIT then closeProbe() end
      return
    end
    if p or not NET.isHost() or not it or not it.k or it.live or it.durationMs > 0 or it.checking then return end
    if st.s == "stop" or probed[it.id] or TAPE.kindWhyNot(MUSIC.KIND_NAME[it.k]) or not MEDIA.claim("music") then return end
    probed[it.id] = true
    local B = TAPE.phaseB()
    local o = {url = it.uri, paused = true, mute = true, volume = 0, start = 0}
    if B then o.audioOnly = true else o.quality = 360 end
    local np = wum.media.open(o)
    if np then probe = {i = it.id, p = np, pid = playerId(np), at = now} end
  end

  ---------------------------------------------------------------- the lane in the log

  -- Logs which music lane this machine runs once the pack is ready, and again when it changes (a pack update):
  -- the Phase A fallback (Melange before 0.18 or media pack v1) or Phase B. Checked once a second.
  local laneMode, laneAt = nil, -1e9
  local function logLane(now)
    if now - laneAt < 1000 then return end
    laneAt = now
    local pk = pack()
    if not pk or pk.state ~= "ready" then return end
    local f = type(pk.features) == "table" and pk.features or {}
    local m = f.audio == true and "B" or "A"
    if m == laneMode then return end
    laneMode = m
    if m == "A" then
      U.log("info", "music lane: Phase A fallback (Melange before 0.18 or media pack " .. tostring(pk.version) ..
        "): YouTube songs only, through the shared player at 360p; a party video takes the player first")
    else
      U.log("info", "music lane: Phase B (media pack " .. tostring(pk.version) .. "): audio-only player; sources " ..
        (f.sources == true and "on" or "off") .. ", radio " .. (f.radio == true and "on" or "off"))
    end
  end

  ---------------------------------------------------------------- tick

  function TAPE.tick()
    local now = U.now()
    logLane(now)
    local st = MUSIC.state()
    local it, w = wanted(st)
    if not it then
      if p then close(w) else why = w end
    elseif p and (cur.i ~= it.id or cur.uri ~= it.uri or cur.B ~= TAPE.phaseB()) then
      close()
    elseif p and cur.live and st.e ~= cur.e and st.s == "play" and cur.s == "pause" then
      close()                              -- a station resumes at its live edge, not where it paused
    end
    if it and not p then
      if not (fail and fail.i == st.i and fail.e == st.e and now - fail.at < RETRY) then open(it, st) end
    end
    if p then
      if st.e ~= cur.fe or st.a ~= cur.fa then
        cur.e = st.e
        follow(st)
      end
      local ok, s = pcall(p.state, p)
      pst = ok and type(s) == "table" and s or nil
      if cur.self and not cur.live and pst and now - selfAt >= SELF_EVERY then
        selfAt = now
        selfSync(st, false)
      end
      local v = effVolume()
      if applied.v ~= v then
        applied.v = v
        p:volume(v)
      end
      if cur.live and pst then MUSIC.setIcy(cur.i, pst.icyTitle) end
    end
    if p then videoTick(it, now) end
    probeTick(now, st)
  end

  ---------------------------------------------------------------- media events

  -- An event about TAPE's player or probe: by `player` on Melange 0.18; before it (one player per mod) any player
  -- event while the party holds no player.
  local function whose(ev)
    if ev.player ~= nil then
      if p and ev.player == pid then return "main" end
      if probe and ev.player == probe.pid then return "probe" end
      return nil
    end
    if PARTY.player() then return nil end
    if p then return "main" end
    if probe then return "probe" end
    return nil
  end

  wum.events.on("melange.media", U.guard("tape.media", function(ev)
    local ty = ev.type
    if ty ~= "loaded" and ty ~= "ended" and ty ~= "error" and ty ~= "helper" then return end
    if ty == "helper" then
      if p and ev.state ~= "ready" then why = "helper" elseif p and why == "helper" then why = nil end
      return
    end
    local who = whose(ev)
    if not who then return end
    if who == "probe" then
      local id = probe.i
      if ty == "loaded" and U.num(ev.duration) and ev.duration > 0 then
        MUSIC.setDuration(id, ev.duration * 1000)
        closeProbe()
      elseif ty == "error" or (ty == "ended" and ev.reason == "error") then
        closeProbe()
        MUSIC.dropBroken(id)
      end
      return
    end
    local i = cur and cur.i
    if ty == "loaded" then
      loaded = true
      if NET.isHost() and U.num(ev.duration) and ev.duration > 0 then MUSIC.setDuration(i, ev.duration * 1000) end
    elseif ty == "ended" and ev.reason == "eof" then
      if NET.isHost() then MUSIC.mediaEnded(i) end
    elseif ty == "error" or (ty == "ended" and ev.reason == "error") then
      local st = MUSIC.state()
      dead[keyOf(st)] = true
      close("error")
      local it = MUSIC.find(i)
      -- the host cannot learn the end of a song of unknown length it cannot play: it leaves the queue
      if NET.isHost() and it and it.durationMs <= 0 and not it.live then MUSIC.dropBroken(i) end
    end
    U.emit("music.changed")
  end))

  -- A new lobby or owner: songs and epochs start over.
  local function forget()
    TAPE.release()
    dead, probed, fail, why = {}, {}, nil, nil
  end
  U.on("net.owner", forget)
  U.on("net.enter", forget)
  U.on("net.leave", forget)

  -- Test hook.
  function TAPE.debug()
    return {open = p ~= nil, pid = pid, why = why, live = cur and cur.live, self = cur and cur.self,
      volume = applied.v, probe = probe and probe.i, loaded = loaded}
  end

  wum.timers.every(0, U.guard("tape", TAPE.tick))
end
