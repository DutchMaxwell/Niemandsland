# Proposal

## Why

Three rule corrections were built on main behind the placeholder epoch 113 and wait for one epoch bump: a deployed unit
could stand partly outside the zone it was checked against, and a charging unit often stopped short of its target or
ended a model slightly inside an enemy base. Recorded games keep their own epoch, so each correction lands at once for
new games and never changes a recorded one.

## What Changes

- A deployed or redeployed loose unit stands on the formation that was checked against its deployment zone.
- Every charging model closes in on the target as far as its charge allows, and the target piles in up to 3", each model
  on its own route and keeping coherency.
- No charging model ends inside an enemy base.
- `CURRENT_RULES_EPOCH` becomes 113; recorded goldens change their epoch stamp, and each other change is explained in the
  bump pull request as a layout or a charge change.

Out of scope: the arrival of reserve (Ambush) units on the checked formation, and the skirmish aura rows still waiting
for their granted rule; both go to the next rules epoch.

## Capabilities

### New Capabilities
- `rules/table-rules`: the rule corrections a player can observe at the table, one requirement per correction.

### Modified Capabilities

## Impact

The rules core (deployment, charge moves), the table's deployment step, the recorder's epoch stamp and the recorded
goldens. Old replays keep their epoch and replay unchanged.
