-- home: the page Landsraad opens on. Left: what we play (the match card, three settings, the map). Right: who plays, a row
-- per team. Below: one message at a time with the button that helps, and Start match. A guest sees the same page, read only.
do
  local C = SKIN.C
  local FX = SHELL.fx
  local KIT = SHELL.kit
  local R, TEAMS, PLAY = ST.ROSTER, ST.TEAMS, ST.PLAY
  local HOME = {}
  SHELL.homePage = HOME

  function HOME.hostName()
    for _, h in ipairs((R.humans())) do if h.host then return h.name end end
    return "The host"
  end

  ---------------------------------------------------------------- the match card

  -- The three settings that matter most: the mode's featured fields, then turn time and worm health.
  local quickFor, quick = nil, {}
  function HOME.quickRows()
    local mode = ST.viewMode()
    if quickFor == mode and mode then return quick end
    quickFor, quick = mode, {}
    local taken = {}
    local function add(name, label)
      local f = ST.field(name)
      if #quick >= 3 or taken[name] or not f or f.editable == false or f.earlyRead or name == "Objects" then return end
      taken[name] = true
      quick[#quick + 1] = {name = name, f = f, label = label or f.label or name}
    end
    for _, fe in ipairs(mode and type(mode.featured) == "table" and mode.featured or {}) do add(fe.field, fe.label) end
    for _, n in ipairs{"TurnTime", "WormHealth", "RoundTime", "SuddenDeath"} do add(n) end
    return quick
  end

  -- The next value of a field in a direction: a number steps, a choice goes to the option beside it.
  local function beside(f, v, dir)
    local o = type(f.options) == "table" and f.options or nil
    if f.type == "bool" then return dir > 0 end
    if o and #o > 0 then
      local at = 1
      for i, x in ipairs(o) do if x.value == v or (x.key ~= nil and x.key == v) then at = i end end
      local n = o[U.clamp(at + dir, 1, #o)]
      return f.type == "strenum" and (n.key or n.value) or n.value
    end
    return ST.stepValue(f, v, dir)
  end

  local function quickRow(q, x, y, s, ro, ctx)
    local st = ST.fieldState(q.name)
    local fresh = ctx.isNew("scheme." .. q.name)
    if st.modified or fresh then
      SKIN.rect(x + 6 * s, y, x + 394 * s, y + 44 * s, C.seek, fresh and 0.1 + 0.14 * FX.pulse() or 0.1)
      SKIN.rect(x + 6 * s, y, x + 11 * s, y + 44 * s, C.seek)
    end
    FX.wash(x + 6 * s, y, x + 394 * s, y + 44 * s, FX.flash("home.q." .. q.name, st.value))
    local rgb = st.problem and C.error or (st.modified and C.title or C.cream)
    SKIN.text(x + 20 * s, y, q.label, 18 * s, rgb, {vcenter = 44 * s, maxWidth = 176 * s})
    local shown = ST.formatField(q.f, st.value)
    if ro or st.locked then
      SKIN.text(x + 380 * s, y, shown, 20 * s, rgb, {kind = "display", align = "right", vcenter = 44 * s, maxWidth = 170 * s})
      return
    end
    local f, v = q.f, st.value
    local dir = KIT.step("home.q." .. q.name, x + 206 * s, y + 4 * s, x + 384 * s, y + 40 * s, shown, beside(f, v, -1) ~= v,
      beside(f, v, 1) ~= v, {rgb = rgb})
    if dir ~= 0 then ST.setField(q.name, beside(f, v, dir)) end
  end

  -- "2 changes: Worm health, Landmine"
  local lineBy = setmetatable({}, {__mode = "k"})
  function HOME.changeLine(view)
    local list, n = ST.ruleChanges(view)
    if n == 0 then return "Nothing changed from the original.", 0 end
    local t = lineBy[list]
    if not t then
      local names, seen = {}, {}
      for _, c in ipairs(list) do
        local w = c.kind == "weapon" and ST.weapon(c.key)
        local l = w and w.name or ST.labelText(c)
        if not seen[l] then seen[l], names[#names + 1] = true, l end
      end
      t = KIT.n(n, "change") .. ": " .. table.concat(names, ", ", 1, math.min(3, #names)) .. (#names > 3 and (" +" .. (#names - 3)) or "")
      lineBy[list] = t
    end
    return t, n
  end

  local function matchCard(px, py, s, ctx)
    local ro = ctx.readonly
    local view = ST.view()
    local x, y = px + 28 * s, py + 84 * s
    SKIN.nine("panel_dark", x, y, x + 400 * s, y + 608 * s)
    local k, v = ST.kindOf(view)
    local mode = ST.mode(view.mode)
    local title = k and k.title or (mode and mode.title) or tostring(view.mode)
    SHELL.art(mode, title, x + 7 * s, y + 7 * s, x + 393 * s, y + 118 * s)
    -- the name and the version share one line: the name gives way a little when they are long
    local up, version = title:upper(), v and not (v.label == "Original" and #k.versions == 1) and v.label or nil
    local size = 34 * s
    local vw = version and SKIN.measure(version, 22 * s, "display") + 12 * s or 0
    local w = SKIN.measure(up, size, "display")
    local room = math.max(200 * s, 362 * s - vw)
    if w > room then
      size = math.max(20 * s, size * room / w * 0.96)
      w = math.min(SKIN.measure(up, size, "display"), room)
    end
    SKIN.text(x + 20 * s, y + 122 * s, up, size, C.title, {kind = "display", vcenter = 42 * s, maxWidth = room + s})
    if version then
      SKIN.text(x + 32 * s + w, y + 124 * s, version, 22 * s, C.gold, {kind = "display", vcenter = 40 * s, maxWidth = 352 * s - w})
    end
    local blurb = k and k.vanilla and k.blurb or (mode and mode.blurb) or ""
    KIT.para(x + 20 * s, y + 164 * s, blurb, 16 * s, C.cream, 362 * s, 20 * s, 2)
    if ro then
      SKIN.text(x + 20 * s, y + 222 * s, "What is new since you last looked is gold.", 16 * s, C.offText, {maxWidth = 362 * s})
    elseif W.button("home.match", x + 16 * s, y + 212 * s, x + 384 * s, y + 256 * s, "Change match", {size = 19 * s}) then
      SHELL.go("match")
      return
    end
    local q = y + 268 * s
    for _, r in ipairs(HOME.quickRows()) do
      quickRow(r, x, q, s, ro, ctx)
      q = q + 46 * s
    end
    if not ro and (LOBBY.inLobby() or PLAY.canStartHere()) then
      SKIN.text(x + 20 * s, q, "Map", 18 * s, C.cream, {vcenter = 44 * s})
      if LOBBY.inLobby() then
        SKIN.text(x + 380 * s, q, "Set in the lobby", 17 * s, KIT.SOFT, {align = "right", vcenter = 44 * s})
      else
        local m = PLAY.map()
        if W.button("home.map", x + 150 * s, q + 4 * s, x + 384 * s, q + 40 * s, m and m.title or "Surprise me", {size = 17 * s}) then
          SHELL.go("map")
          return
        end
      end
    end
    q = q + 50 * s
    local line, n = HOME.changeLine(view)
    if W.button("home.rules", x + 16 * s, q + 4 * s, x + 384 * s, q + 50 * s, "Rules and weapons", {size = 19 * s}) then
      SHELL.go("rules")
      return
    end
    local fresh = ro and LOBBY.newCount() or 0
    if n > 0 or fresh > 0 then
      FX.count(x + 388 * s, q - 6 * s, fresh > 0 and fresh or n, fresh > 0 and C.title or C.seek)
    end
    if fresh > 0 then line = fresh .. " new: " .. (LOBBY.newLine(2) or "") end
    SKIN.text(x + 20 * s, q + 62 * s, line, 16 * s, (n > 0 or fresh > 0) and C.seek or C.offText, {maxWidth = 362 * s})
    if W.link("home.save", x + 20 * s, q + 92 * s, ro and "Save a copy for yourself" or "Save this match", 17 * s) then SHELL.askSave() end
    if not ro and n > 0 and W.link("home.putback", x + 380 * s, q + 92 * s, "Put back", 17 * s, {align = "right"}) then ST.resetToMode() end
  end

  ---------------------------------------------------------------- sides

  -- The choices of a team's side: {{side = 1..4, label, value (for R.sideTarget; "stay" = where it is), on}...}.
  function HOME.sides(doc, who)
    local rows, groups = R.lineup(doc)
    local mine, shared = nil, false
    for _, r in ipairs(rows) do
      if (who.ai and r.index == who.ai) or (who.human ~= nil and r.human and r.human.ref == who.human) then mine = r end
    end
    local out = {}
    for i = 1, #groups do
      local first, names = nil, {}
      for _, r in ipairs(rows) do
        if r.side == i and r ~= mine then
          first = first or r
          names[#names + 1] = r.human and (r.human.me and "you" or r.human.name) or (r.ai and r.ai.name)
        end
      end
      local on = mine ~= nil and mine.side == i
      if on and first then shared = true end
      out[#out + 1] = {side = i, on = on, label = first and ("with " .. table.concat(names, ", ")) or "on its own",
        value = on and "stay" or (first and (first.human and ("h:" .. tostring(first.human.ref)) or ("a:" .. first.index)) or "own")}
    end
    if shared and #groups < 4 then out[#out + 1] = {side = #groups + 1, label = "a new side", value = "own"} end
    return out
  end

  function HOME.setSide(who, value)
    if value == nil or value == "stay" then return false end
    return R.setSide(who, R.sideTarget(value))
  end

  ---------------------------------------------------------------- the rows

  local ACK = {
    ok = {"Rules agreed", "check"},
    none = {"Has not agreed yet", "warning", "warn"},
    off = {"Melange's rules are switched off", "warning", "warn"},
    vanilla = {"Has no Melange", "warning", "error"},
    old = {"Needs a newer Melange", "warning", "error"},
  }

  local function ackOf(h)
    if not LOBBY.hasRules() then return nil end
    if h.host then return ACK.ok end
    for _, m in ipairs(type(LOBBY.state().members) == "table" and LOBBY.state().members or {}) do
      if tostring(m.id) == h.id then
        if ACK[m.ack] then return ACK[m.ack] end
        if type(m.ack) == "string" and m.ack:find("^err") then return {"Can't play these rules", "warning", "error"} end
      end
    end
    return ACK.none
  end

  local function lately(t) return t ~= nil and U.now() - t.at < 8000 end

  -- What the rows show: {kind = "person" | "computer" | "phone" | "request" | "ask", ...}. One place, so the teams on the page
  -- are the teams that are sent to Start.
  function HOME.rows(doc)
    local ro = ST.readonly()
    local online = LOBBY.inLobby()
    local arr = TEAMS.worms(doc)
    local own = R.ownSeat(doc)
    local out = {}
    for _, r in ipairs((R.lineup(doc))) do
      local e = {side = r.side, joined = r.joined}
      if r.human then
        local h = r.human
        e.kind, e.name, e.who, e.me = "person", h.name, {human = h.ref}, h.me
        if online then
          -- (no worms here: the game decides who is first, second and so on when the match starts)
          if h.me then e.name = "You" end
          e.sub, e.state = h.host and "Host" or "In the lobby", ackOf(h)
        else
          if h.me and own then
            e.kind, e.sub, e.state = "phone", "Your team, from your phone", {"Scan the code on this PC"}
          elseif h.me then
            e.sub, e.state = "Your team", {"On this PC"}
          else
            e.sub, e.state = "Person " .. h.ref .. " on this PC", {"On this PC, pass it round"}
          end
          e.worms = arr[h.ref] and arr[h.ref] > 0 and arr[h.ref] or TEAMS.LOCAL
          e.lit = lately(R.added) and R.added.person == h.ref
        end
      else
        local a = r.ai
        e.name, e.who, e.worms, e.index = a.name, {ai = r.index}, a.worms, r.index
        local on = online and a.owner and (R.nameOf(a.owner) .. "'s PC") or nil
        if R.isPhone(a) then
          e.kind, e.sub = "phone", "On a phone" .. (on and (", " .. on) or "")
          e.state = {"Scan the code on " .. (on or "this PC")}
        else
          e.kind, e.level = "computer", a.level
          e.sub = "Computer, " .. R.personaText(a.persona) .. (on and a.owner ~= R.myKey() and (", on " .. on) or "")
        end
        e.lit = lately(R.added) and not R.added.person and R.added.name == a.name
      end
      out[#out + 1] = e
    end
    for _, q in ipairs(ro and {} or R.pending()) do
      out[#out + 1] = {kind = "request", name = q.member.name .. " asks for a computer player", sub = R.askText(q), q = q}
    end
    for _, a in ipairs(ro and R.asks() or {}) do
      out[#out + 1] = {kind = "ask", name = "Your computer player", sub = R.askText(a), a = a}
    end
    return HOME.keys(out, doc)
  end

  local LEVELS = {{"Easy", 1}, {"Medium", 3}, {"Hard", 5}, {"Expert", 6}}
  local BETWEEN = {[2] = {{"Easy +", 2}, LEVELS[2], LEVELS[3], LEVELS[4]}, [4] = {LEVELS[1], {"Medium +", 4}, LEVELS[3], LEVELS[4]}}
  local LEVEL_W = {widths = {72, 90, 72, 82}}

  -- The four levels of a row; one between two of them shows on the lower button.
  function HOME.levels(level) return BETWEEN[level] or LEVELS end

  -- The name of a row's controls: the team's own, so that a list that is open, or a press on its way, stays with its team when
  -- the rows move (somebody joined, another team was taken out).
  function HOME.keys(rows, doc)
    local used = {}
    for _, e in ipairs(rows) do
      local a = e.index and doc.teams.ai[e.index]
      local k = e.q and ("q" .. tostring(e.q.member.id) .. "." .. tostring(e.q.id)) or (e.a and ("w" .. tostring(e.a.id)))
        or (a and ("a" .. tostring(a.seed or "") .. tostring(a.name))) or ("h" .. tostring(e.who and e.who.human))
      used[k] = (used[k] or 0) + 1
      e.key = "home.r:" .. k .. (used[k] > 1 and ("+" .. used[k]) or "")
    end
    return rows
  end

  local function row(i, e, x, y, h, s, ctx)
    local ro = ctx.readonly
    local x0, x1 = x + 8 * s, x + 800 * s
    local id = e.key
    local rh = h - 4 * s
    local y1 = y + rh
    local can = e.who ~= nil
    if can then W.region(id, x0, y, x1, y1) end
    local hover = can and W.state(id, x0, y, x1, y1, true) == "hover"
    local dark = i % 2 == 0
    SKIN.rect(x0, y, x1, y1, (hover or not dark) and C.light or C.black, hover and 0.3 or (dark and 0.12 or 0.16))
    if e.lit then SKIN.rect(x0, y, x1, y1, C.seek, 0.2) end
    local sq = math.min(34 * s, rh - 8 * s)
    local pic = math.min(40 * s, rh - 4 * s)
    local sy = y + (rh - sq) / 2
    if e.side then
      local sx = x + 16 * s
      if e.joined then
        SKIN.rect(sx + sq / 2 - 7 * s, y - (h - sq) / 2, sx + sq / 2 + 7 * s, sy, C.black)
        SKIN.rect(sx + sq / 2 - 4 * s, y - (h - sq) / 2, sx + sq / 2 + 4 * s, sy, KIT.SIDE[e.side] or C.off)
      end
      local sid = id .. ".side"
      if not ro then
        local v = KIT.taken(sid)
        if v then HOME.setSide(e.who, v) end
        W.region(sid, sx - 2 * s, sy - 2 * s, sx + sq + 2 * s, sy + sq + 2 * s)
        if W.clicked(sid) then
          local list = {}
          for _, o in ipairs(HOME.sides(ST.view(), e.who)) do
            list[#list + 1] = {label = "Side " .. KIT.letter(o.side) .. ", " .. o.label, value = o.value, on = o.on}
          end
          KIT.list(sid, sx, sy, sx + sq, sy + sq, list, "Teams on a side win together")
        end
      end
      KIT.side(e.side, sx, sy, sq)
    end
    local asked = e.kind == "request" or e.kind == "ask"
    KIT.who(asked and "computer" or e.kind, e.name, x + 64 * s, y + (rh - pic) / 2, pic)
    local room = asked and 410 * s or 214 * s
    if h >= 50 * s then
      local ty = y + (rh - 48 * s) / 2
      SKIN.text(x + 116 * s, ty, e.name, 21 * s, e.me and C.title or C.cream, {kind = "display", maxWidth = room})
      SKIN.text(x + 116 * s, ty + 27 * s, e.sub or "", 15 * s, KIT.SOFT, {maxWidth = room})
    else
      SKIN.text(x + 116 * s, y, e.name, 19 * s, e.me and C.title or C.cream, {kind = "display", vcenter = rh, maxWidth = room})
    end
    local bh = math.min(36 * s, rh - 2 * s)
    local by0, by1 = y + (rh - bh) / 2, y + (rh + bh) / 2
    if e.kind == "request" then
      if W.button(id .. ".yes", x + 640 * s, by0, x + 716 * s, by1, "Yes", {size = 16 * s, on = true}) then R.approve(e.q) end
      if W.button(id .. ".no", x + 720 * s, by0, x + 796 * s, by1, "No", {size = 16 * s}) then R.deny(e.q) end
      return
    elseif e.kind == "ask" then
      SKIN.text(x + 536 * s, y, "Waiting for " .. HOME.hostName(), 16 * s, C.gold, {vcenter = rh, maxWidth = 170 * s})
      if W.link(id .. ".back", x + 792 * s, y + (rh - 20 * s) / 2, "Take back", 15 * s, {align = "right"}) then R.withdraw(e.a.id) end
      return
    end
    if e.level then
      if ro then
        SKIN.text(x + 336 * s, y, R.levelText(e.level), 19 * s, C.cream, {kind = "display", vcenter = rh})
      else
        LEVEL_W.size = 16 * s
        local v = KIT.seg(id .. ".lvl", x + 336 * s, by0, x + 652 * s, by1, HOME.levels(e.level), e.level, LEVEL_W)
        if v then R.update(e.index, "level", v) end
      end
    elseif e.state then
      local sx = x + 336 * s
      if e.state[2] then
        SKIN.icon(e.state[2], sx, y + (rh - 26 * s) / 2, 26 * s)
        sx = sx + 34 * s
      end
      SKIN.text(sx, y, e.state[1], 17 * s, e.state[3] and C[e.state[3]] or C.cream, {vcenter = rh, maxWidth = 290 * s})
    end
    if e.worms then
      SKIN.text(x + 712 * s, y, KIT.n(e.worms, "worm"), 16 * s, C.cream, {vcenter = rh, align = "center", maxWidth = 96 * s})
    end
    if can then SKIN.text(x + 782 * s, y - 2 * s, ">", 24 * s, hover and C.title or C.gold, {kind = "display", vcenter = rh, align = "center"}) end
    if can and W.clicked(id) then SHELL.go("team", e.who) end
  end

  ---------------------------------------------------------------- the one message

  -- The most important thing to know now: {icon, text, rgb, label, fn}, or nil.
  function HOME.message(doc)
    if ST.readonly() then
      local b = AI.ui and AI.ui.peerBanner()
      return b and {icon = "people", text = b} or nil
    end
    local ai = R.ai(doc)
    if #ai > 0 and not R.ready() then
      return {text = "Computer players need the Mentat mod, switched on in Melange.", rgb = C.warn, label = "Take them out", fn = R.clear}
    end
    local teams, groups = R.teams(doc)
    if #teams > R.maxTeams() then
      return {text = string.format("%d teams are too many: a match here holds %d. Take one out.", #teams, R.maxTeams()), rgb = C.warn}
    end
    if AI.pending() then
      return {icon = "check", text = "Claude has a match ready for you to look at.", label = "Look at it", fn = function() SHELL.go("ai") end}
    end
    local phone = R.hasPhone(doc)
    if phone then
      local clock, name, set = R.teamClock(doc)
      local most = math.min(600000, set and U.num(set.max) or 600000)
      if clock and clock < most then
        return {text = string.format("%s gives each team %s for the whole match, and that runs on while somebody plans on a phone.", name, ST.seconds(clock)),
          label = "Give " .. ST.seconds(most) .. " each", fn = R.longClock}
      end
      local st = ST.fieldState("TurnTime")
      if U.num(st.value) and st.value < R.PHONE_TURN and not st.locked then
        return {text = "Turn time is " .. ST.seconds(st.value) .. ". That is short for somebody on a phone.",
          label = "Use " .. ST.seconds(R.PHONE_TURN), fn = R.usePhoneTurn}
      end
    end
    local plan = #groups > 1 and TEAMS.plan(doc)
    if plan and plan.clamped then
      return {text = string.format("The game holds %d worms, so the teams start with %s.", plan.cap or 16, table.concat(plan.counts, ", ")), rgb = C.warn}
    end
    local n = not LOBBY.inLobby() and not PLAY.canStartHere() and R.mismatch()
    if n then
      return {text = R.mismatchText(), label = "Make it " .. n .. " here", fn = function() R.set("humans", n) end}
    end
    local added = R.added
    if lately(added) then
      local entry, index = nil, nil
      for i, a in ipairs(type(doc.teams) == "table" and type(doc.teams.ai) == "table" and doc.teams.ai or {}) do
        if a.name == added.name then entry, index = a, i end
      end
      if added.person and added.person <= R.offlineHumans() then
        return {icon = "check", text = "Added one more person on this PC. Press their row to give them a name.", label = "Take out",
          fn = function() R.removePerson(added.person) end}
      elseif entry and not added.person then
        local what = R.isPhone(entry) and "On this PC, open Connect phone in Melange and scan the code."
          or (R.levelText(entry.level) .. ", " .. R.personaText(entry.persona) .. (added.full and ". All four sides are taken, so it joined one." or "."))
        return {icon = "check", text = "Added " .. added.name .. ". " .. what, label = "Take it out", fn = function() R.remove(index) end}
      end
    end
    if phone then return {icon = "people", text = "To play on a phone: open Connect phone in Melange on this PC and scan the code."} end
    if #teams > 4 then return {text = "Statue Defend and Fort maps hold 4 teams. Any other map takes these " .. #teams .. "."} end
    return nil
  end

  ---------------------------------------------------------------- who's playing

  local function people(x0, y0, x1, y1, s)
    local v = KIT.pick("home.person", x0, y0, x1, y1, "Person", function()
      if LOBBY.inLobby() then
        local out = {{label = "People join through the lobby", value = "", enabled = false}}
        for _, h in ipairs((R.humans())) do
          out[#out + 1] = {label = "Someone on a phone, " .. (h.me and "this" or (h.name .. "'s")) .. " PC", value = h.ref, enabled = R.phoneReady()}
        end
        return out
      end
      return {{label = "Someone on this PC (pass it round)", value = "here", enabled = R.offlineHumans() < R.MAX_HUMANS},
        {label = "Someone on a phone", value = "phone", enabled = R.phoneReady()},
        {label = "Me, from my phone", value = "me", enabled = R.ownRefusal() == nil, on = R.ownSeat(ST.doc()) ~= nil},
        {label = "For more people on phones, start a phone party from your phone.", value = "", enabled = false}}
    end, {size = 19 * s, icon = "add", title = "Add a person"})
    if v == "here" then R.addPerson()
    elseif v == "me" then R.setOwn(R.ownSeat(ST.doc()) == nil)
    elseif v == "phone" then R.add{persona = R.PHONE}
    elseif v then R.add{persona = R.PHONE, owner = v} end
  end

  local function lineup(px, py, s, ctx)
    local ro = ctx.readonly
    local doc = ST.view()
    local x, y = px + 444 * s, py + 84 * s
    SKIN.nine("panel_dark", x, y, x + 808 * s, y + 608 * s)
    SKIN.text(x + 20 * s, y + 6 * s, "WHO'S PLAYING", 25 * s, C.title, {kind = "display", vcenter = 34 * s})
    local rows = HOME.rows(doc)
    local plan = not LOBBY.inLobby() and TEAMS.plan(doc)
    SKIN.text(x + 788 * s, y + 6 * s, KIT.n(#(R.teams(doc)), "team") .. (plan and plan.total and (", " .. KIT.n(plan.total, "worm")) or ""),
      17 * s, C.gold, {align = "right", vcenter = 34 * s})
    SKIN.rect(x + 14 * s, y + 41 * s, x + 794 * s, y + 42 * s, C.light2, 0.8)
    local msg = HOME.message(doc)
    local top, bottom = y + 46 * s, y + (msg and 482 or 540) * s
    local h = U.clamp((bottom - top) / math.max(1, #rows), 36 * s, 62 * s)
    for i, e in ipairs(rows) do
      row(i, e, x, top + (i - 1) * h, h, s, ctx)
      if SHELL.page() ~= "home" then return end
    end
    if msg then KIT.message("home.msg", x + 14 * s, y + 486 * s, x + 794 * s, y + 538 * s, msg) end
    if SHELL.page() ~= "home" then return end
    local b0, b1 = y + 548 * s, y + 594 * s
    if ro then
      local why = not R.visible() and "Computer players need Melange 0.21" or R.askRefusal()
      if W.button("home.more", x + 704 * s, b0, x + 792 * s, b1, "More", {size = 17 * s}) then
        SHELL.go("more")
        return
      end
      local fresh = LOBBY.newIn("teams")
      if fresh > 0 then FX.count(x + 788 * s, b0 - 4 * s, fresh, C.title) end
      if W.button("home.ask", x + 16 * s, b0, x + 330 * s, b1, "Ask for a computer player", {size = 18 * s, icon = "add", enabled = why == nil}) then
        SHELL.go("team", {ask = true})
        return
      end
      SKIN.text(x + 346 * s, b0, why or (HOME.hostName() .. " says yes or no."), 16 * s, KIT.SOFT, {vcenter = 46 * s, maxWidth = 340 * s})
      return
    end
    if R.visible() and W.button("home.add", x + 16 * s, b0, x + 252 * s, b1, "Computer player", {size = 17.5 * s, icon = "add"}) then
      local w = TEAMS.common(doc)
      R.add{worms = w and w > 0 and w or nil}
    end
    if R.visible() or not LOBBY.inLobby() then people(x + 262 * s, b0, x + 400 * s, b1, s) end
    SKIN.text(x + 424 * s, b0, "Worms each", 18 * s, C.cream, {vcenter = 46 * s})
    local w = TEAMS.common(doc)
    local dir = KIT.step("home.worms", x + 530 * s, b0 + 5 * s, x + 692 * s, b1 - 5 * s, w == nil and "mixed" or (w == 0 and "Lobby" or tostring(w)),
      w ~= 1, w ~= 8)
    if dir ~= 0 then TEAMS.setEach((w == nil or w == 0) and 4 or w + dir) end
    if W.button("home.more", x + 704 * s, b0, x + 792 * s, b1, "More", {size = 17 * s}) then SHELL.go("more") end
  end

  ---------------------------------------------------------------- header and foot

  -- "You, Sam and 1 computer. All against all."
  function HOME.summary(doc)
    local who, cpu, phone, me = {}, 0, 0, false
    for _, r in ipairs((R.lineup(doc))) do
      if r.human and r.human.me then me = true
      elseif r.human then who[#who + 1] = r.human.name
      elseif R.isPhone(r.ai) then phone = phone + 1
      else cpu = cpu + 1 end
    end
    if me then table.insert(who, 1, "You") end
    if phone > 0 then who[#who + 1] = phone .. " on a phone" end
    if cpu > 0 then who[#who + 1] = KIT.n(cpu, "computer") end
    local text = #who > 1 and (table.concat(who, ", ", 1, #who - 1) .. " and " .. who[#who]) or (who[1] or "Nobody")
    local teams, groups = R.teams(doc)
    if #teams < 2 then return text .. "." end
    return text .. (#groups == #teams and ". All against all." or (". " .. #groups .. " sides."))
  end

  local function header(px, py, s, ctx)
    if ctx.readonly then return end
    if W.button("home.claude", px + 874 * s, py + 14 * s, px + 1054 * s, py + 58 * s, "Ask Claude", {size = 18 * s}) then
      SHELL.go("ai")
      return
    end
    if LOBBY.inLobby() or not PLAY.canStartHere() then return end
    local busy = PLAY.starting()
    local x = px + 862 * s
    if R.visible() then
      if W.button("home.versus", x - 250 * s, py + 14 * s, x, py + 58 * s, "Me against a computer",
        {size = 18 * s, enabled = not busy}) then PLAY.versus() end
      x = x - 258 * s
    end
    local l = PLAY.last()
    if l then
      if W.button("home.again", x - 150 * s, py + 14 * s, x, py + 58 * s, "Same again", {size = 18 * s, enabled = not busy}) then PLAY.again() end
      if W.inside(x - 150 * s, py + 14 * s, x, py + 58 * s) then
        SHELL.setTip(ST.matchName(l.doc) .. ": " .. (PLAY.who(l.doc, l) or "") .. ".", x - 150 * s, py + 64 * s)
      end
    end
  end

  local function foot(px, py, s, ctx)
    local y = py + 708 * s
    local ro, doc, online = ctx.readonly, ST.view(), LOBBY.inLobby()
    local lob = LOBBY.state()
    local text, rgb, icon = nil, C.cream, nil
    local st = ST.statusLine()
    if st then
      text = st.text
      if st.kind == "error" then rgb, icon = C.error, "warning" end
    elseif lob.holding and lob.why then
      text, rgb, icon = "The game can't start: " .. tostring(lob.why), C.warn, "warning"
    end
    if ro then
      if not text then
        local mine = false
        for _, m in ipairs(type(lob.members) == "table" and lob.members or {}) do if m.self and m.ack == "ok" then mine = true end end
        if mine then text, icon = "You agree to these rules. Press Ready in the lobby when you want to play.", "check"
        else text = HOME.hostName() .. " is the host and sets the rules." end
      end
      if icon then SKIN.icon(icon, px + 32 * s, y + 14 * s, 34 * s) end
      local two = SKIN.measure(text, 18 * s, "body") > 940 * s
      KIT.para(px + (icon and 76 or 32) * s, y + (two and 8 or 19) * s, text, 18 * s, rgb, 950 * s, 24 * s, 2)
      if W.button("home.close", px + 1052 * s, y + 6 * s, px + 1252 * s, y + 54 * s, "Close", {size = 20 * s}) then SHELL.setOpen(false) end
      return
    end
    if W.link("home.normal", px + 32 * s, y + 10 * s, "Play the normal game instead", 18 * s) then
      PLAY.useNormal()
      return
    end
    SKIN.text(px + 32 * s, y + 38 * s, "Leaves this match here for later.", 15 * s, KIT.SOFT)
    local blocked = not online and not PLAY.starting() and PLAY.blocked()
    if not text and blocked then text, rgb, icon = blocked, C.warn, "warning" end
    text = text or HOME.summary(doc)
    if icon then SKIN.icon(icon, px + 318 * s, y + 14 * s, 32 * s) end
    local room = ((online and 720 or 615) - (icon and 42 or 0)) * s
    local two = SKIN.measure(text, 18 * s, "body") > room
    KIT.para(px + (icon and 360 or 318) * s, y + (two and 8 or 19) * s, text, 18 * s, rgb, room, 24 * s, 2)
    local bx0, bx1 = px + 946 * s, px + 1252 * s
    if online then
      if W.button("home.close", px + 1052 * s, y + 6 * s, bx1, y + 54 * s, "Back to lobby", {size = 18 * s, on = true}) then SHELL.setOpen(false) end
    elseif PLAY.starting() then
      KIT.big("home.start", bx0, y - 2 * s, bx1, y + 62 * s, "Starting...", {enabled = false})
    elseif KIT.big("home.start", bx0, y - 2 * s, bx1, y + 62 * s, PLAY.canStartHere() and "Start match" or "How to start",
      {icon = "play", enabled = not blocked}) then
      PLAY.start()
    end
  end

  ---------------------------------------------------------------- the normal game

  local function normal(px, py, s, ro)
    SKIN.nine("panel_dark", px + 28 * s, py + 84 * s, px + 1252 * s, py + 692 * s)
    SKIN.icon("play", px + 604 * s, py + 120 * s, 72 * s)
    SKIN.text(px + 640 * s, py + 206 * s, "THE NORMAL GAME", 40 * s, C.title, {kind = "display", align = "center"})
    local line = ro and (HOME.hostName() .. " plays without Landsraad's rules: the lobby's own settings count.")
      or (LOBBY.inherited() and "You became the host. Your own match is not played here until you say so.")
      or (LOBBY.inLobby() and "Landsraad changes nothing: the lobby's own settings count."
        or "Landsraad changes nothing. Set up and start a match in the game's own menus.")
    SKIN.text(px + 640 * s, py + 262 * s, line, 19 * s, C.cream, {align = "center", maxWidth = 1100 * s})
    if ro then return end
    local doc = ST.doc()
    SKIN.text(px + 640 * s, py + 350 * s, "Your own match is still here:", 18 * s, KIT.SOFT, {align = "center"})
    local x0, x1, y0, y1 = px + 300 * s, px + 980 * s, py + 384 * s, py + 508 * s
    SKIN.nine("panel_dark", x0, y0, x1, y1)
    local name = ST.matchName(doc)
    SHELL.art(ST.mode(doc.mode), name, x0 + 12 * s, y0 + 12 * s, x0 + 220 * s, y1 - 12 * s)
    SKIN.text(x0 + 240 * s, y0 + 12 * s, name, 26 * s, C.title, {kind = "display", maxWidth = 420 * s})
    SKIN.text(x0 + 240 * s, y0 + 46 * s, HOME.summary(doc), 16 * s, KIT.SOFT, {maxWidth = 420 * s})
    if W.button("home.play", x0 + 240 * s, y0 + 72 * s, x0 + 448 * s, y1 - 10 * s, LOBBY.inherited() and "Play my match" or "Play this instead", {size = 18 * s, on = true}) then
      PLAY.useMatch()
      return
    end
    if W.button("home.match", x0 + 458 * s, y0 + 72 * s, x1 - 14 * s, y1 - 10 * s, "Choose a match", {size = 18 * s}) then
      SHELL.go("match")
      return
    end
    local st = ST.statusLine()
    SKIN.text(px + 32 * s, py + 708 * s, st and st.text or "The label in the corner of the menu always says which one is next.", 17 * s,
      st and st.kind == "error" and C.error or KIT.SOFT, {vcenter = 60 * s, maxWidth = 1200 * s})
  end

  SHELL.setPage("home", {back = false,
    title = function() return ST.readonly() and HOME.hostName():upper() .. "'S MATCH" or "LANDSRAAD" end,
    sub = function() return ST.readonly() and "The host sets the rules" or (LOBBY.inLobby() and "Your lobby" or "Next match") end,
    header = header,
    draw = function(px, py, x1, y1, s, ctx)
      if not ST.registry() then
        FX.empty(px, py + 84 * s, x1, y1, nil, "Melange is still reading the rules.", "")
        return
      end
      if not (ST.view() and PLAY.on()) then
        SHELL.pageSpot("home", "home.play")
        normal(px, py, s, ctx.readonly)
        return
      end
      SHELL.pageSpot("home", "home.start")
      for _, part in ipairs{matchCard, lineup, foot} do
        part(px, py, s, ctx)
        if SHELL.page() ~= "home" or not SHELL.isOpen() then return end
      end
    end})
end
