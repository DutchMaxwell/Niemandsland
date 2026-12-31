extends GdUnitTestSuite
## AoF: Regiments: a block leaves its transport as a block (GF Core Rules 3.6.1 p.2, Transport: fully within 6").
## The table packs the transport's base, the block's seats, every other base and the board; the core judges the spot.
## Real: the main scene, the list import, the embark and the core.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _t: SkirmishTable
var _guards: GameUnit
var _wagon: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_guards = null
	_wagon = null


## Ten Guards in their two ranks are aboard a wagon at x = 10".
func _aboard() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	var armies: OPRArmyManager = _t.main.opr_army_manager
	var army := await _t.import_data({"gameSystem": "aofr", "name": "Army 1", "units": [{"id": "guards",
		"selectionId": "a", "name": "Guards", "size": 10, "bases": {"square": "25"}, "rules": []}]}, 1)
	_guards = armies.get_game_unit(army.units[0])
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 5000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	_wagon = _t.unit("aofr", 1, "Wagon", 1, 6, 10.0, 0.0, {}, ["Transport(11)"])
	assert_bool(armies.set_unit_embarked(_guards, _wagon, true)).is_true()
	await Boot.settle(get_tree(), 3)


func _ask(at := Vector2.INF) -> Dictionary:
	return RegimentExitTable.ask(_t.main, _guards, _wagon, 0.0, at)


func _carrier_at() -> Vector2:
	var p: Vector3 = _wagon.models[0].node.global_position
	return Vector2(p.x, p.z)


func test_the_block_finds_a_spot_within_six_inches_of_its_transport() -> void:
	await _aboard()
	var spot := _ask()
	assert_bool(spot.get("fits", false)).is_true()
	var from := _carrier_at()
	assert_float(from.distance_to(spot.get("at", from)) / INCH).is_between(1.0, 10.0)
	assert_bool(_ask(spot["at"]).get("fits", false)).is_true()
	assert_bool(_ask(from + Vector2(20.0 * INCH, 0.0)).get("fits", true)).override_failure_message("20\" away").is_false()


func test_a_container_takes_the_spot_away() -> void:
	await _aboard()
	var spot: Vector2 = _ask()["at"]
	var overlay: Node3D = _t.main.terrain_overlay
	overlay.grid_cells[overlay.world_to_cell(Vector3(spot.x, 0.0, spot.y))] = overlay.TerrainType.CONTAINER
	assert_bool(_ask(spot).get("fits", true)).override_failure_message("stands in the container").is_false()
	var other := _ask()
	assert_bool(other.get("fits", false)).is_true()
	assert_vector(other["at"]).is_not_equal(spot)


## Getting out without a drag: the block stands where the core found room, two ranks of five behind the front it had,
## and the board the activation goes on with carries that front.
func test_the_block_that_got_out_stands_ranked_behind_its_front() -> void:
	await _aboard()
	var tray: RegimentTray = _t.main.opr_army_manager.regiments[_guards.unit_id].tray
	var yaw := tray.global_rotation.y
	assert_bool(await _t.start(_guards)).override_failure_message("\n".join(_t.lines)).is_true()
	_t.disembark(_guards)
	await Boot.settle(get_tree(), 4)
	var from := _carrier_at()
	assert_float(Vector2(tray.global_position.x, tray.global_position.z).distance_to(from) / INCH).is_less(10.0)
	assert_float(tray.global_rotation.y).is_equal_approx(yaw, 0.01)
	var local := _guards.get_alive_models().map(func(m: ModelInstance) -> Vector3: return tray.to_local(m.node.global_position) / INCH)
	for p: Vector3 in local:
		assert_float(absf(p.x)).override_failure_message(str(local)).is_less(2.1)
		assert_float(absf(p.z)).override_failure_message(str(local)).is_less(0.6)
	var front: Vector3 = tray.core_pose().anchor
	var session: Dictionary = CoreActivation._sessions[_guards.unit_id]
	var seen: Dictionary = _t.main.solo_controller._core_node_ready().block_path(int(session.handle),
		{"unit": _guards.unit_id, "mode": "advance", "trace": [], "half_m": Vector2(0.9, 0.6)})
	var there: Vector3 = (seen.get("pose", {}) as Dictionary).get("anchor", Vector3.INF)
	assert_float(Vector2(there.x - front.x, there.z - front.z).length() / INCH).override_failure_message(str(seen)).is_less(0.1)


## The carrier's footprint stays in the way, also when the last wound has destroyed it (the forced exit).
func test_the_block_never_stands_on_its_carrier() -> void:
	await _aboard()
	assert_bool(_ask(_carrier_at()).get("fits", true)).is_false()
	(_wagon.models[0] as ModelInstance).is_alive = false
	assert_bool(_ask(_carrier_at()).get("fits", true)).override_failure_message("on the wreck").is_false()
