# rules/table-rules Specification

## Purpose

The rule corrections a player can observe at the table, one requirement per correction. Each correction names the
rules epoch it starts at; a game recorded at an older epoch replays as it was recorded.

## Requirements

### Requirement: A deployed unit stands on its checked formation
From rules epoch 113, a loose unit that is deployed or redeployed SHALL stand on the same formation that was checked
against its deployment zone, so every base that passed the check stays inside the zone.

#### Scenario: A large unit in a small zone
- **WHEN** a unit of sixteen 12.5 mm bases is deployed into a zone that only fits it in a compact formation
- **THEN** every model of the unit stands inside the zone

### Requirement: Charging models close in one by one
From rules epoch 113, every charging model SHALL move up to its charge distance into base contact with a target model,
or as close as possible, on its own route and keeping unit coherency; then every target model not in base contact SHALL
move up to 3" into base contact with a charging model, or as close as possible. No model SHALL move through another base
or a wall, or end on one.

#### Scenario: A wide unit charges a small one
- **WHEN** a unit of twenty models charges a unit of three and the charge distance allows every model to reach
- **THEN** each charging model that can reach a free spot in base contact ends in base contact, not where the unit's formation dropped it

### Requirement: No charging model ends inside an enemy base
From rules epoch 113, a charging model SHALL count as in contact only while it touches a target base without
overlapping it; a model left overlapping SHALL be placed again at a legal spot.

#### Scenario: A charge past a wall
- **WHEN** a unit charges a unit standing just behind a wall end
- **THEN** no charging model's base overlaps a target model's base
