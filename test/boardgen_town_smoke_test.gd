extends GdUnitTestSuite
## The ruin town's smoke is a ray-marched volume per source (a box drawn with the plume shader), not particle cards. The headless run has
## a dummy renderer, so these pin the structure and the shader's contract; the real-display capture judges the look.

const SHADER_PATH := "res://shaders/town_smoke_plume.gdshader"


func _life() -> BoardgenTownLife:
	var layout: Dictionary = ClassDB.instantiate("NmlCore").boardgen_layout_themed(7, "ruintown")
	var board: Node3D = auto_free(Node3D.new())
	var life: BoardgenTownLife = auto_free(BoardgenTownLife.new())
	board.add_child(life)
	life.build(layout, board)
	return life


func test_the_smoke_is_ray_marched_volumes_not_particle_cards() -> void:
	var life := _life()
	assert_int(life.find_children("*", "GPUParticles3D", true, false).size()).override_failure_message("sprite-card particles left").is_equal(0)
	var smoke := life.find_children("Smoke*", "", true, false)
	assert_int(smoke.size()).is_greater(0)
	assert_int(smoke.size()).is_less_equal(BoardgenTownLife.MAX_SMOKE)
	for n: Node in smoke:
		assert_bool(n is MeshInstance3D).override_failure_message("%s is a %s" % [n.name, n.get_class()]).is_true()
		if not n is MeshInstance3D:
			continue
		var m := n as MeshInstance3D
		assert_bool(m.mesh is BoxMesh).is_true()
		assert_int(m.cast_shadow).is_equal(GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		var mat := m.mesh.surface_get_material(0) as ShaderMaterial
		assert_object(mat).is_not_null()
		if mat != null:
			assert_str(mat.shader.resource_path).is_equal(SHADER_PATH)
			assert_vector(mat.get_shader_parameter("box_size")).is_equal((m.mesh as BoxMesh).size)   # the march's box is the drawn box


func test_every_uniform_the_town_life_sets_is_declared() -> void:
	var src := FileAccess.get_file_as_string(SHADER_PATH)
	for name in ["box_size", "clock", "drift", "steps"]:
		assert_bool(src.contains("uniform ") and RegEx.create_from_string("(?m)^uniform \\w+ %s\\b" % name).search(src) != null) \
			.override_failure_message("uniform %s missing" % name).is_true()


## The plume moves on the life's own clock, so a pinned capture or reduce-motion stands it still.
func test_the_plume_clock_is_the_life_clock() -> void:
	var life := _life()
	life.set("_motion", true)
	life._process(0.5)
	life._process(0.25)
	var smoke := life.find_children("Smoke*", "MeshInstance3D", true, false)
	assert_int(smoke.size()).is_greater(0)
	if smoke.is_empty():
		return
	var mat := (smoke[0] as MeshInstance3D).mesh.surface_get_material(0) as ShaderMaterial
	assert_float(float(mat.get_shader_parameter("clock"))).is_equal_approx(0.75, 0.0001)
	life.set("_motion", false)
	life._process(1.0)
	assert_float(float(mat.get_shader_parameter("clock"))).is_equal_approx(0.75, 0.0001)
