# rules/deploy-legality Specification

## Purpose

How the rules core judges hand-placed unit deployment legality across catalogue zones, runtime fractional disc zones,
Attack & Defend phase bands and Scout 9" gaps (measuring joined heroes and oriented oval bases), while keeping manual
placement warn-and-allow.

## Requirements

### Requirement: A hand-placed unit must stand fully within its catalogue style zone
At `EPOCH_105_ZONE_BASE_EDGE` and above, when a table uses a catalogue or runtime style zone (polygons or discs), the
deployment warning SHALL judge each model's whole base (including joined heroes), not only its centre; below that
epoch, the centre SHALL decide. Scouts and player-drawn custom zones SHALL NOT be checked against a style zone.

#### Scenario: A base rim pokes outside a catalogue style zone
- **WHEN** a non-Scout unit is placed at `EPOCH_105_ZONE_BASE_EDGE` or later with a model centre 0.3" inside its style polygon and its 32 mm base rim extending outside
- **THEN** `table_deploy_break` warns that the unit stands outside its deployment zone

### Requirement: Runtime disc zones keep exact float centres and radii
When a deployment style contains a disc zone, the rules core SHALL evaluate the disc using its exact floating-point
centre and radius in inches rather than truncating them to whole inches.

#### Scenario: A fractional disc zone keeps its exact float centre
- **WHEN** a runtime disc zone is centred at `(2.7, -5.4)` with radius 12" and a non-Scout 32 mm base stands with its far rim 11.7" from `(2.7, -5.4)`
- **THEN** `table_deploy_break` returns no warning

#### Scenario: A base rim pokes outside a fractional disc zone
- **WHEN** a runtime disc zone is centred at `(2.7, -5.4)` with radius 12" and a non-Scout 32 mm base stands with its centre 11.6" from `(2.7, -5.4)` so its far rim reaches 12.2"
- **THEN** `table_deploy_break` warns that the unit stands outside its deployment zone

### Requirement: A Scout's deployment gap is measured on the table plane for the whole unit
From `EPOCH_73_V36`, the Scout deployment warning SHALL measure the planar base-edge-to-base-edge distance on round
and oval shapes from every living model of the unit (including attached heroes) to every placed non-Scout enemy unit,
without a 4" vertical height filter, naming the nearest enemy inside 9".

#### Scenario: A Scout's joined hero stands inside the 9" gap
- **WHEN** a Scout host stands far from enemies while its attached hero stands 6.7" base edge to base edge from an enemy unit that is not a Scout
- **THEN** `table_deploy_break` warns naming that enemy unit and the 6.7" gap

#### Scenario: An oval enemy base is measured by its oriented shape
- **WHEN** a Scout stands 8.8" from the long axis edge of a 70 x 105 mm oval enemy base, and that enemy base is then rotated 90 degrees so the short axis gap becomes 9.5"
- **THEN** `table_deploy_break` warns before the rotation and returns no warning after the rotation

### Requirement: Hand-placed deployment checks remain warn-and-allow
The deployment legality check SHALL only report warnings and SHALL NOT refuse a player's placement or alter recorded
game outcomes.

#### Scenario: Breaking deployment warns without refusing
- **WHEN** a hand-placed unit stands 14.6" from its own 12" table edge
- **THEN** `table_deploy_break` returns the edge warning text and the placement stands

### Requirement: An Attack & Defend phase zone admits a unit only with every base fully within it
A phased deployment (Attack & Defend `deploy_phases`) SHALL refuse a human unit at its hand-over unless every base stands
fully within the phase's catalogue zone, judged by the rules core (`NmlCore.deploy_break`, area "style") like every
other deployment zone; a centre inside the zone is not enough. The refusal SHALL be logged.

#### Scenario: A base hangs over the inner edge of the attacker's 12" band
- **WHEN** the attacker's unit stands with its centre 0.1" inside the `edge_band_12` zone and its base over the edge
- **THEN** the hand-over is refused with "must be placed fully inside the marked zone", a battle log line names the rule,
  and the phase still owes the unit; moved fully inside, the hand-over counts it
