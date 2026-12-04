# menu/save-list Specification

## Purpose

"Load game" in the main menu opens a sheet that lists the player's saved games and loads one, in place of the
engine's file browser. Converted from the former spec `docs/specs/menu-save-list-and-lesson-page.md`, part A.

## Requirements

### Requirement: The save sheet
"Load game" SHALL open one sheet over the dimmed menu, `min(1200, window width - 128)` x `min(780, window height -
120)` px, centred, with the sheet box and scrim of every menu window (dimmed, not blurred). The header SHALL show the
eyebrow "LOAD GAME" (accent), the title "Open a saved game" (30 px, weight 500) and a 32 px close box top right.

#### Scenario: Opening the sheet
- **WHEN** the player presses "Load game" in the main menu
- **THEN** the save sheet opens over the dimmed menu with the header "LOAD GAME" / "Open a saved game"

### Requirement: One row per save, newest first
The sheet SHALL list every `*.nml` file of the saves folder (`<user data>/saves`, autosaves included, by file name),
newest first, one row each, 98 px high and 10 px apart, in a box that scrolls inside the sheet.

#### Scenario: Newest first
- **WHEN** the folder holds an autosave from today and a save from yesterday
- **THEN** the autosave's row stands above yesterday's

### Requirement: What a row shows
A row SHALL show the save's biome picture (150 x 78; no biome = no picture and the text moves left), the file's base
name (22 px, weight 500, cut with an ellipsis), one muted upper-case mono line of 14 px "system · round · biome ·
size", the local date and time "26 Nov 2026 · 07:31" (16 px, muted) and a "Load" button 130 px wide.

#### Scenario: A readable save
- **WHEN** the saves folder holds a Grimdark Future save in round 1 on a 6 x 4 ft grassland table
- **THEN** its row shows the grassland picture, its name, "GRIMDARK FUTURE · ROUND 1 · GRASSLAND · 6 x 4 FT", its local date and a "Load" button

### Requirement: Facts fill after opening
The facts line SHALL be filled one file per frame after the sheet is open, so many saves do not freeze the opening. A
fact the file does not hold SHALL be left out; a file that cannot be read shows no facts line.

#### Scenario: A broken save
- **WHEN** a save file cannot be read
- **THEN** its row shows the name and the date but no facts line

### Requirement: The selected row
Exactly one row SHALL be selected: the first on opening, then the row with keyboard focus or under the pointer. The
selected row SHALL have the accent fill at 10 %, a 1 px gold rim, and a gold "Load" button with an Enter cap; every
other row has the plain button.

#### Scenario: Walking the rows
- **WHEN** the player presses Down on the first row
- **THEN** the second row becomes the selected row with the gold rim and the gold button

### Requirement: The footer and other files
The footer SHALL read "<n> SAVES IN YOUR SAVES FOLDER" (mono, muted; "1 SAVE ..." for one) on the left and offer
"Open saves folder" and "Browse files…" on the right. "Browse files…" SHALL open the file dialog for any folder,
filtered to `*.nml`. The sheet SHALL NOT delete, rename or sort saves.

#### Scenario: A save outside the folder
- **WHEN** the player presses "Browse files…" and picks an `.nml` file elsewhere
- **THEN** that game loads as from a row

### Requirement: No saves
With no save in the folder the sheet SHALL show, centred in place of the rows, "No saved games yet." and the caption
"Games you save at the table appear here."; the footer reads "0 SAVES IN YOUR SAVES FOLDER" and keeps both buttons.

#### Scenario: Empty folder
- **WHEN** the saves folder holds no `.nml` file
- **THEN** the sheet shows "No saved games yet." and "0 SAVES IN YOUR SAVES FOLDER"

### Requirement: Loading
Loading a row SHALL load the game through the same path as before the sheet existed; the save format does not
change, the sheet only reads the saves folder and uses no network, and an `.nml` file given on the command line does
not pass the sheet.

#### Scenario: Load a row
- **WHEN** the player presses "Load" (or Enter) on a row
- **THEN** the menu starts that saved game

### Requirement: Small windows, keyboard and controller
Below 800 px of window height rows SHALL be 78 px (picture 120 x 62, name 19 px); at 1280 x 720 the sheet is 600 px
high, three rows show and the rest scrolls with the focus. Focus SHALL open on the first row's "Load"; Up / Down walk
the rows; Tab goes on to "Open saves folder", "Browse files…", the close box and back; Enter / accept loads the
focused row; Esc / cancel closes the sheet and returns focus to "Load game". With Reduce Motion the sheet does not
fade.

#### Scenario: Closing with Esc
- **WHEN** the save sheet is open and the player presses Esc
- **THEN** the sheet closes and "Load game" has the focus
