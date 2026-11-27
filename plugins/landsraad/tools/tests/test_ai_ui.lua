-- The AI tab (src/85_ai_ui.lua): the prompt box (500 characters, keyboard focus), Ask through a fake wum.ai (needs a
-- click), progress from the step events and the tool feed (also another client's), the proposal card, Accept, Reject,
-- Refine, Undo, the drafting banner for a peer, the setup sheet with no backend, and the readable errors.
local MW = require("mock_wum")
local F = require("ai_fakes")
local H = require("harness")
local check = H.check

local function slurp(path)
  local f = assert(io.open(path, "rb"))
  local t = f:read("a")
  f:close()
  return t
end
local manifest = assert(F.decode(slurp("mod/mcp/tools.json")))

-- A fake wum.ai: ask needs a click within 2 s, one job at a time.
local function fakeAI(wum, mock)
  local A = {calls = {}, keyAsks = 0, registers = 0, lastClick = -1e9, jobs = 0}
  A.st = {backend = "claude-code", model = "claude-opus-5-5", claude = {found = true, version = "2.1.332"}, apiKey = "unset", busy = false}
  A.info = {command = 'claude mcp add --scope user melange -- "C:\\game\\Melange.exe" --mcp', melangeExe = "C:\\game\\Melange.exe",
    claudeFound = true, claudeVersion = "2.1.332", registered = false}
  wum.events.on("melange.input.mouse", function(p) if p.down == false then A.lastClick = mock.now end end)
  local function gesture() return A.lastClick >= mock.now - 2 end
  wum.ai = {}
  function wum.ai.status() return A.st end
  function wum.ai.ask(o)
    A.calls[#A.calls + 1] = o
    assert(type(o.prompt) == "string" and #o.prompt <= 4000, "prompt")
    if not gesture() then return nil, "gesture" end
    if A.refuse then return nil, A.refuse end
    if A.job then return nil, "busy" end
    A.jobs = A.jobs + 1
    A.job = 100 + A.jobs
    return A.job
  end
  function wum.ai.cancel(id)
    if A.job ~= id then return false end
    A.job = nil
    mock.emitNow("melange.ai", {type = "error", job = id, reason = "cancelled", message = ""})
    return true
  end
  function wum.ai.connectInfo() return A.info end
  function wum.ai.registerClaude()
    if not gesture() then return nil, "gesture" end
    A.registers = A.registers + 1
    return true
  end
  function wum.ai.requestKey()
    if not gesture() then return nil, "gesture" end
    A.keyAsks = A.keyAsks + 1
    return true
  end
  function A.emit(p)
    p.job = p.job or A.job
    mock.emitNow("melange.ai", p)
  end
  return A
end

local function load(opts)
  local wum, mock = MW.new()
  wum._landsraadTest = {}
  local S = F.install(wum, opts)
  for _, t in ipairs(manifest.tools) do S.declared[t.name] = true end
  local A = fakeAI(wum, mock)
  local _, ok, err = MW.load("mod/client/init.lua", wum)
  check(ok, "init.lua runs: " .. tostring(err))
  mock.cursorSource = "frontend"
  mock.cursorPos = {5, 5}
  mock.frame()
  local ns = wum._landsraadTest.ns
  local function tool(name, args, caller)
    local fn = assert(S.tools[name], "tool " .. name)
    return fn(args or {}, {client = "mcp", caller = caller or "lobby-prompt"})
  end
  return wum, mock, ns, S, A, tool
end

local function openAI(mock, ns)
  mock.hotkey("F8")
  mock.frame()
  ns.SHELL.selectTab("ai")
  mock.frame()
end

local function typeText(mock, text)
  local n = 0
  for _, ch in utf8.codes(text) do
    mock.emitNow("melange.input.char", {text = utf8.char(ch)})
    n = n + 1
    if n % 20 == 0 then mock.frame() end
  end
  mock.frame()
end

local EXAMPLE = "melee weapons only for 3 turns, then airstrikes, worms with 50 health"

-- a proposal as the tools build it, called with the lobby prompt's caller
local function propose(tool, title)
  local r = tool("proposal_set", {doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard",
    scheme = {WormHealth = 50}, weapons = {["*"] = {delay = 3}, BaseballBat = {delay = 0}}}})
  assert(r and r.ok, "proposal_set")
  local p = tool("propose", {title = title or "Blades First", summary = "Only melee for three turns. Worms have 50 health."})
  assert(p and p.ok, "propose")
end

-- 1. the box: focus, typing, 500 characters, Enter does not ask
do
  local wum, mock, ns, S, A = load()
  openAI(mock, ns)
  check(H.drawn(mock, "Describe the match you want") ~= nil, "the label shows")
  check(H.drawn(mock, "Claude Code") ~= nil and H.drawn(mock, "Opus 5.5") ~= nil, "the backend and model chips show")
  check(H.region(mock, "ai.prompt") and H.region(mock, "ai.ask") and H.region(mock, "ai.cancel"), "box, Ask and Cancel have regions")
  H.press(mock, "ai.prompt")
  check(ns.W.focused() == ns.AI.ui.box and mock.focused(), "a click in the box gives it the keyboard")
  typeText(mock, EXAMPLE)
  check(ns.AI.ui.box.text == EXAMPLE, "typing reaches the box: [" .. ns.AI.ui.box.text .. "]")
  mock.emitNow("melange.input.key", {key = "RETURN", down = true, ["repeat"] = false})
  mock.frame()
  check(#A.calls == 0, "Enter does not start a job")
  check(H.drawn(mock, "Click Ask to send") ~= nil, "the hint says to click")
  mock.emitNow("melange.input.paste", {text = string.rep("x", 700)})
  mock.frame()
  check(utf8.len(ns.AI.ui.box.text) == 500, "the box holds at most 500 characters (" .. tostring(utf8.len(ns.AI.ui.box.text)) .. ")")
  check(H.drawn(mock, "500/500") ~= nil, "the counter shows 500/500")
  ns.AI.ui.box.text, ns.AI.ui.box.caret = string.rep("word ", 60), 300
  mock.frame()
  local n = 0
  for _, c in ipairs(mock.drawOf("hudText")) do
    if type(c.args[3]) == "string" and c.args[3]:find("^word") then n = n + 1 end
  end
  check(n >= 2, "a long text wraps onto several lines (" .. n .. ")")
  mock.emitNow("melange.input.key", {key = "ESCAPE", down = true, ["repeat"] = false})
  mock.frame()
  check(ns.W.focused() == nil and ns.SHELL.isOpen(), "Esc ends typing first")
  H.noErrors(mock, "box")
end

-- 2. a full run: ask, steps, the card, accept, undo
do
  local wum, mock, ns, S, A, tool = load()
  openAI(mock, ns)
  check(H.drawn(mock, "Claude reads the rules") ~= nil, "an empty tab explains itself")
  H.press(mock, "ai.prompt")
  typeText(mock, EXAMPLE)
  mock.now = mock.now + 5  -- no click in the last 2 s
  local ok, why = ns.AI.ui.ask(EXAMPLE, false)
  check(ok == false and why == "gesture", "ask without a click: " .. tostring(why))
  mock.frame()
  check(H.drawn(mock, "Click the Ask button") ~= nil, "the refusal reads well")
  check(H.press(mock, "ai.ask"), "click Ask")
  check(#A.calls == 2, "wum.ai.ask ran")
  local call = A.calls[2]
  check(call.prompt == EXAMPLE and call.tools[1] == "landsraad_" and #call.system < 16384, "the prompt, the tool prefix and a system text")
  check(ns.AI.ui.S.job ~= nil and S.status == "drafting", "the job runs and the lobby is told: drafting")
  check(ns.AI.ui.box.text == "", "the box is emptied")
  mock.frame()
  check(H.region(mock, "ai.cancel") ~= nil, "cancel")
  A.emit{type = "started", backend = "claude-code", model = "claude-opus-5-5"}
  A.emit{type = "step", kind = "tool", tool = "mcp__melange__landsraad_get_rules", summary = '{"which":"draft"}'}
  mock.frame()
  check(H.drawn(mock, "Reading the rules") ~= nil, "a tool step shows as a progress row")
  tool("get_rules", {which = "draft"})
  A.emit{type = "step", kind = "tool", tool = "mcp__melange__landsraad_proposal_set", summary = "{}"}
  mock.frame()
  local rows = ns.AI.ui.S.rows
  check(#rows == 2 and rows[1].state == "ok" and rows[2].state == "run", "the feed completes the first row; the second runs")
  tool("overview", {}, "external")
  mock.frame()
  check(H.drawn(mock, "Another tool") ~= nil, "an external MCP client's step shows")
  propose(tool)
  A.emit{type = "step", kind = "tool", tool = "mcp__melange__landsraad_propose", summary = "{}"}
  mock.frame()
  local np = 0
  for _, r in ipairs(ns.AI.ui.S.rows) do if r.tool == "propose" then np = np + 1 end end
  check(np == 1, "a call that finished before its step event arrived is one row, not two (" .. np .. ")")
  A.emit{type = "done", text = "Proposed Blades First.", usage = {inputTokens = 100, outputTokens = 50, cacheRead = 900, costUSD = 0.138}, turns = 5}
  mock.frame()
  check(ns.AI.ui.S.job == nil, "done ends the job")
  check(S.status == "proposed", "the lobby sees: proposed")
  check(H.drawn(mock, "Proposed rules: Blades First") ~= nil, "the card names the proposal")
  check(H.drawn(mock, "Only melee for three turns") ~= nil, "the card shows the summary")
  check(H.drawn(mock, "What it does") ~= nil and H.drawn(mock, "Mode: vanilla/FE.Scheme.Standard") ~= nil, "the card shows the explanation")
  check(H.drawn(mock, "cost $0.14") ~= nil and H.drawn(mock, "steps") ~= nil, "the card shows the cost and the steps")
  check(H.region(mock, "ai.accept") and H.region(mock, "ai.reject") and H.region(mock, "ai.refine"), "Accept, Reject, Refine")
  check(not H.region(mock, "ai.undo"), "no Undo before Accept")
  check(S.draft == nil, "nothing changed in the draft yet")
  check(H.press(mock, "ai.accept"), "click Accept")
  check(S.draft ~= nil and S.draft.scheme.WormHealth == 50, "the draft is the proposal")
  check(S.status == "" or S.status == nil, "the banner is cleared")
  check(S.active == true, "use these rules turned on")
  mock.frame()
  check(H.drawn(mock, "ACCEPTED") ~= nil, "the card says accepted")
  check(H.region(mock, "ai.undo") ~= nil, "Undo appears")
  check(ns.ST.doc().scheme and ns.ST.doc().scheme.WormHealth == 50, "the panel's working document follows")
  check(H.press(mock, "ai.undo"), "click Undo")
  check(S.draft == nil or not (S.draft.scheme and S.draft.scheme.WormHealth), "the earlier rules are back in the draft")
  check(S.active == false, "and 'use these rules' as it was")
  mock.frame()
  check(not H.region(mock, "ai.undo"), "Undo is spent")
  H.noErrors(mock, "full run")
end

-- 3. reject, refine, a second proposal
do
  local wum, mock, ns, S, A, tool = load()
  openAI(mock, ns)
  H.press(mock, "ai.prompt")
  typeText(mock, EXAMPLE)
  H.press(mock, "ai.ask")
  propose(tool, "First try")
  A.emit{type = "done", text = "ok", usage = {costUSD = 0.1}, turns = 3}
  A.job = nil
  mock.frame()
  check(ns.AI.pending() ~= nil, "a pending proposal")
  check(H.press(mock, "ai.reject"), "click Reject")
  check(ns.AI.pending() == nil and ns.AI.sent()[1].status == "rejected", "rejected")
  check(S.status == "" or S.status == nil, "no banner after reject")
  mock.frame()
  check(H.drawn(mock, "REJECTED") ~= nil and H.region(mock, "ai.refine") ~= nil and H.region(mock, "ai.accept") == nil,
    "the card says rejected; Refine is there, Accept is not")
  check(H.press(mock, "ai.refine"), "click Refine")
  mock.frame()
  check(H.drawn(mock, "Tell Claude what to change") ~= nil and mock.focused(), "the box asks for the change and has the keyboard")
  typeText(mock, "also make the worms 75 health")
  check(H.press(mock, "ai.ask"), "click Refine to send")
  local call = A.calls[#A.calls]
  check(call.prompt:find("Refine the previous proposal", 1, true) and call.prompt:find("First try", 1, true)
    and call.prompt:find("rev 1", 1, true) and call.prompt:find("also make the worms 75 health", 1, true),
    "the follow-up carries the proposal, its rev and the host words: " .. tostring(call.prompt) .. " / notice " .. tostring(ns.AI.ui.S.notice and ns.AI.ui.S.notice.text) .. " box [" .. ns.AI.ui.box.text .. "] refining " .. tostring(ns.AI.ui.S.refining))
  check(not call.prompt:find("landsraad_", 1, true),
    "the follow-up names no bare tool (the client prefixes them; Claude Code called a missing one in game)")
  check(ns.AI.proposal().exists, "the proposal is kept for the refinement")
  local patch = tool("proposal_patch", {baseRev = ns.AI.proposal().rev, ops = {{op = "replace", path = "/scheme/WormHealth", value = 75}}})
  check(patch and patch.ok, "the second proposal is edited from the first")
  tool("propose", {title = "Second try", summary = "75 health."})
  A.emit{type = "done", text = "ok", usage = {costUSD = 0.05}, turns = 2}
  A.job = nil
  mock.frame()
  check(H.drawn(mock, "Proposed rules: Second try") ~= nil, "the second proposal's card")
  check(#ns.AI.sent() == 2, "two proposals were sent")
  check(H.press(mock, "ai.accept") and S.draft and S.draft.scheme.WormHealth == 75, "the second one is accepted")
  H.noErrors(mock, "refine")
end

-- 4. a host edit during the job makes Accept a conflict: readable, nothing applied
do
  local wum, mock, ns, S, A, tool = load()
  openAI(mock, ns)
  H.press(mock, "ai.prompt")
  typeText(mock, EXAMPLE)
  H.press(mock, "ai.ask")
  propose(tool)
  A.emit{type = "done", text = "ok", usage = {costUSD = 0.1}, turns = 3}
  A.job = nil
  S.draft, S.draftRev = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard", scheme = {TurnTime = 30000}}, 5
  mock.frame()
  check(H.press(mock, "ai.accept"), "click Accept")
  mock.frame()
  check(H.drawn(mock, "The rules changed while Claude was working") ~= nil, "the conflict reads well")
  check(S.draft.scheme.TurnTime == 30000 and S.draft.scheme.WormHealth == nil, "the host's draft is untouched")
  H.noErrors(mock, "conflict")
end

-- 5. a joiner: read-only tab and the drafting banner
do
  local wum, mock, ns, S, A = load()
  S.lobby = {inLobby = true, owner = false, status = "drafting", members = {}}
  mock.frame(1)
  mock.frame(1)
  openAI(mock, ns)
  check(H.drawn(mock, "The host is drafting rules with Claude") ~= nil, "the banner shows on the tab")
  check(not H.region(mock, "ai.prompt") and not H.region(mock, "ai.ask"), "no box and no Ask for a joiner")
  check(H.drawn(mock, "read-only") ~= nil, "it says the tab is read-only")
  ns.SHELL.setOpen(false)
  mock.frame()
  check(H.drawn(mock, "drafting rules with Claude") ~= nil, "the lobby pill carries the banner")
  S.lobby.status = "proposed"
  mock.frame(1)
  mock.frame(1)
  check(ns.AI.ui.peerBanner() and ns.AI.ui.peerBanner():find("proposal") ~= nil, "the proposed banner")
  S.lobby.status = ""
  mock.frame(1)
  mock.frame(1)
  check(ns.AI.ui.peerBanner() == nil, "no banner when idle")
  H.noErrors(mock, "joiner")
end

-- 6. no backend: the setup sheet
do
  local wum, mock, ns, S, A = load()
  A.st = {backend = "none", reason = "no-claude", claude = {found = false}, apiKey = "unset", model = "claude-opus-5-5"}
  A.info = {command = 'claude mcp add --scope user melange -- "C:\\game\\Melange.exe" --mcp', melangeExe = "C:\\game\\Melange.exe",
    claudeFound = false, registered = nil}
  openAI(mock, ns)
  mock.frame(2)
  check(H.drawn(mock, "Connect Claude to Landsraad") ~= nil, "the setup sheet shows")
  check(H.drawn(mock, "Claude Code was not found") ~= nil and H.drawn(mock, "Use an API key") ~= nil, "both options")
  check(H.drawn(mock, "No Claude yet") ~= nil, "the chip says so")
  check(H.region(mock, "ai.sheet.key") ~= nil, "the key button")
  check(H.region(mock, "ai.sheet.register") ~= nil, "the register button shows")
  H.press(mock, "ai.ask")
  check(#A.calls == 0, "Ask does nothing with no backend")
  check(H.press(mock, "ai.sheet.key"), "click the key button")
  check(A.keyAsks == 1, "requestKey ran")
  A.st = {backend = "api", model = "claude-opus-5-5", claude = {found = false}, apiKey = "set"}
  mock.emitNow("melange.ai", {type = "key", state = "set"})
  mock.frame(2)
  check(H.drawn(mock, "API key") ~= nil and H.drawn(mock, "Connect Claude to Landsraad") == nil, "the sheet is gone, the chip says API key")
  check(H.press(mock, "ai.chip.backend"), "click the chip")
  mock.frame()
  check(H.drawn(mock, "Connect Claude to Landsraad") ~= nil and H.region(mock, "ai.sheet.close") ~= nil, "the sheet opens with Close")
  H.noErrors(mock, "sheet")
end

-- 7. Claude Code found: Add to Claude Code runs registerClaude; detection in progress
do
  local wum, mock, ns, S, A = load()
  openAI(mock, ns)
  H.press(mock, "ai.chip.backend")
  mock.frame()
  check(H.press(mock, "ai.sheet.register"), "click Add to Claude Code")
  check(A.registers == 1, "registerClaude ran")
  mock.emitNow("melange.ai", {type = "register", ok = true, message = "added"})
  mock.frame()
  check(H.drawn(mock, "Added to Claude Code") ~= nil, "the notice")
  A.st = {backend = "none", reason = "checking", model = "claude-opus-5-5", apiKey = "unset"}
  ns.AI.ui.S.sheet = false
  ns.AI.ui.status(true)
  mock.frame()
  check(H.drawn(mock, "Looking for Claude") ~= nil, "checking is shown")
  H.noErrors(mock, "register")
end

-- 8. errors read well; a refused ask; cancel
do
  local wum, mock, ns, S, A, tool = load()
  openAI(mock, ns)
  H.press(mock, "ai.prompt")
  typeText(mock, EXAMPLE)
  A.refuse = "in-match"
  H.press(mock, "ai.ask")
  mock.frame()
  check(H.drawn(mock, "Rules cannot be changed during a match") ~= nil, "in-match reads well")
  check(ns.AI.ui.S.job == nil and S.status ~= "drafting", "no job, no banner")
  A.refuse = nil
  H.press(mock, "ai.ask")
  check(ns.AI.ui.S.job ~= nil, "ask works again")
  mock.frame()
  check(H.press(mock, "ai.cancel"), "click Cancel")
  check(ns.AI.ui.S.job == nil and ns.AI.ui.S.result and ns.AI.ui.S.result.reason == "cancelled", "cancel ends the job")
  check(S.status == "" or S.status == nil, "and the banner")
  mock.frame()
  H.press(mock, "ai.prompt")
  typeText(mock, "again")
  H.press(mock, "ai.ask")
  A.emit{type = "error", reason = "auth", message = "not logged in"}
  mock.frame()
  check(H.drawn(mock, "Claude is not signed in") ~= nil and H.region(mock, "ai.err.setup") ~= nil, "an auth error reads well and offers setup")
  check(H.drawn(mock, "Claude Code: sign in") ~= nil, "the chip turns to a warning")
  check(ns.AI.ui.errorText("budget"):find("cost limit") ~= nil and ns.AI.ui.errorText("timeout"):find("too long") ~= nil, "other errors")
  check(ns.AI.ui.modelName("claude-sonnet-5-5") == "Sonnet 5.5" and ns.AI.ui.modelName("claude-opus-5-5") == "Opus 5.5", "model names")
  H.noErrors(mock, "errors")
end

-- 9. a proposal from another MCP client: the card shows, Accept keeps the card with Undo
do
  local wum, mock, ns, S, A, tool = load()
  openAI(mock, ns)
  tool("proposal_set", {doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard", scheme = {WormHealth = 50}}}, "external")
  tool("propose", {title = "From outside", summary = "x"}, "external")
  mock.frame(2)
  check(H.drawn(mock, "Proposed rules: From outside") ~= nil and H.region(mock, "ai.accept") ~= nil, "another client's proposal gets the card")
  check(S.status == "proposed", "and the lobby sees: proposed")
  check(H.press(mock, "ai.accept"), "Accept")
  mock.frame()
  check(H.drawn(mock, "ACCEPTED") ~= nil and H.region(mock, "ai.undo") ~= nil, "the card stays, accepted, with Undo")
  check(H.press(mock, "ai.undo") and not (S.draft and S.draft.scheme and S.draft.scheme.WormHealth), "Undo restores")
  H.noErrors(mock, "external")
end

-- 10. the empty tab offers ideas: a click writes one into the box and gives it the keyboard; Ask still sends it
do
  local wum, mock, ns, S, A = load()
  openAI(mock, ns)
  check(H.drawn(mock, "Or start from an idea") ~= nil and H.region(mock, "ai.example.1") ~= nil, "the ideas show on the empty tab")
  check(H.press(mock, "ai.example.2"), "click the second idea")
  check(ns.AI.ui.box.text == ns.AI.ui.EXAMPLES[2] and mock.focused(), "it is in the box, with the keyboard")
  check(#A.calls == 0, "nothing was sent")
  for _, e in ipairs(ns.AI.ui.EXAMPLES) do check(#e <= 500, "an idea fits the box") end
  check(H.press(mock, "ai.ask") and #A.calls == 1 and A.calls[1].prompt == ns.AI.ui.EXAMPLES[2], "Ask sends it")
  mock.frame()
  check(H.region(mock, "ai.example.1") == nil, "the ideas are gone while Claude works")
  H.noErrors(mock, "ideas")
end

-- 11. the card condenses a long list: weapons that get the same value are one row with their names, and the head
-- says what kinds of things change
do
  local wum, mock, ns, S, A, tool = load()
  openAI(mock, ns)
  local r = tool("proposal_set", {doc = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard", scheme = {WormHealth = 50},
    weapons = {Bazooka = {delay = 3}, Grenade = {delay = 3}, Sheep = {delay = 3}, Airstrike = {delay = 3}, Prod = {delay = 3}}}}, "external")
  assert(r and r.ok, "proposal_set")
  tool("propose", {title = "Slow start", summary = "x"}, "external")
  mock.frame(2)
  mock.frame()
  check(H.drawn(mock, "Proposed rules: Slow start") ~= nil, "the card shows")
  check(H.drawn(mock, "Changes from your rules: 1 rule, 5 weapons") ~= nil, "the head counts by kind: " .. tostring(H.drawn(mock, "Changes from")))
  check(H.drawn(mock, "5 weapons: delay") ~= nil and H.drawn(mock, "Turn 4") ~= nil, "five delays are one row")
  check(H.drawn(mock, "+1 more") ~= nil, "with the weapons' names under it: " .. tostring(H.drawn(mock, "more")))
  local card = ns.AI.ui.S.card
  local rule = card and card.rows[1] or {}
  check(rule[2] ~= nil and rule[3] ~= nil and rule[3]:find(utf8.char(0x2192), 1, true) ~= nil
    and H.drawn(mock, rule[3]) ~= nil and H.drawn(mock, rule[2]) ~= nil,
    "a rule row shows what it was, an arrow, and what it becomes: " .. tostring(rule[3]) .. " " .. tostring(rule[2]))
  check(card and #card.rows == 3, "three lines in all (rule, group, names): " .. tostring(card and #card.rows))
  H.noErrors(mock, "condensed card")
end

H.finish("test_ai_ui")
