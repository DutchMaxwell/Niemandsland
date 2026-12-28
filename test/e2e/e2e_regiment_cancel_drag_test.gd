extends GdUnitTestSuite
## Real list import, card clicks, drag and pivot. Online, capture the wire and
## deliver Cancel to the real receiver while the block is away from its start.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const INCH := 0.0254
const POSE_MESSAGES := [
	"move_object_networked",
	"rotate_object_networked",
	"move_objects_batch_networked",
	"rotate_objects_batch_networked",
	"sync_regiment_pose",
]

var _table: SkirmishTable
var _unit: GameUnit
var _tray: RegimentTray
var _camera: Camera3D
var _manager: ObjectManager
var _enforced: bool


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforced
	if _table != null:
		if is_instance_valid(_table.main) and _table.net != null:
			Reserve.connect_drag_owner(_table.main, _table.real_net())
		_table.teardown()


func _setup(role: String, opponent := false) -> void:
	_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var seat := 2 if role == "guest" else 1
	_table = await SkirmishTable.boot(self, {"solo": "S", "hotseat": "H"}.get(role, "O"))
	_table.need_epoch(222)
	var main := _table.main
	_manager = main.object_manager
	main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	if _table.net != null:
		_table.net.is_host = role == "host"
		_table.net.my_slot = seat
		_table.net.peer_to_slot = {1: 1, 43: 2}
		Reserve.connect_drag_owner(main, _table.net)
	var guards := {
		"id": "guards", "selectionId": "a", "name": "Guards", "size": 10, "bases": {"square": "25"}
	}
	var hero := {
		"id": "captain",
		"selectionId": "b",
		"joinToUnit": "a",
		"name": "Captain",
		"size": 1,
		"bases": {"square": "25"},
		"rules": ["Hero", "Tough(3)"]
	}
	var army := await _table.import_data(
		{"gameSystem": "aofr", "name": "Patrol", "units": [guards, hero]}, seat
	)
	if opponent:  # Keep the round open when the guards finish.
		await _table.import_data({"gameSystem": "aofr", "name": "Watch", "units": [guards]}, 2)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	_unit = main.opr_army_manager.unit_to_game_unit[army.units[0]]
	_tray = main.opr_army_manager.regiments[_unit.unit_id].tray
	SoloHarness.turn_to(main, seat)
	_manager.select_objects([])
	_camera = Camera3D.new()
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	main.add_child(_camera)
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = 2.35
	_camera.global_position = _tray.global_position + Vector3.UP * 1.5
	_camera.global_position.x *= 0.5
	_camera.rotation.x = -PI / 2
	_camera.make_current()
	await Boot.settle(get_tree())
	await _drag(Vector3.LEFT * _tray.global_position.x)
	assert_float(absf(_tray.global_position.x)).is_less(0.005)
	_camera.size = 0.85
	_camera.global_position = _tray.global_position + Vector3.UP * 1.5
	main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_manager.select_objects([])
	await Boot.settle(get_tree())


func _card(label: String) -> void:
	_table.main.unit_dock.present_unit(_unit)
	await get_tree().create_timer(0.3).timeout
	for button: Button in _table.main.unit_dock.find_children("*", "Button", true, false):
		if (
			button.text == label
			and button.is_visible_in_tree()
			and not button.is_queued_for_deletion()
		):
			var at := button.get_global_rect().get_center()
			var view := button.get_viewport()
			Boot.motion_canvas(view, at)
			Boot.click_canvas(view, at, true)
			Boot.click_canvas(view, at, false)
			await Boot.settle(get_tree())
			return
	assert_bool(false).override_failure_message("Missing %s button" % label).is_true()


func _drag(delta: Vector3) -> void:
	var viewport := _camera.get_viewport()
	var soldier: Node3D = _unit.models[0].node
	var at := _camera.unproject_position(soldier.global_position)
	var to := _camera.unproject_position(soldier.global_position + delta)
	Boot.motion_canvas(viewport, at)
	Boot.click_canvas(viewport, at, true)
	assert_array(_manager.get_selected_objects()).is_equal([_tray])
	Boot.motion_canvas(viewport, to, to - at)
	await Boot.settle(get_tree(), 2)
	Boot.click_canvas(viewport, to, false)
	await get_tree().create_timer(0.3).timeout


func _pivot() -> void:
	# Synthetic motion does not warp the system pointer. Aim its ray with the camera.
	var target := _tray.global_position + (_tray.global_basis.x + _tray.global_basis.z) * 0.15
	var saved := _camera.global_position
	var cursor := _manager.get_cursor_table_position()
	_camera.global_position += Vector3(target.x - cursor.x, 0, target.z - cursor.z)
	_camera.force_update_transform()
	_camera.reset_physics_interpolation()
	await Boot.settle(get_tree(), 2)
	_manager.begin_rotation_capture()
	_manager.step_regiment_cursor_rotation(0.2)
	_manager.commit_rotation_capture()
	_camera.global_position = saved
	await Boot.settle(get_tree())


func _check_block(pose: Transform3D, slots: Dictionary) -> void:
	assert_float(_tray.global_position.distance_to(pose.origin)).is_less(0.001)
	assert_float(_tray.global_basis.z.angle_to(pose.basis.z)).is_less(0.001)
	for member: Node3D in slots:
		assert_bool(member.get_parent() == _tray).is_true()
		assert_bool(member.transform.is_equal_approx(slots[member])).is_true()


func test_cancel_then_repeat_walk(
	role: String,
	# gdlint: ignore=unused-argument
	test_parameters := [["host"], ["guest"], ["hotseat"], ["solo"]]
) -> void:
	await _setup(role)
	var start := _tray.global_transform
	var ledger := _table.main.move_trails.ledger as MoveLedger
	var before := ledger.entries_for_unit(_unit.unit_id).duplicate(true)
	var slots := {}
	for member in _unit.get_alive_models_with_attached():
		slots[member.node] = member.node.transform
	assert_int(_unit.get_attached_heroes().size()).is_equal(1)
	assert_int(slots.size()).is_equal(11)
	await _card("Activate")
	assert_bool(CoreActivation.session_open(_unit.unit_id)).is_true()
	_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _drag(start.basis.z * (2.0 * INCH))
	_check_block(start.translated(start.basis.z * (2.0 * INCH)), slots)
	await _drag(start.basis.z * (3.0 * INCH))
	var walked := start.translated(start.basis.z * (5.0 * INCH))
	_check_block(walked, slots)
	assert_int(ledger.entries_for_unit(_unit.unit_id).size()).is_greater(before.size())
	await _pivot()
	assert_float(_tray.global_basis.z.angle_to(start.basis.z)).is_equal_approx(PI / 4.0, 0.001)
	if _table.net != null:
		_table.net.wire.clear()
	await _card("Cancel")
	assert_bool(CoreActivation.session_open(_unit.unit_id)).is_false()
	_check_block(start, slots)
	assert_array(ledger.entries_for_unit(_unit.unit_id)).is_equal(before)
	var moves := []
	if _table.net != null:
		for frame: Dictionary in _table.net.wire:
			if frame.t == "rpc" and frame.p.m in POSE_MESSAGES:
				moves.append(frame.p)
		assert_array(moves.map(func(p: Dictionary): return p.m)).is_equal(["sync_regiment_pose"])
		if moves.size() == 1 and moves[0].m == "sync_regiment_pose":
			assert_str(moves[0].a[0]).is_equal(_unit.unit_id)
			assert_int(moves[0].a[3].size()).is_equal(3 * slots.size())
			assert_array(moves[0].a[3]).is_equal(_tray.member_offsets())
	await _card("Activate")
	assert_bool(CoreActivation.session_open(_unit.unit_id)).is_true()
	_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _drag(start.basis.z * (8.0 * INCH))
	_check_block(start.translated(start.basis.z * (6.0 * INCH)), slots)
	if _table.net != null:
		await _pivot()
		for packet: Dictionary in moves:
			_table.real_net().callv(packet.m, packet.a)
		_check_block(start, slots)
	await _card("Cancel")
	_check_block(start, slots)


func test_reopen_finished_block_and_cancel() -> void:
	await _setup("hotseat", true)
	var round_before: int = _table.main.opr_army_manager.current_round
	var ledger := _table.main.move_trails.ledger as MoveLedger
	var slots := {}
	for member in _unit.get_alive_models_with_attached():
		slots[member.node] = member.node.transform
	await _card("Activate")
	_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var start := _tray.global_transform
	await _drag(start.basis.z * (2.0 * INCH))
	await _pivot()
	var finished := _tray.global_transform
	assert_float(finished.origin.distance_to(start.origin) / INCH).is_equal_approx(2.0, 0.05)
	assert_float(finished.basis.z.angle_to(start.basis.z)).is_equal_approx(PI / 4.0, 0.001)
	await _card("End activation")
	await get_tree().create_timer(0.5).timeout
	assert_bool(CoreActivation.session_open(_unit.unit_id)).is_false()
	assert_int(_table.main.opr_army_manager.current_round).is_equal(round_before)
	assert_bool(_unit.is_activated).is_true()
	var first := ledger.entries_for_unit(_unit.unit_id).duplicate(true)
	assert_array(first).is_not_empty()
	await _table.main.radial_menu_controller.card_toggle_activation(_unit)
	SoloHarness.turn_to(_table.main, 1)
	await _card("Activate")
	assert_bool(CoreActivation.session_open(_unit.unit_id)).is_true()
	_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	_check_block(finished, slots)
	assert_bool(CoreActivation.has_moved(_table.main, _unit)).is_false()
	var rows := CoreActivation.start_rows(_unit)
	assert_int(rows.size()).is_equal(slots.size())
	var paths := CoreActivation.session_trails(_table.main, _unit, {}, true)
	for i in rows.size():
		var at: Vector3 = rows[i][0].global_position
		assert_float(at.distance_to(rows[i][1])).is_less(0.001)
		assert_float(paths[i][0].distance_to(Vector2(at.x, at.z))).is_less(0.001)
	assert_float(_tray.path_preview.get("spent_in", -1.0)).is_equal_approx(0.0, 0.01)
	await _drag(finished.basis.z * (1.0 * INCH))
	assert_float(_tray.path_preview.get("spent_in", -1.0)).is_equal_approx(1.0, 0.05)
	assert_bool(CoreActivation.has_moved(_table.main, _unit)).is_true()
	await _card("Cancel")
	assert_bool(CoreActivation.session_open(_unit.unit_id)).is_false()
	_check_block(finished, slots)
	assert_array(ledger.entries_for_unit(_unit.unit_id)).is_equal(first)
