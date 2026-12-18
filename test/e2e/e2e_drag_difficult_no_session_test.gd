extends GdUnitTestSuite
## Feature test: the no-session Difficult-terrain drag cap asks the core's stateless door. GF / AoF Core Rules v3.6.1
## p.11 (Difficult Terrain caps a unit moving through it at 6 in), p.1 Flying and Strider (ignore Difficult terrain).
## Scene: the real hot-seat table in manual play (HvH, no open move session); a FOREST strip across a 10 in Rush.
## Real: the main scene, the terrain overlay, the real drag and the core's stateless drag_difficult answer.

const INCH := 0.0254
var _t: SkirmishTable
var _was_enforced: bool


func before_test() -> void:
	_was_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	_t = await SkirmishTable.boot(self, "H")


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _was_enforced
	if _t != null:
		_t.teardown()
	_t = null


func _manual() -> void:
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL


func _paint(x_in: float, z_in: float, kind: int) -> void:
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(x_in * INCH, 0, z_in * INCH))] = kind


func _paint_strip() -> void:
	for x in [-6.0, -3.0, 0.0]:
		_paint(x, 0.0, TerrainRules.TerrainType.FOREST)


func _legs(ax: float, az: float, bx: float, bz: float) -> PackedFloat64Array:
	return PackedFloat64Array([ax * INCH, az * INCH, bx * INCH, bz * INCH, 0.0])


func _door(rules: Array, legs: PackedFloat64Array) -> bool:
	var o: Node3D = _t.main.terrain_overlay
	return bool(CoreActivation.rules_core().drag_difficult(rules, legs,
		Callable(o, "get_terrain_at_world_position"), AiActRecorder.rules_epoch))


func _unit(name: String, x_in: float, rules: Array = []) -> GameUnit:
	var u := _t.unit("gff", 1, name, 1, 1, x_in, 0.0, {}, rules)
	(u.models[0] as ModelInstance).node.add_to_group("miniature")
	return u


func _walk_distance(u: GameUnit, cap: int, dx_in: float) -> float:
	var n: Node3D = (u.models[0] as ModelInstance).node
	var from := Vector2(n.global_position.x, n.global_position.z)
	await _t.walk(u, dx_in, 0.0, cap)
	return Vector2(n.global_position.x, n.global_position.z).distance_to(from) / INCH


func test_a_manual_hvh_drag_through_forest_caps_at_six_inches_without_a_session(timeout := 120000) -> void:
	_manual()
	_paint_strip()
	var u := _unit("Walker", -11.0)
	assert_bool(CoreActivation.applies(_t.main)).is_false()
	assert_int(_t.main.core_drag_difficult(u, {})).is_equal(-1)
	var got := await _walk_distance(u, CoreActivation.CAP_RUSH, 10.0)
	assert_float(got).override_failure_message(
			"a 10\" Rush through forest without a session got %.2f\", expected the 6\" Difficult cap" % got) \
		.is_equal_approx(6.0, 0.05)


func test_a_flying_manual_hvh_drag_through_forest_keeps_its_ten_inches(timeout := 120000) -> void:
	_manual()
	_paint_strip()
	var u := _unit("Flyer", -11.0, ["Flying"])
	var got := await _walk_distance(u, CoreActivation.CAP_RUSH, 10.0)
	assert_float(got).override_failure_message(
			"a Flying unit ignores Difficult terrain but got %.2f\" of a 10\" Rush" % got).is_equal_approx(10.0, 0.05)


func test_a_strider_manual_hvh_drag_through_forest_keeps_its_ten_inches(timeout := 120000) -> void:
	_manual()
	_paint_strip()
	var u := _unit("Strider", -11.0, ["Strider"])
	var got := await _walk_distance(u, CoreActivation.CAP_RUSH, 10.0)
	assert_float(got).override_failure_message(
			"a Strider unit ignores Difficult terrain but got %.2f\" of a 10\" Rush" % got).is_equal_approx(10.0, 0.05)


func test_the_stateless_door_answers_without_a_session() -> void:
	_manual()
	_paint_strip()
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("drag_difficult")).override_failure_message("no stateless drag_difficult door").is_true()
	if not core.has_method("drag_difficult"):
		return
	var crossing := _legs(-8.0, 0.0, -2.0, 0.0)
	var clear := _legs(-10.0, 20.0, -9.0, 20.0)
	assert_bool(_door([], crossing)).override_failure_message("a leg across forest must touch Difficult terrain").is_true()
	assert_bool(_door(["Flying"], crossing)).override_failure_message("Flying ignores Difficult terrain").is_false()
	assert_bool(_door(["Strider"], crossing)).override_failure_message("Strider ignores Difficult terrain").is_false()
	_t.need_epoch(154)
	assert_bool(_door(["Aircraft"], crossing)).override_failure_message("below 172 Aircraft keeps the old cap").is_true()
	assert_bool(_door(["Difficult Terrain (spell)"], clear)).override_failure_message("below 172 a debuff needs ground").is_false()
	_t.need_epoch(172)
	assert_bool(_door(["Aircraft"], crossing)).override_failure_message("from 172 Aircraft ignores Difficult terrain").is_false()
	assert_bool(_door(["Difficult Terrain (spell)"], clear)).override_failure_message("from 172 the debuff caps clear ground").is_true()
