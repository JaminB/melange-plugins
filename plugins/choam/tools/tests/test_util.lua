-- U (src/10_util.lua): New York time with daylight saving, market status, number and date formats, helpers.
local T = require("t")
local wum, mock, ns = T.boot()
local U = ns.U
local check = T.check

local function eq(a, b, what) check(a == b, what .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

---------------------------------------------------------------- DST boundaries (instants computed independently)
-- start: second Sunday of March at 07:00 UTC; end: first Sunday of November at 06:00 UTC
local BOUNDS = {
  {year = 2025, start = 1741503600, stop = 1762063200},
  {year = 2026, start = 1772953200, stop = 1793512800},
  {year = 2027, start = 1805007600, stop = 1825567200},
}
for _, b in ipairs(BOUNDS) do
  check(not U.nyIsDst(b.start - 1), b.year .. ": still standard time one second before the start")
  check(U.nyIsDst(b.start), b.year .. ": daylight time at the start")
  check(U.nyIsDst(b.stop - 1), b.year .. ": still daylight time one second before the end")
  check(not U.nyIsDst(b.stop), b.year .. ": standard time at the end")
  eq(U.nyOffset(b.start - 1), -18000, b.year .. " offset before start")
  eq(U.nyOffset(b.start), -14400, b.year .. " offset at start")
  eq(U.nyOffset(b.stop - 1), -14400, b.year .. " offset before end")
  eq(U.nyOffset(b.stop), -18000, b.year .. " offset at end")
  -- the wall clock jumps 02:00 -> 03:00 in spring and 02:00 -> 01:00 in autumn
  eq(U.nyFormat(b.start - 1, "%H:%M:%S %Z"), "01:59:59 EST", b.year .. " last second before spring forward")
  eq(U.nyFormat(b.start, "%H:%M:%S %Z"), "03:00:00 EDT", b.year .. " first second after spring forward")
  eq(U.nyFormat(b.stop - 1, "%H:%M:%S %Z"), "01:59:59 EDT", b.year .. " last second before fall back")
  eq(U.nyFormat(b.stop, "%H:%M:%S %Z"), "01:00:00 EST", b.year .. " first second after fall back")
  -- mid-winter and mid-summer
  check(not U.nyIsDst(b.start - 40 * 86400), b.year .. ": February is standard time")
  check(U.nyIsDst(b.start + 120 * 86400), b.year .. ": July is daylight time")
end
-- the year changes at UTC midnight while New York is still on the 31st
eq(U.nyFormat(1798761600, "%Y-%m-%d %H:%M"), "2026-12-31 19:00", "2027-01-01 00:00 UTC is 19:00 on the 31st")
eq(U.nyFormat(1700000000, "%Y-%m-%d %H:%M %Z"), "2023-11-14 17:13 EST", "a known instant in winter")
eq(U.nyFormat(1720000000, "%Y-%m-%d %H:%M %Z"), "2024-07-03 05:46 EDT", "a known instant in summer")

-- wall-clock time back to UTC
eq(U.nyToUtc(2026, 1, 15, 9, 30), 1768487400, "09:30 EST is 14:30 UTC")
eq(U.nyToUtc(2026, 7, 15, 9, 30), 1784122200, "09:30 EDT is 13:30 UTC")
eq(U.nyToUtc(2026, 11, 1, 1, 30), 1793511000, "the repeated hour gives the first (daylight) one")
eq(U.nyToUtc(2026, 11, 1, 2, 30), 1793518200, "02:30 after the fall back is standard time")
eq(U.nyToUtc(2026, 3, 8, 2, 30), 1772955000, "a time in the spring gap moves to the instant after it")
eq(U.nyToUtc(2026, 3, 8, 3, 0), 1772953200, "03:00 on the spring day is the start instant")
-- (the instant 06:00 UTC on the fall-back day shows 01:00, which also happened an hour earlier: nyToUtc gives that
-- first one by design, so it is not in this list)
for _, t in ipairs({1741503599, 1741503600, 1762063199, 1762063200 + 3600, 1770000000, 1790000000}) do
  local ny = U.nyTime(t)
  local back = U.nyToUtc(ny.year, ny.month, ny.day, ny.hour, ny.min, ny.sec)
  check(back == t, "round trip of " .. t .. ": " .. tostring(back))
end

---------------------------------------------------------------- calendar and weekday
eq(U.daysFromCivil(1970, 1, 1), 0, "epoch day")
eq(U.daysFromCivil(2026, 11, 25), 20782, "2026-11-25")
local y, m, d = U.civilFromDays(20782)
check(y == 2026 and m == 11 and d == 25, "civilFromDays round trip")
eq(U.weekdayOfDays(U.daysFromCivil(2026, 11, 25)), 3, "2026-11-25 is a Wednesday")
eq(U.weekdayOfDays(U.daysFromCivil(2026, 3, 8)), 0, "2026-03-08 is a Sunday")
for _, days in ipairs({-1, 0, 59, 60, 365, 11016, 11017, 20781, 47481}) do
  local yy, mm, dd = U.civilFromDays(days)
  check(U.daysFromCivil(yy, mm, dd) == days, "civil round trip of day " .. days)
end

---------------------------------------------------------------- market status
local function at(y, m, dd, h, mi) return U.nyToUtc(y, m, dd, h, mi, 0) end
eq(select(1, U.marketStatus(at(2026, 11, 25, 10, 0))), "open", "Wednesday 10:00")
eq(select(1, U.marketStatus(at(2026, 11, 25, 9, 29))), "pre", "09:29 is pre-market")
eq(select(1, U.marketStatus(at(2026, 11, 25, 9, 30))), "open", "09:30 opens")
eq(select(1, U.marketStatus(at(2026, 11, 25, 15, 59))), "open", "15:59 is open")
eq(select(1, U.marketStatus(at(2026, 11, 25, 16, 0))), "post", "16:00 is after hours")
eq(select(1, U.marketStatus(at(2026, 11, 25, 20, 0))), "closed", "20:00 is closed")
eq(select(1, U.marketStatus(at(2026, 11, 25, 3, 59))), "closed", "03:59 is closed")
eq(select(1, U.marketStatus(at(2026, 11, 26, 11, 0))), "closed", "Thanksgiving")
eq(select(1, U.marketStatus(at(2026, 11, 27, 12, 59))), "open", "the day after Thanksgiving, before 13:00")
eq(select(1, U.marketStatus(at(2026, 11, 27, 13, 0))), "post", "early close at 13:00")
eq(select(1, U.marketStatus(at(2026, 11, 28, 11, 0))), "closed", "Saturday")
eq(select(1, U.marketStatus(at(2026, 11, 29, 11, 0))), "closed", "Sunday")
eq(select(1, U.marketStatus(at(2026, 12, 25, 11, 0))), "closed", "Christmas")
eq(select(1, U.marketStatus(at(2026, 7, 3, 11, 0))), "closed", "Independence Day observed")
eq(select(2, U.marketStatus(at(2026, 11, 25, 10, 0))), "OPEN", "the label")
-- across the DST change the open is still 09:30 wall clock
eq(select(1, U.marketStatus(at(2026, 3, 9, 9, 30))), "open", "Monday after spring forward, 09:30")
eq(select(1, U.marketStatus(at(2026, 11, 2, 9, 30))), "open", "Monday after fall back, 09:30")

---------------------------------------------------------------- numbers
eq(U.fmtNum(1234567.891, 2), "1,234,567.89", "fmtNum")
eq(U.fmtNum(-1234.5, 1), "-1,234.5", "fmtNum negative")
eq(U.fmtNum(999.999, 2), "1,000.00", "fmtNum rounds up into the next group")
eq(U.fmtNum(0, 0), "0", "fmtNum zero")
eq(U.fmtNum(12345, 0, " "), "12 345", "fmtNum separator")
eq(U.fmtNum(-0.001, 2), "0.00", "fmtNum does not print -0.00")
eq(U.fmtNum(nil), "-", "fmtNum nil")
eq(U.fmtNum(0 / 0), "-", "fmtNum NaN")
eq(U.fmtNum("5"), "-", "fmtNum string")
eq(U.fmtCompact(999), "999", "compact 999")
eq(U.fmtCompact(12.5), "12.50", "compact fraction")
eq(U.fmtCompact(1234), "1.23K", "compact K")
eq(U.fmtCompact(12345), "12.3K", "compact 12.3K")
eq(U.fmtCompact(123456), "123K", "compact 123K")
eq(U.fmtCompact(999999), "1.00M", "compact rolls over to the next unit")
eq(U.fmtCompact(1.5e9), "1.50B", "compact B")
eq(U.fmtCompact(4.56e12), "4.56T", "compact T")
eq(U.fmtCompact(1.8e15), "1800T", "compact beyond T")
eq(U.fmtCompact(-2500), "-2.50K", "compact negative")
eq(U.fmtCompact(nil), "-", "compact nil")
eq(U.fmtPrice(7182.78), "7,182.78", "price index")
eq(U.fmtPrice(149.3), "149.30", "price share")
eq(U.fmtPrice(0.4567), "0.4567", "price small")
eq(U.fmtPrice(0.000012), "0.000012", "price tiny")
eq(U.fmtPrice(0), "0.00", "price zero")
eq(U.fmtPrice(60977, " "), "60 977.00", "price with space separator")
eq(U.fmtChg(1.234), "+1.23", "chg up")
eq(U.fmtChg(-1.666), "-1.67", "chg down")
eq(U.fmtChg(-0.004), "0.00", "chg rounds to zero")
eq(U.fmtPct(-1.1), "-1.10%", "pct")
eq(U.fmtPct(0.8), "+0.80%", "pct up")
eq(U.fmtPct(nil), "-", "pct nil")
eq(U.fmtAge(30), "30 s", "age s")
eq(U.fmtAge(120), "2 min", "age min")
eq(U.fmtAge(7200), "2 h", "age h")
eq(U.fmtAge(200000), "2 d", "age d")

---------------------------------------------------------------- dates
local day = U.parseDate("2026-11-25")
eq(day, 20782 * 86400, "parseDate")
eq(U.fmtDate(day, "us", true), "11/25/2026", "fmtDate us")
eq(U.fmtDate(day, "long", true), "25 Nov 2026", "fmtDate long")
eq(U.fmtDate(day, "short", true), "25 Nov", "fmtDate short")
eq(U.fmtDate(day, "iso", true), "2026-11-25", "fmtDate iso")
eq(U.fmtDate(1793512800 - 3 * 3600), "2026-10-31", "fmtDate in New York time (03:00 UTC is the evening before)")
eq(U.fmtDate(nil), "-", "fmtDate nil")
check(U.parseDate("2026-02-30") == nil and U.parseDate("2026-13-01") == nil and U.parseDate("26-11-25") == nil
  and U.parseDate(5) == nil, "parseDate refuses bad dates")
eq(U.parseUsDate("11/25/2026"), day, "parseUsDate")
eq(U.parseUsDate("1/5/2026"), 20458 * 86400, "parseUsDate without zero padding")
check(U.parseUsDate("2026-11-25") == nil, "parseUsDate refuses ISO")

---------------------------------------------------------------- helpers
eq(U.clamp(5, 0, 3), 3, "clamp high")
eq(U.clamp(-1, 0, 3), 0, "clamp low")
check(U.num(1.5) == 1.5 and U.num(0 / 0) == nil and U.num(math.huge) == nil and U.num("3") == nil, "num")
eq(U.trim("  hi\tthere \n", 50), "hi there", "trim controls")
eq(U.trim("abcdef", 3), "abc", "trim length")
eq(U.trim("h\xc3\xa9llo", 2), "h\xc3\xa9", "trim keeps UTF-8 whole")
eq(U.trim(5), "", "trim non-string")
eq(U.lev("GP", "GPP", 2), 1, "lev")
eq(U.lev("GPP", "DES", 1), 2, "lev capped")
eq(U.lev("ABC", "ABC", 2), 0, "lev equal")
check(U.startsWith("NVDA", "NV") and not U.startsWith("NVDA", "VD"), "startsWith")
local c = U.deepcopy({1, {2}})
check(c[2][1] == 2, "deepcopy")

---------------------------------------------------------------- the guard
local calls = 0
local g = U.guard("test.guard", function() calls = calls + 1; error("boom") end)
g(); g(); g(); g()
eq(calls, 3, "a guarded piece stops after three errors")
local errs = #mock.logsOf("error")
check(errs >= 3, "the errors are logged")
local ok2 = U.guard("ok", function(a, b) return a + b, "x" end)
local s, t = ok2(1, 2)
check(s == 3 and t == "x", "guard passes arguments and results")

---------------------------------------------------------------- the bus
local got
local fn = U.on("evt", function(a) got = a end)
U.emit("evt", 7)
eq(got, 7, "bus delivers")
U.on("evt", function() error("listener fails") end)
U.emit("evt", 8)
eq(got, 8, "a failing listener does not stop the others")
check(U.off("evt", fn) and not U.off("evt", fn), "off removes once")

T.finish("test_util")
