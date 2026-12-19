# rules/hand-placement Specification

## Purpose

How the rules core evaluates a human player's manual deployment placement pick across skirmish units and ranked-tray
blocks, with no separate legality maths left on the table.

## Requirements

### Requirement: A human placement pick is judged by the rules core
Every placement-ghost pick (transport disembark, Reinforcement copy, Spawn, Split) SHALL be judged by the rules core
(`NmlCore.ghost_legal`): each base fully inside the zone (circle, 12" edge strip, or none), its centre on the table and
off every other base. The deployment phase's zone check SHALL ask the rules core (`NmlCore.deploy_zone_contains`). The
table SHALL NOT judge either itself. A malformed judge query SHALL answer "not legal" with a reason.

#### Scenario: The core judges a pick exactly as the table did
- **WHEN** a three-model formation is swept over the table at three rotations inside a 6" circle with a blocker
- **THEN** the core's verdict equals the table's former law at every spot

#### Scenario: An AoF: Regiments block keeps its tray legality
- **WHEN** a 5 x 2 rank-and-file block on 20 mm bases is swept over the 12" edge strip and a 6" circle
- **THEN** the core's verdict equals the table's former law at every spot and rotation
