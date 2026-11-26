-- CHOAM.probe (src/36_probe.lua): the debug hook the live checks use, run on the fixtures.
local T = require("t")
local check = T.check

local wum, mock, ns, env = T.boot({config = {debug = true}})
local CHOAM = env.CHOAM
mock.net.loadFixtures("tools/tests/fixtures/macro")
mock.net.fixture("sec-data", "/api/xbrl/companyconcept/", function() return nil end)

check(CHOAM and type(CHOAM.probe) == "function", "CHOAM.probe exists")
local function run(name, arg, frames)
  local ok = CHOAM.probe(name, arg)
  check(ok == true, name .. " starts")
  check(CHOAM.probed[name] == "pending" or CHOAM.probed[name] ~= nil, name .. " has a state")
  mock.frames(frames or 12, 1)
  return CHOAM.probed[name]
end

local expect = {
  curve = "^ok date=2026%-11%-17 tenors=13 .*snaps=1W=2026%-11%-10,1M=2026%-10%-16,1Y=2025%-11%-17$",
  ecb = "^ok date=2026%-11%-17",
  ecbfx = "^ok date=2026%-11%-17 prev=2026%-11%-16 EURUSD=1%.0840",
  fx = "^ok date=2026%-11%-17 prev=2026%-11%-16 EURUSD=1%.0840",
  rates = "^ok SOFR=4%.05@2026%-11%-17 EFFR=3%.88@2026%-11%-17 OBFR=3%.87@2026%-11%-17$",
  bills = "^ok date=2026%-10%-31 bills=3%.910",
  eco = "^ok CPIAUCSL=",
  dates = "^ok n=3 newest=2026%-12%-10$",
  top = "^ok items=6 ",
  hn = "^ok items=3 ",
  wiki = "^ok Nvidia: Nvidia Corporation",
  tickers = "^ok entries=9 NVDA cik=1045810 NVID%->NVDA$",
  search = "^ok NVDA visited=",
  filings = "^ok NVIDIA CORP filings=4 newest=10%-Q 2026%-11%-20$",
  facts = "^ok concepts=3 revenue%(Q%)=57000000000@2026%-10%-25$",
  sec = "^sec%-data=ok sec%-files=ok$",
}
for _, name in ipairs{"curve", "ecb", "ecbfx", "fx", "rates", "bills", "eco", "dates", "top", "hn", "wiki", "tickers", "search",
  "filings", "facts", "sec"} do
  local r = run(name, nil, 40)
  check(type(r) == "string" and r:find(expect[name]), name .. ": " .. tostring(r))
end
local g = run("gdelt", "NVIDIA", 8)
check(g and g:find("^ok items=3 first=example"), "gdelt: " .. tostring(g))
local c = run("company", "NVIDIA", 20)
check(c and c:find("^ok items=") and c:find("gdelt=ok") and c:find("hn=ok"), "company: " .. tostring(c))

check(CHOAM.probe("nope") == false, "unknown probe")
mock.net.sourceState["sec-data"] = "needs-contact"
local nc = run("filings", nil, 3)
check(nc and nc:find("^error: needs%-contact"), "needs-contact shows as an error line: " .. tostring(nc))

local _, mock2, _, env2 = T.boot()
check(env2.CHOAM.probe("curve") == false, "off without Debug hooks")

T.finish("test_probe")
