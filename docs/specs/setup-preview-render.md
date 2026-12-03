# Spec: a real top-down render of the table in the setup preview

Status: proposed. Replaces the schematic picture on the rail of step 05 "Lay out the table" (`LayoutPreview`)
with a picture of the 3D table the player will get, for every game system.

## Goal

The picture on the rail is the actual table seen from straight above: the biome's ground, the terrain models, the
generated board with its kit. It is built in the background and cached per layout. Until it is ready (and whenever
it cannot be made) the picture shows today's schematic. Deployment zones and objective marks are drawn on top of
the render in 2D, so they stay exact and change without a new render. "Generate again" (button and `G`) stays
responsive: a press is never blocked by a render.

Done when: the three reference tables (4 x 4 ft Tiefwerk, 6 x 4 ft Grimdark Future jungle, 4 x 4 ft Age of Fantasy:
Skirmish ruined town) show their render on the rail; ten fast presses of "Generate again" each change the schematic
at once and only the last layout is rendered; the headless test suite stays green with the schematic.

## Non-goals

- The ready-made table ("Ruined Borderland", way `theme`): it already shows a picture (`THEME_PICTURE`). Unchanged.
- Units, mist, fires, lights of the mood, the table frame and anything beyond the table edge.
- Making the table itself build faster. Two costs found by the spike belong to the board generator and get their own
  tickets (see Risks): the town dressing merge and the thread safety of the board build.
- A render inside the layout editor or at the table.

## Terms

- **Render**: one orthographic frame of the preview stage from straight above, as an `ImageTexture`.
- **Preview stage**: a 3D scene in a `SubViewport` with its own world: the scene contract the biome presentation
  reads (`MenuBattlefield` already supplies it for the menu backdrop): `Table` (with `TableMesh`, `GrassField`),
  `WorldEnvironment`, `DirectionalLight3D`, `FillLight`, `CameraPivot/Camera3D`, `ObjectManager`,
  `TerrainOverlay`, `lighting_controller`, `terrain_overlay`, `object_manager`.
- **Placeholder**: today's schematic drawing of `LayoutPreview`, shown while no render for the current key exists.
- **Overlay**: deployment bands, objective marks and the caption, drawn by `LayoutPreview` over either picture.

## Measured (spike, 03.12., laptop shared with two other Godot processes)

| table | cold | warm | longest main-thread frame cold / warm |
| --- | --- | --- | --- |
| Tiefwerk 4 x 4 (generated board) | 2.3 s | 0.19 s | 0.76 / 0.35 s |
| GF jungle 6 x 4 (auto-generated layout) | 5.4 s | 0.82 s | 4.3 / 0.78 s |
| AoFS ruined town 4 x 4 (generated board) | 40 s | 44 s | 12-37 s on the main thread; 0.3 s on a worker thread |

Memory: +0.2-0.45 GB resident per cold build, peak 1.9 GB for the whole process; the stage is freed after the frame,
one 1024 px picture is 4 MB. The spike was a throw-away tool and is not in the repository; the numbers live here.

## Module

One new module, `scripts/table_preview_render.gd` (`class_name TablePreviewRender`, a `Node`), the only code that
builds a preview stage. Narrow interface:

```gdscript
signal rendered(key: String)               # a picture for `key` is now in the cache
static func key_of(spec: Dictionary) -> String   # pure
func picture(spec: Dictionary) -> Texture2D       # the cached picture or null; null starts (or re-aims) a build
func cancel() -> void                             # drops the queued and the running build (setup closed)
```

`spec` is plain data the setup already has: `{way, feet: Vector2, biome, system, cells, walls, objects,
rotation, board}` (`board` = the `GeneratedBoard` record, `{}` off way `board`). The module knows nothing about the
setup's controls; `LayoutPreview` knows nothing about 3D.

Inside (not part of the interface):
- **Key**: `key_of` hashes `RENDER_VERSION` (a constant bumped when the look changes), way, feet, biome, and either the
  board's code (id, version, seed) or the editor layout (cells, walls, objects, rotation, sorted). Deployment type,
  zones and objectives are NOT in the key: they are the overlay.
- **Cache**: in memory, last 6 pictures (LRU, ~24 MB at 1024 px). No disk cache in this spec (ticket 7 is optional).
- **One build at a time**: a newer `picture()` for another key replaces the queued request; a running build checks a
  generation counter after every await and stops when it is stale. A build waits `DEBOUNCE_S = 0.5` s of no new
  request before it starts, so a run of "Generate again" presses builds once, for the last layout.
- **Stage**: built at its final size, the orthographic camera created at its final size before it enters the tree
  (a resized ortho camera in a `SubViewport` keeps its old size in Godot 4.6). `UPDATE_ONCE`, two
  `frame_post_draw`, `get_image()`, stage freed. Picture longer side `PX = 1024`, the table's aspect.
- **What is built**: way `board` -> `BoardgenGreybox` of the record's layout (ticket 5 moves its build onto a worker
  thread); every other way -> the terrain overlay from cells/walls/objects with the biome, then the biome
  presentation at the table tier with the density `TableBiomePresenter` would use for this table and preset, so the
  picture is the table the player gets.
- **No render**: the dummy renderer (`DisplayServer` headless), a stage that throws, or a build longer than
  `TIMEOUT_S = 90` s -> no picture; the placeholder stays. Logged once per key: `[PREVIEW] no render for <key>: <why>`.

`LayoutPreview` (existing) gains `renderer: TablePreviewRender` and draws, in order: the render (or the placeholder),
then the overlay. `SetupLayoutStep` owns one `TablePreviewRender` and calls `cancel()` when the setup closes.
`SetupLayout` gains `preview_spec() -> Dictionary` (it is the only script that reads the editor from the menu).

## Acceptance criteria

1. A layout shown for the first time shows the placeholder at once and the render when it is ready, without any
   input being blocked longer than one frame by the request itself.
2. The same layout shown again (back from another way, "Change" and back) shows its render at once (cache hit).
3. Ten presses of "Generate again" within 3 s: each press changes the placeholder in the same frame; exactly one
   build runs, for the last layout.
4. Deployment type, custom zones and objectives change the overlay without a new build.
5. Headless (tests, CI): no build, no error, the placeholder as today.
6. A failed or timed-out build leaves the placeholder and logs one `[PREVIEW]` line.
7. Memory: no more than one stage alive at a time; the stage is freed after its frame (`stage_count()` = 0 after
   `rendered`).
8. The three reference tables render (PNG proof under the PR's before/after).

## Tests

- `test/table_preview_render_test.gd` (headless): `key_of` - same spec same key, another seed / cell / biome / size
  another key, deployment and objectives no change; LRU evicts the oldest of 7; `picture()` headless returns null and
  logs no error; debounce/supersede with an injected fake builder (a `Callable` seam, the only test seam): ten requests
  -> one build of the last key; a stale build's result is dropped.
- `test/layout_preview_test.gd` (existing, extended): with a cached texture the picture draws it and the overlay; with
  none it draws the placeholder (both through `_draw` probes already used there).
- Stage contract test: the stage has every node the presentation reads (names above) - fails if `FillLight` goes.
- Proof on a display (not CI): `tools/setup_preview_shot.gd` renders the three reference tables to PNG.

## Risks

- **Town dressing merge, 18-41 s** (`BoardgenDressMesh.merge`, `SurfaceTool.append_from`). The same code runs when a
  town board is laid at the table. On the main thread it would freeze the setup for that long. Mitigation: ticket 5
  builds boards on a worker thread (main frame <= 0.3 s measured); ticket 6 hands the merge cost to the board
  generator owner. Until then the town shows the placeholder for ~40 s.
- **Board build is not thread-safe today**: it looks up autoloads (`GraphicsSettings`, the rules registry) from
  `BoardgenGreybox._settings`, `BoardgenKit.usable`, `BoardgenTownKit.active`, `BoardgenTownLife.apply_settings`,
  `BoardgenDress.build` - 28 errors in the spike. Ticket 5 resolves them on the main thread before the build.
- **Main-thread hitch of the generated way**: 0.8 s warm, 4.3 s on the first build of a session (models load, first
  pipelines). Mitigated by the debounce (the hitch only lands after the player stopped pressing) - not removed.
  Splitting the overlay build over frames is a follow-up if players report it.
- **Memory on average PCs**: +0.2-0.45 GB while a stage lives. One stage at a time, freed at once; LRU 6 pictures.
- **Ortho camera resize** (Godot 4.6): created at final size, never resized; a new size = a new stage.
- **Two lanes change the same card** (objective marks in the right place; the small systems' steps): this spec only
  starts code after both are on main and keeps their drawing as the overlay.

## Tickets (each one PR to main, <= ~300 changed lines, a test red on main first)

1. `TablePreviewRender` skeleton: `key_of`, LRU cache, `picture()` / `rendered` / `cancel()`, debounce and supersede
   with an injected builder; headless returns null. Tests: key, LRU, debounce, stale drop, headless. No 3D yet.
2. The preview stage for editor layouts: builds the stage (contract above), overlay from cells/walls/objects, biome
   presentation at the table tier, renders and frees; becomes the default builder. Tests: stage contract, stage freed
   after the frame; PNG proof jungle 6 x 4.
3. `LayoutPreview` draws the render under the overlay; `SetupLayout.preview_spec()`; `SetupLayoutStep` owns the
   renderer and cancels on close. Tests: picture with / without a texture, overlay unchanged on top; before/after PNG.
4. Way `board` (main thread): the stage builds `BoardgenGreybox` of the record's layout; Tiefwerk renders. The town
   is excluded (placeholder) until ticket 5. Tests: key by board code; Tiefwerk PNG proof.
5. Board build on a worker thread: the autoload lookups move to a `prepare()` on the main thread, `build()` runs on
   `WorkerThreadPool`; the town is enabled. Tests: no "caller thread" error in a threaded build; town PNG proof.
6. (Board generator owner, not this lane) the town dressing merge in seconds, not tens of seconds.
7. (Optional) disk cache in `user://preview_cache/` (cap 50 files) so a pasted board code or a reopened setup shows
   its render at once.
