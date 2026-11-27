# CHOAM art

Everything CHOAM draws or plays is generated here from code and two OFL fonts. Nothing is taken from the game's files
and no vendor's mark, logo or colour scheme is imitated: the CHOAM mark is a cartoon three-ring glyph plus the word in
the tag face. The generated files are committed; every generator has `--check` (byte compare with the files on disk),
and `tools/tests/test_art.py` runs all of them.

| Script | Writes |
|---|---|
| `make_font.py` | `mod/fonts/{mono,body,tag,display}.{png,json}`, `mod/fonts/OFL.txt` |
| `make_panels.py` | `mod/textures/ui/panels.png`, `mod/textures/ui/keys.png` |
| `make_icons.py` | `mod/textures/ui/icons.png`, `mod/textures/ui/cursor.png` |
| `make_sounds.py` | `mod/sounds/{key,go,alert}.wav` |
| any of the first three with `--emit-lua` | `src/55_atlas.lua` (layouts of all atlases and fonts) |

After editing a script: run it, run `python tools/make_font.py --emit-lua` (it rewrites the layout of all atlases), then
`python tools/build_lua.py`. Python needs numpy and Pillow. `make_font.py` downloads the two fonts once into
`tools/.cache` (git-ignored; override with `CHOAM_FONT_CACHE`) from the `google/fonts` commit and sha256 in
`fonts.lock.json`.

The whole set is about 1.1 MB (fonts 0.74 MB, textures 0.31 MB, sounds 0.06 MB); the limit is 1.5 MB, and no image is
larger than 2048 px.

## Look

CHOAM looks like the game's own frontend screens, the family Holo and Landsraad use: a finance terminal drawn as a
cartoon. It keeps a terminal's functions and its colour meanings (green up, red down, an amber command line).

* **Frames.** A black 4 px wobbly outline, a hard shadow (+4,+6 px, 55 %, 1 px blur) baked into the margin, an 18 px
  radius. The window is the frontend's teal with a blue title band; the panels inside are a darker teal, and the active
  one wears a cream rim. Command lines and charts sit in dark wells (`well`, `screen`).
* **Type.** Everything but the typed command line is the game-style display face (Lilita One) with a baked black
  outline, so a tint colours the fill and the outline stays black on teal. No text is drawn under 13 px at scale 1,
  and the scale never goes under 0.8 (1280x720), so the smallest text on screen is about 10 real pixels.
* **Keys and pills.** Chunky keycaps with a bevel and an ink line for the function keys, CANCEL and GO; a narrow window
  stacks their legends (F8 over EQUITY) instead of shrinking them. View toggles are capsule pills: yellow when on.
* **Charts.** Thick strokes with a black outline, candles as filled green and red bodies in an ink line once they are
  5 px wide, volume and heat cells in solid cartoon colours with black cell lines.
* **Accent.** The command line keeps the mono face in amber: the one terminal texture inside the cartoon frame.

All PNGs are authored at 2x: load them with `wum.draw.texture(file, {mips = false})` and draw nine-slices at
`scale = 0.5`. The palette (`SKIN.C` in `src/60_skin.lua`, `_art.py` for the generators):

| Token | Hex | Use |
|---|---|---|
| `frame` | `#1D5060` | the window, the teal of the game's frontend |
| `bg` | `#143846` | the panels inside the window |
| `well` | `#0E2A35` | command wells and chart screens |
| `grid` | `#265F73` | hovered rows, separators |
| `line` | `#1E4C5C` | chart grid lines |
| `title` | `#005372` | the title band, tabs, pills and section bands (the frontend's button blue) |
| `amber` | `#FFB52E` | tickers, the command line, the selected tab |
| `white` | `#FFF6E0` | values |
| `cream` | `#FEE195` | the wordmark, section headers, tooltips |
| `cyan` | `#8FE4FF` | field labels |
| `off` | `#8FB0BA` | secondary text |
| `up` / `down` | `#5BE24A` / `#FF5A47` | moves |
| `yellowKey` | `#FFD21F` (ink `#1A1004`) | sector keys, pills that are on |
| `cancel` / `go` | `#E8221A` / `#2DBE3C` | CANCEL and GO keys |

## `55_atlas.lua` and `60_skin.lua`

`55_atlas.lua` fills `SKIN.atlas` and `SKIN.fonts`; its header says what each number means. All rectangles are texture
pixels of the 2x PNGs and use named fields.

* `SKIN.atlas.panels.rects[name] = {x, y, w, h, l, t, r, b, pad = {l, t, r, b}}`: the source rect, the nine-slice insets
  for `wum.draw.hudNine`, and the transparent margin that holds the shadow (the visible shape starts at `pad`).
  `SKIN.nine(name, x0, y0, x1, y1, o)` puts the visible shape on the given rect. Names: `frame_title` (the window,
  with the blue title band built in; `rect.bar` is the band's height from the shape's top, and `SKIN.titleBar(scale)`
  gives it in pixels: content starts that far below the top), `frame` and `frame_on` (a panel and the active panel),
  `well`, `screen` (a chart's well), `tab`, `tab_on`, `pill`, `pill_hover`, `pill_on`, `band` (a table section's
  header), `chip`, `toast`, `tape`, `scrollbar`, `scrollbar_thumb` (vertical, stretch them vertically only), `tooltip`.
  `SKIN.pill(x0, y0, x1, y1, label, on, state, size)` draws a toggle pill with its label and `SKIN.band(...)` a
  section header strip.
* `SKIN.atlas.keys.rects[colour][state]` with colours `yellow, red, green, grey` and states `normal, hover, press, off`:
  one keycap shape, 96x64 at 2x, stretching horizontally. `SKIN.key(colour, state, x0, y0, x1, y1, label, o)` draws it
  and centres the label (ink in the tag face on yellow, white in the outlined face on the others, dim when off). A label
  wider than its cap shrinks to fit; `o.sub` adds a second line under it (the stacked legends of a narrow window). Hover has the white rim, press
  is darker with a flatter shadow, off is grey.
* `SKIN.atlas.icons = {file, w, h, cell = 72, states, rects}`, `rects[name] = {{x, y, w, h}, ...}` one entry per state
  (normal, hover, press, off), 36 px at 1x. Names: `up down flash search star close split1 split2 split4 pin link
  news warning crown spinner1..spinner8`. `SKIN.icon(name, x, y, size, state)`; `SKIN.spinner()` names the frame for now.
* `SKIN.atlas.cursor = {file, w, h, hot = {x, y}}`: the amber arrow (96x96 at 2x), `hot` is its tip in texture pixels.
  `SKIN.cursor()` returns the texture id and the hot spot for `wum.input.pointer(true, {cursor = tex})`.
* `SKIN.fonts.<mono|body|tag|display> = {png, json, size, w, h}` for `wum.draw.font(png, json)`; `size` is the pixel
  size at scale 1 (16, 16, 22, 30). Exactly four fonts are loaded, the per-mod maximum, by `SKIN.ensure()` on the first
  draw. `SKIN.text(x, y, text, size, rgb, {kind = ...})` picks the face and `SKIN.measure` caches measures. The kinds:
  `body` (the default: the outlined face, drawn a tenth larger than asked and never under `SKIN.MIN_BODY` = 13 px at
  scale 1), `head` (the outlined face at the size asked; the `display` atlas from 22 real pixels up), `display`, `tag`
  (no outline: ink on yellow and amber) and `mono` (the command line).
* `SKIN.sound("key" | "go" | "alert", volume)` plays a sound unless the "Key and alert sounds" setting is off.

Every helper falls back to a plain rect or the default font if a file is missing.

## Fonts and the OFL

* `mono`: **Recursive** with MONO=1, CASL=1 ("Mono Casual") at weight 700, size 16. Only the command line uses it.
  Copyright 2020 The Recursive Project Authors; its licence declares no Reserved Font Name.
* `body` (16), `tag` (22) and `display` (30): **Lilita One** (Copyright 2011 Juan Montoreano), the display face Holo
  and Sandtide also bake. Its licence reserves the name "Lilita", and a baked bitmap atlas can count as a Modified
  Version, so the shipped atlases are called **CHOAM Mono**, **CHOAM Body**, **CHOAM Tag** and **CHOAM Display** (the
  `name` field of the metrics); Recursive is renamed the same way for uniformity. Both originals are credited and
  `mod/fonts/OFL.txt` carries each licence in full.
* `body` and `display` have the black outline baked in (1 px and 2 px at 1x): white fill, black edge, so `hudText`
  tints the fill amber, green or red and the edge stays black. Their digits are tabular (every digit advances like the
  widest), so right-aligned prices line up. `mono` and `tag` have **no outline**: white fill at the glyph's own alpha.
* Glyph set: ASCII, Latin-1, Latin Extended-A, curly quotes, dashes, bullet, ellipsis, euro, trademark, multiplication
  and minus signs, `▲ ▼ ● ◆ ← → ↑ ↓ ±` and the box-drawing light lines. Glyphs the fonts lack (the filled circle and the
  box lines in Recursive; the arrows and shapes in Lilita One) are drawn by the generator from geometry; Latin
  Extended-A in Lilita One comes from Recursive's proportional face scaled to the same cap height. Other scripts draw as
  `?`: English sources only for 1.0.
* Mono glyphs all advance by the same number of pixels (19 at 2x for the 16 px face: 9.5 at 1x). Kerning is not
  extracted (the metrics carry an empty `kern`).

## Sounds

`key.wav` (about 70 ms tick), `go.wav` (two rising blips, 170 ms), `alert.wav` (two bell pulses, 450 ms): 16-bit mono
PCM at 44.1 kHz, synthesised from sines, a little noise and exponential envelopes, faded at both ends, peak -6 dBFS and
RMS under -18 dBFS. Played with `wum.audio`.

## The in-game check

`CHOAM.debugSwatch(true)` draws one sheet of every piece at (40, 40): the fonts in amber, green, red, cyan and white,
every keycap in every state, all icons, the cursor, and the frame, well, tabs, chip, toast, tooltip, scrollbar and tape.
`CHOAM.debugSwatch(false)` hides it; with no argument it only reports whether it is shown. From the harness: `lua.eval @choam CHOAM.debugSwatch(true)` then `mt.grab <name>`.
