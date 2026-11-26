-- N, CN and TOP (src/89_fn_news.lua): headlines as rows of time (New York), source and title, an arrow that opens the
-- story in the player's browser (one click, one page: Melange hands out the link ids and only a click may use one), and a
-- preview line under the list for the row the pointer is on. N and CN for a security search GDELT by company name,
-- Hacker News, and the RSS feeds filtered by the name; TOP is the merged RSS feeds. A view refreshes by itself every
-- 5 minutes while it is on screen, and never more often (it is draw-driven, so a hidden panel stops polling).
do
  local C = SKIN.C
  local NEWS = NET.news
  local REFRESH = 300            -- seconds between automatic refreshes of a shown view
  local ST = {}                  -- panel.owner -> {key, items, status, at, loading, gen, err}
  FN.newsState = ST

  local ATTRIBUTION = {
    gdelt = "GDELT Project", hn = "Hacker News (Algolia)", fed = "Federal Reserve", sec = "SEC",
    cnbc = "CNBC", marketwatch = "MarketWatch",
  }
  local ORDER = {"gdelt", "hn", "fed", "sec", "cnbc", "marketwatch"}

  -- A short company name for the search: "NVIDIA Corporation" -> "NVIDIA".
  local SUFFIX = {corp = true, corporation = true, inc = true, incorporated = true, co = true, company = true,
    ltd = true, plc = true, holdings = true, group = true, llc = true, sa = true, ag = true}
  function FN.newsName(sec)
    local name = sec.name or sec.ticker or ""
    local words = {}
    for w in tostring(name):gmatch("%S+") do words[#words + 1] = (w:gsub("[,%.]+$", "")) end
    while #words > 1 and SUFFIX[words[#words]:lower()] do words[#words] = nil end
    if #words > 1 and words[1]:lower() == "the" then table.remove(words, 1) end
    local short = table.concat(words, " ")
    return short ~= "" and short or tostring(sec.ticker or "")
  end

  -- What the panel asks for: {kind = "top"} or {kind = "company", spec}.
  local function requestOf(panel)
    if panel.fn == "TOP" or not panel.sec then return {kind = "top", key = "top"} end
    local name = FN.newsName(panel.sec)
    local names = {name:lower()}
    local tk = panel.sec.ticker and tostring(panel.sec.ticker):lower()
    if tk and #tk >= 3 and tk ~= names[1] and panel.sec.key == "EQUITY" then names[#names + 1] = tk end
    return {kind = "company", key = "co:" .. tostring(panel.sec.label or name),
      spec = {name = name, queries = {name}, names = names, limit = 50}}
  end

  local function statusOf(panel, s)
    local list, bad = {}, {}
    for _, id in ipairs(ORDER) do
      local v = s.status and s.status[id]
      if v == "ok" then list[#list + 1] = ATTRIBUTION[id]
      elseif v then bad[#bad + 1] = id .. ": " .. tostring(v) end
    end
    local note
    if s.loading and not s.items then note = "loading"
    elseif #bad > 0 then note = table.concat(bad, ", ") end
    panel.status = {src = "news", fetchedAt = s.at, cached = false,
      attribution = #list > 0 and table.concat(list, ", ") or nil, note = note}
  end

  local function fetch(panel)
    local s = ST[panel.owner]
    if not s or s.loading then return end
    s.loading, s.gen = true, (s.gen or 0) + 1
    local gen = s.gen
    local req = requestOf(panel)
    s.key = req.key
    local function done(items, status)
      if ST[panel.owner] ~= s or s.gen ~= gen then return end        -- the panel moved on
      s.loading = false
      s.at = os.time()
      s.status = status or {}
      local any = false
      for _, v in pairs(s.status) do
        if v == "ok" then any = true end
      end
      if items and (#items > 0 or any) then s.items, s.err = items, nil
      elseif not s.items then s.err = "No headlines came back" end
      statusOf(panel, s)
    end
    if req.kind == "top" then NEWS.fetchTop(done, {limit = 60})
    else NEWS.fetchCompany(req.spec, done) end
  end

  local function subscribe(panel)
    ST[panel.owner] = {loading = false, status = {}, key = requestOf(panel).key}
    panel.scroll = 0
    statusOf(panel, ST[panel.owner])
    fetch(panel)
  end

  local function unsubscribe(panel)
    ST[panel.owner] = nil
    if NET.unsubscribe then pcall(NET.unsubscribe, panel.owner) end
  end

  -- The time column: HH:MM New York time today, the date otherwise, dashes when the item has no time.
  function FN.newsWhen(t, now)
    if not U.num(t) then return "--" end
    now = now or os.time()
    if U.fmtDate(t) == U.fmtDate(now) then return U.nyFormat(t, "%H:%M") end
    return U.fmtDate(t, "short")
  end

  local function openStory(it)
    if not it.linkId then
      SHELL.toast("No link to open for this story", "info")
      return false
    end
    local ok, r, why = pcall(wum.net.openLink, it.linkId)
    if ok and r then
      SKIN.sound("key", 0.3)
      return true
    end
    local reason = ok and why or r
    SHELL.toast("Could not open the link (" .. tostring(reason) .. ")", "info")
    return false
  end

  local function drawNews(panel, x0, y0, x1, y1)
    local s = SKIN.s
    local st = ST[panel.owner]
    if not st then
      subscribe(panel)
      st = ST[panel.owner]
    end
    -- the security changed under the panel: fetch again; a shown view refreshes every REFRESH seconds
    local req = requestOf(panel)
    if st.key ~= req.key then
      subscribe(panel)
      st = ST[panel.owner]
    elseif not st.loading and st.at and os.time() - st.at >= REFRESH then
      fetch(panel)
    end
    local items = st.items
    if not items then
      if st.loading or not st.at then
        SKIN.icon(SKIN.spinner(), (x0 + x1) / 2 - 12 * s, (y0 + y1) / 2 - 56 * s, 24 * s)
        FN.message(x0, y0, x1, y1, "Loading headlines", C.amber, "From the sources listed in the status line")
      else
        FN.message(x0, y0, x1, y1, st.err or "No headlines", C.amber,
          "SRC <GO> shows which news sources are on. Run the command again to retry.")
      end
      FN.footer(x0, y1, x1)
      return
    end
    local when0, src0, title0 = x0 + 4 * s, x0 + 58 * s, x0 + 168 * s
    SKIN.text(when0, y0, "NY TIME", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(src0, y0, "SOURCE", 12 * s, C.cyan, {kind = "mono_s"})
    SKIN.text(title0, y0, "HEADLINE", 12 * s, C.cyan, {kind = "mono_s"})
    if st.loading then SKIN.text(x1 - 4 * s, y0, "refreshing", 12 * s, C.off, {kind = "mono_s", align = "right"}) end
    local ly0 = y0 + 20 * s
    local ly1 = y1 - 22 * s - 36 * s
    local rowH = 22 * s
    local hovered
    local now = os.time()
    if #items == 0 then
      FN.message(x0, ly0, x1, ly1, "No headlines mention this name right now", C.amber)
    end
    FN.list(panel, "news." .. panel.i, x0, ly0, x1, ly1, #items, rowH, function(i, rx0, ry0, rx1, ry1)
      local it = items[i]
      local h = ry1 - ry0
      local id = "news." .. panel.i .. "." .. i
      local arrowW = 22 * s
      W.region(id, rx0, ry0, rx1, ry1, "hand")
      if W.active and W.inside(rx0, ry0, rx1, ry1) then
        SKIN.rect(rx0, ry0, rx1, ry1, C.grid, 0.9)
        hovered = it
      end
      SKIN.text(when0, ry0, FN.newsWhen(it.published, now), 14 * s, C.amber, {kind = "mono_s", vcenter = h})
      SKIN.text(src0, ry0, it.source or "", 13 * s, C.cyan, {kind = "mono_s", vcenter = h, maxWidth = 104 * s})
      SKIN.text(title0, ry0, it.title or "", 15 * s, C.white, {vcenter = h, maxWidth = rx1 - title0 - arrowW - 8 * s})
      SKIN.text(rx1 - arrowW + 4 * s, ry0, "\u{2197}", 16 * s, it.linkId and C.amber or C.off, {vcenter = h})
      W.tooltip(id, rx0, ry0, rx1, ry1, it.linkId and ("Open in your browser: " .. tostring(it.link or "")) or
        ("No link available. " .. tostring(it.link or "")))
      if W.clicked(id) then openStory(it) end
    end)
    -- the preview line: the row under the pointer, or the first row in view
    local pv = hovered or items[(panel.scroll or 0) + 1]
    SKIN.rect(x0, ly1 + 1, x1, ly1 + 2, C.grid, 1)
    if pv then
      local text = (pv.summary and pv.summary ~= "") and pv.summary or pv.title
      local extra = (pv.seen and pv.seen > 1) and ("  [" .. pv.seen .. " sources]") or ""
      SKIN.text(x0 + 4 * s, ly1 + 4 * s, tostring(text) .. extra, 13 * s, C.off, {maxWidth = x1 - x0 - 8 * s})
    end
    FN.footer(x0, y1, x1)
  end

  local function caption(panel)
    if panel.fn == "TOP" or not panel.sec then return "TOP  Top news" end
    return (panel.sec.label or "") .. "  " .. (panel.fn == "CN" and "Company news" or "News")
  end

  -- Read-only: what panel i lists, as plain data (the harness reads it). {n, sources = {name = count}, first, status}.
  function CHOAM.news(i)
    local st = ST["p" .. tostring(i or 1)]
    if not st or not st.items then return {n = 0, loading = st and st.loading or false, err = st and st.err} end
    local out = {n = #st.items, sources = {}, first = st.items[1] and st.items[1].title, status = st.status,
      links = 0, loading = st.loading}
    for _, it in ipairs(st.items) do
      out.sources[it.source or "?"] = (out.sources[it.source or "?"] or 0) + 1
      if it.linkId then out.links = out.links + 1 end
    end
    return out
  end

  for _, name in ipairs{"N", "CN", "TOP"} do
    FN.register(name, {subscribe = subscribe, unsubscribe = unsubscribe, draw = drawNews, caption = caption,
      onKey = function(panel, action) return FN.scrollKey(panel, action) end})
  end
end
