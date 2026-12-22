# table-setup/layout-preview Specification

## Purpose

The picture on the rail of the setup's layout step is the actual table seen from straight above (the biome's ground,
the terrain models, a generated board with its kit), rendered in the background and cached per layout, with
deployment zones and objective marks drawn on top. Converted from the former spec `docs/specs/setup-preview-render.md`.

## Requirements

### Requirement: Placeholder first, render when ready
A layout shown for the first time SHALL show the schematic picture (the placeholder: the layout in the editor's
colours on a 3-inch grid) at once and the render when it is ready; the request itself SHALL never block input for
longer than one frame.

#### Scenario: A new layout
- **WHEN** the player picks a generated layout that was never shown before
- **THEN** the rail shows the schematic at once and then the rendered table

### Requirement: Cached renders
A layout shown again (back from another way, or "Change" and back) SHALL show its render at once. The cache SHALL hold
the six most recently rendered layouts for the session; the key is the way, table size, biome and layout (or the
board's id, version and seed), not the zones or objectives.

#### Scenario: Back to a layout
- **WHEN** the player switches from a rendered generated layout to "Empty table" and back
- **THEN** the rendered picture shows at once, without a new build

### Requirement: Generate again stays responsive
Every press of "Generate again" (button or G) SHALL change the placeholder in the same frame. Presses in quick
succession SHALL start exactly one build, for the last layout; a build for a layout no longer shown is dropped.

#### Scenario: Ten fast presses
- **WHEN** the player presses G ten times within 3 s
- **THEN** the schematic changes on every press and only the last layout is rendered

### Requirement: Overlay without a new build
Deployment bands, objective marks and the caption SHALL be drawn in 2D over the render or the placeholder, so a change
of deployment type, custom zones or objectives changes the picture without a new build.

#### Scenario: Objectives added
- **WHEN** the player places an objective in the editor and returns to the step
- **THEN** the mark shows on the rendered table and no new render is built

### Requirement: Every way and system
Editor layouts and the generated boards (Tiefwerk and the ruined town) SHALL be rendered; a generated board is built
off the main thread. Units, the table frame and anything beyond the table edge SHALL NOT be in the render.

#### Scenario: Firefight board
- **WHEN** step 01 picks Grimdark Future: Firefight and the board card is chosen
- **THEN** the rail shows the rendered Tiefwerk board under the overlay

### Requirement: Failure and headless runs
A failed or timed-out build SHALL leave the placeholder and log one `[PREVIEW]` line. Headless (tests, CI) there SHALL
be no build and no error, and the rail shows the placeholder. At most one render stage SHALL be alive at a time, freed
after its frame.

#### Scenario: Headless test run
- **WHEN** the layout step runs headless
- **THEN** the rail shows the placeholder and no render stage exists

### Requirement: Renders survive the session
A render SHALL also be kept on disk in the user data folder, at most 50 files (the oldest dropped first); a layout
rendered in an earlier session SHALL show its render at once. A file written by another render version SHALL be
ignored.

#### Scenario: Reopened setup
- **WHEN** the player rendered a generated layout, quit the game, started it again and opened the same layout by its board code
- **THEN** the rail shows that layout's render at once, without a new build
