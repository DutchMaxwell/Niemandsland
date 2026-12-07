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
When the AI planner selects a Teleport or Ethereal landing centroid and hands the beat to the rules core, the activation
intent SHALL carry `[x, z]`, the core SHALL reposition the unit chain rigidly (or refuse an impassable building), emit
the reposition line and step landings, and set `teleport_used` on the unit's delta so the door lands the table stamps.
Malformed or non-finite teleport inputs SHALL be refused.

#### Scenario: An AI Teleport or Ethereal unit repositions through the rules core
- **WHEN** an AI Teleport (Advance) or Ethereal (Hold/Advance) unit hands its planned destination in `intent.teleport` to the rules core
- **THEN** end model positions match the table beat within 0.01", the reposition battle-log line matches, the table stamps match, and the recorded act snapshot is byte-equal

#### Scenario: A building blocks the Teleport landing or the input is malformed
- **WHEN** the requested teleport centroid lands a model on an impassable building, or `intent.teleport` is non-finite or malformed
- **THEN** a building landing is refused with positions unchanged and the refusal line emitted, and a malformed or non-finite `intent.teleport` is refused at the intent index

### Requirement: Every pre-attack beat of a taken AI activation runs solely in the rules core
When the rules core takes an AI activation, the AI body's beats guard SHALL hold every pre-attack beat for the core's
single activation call without running any table beat (`table_beats == 0`). Only if the core call is not made or is
refused before any die SHALL the table pay the held block in table order and count it under `table_beats`.

#### Scenario: Taken AI activations resolve pre-attack beats in the rules core with zero table beats
- **WHEN** an AI bearer of Courage Buff, Furious Buff, Piercing Tag, Piercing Spotter, Teleport, or Re-Position Artillery resolves a taken activation through the AI body
- **THEN** `table_beats` is `0`, any beat die rolls once, the rule is named once in the battle log, and end state (including landed records, markers, latches, and repositioned artillery positions) matches door-off parity

#### Scenario: A refused activation pays the held beats on the table once
- **WHEN** a taken AI beat bearer's core call is refused before any die (for example against a slice-denied target state)
- **THEN** `_solo_pay_dangerous` pays the held pre-attack beats in table order once and counts `table_beats == 1`

### Requirement: The AI door takes every Rush and every beat-bearing caster
The AI door SHALL accept every Rush activation (not only move-through bearers or casters), and SHALL accept casting
activations whose unit chain carries a pre-attack beat or Surprise Attack without refusing them for `beat_primitive`.

#### Scenario: A plain Rush bearer resolves its beat or Dangerous terrain in the rules core
- **WHEN** an AI unit performs a plain Rush carrying Mend or crossing Dangerous terrain
- **THEN** the AI door takes the Rush (`ai_runs == 1`), `table_beats` is `0`, the Mend or Dangerous dice roll once, and the end state matches door-off parity

#### Scenario: A casting unit carrying a pre-attack beat or Surprise Attack runs in core order
- **WHEN** an AI caster carrying Mend or Surprise Attack casts with the cast door enabled
- **THEN** `takes_ai_activation` returns `true`, `cast_not_asked` records no `beat_primitive`, and the core's single call resolves Surprise Attack (at activation start), casts, and Mend in core order

### Requirement: A pre-attack beat's wounds on a human unit are placed by its owner through the rules core
When the rules core lands the wounds of Surprise Attack, Breath Attack, Crossing Attack or Storm Attack on a human-owned unit
whose allocation has a real choice (two or more models with a Tough model or mixed loadouts), it SHALL ask that unit's owner
(`wound_alloc:<bearer>:<target>:surprise | breath | crossing | storm:<k>`); an AI-owned unit's wounds land by the core's order.

#### Scenario: A human unit takes Breath or Storm wounds from an AI bearer
- **WHEN** an AI Breath Attack or Storm Attack bearer's taken activation wounds a human unit of Tough(3) models
- **THEN** the owner is asked once per landing and the clicked models take the wounds

### Requirement: The rules core names the Utility Buff family in the table's words
On a taken activation the rules core SHALL say each Utility Buff placement's record line (`<rule> on <unit> is ACTIVE: ...`) and
pick line (`<rule>: <bearer> → <unit> (<effects>, once)`) so the battle log equals the table's.

#### Scenario: A Courage Buff bearer's taken activation
- **WHEN** the core resolves the beat
- **THEN** the battle log holds the record and pick lines once each, equal to a door-off run
