-- ai tools: Landsraad's MCP tools (mod/mcp/tools.json), thin wrappers over wum.rules plus a proposal document.
--
-- Two documents: the host's core DRAFT (wum.rules.draft, published to the lobby) and the AI's PROPOSAL, kept here in
-- wum.storage ("ai.proposal") and validated through wum.rules.validate. Nothing the AI does touches the draft until
-- AI.accept (the host, from the UI) or propose with aiApply=direct. The mutating tools work only for the host (or an
-- offline player); the manifest limits them to the menu and the lobby phases.
do
  local FEED_MAX = 64
  local MAX_BYTES = 65536
  local MAX_ITEMS = 20       -- proposals remembered for proposal_status
  local MAX_ROWS = 100       -- diff rows in one reply
  local PAGE_PROPS = 25
  local PAGE_BYTES = 12000

  local feed = {}
  local handlers = {}

  ---------------------------------------------------------------------------------------------------------------
  -- helpers
  ---------------------------------------------------------------------------------------------------------------

  local function arr(t) return wum.json.array(t or {}) end

  local function sget(k)
    local ok, v = pcall(wum.storage.get, k)
    if ok then return v end
  end

  local function sset(k, v)
    if v == nil then pcall(wum.storage.remove, k) else pcall(wum.storage.set, k, v) end
  end

  -- A deep copy that keeps metatables (wum.json.array / object tags survive).
  local function clone(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = clone(x) end
    return setmetatable(t, getmetatable(v))
  end

  local function deepEq(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, x in pairs(a) do
      if not deepEq(x, b[k]) then return false end
    end
    for k in pairs(b) do
      if a[k] == nil then return false end
    end
    return true
  end

  local function size(doc)
    local text = wum.json.encode(doc)
    return text and #text or 0
  end

  local function isArr(t)
    if rawlen(t) > 0 then return true end
    if next(t) ~= nil then return false end
    return wum.json.encode(t) == "[]"
  end

  -- wum.rules.* that return nil, code (or false, code) turn into a short reason.
  local function why(code, detail)
    if type(detail) == "table" and detail[1] and detail[1].message then return tostring(code) .. ": " .. detail[1].message end
    return tostring(code)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- the feed: the last 64 steps of an AI, shown to the host
  ---------------------------------------------------------------------------------------------------------------

  local feedSeq = 0

  function AI.feedPush(tool, ctx, ok, summary)
    feedSeq = feedSeq + 1
    feed[#feed + 1] = {
      n = feedSeq,
      t = U.now(),
      tool = tool,
      caller = type(ctx) == "table" and ctx.caller or "external",
      ok = ok and true or false,
      summary = U.trim(tostring(summary or ""), 160),
    }
    while #feed > FEED_MAX do table.remove(feed, 1) end
    U.emit("ai.feed", feed[#feed])
  end

  -- A copy of the feed, oldest first.
  function AI.feed()
    local out = {}
    for i, e in ipairs(feed) do out[i] = U.copy(e) end
    return out
  end

  ---------------------------------------------------------------------------------------------------------------
  -- rules readers
  ---------------------------------------------------------------------------------------------------------------

  local function lobbyInfo()
    local ok, l = pcall(wum.rules.lobby)
    if ok and type(l) == "table" then return l end
    return {inLobby = false}
  end

  local function draftDoc()
    local ok, doc, rev = pcall(wum.rules.draft)
    if ok and type(doc) == "table" then return doc, rev or 0 end
    return nil, ok and rev or 0
  end

  local function defaultMode()
    local ok, reg = pcall(wum.rules.registry)
    if ok and type(reg) == "table" and reg.modes then
      local first
      for _, m in ipairs(reg.modes) do
        if m.available ~= false then
          if m.id == "vanilla/FE.Scheme.Standard" then return m.id end
          first = first or m.id
        end
      end
      if first then return first end
    end
    return "vanilla/FE.Scheme.Standard"
  end

  -- The document an edit starts from when there is no proposal: the host's draft, else the lobby's rules, else the
  -- bare default mode.
  local function validDoc(d)
    if type(d) ~= "table" then return false end
    local ok = wum.rules.validate(d)
    return ok and true or false
  end

  local function seed()
    local d, rev = draftDoc()
    if validDoc(d) then return clone(d), rev end
    local l = lobbyInfo()
    if l.inLobby and validDoc(l.doc) then return clone(l.doc), rev end
    return {format = "melange-rules-1", mode = defaultMode()}, rev
  end

  -- The proposal as stored, or a virtual one (rev 0) seeded from the draft. A stored one is stale when the host's
  -- draft moved after it was started (its draftRev is not the draft's rev): accepting it would be a conflict.
  local function proposal()
    local p = sget("ai.proposal")
    if type(p) == "table" and type(p.doc) == "table" then
      p.exists = true
      local _, cur = draftDoc()
      p.stale = (p.draftRev or 0) ~= (cur or 0)
      return p
    end
    local doc, draftRev = seed()
    return {exists = false, rev = 0, doc = doc, draftRev = draftRev}
  end

  function AI.proposal() return proposal() end

  -- Resolves a source word to a document: proposal | draft | lobby | preset:<slug> | defaults (nil doc).
  local function source(spec, fallback)
    spec = spec or fallback
    if spec == "defaults" then return nil, "defaults" end
    if spec == "proposal" then return proposal().doc, "proposal" end
    if spec == "draft" then
      local d = draftDoc()
      if not d then return nil, spec, "there is no draft" end
      return d, spec
    end
    if spec == "lobby" then
      local l = lobbyInfo()
      if not (l.inLobby and type(l.doc) == "table") then return nil, spec, "the lobby has no rules" end
      return l.doc, spec
    end
    local slug = type(spec) == "string" and spec:match("^preset:(.+)$")
    if slug then
      local doc, name, problems = wum.rules.presets.load(slug)
      if not doc then return nil, spec, why(name or "not-found", problems) end
      return doc, spec
    end
    return nil, tostring(spec), "unknown source '" .. tostring(spec) .. "' (use proposal, draft, lobby, defaults or preset:<slug>)"
  end

  local function problemsOut(problems)
    local out = arr()
    for i, p in ipairs(problems or {}) do
      if i > 50 then break end
      out[#out + 1] = {path = p.path, code = p.code, message = p.message}
    end
    return out
  end

  local function changesOut(changes)
    local out = arr()
    for i, c in ipairs(changes or {}) do
      if i > MAX_ROWS then break end
      out[#out + 1] = c
    end
    return out
  end

  -- A weapon is usable on turn 1 when it has ammo and no delay; crate entries and the always-on utilities don't count.
  local function warningsFor(resolved)
    local warn = arr()
    if type(resolved) == "table" and type(resolved.weapons) == "table" then
      local usable, total = 0, 0
      for key, w in pairs(resolved.weapons) do
        if not key:find("Mystery$") and key ~= "SkipGo" and key ~= "Surrender" then
          total = total + 1
          if type(w) == "table" and w[1] ~= 0 and (w[3] or 0) == 0 then usable = usable + 1 end
        end
      end
      if total > 0 and usable == 0 then
        warn[#warn + 1] = "No weapon is usable on turn 1: every weapon is delayed or has no ammo."
      end
    end
    return warn
  end

  ---------------------------------------------------------------------------------------------------------------
  -- JSON Patch (RFC 6902: add, remove, replace, test) on JSON Pointer
  ---------------------------------------------------------------------------------------------------------------

  local function parsePointer(p)
    if p == "" then return {} end
    if p:sub(1, 1) ~= "/" then return nil, "a pointer must be empty or start with '/'" end
    local toks = {}
    for tok in (p:sub(2) .. "/"):gmatch("([^/]*)/") do
      if tok:find("~[^01]") or tok:find("~$") then return nil, "bad '~' escape in the pointer" end
      toks[#toks + 1] = (tok:gsub("~1", "/"):gsub("~0", "~"))
    end
    return toks
  end

  local function index(tok)
    if tok:match("^0$") or tok:match("^[1-9]%d*$") then return tonumber(tok) end
  end

  -- The value at toks[1..n]; nil when absent.
  local function walk(root, toks, n)
    local cur = root
    for i = 1, n do
      if type(cur) ~= "table" then return nil end
      if isArr(cur) then
        local ix = index(toks[i])
        cur = ix and cur[ix + 1]
      else
        cur = cur[toks[i]]
      end
      if cur == nil then return nil end
    end
    return cur
  end

  -- Applies one op to root (mutated); returns the new root or nil, message.
  local function applyOp(root, op)
    local kind = op.op
    local toks, err = parsePointer(op.path)
    if not toks then return nil, err end
    if kind ~= "remove" and op.value == nil then return nil, kind .. " needs a value" end
    local n = #toks
    if n == 0 then
      if kind == "test" then
        if not deepEq(root, op.value) then return nil, "test failed: the document differs" end
        return root
      elseif kind == "remove" then
        return nil, "the whole document cannot be removed"
      end
      if type(op.value) ~= "table" then return nil, "the document must be an object" end
      return clone(op.value)
    end
    local parent = walk(root, toks, n - 1)
    if type(parent) ~= "table" then return nil, "path does not exist: " .. op.path end
    local last = toks[n]
    local array = isArr(parent)
    local ix
    if array then
      if last == "-" and kind == "add" then
        ix = #parent
      else
        ix = index(last)
        if not ix then return nil, "'" .. last .. "' is not an array index" end
      end
    end
    -- (not `op.value ~= nil and clone(op.value) or nil`: a JSON false would turn into nil and delete the key)
    local value = clone(op.value)
    if kind == "add" then
      if array then
        if ix > #parent then return nil, "array index out of range: " .. op.path end
        table.insert(parent, ix + 1, value)
      else
        parent[last] = value
      end
    elseif kind == "replace" then
      if array then
        if parent[ix + 1] == nil then return nil, "path does not exist: " .. op.path end
        parent[ix + 1] = value
      else
        if parent[last] == nil then return nil, "path does not exist: " .. op.path end
        parent[last] = value
      end
    elseif kind == "remove" then
      if array then
        if parent[ix + 1] == nil then return nil, "path does not exist: " .. op.path end
        table.remove(parent, ix + 1)
      else
        if parent[last] == nil then return nil, "path does not exist: " .. op.path end
        parent[last] = nil
      end
    elseif kind == "test" then
      local cur
      if array then cur = parent[ix + 1] else cur = parent[last] end
      if cur == nil then return nil, "test failed: path does not exist: " .. op.path end
      if not deepEq(cur, op.value) then return nil, "test failed at " .. op.path end
    else
      return nil, "unsupported op '" .. tostring(kind) .. "' (use add, remove, replace or test)"
    end
    return root
  end

  -- AI.patch(doc, ops) -> newDoc | nil, {{op=<1-based>, message=...}}; doc is not modified.
  function AI.patch(doc, ops)
    local cur = clone(doc)
    for i, op in ipairs(ops) do
      local nxt, msg = applyOp(cur, op)
      if not nxt then return nil, {{op = i, message = msg}} end
      cur = nxt
    end
    return cur
  end

  ---------------------------------------------------------------------------------------------------------------
  -- gating
  ---------------------------------------------------------------------------------------------------------------

  -- Mutating tools: only the host, or an offline player. (The manifest keeps them to the menu and lobby phases.)
  local function gate()
    local l = lobbyInfo()
    if l.inLobby and not l.owner then
      return {ok = false, status = "not-host", message = "Only the host can change the rules. Tell the player that the host has to do it."}
    end
  end

  ---------------------------------------------------------------------------------------------------------------
  -- the proposal document
  ---------------------------------------------------------------------------------------------------------------

  -- Stores newDoc as the proposal after the checks; returns the reply table. An edit of the proposal (a patch) keeps
  -- the draft revision it was started from; a whole new document (rebase: proposal_set, preset_load) owes nothing to
  -- the old proposal, so it starts from the host's draft as it is now, as it would with no stored proposal (va-27).
  local function commit(p, newDoc, note, tool, rebase)
    local bytes = size(newDoc)
    if bytes > MAX_BYTES then
      return {ok = false, status = "too-large", message = "The proposal would be " .. bytes .. " bytes; the limit is " .. MAX_BYTES .. "."}
    end
    local ok, problems, resolved, hash = wum.rules.validate(newDoc)
    if not ok then
      return {ok = false, status = "invalid", message = "The result is not a valid rules document; nothing changed.", problems = problemsOut(problems)}
    end
    local rev = (p.rev or 0) + 1
    local draftRev = p.draftRev or 0
    if rebase then draftRev = select(2, draftDoc()) or 0 end
    sset("ai.proposal", {rev = rev, doc = newDoc, draftRev = draftRev, note = note, hash16 = hash, at = U.now()})
    local changes, count = wum.rules.diff(newDoc)  -- against the mode's defaults
    U.emit("ai.proposal", rev)
    return {
      ok = true, status = "ok", rev = rev, hash16 = hash, bytes = bytes,
      changes = changesOut(changes), changeCount = count or 0,
      warnings = warningsFor(resolved),
    }
  end

  function AI.discardProposal()
    sset("ai.proposal", nil)
    U.emit("ai.proposal", 0)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- proposals sent to the host (propose / accept / reject)
  ---------------------------------------------------------------------------------------------------------------

  local function items() return sget("ai.sent") or {} end

  local function saveItems(list)
    while #list > MAX_ITEMS do table.remove(list, 1) end
    sset("ai.sent", list)
  end

  local function find(list, id)
    for _, it in ipairs(list) do
      if it.id == id then return it end
    end
  end

  function AI.sent() return items() end

  -- The pending proposal (a table) or nil.
  function AI.pending()
    local list = items()
    for i = #list, 1, -1 do
      if list[i].status == "pending" then return list[i] end
    end
  end

  local function setStatus(s) pcall(wum.rules.setStatus, s) end

  -- The item a decision is about: the one named and no other (it may have been replaced since); with no id, the one
  -- that waits.
  local function decided(list, id)
    if id ~= nil then return find(list, id) end
    for i = #list, 1, -1 do
      if list[i].status == "pending" then return list[i] end
    end
  end

  -- The host takes a pending proposal into the draft. Returns true, rev | false, code[, detail].
  function AI.accept(id, note)
    local g = gate()
    if g then return false, g.status end
    local list = items()
    local it = decided(list, id)
    if not it or it.status ~= "pending" then return false, "not-pending" end
    local ok, rev, hash = wum.rules.setDraft(clone(it.doc), {baseRev = it.draftRev})
    if not ok then return false, rev, hash end
    it.status, it.note = "accepted", U.trim(note or "", 280)
    saveItems(list)
    -- the draft now holds the accepted rules, so the stored proposal is spent (as in direct mode): the next edit starts
    -- from the new draft instead of an old base that the next Accept would refuse as a conflict (va-27)
    AI.discardProposal()
    setStatus("")
    U.emit("ai.sent", it)
    return true, rev, hash
  end

  function AI.reject(id, note)
    local g = gate()
    if g then return false, g.status end
    local list = items()
    local it = decided(list, id)
    if not it or it.status ~= "pending" then return false, "not-pending" end
    it.status, it.note = "rejected", U.trim(note or "", 280)
    saveItems(list)
    setStatus("")
    U.emit("ai.sent", it)
    return true
  end

  ---------------------------------------------------------------------------------------------------------------
  -- tools
  ---------------------------------------------------------------------------------------------------------------

  -- def(name, mutating, fn): fn(args, ctx) returns a table or nil, message. Every call lands in the feed.
  local function def(name, mutating, fn)
    handlers[name] = function(args, ctx)
      args = args or {}
      if mutating then
        local g = gate()
        if g then
          AI.feedPush(name, ctx, false, g.status)
          return g
        end
      end
      local r, msg = fn(args, ctx or {})
      if r == nil then
        AI.feedPush(name, ctx, false, msg)
        return nil, msg
      end
      AI.feedPush(name, ctx, r.ok ~= false, r.status or "ok")
      return r
    end
  end

  def("overview", false, function()
    local l = lobbyInfo()
    local p = proposal()
    local dDoc, dRev = draftDoc()
    local rok, reg = pcall(wum.rules.registry)
    if not rok then reg = nil end
    local members = arr()
    for _, m in ipairs(l.members or {}) do
      members[#members + 1] = {name = m.name, self = m.self and true or false, owner = m.owner and true or false, ack = m.ack}
    end
    local mods = arr()
    if reg and reg.mods then
      for _, m in ipairs(reg.mods) do
        if m.enabled ~= false then mods[#mods + 1] = {id = m.id, name = m.name, version = m.version} end
      end
    end
    local pend = AI.pending()
    local recent = arr()
    for i = math.max(1, #feed - 7), #feed do
      local e = feed[i]
      recent[#recent + 1] = {tool = e.tool, ok = e.ok, summary = e.summary, caller = e.caller}
    end
    return {
      version = VERSION,
      phase = l.inLobby and "lobby" or "menu",
      isHost = (not l.inLobby) or (l.owner and true or false),
      inLobby = l.inLobby and true or false,
      members = members,
      lobbyRules = l.inLobby and {mode = l.mode, modeTitle = l.modeTitle, hash16 = l.hash16, changes = l.changes} or nil,
      lobbyStatus = l.status,
      useTheseRules = wum.rules.isActive() and true or false,
      draft = {exists = dDoc ~= nil, rev = dRev, mode = dDoc and dDoc.mode or nil},
      proposal = {exists = p.exists, rev = p.rev, bytes = size(p.doc), mode = p.doc.mode, stale = p.stale and true or nil},
      pending = pend and {id = pend.id, title = pend.title, hash16 = pend.hash16} or nil,
      aiApply = CFG.get("aiApply"),
      mods = mods,
      recent = recent,
    }
  end)

  def("get_schema", false, function(args)
    local text, code = wum.rules.schema()
    if not text then return nil, why(code or "not-ready") end
    local schema, err = wum.json.decode(text)
    if type(schema) ~= "table" then return nil, "the schema could not be read: " .. tostring(err) end
    local props = schema.properties or {}
    local names = {}
    for k in pairs(props) do names[#names + 1] = k end
    table.sort(names)
    if not args.section then
      local sections = arr()
      for _, k in ipairs(names) do
        local s = props[k]
        sections[#sections + 1] = {name = k, type = s.type, description = s.description, bytes = size(s)}
      end
      return {ok = true, format = "melange-rules-1", required = schema.required and arr(clone(schema.required)) or arr(), sections = sections,
              hint = "Ask for get_schema {section}. Large sections are paged."}
    end
    local s = props[args.section]
    if not s then return nil, "unknown section '" .. tostring(args.section) .. "'; sections: " .. table.concat(names, ", ") end
    local page = args.page or 1
    if size(s) <= PAGE_BYTES or type(s.properties) ~= "table" then
      if page > 1 then return nil, "this section has one page" end
      return {ok = true, section = args.section, page = 1, pages = 1, schema = s}
    end
    local keys = {}
    for k in pairs(s.properties) do keys[#keys + 1] = k end
    table.sort(keys)
    local pages = math.ceil(#keys / PAGE_PROPS)
    if page > pages then return nil, "page " .. page .. " is past the last page (" .. pages .. ")" end
    local sub = {}
    for i = (page - 1) * PAGE_PROPS + 1, math.min(#keys, page * PAGE_PROPS) do sub[keys[i]] = s.properties[keys[i]] end
    local head = {}
    for k, v in pairs(s) do
      if k ~= "properties" then head[k] = v end
    end
    head.properties = sub
    return {ok = true, section = args.section, page = page, pages = pages, schema = head,
            propertyNames = {first = keys[(page - 1) * PAGE_PROPS + 1], count = #keys}}
  end)

  local function matches(search, ...)
    if not search or search == "" then return true end
    search = search:lower()
    for _, s in ipairs({...}) do
      if type(s) == "string" and s:lower():find(search, 1, true) then return true end
    end
    return false
  end

  def("list_catalog", false, function(args)
    local kind = args.kind
    local rows = arr()
    if kind == "modes" or kind == "settings" then
      local reg, code = wum.rules.registry()
      if not reg then return nil, why(code or "not-ready") end
      if kind == "modes" then
        for _, m in ipairs(reg.modes or {}) do
          if matches(args.search, m.id, m.title, m.mod) then
            rows[#rows + 1] = {id = m.id, title = m.title, blurb = m.blurb, mod = m.mod, kind = m.kind, available = m.available ~= false,
                               why = m.why, scheme = m.scheme}
          end
        end
      else
        for _, mod in ipairs(reg.mods or {}) do
          for _, s in ipairs(mod.match or {}) do
            if matches(args.search, mod.id, s.key, s.label) then
              rows[#rows + 1] = {mod = mod.id, key = s.key, type = s.type, default = s.default, min = s.min, max = s.max, step = s.step,
                                 unit = s.unit, options = s.options, label = s.label, help = s.help}
            end
          end
        end
        for _, m in ipairs(reg.modes or {}) do
          for _, s in ipairs(m.settings or {}) do
            if matches(args.search, m.mod, s.key, s.label) then
              rows[#rows + 1] = {mod = m.mod, mode = m.id, key = s.key, type = s.type, default = s.default, min = s.min, max = s.max,
                                 step = s.step, unit = s.unit, options = s.options, label = s.label, help = s.help}
            end
          end
        end
      end
    elseif kind == "presets" then
      for _, p in ipairs(wum.rules.presets.list() or {}) do
        if matches(args.search, p.slug, p.name) then
          rows[#rows + 1] = {slug = p.slug, name = p.name, mode = p.mode, valid = p.valid}
        end
      end
    else
      if not wum.rules.weapons then
        return nil, "This Melange has no weapon catalog (wum.rules.weapons). The weapon keys and tags are in the instructions."
      end
      local list, code = wum.rules.weapons()
      if not list then return nil, why(code or "not-ready") end
      for _, w in ipairs(list) do
        local isUtil = w.kind == "utility"
        if (kind == "utilities") == isUtil and matches(args.search, w.key, w.name) then
          local keep = true
          if args.tags and #args.tags > 0 then
            keep = false
            for _, want in ipairs(args.tags) do
              for _, have in ipairs(w.tags or {}) do
                if have == want then keep = true end
              end
            end
          end
          if keep then rows[#rows + 1] = w end
        end
      end
    end
    return {ok = true, kind = kind, count = #rows, rows = rows}
  end)

  def("get_rules", false, function(args)
    local w = args.which
    if w == "proposal" then
      local p = proposal()
      local r = {ok = true, which = w, exists = p.exists, rev = p.rev, hash16 = p.hash16, draftRev = p.draftRev, note = p.note, doc = p.doc}
      if p.stale then
        r.stale = true
        r.message = "The host's rules changed after this proposal was started, so the host could not accept it. Discard it "
          .. "and start from the host's current rules, unless you replace the whole document."
      end
      return r
    elseif w == "draft" then
      local d, rev = draftDoc()
      return {ok = true, which = w, exists = d ~= nil, rev = rev, doc = d}
    elseif w == "lobby" then
      local l = lobbyInfo()
      local has = l.inLobby and type(l.doc) == "table"
      return {ok = true, which = w, exists = has and true or false, inLobby = l.inLobby and true or false, owner = l.owner and true or false,
              hash16 = l.hash16, mode = l.mode, doc = has and l.doc or nil}
    end
    if not args.id then return nil, "which=preset needs an id (the slug from presets_list)" end
    local doc, name, problems = wum.rules.presets.load(args.id)
    if not doc then return nil, why(name or "not-found", problems) end
    return {ok = true, which = w, exists = true, id = args.id, name = name, doc = doc}
  end)

  def("validate", false, function(args)
    local doc = args.doc or proposal().doc
    local ok, problems, resolved, hash = wum.rules.validate(doc)
    if not ok then return {ok = false, problems = problemsOut(problems), warnings = arr()} end
    return {ok = true, problems = arr(), hash16 = hash, warnings = warningsFor(resolved)}
  end)

  def("diff", false, function(args)
    local l = lobbyInfo()
    local dd = draftDoc()
    local defFrom = (l.inLobby and validDoc(l.doc)) and "lobby" or (validDoc(dd) and "draft" or "defaults")
    local toDoc, toLabel, toErr = source(args.to, "proposal")
    if toErr then return nil, toErr end
    local fromDoc, fromLabel, fromErr = source(args.from, defFrom)
    if fromErr then return nil, fromErr end
    local changes, count, problems
    if fromLabel == "defaults" then
      changes, count, problems = wum.rules.diff(toDoc)
    else
      changes, count, problems = wum.rules.diff(fromDoc, toDoc)
    end
    if not changes then
      return nil, "a document is invalid (" .. why(count or "invalid", problems) .. "); check each with validate"
    end
    return {ok = true, from = fromLabel, to = toLabel, count = count or #changes, truncated = (count or #changes) > MAX_ROWS,
            changes = changesOut(changes)}
  end)

  def("explain", false, function(args)
    local doc, label, err = source(args.which, "proposal")
    if err then return nil, err end
    if label == "defaults" then return nil, "explain needs a document, not 'defaults'" end
    local text, code, problems = wum.rules.explain(doc)
    if not text then return nil, why(code or "invalid", problems) end
    return {ok = true, which = label, text = text}
  end)

  def("presets_list", false, function()
    local rows = arr()
    for _, p in ipairs(wum.rules.presets.list() or {}) do
      rows[#rows + 1] = {slug = p.slug, name = p.name, mode = p.mode, valid = p.valid, errors = (not p.valid) and p.errors or nil}
    end
    return {ok = true, count = #rows, presets = rows}
  end)

  -- conflict reply when baseRev is stale
  local function conflict(p, baseRev)
    if baseRev ~= nil and baseRev ~= p.rev then
      return {ok = false, status = "conflict", rev = p.rev, message = "The proposal is at rev " .. p.rev .. ", not " .. baseRev .. ". Read it again with get_rules which=proposal."}
    end
  end

  def("proposal_patch", true, function(args)
    local p = proposal()
    local c = conflict(p, args.baseRev)
    if c then return c end
    local doc, errs = AI.patch(p.doc, args.ops)
    if not doc then
      return {ok = false, status = "patch-failed", rev = p.rev, errors = errs, message = "Op " .. errs[1].op .. ": " .. errs[1].message .. ". Nothing changed."}
    end
    return commit(p, doc, args.note, "proposal_patch")
  end)

  def("proposal_set", true, function(args)
    local p = proposal()
    local c = conflict(p, args.baseRev)
    if c then return c end
    return commit(p, clone(args.doc), args.note, "proposal_set", true)
  end)

  -- The roster (87_roster): which Mentats play, on whose side. roster_get reads the proposal by default.
  def("roster_get", false, function(args)
    local doc, label, err = source(args.which, "proposal")
    if err then return nil, err end
    local r = ST.ROSTER.describe(doc)
    r.ok, r.which, r.rev = true, label, proposal().rev
    return r
  end)

  def("roster_set", true, function(args)
    local p = proposal()
    local c = conflict(p, args.baseRev)
    if c then return c end
    local doc, msg = ST.ROSTER.apply(p.doc, args)
    if not doc then return {ok = false, status = "roster", rev = p.rev, message = msg .. ". Nothing changed."} end
    local r = commit(p, doc, args.note, "roster_set")
    if r.ok then
      local d = ST.ROSTER.describe(doc)
      r.mentats, r.sides, r.preview, r.turns = d.mentats, d.sides, d.preview, d.turns
      r.turnTime = msg
    end
    return r
  end)

  def("proposal_discard", true, function()
    local had = proposal().exists
    AI.discardProposal()
    return {ok = true, status = "ok", discarded = had}
  end)

  def("preset_save", true, function(args)
    local doc, label, err = source(args.from, "proposal")
    if err then return nil, err end
    if not doc then return nil, "choose proposal, draft or lobby" end
    local ok, slug, problems = wum.rules.presets.save(args.title, clone(doc), args.overwrite and true or false)
    if not ok then return {ok = false, status = tostring(slug), message = why(slug, problems), problems = problems and problemsOut(problems) or nil} end
    ST.PLAY.savePeople(slug, nil)     -- whoever was in a match of that name was not in this one
    return {ok = true, status = "ok", slug = slug, from = label}
  end)

  def("preset_load", true, function(args)
    local doc, name, problems = wum.rules.presets.load(args.id)
    if not doc then return {ok = false, status = tostring(name or "not-found"), message = why(name or "not-found", problems)} end
    local r = commit(proposal(), clone(doc), "preset " .. args.id, "preset_load", true)
    r.preset = name
    return r
  end)

  def("preset_delete", true, function(args)
    local ok, code = wum.rules.presets.delete(args.id)
    if not ok then return {ok = false, status = tostring(code or "not-found"), message = why(code or "not-found")} end
    ST.PLAY.savePeople(args.id, nil)
    return {ok = true, status = "ok", deleted = args.id}
  end)

  def("propose", true, function(args, ctx)
    local p = proposal()
    if not p.exists then return {ok = false, status = "no-proposal", message = "There is no proposal yet. Edit one with proposal_patch or proposal_set first."} end
    -- refused here, where the AI can still act on it, rather than at the host's Accept (the documented conflict)
    if p.stale then
      return {ok = false, status = "conflict", draftRev = select(2, draftDoc()), rev = p.rev,
              message = "The host's rules changed after this proposal was started. Discard the proposal and make the changes again on the host's current rules."}
    end
    local ok, problems, resolved, hash = wum.rules.validate(p.doc)
    if not ok then return {ok = false, status = "invalid", message = "The proposal is no longer valid.", problems = problemsOut(problems)} end
    local list = items()
    local id = 1
    for _, it in ipairs(list) do
      if it.id >= id then id = it.id + 1 end
      if it.status == "pending" then it.status = "superseded" end
    end
    local title, summary = U.trim(args.title, 80), U.trim(args.summary, 600)
    local entry = {id = id, title = title, summary = summary, doc = clone(p.doc), hash16 = hash, draftRev = p.draftRev, rev = p.rev,
                   status = "pending", at = U.now(), by = ctx.caller == "lobby-prompt" and "prompt" or "external"}
    if CFG.get("aiApply") == "direct" then
      ST.doc()  -- what Undo goes back to, also when the panel was never opened
      local sok, rev, h2 = wum.rules.setDraft(clone(p.doc), {baseRev = p.draftRev})
      if not sok then
        if rev == "conflict" then
          return {ok = false, status = "conflict", draftRev = type(h2) == "table" and h2.rev or nil,
                  message = "The host changed the draft meanwhile. Discard the proposal and start again from the host's draft."}
        end
        return {ok = false, status = tostring(rev), message = why(rev, h2), problems = type(h2) == "table" and problemsOut(h2) or nil}
      end
      entry.status = "applied"
      setStatus("")  -- a "proposed" banner from an earlier confirm-mode proposal no longer applies
      list[#list + 1] = entry
      saveItems(list)
      AI.discardProposal()
      U.emit("ai.sent", entry)
      return {ok = true, status = "applied", id = id, draftRev = rev, hash16 = h2, published = wum.rules.isActive() and true or false,
              message = wum.rules.isActive() and "The host's draft was set and is published to the lobby."
                or "The host's draft was set. 'Use these rules' is off, so the lobby does not see it yet."}
    end
    list[#list + 1] = entry
    saveItems(list)
    setStatus("proposed")
    U.emit("ai.sent", entry)
    return {ok = true, status = "awaiting-host", id = id, hash16 = hash, message = "Waiting for the host to accept or reject it. Nothing has changed yet."}
  end)

  def("proposal_status", false, function(args)
    local list = items()
    local it
    if args.id then it = find(list, args.id) else it = list[#list] end
    if not it then return nil, args.id and ("no proposal " .. args.id) or "no proposal has been sent yet" end
    return {ok = true, id = it.id, status = it.status, title = it.title, note = it.note, hash16 = it.hash16}
  end)

  ---------------------------------------------------------------------------------------------------------------
  -- registration
  ---------------------------------------------------------------------------------------------------------------

  AI.handlers = handlers

  if wum.web and wum.web.tool then
    for name, fn in pairs(handlers) do
      -- a Lua error inside a tool is an error result for the model, never a strike that switches the tool off
      local safe = function(args, ctx)
        local r = table.pack(pcall(fn, args, ctx))
        if r[1] then return table.unpack(r, 2, r.n) end
        U.log("error", "tool", name, r[2])
        return nil, "internal error in " .. name .. ": " .. tostring(r[2])
      end
      local ok, err = pcall(wum.web.tool, name, safe)
      if not ok then U.log("warn", "tool", name, "not registered:", err) end
    end
  end
end
