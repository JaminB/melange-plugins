# CHOAM art

Everything CHOAM draws or plays is generated here from code and two OFL fonts. Nothing is taken from the game's files
and no vendor's mark, logo or colour scheme is imitated: the CHOAM mark is a cartoon three-ring glyph plus the word in
the tag face. The generated files are committed; every generator has `--check` (byte compare with the files on disk),
and `tools/tests/test_art.py` runs all of them.

| Script | Writes |
|---|---|
| `make_font.py` | `mod/fonts/{mono,mono_s,tag,display}.{png,json}`, `mod/fonts/OFL.txt` |
| `make_panels.py` | `mod/textures/ui/panels.png`, `mod/textures/ui/keys.png` |
| `make_icons.py` | `mod/textures/ui/icons.png`, `mod/textures/ui/cursor.png` |
| `make_sounds.py` | `mod/sounds/{key,go,alert}.wav` |
| any of the first three with `--emit-lua` | `src/55_atlas.lua` (layouts of all atlases and fonts) |

After editing a script: run it, run `python tools/make_font.py --emit-lua` (it rewrites the layout of all atlases), then
`python tools/build_lua.py`. Python needs numpy and Pillow. `make_font.py` downloads the two fonts once into
`tools/.cache` (git-ignored; override with `CHOAM_FONT_CACHE`) from the `google/fonts` commit and sha256 in
`fonts.lock.json`.

The whole set is about 1.0 MB (fonts 0.63 MB, textures 0.29 MB, sounds 0.06 MB); the limit is 1.5 MB, and no image is
larger than 2048 px.

## Look

A black 4 px wobbly outline, a white 2 px rim on interactive parts (hover on keycaps, the chip, the active tab), a hard
shadow (+3,+5 px, 45 %, 4 px blur) baked into the margin, an 18 px panel radius. All PNGs are authored at 2x: load them
with `wum.draw.texture(file, {mips = false})` and draw nine-slices at `scale = 0.5`. The palette sits inside that frame
(`SKIN.C` in `src/60_skin.lua`, `_art.py` for the generators):

| Token | Hex | Use |
|---|---|---|
| `bg` | `#0A0E12` | panel background |
| `well` | `#111A22` | command and input wells |
| `grid` | `#1E2A34` | grid lines |
| `amber` | `#FFA828` | default text, selected row |
| `white` | `#F4F1E8` | values |
| `cyan` | `#5EC8FF` | field labels |
| `up` / `down` | `#38D94A` / `#FF4B3E` | moves |
| `yellowKey` | `#FFD21F` (ink `#1A1004`) | sector keys |
| `cancel` / `go` | `#E8221A` / `#2DBE3C` | CANCEL and GO keys |
| `title` | `#1D5060` | title band, the teal of the game's frontend |

## `55_atlas.lua` and `60_skin.lua`

`55_atlas.lua` fills `SKIN.atlas` and `SKIN.fonts`; its header says what each number means. All rectangles are texture
pixels of the 2x PNGs and use named fields.

* `SKIN.atlas.panels.rects[name] = {x, y, w, h, l, t, r, b, pad = {l, t, r, b}}`: the source rect, the nine-slice insets
  for `wum.draw.hudNine`, and the transparent margin that holds the shadow (the visible shape starts at `pad`).
  `SKIN.nine(name, x0, y0, x1, y1, o)` puts the visible shape on the given rect. Names: `frame`, `frame_title` (a frame
  with the teal title band built in; `rect.bar` is the band's height from the shape's top, and `SKIN.titleBar(scale)`
  gives it in pixels: content starts that far below the top), `well`, `tab`, `tab_on`, `chip`, `toast`, `tape`,
  `scrollbar`, `scrollbar_thumb` (vertical, stretch them vertically only), `tooltip`.
* `SKIN.atlas.keys.rects[colour][state]` with colours `yellow, red, green, grey` and states `normal, hover, press, off`:
  one keycap shape, 96x64 at 2x, stretching horizontally. `SKIN.key(colour, state, x0, y0, x1, y1, label)` draws it and
  centres the label in the tag face (ink on yellow, white on the others, dim when off). Hover has the white rim, press
  is darker with a flatter shadow, off is grey.
* `SKIN.atlas.icons = {file, w, h, cell = 72, states, rects}`, `rects[name] = {{x, y, w, h}, ...}` one entry per state
  (normal, hover, press, off), 36 px at 1x. Names: `up down flash search star close split1 split2 split4 pin link
  news warning crown spinner1..spinner8`. `SKIN.icon(name, x, y, size, state)`; `SKIN.spinner()` names the frame for now.
* `SKIN.atlas.cursor = {file, w, h, hot = {x, y}}`: the amber arrow (96x96 at 2x), `hot` is its tip in texture pixels.
  `SKIN.cursor()` returns the texture id and the hot spot for `wum.input.pointer(true, {cursor = tex})`.
* `SKIN.fonts.<mono|mono_s|tag|display> = {png, json, size, w, h}` for `wum.draw.font(png, json)`; `size` is the pixel
  size at scale 1 (16, 12, 22, 30). Exactly four fonts are loaded, the per-mod maximum, by `SKIN.ensure()` on the first
  draw. `SKIN.text(x, y, text, size, rgb, {kind = ...})` picks the face (`mono` falls to `mono_s` below 14 px) and
  `SKIN.measure` caches measures.
* `SKIN.sound("key" | "go" | "alert", volume)` plays a sound unless the "Key and alert sounds" setting is off.

Every helper falls back to a plain rect or the default font if a file is missing.

## Fonts and the OFL

* `mono` and `mono_s`: **Recursive** with MONO=1, CASL=1 ("Mono Casual") at weight 700, sizes 16 and 12. The data grid
  and the command line use them. Copyright 2020 The Recursive Project Authors; its licence declares no Reserved Font Name.
* `tag` (22) and `display` (30): **Lilita One** (Copyright 2011 Juan Montoreano). Its licence reserves the name
  "Lilita", and a baked bitmap atlas can count as a Modified Version, so the shipped atlases are called **CHOAM Mono**,
  **CHOAM Tag** and **CHOAM Display** (the `name` field of the metrics); Recursive is renamed the same way for
  uniformity. Both originals are credited and `mod/fonts/OFL.txt` carries each licence in full.
* `mono`, `mono_s` and `tag` have **no outline**: white fill at the glyph's own alpha, so `hudText` can tint them amber,
  green or red on a dark panel with no black halo. `display` has the black outline baked in (2 px at 1x) for the big
  last price and toasts.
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

`CHOAM.debugSwatch(true)` draws one sheet of every piece at (40, 40): the four fonts in amber, green, red, cyan and white,
every keycap in every state, all icons, the cursor, and the frame, well, tabs, chip, toast, tooltip, scrollbar and tape.
`CHOAM.debugSwatch(false)` hides it; with no argument it only reports whether it is shown. From the harness: `lua.eval @choam CHOAM.debugSwatch(true)` then `mt.grab <name>`.
