-- RAND: the owner's own random numbers (never the game's), repeatable from a seed. splitmix64.
do
  -- One seed from any integers and strings: RAND.seed(rosterSeed, team, turnIndex, "plan").
  function RAND.seed(...)
    local h = 0xcbf29ce484222325
    for i = 1, select("#", ...) do
      for _, b in ipairs{string.byte(tostring((select(i, ...))) .. "|", 1, -1)} do h = (h ~ b) * 0x100000001b3 end
    end
    return h
  end

  -- A source: r() is a number in [0, 1).
  function RAND.new(seed)
    local s = math.tointeger(seed) or 0
    return function()
      s = s + 0x9e3779b97f4a7c15
      local z = s
      z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
      z = (z ~ (z >> 27)) * 0x94d049bb133111eb
      z = z ~ (z >> 31)
      return (z >> 11) * (1.0 / (1 << 53))
    end
  end
end
