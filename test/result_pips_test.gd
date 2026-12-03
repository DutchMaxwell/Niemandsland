extends GdUnitTestSuite
## VFX #1 result pips (INV_vfx §5): the marks read the allocation the resolver already made — one tick per
## wound that landed on a surviving model, one blood marker per casualty — and spawn nothing when switched off,
## for a zero count, or headless without the test opt-in. They never touch the game's RNG.

const ResultPipsScript = preload("res://scripts/vfx/result_pips.gd")


func _pips():
	var p = auto_free(ResultPipsScript.new())
	p.force_for_tests = true
	add_child(p)
	p.enabled = true   # the player setting defaults to off (see the first test)
	return p


## Maintainer look verdicts 05.10.: every combat effect GO - on by default; the player's switch still turns them off.
func test_on_by_default_and_the_switch_turns_them_off() -> void:
	var fresh: Object = auto_free(load("res://scripts/graphics_settings.gd").new())
	assert_bool(fresh.get("show_combat_effects") == true).override_failure_message("on by default").is_true()
	var before: bool = GraphicsSettings.show_combat_effects
	GraphicsSettings.show_combat_effects = false
	var p = auto_free(ResultPipsScript.new())
	p.force_for_tests = true
	add_child(p)
	assert_object(p.mark(ResultPipsScript.Kind.KILL, Vector3.ZERO, 1)).override_failure_message("switched off").is_null()
	GraphicsSettings.show_combat_effects = true
	var q = auto_free(ResultPipsScript.new())
	q.force_for_tests = true
	add_child(q)
	GraphicsSettings.show_combat_effects = before
	assert_object(q.mark(ResultPipsScript.Kind.KILL, Vector3.ZERO, 1)).is_not_null()


func _model_at(pos: Vector3) -> ModelInstance:
	var mi := ModelInstance.new()
	mi.node = auto_free(Node3D.new())
	add_child(mi.node)
	mi.node.global_position = pos
	return mi


func test_wound_ticks_count_the_landed_wounds() -> void:
	var p = _pips()
	var pip: MeshInstance3D = p.mark(ResultPipsScript.Kind.WOUND, Vector3(1, 0, 2), 3)
	assert_object(pip).is_not_null()
	var mat := pip.material_override as ShaderMaterial
	assert_int(int(mat.get_shader_parameter("count"))).is_equal(3)
	assert_int(int(mat.get_shader_parameter("shape"))).is_equal(ResultPipsScript.Kind.WOUND)
	assert_float((pip.mesh as QuadMesh).size.x).is_equal_approx(3 * ResultPipsScript.SIZE_M, 1e-6)


func test_a_long_strip_is_capped_at_ten_symbols() -> void:
	var pip: MeshInstance3D = _pips().mark(ResultPipsScript.Kind.HIT, Vector3.ZERO, 23)
	assert_int(int((pip.material_override as ShaderMaterial).get_shader_parameter("count"))).is_equal(ResultPipsScript.MAX_TICKS)
	assert_float((pip.mesh as QuadMesh).size.x).is_equal_approx(ResultPipsScript.MAX_TICKS * ResultPipsScript.SIZE_M, 1e-6)


func test_a_casualty_gets_its_marker_over_its_eye() -> void:
	var p = _pips()
	var mi := _model_at(Vector3(0.5, 0.1, -0.3))
	var pip: MeshInstance3D = p.mark_model(ResultPipsScript.Kind.KILL, mi, 1)
	assert_int(int((pip.material_override as ShaderMaterial).get_shader_parameter("shape"))) \
		.is_equal(ResultPipsScript.Kind.KILL)
	var eye_m := VolumetricLos.height_in_for_base_mm(VolumetricLos.model_base_radius_m(mi) * 2000.0) \
		* VolumetricLos.INCHES_TO_METERS
	assert_float(pip.global_position.y).is_equal_approx(0.1 + eye_m + ResultPipsScript.LIFT_M, 1e-5)
	assert_float(pip.global_position.x).is_equal_approx(0.5, 1e-6)


## Maintainer 05.10.: the casualty mark is a small blood splat, not an X. (The Gore setting, once it exists, turns it
## into a neutral marker with Gore Off and a bigger splat with Extra; without it the mark is Normal: blood.)
func test_a_casualty_gets_a_blood_marker_not_an_x() -> void:
	var pip: MeshInstance3D = _pips().mark(ResultPipsScript.Kind.KILL, Vector3.ZERO, 1)
	var blood: Color = (pip.material_override as ShaderMaterial).get_shader_parameter("tint")
	assert_bool(blood.r > 4.0 * blood.g and blood.r < 0.8).override_failure_message("dark blood red").is_true()
	assert_bool(ResultPipsScript.SHADER.contains("abs(p.x - p.y)")).override_failure_message("the X is gone").is_false()


## With the Gore setting (#1513): Off makes the casualty marker neutral, Extra a bigger splat, Normal stays blood.
func test_the_blood_marker_follows_the_gore_setting() -> void:
	var before: int = GraphicsSettings.gore_level
	var looks: Array = []
	for gore in [0, 1, 2]:
		GraphicsSettings.gore_level = gore
		var pip: MeshInstance3D = _pips().mark(ResultPipsScript.Kind.KILL, Vector3.ZERO, 1)
		looks.append([(pip.material_override as ShaderMaterial).get_shader_parameter("tint"), (pip.mesh as QuadMesh).size.y])
	GraphicsSettings.gore_level = before
	var off: Color = looks[0][0]
	assert_float(absf(off.r - off.g) + absf(off.g - off.b)).override_failure_message("Gore Off: a neutral marker").is_less(0.15)
	assert_bool((looks[1][0] as Color).r > 4.0 * (looks[1][0] as Color).g).override_failure_message("Normal: blood").is_true()
	assert_float(float(looks[2][1])).override_failure_message("Extra: a bigger splat").is_greater(float(looks[1][1]))


func test_off_or_zero_spawns_nothing() -> void:
	var p = _pips()
	assert_object(p.mark(ResultPipsScript.Kind.WOUND, Vector3.ZERO, 0)).is_null()
	p.enabled = false
	assert_object(p.mark(ResultPipsScript.Kind.KILL, Vector3.ZERO, 1)).is_null()
	assert_int(p.get_child_count()).is_equal(0)


func test_the_pool_is_capped() -> void:
	var p = _pips()
	for i in ResultPipsScript.MAX_LIVE + 9:
		p.mark(ResultPipsScript.Kind.WOUND, Vector3(i * 0.01, 0, 0), 1)
	assert_int(p.get_child_count()).is_equal(ResultPipsScript.MAX_LIVE)


func test_low_tiers_and_reduce_motion_get_the_still_form() -> void:
	assert_bool(ResultPipsScript.still_form(0, false)).is_true()    # Performance
	assert_bool(ResultPipsScript.still_form(1, false)).is_true()    # Low
	assert_bool(ResultPipsScript.still_form(2, false)).is_false()   # Medium
	assert_bool(ResultPipsScript.still_form(4, true)).is_true()     # Reduce Motion wins on Ultra


func test_marks_leave_the_game_rng_alone() -> void:
	var p = _pips()
	seed(4242)
	var expected := randi()
	seed(4242)
	p.mark(ResultPipsScript.Kind.WOUND, Vector3.ZERO, 2)
	p.mark_model(ResultPipsScript.Kind.KILL, _model_at(Vector3.ONE), 1)
	assert_int(randi()).is_equal(expected)


func test_base_rim_pips_sit_on_the_base_never_occlude_flash_and_free(timeout := 5000) -> void:
	var motion_before: bool = GraphicsSettings.reduce_motion
	var preset_before: int = GraphicsSettings.current_preset
	GraphicsSettings.reduce_motion = false
	GraphicsSettings.current_preset = GraphicsSettings.QualityPreset.MEDIUM
	var p = _pips()
	assert_bool(ResultPipsScript.SHADER.contains("depth_test_disabled")).override_failure_message("never paint over miniature torsos").is_false()
	var mi := _model_at(Vector3(0.2, 0.05, 0.1))
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mi.node.add_child(mesh)
	var pip: MeshInstance3D = p.mark_model(ResultPipsScript.Kind.WOUND, mi, 2)
	assert_float(float((pip.material_override as ShaderMaterial).get_shader_parameter("ring_y"))) \
		.override_failure_message("the ring lies on the model's base").is_equal_approx(0.05 + 0.004, 1e-5)
	var cue_pip: MeshInstance3D = p.mark(ResultPipsScript.Kind.WOUND, Vector3(0.4, 0.09, 0.1), 1, 0.05)
	assert_float(float((cue_pip.material_override as ShaderMaterial).get_shader_parameter("ring_y"))) \
		.override_failure_message("a cue's base height wins over the eye").is_equal_approx(0.05 + 0.004, 1e-5)
	assert_float(float(mesh.get_instance_shader_parameter(&"hit_flash"))).override_failure_message("hit rim-flash armed").is_greater(0.5)
	await get_tree().create_timer(0.10 + 0.08).timeout
	assert_float(float(mesh.get_instance_shader_parameter(&"hit_flash"))).override_failure_message("hit flash decayed to 0").is_equal_approx(0.0, 0.02)
	await get_tree().create_timer(ResultPipsScript.LIFE_S + 0.25).timeout
	GraphicsSettings.reduce_motion = motion_before
	GraphicsSettings.current_preset = preset_before
	assert_int(p.get_child_count()).override_failure_message("pips freed with no orphans").is_equal(0)


func test_reduce_motion_suppresses_the_hit_flash() -> void:
	var motion_before: bool = GraphicsSettings.reduce_motion
	GraphicsSettings.reduce_motion = true
	var p = _pips()
	var mi := _model_at(Vector3(0.4, 0.0, 0.0))
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mi.node.add_child(mesh)
	assert_object(p.mark_model(ResultPipsScript.Kind.WOUND, mi, 3)).is_not_null()
	GraphicsSettings.reduce_motion = motion_before
	assert_bool(mesh.get_instance_shader_parameter(&"hit_flash") == null).override_failure_message("no strobe flash under reduce motion").is_true()


func test_wound_colour_is_distinct_and_rings_sit_outside_the_base() -> void:
	var wound_col: Color = ResultPipsScript.COLORS[ResultPipsScript.Kind.WOUND]
	assert_float(wound_col.g).override_failure_message("amber-gold wound colour distinct from red unit outline").is_greater(0.6)
	var p = _pips()
	var mi1 := _model_at(Vector3(0.0, 0.0, 0.0))
	var mi2 := _model_at(Vector3(0.04, 0.0, 0.0))
	var base_r := VolumetricLos.model_base_radius_m(mi1)
	var w_pip: MeshInstance3D = p.mark_model(ResultPipsScript.Kind.WOUND, mi1, 1)
	var k_pip: MeshInstance3D = p.mark_model(ResultPipsScript.Kind.KILL, mi2, 1)
	var w_ring_r := float((w_pip.material_override as ShaderMaterial).get_shader_parameter("ring_radius"))
	var k_ring_r := float((k_pip.material_override as ShaderMaterial).get_shader_parameter("ring_radius"))
	assert_float(w_ring_r * 0.76).override_failure_message("wound arc sits outside the model base disc").is_greater(base_r)
	assert_float(k_ring_r * 0.76).override_failure_message("kill ring sits outside the model base disc").is_greater(base_r)


func test_nearby_marks_coalesce_into_one_unit_badge_that_frees(timeout := 5000) -> void:
	var motion_before: bool = GraphicsSettings.reduce_motion
	GraphicsSettings.reduce_motion = false
	var p = _pips()
	var pip1: MeshInstance3D = p.mark_model(ResultPipsScript.Kind.WOUND, _model_at(Vector3(0.2, 0.0, 0.1)), 2)
	var pip2: MeshInstance3D = p.mark(ResultPipsScript.Kind.SAVE, Vector3(0.24, 0.03, 0.1), 1)
	var visible_badges := [pip1.get_node("UnitDeltaBadge"), pip2.get_node("UnitDeltaBadge")].filter(func(b: Node) -> bool: return (b as Node3D).visible)
	assert_int(visible_badges.size()).override_failure_message("coalesced to 1 unit delta badge").is_equal(1)
	assert_str((visible_badges[0] as Label3D).text).contains("-2 WOUNDS").contains("SAVED x1")
	var k_pip: MeshInstance3D = p.mark_model(ResultPipsScript.Kind.KILL, _model_at(Vector3(0.9, 0.0, 0.9)), 1)
	assert_str((k_pip.get_node("UnitDeltaBadge") as Label3D).text).override_failure_message("a far mark gets its own badge").is_equal("1 KILLED")
	await get_tree().create_timer(ResultPipsScript.LIFE_S + 0.25).timeout
	GraphicsSettings.reduce_motion = motion_before
	assert_int(p.get_child_count()).override_failure_message("pips and badges freed with no orphans").is_equal(0)


func test_reduce_motion_keeps_the_badge_still(timeout := 5000) -> void:
	var motion_before: bool = GraphicsSettings.reduce_motion
	var preset_before: int = GraphicsSettings.current_preset
	GraphicsSettings.reduce_motion = true
	GraphicsSettings.current_preset = GraphicsSettings.QualityPreset.HIGH
	var pip: MeshInstance3D = _pips().mark_model(ResultPipsScript.Kind.WOUND, _model_at(Vector3(0.4, 0.0, 0.0)), 3)
	var badge := pip.get_node("UnitDeltaBadge") as Label3D
	var y0 := badge.position.y
	await get_tree().create_timer(0.25).timeout
	GraphicsSettings.reduce_motion = motion_before
	GraphicsSettings.current_preset = preset_before
	assert_float(badge.position.y).override_failure_message("static badge does not rise").is_equal_approx(y0, 1e-6)
