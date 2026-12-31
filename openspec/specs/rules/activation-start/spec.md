# rules/activation-start Specification

## Purpose

How activation-start rules such as Reanimation and Surprise Attack resolve through the rules core on every automated
seat (solo, hotseat, online and AI), including owner allocation and when activation Cancel closes.

## Requirements

### Requirement: The rules core resolves Reanimation at every automated seat
At every seat that automates rules (solo, hotseat, online, both-AI, batch), the rules core SHALL decide a unit's
Reanimation: the dice, the successes, the wounds healed, the casualties brought back and their spots. The table SHALL
only throw the dice the core asks for, on the tray of the machine that activates the unit, and the battle log SHALL name
Reanimation whenever it was applied.

#### Scenario: An AI unit with casualties activates
- **WHEN** an AI unit with Reanimation and four casualties starts its activation
- **THEN** one Reanimation roll of four dice at 5+ is thrown on the tray, the models the core brings back stand on legal spots, and the battle log names Reanimation

### Requirement: A free table rolls no Reanimation
A free table (Manual, no AI seat) SHALL throw no Reanimation dice and restore nothing by itself, as today.

#### Scenario: A free table
- **WHEN** a unit with Reanimation and casualties activates on a Manual table without an AI seat
- **THEN** no Reanimation dice are thrown for it and nothing is restored automatically

### Requirement: Reanimation fires once per unit per round, at the first activation start
A unit's Reanimation SHALL be resolved once per round, at the unit's first activation start that is not cancelled, even
when nothing was missing at that moment; a later door of the same activation SHALL NOT roll it again. A Shaken unit
SHALL roll nothing and the battle log SHALL say that it does not reanimate because it is Shaken.

#### Scenario: Hurt after the start
- **WHEN** a unit with Reanimation starts its activation at full strength and loses a model to Dangerous terrain on its move
- **THEN** no Reanimation dice are thrown at its attack in that activation

#### Scenario: A Shaken unit
- **WHEN** a Shaken unit with Reanimation starts its activation, with or without casualties
- **THEN** no dice are thrown and the battle log reads that the unit does not reanimate because it is Shaken

#### Scenario: Cancelled at full strength
- **WHEN** a player presses Activate on a unit with Reanimation at full strength, cancels, the unit loses a model to enemy fire, and the player presses Activate on it again in the same round
- **THEN** exactly one Reanimation roll is thrown, at the second Activate

### Requirement: Surprise Attack fires once, before the unit's first attack
For every unit whose activation the rules core resolves, Surprise Attack SHALL fire once per game, at the unit's first
activation, before its attack, and never twice. The rules core's Reanimation start input SHALL NOT resolve Surprise
Attack. A unit that a door leaves to the table for another rule is not covered: a hotseat or online room without an AI
seat throws it no burst, today and after this change, until the pre-attack-beats change.

#### Scenario: A unit with both rules
- **WHEN** a unit with Reanimation and Surprise Attack starts its first activation and then shoots
- **THEN** the battle log shows one Reanimation roll and one Surprise Attack burst, the burst before the volley, and neither again in that activation

#### Scenario: A human bearer at a solo or hotseat table
- **WHEN** a player activates a unit with Surprise Attack, with or without Reanimation, that the rules core resolves, for the first time at a solo or hotseat table and fires
- **THEN** one Surprise Attack burst is thrown, before its volley, and none at its later activations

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

### Requirement: A human unit reanimates when it is activated
At a human seat with the rules core, the start SHALL run when the owner presses Activate and the core accepts it,
before the unit moves, so models restored there move with the unit; Spawn SHALL resolve before it, at the same press. An
Activate the core refuses SHALL run neither. The rules core SHALL then resolve the unit's volley, with dice for its
living models, instead of leaving the shot to the players' own dice.

#### Scenario: A human Reanimation shooter
- **WHEN** a player presses Activate on a unit with Reanimation and casualties and later fires
- **THEN** the Reanimation roll is thrown once, at Activate, Cancel is gone, no Reanimation dice are thrown at Fire, and the core resolves the volley with the restored models among the shooters

#### Scenario: A unit with Spawn and Reanimation
- **WHEN** a player presses Activate on a unit with Spawn, Reanimation and casualties
- **THEN** Spawn resolves first and then the one Reanimation roll, both at Activate, before the unit moves, and once Spawn has placed a unit the activation no longer offers Cancel

#### Scenario: Activate while another unit's activation is open
- **WHEN** a player presses Activate on a unit with Spawn and Reanimation while another unit's activation is open
- **THEN** the core refuses the Activate and neither Spawn nor Reanimation resolves

### Requirement: Cancel closes once Spawn or the start has acted
Once Spawn has placed a unit, or the start has rolled a die or placed a model, the activation SHALL no longer offer
Cancel. A Cancel before that SHALL leave the unit as if it had not been activated in the round.

#### Scenario: Spawn placed a unit at full strength
- **WHEN** a player presses Activate on a unit with Spawn and Reanimation at full strength and Spawn places a unit
- **THEN** no Reanimation dice are thrown and the activation no longer offers Cancel

### Requirement: A rolled activation move counts on a Hold
From rules epoch 250, a unit with Bounding, Nimble, Rapid Blink, Wave-Step or Wolfborn SHALL keep a Hold when it was
declared to Advance or Rush and no model walked further than the inches rolled at its activation, for a player and for
the computer. The unit SHALL have moved this round, also when it ends where it started. The battle log SHALL name the
rule.

#### Scenario: A step inside the roll keeps the Hold
- **WHEN** a unit with an Indirect weapon behind a wall rolls 2 inches and walks 2 inches
- **THEN** it counts as a Hold: it can still fire past the wall as a holding unit, and it has moved this round

#### Scenario: A block that turns and steps
- **WHEN** a Regiments block with Bounding turns on the spot and walks 1 inch on a roll of 2
- **THEN** it counts as a Hold and has moved this round, also when the turn is past 90 degrees

### Requirement: How a rolled activation move is measured
The distance SHALL be the walked path, climbs and paid drops included, not the straight line, and up to 0.1 inches over
the roll still counts as inside it. A walk past the roll SHALL be the declared move, also when it ends where it started.
A Shaken unit SHALL get no roll, and a unit SHALL roll at most once per name and activation. With Enforce
Movement Limit off the table does not judge the way and takes the end place.

#### Scenario: A step past the roll is an Advance
- **WHEN** the same unit rolls 2 inches and walks 2.5 inches
- **THEN** it counts as an Advance and gets no benefit of a Hold

#### Scenario: There and back costs the path
- **WHEN** a unit rolls 2 inches and its models walk 1.5 inches out and 1.5 inches back
- **THEN** it counts as the declared Advance or Rush, although they stand where they started

#### Scenario: There and back inside the roll
- **WHEN** a unit rolls 2 inches and its models walk 0.8 inches out and 0.8 inches back
- **THEN** it counts as a Hold and has moved this round

#### Scenario: A Shaken unit
- **WHEN** a Shaken unit with one of these rules is activated
- **THEN** no dice are thrown for it and it stays idle

### Requirement: A turn on the spot stays a Hold after a loss
From the block-movement epoch, a Regiments block that only turned on the spot SHALL stay a Hold when a test takes its
last squad model before it attacks, and the joined Hero who is left SHALL not count as moved.

#### Scenario: A loss after the turn
- **WHEN** a Regiments block turns on the spot and a Dangerous Terrain test takes its last squad model before it attacks
- **THEN** the Hero who is left has held and has not moved this round

### Requirement: A drag starts the activation of a unit that may start
At a human seat with the rules core, dragging a unit whose activation may start SHALL start it, and a start by drag SHALL
be the same start as pressing Activate: everything this specification says for Activate holds for it. The start SHALL run
only after the held pointer has carried 0.5" over the table, with every figure still at its place, and the drag SHALL then
move the figures from that place. A drag SHALL start nothing whenever Activate would be refused.

#### Scenario: A drag of a unit that has not started
- **WHEN** a player drags their unit, on turn, not yet activated, while no other activation is open
- **THEN** the activation starts, the battle log says the unit begins its activation, and the unit moves within its move limits

#### Scenario: A click
- **WHEN** a player clicks the unit, or lets go before the pointer has carried 0.5" over the table
- **THEN** nothing starts and no figure moves

#### Scenario: Esc or a right click before the start
- **WHEN** a player presses on the unit and presses Esc or the right mouse button before the pointer has carried 0.5"
- **THEN** nothing starts and no figure moves

#### Scenario: The drag ends or waits before the start
- **WHEN** before the pointer has carried 0.5" the button turns out to be let go, the selection changes (a deselect or a lock), or the press missed the table or took in another player's unit
- **THEN** nothing starts; while a text field has the keyboard, the drag waits

#### Scenario: A start is not allowed
- **WHEN** a player drags a unit while another unit's activation is open, or a unit that is off turn, in reserve or already activated
- **THEN** nothing starts and the table gives the same refusal as before

#### Scenario: A joined Hero is grabbed
- **WHEN** a player drags the joined Hero of a unit that has not started
- **THEN** that unit's activation starts, as it does with Activate, and the Hero follows the pointer

#### Scenario: A Regiments block is dragged by its tray
- **WHEN** a player drags the tray of a Regiments unit that may start
- **THEN** its activation starts and the block moves

#### Scenario: Two units are dragged together
- **WHEN** a player selects two units that have not started and drags them together
- **THEN** neither starts, neither moves and the table says to activate first

#### Scenario: A start that asks or waits
- **WHEN** the start asks the player a question, or waits for the host of an online game
- **THEN** no figure is lifted, and once the activation is open the player drags again

#### Scenario: A table without rules automation
- **WHEN** a player drags a unit on a table where the players resolve the rules themselves
- **THEN** the unit moves as before and no activation starts
