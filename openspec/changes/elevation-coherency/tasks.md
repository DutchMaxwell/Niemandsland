# Tasks

## 1. gate-and-regroup

- [ ] 1.1 fix(core): add `PENDING_EPOCH_ELEVATION_COHERENCY` (162). The move gate's coherency check and the Regroup
  check read the coherency report's link (`coherency::link_limit_at`) at the models' standing heights from 162; below it
  both keep the flat 1" link. Depends on: this proposal (merged in the same pull request). Proof, red on main first:
  `core/nml-core/src/tests/sim/legal_rest.rs` (two floors 2" apart rest coherent from 162, refused below; one floor, a
  1" step and a 3.5" gap stay refused), `core/nml-core/src/tests/coherency_report.rs` and
  `test/one_core/core_unit_coherency_door_test.gd` (the Regroup door on the table's base rows); seed 7 Grimdark Future
  and Age of Fantasy games unchanged at the shipped epoch.

## 2. release

- [ ] 2.1 After 1.1 and the release of the epochs before it, freeze `EPOCH_162_ELEVATION_COHERENCY` and advance
  `CURRENT_RULES_EPOCH` and `AiActRecorder.rules_epoch` together. Run `tools/epoch_gate_check.py`, repeat the replay
  checks, trace any seed 7 difference in both systems to the first changed decision, tick all tasks and archive this
  change. Depends on: 1.1. Not parallel with another epoch release.
