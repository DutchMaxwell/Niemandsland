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
