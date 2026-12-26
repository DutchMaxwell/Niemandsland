## ADDED Requirements

### Requirement: The host's table alone plays the computer
In an online room with a computer seat only the host's table SHALL deploy, activate and move the computer's units and
make the computer's choices on its turn. A guest's table SHALL never begin a turn of the computer, also not while its
connection or the host's is lost.

#### Scenario: The guest's activation is answered
- **WHEN** a guest ends an activation
- **THEN** the host's table plays the computer's answer, and the guest watches it

#### Scenario: The guest's connection is lost during the answer
- **WHEN** the guest's connection is lost while a unit of the computer walks
- **THEN** the unit finishes its walk, its shots and its End at the host, and the guest finds the result on return

#### Scenario: The host's connection is lost
- **WHEN** the host's connection is lost and it is the computer's turn
- **THEN** no unit of the computer moves on the guest's table until the host is back

### Requirement: Dice and choices inside another activation
Dice of a computer's unit, and a choice it owes, during a person's activation SHALL be made by the table that resolves
that activation, by the automatic choice and without a question. Dice and choices of a person's unit during the
computer's activation SHALL be asked from its owner.

#### Scenario: A guest shoots at the computer
- **WHEN** a guest's unit shoots at a unit of the computer
- **THEN** the guest's table throws the defence dice and places the wounds, and nobody is asked

#### Scenario: The computer shoots at a guest
- **WHEN** a unit of the computer shoots at a guest's unit
- **THEN** the guest is asked for the defence dice, and the host is not

### Requirement: The host names the computer's seat
The host SHALL keep the list of the seats the computer plays. A guest's wish to give a seat to the computer or to take
it back SHALL go to the host, which records it for everybody. A seat that a person takes SHALL never be a seat of the
computer.

#### Scenario: Two wishes at the same moment
- **WHEN** host and guest each name another seat for the computer at the same moment
- **THEN** both screens show the same one seat, the one the host recorded last

#### Scenario: A person takes the seat
- **WHEN** a third player joins and gets the seat the computer had
- **THEN** the computer plays that seat no more, on every screen

### Requirement: The owner commands the unit
Only the owner of a unit SHALL activate, move and end it, place it, choose for it and answer for it. An ally SHALL be
able to look at it, measure from it and see its card. The host SHALL have no more rights over a guest's unit than
another ally, except to settle an activation that a lost connection has interrupted.

#### Scenario: The ally presses Activate
- **WHEN** the host presses Activate on a unit of the guest while their side is on turn
- **THEN** the unit is not activated and the side stays on turn

#### Scenario: The computer attacks an ally
- **WHEN** a unit of the computer charges a unit of the guest and the unit may strike back
- **THEN** the guest is asked, and only the guest

### Requirement: Friend and enemy go by side
All people of the room SHALL be one side and the computer the other. Whatever a rule says about friendly or enemy
units SHALL go by side, not by owner: targets, auras and spells, the one-inch distance, objectives, area effects and
victory.

#### Scenario: Two allies near each other
- **WHEN** a unit of the guest ends its walk half an inch from a unit of the host
- **THEN** the unit is judged as standing beside a friendly unit, and there is no warning about an enemy within one inch

#### Scenario: An objective held by an ally
- **WHEN** a unit of the host and a unit of the guest both stand at an objective without a unit of the computer
- **THEN** their side holds it, and both players see it as theirs

#### Scenario: An aura
- **WHEN** a unit of the guest stands in the range of an aura of the host that helps friendly units
- **THEN** the aura helps it

### Requirement: Whose turn it is goes by side
When the people's side is on turn, any one of its owners SHALL be able to begin the next activation, and the first one
that the host has granted SHALL count. Units that still have to act SHALL be counted for the whole side, for the end
of a round, for a rule that compares the two sides, and for the question before Next round.

#### Scenario: Either ally may go on
- **WHEN** the computer has answered the guest's activation
- **THEN** the host or the guest may activate the next unit, whoever is first

#### Scenario: One ally has no unit left
- **WHEN** the guest has activated all of their units and the host has two left
- **THEN** the computer keeps answering one for one, and does not play its remaining units in a row

#### Scenario: The question before Next round
- **WHEN** the guest presses Next round while the host has two units and the guest has one unit left
- **THEN** the question names three open activations

### Requirement: One answer for each hand-over
The host SHALL record the answer that the computer owes together with the End that hands the turn on, as one step. For
each such End the computer SHALL answer once: with one activation, or with a pass when a rule allows it. A pass of a
person's unit SHALL owe one answer in the same way and SHALL leave that unit to be activated later. A unit that went
back to its start SHALL owe none.

#### Scenario: The connection is lost right after End
- **WHEN** the host has recorded a guest's End and the guest's connection is lost at once
- **THEN** the computer answers once, without waiting for the guest

#### Scenario: The End is told again
- **WHEN** the guest returns and their table reports an End that the host had already recorded
- **THEN** the computer does not answer a second time

#### Scenario: The mark is taken off and set again
- **WHEN** a player takes the activated mark off a unit by hand and sets it again in the same round
- **THEN** the computer does not answer a second time

#### Scenario: The computer has no unit left
- **WHEN** a person ends an activation and every unit of the computer has acted or is gone
- **THEN** nothing is owed, and the people's side stays on turn

### Requirement: The last units of a round
When no unit of the people's side is left to act, the host's table SHALL play the remaining units of the computer one
after another and then close the round once. Units of a player whose connection is lost SHALL count as units that
still have to act.

#### Scenario: The last units and a lost connection
- **WHEN** the computer plays its last three units and the guest's connection is lost during the first
- **THEN** all three act, and the round is closed once

#### Scenario: The absent partner still has units
- **WHEN** the guest's connection is lost, two of their units have not acted, and the host has activated all of theirs
- **THEN** the computer plays no unit in a row, and the host's screen says whom the table waits for

### Requirement: Everybody waits while the computer plays
From the moment the host has recorded an End that owes an answer until the computer's last owed activation is
recorded, no person SHALL begin or change a step of play: activate, move, attack, cast, undo, delete, Next round.
Looking, measuring, chat, the battle log and answers to questions SHALL stay open. Both screens SHALL show that the
computer plays.

#### Scenario: Activate in the same moment
- **WHEN** the host presses Activate in the moment in which the host's table records the guest's End
- **THEN** the computer answers first, and the press begins nothing

#### Scenario: A guest is asked during the hold
- **WHEN** the computer shoots at the guest's unit
- **THEN** the guest can throw the dice and place the wounds, and nothing else

#### Scenario: The hold ends
- **WHEN** the computer's activation is recorded
- **THEN** both players can act again at once, without pressing anything

#### Scenario: The guest returns during the hold
- **WHEN** the guest returns while the computer still plays
- **THEN** their table waits as before, and opens when the computer has finished

### Requirement: Coordinate is one step for two units
When a unit hands on to another unit with Coordinate, the receiver SHALL act next, and nobody else, neither the
computer nor another unit of the side, SHALL begin before the receiver's End or a decline. The two units SHALL owe one
answer together, recorded with the receiver's End or with the decline.

#### Scenario: A guest hands on
- **WHEN** the guest ends the bearer with a hand-over and then ends the receiver
- **THEN** the computer answers once, after the receiver

#### Scenario: Others press during the hand-over
- **WHEN** the bearer has ended, the receiver has not acted, and the host presses Activate or the key for the computer's turn
- **THEN** nothing begins, and the host reads that the receiver acts first

### Requirement: A hand-over that is cut off
When the owner's connection is lost between the bearer's End and the receiver's End, the hand-over SHALL stay with
that owner until they are back or the return window is over. After the window the host SHALL count it as declined,
once, and the receiver SHALL stay to be activated later. When the receiver's own activation was open, it SHALL be
settled first.

#### Scenario: Back in time
- **WHEN** the guest returns ten seconds after losing the connection, and the receiver has not acted
- **THEN** the guest plays the receiver, and the computer answers once after it

#### Scenario: Not back in time
- **WHEN** the guest has not returned after 25 seconds, and the receiver has not acted
- **THEN** the computer answers once for the bearer, the receiver is not activated, and the people's side is on turn afterwards

### Requirement: Both tables tell the computer's turn
Every line that the computer's turn writes to the battle log SHALL appear on both tables, in the same order and once.
This SHALL include choices, spells, a rule that could not be applied and a pass.

#### Scenario: A spell of the computer
- **WHEN** the computer casts a spell at the host's unit
- **THEN** both battle logs show the same lines for the cast

### Requirement: A loaded game knows what the computer owes
Loading a game in a room SHALL give both tables the host's record of the side on turn, the owed answers and an open
hand-over. A game saved while the computer played SHALL go on from the start of that activation, once. Where a file
does not say which activations have been answered, every activation already made SHALL count as answered.

#### Scenario: Saved during the computer's turn
- **WHEN** the host saves while a unit of the computer walks, and both load that game later
- **THEN** the host's table plays that activation from its start, and no other answer is owed

#### Scenario: An older file
- **WHEN** a game from an older version is loaded in which three units of the people have acted and nothing says that they were answered
- **THEN** the computer does not play three units in a row
