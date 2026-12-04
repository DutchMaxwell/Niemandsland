## MODIFIED Requirements

### Requirement: Display only
The setting SHALL be display only: no rule, collider, line-of-sight volume, save field or network message, and it is
never saved. Its sourced models and textures SHALL come from the venue kit (CC0, delivered on demand like the board
kits); everything else is procedural.

#### Scenario: No colliders
- **WHEN** a Tiefwerk or town board is laid with its venue shown
- **THEN** the venue contains no collision object

### Requirement: Chosen by the board's theme
The setting SHALL be chosen by the board's theme, never by the table biome: the Tiefwerk board gets the foundry vault,
the ruin town the watchman's inn, any other board none. It SHALL come and go with the board.

#### Scenario: Board removed
- **WHEN** a generated board with its venue is removed from the table
- **THEN** its venue is gone too

#### Scenario: Theme picks the venue
- **WHEN** a Firefight table and a Skirmish table are created at High
- **THEN** the Firefight board stands in the foundry vault and the Skirmish board in the watchman's inn

### Requirement: Never waits for a download
When the venue kit is not cached the venue SHALL use its fallbacks (the procedural room in flat tones with unbaked
light, boxes in place of the scanned props) instead of waiting.

#### Scenario: Offline first start
- **WHEN** a Firefight table is created offline without a cached venue kit
- **THEN** the foundry vault shows with its procedural architecture and box props

## REMOVED Requirements

### Requirement: Plinth, floor and backdrop
**Reason**: The rooms replace the open settings with their 60 m floor and backdrop rings.
**Migration**: See "The table is furniture in a room" and "The camera stays in the room".

### Requirement: The undercity hall
**Reason**: Replaced by the foundry vault.
**Migration**: See "The foundry vault".

### Requirement: The town square
**Reason**: Replaced by the watchman's inn.
**Migration**: See "The watchman's inn".

## ADDED Requirements

### Requirement: The table is furniture in a room
The board and both army trays SHALL lie on one table of real furniture size (top 3.40 x 1.60 m, 0.79 m above the
floor) inside a room of 6.80 x 6.00 m at real scale; the trays' own supports SHALL hide while the venue is shown.
Nothing but the table SHALL stand higher than 0.76 m above the floor within the camera box's footprint, and nothing
SHALL hang lower than 2.65 m above the floor over it.

#### Scenario: Trays on the table
- **WHEN** a two-player Firefight match starts at High
- **THEN** the board and both trays lie on the iron table and no tray stands on legs of its own

#### Scenario: Top-down camera
- **WHEN** the camera looks straight down on the board and both trays
- **THEN** no lamp, beam or prop stands between the camera and the board

### Requirement: The camera stays in the room
While a venue is shown the camera SHALL stay inside the camera box (x -2.65..+2.65, z -1.90..+2.90, 0.02-1.75 m above
the board); a zoom or pan beyond it SHALL stop at the box. No view SHALL show the room's outside or the sky.

#### Scenario: Maximum zoom
- **WHEN** the player zooms out as far as the controls allow with a venue shown
- **THEN** the camera stops inside the room and the frame shows walls, floor and table only

### Requirement: The board reads first
In the start, low and wide views the room's median brightness SHALL lie between 0.40 and 0.65 of the board's, the
room's brightest areas SHALL be its own light sources, and the room SHALL show none of the board's signature colours
(hazard yellow, marker red, zone blue, container blue-grey).

#### Scenario: Start view
- **WHEN** a Skirmish match starts at High in the watchman's inn
- **THEN** the town board is the brightest and most saturated area of the frame and the room stays darker round it

### Requirement: Room light leaves the board's look alone
The room SHALL be lit only by its own baked light (and, unbaked, by at most six lights without shadows); daylight, the
model fill and the board's own lanterns SHALL not light the room, and no room light SHALL reach the board.

#### Scenario: Board look unchanged
- **WHEN** a Firefight table is shown at High in the foundry vault
- **THEN** the board and its models are lit as before the venue

### Requirement: The foundry vault
The Tiefwerk board's venue SHALL be a foundry vault: three bays of monumental pointed riveted iron ribs with pierced
circle and quatrefoil webs; in the left bay a warped smelter front with a low glowing slit and a coal bunker; in the
centre bay a dark alcove with corroded coolant pipes arching through it; in the right bay a stripped compressor with
gas cylinders and a hose; the table of riveted iron plates on pointed-arch iron trestles.

#### Scenario: Firefight at High
- **WHEN** a Firefight table is shown at High
- **THEN** the Tiefwerk board lies on the iron table in the foundry vault, the smelter's glow at the left and the dark
  alcove behind the board

### Requirement: The watchman's inn
The ruin town's venue SHALL be a watchman's inn at night: rubble-stone plinth walls under smoked half-timbering; an
arched stone hearth nook with low embers on the left; two leaded diamond-pane windows with open shutters and cool
moonlit panes over a travel chest in the centre; an oak settle with cloaks, a hat, sacks and dried herbs on the right;
the heavy plank table on trestles.

#### Scenario: Skirmish at High
- **WHEN** a Skirmish table is shown at High
- **THEN** the town board lies on the plank table in the watchman's inn, the hearth glowing at the left and the night
  windows behind the board

### Requirement: Within the setting's budget
At High the venue SHALL cost at most 0.5 ms median GPU time and 60 draw calls more than the hall or square it
replaces, at the start and the low camera, measured as a paired A/B over three rounds on a quiet machine.

#### Scenario: Perf A/B
- **WHEN** the acceptance capture runs today's setting and the venue alternately three times
- **THEN** every round's paired difference stays within 0.5 ms and 60 draw calls
