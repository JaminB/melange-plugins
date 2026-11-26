## 1.0.0

- First version: the Landsraad rules panel. F8 opens a themed panel in the main menu, in local game set-up and in lobbies; Esc closes it and no key reaches the menu underneath.
- Mode cards (Classic opens the vanilla styles), tabs (Ctrl+Tab moves between them), search (Ctrl+F), a change counter, Undo (50 steps), and a question when a mode switch would lose your changes: Keep, Reset or Cancel.
- In a lobby the host's rules show read-only for everyone else, with what changed since you last looked in gold, a toast when the host changes them, and a pill that reads "Agreed 2/3". In a match F8 shows a compact read-only card on other players' turns.
- Weapons tab: a grid laid out like the in-game weapon panel, with the panel icons and current names, Ammo (Off, 1 to 9, infinite) and Delay ("Now", "Turn 3") steppers, optional crate weights, filters and tags, bulk actions (All infinite, All off, Delay all +1, Reset, Copy from mode), the Crate surprises weights, and keys: arrows, + and -, [ and ], 0, I, Enter for exact numbers.
- The rules editor, presets and Claude tabs arrive in later commits of this release.
- Needs Melange 0.18.0 or later.
- AI tools: Claude Code (and the in-game prompt) can read the rules and build a proposal with 16 tools. A proposal is separate from the host's rules; the host accepts it, or applies it at once with the Apply setting on direct. Only the host can change anything.
- AI tab: describe the match in 500 characters and Claude drafts a proposal you can Accept, Reject, Refine or Undo. It shows each step as it happens and the cost; the other players see "the host is drafting rules with Claude". With no Claude Code or API key a setup sheet explains how to connect one.
