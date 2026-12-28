extends GdUnitTestSuite
## A Shaken Regiments block may turn up to 90 degrees when it is activated and otherwise stays idle (AoF: Regiments
## Advanced Rules v3.6.1, p.8, p.12). A turn the player makes by hand between Activate and End IS that turn: the
## activation ends and the block recovers. Anything else is refused as it is done, not at the End.
## Real: main.tscn, a tray formed by the army manager, the card's Activate and End, the turn gesture, the drag, undo.

const INCH := 0.0254

var _t: SkirmishTable
var _block: GameUnit
var _tray: RegimentTray
var _yaw := 0.0
var _enforce := GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforce
	if _t != null:
		_t.teardown()
	_t = null


## `hero`: a Hero joins the block and he alone is Shaken, which makes the whole unit Shaken.
func _table(epoch := 214, shaken := true, start_deg := 0.0, hero := false, fallen := false) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(epoch)
	_block = _t.unit("aofr", 1, "Brutes", 10, 1, 0.0, 0.0)
	_t.unit("aofr", 2, "Foe", 1, 1, 20.0, 14.0)
	for m: ModelInstance in _block.models:
		m.node.add_to_group("miniature")
	for key in ["base_size_round", "base_width_mm", "base_depth_mm"]:   # as an imported unit carries them
		_block.unit_properties[key] = 25
	_block.unit_properties["regiment_mode"] = true
	if hero:
		var captain := _t.unit("aofr", 1, "Captain", 1, 3, 0.0, -1.5)
		captain.models[0].node.add_to_group("miniature")
		for key in ["base_size_round", "base_width_mm", "base_depth_mm"]:
			captain.unit_properties[key] = 25
		EquipmentDistributor.attach_hero_to_unit(captain, _block)
		captain.is_shaken = true
	_tray = _t.main.opr_army_manager.form_regiment(_block).tray as RegimentTray
	if fallen:
		_t.main.opr_army_manager.apply_regiment_wounds(_tray.get_meta("regiment"), _block.models.size())
	_tray.rotate_y(deg_to_rad(start_deg))
	_block.is_shaken = shaken
	await _t.runner.simulate_frames(4)
	assert_bool(await _t.start(_block)).override_failure_message(_said()).is_true()
	_yaw = _tray.rotation.y


func _said() -> String:
	return "\n".join(_t.lines.slice(-8))


## One turn gesture, as the turn key makes it.
func _turn(degrees: float) -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(_tray)
	om.begin_rotation_capture()
	om.rotate_selected_group(degrees)
	om.commit_rotation_capture()
	await _t.runner.simulate_frames(3)


func _turned() -> float:
	return rad_to_deg(angle_difference(_yaw, _tray.rotation.y))


func _assert_recovered(line: String) -> void:
	SoloHarness.instant(_t.main, false)
	_t.end.call_deferred(_block)
	await _t.runner.simulate_frames(6)
	assert_bool(_has_question()).is_false()
	assert_bool(_block.is_activated).override_failure_message(_said()).is_true()
	assert_bool(_block.is_shaken).override_failure_message(_said()).is_false()
	assert_int(_t.count(line)).override_failure_message(_said()).is_equal(1)


func test_a_turn_by_hand_ends_the_activation(degrees: float, line: String, test_parameters := [
		[19.0, "Shaken: Brutes turns 19 degrees and stays idle"],
		[-90.0, "Shaken: Brutes turns -90 degrees and stays idle"]]) -> void:
	await _table()
	await _turn(degrees)
	assert_float(_turned()).is_equal_approx(degrees, 0.05)
	await _assert_recovered(line)
	assert_float(_turned()).override_failure_message("the End moved the block").is_equal_approx(degrees, 0.05)


func test_two_turns_are_one_turn() -> void:
	await _table()
	await _turn(40.0)
	await _turn(40.0)
	assert_float(_turned()).is_equal_approx(80.0, 0.05)
	await _assert_recovered("Shaken: Brutes turns 80 degrees and stays idle")


func test_a_turn_past_90_is_refused_as_it_is_made(first: float, more: float, test_parameters := [
		[60.0, 40.0], [0.0, 90.5]]) -> void:
	await _table()
	if first != 0.0:
		await _turn(first)
	await _turn(more)
	assert_float(_turned()).override_failure_message(_said()).is_equal_approx(first, 0.05)
	assert_bool(_t.toast_shows("only turn on the spot, up to 90 degrees")).override_failure_message(_said()).is_true()


func test_a_drag_is_refused_and_the_block_goes_back() -> void:
	await _table()
	var was := _tray.global_position
	await _push(was)
	assert_float(_tray.global_position.distance_to(was)).override_failure_message(_said()).is_less(0.001)
	assert_bool(_t.toast_shows("only turn on the spot, up to 90 degrees")).override_failure_message(_said()).is_true()


## A drag of the tray 2" forward from `was`.
func _push(was: Vector3) -> void:
	var om: Node3D = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var at := was * Vector3(1, 0, 1)
	om._deselect_all()
	om._add_to_selection(_tray)
	om._start_dragging(cam.unproject_position(at))
	for i in 4:
		om._update_drag(cam.unproject_position(at + Vector3(0, 0, 2) * INCH * (i + 1) / 4.0))
		await _t.runner.simulate_frames(1)
	om._stop_dragging()
	await get_tree().create_timer(0.4).timeout


## Turn, undo, End: the undone turn is not what the End reads. A held turn records at every step, and one undo
## takes all of them back. With nothing left of it the End goes as for an untouched block.
func test_an_undone_turn_is_no_turn(turns: Array, left: int, test_parameters := [[[30.0], 0], [[40.0, 40.0], 40]]) -> void:
	await _table()
	for degrees: float in turns:
		var om: Node3D = _t.main.object_manager
		om._deselect_all()
		om._add_to_selection(_tray)
		om.begin_rotation_capture()
		for step in 4:
			om.rotate_selected_group(degrees / 4.0)
		om.commit_rotation_capture()
		await _t.runner.simulate_frames(3)
	_t.main.object_manager.undo_manager.undo()
	await _t.runner.simulate_frames(5)
	assert_float(_turned()).is_equal_approx(float(left), 0.05)
	SoloHarness.instant(_t.main, false)
	_t.end.call_deferred(_block)
	await _t.runner.simulate_frames(6)
	assert_bool(_has_question()).is_equal(left == 0)
	if left == 0:
		_t.runner.simulate_key_pressed(KEY_ESCAPE)
		await _t.runner.simulate_frames(6)
	assert_bool(_block.is_shaken).override_failure_message(_said()).is_false()
	assert_int(_t.count("Shaken: Brutes turns %d degrees and stays idle" % (left if left != 0 else 30))) \
		.override_failure_message(_said()).is_equal(1 if left != 0 else 0)
	if left != 0:
		assert_float(_turned()).override_failure_message(_said()).is_equal_approx(float(left), 0.05)


## What the open activation holds for its End: the rows a drop recorded, and the drops an undo can still take back.
func _rows() -> int:
	var s: Dictionary = CoreActivation._sessions[_block.unit_id]
	return (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed").size() \
		+ (s.get("drops", []) as Array).size()


## One held gesture that ends where it began has turned nothing: no row stays for the End (a Shaken block is still
## to be asked its pivot, a plain one has not spent its move).
func test_away_and_back_leaves_no_row(epoch: int, shaken: bool, test_parameters := [[214, true], [201, false]]) -> void:
	await _table(epoch, shaken)
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(_tray)
	om.begin_rotation_capture()
	for degrees: float in [10.0, 9.0, -9.0, -10.0]:
		om.rotate_selected_group(degrees)
		await _t.runner.simulate_frames(1)
	assert_int(_rows()).override_failure_message("the steps of a held turn are checked and recorded").is_greater(0)
	om.commit_rotation_capture()
	await _t.runner.simulate_frames(3)
	assert_float(_turned()).is_equal_approx(0.0, 0.05)
	assert_int(_rows()).override_failure_message(_said()).is_equal(0)


## Every Regiments game: a block's turn is taken back together with what it recorded, so the End cannot put the block
## back into the turned pose. As with a taken-back move there is no redo.
func test_an_undone_turn_stays_undone_at_the_end(epoch: int, test_parameters := [[199], [213]]) -> void:
	await _table(epoch, false)
	var stood: Array = _block.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	await _turn(19.0)
	assert_float(_turned()).is_equal_approx(19.0, 0.05)
	_t.main.object_manager.undo_manager.undo()
	await _t.runner.simulate_frames(3)
	assert_int(_rows()).override_failure_message("the undone turn is still there for the End").is_equal(0)
	assert_str(_t.main.object_manager.undo_manager.redo()).is_equal("")
	await _t.end(_block)
	await _t.runner.simulate_frames(5)
	assert_bool(_block.is_activated).override_failure_message(_said()).is_true()
	assert_float(_turned()).override_failure_message(_said()).is_equal_approx(0.0, 0.05)
	for i in _block.models.size():
		assert_float((_block.models[i] as ModelInstance).node.global_position.distance_to(stood[i])) \
			.override_failure_message("model %d does not stand where it stood" % i).is_less(0.002)


func test_shaken_guide_starts_at_ninety_and_tracks_the_turn_taken_back() -> void:
	await _table()
	var om: Node3D = _t.main.object_manager
	om._add_to_selection(_tray)
	_guide(90.0)
	await _turn(40.0)
	_guide(50.0)
	await _turn(60.0)
	_guide(50.0)
	om.undo_manager.undo()
	_guide(90.0)


func _guide(degrees: float) -> void:
	assert_float(_tray.path_preview.get("left_in", -1.0)).is_equal(0.0)
	assert_float(rad_to_deg(_tray.path_preview.get("left_rad", -1.0))).is_equal_approx(degrees, 0.05)


func _snap() -> void:
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_R
	key.ctrl_pressed = true
	_t.main.get_viewport().push_input(key)
	await get_tree().process_frame


func test_snap_spends_the_remaining_shaken_turn() -> void:
	await _table()
	await _turn(60.0)
	await _snap()
	assert_float(_turned()).is_equal_approx(90.0, 0.05)
	_guide(0.0)
	await _turn(1.0)
	assert_float(_turned()).is_equal_approx(90.0, 0.05)
	_guide(0.0)


func test_snap_checks_the_turn_from_start() -> void:
	await _table(214, true, -20.0)
	await _turn(90.0)
	var warning := "Brutes is Shaken: it may only turn on the spot, up to 90 degrees"
	var lines: int = _t.count(warning)
	await _snap()
	assert_float(_turned()).is_equal_approx(90.0, 0.05)
	assert_int(_t.count(warning) - lines).override_failure_message(_said()).is_equal(1)
	_guide(0.0)


func test_a_refused_landing_does_not_leave_a_turn_to_replay() -> void:
	await _table()
	var om: Node3D = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var at := _tray.global_position * Vector3(1, 0, 1)
	om.select_objects([_tray])
	om.undo_manager.clear()
	om._start_dragging(cam.unproject_position(at))
	om._update_drag(cam.unproject_position(at + Vector3.FORWARD * INCH))
	om.begin_rotation_capture()
	om.rotate_selected_group(60.0)
	om.commit_rotation_capture()
	assert_float(_turned()).is_equal_approx(60.0, 0.05)
	om._stop_dragging()
	await get_tree().create_timer(0.4).timeout
	assert_float(_turned()).is_equal_approx(0.0, 0.05)
	assert_bool(_t.toast_shows("only turn on the spot, up to 90 degrees")).is_true()
	assert_str(om.undo_manager.undo()).is_empty()
	assert_str(om.undo_manager.redo()).is_empty()
	assert_float(_turned()).is_equal_approx(0.0, 0.05)
	_guide(90.0)


func test_end_closes_the_turn_takeback() -> void:
	await _table()
	await _turn(40.0)
	await _assert_recovered("Shaken: Brutes turns 40 degrees and stays idle")
	_t.main.undo_manager.undo()
	assert_float(_turned()).is_equal_approx(40.0, 0.05)


func test_only_the_shaken_hero_survives() -> void:
	await _table(214, false, 0.0, true, true)
	var hero: GameUnit = _block.get_attached_heroes()[0]
	assert_int(_block.get_alive_count()).is_zero()
	assert_int(hero.get_alive_count()).is_equal(1)
	assert_bool(hero.is_shaken).is_true()
	assert_bool(_t.main.opr_army_manager.regiments.has(_block.unit_id)).is_true()
	assert_bool(CoreActivation.preview_block(_t.main, _tray).is_empty()).is_true()
	SoloHarness.instant(_t.main, false)
	_t.end.call_deferred(_block)
	await _t.runner.simulate_frames(8)
	assert_bool(_block.is_activated).override_failure_message(_said()).is_true()
	assert_bool(hero.is_shaken).override_failure_message(_said()).is_false()
	for child in _t.main.get_children():
		if child is PromptCard:
			assert_bool(child.visible).is_false()


func test_a_shaken_hero_alone_makes_the_block_pivot(enforce: bool, test_parameters := [[true], [false]]) -> void:
	GraphicsSettings.enforce_movement_limit = enforce
	await _table(214, false, 0.0, true)
	var was := _tray.global_position
	await _turn(120.0)
	assert_float(_turned()).override_failure_message(_said()).is_equal_approx(0.0, 0.05)
	assert_bool(_t.toast_shows("only turn on the spot, up to 90 degrees")).override_failure_message(_said()).is_true()
	await _push(was)
	assert_float(_tray.global_position.distance_to(was)).override_failure_message(_said()).is_less(0.001)
	await _turn(45.0)
	assert_float(_turned()).override_failure_message(_said()).is_equal_approx(45.0, 0.05)
	await _assert_recovered("Shaken: Brutes turns 45 degrees and stays idle")
	assert_bool(_block.get_attached_heroes()[0].is_shaken).override_failure_message(_said()).is_false()


func _has_question() -> bool:
	return _t.main.get_children().any(func(child: Node) -> bool: return child is PromptCard and child.visible)


func test_before_the_end_question() -> void:
	await _table(213)
	SoloHarness.instant(_t.main, false)
	_t.end.call_deferred(_block)
	await _t.runner.simulate_frames(6)
	assert_bool(_has_question()).is_false()
	assert_bool(_block.is_shaken).is_false()


func test_untouched_block_can_stay_at_end() -> void:
	await _table()
	SoloHarness.instant(_t.main, false)
	_t.end.call_deferred(_block)
	await _t.runner.simulate_frames(6)
	var card: PromptCard
	for child in _t.main.get_children():
		if child is PromptCard:
			card = child
	assert_object(card).is_not_null()
	if card == null:
		return
	assert_str(card.title).is_equal("End activation")
	assert_str(card.cancel_button.text).is_equal("Stay")
	assert_str(card.ok_button.text).is_equal("Turn")
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _t.runner.simulate_frames(6)
	assert_bool(_block.is_shaken).is_false()
	assert_float(_turned()).is_equal_approx(0.0, 0.05)
	assert_int(_t.count("Shaken: Brutes turns")).is_equal(0)
