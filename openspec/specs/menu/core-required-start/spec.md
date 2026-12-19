# menu/core-required-start Specification

## Purpose

Startup behaviour when the rules core (`NmlCore`) is mandatory at runtime: logging core load status, showing a blocking
error screen without opening any menu route or table if the rules core is missing, and ignoring legacy switches that
used to disable a loaded core.

## Requirements

### Requirement: A start without the rules core shows one error screen
When the rules core library (NmlCore) did not load, the start menu SHALL show the house sheet colour over the whole
window and one card titled "Rules core missing" that says the game cannot start, tells players to download the full
game again from the releases page, and tells a source checkout to run `core/install_gdextension.sh`.

#### Scenario: A start without the core
- **WHEN** the game starts and the rules core library did not load
- **THEN** the "Rules core missing" screen is shown with one "Quit" button and no menu button is shown

#### Scenario: The screen says how to fix it
- **WHEN** the "Rules core missing" screen is shown
- **THEN** its text names the releases page and `core/install_gdextension.sh`

### Requirement: Without the rules core no table opens
When the rules core library did not load, the error card SHALL have exactly one button, "Quit", and no close box;
answering it SHALL quit the game. The menu SHALL NOT offer or follow any route into a table: no new table, Continue,
Load game, lesson or Play online, and no save named on the command line.

#### Scenario: Quit
- **WHEN** the player presses "Quit" on the "Rules core missing" screen
- **THEN** the game quits without opening a table

#### Scenario: A save named on the command line
- **WHEN** the game starts with a save file named on the command line and the rules core did not load
- **THEN** the "Rules core missing" screen is shown and the save is not opened

#### Scenario: A start with the core
- **WHEN** the game starts and the rules core loaded
- **THEN** the start menu shows its routes and no "Rules core missing" screen

### Requirement: Every start logs whether the rules core loaded
Every start SHALL write one line to the game log: `core: NmlCore loaded` when the rules core loaded, else
`core: NmlCore NOT loaded - the game cannot start; reinstall the game`.

#### Scenario: The log of a start without the core
- **WHEN** the game starts and the rules core library did not load
- **THEN** the game log has the line `core: NmlCore NOT loaded - the game cannot start; reinstall the game`

### Requirement: No switch turns a loaded rules core off
Whenever the rules core loaded, the game SHALL use it; the `NML_CORE` environment variable SHALL NOT turn it off.

#### Scenario: NML_CORE=0
- **WHEN** the game starts with the environment variable `NML_CORE=0` and the rules core loaded
- **THEN** the game behaves as without the variable: the rules core is in use
