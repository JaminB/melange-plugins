# Landsraad

The lobby rules panel for Worms Ultimate Mayhem. Pick a mode and edit the scheme, the weapons and the mode's own
settings in a themed in-game panel, in local game set-up and in network lobbies. Peers see the host's rules read-only.
Needs Melange 0.19.0 or later.

**F8** opens the panel in the main menu, in game set-up and in lobbies; **Esc** (or F8 again, or the close button)
closes it. While it is open the panel holds the keyboard, so no key reaches the menu underneath. The rules themselves
are applied by Melange, not by this plugin: Landsraad edits a draft and turns "Use these rules" on.

## Tabs

| Tab | What it does |
| --- | --- |
| Rules | The scheme fields in groups, with steppers, exact values, Reset and the locks a mode sets. |
| Weapons | A grid like the in-game weapon panel: Ammo and Delay per weapon, crate weights, filters, bulk actions. |
| Teams | Worms per team (1 to 8). A match holds 16 worms, or 32 on Melange 0.20 (4 teams of 8; Landsraad turns that on by itself when the teams that can start add up to more than 16, a team left at the lobby's count counting as 6, and checks again when players join or leave; every player then needs 0.20); a bigger total is cut down, the largest team first (8/8/8 plays as 6/5/5 on 16) and the Safe spawns switch. In a lobby the rows without a player are dimmed (the game deals which player is team 1 when the match starts). |
| Teams: your own team from your phone | In a local game, **Play my own team from my phone** hands the first team of the game's own set-up to the phone; no team is added. It turns "Use these rules" on. |
| Teams: Phone player | With Mentats and a Mentat plugin that plays from phones: **Add a Phone player** (in a lobby, pick whose PC the phone connects to), then press Connect phone on that PC and scan the code. It has no level or persona to set, Random never picks it, and the turn time is set to 120 s (Landsraad says so). |
| Teams: Mentats | With Melange 0.21 and the Mentat plugin: computer teams (level, persona, worms, side, and whose PC runs them), sides for every team, requests from other players that the host approves, and seat takeover. Hidden on Melange 0.19 and 0.20. |
| Mode | The match settings a mode declares (the host decides) and your own settings for other mods. |
| Presets | Load, save, rename, duplicate, delete and paste rule presets. |
| AI | Ask Claude for a proposal (or start from one of the ideas on the empty tab); Accept, Reject, Refine or Undo it. Needs Claude Code or an API key, and `landsraad` in `[AI] ToolMods` in Melange.ini. With Melange 0.21 the host's phone shows the same job and proposal in the lobby, also ones from an assistant connected over MCP; `[AI] Phone=0` turns that off. |

Ctrl+Tab moves between tabs and Ctrl+F searches. In a lobby only the host can change rules; everyone else sees them
read-only, with the pill "Agreed 2/3".

What differs from the mode's own values is marked in gold: a changed rule wears a gold edge and says what it was
("was 45 s"), a changed weapon wears a pip, each tab counts the changes behind it, and a value flashes when it changes
(a step, Undo, a preset, a proposal, the host). For everyone but the host, what is new since they last looked breathes,
and the toast and the footer say what the host changed ("Host changed Worm health: 100 hp to 150 hp").

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Open the rules panel | F8 | F8, Ctrl+Shift+L or Alt+L. |
| Panel size (%) | 100 | 80 to 130. The panel is 1280x800 at 1080p and never more than 92 % of the window. Below 1080p it stops shrinking at 80 % of that size, so the text of a 1280x720 window stays readable. |
| Ask before deleting a preset | on | |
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
