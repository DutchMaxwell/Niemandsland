## ADDED Requirements

### Requirement: A rolled activation move counts on a Hold
From rules epoch 250, a unit with Bounding, Nimble, Rapid Blink, Wave-Step or Wolfborn SHALL keep a Hold when it was
declared to Advance or Rush and no model walked further than the inches rolled at its activation, for a player and for
the computer. The unit SHALL have moved this round, also when it ends where it started. The battle log SHALL name the
rule.

#### Scenario: A step inside the roll keeps the Hold
- **WHEN** a unit with an Indirect weapon behind a wall rolls 2 inches and walks 2 inches
- **THEN** it counts as a Hold: it can still fire past the wall as a holding unit, and it has moved this round

#### Scenario: A block that turns and steps
- **WHEN** a Regiments block with Bounding turns on the spot and walks 1 inch on a roll of 2
- **THEN** it counts as a Hold and has moved this round, also when the turn is past 90 degrees

### Requirement: How a rolled activation move is measured
The distance SHALL be the walked path, climbs and paid drops included, not the straight line, and up to 0.1 inches over
the roll still counts as inside it. A walk past the roll SHALL be the declared move, also when it ends where it started.
A Shaken unit SHALL get no roll, and a unit SHALL roll at most once per name and activation. With Enforce
Movement Limit off the table does not judge the way and takes the end place.

#### Scenario: A step past the roll is an Advance
- **WHEN** the same unit rolls 2 inches and walks 2.5 inches
- **THEN** it counts as an Advance and gets no benefit of a Hold

#### Scenario: A Hold past its roll
- **WHEN** the rules core is given a declared Hold whose models walked 2.5 inches on a roll of 2
- **THEN** it refuses the placement and says that a Hold moves no further than the inches rolled for it

#### Scenario: There and back costs the path
- **WHEN** a unit rolls 2 inches and its models walk 1.5 inches out and 1.5 inches back
- **THEN** it counts as the declared Advance or Rush, although they stand where they started

#### Scenario: There and back inside the roll
- **WHEN** a unit rolls 2 inches and its models walk 0.8 inches out and 0.8 inches back
- **THEN** it counts as a Hold and has moved this round

#### Scenario: A Shaken unit
- **WHEN** a Shaken unit with one of these rules is activated
- **THEN** no dice are thrown for it and it stays idle

### Requirement: A turn on the spot stays a Hold after a loss
From the block-movement epoch, a Regiments block that only turned on the spot SHALL stay a Hold when a test takes its
last squad model before it attacks, and the joined Hero who is left SHALL not count as moved.

#### Scenario: A loss after the turn
- **WHEN** a Regiments block turns on the spot and a Dangerous Terrain test takes its last squad model before it attacks
- **THEN** the Hero who is left has held and has not moved this round
