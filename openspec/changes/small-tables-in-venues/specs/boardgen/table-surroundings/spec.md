## MODIFIED Requirements

### Requirement: Chosen by the board's theme
The setting SHALL be chosen by the board's theme, never by the table biome: the Tiefwerk board gets the workshop, the
ruin town the tavern, any other board none. It SHALL come and go with the board.

#### Scenario: Board removed
- **WHEN** a generated board with its venue is removed from the table
- **THEN** its venue is gone too

#### Scenario: Theme picks the venue
- **WHEN** a Firefight table and a Skirmish table are created at High
- **THEN** the Firefight board stands in the workshop and the Skirmish board in the tavern

### Requirement: Never waits for a download
When the venue kit is not cached the venue SHALL use its fallbacks (the procedural room shell in flat tones and boxes
in place of the props) instead of waiting.

#### Scenario: Offline first start
- **WHEN** a Firefight table is created offline without a cached venue kit
- **THEN** the workshop shows with its procedural shell and box props

## REMOVED Requirements

### Requirement: Plinth, floor and backdrop
**Reason**: The rooms replace the open settings with their 60 m floor and backdrop rings.
**Migration**: See "The table is furniture in a room" and "The cutaway".

### Requirement: The undercity hall
**Reason**: Replaced by the workshop.
**Migration**: See "The workshop".

### Requirement: The town square
**Reason**: Replaced by the tavern.
**Migration**: See "The tavern".

## ADDED Requirements

### Requirement: The table is furniture in a room
The board SHALL stand on a table of real furniture size inside a room at real scale (1 unit = 1 m): a free ring of
1.4 m round the table (only two stools in it), props along the walls, and nothing hanging over the table lower than
1.8 m above the board within 1 m of its axis.

#### Scenario: Top-down camera
- **WHEN** the camera looks straight down on the board at its widest top-down zoom
- **THEN** no lamp or beam stands between the camera and the board

### Requirement: The cutaway
Each wall with the props against it SHALL hide while the camera is beyond that wall's inner plane minus 0.3 m, and
the ceiling with its beams and hanging lights while the camera is above it minus 0.2 m; from far out the room reads as
a lit diorama box on a dark floor, open to the camera side.

#### Scenario: Camera beyond a wall
- **WHEN** the camera is panned out past the room's +x wall
- **THEN** that wall and its props hide and the other walls stay

### Requirement: Room light leaves the board's look alone
The room SHALL have its own lights, at most six, without shadows and with a range of at most 4.5 m, that light only
the room; daylight and the model fill SHALL not light the room. The board and the models keep their own light look.

#### Scenario: Board look unchanged
- **WHEN** a Firefight table is shown at High in the workshop
- **THEN** the board and its models are lit as before the venue

### Requirement: The workshop
The Tiefwerk board's venue SHALL be a workshop of 9.2 x 7.2 m with a 3.4 m ceiling: concrete floor, block walls,
steel beams, workbenches with vices, a pegboard of tools, shelves with boxes, a tool chest, a drill press, barrels,
two strip lights, two caged lamps over the benches and a flush strip light over the table.

#### Scenario: Firefight at High
- **WHEN** a Firefight table is shown at High
- **THEN** the Tiefwerk board stands on a table in the workshop

### Requirement: The tavern
The ruin town's venue SHALL be a tavern of 10 x 8 m with a 3.0 m ceiling: plank floor, timber-framed plaster walls,
beams, a fireplace with a slowly pulsing light, tables and benches 1 m out from the walls, barrels, a bar counter with
jugs and a cabinet, two chandeliers off the table axis and a flush lantern over the table.

#### Scenario: Skirmish at High
- **WHEN** a Skirmish table is shown at High
- **THEN** the town board stands on a table in the tavern by the fireplace
