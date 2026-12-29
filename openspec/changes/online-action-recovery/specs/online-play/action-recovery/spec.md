## ADDED Requirements

### Requirement: A step stands when the host has recorded it
In an online room every step of play SHALL stand from the moment the host's table has recorded it, and not earlier. A
step that the host never recorded SHALL count as not made, also when the acting player's own screen has shown it. What
the host has recorded SHALL stay after a lost connection, except the walk of an activation that goes back to its
start.

#### Scenario: Wounds that only one screen has shown
- **WHEN** a guest's attack shows two wounds on the guest's screen and the connection is lost before the host has recorded either
- **THEN** after the return both screens show the target without these wounds

#### Scenario: A recorded wound stays
- **WHEN** the host has recorded two wounds of a guest's attack and then the connection is lost
- **THEN** both wounds are on both screens after the return

### Requirement: The acting player sees what does not stand yet
Until the host has recorded a step, the acting player's table SHALL show it as running and SHALL NOT begin a step that
builds on it. A unit SHALL NOT show as active before the grant, and spell points SHALL show as unspent before the cast
is recorded.

#### Scenario: The grant is on its way
- **WHEN** a guest presses Activate and the host has not answered yet
- **THEN** the unit is not marked as active, and a second press on any unit begins nothing

### Requirement: What counts as one step
An attack SHALL be recorded from its first landed effect, or from its result when nothing hit. A cast SHALL be
recorded with its payment and its result together. An End, a Pass and a Coordinate hand-off SHALL be recorded together
with whom the turn goes to. A placement SHALL be recorded with the release that the placement check allows, and
Re-Deployment with the Ready that closes it.

#### Scenario: A cast that was cut off
- **WHEN** a guest casts, the dice are thrown, and the connection is lost before the host has recorded the result
- **THEN** after the return the spell points are unspent, no effect stands, and the unit may cast again

#### Scenario: An attack that missed
- **WHEN** a guest's attack has missed with every die, the host has recorded that result, and the connection is lost before End
- **THEN** the unit cannot attack again after the return

### Requirement: The host grants every activation
On an online table that automates the rules, an activation SHALL begin only after the host has granted it, and at most
one activation SHALL be open in the room. The host SHALL grant it to the player who owns the unit when that player's
side is on turn. When it refuses because another unit is being played, the player SHALL read "Wait. <player> is
playing <unit>." While an activation is open, the others keep camera, battle log, measuring, chat and the answers they
are asked for.

#### Scenario: Two starts at the same moment
- **WHEN** two players of the same side press Activate at the same moment
- **THEN** the unit whose request the host recorded first becomes active, and the other player reads which unit is being played

#### Scenario: Somebody else's unit
- **WHEN** a player presses a start or End control of a unit that belongs to the other player
- **THEN** no activation begins or ends, and the turn stays where it is

#### Scenario: A rule break is not a technical hold
- **WHEN** the player whose activation is open ends a walk that breaks a rule the game only warns about
- **THEN** the warning is shown and the walk stands, as on a table without a connection

### Requirement: A busy host is not a lost host
While the connection stands, a start that the host has not answered SHALL wait and SHALL NOT begin the way back. A
table SHALL have at most one start waiting, and after one second its player SHALL read "Waiting for the host". The
host SHALL judge the start by the table, the seat, the turn and the unit as they are when it looks at it. When the
connection is lost first, a start that was not granted SHALL be void, and a granted one SHALL be settled.

#### Scenario: The host builds an army
- **WHEN** a guest presses Activate and the host's table stands still for ten seconds while an army arrives
- **THEN** the guest reads that they wait for the host, nothing moves meanwhile, and the unit becomes active once the host answers

#### Scenario: The turn has changed meanwhile
- **WHEN** a guest's start reaches the host after the turn has gone to the other side
- **THEN** it is refused with a notice, and nothing begins

#### Scenario: Only the grant was lost
- **WHEN** the host has granted a start and the connection is lost before the guest hears it
- **THEN** the activation is settled like every open one: nothing has landed, and the unit may be activated again

### Requirement: An activation is owned from its first wait to its last placement
The grant SHALL be asked for before the activation throws or spends anything, and it SHALL be given back only after
the last test, step back and placement that belong to it. A test, an arrival or a choice between two activations SHALL
have one owner and one end in the same way. Inside a granted activation the acting player's table alone SHALL order
its actions and SHALL run one at a time.

#### Scenario: A rule at the start of the activation
- **WHEN** a guest activates a unit with a once-per-game rule for the start of its activation, and the connection is lost before the grant
- **THEN** no die of that rule is thrown and the use is not spent

#### Scenario: The step back after a melee
- **WHEN** a melee is over, the attacker still has to place its step back, and another player presses Activate
- **THEN** nothing begins until the step back is recorded

#### Scenario: A shot and a cast at the same moment
- **WHEN** a player starts a cast while their unit's shot is still being resolved
- **THEN** the cast does not begin and no spell point is spent

### Requirement: The host checks who sends a step
The host SHALL apply a result, a mark or an End only when it comes from the seat that holds the grant and belongs to
the step that is open. On a table played by hand there is no grant; there the host SHALL apply an activated mark or an
End only from the player who owns the unit. Moving another player's figures by hand SHALL stay as it is today.

#### Scenario: A mark from the wrong player
- **WHEN** a mark that ends the host's unit arrives from a guest, on a table with or without rules automation
- **THEN** the unit stays as it was, and the turn does not move

### Requirement: Exactly one release for each activation
The host SHALL close each activation exactly once: by its End, by Cancel before anything landed, by settling it after
a lost connection, or with the table when the number rises. A release that belongs to an earlier activation SHALL NOT
free or end a later one. An activation that ends SHALL hand the turn on once. One that goes back to its start SHALL
leave the turn with the same player.

#### Scenario: The End arrives twice
- **WHEN** the host has recorded an End and the same End reaches it again
- **THEN** the turn does not move a second time

#### Scenario: A late release
- **WHEN** a release of an activation that is already over arrives while another unit is active
- **THEN** the active unit stays active

### Requirement: An End that the host did not hear is told again
A guest's table SHALL keep its End until the host has confirmed it, also while it builds the host's table. After a
return to the same table it SHALL report that End once, with the count of releases the activation had made. When the
activation is still open at the host with the same count, the host SHALL record the End.

#### Scenario: End is pressed into a silent connection
- **WHEN** a guest walks 5 of 6 inches, presses End while the connection is already silent, and returns
- **THEN** the unit is activated on both screens where it stands, the turn has moved on once, and it cannot walk again

#### Scenario: Back at the same place
- **WHEN** a guest walks 3 inches away and 3 inches back, the second walk and the End are lost, and the guest returns
- **THEN** the End is dropped although the unit stands where the guest last saw it, because the host counts one release fewer

### Requirement: A reported End counts at most once
When the activation is already closed at the host, a reported End SHALL change nothing. When the count of releases
differs, the End SHALL be dropped and the host SHALL settle the activation as if no End had been reported.

#### Scenario: Only the confirmation was lost
- **WHEN** the host has recorded the End, its confirmation is lost, and the guest returns
- **THEN** the unit is activated on both screens and the turn has moved on once

#### Scenario: The last walk was lost too, after an attack
- **WHEN** a guest's unit has shot, makes a last step that the host never hears of, and the End is lost as well
- **THEN** the losses of the shot stay, the unit stands where the host last recorded it, its activation ends, and it cannot shoot again

### Requirement: The host settles an interrupted activation once
When a connection is lost while a guest's activation is open, the host alone SHALL settle it from its own record,
once: when that guest's table stands again, or when the guest is away 25 seconds after the first loss the host has
seen. That time SHALL NOT start again. A report that reaches the host together with the end of the time SHALL count.
Until then nobody SHALL begin another activation, and the host's screen SHALL say whom the table waits for.

#### Scenario: The guest closes the game
- **WHEN** a guest closes the game during their unit's activation, starts it again and joins with the room code after ten seconds
- **THEN** the unit has been settled in the same way as after a lost connection

#### Scenario: The guest comes back after the time is over
- **WHEN** a guest returns 60 seconds after losing the connection
- **THEN** they receive the table with the activation already settled, and an End that their table still kept changes nothing

#### Scenario: Both connections, one after the other
- **WHEN** the guest's connection is lost, ten seconds later the host's as well, and the host is back 28 seconds after the first loss while another guest has kept the room open
- **THEN** the host settles the activation before anybody can play on, and no new time begins

### Requirement: The host's own loss takes no time from a guest
When the host's own connection breaks, a guest who is there SHALL lose no time: theirs SHALL begin when the host is
back, and it SHALL be forgotten when their table stands. A wait for a table that this guest was still building SHALL end
with the host's connection; the table sent on the host's return SHALL have its own. A guest whom the relay does not name
when the host is back SHALL count as lost from then on.

#### Scenario: The host's connection alone
- **WHEN** the host's connection breaks during a guest's attack, that guest has been there all the time, and the host is back after 40 seconds
- **THEN** the guest makes what is left of the attack when their table stands, and a later loss of their own connection has the whole 25 seconds

#### Scenario: A guest who leaves while the host is away
- **WHEN** the acting guest leaves while the host is away, and the host comes back into the room that another guest has kept
- **THEN** the guest counts as lost from the host's return, and 25 seconds later the host settles the activation, also when the room had to be opened again, and also when the host's connection breaks once more in that time

#### Scenario: The host's connection breaks while a guest's table is built
- **WHEN** a guest has built its table for 55 seconds, the host's connection breaks, and the host is back 10 seconds later
- **THEN** the activation is still open, and the table that is sent now has a minute of its own

### Requirement: Who is connected in time is back in time
A guest whose connection stands again within the 25 seconds is back. The host SHALL wait for the report that their
table stands, 60 seconds from the return of the connection at the most; a table that has not reported by then counts
like a guest who is away. A report SHALL count only when it names the newest full table the host has sent to that
guest.

#### Scenario: A large table takes its time
- **WHEN** the guest's connection stands again after 20 seconds and their table is built 30 seconds later
- **THEN** the host has waited for it and settles the activation with the guest there

#### Scenario: A table that never reports
- **WHEN** the guest's connection stands again after 20 seconds and 60 seconds later their table has not reported
- **THEN** the host settles the activation as for a guest who stays away

### Requirement: The relay decides whether the room lives
A room SHALL be over for everybody whom the relay tells so, whatever time is left elsewhere, and for a participant
whose attempts to return have ended. Every wait, question, grant and hand-over SHALL then end on that table at once.
The host's own table SHALL settle what was open without waiting any longer; a guest's copy SHALL settle nothing. Each
participant SHALL be told that the room is over and SHALL keep the table they see.

#### Scenario: The room closes before the time is over
- **WHEN** the acting guest is lost, two seconds later the host as well, and the relay closes the room before the host is back
- **THEN** a second guest reads that the host did not return, no control waits for an answer, and their copy shows what the host had recorded and sent

#### Scenario: The host is alone afterwards
- **WHEN** the room is over while a guest's activation is open at the host
- **THEN** the host's table settles it at once, and the host can save the game and open it again

### Requirement: A room that the relay has forgotten is the same room
When the relay no longer knows the room and has told nobody that it is over, for example because every connection was
lost at once, the host SHALL be able to open it again with the same code, as today. It SHALL have the same identity
and the same table number, and for everybody who was in it this SHALL count as a return.

#### Scenario: Both connections at the same moment
- **WHEN** host and guest lose the connection in the same second, nobody is left in the room, and both are back after ten seconds
- **THEN** the guest has their seat, their rulers and the End their table kept, and an open activation is settled once

### Requirement: What has landed stays
When an effect of an interrupted attack has landed or its result is recorded, that SHALL stay, whosever connection was
lost. Hits the host has recorded SHALL be blocked and their wounds placed. Losses of the attacker from blows struck at
it SHALL count as an effect; wounds from terrain on its own walk SHALL NOT.

#### Scenario: Hits without their blocks
- **WHEN** the host has recorded four hits of a guest's attack and the guest's connection is lost before the blocks are thrown
- **THEN** the owner of the target throws the four blocks, and the wounds are placed once

### Requirement: Who is back finishes their attack
The host's table SHALL finish such an attack from its record. It SHALL ask the attacker for every throw and choice of
their attack that is still open once the attacker's table stands. When the attacker is away at the end of the 25
seconds, or their table has not reported in its time, those throws and choices SHALL NOT be made by anybody, also when
the attacker comes back before the attack is finished.

#### Scenario: Half a volley, and the attacker stays away
- **WHEN** two of three weapons of a guest's unit have killed three models at the host, the connection is lost before the third is thrown, and the guest is not back after 25 seconds
- **THEN** the three models stay dead, the third weapon is not thrown, the unit is activated, the turn moves on once, and the unit cannot attack again

#### Scenario: Half a volley, and the attacker is back
- **WHEN** the same guest's table stands again after ten seconds
- **THEN** the guest is asked for the third weapon and for nothing the host has recorded, and the attack ends once, with every weapon thrown

#### Scenario: The defender's connection is lost
- **WHEN** a guest's unit has killed one model of the host's unit and the host's connection is lost for ten seconds
- **THEN** the guest throws the remaining blows after the return, and the attack ends once, with every blow made

### Requirement: The host ends a cut melee like every other one
After such a cut in a melee the host's table SHALL do what the melee still owes, in the order of the rules and once,
before the turn moves on: the strike back, who won, Morale, Fatigue and the step back to one inch or the winner's
move. These dice and choices SHALL be asked from their owner when that player's table stands, and SHALL be automatic
otherwise. A strike back that had begun SHALL be finished in the same way.

#### Scenario: Pulling the plug before the strike back
- **WHEN** a guest charges, the host has recorded three losses, and the guest's connection is lost before the defender could strike back
- **THEN** the host's player is asked for the strike back and throws it, the winner is found, a loser takes its Morale Test, units that struck are fatigued, and the units stand one inch apart

#### Scenario: Cut during the strike back
- **WHEN** the guest's connection is lost after the first wounds of the strike back have landed on their unit
- **THEN** the strike back is finished, and the guest's unit takes the Morale Test if it has lost

#### Scenario: The attacker is back before the melee is closed
- **WHEN** the attacking guest returns after ten seconds with blows not yet thrown
- **THEN** the guest is asked for these blows first, then the host's player for the strike back, and the guest throws the blocks and the Morale Test of their own unit

#### Scenario: The attacker is not back
- **WHEN** the attacking guest is not back after 25 seconds, with blows not yet thrown
- **THEN** these blows are not made, the host's player throws the strike back, and the blocks and the Morale Test of the guest's unit are thrown automatically

### Requirement: Morale that is owed is tested
Settling an activation SHALL include the Morale Tests that are owed for wounds which have landed, on both sides, each
once. This SHALL also hold for a unit that goes back to its start with losses from terrain.

#### Scenario: Shot down to half
- **WHEN** a guest's volley has brought the target to half its size and the connection is lost before the target's test
- **THEN** the target takes its Morale Test once before the turn moves on

#### Scenario: Losses from terrain only
- **WHEN** a guest's unit loses half its models to dangerous terrain on its charge move and the connection is lost before any blow has landed
- **THEN** the models stay dead, the unit takes its Morale Test, stands at its start, and may be activated

### Requirement: Nothing of an attack has landed
When neither an End nor an effect or result of an attack is recorded, the unit SHALL go back to where the activation
began and SHALL NOT count as activated. An attack it makes then SHALL be a new one, with new dice. Spells that landed,
once-per-game uses and wounds that landed before SHALL stay, and nothing that is spent SHALL come back.

#### Scenario: Cut off during the walk
- **WHEN** a guest has walked 4 inches and loses the connection
- **THEN** the unit stands at its start on both screens, is not activated, and may walk its full distance

#### Scenario: Cut off before the first hit is recorded
- **WHEN** a guest has thrown the dice of a shot, and the connection is lost before the host has recorded anything of it
- **THEN** the unit stands at its start, may shoot again, and throws new dice

#### Scenario: A spell first, then the walk
- **WHEN** a guest's unit has cast a spell that landed, walks 3 inches, and the connection is lost
- **THEN** the spell and its spent points stay, the unit stands at its start, and it may walk and attack

### Requirement: Both players read how it was settled
Both battle logs SHALL name the unit and whether its activation began again, ended with what had landed, or was ended
by its player. When an attack was cut, they SHALL say whether it goes on or its rest is not made.

#### Scenario: The log after the return
- **WHEN** the host has settled a guest's activation after a return
- **THEN** both battle logs show one line with the unit's name and the outcome

#### Scenario: The attacker is back in time
- **WHEN** an attack was cut and the attacker's table stands again within the 25 seconds
- **THEN** both battle logs show "<unit>: the connection was lost during this attack. The attack goes on."

#### Scenario: The attacker is not back in time
- **WHEN** an attack was cut after something had landed, and the attacker is not back after 25 seconds
- **THEN** both battle logs show "<unit>: the connection was lost during this attack. What has landed stays, the rest of the attack is not made."

### Requirement: One order for every way back
A returning player SHALL get the game back in this order: their old seat after the version check; the host's table
with its number; their own table reports that it stands, with an End or an answer that was not confirmed; the host
settles the open activation; questions answered without them close and open ones are asked again; play opens. Each
step SHALL begin only when the one before is done.

#### Scenario: A question was open
- **WHEN** a guest returns while a question of an attack that the host still runs waits for them
- **THEN** the question opens after their table stands, on a unit they can click

### Requirement: The seat belongs to the player
A returning player SHALL get their old seat because the host recognises their game installation, also when their
number at the relay has changed. Knowing the room code alone SHALL NOT give anybody a seat that belongs to somebody
else.

#### Scenario: Back after 23 seconds
- **WHEN** a guest returns after the relay has given up their old number
- **THEN** they have their own seat, their own units and the End their table kept

#### Scenario: Somebody else with the code
- **WHEN** another person joins with the room code while a guest's connection is lost
- **THEN** they do not get that guest's seat or units

### Requirement: A returning player's table is read-only until play opens
From the lost connection until play opens the player SHALL see that the table is reconnecting, loading or waiting, and
SHALL NOT be able to change it. Messages that arrive while the table is being built SHALL take effect after it, in
their order.

#### Scenario: A click during the return
- **WHEN** a returning guest drags a unit or presses Activate while their table is being built
- **THEN** nothing moves and no activation begins

#### Scenario: A wound of the time after the table was sent
- **WHEN** a unit loses a model at the host while the returning guest still builds the table
- **THEN** the guest's finished table shows that loss exactly once

### Requirement: What a returning player loses
The host's table SHALL replace the guest's own. The guest's selection, previews, targets, open cards, undo history,
and every walk and effect the host did not record SHALL be dropped. Pinned rulers and marks on the ground SHALL be
dropped only when the table number has changed.

#### Scenario: Another table on return
- **WHEN** a guest loses the connection in the middle of an attack, the host loads another game, and the guest returns
- **THEN** the guest sees the loaded game, the old attack is gone without a trace, and an End kept for the old table is dropped

### Requirement: The way back shows nothing new
Settling, a full table, a question that is asked again and their lines in the battle log SHALL show a player nothing
that a table without a lost connection would not have shown them. A private choice SHALL get a public line that does
not say what was chosen. The host's program may hold what a player hides; the host's player SHALL NOT read it earlier
than today.

#### Scenario: A hidden marker
- **WHEN** a guest returns to a game in which the host has placed a marker whose meaning is still secret
- **THEN** neither the marker, nor a card, nor the log on the guest's screen says what it is

### Requirement: A second loss during the way back changes nothing
When the connection is lost again before play opens, the way back SHALL begin again with the version check. The host's
record and an activation that is not settled SHALL stay as they were, the time SHALL go on, and messages of the broken
attempt SHALL NOT take part in the next one. An attacker who is lost again while the host asks them for the rest of
their attack SHALL have what is left of the same 25 seconds, and no new ones.

#### Scenario: Lost twice
- **WHEN** a guest returns, loses the connection while the table is being built, and returns again within the time
- **THEN** the open activation is settled exactly once

#### Scenario: Lost again with blows still open
- **WHEN** a guest is back after ten seconds, throws one of two open weapons, and loses the connection again 30 seconds after the first loss
- **THEN** the thrown weapon counts when the host has recorded it, the other one is not thrown, and the attack is closed without another wait

#### Scenario: A late report of the first attempt
- **WHEN** the report that the first attempt's table stands arrives while the second attempt is still being built
- **THEN** play does not open

### Requirement: The host's own actions survive a lost connection
An action of the host's player or of the computer SHALL go on when any connection is lost. Its open question to a
guest whose connection is lost SHALL be answered by the automatic choice at once. When the host's own connection is
lost, its open question SHALL wait for the host's return and be asked again as the same question, with the dice that
were thrown before it.

#### Scenario: The guest drops while asked for defence dice
- **WHEN** the host's unit attacks, the guest is asked for the defence roll, and the guest's connection is lost
- **THEN** the dice are thrown automatically at the host, both logs name that, and the attack is finished once

#### Scenario: Dice before the question
- **WHEN** a guest has thrown two successes for bringing models back, is asked which ones, and the host's connection is lost for ten seconds
- **THEN** the same question opens again for two models, nothing is thrown again, and the use is spent once

### Requirement: An answer given into a lost connection is told again
A guest's table SHALL keep an answer together with its question until the host has confirmed it, and SHALL report it
after the return, like an End. The host SHALL check it against the table as it stands then. It SHALL count once when
the question is still open, and SHALL do nothing when the question has been answered, cancelled or replaced.

#### Scenario: The host drops while the guest answers
- **WHEN** the host's connection is lost while the guest answers a question, and the host returns
- **THEN** the guest's answer counts and the guest is not asked a second time

#### Scenario: The automatic choice was first
- **WHEN** a guest's answer is lost with the guest's connection, the automatic choice is made, and the guest returns
- **THEN** the automatic choice stands, and the guest's log says what was chosen

### Requirement: A guest's own action stops with the host's connection
When the host's connection is lost, a guest's table SHALL begin nothing new and land nothing more. When the host
returns, the guest SHALL take the whole way back. When the host does not return, the guest SHALL be able to stay at
their copy, look at it and save it. Nothing SHALL be played on in that copy, neither by a person nor by the computer.
The game SHALL go on when somebody opens that save as host. The copy SHALL never be merged into a later room.

#### Scenario: The host is away for ten seconds
- **WHEN** a guest's unit is walking and the host's connection is lost for ten seconds
- **THEN** after the return the unit stands at its start on both screens, is not activated, and the guest may activate it

#### Scenario: Something is in the hand or open
- **WHEN** a guest drags or turns a piece, or a question or the choice of a target is open, and the guest's own connection or the host's is lost
- **THEN** at the guest the piece goes back to where it was picked up, and what is open closes without an answer; nothing of it is sent or can be undone

#### Scenario: The room ends while the host's table is being built
- **WHEN** the room is over for a guest while the host's full table is still being built there
- **THEN** the build goes on, what stands then is the copy, and the guest is told once it stands; where no table was coming and none stands, there is no copy and no offer to save

#### Scenario: A question waits for a table and the host is lost
- **WHEN** a question of the host waits at a guest until the host's full table stands there, and the host is lost before that
- **THEN** the guest is not asked on the closed table; the host asks again after its return

#### Scenario: The host does not return
- **WHEN** the host closes the game without leaving the room and does not come back
- **THEN** the guest is told that the host did not return, may look at the table, save it or go back to the menu, and cannot begin an activation

#### Scenario: The guest's save is opened as host
- **WHEN** the guest has saved their copy after the host did not return, and somebody opens that file as host
- **THEN** the game goes on from there, and other players can join it

### Requirement: The host chooses an army of a saved game
When a table with the armies of two or more people goes online, or is loaded in an open room, the host SHALL first be
asked which army they play; the first one is preselected. An army of the computer SHALL NOT be offered. When a person
plays only one army, nothing SHALL be asked and the host plays that army. A file that does not name the computer's seats
leaves the computer the seats it has.

#### Scenario: A guest opens the save of their copy
- **WHEN** a player who was Player 2 hosts the saved game and chooses Player 2's army
- **THEN** that player activates Player 2's units, the player who joins gets Player 1's, and the roll-off, Ready, the turn and every question follow those seats

#### Scenario: The room is already open
- **WHEN** a guest sits at Player 2, and the host loads a save and chooses Player 2's army
- **THEN** the guest is Player 1 on both screens when the loaded table stands, and keeps that seat after a lost connection

#### Scenario: One person against the computer
- **WHEN** the host loads a save in which the computer plays the other army, or opens a room at such a table
- **THEN** nothing is asked and the host plays the person's army, also when the computer is Player 1; without any army the host is Player 1

#### Scenario: A move from the time before the room
- **WHEN** the host turns a model, opens a room at that table, and presses Undo or Redo
- **THEN** the model stays as it is, for it may be another player's now

### Requirement: The other players get the armies of people
Who sits on the host's army SHALL get the seat the host leaves. Then every player whose seat has no army of a person SHALL
get one that is free, in the order they came and before the new table arrives. Who joins later SHALL get the first free army
of a person, or the lowest free seat when there is none. The computer SHALL keep its army while an army of a person is free.

#### Scenario: Two people and the computer
- **WHEN** people play Player 1 and Player 3, the computer plays Player 2, and a guest is in the room at Player 2 or joins later
- **THEN** the guest plays Player 3's army, the computer keeps Player 2's, and the guest's name and colour follow the new seat

#### Scenario: A player joins while an older file is loaded
- **WHEN** the computer plays Player 2, the host loads a file with three armies that does not name the computer's seats, and a new guest joins before its first figure stands
- **THEN** the guest plays Player 3's army and the computer keeps Player 2's

### Requirement: An answer belongs to one question
Every question to another player, and every proposal to them, SHALL have its own identity. An answer, a cancellation
and a time limit SHALL act on that question only, and the first answer SHALL count.

#### Scenario: Yes to an old proposal
- **WHEN** a proposal for rules automation has run out, a second one is open, and the yes to the first one arrives
- **THEN** the second one is still open

### Requirement: The host settles a new board once for everybody
A proposal for a new board SHALL go to the host, who asks every other player at the table and counts the answers. The first
No SHALL end it for everybody; the last Yes SHALL lay the board, at the host first and then at all others on the host's
word. A newer proposal SHALL take the place of the open one. While a player is on the way back, nobody SHALL be asked and
the board stays.

#### Scenario: Three players
- **WHEN** a guest asks for a new board, the host agrees and the third player has not answered yet
- **THEN** the old board stands on all three screens, until the third player agrees or one player says Not now

#### Scenario: Somebody leaves or joins
- **WHEN** a proposal is open, and a player loses the connection or a new player joins
- **THEN** the proposal ends, its question closes on every screen, and the old board stays

#### Scenario: The room ends before the answer
- **WHEN** the host has asked for a new board, and the room ends before a guest has answered
- **THEN** the guest's question closes, and the old board stays

### Requirement: A question without an answer ends by itself
A question of play SHALL be answered by the automatic choice after 120 seconds, and a proposal of rules automation by
No after 30 seconds. While the table that asked has no connection the time SHALL stand still, and it SHALL go on with
what was left. At its end the card SHALL close, both battle logs SHALL name the choice for a question of play, and a
later answer SHALL do nothing.

#### Scenario: A guest who never answers
- **WHEN** a guest leaves a wound question open for 120 seconds
- **THEN** the automatic choice places the wounds, the card closes, and a click on the old card's models selects them again

#### Scenario: The host drops in the last seconds
- **WHEN** the host's connection is lost when a question to the guest has five seconds left, and the host returns
- **THEN** the guest has five seconds once their table stands, not 120

### Requirement: A question ends with the activation it belongs to
When the connection of the guest whose activation asked a question is lost, or the table number rises, the question
SHALL close at the asked player at once, and an answer given to it afterwards SHALL do nothing. What the settling of
that activation still owes SHALL be asked anew by the host's table.

#### Scenario: The attacker is gone
- **WHEN** a guest's attack asks the host to place wounds and the guest's connection is lost before the host has answered
- **THEN** the host's card closes, the host sees whom the table waits for, and the card opens again when the attack is settled

### Requirement: After an End all tables hold the same result
After an activation the table that ran it SHALL tell the others what it left behind: activated and Shaken, wounds and
places, a block's facing and width, and which Hero of either army is with which unit. A table that holds something else
SHALL be put right once, to what the first one holds, with a line in the battle log. A Hero it does not know SHALL NOT
be made up. A correction it has not asked for, or that comes after the second check or a round later, SHALL change
nothing.

#### Scenario: A Hero is with the unit on one screen only
- **WHEN** a unit ends its activation, and its Hero is with it at one table and on their own, or with another unit, at the other
- **THEN** the Hero is where the table that ran the activation has them, on both screens, and the battle log says once that the tables disagreed
- **AND** the Hero moves with the block they are with, and no longer with the one they were with

#### Scenario: Two Heroes have changed places on one screen
- **WHEN** two Heroes are each with the other's unit at one table, and a third unit ends its activation at the other
- **THEN** both Heroes are with their own units again on both screens

#### Scenario: A third table agrees
- **WHEN** one of three tables holds something else after an End, and the third table has moved a unit since
- **THEN** only the table that differs is put right, and the unit at the third one stays where it is

#### Scenario: Two tables differ
- **WHEN** two of three tables hold something else after the same End
- **THEN** each is put right, and the battle log of every table says once that the tables disagreed

#### Scenario: A unit is deleted before the last check of a round arrives
- **WHEN** a round has ended, a player deletes the unit a Hero was with, and then the check of the last activation comes
- **THEN** it is compared with what the round left behind, and no difference is reported

### Requirement: A lost connection leaves no half placement
When a player's connection is lost during a drag, the host SHALL drop the preview: the models stand where the host
last recorded them, with the distance that was left then. During Re-Deployment the host SHALL put a unit whose Ready
was not recorded back to its old place, and the allowance SHALL be unspent.

#### Scenario: Lost during a second drag
- **WHEN** a guest has walked 2 inches, drags 3 inches more and loses the connection before releasing
- **THEN** the drag alone is gone, and no inch of the first walk comes back by it

#### Scenario: Pushed while it is held
- **WHEN** an enemy rule has moved a figure that a player is dragging, and the connection is lost
- **THEN** the figure stands where the rule has put it

#### Scenario: Lost during Re-Deployment
- **WHEN** a guest re-deploys a unit and loses the connection before pressing Ready
- **THEN** the unit stands at its old place and the guest may still re-deploy it

### Requirement: No save holds half a step
A file saved by hand during an activation SHALL hold the game as it was when that activation began. An autosave SHALL
wait until nothing is open, including what is owed after an End, at the longest until the next one is due, which then
saves as by hand. It SHALL be dropped when the table is replaced before that. A return SHALL never bring a table back to what a file holds.

#### Scenario: Saving during an attack
- **WHEN** the host saves while an attack is being resolved and loads that file later
- **THEN** the loaded game shows the attack not begun, never a part that can be made again

#### Scenario: An activation that nobody ends
- **WHEN** an autosave waits for the end of a guest's activation and the next autosave is due
- **THEN** one file is written, and the autosaves after it come as usual

#### Scenario: An autosave of a table that is gone
- **WHEN** an autosave waits for the end of an attack and the host loads another game
- **THEN** no file is written for the old table
