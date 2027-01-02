extends Control
## Map Layout Editor - Top-down view with 3" grid for terrain type assignment
## OPR terrain recommendations are displayed in real-time

signal layout_closed
## The Auto-Generate button has laid out the table.
signal layout_generated
## Wave-3 tutorial seam: the editor became visible (main sets .visible — this names the edge).
signal editor_opened
signal layout_updated(grid_cells: Dictionary, table_size: Vector2, rotation: float,
	wall_segments: Array, placed_objects: Array)

# Terrain types with their properties
enum TerrainType {
	NONE,
	RUINS,      # 6" tall, Cover + Walls Impassable, can see in/out but not through
	FOREST,     # 3.4" tall, Difficult + Cover, can see in/out but not through
	CONTAINER,  # 2.5" tall, Impassable + Blocking, can fly over but not land
	DANGEROUS   # Open, Dangerous (Minefields, Acid, Radiation)
}

const TERRAIN_COLORS := {
	TerrainType.NONE: Color(0.2, 0.2, 0.2, 0.3),
	TerrainType.RUINS: Color(0.3, 0.5, 0.8, 0.6),      # Blue
	TerrainType.FOREST: Color(0.2, 0.6, 0.2, 0.6),    # Green
	TerrainType.CONTAINER: Color(0.6, 0.4, 0.2, 0.6), # Brown/Orange
	TerrainType.DANGEROUS: Color(0.8, 0.2, 0.2, 0.6)  # Red
}

const TERRAIN_NAMES := {
	TerrainType.NONE: "Erase",
	TerrainType.RUINS: "Ruins",
	TerrainType.FOREST: "Forest",
	TerrainType.CONTAINER: "Container",
	TerrainType.DANGEROUS: "Dangerous"
}

## The label a terrain type carries on the table's game system: the CONTAINER type
## (Impassable + Sight Blocking) is a "Container" on a grimdark table and a "Blocker" on a fantasy one. The type id, the
## button name and the rules text stay the same; only the label differs.
static func terrain_label(type: int, system: String) -> String:
	if type == TerrainType.CONTAINER and GameSystem.setting(system) == GameSystem.SETTING_FANTASY:
		return "Blocker"
	return TERRAIN_NAMES[type]


## Elevation program: the tooltips name each piece's REAL height in inches instead of the old Asgard
## height CATEGORY. Every piece used to read "Height 5", which said nothing about what a model on the
## table can actually see over — and the sight truth no longer uses categories at all. The numbers come
## from TerrainRules.volume_height_inches, the one place the heights are declared.
const TERRAIN_DESCRIPTIONS := {
	TerrainType.RUINS: "6\" tall, Cover + Unstable\nWalls: Impassable (blue lines)\nUnstable: over 6\" of movement into or through it counts as Dangerous",
	TerrainType.FOREST: "3.4\" tall, Difficult + Cover + Dense\nCan see in/out, not through",
	TerrainType.CONTAINER: "2.5\" tall, Impassable + Sight Blocking\nCan fly over, cannot land",
	TerrainType.DANGEROUS: "Open, Dangerous\n(Minefields/Acid/Radiation)"
}

const GRID_SIZE_INCHES := 3.0
const INCHES_TO_METERS := 0.0254
const MapPieceData := preload("res://scripts/map_piece_data.gd")
const REFUSED_FILE := "This layout file cannot be read. Nothing was changed."

# Core Rules p. 1, The Battlefield (v3.6.1); Age of Fantasy: Regiments Advanced Rules 3.6.1 sets aofr's terrain minimum.
const TERRAIN_MINIMUM := {"gf": 15, "aof": 15, "gff": 20, "aofs": 20, "aofr": 15}

# Deployment zone types (must match terrain_overlay.gd)
# NOTE: Only FRONT_LINE is from OPR free rules.
# Other deployment types are behind OPR's paywall.
enum DeploymentType {
	NONE = 0,
	FRONT_LINE = 1,  # 12" from long edges (OPR free rule)
	CUSTOM = 2       # Custom polygon zones defined by user
}

# Custom zone editing state
var custom_zone_editing := false
var _custom_zone_stale_p1 := false  ## an old zone is kept on screen until the first new vertex replaces it
var _custom_zone_stale_p2 := false
var custom_zone_current_player := 1  # 1 or 2
# Vertices stored as FLOAT coordinates for precise boundary placement
# This allows vertices to be placed exactly at grid-boundary intersections
var custom_zone_vertices_p1: Array[Vector2] = []  # Precise positions
var custom_zone_vertices_p2: Array[Vector2] = []

# Vertex dragging state
var _dragging_vertex := false
var _dragging_player := 0  # 1 or 2
var _dragging_index := -1
const VERTEX_CLICK_RADIUS := 10.0  # Pixels for vertex selection

var table_size_feet := Vector2(6, 4)  # Default 6x4 table
var grid_rotation_degrees := 0.0
var grid_cells := {}  # Dictionary[Vector2i, TerrainType]
var selected_terrain_type := TerrainType.RUINS  # the eraser is never pre-selected
var is_painting := false
## Mirror placement across the table centre: terrain, objectives and custom deployment zones.
## One state shown by the toggle on each of the three tabs; a set from anywhere updates all of them.
var point_symmetry_enabled := false:
	set(value):
		point_symmetry_enabled = value
		_sync_symmetry_checks()
var _symmetry_checks: Array[CheckBox] = []  # the Terrain / Objectives / Deployment toggles

# ==============================================================================
# WALL & OBJECT DATA (modulares Terrain)
# ==============================================================================

## Editor modes: paint free cells, place walls on edges, drop complete prefab pieces,
## or select/move/rotate already-placed pieces.
enum EditorMode { PAINT_CELLS, PLACE_WALLS, PLACE_PREFAB, MOVE_PIECES }
var editor_mode := EditorMode.PLACE_PREFAB  # the modular pieces are what the 3D table renders

## Selected canonical prefab key for one-click placement (see terrain_prefabs.gd)
var selected_prefab_key := ""

## Live preview state while in PLACE_PREFAB mode (ghost piece at the cursor).
var _preview_cell := Vector2i.ZERO
var _preview_rotation := 0       # 0/90/180/270, cycled with R
var _preview_flip := false       # mirrored wall-L, toggled with F
var _preview_active := false     # true while the cursor is over the grid
var _terrain_tab_open := true    # the Terrain tab is the one shown: only there do the terrain tools place anything

## Selected / dragged placed piece (MOVE_PIECES mode).
var _selected_piece_id := -1
var _dragging_piece := false
var _drag_pushed := false           # undo snapshot taken for the current drag?
var _drag_grab_offset := Vector2i.ZERO  # piece.origin - grabbed cell

## A wall segment on a cell edge
## edge_cell: Cell the wall is attached to
## edge_side: 0=North, 1=East, 2=South, 3=West
## wall_key: Key matching terrain theme wall definition
## length_inches: 3.0 or 1.0
## sub_position: For 1"-segments, position 0/1/2 within the 3"-edge
var wall_segments: Array[Dictionary] = []

## Selected wall variant key for placement
var selected_wall_key := ""

## Placed objects (trees, containers, dangerous hazards). DERIVED — see below.
## Each entry: {object_key: String, cell: Vector2i, offset: Vector2, object_type: String}
var placed_objects: Array[Dictionary] = []

# ------------------------------------------------------------------------------
# Piece-identity model — the SOURCE OF TRUTH. grid_cells / wall_segments /
# placed_objects above are DERIVED from these via _rebuild_derived() so that whole
# pieces can be moved / rotated / deleted while the 3D renderer + multiplayer keep
# consuming the flat derived data unchanged.
# ------------------------------------------------------------------------------
## Placed prefab pieces: {id, prefab_key, origin: Vector2i, rotation:int, flip:bool, seed:int}
var placed_pieces: Array[Dictionary] = []
var _next_piece_id := 1
## Free-painted cells (PAINT_CELLS mode): Vector2i -> TerrainType
var free_cells: Dictionary = {}
## Manually placed wall segments (PLACE_WALLS mode)
var free_walls: Array[Dictionary] = []
## The map of a saved game or of the host, as it came: {cells, objects}. Its cells and walls are free ones from then on; its
## trees, containers and markers have no piece that makes them, so they stand while the terrain under them is this one.
var loaded_map := {}

## Undo / redo snapshot stacks of {pieces, free_cells, free_walls}
var _undo_stack: Array[Dictionary] = []
var _stroke_snapshot: Dictionary = {}
var _redo_stack: Array[Dictionary] = []
var _rotation_gesture_snapshot: Dictionary = {}
var _rotation_gesture_active := false
const UNDO_LIMIT := 50
## The live owners of the markers, same order as mission_objectives (set by Main); a snapshot stores them.
var objective_owners_provider: Callable = Callable()
var _restored_objective_owners: Variant = null

## Available wall variants for manual edge placement (a single procedural default)
var available_walls: Array[Dictionary] = []

# Zoom and pan settings
var zoom_level := 1.0
const ZOOM_MIN := 0.5
const ZOOM_MAX := 3.0
const ZOOM_STEP := 0.1

# Pan offset (in unzoomed pixels, relative to grid center)
var pan_offset := Vector2.ZERO
var _is_panning := false
var _last_pan_pos := Vector2.ZERO

# Cached snap points (calculated during grid drawing, used for snapping)
# Each entry is {screen_pos: Vector2, inch_pos: Vector2} - floats for precision
var _cached_boundary_snap_points: Array[Dictionary] = []
var _snap_points_valid := false

# Deployment zones
var deployment_type := DeploymentType.NONE
var show_deployment_zones := false

## The generated board under the grid while the setup places zones or objectives on it (GeneratedBoard.tiers); {} = none.
## Drawn only - never saved, never painted on.
var board_underlay: Dictionary = {}:
	set(value):
		board_underlay = value
		if grid_container:
			grid_container.queue_redraw()
## That board's rendered top-down picture (the setup's TablePreviewRender) once it is ready; null = the schematic of
## `board_underlay` stays as the placeholder. Drawn only, under the grid, zones and objectives.
var board_render: Texture2D = null:
	set(value):
		board_render = value
		if grid_container:
			grid_container.queue_redraw()

# Mission objectives - positions stored in table-centred 1" coordinates (Vector2 for precision)
var mission_objectives: Array[Vector2] = []  # Table-centred inches (world metres / 0.0254)
var objectives_editing := false  # Whether we're in objective placement mode
var _editing_for_question := false   # the defender question switched that mode on itself
var relic_drop_active := false
var relic_drop_centre := Vector2.ZERO
var relic_drop_radius_in := 0.0
var relic_drop_reach_in := 1.0
signal relic_drop_chosen(world_pos: Vector3)
signal relic_drop_refused
## D14.4 (VIP Escort, maintainer choice B): the human defender's ONE click inside any 6" edge band
## sets the starting spot. The rules core records the nearest edge.
var vip_pick_active := false
const VIP_BAND_IN := 6.0
signal vip_spot_chosen(spot_in: Vector2)   # table-centred inches
signal vip_pick_refused
## D12a-2: the defender's pick of the relic and the trap among the markers (two clicks).
var marker_pick_active := false
signal marker_picked(index: int)
signal marker_pick_refused
var defender_marker_target := 0
signal defender_markers_done(auto: bool)
signal defender_markers_refused(placed: int, required: int, delta: int)

# Signal to notify terrain_overlay of objectives changes
signal objectives_changed(objectives: Array)
signal objective_moved(line: String)
## The player picked another game system in the editor's "Game system" row; Main decides (it refuses while a list is on the table).
signal system_requested(system_id: String)

# Signal to notify terrain_overlay of deployment changes
signal deployment_type_changed(type: int)

const GUEST_LOCK_TOOLTIP := "Only the host edits the map."
const GRID_LOCKED_TEXT := "The grid turns only before the battle."
const PICK_LOCKED_TEXT := "The grid turns again after the pick."
var _guest_locked := false
var _grid_locked := false
var _guest_lock_saved: Array[Dictionary] = []
var _system_locked_reason := ""

@onready var grid_container: Control = %GridContainer
@onready var rotation_slider: HSlider = %RotationSlider
@onready var rotation_label: Label = %RotationLabel
@onready var terrain_buttons: VBoxContainer = %TerrainButtons
@onready var stats_label: Label = %StatsLabel
@onready var recommendations_label: Label = %RecommendationsLabel
@onready var close_button: Button = %CloseButton
@onready var clear_button: Button = %ClearButton
@onready var save_button: Button = %SaveButton
@onready var load_button: Button = %LoadButton
@onready var symmetry_check: CheckBox = %SymmetryCheck
@onready var autogen_button: Button = %AutoGenButton
@onready var deployment_check: CheckBox = %DeploymentCheck
@onready var deployment_type_option: OptionButton = %DeploymentTypeOption
@onready var save_file_dialog: FileDialog = %SaveFileDialog
@onready var load_file_dialog: FileDialog = %LoadFileDialog

# Objectives UI (created programmatically)
var _objectives_panel: VBoxContainer = null
var _objectives_toggle_btn: Button = null
var _objectives_clear_btn: Button = null
var _objectives_status_label: Label = null
var _objectives_warning_label: Label = null
var _defender_ui: Dictionary = {}

# Modular Terrain UI (prefab palette, walls, undo/redo)
var _modular_terrain_panel: VBoxContainer = null
var _prefab_option_btn: OptionButton = null
var _mode_buttons: Dictionary = {}  # EditorMode -> segment Button (one visible button per mode)
var _mode_hint: HFlowContainer = null  # one muted line naming the keys and mouse of the current mode
var _wall_option_btn: OptionButton = null
var _prefab_row: HBoxContainer = null  # field_row holding the piece dropdown (hidden outside Place mode)
var _wall_row: HBoxContainer = null
var _undo_btn: Button = null
var _redo_btn: Button = null
var _modular_status_label: Label = null
var _guideline_rows: VBoxContainer = null
var _table_notice: Label = null  # one line after a table-size change cleared the map


func _ready() -> void:
	HouseStyle.apply(self)
	close_button.pressed.connect(_on_close_pressed)
	clear_button.pressed.connect(_on_clear_pressed)
	rotation_slider.value_changed.connect(_on_rotation_changed)
	rotation_slider.drag_started.connect(_on_rotation_drag_started)
	rotation_slider.drag_ended.connect(_on_rotation_drag_ended)

	if save_button:
		save_button.pressed.connect(_on_save_pressed)
	if load_button:
		load_button.pressed.connect(_on_load_pressed)
	if symmetry_check:
		symmetry_check.toggled.connect(_on_symmetry_toggled)
	if autogen_button:
		autogen_button.pressed.connect(_on_autogen_pressed)
		visibility_changed.connect(_refresh_terrain_labels)
	if deployment_check:
		deployment_check.toggled.connect(_on_deployment_toggled)
	# File dialogs are Windows (they do not inherit this root's theme): give them the house look too
	for dlg: FileDialog in [save_file_dialog, load_file_dialog]:
		if dlg:
			dlg.theme = HouseStyle.theme()
	# The engine rewrites a FileDialog title when its mode is applied; pin the English titles
	if save_file_dialog:
		save_file_dialog.title = "Save Terrain Layout"
	if load_file_dialog:
		load_file_dialog.title = "Load Terrain Layout"
	if save_file_dialog:
		save_file_dialog.file_selected.connect(_on_save_file_selected)
	if load_file_dialog:
		load_file_dialog.file_selected.connect(_on_load_file_selected)

	# Setup deployment zone type selection
	_setup_deployment_type_option()

	# Setup objectives UI (replaces the ObjectivesCheck checkbox)
	_setup_objectives_ui()

	_setup_terrain_buttons()
	_setup_system_row()
	_setup_modular_terrain_ui()
	_setup_tabs()
	_setup_defender_marker_banner()
	_style_header_chrome()
	_update_stats()
	_update_recommendations()


## A guest has no editing rights: the map belongs to the host while this player is a guest.
func set_guest_locked(locked: bool) -> void:
	if locked == _guest_locked:
		return
	_guest_locked = locked
	if locked:
		_end_custom_zone_drawing()
		_guest_lock_saved.clear()
		for c: Control in _guest_lock_controls():
			var key := "disabled" if c is BaseButton else "editable"
			_guest_lock_saved.append({"control": c, "key": key, "value": c.get(key), "tooltip": c.tooltip_text})
			c.set(key, key == "disabled")
			c.tooltip_text = GUEST_LOCK_TOOLTIP
	else:
		for entry: Dictionary in _guest_lock_saved:
			var c := entry["control"] as Control
			if is_instance_valid(c):
				c.set(str(entry["key"]), entry["value"])
				c.tooltip_text = str(entry["tooltip"])
		_guest_lock_saved.clear()
		set_grid_locked(_grid_locked)
		_update_undo_redo_buttons()
		_sync_symmetry_checks()
		if _system_option:
			_system_option.disabled = not _system_locked_reason.is_empty()
			_system_option.tooltip_text = _system_locked_reason if not _system_locked_reason.is_empty() else "The game system of this table: it sets the terrain, boards and army lists on offer. A change never removes pieces already placed."


func _guest_lock_controls() -> Array[Control]:
	var out: Array[Control] = []
	for b: Control in [save_button, load_button, clear_button]:
		if b != null:
			out.append(b)
	var panel := get_node_or_null("MarginContainer/VBox/MainContent/LeftPanelContainer/LeftPanelScroll/LeftPanel")
	if panel != null:
		for node: Node in panel.find_children("*", "Control", true, false):
			var c := node as Control
			if c is BaseButton or c is Slider or c is SpinBox or c is LineEdit:
				out.append(c)
	return out


## Dress the scene-defined header in the house style: theme on the root, variants on title + buttons.
func _style_header_chrome() -> void:
	var title := get_node_or_null("MarginContainer/VBox/Header/Title") as Label
	if title:
		title.theme_type_variation = HouseStyle.EYEBROW
	var header := get_node_or_null("MarginContainer/VBox/Header")
	if header:
		header.add_theme_constant_override("separation", HouseStyle.GAP_SECTION)
	var bg := get_node_or_null("Background") as ColorRect
	if bg:
		bg.color = HouseStyle.SHEET_FILL

	if save_button:
		save_button.theme_type_variation = HouseStyle.PRIMARY
	if load_button:
		load_button.theme_type_variation = HouseStyle.BUTTON
	if clear_button:
		clear_button.theme_type_variation = HouseStyle.DANGER_BUTTON
	if close_button:
		close_button.theme_type_variation = HouseStyle.ICON
	var terrain_label := find_child("TerrainLabel", true, false) as Label
	if terrain_label:
		terrain_label.theme_type_variation = HouseStyle.EYEBROW
	if rotation_label:
		rotation_label.theme_type_variation = HouseStyle.CAPTION
	if autogen_button:
		autogen_button.theme_type_variation = HouseStyle.PRIMARY
		autogen_button.custom_minimum_size = Vector2(0, HouseStyle.H_ACTION)

	# Migrate the scene-defined left-panel labels to token greys/whites + amber accents.
	# These scene nodes have been reparented into tabs by _setup_tabs(), so search the
	# whole subtree recursively rather than by a flat child name.
	var left_panel := get_node_or_null(
		"MarginContainer/VBox/MainContent/LeftPanelContainer/LeftPanelScroll/LeftPanel")
	if left_panel:
		var deploy_label := left_panel.find_child("DeploymentLabel", true, false) as Label
		if deploy_label:
			deploy_label.theme_type_variation = HouseStyle.EYEBROW


## Reorganize the flat left panel into Terrain / Objectives / Deployment tabs.
## Reparents the existing scene + code-built controls into a TabContainer.
func _setup_tabs() -> void:
	var left_panel := terrain_buttons.get_parent()
	if not left_panel:
		return

	var tabs := VBoxContainer.new()
	tabs.name = "EditorTabs"
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_theme_constant_override("separation", HouseStyle.GAP_ROW)

	var gelaende := VBoxContainer.new()
	gelaende.name = "TabTerrain"
	gelaende.add_theme_constant_override("separation", 8)
	var ziele := VBoxContainer.new()
	ziele.name = "TabObjectives"
	ziele.add_theme_constant_override("separation", 8)
	var aufstellung := VBoxContainer.new()
	aufstellung.name = "TabDeployment"
	aufstellung.add_theme_constant_override("separation", 8)

	# Three segment buttons switch which body is visible (exactly one selected).
	var bodies: Array[VBoxContainer] = [gelaende, ziele, aufstellung]
	var tab_row := HBoxContainer.new()
	tab_row.name = "TabRow"
	tab_row.add_theme_constant_override("separation", HouseStyle.GAP_CONTROL)
	var tab_buttons: Array[Button] = []
	for spec in [["Terrain", "TabTerrainButton"], ["Objectives", "TabObjectivesButton"], ["Deployment", "TabDeploymentButton"]]:
		var tb := HouseStyle.button(spec[0], HouseStyle.SEGMENT)
		tb.name = spec[1]
		tab_row.add_child(tb)
		tab_buttons.append(tb)
	for i in 3:
		tab_buttons[i].pressed.connect(func() -> void:
			for j in 3:
				HouseStyle.set_selected(tab_buttons[j], j == i)
				bodies[j].visible = (j == i)
			_terrain_tab_open = i == 0
			if not _terrain_tab_open and _preview_active:   # no terrain piece follows the cursor on another tab
				_preview_active = false
				if grid_container:
					grid_container.queue_redraw())
	tabs.add_child(tab_row)
	tabs.add_child(gelaende)
	tabs.add_child(ziele)
	tabs.add_child(aufstellung)
	left_panel.add_child(tabs)
	tab_buttons[0].pressed.emit()

	var into := func(tab: VBoxContainer, node: Node) -> void:
		if node and is_instance_valid(node) and node.get_parent() == left_panel:
			node.reparent(tab)

	# Terrain: terrain placement tools
	into.call(gelaende, left_panel.get_node_or_null("SystemRow"))   # the game system row heads the terrain tab
	into.call(gelaende, left_panel.get_node_or_null("TerrainLabel"))
	into.call(gelaende, terrain_buttons)
	into.call(gelaende, _modular_terrain_panel)
	into.call(gelaende, left_panel.get_node_or_null("RotationLabel"))
	into.call(gelaende, left_panel.get_node_or_null("RotationSlider"))
	into.call(gelaende, left_panel.get_node_or_null("SymmetryCheck"))
	into.call(gelaende, left_panel.get_node_or_null("AutoGenButton"))
	into.call(gelaende, left_panel.get_node_or_null("StatsLabel"))
	into.call(gelaende, left_panel.get_node_or_null("RecommendationsLabel"))
	_build_stats_card(gelaende)

	# Missionsziele: objectives (the ObjectivesCheck was replaced by this panel)
	into.call(ziele, _objectives_panel)
	ziele.add_child(_symmetry_check_copy("SymmetryCheckObjectives"))

	# Aufstellung: deployment zones + custom zone editor
	into.call(aufstellung, left_panel.get_node_or_null("DeploymentLabel"))
	into.call(aufstellung, left_panel.get_node_or_null("DeploymentTypeRow"))
	into.call(aufstellung, left_panel.get_node_or_null("DeploymentCheck"))
	aufstellung.add_child(_symmetry_check_copy("SymmetryCheckDeployment"))
	into.call(aufstellung, _custom_zone_panel)

	if symmetry_check:
		_symmetry_checks.push_front(symmetry_check)
	_sync_symmetry_checks()

	# Drop the now-loose separators left behind in the panel
	for child in left_panel.get_children():
		if child != tabs and child is HSeparator:
			child.queue_free()


## Setup the deployment zone type option button
func _setup_deployment_type_option() -> void:
	if not deployment_type_option:
		return

	# Clear existing items
	deployment_type_option.clear()

	# Add deployment zone types (matching terrain_overlay.gd DeploymentType enum)
	deployment_type_option.add_item("None", 0)
	deployment_type_option.add_item("Front Line (12\")", 1)  # Standard OPR free rule
	deployment_type_option.add_item("Custom Zones", 2)  # User-defined polygon zones

	# Select current type
	deployment_type_option.selected = deployment_type

	# Connect signal
	deployment_type_option.item_selected.connect(_on_deployment_type_selected)

	# Setup custom zone UI (initially hidden)
	_setup_custom_zone_ui()

	# The type dropdown sits in a captioned house row (after the zone UI found its parent panel)
	var panel := deployment_type_option.get_parent()
	var idx := deployment_type_option.get_index()
	panel.remove_child(deployment_type_option)
	var row := HouseStyle.field_row("Zones", deployment_type_option)
	row.name = "DeploymentTypeRow"
	panel.add_child(row)
	panel.move_child(row, idx)


## Handle deployment zone type selection
func _on_deployment_type_selected(index: int, from_user := true, silent := false) -> void:
	if from_user and index != deployment_type:
		_push_undo()
	# Setup also changes the deployment without a click in this dropdown.
	if deployment_type_option:
		deployment_type_option.select(index)
	deployment_type = index
	if not silent:
		deployment_type_changed.emit(index)

	# Auto-show deployment zones when a type is selected
	if index > 0:
		show_deployment_zones = true
		if deployment_check:
			deployment_check.button_pressed = true
	else:
		show_deployment_zones = false
		if deployment_check:
			deployment_check.button_pressed = false

	# Show/hide custom zone UI
	_update_custom_zone_ui_visibility()

	grid_container.queue_redraw()


# ============================================================================
# Custom Deployment Zone Editing
# ============================================================================

var _custom_zone_panel: VBoxContainer = null
var _custom_zone_start_btn: Button = null
var _custom_zone_confirm_btn: Button = null
var _custom_zone_cancel_btn: Button = null
var _custom_zone_clear_btn: Button = null
var _custom_zone_status_label: Label = null


## Setup custom zone editing UI
func _setup_custom_zone_ui() -> void:
	# Find the LeftPanel to add custom zone controls
	var left_panel = deployment_type_option.get_parent()
	if not left_panel:
		return

	# Create custom zone panel (after DeploymentCheck)
	_custom_zone_panel = VBoxContainer.new()
	_custom_zone_panel.name = "CustomZonePanel"
	_custom_zone_panel.visible = false

	# Find DeploymentCheck and insert after it
	var deploy_check_idx = deployment_check.get_index()
	left_panel.add_child(_custom_zone_panel)
	left_panel.move_child(_custom_zone_panel, deploy_check_idx + 1)

	# Status label
	_custom_zone_status_label = HouseStyle.label("Click grid to add zone vertices", HouseStyle.CAPTION)
	_custom_zone_panel.add_child(_custom_zone_status_label)

	# Button container
	var btn_row := HouseStyle.button_row(["Start Drawing", "Confirm", "Clear"], HouseStyle.BUTTON, 36)
	_custom_zone_panel.add_child(btn_row)

	# Start button (the one main action of this panel)
	_custom_zone_start_btn = btn_row.get_child(0)
	_custom_zone_start_btn.theme_type_variation = HouseStyle.PRIMARY
	_custom_zone_start_btn.pressed.connect(_on_custom_zone_start)

	# Confirm button
	_custom_zone_confirm_btn = btn_row.get_child(1)
	_custom_zone_confirm_btn.disabled = true
	_custom_zone_confirm_btn.pressed.connect(_on_custom_zone_confirm)

	# Clear button
	_custom_zone_clear_btn = btn_row.get_child(2)
	_custom_zone_clear_btn.pressed.connect(_on_custom_zone_clear)


## Update visibility of custom zone UI based on deployment type
func _update_custom_zone_ui_visibility() -> void:
	if _custom_zone_panel:
		_custom_zone_panel.visible = (deployment_type == DeploymentType.CUSTOM)


## Start custom zone drawing. Existing zones stay visible until the first NEW vertex replaces them.
func _on_custom_zone_start() -> void:
	custom_zone_editing = true
	custom_zone_current_player = 1
	_custom_zone_stale_p1 = true
	_custom_zone_stale_p2 = point_symmetry_enabled

	if point_symmetry_enabled:
		_custom_zone_status_label.text = "Drawing zones (symmetric)... (at least 3 points)"
	else:
		_custom_zone_status_label.text = "Drawing Player 1 zone... (at least 3 points)"

	_custom_zone_start_btn.disabled = true
	_sync_symmetry_checks()  # the toggles are locked exactly while a zone is drawn
	_custom_zone_confirm_btn.disabled = true

	grid_container.queue_redraw()


## Vertices the zone being drawn really has (a kept old zone does not count until replaced).
func _custom_zone_current_count() -> int:
	if point_symmetry_enabled or custom_zone_current_player == 1:
		return 0 if _custom_zone_stale_p1 else custom_zone_vertices_p1.size()
	return 0 if _custom_zone_stale_p2 else custom_zone_vertices_p2.size()


## Confirm current zone and move to next (or finish)
func _on_custom_zone_confirm() -> void:
	if _custom_zone_current_count() < 3:
		_custom_zone_status_label.text = "Need at least 3 points"
		return
	if point_symmetry_enabled:
		# Symmetric mode - both zones done at once
		custom_zone_editing = false
		_custom_zone_status_label.text = "Custom zones defined!"
		_finish_custom_zone_editing()
	else:
		# Asymmetric mode
		if custom_zone_current_player == 1:
			# Move to player 2
			custom_zone_current_player = 2
			_custom_zone_stale_p2 = true
			_custom_zone_confirm_btn.disabled = true
			_custom_zone_status_label.text = "Drawing Player 2 zone... (at least 3 points)"
		else:
			# Done with both
			custom_zone_editing = false
			_custom_zone_status_label.text = "Custom zones defined!"
			_finish_custom_zone_editing()

	grid_container.queue_redraw()


## Finish custom zone editing
func _finish_custom_zone_editing() -> void:
	_custom_zone_start_btn.disabled = false
	_sync_symmetry_checks()  # the toggles are locked exactly while a zone is drawn
	_custom_zone_confirm_btn.disabled = true

	# Emit signal to update terrain_overlay with custom zones
	deployment_type_changed.emit(DeploymentType.CUSTOM)


## Clear all custom zone vertices
func _on_custom_zone_clear() -> void:
	if not custom_zone_vertices_p1.is_empty() or not custom_zone_vertices_p2.is_empty() \
			or custom_zone_editing or _custom_zone_stale_p1 or _custom_zone_stale_p2:
		_push_undo()
	custom_zone_vertices_p1.clear()
	custom_zone_vertices_p2.clear()
	custom_zone_editing = false
	custom_zone_current_player = 1
	_custom_zone_stale_p1 = false
	_custom_zone_stale_p2 = false
	_custom_zone_status_label.text = "Click grid to add zone vertices"
	_custom_zone_start_btn.disabled = false
	_sync_symmetry_checks()  # the toggles are locked exactly while a zone is drawn
	_custom_zone_confirm_btn.disabled = true
	grid_container.queue_redraw()
	# The 3D table must drop the cleared zones too (it only hears about zones through this signal)
	deployment_type_changed.emit(DeploymentType.CUSTOM)


## Handle click during custom zone editing
## cell: Float coordinates (Vector2) for precise boundary placement
func _handle_custom_zone_click(cell: Vector2) -> void:
	if not custom_zone_editing:
		return
	_push_undo()  # one undo step per vertex

	if point_symmetry_enabled:
		if _custom_zone_stale_p1:
			custom_zone_vertices_p1.clear()
			custom_zone_vertices_p2.clear()
			_custom_zone_stale_p1 = false
			_custom_zone_stale_p2 = false
		# Add to player 1 vertices, mirrored vertex added automatically
		custom_zone_vertices_p1.append(cell)
		var mirrored = _get_mirrored_cell(cell)
		# Insert at beginning to reverse winding order for 180° symmetry
		# This ensures the mirrored polygon has correct orientation
		custom_zone_vertices_p2.insert(0, mirrored)
		_custom_zone_status_label.text = "P1: %d vertices | P2: %d vertices" % [
			custom_zone_vertices_p1.size(), custom_zone_vertices_p2.size()
		]
	else:
		# Add to current player's vertices
		if custom_zone_current_player == 1:
			if _custom_zone_stale_p1:
				custom_zone_vertices_p1.clear()
				_custom_zone_stale_p1 = false
			custom_zone_vertices_p1.append(cell)
			_custom_zone_status_label.text = "Player 1: %d vertices" % custom_zone_vertices_p1.size()
		else:
			if _custom_zone_stale_p2:
				custom_zone_vertices_p2.clear()
				_custom_zone_stale_p2 = false
			custom_zone_vertices_p2.append(cell)
			_custom_zone_status_label.text = "Player 2: %d vertices" % custom_zone_vertices_p2.size()
	_custom_zone_confirm_btn.disabled = _custom_zone_current_count() < 3

	grid_container.queue_redraw()


func _setup_terrain_buttons() -> void:
	for child in terrain_buttons.get_children():
		child.queue_free()

	for type in [TerrainType.RUINS, TerrainType.FOREST, TerrainType.CONTAINER, TerrainType.DANGEROUS, TerrainType.NONE]:
		var btn := HouseStyle.button(terrain_label(type, _table_system()), HouseStyle.SEGMENT, 36)
		btn.name = "Terrain%sButton" % TERRAIN_NAMES[type]
		btn.set_meta("terrain_type", type)
		btn.icon = _terrain_chip(TERRAIN_COLORS[type])
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		HouseStyle.set_selected(btn, type == selected_terrain_type)
		btn.pressed.connect(_on_terrain_button_pressed.bind(type, btn))
		terrain_buttons.add_child(btn)

		if TERRAIN_DESCRIPTIONS.has(type):
			btn.tooltip_text = TERRAIN_DESCRIPTIONS[type]


## The game system of the table this editor belongs to (Main._table_system); "" without a Main (tests): grimdark labels.
func _table_system() -> String:
	var main := get_node_or_null("/root/Main") if is_inside_tree() else null
	return str(main.call("_table_system")) if main != null and main.has_method("_table_system") else ""


## The type buttons' labels follow the table's game system, which can change between two openings of the editor.
func _refresh_terrain_labels() -> void:
	if not visible or terrain_buttons == null:
		return
	for child in terrain_buttons.get_children():
		if child is Button and child.has_meta("terrain_type"):
			child.text = terrain_label(int(child.get_meta("terrain_type")), _table_system())


## A small square in the terrain's own colour (data colour, same on the canvas) for a type button.
func _terrain_chip(color: Color) -> ImageTexture:
	var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	img.fill(Color(color.r, color.g, color.b, 1.0))
	return ImageTexture.create_from_image(img)


## Mark the type button of `type` selected (gold) and the others resting.
func _select_terrain_button(type: TerrainType) -> void:
	for child in terrain_buttons.get_children():
		if child is Button:
			HouseStyle.set_selected(child, child.name == "Terrain%sButton" % TERRAIN_NAMES[type])


func _on_terrain_button_pressed(type: TerrainType, _button: Button) -> void:
	selected_terrain_type = type
	_select_terrain_button(type)


var _system_option: OptionButton = null
var _terrain_system := GameSystem.DEFAULT_ID


## The "Game system" row above the terrain types: free while no list is on the table, locked (with the reason) after.
func _setup_system_row() -> void:
	_system_option = OptionButton.new()
	_system_option.name = "SystemOption"
	for id in GameSystem.IDS:
		_system_option.add_item(GameSystem.label(id))
	_system_option.item_selected.connect(func(index: int) -> void: system_requested.emit(GameSystem.IDS[index]))
	var row := HouseStyle.field_row("Game system", _system_option)
	row.name = "SystemRow"
	var left_panel := terrain_buttons.get_parent()   # not inside terrain_buttons: every child of that box is a type button
	left_panel.add_child(row)
	left_panel.move_child(row, terrain_buttons.get_index())


## Main pushes the table's system and, while a list is on the table, the reason the row is locked ("" = free to change).
func set_game_system(id: String, locked_reason: String) -> void:
	_terrain_system = GameSystem.normalize(id)
	if _system_option == null:
		return
	_system_option.select(GameSystem.IDS.find(_terrain_system))
	_update_recommendations()
	_system_locked_reason = locked_reason
	_system_option.disabled = not locked_reason.is_empty() or _guest_locked
	_system_option.tooltip_text = GUEST_LOCK_TOOLTIP if _guest_locked else (locked_reason if not locked_reason.is_empty() else "The game system of this table: it sets the terrain, boards and army lists on offer. A change never removes pieces already placed.")


# ==============================================================================
# MODULAR TERRAIN UI (Walls, Auto-Populate)
# ==============================================================================

func _setup_modular_terrain_ui() -> void:
	var left_panel: VBoxContainer = terrain_buttons.get_parent()
	if not left_panel:
		return

	_modular_terrain_panel = VBoxContainer.new()
	_modular_terrain_panel.name = "ModularTerrainPanel"
	_modular_terrain_panel.add_theme_constant_override("separation", 8)
	left_panel.add_child(_modular_terrain_panel)

	# Section header
	var sep := HSeparator.new()
	sep.modulate = Color(1, 1, 1, 0.2)
	_modular_terrain_panel.add_child(sep)

	_modular_terrain_panel.add_child(HouseStyle.label("Modular Terrain", HouseStyle.EYEBROW))

	# Prefab palette: canonical 1-click pieces (footprint + walls + decoration)
	_prefab_option_btn = OptionButton.new()
	for prefab_key in TerrainPrefabs.keys():
		_prefab_option_btn.add_item(TerrainPrefabs.display_name(prefab_key))
	_prefab_option_btn.item_selected.connect(_on_prefab_selected)
	_prefab_row = HouseStyle.field_row("Piece", _prefab_option_btn)
	_modular_terrain_panel.add_child(_prefab_row)
	var prefab_keys := TerrainPrefabs.keys()
	if not prefab_keys.is_empty():
		selected_prefab_key = prefab_keys[0]

	# Editor mode: four visible segments, the current one gold
	var mode_row := HouseStyle.button_row(["Paint", "Walls", "Place", "Move"], HouseStyle.SEGMENT, 34)
	mode_row.name = "ModeRow"
	var mode_ids := [EditorMode.PAINT_CELLS, EditorMode.PLACE_WALLS, EditorMode.PLACE_PREFAB, EditorMode.MOVE_PIECES]
	for i in mode_ids.size():
		var mb: Button = mode_row.get_child(i)
		mb.name = "Mode%sButton" % ["Paint", "Walls", "Place", "Move"][i]
		mb.pressed.connect(_set_editor_mode.bind(mode_ids[i]))
		_mode_buttons[mode_ids[i]] = mb
	_modular_terrain_panel.add_child(mode_row)

	_mode_hint = HFlowContainer.new()
	_mode_hint.name = "ModeHint"
	_modular_terrain_panel.add_child(_mode_hint)

	# Wall variant selection (visible when PLACE_WALLS mode)
	_wall_option_btn = OptionButton.new()
	_wall_option_btn.item_selected.connect(_on_wall_variant_selected)
	_wall_row = HouseStyle.field_row("Wall", _wall_option_btn)
	_modular_terrain_panel.add_child(_wall_row)

	# Status label
	_modular_status_label = HouseStyle.label("Walls: 0 | Objects: 0", HouseStyle.SMALL)
	_modular_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_modular_terrain_panel.add_child(_modular_status_label)

	# Separator before undo/redo
	var sep2 := HSeparator.new()
	sep2.modulate = Color(1, 1, 1, 0.15)
	_modular_terrain_panel.add_child(sep2)

	# Undo / Redo row
	var undo_row := HouseStyle.button_row(["↶ Undo", "↷ Redo"], HouseStyle.BUTTON, 36)
	_modular_terrain_panel.add_child(undo_row)

	_undo_btn = undo_row.get_child(0)
	_undo_btn.disabled = true
	_undo_btn.tooltip_text = "Undo (Ctrl+Z)"
	_undo_btn.pressed.connect(undo)

	_redo_btn = undo_row.get_child(1)
	_redo_btn.disabled = true
	_redo_btn.tooltip_text = "Redo (Ctrl+Y)"
	_redo_btn.pressed.connect(redo)

	# Built-in default wall for manual edge placement (procedural hologram wall).
	# No terrain theme needed — the renderer builds wall geometry procedurally.
	available_walls = [{"key": TerrainPrefabs.PROC_WALL_KEY, "name": "Wall (3\")"}]
	selected_wall_key = TerrainPrefabs.PROC_WALL_KEY

	_update_modular_terrain_ui()


func _update_modular_terrain_ui() -> void:
	if _mode_buttons.is_empty():
		return

	for mode in _mode_buttons:
		HouseStyle.set_selected(_mode_buttons[mode], mode == editor_mode)

	_update_mode_hint()

	# Wall selection only visible in PLACE_WALLS mode
	if _wall_row:
		_wall_row.visible = (editor_mode == EditorMode.PLACE_WALLS)

	# Prefab selection only visible in PLACE_PREFAB mode
	if _prefab_row:
		_prefab_row.visible = (editor_mode == EditorMode.PLACE_PREFAB)

	_update_wall_option_list()
	_update_modular_status()


## Keys and mouse of each mode: ["key", "R"] is a key cap, anything else muted text.
const MODE_HINTS := {
	EditorMode.PAINT_CELLS: [["text", "drag to paint"], ["text", "· wheel zoom"]],
	EditorMode.PLACE_WALLS: [["text", "click an edge to add · right-click removes"], ["text", "· wheel zoom"]],
	EditorMode.PLACE_PREFAB: [["key", "R"], ["text", "rotate"], ["key", "F"], ["text", "flip"],
		["key", "Shift"], ["text", "+ wheel rotate · wheel zoom"]],
	EditorMode.MOVE_PIECES: [["text", "drag to move"], ["key", "R"], ["text", "rotate"], ["key", "F"], ["text", "flip"],
		["key", "Del"], ["text", "delete"]],
}


func _update_mode_hint() -> void:
	if _mode_hint == null:
		return
	for child in _mode_hint.get_children():
		_mode_hint.remove_child(child)
		child.queue_free()
	for part: Array in MODE_HINTS[editor_mode]:
		_mode_hint.add_child(HouseStyle.key_cap(part[1]) if part[0] == "key" else HouseStyle.label(part[1], HouseStyle.SMALL))


func _update_wall_option_list() -> void:
	if not _wall_option_btn:
		return
	_wall_option_btn.clear()
	for i in range(available_walls.size()):
		var wall: Dictionary = available_walls[i]
		_wall_option_btn.add_item(wall.get("name", wall.get("key", "?")), i)
	# Select current
	for i in range(available_walls.size()):
		if available_walls[i].get("key", "") == selected_wall_key:
			_wall_option_btn.selected = i
			break


func _update_modular_status() -> void:
	if not _modular_status_label:
		return
	_modular_status_label.text = "Walls: %d | Objects: %d" % [
		wall_segments.size(), placed_objects.size()]


func _set_editor_mode(mode: EditorMode) -> void:
	editor_mode = mode
	_selected_piece_id = -1
	_dragging_piece = false
	_preview_active = false
	_update_modular_terrain_ui()
	if grid_container:
		grid_container.queue_redraw()


## Handle prefab selection from the palette and switch to placement mode.
func _on_prefab_selected(index: int) -> void:
	var prefab_keys := TerrainPrefabs.keys()
	if index < 0 or index >= prefab_keys.size():
		return
	selected_prefab_key = prefab_keys[index]
	editor_mode = EditorMode.PLACE_PREFAB
	_update_modular_terrain_ui()


## Place a complete canonical terrain piece (footprint + walls + decoration) in one
## click, in the given orientation. Mirrors across the table center when enabled.
func place_prefab(prefab_key: String, origin: Vector2i, rot_deg: int, flip: bool, mirror: bool) -> void:
	if not TerrainPrefabs.has_prefab(prefab_key):
		return
	_push_undo()
	var affected := {}
	_add_piece(prefab_key, origin, rot_deg, flip)
	for cell in TerrainPrefabs.footprint_cells(prefab_key, origin, rot_deg, flip):
		affected[cell] = true
	if mirror:
		var dims := TerrainPrefabs.footprint_size(prefab_key, rot_deg)
		var mirrored := _mirror_position(origin, dims, _calculate_grid_dimensions())
		# Point symmetry = 180° rotation about the table center, so the mirrored piece's
		# walls land on the opposite corner (e.g. N+W -> S+E).
		_add_piece(prefab_key, mirrored, (rot_deg + 180) % 360, flip)
		for cell in TerrainPrefabs.footprint_cells(prefab_key, mirrored, (rot_deg + 180) % 360, flip):
			affected[cell] = true
	_update_derived_for_cells(affected)
	_update_modular_status()


## Append a new piece (source of truth). seed=id keeps its decoration layout stable.
func _add_piece(prefab_key: String, origin: Vector2i, rot_deg: int, flip: bool) -> int:
	var id := _next_piece_id
	_next_piece_id += 1
	placed_pieces.append({
		"id": id,
		"prefab_key": prefab_key,
		"origin": origin,
		"rotation": rot_deg,
		"flip": flip,
		"seed": id,
	})
	return id


func _piece_cells(piece: Dictionary) -> Array[Vector2i]:
	return TerrainPrefabs.footprint_cells(piece["prefab_key"], piece["origin"], piece.get("rotation", 0), piece.get("flip", false))


## Run a mutation of one piece and update only the cells it covered and now covers.
func _change_piece_cells(piece: Dictionary, change: Callable) -> void:
	var affected := {}
	for cell in _piece_cells(piece):
		affected[cell] = true
	change.call(piece)
	for cell in _piece_cells(piece):
		affected[cell] = true
	_update_derived_for_cells(affected)


## Index of the topmost placed piece whose footprint covers `cell`, or -1.
func _piece_index_at_cell(cell: Vector2i) -> int:
	for i in range(placed_pieces.size() - 1, -1, -1):
		var p: Dictionary = placed_pieces[i]
		for fc in TerrainPrefabs.footprint_cells(p["prefab_key"], p["origin"], p.get("rotation", 0), p.get("flip", false)):
			if fc == cell:
				return i
	return -1


func _piece_index_by_id(piece_id: int) -> int:
	for i in range(placed_pieces.size()):
		if placed_pieces[i]["id"] == piece_id:
			return i
	return -1


## Rotate the prefab preview (PLACE_PREFAB) or the selected piece (MOVE_PIECES) 90° CW.
## The wheel always zooms; Shift+wheel turns the piece being placed (R does the same from the keyboard).
func _handle_wheel(up: bool, shift: bool, local_mouse: Vector2) -> void:
	if shift and editor_mode == EditorMode.PLACE_PREFAB:
		_preview_rotation = wrapi(_preview_rotation + (90 if up else -90), 0, 360)
		if grid_container:
			grid_container.queue_redraw()
	elif up:
		_zoom_in(local_mouse)
	else:
		_zoom_out(local_mouse)


func _rotate_active() -> void:
	if editor_mode == EditorMode.PLACE_PREFAB:
		_preview_rotation = wrapi(_preview_rotation + 90, 0, 360)
		if grid_container:
			grid_container.queue_redraw()
	elif editor_mode == EditorMode.MOVE_PIECES and _selected_piece_id >= 0:
		var idx := _piece_index_by_id(_selected_piece_id)
		if idx >= 0:
			_push_undo()
			_change_piece_cells(placed_pieces[idx], func(p: Dictionary) -> void: p["rotation"] = wrapi(int(p.get("rotation", 0)) + 90, 0, 360))


## Flip the prefab preview / selected piece (mirror the wall L onto the other side).
func _flip_active() -> void:
	if editor_mode == EditorMode.PLACE_PREFAB:
		_preview_flip = not _preview_flip
		if grid_container:
			grid_container.queue_redraw()
	elif editor_mode == EditorMode.MOVE_PIECES and _selected_piece_id >= 0:
		var idx := _piece_index_by_id(_selected_piece_id)
		if idx >= 0:
			_push_undo()
			_change_piece_cells(placed_pieces[idx], func(p: Dictionary) -> void: p["flip"] = not bool(p.get("flip", false)))


## Delete the selected piece (MOVE_PIECES mode).
func _delete_selected_piece() -> void:
	var idx := _piece_index_by_id(_selected_piece_id)
	if idx < 0:
		return
	_push_undo()
	var affected := {}
	for cell in _piece_cells(placed_pieces[idx]):
		affected[cell] = true
	placed_pieces.remove_at(idx)
	_selected_piece_id = -1
	_update_derived_for_cells(affected)
	_update_modular_status()


## Move the currently-dragged piece so it follows the cursor (gated on cell change).
func _drag_selected_piece(screen_pos: Vector2) -> void:
	var idx := _piece_index_by_id(_selected_piece_id)
	if idx < 0:
		return
	var new_origin: Vector2i = _get_cell_at_screen_pos(screen_pos) + _drag_grab_offset
	if new_origin == placed_pieces[idx]["origin"]:
		return
	if not _drag_pushed:
		_push_undo()
		_drag_pushed = true
	_change_piece_cells(placed_pieces[idx], func(p: Dictionary) -> void: p["origin"] = new_origin)


## Rebuild the derived grid_cells / wall_segments / placed_objects from the
## source-of-truth (free edits + placed pieces), then refresh UI + 3D + network.
func _rebuild_derived(refresh := true) -> void:
	grid_cells.clear()
	wall_segments.clear()
	placed_objects.clear()

	for cell: Vector2i in free_cells:
		grid_cells[cell] = free_cells[cell]

	var cell_piece := {}
	for piece_idx in range(placed_pieces.size()):
		var piece: Dictionary = placed_pieces[piece_idx]
		var key: String = piece["prefab_key"]
		var origin: Vector2i = piece["origin"]
		var rot: int = piece.get("rotation", 0)
		var flip: bool = piece.get("flip", false)
		for cell: Vector2i in TerrainPrefabs.footprint_cells(key, origin, rot, flip):
			grid_cells[cell] = TerrainPrefabs.terrain_type(key)
			cell_piece[cell] = piece_idx

	for w: Dictionary in free_walls:
		wall_segments.append(w.duplicate())

	var derived_walls := {}
	for piece_idx in range(placed_pieces.size()):
		var piece: Dictionary = placed_pieces[piece_idx]
		var key: String = piece["prefab_key"]
		var origin: Vector2i = piece["origin"]
		var rot: int = piece.get("rotation", 0)
		var flip: bool = piece.get("flip", false)
		for seg: Dictionary in TerrainPrefabs.wall_segments_for(key, origin, rot, flip):
			if int(cell_piece.get(seg["edge_cell"], -1)) != piece_idx:
				continue
			var place: String = _wall_place_key(seg)
			if derived_walls.has(place):
				continue
			derived_walls[place] = true
			wall_segments.append(seg)
		var rng := RandomNumberGenerator.new()
		rng.seed = piece.get("seed", piece["id"])
		for obj: Dictionary in TerrainPrefabs.decoration_for(key, origin, rng, rot, flip):
			if _loaded_object_cells(obj).all(
				func(cell: Vector2i) -> bool: return int(cell_piece.get(cell, -1)) == piece_idx
			):
				placed_objects.append(obj)
	placed_objects.append_array(loaded_map.get("objects", []).filter(_loaded_object_stands))

	if refresh: _refresh_derived_view()


func _refresh_derived_view() -> void:
	_update_stats()
	if grid_container:
		grid_container.queue_redraw()
	_emit_layout_update()


## Change only the derived cells a piece covers or covered; saved walls and objects elsewhere stay.
func _update_derived_for_cells(affected: Dictionary) -> void:
	var places := {}
	for cell: Vector2i in affected:
		for side in range(4):
			places[_wall_place_key({"edge_cell": cell, "edge_side": side})] = true
	var kept_walls: Array = wall_segments.filter(func(w: Dictionary) -> bool: return not places.has(_wall_place_key(w)))
	var old_objects: Array = placed_objects.duplicate()
	_rebuild_derived(false)
	wall_segments.assign(kept_walls + wall_segments.filter(func(w: Dictionary) -> bool: return places.has(_wall_place_key(w))))
	var merged: Array = []
	var kept_pos := {}
	for rebuilt: Dictionary in placed_objects:
		if _object_touched(rebuilt, affected):
			merged.append(rebuilt)
			continue
		for j in range(old_objects.size()):
			if kept_pos.has(j) or _object_touched(old_objects[j], affected):
				continue
			if _same_object(old_objects[j], rebuilt):
				kept_pos[j] = merged.size()
				merged.append(old_objects[j])
				break
	for j in range(old_objects.size()):
		if kept_pos.has(j) or _object_touched(old_objects[j], affected):
			continue
		var at := 0
		for p in range(j - 1, -1, -1):
			if kept_pos.has(p):
				at = int(kept_pos[p]) + 1
				break
		merged.insert(at, old_objects[j])
		for k in kept_pos:
			if int(kept_pos[k]) >= at:
				kept_pos[k] = int(kept_pos[k]) + 1
		kept_pos[j] = at
	placed_objects.assign(merged)
	_refresh_derived_view()


## Canonical grid place of a wall segment: the two corner points of its cell edge sorted, plus length and
## sub-position, so the two cells on either side of one edge share a key (cell A east == cell B west).
func _wall_place_key(seg: Dictionary) -> String:
	var cell: Vector2i = seg.get("edge_cell", Vector2i.ZERO)
	var side: int = int(seg.get("edge_side", 0))
	var a: Vector2i = cell + [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(0, 0)][side]
	var b: Vector2i = cell + [Vector2i(1, 0), Vector2i(1, 1), Vector2i(1, 1), Vector2i(0, 1)][side]
	var lo: Vector2i = a if a.x < b.x or (a.x == b.x and a.y < b.y) else b
	var hi: Vector2i = b if lo == a else a
	return "%d,%d|%d,%d|%d|%d" % [lo.x, lo.y, hi.x, hi.y,
		roundi(float(seg.get("length_inches", 3.0)) * 1000.0), int(seg.get("sub_position", 0))]


## The grid cells a loaded object stands on: a container is stored at its first cell with its middle on the edge to the second.
func _loaded_object_cells(obj: Dictionary) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for side: float in [-0.01, 0.01]: cells.append(obj.cell + Vector2i((obj.offset + Vector2(side, side)).floor()))
	return cells


## Whether the terrain under an object of the loaded map is still the loaded one, with no piece on it.
func _loaded_object_stands(obj: Dictionary) -> bool:
	return _loaded_object_cells(obj).all(func(cell: Vector2i) -> bool: return free_cells.get(cell) == loaded_map.cells.get(cell) and _piece_index_at_cell(cell) < 0)


## Whether a saved object is touched by a change on `cells`: its anchor cell or any cell it stands on.
func _object_touched(obj: Dictionary, cells: Variant) -> bool:
	return _loaded_object_cells(obj).any(func(c: Vector2i) -> bool: return cells.has(c))


## Whether two objects are the same decoration, ignoring fields a rebuilt decoration omits.
func _same_object(a: Dictionary, b: Dictionary) -> bool:
	return str(a.get("object_key", "")) == str(b.get("object_key", "")) \
		and str(a.get("object_type", "")) == str(b.get("object_type", "")) \
		and a.get("cell", Vector2i.ZERO) == b.get("cell", Vector2i.ZERO) \
		and (a.get("offset", Vector2.ZERO) as Vector2).is_equal_approx(b.get("offset", Vector2.ZERO) as Vector2) \
		and is_equal_approx(float(a.get("angle_deg", 0.0)), float(b.get("angle_deg", 0.0)))


## Drops the painted cells, the free walls and what a load brought.
func _clear_free_terrain() -> void:
	free_cells.clear()
	free_walls.clear()
	loaded_map = {}


# ==============================================================================
# UNDO / REDO (snapshots of the source-of-truth)
# ==============================================================================

func _snapshot() -> Dictionary:
	return {
		"deployment": deployment_type,
		"zone_p1": custom_zone_vertices_p1.duplicate(),
		"zone_p2": custom_zone_vertices_p2.duplicate(),
		"zone_stale": [_custom_zone_stale_p1, _custom_zone_stale_p2],
		"pieces": placed_pieces.duplicate(true),
		"free_cells": free_cells.duplicate(true),
		"free_walls": free_walls.duplicate(true),
		"loaded_map": loaded_map,
		"wall_segments": wall_segments.duplicate(true),
		"placed_objects": placed_objects.duplicate(true),
		"next_id": _next_piece_id,
		"objectives": mission_objectives.duplicate(),
		"objective_owners": objective_owners_provider.call() if objective_owners_provider.is_valid() else [],
		"rotation": grid_rotation_degrees,
	}


func _apply_snapshot(snap: Dictionary) -> void:
	if snap.has("table"):
		table_size_feet = snap["table"]
		if _table_notice:
			_table_notice.visible = false
	if not _grid_locked:
		grid_rotation_degrees = float(snap.get("rotation", grid_rotation_degrees))
	_sync_rotation_control()
	var deployment_changed := false
	if snap.has("deployment"):
		var restored_type := int(snap["deployment"])
		if restored_type != deployment_type:
			deployment_changed = true
			deployment_type = restored_type
			if deployment_type_option:
				deployment_type_option.selected = deployment_type
			_update_custom_zone_ui_visibility()
	if snap.has("zone_p1") and _zone_snapshot_differs(snap):
		deployment_changed = true
	if deployment_changed and snap.has("deployment"):
		show_deployment_zones = deployment_type > 0
		if deployment_check:
			deployment_check.set_pressed_no_signal(show_deployment_zones)
	placed_pieces.assign((snap["pieces"] as Array).duplicate(true))
	free_cells = (snap["free_cells"] as Dictionary).duplicate(true)
	free_walls.assign((snap["free_walls"] as Array).duplicate(true))
	loaded_map = snap["loaded_map"]
	if snap.has("zone_p1"):
		_apply_zone_snapshot(snap)
	_next_piece_id = int(snap.get("next_id", _next_piece_id))
	if snap.has("objectives") and not _grid_locked:
		mission_objectives.assign(snap["objectives"])
		_restored_objective_owners = (snap.get("objective_owners", []) as Array).duplicate()
		_update_objectives_status()
		objectives_changed.emit(mission_objectives)
	_rebuild_derived(false)
	if snap.has("wall_segments"): wall_segments.assign((snap["wall_segments"] as Array).duplicate(true))
	if snap.has("placed_objects"): placed_objects.assign((snap["placed_objects"] as Array).duplicate(true))
	_refresh_derived_view()
	_update_modular_status()
	if deployment_changed and (snap.has("deployment") or deployment_type == DeploymentType.CUSTOM):
		deployment_type_changed.emit(deployment_type)


func _zone_snapshot_differs(snap: Dictionary) -> bool:
	if snap.get("zone_p1", []) != custom_zone_vertices_p1:
		return true
	if snap.get("zone_p2", []) != custom_zone_vertices_p2:
		return true
	var stale: Array = snap.get("zone_stale", [_custom_zone_stale_p1, _custom_zone_stale_p2])
	return bool(stale[0]) != _custom_zone_stale_p1 or bool(stale[1]) != _custom_zone_stale_p2


func _sync_rotation_control() -> void:
	if rotation_slider:
		rotation_slider.set_value_no_signal(grid_rotation_degrees)
		rotation_slider.editable = not _grid_locked and not _pick_is_open() and not _guest_locked
		rotation_slider.tooltip_text = GUEST_LOCK_TOOLTIP if _guest_locked else (GRID_LOCKED_TEXT if _grid_locked else (PICK_LOCKED_TEXT if _pick_is_open() else ""))
	if rotation_label:
		rotation_label.text = GRID_LOCKED_TEXT if _grid_locked else (PICK_LOCKED_TEXT if _pick_is_open() else "Grid Rotation: %.0f°" % grid_rotation_degrees)


func _pick_is_open() -> bool:
	return relic_drop_active or vip_pick_active or marker_pick_active or defender_marker_target > 0


func set_grid_locked(locked: bool) -> void:
	_grid_locked = locked
	_sync_rotation_control()


## Restore the custom-zone vertices (and the "old zone kept until the first new vertex" flags).
func _apply_zone_snapshot(snap: Dictionary) -> void:
	custom_zone_vertices_p1.assign(snap["zone_p1"])
	custom_zone_vertices_p2.assign(snap["zone_p2"])
	_custom_zone_stale_p1 = snap["zone_stale"][0]
	_custom_zone_stale_p2 = snap["zone_stale"][1]
	if _custom_zone_confirm_btn:
		_custom_zone_confirm_btn.disabled = not custom_zone_editing or _custom_zone_current_count() < 3


func _record_undo(snap: Dictionary) -> void:
	_undo_stack.append(snap)
	if _undo_stack.size() > UNDO_LIMIT:
		_undo_stack.pop_front()
	_redo_stack.clear()
	_update_undo_redo_buttons()


## Push the current state onto the undo stack (call BEFORE a mutation).
func _push_undo() -> void:
	_record_undo(_snapshot())


## Remember the state at the start of a paint stroke or vertex drag; it becomes an undo step only if it changed something.
func _begin_stroke() -> void:
	_stroke_snapshot = _snapshot()


func _end_stroke() -> void:
	if not _stroke_snapshot.is_empty() and _stroke_snapshot != _snapshot():
		_record_undo(_stroke_snapshot)
	_stroke_snapshot = {}


func undo() -> void:
	if relic_drop_active or vip_pick_active or marker_pick_active or defender_marker_target > 0:
		return
	_rotation_gesture_snapshot = {}
	if _undo_stack.is_empty():
		return
	_end_custom_zone_drawing()
	_redo_stack.append(_snapshot())
	_apply_snapshot(_undo_stack.pop_back())
	_update_undo_redo_buttons()


func redo() -> void:
	if relic_drop_active or vip_pick_active or marker_pick_active or defender_marker_target > 0:
		return
	_rotation_gesture_snapshot = {}
	if _redo_stack.is_empty():
		return
	_end_custom_zone_drawing()
	if _redo_stack.is_empty():
		return
	_undo_stack.append(_snapshot())
	_apply_snapshot(_redo_stack.pop_back())
	_update_undo_redo_buttons()


## Main takes the owners stored with a restored step once, then clears them.
func take_restored_objective_owners() -> Variant:
	var taken: Variant = _restored_objective_owners
	_restored_objective_owners = null
	return taken


func _update_undo_redo_buttons() -> void:
	if _undo_btn:
		_undo_btn.disabled = _undo_stack.is_empty() or _guest_locked
	if _redo_btn:
		_redo_btn.disabled = _redo_stack.is_empty() or _guest_locked


func _on_wall_variant_selected(index: int) -> void:
	if index >= 0 and index < available_walls.size():
		selected_wall_key = available_walls[index].get("key", "")


func _apply_rotation_value(value: float) -> void:
	grid_rotation_degrees = value
	rotation_label.text = "Grid Rotation: %.0f°" % value
	_update_stats()
	grid_container.queue_redraw()
	_emit_layout_update()


func _on_rotation_changed(value: float) -> void:
	if _grid_locked or _pick_is_open():
		_sync_rotation_control()
		return
	if _rotation_gesture_active or is_equal_approx(value, grid_rotation_degrees):
		_apply_rotation_value(value)
		return
	var before := _snapshot()
	_apply_rotation_value(value)
	_record_undo(before)


func _on_rotation_drag_started() -> void:
	_rotation_gesture_active = true
	_rotation_gesture_snapshot = _snapshot()


func _on_rotation_drag_ended(_changed: bool) -> void:
	_rotation_gesture_active = false
	var start := _rotation_gesture_snapshot
	_rotation_gesture_snapshot = {}
	if start.is_empty() or is_equal_approx(float(start.get("rotation", grid_rotation_degrees)), grid_rotation_degrees):
		return
	_record_undo(start)


func _on_symmetry_toggled(enabled: bool) -> void:
	point_symmetry_enabled = enabled
	grid_container.queue_redraw()


## A second view of the Terrain tab's "Point Symmetry (Mirror)" toggle for another tab (same state).
func _symmetry_check_copy(node_name: String) -> CheckBox:
	var check := CheckBox.new()
	check.name = node_name
	check.text = symmetry_check.text if symmetry_check else "Point Symmetry (Mirror)"
	check.toggled.connect(_on_symmetry_toggled)
	_symmetry_checks.append(check)
	return check


## Show point_symmetry_enabled on every toggle without re-emitting; locked while a custom zone is drawn,
## because the zone being drawn follows the setting it started with.
func _sync_symmetry_checks() -> void:
	for check in _symmetry_checks:
		if is_instance_valid(check):
			check.set_pressed_no_signal(point_symmetry_enabled)
			check.disabled = custom_zone_editing or _guest_locked


## Close a prompt that nobody answers any more: no pick stays armed and `layout_closed` is not told. False without one.
func drop_pick() -> bool:
	if not (relic_drop_active or vip_pick_active or marker_pick_active or defender_marker_target > 0):
		return false
	var switched := _editing_for_question and defender_marker_target > 0
	relic_drop_active = false
	vip_pick_active = false
	marker_pick_active = false
	defender_marker_target = 0
	_sync_rotation_control()
	_update_objectives_status()   # takes the hand-placement banner down
	if switched:   # back without `toggled`: nothing of the old table is published
		_objectives_toggle_btn.set_pressed_no_signal(false)
		_objectives_toggle_btn.text = "Deploy Objectives"
		HouseStyle.set_selected(_objectives_toggle_btn, false)
		objectives_editing = false
	hide()
	return true


func retire_load_question() -> void:
	var question := get_node_or_null("LoadConfirm")
	if question == null:
		return
	question.name = "LoadConfirmDone"
	question.queue_free()


func _on_close_pressed() -> void:
	retire_load_question()
	_end_custom_zone_drawing()
	if defender_marker_target > 0:
		_on_defender_markers_confirm_pressed(false); return
	if relic_drop_active or marker_pick_active or vip_pick_active:
		relic_drop_active = false
		marker_pick_active = false
		vip_pick_active = false
		_sync_rotation_control()
		hide()
		layout_closed.emit()  # closing this prompt keeps the deterministic default
		return
	# Send final update to 3D view before closing
	if not _guest_locked:
		_emit_layout_update()
	# Reset zoom and pan for next open
	reset_zoom()
	layout_closed.emit()
	hide()


func _on_clear_pressed() -> void:
	if placed_pieces.is_empty() and free_cells.is_empty() and free_walls.is_empty():
		return  # nothing to clear
	if get_node_or_null("ClearConfirm") != null:
		return
	_finish_active_gesture()
	var parts := HouseStyle.overlay_sheet("Clear terrain?", 420)
	var root: Control = parts["root"]
	root.name = "ClearConfirm"
	var body: VBoxContainer = parts["body"]
	var msg := HouseStyle.label("Removes every terrain piece, painted cell and wall from this map. " \
		+ "Objectives and deployment zones are not touched. Ctrl+Z brings the terrain back.", HouseStyle.BODY)
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	body.add_child(msg)
	var row := HouseStyle.button_row(["Clear terrain", "Cancel"], HouseStyle.BUTTON, HouseStyle.H_ACTION)
	body.add_child(row)
	var confirm: Button = row.get_child(0)
	confirm.name = "ConfirmClearButton"
	confirm.theme_type_variation = HouseStyle.DANGER_BUTTON
	confirm.pressed.connect(func() -> void:
		root.queue_free()
		root.name = "ClearConfirmDone"
		if _guest_locked:
			return
		_clear_terrain())
	var cancel: Button = row.get_child(1)
	cancel.name = "CancelClearButton"
	cancel.pressed.connect(func() -> void:
		root.name = "ClearConfirmDone"
		root.queue_free())
	(parts["close"] as Button).pressed.connect(cancel.pressed.emit)
	add_child(root)


## Clear pieces, painted cells and walls (one undo step).
func _clear_terrain() -> void:
	_push_undo()
	placed_pieces.clear()
	_clear_free_terrain()
	_selected_piece_id = -1
	_rebuild_derived()
	_update_modular_status()


func _on_autogen_pressed() -> void:
	_push_undo()
	if not loaded_map.is_empty():
		_clear_free_terrain()   # a new layout replaces the loaded one, as it replaces the placed pieces
	_generate_terrain_layout()
	_rebuild_derived()
	_update_modular_status()
	layout_generated.emit()


func _on_save_pressed() -> void:
	if save_file_dialog:
		save_file_dialog.popup_centered()


func _on_load_pressed() -> void:
	if load_file_dialog:
		load_file_dialog.popup_centered()


func _on_deployment_toggled(enabled: bool) -> void:
	show_deployment_zones = enabled
	grid_container.queue_redraw()


# ============================================================================
# Mission Objectives UI Setup
# ============================================================================

## Setup the objectives deployment UI panel
func _setup_objectives_ui() -> void:
	# Find the LeftPanel to add objectives controls (after DeploymentCheck)
	var left_panel = deployment_check.get_parent() if deployment_check else null
	if not left_panel:
		return

	# Remove the old ObjectivesCheck if it exists
	var old_check = left_panel.get_node_or_null("ObjectivesCheck")
	if old_check:
		old_check.queue_free()

	# Create objectives panel
	_objectives_panel = VBoxContainer.new()
	_objectives_panel.name = "ObjectivesPanel"

	# Find position after DeploymentCheck
	var deploy_check_idx = deployment_check.get_index()
	left_panel.add_child(_objectives_panel)
	left_panel.move_child(_objectives_panel, deploy_check_idx + 1)

	# Section label
	_objectives_panel.add_child(HouseStyle.label("Mission Objectives", HouseStyle.EYEBROW))

	# Status label
	_objectives_status_label = HouseStyle.label("No objectives placed", HouseStyle.CAPTION)
	_objectives_panel.add_child(_objectives_status_label)

	# Warning label (for 9" rule)
	_objectives_warning_label = HouseStyle.label("", HouseStyle.SMALL)
	_objectives_warning_label.add_theme_color_override("font_color", HouseStyle.tone_ink(HouseStyle.TONE_DANGER))
	_objectives_warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_objectives_panel.add_child(_objectives_warning_label)

	# Button container
	var btn_row := HouseStyle.button_row(["Deploy Objectives", "Clear"], HouseStyle.SEGMENT, 36)
	_objectives_panel.add_child(btn_row)

	# Deploy/Stop button (toggle; gold while deploying)
	_objectives_toggle_btn = btn_row.get_child(0)
	_objectives_toggle_btn.toggle_mode = true
	_objectives_toggle_btn.toggled.connect(_on_objectives_deploy_toggled)

	# Clear button
	_objectives_clear_btn = btn_row.get_child(1)
	_objectives_clear_btn.theme_type_variation = HouseStyle.BUTTON
	_objectives_clear_btn.pressed.connect(_on_objectives_clear)

	_update_objectives_status()


## Toggle objectives deployment mode
func _on_objectives_deploy_toggled(enabled: bool) -> void:
	objectives_editing = enabled
	HouseStyle.set_selected(_objectives_toggle_btn, enabled)
	if enabled:
		_objectives_toggle_btn.text = "Stop Deploying"
		# Deselect terrain type when entering objectives mode
		selected_terrain_type = TerrainType.NONE
		_select_terrain_button(TerrainType.NONE)
	else:
		_objectives_toggle_btn.text = "Deploy Objectives"
		# Emit signal to update 3D view
		objectives_changed.emit(mission_objectives)

	grid_container.queue_redraw()


## Clear all objectives
func _on_objectives_clear() -> void:
	if mission_objectives.is_empty():
		return
	_push_undo()
	mission_objectives.clear()
	_update_objectives_status()
	grid_container.queue_redraw()
	objectives_changed.emit(mission_objectives)


## Retires the editor's history without touching the map, as a live table-size change does.
func clear_history() -> void:
	_undo_stack.clear()
	_redo_stack.clear()
	_stroke_snapshot = {}
	_rotation_gesture_snapshot = {}
	_rotation_gesture_active = false
	if _table_notice:
		_table_notice.visible = false
	_update_undo_redo_buttons()


## Clear Table removes the markers and retires this editor's history, so no later Undo/Redo brings one back.
func clear_objectives_and_history() -> void:
	mission_objectives.clear()
	clear_history()
	_update_objectives_status()
	if grid_container:
		grid_container.queue_redraw()


## Update the objectives status label and check 9" rule
func _update_objectives_status() -> void:
	if not _objectives_status_label:
		return

	var count = mission_objectives.size()
	if count == 0:
		_objectives_status_label.text = "No objectives placed"
	else:
		_objectives_status_label.text = "%d objective%s placed" % [count, "s" if count != 1 else ""]

	# Check 9" minimum distance rule
	_check_objectives_distance_rule()
	_refresh_defender_marker_banner()


func _setup_defender_marker_banner() -> void:
	var vbox := get_node_or_null("MarginContainer/VBox") as VBoxContainer
	if vbox == null: return
	var row := HBoxContainer.new(); row.alignment = BoxContainer.ALIGNMENT_CENTER; row.add_theme_constant_override("separation", HouseStyle.GAP_SECTION)
	var copy := VBoxContainer.new(); copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL; copy.add_theme_constant_override("separation", 2)
	var prompt := HouseStyle.label("", HouseStyle.BODY); prompt.name = "DefenderMarkerPromptText"; prompt.autowrap_mode = TextServer.AUTOWRAP_WORD
	copy.add_child(HouseStyle.label("SMASH & GRAB · DEFENDER OBJECTIVES", HouseStyle.EYEBROW)); copy.add_child(prompt); row.add_child(copy)
	var count_lbl := HouseStyle.label("0 / 0", HouseStyle.VALUE); count_lbl.name = "DefenderMarkerCountLabel"; count_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; count_lbl.custom_minimum_size = Vector2(68, 0); row.add_child(count_lbl)
	var btns := HouseStyle.button_row(["Auto-place", "Continue to Secrets"], HouseStyle.BUTTON, HouseStyle.H_ACTION); btns.size_flags_horizontal = Control.SIZE_SHRINK_CENTER; btns.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var auto_btn: Button = btns.get_child(0); auto_btn.name = "DefenderMarkerAutoButton"; auto_btn.custom_minimum_size = Vector2(132, HouseStyle.H_ACTION); auto_btn.pressed.connect(_on_defender_markers_confirm_pressed.bind(true))
	var ok_btn: Button = btns.get_child(1); ok_btn.name = "DefenderMarkerConfirmButton"; ok_btn.theme_type_variation = HouseStyle.PRIMARY; ok_btn.custom_minimum_size = Vector2(180, HouseStyle.H_ACTION); ok_btn.pressed.connect(_on_defender_markers_confirm_pressed.bind(false))
	row.add_child(btns)
	var banner := HouseStyle.card(row); banner.name = "DefenderMarkerPrompt"; banner.visible = false
	_defender_ui = {"banner": banner, "text": prompt, "count": count_lbl, "auto": auto_btn, "ok": ok_btn}
	vbox.add_child(banner); vbox.move_child(banner, vbox.get_node("MainContent").get_index())


func _refresh_defender_marker_banner() -> void:
	if grid_container: grid_container.queue_redraw()
	var banner := _defender_ui.get("banner") as PanelContainer
	if banner == null or defender_marker_target <= 0:
		if banner != null: banner.visible = false
		return
	if not banner.visible:
		var tab := find_child("TabObjectivesButton", true, false) as Button
		if tab != null: tab.pressed.emit()
		if _objectives_toggle_btn != null:
			_editing_for_question = not _objectives_toggle_btn.button_pressed   # what a dropped question takes back
			_objectives_toggle_btn.button_pressed = true
		banner.visible = true
	var c: Dictionary = AiEv.core.defender_marker_plan(0, defender_marker_target, mission_objectives.size(), true)
	var req := int(c["required"]); var placed := int(c["placed"]); var d := int(c["delta"]); var ok := str(c["status"]) == "ready"
	(_defender_ui["text"] as Label).text = ("D3+2 rolled %d — all %d objective markers placed. Click Continue to hide the Relic and the Trap." % [req, req]) if ok else ("D3+2 rolled %d — place %d more objective %s on the map (%d of %d placed). Click the map to add, or click a marker to remove." % [req, d, "marker" if d == 1 else "markers", placed, req] if d > 0 else "D3+2 rolled %d — remove %d objective %s from the map (%d of %d placed). Click an existing marker to remove it." % [req, -d, "marker" if -d == 1 else "markers", placed, req])
	(_defender_ui["count"] as Label).text = "%d / %d" % [placed, req]; (_defender_ui["count"] as Label).add_theme_color_override("font_color", HouseStyle.tone_ink(HouseStyle.TONE_OK if ok else HouseStyle.TONE_WARN))
	(_defender_ui["auto"] as Button).text = "Auto-place %d" % req; (_defender_ui["ok"] as Button).disabled = not ok


func _on_defender_markers_confirm_pressed(auto: bool = false) -> void:
	if defender_marker_target <= 0: return
	if not auto:
		var c: Dictionary = AiEv.core.defender_marker_plan(0, defender_marker_target, mission_objectives.size(), true)
		if str(c["status"]) != "ready": defender_markers_refused.emit(int(c["placed"]), int(c["required"]), int(c["delta"])); return
	defender_marker_target = 0
	_sync_rotation_control()
	if _objectives_toggle_btn != null and _objectives_toggle_btn.button_pressed: _objectives_toggle_btn.button_pressed = false
	_update_objectives_status(); if not auto: _emit_layout_update()
	defender_markers_done.emit(auto)


## Check if any objectives are closer than 9" and show warning
func _check_objectives_distance_rule() -> void:
	if not _objectives_warning_label:
		return

	const MIN_DISTANCE_INCHES := 9.0
	var violations: Array[String] = []

	for i in range(mission_objectives.size()):
		for j in range(i + 1, mission_objectives.size()):
			var dist = mission_objectives[i].distance_to(mission_objectives[j])
			if dist < MIN_DISTANCE_INCHES:
				violations.append("Obj %d & %d: %.1f\"" % [i + 1, j + 1, dist])

	if violations.size() > 0:
		_objectives_warning_label.text = "⚠ Too close (<9\"): " + ", ".join(violations)
	else:
		_objectives_warning_label.text = ""


func _on_save_file_selected(path: String) -> void:
	save_layout(path)


func _on_load_file_selected(path: String) -> void:
	if _guest_locked:
		return
	if (placed_pieces.is_empty() and free_cells.is_empty() and free_walls.is_empty() and mission_objectives.is_empty()) \
			or get_node_or_null("LoadConfirm") != null:
		if get_node_or_null("LoadConfirm") == null and not load_layout(path):
			push_error("Failed to load layout")
		return
	_finish_active_gesture()
	var parts := HouseStyle.overlay_sheet("Load this map?", 420)
	var root: Control = parts["root"]
	root.name = "LoadConfirm"
	var body: VBoxContainer = parts["body"]
	var msg := HouseStyle.label("Loading replaces the map you are editing. The old map does not come back." if _grid_locked else "Loading replaces the map you are editing. Ctrl+Z brings it back.", HouseStyle.BODY)
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	body.add_child(msg)
	var row := HouseStyle.button_row(["Load", "Cancel"], HouseStyle.BUTTON, HouseStyle.H_ACTION)
	body.add_child(row)
	var confirm: Button = row.get_child(0)
	confirm.name = "ConfirmLoadButton"
	confirm.theme_type_variation = HouseStyle.PRIMARY
	confirm.pressed.connect(func() -> void:
		root.name = "LoadConfirmDone"
		root.queue_free()
		if _guest_locked:
			return
		if not load_layout(path):
			push_error("Failed to load layout"))
	var cancel: Button = row.get_child(1)
	cancel.name = "CancelLoadButton"
	cancel.pressed.connect(func() -> void:
		root.name = "LoadConfirmDone"
		root.queue_free())
	(parts["close"] as Button).pressed.connect(cancel.pressed.emit)
	add_child(root)


func set_table_size(size_feet: Vector2) -> void:
	# Check if table size actually changed
	var size_changed = table_size_feet != size_feet

	# CRITICAL: If table size changed and we have terrain/objective data, clear it
	# Grid cell coordinates are ABSOLUTE and become invalid when grid dimensions change
	if size_changed:
		var had_map := not (placed_pieces.is_empty() and free_cells.is_empty() and free_walls.is_empty() and mission_objectives.is_empty())
		var pieces := placed_pieces.size()
		var objs := mission_objectives.size()
		table_size_feet = size_feet
		if not placed_pieces.is_empty() or not free_cells.is_empty() or not free_walls.is_empty():
			push_warning("Table size changed - clearing terrain data (grid coordinates are now invalid)")
			placed_pieces.clear()
			_clear_free_terrain()
			grid_cells.clear()
			wall_segments.clear()
			placed_objects.clear()
			_selected_piece_id = -1
		if not mission_objectives.is_empty():
			push_warning("Table size changed - clearing mission objectives (coordinates are now invalid)")
			mission_objectives.clear()
			_update_objectives_status()
		_cancel_map_input()
		_undo_stack.clear()
		_redo_stack.clear()
		_update_undo_redo_buttons()
		if had_map:
			_show_table_notice("Table size changed - cleared %d piece%s, %d objective%s." % [
				pieces, "" if pieces == 1 else "s", objs, "" if objs == 1 else "s"])
		elif _table_notice:
			_table_notice.visible = false

	grid_container.queue_redraw()
	_update_stats()
	# NOTE: Don't emit layout_updated here - it may be called during initialization
	# before terrain_overlay exists. Updates are sent when user closes editor.


## Ends a held paint stroke, drag or partial custom zone without adding a history step.
func _cancel_map_input() -> void:
	_stroke_snapshot = {}
	_rotation_gesture_snapshot = {}
	_rotation_gesture_active = false
	is_painting = false
	_is_panning = false
	_dragging_piece = false
	_drag_pushed = false
	_end_custom_zone_drawing()


func _show_table_notice(text: String) -> void:
	if _modular_terrain_panel == null:
		return
	if _table_notice == null:
		_table_notice = HouseStyle.label("", HouseStyle.SMALL)
		_table_notice.name = "TableSizeNotice"
		_table_notice.autowrap_mode = TextServer.AUTOWRAP_WORD
		_table_notice.add_theme_color_override("font_color", HouseStyle.WARN)
		_modular_terrain_panel.add_child(_table_notice)
		_modular_terrain_panel.move_child(_table_notice, 0)
	_table_notice.text = text
	_table_notice.visible = true


func _calculate_grid_dimensions() -> Vector2i:
	var width_inches = table_size_feet.x * 12.0
	var height_inches = table_size_feet.y * 12.0

	# Use diagonal to ensure grid covers entire table at any rotation
	var diagonal = sqrt(width_inches * width_inches + height_inches * height_inches)
	var grid_size = int(ceil(diagonal / GRID_SIZE_INCHES))

	# Round UP to even number to ensure intersection point at center
	# Even number of cells → odd number of lines → center line exists
	# E.g., 30 cells → 31 lines (0-30) → line 15 is center
	if grid_size % 2 != 0:
		grid_size += 1

	return Vector2i(grid_size, grid_size)


func _update_stats() -> void:
	if stats_label == null or recommendations_label == null:
		return  # the editor runs without its UI built (headless tools): nothing to show the stats on
	var grid_dims = _calculate_grid_dimensions()
	# The square grid includes padding for rotation. Only the table contributes area.
	var total_cells := _get_valid_cell_range().get_area()

	var counts := {
		TerrainType.NONE: 0,
		TerrainType.RUINS: 0,
		TerrainType.FOREST: 0,
		TerrainType.CONTAINER: 0,
		TerrainType.DANGEROUS: 0
	}

	for cell_pos in grid_cells:
		if not _is_cell_within_table_bounds(cell_pos, grid_dims):
			continue
		var type = grid_cells[cell_pos]
		counts[type] += 1

	counts[TerrainType.NONE] = total_cells - (counts[TerrainType.RUINS] + counts[TerrainType.FOREST] + counts[TerrainType.CONTAINER] + counts[TerrainType.DANGEROUS])

	# Count terrain pieces (connected cells of same type count as one piece)
	var piece_counts = _count_terrain_pieces()
	var total_pieces = piece_counts[TerrainType.RUINS] + piece_counts[TerrainType.FOREST] + piece_counts[TerrainType.CONTAINER] + piece_counts[TerrainType.DANGEROUS]

	# Calculate coverage percentages
	var terrain_cells = counts[TerrainType.RUINS] + counts[TerrainType.FOREST] + counts[TerrainType.CONTAINER] + counts[TerrainType.DANGEROUS]
	var coverage_pct := table_coverage_pct()

	# Blocking LOS = everything that provides cover (Ruins, Forest, Container)
	var blocking_pieces = piece_counts[TerrainType.RUINS] + piece_counts[TerrainType.FOREST] + piece_counts[TerrainType.CONTAINER]

	# Cover = Ruins, Forest, Container
	var cover_pieces = piece_counts[TerrainType.RUINS] + piece_counts[TerrainType.FOREST] + piece_counts[TerrainType.CONTAINER]

	# Difficult = Forest only
	var difficult_pieces = piece_counts[TerrainType.FOREST]

	# Dangerous pieces
	var dangerous_pieces = piece_counts[TerrainType.DANGEROUS]

	# Calculate piece percentages (relative to total terrain pieces)
	var blocking_pct = (float(blocking_pieces) / total_pieces) * 100.0 if total_pieces > 0 else 0.0
	var cover_pct = (float(cover_pieces) / total_pieces) * 100.0 if total_pieces > 0 else 0.0
	var difficult_pct = (float(difficult_pieces) / total_pieces) * 100.0 if total_pieces > 0 else 0.0

	stats_label.text = """Coverage: %.1f%% (%d/%d cells)
Terrain Pieces: %d

Pieces by type:
  Ruins: %d | Forest: %d
  Container: %d | Dangerous: %d

Of %d pieces:
• Blocking LOS: %d (%.0f%%)
• Cover: %d (%.0f%%)
• Difficult: %d (%.0f%%)""" % [
		coverage_pct, terrain_cells, total_cells,
		total_pieces,
		piece_counts[TerrainType.RUINS],
		piece_counts[TerrainType.FOREST],
		piece_counts[TerrainType.CONTAINER],
		piece_counts[TerrainType.DANGEROUS],
		total_pieces,
		blocking_pieces, blocking_pct,
		cover_pieces, cover_pct,
		difficult_pieces, difficult_pct
	]

	_update_recommendations_with_values(total_pieces, coverage_pct, blocking_pct, cover_pct, difficult_pct, dangerous_pieces)


func _count_terrain_pieces() -> Dictionary:
	## Count connected terrain pieces using flood fill
	## Adjacent cells of the same type count as ONE piece
	var piece_counts := {
		TerrainType.RUINS: 0,
		TerrainType.FOREST: 0,
		TerrainType.CONTAINER: 0,
		TerrainType.DANGEROUS: 0
	}

	var visited := {}

	for cell_pos in grid_cells:
		if visited.has(cell_pos):
			continue

		var terrain_type = grid_cells[cell_pos]
		if terrain_type == TerrainType.NONE:
			continue

		# Flood fill to find all connected cells of same type
		_flood_fill(cell_pos, terrain_type, visited)
		piece_counts[terrain_type] += 1

	return piece_counts


func _flood_fill(start: Vector2i, terrain_type: int, visited: Dictionary) -> void:
	## Mark all connected cells of the same type as visited
	var stack := [start]

	while stack.size() > 0:
		var current = stack.pop_back()

		if visited.has(current):
			continue

		if not grid_cells.has(current):
			continue

		if grid_cells[current] != terrain_type:
			continue

		visited[current] = true

		# Check 4 neighbors (orthogonal only - not diagonal)
		var neighbors := [
			Vector2i(current.x + 1, current.y),
			Vector2i(current.x - 1, current.y),
			Vector2i(current.x, current.y + 1),
			Vector2i(current.x, current.y - 1)
		]

		for neighbor in neighbors:
			if not visited.has(neighbor):
				stack.append(neighbor)


## Coverage numbers and the OPR guidelines live together in one sunken card. The guideline text stays in
## RecommendationsLabel (hidden: it is the text source); the visible rows are one Label per line so a
## met guideline reads green and a missed one amber.
func _build_stats_card(body: Control) -> void:
	var stats := body.get_node_or_null("StatsLabel") as Label
	var recs := body.get_node_or_null("RecommendationsLabel") as Label
	if stats == null or recs == null:
		return
	var box := VBoxContainer.new()
	box.name = "StatsBox"
	var card := HouseStyle.card(box)
	card.name = "StatsCard"
	body.add_child(card)
	stats.reparent(box)
	stats.theme_type_variation = HouseStyle.SMALL
	stats.autowrap_mode = TextServer.AUTOWRAP_WORD
	recs.reparent(box)
	recs.visible = false
	_guideline_rows = VBoxContainer.new()
	_guideline_rows.name = "GuidelineRows"
	box.add_child(_guideline_rows)


## Rebuild the visible guideline rows from the guideline text (one Label per non-empty line).
func _rebuild_guideline_rows() -> void:
	if _guideline_rows == null or recommendations_label == null:
		return
	for child in _guideline_rows.get_children():
		_guideline_rows.remove_child(child)
		child.queue_free()
	for line in recommendations_label.text.split("\n"):
		if line.strip_edges().is_empty():
			continue
		var row := HouseStyle.label(line, HouseStyle.SMALL)
		row.autowrap_mode = TextServer.AUTOWRAP_WORD
		if line.begins_with("\u2713"):
			row.add_theme_color_override("font_color", HouseStyle.tone_ink(HouseStyle.TONE_OK))
		elif line.begins_with("\u2717"):
			row.add_theme_color_override("font_color", HouseStyle.WARN)
		elif line.ends_with(":"):
			row.theme_type_variation = HouseStyle.CAPTION
		_guideline_rows.add_child(row)


func _update_recommendations() -> void:
	_update_stats()


## The share of the table covered by terrain cells, in percent: cells on the table only, over the table's own cells (the
## square grid's rotation padding is no table). The guideline line's figure and the setup rail's (SetupLayout.facts).
func table_coverage_pct() -> float:
	var dims = _calculate_grid_dimensions()
	var total := _get_valid_cell_range().get_area()
	var covered := 0
	for cell_pos in grid_cells:
		if grid_cells[cell_pos] != TerrainType.NONE and _is_cell_within_table_bounds(cell_pos, dims):
			covered += 1
	return 100.0 * covered / total if total > 0 else 0.0


func _update_recommendations_with_values(total_pieces: int, coverage_pct: float, blocking_pct: float, cover_pct: float, difficult_pct: float, dangerous_pieces: int) -> void:
	var minimum: int = TERRAIN_MINIMUM[_terrain_system]
	var standard := GameSystem.default_board_feet(_terrain_system)
	# Beginner's Guide v3.6.0, Terrain Placement, p. 11 (Regiments p. 13): coverage, mix and gaps.
	var coverage_goal := 50 if GameSystem.scale(_terrain_system) == GameSystem.SCALE_SKIRMISH else 25
	var pieces_ok := total_pieces >= minimum
	var coverage_ok := coverage_pct >= coverage_goal
	var blocking_ok = blocking_pct >= 50.0
	var cover_ok = cover_pct >= 33.0
	var difficult_ok = difficult_pct >= 33.0
	var dangerous_ok = dangerous_pieces >= 2

	# Extended guidelines
	var extended = _check_extended_guidelines()

	var check_mark = "✓"
	var cross_mark = "✗"

	recommendations_label.text = """OPR Core Rules · The Battlefield:
Standard table: %d × %d ft
%s %d+ terrain pieces (have: %d)
Smaller tables: deploy armies at least 24" apart.

Beginner's Guide · Terrain Placement (p. %d):
%s At least %d%% table coverage (%.1f%%)
%s 50%% should block LOS (%.0f%%)
%s 33%% should provide cover (%.0f%%)
%s 33%% should be difficult (%.0f%%)
%s 1 dangerous piece per player (have: %d)
%s Max %d" gap between terrain (estimate: %s)

Tip: Connected cells = 1 piece""" % [
		standard.x, standard.y,
		check_mark if pieces_ok else cross_mark, minimum, total_pieces,
		13 if _terrain_system == "aofr" else 11,
		check_mark if coverage_ok else cross_mark, coverage_goal, coverage_pct,
		check_mark if blocking_ok else cross_mark, blocking_pct,
		check_mark if cover_ok else cross_mark, cover_pct,
		check_mark if difficult_ok else cross_mark, difficult_pct,
		check_mark if dangerous_ok else cross_mark, dangerous_pieces,
		check_mark if extended.max_gap_ok else cross_mark, extended.limit_inches, extended.max_gap_text
	]

	_rebuild_guideline_rows()


func _get_grid_rect() -> Rect2:
	## Calculate the BASE grid rectangle that maintains table aspect ratio
	## This is without zoom/pan - used for internal calculations
	var table_aspect = table_size_feet.x / table_size_feet.y
	var available_size = grid_container.size
	var grid_size: Vector2

	if available_size.x / available_size.y > table_aspect:
		grid_size.y = available_size.y
		grid_size.x = grid_size.y * table_aspect
	else:
		grid_size.x = available_size.x
		grid_size.y = grid_size.x / table_aspect

	var offset = (available_size - grid_size) / 2.0
	return Rect2(offset, grid_size)


func _get_zoomed_grid_rect() -> Rect2:
	## Calculate the grid rectangle WITH zoom and pan applied
	## This is used for mouse interaction and drawing
	var base_rect = _get_grid_rect()

	# Calculate new size (zoomed)
	var new_size = base_rect.size * zoom_level

	# Calculate new position (centered, then panned)
	var container_center = grid_container.size / 2.0
	var new_pos = container_center - new_size / 2.0 + pan_offset * zoom_level

	return Rect2(new_pos, new_size)


func _get_cell_at_screen_pos(screen_pos: Vector2) -> Vector2i:
	var grid_dims = _calculate_grid_dimensions()
	var grid_rect = _get_zoomed_grid_rect()  # Use zoomed rect for mouse interaction

	# Calculate cell size using same method as grid drawing
	# (pixels per inch * 3" grid size) - includes zoom
	var table_size_inches = table_size_feet * 12.0
	var pixels_per_inch_x = grid_rect.size.x / table_size_inches.x
	var pixels_per_inch_y = grid_rect.size.y / table_size_inches.y
	var cell_size = Vector2(
		GRID_SIZE_INCHES * pixels_per_inch_x,
		GRID_SIZE_INCHES * pixels_per_inch_y
	)

	# Get position relative to grid container using proper coordinate transform
	var local_pos = grid_container.get_local_mouse_position()

	# Get center of grid (grid is centered in the container with zoom/pan)
	var center = grid_rect.position + grid_rect.size / 2.0

	# Half grid cells for centering calculation
	var half_grid_cells = Vector2(grid_dims.x / 2.0, grid_dims.y / 2.0)

	# Apply inverse rotation around center to get position in grid coordinate system
	var pos_from_center = local_pos - center
	var angle_rad = deg_to_rad(-grid_rotation_degrees)
	var rotated_pos = Vector2(
		pos_from_center.x * cos(angle_rad) - pos_from_center.y * sin(angle_rad),
		pos_from_center.x * sin(angle_rad) + pos_from_center.y * cos(angle_rad)
	)

	# Convert from center-relative position to cell coordinates
	# Cell (x,y) has its center at ((x - half_grid_cells.x + 0.5) * cell_size.x, ...)
	# So to get cell from position: cell_x = pos / cell_size + half_grid_cells - 0.5
	var cell_x = int(floor(rotated_pos.x / cell_size.x + half_grid_cells.x))
	var cell_y = int(floor(rotated_pos.y / cell_size.y + half_grid_cells.y))

	return Vector2i(cell_x, cell_y)


func _get_mirrored_cell(cell: Vector2) -> Vector2:
	## Get the point-symmetric (180° rotated) position relative to TABLE center
	## Cell coordinates are in 1" units (floats for precision)
	var valid_range = _get_valid_cell_range()
	# Convert cell bounds to inch bounds (multiply by 3)
	var table_min_x = valid_range.position.x * 3.0
	var table_min_y = valid_range.position.y * 3.0
	var table_max_x = (valid_range.position.x + valid_range.size.x) * 3.0
	var table_max_y = (valid_range.position.y + valid_range.size.y) * 3.0
	# Mirror: inch position at min maps to max, position at max maps to min
	return Vector2(table_min_x + table_max_x - cell.x, table_min_y + table_max_y - cell.y)


func _inch_to_screen_pos(inch_pos: Vector2) -> Vector2:
	## Convert 1" coordinates (floats for precision) to screen position
	## Uses zoomed grid rect for proper display
	var grid_dims = _calculate_grid_dimensions()
	var grid_rect = _get_zoomed_grid_rect()  # Use zoomed rect
	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(grid_rotation_degrees)

	var table_size_inches = table_size_feet * 12.0
	var pixels_per_inch_x = grid_rect.size.x / table_size_inches.x
	var pixels_per_inch_y = grid_rect.size.y / table_size_inches.y

	var half_inches_x = grid_dims.x * 3.0 / 2.0
	var half_inches_y = grid_dims.y * 3.0 / 2.0

	var local_x = (inch_pos.x - half_inches_x) * pixels_per_inch_x
	var local_y = (inch_pos.y - half_inches_y) * pixels_per_inch_y
	var cos_a = cos(angle_rad)
	var sin_a = sin(angle_rad)
	return Vector2(
		local_x * cos_a - local_y * sin_a,
		local_x * sin_a + local_y * cos_a
	) + center


func _is_valid_cell(cell: Vector2i) -> bool:
	## Check if 3" cell is within grid bounds (for terrain painting)
	var grid_dims = _calculate_grid_dimensions()
	return cell.x >= 0 and cell.x < grid_dims.x and cell.y >= 0 and cell.y < grid_dims.y


func _is_valid_inch_pos(inch_pos: Vector2) -> bool:
	## Check if 1" coordinate (float) is within the table boundary
	## When grid is rotated, we must check screen position against table bounds
	if not inch_pos.is_finite(): return false   # a click before the grid has its size
	var grid_rect = _get_zoomed_grid_rect()  # Use zoomed rect
	var screen_pos = _inch_to_screen_pos(inch_pos)
	# Add small tolerance for boundary snap points
	var tolerance = 2.0 * zoom_level  # Scale tolerance with zoom
	var expanded_rect = grid_rect.grow(tolerance)
	return expanded_rect.has_point(screen_pos)


## The editor's questions sit over the grid, so their buttons must not also press the map beneath them.
func _question_open() -> bool:
	return get_node_or_null("ClearConfirm") != null or get_node_or_null("LoadConfirm") != null


## End the running pointer gesture once when a question opens, keeping its one undo step.
func _finish_active_gesture() -> void:
	_is_panning = false
	if is_painting:
		_end_stroke()
		is_painting = false
	if _dragging_piece:
		_dragging_piece = false
		_drag_pushed = false
	if _dragging_vertex:
		_end_stroke()
		_finish_vertex_drag()


func _finish_vertex_drag() -> void:
	_dragging_vertex = false
	_dragging_player = 0
	_dragging_index = -1
	if _custom_zone_status_label:
		_custom_zone_status_label.text = "P1: %d vertices | P2: %d vertices" % [
			custom_zone_vertices_p1.size(), custom_zone_vertices_p2.size()
		]
	deployment_type_changed.emit(DeploymentType.CUSTOM)


## Ends an unfinished custom-zone drawing without discarding the vertices already set.
func _end_custom_zone_drawing() -> void:
	if not custom_zone_editing and not _dragging_vertex:
		return
	custom_zone_editing = false
	if _dragging_vertex:
		_end_stroke()
	_dragging_vertex = false
	_dragging_player = 0
	_dragging_index = -1
	if _custom_zone_status_label:
		_custom_zone_status_label.text = "Click grid to add zone vertices"
	if _custom_zone_start_btn:
		_custom_zone_start_btn.disabled = false
	if _custom_zone_confirm_btn:
		_custom_zone_confirm_btn.disabled = true
	_sync_symmetry_checks()
	if grid_container:
		grid_container.queue_redraw()


## A defender marker pick owns the click before any custom-zone drawing or terrain tool.
func _place_defender_marker(screen_pos: Vector2) -> void:
	var inch_pos := _get_inch_at_screen_pos(screen_pos)
	if _is_valid_inch_pos(inch_pos):
		_toggle_objective_at_position(objective_inches(inch_pos, false))


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if _question_open():
		return
	if defender_marker_target > 0 and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_on_close_pressed(); get_viewport().set_input_as_handled(); return
	if vip_pick_active:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_on_close_pressed()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			var vip_click: Vector2 = grid_container.get_global_transform_with_canvas().affine_inverse() * event.position
			if Rect2(Vector2.ZERO, grid_container.size).has_point(vip_click):
				try_vip_pick(_get_inch_at_screen_pos(event.position, false))
				get_viewport().set_input_as_handled()
			return
	if marker_pick_active:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_on_close_pressed()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			var pick_click: Vector2 = grid_container.get_global_transform_with_canvas().affine_inverse() * event.position
			if Rect2(Vector2.ZERO, grid_container.size).has_point(pick_click):
				try_marker_pick(objective_inches(_get_inch_at_screen_pos(event.position, false), false))
				get_viewport().set_input_as_handled()
			return
	if relic_drop_active:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_on_close_pressed()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			var local_click: Vector2 = grid_container.get_global_transform_with_canvas().affine_inverse() * event.position
			if Rect2(Vector2.ZERO, grid_container.size).has_point(local_click):
				try_relic_drop(_get_inch_at_screen_pos(event.position, false))
				get_viewport().set_input_as_handled()
			return

	# Check if mouse is over the grid container (for zoom/pan to work within container bounds)
	var container_rect = Rect2(Vector2.ZERO, grid_container.size)
	var local_mouse = grid_container.get_local_mouse_position()
	var mouse_in_grid = container_rect.has_point(local_mouse)

	# Keyboard shortcuts (skip while a text field is focused so filenames type normally)
	if not _guest_locked and event is InputEventKey and event.pressed and not event.echo \
			and not (get_viewport().gui_get_focus_owner() is LineEdit):
		var placing := _terrain_tab_open and (editor_mode == EditorMode.PLACE_PREFAB or editor_mode == EditorMode.MOVE_PIECES)
		if event.ctrl_pressed and event.keycode == KEY_Y:
			redo()
			get_viewport().set_input_as_handled()
			return
		if event.ctrl_pressed and event.keycode == KEY_Z:
			if event.shift_pressed:
				redo()
			else:
				undo()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_R and placing:
			_rotate_active()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_F and placing:
			_flip_active()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_DELETE and editor_mode == EditorMode.MOVE_PIECES:
			_delete_selected_piece()
			get_viewport().set_input_as_handled()
			return

	# Handle zoom with mouse wheel (only when mouse is in grid area)
	if event is InputEventMouseButton:
		if mouse_in_grid:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
				_handle_wheel(true, event.shift_pressed, local_mouse)
				get_viewport().set_input_as_handled()
				return
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
				_handle_wheel(false, event.shift_pressed, local_mouse)
				get_viewport().set_input_as_handled()
				return

		# Handle middle mouse button for panning
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			if event.pressed and mouse_in_grid:
				_is_panning = true
				_last_pan_pos = event.position
				get_viewport().set_input_as_handled()
			else:
				_is_panning = false
			return

	# Handle pan motion
	if event is InputEventMouseMotion and _is_panning:
		var delta = event.position - _last_pan_pos
		pan_offset += delta / zoom_level
		_last_pan_pos = event.position
		grid_container.queue_redraw()
		get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				if _guest_locked and defender_marker_target <= 0:
					return
				if defender_marker_target > 0:
					if not Rect2(Vector2.ZERO, grid_container.size).has_point(grid_container.get_global_transform_with_canvas().affine_inverse() * event.position): return
					_place_defender_marker(event.global_position)
					return
				# Check if clicking on an existing vertex (for dragging)
				# Allow dragging whenever custom zones are selected (not just during editing)
				var has_custom_zones = deployment_type == DeploymentType.CUSTOM and (
					custom_zone_vertices_p1.size() > 0 or custom_zone_vertices_p2.size() > 0
				)
				if custom_zone_editing or has_custom_zones:
					var vertex_hit = _find_vertex_at_screen_pos(event.global_position)
					if vertex_hit.player > 0:
						# Start dragging this vertex
						_dragging_vertex = true
						_dragging_player = vertex_hit.player
						_dragging_index = vertex_hit.index
						_begin_stroke()
						if _custom_zone_status_label:
							_custom_zone_status_label.text = "Dragging P%d vertex %d..." % [
								vertex_hit.player, vertex_hit.index + 1
							]
						return
				# Not dragging a vertex.
				# Objective / custom-zone editing ALWAYS take priority over the terrain
				# editor mode — they route through _paint_at_position regardless of mode.
				if objectives_editing or custom_zone_editing:
					if defender_marker_target > 0 and not Rect2(Vector2.ZERO, grid_container.size).has_point(grid_container.get_global_transform_with_canvas().affine_inverse() * event.position): return
					_paint_at_position(event.global_position)
				# The rotation grid extends behind the toolbox. Only start terrain
				# edits inside the viewport, and leave the press for the control there.
				elif not mouse_in_grid or not grid_container.get_global_rect().has_point(event.position):
					return
				elif not _terrain_tab_open:   # the Objectives / Deployment tab: a click places no terrain
					return
				elif editor_mode == EditorMode.MOVE_PIECES:
					var grab_cell := _get_cell_at_screen_pos(event.global_position)
					var grab_idx := _piece_index_at_cell(grab_cell)
					if grab_idx >= 0:
						_selected_piece_id = placed_pieces[grab_idx]["id"]
						_dragging_piece = true
						_drag_pushed = false
						_drag_grab_offset = placed_pieces[grab_idx]["origin"] - grab_cell
					else:
						_selected_piece_id = -1
					grid_container.queue_redraw()
				elif editor_mode == EditorMode.PLACE_WALLS or editor_mode == EditorMode.PLACE_PREFAB:
					# Single click only; place_prefab / add_wall_segment push their own undo
					_paint_at_position(event.global_position)
				else:
					# PAINT_CELLS: one undo snapshot per stroke (kept only if the stroke changed something)
					_begin_stroke()
					is_painting = true
					_paint_at_position(event.global_position)
			else:
				# Mouse released
				if _dragging_vertex:
					_end_stroke()
					_finish_vertex_drag()
				if is_painting:
					_end_stroke()
				is_painting = false
				_dragging_piece = false
				_drag_pushed = false

		# Right-click to remove walls in PLACE_WALLS mode
		elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed and not _guest_locked:
			if editor_mode == EditorMode.PLACE_WALLS and _terrain_tab_open:
				var edge := _get_edge_at_screen_pos(event.global_position)
				if edge.x >= 0:
					remove_wall_segment(Vector2i(edge.x, edge.y), edge.z)
					_update_modular_status()
				get_viewport().set_input_as_handled()

	elif event is InputEventMouseMotion and not _guest_locked:
		if _dragging_vertex:
			_move_vertex_to_screen_pos(event.global_position)
		elif _dragging_piece:
			_drag_selected_piece(event.global_position)
		elif is_painting:
			_paint_at_position(event.global_position)
		elif editor_mode == EditorMode.PLACE_PREFAB and mouse_in_grid and terrain_tool_live():
			_preview_cell = _get_cell_at_screen_pos(event.global_position)
			_preview_active = true
			grid_container.queue_redraw()


## Whether the terrain tools act: the Terrain tab is shown and no objective or zone is being placed.
func terrain_tool_live() -> bool:
	return _terrain_tab_open and not objectives_editing and not custom_zone_editing


## Paint or erase one cell (and its mirror) and refresh only the grid cells; walls and objects stay.
func _paint_cell(cell: Vector2i) -> void:
	var cells: Array[Vector2i] = [cell]
	if point_symmetry_enabled: cells.append(Vector2i(_get_mirrored_cell(cell)))
	var changed := false
	for c: Vector2i in cells:
		if selected_terrain_type == TerrainType.NONE:
			changed = free_cells.erase(c) or changed
		elif free_cells.get(c) != selected_terrain_type:
			free_cells[c] = selected_terrain_type
			changed = true
	if not changed: return
	var kept: Array = placed_objects.filter(func(o: Dictionary) -> bool: return _piece_index_at_cell(o.cell) >= 0)
	placed_objects.assign(kept + loaded_map.get("objects", []).filter(_loaded_object_stands))
	for c: Vector2i in cells:
		var owner := _piece_index_at_cell(c)
		grid_cells[c] = TerrainPrefabs.terrain_type(placed_pieces[owner]["prefab_key"]) if owner >= 0 else int(free_cells.get(c, -1))
		if int(grid_cells[c]) < 0: grid_cells.erase(c)
	_refresh_derived_view()


func _paint_at_position(screen_pos: Vector2) -> void:
	if defender_marker_target > 0:
		_place_defender_marker(screen_pos)
		return
	# Check if we're editing custom deployment zones - use snap points
	if custom_zone_editing:
		var snap_result = _find_nearest_boundary_snap_point(screen_pos)
		if snap_result.found:
			_handle_custom_zone_click(snap_result.cell)
		else:
			# Fallback to 1" grid position if no snap point nearby
			var inch_pos = _get_inch_at_screen_pos(screen_pos)
			if _is_valid_inch_pos(inch_pos):
				_handle_custom_zone_click(inch_pos)
		return

	# If in objectives editing mode, place objectives on 1" grid
	if objectives_editing:
		var inch_pos = _get_inch_at_screen_pos(screen_pos)
		if _is_valid_inch_pos(inch_pos):
			_toggle_objective_at_position(objective_inches(inch_pos, false))
		return

	# Wall placement mode
	if editor_mode == EditorMode.PLACE_WALLS:
		_handle_wall_click(screen_pos)
		return

	# Prefab placement mode: one click drops a complete canonical piece (with orientation)
	if editor_mode == EditorMode.PLACE_PREFAB:
		var prefab_cell := _get_cell_at_screen_pos(screen_pos)
		if _is_valid_cell(prefab_cell):
			place_prefab(selected_prefab_key, prefab_cell, _preview_rotation, _preview_flip, point_symmetry_enabled)
		return

	# Paint free cells (undo snapshot is pushed once at stroke start in _input)
	var cell = _get_cell_at_screen_pos(screen_pos)
	if _is_valid_cell(cell):
		_paint_cell(cell)


## Adopt the map of a saved game or of the host in place of the editor's own. Writes the SOURCE model (free_cells / free_walls /
## loaded_map) as well as the derived one, so the next _rebuild_derived() keeps it. `size_feet` = the table it was made for.
func apply_synced_layout(cells: Dictionary, walls: Array, objects: Array, rotation_degrees: float, size_feet := table_size_feet) -> void:
	table_size_feet = size_feet
	_cancel_map_input()
	_selected_piece_id = -1
	placed_pieces.clear()
	loaded_map = {} if cells.is_empty() and walls.is_empty() else {"cells": cells.duplicate(true), "objects": objects.duplicate(true)}
	free_cells = cells.duplicate(true)
	free_walls.assign(walls.duplicate(true))
	_undo_stack.clear()
	_redo_stack.clear()
	grid_cells = cells.duplicate(true)
	wall_segments.assign(walls.duplicate(true))
	placed_objects.assign(objects.duplicate(true))
	grid_rotation_degrees = rotation_degrees
	_sync_rotation_control()
	_update_undo_redo_buttons()
	if grid_container:
		grid_container.queue_redraw()


## Adopt the decoded source model of a saved game: pieces, cells, free walls and loaded map.
func apply_map_model(model: Dictionary, rotation_degrees: float, size_feet: Vector2, derived: Dictionary = {}) -> void:
	table_size_feet = size_feet
	_cancel_map_input()
	_selected_piece_id = -1
	grid_rotation_degrees = rotation_degrees
	_undo_stack.clear()
	_redo_stack.clear()
	var snap := {"pieces": model["pieces"], "free_cells": model["free_cells"],
		"free_walls": model["free_walls"], "loaded_map": model.get("loaded_map", {}),
		"next_id": model["next_id"]}
	if derived.has("wall_segments"):
		snap["wall_segments"] = derived["wall_segments"]
	if derived.has("placed_objects"):
		snap["placed_objects"] = derived["placed_objects"]
	_apply_snapshot(snap)
	_update_undo_redo_buttons()


func _emit_layout_update() -> void:
	layout_updated.emit(grid_cells.duplicate(), table_size_feet, grid_rotation_degrees,
		wall_segments.duplicate(), placed_objects.duplicate())


## Auto-generate terrain layout following OPR guidelines
## Respects point symmetry if enabled, maintains 3" minimum spacing
func _generate_terrain_layout() -> void:
	# Keep trying until we successfully place all required terrain
	var max_retries = 10
	var success = false

	for retry in range(max_retries):
		placed_pieces.clear()

		if _try_generate_layout(retry):
			success = true
			break

	if not success:
		push_error("Failed to generate compliant terrain layout after %d attempts" % max_retries)
		print("Grid rotation: %.1f°, Table size: %.0fx%.0f feet, Point symmetry: %s" % [
			grid_rotation_degrees, table_size_feet.x, table_size_feet.y,
			"enabled" if point_symmetry_enabled else "disabled"
		])


## Attempt to generate a complete terrain layout
func _try_generate_layout(retry: int) -> bool:
	var grid_dims = _calculate_grid_dimensions()

	# Define terrain piece templates (in grid cells: width x height)
	var piece_templates := {
		TerrainType.RUINS: [
			Vector2i(3, 3),  # 9"x9"
			Vector2i(3, 2),  # 9"x6"
		],
		TerrainType.FOREST: [
			Vector2i(3, 3),  # 9"x9"
		],
		TerrainType.DANGEROUS: [
			Vector2i(2, 3),  # 6"x9"
		],
		TerrainType.CONTAINER: [
			Vector2i(2, 1),  # 6"x3"
		]
	}

	# Keep the standard opening mix. On crowded boards retry with more compact blockers
	# instead of lowering the system minimum or accepting a half-filled layout.
	var minimum: int = TERRAIN_MINIMUM[_terrain_system]
	var forests := maxi(1, mini(6, ceili(minimum / 3.0) + 1) - retry)
	var ruins := maxi(1, mini(5, floori(minimum / 3.0)) - retry)
	var target_pieces := {
		TerrainType.RUINS: ruins,
		TerrainType.FOREST: forests,
		TerrainType.CONTAINER: maxi(4, minimum - forests - ruins - 2),
		TerrainType.DANGEROUS: 2
	}

	var tracked := []  # spacing tracker: [{pos, size, type}] (not the member placed_pieces)
	var max_attempts = 500  # Increased for larger tables

	# Place pieces with symmetry support
	# Use explicit ordering to ensure all types are attempted
	var terrain_order = [TerrainType.FOREST, TerrainType.RUINS, TerrainType.CONTAINER, TerrainType.DANGEROUS]

	for terrain_type in terrain_order:
		if not target_pieces.has(terrain_type):
			continue

		var count = target_pieces[terrain_type]
		var templates = piece_templates[terrain_type]

		# When symmetry is enabled, place half the pieces (they will be mirrored)
		var pieces_to_place = count if not point_symmetry_enabled else int(ceil(count / 2.0))

		# Calculate valid cell range based on table bounds (at 0° rotation)
		# This ensures pieces are placed within the actual table, not just the grid
		var valid_range = _get_valid_cell_range()

		for i in range(pieces_to_place):
			for attempt in range(max_attempts):
				# Pick random template
				var template = templates[randi() % templates.size()]

				# Pick random position WITHIN VALID TABLE BOUNDS
				var min_x = valid_range.position.x
				var min_y = valid_range.position.y
				var max_x = valid_range.end.x - template.x
				var max_y = valid_range.end.y - template.y

				if max_x <= min_x or max_y <= min_y:
					break

				# Random position across entire table
				var pos = Vector2i(
					min_x + randi() % (max_x - min_x + 1),
					min_y + randi() % (max_y - min_y + 1)
				)

				# Check if placement is valid (3" minimum spacing)
				if _can_place_piece(pos, template, tracked):
					var prefab := _template_to_prefab(terrain_type, template)
					# If symmetry is enabled, check if mirrored position is also valid
					if point_symmetry_enabled:
						var mirrored_pos = _mirror_position(pos, template, grid_dims)

						# The original is not in tracked yet. Keep the pair one cell apart, too.
						if Rect2i(pos, template).grow(1).intersects(Rect2i(mirrored_pos, template)):
							continue
						if not _can_place_piece(mirrored_pos, template, tracked):
							continue  # Try another position

						# Place both original and mirrored piece as prefab pieces
						_add_piece(prefab["key"], pos, prefab["rotation"], false)
						tracked.append({"pos": pos, "size": template, "type": terrain_type})

						# Point symmetry: mirrored piece is rotated 180° so its walls land
						# on the opposite corner (true point-symmetric layout).
						_add_piece(prefab["key"], mirrored_pos, (int(prefab["rotation"]) + 180) % 360, false)
						tracked.append({"pos": mirrored_pos, "size": template, "type": terrain_type})
					else:
						# No symmetry - just place the piece
						_add_piece(prefab["key"], pos, prefab["rotation"], false)
						tracked.append({"pos": pos, "size": template, "type": terrain_type})

					break

	return placed_pieces.size() >= minimum


## Mirror a position across the TABLE center (point symmetry)
## For a piece at position pos with given piece_size, returns the mirrored top-left corner position
## IMPORTANT: Uses table bounds, not grid bounds, for correct edge-to-edge mirroring
func _mirror_position(pos: Vector2i, piece_size: Vector2i, _grid_dims: Vector2i) -> Vector2i:
	# Get actual table bounds in grid coordinates
	var valid_range = _get_valid_cell_range()
	var table_min_x = valid_range.position.x
	var table_min_y = valid_range.position.y
	var table_max_x = valid_range.position.x + valid_range.size.x - 1
	var table_max_y = valid_range.position.y + valid_range.size.y - 1

	# Point symmetry: a piece at the top-left edge should mirror to bottom-right edge
	# The mirrored piece's bottom-right corner should match the original's distance from top-left
	var mirrored_x = table_min_x + table_max_x - pos.x - piece_size.x + 1
	var mirrored_y = table_min_y + table_max_y - pos.y - piece_size.y + 1

	return Vector2i(mirrored_x, mirrored_y)


## Check if a piece can be placed without overlapping existing pieces
## Enforces 3" (1 cell) minimum spacing between all terrain pieces
func _can_place_piece(pos: Vector2i, piece_size: Vector2i, existing_pieces: Array) -> bool:
	# Check bounds
	var grid_dims = _calculate_grid_dimensions()
	if pos.x + piece_size.x > grid_dims.x or pos.y + piece_size.y > grid_dims.y:
		return false
	if pos.x < 0 or pos.y < 0:
		return false

	# Check if ALL cells of this piece are within table bounds (after rotation)
	for x in range(piece_size.x):
		for y in range(piece_size.y):
			var cell_pos = pos + Vector2i(x, y)
			if not _is_cell_within_table_bounds(cell_pos, grid_dims):
				return false  # Piece extends outside table

	# Define piece rectangle
	var piece_rect = Rect2i(pos, piece_size)

	# Check overlap with existing pieces
	for piece in existing_pieces:
		var other_rect = Rect2i(piece.pos, piece.size)
		if piece_rect.intersects(other_rect):
			return false

	# Enforce minimum 3" spacing (1 cell = 3")
	# Expand piece by 1 cell on all sides
	var expanded_rect = Rect2i(pos - Vector2i(1, 1), piece_size + Vector2i(2, 2))
	for piece in existing_pieces:
		var other_rect = Rect2i(piece.pos, piece.size)
		if expanded_rect.intersects(other_rect):
			return false

	return true


## Get the valid cell range for the current table size (at current rotation)
## Returns Rect2i with min/max cell coordinates that are within the table
func _get_valid_cell_range() -> Rect2i:
	var grid_dims = _calculate_grid_dimensions()
	var half_grid = Vector2(grid_dims.x / 2.0, grid_dims.y / 2.0)

	# Whole cells on each side of the table centre (at 0° rotation). The same count on both sides keeps the range
	# centred on the table, so its centre is the table centre and a mirror about it is a half turn about the table.
	# A table that is not a whole number of 6" (a centimetre size such as 180 x 120 cm) leaves a strip narrower than
	# one cell at both edges. The 0.0001" tolerance absorbs float error in a whole-inch size given in feet.
	var side_cells_x := floori(table_size_feet.x * 6.0 / GRID_SIZE_INCHES + 0.0001)
	var side_cells_y := floori(table_size_feet.y * 6.0 / GRID_SIZE_INCHES + 0.0001)

	# No margin - we want terrain at all valid table positions including edges
	var min_x = int(half_grid.x) - side_cells_x
	var max_x = int(half_grid.x) + side_cells_x - 1
	var min_y = int(half_grid.y) - side_cells_y
	var max_y = int(half_grid.y) + side_cells_y - 1

	# Clamp to grid bounds
	min_x = max(0, min_x)
	min_y = max(0, min_y)
	max_x = min(grid_dims.x - 1, max_x)
	max_y = min(grid_dims.y - 1, max_y)

	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)


## Check if a grid cell is within the actual table bounds (accounting for rotation)
func _is_cell_within_table_bounds(cell_pos: Vector2i, grid_dims: Vector2i) -> bool:
	# Calculate cell center position in grid coordinates (grid centered on intersection point)
	var cell_size_inches = GRID_SIZE_INCHES
	# Grid centered on intersection - cells offset by 0.5 from intersections
	var local_x = (cell_pos.x - grid_dims.x / 2.0 + 0.5) * cell_size_inches
	var local_y = (cell_pos.y - grid_dims.y / 2.0 + 0.5) * cell_size_inches

	# Calculate all 4 corners of the cell in local space
	var half_cell = cell_size_inches / 2.0
	var corners_local = [
		Vector2(local_x - half_cell, local_y - half_cell),
		Vector2(local_x + half_cell, local_y - half_cell),
		Vector2(local_x + half_cell, local_y + half_cell),
		Vector2(local_x - half_cell, local_y + half_cell)
	]

	# Table bounds
	var table_width_inches = table_size_feet.x * 12.0
	var table_height_inches = table_size_feet.y * 12.0

	# Apply rotation and check if ALL corners are inside table
	# For terrain placement, cells must be fully within bounds
	# Small epsilon for floating-point tolerance at exact boundaries
	var epsilon = 0.01
	var rotation_rad = deg_to_rad(grid_rotation_degrees)
	for corner in corners_local:
		var rotated_x = corner.x * cos(rotation_rad) - corner.y * sin(rotation_rad)
		var rotated_y = corner.x * sin(rotation_rad) + corner.y * cos(rotation_rad)

		# If ANY corner is outside (with small tolerance), cell is not valid
		if abs(rotated_x) > table_width_inches / 2.0 + epsilon or abs(rotated_y) > table_height_inches / 2.0 + epsilon:
			return false

	return true  # All corners inside table


## Place a piece on the grid
## Map an autogen (terrain_type, template-size) to a canonical prefab key + rotation.
func _template_to_prefab(terrain_type: int, template: Vector2i) -> Dictionary:
	match terrain_type:
		TerrainType.RUINS:
			return {"key": "ruine_9x9" if template == Vector2i(3, 3) else "ruine_9x6", "rotation": 0}
		TerrainType.FOREST:
			return {"key": "wald_9x9", "rotation": 0}
		TerrainType.CONTAINER:
			return {"key": "blocker_6x3", "rotation": 0}
		TerrainType.DANGEROUS:
			# prefab dangerous_9x6 is 3×2; the 2×3 template is that piece rotated 90°
			return {"key": "dangerous_9x6", "rotation": 90 if template == Vector2i(2, 3) else 0}
	return {"key": "", "rotation": 0}


## Save current layout to file
func save_layout(file_path: String) -> void:
	var data = {
		"version": "1.7",  # v1.7: table-centred objective markers
		"table_size": {"x": table_size_feet.x, "y": table_size_feet.y},
		"grid_rotation": grid_rotation_degrees,
		"deployment_type": deployment_type,
		"custom_zones": {
			"player1": [],
			"player2": []
		},
		"mission_objectives": [],
		"placed_pieces": [],
		"free_cells": {},
		"free_walls": []
	}

	# Save custom zone vertices as coordinate arrays
	for cell in custom_zone_vertices_p1:
		data.custom_zones.player1.append({"x": cell.x, "y": cell.y})
	for cell in custom_zone_vertices_p2:
		data.custom_zones.player2.append({"x": cell.x, "y": cell.y})

	# Save mission objectives (1" coordinates)
	for obj in mission_objectives:
		data.mission_objectives.append({"x": obj.x, "y": obj.y})

	data.merge(MapPieceData.encode(placed_pieces, free_cells, free_walls, loaded_map), true)

	var json_string = JSON.stringify(data, "\t")
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	if file:
		file.store_string(json_string)
		file.close()
		print("Layout saved to: %s" % file_path)
	else:
		push_error("Failed to save layout: %s" % file_path)


func _is_finite_number(value: Variant) -> bool:
	return value is int or (value is float and is_finite(float(value)))


func _layout_points(raw: Variant) -> Variant:
	if not raw is Array:
		return null
	var out: Array[Vector2] = []
	for p: Variant in raw:
		if not p is Dictionary or not _is_finite_number(p.get("x")) \
				or not _is_finite_number(p.get("y")):
			return null
		out.append(Vector2(float(p.x), float(p.y)))
	return out


func _refuse_layout(file_path: String, why: String) -> bool:
	push_error("%s: %s" % [why, file_path])
	_show_table_notice(REFUSED_FILE)
	return false


func _valid_deployment_type(value: Variant) -> bool:
	return _is_finite_number(value) and float(value) == floor(float(value)) \
		and int(value) >= DeploymentType.NONE and int(value) <= DeploymentType.CUSTOM


## Checks every field and decodes the terrain model before load_layout changes anything.
func _validated_model(layout: Dictionary, file_path: String) -> Dictionary:
	var ts: Variant = layout.get("table_size", {"x": table_size_feet.x, "y": table_size_feet.y})
	if not ts is Dictionary or not _is_finite_number(ts.get("x")) \
			or not _is_finite_number(ts.get("y")):
		_refuse_layout(file_path, "Invalid table size")
		return {}
	if layout.has("grid_rotation") and not _is_finite_number(layout.grid_rotation):
		_refuse_layout(file_path, "Invalid grid rotation")
		return {}
	if layout.has("deployment_type") and not _valid_deployment_type(layout.deployment_type):
		_refuse_layout(file_path, "Invalid deployment type")
		return {}
	if layout.has("custom_zones"):
		var zones: Variant = layout.custom_zones
		if not zones is Dictionary or _layout_points(zones.get("player1", [])) == null \
				or _layout_points(zones.get("player2", [])) == null:
			_refuse_layout(file_path, "Invalid custom zones")
			return {}
	if layout.has("mission_objectives") and _layout_points(layout.mission_objectives) == null:
		_refuse_layout(file_path, "Invalid mission objectives")
		return {}
	var model: Dictionary = MapPieceData.decode(layout)
	if model.is_empty():
		_refuse_layout(file_path, "Invalid or unknown piece in layout file")
	return model


## Load layout from file
func load_layout(file_path: String) -> bool:
	var file = FileAccess.open(file_path, FileAccess.READ)
	if not file: return _refuse_layout(file_path, "Failed to open layout file")
	var json_text = file.get_as_text()
	file.close()
	var json = JSON.new()
	if json.parse(json_text) != OK: return _refuse_layout(file_path, "Failed to parse JSON")
	var data = json.data
	if not data is Dictionary: return _refuse_layout(file_path, "Invalid layout data")
	var model: Dictionary = _validated_model(data, file_path)
	if model.is_empty(): return false
	# A layout made for another table size is refused, as the setup's load_file does: taking the FILE's size drew its terrain
	# and deployment zones at that size on the unchanged table, hanging off its edges. Nothing changes; the notice says why.
	var file_feet := table_size_feet
	if data.get("table_size") is Dictionary:
		file_feet = Vector2(float(data.table_size.get("x", 0)), float(data.table_size.get("y", 0)))
	if file_feet != table_size_feet:
		_show_table_notice("This layout is for a %s × %s ft table." % [String.num(file_feet.x).trim_suffix(".0"), String.num(file_feet.y).trim_suffix(".0")])
		return false
	if _grid_locked and data.has("grid_rotation") and not is_equal_approx(float(data.grid_rotation), grid_rotation_degrees):
		_show_table_notice("This map is turned. " + GRID_LOCKED_TEXT)
		return false

	# The map being replaced becomes one undo step (with the table it sat on)
	_cancel_map_input()
	var replaced := _snapshot()
	replaced["table"] = table_size_feet

	# Load table size
	if data.has("table_size"):
		var ts = data.table_size
		table_size_feet = Vector2(ts.x, ts.y)

	# Load rotation
	if data.has("grid_rotation"):
		grid_rotation_degrees = float(data.grid_rotation)
		_sync_rotation_control()

	# Load deployment type
	if data.has("deployment_type"):
		deployment_type = data.deployment_type
		if deployment_type_option:
			deployment_type_option.selected = deployment_type
		_update_custom_zone_ui_visibility()

	# Load custom zone vertices (float precision for exact boundary placement)
	custom_zone_vertices_p1.clear()
	custom_zone_vertices_p2.clear()
	if data.has("custom_zones"):
		var zones = data.custom_zones
		if zones.has("player1"):
			for v in zones.player1:
				custom_zone_vertices_p1.append(Vector2(float(v.x), float(v.y)))
		if zones.has("player2"):
			for v in zones.player2:
				custom_zone_vertices_p2.append(Vector2(float(v.x), float(v.y)))

	# Load mission objectives (1" coordinates)
	var table_centred := str(data.get("version", "")) == "1.7"
	mission_objectives.clear()
	if data.has("mission_objectives"):
		for obj in data.mission_objectives:
			var p := Vector2(float(obj.x), float(obj.y))
			mission_objectives.append(p if table_centred else objective_inches(p, false))
	_update_objectives_status()

	# Update visibility toggle based on deployment type
	if deployment_type > 0:
		show_deployment_zones = true
		if deployment_check:
			deployment_check.button_pressed = true

	# Emit signal to update terrain_overlay with deployment type and custom zones
	deployment_type_changed.emit(deployment_type)

	# --- Terrain source-of-truth: placed pieces + free cells + free walls + loaded map ---
	placed_pieces.clear()
	_clear_free_terrain()
	_record_undo(replaced)
	_selected_piece_id = -1
	placed_pieces.assign(model["pieces"])
	_next_piece_id = int(model["next_id"])
	free_cells = model["free_cells"]
	free_walls.assign(model["free_walls"])
	loaded_map = model["loaded_map"]

	_rebuild_derived()
	_update_modular_status()
	_update_undo_redo_buttons()

	# Apply the loaded mission objectives to the 3D table AND broadcast them to remote
	# peers (host -> clients). Without this, a loaded map's objectives stayed local and
	# never reached the other player. Table size + grid are already loaded above, so
	# get_objectives_for_overlay() resolves correctly.
	_update_objectives_status()
	objectives_changed.emit(mission_objectives)
	if _grid_locked:
		clear_history()

	print("Layout loaded from: %s" % file_path)
	return true


## Estimate gaps for the terrain placement guidance. Only Skirmish uses a six-inch limit.
func _check_extended_guidelines() -> Dictionary:
	var results = {
		"max_gap_ok": true,
		"max_gap_inches": 0.0,
		"max_gap_text": "–",
		"limit_inches": 6 if _terrain_system == "aofs" else 12
	}

	# This is a simplified check - just finds largest empty circle
	var grid_dims = _calculate_grid_dimensions()
	var max_gap = 0.0

	# Sample points across the table (table inches, origin = table corner) against cell centres
	# mapped from grid coordinates (centred on the table, rotated by the grid rotation) into the same frame.
	var table_w = table_size_feet.x * 12.0
	var table_h = table_size_feet.y * 12.0
	var rot = deg_to_rad(grid_rotation_degrees)
	var centers: Array[Vector2] = []
	for cell_pos in grid_cells:
		if grid_cells[cell_pos] == TerrainType.NONE:
			continue
		var local = Vector2(cell_pos.x - grid_dims.x / 2.0 + 0.5, cell_pos.y - grid_dims.y / 2.0 + 0.5) * GRID_SIZE_INCHES
		centers.append(local.rotated(rot) + Vector2(table_w, table_h) / 2.0)

	for test_x in range(0, int(table_w) + 1, 3):
		for test_y in range(0, int(table_h) + 1, 3):
			var min_dist = INF
			for c in centers:
				min_dist = min(min_dist, Vector2(test_x, test_y).distance_to(c))
			max_gap = max(max_gap, min_dist)

	results.max_gap_inches = max_gap
	results.max_gap_ok = max_gap <= results.limit_inches
	results.max_gap_text = "–" if is_inf(max_gap) else "%.1f\"" % max_gap

	return results


## Derive the editor's polygons from the overlay world points in the current table frame.
func sync_custom_zones_from_overlay(zones: Dictionary) -> void:
	var valid := _get_valid_cell_range()
	var center := Vector2(
		(valid.position.x + valid.size.x / 2.0) * GRID_SIZE_INCHES,
		(valid.position.y + valid.size.y / 2.0) * GRID_SIZE_INCHES
	)
	var turn := -deg_to_rad(grid_rotation_degrees)
	for side in ["player1", "player2"]:
		var cells: Array[Vector2] = []
		for p: Vector3 in zones.get(side, []):
			cells.append((Vector2(p.x, p.z) / 0.0254).rotated(turn) + center)
		if side == "player1":
			custom_zone_vertices_p1.assign(cells)
		else:
			custom_zone_vertices_p2.assign(cells)
	_custom_zone_stale_p1 = false
	_custom_zone_stale_p2 = false
	if grid_container:
		grid_container.queue_redraw()


func get_custom_zone_data() -> Dictionary:
	var data := {
		"player1_cells": custom_zone_vertices_p1.duplicate(),
		"player2_cells": custom_zone_vertices_p2.duplicate(),
		"player1_world": _convert_zone_cells_to_world(custom_zone_vertices_p1),
		"player2_world": _convert_zone_cells_to_world(custom_zone_vertices_p2)
	}
	data["wire"] = get_custom_zone_wire_data(data)
	return data


func get_custom_zone_wire_data(zone_data: Dictionary) -> Dictionary:
	var wire := {"player1": [], "player2": []}
	for key in ["player1", "player2"]:
		for p: Vector3 in zone_data[key + "_world"]:
			wire[key].append([p.x, p.z])
	return wire


## Convert 1" vertex coordinates (floats) to world coordinates (meters) for terrain_overlay
func _convert_zone_cells_to_world(vertices: Array[Vector2]) -> Array[Vector3]:
	var result: Array[Vector3] = []
	var valid_range = _get_valid_cell_range()
	var inch_to_meters = 0.0254  # 1 inch = 0.0254 meters

	# Calculate table center in 1" coordinates (cell bounds * 3)
	var table_center_x = (valid_range.position.x + valid_range.size.x / 2.0) * 3.0
	var table_center_y = (valid_range.position.y + valid_range.size.y / 2.0) * 3.0

	for vertex in vertices:
		# Calculate position relative to TABLE center in inches, then convert to meters
		var local_x = (vertex.x - table_center_x) * inch_to_meters
		var local_z = (vertex.y - table_center_y) * inch_to_meters

		# Apply grid rotation to get world position
		var rotation_rad = deg_to_rad(grid_rotation_degrees)
		var world_x = local_x * cos(rotation_rad) - local_z * sin(rotation_rad)
		var world_z = local_x * sin(rotation_rad) + local_z * cos(rotation_rad)

		result.append(Vector3(world_x, 0.0, world_z))

	return result


## Find vertex at screen position for dragging
## Returns {player: int, index: int} or {player: 0} if no vertex found
func _find_vertex_at_screen_pos(screen_pos: Vector2) -> Dictionary:
	var grid_dims = _calculate_grid_dimensions()
	var grid_rect = _get_zoomed_grid_rect()  # Use zoomed rect
	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(grid_rotation_degrees)

	# Calculate pixels per inch (includes zoom)
	var table_size_inches = table_size_feet * 12.0
	var pixels_per_inch_x = grid_rect.size.x / table_size_inches.x
	var pixels_per_inch_y = grid_rect.size.y / table_size_inches.y

	# Half of total inches (for centering)
	var half_inches_x = grid_dims.x * 3.0 / 2.0
	var half_inches_y = grid_dims.y * 3.0 / 2.0

	# Helper to convert 1" vertex coords (float precision) to screen position
	var inch_to_screen = func(inch_pos: Vector2) -> Vector2:
		var local_x = (inch_pos.x - half_inches_x) * pixels_per_inch_x
		var local_y = (inch_pos.y - half_inches_y) * pixels_per_inch_y
		var cos_a = cos(angle_rad)
		var sin_a = sin(angle_rad)
		return Vector2(
			local_x * cos_a - local_y * sin_a,
			local_x * sin_a + local_y * cos_a
		) + center

	# Get position relative to grid container using proper coordinate transform
	var local_pos = grid_container.get_local_mouse_position()

	var closest_dist = INF
	var closest_player = 0
	var closest_index = -1

	# Scale click radius with zoom for consistent feel
	var scaled_click_radius = VERTEX_CLICK_RADIUS * zoom_level

	# Check Player 1 vertices
	for i in range(custom_zone_vertices_p1.size()):
		var vertex_screen = inch_to_screen.call(custom_zone_vertices_p1[i])
		var dist = local_pos.distance_to(vertex_screen)
		if dist < scaled_click_radius and dist < closest_dist:
			closest_dist = dist
			closest_player = 1
			closest_index = i

	# Check Player 2 vertices
	for i in range(custom_zone_vertices_p2.size()):
		var vertex_screen = inch_to_screen.call(custom_zone_vertices_p2[i])
		var dist = local_pos.distance_to(vertex_screen)
		if dist < scaled_click_radius and dist < closest_dist:
			closest_dist = dist
			closest_player = 2
			closest_index = i

	return {player = closest_player, index = closest_index}


## Move dragged vertex to new screen position
func _move_vertex_to_screen_pos(screen_pos: Vector2) -> void:
	if not _dragging_vertex or _dragging_player == 0 or _dragging_index < 0:
		return

	# First try to snap to boundary snap points (yellow dots)
	var snap_result = _find_nearest_boundary_snap_point(screen_pos)
	var new_cell: Vector2  # Float precision for exact boundary placement

	if snap_result.found:
		# Use the snapped position (exact boundary intersection)
		new_cell = snap_result.cell
	else:
		# Fallback to 1" grid position (rounded)
		new_cell = _get_inch_at_screen_pos(screen_pos)
		# Only update if position is within table bounds
		if not _is_valid_inch_pos(new_cell):
			return

	if point_symmetry_enabled:
		# In symmetric mode, moving P1 vertex updates P2 mirror, and vice versa
		if _dragging_player == 1:
			if _dragging_index < custom_zone_vertices_p1.size():
				custom_zone_vertices_p1[_dragging_index] = new_cell
				# Update mirrored vertex (P2 vertices are in reverse order)
				var mirror_index = custom_zone_vertices_p2.size() - 1 - _dragging_index
				if mirror_index >= 0 and mirror_index < custom_zone_vertices_p2.size():
					custom_zone_vertices_p2[mirror_index] = _get_mirrored_cell(new_cell)
		else:  # Player 2
			if _dragging_index < custom_zone_vertices_p2.size():
				custom_zone_vertices_p2[_dragging_index] = new_cell
				# Update mirrored vertex (P1 vertices are in reverse order relative to P2)
				var mirror_index = custom_zone_vertices_p1.size() - 1 - _dragging_index
				if mirror_index >= 0 and mirror_index < custom_zone_vertices_p1.size():
					custom_zone_vertices_p1[mirror_index] = _get_mirrored_cell(new_cell)
	else:
		# Non-symmetric mode - just update the single vertex
		if _dragging_player == 1:
			if _dragging_index < custom_zone_vertices_p1.size():
				custom_zone_vertices_p1[_dragging_index] = new_cell
		else:
			if _dragging_index < custom_zone_vertices_p2.size():
				custom_zone_vertices_p2[_dragging_index] = new_cell

	grid_container.queue_redraw()


## Find nearest boundary snap point (where grid lines intersect table edges)
## Returns {found: bool, cell: Vector2 (floats for precision), screen_pos: Vector2}
## Uses cached snap points from _draw_boundary_snap_points for exact consistency
const BOUNDARY_SNAP_RADIUS := 50.0  # Pixels - increased for better usability

func _find_nearest_boundary_snap_point(_screen_pos: Vector2) -> Dictionary:
	## Find the nearest cached boundary snap point to the current mouse position.
	## Uses cached snap points calculated during grid drawing.

	# Get mouse position in grid container local coordinates
	var local_pos = grid_container.get_local_mouse_position()

	var closest_dist = INF
	var closest_cell = Vector2.ZERO
	var closest_screen = Vector2.ZERO

	if _cached_boundary_snap_points.size() == 0:
		return {found = false, cell = Vector2.ZERO, screen_pos = Vector2.ZERO}

	# Find closest snap point within radius
	for snap_point in _cached_boundary_snap_points:
		var snap_screen: Vector2 = snap_point.screen_pos
		var dist = local_pos.distance_to(snap_screen)
		if dist < BOUNDARY_SNAP_RADIUS and dist < closest_dist:
			closest_dist = dist
			closest_screen = snap_screen
			closest_cell = snap_point.inch_pos

	if closest_dist < INF:
		return {found = true, cell = closest_cell, screen_pos = closest_screen}
	else:
		return {found = false, cell = Vector2.ZERO, screen_pos = Vector2.ZERO}

## Convert screen position to 1" coordinates (rounded to nearest inch for fallback)
## Returns Vector2 (floats) but values are rounded to integers
func _get_inch_at_screen_pos(screen_pos: Vector2, snap: bool = true) -> Vector2:
	var grid_dims = _calculate_grid_dimensions()
	var grid_rect = _get_zoomed_grid_rect()  # Use zoomed rect
	var center = grid_rect.position + grid_rect.size / 2.0
	var angle_rad = deg_to_rad(grid_rotation_degrees)

	# Calculate pixels per inch (includes zoom)
	var table_size_inches = table_size_feet * 12.0
	var pixels_per_inch_x = grid_rect.size.x / table_size_inches.x
	var pixels_per_inch_y = grid_rect.size.y / table_size_inches.y

	# Half of total inches
	var half_inches_x = grid_dims.x * 3.0 / 2.0
	var half_inches_y = grid_dims.y * 3.0 / 2.0

	# Get position relative to grid container using proper coordinate transform
	var local_pos: Vector2 = grid_container.get_global_transform_with_canvas().affine_inverse() * screen_pos

	# Reverse rotation
	var pos_from_center = local_pos - center
	var cos_a = cos(-angle_rad)
	var sin_a = sin(-angle_rad)
	var rotated_pos = Vector2(
		pos_from_center.x * cos_a - pos_from_center.y * sin_a,
		pos_from_center.x * sin_a + pos_from_center.y * cos_a
	)

	# Convert to inch coordinates (round to nearest integer for fallback)
	var inch_x = rotated_pos.x / pixels_per_inch_x + half_inches_x
	var inch_y = rotated_pos.y / pixels_per_inch_y + half_inches_y
	if snap:
		inch_x = round(inch_x)
		inch_y = round(inch_y)

	return Vector2(inch_x, inch_y)


## Map Tool's objective coordinate frame is rotated and offset from table-centred world metres.
func _relic_world_to_inch(pos: Vector3) -> Vector2:
	var valid := _get_valid_cell_range()
	var centre := Vector2((valid.position.x + valid.size.x / 2.0) * GRID_SIZE_INCHES,
		(valid.position.y + valid.size.y / 2.0) * GRID_SIZE_INCHES)
	return Vector2(pos.x, pos.z).rotated(-deg_to_rad(grid_rotation_degrees)) / 0.0254 + centre


func begin_relic_drop(centre: Vector3, base_radius_m: float, reach_in := 1.0) -> void:
	relic_drop_reach_in = reach_in
	relic_drop_centre = _relic_world_to_inch(centre)
	relic_drop_radius_in = base_radius_m / 0.0254
	relic_drop_active = true
	_sync_rotation_control()
	grid_container.queue_redraw()


## Valid clicks are outside the base and at most `reach` (1" for a dropped relic, 12" for the VIP move) from its edge; no grid snap is applied.
func try_relic_drop(inch_pos: Vector2) -> bool:
	var gap := inch_pos.distance_to(relic_drop_centre) - relic_drop_radius_in
	if not relic_drop_active or not _is_valid_inch_pos(inch_pos) or gap < -0.001 or gap > relic_drop_reach_in + 0.001:
		relic_drop_refused.emit()
		return false
	var valid := _get_valid_cell_range()
	var centre := Vector2((valid.position.x + valid.size.x / 2.0) * GRID_SIZE_INCHES,
		(valid.position.y + valid.size.y / 2.0) * GRID_SIZE_INCHES)
	var world := (inch_pos - centre).rotated(deg_to_rad(grid_rotation_degrees)) * 0.0254
	relic_drop_chosen.emit(Vector3(world.x, 0.0, world.y))
	return true


func begin_vip_pick() -> void:
	vip_pick_active = true
	_sync_rotation_control()
	grid_container.queue_redraw()


## An editor-frame click as a table-centred inch spot (the inverse of `_relic_world_to_inch`).
func vip_table_spot(inch_pos: Vector2) -> Vector2:
	var valid := _get_valid_cell_range()
	var centre := Vector2((valid.position.x + valid.size.x / 2.0) * GRID_SIZE_INCHES,
		(valid.position.y + valid.size.y / 2.0) * GRID_SIZE_INCHES)
	return (inch_pos - centre).rotated(deg_to_rad(grid_rotation_degrees))


## Draw the entire perimeter in table coordinates. Shade the corners only once.
func vip_band_polygons() -> Array:
	var half := table_size_feet * 6.0
	var inner := half - Vector2.ONE * VIP_BAND_IN
	var out: Array = []
	for band: Rect2 in [
		Rect2(-half.x, -half.y, 2.0 * half.x, VIP_BAND_IN),
		Rect2(-half.x, inner.y, 2.0 * half.x, VIP_BAND_IN),
		Rect2(-half.x, -inner.y, VIP_BAND_IN, 2.0 * inner.y),
		Rect2(inner.x, -inner.y, VIP_BAND_IN, 2.0 * inner.y),
	]:
		var poly := PackedVector2Array()
		for corner in [band.position, Vector2(band.end.x, band.position.y), band.end, Vector2(band.position.x, band.end.y)]:
			poly.append(_relic_world_to_inch(Vector3(corner.x, 0.0, corner.y) * 0.0254))
		out.append(poly)
	return out


func try_vip_pick(inch_pos: Vector2) -> bool:
	var spot := vip_table_spot(inch_pos)
	var gaps := table_size_feet * 6.0 - spot.abs()
	var nearest := minf(gaps.x, gaps.y)
	if not vip_pick_active or not _is_valid_inch_pos(inch_pos) or nearest < -0.001 or nearest > VIP_BAND_IN + 0.001:
		vip_pick_refused.emit()
		return false
	vip_spot_chosen.emit(spot)
	return true


func begin_marker_pick(required: int = 0) -> void:
	marker_pick_active = required <= 0
	defender_marker_target = maxi(required, 0)
	_sync_rotation_control()
	_update_objectives_status()

## A click within the snap tolerance of a marker picks it; anything else is refused.
func try_marker_pick(inch_pos: Vector2) -> bool:
	var best := -1
	var best_d := OBJECTIVE_SNAP_TOLERANCE
	for i in range(mission_objectives.size()):
		var d := inch_pos.distance_to(mission_objectives[i])
		if d <= best_d:
			best = i
			best_d = d
	if not marker_pick_active or best < 0:
		marker_pick_refused.emit()
		return false
	marker_picked.emit(best)
	return true


# ============================================================================
# Mission Objectives Functions
# ============================================================================

const OBJECTIVE_SNAP_TOLERANCE := 1.5  # Inches - how close to click to remove an objective

## Snap a table-centred objective at the click; the core works in grid-local table-centred inches.
func _add_objective(inch_pos: Vector2) -> void:
	var centre := _get_mirrored_cell(Vector2.ZERO) / 2.0
	var zone_relative := func(p: Vector2) -> Array: return [p.x - centre.x, p.y - centre.y]
	var relative := func(p: Vector2) -> Array:
		var g: Vector2 = objective_inches(p, true) - centre
		return [g.x, g.y]
	var size_in := table_size_feet * 12.0
	var style := {}
	if deployment_type == DeploymentType.FRONT_LINE:
		style = DeploymentCatalog.get_style("front_line", size_in)
	elif deployment_type == DeploymentType.CUSTOM:
		style = {"zones": {"1": [custom_zone_vertices_p1.map(zone_relative)], "2": [custom_zone_vertices_p2.map(zone_relative)]}}
	var query := {"board": board_underlay, "cells": GeneratedBoard.marker_grid(grid_cells), "style": style,
		"n": _calculate_grid_dimensions().x, "placed": mission_objectives.map(relative)}
	var core := ClassDB.instantiate("NmlCore") as Object
	var snap: Dictionary = core.call("objective_snap", JSON.stringify(query), objective_inches(inch_pos, true) - centre, size_in,
		point_symmetry_enabled and not _is_own_mirror(inch_pos))
	for point: Vector2 in snap.positions:
		mission_objectives.append(objective_inches(point + centre, false))
	for line: String in snap.log:
		if objective_moved.has_connections():
			objective_moved.emit(line)
		else:
			print(line)  # Setup has no battle log yet.


## Toggle objective at the given 1" position (add if not present, remove if present)
func _toggle_objective_at_position(inch_pos: Vector2) -> void:
	_push_undo()
	# Check if there's already an objective near this position
	var existing_idx = _find_objective_near_position(inch_pos)

	if existing_idx >= 0:
		# Remove existing objective, and its mirror partner if symmetry is enabled
		var removed: Vector2 = mission_objectives[existing_idx]
		mission_objectives.remove_at(existing_idx)
		if point_symmetry_enabled and not _is_own_mirror(removed):
			var mirrored_idx = _find_objective_near_position(-removed)
			if mirrored_idx >= 0:
				mission_objectives.remove_at(mirrored_idx)
	else:
		_add_objective(inch_pos)

	_update_objectives_status()
	grid_container.queue_redraw()
	_emit_layout_update()
	# Update 3D view immediately
	objectives_changed.emit(mission_objectives)


## True when the point-symmetric mirror of an objective at inch_pos would sit on it (the table centre).
func _is_own_mirror(inch_pos: Vector2) -> bool:
	return (-inch_pos).distance_to(inch_pos) < OBJECTIVE_SNAP_TOLERANCE


## Find index of objective near the given position, returns -1 if none found
func _find_objective_near_position(inch_pos: Vector2) -> int:
	for i in range(mission_objectives.size()):
		if mission_objectives[i].distance_to(inch_pos) < OBJECTIVE_SNAP_TOLERANCE:
			return i
	return -1


## The one frame change for objective marks: table-centred inches (the table's place) <-> grid-origin
## inches (the frame of the grid drawing and of a click).
func objective_inches(pos: Vector2, to_grid: bool) -> Vector2:
	var valid_range = _get_valid_cell_range()
	var centre := Vector2((valid_range.position.x + valid_range.size.x / 2.0) * GRID_SIZE_INCHES,
		(valid_range.position.y + valid_range.size.y / 2.0) * GRID_SIZE_INCHES)
	var turn := deg_to_rad(grid_rotation_degrees)
	return pos.rotated(-turn) + centre if to_grid else (pos - centre).rotated(turn)


## Get objectives for 3D overlay rendering. Markers live in table-centred inches; the overlay is
## the same frame in world metres.
func get_objectives_for_overlay() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for obj_pos in mission_objectives:
		result.append(Vector3(obj_pos.x * INCHES_TO_METERS, 0.0, obj_pos.y * INCHES_TO_METERS))
	return result


## Adopt markers given in TABLE-CENTRED inches (the frame the mission catalog resolves in; a table-centred inch
## is a world metre / 0.0254) as this editor's list. The editor owns the objective list — the window close, the
## save and the multiplayer sync all read it — so a mission's markers have to live here too, not only on the
## overlay (audit S6-U1).
func set_objectives_from_table_inches(table_inches: Array, owners: Array = []) -> void:
	var converted: Array[Vector2] = []
	for p in table_inches:
		converted.append(p as Vector2)
	var live_owners: Array = objective_owners_provider.call() if objective_owners_provider.is_valid() else []
	if converted != mission_objectives or (not owners.is_empty() and owners != live_owners):
		for steps: Array in [_undo_stack, _redo_stack]:
			for step: Dictionary in steps:
				step.erase("objectives")
		for step: Dictionary in [_stroke_snapshot, _rotation_gesture_snapshot]:
			step.erase("objectives")
	mission_objectives.assign(converted)
	_update_objectives_status()

# ============================================================================
# Zoom Functions
# ============================================================================

func _zoom_in(mouse_pos: Vector2 = Vector2.ZERO) -> void:
	var old_zoom = zoom_level
	zoom_level = clampf(zoom_level + ZOOM_STEP, ZOOM_MIN, ZOOM_MAX)
	_adjust_pan_for_zoom(mouse_pos, old_zoom, zoom_level)
	_apply_zoom()


func _zoom_out(mouse_pos: Vector2 = Vector2.ZERO) -> void:
	var old_zoom = zoom_level
	zoom_level = clampf(zoom_level - ZOOM_STEP, ZOOM_MIN, ZOOM_MAX)
	_adjust_pan_for_zoom(mouse_pos, old_zoom, zoom_level)
	_apply_zoom()


func _adjust_pan_for_zoom(mouse_pos: Vector2, old_zoom: float, new_zoom: float) -> void:
	# Adjust pan offset so that the point under the mouse stays in place
	if old_zoom == new_zoom or mouse_pos == Vector2.ZERO:
		return

	var grid_rect = _get_grid_rect()
	var center = grid_rect.position + grid_rect.size / 2.0

	# Position relative to center (in unzoomed space)
	var rel_to_center = (mouse_pos - center) / old_zoom - pan_offset

	# After zoom, the same world point should be under the mouse
	# new_mouse_pos = (world_pos + new_pan) * new_zoom + center
	# We want new_mouse_pos == mouse_pos, so:
	# new_pan = (mouse_pos - center) / new_zoom - world_pos
	pan_offset = (mouse_pos - center) / new_zoom - rel_to_center


func _apply_zoom() -> void:
	if grid_container:
		# Don't use scale - we handle zoom in drawing code
		grid_container.scale = Vector2.ONE
		grid_container.queue_redraw()


func reset_zoom() -> void:
	zoom_level = 1.0
	pan_offset = Vector2.ZERO
	_apply_zoom()


# ==============================================================================
# WALL CLICK HANDLING
# ==============================================================================

## Handle a click in PLACE_WALLS mode
func _handle_wall_click(screen_pos: Vector2) -> void:
	var edge := _get_edge_at_screen_pos(screen_pos)
	if edge.x < 0:
		return  # No valid edge found

	var edge_cell := Vector2i(edge.x, edge.y)
	var edge_side: int = edge.z

	if selected_wall_key.is_empty():
		return

	# Toggle: if a free wall already exists at this edge, remove it, else place one.
	var found := false
	for seg in free_walls:
		if seg["edge_cell"] == edge_cell and seg["edge_side"] == edge_side:
			found = true
			break

	if found:
		remove_wall_segment(edge_cell, edge_side)
	else:
		var length: float = 3.0
		for w in available_walls:
			if w.get("key", "") == selected_wall_key:
				length = w.get("length_inches", 3.0)
				break
		add_wall_segment(edge_cell, edge_side, selected_wall_key, length)

	_update_modular_status()


## Detect which cell edge the screen position is closest to
## Returns Vector3i(cell_x, cell_y, edge_side) or Vector3i(-1,-1,-1) if no edge found
func _get_edge_at_screen_pos(screen_pos: Vector2) -> Vector3i:
	var grid_dims: Vector2i = _calculate_grid_dimensions()
	var grid_rect: Rect2 = _get_zoomed_grid_rect()

	var table_size_inches: Vector2 = table_size_feet * 12.0
	var pixels_per_inch_x: float = grid_rect.size.x / table_size_inches.x
	var pixels_per_inch_y: float = grid_rect.size.y / table_size_inches.y
	var cell_size := Vector2(
		GRID_SIZE_INCHES * pixels_per_inch_x,
		GRID_SIZE_INCHES * pixels_per_inch_y
	)

	var center: Vector2 = grid_rect.position + grid_rect.size / 2.0
	var half_grid_cells := Vector2(grid_dims.x / 2.0, grid_dims.y / 2.0)

	# Get local mouse position and undo rotation
	var local_pos: Vector2 = grid_container.get_local_mouse_position()
	var pos_from_center: Vector2 = local_pos - center
	var angle_rad: float = deg_to_rad(-grid_rotation_degrees)
	var rotated_pos := Vector2(
		pos_from_center.x * cos(angle_rad) - pos_from_center.y * sin(angle_rad),
		pos_from_center.x * sin(angle_rad) + pos_from_center.y * cos(angle_rad)
	)

	# Find which cell we're in
	var cell_x: int = int(floor(rotated_pos.x / cell_size.x + half_grid_cells.x))
	var cell_y: int = int(floor(rotated_pos.y / cell_size.y + half_grid_cells.y))

	if cell_x < 0 or cell_x >= grid_dims.x or cell_y < 0 or cell_y >= grid_dims.y:
		return Vector3i(-1, -1, -1)

	# Position within cell (0..1)
	var cell_origin_x: float = (cell_x - half_grid_cells.x) * cell_size.x
	var cell_origin_y: float = (cell_y - half_grid_cells.y) * cell_size.y
	var frac_x: float = (rotated_pos.x - cell_origin_x) / cell_size.x
	var frac_y: float = (rotated_pos.y - cell_origin_y) / cell_size.y

	# Determine closest edge (threshold: 25% from edge)
	const EDGE_THRESHOLD := 0.25
	var min_dist: float = 1.0
	var best_side: int = -1

	# North (top) edge
	if frac_y < EDGE_THRESHOLD and frac_y < min_dist:
		min_dist = frac_y
		best_side = 0
	# South (bottom) edge
	if (1.0 - frac_y) < EDGE_THRESHOLD and (1.0 - frac_y) < min_dist:
		min_dist = 1.0 - frac_y
		best_side = 2
	# West (left) edge
	if frac_x < EDGE_THRESHOLD and frac_x < min_dist:
		min_dist = frac_x
		best_side = 3
	# East (right) edge
	if (1.0 - frac_x) < EDGE_THRESHOLD and (1.0 - frac_x) < min_dist:
		min_dist = 1.0 - frac_x
		best_side = 1

	if best_side < 0:
		return Vector3i(-1, -1, -1)

	return Vector3i(cell_x, cell_y, best_side)


# ==============================================================================
# WALL SEGMENTS (S7)
# ==============================================================================

## Add a wall segment to a cell edge
func add_wall_segment(edge_cell: Vector2i, edge_side: int, wall_key: String,
		length_inches: float = 3.0, sub_position: int = 0) -> void:
	_push_undo()
	# Replace an existing free wall at the same edge, else append a new one.
	for existing in free_walls:
		if existing["edge_cell"] == edge_cell and existing["edge_side"] == edge_side \
				and existing["sub_position"] == sub_position:
			var idx := wall_segments.find(existing)
			if idx >= 0:
				wall_segments.remove_at(idx)
			existing["wall_key"] = wall_key
			existing["length_inches"] = length_inches
			wall_segments.append(existing.duplicate())
			_refresh_derived_view()
			return
	free_walls.append({
		"edge_cell": edge_cell,
		"edge_side": edge_side,
		"wall_key": wall_key,
		"length_inches": length_inches,
		"sub_position": sub_position,
	})
	wall_segments.append(free_walls[-1].duplicate())
	_refresh_derived_view()


## Remove a manually placed wall segment from a cell edge
func remove_wall_segment(edge_cell: Vector2i, edge_side: int, sub_position: int = 0) -> void:
	for i in range(free_walls.size() - 1, -1, -1):
		var seg: Dictionary = free_walls[i]
		if seg["edge_cell"] == edge_cell and seg["edge_side"] == edge_side \
				and seg["sub_position"] == sub_position:
			_push_undo()
			var idx := wall_segments.find(free_walls[i])
			if idx >= 0:
				wall_segments.remove_at(idx)
			free_walls.remove_at(i)
			_refresh_derived_view()
			return
