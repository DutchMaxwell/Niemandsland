# Tasks

Each task is one pull request to `main`. Proof per task: a test red on `main` first, and the parity classes of
`docs/one_core/PARITY_RULING.md` (D-PAR1) stay green. Rust tasks build and test all three crates (`nml-core`,
`nml-core-godot`, `nml-core-py`) with clippy. Each section is named after the census owner whose rows it retires
(`tools/table_census.json`, `test/one_core/deletion_blockers_test.gd`).

## 1. census

- [x] 1.1 tools(census): the census group `beats` with an owner per call site, and three behaviour rows (#4271).

## 2. human-door

- [x] 2.1 fix(solo) (#4277): a human activation the core resolved does not run Mend or Breath Attack again at the table
  (`_on_solo_human_activated`, both branches). Storm Attack, Surprise Attack and Reckless Piercing sit behind the same
  gate as forward guards (their latches already land first; Reckless becomes live with 8.1). The mark is set when
  `human_shoot` / `human_shoot_split` / `end` answer `done`, keyed by the combat unit and the round (and the open
  session, for a round end inside the door), cleared by Cancel, the round advance and a load. Depends on 1.1. Proof:
  `test/one_core/core_human_beats_door_test.gd`, red on `main` (the Mend die and line twice in the solo, hotseat and
  online-owner seats, also when the hotseat healer's End or shot ends the round). Any later human door through the core
  (a human charge or melee door) calls `_note_resolved` on `done`, or the table beats run twice again.
- [x] 2.2 fix(solo): Utility Buff and the Precision Tag at the human activation door, once the core's records land (3.1)
  and the owner picks the tag (6.1). Depends on 3.1, 6.1. Proof: the buff record and the tag markers once, red on `main`.
  DOOR-2b: done - no table Utility Buff / Precision Tag at the human activation door; a core-resolved activation has
  them from the core, any other names its beats for the players ("resolve ... by hand", `held_beats` `human:`).
- [ ] 2.3 fix(solo): a Cancel of a re-opened activation (un-mark, re-mark, Cancel after a core-resolved End) keeps the
  earlier activation's mark (today `cancel` erases the round mark, so a following End the core does not take runs the
  table Mend again in hotseat); an un-mark and re-mark does not let the core run the activation again.
- [x] 2.4 refactor(round): ask the core for ordered unspent human passengers and the seat total.
  Preserve the automatic pool, refused sets, reserve state and replay epochs.
- [x] 2.6 refactor(round): ask the core whether Delayed Action is available. Preserve the order of living
  carriers and the first reason for refusal.
- [x] 2.7 test(round): compare the ordered Coordinate receivers from the core with the live offer, including the
  12-inch boundary. Leave the live offer unchanged.

- [x] 2.5 refactor(round): get both hotseat counts and round exhaustion from the core (e2e_hotseat_round_end_test).

## 3. ai-body

- [x] 3.1 feat(core): the activation result carries the records the pre-attack beats placed (`State::beat_buffs`,
  `UnitDelta::beat_buffs_left`); the door lands them by count difference (`CoreActivation._land_beat_buffs`) through the
  shared `_solo_utility_record` writer. Door-only output, no epoch. Proof: `activation::beats_delta_teleport_tests` and
  `test/one_core/core_beats_delta_teleport_door_test.gd` (Courage Buff, Defense Buff, Precision Debuff, Speed Debuff;
  landed record equals the table beat's on the same seed, default path unchanged).
- [x] 3.2 feat(core): the AI intent carries the Teleport / Ethereal destination (`Input::Intent.teleport`,
  `ai_transcript` `report["teleport_to"]`, `_land_teleport` stamps `teleport_used_this_activation` /
  `teleport_activation` / `teleport_to`). Door-only input, no epoch. Proof: `activation::beats_delta_teleport_tests` and
  `test/one_core/core_beats_delta_teleport_door_test.gd` (8 seeds each for Teleport and Ethereal: positions within 0.01",
  battle-log line equal, `AiActRecorder` snapshot byte-equal, malformed intent refused).
- [x] 3.3 feat(solo): the beats guard covers every pre-attack beat of an activation the core takes
  (`CoreActivation.carries_beat` / `BEAT_PRIMITIVES`), `_solo_pay_dangerous` pays the whole block in table order only on
  refusal before any die, `CoreActivation.note_legacy(self, "table_beats", ...)` counts every table beat run, and the
  temporary `CoreActivation.beats_to_core` seam is removed. Proof: `test/one_core/core_beats_guard_test.gd` (Courage
  Buff, Furious Buff, Piercing Tag, Piercing Spotter, Teleport, Re-Position Artillery; `table_beats == 0`, single die /
  line, end-state parity) and `test/one_core/core_beats_delta_teleport_door_test.gd` on the live default-ON path.
  The core says the Utility Buff family's own lines on the step path (the record's ACTIVE line and the pick line, the 3.6 Speed
  Debuff verdict, the no-target line, the Precision Debuff line; door-only `tray.say`, no epoch), and a human defender's owner
  places the wounds of Breath Attack, Crossing Attack and Storm Attack through the core (`wound_alloc:<bearer>:<target>:breath`,
  `:crossing`, `:storm:<k>`, door-only input, no epoch). Below rules 3.6 the end-of-activation table spot runs only when the
  core's call did not spot. Proof: `activation::the_utility_buff_says_its_table_lines_on_the_step_path`,
  `activation::the_breath_attack_asks_...`, `activation::the_storm_attack_asks_..._per_success`,
  `crossing_attack::crossing_attack_lands_on_the_target_owners_picks`, `test/one_core/core_beat_alloc_door_test.gd`,
  `core_beats_guard_test.gd::test_a_pre_v36_precision_spotter_rolls_once_at_the_end`.
- [x] 3.4 feat(core) (#4283): Surprise Attack fires in the core's call (its own `paid` flag), and says the rule-named
  "Surprise Attack:" line at the human End too (the core's burst rolled and landed the latch without it, a D-PAR1 line
  gap). The burst's wounds ride a step landing (before, the table never landed them on the human End path). A charge keeps
  the table burst until 3.5 hands the charge door the same `paid`, and a casting bearer stays off the cast door until 3.5.
  A human target's owner places the burst's wounds through the core (`wound_alloc:<bearer>:<target>:surprise`, D-PAR1).
- [x] 3.5 feat(solo): the AI door takes every Rush (done: `CoreActivation.takes_action`, Rush blocker row flipped, proof
  in `core_beats_guard_test.gd` and `core_dangerous_test.gd`) and a casting activation with a beat bearer is taken (done:
  `CAST_BEAT_PRIMITIVES` / `cast_chain_clear` / `beat_primitive` deleted, proof in `cast_door_test.gd` and
  `core_surprise_door_test.gd`); the charge half (DOOR-2a): a charge the core takes (`takes_ai_charge`, `charge_door`) leaves
  its Surprise burst and beats to `run_ai_charge` (sent unpaid), proof in `core_surprise_door_test.gd`.
- [x] 3.5a refactor(round): share the live Second Wind carrier and round cap checks in the core. Keep the table ranking and first tie (e2e_unread_params_test).
- [x] 3.6 refactor(beats): prove the standing Dangerous Terrain count against the live sampler.
  Keep the existing caller in play. Cover a joined unit, remaining wounds and legacy epochs.
- [x] 3.7 refactor(beats): take the standing model and dice counts from the core on an unmoved activation.
  Preserve joined wounds, exemptions and legacy epochs. Leave the charge estimate and payment unchanged.

## 4. ai-refusal

- [x] 4.1 feat(solo): a beat the core does not resolve is held (AI, one battle-log line) or named for the players to
  resolve by hand (human); `_solo_pay_dangerous` stops paying table beats. Depends on 3.3 and the open decisions of the
  plan (held line, human Re-Position Artillery and Teleport, Manual rooms).
  AI half done (DOOR-2a): `CoreActivation.hold_beats` (one line, `held_beats` counter) in the AI body, `_solo_pay_dangerous`
  and the pre-3.6 Spotter; proof `core_beats_guard_test.gd`, `core_move_through_test.gd`, frozen door-off witnesses in
  `test/parity/golden/beats/`. The human "resolve by hand" line comes with the human doors (DOOR-2b).
  DOOR-2b: the human half - `hold_beats` says "<unit>: resolve <rules> by hand (<reason>)" for a player's unit, counted
  `human:<reason>`.
- [x] 4.2 refactor(beats): ask the core which unused Surprise Attack bearers spend their opportunity on a manual
  handoff. Apply the results in host and Hero order.

## 5. attack-doors

- [x] 5.1 fix(solo): `solo_begin_targeting` / `solo_begin_auto` leave Utility Buff and the Precision Tag to the core.
  Depends on 3.1, 6.1.
  DOOR-2b: done (`e2e_one_core_lifecycle_rules_test`, `e2e_mp_plain_room_utility_buffs_test`).

## 6. spot-choice

- [ ] 6.1 feat(core): the Precision Tag target as the owner's choice. Door-only input, no epoch.
- [x] 6.2 feat(core): the Precision Spotter target as the owner's choice; the radial Spot entry answers it.
  (done: #4431, #4435)

## 7. strafing

- [x] 7.1 refactor(solo): a human Strafing bearer's strike resolves in the core only; the table arm of
  `_solo_human_strafing` is deleted. (done: #5164)
  DOOR-2b: kept. The human arm of `_solo_apply_strafing` rolls no die: it already names the crossed
  target once per round and hands the strike to the players as a free roll
  (`aig_g2_crossing_strike_human_test`). A blanket by-hand line would lose the crossing check and the
  once-per-round stamp. The arm goes with the DROP, with the crossing detection kept.
- [x] 7.2 refactor(beats): move Strafing / Crossing Strike eligibility and nearest-crossed-target selection into the
  rules core (`sim::human_strafe_drop_open` / `sim::strafing_pick`, exposed as `NmlCore.human_strafe_drop_open` and
  `NmlCore.strafing_pick`), route `_solo_human_strafing` and `_solo_apply_strafing` through
  `CoreActivation.human_strafe_drop_open` and `CoreActivation.strafing_pick` (preserving core Fire/End single-strike
  handoff, `table_struck` free-roll fallback, once-per-round stamp, and exact log wording), and reclassify
  `_solo_human_strafing` from `groups.beats` into `sweeps.beats.adapters`.
- [x] 7.3 Return the consumed round with a successful `sim::strafing_pick`. Apply that stamp on the
  manual drop path before the free roll. Keep refusals silent and leave the manual handoff counted.

## 8. deny-lift

- [x] 8.1 fix(slice): the deny group `pre_attack_beat_twice` and the beat-only lifted names leave
  `assets/solo/core_slice_deny.json`. Depends on 2.2, 3.3, 6.1, 6.2. With it the Reckless Piercing guard of 2.1 becomes
  live: proof includes a human Reckless Piercing bearer whose activation the core resolves rolls once.
  Moved to DOOR-2b: lifting the group while the human attack doors still run the table's Utility Buff / Precision Tag would
  make a human Precision Tag shooter a core unit with the beat resolved twice (table door + core).
  DOOR-2b: done - the group and the 23 Utility Buff lifted names left the deny file (`core_slice_test`,
  `deletion_blockers_test`).

## 9. Deletions

- [ ] 9.1 refactor(solo): delete the table beat functions family by family (Mend and Breath; Storm and Mind Control;
  Surprise and Teleport; Strafing and Crossing; Precision; Piercing Tag, Reckless and the Utility family), the
  scaffolding last; census group `beats` TOTAL 0, the blocker rows flipped, this change archived.

## 10. line-of-sight seam

- [x] 10.1 fix(core): the rule gates that name line of sight (Surprise Attack, the Utility Buff picks, Spell Drain, the
  vs-target Marks, the Precision Spotter pick, Re-Position Artillery's shoot-target check) ask the core's per-model sight
  on the live board (`sim::rule_sight` -> `sight::unit_sees`), the door's `los` rows without a board. Rules epoch 119
  (`EPOCH_119_RULE_SIGHT`; 118 is reserved). Before, they read only the `los_pairs` matrix, which no door capture sends,
  so they were open in the game. The 3.5.x Breath Attack (AoF Regiments) is gated the same way: its book text names line
  of sight.
- [x] 10.2 chore(census): route `SoloController.unit_sight_height_m` through the core door `NmlSight.unit_shape`
  (so the core computes both the living-model maximum across host plus joined heroes and the 32 mm floor at the live
  rules epoch) and reclassify `main.gd:_solo_unit_los_height_m` (6 lines) and `SoloController._has_los` (12 lines;
  pure callable dispatch between `unit_los_checker`, `los_checker`, and unwired default `true`) into
  `sweeps.sight.adapters` (`-18` counted lines, `+18` adapters), pinned by living-max, lone-hero, oval-base epoch,
  missing-checker, and contradictory-callback tests (`test/v36/g4r3_t_sight_lone_test.gd`). `_solo_has_los` (19 lines)
  remains counted in `groups.sight`.

## 11. round-start

- [x] 11.1 feat(core): the order of the round-start beats (growth markers, the mobile marker, Battleborn recovery, Ambush
  arrivals, Reinforcement) is a core answer (`round::round_start_beats`, door `round_start_beats`, today's order: the book
  fixes only Reinforcement after Ambush); `main.gd:_solo_round_start` only applies it and leaves the census group `beats`.
  The both-AI round start runs `_solo_round_start` too (its own copy is gone); it still skips the mobile-marker beat
  as it always did, until 11.2.
- [x] 11.2 fix(solo): the both-AI round start walks the mobile marker (drop the skip in `SoloController.round_start_beats`);
  changes recorded arena outcomes on VIP Escort games: rules-epoch question first.
- [x] 11.3 fix(core): the round-start order is the owner's dominant pick (GF / AoF Advanced Rulebook v3.6.0 p.13: the
  player the rules affect decides the order): Shaken recovery, Ambush arrivals and Reinforcement before the growth
  markers, so a recovered or just-arrived grower gets its marker; the round-1 opening sweeps growth after the Rapid
  Ambush arrivals; rules epoch 136 (`EPOCH_136_ROUND_START_ORDER`, `io.rs` derives a same-round arrival as swept).
- [x] 11.4 fix(solo): the hot-seat Automatic round start ticks the growth markers (no growth beat ran on that path): it runs
  the core's beat order with the two-human arm of each beat (rounds after the first; the round-1 sweep stays AI-seat only).
- [x] 11.5 refactor(round): get the round-start Shaken recovery rule and target together from the core.
  Preserve joined majorities, the live book's alias order and the owner's tray.
- [x] 11.6 refactor(round): report ordered Fatigue resets from the core at round begin and on live table flags.
  The table applies the returned marker changes and broadcasts them in order (GF 3.6.1 p.1).
- [x] 11.7 refactor(round): use the same core verdict for round-start Shaken recovery in every owner’s tray.
  Keep the existing die order and thresholds.

## 12. Census bookings, 13.12.

- [x] 12.1 refactor(beats): the once-per-round spot gate (`spotted_round == current_round`) asks the rules core
  (`NmlCore.spot_round_open`); `main.gd:solo_begin_spot` relabels to `sweeps.beats.adapters` (a table adapter that rings
  the core's spot answers and writes the log texts, decides nothing). No rules-epoch change.
- [x] 12.2 refactor(round): use one ordered activation set with per-unit reasons for a matching side.
  `SoloController.is_eligible` asks the live scalar core query for individual checks and refused sets
  (cargo, reserves and legacy lone heroes). No change to captured transport state or replay epochs.
- [x] 12.3 refactor(round): check the human activation reply mark in the core (GF 3.6.1 p.1).
  Preserve old boolean saves and numeric round stamps. A repeat signal still drains pending answers.

## 13. Idle recovery

- [x] 13.1 refactor(beats): ask the core's idle Hold predicate before clearing Shaken on clear ground.
  Preserve the existing Dangerous test and mandatory Aircraft flight. No extra activation or die.
- [x] 13.2 refactor(morale): ask the core which joined heroes change their Shaken marker and
  drop a carried objective. Keep the table's member order, marker broadcast and replay epochs.
