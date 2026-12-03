# Spec: the small-system boards stand on a table in a fitting setting

Status: draft, built in small steps. Grimdark Future: Firefight (the generated Tiefwerk board) and Age of Fantasy:
Skirmish (the generated ruin town) get what the Grimdark Future and Age of Fantasy battle tables already have: the
board stands on a game table, and the table stands in a world round it. The Firefight table stands in an undercity
hall, the town table on a medieval town square.

## What is there today (survey, origin/main 9c13d425c)

**The battle table (GF / AoF, 6 x 4 ft and up).**
- `scripts/table.gd`: the table top (`TableMesh`, the battlemap of the biome) and four rim boxes (the frame; its look is
  the Table frame option, `GraphicsSettings.table_frame_material`).
- `scripts/visual/table_biome_presenter.gd` + `grassland_reference.gd`: the biome dressing of the table top (Medium and up).
- `scripts/visual/table_world.gd` (`TableWorld`, built by `GrasslandReference._sync_world`, **High and Ultra only**,
  `GraphicsSettings.world_enabled`): the world round the table -
  - `WorldPlinth`: one box under the table, table + 6 cm, 29 cm high, dark stone - the "game table" the board stands on;
  - `WorldGround`: one 100 x 100 cell height mesh, 36 m across (x table scale), hills rising from 2.2 m out, biome textures;
  - 84 grove trees (the biome's production tree LODs) on a 5-10 m ring, 0.85-1.75 m high - the world is at diorama
    scale, not miniature scale: a tree is as tall as the table is wide;
  - the world sky (`shaders/visual/table_world_sky.gdshader`, tinted per biome, follows the mood) and a cloud spot light.
  No collider anywhere; GI off on the world parts.
- Medium and below: no world - the table top in the star sky (measured: no rim or plinth shows at Medium either).

**The small-system boards (4 x 4 ft).** `main.apply_generated_board` lays a `BoardgenGreybox` on the 4 x 4 ft table
(`BoardgenGreybox.attach`, the board is a child of the table, it covers the whole table top; the rim stays).
- Tiefwerk (`BoardgenTheme.DEEPWORKS`): the board joins `hides_table_landscape` - no dressing, no world. The board
  floats in the star sky on the table rim at every preset.
- Ruin town (`BoardgenTheme.RUIN_TOWN`): the board joins `hides_table_world` (dressed table, no world) and carries a
  `BoardgenSurround`: a plane 36 in beyond the board on every side, dark planks fading into the town's dusk sky; past it, an empty blue-grey void to the horizon.
- Neither has a plinth, a floor or anything at the horizon.

**The kits.** Both boards draw authored kit modules delivered on demand from R2 (`BoardgenKit`, manifests
`assets/tiefwerk_manifest.json`, 32 models, sets painted_steel / rusted_plate / concrete / roof_slab;
`assets/ruintown_manifest.json`, 107 models, 13 texture sets). A module is null until cached; every caller keeps a
procedural fallback (`BoardgenLandmarks`: tanks, cranes, pump houses as instanced primitives; the greybox houses).

## Goal

At High and Ultra a Firefight or Skirmish board stands on a plinth table inside a setting of its own theme, the way a
battle table stands in its biome world: no void, no visible edge of the world from any camera the player can reach.
Done when the acceptance stills below show it and the perf budget holds.

## Non-goals

- No rule, collider, LOS volume, save field or network message. The setting is display only and never saved.
- No new assets and no R2 upload: the setting reuses the cached kit modules and procedural shapes.
- No change to the battle tables (GF / AoF) or their biome worlds, other than sharing the plinth recipe.
- No setting at Medium, Low or on the web (Compatibility renderer): they keep today's look, as the battle tables do.
- No animated life (no moving cranes, no townsfolk) in this pass.

## How a setting is chosen

By the **board's theme**, never by the table biome (the small systems are losing their biome step,
lane `fix/setup-small-systems-no-biome`):

    BoardgenSetting.kind_for(theme) -> "undercity_hall" (Deepworks) | "town_square" (RuinTown) | "" (anything else)

The setting is a child of the board (`TableSetting`, built in `BoardgenGreybox.attach` beside today's Surround), so it
comes and goes with the board; nothing in the presenter or the biome code learns about it. It is shown when
`GraphicsSettings.world_enabled(current_preset)` and the renderer is Forward+, and follows `settings_applied`.
While it is shown the town's `Surround` plane is hidden (the setting's floor takes its place).

## The two settings

Shared skeleton (one script, two plans):
- `Plinth`: the battle table's plinth recipe, shared (`TableWorld.make_plinth(size_m, material)`): the 4 x 4 ft table
  + 6 cm, 29 cm high. Undercity: dark painted steel with a rusted-plate look; town: dark oak with a stone foot.
- `Floor`: one flat plane 60 m across, 0.34 m under the table top (the TableWorld ground's base height), one shader,
  fading into the setting's haze far out so no edge shows. Undercity: concrete deck with drain lines; town: cobbles
  round the table, flagstones further out (the kit's `concrete`, `cobbles`, `flags` sets when cached, a flat tone when not).
- `Backdrop`: pieces on rings round the table at the world's diorama scale (a house or a tank about as tall as the
  table is wide), every module drawn as one MultiMesh per module, shadows cast only inside 4 m.
- No collider anywhere in the subtree, GI off (as TableWorld).

**Undercity hall (Firefight).** Ring 1 (2.5-5 m): tank clusters (`tank_shell`, `tank_catwalk`, `tank_lid_*`), pump
units, pipe runs with elbows, flanges and valves on the floor, two crane masts with jibs over the table, caged lamps.
Ring 2 (6-12 m): a hall wall of procedural concrete piers and rusted plate bays with exhaust stacks above it, gantries
(`rail_span`, `rail_post`) between the piers. Above: no ceiling geometry; a dark smog sky (the world sky shader with a
rust-brown tint, no stars) and the board's own haze, so the hall reads as an undercity cavern. Light: at most two warm
OmniLights on lamps in ring 1 (no shadow), the board's own BoardgenMood light stays.

**Town square (Skirmish).** Ring 1 (3-6 m): house rows facing the table (`dr_house_*` facades, `dr_gable_*`, roofs
`dr_roof_*`, chimneys), a well or fountain (`dr_fountain`), lamp posts (`dr_lamp_post`), cart, barrels, crates
(`dr_junk_*`), weeds along the house feet (`dr_veg_*`). Ring 2 (8-14 m): the town wall with towers (`dr_twall_*`,
`dr_tower_*`, `dr_merlon_run_*`) closing the square, one taller silhouette (a tower with `dr_tower_cap_slate`). Sky: the
town's own dusk (BoardgenTownDressing.dusk), unchanged; lit windows (`dr_house_tb_window_lit`) give the warm points.

**Asset gap.** Nothing must be bought, generated or uploaded.
- Undercity: the kit has machinery (tanks, cranes, pipes, rails, lamps) but no architecture - no hall wall, pier, vault
  or large door. These are procedural boxes drawn with the kit's `concrete` / `rusted_plate` / `painted_steel` sets
  (triplanar), as the board draws its tier walls.
- Town: complete for a square (facades, gables, roofs, wall, towers, props, plants). A distant skyline (spire,
  castle) is not in the kit; ring 2's tallest tower stands in for it.
- Offline or kit not yet cached: the procedural fallbacks (BoardgenLandmarks primitives for the undercity, greybox
  houses with prism roofs for the town) - the setting never waits for a download.

## Camera limits

The camera reaches zoom 0.06-25 m and pitch -10 to -80 degrees (`camera_controller.gd`). At pitch -10 and 25 m the
camera stands 4.3 m up and 24.6 m out, looking at the horizon. The floor reaches 30 m from the centre and fades into
haze; ring 2 closes the view at 6-14 m (as TableWorld's hills do from 2.2 m out); nothing is placed within 2 m of the
table centre line of the default start view's near edge, so the start view shows the board, not a wall.
No camera limit changes.

## Perf budget

Reference: the battle table's own world. Measured with `tools/boardgen/table_setting_capture.gd` (laptop, 1920 x 1080,
300 frames, no other Godot running, 03.12., origin/main 9c13d425c), median GPU ms / draw calls:

| table | camera | High | Medium | High - Medium |
|---|---|---|---|---|
| GF 6 x 4 urban_ruins (TableWorld at High) | start | 10.33 / 3000 | 8.12 / 2976 | +2.21 / +24 |
| | low | 12.04 / 3481 | 9.08 / 3400 | +2.96 / +81 |
| Firefight, Tiefwerk seed 7 (no world) | start | 11.80 / 3191 | 9.54 / 3191 | +2.26 / 0 |
| | low | 11.19 / 2386 | 9.01 / 2386 | +2.18 / 0 |
| Skirmish, ruin town seed 7 (no world) | start | 9.88 / 3244 | 6.85 / 3244 | +3.03 / 0 |
| | low | 10.51 / 3178 | 7.52 / 3178 | +2.99 / 0 |

The preset step alone costs about 2.2 ms on the Tiefwerk board (no world). So the battle table's world costs about
nothing and +24 draw calls at the start camera, and about +0.8 ms and +81 draw calls at the low camera (hills and
groves in view).

Budget for the setting at High, against the same board without it (the battle world's own share):
- start camera: at most +0.5 ms median GPU and +60 draw calls;
- low camera: at most +0.8 ms median GPU and +80 draw calls;
- shadows cast only inside 4 m; no new texture sets (the kit's sets are already resident for the board).

Estimate: undercity about 25 module MultiMeshes + 12 pier boxes + floor + plinth = about 40 draw calls in the colour
pass and fewer in the shadow pass; town about 35 module MultiMeshes + floor + plinth; about +0.2-0.4 ms GPU.

## Acceptance

1. Stills at 1920 x 1080 (`table_setting_capture.gd`, cameras `start`, `low`, `far`, presets High and Medium) for GF
   6 x 4 (reference), Firefight and Skirmish, before and after, under `~/nml-mission/skirmroom1203/`: at High the
   board stands on a visible plinth in its setting, no void and no world edge in `low` and `far`; at Medium the boards
   look as before.
2. Perf rows in the capture manifest within the budget above.
3. No `SCRIPT ERROR` in any run.
4. gdUnit:
   - `kind_for`: Deepworks -> undercity_hall, RuinTown -> town_square, anything else -> "".
   - A Tiefwerk board and a town board each carry `TableSetting` with `Plinth`, `Floor` and `Backdrop`; it leaves with
     the board (RED on main: no such node).
   - No `CollisionObject3D` in the setting.
   - The plans are pure and seeded: same layout -> same pieces; every backdrop piece lies outside the table plus 0.5 m
     and inside 30 m; at most the budgeted number of MultiMeshes.
   - Shown only at High / Ultra; a preset change to Medium hides it and shows the town's Surround again.

## Tickets (one PR each, to main, never stacked)

1. This spec + the capture instrument `tools/boardgen/table_setting_capture.gd` + the before stills and perf rows.
2. Shared plinth: `TableWorld.make_plinth(size_m, material)`, TableWorld uses it (no visual change; test the box size).
3. `BoardgenSetting` skeleton: `kind_for`, the `TableSetting` node with Plinth + Floor in `BoardgenGreybox.attach`,
   the High / Ultra gate on `settings_applied`, the town's Surround hidden while shown. Waits for the no-biome lane to
   merge (both touch `attach`).
4. Undercity hall backdrop: the pure plan + the MultiMesh builder from the Tiefwerk kit, procedural piers and wall,
   the BoardgenLandmarks fallback, the smog sky tint.
5. Town square backdrop: the pure plan + builder from the ruin-town kit, the greybox fallback.
6. Acceptance run: after stills, perf rows, tuning counts to the budget.
