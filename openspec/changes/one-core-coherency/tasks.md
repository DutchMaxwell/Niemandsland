# Tasks

## 1. core-report

- [x] 1.1 feat(core) (#4402): `nml_core::coherency::unit_report` and the `NmlCore.unit_coherency` door (1" chain,
  9" / book chain spread, 3" across elevation, largest-group isolation, slack). Proof: `core/nml-core/src/tests/coherency_report.rs`.
- [x] 1.2 refactor(solo) (#4405): the skirmish and book-chain lookups move to `RulesRegistry`.

## 2. table-reads-the-door

- [x] 2.1 refactor(coherency): `CoherencyChecker.check_unit_coherency` asks `NmlCore.unit_coherency`; the door also
  returns the linked pairs the visualiser draws; the table's chain code is deleted. Proof:
  `test/one_core/core_unit_coherency_door_test.gd` (parity sweep against the frozen table law, the turned oval base).
- [x] 2.2 refactor(coherency): the chain is the unit's rules book (`RulesRegistry.book_chain_in`, the core) for every
  caller; the checker's own 9" and the callers' skirmish flag are gone. `check_unit_coherency`, `_base_row` and the
  visualiser's `_get_edge_distance_in_direction` are census adapters (sweep `coherency_checker`). Proof:
  `test/coherency_checker_test.gd::test_the_chain_is_the_units_book_for_every_caller`.

## 3. casualty-order-and-delete

- [x] 3.1 Corpus comparison: the table's `chain_casualty_order` (`LinkTable`) against `casualty::chain_casualty_order`:
  2211 orders from four arena games (gf/aof, seeds 7 and 23), 0 differences; the chain moved the value order in 844.
- [x] 3.2 refactor(wounds): the casualty removal order asks the core (`NmlCore.casualty_chain_order`,
  `casualty::chain_order_over`); `LinkTable` and its measuring helpers are deleted. Proof:
  `test/one_core/core_chain_casualty_door_test.gd` (parity sweep against the frozen table pick).
- [ ] 3.3 refactor(coherency): the adapter and the visualiser's edge helper move out; delete `scripts/coherency_checker.gd`.

## 4. regroup

- [x] 4.1 fix(core): the Regroup gather is a legal action of ONE given band (rules epoch 133,
  `EPOCH_133_REGROUP_BEST_EFFORT`): the straggler pull stays capped by the action band and the Difficult 6", stops short
  of an enemy's 1", and keeps its best effort ("or as close as possible", GF / AoF 3.6 p.7) instead of the whole-unit
  shorten back to the torn start; a model the pull leaves overlapping a base backs off along its own pull. Proof:
  `mv::step` tests (an Advance pulls the 8" straggler 6"; a Rush closes the gap; a pull stops short of an enemy's inch;
  two capped stragglers settle without overlap), each red with its leg off.
- [x] 4.1a refactor(coherency): ask for activation bands and both Regroup gathers on one move board. Capture the
  gathering unit's terrain and placement verdict once. Use the pre-activation bands with Musician already included.
- [x] 4.2 refactor(coherency): `_act_regroup` asks the core for the gather (Advance, then Rush when the Advance gather stays
  torn: the AI's pick, `ai_layer`); the table gather (`_finalize_placement`, `_pull_stragglers_coherent_world` and the gate
  chain only it calls) is deleted. Proof: `test/one_core/core_regroup_door_test.gd` (a 3.9" gap regroups
  with an Advance inside its 6"; a 9.5" straggler regroups with a Rush the core lands), red on the table gather.
- [x] 4.3 refactor(coherency): share the activation's Rush shooting refusal with the Regroup report through
  `NmlCore.rush_blocks_shooting`. Keep the gather choice counted. Exercise an Advance, a Rush and a Rush
  that still leaves a gap with the same reachable target in `test/one_core/core_regroup_door_test.gd`.
- [x] 4.4 refactor(coherency): separate the AI's Regroup preference from the query adapter.
  Keep both gather answers on one board. See `test/one_core/core_activation_bands_door_test.gd`.
