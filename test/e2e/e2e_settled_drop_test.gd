extends GdUnitTestSuite
## A human drops a 32 mm base next to another one. The table snaps a near miss
## to contact or pushes an overlap back out before it spends the move.

const INCH := 0.0254
const START := -10.0

var _table: SkirmishTable
var _unit: GameUnit
var _foe: GameUnit
var _enforce: bool


func before_test() -> void:
	_enforce = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforce
	if _table != null:
		_table.teardown()


func _start(gap: float, seat := "H", system := "gf", count := 1, rules := [], pitch := 1.8, z_center := 0.0) -> void:
	_table = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_table.main.object_manager._network_manager = _table.net
	GraphicsSettings.enforce_movement_limit = true
	_unit = _table.unit(system, 1, "Scout", count, 3, START, 0.0, {}, rules)
	if not rules.is_empty():
		_unit.unit_properties["faction_folder"] = "custodian_brothers"
	for i in count:
		(_unit.models[i] as ModelInstance).node.global_position.z = (
			(i - (count - 1) * 0.5) * pitch + z_center
		) * INCH
	_foe = _table.unit(system, 2, "Foe", 1, 3, START + gap + 0.032 / INCH, 0.0)
	assert_bool(await _table.start(_unit)).is_true()


func _x() -> float:
	return (_unit.models[0] as ModelInstance).node.global_position.x / INCH


func _miniatures() -> void:
	for m: ModelInstance in _unit.models:
		m.node.add_to_group("miniature")


func _placements() -> Array:
	var tape: Array = CoreActivation._sessions[_unit.unit_id]["transcript"]
	return tape.filter(func(e: Dictionary) -> bool: return e["t"] == "placed")


func _check_placement() -> void:
	var rows := _placements()
	assert_int(rows.size()).is_equal(1)
	var trail: PackedVector2Array = rows[0]["trails"][0]
	assert_float(rows[0]["positions"][0].x / INCH).is_equal_approx(_x(), 0.001)
	assert_float(trail[-1].x / INCH).is_equal_approx(_x(), 0.001)


func _cost_in(model_index: int) -> float:
	var nid := int((_unit.models[model_index] as ModelInstance).node.get_meta("network_id"))
	for e: Dictionary in _table.main.move_trails.ledger.entries:
		if int(e["model"]) == nid:
			return float(e["inches"])
	return -1.0


func test_contact_is_the_one_placement_on_the_wire_and_after_undo() -> void:
	await _start(2.0, "O")
	await _table.walk(_unit, 1.7, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_equal_approx(START + 2.0, 0.01)
	_check_placement()
	var batches := _table.net.wire.filter(
		func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "move_objects_batch_networked"
	)
	assert_bool(batches.is_empty()).is_false()
	assert_float(batches[-1].p.a[0][1] / INCH).is_equal_approx(_x(), 0.001)
	await _table.walk(_unit, -1.5, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_equal_approx(START + 0.5, 0.02)
	_table.main.undo_manager.undo_for(_table.net.get_my_peer_id())
	assert_float(_x()).is_equal_approx(START + 2.0, 0.01)
	_check_placement()
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_ending_a_group_move_keeps_the_middle_model_out_of_overlap() -> void:
	await _start(1.5, "H", "gf", 3)
	await _table.walk(_unit, 2.0, 0.0, CoreActivation.CAP_ADVANCE)
	var settled := _unit.models.map(
		func(m: ModelInstance) -> Vector3: return m.node.global_position
	)
	assert_float(settled[1].x / INCH).is_equal_approx(START + 1.5, 0.01)
	assert_int(_placements().size()).is_equal(1)
	for i in settled.size():
		assert_vector(_placements()[0]["positions"][i]).is_equal_approx(
			settled[i], Vector3.ONE * 0.0001
		)
	await _table.end(_unit)
	for i in settled.size():
		var at: Vector3 = (_unit.models[i] as ModelInstance).node.global_position
		assert_vector(at).is_equal_approx(settled[i], Vector3.ONE * 0.0001)


func test_snap_past_the_limit_tries_a_shorter_walk() -> void:
	await _start(6.25, "S", "gff")
	await _table.walk(_unit, 5.95, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_between(START + 5.735, START + 5.751)
	_check_placement()
	assert_str("\n".join(_table.lines)).not_contains("Drop refused.")
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_snap_past_the_limit_with_a_miniature_tries_a_shorter_walk() -> void:
	await _start(6.25, "S", "gff")
	_miniatures()
	await _table.walk(_unit, 5.95, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_between(START + 5.735, START + 5.751)
	assert_float(_cost_in(0)).override_failure_message("cost: %s" % [_cost_in(0)]).is_equal_approx(5.74, 0.02)
	assert_int(_placements().size()).is_equal(1)
	_check_placement()
	assert_str(_table.main.distance_label.text).override_failure_message("label: %s" % [_table.main.distance_label.text]).is_equal("5.7\"")
	assert_str("\n".join(_table.lines)).not_contains("Drop refused.")
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_snap_past_the_limit_with_a_second_miniature_beside_it_tries_a_shorter_walk() -> void:
	await _start(6.25, "S", "gff", 2, [], 1.8, 0.9)
	_miniatures()
	await _table.walk(_unit, 5.95, 0.0, CoreActivation.CAP_ADVANCE)
	assert_int(_placements().size()).is_equal(1)
	var row: Dictionary = _placements()[0]
	for i in _unit.models.size():
		var at: Vector3 = (_unit.models[i] as ModelInstance).node.global_position
		var at_x: float = at.x / INCH
		var at_z: float = at.z / INCH
		assert_float(at_x).override_failure_message("model %d final x: %s" % [i, at_x]).is_between(START + 5.735, START + 5.751)
		assert_float(at_z).override_failure_message("model %d final z: %s" % [i, at_z]).is_equal_approx(i * 1.8, 0.001)
		assert_float(_cost_in(i)).override_failure_message("model %d cost: %s" % [i, _cost_in(i)]).is_equal_approx(5.74, 0.02)
		var trail: PackedVector2Array = row["trails"][i]
		var want := [Vector2(START, i * 1.8), Vector2(at_x, at_z)]
		assert_int(trail.size()).override_failure_message("model %d trail: %s" % [i, trail]).is_equal(want.size())
		for j in want.size():
			var got := Vector2(trail[j].x / INCH, trail[j].y / INCH)
			assert_float(got.x).override_failure_message("model %d point %d x: %s (trail %s)" % [i, j, got, trail]).is_equal_approx((want[j] as Vector2).x, 0.001)
			assert_float(got.y).override_failure_message("model %d point %d z: %s (trail %s)" % [i, j, got, trail]).is_equal_approx((want[j] as Vector2).y, 0.001)
	assert_str(_table.main.distance_label.text).override_failure_message("label: %s" % [_table.main.distance_label.text]).is_equal("5.7\"")
	assert_str("\n".join(_table.lines)).not_contains("Drop refused.")
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_no_shorter_landing_outside_the_snap_restores_the_drop() -> void:
	await _start(6.25)
	await _table.walk(_unit, 5.7, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_equal_approx(START + 5.7, 0.01)
	await _table.walk(_unit, 0.25, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_equal_approx(START + 5.7, 0.01)
	_check_placement()
	assert_str("\n".join(_table.lines)).contains("Drop refused.")
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_overlap_pushed_back_inside_the_floor_stays_a_hold_at_end() -> void:
	await _start(0.03)
	await _table.walk(_unit, 0.45, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_equal_approx(START, 0.1)
	assert_array(_placements()).is_empty()
	assert_bool(_unit.unit_properties.has("moved_round")).is_false()
	await _table.end(_unit)
	assert_bool(SoloHarness.unit_held(_table.main, _unit)).is_true()
	assert_float(_x()).is_equal_approx(START, 0.1)


func test_rush_cannot_search_past_one_base_and_an_inch() -> void:
	_table = await SkirmishTable.boot(self, "H")
	GraphicsSettings.enforce_movement_limit = true
	_unit = _table.unit("gf", 1, "Scout", 10, 3, START, 0.0)
	for i in 10:
		(_unit.models[i] as ModelInstance).node.global_position.z = (i - 4.5) * 1.8 * INCH
	# The tank pushes the last base to 12.35 inches throughout the search window.
	var tank := _table.unit("gf", 2, "Tank", 1, 3, START + 12.35 - 0.096 / INCH, 8.1)
	tank.unit_properties["base_size_round"] = 160
	var others := _table.unit("gf", 2, "Foe", 89, 3, 10.0, 0.0)
	for i in 89:
		(others.models[i] as ModelInstance).node.global_position = (
			Vector3(8.0 + (i % 9) * 1.6, 0.0, -8.0 + floori(i / 9.0) * 1.6) * INCH
		)
	assert_bool(await _table.start(_unit)).is_true()
	await _table.walk(_unit, 11.95, 0.0, CoreActivation.CAP_RUSH)
	assert_float(_x()).is_equal_approx(START, 0.001)
	assert_int(_placements().size()).is_equal(0)
	assert_str("\n".join(_table.lines)).contains("Drop refused.")
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_undo_shortened_landing_restores_the_whole_allowance() -> void:
	await _start(6.25, "O")
	await _table.walk(_unit, 5.95, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_between(START + 5.735, START + 5.751)
	_check_placement()
	var log_text := "\n".join(_table.lines)
	assert_int(log_text.count("Move shortened.")).is_equal(1)
	assert_str(log_text).contains('the Advance allowance is 6.0". Move shortened.')
	_table.main.undo_manager.undo_for(_table.net.get_my_peer_id())
	assert_float(_x()).is_equal_approx(START, 0.001)
	assert_array(_placements()).is_empty()
	await _table.walk(_unit, -6.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_equal_approx(START - 6.0, 0.001)
	_check_placement()
	CoreActivation.close_session(_table.main, _unit.unit_id)


func _click() -> void:
	var moved: int = _unit.unit_properties.get("moved_round", -1)
	var om: Node3D = _table.main.object_manager
	var node: Node3D = (_unit.models[0] as ModelInstance).node
	om._deselect_all()
	om._add_to_selection(node)
	var camera := _table.main.get_viewport().get_camera_3d() as Camera3D
	om._start_dragging(camera.unproject_position(node.global_position))
	om._stop_dragging()
	await _table.runner.simulate_frames(3)
	assert_float(_x()).is_equal_approx(START, 0.001)
	if CoreActivation.session_open(_unit.unit_id):
		assert_array(_placements()).is_empty()
	assert_int(_unit.unit_properties.get("moved_round", -1)).is_equal(moved)


func test_turn_with_r_during_a_grab_keeps_the_chosen_facing(
	tray: bool, test_parameters := [[false], [true]]
) -> void:
	await _start(10.0, "O")
	var om: Node3D = _table.main.object_manager
	var node: Node3D = _unit.models[0].node
	if tray:
		var army = _table.main.opr_army_manager
		node = army.restore_regiment(_unit, 1, node.global_position, 0.0).tray
	var start := node.global_position
	var initial := node.rotation.y
	var camera := _table.main.get_viewport().get_camera_3d() as Camera3D
	var motion := InputEventMouseMotion.new()
	motion.position = camera.unproject_position(start + Vector3.RIGHT * 0.1)
	_table.main.get_viewport().push_input(motion, true)
	om._deselect_all()
	om._add_to_selection(node)
	om._start_dragging(camera.unproject_position(start))
	assert_bool(node.has_meta("drag_lift")).is_true()
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.pressed = true
	om._unhandled_input(key)
	om._process(0.2)
	key.pressed = false
	om._unhandled_input(key)
	var chosen := node.rotation.y
	assert_float(absf(chosen - initial)).is_greater(0.001)
	if tray:
		node.global_position.z += 0.05 * INCH
	om._stop_dragging()
	await _table.runner.simulate_frames(3)
	assert_vector(node.global_position).is_equal(start)
	assert_float(node.rotation.y).is_equal(chosen)
	assert_array(_placements()).is_empty()
	var rotations := _table.net.wire.filter(
		func(f: Dictionary) -> bool:
			return f.t == "rpc" and f.p.m == "rotate_objects_batch_networked"
	)
	assert_array(rotations).is_not_empty()
	if not rotations.is_empty():
		assert_float(rotations[-1].p.a[0][1]).is_equal(chosen)
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_two_bases_nudged_into_a_third_return_to_their_pose(
	inches: float, seat: String, test_parameters := [[0.05, "H"], [0.09, "O"]]
) -> void:
	await _start(10.0, seat, "gf", 3, [], 0.032 / INCH + 0.005)
	var om: Node3D = _table.main.object_manager
	var camera := _table.main.get_viewport().get_camera_3d() as Camera3D
	var first: Node3D = _unit.models[0].node
	var middle: Node3D = _unit.models[1].node
	var last: Node3D = _unit.models[2].node
	var starts := [first.global_position, middle.global_position]
	var turns := [first.rotation.y, middle.rotation.y]
	om._deselect_all()
	om._add_to_selection(first)
	om._add_to_selection(middle)
	om._start_dragging(camera.unproject_position(first.global_position))
	for node: Node3D in [first, middle]:
		node.global_position.z += inches * INCH
	assert_float(last.global_position.z - middle.global_position.z).is_less(0.032)
	om._stop_dragging()
	await _table.runner.simulate_frames(3)
	assert_float(last.global_position.z - middle.global_position.z).is_greater(0.032)
	assert_array([first.global_position, middle.global_position]).is_equal(starts)
	assert_array([first.rotation.y, middle.rotation.y]).is_equal(turns)
	if seat == "O":
		var moves := _table.net.wire.filter(
			func(f: Dictionary) -> bool:
				return f.t == "rpc" and f.p.m == "move_objects_batch_networked"
		)
		assert_array(moves).is_not_empty()
		if not moves.is_empty():
			var batch: Array = moves[-1].p.a[0]
			for i in 2:
				var pos := 4 * i + 1
				assert_vector(Vector3(batch[pos], batch[pos + 1], batch[pos + 2])).is_equal(
					starts[i]
				)
	assert_array(_placements()).is_empty()
	await _table.walk(_unit, 1.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x()).is_equal_approx(START + 1.0, 0.001)
	_check_placement()
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_click_beside_an_enemy_does_not_move_into_contact() -> void:
	await _start(0.3)
	await _click()
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_click_after_shooting_does_not_report_a_refused_move() -> void:
	await _start(0.3)
	_unit.unit_properties["shot_round"] = _table.main.opr_army_manager.current_round
	await _click()
	assert_str("\n".join(_table.lines)).not_contains("has already shot")
	CoreActivation.close_session(_table.main, _unit.unit_id)


func test_click_after_shooting_keeps_the_hit_and_run_step() -> void:
	await _start(10.0, "H", "gf", 1, ["Hit & Run Shooter"])
	var round_no: int = _table.main.opr_army_manager.current_round
	_table.main.seed_tray_rng(1)
	# Resolve the volley and keep the shooter's turn open for the step.
	assert_bool(await CoreActivation.human_shoot(_table.main, _unit, _foe)).is_true()
	assert_object(CoreActivation.last_target).is_same(_foe)
	_unit.unit_properties["shot_round"] = round_no
	await CoreActivation.end(_table.main, _unit)
	(_foe.models[0] as ModelInstance).node.global_position.x = (START + 0.3) * INCH + 0.032
	await _click()
	assert_int(_unit.unit_properties.get("hit_and_run_round", -1)).is_equal(-1)
	await _table.walk(_unit, -1.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_int(_unit.unit_properties.get("hit_and_run_round", -1)).is_equal(round_no)
	assert_float(_x()).is_equal_approx(START - 1.0, 0.001)
	CoreActivation.close_session(_table.main, _unit.unit_id)


func _deploy_pair() -> void:
	_table = await SkirmishTable.boot(self, "O")
	_table.net.human_slots = [1, 2]
	_table.main.object_manager._network_manager = _table.net
	_table.main.object_manager.host_free_move = false
	_table.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_unit = _table.unit("gf", 1, "Scout", 2, 3, START, 0.0)


func _shortcut(code: Key, shift := false, pressed := true) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.ctrl_pressed = not shift
	key.shift_pressed = shift
	key.pressed = pressed
	_table.main.call("_unhandled_key_input", key)


# Route the outgoing calls through the usual receive door on a second set of pieces.
func _replay_moves(remote: ObjectManager, receiver: Node) -> void:
	var local: ObjectManager = _table.main.object_manager
	local.name = "Local"
	remote.name = "ObjectManager"
	for frame in _table.net.wire:
		if frame.t == "rpc" and frame.p.m in ["move_object_networked", "move_objects_batch_networked"]:
			receiver.callv(frame.p.m, frame.p.a)
	_table.net.wire.clear()
	remote.name = "Remote"
	local.name = "ObjectManager"


func test_unlock_during_drag_keeps_first_base_fixed_on_both_tables_and_undo() -> void:
	await _deploy_pair()
	var om: Node3D = _table.main.object_manager
	var fixed: Node3D = _unit.models[0].node
	var moving: Node3D = _unit.models[1].node
	var start := fixed.global_position
	var pickup := start + Vector3.RIGHT * 0.06
	fixed.reparent(om)
	moving.reparent(om)
	moving.global_position = pickup
	var receiver: Node = auto_free(preload("res://scripts/network_manager.gd").new())
	add_child(receiver)
	var remote := ObjectManager.new()
	remote.name = "Remote"
	_table.main.add_child(remote)
	var other_fixed := remote.spawn_miniature(start, false, fixed.get_meta("network_id"))
	var other_moving := remote.spawn_miniature(pickup, false, moving.get_meta("network_id"))
	om.set_object_locked(fixed, true)
	om._deselect_all()
	om._add_to_selection(fixed)
	om._add_to_selection(moving)
	var camera := _table.main.get_viewport().get_camera_3d() as Camera3D
	om._start_dragging(camera.unproject_position(pickup))
	assert_bool(fixed.has_meta("drag_lift")).is_false()
	assert_bool(moving.has_meta("drag_lift")).is_true()
	receiver.sync_object_lock(fixed.get_meta("network_id"), false)
	assert_bool(om.is_object_locked(fixed)).is_false()
	moving.global_position.x = start.x + 0.029
	var preview: Dictionary = om.preview_drop_landing()
	assert_array(preview.keys()).is_equal([moving])
	assert_float(preview[moving].x - start.x).is_equal_approx(0.032, 0.0001)
	om._stop_dragging()
	await get_tree().create_timer(0.3).timeout
	_replay_moves(remote, receiver)
	assert_vector(fixed.global_position).is_equal(start)
	assert_vector(other_fixed.global_position).is_equal(start)
	assert_vector(moving.global_position).is_equal(preview[moving])
	assert_vector(other_moving.global_position).is_equal(moving.global_position)
	_shortcut(KEY_Z)
	_replay_moves(remote, receiver)
	for pawn in [fixed, other_fixed]:
		assert_vector(pawn.global_position).is_equal(start)
	for pawn in [moving, other_moving]:
		assert_vector(pawn.global_position).is_equal(pickup)


func test_turn_and_broadcast_only_the_owners_models(
	shift: bool, test_parameters := [[false], [true]]
) -> void:
	await _deploy_pair()
	_foe = _table.unit("gf", 2, "Foe", 1, 3, 5.0, 0.0)
	var own: Node3D = _unit.models[0].node
	var foreign: Node3D = _foe.models[0].node
	var om: Node3D = _table.main.object_manager
	own.rotation.y = 0.44
	foreign.rotation.y = 0.44
	om._deselect_all()
	om._add_to_selection(foreign)
	om._add_to_selection(own)
	_table.net.wire.clear()
	_shortcut(KEY_R, shift)
	if shift:
		_table.main.call("_process", 0.2)
	_shortcut(KEY_R, shift, false)
	assert_float(foreign.rotation.y).is_equal_approx(0.44, 0.0001)
	assert_float(absf(own.rotation.y - 0.44)).is_greater(0.01)
	var sent := false
	for frame in _table.net.wire:
		if frame.t == "rpc" and frame.p.m == "rotate_object_networked":
			sent = true
			assert_array(frame.p.a).is_equal([own.get_meta("network_id"), own.rotation.y])
		if frame.t == "rpc" and frame.p.m == "rotate_objects_batch_networked":
			sent = true
			assert_array(frame.p.a[0]).is_equal([own.get_meta("network_id"), own.rotation.y])
		if frame.t == "rpc" and frame.p.m == "move_objects_batch_networked":
			assert_int(frame.p.a[0].size()).is_equal(4)
			assert_int(frame.p.a[0][0]).is_equal(own.get_meta("network_id"))
	assert_bool(sent).is_true()
	_shortcut(KEY_Z)
	assert_float(own.rotation.y).is_equal_approx(0.44, 0.0001)
	assert_float(foreign.rotation.y).is_equal_approx(0.44, 0.0001)


func _check_no_turn_sent() -> void:
	for frame in _table.net.wire:
		if frame.t == "rpc":
			assert_bool(frame.p.m in [
				"move_objects_batch_networked", "rotate_objects_batch_networked", "rotate_object_networked"
			]).is_false()


func test_held_turn_stops_after_lock_and_box_reselection() -> void:
	await _deploy_pair()
	var om: Node3D = _table.main.object_manager
	var pawn: Node3D = _unit.models[0].node
	pawn.reparent(om)
	pawn.add_to_group("selectable")
	pawn.rotation.y = 0.44
	om.select_objects([pawn])
	var turn := InputEventAction.new()
	turn.action = "rotate_object"
	turn.pressed = true
	om.call("_unhandled_input", turn)
	assert_array(om.rotation_objects()).is_equal([pawn])
	var lock := InputEventKey.new()
	lock.keycode = KEY_L
	lock.pressed = true
	_table.main.call("_unhandled_key_input", lock)
	assert_bool(om.is_object_locked(pawn)).is_true()
	assert_array(om.get_selected_objects()).is_empty()
	var camera := om.get_viewport().get_camera_3d()
	var pos := camera.unproject_position(pawn.global_position)
	om._start_box_selection(pos - Vector2(8, 8), false)
	om._update_box_selection(pos + Vector2(8, 8))
	om._finish_box_selection(false)
	assert_array(om.get_selected_objects()).is_equal([pawn])
	_table.net.wire.clear()
	var cursor := camera.unproject_position(pawn.global_position + Vector3.RIGHT * 0.1)
	preload("res://test/e2e/e2e_boot.gd").motion_canvas(om.get_viewport(), cursor)
	om.call("_process", 0.2)
	turn.pressed = false
	om.call("_unhandled_input", turn)
	assert_float(pawn.rotation.y).is_equal_approx(0.44, 0.0001)
	_check_no_turn_sent()


func test_guest_group_turn_stops_when_host_revokes_free_move() -> void:
	await _deploy_pair()
	_table.net.my_slot = 2
	_table.net.is_host = false
	var pawn: Node3D = _unit.models[0].node
	_table.main.call("_apply_free_move", true)
	_table.main.object_manager.select_objects([pawn])
	_shortcut(KEY_R, true)
	_table.main.call("_process", 0.2)
	var allowed := pawn.rotation.y
	assert_float(absf(allowed)).is_greater(0.01)
	_table.main.call("_apply_free_move", false)
	_table.net.wire.clear()
	_table.main.call("_process", 0.2)
	_shortcut(KEY_R, true, false)
	assert_float(pawn.rotation.y).is_equal_approx(0.0, 0.0001)
	_check_no_turn_sent()


func test_group_turn_sends_the_final_place_after_deselection() -> void:
	await _deploy_pair()
	var om: Node3D = _table.main.object_manager
	var pivot: Node3D = _unit.models[0].node
	var pawn: Node3D = _unit.models[1].node
	var start := pawn.global_position
	om.select_objects([pivot, pawn])
	_shortcut(KEY_R, true)
	_table.main.call("_process", 0.2)
	var end := pawn.global_position
	assert_bool(end.is_equal_approx(start)).is_false()
	om.select_objects([])
	_table.net.wire.clear()
	_shortcut(KEY_R, true, false)
	var moves := _table.net.wire.filter(
		func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "move_objects_batch_networked"
	)
	assert_int(moves.size()).is_equal(1)
	if not moves.is_empty():
		assert_array(moves[0].p.a[0]).is_equal([pawn.get_meta("network_id"), end.x, end.y, end.z])


func test_group_turn_releases_between_sends(pair: bool, test_parameters := [[false], [true]]) -> void:
	await _deploy_pair()
	var pivot: Node3D = _unit.models[0].node
	var other: Node3D = _unit.models[1].node
	other.global_position = pivot.global_position + Vector3.RIGHT * 0.1
	_table.main.object_manager.select_objects([pivot, other] if pair else [pivot])
	_shortcut(KEY_R, true)
	if pair:
		_table.main.call("_process", 0.2)
	_table.net.wire.clear()
	var before := pivot.rotation.y
	_table.main.call("_process", 0.05)
	_shortcut(KEY_R, true, false)
	assert_float(absf(pivot.rotation.y - before)).is_equal_approx(deg_to_rad(4.5), 0.0001)
	var turns := []
	var moves := []
	for frame in _table.net.wire:
		if frame.t == "rpc" and frame.p.m == "rotate_objects_batch_networked":
			turns.append_array(frame.p.a[0])
		if frame.t == "rpc" and frame.p.m == "move_objects_batch_networked":
			moves.append_array(frame.p.a[0])
	var expected := [pivot.get_meta("network_id"), pivot.rotation.y]
	if pair:
		expected.append_array([other.get_meta("network_id"), other.rotation.y])
		var pos := other.global_position
		assert_array(moves).is_equal([other.get_meta("network_id"), pos.x, pos.y, pos.z])
	assert_array(turns).is_equal(expected)
