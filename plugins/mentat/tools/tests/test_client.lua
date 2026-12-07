local H = require("harness")

-- the normal start: one line, no error
do
  local _, mock, ns = H.load()
  H.check(ns.MAIN.ready, "the tables load")
  mock.advance(5)
  local info = mock.logsOf("info")
  H.check(#info == 1 and info[1]:find("1.0.0: catalogue in the registry, 6 levels, 10 personas", 1, true),
    "the catalogue line: " .. tostring(info[1]))
  H.check(#mock.logsOf("error") == 0 and #mock.logsOf("warn") == 0 and #mock.faults == 0, "no error")
end

-- the registry comes late
do
  local reg
  local _, mock, ns = H.load(function(_, m) reg, m.registry = m.registry, nil end)
  mock.advance(5)
  H.check(not ns.MAIN.catalog and #mock.logs == 0, "quiet while there is no registry")
  mock.registry = reg
  mock.advance(2)
  H.check(ns.MAIN.catalog and #mock.logsOf("info") == 1, "found when it comes")
end

-- it never comes, or holds another brain only
for _, reg in ipairs{{}, {ai = {{mod = "other", levels = {}, personas = {}}}}} do
  local _, mock = H.load(function(_, m) m.registry = reg end)
  mock.advance(120)
  H.check(#mock.logsOf("warn") == 1 and #mock.logsOf("error") == 0 and #mock.faults == 0,
    "one warning, then it stops looking")
end

-- an error in the registry never becomes a fault
do
  local _, mock = H.load(function(w) function w.rules.registry() error("boom") end end)
  mock.advance(120)
  H.check(#mock.faults == 0, "no fault")
end

-- a catalogue that does not fit the tables is reported
do
  local _, mock = H.load(function(_, m)
    table.insert(m.registry.ai[1].personas, {id = "stranger"})
    table.insert(m.registry.ai[1].levels, {level = 7})
  end)
  mock.advance(2)
  local e = table.concat(mock.logsOf("error"), "\n")
  H.check(e:find("persona stranger has no style", 1, true) and e:find("level 7 has no table", 1, true),
    "mismatch reported: " .. e)
end

-- a core without the rules API
do
  local wum, mock = H.load(function(w) w.rules = nil end)
  H.check(wum._mentatTest.ns == nil and #mock.logsOf("warn") == 1, "not started on an old core")
end

H.finish("client")
