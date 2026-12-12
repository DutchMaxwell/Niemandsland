# Tasks

## 1. core-doors

- [x] 1.1 refactor(solo) (#4266): route both-AI/arena, hotseat Automatic, and online Automatic round end and round
  begin through `NmlCore.round_end` / `round_begin`. Proof: `test/e2e/e2e_one_core_round_seats_test.gd` and 50-seed
  `test/e2e/e2e_one_core_round_test.gd`.
- [x] 1.2 feat(core) (#4274): extend `NmlCore.round_end` for secret reveals, relic carry pickup, destructible markers,
  and demolition VP; expose `NmlCore.mission_winner`; carry `"attacker"` through plain state. Proof:
  `core/nml-core/src/tests/round_markers.rs` and `test/one_core/round_markers_binding_test.gd`.
- [x] 1.3 feat(core) (#4273): expose `NmlCore.step_morale` for standalone morale tests while leaving activation morale
  paths unchanged by construction. Proof: `core/nml-core/src/tests/step_morale.rs` and
  `test/one_core/morale_binding_test.gd`.

## 2. wire-and-delete

- [x] 2.1 refactor(solo): route mission-marker round end (with unmasked `viewer = 0` capture), `end_verdict` /
  `winner_side`, empty-table round ends (`set_game_header` accepting empty `"profiles": {}`), and `_solo_morale_test`
  exclusively through `NmlCore` with no GDScript fallbacks; delete the table seize, secret-reveal, carry, mission-VP,
  mission-winner, and morale resolvers; update `tools/table_census.json`, `test/one_core/table_census.txt` (-110
  census lines), and `test/one_core/deletion_blockers_test.gd`. Proof: `test/e2e/e2e_one_core_round_markers_test.gd`,
  `test/e2e/e2e_one_core_morale_test.gd`, `test/one_core/golden_witness_test.gd`,
  `test/one_core/deletion_blockers_test.gd`, and full morale/mission/seize regression suites.
