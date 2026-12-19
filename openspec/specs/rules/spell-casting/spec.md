# rules/spell-casting Specification

## Purpose

How the rules core resolves AI and player spell casts (cast rolls, boosts, interference from every opposing human seat,
conduits and effects) on every automated seat, holding unresolvable casts without blocking unrelated volleys.

## Requirements

### Requirement: Every AI cast is resolved by the rules core
When an AI unit casts at a seat that automates rules (solo, both-AI, an online AI seat), the rules core SHALL resolve
each planned cast (the cast die, boost and interference, the conduit and the effect), whether the core resolves the
rest of the activation or the table does. A cast the core refuses before any die is held (see below).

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
- **THEN** the cast is held and the rules core throws the volley's hit dice

### Requirement: Every human foe may interfere with an open AI cast
When an AI cast is open to interference and more than one human side holds tokens within reach, each human side
SHALL be asked once, at its owner's machine, how many tokens it spends.

#### Scenario: Two human foe slots online
- **WHEN** an AI caster casts at an online table with two human sides that each hold a token within 18"
- **THEN** each side is asked once and the cast target counts both answers

### Requirement: An AI cast the core refuses is held
When the rules core refuses an AI cast before any die, the table SHALL NOT cast it: the cast is held with one battle-log
line naming the core's reason, and the tokens the planner spent stay spent.

#### Scenario: A spell the core's book does not hold
- **WHEN** an AI caster plans a spell the rules core cannot resolve
- **THEN** no cast die is thrown, one line says the cast is held and why, and the caster's tokens stay as the planner left them

### Requirement: Every player's cast is resolved by the rules core
When a player's unit casts at a seat that automates rules (against the AI, hotseat on Automatic, online on Automatic), the
rules core SHALL resolve the cast (the cast die, boost, interference, the conduit and the effect) on the activation's board
and pay every token once. The spell SHALL be measured from where the caster stands when it casts; the activation's later
action SHALL still see the whole move. A shot after the cast SHALL be resolved by the rules core.

#### Scenario: A caster that moved before it casts
- **WHEN** a player's caster rushes, then casts, then tries to shoot
- **THEN** the spell is measured from the spot it rushed to, and the shot is refused because the unit rushed

#### Scenario: A cast the core cannot resolve
- **WHEN** a player casts a spell the rules core refuses
- **THEN** no die is thrown, the reason is shown, no token is spent and the activation can still be cancelled

#### Scenario: An opposing player interferes
- **WHEN** a player casts at a hotseat table and the opposing player holds a token within 18"
- **THEN** the rules core asks the opposing player how many tokens to spend and spends them once
