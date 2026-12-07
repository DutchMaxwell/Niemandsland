# Proposal

## Why

The melee of a charge is still resolved twice over in the code base: the rules core can resolve a whole charge (the
charge move, the snap, the pile-in, Impact, Counter, the strikes, the melee result, the loser's morale, the
consolidation and the charger's Hit & Run step), but the AI charge door is off by default, refuses almost every unit
(an allow slice with no groups, a 10-model size cap, every Dangerous test, cast and beat), and the table's own GDScript
melee (`_run_ai_melee`, `_run_human_melee` and about seventy helpers in `main.gd`) decides every real game. One rules
core means the core decides every charge at every seat that automates rules, and the table only throws the dice the core
asks for, asks the owner what the core offers, and shows the result.

## What Changes

- Every AI charge at every AI seat (solo, both-AI, an online room's AI seat) is resolved by the rules core, without a
  switch. The table pays the activation's start, its Dangerous test, its casts and its pre-attack beats as before; the
  door then captures the board with the charger back on its route starts and tells the core what was paid, including the
  wounds that part dealt (`paid.pre_melee`, the rules 3.6 melee tally). A charge the core cannot take (a target without
  a statline) is held with one battle-log line; no table melee runs.
- The core says every rule it applies in a melee in the battle log (the to-hit penalty of the Stealth and Evasive
  families by name, Precise, Unpredictable Fighter, Ravage, Armor, Unstoppable, Strafing weapons, the Warding gate under
  the name the unit carries, a spent Limited weapon).
- The charging AI declines its optional Teleport beat (the core's charge starts from the route starts).
- Later tasks: every human charge (M2), the deletion of the table melee helpers (M3), the charged defender's Hit & Run
  step behind rules epoch 115 (M4).

## Impact

- `scripts/solo/core_activation.gd`, `scripts/main.gd`, `core/nml-core` (activation input, melee lines), the two
  bindings; the AI melee runner, the melee shadow and the melee door slice files are deleted.
- No rules epoch: the door input changes no recorded game, the new lines change no die.
