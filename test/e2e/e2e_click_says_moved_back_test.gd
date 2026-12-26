extends GdUnitTestSuite
## A click on an off-turn unit that moved nothing must not say the unit "moved back": the off-turn
## snap-back needs real motion. Only a real drag is refused and put back.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const LIST := "res://test/fixtures/wolf_brothers_3000.json"
const INCH := 0.0254

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _import_one(unit_name: String, player: int) -> GameUnit:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIST))
	data["units"] = (data["units"] as Array).filter(func(u: Dictionary) -> bool: return u["name"] == unit_name)
	for u: Dictionary in data["units"]:
		u["rules"] = (u["rules"] as Array).filter(func(r: Dictionary) -> bool: return r["name"] != "Wolfborn")
	var had: Array = _t.main.opr_army_manager.game_units.values()
	await _t.import_data(data, player)
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		if u not in had and u.get_name().begins_with(unit_name):
			return u
	return null


func _canvas(node: Node3D) -> Vector2:
	return _t.main.get_viewport().get_camera_3d().unproject_position(node.global_position + Vector3(0.0, 0.016, 0.0))


func _click(node: Node3D) -> void:
	var vp: Viewport = _t.main.get_viewport()
	var p := _canvas(node)
	E2EBoot.click_canvas(vp, p, true)
	await _t.runner.simulate_frames(1)
	E2EBoot.click_canvas(vp, p, false)
	await E2EBoot.settle(get_tree())


func _drag(node: Node3D, dx_in: float) -> void:
	var vp: Viewport = _t.main.get_viewport()
	var cam := vp.get_camera_3d()
	var p := _canvas(node)
	var to := cam.unproject_position(node.global_position + Vector3(dx_in * INCH, 0.0, 0.0) + Vector3(0.0, 0.016, 0.0))
	E2EBoot.click_canvas(vp, p, true)
	await _t.runner.simulate_frames(1)
	for i in 4:
		E2EBoot.motion_canvas(vp, p.lerp(to, (i + 1) / 4.0), (to - p) / 4.0)
		await _t.runner.simulate_frames(1)
	E2EBoot.click_canvas(vp, to, false)
	await E2EBoot.settle(get_tree())


func _said(needle: String) -> bool:
	return _t.lines.any(func(l: String) -> bool: return l.find(needle) != -1)


func test_a_click_without_motion_on_the_wrong_turn_does_not_say_moved_back() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var mine := await _import_one("Wolf Master Brother", 1)
	var theirs := await _import_one("Wolf Veteran Combat Walker", 2)
	assert_object(mine).is_not_null()
	assert_object(theirs).is_not_null()
	mine.models[0].node.global_position = Vector3(-3.0 * INCH, 0.0, 0.0)
	theirs.models[0].node.global_position = Vector3(3.0 * INCH, 0.0, 0.0)
	await E2EBoot.settle(get_tree())
	var start: Vector3 = theirs.models[0].node.global_position
	await _click(theirs.models[0].node)
	assert_bool(_said("is not on turn — moved back")) \
		.override_failure_message("a click that moved nothing said it moved back:\n%s" % "\n".join(_t.lines)).is_false()
	assert_bool(_t.toast_shows("moved back")) \
		.override_failure_message("a click that moved nothing showed the moved-back toast").is_false()
	assert_vector(theirs.models[0].node.global_position).is_equal_approx(start, Vector3.ONE * 0.0001)
	await _drag(theirs.models[0].node, 0.6)
	assert_bool(_said("is not on turn — moved back")) \
		.override_failure_message("a real off-turn drag did not say moved back:\n%s" % "\n".join(_t.lines)).is_true()
	assert_vector(theirs.models[0].node.global_position) \
		.override_failure_message("a refused off-turn drag did not return the unit").is_equal_approx(start, Vector3.ONE * 0.0001)
