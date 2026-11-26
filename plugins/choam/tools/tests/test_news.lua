-- NET.news and NET.wiki (src/34_src_news.lua): merging, deduplication, sorting, the GDELT spacing, Hacker News, RSS and
-- Wikipedia on fixtures.
local T = require("t")
local wum, mock, ns = T.boot()
local NET = ns.NET
local NEWS, WIKI = NET.news, NET.wiki
local check = T.check

mock.net.loadFixtures("tools/tests/fixtures/macro")

local function settle(n) mock.frames(n or 6, 1) end
local function nowSec() return mock.epoch + math.floor(mock.now) end

---------------------------------------------------------------- merge: dedupe and sort (pure)
do
  local a = {{id = "1", title = "Stocks rally as chip makers lead", published = 100, source = "A"},
             {id = "2", title = "No time here", source = "A"}}
  local b = {{id = "3", title = "STOCKS RALLY, as chip makers lead!", published = 90, source = "B", linkId = 7, link = "https://b/1"},
             {id = "4", title = "Bonds ease", published = 200, source = "B"},
             {id = "5", title = "   ", published = 300},
             {id = "6", published = 400}}
  local m = NEWS.merge({a, b})
  check(#m == 3, "three stories after dropping the duplicate and two empty titles: " .. #m)
  check(m[1].title == "Bonds ease" and m[2].title:find("^Stocks") and m[3].title == "No time here", "newest first, no time last")
  check(m[2].source == "A" and m[2].seen == 2, "the first list's copy stays and counts the other")
  check(m[2].linkId == 7 and m[2].link == "https://b/1", "a copy with a link fills in a missing one")
  check(m[2].published == 100, "the kept time is the first copy's")
  -- ties keep the order the lists gave; a limit cuts the tail
  local t = NEWS.merge({{{title = "x one", published = 5}, {title = "y two", published = 5}, {title = "z three", published = 5}}}, {limit = 2})
  check(#t == 2 and t[1].title == "x one" and t[2].title == "y two", "stable ties and a limit")
  check(a[1].seen == nil, "the inputs are not changed")
  check(NEWS.normTitle("  Hello,   WORLD! ") == "hello world", "normTitle")
  local f = NEWS.filterByName({{title = "Nvidia up"}, {title = "Other", summary = "about NVDA shares"}, {title = "Nope"}}, {"nvidia", "nvda"})
  check(#f == 2, "filterByName looks at the title and the summary")
end

---------------------------------------------------------------- RSS feeds merged
do
  local items, status
  NEWS.fetchTop(function(i, s) items, status = i, s end)
  settle()
  check(items and status, "the feeds arrive")
  check(status.fed == "ok" and status.cnbc == "ok" and status.marketwatch == "ok" and status.sec == "ok", "all four feeds ok")
  local titles = {}
  for _, it in ipairs(items) do titles[#titles + 1] = it.title end
  check(#items == 6, "six stories from eight items: " .. table.concat(titles, " | "))
  check(items[1].title == "Stocks rally as chip makers lead" and items[1].source == "CNBC" and items[1].seen == 2,
    "the story two feeds carry is one, with the earlier-listed feed's copy")
  check(items[2].title == "Bond yields ease after jobs data", "second by time")
  local fomc
  for _, it in ipairs(items) do
    if it.title:find("FOMC") then fomc = it end
  end
  check(fomc and fomc.source == "Federal Reserve" and fomc.seen == 2, "punctuation does not make a different story")
  check(items[#items].title == "An item with no time" and items[#items].published == nil, "no time sorts last")
  check(items[1].linkId == nil and items[1].link:find("^https://www%.cnbc%.com"), "link text for display; no link id when core gave none")
  for i = 2, #items do
    check((items[i - 1].published or -1) >= (items[i].published or -1), "sorted at " .. i)
  end

  -- one feed needs the SEC contact: the rest still arrive
  mock.net.sourceState["rss-sec"] = "needs-contact"
  local i2, s2
  NEWS.fetchFeeds(function(i, s) i2, s2 = i, s end)
  settle()
  check(s2.sec == "needs-contact" and s2.fed == "ok" and #i2 == 5, "needs-contact skips only that feed")
  mock.net.sourceState["rss-sec"] = nil

  -- a chosen subset, and a real core link id
  mock.net.fixture("rss-fed", "press_all", {title = "x", items = {{title = "With id", linkId = 42, link = "https://www.federalreserve.gov/a", published = 1}}})
  table.insert(mock.net.fixtures, 1, table.remove(mock.net.fixtures))
  local i3
  NEWS.fetchFeeds(function(i) i3 = i end, {feeds = {"fed"}})
  settle()
  check(i3 and #i3 == 1 and i3[1].linkId == 42, "the link id core minted is kept")
  table.remove(mock.net.fixtures, 1)

  -- all feeds failing is an empty list with a status each
  for _, id in ipairs({"rss-fed", "rss-sec", "rss-cnbc", "rss-marketwatch"}) do mock.net.failNext(id, {error = "timeout"}) end
  local i4, s4
  NEWS.fetchFeeds(function(i, s) i4, s4 = i, s end)
  settle()
  check(#i4 == 0 and s4.fed == "timeout" and s4.cnbc == "timeout", "every feed failing: nothing, and why")
end

---------------------------------------------------------------- GDELT
do
  check(NEWS.gdeltQuery('NVIDIA "Corp"') == '"NVIDIA Corp" sourcelang:english', "the query shape")
  local arts = NEWS.parseGdelt({articles = {
    {url = "https://e.com/a", title = "T1", seendate = "20261117T093000Z", domain = "e.com"},
    {url = "https://e.com/b", title = "", seendate = "20261117T093000Z"},
    {title = "No url", seendate = "bad"}}}, {["https://e.com/a"] = 11})
  check(#arts == 2 and arts[1].linkId == 11 and arts[1].source == "e.com", "linkIds come from the result's map by url")
  check(arts[1].published == 1794907800, "seendate is UTC: " .. tostring(arts[1].published))
  check(arts[2].published == nil and arts[2].linkId == nil, "a bad date and no url")
  check(#NEWS.parseGdelt({}, nil) == 0, "an empty answer ({}) has no articles")

  local before = #mock.net.requests
  local got = {}
  local function ask(q, tag)
    NEWS.gdelt(q, {max = 10}, function(items, err) got[tag] = {items = items, err = err} end)
  end
  local t0 = nowSec()
  ask('"NVIDIA" sourcelang:english', "a")
  ask('"Apple" sourcelang:english', "b")
  ask('"NVIDIA" sourcelang:english', "a2")     -- the same query joins the queued one
  ask('"Tesla" sourcelang:english', "c")
  check(NEWS.gdeltQueued() == 2, "the first started at once, one joined, two wait: " .. NEWS.gdeltQueued())
  check(#mock.net.requests - before == 1, "one request out at once")
  local r = mock.net.requests[before + 1]
  check(r.source == "gdelt-doc" and r.query.mode == "artlist" and r.query.format == "json" and r.query.sort == "datedesc"
    and r.query.maxrecords == "10" and r.query.timespan == "1d", "query keys")
  for _ = 1, 5 do mock.frame(1) end
  check(#mock.net.requests - before == 1, "nothing more inside the first 6 seconds")
  check(got.a and got.a.items and #got.a.items == 3 and got.a2 and got.a2.items == got.a.items, "the answer reaches both callers")
  mock.frame(1)
  check(#mock.net.requests - before == 2, "the second goes out at 6 s")
  for _ = 1, 5 do mock.frame(1) end
  check(#mock.net.requests - before == 2, "and the third waits again")
  mock.frame(1)
  check(#mock.net.requests - before == 3, "the third at 12 s")
  settle(3)
  check(got.b and got.c, "all callers answered")
  local s = NEWS.gdeltStarts
  local n = #s
  check(s[n - 1] - s[n - 2] >= 6 and s[n] - s[n - 1] >= 6, "start times are 6 s or more apart")
  check(s[n - 2] - t0 <= 1, "and the first was not delayed")
  check(NEWS.gdeltQueued() == 0, "queue empty")
  -- the poll timer stops when nothing waits (no timers left from this module)
  local frames = #mock.net.requests
  mock.frames(10, 1)
  check(#mock.net.requests == frames, "idle after the queue drains")

  -- an error does not break the spacing, and a refusal does not use the slot
  mock.net.failNext("gdelt-doc", {error = "rate", retryAfter = 30})
  ask('"Err" sourcelang:english', "e")
  settle(2)
  check(got.e and got.e.err and got.e.err.error == "rate", "a rate error reaches the caller")
  local after = #mock.net.requests
  ask('"After" sourcelang:english', "f")
  mock.frames(20, 1)
  check(#mock.net.requests == after, "retryAfter holds the next request back (20 s of 30)")
  mock.frames(12, 1)
  check(#mock.net.requests == after + 1, "then it goes")
  settle(3)
  mock.frames(8, 1)
  mock.net.sourceState["gdelt-doc"] = "needs-key"
  ask('"Refused" sourcelang:english', "g")
  ask('"Refused2" sourcelang:english', "h")
  check(got.g and got.g.err and got.g.err.setup and got.h and got.h.err and got.h.err.setup, "refusals answer at once")
  mock.net.sourceState["gdelt-doc"] = nil

  -- a full queue drops the oldest
  NEWS.gdeltReset()
  local dropped
  NEWS.gdelt("q0", {}, function(_, e) dropped = e end)   -- starts at once
  for i = 1, NEWS.MAX_QUEUE + 1 do NEWS.gdelt("q" .. i, {}, function() end) end
  check(NEWS.gdeltQueued() == NEWS.MAX_QUEUE, "the queue is capped")
  NEWS.gdeltReset()
  mock.frames(3, 1)
end

---------------------------------------------------------------- Hacker News
do
  local items
  NEWS.hn("NVIDIA", function(i) items = i end)
  settle()
  check(items and #items == 3, "three stories")
  check(items[1].id == "hn:9001" and items[1].published == 1795001000 and items[1].source == "Hacker News", "first story")
  check(items[2].link == "https://news.ycombinator.com/item?id=9002", "a story without a url links to its HN page")
  check(items[3].title == "Ask HN: GPU prices" and items[3].link == "https://example.org/gpu", "story_title and story_url")
  local r = mock.net.requests[#mock.net.requests]
  check(r.source == "hn-algolia" and r.path == "/api/v1/search_by_date" and r.query.tags == "story" and r.query.hitsPerPage == "20", "request")
end

---------------------------------------------------------------- company news: GDELT + HN + filtered feeds
do
  NEWS.gdeltReset()
  local items, status
  NEWS.fetchCompany({name = "NVIDIA", names = {"nvidia", "nvda"}}, function(i, s) items, status = i, s end)
  settle(8)
  check(items and status.gdelt == "ok" and status.hn == "ok" and status.fed == "ok", "all parts answered: " .. tostring(status and status.gdelt))
  local first
  for _, it in ipairs(items) do
    if it.title == "NVIDIA unveils a new accelerator" then first = it end
  end
  check(first and first.seen == 2, "GDELT and HN carry one story: seen twice")
  local hasRss = false
  for _, it in ipairs(items) do
    if it.title == "Stocks rally as chip makers lead" then hasRss = true end
    check(it.title ~= "Bond yields ease after jobs data", "a feed item that does not mention the company is left out")
  end
  check(hasRss, "a feed item that mentions it in the summary is in")
  for i = 2, #items do
    check((items[i - 1].published or -1) >= (items[i].published or -1), "sorted at " .. i)
  end
end

---------------------------------------------------------------- Wikipedia
do
  check(WIKI.encodeTitle("NVIDIA Corp.") == "NVIDIA_Corp.", "spaces become underscores")
  check(WIKI.encodeTitle("AT&T / Co?") == "AT%26T_%2F_Co%3F", "reserved characters are percent-encoded")
  check(WIKI.encodeTitle("Nestlé") == "Nestl%C3%A9", "UTF-8 bytes are percent-encoded")
  local s
  WIKI.summary("Nvidia", function(x) s = x end)
  settle()
  check(s and s.title == "Nvidia" and s.description == "American technology company" and s.url == "https://en.wikipedia.org/wiki/Nvidia", "summary fields")
  check(s.extract:find("^Nvidia Corporation") and s.license:find("CC BY%-SA"), "extract and attribution")
  local e
  WIKI.summary("   ", function(_, err) e = err end)
  check(e and e.error == "path", "an empty title is refused before any request")
  mock.net.fixture("wikipedia-summary", "summary/Odd", {title = "x"})
  table.insert(mock.net.fixtures, 1, table.remove(mock.net.fixtures))
  local e2
  WIKI.summary("Odd", function(_, err) e2 = err end)
  settle()
  check(e2 and e2.error == "decode", "an answer without an extract")
end

T.finish("test_news")
