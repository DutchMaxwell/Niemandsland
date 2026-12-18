# A town square without a fixed centre fountain

## Why

Every ruin-town board (Age of Fantasy: Skirmish, Grimdark Future: Firefight) has the same fountain in the exact middle
of the market square. Players notice it on every board, and the middle of the board is where objectives most often
sit, so a solid piece there gets in the way of the mission.

## What Changes

- The market square keeps its four middle cells free: no landmark stands on them.
- Each town board picks its square landmark from its seed: a fountain, a statue plinth, a collapsed monument or none.
  The pick stands off the middle of the square, as a half-turn pair (one in each half), so neither side gets the
  better one.
- The collapsed monument is a new solid landmark kind (the same terrain class as the fountain); it is drawn from the
  existing town kit modules (a plinth with a broken stump and fallen masonry), so no new asset is downloaded.
- The board generator moves to version 2. A board code of version 1 (`RT-1-<seed>`, `TW-1-<seed>`) still lays the
  board it always laid, byte for byte; a new board gets version 2.

Out of scope: rules, terrain classes and line of sight beyond the new kind's class; the other landmark pairs; the
Tiefwerk board (its version-2 board is its version-1 board); missions and objective placement; new modules.

## Capabilities

### New Capabilities
- `boardgen/board-generator`: the market square's landmark and the board versions a code can name.

### Modified Capabilities

## Impact

The board generator in the rules core (landmark stage, versioned entry), the Godot binding (a version argument), the
table's board codes and laying (`GeneratedBoard`, the release door), the town dressing and greybox of the new kind,
the generator's tests and goldens. Saves already carry their board's layout and are unaffected.
