## ADDED Requirements

### Requirement: Smash and Grab trap hits

From rules epoch 155, a unit revealing a trap in Smash and Grab SHALL take 2D3
hits at AP 0. The core SHALL roll two D6 once, halve each result rounding up and
add the two values. The battle log SHALL name 2D3 and the hit total once.

#### Scenario: The attacker reveals a trap
- **WHEN** a seizing unit reveals the trap and the hit dice show 1 and 3
- **THEN** the unit takes three hits and the next dice are its saves
- **AND** the trap cannot trigger again

#### Scenario: The two limits
- **WHEN** both dice show 1 or both show 6
- **THEN** the unit takes two or six hits respectively

#### Scenario: An older recording
- **WHEN** a game below epoch 155 replays a trap roll of 6
- **THEN** it takes seven hits from D6+1 and consumes only one hit die
- **AND** the original save sequence and log are unchanged
