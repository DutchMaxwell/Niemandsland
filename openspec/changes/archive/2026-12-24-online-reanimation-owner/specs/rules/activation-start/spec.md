## RENAMED Requirements

- FROM: `### Requirement: The owner spends the successes at a solo or hotseat table`
- TO: `### Requirement: The owner spends the Reanimation successes`

## MODIFIED Requirements

### Requirement: The owner spends the Reanimation successes
At solo, hotseat and online tables, when two or more candidates together can take more successes than were
rolled, the table SHALL ask only the human owner to choose wounds to heal or casualties to return through the
rules core. A right-click, no reply, a lost link or a load SHALL leave any remaining successes to the automatic
pick. Both peers SHALL show the same models at the same positions. AI units, both-AI games and batch runs
SHALL resolve automatically.

#### Scenario: A human allocates at a hotseat table
- **WHEN** the second seat's unit with Reanimation rolls two successes and has three candidates
- **THEN** that seat's player can click only offered rings and a right-click spends what is left automatically

#### Scenario: An online room
- **WHEN** the host's or guest's unit with Reanimation rolls one success and has three casualties
- **THEN** only its owner can choose a ring and both players see the chosen model restored at the same spot

#### Scenario: An online choice is interrupted
- **WHEN** the owner does not answer, the connection drops or the table loads a game during the choice
- **THEN** the rings close, the core spends any outstanding successes automatically and a late answer cannot change the loaded table
