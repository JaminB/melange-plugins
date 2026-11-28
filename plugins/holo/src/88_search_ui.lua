-- search UI (Holo 1.3): the music search modal (Melange 0.18 wum.media.search). Source tabs (YouTube, Radio, Archive,
-- Jamendo when [Media] JamendoClientId is set), a query box (one search per 1.5 s), radio tag chips, result rows
-- with LIVE, bitrate and licence, "+" per row, "Add all" and "More". The Music tab's Search button is hidden on a
-- Melange without wum.media.search (before 0.18). Adds go through MUSIC.addMediaRows: the host checks every song.
do
  local C = SKIN.C
  local ROW = 44
  local EVERY = 1500                 -- ms between two searches by this user
  local MAX_ROWS = 100
  local PAGE = 20
  local TAGS = {"lofi", "jazz", "ambient", "classical", "synthwave", "rock", "electronic", "news"}
  local SOURCES = {{"youtube", "YouTube"}, {"radio", "Radio"}, {"archive", "Archive"}, {"jamendo", "Jamendo"}}
  local NAME = {youtube = "YouTube", radio = "Radio Browser", archive = "archive.org", jamendo = "Jamendo"}
  local SEARCH_WHY = {
    network = "Couldn't reach %s", timeout = "%s took too long to answer", rate = "%s asks to slow down; try again soon",
    ytdlp = "YouTube search is not ready; the media pack is still starting",
    ["no-key"] = "Jamendo needs a client id in Melange.ini",
    disabled = "Search is off in Melange.ini", unavailable = "Search is not available right now",
    pack = "YouTube search needs the media pack update", busy = "Still searching; wait a moment",
    invalid = "That search is not valid",
  }
  local srch = {open = false, src = "youtube", box = W.newText("music.search.q"), tag = nil, rows = {}, next = false,
    offset = 0, loading = false, err = nil, scroll = 0, req = 0, lastAt = -1e9, searched = false, jamendo = nil}
  function MUI.search() return srch end

  function MUI.searchAvailable() return type(wum.media.search) == "function" end
  function MUI.searchOpen() return srch.open end

  -- Jamendo is offered only when the user has a client id: a search without one is refused at once ("no-key").
  local function probeJamendo()
    if srch.jamendo ~= nil or not MUI.searchAvailable() then return end
    local ok, id, why = pcall(wum.media.search, {source = "jamendo", q = "a", limit = 1}, function() end)
    srch.jamendo = not (ok and id == nil and why == "no-key")
  end

  local function sources()
    local out = {}
    for _, x in ipairs(SOURCES) do
      if x[1] ~= "jamendo" or srch.jamendo == true then out[#out + 1] = x end
    end
    return out
  end

  local function clean(x)
    if type(x) ~= "table" or type(x.url) ~= "string" then return nil end
    local lic = type(x.licence) == "string" and x.licence or ""
    local l = lic:lower()
    local badge
    local cc = l:match("creativecommons%.org/licenses/([%a%-]+)")
    if cc then badge = "CC " .. cc:upper()
    elseif l:find("publicdomain", 1, true) then badge = "Public domain"
    elseif type(x.tags) == "string" and x.tags:find("etree", 1, true) then badge = "Etree" end
    -- a station has no artist: its first tags say what it plays
    local artist = U.trim(x.artist, 80)
    if artist == "" and x.live == true and type(x.tags) == "string" then
      artist = U.trim(x.tags:gsub(",%s*", ", "), 60)
    end
    return {url = x.url, title = U.trim(x.title, 80), artist = artist,
      durationMs = math.floor(U.clamp(U.num(x.durationMs) or 0, 0, 7200000)), live = x.live == true,
      bitrate = math.floor(U.num(x.bitrate) or 0), codec = U.trim(x.codec, 8), country = (function(c) c = tostring(c or ""):gsub("^[Tt]he ", "") return #c <= 12 and U.trim(c, 12) or "" end)(x.country),
      licence = badge, kind = x.kind}
  end

  local function say(t, k) MUI.say(t, k) end

  local function run(offset)
    local src, q = srch.src, U.trim(srch.box.text, 100)
    local tag = src == "radio" and srch.tag or nil
    if q == "" and not tag then
      srch.err = nil
      srch.errText = src == "radio" and "Type a station name or pick a tag" or "Type something to search for"
      return
    end
    local now = U.now()
    if now - srch.lastAt < EVERY then
      srch.err, srch.errText = nil, "Wait a moment between searches"
      return
    end
    srch.lastAt = now
    srch.req = srch.req + 1
    local token = srch.req
    if offset == 0 then srch.rows, srch.scroll, srch.next = {}, 0, false end
    srch.loading, srch.err, srch.errText, srch.searched = true, nil, nil, true
    srch.q = q
    local opts = {source = src, q = q, limit = PAGE}
    if tag then opts.tag = tag end
    if offset > 0 then opts.offset = offset end
    local ok, id, why = pcall(wum.media.search, opts, function(res)
      if token ~= srch.req then return end
      srch.loading = false
      if type(res) ~= "table" or res.error then
        srch.err = type(res) == "table" and res.error or "unavailable"
        return
      end
      for _, x in ipairs(type(res.items) == "table" and res.items or {}) do
        local r = clean(x)
        if r and #srch.rows < MAX_ROWS then srch.rows[#srch.rows + 1] = r end
      end
      srch.offset = offset + PAGE
      srch.next = res.next == true and src ~= "youtube" and #srch.rows < MAX_ROWS
    end)
    if not ok or not id then
      srch.loading, srch.err = false, ok and why or "unavailable"
    end
  end
  MUI.runSearch = run

  function MUI.openSearch()
    if not MUI.searchAvailable() then return false end
    MUI.closeModals()
    probeJamendo()
    srch.open = true
    return true
  end
  function MUI.closeSearch()
    if srch.box.focused then W.blur() end
    srch.open = false
    srch.req = srch.req + 1            -- an answer still on its way is dropped
    srch.loading = false
  end

  local queued, queuedV = {}, -1
  local function isQueued(url)
    if queuedV ~= MUSIC.version() then
      queued, queuedV = {}, MUSIC.version()
      for _, it in ipairs(MUSIC.items()) do queued[it.uri] = true end
    end
    return queued[url] == true
  end

  local function addRows(rows)
    local list = {}
    for _, r in ipairs(rows) do
      if not isQueued(r.url) then
        list[#list + 1] = {url = r.url, title = r.title, artist = r.artist, durationMs = r.durationMs, live = r.live}
      end
    end
    if #list == 0 then return say("Already in the music queue", "warn") end
    local n, why = MUSIC.addMediaRows(list)
    if n == nil then return say(MUI.whyText(why), "error") end
    if n == true then
      say("Sent " .. (#list > 1 and (#list .. " songs") or U.trim(list[1].title, 40)) .. " to "
        .. U.trim(PARTY.hostName(), 24), "info")
    elseif n == 0 then
      say(MUI.WHY.listing, "info")
    else
      say(n > 1 and ("Added " .. n .. " songs") or ("Added " .. U.trim(list[1].title, 50)), "info")
    end
  end
  MUI.searchAdd = addRows

  local function errText()
    if srch.errText then return srch.errText, C.warn end
    local e = srch.err
    if not e then return nil end
    local f = SEARCH_WHY[e] or "The search failed"
    return f:find("%%s") and f:format(NAME[srch.src] or "The service") or f, C.error
  end

  local function detail(r)
    if r.live then
      local parts = {"LIVE"}
      if r.bitrate > 0 then parts[#parts + 1] = r.bitrate .. "k" .. (r.codec ~= "" and (" " .. r.codec:upper()) or "") end
      if r.country ~= "" then parts[#parts + 1] = r.country end
      return table.concat(parts, " · ")
    end
    if r.durationMs > 0 then return U.fmtTime(r.durationMs / 1000) end
    return ""
  end

  function MUI.drawSearch(x0, y0, x1, y1, s)
    local W0, H0 = x1 - x0, y1 - y0
    local w, h = math.min(780 * s, W0 - 40 * s), math.min(560 * s, H0 - 40 * s)
    local mx0, my0 = x0 + (W0 - w) / 2, y0 + (H0 - h) / 2
    local mx1, my1 = mx0 + w, my0 + h
    SKIN.rect(x0, y0, x1, y1, C.black, 0.45)
    W.region("music.search.modal", mx0, my0, mx1, my1, "arrow")
    SKIN.nine("panel_dark", mx0, my0, mx1, my1)
    SKIN.text(mx0 + 20 * s, my0 + 14 * s, "Search music", 22 * s, C.title, {kind = "display"})
    if W.iconButton("music.search.close", "close", mx1 - 52 * s, my0 + 12 * s, 36 * s) then
      MUI.closeSearch()
      return
    end
    -- source tabs
    local tx = mx0 + 20 * s
    local ty0, ty1 = my0 + 54 * s, my0 + 88 * s
    for _, x in ipairs(sources()) do
      if W.button("music.search.src." .. x[1], tx, ty0, tx + 112 * s, ty1, x[2],
        {size = 15 * s, on = srch.src == x[1]}) and srch.src ~= x[1] then
        srch.src, srch.rows, srch.next, srch.err, srch.errText, srch.searched, srch.tag = x[1], {}, false, nil, nil,
          false, nil
        srch.req = srch.req + 1
        srch.loading = false
        if U.trim(srch.box.text) ~= "" then run(0) end
      end
      tx = tx + 120 * s
    end
    -- the query
    local qy0, qy1 = my0 + 96 * s, my0 + 134 * s
    local ph = ({youtube = "Search YouTube", radio = "Station name or genre", archive = "Artist, show or title",
      jamendo = "Artist or track"})[srch.src] or "Search"
    local r = W.textbox(srch.box, mx0 + 20 * s, qy0, mx1 - 150 * s, qy1, {size = 16 * s, placeholder = ph})
    local go = W.button("music.search.go", mx1 - 140 * s, qy0, mx1 - 20 * s, qy1, "Search",
      {size = 15 * s, icon = "search", enabled = not srch.loading})
    if r == "submit" or go then run(0) end
    local ly0 = qy1 + 10 * s
    if srch.src == "radio" then
      local cx = mx0 + 20 * s
      for _, t in ipairs(TAGS) do
        local cw = SKIN.measure(t, 14 * s, "body") + 26 * s
        if W.button("music.search.tag." .. t, cx, ly0, cx + cw, ly0 + 28 * s, t,
          {size = 14 * s, kind = "body", on = srch.tag == t}) then
          srch.tag = srch.tag ~= t and t or nil
          run(0)
        end
        cx = cx + cw + 6 * s
      end
      ly0 = ly0 + 36 * s
    end
    -- the list
    local lx0, lx1, ly1 = mx0 + 16 * s, mx1 - 16 * s, my1 - 64 * s
    W.region("music.search.list", lx0, ly0, lx1, ly1, "arrow")
    SKIN.nine("well", lx0, ly0, lx1, ly1)
    local rows = srch.rows
    local rowH = ROW * s
    local viewH = ly1 - ly0 - 12 * s
    -- whole rows only: no half-cut row at the bottom; the wheel scrolls by rows
    local fit = math.max(1, math.floor(viewH / rowH + 0.01))
    local maxScroll = math.max(0, #rows - fit) * ROW
    local wv = W.wheel("music.search.list")
    local step = wv > 0 and math.ceil(wv) or (wv < 0 and -math.ceil(-wv) or 0)
    srch.scroll = U.clamp((math.floor(srch.scroll / ROW + 0.5) - step) * ROW, 0, maxScroll)
    local cy1 = ly0 + 6 * s + fit * rowH
    local cx = (lx0 + lx1) / 2
    if #rows == 0 then
      if srch.loading then
        SKIN.icon(SKIN.spinner(), cx - 16 * s, ly0 + 30 * s, 32 * s)
      elseif srch.searched and not srch.err then
        SKIN.text(cx, ly0 + 20 * s, "Nothing found for " .. U.trim(srch.q or "", 40), 16 * s, C.offText,
          {align = "center"})
      elseif not srch.err then
        SKIN.text(cx, ly0 + 20 * s, "Search, then press + to add a song to the music queue", 16 * s, C.offText,
          {align = "center"})
      end
    else
      local first = math.floor(srch.scroll / ROW) + 1
      local last = math.min(#rows, first + fit - 1)
      SKIN.clip(lx0 + 6 * s, ly0 + 6 * s, lx1 - 6 * s, math.min(cy1, ly1 - 6 * s))
      for i = first, last do
        local row = rows[i]
        local ry0 = ly0 + 6 * s + (i - 1) * rowH - srch.scroll * s
        local ry1 = ry0 + rowH
        local vis = ry0 >= ly0 and ry1 <= cy1 + 1
        local was = W.active
        W.active = was and vis
        local right = lx1 - 16 * s
        local bs = 30 * s
        right = right - bs
        local have = isQueued(row.url)
        if have then
          SKIN.icon("check", right, ry0 + (rowH - bs) / 2, bs)
        elseif W.iconButton("music.search.add." .. i, "add", right, ry0 + (rowH - bs) / 2, bs) then
          addRows({row})
        end
        W.active = was
        right = right - 10 * s
        local d = detail(row)
        if d ~= "" then
          SKIN.text(right, ry0, d, 13 * s, row.live and C.error or C.cream, {align = "right", vcenter = rowH})
          right = right - SKIN.measure(d, 13 * s, "body") - 10 * s
        end
        if row.licence then
          local bw = SKIN.badge(right - SKIN.badgeW(row.licence, 12 * s),
            ry0 + (rowH - 19 * s) / 2, row.licence, 12 * s, C.gold)
          right = right - bw - 10 * s
        end
        local lx = lx0 + 18 * s
        SKIN.text(lx, ry0 + 4 * s, row.title, 16 * s, C.cream, {maxWidth = right - lx})
        if row.artist ~= "" then SKIN.text(lx, ry0 + 24 * s, row.artist, 13 * s, C.offText, {maxWidth = right - lx}) end
        if i < last then SKIN.part("divider", lx0 + 20 * s, ry1 - 3 * s, lx1 - 20 * s, ry1 + 1 * s, {a = 0.25}) end
      end
      SKIN.clipEnd()
    end
    -- footer: errors and the status, More and Add all
    local by0, by1 = my1 - 54 * s, my1 - 14 * s
    local fr = mx1 - 20 * s
    if #rows > 0 then
      if W.button("music.search.all", fr - 130 * s, by0, fr, by1, "Add all", {size = 15 * s, icon = "add"}) then
        addRows(rows)
      end
      fr = fr - 138 * s
    end
    if srch.next and not srch.loading then
      if W.button("music.search.more", fr - 110 * s, by0, fr, by1, "More", {size = 15 * s}) then run(srch.offset) end
      fr = fr - 118 * s
    elseif srch.loading and #rows > 0 then
      SKIN.icon(SKIN.spinner(), fr - 36 * s, by0 + 4 * s, 32 * s)
      fr = fr - 44 * s
    end
    local text, col = errText()
    if not text then
      local st, kind = MUI.status()
      if st then text, col = st, kind == "error" and C.error or (kind == "warn" and C.warn or C.cream) end
    end
    if text then SKIN.text(mx0 + 20 * s, by0, text, 14 * s, col, {vcenter = by1 - by0, maxWidth = fr - mx0 - 30 * s}) end
  end

  MUI.regModal({isOpen = function() return srch.open end, close = function() MUI.closeSearch() end,
    draw = function(...) MUI.drawSearch(...) end})
end
