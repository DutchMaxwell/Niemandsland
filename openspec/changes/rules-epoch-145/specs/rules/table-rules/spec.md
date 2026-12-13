## ADDED Requirements

### Requirement: Unit kills and ignored wounds earn separate markers

From rules epoch 145, Piercing Frenzy SHALL award the unit one marker per enemy unit it fully
destroys, up to two. Regenerative Strength SHALL award the model one marker per wound it ignores
without a cap. Each effect SHALL use only the corresponding bearer's markers for that rule.

#### Scenario: An item grants a second rule
- **WHEN** a unit with Piercing Frenzy includes a model with one Regenerative Strength marker from an item-granted rule and the unit fully destroys its first enemy unit
- **THEN** the unit has one kill marker and that model keeps one ignored-wound marker

#### Scenario: A second kill reaches the unit limit
- **WHEN** the same unit fully destroys a second enemy unit and then a third
- **THEN** the second kill brings the unit to two kill markers, the third awards none and the model still has one ignored-wound marker

#### Scenario: Ignored wounds continue past four
- **WHEN** the unit already has two kill markers and a model with four Regenerative Strength markers ignores another wound
- **THEN** that model has five ignored-wound markers, other models gain none and the unit still has two kill markers

#### Scenario: The bearer uses both effects
- **WHEN** an eligible model with both rules and one ignored-wound marker strikes in melee for
  the first time this round, its unit has two kill markers and the unit is not Fatigued
- **THEN** the model rolls one die for Regenerative Strength before attacking and its weapons
  receive AP(+2) from Piercing Frenzy

#### Scenario: Earlier recordings
- **WHEN** a game recorded before rules epoch 145 replays
- **THEN** the earlier combined count and its effects replay byte for byte
