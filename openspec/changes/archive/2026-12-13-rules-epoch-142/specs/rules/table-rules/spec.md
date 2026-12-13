## ADDED Requirements

### Requirement: Solo reserve arrivals respect newly placed models

From rules epoch 142, after a human places a reserve unit in solo play, the next computer arrival SHALL respect
every current base and the applicable enemy distances, including those of the newly placed models.

#### Scenario: An objective near the end of a line
- **WHEN** a human places seven models in a line and a computer Ambusher can legally arrive near an objective
- **THEN** the Ambusher lands beyond the required distance from every model, including both ends

#### Scenario: Repel Ambushers closes the last corner
- **WHEN** a corner would allow an ordinary arrival but a newly placed model with Repel Ambushers rules it out
- **THEN** the computer unit stays in reserve if no other spot is legal and the battle log reports no clear spot

#### Scenario: Ambush Beacon permits a close landing
- **WHEN** a friendly Ambush Beacon permits the computer unit to arrive close to the human reserve
- **THEN** the computer unit may land within the usual enemy distance without overlapping any base

#### Scenario: An earlier recording replays
- **WHEN** a recording at rules epoch 141 or earlier replays the same sequence of arrivals
- **THEN** it reproduces the earlier placements byte-identically
