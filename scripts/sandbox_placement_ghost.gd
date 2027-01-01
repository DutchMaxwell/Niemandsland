class_name SandboxPlacementGhost
extends Node3D
## Click-to-place for the terrain shelf: once armed with a catalog entry, a flat translucent footprint follows
## the cursor on the table; a click on the table drops that one piece there, Esc cancels. It lives under the
## ObjectManager (so it is in the 3D world) and asks it for the cursor point and for the spawn. It puts itself
## away once its shelf is gone or the table takes no input.

## Emitted after a piece was dropped (the shelf turns it into its piece_placed seam).
signal dropped(prop_id: String)
## Emitted when a held piece was put away without a drop (Esc, Clear Table, its shelf gone, no table input).
signal cancelled

const GHOST_TINT := Color(HouseStyle.ACCENT, 0.35)

# Untyped on purpose (same reason as SandboxTerrainShelf._object_manager).
var _object_manager: Node = null
var _entry: Dictionary = {}
var _mesh: MeshInstance3D = null
## The panel the piece was picked from (null = none to watch).
var _shelf: Control = null


func setup(object_manager: Node, shelf: Control = null) -> void:
	_object_manager = object_manager
	_shelf = shelf
	visible = false
	set_process(false)
	var inch := 0.0254
	var side: float = float(object_manager.get("SANDBOX_DEFAULT_FOOTPRINT_INCHES") if object_manager.get("SANDBOX_DEFAULT_FOOTPRINT_INCHES") != null else 3.0)
	var box := BoxMesh.new()
	box.size = Vector3(side * inch * 2.0, 0.004, side * inch * 2.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = GHOST_TINT
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	box.material = mat
	_mesh = MeshInstance3D.new()
	_mesh.mesh = box
	add_child(_mesh)


func is_armed() -> bool:
	return not _entry.is_empty()


## Start following the cursor with `entry` ({prop_id, kind, ...} from sandbox_catalog).
func arm(entry: Dictionary) -> void:
	_entry = entry
	visible = true
	set_process(true)
	set_process_input(true)
	_follow_cursor()


func cancel() -> void:
	var was_armed := is_armed()
	_empty_hand()
	if was_armed:
		cancelled.emit()


## Drop the armed piece at the cursor's table point. False when nothing is armed or nothing was put down.
func commit() -> bool:
	if not is_armed() or _object_manager == null:
		return false
	if not _may_hold():
		cancel()
		return false
	return drop(_entry, _object_manager.get_cursor_table_position())


## The one way a piece from the shelf reaches the table, by a press or by Place: only while the table takes input, on
## the table only, one piece, and the hand is empty after it. A refusal changes nothing.
func drop(entry: Dictionary, pos: Vector3) -> bool:
	if _object_manager == null or entry.is_empty() or not _table_takes_input() or not on_table(pos):
		return false
	var prop_id := str(entry.get("prop_id", ""))
	_object_manager.spawn_sandbox_terrain(prop_id, int(entry.get("kind", 0)), pos)
	_empty_hand()
	dropped.emit(prop_id)
	return true


## Whether `pos` lies on the table (true where there is no table to ask).
func on_table(pos: Vector3) -> bool:
	var table: Node = get_tree().get_first_node_in_group("table") if is_inside_tree() else null
	if table == null:
		return true
	var half: Vector2 = table.table_size * 0.3048 * 0.5   # table_size is in feet
	return absf(pos.x) <= half.x and absf(pos.z) <= half.y


## Asked every frame and at a drop, so no panel or mode has to remember to put the piece down.
func _may_hold() -> bool:
	if _shelf != null and not _shelf.is_visible_in_tree():
		return false
	return _table_takes_input()


func _table_takes_input() -> bool:
	return not _object_manager.has_method("takes_table_input") or _object_manager.takes_table_input()


func _empty_hand() -> void:
	_entry = {}
	visible = false
	set_process(false)


func _process(_delta: float) -> void:
	if _may_hold():
		_follow_cursor()
	else:
		cancel()


func _follow_cursor() -> void:
	if _object_manager != null and is_armed():
		global_position = _object_manager.get_cursor_table_position()


func _input(event: InputEvent) -> void:
	if not is_armed():
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		cancel()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		# Only a click on the bare table counts - a click on any UI (the shelf itself, the HUD) does not.
		if get_viewport().gui_get_hovered_control() == null and commit():
			get_viewport().set_input_as_handled()
