-- team: everything about one team of the line-up, one step in from its row: how good a computer player is, its character, side,
-- worms, name and whose PC runs it; a person's name, side and worms; a phone's. The same page asks the host for a computer
-- player (a guest). And "More": the few things about teams that are rarely needed.
do
  local C = SKIN.C
  local KIT = SHELL.kit
  local R, TEAMS = ST.ROSTER, ST.TEAMS
  local HOME = SHELL.homePage

  local LEVELS = {{"Easy", 1}, {"Easy +", 2}, {"Medium", 3}, {"Medium +", 4}, {"Hard", 5}, {"Expert", 6}}
  local SAYS = {"Misses often. Good for a first match.", "Misses a little less.", "Misses now and then.", "Hits more than it misses.",
    "Rarely misses and plans ahead.", "Hardly ever misses. Be warned."}
  -- What a character likes to do, in plain words (the mod that plays them gives names only; this follows its play styles).
  local LIKES = {sardaukar = "Attacks at any price", tactician = "Careful and precise", fremen = "Patient, sticks with its team",
    reaver = "Cruel, finishes the weak", ["bene-gesserit"] = "Very careful, stays out of danger", swordmaster = "Loves bats and punches",
    smuggler = "Loves crates and odd weapons", navigator = "Patient, keeps its distance"}

  local nameBox = W.newText("team.name", "")
  nameBox.maxChars = 24
  local nameFor = nil

  -- The team the page is about: {ai = entry, index} | {human} | {ask = true}; nil when it is gone.
  local function subject(who)
    if type(who) ~= "table" then return nil end
    if who.ask then return ST.readonly() and {ask = true} or nil end
    local doc = ST.view()
    if not doc then return nil end
    if who.ai then
      local t = type(doc.teams) == "table" and type(doc.teams.ai) == "table" and doc.teams.ai[who.ai]
      return t and not t.seat and {ai = t, index = who.ai} or nil
    end
    for _, h in ipairs((R.humans())) do if h.ref == who.human then return {human = h} end end
    return nil
  end

  local function labels(px, s)
    return function(y, name, sub)
      SKIN.text(px + 52 * s, y, name, 20 * s, C.cream, {maxWidth = 236 * s})
      if sub then KIT.para(px + 52 * s, y + 25 * s, sub, 15 * s, KIT.SOFT, 232 * s, 19 * s, 2) end
    end
  end

  local function levelRow(px, y, s, level, set, ro)
    local v = KIT.seg("team.lvl", px + 298 * s, y, px + 938 * s, y + 42 * s, LEVELS, level, {size = 17 * s, widths = {96, 98, 112, 122, 96, 116}, enabled = not ro})
    if v then set(v) end
    SKIN.text(px + 954 * s, y, SAYS[level] or "", 16 * s, C.gold, {vcenter = 42 * s, maxWidth = 284 * s})
  end

  -- The characters, three across; returns the y below them.
  local function characters(px, y, s, current, set, ro)
    local list = R.personas()
    for i, p in ipairs(list) do
      local cx, cy = px + (298 + ((i - 1) % 3) * 312) * s, y + ((i - 1) // 3) * 70 * s
      local id = "team.who." .. i
      local on = p.id == current
      if not ro then W.region(id, cx, cy, cx + 302 * s, cy + 62 * s) end
      local st = W.state(id, cx, cy, cx + 302 * s, cy + 62 * s, not ro)
      SKIN.nine((on or st == "hover") and "btn_hover" or "panel_dark", cx, cy, cx + 302 * s, cy + 62 * s)
      SKIN.text(cx + 18 * s, cy + 6 * s, p.label, 20 * s, on and C.title or C.cream, {kind = "display", maxWidth = 240 * s})
      SKIN.text(cx + 18 * s, cy + 32 * s, p.id == "random" and "Any of them, picked now" or (LIKES[p.id] or ""), 15 * s, on and C.cream or KIT.SOFT, {maxWidth = 266 * s})
      if on then SKIN.icon("check", cx + 264 * s, cy + 8 * s, 26 * s) end
      if not ro and W.clicked(id) and (not on or p.id == "random") then set(p.id) end
    end
    return y + math.ceil(#list / 3) * 70 * s
  end

  local function sideRow(px, y, s, who, ro)
    local list = HOME.sides(ST.view(), who)
    local w = math.min(232, 940 / math.max(1, #list))
    for i, o in ipairs(list) do
      local x0 = px + (298 + (i - 1) * w) * s
      local x1 = x0 + (w - 10) * s
      local id = "team.side." .. i
      if not ro then W.region(id, x0, y, x1, y + 50 * s) end
      local st = W.state(id, x0, y, x1, y + 50 * s, not ro)
      SKIN.nine((o.on or st == "hover") and "btn_hover" or "btn", x0, y, x1, y + 50 * s)
      KIT.side(o.side, x0 + 14 * s, y + 10 * s, 28 * s)
      SKIN.text(x0 + 54 * s, y, o.label, 17 * s, o.on and C.title or C.cream, {vcenter = 48 * s, maxWidth = x1 - x0 - 64 * s})
      if not ro and W.clicked(id) then HOME.setSide(who, o.value) end
    end
  end

  local function done(px, py, s, note)
    SKIN.text(px + 32 * s, py + 708 * s, note, 17 * s, KIT.SOFT, {vcenter = 60 * s, maxWidth = 980 * s})
    if W.button("team.done", px + 1052 * s, py + 712 * s, px + 1252 * s, py + 764 * s, "Done", {size = 22 * s, on = true}) then SHELL.back() end
  end

  local function statusNote(default)
    local st = ST.statusLine()
    return st and st.text or default
  end

  local function drawAi(sub, who, px, py, s, ro)
    local a, i = sub.ai, sub.index
    local label = labels(px, s)
    local online = LOBBY.inLobby()
    local phone = R.isPhone(a)
    local y = py + 100 * s
    if phone then
      label(y, "How it works")
      KIT.para(px + 298 * s, y, "This team is played on a phone: open Connect phone in Melange on the PC it belongs to and scan the code. The PC shows the match; the phone aims and shoots.",
        18 * s, C.cream, 900 * s, 25 * s, 4)
      y = y + 100 * s
    else
      label(y + 2 * s, "How good", "Aim and choices")
      levelRow(px, y, s, a.level, function(v) R.update(i, "level", v) end, ro)
      y = y + 72 * s
      label(y + 2 * s, "Character", "What it likes to do, not how well it aims")
      y = characters(px, y, s, a.persona, function(v) R.update(i, "persona", v) end, ro) + 12 * s
    end
    label(y + 2 * s, "Side", "Teams on a side win together")
    sideRow(px, y, s, who, ro)
    y = y + 72 * s
    label(y + 6 * s, "Worms")
    local dir = KIT.step("team.worms", px + 298 * s, y, px + 478 * s, y + 40 * s, tostring(a.worms), not ro and a.worms > 1, not ro and a.worms < 8)
    if dir ~= 0 then R.update(i, "worms", a.worms + dir) end
    local each = TEAMS.common(ST.view())
    SKIN.text(px + 498 * s, y, each and "The same as every other team. A change here counts for this team only." or "This counts for this team only.", 16 * s, KIT.SOFT, {vcenter = 40 * s})
    y = y + 56 * s
    if not phone then
      label(y + 6 * s, "Team name")
      SKIN.text(px + 302 * s, y, a.name, 22 * s, C.title, {kind = "display", vcenter = 40 * s, maxWidth = 260 * s})
      if not ro and W.button("team.rename", px + 580 * s, y, px + 750 * s, y + 40 * s, "Another name", {size = 16 * s}) then R.update(i, "name") end
      y = y + 56 * s
    end
    if online then
      label(y + 6 * s, "Runs on")
      local shown = a.owner and (a.owner == R.myKey() and "This PC" or (R.nameOf(a.owner) .. "'s PC")) or "This PC"
      local v = KIT.pick("team.owner", px + 298 * s, y, px + 558 * s, y + 40 * s, shown, function()
        local out = {}
        for _, h in ipairs((R.humans())) do
          out[#out + 1] = {label = h.me and "This PC" or (h.name .. "'s PC"), value = h.ref, on = h.ref == a.owner}
        end
        return out
      end, {size = 17 * s, enabled = not ro})
      if v then R.update(i, "owner", v) end
      SKIN.text(px + 578 * s, y, "The PC that does the thinking for this team.", 16 * s, KIT.SOFT, {vcenter = 40 * s})
    end
    if not ro and W.button("team.out", px + 1032 * s, py + 636 * s, px + 1232 * s, py + 680 * s, "Take out", {size = 18 * s, icon = "cross"}) then
      R.remove(i)
      SHELL.back()
      return
    end
    done(px, py, s, statusNote(ro and "The host decides who plays." or "Changes count at once. Undo takes them back."))
  end

  local function drawHuman(h, who, px, py, s, ro)
    local label = labels(px, s)
    local online = LOBBY.inLobby()
    local y = py + 110 * s
    label(y + 6 * s, "Name")
    if online then
      SKIN.text(px + 302 * s, y, h.name, 22 * s, C.title, {kind = "display", vcenter = 40 * s, maxWidth = 500 * s})
    else
      if nameFor ~= h.ref then
        nameFor = h.ref
        local n = R.names()[tostring(h.ref)] or ""
        nameBox.text, nameBox.caret, nameBox.anchor = n, #n, nil
      end
      local r = W.textbox(nameBox, px + 298 * s, y, px + 598 * s, y + 40 * s, {placeholder = R.defaultName(h.ref), size = 18 * s})
      if r == "changed" or r == "submit" then R.setName(h.ref, nameBox.text) end
      if r == "submit" then W.blur() end
      SKIN.text(px + 618 * s, y, "Only for this page. The team in the game keeps the game's name.", 16 * s, KIT.SOFT, {vcenter = 40 * s})
    end
    y = y + 74 * s
    if R.visible() then
      label(y + 2 * s, "Side", "Teams on a side win together")
      sideRow(px, y, s, who, ro)
      y = y + 84 * s
    end
    if not online then
      label(y + 6 * s, "Worms")
      local arr = TEAMS.worms(ST.view())
      local w = arr[h.ref] > 0 and arr[h.ref] or TEAMS.LOCAL
      local dir = KIT.step("team.worms", px + 298 * s, y, px + 478 * s, y + 40 * s, tostring(w), w > 1, w < 8)
      if dir ~= 0 then TEAMS.setTeam(h.ref, w + dir) end
      SKIN.text(px + 498 * s, y, "This counts for this team only.", 16 * s, KIT.SOFT, {vcenter = 40 * s})
      y = y + 74 * s
      if h.me and R.visible() then
        label(y + 6 * s, "Play from", "The phone aims and shoots")
        local own = R.ownSeat(ST.doc()) ~= nil
        local why = not own and R.ownRefusal() or nil
        local v = KIT.seg("team.own", px + 298 * s, y, px + 598 * s, y + 40 * s, {{"This PC", false}, {"My phone", true}}, own, {size = 17 * s, enabled = why == nil})
        if v ~= nil then R.setOwn(v) end
        SKIN.text(px + 618 * s, y, why or (own and "On this PC, open Connect phone in Melange and scan the code." or ""), 16 * s, KIT.SOFT, {vcenter = 40 * s, maxWidth = 600 * s})
      end
      if not h.me and W.button("team.out", px + 1032 * s, py + 636 * s, px + 1232 * s, py + 680 * s, "Take out", {size = 18 * s, icon = "cross"}) then
        R.removePerson(h.ref)
        SHELL.back()
        return
      end
    else
      label(y + 6 * s, "Worms")
      SKIN.text(px + 302 * s, y, "Use Worms each on the main page. The game decides who is first, second and so on when the match starts.", 17 * s, KIT.SOFT,
        {vcenter = 40 * s, maxWidth = 920 * s})
    end
    done(px, py, s, statusNote(ro and "The host decides who plays." or "Changes count at once. Undo takes them back."))
  end

  local function drawAsk(px, py, s)
    local w = R.want
    local label = labels(px, s)
    local y = py + 100 * s
    label(y + 2 * s, "How good", "Aim and choices")
    levelRow(px, y, s, w.level, function(v) w.level = v end)
    y = y + 72 * s
    label(y + 2 * s, "Character", "What it likes to do, not how well it aims")
    y = characters(px, y, s, w.persona, function(v) w.persona = v end) + 12 * s
    label(y + 6 * s, "Side")
    local v = KIT.seg("team.with", px + 298 * s, y, px + 698 * s, y + 40 * s, {{"On my side", true}, {"On its own side", false}}, w.withMe, {size = 17 * s})
    if v ~= nil then w.withMe = v end
    y = y + 62 * s
    label(y + 6 * s, "Worms")
    local dir = KIT.step("team.worms", px + 298 * s, y, px + 478 * s, y + 40 * s, tostring(w.worms), w.worms > 1, w.worms < 8)
    if dir ~= 0 then w.worms = w.worms + dir end
    local why = R.askRefusal()
    SKIN.text(px + 32 * s, py + 708 * s, statusNote(why or (HOME.hostName() .. " sees your question and says yes or no.")), 17 * s, KIT.SOFT, {vcenter = 60 * s, maxWidth = 900 * s})
    if W.button("team.ask", px + 1002 * s, py + 712 * s, px + 1252 * s, py + 764 * s, "Ask " .. HOME.hostName(), {size = 20 * s, on = true, enabled = why == nil}) then
      if R.ask(w) then SHELL.back() end
    end
  end

  SHELL.setPage("team", {first = "team.done",
    onOpen = function() nameFor = nil end,
    title = function(who)
      local sub = subject(who)
      if not sub then return "" end
      if sub.ask then return "ASK FOR A COMPUTER PLAYER" end
      return (sub.ai and sub.ai.name or (sub.human.me and "You" or sub.human.name)):upper()
    end,
    sub = function(who)
      local sub = subject(who)
      if not sub or sub.ask then return nil end
      if sub.human then return nil end
      return R.isPhone(sub.ai) and "On a phone" or "Computer player"
    end,
    draw = function(px, py, x1, y1, s, ctx)
      local _, who = SHELL.page()
      local sub = subject(who)
      if not sub then   -- taken out meanwhile: by Undo, the host, a player who left
        SHELL.back()
        return
      end
      SKIN.nine("panel_dark", px + 28 * s, py + 76 * s, px + 1252 * s, py + 692 * s)
      if sub.ask then drawAsk(px, py, s)
      elseif sub.ai then drawAi(sub, who, px, py, s, ctx.readonly)
      else drawHuman(sub.human, who, px, py, s, ctx.readonly) end
    end})

  ---------------------------------------------------------------- more

  SHELL.setPage("more", {title = "MORE ABOUT THE TEAMS", first = "more.done",
    draw = function(px, py, x1, y1, s, ctx)
      local doc, ro = ST.view(), ctx.readonly
      if not doc then
        SHELL.back()
        return
      end
      SKIN.nine("panel_dark", px + 28 * s, py + 76 * s, px + 1252 * s, py + 692 * s)
      local y = py + 92 * s
      local function line(name, sub, h)
        SKIN.text(px + 52 * s, y, name, 19 * s, C.cream, {maxWidth = 560 * s})
        SKIN.text(px + 52 * s, y + 25 * s, sub, 15 * s, KIT.SOFT, {maxWidth = 700 * s})
        local at = y + 4 * s
        y = y + (h or 58) * s
        return at
      end
      local function onOff(id, at, on, set, enabled)
        local v = KIT.seg(id, px + 1092 * s, at, px + 1232 * s, at + 38 * s, {{"Off", false}, {"On", true}}, on, {size = 17 * s, enabled = enabled and not ro})
        if v ~= nil then set(v) end
      end
      local function number(id, at, text, v, lo, hi, set)
        local dir = KIT.step(id, px + 1052 * s, at, px + 1232 * s, at + 38 * s, text, not ro and v > lo, not ro and v < hi)
        if dir ~= 0 then set(v + dir) end
      end
      onOff("more.safe", line("Safe places at the start", "No worm starts where it would fall into the water or stand on a mine."), TEAMS.safe(doc), TEAMS.setSafe, true)
      if R.visible() then
        onOff("more.takeover", line("A computer takes over if someone leaves", "It plays on for a player who left or who does nothing for two turns."), R.takeover(doc), R.setTakeover, R.ready())
        local total, per = R.limits()
        if total then number("more.total", line("Most teams in a match", "People and computer players together."), tostring(total), total, 2, R.maxTeams(), function(v) R.set("total", v) end) end
        if per then number("more.per", line("Computer players per person", "How many one player in your lobby may bring."), tostring(per), per, 0, 7, function(v) R.set("per", v) end) end
      end
      -- the worms by start order
      local at = line("Worms by start order", "For the team that starts first, second and so on. Worms each on the main page sets them all.", 46)
      local arr = TEAMS.worms(doc)
      local low = LOBBY.inLobby() and 0 or 1
      for i = 1, 4 do
        local v = arr[i]
        local shown = v == 0 and (LOBBY.inLobby() and "Lobby" or tostring(TEAMS.LOCAL)) or tostring(v)
        local x0 = px + (52 + (i - 1) * 224) * s
        SKIN.text(x0, y, ({"First", "Second", "Third", "Fourth"})[i], 17 * s, C.cream, {vcenter = 38 * s})
        local cur = v == 0 and low == 1 and TEAMS.LOCAL or v
        local dir = KIT.step("more.w" .. i, x0 + 66 * s, y, x0 + 206 * s, y + 38 * s, shown, not ro and cur > low, not ro and cur < 8)
        if dir ~= 0 then TEAMS.setTeam(i, cur + dir) end
      end
      if W.link("more.reset", px + 1232 * s, at + 2 * s, "Put back", 17 * s, {align = "right", enabled = not ro and TEAMS.hasWorms(doc)}) then TEAMS.reset() end
      y = y + 50 * s
      -- everything worth knowing about this line-up
      SKIN.rect(px + 44 * s, y, px + 1236 * s, y + s, C.light2, 0.8)
      y = y + 8 * s
      SKIN.text(px + 52 * s, y, "GOOD TO KNOW", 19 * s, C.title, {kind = "display"})
      y = y + 28 * s
      local bottom = py + 684 * s
      W.region("more.notes", px + 44 * s, y, px + 1236 * s, bottom, "arrow")
      for _, t in ipairs(TEAMS.notes(doc)) do
        for _, ln in ipairs(SKIN.wrap(t, 15 * s, "body", 1170 * s, 2)) do
          if y + 19 * s <= bottom then SKIN.text(px + 52 * s, y, ln, 15 * s, C.cream) end
          y = y + 19 * s
        end
      end
      SKIN.text(px + 32 * s, py + 708 * s, statusNote(""), 17 * s, KIT.SOFT, {vcenter = 60 * s, maxWidth = 980 * s})
      if W.button("more.done", px + 1052 * s, py + 712 * s, px + 1252 * s, py + 764 * s, "Done", {size = 22 * s, on = true}) then SHELL.back() end
    end})
end
