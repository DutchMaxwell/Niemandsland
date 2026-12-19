# boardgen/board-generator Specification

## Purpose

Generated board layouts and versioned board codes produced by `boardgen`: keeping the centre of a ruin-town market
square open, picking seeded symmetric landmarks, and reproducing older generator versions byte for byte from their
board codes.

## Requirements

### Requirement: The middle of the market square stays free
On a ruin-town board of generator version 2 or later, no landmark SHALL stand on the four middle cells of the market
square, so the centre of the board is open walkable ground.

#### Scenario: A new town board
- **WHEN** a player lays a new ruin-town board
- **THEN** the centre of the board is open street with no fountain or other piece on it

### Requirement: The square's landmark is picked per board
A ruin-town board of generator version 2 or later SHALL pick its square landmark from its seed: a fountain, a statue
plinth, a collapsed monument or none. A picked landmark SHALL stand off the middle of the square as a half-turn pair,
one in each half of the board, and SHALL be drawn as what the layout grid holds.

#### Scenario: Two seeds, two squares
- **WHEN** a player lays ruin-town boards of several seeds
- **THEN** some squares hold a fountain pair, some a statue pair, some a collapsed monument pair and some nothing

#### Scenario: Neither side gets the better piece
- **WHEN** a square landmark stands in one half of the board
- **THEN** its twin stands at the half-turn spot in the other half

### Requirement: A board code lays the board of its version
A board code SHALL name its generator version, and the game SHALL lay the board that version makes for the seed, for
every version from 1 to its own. A code of a newer version SHALL be refused with the reason.

#### Scenario: An old code
- **WHEN** a player pastes a version-1 ruin-town code that was shared before this change
- **THEN** the game lays the same board as before, fountain in the middle included

#### Scenario: A code from a newer game
- **WHEN** a player pastes a code whose version is higher than the game's
- **THEN** the board is not laid and the game says it was made by another version
