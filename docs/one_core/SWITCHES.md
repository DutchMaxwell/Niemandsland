# One-core switches

The environment switches that steer the one-core doors (the Rust rules core taking an activation
instead of the GDScript table). Each one is read ONCE per process unless the row says otherwise, so
set it before the game starts; the tests bypass the env and set the static seam instead.

## The door switches

| Switch | Default | Read at | What it does | Retires with |
|---|---|---|---|---|
| `NML_CORE` | RETIRED 06.12.2026: no longer read. The core is mandatory at runtime; the start menu refuses to open a table without it | nowhere: `BattleSim.core_enabled()` (`scripts/solo/battle_sim.gd`) is the class table's fact, read once; tests pin the seam `BattleSim._core_env` | Nothing turns a loaded core off any more. The GDScript planner still runs where the tests pin the seam to 0 (the table-path witnesses) and where the core declines a plan | retired (openspec change `core-mandatory-runtime`) |
| `NML_ONE_CORE_HOTSEAT` | RETIRED 09.12.2026: no longer read. A local hotseat Automatic table always resolves through the core (with the switch off nobody could shoot: the table volley resolver is gone). | - | - | - |
| `NML_CORE_SLICE` | unset (or `deny`) = both doors read the measured deny-list (C-19 for the AI door, H-30 / DS-109 for the human door); `allow` (or `plain`) = the narrower allow file for both doors | `scripts/solo/core_slice.gd:90` (`allow_switched`, `live_path`, `human_path`) | Picks the slice file behind "does the core take this unit": the deny-list (`assets/solo/core_slice_deny.json`, listed primitives and names are refused) or the allow file (`assets/solo/core_slice_allow.json`, only the move-through group beyond units with no rule). `allow` is not a way back: it takes fewer units, so more AI volleys are HELD and more player shots become free dice rolls. C-19 switched the AI door (the one the gate measured); H-30 / DS-109 switched the human door (lifecycle, move path, shot) to the same slice. The first load prints one line naming both modes (`[CORE] shoot slice: ...`) | the allow file and the switch go after one release (no step named yet); the deny list only shrinks and the switch dies with the slice predicate |
| `NML_CORE_SHADOW` | OFF (`1` / `on` turns it on) | `scripts/solo/core_shadow.gd:39` | Soak-only: keeps a second core board and the table's tray-roll tap for EVERY OPR AI activation. The volley, cast, and melee compares are gone (the core resolves all three; the cast replay `NML_CORE_SHADOW_CAST` and its planted faults `NML_CORE_SHADOW_PLANT` went with one-core-cast K1). No die, no line, no landing | no step named yet (decision M-2 (a) drops shadow mode; no step number assigned) |
| `NML_CORE_SHADOW_SLOTS` | OFF (`1` / `on` turns it on below `EPOCH_94_PARITY_BATCH`; always ON from epoch 94 onward) | `scripts/solo/core_shadow.gd:31` | Soak-only: compares which specific model slots survived in shadow diffing even below epoch 94 (from `EPOCH_94_PARITY_BATCH` onward `slots_enabled()` is always true) | no step named yet (retires with shadow mode) |
| `NML_CORE_SELFCHECK` | OFF (`1` turns it on) | `scripts/solo/solo_controller.gd:3851` (read live when the header is built) | Debug diagnostic seam, never on a shipped path: prints the core header summary (`[CORE] HEADER sent ...` and `[CORE] HEADER read ...`) via `_core_header_report` when the game header is sent to the core | no step named yet (debug seam) |
| `NML_ONE_CORE_CHOICE_WOUND_ALLOC` | ON (`0` / `off` turns it off) | `scripts/solo/core_activation.gd:461` (built from `CHOICE_KINDS`, `:448` / `CHOICE_DEFAULT_ON`, `:449`) | The per-choice family's wound-allocation member: with it on the core opens a `wound_alloc` choice and the human owner's click list answers it (one slot per wound, a slot may repeat); with it off nobody is asked and the core lands its automatic order | P4.D-27 (the interim wound-prompt guard is deleted; the switch stays as the automatic-order setting) |
| `NML_ONE_CORE_CHOICE_INTERFERENCE` | ON (`0` / `off` turns it off) | `scripts/solo/core_activation.gd:461` (built from `CHOICE_KINDS`, `:448` / `CHOICE_DEFAULT_ON`, `:450`) | The same family's interference member: with it on the core asks each human foe slot that holds tokens how many it spends against an open AI cast (`interference:<seq>:<caster>:<slot>`), answered through `_owner_choice`; with it off an open AI cast is refused by the probe before any die and HELD (one line, counted, no token spent); the table prompt is gone with the table cast (one-core-cast D4/D5), so nothing prompts | one-core-cast K2 |
| `NML_ONE_CORE_CHOICE_TAKEDOWN_MODEL` | ON (`0` / `off` turns it off) | `scripts/solo/core_activation.gd:461` (built from `CHOICE_KINDS`, `:448` / `CHOICE_DEFAULT_ON`, `:449`) | In solo play the player picks a model for Takedown Shot or Takedown Strike. From epoch 192 a volley aimed at a joined Hero offers the whole unit, including the Hero. A melee attack against the unit also offers the Hero. Turning this off leaves the pick to the core. | no step named yet; the kill-credit widening P4.D-34 needs the choice, no retirement step is written |
| `NML_ONE_CORE_CHOICE_STRIKE_BACK` | ON (`0` / `off` turns it off) | `scripts/solo/core_activation.gd:461` (built from `CHOICE_KINDS`, `:448` / `CHOICE_DEFAULT_ON`, `:449`) | The same family's melee strike-back member: with it on a charge against a human-owned defender probes `strike_back:<charger>:<defender>` so the defender chooses whether to strike back; off = automatic strike-back | no step named yet |
| `NML_ONE_CORE_CHOICE_REANIMATION` | ON (`0` / `off` turns it off) | `scripts/solo/core_activation.gd:461` (built from `CHOICE_KINDS`, `:448` / `CHOICE_DEFAULT_ON`, `:450`) | The same family's Reanimation member: with it on a human-owned activation start outside online rooms probes `reanimation:<unit>` so the owner allocates restored models; off = automatic allocation | no step named yet |
| `NML_ONE_CORE_CHOICE_PARRY_PICK` | ON (`0` / `off` turns it off; from rules epoch 245) | `scripts/solo/core_activation.gd:502` (built from `CHOICE_KINDS`, `:488` / `CHOICE_DEFAULT_ON`, `:491`) | The same family's Parry member: with it on, from rules epoch 245, a melee defender whose Parry roll can cancel only some hits from more than one group is asked which hits to block; the answer is `<counts>@<mark>` and the core applies it. Off = the core keeps its suggested hits | no step named yet |

The choice switches share one read (`NML_ONE_CORE_CHOICE_<KIND>`, upper-cased id prefix at `:502`).
The choice switches are read on the machine that resolves the question, not on the owner's table.
`CHOICE_KINDS` (`:488`) lists the six probe-gated kinds tabled above (`takedown_model`, `wound_alloc`,
`interference`, `strike_back`, `reanimation`, `parry_pick`) checked by `any_choice_enabled()`. `CHOICE_DEFAULT_ON`
(`:489`–`:491`) decides which kinds start ON (`0` / `off` opts out) — covering all six above plus the
inline runtime choice kinds (`versatile_mode`, `spot_markers`, `blast_split`, `push`, `push_to`,
`push_replace`, `post_melee`, `hero_morale`, `tag_target`, `mind_control`). The last two let the player
pick Precision Tag targets and direct a forced move after a failed morale test. Set
`NML_ONE_CORE_CHOICE_TAG_TARGET` or `NML_ONE_CORE_CHOICE_MIND_CONTROL` to `0` or `off` to
leave the corresponding choice to the core.

## Other NML reads in the same files

Not door switches, listed so the reproduction below finds nothing unaccounted for:

| Switch | Default | Read at | What it does |
|---|---|---|---|
| `NML_TABLE_CENSUS` | unset = no dump | `scripts/solo/core_activation.gd:2209` | A path: a both-AI game writes the runtime counter (reasons, reason sets, core runs/refusals, shadow records) as JSON when it ends |
| `NML_SIM_SPACING` | ON (`0` / `off` opts out) | `scripts/solo/battle_sim.gd:35` | Whether the imagination's resolve honours the 1" no-go spacing rule |
| `NML_SIM_CAST` | OFF (`1` / `on`) | `scripts/solo/battle_sim.gd:47` | Whether resolve() runs the cast sub-phase instead of the legacy shoot-rider |
| `NML_HERO_FOLD` | OFF (`1`) | `scripts/solo/battle_sim.gd:69` | Folds a joined hero into its host inside the imagination (process-wide; the difficulty preset also sets it) |
| `NML_PROFILE` | OFF (`1` / `on`) | `scripts/solo/battle_sim.gd:78` | Wall-clock profiling of the trainer path (buckets nest: plan/resolve/spacing/cast/clone) |

## Keeping this list true

Run from the repository root. The output must match the reads tabled above (the reads in the four
door files, 1 in the controller; the last command shows the kind lists and the single read that
builds every choice name):

```
grep -rn 'OS.get_environment("NML_' scripts/solo/core_activation.gd scripts/solo/core_slice.gd \
    scripts/solo/core_shadow.gd scripts/solo/battle_sim.gd
grep -n 'OS.get_environment("NML_CORE_SELFCHECK' \
    scripts/solo/solo_controller.gd
grep -n 'CHOICE_KINDS\|CHOICE_DEFAULT_ON\|OS.get_environment("NML_ONE_CORE_CHOICE' \
    scripts/solo/core_activation.gd
```

A new read in one of these files, or a new choice kind, is a row here in the same diff. The
retirement column follows the deletion-blocker list in `test/one_core/deletion_blockers_test.gd`
and the door-first plan's step numbers; "no step named yet" is a fact, not a promise.

See also `docs/one_core/STATE_DELTA_INVENTORY.md` for what the core may hand back to the table.
