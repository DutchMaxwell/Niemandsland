## ADDED Requirements

### Requirement: A beat the rules core resolved is not repeated at the table
When the rules core resolves a human unit's activation (its End or its shot), the Mend and the Breath Attack the core
resolves in that activation SHALL happen once: the table SHALL NOT roll or apply them again when the unit counts as
activated, at a solo, hotseat or online table, also when that activation ends the round.

#### Scenario: A Mend bearer ends its activation
- **WHEN** a human Mend bearer beside a Tough model with five wounds lost starts its activation and ends it through the rules core
- **THEN** one Mend die is thrown and the battle log has one "Mend:" line

#### Scenario: A Mend bearer's activation ends the round
- **WHEN** a hotseat human Mend bearer is the last unspent unit of the round and ends its activation or fires through the rules core
- **THEN** the round ends and the battle log has one "Mend:" line

#### Scenario: A Breath Attack bearer fires
- **WHEN** a human Breath Attack bearer 4" from an enemy starts its activation and fires through the rules core
- **THEN** the breath trigger die is thrown once

### Requirement: A beat the rules core did not resolve stays at the table
When the rules core does not take the activation's resolving call (a free roll, an End the core refuses, a refusal), the
table SHALL resolve the unit's beats as before.

#### Scenario: An End the core does not take
- **WHEN** a human Mend bearer ends its activation with the Charge selector, which the core's End does not take
- **THEN** the table's Mend heals once and says so in the battle log

### Requirement: The Surprise Attack burst fires at the activation start in the rules core
When the rules core takes an AI unit's activation, the unit's Surprise Attack burst SHALL be fired by the core's call at
the activation start, from where the models stood before they moved, once: the table SHALL NOT fire it too. When the
core does not take the activation (a charge, a refused call), the table SHALL fire it once, also measured from where the
models stood before they moved.

#### Scenario: A bearer that moves into range
- **WHEN** an AI Surprise Attack bearer starts its first activation more than 6" from every enemy and advances to within 6" of one
- **THEN** no burst die is thrown and the bearer's once-per-game Surprise Attack is spent

#### Scenario: A bearer that moves out of range
- **WHEN** an AI Surprise Attack bearer starts its first activation within 6" of an enemy and advances away beyond 6"
- **THEN** the burst dice are thrown once and the battle log has one "Surprise Attack:" line

#### Scenario: The burst destroys the planned target
- **WHEN** the burst destroys the unit the AI planned to shoot
- **THEN** no volley die is thrown and the activation ends normally

#### Scenario: The burst wounds a human player's unit
- **WHEN** the core's burst wounds a human player's unit whose wound allocation matters (a Tough model or mixed loadouts)
- **THEN** that player is asked to allocate the wounds, as the table's burst asked, and the clicked models take them

### Requirement: Pre-attack beat buff records ride the activation delta to the table
When the rules core places pre-attack buff or debuff records (Utility Buff family and Precision Target) during an
activation and leaves them standing at activation end, the activation delta SHALL carry those unspent records in
`beat_buffs_left`, and the door SHALL land them by count difference through the shared table record writer so that a
table-skipped beat lands an identical record and a table-paid beat does not double-land.

#### Scenario: A Utility Buff record stands after the activation
- **WHEN** an AI bearer of Courage Buff, Defense Buff, Precision Debuff, or Speed Debuff resolves its activation through the rules core with the table beat skipped
- **THEN** `beat_buffs_left` carries the placed record and the table holds the exact same record signature (and Slow grant for Speed Debuff) as the table beat on the same seed

#### Scenario: A once beat buff is spent in the same activation
- **WHEN** a bearer places a once Utility Buff on itself and spends it in its own attack in the same activation
- **THEN** `beat_buffs_left` does not report the spent record

### Requirement: The AI intent carries the Teleport or Ethereal destination to the rules core
When the AI planner selects a Teleport or Ethereal reposition destination and hands the beat to the rules core, the
activation intent SHALL carry the destination centroid `[x, z]`, the rules core SHALL reposition the unit chain rigidly
(or refuse an impassable building and emit the refusal line), emit the reposition line and step landings, report
`teleport_used` on the activating unit's delta, and the door SHALL land the table's teleport stamps through the shared
writer. Malformed or non-finite teleport inputs SHALL be refused.

#### Scenario: An AI Teleport or Ethereal unit repositions through the rules core
- **WHEN** an AI Teleport (Advance) or Ethereal (Hold/Advance) unit hands its planned destination in `intent.teleport` to the rules core
- **THEN** end model positions match the table beat within 0.01", the reposition battle-log line matches, the table stamps match, and the recorded act snapshot is byte-equal

#### Scenario: A building blocks the Teleport landing or the input is malformed
- **WHEN** the requested teleport centroid lands a model on an impassable building, or `intent.teleport` is non-finite or malformed
- **THEN** a building landing is refused with positions unchanged and the refusal line emitted, and a malformed or non-finite `intent.teleport` is refused at the intent index
