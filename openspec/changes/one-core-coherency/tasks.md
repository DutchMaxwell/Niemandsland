# Tasks

## 1. core-report

- [x] 1.1 feat(core) (#4402): `nml_core::coherency::unit_report` and the `NmlCore.unit_coherency` door (1" chain,
  9" / book chain spread, 3" across elevation, largest-group isolation, slack). Proof: `core/nml-core/src/tests/coherency_report.rs`.
- [x] 1.2 refactor(solo) (#4405): the skirmish and book-chain lookups move to `RulesRegistry`.

## 2. table-reads-the-door

- [x] 2.1 refactor(coherency): `CoherencyChecker.check_unit_coherency` asks `NmlCore.unit_coherency`; the door also
  returns the linked pairs the visualiser draws; the table's chain code is deleted. Proof:
  `test/one_core/core_unit_coherency_door_test.gd` (parity sweep against the frozen table law, the turned oval base).

## 3. casualty-order-and-delete

- [ ] 3.1 Corpus comparison: the table's `chain_casualty_order` (`LinkTable`) against `casualty::chain_casualty_order`.
- [ ] 3.2 refactor(wounds): the casualty removal order asks the core; delete `scripts/coherency_checker.gd`.
