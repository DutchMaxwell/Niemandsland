# Tasks

Each task is one pull request to `main`. Proof per task: a test red on `main` first, and the parity classes of
`docs/one_core/PARITY_RULING.md` (D-PAR1) stay green. Rust tasks build and test all three crates (`nml-core`,
`nml-core-godot`, `nml-core-py`) with clippy. Each section is named after the census owner whose rows it retires
(`tools/table_census.json`, `test/one_core/deletion_blockers_test.gd`).

## 1. census

- [x] 1.1 tools(census): the census group `beats` with an owner per call site, and three behaviour rows (#4271).

## 2. human-door

- [x] 2.1 fix(solo) (#4277): a human activation the core resolved does not run Mend, Breath Attack, Storm Attack, Surprise
  Attack or Reckless Piercing again at the table (`_on_solo_human_activated`, both branches). The mark is set when
  `human_shoot` / `human_shoot_split` / `end` answer `done`, keyed by the combat unit and the round, cleared by Cancel,
  the round advance and a load. Depends on 1.1. Proof: `test/one_core/core_human_beats_door_test.gd`, red on `main`
  (the Mend die and line twice in the solo, hotseat and online-owner seats).
- [ ] 2.2 fix(solo): Utility Buff and the Precision Tag at the human activation door, once the core's records land (3.1)
  and the owner picks the tag (6.1). Depends on 3.1, 6.1. Proof: the buff record and the tag markers once, red on `main`.

## 3. ai-body

- [ ] 3.1 feat(core): the activation result carries the records the pre-attack beats placed; the door lands them.
  Door-only output, no epoch. Proof: a Rust test and a door test (the landed record equals the table beat's).
- [ ] 3.2 feat(core): the AI intent carries the Teleport / Ethereal destination. Door-only input, no epoch.
- [ ] 3.3 feat(solo): the beats guard covers every pre-attack beat of an activation the core takes. Depends on 3.1, 3.2.
- [ ] 3.4 feat(core): Surprise Attack fires in the core's call (its own `paid` flag).
- [ ] 3.5 feat(solo): the AI door takes every Rush; a charge the charge door takes leaves its beats to the core; a casting
  activation with a beat bearer is taken. One pull request each.

## 4. ai-refusal

- [ ] 4.1 feat(solo): a beat the core does not resolve is held (AI, one battle-log line) or named for the players to
  resolve by hand (human); `_solo_pay_dangerous` stops paying table beats. Depends on 3.3 and the open decisions of the
  plan (held line, human Re-Position Artillery and Teleport, Manual rooms).

## 5. attack-doors

- [ ] 5.1 fix(solo): `solo_begin_targeting` / `solo_begin_auto` leave Utility Buff and the Precision Tag to the core.
  Depends on 3.1, 6.1.

## 6. spot-choice

- [ ] 6.1 feat(core): the Precision Tag target as the owner's choice. Door-only input, no epoch.
- [ ] 6.2 feat(core): the Precision Spotter target as the owner's choice; the radial Spot entry answers it.

## 7. strafing

- [ ] 7.1 refactor(solo): a human Strafing bearer's strike resolves in the core only; the table arm of
  `_solo_human_strafing` is deleted.

## 8. deny-lift

- [ ] 8.1 fix(slice): the deny group `pre_attack_beat_twice` and the beat-only lifted names leave
  `assets/solo/core_slice_deny.json`. Depends on 2.2, 3.3, 6.1, 6.2.

## 9. Deletions

- [ ] 9.1 refactor(solo): delete the table beat functions family by family (Mend and Breath; Storm and Mind Control;
  Surprise and Teleport; Strafing and Crossing; Precision; Piercing Tag, Reckless and the Utility family), the
  scaffolding last; census group `beats` TOTAL 0, the blocker rows flipped, this change archived.
