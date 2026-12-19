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

### Requirement: The owner spends the successes at a solo or hotseat table
At a solo or hotseat table, when the choice can matter (two or more candidates and fewer successes than they can take),
the player who owns the unit SHALL be asked through the rules core which wounds to heal and which casualties to bring
back, by clicking the offered rings; a right-click SHALL leave the rest to the core's automatic pick. AI units, both-AI
and batch runs and online rooms SHALL NOT ask anybody; the core's automatic pick spends the successes.

#### Scenario: A human allocates at a hotseat table
- **WHEN** the second seat's unit with Reanimation rolls two successes and has three candidates
- **THEN** that seat's player is asked, only the offered rings can be clicked, and a right-click spends what is left automatically

#### Scenario: An online room
- **WHEN** a unit with Reanimation rolls successes in an online room
- **THEN** nobody is asked, the core's automatic pick restores the models, and both machines show them at the same spots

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
