# Proposal

## Why

Hand-placed unit deployment legality (`main.table_deploy_break`, which feeds `_table_warn_deployment` and the guided
solo hand-over) was previously checked in GDScript against each model's centre in catalogue style zones and using the
table's 4" height filter for the Scout gap. One rules core means the Rust rules core judges deployment legality for
every seat type (solo, hotseat, online), while the table passes the placed bases and words the warning.

## What Changes

- The rules core (`deployment::deploy_break`, exposed via `NmlCore.deploy_break`) judges whether a hand-placed unit
  breaks deployment (warn and allow, never refusing):
  - Within 12" of the own table edge (or within a catalogue style's polygon or disc zones, including runtime discs with
    fractional centres such as the VIP mission's `marker_disc_12`). Player-drawn zones remain unchecked.
  - A Scout gets the band past the 12" line (`scout_band_in`) and, from `EPOCH_73_V36`, must stand over 9" from placed
    enemy units that are not Scouts, measured base edge to base edge on round and oval shapes.
  - The whole unit is measured, including any attached hero bases (`get_alive_models_with_attached`).
- **Two live behaviour changes, in the warning only:**
  - In a catalogue style zone the table previously read each model's centre; from `EPOCH_105_ZONE_BASE_EDGE` the core
    checks the whole base ("fully within"), so a base whose centre is inside and whose rim pokes out now triggers the
    warning.
  - The Scout gap no longer applies the table's 4" height filter; the core measures on the table plane.
- Because the check only warns and never refuses an action, no recorded game outcome changes and no rules epoch bump is
  needed.

Out of scope: changing deployment turn-order warnings, changing mission distance gates (handled separately by
`deployment::gate_break`), or making deployment warnings hard refusals.

## Capabilities

### New Capabilities
- `rules/deploy-legality`: how hand-placed unit deployment legality warnings are judged by the rules core on every seat.

### Modified Capabilities

## Impact

`core/nml-core/src/deployment.rs` (`deploy_break`, `JudgedBase`, `DeployArea`, `DeployBreak`),
`core/nml-core/src/objectives.rs` (float disc centres and radii in `Zone::Disc`),
`core/nml-core-godot/src/lib.rs` (`NmlCore.deploy_break`), `scripts/main.gd` (`table_deploy_break`, `_judged_base`),
and the deployment judge tests (`core/nml-core/src/tests/deployment/deploy_judge.rs`, `test/deploy_judge_door_test.gd`).
