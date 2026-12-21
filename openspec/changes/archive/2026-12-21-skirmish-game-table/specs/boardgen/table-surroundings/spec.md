## MODIFIED Requirements

### Requirement: Display only
The setting SHALL be display only: no rule, collider, line-of-sight volume, save field or network message, and it is
never saved. Its texture sets SHALL be CC0 and come with the board's kit; nothing is downloaded for it alone.

#### Scenario: No colliders
- **WHEN** a Tiefwerk or town board is laid with its game table shown
- **THEN** the game table contains no collision object

### Requirement: Chosen by the board's theme
The setting SHALL be chosen by the board's theme, never by the table biome: the Tiefwerk board gets the game table of
worn metal plates, the ruin town the game table of weathered wood planks, any other board none. It SHALL come and go
with the board.

#### Scenario: Board removed
- **WHEN** a generated board with its game table is removed from the table
- **THEN** its game table is gone and the camera background is the table's own again

#### Scenario: Theme picks the material
- **WHEN** a Firefight table and a Skirmish table are created
- **THEN** the Firefight board lies on metal plates and the Skirmish board on wood planks

### Requirement: Never waits for a download
When the board's kit is not cached the game table SHALL show a flat tone of its texture set's mean colour with the
same fade instead of waiting.

#### Scenario: Offline first start
- **WHEN** a Firefight table is created offline without a cached kit
- **THEN** the board lies on a flat dark metal tone that fades into black

## REMOVED Requirements

### Requirement: Shown at High and Ultra only
**Reason**: The game table is shown at every preset.
**Migration**: See "Shown at every preset".

### Requirement: Plinth, floor and backdrop
**Reason**: The game table and the dark replace the plinth, the 60 m floor and the backdrop rings.
**Migration**: See "The game table" and "Fade into infinite dark".

### Requirement: The undercity hall
**Reason**: Replaced by the game table of worn metal plates.
**Migration**: See "The game table".

### Requirement: The town square
**Reason**: Replaced by the game table of weathered wood planks.
**Migration**: See "The game table".

## ADDED Requirements

### Requirement: Shown at every preset
The game table SHALL be shown at every preset (Low to Ultra) on both renderers with the same layout and fade; only its
texture detail MAY follow the preset. It SHALL replace the town's surround plane at every preset.

#### Scenario: Preset change
- **WHEN** the player switches from Ultra to Medium with the town board on the table
- **THEN** the board still lies on the plank game table in the dark and no surround plane shows

### Requirement: The game table
The board's table SHALL lie in the middle of a game table top at the height of the board's table top that reaches at
least 4 ft beyond the board's table rim on every side and follows a table resize. The ruin town's game table SHALL be
weathered wood planks, the Tiefwerk board's worn rusty metal plates, both at real scale (a plank about 6 in wide, a
plate about 2 ft across). The game table SHALL be lit by the board's light and take the shadows of the board's terrain
and models.

#### Scenario: Skirmish at Medium
- **WHEN** a Skirmish table is shown at Medium
- **THEN** the town board lies on weathered planks that run on past the board's rim on every side

#### Scenario: Table resized
- **WHEN** the table under a Tiefwerk board is resized
- **THEN** the game table's fade starts at the new rim

### Requirement: Fade into infinite dark
The game table SHALL be fully textured up to 1 ft beyond the board's table rim and fade to black by 4 ft beyond it.
Beyond the fade the frame SHALL be black: no horizon, sky, stars, floor, biome world, backdrop or room, and no fog or
haze colour over the black. The game table's own edge SHALL never be seen.

#### Scenario: Low camera
- **WHEN** the camera looks across the board at its lowest pitch and widest zoom
- **THEN** the view shows the board, the game table fading out and black behind it, and no horizon line

#### Scenario: High overview
- **WHEN** the camera looks down on the whole table from its widest zoom
- **THEN** the game table ends in a soft fade on every side and no straight table edge shows

### Requirement: The board's look stays
The game table SHALL leave the board's own look unchanged: its light look, exposure, fog and mood, and the light on its
terrain and models.

#### Scenario: Board-only stills
- **WHEN** the start view of a town board is captured with the game table hidden, before and after this change
- **THEN** the board's pixels match within the capture's noise

### Requirement: Within the setting's budget
The game table SHALL cost at most 0.3 ms median GPU time and 4 draw calls more than the board with its setting hidden,
at Medium and at Ultra, measured as a paired A/B over three rounds on a quiet machine.

#### Scenario: Perf A/B
- **WHEN** the capture runs the board with and without its game table alternately three times
- **THEN** every round's paired difference stays within 0.3 ms and 4 draw calls
