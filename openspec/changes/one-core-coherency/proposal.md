# Proposal

## Why

Unit coherency (GF/AoF v3.6.0 p.11 UNIT COHERENCY, p.12 CLIMBABLE TERRAIN) was judged twice: by the table's
`CoherencyChecker` (the end-of-activation warning, the unit dock badge, the coherency visualiser and the casualty
order's `LinkTable`) and by the rules core (`nml_core::coherency`, the move and deployment gates). One rules core
must be the only authority, so the table's checker asks the core and its own chain code goes.

## What Changes

- `NmlCore.unit_coherency` (the report: isolated models outside the largest link group, the spread, and every linked
  pair) answers `CoherencyChecker.check_unit_coherency`; the warning, the dock badge and the visualiser read it. The
  messages stay word for word.
- A base is measured as it stands: an oval base turned on the table is measured along its turned axes, as the
  measuring tool (`SeparationChecker`) and the core's gates measure it. The table's own checker ignored the turn.
- The table's chain code (`_are_linked`, `_connected_components`, `_largest_component`, `_get_max_spread_pair`,
  `_nearest_in_set`, `_models_for_indices`) is deleted.
- Later: the casualty removal order (`SoloController.chain_casualty_order`, `LinkTable`) asks the core, after a corpus
  comparison against `casualty::chain_casualty_order`; then `scripts/coherency_checker.gd` is deleted.

Out of scope: the AI's own regroup and straggler pull (`_act_regroup`, `_pull_stragglers_coherent_world`) choose
where models go; they are AI layer and move with the AI.
