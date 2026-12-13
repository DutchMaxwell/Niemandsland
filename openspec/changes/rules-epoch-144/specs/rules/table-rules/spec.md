## ADDED Requirements

### Requirement: Live AI deployment enemy-base filter matches v3.6 Scout, Vanguard, and mission-gate rules

From rules epoch 144, `NmlCore.deploy_place` (`deployment::deploy_turn_for_enemies`) SHALL select the applicable
placed enemy bases using the same v3.6 rule filter as whole-side deployment (`deployment::place_turn`): all enemy
bases when mission distance gates are active, non-Scout enemy bases for a Scout without mission gates, and
non-Vanguard enemy bases for a non-Scout Vanguard unit without mission gates.

#### Scenario: Vanguard unit pushes past an enemy Vanguard unit under v3.6
- **WHEN** a non-Scout Vanguard unit deploys via `NmlCore.deploy_place` at rules epoch 144 without mission gates and
  the only nearby enemy unit also has Vanguard
- **THEN** the enemy Vanguard base does not block the 9" Vanguard repositioning and the unit may reposition closer
  than 9" to that enemy Vanguard base while remaining over 9" from any non-Vanguard enemy base

#### Scenario: Vanguard unit still respects non-Vanguard enemy units
- **WHEN** a non-Scout Vanguard unit deploys via `NmlCore.deploy_place` at rules epoch 144 without mission gates and
  a non-Vanguard enemy unit stands ahead of its zone
- **THEN** the Vanguard repositioning stays over 9" away from the non-Vanguard enemy base

#### Scenario: Scout unit under mission distance gates respects all enemy units
- **WHEN** a Scout unit deploys via `NmlCore.deploy_place` at rules epoch 144 while mission distance gates
  (`min_from_enemy_in`) are active and an enemy Scout stands on the table
- **THEN** the enemy Scout base is retained in the distance-gate check and is not stripped by the Scout exemption

#### Scenario: Scout unit without mission gates ignores enemy Scouts
- **WHEN** a Scout unit deploys via `NmlCore.deploy_place` at rules epoch 144 without mission gates and enemy units
  include both Scout and non-Scout units
- **THEN** the Scout ignores enemy Scout bases and stays over 9" away from non-Scout enemy bases

#### Scenario: Earlier recordings replay byte-identically
- **WHEN** `NmlCore.deploy_place` or `deployment::deploy_turn_for_enemies` runs at rules epoch 143 or earlier
- **THEN** it applies the pre-144 Scout-only filter (`!(spec.scout && e.scout)`) and reproduces earlier placements
  byte-identically
