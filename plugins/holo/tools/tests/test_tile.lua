-- The background video of the music lane (Holo 1.3, design 5.6): the tile under the chip (LAYOUT.tileRect and
-- MUI.drawTile) and the Music-tab backdrop, with the pref musicVideo (off, tile, backdrop). Layout: no overlap at
-- either side or either scale; behaviour: p:video, p:size, the hiding rules, the click toggle, the party's video.
local MW = require("mock_wum")

local fails = 0
local function check(cond, what)
  if not cond then
    fails = fails + 1
    io.stderr:write("  FAIL: " .. what .. "\n")
  end
end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 0.01) end
local function overlap(a, b)
  return a[1] < b[3] and b[1] < a[3] and a[2] < b[4] and b[2] < a[4]
end

local YT = "https://www.youtube.com/watch?v=til00000001"
local VID = "https://youtu.be/vid00000001"

-- Melange 0.18 with media pack v2 on top of the frozen mock: p:video, a single picture per mod.
local function machine(state)
  local wum, mock = MW.new()
  mock.pack.proto = 2
  mock.pack.features = {audio = true, sources = true, search = true, radio = true}
  state = state or {inMatch = false}
  wum.game.inMatch = function() return state.inMatch end
  local baseOpen = wum.media.open
  local nextPid = 0
  local function pictures()
    local n = 0
    for _, x in ipairs(mock.players) do
      if not x.closed and not x.opts.audioOnly then n = n + 1 end
    end
    return n
  end
  wum.media.open = function(o)
    if not o.audioOnly and pictures() >= 1 then return nil, "busy" end
    local p, why = baseOpen(o)
    if not p then return nil, why end
    nextPid = nextPid + 1
    p._id = nextPid
    function p:id() return self._id end
    p.video = function(self, on)
      if self.closed then return nil, "closed" end
      if on and self.opts.audioOnly and pictures() >= 1 then return nil, "busy" end
      self.opts.audioOnly = not on
      self.videoCalls = (self.videoCalls or 0) + 1
      return true
    end
    return p
  end
  wum._holoTest = {}
  local _, ok, err = MW.load("mod/client/init.lua", wum)
  check(ok, "init.lua runs: " .. tostring(err))
  mock.frame()
  return {wum = wum, mock = mock, ns = wum._holoTest.ns, state = state}
end

local function errors(m) return m.mock.logsOf("error") end

local function play(m, url)
  local MUSIC = m.ns.MUSIC
  m.mock.frames(40)
  MUSIC.addLink(url)
  m.mock.frame()
  for n = #m.mock.resolves, 1, -1 do
    local r = m.mock.resolves[n]
    if r.url == url and not r.done then
      r.done = true
      r.fn({items = {{url = url, title = "Tile song", duration = 600, artist = "Chan"}}})
    end
  end
  local it
  for _, x in ipairs(MUSIC.items()) do if x.uri == url then it = x end end
  MUSIC.playItem(it.id, 0)
  m.mock.frames(3)
end

-- The media draws of the last frame whose rect starts at (x0, y0).
local function tileDraws(m, x0, y0)
  local out = {}
  for _, c in ipairs(m.mock.drawOf("media")) do
    local a = c.args
    if near(a[2], x0, 0.5) and near(a[3], y0, 0.5) then out[#out + 1] = c end
  end
  return out
end

---------------------------------------------------------------- 1. geometry

do
  local m = machine()
  local L, MUI = m.ns.LAYOUT, m.ns.MUI
  local sizes = {{1920, 1080}, {1280, 720}}
  for _, wh in ipairs(sizes) do
    m.mock.window = {wh[1], wh[2]}
    for _, k in ipairs{80, 100, 130} do
      m.wum.config.set("uiScale", k)
      for _, side in ipairs{"right", "left"} do
        m.wum.config.set("panelSide", side)
        m.mock.frames(31)
        local W, H = wh[1], wh[2]
        local s0 = math.max(0.6, math.min(2.5, H / 1080))
        local s = s0 * k / 100
        local cx0, cy0, cx1, cy1 = MUI.chipRect()
        local px0, py0, px1, py1 = L.pillRect()
        local tag = string.format("%dx%d scale %d %s", W, H, k, side)
        for _, big in ipairs{false, true} do
          for _, inM in ipairs{false, true} do
            for _, pillOn in ipairs{false, true} do
              local x0, y0, x1, y1 = L.tileRect(W, H, side, big, pillOn, inM)
              local what = tag .. (big and " big" or " small") .. (inM and " match" or " lobby")
                .. (pillOn and " pill" or "")
              check(x0 >= 0 and y0 >= 0 and x1 <= W and y1 <= H, what .. ": inside the window")
              check(near((x1 - x0) / (y1 - y0), 16 / 9, 0.01), what .. ": 16:9")
              check(not overlap({x0, y0, x1, y1}, {cx0, cy0, cx1, cy1}), what .. ": clear of the chip")
              check(y0 >= cy1, what .. ": under the chip")
              if pillOn then
                check(not overlap({x0, y0, x1, y1}, {px0, py0, px1, py1}), what .. ": clear of the pill")
              end
              if inM then
                check(y0 >= 24 * s + L.WIND_OFFSET * s0 + 9 * s - 0.01, what .. ": below the wind disc offset")
              end
              if not big and not pillOn then check(near(x1 - x0, 256 * s), what .. ": 256 wide times the scale") end
              if side == "right" then
                check(near(x1, W - 16 * s), what .. ": at the player's side")
              else
                check(near(x0, 16 * s), what .. ": at the player's side")
              end
            end
          end
        end
      end
    end
  end
  check(#errors(m) == 0, "no errors: " .. table.concat(errors(m), "; "))
end

---------------------------------------------------------------- 2. off, tile, hiding

do
  local m = machine()
  local TAPE, MUSIC, PARTY, QUEUE, L, MUI = m.ns.TAPE, m.ns.MUSIC, m.ns.PARTY, m.ns.QUEUE, m.ns.LAYOUT, m.ns.MUI
  check(TAPE.videoMode() == "off", "the default is off")
  play(m, YT)
  local mp = TAPE.player()
  check(mp and mp.opts.audioOnly == true, "musicVideo off: audioOnly is true")
  check(MUI.tileRect() == nil and not TAPE.hasVideo(), "off: no tile")
  check(TAPE.setVideoMode("tile") == true, "tile is set")
  m.mock.frames(4)
  check(mp.opts.audioOnly == false and TAPE.hasVideo(), "tile: the player gets its picture (p:video)")
  local x0, y0, x1, y1 = MUI.tileRect()
  check(x0 ~= nil and near(x1 - x0, 256) and near(y1 - y0, 144), "the tile is 256x144 at 1080p: " .. tostring(x0))
  check(#tileDraws(m, x0, y0) == 1, "the picture is drawn into the tile")
  check(mp.sized and mp.sized[1] == 256 and mp.sized[2] == 144, "p:size gets the drawn size")
  -- F9 hides the tile, the music keeps playing
  m.mock.hotkey("F9")
  m.mock.frames(10)
  check(L.view() == "hidden" and MUI.tileRect() == nil and #tileDraws(m, x0, y0) == 0, "F9 hides the tile")
  check(TAPE.player() == mp and not mp.closed and MUSIC.state().s == "play", "the music keeps playing")
  m.mock.hotkey("F9")
  m.mock.frames(10)
  check(MUI.tileRect() ~= nil, "F9 again shows it")
  -- the pause fade
  m.mock.setUI{pause = true}
  m.mock.frames(10)
  check(MUI.tileRect() == nil, "the pause fade hides the tile")
  m.mock.setUI{pause = false}
  m.mock.frames(10)
  check(MUI.tileRect() ~= nil, "and it returns")
  -- pointer mode: a click toggles the larger size
  check(not MUI.tileBig(), "small first")
  local regions = {}
  for _, r in ipairs(m.mock.regions()) do regions[r.id] = r end
  check(regions["music.tile"] == nil, "no region without pointer mode")
  m.mock.cursorSource = "match"
  m.mock.hotkey("F7")
  m.mock.frames(3)
  check(m.mock.pointerActive(), "F7 starts pointer mode")
  regions = {}
  for _, r in ipairs(m.mock.regions()) do regions[r.id] = r end
  check(regions["music.tile"] ~= nil, "a region in pointer mode")
  local r = regions["music.tile"]
  if r then
    m.mock.click((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2)
    m.mock.frames(3)
  end
  check(MUI.tileBig(), "a click makes it the corner player's size")
  local bx0, _, bx1 = MUI.tileRect()
  check(bx0 and near(bx1 - bx0, 0.22 * 1920), "the big tile is the corner player's width")
  m.mock.hotkey("F7")
  m.mock.frames(2)
  -- the party's video takes the picture and the tile vanishes
  QUEUE.add(VID)
  check(PARTY.start() == true, "the party starts")
  m.mock.frames(3)
  check(PARTY.player() ~= nil, "the party opened its player (the music gave the picture back)")
  check(mp.opts.audioOnly == true and not mp.closed, "the music player is audio-only again and plays")
  check(MUI.tileRect() == nil, "the tile vanishes while the party's video shows")
  check(TAPE.videoWhy() == "party", "the reason is the party")
  PARTY.stop()
  m.mock.frames(80)
  check(MUI.tileRect() ~= nil and mp.opts.audioOnly == false, "after the party the tile is back")
  check(#errors(m) == 0, "no errors: " .. table.concat(errors(m), "; "))
end

---------------------------------------------------------------- 3. aiming in a match

do
  local st = {inMatch = false}
  local m = machine(st)
  local TAPE, L, MUI = m.ns.TAPE, m.ns.LAYOUT, m.ns.MUI
  play(m, YT)
  TAPE.setVideoMode("tile")
  m.mock.frames(4)
  m.mock.setLobby{lobby = "L", me = "A", owner = "A", isHost = true, phase = "match", members = {
    {id = "A", name = "A", me = true, host = true, peer = true}}}
  m.mock.setOnline(true)
  st.inMatch = true
  m.mock.setTurn{team = 1, worm = 1, mine = true}
  m.mock.frames(10)
  local x0, y0 = MUI.tileRect()
  check(x0 ~= nil and y0 >= 24 + L.WIND_OFFSET + 9 - 0.01, "in a match the tile sits below the wind disc: " .. tostring(y0))
  m.mock.groups = {"InGame", "WormFirstPersonAiming"}
  m.mock.frames(20)
  check(MUI.tileRect() == nil, "aiming hides the tile")
  check(TAPE.player() and not TAPE.player().closed, "the music keeps playing while aiming")
  m.mock.groups = {"InGame"}
  m.mock.frames(20)
  check(MUI.tileRect() ~= nil, "it returns after aiming")
  m.mock.emitNow("Input.FirePressed", {})
  m.mock.frames(20)
  check(MUI.tileRect() == nil, "fire hides it")
  m.mock.emitNow("Input.FireReleased", {})
  m.mock.emitNow("melange.match.end", {})
  m.mock.frames(20)
  check(MUI.tileRect() ~= nil, "and it comes back")
  check(#errors(m) == 0, "no errors: " .. table.concat(errors(m), "; "))
end

---------------------------------------------------------------- 4. the backdrop

do
  local m = machine()
  local TAPE, PARTY, SETUP, MUI = m.ns.TAPE, m.ns.PARTY, m.ns.SETUP, m.ns.MUI
  play(m, YT)
  TAPE.setVideoMode("backdrop")
  m.mock.frames(4)
  local mp = TAPE.player()
  check(mp.opts.audioOnly == false and TAPE.hasVideo(), "backdrop: the player has its picture")
  check(MUI.tileRect() == nil, "backdrop shows no tile")
  PARTY.setSetup(true)
  SETUP.setTab("music")
  m.mock.frames(6)
  local d = m.mock.drawOf("media")
  check(#d >= 1, "the Music tab draws the video")
  local a = d[#d] and d[#d].args
  check(a and a[4] - a[2] > 300 and a[5] - a[3] > 60 and a[6] and a[6].fit == "cover", "behind the now-playing card")
  check(mp.sized and mp.sized[1] > 300, "p:size gets the card's size")
  PARTY.setSetup(false)
  m.mock.frames(4)
  check(#m.mock.drawOf("media") == 0, "with the panel closed nothing is drawn")
  TAPE.setVideoMode("off")
  m.mock.frames(4)
  check(mp.opts.audioOnly == true, "off again: audio-only")
  check(#errors(m) == 0, "no errors: " .. table.concat(errors(m), "; "))
end

---------------------------------------------------------------- 5. busy: the party holds the picture

do
  local m = machine()
  local TAPE, PARTY, QUEUE = m.ns.TAPE, m.ns.PARTY, m.ns.QUEUE
  m.mock.frames(40)
  QUEUE.add(VID)
  PARTY.start()
  m.mock.frames(3)
  play(m, YT)
  TAPE.setVideoMode("tile")
  m.mock.frames(10)
  local mp = TAPE.player()
  check(mp and mp.opts.audioOnly == true and not TAPE.hasVideo(), "the party holds the picture: audio-only")
  check(TAPE.videoWhy() == "party" and TAPE.VIDEO_LINES.party == "Video is in use by the party", "says why")
  check(#errors(m) == 0, "no errors: " .. table.concat(errors(m), "; "))
end

if fails > 0 then
  io.stderr:write("test_tile: " .. fails .. " check(s) failed\n")
  os.exit(1)
end
print("test_tile: all checks passed")
