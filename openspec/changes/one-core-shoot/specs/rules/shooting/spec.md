## ADDED Requirements

### Requirement: The table shows the weapons the rules core fires
When a player's unit shoots, the weapons the table shows and offers SHALL be the ones the rules core's volley selects
for that target (range, line of sight, spent Limited weapons, living bearers), in the order the core rolls them; the
table SHALL NOT derive its own list.

#### Scenario: A spent Limited weapon
- **WHEN** a unit whose Limited weapon already fired this game shoots again
- **THEN** the volley shows no tracer for it and the split-fire ask does not offer it

#### Scenario: A target out of every weapon's reach
- **WHEN** the player asks to split fire at a target no weapon of the unit reaches
- **THEN** the split-fire ask offers no weapon for it

#### Scenario: The query only reads
- **WHEN** the table asks the rules core which weapons a volley fires
- **THEN** the activation's captured state is unchanged and no die is rolled
