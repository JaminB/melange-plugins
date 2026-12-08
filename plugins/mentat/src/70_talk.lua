-- TALK: what the computer's worms say, as bubbles over their heads. The sim picks who says what (mod/sim/main.lua), alike on
-- every machine; each shows it once. Also logs the voice each computer team got.
do
  local SHOW, FADE, MOST = 4.5, 0.25, 3       -- seconds, seconds, bubbles at once
  local WRAP = 26                             -- characters a row
  local HEAD = 34                             -- units over a worm's feet: clear of the game's name and health

  TALK.EVENTS = {"turn", "kill", "big", "hit", "ally", "miss", "plugin", "exec", "drown", "cursed"}
  TALK.LINES = 8

  -- The lines, checked: persona -> event -> 8 strings. A list of problems.
  function TALK.load(data)
    local out, bad, known = {}, {}, {}
    for _, e in ipairs(TALK.EVENTS) do known[e] = true end
    for id in pairs(PERSONAS_DATA) do
      out[id] = {}
      local p = data[id] or {}
      for e in pairs(p) do if not known[e] then bad[#bad + 1] = id .. "." .. e .. ": no such event" end end
      for _, e in ipairs(TALK.EVENTS) do
        local list = {}
        for l in (p[e] or ""):gmatch("[^\n]+") do list[#list + 1] = l end
        if #list ~= TALK.LINES then bad[#bad + 1] = id .. "." .. e .. ": " .. #list .. " lines, not " .. TALK.LINES end
        out[id][e] = list
      end
    end
    TALK.lines = out
    table.sort(bad)
    return bad
  end
  for _, b in ipairs(TALK.load(TAUNTS_DATA)) do U.log("error", "taunts.lua:", b) end

  function TALK.wrap(text)
    local rows, row = {}, ""
    for word in text:gmatch("%S+") do
      if row ~= "" and #row + 1 + #word > WRAP then
        rows[#rows + 1] = row
        row = word
      else
        row = row == "" and word or row .. " " .. word
      end
    end
    rows[#rows + 1] = row
    return rows
  end

  local bubbles, last = {}, 0
  TALK.bubbles = function() return bubbles end

  local function allied(a, b)
    local side = {}
    for _, t in ipairs(wum.game.teams and wum.game.teams() or {}) do side[t.slot] = t.alliance end
    return a ~= b and side[a] ~= nil and side[a] == side[b]
  end

  -- One taunt of the sim's. Every number is taken once, in order.
  function TALK.say(v)
    if type(v) ~= "table" or type(v.n) ~= "number" or v.n <= last then return end
    last = v.n
    local t = wum.game.notes("mentat")["team." .. v.team]
    local p = t and TALK.lines[t.persona]
    local text = p and p[v.event] and p[v.event][v.line]
    if not text then return end
    if v.about >= 0 and allied(v.team, v.about) then return end     -- no jeering at an ally
    for i = #bubbles, 1, -1 do
      if bubbles[i].worm == v.worm then table.remove(bubbles, i) end
    end
    if #bubbles >= MOST then table.remove(bubbles, 1) end
    bubbles[#bubbles + 1] = {n = v.n, team = v.team, worm = v.worm, event = v.event, line = v.line, text = text,
      rows = TALK.wrap(text), t0 = os.clock()}
    U.log("info", string.format("bubble n=%d team=%d worm=%d event=%s line=%d: %s", v.n, v.team, v.worm, v.event, v.line, text))
  end

  -- A bubble that is nobody's taunt but a notice (a seat taken, or given back), over a worm of the team: the active one when it
  -- is the team's turn, else its first living worm. Shown on every machine from the same event, never sent. True when shown.
  local notices = 0
  function TALK.announce(team, text)
    local turn, pick = wum.game.turn() or {}, nil
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.team == team and w.alive then
        if not pick or (turn.team == team and w.slot == turn.worm) then pick = w end
      end
    end
    if not pick then return false end
    notices = notices - 1
    for i = #bubbles, 1, -1 do
      if bubbles[i].worm == pick.slot then table.remove(bubbles, i) end
    end
    if #bubbles >= MOST then table.remove(bubbles, 1) end
    bubbles[#bubbles + 1] = {n = notices, team = team, worm = pick.slot, event = "seat", line = 0, text = text, rows = TALK.wrap(text),
      t0 = os.clock(), pos = pick.pos, name = pick.name}
    U.log("info", string.format("bubble n=%d team=%d worm=%d event=seat: %s", notices, team, pick.slot, text))
    return true
  end

  -- A filled rounded box as triangles, r: the corners' radius.
  local function box(x0, y0, x1, y1, r, rgba)
    local pts, v = {}, {}
    for c, q in ipairs{{x1 - r, y1 - r}, {x0 + r, y1 - r}, {x0 + r, y0 + r}, {x1 - r, y0 + r}} do
      for i = 0, 5 do
        local a = (c - 1 + i / 5) * math.pi / 2
        pts[#pts + 1] = {q[1] + r * math.cos(a), q[2] + r * math.sin(a)}
      end
    end
    local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    for i, p in ipairs(pts) do
      local q = pts[i % #pts + 1]
      for _, x in ipairs{cx, cy, rgba, p[1], p[2], rgba, q[1], q[2], rgba} do v[#v + 1] = x end
    end
    wum.draw.hudTris(v)
  end

  local function draw(b, pos, name, W, H, alpha)
    local a = math.floor(alpha * 255)
    local size = math.max(14, H / 38)
    local x, y
    if pos then x, y = wum.render.worldToScreen{pos.x, pos.y + HEAD, pos.z} end
    local rows = b.rows
    local tail = x and x > 0 and x < W and y > 0 and y < H
    if not tail then                              -- out of sight: at the top, with its name
      rows = {name .. ":", table.unpack(b.rows)}
      x, y = W / 2, H * 0.3
    end
    local w, rowH = 0, size * 1.25
    for _, r in ipairs(rows) do w = math.max(w, (wum.draw.textSize(r, size))) end
    local pad, point = size * 0.7, size * 0.8
    w = w + 2 * pad
    local h = rowH * #rows + 1.2 * pad
    local x0 = math.max(4, math.min(W - w - 4, x - w / 2))
    local y1 = math.max(h + 4, math.min(H - 4, y - point))
    local y0 = y1 - h
    local edge, fill = 0x2B1A0E00 | a, 0xFFF6DF00 | a
    local line = math.max(2, size / 7)
    box(x0 - line, y0 - line, x0 + w + line, y1 + line, pad + line, edge)
    local tx = math.max(x0 + pad + point, math.min(x0 + w - pad - point, x))
    if tail then wum.draw.hudTris{tx - point * 0.6 - line, y1, edge, tx + point * 0.6 + line, y1, edge, x, y + line, edge} end
    box(x0, y0, x0 + w, y1, pad, fill)
    if tail then wum.draw.hudTris{tx - point * 0.6, y1 - 1, fill, tx + point * 0.6, y1 - 1, fill, x, y - line, fill} end
    for i, r in ipairs(rows) do
      wum.draw.hudText(x0 + w / 2, y0 + 0.6 * pad + (i - 1) * rowH, r, 0x1B100800 | a, size, {align = "center", shadow = false})
    end
  end

  -- The frame's bubbles. Positions are the worms', and a dead worm's last.
  function TALK.draw()
    if #bubbles == 0 then return end
    local now, at = os.clock(), {}
    for _, w in ipairs(wum.game.worms() or {}) do at[w.slot] = w end
    local W, H = wum.render.windowSize()
    for i = #bubbles, 1, -1 do
      local b = bubbles[i]
      local age = now - b.t0
      if age > SHOW then
        table.remove(bubbles, i)
      else
        local w = at[b.worm]
        if w then b.pos, b.name = w.pos, w.name end
        draw(b, b.pos, b.name or "", W, H, math.max(0, math.min(1, age / FADE, (SHOW - age) / FADE)))
        if not b.drawn then
          b.drawn = true
          U.log("info", string.format("bubble drawn n=%d", b.n))
        end
      end
    end
  end

  -- The voice the game gave each computer team, against its persona's.
  local voiced
  function TALK.voices()
    if voiced then return end
    local notes, speech = wum.game.notes("mentat"), {}
    for _, p in ipairs(MAIN.catalog and MAIN.catalog.personas or {}) do speech[p.id] = p.speech end
    local got, banks, any = {}, {}, false
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.voice then
        got[w.team] = got[w.team] or w.voice
        banks[w.voice] = true
      end
    end
    for k = 0, 7 do
      local t = notes["team." .. k]
      if t then
        any = true
        U.log("info", string.format("voice: team %d persona %s speaks with %s (its own: %s)", k, t.persona, tostring(got[k]),
          tostring(speech[t.persona])))
      end
    end
    if not any then return end
    voiced = true
    local n = 0
    for _ in pairs(banks) do n = n + 1 end
    U.log("info", "voice: " .. n .. " speech banks in this match")
  end

  U.on("melange.note", function(e)
    if e.mod ~= "mentat" then return end
    if e.key == "say" then
      TALK.say(e.value)
    elseif e.key:find("^team%.") then
      wum.timers.after(2, U.guard("voices", TALK.voices))
    end
  end)
  local function reset() bubbles, last, voiced, notices = {}, 0, nil, 0 end
  U.on("melange.match.start", reset)
  U.on("melange.match.end", reset)
  if wum.draw and wum.draw.on then wum.draw.on("hud", U.guard("bubbles", TALK.draw)) end
end
