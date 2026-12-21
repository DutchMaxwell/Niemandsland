class_name BoardgenSetting
extends Node3D
## The world round a generated board's table (openspec/specs/boardgen/table-surroundings/spec.md): the game table, chosen by the BOARD's theme
## (never the table biome). A Tiefwerk board lies on worn metal plates, a ruin town on weathered planks (BoardgenGameTable), fading into the
## dark: while shown the camera background is black and the sky stays the ambient and reflection source, so the board's light does not change;
## the background comes back when the board leaves. Shown at every preset.
## DISPLAY ONLY: no collider, no GI, never saved; the board's child, so it leaves with the board.

const UNDERCITY := "undercity_hall"
const TOWN := "town_square"

var kind := ""
const DARK_META := "game_table_dark"   # the environment's own values while the game table holds the background black
const HIGH_PRESET := 3   # GraphicsSettings.QualityPreset.HIGH


## The setting a board of `theme` (BoardgenTheme) stands in; "" = none (the board keeps today's look).
static func kind_for(theme: String) -> String:
	return {BoardgenTheme.DEEPWORKS: UNDERCITY, BoardgenTheme.RUIN_TOWN: TOWN}.get(theme, "")


## The setting of a board of `theme` on a table of `table_feet`; null for a theme without one.
static func make(theme: String, table_feet: Vector2, _board_seed := 0) -> BoardgenSetting:
	var k := kind_for(theme)
	if k.is_empty():
		return null
	var node := BoardgenSetting.new()
	node.name = "TableSetting"
	node.kind = k
	node.add_child(BoardgenGameTable.make(theme, table_feet))
	return node


## Fit the game table to a resized board table.
func fit_table(table_feet: Vector2) -> void:
	var table := get_node_or_null("GameTable") as BoardgenGameTable
	if table != null:
		table.fit_table(table_feet)


func _ready() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	if settings != null:
		settings.settings_applied.connect(func(_name: String) -> void: refresh.call_deferred())   # after the table's own frame finish
	refresh()


func _exit_tree() -> void:
	_dark(false)


## Refresh texture detail and wire textures if the board kit arrived since attach.
func refresh() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	var preset := int(settings.current_preset) if settings != null else HIGH_PRESET
	visible = true
	var table := get_node_or_null("GameTable") as BoardgenGameTable
	if table != null:
		table.set_preset(preset)
		if not bool((table.material_override as ShaderMaterial).get_shader_parameter("textured")):
			table.wire_textures()   # the kit's sets arrived since the board was laid
		_dark(visible)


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
