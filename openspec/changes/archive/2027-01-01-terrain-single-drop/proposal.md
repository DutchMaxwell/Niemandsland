# One pick puts down one piece of scenery

## Why

The scenery shelf's preview stays in the hand after the piece is down, and it stays after the shelf is gone. A
player who drags the new piece puts down a second one, and a click after Terrain Mode is off or in the map editor can
still drop scenery. Place can also drop a piece beside the table.

## What Changes

- One pick puts down one piece. After a drop the hand is empty; the same entry can be picked again at once.
- The preview is in the hand only while the shelf is open and the table takes input.
- A piece is only put on the table. A press beside the table drops nothing. Place uses the last spot aimed at on
  the table, or the centre.

## Capabilities

### New Capabilities

- `table-setup/scenery-shelf`: picking, putting down and dropping the preview of a scenery piece.

### Modified Capabilities

- none

## Non-goals

A change to the shelf's look, texts, catalogue or biomes, dragging pieces already on the table, and terrain from
the map editor.

## Impact

`scripts/sandbox_placement_ghost.gd`, `scripts/sandbox_terrain_shelf.gd`, `scripts/object_manager.gd` and their
tests; `docs/KNOWN_ISSUES.md` loses the scenery shelf line. No save or network format change.
