## MODIFIED Requirements

### Requirement: Hand-placed deployment checks remain warn-and-allow
A rule break in hand-placed deployment (a base outside the deployment zone, a unit out of coherency, a model within
1" of an enemy, a model overlapping a model on the tray) SHALL only be reported as a warning; the placement SHALL
stand and no recorded game outcome SHALL change. Physically impossible drops are covered by "A physically impossible
drop is refused".

#### Scenario: Breaking deployment warns without refusing
- **WHEN** a hand-placed unit stands 14.6" from its own 12" table edge
- **THEN** `table_deploy_break` returns the edge warning text and the placement stands

#### Scenario: Out of coherency still stands
- **WHEN** during the deployment phase a player drops a unit whose models stand out of coherency, inside the zone
- **THEN** the drop stands and the coherency warning is shown

## ADDED Requirements

### Requirement: A physically impossible drop is refused
During the deployment phase, on solo, hot-seat and online tables, a drop that leaves a base off the table, on
impassable ground, or overlapping another base on the table by more than 0.5 mm SHALL go back to the pose it had
when the drag started, and one battle-log line SHALL name the reason.

#### Scenario: A drop onto another unit's bases goes back
- **WHEN** during the deployment phase a player drops a unit so one of its bases overlaps a base of another placed unit by 5 mm
- **THEN** the unit goes back to its pose before the drag and the battle log names the overlap

#### Scenario: A drop half off the table goes back
- **WHEN** during the deployment phase a player drops a unit with one base partly beyond the table edge
- **THEN** the unit goes back to its pose before the drag and the battle log names the table edge

#### Scenario: A hot-seat drop onto bases goes back
- **WHEN** during a hot-seat deployment a player drops a unit onto another unit's bases
- **THEN** the unit goes back to its pose before the drag and the battle log names the overlap

### Requirement: The Start gate refuses a physically impossible placement
The Start gate SHALL refuse while a placed base stands off the table, on impassable ground, or overlapping another
base on the table by more than 0.5 mm, and SHALL name the reason.

#### Scenario: A loaded table with stacked units cannot start
- **WHEN** a saved table is loaded during deployment with two units overlapping each other
- **THEN** the Start gate refuses and names the overlap

### Requirement: Only physically impossible drops in the deployment phase are refused
Bases that only touch SHALL stand. A unit carried back to the tray SHALL NOT be refused. Drops on sandbox tables
outside the deployment phase, and the opponent's own placements, SHALL NOT be refused.

#### Scenario: Touching bases stand
- **WHEN** during the deployment phase a player drops a unit whose base touches a placed base without overlapping it by more than 0.5 mm
- **THEN** the drop stands with no refusal line

#### Scenario: A unit carried back to the tray
- **WHEN** during the deployment phase a player drags a placed unit back onto the tray
- **THEN** the drop stands with no refusal line

#### Scenario: A sandbox table after deployment
- **WHEN** on a sandbox table outside the deployment phase a player drops a unit onto another unit's bases
- **THEN** the drop stands

### Requirement: The opponent's deployment turn names a unit it could not place freely
When the opponent finds no free spot for a unit in its deployment zone, it SHALL set the unit up where it overlaps
the fewest placed models, in its own zone, and one battle-log line SHALL name the unit and the rule. The opponent
SHALL NOT lose its deployment turn and SHALL NOT move a unit outside its zone to avoid the overlap.

#### Scenario: A crowded zone
- **WHEN** the opponent's deployment zone has no free spot for its next unit
- **THEN** the unit is set up in the zone where it overlaps the fewest models, the battle log names it, and the deployment continues to Start
