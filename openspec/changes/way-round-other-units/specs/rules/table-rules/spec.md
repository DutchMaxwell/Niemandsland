# Spec delta: table rules

## ADDED Requirements

### Requirement: A move goes round other units
With automatic rules and the movement limit on, a model whose drawn way or straight line comes within 1" of another unit, and closer than
it started, SHALL go the shortest way that keeps 1", when that way fits the inches of the move. The table SHALL charge the length of that
way. A way that is clear SHALL stay as it was drawn. The way round MUST NOT enter Difficult or Dangerous Terrain the drawn way did not
touch.

#### Scenario: Round the end of an enemy rank
- **WHEN** a player with 6" to go drops a model 4" ahead, behind the end of an enemy rank, and the way round the end is 5.2" long
- **THEN** the drop stands, 5.2" are spent, and the ribbon on the table runs round the end of the rank

#### Scenario: A friend in the way
- **WHEN** the straight line of a model crosses the base of a friendly unit and there is room beside it
- **THEN** the model goes round it like round an enemy

#### Scenario: A drawn way that is clear
- **WHEN** a player draws a curve that keeps 1" from every unit but is longer than the shortest way
- **THEN** the drawn curve is kept and its length is spent

#### Scenario: A move in two drags
- **WHEN** a player drags a model 3" to the side, puts it down and drags it behind a rank with the second drag
- **THEN** the 3" stay as they were walked and are spent, and the way round begins where the second drag picked the model up

#### Scenario: Forest beside the rank
- **WHEN** the only way round leads through a forest the drawn way did not touch
- **THEN** that way is not taken

### Requirement: A way that cannot keep 1 inch is named
When no way keeps 1" but the drawn way crosses no base, the drop SHALL stand as drawn. When the drawn way crosses a base and a way round
the bases fits, the model SHALL take that one. In both cases the battle log SHALL name the moving unit, the unit passed and the distance.
A model that starts closer than 1" MAY leave and comes no closer.

#### Scenario: A gap between two units
- **WHEN** the only way past an enemy unit leads through a gap that leaves 0.4" on each side
- **THEN** the drop stands and the log says that the unit passed 0.4" from the enemy unit

#### Scenario: Leaving from close by
- **WHEN** a model stands 0.5" from a unit and moves straight away from it
- **THEN** the move is neither changed nor named

### Requirement: No way round refuses the drop
When the drawn way crosses the base of another unit and no way round the bases fits the inches of the move, the drop SHALL be refused, the
figures SHALL go back to where they were picked up, and the message SHALL name the unit in the way. A drop that breaks another rule as it
was drawn SHALL be refused with the reason of that rule.

#### Scenario: A closed rank
- **WHEN** an enemy rank closes a lane between two buildings and a player drops a model behind it
- **THEN** the model goes back and the message says which unit is in the way

#### Scenario: The way round is too long
- **WHEN** the way round the rank is 7" long and the unit has 6"
- **THEN** the drop is refused with the same message

#### Scenario: Another rule is broken too
- **WHEN** one model of a unit would have to go round an enemy and another model of it is dragged further than it may go
- **THEN** the message names the inches of that model, not the enemy unit

### Requirement: Who may pass
Models with Flying or Traversal and Aircraft, moving or standing, SHALL pass other units freely, and so SHALL the hop of a teleport. A
unit's own models, its joined Heroes, units on another floor and everything that is not on the table SHALL never be in the way. On a
Charge the 1" SHALL NOT apply to any unit, but bases SHALL still block.

#### Scenario: A flyer crosses a rank
- **WHEN** a unit with Flying is dropped behind an enemy rank
- **THEN** the drop costs the straight line and nothing is said

#### Scenario: A charge past another unit
- **WHEN** a unit charges past a unit it does not fight, 0.3" away from its bases
- **THEN** the charge is neither changed nor refused

#### Scenario: A joined Hero without Flying
- **WHEN** a flying squad crosses a rank and its joined Hero is on foot
- **THEN** the squad flies over it and the Hero goes round, each with its own inches

### Requirement: The ruler shows the way round
While a figure is in the air the ruler SHALL show the length of the way round and name the unit it goes round. A unit in the way SHALL
NOT shorten the part of the line the ruler marks as allowed, because the ground behind it can be reached again.

#### Scenario: Over a rank and behind it
- **WHEN** a player drags a model over an enemy rank and on to the free ground behind it
- **THEN** the ruler says over the rank that the unit is in the way, and behind it shows the inches of the way round

### Requirement: Both tables keep the way taken
The way round SHALL be the trail of the move in the movement ledger, in undo, in a saved game and on the other table of an online game.

#### Scenario: Undo and move again
- **WHEN** a player takes back a move that went round a rank
- **THEN** the figure stands where it was picked up and all inches of the way round are free again

#### Scenario: The other player's table
- **WHEN** a player in an online game drops a model behind a rank
- **THEN** both tables show the same ribbon round it and the same inches

### Requirement: Recorded games keep their moves
A game that was recorded before this rule was switched on SHALL replay with the moves and costs it was recorded with.

#### Scenario: An older game
- **WHEN** a recorded game in which a squad was dragged through a unit is played again
- **THEN** the squad stands where it stood and no refusal is raised
