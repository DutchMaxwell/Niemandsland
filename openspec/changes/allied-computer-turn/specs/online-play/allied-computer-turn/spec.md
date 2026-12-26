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
that activation, by the automatic choice and without a question. Dice and choices of a person's unit SHALL be asked
from its owner, in the computer's activation and in an ally's.

#### Scenario: A guest shoots at the computer
- **WHEN** a guest's unit shoots at a unit of the computer
- **THEN** the guest's table throws the defence dice and places the wounds, and nobody is asked

#### Scenario: The computer shoots at a guest
- **WHEN** a unit of the computer shoots at a guest's unit
- **THEN** the guest is asked for the defence dice, and the host is not

### Requirement: The host names the computer's seat
The host SHALL keep the list of the seats the computer plays. A guest's wish to give a seat to the computer or to take
it back SHALL go to the host, which records it for everybody. A seat that a person takes SHALL never be a seat of the
computer. While an activation is open or an answer is owed, a change of seats SHALL wait until it is closed.

#### Scenario: Two wishes at the same moment
- **WHEN** host and guest each name another seat for the computer at the same moment
- **THEN** both screens show the same one seat, the one the host recorded last

#### Scenario: A person takes the seat during the computer's turn
- **WHEN** a third player joins while a unit of the computer walks and takes the computer's seat
- **THEN** that activation is finished by the host's table first, and then the computer plays that seat no more

### Requirement: The owner commands the unit
Only the owner of a unit SHALL activate, move and end it, place it, choose for it and answer for it. An ally SHALL be
able to look at it, measure from it and see its card. The host SHALL have no more rights over a guest's unit than
another ally. The only exceptions are the automatic choice when an owner does not answer or is not connected, and the
settling of an activation that a lost connection has interrupted.

#### Scenario: The ally presses Activate
- **WHEN** the host presses Activate on a unit of the guest while their side is on turn
- **THEN** the unit is not activated and the side stays on turn

#### Scenario: The computer attacks an ally
- **WHEN** a unit of the computer charges a unit of the guest and the unit may strike back
- **THEN** the guest is asked, and only the guest

### Requirement: Friend and enemy go by side
All people of the room SHALL be one side and the computer the other, as in the rules for team games. The deployment
zone and the objectives SHALL belong to the side. Whatever a rule says about friendly or enemy units SHALL go by side,
not by owner: targets, auras and spells, transports, area effects and victory. Every other rule SHALL stay as it is.
The one-inch distance holds between any two units, so it SHALL hold between the units of two allies too.

#### Scenario: Two allies near each other
- **WHEN** a unit of the guest ends its walk half an inch from a unit of the host
- **THEN** the guest gets the same hint about the one-inch distance as beside any other unit

#### Scenario: An objective held by an ally
- **WHEN** a unit of the host and a unit of the guest both stand at an objective without a unit of the computer
- **THEN** their side holds it, it is counted once, and both players see it as theirs

#### Scenario: An aura
- **WHEN** a unit of the guest stands in the range of an aura of the host that helps friendly units
- **THEN** the aura helps it

### Requirement: Sides do not depend on seat numbers
A co-op table SHALL remember that it is one: people are one side and the computer is the other, whichever seats they
have, whoever is connected and whoever opened the roll-off. A neutral marker SHALL stay neutral. A file SHALL carry
this. When a file of an older version does not say it, the host SHALL be asked once when it is opened with a computer
seat, and nothing SHALL be guessed from who is present.

#### Scenario: The computer has the first seat
- **WHEN** the computer has seat 1 and two people have seats 2 and 3
- **THEN** the two people are one side, and each objective is counted once for the side that holds it

#### Scenario: Deployment with the computer on the third seat
- **WHEN** two people have seats 1 and 2, the computer has seat 3, and either side wins the roll-off for deployment
- **THEN** the winner chooses, the two sides place their units in turns, and the deployment comes to its end as with the computer on seat 2

#### Scenario: Opened alone
- **WHEN** a co-op game is saved, and the host opens it before the partner has joined
- **THEN** the partner's units are still friends of the host's units, and the score has not changed

### Requirement: Whose turn it is goes by side
When the people's side is on turn, any one of its owners SHALL be able to begin the next activation, and the first one
that the host has granted SHALL count, also against a start by the host's own player. A press alone SHALL give no
right to be first. Units that still have to act SHALL be counted for the whole side, for the end of a round, for a
rule that compares the two sides, and for the question before Next round.

#### Scenario: Either ally may go on
- **WHEN** the computer has answered the guest's activation
- **THEN** the host or the guest may activate the next unit, whoever is granted first

#### Scenario: One ally has no unit left
- **WHEN** the guest has activated all of their units and the host has two left
- **THEN** the computer keeps answering one for one, and does not play its remaining units in a row

#### Scenario: The question before Next round
- **WHEN** the guest presses Next round while the host has two units and the guest has one unit left
- **THEN** the question names three open activations

### Requirement: One answer for each hand-over
The host SHALL record the answer that the computer owes together with the End that hands the turn on, as one step. For
each such End the computer SHALL answer once: with one activation, or with a pass when a rule allows it. A pass of a
person's unit SHALL owe one answer in the same way and SHALL leave that unit to be activated later. The answer SHALL
belong to one activation of one table in one room.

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

### Requirement: An interrupted activation owes what it became
When the host settles an interrupted activation of a person and it ends, that SHALL count as its End and SHALL owe one
answer. When it goes back to its start, it SHALL owe none.

#### Scenario: A cut attack
- **WHEN** a guest's melee is cut off after the first losses and the guest does not return
- **THEN** the host closes the melee, the activation ends, and the computer answers once

#### Scenario: Cut off during the walk
- **WHEN** a guest's connection is lost while their unit walks and nothing has landed
- **THEN** the unit goes back to its start, the computer does not act, and the people's side is still on turn

### Requirement: A computer's attack that fails is closed like a cut one
When the computer's own activation stops with a fault after an effect of its attack has landed or a result of it is
recorded, the host SHALL close the attack as after a lost connection of an attacker who does not come back, and the
activation SHALL count as the answer. Only throws to hit that the computer has not made SHALL fall away. Recorded hits
SHALL be blocked, and all that the attack owes SHALL be done. This SHALL hold for a second try as well.

#### Scenario: A fault after the first wound
- **WHEN** a unit of the computer has killed one model in a melee and its activation stops with a fault
- **THEN** that model stays dead, no blow is made twice, the strike back, the result and the Morale Test follow, and the computer owes nothing any more

#### Scenario: A fault with blocks still open
- **WHEN** the host has recorded four hits of the computer's volley on a guest's unit, and a fault comes before the blocks
- **THEN** the guest throws the four blocks, the wounds are placed once, and the computer does not shoot again

#### Scenario: A fault after a volley that missed
- **WHEN** the host has recorded that every die of the computer's volley missed, and a fault comes before the End
- **THEN** the unit is activated, that was the answer, and there is no second try

### Requirement: A computer that could do nothing tries once more
When neither an effect nor a result of an attack is recorded, the unit SHALL go back to its start, what is spent SHALL
stay spent, and the computer SHALL try once more with a unit that can act. When that fails in the same way, it SHALL
pass. Both logs SHALL give the reason of the second try and of the pass.

#### Scenario: A fault before anything happened
- **WHEN** the computer cannot begin the activation it has chosen, twice in a row
- **THEN** it passes, both logs show the reason of the second try and of the pass, and the people's side is on turn

#### Scenario: The second try succeeds
- **WHEN** the first activation the computer has chosen fails before anything is recorded, and the next one can be played
- **THEN** the computer's answer is that activation, and both logs show why there was a second try

#### Scenario: The second try fails after a wound
- **WHEN** the second try lands one wound and then stops with a fault
- **THEN** its attack is closed with everything it owes, that was the answer, and the computer does not pass on top of it

### Requirement: The last units of a round
When no unit of the people's side is left to act, the host's table SHALL play the remaining units of the computer one
after another, close the round once and decide who opens the next one, and nobody SHALL begin anything before that.
The host SHALL check this after every End, after a settled activation and after a declined hand-over. Units of a
player whose connection is lost SHALL count as units that still have to act.

#### Scenario: The last units and a lost connection
- **WHEN** the computer plays its last three units and the guest's connection is lost during the first
- **THEN** all three act, and the round is closed once

#### Scenario: The last End is told twice
- **WHEN** the End that closes the round reaches the host a second time
- **THEN** the round is not closed again, and no point is counted twice

#### Scenario: The absent partner still has units
- **WHEN** the guest's connection is lost, two of their units have not acted, and the host has activated all of theirs
- **THEN** the computer plays no unit in a row, and the host's screen says whom the table waits for

### Requirement: A partner who left is passed over
When a partner has left the room on purpose, their units SHALL be passed over, round by round, until that partner
returns: they SHALL NOT count as units that still have to act, and passing them over SHALL owe the computer no answer.
Their units SHALL stay on the table. A lost connection SHALL NOT count as leaving.

#### Scenario: The host finishes alone
- **WHEN** the partner has left the room with two units that have not acted, and the host has activated all of theirs
- **THEN** the computer plays its last units, the round is closed once, and the next round does not wait for the partner's units

#### Scenario: The partner returns
- **WHEN** the partner who left joins again in a later round
- **THEN** they have their units back, and from then on the round waits for those that have not acted

### Requirement: The host may end a round without a lost partner
While a partner's connection is lost and units of theirs have not acted, the host SHALL be able to end the round with
Next round. The question before it SHALL name each of these units. Without that press the round SHALL wait.

#### Scenario: The connection stays lost
- **WHEN** the guest's connection stays lost, two of their units have not acted, and the host presses Next round
- **THEN** the question names these two units, and the round is closed once when the host agrees

#### Scenario: The host does not agree
- **WHEN** the host closes that question without agreeing
- **THEN** the round stays open, and the guest can still activate both units after the return

### Requirement: Everybody waits while the computer plays
From the moment the host has recorded an End that owes an answer, a round's opening by the computer or its last units,
until the last of these activations is recorded, no person SHALL begin or change a step of play: activate, move,
attack, cast, undo, delete, Next round. The host SHALL refuse such a step also when the other table did not know of
the hold yet. Looking, measuring, chat, the battle log and answers to questions SHALL stay open.

#### Scenario: Activate in the same moment
- **WHEN** the host presses Activate in the moment in which the host's table records the guest's End
- **THEN** the computer answers first, and the press begins nothing

#### Scenario: The computer opens the round
- **WHEN** the computer has won the right to open a round and nothing is owed yet
- **THEN** neither person can begin an activation before its first unit has acted

#### Scenario: A guest is asked during the hold
- **WHEN** the computer shoots at the guest's unit
- **THEN** the guest can throw the dice and place the wounds, and nothing else

#### Scenario: The guest returns during the hold
- **WHEN** the guest returns while the computer still plays
- **THEN** their table waits as before, and opens when the computer has finished

### Requirement: Both screens show the computer's turn
While the computer plays, the guest SHALL see the same large notice as the host, and a press that has to wait SHALL
bring the notice that the host's player gets today. When the last activation of the computer is recorded, both players
SHALL be able to act again at once, without pressing anything.

#### Scenario: The guest presses Activate during the computer's turn
- **WHEN** the guest presses Activate while a unit of the computer walks
- **THEN** the guest reads that they wait for the computer to finish, and nothing begins later because of that press

### Requirement: Coordinate is one step for two units
When a unit hands on to another unit with Coordinate, the receiver SHALL act next, and nobody else, neither the
computer nor another unit of the side, SHALL begin before the receiver's End or a decline. The bearer's owner SHALL
choose the receiver, which may be a friendly unit of an ally, and the receiver's owner SHALL play it. The two units
SHALL owe one answer together, recorded with the receiver's End or with the decline.

#### Scenario: A guest hands on
- **WHEN** the guest ends the bearer with a hand-over and then ends the receiver
- **THEN** the computer answers once, after the receiver

#### Scenario: To an ally's unit
- **WHEN** the guest hands on to a unit of the host
- **THEN** the host's player activates that unit, the guest cannot, and the computer answers once after it

#### Scenario: Others press during the hand-over
- **WHEN** the bearer has ended, the receiver has not acted, and the host presses Activate on another unit or the key for the computer's turn
- **THEN** nothing begins, and the host reads that the receiver acts first

### Requirement: A hand-over that is cut off
A hand-over SHALL wait for the owner of the receiver, not for the owner of the bearer. When the receiver's owner is
not connected, it SHALL stay open until they are back or 25 seconds after the first loss are over; then the host SHALL
count it as declined, once, and the receiver SHALL stay to be activated later. Losing the bearer's owner after the
receiver is named SHALL change nothing.

#### Scenario: Back in time
- **WHEN** the guest returns ten seconds after losing the connection, and the receiver has not acted
- **THEN** the guest plays the receiver, and the computer answers once after it

#### Scenario: Not back in time
- **WHEN** the guest has not returned after 25 seconds, and the receiver has not acted
- **THEN** the computer answers once for the bearer, the receiver is not activated, and the people's side is on turn afterwards

#### Scenario: The one who handed on is lost
- **WHEN** the guest has handed on to a unit of the host and the guest's connection is lost
- **THEN** the host's player plays that unit without waiting

### Requirement: A receiver that is cut off is settled first
When the receiver's activation was open at the loss, the host SHALL settle it before it decides about the hand-over.
When that activation ends, the pair SHALL be closed with one answer, and the hand-over SHALL NOT count as declined.
When it goes back to its start, its owner SHALL begin it again if they are there; otherwise the hand-over SHALL count
as declined.

#### Scenario: The receiver has already struck
- **WHEN** the receiver's attack has landed a wound and its owner's connection is lost for more than 25 seconds
- **THEN** the attack is closed by the rules, both units are activated, and the computer answers once for both

#### Scenario: The receiver has only walked
- **WHEN** the receiver walks, its owner's connection is lost, and they do not return within 25 seconds
- **THEN** the receiver stands at its start, may be activated later, and the computer answers once for the bearer

### Requirement: Both tables tell the computer's turn
Every line that the computer's turn writes to the battle log SHALL appear on both tables, in the same order and once.
This SHALL include choices, spells, a rule that could not be applied and a pass. A choice that is still secret SHALL
be told without its content, on the host's screen too. A guest who was away SHALL find the lines of that time after
the return.

#### Scenario: A spell of the computer
- **WHEN** the computer casts a spell at the host's unit
- **THEN** both battle logs show the same lines for the cast

#### Scenario: A secret objective of the computer
- **WHEN** the computer chooses something that the rules keep hidden until later
- **THEN** both logs say that it has chosen, and neither says what

### Requirement: A loaded game knows what the computer owes
Loading a game in a room SHALL give both tables the host's record of the side on turn, the owed answers and an open
hand-over. A file saved by hand while the computer played SHALL hold the start of that activation, with the End before
it and the one answer owed; after loading, the host's table SHALL play that answer once. Where a file does not say
which activations have been answered, every activation already made SHALL count as answered.

#### Scenario: Saved during the computer's turn
- **WHEN** the host saves while a unit of the computer walks, and both load that game later
- **THEN** the host's table plays that activation from its start, and no other answer is owed

#### Scenario: A return is not a load
- **WHEN** the guest returns to the same table while a unit of the computer has already shot
- **THEN** the shot stands, and the activation goes on from there

#### Scenario: An older file
- **WHEN** a game from an older version is loaded in which three units of the people have acted and nothing says that they were answered
- **THEN** the computer does not play three units in a row
