-- util: small helpers every fragment uses (the same names as Holo's, so the vendored kit runs unchanged).
do
  function U.clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
  end

  function U.lerp(a, b, t) return a + (b - a) * t end

  -- A finite number, or nil (NaN and the infinities are refused).
  function U.num(v)
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
  end

  -- Turns control characters into spaces, strips the outer spaces and keeps at most n characters. UTF-8 aware:
  -- the bytes of a broken sequence are dropped, never cut in half. Anything but a string gives "".
  function U.trim(s, n)
    if type(s) ~= "string" then return "" end
    s = s:gsub("%c", " ")
    if not utf8.len(s) then
      local out, i, size = {}, 1, #s
      while i <= size do
        local c, len = s:byte(i), 0
        if c < 0x80 then len = 1
        elseif c >= 0xC2 and c <= 0xDF then len = 2
        elseif c >= 0xE0 and c <= 0xEF then len = 3
        elseif c >= 0xF0 and c <= 0xF4 then len = 4 end
        local ch = len > 0 and s:sub(i, i + len - 1) or ""
        if len > 0 and #ch == len and utf8.len(ch) == 1 then
          out[#out + 1] = ch
          i = i + len
        else
          i = i + 1
        end
      end
      s = table.concat(out)
    end
    s = s:match("^%s*(.-)%s*$")
    if n and utf8.len(s) > n then s = s:sub(1, utf8.offset(s, n + 1) - 1) end
    return s
  end

  -- A monotonic clock in ms (animation, caret blink, click timing).
  function U.now() return wum.peer.now() end

  function U.copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = U.copy(x) end
    return t
  end
end
