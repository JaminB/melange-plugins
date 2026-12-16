## 1.3.0

- Mentats (Melange 0.21.0 and the Mentat plugin): the Teams tab adds computer teams. Each has a name, the player whose PC runs it, a level (CPU 1 to CPU 5, God), a persona (Random is settled when it is added), its worms and a side. In a local game say how many teams you pick yourself under Players' teams.
- Players can ask: in a lobby everyone but the host sends a request from the Teams tab, and the host approves or denies it. The host sets how many Mentats each player may have (2 at first) and how many teams play in all (up to what Melange holds).
- Sides: put any team with any other, up to 4 sides. Turns go round the sides as the game does it, and a note says what that means when the sides are uneven.
- Seat takeover, off until the host turns it on: a Mentat plays for a player who leaves or goes idle for 2 turns.
- The preview shows the worms every team gets after the game's limit, and why a start is held.
- When a player leaves, the Mentats on that PC move to the host and the sides are put right.
- Phone players: **Add a Phone player** in the Teams tab makes a team that someone plays from their phone, on the PC you pick. It needs a Mentat plugin with phone play. The turn time becomes 120 s, and Landsraad says so.
- **Play my own team from my phone** (local games): one switch in the Teams tab. Your first team in the game's set-up is played from the phone and no team is added.
- A Phone player turns "Use these rules" on. The switch is off after every start of the game: with a phone's team set up and the switch off, the menu and the Teams tab say so.
- The Teams tab warns when a phone's team is set up in a mode with one clock per team for the whole match (Sandworms), and when the last local match got another number of teams from the game's own set-up than Players' teams says.
- A Phone player whose player is not in the lobby yet stays theirs and waits for them (it no longer moves to the host), and the Teams tab says so.
- With Melange 0.21 a player who hosts or joins from their phone plays their own team from it: that needs no Phone player here, and adds no team.
- AI from the host's phone (Melange 0.21): describe the match in the lobby, then use, change, decline or undo the proposal.
- Fixed: a follow-up to Claude's proposal started over when you had rules of your own.
- Two MCP tools, `roster_get` and `roster_set`.
- Matches without Mentats, sides or takeover keep the same rules document as 1.2. On Melange 0.19 and 0.20 the Teams tab is unchanged.

## 1.2.0

- Up to 32 worms on Melange 0.20.0: 4 teams of 8 now play, offline and online. The Teams tab turns the core's `slots` 32 on by itself when the counts of the teams that could start add up to more than 16 (a team left at the lobby's count counts as 6, the most it can bring), and turns it off again when they no longer do, so a small set-up still plays with Melange 0.19 players. In a lobby the host checks it again when players join or leave and when a start is held; every player then agrees again. The preview reads the core's own plan ("With 4 teams: 8/8/8/8 - 32 worms (every player needs Melange 0.20)"), and a lobby warns that players on Melange 0.19 or older can't start such a match.
- On Melange 0.19 nothing changes: the match still holds 16 worms and 8/8/8/8 plays as 4/4/4/4. Worm lighting and some mode skins (Sunstone, Bloodsand, Kindjal) are not drawn for worms past the 16th.
- Still needs Melange 0.19.0 or later.

## 1.1.0

- Teams tab: worms per team. An All teams stepper (1 to 8) or one stepper per team (1 to 8, or "lobby" for the lobby's own count), a Safe spawns switch, and Reset to lobby count. Online the game deals which player is team 1 when the match starts, so the rows say Team 1 to Team 4 and name nobody; in a lobby the rows without a player are dimmed. A match holds 16 worms in all: a bigger total is cut down, the largest team first (8/8/8 plays as 6/5/5), and the preview line shows it.
- In a lobby only the host edits it; everyone else sees it read-only, with a toast when the host changes it. Undo, presets and the AI tab cover it too.
- Needs Melange 0.19.0 or later. Melange 0.18 refuses presets that carry teams.

## 1.0.0

- First version: the Landsraad rules panel. F8 opens a themed panel in the main menu, in local game set-up and in lobbies; Esc closes it and no key reaches the menu underneath.
- Mode cards (Classic opens the vanilla styles), tabs (Ctrl+Tab moves between them), search (Ctrl+F), a change counter, Undo (50 steps), and a question when a mode switch would lose changes: Keep, Reset or Cancel.
- Rules tab: every scheme field in groups (time, worms, sudden death, crates, objects, match) with steppers, exact values, Reset and locks. The mode's featured fields come first.
- Weapons tab: a grid like the in-game weapon panel, with Ammo (Off, 1 to 9, infinite) and Delay steppers, crate weights, filters, tags, bulk actions, Copy from mode, the Crate surprises weights, and keys: arrows, + and -, [ and ], 0, I, Enter.
- Mode tab: the settings the mode and other mods declare. In a lobby the host's match settings show read-only for everyone else; your own settings stay editable.
- Presets tab: Load, Save, Save as, Rename, Duplicate, Delete and Paste preset, with the problems of a bad preset listed.
- In a lobby the host's rules show read-only for everyone else, with what changed in gold, a toast and a footer line that say what the host changed, and a pill that reads "Agreed 2/3". In a match F8 shows a read-only card on other players' turns.
- Changes show at a glance: a gold edge and "was 45 s" on a changed rule, a pip on a changed weapon, a count on each tab, and a flash when a value changes. Below 1080p the panel stops shrinking at 80 %, so a 1280x720 window stays readable.
- AI tab: describe the match in 500 characters and Claude Code or an API key drafts a proposal to Accept, Reject, Refine or Undo, with live steps and cost; a long proposal is condensed ("37 weapons: delay Turn 4"). 16 MCP tools let Claude Code read the rules and build a proposal. Only the host can change anything.
- Needs Melange 0.18.0 or later.
