# deployment/placement-overlays Specification

## Purpose

What the table draws on the board while a unit is being placed, so a player sees where it may stand before setting it
down: the Scout band and its no-go contours, and the Ambush no-go areas with the own Ambush Beacon circles cut out.
Every distance is the rules core's answer; the drawing is display only and never changes a deployment warning.

## Requirements

### Requirement: The Scout band shows while Scouts are placed
While the guided solo deployment is in its Scout stage, the table SHALL draw the player's own deployment zone grown
toward the table centre by the rules core's Scout band, clipped to the table, and red no-go contours at the rules
core's Scout gap from the base edges of every enemy unit on the table that is not a Scout and not in reserve.

#### Scenario: Front Line at rules 3.6
- **WHEN** the solo Scout stage begins on a 4 x 4 ft table with Front Line zones and a 32 mm enemy infantry base 14" past
  the centre line on the enemy side
- **THEN** the own zone is drawn 21" deep (12" plus the 9" band) and a red contour lies 9" from that base's edge

#### Scenario: Enemy Scouts and reserves cast no contour
- **WHEN** the solo Scout stage begins with an enemy Scout unit on the table and an enemy Ambush unit in reserve
- **THEN** neither of them has a red contour

### Requirement: The Scout band goes with the Scout stage
The Scout band and its contours SHALL go when the Scout stage ends, the game phase changes, the table is cleared or a
save is loaded. When the rules core gives no Scout band, the table SHALL report an error and draw nothing.

#### Scenario: No answer from the core
- **WHEN** the solo Scout stage begins and the rules core's Scout band answer is missing
- **THEN** an error is reported and no Scout band is drawn

#### Scenario: The stage ends
- **WHEN** the last Scout is placed and the game enters the first round
- **THEN** the Scout band and the contours are gone

### Requirement: The Scout band shows for a selected Scout on hotseat and online tables
On a hotseat or online table during the deployment phase, while the local player has a Scout unit of their own
selected, the table SHALL draw the Scout band and the Scout gap contours for that player, drawn as in the solo Scout
stage. They SHALL go when the selection holds no own Scout unit or the deployment phase ends. The other player's
screen SHALL NOT show them.

#### Scenario: Hotseat seat 2 picks up its Scouts
- **WHEN** seat 2 selects its own Scout unit during deployment on a hotseat table
- **THEN** seat 2's zone is drawn grown by the Scout band, with contours around seat 1's units that are not Scouts

#### Scenario: Online, the other player
- **WHEN** the host selects a Scout unit of their own during deployment in an online game
- **THEN** the host's table draws the band and the guest's table draws nothing new

### Requirement: The Ambush no-go areas show while an Ambush unit is placed
While the Ambush prompt is open for the local player (solo, hotseat or online), the table SHALL draw the no-go areas
of the arriving unit: around each enemy model the rules core names as casting a ring, a contour at the larger of the
unit's own arrival ring and that model's Repel Ambushers ring, measured from the base edge, merged and clipped to the
table. The drawing SHALL NOT change whether a placement is warned.

#### Scenario: A plain Ambush unit
- **WHEN** the player's Ambush prompt opens in round 2 with one enemy unit of 32 mm bases on the table
- **THEN** a no-go contour lies 9" from each of its base edges, a base set down with its edge 8.9" away gets the
  core's distance warning, and one set down 9.1" away gets none

#### Scenario: Repel Ambushers
- **WHEN** an enemy unit with Repel Ambushers stands on the table during the player's Ambush prompt
- **THEN** its contour lies at its 12" ring, the other enemy units' at the arriving unit's own ring

### Requirement: The no-go areas follow the selected pool unit
With a unit of the prompt's pool selected, the no-go areas SHALL use that unit's own arrival ring; with none selected,
the largest own ring in the pool.

#### Scenario: Infiltrate selected
- **WHEN** the pool holds an Ambush unit and an Infiltrate unit and the player selects the Infiltrate unit
- **THEN** the contours lie 3" from the enemy base edges; with nothing selected they lie at 9"

### Requirement: An own Ambush Beacon's circle is shown as free of the distances
The circle of each own Ambush Beacon model on the table SHALL be cut out of the no-go areas and outlined in the own
player colour.

#### Scenario: Ambush Beacon
- **WHEN** an own Ambush Beacon model stands within 9" of an enemy unit during the player's Ambush prompt
- **THEN** the beacon's 6" circle is cut out of the no-go area and outlined

### Requirement: The no-go areas show only for the local player's own placement
The no-go areas SHALL go when the Ambush prompt ends ("Unit placed", "None this round", leaving the table). The
opponent's placement SHALL show none: not the solo opponent's arrival, not the other hotseat seat's prompt (which
draws its own), not the other online player's prompt.

#### Scenario: The prompt ends
- **WHEN** the player presses "Unit placed" or "None this round"
- **THEN** the no-go areas are gone, and during the solo opponent's arrival nothing is drawn

#### Scenario: Online, the other player places
- **WHEN** the guest's Ambush prompt is open in an online game
- **THEN** the guest's table draws the guest's no-go areas and the host's table draws none
