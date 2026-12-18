# table-setup/opponent Specification

## Purpose

Step 04 of the table setup in the main menu, "Who is at the table?": the player picks the opponent (NACHTMAHR, a
second player at the same screen, or an online room) before the table exists. Converted from the former spec
`docs/specs/setup-opponent.md`.

## Requirements

### Requirement: The opponent row
With steps 01-03 open, the setup SHALL show at their foot the rows "04  Who is at the table?" (its value and
"Change") and "05  Lay out the table". The summary above "Create table" SHALL name the opponent, except below 800 px
of window height, where row 04 already names it.

#### Scenario: Default opponent shown
- **WHEN** the setup opens with nothing remembered and NACHTMAHR's lists available
- **THEN** row 04 reads "NACHTMAHR · <faction> · <points>"

### Requirement: The who page
Row 04's "Change" SHALL open the who page: steps 01-03 folded into rows with "Change", the heading "04  Who is at the
table?" (number in mono gold) and three cards in one row (a card that does not fit continues on the next line,
`menu/ui-scale-fit`), the chosen one with the lighter fill and the 2 px gold rim:
"Solo against NACHTMAHR", "Two players, one screen", "Online room". The rail YOUR TABLE SHALL show SYSTEM, BIOME, SIZE,
OPPONENT and the gold "Create table" with its Enter cap.

#### Scenario: Pick two players
- **WHEN** the player picks "Two players, one screen"
- **THEN** that card gets the gold rim and OPPONENT reads "Two players, one screen"

#### Scenario: The who page at UI scale 2.0
- **WHEN** the who page is open at UI scale 2.0 in a 1280 x 720 window
- **THEN** the cards that do not fit beside each other continue on the next line, and the page scrolls to "Create table"

### Requirement: The Solo panel
Only while Solo is chosen, a card SHALL offer three dropdowns: FACTION (the AI-list manifest's factions of exactly
the game system of step 01, sorted), POINTS (that faction's brackets as "<n> points", the largest by default unless a
remembered pick exists) and AI PLAYS AS ("Player 2 (Red)" by default, or "Player 1 (Blue)").

#### Scenario: Change of game system
- **WHEN** the player changes the game system in step 01
- **THEN** the factions refill for that system and the chosen faction stays while it is still offered

### Requirement: Solo without lists
Solo SHALL be off, with one muted line in the card's place, while the lists load ("Loading NACHTMAHR's lists ..."),
without a manifest ("NACHTMAHR's lists need a connection the first time.") or when the system has no list ("No
NACHTMAHR lists for <system> yet."); the choice then falls to "Two players, one screen".

#### Scenario: First start offline
- **WHEN** the setup opens offline with no list ever downloaded
- **THEN** Solo is off with "NACHTMAHR's lists need a connection the first time." and two players is chosen

### Requirement: Navigation
The who page SHALL show the row "05  Lay out the table · <way> · Change", which opens the layout page; the layout page
SHALL show a folded row "04 Opponent <value> Change" that opens the who page. "Create table" SHALL work in all three
states; Esc from either inner page returns to the first state.

#### Scenario: Esc on the who page
- **WHEN** the who page is open and the player presses Esc
- **THEN** the setup shows steps 01-03 open with rows 04 and 05

### Requirement: Remembered choice
The setup SHALL remember who, faction, points and seat in the menu config; the default card is the remembered one,
else Solo, and Online room when the setup is opened from the online hub. Unknown values read as the defaults; a
faction or bracket the manifest no longer offers falls back silently.

#### Scenario: Second setup
- **WHEN** the player created a table against NACHTMAHR with Alien Hives at 3000 points and opens the setup again
- **THEN** Solo, Alien Hives and 3000 points are preselected

### Requirement: Solo at the table
On a new table with Solo chosen, NACHTMAHR's list SHALL be loaded without holding the table back: the table shows
first, the list arrives with its toast. The arrival card's second line reads "NACHTMAHR brings <faction>" and is done
once NACHTMAHR's army stands; a press loads it again if it did not arrive. A loaded game and a join SHALL clear the
pending choice.

#### Scenario: Arrival against NACHTMAHR
- **WHEN** a Solo table is created
- **THEN** the table appears, then NACHTMAHR's army is placed and the arrival line "NACHTMAHR brings <faction>" is done

### Requirement: Two players and online at the table
With two players chosen, the arrival card's second line SHALL read "Bring the second army" and open the army import
on Player 2. "Online room" SHALL create a private room on the default relay under the saved player name and lock the
rules automation pick to Manual; the other two cards free it. A public table or another relay stays the online hub's.

#### Scenario: Second army
- **WHEN** a two-player table is created and the player presses "Bring the second army"
- **THEN** the army import opens for Player 2

### Requirement: Lists come from one owner
The menu SHALL read only the AI-list manifest and the table only the chosen list, both from one owner that serves the
dev bundle, the user cache of earlier downloads and the asset CDN. No test SHALL contact the CDN.

#### Scenario: Cached lists
- **WHEN** the lists were downloaded once and the game starts offline
- **THEN** Solo is available with the cached factions
