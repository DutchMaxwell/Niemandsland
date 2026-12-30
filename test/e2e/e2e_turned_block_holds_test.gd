extends GdUnitTestSuite
## A Regiments block that only turned has held its ground (AoF: Regiments Advanced Rules v3.6.1, Hold and Pivoting):
## a Hold turns by up to 180 degrees and the turn is not movement, whatever pace the selector shows (Start always
## declares Advance). Real: main.tscn, a tray formed by the army manager, the card, the cursor turn, the shot, the drag.

const INCH := 0.0254
const Boot := preload("res://test/e2e/e2e_boot.gd")
const Flow := preload("res://test/e2e/school_flow.gd")

var _t: SkirmishTable
var _block: GameUnit
var _foe: GameUnit
var _tray: RegimentTray
var _yaw := 0.0
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	if _t != null:
		_t.teardown()
	_t = null


## The enemy stands `foe_in` inches away in the direction `foe_deg` from the block's front, so only a turned block faces it.
func _table(foe_deg := 120.0, weapon: Dictionary = {}, rules: Array = [], walled := false, foe_in := 12.0,
		epoch := 222, later := false) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(epoch)
	_block = _t.unit("aofr", 1, "Brutes", 10, 1, 0.0, 0.0, weapon, rules)
	_foe = _t.unit("aofr", 2, "Foe", 5, 1, foe_in * sin(deg_to_rad(foe_deg)), foe_in * cos(deg_to_rad(foe_deg)))
	for u: GameUnit in [_block, _foe]:
		for m: ModelInstance in u.models:
			m.node.add_to_group("miniature")
		for key in ["base_size_round", "base_width_mm", "base_depth_mm"]:
			u.unit_properties[key] = 25
	_block.unit_properties["regiment_mode"] = true
	if rules.has("Bounding"):
		_block.unit_properties["faction_folder"] = "goblins"   # a faction rule: the harness's own faction has none
	if rules.has("Ethereal"):
		_block.unit_properties["faction_folder"] = "shadow_stalkers"   # a faction rule: the harness's own faction has none
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray as RegimentTray
	await _t.runner.simulate_frames(4)
	if walled:
		_wall()   # before the Start: the core reads the ground there
	if later:
		SoloHarness.press_deploy_ui_button.call_deferred(_t.main, "Later")
	assert_bool(await _t.start(_block)).override_failure_message(_said()).is_true()
	if later:
		await _t.runner.simulate_frames(2)
	_yaw = _tray.rotation.y


func _said() -> String:
	return "\n".join(_t.lines.slice(-8))


## The turn a player makes with the mouse: the gesture, the block following the pointer, the release. The headless
## pointer does not warp, so the camera is shifted until the ray under it hits the wanted spot.
func _cursor_turn(degrees: float) -> void:
	var om: Node3D = _t.main.object_manager
	var viewport: Viewport = _t.main.get_viewport()
	var camera := viewport.get_camera_3d()
	var yaw := _tray.rotation.y + deg_to_rad(degrees)
	var target := _tray.global_position + Vector3(sin(yaw), 0, cos(yaw)) * 0.25
	target.y = 0.0
	om._deselect_all()
	om._add_to_selection(_tray)
	om.begin_rotation_capture()
	Boot.motion_canvas(viewport, camera.unproject_position(target))
	var saved := camera.global_position
	var cursor: Vector3 = om.get_cursor_table_position()
	camera.global_position += Vector3(target.x - cursor.x, 0, target.z - cursor.z)
	camera.force_update_transform()
	camera.reset_physics_interpolation()
	await Boot.settle(get_tree(), 2)
	om.step_regiment_cursor_rotation(0.016)
	camera.global_position = saved
	om.commit_rotation_capture()
	await Boot.settle(get_tree(), 3)


## A drag of the tray by `by` metres on the table.
func _drag(by: Vector3) -> void:
	var om: Node3D = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var at := _tray.global_position * Vector3(1, 0, 1)
	om._deselect_all()
	om._add_to_selection(_tray)
	om._start_dragging(cam.unproject_position(at))
	for i in 4:
		om._update_drag(cam.unproject_position(at + by * (i + 1) / 4.0))
		await _t.runner.simulate_frames(1)
	om._stop_dragging()
	await get_tree().create_timer(0.4).timeout


## Ground no line of sight crosses, between the two blocks and clear of both.
func _wall() -> void:
	var o: Node3D = _t.main.terrain_overlay
	var way := (_foe.models[2] as ModelInstance).node.global_position - _tray.global_position
	var across := way.cross(Vector3.UP).normalized()
	for t in range(55, 66):
		for side in range(-5, 6):
			var p := _tray.global_position + way * t / 100.0 + across * side * INCH
			o.grid_cells[o.world_to_cell(p * Vector3(1, 0, 1))] = o.TerrainType.CONTAINER


func _turned() -> float:
	return rad_to_deg(angle_difference(_yaw, _tray.rotation.y))


func test_a_turn_under_advance_is_a_hold(degrees: int, test_parameters := [[43], [120]]) -> void:
	await _table()
	await _cursor_turn(float(degrees))
	assert_float(_turned()).override_failure_message(_said()).is_equal_approx(float(degrees), 0.2)
	await _t.end(_block)
	await _t.runner.simulate_frames(5)
	assert_bool(_block.is_activated).override_failure_message(_said()).is_true()
	assert_int(_t.count("Pivot: Brutes turns %d degrees (Hold: up to 180)" % degrees)).override_failure_message(_said()).is_equal(1)
	assert_bool(CoreActivation.unit_held(_block, _t.main.opr_army_manager.current_round)) \
		.override_failure_message("stamped as moved this round\n" + _said()).is_true()
	assert_float(_turned()).is_equal_approx(float(degrees), 0.2)


func test_under_rush_a_turned_block_still_shoots() -> void:
	await _table()
	Flow.set_mode(_t.main, ObjectManager.MovementCap.RUSH)
	await _cursor_turn(90.0)   # a turn the old reading took too, so that only the Rush is in question
	assert_float(_turned()).override_failure_message(_said()).is_equal_approx(90.0, 0.2)
	await _t.aim(_block, _foe)
	await _t.runner.simulate_frames(20)
	assert_bool(_t.toast_shows("cannot shoot")).override_failure_message(_said()).is_false()
	assert_int(_t.count("Brutes fires at Foe")).override_failure_message(_said()).is_equal(1)


func test_120_degrees_and_then_a_step_is_refused() -> void:
	await _table()
	await _cursor_turn(120.0)
	var was := _tray.global_position
	await _drag(Vector3(0, 0, 2) * INCH)
	assert_float(_tray.global_position.distance_to(was)).override_failure_message(_said()).is_less(0.001)
	assert_bool(_t.toast_shows("up to 90")).override_failure_message(_said() + _t.toast_text()).is_true()


## Bounding: a turn and a step inside the rolled inches are still a Hold, so a Rush shoots, also after a turn past 90
## degrees. Before 250 it is a Rush.
func test_a_bounding_block_turns_steps_and_still_shoots(degrees: int, epoch: int, holds: bool,
		test_parameters := [[60, 250, true], [120, 250, true], [60, 249, false]]) -> void:
	await _table(float(degrees), {}, ["Bounding"], false, 12.0, epoch)
	assert_float(CoreActivation.rolled_inches(_block)).override_failure_message("nothing rolled\n" + _said()).is_greater_equal(2.0)
	Flow.set_mode(_t.main, ObjectManager.MovementCap.RUSH)
	await _cursor_turn(float(degrees))
	var was := _tray.global_position
	await _drag(Vector3(sin(_tray.rotation.y), 0, cos(_tray.rotation.y)) * 0.8 * INCH)
	assert_float(_tray.global_position.distance_to(was) / INCH).override_failure_message(_said() + _t.toast_text()).is_equal_approx(0.8, 0.1)
	await _t.aim(_block, _foe)
	await _t.runner.simulate_frames(20)
	assert_int(_t.count("Brutes fires at Foe")).override_failure_message(_said() + _t.toast_text()).is_equal(1 if holds else 0)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.ends_with("and still holds")).size()) \
		.override_failure_message(_said()).is_equal(1 if holds else 0)


## The Dangerous test before the shot takes the block's last squad model: the block had held by turning, so the Hero who is
## left has held too.
func test_a_hero_left_by_the_dangerous_test_has_held() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(222)
	_block = _t.unit("aofr", 1, "Brutes", 1, 1, 0.0, 0.0)
	_foe = _t.unit("aofr", 2, "Foe", 5, 1, 12.0 * sin(deg_to_rad(37.0)), 12.0 * cos(deg_to_rad(37.0)))
	var captain := _t.unit("aofr", 1, "Captain", 1, 3, 1.0, 0.0)
	for u: GameUnit in [_block, _foe, captain]:
		for m: ModelInstance in u.models:
			m.node.add_to_group("miniature")
		for key in ["base_size_round", "base_width_mm", "base_depth_mm"]:
			u.unit_properties[key] = 25
	EquipmentDistributor.attach_hero_to_unit(captain, _block)
	_block.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray as RegimentTray
	await _t.runner.simulate_frames(4)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(_tray.global_position * Vector3(1, 0, 1))] = o.TerrainType.DANGEROUS
	assert_bool(await _t.start(_block)).override_failure_message(_said()).is_true()
	await _cursor_turn(37.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 0, 0, 0])).is_true()   # the squad model's die is a 1
	await _t.aim(_block, _foe)
	await _t.runner.simulate_frames(20)
	assert_int(_block.get_alive_count()).override_failure_message(_said()).is_equal(0)
	assert_int(captain.get_alive_count()).override_failure_message(_said()).is_equal(1)
	var marks := func(u: GameUnit) -> Array: return [int(u.unit_properties.get("moved_round", -1)), int(u.unit_properties.get("act_moved_round", -1))]
	for u: GameUnit in [_block, captain]:
		assert_array(marks.call(u)).override_failure_message("table, %s\n%s" % [u.get_name(), _said()]).is_equal([-1, -1])


## An Indirect gun has to turn towards its target first, and a turn on the spot is still the Hold it asks for, whatever the
## selector shows. The last row has no Indirect: the ground does hide the enemy.
func test_an_indirect_gun_fires_after_a_turn_on_the_spot_and_not_after_a_step(mode: int, step_in: float, rule: String,
		fires: int, test_parameters := [[ObjectManager.MovementCap.ADVANCE, 0.0, "Indirect", 1],
		[ObjectManager.MovementCap.RUSH, 0.0, "Indirect", 1], [ObjectManager.MovementCap.ADVANCE, 1.0, "Indirect", 0],
		[ObjectManager.MovementCap.ADVANCE, 0.0, "AP(1)", 0]]) -> void:
	await _table(40.0, {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 10, "rules": [rule]}, ["Artillery"], true, 18.0)
	Flow.set_mode(_t.main, mode)
	await _cursor_turn(40.0)
	assert_float(_turned()).override_failure_message(_said()).is_equal_approx(40.0, 0.2)
	if step_in > 0.0:
		var was := _tray.global_position
		await _drag(Vector3(sin(_tray.rotation.y), 0, cos(_tray.rotation.y)) * step_in * INCH)
		assert_float(_tray.global_position.distance_to(was) / INCH).override_failure_message(_said()).is_equal_approx(step_in, 0.1)
	assert_bool(_t.main.drag_line_to(_block, _foe, {}) != null).override_failure_message("the table's own sight answer\n" + _said()) \
		.is_equal(fires == 1)
	await _t.aim(_block, _foe)
	await _t.runner.simulate_frames(20)
	assert_int(_t.count("Brutes fires at Foe")).override_failure_message(_said() + _t.toast_text()).is_equal(fires)
	assert_bool(_said().contains("no model has line of sight") or _t.toast_shows("line of sight")).override_failure_message(_said()) \
		.is_equal(fires == 0)


## A hand that shook while turning: grab, drift 0.05", turn 60 degrees, release, End. The table takes back every drift under
## 0.1" at the release, so the block ends turned on its start centre - a single base and a block with a short last rank alike,
## here and at the table the frames are sent to.
func test_a_drift_while_turning_ends_on_the_start_centre(models: int, test_parameters := [[1], [8]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(222)
	_block = _t.unit("aofr", 1, "Brutes", models, 1, 0.0, 0.0)
	_t.unit("aofr", 2, "Foe", 1, 1, 20.0, 14.0)
	for m: ModelInstance in _block.models:
		m.node.add_to_group("miniature")
	for key in ["base_size_round", "base_width_mm", "base_depth_mm"]:
		_block.unit_properties[key] = 25
	_block.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray as RegimentTray
	_tray.set_meta("network_id", 9001)   # an imported tray has one: without it no frame names the tray
	_t.main.object_manager._network_manager = _t.net   # the harness swaps the door of main and the card only
	await _t.runner.simulate_frames(4)
	assert_bool(await _t.start(_block)).override_failure_message(_said()).is_true()
	var from := _tray.global_transform
	var local: Array = _block.models.map(func(m: ModelInstance) -> Vector3: return from.affine_inverse() * m.node.global_position)
	var box := AABB(local[0], Vector3.ZERO)
	for p: Vector3 in local:
		box = box.expand(p)
	var centre := box.get_center()
	var om: Node3D = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var at := from.origin * Vector3(1, 0, 1)
	om.select_objects([_tray])
	om._start_dragging(cam.unproject_position(at))
	om._update_drag(cam.unproject_position(at + Vector3.RIGHT * 0.05 * INCH))
	om.begin_rotation_capture()
	om.rotate_selected_group(60.0)
	om.commit_rotation_capture()
	om._stop_dragging()
	await get_tree().create_timer(0.4).timeout
	await _t.end(_block)
	await Boot.settle(get_tree(), 5)
	assert_float(absf(rad_to_deg(angle_difference(from.basis.get_euler().y, _tray.rotation.y)))).is_equal_approx(60.0, 0.05)
	assert_float((_tray.global_transform * centre).distance_to(from * centre)).override_failure_message(_said()).is_less(0.02 * INCH)
	# The other table: the last place sent for the tray is the start (its turn travels with main's held-key broadcast).
	var sent := _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f.t) == "rpc" and str(f.p.m) == "move_objects_batch_networked" and int(f.p.a[0][0]) == 9001)
	assert_array(sent).override_failure_message(_said()).is_not_empty()
	if not sent.is_empty():
		var sent_at: Array = sent.back().p.a[0]
		assert_float(Vector3(sent_at[1], sent_at[2], sent_at[3]).distance_to(from.origin)).is_less(0.02 * INCH)
	for i in _block.models.size():
		assert_float((_block.models[i] as ModelInstance).node.global_position.distance_to(_tray.global_transform * (local[i] as Vector3))).is_less(0.02 * INCH)


## A turn taken back after a refused step and made again speaks once: the first Pivot line already stands.
func test_a_turn_taken_back_after_a_refused_step_is_logged_once() -> void:
	await _table()
	await _cursor_turn(120.0)
	await _drag(Vector3(0, 0, 2) * INCH)
	assert_bool(_t.toast_shows("up to 90")).override_failure_message(_said() + _t.toast_text()).is_true()
	_t.main.undo_manager.undo()
	await Boot.settle(get_tree(), 3)
	await _cursor_turn(120.0)
	await _t.end(_block)
	await _t.runner.simulate_frames(5)
	assert_int(_t.count("Pivot: Brutes turns 120 degrees (Hold: up to 180)")) \
		.override_failure_message(_said()).is_equal(1)


## The later Ethereal landing is still offered when a shooting block only turned on the spot: the turn is a Hold, and the
## landing check has to read the block's pose and ranks like the walk did.
func test_an_ethereal_block_that_turns_is_offered_its_later_landing() -> void:
	await _table(120.0, {}, ["Ethereal"], false, 12.0, 222, true)
	await _cursor_turn(120.0)
	assert_float(_turned()).override_failure_message(_said()).is_equal_approx(120.0, 0.2)
	var asked := [false]
	_land_when_asked(asked)
	await _t.aim(_block, _foe)
	await _t.runner.simulate_frames(20)
	assert_bool(asked[0]).override_failure_message("no Ethereal landing after the pivot\n" + _said()).is_true()
	assert_int(_t.count("Brutes fires at Foe")).override_failure_message(_said()).is_equal(1)


func _land_when_asked(asked: Array) -> void:
	for i in 600:
		await get_tree().process_frame
		if _t == null or not is_instance_valid(_t.main) or asked[0]:
			return
		var ghost := _t.main.get_node_or_null("TeleportLanding") as PlacementGhost
		if ghost == null:
			continue
		asked[0] = true
		ghost._cursor = ghost._cursor + Vector3(3.0 * INCH, 0.0, 0.0)
		ghost._finish(ghost.is_valid_now())
