## ADDED Requirements

### Requirement: Every AI cast is resolved by the rules core
When an AI unit casts at a seat that automates rules (solo, both-AI, an online AI seat), the rules core SHALL resolve
each planned cast (the cast die, boost and interference, the conduit and the effect), whether the core resolves the
rest of the activation or the table does. The table SHALL resolve an AI cast only when the core refuses it before any
die.

#### Scenario: A charging caster
- **WHEN** an AI caster charges and casts before its charge
- **THEN** the rules core throws the cast die and lands the effect, and the table fights the charge after it

#### Scenario: A caster that carries a pre-attack beat
- **WHEN** an AI caster whose unit carries a Utility Buff casts before its attack
- **THEN** the rules core resolves the cast and the table resolves the beat after it

#### Scenario: Each token is paid once
- **WHEN** the planner paid a cast's threshold and boost before the activation and the rules core resolves the cast
- **THEN** the caster and each booster hold the tokens they held after the planner's spend

### Requirement: A refused cast probe does not hold the volley
When the rules core refuses an AI activation's casts before any die, the table SHALL pay the activation's pre-volley
part and the rules core SHALL still resolve the volley from the board after it.

#### Scenario: A caster with a rifle and a spell the core refuses
- **WHEN** an AI caster with a rifle plans a cast the core refuses and shoots an enemy in range
- **THEN** the table resolves the cast and the rules core throws the volley's hit dice

### Requirement: Every human foe may interfere with an open AI cast
When an AI cast is open to interference and more than one human side holds tokens within reach, each human side
SHALL be asked once, at its owner's machine, how many tokens it spends.

#### Scenario: Two human foe slots online
- **WHEN** an AI caster casts at an online table with two human sides that each hold a token within 18"
- **THEN** each side is asked once and the cast target counts both answers
