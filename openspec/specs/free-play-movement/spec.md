# free-play-movement Specification

## Purpose

Track the distance each model has moved during its current free-play trail so each pickup respects the remaining allowance.

## Requirements

### Requirement: Free play counts travel across pickups
With a movement limit in free play, the table SHALL count each model's dragged path
across pickups against the same allowance used for its free-play radius. The move
readout SHALL show the accumulated distance including the live stroke. A whole-unit
drag SHALL stop when the first dragged model exhausts its allowance.

#### Scenario: A second pickup turns a corner
- **WHEN** a player moves a model 4 inches of a 6-inch allowance, drops it, picks it up again and tries to move 4 inches at right angles
- **THEN** the model stops 2 inches into the second leg and the readout shows 6 inches
- **AND** picking it up again leaves no distance until a reset

#### Scenario: A unit moves together after one model moved
- **WHEN** one model has spent 4 inches and its unit mates have spent none of the same 6-inch allowance, and the player drags the unit 4 inches
- **THEN** all models move 2 inches together and their totals are 6 inches for the first model and 2 inches for each unit mate

### Requirement: Travel resets at the end of the unit's trail
The table SHALL reset the unit's model totals when the same owner commits a move
for a different unit in a separate drop, when the unit is marked Activated, or
when the round advances. Repeated pickups, another owner's moves and display-only
trail controls SHALL preserve the totals.

#### Scenario: The same owner moves another unit
- **WHEN** a player spends part of a unit's allowance and then commits a separate move for another unit they own
- **THEN** the first unit's models have their full allowances again

#### Scenario: The unit is marked Activated
- **WHEN** a unit with travel recorded is marked Activated
- **THEN** each of its models starts its next move with zero distance spent

#### Scenario: A new round begins
- **WHEN** the round advances with travel recorded for units of different owners
- **THEN** all models start the new round with zero distance spent
