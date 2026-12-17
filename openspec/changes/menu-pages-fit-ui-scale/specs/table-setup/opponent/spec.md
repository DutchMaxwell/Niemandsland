## MODIFIED Requirements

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
