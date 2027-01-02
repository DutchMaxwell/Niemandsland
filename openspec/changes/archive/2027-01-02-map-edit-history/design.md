# Design

## Terms

Map editor (`scripts/map_layout.gd`), history step, map load, grid rotation, physical resize, overlap, loaded
map, generated board, Clear Table and host as used by the table. A history step is one entry that the editor's
Undo and Redo buttons walk; one player action adds at most one. The map's source is the placed pieces, painted
cells, free walls, loaded map, objectives and deployment state; the drawn cells, wall segments and objects are
derived from it.

## What exists on main eec09ac60

- `_snapshot` and `_apply_snapshot` do not carry table size, grid rotation or deployment type on both sides of
  history. A load attaches table size and rotation only to the replaced snapshot, so the current side lacks
  them on redo. The grid rotation slider has no history step at all.
- `set_table_size` records the old map as an undo step and its notice promises Ctrl+Z. That crosses a physical
  resize, where absolute grid cells no longer mean the same table.
- `_rebuild_derived` lets later pieces overwrite shared cells, but appends every piece's decoration and wall
  segments. Overlapping pieces therefore draw trees and walls twice. Loaded-map objects already wait under a
  covering piece and return when it goes.
- Clear Table's confirmation says it removes every model, army and terrain piece and cannot be undone, while the
  map editor's terrain stays and is removed by Clear terrain in the editor. Mission objectives are cleared; a
  generated board stays.
- Only the host can edit the map in an online room. The code and its end-to-end test are on main, but the rule is
  not in a living spec.

## Decisions

1. One history step covers one accepted load or one completed grid rotation gesture. Undo and Redo restore the
   whole visible map state together: table size where the step carries one, grid angle, deployment type and
   zones, pieces, cells, walls, loaded map and objectives. A refused or cancelled load adds no step and keeps both
   stacks. A rotation gesture that ends at its starting angle adds no step.
2. A physical table size change is a history boundary: both stacks clear, whether the map was populated or already
   clear. No Undo or Redo can bring back the old size or the map that stood on it. Replacement cancels a held
   paint stroke or partial custom zone without adding a step; releasing it afterwards changes nothing.
3. Overlap is resolved in the derived view without deleting sources. On a shared cell the top piece (the later
   placed one) decides the cell's terrain and decoration; a lower piece or the loaded map keeps its source and
   returns on the cells it wins again when the top piece moves or is removed. Identical wall segments produced by
   overlapping pieces appear once; segments that differ in role, taper direction or sub-position remain distinct.
   Loaded-map objects hidden under a piece return when the covering cell is free.
4. Clear Table removes models, armies, markers, loose table pieces and mission objectives, and keeps the map
   editor's terrain, deployment zones and a generated board. Its confirmation names that boundary and points to
   Clear terrain in the map editor. Cancel changes nothing. The current map editor look and shortcuts stay as they
   are.
5. In an online room only the host edits the map. A guest's map editor button is disabled with the tooltip
   "Only the host edits the map."; a guest's open editor closes without sending anything and tells the player why;
   mission picks still open for a guest and reach the host. The host ignores any terrain layout sent by a guest.

## Module structure

- `map_layout._snapshot` and `_apply_snapshot` are the single history boundary: one dictionary holds the complete
  source and the fields Undo and Redo must restore. Load, the end of a rotation gesture, a stroke, a zone vertex,
  an objective change and Clear terrain each add at most one entry there.
- `map_layout._rebuild_derived` and `terrain_prefabs` derive winning cell terrain, decoration and deduplicated
  wall segments from the sources; the sources stay untouched for Undo and for the next rebuild.
- `main._on_clear_all` and `_do_clear_all` own the Clear Table words and keep the generated board and editor
  sources. The host map-edit door in `main` and `network_manager` stays as it is; this change only records its
  requirement.

## Risks

- History and the resize boundary change what Undo can restore; a resize now deliberately loses the old map from
  history. Two-way door, small blast radius: in-memory editor history only, no save or map file changes. The
  clearing notice must stop promising Ctrl+Z.
- Collapsing overlap changes derived tree and wall counts and the flat lists written for older readers, so older
  saved games and map files keep a stable shape. Two-way door, medium blast radius: map editor, derived counts
  and saved tables.
- Clear Table words touch a table-wide action, and the host rule is already live. Two-way door, small to medium
  blast radius: the confirmation text and the editor's existing online door; no new network traffic.
