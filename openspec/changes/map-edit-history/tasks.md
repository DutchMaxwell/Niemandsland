# Tasks

This change is docs first: its validation proof is `openspec validate --all --strict`, and the loaded-map suite
(`test/e2e/e2e_loaded_map_edit_test.gd`) stays untouched. The four code pull requests below implement the change; each names this change and its task
number and does not tick this list. The last task ticks all, runs the archive and folds the requirement into the
living spec.

The host-only editing requirement is already on main; its proof is `test/e2e/e2e_host_only_map_edits_test.gd`.
It needs no code task here.

## 1. History

- [x] 1.1 Load and turn are one history step each; Undo and Redo carry table size, grid angle, deployment type and
  zones with the rest of the map. No dependency beyond this change. Proof: red on main first — load B at 30° over
  A at 0°, undo, redo, rotate and undo again; check label, slider, walls and overlay together. Neighbours:
  `map_layout*`, Disk.
- [x] 1.2 A completed rotation gesture adds one step; a gesture ending at its starting angle adds none. No
  dependency. Proof: drag the slider through several values to 30°, undo, redo; red on main first. Neighbour:
  `map_layout*`.

## 2. Resize boundary

- [ ] 2.1 A physical table size change clears both stacks, whether populated or clear; the notice stops promising
  Ctrl+Z. Depends on 1.1. Proof: red on main first — resize 6 × 4 to 4 × 4 ft both populated and clear, Undo
  cannot resurrect the old size; neighbours: `map_layout*`, Disk.
- [ ] 2.2 A replacement or resize cancels a held paint stroke or partial custom zone without a step; releasing
  afterwards changes nothing. Depends on 2.1. Proof: hold paint through a replacement, release, Undo, repeat with
  half a zone; red on main first.

## 3. Overlap

- [x] 3.1 Overlapping pieces draw decoration and walls from the winning piece per cell only; identical wall
  segments collapse to one while role, taper and sub-position stay distinct; sources stay for Undo and loaded-map
  objects return when uncovered. No dependency beyond this change. Proof: red on main first — repeat a saved ruin
  in place, put a ruin over a forest, save, reopen and paint elsewhere; count walls and trees, then move the top
  piece on the original. Neighbours: `map_layout*`, Disk.

## 4. Clear Table

- [x] 4.1 Clear Table's confirmation names what is removed and what stays (map editor terrain, deployment zones,
  generated board), points to Clear terrain, and leaves generated boards standing; cancel changes nothing.
  Depends on this change. Proof: red on main first — confirm and cancel on a loaded map with units, shelf terrain,
  objectives and a generated board; check the words against every surviving object and a still. Neighbours:
  Disk, `map_layout*`. Removes the remaining "Editing the map together" line from `docs/KNOWN_ISSUES.md` and adds
  its player sentence to the release text.
