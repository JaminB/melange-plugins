-- U (src/10_util.lua): logging, the guard, math and text helpers, New York time with daylight saving, number and date
-- formats. No other fragment is needed to run any of it.
do
  -- Log with a level: U.log("info", ...). Unknown levels fall back to info.
  function U.log(level, ...)
    local f = wum.log[level] or wum.log.info
    f("[choam]", ...)
  end

  -- Logged only while the "Debug hooks" setting is on.
  function U.dlog(...)
    if CFG.get and CFG.get("debug") then U.log("info", "(debug)", ...) end
  end

  -- U.guard(name, fn) -> a wrapper that runs fn under pcall. Three errors in a row stop that piece (it then does
  -- nothing and returns nil) and the third is logged once; a success resets the count. Used for every per-frame or
  -- event piece, the Kanly pattern.
  local STRIKES = 3
  function U.guard(name, fn)
    local strikes, dead = 0, false
    return function(...)
      if dead then return end
      local r = table.pack(pcall(fn, ...))
      if r[1] then
        strikes = 0
        return table.unpack(r, 2, r.n)
      end
      strikes = strikes + 1
      U.log("error", name, r[2])
      if strikes >= STRIKES then
        dead = true
        U.log("error", name, "stopped after " .. STRIKES .. " errors")
      end
    end
  end

  -- In-file bus. U.emit runs the listeners of a name synchronously, in subscription order; a listener that raises
  -- is logged and skipped, it never stops the others.
  local listeners = {}

  function U.on(name, fn)
    local l = listeners[name]
    if not l then
      l = {}
      listeners[name] = l
    end
    l[#l + 1] = fn
    return fn
  end

  function U.off(name, fn)
    local l = listeners[name]
    if not l then return false end
    for i = 1, #l do
      if l[i] == fn then
        table.remove(l, i)
        return true
      end
    end
    return false
  end

  -- U.rev counts state changes (every internal event, input, every fetch answer): drawing caches key on it.
  U.rev = 0
  function U.touch() U.rev = U.rev + 1 end

  function U.emit(name, ...)
    U.rev = U.rev + 1
    local l = listeners[name]
    if not l then return end
    local copy = {table.unpack(l)}
    for i = 1, #copy do
      local ok, err = pcall(copy[i], ...)
      if not ok then U.log("error", "listener", name, err) end
    end
  end

  ---------------------------------------------------------------- math and text
  function U.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
  end

  function U.lerp(a, b, t) return a + (b - a) * t end

  -- A finite number or nil: strings, NaN and infinities are not numbers here.
  function U.num(v)
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
  end

  -- Control characters become spaces, the ends are trimmed, and at most n characters (UTF-8 aware) are kept.
  function U.trim(s, n)
    if type(s) ~= "string" then return "" end
    s = s:gsub("%c", " ")
    if not utf8.len(s) then s = s:gsub("[\128-\255]", "") end
    s = s:match("^%s*(.-)%s*$")
    if n and utf8.len(s) > n then s = s:sub(1, utf8.offset(s, n + 1) - 1) end
    return s
  end

  function U.startsWith(s, prefix) return s:sub(1, #prefix) == prefix end

  function U.deepcopy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = U.deepcopy(x) end
    return t
  end

  -- Levenshtein distance, capped: returns cap + 1 as soon as the distance is certain to exceed cap.
  function U.lev(a, b, cap)
    cap = cap or 99
    local la, lb = #a, #b
    if math.abs(la - lb) > cap then return cap + 1 end
    local prev, cur = {}, {}
    for j = 0, lb do prev[j] = j end
    for i = 1, la do
      cur[0] = i
      local rowMin = i
      local ca = a:byte(i)
      for j = 1, lb do
        local cost = (ca == b:byte(j)) and 0 or 1
        local v = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
        cur[j] = v
        if v < rowMin then rowMin = v end
      end
      if rowMin > cap then return cap + 1 end
      prev, cur = cur, prev
    end
    return prev[lb]
  end

  ---------------------------------------------------------------- calendar arithmetic (proleptic Gregorian, UTC)
  -- Days since 1970-01-01 for a civil date (H. Hinnant's algorithm).
  function U.daysFromCivil(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = (y >= 0 and y or y - 399) // 400
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = (153 * mp + 2) // 5 + d - 1
    local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468
  end

  function U.civilFromDays(z)
    z = z + 719468
    local era = (z >= 0 and z or z - 146096) // 146097
    local doe = z - era * 146097
    local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    local mp = (5 * doy + 2) // 153
    local d = doy - (153 * mp + 2) // 5 + 1
    local m = mp < 10 and mp + 3 or mp - 9
    if m <= 2 then y = y + 1 end
    return y, m, d
  end

  -- 0 = Sunday, for a day count since 1970-01-01 (a Thursday).
  function U.weekdayOfDays(days) return (days + 4) % 7 end

  ---------------------------------------------------------------- New York time
  local HOUR = 3600
  local EDT, EST = -4 * HOUR, -5 * HOUR

  -- US rule since 2007: daylight time runs from 02:00 on the second Sunday of March (07:00 UTC) to 02:00 on the first
  -- Sunday of November (06:00 UTC).
  local dstCache = {}
  local function dstRange(year)
    local r = dstCache[year]
    if r then return r[1], r[2] end
    local mar1 = U.daysFromCivil(year, 3, 1)
    local secondSun = mar1 + (7 - U.weekdayOfDays(mar1)) % 7 + 7
    local nov1 = U.daysFromCivil(year, 11, 1)
    local firstSun = nov1 + (7 - U.weekdayOfDays(nov1)) % 7
    r = {secondSun * 86400 + 7 * HOUR, firstSun * 86400 + 6 * HOUR}
    dstCache[year] = r
    return r[1], r[2]
  end

  function U.nyIsDst(utc)
    local year = U.civilFromDays(math.floor(utc / 86400))
    local s, e = dstRange(year)
    return utc >= s and utc < e
  end

  function U.nyOffset(utc) return U.nyIsDst(utc) and EDT or EST end

  -- A broken-down New York time: {year, month, day, hour, min, sec, wday (0 = Sunday), isdst, offset, abbr, days}.
  function U.nyTime(utc)
    local isdst = U.nyIsDst(utc)
    local off = isdst and EDT or EST
    local loc = math.floor(utc) + off
    local days = loc // 86400
    local rem = loc - days * 86400
    local y, m, d = U.civilFromDays(days)
    return {year = y, month = m, day = d, hour = rem // 3600, min = (rem // 60) % 60, sec = rem % 60,
      wday = U.weekdayOfDays(days), isdst = isdst, offset = off, abbr = isdst and "EDT" or "EST", days = days}
  end

  -- New York wall-clock time to UTC seconds. A time in the repeated autumn hour gives the first (daylight) one; a
  -- time in the skipped spring hour gives the instant after the gap.
  function U.nyToUtc(y, m, d, hh, mm, ss)
    local naive = U.daysFromCivil(y, m, d) * 86400 + (hh or 0) * 3600 + (mm or 0) * 60 + (ss or 0)
    local c1 = naive - EDT
    if U.nyOffset(c1) == EDT then return c1 end
    return naive - EST
  end

  local MONTHS = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}
  local WEEKDAYS = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"}
  U.MONTHS, U.WEEKDAYS = MONTHS, WEEKDAYS

  -- strftime subset on a broken-down time: %Y %m %d %H %M %S %b %a %Z %%.
  function U.formatTime(t, fmt)
    return (fmt:gsub("%%(.)", function(c)
      if c == "Y" then return string.format("%04d", t.year)
      elseif c == "m" then return string.format("%02d", t.month)
      elseif c == "d" then return string.format("%02d", t.day)
      elseif c == "H" then return string.format("%02d", t.hour)
      elseif c == "M" then return string.format("%02d", t.min)
      elseif c == "S" then return string.format("%02d", t.sec)
      elseif c == "b" then return MONTHS[t.month]
      elseif c == "a" then return WEEKDAYS[t.wday + 1]
      elseif c == "Z" then return t.abbr or "UTC"
      elseif c == "%" then return "%" end
      return "%" .. c
    end))
  end

  -- New York time of a UTC instant, formatted.
  function U.nyFormat(utc, fmt) return U.formatTime(U.nyTime(utc), fmt or "%Y-%m-%d %H:%M") end

  -- NYSE full-day closures (the exchange's published holiday calendar, observed dates) and 13:00 early closes.
  local HOLIDAYS = {
    ["2026-01-01"] = true, ["2026-01-19"] = true, ["2026-02-16"] = true, ["2026-04-03"] = true,
    ["2026-05-25"] = true, ["2026-06-19"] = true, ["2026-07-03"] = true, ["2026-09-07"] = true,
    ["2026-11-26"] = true, ["2026-12-25"] = true,
    ["2027-01-01"] = true, ["2027-01-18"] = true, ["2027-02-15"] = true, ["2027-03-26"] = true,
    ["2027-05-31"] = true, ["2027-06-18"] = true, ["2027-07-05"] = true, ["2027-09-06"] = true,
    ["2027-11-25"] = true, ["2027-12-24"] = true,
  }
  local EARLY = {["2026-11-27"] = true, ["2026-12-24"] = true, ["2027-11-26"] = true}
  U.NYSE_HOLIDAYS, U.NYSE_EARLY = HOLIDAYS, EARLY

  -- "open" (09:30-16:00 New York, 13:00 on early-close days), "pre" (04:00-09:30), "post" (to 20:00) or "closed"
  -- (nights, weekends, holidays). The second result is a short label for the status line.
  function U.marketStatus(utc)
    local t = U.nyTime(utc)
    local key = U.formatTime(t, "%Y-%m-%d")
    if t.wday == 0 or t.wday == 6 or HOLIDAYS[key] then return "closed", "CLOSED" end
    local mins = t.hour * 60 + t.min
    local closeAt = EARLY[key] and 13 * 60 or 16 * 60
    if mins >= 9 * 60 + 30 and mins < closeAt then return "open", "OPEN" end
    if mins >= 4 * 60 and mins < 9 * 60 + 30 then return "pre", "PRE-MARKET" end
    if mins >= closeAt and mins < 20 * 60 then return "post", "AFTER HOURS" end
    return "closed", "CLOSED"
  end

  ---------------------------------------------------------------- number formats
  -- 1234567.891 -> "1,234,567.89" (sep defaults to ","). nil and non-numbers give "-".
  function U.fmtNum(n, dec, sep)
    n = U.num(n)
    if not n then return "-" end
    sep = sep or ","
    dec = dec or 0
    local s = string.format("%." .. dec .. "f", math.abs(n))
    local int, frac = s:match("^(%d+)(.*)$")
    local parts = {}
    while #int > 3 do
      table.insert(parts, 1, int:sub(-3))
      int = int:sub(1, -4)
    end
    table.insert(parts, 1, int)
    local neg = n < 0 and tonumber(s) ~= 0
    return (neg and "-" or "") .. table.concat(parts, sep) .. frac
  end

  -- 1.23K, 12.3M, 123B, 4.56T: three significant digits. Under 1000 the number is shown as it is (two decimals when
  -- it has any).
  local UNITS = {{1e12, "T"}, {1e9, "B"}, {1e6, "M"}, {1e3, "K"}}
  function U.fmtCompact(n)
    n = U.num(n)
    if not n then return "-" end
    local a = math.abs(n)
    local sign = n < 0 and "-" or ""
    if a < 1000 then
      if a == math.floor(a) then return sign .. string.format("%d", a) end
      return sign .. string.format("%.2f", a)
    end
    for i, u in ipairs(UNITS) do
      if a >= u[1] then
        local v = a / u[1]
        local s = v < 10 and string.format("%.2f", v) or v < 100 and string.format("%.1f", v)
          or string.format("%.0f", v)
        if tonumber(s) >= 1000 and i > 1 then return sign .. "1.00" .. UNITS[i - 1][2] end
        return sign .. s .. u[2]
      end
    end
  end

  -- A price with the decimals its size needs: 7182.78, 149.30, 0.4567, 0.000012.
  function U.fmtPrice(n, sep)
    n = U.num(n)
    if not n then return "-" end
    local a = math.abs(n)
    local dec = (a == 0 or a >= 1) and 2 or a >= 0.01 and 4 or 6
    return U.fmtNum(n, dec, sep)
  end

  -- "+1.23" / "-1.23" / "0.00".
  function U.fmtChg(n, dec)
    n = U.num(n)
    if not n then return "-" end
    dec = dec or 2
    local s = string.format("%." .. dec .. "f", n)
    if tonumber(s) == 0 then return string.format("%." .. dec .. "f", 0) end
    return (n > 0 and "+" or "") .. s
  end

  function U.fmtPct(n, dec)
    local s = U.fmtChg(n, dec)
    return s == "-" and s or s .. "%"
  end

  -- "12 s", "5 min", "3 h", "2 d".
  function U.fmtAge(sec)
    sec = U.num(sec)
    if not sec then return "-" end
    sec = math.max(0, math.floor(sec))
    if sec < 90 then return sec .. " s" end
    if sec < 5400 then return (sec + 30) // 60 .. " min" end
    if sec < 172800 then return (sec + 1800) // 3600 .. " h" end
    return sec // 86400 .. " d"
  end

  ---------------------------------------------------------------- dates
  -- style: "iso" 2026-11-25, "us" 11/25/2026, "short" 25 Nov, "long" 25 Nov 2026. Instants are shown in New York time,
  -- or on the UTC calendar when utc is true (for dates that have no time of day, like filing dates).
  function U.fmtDate(t, style, utc)
    t = U.num(t)
    if not t then return "-" end
    local bt
    if utc then
      local days = math.floor(t / 86400)
      local y, m, d = U.civilFromDays(days)
      bt = {year = y, month = m, day = d, wday = U.weekdayOfDays(days), hour = 0, min = 0, sec = 0}
    else
      bt = U.nyTime(t)
    end
    if style == "us" then return U.formatTime(bt, "%m/%d/%Y")
    elseif style == "short" then return U.formatTime(bt, "%d %b")
    elseif style == "long" then return U.formatTime(bt, "%d %b %Y") end
    return U.formatTime(bt, "%Y-%m-%d")
  end

  local function validDate(y, m, d)
    if not (y and m and d) or m < 1 or m > 12 or d < 1 or y < 1900 or y > 2200 then return nil end
    local days = U.daysFromCivil(y, m, d)
    local y2, m2, d2 = U.civilFromDays(days)
    if y2 ~= y or m2 ~= m or d2 ~= d then return nil end
    return days * 86400
  end

  -- "2026-11-25" -> UTC midnight seconds, or nil.
  function U.parseDate(s)
    if type(s) ~= "string" then return nil end
    local y, m, d = s:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
    return validDate(tonumber(y), tonumber(m), tonumber(d))
  end

  -- "11/25/2026" (the Treasury CSV's form) -> UTC midnight seconds, or nil.
  function U.parseUsDate(s)
    if type(s) ~= "string" then return nil end
    local m, d, y = s:match("^(%d%d?)/(%d%d?)/(%d%d%d%d)$")
    return validDate(tonumber(y), tonumber(m), tonumber(d))
  end
end
