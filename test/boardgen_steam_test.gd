extends GdUnitTestSuite
## The vent steam of a boardgen layout (BoardgenSteam): a few vents on bare wall faces, a hood that stays in the wall strip, one plume per
## vent drawn with the ruin town's smoke shader (one draw call each), nothing physical, one seed always the same, gone with the mist setting.
## Stands on the recorded seed 42 layout.

const FIXTURE := "res://test/fixtures/boardgen/layout_42.txt"
const CELL_IN := 3.0


func _fixture() -> Dictionary:
	return str_to_var(FileAccess.get_file_as_string(FIXTURE))


func after_test() -> void:
	GraphicsSettings.show_board_mist = true


func test_one_seed_has_the_same_vents_and_another_seed_others() -> void:
	var layout := _fixture()
	var first := BoardgenSteam.vents(layout)
	assert_int(first.size()).is_between(1, BoardgenSteam.MAX_VENTS)
	randomize()   # the global generator must not matter
	assert_array(BoardgenSteam.vents(layout)).is_equal(first)
	var other := _fixture()
	other["seed"] = 43
	assert_bool(BoardgenSteam.vents(other) == first).is_false()


func test_a_vent_is_on_a_wall_face_of_open_floor_outside_the_deployment_and_off_a_ladder_foot_and_apart() -> void:
	var layout := _fixture()
	var cells: Array = layout["cells"]
	var feet := {}
	for c: Dictionary in layout["connectors"]:
		feet[Vector2i(c["low_xz"][0], c["low_xz"][1])] = true
	var vents := BoardgenSteam.vents(layout)
	for v in vents:
		var cell: Vector2i = v["cell"]
		var floor_cell: Dictionary = cells[cell.y * layout["nx"] + cell.x]
		var wall: Vector2i = cell + v["d"]
		assert_int(floor_cell["level"]).is_equal(0)
		assert_str(floor_cell["lot_kind"]).is_not_equal("Hazard")
		assert_int(int(floor_cell.get("deploy", 0))).is_equal(0)
		assert_bool(feet.has(cell)).is_false()
		assert_int(cells[wall.y * layout["nx"] + wall.x]["level"]).is_greater(0)   # a tier wall is there
		for other in vents:
			if other != v:
				assert_float(v["at"].distance_to(other["at"])).is_greater_equal(BoardgenSteam.MIN_GAP_IN)


func test_no_vent_sits_on_a_wall_face_that_a_prop_already_uses() -> void:
	var layout := _fixture()
	var props := BoardgenProps.plan(layout)
	for v in BoardgenSteam.vents(layout):
		for p in props:
			var at := Vector2(p["xf"].origin.x, p["xf"].origin.z) / BoardgenSteam.INCHES_TO_METERS
			assert_float(at.distance_to(v["at"])).is_greater_equal(BoardgenSteam.PROP_CLEAR_IN - 0.001)


func test_the_hood_stays_in_the_wall_strip_and_above_the_heads_of_the_models() -> void:
	assert_float(BoardgenSteam.HOOD_IN.z + 0.02).is_less_equal(BoardgenProps.STRIP_IN)   # nothing that is not flat reaches further than the strip
	assert_float(BoardgenSteam.VENT_Y_IN - BoardgenSteam.HOOD_IN.y * 0.5).is_greater_equal(1.1)   # clear of a 28 mm miniature


func _board(layout: Dictionary) -> BoardgenGreybox:
	var node: BoardgenGreybox = auto_free(BoardgenGreybox.new())
	add_child(node)
	node.build(layout)
	return node


func test_the_steam_is_one_hood_multimesh_and_one_plume_volume_per_vent_with_nothing_physical() -> void:
	var layout := _fixture()
	var steam := _board(layout).get_node_or_null("Steam") as BoardgenSteam
	assert_object(steam).is_not_null()
	var n := BoardgenSteam.vents(layout).size()
	var hoods := steam.get_node("Hoods") as MultiMeshInstance3D
	assert_int(hoods.multimesh.instance_count).is_equal(n * (2 + BoardgenSteam.SLATS))   # hood, grille and slats
	var plumes := steam.find_children("Plume*", "MeshInstance3D", false, false)
	assert_int(plumes.size()).is_equal(n)   # one draw call per vent, as the town's smoke per source
	assert_int(steam.get_child_count()).is_equal(1 + n)
	for part: GeometryInstance3D in [hoods] + plumes:
		assert_int(part.cast_shadow).is_equal(GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	for p: MeshInstance3D in plumes:
		assert_bool(p.mesh is BoxMesh and p.mesh.get_surface_count() == 1).is_true()
		assert_int(p.gi_mode).is_equal(GeometryInstance3D.GI_MODE_DISABLED)
	assert_int(steam.find_children("*", "CollisionObject3D", true, false).size()).override_failure_message("the steam must stay visual only").is_equal(0)


func test_the_setting_removes_and_restores_the_steam_with_the_mist() -> void:
	var node := _board(_fixture())
	assert_object(node.get_node_or_null("Steam")).is_not_null()
	GraphicsSettings.show_board_mist = false
	assert_object(node.get_node_or_null("Steam")).is_null()
	assert_object(node.get_node_or_null("GroundFog")).is_null()
	GraphicsSettings.show_board_mist = true
	assert_object(node.get_node_or_null("Steam")).is_not_null()
	assert_object(node.get_node_or_null("GroundFog")).is_not_null()


func test_the_floor_in_front_of_a_vent_gets_thicker_mist() -> void:
	var layout := _fixture()
	var v := BoardgenSteam.vents(layout)[0]
	var cell: Vector2i = v["cell"]
	var plain := BoardgenMist.density(layout)[(cell.y * layout["nx"] + cell.x) * 2]
	var vented := BoardgenMist.density(layout, [cell])[(cell.y * layout["nx"] + cell.x) * 2]
	assert_int(vented).is_greater_equal(int(0.75 * 255) - 1)
	assert_int(vented).is_greater_equal(plain)


func test_no_vent_stands_behind_a_landmark() -> void:
	var layout := _fixture()
	var free := BoardgenSteam.vents(layout)
	assert_int(free.size()).is_greater(0)
	var cell: Vector2i = free[0]["cell"]
	layout["landmarks"] = [{"kind": "TankCluster", "x": cell.x, "z": cell.y, "w": 2, "h": 2}]   # a cluster on the first vent's own floor cell
	for v in BoardgenSteam.vents(layout):
		assert_bool(absi(v["cell"].x - cell.x) <= 1 and absi(v["cell"].y - cell.y) <= 1).override_failure_message("a vent next to a landmark: %s" % str(v["cell"])).is_false()


## A uniform's default in the shader source (vecN read as VectorN).
func _default(src: String, name: String) -> Variant:
	var m := RegEx.create_from_string("(?m)^uniform \\w+ %s\\b[^=]*= ([^;]+);" % name).search(src)
	return str_to_var(m.get_string(1).replace("vec3(", "Vector3(").replace("vec2(", "Vector2(")) if m != null else null


func _plume_material(steam: BoardgenSteam) -> ShaderMaterial:
	return (steam.get_node("Plume0") as MeshInstance3D).mesh.surface_get_material(0) as ShaderMaterial


func test_the_plume_is_the_town_smoke_shader_on_steam_parameters_lit_by_the_board_lamps() -> void:
	assert_bool(FileAccess.file_exists("res://shaders/tiefwerk_steam.gdshader")).override_failure_message("no forked steam shader").is_false()
	var steam := _board(_fixture()).get_node_or_null("Steam") as BoardgenSteam
	var mat := _plume_material(steam)
	assert_str(mat.shader.resource_path).is_equal(BoardgenTownLife.PLUME_SHADER.resource_path)
	assert_vector(mat.get_shader_parameter("box_size")).is_equal(BoardgenSteam.PLUME_IN * BoardgenSteam.INCHES_TO_METERS)
	var src := BoardgenTownLife.PLUME_SHADER.code
	for key: String in BoardgenSteam.STEAM.keys() + ["lamps", "lamp_count", "drift", "clock", "steps"]:
		assert_bool(RegEx.create_from_string("(?m)^uniform \\w+ %s\\b" % key).search(src) != null).override_failure_message("uniform %s missing" % key).is_true()
	# steam, not smoke: paler and gone lower in its box than the shader's (the town's) defaults
	var smoke_lit: Vector3 = _default(src, "smoke_lit")
	assert_float(BoardgenSteam.STEAM["smoke_lit"].get_luminance()).is_greater(Color(smoke_lit.x, smoke_lit.y, smoke_lit.z).get_luminance())
	assert_float(BoardgenSteam.STEAM["top_fade"].y).is_less((_default(src, "top_fade") as Vector2).y)
	# the plume's widest reach (the shader cuts its ragged edge at 1.3 radii) plus its lean stays inside the box: no outline cut by the box
	assert_float(BoardgenSteam.PLUME_LEAN + BoardgenSteam.STEAM["widen"].y * 1.3).is_less_equal(0.5)
	assert_bool(src.contains("if (r >= 1.3)")).is_true()
	var lamps: PackedVector3Array = mat.get_shader_parameter("lamps")
	assert_int(lamps.size()).is_equal(BoardgenSteam.LAMP_SLOTS)
	assert_int(int(mat.get_shader_parameter("lamp_count"))).is_greater(0)   # the board has lamps
	assert_float(lamps[0].y).is_less(10.0)   # a real one, in metres


## The steam moves on its own clock, which a pinned capture stands still.
func test_the_steam_clock_runs_and_stands_still_when_pinned() -> void:
	var steam := _board(_fixture()).get_node_or_null("Steam") as BoardgenSteam
	var mat := _plume_material(steam)
	steam._process(0.5)
	steam._process(0.25)
	assert_float(float(mat.get_shader_parameter("clock"))).is_equal_approx(0.75, 0.0001)
	BoardgenTownLife.pinned = true
	steam._process(1.0)
	BoardgenTownLife.pinned = false
	assert_float(float(mat.get_shader_parameter("clock"))).is_equal_approx(0.75, 0.0001)
