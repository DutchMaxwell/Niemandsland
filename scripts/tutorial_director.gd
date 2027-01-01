class_name TutorialDirector
extends Node
## Runs the guided tutorial (T1 tool track W1-W6) on the REAL table inside main.tscn.
## Owns the pure pieces — a TutorialFlow cursor over the lesson track and a
## TutorialProgress cfg — and does the scene work around them: it translates the real
## gameplay seams into TutorialFlow.Events, resolves each step's spotlight target
## (UI Control rects or a live screen-projection of real model AABBs), drives the
## coach-mark overlay, runs the two-question self-assessment, and persists lesson
## completions so the track can be resumed or replayed per chapter.
##
## Steps advance ONLY on real signals / real UI state edges — never a "Next" button:
##   selection_changed / selection_dropped / rotation_committed  (object_manager)
##   action_undone                                               (undo_manager)
##   measurement_finished                                        (object_manager)
##   roll_finnished                                              (dice tray)
##   unit_activated                                              (radial controller)
##   loose_model_dead_changed                                    (army manager)
## plus polled state edges for camera deltas, menu/import-dialog visibility, dock
## open/presented and movement-band activity.

# ===== Constants =====
const BOARD_PATH := "res://assets/tutorial/tutorial_board.nml"
const ORBIT_THRESHOLD_RAD := 0.35    # ~20 degrees of accumulated orbit
const ZOOM_THRESHOLD_RATIO := 0.18   # 18 % zoom distance change
const PAN_THRESHOLD_M := 0.15        # 15 cm of pivot travel
## Their texts speak of "the lone model with the purple token".
const LONE_CASTER_STEPS := [TutorialFlow.Event.SPELL_RANGE_SHOWN, TutorialFlow.Event.WOUNDS_SET, TutorialFlow.Event.CASTS_SET]
const SPOTLIGHT_MIN_PX := 90.0       # never let a projected 3D spotlight get too small

# ===== Signals =====
signal step_changed(lesson_id: String, step_id: String)
signal lesson_completed(lesson_id: String)
signal tutorial_finished(completed: bool)

# ===== Public state =====
var flow: TutorialFlow = null
var progress: TutorialProgress = null

# ===== Scene refs (injected via setup) =====
var _object_manager: Node = null
var _camera_pivot: Node3D = null
var _camera: Camera3D = null
var _dice_tray: Node = null
var _dice_panel: Control = null
var _hamburger: Control = null
var _left_panel: Control = null
var _import_button: Control = null
var _import_dialog: Node = null
var _unit_dock: Node = null
var _radial_controller: Node = null
var _army_manager: Node = null
var _undo_manager: Node = null
var _start_game_button: Control = null
var _pinned_rulers: Node = null
var _range_rings: Node = null
var _dice_controls_source: Node = null
var _open_dice: Callable = Callable()   # opens the dice window, which the tutorial starts closed
var _quick_roll_button: BaseButton = null
var _radial_menu: Node = null
var _wounds_dialog: Node = null
var _casts_dialog: Node = null
var _battle_log_panel: BattleLogPanel
var _marker_dialog: Node = null
var _step_timer: SceneTreeTimer = null   # timed banner steps (T-06 "read")
var _table: Node = null
var _map_layout: Node = null
var _terrain_shelf: Node = null
var _terrain_mode_btn: BaseButton = null

# ===== Private state =====
var _coach: TutorialCoachMark = null
var _target_unit: GameUnit = null
var _target_nodes: Array[Node3D] = []
var _target_visuals: Array[VisualInstance3D] = []
var _lights_lone_caster := false
# The unit has to be on screen when its step starts; afterwards the camera is the player's.
var _unit_comes_on_screen := false
var _parked_node: Node3D = null
var _parked_visuals: Array[VisualInstance3D] = []
# Camera delta accumulators (reset on entering a camera step).
var _prev_yaw: float = 0.0
var _prev_zoom: float = 0.0
var _prev_pivot: Vector3 = Vector3.ZERO
var _orbit_acc: float = 0.0
var _zoom_base: float = 1.0
var _pan_acc: float = 0.0
# Polled UI state edges.
var _step_aside: bool = false   # the card stands at the top while a menu or dialog is open
var _prev_menu_open: bool = false
var _prev_import_open: bool = false
var _prev_dock_open: bool = false
var _prev_presented: bool = false
var _prev_bands_active: bool = false
# Wave-1 poll edges (toolstrack spec T-04) + selection-composition memory (T-02).
var _prev_ruler_count: int = 0
var _prev_ring_active: bool = false
var _prev_spell_preview: bool = false
var _prev_selection_size: int = 0
# Second highlighted unit (T-02 multi step spotlight).
var _second_unit: GameUnit = null
var _second_nodes: Array[Node3D] = []
var _second_visuals: Array[VisualInstance3D] = []
var _assessment_dialog: ConfirmationDialog = null
# Chapter-picker launch: play forward from the chosen lesson WITHOUT skipping lessons
# that are already completed (replaying is the point). Resume launches skip them.
var _replay_mode: bool = false


# ===== Lifecycle =====

func _process(delta: float) -> void:
	if flow == null or flow.finished:
		return
	_poll_camera(delta)
	_poll_ui_edges()
	_bring_target_unit_on_screen()
	_track_spotlight()


# ===== Public API =====

## Wire the director to the live scene. `refs` keys (all optional, null-guarded):
## object_manager, camera_pivot, dice_tray, dice_panel, hamburger, left_panel,
## import_button, import_dialog, unit_dock, radial_controller, army_manager, undo_manager, open_dice,
## start_game_button.
func setup(refs: Dictionary) -> void:
	_object_manager = refs.get("object_manager", null)
	_camera_pivot = refs.get("camera_pivot", null)
	_dice_tray = refs.get("dice_tray", null)
	_dice_panel = refs.get("dice_panel", null)
	_hamburger = refs.get("hamburger", null)
	_left_panel = refs.get("left_panel", null)
	_import_button = refs.get("import_button", null)
	_import_dialog = refs.get("import_dialog", null)
	_unit_dock = refs.get("unit_dock", null)
	_radial_controller = refs.get("radial_controller", null)
	_army_manager = refs.get("army_manager", null)
	_undo_manager = refs.get("undo_manager", null)
	_start_game_button = refs.get("start_game_button", null)
	_pinned_rulers = refs.get("pinned_rulers", null)
	_range_rings = refs.get("range_rings", null)
	_dice_controls_source = refs.get("dice_controls_source", null)
	_open_dice = refs.get("open_dice", Callable())
	_quick_roll_button = refs.get("quick_roll_button", null)
	_radial_menu = refs.get("radial_menu", null)
	_wounds_dialog = refs.get("wounds_dialog", null)
	_casts_dialog = refs.get("casts_dialog", null)
	_battle_log_panel = refs.get("battle_log_panel")
	_marker_dialog = refs.get("marker_dialog", null)
	_table = refs.get("table", null)
	_map_layout = refs.get("map_layout", null)
	_terrain_shelf = refs.get("terrain_shelf", null)
	_terrain_mode_btn = refs.get("terrain_mode_btn", null)
	if _camera_pivot != null:
		_camera = _camera_pivot.get_node_or_null("Camera3D") as Camera3D


## Start the tutorial. With `start_lesson` empty: run the assessment (once), apply the
## skip offer, then resume at the first incomplete lesson. With a lesson id (chapter
## picker): jump straight there, no assessment.
func begin(p_progress: TutorialProgress, start_lesson: String = "") -> void:
	progress = p_progress
	flow = TutorialFlow.new(TutorialFlow.build_tool_track())

	_coach = TutorialCoachMark.new()
	_coach.name = "TutorialCoachMark"
	add_child(_coach)
	_coach.skip_lesson_pressed.connect(_on_skip_lesson)
	_coach.end_pressed.connect(func() -> void: _finish(false))

	_connect_seams()
	_init_ui_edges()
	set_process(true)

	if not start_lesson.is_empty() and flow.start_at(start_lesson):
		_replay_mode = true
		_enter_step()
	elif progress != null and not progress.assessment_answered():
		_show_assessment()
	else:
		_start_from_progress()


# ===== Static helpers (pure, unit-tested) =====

## True when the selection contains any of the target unit's model nodes.
static func selection_hits(selected: Array, target_nodes: Array) -> bool:
	for obj in selected:
		if target_nodes.has(obj):
			return true
	return false


## True when a selection_dropped moves array actually moved a target model (> 0").
static func moves_hit(moves: Array, target_nodes: Array) -> bool:
	for move in moves:
		if move is Dictionary and target_nodes.has(move.get("node", null)) \
				and float(move.get("inches", 0.0)) > 0.0:
			return true
	return false


# ===== Seam wiring =====

func _connect_seams() -> void:
	if _object_manager != null:
		if _object_manager.has_signal("selection_changed"):
			_object_manager.selection_changed.connect(_on_selection_changed)
		if _object_manager.has_signal("box_selection_finished"):
			_object_manager.box_selection_finished.connect(_on_box_selection_finished)
		if _object_manager.has_signal("selection_dropped"):
			_object_manager.selection_dropped.connect(_on_selection_dropped)
		if _object_manager.has_signal("rotation_committed"):
			_object_manager.rotation_committed.connect(_on_rotation_committed)
		if _object_manager.has_signal("measurement_finished"):
			_object_manager.measurement_finished.connect(_on_measurement_finished)
		if _object_manager.has_signal("movement_capped"):
			_object_manager.movement_capped.connect(_on_movement_capped)
		if _object_manager.has_signal("drop_separated"):
			_object_manager.drop_separated.connect(_on_drop_separated)
		if _object_manager.has_signal("arrangement_applied"):
			_object_manager.arrangement_applied.connect(_on_arrangement_applied)
		if _object_manager.has_signal("objects_pasted"):
			_object_manager.objects_pasted.connect(_on_objects_pasted)
		if _object_manager.has_signal("lock_state_changed"):
			_object_manager.lock_state_changed.connect(_on_lock_state_changed)
	if _undo_manager != null and _undo_manager.has_signal("action_undone"):
		_undo_manager.action_undone.connect(_on_action_undone)
	if _dice_tray != null and _dice_tray.has_signal("roll_finnished"):
		_dice_tray.roll_finnished.connect(_on_roll_finnished)
	if _radial_controller != null and _radial_controller.has_signal("unit_activated"):
		_radial_controller.unit_activated.connect(_on_unit_activated)
	if _radial_controller != null and _radial_controller.has_signal("model_deleted"):
		_radial_controller.model_deleted.connect(_on_model_deleted)
	if _radial_controller != null and _radial_controller.has_signal("unit_deleted"):
		_radial_controller.unit_deleted.connect(_on_unit_deleted)
	if _radial_controller != null and _radial_controller.has_signal("objects_deleted"):
		_radial_controller.objects_deleted.connect(_on_objects_deleted)
	if _radial_controller != null and _radial_controller.has_signal("state_marked_by_hand"):
		_radial_controller.state_marked_by_hand.connect(_on_state_marked_by_hand)
	if _army_manager != null and _army_manager.has_signal("loose_model_dead_changed"):
		_army_manager.loose_model_dead_changed.connect(_on_loose_model_dead_changed)
	if _army_manager != null and _army_manager.has_signal("game_phase_changed"):
		_army_manager.game_phase_changed.connect(_on_game_phase_changed)
	# — Wave 2 (T-05/T-06/T-07): dice-control edges, quick roll, radial depth, dialogs —
	if _object_manager != null and _object_manager.has_signal("context_menu_requested"):
		_object_manager.context_menu_requested.connect(_on_context_menu_requested)
	if _dice_controls_source != null and _dice_controls_source.has_signal("dice_controls_changed"):
		_dice_controls_source.dice_controls_changed.connect(_on_dice_controls_changed)
	if _quick_roll_button != null:
		_quick_roll_button.pressed.connect(_on_quick_roll_pressed)
	if _dice_tray != null and _dice_tray.has_signal("color_tag_changed"):
		_dice_tray.color_tag_changed.connect(_on_color_tag_changed)
	if _radial_menu != null and _radial_menu.has_signal("action_selected"):
		_radial_menu.action_selected.connect(_on_radial_action_selected)
	if _wounds_dialog != null and _wounds_dialog.has_signal("wounds_changed"):
		_wounds_dialog.wounds_changed.connect(_on_wounds_changed)
	if _casts_dialog != null and _casts_dialog.has_signal("casts_changed"):
		_casts_dialog.casts_changed.connect(_on_casts_changed)
	if _marker_dialog != null and _marker_dialog.has_signal("marker_added"):
		_marker_dialog.marker_added.connect(_on_marker_added)
	# — Wave 3 (T-08/T-09): real import, table setup, terrain shelf, layout editor —
	if _import_dialog != null and _import_dialog.has_signal("army_imported"):
		_import_dialog.army_imported.connect(_on_army_imported)
	if _table != null and _table.has_signal("table_resized"):
		_table.table_resized.connect(_on_table_resized)
	if _table != null and _table.has_signal("biome_changed"):
		_table.biome_changed.connect(_on_biome_changed)
	if _terrain_mode_btn != null:
		_terrain_mode_btn.toggled.connect(_on_terrain_mode_toggled)
	if _terrain_shelf != null and _terrain_shelf.has_signal("piece_placed"):
		_terrain_shelf.piece_placed.connect(_on_terrain_piece_placed)
	if _map_layout != null:
		if _map_layout.has_signal("editor_opened"):
			_map_layout.editor_opened.connect(_on_layout_opened)
		if _map_layout.has_signal("layout_updated"):
			_map_layout.layout_updated.connect(_on_layout_updated)
		if _map_layout.has_signal("deployment_type_changed"):
			_map_layout.deployment_type_changed.connect(_on_deploy_type_changed)
		if _map_layout.has_signal("layout_closed"):
			_map_layout.layout_closed.connect(_on_layout_closed)
		if _map_layout.has_signal("layout_generated"):
			_map_layout.layout_generated.connect(_on_layout_generated)


func _disconnect_seams() -> void:
	if _object_manager != null:
		_disconnect_if(_object_manager, "selection_changed", _on_selection_changed)
		_disconnect_if(_object_manager, "box_selection_finished", _on_box_selection_finished)
		_disconnect_if(_object_manager, "selection_dropped", _on_selection_dropped)
		_disconnect_if(_object_manager, "rotation_committed", _on_rotation_committed)
		_disconnect_if(_object_manager, "measurement_finished", _on_measurement_finished)
		_disconnect_if(_object_manager, "movement_capped", _on_movement_capped)
		_disconnect_if(_object_manager, "drop_separated", _on_drop_separated)
		_disconnect_if(_object_manager, "arrangement_applied", _on_arrangement_applied)
		_disconnect_if(_object_manager, "objects_pasted", _on_objects_pasted)
		_disconnect_if(_object_manager, "lock_state_changed", _on_lock_state_changed)
	if _undo_manager != null:
		_disconnect_if(_undo_manager, "action_undone", _on_action_undone)
	if _dice_tray != null:
		_disconnect_if(_dice_tray, "roll_finnished", _on_roll_finnished)
	if _radial_controller != null:
		_disconnect_if(_radial_controller, "unit_activated", _on_unit_activated)
		_disconnect_if(_radial_controller, "model_deleted", _on_model_deleted)
		_disconnect_if(_radial_controller, "unit_deleted", _on_unit_deleted)
		_disconnect_if(_radial_controller, "objects_deleted", _on_objects_deleted)
		_disconnect_if(_radial_controller, "state_marked_by_hand", _on_state_marked_by_hand)
	if _army_manager != null:
		_disconnect_if(_army_manager, "loose_model_dead_changed", _on_loose_model_dead_changed)
		_disconnect_if(_army_manager, "game_phase_changed", _on_game_phase_changed)
	if _object_manager != null:
		_disconnect_if(_object_manager, "context_menu_requested", _on_context_menu_requested)
	if _dice_controls_source != null:
		_disconnect_if(_dice_controls_source, "dice_controls_changed", _on_dice_controls_changed)
	if _quick_roll_button != null and _quick_roll_button.pressed.is_connected(_on_quick_roll_pressed):
		_quick_roll_button.pressed.disconnect(_on_quick_roll_pressed)
	if _dice_tray != null:
		_disconnect_if(_dice_tray, "color_tag_changed", _on_color_tag_changed)
	if _radial_menu != null:
		_disconnect_if(_radial_menu, "action_selected", _on_radial_action_selected)
	if _wounds_dialog != null:
		_disconnect_if(_wounds_dialog, "wounds_changed", _on_wounds_changed)
	if _casts_dialog != null:
		_disconnect_if(_casts_dialog, "casts_changed", _on_casts_changed)
	if _marker_dialog != null:
		_disconnect_if(_marker_dialog, "marker_added", _on_marker_added)
	if _import_dialog != null:
		_disconnect_if(_import_dialog, "army_imported", _on_army_imported)
	if _table != null:
		_disconnect_if(_table, "table_resized", _on_table_resized)
		_disconnect_if(_table, "biome_changed", _on_biome_changed)
	if _terrain_mode_btn != null and _terrain_mode_btn.toggled.is_connected(_on_terrain_mode_toggled):
		_terrain_mode_btn.toggled.disconnect(_on_terrain_mode_toggled)
	if _terrain_shelf != null:
		_disconnect_if(_terrain_shelf, "piece_placed", _on_terrain_piece_placed)
	if _map_layout != null:
		_disconnect_if(_map_layout, "editor_opened", _on_layout_opened)
		_disconnect_if(_map_layout, "layout_updated", _on_layout_updated)
		_disconnect_if(_map_layout, "deployment_type_changed", _on_deploy_type_changed)
		_disconnect_if(_map_layout, "layout_closed", _on_layout_closed)
		_disconnect_if(_map_layout, "layout_generated", _on_layout_generated)


func _disconnect_if(source: Object, signal_name: String, callable: Callable) -> void:
	if source.has_signal(signal_name) and source.is_connected(signal_name, callable):
		source.disconnect(signal_name, callable)


# ===== Signal handlers (thin: translate to events) =====

func _on_selection_changed(selected: Array) -> void:
	if selection_hits(selected, _target_nodes):
		_on_event(TutorialFlow.Event.UNIT_SELECTED)
	# Wave 1 (T-02): classify the RESULTING selection composition — gesture-independent by
	# design (spec note: reaching the same selection another way still advances). Emission
	# order multi -> whole is safe: consume() only accepts the current step's event. The "box"
	# step is NOT classified here: every gesture adds ONE object per emission, so no callback
	# ever sees a jump — it listens to ObjectManager.box_selection_finished instead.
	if selected.is_empty():
		if _prev_selection_size > 0:
			_on_event(TutorialFlow.Event.SELECTION_CLEARED)
		_prev_selection_size = 0
		return
	var units := distinct_units_of(selected)
	if units.size() >= 2:
		_on_event(TutorialFlow.Event.MULTI_SELECTED)
	if units.size() == 1 and is_whole_unit_selection(selected, units[0]):
		_on_event(TutorialFlow.Event.UNIT_WHOLE_SELECTED)
	_prev_selection_size = selected.size()


## A released rubber band that picked up at least two models (a band over one model is just a click).
func _on_box_selection_finished(added: Array) -> void:
	if added.size() >= 2:
		_on_event(TutorialFlow.Event.BOX_SELECTED)


## PURE: the distinct GameUnits the selected nodes belong to (nodes without a unit meta count none).
static func distinct_units_of(selected: Array) -> Array:
	var units: Array = []
	for obj in selected:
		if obj is Node and (obj as Node).has_meta("game_unit"):
			var unit: Object = (obj as Node).get_meta("game_unit")
			if unit != null and not units.has(unit):
				units.append(unit)
	return units


## PURE: whether the selection covers EVERY alive node of `unit` (the double-click result).
static func is_whole_unit_selection(selected: Array, unit: Object) -> bool:
	if unit == null or not unit.has_method("get_alive_models"):
		return false
	var alive: Array = unit.get_alive_models()
	if alive.is_empty():
		return false
	for model in alive:
		var node: Node = model.get("node") if model != null else null
		if node == null or not selected.has(node):
			return false
	return true


func _on_selection_dropped(moves: Array) -> void:
	if moves_hit(moves, _target_nodes):
		_on_event(TutorialFlow.Event.UNIT_MOVED)


func _on_rotation_committed(_objects: Array[Node3D]) -> void:
	_on_event(TutorialFlow.Event.ROTATED)
	_on_event({ObjectManager.Turn.GROUP: TutorialFlow.Event.GROUP_TURNED, ObjectManager.Turn.SNAP: TutorialFlow.Event.FACING_SNAPPED}
		.get(_object_manager.last_turn, TutorialFlow.Event.AIMED))


func _on_measurement_finished(_distance_inches: float) -> void:
	_on_event(TutorialFlow.Event.MEASURED)


func _on_action_undone(_description: String) -> void:
	_on_event(TutorialFlow.Event.UNDONE)


func _on_roll_finnished(_total: int) -> void:
	_on_event(TutorialFlow.Event.DICE_ROLLED)


func _on_arrangement_applied(kind: String) -> void:
	_on_event(TutorialFlow.Event.ARROW_ARRANGED if kind == "arrow" else TutorialFlow.Event.ROWS_ARRANGED)


func _on_objects_pasted(_nodes: Array) -> void:
	_on_event(TutorialFlow.Event.PASTED)


func _on_lock_state_changed(_objects: Array, _locked: bool) -> void:
	_on_event(TutorialFlow.Event.LOCK_TOGGLED)


func _on_model_deleted(_model_instance: ModelInstance) -> void:
	_on_event(TutorialFlow.Event.OBJECT_DELETED)


func _on_unit_deleted(_game_unit: GameUnit) -> void:
	_on_event(TutorialFlow.Event.OBJECT_DELETED)


func _on_objects_deleted(_nodes: Array) -> void:
	_on_event(TutorialFlow.Event.OBJECT_DELETED)


# — Wave 2 handlers (T-05/T-06/T-07) —

func _on_dice_controls_changed(kind: StringName, _value: int) -> void:
	match kind:
		&"count": _on_event(TutorialFlow.Event.DICE_COUNT_SET)
		&"success": _on_event(TutorialFlow.Event.DICE_SUCCESS_SET)
		&"modifier": _on_event(TutorialFlow.Event.DICE_MODIFIER_SET)
		&"reroll": _on_event(TutorialFlow.Event.DICE_REROLLED)
		&"movecap": _on_event(TutorialFlow.Event.DICE_MOVECAP_SET)


func _on_quick_roll_pressed() -> void:
	_on_event(TutorialFlow.Event.DICE_QUICK_ROLLED)


func _on_color_tag_changed(_idx: int, _tag: int) -> void:
	_on_event(TutorialFlow.Event.DICE_COLOUR_TAGGED)


func _on_context_menu_requested(_pos: Vector2, _selected: Array) -> void:
	_on_event(TutorialFlow.Event.RADIAL_OPENED)


## The radial's single action pipe: squad revives, objective owners and unit returns all
## arrive here (T-06/T-07); ids per the toolstrack spec's verified list.
func _on_radial_action_selected(id: String, _ctx: Dictionary) -> void:
	if id in ["revive_unit_dead", "revive_selected"]:
		_on_event(TutorialFlow.Event.SQUAD_REVIVED)
	elif id.begins_with("set_owner_"):
		_on_event(TutorialFlow.Event.OBJECTIVE_SET)
	elif id.begins_with("return_unit"):
		_on_event(TutorialFlow.Event.UNIT_RETURNED)


func _on_state_marked_by_hand() -> void:
	_on_event(TutorialFlow.Event.STATE_TOGGLED)


func _on_wounds_changed(_model: Variant, _wounds: int) -> void:
	_on_event(TutorialFlow.Event.WOUNDS_SET)


func _on_casts_changed(_unit: Variant, _casts: int) -> void:
	_on_event(TutorialFlow.Event.CASTS_SET)


func _on_marker_added(_target: Variant, _marker: Variant) -> void:
	_on_event(TutorialFlow.Event.MARKER_ADDED)


## The sandbox shelf is created lazily on the first Terrain Mode toggle — main late-binds it
## here so the T-09a place step can gate on piece_placed whenever the shelf finally exists.
func late_bind_terrain_shelf(shelf: Node) -> void:
	_terrain_shelf = shelf
	if _terrain_shelf != null and _terrain_shelf.has_signal("piece_placed") \
			and not _terrain_shelf.piece_placed.is_connected(_on_terrain_piece_placed):
		_terrain_shelf.piece_placed.connect(_on_terrain_piece_placed)


# — Wave 3 handlers (T-08/T-09) —

func _on_army_imported(_army: Variant, _player_id: int, _ai_controlled: bool = false) -> void:
	_on_event(TutorialFlow.Event.ARMY_IMPORTED)


func _on_table_resized(_size_feet: Vector2) -> void:
	_on_event(TutorialFlow.Event.TABLE_RESIZED)


func _on_biome_changed(_biome_name: String) -> void:
	_on_event(TutorialFlow.Event.BIOME_CHANGED)


func _on_terrain_mode_toggled(on: bool) -> void:
	if on:
		_on_event(TutorialFlow.Event.TERRAIN_MODE_ENTERED)


func _on_terrain_piece_placed(_prop_id: String) -> void:
	_on_event(TutorialFlow.Event.TERRAIN_PLACED)


func _on_layout_opened() -> void:
	_on_event(TutorialFlow.Event.LAYOUT_OPENED)


func _on_layout_updated(_cells: Variant, _size: Variant, _rot: Variant, _rest: Variant = null, _rest2: Variant = null, _rest3: Variant = null) -> void:
	_on_event(TutorialFlow.Event.LAYOUT_EDITED)


func _on_deploy_type_changed(_type: int) -> void:
	_on_event(TutorialFlow.Event.DEPLOY_TYPE_SET)


func _on_layout_closed() -> void:
	_on_event(TutorialFlow.Event.LAYOUT_CLOSED)


func _on_layout_generated() -> void:
	_on_event(TutorialFlow.Event.LAYOUT_GENERATED)


func _on_unit_activated(_game_unit) -> void:
	_on_event(TutorialFlow.Event.UNIT_ACTIVATED)


func _on_loose_model_dead_changed(node: Node3D, dead: bool) -> void:
	if dead:
		_parked_node = node
		_parked_visuals = _collect_visuals([node])
		_on_event(TutorialFlow.Event.MODEL_KILLED)
	else:
		_on_event(TutorialFlow.Event.MODEL_REVIVED)


func _on_movement_capped(_consumed_inches: float, _cap_inches: float, dry: bool, _reason: String = "") -> void:
	if dry:
		_on_event(TutorialFlow.Event.MOVE_CAPPED)


func _on_drop_separated(_applied: bool) -> void:
	_on_event(TutorialFlow.Event.MODELS_SEPARATED)


func _on_game_phase_changed(_phase: int) -> void:
	if _game_started():
		_on_event(TutorialFlow.Event.GAME_STARTED)


func _on_skip_lesson() -> void:
	if flow == null or flow.finished:
		return
	# What the skipped lesson had the player open would cover the next one.
	if _import_open() and _import_dialog.has_method("_on_cancel"):
		_import_dialog.call("_on_cancel")
	if _menu_open() and _hamburger is BaseButton:
		(_hamburger as BaseButton).pressed.emit()
	_apply_result(flow.skip_current_lesson())


# ===== FSM driving =====

func _on_event(event: TutorialFlow.Event) -> void:
	if flow == null or flow.finished:
		return
	_apply_result(flow.consume(event))


func _apply_result(result: Dictionary) -> void:
	if not bool(result.get("advanced", false)):
		return
	var completed_id := String(result.get("lesson_completed", ""))
	var skipped_id := String(result.get("lesson_skipped", ""))
	if not completed_id.is_empty() or not skipped_id.is_empty():
		if progress != null:
			if skipped_id.is_empty():
				progress.mark_lesson_completed(completed_id)
			else:
				progress.mark_lesson_skipped(skipped_id)
			progress.save_to_disk()
		if not completed_id.is_empty():
			lesson_completed.emit(completed_id)
		if not flow.finished:
			_jump_past_completed_forward()
	if flow.finished:
		var clean := skipped_id.is_empty()
		if progress != null:
			for id in TutorialFlow.ids(flow.lessons):
				if progress.is_lesson_skipped(id):
					clean = false
					break
		_finish(clean)
	else:
		_enter_step()


## After a lesson boundary, keep moving FORWARD past lessons already completed
## (skipped via the assessment offer or a previous run). No wrap-around: if nothing
## incomplete remains ahead, the track is done. Chapter replays play everything.
func _jump_past_completed_forward() -> void:
	if progress == null or _replay_mode:
		return
	var lesson_ids := TutorialFlow.ids(flow.lessons)
	for i in range(flow.lesson_index, lesson_ids.size()):
		if not progress.is_lesson_completed(lesson_ids[i]) and not progress.is_lesson_skipped(lesson_ids[i]):
			flow.start_at(lesson_ids[i])
			return
	flow.finish_track()


func _start_from_progress() -> void:
	var lesson_ids := TutorialFlow.ids(flow.lessons)
	var next := progress.first_incomplete(lesson_ids) if progress != null else ""
	if next.is_empty():
		next = lesson_ids[0] if not lesson_ids.is_empty() else ""  # all done -> replay from the top
	if next.is_empty() or not flow.start_at(next):
		_finish(false)
		return
	_enter_step()


## Everything that happens when the cursor lands on a step: reset detectors, resolve
## the spotlight target, point the camera where it helps, update the coach mark.
func _enter_step() -> void:
	var step := flow.current_step()
	if step.is_empty():
		return
	var event := int(step.get("event", TutorialFlow.Event.NONE)) as TutorialFlow.Event
	var target := String(step.get("target", TutorialFlow.TARGET_NONE))
	var mask := bool(step.get("mask", false))
	_step_aside = false
	_unit_comes_on_screen = false
	# UI-state events may already be satisfied when the step starts (e.g. the menu is already open) - no fresh
	# edge would ever come, so such a step is done without showing its card.
	if _state_already_satisfied(event):
		_on_event(event)
		return

	# Timed banner step (spec T-06 "read": no gate seam by design) — the step's event fires
	# after its dwell, unless the flow moved on. One timer per entry; superseded timers noop.
	var timed := float(step.get("timed_sec", 0.0))
	if timed > 0.0 and is_inside_tree():
		var timer := get_tree().create_timer(timed)
		_step_timer = timer
		var timed_event := event
		var my_lesson := flow.lesson_index
		var my_step := flow.step_index
		timer.timeout.connect(func() -> void:
			if _step_timer == timer and flow != null and not flow.finished \
					and flow.lesson_index == my_lesson and flow.step_index == my_step:
				_on_event(timed_event))

	if target == TutorialFlow.TARGET_DICE_PANEL and _open_dice.is_valid():
		_open_dice.call()
	if _is_camera_event(event):
		_reset_camera_baselines()
	if target == TutorialFlow.TARGET_UNIT:
		var lone_caster: bool = event in LONE_CASTER_STEPS
		if lone_caster != _lights_lone_caster:
			_lights_lone_caster = lone_caster
			_target_unit = null
		_resolve_target_unit()
		_unit_comes_on_screen = event == TutorialFlow.Event.UNIT_SELECTED or String(step.get("id", "")) == "trail"
		if event == TutorialFlow.Event.UNIT_SELECTED:
			_focus_camera_on_nodes(_target_nodes)
	elif target == TutorialFlow.TARGET_PARKED_MODEL and is_instance_valid(_parked_node):
		_focus_camera_on_nodes([_parked_node])

	if is_instance_valid(_coach):
		var lesson := flow.current_lesson()
		_coach.set_progress_text("LESSON %d/%d · %s — STEP %d/%d" % [
			flow.lesson_index + 1, flow.lesson_count(),
			String(lesson.get("title", "")).to_upper(),
			flow.step_index + 1, flow.step_count()])
		if target == TutorialFlow.TARGET_START_GAME:
			_show_start_prompt()
		else:
			var rect := _resolve_target_rect(target)
			if target == TutorialFlow.TARGET_NONE or rect == Rect2():
				_coach.show_banner(String(step.get("text", "")))
			else:
				_coach.show_step(String(step.get("text", "")), rect, mask)

	step_changed.emit(String(flow.current_lesson().get("id", "")), String(step.get("id", "")))


## Opening the menu changes the hint without advancing the lesson.
func _show_start_prompt() -> void:
	if not is_instance_valid(_coach):
		return
	var prompt := String(flow.current_step().get("text", ""))
	if not _menu_open():
		prompt = "Open the menu at the top left."
	elif _left_panel is ScrollContainer and is_instance_valid(_start_game_button) \
			and _left_panel.is_ancestor_of(_start_game_button):
		(_left_panel as ScrollContainer).ensure_control_visible(_start_game_button)
	var rect := _resolve_target_rect(TutorialFlow.TARGET_START_GAME)
	if rect == Rect2():
		_coach.show_banner(prompt)
	else:
		_coach.show_step(prompt, rect, false)


## Tear down cleanly: stop processing, drop the seams, hide the overlay, report.
## main frees the director node (which frees the overlay child).
func _finish(completed: bool) -> void:
	set_process(false)
	_disconnect_seams()
	if is_instance_valid(_assessment_dialog):
		_assessment_dialog.queue_free()
		_assessment_dialog = null
	if is_instance_valid(_coach):
		_coach.hide_overlay()
	tutorial_finished.emit(completed)


## Smoke/test harness ONLY: complete the current step as if its real event had fired.
func _force_complete_current_step() -> void:
	var step := flow.current_step() if flow != null else {}
	if step.is_empty():
		return
	_on_event(int(step.get("event", TutorialFlow.Event.NONE)) as TutorialFlow.Event)


# ===== Assessment (two questions, asked once) =====

func _show_assessment() -> void:
	_assessment_dialog = ConfirmationDialog.new()
	_assessment_dialog.title = "Welcome to the tutorial"
	_assessment_dialog.ok_button_text = "START"
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", HouseStyle.GAP_SECTION)
	var intro := Label.new()
	intro.text = "Two quick questions so the tutorial fits you:"
	vbox.add_child(intro)
	var rules_check := CheckButton.new()
	rules_check.text = "I know the OnePageRules basics"
	vbox.add_child(rules_check)
	var sim_check := CheckButton.new()
	sim_check.text = "I have used a tabletop simulator before"
	vbox.add_child(sim_check)
	_assessment_dialog.add_child(vbox)
	MenuDialog.style(_assessment_dialog, true)
	_assessment_dialog.confirmed.connect(func() -> void:
		_on_assessment_answered(rules_check.button_pressed, sim_check.button_pressed))
	_assessment_dialog.canceled.connect(func() -> void:
		_start_from_progress())  # not answered -> asked again next time
	add_child(_assessment_dialog)
	_assessment_dialog.popup_centered()


func _on_assessment_answered(knows_rules: bool, used_sim: bool) -> void:
	if progress != null:
		progress.set_assessment(knows_rules, used_sim)
		progress.save_to_disk()
	var offer := TutorialProgress.skip_offer_lessons(used_sim)
	if offer.is_empty():
		_start_from_progress()
		return
	var skip_dialog := ConfirmationDialog.new()
	skip_dialog.title = "Skip the basics?"
	skip_dialog.dialog_text = "You already know your way around a simulator.\nSkip the camera and select/move basics and start with importing armies?"
	skip_dialog.ok_button_text = "SKIP THE BASICS"
	skip_dialog.cancel_button_text = "PLAY EVERYTHING"
	skip_dialog.confirmed.connect(func() -> void:
		if progress != null:
			for lesson_id in offer:
				progress.mark_lesson_skipped(lesson_id)
			progress.save_to_disk()
		_start_from_progress())
	skip_dialog.canceled.connect(func() -> void: _start_from_progress())
	MenuDialog.style(skip_dialog, true)
	add_child(skip_dialog)
	skip_dialog.popup_centered()


# ===== Camera delta detection (W1) =====

func _is_camera_event(event: TutorialFlow.Event) -> bool:
	return event == TutorialFlow.Event.CAMERA_ORBIT \
		or event == TutorialFlow.Event.CAMERA_ZOOM \
		or event == TutorialFlow.Event.CAMERA_PAN


func _reset_camera_baselines() -> void:
	_orbit_acc = 0.0
	_pan_acc = 0.0
	if _camera_pivot != null:
		_prev_yaw = _camera_pivot.rotation.y
		_prev_pivot = _camera_pivot.global_position
	if _camera != null:
		_prev_zoom = _camera.position.length()
		_zoom_base = maxf(_prev_zoom, 0.001)


func _poll_camera(_delta: float) -> void:
	var step := flow.current_step()
	var event := int(step.get("event", TutorialFlow.Event.NONE)) as TutorialFlow.Event
	if not _is_camera_event(event) or _camera_pivot == null:
		return
	match event:
		TutorialFlow.Event.CAMERA_ORBIT:
			var yaw := _camera_pivot.rotation.y
			_orbit_acc += absf(angle_difference(_prev_yaw, yaw))
			_prev_yaw = yaw
			if _orbit_acc >= ORBIT_THRESHOLD_RAD:
				_on_event(TutorialFlow.Event.CAMERA_ORBIT)
		TutorialFlow.Event.CAMERA_ZOOM:
			if _camera != null:
				var zoom := _camera.position.length()
				if absf(zoom - _zoom_base) / _zoom_base >= ZOOM_THRESHOLD_RATIO:
					_on_event(TutorialFlow.Event.CAMERA_ZOOM)
		TutorialFlow.Event.CAMERA_PAN:
			var pos := _camera_pivot.global_position
			_pan_acc += pos.distance_to(_prev_pivot)
			_prev_pivot = pos
			if _pan_acc >= PAN_THRESHOLD_M:
				_on_event(TutorialFlow.Event.CAMERA_PAN)
		_:
			pass


# ===== Polled UI state edges =====

func _init_ui_edges() -> void:
	_prev_menu_open = _menu_open()
	_prev_import_open = _import_open()
	_prev_dock_open = _dock_open()
	_prev_presented = _card_presented()
	_prev_bands_active = _bands_active()


func _poll_ui_edges() -> void:
	var menu_open := _menu_open()
	if menu_open and not _prev_menu_open:
		_on_event(TutorialFlow.Event.MENU_OPENED)
	if menu_open != _prev_menu_open and flow.current_step().get("target") == TutorialFlow.TARGET_START_GAME:
		_show_start_prompt()
	_prev_menu_open = menu_open

	var import_open := _import_open()
	if import_open and not _prev_import_open:
		_on_event(TutorialFlow.Event.IMPORT_OPENED)
	elif _prev_import_open and not import_open:
		_on_event(TutorialFlow.Event.IMPORT_CLOSED)
	_prev_import_open = import_open

	var dock_open := _dock_open()
	if dock_open and not _prev_dock_open:
		_on_event(TutorialFlow.Event.DOCK_OPENED)
	_prev_dock_open = dock_open

	var presented := _card_presented()
	if presented and not _prev_presented:
		_on_event(TutorialFlow.Event.CARD_PRESENTED)
	_prev_presented = presented

	var bands := _bands_active()
	if bands and not _prev_bands_active:
		_on_event(TutorialFlow.Event.BANDS_SHOWN)
	_prev_bands_active = bands

	# Wave 1 (T-04): pinned rulers / G-rings / spell preview are pollable count-or-state
	# getters — edge-detect like the shipped bands poll, no new game signals needed.
	var rulers := _ruler_count()
	if rulers > _prev_ruler_count:
		_on_event(TutorialFlow.Event.RULER_PINNED)
	elif rulers < _prev_ruler_count:
		_on_event(TutorialFlow.Event.RULER_CLEARED)
	_prev_ruler_count = rulers

	var ring := _ring_active()
	if ring and not _prev_ring_active:
		_on_event(TutorialFlow.Event.RANGE_RING_SHOWN)
	_prev_ring_active = ring

	var spell := _spell_preview_active()
	if spell and not _prev_spell_preview:
		_on_event(TutorialFlow.Event.SPELL_RANGE_SHOWN)
	_prev_spell_preview = spell


func _ruler_count() -> int:
	if _pinned_rulers != null and _pinned_rulers.has_method("ruler_count"):
		return int(_pinned_rulers.ruler_count())
	return 0


func _ring_active() -> bool:
	return _range_rings != null and _range_rings.has_method("active_count") \
		and int(_range_rings.active_count()) > 0


func _spell_preview_active() -> bool:
	return _range_rings != null and _range_rings.has_method("has_spell_preview") \
		and bool(_range_rings.has_spell_preview())


func _menu_open() -> bool:
	return _left_panel != null and _left_panel.visible


func _import_open() -> bool:
	return is_instance_valid(_import_dialog) and _import_dialog.visible


func _dock_open() -> bool:
	return _unit_dock != null and _unit_dock.has_method("is_dock_open") and _unit_dock.is_dock_open()


func _card_presented() -> bool:
	return _unit_dock != null and _unit_dock.has_method("get_presented_unit") \
		and _unit_dock.get_presented_unit() != null


func _bands_active() -> bool:
	if _object_manager == null:
		return false
	var bands_controller = _object_manager.get("movement_range_controller")
	return bands_controller != null and bands_controller.active_count() > 0


## True once the game has left DEPLOYMENT for the PLAYING phase (Start Game / both-ready).
func _game_started() -> bool:
	return _army_manager != null and _army_manager.has_method("is_deployment_phase") \
		and not _army_manager.is_deployment_phase()


## For events that reflect a UI STATE (not a gesture): true when the state is already
## reached at step entry, so the step self-completes instead of waiting for an edge.
func _state_already_satisfied(event: TutorialFlow.Event) -> bool:
	match event:
		TutorialFlow.Event.MENU_OPENED:
			return _menu_open()
		TutorialFlow.Event.IMPORT_OPENED:
			return _import_open()
		TutorialFlow.Event.DOCK_OPENED:
			return _dock_open()
		TutorialFlow.Event.CARD_PRESENTED:
			return _card_presented()
		TutorialFlow.Event.BANDS_SHOWN:
			return _bands_active()
		TutorialFlow.Event.GAME_STARTED:
			return _game_started()
		_:
			return false


# ===== Target resolution / spotlight =====

## Pick the tutorial's highlighted unit: the local player's (player 1) unit with the
## most alive models, so the spotlight always has something real to point at. Steps about
## "the lone model with the purple token" light that one.
func _resolve_target_unit() -> void:
	if _target_unit != null and _target_unit.get_alive_count() > 0 and _has_valid_node(_target_nodes):
		return
	_target_unit = null
	_target_nodes = []
	_target_visuals = []
	if _army_manager == null:
		return
	var units = _army_manager.get("game_units")
	if not units is Dictionary:
		return
	var best: GameUnit = null
	var best_rank := Vector2i.ZERO
	for unit in units.values():
		if not unit is GameUnit:
			continue
		if int(unit.unit_properties.get("player_id", 0)) != 1:
			continue
		if unit.get_alive_count() == 0:
			continue
		var rank := Vector2i(int(_lights_lone_caster and unit.models.size() == 1 and unit.is_caster()), unit.get_alive_count())
		if rank > best_rank:
			best = unit
			best_rank = rank
	if best == null:
		return
	_target_unit = best
	for model in best.models:
		if model != null and is_instance_valid(model.node):
			_target_nodes.append(model.node)
	_target_visuals = _collect_visuals(_target_nodes)


## The SECOND highlighted unit (T-02 multi step): the largest own unit that is not the
## primary target — same selection rules as _resolve_target_unit.
func _resolve_second_unit() -> void:
	if _second_unit != null and _second_unit.get_alive_count() > 0 and _has_valid_node(_second_nodes):
		return
	_second_unit = null
	_second_nodes = []
	_second_visuals = []
	if _army_manager == null:
		return
	var units = _army_manager.get("game_units")
	if not units is Dictionary:
		return
	var best: GameUnit = null
	for unit in units.values():
		if not unit is GameUnit or unit == _target_unit:
			continue
		if int(unit.unit_properties.get("player_id", 0)) != 1 or unit.get_alive_count() == 0:
			continue
		if best == null or unit.get_alive_count() > best.get_alive_count():
			best = unit
	if best == null:
		return
	_second_unit = best
	for model in best.models:
		if model != null and is_instance_valid(model.node):
			_second_nodes.append(model.node)
	_second_visuals = _collect_visuals(_second_nodes)


func _has_valid_node(nodes: Array) -> bool:
	for node in nodes:
		if is_instance_valid(node):
			return true
	return false


## All VisualInstance3D under the given nodes (cached per step; AABBs are then
## projected per frame without walking the tree again).
func _collect_visuals(nodes: Array) -> Array[VisualInstance3D]:
	var result: Array[VisualInstance3D] = []
	for node in nodes:
		if not is_instance_valid(node):
			continue
		var stack: Array[Node] = [node]
		while not stack.is_empty():
			var current: Node = stack.pop_back()
			if current is VisualInstance3D:
				result.append(current)
			for child in current.get_children():
				stack.append(child)
	return result


func _resolve_target_rect(target: String) -> Rect2:
	match target:
		TutorialFlow.TARGET_UNIT:
			return _project_visuals(_target_visuals, _target_nodes)
		TutorialFlow.TARGET_SECOND_UNIT:
			_resolve_second_unit()
			return _project_visuals(_second_visuals, _second_nodes)
		TutorialFlow.TARGET_PARKED_MODEL:
			var parked: Array[Node3D] = []
			if is_instance_valid(_parked_node):
				parked.append(_parked_node)
			return _project_visuals(_parked_visuals, parked)
		TutorialFlow.TARGET_HAMBURGER:
			return _control_rect(_hamburger)
		TutorialFlow.TARGET_IMPORT_BUTTON:
			return _control_rect(_import_button)
		TutorialFlow.TARGET_DICE_PANEL:
			return _control_rect(_dice_panel)
		TutorialFlow.TARGET_DOCK_TAB:
			return _dock_rect("tab_rect")
		TutorialFlow.TARGET_DOCK_STRIP:
			return _dock_rect("strip_rect")
		TutorialFlow.TARGET_PRESENTED_CARD:
			return _dock_rect("presented_rect")
		TutorialFlow.TARGET_START_GAME:
			return _control_rect(_start_game_button if _menu_open() else _hamburger)
		_:
			return Rect2()


func _control_rect(control: Control) -> Rect2:
	return control.get_global_rect() if (control != null and control.visible) else Rect2()


func _dock_rect(method: String) -> Rect2:
	if _unit_dock == null or not _unit_dock.has_method(method):
		return Rect2()
	return _unit_dock.call(method)


func _bring_target_unit_on_screen() -> void:
	if not _unit_comes_on_screen or _target_nodes.is_empty():
		return
	if _camera_pivot != null and _camera_pivot.has_method("is_held") and _camera_pivot.is_held():
		return
	_unit_comes_on_screen = false
	var rect := _resolve_target_rect(TutorialFlow.TARGET_UNIT)
	if rect == Rect2() or not get_viewport().get_visible_rect().has_point(rect.get_center()):
		_focus_camera_on_nodes(_target_nodes)


## Keep the spotlight glued to a moving/animating target (dragged unit, tweening dock).
## While the radial menu or a dialog it opened is visible, the card steps aside to the top
## like a targetless step; once everything is closed the step returns to its target.
func _track_spotlight() -> void:
	if not is_instance_valid(_coach) or not _coach.visible:
		return
	var step := flow.current_step()
	var target := String(step.get("target", TutorialFlow.TARGET_NONE))
	_coach.window_rect = _open_window_rect()
	if target == TutorialFlow.TARGET_NONE or target == TutorialFlow.TARGET_START_GAME:
		return
	if _card_steps_aside():
		if not _step_aside:
			_step_aside = true
			_coach.show_banner(String(step.get("text", "")))
		return
	if _step_aside:
		_step_aside = false
		var restored := _resolve_target_rect(target)
		if restored == Rect2():
			_coach.show_banner(String(step.get("text", "")))
		else:
			_coach.show_step(String(step.get("text", "")), restored, bool(step.get("mask", false)))
		return
	var rect := _resolve_target_rect(target)
	if rect != Rect2():
		_coach.set_target_rect(rect)


## Let the player read and use the menu or window until it closes.
func _card_steps_aside() -> bool:
	var menu: Variant = null
	if is_instance_valid(_radial_controller):
		menu = _radial_controller.get("radial_menu")
	if not is_instance_valid(menu):
		menu = _radial_menu
	if is_instance_valid(menu) and menu.has_method("is_open") and bool(menu.is_open()):
		return true
	return _coach.window_rect.has_area()


func _open_window_rect() -> Rect2:
	for dialog in [_wounds_dialog, _casts_dialog, _marker_dialog]:
		if is_instance_valid(dialog) and dialog is CanvasItem and dialog.is_visible_in_tree():
			var panel := dialog.get_node_or_null("Panel") as Control
			if panel != null:
				return panel.get_global_rect()
	if is_instance_valid(_battle_log_panel) and _battle_log_panel.is_open() and _battle_log_panel.is_visible_in_tree():
		return _battle_log_panel.get_global_rect()
	return Rect2()


## Project the cached model visuals to one merged screen rect (their real AABBs — the
## T0 fixed-extents box is retired). Falls back to the node origins when a model has
## no visuals yet (e.g. its GLB is still streaming in).
func _project_visuals(visuals: Array[VisualInstance3D], fallback_nodes: Array) -> Rect2:
	if _camera == null:
		return Rect2()
	var mn := Vector2(INF, INF)
	var mx := Vector2(-INF, -INF)
	var found := false
	for vi in visuals:
		if not is_instance_valid(vi):
			continue
		var aabb: AABB = vi.global_transform * vi.get_aabb()
		for i in 8:
			var world := aabb.get_endpoint(i)
			if _camera.is_position_behind(world):
				continue
			var screen := _camera.unproject_position(world)
			mn = mn.min(screen)
			mx = mx.max(screen)
			found = true
	if not found:
		for node in fallback_nodes:
			if not is_instance_valid(node):
				continue
			var world: Vector3 = node.global_position
			if _camera.is_position_behind(world):
				continue
			var screen := _camera.unproject_position(world)
			mn = mn.min(screen - Vector2(SPOTLIGHT_MIN_PX, SPOTLIGHT_MIN_PX) * 0.5)
			mx = mx.max(screen + Vector2(SPOTLIGHT_MIN_PX, SPOTLIGHT_MIN_PX) * 0.5)
			found = true
	if not found:
		return Rect2()
	var rect := Rect2(mn, mx - mn)
	if rect.size.x < SPOTLIGHT_MIN_PX or rect.size.y < SPOTLIGHT_MIN_PX:
		var grow_x := maxf(0.0, (SPOTLIGHT_MIN_PX - rect.size.x) * 0.5)
		var grow_y := maxf(0.0, (SPOTLIGHT_MIN_PX - rect.size.y) * 0.5)
		rect = rect.grow_individual(grow_x, grow_y, grow_x, grow_y)
	return rect


func _focus_camera_on_nodes(nodes: Array) -> void:
	if _camera_pivot == null or not _camera_pivot.has_method("focus_on"):
		return
	var sum := Vector3.ZERO
	var count := 0
	for node in nodes:
		if is_instance_valid(node):
			sum += node.global_position
			count += 1
	if count > 0:
		_camera_pivot.focus_on(sum / count)
