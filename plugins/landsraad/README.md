# Landsraad

Set up a match in Worms Ultimate Mayhem on one page: what you play, who plays, Start. For local games and network lobbies.
Needs Melange 0.19.0 or later. Starting from the panel and computer players need Melange 0.21; computer players also need the
Mentat plugin.

**F8** opens the panel in the main menu, in game set-up and in lobbies; **Esc** goes back one step and then closes it. While
it is open the panel holds the keyboard, so no key reaches the menu underneath. The rules themselves are applied by Melange,
not by this plugin: Landsraad edits a draft and turns it on. The label in the corner of the menus says which match is next.

## The page

| Part | What it does |
| --- | --- |
| The match | Its name and version, the rules people change most, the map, and what you changed. **Change match** opens the other matches and the ones you saved. |
| Who's playing | One row per team. The letter is the side: press it to put teams together. A computer player's strength is on its row; a press on the row shows the rest (five strengths, character, side, worms, name). |
| + Computer player | Adds one: Medium, with a character. In a lobby the other players can ask for one and the host says yes or no. |
| + Person | Somebody who passes the mouse round, somebody on a phone, or you from your own phone. |
| Worms each, More | Worms for every team; under More, worms by start order, safe places, the most teams, computer players per person, and whether a computer takes over for somebody who leaves. |
| Start match | Starts the local game. **Same again** repeats the last match and **Me against a computer** starts one at once. In a lobby the lobby starts the match. |
| Play the normal game instead | The next match is the game's own; yours is kept. |

One step in, with **Back**:

| Page | What it does |
| --- | --- |
| Choose a match | A card for each kind with its versions (Kanly: Original, Melee), and your saved matches: use, copy, rename, save over, delete, or paste one from a friend. With Melange 0.21 the host's phone lists them in the lobby: a tap plays one, with Undo, and no Claude is needed. |
| Rules and weapons | Rules in groups, with exact values and the locks a match sets; weapons in a grid like the game's own, with shots, delay and crate chances; and what you changed, each with a way back. Ctrl+F searches. |
| Ask Claude | Describe a match and look at the proposal before you use it. Needs Claude Code or an API key, and `landsraad` in `[AI] ToolMods` in Melange.ini. With Melange 0.21 the host's phone shows the same proposal; `[AI] Phone=0` turns that off. |
| Your settings | The gear: your own settings for every mod, on this PC only. |

A saved match can hold who played and the map. They are kept beside the file, in Landsraad's own data, so the file stays
readable for older versions and for other people.

In a lobby only the host changes the match; everyone else sees all of it, and can save a copy. If the host leaves and you become
the host, the normal game is next until you press **Play my match**. A match holds 16 worms, or 32 on
Melange 0.20; a bigger total is cut down, the largest team first, and the page says so. Sandworms gives each team one clock
for the whole match, which is short for somebody on a phone; the page offers more time.

What differs from the match's own values is marked in gold and says what it was. For everyone but the host, what is new
since they last looked is gold too, and a message says what the host changed.

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Open the match panel | F8 | F8, Ctrl+Shift+L or Alt+L. |
| Panel size (%) | 100 | 80 to 130. The panel is 1280x800 at 1080p and never more than 92 % of the window. Below 1080p it stops shrinking at 80 % of that size, so the text of a 1280x720 window stays readable. |
| Ask before deleting a saved match | on | |
| Tell me when the host changes the rules | on | |
| Apply Claude's proposed rules | confirm | `confirm` asks first; `direct` applies at once. |

## Permissions

Landsraad is client-only. It asks for `rules: "edit"` (to edit the rules draft in Melange) and `modSettings: true` (to
list the settings other mods declare). It has no file access and no network access.

## Credits and licences

Landsraad is MIT-licensed. Its panels, icons, cursor and font atlases in `mod/textures` and `mod/fonts` are **derived
assets**: they are vendored, unchanged, from Holo, where scripts in `tools/` generate them (see `tools/README-art.md`).
The fonts are baked from Lilita One, Baloo 2 and Rubik, all under the SIL Open Font License 1.1, and renamed "Holo
Display" and "Holo Body" because Lilita One reserves its font name. The three licences are in `mod/fonts/OFL.txt`.
Nothing is taken from the game's files, and the plugin carries no publisher names, logos or artwork. It is not made or
endorsed by the game's publisher.

## Development

The Lua sources are in `src/`, one fragment per file. `python tools/build_lua.py` joins them into
`mod/client/init.lua` (committed; `--check` fails when it is stale). `python tools/tests/run_tests.py` runs the offline
tests against a mock `wum`; it needs a Lua 5.4 interpreter (set `MELANGE_LUA`, or build `lua54_cli` in the Melange
checkout next to this repo). `python tools/check_changelog.py` checks the changelog the way the Store reads it.

`src/55_atlas.lua`, `src/60_skin.lua`, `src/70_widgets.lua`, the fonts and textures, and the art generators are Holo's
UI kit; Landsraad's own motion and marks (fades, the flash of a changed value, the selection ring, empty states) are in
`src/74_fx.lua`. `python tools/sync_kit.py --check` fails if a vendored file changed or no longer matches the Holo commit
recorded in `tools/kit.lock.json`; `--diff` shows what Holo has changed since; `--update` pulls it on purpose.
