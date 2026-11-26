-- HOUSE (src/89_fn_house.lua): the in-match board. Each team is a "House" ticker: the symbol is the first 4 letters of
-- the team name, the price is the team's total health, the change is since the turn started, a sparkline shows the
-- health at the start of each turn, and "volume" is the damage dealt last turn (health the other teams lost between the
-- start of the previous turn and the start of this one, credited to the team that played the previous turn). It reads
-- only wum.game.teams() and wum.game.worms(), data already on this machine's screen, and it is a game board, not market
-- data. A House that loses more than 50 in one turn flashes and plays the alert blip.
do
  local C = SKIN.C
  local HOUSE = {}
  FN.house = HOUSE

  HOUSE.ALERT_DROP = 50
  HOUSE.MAX_TURNS = 40            -- sparkline points kept
  local FLASH_MS = 1500

  -- m = {turn = index of the turn the baseline is from, houses = {[slot] = house}, order = {slot...}, lastTurn}
  local m = {turn = nil, houses = {}, order = {}, startAt = {}, log = {}}
  HOUSE.model = m

  local function reset()
    m.turn, m.houses, m.order, m.log, m.lastTurn = nil, {}, {}, {}, nil
    m.matchSeen = nil
  end
  HOUSE.reset = reset

  local function symbolOf(name, slot, taken)
    local letters = tostring(name or ""):gsub("[^%a%d]", ""):upper()
    local sym = letters:sub(1, 4)
    if sym == "" then sym = "T" .. tostring(slot) end
    local base, n = sym, 1
    while taken[sym] do
      n = n + 1
      sym = base:sub(1, 3) .. n
    end
    taken[sym] = true
    return sym
  end

  -- Total health per team slot from the two snapshots: {[slot] = {name, health, worms, alive}}, order, or nil.
  function HOUSE.read()
    if not (wum.game and wum.game.teams and wum.game.worms) then return nil end
    local okT, teams = pcall(wum.game.teams)
    local okW, worms = pcall(wum.game.worms)
    if not (okT and okW) or type(teams) ~= "table" or type(worms) ~= "table" or #teams == 0 then return nil end
    local by, order = {}, {}
    for i, t in ipairs(teams) do
      local slot = U.num(t.slot) or i
      by[slot] = {slot = slot, name = t.name, health = 0, worms = 0, alive = 0, ai = t.ai, ["local"] = t["local"]}
      order[#order + 1] = slot
    end
    for _, w in ipairs(worms) do
      local h = by[w.team]
      if not h and by[(w.team or -1) + 1] then h = by[w.team + 1] end
      if h then
        h.worms = h.worms + 1
        if w.alive ~= false and (U.num(w.health) or 0) > 0 then
          h.health = h.health + w.health
          h.alive = h.alive + 1
        end
      end
    end
    return by, order
  end

  local function ensureHouse(slot, cur)
    local h = m.houses[slot]
    if not h then
      local taken = {}
      for _, o in pairs(m.houses) do taken[o.sym] = true end
      h = {slot = slot, sym = symbolOf(cur.name, slot, taken), name = cur.name, spark = {}, start = cur.health,
        volume = 0, last = cur.health, alerted = 0, flashAt = nil}
      m.houses[slot] = h
      m.order[#m.order + 1] = slot
    end
    h.name = cur.name or h.name
    return h
  end

  -- A turn started: close the previous turn (volume) and take the new baseline. Called from melange.turn.
  function HOUSE.turnStarted(index, team)
    local cur, order = HOUSE.read()
    if not cur then return end
    if m.turn and index and index < m.turn then reset() end          -- a new match
    local prevTeam = m.lastTurn and m.lastTurn.team
    if prevTeam ~= nil and not m.houses[prevTeam] and m.houses[prevTeam + 1] then prevTeam = prevTeam + 1 end
    for _, slot in ipairs(order) do
      local h = ensureHouse(slot, cur[slot])
      if m.turn then h.spark[#h.spark + 1] = cur[slot].health end
      if #h.spark == 0 then h.spark[1] = cur[slot].health end
      while #h.spark > HOUSE.MAX_TURNS do table.remove(h.spark, 1) end
    end
    if m.turn then
      for _, slot in ipairs(order) do m.houses[slot].volume = 0 end
      local dealer = m.houses[prevTeam]
      if dealer then
        local dmg = 0
        for _, slot in ipairs(order) do
          if slot ~= prevTeam then
            local was = m.houses[slot].start
            local loss = was - cur[slot].health
            if loss > 0 then dmg = dmg + loss end
          end
        end
        dealer.volume = dmg
      end
    end
    for _, slot in ipairs(order) do
      local h = m.houses[slot]
      h.start, h.last, h.alerted = cur[slot].health, cur[slot].health, 0
    end
    m.turn = index or ((m.turn or 0) + 1)
    m.lastTurn = {index = index, team = team}   -- team as the event gives it; resolved against the slots above
  end

  -- Reads the live health (at most 5 times a second while the board is drawn) and flashes a House that lost more than
  -- ALERT_DROP this turn. Returns the houses in team order, or nil when the game gives no snapshot.
  local lastSample = -1e9
  function HOUSE.sample(force)
    local now = U.now()
    if not force and now - lastSample < 200 then return m.houses end
    lastSample = now
    local cur, order = HOUSE.read()
    if not cur then return nil end
    if not m.turn then
      -- the board was opened mid-turn: this is the baseline
      local t = wum.game.turn and wum.game.turn()
      HOUSE.turnStarted(t and t.index or 1, t and t.team)
    end
    for _, slot in ipairs(order) do
      local h = ensureHouse(slot, cur[slot])
      h.last = cur[slot].health
      local lost = h.start - h.last
      if lost - h.alerted > HOUSE.ALERT_DROP then
        h.alerted = lost
        h.flashAt = now
        if CFG.get("flash") ~= false then
          if CFG.get("sounds") ~= false then SKIN.sound("alert", 0.4) end
        end
        U.dlog("house alert", h.sym, lost)
      end
    end
    return m.houses
  end

  local function sparkline(x0, y0, x1, y1, pts, cur, rgb)
    local n = #pts
    if n == 0 then return end
    local lo, hi = cur, cur
    for i = 1, n do
      lo, hi = math.min(lo, pts[i]), math.max(hi, pts[i])
    end
    local span = math.max(1, hi - lo)
    local slots = math.min(HOUSE.MAX_TURNS, math.max(n + 1, 12))
    local w = (x1 - x0) / slots
    for i = 1, n + 1 do
      local v = i <= n and pts[i] or cur
      local top = y1 - (y1 - y0) * ((v - lo) / span) * 0.9 - 2
      SKIN.rect(x0 + (i - 1) * w, top, x0 + i * w - 1, y1, rgb, i == n + 1 and 1 or 0.7)
    end
  end

  local function draw(panel, x0, y0, x1, y1)
    local s = SKIN.s
    local inMatch = wum.game and wum.game.inMatch and wum.game.inMatch()
    panel.status = {src = "game", note = "Game board, not market data"}
    if not inMatch then
      FN.message(x0, y0, x1, y1, "HOUSE shows a match", C.amber,
        "Start a game: each team becomes a House ticker. A game board, not market data.")
      FN.footer(x0, y1, x1)
      return
    end
    local houses = HOUSE.sample()
    if not houses or #m.order == 0 then
      FN.message(x0, y0, x1, y1, "Waiting for the match data", C.amber)
      FN.footer(x0, y1, x1)
      return
    end
    SKIN.text(x0 + 4 * s, y0, "GAME BOARD, NOT MARKET DATA", 13 * s, C.amber, {kind = "mono_s"})
    local cols = {sym = 4, price = 80, chg = 170, pct = 250, vol = 320}
    local hy = y0 + 22 * s
    SKIN.text(x0 + cols.sym * s, hy, "HOUSE", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(x0 + (cols.price + 70) * s, hy, "HEALTH", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(x0 + (cols.chg + 60) * s, hy, "CHG", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(x0 + (cols.pct + 60) * s, hy, "CHG%", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(x0 + (cols.vol + 70) * s, hy, "DMG LAST", 12 * s, C.cyan, {kind = "mono_s", align = "right"})
    SKIN.text(x0 + (cols.vol + 90) * s, hy, "PER TURN", 12 * s, C.cyan, {kind = "mono_s"})
    local rowH = 40 * s
    local y = hy + 20 * s
    local now = U.now()
    for _, slot in ipairs(m.order) do
      local h = m.houses[slot]
      if y + rowH > y1 - 22 * s then break end
      local chg = h.last - h.start
      local rgb = chg > 0 and C.up or chg < 0 and C.down or C.white
      if h.flashAt and now - h.flashAt < FLASH_MS and CFG.get("flash") ~= false then
        SKIN.rect(x0, y, x1, y + rowH - 2 * s, C.down, 0.55 * (1 - (now - h.flashAt) / FLASH_MS))
      end
      local id = "house." .. panel.i .. "." .. slot
      SKIN.rect(x0, y + rowH - 2 * s, x1, y + rowH - 1 * s, C.grid, 1)
      SKIN.text(x0 + cols.sym * s, y, h.sym, 22 * s, C.amber, {kind = "tag", vcenter = rowH})
      SKIN.text(x0 + (cols.price + 70) * s, y, U.fmtNum(h.last, 0), 22 * s, C.white,
        {kind = "display", vcenter = rowH, align = "right"})
      SKIN.text(x0 + (cols.chg + 60) * s, y, chg == 0 and "0" or string.format("%+d", chg), 16 * s, rgb,
        {vcenter = rowH, align = "right"})
      local pct = h.start > 0 and chg / h.start * 100 or 0
      SKIN.text(x0 + (cols.pct + 60) * s, y, string.format("%+.1f%%", pct), 16 * s, rgb,
        {vcenter = rowH, align = "right"})
      SKIN.text(x0 + (cols.vol + 70) * s, y, tostring(h.volume), 16 * s, C.white, {vcenter = rowH, align = "right"})
      local sx0 = x0 + (cols.vol + 90) * s
      if x1 - sx0 > 40 * s then
        sparkline(sx0, y + 6 * s, x1 - 10 * s, y + rowH - 6 * s, h.spark, h.last, rgb)
      end
      W.region(id, x0, y, x1, y + rowH)
      W.tooltip(id, x0, y, x1, y + rowH, (h.name or h.sym) .. ": " .. h.last .. " health, " .. h.start ..
        " at the start of the turn. Game data, not market data.")
      y = y + rowH
    end
    FN.footer(x0, y1, x1)
  end

  FN.register("HOUSE", {
    subscribe = function(panel) HOUSE.sample(true) end,
    unsubscribe = function() end,
    draw = draw,
    caption = function() return "HOUSE  Game board" end,
  })

  -- Read-only: the board as plain data (the harness compares it with wum.game.worms). Samples the game first.
  function CHOAM.house()
    HOUSE.sample(true)
    local out = {turn = m.turn, houses = {}}
    for _, slot in ipairs(m.order) do
      local h = m.houses[slot]
      out.houses[#out.houses + 1] = {slot = slot, sym = h.sym, name = h.name, price = h.last, start = h.start,
        volume = h.volume, spark = h.spark, flashed = h.flashAt ~= nil}
    end
    return out
  end

  wum.events.on("melange.turn", U.guard("house.turn", function(ev)
    if type(ev) == "table" and ev.index then HOUSE.turnStarted(ev.index, ev.team) end
  end))
  for _, name in ipairs{"melange.match.start", "melange.match.end", "melange.scene"} do
    wum.events.on(name, U.guard("house.reset", reset))
  end
end
