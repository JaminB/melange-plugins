-- AI tools (src/72_ai_tools.lua, mod/mcp/*): manifest rules, the tools through wum.web.tool, the proposal model (RFC 6902
-- patch, baseRev conflicts, atomicity), gating (host only), propose / accept / reject, the feed ring and the example
-- prompt "melee only for 3 turns, airstrikes from turn 4, 50 hp".
local MW = require("mock_wum")
local F = require("ai_fakes")

local fails = 0
local function check(cond, what)
  if not cond then
    fails = fails + 1
    io.stderr:write("  FAIL: " .. what .. "\n")
  end
end

local function slurp(path)
  local f = assert(io.open(path, "rb"))
  local t = f:read("a")
  f:close()
  return t
end

local manifest = assert(F.decode(slurp("mod/mcp/tools.json")))

local function load(opts)
  local wum, mock = MW.new()
  wum._landsraadTest = {}
  local S = F.install(wum, opts)
  for _, t in ipairs(manifest.tools) do S.declared[t.name] = true end
  local _, ok, err = MW.load("mod/client/init.lua", wum)
  check(ok, "init.lua runs: " .. tostring(err))
  local ns = wum._landsraadTest.ns
  local function call(name, args, ctx)
    local fn = S.tools[name]
    assert(fn, "tool not bound: " .. name)
    return fn(args or {}, ctx or {client = "mcp", caller = "external"})
  end
  return wum, mock, ns, S, call
end

-- The example prompt as a JSON Patch: melee only for 3 turns, airstrikes from turn 4, 50 hp.
local function examplePatch()
  return {
    {op = "add", path = "/scheme", value = {}},
    {op = "add", path = "/scheme/WormHealth", value = 50},
    {op = "add", path = "/weapons", value = {}},
    {op = "add", path = "/weapons/*", value = {delay = 3}},
    {op = "add", path = "/weapons/BaseballBat", value = {delay = 0}},
    {op = "add", path = "/weapons/FirePunch", value = {delay = 0}},
    {op = "add", path = "/weapons/Prod", value = {delay = 0}},
    {op = "add", path = "/weapons/Airstrike", value = {delay = 3}},
    {op = "add", path = "/weapons/SuperAirstrike", value = {delay = 3}},
  }
end

-- 1. the manifest: names, limits, the schema subset, and what init.lua binds
do
  local SUBSET = {type = 1, properties = 1, required = 1, enum = 1, const = 1, minimum = 1, maximum = 1, minLength = 1, maxLength = 1,
    minItems = 1, maxItems = 1, items = 1, additionalProperties = 1, oneOf = 1, description = 1, title = 1, default = 1,
    examples = 1, ["$comment"] = 1, ["$schema"] = 1}
  local function subset(s, path)
    if type(s) ~= "table" then return end
    for k, v in pairs(s) do
      if k == "properties" then
        for pk, pv in pairs(v) do subset(pv, path .. "." .. pk) end
      elseif k == "items" or k == "additionalProperties" then
        subset(v, path .. "." .. k)
      else
        check(SUBSET[k], "schema keyword '" .. k .. "' at " .. path .. " is outside the core subset")
      end
    end
  end
  check(manifest.format == "melange-mcp-tools-1", "manifest format")
  check(#manifest.tools <= 64, "at most 64 tools")
  local names = {}
  local mutating = {}
  for _, t in ipairs(manifest.tools) do
    check(t.name:match("^[a-z][a-z0-9_]*$") and #t.name <= 41, "tool name rule: " .. t.name)
    check(not names[t.name], "duplicate tool " .. t.name)
    names[t.name] = true
    check(#("landsraad_" .. t.name) <= 64, "MCP name length " .. t.name)
    check(type(t.description) == "string" and #t.description > 0 and #t.description <= 2048, "description size " .. t.name)
    check(#(t.title or "") <= 80, "title size " .. t.name)
    check(t.inputSchema and t.inputSchema.type == "object", "inputSchema object " .. t.name)
    check(#slurp("mod/mcp/tools.json") < 1048576, "tools.json under 1 MB")
    subset(t.inputSchema, t.name)
    if t.mutating then
      mutating[t.name] = true
      local p = {}
      for _, ph in ipairs(t.phases or {}) do p[ph] = true end
      check(p.menu and p.lobby and not p.match, t.name .. " is limited to the menu and lobby phases")
    end
    check(not t.destructive or t.mutating, "destructive needs mutating " .. t.name)
  end
  check(#slurp("mod/mcp/instructions.md") <= 4096, "instructions at most 4 KB")
  local spice = slurp("mod/spice.json")
  check(spice:find('"tools": "mcp/tools.json"', 1, true) and spice:find('"instructions": "mcp/instructions.md"', 1, true),
    "spice.json has the mcp block")

  local _, _, ns, S = load()
  for name in pairs(names) do check(S.tools[name], "bound by init.lua: " .. name) end
  for name in pairs(S.tools) do check(names[name], "declared in tools.json: " .. name) end
  for _, want in ipairs{"overview", "get_schema", "list_catalog", "get_rules", "validate", "diff", "explain", "presets_list",
    "proposal_patch", "proposal_set", "proposal_discard", "preset_save", "preset_load", "preset_delete", "propose", "proposal_status"} do
    check(names[want], "MASTER 2.4 tool present: " .. want)
  end
end

-- 1b. the roster tools on a core without AI teams: readable, and a set is refused without touching the proposal
do
  local _, _, ns, S, call = load()
  local g = call("roster_get")
  check(g.ok and g.available == false and #g.mentats == 0 and g.rev == 0, "roster_get without AI teams")
  local r = call("roster_set", {baseRev = 0, mentats = {{level = 3}}})
  check(r.ok == false and r.status == "roster" and call("get_rules", {which = "proposal"}).rev == 0, "roster_set is refused")
  check(call("roster_set", {baseRev = 5}).status == "conflict", "roster_set checks baseRev")
end

-- 2. the example prompt: build, validate, diff, explain
do
  local _, _, ns, S, call = load()
  local g = call("get_rules", {which = "proposal"})
  check(g.ok and g.rev == 0 and g.exists == false and g.doc.mode == "vanilla/FE.Scheme.Standard", "empty proposal starts at rev 0 on the default mode")
  local r = call("proposal_patch", {baseRev = 0, ops = examplePatch()})
  check(r.ok and r.rev == 1 and r.hash16, "the example patch applies: " .. tostring(r.status) .. " " .. tostring(r.message))
  check(r.changeCount == 7 and #r.changes == 7, "changes counted vs defaults: " .. tostring(r.changeCount))
  local doc = call("get_rules", {which = "proposal"}).doc
  check(doc.scheme.WormHealth == 50 and doc.weapons["*"].delay == 3 and doc.weapons.BaseballBat.delay == 0, "the document holds the example")
  local v = call("validate")
  check(v.ok and #v.problems == 0 and v.hash16 == r.hash16, "validate is ok with the same hash")
  check(#v.warnings == 0, "melee usable on turn 1: no warning")
  local d = call("diff")
  check(d.ok and d.count == 7 and d.from == "defaults" and d.to == "proposal", "diff lists the changes vs the defaults")
  local sawHp
  for _, c in ipairs(d.changes) do if c.path == "scheme.WormHealth" and c.to == 50 then sawHp = true end end
  check(sawHp, "diff names WormHealth 50")
  local e = call("explain")
  check(e.ok and e.text:find("Mode: vanilla/FE.Scheme.Standard", 1, true) and e.text:find("scheme.WormHealth = 50", 1, true), "explain reads correctly")
  -- the overview sees it
  local o = call("overview")
  check(o.proposal.exists and o.proposal.rev == 1 and o.isHost and o.phase == "menu" and o.aiApply == "confirm", "overview shows the proposal")
  check(S.status == nil, "no lobby status for a patch")
end

-- 3. patch semantics: baseRev, atomicity, test, escapes, arrays, bad ops
do
  local _, _, ns, S, call = load()
  local r = call("proposal_patch", {baseRev = 0, ops = {{op = "add", path = "/scheme", value = {WormHealth = 100}}}})
  check(r.ok and r.rev == 1, "first patch")
  local stale = call("proposal_patch", {baseRev = 0, ops = {{op = "replace", path = "/scheme/WormHealth", value = 7}}})
  check(not stale.ok and stale.status == "conflict" and stale.rev == 1, "a stale baseRev is a conflict with the current rev")
  check(call("get_rules", {which = "proposal"}).doc.scheme.WormHealth == 100, "a conflict changes nothing")

  -- atomic: the second op fails, the first must not stick
  local bad = call("proposal_patch", {baseRev = 1, ops = {
    {op = "replace", path = "/scheme/WormHealth", value = 7},
    {op = "remove", path = "/scheme/Missing"}}})
  check(not bad.ok and bad.status == "patch-failed" and bad.errors[1].op == 2, "the failing op is named: " .. tostring(bad.message))
  check(call("get_rules", {which = "proposal"}).doc.scheme.WormHealth == 100 and call("get_rules", {which = "proposal"}).rev == 1, "a failed patch is atomic")

  -- test op
  local t1 = call("proposal_patch", {baseRev = 1, ops = {{op = "test", path = "/scheme/WormHealth", value = 100}, {op = "replace", path = "/scheme/WormHealth", value = 80}}})
  check(t1.ok and t1.rev == 2, "test then replace")
  local t2 = call("proposal_patch", {baseRev = 2, ops = {{op = "test", path = "/scheme/WormHealth", value = 1}, {op = "replace", path = "/scheme/WormHealth", value = 5}}})
  check(not t2.ok and t2.status == "patch-failed" and t2.errors[1].op == 1, "a failed test stops the patch")
  check(call("get_rules", {which = "proposal"}).doc.scheme.WormHealth == 80, "failed test: unchanged")

  -- invalid result: nothing stored
  local inv = call("proposal_patch", {baseRev = 2, ops = {{op = "add", path = "/scheme/WormHealth", value = 5000}}})
  check(not inv.ok and inv.status == "invalid" and inv.problems[1].code == "range", "an invalid result is refused with the problems")
  check(call("get_rules", {which = "proposal"}).rev == 2, "invalid: revision unchanged")
  local unk = call("proposal_patch", {baseRev = 2, ops = {{op = "add", path = "/weapons", value = {Bogus = {ammo = 1}}}}})
  check(not unk.ok and unk.status == "invalid", "unknown weapon refused")

  -- '/' in a key (~1) and '~' (~0)
  local doc = ns.AI.patch({a = {}}, {{op = "add", path = "/a/x~1y", value = 1}, {op = "add", path = "/a/t~0u", value = 2}})
  check(doc and doc.a["x/y"] == 1 and doc.a["t~u"] == 2, "pointer escapes ~1 and ~0")
  check(ns.AI.patch({}, {{op = "add", path = "/a/b", value = 1}}) == nil, "add under a missing parent fails")
  check(ns.AI.patch({}, {{op = "add", path = "a", value = 1}}) == nil, "a pointer needs a leading slash")
  check(ns.AI.patch({}, {{op = "add", path = "/a~2", value = 1}}) == nil, "a bad ~ escape fails")
  check(ns.AI.patch({}, {{op = "add", path = "/a"}}) == nil, "add needs a value")
  check(ns.AI.patch({}, {{op = "move", path = "/a", value = 1}}) == nil, "move is not supported")
  check(ns.AI.patch({a = 1}, {{op = "remove", path = "/a"}}).a == nil, "remove")
  -- a false value is a value: it must not delete the key
  check(ns.AI.patch({m = {h = true}}, {{op = "replace", path = "/m/h", value = false}}).m.h == false, "replace with false")
  check(ns.AI.patch({m = {}}, {{op = "add", path = "/m/h", value = false}}).m.h == false, "add false")
  check(ns.AI.patch({}, {{op = "remove", path = ""}}) == nil, "the whole document cannot be removed")
  local null = F.json.null
  check(ns.AI.patch({a = null}, {{op = "test", path = "/a", value = null}}) ~= nil, "test against null")
  -- arrays
  local a = ns.AI.patch({l = F.json.array{1, 2, 3}}, {{op = "add", path = "/l/1", value = 9}, {op = "add", path = "/l/-", value = 7},
    {op = "remove", path = "/l/0"}, {op = "replace", path = "/l/1", value = 8}})
  check(a and a.l[1] == 9 or (a and a.l[1] == 9), "array ops")
  check(a and #a.l == 4 and a.l[1] == 9 and a.l[2] == 8 and a.l[3] == 3 and a.l[4] == 7, "array result: " .. (a and F.json.encode(a.l) or "nil"))
  check(ns.AI.patch({l = F.json.array{1}}, {{op = "add", path = "/l/5", value = 1}}) == nil, "array index out of range")
  check(ns.AI.patch({l = F.json.array{1}}, {{op = "add", path = "/l/01", value = 1}}) == nil, "leading zero is not an index")
  -- an empty object is not an array
  check(ns.AI.patch({o = {}}, {{op = "add", path = "/o/k", value = 1}}).o.k == 1, "empty object takes a key")
  -- the input is never modified
  local src = {a = {b = 1}}
  ns.AI.patch(src, {{op = "replace", path = "/a/b", value = 2}})
  check(src.a.b == 1, "patch leaves its input alone")
end

-- 4. size limit
do
  local _, _, ns, S, call = load()
  local big = string.rep("x", 70000)
  local r = call("proposal_set", {doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard", note = big}})
  check(not r.ok and r.status == "too-large", "over 64 KB is refused: " .. tostring(r.status))
  local ok = call("proposal_set", {doc = {format = "melange-rules-1", mode = "sandtide/sandworms"}, note = "n"})
  check(ok.ok and ok.rev == 1, "proposal_set stores a valid document")
  local c = call("proposal_set", {doc = {format = "melange-rules-1", mode = "sandtide/sandworms"}, baseRev = 0})
  check(c.status == "conflict", "proposal_set honours baseRev")
  local bad = call("proposal_set", {doc = {format = "melange-rules-1", mode = "nope"}})
  check(bad.status == "invalid", "proposal_set refuses an invalid document")
  local d = call("proposal_discard")
  check(d.ok and d.discarded and call("get_rules", {which = "proposal"}).exists == false, "discard")
  check(call("proposal_discard").discarded == false, "discard with nothing to discard")
end

-- 5. warning: no weapon usable on turn 1
do
  local _, _, ns, S, call = load()
  local r = call("validate", {doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard", weapons = {["*"] = {delay = 2}}}})
  check(r.ok and #r.warnings == 1 and r.warnings[1]:find("turn 1", 1, true), "warns when nothing is usable on turn 1")
  local r2 = call("validate", {doc = {format = "melange-rules-1", mode = "x"}})
  check(r2.ok == false and r2.problems[1].code == "unknown_mode", "validate reports problems")
end

-- 6. gating: guests get not-host from every mutating tool, read tools work, offline works
do
  local _, _, ns, S, call = load()
  S.lobby = {inLobby = true, owner = false, mode = "vanilla/FE.Scheme.Standard", hash16 = "abcd", doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard"},
    members = {{name = "A", owner = true, ack = "ok"}, {name = "B", self = true, ack = "ok"}}}
  for _, t in ipairs(manifest.tools) do
    if t.mutating then
      local r = call(t.name, {baseRev = 0, ops = {{op = "add", path = "/note", value = "x"}}, doc = {}, title = "t", summary = "s", id = "x"})
      check(r.ok == false and r.status == "not-host", t.name .. " returns not-host for a guest")
    end
  end
  check(S.status == nil and S.draft == nil, "a guest changes nothing")
  local o = call("overview")
  check(o.phase == "lobby" and o.isHost == false and #o.members == 2 and o.lobbyRules.hash16 == "abcd", "overview works for a guest")
  check(call("get_rules", {which = "lobby"}).exists and call("get_rules", {which = "lobby"}).doc.mode, "get_rules lobby works for a guest")
  check(call("validate").ok, "validate works for a guest")
  local d = call("diff")
  check(d.ok and d.from == "lobby", "diff defaults to the lobby rules in a lobby")
  -- the host in the same lobby
  S.lobby.owner = true
  local r = call("proposal_patch", {baseRev = 0, ops = {{op = "add", path = "/scheme", value = {WormHealth = 60}}}})
  check(r.ok, "the host can edit")
end

-- 7. propose: confirm (default) and direct, accept, reject, supersede, status
do
  local _, _, ns, S, call = load()
  S.lobby = {inLobby = true, owner = true, doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard"}}
  local np = call("propose", {title = "t", summary = "s"})
  check(np.ok == false and np.status == "no-proposal", "propose needs a proposal")
  check(call("proposal_patch", {baseRev = 0, ops = examplePatch()}).ok, "build")
  local p = call("propose", {title = "Melee start", summary = "Melee only for 3 turns."})
  check(p.ok and p.status == "awaiting-host" and p.id == 1, "confirm mode: awaiting-host")
  check(S.draft == nil and S.draftRev == 0, "the host's draft is untouched until accepted")
  check(S.status == "proposed", "the lobby shows 'proposed'")
  check(call("proposal_status", {id = 1}).status == "pending", "status pending")
  check(ns.AI.pending().title == "Melee start", "AI.pending")
  -- a second proposal supersedes the first
  call("proposal_patch", {baseRev = 1, ops = {{op = "replace", path = "/scheme/WormHealth", value = 40}}})
  local p2 = call("propose", {title = "Second", summary = "x"})
  check(p2.id == 2 and call("proposal_status", {id = 1}).status == "superseded" and call("proposal_status").id == 2, "newer proposal supersedes")
  -- accept
  local ok, rev, hash = ns.AI.accept(2, "good")
  check(ok and rev == 1 and hash, "accept sets the draft")
  check(S.draft and S.draft.scheme.WormHealth == 40 and S.status == "", "draft holds the proposal; status cleared")
  check(call("proposal_status", {id = 2}).status == "accepted" and call("proposal_status", {id = 2}).note == "good", "status accepted with the note")
  check(select(1, ns.AI.accept(2)) == false, "cannot accept twice")
  local after = call("get_rules", {which = "proposal"})
  check(after.exists == false and after.rev == 0 and after.draftRev == 1 and after.doc.scheme.WormHealth == 40,
    "an accepted proposal is spent: the next edit starts from the new draft")
  -- reject
  check(call("proposal_patch", {baseRev = 0, ops = {{op = "replace", path = "/scheme/WormHealth", value = 30}}}).ok, "edit after accept")
  local p3 = call("propose", {title = "Third", summary = "y"})
  check(ns.AI.reject(p3.id, "no") == true and call("proposal_status", {id = p3.id}).status == "rejected", "reject")
  check(call("get_rules", {which = "proposal"}).rev == 1, "a rejected proposal stays for a refine")
  -- accept after the host edited the draft meanwhile: conflict
  check(call("proposal_patch", {baseRev = 1, ops = {{op = "replace", path = "/scheme/WormHealth", value = 20}}}).ok, "refine")
  local p4 = call("propose", {title = "Fourth", summary = "z"})
  check(p4.ok and p4.status == "awaiting-host", "the refined proposal is sent")
  S.draftRev = S.draftRev + 1
  local a4, code = ns.AI.accept(p4.id)
  check(a4 == false and code == "conflict", "accept conflicts when the host's draft moved")
  check(call("proposal_status", {id = p4.id}).status == "pending", "still pending after a conflict")
  check(call("proposal_status", {id = 99}) == nil, "unknown id is an error")
  -- a guest cannot accept
  S.lobby.owner = false
  check(select(2, ns.AI.accept(p4.id)) == "not-host", "a guest cannot accept")
end

do
  -- direct apply
  local _, _, ns, S, call = load()
  local wum2, mock2, ns2, S2, call2 = load()
  wum2.config.set("aiApply", "direct")
  mock2.frames(40)
  S2.lobby = {inLobby = true, owner = true}
  S2.active = true
  call2("proposal_patch", {baseRev = 0, ops = examplePatch()})
  local r = call2("propose", {title = "Direct", summary = "s"})
  check(r.ok and r.status == "applied" and r.draftRev == 1 and r.published == true, "direct: applied and published")
  check(S2.draft and S2.draft.scheme.WormHealth == 50, "direct: the draft holds the rules")
  check(S2.status == "", "direct: clears any 'proposed' banner")
  check(call2("get_rules", {which = "proposal"}).exists == false, "direct: the proposal is consumed")
  check(call2("proposal_status", {id = r.id}).status == "applied", "direct: status applied")
  S2.active = false
  call2("proposal_patch", {baseRev = 0, ops = examplePatch()})
  local r2 = call2("propose", {title = "Direct 2", summary = "s"})
  check(r2.ok and r2.published == false, "direct while 'use these rules' is off says so")
  -- direct with a moved draft: conflict, nothing set
  call2("proposal_patch", {baseRev = 0, ops = examplePatch()})
  S2.draftRev = S2.draftRev + 5
  local r3 = call2("propose", {title = "Direct 3", summary = "s"})
  check(r3.ok == false and r3.status == "conflict", "direct: a stale draft is a conflict")
  -- direct as a guest: not-host, nothing set
  S2.lobby.owner = false
  local before = S2.draftRev
  local r4 = call2("propose", {title = "Direct 4", summary = "s"})
  check(r4.status == "not-host" and S2.draftRev == before, "direct: a guest gets not-host")
end

-- 7c. va-27 gate r2: an in-lobby Accept and Undo moved the draft to rev 2; an external MCP client then sent a whole
-- document with proposal_set (no discard first) and proposed it. The host's Accept must apply it.
do
  local _, _, ns, S, call = load()
  S.lobby = {inLobby = true, owner = true, doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard"}}
  -- a leftover proposal from an earlier session, started when the draft was at rev 0
  check(call("proposal_patch", {baseRev = 0, ops = {{op = "add", path = "/scheme", value = {TurnTime = 30000}}}}).ok, "leftover edit")
  check(call("get_rules", {which = "proposal"}).stale == nil, "a proposal on the current draft is not stale")
  S.draft, S.draftRev = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard", scheme = {TurnTime = 30000}}, 2
  local g = call("get_rules", {which = "proposal"})
  check(g.exists and g.stale == true and g.draftRev == 0 and g.message, "a proposal the draft moved past says stale")
  check(call("overview").proposal.stale == true, "overview says stale too")
  -- a patch of the stale proposal is refused at propose, where the AI can still act on it
  check(call("proposal_patch", {baseRev = g.rev, ops = {{op = "add", path = "/scheme/WormHealth", value = 60}}}).ok, "patch of a stale proposal")
  local sp = call("propose", {title = "Stale", summary = "s"})
  check(sp.ok == false and sp.status == "conflict" and sp.draftRev == 2 and ns.AI.pending() == nil, "propose refuses a stale proposal: " .. tostring(sp.status))
  -- the external client replaces the whole document without discarding first
  local cur = call("get_rules", {which = "proposal"})
  local doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard", scheme = {WormHealth = 50}, weapons = {["*"] = {delay = 3}}}
  local set = call("proposal_set", {doc = doc, baseRev = cur.rev})
  check(set.ok and set.rev == cur.rev + 1, "proposal_set over the leftover")
  local after = call("get_rules", {which = "proposal"})
  check(after.draftRev == 2 and after.stale == nil, "a whole new document starts from the current draft: draftRev " .. tostring(after.draftRev))
  local p = call("propose", {title = "External", summary = "50 hp, melee first"})
  check(p.ok and p.status == "awaiting-host", "proposed")
  local ok, rev = ns.AI.accept(p.id)
  check(ok == true and rev == 3 and S.draft.scheme.WormHealth == 50, "the host's Accept applies it: " .. tostring(rev))
  -- preset_load is a whole new document too
  call("proposal_patch", {baseRev = 0, ops = {{op = "add", path = "/scheme", value = {WormHealth = 70}}}})
  check(call("preset_save", {title = "Seventy"}).ok, "preset saved")
  S.draftRev = S.draftRev + 1
  check(call("get_rules", {which = "proposal"}).stale == true, "stale again after a host edit")
  local l = call("preset_load", {id = "seventy"})
  check(l.ok and call("get_rules", {which = "proposal"}).stale == nil, "preset_load starts from the current draft")
  local p2 = call("propose", {title = "Preset", summary = "s"})
  check(p2.ok and ns.AI.accept(p2.id) == true and S.draft.scheme.WormHealth == 70, "a loaded preset is accepted")
end

-- 8. presets
do
  local _, _, ns, S, call = load()
  call("proposal_patch", {baseRev = 0, ops = examplePatch()})
  local s = call("preset_save", {title = "Melee Start"})
  check(s.ok and s.slug == "melee-start", "preset saved from the proposal")
  check(call("preset_save", {title = "Melee Start"}).status == "exists", "an existing preset is kept")
  check(call("preset_save", {title = "Melee Start", overwrite = true}).ok, "overwrite")
  check(call("presets_list").count == 1 and call("list_catalog", {kind = "presets"}).count == 1, "presets listed")
  check(call("get_rules", {which = "preset", id = "melee-start"}).doc.scheme.WormHealth == 50, "get_rules preset")
  check(call("get_rules", {which = "preset"}) == nil, "preset needs an id")
  call("proposal_discard")
  local l = call("preset_load", {id = "melee-start"})
  check(l.ok and l.rev == 1 and call("get_rules", {which = "proposal"}).doc.weapons["*"].delay == 3, "preset_load fills the proposal")
  check(call("preset_load", {id = "nope"}).status == "not-found", "preset_load not-found")
  local d = call("diff", {from = "preset:melee-start", to = "proposal"})
  check(d.ok and d.count == 0, "a loaded preset equals its source")
  check(call("diff", {from = "preset:nope"}) == nil, "diff of a missing preset is an error")
  check(call("diff", {from = "wat"}) == nil, "diff of an unknown source is an error")
  check(call("preset_delete", {id = "melee-start"}).ok and call("presets_list").count == 0, "delete")
  check(call("preset_delete", {id = "melee-start"}).status == "not-found", "delete twice")
  check(call("preset_save", {title = "From draft", from = "draft"}) == nil, "no draft to save")
end

-- 9. catalog and schema
do
  local _, _, ns, S, call = load()
  local m = call("list_catalog", {kind = "modes"})
  check(m.count == 2 and m.rows[1].id, "modes")
  check(call("list_catalog", {kind = "modes", search = "sand"}).count == 1, "search")
  local st = call("list_catalog", {kind = "settings"})
  check(st.count == 1 and st.rows[1].key == "teamClockMs" and st.rows[1].mod == "sandtide", "settings")
  local w, msg = call("list_catalog", {kind = "weapons"})
  check(w == nil and msg:find("weapon catalog", 1, true), "weapons without the catalog says so")
  local _, _, _, S2, call2 = load({weapons = true})
  local melee = call2("list_catalog", {kind = "weapons", tags = {"melee"}})
  check(melee.count == 1 and melee.rows[1].key == "BaseballBat", "weapons filtered by tag")
  check(call2("list_catalog", {kind = "utilities"}).count == 2, "utilities")

  local s = call("get_schema")
  check(s.ok and #s.sections == 5 and s.sections[1].name == "format" and s.required[1] == "format", "schema sections")
  local p1 = call("get_schema", {section = "scheme"})
  check(p1.ok and p1.pages == 3 and p1.page == 1, "a large section is paged: " .. tostring(p1.pages))
  local n = 0
  for page = 1, p1.pages do
    local r = call("get_schema", {section = "scheme", page = page})
    for _ in pairs(r.schema.properties) do n = n + 1 end
    check(F.json.encode(r.schema) and #F.json.encode(r.schema) < 12000, "each page is small")
  end
  check(n == 60, "all properties across the pages")
  check(call("get_schema", {section = "scheme", page = 9}) == nil, "past the last page")
  check(call("get_schema", {section = "mode"}).pages == 1, "a small section is one page")
  check(call("get_schema", {section = "zzz"}) == nil, "unknown section")
end

-- 10. the feed ring: 64 entries, caller recorded
do
  local _, _, ns, S, call = load()
  for i = 1, 70 do call("validate", nil, {client = "ai", caller = "lobby-prompt", job = 3}) end
  local f = ns.AI.feed()
  check(#f == 64, "the feed keeps 64 entries: " .. #f)
  check(f[64].n == 70 and f[1].n == 7, "oldest dropped first")
  check(f[1].caller == "lobby-prompt" and f[1].tool == "validate" and f[1].ok, "entries carry tool, caller and result")
  call("proposal_patch", {baseRev = 9, ops = {{op = "add", path = "/note", value = "x"}}})
  local last = ns.AI.feed()[64]
  check(last.tool == "proposal_patch" and last.ok == false and last.summary == "conflict", "a conflict is a failed step")
  local heard = 0
  ns.U.on("ai.feed", function() heard = heard + 1 end)
  call("validate")
  check(heard == 1, "the feed emits ai.feed")
  check(#call("overview").recent == 8, "overview shows the last 8 steps")
end

-- 10b. a draft that no longer validates (its mode is gone) is not used as the starting point or the diff base
do
  local _, _, ns, S, call = load()
  S.draft, S.draftRev = {format = "melange-rules-1", mode = "gone/mode"}, 4
  local g = call("get_rules", {which = "proposal"})
  check(g.doc.mode == "vanilla/FE.Scheme.Standard" and g.draftRev == 4, "an invalid draft is not the seed")
  local r = call("proposal_patch", {baseRev = 0, ops = {{op = "add", path = "/scheme", value = {WormHealth = 50}}}})
  check(r.ok and r.changeCount == 1, "changes are counted against the mode defaults")
  local d = call("diff")
  check(d.ok and d.from == "defaults" and d.count == 1, "diff falls back to the defaults when the draft is invalid")
  local bad = call("diff", {from = "draft"})
  check(bad == nil, "an explicit diff of an invalid draft is an error")
end

-- 10c. teams: a proposal with teams validates, a bad value returns the core problem
do
  local _, _, ns, S, call = load()
  local r = call("proposal_patch", {baseRev = 0, ops = {{op = "add", path = "/teams", value = {worms = {8, 8}, spawns = "safe"}}}})
  check(r.ok, "a patch that adds teams is accepted: " .. tostring(r.status) .. " " .. tostring(r.message) .. " " .. (r.problems and tostring(r.problems[1] and r.problems[1].path) or ""))
  local v = call("validate")
  check(v.ok and #v.problems == 0, "a proposal with teams validates")
  check(call("get_rules", {which = "proposal"}).doc.teams.worms[2] == 8, "the teams member is in the proposal")
  local bad = call("proposal_patch", {baseRev = r.rev, ops = {{op = "replace", path = "/teams/worms", value = 9}}})
  check(bad.ok == false and bad.status == "invalid", "9 worms per team is refused: " .. tostring(bad.status))
  local found = false
  for _, p in ipairs(bad.problems or {}) do
    if p.path == "teams.worms" and p.code == "range" then found = true end
  end
  check(found, "the core problem (teams.worms, range) is returned")
  local sp = call("proposal_patch", {baseRev = r.rev, ops = {{op = "replace", path = "/teams/spawns", value = "nope"}}})
  check(sp.ok == false and sp.status == "invalid", "an unknown spawns value is refused")
  local sch = call("get_schema", {section = "teams"})
  check(sch ~= nil, "get_schema accepts section=teams")
end

-- 11. a Lua error inside a tool is an error result, and never switches the tool off
do
  local wum, _, ns, S, call = load()
  wum.rules.validate = function() error("boom") end
  local r, msg = call("validate")
  check(r == nil and msg:find("internal error", 1, true), "a thrown error becomes an error result")
  wum.rules.validate = function(doc) return true, {}, {weapons = {}}, "h" end
  check(call("validate").ok, "the tool still works afterwards")
end

if fails > 0 then
  io.stderr:write(fails .. " check(s) failed\n")
  os.exit(1)
end
print("test_ai_tools: all checks passed")
