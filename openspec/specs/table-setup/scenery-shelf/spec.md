# table-setup/scenery-shelf Specification

## Purpose

The scenery shelf of Terrain Mode: picking a piece, putting it down on the table, and when the preview leaves
the hand.

## Requirements

### Requirement: One pick puts down one piece
Picking an entry on the scenery shelf SHALL put a preview of that piece in the hand. A drop, by a press on the
bare table or by Place, SHALL put down exactly one piece and empty the hand. A drop or Esc SHALL use up the pick:
Place without a pick SHALL put down nothing. The same entry SHALL be pickable again at once.

#### Scenario: Pick and press on the table
- **WHEN** a player picks an entry, presses on the bare table and presses there a second time
- **THEN** one piece stands on the table and no preview follows the cursor

#### Scenario: Pick and Place
- **WHEN** a player picks an entry, clicks Place twice and then drags the new piece
- **THEN** one piece stands on the table, where the drag left it

### Requirement: The preview is in the hand only while it can be put down
The preview SHALL be dropped from the hand when the shelf is no longer open or the table no longer takes input,
and on Esc. While the table takes no input, neither Place nor a double click SHALL put down a piece. A press on any
other part of the interface SHALL put down nothing.

#### Scenario: Leaving the shelf or the table
- **WHEN** a player picks an entry and then turns Terrain Mode off, or opens the map editor, and presses on the
  table
- **THEN** no piece is put down and no preview follows the cursor

### Requirement: Scenery lands on the table
A piece from the shelf SHALL only be put on the table. A press beside the table SHALL put down nothing and keep
the preview. Place SHALL use the last spot on the table the player aimed at, or the centre of the table if there
is none.

#### Scenario: Place before aiming
- **WHEN** a player opens the shelf, has not pointed at the table, and clicks Place
- **THEN** the piece stands at the centre of the table

#### Scenario: A press beside the table
- **WHEN** a player holds a preview and presses beside the table
- **THEN** nothing is put down
