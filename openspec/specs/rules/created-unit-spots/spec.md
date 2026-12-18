# rules/created-unit-spots Specification

## Purpose

How the rules core chooses legal landing spots on the board for units created mid-game (Reinforcement copies and Spawn
units), placing only the models that fit when a pocket is full.

## Requirements

### Requirement: A unit created mid-game lands on the rules core's spots
On every seat, Reinforcement's returning copy, a Spawned unit and a Split unit SHALL land on the positions the rules
core answers (`NmlCore.arrive_one`, `zone_kind` `edge_strip` for Reinforcement and `circle` for Spawn and Split, every
standing base blocking with its rings). The table SHALL NOT search a spot itself. A player who places by hand keeps
the placement ghost; the core's spots are the automatic answer and the fallback.

#### Scenario: The Reinforcement copy lands on the core's edge-strip spot
- **WHEN** an AI unit's Reinforcement copy is due and the 12" strip has room
- **THEN** its models stand on the positions `NmlCore.arrive_one` answers for that strip, preference point and blockers

#### Scenario: A full Spawn circle places nothing
- **WHEN** every spot inside a Spawn's 6" circle is blocked
- **THEN** no unit is created and the battle log says there is no legal placement

#### Scenario: A pocket too small for the whole copy takes what fits
- **WHEN** only a small pocket of the strip is free
- **THEN** the core is asked for the whole copy, then one model fewer, and the copy lands with the models that fit
