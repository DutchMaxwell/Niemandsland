## ADDED Requirements

### Requirement: A wiped out lesson squad
Once the player's squad in the Melee lesson has no model left, the lesson card SHALL say so, SHALL say
that the lesson starts over, and SHALL offer a new try of the chapter in place of Continue. The chapter SHALL NOT be recorded as completed by that attempt, and the
match SHALL NOT end on that table.

#### Scenario: The squad falls in the fight
- **WHEN** the last model of the player's squad is removed during the Melee lesson
- **THEN** the card says the squad was wiped out and that Try again starts the lesson over, shows Try again and Chapter list, and no further step

#### Scenario: Try again
- **WHEN** the player presses Try again
- **THEN** the Melee chapter opens again at its first step with the squad on the table
