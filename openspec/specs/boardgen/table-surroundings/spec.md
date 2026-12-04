# boardgen/table-surroundings Specification

## Purpose

At High and Ultra a generated small-system board (Grimdark Future: Firefight's Tiefwerk board, Age of Fantasy:
Skirmish's ruin town) stands on a table inside a setting of its own theme, the way a battle table stands in its biome
world. Converted from the former spec `docs/specs/skirmish-table-surroundings.md`.

## Requirements

### Requirement: Display only
The setting SHALL be display only: no rule, collider, line-of-sight volume, save field or network message, and it is
never saved. It SHALL reuse the cached kit modules and procedural shapes; nothing is downloaded for it alone.

#### Scenario: No colliders
- **WHEN** a Tiefwerk or town board is laid with its setting shown
- **THEN** the setting contains no collision object

### Requirement: Chosen by the board's theme
The setting SHALL be chosen by the board's theme, never by the table biome: the Tiefwerk board gets the undercity
hall, the ruin town the town square, any other board none. It SHALL come and go with the board.

#### Scenario: Board removed
- **WHEN** a generated board with its setting is removed from the table
- **THEN** its setting is gone too

### Requirement: Shown at High and Ultra only
The setting SHALL be shown only at the High and Ultra presets on the Forward+ renderer, and follow a preset change at
once. At Medium, Low and on the web the boards SHALL look as they did without it; while the setting is shown the town's
surround plane is hidden.

#### Scenario: Preset change to Medium
- **WHEN** the player switches from High to Medium with the town board on the table
- **THEN** the setting hides and the town's surround plane shows again

### Requirement: Plinth, floor and backdrop
Each setting SHALL have the battle table's plinth (the 4 x 4 ft table + 6 cm, 29 cm high), a floor 60 m across and
0.34 m under the table top that fades into haze so no edge shows, and backdrop pieces on rings round the table. No piece
SHALL stand within the table plus 0.5 m or beyond 30 m; the same layout gives the same pieces.

#### Scenario: Low camera
- **WHEN** the camera looks across the board at its lowest pitch and widest zoom
- **THEN** the view shows the setting and its haze, no void and no world edge

### Requirement: The undercity hall
The Tiefwerk board's setting SHALL be an undercity hall: tank clusters, pumps, pipe runs and crane masts in ring 1
(2.5-5 m), a wall of concrete piers and rusted plate bays with gantries in ring 2 (6-12 m), a dark rust-brown smog sky
without stars, and at most two warm lamps without shadows; the plinth is dark painted steel.

#### Scenario: Firefight at High
- **WHEN** a Firefight table is shown at High
- **THEN** the Tiefwerk board stands on a steel plinth in the undercity hall

### Requirement: The town square
The ruin town's setting SHALL be a town square: house rows, a fountain, lamp posts and street props in ring 1 (3-6 m),
the town wall with towers in ring 2 (8-14 m), the town's own dusk sky with lit windows; the plinth is dark oak on a
stone foot and the floor cobbles near the table, flagstones further out.

#### Scenario: Skirmish at High
- **WHEN** a Skirmish table is shown at High
- **THEN** the town board stands on an oak plinth on the town square

### Requirement: Never waits for a download
When the kit is not cached the setting SHALL use its procedural fallbacks (primitive machinery for the hall, greybox
houses with prism roofs for the square) instead of waiting.

#### Scenario: Offline first start
- **WHEN** a Firefight table is created offline without a cached kit
- **THEN** the hall shows with its procedural fallbacks
