## ADDED Requirements

### Requirement: Independent practice tables
Each system SHALL have its own Ambush and Scout exercises with legal 3.6.1 units from that
system on both sides. Each SHALL identify the unit, show the action in English and explain
the result in the battle log. The player SHALL be able to leave, skip and replay each exercise
independently. A skipped step SHALL grant no new completion.

#### Scenario: Switch systems
- **WHEN** a player skips Grimdark Future Scout and completes Age of Fantasy Scout
- **THEN** reopening practice shows separate results, and both Ambush exercises retain their own prior status

#### Scenario: Leave during placement
- **WHEN** the player leaves an unfinished exercise and opens a regular game
- **THEN** the regular game retains its own system, saves and settings, and the exercise remains replayable

### Requirement: Placement order
Both exercises SHALL allow the player to set an eligible unit aside before ordinary deployment.
At the appropriate placement window, sides SHALL alternate one unit at a time, starting with
the side due to activate next. In round one that is the deployment roll-off winner. In later
rounds it is the side that finished activating first in the preceding round.
Sources are Grimdark Future and Age of Fantasy Core Rules 3.6.1, p.1 Playing the Game and
Deployment, p.2 Ambush and Scout.

#### Scenario: Both sides have units waiting
- **WHEN** each side has two eligible units waiting and the opponent is due to activate next
- **THEN** the opponent places first, the player places next, and the same order repeats without offering a placed unit again

#### Scenario: Decline the option
- **WHEN** a player deploys the designated unit normally
- **THEN** the table accepts ordinary deployment and offers a retry without awarding the special placement step

### Requirement: Ambush exercise
Ordinary Ambush SHALL be available at the start of a round after round one. The unit MAY wait
for a later eligible round. Deployment SHALL require a gap greater than 9" from every enemy,
including enemy Scouts. The unit SHALL neither seize nor contest a marker during its arrival
round. Source for both systems is Core Rules 3.6.1, p.2 Ambush.

#### Scenario: Wait and arrive
- **WHEN** the player sets the unit aside, finishes round one and elects to wait at the next offer
- **THEN** no arrival was offered in round one, the unit stays available at the next eligible round start and waiting earns no placement credit

#### Scenario: A Scout guards the landing
- **WHEN** the closest enemy is a Scout and the arriving unit is exactly at the enemy limit
- **THEN** the table explains the breach and the lesson waits for a correct placement or retry

### Requirement: Scout exercise
Scout placement SHALL follow all ordinary deployment and precede the first activation. The
entire formation SHALL lie within 9" of its own deployment zone, including the boundary.
Its gap from every non-Scout enemy SHALL exceed 9". Enemy Scouts SHALL be excluded from this
specific enemy-distance check. Source for both systems is Core Rules 3.6.1, p.2 Scout.

#### Scenario: Check the trailing base
- **WHEN** the nearest model is in the permitted area but part of the last base extends beyond it
- **THEN** the placement does not complete the step, and bringing the whole unit inside through the boundary satisfies the zone condition

#### Scenario: Recognise an opposing Scout
- **WHEN** only an enemy Scout is inside the enemy limit and all other placement requirements hold
- **THEN** the placement earns credit, while a non-Scout enemy at the same gap would prevent credit

### Requirement: Read the actual table result
Each exercise SHALL use the rules core's placement and objective results. A warned placement
that the human table allows SHALL remain possible but SHALL NOT satisfy the exercise. Players
SHALL see why and how to retry. No displayed rounding or Continue press SHALL change the result.
Objective timing and range follow both systems' Core Rules 3.6.1, p.1 Mission, subject to the
Ambush restriction above.

#### Scenario: Test the nearest enemy base
- **WHEN** the closest base edges are below, exactly on or just above the applicable enemy limit
- **THEN** only the last position can pass, even if the distance label looks identical in two positions

#### Scenario: Seize an empty marker
- **WHEN** an otherwise eligible unit is alone within 3" of a neutral marker at round end
- **THEN** a Scout can seize it in round one, while an Ambush arrival leaves it neutral that round and can seize it at the next round end if still eligible

#### Scenario: Contest after landing
- **WHEN** an eligible opponent moves into scoring range after the Ambush placement and both stay there
- **THEN** the opponent seizes the marker at the arrival round end, and the marker becomes neutral at the next round end if both are eligible and still contesting
