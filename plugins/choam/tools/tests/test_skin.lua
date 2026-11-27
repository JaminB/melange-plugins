-- SKIN (src/55_atlas.lua, 60_skin.lua): the atlases load once, exactly four fonts are requested and all succeed, every
-- helper draws with the right ids and UVs, missing files fall back to plain rects, the swatch toggles.
local T = require("t")
local check = T.check

local function count(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end

---------------------------------------------------------------- loading
do
  local wum, mock, ns = T.boot()
  local SKIN = ns.SKIN
  check(SKIN.atlas and SKIN.atlas.panels and SKIN.atlas.keys and SKIN.atlas.icons and SKIN.atlas.cursor, "atlas tables present")
  check(count(SKIN.fonts) == 4, "four fonts declared")
  check(mock.fonts == nil and mock.textures == nil, "nothing loads before the first draw")
  SKIN.ensure()
  SKIN.ensure()
  check(count(mock.fonts) == 4, "exactly four wum.draw.font calls succeed (got " .. count(mock.fonts) .. ")")
  check(SKIN.fontCalls == 4, "fontCalls counts the successes")
  check(count(mock.textures) == 4, "four textures load once")
  for _, t in pairs(mock.textures) do check(t.opts and t.opts.mips == false, "textures load without mips: " .. t.rel) end
  for _, k in ipairs{"mono", "body", "tag", "display"} do check(SKIN.font(k), "font " .. k) end
  for _, k in ipairs{"panels", "keys", "icons", "cursor"} do check(SKIN.texture(k), "texture " .. k) end
  check(SKIN.fontFor("mono", 16) == SKIN.font("mono") and SKIN.fontFor("mono", 12) == SKIN.font("mono"), "the mono face")
  -- the default style is the outlined game face: from the body atlas when small, the display atlas when large
  check(SKIN.fontFor(nil, 12) == SKIN.font("body") and SKIN.fontFor("body", 14) == SKIN.font("body"), "body is the default")
  check(SKIN.fontFor("mono_s", 12) == SKIN.font("body"), "the old small mono style is the body face")
  check(SKIN.fontFor("head", 16) == SKIN.font("body") and SKIN.fontFor("head", 26) == SKIN.font("display"), "head picks by size")
  -- no body text under the floor: a 9 px request is drawn at MIN_BODY, a larger one a tenth larger
  SKIN.s = 1
  local _, sz = SKIN.face("body", 9)
  check(sz == SKIN.MIN_BODY and SKIN.MIN_BODY >= 13, "body text has a floor of " .. tostring(SKIN.MIN_BODY))
  _, sz = SKIN.face(nil, 20)
  check(math.abs(sz - 22) < 1e-6, "body text is drawn a tenth larger")
  _, sz = SKIN.face("head", 9)
  check(sz == 9, "head text is drawn at the size asked")
  check(SKIN.fontFor("display", 30) == SKIN.font("display") and SKIN.fontFor("tag", 22) == SKIN.font("tag"), "tag and display")
end

-- The shell draws its menu chip on the same "screen" stage; these checks count only the helpers' own calls.
local QUIET = {config = {showChip = false}}

---------------------------------------------------------------- helpers draw what the atlas says
do
  local wum, mock, ns = T.boot(QUIET)
  local SKIN = ns.SKIN
  check(wum.draw.on("screen", function()
    SKIN.ensure()
    for name in pairs(SKIN.atlas.panels.rects) do SKIN.nine(name, 100, 100, 400, 300) end
    for _, color in ipairs(SKIN.atlas.keys.colors) do
      for _, state in ipairs(SKIN.atlas.keys.states) do SKIN.key(color, state, 10, 10, 110, 50, "GO") end
    end
    for name in pairs(SKIN.atlas.icons.rects) do
      for _, st in ipairs{"normal", "hover", "press", "off"} do SKIN.icon(name, 0, 0, 36, st) end
    end
    SKIN.text(10, 10, "mono", 16, SKIN.C.amber)
    SKIN.text(10, 10, "tag", 22, SKIN.C.white, {kind = "tag", align = "center", vcenter = 30})
    SKIN.text(10, 10, "display", 30, SKIN.C.up, {kind = "display", maxWidth = 100})
  end), "draw callback registered")
  mock.frame()
  local nine, uvImg, text = mock.drawOf("hudNine"), mock.drawOf("hudImageUV"), mock.drawOf("hudText")
  local nPanels = count(SKIN.atlas.panels.rects)
  check(#nine == nPanels + 16 + 0, "one nine-slice per panel piece and keycap (" .. #nine .. ")")
  for _, c in ipairs(nine) do
    local a = c.args
    local o = a[10]
    check(o and o.uv and o.uv[1] >= 0 and o.uv[3] <= 1 and o.uv[2] >= 0 and o.uv[4] <= 1 and o.uv[1] < o.uv[3], "nine uv in range")
    check(o.scale > 0 and o.scale <= 0.5 + 1e-9, "nine scale at most 0.5 at layout scale 1")
  end
  check(#uvImg == count(SKIN.atlas.icons.rects) * 4, "one image per icon state (" .. #uvImg .. ")")
  for _, c in ipairs(uvImg) do
    local u0, v0, u1, v1 = c.args[6], c.args[7], c.args[8], c.args[9]
    check(u0 >= 0 and u1 <= 1 and v0 >= 0 and v1 <= 1 and u0 < u1 and v0 < v1, "icon uv in range")
  end
  local fontsUsed = {}
  for _, c in ipairs(text) do
    local f = c.args[6] and c.args[6].font
    check(f ~= nil, "hudText has a baked font")
    if f then fontsUsed[f] = true end
  end
  check(count(fontsUsed) == 4 or count(fontsUsed) == 3, "text uses the baked fonts (" .. count(fontsUsed) .. ")")
  -- the display sample's width cap reaches the core as maxWidth + ellipsis
  local last = text[#text].args[6]
  check(last.maxWidth == 100 and last.ellipsis == true, "maxWidth cuts with an ellipsis")
end

---------------------------------------------------------------- the title bar and scaling
do
  local wum, mock, ns = T.boot()
  local SKIN = ns.SKIN
  check(math.abs(SKIN.titleBar(1) - 28) < 1e-9, "title band is 28 px at scale 1: " .. SKIN.titleBar(1))
  check(math.abs(SKIN.titleBar(1.3) - 28 * 1.3) < 1e-9, "title band scales")
  local r = SKIN.atlas.panels.rects.frame_title
  check(r.bar and r.t > r.bar, "the title band sits inside the top inset")
end

---------------------------------------------------------------- fallbacks
do
  local wum, mock, ns = T.boot()
  local SKIN = ns.SKIN
  mock.missingTextures = {}
  for _, k in ipairs{"panels", "keys", "icons", "cursor"} do mock.missingTextures[SKIN.atlas[k].file] = true end
  wum.draw.on("screen", function()
    SKIN.ensure()
    SKIN.nine("frame", 0, 0, 100, 100)
    SKIN.key("yellow", "hover", 0, 0, 60, 30, "F8")
    SKIN.icon("up", 0, 0, 36)
  end)
  mock.frame()
  check(#mock.drawOf("hudNine") == 0 and #mock.drawOf("hudRect") >= 5, "missing textures draw plain rects")
  check(SKIN.texture("panels") == nil, "a failed texture reads as nil")
end

---------------------------------------------------------------- sounds
do
  local wum, mock, ns = T.boot()
  local played = {}
  local loads = 0
  wum.audio.load = function(rel) loads = loads + 1; return loads end
  wum.audio.play = function(h, o) played[#played + 1] = {h = h, o = o}; return 1 end
  check(ns.SKIN.sound("key") and ns.SKIN.sound("key") and ns.SKIN.sound("go"), "sounds play")
  check(loads == 2 and #played == 3, "each file loads once (" .. loads .. " loads, " .. #played .. " plays)")
  check(played[1].o.volume > 0 and played[1].o.volume <= 1, "a soft volume")
  mock.configValues.sounds = false
  ns.CFG.poll()
  check(not ns.SKIN.sound("alert"), "the sounds setting silences them")
end

---------------------------------------------------------------- the swatch
do
  local wum, mock, ns = T.boot(QUIET)
  local env = ns.SKIN
  check(env.debugSwatch(false) == false, "hiding a hidden swatch is false")
  check(env.debugSwatch(true) == true, "swatch on")
  mock.frame()
  check(#mock.drawOf("hudNine") > 20 and #mock.drawOf("hudText") > 20, "the swatch draws panels and text")
  check(count(mock.fonts) == 4, "the swatch loads exactly four fonts")
  for _, c in ipairs(mock.drawOf("hudText")) do check(c.args[6] and c.args[6].font, "swatch text uses a baked font") end
  check(env.debugSwatch() == true, "no argument only reports")
  check(env.debugSwatch(false) == false, "off")
  mock.frame()
  check(#mock.drawCalls() == 0, "nothing drawn once hidden")
  check(env.debugSwatch() == false, "no argument reports it is off")
  check(env.debugSwatch(true) == true, "on again")
  mock.frame()
  check(mock.instructionCount < 150000, "the swatch stays under 150k instructions (" .. mock.instructionCount .. ")")
end

T.finish("test_skin")
