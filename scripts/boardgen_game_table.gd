class_name BoardgenGameTable
extends MeshInstance3D
## The game table round a small-system board (openspec/changes/skirmish-game-table, D1 and D4): one plane 2 mm under the board's table
## top, far larger than its fade band, textured at real scale with the board kit's GAME_TABLE_SET and fading into black from 1 ft to 4 ft
## beyond the board's table rim (shaders/tiefwerk_game_table.gdshader). Worn metal plates round a Tiefwerk board, weathered planks round a
## ruin town. While the set is not cached it shows the set's mean colour flat (the flat-tone fallback). No collider, casts no shadow, no GI;
## built by BoardgenSetting, so it leaves with the board. Visual only.

const DROP_M := 0.002              # metres under the table top (as the plank surround it replaces)
const RIM_M := 0.015               # metres: the board's table rim outside the board (scripts/table.gd)
const MARGIN_M := 2.0              # metres of plane beyond the rim; black from FADE_OUT_M, so its edge is never seen
const FADE_IN_M := 0.3048          # 1 ft beyond the rim: fully textured
const FADE_OUT_M := 1.2192         # 4 ft beyond the rim: black
const SHADER := preload("res://shaders/tiefwerk_game_table.gdshader")
## Per board theme: the kit (TiefwerkLibrary theme) whose GAME_TABLE_SET it shows, the albedo gain and the metallic gain (the approved
## mockup, 16.12.; maintainer GO 18.12.): the plates read as dark worn metal, the planks as dark oiled wood.
const LOOK := {
	BoardgenTheme.DEEPWORKS: {"kit": "tiefwerk", "tone": 1.6, "metal": 1.0},
	BoardgenTheme.RUIN_TOWN: {"kit": BoardgenTheme.TOWN_LIBRARY, "tone": 0.75, "metal": 0.0},
}
const HIGH_PRESET := 3   # GraphicsSettings.QualityPreset.HIGH: below it the shader reads one mip lower (D4)

var board_theme := ""


## The game table of a board of `theme` (BoardgenTheme) on a table of `table_feet`; null for a theme without one.
static func make(theme: String, table_feet: Vector2) -> BoardgenGameTable:
	if not LOOK.has(theme):
		return null
	var node := BoardgenGameTable.new()
	node.name = "GameTable"
	node.board_theme = theme
	node.mesh = PlaneMesh.new()
	node.position.y = -DROP_M
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("tone", LOOK[theme]["tone"])
	mat.set_shader_parameter("metal", LOOK[theme]["metal"])
	mat.set_shader_parameter("fade_in_m", FADE_IN_M)
	mat.set_shader_parameter("fade_out_m", FADE_OUT_M)
	node.material_override = mat
	node.wire_textures()
	node.fit_table(table_feet)
	return node


## THE delivery seam (one place): the GAME_TABLE_SET maps of `theme` ({albedo, normal, orm} Texture2D) and its repeat ("tile_m",
## metres), or {} while they are not available. Today: the board kit's library cache (the kit downloads its sets); how the six files ship (CDN or bundled) is still open,
## and only this function changes with that choice.
static func textures(theme: String) -> Dictionary:
	if not LOOK.has(theme):
		return {}
	var lib := TiefwerkLibrary.new(LOOK[theme]["kit"])
	var out := {}
	for map: String in TiefwerkLibrary.MAPS:
		var tex := lib.set_texture(BoardgenTheme.GAME_TABLE_SET, map)
		if tex == null:
			out = {}
			break
		out[map] = tex
	if not out.is_empty():
		out["tile_m"] = lib.tile_in(BoardgenTheme.GAME_TABLE_SET) * TiefwerkLibrary.INCHES_TO_METERS
	lib.free()
	return out


## The set's mean colour from the bundled kit manifest (albedo_mean_srgb), the flat tone while the textures are not there.
static func flat_tone(theme: String) -> Color:
	var kit: String = LOOK.get(theme, {}).get("kit", "")
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(BoardgenKit.manifest_path_of(kit))) if not kit.is_empty() else null
	var mean: Array = data.get("sets", {}).get(BoardgenTheme.GAME_TABLE_SET, {}).get("albedo_mean_srgb", []) if data is Dictionary else []
	if mean.size() != 3:
		push_warning("BoardgenGameTable: no albedo_mean_srgb for %s, a grey flat tone" % theme)
		return Color(0.3, 0.3, 0.3)
	return Color(float(mean[0]), float(mean[1]), float(mean[2]))


## The textures when the kit has them, else the flat tone; true when textured. Called again when the kit's sets arrive.
func wire_textures() -> bool:
	var mat := material_override as ShaderMaterial
	var tex := textures(board_theme)
	mat.set_shader_parameter("textured", not tex.is_empty())
	mat.set_shader_parameter("flat_tone", flat_tone(board_theme))
	for map: String in TiefwerkLibrary.MAPS:
		if tex.has(map):
			mat.set_shader_parameter(map + "_tex", tex[map])
	if tex.has("tile_m"):
		mat.set_shader_parameter("tile_m", tex["tile_m"])
	return not tex.is_empty()


## Below High the shader reads one mip lower (the 1024 px level of the 2048 px set, D4).
func set_preset(preset: int) -> void:
	(material_override as ShaderMaterial).set_shader_parameter("mip_bias", 0.0 if preset >= HIGH_PRESET else 1.0)


## The plane and the fade follow the board's table rim when the table is resized under the board.
func fit_table(table_feet: Vector2) -> void:
	var half := table_feet * 0.3048 * 0.5 + Vector2.ONE * RIM_M
	(mesh as PlaneMesh).size = (half + Vector2.ONE * MARGIN_M) * 2.0
	(material_override as ShaderMaterial).set_shader_parameter("rim_half", half)

