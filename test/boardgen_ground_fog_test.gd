extends GdUnitTestSuite
## The ruin town's ground fog (shaders/ruintown_groundfog.gdshader): one plane that
## integrates a height fog along every view ray, with lamp pools glowing in it. A pool
## is a compact term (no long tails: ten lamps must not add up to a brown carpet),
## looked up where the ray ends (a pool looked up mid-ray stays cold).

const FOG := "res://shaders/ruintown_groundfog.gdshader"


## The source without its comments, so a remark cannot satisfy or break a check.
func _code(path: String) -> String:
	var lines := PackedStringArray()
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		lines.append(line.split("//")[0])
	return "\n".join(lines)


func test_the_fog_shader_has_compact_lamp_pools_where_the_ray_ends() -> void:
	(
		assert_bool(ResourceLoader.exists(FOG))
		. override_failure_message("no ground fog shader")
		. is_true()
	)
	assert_object(load(FOG)).is_not_null()
	var src := _code(FOG)
	assert_str(src).contains("uniform vec3 lamps[12];")
	assert_str(src).contains("float k = 1.0 - clamp(dl / lamp_r, 0.0, 1.0);")
	assert_str(src).contains("glow += k * k;")
	assert_str(src).contains("length(b.xz - lamps[i].xz)")
	var msg := "a lamp term with long tails paints the street brown"
	assert_bool(src.contains("exp(-length(")).override_failure_message(msg).is_false()
	assert_bool(src.contains("TIME")).is_false()


func _fog(layout: Dictionary) -> BoardgenGroundFog:
	var fog: BoardgenGroundFog = auto_free(BoardgenGroundFog.new())
	fog.build(layout)
	return fog


func test_the_fog_plane_covers_the_board_and_casts_nothing() -> void:
	var fog := _fog({"nx": 12, "nz": 8, "cell_in": 3.0})
	var plane := fog.mesh as PlaneMesh
	assert_object(plane).is_not_null()
	var board_m := Vector2(12, 8) * 3.0 * BoardgenGroundFog.INCHES_TO_METERS
	assert_vector(plane.size).is_equal_approx(board_m, Vector2(0.0001, 0.0001))
	assert_int(fog.cast_shadow).is_equal(GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_int(fog.find_children("*", "CollisionObject3D", true, false).size()).is_equal(0)
	assert_float(fog.position.y).is_greater(0.0)  # at the fog's top, above the street


func test_the_noise_is_an_image_texture_never_a_noise_texture() -> void:
	var noise := _fog({"nx": 4, "nz": 4, "cell_in": 3.0}).noise()
	var msg := "a NoiseTexture2D fills itself late: its first frames are the pink-table race"
	assert_bool(noise is ImageTexture).override_failure_message(msg).is_true()


func test_fourteen_lamps_are_capped_at_twelve() -> void:
	var fog := _fog({"nx": 4, "nz": 4, "cell_in": 3.0})
	var points := PackedVector3Array()
	for i in 14:
		points.append(Vector3(i, 0, 0))
	fog.set_lamps(points)
	assert_int(fog.lamp_count()).is_equal(BoardgenGroundFog.MAX_LAMPS)
	assert_int(BoardgenGroundFog.MAX_LAMPS).is_equal(12)
	fog.set_lamps(PackedVector3Array([Vector3.ZERO]))
	assert_int(fog.lamp_count()).is_equal(1)


## The veil stays off the models: a shown model clears the fog round its base, fading
## out by 1.7 in; a hidden one does not (the readability gate reads the ring round a base).
func test_a_shown_model_clears_the_fog_round_its_base() -> void:
	var board: Node3D = auto_free(Node3D.new())
	add_child(board)
	var fog := BoardgenGroundFog.new()
	fog.build({"nx": 8, "nz": 8, "cell_in": 3.0})
	board.add_child(fog)
	var model := Node3D.new()
	model.add_to_group(BoardgenGroundFog.MODEL_GROUP)
	board.add_child(model)
	model.position = Vector3(5.0, 0.0, 3.0) * BoardgenGroundFog.INCHES_TO_METERS
	fog.update_clearing(board)
	assert_float(fog.clearing_at(Vector2(5.0, 3.0))).is_greater(0.9)
	assert_float(fog.clearing_at(Vector2(5.0 + 1.9, 3.0))).is_equal(0.0)
	assert_float(fog.clearing_at(Vector2(-6.0, -6.0))).is_equal(0.0)
	model.visible = false
	fog.update_clearing(board)
	assert_float(fog.clearing_at(Vector2(5.0, 3.0))).is_equal(0.0)
	var src := FileAccess.get_file_as_string("res://shaders/ruintown_groundfog.gdshader")
	assert_str(src).contains("uniform sampler2D clear_tex")


## A uniform of the fog: the material's value, else the shader's own default (parsed from its source).
func _param(fog: BoardgenGroundFog, uniform_name: String) -> float:
	var v: Variant = (fog.material_override as ShaderMaterial).get_shader_parameter(uniform_name)
	if v != null:
		return float(v)
	var re := RegEx.create_from_string("uniform float " + uniform_name + " = ([0-9.]+);")
	return float(re.search(FileAccess.get_file_as_string(FOG)).get_string(1))


## The fog's top over the ground in mm at every point of a 64 x 64 grid over a 4 x 4 ft board, as the shader draws it:
## top = top_m + (n - 0.5) x 2 x waver_m, n the two-octave lookup of the fog's own noise (sampled nearest).
func _tops_mm(fog: BoardgenGroundFog) -> Array[float]:
	var img := (fog.noise() as ImageTexture).get_image()
	var size := Vector2(img.get_width(), img.get_height())
	var at := func(uv: Vector2) -> float:
		var p := Vector2(fposmod(uv.x, 1.0), fposmod(uv.y, 1.0)) * size
		return img.get_pixel(mini(int(p.x), img.get_width() - 1), mini(int(p.y), img.get_height() - 1)).r
	var top_m := _param(fog, "top_m")
	var waver_m := _param(fog, "waver_m")
	var out: Array[float] = []
	var half := 0.6096
	for i in 64:
		for j in 64:
			var xz := Vector2(-half + 2.0 * half * (i + 0.5) / 64.0, -half + 2.0 * half * (j + 0.5) / 64.0)
			var n: float = at.call(xz * 7.0 + Vector2(0.27, 0.27)) * 0.65 + at.call(xz * 23.0 + Vector2(0.61, 0.61)) * 0.35
			out.append((top_m + (n - 0.5) * 2.0 * waver_m) * 1000.0)
	out.sort()
	return out


## D-FOG1 / the maintainer's "about 1 cm": the fog lies low on both themes - its top over the ground means 9-11 mm and stays
## at or under 14 mm on 95 % of the board; the plane that carries it lies at or above the highest top.
func test_the_fog_top_lies_at_about_one_centimetre() -> void:
	var fog := _fog({"nx": 16, "nz": 16, "cell_in": 3.0})
	var tops := _tops_mm(fog)
	var mean := 0.0
	for t in tops:
		mean += t / tops.size()
	var p95: float = tops[int(tops.size() * 0.95)]
	print("FOG_TOP mean %.2f mm p95 %.2f mm max %.2f mm" % [mean, p95, tops[-1]])
	assert_float(mean).override_failure_message("the fog top means %.1f mm, not about 10" % mean).is_between(9.0, 11.0)
	assert_float(p95).override_failure_message("the fog top reaches %.1f mm on 5 %% of the board" % p95).is_less_equal(14.0)
	var plane_mm := (fog.position.y - BoardgenGroundFog.GROUND_IN * BoardgenGroundFog.INCHES_TO_METERS) * 1000.0
	assert_float(plane_mm).override_failure_message("the fog plane lies under the highest top").is_greater_equal(tops[-1] - 0.01)
