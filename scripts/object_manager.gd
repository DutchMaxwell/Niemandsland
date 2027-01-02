class_name ObjectManager
extends Node3D
## Manages all game objects: miniatures, dice, terrain
## Handles spawning, selection, dragging, and rotation

signal selection_changed(selected_objects: Array[Node3D])
signal distance_changed(distance_inches: float, from_pos: Vector3, to_pos: Vector3)
signal measurement_finished(distance_inches: float)
signal drag_ended()
signal guest_moved()   # a guest's move has been applied to this table (NetworkManager, after the whole message)
signal drag_state_ended()
## A drag actually MOVED objects (> 0.1"): one entry per moved object with its exact table positions —
## {node: Node3D, from: Vector3, to: Vector3, inches: float}. Battle-Log seam today (main groups the
## entries per unit for the log line); deliberately REPLAY-GRADE (from→to coordinates) so a future event
## journal can record and play back full games (see ROADMAP: Game replay).
signal selection_dropped(moves: Array)
## Emitted (throttled) while dragging, so listeners can refresh live feedback
## such as unit coherency without waiting for the drag to finish.
signal drag_updated()
## The drag anchor on pickup and each motion, or null on release or cancellation.
signal drag_preview(anchor: Node3D)
## Emitted when the hovered selectable changes (null = nothing hovered) — deduplicated, so UI like
## the contextual control hints can listen without per-frame churn.
signal hover_changed(obj: Node3D)
## Wave-1 tutorial seams (toolstrack spec §14): the formation snap, paste/duplicate and lock
## toggle were silent — the tutorial director gates steps on them. Display-consumers only.
signal arrangement_applied(kind: String)
signal objects_pasted(nodes: Array)
signal lock_state_changed(objects: Array, locked: bool)
## A rubber-band selection was released; `added` = the objects it newly selected. selection_changed fires
## once PER object while the band is applied, so this is the single "the box is done" seam.
signal box_selection_finished(added: Array)
## A rotation gesture actually TURNED something (> the undo epsilon). All rotation
## paths — R-hold aim-at-cursor, Shift+R group spin, Ctrl+R snap — commit through
## commit_rotation_capture, so this is the single seam (tutorial / future replay),
## mirroring what selection_dropped is for moves.
signal rotation_committed(objects: Array[Node3D])
## How the last turn was made.
enum Turn { AIM, GROUP, SNAP }
var last_turn := Turn.AIM
## Emitted (throttled) during a STRICT movement-budget-capped model drag: the consumed arc,
## the model's max legal band (both inches), and whether the brush has run dry (at the cap).
## The HUD shows "X.X/Y.Y″" and a dry colour; not emitted for free (Casual) or non-model drags.
signal movement_capped(consumed_inches: float, cap_inches: float, dry: bool, reason: String)
## Emitted once on drop when the 1" spacing rule actually MOVED a dropped base — the unit-scoped
## enemy base-contact snap or the other-unit 1" push (Phase 1 of _resolve_drop_separation). Lets
## the tutorial confirm the player felt the red 1" wall; carries whether a snap/push was applied.
signal drop_separated(applied: bool)
## Emitted on drop when free shelf pieces were put back to their drag start because their footprint reached
## painted grid terrain (maintainer D2: refuse; the grid would win every rules lookup there).
signal terrain_drop_refused(nodes: Array)
signal context_menu_requested(screen_pos: Vector2, selected_objects: Array)

@export var drag_height: float = 0.5  # Drag height in meters
@export var min_drag_height: float = 0.01  # Minimum height above table when dragging
@export var drag_lift_height: float = 0.05  # Lift height when dragging (5cm)

# Multi-selection support
var _selected_objects: Array[Node3D] = []
var _is_dragging: bool = false
var _drag_releasing := false
const DragStart := preload("res://scripts/drag_start.gd")
var _drag_start := DragStart.new(self)   # a press on a unit that lacks only its Start
var _drag_plane: Plane
var _object_counter: int = 0

# Selection mode control (can be disabled for map layout mode)
var selection_enabled: bool = true

# Undo/redo history (injected by main.gd); move and rotate gestures recorded here.
var undo_manager: UndoManager = null

# Hover highlight: glows the selectable currently under the cursor so it is
# unambiguous which object a click will select.
var _hover_glow: HoverGlow = HoverGlow.new()
# Photo view is on: no selection/hover glow on the table, no mouse handling on objects.
var _photo := false

# Persistent green glow for selected objects (replaces the old base ring).
var _selection_glow_material: StandardMaterial3D = null
# Calm-mode variant: muted, non-emissive (built lazily, only while Calm is on).
var _calm_selection_glow_material: StandardMaterial3D = null

# Clipboard for copy/paste
var _clipboard: Array[Node3D] = []  # Stores references to copied objects for duplication
var _pasted_nodes_scratch: Array = []  # collects the copies of ONE paste for objects_pasted

# Rotation tracking
var _is_rotating: bool = false
var _rotation_broadcast_timer: float = 0.0
var _move_broadcast_timer: float = 0.0
var _held_unsent := false   # the held pieces moved since the last preview went out
const ROTATION_BROADCAST_INTERVAL: float = 0.066  # ~15 Hz
const MOVE_BROADCAST_INTERVAL: float = 0.05  # ~20 Hz

# Undo capture: rotation.y per object snapshotted at the start of a rotate
# gesture; committed as one RotateAction when the gesture ends.
var _rotation_capture: Dictionary = {}
var _group_capture := false   # begun with Shift+R: main turns it as one group
var _turned_around: Array[Node3D] = []   # the pieces a group turn has moved, also when they end where they began
var _rotation_capture_pos: Dictionary = {}   # one-core P3 step 65a: position per object at the gesture start
var _group_turn_refused := false   # one-core P3 step 65: a refused group turn says why once per gesture
# Minimum change before a gesture is recorded as undoable (avoids no-op entries).
const MOVE_UNDO_EPSILON_M: float = 0.001  # 1 mm
const ROTATION_UNDO_EPSILON_RAD: float = 0.0001  # ~0.006 degrees

# Throttle for live coherency feedback while dragging (~15 Hz).
const COHERENCY_UPDATE_INTERVAL: float = 0.066
var _coherency_update_timer: float = 0.0

# Sort Table animation: all models start moving at once but with slightly
# randomized durations so the swarm looks busy ("wuselig") rather than robotic.
const SORT_ANIM_DURATION: float = 1.2  # Base travel time in seconds
const SORT_ANIM_DURATION_JITTER: float = 0.35  # +/- random variation per model
const SORT_ANIM_RESTING_Y: float = 0.0  # Table surface height for all models

# Drag distance tracking
var _drag_start_positions: Dictionary = {}  # Object -> start position mapping
# True while the drag in flight began on a live link, so losing the link puts it back.
var _drag_was_networked := false
# Held previews received from another table: network_id -> {node, pos, rot, owner, seen}.
const PREVIEW_KEEPALIVE_S: float = 1.0
const PREVIEW_LEASE_S: float = 3.0
var _remote_preview_starts: Dictionary = {}
var walks := ShownWalk.new()
var _reading_at_rest := 0
var preview_clock: float = 0.0
var _preview_keepalive: float = 0.0
var _glides := {}   # instance id of a piece on its way home -> [piece, tween, step, own] (`_glide_home`)
# #162: pre-drag yaw per object — auto-face rewrites rotation.y on drop; the take-back
# must restore the ORIGINAL facing.
var _drag_start_rotations: Dictionary = {}
var _drag_turn: UndoManager.RotateAction
var _lowering: Array = []   # the animations of the last drops, until the figures are down
var _release_positions := {}
var _drop_separated := false
var _hover_hint_obj: Node3D = null  # last emitted hover_changed target (dedupe)
var _drag_anchor_position: Vector3 = Vector3.ZERO  # Primary drag anchor point
var _drag_grab_world: Vector3 = Vector3.ZERO  # Cursor table position at grab (preserves grab offset)
var _drag_line: MeshInstance3D = null  # Visual line during drag
var lesson_drag_readout := false
var _drag_label: Label3D = null  # Distance label during drag

# Rotation gesture: a floating label showing the cumulative degrees rotated, anchored
# above the first selected object. Reused across both plain-R and Shift+R gestures.
var _rotation_label: Label3D = null
var _rotation_accumulated_deg: float = 0.0
const ROTATION_LABEL_Y: float = 0.08  # label height above the pivot object (metres)
## 20% of the original 22pt = ~4pt; the label is a billboard so it stays legible.
const ROTATION_LABEL_FONT_SIZE: int = 4

# Army-tray right-click. The PRESS is never consumed — it reaches the camera exactly as a press on open
# table does, so a right-drag over a tray orbits. Only a STILL right-click (the pointer never left the
# slop before the release) opens the tray menu, whose "Return destroyed units" is reachable nowhere else.
const TRAY_MENU_CLICK_SLOP_PX: float = 6.0
var _tray_rmb_tray: Node3D = null
var _tray_rmb_press_pos: Vector2 = Vector2.ZERO
var _tray_rmb_moved: bool = false

# Box selection (drag rectangle to select multiple objects)
var _is_box_selecting: bool = false
var _box_select_start: Vector2 = Vector2.ZERO
var _box_select_end: Vector2 = Vector2.ZERO
var _box_select_rect: ColorRect = null

# Measurement mode (Shift+Left-click to measure)
var _is_measuring: bool = false
var _measure_start_position: Vector3 = Vector3.ZERO
var _measure_start_snapped: bool = false  # True if start point snapped to object
var _measure_end_snapped: bool = false    # True if end point snapped to object
var _measure_start_object: Node3D = null  # Reference to start object for edge calculation
var _measure_end_object: Node3D = null    # Reference to end object for edge calculation
var _measure_line: MeshInstance3D = null
var _measure_label: Label3D = null
var _measure_los_warning: Label3D = null  # Warning icon for LOS blocking (🚫)
var _measure_front_label: Label3D = null  # Regiment facing aid (front vs flank/rear)

# Base-anchored range rings ("auras"): G cycles the ring range on selected models,
# Shift+G clears all. The RangeRingController (injected by main.gd) owns the per-model
# rings; local-only display aid. See scripts/range_ring_controller.gd.
var range_ring_controller: Node = null
var sight_fan_toggle: Callable = Callable()   # main provides: F toggles the selected unit's sight+range fan

## NML-1085: while a solo PLACEMENT PROMPT is open — "place ONE reserve unit from the tray" — main
## fills this with the model nodes those units own, and every other object on the table counts as
## locked until the prompt closes. The maintainer could walk his OTHER units around while the Ambush
## question stood open: a free move outside any activation, and the arrival check cannot tell the two
## apart. Set of Node3D (a Dictionary used as a set); EMPTY means no restriction, which is the normal
## state of the game. One choke point, so click-selection, box-select, drag and the radial are all
## covered by it (see is_object_locked).
var placement_only_nodes: Dictionary = {}

# Movement reach indicator: M toggles the Advance + Rush/Charge bands on selected models,
# Shift+M clears all. The MovementRangeController (injected by main.gd) owns the per-model
# rings; local-only display aid. See scripts/movement_range_controller.gd.
var movement_range_controller: Node = null

# Path painting (move trails): the model IS the brush. During a drag the anchor's
# traversed polyline is sampled and painted live behind the models (MoveTrails, injected
# by main.gd); on drop each moved model's own path (the anchor path translated to its
# base, drop-resolved final appended) rides the selection_dropped seam. T toggles trail
# visibility, Shift+T clears; a left-click on a committed trail shows its measured proof.
var move_trails: Node = null
## Measure-on-pickup ghost (UX polish): origin silhouettes while dragging; injected by main.
var pickup_ghosts: Node = null
## Automodus landing ghosts (LandingPreview): where a drop now would leave each model; injected by main.
var landing_preview: Node = null
## Step 2.3b frame-time gate: ghosts and lines take turns on the throttled tick. The ghosts recompute only
## after the drag head moved >= 0.25" (dropping the old landing's line verdicts); a lines-tick checks ONE enemy.
const LANDING_REFRESH_M: float = 0.25 * 0.0254
var _landing_turn := false
var _landing_head := Vector3.INF
var _landing: Array = []
var _landing_drop: Dictionary = {}
var _line_shooter: GameUnit = null
var _line_declared: int = -1
var _line_queue: Array = []
var _line_sight: Dictionary = {}
var _lines: Array = []
## The anchor model's NET traversed path this drag (retrace-erased, budget-refunding —
## MoveLedger.extend_path). Feeds the consumed-inches readout, live trail, ledger + log.
var _drag_path_points: PackedVector2Array = PackedVector2Array()
var _drag_core_priced := false
var _drag_core_used := 0.0
var _drag_core_committed: PackedVector2Array = PackedVector2Array()
var _drag_anchor_object: Node3D = null
var _drag_drop_id: int = -1
var _ways_taken := {}   # network id -> the way the core gave a model of this drag round other units, in the place of the drawn one
var _turn_drop_id := -1
## D2a floor picking: the ray-probe start height for every settle/lift this drag. Reset to
## SURFACE_PROBE_TOP_Y (the top) at drag start; the mouse wheel steps it down/up while
## dragging a model so the player can pick which floor of a multi-storey ruin to land on.
var _drag_probe_top_y: float = SURFACE_PROBE_TOP_Y
## STRICT "dry brush" cap (metres) for the current drag: the anchor model's band for the
## SELECTED movement action (Advance vs Rush/Charge; Fast/Slow/aura-aware). 0 = not enforced
## (Casual, deployment, or a non-model drag). Resolved at drag start and re-resolved live if the
## action selector is switched mid-drag; the painted ARC hard-stops here.
var _strict_cap_meters: float = 0.0
## Negative without a tracked path. Zero remaining must never mean unlimited.
var _walked_before_drag := -1.0
var _path_cap := false
var _free_play := false
## MOVE_GAPS D2 (maintainer, 12.11.): set once a dragged model's path touched Difficult terrain;
## the hand then stops at `_difficult_left` for the rest of this drag.
var _drag_hit_difficult: bool = false
const DIFFICULT_CAP_IN := 6.0
var _difficult_left_in := INF   # what the core leaves what is in the hand, from the pickup on; INF = it has not said so
var _spent_in := {}   # node in the hand -> inches it had walked at the pickup

# Movement cap: an opt-in limit so a dragged model/unit can't move further than its Advance or
# Rush/Charge allowance. OFF = free drag (sandbox default). Set from the HUD "Movement" area.
enum MovementCap { OFF, ADVANCE, RUSH, CHARGE }
var _movement_cap: int = MovementCap.OFF
var _movement_cap_meters: float = 0.0  # the active cap distance for the current drag (0 = no cap)

# Persistent shared rulers: a live measurement can be PINNED (key P) so it stays on the
# table and replicates to all players in the owner's colour. `pinned_rulers` (the
# PinnedRulers manager) is injected by main.gd. Right-click on a ruler removes it, K
# clears mine, Shift+K (host) clears all. Session-only — see scripts/pinned_rulers.gd.
var pinned_rulers: Node = null
var _ruler_id_counter: int = 0
## Snapshot of the live measurement so P can freeze exactly what is on screen.
var _measure_last_from: Vector3 = Vector3.ZERO
var _measure_last_to: Vector3 = Vector3.ZERO
var _measure_last_distance: float = 0.0
var _measure_last_blocked: bool = false
var _measure_has_value: bool = false
## Pick tolerance (metres) when right-clicking a ruler to remove it.
const RULER_REMOVE_RADIUS_M: float = 0.02
## Owner id used for pinned rulers in solo play (no multiplayer peer).
const SOLO_OWNER_PEER: int = 1

const METERS_TO_INCHES: float = 39.3701

## Max edge gap (meters) used when auto-arranging, so the smallest base stays
## within OPR 1" coherency of its neighbour (kept just under 1" = 0.0254 m).
const ARRANGE_COHERENCY_GAP: float = 0.022
## Row-arrangement edge-gap stepping (+/- after 1-9): 0" (base contact) to 1" (coherency) in 1/4" steps.
const ARRANGE_EDGE_GAP_STEP_M: float = 0.00635  # 0.25" = 6.35 mm
const ARRANGE_DEFAULT_GAP_STEPS: int = 1        # 0.25" default before +/- is used
const ARRANGE_MAX_GAP_STEPS: int = 4            # 1.00" = OPR 1" coherency limit
## 0.05 mm f32 safety margin so 0" never reads negative overlap and 1" stays <= 1.000" in f32 coherency checks.
const _ARRANGE_GAP_F32_MARGIN_M: float = 0.00005

## Per-unit remembered row edge-gap step (0..ARRANGE_MAX_GAP_STEPS), keyed by _arrange_unit_key().
var _unit_row_gap_steps: Dictionary = {}
var _last_row_arrange_key: String = ""
var _last_row_arrange_rows: int = 0

# Network manager reference
var _network_manager: Node = null

## Lazily-created ruin GLB/manifest resolver for free-placed sandbox terrain (the GLB scene
## cache is static, so this instance shares parsed scenes with the terrain overlay's library).
var _ruins_library: RuinsLibrary = null
## Lazily-created tree GLB resolver for sandbox forest clusters (shared static scene cache).
var _trees_library: TreesLibrary = null
var _biome_library: BiomeLibrary = null  # battlemaps cropped for non-grassland forest floors
var _hazards_library: HazardsLibrary = null  # GLB hazard props (lava crater, carnivore plant) per biome

## Casual terrain edit mode. OFF by default: all sandbox terrain is LOCKED so players can't
## drag or delete it by accident during play. Turning it on (via the terrain shelf) unlocks
## the pieces for arranging; turning it off re-locks them.
var _terrain_edit_mode: bool = false

# Terrain overlay reference (for terrain hints)
var terrain_overlay: Node3D = null

# Preload resources (will be scenes in full version)
# Standard wargaming miniature sizes
const MINIATURE_HEIGHT: float = 0.032  # 32mm height
const MINIATURE_RADIUS: float = 0.016  # 32mm diameter base (16mm radius)

## Physics layers: ground (table + terrain props) on layer 1, miniatures on layer 2.
## The placement raycast masks ground-only so models rest on terrain, not on each other.
## Selection/measure/hover raycasts use all layers (0xFFFFFFFF), so they are unaffected.
## NOTE: kept in sync with the same constants in opr_army_manager.gd (model wrappers).
const GROUND_COLLISION_LAYER: int = 1
const MINIATURE_COLLISION_LAYER: int = 2
## Player-movable sandbox terrain (free-placed ruins/forests/hazard clusters). Props also
## carry the ground bit so minis settle on their floors; this extra bit marks them as
## movable terrain for selection/layouter tooling. Kept in sync with SandboxTerrainProp.
const MOVABLE_TERRAIN_COLLISION_LAYER: int = 4

## Casual-sandbox terrain categories (see SandboxTerrainProp / TerrainGroupBase). Saves and the MP
## spawn RPC carry the int: append new kinds, never renumber. BLOCKER (3) = a solid 6x3x2.5" piece,
## the grid Blocker's profile.
enum SandboxPropKind { RUIN, FOREST, HAZARD_CLUSTER, BLOCKER }


## Rules terrain type of a free-placed piece, by its prop kind (NONE for an unknown kind).
static func sandbox_terrain_type(kind: int) -> int:
	match kind:
		SandboxPropKind.RUIN:
			return TerrainRules.TerrainType.RUINS
		SandboxPropKind.FOREST:
			return TerrainRules.TerrainType.FOREST
		SandboxPropKind.HAZARD_CLUSTER:
			return TerrainRules.TerrainType.DANGEROUS
		SandboxPropKind.BLOCKER:
			return TerrainRules.TerrainType.CONTAINER
	return TerrainRules.TerrainType.NONE


## Every free-placed piece exactly once. TerrainGroupBase sits in BOTH "sandbox_terrain" and
## "terrain_group_base", so a plain concatenation of the two groups lists forests/hazards twice.
static func sandbox_pieces(tree: SceneTree) -> Array:
	var out: Array = []
	for group in ["sandbox_terrain", "terrain_group_base"]:
		for n in tree.get_nodes_in_group(group):
			if not out.has(n):
				out.append(n)
	return out

## Surface raycast probe: cast straight down from this height to this depth (metres) at a
## model's base centre to find the highest ground surface beneath it (table top = 0).
const SURFACE_PROBE_TOP_Y: float = 5.0
const SURFACE_PROBE_BOTTOM_Y: float = -1.0

## Regiment facing aid (measure tool): target in the front arc vs flank/rear.
const MEASURE_FRONT_COLOR: Color = Color(0.20, 0.85, 0.95)  # cyan, matches the arrow
const MEASURE_FLANK_COLOR: Color = Color(0.95, 0.70, 0.20)  # amber, matches the flank wedges
const MEASURE_REAR_COLOR: Color = Color(0.90, 0.25, 0.25)   # red, matches the rear wedge
## Smaller font for the arc-quadrant label (20% of the original 18pt = ~4pt; the
## label is a billboard so it stays legible up close without crowding the table).
const MEASURE_AID_FONT_SIZE: int = 4
const MEASURE_AID_Y: float = 0.06  # label height above the table

## Table-UI overlays (measure line/label, drag line/label, LOS warning) must draw ABOVE the ground
## decals — blood/oil stains (transparent, render_priority 1), deployment zones (2), seize rings (3)
## — so a stain never hides them (issue #82). The LINES must also join the transparent queue, since
## an opaque material is always painted over by transparent stains regardless of no_depth_test.
const OVERLAY_UI_RENDER_PRIORITY: int = 8
const OVERLAY_UI_LABEL_PRIORITY: int = 9


func _ready() -> void:
	_drag_plane = Plane(Vector3.UP, 0)

	# Get network manager reference (deferred to ensure scene is ready)
	call_deferred("_get_network_manager")

	# Rebuild selection spill lights when the graphics preset changes (a drop to a
	# tier without the lights removes them; a raise adds/recaps them).
	GraphicsSettings.settings_applied.connect(_on_graphics_settings_applied)
	child_exiting_tree.connect(func(piece: Node) -> void:   # who is removed takes its glide along; who only joins a block glides on
		if piece.is_queued_for_deletion(): _glides.erase(piece.get_instance_id()))
	call_deferred("_follow_table_biome_changes")


## S8.5 (lead D19 = a, 06.10.): ruins and woods take the table's biome when it changes, in place (same network id,
## spot, floors and footprint), so every client follows its own synced and saved table biome. A load sets the biome
## before its pieces arrive, so it re-skins nothing. Hazard fields keep their own models.
func _follow_table_biome_changes() -> void:
	var table := get_tree().get_first_node_in_group("table")
	if table != null and table.has_signal("biome_changed"):
		table.biome_changed.connect(follow_table_biome)


func follow_table_biome(biome: String) -> void:
	if not BIOME_PREFIX.has(biome):
		return
	var prefix: String = BIOME_PREFIX[biome]
	for n in sandbox_pieces(get_tree()):
		if n is SandboxTerrainProp:
			n.retheme(prefix, _get_ruins_library())
		elif n is TerrainGroupBase:
			n.retheme(prefix)


func _get_network_manager() -> void:
	_network_manager = get_node_or_null("/root/Main/NetworkManager")


func _process(delta: float) -> void:
	preview_clock += delta
	# Rotation while R is held: every selected piece turns to FACE THE MOUSE CURSOR (aim, don't
	# guess — community feedback). Regiment trays pivot the whole block around the tray centre; loose
	# models each pivot in place around their OWN base, so a multi-model selection all "looks" the
	# same way at once. The cumulative degrees from the gesture's start facing show next to the piece.
	if _is_rotating and _selected_objects.size() > 0:
		if _selection_is_regiment_only():
			_rotate_regiments_to_cursor(delta)
		else:
			_rotate_loose_to_cursor(delta)
	else:
		_rotation_broadcast_timer = 0.0
	if _is_dragging:
		if _drag_was_networked and not _is_networked():
			on_link_lost()
		else:
			_send_held(delta)
	_keep_held_alive(delta)
	if not _remote_preview_starts.is_empty():
		restore_remote_previews(-1, _network_manager == null or _is_networked())


## Game-state gate — NOT a UI gate. Mouse OCCLUSION is the engine's job now (see _unhandled_input);
## what is left here is about game state and about KEYS, which no Control consumes on our behalf.
## A focused text field (chat input) must keep its keys: object shortcuts must not fire while typing.
## A REMOTE peer mid-load (importing an army / syncing state) must not have objects moved under them.
## Camera/pan/zoom/chat are NOT routed through this gate.
func _is_game_blocking_input() -> bool:
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return true
	# A remote peer is mid-load (importing an army / syncing state): freeze object edits.
	if _network_manager != null and _network_manager.is_any_remote_peer_busy():
		return true
	# A modal wounds edit is in progress. Its CLICKS are already the engine's (the dialog is a
	# full-rect STOP backdrop), but it only consumes ESC / - / + — so without this the object hotkeys
	# below (G/M/F/P/K/T, hold-R rotate) would still fire on the selection behind the modal.
	var ui_layer = get_tree().root.find_child("UI", true, false)
	if ui_layer:
		var wounds_dialog = ui_layer.find_child("WoundsDialog", false, false)
		if wounds_dialog and wounds_dialog is Control and wounds_dialog.visible:
			return true
	return false


## World picking lives in _unhandled_input, NEVER in _input. Godot dispatches
##     _input group  →  GUI (Control._gui_input)  →  _unhandled_input group
## and aborts as soon as the event is handled. By the time we are called, every Control that owns
## this click has already consumed it: the engine calls set_input_as_handled() when the event
## reaches a MOUSE_FILTER_STOP ancestor, or when a control calls accept_event().
##
## This REPLACES the old gui_get_hovered_control() heuristic, which ran one stage too early and read
## a motion-driven cache. It was blind to MOUSE_FILTER_PASS containers (every gap, every padding
## pixel, every IGNORE Label band in every panel), it exempted full-viewport STOP overlays (every
## modal backdrop, the open radial menu), and it went stale whenever a panel appeared or re-flowed
## under a resting cursor. All three produced the same maintainer bug: the button did not fire and
## the click opened a selection/box-select on the table behind it.
##
## THE INVARIANT THIS DEPENDS ON — see test/ui_click_ownership_test.gd:
##   interactive surface  → STOP at its own root
##   transparent holder   → IGNORE   (UI/HUD, UnitDock root, toasts, banners, decorations)
##   PASS                 → only INSIDE a surface whose root is STOP
## Break it and clicks either fall through to the table (holder left STOP-less) or the whole table
## becomes unselectable (holder left STOP) — the URGENT-024 regression.
## The ONE thing that may not wait for stage 3: motion belonging to a gesture that is already running.
## Godot routes motion to gui_find_control(pos) whenever gui.mouse_focus is NULL — precisely the state
## during a drag that STARTED on the table — and a MOUSE_FILTER_STOP ancestor then consumes it.
## Measured on 4.6.2: a drag sweeping from the table across the dice panel loses half its motion events
## at stage 3. The damage was silent, and worst for dragging: the model stopped following the cursor at
## the panel edge, but the RELEASE still arrived, so it was committed at the frozen position — a model
## placed somewhere the player never dropped it. Box-select and the ruler froze the same way.
## Only LIVE gestures are claimed here; plain hover stays in _unhandled_input where the UI can win, and
## the button that STARTS a gesture is still gated by the UI, so a drag can never begin on a panel.
func _input(event: InputEvent) -> void:
	if _photo: return
	_drag_start.input(event)
	# A pending tray right-click watches motion here too (stage 1), for the same reason: the gesture is
	# live, and the camera orbit it drives must not lose track of how far the pointer went.
	if _tray_rmb_tray != null and event is InputEventMouseMotion:
		if (event as InputEventMouseMotion).position.distance_to(_tray_rmb_press_pos) > TRAY_MENU_CLICK_SLOP_PX:
			_tray_rmb_moved = true
	if not (_is_dragging or _is_box_selecting or _is_measuring):
		return
	if event is not InputEventMouseMotion:
		return
	if _is_game_blocking_input():
		return
	if _is_dragging:
		_update_drag(event.position)
	elif _is_box_selecting:
		_update_box_selection(event.position)
	else:
		_update_measurement(event.position)


func _unhandled_input(event: InputEvent) -> void:
	if _photo or _is_game_blocking_input():
		return

	if event is InputEventMouseButton:
		var mouse_event = event as InputEventMouseButton

		# D2a floor picking: while dragging a model, the wheel steps _drag_probe_top_y instead
		# of zooming the camera. Consumed here, ahead of the camera's own wheel-zoom (reverse
		# tree order per the comment below — CameraPivot precedes ObjectManager in main.tscn,
		# so ObjectManager's _unhandled_input still fires first), so camera zoom is untouched
		# everywhere else including outside a drag.
		if _is_dragging and _drag_anchor_object != null and is_instance_valid(_drag_anchor_object) \
				and mouse_event.pressed:
			if mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				_step_drag_probe_floor_down()
				get_viewport().set_input_as_handled()
				return
			elif mouse_event.button_index == MOUSE_BUTTON_WHEEL_UP:
				_drag_probe_top_y = SURFACE_PROBE_TOP_Y
				get_viewport().set_input_as_handled()
				return

		# Solo P8/B5: while main owns the mouse for attack targeting or a Takedown model pick, no
		# selection/box-select underneath. Ordering, not politeness: the _unhandled_input group is
		# walked in REVERSE tree order, and Main is the scene root, so ObjectManager is dispatched
		# BEFORE Main and would otherwise eat the click main is waiting for.
		var main_node := get_node_or_null("/root/Main")
		if main_node != null and main_node.has_method("solo_owns_mouse") and main_node.solo_owns_mouse():
			return

		if mouse_event.button_index == MOUSE_BUTTON_LEFT:
			if mouse_event.pressed:
				# Check if we're in custom zone editing mode
				if terrain_overlay and terrain_overlay.is_editing_custom_zones():
					# Add vertex at click position (snapped to 1" grid)
					var table_pos = _get_table_position_at_screen(mouse_event.position)
					if table_pos != Vector3.INF:
						terrain_overlay.add_custom_zone_vertex(table_pos)
					return  # Don't process normal click handling

				if mouse_event.shift_pressed:
					# Shift + Left-click starts measurement
					_start_measuring(mouse_event.position)
				elif mouse_event.double_click and not mouse_event.alt_pressed:
					# Double-click a unit model → select the WHOLE unit (issue #81)
					_try_select_unit_at_mouse(mouse_event.position)
				else:
					# Left-click for selection
					_try_select_at_mouse(mouse_event.position, mouse_event.alt_pressed)
			else:
				# Mouse released
				if _is_measuring:
					_stop_measuring(mouse_event.position)
				elif _is_box_selecting:
					_finish_box_selection(mouse_event.alt_pressed)
				else:
					_stop_dragging()

		# Right-click for context menu (radial menu)
		elif mouse_event.button_index == MOUSE_BUTTON_RIGHT:
			if not mouse_event.pressed:
				# Release: a still right-click on an empty tray opens its menu (e.g. return a wiped
				# unit). Never consumed — the camera needs the release to end its orbit.
				var tray := _tray_rmb_tray
				_tray_rmb_tray = null
				if tray != null and is_instance_valid(tray) and not _tray_rmb_moved \
						and mouse_event.position.distance_to(_tray_rmb_press_pos) <= TRAY_MENU_CLICK_SLOP_PX:
					context_menu_requested.emit(mouse_event.position, [tray])
			else:
				# An empty army tray behaves like open table: the press falls through, so a right-drag
				# moves the camera. The menu waits for a still release (above). A model on the tray is
				# hit first → its menu on the press, exactly as a model on the table.
				_tray_rmb_tray = _army_tray_at_position(mouse_event.position)
				_tray_rmb_press_pos = mouse_event.position
				_tray_rmb_moved = false
				if _tray_rmb_tray == null:
					var clicked_object = _get_object_at_position(mouse_event.position, true)
					if clicked_object:
						# A DEAD model (parked on the tray) allows only one action: revive. Don't
						# select/drag it — hand it straight to the context menu, which shows a
						# revive-only menu for a "deleted" object.
						# Gate on dead_slot (J3): only a tray-parked model has it, so a blood stain
						# (collider-less — the ray falls through to a hidden delete wrapper underneath)
						# never opens the revive menu.
						if _guest_terrain(_regiment_root(clicked_object)):
							var main := get_node_or_null("/root/Main")
							if main != null:
								main.call("guest_terrain_edit_refused")
							get_viewport().set_input_as_handled()
						elif (bool(clicked_object.get_meta("deleted", false)) and clicked_object.has_meta("dead_slot")) \
								or bool(clicked_object.get_meta("embarked", false)):
							# Dead OR embarked tray models skip selection — straight to their
							# single-action menu (revive / disembark, NML-105).
							context_menu_requested.emit(mouse_event.position, [clicked_object])
							get_viewport().set_input_as_handled()
						else:
							# Select object if not already selected
							if clicked_object not in _selected_objects:
								_deselect_all()
								_add_to_selection(clicked_object)
							# Open context menu
							context_menu_requested.emit(mouse_event.position, _selected_objects.duplicate())
							get_viewport().set_input_as_handled()
					else:
						# No object under the cursor: if a pinned ruler is there, remove it
						# (else fall through so a right-drag still rotates the camera).
						_try_remove_ruler_at(mouse_event.position)

	elif event is InputEventMouseMotion:
		# Live gestures claim motion in _input (stage 1) — see the comment there. Only plain hover
		# reaches this far, and there a Control under the pointer legitimately wins.
		if not (_is_dragging or _is_box_selecting or _is_measuring):
			_update_hover(event.position)

	# Rotation: hold R key for continuous rotation - requires selection
	# Only activate if Shift is NOT pressed (Shift+R is for group rotation in main.gd)
	elif event.is_action_pressed("rotate_object") and _selected_objects.size() > 0:
		if not Input.is_key_pressed(KEY_SHIFT):
			if not _is_rotating:
				begin_rotation_capture()
			_is_rotating = true
	elif event.is_action_released("rotate_object"):
		if _is_rotating:
			commit_rotation_capture()
		_is_rotating = false

	# ESC cancels current drag and restores original positions
	elif event.is_action_pressed("ui_cancel"):
		if _is_dragging:
			_cancel_drag()

	# Range-ring + movement + ruler hotkeys (gated above by _is_game_blocking_input, so safe
	# while chatting): G cycles the range ring (off → 3 → … → 24 → off), Shift+G clears all;
	# M toggles the Advance/Rush move bands, Shift+M clears all; P pins the live measurement;
	# K clears my rulers, Shift+K (host) clears all.
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_G and range_ring_controller != null:
			if event.shift_pressed:
				range_ring_controller.clear_all()
			else:
				range_ring_controller.cycle(_selected_model_nodes())
		elif event.keycode == KEY_M and movement_range_controller != null:
			if event.shift_pressed:
				movement_range_controller.clear_all()
			else:
				movement_range_controller.toggle(_selected_model_nodes())
		elif event.keycode == KEY_F and sight_fan_toggle.is_valid():
			# F toggles the selected unit's fan; Shift+F clears every fan (frontage lives on B).
			sight_fan_toggle.call([] if event.shift_pressed else _selected_model_nodes(), event.shift_pressed)
		elif event.keycode == KEY_P and _is_measuring:
			_pin_current_measurement()
		elif event.keycode == KEY_K:
			if event.shift_pressed:
				_clear_all_rulers()
			else:
				_clear_my_rulers()
		elif event.keycode == KEY_T and move_trails != null:
			# Path painting: T hides/shows the committed move trails, Shift+T clears them
			# (local display choice — the ledger keeps its records either way).
			if event.shift_pressed:
				move_trails.clear_all()
			else:
				move_trails.toggle_trails_visible()


## Double-click handling: select the WHOLE unit under the cursor in one click (issue #81) — no box
## drag or radial "select all" needed. A regiment is selected as its movement tray (it moves as one
## block); a loose unit selects all its model nodes; a non-unit object falls back to a normal click.
##
## GH #364 / NML-1079 — "half my clicks are being ignored". The DisplayServer flags the SECOND press
## of any pair that lands on the same spot inside the double-click window (~400 ms X11 / the OS
## setting on Windows) and then clears its state, so a stream of clicks is flagged
## single/double/single/double: exactly every second one arrives here instead of at
## _try_select_at_mouse(). This branch therefore has to WIDEN a click, never swallow one — measured
## 5/10 before (test/e2e/e2e_click_drop_test.gd):
##   - a flagged press over open table returned after _deselect_all(), so no rubber band ever began;
##   - a flagged press on a unit selected it but never called _start_dragging(), so the model could
##     not be picked up.
## Both now do what the unflagged press does. The #81 feature itself is untouched: a flagged press on
## a multi-model unit still selects the whole unit.
func _try_select_unit_at_mouse(screen_pos: Vector2) -> void:
	if not selection_enabled:
		return
	var obj := _get_object_at_position(screen_pos)
	if obj == null:
		# Nothing to widen — behave exactly like a normal click (trail proof + rubber band).
		# _start_box_selection() clears the selection itself, so the old _deselect_all() is kept.
		_try_select_at_mouse(screen_pos, false)
		return
	if _guest_terrain(obj):
		return
	var tray := _regiment_tray_of(obj)
	if tray != null:
		_deselect_all()
		_add_to_selection(tray)
		_start_dragging(screen_pos)
		return
	var models := UnitUtils.get_combined_unit_models(obj)  # unit + attached heroes (#81)
	# J6: a select action yields ONLY the type (alive/dead) of the model it started on — double-clicking
	# an alive model grabs the unit's ALIVE models; a parked casualty grabs that unit's DEAD models. So
	# a battlefield double-click never drags parked casualties in, and tray revive-select stays clean.
	var want_dead := bool(obj.get_meta("deleted", false))
	var typed: Array[Node3D] = []
	for m in models:
		if is_instance_valid(m) and bool(m.get_meta("deleted", false)) == want_dead:
			typed.append(m)
	if typed.size() <= 1:
		_try_select_at_mouse(screen_pos, false)  # single model of this type — normal select
		return
	_deselect_all()
	for m in typed:
		_add_to_selection(m)
	_start_dragging(screen_pos)   # #364: a widened selection is still a grab — the unit must move


func _try_select_at_mouse(screen_pos: Vector2, alt_pressed: bool = false) -> void:
	# Skip selection if disabled (e.g., map layout mode)
	if not selection_enabled:
		return

	var camera = get_viewport().get_camera_3d()
	if not camera:
		return

	var from = camera.project_ray_origin(screen_pos)
	var to = from + camera.project_ray_normal(screen_pos) * 100

	var space_state = get_world_3d().direct_space_state
	var query = PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 0xFFFFFFFF
	query.collide_with_bodies = true

	var result = space_state.intersect_ray(query)

	if result and result.collider:
		var collider = result.collider

		# Check if it's a selectable object (not the table)
		if collider.is_in_group("selectable"):
			# A lock click is for L alone. A regular selection would also allow rotation.
			if is_object_locked(collider):
				_deselect_all()
				if not _temporary_hold(collider) and not collider.is_in_group("objective"):
					_unlock_target = collider if collider.get_meta("locked", false) else _regiment_root(collider)
				return

			# Objectives are fixed by the map: right-click captures them (radial
			# menu), but left-click must not select or drag them.
			if collider.is_in_group("objective"):
				return

			# Regiments (AoF:R): clicking a model selects its movement-tray block, so
			# drag/rotate act on the whole regiment. Loose models resolve to themselves.
			var target := _regiment_root(collider)
			if _guest_terrain(target):
				return

			# NOTE: another player's models CAN be selected (to inspect their stats and
			# show range/movement rings on them) — they just can't be MOVED. The own-only
			# gate lives in the drag path (_start_dragging / _update_drag), not here.

			var already_selected = target in _selected_objects

			if alt_pressed:
				# Alt+click: toggle selection (add/remove from selection)
				_toggle_object_selection(target)
				# Only start dragging if object is now selected
				if target in _selected_objects:
					_start_dragging(screen_pos)
			elif already_selected:
				# Clicking on already-selected object: just start dragging (keep multi-selection)
				_start_dragging(screen_pos)
			else:
				# Normal click on unselected object: replace selection
				_deselect_all()
				_add_to_selection(target)
				_start_dragging(screen_pos)
			return

	# Path painting click-proof: a click that hit no selectable may sit on a committed
	# trail — surface its measured proof ("Unit — X.X\" moved"). Deliberately does NOT
	# consume the click, so box selection below keeps working.
	if move_trails != null:
		var proof_pos := _get_table_position_at_screen(screen_pos)
		if proof_pos != Vector3.INF:
			move_trails.try_proof_at(proof_pos)

	# Anything else starts a box selection: the table, a terrain prop (walls,
	# containers, trees...) or empty space past the table edge. Requiring a TABLE hit
	# here made the rubber band feel view-angle dependent — at shallow camera angles
	# (or with the cursor over terrain) the ray missed the table collider and no box
	# ever appeared.
	_start_box_selection(screen_pos, alt_pressed)


## Free-move (community feedback): the ownership lock is lifted for EVERYONE at the table — anyone may
## move any model (fully solo / self-refereed games). SESSION state: only the HOST's toggle sets it, the
## value syncs to every peer through the table-settings broadcast, so guests may move the host's army
## too — they just cannot operate the toggle.
var host_free_move: bool = false:
	set(value):
		host_free_move = value
		if not value:
			drop_foreign_hand()


## Put back any held drag or turn that now includes a piece this table may no longer move.
func drop_foreign_hand(told := false) -> void:
	var bad_drag := _drag_start_positions.keys().any(func(o):
		return is_instance_valid(o) and _foreign_owner_slot(o) > 0 and not CoreActivation.push_handle(_drag_unit_of(o)))
	var bad_turn := _rotation_capture.keys().any(func(o):
		return is_instance_valid(o) and _foreign_owner_slot(o) > 0)
	if bad_drag or bad_turn:
		put_down(true, told)


## Whose unit or model this is; 0 when nobody owns it.
func _owner_slot_of(obj: Object) -> int:
	if obj == null:
		return 0
	if obj is GameUnit:
		return int((obj as GameUnit).unit_properties.get("player_id", 0))
	if obj.has_meta("opr_player_id"):
		return int(obj.get_meta("opr_player_id"))
	if obj is Node3D:
		var gu := UnitUtils.get_game_unit(obj)
		if gu != null:
			return int(gu.unit_properties.get("player_id", 0))
	return 0


## In multiplayer you may only select/move your OWN models. Returns the foreign
## owner's player slot if `obj` is an OPR model owned by a DIFFERENT player, else 0.
## Fail-open by design: outside multiplayer, and for terrain / unowned props / any
## object whose owner can't be read, this returns 0 so nobody is ever locked out
## of their own pieces. Owner identity uses the stable player slot, not peer_id.
func _foreign_owner_slot(obj: Object) -> int:
	if obj == null or not _network_manager or not _network_manager.is_multiplayer_active():
		return 0
	if host_free_move:
		return 0
	var owner := _owner_slot_of(obj)
	if owner <= 0:
		return 0
	# Solo (goal 001): a designated AI army is never "foreign" — the human owns the physical table and
	# may always adjust the AI's models (this is also the future co-op path: the AI army has no peer).
	# #196: unless a connected human actually SITS on that slot — then the designation is void
	# and the ownership lock protects the human like any other player.
	var main_node := get_parent() if get_parent() != null and get_parent().has_method("coop_may_drag_foreign_unit") else get_node_or_null("/root/Main")
	if main_node != null and main_node.get("solo_ai_slots") is Dictionary \
			and (main_node.get("solo_ai_slots") as Dictionary).has(owner) \
			and not _network_manager.slot_has_human_peer(owner):
		return 0
	var my_slot: int = _network_manager.get_my_player_slot()
	# Fail open while our own slot is still pending (0, the sub-second window right after
	# (re)connect): NEVER lock a player out of their own army because the slot hasn't landed.
	if my_slot <= 0:
		return 0
	if owner != my_slot and main_node != null and main_node.has_method("coop_may_drag_foreign_unit"):
		var unit: GameUnit = obj as GameUnit if obj is GameUnit else _drag_unit_of(obj as Node3D)
		if bool(main_node.coop_may_drag_foreign_unit(owner, unit)):
			return 0
	return owner if owner != my_slot else 0


## Activation rights in multiplayer belong to the unit's own seat only. Unlike the drag gate this
## does not fail open for free move or a pending slot, and a designated AI unit stays with the
## computer turn. Owner identity is the stable player slot.
func _activation_owner_refused(obj: Object) -> bool:
	if obj == null or not _network_manager or not _network_manager.is_multiplayer_active():
		return false
	var owner := _owner_slot_of(obj)
	var main_node := get_node_or_null("/root/Main")
	if main_node != null and main_node.get("solo_ai_slots") is Dictionary \
			and (main_node.get("solo_ai_slots") as Dictionary).has(owner) \
			and not _network_manager.slot_has_human_peer(owner):
		return false
	var my_slot: int = _network_manager.get_my_player_slot()
	if my_slot <= 0:
		return true
	return owner != my_slot


func guest_terrain_editor() -> bool:
	return _network_manager != null and _network_manager.follows_a_host()


## Whether a press on the table acts on the table now: not in the map editor, not in photo view, not while another
## player is still joining.
func takes_table_input() -> bool:
	return selection_enabled and not _photo \
			and not (_network_manager != null and _network_manager.is_any_remote_peer_busy())


func _guest_terrain(obj: Node3D) -> bool:
	return obj != null and UnitUtils.is_terrain(obj) and guest_terrain_editor()


## Add an object to the current selection. Another player's models may be selected (to
## inspect / ring them); the own-only restriction is on MOVEMENT (the drag path), not here.
func _add_to_selection(obj: Node3D) -> bool:
	if _guest_terrain(obj):
		return false
	if obj in _selected_objects:
		return true

	end_glide(obj, false)   # a look at a walking unit does not hurry it
	_selected_objects.append(obj)
	# Clear any gold hover overlay on this object first, then apply the green glow,
	# so the two material overlays never fight over the same mesh.
	_hover_glow.set_target(null)
	_highlight_object(obj)
	AudioManager.play_sfx(AudioManager.SFXType.MODEL_SELECT)
	selection_changed.emit(_selected_objects)
	return true


## Remove an object from the current selection
func _remove_from_selection(obj: Node3D) -> void:
	if obj not in _selected_objects:
		return

	_selected_objects.erase(obj)
	_unhighlight_object(obj)

	selection_changed.emit(_selected_objects)


## Toggle an object's selection state (Ctrl+click behavior)
func _toggle_object_selection(obj: Node3D) -> void:
	if obj in _selected_objects:
		_remove_from_selection(obj)
	else:
		_add_to_selection(obj)


## Deselect all objects
func _deselect_all() -> void:
	_unlock_target = null
	for obj in _selected_objects:
		if is_instance_valid(obj):
			_unhighlight_object(obj)
	_selected_objects.clear()
	selection_changed.emit(_selected_objects)


## Public: Get currently selected objects
func get_selected_objects() -> Array[Node3D]:
	return _selected_objects.duplicate()


## The pieces the drag in flight has lifted: what its release judges.
func lifted() -> Array:
	return _drag_start_positions.keys()


## Selected miniature nodes (for the range-ring hotkey). Skips objectives/terrain/trays.
func _selected_model_nodes() -> Array:
	var out: Array = []
	for obj in _selected_objects:
		if obj is Node3D and is_instance_valid(obj) and obj.is_in_group("miniature"):
			out.append(obj)
	return out


## Set the selected movement action (OFF / ADVANCE / RUSH — the "Movement" selector above the
## dice tray). Drives both the legacy opt-in straight clamp and the STRICT dry-brush arc cap.
## Applies to the NEXT drag; if the action is switched DURING a drag, the strict cap re-resolves
## live so the dry-brush band updates immediately.
func set_movement_cap(mode: int) -> void:
	_movement_cap = mode
	if _is_dragging:
		_resolve_drag_caps()
	else:
		for obj in _selected_objects:
			if is_instance_valid(obj) and obj is RegimentTray:
				CoreActivation.preview_block(get_parent(), obj)


## A formation translates together, so its least remaining distance governs. Only the models
## picked up pay for their own earlier trails. Difficult terrain still applies to the whole unit.
func _pickup_budget() -> void:
	_walked_before_drag = -1.0
	_free_play = false
	_drag_hit_difficult = false
	_difficult_left_in = INF
	_spent_in = {}
	var main := get_node_or_null("/root/Main")
	var anchor := _cap_anchor_model_node()
	if main == null or anchor == null or _is_reserve_placement(anchor):
		return
	var unit := _activation_unit_of(anchor)
	var paths := CoreActivation.pickup_paths(main, unit)
	if paths.is_empty():
		# A table without an active core move path is free play, and so is any unit
		# without an open core session (an AI-seat model moved by hand): count its own
		# trail across pickups instead of an activation.
		_free_play = unit != null and move_trails != null and main.has_method("core_bands") \
				and (not CoreActivation.applies(main) or not CoreActivation.session_open(unit.unit_id)) \
				and not CoreActivation.last_move_open(unit)
		return
	for node in paths:
		if node == anchor or _drag_start_positions.has(node):
			_spent_in[node] = priced_walk_inches(paths[node], node)
			_walked_before_drag = maxf(_walked_before_drag, _spent_in[node] / METERS_TO_INCHES)
	_drag_hit_difficult = _core_holds(CoreActivation.drag_difficult(main, unit, {}, _spent_in))


## Takes the core's answer for the limit in Difficult terrain (`CoreActivation.drag_difficult`): does it hold this move?
func _core_holds(left_in: float) -> bool:
	_difficult_left_in = left_in if left_in >= 0.0 else INF
	return _difficult_left_in < INF


func _difficult_left() -> float:
	return _difficult_left_in / METERS_TO_INCHES if _difficult_left_in < INF else maxf(0.0, DIFFICULT_CAP_IN / METERS_TO_INCHES - maxf(0.0, _walked_before_drag))


## Each question owns its origins. The first ring or pickup sees the model before it moves.
func movement_origin(node: Node3D) -> Vector3:
	var pick := CoreActivation.replace_pick
	if not pick.has("band") or CoreActivation.acting(_drag_unit_of(node)) != pick.unit:
		return node.global_position
	var origins: Dictionary = pick.get_or_add("origins", {})
	return origins.get_or_add(node, rest_of(node))


## Where the loose figures of `unit` and its Heroes stand, and which way they face, while a question is answered by a drag. A block goes back
## with its tray.
func loose_places(unit: GameUnit) -> Dictionary:
	var stood := {}
	for m: ModelInstance in unit.get_alive_models_with_attached():
		if is_instance_valid(m.node) and not m.node.get_parent() is RegimentTray:
			finish_lowering(m.node)
			stood[m.node] = [rest_of(m.node), m.node.rotation.y]
	return stood


## Who takes a figure in hand, by drag, turn or a formation key, finds it on the ground and at the end of its walk.
func finish_lowering(obj: Node3D) -> void:
	walks.finish(obj)
	if is_instance_valid(obj) and obj.has_meta("drop_tween"):
		var drop: Tween = obj.get_meta("drop_tween")
		if drop.is_valid():
			drop.custom_step(1.0)
		obj.remove_meta("drop_tween")


func finish_all_lowering() -> void:
	for drop: Tween in _lowering:
		if drop.is_valid():
			drop.custom_step(1.0)
	_lowering.clear()


## The one way back to what `loose_places` has kept. Every step of a drag is sent as it goes. The answer lands from where the figures stood,
## and a place nobody has confirmed was only shown. `turns`: the way they face too, for the player has confirmed none. `told`: by the table
## that asked, to every other one. All are sent then, moved or not: another table may be a step ahead.
func put_back(stood: Dictionary, turns := true, told := false) -> void:
	var batch: Array = []
	var faced: Array = []
	for node in stood:
		if is_instance_valid(node) and not is_parked(node):
			node.global_position = stood[node][0]
			if turns:
				node.rotation.y = stood[node][1]
			if node.has_meta("network_id"):
				batch.append_array([int(node.get_meta("network_id")), node.global_position.x, node.global_position.y, node.global_position.z])
				faced.append_array([int(node.get_meta("network_id")), node.rotation.y])
	if told and not batch.is_empty() and _is_networked():
		_network_manager.broadcast_move_batch(batch)
		if turns:
			_network_manager.broadcast_rotation_batch(faced)


## A figure that has fallen, was removed or is aboard a transport: it lies beside the table and stays there.
static func is_parked(node: Node3D) -> bool:
	return node.get_meta("deleted", false) or node.get_meta("embarked", false)


## Lands a turn the keys hold, R or Shift+R, where it stands.
func land_held_turn() -> void:
	if turn_is_held():
		commit_rotation_capture()
	_is_rotating = false


## Every piece the hand is moving or turning now.
func held_pieces() -> Array:
	var held: Array = (_drag_start_positions.keys() if _is_dragging else []) + _rotation_capture.keys()
	return held.filter(func(o: Variant) -> bool: return is_instance_valid(o))


## The one end of all that this table holds, turns or lowers. It goes down where it is, as with the mouse and the key. Or it goes `back` to where the
## player took it up, and the gesture leaves nothing to undo. `told`: the other tables have seen it on its way and hear where it went back to.
## Afterwards no frame and no released key moves a figure.
func put_down(back := false, told := false) -> void:
	if back:
		var turned_back: Array = []
		var moved_back: Array = []
		for obj in _rotation_capture:
			if is_instance_valid(obj):
				obj.rotation.y = _rotation_capture[obj]
				obj.global_position = _rotation_capture_pos.get(obj, obj.global_position)
				if obj is RegimentTray and not obj.path_preview.is_empty():
					CoreActivation.preview_block(get_parent(), obj)
				if told and obj.has_meta("network_id"):
					var nid := int(obj.get_meta("network_id"))
					turned_back.append_array([nid, obj.rotation.y])
					if _turned_around.has(obj):
						moved_back.append_array([nid, obj.global_position.x, obj.global_position.y, obj.global_position.z])
		_rotation_capture_pos.clear()
		_turned_around.clear()
		_forget_held_turn()
		_cancel_drag(told, true)
		if told and _is_networked():
			if not moved_back.is_empty():
				_network_manager.broadcast_move_batch(moved_back)
			if not turned_back.is_empty():
				_network_manager.broadcast_rotation_batch(turned_back)
		end_held_input()
	elif turn_is_held():
		commit_rotation_capture()
	_is_rotating = false
	if _is_dragging:
		_stop_dragging()
	finish_all_lowering()


## Stop the formation where its first model would leave its own circle. The ray starts
## at this pickup, so the player can still move back across the original centre.
func _limit_step(delta: Vector3) -> Vector3:
	var pick := CoreActivation.replace_pick
	if not pick.has("band") or delta.is_zero_approx():
		return delta
	var origins: Dictionary = pick.get("origins", {})
	var radius := float(pick.band) / METERS_TO_INCHES
	var direction := delta.normalized()
	var distance := delta.length()
	for node in _drag_start_positions:
		if not origins.has(node):
			continue
		var offset: Vector3 = _drag_start_positions[node] - origins[node]
		offset.y = 0.0
		var along := offset.dot(direction)
		var chord := sqrt(maxf(0.0, radius * radius - offset.length_squared() + along * along))
		distance = minf(distance, maxf(0.0, chord - along))
	return direction * distance


## Inches `node` has walked of the move it is on. A unit asked for a move after a melee, or to be placed, starts that move where it
## stands: nothing it or its joined Hero walked before counts.
func spent_move_inches(node: Node3D, unit: GameUnit = null, fetched := {}) -> float:
	var u := unit if unit != null else _activation_unit_of(node)
	if u == null or CoreActivation.replacing(u):
		return 0.0
	var main := get_parent()
	var host := CoreActivation.acting(u)
	# A block moves as one tray. Its ledger has one walk per drop, keyed by the tray.
	if main != null and CoreActivation.applies(main) and CoreActivation.session_open(host.unit_id) \
			and not (node is RegimentTray and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE):
		if not fetched.has(host):
			fetched[host] = CoreActivation.pickup_paths(main, host)
		var paths: Dictionary = fetched[host]
		return priced_walk_inches(paths[node], node) if paths.has(node) else 0.0
	if move_trails != null and move_trails.ledger != null:
		return move_trails.ledger.travel_inches(int(u.unit_properties.get("player_id", 0)), u.unit_id, int(node.get_meta("network_id", 0)))
	return 0.0


## Use the same model bands as the ruler. The least remaining distance, not
## necessarily the slowest model or the anchor, limits a formation.
func _free_play_budget() -> float:
	var remaining := INF
	var limit := 0.0
	var fetched := {}   # acting unit -> its pick-up paths, read once for all its models
	for node in _drag_start_positions:
		var unit := _drag_unit_of(node)
		if unit == null:
			continue
		var spent: float = spent_move_inches(node, unit, fetched)
		var band := _cap_band_inches(_human_bands(_cap_model_of(node)))
		if band - spent < remaining:
			remaining = band - spent
			_walked_before_drag = spent / METERS_TO_INCHES
			limit = band / METERS_TO_INCHES
	return limit


func _prior_readout_inches() -> float:
	return _walked_before_drag * METERS_TO_INCHES if _free_play and _path_cap else 0.0


func _resolve_drag_caps() -> void:
	_movement_cap_meters = _compute_movement_cap_meters()
	_strict_cap_meters = _compute_strict_cap_meters()
	if _drag_anchor_object is RegimentTray and _drag_start_positions.size() == 1:
		var path := CoreActivation.preview_block(get_parent(), _drag_anchor_object)
		# A Shaken block has a turn guide only. Its drop still explains why it cannot walk.
		if path.has("accepted") and path.has("left_in"):
			_walked_before_drag = float(path.spent_in) / METERS_TO_INCHES
			_path_cap = _strict_movement_enforced()
			_movement_cap_meters = float(path.left_in) / METERS_TO_INCHES if _path_cap else 0.0
			_strict_cap_meters = _movement_cap_meters
			return
	var full := _strict_cap_meters if _strict_cap_meters > 0.0 else _movement_cap_meters
	if _free_play and full > 0.0:
		full = _free_play_budget()
	elif full > 0.0 and _walked_before_drag >= 0.0:
		# The least any picked model has left holds the formation; `_walked_before_drag` stays the furthest walked (Difficult cap).
		var most := _walked_before_drag
		full = most + _free_play_budget() - _walked_before_drag
		_walked_before_drag = most
	# A unit that left its transport gets no "used up" band (it would hold still, silently): the drop is refused, with the sentence.
	_path_cap = _walked_before_drag >= 0.0 and full > 0.0 and not CoreActivation.exit_spent(_activation_unit_of(_cap_anchor_model_node()))
	if not _path_cap:
		return
	_movement_cap_meters = maxf(0.0, full - _walked_before_drag)
	if _drag_hit_difficult:
		_movement_cap_meters = minf(_movement_cap_meters, _difficult_left())
	if _strict_cap_meters > 0.0:
		_strict_cap_meters = _movement_cap_meters


## The active cap distance in metres for the current selection (0 = no cap). Reads the selected
## model's Advance/Rush allowance from the movement-range controller (Fast/Slow/Swift/aura-aware).
## An AMBUSH-RESERVE unit is never capped (maintainer field find): dragging it from the tray onto
## the table is DEPLOYMENT, not a move — the cap forced placement in stuttered capped drags.
## The human's bands (Musician included) when the controller offers them; a plain bands_for_model
## controller (test stubs) keeps working. One-core P3 step 28: the core's bands come first for a unit whose
## activation is open on the core move path (main's core_bands; empty for every other unit and with the flag off).
func _human_bands(node: Node3D) -> Dictionary:
	var main := get_node_or_null("/root/Main")
	if main != null and main.has_method("core_bands"):
		var core: Dictionary = main.call("core_bands", _activation_unit_of(node), _drag_unit_of(node),
			UnitUtils.get_model_instance(node))
		if not core.is_empty():
			return core
	if movement_range_controller.has_method("ui_bands_for_model"):
		return movement_range_controller.ui_bands_for_model(node)
	return movement_range_controller.bands_for_model(node)


func _compute_movement_cap_meters() -> float:
	if _movement_cap == MovementCap.OFF or movement_range_controller == null:
		return 0.0
	var models := _selected_model_nodes()
	if models.is_empty() and _cap_anchor_model_node() != null:
		models.append(_cap_anchor_model_node())
	if models.is_empty() or not movement_range_controller.has_method("bands_for_model"):
		return 0.0
	if _is_reserve_placement(models[0]):
		return 0.0
	var bands: Dictionary = _human_bands(models[0])
	var inches: float = _cap_band_inches(bands)
	return inches / METERS_TO_INCHES


## The STRICT "dry brush" arc cap (metres) for this drag, or 0 when not enforced. Enforced when
## the persisted "Enforce Movement Limit" setting is on AND play has begun (never during
## deployment) AND the anchor resolves to a real model with a movement band. The cap FOLLOWS THE
## SELECTED MOVEMENT ACTION (the "Movement" selector above the dice tray): ADVANCE -> the Advance
## band, RUSH/CHARGE -> the Rush/Charge band (Fast/Slow/Swift/aura-aware — the same bands the
## movement system computes). With no action selected yet (OFF) it falls back to the MAX legal
## move (Rush/Charge). Purely the MOVEMENT path/ruler — shooting and every other action untouched.
## A group drag takes the smallest band of its dragged models (MOVE_GAPS D1).
func _compute_strict_cap_meters() -> float:
	if not _strict_movement_enforced() or movement_range_controller == null:
		return 0.0
	if not movement_range_controller.has_method("bands_for_model"):
		return 0.0
	var node := _cap_anchor_model_node()
	if node == null or _is_reserve_placement(node):
		return 0.0
	var bands: Dictionary = _human_bands(node)
	var inches: float = _cap_band_inches(bands)
	# MOVE_GAPS D1 (maintainer, 12.11.): a group drag is capped by its SLOWEST model, so a joined
	# hero slower than its host (or a host slower than its hero) never moves past its own band.
	for obj in _drag_start_positions:
		var member := _cap_model_of(obj)
		if member != null and member != node and UnitUtils.get_game_unit(member) != null:
			inches = minf(inches, _cap_band_inches(_human_bands(member)))
	if inches <= 0.0:
		return 0.0
	return inches / METERS_TO_INCHES


## The band distance (inches) the strict cap uses for the currently-selected action: the Advance
## band for ADVANCE, the selected RUSH or CHARGE band, or their maximum for OFF.
func _cap_band_inches(bands: Dictionary) -> float:
	if _movement_cap == MovementCap.ADVANCE:
		return float(bands.get("advance", 6))
	var rush := float(bands.get("rush", 12))
	var charge := float(bands.get("charge", rush))
	if _movement_cap == MovementCap.RUSH:
		return rush
	if _movement_cap == MovementCap.CHARGE:
		return charge
	return maxf(rush, charge)


## Dragging a unit that is still in AMBUSH RESERVE onto the table is DEPLOYMENT, not a move — the
## rules place reserves freely (>9" from enemies), they do not spend a movement allowance. Both caps
## ask this; the soft one always did, the strict one did not, so with "Enforce Movement Limit" on the
## reserve drag snapped back to the Advance band (maintainer, TC-006).
func _is_reserve_placement(model_node: Node) -> bool:
	if model_node == null or not model_node.has_meta("game_unit"):
		return false
	var gu = model_node.get_meta("game_unit")
	return gu is GameUnit and SoloController.waits_in_reserve(gu)


## Is Strict movement enforcement active right now? Persisted preference ON and the game is in
## the PLAYING phase (no cap while deploying — models are being placed, not moved). Ambush arrivals
## are the exception that the phase check alone misses: they happen mid-GAME but are placement.
func _strict_movement_enforced() -> bool:
	if get_node_or_null("/root/GraphicsSettings") == null or not GraphicsSettings.enforce_movement_limit:
		return false
	var army := get_node_or_null("/root/Main/OPRArmyManager")
	if army != null and army.has_method("is_deployment_phase") and army.is_deployment_phase():
		return false
	return true


## The model node the strict cap measures the band from: the dragged anchor itself when it is a
## miniature, else (regiment tray) its first live member. null for a non-model drag (terrain/dice).
func _cap_anchor_model_node() -> Node3D:
	var node := _cap_model_of(_drag_anchor_object)
	if node == null:
		for obj in _drag_start_positions:
			if obj is RegimentTray:
				node = _cap_model_of(obj)
				if node != null:
					break
	return node


func _cap_model_of(a: Node3D) -> Node3D:
	if not is_instance_valid(a):
		return null
	if a.is_in_group("miniature"):
		return a
	if a is RegimentTray or a.is_in_group(RegimentTray.GROUP):
		for child in a.get_children():
			if child is Node3D and child.has_meta("model_instance") and child.is_in_group("miniature") and not child.get_meta("deleted", false):
				return child
	return null


## Public: Select specific objects (replaces current selection)
func select_objects(objects: Array) -> void:
	_deselect_all()
	for obj in objects:
		if obj is Node3D and is_instance_valid(obj):
			_add_to_selection(obj)


## Get the selectable object at screen position (for right-click context menu)
## The army tray under the cursor (group "army_tray"), or null. Only when the tray is the FIRST
## hit — a live model on the tray blocks it (so a model's own menu wins).
func _army_tray_at_position(screen_pos: Vector2) -> Node3D:
	var camera = get_viewport().get_camera_3d()
	if not camera:
		return null
	var from = camera.project_ray_origin(screen_pos)
	var to = from + camera.project_ray_normal(screen_pos) * 100
	var query = PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 0xFFFFFFFF
	query.collide_with_bodies = true
	# The table's collision reaches past its edge, under the trays, and its top lies at the same height: either of the two could be met first.
	var table := get_tree().get_first_node_in_group("table") as CollisionObject3D
	if table != null:
		query.exclude = [table.get_rid()]
	var result = get_world_3d().direct_space_state.intersect_ray(query)
	if result and result.collider and result.collider.is_in_group("army_tray") and result.normal.y > 0.5:   # its top: the table hides its side
		return result.collider
	return null


func _get_object_at_position(screen_pos: Vector2, allow_embarked := false) -> Node3D:
	var camera = get_viewport().get_camera_3d()
	if not camera:
		return null

	var from = camera.project_ray_origin(screen_pos)
	var to = from + camera.project_ray_normal(screen_pos) * 100

	var space_state = get_world_3d().direct_space_state
	var query = PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 0xFFFFFFFF
	query.collide_with_bodies = true

	var result = space_state.intersect_ray(query)

	if result and result.collider:
		if result.collider.is_in_group("selectable"):
			if not is_object_locked(result.collider, allow_embarked):
				# Right-click keeps the actual model (the radial menu acts per model:
				# wounds, markers...). Left-click selection resolves to the tray block.
				return result.collider

	return null


## Resolve a clicked node to its selection target: a regiment model resolves to its
## movement-tray block (so the whole regiment is selected/dragged/rotated); any other
## node resolves to itself. Keyed off the "regiment_tray" meta set by RegimentTray.
func _regiment_root(node: Node) -> Node3D:
	if node and node.has_meta(RegimentTray.MEMBER_META):
		var tray = node.get_meta(RegimentTray.MEMBER_META)
		if is_instance_valid(tray):
			return tray
	# A click on a terrain-cluster member (tree/mine) resolves to its shared movable base.
	if node and node.has_meta(TerrainGroupBase.MEMBER_META):
		var base = node.get_meta(TerrainGroupBase.MEMBER_META)
		if is_instance_valid(base):
			return base
	return node as Node3D


## Resolve a measured object (a regiment member model) to its RegimentTray, or null if
## it is not part of a regiment block.
func _regiment_tray_of(obj: Node3D) -> RegimentTray:
	if obj and obj.has_meta(RegimentTray.MEMBER_META):
		var tray = obj.get_meta(RegimentTray.MEMBER_META)
		if tray is RegimentTray and is_instance_valid(tray):
			return tray
	return null


## Regiment facing aid for the measure line: when exactly one endpoint is a regiment
## block, label which arc the OTHER endpoint lies in (Front / Left Flank / Rear /
## Right Flank), anchored at the regiment endpoint. AoF:R v3.5.1 p.5 — four 90°
## quadrants. Display only — no rule enforced; hidden when neither or both endpoints
## are regiments.
func _update_front_arc_aid(start_pos: Vector3, end_pos: Vector3) -> void:
	var start_tray := _regiment_tray_of(_measure_start_object)
	var end_tray := _regiment_tray_of(_measure_end_object)

	var tray: RegimentTray = null
	var target := Vector3.ZERO  # the non-regiment endpoint we classify
	var anchor := Vector3.ZERO  # where the label sits (the regiment endpoint)
	if start_tray and not end_tray:
		tray = start_tray
		target = end_pos
		anchor = start_pos
	elif end_tray and not start_tray:
		tray = end_tray
		target = start_pos
		anchor = end_pos

	if tray == null:
		if _measure_front_label:
			_measure_front_label.visible = false
		return

	var quadrant := tray.classify_arc(target)
	if not _measure_front_label:
		_measure_front_label = Label3D.new()
		_measure_front_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_measure_front_label.no_depth_test = true
		_measure_front_label.render_priority = OVERLAY_UI_LABEL_PRIORITY  # above ground stains (issue #82)
		_measure_front_label.font_size = MEASURE_AID_FONT_SIZE
		add_child(_measure_front_label)
		PhotoView.mark(_measure_front_label)
	_measure_front_label.visible = true
	_measure_front_label.text = RegimentFacingVisualizer.quadrant_label(quadrant)
	_measure_front_label.modulate = _arc_label_color(quadrant)
	_measure_front_label.global_position = Vector3(anchor.x, MEASURE_AID_Y, anchor.z)


## Colour for the measure-tool arc label by quadrant (matches the wedge colours).
static func _arc_label_color(quadrant: RegimentFacingVisualizer.ArcQuadrant) -> Color:
	match quadrant:
		RegimentFacingVisualizer.ArcQuadrant.FRONT:
			return MEASURE_FRONT_COLOR
		RegimentFacingVisualizer.ArcQuadrant.REAR:
			return MEASURE_REAR_COLOR
		_:
			return MEASURE_FLANK_COLOR


## Photo view (F9): put the selection glow and spill light away while the view is on, and bring them back from
## the selection that stands at the exit — the selection itself is never touched.
func photo_view(on: bool) -> void:
	_photo = on
	_hover_glow.set_target(null)
	for obj in _selected_objects:
		if not is_instance_valid(obj):
			continue
		if on:
			_unhighlight_object(obj)
		else:
			_highlight_object(obj)


## Public wrapper so external UI (the unit-card dock) can drive the hover glow from a card hover.
func set_hover_target(node: Node3D) -> void:
	if not _photo: _hover_glow.set_target(node)


## Updates the hover glow to the selectable currently under the cursor (or none).
func _update_hover(screen_pos: Vector2) -> void:
	if not selection_enabled or _photo:
		_hover_glow.set_target(null)
		return
	if GraphicsSettings.calm_mode:
		# Calm: no blooming gold hover glow — the selection green stays the only marker.
		_hover_glow.set_target(null)
		return
	var obj: Node3D = _get_object_at_position(screen_pos)
	if obj != null and obj in _selected_objects:
		obj = null  # selected objects keep their green glow; no gold hover on top
	_hover_glow.set_target(obj)
	if obj != _hover_hint_obj:
		_hover_hint_obj = obj
		hover_changed.emit(obj)


## Highlight a selected object with a green model glow (material_overlay), saving
## any previous overlay per mesh so it can be restored on deselect, and cast a real
## green spill light from it onto the surrounding ground / minis / mist.
func _highlight_object(obj: Node3D) -> void:
	if _photo: return
	var mat := _get_selection_glow_material()
	for mesh: MeshInstance3D in _collect_glow_meshes(obj):
		if not mesh.has_meta("_sel_prev_overlay"):
			mesh.set_meta("_sel_prev_overlay", mesh.material_overlay)
		mesh.material_overlay = preload("res://scripts/visual/bone_texture_idle.gd").overlay_for(mesh, mat)
	_add_spill_light(obj)


## Remove the green selection glow, restoring the previous overlay per mesh, and
## remove the spill light.
func _unhighlight_object(obj: Node3D) -> void:
	for mesh: MeshInstance3D in _collect_glow_meshes(obj):
		if mesh.has_meta("_sel_prev_overlay"):
			mesh.material_overlay = mesh.get_meta("_sel_prev_overlay")
			mesh.remove_meta("_sel_prev_overlay")
	_remove_spill_light(obj)


func _collect_glow_meshes(obj: Node3D) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	for node: MeshInstance3D in obj.find_children("*", "MeshInstance3D", true, false):
		result.append(node)
	return result


## Spawn the green spill light under a selected object. No-op if already present, if
## spill lights are disabled for the current preset, or if the per-preset cap is hit.
func _add_spill_light(obj: Node3D) -> void:
	if _photo or not _spill_lights_enabled():
		return
	if GraphicsSettings.calm_mode:
		return   # Calm: no glowing green light spraying onto the table from the selection
	if obj.get_node_or_null(NodePath(String(SelectionSpillLight.NODE_NAME))) != null:
		return
	# Live count from the tree (not a manual counter) so freeing a selected object
	# without going through deselect can't desync the cap. The green overlay still
	# marks any mini left unlit past the cap.
	if get_tree().get_node_count_in_group(SelectionSpillLight.GROUP) >= _spill_light_cap():
		return
	var light := SelectionSpillLight.new()
	obj.add_child(light)
	light.setup(_object_ground_radius(obj))


## Free the spill light under an object, if any. Detaches immediately (not just
## queue_free, which defers) so a same-frame rebuild — e.g. _on_graphics_settings_applied
## removing then re-adding — sees a clean tree/group state instead of the stale light.
func _remove_spill_light(obj: Node3D) -> void:
	var light := obj.get_node_or_null(NodePath(String(SelectionSpillLight.NODE_NAME)))
	if is_instance_valid(light):
		obj.remove_child(light)
		light.queue_free()


## Spill lights are the premium layer: on from MEDIUM up (where glow + volumetric fog
## are also enabled), off on PERFORMANCE/LOW/CUSTOM where FPS is the priority.
func _spill_lights_enabled() -> bool:
	var tier: int = GraphicsSettings.current_preset
	return tier == GraphicsSettings.QualityPreset.MEDIUM \
		or tier == GraphicsSettings.QualityPreset.HIGH \
		or tier == GraphicsSettings.QualityPreset.ULTRA


## Hard cap on concurrent spill lights, scaling with tier (conservative starts).
func _spill_light_cap() -> int:
	match GraphicsSettings.current_preset:
		GraphicsSettings.QualityPreset.ULTRA:
			return 48
		GraphicsSettings.QualityPreset.HIGH:
			return 24
		_:
			return 12


## Rebuild spill lights on the current selection after a preset change.
func _on_graphics_settings_applied(_preset_name: String) -> void:
	for obj: Node3D in _selected_objects:
		if is_instance_valid(obj):
			_remove_spill_light(obj)
	for obj: Node3D in _selected_objects:
		if is_instance_valid(obj):
			_add_spill_light(obj)


## Horizontal footprint radius (metres) from the object's mesh AABBs, in obj-local space.
func _object_ground_radius(obj: Node3D) -> float:
	var merged := AABB()
	var have := false
	var inv := obj.global_transform.affine_inverse()
	for node: MeshInstance3D in obj.find_children("*", "MeshInstance3D", true, false):
		var local_aabb := (inv * node.global_transform) * node.get_aabb()
		if have:
			merged = merged.merge(local_aabb)
		else:
			merged = local_aabb
			have = true
	if not have:
		return 0.02
	return maxf(merged.size.x, merged.size.z) * 0.5


func _get_selection_glow_material() -> StandardMaterial3D:
	if GraphicsSettings.calm_mode:
		# Calm: a muted, non-emissive green tint — readable selection, no bloom.
		if _calm_selection_glow_material == null:
			var muted := SelectionSpillLight.GREEN_SELECTION
			var mmat := StandardMaterial3D.new()
			mmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mmat.albedo_color = Color(muted.r, muted.g, muted.b, 0.28)
			mmat.grow = true
			mmat.grow_amount = 0.002
			_calm_selection_glow_material = mmat
		return _calm_selection_glow_material
	if _selection_glow_material == null:
		var green := SelectionSpillLight.GREEN_SELECTION
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(green.r, green.g, green.b, 0.4)
		mat.emission_enabled = true
		mat.emission = green
		mat.emission_energy_multiplier = 2.0
		mat.grow = true
		mat.grow_amount = 0.003
		_selection_glow_material = mat
	return _selection_glow_material


## Start box selection (drag rectangle to select multiple objects)
func _start_box_selection(screen_pos: Vector2, alt_pressed: bool) -> void:
	# Skip box selection if disabled (e.g., map layout mode)
	if not selection_enabled:
		return
	_hover_glow.set_target(null)

	# If not holding Alt, clear current selection
	if not alt_pressed:
		_deselect_all()

	_is_box_selecting = true
	_box_select_start = screen_pos
	_box_select_end = screen_pos

	# Create selection rectangle UI
	_create_box_select_rect()


## Update box selection rectangle while dragging
func _update_box_selection(screen_pos: Vector2) -> void:
	if not _is_box_selecting:
		return

	_box_select_end = screen_pos
	_update_box_select_rect()


## Finish box selection and select all objects within the rectangle
func _finish_box_selection(alt_pressed: bool) -> void:
	if not _is_box_selecting:
		return

	# Find all selectable objects within the rectangle
	var rect = _get_box_select_rect()
	var camera = get_viewport().get_camera_3d()
	var added: Array[Node3D] = []

	if camera:
		# Gather the band's hits first (objects behind the camera unproject MIRRORED — skip them, else
		# a shallow-angle box would grab minis behind you).
		var hits: Array[Node3D] = []
		for child in get_children():
			if child.is_in_group("selectable"):
				if camera.is_position_behind(child.global_position):
					continue
				if rect.has_point(camera.unproject_position(child.global_position)):
					hits.append(child)
		# J6: keep only ONE type. If the band holds ANY alive model, select alive only — a battlefield
		# band never grabs parked casualties. A band of exclusively dead models (on the tray) selects
		# those, so tray band-multi-revive keeps working.
		var has_alive := false
		for h in hits:
			if not bool(h.get_meta("deleted", false)):
				has_alive = true
				break
		for child in hits:
			if has_alive and bool(child.get_meta("deleted", false)):
				continue
			if alt_pressed and child in _selected_objects:
				# Alt + box select: toggle off if already selected
				_remove_from_selection(child)
			elif child not in _selected_objects and _add_to_selection(child):
				added.append(child)

	# Clean up
	_is_box_selecting = false
	_destroy_box_select_rect()
	box_selection_finished.emit(added)


## Create the visual selection rectangle
func _create_box_select_rect() -> void:
	if _box_select_rect:
		_box_select_rect.queue_free()

	_box_select_rect = ColorRect.new()
	_box_select_rect.color = Color(0.3, 0.5, 1.0, 0.2)  # Semi-transparent blue
	# Pure decoration on a layer-100 overlay: a ColorRect defaults to STOP, which would let the
	# rubber-band eat the very release that finishes the box-select.
	_box_select_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE

	# Add border using a StyleBoxFlat
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.3, 0.5, 1.0, 0.2)
	style.border_color = Color(0.3, 0.5, 1.0, 0.8)
	style.set_border_width_all(2)
	_box_select_rect.add_theme_stylebox_override("panel", style)

	# Add to UI layer
	var canvas_layer = CanvasLayer.new()
	canvas_layer.name = "BoxSelectLayer"
	canvas_layer.layer = 100  # Above other UI
	add_child(canvas_layer)
	canvas_layer.add_child(_box_select_rect)

	_update_box_select_rect()


## Update the visual selection rectangle position and size
func _update_box_select_rect() -> void:
	if not _box_select_rect:
		return

	var rect = _get_box_select_rect()
	_box_select_rect.position = rect.position
	_box_select_rect.size = rect.size


## Get the normalized selection rectangle (handles negative sizes)
func _get_box_select_rect() -> Rect2:
	var min_pos = Vector2(
		min(_box_select_start.x, _box_select_end.x),
		min(_box_select_start.y, _box_select_end.y)
	)
	var max_pos = Vector2(
		max(_box_select_start.x, _box_select_end.x),
		max(_box_select_start.y, _box_select_end.y)
	)
	return Rect2(min_pos, max_pos - min_pos)


## Destroy the visual selection rectangle
func _destroy_box_select_rect() -> void:
	if _box_select_rect:
		var parent = _box_select_rect.get_parent()
		if parent:
			parent.queue_free()  # Also removes the CanvasLayer
		_box_select_rect = null


## The currently-selected objects this player may MOVE: own (or unowned) live objects.
## In multiplayer another player's models can be selected (to inspect / ring) but not dragged, with one exception:
## `for_drag` also takes the enemy models that are a handle of this machine's push / Mind Control pick.
## While a question about places is open, only its figures are turned: its end takes back just theirs. A drag has its own gate, with words.
func _movable_selection(for_drag := false) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for obj in _selected_objects:
		if is_instance_valid(obj) and not is_object_locked(obj) \
				and (for_drag or not CoreActivation.place_is_asked() or CoreActivation.replacing(_drag_unit_of(obj)) or CoreActivation.last_move_open(_drag_unit_of(obj))) \
				and (_foreign_owner_slot(obj) <= 0 or (for_drag and CoreActivation.push_handle(_drag_unit_of(obj)))):
			out.append(obj)
	return out


func _start_dragging(screen_pos: Vector2) -> void:
	if _selected_objects.is_empty():
		return
	if turn_is_held():   # it ends with the pick-up, told and undoable; what R turns from here on belongs to the drag
		var group := _group_capture
		commit_rotation_capture()
		begin_rotation_capture(group)

	# Only OWN (or unowned) objects are draggable; another player's models stay selected
	# (for inspection / rings) but never move.
	var movable := _movable_selection(true)
	if _drag_start.take(movable, screen_pos):
		return   # nothing is lifted or said: the drag itself starts the activation
	movable = _drag_gate(movable, true)   # one-core P3 step 30: nothing is lifted for a unit whose activation is not open
	if movable.is_empty():
		return

	_is_dragging = true
	_drag_was_networked = _is_networked()
	_hover_glow.set_target(null)
	if _hover_hint_obj != null:
		_hover_hint_obj = null
		hover_changed.emit(null)
	_drag_start_positions.clear()
	_drag_start_rotations.clear()
	_drag_probe_top_y = SURFACE_PROBE_TOP_Y

	# Measure-on-pickup ghost (UX polish): capture the origin silhouettes BEFORE the lift,
	# so the ghost shows the true pre-drag pose (what ESC returns to).
	movable.map(walks.finish)
	if pickup_ghosts != null:
		pickup_ghosts.begin(movable)

	# Store start positions for the movable objects and lift them
	for obj in movable:
		if is_instance_valid(obj):
			finish_lowering(obj)
			if CoreActivation.replace_pick.has("band"):
				movement_origin(obj)
			var rest: Array = read_at_rest(func() -> Array: return [obj.global_position, obj.rotation.y])
			_drag_start_positions[obj] = rest[0]
			_drag_start_rotations[obj] = rest[1]
			# For rigid bodies, make them kinematic while dragging
			if obj is RigidBody3D:
				obj.freeze = true
			# Lift object above the table surface. CoherencyChecker subtracts this meta so
			# the lift is never mistaken for standing on elevated terrain (GF p.11).
			obj.global_position.y += drag_lift_height
			obj.set_meta("drag_lift", drag_lift_height)

	# Anchor = first movable object (original position)
	_drag_anchor_position = _drag_start_positions[movable[0]]

	# Path painting: start the traversed-path record at the anchor's start, and open the
	# live ribbons (one per painted mover) that follow the drag behind the models.
	_drag_anchor_object = movable[0]
	_landing_head = Vector3.INF   # step 2.3b: a new drag opens with a ghost tick
	_drag_path_points = PackedVector2Array(
		[Vector2(_drag_anchor_position.x, _drag_anchor_position.z)])
	if move_trails != null:
		move_trails.begin_live(_live_trail_specs())

	_pickup_budget()
	_resolve_drag_caps()

	# Remember where on the table the cursor grabbed, so the unit keeps that grab offset
	# while dragging instead of snapping its first model onto the cursor.
	_drag_grab_world = _drag_anchor_position
	var grab_camera = get_viewport().get_camera_3d()
	if grab_camera:
		var grab_from = grab_camera.project_ray_origin(screen_pos)
		var grab_dir = grab_camera.project_ray_normal(screen_pos)
		var grab_hit = Plane(Vector3.UP, 0).intersects_ray(grab_from, grab_dir)
		if grab_hit:
			_drag_grab_world = grab_hit

	# Create drag visualization line
	_create_drag_line()
	drag_preview.emit(_drag_anchor_object)


func _end_grab_turn() -> void:
	if turn_is_held():
		_is_rotating = false
		commit_rotation_capture()


func _stop_dragging() -> void:
	# The drop ends the origin preview whatever else happens below (ghost is drag-scoped).
	if pickup_ghosts != null:
		pickup_ghosts.end()
	clear_landing_preview()
	if _is_dragging and not _selected_objects.is_empty():
		# Check the same landing that undo and the network see. A refused drop
		# restores the entire selection without a tutorial event or trail.
		if _drag_core_priced and not _drag_core_committed.is_empty():
			_drag_path_points = _drag_core_committed
			_drag_core_committed = PackedVector2Array()
		var moved := _drag_moved_at_all()
		var click := not moved and (_drag_anchor_object is RegimentTray
				or _drag_unit_of(_drag_anchor_object) != null)
		for obj in _drag_start_positions:
			if is_instance_valid(obj):
				if click:
					obj.global_position = _drag_start_positions[obj]
				_release_positions[obj] = obj.global_position
		_drop_separated = moved and _resolve_drop_separation()
		_refuse_drops_on_painted_terrain()
		if _snapback_off_turn_drag():
			_reset_drag_state()
			return
		_drag_releasing = true
		var keep_turn := turn_is_held()
		var keep_group := _group_capture
		if keep_turn:
			commit_rotation_capture()
		# Publish one turn first so a translation comes off first.
		if _drag_turn != null:
			_drag_turn.drop_id = _drag_drop_id
			undo_manager.push(_drag_turn)
			rotation_committed.emit(_drag_turn._objects)
		# The gates saw the centre we keep, with the facing chosen during the grab.
		if click:
			_restore_drag_start(false)
			_finish_drop([])
			_reset_drag_state()
			if keep_turn:
				begin_rotation_capture(keep_group)
			return
		if _drop_separated:
			drop_separated.emit(true)

		# Build batch of final positions and facings for network broadcast
		var drop_batch: Array = []
		var drop_rot: Array = []
		_lowering = _lowering.filter(func(drop: Tween) -> bool: return drop.is_valid())

		# Smoothly lower objects back down and re-enable physics for rigid bodies
		for obj in _drag_start_positions:
			if is_instance_valid(obj):
				obj.remove_meta("drag_lift")
				# For static bodies, snap to table surface (y=0)
				# For rigid bodies, lower by lift height and let physics handle it
				var target_y: float
				if obj is RigidBody3D:
					target_y = obj.global_position.y - drag_lift_height
				else:
					# Static bodies settle onto the ground surface beneath the base
					# (table top = 0, or a terrain prop like a container). Exclude the
					# dragged bodies so a terrain prop doesn't settle on its own floors.
					# The probe honors the floor the player picked while dragging (D2a).
					target_y = _surface_y_under(obj.global_position, _dragged_body_rids(), _drag_probe_top_y)

				# Collect final ground-level positions and facings for batched broadcast
				if obj.has_meta("network_id"):
					var nid := int(obj.get_meta("network_id"))
					drop_batch.append_array([nid, obj.global_position.x, target_y, obj.global_position.z])
					drop_rot.append_array([nid, obj.rotation.y])

				var tween = create_tween()
				obj.set_meta("drop_tween", tween)
				_lowering.append(tween)
				tween.set_ease(Tween.EASE_OUT)
				tween.set_trans(Tween.TRANS_QUAD)
				tween.tween_property(obj, "global_position:y", target_y, 0.2)
				# Re-enable physics after animation completes
				if obj is RigidBody3D:
					tween.tween_callback(func(): obj.freeze = false)

		# Broadcast all final positions and facings so a landing never relies on mid-drag previews
		if drop_batch.size() > 0 and _network_manager and _network_manager.is_multiplayer_active():
			_network_manager.broadcast_move_batch(drop_batch)
			_network_manager.broadcast_rotation_batch(drop_rot)

		# Turn each moved model to face its own movement direction (playtest feedback, per-model).
		_auto_face_moved_models()

		# Record the whole drag as one undoable move (reads _drag_start_positions,
		# which is cleared further below).
		_record_move_for_undo()

		# Emit the final MOVEMENT-travel distance: a drag the core has priced keeps the core's `used` of its last
		# frame; a path without a session keeps the anchor's net arc plus the pickup sum.
		if _drag_anchor_object != null and is_instance_valid(_drag_anchor_object):
			var final_pos = _drag_anchor_object.global_position
			final_pos.y = 0.0  # table surface level
			if _drag_core_priced:
				if _drag_core_used > 0.1:
					distance_changed.emit(_drag_core_used, _drag_anchor_position, final_pos)
			else:
				var final_path: PackedVector2Array = _way_taken(_drag_anchor_object, MoveLedger.with_final(_drag_path_points, Vector2(final_pos.x, final_pos.z)))
				var arc_inches := priced_walk_inches(final_path, _drag_anchor_object)
				if arc_inches > 0.1:  # Only emit if actually moved
					distance_changed.emit(arc_inches + _prior_readout_inches(), _drag_anchor_position, final_pos)

		# Battle-Log / replay seam: every object that actually moved, with exact from→to table positions
		# (y flattened to the table plane). Read from _drag_start_positions BEFORE it is cleared below.
		# Path painting: each entry also carries the model's TRAVERSED polyline ("path": the anchor's
		# sampled path translated to this base, with the drop-RESOLVED final position appended and
		# collinear noise simplified — never re-routed), its measured arc length ("arc_in") and the
		# base half-width ("radius_m") — main.gd commits these as visible trails + ledger entries.
		# ONE drop identity for this physical drop (#162): shared by the trail commit, the
		# ledger entries, the MP messages and the take-back, so an undo can find them all.
		var drop_id: int = _drag_drop_id
		var moves: Array = []
		for obj in _selected_objects:
			if not is_instance_valid(obj) or not _drag_start_positions.has(obj):
				continue
			var start: Vector3 = _drag_start_positions[obj]
			var end: Vector3 = obj.global_position
			start.y = 0.0
			end.y = 0.0
			var inches: float = start.distance_to(end) * METERS_TO_INCHES
			if inches > 0.1:
				var offset := Vector2(start.x - _drag_anchor_position.x, start.z - _drag_anchor_position.z)
				var path: PackedVector2Array = _way_taken(obj,
						_drag_release_path(_drag_path_points, offset, Vector2(end.x, end.z)))
				var walk := _trim_drag_path(path, 0.0, obj, false)
				moves.append({"node": obj, "from": start, "to": end, "inches": inches,
						"path": path, "arc_in": float(walk["total_in"]),
						"climb_in": float(walk["climb_in"]), "max_step_in": float(walk["max_step_in"]),
						"radius_m": _trail_radius_for(obj),
						"drop_id": drop_id,
						"from_raw": _drag_start_positions[obj],
						"from_rot": float(_drag_start_rotations.get(obj, obj.rotation.y))})
		_finish_drop(moves)
		_reset_drag_state()
		if keep_turn:
			begin_rotation_capture(keep_group)
		return
	_reset_drag_state()


## The way `obj` took round other units in this drag, else the `drawn` one.
func _way_taken(obj: Node3D, drawn: PackedVector2Array) -> PackedVector2Array:
	return _ways_taken.get(int(obj.get_meta("network_id", 0)), drawn)


func _finish_drop(moves: Array) -> void:
	# The live ribbons hand over to the committed trails (drawn by main's
	# selection_dropped handler below, in the same frame).
	if move_trails != null:
		move_trails.end_live()
	if not moves.is_empty():
		selection_dropped.emit(moves)

	drag_ended.emit()
	AudioManager.play_sfx(AudioManager.SFXType.MODEL_PLACE)


## This table's main: the parent, or /root/Main where this manager hangs elsewhere.
func _main_node() -> Node:
	var p := get_parent()
	return p if p != null and p.has_method("core_drag_blocked") else get_node_or_null("/root/Main")


## A co-op Re-Deployment question is open and `objs` are not the unit in hand: they are not turned.
func _hand_holds(objs: Array) -> bool:
	var main := _main_node()
	return main != null and main.get("_redeploy_setup") != null and not str(main._redeploy_setup.coop_refusal(main, objs, true)).is_empty()


## The GameUnit behind a dragged node (its "game_unit" meta), or null for terrain / props.
## One-core P3 step 30 (O9, O14 (1b)): `objs` without the models of every unit main reports blocked (a lifecycle unit
## whose activation is not open); terrain, props and every other unit pass. When that leaves nothing, main says why for the
## first blocked unit (toast and log line); nothing was lifted, so nothing is restored or broadcast. Step 65 reuses it.
## `from_click`: the gate of a press on a model (every plain click is a drag attempt) - its log line comes once a round.
func _drag_gate(objs: Array[Node3D], from_click := false) -> Array[Node3D]:
	var main := _main_node()
	if main == null or not main.has_method("core_drag_blocked"):
		return objs
	if main.has_method("hand_waits") and not main.hand_waits().is_empty():   # terrain and markers too; no word, for every plain click comes here
		return []
	var hand: String = str(main._redeploy_setup.coop_refusal(main, objs, true)) if main.get("_redeploy_setup") != null else ""
	if not hand.is_empty():
		main._solo_show_toast(hand)
		return []
	var out: Array[Node3D] = []
	var refused: GameUnit = null
	for obj in objs:
		var gu := _drag_unit_of(obj)
		if gu != null and CoreActivation.result_pending(main, gu):
			return []
		if gu != null and bool(main.call("core_drag_blocked", gu, true)):
			refused = gu if refused == null else refused
		else:
			out.append(obj)
	if out.is_empty() and refused != null:
		main.call("core_drag_refused", refused, from_click)
	return out


func _drag_unit_of(node: Node3D) -> GameUnit:
	return UnitUtils.get_game_unit(node) if is_instance_valid(node) else null


## The unit whose OPEN activation a drag of `node` moves: a joined Hero walks in his unit's (`CoreActivation.acting`).
## Without an open activation there, and below rules 199, the grabbed model's own unit, as before.
func _activation_unit_of(node: Node3D) -> GameUnit:
	var gu := _drag_unit_of(node)
	var host := CoreActivation.acting(gu) if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS else gu
	return host if host != gu and CoreActivation.session_open(host.unit_id) else gu



## The living models of the drag in flight: the loose ones, and the whole block of a regiment's tray.
func _dragged_models() -> Array:
	var out: Array = []
	for obj in _selected_objects.filter(func(o): return is_instance_valid(o) and _drag_start_positions.has(o)):
		for node: Node in [obj] + (obj.get_children() if obj is RegimentTray else []):
			if not node.has_meta("model_instance"):
				continue
			var model := node.get_meta("model_instance") as ModelInstance
			if model != null and model.is_alive:
				out.append(model)
	return out


## The models a drop or turn of `unit` is judged by: the drag in flight, or the turned unit and its joined heroes.
func _drop_models(unit: GameUnit) -> Array:
	var dragged: Array = _dragged_models() if _is_dragging else []
	if not dragged.is_empty():
		return dragged
	var out: Array = []
	for m: ModelInstance in unit.get_alive_models_with_attached():
		if m != null and m.node != null and is_instance_valid(m.node):
			out.append(m)
	return out


## Step 2.T2b (Q7): a drag of a unit whose side is not on turn on a hotseat Automatic table restores
## every dragged model to its pre-drag position on release (the same restore the drop refusal uses).
## main owns the turn state + the log/toast; this only restores, and returns true when it snapped back.
## Only a REAL move counts, so a plain click on an off-turn unit logs no refusal.
func _snapback_off_turn_drag() -> bool:
	if not _selection_refused(_drag_start_positions.keys(), _drag_moved_at_all()):
		return false
	_forget_held_turn()   # the turn still held with R ends with the drag, and is not told again when the key comes up
	_restore_drag_start(true)
	return true


func _forget_held_turn() -> void:
	_is_rotating = false
	for held in [_rotation_capture, _rotation_capture_pos, _turned_around]:
		held.clear()
	commit_rotation_capture()   # nothing of it is left to tell or to undo


## A turn is held, and no refused drop has ended it.
func turn_is_held() -> bool:
	return not _rotation_capture.is_empty()


func group_turn_is_held() -> bool:
	return _group_capture and turn_is_held()


## A selection may include scenery, whole blocks and several loose models of one
## unit. Each unit gets one decision, even if the player picked it up last.
func _selection_refused(pieces: Array, moved: bool, before := {}) -> bool:
	var main := get_parent() if get_parent() != null and get_parent().has_method("core_drag_blocked") else get_node_or_null("/root/Main")
	var checked := {}
	var refused := false
	if _is_dragging or pieces.size() > 1:
		_drag_drop_id = _turn_drop_id if not _is_dragging and _turn_drop_id >= 0 else Time.get_ticks_usec()
	for obj in pieces:
		if not is_instance_valid(obj) or (before.has(obj) and obj.global_transform.is_equal_approx(before[obj])):
			continue
		var unit := _drag_unit_of(obj)
		if unit == null or checked.has(unit):
			continue
		var turn: float = obj.rotation.y - _drag_start_rotations.get(obj, obj.rotation.y)
		if not moved and (not obj is RegimentTray or is_zero_approx(turn)):
			continue
		checked[unit] = true
		# A keyboard turn can pivot one tray in place while carrying the others around it.
		var pivot: bool = not moved or (obj is RegimentTray and before.has(obj)
				and obj.global_position.is_equal_approx(before[obj].origin))
		var check_only: bool = pivot and AiActRecorder.rules_epoch < AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
		if _drop_refused(main, obj, unit, check_only):
			# A later veto restores the entire selection, including any earlier placement.
			for earlier in checked:
				CoreActivation.forget_drop(earlier, _drag_drop_id)
			refused = true
			break
	if not _is_dragging:
		_drag_drop_id = -1
	return refused


## A pivot still needs permission even before block movement.
func _drop_refused(main: Node, obj: Node3D, unit: GameUnit, check_only: bool) -> bool:
	if main == null or not main.has_method("hotseat_off_turn_drag"):
		return false
	if main.call("hotseat_off_turn_drag", unit):
		return true
	if main.has_method("attacked_unit_drag_refused"):
		if main.call("attacked_unit_drag_refused", _activation_unit_of(obj), _drag_distance_in(), check_only):
			return true
	return main.has_method("deploy_drop_refused") and main.call("deploy_drop_refused", _drop_models(unit))   # a block that turns on the spot hears why, too


## The held pieces for the other tables, throttled to ~20 Hz because of the relay's rate limit. Asked every frame, not with
## the mouse: the last place goes out too when the mouse rests.
func _send_held(delta: float) -> void:
	_move_broadcast_timer += delta
	if not _held_unsent or _move_broadcast_timer < MOVE_BROADCAST_INTERVAL or not _is_networked():
		return
	_move_broadcast_timer = 0.0
	_held_unsent = false
	var batch: Array = []
	for obj in _drag_start_positions:
		if is_instance_valid(obj) and obj.has_meta("network_id"):
			batch.append_array([int(obj.get_meta("network_id")), obj.global_position.x, obj.global_position.y, obj.global_position.z])
	if not batch.is_empty():
		if _network_manager.has_method("broadcast_move_preview_batch"):
			_network_manager.broadcast_move_preview_batch(batch)
		else:
			_network_manager.broadcast_move_batch(batch)


## Re-send held places and angles once a second while this table holds pieces, even when still.
func _keep_held_alive(delta: float) -> void:
	if (not _is_dragging and _rotation_capture_pos.is_empty()) or not _is_networked():
		_preview_keepalive = 0.0
		return
	_preview_keepalive += delta
	if _preview_keepalive < PREVIEW_KEEPALIVE_S:
		return
	_preview_keepalive = 0.0
	var held: Array[Node3D] = []
	var rot_batch: Array = []
	for obj in _drag_start_positions.keys() + _rotation_capture_pos.keys():
		if obj is Node3D and is_instance_valid(obj) and not held.has(obj) and not is_object_locked(obj) and obj.has_meta("network_id"):
			held.append(obj)
			rot_batch.append_array([int(obj.get_meta("network_id")), (obj as Node3D).rotation.y])
	if not held.is_empty():
		broadcast_places(held)
		_network_manager.broadcast_rotation_batch(rot_batch)


## A held drag or turn preview from another table: on its first sign remember where the piece stood
## (centre and facing together), and refresh its lease timestamp on every subsequent preview.
func note_move_preview(id: int, node: Node3D, owner: int) -> void:
	if owner > 0 and _network_manager != null and _network_manager.has_method("is_peer_here") and not _network_manager.is_peer_here(owner):
		return
	end_glide(node)
	if not _remote_preview_starts.has(id) or not is_instance_valid(_remote_preview_starts[id].get("node")):
		var rest: Array = read_at_rest(func() -> Array: return [node.global_position, node.rotation.y])
		_remote_preview_starts[id] = {"node": node, "pos": rest[0], "rot": rest[1]}
	_remote_preview_starts[id]["seen"] = preview_clock
	_remote_preview_starts[id]["owner"] = owner


## Whether `piece` (Node3D or network_id int) is held in a live drag or unfinished turn on this table.
func is_holding_piece(piece: Variant) -> bool:
	var node: Variant = pieces_by_number().get(int(piece)) if piece is int else piece
	return is_instance_valid(node) and ((_is_dragging and not _drag_releasing and _drag_start_positions.has(node)) or _rotation_capture_pos.has(node))


func piece_in_motion(piece: Node) -> bool:
	var drop: Tween = piece.get_meta("drop_tween") if piece.has_meta("drop_tween") else null
	return is_holding_piece(piece) or _glides.has(piece.get_instance_id()) \
		or _remote_preview_starts.has(int(piece.get_meta("network_id", -1))) \
		or (drop != null and drop.is_running())


## The numbers of the pieces other tables hold, blocks first: a block carries the figures that stand in it, so it is set down before them.
func _held_elsewhere() -> Array:
	var is_block := func(id: int) -> bool: return is_instance_valid(_remote_preview_starts[id]["node"]) and _remote_preview_starts[id]["node"] is RegimentTray
	var ids := _remote_preview_starts.keys()
	return ids.filter(is_block) + ids.filter(func(id: int) -> bool: return not is_block.call(id))


## Put held pieces back at their resting place and angle (and finish Sort Table glides) until
## `leave_rest` restores the display. Re-entrant: nested calls move only pieces not yet set down.
func enter_rest(include_local := false) -> Array:
	var need := 2 if include_local else 1
	if _reading_at_rest >= need:
		return []
	var prev := _reading_at_rest
	_reading_at_rest = need
	var on_the_way := {}
	for id: int in (_glides if prev == 0 else {}):
		if is_instance_valid(_glides[id][0]):
			on_the_way[id] = _glides[id][3][2]
			_glides[id][2].call(1.0)
	var shown: Array = []
	var seen := {}
	for id: int in (_held_elsewhere() if prev == 0 else []):
		var entry: Dictionary = _remote_preview_starts[id]
		var node: Variant = entry["node"]
		if is_instance_valid(node):
			seen[node] = true
			shown.push_front([node, node.global_position, node.rotation.y])
			node.global_position = entry["pos"]
			node.rotation.y = float(entry.get("rot", node.rotation.y))
	if include_local:
		var holding_drag := _is_dragging and not _drag_releasing
		var local_nodes: Array = (_drag_start_positions.keys() if holding_drag else []) + _rotation_capture.keys()
		var is_block := func(n: Variant) -> bool: return is_instance_valid(n) and n is RegimentTray
		for node in local_nodes.filter(is_block) + local_nodes.filter(func(n: Variant) -> bool: return not is_block.call(n)):
			if not is_instance_valid(node) or seen.has(node):
				continue
			seen[node] = true
			shown.push_front([node, node.global_position, node.rotation.y])
			var has_drag := holding_drag and _drag_start_positions.has(node)
			node.global_position = _drag_start_positions[node] if has_drag else _rotation_capture_pos.get(node, node.global_position)
			node.rotation.y = float(_drag_start_rotations.get(node, node.rotation.y) if has_drag else _rotation_capture.get(node, node.rotation.y))
	return [prev, shown, on_the_way]


func leave_rest(token: Array) -> void:
	if token.is_empty():
		return
	for s: Array in (token[1] as Array):
		s[0].global_position = s[1]
		s[0].rotation.y = s[2]
	for id: int in (token[2] as Dictionary):
		if _glides.has(id) and is_instance_valid(_glides[id][0]):   # else the read has ended the glide
			_glides[id][2].call(token[2][id])
	_reading_at_rest = int(token[0])


## What `read` finds while held pieces stand where they rest (centre and facing); glides stand home.
## `walked`: a walking unit stands at the end of its walk, too. That is for whoever writes the table down; a rule finds it where it is shown
## (a Surprise Attack is measured from the start of the route). The read must not free a node.
func read_at_rest(read: Callable, include_local := false, walked := false) -> Variant:
	if walked:
		return walks.read_at_ends(read_at_rest.bind(read, include_local))
	var token := enter_rest(include_local)
	var found: Variant = read.call()
	leave_rest(token)
	return found


## Where `node` rests. Whoever writes a place down for later writes this one.
func rest_of(node: Node3D, include_local := false) -> Vector3:
	return read_at_rest(func() -> Vector3: return node.global_position, include_local)


## Peers that currently hold a live remote drag preview on this table (valid nodes only).
func remote_preview_peers() -> Array[int]:
	var peers: Array[int] = []
	for id in _remote_preview_starts.keys():
		var entry: Dictionary = _remote_preview_starts[id]
		if not is_instance_valid(entry.get("node")):
			_remote_preview_starts.erase(id)
			continue
		var owner := int(entry.get("owner", 0))
		if not peers.has(owner):
			peers.append(owner)
	return peers


## One writer for every resting-pose memory when an accepted pose is sent (`sender < 0`) or received
## (`sender >= 0`): `at` (Vector3 or null) and `rot` (float or null) are both explicit — null means
## this message says nothing about that field.
func note_accepted_pose(id: int, node: Node3D, at: Variant, rot: Variant, sender: int) -> void:
	if sender >= 0 and node != null and at is Vector3:
		end_glide(node)
	if _remote_preview_starts.has(id):
		var entry: Dictionary = _remote_preview_starts[id]
		if sender >= 0 and int(entry.get("owner", -1)) == sender:
			if node != null and not (at is Vector3) and entry.has("pos"):
				node.global_position = entry["pos"]
			if node != null and rot == null and entry.has("rot"):
				node.rotation.y = float(entry["rot"])
			_remote_preview_starts.erase(id)
			if _remote_preview_starts.is_empty():
				drag_state_ended.emit()
		else:
			if at is Vector3:
				entry["pos"] = at
			if rot != null:
				entry["rot"] = float(rot)
	if sender < 0 or node == null:
		return
	if _is_dragging and _drag_start_positions.has(node) and at is Vector3:
		_drag_start_positions[node] = at
		if node == _drag_anchor_object:
			_drag_anchor_position = at
			_drag_path_points = PackedVector2Array([Vector2(at.x, at.z)])
	if _is_dragging and _drag_start_rotations.has(node) and rot != null:
		_drag_start_rotations[node] = float(rot)
	if _rotation_capture_pos.has(node) and at is Vector3:
		_rotation_capture_pos[node] = at
	if _rotation_capture.has(node) and rot != null:
		_rotation_capture[node] = float(rot)


## Put previewed figures back at their recorded starts and forget them. `owner_filter` >= 0 restores only one
## peer's drags (0 = unknown direct replay, treated as every peer's). Silent: nothing is broadcast.
func restore_remote_previews(owner_filter: int = -1, only_expired := false) -> void:
	var cleared := false
	for id in _held_elsewhere():
		var entry: Dictionary = _remote_preview_starts[id]
		var owner := int(entry.get("owner", 0))
		if owner_filter >= 0 and owner != owner_filter and owner != 0:
			continue
		if only_expired and preview_clock - float(entry.get("seen", preview_clock)) < PREVIEW_LEASE_S:
			continue
		var node = entry.get("node")
		if is_instance_valid(node):
			(node as Node3D).global_position = entry.get("pos", (node as Node3D).global_position)
			(node as Node3D).rotation.y = float(entry.get("rot", (node as Node3D).rotation.y))
		_remote_preview_starts.erase(id)
		cleared = true
	if cleared:
		drag_state_ended.emit()


## The link is gone (server lost, host paused, session closed): put back what the hand holds without
## announcing into the dead link. Idempotent with the guest's close (`_let_go`): whichever runs first
## restores, the second finds nothing held.
func on_link_lost() -> void:
	restore_remote_previews(-1)
	if _is_dragging or not _rotation_capture.is_empty():
		put_down(true)


func _restore_drag_start(restore_facing: bool, told := true) -> void:
	_drag_releasing = true
	var restore_batch: Array = []
	var turned_back: Array = []
	for obj in _drag_start_positions:
		if not is_instance_valid(obj) or not _drag_start_positions.has(obj):
			continue
		obj.global_position = _drag_start_positions[obj]
		if restore_facing:
			obj.rotation.y = float(_drag_start_rotations.get(obj, obj.rotation.y))
			if obj is RegimentTray and not obj.path_preview.is_empty():
				CoreActivation.preview_block(get_parent(), obj)
		if obj.has_meta("network_id"):
			var nid := int(obj.get_meta("network_id"))
			turned_back.append_array([nid, obj.rotation.y])
			restore_batch.append_array([nid, obj.global_position.x, obj.global_position.y, obj.global_position.z])
		if obj.has_meta("drag_lift"):
			obj.remove_meta("drag_lift")
		if obj is RigidBody3D:
			obj.freeze = false
	if told and not restore_batch.is_empty() and _network_manager and _network_manager.is_multiplayer_active():
		_network_manager.broadcast_move_batch(restore_batch)
		if not turned_back.is_empty():
			_network_manager.broadcast_rotation_batch(turned_back)


func drag_drop_id() -> int:
	return _drag_drop_id if _drag_drop_id >= 0 else _turn_drop_id

## One-core P3 step 66: the drag in flight, per dragged model (network id) that moved more than the 0.1" floor, the path
## its drop will record: the anchor's simplified path shifted to the model's base, its position now appended.
## `_stop_dragging` builds the same `moves` entries after the drop door has run; a refused drop never records them.
## Ticket 12: with a `head` (the anchor's candidate tip this frame, `committed` its path so far) each path is the one the
## drag WILL have once the models follow that head, not the one they stand at.
func drag_paths(head := Vector2.INF, committed := PackedVector2Array()) -> Dictionary:
	var out := {}
	var ahead := head.is_finite()
	for obj in _selected_objects:
		if not is_instance_valid(obj) or not _drag_start_positions.has(obj) or not obj.has_meta("network_id"):
			continue
		var start: Vector3 = _drag_start_positions[obj]
		var offset := Vector2(start.x - _drag_anchor_position.x, start.z - _drag_anchor_position.z)
		var at := head + offset if ahead else Vector2(obj.global_position.x, obj.global_position.z)
		if at.distance_to(Vector2(start.x, start.z)) * METERS_TO_INCHES > 0.1:
			if ahead:
				out[int(obj.get_meta("network_id"))] = _drag_shared_path(MoveLedger.translated(committed, offset), at)
			else:
				out[int(obj.get_meta("network_id"))] = _drag_release_path(_drag_path_points, offset, at)
	return out


## One-core P3 step 69b: where `obj` rests once the drop in flight lets go of it - the lift taken off (a rigid body drops
## by it) or the surface under its base (a static one), exactly as the drop's own lowering computes it. The core is told
## these ground positions, never the lifted ones: a model 2" high sees over a container the table's sight blocks.
func resting_position(obj: Node3D) -> Vector3:
	var y: float = obj.global_position.y - drag_lift_height if obj is RigidBody3D \
		else _surface_y_under(obj.global_position, _dragged_body_rids(), _drag_probe_top_y)
	return Vector3(obj.global_position.x, y, obj.global_position.z)


## Longest base offset of this drag in inches (the Hit & Run step's 3" limit reads it).
func _drag_distance_in() -> float:
	var longest := 0.0
	for obj in _selected_objects:
		if not is_instance_valid(obj) or not _drag_start_positions.has(obj):
			continue
		var start: Vector3 = _drag_start_positions[obj]
		longest = maxf(longest, Vector2(obj.global_position.x - start.x,
			obj.global_position.z - start.z).length() * METERS_TO_INCHES)
	return longest


## True when a dragged base cleared the same 0.1" floor `_on_units_dropped` uses for a real move.
func _drag_moved_at_all() -> bool:
	for obj in _selected_objects:
		if not is_instance_valid(obj) or not _drag_start_positions.has(obj):
			continue
		var start: Vector3 = _drag_start_positions[obj]
		var offset := Vector2(obj.global_position.x - start.x, obj.global_position.z - start.z)
		if offset.length() * METERS_TO_INCHES > 0.1:
			return true
	return false


func is_dragging() -> bool:
	return _is_dragging


## Clear every per-drag field: the end of an ordinary drop, or right after a snap-back.
func _reset_drag_state() -> void:
	var was_dragging := _is_dragging
	_release_positions.clear()
	_is_dragging = false
	_drag_releasing = false
	_drag_was_networked = false
	_held_unsent = false
	_move_broadcast_timer = 0.0
	_coherency_update_timer = 0.0
	_drag_start_positions.clear()
	_drag_start_rotations.clear()
	_drag_turn = null
	_drag_anchor_position = Vector3.ZERO
	_drag_anchor_object = null
	_drag_path_points = PackedVector2Array()
	_drag_core_priced = false
	_drag_core_used = 0.0
	_drag_core_committed = PackedVector2Array()
	_strict_cap_meters = 0.0
	_drag_drop_id = -1
	_ways_taken = {}
	_destroy_drag_line()
	if was_dragging:
		drag_state_ended.emit()


## The ways the core gave models in the hand (network id -> path) round other units: the end of this drag books them as
## walked. Without a drag (Auto) nobody would book them, and the next one must not, so none is kept.
func take_ways(ways: Dictionary) -> void:
	if _is_dragging:
		_ways_taken.merge(ways, true)


## A legal release can be pushed past the allowance. Walk the formation
## back by at most its widest base plus one inch. Refine only the first
## legal interval. On failure the caller restores the whole drag.
## `pushed_only` false: the release itself may be past it (a block's Charge drag reaches as far as a named Charge).
func shorter_landing(legal: Callable, pushed_only := true) -> bool:
	if not _release_positions.has(_drag_anchor_object):
		return false
	if pushed_only and not _release_positions.keys().any(func(obj): return obj.global_position != _release_positions[obj]):
		return false
	var limit := 0.0
	for obj in _release_positions:
		var size := _base_footprint(obj)
		limit = maxf(limit, maxf(size.x, size.y) * METERS_TO_INCHES + 1.0)
		obj.global_position = _release_positions[obj]
	if not _drag_moved_at_all() or pushed_only and not legal.call():
		return false
	var tip: Vector3 = _release_positions[_drag_anchor_object]
	var path := MoveLedger.with_final(_drag_path_points, Vector2(tip.x, tip.z))
	var length := MoveLedger.length_meters(path)
	limit = minf(limit if pushed_only else INF, length * METERS_TO_INCHES)
	var try_back := func(inches: float) -> bool:
		_drag_path_points = MoveLedger.truncate_to_length(path, length - inches / METERS_TO_INCHES)
		var back := _drag_path_points[-1] - Vector2(tip.x, tip.z)
		for obj in _release_positions:
			obj.global_position = _release_positions[obj] + Vector3(back.x, 0.0, back.y)
		_drop_separated = _resolve_drop_separation()
		return _drag_moved_at_all() and legal.call()
	var refused := 0.0
	while refused < limit:
		var coarse := minf(refused + 0.1, limit)
		if try_back.call(coarse):
			var fine := refused + SeparationResolver.RESOLVE_EPSILON_INCHES
			while fine < coarse:
				if try_back.call(fine):
					return true
				fine += SeparationResolver.RESOLVE_EPSILON_INCHES
			return try_back.call(coarse)
		refused = coarse
	return false


## Where a drop NOW would leave each dragged node: the unchanged drop resolver (enemy snap, 1" push,
## anti-stacking) runs, x/z and the settled y (as _stop_dragging reads it) are read, and every node
## goes back to its position. Returns {node: Vector3}. Display only: nothing is emitted or synced.
func preview_drop_landing() -> Dictionary:
	# A mid-drag unlock only takes effect on the next pickup.
	var movable := _drag_start_positions.keys()
	var before: Dictionary = {}
	for obj in movable:
		before[obj] = obj.global_position
	_resolve_drop_separation()
	var out: Dictionary = {}
	for obj in movable:
		var y: float = obj.global_position.y - drag_lift_height if obj is RigidBody3D \
			else _surface_y_under(obj.global_position, _dragged_body_rids(), _drag_probe_top_y)
		out[obj] = Vector3(obj.global_position.x, y, obj.global_position.z)
	for obj in movable:
		obj.global_position = before[obj]
	return out


## Automodus step 2.2 (the same preview for manual moves): in the PLAYING phase one ghost base per
## dragged model sits where a drop now would leave it (the drop's own resolver). Deployment shows none;
## terrain and dice have no base radius, so they never ghost. An off-turn hotseat drag snaps back on
## release, so it shows none either (the side-effect-free turn check; the release logs the refusal).
## Step 2.3b (OD 7): plus one line per enemy unit reached and seen from it; one unit's models only (+ heroes).
func _show_landing_ghosts() -> void:
	var army := get_node_or_null("/root/Main/OPRArmyManager")
	if landing_preview == null or army == null or army.is_deployment_phase():
		return
	var main := get_node_or_null("/root/Main")
	var gu := _drag_unit_of(_drag_anchor_object)
	if gu != null and main != null and main.has_method("hotseat_turn_refusal") \
			and main.hotseat_turn_refusal(main.unit_owner_slot(gu.unit_properties)) != "" and not main.is_arriving(gu):
		clear_landing_preview()
		return
	_landing_turn = not _landing_turn or _landing_head == Vector3.INF
	if not _landing_turn:
		step_landing_lines(main)
		return
	var head := _drag_anchor_object.global_position
	if Vector2(head.x - _landing_head.x, head.z - _landing_head.z).length() < LANDING_REFRESH_M:
		return
	_landing_head = head
	var landing: Array = []
	var landing_drop: Dictionary = preview_drop_landing()
	var shooter: GameUnit = gu.get_attached_to() if gu != null and gu.is_attached() else gu
	for obj in landing_drop:
		var radius := _trail_radius_for(obj)
		if radius > 0.0:
			landing.append({"pos": landing_drop[obj], "radius_m": radius})
		var ou := _drag_unit_of(obj)
		if ou == null or (ou != shooter and ou.get_attached_to() != shooter):
			shooter = null
	begin_landing_preview(landing, landing_drop, shooter, main)


## Shared OD 2 / OD 4 / OD 7 landing preview starter (used by both manual drag and auto-point hover):
## draws the landing ghosts at once and queues every candidate enemy unit for round-robin sight checks
## (one enemy per tick via step_landing_lines, shared sight blockers built once per landing).
func begin_landing_preview(landing: Array, landing_drop: Dictionary, shooter: GameUnit, main: Node,
		declared := -1) -> void:
	_landing = landing
	_landing_drop = landing_drop
	_line_shooter = shooter
	_line_declared = declared
	_line_queue = main.drag_line_targets(shooter) if shooter != null and main != null \
		and main.has_method("drag_line_targets") else []
	_line_sight = {}
	_lines = []
	if landing_preview != null:
		landing_preview.show_preview(_landing, [])


## Step 2.3b: ONE enemy unit of the landing's queue per lines-tick (round-robin). Its verdict comes from
## main's volley sight truth while the landing's bases stand on the landing (put back at once).
func step_landing_lines(main: Node) -> void:
	if _line_queue.is_empty() or _line_shooter == null or main == null or landing_preview == null:
		return
	var enemy: GameUnit = _line_queue.pop_front()
	if enemy == null or SoloController.unit_gone(enemy):
		return
	var before: Dictionary = {}
	for obj in _landing_drop:
		if is_instance_valid(obj):
			before[obj] = obj.global_position
			obj.global_position = _landing_drop[obj]
	var to: Variant = main.drag_line_to(_line_shooter, enemy, _line_sight, _line_declared)
	for obj in before:
		obj.global_position = before[obj]
	if to != null:
		_lines.append({"from": MoveIntent.anchor_of(_landing_drop.values()), "to": to})
		landing_preview.show_preview(_landing, _lines)


## Clears the landing preview and resets any pending round-robin shooting-line queue.
func clear_landing_preview() -> void:
	_landing = []
	_landing_drop = {}
	_line_shooter = null
	_line_declared = -1
	_line_queue = []
	_line_sight = {}
	_lines = []
	if landing_preview != null:
		landing_preview.clear()


## Drop-time separation resolution (SeparationResolver). Runs BEFORE the drop batch / undo
## record in _stop_dragging so the resolved x/z flows the normal move path. Two phases:
##  1. Unit-scoped: snap a near-miss to ENEMY base contact (charge) and push a dropped item
##     out of overlap with OTHER units to clean contact.
##  2. Absolute anti-stacking: guarantee NO dropped base overlaps ANY other base — same
##     unit, own other unit, enemy, or a sibling dragged item. Overlap is a hard physical
##     impossibility, distinct from the 1" spacing rule (which binds only between units and
##     exempts a charge); Phase 1 alone leaves same-unit / mutually-dragged stacks, which
##     this closes.
## Local-only geometry; no RPC of its own (the standard move broadcast carries it).
## Return whether the tutorial should explain separation. Only an accepted drop emits the signal.
func _resolve_drop_separation() -> bool:
	var army := get_node_or_null("../OPRArmyManager")
	if army == null or not army.has_method("get_all_game_units"):
		return false
	var movable := _drag_start_positions.keys()
	if movable.is_empty():
		return false

	# In an open block move the core checks the exact proposed face. A loose-base
	# contact snap can push that face sideways before it is checked.
	if movable.size() == 1 and movable[0] is RegimentTray and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE:
		var host := _activation_unit_of(movable[0])
		if host != null and CoreActivation.session_open(host.unit_id) and not CoreActivation.last_move_open(host):
			return false

	# Node ids being dragged (loose models + tray members) — excluded as obstacles so a
	# multi-select group doesn't push against itself.
	var dragged_ids: Dictionary = {}
	for obj in movable:
		if not is_instance_valid(obj):
			continue
		dragged_ids[obj.get_instance_id()] = true
		if obj is RegimentTray or obj.is_in_group(RegimentTray.GROUP):
			for child in obj.get_children():
				if child is Node3D and child.has_meta("model_instance"):
					dragged_ids[child.get_instance_id()] = true

	# Phase 1 — unit-scoped enemy snap + other-unit contact push (charge semantics). Skipped
	# when nothing else is on the field, but Phase 2 (absolute anti-stacking) still runs.
	# Non-dragged obstacles are read at their resting pose so remote drag previews never push
	# a real drop sideways or hide a resting base.
	var separated_applied := false
	var candidates: Array = read_at_rest(func() -> Array: return _separation_candidates(army, dragged_ids))
	if not candidates.is_empty():
		var min_move: float = SeparationResolver.RESOLVE_EPSILON_INCHES * SeparationResolver.INCHES_TO_METERS
		for obj in movable:
			if not is_instance_valid(obj):
				continue
			var item := _drag_item_shapes(obj)
			var item_shapes: Array = item["shapes"]
			if item_shapes.is_empty():
				continue
			var item_unit_id: int = item["unit_id"]
			# Only OTHER units obstruct HERE (the 1" rule binds between units; same-unit
			# spacing is coherency / formation). Overlap between any pair is handled below.
			var item_cands: Array = []
			for c in candidates:
				if int(c["unit_id"]) != item_unit_id:
					item_cands.append(c)
			if item_cands.is_empty():
				continue
			var delta := SeparationResolver.resolve_translation(item_shapes, item_cands, int(item["player"]))
			if delta.length() > min_move:
				obj.global_position.x += delta.x
				obj.global_position.z += delta.y
				separated_applied = true

	# Phase 2 — absolute anti-stacking (runs AFTER the unit-scoped snap/push above): guarantee no
	# dropped base overlaps ANY other base — same unit, own other unit, enemy, OR a sibling
	# dragged item. Overlap is a hard physical impossibility, distinct from the 1" spacing
	# rule (which binds only between units and exempts a charge). The snap/push above only
	# considers OTHER units, so same-unit siblings and mutually-dragged models can still be
	# stacked; this pass closes that.
	var fixed: Array = candidates.map(func(c: Dictionary) -> SeparationChecker.BaseShape: return c["shape"])
	_resolve_drop_stacking(movable, fixed)

	return separated_applied


## Absolute anti-stacking pass for the drop: no two model bases may overlap, for ANY pair.
## Each dragged item (a loose model = 1 base; a regiment tray = its whole member block) is
## pushed out of overlap with every other alive base — the stationary bases of ALL units
## (same unit included) AND the other dragged items' live bases. Iterated to convergence so
## items also clear each other; moves the item NODES so undo + MP sync carry the result
## (this runs before the drop batch / undo record in _stop_dragging). Best-effort escape
## for a fully-surrounded drop (SeparationResolver.resolve_overlaps settles at the
## shallowest opening rather than leaving a deep stack).
func _resolve_drop_stacking(movable: Array, fixed: Array) -> void:
	# Movable items with live shapes (rebuilt at their post-snap/push positions).
	var items: Array = []
	for obj in movable:
		if not is_instance_valid(obj):
			continue
		var d := _drag_item_shapes(obj)
		var shapes: Array = d["shapes"]
		if shapes.is_empty():
			continue
		items.append({"node": obj, "shapes": shapes})
	if items.is_empty():
		return

	var min_move: float = SeparationResolver.RESOLVE_EPSILON_INCHES * SeparationResolver.INCHES_TO_METERS
	# Outer relaxation: moving one item can nudge it into another dragged item, so re-pass
	# until nothing moves (or the hard cap). Each item clears `fixed` PLUS the other items'
	# live bases (their centres were updated in place when they last moved).
	for _pass in range(SeparationResolver.MAX_OVERLAP_ITERATIONS):
		var moved_any := false
		for i in range(items.size()):
			var it: Dictionary = items[i]
			var obstacles: Array = fixed.duplicate()
			for j in range(items.size()):
				if j != i:
					obstacles.append_array(items[j]["shapes"])
			var delta := SeparationResolver.resolve_overlaps(it["shapes"], obstacles)
			if delta.length() > min_move:
				var node: Node3D = it["node"]
				node.global_position.x += delta.x
				node.global_position.z += delta.y
				moved_any = true
		if not moved_any:
			break


## Base shapes of a dragged node for separation resolution: a loose model yields one
## shape, a regiment tray yields all its member shapes (the whole block translates as
## one). Returns {shapes: Array[BaseShape], unit_id: int, player: int}.
func _drag_item_shapes(node: Node3D) -> Dictionary:
	var member_nodes: Array = []
	if node is RegimentTray or node.is_in_group(RegimentTray.GROUP):
		for child in node.get_children():
			if child is Node3D and child.has_meta("model_instance"):
				member_nodes.append(child)
	elif node.has_meta("model_instance"):
		member_nodes.append(node)

	var shapes: Array = []
	var unit_id: int = 0
	var player: int = 0
	for mn in member_nodes:
		if mn.get_meta("deleted", false):
			continue
		var model := mn.get_meta("model_instance") as ModelInstance
		if model == null or not model.is_alive:
			continue
		var shape := SeparationChecker.shape_for_model(model)
		if shape == null:
			continue
		shapes.append(shape)
		if unit_id == 0:
			var eff := SeparationChecker.effective_unit(model.unit as GameUnit)
			if eff != null and eff.unit_properties != null:
				unit_id = eff.get_instance_id()
				player = int(eff.unit_properties.get("player_id", 0))
	return {"shapes": shapes, "unit_id": unit_id, "player": player}


## Every alive OPR base NOT part of the current drag, as {shape, unit_id, player_id}
## for the resolver. A joined Hero folds into its host unit.
func _separation_candidates(army: Node, dragged_ids: Dictionary) -> Array:
	var out: Array = []
	for game_unit in army.get_all_game_units():
		if game_unit == null:
			continue
		var eff := SeparationChecker.effective_unit(game_unit)
		if eff == null or eff.unit_properties == null:
			continue
		var unit_id: int = eff.get_instance_id()
		var player: int = int(eff.unit_properties.get("player_id", 0))
		for model in game_unit.get_alive_models():
			if model == null or model.node == null or not is_instance_valid(model.node):
				continue
			if dragged_ids.has(model.node.get_instance_id()):
				continue
			var shape := SeparationChecker.shape_for_model(model)
			if shape == null:
				continue
			out.append({"shape": shape, "unit_id": unit_id, "player_id": player})
	return out


## After a drag, snap each moved model to face its own movement direction (playtest feedback, per-model).
## Snap-on-drop (not live) keeps it calm and costs one rotation broadcast. Skipped for tiny nudges,
## physics-driven RigidBodies, and Regiment movement-tray blocks (whose facing is set only via an
## explicit pivot — see _should_auto_face). NOTE: the facing axis sign may need a one-line eyeball tweak.
const AUTO_FACE_DEADZONE_M: float = 0.02  # min horizontal drag (m) before a drop implies a new facing
func _auto_face_moved_models() -> void:
	var rotation_batch: Array = []
	for obj in _selected_objects:
		# is_instance_valid must guard before the typed _should_auto_face() call —
		# a freed object cannot be passed as a Node3D arg (GDScript rejects it at the
		# call site, before the function body runs).
		if not is_instance_valid(obj) or not _drag_start_positions.has(obj):
			continue
		if not _should_auto_face(obj):
			continue
		var moved: Vector3 = obj.global_position - _drag_start_positions[obj]
		if Vector2(moved.x, moved.z).length() < AUTO_FACE_DEADZONE_M:
			continue
		obj.rotation.y = atan2(moved.x, moved.z)
		if obj.has_meta("network_id"):
			rotation_batch.append(obj.get_meta("network_id"))
			rotation_batch.append(obj.rotation.y)
	if rotation_batch.size() > 0 and _network_manager and _network_manager.is_multiplayer_active():
		_network_manager.broadcast_rotation_batch(rotation_batch)


## Whether a moved object should be auto-faced to its drag direction after a drop.
## Regiment movement-tray blocks keep their facing (Age of Fantasy: Regiments
## v3.5.1, p.8 "Pivoting": a unit's facing only changes via an explicit pivot during
## a move action — never implicitly from the drag direction). Rigid bodies are
## physics-driven and ignore scripted rotation.
##
## Precondition: callers must is_instance_valid-check freed objects BEFORE calling
## (a freed object is rejected by the typed Node3D param at the call site). The
## null/is_instance_valid guard here covers the null case for direct callers.
static func _should_auto_face(obj: Node3D) -> bool:
	if obj == null or not is_instance_valid(obj):
		return false
	if obj is RigidBody3D:
		return false
	if obj is RegimentTray:
		return false
	return true


## Another player's table loads: input is blocked, the release of the mouse button and of R included. So what is held goes back
## to where it was picked up, at every table, and no gesture waits for an end that would never come.
func end_held_input() -> void:
	land_held_turn()
	_cancel_drag()
	_is_box_selecting = false
	_destroy_box_select_rect()
	if _is_measuring:
		_stop_measuring(get_viewport().get_mouse_position())


## Cancel drag and restore all objects to their original positions
func _cancel_drag(told := true, turned := false) -> void:
	_drag_start.drop()
	if not _is_dragging:
		return

	_end_grab_turn()
	_restore_drag_start(turned or _drag_start_positions.keys().any(func(obj): return is_instance_valid(obj) and obj is RegimentTray), told)

	# Cancelled = no move executed: the live ribbons vanish, nothing is committed.
	if move_trails != null:
		move_trails.end_live()
	if pickup_ghosts != null:
		pickup_ghosts.end()
	clear_landing_preview()

	_reset_drag_state()


# ===== Path painting helpers (move trails) =====

## The live-ribbon specs for the current drag: one entry per painted mover —
## {offset (mover start - anchor start, XZ), radius_m (base half-width), owner (army
## player slot)}. Only battlefield OPR pieces paint (live model bases and regiment
## trays); terrain, dice and parked casualties never leave trails.
func _live_trail_specs() -> Array:
	var specs: Array = []
	for obj in _drag_start_positions:
		if not is_instance_valid(obj):
			continue
		var radius := _trail_radius_for(obj)
		if radius <= 0.0:
			continue
		var start: Vector3 = _drag_start_positions[obj]
		specs.append({
			"offset": Vector2(start.x - _drag_anchor_position.x, start.z - _drag_anchor_position.z),
			"radius_m": radius,
			"owner": _trail_owner_of(obj),
		})
	return specs


## The trail ribbon's half-width (metres) for a dragged object — the base's OUTER edge
## is the binding geometry rule, so the ribbon is exactly as wide as the base. 0.0 =
## this object paints no trail (terrain, dice, dead/parked models, unknown pieces).
func _trail_radius_for(obj: Node3D) -> float:
	if obj == null or not is_instance_valid(obj):
		return 0.0
	if obj is RegimentTray or obj.is_in_group(RegimentTray.GROUP):
		return _tray_trail_radius(obj)
	if not obj.has_meta("model_instance") or bool(obj.get_meta("deleted", false)):
		return 0.0
	var model := obj.get_meta("model_instance") as ModelInstance
	if model == null or not model.is_alive:
		return 0.0
	var shape := SeparationChecker.shape_for_model(model)
	return shape.bounding_radius() if shape != null else 0.0


## #191 — the retrace ERASER band for the current drag (metres): the anchor's own ribbon
## half-width, so walking the cursor back anywhere inside the already-painted chalk refunds
## the budget ("still on your own path"). A human hand never re-walks a line to ±0.25", so
## the ledger's pixel-sized default made corrections cost triple; the ribbon IS the visual
## contract of where the base travelled, so it is also the honest eraser band. Floored at
## the ledger default for non-painting drags (no ribbon to stay inside).
func _retrace_tolerance_m() -> float:
	return maxf(MoveLedger.RETRACE_TOLERANCE_M, _trail_radius_for(_drag_anchor_object))


## A regiment moves as ONE block: its ribbon spans the member bases across the tray's
## local X (frontage) axis — exact for the forward/backward moves regiments make
## (AoF:R p.8, Shift locks the drag to that axis); pivot arcs are a later stage.
func _tray_trail_radius(tray: Node3D) -> float:
	var basis_x: Vector3 = tray.global_transform.basis.x
	var axis := Vector2(basis_x.x, basis_x.z)
	if axis.length_squared() < 0.000001:
		return 0.0
	axis = axis.normalized()
	var origin := Vector2(tray.global_position.x, tray.global_position.z)
	var extent := 0.0
	for child in tray.get_children():
		if not (child is Node3D) or not child.has_meta("model_instance"):
			continue
		var model := child.get_meta("model_instance") as ModelInstance
		if model == null or not model.is_alive:
			continue
		var shape := SeparationChecker.shape_for_model(model)
		if shape == null:
			continue
		extent = maxf(extent, absf((shape.center - origin).dot(axis)) + shape.bounding_radius())
	return extent


## The owning ARMY's player slot for a dragged object (trail colour + the per-owner
## activation bookkeeping). Falls back through the unit's player_id; a regiment tray
## reads its first live member. 0 = unknown (neutral chalk).
func _trail_owner_of(obj: Node3D) -> int:
	if obj == null or not is_instance_valid(obj):
		return 0
	if obj.has_meta("opr_player_id"):
		return int(obj.get_meta("opr_player_id"))
	if obj.has_meta("game_unit"):
		var gu = obj.get_meta("game_unit")
		if gu != null and "unit_properties" in gu:
			return int(gu.unit_properties.get("player_id", 0))
	if obj is RegimentTray or obj.is_in_group(RegimentTray.GROUP):
		for child in obj.get_children():
			if child is Node3D and child.has_meta("model_instance"):
				return _trail_owner_of(child)
	return 0


## Maintainer D2 (04.10.): a free shelf piece whose footprint reaches a painted grid cell goes back to its drag start
## (position + yaw) — the grid wins every rules lookup there (TerrainOverlay.get_terrain_at_world_position), so the
## piece would silently lose its own type. The footprint is sampled on a 9x9 grid, corners included.
func _refuse_drops_on_painted_terrain() -> void:
	if terrain_overlay == null or terrain_overlay.grid_cells.is_empty():
		return
	var refused: Array = []
	for obj in _selected_objects:
		if not is_instance_valid(obj) or not obj.is_in_group("sandbox_terrain") or not _drag_start_positions.has(obj):
			continue
		var he: Vector2 = Vector2(obj.get("footprint_inches")) * 0.0254 * 0.5
		var yaw := obj.global_rotation.y
		var c := Vector2(obj.global_position.x, obj.global_position.z)
		var ax := Vector2(cos(yaw), -sin(yaw)) * he.x
		var az := Vector2(sin(yaw), cos(yaw)) * he.y
		var hit := false
		for i in 9:
			for j in 9:
				var p := c + ax * (i / 4.0 - 1.0) + az * (j / 4.0 - 1.0)
				hit = hit or int(terrain_overlay.grid_cells.get(terrain_overlay.world_to_cell(Vector3(p.x, 0.0, p.y)), 0)) != 0
		if hit:
			obj.global_position = _drag_start_positions[obj]
			obj.rotation.y = float(_drag_start_rotations.get(obj, obj.rotation.y))
			print("[Terrain] drop refused: %s overlaps painted grid terrain, back to its start" % obj.get("prop_id"))
			_release_positions.erase(obj)
			refused.append(obj)
	if not refused.is_empty():
		terrain_drop_refused.emit(refused)


## Records the just-finished drag as one undoable MoveAction. No-op if nothing
## moved or no undo manager is wired. Call before _drag_start_positions is cleared.
func _record_move_for_undo() -> void:
	if undo_manager == null:
		return
	var objects: Array[Node3D] = []
	var from_positions: Array[Vector3] = []
	var to_positions: Array[Vector3] = []
	var moved: bool = false
	for obj in _selected_objects:
		if not is_instance_valid(obj) or not _drag_start_positions.has(obj):
			continue
		# #162: trail-painting unit models get a MoveTakebackAction from main's
		# selection_dropped handler instead (position + facing + chalk + ledger + log in
		# ONE entry) — pushing a plain MoveAction too would make Ctrl+Z need two presses.
		if _trail_radius_for(obj) > 0.0:
			continue
		var start_pos: Vector3 = _drag_start_positions[obj]
		# Final resting height: static bodies settle on the ground surface beneath the
		# base (table or terrain prop), rigid bodies drop back by the lift height.
		var end_y: float = obj.global_position.y - drag_lift_height if obj is RigidBody3D else _surface_y_under(obj.global_position, [], _drag_probe_top_y)
		var end_pos: Vector3 = Vector3(obj.global_position.x, end_y, obj.global_position.z)
		objects.append(obj)
		from_positions.append(start_pos)
		to_positions.append(end_pos)
		if start_pos.distance_to(end_pos) > MOVE_UNDO_EPSILON_M:
			moved = true
	if moved and not objects.is_empty():
		var move_peer: int = _network_manager.get_my_peer_id() if _network_manager else 0
		undo_manager.push(UndoManager.MoveAction.new(objects, from_positions, to_positions, _network_manager, move_peer))


## Whether the current selection is exclusively RegimentTray blocks (so R-hold uses
## mouse-follow rotation instead of the continuous spin).
func _selection_is_regiment_only() -> bool:
	var movable := rotation_objects()
	return not movable.is_empty() and movable.all(func(obj): return obj is RegimentTray)


## Whether the current selection is exclusively RegimentTray blocks (so R-hold uses
## mouse-follow rotation instead of the continuous spin). Public wrapper for main.gd.
func is_selection_regiment_only() -> bool:
	return _selection_is_regiment_only()


## One frame of mouse-follow rotation for the selected regiment tray(s). Public
## wrapper for main.gd's Shift+R group-rotation path.
func step_regiment_cursor_rotation(delta: float) -> void:
	_rotate_regiments_to_cursor(delta)


func snap_selected_rotation() -> bool:
	var movable := _movable_selection()
	if movable.is_empty() or (not _is_dragging and _drag_gate(movable).size() != movable.size()):
		return false
	if not _is_dragging: land_held_turn()
	begin_rotation_capture()
	last_turn = Turn.SNAP
	var before := _turn_snapshot(movable)
	for obj in movable:
		if not _is_dragging or _drag_start_positions.has(obj):
			obj.rotation.y = RegimentTray.nearest_quarter_turn(obj.rotation.y)
	var refused := _turn_refused(before)
	commit_rotation_capture()
	return not refused


## Rotate the selected regiment tray(s) to face the cursor (mouse-driven rotation).
## The tray's facing (+Z) turns toward the cursor's table position; the cumulative
## degrees rotated (vs the gesture's start) is shown in the rotation label. AoF:R
## v3.5.1 p.8 "Pivoting" — the player decides if the resulting pivot is legal.
func _rotate_regiments_to_cursor(delta: float) -> void:
	if _group_turn_refused:
		return
	var cursor := get_cursor_table_position()
	if cursor == Vector3.ZERO:
		return
	var any_rotated := false
	var first_delta_deg := 0.0
	var found_first := false
	var movable := rotation_objects()
	if not _is_dragging and _drag_gate(movable).size() != movable.size():
		_group_turn_refused = true
		return
	var before := _turn_snapshot(movable)
	for obj in movable:
		if not obj is RegimentTray or (_is_dragging and not _drag_start_positions.has(obj)):
			continue
		var tray := obj as RegimentTray
		var to_cursor := Vector2(cursor.x - tray.global_position.x, cursor.z - tray.global_position.z)
		if to_cursor.length_squared() < 0.0000001:
			continue
		var target_rot: float = facing_rotation_to(tray.global_position.x, tray.global_position.z, cursor.x, cursor.z)
		tray.rotation.y = target_rot
		if _rotation_capture.has(tray):
			var start_rot: float = _rotation_capture[tray]
			var deg := rad_to_deg(target_rot - start_rot)
			if not found_first:
				first_delta_deg = deg
				found_first = true
			any_rotated = true
	if _turn_refused(before):
		return
	# Show the cumulative degrees on the first rotated tray (mirrors the spin label).
	if any_rotated:
		set_rotation_label(first_delta_deg)
	# Throttled broadcast (same cadence as the spin path).
	_rotation_broadcast_timer += delta
	if _rotation_broadcast_timer >= ROTATION_BROADCAST_INTERVAL and _network_manager:
		_rotation_broadcast_timer = 0.0
		var batch: Array = []
		for obj in movable:
			if is_instance_valid(obj) and obj.has_meta("network_id"):
				batch.append(obj.get_meta("network_id"))
				batch.append(obj.rotation.y)
		if batch.size() > 0 and _network_manager.is_multiplayer_active():
			_network_manager.broadcast_rotation_batch(batch)


## Pure facing math shared by both cursor-follow rotation paths: the rotation.y (radians) that aims a
## piece's +Z forward from (from_x, from_z) at (target_x, target_z). World facing = (sin(rot), cos(rot)),
## so aiming +Z at the target is atan2(dx, dz).
static func facing_rotation_to(from_x: float, from_z: float, target_x: float, target_z: float) -> float:
	return atan2(target_x - from_x, target_z - from_z)


## Loose (non-regiment) rotation: each selected model turns in place around ITS OWN base to face the
## cursor (community feedback — aim instead of guess-and-release). A multi-model selection all faces the
## same cursor direction independently (NOT a rigid group spin). Mirrors the regiment-tray path; a mixed
## selection rotates the loose models and leaves any trays for the regiment-only path.
func _rotate_loose_to_cursor(delta: float) -> void:
	var cursor := get_cursor_table_position()
	if cursor == Vector3.ZERO:
		return
	var any_rotated := false
	var first_delta_deg := 0.0
	var found_first := false
	var movable := rotation_objects()
	if not _is_dragging and _hand_holds(movable):
		return
	for obj in movable:
		if obj is RegimentTray or not is_instance_valid(obj):
			continue
		var to_cursor := Vector2(cursor.x - obj.global_position.x, cursor.z - obj.global_position.z)
		if to_cursor.length_squared() < 0.0000001:
			continue
		var target_rot: float = facing_rotation_to(obj.global_position.x, obj.global_position.z, cursor.x, cursor.z)
		obj.rotation.y = target_rot
		if _rotation_capture.has(obj):
			var start_rot: float = _rotation_capture[obj]
			if not found_first:
				first_delta_deg = rad_to_deg(target_rot - start_rot)
				found_first = true
		any_rotated = true
	# Cumulative degrees on the first rotated model (mirrors the tray label).
	if any_rotated:
		set_rotation_label(first_delta_deg)
	# Throttled broadcast (same cadence as the tray + former spin path).
	_rotation_broadcast_timer += delta
	if _rotation_broadcast_timer >= ROTATION_BROADCAST_INTERVAL and _network_manager:
		_rotation_broadcast_timer = 0.0
		var batch: Array = []
		for obj in movable:
			if obj is RegimentTray or not is_instance_valid(obj) or not obj.has_meta("network_id"):
				continue
			batch.append(obj.get_meta("network_id"))
			batch.append(obj.rotation.y)
		if batch.size() > 0 and _network_manager.is_multiplayer_active():
			_network_manager.broadcast_rotation_batch(batch)


## Only the pieces captured for this turn can rotate or be sent to peers.
func rotation_objects() -> Array[Node3D]:
	return _movable_selection().filter(func(o): return _rotation_capture.has(o))


## Snapshots rotation.y of the current selection at the start of a rotate gesture, `group`: of Shift+R.
func begin_rotation_capture(group := false) -> void:
	_group_capture = group
	last_turn = Turn.GROUP if group else Turn.AIM
	_rotation_capture.clear()
	_rotation_capture_pos.clear()
	_group_turn_refused = false
	for obj in _movable_selection():
		if is_instance_valid(obj):
			finish_lowering(obj)
			var rest: Array = read_at_rest(func() -> Array: return [obj.global_position, obj.rotation.y])
			_rotation_capture[obj] = rest[1]
			_rotation_capture_pos[obj] = rest[0]
	# Only while a block turns: a group turn of loose models records its own drop, which this gesture never takes back.
	_turn_drop_id = Time.get_ticks_usec() if _rotation_capture.keys().any(func(o): return o is RegimentTray) else -1
	# Reset the cumulative-rotation counter; the label itself is shown only while a
	# continuous rotate is in progress (update_rotation_label), not for one-shot snaps.
	_rotation_accumulated_deg = 0.0


## Accumulate `delta_deg` into the rotation label and reposition it above the pivot
## (first selected object). Called each frame during a continuous rotate gesture
## (plain R in _process, Shift+R group rotation from main.gd).
func update_rotation_label(delta_deg: float) -> void:
	_rotation_accumulated_deg += delta_deg
	_show_rotation_label(_rotation_accumulated_deg)


## Set the rotation label directly to `degrees` (no accumulation). Used by the
## mouse-follow rotation path for regiment trays, where the degrees shown is the
## angle between the current cursor direction and the gesture's start facing — not
## a per-frame delta to accumulate.
func set_rotation_label(degrees: float) -> void:
	_show_rotation_label(degrees)


func turn_in_progress() -> bool:
	return not _rotation_capture_pos.is_empty() and not _is_dragging


## Commit one placement for a gesture, even if the group moved without changing its final heading.
func commit_rotation_capture() -> void:
	var drop_id := _turn_drop_id
	_hide_rotation_label()
	var from := _rotation_capture_pos
	_rotation_capture_pos = {}
	var turned_blocks: Array[GameUnit] = []
	var grabbed := _is_dragging
	if grabbed:
		# R and a later snap share one landing. A return to pickup yaw cancels the turn.
		_drag_turn = null
		for obj in _rotation_capture:
			_rotation_capture[obj] = _drag_start_rotations.get(obj, _rotation_capture[obj])
	for obj in from:
		if not is_instance_valid(obj) or not obj is RegimentTray:
			continue
		var turned := absf(angle_difference(_rotation_capture[obj], obj.rotation.y)) > ROTATION_UNDO_EPSILON_RAD
		var displaced: bool = not obj.global_position.is_equal_approx(from[obj])
		var check_only := not displaced and AiActRecorder.rules_epoch < AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
		var unit := _drag_unit_of(obj)
		if not _is_dragging and not obj.path_preview.is_empty() and not CoreActivation.whole_unit_shaken(unit) \
				and (_group_turn_refused or ((turned or displaced) and _drop_refused(get_parent(), obj, unit, check_only))):
			obj.rotation.y = _rotation_capture[obj]
			obj.global_position = from[obj]
			CoreActivation.preview_block(get_parent(), obj)
			if obj.has_meta("network_id") and _network_manager and _network_manager.is_multiplayer_active():
				_network_manager.broadcast_rotation_batch([obj.get_meta("network_id"), obj.rotation.y])
			CoreActivation.forget_drop(unit, drop_id)
		elif turned:
			turned_blocks.append(unit)
		elif not displaced:
			CoreActivation.forget_drop(unit, drop_id)
	if not grabbed:
		_formation_drop(from.keys(), from.values())
	_turn_drop_id = -1
	_send_turned()
	if undo_manager == null or _rotation_capture.is_empty():
		_rotation_capture.clear()
		return
	var objects: Array[Node3D] = []
	var from_rot: Array[float] = []
	var to_rot: Array[float] = []
	var rotated: bool = false
	for obj in _rotation_capture:
		if not is_instance_valid(obj):
			continue
		var start_y: float = _rotation_capture[obj]
		objects.append(obj)
		from_rot.append(start_y)
		to_rot.append(obj.rotation.y)
		if absf(obj.rotation.y - start_y) > ROTATION_UNDO_EPSILON_RAD:
			rotated = true
	_rotation_capture.clear()
	if rotated and not objects.is_empty():
		var rot_peer: int = _network_manager.get_my_peer_id() if _network_manager else 0
		var turn := UndoManager.RotateAction.new(objects, from_rot, to_rot, _network_manager, rot_peer)
		turn.drop_id = drop_id
		turn.blocks.assign(turned_blocks)
		if grabbed:
			_drag_turn = turn
			return
		undo_manager.push(turn)
		rotation_committed.emit(objects)


## The end of a turn for the other tables, the angle of every piece and the place of those a group turn has moved: the
## preview goes out every 66 or 100 ms, so the last one is not in it.
func _send_turned() -> void:
	var batch: Array = []
	# A new pickup can replace the selection before this turn ends. Recheck permission on the captured pieces.
	var movable := _rotation_capture.keys().filter(func(o): return is_instance_valid(o) and not is_object_locked(o) and _foreign_owner_slot(o) <= 0)
	for obj in movable:
		if is_instance_valid(obj) and obj.has_meta("network_id"):
			batch.append_array([int(obj.get_meta("network_id")), obj.rotation.y])
	broadcast_places(_turned_around.filter(func(o): return o in movable))
	_turned_around.clear()
	if not batch.is_empty() and _is_networked():
		_network_manager.broadcast_rotation_batch(batch)


## Create (if needed) and show the rotation label with `degrees` (cumulative this
## gesture), anchored above the first selected object. No-op if nothing is selected.
func _show_rotation_label(degrees: float) -> void:
	if _selected_objects.is_empty():
		return
	var anchor: Node3D = _selected_objects[0]
	if not is_instance_valid(anchor):
		return
	if _rotation_label == null:
		_rotation_label = Label3D.new()
		_rotation_label.name = "RotationLabel"
		_rotation_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_rotation_label.no_depth_test = true
		_rotation_label.render_priority = OVERLAY_UI_LABEL_PRIORITY  # above ground stains (issue #82)
		_rotation_label.font_size = ROTATION_LABEL_FONT_SIZE
		_rotation_label.outline_size = 8
		_rotation_label.outline_modulate = Color.BLACK
		_rotation_label.modulate = Color.WHITE
		add_child(_rotation_label)
		PhotoView.mark(_rotation_label)
	# Normalise to (-180, 180] for a readable readout (a 270° CW turn reads as -90°).
	var deg := fmod(degrees, 360.0)
	if deg > 180.0:
		deg -= 360.0
	elif deg <= -180.0:
		deg += 360.0
	_rotation_label.text = "%+.0f°" % deg
	_rotation_label.global_position = Vector3(anchor.global_position.x, ROTATION_LABEL_Y, anchor.global_position.z)
	_rotation_label.visible = true


## Hide the rotation label (called when the gesture ends). The node is reused on the
## next gesture to avoid per-frame allocation churn.
func _hide_rotation_label() -> void:
	if _rotation_label:
		_rotation_label.visible = false


## Whoever frees a selectable thing calls this first: no freed node may stay selected.
func deselect_object(obj: Node3D) -> void:
	var held := _drag_start_positions.erase(obj) or _rotation_capture.has(obj)
	_rotation_capture.erase(obj)
	_rotation_capture_pos.erase(obj)
	_turned_around.erase(obj)
	if held:
		put_down(true, true)
	_remove_from_selection(obj)


## Public wrapper to clear the current selection (e.g., after deleting it).
func deselect_all() -> void:
	_deselect_all()


## Create drag visualization line and label
func _create_drag_line() -> void:
	if _drag_line:
		_drag_line.queue_free()
	if _drag_label:
		_drag_label.queue_free()

	# Create line mesh
	_drag_line = MeshInstance3D.new()
	_drag_line.name = "DragLine"
	var material = StandardMaterial3D.new()
	material.albedo_color = Color.ORANGE
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA  # draw over ground stains (issue #82)
	material.render_priority = OVERLAY_UI_RENDER_PRIORITY
	_drag_line.material_override = material
	_drag_line.visible = false
	add_child(_drag_line)
	PhotoView.mark(_drag_line)

	# Create 3D label
	_drag_label = Label3D.new()
	_drag_label.name = "DragLabel"
	_drag_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_drag_label.no_depth_test = true
	_drag_label.render_priority = OVERLAY_UI_LABEL_PRIORITY  # above ground stains (issue #82)
	_drag_label.pixel_size = 0.001
	_drag_label.font_size = 24
	_drag_label.outline_size = 8
	_drag_label.modulate = Color.WHITE
	_drag_label.outline_modulate = Color.BLACK
	_drag_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_drag_label.visible = false
	add_child(_drag_label)
	PhotoView.mark(_drag_label)


## Update drag line visualization
func _update_drag_line(from_pos: Vector3, to_pos: Vector3, distance_inches: float, climb_in: float = 0.0) -> void:
	if not _drag_line or not _drag_label:
		return

	# Calculate horizontal direction
	var direction = Vector3(to_pos.x - from_pos.x, 0, to_pos.z - from_pos.z)
	var length = direction.length()

	if length < 0.001:
		_drag_line.visible = false
		_drag_label.visible = false
		return

	_drag_line.visible = true
	_drag_label.visible = true

	# Create line mesh
	var line_mesh = BoxMesh.new()
	line_mesh.size = Vector3(length, 0.001, 0.002)
	_drag_line.mesh = line_mesh

	# Position at midpoint, slightly above table
	var midpoint = Vector3((from_pos.x + to_pos.x) / 2, 0.005, (from_pos.z + to_pos.z) / 2)
	_drag_line.global_position = midpoint

	# Rotate to align with direction
	var angle = atan2(direction.x, direction.z)
	_drag_line.rotation = Vector3(0, angle + PI/2, 0)

	# Update label. D2a: name the picked floor while the anchor stands over more than one.
	_drag_label.global_position = Vector3(midpoint.x, 0.02, midpoint.z)
	var floor_label := _floor_label_for(to_pos) if _drag_anchor_object != null else ""
	_drag_label.text = travel_label(distance_inches, climb_in) + (("  " + floor_label) if not floor_label.is_empty() else "")
	# In lessons the line follows the move but the flat text reads from the player's side.
	var camera := get_viewport().get_camera_3d() if lesson_drag_readout else null
	_drag_label.rotation = Vector3(-PI/2, camera.global_rotation.y if camera else angle, 0)

	# Tint the drag line by the terrain it crosses (OPR Difficult/Dangerous Terrain,
	# Asgard rulebook). The detection RULE stays; only the large on-table skull/
	# exclamation symbols were removed (intentionally no Label3D indicator here).
	var line_color = Color.CYAN  # Default drag line color

	if terrain_overlay and terrain_overlay.has_method("get_terrain_at_world_position"):
		# Sample terrain at multiple points along the line
		var num_samples = int(max(3, length * 20))  # At least 3 samples, more for longer lines
		var has_difficult = false
		var has_dangerous = false

		for i in range(num_samples):
			var t = float(i) / float(num_samples - 1)
			var sample_pos = from_pos.lerp(to_pos, t)
			var terrain_type = terrain_overlay.get_terrain_at_world_position(sample_pos)

			# TerrainType enum: NONE=0, RUINS=1, FOREST=2, CONTAINER=3, DANGEROUS=4
			if terrain_type == 2:  # FOREST (Difficult Terrain)
				has_difficult = true
			elif terrain_type == 4:  # DANGEROUS
				has_dangerous = true

		# Tint the line by terrain (Dangerous overrides Difficult).
		if has_dangerous:
			line_color = Color.RED
		elif has_difficult:
			line_color = Color.ORANGE

	# Update line material color
	var mat = _drag_line.material_override as StandardMaterial3D
	if mat:
		mat.albedo_color = line_color


## Destroy drag visualization
func _destroy_drag_line() -> void:
	drag_preview.emit(null)
	if _drag_line:
		_drag_line.queue_free()
		_drag_line = null
	if _drag_label:
		_drag_label.queue_free()
		_drag_label = null


## Highest ground surface (table top or a terrain prop like a container) directly beneath
## `xz`, found by a downward physics ray on the ground layer only. Miniatures live on
## layer 2, so the ray ignores them — models rest on terrain, never on each other.
## Returns the table top (0.0) when nothing is hit. Placement aid; enforces no rule.
## `exclude` holds body RIDs to ignore — used while dragging so a movable terrain prop
## (whose own walkable floors are on the ground layer) rests on the table or a lower prop
## instead of climbing onto itself.
## `top_y` (D2a floor picking): the ray starts here instead of SURFACE_PROBE_TOP_Y, so a
## probe seeded just under an upper floor's slab (top_y = that slab's top − 1 mm) never
## sees it and rests on the NEXT surface down (a multi-storey ruin, D1a).
func _surface_y_under(xz: Vector3, exclude: Array = [], top_y: float = SURFACE_PROBE_TOP_Y) -> float:
	var space_state := get_world_3d().direct_space_state
	if space_state == null:
		return 0.0
	var from := Vector3(xz.x, top_y, xz.z)
	var to := Vector3(xz.x, SURFACE_PROBE_BOTTOM_Y, xz.z)
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = GROUND_COLLISION_LAYER
	query.collide_with_bodies = true
	query.exclude = exclude
	var hit := space_state.intersect_ray(query)
	return _pick_surface_y(hit, 0.0)


## Physics RIDs of the lifted bodies, so a drag's surface probe ignores the
## objects being dragged (they must not rest on themselves).
func _dragged_body_rids() -> Array:
	var rids: Array = []
	for obj in _drag_start_positions:
		if is_instance_valid(obj) and obj is CollisionObject3D:
			rids.append((obj as CollisionObject3D).get_rid())
	return rids


## Pure decision behind _surface_y_under: given a downward-ray hit (empty = miss), return
## the resting surface Y, or `fallback` on a miss. Extracted so it is unit-testable
## without a physics scene.
static func _pick_surface_y(hit: Dictionary, fallback: float) -> float:
	if hit.is_empty():
		return fallback
	var pos = hit.get("position", null)
	if pos == null:
		return fallback
	return (pos as Vector3).y


## Surface Y (metres) beneath a world-XZ point, for MoveLedger.climb_report — the ONE
## surface truth (terrain_overlay.surface_y_at) a drag's climb cost reads; flat (0.0)
## without a terrain overlay wired in.
func _surface_fn() -> Callable:
	if terrain_overlay and terrain_overlay.has_method("surface_y_at"):
		return terrain_overlay.surface_y_at
	return func(_xz: Vector2) -> float: return 0.0


func _trim_drag_path(path: PackedVector2Array, max_len_m: float, node: Node3D, strict: bool) -> Dictionary:
	if path.size() < 2:
		return {"points": path, "flat_in": 0.0, "climb_in": 0.0, "total_in": 0.0, "max_step_in": 0.0, "blocked_reason": "", "capped": false}
	var u := UnitUtils.get_game_unit(node)
	var fly := u is GameUnit and ((u as GameUnit).has_special_rule("Flying") or (u as GameUnit).has_special_rule("Aircraft"))
	var sk := u != null and RulesRegistry.is_skirmish(u)
	if terrain_overlay != null and terrain_overlay.has_method("sight") and ClassDB.class_exists("NmlSight"):
		var s: Object = terrain_overlay.sight()
		if max_len_m > 0.0:
			return s.trim_path_priced(path, max_len_m, fly, sk, strict)
		var r: Dictionary = s.path_climb_cost(path, fly, sk)
		r["points"] = path; r["capped"] = false
		return r
	var cut := MoveLedger.truncate_to_length(path, max_len_m) if max_len_m > 0.0 else path
	var rep := {"climb_in": 0.0, "max_step_in": 0.0} if fly else MoveLedger.climb_report(cut, _surface_fn(), sk)
	var flat := MoveLedger.length_inches(cut)
	var reason := MoveLedger.climb_blocks(rep, max_len_m * METERS_TO_INCHES - flat, strict) if max_len_m > 0.0 else ""
	if max_len_m > 0.0 and reason.is_empty() and float(rep["climb_in"]) > maxf(0.0, max_len_m * METERS_TO_INCHES - flat):
		reason = "over budget"
	return {"points": cut, "flat_in": flat, "climb_in": float(rep["climb_in"]), "total_in": flat + float(rep["climb_in"]),
		"max_step_in": float(rep["max_step_in"]), "blocked_reason": reason,
		"capped": not reason.is_empty() or cut.size() != path.size() or (not cut.is_empty() and cut[cut.size() - 1].distance_to(path[path.size() - 1]) > 0.0005)}


func priced_walk_inches(path: PackedVector2Array, node: Node3D) -> float:
	return float(_trim_drag_path(path, 0.0, node, false)["total_in"])


static func travel_label(total_in: float, climb_in: float) -> String:
	return ("%.1f\" (incl. %.1f\" climb)" % [total_in, climb_in]) if climb_in > 0.05 else ("%.1f\"" % total_in)


## D2a: step the floor probe down to whatever is directly beneath the anchor's CURRENT
## floor (its top − 1 mm), so the next _surface_y_under call skips it and lands one storey
## lower (a multi-storey ruin, D1a).
func _step_drag_probe_floor_down() -> void:
	var anchor_xz := _drag_anchor_object.global_position
	var current_y := _surface_y_under(anchor_xz, _dragged_body_rids(), _drag_probe_top_y)
	_drag_probe_top_y = current_y - 0.001


## Distinct surface heights under `xz` from the top down (a multi-storey ruin's floors),
## each found by re-probing from just under the previous hit. Stops once two consecutive
## probes agree (bottomed out) or at `max_floors` (safety cap; no shipped ruin needs more).
func _floor_tops_under(xz: Vector3, max_floors: int = 6) -> PackedFloat32Array:
	var tops := PackedFloat32Array()
	var probe_y := SURFACE_PROBE_TOP_Y
	for i in range(max_floors):
		var y := _surface_y_under(xz, _dragged_body_rids(), probe_y)
		if i > 0 and absf(y - tops[i - 1]) < 0.0005:
			break
		tops.append(y)
		probe_y = y - 0.001
	return tops


## "Floor 2/3" while the anchor stands over more than one storey, else "" (nothing to pick
## on a plain table/single-surface spot).
func _floor_label_for(xz: Vector3) -> String:
	var tops := _floor_tops_under(xz)
	if tops.size() <= 1:
		return ""
	var current_y := _surface_y_under(xz, _dragged_body_rids(), _drag_probe_top_y)
	var index := tops.size() - 1
	for i in range(tops.size()):
		if absf(tops[i] - current_y) < 0.0015:
			index = i
			break
	return "Floor %d/%d" % [tops.size() - index, tops.size()]


func _update_drag(screen_pos: Vector2) -> void:
	if _selected_objects.is_empty() or not _is_dragging:
		return

	var camera = get_viewport().get_camera_3d()
	if not camera:
		return

	var from = camera.project_ray_origin(screen_pos)
	var dir = camera.project_ray_normal(screen_pos)

	var anchor = _drag_anchor_object
	if not is_instance_valid(anchor):
		return

	# Intersect with drag plane at table level (y=0) for XZ movement
	var drag_plane_at_table = Plane(Vector3.UP, 0)
	var intersection = drag_plane_at_table.intersects_ray(from, dir)

	if intersection != null:
		# Movement delta = how far the cursor moved since the grab, so the grabbed point
		# stays under the cursor (the unit no longer snaps its first model to the cursor).
		var delta_xz = Vector3(intersection.x - _drag_grab_world.x, 0, intersection.z - _drag_grab_world.z)

		# AoF:R v3.5.1 p.8 — Rush/Charge are forward-only. Hold Shift while dragging a
		# regiment tray to lock movement to its facing axis (forward/backward only, no
		# sideways drift). The player decides whether the move is a legal Rush/Charge;
		# this is a sandbox movement aid, not a rule enforcement.
		if Input.is_key_pressed(KEY_SHIFT) and anchor is RegimentTray:
			delta_xz = RegimentTray.project_drag_onto_facing(delta_xz, (anchor as RegimentTray).facing_dir())

		delta_xz = _limit_step(delta_xz)
		var head := Vector2.ZERO
		var have_path := _drag_anchor_object != null and is_instance_valid(_drag_anchor_object)
		var climb_reason := ""
		var drag_walk: Dictionary = {}
		var drag_capped := false
		var core_answer: Dictionary = {}
		var core_gu: GameUnit = null
		var core_kept := PackedVector2Array()
		if have_path:
			_drag_core_committed = PackedVector2Array()
			if _path_cap and not (anchor is RegimentTray):
				core_gu = _activation_unit_of(_cap_anchor_model_node())
				var raw_desired := Vector2(_drag_anchor_position.x + delta_xz.x, _drag_anchor_position.z + delta_xz.z)
				var raw_committed := MoveLedger.retrace(_drag_path_points, raw_desired, _retrace_tolerance_m())
				var priced_path := _drag_shared_path(raw_committed, raw_desired)
				var spec := _drag_price_spec(core_gu, priced_path)
				if not spec.is_empty():
					core_answer = CoreActivation.drag_price(get_parent(), core_gu, spec)
				if bool(core_answer.get("invalid", false)):
					core_answer = {}
				if not core_answer.is_empty():
					var keep := float(core_answer.get("keep", 0.0))
					var kept_all := keep >= MoveLedger.length_meters(priced_path) - 0.000001
					var next_committed := raw_committed
					if kept_all:
						head = raw_desired
						_drag_core_committed = priced_path
					else:
						core_kept = MoveLedger.truncate_to_length(priced_path, keep)
						head = core_kept[core_kept.size() - 1] if not core_kept.is_empty() else Vector2(_drag_anchor_position.x, _drag_anchor_position.z)
						next_committed = core_kept.slice(0, maxi(1, core_kept.size() - 1))
						_drag_core_committed = core_kept
					if next_committed.is_empty():
						next_committed = PackedVector2Array([head])
					elif next_committed[next_committed.size() - 1].distance_to(head) >= MoveLedger.PATH_SAMPLE_MIN_M:
						next_committed.append(head)
					_drag_path_points = next_committed
					delta_xz = Vector3(head.x - _drag_anchor_position.x, 0.0, head.y - _drag_anchor_position.z)
			if core_answer.is_empty():
				# A tracked move spends its remaining allowance along the painted path.
				var arc_cap := _movement_cap_meters if _path_cap else _strict_cap_meters
				if _path_cap and arc_cap == 0.0:
					delta_xz = Vector3.ZERO
				elif arc_cap <= 0.0 and _movement_cap_meters > 0.0 and delta_xz.length() > _movement_cap_meters:
					delta_xz = delta_xz.normalized() * _movement_cap_meters

				# Retracing refunds distance. The whole formation follows the capped anchor.
				var desired := Vector2(_drag_anchor_position.x + delta_xz.x, _drag_anchor_position.z + delta_xz.z)
				# Erase whatever the cursor walked back over (refunds budget), keeping the path sparse.
				var committed := MoveLedger.retrace(_drag_path_points, desired, _retrace_tolerance_m())
				head = desired
				var from_pt: Vector2 = committed[committed.size() - 1] if not committed.is_empty() else desired
				if arc_cap > 0.0:
					var candidate := MoveLedger.with_final(committed, desired)
					drag_walk = _trim_drag_path(candidate, arc_cap, _drag_anchor_object, _strict_cap_meters > 0.0)
					var cut: PackedVector2Array = drag_walk["points"]
					drag_capped = bool(drag_walk.get("capped", false))
					climb_reason = str(drag_walk.get("blocked_reason", ""))
					if not cut.is_empty():
						head = cut[cut.size() - 1]
						if cut.size() < candidate.size():
							committed = cut.slice(0, maxi(1, cut.size() - 1))
				if arc_cap > 0.0 and (not _free_play or _strict_cap_meters > 0.0):
					var difficult_m := _difficult_left()
					if not _drag_hit_difficult and arc_cap > difficult_m:
						_drag_hit_difficult = _drag_touches_difficult(committed, from_pt, head)
						difficult_m = _difficult_left()
					if _drag_hit_difficult and arc_cap > difficult_m:
						if _strict_cap_meters > 0.0:
							_strict_cap_meters = difficult_m
						_movement_cap_meters = difficult_m
						drag_walk = _trim_drag_path(MoveLedger.with_final(committed, head), difficult_m, _drag_anchor_object, _strict_cap_meters > 0.0) \
								if difficult_m > 0.0 else {"points": PackedVector2Array([Vector2(_drag_anchor_position.x, _drag_anchor_position.z)]), "capped": true}
						drag_capped = drag_capped or bool(drag_walk.get("capped", false))
						if climb_reason.is_empty():
							climb_reason = str(drag_walk.get("blocked_reason", ""))
						if not (drag_walk["points"] as PackedVector2Array).is_empty():
							committed = drag_walk["points"]
							head = committed[committed.size() - 1]
				# Commit the (capped) head forward once it has advanced a sample step.
				if committed.is_empty():
					committed = PackedVector2Array([head])
				elif committed[committed.size() - 1].distance_to(head) >= MoveLedger.PATH_SAMPLE_MIN_M:
					committed.append(head)
				_drag_path_points = committed
				# Re-derive the shared delta so the anchor lands exactly at the (capped) head.
				delta_xz = Vector3(head.x - _drag_anchor_position.x, 0.0, head.y - _drag_anchor_position.z)

		# Move all selected objects by the same XZ delta (formation kept). Each model's
		# Y rests on the ground surface beneath its own base (table or a terrain prop),
		# lifted by drag_lift_height while dragging — so a unit climbs onto a container
		# per model and settles to the surface on drop. The dragged bodies are excluded
		# from the probe so a movable terrain prop never climbs onto its own floors.
		# Move only the registered movable objects (own/unowned) — _drag_start_positions was
		# populated own-only in _start_dragging, so another player's selected models stay put.
		var exclude_rids := _dragged_body_rids()
		for obj in _drag_start_positions:
			if is_instance_valid(obj):
				var obj_start = _drag_start_positions.get(obj, obj.global_position)
				var new_x: float = obj_start.x + delta_xz.x
				var new_z: float = obj_start.z + delta_xz.z
				var surface_y: float = _surface_y_under(Vector3(new_x, 0.0, new_z), exclude_rids, _drag_probe_top_y)
				obj.global_position = Vector3(new_x, surface_y + drag_lift_height, new_z)
				if obj is RegimentTray:
					CoreActivation.preview_block(get_parent(), obj, true)

		_held_unsent = true

		# (The net path was already built + capped above; `head` is the anchor's painted tip.)
		var current_anchor_pos = anchor.global_position
		var consumed_inches := 0.0
		var climb_in := 0.0
		var cap_in := 0.0
		var reason := ""
		var core_path := not core_answer.is_empty()
		if core_path:
			var used := float(core_answer.get("used", 0.0))
			var limit := float(core_answer.get("limit", 0.0))
			var climb := float(core_answer.get("climb", 0.0))
			var named := _drag_price_named_model(core_gu, core_answer)
			if named != null and _drag_start_positions.has(named.node):
				# This drag's own price and what it has left: the core's use and limit include the model's earlier walk.
				var prior := float(core_answer.get("prior_in", 0.0))
				consumed_inches = maxf(0.0, used - prior)
				climb_in = maxf(0.0, climb - float(core_answer.get("prior_climb_in", 0.0)))
				cap_in = maxf(0.0, limit - minf(prior, used))
				_movement_cap_meters = cap_in / METERS_TO_INCHES
				if _strict_cap_meters > 0.0:
					_strict_cap_meters = _movement_cap_meters
				if str(core_answer.get("why", "")) == "difficult":
					_drag_hit_difficult = true
			else:
				consumed_inches = used
				climb_in = climb
				cap_in = limit
			reason = _drag_price_reason(core_gu, core_answer)
			_drag_core_priced = true
			_drag_core_used = consumed_inches
		else:
			_drag_core_priced = false
			# CONSUMED inches = the net traveled ARC plus climbed height (GF p.11) — the movement-travel
			# measurement ("the band measures live"), and EXACTLY the cap once the brush is dry.
			# Falls back to the straight distance for a non-model drag (no path recorded).
			consumed_inches = _horizontal_distance(_drag_anchor_position, current_anchor_pos) * METERS_TO_INCHES
			if have_path and not _drag_path_points.is_empty():
				var walk: Dictionary = drag_walk if not drag_walk.is_empty() else _trim_drag_path(
						MoveLedger.with_final(_drag_path_points, head), 0.0, _drag_anchor_object, false)
				consumed_inches = float(walk.get("total_in", consumed_inches))
				climb_in = float(walk.get("climb_in", 0.0))
			# Free play shows the whole move. The recorded stroke stays local to this pickup.
			consumed_inches += _prior_readout_inches()
		_update_drag_line(_drag_anchor_position, current_anchor_pos, consumed_inches, climb_in)

		distance_changed.emit(consumed_inches, _drag_anchor_position, current_anchor_pos)

		# Report consumed vs the cap + the "dry" flag so the HUD shows
		# "X.X/Y.Y″" and a colour once the budget is spent.
		if core_path:
			movement_capped.emit(consumed_inches, cap_in, bool(core_answer.get("dry", false)), reason)
		elif _strict_cap_meters > 0.0 or _path_cap:
			cap_in = (_movement_cap_meters if _path_cap else _strict_cap_meters) * METERS_TO_INCHES
			cap_in += _prior_readout_inches()
			reason = climb_reason
			if _drag_hit_difficult:
				reason += ("; " if not reason.is_empty() else "") + "Difficult terrain: %.1f\" left" % maxf(0.0, _difficult_left() * METERS_TO_INCHES - consumed_inches + _prior_readout_inches())
			movement_capped.emit(consumed_inches, cap_in,
					drag_capped or consumed_inches >= cap_in - 0.05 or not climb_reason.is_empty(), reason)

		# The last pointer event may cross a placement limit, even between coherency updates.
		drag_preview.emit(_drag_anchor_object)

		# Throttled live update for coherency feedback while dragging
		_coherency_update_timer += get_process_delta_time()
		if _coherency_update_timer >= COHERENCY_UPDATE_INTERVAL:
			_coherency_update_timer = 0.0
			drag_updated.emit()
			# Repaint the live trail ribbons behind the dragged models (same throttle).
			if move_trails != null and have_path:
				move_trails.update_live(_drag_path_points, head)
			_show_landing_ghosts()


## The sparse polyline both the ruler and the release judge: append the final, then simplify the whole path.
func _drag_shared_path(committed: PackedVector2Array, final: Vector2) -> PackedVector2Array:
	return MoveLedger.simplify(MoveLedger.with_final(committed, final))


## The core-priced committed line already ends at the exact keep tip (and carries the fold's cuts); the release
## appends only the model's own resolved final (a push-out), never re-simplifying or guessing the tip.
func _drag_release_path(source: PackedVector2Array, offset: Vector2, final: Vector2) -> PackedVector2Array:
	if _drag_core_priced:
		return MoveLedger.with_final(MoveLedger.translated(source, offset), final)
	return _drag_shared_path(MoveLedger.translated(source, offset), final)


## The core door's ask for one drag of `gu`: selected chain models, the common stroke and the anchor pickup.
func _drag_price_spec(gu: GameUnit, path: PackedVector2Array) -> Dictionary:
	if gu == null:
		return {}
	var chain := CoreActivation.drag_models(gu)
	if chain.is_empty() or _drag_start_positions.is_empty():
		return {}
	var at := {}
	for i in chain.size():
		var model: ModelInstance = chain[i]
		if model != null and is_instance_valid(model.node):
			at[model.node] = i
	if at.is_empty():
		return {}
	var offsets: Array = []
	var models: Array = []
	for obj in _drag_start_positions:
		if not obj is Node3D or not at.has(obj):
			return {}
		var start: Vector3 = _drag_start_positions[obj]
		offsets.append(Vector2(start.x - _drag_anchor_position.x, start.z - _drag_anchor_position.z))
		models.append(int(at[obj]))
	var mode := int(_movement_cap)
	if mode not in [CoreActivation.CAP_ADVANCE, CoreActivation.CAP_RUSH, CoreActivation.CAP_CHARGE]:
		mode = CoreActivation.CAP_RUSH
	return {"mode": mode, "anchor": Vector2(_drag_anchor_position.x, _drag_anchor_position.z),
		"offsets": offsets, "models": models, "path": path}


## The chain model `answer` names (drag_models order: host own, then attached Heroes).
func _drag_price_named_model(gu: GameUnit, answer: Dictionary) -> ModelInstance:
	if gu == null:
		return null
	var model: Dictionary = answer.get("model", {})
	var uid := str(model.get("unit", ""))
	var index := int(model.get("index", -1))
	if uid.is_empty() or index < 0:
		return null
	for unit in [gu] + gu.get_attached_heroes():
		if unit is GameUnit and (unit as GameUnit).unit_id == uid:
			var alive: Array = (unit as GameUnit).get_alive_models()
			if index < alive.size():
				return alive[index] as ModelInstance
	return null


## The ruler's reason in the words of the named figure: Difficult names the inches left or the figure's earlier walk;
## a budget refusal is silent in the hand and names an outside figure's earlier walk.
func _drag_price_reason(gu: GameUnit, answer: Dictionary) -> String:
	var why := str(answer.get("why", ""))
	var model := _drag_price_named_model(gu, answer)
	var used := float(answer.get("used", 0.0))
	var limit := float(answer.get("reason_limit_in", answer.get("limit", 0.0)))
	var who := ""
	if model != null and model.unit is GameUnit:
		who = (model.unit as GameUnit).get_name()
	var in_hand := model != null and _drag_start_positions.has(model.node)
	if why == "over budget":
		if in_hand:
			return ""
		return "%s has already moved %.1f\", the limit is %.1f\"" % [who, used, limit]
	if why != "difficult":
		return str(answer.get("reason", ""))
	if in_hand:
		if used <= limit + CoreActivation.TRAIL_TOLERANCE_IN:
			return "Difficult terrain: %.1f\" left" % maxf(0.0, limit - used)
		return "Difficult terrain: %s would have moved %.1f\" in all, the limit is %.1f\"" % [who, used, limit]
	return "Difficult terrain: %s has already moved %.1f\", the limit is %.1f\"" % [who, used, limit]


## Ticket 12 (DRAG-BAND-DIFFICULT): the core's drop check decides for a unit whose activation is open on the core move
## path - its answer for the models where this frame's head (`b`, after `committed`) puts them, the same test that refuses
## the drop (any model, any drop of this move, the Difficult debuff). Every other drag asks the stateless core door with the
## unit's rules, the shifted legs and the terrain overlay: the same question without an open session.
func _drag_touches_difficult(committed: PackedVector2Array, a: Vector2, b: Vector2) -> bool:
	var main := get_node_or_null("/root/Main")
	var gu := _activation_unit_of(_cap_anchor_model_node())
	if main != null and main.has_method("core_drag_difficult"):
		var core := float(main.call("core_drag_difficult", gu, drag_paths(b, committed), _spent_in))
		if core >= 0.0:
			return _core_holds(core)
	if gu == null or terrain_overlay == null or not terrain_overlay.has_method("sight"):
		return false
	var legs := PackedFloat64Array()
	for obj in _drag_start_positions:
		if not is_instance_valid(obj):
			continue
		var radius := _trail_radius_for(obj)
		if radius <= 0.0:
			continue
		var start: Vector3 = _drag_start_positions[obj]
		var off := Vector2(start.x - _drag_anchor_position.x, start.z - _drag_anchor_position.z)
		legs.append_array(PackedFloat64Array([a.x + off.x, a.y + off.y, b.x + off.x, b.y + off.y, radius]))
	if legs.is_empty():
		return false
	var rules: Array = []
	rules.assign(AuraPicks.kept_rules(gu))
	return bool(CoreActivation.rules_core().drag_difficult(rules, legs,
		terrain_overlay.sight(), AiActRecorder.rules_epoch))

## Start measuring distance from a point on the table
func _start_measuring(screen_pos: Vector2) -> void:
	_hover_glow.set_target(null)
	var camera = get_viewport().get_camera_3d()
	if not camera:
		return

	var from = camera.project_ray_origin(screen_pos)
	var to = from + camera.project_ray_normal(screen_pos) * 100

	var space_state = get_world_3d().direct_space_state
	var query = PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 0xFFFFFFFF
	query.collide_with_bodies = true

	var result = space_state.intersect_ray(query)

	if result:
		_is_measuring = true
		# If hit an object, store reference and mark as snapped
		# The endpoint keeps its REAL height (NML-972): the ruler measures FLAT (G3 — the label is a
		# top-down distance), but the drawn line has to hang where the thing really is, or a measure
		# from a container roof draws through the box it is taken from.
		if result.collider.is_in_group("selectable"):
			_measure_start_object = result.collider
			_measure_start_position = result.collider.global_position
			_measure_start_snapped = true
		else:
			_measure_start_object = null
			_measure_start_position = result.position
			_measure_start_snapped = false

		# Create measurement line and label
		_create_measure_line()
		_measure_has_value = false  # nothing to pin until the first update draws a line


## Update measurement line while dragging
func _update_measurement(screen_pos: Vector2) -> void:
	if not _is_measuring:
		return

	var end_data = _get_measure_end_position(screen_pos)
	if end_data:
		var end_center: Vector3 = end_data["position"]
		_measure_end_snapped = end_data["snapped"]
		_measure_end_object = end_data["object"]

		# Calculate edge positions for snapped objects
		var start_pos = _measure_start_position
		var end_pos = end_center

		# If start snapped to object, calculate edge closest to end
		if _measure_start_snapped and _measure_start_object:
			start_pos = _get_edge_position(_measure_start_object, _measure_start_position, end_center)

		# If end snapped to object, calculate edge closest to start
		if _measure_end_snapped and _measure_end_object:
			end_pos = _get_edge_position(_measure_end_object, end_center, _measure_start_position)

		# Calculate HORIZONTAL distance only (XZ plane) - edge to edge
		var distance_m = _horizontal_distance(start_pos, end_pos)
		var distance_inches = distance_m * METERS_TO_INCHES

		# Update line and label
		var both_snapped = _measure_start_snapped and _measure_end_snapped
		_update_measure_line(start_pos, end_pos, distance_inches, both_snapped)

		distance_changed.emit(distance_inches, start_pos, end_pos)

		_update_front_arc_aid(start_pos, end_pos)


## Stop measuring and emit final result
func _stop_measuring(screen_pos: Vector2) -> void:
	if _is_measuring:
		var end_data = _get_measure_end_position(screen_pos)
		if end_data:
			var end_center: Vector3 = end_data["position"]
			var end_obj = end_data["object"]

			# Calculate edge positions
			var start_pos = _measure_start_position
			var end_pos = end_center

			if _measure_start_snapped and _measure_start_object:
				start_pos = _get_edge_position(_measure_start_object, _measure_start_position, end_center)

			if end_data["snapped"] and end_obj:
				end_pos = _get_edge_position(end_obj, end_center, _measure_start_position)

			# Calculate HORIZONTAL distance only - edge to edge
			var distance_m = _horizontal_distance(start_pos, end_pos)
			var distance_inches = distance_m * METERS_TO_INCHES
			measurement_finished.emit(distance_inches)

		# Clean up line and label
		if _measure_line:
			_measure_line.queue_free()
			_measure_line = null
		if _measure_label:
			_measure_label.queue_free()
			_measure_label = null
		if _measure_los_warning:
			_measure_los_warning.queue_free()
			_measure_los_warning = null
		if _measure_front_label:
			_measure_front_label.queue_free()
			_measure_front_label = null

	_is_measuring = false
	_measure_start_position = Vector3.ZERO
	_measure_start_snapped = false
	_measure_end_snapped = false
	_measure_start_object = null
	_measure_end_object = null


## Get measurement end position - snaps to objects if hit
## Returns Dictionary with "position", "snapped", and "object" keys, or null
func _get_measure_end_position(screen_pos: Vector2) -> Variant:
	var camera = get_viewport().get_camera_3d()
	if not camera:
		return null

	var from = camera.project_ray_origin(screen_pos)
	var to = from + camera.project_ray_normal(screen_pos) * 100

	# First check if we hit an object
	var space_state = get_world_3d().direct_space_state
	var query = PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 0xFFFFFFFF
	query.collide_with_bodies = true

	var result = space_state.intersect_ray(query)

	if result:
		# If hit a selectable object, snap to its base position
		if result.collider.is_in_group("selectable"):
			return {
				"position": result.collider.global_position,   # real height (NML-972), see _start_measuring
				"snapped": true,
				"object": result.collider
			}
		else:
			# Hit table or other surface - use that point
			return {
				"position": result.position,
				"snapped": false,
				"object": null
			}

	# Fallback: intersect with table plane
	var dir = camera.project_ray_normal(screen_pos)
	var table_plane = Plane(Vector3.UP, 0)
	var intersection = table_plane.intersects_ray(from, dir)
	if intersection:
		return {
			"position": Vector3(intersection.x, 0.02, intersection.z),
			"snapped": false,
			"object": null
		}

	return null


## Get edge distance from center in a specific direction for an object.
## For oval bases, calculates actual ellipse edge distance.
## dir_x, dir_z should be normalized direction components.
func _get_edge_distance_in_direction(obj: Node3D, dir_x: float, dir_z: float) -> float:
	if not obj.is_in_group("miniature"):
		if obj.is_in_group("dice"):
			return 0.008
		elif obj.is_in_group("terrain"):
			return 0.015
		return 0.016

	var game_unit = obj.get_meta("game_unit", null) as GameUnit
	if not game_unit or not game_unit.unit_properties:
		return MINIATURE_RADIUS

	var props := OPRArmyManager.model_base_props(game_unit.unit_properties, UnitUtils.get_model_instance(obj))
	if props.get("base_is_oval", false):
		# Oval base - calculate actual ellipse edge distance
		var width_mm = props.get("base_width_mm", 32)
		var depth_mm = props.get("base_depth_mm", 32)
		var a = (width_mm / 2.0) * 0.001  # Semi-axis X (width/2) in meters
		var b = (depth_mm / 2.0) * 0.001  # Semi-axis Z (depth/2) in meters

		# Distance to ellipse edge in direction (dir_x, dir_z):
		# r = (a * b) / sqrt(b² * dir_x² + a² * dir_z²)
		var denominator = sqrt(b * b * dir_x * dir_x + a * a * dir_z * dir_z)
		if denominator < 0.0001:
			return (a + b) / 2.0  # Fallback to average
		return (a * b) / denominator
	else:
		# Round base - simple radius
		var base_mm = props.get("base_size_round", 32)
		return (base_mm / 2.0) * 0.001


## Calculate edge position on object closest to target point
func _get_edge_position(obj: Node3D, obj_center: Vector3, target_pos: Vector3) -> Vector3:
	# Direction from object center to target (horizontal only)
	var dir = Vector3(target_pos.x - obj_center.x, 0, target_pos.z - obj_center.z)
	var dist = dir.length()

	if dist < 0.001:
		# Target is at center, pick arbitrary direction
		dir = Vector3(1, 0, 0)
	else:
		dir = dir.normalized()

	# Get edge distance in this direction (handles oval bases)
	var edge_dist = _get_edge_distance_in_direction(obj, dir.x, dir.z)

	# Edge point is center + direction * edge_distance, at the object's own height (NML-972)
	var edge_pos = Vector3(obj_center.x + dir.x * edge_dist, obj_center.y, obj_center.z + dir.z * edge_dist)
	return edge_pos


## Calculate horizontal distance (XZ plane only, ignoring Y)
func _horizontal_distance(from_pos: Vector3, to_pos: Vector3) -> float:
	var dx = to_pos.x - from_pos.x
	var dz = to_pos.z - from_pos.z
	return sqrt(dx * dx + dz * dz)


## Create a visual line and label for measurement
func _create_measure_line() -> void:
	if _measure_line:
		_measure_line.queue_free()
	if _measure_label:
		_measure_label.queue_free()

	# Create line mesh (render first, lower priority)
	_measure_line = MeshInstance3D.new()
	_measure_line.name = "MeasureLine"
	var material = StandardMaterial3D.new()
	material.albedo_color = Color.YELLOW
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true  # Always visible
	# Join the transparent queue with a high priority so the line draws OVER ground decals (blood/oil
	# stains): an opaque line is painted over by transparent stains regardless of no_depth_test, since
	# transparent always renders after opaque (issue #82).
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.render_priority = OVERLAY_UI_RENDER_PRIORITY
	_measure_line.material_override = material
	add_child(_measure_line)
	PhotoView.mark(_measure_line)

	# Create 3D label for distance display (~2cm text height)
	# Render after line to appear on top
	_measure_label = Label3D.new()
	_measure_label.name = "MeasureLabel"
	_measure_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED  # Align with line direction
	_measure_label.no_depth_test = true
	_measure_label.render_priority = OVERLAY_UI_LABEL_PRIORITY  # above the line + ground stains (issue #82)
	_measure_label.pixel_size = 0.001  # 1mm per pixel
	_measure_label.font_size = 24      # ~2.4cm text height
	_measure_label.outline_size = 8  # Thicker outline for better contrast
	_measure_label.modulate = Color.WHITE
	_measure_label.outline_modulate = Color.BLACK
	_measure_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_measure_label)
	PhotoView.mark(_measure_label)


## Update the measurement line mesh and label
func _update_measure_line(from_pos: Vector3, to_pos: Vector3, distance_inches: float, both_snapped: bool) -> void:
	if not _measure_line or not _measure_label:
		return

	# Calculate horizontal direction (XZ plane only)
	var direction = Vector3(to_pos.x - from_pos.x, 0, to_pos.z - from_pos.z)
	var length = direction.length()

	if length < 0.001:
		_measure_line.visible = false
		_measure_label.visible = false
		_measure_has_value = false
		return

	_measure_line.visible = true
	_measure_label.visible = true

	# NML-972: the line SPANS the two real heights (a measure from a container roof slopes down to
	# the ground) — only the LABEL stays the flat top-down distance, which is what the rules measure.
	var span = to_pos - from_pos
	var line_mesh = BoxMesh.new()
	line_mesh.size = Vector3(span.length(), 0.001, 0.002)  # Length along X, 1mm height, 2mm depth

	_measure_line.mesh = line_mesh

	# Position at midpoint, just above the line's own height
	var midpoint = (from_pos + to_pos) / 2
	midpoint.y += 0.005  # 0.5cm clear of the surface
	# Aim local +X along the span; a near-vertical line falls back to a forward reference axis.
	var axis_x = span.normalized()
	var reference = Vector3.UP if absf(axis_x.dot(Vector3.UP)) < 0.999 else Vector3.FORWARD
	var axis_z = axis_x.cross(reference).normalized()
	_measure_line.global_transform = Transform3D(Basis(axis_x, axis_z.cross(axis_x), axis_z), midpoint)

	# Update label position (at midpoint, above line)
	_measure_label.global_position = Vector3(midpoint.x, midpoint.y + 0.015, midpoint.z)
	_measure_label.text = "%.1f\"" % distance_inches

	# Rotate label to align with measurement line direction
	# Face along the line, tilted to be readable from above
	var label_angle = atan2(direction.x, direction.z)
	_measure_label.rotation = Vector3(-PI/2, label_angle, 0)  # Flat, facing up, aligned with line

	# Update line material color (green if both ends snapped, yellow otherwise)
	var line_color = Color.GREEN if both_snapped else Color.YELLOW

	# Check LOS along the path — the ONE volumetric truth (see _measure_los_blocked).
	var los_blocked: bool = _measure_los_blocked(from_pos, to_pos)
	if los_blocked:
		line_color = Color.RED  # Change line to red if LOS is blocked

	var mat = _measure_line.material_override as StandardMaterial3D
	if mat:
		mat.albedo_color = line_color

	# Show LOS blocking warning if blocked
	if los_blocked:
		if not _measure_los_warning:
			_measure_los_warning = Label3D.new()
			_measure_los_warning.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			_measure_los_warning.no_depth_test = true
			_measure_los_warning.render_priority = OVERLAY_UI_LABEL_PRIORITY  # above ground stains (issue #82)
			_measure_los_warning.font_size = 32
			add_child(_measure_los_warning)
			PhotoView.mark(_measure_los_warning)

		_measure_los_warning.visible = true
		_measure_los_warning.text = "🚫"  # Blocked symbol
		_measure_los_warning.modulate = Color.RED
		# Position slightly higher than other labels
		_measure_los_warning.global_position = Vector3(midpoint.x, midpoint.y + 0.075, midpoint.z)
	else:
		if _measure_los_warning:
			_measure_los_warning.visible = false

	# Label stays white with black outline for best readability
	_measure_label.modulate = Color.WHITE

	# Snapshot the live measurement so P (pin) can freeze exactly what is shown.
	_measure_last_from = from_pos
	_measure_last_to = to_pos
	_measure_last_distance = distance_inches
	_measure_last_blocked = los_blocked
	_measure_has_value = true


## The measure line's LOS verdict, factored out of the draw path so it is testable
## headless. ONE query: the core's sight the dice themselves ask (`NmlSight` over
## terrain_overlay.sight()), with every other model on the table as a blocker
## cylinder. NML-971/NML-972: both endpoints stand on the surface the core reports for
## their spot, so a measurement taken on a container roof looks OVER the box instead of
## painting red across it — the old flat walk compared Asgard height categories and could
## not use a height at all.
func _measure_los_blocked(from_pos: Vector3, to_pos: Vector3) -> bool:
	if not (terrain_overlay and terrain_overlay.has_method("sight")):
		return false
	var exclude := PackedInt64Array()
	for endpoint: Node3D in [_measure_start_object, _measure_end_object]:
		var endpoint_model := _object_model_instance(endpoint)
		if endpoint_model and endpoint_model.unit:
			exclude.append(endpoint_model.unit.get_instance_id())
	var view: Object = _measure_blockers()
	var to_model := _object_model_instance(_measure_end_object)
	return not bool(view.has_los(_measure_cylinder(from_pos, _measure_start_object, view),
		_measure_cylinder(to_pos, _measure_end_object, view),
		to_model != null and SoloController.is_aircraft(to_model.unit), exclude))


## One measured endpoint as a core sight cylinder `[x, y, z, r, h]`: it stands on the surface the core reports for its
## spot (`NmlSight.surface_y`) and has the core's shape for its base (`SoloController.sight_row` / `sight_height_m`,
## the gate's own). A plain table point counts as an infantry model on the standard base, with no width. An AIRCRAFT
## endpoint is the `to_aircraft` flag of the query (P6, GF p.13): a line measured TO one is clear, as the gate says.
func _measure_cylinder(pos: Vector3, obj: Node3D, view: Object) -> PackedFloat64Array:
	var model := _object_model_instance(obj)
	var y0 := float(view.surface_y(Vector2(pos.x, pos.z)))
	return PackedFloat64Array([pos.x, y0, pos.z, SoloController.model_base_radius_m(model) if model else 0.0,
		SoloController.sight_height_m(model)])


## The board's sight with every alive model on the table as a blocker (`NmlSight.with_blockers`) — the same shape the
## shooting gate builds (real standing height, per-unit key for the <1" gap closure, Aircraft transparent).
func _measure_blockers() -> Object:
	var rows := PackedFloat64Array()
	var keys := PackedInt64Array()
	var air := PackedByteArray()
	for node: Node in get_tree().get_nodes_in_group("miniature"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var model := _object_model_instance(node as Node3D)
		if model == null or not model.is_alive:
			continue  # custom minis without an OPR profile carry no base; dead ones are only hidden
		rows.append_array(SoloController.sight_row(model))
		keys.append(model.unit.get_instance_id() if model.unit else node.get_instance_id())
		air.append(1 if SoloController.is_aircraft(model.unit) else 0)
	return terrain_overlay.sight().with_blockers(rows, keys, air)


## The ModelInstance attached to a measured object (meta on the node or its
## parent), or null for table points / non-OPR objects.
func _object_model_instance(obj: Node3D) -> ModelInstance:
	if obj == null:
		return null
	for node in [obj, obj.get_parent()]:
		if node and node.has_meta("model_instance"):
			var model = node.get_meta("model_instance")
			if model is ModelInstance:
				return model
	return null


# ==============================================================================
# PERSISTENT SHARED RULERS (pinned measurements)
# ==============================================================================

## Pin the live measurement: drop a persistent ruler in the local player's colour and
## replicate it to all peers. Display-only — it shows distance/LoS, decides nothing.
func _pin_current_measurement() -> void:
	if not _measure_has_value or pinned_rulers == null:
		return
	var owner_peer := _local_owner_peer()
	var ruler_id := _next_ruler_id(owner_peer)
	pinned_rulers.add_ruler(ruler_id, owner_peer, _measure_last_from, _measure_last_to,
			_measure_last_distance, _measure_last_blocked)
	if _network_manager and _network_manager.has_method("broadcast_ruler_pin"):
		_network_manager.broadcast_ruler_pin(ruler_id, owner_peer, _measure_last_from,
				_measure_last_to, _measure_last_distance, _measure_last_blocked)


## Right-click on a pinned ruler removes it. Each player removes only their own; the host
## may remove anyone's. No ruler under the cursor → no-op (right-drag still moves the camera).
func _try_remove_ruler_at(screen_pos: Vector2) -> void:
	if pinned_rulers == null:
		return
	var table_pos := _get_table_position_at_screen(screen_pos)
	if table_pos == Vector3.INF:
		return
	var ruler_id: int = pinned_rulers.nearest_ruler_at(
			table_pos, RULER_REMOVE_RADIUS_M, _ruler_owner_filter())
	if ruler_id < 0:
		return
	pinned_rulers.remove_ruler(ruler_id)
	if _network_manager and _network_manager.has_method("broadcast_ruler_clear"):
		_network_manager.broadcast_ruler_clear(ruler_id)
	get_viewport().set_input_as_handled()


## Clear all of the local player's rulers (key K).
func _clear_my_rulers() -> void:
	if pinned_rulers == null:
		return
	var owner_peer := _local_owner_peer()
	pinned_rulers.clear_owner(owner_peer)
	if _network_manager and _network_manager.has_method("broadcast_ruler_clear_owner"):
		_network_manager.broadcast_ruler_clear_owner(owner_peer)


## Host clears EVERYONE's rulers (Shift+K). A non-host Shift+K just clears their own.
func _clear_all_rulers() -> void:
	if pinned_rulers == null:
		return
	if _is_networked() and not multiplayer.is_server():
		_clear_my_rulers()
		return
	pinned_rulers.clear_all()
	if _network_manager and _network_manager.has_method("broadcast_ruler_clear_all"):
		_network_manager.broadcast_ruler_clear_all()


## Local player's peer id (1 in solo play, where rulers use a neutral colour).
func _local_owner_peer() -> int:
	return multiplayer.get_unique_id() if _is_networked() else SOLO_OWNER_PEER


## In MP a non-host may only remove their own rulers; the host (and solo play) any.
func _ruler_owner_filter() -> int:
	if _is_networked() and not multiplayer.is_server():
		return _local_owner_peer()
	return -1


## Collision-free, owner-scoped ruler id so pins from different players never clash.
func _next_ruler_id(owner_peer: int) -> int:
	_ruler_id_counter += 1
	return owner_peer * 1000000 + _ruler_id_counter


func _is_networked() -> bool:
	return _network_manager != null and _network_manager.has_method("is_multiplayer_active") \
			and _network_manager.is_multiplayer_active()


## Every piece on the table by its network_id: what stands on the table itself, and the figures of each regiment block,
## which are children of their tray. A piece that is on its way out answers to nothing any more.
func pieces_by_number() -> Dictionary:
	var out := {}
	var pieces := get_children()
	for tray in pieces.filter(func(c: Node) -> bool: return c is RegimentTray):
		pieces.append_array(tray.get_children().filter(func(c: Node) -> bool: return c.has_meta(RegimentTray.MEMBER_META)))
	for piece in pieces:
		if piece is Node3D and piece.has_meta("network_id") and not piece.is_queued_for_deletion() \
				and not piece.get_parent().is_queued_for_deletion():
			out[int(piece.get_meta("network_id"))] = piece
	return out


## Find a spawned object by its network_id (unique: OPR uses slot*STRIDE + counter), a regiment's figure included. Used
## by the restore path to make a doubly-delivered model idempotent — spawn exactly once. Null if none matches.
func find_by_network_id(net_id: int) -> Node3D:
	return pieces_by_number().get(net_id) if net_id >= 0 else null


## Spawn a miniature at the given position
## If broadcast is true and multiplayer is active, syncs to other clients
func spawn_miniature(pos: Vector3, broadcast: bool = true, network_id: int = -1) -> Node3D:
	_object_counter += 1

	# Generate network ID if not provided
	var obj_network_id = network_id if network_id >= 0 else _object_counter

	var miniature = StaticBody3D.new()
	miniature.name = "Miniature_%d" % _object_counter
	miniature.set_meta("network_id", obj_network_id)
	miniature.add_to_group("selectable")
	miniature.add_to_group("miniature")

	var base_height = 0.003  # 3mm base thickness

	# Create base (circular)
	var base_mesh = CylinderMesh.new()
	base_mesh.top_radius = MINIATURE_RADIUS
	base_mesh.bottom_radius = MINIATURE_RADIUS
	base_mesh.height = base_height

	var base_instance = MeshInstance3D.new()
	base_instance.mesh = base_mesh
	base_instance.position.y = base_height / 2

	var base_material = StandardMaterial3D.new()
	base_material.albedo_color = Color(0.1, 0.1, 0.1)
	base_instance.material_override = base_material

	# Enable shadow casting for base
	base_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	miniature.add_child(base_instance)

	# Create simple model (cylinder as placeholder)
	var model_mesh = CylinderMesh.new()
	model_mesh.top_radius = MINIATURE_RADIUS * 0.4
	model_mesh.bottom_radius = MINIATURE_RADIUS * 0.6
	model_mesh.height = MINIATURE_HEIGHT

	var model_instance = MeshInstance3D.new()
	model_instance.mesh = model_mesh
	model_instance.position.y = MINIATURE_HEIGHT / 2 + base_height  # Above base

	var model_material = StandardMaterial3D.new()
	model_material.albedo_color = Color(randf(), randf(), randf())  # Random color
	model_instance.material_override = model_material
	miniature.add_child(model_instance)

	# Store material reference for selection highlight
	miniature.set_meta("model_material", model_material)
	miniature.set_meta("original_color", model_material.albedo_color)

	# Add collision
	var collision = CollisionShape3D.new()
	var shape = CylinderShape3D.new()
	shape.radius = MINIATURE_RADIUS
	shape.height = MINIATURE_HEIGHT + base_height
	collision.shape = shape
	collision.position.y = (MINIATURE_HEIGHT + base_height) / 2
	miniature.add_child(collision)

	# Set collision layers: miniatures on layer 2 so the placement raycast (ground-only)
	# rests them on terrain, never on each other.
	miniature.collision_layer = MINIATURE_COLLISION_LAYER
	miniature.collision_mask = GROUND_COLLISION_LAYER

	# Add selection methods
	miniature.set_script(preload("res://scripts/selectable_object.gd"))

	# IMPORTANT: Add to tree BEFORE setting global_position
	add_child(miniature)
	miniature.global_position = pos

	# Broadcast to other clients if in multiplayer
	if broadcast and _network_manager and _network_manager.is_multiplayer_active():
		_network_manager.broadcast_spawn("miniature", pos, obj_network_id)

	return miniature


## Spawn terrain piece at the given position
## If broadcast is true and multiplayer is active, syncs to other clients
func spawn_terrain(pos: Vector3, broadcast: bool = true, network_id: int = -1) -> StaticBody3D:
	if broadcast and guest_terrain_editor():
		return null
	_object_counter += 1

	# Generate network ID if not provided
	var obj_network_id = network_id if network_id >= 0 else _object_counter + 10000  # Offset to avoid conflicts

	var terrain = StaticBody3D.new()
	terrain.name = "Terrain_%d" % _object_counter
	terrain.set_meta("network_id", obj_network_id)
	terrain.add_to_group("selectable")
	terrain.add_to_group("terrain")

	# Random terrain type
	var terrain_types = ["rock", "building", "tree"]
	var terrain_type = terrain_types[randi() % terrain_types.size()]

	var mesh: Mesh
	var height: float

	match terrain_type:
		"rock":
			mesh = _create_rock_mesh()
			height = 0.25  # 25cm
		"building":
			mesh = _create_building_mesh()
			height = 0.6  # 60cm
		"tree":
			mesh = _create_tree_mesh()
			height = 0.6  # 60cm
		_:
			mesh = BoxMesh.new()
			height = 0.3  # 30cm

	var mesh_instance = MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.position.y = height / 2

	var material = StandardMaterial3D.new()
	match terrain_type:
		"rock":
			material.albedo_color = Color(0.4, 0.4, 0.4)
		"building":
			material.albedo_color = Color(0.6, 0.5, 0.4)
		"tree":
			material.albedo_color = Color(0.2, 0.5, 0.2)

	mesh_instance.material_override = material
	terrain.add_child(mesh_instance)

	terrain.set_meta("model_material", material)
	terrain.set_meta("original_color", material.albedo_color)

	# Add collision based on terrain type
	var collision = CollisionShape3D.new()
	var shape = BoxShape3D.new()
	match terrain_type:
		"rock":
			shape.size = Vector3(0.4, height, 0.35)
		"building":
			shape.size = Vector3(0.5, height, 0.5)
		"tree":
			shape.size = Vector3(0.3, height, 0.3)
		_:
			shape.size = Vector3(0.3, height, 0.3)
	collision.shape = shape
	collision.position.y = height / 2
	terrain.add_child(collision)

	terrain.set_script(preload("res://scripts/selectable_object.gd"))

	# IMPORTANT: Add to tree BEFORE setting global_position
	add_child(terrain)
	terrain.global_position = pos

	# Broadcast to other clients if in multiplayer
	if broadcast and _network_manager and _network_manager.is_multiplayer_active():
		_network_manager.broadcast_spawn("terrain", pos, obj_network_id)

	return terrain


## Network-ID offset for free-placed sandbox terrain (keeps ranges from colliding with the
## miniature/terrain/custom-model offsets above).
const SANDBOX_TERRAIN_NETWORK_OFFSET: int = 40000
## Footprint (inches) for a sandbox piece whose catalogue entry omits one.
const SANDBOX_DEFAULT_FOOTPRINT_INCHES: float = 3.0

## Grassland ruin catalogue. Ruins are built procedurally from the SAME mossy masonry wall
## panels as the competitive grid ruins (RuinsLibrary, already on R2) — no new GLB assets and
## no model-forge dependency. Keyed by prop_id -> {footprint, floors (storey heights, inches),
## label}.
const SANDBOX_RUINS: Dictionary = {
	"ruin_small_1f": {"footprint": Vector2(3, 3), "floors": [0.0], "label": "Ruin (small, 1 floor)"},
	"ruin_corner_wall": {"footprint": Vector2(2, 2), "floors": [0.0], "label": "Ruin corner wall"},
	"ruin_medium_1f": {"footprint": Vector2(6, 4), "floors": [0.0], "label": "Ruin (medium, 1 floor)"},
	"ruin_medium_2f": {"footprint": Vector2(6, 4), "floors": [0.0, 3.0], "label": "Ruin (medium, 2 floors)"},
	"ruin_large_2f": {"footprint": Vector2(9, 6), "floors": [0.0, 3.0], "label": "Ruin (large, 2 floors)"},
	"ruin_large_3f": {"footprint": Vector2(9, 6), "floors": [0.0, 3.0, 6.0], "label": "Ruin (large, 3 floors)"},
}

## Tree-group / hazard-cluster catalogue (the non-ruin sandbox pieces, which reuse existing
## tree/hazard art). Keyed by prop_id -> {kind, footprint, label}.
## Forests are OVAL pads (footprint = bounding box: long axis × widest point).
const SANDBOX_GROUPS: Dictionary = {
	"forest_small": {"kind": SandboxPropKind.FOREST, "footprint": Vector2(6, 4), "label": "Forest (small)"},
	"forest_large": {"kind": SandboxPropKind.FOREST, "footprint": Vector2(9, 6), "label": "Forest (large)"},
	# "minefield" is the internal key (kept for save compatibility); the label + actual props read as
	# generic dangerous terrain (per-biome props are chosen at build time). Oval footprint like the
	# small forest (6×4), not a 6×6 circle.
	"minefield": {"kind": SandboxPropKind.HAZARD_CLUSTER, "footprint": Vector2(6, 4), "label": "Dangerous Terrain"},
}

## Solid pieces: the grid Blocker's 6x3x2.5" profile placed freely (SandboxSolidProp, CONTAINER rules), offered on
## every biome's shelf under one unprefixed id (the look is plain stone). Keyed by prop_id -> {kind, footprint, label}.
const SANDBOX_SOLIDS: Dictionary = {
	"blocker_6x3": {"kind": SandboxPropKind.BLOCKER, "footprint": Vector2(6, 3), "label": "Building (6×3)"},
	"longhouse_6x3": {"kind": SandboxPropKind.BLOCKER, "footprint": Vector2(6, 3),
		"label": "Slab-roof storehouse (6×3)", "look": "house_b", "model": "solid_storehouse_b"},
	"outcrop_6x3": {"kind": SandboxPropKind.BLOCKER, "footprint": Vector2(6, 3),
		"label": "Heather outcrop (6×3)", "look": "rock_c", "model": "solid_outcrop_c"},
}

## Biome prefixes a sandbox FOREST or HAZARD field can carry, encoded INTO its prop_id (e.g.
## "desert_forest_small", "desert_minefield") so save + broadcast preserve the biome through the
## existing prop_id field — no new wire/save fields. Kept in sync with SandboxTerrainShelf.BIOMES.
## The mine props themselves stay procedural; only the oval pad floor crops the biome battlemap.
const SANDBOX_BIOME_PREFIXES: Array[String] = ["", "desert_", "tundra_", "volcanic_", "jungle_", "urban_"]
## Table biome (table.gd BIOMES) -> the sandbox prop_id prefix of a wood's trees and a ruin's wall panels.
const BIOME_PREFIX := {"temperate_grassland": "", "arid_desert": "desert_", "frozen_tundra": "tundra_",
	"volcanic_ash": "volcanic_", "alien_jungle": "jungle_", "urban_ruins": "urban_"}


## Shared ruin library for sandbox terrain, created on first use.
func _get_ruins_library() -> RuinsLibrary:
	if _ruins_library == null or not is_instance_valid(_ruins_library):
		_ruins_library = RuinsLibrary.new()
		_ruins_library.name = "SandboxRuinsLibrary"
		add_child(_ruins_library)
	return _ruins_library


## Shared tree library for sandbox forest clusters, created on first use.
func _get_trees_library() -> TreesLibrary:
	if _trees_library == null or not is_instance_valid(_trees_library):
		_trees_library = TreesLibrary.new()
		_trees_library.name = "SandboxTreesLibrary"
		add_child(_trees_library)
	return _trees_library


## Shared biome-battlemap library for sandbox forest floors, created on first use. A non-grassland
## forest crops a tile of its biome battlemap as the pad texture (shares the user:// cache the table
## already fills, so a battlemap fetched for the table is reused on disk).
func _get_biome_library() -> BiomeLibrary:
	if _biome_library == null or not is_instance_valid(_biome_library):
		_biome_library = BiomeLibrary.new()
		_biome_library.name = "SandboxBiomeLibrary"
		add_child(_biome_library)
	return _biome_library


## Shared hazard-model (GLB) resolver for sandbox dangerous-terrain clusters, created on first use.
## Resolves the per-biome hazard props (volcanic lava crater, jungle/alien carnivore plant) from R2,
## like the trees library does for forests; grassland/desert/tundra/urban keep procedural mines.
func _get_hazards_library() -> HazardsLibrary:
	if _hazards_library == null or not is_instance_valid(_hazards_library):
		_hazards_library = HazardsLibrary.new()
		_hazards_library.name = "SandboxHazardsLibrary"
		add_child(_hazards_library)
	return _hazards_library


## Spawn a free-placed casual-sandbox terrain piece at `pos`. RUIN kinds become a walkable
## multi-storey SandboxTerrainProp; FOREST/HAZARD_CLUSTER kinds become a TerrainGroupBase
## (several tree/mine visuals on one draggable base). Either way it is a first-class
## selectable object, so the existing drag/rotate/undo/multiplayer paths move it. Syncs to
## peers when `broadcast` and multiplayer is active.
func spawn_sandbox_terrain(prop_id: String, kind: int, pos: Vector3, broadcast: bool = true, network_id: int = -1, scatter_seed: int = -1) -> Node3D:
	if broadcast and guest_terrain_editor():
		return null
	# A kind this build does not know (a newer save or peer, a corrupt record) builds nothing: as a ruin it
	# would silently get a ruin's cover and area sight. The shelf, save load and MP spawn all handle null.
	if kind != SandboxPropKind.RUIN and kind != SandboxPropKind.FOREST and kind != SandboxPropKind.HAZARD_CLUSTER \
			and kind != SandboxPropKind.BLOCKER:
		print("[Terrain] unknown sandbox kind %d (prop '%s') skipped" % [kind, prop_id])
		return null
	# What a load or another player's table brings here is not told on, and passes.
	if broadcast and get_parent() != null and get_parent().has_method("copy_refuses") and get_parent().copy_refuses():
		return null
	_object_counter += 1
	var obj_network_id: int = network_id if network_id >= 0 else _object_counter + SANDBOX_TERRAIN_NETWORK_OFFSET

	var spawned: Node3D
	if kind == SandboxPropKind.FOREST or kind == SandboxPropKind.HAZARD_CLUSTER:
		spawned = _build_terrain_group(prop_id, kind, obj_network_id)
	elif kind == SandboxPropKind.BLOCKER:
		var spec: Dictionary = SANDBOX_SOLIDS.get(prop_id, SANDBOX_SOLIDS["blocker_6x3"])
		var solid := SandboxSolidProp.new()
		solid.name = "SandboxSolid_%d" % _object_counter
		solid.configure(prop_id, kind, spec["footprint"], spec.get("look", "plain"))
		solid.set_meta("network_id", obj_network_id)
		if spec.has("model"):
			apply_solid_model(solid, spec["model"])   # not awaited: the bundled look shows until the GLB is cached
		spawned = solid
	else:
		spawned = _build_sandbox_ruin(prop_id, kind, obj_network_id)

	# Add to tree BEFORE positioning (matches the other spawners).
	add_child(spawned)
	spawned.global_position = Vector3(pos.x, 0.0, pos.z)
	# Members/visuals are built after positioning so cached GLBs fit correctly.
	if spawned is SandboxTerrainProp:
		(spawned as SandboxTerrainProp).build_visual(_get_ruins_library())
	elif spawned is TerrainGroupBase:
		# New clusters and old saves use the synced ID. Copies carry the original layout.
		(spawned as TerrainGroupBase).build(scatter_seed if scatter_seed >= 0 else obj_network_id, _get_trees_library(), _get_biome_library(), _get_hazards_library())

	# Freshly placed terrain stays UNLOCKED so the player can drag it into position right away; it
	# only locks when the player manually locks it (select + L). No auto-lock tied to the shelf.

	if broadcast and _network_manager and _network_manager.is_multiplayer_active():
		_network_manager.broadcast_sandbox_terrain_spawn(prop_id, kind, spawned.global_position, obj_network_id)

	return spawned


## Enable/disable casual terrain editing. This now ONLY tracks the shelf state — locking is manual
## and per-piece (select + L): a freshly placed piece stays draggable until the player locks it, and
## a locked piece stays locked regardless of the shelf. (Was: ON unlocked every terrain piece, OFF
## locked them all — that auto-lock made a just-placed piece immovable the moment the shelf closed.)
func set_terrain_edit_mode(enabled: bool) -> void:
	_terrain_edit_mode = enabled


func is_terrain_edit_mode() -> bool:
	return _terrain_edit_mode


func _build_sandbox_ruin(prop_id: String, kind: int, obj_network_id: int) -> SandboxTerrainProp:
	var split := _split_sandbox_biome_prefix(prop_id)
	var biome_prefix: String = split[0]
	var base_id: String = split[1]
	var spec: Dictionary = SANDBOX_RUINS.get(base_id, {})
	var footprint: Vector2 = spec.get("footprint", Vector2(SANDBOX_DEFAULT_FOOTPRINT_INCHES, SANDBOX_DEFAULT_FOOTPRINT_INCHES))
	var floors: Array = spec.get("floors", [0.0])
	var prop := SandboxTerrainProp.new()
	prop.name = "SandboxTerrain_%d" % _object_counter
	# Keep the FULL (biome-prefixed) prop_id so save/meta round-trips the biome; the prefix selects
	# the themed RuinsLibrary wall panels (e.g. "desert_solid_a"), like a forest carries its biome.
	prop.configure(prop_id, kind, footprint, floors, biome_prefix)
	prop.set_meta("network_id", obj_network_id)
	return prop


## Detailed GLBs of the shelf solids (catalogue key "model"), delivered like the hazard models: SHA-checked R2
## download into the cache, parsed once, mipmaps rebuilt. Created on first use, one per ObjectManager.
var _solid_models: HazardsLibrary = null


func solid_models_library() -> HazardsLibrary:
	if _solid_models == null:
		_solid_models = HazardsLibrary.new()
		_solid_models.name = "SolidModelsLibrary"
		add_child(_solid_models)
	return _solid_models


## Swap a solid's bundled look for its detailed model once the GLB is cached and parses. Not in the manifest, download
## failed, corrupt file or the piece deleted meanwhile -> the bundled look stays. Visual only: the rules never change.
func apply_solid_model(solid: SandboxSolidProp, model: String) -> void:
	var lib := solid_models_library()
	if not lib.has_model(model) or not await lib.ensure_model(model):
		return
	var scene := lib.get_model_scene(model)
	if scene != null and is_instance_valid(solid):
		solid.use_model(scene.instantiate())


## Catalogue of placeable sandbox pieces for the shelf browser. EVERY biome lists the ruins +
## forest/hazard groups; a ruin's wall panels and a forest's trees/floor are themed from the biome
## prefix carried in each entry's prop_id. Each entry is {prop_id, kind, label}.
func sandbox_catalog(biome_prefix: String = "", system: String = "") -> Array:
	var entries: Array = []
	if system.is_empty():
		system = table_system()
	# The shelf offers what the table's game system offers (assets/terrain_systems.json); it never touches what already
	# stands on the table, in a save or from a peer (spawn_sandbox_terrain does not ask).
	var biome: Variant = BIOME_PREFIX.find_key(biome_prefix)
	if biome != null and not GameSystem.offers("biome", str(biome), system):
		return entries
	for id in SANDBOX_RUINS.keys():
		if not GameSystem.offers("ruin", id, system):
			continue
		var ruin: Dictionary = SANDBOX_RUINS[id]
		# A ruin carries its biome in the prop_id (e.g. "desert_ruin_small_1f"), like a forest, so
		# save/broadcast round-trip it via the existing prop_id field; the prefix themes its panels.
		entries.append({"prop_id": biome_prefix + id, "kind": SandboxPropKind.RUIN, "label": ruin.get("label", id)})
	for id in SANDBOX_GROUPS.keys():
		if not GameSystem.offers("group", id, system):
			continue
		var spec: Dictionary = SANDBOX_GROUPS[id]
		var kind: int = spec.get("kind", SandboxPropKind.FOREST)
		# Forests AND hazard fields carry their biome in the prop_id (e.g. "desert_forest_small",
		# "desert_minefield"), so their oval pad crops the biome battlemap like the table does, and
		# save/broadcast round-trip the biome via the existing prop_id field.
		var entry_id: String = (biome_prefix + id) if (kind == SandboxPropKind.FOREST or kind == SandboxPropKind.HAZARD_CLUSTER) else id
		entries.append({"prop_id": entry_id, "kind": kind, "label": spec.get("label", id)})
	for id in SANDBOX_SOLIDS.keys():
		if GameSystem.offers("solid", id, system):
			entries.append({"prop_id": id, "kind": SANDBOX_SOLIDS[id]["kind"], "label": SANDBOX_SOLIDS[id]["label"]})
	return entries


## The game system of the table these pieces stand on (Main._table_system); "" with no Main (tests, tools): no filter.
func table_system() -> String:
	var main := get_node_or_null("/root/Main") if is_inside_tree() else null
	return str(main.call("_table_system")) if main != null and main.has_method("_table_system") else ""


## Split a sandbox forest prop_id into [biome_prefix, base_id] — e.g. "desert_forest_small" ->
## ["desert_", "forest_small"]; an unprefixed id ("forest_small" / "minefield") -> ["", id].
func _split_sandbox_biome_prefix(prop_id: String) -> Array:
	for prefix in SANDBOX_BIOME_PREFIXES:
		if prefix != "" and prop_id.begins_with(prefix):
			return [prefix, prop_id.substr(prefix.length())]
	return ["", prop_id]


func _build_terrain_group(prop_id: String, kind: int, obj_network_id: int) -> TerrainGroupBase:
	var split := _split_sandbox_biome_prefix(prop_id)
	var biome_prefix: String = split[0]
	var base_id: String = split[1]
	var spec: Dictionary = SANDBOX_GROUPS.get(base_id, {})
	var footprint: Vector2 = spec.get("footprint", Vector2(SANDBOX_DEFAULT_FOOTPRINT_INCHES, SANDBOX_DEFAULT_FOOTPRINT_INCHES))
	var base := TerrainGroupBase.new()
	base.name = "SandboxTerrainGroup_%d" % _object_counter
	# Keep the FULL (biome-prefixed) prop_id on the base so save/meta round-trips the biome.
	base.configure(prop_id, kind, footprint, biome_prefix)
	var system := table_system()
	base.table_setting = GameSystem.setting(system) if not system.is_empty() else ""
	base.set_meta("network_id", obj_network_id)
	return base


## Load and spawn a custom 3D model from GLB/GLTF/STL file
func spawn_custom_model(file_path: String, pos: Vector3, _broadcast: bool = true) -> Node3D:
	_object_counter += 1
	var obj_network_id = _object_counter + 20000  # Offset for custom models

	var model_scene: Node3D = null
	var extension = file_path.get_extension().to_lower()

	# Load based on file type (no base - we add our own below)
	match extension:
		"glb", "gltf":
			model_scene = _load_gltf_model(file_path, false)
		"stl":
			model_scene = _load_stl_model(file_path)
		"obj":
			model_scene = _load_obj_model(file_path, "", false)
		"fbx":
			# FBX cannot be loaded at runtime - Godot converts it during import
			push_warning("FBX files must be converted to GLB first. Use Blender or import into Godot project.")
			return null
		_:
			push_error("Unsupported model format: %s" % extension)
			return null

	if not model_scene:
		return null

	# Wrap in StaticBody3D for selection/collision
	var wrapper = StaticBody3D.new()
	wrapper.name = "CustomModel_%d" % _object_counter
	wrapper.set_meta("network_id", obj_network_id)
	wrapper.set_meta("model_path", file_path)
	wrapper.add_to_group("selectable")
	wrapper.add_to_group("custom_model")

	# Add the loaded model as child
	wrapper.add_child(model_scene)

	# Calculate bounding box for collision BEFORE adding base
	var aabb = _calculate_aabb(model_scene)
	var collision = CollisionShape3D.new()
	var shape = BoxShape3D.new()
	shape.size = aabb.size
	collision.shape = shape
	collision.position = aabb.position + aabb.size / 2
	wrapper.add_child(collision)

	# Scale to reasonable size (target ~5cm height for miniatures)
	var max_dim = max(aabb.size.x, max(aabb.size.y, aabb.size.z))
	var scale_factor = 1.0
	if max_dim > 0.001:
		var target_size = 0.05  # 5cm default target size
		scale_factor = target_size / max_dim
		model_scene.scale = Vector3(scale_factor, scale_factor, scale_factor)

	# Add 32mm base for custom models
	var base = _create_miniature_base()
	wrapper.add_child(base)

	# Position model so its bottom sits on top of base
	# The scaled AABB's lowest point (position.y) must be at base_height
	var base_height = 0.003  # 3mm base height
	var scaled_aabb_min_y = aabb.position.y * scale_factor
	model_scene.position.y = base_height - scaled_aabb_min_y

	# Update collision to include base + model
	var base_radius = 0.016  # 32mm diameter (16mm radius)
	var scaled_model_height = aabb.size.y * scale_factor
	var total_height = scaled_model_height + base_height
	shape.size = Vector3(base_radius * 2, total_height, base_radius * 2)
	collision.position = Vector3(0, total_height / 2, 0)

	# Enable shadows for model
	_enable_shadows_recursive(wrapper)

	wrapper.set_script(preload("res://scripts/selectable_object.gd"))

	# Add to scene
	add_child(wrapper)
	wrapper.global_position = pos

	return wrapper


## Load a GLB/GLTF model with optional 32mm base
func _load_gltf_model(file_path: String, add_base: bool = true) -> Node3D:
	var gltf_doc = GLTFDocument.new()
	var gltf_state = GLTFState.new()

	var error = gltf_doc.append_from_file(file_path, gltf_state)
	if error != OK:
		push_error("Failed to load GLTF: %s (error %d)" % [file_path, error])
		return null

	var model_scene = gltf_doc.generate_scene(gltf_state)
	if not model_scene:
		push_error("Failed to generate scene from GLTF: %s" % file_path)
		return null

	# If base not needed, return model as-is
	if not add_base:
		return model_scene

	# Wrap in Node3D with base
	var root = Node3D.new()
	root.name = "GLTF_Model"

	# Add wargaming base
	var base = _create_miniature_base()
	root.add_child(base)

	# Calculate model bounds to position it on top of base
	var aabb = _calculate_aabb(model_scene)
	var base_top = 0.003  # 3mm base height

	# Position model so its bottom sits on top of base
	model_scene.position.y = base_top - aabb.position.y

	root.add_child(model_scene)

	# Enable shadow casting for all meshes
	_enable_shadows_recursive(root)

	return root


## Load an STL model (binary or ASCII) with automatic base
func _load_stl_model(file_path: String) -> Node3D:
	var file = FileAccess.open(file_path, FileAccess.READ)
	if not file:
		push_error("Failed to open STL file: %s" % file_path)
		return null

	var mesh: ArrayMesh = null

	# Check if binary or ASCII STL
	var header = file.get_buffer(80)
	var header_str = header.get_string_from_ascii()

	# Reset to start
	file.seek(0)

	if header_str.begins_with("solid") and not _is_binary_stl(file):
		mesh = _parse_ascii_stl(file)
	else:
		mesh = _parse_binary_stl(file)

	file.close()

	if not mesh:
		push_error("Failed to parse STL: %s" % file_path)
		return null

	# Create mesh instance with default material
	var mesh_instance = MeshInstance3D.new()
	mesh_instance.mesh = mesh

	var material = StandardMaterial3D.new()
	material.albedo_color = Color(0.7, 0.7, 0.7)  # Default gray
	material.roughness = 0.5
	material.metallic = 0.0
	mesh_instance.material_override = material

	# Return mesh instance directly (base will be added by spawn_custom_model)
	# Enable shadow casting
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	return mesh_instance


## Create a standard wargaming base (32mm diameter)
func _create_miniature_base() -> MeshInstance3D:
	var base_radius = 0.016  # 16mm radius = 32mm diameter base
	var base_height = 0.003  # 3mm height

	var base_mesh = CylinderMesh.new()
	base_mesh.top_radius = base_radius
	base_mesh.bottom_radius = base_radius
	base_mesh.height = base_height

	var base_instance = MeshInstance3D.new()
	base_instance.mesh = base_mesh
	base_instance.name = "Base"

	# Position base so top is at y=0 (model sits on top)
	base_instance.position.y = base_height / 2

	# Black material for base
	var base_material = StandardMaterial3D.new()
	base_material.albedo_color = Color(0.1, 0.1, 0.1)  # Dark black
	base_material.roughness = 0.8
	base_instance.material_override = base_material

	# IMPORTANT: Enable shadow casting for the base!
	base_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	return base_instance


## Check if STL is binary (some ASCII files start with "solid" but are binary)
func _is_binary_stl(file: FileAccess) -> bool:
	# Binary STL: 80 byte header + 4 byte triangle count
	# Check if file size matches expected binary size
	var file_size = file.get_length()
	file.seek(80)
	var tri_count = file.get_32()
	file.seek(0)

	# Binary: 80 + 4 + (50 * tri_count)
	var expected_size = 84 + (50 * tri_count)
	return abs(file_size - expected_size) < 10  # Allow small tolerance


## Parse binary STL file
func _parse_binary_stl(file: FileAccess) -> ArrayMesh:
	# Skip 80 byte header
	file.seek(80)

	var tri_count = file.get_32()
	if tri_count == 0 or tri_count > 10000000:  # Sanity check
		push_error("Invalid triangle count in STL: %d" % tri_count)
		return null

	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()

	vertices.resize(tri_count * 3)
	normals.resize(tri_count * 3)

	for i in range(tri_count):
		# Read normal (3 floats)
		var nx = file.get_float()
		var ny = file.get_float()
		var nz = file.get_float()
		var normal = Vector3(nx, ny, nz)

		# Read 3 vertices
		for v in range(3):
			var x = file.get_float()
			var y = file.get_float()
			var z = file.get_float()
			vertices[i * 3 + v] = Vector3(x, y, z)
			normals[i * 3 + v] = normal

		# Skip attribute byte count (2 bytes)
		file.get_16()

	# Create mesh
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals

	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	return mesh


## Parse ASCII STL file
func _parse_ascii_stl(file: FileAccess) -> ArrayMesh:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var current_normal = Vector3.UP

	var content = file.get_as_text()
	var lines = content.split("\n")

	for line in lines:
		line = line.strip_edges().to_lower()

		if line.begins_with("facet normal"):
			var parts = line.split(" ")
			if parts.size() >= 5:
				current_normal = Vector3(
					float(parts[2]),
					float(parts[3]),
					float(parts[4])
				)

		elif line.begins_with("vertex"):
			var parts = line.split(" ")
			if parts.size() >= 4:
				var vertex = Vector3(
					float(parts[1]),
					float(parts[2]),
					float(parts[3])
				)
				vertices.append(vertex)
				normals.append(current_normal)

	if vertices.size() == 0:
		return null

	# Create mesh
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals

	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	return mesh


## Load an OBJ model (Wavefront format) with optional texture support
## texture_path: Optional path to a texture file (PNG, JPG, etc.)
## add_base: If true, adds a 32mm wargaming base under the model
func _load_obj_model(file_path: String, texture_path: String = "", add_base: bool = true) -> Node3D:
	var file = FileAccess.open(file_path, FileAccess.READ)
	if not file:
		push_error("Failed to open OBJ file: %s" % file_path)
		return null

	var vertices: Array[Vector3] = []
	var normals: Array[Vector3] = []
	var uvs: Array[Vector2] = []  # Texture coordinates
	var mesh_vertices = PackedVector3Array()
	var mesh_normals = PackedVector3Array()
	var mesh_uvs = PackedVector2Array()  # UV array for mesh

	var content = file.get_as_text()
	file.close()

	var lines = content.split("\n")

	for line in lines:
		line = line.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue

		var parts = line.split(" ", false)  # Split by space, skip empty
		if parts.size() < 2:
			continue

		match parts[0]:
			"v":  # Vertex position
				if parts.size() >= 4:
					vertices.append(Vector3(
						float(parts[1]),
						float(parts[2]),
						float(parts[3])
					))
			"vt":  # Texture coordinate (UV)
				if parts.size() >= 3:
					uvs.append(Vector2(
						float(parts[1]),
						1.0 - float(parts[2])  # Flip V coordinate (OBJ uses bottom-left origin)
					))
			"vn":  # Vertex normal
				if parts.size() >= 4:
					normals.append(Vector3(
						float(parts[1]),
						float(parts[2]),
						float(parts[3])
					))
			"f":  # Face
				var face_verts: Array[int] = []
				var face_uvs: Array[int] = []
				var face_normals: Array[int] = []

				for i in range(1, parts.size()):
					var indices = parts[i].split("/")
					# OBJ indices are 1-based
					var v_idx = int(indices[0]) - 1
					face_verts.append(v_idx)

					# UV index (v/vt/vn format)
					if indices.size() >= 2 and not indices[1].is_empty():
						var uv_idx = int(indices[1]) - 1
						face_uvs.append(uv_idx)
					else:
						face_uvs.append(-1)

					# Normal index (v/vt/vn format)
					if indices.size() >= 3 and not indices[2].is_empty():
						var n_idx = int(indices[2]) - 1
						face_normals.append(n_idx)
					else:
						face_normals.append(-1)

				# Triangulate face (fan triangulation)
				for i in range(1, face_verts.size() - 1):
					var tri_indices = [0, i, i + 1]
					for ti in tri_indices:
						var v_idx = face_verts[ti]
						if v_idx >= 0 and v_idx < vertices.size():
							mesh_vertices.append(vertices[v_idx])

							# Use UV if available
							var uv_idx = face_uvs[ti] if ti < face_uvs.size() else -1
							if uv_idx >= 0 and uv_idx < uvs.size():
								mesh_uvs.append(uvs[uv_idx])
							else:
								mesh_uvs.append(Vector2.ZERO)

							# Use normal if available
							var n_idx = face_normals[ti] if ti < face_normals.size() else -1
							if n_idx >= 0 and n_idx < normals.size():
								mesh_normals.append(normals[n_idx])
							else:
								mesh_normals.append(Vector3.UP)

	if mesh_vertices.size() == 0:
		push_error("No geometry found in OBJ: %s" % file_path)
		return null

	# Check if we have valid normals from the OBJ file
	# The shader handles backface lighting, so we just need normals to exist
	var has_valid_normals = false
	for i in range(mesh_normals.size()):
		if mesh_normals[i].length_squared() > 0.0001:
			has_valid_normals = true
			break

	if not has_valid_normals:
		# No valid normals in file, calculate from geometry
		mesh_normals = _calculate_smooth_normals(mesh_vertices)

	# Create mesh
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = mesh_vertices
	arrays[Mesh.ARRAY_NORMAL] = mesh_normals
	if mesh_uvs.size() == mesh_vertices.size():
		arrays[Mesh.ARRAY_TEX_UV] = mesh_uvs

	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	# Create mesh instance
	var mesh_instance = MeshInstance3D.new()
	mesh_instance.mesh = mesh

	# Create shader material with two-sided lighting
	# This flips normals for backfaces so both sides are lit correctly
	# (TTS/Unity does this automatically, Godot requires a shader)
	var shader = Shader.new()
	shader.code = """
shader_type spatial;
render_mode cull_disabled;

uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap;
uniform bool use_texture = false;
uniform float roughness : hint_range(0.0, 1.0) = 0.9;

void fragment() {
	// Ensure normal always faces the camera for proper lighting
	// VIEW points FROM camera TO fragment in Godot
	// So if dot(NORMAL, VIEW) > 0, they point same direction = normal faces away
	// In that case, flip the normal to face the camera
	if (dot(NORMAL, VIEW) > 0.0) {
		NORMAL = -NORMAL;
	}

	if (use_texture) {
		ALBEDO = texture(albedo_texture, UV).rgb * albedo_color.rgb;
	} else {
		ALBEDO = albedo_color.rgb;
	}
	ROUGHNESS = roughness;
}
"""

	var material = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("albedo_color", Color(0.7, 0.7, 0.7))
	material.set_shader_parameter("roughness", 0.9)
	material.set_shader_parameter("use_texture", false)

	# Load texture if provided
	if not texture_path.is_empty():
		var texture = _load_texture(texture_path)
		if texture:
			material.set_shader_parameter("albedo_texture", texture)
			material.set_shader_parameter("albedo_color", Color.WHITE)
			material.set_shader_parameter("use_texture", true)

	mesh_instance.material_override = material

	# Wrap in Node3D
	var root = Node3D.new()
	root.name = "OBJ_Model"

	if add_base:
		# Add wargaming base
		var base = _create_miniature_base()
		root.add_child(base)

		# Position mesh on top of base
		var mesh_aabb = mesh.get_aabb()
		var base_top = 0.003
		mesh_instance.position.y = base_top - mesh_aabb.position.y
	else:
		# No base - just use mesh as-is
		mesh_instance.position.y = 0

	root.add_child(mesh_instance)

	# Enable shadow casting for all meshes
	_enable_shadows_recursive(root)

	return root


## Load a texture from file path (supports PNG, JPG, WEBP)
## Detects format from file content (magic bytes), not extension
func _load_texture(texture_path: String) -> ImageTexture:
	if not FileAccess.file_exists(texture_path):
		push_warning("Texture file not found: %s" % texture_path)
		return null

	# Read file content
	var file = FileAccess.open(texture_path, FileAccess.READ)
	if not file:
		push_warning("Failed to open texture file: %s" % texture_path)
		return null

	var buffer = file.get_buffer(file.get_length())
	file.close()

	if buffer.size() < 12:
		push_warning("Texture file too small: %s" % texture_path)
		return null

	# Detect format from magic bytes (file signature)
	var image = Image.new()
	var error: Error = ERR_FILE_UNRECOGNIZED

	# PNG: 89 50 4E 47 0D 0A 1A 0A (first 8 bytes)
	if buffer[0] == 0x89 and buffer[1] == 0x50 and buffer[2] == 0x4E and buffer[3] == 0x47:
		error = image.load_png_from_buffer(buffer)
	# JPEG: FF D8 FF (first 3 bytes)
	elif buffer[0] == 0xFF and buffer[1] == 0xD8 and buffer[2] == 0xFF:
		error = image.load_jpg_from_buffer(buffer)
	# WebP: RIFF....WEBP (bytes 0-3 = RIFF, bytes 8-11 = WEBP)
	elif buffer[0] == 0x52 and buffer[1] == 0x49 and buffer[2] == 0x46 and buffer[3] == 0x46:
		if buffer.size() >= 12 and buffer[8] == 0x57 and buffer[9] == 0x45 and buffer[10] == 0x42 and buffer[11] == 0x50:
			error = image.load_webp_from_buffer(buffer)
	# BMP: 42 4D (BM)
	elif buffer[0] == 0x42 and buffer[1] == 0x4D:
		error = image.load_bmp_from_buffer(buffer)
	# TGA: Try as fallback (no reliable magic bytes)
	else:
		# Try TGA as last resort
		error = image.load_tga_from_buffer(buffer)

	if error != OK:
		# Log the magic bytes for debugging
		var magic = "%02X %02X %02X %02X" % [buffer[0], buffer[1], buffer[2], buffer[3]]
		push_warning("Failed to load texture: %s (error %d, magic: %s)" % [texture_path, error, magic])
		return null

	# Generate mipmaps for better rendering at distance
	image.generate_mipmaps()

	var texture = ImageTexture.create_from_image(image)
	return texture


## Enable shadow casting for all MeshInstance3D nodes recursively
func _enable_shadows_recursive(node: Node) -> void:
	if node is MeshInstance3D:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	for child in node.get_children():
		_enable_shadows_recursive(child)


## Calculate smooth normals for a mesh (vertex normals averaged from face normals)
## Uses centroid-based detection to ensure normals point outward
func _calculate_smooth_normals(vertices: PackedVector3Array) -> PackedVector3Array:
	var normals = PackedVector3Array()
	normals.resize(vertices.size())

	# Initialize all normals to zero
	for i in range(normals.size()):
		normals[i] = Vector3.ZERO

	@warning_ignore("integer_division")
	var tri_count = vertices.size() / 3

	if tri_count == 0:
		return normals

	# Calculate mesh centroid (average of all vertices)
	var centroid = Vector3.ZERO
	for i in range(vertices.size()):
		centroid += vertices[i]
	centroid /= vertices.size()

	# Calculate face normals, ensuring they point outward from centroid
	var flipped_count = 0

	for i in range(tri_count):
		var idx0 = i * 3
		var idx1 = i * 3 + 1
		var idx2 = i * 3 + 2

		var v0 = vertices[idx0]
		var v1 = vertices[idx1]
		var v2 = vertices[idx2]

		# Calculate face center
		var face_center = (v0 + v1 + v2) / 3.0

		# Calculate face normal using cross product
		var edge1 = v1 - v0
		var edge2 = v2 - v0
		var face_normal = edge1.cross(edge2).normalized()

		# Check if normal points outward (away from centroid)
		# The vector from centroid to face center should align with normal
		var outward_dir = (face_center - centroid).normalized()
		if face_normal.dot(outward_dir) < 0:
			# Normal is pointing inward, flip it
			face_normal = -face_normal
			flipped_count += 1

		# Add face normal to all three vertices of this triangle
		normals[idx0] += face_normal
		normals[idx1] += face_normal
		normals[idx2] += face_normal

	# Normalize all vertex normals
	for i in range(normals.size()):
		if normals[i].length_squared() > 0.0001:
			normals[i] = normals[i].normalized()
		else:
			normals[i] = Vector3.UP  # Fallback for degenerate cases

	return normals


## Calculate AABB for a node and all its children
func _calculate_aabb(node: Node3D) -> AABB:
	var aabb = AABB()
	var found_mesh = false

	for child in node.get_children():
		if child is MeshInstance3D:
			# Get local AABB and transform by child's position/scale
			var mesh_aabb = child.get_aabb()
			# Apply child's transform to the AABB
			var transformed_aabb = AABB(
				mesh_aabb.position * child.scale + child.position,
				mesh_aabb.size * child.scale
			)
			if not found_mesh:
				aabb = transformed_aabb
				found_mesh = true
			else:
				aabb = aabb.merge(transformed_aabb)

		if child is Node3D:
			var child_aabb = _calculate_aabb(child)
			if child_aabb.size.length() > 0:
				# Transform child AABB by child's position/scale
				var transformed_aabb = AABB(
					child_aabb.position * child.scale + child.position,
					child_aabb.size * child.scale
				)
				if not found_mesh:
					aabb = transformed_aabb
					found_mesh = true
				else:
					aabb = aabb.merge(transformed_aabb)

	# Default if nothing found
	if not found_mesh:
		aabb = AABB(Vector3(-0.025, 0, -0.025), Vector3(0.05, 0.05, 0.05))

	return aabb


func _create_rock_mesh() -> Mesh:
	var mesh = BoxMesh.new()
	mesh.size = Vector3(0.4, 0.25, 0.35)  # Rock dimensions
	return mesh


func _create_building_mesh() -> Mesh:
	var mesh = BoxMesh.new()
	mesh.size = Vector3(0.5, 0.6, 0.5)  # Building dimensions
	return mesh


func _create_tree_mesh() -> Mesh:
	var mesh = CylinderMesh.new()
	mesh.top_radius = 0.2  # Tree crown radius
	mesh.bottom_radius = 0.08  # Tree trunk radius
	mesh.height = 0.6  # Tree height
	return mesh


## Clear all objects from the table
## If broadcast is true and multiplayer is active, syncs to other clients
func clear_all_objects(broadcast: bool = true) -> void:
	put_down(true)
	pending_imports.clear()
	# Broadcast to other clients if in multiplayer (before clearing locally)
	if broadcast and _network_manager and _network_manager.is_multiplayer_active():
		_network_manager.broadcast_clear()

	for child in get_children():
		if child is SandboxPlacementGhost:
			child.cancel()
			continue
		child.queue_free()

	_selected_objects.clear()
	_clipboard.clear()
	_remote_preview_starts.clear()
	_object_counter = 0
	_unit_row_gap_steps.clear()
	_last_row_arrange_key = ""
	_last_row_arrange_rows = 0

	# Clear OPR army state and unit boundary outlines too. The boundary
	# visualizer renders from OPRArmyManager.game_units, which is otherwise never
	# cleared - without this, a cleared (or reloaded) table keeps stale unit
	# outlines lingering on the surface.
	var army_manager = get_node_or_null("../OPRArmyManager")
	if army_manager and army_manager.has_method("clear_all"):
		army_manager.clear_all()
	var boundary_visualizer = get_node_or_null("../UnitBoundaryVisualizer")
	if boundary_visualizer and boundary_visualizer.has_method("clear_all"):
		boundary_visualizer.clear_all()

	# An emptied table has no moves to prove — the painted trails and active travel go with it
	# (single seam: covers the local button AND the remote clear).
	if move_trails != null:
		move_trails.on_table_reset()


## Resets all units to their import positions and clears all markers/status
## Unlike clear_all_objects(), this preserves the models
func sort_table(broadcast: bool = true) -> void:
	put_down(true, true)   # a release after the sort would move nothing here and leave the last held place at the other tables
	restore_remote_previews()
	# Sort Table teleports every model back to its import spot — the trails no longer
	# describe any executed move, so they and the active travel clear (locally and via the synced re-run).
	if move_trails != null:
		move_trails.on_table_reset()

	# Get reference to OPR army manager via Main. Use the absolute path (matches
	# how this manager resolves its other siblings) instead of a recursive
	# find_child() string search.
	var main = get_node_or_null("/root/Main")
	if not main:
		push_error("Sort Table: Could not find Main node")
		return

	var army_manager = main.get("opr_army_manager")
	if not army_manager:
		push_error("Sort Table: No OPR Army Manager found")
		return

	# Get all game units
	var all_units: Array = []
	if army_manager.has_method("get_all_game_units"):
		all_units = army_manager.get_all_game_units()
	elif "game_units" in army_manager:
		all_units = army_manager.game_units.values()

	if all_units.is_empty():
		push_warning("Sort Table: No units to reset")
		return

	main._end_play_on_replaced_table(false, false, {}, true)
	# Reset status/wounds/markers/visibility, then animate the regiment blocks and the loose
	# models back to where the import put them, so the movement can be followed on the table.
	var resettable: Array = all_units.filter(func(u) -> bool: return u != null and u.has_method("reset_to_import_state"))
	for game_unit in resettable:
		army_manager.set_unit_embarked(game_unit, null, false)   # nobody is aboard at import
	for made: GameUnit in resettable.filter(func(u: GameUnit) -> bool: return u.made_by_a_rule()):
		resettable.erase(made)
		army_manager.retire_made_unit(made)
	for game_unit in resettable:
		game_unit.reset_to_import_state()
		for model: ModelInstance in game_unit.models:
			# a parked casualty comes back through the one door: its colour, its casualty slot and its stored spot
			if is_instance_valid(model.node) and model.node.has_meta("revive_transform"):
				army_manager.set_loose_model_dead(model.node, int(game_unit.unit_properties.get("player_id", 1)), false)
	main.solo_rehydrate_spell_state()   # no unit carries a spell any more
	if main.solo_controller != null:   # and the computer waits only for those that are still in reserve
		main.solo_controller.ambush_reserve = resettable.filter(func(u: GameUnit) -> bool:
			return main.solo_controller.ambush_reserve.has(u) and SoloController.unit_in_reserve(u))
	if main.unit_dock != null:
		main.unit_dock.rebuild()
	var in_blocks := {}
	for regiment: Regiment in army_manager.regiments.values():
		var host := regiment.game_unit as GameUnit
		if host == null or host.models.is_empty() or not is_instance_valid(regiment.tray):
			continue
		for member: GameUnit in [host] + host.get_attached_heroes():
			in_blocks[member.unit_id] = true
		_sort_block_home(army_manager, regiment)
	for game_unit in resettable:
		if not in_blocks.has(game_unit.unit_id):
			_animate_unit_to_import(game_unit)

	# Clear selection
	_deselect_all()

	# Update visual markers via radial menu controller
	var radial_controller = main.get("radial_menu_controller")
	if radial_controller:
		for game_unit in all_units:
			if radial_controller.has_method("take_discs_off"):
				radial_controller.take_discs_off(game_unit)
			if radial_controller.has_method("initialize_caster_marker_for_unit"):
				radial_controller.initialize_caster_marker_for_unit(game_unit)

	print("Sort Table: Reset %d units to import positions" % all_units.size())

	# Mirror the reset to remote peers (skipped when WE are applying a remote sort, to avoid an
	# echo loop). Each peer re-runs the same reset to its synced import_positions.
	if broadcast and _network_manager and _network_manager.is_multiplayer_active():
		_network_manager.broadcast_sort_table()


## A regiment goes home as one block (AoF: Regiments): its ranks closed again, a joined Hero back in its place, and the
## tray where it formed at import - the middle of the unit's import spots - facing as it did then.
func _sort_block_home(army_manager, regiment: Regiment) -> void:
	var models: Array = (regiment.game_unit as GameUnit).models
	var home := Vector3.ZERO
	for model in models:
		home += model.import_position
	home /= float(models.size())
	home.y = SORT_ANIM_RESTING_Y
	var tray := regiment.tray as RegimentTray
	# The window promises the state of the import: the width it was formed with, not the one B left.
	var width: int = army_manager.import_frontage(models.size())
	tray.frontage = width
	regiment.frontage = width
	(regiment.game_unit as GameUnit).unit_properties["frontage"] = width
	# Re-form at home: a Hero's spot can be a row in world metres, not one that turns with the tray.
	var was := tray.global_transform
	tray.rotation.y = 0.0
	tray.global_position = home
	army_manager.apply_regiment_wounds(regiment, 0, null, false)   # each table sorts for itself
	tray.global_transform = was
	_glide_home(tray, home, tray.rotation - Vector3(0.0, wrapf(tray.rotation.y, -PI, PI), 0.0), SORT_ANIM_DURATION)


## The glide of Sort Table is only a picture and gives way: it moves the piece only while that stands where the glide itself has put it last, and
## turns it only while it faces as the glide has left it. Whoever places it ends the glide, its end point included. The height does not count: a
## figure put down just before the sort is still being lowered.
func _glide_home(piece: Node3D, home: Vector3, facing: Vector3, duration: float) -> void:
	var id := piece.get_instance_id()
	if _glides.has(id):
		(_glides[id][1] as Tween).kill()   # a second sort goes on from here
	_remote_preview_starts.erase(int(piece.get_meta("network_id", -1)))   # out of the hand of another table too: it rests at home now
	var from := piece.global_position
	var from_facing := piece.rotation
	var own := [Vector2(from.x, from.z), piece.basis, 0.0]   # where it has put the piece, how it faces, how far it is
	var step := func(t: float) -> void:
		own[2] = t
		if own[0].is_equal_approx(Vector2(piece.global_position.x, piece.global_position.z)):
			piece.global_position = home if t >= 1.0 else from.lerp(home, t)
			own[0] = Vector2(piece.global_position.x, piece.global_position.z)
		if piece.basis.is_equal_approx(own[1]):
			piece.rotation = from_facing.lerp(facing, t)
			own[1] = piece.basis
	var glide := create_tween().bind_node(piece).set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_CUBIC)
	glide.tween_method(step, 0.0, 1.0, duration)
	glide.finished.connect(func() -> void: _glides.erase(id))
	_glides[id] = [piece, glide, step, own]


## Who takes a piece in hand, here or at another table, or removes it, finds it at the end of its glide: the drag measures from there, and there a
## casualty comes back.
func end_glide(piece: Node3D, walk := true) -> void:
	if walk:
		walks.finish(piece)
	if _glides.has(piece.get_instance_id()):
		(_glides[piece.get_instance_id()][1] as Tween).custom_step(2.0 * SORT_ANIM_DURATION)   # `finished` strikes it off


## An activation starts: everybody stands at home from now on, for what it measures and for the picture.
func end_glides() -> void:
	for row: Array in _glides.values():
		end_glide(row[0])


## Whether Sort Table also turns this piece: a block always, a loose figure only when its import gave it a facing.
func sort_turns(piece: Node3D) -> bool:
	var model := UnitUtils.get_model_instance(piece)
	return model == null or model.import_rotation != Vector3.ZERO


## Animates every model of a unit from its current spot back to its import
## position. Tweens are created in the same frame so all models start moving
## simultaneously; per-model duration jitter gives the swarm a busy look.
func _animate_unit_to_import(game_unit) -> void:
	for model in game_unit.models:
		var node: Node3D = model.node
		if not node or not is_instance_valid(node):
			continue

		var target: Vector3 = model.import_position
		target.y = SORT_ANIM_RESTING_Y

		var duration: float = SORT_ANIM_DURATION + randf_range(
			-SORT_ANIM_DURATION_JITTER, SORT_ANIM_DURATION_JITTER
		)

		_glide_home(node, target, model.import_rotation if sort_turns(node) else node.rotation, duration)


## ============================================================================
## Arrangement Functions (TTS-style formations)
## ============================================================================

## Get table position from screen position (for input handling)
## @param screen_pos: Screen coordinates to project
## @return: World position on table, or Vector3.INF if not intersecting
func _get_table_position_at_screen(screen_pos: Vector2) -> Vector3:
	var camera = get_viewport().get_camera_3d()
	if not camera:
		return Vector3.INF

	var from = camera.project_ray_origin(screen_pos)
	var dir = camera.project_ray_normal(screen_pos)

	# Intersect with table plane (y=0)
	var table_plane = Plane(Vector3.UP, 0)
	var intersection = table_plane.intersects_ray(from, dir)

	if intersection != null:   # the exact table centre is Vector3.ZERO, which reads as false
		return Vector3(intersection.x, 0, intersection.z)

	return Vector3.INF


## Get cursor position on the table from current mouse position
func get_cursor_table_position() -> Vector3:
	var camera = get_viewport().get_camera_3d()
	if not camera:
		return Vector3.ZERO

	var mouse_pos = get_viewport().get_mouse_position()
	var from = camera.project_ray_origin(mouse_pos)
	var dir = camera.project_ray_normal(mouse_pos)

	# Intersect with table plane (y=0)
	var table_plane = Plane(Vector3.UP, 0)
	var intersection = table_plane.intersects_ray(from, dir)

	if intersection:
		return Vector3(intersection.x, 0, intersection.z)

	return Vector3.ZERO


## Base footprint of an object as Vector2(x_extent, z_extent) in meters. Oval
## bases use their real width (X) and depth (Z); round bases use the diameter on
## both axes. (The keys base_width_mm/base_depth_mm/base_is_oval are the ones the
## OPR importer actually sets - see EquipmentDistributor.create_from_opr_unit.)
func _base_footprint(obj: Node3D) -> Vector2:
	var game_unit = UnitUtils.get_game_unit(obj)
	if game_unit and game_unit.unit_properties:
		var props := OPRArmyManager.model_base_props(game_unit.unit_properties, UnitUtils.get_model_instance(obj))
		if props.get("base_is_oval", false):
			return Vector2(float(props.get("base_width_mm", 32)), float(props.get("base_depth_mm", 32))) * 0.001
		var diameter := float(props.get("base_size_round", 32)) * 0.001
		return Vector2(diameter, diameter)
	return Vector2(0.032, 0.032)


## Per-axis arrangement spacing (center-to-center) as Vector2(x, z). Each axis is
## the largest base extent on that axis + a small gap (no overlap), capped so even
## the smallest base stays within ~1" of its neighbour on that axis (OPR coherency)
## - so a big joined-Hero base can't push the troops out of coherency, and oval
## bases get tight spacing on their short axis instead of their long one.
func _arrange_spacing(objects: Array) -> Vector2:
	var max_x := 0.0
	var min_x := INF
	var max_z := 0.0
	var min_z := INF
	for obj in objects:
		if not is_instance_valid(obj):
			continue
		var footprint := _base_footprint(obj)
		max_x = maxf(max_x, footprint.x)
		min_x = minf(min_x, footprint.x)
		# footprint.y holds the Z-axis (depth) extent.
		max_z = maxf(max_z, footprint.y)
		min_z = minf(min_z, footprint.y)

	if min_x == INF:
		return Vector2(0.04, 0.04)

	var edge_gap := 0.008  # 8mm constant gap between base edges
	return Vector2(
		minf(max_x + edge_gap, min_x + ARRANGE_COHERENCY_GAP),
		minf(max_z + edge_gap, min_z + ARRANGE_COHERENCY_GAP)
	)


## Returns the selected objects that are still live (not deleted/hidden), so
## arranging a unit after casualties leaves no gaps.
func _live_objects(objs: Array) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for obj in objs:
		if is_instance_valid(obj) and not obj.get_meta("deleted", false):
			result.append(obj)
	return result


## Stable per-unit key for remembered row spacing. Joined Heroes resolve to their host unit via
## SeparationChecker.effective_unit() so selecting host or host+hero shares one remembered gap.
func _arrange_unit_key(objects: Array[Node3D]) -> String:
	var units: Array[GameUnit] = []
	for obj in objects:
		var gu := SeparationChecker.effective_unit(UnitUtils.get_game_unit(obj))
		if gu != null and not (gu in units):
			units.append(gu)
	if units.size() == 1:
		var u := units[0]
		return "unit:%s" % (u.unit_id if not u.unit_id.is_empty() else str(u.get_instance_id()))
	var ids: Array[String] = []
	for obj in objects:
		ids.append(str(obj.get_instance_id()))
	ids.sort()
	return "sel:%s" % ",".join(ids)


## Authoritative BaseShape for row arrangement (round or rotated oval, incl. per-model Tough scale).
func _arrange_base_shape(obj: Node3D) -> SeparationChecker.BaseShape:
	var mi := UnitUtils.get_model_instance(obj)
	if mi != null:
		var s := SeparationChecker.shape_for_model(mi)
		if s != null:
			return s
	var fp := _base_footprint(obj)
	var c := Vector2(obj.global_position.x, obj.global_position.z)
	if absf(fp.x - fp.y) > 0.0001:
		return SeparationChecker.BaseShape.make_oval(c, obj.global_rotation.y, fp.x * 0.5, fp.y * 0.5)
	return SeparationChecker.BaseShape.make_round(c, fp.x * 0.5)


## Half-extent (metres) of `shape` along world +X/-X, matching SeparationChecker's directional support.
func _shape_half_x(shape: SeparationChecker.BaseShape) -> float:
	if shape.kind == SeparationChecker.BaseShape.Kind.ROUND:
		return shape.radius
	var local := Vector2(1.0, 0.0).rotated(-shape.yaw)
	if shape.kind == SeparationChecker.BaseShape.Kind.OVAL:
		var a := shape.semi_x
		var b := shape.semi_z
		var denom := sqrt(b * b * local.x * local.x + a * a * local.y * local.y)
		if denom < SeparationChecker.EPSILON_M:
			return (a + b) * 0.5
		return (a * b) / denom
	var lx := absf(local.x)
	var lz := absf(local.y)
	var tx := INF if lx < SeparationChecker.EPSILON_M else shape.semi_x / lx
	var tz := INF if lz < SeparationChecker.EPSILON_M else shape.semi_z / lz
	return minf(tx, tz)


## Target base-edge gap (metres) for a discrete 1/4" step index (0..ARRANGE_MAX_GAP_STEPS).
func _arrange_row_gap_m(step: int) -> float:
	var clamped := clampi(step, 0, ARRANGE_MAX_GAP_STEPS)
	var nominal := float(clamped) * ARRANGE_EDGE_GAP_STEP_M
	var max_m := float(ARRANGE_MAX_GAP_STEPS) * ARRANGE_EDGE_GAP_STEP_M
	return clampf(nominal, _ARRANGE_GAP_F32_MARGIN_M, max_m - _ARRANGE_GAP_F32_MARGIN_M)


## Minimum edge-to-edge gap (inches) between all models in `prev_indices` and `curr_indices`
## when every model in `curr_indices` is placed at `z_val`.
func _min_row_pair_gap_in(
	shapes: Array,
	prev_indices: Array[int],
	curr_indices: Array[int],
	pos_x: PackedFloat64Array,
	z_val: float
) -> float:
	for idx in curr_indices:
		(shapes[idx] as SeparationChecker.BaseShape).center = Vector2(pos_x[idx], z_val)
	var best := INF
	for a in prev_indices:
		var sa := shapes[a] as SeparationChecker.BaseShape
		for b in curr_indices:
			var sb := shapes[b] as SeparationChecker.BaseShape
			best = minf(best, SeparationChecker.edge_distance(sa, sb))
	return best


## Shared row-layout execution for 1-9 row keys and +/- spacing adjustments. Handles mixed round
## and rotated oval bases with exact edge gaps, zero overlap, 1" row-to-row coherency, and exact
## centroid preservation; retains #192 no-gain clamping, MP broadcast, and play-time move drops.
func _apply_row_arrangement(objects: Array[Node3D], num_rows: int, unit_key: String) -> void:
	# #192: remember the pre-reform positions — the no-gain clamp measures against them.
	land_held_turn()
	var before_reform: Array = []
	for obj in objects:
		finish_lowering(obj)
		before_reform.append(obj.global_position)

	var count := objects.size()
	var actual_rows := clampi(num_rows, 1, count)
	var cols := ceili(float(count) / float(actual_rows))

	var step: int = int(_unit_row_gap_steps.get(unit_key, ARRANGE_DEFAULT_GAP_STEPS))
	var target_gap_m := _arrange_row_gap_m(step)
	var target_gap_in := target_gap_m / SeparationChecker.INCHES_TO_METERS

	var shapes: Array = []
	var half_x := PackedFloat64Array()
	half_x.resize(count)
	for i in range(count):
		var s := _arrange_base_shape(objects[i])
		shapes.append(s)
		half_x[i] = _shape_half_x(s)

	# Partition into non-empty rows of up to `cols` models each.
	var rows_list: Array = []
	var idx := 0
	for _r in range(actual_rows):
		if idx >= count:
			break
		var row_indices: Array[int] = []
		for _c in range(cols):
			if idx >= count:
				break
			row_indices.append(idx)
			idx += 1
		rows_list.append(row_indices)

	var pos_x := PackedFloat64Array()
	var pos_z := PackedFloat64Array()
	pos_x.resize(count)
	pos_z.resize(count)

	# Place each row along +X (left base edges aligned at x = 0, exact edge gap between neighbours)
	# and place row r along +Z via bisection so min edge gap to all earlier rows == target_gap_in.
	var placed_indices: Array[int] = []
	var prev_row_z := 0.0
	for r in range(rows_list.size()):
		var row_indices: Array[int] = rows_list[r]
		var first_i := row_indices[0]
		pos_x[first_i] = half_x[first_i]
		for c in range(1, row_indices.size()):
			var prev_i := row_indices[c - 1]
			var curr_i := row_indices[c]
			pos_x[curr_i] = pos_x[prev_i] + half_x[prev_i] + target_gap_m + half_x[curr_i]

		var row_z := 0.0
		if r > 0:
			var max_prev_edge := 0.0
			for a in placed_indices:
				max_prev_edge = maxf(max_prev_edge, pos_z[a] + (shapes[a] as SeparationChecker.BaseShape).bounding_radius())
			var max_curr_rad := 0.0
			for b in row_indices:
				max_curr_rad = maxf(max_curr_rad, (shapes[b] as SeparationChecker.BaseShape).bounding_radius())
			var lo := prev_row_z
			var hi := max_prev_edge + target_gap_m + max_curr_rad + 0.01
			for _iter in range(24):
				var mid := (lo + hi) * 0.5
				if _min_row_pair_gap_in(shapes, placed_indices, row_indices, pos_x, mid) >= target_gap_in:
					hi = mid
				else:
					lo = mid
			row_z = hi
		for i in row_indices:
			pos_z[i] = row_z
			(shapes[i] as SeparationChecker.BaseShape).center = Vector2(pos_x[i], row_z)
			placed_indices.append(i)
		prev_row_z = row_z

	# Anchor on the unit's CURRENT centre so re-forming and +/- spacing breathe around it without drift.
	var centre := _selection_centroid(objects)
	var placed_sum_x := 0.0
	var placed_sum_z := 0.0
	for i in range(count):
		placed_sum_x += pos_x[i]
		placed_sum_z += pos_z[i]
	var placed_cx := placed_sum_x / float(count)
	var placed_cz := placed_sum_z / float(count)

	for i in range(count):
		var obj := objects[i]
		if is_instance_valid(obj):
			obj.global_position = Vector3(
				centre.x + (pos_x[i] - placed_cx),
				obj.global_position.y,
				centre.z + (pos_z[i] - placed_cz)
			)

	_last_row_arrange_key = unit_key
	_last_row_arrange_rows = actual_rows

	_reform_no_gain_clamp(objects, before_reform)
	broadcast_places(objects)
	_formation_drop(objects, before_reform)
	arrangement_applied.emit("rows")


## The pieces a formation key may set anew. One-core P3 step 65 (O14 (1b)): a unit that was not started is not re-formed. The drag's
## gate lets a unit off turn pass, for a drag goes back at its drop; a formation has no drop, so it is refused before anything moves.
func _formation_gate(objects: Array[Node3D]) -> Array[Node3D]:
	var free := _drag_gate(objects)
	var main := get_node_or_null("/root/Main")
	if free.size() < 2 or main == null or not main.has_method("hotseat_off_turn_drag"):
		return free
	var asked := {}
	for obj in free:
		var unit := _drag_unit_of(obj)
		if unit == null or asked.has(unit):
			continue
		asked[unit] = true
		if main.call("hotseat_off_turn_drag", unit):
			return []
	return free


## Arrange selected objects in N rows, centred on the unit's current centre (keys 1-9)
func arrange_selected_in_rows(num_rows: int) -> void:
	var objects: Array[Node3D] = _movable_selection()  # own-only in MP; all live in single-player
	if objects.size() < 2:
		return
	objects = _formation_gate(objects)
	if objects.size() < 2:
		return
	var unit_key := _arrange_unit_key(objects)
	_apply_row_arrangement(objects, num_rows, unit_key)


## Step the active row arrangement's base-edge gap (+/- after 1-9) by `step_delta` quarter-inches,
## clamped between 0" (base contact) and 1" (OPR coherency limit), remembered per unit until changed.
## Returns true when a row arrangement is active for the selection (even if already clamped at min/max).
func adjust_row_spacing(step_delta: int) -> bool:
	if step_delta == 0:
		return false
	var objects: Array[Node3D] = _movable_selection()
	if objects.size() < 2:
		return false
	var unit_key := _arrange_unit_key(objects)
	if unit_key.is_empty() or unit_key != _last_row_arrange_key or _last_row_arrange_rows <= 0:
		return false
	objects = _formation_gate(objects)
	if objects.size() < 2:
		return false
	var current_step: int = int(_unit_row_gap_steps.get(unit_key, ARRANGE_DEFAULT_GAP_STEPS))
	var next_step: int = clampi(current_step + step_delta, 0, ARRANGE_MAX_GAP_STEPS)
	if next_step == current_step:
		return true
	_unit_row_gap_steps[unit_key] = next_step
	_apply_row_arrangement(objects, _last_row_arrange_rows, unit_key)
	return true



## Arrange selected objects in an arrow/wedge, centred on the unit's current centre (Shift+A)
func arrange_selected_arrow() -> void:
	var objects: Array[Node3D] = _movable_selection()  # own-only in MP; all live in single-player
	if objects.size() < 2:
		return
	objects = _formation_gate(objects)
	if objects.size() < 2:
		return

	# #192: remember the pre-reform positions — the no-gain clamp measures against them.
	land_held_turn()
	var before_reform: Array = []
	for obj in objects:
		finish_lowering(obj)
		before_reform.append(obj.global_position)

	var count = objects.size()

	# Within-row spacing on X, capped for coherency (see arrange_selected_in_rows).
	var col_spacing := _arrange_spacing(objects).x
	# Triangular lattice: rows are offset by col_spacing/2, so a row height of
	# col_spacing*sqrt(3)/2 puts EVERY nearest neighbour (incl. the diagonal
	# apex->row links) at exactly col_spacing apart - the whole wedge stays coherent.
	var row_spacing := col_spacing * sqrt(3.0) / 2.0

	# Centre the wedge on the unit's CURRENT centre (not the cursor): count the rows the triangular
	# layout needs, then offset Z so the wedge is centred on the unit instead of growing away from it.
	var centre := _selection_centroid(objects)
	var total_rows := 0
	var capacity := 0
	while capacity < count:
		total_rows += 1
		capacity += total_rows
	var z_offset := (total_rows - 1) * row_spacing * 0.5

	# Arrow formation: 1 in front, then 2, then 3, etc.
	var row = 0
	var idx = 0
	var row_count = 1

	while idx < count:
		# Position objects in this row, centred on the unit centre X
		var row_start_x = centre.x - (row_count - 1) * col_spacing / 2

		for col in range(row_count):
			if idx >= count:
				break
			var obj = objects[idx]
			if is_instance_valid(obj):
				obj.global_position = Vector3(
					row_start_x + col * col_spacing,
					obj.global_position.y,
					centre.z - z_offset + row * row_spacing
				)
			idx += 1

		row += 1
		row_count += 1

	_last_row_arrange_key = ""
	_last_row_arrange_rows = 0
	_reform_no_gain_clamp(objects, before_reform)
	broadcast_places(objects)
	_formation_drop(objects, before_reform)
	arrangement_applied.emit("arrow")


## In solo and shared Automatic play a reform counts as movement. No model may end
## closer to its nearest enemy. Move it back along its path and log the count.
## Two players online see a warning. Manual play at one computer stays free.
func _reform_no_gain_clamp(objects: Array[Node3D], old_positions: Array) -> void:
	var main_node := get_node_or_null("/root/Main")
	if main_node == null or objects.is_empty() or old_positions.size() != objects.size():
		return
	var mp_running: bool = _network_manager != null and _network_manager.is_multiplayer_active()
	var clamp_reform: bool = main_node.has_method("_solo_alternation_active") \
			and (main_node._solo_alternation_active() or (not mp_running and main_node._solo_engine_automatic())) \
			and main_node.get("opr_army_manager") != null \
			and not main_node.opr_army_manager.is_deployment_phase()
	if not clamp_reform and not mp_running:
		return
	var own_pid := 0
	if objects[0].has_meta("game_unit"):
		var gu0 = objects[0].get_meta("game_unit")
		if gu0 != null and "unit_properties" in gu0:
			own_pid = int(gu0.unit_properties.get("player_id", 0))
	if own_pid <= 0 or main_node.get("opr_army_manager") == null:
		return
	# Enemy model positions + radii (alive, on table).
	var foes: Array = []
	for u in main_node.opr_army_manager.get_all_game_units():
		if u == null or int(u.unit_properties.get("player_id", 0)) == own_pid:
			continue
		if SoloController.off_field(u):
			continue
		for m in u.get_alive_models():
			var mi := m as ModelInstance
			if mi != null and mi.node != null and is_instance_valid(mi.node):
				var s := SeparationChecker.shape_for_model(mi)
				foes.append({"pos": mi.node.global_position, "r": (s.bounding_radius() if s != null else 0.016)})
	if foes.is_empty():
		return
	var clamped := 0
	var max_gain_m := 0.0
	for i in objects.size():
		var obj := objects[i]
		if not is_instance_valid(obj):
			continue
		var own_r := _trail_radius_for(obj)
		if own_r <= 0.0:
			own_r = 0.016
		var old_d := _nearest_foe_gap_m(old_positions[i] as Vector3, own_r, foes)
		var new_d := _nearest_foe_gap_m(obj.global_position, own_r, foes)
		if new_d >= old_d - 0.0005:
			continue
		max_gain_m = maxf(max_gain_m, old_d - new_d)
		if not clamp_reform:
			continue   # MP: honor system — measured, named below, never forced
		# Clamp: binary search along old→new for the farthest point keeping the old distance.
		var a: Vector3 = old_positions[i] as Vector3
		var b := obj.global_position
		var lo := 0.0
		var hi := 1.0
		for _step in range(18):
			var mid := (lo + hi) * 0.5
			if _nearest_foe_gap_m(a.lerp(b, mid), own_r, foes) >= old_d - 0.0005:
				lo = mid
			else:
				hi = mid
		obj.global_position = a.lerp(b, lo)
		clamped += 1
	var log_node = main_node.get("battle_log")
	if clamp_reform and clamped > 0 and log_node != null:
		log_node.log_event(log_node.Category.MOVEMENT,
			"Reform: %d model%s clamped at enemy distance — a reform is movement, no free inches" % [
				clamped, ("" if clamped == 1 else "s")], false)
	elif mp_running and not clamp_reform and max_gain_m > 0.0127 and log_node != null:
		# NML-946: the only rules line in the game that exists ONLY in multiplayer — and it stayed on
		# the reforming client, so the player whose units the gain was made toward never read it. It
		# goes through main's rules-line channel; the honour system needs both sides to see the notice.
		var reform_line: String = "Reform gains up to %.1f\" toward the enemy — reforms are movement (measure it like one)" % (
			max_gain_m / 0.0254)
		if main_node.has_method("_log_rule_event"):
			main_node._log_rule_event(log_node.Category.MOVEMENT, reform_line, false)
		else:
			log_node.log_event(log_node.Category.MOVEMENT, reform_line, false)


## One-core P3 step 65a (O1/O2): a re-form (rows, arrow) or a group turn moves models, so each model it moved of a unit
## whose core activation is open gets the drop a drag gets: selection_dropped with a straight trail from where
## the tool found it (chalk, ledger, take-back, moved_round, log line), which step 32's reset and the allowance check
## read. Every other unit leaves no drop, as today. `from[i]` = `objects[i]` before.
func _formation_drop(objects: Array, from: Array) -> void:
	var main := get_node_or_null("/root/Main")
	if main == null or not main.has_method("core_drag_blocked"):
		return
	var drop_id: int = _turn_drop_id if _turn_drop_id >= 0 else Time.get_ticks_msec()
	var moves: Array = []
	for i in objects.size():
		if not is_instance_valid(objects[i]):
			continue
		var obj: Node3D = objects[i]
		var gu := _drag_unit_of(obj)
		if gu == null or not CoreActivation.is_lifecycle_unit(main, gu) or bool(main.call("core_drag_blocked", gu)):
			continue
		var a := Vector2((from[i] as Vector3).x, (from[i] as Vector3).z)
		var b := Vector2(obj.global_position.x, obj.global_position.z)
		var inches: float = a.distance_to(b) * METERS_TO_INCHES
		if inches <= 0.1:
			continue
		var path := PackedVector2Array([a, b])
		var walk := _trim_drag_path(path, 0.0, obj, false)
		moves.append({"node": obj, "from": Vector3(a.x, 0.0, a.y), "to": Vector3(b.x, 0.0, b.y), "inches": inches,
				"path": path, "arc_in": float(walk["total_in"]),
				"climb_in": float(walk["climb_in"]), "max_step_in": float(walk["max_step_in"]),
				"radius_m": _trail_radius_for(obj), "drop_id": drop_id, "from_raw": from[i], "from_rot": obj.rotation.y})
	if not moves.is_empty():
		selection_dropped.emit(moves)


## Smallest base-edge gap (metres) from a point-model of radius `own_r` to any foe entry.
func _nearest_foe_gap_m(pos: Vector3, own_r: float, foes: Array) -> float:
	var best := INF
	for f in foes:
		var fd := f as Dictionary
		best = minf(best, pos.distance_to(fd["pos"] as Vector3) - own_r - float(fd["r"]))
	return best


## Average (X,Z) of the selection's current positions — the anchor the arrange formations centre on.
func _selection_centroid(objects: Array[Node3D]) -> Vector3:
	var sum := Vector3.ZERO
	for obj in objects:
		sum += obj.global_position
	return sum / float(objects.size())


## Broadcast the positions of every networked object, so a formation snap (rows / arrow) or a group turn mirrors to
## remote peers like a drag does. What the hand holds goes out as a preview: it is accepted with the drop.
func broadcast_places(objects: Array[Node3D]) -> void:
	if not _network_manager or not _network_manager.is_multiplayer_active():
		return
	var batches: Array = [[], []]   # what stands on the table, what the hand holds
	for obj in objects:
		if is_instance_valid(obj) and obj.has_meta("network_id"):
			var p: Vector3 = obj.global_position
			batches[int(is_holding_piece(obj))].append_array([obj.get_meta("network_id"), p.x, p.y, p.z])
	if not batches[0].is_empty():
		_network_manager.broadcast_move_batch(batches[0])
	if not batches[1].is_empty():
		_network_manager.broadcast_move_preview_batch(batches[1])


## Copy selected objects to clipboard (Ctrl+C)
func copy_to_clipboard() -> void:
	if _selected_objects.is_empty():
		return

	_clipboard.clear()
	for obj in _selected_objects:
		if is_instance_valid(obj):
			_clipboard.append(obj)


## Paste objects from clipboard at cursor position (Ctrl+V)
func paste_from_clipboard(cursor_pos: Vector3) -> void:
	if _clipboard.is_empty():
		push_warning("Clipboard is empty")
		return
	# Finish the original gesture while undo still sees the pickup selection.
	land_held_turn()
	if _is_dragging:
		_stop_dragging()
	_pasted_nodes_scratch = []

	# Calculate center of clipboard objects
	var clipboard_center = Vector3.ZERO
	var valid_count = 0
	for obj in _clipboard:
		if is_instance_valid(obj):
			# A copy must start at the resting height even during the short drop animation.
			finish_lowering(obj)
			clipboard_center += obj.global_position
			valid_count += 1

	if valid_count == 0:
		_clipboard.clear()
		return

	clipboard_center /= valid_count

	# Paste at cursor position, maintaining relative positions
	var pasted_count = 0
	_deselect_all()  # Deselect current selection

	for obj in _clipboard:
		if not is_instance_valid(obj):
			continue

		var copy: Node3D = null
		var army_source := _is_army_node(obj) or obj.has_meta("prop_models")

		# Check if it's a TTS import (has mesh URL meta)
		if obj.has_meta("tts_mesh_url"):
			copy = _duplicate_tts_object(obj)
		else:
			if obj is TerrainGroupBase:
				copy = _build_terrain_group(obj.prop_id, obj.prop_kind, -1)
				copy.rotation = obj.rotation
			else:
				copy = _copy_army_prop(obj) if army_source else obj.duplicate()
			if copy == null:
				continue
			# Reserve a separate range above the army slots even after many pastes.
			var offset_id := 1_000_000_000
			if _network_manager and _network_manager.is_multiplayer_active():
				offset_id += _network_manager.get_my_player_slot() * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE
			_object_counter += 1
			while find_by_network_id(_object_counter + offset_id) != null:
				_object_counter += 1
			copy.name = obj.name.split("_")[0] + "_%d" % _object_counter
			copy.set_meta("network_id", _object_counter + offset_id)

		if copy:
			add_child(copy)
			# Position relative to cursor (maintaining formation)
			var offset = obj.global_position - clipboard_center
			copy.global_position = cursor_pos + offset
			copy.global_position.y = obj.global_position.y  # Keep original height
			if copy is TerrainGroupBase:
				copy.build(obj.scatter_seed(), _get_trees_library(), _get_biome_library(), _get_hazards_library())
			# Select the pasted object
			_add_to_selection(copy)
			_broadcast_pasted_copy(copy)
			_pasted_nodes_scratch.append(copy)
			pasted_count += 1


	if not _pasted_nodes_scratch.is_empty():
		objects_pasted.emit(_pasted_nodes_scratch)
		_pasted_nodes_scratch = []


## Meta keys and groups that tie a node to one army unit. Node.duplicate() copies metas BY REFERENCE, so a
## copy that keeps them resolves to the ORIGINAL's GameUnit / ModelInstance / Regiment / tray and Delete on
## the copy parks or deletes the original (S8-U4).
const _ARMY_IDENTITY_METAS: Array[String] = ["game_unit", "model_instance", "model_index", "opr_unit", "regiment", "opr_player_id", "network_id", RegimentTray.MEMBER_META]
const _ARMY_IDENTITY_GROUPS: Array[String] = ["opr_unit", "unit"]


## True for a node that carries an army unit's identity: a model wrapper or a regiment tray.
static func _is_army_node(node: Node) -> bool:
	return node.is_in_group("opr_unit") or node is RegimentTray


## Make a duplicate of an army node (and every army node below it, e.g. a tray's models) a plain prop:
## no GameUnit / ModelInstance / Regiment, not in the army groups. Delete on it is then the ordinary hard
## delete with Ctrl+Z, and it never touches the original unit.
static func _strip_army_identity(root: Node) -> void:
	var nodes: Array = root.find_children("*", "", true, false)
	nodes.append(root)
	for n: Node in nodes:
		for meta_name in _ARMY_IDENTITY_METAS:
			if n.has_meta(meta_name):
				n.remove_meta(meta_name)
		for group_name in _ARMY_IDENTITY_GROUPS:
			if n.is_in_group(group_name):
				n.remove_from_group(group_name)


## Keep only the inputs used to draw the model and its base, never its army record.
static func _prop_appearance(src: Node3D) -> Dictionary:
	var unit := UnitUtils.get_game_unit(src)
	var model := UnitUtils.get_model_instance(src)
	var props := unit.unit_properties if unit else {}
	var look := {"glb_name": src.get_meta("glb_name", props.get("name", ""))}
	if src.has_meta("stand_in_height"):
		look["stand_in_height"] = src.get_meta("stand_in_height")
	if model and model.properties.has("item_base"):
		props = OPRArmyManager.model_base_props(props, model)
	elif model:
		look["tough"] = int(model.properties.get("tough", 0))
	for key in ["name", "faction_folder", "mount_name", "player_id", "base_width_mm", "base_depth_mm",
			"base_size_round", "base_is_oval", "base_is_square", "base_from_tough", "base_stock_tough",
			"size", "game_system", "special_rules"]:
		if props.has(key):
			look[key] = props[key]
	return look


func _copy_army_prop(src: Node3D) -> Node3D:
	var models: Array = src.get_meta("prop_models", [])
	if src is RegimentTray:
		for member in src.get_children():
			if member is Node3D and member.has_meta(RegimentTray.MEMBER_META):
				var look := _prop_appearance(member)
				var pos: Vector3 = member.position
				var angles: Vector3 = member.rotation_degrees
				look["offset"] = [pos.x, pos.y, pos.z]
				look["angles"] = [angles.x, angles.y, angles.z]
				models.append(look)
	elif models.is_empty():
		models.append(_prop_appearance(src))
	if models.is_empty():
		return null
	var main = get_node_or_null("/root/Main")
	var army: OPRArmyManager = main.save_manager.army_manager if main and main.save_manager else null
	var root := detached_prop(models, army)
	root.rotation = src.rotation
	return root


## Register one body immediately so moves and deletes during a download still find it.
func detached_prop(models: Array, army: OPRArmyManager) -> StaticBody3D:
	var root := StaticBody3D.new()
	root.collision_layer = OPRArmyManager.MINIATURE_COLLISION_LAYER
	root.add_to_group("selectable")
	root.add_to_group("miniature")
	root.set_meta("prop_models", models.duplicate(true))
	_fill_prop(root, models, army)
	return root


func _fill_prop(root: StaticBody3D, models: Array, army: OPRArmyManager) -> void:
	if army and army.model_library:
		await army.model_library.ensure_models(ScenarioLoader.model_specs({"objects": [{"prop_models": models}]}))
		if not is_instance_valid(root) or root.is_queued_for_deletion() or not is_instance_valid(army):
			return
	var builder := army if army else OPRArmyManager.new()
	for look: Dictionary in models:
		var figure := builder.create_model_from_properties(look, int(look.get("tough", 0)), str(look.get("glb_name", "")))
		_strip_army_identity(figure)
		figure.remove_from_group("selectable")
		figure.remove_from_group("miniature")
		if look.has("offset"):
			figure.position = Vector3(look.offset[0], look.offset[1], look.offset[2])
			figure.rotation_degrees = Vector3(look.angles[0], look.angles[1], look.angles[2])
		root.add_child(figure)
		for shape in figure.get_children():
			if shape is CollisionShape3D:
				var local: Transform3D = figure.transform * shape.transform
				shape.reparent(root, false)
				shape.transform = local
	if not army:
		builder.free()
	if root.get_meta("locked", false):
		set_object_dimmed(root, true)


## Send the same record as a late join, with a fresh ID for this copy.
func _broadcast_pasted_copy(copy: Node3D) -> void:
	if not _network_manager or not _network_manager.is_multiplayer_active():
		return
	var main = get_node_or_null("/root/Main")
	if main == null or main.save_manager == null:
		return
	var obj_data: Dictionary = main.save_manager._serialize_object(copy)
	if obj_data.is_empty():
		return
	_network_manager.broadcast_object_data_spawn(obj_data)


## Duplicate a TTS-imported object
func _duplicate_tts_object(original: Node3D) -> Node3D:
	# Deep duplicate the object
	var copy = original.duplicate()

	# Assign new unique ID
	_object_counter += 1
	copy.name = original.name.split("_")[0] + "_%d" % _object_counter
	copy.set_meta("network_id", _object_counter + 30000)

	# Make sure it's in the right groups
	if not copy.is_in_group("selectable"):
		copy.add_to_group("selectable")
	if not copy.is_in_group("tts_import"):
		copy.add_to_group("tts_import")

	return copy


## ============================================================================
## Lock/Unlock System
## ============================================================================

var _unlock_target: Node3D
# Live pastes can still be fetching their mesh when a lock arrives.
var pending_imports := {}


## Toggle lock state of selected objects
func toggle_lock_selected() -> void:
	var targets := _selected_objects.duplicate()
	if targets.is_empty() and is_instance_valid(_unlock_target) and _unlock_target.is_inside_tree() \
			and _unlock_target.get_meta("locked", false) and not _temporary_hold(_unlock_target):
		targets.append(_unlock_target)
	if targets.is_empty():
		return

	# Check if any are unlocked - if so, lock all. Otherwise unlock all.
	var any_unlocked = false
	for obj in targets:
		if is_instance_valid(obj) and not obj.get_meta("locked", false):
			any_unlocked = true
			break

	var new_state = any_unlocked  # Lock if any unlocked, unlock if all locked

	for obj in targets:
		if is_instance_valid(obj):
			set_object_locked(obj, new_state, true)

	lock_state_changed.emit(targets, new_state)


## Set lock state of a single object
func set_object_locked(obj: Node3D, locked: bool, broadcast := false) -> void:
	if obj.get_meta("locked", false) == locked:
		return
	if obj == _unlock_target:
		_unlock_target = null
	if locked and (obj in _selected_objects or _rotation_capture.has(obj)):
		put_down(true, true)
		_deselect_all()
	elif locked:
		finish_lowering(obj)
	obj.set_meta("locked", locked)

	# Visual feedback - change material or add indicator
	if locked:
		obj.add_to_group("locked")
	else:
		obj.remove_from_group("locked")
	set_object_dimmed(obj, locked)
	if broadcast and obj.has_meta("network_id") and _network_manager:
		_network_manager.broadcast_object_lock(obj.get_meta("network_id"), locked)


## Check temporary movement gates separately from a player's lock.
func is_object_locked(obj: Node3D, allow_embarked := false) -> bool:
	return _temporary_hold(obj, allow_embarked) or obj.get_meta("locked", false) or _regiment_root(obj).get_meta("locked", false)


func _temporary_hold(obj: Node3D, allow_embarked := false) -> bool:
	# NML-1085: while a placement prompt owns the table for particular units (the Ambush arrival),
	# everything else is locked for its duration — see placement_only_nodes.
	if not placement_only_nodes.is_empty() and not placement_only_nodes.has(obj):
		return true
	# NML-105: an EMBARKED model is un-draggable while inside its transport — selection and the
	# move gesture treat it like a locked object; its radial (Disembark) routes separately.
	return not allow_embarked and obj.get_meta("embarked", false)


## Apply dimming effect to show locked state
static func set_object_dimmed(obj: Node3D, dimmed: bool, terrain_member := false) -> void:
	# Find all MeshInstance3D children and adjust their material
	for child in obj.get_children():
		if child is MeshInstance3D:
			var mesh_inst = child as MeshInstance3D
			# Never mutate a SHARED material (e.g. BaseDecor's rim/ring/top): dimming its albedo
			# would darken every base in the session. Those meshes are tagged; skip them.
			if mesh_inst.has_meta(BaseDecor.SHARED_MATERIAL_META):
				pass
			elif mesh_inst.material_override:
				var mat = mesh_inst.material_override as StandardMaterial3D
				if mat:
					if dimmed:
						mesh_inst.set_meta("unlocked_material", mat)
						mesh_inst.material_override = mat.duplicate()
						mesh_inst.material_override.albedo_color = mat.albedo_color.darkened(0.3)
					elif mesh_inst.has_meta("unlocked_material"):
						mesh_inst.material_override = mesh_inst.get_meta("unlocked_material")
						mesh_inst.remove_meta("unlocked_material")
			elif terrain_member and mesh_inst.mesh:
				# Downloaded trees share their mesh. Tint only this instance's surfaces.
				for i in mesh_inst.mesh.get_surface_count():
					var key := "unlocked_surface_%d" % i
					var surface := mesh_inst.get_active_material(i) as StandardMaterial3D
					if dimmed and surface:
						mesh_inst.set_meta(key, [mesh_inst.get_surface_override_material(i)])
						var tint := surface.duplicate() as StandardMaterial3D
						tint.albedo_color = surface.albedo_color.darkened(0.3)
						mesh_inst.set_surface_override_material(i, tint)
					elif mesh_inst.has_meta(key):
						mesh_inst.set_surface_override_material(i, mesh_inst.get_meta(key)[0])
						mesh_inst.remove_meta(key)
		# Recurse into children
		if child.get_child_count() > 0:
			set_object_dimmed(child, dimmed, terrain_member or child.has_meta(TerrainGroupBase.MEMBER_META))


## ============================================================================
## Group Rotation System (Shift+R)
## ============================================================================

## Rotate selected objects as a group around the first object (Shift+R)
## Called continuously while Shift+R is held, so no print statements
func rotate_selected_group(angle_degrees: float, movable: Array[Node3D] = _movable_selection()) -> void:
	# Only OWN (or unowned) objects rotate; another player's selected models stay put.
	if movable.size() >= 2 or (movable.size() == 1 and movable[0] is RegimentTray):
		if _group_turn_refused:
			return   # held Shift+R calls this every frame: the refusal's toast and line come once per gesture
		movable = _drag_gate(movable)
		if movable.is_empty():
			_group_turn_refused = true
			return
	elif _hand_holds(movable):
		return
	var before := _turn_snapshot(movable)
	if movable.size() < 2:
		# Single object or no movable selection - just rotate the object itself
		if movable.size() == 1:
			var obj = movable[0]
			if is_instance_valid(obj):
				obj.rotate_y(deg_to_rad(angle_degrees))
				_turn_refused(before)
		return

	# First movable object is the pivot (_movable_selection only returns valid nodes).
	var pivot_obj: Node3D = movable[0]
	var pivot_pos = pivot_obj.global_position
	var angle_rad = deg_to_rad(angle_degrees)

	# Rotate the movable objects around the pivot
	for obj in movable:
		if not is_instance_valid(obj):
			continue

		if obj == pivot_obj:
			# Pivot object just rotates in place
			obj.rotate_y(angle_rad)
		else:
			# Calculate offset from pivot
			var offset = obj.global_position - pivot_pos

			# Rotate offset around Y axis
			var new_offset = Vector3(
				offset.x * cos(angle_rad) - offset.z * sin(angle_rad),
				offset.y,
				offset.x * sin(angle_rad) + offset.z * cos(angle_rad)
			)

			# Apply new position (keep individual model rotation unchanged)
			obj.global_position = pivot_pos + new_offset
			if not _turned_around.has(obj):
				_turned_around.append(obj)
	_turn_refused(before)


## During a pickup the release checks the whole gesture. Otherwise a group pivot
## must roll back every displaced piece if one of its units cannot move.
func _turn_snapshot(movable: Array[Node3D]) -> Dictionary:
	var before := {}
	if not _is_dragging and movable.any(func(obj): return obj is RegimentTray):
		for obj in movable:
			before[obj] = obj.global_transform
	return before


func _turn_refused(before: Dictionary) -> bool:
	if _is_dragging:
		for obj in _drag_start_positions:
			if is_instance_valid(obj) and obj is RegimentTray:
				CoreActivation.preview_block(get_parent(), obj, true)
	if before.is_empty() or not _selection_refused(before.keys(), true, before):
		for obj in before:
			if is_instance_valid(obj) and obj is RegimentTray and CoreActivation.whole_unit_shaken(_drag_unit_of(obj)):
				CoreActivation.preview_block(get_parent(), obj)
		return false
	for piece in before:
		if is_instance_valid(piece):
			piece.global_transform = before[piece]
	_group_turn_refused = true
	return true
