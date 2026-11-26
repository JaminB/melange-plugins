-- NET (src/30_net.lua): the scheduler. Panels subscribe to what they show; the scheduler turns the visible
-- subscriptions into as few requests as it can, keeps every source inside its own budget, backs off a failing source
-- and stays quiet when nobody is looking. It never touches a host: every request goes through wum.net.fetch with a
-- source id (core checks the declaration, the consent, the paths and the query values).
--
--   NET.subscribe(owner, spec)    spec = {kind = "quote", secs = {sec, ...}, every?, tape?, always?, visible?}
--                                        {kind = "series", sec = sec, range = "1y", interval = "1d", every?}
--                                        {kind = "meta", sec = sec} | {kind = "screener", id = "most_actives"}
--   NET.unsubscribe(owner)        NET.setVisible(owner, bool)      NET.setOpen(bool)   (the terminal is open)
--   NET.priceState(sec)           -> state, text for a price cell (ok, wait, stale, setup, cooling, nodata)
--   NET.sourceStatus(source)      -> {state = ok|cooling|setup, ...}
--   NET.addPlanner(fn)            adapters: fn(now) -> list of jobs (job.onError(res) may claim an error as its own)
--   NET.tick(now)                 one scheduler step (a timer calls it every second)
--
-- Rules, in one place (choam.md 6.4):
--   * a panel that is not visible does not poll; a closed terminal polls only what the tape needs (setting `tape`
--     not "off"), and on the player's own turn in a match only the tape polls, at low priority;
--   * every visible quote becomes part of one request per provider chunk (Yahoo spark: up to 20 symbols);
--   * each source has a budget per minute (and per day for Twelve Data), counted here as well as in core;
--   * a failing source backs off 60 s, 2, 4, 8 and at most 15 min (Retry-After counts) and the status says so.
do
  NET.BACKOFF_FIRST, NET.BACKOFF_MAX = 60, 900
  NET.MAX_PER_TICK = 4
  -- Our own budgets, a little under core's (the registry rates), in credits per rolling minute and per UTC day.
  NET.BUDGET = {
    ["yahoo-chart"] = {perMin = 20},
    twelvedata = {perMin = 8, perDay = 800},
    coinbase = {perMin = 40},
    kraken = {perMin = 20},
  }
  -- The shortest cache time core accepts per source (the registry's minTtl).
  NET.MINTTL = {["yahoo-chart"] = 15, twelvedata = 60, coinbase = 10, kraken = 10}
  NET.SETUP_TEXT = "set up a price source (SRC <GO>)"
  NET.routes = {}
  NET.noData = {}
  NET.counters = {started = 0, ok = 0, failed = 0, refused = 0}

  local subs, order, planners = {}, {}, {}
  local jobs, health, spent = {}, {}, {}
  local ctx = {open = false}
  local core = {avail = true, states = {}}
  local dayCache

  ---------------------------------------------------------------- subscriptions
  function NET.subscribe(owner, spec)
    assert(type(owner) == "string" and type(spec) == "table" and type(spec.kind) == "string", "NET.subscribe args")
    local s = {}
    for k, v in pairs(spec) do s[k] = v end
    s.owner = owner
    if s.visible == nil then s.visible = true end
    if not subs[owner] then order[#order + 1] = owner end
    subs[owner] = s
    return s
  end

  function NET.unsubscribe(owner)
    if not subs[owner] then return false end
    subs[owner] = nil
    for i, o in ipairs(order) do
      if o == owner then
        table.remove(order, i)
        break
      end
    end
    return true
  end

  function NET.setVisible(owner, visible)
    local s = subs[owner]
    if s then s.visible = visible and true or false end
  end

  function NET.subscription(owner) return subs[owner] end
  function NET.subscriptionCount() return #order end

  function NET.setOpen(open) ctx.open = open and true or false end
  function NET.isOpen() return ctx.open end
  U.on("terminal", function(open) NET.setOpen(open) end)

  -- True on the player's own turn in a match.
  function NET.myTurn()
    if not (wum.game and wum.game.turn) then return false end
    local ok, t = pcall(wum.game.turn)
    return ok and type(t) == "table" and t.mine == true
  end

  -- The priority a subscription polls at now, or false when it must not poll: hidden panels never; a closed terminal
  -- only for the tape; on my own turn only the tape and at low priority.
  local function gate(spec, mine)
    if spec.visible == false then return false end
    local tapeOn = spec.tape and CFG.get("tape") ~= "off"
    if mine then return tapeOn and "low" or false end
    if ctx.open or spec.always or tapeOn then return "normal" end
    return false
  end

  -- The active subscriptions of a kind: {{spec, prio}, ...} in subscription order.
  function NET.collect(kind)
    local out = {}
    local mine = NET.myTurn()
    for _, o in ipairs(order) do
      local s = subs[o]
      if s.kind == kind then
        local prio = gate(s, mine)
        if prio then out[#out + 1] = {spec = s, prio = prio} end
      end
    end
    return out
  end

  -- Refresh period of a security, from the setting (crypto at most 30 s).
  function NET.refreshSecs(sec)
    local r = tonumber(CFG.get("refresh")) or 60
    if sec and sec.feed == "coinbase" then return math.min(r, 30) end
    return r
  end

  -- The distinct securities of the active quote subscriptions that pass `accept(sec)`, in first-seen order:
  -- {{sec, sym, every, prio}, ...}. One security shown in three panels is one entry with the shortest period.
  function NET.quoteSet(accept)
    local items, byKey = {}, {}
    for _, e in ipairs(NET.collect("quote")) do
      for _, sec in ipairs(e.spec.secs or {}) do
        if sec.sym and (not accept or accept(sec)) then
          local it = byKey[sec.sym]
          local every = e.spec.every or NET.refreshSecs(sec)
          if not it then
            it = {sec = sec, sym = sec.sym, every = every, prio = e.prio}
            byKey[sec.sym] = it
            items[#items + 1] = it
          else
            if every < it.every then it.every = every end
            if e.prio == "normal" then it.prio = "normal" end
          end
        end
      end
    end
    return items
  end

  ---------------------------------------------------------------- what core says
  function NET.refreshCore()
    core.avail, core.reason, core.states = true, nil, {}
    if not wum.net then
      core.avail, core.reason = false, "unavailable"
      return
    end
    local ok, a, why = pcall(wum.net.available)
    if ok and a ~= true then core.avail, core.reason = false, why or "disabled" end
    local ok2, list = pcall(wum.net.sources)
    if ok2 and type(list) == "table" then
      for _, s in ipairs(list) do core.states[s.id] = s.state end
    end
  end

  local function h(source)
    local x = health[source]
    if not x then
      x = {fails = 0, nextAt = 0}
      health[source] = x
    end
    return x
  end

  -- {state = "ok" | "cooling" | "setup", reason, retryIn, fails, lastError}
  function NET.sourceStatus(source, now)
    now = now or os.time()
    local x = h(source)
    local r = {fails = x.fails, lastError = x.lastError}
    if not core.avail then
      r.state, r.reason = "setup", core.reason
      return r
    end
    local cs = core.states[source]
    if cs == "needs-key" or cs == "needs-contact" or cs == "not-allowed" then
      r.state, r.reason = "setup", cs
    elseif cs == "cooldown" then
      r.state, r.reason = "cooling", "cooldown"
    elseif x.nextAt > now then
      r.state, r.reason, r.retryIn = "cooling", "backoff", x.nextAt - now
    else
      r.state = "ok"
    end
    return r
  end

  ---------------------------------------------------------------- budgets
  local function today(now) return os.date("!%Y-%m-%d", now) end

  local function loadDay(now)
    local d = today(now)
    if dayCache and dayCache.day == d then return dayCache end
    local saved = wum.storage.get("net.day")
    if type(saved) == "table" and saved.day == d and type(saved.n) == "table" then
      dayCache = saved
    else
      dayCache = {day = d, n = {}}
    end
    return dayCache
  end

  function NET.usedToday(source, now)
    return loadDay(now or os.time()).n[source] or 0
  end

  local function windowSum(source, now)
    local l, keep, n = spent[source], {}, 0
    if not l then return 0 end
    for _, e in ipairs(l) do
      if now - e[1] < 60 then
        n = n + e[2]
        keep[#keep + 1] = e
      end
    end
    spent[source] = keep
    return n
  end

  function NET.windowCredits(source, now) return windowSum(source, now or os.time()) end

  function NET.canSpend(source, credits, now)
    local b = NET.BUDGET[source] or {perMin = 10}
    if windowSum(source, now) + credits > b.perMin then return false, "minute" end
    if b.perDay and NET.usedToday(source, now) + credits > b.perDay then return false, "day" end
    return true
  end

  local function spend(source, credits, now)
    local l = spent[source]
    if not l then
      l = {}
      spent[source] = l
    end
    l[#l + 1] = {now, credits}
    local b = NET.BUDGET[source]
    if b and b.perDay then
      local d = loadDay(now)
      d.n[source] = (d.n[source] or 0) + credits
      wum.storage.set("net.day", d)
    end
  end

  ---------------------------------------------------------------- outcome bookkeeping
  local function succeed(source, now)
    local x = h(source)
    x.fails, x.nextAt, x.lastError, x.lastOk = 0, 0, nil, now
    NET.counters.ok = NET.counters.ok + 1
  end

  -- A failure (or a stale answer): 60 s, 120, 240, 480, then 900 at most; Retry-After counts when it is longer.
  local function fail(source, res, now)
    local x = h(source)
    x.fails = x.fails + 1
    local delay = math.min(NET.BACKOFF_MAX, NET.BACKOFF_FIRST * (1 << math.min(x.fails - 1, 10)))
    if type(res.retryAfter) == "number" then delay = math.max(delay, math.min(res.retryAfter, NET.BACKOFF_MAX)) end
    x.nextAt = now + delay
    x.lastError = res.error or "error"
    x.lastMessage = res.message
    NET.counters.failed = NET.counters.failed + 1
    U.dlog("source", source, "failed:", x.lastError, "retry in", delay, "s")
  end

  ---------------------------------------------------------------- the planner registry and the tick
  -- A planner returns jobs: {id, source, cost?, every, sig?, path, query, onData(data, res), ttl?, decode?}.
  function NET.addPlanner(fn) planners[#planners + 1] = fn end

  -- Job makers: one function per (kind, feed) for the subscriptions that are one job each (a series, a security's
  -- meta, a screener). The adapters register them; the feed of a kind without a security is "-".
  NET.makers = {series = {}, meta = {}, screener = {}}
  function NET.maker(kind, feed, fn) NET.makers[kind][feed] = fn end

  NET.addPlanner(function(now)
    local out = {}
    for _, kind in ipairs{"series", "meta", "screener"} do
      for _, e in ipairs(NET.collect(kind)) do
        local mk = NET.makers[kind][e.spec.sec and e.spec.sec.feed or "-"]
        local job = mk and mk(e.spec, now)
        if job then
          job.prio = e.prio
          out[#out + 1] = job
        end
      end
    end
    return out
  end)

  local REFUSED_SETUP = {consent = true, ["not-allowed"] = true, disabled = true, offline = true, undeclared = true,
    ["needs-key"] = true, ["needs-contact"] = true, unavailable = true}

  local function start(job, st, prio, now)
    local req = {path = job.path, query = job.query, decode = job.decode or "json", priority = prio}
    local ttl = job.ttl or math.floor(job.every / 2)
    req.ttl = math.max(ttl, NET.MINTTL[job.source] or 10)
    st.sig = job.sig
    local id, why = wum.net.fetch(job.source, req, function(res)
      st.inflight = nil
      local t = os.time()
      if res.ok then
        -- onData may return false, error, retryAfter: the answer arrived but says no (a rate-limit message in a 200).
        local ok, kept, why, wait = pcall(job.onData, res.data, res)
        if not ok then
          U.log("error", "job", job.id, kept)
          fail(job.source, {error = "decode"}, t)
        elseif kept == false then
          fail(job.source, {error = why or "decode", retryAfter = wait}, t)
        elseif res.stale then
          fail(job.source, {error = "stale"}, t)
        else
          succeed(job.source, t)
        end
      elseif res.error ~= "cancelled" then
        -- A job may take an error as its own (a 404 for one unknown pair is no reason to cool a source down).
        local own = job.onError and job.onError(res)
        if not own then fail(job.source, res, t) end
      end
    end)
    if not id then
      NET.counters.refused = NET.counters.refused + 1
      if why == "busy" then return false end
      st.lastAt = now
      if REFUSED_SETUP[why] then
        NET.refreshCore()
      else
        U.log("error", "job", job.id, "refused:", tostring(why))
        fail(job.source, {error = tostring(why)}, now)
      end
      return false
    end
    st.inflight, st.lastAt, st.force = id, now, nil
    spend(job.source, job.cost or 1, now)
    NET.counters.started = NET.counters.started + 1
    return true
  end

  -- One scheduler step. Returns the number of requests started.
  function NET.tick(now)
    now = now or os.time()
    NET.refreshCore()
    if not core.avail or not wum.net then return 0 end
    local list = {}
    for _, p in ipairs(planners) do
      local ok, js = pcall(p, now)
      if ok and type(js) == "table" then
        for _, j in ipairs(js) do list[#list + 1] = j end
      elseif not ok then
        U.log("error", "planner", js)
      end
    end
    local due = {}
    for _, job in ipairs(list) do
      local st = jobs[job.id]
      if not st then
        st = {}
        jobs[job.id] = st
      end
      if not st.inflight and (st.lastAt == nil or st.sig ~= job.sig or st.force or now - st.lastAt >= job.every) then
        due[#due + 1] = {job = job, st = st}
      end
    end
    table.sort(due, function(a, b)
      local x, y = a.st.lastAt or -1, b.st.lastAt or -1
      if x ~= y then return x < y end
      return a.job.id < b.job.id
    end)
    local started = 0
    for _, d in ipairs(due) do
      if started >= NET.MAX_PER_TICK then break end
      local job, st = d.job, d.st
      if NET.sourceStatus(job.source, now).state == "ok" and NET.canSpend(job.source, job.cost or 1, now) then
        local prio = job.prio or "normal"
        if prio == "normal" and st.lastAt == nil then prio = "high" end
        if start(job, st, prio, now) then started = started + 1 end
      end
    end
    return started
  end

  -- Makes every job due on the next tick (a manual refresh), or only the jobs whose id starts with `prefix`.
  function NET.poke(prefix)
    for id, st in pairs(jobs) do
      if not prefix or id:sub(1, #prefix) == prefix then st.force = true end
    end
  end

  -- Forgets every job, back-off and budget (tests, and after the player changes the price source).
  function NET.reset()
    jobs, health, spent, dayCache = {}, {}, {}, nil
    NET.noData = {}
    NET.counters = {started = 0, ok = 0, failed = 0, refused = 0}
  end

  function NET.jobState(id) return jobs[id] end

  ---------------------------------------------------------------- what a price cell says
  -- routes[feed](sec) -> {source ids in order of preference} | nil, text. The adapters register them.
  -- Returns a state and the cell's text:
  --   ok      a fresh quote           stale   an old quote and no live source     wait    loading
  --   cooling the source backs off    setup   no usable source (the text says how to fix it)   nodata  not offered
  function NET.priceState(sec, now)
    now = now or os.time()
    local route = NET.routes[sec.feed]
    if not route then return "nodata", "no data" end
    local sources, text, state = route(sec)
    if not sources then return state or "setup", text or NET.SETUP_TEXT end
    local anyOk, anyCool, dayLimit = false, false, false
    for _, s in ipairs(sources) do
      local st = NET.sourceStatus(s, now)
      if st.state == "ok" then
        local can, why = NET.canSpend(s, 1, now)
        if can or why ~= "day" then anyOk = true else dayLimit = true end
      elseif st.state == "cooling" then
        anyCool = true
      end
    end
    local limitText = "daily request limit reached"
    local q = MODEL.quote(sec.sym)
    if q and q.last then
      if anyOk or not MODEL.isOld(sec.sym, now, 600) then return "ok", nil end
      return "stale", dayLimit and limitText or anyCool and "source cooling down" or (text or NET.SETUP_TEXT)
    end
    if dayLimit and not anyOk then return "cooling", limitText end
    if anyOk then
      if NET.noData[sec.sym] then return "nodata", "no data" end
      return "wait", "loading"
    end
    if anyCool then return "cooling", "source cooling down" end
    return "setup", text or NET.SETUP_TEXT
  end

  ---------------------------------------------------------------- start
  -- Consent, a key or a contact changed: forget the back-off and look again. A source going into or out of its
  -- cooldown only refreshes what core says.
  local function onNetEvent(ev)
    NET.refreshCore()
    if type(ev) == "table" and ev.type == "source" then return end
    for _, x in pairs(health) do
      if x.fails > 0 and x.nextAt > 0 then x.nextAt = 0 end
    end
    NET.poke()
  end
  if wum.events and wum.events.on then wum.events.on("melange.net", U.guard("net.event", onNetEvent)) end
  NET.refreshCore()
  wum.timers.every(1, U.guard("net.tick", function() NET.tick(os.time()) end))
end
