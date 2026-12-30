# State-delta inventory (One core P4.0-3)

The core resolves an activation on a captured `State`, then hands a result back to the table. This
file lists every field of that `State` and asks, field by field, which of the return surfaces can
carry a change of it back to the table that ran the activation.

Source of the field list: `core/nml-core/src/state.rs` (`pub struct State`). The test
`test/one_core/state_delta_inventory_test.gd` re-parses that struct and reddens when a field is
missing here or listed here but gone from the struct. Add or remove a row in the table below in the
same commit as the struct change.

## Return surfaces

- **Delta** — `delta_of` builds a `UnitDelta` for each changed unit in
  `core/nml-core/src/activation.rs`. `delta_array` in `core/nml-core-godot/src/actcall.rs` serializes
  it for `land_delta` in `scripts/solo/core_activation.gd`. The table checks the surviving model
  count and applies changes including Shaken, surviving model positions, Fatigue, casts, marker
  pools, round stamps, spent feats and buffs.
- **Landings** — `land_step` in the same script applies each step's model positions, wounds and
  deaths (`at`, `wounds_left`, `dead`).
- **MP rows** — `rows` in the same script records each unit's ID, activation flag, Shaken flag
  and model list. Each model contributes its index, wounds, alive flag and position in millimetres
  (null without a live model node). Regiments with a tray also carry its yaw in millidegrees and
  the formation's frontage. `rows_match` compares the two tables and `on_mismatch` handles resync.
- **Capture side (IN)** — what the core is told before the activation: the recorder's `ledger` (`AiActRecorder._ledger_of`,
  a recorded corpus format and the AI search's input, so unchanged) and, from the one-core door's capture only (C-10),
  `step_ledger` per unit (the Versatile pick, the reckless / retreating-strike / mind-control / regenerative-strength /
  piercing-spot round stamps) and the top-level `second_wind` (the army's grants of the round). The per-unit
  once-per-game latches ride the `ledger`: `piercing_tag_used` since #2926, `second_wind_used`, the spent
  limited / storm / precision name lists (#2915).
- **Gap** — `YES` when the table reads/uses the field, an activation can change it, and none of the
  surfaces above carries the change back. Those are the fields where a core/table split stays
  invisible locally and, for most of them, also across the MP check.

## Inventory

| Field | Table reads it | Delta carries | MP rows carry | Gap? |
|---|---|---|---|---|
| `sidestep_budget` | solo_controller.gd:6367 | no | no | no (table-owned move budget) |
| `roster` | battle_sim.gd:2053 | no | no | no (structural input) |
| `profiles` | battle_sim.gd:2386 | no | no | no (structural input) |
| `round` | core_activation.gd:57 | no | no | no (table round) |
| `rounds_total` | core_activation.gd:59 | no | no | no (scenario input) |
| `scoring` | battle_sim.gd:2183 | no | no | no (scenario input) |
| `objectives` | battle_sim.gd:2169 | no | no | no (capture input) |
| `markers_meta` | battle_sim.gd:2195 | no | no | no (round-end state) |
| `destroy_seq` | battle_sim.gd:2196 | no | no | no (round-end state) |
| `attacker` | battle_sim.gd:2198 | no | no | no (mission input) |
| `vp` | battle_sim.gd:2186 | no | no | no (mission ledger) |
| `vp_flavour` | battle_sim.gd:2187 | no | no | no (mission input) |
| `vp_memo` | battle_sim.gd:2188 | no | no | no (mission ledger) |
| `cast_events` | battle_sim.gd:2286 | no | no | no (cast log input) |
| `player` | battle_sim.gd:2108 | no | no | no (structural input) |
| `owner` | battle_sim.gd:549 (real owner seat when co-op projects `player` to a side; empty when equal) | no | no | no (structural input) |
| `alive` | battle_sim.gd:2110 | guard (`removed`/`alive`) | per model `is_alive` | no |
| `activated` | battle_sim.gd:2125 | no | yes | no (the table sets it) |
| `shaken` | battle_sim.gd:2123 | yes (`land_delta`) | yes | no |
| `fatigued` | battle_sim.gd:2124 | yes (`_land_ledger`, except that `spend_second_wind` clears Fatigue when it grants the second activation) | no | no (delta) |
| `in_cover` | battle_sim.gd:2112 | no | no | no (capture input) |
| `near_terrain` | — (measured by the core before each attack) | no | no | no (core-derived) |
| `aircraft` | battle_sim.gd:2106 | no | no | no (structural input) |
| `dormant` | battle_sim.gd:2130 | no | no | no (round-start state) |
| `dormant_models` | battle_sim.gd:2131 | no | no | no (arrival input) |
| `dormant_wounds` | battle_sim.gd:2132 | no | no | no (arrival input) |
| `casts` | battle_sim.gd:2126 | yes (`land_delta`, P4.0-4d) | no | no (delta) |
| `lends` | battle_sim.gd `capture` (`GameUnit.pool`) | yes (`_land_ledger`) | no | no (delta) |
| `morale_bonus` | battle_sim.gd:2115 | no | no | no (capture input) |
| `ambush_arrived_round` | battle_sim.gd:2107 | no | no | no (round state) |
| `earliest_arrival_round` | battle_sim.gd:2133 | no | no | no (capture input) |
| `wound_frac` | battle_sim.gd:1844 | no | no | no (playout-only accumulator) |
| `positions` | battle_sim.gd:2109 | landings; `land_delta` for a core step (HR-POS, `UnitDelta::positions`) | X/Z mm per living model | no |
| `wounds` | battle_sim.gd:2111 | landings only | per model | no |
| `radii` | battle_sim.gd:2098 | no | no | no (capture input) |
| `base_turns` | battle_sim.gd `capture` (oval bases from epoch 240) | no | no | no (capture input) |
| `kits` | battle_sim.gd:2099 | no | no | no (capture input) |
| `kit_names` | battle_sim.gd:2040 | no | no | no (capture input) |
| `command_epoch` | `AiActRecorder.rules_epoch` | no | no | no (fixed input that keeps bearer fields out of older Firefight games) |
| `cmd_bearer` | not yet (AoF: Skirmish command groups) | no | no | yes - the table must carry it each call (CMD-ROUNDTRIP, table side) |
| `cmd_musician` | not yet (AoF: Skirmish command groups, the Musician on its own model) | no | no | yes - the table must carry it each call beside `cmd_bearer` (KIT-BEARER-NAME, table side) |
| `caster_bearer` | not yet (Caster Group, table side P6/P7) | no | no | yes - the table must carry it each call (Caster Group, table side) |
| `caster_committed` | not yet (Caster Group, table side P6/P7) | no | no | yes - the table must carry it each call (Caster Group, table side) |
| `model_numbers` | battle_sim.gd:444 (1-based card numbers, slot-aligned with positions) | no | no | yes - retain through losses for Caster Group and Speed Debuff from pending epoch 247 |
| `speed_debuff` | pending table support for Speed Debuff | no | no | yes - pending [live slot, model number] pairs per member from pending epoch 247, absent when empty |
| `bearers` | battle_sim.gd `_model_kit` (`auras` and `carries` of a `kits` entry) | no | no | no (capture input) |
| `carried_rules` | battle_sim.gd `capture` (`AuraPicks.carried_entry`) | no | no | no (capture input) |
| `outfits` | — (built by the core when it reads the board, from `kits`, `bearers` and the command bearers) | no | no | no (core-derived; from pending epoch 256, empty below it; the table asks for a return as a step of its own and reads the board anew) |
| `regiment` | battle_sim.gd:407 (AoF: Regiments tray yaw, front-edge anchor, frontage, starting models) | no | no | no (capture input; no activation writer yet) |
| `walk_ranks` | not captured (set from a placed pose while the walk is judged) | no | no | no (cleared when the walk has landed) |
| `walk_start` | not captured (the rolled inches of the running activation, set while its move is judged) | no | no | no (cleared when the move has landed) |
| `mods` | battle_sim.gd:2119 | no | no | no (capture input) |
| `mods_base` | battle_sim.gd:2122 | no | no | no (capture input) |
| `attached` | battle_sim.gd:2100 | no | no | no (structural input) |
| `attached_to` | battle_sim.gd:2101 | no | no | no (structural input) |
| `los` | battle_sim.gd:2166 | no | no | no (capture input) |
| `sees_tab` | — (core-derived from `los`) | no | no | no (core-derived) |
| `los_pairs` | battle_sim.gd:2319 | no | no | no (trainer seam input) |
| `bands` | battle_sim.gd:2251 | no | no | no (capture input) |
| `shroud` | main.gd:5118 | no | no | no (capture input) |
| `charge_no_difficult` | act_recorder.gd:846 | no | no | no (capture input) |
| `charge_probe_r` | act_recorder.gd:845 | no | no | no (capture input) |
| `buffs` | main.gd:447 | spent once buffs (`land_delta`, C-15 / #2924); a buff the core ADDS is not carried. A record's `model` flag (picked for one model, `LiveMod::model`) lives in the table's `spell_records`, travels to the other table and into the save with them; no other model of the chain reads or spends it | no | no (delta) |
| `cast_buffs` | none (core bookkeeping) | names the buff / debuff effects this activation's casts landed: the ones its volley or next cast spent (`buffs_spent`, CAST-O7) and the ones still standing (`buffs_gained`, CC-8c; effect-less spells included) | no | no (report-only list, cleared at the activation start) |
| `beat_buffs` | none (core bookkeeping) | unspent pre-attack beat buff / debuff records this activation placed (`UnitDelta::beat_buffs_left`, landed by `CoreActivation._land_beat_buffs`; its `model` flag goes into the `spell_records` entry) | no | no (transient per-activation ledger, cleared at the activation start) |
| `beat_teleported` | none (core bookkeeping) | the units whose Teleport / Ethereal reposition executed in this activation: the unit itself, from 249 in a joined unit each member it placed (`UnitDelta::teleport_used`, landed by `CoreActivation._land_teleport`) | no | no (transient per-activation ledger, cleared at the activation start) |
| `step_offered` | none (core bookkeeping) | the lent rules for the move after a volley that the core leaves to the unit's player (`UnitDelta::buffs_offered`, landed by `CoreActivation._land_buffs`, which marks the table's record) | no | yes, through the record's mark `offered` (`spell_records`) |
| `lent_late` | none (core bookkeeping) | the rules for a move that a spell lent the acting unit after its move: the end of this activation does not use them up (`lent::moved`) | no | no (written by the cast, read and cleared when the activation is resolved) |
| `casualty_f32` | none (core bookkeeping) | `EPOCH_94_PARITY_BATCH`: the casualty order measures distance the table's way (f32); set from the seams at the activation's start | no | no (not serialised, false on a board that never ran an activation) |
| `vs_mark_round` | main.gd:24332 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `hit_and_run_round` | act_recorder.gd:1153 | yes (`_land_own_step`, including a step with no room to move) | no | no (delta) |
| `fired_round` | `unit_properties["fired_round"]`, landed from the core's `stamps`; written by the table itself only for a shot rolled by hand or cut off (`CoreActivation.note_hand_shot`), for every member with a ranged weapon | the round in which this member last rolled attacks for his unit, in its volley or in a strike while it moved (Crossing Strike), a miss counts; written for the members of a joined unit from `PENDING_EPOCH_JOINED_EXTRA_MOVES`; the first attack of a later activation empties it for all of them, an activation without an attack leaves it; read by the step after a volley (`sim::step_after`) | no | no (delta, `stamps`; never sent below that epoch) |
| `dash_round` | act_recorder.gd:1156 | yes (`_land_own_step`, end-of-activation Dash) | no | no (delta) |
| `moved_round` | act_recorder.gd:1279 | yes (`_land_stamps`, also `_land_own_step` for Dash and Hit & Run) | X/Z only | no (delta) |
| `act_moved_round` | act_recorder.gd:1193 | yes (`STEP_STAMPS`, core-owned since epoch 110) | no | no (delta) |
| `delayed_action_round` | solo_controller.gd:9994 | no | no | **YES** |
| `coordinate_via_round` | game_unit.gd:333 | no | no | **YES** |
| `reckless_rolled_round` | main.gd:24471 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `reckless_ap_round` | main.gd:24502 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `reckless_backfire_round` | main.gd:24507 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `versatile_pick_round` | main.gd:15462 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `versatile_pick_mode` | main.gd:15471 | yes (`land_delta`, P4.0-4g / #2927) | no | no (delta) |
| `retreating_strike_round` | main.gd:8888 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `mind_control_moved_round` | main.gd:24569 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `growth_markers` | main.gd:24962 | yes (`land_delta`, C-13 / #2921) | no | no (delta) |
| `growth_regenerative_strength` | `AiActRecorder._ledger_of` | yes (`growth_by_rule` from epoch 145) | no | no (`CoreActivation._land_growth`) |
| `growth_round` | main.gd:24968 | no | no | **YES** |
| `growth_strike_round` | main.gd:9335 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `vengeance_markers` | act_recorder.gd:1300 | yes (`_land_pools`) | no | no (delta) |
| `second_wind_used` | solo_controller.gd:13886 | no | no | **YES** |
| `surprise_attack_used` | main.gd:25248 | yes (`land_delta`, D19) | no | no (delta) |
| `reinforcement_used` | main.gd:16256 | no | no | **YES** |
| `second_wind_round` | solo_controller.gd:13833 | no | no | **YES** (sent in since #2927, no OUT surface) |
| `second_wind_uses` | solo_controller.gd:13833 | no | no | **YES** (sent in since #2927, no OUT surface) |
| `second_wind_start` | solo_controller.gd:9643, battle_sim.gd:423, act_recorder.gd:1036 | no | no | no (fixed starting carrier count per army, ledger input from epoch 147) |
| `limited_used` | solo_controller.gd:9772 | yes (`land_delta`, C-11 / #2915) | no | no (delta) |
| `piercing_tag_used` | main.gd:24614 | yes (`land_delta`, C-12 / #2926) | no | no (delta) |
| `piercing_tag_markers` | main.gd:24674 | yes (`land_delta`, P4.0-4f / #2823) | no | no (delta) |
| `piercing_tag_persistent` | main.gd:24677 | yes (`land_delta`, C-12 / #2926) | no | no (delta) |
| `piercing_spot_markers` | core_activation.gd:799 (the number of tokens to remove) | yes (`land_delta`, from `EPOCH_199_MARK_GRANTS`) | no | no (delta) |
| `piercing_spot_round` | main.gd:24612 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `storm_used` | main.gd:25124 | yes (`land_delta`, C-11 / #2915) | no | no (delta) |
| `feats_used` | solo_controller.gd:2002 | Protection, once-per-game shots, Takedown Shot and Strike, Speed Feat and Speed Feat Aura (`_land_feats`) | Protection Feat family only (door capture, P4.D-38a) | **YES** (every other feat family: reported, `land_delta` push_error) |
| `teleport_used` | act_recorder.gd:1307 | no (the delta flag of the same name reports `beat_teleported`) | no | **YES** |
| `spot_markers` | main.gd:15256 | yes (`land_delta`, P4.0-4f / #2823) | no | no (delta) |
| `tag_markers` | main.gd:15714 | yes (`land_delta`, P4.0-4f / #2823) | no | no (delta) |
| `spot_round` | main.gd:15222 | yes (`land_delta`, P4.0-4e) | no | no (delta) |
| `precision_used` | main.gd:24773 | yes (`land_delta`, C-11 / #2915) | no | no (delta) |
| `spells_tried` | none (core bookkeeping) | per-activation tried spell names per caster (`EPOCH_179_CASTER_ONCE_PER_SPELL = 179`, read via `NmlCore.tried_spells`; cleared on `finish_activation`, `spend_second_wind`, and `round_start_refresh`) | no | no (transient per-activation core memory, never stored in GDScript) |

## Summary

- 96 inventory rows with **11 gaps** (10 open, 1 partial). P4.0-4d landed `fatigued` and `casts`; P4.0-4e the twelve
  round stamps; P4.0-4f the four marker pools (#2823), later joined by `piercing_spot_markers`; P4.0-4g `versatile_pick_mode` (#2927); C-11 the three
  once-per-game name lists `limited_used`, `storm_used`, `precision_used` (#2915); C-13 `growth_markers` (#2921);
  C-15 the once-buff spend (`buffs`, #2924); C-12 the two Piercing-Tag latches `piercing_tag_used` /
  `piercing_tag_persistent` (#2926); Protection, once-per-game shots, Takedown Shot and Strike,
  Speed Feat and Speed Feat Aura in `feats_used` (#2888, #5330) and the Surprise Attack flag
  `surprise_attack_used`.

- No gap among the board facts an activation moves: model wounds, deaths and positions ride the
  per-step landings, `shaken` rides `delta_of`, `activated` and `shaken` ride the MP rows.
- The ten open rows cover the command group (`cmd_bearer`, `cmd_musician`), once-per-game uses
  (`second_wind_used`, `reinforcement_used`, `teleport_used`), `second_wind_round`, `second_wind_uses`,
  `delayed_action_round`, `coordinate_via_round` and `growth_round`. The table supplies the regiment
  pose as input. The partial row is `feats_used`. When a spent feat has no matching table flag,
  `_land_feats` reports an error.

## Measured ledger round trip (17.11.2026, tree of #2953)

`test/one_core/ledger_probe_test.gd` (24 cases, 0 errors, 0 failures) reads the ledger's IN and OUT for the 22
fields the ledger round trip names and prints one `LEDGER_PROBE` line per reading. Measured: **12 clean, 1
partial, 9 open**. This measurement covers the 22 fields in the probe at that date.
The inventory above includes later changes.

- **clean (12)** — `buffs` (#2924); `versatile_pick_mode` (#2927); `growth_markers` (#2921);
  `vengeance_markers`, `piercing_tag_markers`, `spot_markers`, `tag_markers` (#2823); `limited_used`,
  `storm_used`, `precision_used` (#2915); `piercing_tag_used`, `piercing_tag_persistent` (#2926).
- **partial (1)** — At the time, the delta carried every spent feat name and `land_delta` closed
  only the Protection Feat family (#2888).
- **open (9)** — `surprise_attack_used`, `teleport_used`, `delayed_action_round`, `coordinate_via_round`, `second_wind_used`,
  `second_wind_round`, `second_wind_uses`, `reinforcement_used`, `growth_round`.

After the probe, Surprise Attack gained a return path for `surprise_attack_used`.
That leaves 13 clean, 1 partial and 8 open in the original set of 22. The table still writes those
eight fields on the plain path. The core receives the two Second Wind round fields but does not
send them back. Its only writer for `teleport_used` runs in a Reposition activation, which the
step path refuses.

## Historical classification (One core P4.0-4a)

The table below records the original investigation. See the inventory above for current coverage.
For example, the core now assigns Vengeance markers and `_land_pools` applies them (#5483).

Every gap row above is assigned one class by following the core's write and the table's own writer.
A live activation on the core path is *plain*: `is_plain` (`scripts/solo/core_activation.gd`) demands
no `special_rules`, no weapon `special_rules` and no attached hero, so the rule/feat/marker branches
below are unreachable — the core only *reads* those fields. The core's own plain writes are
`moved_round` (`sim.rs:9770`, the P3 supplied-placement move), `activated`, model `wounds`/`positions`
and the `buffs` spend (`sim.rs:10594`).

- **(a) Table-owned on the core path.** The core's plain activation does not write the field and the
  table's own writer still runs, so the value cannot go stale. The cited core writer sits in a
  rule/feat/marker branch a plain unit never enters.
- **(b) Lost on the core path.** The plain activation changes the field (or the table's spend for it
  never runs) and neither the delta, the landings nor the MP rows carry it back, so the value goes
  stale until the table resets it. The cases for the (b) fields live in
  `test/one_core/state_delta_lost_test.gd`; they were red on purpose until the fixes below.
- **(c) Core-internal only.** The only core writer is the AI rollout/search (`rollout.rs`), not the
  live `sim::resolve`; the table's own value is never touched by a core activation.

| Class | Field | Evidence (core writer; table reader) |
|---|---|---|
| (a) | `fatigued` | `sim.rs:2108,3292` (Second Wind branch); `battle_sim.gd:2124`; the table's own fatigue toggle is the writer |
| (a) | `casts` | `sim.rs:1925-1928` (Vengeance branch); `battle_sim.gd:2126`; table cast path writes it |
| (b), fixed (#2803/#2804, then C-15 / #2924) | `buffs` | core spends at `sim.rs:10594` (`spend_exchange_wounded`) in its own copy of the ledger (the capture DOES send it: `_stamp_gate_reads` writes `ledger`, `fold_ledger` reads it), no delta key carries the spend back, and the table's `_solo_spend_once_mods` (`main.gd:6161`) never ran on the core path; read `main.gd:447`. Fixed by #2803 (the volley's once buffs; the table's own spend after a `done` activation); the once morale buff fixed by #2804 (spent right after the morale die) |
| (a) | `vs_mark_round` | `sim.rs:1911,1964` (Vengeance branch); `main.gd:24332`; table writer runs |
| (a) | `hit_and_run_round` | `sim.rs:3171,3197` (Hit-and-Run branch); `solo_controller.gd:12793`; table writer runs |
| (a) | `moved_round` | `sim.rs:9770` writes it on the P3 placed move, but `_on_units_dropped` (`main.gd:22883`) and `_solo_animate_move` (`main.gd:12255`) set the table's copy on the same move; the delta's `moved` is a guard, P4.0-4e lands the round stamp; read `main.gd:1761` |
| (c) | `delayed_action_round` | only `rollout.rs:404` (AI search); table reads `solo_controller.gd:9994` and writes it itself |
| (c) | `coordinate_via_round` | only `rollout.rs:319` (AI search); table reads `game_unit.gd:333` and writes it at `:351` |
| (a) | `reckless_rolled_round` | `sim.rs:2341` (Reckless branch); `main.gd:24471`; table writer runs |
| (a) | `reckless_ap_round` | `sim.rs:2353` (Reckless branch); `main.gd:24502`; table writer runs |
| (a) | `reckless_backfire_round` | `sim.rs:2354` (Reckless branch); `main.gd:24507`; table writer runs |
| (a) | `versatile_pick_round` | `sim.rs:8220` (Versatile branch); `main.gd:15462`; table writer runs |
| (a) | `versatile_pick_mode` | `sim.rs:8221` (Versatile branch); `main.gd:15471`; table writer runs; P4.0-4g / #2927 lands the int mode onto the table's `versatile_pick` Dictionary |
| (a) | `retreating_strike_round` | `sim.rs:3081` (Retreating Strike branch); `main.gd:8888`; table writer runs |
| (a) | `mind_control_moved_round` | `sim.rs:2175` (Mind Control branch, `EPOCH_73_V36`); `main.gd:24569`; table writer runs |
| (a) | `growth_markers` | `sim.rs:4253,4268` (Growth branch); `main.gd:24962`; table writer runs; C-13 / #2921 lands the marker |
| (a) | `growth_round` | `sim.rs:4251` (Growth branch), plus the fold at `io.rs:1308` (no ledger key on the wire); `main.gd:24968`; table writer runs |
| (a) | `growth_strike_round` | `sim.rs:5901` (Growth strike); `main.gd:9335`; table writer runs |
| (a) | `vengeance_markers` | `io.rs:1278` folds the ledger, read at `sim.rs:3822`; `main.gd:8827`; table writer runs |
| (a) | `second_wind_used` | `sim.rs:3290` (Second Wind branch); `solo_controller.gd:13886`; table writer runs |
| (a) | `surprise_attack_used` | `sim.rs:1121` (Surprise Attack branch); `main.gd:25248`; table writer runs; D19 lands the core's burned latch (the capture sends it too) |
| (a) | `reinforcement_used` | `deployment.rs:3631` (reinforcement step), fold `io.rs:1264`; `main.gd:16256`; never an activation |
| (a) | `second_wind_round` | `sim.rs:3286` (Second Wind branch); `solo_controller.gd:13833`; table writer runs; #2927 sends it in (no OUT surface) |
| (a) | `second_wind_uses` | `sim.rs:3289` (Second Wind branch); `solo_controller.gd:13833`; table writer runs; #2927 sends it in (no OUT surface) |
| (a) | `limited_used` | `sim.rs:1405,6060` (`mark_spent_limited`, limited-weapon branch); `solo_controller.gd:9772`; table writer runs; C-11 / #2915 lands the latch |
| (a) | `piercing_tag_used` | `sim.rs:2449` (Piercing tag branch); `main.gd:24614`; table writer runs; C-12 / #2926 lands the core's latch (the capture sends it too) |
| (a) | `piercing_tag_markers` | `sim.rs:2455,2464,2514` (Piercing tag branch); `main.gd:24674`; table writer runs |
| (a) | `piercing_tag_persistent` | `sim.rs:2456,2475`, fold `io.rs:1288`; `main.gd:24677`; table writer runs; C-12 / #2926 lands the core's standing flag onto `piercing_tag_source` |
| (a) | `piercing_spot_round` | `sim.rs:2436` (Piercing Spot branch); `main.gd:24612`; table writer runs |
| (a) | `storm_used` | `sim.rs:1449` (Storm branch); `main.gd:25124`; table writer runs; C-11 / #2915 lands the latch |
| (a) | `feats_used` | `sim.rs:1840,5852,5936,9468` (feat branches); `solo_controller.gd:2002`; `_land_feats` in `core_activation.gd` records Protection and once-per-game shots, uses a flag per rule name for Takedown Shot and Strike, and uses separate flags for Speed Feat and Speed Feat Aura |
| (a) | `teleport_used` | `sim.rs:2221` (Teleport branch); `main.gd:25312`; table writer runs; only a Reposition activation spends it, and the step path refuses that kind (`activation.rs:80`) |
| (a) | `spot_markers` | `sim.rs:2638,2742` (Spotter branch); `main.gd:15256`; table writer runs |
| (a) | `tag_markers` | `sim.rs:2675,2753` (Tagger branch); `main.gd:15714`; table writer runs |
| (a) | `spot_round` | `sim.rs:2619` (Spotter branch); `main.gd:15222`; table writer runs |
| (a) | `precision_used` | `sim.rs:2653` (Precision branch); `main.gd:24773`; table writer runs; C-11 / #2915 lands the latch |

Counts: **33 (a), 1 (b), 2 (c)**; the (b) is fixed by #2803 (volley) and #2804 (morale). The single (b) was the live buff ledger: the core's `spend_once`
was the one plain-path write whose result no surface carried (the capture sends the ledger, the core
spends in its copy) and the table's own spend is skipped on the core path. C-15 / #2924 closed it: the
delta's `buffs_spent` (per record its name and scope) lands in `_land_buffs`. CAST-O7: a once record the activation's own cast placed before its attack and the
volley spent is named there too (`State::cast_buffs`; it was never in the capture, so the before/after diff missed it). CC-8c: the same ledger names the effects left standing (`buffs_gained`, spell names, placement order); the door lands each from its own spell entry (`CoreActivation._land_spell_buffs`). Landing lane: the melee-scoped Marks (Rapid Charge, Piercing Fighting) a volley left standing on the MARKED unit (a record the core ADDED, which the table keeps for a later charger) are named in the delta's `marks_left` (name, scope, grant) and `CoreActivation._land_marks_left` records them.
