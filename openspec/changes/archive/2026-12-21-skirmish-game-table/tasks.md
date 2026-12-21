# Tasks

Each task is one pull request to main, never stacked. Every task that changes the look ends with real Godot stills of
both boards (Tiefwerk and ruin town, seed 7) at Medium and Ultra from the same cameras before and after: a high
overview that shows the whole table and its fade, the start view and a player-height view, plus the frame time on the
integrated GPU.

## 1. Game table

- [x] 1.1 Texture sets: `weathered_brown_planks` and `metal_plate_02` (CC0, Poly Haven, 2048 px) packed into the ruin
  town and Tiefwerk kits with source, licence and size; the upload list for the lead; hashes after the upload. Proof:
  loader tests with a stub cache. Depends on nothing. (done: #5253; ruin-town set `old_wooden_floor_02`, graded)
- [x] 1.2 The game table in `BoardgenSetting` for both themes at every preset: the plane and its shader (texture at real
  scale, fade band, no fog), the black background with the sky kept as the ambient source, the battle world hidden;
  the surround plane no longer built; the flat-tone fallback while the kit is not cached. The hall and the square are
  no longer built but still in the tree. Proof: tests red on main (the setting at Medium, no plinth, no backdrop, the
  background black, the background restored when the board leaves), the stills, a board-only luma check (setting
  hidden) before and after, the frame time. After 1.1. (done: #5253)

## 2. Glossary

- [x] 2.1 The glossary gains "game table" and "fade band"; "venue" goes. Proof: the glossary check. Parallel to 1.2.

## 3. Removal

- [x] 3.1 Delete the undercity hall, the town square, the venues, their kit entries, the floor shader, the surround
  plane, their tests and the `boardgen/venues` switch; delete the folder of `small-tables-in-venues`; archive this
  change. Proof: the full suite, no `SCRIPT ERROR`, the stills unchanged against 1.2. After 1.2 and 2.1.
