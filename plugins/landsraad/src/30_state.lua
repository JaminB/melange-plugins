-- state: the rules document being edited (the mirror of the core draft), its undo stack of 50, change counting, the
-- re-base to another mode and the value texts the panel shows. Everything that reaches wum.rules goes through
-- here under pcall, so a missing or failing core call is a status line, never an error in a draw callback.
do
  local FORMAT = "melange-rules-1"
  local UNDO_MAX = 50

  local reg, modeIndex, fieldIndex, modIndex = nil, nil, nil, nil
  local doc, rev = nil, 0
  local undo, redo = {}, {}
  local version = nil              -- {mode, preset (an id, or false for the mode as it is)}: what the player chose for `doc`
  local kept = nil                 -- the same as stored, until the registry is there to read it with
  local byDoc = setmetatable({}, {__mode = "k"})     -- a document table -> its diff {list, n, ok}
  local weaponNames, weaponAt, weaponMode = nil, -1e9, nil

  ST.FORMAT, ST.UNDO_MAX = FORMAT, UNDO_MAX
  ST.status = nil                  -- {kind = "error" | "info", text, at}
  ST.preset = nil                  -- {slug, name}: the preset loaded last, what "Revert to preset" reloads

  local function rules(name, ...)
    local r = wum.rules
    local f = r and r[name]
    if type(f) ~= "function" then return false, "unavailable" end
    return pcall(f, ...)
  end
  ST.call = rules

  local function setStatus(kind, text)
    ST.status = text and {kind = kind, text = U.trim(text, 160), at = U.now()} or nil
  end
  ST.setStatus = setStatus

  ---------------------------------------------------------------- registry

  -- The player's words for the catalog's fields (the field names and the stored values stay the core's).
  local PLAIN = {RoundTime = "Round length", LandTime = "Retreat time", HotSeat = "Time between turns", DisplayTime = "Show the clock",
    HelpPanelDelay = "Weapon help appears after", SuddenDeath = "When time runs out", RandomCrateChancePerTurn = "Chance of a crate",
    HealthInCrates = "Health in a crate", WeaponChance = "Weapon crates", UtilityChance = "Tool crates", MysteryChance = "Surprise crates",
    HealthChance = "Health crates", ArtileryMode = "Worms can't walk", TeleportIn = "Place your own worms", WormSelect = "Pick which worm plays",
    FallDamage = "Falling hurts", Stockpiling = "Weapons carry over", AssistedShot = "Aiming help", AssistedShotLevel = "Aiming help",
    MineFactoryOn = "Mine factories", TelepadsOn = "Telepads", WindMaxStrength = "Strongest wind", Objects = "Mines and barrels"}
  ST.PLAIN = PLAIN

  function ST.registry()
    if reg then return reg end
    local ok, r = rules("registry")
    if not ok or type(r) ~= "table" or type(r.modes) ~= "table" then return nil end
    reg, modeIndex, fieldIndex, modIndex = r, {}, {}, {}
    for _, m in ipairs(r.modes) do modeIndex[m.id] = m end
    for _, f in ipairs(r.fields or {}) do
      f.label = PLAIN[f.name] or f.label
      fieldIndex[f.name] = f
    end
    for _, m in ipairs(r.mods or {}) do modIndex[m.id] = m end
    return reg
  end

  -- The registry is read again the next time it is asked for (a mod got enabled, the panel opened).
  function ST.refresh()
    reg, weaponNames = nil, nil
    return ST.registry()
  end

  function ST.modes()
    local r = ST.registry()
    return r and r.modes or {}
  end

  function ST.mode(id)
    ST.registry()
    return modeIndex and modeIndex[id] or nil
  end

  function ST.field(name)
    ST.registry()
    return fieldIndex and fieldIndex[name] or nil
  end

  function ST.setting(modId, key)
    ST.registry()
    local m = modIndex and modIndex[modId]
    for _, s in ipairs(m and m.match or {}) do
      if s.key == key then return s end
    end
    local mode = nil
    for _, md in ipairs(reg and reg.modes or {}) do
      if md.mod == modId then mode = md end
    end
    for _, s in ipairs(mode and mode.settings or {}) do
      if s.key == key then return s end
    end
    return nil
  end

  -- The weapon rows of the core for the viewed document's mode, read at most every 30 s: {list, byKey, byCell,
  -- clones, rows = n}. Empty tables when the API is not there yet. A cell has at most one base row; a clone names the
  -- row it shares (clones[cell] = {{title, name, base = row}...}).
  function ST.weaponRows()
    local d = ST.view()
    local modeId = d and d.mode or nil
    local now = U.now()
    if weaponNames and weaponMode == modeId and now - weaponAt <= 30000 then return weaponNames end
    local rows = {list = {}, byKey = {}, byCell = {}, clones = {}}
    weaponNames, weaponAt, weaponMode = rows, now, modeId
    local ok, list = false, nil
    if modeId then ok, list = rules("weapons", modeId) end
    if not (ok and type(list) == "table") then ok, list = rules("weapons") end
    if ok and type(list) == "table" then
      for _, w in ipairs(list) do
        if type(w) == "table" and w.key then
          rows.list[#rows.list + 1] = w
          rows.byKey[w.key] = w
          if type(w.cell) == "number" and not rows.byCell[w.cell] then rows.byCell[w.cell] = w end
        end
      end
      for _, w in ipairs(rows.list) do
        for _, c in ipairs(type(w.clones) == "table" and w.clones or {}) do
          if type(c) == "table" and type(c.cell) == "number" then
            local at = rows.clones[c.cell] or {}
            rows.clones[c.cell] = at
            at[#at + 1] = {title = c.title or c.name, name = c.name, base = w}
          end
        end
      end
    end
    return rows
  end

  function ST.weapon(key)
    return ST.weaponRows().byKey[key]
  end

  function ST.frontendMode()
    local ok, key = rules("frontendScheme")
    if ok and type(key) == "string" and key ~= "" then
      local id = "vanilla/" .. key
      if ST.mode(id) then return id end
    end
    for _, m in ipairs(ST.modes()) do
      if m.id == "vanilla/FE.Scheme.Standard" then return m.id end
    end
    local first = ST.modes()[1]
    return first and first.id or "vanilla/FE.Scheme.Standard"
  end

  ---------------------------------------------------------------- the document

  local function blank(modeId, name)
    return {format = FORMAT, mode = modeId, name = name}
  end

  ---------------------------------------------------------------- the version the player chose

  -- A changed value can hide which of a mode's versions a document started from, so the choice is kept beside the draft (in
  -- storage too: "draft.version"). Whatever did not come from this panel is still told by its values.

  local function goodVersion(v, d)
    local m = type(v) == "table" and type(d) == "table" and v.mode == d.mode and ST.mode(d.mode)
    if not m then return nil end
    if v.preset == false then return {mode = d.mode, preset = false} end
    for _, p in ipairs(m.presets or {}) do
      if p.id == v.preset then return {mode = d.mode, preset = p.id} end
    end
    return nil
  end

  local function setVersion(v)
    version, kept = v, nil
    pcall(wum.storage.set, "draft.version", v and {mode = v.mode, preset = v.preset} or nil)
  end

  -- For a document that came from elsewhere: what its values say, else (a value or two changed) what was known of it.
  local function readVersion(d, known)
    local p = ST.detectPreset(d)
    return p and {mode = d.mode, preset = p} or goodVersion(known, d)
  end

  local function ownVersion()
    if not version and kept and ST.registry() then version, kept = readVersion(doc, kept), nil end
    return version
  end

  function ST.version() return ownVersion() and U.copy(version) or {mode = ST.modeId(), preset = ST.versionPreset(ST.doc()) or false} end

  -- A short mark of what a table holds, the same for the same content. rulesOnly: without the document's name.
  function ST.digest(v, rulesOnly)
    local out = {}
    local function add(x, top)
      if type(x) == "table" then
        local keys = {}
        for k in pairs(x) do if not (top and k == "name") then keys[#keys + 1] = k end end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        out[#out + 1] = "{"
        for _, k in ipairs(keys) do
          out[#out + 1] = tostring(k) .. "="
          add(x[k])
        end
        out[#out + 1] = "}"
      elseif type(x) == "number" then out[#out + 1] = string.format("%.14g;", x)
      else out[#out + 1] = type(x):sub(1, 1) .. tostring(x) .. ";" end
    end
    add(v, rulesOnly)
    local text, h = table.concat(out), 0xCBF29CE484222325
    for i = 1, #text do h = (h ~ text:byte(i)) * 0x100000001B3 end
    return string.format("%016x", h)
  end

  -- The draft of the core when there is one, else a blank document on the style the vanilla menu has picked.
  function ST.load()
    local ok, d, r = rules("draft")
    if ok and type(d) == "table" then
      doc, rev = U.copy(d), U.num(r) or 0
    else
      doc, rev = blank(ST.frontendMode()), U.num(r) or 0
    end
    undo, redo = {}, {}
    local ok2, v = pcall(wum.storage.get, "draft.version")
    version, kept = nil, ok2 and v or nil
    return doc
  end

  function ST.doc()
    if not doc then ST.load() end
    return doc
  end

  function ST.rev() return rev end
  function ST.modeId() return ST.doc().mode end

  function ST.readonly()
    return LOBBY.isPeer()
  end

  -- The document the panel shows: the host's in a lobby we do not own, else ours.
  function ST.view()
    if LOBBY.isPeer() then return LOBBY.doc() end
    return ST.doc()
  end

  function ST.viewMode()
    local d = ST.view()
    return d and ST.mode(d.mode) or nil, d and d.mode
  end

  -- {list, count, ok} of the changes of a document from its mode's defaults (or from the document `from`).
  function ST.changes(d, from)
    d = d or ST.view()
    if type(d) ~= "table" then return {}, 0, true end
    local key = d
    local hit = not from and byDoc[key]
    if hit then return hit[1], hit[2], hit[3] end
    local ok, list, n
    if from then ok, list, n = rules("diff", from, d) else ok, list, n = rules("diff", d) end
    local good = ok and type(list) == "table"
    if not good then list, n = {}, 0 end
    n = U.num(n) or #list
    if not from then byDoc[key] = {list, n, good} end
    return list, n, good
  end

  local function problemText(problems)
    local p = type(problems) == "table" and problems[1]
    if type(p) == "table" then
      local msg = tostring(p.message or p.code or "invalid")
      -- the core's messages often start with the path already ("scheme.TurnTime outside 5000..300000")
      if type(p.path) ~= "string" or p.path == "" or msg:sub(1, #p.path) == p.path then return msg end
      return p.path .. ": " .. msg
    end
    return tostring(problems or "invalid")
  end
  ST.problemText = problemText

  -- Takes the core's draft as ours (it changed behind our back: the MCP, the AI route, a second Landsraad).
  -- true when it differed.
  function ST.sync()
    if LOBBY.isPeer() then return false end
    local ok, d, r = rules("draft")
    if not ok or type(d) ~= "table" then return false end
    r = U.num(r) or 0
    if r == rev and doc then return false end
    if doc then
      undo[#undo + 1] = {doc = doc, label = "external change", version = version}
      if #undo > UNDO_MAX then table.remove(undo, 1) end
      redo = {}
    end
    doc, rev = U.copy(d), r
    setVersion(readVersion(doc, ownVersion()))
    U.emit("state.changed", "external")
    return true
  end

  -- Writes a new document as the core draft. Returns true, or false and a reason ("readonly", "invalid", "conflict",
  -- "not-host", "error"); a status line says why.
  local function write(nd, useBase)
    local opts = (useBase and doc and rev > 0) and {baseRev = rev} or nil
    local ok, a, b, c = rules("setDraft", nd, opts)
    if not ok then
      setStatus("error", "The rules could not be saved: " .. tostring(a))
      return false, "error"
    end
    if a == true then
      rev = U.num(b) or rev + 1
      return true
    end
    if b == "conflict" then
      setStatus("error", "The match changed elsewhere at the same moment; your change was not made")
      ST.sync()
      return false, "conflict"
    elseif b == "invalid" then
      setStatus("error", problemText(c))
      return false, "invalid", c
    elseif b == "not-host" then
      setStatus("error", "Only the host can change the rules")
      return false, "not-host"
    end
    setStatus("error", "The rules were refused: " .. tostring(b))
    return false, "error"
  end

  -- Makes nd the working document (one undo step labelled `label`). Returns true, or false and a reason.
  -- mergeKey: commits with the same key within a second and a half of each other are one undo step (a stepper held
  -- down, a run of clicks on one field).
  -- people: how many people were in the line-up before this change, when the change moves that too (it is this machine's and
  -- not in the document): Undo puts it back with the document, and their names with it.
  -- from: the version nd was made from, {mode, preset}; {} for a document from elsewhere, nil for an edit of the one there is.
  function ST.commit(nd, label, mergeKey, people, from)
    if ST.readonly() then return false, "readonly" end
    ST.doc()
    local now = from == nil and goodVersion(ownVersion() or {mode = doc.mode, preset = ST.detectPreset(doc) or false}, nd)
      or goodVersion(from, nd) or {mode = nd.mode, preset = ST.detectPreset(nd) or false}
    local ok, why, problems = write(nd, true)
    if not ok then return false, why, problems end
    local top, t = undo[#undo], U.now()
    if mergeKey and top and top.key == mergeKey and t - top.at < 1500 then
      top.at = t
    else
      undo[#undo + 1] = {doc = doc, label = label or "change", key = mergeKey, at = t, version = version,
        names = people and ST.ROSTER and U.copy(ST.ROSTER.names()) or nil,
        people = people or (ST.ROSTER and ST.ROSTER.offlineHumans())}
    end
    if #undo > UNDO_MAX then table.remove(undo, 1) end
    redo = {}
    doc = U.copy(nd)
    setVersion(now)
    setStatus(nil, nil)
    U.emit("state.changed", "commit", label)
    return true
  end

  -- Writes nd as the draft with no undo step of its own and no merge: a correction the panel makes by itself (the
  -- `slots` of the teams when the lobby's team count changes). Undo still goes back to the step before. The core
  -- publishes it like any edit, so the peers ack it again. Returns true, or false and a reason.
  function ST.amend(nd, label)
    if ST.readonly() then return false, "readonly" end
    ST.doc()
    local before = rev
    local ok, why, problems = write(nd, true)
    if not ok then return false, why, problems end
    doc = U.copy(nd)
    U.emit("state.changed", "amend", label, before)
    return true
  end

  function ST.undoDepth() return #undo end
  function ST.redoDepth() return #redo end
  function ST.undoLabel() return undo[#undo] and undo[#undo].label or nil end

  local function step(from, to)
    if ST.readonly() then return false end
    local e = table.remove(from)
    if not e then return false end
    local ok = write(e.doc, false)
    if not ok then
      from[#from + 1] = e
      return false
    end
    if undo[#undo] then undo[#undo].key = nil end
    to[#to + 1] = {doc = doc, label = e.label, people = ST.ROSTER and ST.ROSTER.offlineHumans(), version = version,
      names = e.names and U.copy(ST.ROSTER.names()) or nil}
    if #to > UNDO_MAX then table.remove(to, 1) end
    doc = U.copy(e.doc)
    setVersion(e.version)
    if e.people and ST.ROSTER then ST.ROSTER.keepHumans(e.people) end
    if e.names and ST.ROSTER then ST.ROSTER.setNames(e.names) end
    U.emit("state.changed", "undo", e.label)
    return true, e.label
  end

  function ST.undo() return step(undo, redo) end
  function ST.redo() return step(redo, undo) end

  ---------------------------------------------------------------- modes and presets

  -- The worms-per-team member is not the mode's: a new blank document on another mode keeps the working one's.
  local function carryTeams(nd)
    if doc and type(doc.teams) == "table" then nd.teams = U.copy(doc.teams) end
    return nd
  end

  -- Removes the value a problem path names ("weapons.Bazooka.ammo") and the tables it leaves empty. false when the
  -- path is not an override (the mode itself, say).
  local function prune(d, path)
    if type(path) ~= "string" then return false end
    local keys = {}
    for k in path:gmatch("[^%.]+") do keys[#keys + 1] = k end
    if keys[1] == "teams" and type(d.teams) == "table" then
      -- a teams problem ("teams.worms[2]", "teams.spawns") drops that member; the member itself when nothing is named
      local k = keys[2] and keys[2]:gsub("%[%d+%]$", "") or nil
      if k and d.teams[k] == nil then return false end
      if k then d.teams[k] = nil else d.teams = nil end
      if d.teams and next(d.teams) == nil then d.teams = nil end
      return true
    end
    if #keys < 2 or (keys[1] ~= "scheme" and keys[1] ~= "weapons" and keys[1] ~= "mods") then return false end
    local chain, t = {d}, d
    for i = 1, #keys - 1 do
      t = type(t) == "table" and t[keys[i]] or nil
      if type(t) ~= "table" then return false end
      chain[#chain + 1] = t
    end
    if chain[#chain][keys[#keys]] == nil then return false end
    chain[#chain][keys[#keys]] = nil
    for i = #chain, 2, -1 do
      if next(chain[i]) == nil then chain[i - 1][keys[i - 1]] = nil else break end
    end
    return true
  end

  -- The values a version's built-in preset adds to its mode, as {scheme = ..., mods = ...} (either may be missing). A key
  -- that is not one of the mod's settings but is a scheme field goes under scheme (spice.md); a value that is the setting's
  -- default anyway is left out.
  local function presetParts(m, p)
    local out = {}
    for k, v in pairs(p and type(p.values) == "table" and p.values or {}) do
      local s = m.mod and ST.setting(m.mod, k)
      if not s and ST.field(k) then
        out.scheme = out.scheme or {}
        out.scheme[k] = U.copy(v)
      elseif m.mod and not (s and s.default == v) then
        out.mods = out.mods or {[m.mod] = {}}
        out.mods[m.mod][k] = U.copy(v)
      end
    end
    return out
  end

  local function presetOf(m, id)
    for _, p in ipairs(id and m and m.presets or {}) do
      if p.id == id then return p end
    end
    return nil
  end

  -- fn(table, key, value, path) for every value of parts, with the matching table of d (made when `make`).
  local function eachPart(d, parts, make, fn)
    local function at(t, k)
      if type(t[k]) ~= "table" then
        if not make then return nil end
        t[k] = {}
      end
      return t[k]
    end
    for k, v in pairs(parts.scheme or {}) do
      local t = at(d, "scheme")
      fn(t, k, v, "scheme." .. k)
    end
    for mod, vals in pairs(parts.mods or {}) do
      local ms = at(d, "mods")
      local t = ms and at(ms, mod)
      for k, v in pairs(vals) do fn(t, k, v, "mods." .. mod .. "." .. k) end
    end
  end

  local function dropEmpty(d)
    for mod, t in pairs(type(d.mods) == "table" and d.mods or {}) do
      if next(t) == nil then d.mods[mod] = nil end
    end
    if d.mods and next(d.mods) == nil then d.mods = nil end
    if d.scheme and next(d.scheme) == nil then d.scheme = nil end
    return d
  end

  -- The id of the mode's built-in preset a document plays (the one with the most values, all of them in the document), or
  -- nil for the mode as it is. Read from the document itself, which is all there is to go by for the host's rules, a saved
  -- match or one from a friend.
  function ST.detectPreset(d)
    local m = type(d) == "table" and ST.mode(d.mode)
    local best, most = nil, 0
    for _, p in ipairs(m and m.presets or {}) do
      local n, all = 0, true
      eachPart(d, presetParts(m, p), false, function(t, k, v)
        n = n + 1
        all = all and t ~= nil and t[k] == v
      end)
      if all and n > most then best, most = p.id, n end
    end
    return best
  end

  -- The same for any document; the player's own plays the version they chose, whatever they changed in it since.
  function ST.versionPreset(d)
    local v = type(d) == "table" and d == doc and ownVersion()
    if v and v.mode == d.mode then return v.preset or nil end
    return ST.detectPreset(d)
  end

  -- A clean document on a mode, or on one of its presets.
  function ST.versionDoc(id, presetId)
    local m = ST.mode(id)
    local nd = blank(id)
    if m then
      eachPart(nd, presetParts(m, presetOf(m, presetId)), true, function(t, k, v) t[k] = U.copy(v) end)
    end
    return nd
  end

  -- true when the preset changes nothing: it is the mode's own values under another name.
  function ST.presetIsOriginal(m, p) return next(presetParts(m, p)) == nil end

  -- What the player changed in the match itself: rules, weapons and match settings against the version it started from. Who
  -- plays is not counted: the line-up shows that. {list, n}, cached per document.
  local ruleChangesBy = setmetatable({}, {__mode = "k"})
  function ST.ruleChanges(d)
    d = d or ST.view()
    if type(d) ~= "table" then return {}, 0 end
    local hit = ruleChangesBy[d]
    if hit then return hit, #hit end
    local pid = ST.versionPreset(d)
    local list, _, good = ST.changes(d, pid and ST.versionDoc(d.mode, pid) or nil)
    hit = {}
    for _, c in ipairs(list) do
      if c.kind ~= "teams" and c.kind ~= "mode" then hit[#hit + 1] = c end
    end
    if good then ruleChangesBy[d] = hit end
    return hit, #hit
  end

  -- Puts one changed value back to the version's own.
  function ST.putBack(c)
    if ST.readonly() or type(c) ~= "table" or type(c.path) ~= "string" then return false end
    local nd = U.copy(ST.doc())
    prune(nd, c.path)
    eachPart(nd, presetParts(ST.mode(nd.mode) or {}, presetOf(ST.mode(nd.mode), ST.versionPreset(ST.doc()))), true, function(t, k, v, path)
      if path == c.path and t[k] == nil then t[k] = U.copy(v) end
    end)
    return ST.commit(dropEmpty(nd), "put back " .. ST.labelText(c))
  end

  -- Re-bases the draft on another mode (and one of its presets). how = "keep": the player's changes stay on top of the new
  -- one, minus what the new mode refuses (locked fields, a mod that is not there): returns true, dropped. how = "reset": a
  -- clean document on the new mode: true, 0.
  function ST.rebase(id, how, presetId)
    if ST.readonly() then return false, "readonly" end
    local m = ST.mode(id)
    if not m then return false, "unknown-mode" end
    local cur = ST.doc()
    local preset = presetOf(m, presetId)
    local nd
    if how == "keep" then
      nd = U.copy(cur)
      -- the old version's own values are not the player's changes
      local was = ST.mode(cur.mode)
      if was then
        eachPart(nd, presetParts(was, presetOf(was, ST.versionPreset(cur))), false, function(t, k, v)
          if t and t[k] == v then t[k] = nil end
        end)
        dropEmpty(nd)
      end
      nd.mode = id
      local dropped = 0
      for _ = 1, 4 do
        local ok, valid, problems = rules("validate", nd)
        if not ok or valid == true then break end
        local did = false
        for _, p in ipairs(type(problems) == "table" and problems or {}) do
          if prune(nd, p.path) then
            dropped = dropped + 1
            did = true
          end
        end
        if not did then break end
      end
      eachPart(nd, presetParts(m, preset), true, function(t, k, v)
        if t[k] == nil then t[k] = U.copy(v) end
      end)
      dropEmpty(nd)
      local ok, why = ST.commit(nd, "mode", nil, nil, {mode = id, preset = preset and preset.id or false})
      if not ok then return false, why end
      return true, dropped
    end
    nd = carryTeams(ST.versionDoc(id, presetId))
    local ok, why = ST.commit(nd, "mode", nil, nil, {mode = id, preset = preset and preset.id or false})
    ST.preset = nil
    if not ok then return false, why end
    return true, 0
  end

  -- A match was picked: a clean draft re-bases at once; one with changes asks first (SHELL shows the question).
  -- Returns "same", "ask", "done" or false.
  function ST.pickMode(id, presetId)
    if ST.readonly() then return false end
    if id == ST.modeId() and ST.versionPreset(ST.doc()) == presetId then
      ST.setActive(true)   -- choosing the match that is there already: it is played
      return "same"
    end
    local _, n = ST.ruleChanges(ST.doc())
    if n > 0 then
      SHELL.askRebase(id, n, presetId)
      return "ask"
    end
    local ok = ST.rebase(id, "reset", presetId)
    return ok and "done" or false
  end

  function ST.resetToMode()
    if ST.readonly() then return false end
    local ok = ST.commit(carryTeams(ST.versionDoc(ST.modeId(), ST.versionPreset(ST.doc()))), "reset")
    if ok then ST.preset = nil end
    return ok
  end

  -- The built-in presets of the current mode ({id, label, values}) and the player's preset files.
  function ST.builtinPresets()
    local m = ST.mode(ST.modeId())
    return m and m.presets or {}
  end

  function ST.userPresets()
    local p = wum.rules and wum.rules.presets
    if type(p) ~= "table" or type(p.list) ~= "function" then return {} end
    local ok2, l = pcall(p.list)
    return ok2 and type(l) == "table" and l or {}
  end

  function ST.loadBuiltin(presetId)
    local m = ST.mode(ST.modeId())
    for _, p in ipairs(m and m.presets or {}) do
      if p.id == presetId then
        local nd = carryTeams(ST.versionDoc(m.id, p.id))
        nd.name = p.label
        local ok = ST.commit(nd, "preset", nil, nil, {mode = m.id, preset = p.id})
        if ok then ST.preset = {builtin = p.id, name = p.label} end
        return ok
      end
    end
    return false
  end

  function ST.loadPreset(slug)
    local p = wum.rules and wum.rules.presets
    if type(p) ~= "table" or type(p.load) ~= "function" then return false, "unavailable" end
    local ok, d, name = pcall(p.load, slug)
    if not ok or type(d) ~= "table" then
      setStatus("error", "The saved match could not be opened" .. ((ok and name) and (": " .. problemText(name)) or ""))
      return false, "not-loaded"
    end
    local file = U.copy(d)
    d.name = d.name or (type(name) == "string" and name) or slug
    -- A match saved with its players brings exactly those. One without (or from an older Landsraad) holds only rules: whoever is
    -- in the line-up stays there; so do they in a lobby.
    if ST.PLAY.savedPeople(slug, d) and not LOBBY.inLobby() then
      d.teams = type(d.teams) == "table" and d.teams or nil
    elseif type(d.teams) ~= "table" then
      carryTeams(d)
    elseif not d.teams.ai and doc and type(doc.teams) == "table" then
      for _, k in ipairs{"ai", "sides", "max", "takeover"} do
        if d.teams[k] == nil then d.teams[k] = U.copy(doc.teams[k]) end
      end
    end
    local with = ST.PLAY.savedPeople(slug, file)
    local done, why = ST.commit(d, "saved preset", nil, ST.ROSTER.offlineHumans(), with and with.version or {})
    if done then ST.preset = {slug = slug, name = d.name} end
    return done, why, file
  end

  -- Reloads the preset loaded last.
  function ST.revertPreset()
    local pr = ST.preset
    if not pr then return false end
    if pr.slug then return ST.loadPreset(pr.slug) end
    return ST.loadBuiltin(pr.builtin)
  end

  -- Whether the next match is this one (on) or the normal game (off): Melange's switch, which is off at every start of the
  -- game. 89_play remembers the choice. The first time it goes on the working document becomes the draft.
  function ST.setActive(on)
    if ST.readonly() then return false end
    if on then
      local ok, d = rules("draft")
      if not (ok and type(d) == "table") then write(ST.doc(), false) end
    end
    local ok = rules("active", on and true or false)
    if ok then U.emit("state.active", on and true or false) end
    return ok
  end

  function ST.isActive()
    local ok, on = rules("isActive")
    return ok and on == true
  end

  ---------------------------------------------------------------- value texts

  local function seconds(ms)
    if ms < 0 then return "Inf" end
    local sec = ms / 1000
    if sec < 60 then
      if sec == math.floor(sec) then return string.format("%d s", sec) end
      return string.format("%.1f s", sec)
    end
    sec = math.floor(sec + 0.5)
    return string.format("%d:%02d", sec // 60, sec % 60)
  end
  ST.seconds = seconds

  local function unitText(v, unit)
    if type(v) ~= "number" then return tostring(v) end
    if unit == "ms" then return seconds(v) end
    if unit == "hp" then return string.format("%d hp", v) end
    if unit == "s" then return v < 0 and "Random" or string.format("%d s", v) end
    if unit == "permille" then return string.format("%g%%", v / 10) end
    if unit == "percent" then return string.format("%g%%", v) end
    return tostring(v)
  end

  -- A weapon's Delay is the number of its own team's turns it stays greyed: usable from turn Delay + 1.
  function ST.delayText(v)
    if type(v) ~= "number" or v <= 0 then return "Now" end
    return "Turn " .. (v + 1)
  end

  function ST.valueText(c, v)
    if c.kind == "teams" then
      if ST.ROSTER and ST.ROSTER.changeLabel(c.key) then return ST.ROSTER.changeValue(c.key, v) end
      if c.key == "spawns" then return v == "safe" and "On" or "Off" end
      if c.key == "slots" then return v == 32 and "32" or "16" end
      return type(v) == "number" and tostring(v) or "lobby"
    end
    if v == nil then return "-" end
    if type(v) == "boolean" then return v and "On" or "Off" end
    if c.kind == "mode" then
      local m = ST.mode(v)
      return m and m.title or tostring(v)
    elseif c.kind == "weapon" then
      if c.field == "ammo" then return v < 0 and "Inf" or (v == 0 and "Off" or tostring(v)) end
      if c.field == "delay" then return ST.delayText(v) end
      return tostring(v)
    elseif c.kind == "scheme" then
      local f = ST.field(c.key)
      -- an enum shows its option's label ("Raise water"), not the number or key behind it
      for _, o in ipairs(f and type(f.options) == "table" and f.options or {}) do
        if type(o) == "table" and (o.value == v or (o.key ~= nil and o.key == v)) and o.label and o.label ~= "" then
          return tostring(o.label)
        end
      end
      return unitText(v, f and f.unit)
    elseif c.kind == "setting" then
      local s = ST.setting(c.mod, c.key)
      -- labels is an array parallel to options (spice.json), not a map keyed by the option
      if s and type(s.labels) == "table" and type(s.options) == "table" and type(v) == "string" then
        for i, o in ipairs(s.options) do
          if o == v and s.labels[i] then return tostring(s.labels[i]) end
        end
      end
      return unitText(v, s and s.unit)
    end
    return tostring(v)
  end

  -- The name of a change: "Turn time", "Bazooka ammo", "Rounds to win".
  function ST.labelText(c)
    if c.kind == "mode" then return "Match" end
    if c.kind == "scheme" then
      local f = ST.field(c.key)
      return f and f.label or tostring(c.key)
    elseif c.kind == "weapon" then
      local w = ST.weapon(c.key)
      local n = w and w.name or tostring(c.key)
      return c.field and (n .. " " .. c.field) or n
    elseif c.kind == "setting" then
      local s = ST.setting(c.mod, c.key)
      return s and s.label or tostring(c.key)
    elseif c.kind == "teams" then
      if c.key == "slots" then return "Worm limit" end
      local roster = ST.ROSTER and ST.ROSTER.changeLabel(c.key)
      if roster then return roster end
      local n = tostring(c.key):match("^worms%.(%d)$")
      return n and ("Team " .. n .. " worms") or "Safe spawns"
    end
    return tostring(c.key)
  end

  -- "TurnTime 30 s" (short, for toasts) and the two texts of a row.
  function ST.changeText(c)
    return ST.labelText(c) .. " " .. ST.valueText(c, c.to)
  end

  function ST.rowTexts(c)
    return ST.labelText(c), ST.valueText(c, c.from) .. " -> " .. ST.valueText(c, c.to)
  end

  -- The tab a kind of change is shown on.

  -- Keep the status line from outliving its news.
  function ST.statusLine()
    local s = ST.status
    if s and U.now() - s.at > 8000 then
      ST.status = nil
      s = nil
    end
    return s
  end
end
