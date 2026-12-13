# Solo reserves respect newly placed models

## Why

After a human places a reserve in solo play, the next computer arrival still sees the enemy distances from before
the placement and one disc at the unit centre. In a seven-model line the computer can overlap an end base by
16.97 mm. The centre also misses the distance that each new model requires.

## What Changes

From rules epoch 142, check the next computer landing against the current bases and enemy distances after each
human placement. Preserve earlier replays. Leave arrival opportunities, passes, dice, human placement warnings,
hotseat and online turns unchanged.

## Capabilities

### Modified Capabilities

- `rules/table-rules` covers the first computer landing after a human reserve placement.

## Impact

The solo table supplies the current positions to the existing rules core search. A unit may land elsewhere or
stay in reserve. The rules core and recorder advance together after epoch 141.
