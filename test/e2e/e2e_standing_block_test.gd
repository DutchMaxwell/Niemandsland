extends GdUnitTestSuite
## A host autosave and the full state for a new arrival must agree with the confirmed table.

const Host := preload("res://test/support/roll_off_facade.gd")
const Boot := preload("res://test/e2e/e2e_boot.gd")

var _t: SkirmishTable
var _block: GameUnit
var _hero: GameUnit
var _tray: RegimentTray
var _stood: Transform3D
var _anchor: Vector3
var _at := {}
var _answers: Array


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(213)
	_t.seat_guest(12.0)
	_t.net.my_slot = 1
	_t.net.is_host = true
	SoloHarness.instant(_t.main, false)
	_block = _t.unit("aofr", 1, "Guard", 3, 1, 0.0, 0.0)
	_hero = _t.unit("aofr", 1, "Captain", 1, 3, 0.0, -1.5)
	EquipmentDistributor.attach_hero_to_unit(_hero, _block)
	_block.unit_properties["regiment_mode"] = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray
	await _t.runner.simulate_frames(4)
	_at.clear()
	for unit in [_block, _hero]:
		for model in unit.models:
			assert_object(model.node.get_parent()).is_same(_tray)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
			model.node.set_meta("game_unit", unit)
			_at[model.node] = model.node.global_position
	_stood = _tray.global_transform
	_anchor = _tray.core_pose().anchor
	_t.net.wire.clear()


func after_test() -> void:
	_t.teardown()


func _vec(p: Array) -> Vector3:
	return Vector3(p[0], p[1], p[2])


func _check(state: Dictionary) -> void:
	for unit in [_block, _hero]:
		var row: Dictionary = state.game_units.filter(func(u): return u.unit_id == unit.unit_id).front()
		if unit == _block:
			assert_bool(_vec(row.regiment.tray_pos).is_equal_approx(_stood.origin)).is_true()
			assert_bool(_vec(row.regiment.anchor).is_equal_approx(_anchor)).is_true()
			assert_float(float(row.regiment.tray_rot_y)).is_equal_approx(_stood.basis.get_euler().y, 0.00001)
		for i in unit.models.size():
			var confirmed: Vector3 = _at[unit.models[i].node]
			assert_bool(_vec(row.model_positions[i].position).is_equal_approx(confirmed)).is_true()
			var objects: Array = state.objects.filter(func(o): return o.get("game_unit_id") == unit.unit_id and int(o.model_index) == i)
			assert_int(objects.size()).is_equal(1)
			if objects.size() == 1:
				assert_bool(_vec(objects[0].position).is_equal_approx(confirmed)).is_true()


func _check_snapshots() -> void:
	var shown := _tray.global_transform
	var picker: Object = _tray.preview.picker
	assert_bool(_t.main.save_manager.activation_start.is_empty()).is_true()
	var auto := SoloHarness.autosave(_t.main)
	auto.test_slot_dir = "user://test_standing_block"
	auto.set_lesson_paused(false)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(auto.test_slot_dir))
	var path := AutosaveController.next_slot_path(auto.test_slot_dir)
	var timer: Timer = auto.find_children("*", "Timer", false, false).front()
	timer.timeout.emit()
	assert_bool(FileAccess.file_exists(path)).is_true()
	if FileAccess.file_exists(path):
		_check(JSON.parse_string(FileAccess.get_file_as_string(path)))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(auto.test_slot_dir))
	assert_bool(_tray.global_transform.is_equal_approx(shown)).is_true()
	assert_object(_tray.preview.picker).is_same(picker)
	_t.net.peer_to_slot[3] = 3
	_t.net.slot_to_peer[3] = 3
	_t.net.connected_peers.append(3)
	Host.new(_t.main).sync_state_to_peer(3)
	var frames := _t.net.wire.filter(func(f): return f.t == "sync_game_state")
	assert_int(frames.size()).is_equal(1)
	if frames.size() == 1:
		_check(frames[0].p.state)
	assert_bool(_tray.global_transform.is_equal_approx(shown)).is_true()
	assert_object(_tray.preview.picker).is_same(picker)


func test_late_shaken_correction_during_a_guest_preview() -> void:
	_t.net.my_slot = 2
	_t.net.is_host = false
	for unit in [_block, _hero]:
		unit.unit_properties["player_id"] = 2
	CoreActivation.announce(_t.main, _block)
	var checks := _t.net.wire.filter(func(f): return f.t == "activation_check")
	assert_int(checks.size()).is_equal(1)
	if checks.size() != 1:
		return
	var announced: Dictionary = checks[0].p
	assert_array(announced.units).contains_exactly_in_any_order([_block.unit_id, _hero.unit_id])
	var other := announced.duplicate(true)
	for row in other.rows:
		if row[0] == _block.unit_id:
			row[2] = [not _block.is_shaken, _block.is_fatigued]
	other.digest = JSON.stringify(other.rows).sha256_text()
	_tray.preview = {"stood": _stood, "picker": self}
	_tray.global_position.x += 0.0508
	_tray.global_rotation.y += 1.0
	var shown := _tray.global_transform
	_t.net.wire.clear()
	CoreActivation.on_mismatch(_t.main, other, 3)
	var sent := _t.net.wire.map(func(f): return f.p.m if f.t == "rpc" else f.t)
	assert_array(sent).contains_exactly(["sync_unit_marker", "sync_log_event", "activation_check"])
	for frame in _t.net.wire:
		if frame.t == "activation_check":
			assert_int(frame.to).is_equal(3)
			assert_int(frame.p.retry).is_equal(1)
			assert_array(frame.p.rows).contains_exactly(announced.rows)
			assert_str(frame.p.digest).is_equal(announced.digest)
	assert_bool(_tray.global_transform.is_equal_approx(shown)).is_true()
	assert_object(_tray.preview.picker).is_same(self)
	_t.net.wire.clear()
	CoreActivation.on_check(_t.main, other, 3)
	assert_int(_t.net.wire.size()).is_equal(1)
	for frame in _t.net.wire:
		assert_str(frame.t).is_equal("activation_mismatch")
		assert_array(frame.p.rows).contains_exactly(announced.rows)
		assert_str(frame.p.ours).is_equal(announced.digest)
	assert_bool(_tray.global_transform.is_equal_approx(shown)).is_true()
	assert_object(_tray.preview.picker).is_same(self)
	_tray.global_transform = _stood
	_tray.preview.clear()


func test_standing_block_during_a_preview() -> void:
	_tray.preview = {"stood": _stood, "picker": self}
	_tray.global_position.x += 0.0508
	_tray.global_rotation.y += 1.0
	_check_snapshots()
	RegimentTray.broadcast_poses(_t.net, _block.get_alive_models())
	var poses := _t.net.wire.filter(func(f): return f.p is Dictionary and f.p.get("m") == "sync_regiment_pose")
	assert_int(poses.size()).is_equal(1)
	if poses.size() == 1:
		assert_bool(_stood.origin.is_equal_approx(poses[0].p.a[1])).is_true()
		assert_float(poses[0].p.a[2]).is_equal_approx(_stood.basis.get_euler().y, 0.00001)
	_tray.global_transform = _stood
	_tray.preview.clear()


func _ask(ctx: Dictionary) -> void:
	_answers.append(await SoloHarness.owner_choice(_t.main, _block, "post_melee:" + _block.unit_id, ["3", "consolidate", "block"], ctx))


func _click(button: Button) -> void:
	var point := button.get_global_transform_with_canvas() * (button.size / 2)
	Boot.click_canvas(_t.main.get_viewport(), point, true)
	Boot.click_canvas(_t.main.get_viewport(), point, false)
	await _t.runner.simulate_frames(3)


func test_save_and_join_before_stay(refused: bool, test_parameters := [[false], [true]]) -> void:
	_answers = []
	var ctx := {}
	if refused:
		var option := "pose:%.9f;%.9f,%.9f" % [_stood.basis.get_euler().y, _anchor.x + 0.0508, _anchor.z]
		ctx = {"retry": {"option": option, "reason": "Pick another position"}}
	_ask.call_deferred(ctx)
	await _t.runner.simulate_frames(4)
	var card: PromptCard
	for child in _t.main.get_children():
		if child is PromptCard:
			card = child
	assert_object(card).is_not_null()
	if card == null:
		return
	var vp: Viewport = _t.main.get_viewport()
	var cam := vp.get_camera_3d()
	var a := cam.unproject_position(_stood.origin)
	var b := cam.unproject_position(_stood.origin + Vector3.RIGHT * 0.0508)
	if not refused:
		await _click(card.ok_button)
		Boot.click_canvas(vp, a, true)
		Boot.motion_canvas(vp, b, b - a)
		await _t.runner.simulate_frames(2)
	assert_float(_tray.global_position.distance_to(_stood.origin)).is_equal_approx(0.0508, 0.0001)
	_check_snapshots()
	if not refused:
		Boot.click_canvas(vp, b, false)
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _t.runner.simulate_frames(3)
	assert_bool(card.visible).is_true()
	await _click(card.cancel_button)
	assert_int(_answers.size()).is_equal(1)
	if _answers.size() == 1:
		var answer := "pose:%.9f;%.9f,%.9f" % [_stood.basis.get_euler().y, _anchor.x, _anchor.z]
		assert_str(_answers[0]).is_equal(answer)
	assert_bool(_tray.preview.is_empty()).is_true()
	assert_bool(_tray.global_transform.is_equal_approx(_stood)).is_true()
	for node in _at:
		assert_bool(node.global_position.is_equal_approx(_at[node])).is_true()
