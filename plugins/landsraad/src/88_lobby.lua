-- lobby: what the network lobby says about the rules (wum.rules.lobby, polled every 0.25 s and on melange.rules
-- events), the peer's read-only view of the host's document with the changes since the player last looked, the toasts
-- ("Host changed 3 rules: ..."), and the label in the corner of the menus.
do
  local C = SKIN.C
  local POLL = 0.25

  local s = {inLobby = false}        -- the last wum.rules.lobby() answer (a table), plus localActive
  local otherHost = false            -- somebody else hosted this lobby while we were in it
  local polled = false               -- the first answer came: a lobby that is there already was not made from this panel
  local prevHash, prevDoc = nil, nil -- the host's document at the last poll in this lobby
  local baseline = nil               -- the host's document when the player last looked at the panel
  local newSet, newFor = {}, nil     -- change paths since the baseline, and the document they were made for
  local newList, newText = {}, {}    -- the same changes as a list, and their one-line texts (per row limit)

  function LOBBY.state() return s end
  function LOBBY.inLobby() return s.inLobby == true end
  function LOBBY.isPeer() return s.inLobby == true and s.owner ~= true end
  function LOBBY.isOwner() return s.inLobby == true and s.owner == true end
  -- true in a lobby the player hosts but did not make: the host left, and it became theirs. Nothing of theirs is played there
  -- before they say so.
  function LOBBY.inherited() return LOBBY.isOwner() and otherHost end

  -- The host's authoring document (a peer reads it here), or nil while the host has published none.
  function LOBBY.doc()
    return type(s.doc) == "table" and s.doc or nil
  end

  -- agreed, total: the members whose ack is "ok" (the owner counts as agreed).
  function LOBBY.agreed()
    local n, m = 0, 0
    for _, mem in ipairs(type(s.members) == "table" and s.members or {}) do
      m = m + 1
      if mem.ack == "ok" or mem.owner == true then n = n + 1 end
    end
    return n, m
  end

  function LOBBY.hasRules() return type(s.hash16) == "string" and s.hash16 ~= "" end

  function LOBBY.inMatch()
    -- the menu scene runs a match behind it (wum.game.turn() answers there), so the scene decides
    if type(wum.game.scene) == "function" then
      local okS, scene = pcall(wum.game.scene)
      if okS and scene ~= "match" then return false end
    end
    local ok, t = pcall(wum.game.turn)
    if not ok or type(t) ~= "table" then return false end
    local ok2, u = pcall(wum.game.ui)
    if ok2 and type(u) == "table" and u.attract then return false end
    return true, t
  end

  ---------------------------------------------------------------- changes since the player last looked

  local function recompute()
    local d = LOBBY.doc()
    if newFor == d and (d ~= nil or next(newSet) == nil) then return end
    newFor, newSet, newList, newText = d, {}, {}, {}
    if d and baseline then
      local list = ST.changes(d, baseline)
      for _, c in ipairs(list) do newSet[c.path or (c.kind .. "." .. tostring(c.key))] = true end
      newList = list
    end
  end

  function LOBBY.isNew(path)
    recompute()
    return newSet[path] == true
  end

  function LOBBY.newCount()
    recompute()
    local n = 0
    for _ in pairs(newSet) do n = n + 1 end
    return n
  end

  -- How many of them belong to a kind ("teams").
  function LOBBY.newIn(kind)
    recompute()
    local n = 0
    for _, c in ipairs(newList) do if c.kind == kind then n = n + 1 end end
    return n
  end

  -- What the host changed since the player last looked, in one line ("Worm health 150 hp, 12 weapons: delay Turn
  -- 3, +1 more"), or nil when nothing is new. Built once per document.
  function LOBBY.newLine(max)
    recompute()
    if #newList == 0 then return nil end
    max = max or 2
    local t = newText[max]
    if not t then
      local d = LOBBY.doc()
      if d and baseline and d.mode ~= baseline.mode then
        -- another mode moves most values through its defaults: say the mode, not each value it moved
        local _, own = ST.ruleChanges(d)
        t = string.format("the match is now %s (%s)", ST.matchName(d), own == 0 and "unchanged" or (own .. (own == 1 and " change" or " changes")))
      else
        t = ST.changesLine(newList, max)
      end
      newText[max] = t
    end
    return t
  end

  function LOBBY.hasBaseline() return baseline ~= nil end

  -- The panel opened or closed: what the player sees now is what they have seen.
  function LOBBY.markSeen()
    local d = LOBBY.doc()
    baseline = d and U.copy(d) or nil
    newFor = nil
  end

  ---------------------------------------------------------------- toasts

  local function toast(t) U.emit("toast", t) end

  local function hostChanged(prev, cur)
    local list, n
    if prev then list, n = ST.changes(cur, prev) else list, n = ST.changes(cur) end
    local text
    if not prev then
      -- the host had no rules in use before: say that they are on now, and how far from the mode's own values
      local title = ST.matchName(cur)
      if n == 0 or not list[1] then
        text = string.format("The host plays %s, unchanged", title)
      else
        text = string.format("The host plays %s, %d change%s: %s", title, n, n == 1 and "" or "s", (ST.changesLine(list, 2)))
      end
    elseif cur.mode ~= prev.mode then
      -- a new mode changes most values through its defaults: say what the host picked, not each value it moved
      local _, own = ST.ruleChanges(cur)
      text = string.format("Host switched to %s (%s)", ST.matchName(cur),
        own == 0 and "unchanged" or (own .. (own == 1 and " change" or " changes")))
    elseif n == 0 or not list[1] then
      text = "Host changed the rules"
    elseif n == 1 and prev then
      -- one change tells the whole story: what it was and what it is now
      local c = list[1]
      text = string.format("Host changed %s: %s to %s", ST.labelText(c), ST.valueText(c, c.from), ST.valueText(c, c.to))
    else
      -- many weapons that got the same value read as one part ("12 weapons: delay Turn 3")
      local line = ST.changesLine(list, 3)
      text = string.format("Host changed %d rule%s: %s", n, n == 1 and "" or "s", line)
    end
    local first = list and list[1]
    toast{id = "host-changed", text = text, kind = "info", life = 8000, actions = {{"Show", function()
      SHELL.setOpen(true)
      if first then SHELL.showChange(first) end
    end}}}
  end

  ---------------------------------------------------------------- polling

  function LOBBY.poll()
    local ok, r = ST.call("lobby")
    if not ok or type(r) ~= "table" then return false end
    local wasIn, wasOwner, known = s.inLobby, s.owner == true, polled
    r.localActive = ST.isActive()
    s, polled = r, true
    if not s.inLobby then
      if wasIn then
        prevHash, prevDoc, baseline, newFor, otherHost = nil, nil, nil, nil, false
        U.emit("lobby.left")
      end
      return true
    end
    for _, m in ipairs(type(s.members) == "table" and s.members or {}) do
      if type(m) == "table" and m.owner == true and m.self ~= true then otherHost = true end
    end
    if not known and not s.localActive then otherHost = true end
    if wasIn and not wasOwner and LOBBY.inherited() then U.emit("lobby.inherited") end
    local hash = type(s.hash16) == "string" and s.hash16 or ""
    if not wasIn then
      prevHash, prevDoc = hash, s.doc and U.copy(s.doc) or nil
      U.emit("lobby.entered")
      return true
    end
    if hash ~= prevHash then
      local before = prevDoc
      prevHash, prevDoc = hash, s.doc and U.copy(s.doc) or nil
      if baseline == nil and not SHELL.isOpen() then baseline = before end
      newFor = nil
      -- (not over the open panel: there the marks tell what changed)
      if LOBBY.isPeer() and CFG.get("peerToast") and not SHELL.isOpen() then
        if s.doc then
          hostChanged(before, s.doc)
        elseif before then
          toast{id = "host-changed", text = "The host plays the normal game now", kind = "info", life = 8000}
        end
      end
      U.emit("lobby.changed")
    end
    return true
  end

  wum.events.on("melange.rules", U.guard("lobby.event", function(p)
    local t = type(p) == "table" and p.type or nil
    if t == "draft" or t == "external" then
      if ST.sync() and t == "external" then
        local who = type(p.source) == "string" and U.trim(p.source, 24) or "another tool"
        toast{id = "rules-external", text = "Rules changed by " .. who, kind = "info", life = 8000,
          actions = {{"Undo", function() ST.undo() end}}}
      end
    end
    LOBBY.poll()
  end))

  wum.events.on("melange.lobby.leave", U.guard("lobby.leave", function() LOBBY.poll() end))
  wum.events.on("melange.lobby.enter", U.guard("lobby.enter", function() LOBBY.poll() end))
  wum.timers.every(POLL, U.guard("lobby.poll", LOBBY.poll))

  ---------------------------------------------------------------- the label in the corner

  -- What the label in the corner says: always which match is next, so nobody has to open the panel to know. The second value is
  -- false when something is in the way of the start, true when all is well, nil when there is nothing to say about it.
  function LOBBY.pillText()
    if s.inLobby then
      -- the host is drafting rules with Claude (or has a proposal): every other player is told
      if LOBBY.isPeer() and AI.ui and AI.ui.peerBanner() then return AI.ui.peerBanner(), false end
      if not LOBBY.hasRules() then
        return LOBBY.isPeer() and "Next: the normal game (the host's choice)" or "Next: the normal game"
      end
      local d = LOBBY.isPeer() and LOBBY.doc() or (LOBBY.isOwner() and ST.doc()) or nil
      local title = type(s.modeTitle) == "string" and s.modeTitle ~= "" and s.modeTitle or tostring(s.mode or "?")
      local parts = {"Next: " .. (d and (s.mode == nil or d.mode == s.mode) and ST.kindOf(d) and ST.matchName(d) or title)}
      local a, m = LOBBY.agreed()
      if s.holding and type(s.why) == "string" and s.why ~= "" then
        parts[#parts + 1] = U.trim(s.why, 90)
        return table.concat(parts, " | "), false
      end
      parts[#parts + 1] = a == m and "everybody agrees" or (a .. " of " .. m .. " agree")
      return table.concat(parts, " | "), a == m and not s.holding
    end
    if not s.localActive then return "Next: the normal game", nil end
    local doc = ST.doc()
    if not doc then return nil end
    local teams = #(ST.ROSTER.teams(doc))
    return string.format("Next: %s, %d teams", ST.matchName(doc), teams), true
  end

  function LOBBY.drawPill()
    if SHELL.isOpen() or LOBBY.inMatch() or not ST.registry() then return end
    local text, good = LOBBY.pillText()
    if not text then return end
    local sc = SKIN.s
    local size, h = 17 * sc, 40 * sc
    local _, wh = wum.render.windowSize()
    local w = SKIN.measure(text, size, "display") + 40 * sc
    local x0, y0 = 20 * sc, wh - h - 20 * sc
    W.region("lobby.pill", x0, y0, x0 + w, y0 + h)
    local st = W.state("lobby.pill", x0, y0, x0 + w, y0 + h, true)
    -- it lights up for a moment when what it says changes (the host changed the rules, a member agreed)
    local lit = SHELL.fx.flash("lobby.pill", text) > 0.2
    SKIN.nine((st == "hover" or lit) and "btn_hover" or (good == false and "btn_press" or "btn"), x0, y0, x0 + w, y0 + h)
    SKIN.text(x0 + w / 2, y0, text, size, lit and C.title or (good == false and C.warn or C.cream),
      {kind = "display", align = "center", vcenter = h, maxWidth = w - 20 * sc})
    if W.clicked("lobby.pill") then SHELL.setOpen(true) end
  end

  LOBBY.poll()
end
