# rules/melee Specification

## Purpose

How the rules core resolves charges and melee combat on every automated seat, preserving pre-melee costs and wounds,
holding unresolvable charges with a battle-log reason and naming every applied special rule in the battle log.

## Requirements

### Requirement: The rules core resolves every AI charge
At every AI seat (solo, both-AI, an online room's AI seat), the rules core SHALL resolve the AI's charge: the charge
move, the snap, the pile-in, Impact, Counter, the strikes, the melee result, the loser's morale, the consolidation and
the charger's Hit & Run step. The table SHALL only throw the dice the core asks for and ask a human defender's owner the
strike-back choice the core offers. No switch turns this off.

#### Scenario: A solo AI charge
- **WHEN** an AI unit charges a human unit in a solo game
- **THEN** the rules core resolves the melee and the human player is asked once whether the defender strikes back

#### Scenario: An AI charge at an online room's remote defender
- **WHEN** an AI seat charges a unit owned by a remote player in an online room
- **THEN** the strike-back choice is asked of that player's machine exactly once

### Requirement: What the table paid before the charge counts once
The Dangerous test, the casts and the pre-attack beats of a charging AI activation SHALL each be rolled exactly once,
and the wounds they dealt to the charger and to its target SHALL count in the rules 3.6 melee result.

#### Scenario: A charger hurt by Dangerous terrain
- **WHEN** an AI unit loses two wounds to Dangerous terrain on its charge move and then fights
- **THEN** the Dangerous dice are rolled once and the melee result counts the two wounds as taken by the charger

### Requirement: A charge the core cannot resolve is held
An AI charge the rules core cannot resolve SHALL be held: no table melee runs, no die is thrown for it, and the battle
log SHALL say that the unit holds its charge and why.

#### Scenario: A target without a statline
- **WHEN** an AI unit charges a unit from a hand-written save with no Quality or Defense
- **THEN** no melee dice are thrown and the battle log reads that the charger holds its charge

### Requirement: Every rule the core applies in a melee is named
The battle log SHALL name every rule the rules core applies in a melee, including the defender's to-hit penalty
(the Stealth and Evasive families by the name the unit carries), Precise, Unpredictable Fighter, Ravage, Armor,
Unstoppable, a Strafing weapon that does not strike, the Warding gate and a spent Limited weapon.

#### Scenario: A charge at an Evasive unit
- **WHEN** an AI unit charges a unit with Evasive
- **THEN** the battle log names Evasive in the to-hit line of the strikes
