## ADDED Requirements

### Requirement: A side may delay its activation in every game
From rules epoch 114, a game played by the rules core alone SHALL offer the Delayed Action pass step exactly as the table
does: a side whose unit carries Delayed Action may pass its turn once per round, the pass activates nobody, and the
battle log says so.

#### Scenario: A threatened carrier passes
- **WHEN** a side with a Delayed Action carrier, more units left to activate than the opponent and a threatened prize is to activate
- **THEN** it passes with the table's battle-log line and the opponent activates first

### Requirement: A restored model needs coherency by distance only
From rules epoch 114, a model restored to its unit SHALL be placed at any free spot within coherency distance, even past
a wall or a level step, and the battle log SHALL say when that happened.

#### Scenario: Restored past a wall
- **WHEN** the only free spot within coherency of a reanimating unit lies past a wall
- **THEN** the model is restored there and the log reads "restored by coherency distance alone (past a wall or a level step)"

### Requirement: Skirmish auras grant rules the core plays
From rules epoch 114, Ravage(+1) and Increased Shooting Range SHALL be played as rules in the skirmish games, both on the
unit that carries them and on the units an aura grants them to.

#### Scenario: An aura grants Ravage
- **WHEN** a Rift Daemons of Plague unit stands in the aura that grants Ravage(+1) and fights in melee
- **THEN** the battle log shows Ravage(+1) taking effect

### Requirement: An arriving reserve unit stands on its checked formation
From rules epoch 114, a unit arriving from reserve (Ambush) SHALL stand on the formation that was checked for its arrival
spot, so every base that passed the check stands where it was checked.

#### Scenario: A large unit arrives from Ambush
- **WHEN** a unit of sixteen models arrives from Ambush at a spot checked for its compact formation
- **THEN** every model stands on that checked formation
