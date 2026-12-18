# rules/unit-coherency Specification

## Purpose

Unit coherency link rules shared by the coherency report, move gate, and Regroup check.

## Requirements

### Requirement: The move gate and the Regroup check link across elevation
From rules epoch 162, the move gate (may a unit's models rest where a move left them) and the activation's Regroup
check SHALL judge unit coherency with the same links as the coherency report: 3" between two models whose standing
heights differ by more than 1", 1" otherwise (GF/AoF Advanced Rulebook v3.6.0 p.11, p.12), with the chain span on the
table plane. Below epoch 162 both SHALL keep the flat 1" link, so every earlier recording replays byte for byte.

#### Scenario: Two floors 2" apart may rest
- **WHEN** at epoch 162 a move leaves two models of a unit 2" apart edge to edge, one standing 2" up on a ruin floor
- **THEN** the move gate accepts the rest as coherent

#### Scenario: The same unit need not Regroup
- **WHEN** at epoch 162 an AI unit starts its activation with those two models
- **THEN** the Regroup check reads the unit as coherent and the unit does not Regroup

#### Scenario: A 1" step is the same elevation
- **WHEN** at epoch 162 two models stand 2" apart edge to edge and their standing heights differ by 1"
- **THEN** the move gate refuses the rest and the Regroup check sends the unit to Regroup

#### Scenario: Older recordings keep the flat link
- **WHEN** a recording stamped below epoch 162 replays the two-floor position
- **THEN** the move gate refuses the rest and the unit Regroups, as when the game was recorded
