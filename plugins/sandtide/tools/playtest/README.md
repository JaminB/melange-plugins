# Sandtide 1.2.0 game tests (task sandtide-12)

Scripts as run on 2026-12-09 against the 0.21 private build (dist-va-t8off, asi sha256 f1b70804...). The paths inside
(`S=...`, the harness worktree, the build) are the author's machine: edit `st12-env.sh` first. They are test aids, not
part of the plugin package (the Store zips `mod/` only).

- `st12-teams.mjs six|eight|eight4 --build <dist> --sandtide <mod dir> --st12-watch <mod dir>`: offline 6 / 8 teams x 3 or 4
  worms (2 idle humans + stock CPU teams, rules mode `sandtide/sandworms`, 30 s glass). Checks a clock for every team, the v2
  wire (read from the session JSONL: the client logs `sandtide: WIRE <payload>` in the staged copies), the notes
  (`melange.note`, `wum.game.notes`), the alliance colours (`SANDTIDE_COLOURS()`), the turn order and ERROR/ASSERT lines.
- `st12-record-replay.sh` / `st12-replay.sh`: a 4-team Sandtide 1.1.1 match recorded (Wormsign), then replayed under the 1.2.0
  files. The replay needs `Wormsign.ReplayAnyContent=1` and the 1.2.0 files carrying version 1.1.1 (the recorded rules pin
  `deps.sandtide`). Compare the `WIRE` lines of both sessions: they must be equal.
- `st12-pair.sh`: LocalNet pair, Sandworms through Landsraad's rules, `pt desync`, notes equal on both peers.
- `st12-watch/`: a test-only client mod that records `melange.note` events (`ST12.all()`).
