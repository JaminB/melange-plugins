## 1.6.0

- For computer players (Melange 0.21 and an AI plugin): Kindjal now says what its scripted weapons do. The Grave Spade's
  dig, strike and once-per-team execution, the Acid Flask's side bursts, the poison weapons, the Crucible and the Buddy
  Bomb's second press are declared, and each match tells which teams have used their execution.
- Nothing changes in play, and Kindjal still needs only Melange 0.16.0.

## 1.5.0

- The Grave Spade's victim begs for its life while the blade is over it, in the voice the game gives it: a gasp as it is
  hit and as it lands on its back, then pleas while the blade rests on its chest, and a last scream as the spade goes
  up, cut off dead at the chop. The lines are the game's own speech for that voice, picked line by line for every one of
  the game's 31 voices ("Oh, leave me alone!", "Can ye noo leave me be?", "A thousand apologies", "'Tis but a
  scratch"), plus new ones remixed from them: stuttered and repeated "No"s, pleas said twice and cut short, sobs and
  shaking breaths. Nothing is shipped: Melange 0.17 reads the lines from the player's own install. With an older
  Melange the execution is silent as before. A new setting turns it off.

## 1.4.1

- Every team gets its own Grave Spade execution: each team's first spade strike on a worm in a match is the one-shot
  execution (the cinematic, the kill and the gore), instead of only the first strike in the whole match. In a four-team
  match there can be four. After a team's execution its strikes do what the Shiv does. Still decided in the sim, so
  every online player sees the same.

## 1.4.0

The Grave Spade, a new weapon. Needs Melange 0.16.0.

- It takes the Binoculars' panel cell (41): the Binoculars are not on the panel while Kindjal is on. The Nail Bat is
  unchanged.

- A tool first: tap fire to dig a scoop along your aim, hold it to keep digging. It cuts any land or building the game
  can destroy; water is never touched. A worm can dig itself a cave in one turn. Digging never ends the turn, and a
  worm that falls or jumps stops digging.
- A press with a worm in reach is a strike, and ends the turn at once.
- The first spade strike in the match is an execution, whatever the victim's health. The camera circles the pair, the
  victim falls on its back, the attacker climbs on top of it, sets the blade on its chest, raises the spade and takes
  its head off, and the head rolls away while the body lies there for its throes. After that a strike does exactly
  what the Shiv does.
- With Bloodsand 1.6 it is the goriest thing in the game (pumping neck jets, gibs, pools, a blood trail behind the head);
  without it the head comes off in dust and sand.
- The worm's hands follow the spade through every scoop and strike (Melange 0.16 worm poses). New icon, model,
  severed-head model, dirt and dust sprites, and ten sounds.
- New setting: Grave Spade execution camera. New previews in the Lua menu.
- Net safe: every dig, the kill and the once-a-match flag are decided in the sim; everything shown is local. The head
  comes off only when the sim's kill does: a victim that dies first (drowned, eaten by the sands) keeps its head.
- The execution frees only the worms it pinned and the turn hold it armed, so Sandtide's curse and tour are untouched.
- On a map's flat height-field ground the spade digs pits and trenches; caves are dug in voxel land and buildings.

## 1.3.1

- The Buddy Bomb's panel and HUD icon is now his face: a black curly labradoodle with floppy ears, big brown eyes and
  his tongue out, with a lit stick of dynamite under his collar.
- He is a longer dog: his body is stretched by about a third, and his legs and walk are unchanged.
- His dynamite is a whole vest now: rows of bright red sticks round his back and down both flanks, taped, with a timer
  and a red light on top and a lit fuse, so it reads from the side at the game's camera distance.
- A few little pink and red hearts float up when he is set down.
- More blood when he goes off: a red mist, a wider and denser spray with heavy gouts in it, and a pool of blood on the
  ground under the blast. With Bloodsand on, the burst is a little smaller, as Bloodsand gibs the worms caught in it.

## 1.3.0

- The Rabid Flock (the Sheep's slot) is now the Buddy Bomb: a black curly labradoodle with three sticks of dynamite on his
  back, with his own model, panel and HUD icon. He walks and hops like the sheep did and goes off on a second press of
  fire or when the 30 s fuse runs out.
- A bigger blast than the sheep: 115 damage over 160, crater 130, knockback 0.50 over 175, with the large explosion
  effect (was 95 over 130, crater 105, 0.39 over 145).
- The sheep's baa is gone from the Buddy Bomb. He barks while he walks, yelps just before the fuse runs out (or at the
  blast when set off early), falls quiet the moment he hits water, and leaves tufts of fur and a spray of blood where
  he went off.
- The Plague Ram and Dead Star keep the rabid sheep they hold before they take off, and keep their own sounds.
- He does not go off when he touches a worm: the game's sheep hops over worms in its way, and the setting that changes
  that cannot be written by a plugin yet.

## 1.2.0

- The acid eats Sunstone's human skin: with Sunstone 2.2's Worm skin on a tone, the acid finds the skin by the mark
  Sunstone leaves in the scene instead of by the game's peach colour (which a human tone no longer has), and lights itself
  by that worm's skin brightness, so it looks the same on a dark skin as on the peach. It still leaves blood, wounds and
  guts alone. With Sunstone 2.2 the game's peach is found by the mark too, so the acid also shows under Lunar's purple
  light. The colour test always counts too, so should Sunstone's shader not run the peach is still found. On a dark tone
  the acid covers more of the skin under it, so it reads as the poison's green, not a faint olive stain. Nothing changes
  without Sunstone 2.2.
- With Sunstone 2.2, the acid also shows on a worm seen through a ledge (the game shows the worm whose turn it is through
  what stands in front of it), a little fainter, instead of stopping in a hard line at the ledge's edge.
- The preview event (`mod.kindjal.preview`, `what = "acid"`) takes `target = "active"` to coat the active worm.

## 1.1.0

- Knockback brought back to near the game's own: every weapon now throws worms about 1.2 times as hard as vanilla, over
  about 1.1 times the reach, instead of two to three times as hard (the Ripper 0.64 to 0.35, the Gorger 1.80 to 0.72,
  the Earthquake Ass 1.30 to 0.56, the Crucible 1.35 to 0.62). Damage, blast radius and craters are unchanged.
- The Railspike, Knifeman and Rust Canister, which have no knockback in the game, get a small one.
- Knockback is tunable: `KNOCKBACK`, `REACH` and `MELEE` at the top of `mod/sim/main.lua` scale every knockback and
  reach, the three new weapons included. They live in the sim script, not on the Mods page, because the match cannot
  read Mods-page settings; the file is content-hashed, so every online player must have the same values.
- Two optional add-on plugins pick a different knockback power: Kindjal Heavy (about 1.7 times vanilla) and Kindjal
  Brutal (the 1.0.0 numbers). Enable one; every online player must enable the same one.
- Weapon descriptions no longer promise worms thrown across the map.

## 1.0.0

First release. Needs Melange 0.9.0 or later.

- Every vanilla weapon re-statted darker at match start (damage, blast radius, crater, knockback) and renamed: Nail
  Bat, Hellfist, Shiv, Railspike, Ripper, Pipe Bomb, Blast Keg, Profane Grenade, Plantain Hell, Nail Cluster, Bear Trap,
  Harpoon, Carpet Bombing, Carrion Drop, Earthquake Ass, Rabid Flock, Plague Ram, Hangwoman, Knifeman, Gorger, Dead
  Star, Slug Gun, Elephant Gun, Gibbet Turret, Plague Arrow, Rust Canister.
- Three new weapons: Acid Spitter, Acid Flask and Crucible, with their own icons and models; every renamed weapon
  gets its own panel and HUD icon.
- Models: every renamed weapon has its own held and/or projectile model (37 mesh banks), and the Airstrike and Super
  Airstrike helicopters are replaced by a black and a bone-white gunship. 19 banks are static meshes built from
  scratch; 18 are clones of vanilla skinned meshes that keep the game's rig, skin weights, animation clips and UV layout
  (see "What is derived from the game" in the README). Seen in play so far: the Nail Bat, Acid Flask and Crucible in hand.
- Acid that clings to a worm's skin, bubbles and smokes; acid puddles; melee impact sparks and hit-flash; new sounds.
- Content mod: every player in an online match needs the same version.
