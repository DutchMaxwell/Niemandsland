# Map edit history and Clear Table on a loaded map

## Why

The map editor's Undo and Redo do not yet describe one history of the map a player sees. A map load and the
grid rotation slider restore different fields on the way back and forward, a table size change still promises
an undo back to the old size, overlapping pieces draw every decoration and wall twice, and Clear Table's
confirmation says it removes every terrain piece even though the editor's terrain stays. In an online room only
the host may edit the map, and that rule has no living requirement yet.

## What Changes

- The editor keeps one history step per accepted map load and one per grid rotation gesture. Undo and Redo
  restore the complete visible map state together.
- A physical table size change clears both history stacks. No Undo or Redo crosses that boundary, and a pending
  stroke or partial zone ends at a replacement without adding a step.
- Where pieces overlap or cover loaded-map terrain, the top piece wins the shared cells. Decoration and walls
  come from the winning source only, identical wall segments collapse to one, distinct ones survive, and a
  covered source returns when it is uncovered.
- Clear Table names what it removes and what it keeps: models, armies, markers, loose table pieces and mission
  objectives go; the map editor's terrain, deployment zones and a generated board stay. Clear terrain in the
  map editor removes the map terrain.
- Only the host edits the map of an online room. A guest keeps mission picks but cannot replace the host's map.

## Capabilities

### New Capabilities

- `table-setup/map-editor`: map edit history, the resize boundary, overlapping terrain, Clear Table's boundaries
  and host-only map editing in an online room.

### Modified Capabilities

- none

## Non-goals

Concurrent map editing and revisions, copied objects and save fields, a new map file version, and a change to
the map editor's look. The Clear Table words are the only player-visible text changed by the code tasks.

## Impact

`scripts/map_layout.gd`, `scripts/terrain_prefabs.gd`, `scripts/main.gd`, `scripts/network_manager.gd` and their
tests; `docs/KNOWN_ISSUES.md` loses the Clear Table line when its code task lands. No save or map file format
change.
