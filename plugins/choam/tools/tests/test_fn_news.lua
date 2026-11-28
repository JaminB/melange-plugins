-- N, CN and TOP views (src/89_fn_news.lua) in the shell, on the news fixtures: rows, sources, the openLink click,
-- the refresh timer, the status line and failure without invented headlines.
local T = require("t")
local check = T.check
local HOTKEY = "Ctrl+Shift+T"

local function boot()
  local wum, mock, ns, env = T.boot({config = {debug = true}})
  mock.frontendCursor, mock.strictPointer, mock.cursorPos = true, true, {5, 5}
  mock.net.loadFixtures("tools/tests/fixtures/macro")
  mock.frame()
  return wum, mock, ns, env
end

local function texts(mock)
  local out = {}
  for _, c in ipairs(mock.drawOf("hudText")) do out[#out + 1] = tostring(c.args[3]) end
  return table.concat(out, "\n")
end

local function region(mock, id)
  for _, r in ipairs(mock.regions()) do
    if r.id == id then return r end
  end
end

local function settle(mock) mock.frames(10, 1); mock.frame() end

local function clickRow(mock, id)
  local r = region(mock, id)
  if not r then return false end
  local x, y = (r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2
  mock.press(x, y); mock.release(x, y); mock.frame(); mock.frame()
  return true
end

---------------------------------------------------------------- TOP: merged feeds, sources, openLink
do
  local wum, mock, ns, env = boot()
  local SHELL, FN = ns.SHELL, ns.FN
  check(FN.implemented("TOP") and FN.implemented("N") and FN.implemented("CN"), "N, CN and TOP have views")
  mock.hotkey(HOTKEY); mock.frame()
  check(env.CHOAM.exec("TOP", 1) == "TOP", "TOP runs")
  settle(mock)
  local txt = texts(mock)
  check(txt:find("Stocks rally as chip makers lead", 1, true), "a CNBC headline is listed")
  check(txt:find("Bond yields ease after jobs data", 1, true), "a MarketWatch headline is listed")
  check(txt:find("FOMC statement", 1, true), "a Fed headline is listed")
  check(txt:find("Federal Reserve", 1, true) and (txt:find("CNBC", 1, true) or txt:find("MarketWatch", 1, true)),
    "the source column names at least 2 sources")
  check(txt:find("NY TIME", 1, true) and txt:find("Not investment advice", 1, true), "header and footer")
  local st = SHELL.panel(1).status
  check(st and st.attribution and st.attribution:find("CNBC") and st.attribution:find("MarketWatch"),
    "the status line attributes the feeds: " .. tostring(st and st.attribution))
  local opened = {}
  wum.net.openLink = function(id) opened[#opened + 1] = id; return true end
  check(region(mock, "news.1.1") ~= nil, "a row claims a click region")
  ns.FN.newsState["p1"].items[1].linkId = 7   -- the mock gives no link ids; core does
  clickRow(mock, "news.1.1")
  check(#opened == 1 and opened[1] == 7, "a click opens the link by its id (" .. #opened .. ")")
  mock.frame(0.5)
  check(#opened == 1, "one click opens one page")
end

---------------------------------------------------------------- a story with no link id: no browser call
do
  local wum, mock, ns, env = boot()
  mock.hotkey(HOTKEY); mock.frame()
  env.CHOAM.exec("TOP", 1)
  settle(mock)
  local called = 0
  wum.net.openLink = function() called = called + 1; return true end
  ns.FN.newsState["p1"].items[1].linkId = nil
  mock.frame()
  clickRow(mock, "news.1.1")
  check(called == 0, "no link id: the browser is not asked")
  local toast = false
  for _, t in ipairs(ns.SHELL.toasts()) do
    if t.text:find("No link") then toast = true end
  end
  check(toast, "a toast says there is no link")
end

---------------------------------------------------------------- CN for a company: GDELT + HN + filtered RSS
do
  local wum, mock, ns, env = boot()
  ns.NET.news.gdeltReset()
  mock.hotkey(HOTKEY); mock.frame()
  check(env.CHOAM.exec("NVDA US Equity CN", 1) ~= nil, "CN runs")
  settle(mock)
  mock.frames(10, 1)
  local txt = texts(mock)
  check(txt:find("NVIDIA unveils a new accelerator", 1, true), "the company story is listed")
  check(not txt:find("Bond yields ease", 1, true), "a story that does not mention the company is filtered out")
  local st = ns.SHELL.panel(1).status
  check(st.attribution and st.attribution:find("GDELT") and st.attribution:find("Hacker News"),
    "GDELT and Hacker News are attributed: " .. tostring(st.attribution))
  local srcs, n = {}, 0
  for _, it in ipairs(ns.FN.newsState["p1"].items) do srcs[it.source or "?"] = true end
  for _ in pairs(srcs) do n = n + 1 end
  check(n >= 2, "at least two sources in the list (" .. n .. ")")
  check(ns.FN.newsName({name = "NVIDIA Corporation", ticker = "NVDA"}) == "NVIDIA", "the search name drops Corporation")
  check(ns.FN.newsName({name = "Apple Inc.", ticker = "AAPL"}) == "Apple", "and Inc.")
  check(ns.FN.newsName({ticker = "XYZ"}) == "XYZ", "no name: the ticker")
  local before = #mock.net.requests
  mock.frames(5, 0.2)
  check(#mock.net.requests == before, "a shown view does not poll before its interval")
  mock.frame(301)
  mock.frames(10, 1)
  check(#mock.net.requests > before, "after 5 minutes it refreshes")
end

---------------------------------------------------------------- N with no security is TOP; N with one is the company's
do
  local wum, mock, ns, env = boot()
  mock.hotkey(HOTKEY); mock.frame()
  env.CHOAM.exec("N", 1)
  env.CHOAM.exec("NVDA US Equity N", 2)
  check(ns.SHELL.panel(2).fn == "N", "N with a security is N")
  settle(mock)
  check(texts(mock):find("NVIDIA", 1, true), "N for NVDA shows NVIDIA stories")
end

---------------------------------------------------------------- failures: a message, never made-up headlines
do
  local wum, mock, ns, env = boot()
  mock.net.fixtures = {}
  mock.hotkey(HOTKEY); mock.frame()
  env.CHOAM.exec("TOP", 1)
  settle(mock)
  local txt = texts(mock)
  check(txt:find("No headlines", 1, true), "no feed answered: says so")
  check(not txt:find("Stocks rally", 1, true), "nothing invented")
end

---------------------------------------------------------------- the frame cost
do
  local wum, mock, ns, env = boot()
  mock.hotkey(HOTKEY); mock.frame()
  env.CHOAM.exec("TOP", 1)
  settle(mock)
  mock.frame()
  check(mock.instructionCount < 100000, "a TOP frame stays cheap (" .. mock.instructionCount .. ")")
end

T.finish("test_fn_news")
