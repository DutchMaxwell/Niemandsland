# rules/shooting Specification

## Purpose

How the table reads shooting weapons, split-fire offers, line-of-sight waivers (including unit-level Indirect grants)
and attack scaling from the rules core so what the player sees matches the volley the rules core fires.

## Requirements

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

### Requirement: A unit-level Indirect grant waives line of sight for the AI's target reads
A ranged weapon whose bearer carries "Indirect when Shooting" (directly, or from an "Indirect when Shooting Aura" of its
unit) SHALL count as an Indirect weapon wherever the table asks whether a shooter may target an enemy out of line of
sight, the same way the volley and the rules core already count it.

#### Scenario: A plain gun under Indirect when Shooting
- **WHEN** an AI unit with "Indirect when Shooting" and only a plain ranged weapon takes a Hold action, and a wall hides the only enemy in range
- **THEN** the AI's target pick accepts that enemy
