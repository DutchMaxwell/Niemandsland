# Architecture

A map of how Niemandsland is actually put together. Engine: Godot 4.6, GDScript,
Forward+ renderer. Entry scene: `scenes/startup_menu.tscn`.

## How it fits together

```mermaid
flowchart LR
  subgraph Table["Table: Godot 4.6, GDScript"]
    UI["main.gd and the UI<br/>board, unit cards, battle log"]
    Solo["SoloController<br/>turn flow, AI seat"]
    Door["CoreActivation<br/>the door"]
    Tray["dice_tray.gd<br/>physics dice"]
  end
  subgraph Core["Rules core: Rust GDExtension"]
    Step["NmlCore.step_activation<br/>rules at the game's rules epoch"]
    Search["NmlCore.plan_with_rollout<br/>search planner"]
    Leaf["ONNX leaf evaluator<br/>erlkoenig.onnx"]
    Sight["NmlSight<br/>line of sight"]
  end
  Relay["relay/<br/>Python WebSocket relay"]
  Peer["the other player's table"]
  Solo -->|"board snapshot"| Search
  Search -->|"leaf positions"| Leaf
  Search -->|"pick: unit and action"| Solo
  UI -->|"a player's shot or charge"| Door
  Solo -->|"the AI's intent"| Door
  Door -->|"transcript: intent, choices, faces"| Step
  Step -->|"lines, landings, next request"| Door
  Door -->|"throw N dice"| Tray
  Tray -->|"faces"| Door
  UI -->|"can A see B?"| Sight
  UI <-->|"RPCs: moves, rolls, state"| Relay
  Relay <--> Peer
```

- **The table** owns everything a player sees and touches: the board, the miniatures, measuring,
  the dice tray, saves and the network. In a human-vs-human table on Manual it only shows and
  synchronises; the players apply the rules.
- **The door** (`scripts/solo/core_activation.gd`, `CoreActivation`) is the one way from the table
  into the rules core. An AI activation and a player's activation on an Automatic table both pass
  through it.
- **The rules core** (`core/`, loaded as the GDExtension classes `NmlCore` and `NmlSight`) resolves
  the rules and runs the AI's search. It is required: without it the game shows one error screen
  and opens no table (see [Rust rules core](#rust-rules-core-required)).
- **The AI** is the core's search planner with a trained neural network (`assets/solo/brains/erlkoenig.onnx`)
  as leaf evaluator, except on an Age of Fantasy: Regiments table, which uses a hand-written
  evaluation. It chooses; the rules core decides what the choice does.
- **The relay** (`relay/`) carries the game's RPC traffic between two tables for internet play. It
  holds no game state and resolves no rules.

## One activation, end to end

What happens when NACHTMAHR (the solo opponent) activates a unit:

1. `main.gd` `_solo_activate_one_ai_body` takes a core handle on the board as it stands
   (`CoreActivation.capture`) and asks `SoloController.activate_next_ai_unit` for the activation.
2. `_select_ai_unit` hands the eligible units to `_planner_pick_unit`, which snapshots the live game
   as plain data (`BattleSim.capture`, then `BattleSim.state_to_plain`).
3. `_core_plan` sends the game header once per game (`AiActRecorder._header_line`: unit profiles,
   terrain, search knobs and the `rules_epoch`) through `NmlCore.set_game_header`, then calls
   `NmlCore.plan_with_rollout`. The search rolls candidate activations forward and scores the
   leaves with the ONNX evaluator (loaded once through `NmlCore.set_brain_onnx`). On an Age of
   Fantasy: Regiments table the leaves use the hand-written evaluator instead. A decline names
   its reason in the log.
4. `_act` turns the pick into an intent (`ActIntent`); `execute_intent` runs it, the same entry a
   player's own intent uses.
5. The action goes through the door: `main.gd` `_solo_ai_core_call` calls `CoreActivation.run_ai`,
   which calls `CoreActivation.drive`. A player's shot or charge takes `CoreActivation.human_shoot`
   or `CoreActivation.human_charge` into the same `drive`.
6. `drive` loops on `NmlCore.step_activation(handle, unit, transcript)`. The transcript is
   everything the activation has received so far: the intent, the choices and the dice faces.
7. Each answer brings the new battle-log lines (written by `main.gd` `_log_rule_event`), the
   landings (moves, wounds, removed models, applied by `CoreActivation.land_step`) and the next
   request.
8. A `need_roll` request names the owner, the number of dice and the target. The table throws them
   on that owner's dice tray (`main.gd` `_owner_roll`; a remote owner throws on their own table and
   the faces come back over the network) and appends the faces to the transcript.
9. A `need_choice` request asks the owner (a push spot, a Blast split, a wound allocation); a
   choice the core refuses is said in the log and asked again.
10. A `done` answer ends the activation. The table lands the final state and releases the handle.

## Determinism and replay

**Deterministic.** `step_activation` in `core/nml-core/src/activation.rs` is a function of its
inputs: the unit profiles, the board, the terrain, the rules epoch and the transcript. The same
inputs give the same lines and the same landings. A rules change that would alter a recorded outcome
is gated by a frozen `EPOCH_<n>_<NAME>` constant through `rule_on`, so a game recorded at an older
epoch still replays at its own epoch ([ADR 0002](adr/0002-rules-epochs.md)). The AI's search is
deterministic for the same snapshot, header and build: its random draws come from
`core/nml-core/src/rng.rs`, a bit-exact twin of Godot's `RandomNumberGenerator`, seeded from a
signature of the game state. The wall-clock cut-off is a lab switch (`NML_POOL_WALL_MS`) and is off
in the shipped game.

**Not deterministic.**
- The table's dice: the faces come from the physics of `dice_tray.gd`, not from a seed. A live
  game is therefore not reproducible from a seed. It is reproducible from its transcript, because
  the faces are part of it.
- Multiplayer timing: when a message arrives over the relay, and who acts first after a reconnect.
- Determinism across platforms or builds is not claimed. The ONNX evaluator does floating-point
  arithmetic, and nothing proves that a Linux, Windows and macOS build pick bit-identically.

**How it is proven.**
- Rust tests in `core/nml-core/src/tests/` pin each rules epoch with an old-leg and a new-leg test.
  `tools/epoch_gate_check.py` refuses a rules PR that moves the epoch without both legs.
- The gdUnit suites in `test/one_core/` compare seeded core runs with the committed table records
  in `test/fixtures/one_core/golden_*.json` (`golden_witness_harness.gd`; the tray is seeded through
  `main.gd` `seed_tray_rng`).
- The Python bindings carry the whole-game checks:
  - `core/nml-core-py/tests/python/test_final_state_determinism.py` plays 100 seeds twice and
    compares a digest of each final state. It needs army lists that are not in the repository, so it
    skips in public CI.
  - `test_game_identity_gate.py` and `test_gen0_replay_one.py` prove that their gates
    (`core/nml-core-py/tools/game_identity_gate.py`, `core/nml-core-py/tools/gen0_replay_one.py`) can fail.

## Autoloads (singletons)

| Autoload | Script | Responsibility |
|---|---|---|
| `ThemeManager` | `theme_manager.gd` | Provides the built-in glassmorphism UI theme (`glassmorphism_theme.gd`) |
| `GraphicsSettings` | `graphics_settings.gd` | Quality presets (shadows, SSAO, glow) |
| `AudioManager` | `audio_manager.gd` | Audio buses / playback |
| `UiFeedback` | `ui_feedback.gd` | Global hover/press motion + UI sound for every button |
| `UpdateChecker` | `update_checker.gd` | Startup release check (GitHub Releases); see [UPDATE_CHECK](UPDATE_CHECK.md) |

`default_bus_layout.tres` (project root) is Godot's implicitly-loaded audio-bus
layout that `AudioManager` builds on — load-bearing, not clutter; do not move it.

## Scenes

- `startup_menu.tscn` — main scene; menu over a live battlefield diorama (`menu_diorama.gd`).
  The table opens without a flight: the loading picture holds until the table is ready
  (`table_reveal_gate.gd`), then the HUD fades in.
- `main.tscn` — the game table; instantiates the subsystems below.
- Dialog/overlay scenes: `map_layout`, `radial_menu`, `opr_stats_tooltip`; the
  import/wounds/marker/casts dialogs are code-built (`*_dialog.gd`).

## Subsystems (scripts/)

**Table & interaction**
- `main.gd` — top-level controller; wires subsystems and UI.
- `object_manager.gd` — spawns/selects/drags table objects; selection + box-select;
  emits selection/drag signals consumed by the unit overlays.
- `undo_manager.gd` — local undo/redo history for move/rotate/delete as reversible
  actions (Ctrl+Z / Ctrl+Y; Delete removes the whole selection). Re-broadcasts the
  result of each action so multiplayer peers stay in sync ("delete syncs, undo local").
- `hover_glow.gd` — non-destructive glow on the object under the cursor (via
  `material_overlay`) so it's clear which model a click will select.
- `camera_controller.gd` — orbit/pan/zoom with easing.
- `table.gd` — table dimensions and collision.
- `selectable_object.gd` — per-object selection behaviour.

**Measurement & display aids** (display-only; pinned rulers are shared)
- Line of sight lives in the rules core: `NmlSight` (`core/nml-core-godot/src/sightcall.rs`), built from
  the board's terrain by `terrain_overlay.gd` `sight()`. Every model is a shape off the official base-size
  table, every terrain piece a 3D volume; `NmlSight.has_los` and `NmlSight.sighted` answer the ruler, the
  sight fan, the shooting gate and the AI with the same truth.
- `pinned_ruler.gd` / `pinned_rulers.gd` — persistent shared rulers (pin with P; replicated to
  all clients, including late-joiners).
- `range_ring_controller.gd` — per-model base-edge range rings (G cycles 3″–24″).
- `movement_range_controller.gd` — per-model Advance + Rush/Charge reach bands (M; OPR Fast/Slow aware).

**Unit model** (system-agnostic, OPR-aware)
- `model_instance.gd` — one physical miniature; generic properties dictionary
  (wounds, caster, etc.).
- `game_unit.gd` — wraps a set of `ModelInstance`s into a unit; serialization; the
  home of activation/hero-attachment state.
- `equipment_distributor.gd` — assigns weapons to models from API counts.
- `unit_utils.gd` — unit-detection helpers.
- `coherency_checker.gd` — OPR coherency: connected 1″ chain (3″ across elevation, i.e.
  more than 1″ apart in height) + 9″ spread, via BFS connected components; edge-to-edge
  distances.
- `coherency_visualizer.gd` — flat on-table chain/ring/distance lines (matches the
  measure tool).
- `unit_boundary_visualizer.gd` — convex-hull boundary for multi-model units; token rail.
- `unit_marker.gd` / `unit_dock.gd` — status tokens (F/S/A, wounds, caster) and the
  bottom-edge unit-card dock (`unit_card.gd` is retired, kept for its unit test).
- `radial_menu.gd` / `radial_menu_controller.gd` — context pie-menu. The controller
  owns the unit-boundary token engine (Fatigued/Shaken/Activated/WoundMarker tokens
  placed on the `UnitBoundaryVisualizer` contour) and a regiment-specific menu
  (`RadialMenu.create_regiment_menu`) for Tough(1) regiments — pooled-wound counter
  (WoundsDialog via a proxy ModelInstance), frontage cycle, no per-model delete.
- `regiment.gd` / `regiment_tray.gd` / `regiment_formation.gd` /
  `regiment_facing_visualizer.gd` — Age of Fantasy: Regiments — movement-tray
  blocks, square bases, casualty re-rank, frontage/reform, and the facing display:
  - `RegimentFormation` — pure ranks-and-files layout + `default_frontage` /
    `next_frontage` (cycle 5→4→3→2→1).
  - `RegimentTray` — the rigid parent block (facing = local +Z); facing-arrow +
    four 45° arc quadrants (`RegimentFacingVisualizer`); axis-locked drag
    projection (`project_drag_onto_facing`); quarter-turn snap
    (`nearest_quarter_turn`).
  - `Regiment` — the metadata companion: `frontage`, `wounds_taken` (pooled-tough
    counter), and the pure wound-pool logic (`pool_max`, `alive_mask_for_wounds`,
    `wounds_on_model`, `is_pooled_tough1`). Back rank dies first (AoF:R p.9).

**OPR & import**
- `opr_api_client.gd` — Army Forge API client + unit data classes (incl. base sizes).
  `_apply_base_recommendation` uses Army Forge's own `bases: {round, square}` when present;
  `_apply_tough_base_fallback` derives a base from Tough only when the API gives none.
- `model_library.gd` (`ModelLibrary`) — the manifest-layering resolver the game and the
  offline pipeline share. Turns a `(faction, unit_name)` + loadout labels into a delivered
  GLB: `variant_slug` maps labels to the shared slug vocabulary (`assets/label_slug_map.json`),
  `find_faction_model_matching` does the whole-token fuzzy fallback, and per-entry `fit_scale` /
  `base_override_mm` / `long_axis_override` carry the manifest's overrides. Also owns the ctex
  (BC7) texture resolution + the `_ctex_block_usable` forward-compat guard.
- `opr_army_manager.gd` — spawns imported armies onto a per-player **army tray**; loads
  per-unit GLBs and **scales them to the base** (height-fit vs 125 % footprint cap,
  whichever is smaller; Aircraft sit on a flight stand). See [Scaling](#scaling). The tray's near
  third is an **Ambush/Scout staging band**: split left/right with a divider + flat
  labels, and units carrying Scout/Ambush auto-place into their half. Owns the
  `regiments` dictionary and the regiment handling: `form_regiment` /
  `restore_regiment` (save/load), `cycle_selected_regiment_frontage` (B),
  `apply_regiment_wounds` / `regiment_take_casualty` / `regiment_revive_casualty`
  (pooled-tough counter, AoF:R p.9), and `toggle_selected_regiment_arcs` (F key).
- `opr_import_dialog.gd` — import UI.
- `tts_download_manager.gd` — Tabletop Simulator asset download + cache manager
  (Steam CDN + local cache; OBJ meshes + PNG/JPG textures); also the template for the on-demand
  R2 delivery pattern.

> **On-demand delivery (live):** miniature GLBs are downloaded + cached via `asset_cdn.gd` /
> `asset_download_manager.gd` from Cloudflare R2, resolved through `model_library.gd`, so the
> repo/build stay lean and only an army's needed models are fetched — see
> [`ASSET_DELIVERY.md`](ASSET_DELIVERY.md). OPR stats/data load only via the Army Forge API
> (never bundled).

**Engine play (`scripts/solo/`, 33 scripts)**

The table side of engine play: the solo opponent NACHTMAHR, the Automatic table's rules resolution,
and the door into the rules core. A human-vs-human table on Manual never touches it.

*Orchestration*
- `solo_controller.gd` (`SoloController`): the in-game AI seat, wired into `main.gd`. It runs the
  click-guided deployment (roll-off, edge, alternating placement, scout band, reserves), picks the
  next AI activation (`activate_next_ai_unit`), turns the core's pick into an intent (`_act`) and
  executes it (`execute_intent`). Rounds, alternating activations, objective scoring and the game end
  run in `main.gd` (`_solo_start_round_and_open`, `_solo_end_round`).
- `act_intent.gd` (`ActIntent`): the one intent shape both the AI and a player hand to `execute_intent`.
- `battle_sim.gd` (`BattleSim`): a read-only snapshot of the live game as plain data
  (`BattleSim.capture`, `BattleSim.state_to_plain`), the board the core plans and resolves on.

*The door into the rules core*
- `core_activation.gd` (`CoreActivation`): every table path that resolves through the core asks
  its predicates first; `capture`, `drive`, `run_ai`, `human_shoot` and `human_charge` run an
  activation (see [One activation, end to end](#one-activation-end-to-end)).
- `core_slice.gd` (`CoreSlice`): which units the shooting door takes, as data
  (`assets/solo/core_slice_allow.json`).
- `core_assets.gd` (`CoreAssets`): stages the files the core reads (rules and spell maps, the
  shipped brain) out of the exported PCK into `user://nml_core/<version>/`.
- `core_shadow.gd` (`CoreShadow`): a counting-only shadow run for test soaks (`NML_CORE_SHADOW=1`,
  off by default).

*AI layer* (the choices the rules leave open; it never changes what is legal)
- `ai_planner.gd` (`AiPlanner`): the knobs of the core's search planner and the intent formatter.
- `ai_decision.gd` (`AiDecision`), `ai_archetype.gd` (`AiArchetype`), `ai_targeting.gd`
  (`AiTargeting`): the official OPR Solo & Co-Op decision flow, branched by a unit's fighting style.
- `ai_round_planner.gd` (`AiRoundPlanner`), `ai_position.gd` (`AiPosition`): the round's objective
  assignment and the joint move-and-target position solver.
- `ai_ev.gd` (`AiEv`), `ai_shooting.gd` (`AiShooting`), `ai_spell.gd` (`AiSpell`): expected-value
  math on the core's `combat_*` answers, the weapon profiles the core builds, and Caster(X) math.
- `solo_grade.gd` (`SoloGrade`), `solo_difficulty.gd` (`SoloDifficulty`): the opponent the menu
  offers (NACHTMAHR at the strongest shipped preset) and the presets behind it.

*Rules and mission data*
- `rules_registry.gd` (`RulesRegistry`), `spells_registry.gd` (`SpellsRegistry`): the per-system
  special-rule and spell maps (`assets/solo/rules_mechanics_<system>.json`,
  `assets/solo/spells_mechanics_<system>.json`); a rule name can mean different things in GF, GFF,
  AoF, AoFS and AoFR.
- `terrain_rules.gd` (`TerrainRules`): the typed terrain grid (Cover, Difficult, Dangerous, Impassable).
- `mission_catalog.gd` (`MissionCatalog`), `deployment_catalog.gd` (`DeploymentCatalog`),
  `school_terrain.gd` (`SchoolTerrain`): missions, deployment zones and the map layouts, as data.
- `aura_picks.gd` (`AuraPicks`), `command_picks.gd` (`CommandPicks`): the Skirmish aura and
  command-group picks made before the battle.

*Geometry*
- `sight_fan.gd` (`SightFan`): the per-model sight-and-range fan behind the `F` overlay; every ray
  asks `NmlSight`.
- `move_intent.gd` (`MoveIntent`), `geom2d.gd` (`Geom2D`): pure move and 2D segment geometry.

*Recorders* (off unless an environment variable names a directory; they feed gates and training)
- `act_recorder.gd` (`AiActRecorder`, `NML_ACT_DUMP`): every activation the planner picked, and
  the game header the core plays by (`_header_line`).
- `dice_recorder.gd` (`AiDiceRecorder`, `NML_DICE_DUMP`), `shot_recorder.gd` (`AiShotRecorder`,
  `NML_SHOT_DUMP`): every tray roll and every shot of an AI volley.
- `model_kits_export.gd` (`ModelKitsExport`): the table's own per-model loadout of an Army Forge list.

**Play aids & dialogs**
- `spell_picker_dialog.gd` (`SpellPickerDialog`) / `interference_dialog.gd` (`InterferenceDialog`)
  — the human cast flow: pick a spell (cost + live effect text), and one modal tableau to spend
  tokens interfering with an enemy cast (live odds before you confirm). Code-built, awaitable.
- `control_hints_controller.gd` (`ControlHintsController`) — hover an object → a curated hint line
  of the hotkeys that apply to it (every listed key is a verified live binding). Display-only, local.
- `pickup_ghost_controller.gd` (`PickupGhostController`) — a translucent origin silhouette while a
  drag is live (what ESC snaps back to). Display-only, local.
- `sight_fan_controller.gd` (`SightFanController`) — draws the summed `SightFan` overlay above the
  table (like `RangeRingController`); local, never synced/saved.
- `dream_spinner.gd` (`DreamSpinner`) — a self-drawn idle "thinking" spinner shown while NACHTMAHR
  computes (no external assets).

**Map & terrain**
- `map_layout.gd` / `map_layout_grid.gd` — top-down editor + 3″ grid.
- `terrain_overlay.gd` — 3D overlay + custom deployment zones.
- `sandbox_terrain_prop.gd` / `sandbox_terrain_shelf.gd` / `terrain_group_base.gd` /
  `terrain_prefabs.gd` / `terrain_hologram.gd` — free-placed 3D sandbox terrain (multi-storey
  ruins, forest pads) + biome-prefab library + hologram placement preview.
- `hazards_library.gd` / `battlefield_stains.gd` — per-biome dangerous-terrain props and
  blood/oil removal decals.

**Presentation**
- `lighting_controller.gd` / `lighting_panel.gd` — light-value presets (Day/Sunset/Night/
  Overcast/Storm), driven by the atmosphere system + the Settings lighting panel.
- `atmosphere_controller.gd` / `rain_effect.gd` / `fire_prop.gd` / `war_ambience.gd` /
  `ambience_synth.gd` / `ambience_library.gd` — one-click weather/mood, rain + lightning,
  war-torn fires and CC0 battlefield ambience (see [`ATMOSPHERE.md`](ATMOSPHERE.md)).
- `glassmorphism_theme.gd` + `hud/` (`hud_frame`, `hud_tokens`,
  `state_panel`, `ui_motion`) — the HUD tokens and overlay; `hud/house_style.gd` is the dark-panel house style the in-game windows use.
- `grass_field.gd`, `atmospheric_clouds.gd`,
  `opr_stats_tooltip.gd`, `selection_spill_light.gd`.

## Rust rules core (required)

`core/` is a Cargo workspace — `nml-core` (the rules port), `nml-core-godot` (the Godot
extension) and `nml-core-py` (Python bindings) — used for fast look-ahead and training. Godot
loads it as a GDExtension (`core/nml_core.gdextension.in`, installed by
`core/install_gdextension.sh`). The core is **required**: CI builds and loads it in every test shard, a release
fails without it on any platform, and since 06.12.2026 **the game does not run without it**. When the extension did
not load, the start menu (`scripts/startup_menu.gd`) shows one error screen (`CoreLoadNotice`: what is missing, the
releases page for players, `core/install_gdextension.sh` for a source checkout) whose only button quits, and it builds
none of its routes, so no table, save, lesson or online room opens. No environment switch turns the core off (the
`NML_CORE=0` opt-out and CI's dormant check, which proved the game byte-identical without the core, are retired); the
GDScript rules paths that still answer an absent core are dead code, deleted family by family. Until 22.09.2026 the
extension shipped dormant inside the Linux and Windows exports. Since then the one player-facing opponent runs the
core's search planner with the packed ONNX leaf evaluator (`assets/solo/brains/erlkoenig.onnx`, handed to
`NmlCore.set_brain_onnx`), except on an Age of Fantasy: Regiments table, which uses the hand-written evaluator;
when the model is refused, the log says so once and the search plays on its hand-written leaf. Movement planning goes through the core as well. macOS release builds carry a
universal (arm64 + x86_64) core library: it can only be built on a macOS runner, so the `export-macos` job
of `build.yml` builds it, exports and ad-hoc signs the app and runs the exported app headless
(`tools/core_ship_probe.tscn`, judged by `tools/assert_ship_probe.py`) before the release ships that zip; if that job
fails, the release fails (there is no core-less macOS export). The core reads its rule files and the
model from a staged copy under `user://nml_core/<version>/` (`CoreAssets`), because a packed export has
no files on disk. See [`DEV_BRAIN_BRIDGE.md`](DEV_BRAIN_BRIDGE.md) for the developer-only loopback
evaluator, which still exists for experiments.

## Save format (`.nml`)

`save_manager.gd` serializes the full table: objects, `GameUnit`/`ModelInstance`
state (positions, wounds, markers, activation), terrain layout, table size. Files use
the `.nml` extension with OS file association; the same serialization feeds
multiplayer load. Regiment blocks persist via `Regiment.to_dict()` (frontage, tray
transform, `wounds_taken`) and are rebuilt by `OPRArmyManager.restore_regiment`,
which re-applies the pooled-wound counter so model alive/dead states + the boundary
wound token are restored exactly. Transport embark state (`embarked_in` /
`cargo_unit_ids` / `embark_return_spots`) rides in `unit_properties` (`transport_state.gd`).

**Versioned migration.** `save_manager.gd` stamps a `SAVE_VERSION` (currently **1.8**).
`save_migrations.gd` (`SaveMigrations`) lifts an older file forward step by step —
`1.4 → 1.5 → 1.6 → 1.7 → 1.8` (1.7 = the Transport(X) embark state above; 1.8 = table-centred
mission objective markers). Pre-alpha formats
below `OLDEST_SUPPORTED` (`1.4`) are refused with a message; a newer-than-current file is
refused too. **Standing rule:** whoever bumps `SAVE_VERSION` ships the matching migration
step **and** a fixture test in the same change.

**Autosave.** `autosave_controller.gd` (`AutosaveController`, scene-instantiated) writes a
snapshot every ~5 minutes and at each round change, rotating over `autosave_1.nml` …
`autosave_<SLOTS>.nml` (always overwriting the oldest). In multiplayer only the host writes.
The newest slot is offered by CONTINUE / the load dialog and announced by toast + battle-log line.

## Multiplayer

- `network_manager.gd` — ENet host/join, state sync, RPCs (models, terrain, rotation,
  table size, wounds/markers/activation) with batched updates. Regiment messages pair
  `broadcast_regiment_frontage` with `sync_regiment_frontage` for width,
  `broadcast_regiment_wounds` with `sync_regiment_wounds` for pooled wounds and
  `broadcast_regiment_pose` with `sync_regiment_pose` for the tray and its members
  after an automatic move or a board resync.
- `relay_multiplayer_peer.gd` — custom `MultiplayerPeer` that carries the game's RPC traffic
  over a WebSocket relay for internet play.
- `relay/` — standalone Python WebSocket relay server (Fly.io deployable); see
  [`relay/README.md`](../relay/README.md).
- `internet_lobby.gd`, `player_avatar.gd`, `remote_cursor.gd` — lobby + presence.
- `player_identity.gd` — local display name + per-install client token; static helpers for
  sanitisation and slot-stable identity across reconnects.
- `import_await_guard.gd` (`ImportAwaitGuard`) — a per-player generation counter that lets a
  stalled guest army-import abort cleanly (`IMPORT_AWAIT_TIMEOUT_SEC` = 75), release the restore
  lock and recover instead of wedging the session.

The relay keeps **anonymous, aggregate** usage stats only (`relay/relay_server.py`): totals,
peaks and two coarse close-time histograms (room lifetime, peak peers per room). `games_played`
counts a room that reached ≥ 2 peers; a shutdown flush folds still-open rooms in, guarded against
double counting. No room codes, player names or IPs are ever recorded.

## Dice

Provided by our own `dice_tray.gd` + `dice_d6.gd` (MIT W6 physics), rendered in a
**separate scaled SubViewport** because miniature-scale rigid bodies are unstable in
Godot's default physics. On a Manual table the dice are the players' own: the table shows the roll
and applies nothing. In engine play the faces the tray settles on are the dice: the door appends them
to the activation's transcript and the rules core resolves with them (see
[Determinism and replay](#determinism-and-replay)).

## Scaling

1 unit = 1 m. API/rules in inches, world in metres, bases in mm
(`INCHES_TO_METERS = 0.0254`, `MM_TO_METERS = 0.001`). Imported GLBs are scaled in
`opr_army_manager._compute_model_fit()`: target height ≈ base size (mildly larger for
Tough), but on a round base the horizontal footprint is capped at 125 % of the base's long side
(`FOOTPRINT_MAX_RATIO`; oval/rectangular bases fit within both axes, `OVAL_FOOTPRINT_RATIO`);
the smaller factor wins, so slim infantry stay height-driven
while wide vehicles are footprint-capped. Aircraft sit on a fixed flight stand
(`AIRCRAFT_HOVER_M`); Flying models stand on their base.

A manifest entry with `"true_size": true` marks a figure built in real millimetres (rider, crew and beast or gun
in one mesh). Its scale is exactly 1 in every game system: no height target, no base stretch, no footprint cap;
`fit_scale` still multiplies and the feet stand on the base as above. Such a figure may overhang its base: the
collision and pick shape keeps the base's footprint and takes the figure's height.

## Miniatures — mounts & riders

A loadout resolves to a variant key `<baseKey>#<slug>`; a mounted model uses a two-tier
resolution — first a composed `<hero>#<weapon>+<mountslug>`, then a whole-token fuzzy fallback
over the manifest (so a `snake` / `sphinx` mount still matches). A **rider** is height-fit to a
foot-trooper reference (`RIDER_ANATOMY_BASE_MM` = 25) instead of the mount's base, and is only
treated as a rider when its body sits at least `RIDER_ELEVATION_MIN_RATIO` (0.25) of its height
above the model's lowest point (a mounted-by silhouette). Oval/rectangular base alignment is a
**marker-only** long-axis hint (`long_axis`); the manifest override wins over the Army Forge
recommendation, which wins over the Tough fallback. All constants live in `opr_army_manager.gd`.

## Miniature bases (terrain-projected)

`base_decor.gd` (`BaseDecor.build_base`) builds the base a model stands on and projects the
tabletop's own surface onto its top via `shaders/base_terrain_top.gdshader` (world-XZ sampling),
inside a shared near-black rim. `should_ring` adds an affiliation ring for lone solo models
(units of one); members of a multi-model unit are shown by the boundary rubberband instead. One shared base
material is owned by `table.gd`; `legacy_solid_disc` is the killswitch back to the flat
player-coloured disc (QA "before" look). Base-render QA harnesses live in `tools/`.

## Asset pipeline (offline, separate repo)

The offline content pipeline (Python; image-gen → TRELLIS → GLB) is **not part of
this repo or the running game** — it lives in a separate private repository and
produces the GLBs the game imports. This repo consumes only its R2-delivered
outputs (see [`ASSET_DELIVERY.md`](ASSET_DELIVERY.md)).

## Diagnostics

`diagnostics_reporter.gd` builds the anonymised "Report a problem" bundle (version, platform,
GPU, recent log files) and scrubs room codes, file paths and player names before export.

## Tests

gdUnit4 suites in `test/`; Python tests in `relay/` and in `core/nml-core-py/tests/python/` (175 pytest files, run by CI: `PYTHONPATH=core/nml-core-py/python python3 -m pytest core/nml-core-py/tests/python -q -x --timeout 900`); the Rust workspace tests run in `.github/workflows/rust.yml`.
Runner commands in [`DEVELOPMENT.md`](DEVELOPMENT.md).
