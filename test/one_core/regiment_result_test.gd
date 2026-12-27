extends GdUnitTestSuite
## Import a list excerpt, let the army tray drop, then drag the block with the mouse.
## Only the core packets are replayed. The model identities come from this import.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const LIST := "res://test/fixtures/regiment_saurians.json"

var _runner: GdUnitSceneRunner
var _root_before: Array
var _main: Node
var _am: OPRArmyManager
var _unit: GameUnit
var _reg: Regiment
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree())
	_am = _main.opr_army_manager


func _deploy(early_pick := false) -> void:
	var army := _am.api_client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string(LIST)))
	army.player_id = 1
	_am.armies[1] = army
	await _am.spawn_army(army)
	_unit = _am.unit_to_game_unit[army.units[0]]
	if early_pick:
		var first := _capture(_unit)
		await CoreActivation.land_step(_main, null, [_loss(_unit, first, [0])], first, {})
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	_reg = _am.regiments[_unit.unit_id]
	await _drag(_unit.models[2].node)
	SoloHarness.start(_main, [1, 2], 2)
	_am.game_phase = OPRArmyManager.GamePhase.PLAYING
	_am.current_round = 4
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	CoreActivation.reset_all(_main)
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _drag(member: Node3D) -> void:
	var vp := _main.get_viewport()
	var cam := vp.get_camera_3d()
	var start := member.global_position
	cam.global_position = start + Vector3(0, 1.5, 0.01)
	cam.look_at(start, Vector3.FORWARD)
	await Boot.settle(get_tree())
	var a := cam.unproject_position(start)
	var b := cam.unproject_position(start.move_toward(Vector3.ZERO, 0.35))
	Boot.motion_canvas(vp, a)
	await get_tree().process_frame
	Boot.click_canvas(vp, a, true)
	await get_tree().process_frame
	var last := a
	for i in range(1, 7):
		var at := a.lerp(b, i / 6.0)
		Boot.motion_canvas(vp, at, at - last)
		last = at
		await get_tree().process_frame
	Boot.click_canvas(vp, b, false)
	await get_tree().create_timer(0.4).timeout
	assert_float(member.global_position.distance_to(start)).is_greater(0.01)


func _capture(gu: GameUnit) -> Array:
	return gu.get_alive_models().map(func(m: ModelInstance) -> Dictionary:
		return {"model": m, "at": m.node.global_position})


func _loss(gu: GameUnit, start: Array, slots: Array, said := true) -> Dictionary:
	var models := []
	for i in slots:
		models.append({"at": start[i].at, "slot": i, "dead": true, "wounds_left": 0})
	return {"unit": gu.unit_id, "models": models, "loss_line": said}


func _indices() -> Array:
	return _unit.get_alive_models().map(func(m: ModelInstance) -> int: return _unit.models.find(m))


## A spell picked the first warrior before the deployment animation finished.
## The two weapons resolve together, after pile-in. The original defence left
## one Stomp wound and two Royal Scythe kills, the second run left two of each.
func test_mixed_melee_after_early_pick(timeout := 60000) -> void:
	await _mixed_melee(3)


func test_mixed_melee_with_a_second_failed_save(timeout := 60000) -> void:
	await _mixed_melee(4)


func _mixed_melee(losses: int) -> void:
	await _deploy(true)
	assert_array(_indices()).is_equal(range(1, 10))
	assert_int(_reg.wounds_taken).is_equal(1)
	var start := _capture(_unit)
	var spots := [Vector3(-0.028796, 0, -0.03116), Vector3(-0.021902, 0, 0.000575),
		Vector3(0.008613, 0, 0.016838), Vector3(0.038376, 0, 0.006067),
		Vector3(-0.076872, 0, 0.019066), Vector3(-0.049833, 0, 0.035831),
		Vector3(-0.051807, 0, -0.003698), Vector3(-0.015909, 0, 0.036655),
		Vector3(0.03075, 0, 0.039122)]
	var steps := [{"unit": _unit.unit_id, "moved_to": spots, "models": []}]
	var done := {}
	await CoreActivation.land_step(_main, null, steps, start, done)
	assert_bool(_unit.is_fatigued).is_false()
	var left := 9 - losses
	steps.append(_loss(_unit, start, range(left, 9)))
	await CoreActivation.land_step(_main, null, steps, start, done)
	await CoreActivation.land_step(_main, null, steps, start, done)
	assert_array(_indices()).is_equal(range(1, left + 1))
	assert_int(_reg.wounds_taken).is_equal(1 + losses)
	var delta := [{"unit": _unit.unit_id, "alive": left, "unknown": true,
		"shaken": false, "fatigued": true, "positions": spots.slice(0, left)}]
	CoreActivation._charge_landing = true
	CoreActivation.land_delta(_main, delta, start, done)
	CoreActivation.land_delta(_main, delta, start, done)
	CoreActivation._charge_landing = false
	assert_bool(done.has("unknown")).is_false()
	assert_bool(_unit.is_fatigued).is_true()
	for i in left:
		assert_float(start[i].model.node.global_position.distance_to(spots[i])).is_less(0.00001)
	var next := _capture(_unit)
	await CoreActivation.land_step(_main, null, [_loss(_unit, next, [left - 1])], next, {})
	assert_array(_indices()).is_equal(range(1, left))


func test_missing_casualty_still_blocks_the_final_move(timeout := 60000) -> void:
	await _deploy()
	var start := _capture(_unit)
	var done := {}
	var delta := [{"unit": _unit.unit_id, "alive": 9, "unknown": true,
		"shaken": false, "fatigued": true, "positions": []}]
	await assert_error(func() -> void: CoreActivation.land_delta(_main, delta, start, done)) \
		.is_push_error("CoreActivation.land_delta: %s moved and lost models the steps did not land" % _unit.get_name())
	assert_bool(done.has("unknown")).is_true()
	assert_bool(_unit.is_fatigued).is_false()
	assert_int(_reg.wounds_taken).is_zero()


func test_casualties_do_not_move_surviving_slots(timeout := 60000) -> void:
	await _deploy()
	var start := _capture(_unit)
	var spots := start.map(func(e: Dictionary) -> Vector3: return e.at + Vector3(0.1, 0, 0))
	var steps := [{"unit": _unit.unit_id, "moved_to": spots, "models": []}]
	var done := {}
	await CoreActivation.land_step(_main, null, steps, start, done)
	var placed := _capture(_unit)
	for slots in [[], [9], [2], [6, 7, 8]]:
		steps.append(_loss(_unit, start, slots))
		await CoreActivation.land_step(_main, null, steps, start, done)
		for e in placed:
			if e.model.is_alive:
				assert_float(e.model.node.global_position.distance_to(e.at)).is_less(0.00001)
	assert_array(_indices()).is_equal([0, 1, 3, 4, 5])
	var next := _capture(_unit)
	await CoreActivation.land_step(_main, null, [_loss(_unit, next, [4])], next, {})
	assert_array(_indices()).is_equal([0, 1, 3, 4])
	for e in placed:
		if e.model.is_alive:
			assert_float(e.model.node.global_position.distance_to(e.at)).is_less(0.00001)
