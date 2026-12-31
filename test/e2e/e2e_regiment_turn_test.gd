extends GdUnitTestSuite
## Import a regiment, select a real base and drag before reading the remaining pivot.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
var _before: Array
var _runner: GdUnitSceneRunner
var _main: Node


func before_test() -> void:
	Boot.arm_harness_mode()
	_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)


func after_test() -> void:
	Boot.free_stray_root_nodes(get_tree(), _before)


func test_small_block_turns_left() -> void:
	await _turn(5, -1.0)


func test_large_block_turns_right() -> void:
	await _turn(20, 1.0)


## The computer's row of a block that got out without a walk still names where the block stands: the core refuses a
## block set down elsewhere without its pose.
func test_the_computers_row_names_the_pose_of_a_block_that_did_not_walk() -> void:
	var guards := await _guards(10)
	_main.solo_controller = auto_free(SoloController.new())
	var epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE   # the first rules that know a block's pose
	var rows := CoreActivation.ai_transcript(_main, guards, {"action": AiDecision.Action.HOLD, "disembarked": true}, null)
	AiActRecorder.rules_epoch = epoch
	var placed: Dictionary = rows.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")[0]
	assert_bool(placed.has("pose")).override_failure_message(str(placed.keys())).is_true()


func _guards(count: int) -> GameUnit:
	var armies: OPRArmyManager = _main.opr_army_manager
	var unit := {
		"id": "guards",
		"selectionId": "a",
		"name": "Guards",
		"size": count,
		"bases": {"square": "25"}
	}
	var army := armies.api_client.build_army_offline(
		{"gameSystem": "aofr", "name": "Patrol", "units": [unit]}
	)
	army.player_id = 1
	await Import.accept(_main, army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 3000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return armies.unit_to_game_unit[army.units[0]]


func _turn(count: int, direction: float) -> void:
	var armies: OPRArmyManager = _main.opr_army_manager
	var guards := await _guards(count)
	var tray: RegimentTray = armies.regiments[guards.unit_id].tray
	var soldier: Node3D = guards.models[0].node
	var camera := Camera3D.new()
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.85
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	camera.rotation.x = -PI / 2
	camera.make_current()
	var viewport := camera.get_viewport()
	var manager: ObjectManager = _main.object_manager
	manager.select_objects([])
	await get_tree().physics_frame
	await get_tree().physics_frame
	var at := camera.unproject_position(soldier.global_position)
	var to := camera.unproject_position(soldier.global_position + Vector3(0.10, 0, 0.04))
	var start := tray.global_position
	Boot.motion_canvas(viewport, at)
	Boot.click_canvas(viewport, at, true)
	assert_array(manager.get_selected_objects()).is_equal([tray])
	(
		assert_bool(tray.is_arc_visible())
		. override_failure_message("Show sectors on selection")
		. is_true()
	)
	Boot.motion_canvas(viewport, to, to - at)
	await Boot.settle(get_tree(), 2)
	Boot.click_canvas(viewport, to, false)
	await get_tree().create_timer(0.3).timeout
	assert_float(tray.global_position.distance_to(start)).is_greater(0.08)
	var plain := BattleSim.state_to_plain(BattleSim.capture(armies))
	var core: Object = ClassDB.instantiate("NmlCore")
	var profiles := {guards.unit_id: plain.units[guards.unit_id].profile}
	(
		assert_bool(core.set_game_header({"profiles": profiles, "knobs": {"rules_epoch": 221}}))
		. is_true()
	)
	var handle := int(core.capture_plain(plain))
	assert_int(handle).override_failure_message(str(core.last_error())).is_greater(0)
	var spec := {"unit": guards.unit_id, "mode": "advance", "half_m": Vector2(3, 3), "trace": []}
	var target := tray.global_position + direction * tray.global_basis.x * 0.25
	# Stay just inside the limit even after the camera ray rounds to single precision.
	target += tray.global_basis.z * 0.00001
	target.y = 0.0
	for remaining in [90, 0]:
		if remaining == 0:
			Boot.motion_canvas(viewport, camera.unproject_position(target))
			# push_input emits a motion but leaves the system pointer where it was.
			# Put the intended point under that pointer without warping the desktop.
			var saved := camera.global_position
			var cursor := manager.get_cursor_table_position()
			camera.global_position += Vector3(target.x - cursor.x, 0, target.z - cursor.z)
			camera.force_update_transform()
			camera.reset_physics_interpolation()
			await Boot.settle(get_tree(), 2)
			assert_float(manager.get_cursor_table_position().distance_to(target)).is_less(0.000005)
			manager.begin_rotation_capture()
			manager.step_regiment_cursor_rotation(0.016)
			manager.commit_rotation_capture()
			camera.global_position = saved
			spec.trace = [tray.core_pose()]
			assert_float(rad_to_deg(tray.global_rotation.y)).is_equal_approx(direction * 90, 0.01)
		var reply: Dictionary = core.block_path(handle, spec)
		assert_bool(reply.ok).override_failure_message(reply.reason).is_true()
		assert_float(rad_to_deg(reply.left_rad)).is_equal_approx(remaining, 0.01)
		tray.set("path_preview", reply)
		var label := tray.find_child("TurnRemaining", true, false) as Label3D
		assert_object(label).is_not_null()
		if label != null:
			assert_bool(label.is_visible_in_tree()).is_true()
			assert_str(label.text).is_equal("%d°" % remaining)
			assert_bool(label.modulate.r > label.modulate.g).is_equal(remaining == 0)
	core.release(handle)
	var empty := camera.unproject_position(start - Vector3.RIGHT * 0.18)
	Boot.motion_canvas(viewport, empty)
	Boot.click_canvas(viewport, empty, true)
	Boot.click_canvas(viewport, empty, false)
	await Boot.settle(get_tree(), 2)
	assert_bool(tray.is_arc_visible()).is_false()
	var hidden := tray.find_child("TurnRemaining", true, false) as Label3D
	assert_bool(hidden != null and hidden.is_visible_in_tree()).is_false()
