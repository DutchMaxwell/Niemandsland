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

### Requirement: One way out of a lesson
A lesson card SHALL act on the first way out the player takes (Try again, Chapter list, Leave lesson or the close button) and SHALL ignore any later one.

#### Scenario: Two exits in a row
- **WHEN** the player chooses a second way out before the first has finished
- **THEN** only the first one happens

### Requirement: An ordinary save ends the lesson
Loading a saved game from inside a lesson SHALL remove the lesson card and stop the lesson. The loaded game SHALL stay on the table.

#### Scenario: A game is loaded while the loss card is up
- **WHEN** the player loads a saved game while the card offers Try again
- **THEN** the card is gone, and a press that still reaches it does nothing

#### Scenario: The map editor after the load
- **WHEN** a saved game is loaded in the Build the table lesson and the map editor is opened again
- **THEN** the editor has its normal width and opens without an error
