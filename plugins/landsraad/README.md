# Landsraad

The lobby rules panel for Worms Ultimate Mayhem. Pick a mode and edit the scheme, the weapons and the mode's own
settings in a themed in-game panel, in local game set-up and in network lobbies. Peers see the host's rules read-only.
Needs Melange 0.18.0 or later.

**F8** opens the panel in the main menu, in game set-up and in lobbies; **Esc** (or F8 again, or the close button)
closes it. While it is open the panel holds the keyboard, so no key reaches the menu underneath. The rules themselves
are applied by Melange, not by this plugin: Landsraad edits a draft and turns "Use these rules" on.

## Tabs

| Tab | What it does |
| --- | --- |
| Rules | The scheme fields in groups, with steppers, exact values, Reset and the locks a mode sets. |
| Weapons | A grid like the in-game weapon panel: Ammo and Delay per weapon, crate weights, filters, bulk actions. |
| Mode | The match settings a mode declares (the host decides) and your own settings for other mods. |
| Presets | Load, save, rename, duplicate, delete and paste rule presets. |
| AI | Ask Claude for a proposal; Accept, Reject, Refine or Undo it. Needs Claude Code or an API key, and `landsraad` in `[AI] ToolMods` in Melange.ini. |

Ctrl+Tab moves between tabs and Ctrl+F searches. In a lobby only the host can change rules; everyone else sees them
read-only, with the pill "Agreed 2/3".

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Open the rules panel | F8 | F8, Ctrl+Shift+L or Alt+L. |
| Panel size (%) | 100 | 80 to 130. The panel is 1280x800 at 1080p and never more than 92 % of the window. |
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
UI kit. `python tools/sync_kit.py --check` fails if a vendored file changed or no longer matches the Holo commit
recorded in `tools/kit.lock.json`; `--diff` shows what Holo has changed since; `--update` pulls it on purpose.
