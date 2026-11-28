-- NET.news and NET.wiki (src/34_src_news.lua): news adapters and the Wikipedia summary.
--
--   NET.news.gdelt(query, opts, cb)   GDELT artlist, queued: one request per 6 s (GDELT asks for one per 5 s); a second
--                                     identical query joins the queued one. cb(items | nil, err)
--   NET.news.hn(query, cb)            Hacker News stories through Algolia
--   NET.news.fetchFeeds(cb, opts)     the RSS feeds merged, deduplicated and sorted: cb(items, status) once all have
--                                     answered (status[feedId] = "ok" | an error such as "needs-contact")
--   NET.news.fetchTop(cb, opts)       the same, for TOP (Fed, SEC, CNBC, MarketWatch)
--   NET.news.fetchCompany(spec, cb)   GDELT + Hacker News + the feeds filtered by name, merged. spec = {name,
--                                     queries = {"NVIDIA"}, names = {"nvidia", "nvda"}}
--   NET.news.merge(lists, opts)       pure: flatten, deduplicate by title, sort newest first
--   NET.wiki.summary(title, cb)       Wikipedia REST summary: {title, description, extract, url, license}
-- A News item is {id, title, source, published (unix UTC | nil), link (text for display), linkId (core's opaque id for
-- NET.openLink, nil when core gave none), summary?, feed?, tone?}.
do
  local SRC = NET.src
  local NEWS, WIKI = {}, {}
  NET.news, NET.wiki = NEWS, WIKI
  local num, str = SRC.num, SRC.str

  NEWS.GDELT_SPACING = 6
  NEWS.MAX_QUEUE = 8
  NEWS.FEEDS = {
    {id = "fed", source = "rss-fed", path = "/feeds/press_all.xml", label = "Federal Reserve"},
    {id = "sec", source = "rss-sec", path = "/news/pressreleases.rss", label = "SEC"},
    {id = "cnbc", source = "rss-cnbc", path = "/id/100003114/device/rss/rss.html", label = "CNBC"},
    {id = "marketwatch", source = "rss-marketwatch", path = "/public/rss/mw_topstories", label = "MarketWatch"},
  }

  ---------------------------------------------------------------- merge: dedupe and sort
  local function normTitle(t)
    return (t:lower():gsub("[^%w]+", " "):gsub("^ ", ""):gsub(" $", ""))
  end
  NEWS.normTitle = normTitle

  -- lists = {{items...}, {items...}} in order of preference. Two items with the same normalised title are one story:
  -- the first one stays (one that has a link replaces one that has none) and `seen` counts the others. Newest first;
  -- items without a time go last; a tie keeps the order the lists gave. opts.limit cuts the result.
  function NEWS.merge(lists, opts)
    opts = opts or {}
    local byKey, out, n = {}, {}, 0
    for _, list in ipairs(lists) do
      for _, it in ipairs(list or {}) do
        if type(it.title) == "string" and it.title ~= "" then
          local key = normTitle(it.title)
          if key ~= "" then
            local at = byKey[key]
            if not at then
              n = n + 1
              local c = {}
              for k, v in pairs(it) do c[k] = v end
              c.seen, c.order = 1, n
              byKey[key] = c
              out[#out + 1] = c
            else
              at.seen = at.seen + 1
              if not at.linkId and it.linkId then
                at.linkId, at.link = it.linkId, it.link
              end
              if not at.published and it.published then at.published = it.published end
            end
          end
        end
      end
    end
    table.sort(out, function(a, b)
      local x, y = a.published or -1, b.published or -1
      if x ~= y then return x > y end
      return a.order < b.order
    end)
    if opts.limit and #out > opts.limit then
      for i = #out, opts.limit + 1, -1 do out[i] = nil end
    end
    return out
  end

  -- items whose title or summary holds one of the names (lower case, plain text)
  function NEWS.filterByName(items, names)
    local out = {}
    for _, it in ipairs(items) do
      local hay = ((it.title or "") .. " " .. (it.summary or "")):lower()
      for _, n in ipairs(names) do
        if hay:find(n:lower(), 1, true) then
          out[#out + 1] = it
          break
        end
      end
    end
    return out
  end

  ---------------------------------------------------------------- GDELT
  -- "20261125T013000Z" -> unix UTC
  local function gdeltTime(s)
    local y, mo, d, h, mi, se = (str(s) or ""):match("^(%d%d%d%d)(%d%d)(%d%d)T(%d%d)(%d%d)(%d%d)Z$")
    if not y then return nil end
    local days = U.daysFromCivil(tonumber(y), tonumber(mo), tonumber(d))
    return days * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(se)
  end

  function NEWS.parseGdelt(data, linkIds)
    local out = {}
    if type(data) ~= "table" or type(data.articles) ~= "table" then return out end
    for _, a in ipairs(data.articles) do
      if type(a) == "table" and str(a.title) and str(a.title) ~= "" then
        local url = str(a.url)
        out[#out + 1] = {id = url or a.title, title = a.title, source = str(a.domain) or "GDELT",
          published = gdeltTime(a.seendate), link = url, linkId = url and linkIds and linkIds[url] or nil,
          feed = "gdelt"}
      end
    end
    return out
  end

  -- the GDELT query for a company name: "NVIDIA" sourcelang:english
  function NEWS.gdeltQuery(name)
    name = tostring(name):gsub('[%c"]', ""):gsub("%s+", " ")
    return '"' .. name .. '" sourcelang:english'
  end

  local gd = {queue = {}, lastAt = nil, busy = false, timer = nil, cur = nil}
  NEWS.gdeltStarts = {}   -- the os.time() of every request this session (tests and the SRC page read it)

  local function gdStop()
    if gd.timer then
      wum.timers.cancel(gd.timer)
      gd.timer = nil
    end
  end

  local pump
  local function gdStart(e, now)
    gd.busy, gd.lastAt, gd.cur = true, now, e
    NEWS.gdeltStarts[#NEWS.gdeltStarts + 1] = now
    SRC.call("gdelt-doc", {
      path = "/api/v2/doc/doc", ttl = 300,
      query = {query = e.query, mode = "artlist", maxrecords = tostring(e.max), format = "json", sort = "datedesc",
        timespan = e.timespan},
    }, function(res)
      gd.busy, gd.cur = false, nil
      local items, err
      if res.ok then
        items = NEWS.parseGdelt(res.data, res.linkIds)
        if type(res.data) ~= "table" then items, err = nil, {ok = false, error = "decode"} end
      else
        err = res
        -- a refusal never reached the network: it does not use up the slot
        if res.setup then gd.lastAt = nil end
        if type(res.retryAfter) == "number" then gd.lastAt = math.max(gd.lastAt or 0, os.time() + res.retryAfter - NEWS.GDELT_SPACING) end
      end
      for _, cb in ipairs(e.cbs) do cb(items, err) end
      pump()
    end)
  end

  pump = function()
    if gd.busy then return end
    if #gd.queue == 0 then return gdStop() end
    local now = os.time()
    if gd.lastAt and now < gd.lastAt + NEWS.GDELT_SPACING then return end
    gdStart(table.remove(gd.queue, 1), now)
  end
  NEWS.pumpGdelt = pump

  -- opts = {max = 25, timespan = "1d"}
  function NEWS.gdelt(query, opts, cb)
    opts = opts or {}
    local max = math.max(1, math.min(50, opts.max or 25))
    local timespan = opts.timespan or "1d"
    for _, e in ipairs({gd.cur or false, table.unpack(gd.queue)}) do
      if e and e.query == query and e.max == max and e.timespan == timespan then
        e.cbs[#e.cbs + 1] = cb
        return
      end
    end
    if #gd.queue >= NEWS.MAX_QUEUE then
      local dropped = table.remove(gd.queue, 1)
      for _, f in ipairs(dropped.cbs) do f(nil, {ok = false, error = "cancelled"}) end
    end
    gd.queue[#gd.queue + 1] = {query = query, max = max, timespan = timespan, cbs = {cb}}
    if not gd.timer then gd.timer = wum.timers.every(1, U.guard("gdelt.pump", pump)) end
    pump()
  end

  function NEWS.gdeltQueued() return #gd.queue end
  function NEWS.gdeltReset()
    for _, e in ipairs(gd.queue) do
      for _, f in ipairs(e.cbs) do f(nil, {ok = false, error = "cancelled"}) end
    end
    gd.queue, gd.lastAt, gd.busy, gd.cur = {}, nil, false, nil
    gdStop()
  end

  ---------------------------------------------------------------- Hacker News (Algolia)
  function NEWS.parseHn(data, linkIds)
    local out = {}
    if type(data) ~= "table" or type(data.hits) ~= "table" then return out end
    for _, h in ipairs(data.hits) do
      if type(h) == "table" then
        local title = str(h.title) or str(h.story_title)
        local oid = str(h.objectID) or (num(h.objectID) and tostring(num(h.objectID)))
        if title and title ~= "" and oid then
          local link = str(h.url) or str(h.story_url) or ("https://news.ycombinator.com/item?id=" .. oid)
          out[#out + 1] = {id = "hn:" .. oid, title = title, source = "Hacker News", published = num(h.created_at_i),
            link = link, linkId = linkIds and linkIds[link] or nil, feed = "hn", points = num(h.points)}
        end
      end
    end
    return out
  end

  function NEWS.hn(query, cb)
    SRC.call("hn-algolia", {
      path = "/api/v1/search_by_date", ttl = 300,
      query = {query = tostring(query):gsub("[%c]", ""):sub(1, 200), tags = "story", hitsPerPage = "20"},
    }, function(res)
      if not res.ok then return cb(nil, res) end
      cb(NEWS.parseHn(res.data, res.linkIds))
    end)
  end

  ---------------------------------------------------------------- RSS
  function NEWS.parseRss(data, feed)
    local out = {}
    if type(data) ~= "table" or type(data.items) ~= "table" then return out end
    for _, it in ipairs(data.items) do
      if type(it) == "table" and str(it.title) and it.title ~= "" then
        local link = str(it.link)
        out[#out + 1] = {id = link or (feed.id .. ":" .. it.title), title = it.title, source = feed.label,
          published = num(it.published), link = link, linkId = num(it.linkId) and it.linkId > 0 and it.linkId or nil,
          summary = str(it.summary), feed = feed.id}
      end
    end
    return out
  end

  -- opts = {feeds = {"fed", "cnbc"} (default all), limit = 60, onPartial = fn(items)}
  function NEWS.fetchFeeds(cb, opts)
    opts = opts or {}
    local want
    if opts.feeds then
      want = {}
      for _, id in ipairs(opts.feeds) do want[id] = true end
    end
    local lists, status, starts = {}, {}, {}
    for i, feed in ipairs(NEWS.FEEDS) do
      if not want or want[feed.id] then
        starts[#starts + 1] = function(done)
          SRC.call(feed.source, {path = feed.path, decode = "rss", ttl = 300}, function(res)
            if res.ok then
              lists[i] = NEWS.parseRss(res.data, feed)
              status[feed.id] = "ok"
              if opts.onPartial then opts.onPartial(NEWS.merge(lists, {limit = opts.limit or 60})) end
            else
              status[feed.id] = res.error or "error"
            end
            done()
          end)
        end
      end
    end
    local order = {}
    SRC.all(starts, function()
      for i = 1, #NEWS.FEEDS do order[#order + 1] = lists[i] or {} end
      cb(NEWS.merge(order, {limit = opts.limit or 60}), status)
    end)
  end

  function NEWS.fetchTop(cb, opts) return NEWS.fetchFeeds(cb, opts) end

  -- GDELT and Hacker News for the company, plus the feeds filtered by the names. cb(items, status) where status has
  -- gdelt, hn and one entry per feed.
  function NEWS.fetchCompany(spec, cb)
    local queries = spec.queries or {spec.name}
    local names = spec.names or {spec.name}
    local lists, status, starts = {{}, {}, {}}, {}, {}
    starts[#starts + 1] = function(done)
      NEWS.gdelt(NEWS.gdeltQuery(queries[1]), {max = spec.max or 25}, function(items, err)
        lists[1] = items or {}
        status.gdelt = err and (err.error or "error") or "ok"
        done()
      end)
    end
    starts[#starts + 1] = function(done)
      NEWS.hn(queries[1], function(items, err)
        lists[2] = items or {}
        status.hn = err and (err.error or "error") or "ok"
        done()
      end)
    end
    starts[#starts + 1] = function(done)
      NEWS.fetchFeeds(function(items, st)
        lists[3] = NEWS.filterByName(items, names)
        for k, v in pairs(st) do status[k] = v end
        done()
      end)
    end
    SRC.all(starts, function() cb(NEWS.merge(lists, {limit = spec.limit or 50}), status) end)
  end

  ---------------------------------------------------------------- Wikipedia
  local function pct(c) return ("%%%02X"):format(c:byte()) end

  function WIKI.encodeTitle(title)
    title = tostring(title):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", "_")
    return (title:gsub("[^%w_%-%.~%(%)]", pct))
  end

  function WIKI.summary(title, cb)
    local enc = WIKI.encodeTitle(title)
    if enc == "" or #enc > 120 then return cb(nil, {ok = false, error = "path"}) end
    SRC.call("wikipedia-summary", {path = "/api/rest_v1/page/summary/" .. enc, ttl = 3600}, function(res)
      if not res.ok then return cb(nil, res) end
      local d = res.data
      if type(d) ~= "table" or not str(d.extract) then return cb(nil, {ok = false, error = "decode"}) end
      local url = type(d.content_urls) == "table" and type(d.content_urls.desktop) == "table" and str(d.content_urls.desktop.page)
      cb({title = str(d.title) or title, description = str(d.description), extract = d.extract:sub(1, 900), url = url,
        license = "Wikipedia, CC BY-SA 4.0", fetchedAt = res.fetchedAt})
    end)
  end
end
