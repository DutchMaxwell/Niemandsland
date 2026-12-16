## ADDED Requirements

### Requirement: Indirect fire requires a declared Hold

This requirement applies on the table and in simulation in every game
system that prints Indirect, including Grimdark Future, Age of Fantasy,
Grimdark Future: Firefight, Age of Fantasy: Skirmish and
Age of Fantasy: Regiments.

From rules epoch 157, a weapon with Indirect that requires Hold SHALL
allow shots without line of sight and ignore Cover from Sight Blockers
only when the unit declared Hold. Limited SHALL still allow only one
use per game.

#### Scenario: An Advance ends where it started
- **WHEN** a unit declares Advance, moves zero inches and relies solely on Indirect to shoot an unseen enemy in range
- **THEN** the enemy is ineligible and the shot is refused before any attack dice are rolled

#### Scenario: A stationary Advance in Grimdark Future: Firefight
- **WHEN** a unit declares Advance, moves zero inches and relies solely on Indirect to target an unseen enemy in range
- **THEN** both the table and the simulation refuse the shot before any attack dice are rolled

#### Scenario: An Advance still allows ordinary shooting
- **WHEN** a unit declares Advance, moves zero inches and fires an Indirect weapon at a visible enemy in range
- **THEN** the shot is allowed and the enemy keeps any Cover from Sight Blockers

#### Scenario: A stationary Rush with permission to shoot
- **WHEN** a unit declares Rush, moves zero inches and may shoot under a separate rule that still requires sight
- **THEN** its Indirect weapon cannot target an unseen enemy or ignore Cover from Sight Blockers on a visible enemy

#### Scenario: A declared Hold allows the shot
- **WHEN** a unit declares Hold and fires an available Indirect weapon at an unseen enemy in range
- **THEN** the shot is allowed and ignores Cover from Sight Blockers
- **AND** the enemy keeps any cover from occupying cover terrain

#### Scenario: A Limited weapon still fires only once
- **WHEN** a Limited Indirect weapon is refused a shot after a stationary Advance
- **THEN** it remains available for a legal shot on a later Hold
- **AND** once fired it cannot fire again that game, even on another Hold

### Requirement: Earlier Indirect replays

Every recording below epoch 157 SHALL replay byte for byte as before,
including recordings without an epoch.

#### Scenario: An earlier recording allowed a stationary Advance to fire indirectly
- **WHEN** a pre-157 recording replays that shot at an unseen enemy
- **THEN** the shot still fires with the original cover, Limited state, battle log and subsequent rolls
