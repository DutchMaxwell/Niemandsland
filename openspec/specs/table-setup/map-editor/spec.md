# table-setup/map-editor Specification

## Purpose

The map editor: one Undo/Redo history for the visible map and its controls, a table size change as the boundary that clears it, overlapping terrain drawn once from its winning source, Clear Table's boundary, and host-only editing in an online room.

## Requirements

### Requirement: One history step per accepted load or grid turn
The map editor SHALL keep one Undo and Redo history for the map's source and its visible controls. An accepted
map load SHALL add exactly one history step. One completed grid rotation gesture SHALL add exactly one history
step, whatever number of values the slider passed through. A refused or cancelled load and a gesture that ends at
its starting angle SHALL add none.

#### Scenario: Load, undo, redo and turn
- **WHEN** a player loads map B at 30° over map A at 0°, undoes, redoes, turns the grid and undoes again
- **THEN** Undo restores A at 0°, Redo restores B at 30°, and the last Undo removes the grid turn; the label,
  slider, walls and overlay agree at every step

#### Scenario: One rotation gesture
- **WHEN** the player drags the grid rotation slider through several values and releases it at 30°
- **THEN** one Undo returns to the angle before the gesture, and one Redo returns to 30°

#### Scenario: A refused or cancelled load
- **WHEN** a map file is refused, or the player cancels the Load question
- **THEN** the map, its controls, Undo and Redo stay exactly as they were

### Requirement: Undo and Redo restore the complete map
Undo and Redo SHALL restore table size where the step carries it, grid angle, deployment type and zones, placed
pieces, painted cells, free walls, loaded map and objectives together. The label, slider, overlay and selection
SHALL match the restored state.

#### Scenario: Restore every field together
- **WHEN** a step carries a map, table size, grid angle and deployment type, and the player undoes then redoes it
- **THEN** all of them change together, and no control keeps a value from the other side of the step

### Requirement: A physical resize is a history boundary
A change of the physical table size SHALL clear both the Undo and Redo stacks, whether the map was populated or
already clear. No Undo or Redo SHALL bring back the old table size or the map that stood on it. A map replacement
or resize SHALL end a held paint stroke or a partial custom zone without adding a history step; releasing that
input afterwards SHALL change nothing.

#### Scenario: Resize a populated map
- **WHEN** the player resizes a populated 6 × 4 ft map to 4 × 4 ft
- **THEN** the terrain and objectives of the old map are cleared, both history stacks are empty, and Undo cannot
  restore the old size or its map

#### Scenario: Resize an already clear map
- **WHEN** the player resizes an empty or cleared map and Undo or Redo had steps before
- **THEN** both stacks are cleared and neither button can restore the old size

#### Scenario: A stroke held across a replacement
- **WHEN** a paint stroke or a custom zone is half finished and the map is replaced or resized
- **THEN** the unfinished input ends without a step, and releasing the mouse afterwards does not paint or move
  anything on the new map

### Requirement: Overlapping terrain draws from the winning source once
The map editor SHALL keep overlapping pieces and loaded-map terrain as separate sources for Undo. On a shared
cell the top piece SHALL decide the cell's terrain and decoration; decoration from a covered source SHALL appear
only on the cells it still wins. Identical wall segments produced by overlapping pieces SHALL appear once, while
segments that differ in role, taper direction or sub-position SHALL remain distinct.

#### Scenario: A ruin repeated in place
- **WHEN** a player places the same saved ruin twice in place, saves, reopens and paints elsewhere
- **THEN** the shared cells draw one ruin's walls and trees, not two sets, and the counts stay the same after
  reopening and painting

### Requirement: Covered terrain returns when uncovered
A covered piece or a loaded-map object hidden under a piece SHALL keep its source and SHALL return on the cells
it wins again when the covering piece moves or is removed or its step is undone.

#### Scenario: Ruin over forest and back
- **WHEN** a player places a ruin over a forest and then moves the ruin away
- **THEN** the forest's cells, trees and walls are hidden under the ruin while it covers them and return when
  the ruin moves away, without a second copy in the source

### Requirement: Clear Table names what it removes and keeps
Clear Table SHALL remove models, armies, markers, loose table pieces and mission objectives, and SHALL keep the
map editor's terrain, deployment zones and a generated board. Its confirmation SHALL name what is removed, say
that the map editor's terrain stays and point to Clear terrain in the map editor for removing it. Cancel SHALL
change nothing.

#### Scenario: Confirm Clear Table on a loaded map
- **WHEN** the player confirms Clear Table on a loaded map with units, shelf terrain, a generated board and
  objectives
- **THEN** the units, shelf terrain, markers and objectives are gone, the generated board, deployment zones and
  the map editor's terrain stay, and the confirmation named that boundary and Clear terrain

#### Scenario: Cancel Clear Table
- **WHEN** the player cancels the Clear Table confirmation
- **THEN** nothing on the table or in the map editor changes

### Requirement: Only the host edits the map of an online room
Only the host of an online room SHALL edit the map. A guest SHALL NOT send a terrain layout that replaces the
host's map. Mission picks SHALL still open for a guest and reach the host.

#### Scenario: A guest opens the map editor
- **WHEN** a guest in an online room looks at the map editor button
- **THEN** the button is disabled and its tooltip says "Only the host edits the map."

#### Scenario: A guest's editor is open when the join arrives
- **WHEN** a guest's map editor or its Load or Clear terrain question is open as the room joins
- **THEN** the editor and question close without sending anything to the host, and the guest sees "Only the host
  edits the map."

#### Scenario: A guest makes a mission pick
- **WHEN** a guest opens a relic, secret marker, defender marker or VIP pick
- **THEN** the pick opens and its answer reaches the host, while the map itself stays the host's

#### Scenario: A guest sends a layout
- **WHEN** a host receives a terrain layout from a guest
- **THEN** the host ignores it and keeps its map
