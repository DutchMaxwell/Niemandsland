# table-setup/layout Specification

## Purpose

Step 05 of the table setup in the main menu, "Lay out the table": the player lays out the terrain before the table
is created, and the table arrives with that terrain. The picture on the rail is the capability
`table-setup/layout-preview`. Converted from the former spec `docs/specs/setup-table-layout.md`.

## Requirements

### Requirement: The layout row and page
The setup's first state SHALL show the row "05  Lay out the table" with the chosen way's name ("Empty table",
"Auto-generated", "Loaded layout", "Edited layout", "Generated board") and "Change", which opens
the layout page: steps 01-04 folded into 52 px rows with their values and "Change", then the heading "05  Lay out the
table" with "Terrain can still be moved at the table." at its right.

#### Scenario: Open the layout page
- **WHEN** the player presses "Change" on row 05
- **THEN** the layout page opens with steps 01-04 folded

### Requirement: The ways
The page SHALL show the ways as cards in one row (a card that does not fit continues on the next line,
`menu/ui-scale-fit`), the chosen one with the lighter fill and the 2 px gold rim: "Empty
table", "Auto-Generate Layout" and "Load a layout". A game system with a generated board SHALL
show its board card ("This game's own battlefield: <board>. Generate again until you like it.", "NEEDS 4 × 4 FT") in
place of the generated layout. The default way SHALL be "Empty table".

#### Scenario: A system with a generated board
- **WHEN** step 01 picks Grimdark Future: Firefight
- **THEN** the layout cards offer the Tiefwerk board in place of "Auto-Generate Layout"

#### Scenario: The ways at UI scale 2.0
- **WHEN** the layout page is open at UI scale 2.0 in a 1280 x 720 window
- **THEN** the way cards that do not fit beside each other continue on the next line, and none ends past the window

### Requirement: Loading a layout file
"Load a layout" SHALL open a file dialog ("Load Terrain Layout", `*.json`). A file made for another table size SHALL be
refused with one line under the cards ("This layout is for a 4 × 4 ft table.") and the way does not change. A change of
table size SHALL drop a loaded or edited layout with "The layout was made for another table size."

#### Scenario: Layout for another size
- **WHEN** the table is 6 × 4 ft and the player loads a layout saved for 4 × 4 ft
- **THEN** the way stays as it was and "This layout is for a 4 × 4 ft table." shows under the cards

### Requirement: A removed ready-made table falls back
A saved setup or pending layout that names a table theme the game no longer ships SHALL load the auto-generated
layout instead and write one line to the log saying the table was removed.

#### Scenario: Old pending table
- **WHEN** a pending layout names a removed ready-made table
- **THEN** the table arrives with an auto-generated layout and one log line says the table was removed

### Requirement: Generator tools
A tools card SHALL offer "Generate again" (enabled for a generated layout or board only; also the key G when no text
field has focus) and the switch "Point Symmetry (Mirror)" (generated layout only; switching generates again). A change
of table size SHALL clear a generated layout and generate again.

#### Scenario: Generate again
- **WHEN** the generated layout is chosen and the player presses G
- **THEN** a new layout is generated and the rail redraws

### Requirement: The layout editor from the setup
"Edit in the layout editor" SHALL open the layout editor over the setup with what the chosen way laid out (not on a
generated board); its Close returns to step 05 and the way reads "Edited layout". The editor's game-system row is
locked ("Chosen in step 01").

#### Scenario: Edit and return
- **WHEN** the player edits a generated layout in the editor and closes it
- **THEN** step 05 shows the way "Edited layout" and the focus is on "Edit in the layout editor"

### Requirement: Deployment zones and objectives
The page SHALL offer "DEPLOYMENT ZONES" as the segments "None | Front Line (12") | Custom Zones" ("Custom Zones" opens
the editor on its deployment tab) and "MISSION OBJECTIVES" with "No objectives placed" / "<n> objectives placed" and
"Deploy Objectives", which opens the editor in its objectives mode.

#### Scenario: Objectives counted
- **WHEN** the player places four objectives in the editor and closes it
- **THEN** the card reads "4 objectives placed"

### Requirement: Facts on the rail
Under the picture the rail SHALL show the legend with counts per terrain type, the mono line "<n> PIECES · COVERAGE
<x> %", and for a generated, loaded or edited layout the editor's first two guideline lines exactly as the editor
prints them (a failing one in the warn colour with a cross); then SYSTEM, BIOME · SIZE, LAYOUT and the gold "Create
table" (56 px, Enter cap).

#### Scenario: Coverage below the guideline
- **WHEN** the generated layout covers less than 25 % of the table
- **THEN** the line "At least 25% table coverage (<x>%)" shows in the warn colour with a cross

### Requirement: The table arrives laid out
"Create table" SHALL work in every state and create the table with the way the row names: an empty table, or the
layout with its zones and objectives, applied as a player's own "load, then close" in the editor. A loaded game and a
join SHALL never apply a pending layout.

#### Scenario: Create with a generated layout
- **WHEN** the player creates the table with a generated layout and two objectives
- **THEN** the table arrives with that terrain and the two objectives

### Requirement: Multiplayer
A host's setup SHALL have the layout step too; the layout is on the host's table before a guest joins and reaches
guests in the host's first state, as any terrain laid at the table does. A guest SHALL never see the setup.

#### Scenario: Guest joins
- **WHEN** a guest joins a room whose host created the table with a generated layout
- **THEN** the guest's table shows the host's terrain

### Requirement: Small windows and keys
At UI scale 1.0 and below the page SHALL fit 1280 x 720 without scrolling: below 800 px of window height the folded
rows are 38 px, the way cards drop their captions and the lower cards are 52 px. Above UI scale 1.0 this compact page
is capped to the window and scrolls. Tab walks the folded rows' "Change", the way cards (one stop; ← → choose), the tools, the
segments, "Deploy Objectives" and "Create table"; Enter creates; Esc goes to the first state, then the menu.

#### Scenario: Esc twice
- **WHEN** the layout page is open and the player presses Esc twice
- **THEN** the setup's first state shows after the first press and the menu after the second

#### Scenario: The smallest window at UI scale 1.0
- **WHEN** the layout page is open at UI scale 1.0 in a 1280 x 720 window
- **THEN** the whole page shows without a scroll bar, in its compact form

#### Scenario: The smallest window at UI scale 1.5
- **WHEN** the layout page is open at UI scale 1.5 in a 1280 x 720 window
- **THEN** the page is capped to the window, scrolls, and "Create table" is reached by scrolling
