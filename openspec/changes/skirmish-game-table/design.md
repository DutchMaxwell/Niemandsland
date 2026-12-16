# Design

## Context

Today a generated small-system board carries a display-only `TableSetting` (`BoardgenSetting`) chosen by the board's
theme and shown at High and Ultra on Forward+: the undercity hall round a Tiefwerk board, the town square round a ruin
town, each with the battle table's plinth, a 60 m floor and backdrop rings. Below High the ruin town has a plank plane
of board size + 36 in (`BoardgenSurround`) fading into its dusk sky, and the Tiefwerk board floats in the star sky. The
venues of `small-tables-in-venues` wait behind the `boardgen/venues` switch and were never shown to players.

## Goals / Non-Goals

**Goals:** the board reads as the one lit object on a large table in the dark, from every camera the player can reach;
the same look at every preset; a lower cost than the hall and the square.

**Non-Goals:** see the proposal's out-of-scope list.

## Terms

- **game table**: the large table top under a small-system board that fades into the dark (new glossary term; it
  replaces "venue", which goes with the venues).
- **fade band**: the ring of the game table between the fully textured zone and black.
- **board's table**: the table the board lies on (`table.gd`, its rim 15 mm outside the board); unchanged.

## Decisions

- **D1 One plane, one shader.** The game table is one plane at the board's table top height (2 mm under it, as the
  surround plane today), far larger than the fade, with a spatial shader: the texture set in world space at real scale,
  albedo, specular and normal strength multiplied by the fade (a rounded-rectangle distance from the board's table
  rim, smooth step). The plane disables fog, so no haze colour lies over the black. One draw call per pass.
- **D2 The dark is the background.** While the game table is shown the camera background is black, the sky is not
  drawn and the fog does not tint the background; the sky stays the ambient and reflection source where it is today,
  so the board's light look does not change. Reverts when the board leaves.
- **D3 No world round it.** Both themes hide the battle table's world (plinth, floor, landscape) as the town does today.
- **D4 Textures.** Two CC0 sets from Poly Haven at 2048 px: `weathered_brown_planks` (1.8 m tile) for the ruin town,
  `metal_plate_02` (2.0 m tile) for the Tiefwerk board, packed into the existing board kits and cached like them.
  Below High the 1024 px mip is the top level.
- **D5 Removal.** The hall, the square, the venues, their kit entries, the floor shader and the surround plane are
  deleted in their own pull request after the game table has shipped.

## Module structure

`BoardgenSetting` keeps its narrow interface (`make(theme, table_feet, seed)`, `fit_table`, `refresh`) and builds the
game table instead of the plinth, floor and backdrop. The background switch (D2) lives in the setting node, entered on
`_ready`/`refresh` and left on `_exit_tree`, so nothing outside it learns about the dark. The greybox's call site does
not change.

## Risks

- **Board light changes with the background** (ambient from the background): D2 keeps the sky as the ambient source;
  stills of the board with the setting hidden before and after prove it. Two-way door, blast radius small.
- **Low and web cost**: one textured plane; measured at Low and Medium on the integrated GPU. Two-way door, small.
- **Removal of the hall, square and venues**: their code is about 1,500 lines with tests; deleted in one pull request
  after the game table shipped (task 3), so a revert of the look stays one pull request. One-way door for the venue
  work (the folder of `small-tables-in-venues` is deleted), blast radius medium.
