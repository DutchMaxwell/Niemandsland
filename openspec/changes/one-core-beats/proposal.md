# Proposal

## Why

The pre-attack beats (Surprise Attack, Mend, Breath Attack, the Utility Buff family with Precision Tag / Target /
Spotter and Re-Position Artillery, Mind Control, Fatigue Debuff, Piercing Tag, Reckless Piercing, Storm Attack,
Teleport, Strafing, Crossing Attack) are resolved by the rules core in every activation it takes, but the table still
resolves them too, in GDScript (`scripts/main.gd`, census group `beats`). Where both run, a beat happens twice: a human
Mend bearer whose End or shot the core resolved healed again at the table, and a Breath Attack bearer breathed again.
One rules core means the core decides every beat at every seat that automates rules, and the table only throws the dice
the core asks for, asks the owner what the core offers, and shows the result.

## What Changes

- A human activation the core resolved (its End or its shot answered `done`) does not run Mend and Breath Attack again
  at the table; these two are the behaviour change. The same gate covers Storm Attack, Surprise Attack and Reckless
  Piercing as forward guards only: today the core lands the Storm and Surprise latches before the table looks, so the
  table already skips them, and the human slice refuses a Reckless Piercing bearer (deny group `pre_attack_beat_twice`),
  so the core never resolves its activation; that guard becomes live with the deny-lift (8.1). A core call that was not
  taken (a free roll, a refused End, a refusal) leaves the table beats as they are.
- The records the core's beats place (the Utility Buff family) reach the table through the activation's result, and the
  AI's Teleport destination reaches the core with the AI's intent, so the AI body can leave every beat to the core.
- Surprise Attack fires inside the core's call; the owner picks the Precision Tag and Precision Spotter targets through
  the core's choice; the deny group `pre_attack_beat_twice` is lifted.
- A beat the core does not resolve is held (AI) or named for the players to resolve by hand (human).
- The GDScript beat functions are deleted, family by family; the census group `beats` reaches 0.

Out of scope: the AI's own decisions (whom to Teleport where), which stay with the planner census; Utility Buff and the
Precision Tag pick at the human attack doors until their own tasks.

## Capabilities

### New Capabilities
- `rules/pre-attack-beats`: each pre-attack beat happens once per activation, decided by the rules core.

### Modified Capabilities

## Impact

`scripts/main.gd` (the AI activation body, its refusal pay, the human activation door, the attack doors, the radial Spot
entry, the beat functions), `scripts/solo/core_activation.gd`, the deny slice, the rules core's activation input and
result (door-only fields, no rules epoch), the census and the deletion-blocker rows.
