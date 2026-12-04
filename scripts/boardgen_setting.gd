class_name BoardgenSetting
extends Node3D
## The world round a generated board's table (openspec/specs/boardgen/table-surroundings/spec.md): the battle table's world for the small systems.
## A Tiefwerk board stands in an undercity hall, a ruin town on a town square, chosen by the BOARD's theme (never the table biome).
## The plinth the table stands on (the battle world's plinth recipe), a floor out to the horizon and the Backdrop root the theme's pieces go under.
## Shown at High and Ultra on Forward+ only, as the battle table's world (GraphicsSettings.world_enabled); while shown, the town's plank
## Surround is hidden (the floor takes its place). With the venues switch on (venues_on) the rooms of BoardgenVenue take the hall's and the
## square's place. DISPLAY ONLY: no collider, no GI, never saved; the board's child, so it leaves with the board.

const VENUES_SETTING := "boardgen/venues"   # project setting, default off: the venues (BoardgenVenue) replace the hall and the square
const UNDERCITY := "undercity_hall"
const TOWN := "town_square"
const FLOOR_Y := -0.34   # the battle world's floor (TableWorld._height at the table)
const FLOOR_HALF_M := 60.0
const LOOK := {
	UNDERCITY: {"plinth": Color(0.07, 0.066, 0.062), "floor": Color(0.085, 0.085, 0.09), "metallic": 0.45},
	TOWN: {"plinth": Color(0.12, 0.08, 0.05), "floor": Color(0.11, 0.1, 0.09), "metallic": 0.0},
}
const SHADER := preload("res://shaders/tiefwerk_setting_floor.gdshader")
const World := preload("res://scripts/visual/table_world.gd")

var kind := ""


## True while the venues are switched on (openspec/changes/small-tables-in-venues; off until its acceptance, the captures and tests turn it on).
static func venues_on() -> bool:
	return bool(ProjectSettings.get_setting(VENUES_SETTING, false))


## The setting a board of `theme` (BoardgenTheme) stands in; "" = none (the board keeps today's look).
static func kind_for(theme: String) -> String:
	if venues_on():
		return {BoardgenTheme.DEEPWORKS: BoardgenVenue.FOUNDRY_VAULT, BoardgenTheme.RUIN_TOWN: BoardgenVenue.WATCHMANS_INN}.get(theme, "")
	return {BoardgenTheme.DEEPWORKS: UNDERCITY, BoardgenTheme.RUIN_TOWN: TOWN}.get(theme, "")


## Shown at `preset` (GraphicsSettings.QualityPreset) on `renderer`: High and Ultra on Forward+, as TableWorld.
static func shown_at(preset: int, renderer: String) -> bool:
	return preset >= 3 and renderer == "forward_plus"


## The setting of a board of `theme` (seeded by `board_seed`) on a table of `table_feet`; null for a theme without one.
static func make(theme: String, table_feet: Vector2, board_seed := 0) -> BoardgenSetting:
	var k := kind_for(theme)
	if k.is_empty():
		return null
	var node := BoardgenSetting.new()
	node.name = "TableSetting"
	node.kind = k
	if BoardgenVenue.LOOK.has(k):
		BoardgenVenue.build(node, k)
		_no_gi(node)
		return node
	var floor_mesh := MeshInstance3D.new()
	floor_mesh.name = "Floor"
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * FLOOR_HALF_M * 2.0
	floor_mesh.mesh = plane
	floor_mesh.position.y = FLOOR_Y
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("tone", LOOK[k]["floor"])
	mat.set_shader_parameter("half_size", FLOOR_HALF_M)
	floor_mesh.material_override = mat
	floor_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(floor_mesh)
	var backdrop := Node3D.new()
	backdrop.name = "Backdrop"
	node.add_child(backdrop)
	if k == UNDERCITY:
		BoardgenSettingUndercity.build(backdrop, board_seed)
	else:
		BoardgenSettingTown.build(backdrop, board_seed)
	node.fit_table(table_feet)
	return node


## A new plinth under a resized table.
func fit_table(table_feet: Vector2) -> void:
	if BoardgenVenue.LOOK.has(kind):
		return   # the venue's long table does not follow the board's size
	var old := get_node_or_null("Plinth")
	if old != null:
		remove_child(old)
		old.free()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = LOOK[kind]["plinth"]
	mat.metallic = LOOK[kind]["metallic"]
	mat.roughness = 0.75
	var plinth := World.make_plinth(table_feet * 0.3048, mat)
	plinth.name = "Plinth"
	add_child(plinth)
	_no_gi(self)


func _ready() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	if settings != null:
		settings.settings_applied.connect(func(_name: String) -> void: refresh.call_deferred())   # after the table's own frame finish
	if BoardgenVenue.LOOK.has(kind):
		add_to_group(BoardgenVenue.GROUP)
		BoardgenVenue.place(self)
	refresh()


func _exit_tree() -> void:
	if BoardgenVenue.LOOK.has(kind):
		_dress(false)
		_hold_camera(false)
		get_tree().call_group_flags(SceneTree.GROUP_CALL_DEFERRED, BoardgenVenue.TRAY_GROUP, "_refresh")   # the trays get their own supports back


## Shown or hidden for the current preset; the board's Surround takes the other state.
func refresh() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	var renderer := "forward_plus" if DisplayServer.get_name() == "headless" else RenderingServer.get_current_rendering_method()
	visible = settings != null and shown_at(int(settings.current_preset), renderer)
	var surround := get_parent().get_node_or_null("Surround") as Node3D if get_parent() != null else null
	if surround != null:
		surround.visible = not visible
	if BoardgenVenue.LOOK.has(kind):
		_dress(visible)
		_hold_camera(visible)
		if is_inside_tree():
			get_tree().call_group(BoardgenVenue.TRAY_GROUP, "_refresh")


## Where a tray at `at` (global) stands: NAN when it lies on the venue's long table, else the venue floor's global height (the army
## trays ask this through the group, without naming the venue).
func tray_floor(at: Vector3) -> float:
	return NAN if BoardgenVenue.on_table(to_local(at)) else global_position.y + BoardgenVenue.FLOOR_Y


## While shown, the game camera (camera_controller.gd) stays inside the venue's CAMERA_BOX; released when hidden or gone.
func _hold_camera(shown: bool) -> void:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var pivot := camera.get_parent() if camera != null else null
	if pivot == null or not "camera_box" in pivot:
		return
	var box := BoardgenVenue.CAMERA_BOX
	pivot.set("camera_box", AABB(global_position + box.position, box.size) if shown else AABB())
	if pivot.has_method("_mark_dirty"):
		pivot.call("_mark_dirty")


## A venue dresses the board's table (the board's parent): the rim in the venue's frame while shown.
func _dress(shown: bool) -> void:
	var board := get_parent()
	if board != null and board.get_parent() != null:
		BoardgenVenue.dress_table(board.get_parent(), kind, shown)


static func _no_gi(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	for child in node.get_children():
		_no_gi(child)
