class_name BoardgenSetting
extends Node3D
## The world round a generated board's table (openspec/changes/skirmish-game-table): the game table, chosen by the BOARD's theme (never the
## table biome). A Tiefwerk board lies on worn metal plates, a ruin town on weathered planks (BoardgenGameTable), fading into the dark: while
## shown the camera background is black and the sky stays the ambient and reflection source, so the board's light does not change; the
## background comes back when the board leaves. Shown at every preset. The hall and the square (BoardgenSettingUndercity / _Town) are no
## longer built and go in task 3.1. With the venues switch on (venues_on) the rooms of BoardgenVenue are built as before.
## DISPLAY ONLY: no collider, no GI, never saved; the board's child, so it leaves with the board.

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
const DARK_META := "game_table_dark"   # the environment's own values while the game table holds the background black
const HIGH_PRESET := 3   # GraphicsSettings.QualityPreset.HIGH


## True while the venues are switched on (openspec/changes/small-tables-in-venues; off until its acceptance, the captures and tests turn it on).
static func venues_on() -> bool:
	return bool(ProjectSettings.get_setting(VENUES_SETTING, false))


## The setting a board of `theme` (BoardgenTheme) stands in; "" = none (the board keeps today's look).
static func kind_for(theme: String) -> String:
	if venues_on():
		return {BoardgenTheme.DEEPWORKS: BoardgenVenue.FOUNDRY_VAULT, BoardgenTheme.RUIN_TOWN: BoardgenVenue.WATCHMANS_INN}.get(theme, "")
	return {BoardgenTheme.DEEPWORKS: UNDERCITY, BoardgenTheme.RUIN_TOWN: TOWN}.get(theme, "")


## A venue (venues switch on) is shown at `preset` (GraphicsSettings.QualityPreset) on `renderer`: High and Ultra on Forward+, as
## TableWorld. The game table is shown at every preset and renderer.
static func shown_at(preset: int, renderer: String) -> bool:
	return preset >= 3 and renderer == "forward_plus"


## The setting of a board of `theme` on a table of `table_feet`; null for a theme without one. (`_board_seed` seeded the hall and the square.)
static func make(theme: String, table_feet: Vector2, _board_seed := 0) -> BoardgenSetting:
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
	node.add_child(BoardgenGameTable.make(theme, table_feet))
	return node


## A new plinth under a resized table.
func fit_table(table_feet: Vector2) -> void:
	if BoardgenVenue.LOOK.has(kind):
		return   # the venue's long table does not follow the board's size
	var table := get_node_or_null("GameTable") as BoardgenGameTable
	if table != null:
		table.fit_table(table_feet)


func _ready() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	if settings != null:
		settings.settings_applied.connect(func(_name: String) -> void: refresh.call_deferred())   # after the table's own frame finish
	if BoardgenVenue.LOOK.has(kind):
		add_to_group(BoardgenVenue.GROUP)
		BoardgenVenue.place(self)
	refresh()


func _exit_tree() -> void:
	_dark(false)
	if BoardgenVenue.LOOK.has(kind):
		_dress(false)
		_hold_camera(false)
		get_tree().call_group_flags(SceneTree.GROUP_CALL_DEFERRED, BoardgenVenue.TRAY_GROUP, "_refresh")   # the trays get their own supports back


## Shown or hidden for the current preset; the board's Surround takes the other state.
func refresh() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	var renderer := "forward_plus" if DisplayServer.get_name() == "headless" else RenderingServer.get_current_rendering_method()
	var preset := int(settings.current_preset) if settings != null else HIGH_PRESET
	visible = (settings != null and shown_at(preset, renderer)) if BoardgenVenue.LOOK.has(kind) else true
	var table := get_node_or_null("GameTable") as BoardgenGameTable
	if table != null:
		table.set_preset(preset)
		if not bool((table.material_override as ShaderMaterial).get_shader_parameter("textured")):
			table.wire_textures()   # the kit's sets arrived since the board was laid
		_dark(visible)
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


## The dark beyond the game table (D2): while shown the background is black and the fog does not tint it; the sky stays the ambient and
## reflection source where the background was, so the board's light keeps its look. In the game the values are the RenderState's
## "game_table" layer (the reference layer re-applies the sky background on every preset change), owned by one board at a time like
## BoardgenMood's "board" layer; without a RenderState (a unit test) the camera's or the world's Environment is set directly and its
## own values come back when the table is hidden or the board leaves.
func _dark(on: bool) -> void:
	var board := get_parent()
	var main := board.get_parent().get_parent() if board != null and board.get_parent() != null else null
	var render_state: Variant = main.get("render_state") if main != null else null
	if render_state is RenderState:
		if not on and main.get_meta(DARK_META, 0) != get_instance_id():
			return   # another board's table holds the dark now
		var values := {}
		if on:
			var env := _environment()
			values = _dark_values(render_state.effective("ambient_light_source"), render_state.effective("reflected_light_source"), env != null and env.sky != null)
			main.set_meta(DARK_META, get_instance_id())
		else:
			main.remove_meta(DARK_META)
		(render_state as RenderState).set_layer("game_table", values)
		return
	var env := _environment()
	if env == null:
		return
	if on and not has_meta(DARK_META):
		set_meta(DARK_META, {"env": env, "background_mode": env.background_mode, "background_color": env.background_color,
			"ambient_light_source": env.ambient_light_source, "reflected_light_source": env.reflected_light_source,
			"fog_sky_affect": env.fog_sky_affect, "volumetric_fog_sky_affect": env.volumetric_fog_sky_affect})
	if on:
		var values := _dark_values(env.ambient_light_source, env.reflected_light_source, env.sky != null)
		for key: String in values:
			env.set(key, values[key])
	elif has_meta(DARK_META):
		var saved: Dictionary = get_meta(DARK_META)
		remove_meta(DARK_META)
		var was: Environment = saved["env"]
		if is_instance_valid(was):
			for key: String in saved:
				if key != "env":
					was.set(key, saved[key])


## The environment values of the dark: a black background, no fog over it, and the sky instead of the background as the light source.
static func _dark_values(ambient: Variant, reflected: Variant, has_sky: bool) -> Dictionary:
	var values := {"background_mode": Environment.BG_COLOR, "background_color": Color.BLACK, "fog_sky_affect": 0.0, "volumetric_fog_sky_affect": 0.0}
	if ambient == Environment.AMBIENT_SOURCE_BG and has_sky:
		values["ambient_light_source"] = Environment.AMBIENT_SOURCE_SKY
	if reflected == Environment.REFLECTION_SOURCE_BG and has_sky:
		values["reflected_light_source"] = Environment.REFLECTION_SOURCE_SKY
	return values


func _environment() -> Environment:
	if not is_inside_tree():
		return null
	var camera := get_viewport().get_camera_3d()
	if camera != null and camera.environment != null:
		return camera.environment
	var world := get_viewport().find_world_3d()
	return world.environment if world != null else null


static func _no_gi(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	for child in node.get_children():
		_no_gi(child)
