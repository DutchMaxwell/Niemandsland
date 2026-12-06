# Proposal

## Why

Rule corrections built behind the placeholder epoch 114, and the ones still to build for it, wait for one epoch bump. A
headless game never offered the Delayed Action pass step that the table offers; a restored model was refused a spot
that the book allows; three skirmish auras grant a rule that the core does not yet play; and a unit arriving from
Ambush still lands on the old fixed grid instead of the formation that was checked. Recorded games keep their epoch, so
each correction applies to new games and never changes a recorded one.

## What Changes

- A side may take the Delayed Action pass step in the core's own game loop, as at the table.
- A restored model's spot needs coherency by plain distance only, past a wall or a level step too.
- Ravage(+1) (Wormhole Daemons of Plague, Rift Daemons of Plague) and Increased Shooting Range (Elven Jesters) are
  played as rules in Grimdark Future: Firefight and Age of Fantasy: Skirmish, and so are the auras that grant them.
- A unit arriving from reserve (Ambush) stands on the formation that was checked for its arrival spot, in the core and
  at the table.
- `CURRENT_RULES_EPOCH` becomes 114.

Out of scope: the encoder vocabulary (a report concern, not a rule).

## Capabilities

### New Capabilities

### Modified Capabilities
- `rules/table-rules`: four more corrections a player can observe at the table.

## Impact

The rules core (turn alternation, reanimation, skirmish rule rows, reserve arrival), the table's reserve arrival, the
recorder's epoch stamp and the recorded goldens. Old replays keep their epoch and replay unchanged.
