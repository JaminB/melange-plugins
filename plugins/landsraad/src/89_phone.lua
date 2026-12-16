-- phone: the host's phone as a second window on the AI tab (Melange 0.21, the phone companion's lobby). Four Oasis
-- methods, mod.landsraad.ai.state | ask | stop | decide, that read the tab's own state and call the tab's own functions:
-- there is one job, one proposal and one Undo, whichever window is used, and the panel need not be open. The changing
-- three take calls from Melange's phone helper only (wum.web.phoneMethod); for `ask` Melange counts the tap on the paired
-- phone as the click wum.ai.ask needs. An older Melange has no phoneMethod: then none of this is registered.
-- The shapes are section 13 of Melange's docs/phone-protocol.md.
do
  local UI = AI.ui
  local S = UI.S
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

  -- The rows of a waiting proposal, kept until it or the host's rules change.
  local kept = {}
  local function changes(it)
    local key = table.concat({it.id, tostring(it.hash16), ST.rev()}, ":")
    if kept.key == key then return kept.rows, kept.more end
    local list, _, good = ST.changes(it.doc, ST.doc())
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
    -- never a proposal that seems to change nothing: the host would use it unseen
    if not good then rows[1] = {label = "These rules could not be compared with yours", to = "look at them on your PC first"} end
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
  end
end
