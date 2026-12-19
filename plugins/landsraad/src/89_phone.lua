-- phone: the host's phone as a second window on the AI tab (Melange 0.21, the phone companion's lobby). Four Oasis
-- methods, mod.landsraad.ai.state | ask | stop | decide, that read the tab's own state and call the tab's own functions:
-- there is one job, one proposal and one Undo, whichever window is used, and the panel need not be open. The changing
-- three take calls from Melange's phone helper only (wum.web.phoneMethod); for `ask` Melange counts the tap on the paired
-- phone as the click wum.ai.ask needs. An older Melange has no phoneMethod: then none of this is registered.
-- The shapes are section 13 of Melange's docs/phone-protocol.md. Also the saved matches (mod.landsraad.presets.*, at the end),
-- which work without Claude.
do
  local UI = AI.ui
  local S = UI.S
  local PRE = ST.PRESETS
  local MAX_TEXT, MAX_STEPS, MAX_ROWS = 500, 12, 40

  AI.phone = {}

  -- Text for the phone, or from it: no control characters, none of the bidi controls that could turn the words around it
  -- (U+202A to U+202E, U+2066 to U+2069), at most n characters.
  local function clean(s, n)
    if type(s) ~= "string" then return "" end
    s = s:gsub("\xE2\x80[\xAA-\xAE]", ""):gsub("\xE2\x81[\xA6-\xA9]", "")
    return U.trim(s, n)
  end
  AI.phone.clean = clean

  -- The steps in the words of someone who plays and does not know the tools. Tools that mean the same read the same.
  local READ, WRITE, CHECK = "Looking at your lobby and its rules", "Writing the new rules", "Checking that they work"
  local STEP = {
    overview = READ, get_schema = READ, get_rules = READ, presets_list = READ, preset_load = READ, roster_get = READ,
    list_catalog = "Looking through the weapons",
    validate = CHECK, diff = CHECK, explain = CHECK, proposal_status = CHECK,
    proposal_patch = WRITE, proposal_set = WRITE, proposal_discard = WRITE, preset_save = WRITE, preset_delete = WRITE,
    roster_set = "Setting up the computer teams",
    propose = "Getting it ready for you",
  }

  local function steps()
    local out = {}
    for _, r in ipairs(S.rows) do
      if not r.ext then
        local t = r.tool and (STEP[r.tool] or "Working on it") or "Thinking it over"
        if out[#out] ~= t then out[#out + 1] = t end
      end
    end
    while #out > MAX_STEPS do table.remove(out, 1) end
    return out
  end

  ---------------------------------------------------------------- what may be done now

  -- nil, or why this PC may not change the rules right now. The lobby is asked again: the poll may be a moment old.
  local function refused()
    LOBBY.poll()
    if not LOBBY.isOwner() then return "not_host" end
    if LOBBY.inMatch() then return "in_match" end
    return nil
  end

  -- "ok", "setup" (Claude is not connected), "checking" or "off" (the host does not want it, or it is not allowed).
  local function can()
    local st = UI.status()
    if st.phone ~= true then return "off" end
    if st.backend == "claude-code" or st.backend == "api" then return "ok" end
    if st.reason == "checking" then return "checking" end
    if st.reason == "no-claude" or st.reason == "no-key" then return "setup" end
    return "off"
  end

  ---------------------------------------------------------------- the proposal

  -- The change rows from the document `from` to `d`, as the phone shows them, and how many were left out. `bad`: the one
  -- row that stands in their place when the two could not be compared.
  local function rowsOf(d, from, bad)
    local list, _, good = ST.changes(d, from)
    local rows, more = {}, 0
    for _, r in ipairs((ST.condense(good and list or {}))) do
      if #rows >= MAX_ROWS then
        more = more + 1
      else
        local names = nil
        if r.names then
          names = {}
          for i = 1, math.min(4, #r.names) do names[i] = r.names[i] end
          names = clean(table.concat(names, ", ") .. (#r.names > 4 and (" and " .. (#r.names - 4) .. " more") or ""), 120)
        end
        rows[#rows + 1] = {label = clean(r.label, 80), from = r.from and clean(r.from, 40) or nil, to = clean(r.to, 40), names = names}
      end
    end
    if not good then rows[1] = bad end
    return rows, more
  end

  -- The rows of a waiting proposal, kept until it or the host's rules change.
  local kept = {}
  local function changes(it)
    local key = table.concat({it.id, tostring(it.hash16), ST.rev()}, ":")
    if kept.key == key then return kept.rows, kept.more end
    -- never a proposal that seems to change nothing: the host would use it unseen
    local rows, more = rowsOf(it.doc, ST.doc(), {label = "These rules could not be compared with yours", to = "look at them on your PC first"})
    kept = {key = key, rows = rows, more = more}
    return rows, more
  end

  -- The proposal the phone shows: the one that waits, else the one in use.
  local function shown()
    if S.pending then return S.pending, "waiting" end
    local it = UI.inUse()
    if it then return it, "inuse" end
    return nil
  end

  -- A waiting one is compared with the host's rules, so it is named with their rev; the one in use with the rev it was
  -- taken at: Landsraad's own corrections to it do not make it another.
  local function revOf(it, status)
    return table.concat({status == "waiting" and "w" or "u", it.id, tostring(it.hash16 or ""), status == "waiting" and ST.rev() or S.used.at}, "-")
  end

  local function item()
    local it, status = shown()
    if not it then return nil end
    ST.doc()   -- read now if it never was: the rev below is its
    local out = {
      id = it.id, rev = revOf(it, status), status = status, from = it.by == "prompt" and "claude" or "assistant",
      title = clean(it.title, 80), summary = clean(it.summary, 600), live = ST.isActive(),
    }
    if status == "waiting" then
      local _, _, drev = ST.call("draft")
      out.stale = (U.num(drev) or 0) ~= (it.draftRev or 0)
      out.changes, out.more = changes(it)
    else
      out.undo = UI.canUndo() and S.undo.id == it.id
    end
    return out
  end

  ---------------------------------------------------------------- the methods

  function AI.phone.state()
    if refused() then return {v = 1, can = "off"} end
    local out = {v = 1, can = can()}
    if out.can == "off" then return out end
    UI.refresh()
    if S.job then
      out.job = {n = S.job.id, steps = steps()}
    else
      out.item = item()
      local r = S.result
      -- how the last request ended is not said next to a proposal that came after it
      if out.item and out.item.id > S.sentBase then r = nil end
      if r and not r.ok and r.reason ~= "cancelled" then out.error = clean(tostring(r.reason), 24) end
      if r and r.ok and not r.itemId and r.text ~= "" then out.said = clean(r.text, 300) end
    end
    return out
  end

  local CODE = {gesture = "failed", ["in-match"] = "in_match", ["not-host"] = "not_host", busy = "busy", ["no-backend"] = "setup",
    ["no-key"] = "setup", ["not-allowed"] = "off", unavailable = "off", invalid = "invalid", ["too-long"] = "too_long",
    conflict = "conflict", ["not-pending"] = "changed"}

  local function answer(ok, why)
    if ok then return {ok = true, code = "ok"} end
    return {ok = false, code = CODE[why] or "failed"}
  end
  local function no(code) return {ok = false, code = code} end

  -- The gate of the three changing methods; nil when they may go on.
  local function gate()
    local why = refused() or (can() == "off" and "off") or nil
    if why then return no(why) end
    UI.refresh()
    return nil
  end

  function AI.phone.ask(p)
    local stop = gate()
    if stop then return stop end
    if S.job then return no("busy") end
    local text = clean(p.text, MAX_TEXT)
    if text == "" then return no("empty") end
    local it, status = shown()
    -- a new request replaces a proposal that waits, so the phone has to have shown that one
    if status == "waiting" and p.seen ~= it.id then return no("changed") end
    local follow = p.follow ~= nil
    if follow and not (it and p.follow == revOf(it, status)) then return no("changed") end
    local ok, why = UI.ask(text, follow, {item = follow and it or nil})
    if why == "invalid" then return no("empty") end   -- of the words; of a decision it is the rules
    return answer(ok, why)
  end

  function AI.phone.stop()
    local stop = gate()
    if stop then return stop end
    UI.cancel()
    return answer(true)
  end

  function AI.phone.decide(p)
    local stop = gate()
    if stop then return stop end
    if S.job then return no("busy") end
    local it, status = shown()
    if not it or p.item ~= it.id or p.rev ~= revOf(it, status) then return no("changed") end
    if status == "waiting" and p["do"] == "use" then return answer(UI.accept()) end
    if status == "waiting" and p["do"] == "no" then return answer(UI.reject()) end
    if status == "inuse" and p["do"] == "undo" then
      if not (UI.canUndo() and S.undo.id == it.id) then return no("changed") end
      return answer(UI.undo())
    end
    return no("changed")
  end

  ---------------------------------------------------------------- saved matches
  -- mod.landsraad.presets.state | use | undo: the host's saved matches (84_presets) as a short list on the phone, one put in
  -- use with a tap, and Undo. Claude has no part in it, so it costs nothing and needs no connection. The phone names a slug
  -- from the list it was sent; no rules and no text of its own reach the rules from it.
  local MAX_LIST = 20
  local MISSING = {unknown_mode = true, mode_unavailable = true, unknown_mod = true}
  local used = nil   -- the saved match put in use from the phone: {id, name, at, rev, depth, wasActive, rows, more}

  local function havePresets()
    local p = type(wum.rules) == "table" and wum.rules.presets
    return type(p) == "table" and type(p.list) == "function" and type(p.load) == "function"
  end

  local function modName(id)
    local reg = ST.registry()
    for _, m in ipairs(reg and reg.mods or {}) do
      if m.id == id then return m.name or id end
    end
    return id
  end

  -- nil when the saved match can be played here; else "mod" and the name of the mod it needs (nil when not known), or
  -- "broken". The core lists a file that does not pass on this PC as valid = false, with its errors.
  local function unusable(p)
    if p.valid ~= false then
      -- a mode that went since the folder was read last
      if type(p.mode) == "string" and ST.registry() and not ST.mode(p.mode) then return "mod", p.mode:match("^([^/]+)/") end
      return nil
    end
    for _, e in ipairs(type(p.errors) == "table" and p.errors or {}) do
      if type(e) == "table" and MISSING[e.code] then
        local path = type(e.path) == "string" and e.path or ""
        return "mod", path:match("^mods%.([^%.]+)") or (type(p.mode) == "string" and p.mode:match("^([^/]+)/")) or nil
      end
    end
    return "broken"
  end

  local function entry(p)
    local out = {id = p.slug, name = clean(p.name or p.slug, 60), ok = true}
    local why, mod = unusable(p)
    if why then
      out.ok, out.why = false, why
      if mod then out.needs = clean(modName(mod), 40) end
      return out
    end
    local ok, who, name, n = pcall(PRE.about, p)
    if ok then
      local about = tostring(name or "")
      if (n or 0) > 0 then about = about .. ", " .. n .. (n == 1 and " change" or " changes") end
      if who then about = about .. ". " .. tostring(who) end
      out.about = clean(about, 120)
    end
    return out
  end

  -- The one put in use from the phone, while it is still the host's rules (Landsraad's own corrections do not count).
  local function inUse()
    return used and ST.rev() == used.rev and used or nil
  end
  local function usedRev(u) return "p-" .. u.id .. "-" .. tostring(u.at) end
  U.on("state.changed", function(kind, _, before)
    if kind == "amend" and used and used.rev == before then used.rev = ST.rev() end
  end)

  function AI.phone.presetsState()
    if refused() or not havePresets() then return {v = 1, can = "off"} end
    local all = {}
    for _, p in ipairs(PRE.list()) do
      if type(p) == "table" and type(p.slug) == "string" then all[#all + 1] = p end
    end
    -- the newest first: the one saved last is the one most likely wanted
    table.sort(all, function(a, b)
      local ta, tb = U.num(a.modified) or 0, U.num(b.modified) or 0
      if ta ~= tb then return ta > tb end
      return a.slug < b.slug
    end)
    local out = {v = 1, can = "ok", list = {}, more = math.max(0, #all - MAX_LIST)}
    for i = 1, math.min(MAX_LIST, #all) do out.list[i] = entry(all[i]) end
    local u = inUse()
    if u then
      out.used = {id = u.id, name = u.name, rev = usedRev(u), changes = u.rows, more = u.more, live = ST.isActive(),
        undo = ST.undoDepth() == u.depth and ST.undoDepth() > 0}
    end
    return out
  end

  -- not-loaded: the file went, or broke, since the list the phone was shown (PRE.list is kept a few seconds): the list changed
  local LOAD = {invalid = "invalid", ["not-loaded"] = "changed", conflict = "conflict", ["not-host"] = "not_host", readonly = "not_host"}

  function AI.phone.presetsUse(p)
    local why = refused() or (not havePresets() and "off") or nil
    if why then return no(why) end
    local hit
    for _, x in ipairs(PRE.list()) do
      if type(x) == "table" and x.slug == p.id then hit = x end
    end
    if type(p.id) ~= "string" or not hit then return no("changed") end
    if unusable(hit) then return no("invalid") end
    ST.sync()   -- a change made elsewhere is the step Undo goes back past, not a conflict
    local before, wasActive, wasPreset = U.copy(ST.doc()), ST.isActive(), ST.preset
    local ok, code = PRE.load(hit.slug)
    if not ok then return no(LOAD[code] or "failed") end
    if not wasActive then ST.setActive(true) end
    local rows, more = rowsOf(ST.doc(), before, {label = "What changed could not be listed", to = "look on your PC"})
    used = {id = hit.slug, name = clean(hit.name or hit.slug, 60), at = ST.rev(), rev = ST.rev(), depth = ST.undoDepth(),
      wasActive = wasActive, preset = wasPreset, rows = rows, more = more}
    return answer(true)
  end

  function AI.phone.presetsUndo(p)
    local why = refused()
    if why then return no(why) end
    local u = inUse()
    if not u or p.id ~= u.id or p.rev ~= usedRev(u) or ST.undoDepth() ~= u.depth then return no("changed") end
    if not ST.undo() then return no("failed") end
    if u.wasActive == false then ST.setActive(false) end
    -- the preset loaded before this one is again the one in use (else the PC would offer "Back to" the undone one, and a save
    -- would write the earlier rules over its file); one deleted since is not brought back
    local pr = u.preset
    if pr and pr.slug then
      local there = false
      for _, x in ipairs(PRE.list()) do
        if type(x) == "table" and x.slug == pr.slug then there = true end
      end
      if not there then pr = nil end
    end
    ST.preset = pr
    used = nil
    return answer(true)
  end

  if type(wum.web) == "table" and type(wum.web.phoneMethod) == "function" and type(wum.web.method) == "function" then
    local function reg(register, name, fn, opts)
      local ok, err = pcall(register, name, function(p)
        local done, r = pcall(fn, type(p) == "table" and p or {})
        if done then return r end
        U.log("error", name, r)
        return no("failed")
      end, opts)
      if not ok then U.log("warn", name, "not registered:", err) end
    end
    reg(wum.web.method, "ai.state", AI.phone.state)
    reg(wum.web.phoneMethod, "ai.ask", AI.phone.ask, {ask = true})
    reg(wum.web.phoneMethod, "ai.stop", AI.phone.stop)
    reg(wum.web.phoneMethod, "ai.decide", AI.phone.decide)
    reg(wum.web.method, "presets.state", AI.phone.presetsState)
    reg(wum.web.phoneMethod, "presets.use", AI.phone.presetsUse)
    reg(wum.web.phoneMethod, "presets.undo", AI.phone.presetsUndo)
  end
end
