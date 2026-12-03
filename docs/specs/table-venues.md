# Spec: the small-system tables stand in a venue (workshop and tavern)

Status: draft, waiting for the direction go (concept stills from a local kitbash: real-size rooms, Poly Haven
props, the cutaway; nothing of it committed). Replaces the two settings of
`docs/specs/skirmish-table-surroundings.md` (the undercity hall and the town square): the maintainer did not like them.

## Goal

A game of Grimdark Future: Firefight or Age of Fantasy: Skirmish looks like a real tabletop game night: the 4 x 4 ft
table is a piece of furniture standing in a room, and the camera is inside that room.

- Firefight (the generated Tiefwerk board, `BoardgenTheme.DEEPWORKS`) stands in a **workshop**: concrete floor, block
  walls, steel ceiling beams, workbenches with vices, a pegboard of tools, shelves with boxes, a tool chest, a drill
  press, barrels, strip lights and caged lamps - a hobby garage that fits the industrial board.
- Skirmish (the generated ruin town, `BoardgenTheme.RUIN_TOWN`) stands in a **tavern**: plank floor, timber-framed
  plaster walls, ceiling beams, a fireplace, tables and benches, barrels, a bar counter with jugs and a cabinet,
  candle chandeliers and lanterns.

Done when, at High and Ultra, the acceptance stills show the table as furniture in its room from the start, low and
wide cameras, Medium and below look exactly as today, and the perf budget holds.

## Non-goals

- No rule, collider, LOS volume, save field or network message. The venue is display only and never saved.
- No change at Medium, Low or on the web (Compatibility renderer): they keep today's look (no setting).
- No change to the battle tables (GF / AoF 6 x 4 ft and up) or their biome worlds.
- No animated life (no people, no flickering shadows) in this pass; the fireplace light may pulse (one light energy).
- No player choice of venue in this pass (by theme only; a venue option is a later ticket if wanted).

## What changes in the code (survey, origin/main 69829a09b)

Today `BoardgenSetting.make(theme, table_feet, seed)` (`scripts/boardgen_setting.gd`) builds `TableSetting` under the
board: `Plinth` (29 cm stone box), `Floor` (a 120 m plane at y -0.34 with `shaders/tiefwerk_setting_floor.gdshader`)
and `Backdrop` filled by `BoardgenSettingUndercity.build` or `BoardgenSettingTown.build` (8x-scale kit modules as
MultiMeshes). It is shown when `shown_at(preset, renderer)` (High / Ultra, Forward+), follows `settings_applied`,
and hides the town's plank `Surround` while shown. `BoardgenGreybox.attach` builds it (`with_setting`), the setup
preview skips it.

The venue keeps that frame and swaps the content:

- `kind_for(theme)` returns `"workshop"` (Deepworks) or `"tavern"` (RuinTown); constants `WORKSHOP`, `TAVERN` replace
  `UNDERCITY`, `TOWN`. The node stays `TableSetting` under the board (it comes and goes with the board), the
  `shown_at` gate, the `settings_applied` refresh and the Surround hand-off stay as they are.
- `Plinth` -> `TableFurniture`: the table as furniture - a frame under the board and four legs; the frame covers the
  board's whole footprint incl. the deployment strips and trays beside the table (the board's AABB + 6 cm; the concept
  frame of table + 6 cm left the strips hanging in the air), 8 cm deep, (workshop: steel box section 6 cm, dark grey metal; tavern: oak 12 cm, trestle-style). The shared
  `TableWorld.make_plinth` stays for the battle tables.
- `Floor` -> the room shell (`Room`): floor, four wall groups, ceiling group, built from boxes with UVs (no
  triplanar), drawn with the venue's texture sets. Floor at **y -0.80** (real table height: top of the board at 0,
  floor 80 cm below; today -0.34). Beyond the room an exterior floor plane (the existing dark fading floor shader,
  unshaded) so no void shows from far cameras.
- `Backdrop` -> `Props`: a pure seeded plan per venue (`BoardgenVenueWorkshop.plan(seed)`,
  `BoardgenVenueTavern.plan(seed)`) -> module -> transforms, drawn one MultiMesh per module per surface. Deletes
  `boardgen_setting_undercity.gd` and `boardgen_setting_town.gd`.
- `Lights`: the venue's own warm lights (see Lighting).
- `Cutaway`: the per-frame wall / ceiling hide (see Camera).
- The venue's meshes go on their own render layer `VENUE_LAYER` (a free bit beside `BoardgenMood.BOARD_LAYER`).

## Scale

1 unit = 1 m, real furniture sizes. The board is 1.22 x 1.22 m with its top at y 0.

| | workshop | tavern |
|---|---|---|
| room (inside) | 9.2 x 7.2 m, ceiling 3.4 m above the floor | 10 x 8 m, ceiling 3.0 m, beams 0.26 m below |
| free ring round the table | 1.4 m from the table edge (only two stools) | 1.4 m (two stools) |
| props | along the walls, 0.3-1.2 m deep | along the walls, tables and benches 1 m out |
| hanging lights | over the workbenches, never over the table; in the group of the nearest wall (they hide with it) | chandeliers off the table axis (>= 1.6 m out) |
| over the table | a flush ceiling strip light (>= 2.4 m above the board) | a flush ceiling lantern (>= 1.9 m above the board) |

Nothing hangs over the table: the top-down camera (pitch -80, zoom up to 7 m) stands above it.

## Camera (checked against `scripts/camera_controller.gd`)

Limits today: zoom 0.06-25 m, pitch -10 to -80 degrees, pan unbounded. A generated board starts at the table
diagonal x 0.70 (`BoardgenGreybox.VIEW_FACTOR`) with its tilt; the capture cameras are `start` (-45, x 0.95 = 1.64 m:
camera 1.16 m above and 1.16 m out of the table centre), `low` (-12, x 0.55 = 0.95 m: 0.20 m above, 0.93 m out) and
`far` (-25, x 2.4 = 4.14 m: 1.75 m above, 3.75 m out). Start and low lie well inside both rooms; `far` lies just
beyond the workshop's short wall. Zoom 25 m at pitch -10 puts the camera 24.6 m out, far outside any real room.

Answer: a **dollhouse cutaway**, no camera limit change by default.
- Each wall group (the wall and every prop that stands against it) hides while the camera is beyond the wall's inner
  plane minus 0.3 m; the ceiling group (ceiling, beams, hanging lights) hides while the camera is above the ceiling
  minus 0.2 m. Five comparisons per frame in `_process`, only while the venue is visible.
- From far out the room reads as a lit diorama box on a dark exterior floor, open to the camera side.
- The camera can pass through a prop near a wall when panned there; accepted (props are display only).
- Open decision D1: cap `max_zoom` while a venue is shown (proposal 7 m) so the room fills the view at the widest zoom.

## Lighting

The board's look stays as it is: `BoardgenMood` (Tiefwerk light look, SSAO, model fill) and the town dusk keep
lighting the board and the models; the readability gates stay valid. The room is lit separately:

- The sun and the model fill skip `VENUE_LAYER` (light cull mask), so no daylight falls inside a closed room; the
  room gets the environment's ambient plus its own lights.
- Venue lights light only `VENUE_LAYER` (their cull mask), so the board's look does not change. Workshop: 2 strip
  lights (cool white, 0.6), 2 caged lamps over the benches (warm, 1.2), 1 over the table (warm, 0.8). Tavern:
  fireplace (orange, 2.5, slow pulse), 2 chandeliers (warm, 1.4), 2 table lanterns (0.7), 1 over the table (0.8).
  At most 6 OmniLights per venue, **no shadows**, range <= 4.5 m; emissive materials for flames, bulbs and windows.
- Open decision D2: should the lamp over the table also warm the board (cull mask incl. BOARD/MODEL layers)? It reads
  more like a game night but changes the board's look and needs the readability gate re-run. Default: no.
- Cost: Forward+ clustered lights without shadows cost per lit pixel; 6 small-range lights on a mostly wall-filled
  view are estimated at 0.1-0.3 ms. No shadow-casting venue light (an omni shadow is a 6-face cube map, ~0.5-1 ms).
- Venue meshes cast no shadows, GI off (as the settings today).

## Assets: procedural vs sourced

**Procedural (in code, no download):** the room shell (floor, walls, ceiling, beams, door frame), the table
furniture, the pegboard and its tool silhouettes, the workbench tops, the fireplace masonry and its fire, the bar
counter, crates and simple shelves. Each is boxes with UVs on a texture set; while a texture set is not cached it
draws in a flat tone of that set.

**Sourced:** hero props whose shape a box cannot fake. All candidates are **CC0 (Poly Haven)**: no attribution
required; recorded anyway in the manifest (`source`, `licence`) and in this spec. Sizes are the 1k glTF with
textures; the shipped GLB re-packs them (512 px for small props) and is expected at about 40-60 % of these.

Workshop models: `bench_vice_01` 2.4 MB, `metal_tool_chest` 2.4, `drill_press_01` 4.0, `tool_cart` 3.2,
`hanging_industrial_lamp` 3.2, `mounted_fluorescent_lights` 1.9, `Shelf_01` 0.6, `WoodenTable_03` 0.6,
`cardboard_box_01` 2.2, `Barrel_01` 0.7, `metal_stool_01` 2.3, `ladder_sectioned_01` 2.6 (sum 26.1 MB).
Tavern models: `Barrel_02` 0.4, `barrel_03` 0.6, `WoodenTable_01` 0.6, `round_wooden_table_01` 0.6,
`painted_wooden_bench` 2.0, `WoodenChair_01` 1.1, `folding_wooden_stool` 2.3, `lantern_chandelier_01` 1.5,
`Lantern_01` 1.4, `jug_01` 1.2, `metal_jug` 1.8, `GothicCabinet_01` 1.0, `painted_wooden_shelves` 2.1 (sum 16.6 MB).
Texture sets (diffuse + normal + roughness, 1k jpg): workshop `garage_floor` 1.7, `concrete_block_wall` 2.1,
`corrugated_iron` 1.9; tavern `dark_wooden_planks` 2.0, `beam_wall_01` 0.4, `castle_brick_01` 2.0, `rough_wood` 1.6
(sum 11.7 MB). URLs: `https://polyhaven.com/a/<id>`, files via `https://api.polyhaven.com/files/<id>`.

Survey of other sources (all reachable on 03.12.): Kenney (Furniture Kit, CC0, low-poly, too toy-like next to the
PBR board), Quaternius (Medieval Village, Fantasy props, CC0, stylised), KayKit (Furniture Bits, CC0, stylised),
ambientCG (CC0 textures, an alternative to the Poly Haven sets). Not used: the stylised packs clash with the PBR
kits. Gaps in Poly Haven: no tankard and no fireplace (a jug stands in; the fireplace is procedural).

**Delivery:** like the Tiefwerk and ruin-town kits - a new manifest `assets/venue_manifest.json` (models + sets,
content-addressed on R2 under `terrain-source/venues`), fetched on demand by `BoardgenKit`-style loading, with the
procedural fallback until cached. Agents may not upload to R2: the lead uploads the packed files (ticket 3 lists
them with source URL, licence and size). The concept stills used the raw 1k files locally; nothing sourced is
committed to the repo.

## Perf budget

Reference: today's setting at High (the undercity hall / the town square, origin/main 69829a09b), same board, same
camera. Budget for the venue against it:
- at most **+0.5 ms median GPU** and **+60 draw calls** at the `start` and `low` cameras;
- measured ABAB, 3 rounds (`setting=today` / `setting=venue`), on a quiet laptop (`others` = 0 in every row), with
  `tools/boardgen/table_setting_capture.gd perf=1`; the paired difference per round, the mean and the worst round
  reported.

Estimate: one MultiMesh per module surface: about 12-14 modules x 1-2 surfaces + 8 shell boxes + table = about 30-40
draw calls in the colour pass (today's hall +19, square +46 over no setting), so the workshop is about +15-25 over
the hall and the tavern about +0 over the square; shadow pass +0 (no venue shadows). GPU: the room covers the
screen with lit PBR walls where today there is sky and an unshaded floor: estimated +0.2-0.5 ms. Levers if over:
fewer lights, the far walls unshaded with baked tone, 512 px sets, LOD (`visibility_range_end`) on small props.

## Acceptance

1. Stills at 1920 x 1080, High and Medium, cameras `start`, `low`, `wide` (`far`), Firefight and Skirmish, under
   `~/nml-mission/venues1203/`: at High the table stands as furniture in its room, no void in `start` / `low`, the
   cutaway open towards the camera in `wide`; at Medium the boards look as before.
2. Perf rows within the budget above (ABAB x 3, quiet).
3. No `SCRIPT ERROR` in any run.
4. gdUnit (`test/boardgen_setting_test.gd`, extended):
   - `kind_for`: Deepworks -> workshop, RuinTown -> tavern, anything else -> "" (RED on main: undercity_hall).
   - A Tiefwerk and a town board each carry `TableSetting` with `TableFurniture`, `Room` (`Wall_px/nx/pz/nz`,
     `Ceiling`), `Props` and `Lights`; it leaves with the board.
   - Room floor at -0.80; every prop inside the room and outside the table + 1.4 m ring (except the two stools);
     nothing in the ceiling group lower than 1.8 m above the board within 1 m of the table axis.
   - Cutaway: camera beyond +x wall -> `Wall_px` hidden, others shown; camera above the ceiling -> `Ceiling` hidden.
   - No `CollisionObject3D`, no shadow-casting light, at most 6 lights, every venue light's cull mask = VENUE_LAYER.
   - Plans pure and seeded; at most the budgeted number of MultiMeshes.
   - Shown only at High / Ultra; Medium hides it and shows the town's Surround again (as today).

## Open decisions (lead / maintainer)

- D1: cap `max_zoom` while a venue is shown (proposal 7 m) - or keep 25 m with the dollhouse view. Default: keep.
- D2: the lamp over the table lights the board too (more mood, re-run the readability gate) - default: no.
- D3: R2 upload of about 45-55 MB raw (expected 20-30 MB packed) of CC0 models and textures by the lead (ticket 3).

## Tickets (one PR each, to main, never stacked)

1. This spec (concept stills from a local kitbash, outside the repo).
2. Venue skeleton: `kind_for` -> workshop / tavern, `TableFurniture`, `Room` shell (procedural, flat tones), floor
   at -0.80, exterior floor, `VENUE_LAYER`, the cutaway; the undercity / town backdrops removed. Tests above except
   props and lights.
3. Venue kit: `assets/venue_manifest.json` + loader (the `BoardgenKit` pattern), texture sets on the shell; the
   packing script for the lead (Poly Haven 1k -> GLB, 512 px small props), the upload list. Waits for the lead's R2
   upload before the manifest gets its hashes.
4. Workshop props + lights: the pure plan, MultiMesh builder, procedural pegboard / benches, box fallback.
5. Tavern props + lights: the pure plan, builder, procedural fireplace / counter, box fallback, fire pulse.
6. Acceptance run: the capture tool's same-run A/B learns the venue (today's setting rebuilt for the `off` arm or a
   stored baseline manifest from origin/main 69829a09b), stills, ABAB x 3 perf rows, tuning to the budget; the old
   spec marked superseded.
