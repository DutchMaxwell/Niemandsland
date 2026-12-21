## ADDED Requirements

### Requirement: A Regiments block is checked as one unit inside its zone
A hand-placed `aofr` block SHALL be checked as one unit: every base, measured as an oriented rectangle aligned with the
block, fully within the deployment zone and at least 1" from other units. The check SHALL name the zone or the unit it breaks against. A breach SHALL be
warned and allowed, like every other hand-placed deployment rule break.

#### Scenario: A block hanging out of the zone
- **WHEN** a player drops a 20-model block with its back row 1" outside the deployment zone
- **THEN** the block stands, and one warning names the zone breach for the whole block, not one per model

#### Scenario: A GF unit
- **WHEN** a player drops a `gf` unit
- **THEN** the check is the per-model check of today
