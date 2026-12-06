## ADDED Requirements

### Requirement: A beat the rules core resolved is not repeated at the table
When the rules core resolves a human unit's activation (its End or its shot), the Mend and the Breath Attack the core
resolves in that activation SHALL happen once: the table SHALL NOT roll or apply them again when the unit counts as
activated, at a solo, hotseat or online table, also when that activation ends the round.

#### Scenario: A Mend bearer ends its activation
- **WHEN** a human Mend bearer beside a Tough model with five wounds lost starts its activation and ends it through the rules core
- **THEN** one Mend die is thrown and the battle log has one "Mend:" line

#### Scenario: A Mend bearer's activation ends the round
- **WHEN** a hotseat human Mend bearer is the last unspent unit of the round and ends its activation or fires through the rules core
- **THEN** the round ends and the battle log has one "Mend:" line

#### Scenario: A Breath Attack bearer fires
- **WHEN** a human Breath Attack bearer 4" from an enemy starts its activation and fires through the rules core
- **THEN** the breath trigger die is thrown once

### Requirement: A beat the rules core did not resolve stays at the table
When the rules core does not take the activation's resolving call (a free roll, an End the core refuses, a refusal), the
table SHALL resolve the unit's beats as before.

#### Scenario: An End the core does not take
- **WHEN** a human Mend bearer ends its activation with the Charge selector, which the core's End does not take
- **THEN** the table's Mend heals once and says so in the battle log

### Requirement: The Surprise Attack burst fires at the activation start in the rules core
When the rules core takes an AI unit's activation, the unit's Surprise Attack burst SHALL be fired by the core's call at
the activation start, from where the models stood before they moved, once: the table SHALL NOT fire it too. When the
core does not take the activation (a charge, a refused call), the table SHALL fire it once, also measured from where the
models stood before they moved.

#### Scenario: A bearer that moves into range
- **WHEN** an AI Surprise Attack bearer starts its first activation more than 6" from every enemy and advances to within 6" of one
- **THEN** no burst die is thrown and the bearer's once-per-game Surprise Attack is spent

#### Scenario: A bearer that moves out of range
- **WHEN** an AI Surprise Attack bearer starts its first activation within 6" of an enemy and advances away beyond 6"
- **THEN** the burst dice are thrown once and the battle log has one "Surprise Attack:" line

#### Scenario: The burst destroys the planned target
- **WHEN** the burst destroys the unit the AI planned to shoot
- **THEN** no volley die is thrown and the activation ends normally

#### Scenario: The burst wounds a human player's unit
- **WHEN** the core's burst wounds a human player's unit whose wound allocation matters (a Tough model or mixed loadouts)
- **THEN** that player is asked to allocate the wounds, as the table's burst asked, and the clicked models take them
