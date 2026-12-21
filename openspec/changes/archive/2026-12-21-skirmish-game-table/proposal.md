# Proposal

## Why

The maintainer's play-test of the small-system boards (Grimdark Future: Firefight, Age of Fantasy: Skirmish) found
their surroundings unconvincing: the undercity hall and the town square at High and Ultra, the town's plank plane and
the open sky or star void round the boards at Medium and Low. The wish is a calmer picture: the board lies on a large
game table, the table is made of the system's material, and beyond the table everything fades into infinite dark. The
board becomes the one lit object in the frame, the way the start menu's backdrop shows the whole board as a lit object
on a table.

## What Changes

- A Firefight Tiefwerk board and a Skirmish ruin town lie on a **game table**: a large table top round the board's own
  table, worn rusty metal plates for Firefight, weathered wood planks for Skirmish, at real scale.
- The game table is fully textured near the board and fades into black further out; beyond it the frame is black: no
  horizon, sky, stars, floor, biome world, backdrop or room. The table's own edge is never seen.
- The board keeps its own light look; the game table is lit by the board's light and takes the models' shadows.
- One look at every preset (Low to Ultra) and on both renderers; only texture detail follows the preset.
- The table's textures are CC0 texture sets delivered and cached like the board kits; while they are not cached the
  table shows a flat tone of the set's mean colour with the same fade.
- **BREAKING (look):** the undercity hall, the town square, their plinth, 60 m floor and backdrop rings and the town's
  plank surround plane are removed.
- **Supersedes** the open change `small-tables-in-venues`: its venues (foundry vault, watchman's inn) stay behind their
  switch and are removed with the hall and the square; that change is dropped (its folder deleted, not archived).

Out of scope: rules, colliders, saves and network messages (display only); the full-size Grimdark Future and Age of
Fantasy battle tables and their biome worlds, which stay unchanged; the board's own look (terrain, light, fog, mood);
the army trays; a player choice of table material.

## Capabilities

### New Capabilities

### Modified Capabilities
- `boardgen/table-surroundings`: the theme's setting becomes a game table that fades into the dark, shown at every
  preset; the plinth, the floor, the backdrop, the undercity hall and the town square go.

## Impact

`BoardgenSetting` and its tests, the town's surround plane (removed), the hall, square and venue scripts and their
tests (removed), the board kit manifests (two texture sets), the capture tool's cameras, the glossary (the term
"game table"; "venue" goes). Display only.
