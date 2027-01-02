extends GdUnitTestSuite
## A block is picked through a real member and dragged as the tray, including on refusal.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const RollOff := preload("res://test/support/roll_off_facade.gd")
const HERO_FRONT := 200  # The core's AoF:R Hero front-row epoch.
const BLOCK_MOVE := AiActRecorder.EPOCH_AOFR_BLOCK_MOVE

var _before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _armies: OPRArmyManager
var _epoch: int
var _enforce: bool
## Rules `_on_table` gives the first army on top: one list for the guards, one for their Hero.
var _extra_rules: Array


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	_enforce = GraphicsSettings.enforce_movement_limit
	_extra_rules = []
	Boot.arm_harness_mode()
	_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)
	_armies = _main.opr_army_manager


func after_test() -> void:
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch
	GraphicsSettings.enforce_movement_limit = _enforce
	Boot.free_stray_root_nodes(get_tree(), _before)


func _list(hero_first: bool, base_mm: int) -> OPRApiClient.OPRArmy:
	var host := {
		"id": "guards", "selectionId": "a", "name": "Guards", "size": 10, "bases": {"square": "25"}
	}
	var hero := {
		"id": "captain",
		"selectionId": "b",
		"joinToUnit": "a",
		"name": "Captain",
		"size": 1,
		"bases": {"square": str(base_mm)},
		"rules": ["Hero", "Tough(3)"]
	}
	var army := _armies.api_client.build_army_offline(
		{
			"gameSystem": "aofr",
			"name": "Patrol",
			"units": [hero, host] if hero_first else [host, hero]
		}
	)
	army.player_id = 1
	return army


func _camera() -> Camera3D:
	var camera := Camera3D.new()
	# The test teleports this camera. Its pointer ray must use the new pose immediately.
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.9
	camera.global_position = Vector3(0, 1.5, 0)
	camera.rotation.x = -PI / 2
	camera.make_current()
	return camera


func _import_block(player: int) -> RegimentTray:
	AiActRecorder.rules_epoch = HERO_FRONT
	var army := _list(false, 25)
	army.player_id = player
	await Import.accept(_main, army)
	var guards := _armies.get_game_unit(army.units[0])
	var tray: RegimentTray = _armies.regiments[guards.unit_id].tray
	var camera := _camera()
	camera.global_position += tray.global_position
	return tray


func _play(level: int) -> void:
	_armies.current_round = 1
	_armies.rules_automation = level
	_armies.game_phase = OPRArmyManager.GamePhase.PLAYING


func _until(what: String, ready: Callable) -> void:
	var deadline := Time.get_ticks_msec() + 8000
	while not ready.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(ready.call()).override_failure_message(what).is_true()


func _down(tray: RegimentTray) -> bool:
	var drop: Tween = tray.get_meta("drop_tween") if tray.has_meta("drop_tween") else null
	return not tray.has_meta("drag_lift") and (drop == null or not drop.is_running())


func _drag(
	tray: RegimentTray,
	drag_m: Vector3,
	turn := false,
	selection: Array = [],
	preview_in := -1.0,
	hold_turn := false,
	detour := false
) -> void:
	var camera: Camera3D = _main.get_viewport().get_camera_3d()
	var pick: Node3D = UnitUtils.get_game_unit(tray).models[0].node
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	var viewport := camera.get_viewport()
	var manager: ObjectManager = _main.object_manager
	# The import panel can still take a click near the centre as it fades out.
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	await _until(
		"Import panel still open", func(): return not get_tree().root.get_children().any(loading)
	)
	manager.select_objects(selection)
	await get_tree().physics_frame
	var at := camera.unproject_position(pick.global_position)
	var origin := camera.project_ray_origin(at)
	var ray := PhysicsRayQueryParameters3D.create(
		origin, origin + camera.project_ray_normal(at) * 3.0
	)
	var space := camera.get_world_3d().direct_space_state
	await _until(
		"Cannot pick the first warrior",
		func(): return space.intersect_ray(ray).get("collider") == pick
	)
	var to := camera.unproject_position(pick.global_position + drag_m)

	Boot.motion_canvas(viewport, at)
	Boot.click_canvas(viewport, at, true)
	assert_array(manager.get_selected_objects()).is_equal(
		[tray] if selection.is_empty() else selection
	)
	if detour:
		var via := camera.unproject_position(pick.global_position + Vector3.RIGHT * 3.0 * INCH_M)
		Boot.motion_canvas(viewport, via, via - at)
		await Boot.settle(get_tree(), 2)
		at = via
	Boot.motion_canvas(viewport, to, to - at)
	if turn:
		manager.begin_rotation_capture()
		manager.step_regiment_cursor_rotation(0.1)
		manager.commit_rotation_capture()
	if hold_turn:
		_remaining(tray, "90°")
		var inches := drag_m.length() / INCH_M
		var outside := at.lerp(to, 0.11 / inches)
		var near := at.lerp(to, 0.09 / inches)
		Boot.motion_canvas(viewport, outside, outside - to)
		await Boot.settle(get_tree(), 2)
		_remaining(tray, "90°")
		Boot.motion_canvas(viewport, near, near - outside)
		await Boot.settle(get_tree(), 2)
		_remaining(tray, "180°")
		var before := tray.rotation.y
		manager.begin_rotation_capture()
		manager.rotate_selected_group(120.0)
		assert_float(absf(angle_difference(before, tray.rotation.y))).is_equal_approx(
			deg_to_rad(120.0), 0.001
		)
		assert_bool(tray.path_preview.ok).is_true()
		_remaining(tray, "0°")
		manager.rotate_selected_group(-120.0)
		manager.commit_rotation_capture()
		_remaining(tray, "180°")
		Boot.motion_canvas(viewport, to, to - near)
		await Boot.settle(get_tree(), 2)
		_remaining(tray, "90°")
	if preview_in >= 0.0:
		assert_float(tray.path_preview.get("spent_in", -1.0)).is_equal_approx(preview_in, 0.07)
		assert_bool(tray.path_preview.get("ok", false)).is_true()
		_remaining(tray, "90°")
		manager.begin_rotation_capture()
		manager.rotate_selected_group(30.0)
		_remaining(tray, "0°")
		assert_float(tray.path_preview.get("left_rad", -1.0)).is_equal_approx(0.0, 0.001)
		manager.rotate_selected_group(-30.0)
		manager.commit_rotation_capture()
		_remaining(tray, "90°")
	Boot.click_canvas(viewport, to, false)
	await _until("Tray did not settle after the drag", func(): return _down(tray))


func _remaining(tray: RegimentTray, text: String) -> void:
	var label := tray.find_child("TurnRemaining", true, false) as Label3D
	assert_object(label).is_not_null()
	if label != null:
		assert_bool(label.is_visible_in_tree()).is_true()
		assert_str(label.text).is_equal(text)


func _same(tray: RegimentTray, pose: Transform3D) -> void:
	assert_vector(tray.global_position).is_equal_approx(pose.origin, Vector3.ONE * 1e-5)
	assert_vector(tray.global_basis.z).is_equal_approx(pose.basis.z, Vector3.ONE * 1e-5)


func _logged(part: String) -> bool:
	for line in _main.battle_log.entries():
		if str(line.text).contains(part):
			return true
	return false


func _transcript_for(guards: GameUnit) -> Array:
	return CoreActivation._sessions[guards.unit_id]["transcript"]


func _placements_for(guards: GameUnit) -> Array:
	return _transcript_for(guards).filter(func(e: Dictionary) -> bool: return e.t == "placed")


func test_close_after_the_regiment_tray_was_freed() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var unit := UnitUtils.get_game_unit(blocks[0])
	_pivot(blocks[0], [30.0])
	var session: Dictionary = CoreActivation._sessions[unit.unit_id]
	var drop_id: int = session.drops.back().id
	_main.object_manager.select_objects([])
	for model in unit.models:
		model.node.reparent(blocks[0].get_parent())
	blocks[0].free()
	CoreActivation.forget_drop(unit, drop_id)
	assert_array(session.get("drops", [])).is_empty()
	CoreActivation.close_session(_main, unit.unit_id)
	assert_bool(CoreActivation.session_open(unit.unit_id)).is_false()


func test_grab_turn_and_tiny_drift_records_only_the_settled_bases(
	epoch: int,
	degrees: float,
	test_parameters := [[199, 45.0], [BLOCK_MOVE, 45.0], [BLOCK_MOVE, 1.0], [BLOCK_MOVE, 109.0]]
) -> void:
	var tray := await _import_block(1)
	var guards := UnitUtils.get_game_unit(tray)
	await _drag(tray, -tray.global_position)
	SoloHarness.start(_main, [2], 1)
	SoloHarness.lesson_paused(_main, true)
	_play(RulesAutomation.Level.AUTOMATIC)
	GraphicsSettings.enforce_movement_limit = true
	AiActRecorder.rules_epoch = epoch
	assert_bool(CoreActivation.open_session(_main, guards)).is_true()
	var manager: ObjectManager = _main.object_manager
	manager.select_objects([tray])
	manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
	var start := tray.global_position
	var initial := tray.rotation.y
	var camera := _main.get_viewport().get_camera_3d()
	camera.global_position = start + Vector3.UP * 1.5
	var aim := start + tray.facing_dir().rotated(Vector3.UP, deg_to_rad(degrees)) * 0.1
	aim.y = 0.0
	Boot.motion_canvas(camera.get_viewport(), camera.unproject_position(aim))
	manager._start_dragging(camera.unproject_position(start))
	assert_bool(tray.has_meta("drag_lift")).is_true()
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.pressed = true
	# R reads the viewport pointer. Aim and turn in one frame, before another motion can move the tray.
	var pointer := manager.get_cursor_table_position()
	camera.global_position += aim - pointer
	assert_vector(manager.get_cursor_table_position()).is_equal_approx(aim, Vector3.ONE * 1e-5)
	manager._unhandled_input(key)
	manager._process(0.2)
	key.pressed = false
	manager._unhandled_input(key)
	var chosen := tray.rotation.y
	assert_float(rad_to_deg(angle_difference(initial, chosen))).is_equal_approx(degrees, 0.1)
	# Only the refusal case advances. An on-the-spot turn counts as Hold.
	tray.global_position.z += (0.15 if degrees > 90.0 else 0.05) * 0.0254
	manager._stop_dragging()
	await _until("Tray did not settle after the turn", func(): return _down(tray))
	assert_vector(tray.global_position).is_equal(start)
	var rows := _placements_for(guards)
	if epoch >= BLOCK_MOVE and degrees > 90.0:
		assert_float(tray.rotation.y).is_equal(initial)
		assert_bool(_logged("one pivot of up to 90 degrees")).is_true()
		assert_bool(_logged("Drop refused")).is_true()
		assert_array(rows).is_empty()
		return
	assert_float(tray.rotation.y).is_equal_approx(chosen, 0.00001)
	assert_bool(_logged("Drop refused")).is_false()
	if epoch < BLOCK_MOVE:
		assert_array(rows).is_empty()
		return
	var models := CoreActivation.drag_models(guards)
	assert_int(models.size()).is_greater_equal(5)
	assert_int(rows.size()).is_equal(1)
	if not rows.is_empty():
		var pose: Dictionary = rows[0].get("pose", {})
		var settled := tray.core_pose()
		assert_vector(pose.anchor).is_equal_approx(settled.anchor, Vector3.ONE * 0.00001)
		assert_float(pose.facing).is_equal_approx(settled.facing, 0.00001)
		assert_int(pose.frontage).is_equal(settled.frontage)
		assert_int(pose.start_models).is_equal(settled.start_models)
		assert_int(rows[0].positions.size()).is_equal(models.size())
		for i in models.size():
			var standing := models[i].node.global_position
			assert_vector(rows[0].positions[i]).is_equal_approx(standing, Vector3.ONE * 0.00001)


func test_wrong_turn_restores_the_tray_and_members_then_manual_walks() -> void:
	var tray := await _import_block(2)
	_play(RulesAutomation.Level.AUTOMATIC)
	var pose := tray.global_transform
	var hero: Node3D = UnitUtils.get_game_unit(tray).get_attached_heroes()[0].models[0].node
	var spot := hero.global_position
	await _drag(tray, Vector3(0.1, 0, 0.06), true)
	_same(tray, pose)
	assert_vector(hero.global_position).is_equal_approx(spot, Vector3.ONE * 1e-5)
	assert_bool(_logged("is not on turn")).is_true()
	_play(RulesAutomation.Level.MANUAL)
	await _drag(tray, Vector3(0.1, 0, 0.06))
	assert_float(tray.global_position.distance_to(pose.origin)).is_greater(0.08)


func test_live_turn_after_a_full_advance_keeps_the_facing_and_the_first_leg(
	pick_up_again: bool,
	dash: bool,
	test_parameters := [[true, false], [false, false], [true, true], [false, true]]
) -> void:
	AiActRecorder.rules_epoch = 199
	var army := _list(false, 25)
	army.units.resize(1)
	await Import.accept(_main, army)
	var guards := _armies.get_game_unit(army.units[0])
	var tray: RegimentTray = _armies.regiments[guards.unit_id].tray
	assert_int(tray.frontage).is_equal(5)
	var camera := _camera()
	await _drag(tray, -tray.global_position)
	SoloHarness.start(_main, [2], 1)
	SoloHarness.lesson_paused(_main, true)
	_play(RulesAutomation.Level.AUTOMATIC)
	GraphicsSettings.enforce_movement_limit = true
	assert_bool(CoreActivation.open_session(_main, guards)).is_true()
	_main.object_manager.select_objects([tray])
	_main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
	var from := tray.global_position
	await _drag(tray, tray.facing_dir() * (6.0 * 0.0254))
	var at := tray.global_position
	assert_float(at.distance_to(from) / 0.0254).is_equal_approx(6.0, 0.01)
	var saved := _placements_for(guards).duplicate(true)
	assert_int(saved.size()).is_equal(1)
	if dash:
		CoreActivation._begin_last_move(_main, guards, 1.0, "Dash", "One inch remains")
		assert_bool(CoreActivation.last_move_open(guards)).is_true()

	# Aim across the front rank. R can turn the selected tray with or without a second pickup.
	camera.global_position = at + Vector3.UP * 1.5
	await Boot.settle(get_tree(), 3)
	var viewport := camera.get_viewport()
	var aim := tray.to_global(Vector3(0.018, 0, 0.018))
	var pick := camera.unproject_position(aim)
	var facing := tray.rotation.y
	Boot.motion_canvas(viewport, pick)
	assert_array(_main.object_manager.get_selected_objects()).is_equal([tray])
	if pick_up_again:
		Boot.click_canvas(viewport, pick, true)
	assert_bool(tray.has_meta("drag_lift")).is_equal(pick_up_again)
	# R reads the display pointer, which stays at the origin on a headless display.
	var pointer: Vector3 = _main.object_manager.get_cursor_table_position()
	camera.global_position += Vector3(aim.x - pointer.x, 0, aim.z - pointer.z)
	await Boot.settle(get_tree(), 2)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	viewport.push_input(key)
	await Boot.settle(get_tree(), 3)
	var chosen := tray.rotation.y
	assert_float(rad_to_deg(angle_difference(facing, chosen))).is_equal_approx(45.0, 0.1)
	assert_array(_placements_for(guards)).is_equal(saved)
	key.pressed = false
	viewport.push_input(key)
	if pick_up_again:
		Boot.click_canvas(viewport, pick, false)
	await Boot.settle(get_tree(), 3)
	assert_vector(tray.global_position).is_equal_approx(at, Vector3.ONE * 1e-5)
	assert_float(tray.rotation.y).is_equal_approx(chosen, 0.00001)
	assert_bool(_logged("Drop refused")).is_false()
	assert_bool(_logged("Dash allowance")).is_false()
	assert_array(_placements_for(guards)).is_equal(saved)
	_main.object_manager.undo_manager.undo()
	await Boot.settle(get_tree(), 3)
	assert_float(tray.rotation.y).is_equal_approx(facing, 0.00001)
	assert_vector(tray.global_position).is_equal_approx(at, Vector3.ONE * 1e-5)
	assert_array(_placements_for(guards)).is_equal(saved)


func test_shot_locks_translation_and_rotation() -> void:
	var tray := await _import_block(1)
	_play(RulesAutomation.Level.MANUAL)
	UnitUtils.get_game_unit(tray).unit_properties.shot_round = _armies.current_round
	var pose := tray.global_transform
	await _drag(tray, Vector3(0.1, 0, 0.06), true)
	_same(tray, pose)
	assert_bool(_logged("has already shot")).is_true()
	var camera: Camera3D = _main.get_viewport().get_camera_3d()
	Boot.motion_canvas(
		_main.get_viewport(), camera.unproject_position(tray.global_position + Vector3.RIGHT * 0.15)
	)
	_main.object_manager.begin_rotation_capture()
	_main.object_manager.step_regiment_cursor_rotation(0.016)
	_main.object_manager.commit_rotation_capture()
	_same(tray, pose)


func test_solo_deployment_refuses_solid_ground_under_a_member() -> void:
	var tray := await _import_block(1)
	# Deployment ignores units on a side tray. Walk onto the table before the contested drop.
	_main.get_viewport().get_camera_3d().size = 3.0
	await _drag(tray, -tray.global_position)
	assert_vector(tray.global_position).is_equal_approx(Vector3.ZERO, Vector3.ONE * 0.002)
	SoloHarness.start(_main)
	var roll := RollOff.new(_main)
	roll.set_solo_fsm({"phase": "main"})
	var overlay: Node3D = _main.terrain_overlay
	var pose := tray.global_transform
	var leg := Vector3(0.1, 0, 0.06)
	var pick: Node3D = UnitUtils.get_game_unit(tray).models[0].node
	overlay.grid_cells[overlay.world_to_cell(pick.global_position + leg)] = (
		overlay.TerrainType.CONTAINER
	)
	await _drag(tray, leg)
	_same(tray, pose)
	assert_bool(_logged("the drop goes back")).is_true()
	roll.set_solo_fsm({})


func _second_guard() -> OPRApiClient.OPRUnit:
	var army := _list(false, 25)
	var guard: OPRApiClient.OPRUnit = army.units[0]
	guard.id = "second"
	guard.selection_id = "second"
	guard.name = "Rear Guard"
	return guard


## Use the real drag and batch encoders with two seats and a recording transport.
class DragRoom:
	extends "res://scripts/network_manager.gd"
	var human := true
	var angles := []

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return 1

	func slot_has_human_peer(_slot: int) -> bool:
		return human

	func send_command(kind: String, data: Variant = {}, _peer: int = 0) -> bool:
		if kind == "rpc" and data.m == "rotate_objects_batch_networked":
			angles.append(data.a[0])
		return true


func _network() -> DragRoom:
	var room := DragRoom.new()
	_main.add_child(room)
	preload("res://test/support/reserve_facade.gd").connect_drag_owner(_main, room)
	return room


func test_deployment_respects_the_other_seat_free_move_and_the_computer() -> void:
	var tray := await _import_block(2)
	var room := _network()
	var manager: ObjectManager = _main.object_manager
	var pose := tray.global_transform
	var leg := Vector3.RIGHT * 0.1
	await _drag(tray, leg)
	_same(tray, pose)
	manager.host_free_move = true
	await _drag(tray, leg)
	assert_float(tray.global_position.x - pose.origin.x).is_equal_approx(0.1, 0.002)
	manager.host_free_move = false
	_main.solo_ai_slots = {2: true}
	pose = tray.global_transform
	await _drag(tray, leg)
	_same(tray, pose)
	room.human = false
	await _drag(tray, leg)
	assert_float(tray.global_position.x - pose.origin.x).is_equal_approx(0.1, 0.002)


func test_refused_drop_sends_the_original_facing_after_the_live_turn() -> void:
	var tray := await _import_block(1)
	var room := _network()
	_play(RulesAutomation.Level.MANUAL)
	UnitUtils.get_game_unit(tray).unit_properties.shot_round = _armies.current_round
	var pose := tray.global_transform
	var yaw := tray.rotation.y
	await _drag(tray, Vector3(0.1, 0, 0.06), true)
	_same(tray, pose)
	assert_int(room.angles.size()).is_greater_equal(2)
	if not room.angles.is_empty():
		assert_float(absf(room.angles.front()[1] - yaw)).is_greater(0.01)
		assert_array(room.angles.back()).is_equal([tray.get_meta("network_id"), yaw])


func test_loose_unit_in_the_selection_can_refuse_a_drop_or_pivot(
	pivot: bool, test_parameters := [[false], [true]]
) -> void:
	var army := _list(false, 25)
	var second := await _second_guard()
	second.game_system = "aof"
	army.units.append(second)
	await Import.accept(_main, army)
	_camera().size = 3.0
	var guard := _armies.get_game_unit(army.units[0])
	var tray: RegimentTray = _armies.regiments[guard.unit_id].tray
	var loose := _armies.get_game_unit(second)
	var model: Node3D = loose.models[0].node
	assert_object(UnitUtils.get_game_unit(model)).is_same(loose)
	# Deployment checks a unit once its centre has left the side tray.
	var selection := [tray]
	for member in loose.get_alive_models():
		selection.append(member.node)
	await _drag(tray, -tray.global_position, false, selection)
	var pose := tray.global_transform
	var start := model.global_position
	var leg := Vector3(0.1, 0, 0.06)
	var end := (
		pose.origin + (start - pose.origin).rotated(Vector3.UP, -PI / 2) if pivot else start + leg
	)
	SoloHarness.start(_main)
	var roll := RollOff.new(_main)
	roll.set_solo_fsm({"phase": "main"})
	var overlay: Node3D = _main.terrain_overlay
	overlay.grid_cells[overlay.world_to_cell(end)] = overlay.TerrainType.CONTAINER
	if pivot:
		_main.object_manager.rotate_selected_group(90.0)
	else:
		await _drag(tray, leg, false, selection)
	_same(tray, pose)
	assert_vector(model.global_position).is_equal_approx(start, Vector3.ONE * 1e-5)
	assert_bool(_logged("the drop goes back")).is_true()
	roll.set_solo_fsm({})


## A block that is turned on the spot and cannot stand that way goes back, and the log names who and why.
func test_a_block_that_cannot_stand_turned_hears_why() -> void:
	await Import.accept(_main, _list(false, 25))
	var guards: GameUnit = _armies.get_all_game_units()[0]
	var tray: RegimentTray = _armies.regiments[guards.unit_id].tray
	_camera().size = 3.0
	await _drag(tray, -tray.global_position)
	var pose := tray.global_transform
	SoloHarness.start(_main)
	var roll := RollOff.new(_main)
	roll.set_solo_fsm({"phase": "main"})
	var overlay: Node3D = _main.terrain_overlay
	var cell: Vector2i = overlay.world_to_cell(pose.origin + pose.basis.z * 0.05)
	overlay.grid_cells[cell] = overlay.TerrainType.CONTAINER
	_main.object_manager.select_objects([tray])
	_main.object_manager.rotate_selected_group(90.0)
	_same(tray, pose)
	assert_bool(_logged("the drop goes back")).is_true()
	roll.set_solo_fsm({})


func test_a_ruin_first_in_the_selection_still_obeys_the_slower_block() -> void:
	AiActRecorder.rules_epoch = HERO_FRONT
	var army := _list(false, 25)
	var first: OPRApiClient.OPRUnit = army.units[0]
	var second := await _second_guard()
	first.special_rules.assign(["Fast"])
	second.special_rules.assign(["Slow"])
	army.units.append(second)
	await Import.accept(_main, army)
	_camera()
	_play(RulesAutomation.Level.MANUAL)
	GraphicsSettings.enforce_movement_limit = true
	var manager: ObjectManager = _main.object_manager
	manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var fast := _armies.get_game_unit(first)
	var slow := _armies.get_game_unit(second)
	var front: RegimentTray = _armies.regiments[fast.unit_id].tray
	var rear: RegimentTray = _armies.regiments[slow.unit_id].tray
	var ruin := manager.spawn_sandbox_terrain(
		"urban_ruin_small_1f", ObjectManager.SandboxPropKind.RUIN, Vector3.ZERO, false
	)
	var ranges: Node = manager.movement_range_controller
	var band: float = ranges.ui_bands_for_model(slow.models[0].node).advance
	assert_float(float(ranges.ui_bands_for_model(fast.models[0].node).advance)).is_greater(band)
	var from := front.global_position
	var rear_start := rear.global_position
	await _drag(front, Vector3.RIGHT * 0.26, false, [ruin, front, rear])
	var leg := front.global_position - from
	assert_float(leg.x).is_equal_approx(band * 0.0254, 0.001)
	assert_vector(rear.global_position - rear_start).is_equal_approx(leg, Vector3.ONE * 0.001)


const INCH_M := 0.0254


func _equip(unit: OPRApiClient.OPRUnit, bow: bool) -> void:
	unit.special_rules.clear()
	var blades := OPRApiClient.OPRWeapon.new()
	blades.name = "Sword"
	blades.count = unit.size
	unit.weapons.assign([blades])
	if bow:
		var gun := OPRApiClient.OPRWeapon.new()
		gun.name = "Bow"
		gun.range_value = 18
		gun.count = unit.size
		unit.weapons.append(gun)


func _walk_to(tray: RegimentTray, at_m: Vector3) -> void:
	var leg := at_m - tray.global_position
	leg.y = 0.0
	await _drag(tray, leg)
	assert_vector(tray.global_position).is_equal_approx(at_m, Vector3.ONE * 0.002)


func _on_table(
	target_in: float,
	mode: int,
	epoch := BLOCK_MOVE,
	wall := false,
	forest := false,
	preselect := false,
	step_base_mm := -1,
	angle := 0.0,
	dangerous := false,
	scenario := ""
) -> Array[RegimentTray]:
	AiActRecorder.rules_epoch = epoch
	var army := _list(false, step_base_mm if step_base_mm > 0 else 25)
	_equip(army.units[0], true)
	if scenario == "spell":
		army.faction_folder = "volcanic_dwarves"
		army.units[0].special_rules.append("Caster(1)")
	if step_base_mm >= 0:
		army.faction_folder = "sky_city_dwarves"
		if step_base_mm == 0:
			army.units.resize(1)
		army.units[0].special_rules.append("Hit & Run Shooter Aura")
	for i in _extra_rules.size():
		army.units[i].special_rules.append_array(_extra_rules[i])
	await Import.accept(_main, army)
	var guards := _armies.get_game_unit(army.units[0])
	var tray: RegimentTray = _armies.regiments[guards.unit_id].tray
	var camera := _camera()
	camera.size = 3.0
	await _walk_to(tray, Vector3.ZERO)

	var enemy := await _second_guard()
	if scenario == "single":
		enemy.size = 1
	_equip(enemy, false)
	var enemy_army := _list(false, 25)
	enemy_army.player_id = 2
	if scenario == "last":
		var captain := enemy_army.units[1]
		captain.id = "second_captain"
		captain.selection_id = "second_captain"
		captain.join_to_unit = enemy.selection_id
		enemy_army.units.assign([enemy, captain])
	else:
		enemy_army.units.assign([enemy])
	var cross := scenario in ["beside", "gone", "arrived", "crossing"]
	if cross:
		var flank := await _second_guard()
		flank.id = "flank"
		flank.selection_id = "flank"
		flank.name = "Flank Guard"
		enemy_army.units.append(flank)
	await Import.accept(_main, enemy_army)
	var other := _armies.get_game_unit(enemy)
	var target: RegimentTray = _armies.regiments[other.unit_id].tray
	var direction := tray.facing_dir().rotated(Vector3.UP, deg_to_rad(angle))
	await _walk_to(target, tray.global_position + direction * (target_in * INCH_M))
	if target.facing_dir().dot(tray.facing_dir()) > 0.9:
		_main.object_manager.select_objects([target])
		_main.object_manager.rotate_selected_group(180.0)
	assert_float(target.facing_dir().dot(tray.facing_dir())).is_less(-0.99)

	if scenario == "ground":
		var overlay: Node3D = _main.terrain_overlay
		var cell = overlay.world_to_cell(guards.models[-1].node.global_position)
		overlay.grid_cells[cell] = TerrainRules.TerrainType.DANGEROUS
	if dangerous:
		var overlay: Node3D = _main.terrain_overlay
		var cell = overlay.world_to_cell(tray.global_position + tray.facing_dir() * (6.0 * INCH_M))
		overlay.grid_cells[cell] = TerrainRules.TerrainType.DANGEROUS
	if wall:
		var overlay: Node3D = _main.terrain_overlay
		var cell = overlay.world_to_cell(tray.global_position + tray.facing_dir() * (4.0 * INCH_M))
		overlay.grid_cells[cell] = overlay.TerrainType.CONTAINER
	if forest:
		var overlay: Node3D = _main.terrain_overlay
		var cell = overlay.world_to_cell(guards.models[-1].node.global_position)
		overlay.grid_cells[cell] = overlay.TerrainType.FOREST

	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main, true)
	_play(RulesAutomation.Level.AUTOMATIC)
	GraphicsSettings.enforce_movement_limit = true
	AiActRecorder.rules_epoch = epoch
	if scenario == "spell":
		guards.unit_properties["faction_folder"] = army.faction_folder
		guards.unit_properties["special_rules"] = ["Caster(1)"]
		guards.casts_current = 1
	var blocks: Array[RegimentTray] = [tray, target]
	if cross:
		var flank := _armies.get_game_unit(enemy_army.units[1])
		var across: RegimentTray = _armies.regiments[flank.unit_id].tray
		blocks.append(across)
		across.global_rotation.y = PI / 2.0
		var edge: float = 6.0 if scenario == "beside" else 1.0
		across.global_position = tray.global_position + direction * (6.5 * INCH_M)
		across.global_position.x = edge * INCH_M - across.front_edge_offset(flank)
		if scenario in ["arrived", "crossing"]:
			flank.unit_properties["ambush_reserve"] = true
		elif scenario != "gone":
			for i in 5:
				assert_int(_armies.regiment_take_casualty(across)).is_equal(i + 1)
		await Boot.settle(get_tree(), 3)
	if scenario == "last":
		assert_int(other.get_attached_heroes().size()).is_equal(1)
		for i in 10:
			assert_int(_armies.regiment_take_casualty(target)).is_equal(i + 1)
		assert_int(other.get_alive_count()).is_zero()
		await Boot.settle(get_tree(), 3)
	if preselect:
		_main.object_manager.select_objects([tray])
		await assert_error(func() -> void: CoreActivation.open_session(_main, guards)).is_success()
		assert_bool(CoreActivation.session_open(guards.unit_id)).is_true()
	else:
		assert_bool(CoreActivation.open_session(_main, guards)).is_true()
		_main.object_manager.select_objects([tray])
		_main.object_manager.set_movement_cap(mode)
	assert_int(CoreActivation.declared_mode(_main, guards)).is_equal(mode)
	return blocks


func _walked(tray: RegimentTray, from_m: Vector3, inches: float, pickups := 1) -> void:
	var unit := UnitUtils.get_game_unit(tray)
	assert_float(tray.global_position.distance_to(from_m) / INCH_M).is_equal_approx(inches, 0.07)
	var hero: GameUnit = unit.get_attached_heroes()[0]
	for moved: GameUnit in [unit, hero]:
		assert_int(moved.unit_properties.get("moved_round", -1)).is_equal(_armies.current_round)
		assert_int(moved.unit_properties.get("act_moved_round", -1)).is_equal(_armies.current_round)
	var ledger: MoveLedger = _main.move_trails.ledger
	var walks := ledger.entries_for_unit(unit.unit_id).filter(
		func(e: Dictionary) -> bool: return e.round == _armies.current_round
	)
	assert_int(walks.size()).is_equal(pickups)
	assert_array(ledger.entries_for_unit(hero.unit_id)).is_empty()
	assert_bool(CoreActivation.has_moved(_main, unit)).is_true()
	assert_float(_main.object_manager.spent_move_inches(tray)).is_equal_approx(inches, 0.07)


func _after_shooting(limit: bool, base_mm: int, epoch: int) -> RegimentTray:
	var blocks := await _on_table(10.0, CoreActivation.CAP_ADVANCE, epoch, false, false, false, base_mm)
	var guards := UnitUtils.get_game_unit(blocks[0])
	var enemy := UnitUtils.get_game_unit(blocks[1])
	GraphicsSettings.enforce_movement_limit = limit
	_main.seed_tray_rng(1)
	await SoloHarness.fire(_main, guards, enemy)
	await Boot.settle(get_tree(), 3)
	assert_object(CoreActivation.last_target).is_same(enemy)
	assert_bool(CoreActivation.last_move_open(guards)).is_true()
	_main.object_manager.select_objects([blocks[0]])
	return blocks[0]


func test_a_turn_leaves_the_whole_step_after_shooting(
	epoch: int,
	limit: bool,
	test_parameters := [[199, true], [BLOCK_MOVE, true], [BLOCK_MOVE, false]]
) -> void:
	var tray := await _after_shooting(limit, 25 if epoch == BLOCK_MOVE else 0, epoch)
	var guards := UnitUtils.get_game_unit(tray)
	var start := tray.global_position
	var facing := tray.facing_dir()
	_main.object_manager.rotate_selected_group(90.0)
	await Boot.settle(get_tree(), 3)
	assert_float(facing.dot(tray.facing_dir())).is_equal_approx(0.0, 0.001)
	assert_int(guards.unit_properties.get("hit_and_run_round", -1)).is_not_equal(1)
	var direction := tray.facing_dir()
	for leg: float in [1.0, 2.0, 0.2]:
		await _drag(tray, direction * (leg * INCH_M))
		var walked := tray.global_position.distance_to(start) / INCH_M
		var expected := 1.0 if leg == 1.0 else (3.2 if leg == 0.2 and not limit else 3.0)
		assert_float(walked).is_equal_approx(expected, 0.01)
		assert_bool(_logged("allowance is")).is_equal(leg == 0.2)
		assert_int(guards.unit_properties.get("hit_and_run_round", -1)).is_equal(1)
	assert_bool(_logged('moved 3.2"')).is_true()
	await _main.radial_menu_controller.card_end_activation(guards)
	assert_bool(CoreActivation.last_move_open(guards)).is_false()
	assert_int(guards.unit_properties.get("hit_and_run_round", -1)).is_equal(1)
	assert_bool(_logged('steps up to 3.0" after shooting')).is_true()


## From 263 the step after a volley moves the block and does not turn it: a turn by key is refused with its reason, and so is a drag that has turned it;
## the block faces as before and has its whole step. With the limit off the turn is named and stands. One epoch below it may turn.
func test_the_step_after_shooting_does_not_turn_the_block(epoch: int, limit: bool, test_parameters := [[263, true], [263, false], [262, true]]) -> void:
	var tray := await _after_shooting(limit, 25, epoch)
	var guards := UnitUtils.get_game_unit(tray)
	var start := tray.global_position
	var facing := tray.facing_dir()
	var stands: bool = epoch == 263 and limit
	_main.object_manager.rotate_selected_group(90.0)
	await Boot.settle(get_tree(), 3)
	assert_float(facing.dot(tray.facing_dir())).is_equal_approx(1.0 if stands else 0.0, 0.001)
	assert_bool(_logged("moves the block, it does not turn it")).is_equal(epoch == 263)
	assert_int(guards.unit_properties.get("hit_and_run_round", -1)).is_not_equal(1)
	if not stands:
		return
	await _drag(tray, facing.rotated(Vector3.UP, PI / 2.0) * (3.0 * INCH_M))   # to its side, its front where it was
	assert_float(tray.global_position.distance_to(start) / INCH_M).is_equal_approx(3.0, 0.01)
	assert_float(facing.dot(tray.facing_dir())).is_equal_approx(1.0, 0.001)
	await _main.radial_menu_controller.card_end_activation(guards)
	assert_bool(_logged('steps up to 3.0" after shooting')).is_true()


func test_a_hero_beside_the_ranks_rides_the_tray_through_a_free_pivot() -> void:
	var tray := await _after_shooting(true, 60, BLOCK_MOVE)
	var guards := UnitUtils.get_game_unit(tray)
	var hero: Node3D = guards.get_attached_heroes()[0].models[0].node
	var start := tray.global_position
	var facing := tray.facing_dir()
	var spot := hero.global_position
	_main.object_manager.select_objects([_main.object_manager._regiment_root(hero)])
	_main.object_manager.rotate_selected_group(90.0)
	await Boot.settle(get_tree(), 3)
	assert_float(facing.dot(tray.facing_dir())).is_equal_approx(0.0, 0.001)
	assert_float(spot.distance_to(hero.global_position)).is_greater(3.0 * INCH_M)
	assert_int(guards.unit_properties.get("hit_and_run_round", -1)).is_not_equal(1)
	var step := tray.facing_dir() * INCH_M
	await _drag(tray, step)
	assert_float(tray.global_position.distance_to(start) / INCH_M).is_equal_approx(1.0, 0.01)
	assert_bool(_logged("allowance is")).is_false()
	await _drag(tray, step * 2.2)
	assert_bool(_logged('moved 3.2"')).is_true()
	assert_float(tray.global_position.distance_to(start) / INCH_M).is_equal_approx(1.0, 0.01)
	await _main.radial_menu_controller.card_end_activation(guards)
	assert_bool(CoreActivation.last_move_open(guards)).is_false()
	assert_bool(_logged('steps up to 1.0" after shooting')).is_true()


func test_a_later_shot_lock_restores_the_first_blocks_last_placement() -> void:
	var blocks := await _on_table(15.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	await _drag(tray, tray.facing_dir() * INCH_M)
	var saved := _placements_for(guards).duplicate(true)
	assert_int(saved.size()).is_equal(1)
	var first := tray.global_transform
	var second := blocks[1].global_transform
	UnitUtils.get_game_unit(blocks[1]).unit_properties.shot_round = _armies.current_round
	_main.object_manager.select_objects(blocks)
	_main.object_manager.rotate_selected_group(7.0)
	assert_bool(_logged("has already shot")).is_true()
	_same(tray, first)
	_same(blocks[1], second)
	assert_array(_placements_for(guards)).is_equal(saved)


func test_drop_advance_brings_the_target_into_bow_range() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	var start := tray.global_position
	await _drag(tray, tray.facing_dir() * (5.0 * INCH_M))
	_walked(tray, start, 5.0)
	assert_bool(await CoreActivation.human_shoot(_main, guards, enemy)).is_true()
	assert_object(CoreActivation.last_target).is_same(enemy)


func test_drop_two_pickups_share_one_move_and_reject_a_sideways_overrun() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var start := tray.global_position
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	_walked(tray, start, 2.0)
	await _drag(tray, tray.facing_dir() * (3.0 * INCH_M))
	_walked(tray, start, 5.0, 2)
	var legal := tray.global_transform
	await _drag(tray, tray.global_basis.x * (4.0 * INCH_M))
	_same(tray, legal)
	_walked(tray, start, 5.0, 2)


func test_drop_advance_keeps_separation_and_restores_the_last_good_place() -> void:
	var blocks := await _on_table(8.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var start := tray.global_position
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	_walked(tray, start, 2.0)
	var legal := tray.global_transform
	await _drag(tray, tray.facing_dir() * (3.5 * INCH_M))
	_same(tray, legal)
	_walked(tray, start, 2.0)


## The enemy's tray stands right in the way and clear of the end of the Rush. Every model goes by its own unit's rules.
func test_a_drag_over_another_tray_asks_every_model(
	extra: Array,
	lands: bool,
	test_parameters := [
		[[["Flying"], ["Flying"]], true],
		[[["Traversal"], ["Flying"]], true],
		[[["Flying"], []], false],
		[[], false],
	]
) -> void:
	_extra_rules = extra
	var blocks := await _on_table(5.0, ObjectManager.MovementCap.RUSH)
	var tray := blocks[0]
	var start := tray.global_transform
	await _drag(tray, tray.facing_dir() * (11.0 * INCH_M))
	if not lands:
		_same(tray, start)
		return
	_walked(tray, start.origin, 11.0)
	assert_bool(_logged("Flying: ")).is_true()
	assert_bool(_logged("Traversal: ")).is_equal("Traversal" in extra[0])


func test_charge_logs_the_walk_without_the_mouse_detour() -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222)
	var tray := blocks[0]
	var start := tray.global_position
	await _drag(tray, tray.facing_dir() * (4.0 * INCH_M), false, [], -1.0, false, true)
	assert_float(tray.global_position.distance_to(start) / INCH_M).is_equal_approx(4.0, 0.07)
	assert_float(_main.object_manager.spent_move_inches(tray)).is_equal_approx(8.0, 0.07)
	_preview(tray, 1, 4.0)
	assert_bool(_logged('moves 4"')).is_true()
	assert_bool(_logged('moves 8"')).is_false()


func test_charge_sideways_says_how_to_turn() -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222)
	var tray := blocks[0]
	var start := tray.global_transform
	await _drag(tray, tray.facing_dir().rotated(Vector3.UP, PI / 6) * (4.0 * INCH_M))
	_same(tray, start)
	assert_bool(_logged("Charge moves ahead only. Turn with R first")).is_true()


func test_first_charge_refuses_a_displaced_start() -> void:
	var blocks := await _on_table(8.0, ObjectManager.MovementCap.CHARGE, 222)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	var tape := _transcript_for(guards).duplicate(true)
	var charges := CoreActivation.human_charges
	assert_array(_placements_for(guards)).is_empty()
	assert_str(SoloHarness.target_check(_main, guards, enemy, true)).is_empty()
	var moved := tray.global_transform.translated(-tray.facing_dir() * (2.0 * INCH_M))
	_main.network_manager.sync_regiment_pose(guards.unit_id, moved.origin, tray.rotation.y, tray.member_offsets())
	_main.solo_begin_targeting(guards, true)
	assert_bool(await SoloHarness.click_target(_main, enemy)).is_true()
	assert_bool(_logged("The table has changed. Put the unit back")).is_true()
	_same(tray, moved)
	assert_int(CoreActivation.human_charges).is_equal(charges)
	assert_bool(CoreActivation.session_open(guards.unit_id)).is_true()
	if CoreActivation.session_open(guards.unit_id):
		assert_array(_transcript_for(guards)).is_equal(tape)


func _during_walk(action: String, blocks: Array[RegimentTray], before: Transform3D) -> void:
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	assert_float(tray.global_position.distance_to(before.origin)).is_greater(0.001)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	match action:
		"undo", "redo":
			var key := InputEventKey.new()
			key.pressed = true
			key.keycode = KEY_Z if action == "undo" else KEY_Y
			key.ctrl_pressed = true
			var drops := _placements_for(guards).duplicate(true)
			_main.get_viewport().push_input(key)
			assert_array(_placements_for(guards)).is_equal(drops)
		"pose":
			_main.network_manager.sync_regiment_pose(
				guards.unit_id, before.origin + Vector3.RIGHT * INCH_M, tray.rotation.y, tray.member_offsets()
			)
		"removed":   # the other table's word: here Delete waits for the end of the charge
			_main.network_manager.sync_unit_delete(UnitUtils.get_game_unit(blocks[1]).unit_id)
		"above":
			blocks[1].global_position.y += 5.0 * INCH_M
		"target":
			blocks[1].global_position += tray.facing_dir() * INCH_M
		"closed":
			CoreActivation.close_session(_main, guards.unit_id)


func _interrupt_walk(action: String, restart := false) -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	if action == "redo":
		_pivot(tray, [15.0])
		var peer: int = _main.network_manager.get_my_peer_id()
		assert_str(_main.undo_manager.undo_for(peer)).starts_with("Rotate")
		assert_bool(_main.undo_manager.can_redo_for(peer)).is_true()
	var original := blocks[1].global_transform
	var tape := _transcript_for(guards).duplicate(true)
	var before := tray.global_transform
	var charges := CoreActivation.human_charges
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main, false)
	_main.get_tree().create_timer(0.25).timeout.connect(_during_walk.bind(action, blocks, before))
	assert_bool(await CoreActivation.human_charge(_main, guards, enemy)).is_true()
	if action in ["undo", "redo"]:
		assert_int(CoreActivation.human_charges).is_equal(charges + 1)
	else:
		assert_int(CoreActivation.human_charges).is_equal(charges)
		if action == "pose":
			before.origin.x += INCH_M
		_same(tray, before)
		if action == "above":
			assert_bool(_logged("The table has changed. Press End")).is_true()
			_same(blocks[1], original.translated(Vector3.UP * (5.0 * INCH_M)))
			assert_bool(CoreActivation.session_open(guards.unit_id)).is_true()
			if CoreActivation.session_open(guards.unit_id):
				assert_array(_transcript_for(guards)).is_equal(tape)
			return
		if action == "closed":
			assert_bool(_logged("The table has changed.")).is_false()
			return
		var remedy := "Put the unit back" if action == "pose" else "Press End"
		var reason := "The table has changed. %s or cancel this activation and start again." % remedy
		assert_bool(_logged(reason)).is_true()
		if action == "removed":
			assert_bool(CoreActivation.session_open(guards.unit_id)).is_true()
			assert_bool(_armies.regiments.has(enemy.unit_id)).is_false()
			return
		var real: Node = _main.network_manager
		var net: SkirmishTable.WireNet = auto_free(SkirmishTable.WireNet.new())
		net.is_host = true
		net.army_manager = _armies
		_main.network_manager = net
		_main.solo_begin_targeting(guards, true)
		assert_str(SoloHarness.target_check(_main, guards, enemy, true)).is_equal(reason)
		assert_bool(await SoloHarness.click_target(_main, enemy)).is_true()
		assert_bool(_logged(enemy.get_name() + ": " + reason)).is_true()
		_same(tray, before)
		assert_int(CoreActivation.human_charges).is_equal(charges)
		assert_array(net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_regiment_pose")).is_empty()
		_main.network_manager = real
		SoloHarness.end_targeting(_main)
		if action == "pose" or CoreActivation.human_charges != charges:
			return
		if restart:
			var moved := blocks[1].global_transform
			CoreActivation.cancel(_main, guards)
			assert_bool(CoreActivation.open_session(_main, guards)).is_true()
			_main.object_manager.select_objects([tray])
			_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
			_same(blocks[1], moved)
		else:
			blocks[1].global_transform = original
		# The fight can separate the units. Measure the first pose sent by this click, at contact.
		var contact: Vector3 = blocks[1].core_pose().anchor
		var forward := tray.facing_dir()
		var front := tray.front_edge_offset(guards)
		assert_str(SoloHarness.target_check(_main, guards, enemy, true)).is_empty()
		net.wire.clear()
		_main.network_manager = net
		_main.solo_begin_targeting(guards, true)
		assert_bool(await SoloHarness.click_target(_main, enemy)).is_true()
		_main.network_manager = real
		assert_int(CoreActivation.human_charges).is_equal(charges + 1)
		var frames := net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_regiment_pose" and f.p.a[0] == guards.unit_id)
		assert_array(frames).is_not_empty()
		if not frames.is_empty():
			var centre: Vector3 = frames[0].p.a[1]
			assert_float((contact - centre).dot(forward)).is_equal_approx(front, 0.1 * INCH_M)


func test_glide_waits_for_undo() -> void:
	await _interrupt_walk("undo")


func test_glide_waits_for_redo() -> void:
	await _interrupt_walk("redo")


func test_glide_yields_to_an_incoming_pose() -> void:
	await _interrupt_walk("pose")


func test_glide_returns_when_the_enemy_is_removed() -> void:
	await _interrupt_walk("removed")


func test_glide_returns_when_the_enemy_rises() -> void:
	await _interrupt_walk("above")


func test_glide_returns_when_the_enemy_moves() -> void:
	await _interrupt_walk("target")


func test_glide_cancel_and_start_walks_to_the_new_place() -> void:
	await _interrupt_walk("target", true)


func test_glide_returns_when_the_session_closes() -> void:
	await _interrupt_walk("closed")


func test_glide_skips_a_loose_contact_beyond_the_allowance() -> void:
	var blocks := await _on_table(17.0, ObjectManager.MovementCap.CHARGE, 222)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	GraphicsSettings.enforce_movement_limit = false
	var gap: float = tray.core_pose().anchor.distance_to(blocks[1].core_pose().anchor)
	assert_float(gap / INCH_M).is_greater(12.0)
	await _drag(tray, tray.facing_dir() * gap)
	assert_bool(CoreActivation.melee_verdict(guards, enemy).ok).is_true()
	assert_str(SoloHarness.target_check(_main, guards, enemy, true)).is_empty()
	var charges := CoreActivation.human_charges
	assert_bool(await CoreActivation.human_charge(_main, guards, enemy)).is_true()
	assert_int(CoreActivation.human_charges).is_equal(charges + 1)


func test_group_click_with_only_the_hero_left() -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222, false, false, false, -1, 0.0, false, "last")
	var guards := UnitUtils.get_game_unit(blocks[0])
	var enemy := UnitUtils.get_game_unit(blocks[1])
	var charges := CoreActivation.human_charges
	assert_int(enemy.get_alive_models_with_attached().size()).is_equal(1)
	_main.solo_begin_targeting(guards, true)
	assert_bool(await SoloHarness.click_target(_main, enemy)).is_true()
	assert_int(CoreActivation.human_charges).is_equal(charges + 1)


func test_board_recognises_a_turn_in_place(scenario: String, test_parameters := [["single"], ["block"]]) -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222, false, false, false, -1, 0.0, false, scenario)
	var guards := UnitUtils.get_game_unit(blocks[0])
	var enemy := UnitUtils.get_game_unit(blocks[1])
	var before := blocks[0].global_transform
	var charges := CoreActivation.human_charges
	assert_str(SoloHarness.target_check(_main, guards, enemy, true)).is_empty()
	var centre: Vector3 = enemy.models[0].node.global_position
	blocks[1].global_rotation.y += PI / 2.0
	if scenario == "single":
		assert_vector(enemy.models[0].node.global_position).is_equal_approx(centre, Vector3.ONE * 0.001)
	var turned := blocks[1].global_transform
	_main.solo_begin_targeting(guards, true)
	assert_str(SoloHarness.target_check(_main, guards, enemy, true)).starts_with("The table has changed.")
	assert_bool(await SoloHarness.click_target(_main, enemy)).is_true()
	assert_int(CoreActivation.human_charges).is_equal(charges)
	_same(blocks[0], before)
	_same(blocks[1], turned)


func test_board_accepts_survivors(scenario: String, test_parameters := [["spell"], ["ground"]]) -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222, false, false, false, -1, 0.0, false, scenario)
	var guards := UnitUtils.get_game_unit(blocks[0])
	var enemy := UnitUtils.get_game_unit(blocks[1])
	if scenario == "spell":
		assert_bool(SkirmishTable.next_dice(_main, [6, 1, 6])).is_true()
		await SoloHarness.cast(_main, guards, {"name": "Lava Bolts", "threshold": 1}, [enemy])
		assert_int(enemy.get_alive_models().size()).is_equal(9)
	else:
		assert_bool(SkirmishTable.next_dice(_main, [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])).is_true()
		assert_bool(await CoreActivation.ground_test(_main, guards)).is_true()
		assert_int(guards.get_alive_models().size()).is_equal(9)
	assert_bool(CoreActivation.can_cancel(guards.unit_id)).is_false()
	var start := blocks[0].global_position
	var original := blocks[1].global_transform
	blocks[1].global_position.x += INCH_M
	assert_str(SoloHarness.target_check(_main, guards, enemy, true)).is_equal("The table has changed. Press End.")
	blocks[1].global_transform = original
	var charges := CoreActivation.human_charges
	assert_str(SoloHarness.target_check(_main, guards, enemy, true)).is_empty()
	_main.solo_begin_targeting(guards, true)
	assert_bool(await SoloHarness.click_target(_main, enemy)).is_true()
	assert_int(CoreActivation.human_charges).is_equal(charges + 1)
	assert_float(blocks[0].global_position.distance_to(start)).is_greater(INCH_M)


func test_glide_tests_the_last_leg_after_a_spell() -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222, false, false, false, -1, 0.0, true)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	CoreActivation.note_cast(guards)
	assert_bool(await CoreActivation.ground_test(_main, guards)).is_true()
	assert_bool(CoreActivation.ground_tested(guards)).is_false()
	assert_bool(await CoreActivation.human_charge(_main, guards, enemy)).is_true()
	assert_bool(_logged("Dangerous terrain")).is_true()


func _name_enemy(angle: float, short: float, loose := false) -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222, false, false, false, -1, angle)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	GraphicsSettings.enforce_movement_limit = not loose
	if short > 0.0:
		var gap: float = tray.core_pose().anchor.distance_to(blocks[1].core_pose().anchor)
		await _drag(tray, tray.facing_dir() * (gap - short * INCH_M))
	var before := tray.global_transform
	var reason: String = CoreActivation.charge_walk(_main, guards, enemy).reason
	_same(tray, before)
	assert_str(reason).is_empty()
	if not reason.is_empty():
		return
	var charges := CoreActivation.human_charges
	assert_bool(await CoreActivation.human_charge(_main, guards, enemy)).is_true()
	assert_int(CoreActivation.human_charges).is_equal(charges + 1)
	assert_object(CoreActivation.last_target).is_same(enemy)


func test_fight_walks_to_an_oblique_enemy_from_start() -> void:
	await _name_enemy(30.0, 0.0)


func test_ten_aims_charge_by_mouse_through_target_selection(
	angle: float,
	aim: String,
	# gdlint: ignore=unused-argument
	test_parameters := [
		[0.0, "halfway"], [0.0, "almost"], [0.0, "front"], [0.0, "flank"], [0.0, "turn"],
		[30.0, "halfway"], [30.0, "almost"], [30.0, "front"], [30.0, "flank"], [30.0, "turn"],
	]
) -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222, false, false, false, -1, angle)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	var start := tray.global_transform
	var toward := tray.facing_dir().rotated(Vector3.UP, deg_to_rad(angle))
	var gap: float = tray.core_pose().anchor.distance_to(blocks[1].core_pose().anchor)
	match aim:
		"halfway":
			await _drag(tray, toward * minf(4.0 * INCH_M, gap * 0.5))
		"almost":
			await _drag(tray, toward * maxf(0.0, gap - 0.5 * INCH_M))
		"front":
			await _drag(tray, toward * gap)
		"flank":
			await _drag(tray, toward.rotated(Vector3.UP, -PI / 2.0) * 2.0 * INCH_M)
		"turn":
			var manager: ObjectManager = _main.object_manager
			var cam: Camera3D = _main.get_viewport().get_camera_3d()
			manager.select_objects([tray])
			manager._start_dragging(cam.unproject_position(tray.global_position))
			tray.global_position += tray.facing_dir() * 6.0 * INCH_M
			var turn_key := InputEventKey.new()
			turn_key.physical_keycode = KEY_R
			turn_key.pressed = true
			manager._unhandled_input(turn_key)
			manager.rotate_selected_group(-90.0)
			turn_key.pressed = false
			manager._unhandled_input(turn_key)
			manager._stop_dragging()
			await _until("Tray did not settle after the drag", func(): return _down(tray))
	var accepted := aim == "turn" or (angle == 0.0 and aim in ["halfway", "almost", "front"])
	if not accepted:
		_same(tray, start)
		assert_bool(_logged("Charge moves ahead only")).is_true()
	var before_click := tray.global_transform
	var charges := CoreActivation.human_charges
	_main.solo_begin_targeting(guards, true)
	assert_bool(await SoloHarness.click_target(_main, enemy)).is_true()
	if aim == "turn":
		assert_int(CoreActivation.human_charges).is_equal(charges)
		assert_bool(_logged("take the turn back")).is_true()
		_same(tray, before_click)
	else:
		assert_int(CoreActivation.human_charges).is_equal(charges + 1)


func test_fight_extends_a_half_walk_with_the_limit_off() -> void:
	await _name_enemy(0.0, 4.0, true)


func test_fight_closes_the_last_half_inch() -> void:
	await _name_enemy(0.0, 0.5)


func test_fight_refuses_a_second_turn_and_keeps_the_first() -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 222)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	_pivot(tray, [70.0])
	var before := tray.global_transform
	var drops := _placements_for(guards).duplicate(true)
	assert_str(CoreActivation.charge_walk(_main, guards, enemy).reason).contains("take the turn back")   # straight on from the turn is short
	_same(tray, before)
	assert_array(_placements_for(guards)).is_equal(drops)


func test_charge_past_a_changed_block(
	scenario: String,
	# gdlint: ignore=unused-argument
	test_parameters := [["beside"], ["gone"], ["arrived"], ["crossing"]]
) -> void:
	var blocks := await _on_table(13.0, ObjectManager.MovementCap.CHARGE, 222, false, false, false, -1, 0.0, false, scenario)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	var flank := UnitUtils.get_game_unit(blocks[2])
	await _drag(tray, tray.facing_dir() * (1.0 * INCH_M))
	var before := tray.global_transform
	var drops := _placements_for(guards).duplicate(true)
	assert_array(drops).has_size(1)
	var charges := CoreActivation.human_charges
	var enter := func() -> void:
		assert_float(tray.global_position.distance_to(before.origin)).is_greater(0.001)
		SoloHarness.fast(_main)
		SoloHarness.instant(_main)
		flank.unit_properties.erase("ambush_reserve")
	if scenario == "gone":
		blocks[2].global_position.x += 8.0 * INCH_M
	elif scenario == "arrived":
		flank.unit_properties.erase("ambush_reserve")
	elif scenario == "crossing":
		SoloHarness.fast(_main, false)
		SoloHarness.instant(_main, false)
		get_tree().create_timer(0.25).timeout.connect(enter)
	else:
		_armies.regiment_revive_casualty(blocks[2])
		assert_int(flank.get_alive_count()).is_equal(6)
	var real: Node = _main.network_manager
	var net: SkirmishTable.WireNet = auto_free(SkirmishTable.WireNet.new())
	net.is_host = true
	net.army_manager = _armies
	_main.network_manager = net
	if scenario == "crossing":
		assert_bool(await CoreActivation.human_charge(_main, guards, enemy)).is_true()
	else:
		_main.solo_begin_targeting(guards, true)
		assert_bool(await SoloHarness.click_target(_main, enemy)).is_true()
	_main.network_manager = real
	if scenario == "beside":
		assert_int(CoreActivation.human_charges).is_equal(charges + 1)
	else:
		assert_bool(_logged("The table has changed.")).is_true()
		assert_int(CoreActivation.human_charges).is_equal(charges)
		_same(tray, before)
		assert_bool(CoreActivation.session_open(guards.unit_id)).is_true()
		if CoreActivation.session_open(guards.unit_id):
			assert_array(_placements_for(guards)).is_equal(drops)
		assert_array(net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_regiment_pose")).is_empty()


func test_drop_charge_reaches_the_chosen_front() -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	var start := tray.global_position
	var gap_m: float = tray.core_pose().anchor.distance_to(blocks[1].core_pose().anchor)
	await _drag(tray, tray.facing_dir() * gap_m)
	_walked(tray, start, gap_m / INCH_M)
	assert_str(CoreActivation.charge_target_refusal(_main, guards, enemy)).is_empty()
	var charges := CoreActivation.human_charges
	assert_bool(await CoreActivation.human_charge(_main, guards, enemy)).is_true()
	assert_int(CoreActivation.human_charges).is_equal(charges + 1)
	assert_object(CoreActivation.last_target).is_same(enemy)


func _pivot(tray: RegimentTray, angles: Array) -> void:
	var manager: ObjectManager = _main.object_manager
	manager.select_objects([tray])
	manager.begin_rotation_capture()
	for degrees in angles:
		manager.rotate_selected_group(degrees)
	manager.commit_rotation_capture()


func _preview(tray: RegimentTray, legs: int, spent_in: float) -> void:
	var reply := tray.path_preview
	assert_array(reply.get("accepted", [])).has_size(legs)
	assert_float(reply.get("spent_in", -1.0)).is_equal_approx(spent_in, 0.07)


func test_start_with_selected_tray_previews_default_advance_without_script_errors() -> void:
	var blocks := await _on_table(
		22.0, ObjectManager.MovementCap.ADVANCE, BLOCK_MOVE, false, false, true
	)
	_remaining(blocks[0], "180°")
	assert_float(blocks[0].path_preview.get("left_in", -1.0)).is_equal_approx(6.0, 0.07)


func test_turn_guide_uses_hold_only_while_the_centre_stays_at_start() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var start := tray.global_position
	_remaining(tray, "180°")
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	_remaining(tray, "90°")
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	_remaining(tray, "180°")
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M), false, [], -1.0, true)
	_walked(tray, start, 2.0)
	_remaining(tray, "90°")


func test_path_a_continuous_turn_is_one_pivot_and_a_second_pivot_is_refused() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var before := tray.rotation.y
	_pivot(tray, [20.0, 40.0])
	assert_float(absf(angle_difference(before, tray.rotation.y))).is_equal_approx(
		deg_to_rad(60.0), 0.001
	)
	_preview(tray, 1, 0.0)
	assert_float(tray.path_preview.get("left_rad", -1.0)).is_equal_approx(0.0, 0.001)
	var legal := tray.global_transform
	# Each gesture fits a fresh 90 degree turn. Reversing it would also fit by end pose alone.
	_pivot(tray, [-45.0])
	_same(tray, legal)
	_preview(tray, 1, 0.0)
	_pivot(tray, [45.0])
	_same(tray, legal)
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	_preview(tray, 2, 2.0)


func test_path_preview_does_not_spend_twice_and_cannot_retrace_an_earlier_leg() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var start := tray.global_position
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	_walked(tray, start, 2.0)
	_preview(tray, 1, 2.0)
	assert_float(tray.path_preview.get("left_in", -1.0)).is_equal_approx(4.0, 0.07)
	var legal := tray.global_transform
	await _drag(tray, -tray.facing_dir() * INCH_M)
	_same(tray, legal)
	_preview(tray, 1, 2.0)
	await _drag(tray, tray.facing_dir() * (3.0 * INCH_M), false, [], 5.0)
	_walked(tray, start, 5.0, 2)
	_preview(tray, 2, 5.0)
	assert_float(tray.path_preview.get("left_in", -1.0)).is_equal_approx(1.0, 0.07)


func test_path_straight_leg_cannot_cross_the_wall_but_the_block_can_turn() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE, BLOCK_MOVE, true)
	var tray := blocks[0]
	var start := tray.global_transform
	await _drag(tray, tray.facing_dir() * (5.0 * INCH_M))
	_same(tray, start)
	_preview(tray, 0, 0.0)
	_pivot(tray, [30.0])
	(
		assert_float(absf(angle_difference(start.basis.get_euler().y, tray.rotation.y)))
		. is_equal_approx(deg_to_rad(30.0), 0.001)
	)
	_preview(tray, 1, 0.0)


func test_path_charge_previews_the_alignment_then_forgets_it_on_close() -> void:
	var blocks := await _on_table(10.0, ObjectManager.MovementCap.CHARGE, 205)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	var gap_m: float = tray.core_pose().anchor.distance_to(blocks[1].core_pose().anchor)
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	# A way to contact is no substitute for placing the block there.
	var short := tray.global_transform
	_preview(tray, 1, 2.0)
	assert_str(CoreActivation.charge_target_refusal(_main, guards, enemy)).contains(
		"a charge ends in contact"
	)
	_same(tray, short)
	_preview(tray, 1, 2.0)
	await _drag(tray, tray.facing_dir() * (gap_m - 2.0 * INCH_M))
	var approach := tray.global_transform
	_preview(tray, 2, gap_m / INCH_M)
	assert_str(CoreActivation.charge_target_refusal(_main, guards, enemy)).is_empty()
	assert_float(tray.path_preview.get("spent_in", -1.0)).is_equal_approx(gap_m / INCH_M, 0.07)
	_same(tray, approach)
	CoreActivation.close_session(_main, guards.unit_id)
	assert_dict(tray.path_preview).is_empty()


func test_drop_takeback_restores_separate_marks_for_host_and_hero() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var before := tray.global_transform
	var guards := UnitUtils.get_game_unit(tray)
	var hero: GameUnit = guards.get_attached_heroes()[0]
	var previous: int = _armies.current_round - 1
	guards.unit_properties.erase("moved_round")
	guards.unit_properties["act_moved_round"] = previous
	hero.unit_properties["moved_round"] = previous
	hero.unit_properties.erase("act_moved_round")
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	_walked(tray, before.origin, 2.0)
	var peer: int = _main.network_manager.get_my_peer_id()
	assert_str(_main.undo_manager.undo_for(peer)).starts_with("Take back move")
	_same(tray, before)
	_preview(tray, 0, 0.0)
	assert_float(tray.path_preview.get("left_in", -1.0)).is_equal_approx(6.0, 0.07)
	assert_bool(guards.unit_properties.has("moved_round")).is_false()
	assert_int(guards.unit_properties.get("act_moved_round", -1)).is_equal(previous)
	assert_int(hero.unit_properties.get("moved_round", -1)).is_equal(previous)
	assert_bool(hero.unit_properties.has("act_moved_round")).is_false()


func test_path_rush_with_one_member_in_forest_has_six_inches_across_pickups() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.RUSH, 205, false, true)
	var tray := blocks[0]
	var start := tray.global_position
	assert_float(tray.path_preview.get("left_in", -1.0)).is_equal_approx(6.0, 0.07)
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	_preview(tray, 1, 2.0)
	assert_float(tray.path_preview.get("left_in", -1.0)).is_equal_approx(4.0, 0.07)
	await _drag(tray, tray.facing_dir() * (7.0 * INCH_M))
	_walked(tray, start, 6.0, 2)
	_preview(tray, 2, 6.0)
	assert_float(tray.path_preview.get("left_in", -1.0)).is_equal_approx(0.0, 0.07)


func test_path_refused_held_turn_restores_the_last_release() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	var legal := tray.global_transform
	_remaining(tray, "90°")
	_pivot(tray, [60.0, 45.0])
	_same(tray, legal)
	_preview(tray, 1, 2.0)
	assert_float(tray.path_preview.get("left_rad", -1.0)).is_equal_approx(PI / 2.0, 0.001)
	_pivot(tray, [20.0])
	_preview(tray, 2, 2.0)
	_remaining(tray, "0°")


func test_undo_released_turn_allows_a_straight_first_pickup() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var before := tray.global_transform
	_pivot(tray, [60.0])
	_preview(tray, 1, 0.0)
	var peer: int = _main.network_manager.get_my_peer_id()
	assert_str(_main.undo_manager.undo_for(peer)).starts_with("Rotate")
	_same(tray, before)
	_preview(tray, 0, 0.0)
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	_walked(tray, before.origin, 2.0)
	_preview(tray, 1, 2.0)


func test_redo_released_turn_restores_pivot_after_a_straight_pickup() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	var straight := tray.global_transform
	_pivot(tray, [60.0])
	var turned := tray.global_transform
	var peer: int = _main.network_manager.get_my_peer_id()
	assert_str(_main.undo_manager.undo_for(peer)).starts_with("Rotate")
	_same(tray, straight)
	_preview(tray, 1, 2.0)
	assert_str(_main.undo_manager.redo_for(peer)).starts_with("Rotate")
	_same(tray, turned)
	_preview(tray, 2, 2.0)
	_pivot(tray, [-45.0])
	_same(tray, turned)
	_preview(tray, 2, 2.0)


func test_group_turn_records_a_straight_displacement_without_yaw() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var manager: ObjectManager = _main.object_manager
	var start := tray.global_position
	var leg := tray.facing_dir() * (2.0 * INCH_M)
	var pivot := start + (leg - leg.rotated(Vector3.UP, PI / 2.0)) * 0.5
	var ruin := manager.spawn_sandbox_terrain(
		"urban_ruin_small_1f", ObjectManager.SandboxPropKind.RUIN, pivot, false
	)
	manager.select_objects([ruin, tray])
	manager.begin_rotation_capture()
	manager.rotate_selected_group(90.0)
	manager.commit_rotation_capture()
	assert_vector(tray.global_position).is_equal_approx(start + leg, Vector3.ONE * 0.001)
	CoreActivation.preview_block(_main, tray)
	_preview(tray, 1, 2.0)
	# The pivot owns the yaw undo. The tray owns the movement takeback.
	var peer: int = _main.network_manager.get_my_peer_id()
	assert_str(_main.undo_manager.undo_for(peer)).starts_with("Rotate")
	_preview(tray, 1, 2.0)
	assert_str(_main.undo_manager.undo_for(peer)).starts_with("Take back move")
	assert_vector(tray.global_position).is_equal_approx(start, Vector3.ONE * 0.001)
	_preview(tray, 0, 0.0)


func test_withdrawing_the_march_discards_its_undone_pivot() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var start := tray.global_transform
	var initial := CoreActivation.preview_block(_main, tray)
	await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	_pivot(tray, [60.0])
	_preview(tray, 2, 2.0)
	var peer: int = _main.network_manager.get_my_peer_id()
	assert_str(_main.undo_manager.undo_for(peer)).starts_with("Rotate")
	assert_bool(_main.undo_manager.can_redo_for(peer)).is_true()
	assert_str(_main.undo_manager.undo_for(peer)).starts_with("Take back move")
	assert_bool(_main.undo_manager.can_redo_for(peer)).is_false()
	assert_str(_main.undo_manager.redo_for(peer)).is_empty()
	_same(tray, start)
	assert_dict(CoreActivation.preview_block(_main, tray)).is_equal(initial)
	_preview(tray, 0, 0.0)


func test_path_pickup_and_release_include_the_roll_kept_for_this_round() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	CoreActivation.close_session(_main, guards.unit_id)
	guards.unit_properties["bounding_roll"] = {
		"round": _armies.current_round, "in": 2.0, "rule": "Bounding"
	}
	assert_bool(CoreActivation.open_session(_main, guards)).is_true()
	assert_float(CoreActivation.rolled_inches(guards)).is_equal(2.0)
	var start := tray.global_position
	await _drag(tray, tray.facing_dir() * (7.0 * INCH_M))
	_walked(tray, start, 7.0)
	_preview(tray, 1, 7.0)
	assert_float(tray.path_preview.get("left_in", -1.0)).is_equal_approx(1.0, 0.07)


func test_r_release_records_the_confirmed_turn_once() -> void:
	var tray := (await _on_table(22.0, ObjectManager.MovementCap.ADVANCE))[0]
	var manager: ObjectManager = _main.object_manager
	var camera := _main.get_viewport().get_camera_3d()
	var aim := tray.to_global(Vector3(0.08, 0, 0.08))
	var pointer := manager.get_cursor_table_position()
	camera.global_position += Vector3(aim.x - pointer.x, 0, aim.z - pointer.z)
	await Boot.settle(get_tree(), 2)
	var before := tray.rotation.y
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	manager._unhandled_input(key)
	await Boot.settle(get_tree(), 3)
	key.pressed = false
	manager._unhandled_input(key)
	assert_float(rad_to_deg(angle_difference(before, tray.rotation.y))).is_equal_approx(45.0, 0.1)
	var unit := UnitUtils.get_game_unit(tray)
	var rows := _placements_for(unit)
	assert_array(rows).has_size(1)
	if not rows.is_empty():
		assert_array(rows[0].get("trace", [])).has_size(1)
		assert_float(rows[0].pose.facing).is_equal_approx(tray.rotation.y, 0.001)
	assert_array(CoreActivation._sessions[unit.unit_id].get("drops", [])).has_size(1)


func _overruns() -> int:
	var lines: Array = _main.battle_log.entries()
	return (
		lines.filter(func(line) -> bool: return str(line.text).contains("the block moved")).size()
	)


func test_soft_limit_warns_once_and_restarts_the_guide_from_start() -> void:
	var tray := (await _on_table(22.0, ObjectManager.MovementCap.ADVANCE))[0]
	GraphicsSettings.enforce_movement_limit = false
	var start := tray.global_position
	await _drag(tray, tray.facing_dir() * (8.0 * INCH_M))
	assert_float(tray.global_position.distance_to(start) / INCH_M).is_equal_approx(8.0, 0.05)
	assert_int(_overruns()).is_equal(1)
	assert_bool(_logged("Drop refused")).is_false()
	await _drag(tray, tray.facing_dir() * (-3.0 * INCH_M))
	assert_float(tray.global_position.distance_to(start) / INCH_M).is_equal_approx(5.0, 0.05)
	assert_int(_overruns()).is_equal(1)
	assert_bool(tray.path_preview.get("ok", false)).is_true()
	_preview(tray, 1, 5.0)
	assert_float(tray.path_preview.get("left_in", -1.0)).is_equal_approx(1.0, 0.05)


func test_soft_limit_still_refuses_a_sideways_rush() -> void:
	var tray := (await _on_table(22.0, ObjectManager.MovementCap.RUSH))[0]
	GraphicsSettings.enforce_movement_limit = false
	var start := tray.global_transform
	await _drag(tray, tray.global_basis.x * (2.0 * INCH_M))
	_same(tray, start)
	assert_bool(_logged("Rush moves ahead only Drop refused.")).is_true()
	assert_int(_overruns()).is_zero()


func test_incoming_facing_clears_the_open_preview() -> void:
	var tray := (await _on_table(22.0, ObjectManager.MovementCap.ADVANCE))[0]
	var unit := UnitUtils.get_game_unit(tray)
	assert_bool(tray.path_preview.is_empty()).is_false()
	var yaw := tray.rotation.y + 0.5
	_main.network_manager.sync_regiment_pose(
		unit.unit_id, tray.global_position, yaw, tray.member_offsets()
	)
	assert_float(angle_difference(yaw, tray.rotation.y)).is_equal_approx(0.0, 0.001)
	assert_bool(tray.path_preview.is_empty()).is_true()
	assert_bool(CoreActivation.session_open(unit.unit_id)).is_true()


func test_exited_block_has_no_distance_left_under_the_strict_limit() -> void:
	var tray := (await _on_table(22.0, ObjectManager.MovementCap.ADVANCE))[0]
	var unit := UnitUtils.get_game_unit(tray)
	CoreActivation._sessions[unit.unit_id].transcript.append({"t": "exited"})
	assert_float(CoreActivation.preview_block(_main, tray).left_in).is_zero()
	GraphicsSettings.enforce_movement_limit = false
	assert_float(CoreActivation.preview_block(_main, tray).left_in).is_equal_approx(6.0, 0.01)


func _snap(selection: Array) -> void:
	_main.object_manager.select_objects(selection)
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_R
	key.ctrl_pressed = true
	_main.get_viewport().push_input(key)
	await get_tree().process_frame


func test_snap_cannot_spend_a_second_pivot() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	_pivot(tray, [60.0])
	var standing := tray.global_transform
	await _snap([tray])
	_same(tray, standing)
	_preview(tray, 1, 0.0)


func test_snap_leaves_the_other_seats_block_alone() -> void:
	var tray := await _import_block(2)
	_network()
	tray.rotate_y(deg_to_rad(20.0))
	var standing := tray.global_transform
	await _snap([tray])
	_same(tray, standing)


func test_snap_still_aligns_loose_pieces_and_wood_individually() -> void:
	var om: ObjectManager = _main.object_manager
	var wood := om.spawn_sandbox_terrain(
		"forest_small", ObjectManager.SandboxPropKind.FOREST, Vector3.ZERO, false
	)
	var pieces: Array[Node3D] = [Node3D.new(), Node3D.new(), wood]
	for i in 2:
		_main.add_child(pieces[i])
	for i in 3:
		pieces[i].rotation.y = deg_to_rad([55.0, -60.0, 20.0][i])
	await _snap(pieces)
	for i in 3:
		var expected := deg_to_rad([90.0, -90.0, 0.0][i])
		assert_float(angle_difference(expected, pieces[i].rotation.y)).is_equal_approx(0.0, 0.001)
	_main.undo_manager.expire_move_takebacks()
	assert_str(_main.undo_manager.undo()).starts_with("Rotate")


func test_deployment_turn_is_still_undoable() -> void:
	var tray := await _import_block(1)
	var before := tray.global_transform
	_pivot(tray, [25.0])
	assert_float(absf(angle_difference(before.basis.get_euler().y, tray.rotation.y))).is_greater(
		0.4
	)
	var middle := tray.global_transform
	_pivot(tray, [30.0])
	assert_str(_main.undo_manager.undo()).starts_with("Rotate")
	_same(tray, middle)
	assert_str(_main.undo_manager.undo()).starts_with("Rotate")
	_same(tray, before)


func test_start_keeps_the_deployed_facing_of_the_block() -> void:
	var tray := await _import_block(1)
	_main.undo_manager.clear()
	_pivot(tray, [25.0])
	var deployed := tray.global_transform
	_pivot(tray, [30.0])
	assert_str(_main.undo_manager.undo()).starts_with("Rotate")
	_same(tray, deployed)
	_armies.start_game()
	assert_int(_armies.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_str(_main.undo_manager.redo()).is_empty()
	assert_str(_main.undo_manager.undo()).is_empty()
	_same(tray, deployed)


func test_reset_and_switch_drops_the_undone_pivot() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var before := tray.global_transform
	await _drag(tray, tray.facing_dir() * INCH_M)
	_pivot(tray, [45.0])
	var peer: int = _main.network_manager.get_my_peer_id()
	assert_str(_main.undo_manager.undo_for(peer)).starts_with("Rotate")
	assert_bool(_main.undo_manager.can_redo_for(peer)).is_true()
	CoreActivation.reset_to_start(_main, UnitUtils.get_game_unit(tray), "Reset and switch")
	_main.object_manager.set_movement_cap(CoreActivation.CAP_RUSH)
	assert_str(_main.undo_manager.redo_for(peer)).is_empty()
	_same(tray, before)
	_preview(tray, 0, 0.0)


func test_shooting_closes_the_turn_takeback() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	await _drag(tray, tray.facing_dir() * (5.0 * INCH_M))
	_pivot(tray, [5.0])
	_preview(tray, 2, 5.0)
	var standing := tray.global_transform
	(
		assert_bool(
			await CoreActivation.human_shoot(
				_main, UnitUtils.get_game_unit(tray), UnitUtils.get_game_unit(blocks[1])
			)
		)
		. is_true()
	)
	assert_object(CoreActivation.last_target).is_same(UnitUtils.get_game_unit(blocks[1]))
	_main.undo_manager.undo()
	_same(tray, standing)


func test_accepted_drag_with_turn_keeps_both_takebacks() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var start := tray.global_transform
	var cam := _main.get_viewport().get_camera_3d()
	var om: ObjectManager = _main.object_manager
	om.select_objects([tray])
	om.undo_manager.clear()
	om._start_dragging(cam.unproject_position(tray.global_position))
	om._update_drag(cam.unproject_position(start.origin + tray.facing_dir() * (2.0 * INCH_M)))
	om.begin_rotation_capture()
	om.rotate_selected_group(30.0)
	om.commit_rotation_capture()
	om.begin_rotation_capture()
	om.rotate_selected_group(15.0)
	om.commit_rotation_capture()
	om._stop_dragging()
	await get_tree().create_timer(0.4).timeout
	assert_float(tray.global_position.distance_to(start.origin)).is_greater(INCH_M)
	assert_str(om.undo_manager.undo()).starts_with("Take back move")
	_same(tray, start)
	assert_str(om.undo_manager.undo()).starts_with("Rotate")
	_same(tray, start)
	assert_bool(om.undo_manager.can_undo()).is_false()


func test_redo_checks_the_live_march_before_turning_the_tray() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	await _drag(tray, tray.facing_dir() * INCH_M)
	var straight := tray.global_transform
	_pivot(tray, [45.0])
	assert_str(_main.undo_manager.undo()).starts_with("Rotate")
	assert_bool(_main.undo_manager.can_redo()).is_true()
	var session: Dictionary = CoreActivation._sessions[UnitUtils.get_game_unit(tray).unit_id]
	session.erase("drops")
	assert_str(_main.undo_manager.redo()).is_empty()
	_same(tray, straight)


func test_one_grab_one_turn_undo(
	paid: bool,
	delay: int,
	deploy: bool,
	cancel: bool,
	test_parameters := [
		[false, -1, false, false],
		[true, -1, false, false],
		[false, 0, false, false],
		[true, 3, false, false],
		[false, 0, true, false],
		[false, 3, true, false],
		[false, 3, true, true]
	]
) -> void:
	var tray: RegimentTray
	if deploy:
		tray = await _import_block(1)
		AiActRecorder.rules_epoch = 199
		await Boot.settle(get_tree(), 4)
	else:
		tray = (await _on_table(22.0, ObjectManager.MovementCap.ADVANCE, 201))[0]
	var unit := UnitUtils.get_game_unit(tray)
	var om: ObjectManager = _main.object_manager
	var cam := _main.get_viewport().get_camera_3d()
	var peer: int = _main.network_manager.get_my_peer_id()
	var start := tray.global_transform
	om.undo_manager.clear()
	if paid:
		await _drag(tray, tray.facing_dir() * (2.0 * INCH_M))
	var pickup := tray.global_transform
	var yaw := tray.rotation.y
	om.select_objects([tray])
	om._start_dragging(cam.unproject_position(tray.global_position))
	var aim := tray.global_position + tray.facing_dir().rotated(Vector3.UP, deg_to_rad(55)) * 0.1
	var pointer := om.get_cursor_table_position()
	cam.global_position += Vector3(aim.x - pointer.x, 0, aim.z - pointer.z)
	await Boot.settle(get_tree(), 2)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.pressed = true
	om._unhandled_input(key)
	om._process(0.2)
	key.pressed = false
	om._unhandled_input(key)
	assert_float(rad_to_deg(angle_difference(yaw, tray.rotation.y))).is_equal_approx(55.0, 0.1)
	await _snap([tray])
	if delay >= 0:
		key.pressed = true
		om._unhandled_input(key)
		om._process(0.2)
	if cancel:
		om._cancel_drag()
	else:
		om._stop_dragging()
	var landed := Transform3D(tray.global_basis, pickup.origin)
	if delay >= 0:
		cam.global_position += Vector3(0.1, 0, 0.1)
		if delay:
			await Boot.settle(get_tree(), delay)
		key.pressed = false
		om._unhandled_input(key)
	await Boot.settle(get_tree(), 3)
	if cancel:
		_same(tray, pickup)
		assert_bool(om.undo_manager.can_undo_for(peer)).is_false()
		return
	if deploy and delay > 0:
		var aimed := om.get_cursor_table_position()
		var expected_yaw := ObjectManager.facing_rotation_to(
			tray.global_position.x, tray.global_position.z, aimed.x, aimed.z
		)
		assert_float(angle_difference(expected_yaw, tray.rotation.y)).is_equal_approx(0.0, 0.01)
		assert_str(om.undo_manager.undo_for(peer)).starts_with("Rotate")
		_same(tray, landed)
		assert_float(rad_to_deg(angle_difference(yaw, tray.rotation.y))).is_equal_approx(55.0, 0.1)
		assert_str(om.undo_manager.undo_for(peer)).starts_with("Rotate")
		_same(tray, pickup)
		assert_bool(om.undo_manager.can_undo_for(peer)).is_false()
		return
	assert_float(rad_to_deg(angle_difference(yaw, tray.rotation.y))).is_equal_approx(
		55.0 if delay >= 0 else 90.0, 0.1
	)
	if deploy:
		assert_str(om.undo_manager.undo_for(peer)).starts_with("Rotate")
		_same(tray, pickup)
		assert_bool(om.undo_manager.can_undo_for(peer)).is_false()
		return
	var rows := _placements_for(unit)
	assert_array(rows).has_size(1)
	if not rows.is_empty():
		assert_float(rows[0].pose.facing).is_equal_approx(tray.rotation.y, 0.001)
	_remaining(tray, "0°")
	assert_str(om.undo_manager.undo_for(peer)).starts_with("Rotate")
	_same(tray, pickup)
	_preview(tray, int(paid), 2.0 if paid else 0.0)
	_remaining(tray, "90°" if paid else "180°")
	rows = _placements_for(unit)
	assert_array(rows).has_size(int(paid))
	if paid:
		if not rows.is_empty():
			assert_float(rows[0].pose.facing).is_equal_approx(tray.rotation.y, 0.001)
		assert_str(om.undo_manager.undo_for(peer)).starts_with("Take back move")
		_same(tray, start)
		_preview(tray, 0, 0.0)
		_remaining(tray, "180°")
		assert_array(_placements_for(unit)).is_empty()
	assert_bool(om.undo_manager.can_undo_for(peer)).is_false()


## A deployment drag of a regiment's tray prints no engine error: the tray has children that are no figures.
func test_a_deployment_tray_drag_prints_no_engine_error(timeout := 120000) -> void:
	var tray := await _import_block(1)
	assert_bool(tray.get_children().any(func(c: Node) -> bool: return not c.has_meta("model_instance"))) \
		.override_failure_message("the tray has no child that is no figure").is_true()
	await assert_error(func() -> void: await _drag(tray, -tray.global_position)).is_success()


func test_turn_in_hand_logs_only_the_accepted_drop(
	refuse: bool,
	# gdlint: ignore=unused-argument
	test_parameters := [[false], [true]]
) -> void:
	var tray := (await _on_table(22.0, ObjectManager.MovementCap.ADVANCE))[0]
	var start := tray.global_transform
	var manager: ObjectManager = _main.object_manager
	var cam := _main.get_viewport().get_camera_3d()
	var moves := func() -> int:
		var lines: Array = _main.battle_log.entries()
		return lines.filter(func(e): return str(e.text).contains(" moves ")).size()
	var before: int = moves.call()
	manager._start_dragging(cam.unproject_position(tray.global_position))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.pressed = true
	manager._unhandled_input(key)
	tray.global_position += tray.facing_dir() * (2.0 * INCH_M)
	manager.rotate_selected_group(120.0 if refuse else 30.0)
	key.pressed = false
	manager._unhandled_input(key)
	assert_int(moves.call()).is_equal(before)
	manager._stop_dragging()
	await _until("Tray did not settle after the drag", func(): return _down(tray))
	if refuse:
		_same(tray, start)
		assert_bool(_logged("Drop refused.")).is_true()
		assert_int(moves.call()).is_equal(before)
	else:
		var walk := tray.global_position.distance_to(start.origin) / INCH_M
		assert_float(walk).is_equal_approx(2.0, 0.05)
		assert_float(tray.global_basis.z.angle_to(start.basis.z)).is_equal_approx(PI / 6.0, 0.001)
		assert_int(moves.call()).is_equal(before + 1)


## A real click on the first figure of `target`, through the window's input chain: what the table does on a press happens
## before the target check.
func _press_on(target: GameUnit) -> void:
	var at: Vector2 = _main.get_viewport().get_camera_3d().unproject_position(target.models[0].node.global_position + Vector3(0.0, 0.016, 0.0))
	Boot.click_canvas(_main.get_viewport(), at, true)
	Boot.click_canvas(_main.get_viewport(), at, false)


## A turn still held with R or Shift+R lands on the next press or command, before anything reads the table: the block
## is set down with its pose and nothing refuses it.
func test_a_click_on_the_target_takes_the_turn_the_key_holds(how: String, test_parameters := [["shot"], ["split"], ["charge"]]) -> void:
	var charge := how == "charge"
	var blocks := await _on_table(2.5 if charge else 12.0, ObjectManager.MovementCap.CHARGE if charge else ObjectManager.MovementCap.ADVANCE,
		AiActRecorder.EPOCH_AOFR_CHARGE_ALIGN if charge else BLOCK_MOVE, false, false, false, -1, 0.0, false,
		"beside" if how == "split" else "")
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var enemy := UnitUtils.get_game_unit(blocks[1])
	assert_int(guards.get_attached_heroes().size()).is_equal(1)
	var manager: ObjectManager = _main.object_manager
	manager.select_objects([tray])
	_main.solo_begin_targeting(guards, charge)
	if how == "split":   # the second pick of a declared split fire
		_main._solo_target_mode.merge({"split_first": UnitUtils.get_game_unit(blocks[2]), "split_b_names": ["Bow"],
			"split_rest_names": [], "split_visuals": []})
	var charges := CoreActivation.human_charges
	CoreActivation.last_volley_fired = false
	var key := InputEventAction.new()
	key.action = "rotate_object"
	key.pressed = true
	_main.get_viewport().push_input(key)
	manager.rotate_selected_group(5.0 if charge else 10.0)
	var turned := tray.rotation.y
	assert_bool(manager.turn_is_held()).is_true()
	_press_on(enemy)
	await Boot.settle(get_tree(), 120)
	assert_bool(manager.turn_is_held()).is_false()
	assert_bool(_logged("is set down with its pose")).is_false()
	assert_bool(_logged("The table has changed")).is_false()
	if how == "split":
		assert_bool(_main._solo_target_mode.has("split_second")).is_true()
		assert_float(absf(angle_difference(turned, tray.rotation.y))).is_less(0.001)
	elif charge:
		assert_int(CoreActivation.human_charges).is_equal(charges + 1)
	else:
		assert_bool(CoreActivation.last_volley_fired).is_true()
		assert_float(absf(angle_difference(turned, tray.rotation.y))).is_less(0.001)


func test_the_cards_end_takes_a_turn_shift_and_r_hold() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	var manager: ObjectManager = _main.object_manager
	assert_bool(CoreActivation.session_open(guards.unit_id)).is_true()   # the walk to its place opened it
	manager.select_objects([tray])
	await Boot.settle(get_tree(), 30)
	var at := await _hold_button("End activation")
	_key(KEY_SHIFT)
	_key(KEY_R, true, true)
	assert_bool(manager.turn_is_held()).is_true()
	manager.rotate_selected_group(10.0)
	await Boot.settle(get_tree(), 3)
	var turned := tray.rotation.y
	Boot.click_canvas(_main.get_viewport(), at, false)
	assert_bool(manager.turn_is_held()).is_false()
	await Boot.settle(get_tree(), 30)
	_key(KEY_R, false, true)
	_key(KEY_SHIFT, false)
	await Boot.settle(get_tree(), 10)
	assert_bool(CoreActivation.session_open(guards.unit_id)).is_false()
	assert_bool(_logged("Guards activated")).is_true()
	assert_float(absf(angle_difference(turned, tray.rotation.y))).override_failure_message("the block turned on").is_less(0.001)
	assert_bool(_logged("is set down with its pose")).is_false()


func _log_index(part: String) -> int:
	var lines: Array = _main.battle_log.entries()
	for i in lines.size():
		if str(lines[i].text).contains(part):
			return i
	return -1


func _key(code: Key, pressed := true, shift := false) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = pressed
	key.shift_pressed = shift
	_main.get_viewport().push_input(key)


## R goes down and the selected block turns, and the key stays held.
func _turn_with_r_held(tray: RegimentTray) -> float:
	var key := InputEventAction.new()
	key.action = "rotate_object"
	key.pressed = true
	_main.get_viewport().push_input(key)
	_main.object_manager.rotate_selected_group(10.0)
	assert_bool(_main.object_manager.turn_is_held()).is_true()
	return tray.rotation.y


## The volley is fired with the pose the block stands in: the turn is set down first, then the dice.
func _assert_turned_then_fired() -> void:
	assert_bool(_main.object_manager.turn_is_held()).is_false()
	assert_int(_log_index("Pivot: Guards")).override_failure_message("the turn never landed").is_greater_equal(0)
	assert_int(_log_index("Guards fires Bow at")).override_failure_message("no volley").is_greater(_log_index("Pivot: Guards"))
	assert_bool(_logged("The table has changed")).is_false()


func _release_r() -> void:
	var key := InputEventAction.new()
	key.action = "rotate_object"
	_main.get_viewport().push_input(key)


## The button `text` goes down; letting go at the returned spot is what acts.
func _hold_button(text: String) -> Vector2:
	var shown: Button = null
	for button: Button in _main.find_children("*", "Button", true, false):
		if button.text == text and button.is_visible_in_tree():
			shown = button
	assert_object(shown).override_failure_message("no %s button" % text).is_not_null()
	var at: Vector2 = shown.get_global_rect().get_center()
	Boot.motion_canvas(_main.get_viewport(), at)
	await Boot.settle(get_tree(), 3)
	Boot.click_canvas(_main.get_viewport(), at, true)
	return at


## R turns the block while `text` is held, and the button is let go. Returns how the block stood when it was let go.
func _let_go_over(text: String, tray: RegimentTray) -> float:
	var at := await _hold_button(text)
	_turn_with_r_held(tray)
	await Boot.settle(get_tree(), 3)
	var turned := tray.rotation.y
	Boot.click_canvas(_main.get_viewport(), at, false)
	return turned


func _undo() -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_Z
	key.ctrl_pressed = true
	key.pressed = true
	_main.get_viewport().push_input(key)
	await Boot.settle(get_tree(), 10)


## Cancel takes the unit back to its start. A turn made under the held button belongs to the activation and goes back with
## it: neither the key coming up nor an Undo afterwards brings it again.
func test_cancel_let_go_while_r_is_held_takes_the_turn_back() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	var start := tray.rotation.y
	_main.object_manager.select_objects([tray])
	await Boot.settle(get_tree(), 30)
	await _let_go_over("Cancel", tray)
	await Boot.settle(get_tree(), 60)
	assert_bool(_main.object_manager.turn_is_held()).override_failure_message("the turn outlived the Cancel").is_false()
	_release_r()
	await Boot.settle(get_tree(), 10)
	await _undo()
	assert_float(absf(angle_difference(start, tray.rotation.y))).override_failure_message("the cancelled turn came back").is_less(0.001)
	assert_bool(_logged("Activate Guards first")).is_false()


## The End of the step after shooting: the turn lands inside the step, and nothing of it is left to tell or to undo after it.
func test_the_end_of_the_step_after_shooting_takes_the_turn_r_holds() -> void:
	var tray := await _after_shooting(true, 25, BLOCK_MOVE)
	var guards := UnitUtils.get_game_unit(tray)
	await Boot.settle(get_tree(), 30)
	var turned := await _let_go_over("End activation", tray)
	await Boot.settle(get_tree(), 60)
	assert_bool(CoreActivation.last_move_open(guards)).is_false()
	assert_bool(_main.object_manager.turn_is_held()).override_failure_message("the turn outlived its activation").is_false()
	_release_r()
	await Boot.settle(get_tree(), 10)
	await _undo()
	assert_float(absf(angle_difference(turned, tray.rotation.y))).override_failure_message("the finished block turned again").is_less(0.001)


## A sight preview reads the block and commits nothing: the turn lasts while R is down, whatever the cursor passes.
func test_a_preview_across_two_headings_keeps_the_turn_r_holds() -> void:
	var blocks := await _on_table(12.0, ObjectManager.MovementCap.ADVANCE, BLOCK_MOVE, false, false, false, -1, 0.0, false,
		"beside")
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	CoreActivation.close_session(_main, guards.unit_id)
	guards.unit_properties["bounding_roll"] = {"round": _armies.current_round, "in": 2.0, "rule": "Bounding"}
	assert_bool(CoreActivation.open_session(_main, guards)).is_true()
	await _drag(tray, tray.facing_dir() * (1.0 * INCH_M))
	_main.object_manager.select_objects([tray])
	await Boot.settle(get_tree(), 3)
	_main.solo_begin_targeting(guards, false)
	var logged: int = _main.battle_log.entries().size()
	_turn_with_r_held(tray)
	var camera: Camera3D = _main.get_viewport().get_camera_3d()
	for target: int in [1, 2]:
		var spot: Vector3 = UnitUtils.get_game_unit(blocks[target]).models[0].node.global_position
		Boot.motion_canvas(_main.get_viewport(), camera.unproject_position(spot + Vector3(0.0, 0.016, 0.0)))
		await Boot.settle(get_tree(), 30)
	assert_bool(_main.object_manager.turn_is_held()).override_failure_message("a preview set the turn down").is_true()
	assert_int(_main.battle_log.entries().slice(logged).filter(func(line) -> bool: return str(line.text).begins_with("Pivot: ")).size()).is_equal(0)
	_release_r()
	await Boot.settle(get_tree(), 10)
	assert_bool(_main.object_manager.turn_is_held()).is_false()


## Ctrl+Z is a command: the held turn lands first, so Undo takes back exactly that turn and the one before is still there.
func test_undo_while_r_is_held_takes_back_the_held_turn_only() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	CoreActivation.close_session(_main, UnitUtils.get_game_unit(tray).unit_id)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT   # no activation holds the block to one pivot
	_main.object_manager.select_objects([tray])
	await Boot.settle(get_tree(), 30)
	var start := tray.rotation.y
	_turn_with_r_held(tray)
	_release_r()
	await Boot.settle(get_tree(), 10)
	var first := tray.rotation.y
	_turn_with_r_held(tray)
	await _undo()
	_release_r()
	await Boot.settle(get_tree(), 10)
	assert_float(absf(angle_difference(first, tray.rotation.y))).override_failure_message("Undo took back more than the held turn").is_less(0.001)
	await _undo()
	assert_float(absf(angle_difference(start, tray.rotation.y))).override_failure_message("the first turn was lost").is_less(0.001)


## Fire! acts when the button is let go: a turn begun under the held button lands before the split volley reads the block.
func test_fire_let_go_while_r_is_held_takes_the_turn() -> void:
	var blocks := await _on_table(12.0, ObjectManager.MovementCap.ADVANCE, BLOCK_MOVE, false, false, false, -1, 0.0, false,
		"beside")
	var tray := blocks[0]
	var guards := UnitUtils.get_game_unit(tray)
	_main.object_manager.select_objects([tray])
	_main.solo_begin_targeting(guards, false)
	_main._solo_target_mode.merge({"split_first": UnitUtils.get_game_unit(blocks[2]), "split_b_names": ["Bow"],
		"split_rest_names": [], "split_visuals": []})
	_press_on(UnitUtils.get_game_unit(blocks[1]))
	await Boot.settle(get_tree(), 30)
	await _let_go_over("Fire!", tray)
	await Boot.settle(get_tree(), 120)
	_assert_turned_then_fired()


## Another player's table starts loading: a turn held with Shift+R lands, and the cursor turns nothing any more.
func test_a_loading_partner_ends_a_turn_shift_and_r_hold() -> void:
	var blocks := await _on_table(22.0, ObjectManager.MovementCap.ADVANCE)
	var tray := blocks[0]
	_main.object_manager.select_objects([tray])
	await Boot.settle(get_tree(), 3)
	_key(KEY_SHIFT)
	_key(KEY_R, true, true)
	assert_bool(_main.object_manager.turn_is_held()).is_true()
	_main.object_manager.rotate_selected_group(10.0)
	var turned := tray.rotation.y
	_main.network_manager.session_busy_changed.emit(true)
	assert_bool(_main.object_manager.turn_is_held()).is_false()
	Boot.motion_canvas(_main.get_viewport(), Vector2(40.0, 40.0))
	await Boot.settle(get_tree(), 10)
	assert_float(absf(angle_difference(turned, tray.rotation.y))).override_failure_message("the block turned on").is_less(0.001)
	_key(KEY_R, false)
	_key(KEY_SHIFT, false)
	_main.network_manager.session_busy_changed.emit(false)


## Charge mode with the first enemy `gap_in` inches ahead (its front to the block's front).
func _charge_table(gap_in: float, scenario := "", epoch := BLOCK_MOVE) -> Array[RegimentTray]:
	var blocks := await _on_table(gap_in + 1.97, CoreActivation.CAP_CHARGE, epoch, false, false, false, -1, 0.0, false, scenario)
	var guards := UnitUtils.get_game_unit(blocks[0])
	CoreActivation.close_session(_main, guards.unit_id)
	for member: GameUnit in [guards] + guards.get_attached_heroes():
		member.unit_properties["faction_folder"] = "dark_elves"   # their Rapid Charge is worth 4" against a marked enemy
	return blocks


## `rules` on the enemy `tray` holds, with a Rapid Charge Mark when `marked`; the session reads the table afterwards.
func _mark(tray: RegimentTray, rules: Array, marked := false) -> void:
	var enemy := UnitUtils.get_game_unit(tray)
	enemy.unit_properties["special_rules"] = rules
	if marked:
		enemy.unit_properties["spell_records"] = [{"spell": "Rapid Charge Mark", "hit_mod": 0, "def_mod": 0, "casting_mod": 0,
			"morale_mod": 0, "range_in": 0, "advance_in": 0, "rush_in": 0, "grants_rule": "Rapid Charge", "scope": "",
			"trigger": "attackers", "beneficiary": "attackers", "consumption": "none", "expires": "round", "duration": "",
			"value": 1, "rule": "", "source": "test"}]


func _open_charge(tray: RegimentTray) -> GameUnit:
	var guards := UnitUtils.get_game_unit(tray)
	assert_bool(CoreActivation.open_session(_main, guards)).is_true()
	_main.object_manager.select_objects([tray])
	_main.object_manager.set_movement_cap(CoreActivation.CAP_CHARGE)
	await Boot.settle(get_tree(), 3)
	return guards


func test_the_ring_of_a_block_reads_the_cut_of_its_only_enemy() -> void:
	var blocks := await _charge_table(11.0)
	_mark(blocks[1], ["Melee Shrouding"])
	var guards := await _open_charge(blocks[0])
	assert_float(CoreActivation.bands(_main, guards)["charge"]).is_equal_approx(9.0, 0.01)


func test_a_charge_drag_onto_a_marked_enemy_names_it_at_the_drop() -> void:
	var blocks := await _charge_table(14.0)
	_mark(blocks[1], [], true)
	var guards := await _open_charge(blocks[0])
	var gap := CoreActivation.melee_gap_in(guards, UnitUtils.get_game_unit(blocks[1]))
	var from := blocks[0].global_position
	await _drag(blocks[0], blocks[0].facing_dir() * (gap * INCH_M))
	assert_float(blocks[0].global_position.distance_to(from) / INCH_M).override_failure_message("the drag did not reach").is_greater(gap - 0.5)
	assert_bool(_logged("charge reach against")).is_true()
	assert_bool(_logged("Drop refused")).is_false()


func test_a_charge_drag_onto_two_enemies_names_neither() -> void:
	var blocks := await _charge_table(14.0, "beside")
	var side := blocks[1].global_basis.x
	blocks[2].global_transform = blocks[1].global_transform
	# three 25 mm files to each side, so both are in the charger's way; the flank block is one rank less deep
	blocks[2].global_position += side * (75.0 / 1000.0) - blocks[0].facing_dir() * (12.5 / 1000.0)
	blocks[1].global_position -= side * (75.0 / 1000.0)
	await Boot.settle(get_tree(), 3)
	_mark(blocks[1], [], true)
	_mark(blocks[2], [], true)
	var guards := await _open_charge(blocks[0])
	var gap := CoreActivation.melee_gap_in(guards, UnitUtils.get_game_unit(blocks[1]))
	var from := blocks[0].global_position
	await _drag(blocks[0], blocks[0].facing_dir() * (gap * INCH_M))
	assert_float(blocks[0].global_position.distance_to(from) / INCH_M).override_failure_message("two names, one taken").is_equal_approx(12.0, 0.2)
	assert_bool(_logged("Move shortened")).is_true()


## Drags `blocks[0]` `short_in` short of base contact with the enemy `blocks[1]` holds, the movement limit on.
func _drag_at(blocks: Array[RegimentTray], guards: GameUnit, short_in := 0.0) -> float:
	GraphicsSettings.enforce_movement_limit = true
	var gap := CoreActivation.melee_gap_in(guards, UnitUtils.get_game_unit(blocks[1]))
	var from := blocks[0].global_position
	await _drag(blocks[0], blocks[0].facing_dir() * ((gap - short_in) * INCH_M))
	return blocks[0].global_position.distance_to(from) / INCH_M


func test_end_without_a_fight_takes_the_long_drop_the_release_took(epoch: int, guest: bool,
		test_parameters := [[BLOCK_MOVE, false], [222, false], [222, true]]) -> void:
	var blocks := await _charge_table(14.0, "", epoch)
	_mark(blocks[1], [], true)
	var guards := await _open_charge(blocks[0])
	if guest:
		var net: SkirmishTable.WireNet = auto_free(SkirmishTable.WireNet.new())
		net.army_manager = _armies
		_main.network_manager = net
	assert_float(await _drag_at(blocks, guards)).is_greater(13.5)
	await _main.radial_menu_controller.card_end_activation(guards)
	assert_bool(_logged("beyond the Charge move")).is_false()
	assert_bool(CoreActivation.session_open(guards.unit_id)).override_failure_message("End left the activation open").is_false()


func test_a_bystander_beside_the_flank_does_not_cancel_the_charge() -> void:
	var blocks := await _charge_table(14.0, "beside", 222)
	var side := blocks[1].global_basis.x.normalized()
	blocks[2].global_transform = blocks[1].global_transform
	blocks[2].global_position += side * (5.52 * INCH_M) - blocks[0].facing_dir() * (1.0 * INCH_M)
	await Boot.settle(get_tree(), 3)
	_mark(blocks[1], [], true)
	var guards := await _open_charge(blocks[0])
	assert_float(await _drag_at(blocks, guards)).is_greater(13.5)
	assert_float(CoreActivation.melee_gap_in(guards, UnitUtils.get_game_unit(blocks[2]))).is_between(0.3, 0.9)
	assert_bool(_logged("Move shortened")).is_false()


func test_a_flush_drop_on_a_shrouded_enemy_is_held_to_its_band_at_once() -> void:
	var blocks := await _charge_table(11.0, "beside", 222)
	blocks[2].global_position = blocks[1].global_position + blocks[0].facing_dir() * (12.0 * INCH_M)
	await Boot.settle(get_tree(), 3)
	_mark(blocks[1], ["Melee Shrouding"])
	var guards := await _open_charge(blocks[0])
	assert_float(await _drag_at(blocks, guards)).is_equal_approx(9.0, 0.2)
	assert_bool(_logged("Move shortened")).is_true()


## A hand does not set a block down base to base: a little short of the enemy still means that enemy, and Fight closes it.
func test_a_long_drop_a_fifth_of_an_inch_short_still_fights() -> void:
	var blocks := await _charge_table(14.0, "", 222)
	_mark(blocks[1], [], true)
	var guards := await _open_charge(blocks[0])
	var enemy := UnitUtils.get_game_unit(blocks[1])
	assert_float(await _drag_at(blocks, guards, 0.2)).is_greater(13.3)
	assert_float(CoreActivation.melee_gap_in(guards, enemy)).is_between(0.1, 0.25)
	var charges := CoreActivation.human_charges
	assert_bool(await CoreActivation.human_charge(_main, guards, enemy)).is_true()
	assert_int(CoreActivation.human_charges).is_equal(charges + 1)
	assert_bool(_logged("no way into contact")).is_false()
	assert_bool(_logged("Melee result")).is_true()


