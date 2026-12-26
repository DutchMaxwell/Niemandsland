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
side is on turn. Inside a granted activation the acting player's table alone SHALL order its actions and SHALL run one
at a time. While an activation is open, the others keep camera, battle log, measuring, chat and the answers they are
asked for.

#### Scenario: Two starts at the same moment
- **WHEN** two players of the same side press Activate at the same moment
- **THEN** the unit whose request the host recorded first becomes active, and the other player reads which unit is being played

#### Scenario: A shot and a cast at the same moment
- **WHEN** a player starts a cast while their unit's shot is still being resolved
- **THEN** the cast does not begin and no spell point is spent

#### Scenario: Somebody else's unit
- **WHEN** a player presses a start or End control of a unit that belongs to the other player
- **THEN** no activation begins or ends, and the turn stays where it is

#### Scenario: A rule break is not a technical hold
- **WHEN** the player whose activation is open ends a walk that breaks a rule the game only warns about
- **THEN** the warning is shown and the walk stands, as on a table without a connection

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
A guest's table SHALL keep its End until the host has confirmed it. After a return to the same table it SHALL report
an End that was not confirmed, once, together with where the unit's models stand. When the activation is still open
and the models stand there at the host too, the host SHALL record the End.

#### Scenario: End is pressed into a silent connection
- **WHEN** a guest walks 5 of 6 inches, presses End while the connection is already silent, and returns
- **THEN** the unit is activated on both screens where it stands, the turn has moved on once, and it cannot walk again

### Requirement: A reported End counts at most once
When the host has not recorded the unit's last walk, a reported End SHALL be dropped and the activation SHALL go back
to its start. When the activation is already closed at the host, a reported End SHALL change nothing.

#### Scenario: Only the confirmation was lost
- **WHEN** the host has recorded the End, its confirmation is lost, and the guest returns
- **THEN** the unit is activated on both screens and the turn has moved on once

#### Scenario: The last walk was lost too
- **WHEN** a guest walks and presses End while the connection is already silent, and the host recorded neither
- **THEN** after the return the unit stands where its activation began, is not activated, and the same player may activate it

### Requirement: The host settles an interrupted activation once
When the player whose activation is open loses the connection, the host alone SHALL settle that activation from its
own record, once: when the returned player's table stands, or when the return window of 25 seconds is over, whichever
comes first. Until then nobody SHALL begin another activation, and the host's screen SHALL say whom the table waits
for.

#### Scenario: The guest closes the game
- **WHEN** a guest closes the game during their unit's activation, starts it again and joins with the room code after ten seconds
- **THEN** the unit has been settled in the same way as after a lost connection

#### Scenario: The guest comes back after the window
- **WHEN** a guest returns 60 seconds after losing the connection
- **THEN** they receive the table with the activation already settled, and an End that their table still kept changes nothing

### Requirement: Something of the attack has landed
When the attack of the interrupted activation has landed an effect, or has ended without one, what has landed SHALL
stay, the rest SHALL NOT be resolved, and the activation SHALL end. The attacker's losses from striking back SHALL
count as an effect of the attack. Wounds from terrain on the attacker's own walk SHALL NOT.

#### Scenario: Half an attack
- **WHEN** a guest's attack has killed three models at the host, two more wounds are not placed yet, and the connection is lost
- **THEN** the three models stay dead, no further wound is placed, the unit is activated, the turn moves on once, and the unit cannot attack again

#### Scenario: Only the walk hurt
- **WHEN** a guest's unit loses a model to dangerous terrain on its charge move and the connection is lost before any blow has landed
- **THEN** the model stays dead, the unit stands at its start, and it may be activated

### Requirement: Nothing of an attack has landed
When neither an End nor an effect or result of an attack is recorded, the unit SHALL go back to where the activation
began and SHALL NOT count as activated. Spells that landed, once-per-game uses and wounds that landed before SHALL
stay, and nothing that is spent SHALL come back.

#### Scenario: Cut off during the walk
- **WHEN** a guest has walked 4 inches and loses the connection
- **THEN** the unit stands at its start on both screens, is not activated, and may walk its full distance

#### Scenario: A spell first, then the walk
- **WHEN** a guest's unit has cast a spell that landed, walks 3 inches, and the connection is lost
- **THEN** the spell and its spent points stay, the unit stands at its start, and it may walk and attack

### Requirement: Both players read how it was settled
Both battle logs SHALL name the unit and whether its activation began again, ended with what had landed, or was ended
by its player.

#### Scenario: The log after the return
- **WHEN** the host has settled a guest's activation after a return
- **THEN** both battle logs show one line with the unit's name and the outcome

### Requirement: One order for every way back
A returning player SHALL get the game back in this order: their old seat after the version check; the host's table
with its number; their own table reports that it stands, with an End that was not confirmed; the host settles the open
activation; questions answered without them close and open ones are asked again; play opens. Each step SHALL begin
only when the one before is done. A question that comes up on the way back SHALL wait for their table, within its own
time limit.

#### Scenario: A question was open
- **WHEN** a guest returns while a question of an attack that the host still runs waits for them
- **THEN** the question opens after their table stands, on a unit they can click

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

### Requirement: A second loss during the way back changes nothing
When the connection is lost again before play opens, the way back SHALL begin again with the version check. The host's
record and an activation that is not settled SHALL stay as they were, the return window SHALL NOT start again, and
messages of the broken attempt SHALL NOT take part in the next one.

#### Scenario: Lost twice
- **WHEN** a guest returns, loses the connection while the table is being built, and returns again within the window
- **THEN** the open activation is settled exactly once

### Requirement: The host's own actions survive a lost connection
An action that the host's table runs SHALL go on when any connection is lost. Its question to a player whose
connection is lost SHALL be answered by the automatic choice at once. When the host's own connection is lost, its open
question SHALL wait for the host's return and be asked again as the same question; an answer that was given meanwhile
SHALL count, once.

#### Scenario: The guest drops while asked for defence dice
- **WHEN** the host's unit attacks, the guest is asked for the defence roll, and the guest's connection is lost
- **THEN** the dice are thrown automatically at the host, both logs name that, and the attack is finished once

#### Scenario: The host drops while the guest answers
- **WHEN** the host's connection is lost while the guest answers a question, and the host returns within its window
- **THEN** the guest's answer counts and the guest is not asked a second time

### Requirement: A guest's own action stops with the host's connection
When the host's connection is lost, a guest's table SHALL begin nothing new and land nothing more. When the host
returns, the guest SHALL take the whole way back, and the host settles the guest's open activation. When the host does
not return within its window of 20 seconds, the room is over: the guest's copy SHALL become a table of its own on
which the guest may stay, and it SHALL never be merged into a later room.

#### Scenario: The host is away for ten seconds
- **WHEN** a guest's unit is attacking and the host's connection is lost for ten seconds
- **THEN** after the return both screens show the same wounds, and the attack is settled as after a guest's own loss

#### Scenario: The host does not return
- **WHEN** the host closes the game without leaving the room and does not come back
- **THEN** the guest is told that the host did not return and may stay at the table or go back to the menu

### Requirement: An answer belongs to one question
Every question to another player SHALL have its own identity. An answer, a cancellation and a time limit SHALL act on
that question only, and the first answer SHALL count.

#### Scenario: Yes to an old proposal
- **WHEN** a proposal for rules automation has run out, a second one is open, and the yes to the first one arrives
- **THEN** the second one is still open

### Requirement: A question without an answer ends by itself
A question of play SHALL be answered by the automatic choice after 120 seconds, and a proposal of rules automation by
No after 30 seconds. The card SHALL then close, both battle logs SHALL name the choice for a question of play, and a
later answer SHALL do nothing.

#### Scenario: A guest who never answers
- **WHEN** a guest leaves a wound question open for 120 seconds
- **THEN** the automatic choice places the wounds, the card closes, and a click on the old card's models selects them again

#### Scenario: The card of a question that is over
- **WHEN** the automatic choice was made while a guest was away, and the guest returns with the card still on the screen
- **THEN** the card closes, and the guest's log says what was chosen

### Requirement: A question ends with the activation it belongs to
When the connection of the guest whose activation asked a question is lost, or the table number rises, the question
SHALL close at the asked player at once, and an answer given to it SHALL do nothing.

#### Scenario: The attacker is gone
- **WHEN** a guest's attack asks the host to place wounds and the guest's connection is lost before the host has answered
- **THEN** the host's card closes, no wound of that question is placed, and the host sees whom the table waits for

### Requirement: A lost connection leaves no half placement
When a player's connection is lost during a drag, the host SHALL put the dragged models back to where the drag began.
During Re-Deployment the host SHALL put a unit whose Ready was not recorded back to its old place, and the allowance
SHALL be unspent.

#### Scenario: Lost during a drag
- **WHEN** a guest drags a model 3 inches and loses the connection before releasing it
- **THEN** both screens show the model where the drag began, and the unit has its full distance

#### Scenario: Lost during Re-Deployment
- **WHEN** a guest re-deploys a unit and loses the connection before pressing Ready
- **THEN** the unit stands at its old place and the guest may still re-deploy it

### Requirement: No save holds half a step
A save of an online game SHALL hold the game either as it was when the open activation began, or with that activation
over.

#### Scenario: Saving during an attack
- **WHEN** the host saves while an attack is being resolved and loads that file later
- **THEN** the loaded game shows the attack either not begun or ended with everything that had landed, never a part that can be made again
