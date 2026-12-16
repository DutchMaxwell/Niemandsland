extends GdUnitTestSuite
## The layout editor's "Point Symmetry (Mirror)" setting is one state shown on all three tabs
## (Terrain, Objectives, Deployment). Placing an objective or drawing a custom deployment zone
## follows it: the 180-degree mirror about the table centre comes with it, and a point at the
## centre is not doubled onto itself.

const SCENE := preload("res://scenes/map_layout.tscn")

var _ed: Control


func before_test() -> void:
	_ed = auto_free(SCENE.instantiate())
	add_child(_ed)
	await get_tree().process_frame


func after_test() -> void:
	_ed = null


func _check(node_name: String) -> CheckBox:
	return _ed.find_child(node_name, true, false) as CheckBox


## The table centre in the editor's 1" coordinates (a point and its mirror average to it).
func _centre() -> Vector2:
	return (_ed._get_mirrored_cell(Vector2.ZERO)) / 2.0


func test_the_three_tabs_show_one_symmetry_setting() -> void:
	var terrain := _check("SymmetryCheck")
	var objectives := _check("SymmetryCheckObjectives")
	var deployment := _check("SymmetryCheckDeployment")
	assert_object(objectives).override_failure_message("no Point Symmetry toggle on the Objectives tab").is_not_null()
	assert_object(deployment).override_failure_message("no Point Symmetry toggle on the Deployment tab").is_not_null()
	if objectives == null or deployment == null:
		return
	assert_bool(_ed.find_child("TabObjectives", true, false).is_ancestor_of(objectives)).is_true()
	assert_bool(_ed.find_child("TabDeployment", true, false).is_ancestor_of(deployment)).is_true()
	assert_str(deployment.text).is_equal(terrain.text)
	assert_str(objectives.text).is_equal(terrain.text)
	deployment.button_pressed = true
	assert_bool(_ed.point_symmetry_enabled).is_true()
	assert_bool(terrain.button_pressed).override_failure_message("Terrain toggle did not follow").is_true()
	assert_bool(objectives.button_pressed).override_failure_message("Objectives toggle did not follow").is_true()
	_ed.point_symmetry_enabled = false  # a programmatic set (setup, tools) shows on every tab too
	for c: CheckBox in [terrain, objectives, deployment]:
		assert_bool(c.button_pressed).override_failure_message("%s still shows on" % c.name).is_false()


func test_an_objective_comes_with_its_mirror_and_leaves_with_it() -> void:
	_ed.point_symmetry_enabled = true
	var p := _centre() + Vector2(-10, -6)
	_ed._toggle_objective_at_position(p)
	assert_int(_ed.mission_objectives.size()).is_equal(2)
	assert_bool(_ed.mission_objectives[1].is_equal_approx(_centre() + Vector2(10, 6))).is_true()
	_ed._toggle_objective_at_position(_centre() + Vector2(10, 6))  # removing the mirror removes the pair
	assert_int(_ed.mission_objectives.size()).is_equal(0)


func test_an_objective_at_the_centre_is_not_doubled() -> void:
	_ed.point_symmetry_enabled = true
	_ed._toggle_objective_at_position(_centre())
	assert_int(_ed.mission_objectives.size()) \
		.override_failure_message("the centre objective was mirrored onto itself").is_equal(1)
	_ed._toggle_objective_at_position(_centre())
	assert_int(_ed.mission_objectives.size()).is_equal(0)


func test_a_custom_zone_vertex_is_mirrored_when_the_deployment_toggle_is_on() -> void:
	var deployment := _check("SymmetryCheckDeployment")
	assert_object(deployment).is_not_null()
	if deployment == null:
		return
	_ed.deployment_type = _ed.DeploymentType.CUSTOM
	deployment.button_pressed = true
	_ed._on_custom_zone_start()
	var p := _centre() + Vector2(-12, -18)
	_ed._handle_custom_zone_click(p)
	assert_int(_ed.custom_zone_vertices_p2.size()).is_equal(1)
	assert_bool(_ed.custom_zone_vertices_p2[0].is_equal_approx(_centre() + Vector2(12, 18))).is_true()


func test_a_custom_zone_is_drawn_alone_when_the_setting_is_off() -> void:
	_ed.deployment_type = _ed.DeploymentType.CUSTOM
	_ed.point_symmetry_enabled = false
	_ed._on_custom_zone_start()
	_ed._handle_custom_zone_click(_centre() + Vector2(-12, -18))
	assert_int(_ed.custom_zone_vertices_p1.size()).is_equal(1)
	assert_int(_ed.custom_zone_vertices_p2.size()) \
		.override_failure_message("the zone was mirrored although Point Symmetry is off").is_equal(0)


func test_the_toggles_are_locked_while_a_zone_is_drawn() -> void:
	_ed.deployment_type = _ed.DeploymentType.CUSTOM
	_ed._on_custom_zone_start()
	for n in ["SymmetryCheck", "SymmetryCheckObjectives", "SymmetryCheckDeployment"]:
		assert_object(_check(n)).is_not_null()
		if _check(n):
			assert_bool(_check(n).disabled).override_failure_message("%s free while drawing" % n).is_true()
	_ed._on_custom_zone_clear()
	for n in ["SymmetryCheck", "SymmetryCheckObjectives", "SymmetryCheckDeployment"]:
		if _check(n):
			assert_bool(_check(n).disabled).is_false()
