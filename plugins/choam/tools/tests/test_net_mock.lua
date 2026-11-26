-- The wum.net and wum.json fakes in mock_wum.lua: what later tasks' tests replay fixtures through.
local T = require("t")
local wum, mock, ns = T.boot()
local check = T.check

check(wum.net and wum.json, "the mock has wum.net and wum.json")
check(wum.json.null ~= nil and type(wum.json.decode) == "function", "wum.json.null and decode")
local v = wum.json.decode('{"a":null,"b":[1,2]}')
check(v.a == wum.json.null and v.b[2] == 2, "decode maps null to the sentinel")
check(wum.json.decode("{bad") == nil, "decode returns nil on bad JSON")

mock.net.loadFixtures("tools/tests/fixtures/net")
check(#mock.net.fixtures == 2, "two fixtures loaded")

-- a fixture replays one frame later
local got
local id = wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA", query = {range = "1d"}, ttl = 60},
  function(res) got = res end)
check(id ~= nil, "fetch returns an id")
check(got == nil, "nothing is delivered before the frame")
mock.frame()
check(got and got.ok and got.status == 200 and got.source == "yahoo-chart", "the fixture is delivered")
check(got.data.chart.result[1].meta.symbol == "NVDA", "the decoded tree arrives")
check(got.data.chart.error == wum.json.null, "JSON null arrives as wum.json.null")
check(got.data.chart.result[1].indicators.quote[1].close[3] == wum.json.null, "nulls inside arrays too")
check(got.fetchedAt >= mock.epoch and got.stale == false and got.cached == false, "result fields")
check(mock.net.requests[1].query.range == "1d", "the request is recorded with its query")

-- csv fixtures
local csv
wum.net.fetch("treasury-rates",
  {path = "/resource-center/data-chart-center/interest-rates/daily-treasury-rates.csv/2026/all", decode = "csv"},
  function(res) csv = res end)
mock.frame()
check(csv and csv.ok and csv.data.header[3] == "10 Yr" and csv.data.rows[1][3] == 4.5, "the csv fixture")

-- refusals before anything is queued
local nid, why = wum.net.fetch("bls", {path = "/x"}, function() end)
check(nid == nil and why == "undeclared", "an undeclared source is refused: " .. tostring(why))
nid, why = wum.net.fetch("yahoo-chart", {query = {}}, function() end)
check(nid == nil and why == "path", "a missing path is refused")
check(not pcall(wum.net.fetch, "yahoo-chart", "nope", function() end), "wrong argument types raise")
mock.net.setAvailable(false, "consent")
nid, why = wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA"}, function() end)
check(nid == nil and why == "consent", "consent is reported: " .. tostring(why))
local avail, reason = wum.net.available()
check(avail == false and reason == "consent", "available() says why")
mock.net.setAvailable(true)
mock.net.sourceState["yahoo-chart"] = "needs-key"
nid, why = wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA"}, function() end)
check(nid == nil and why == "needs-key", "needs-key is refused")
mock.net.sourceState["yahoo-chart"] = nil

-- failures and unmatched paths
local failed
mock.net.failNext("yahoo-chart", {error = "rate", retryAfter = 30})
wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA"}, function(res) failed = res end)
mock.frame()
check(failed and failed.ok == false and failed.error == "rate" and failed.retryAfter == 30, "failNext")
local none
wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/UNKNOWN"}, function(res) none = res end)
mock.frame()
check(none and none.ok == false and none.error == "network", "an unmatched path fails like a network error")

-- cancel, delay, busy
local cancelled = false
local cid = wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA"}, function() cancelled = true end)
check(wum.net.cancel(cid) == true and wum.net.cancel(cid) == false, "cancel is once")
mock.frame()
check(not cancelled, "a cancelled request is never delivered")
mock.net.delay = 3
local late
wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA"}, function(res) late = res end)
mock.frame()
mock.frame()
check(late == nil, "a delayed request is not delivered early")
mock.frame()
check(late and late.ok, "a delayed request arrives after its delay")
for _ = 1, 16 do wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA"}, function() end) end
nid, why = wum.net.fetch("yahoo-chart", {path = "/v8/finance/chart/NVDA"}, function() end)
check(nid == nil and why == "busy", "16 queued is the limit")
mock.net.flush()

-- sources lists exactly the declared ones
local list = wum.net.sources()
check(#list == 21 and list[1].id == "yahoo-chart" and list[1].state == "ok", "sources() mirrors spice.json")

T.finish("test_net_mock")
