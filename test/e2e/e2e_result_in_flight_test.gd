extends GdUnitTestSuite
## Press the actual radial item and dock buttons, and drag in the running table while the dice are still rolling.
## S is solo, H is two local players, O is the host with a guest rolling on the wire.

const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 4, "weapon_rules": ["Surge"]}}

var _t: SkirmishTable
var _rolling := false
var _done := false


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _watch() -> void:
	_done = false
	_rolling = false
	SoloHarness.instant(_t.main, false)
	_t.main.dice_roller_control.roll_started.connect(func() -> void: _rolling = true)


func _wait(condition: Callable) -> void:
	var until := Time.get_ticks_msec() + 20000
	while not condition.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(condition.call()).override_failure_message("\n".join(_t.lines)).is_true()


func _pick_cast(unit: GameUnit) -> bool:
	var radial: RadialMenuController = _t.main.radial_menu_controller
	radial.open_menu(Vector2(400, 300), [(unit.models[0] as ModelInstance).node])
	var menu := radial.radial_menu
	for i in menu._items.size():
		if menu._items[i].id == "solo_cast" and menu._items[i].enabled:
			menu._select_index(i)
			for c in _t.main.get_children():
				if c is SpellPickerDialog and not c.is_queued_for_deletion():
					(c.get_child(0) as PromptCard).resolve({})
					return true
			return false
	fail("No Cast on the caster's menu")
	radial.close_menu()
	return false


func _press(unit: GameUnit, text: String) -> void:
	var root: Node = _t.main.find_child("MovementCapRow", true, false)
	if text == "Activate":
		var dock: UnitDock = _t.main.unit_dock
		dock.present_unit(unit)
		root = dock
	for b: Button in root.find_children("*", "Button", true, false):
		if b.text == text and b.is_visible_in_tree() and not b.disabled and not b.is_queued_for_deletion():
			b.pressed.emit()
			return
	fail("No available " + text + " button")


func _grab(node: Node3D) -> bool:
	var om: ObjectManager = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(node)
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var pos := node.global_position
	om._start_dragging(cam.unproject_position(Vector3(pos.x, 0.0, pos.z)))
	return om._is_dragging


func _drop(start: Vector3) -> void:
	var om: ObjectManager = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	om._update_drag(cam.unproject_position(Vector3(start.x + 2.0 * SkirmishTable.INCH, 0.0, start.z)))
	await _t.runner.simulate_frames(1)
	om._stop_dragging()


func _notice(held: String, previous: Label = null) -> Label:
	var label := SoloHarness.notice_label(_t.main)
	assert_bool(label != null and label != previous and label.text == held).override_failure_message("Expected a new " + held).is_true()
	return label


## The late drop started before the shot. A spell confirmation can also come from an already open picker.
func test_a_roll_holds_movement_and_a_shot_holds_cast(seat: String, kind: String, test_parameters := [
		["S", "shot"], ["H", "shot"], ["S", "spell"], ["H", "spell"], ["S", "late drop"]]) -> void:
	var spell := kind == "spell"
	_t = await SkirmishTable.boot(self, seat)
	var foe := _t.unit("gff", 2, "Guard", 1, 18, 3.0, 0.0)
	var seer := _t.unit("gff", 1, "Seer", 1, 3, -6.0, 0.0, {}, ["Caster(2)"])
	seer.unit_properties["faction_folder"] = "human_inquisition"
	seer.casts_current = 2
	assert_bool(await _t.start(seer)).is_true()
	var om: ObjectManager = _t.main.object_manager
	om.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var node := (seer.models[0] as ModelInstance).node
	var start := node.global_position
	if kind == "late drop":
		assert_bool(_grab(node)).is_true()
	elif not spell:
		assert_bool(_pick_cast(seer)).is_true()
		await _t.runner.simulate_frames(3)
	if seat == "S" and not spell:
		# The last AI reply can end the round and clear the activation we check below.
		RoundHarness.hold_ai_reply_from(_t.main, _t.main.radial_menu_controller.activation_committed)
	_watch()
	(func() -> void:
		if spell:
			await SoloHarness.cast(_t.main, seer, TEMPEST, [foe])
		else:
			await SoloHarness.fire(_t.main, seer, foe)
		_done = true).call()
	await _wait(func() -> bool: return _rolling or _done)
	assert_bool(_rolling and not _done).override_failure_message("\n".join(_t.lines)).is_true()
	var held := "Finish the spell first." if spell else "Finish the shot first."
	SoloHarness.instant(_t.main)
	if kind == "late drop":
		assert_bool(om._is_dragging).is_true()
		await _drop(start)
		_notice(held)
	else:
		_press(seer, "Rush")
		var last := _notice(held)
		assert_int(om._movement_cap).is_equal(ObjectManager.MovementCap.ADVANCE)
		if not spell:
			assert_bool(_pick_cast(seer)).override_failure_message("Cast opened during the shot").is_false()
			last = _notice(held, last)
			await SoloHarness.cast(_t.main, seer, TEMPEST, [foe])
			assert_int(seer.casts_current).is_equal(2)
			last = _notice(held, last)
		assert_bool(_grab(node)).override_failure_message("Picked up the caster during a roll").is_false()
		if om._is_dragging:
			await _drop(start)
		_notice(held, last)
	assert_vector(node.global_position).override_failure_message("The drag moved the caster during a roll").is_equal(start)
	await _wait(func() -> bool: return _done)
	if spell:
		assert_bool(_grab(node)).is_true()
		if om._is_dragging:
			await _drop(start)
		assert_vector(node.global_position).is_not_equal(start)
	else:
		assert_bool(seer.is_activated).is_true()
	CoreActivation.reset_all(_t.main)
	await _t.runner.simulate_frames(8)


## The previous activation has closed. Start its standalone test on the real tray.
func _roll_test(unit: GameUnit, kind: String) -> void:
	_watch()
	if kind == "dangerous":
		await CoreActivation.run_dangerous(_t.main, unit, 1)
	else:
		(unit.models[1] as ModelInstance).is_alive = false
		await CoreActivation.run_wound_morale(_t.main, unit, 2, 2)
	_done = true


func test_activate_during_a_result(seat: String, kind: String, test_parameters := [
		["S", "surprise"], ["H", "surprise"], ["S", "dangerous"], ["H", "dangerous"],
		["S", "morale"], ["H", "morale"], ["O", "dangerous"]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_t.seat_guest(120.0)
	var before := CoreActivation.surprise_core_runs
	var danger_before := CoreActivation.dangerous_core_runs
	var morale_before := CoreActivation.wound_morale_core_runs
	var next := _t.unit("gf", 1, "Second", 1, 3, -9.0, 0.0)
	var unit := _t.unit("gf", 2, "Guard", 2, 1, 19.0 if kind == "surprise" else 0.0, 0.0)
	unit.is_activated = true
	var enforced := GraphicsSettings.enforce_movement_limit
	if kind == "surprise":
		GraphicsSettings.enforce_movement_limit = true
		var bearer := _t.unit("gf", 1, "Lurker", 1, 3, 0.0, 0.0, {}, ["Surprise Attack(2)", "Rapid Charge"])
		bearer.unit_properties["faction_folder"] = "alien_hives"
		assert_bool(await _t.start(bearer)).is_true()
		await _t.walk(bearer, 15.0, 0.0, CoreActivation.CAP_CHARGE)
		assert_float((bearer.models[0] as ModelInstance).node.global_position.x / SkirmishTable.INCH).is_equal_approx(15.0, 0.1)
		bearer.source_data = null   # An End without an army profile leaves the burst to the standalone roll.
		_watch()
		_t.end(bearer)
	else:
		_roll_test(unit, kind)
	if seat == "O":
		await _wait(func() -> bool: return _t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "request_roll"))
	else:
		await _wait(func() -> bool: return _rolling or _done)
		assert_bool(_rolling).override_failure_message("\n".join(_t.lines)).is_true()
	GraphicsSettings.enforce_movement_limit = enforced
	SoloHarness.instant(_t.main)
	assert_bool(_done).is_false()
	_press(next, "Activate")
	await _t.runner.simulate_frames(2)
	assert_bool(CoreActivation.session_open(next.unit_id)).override_failure_message("Activated during " + kind).is_false()
	var label: String = {"surprise": "Surprise Attack", "dangerous": "Dangerous terrain test", "morale": "morale test"}[kind]
	_notice("Finish the %s first." % label)
	if seat == "O":
		_t.guest_leaves()
	await _wait(func() -> bool: return _done or CoreActivation.surprise_core_runs > before)
	if kind == "dangerous":
		assert_int(CoreActivation.dangerous_core_runs).is_greater(danger_before)
	elif kind == "morale":
		assert_int(CoreActivation.wound_morale_core_runs).is_greater(morale_before)
	await _t.runner.simulate_frames(8)
	await RoundHarness.ai_reply_played(_t.main)
	_press(next, "Activate")
	await _t.runner.simulate_frames(3)
	assert_bool(CoreActivation.session_open(next.unit_id)).is_true()
	CoreActivation.reset_all(_t.main)
	await _t.runner.simulate_frames(3)


## A post-melee move is itself pending and needs this drag to finish.
func test_consolidation_still_allows_the_requested_drag() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var unit := _t.unit("gf", 1, "Guard", 1, 3, -6.0, 0.0)
	var node := (unit.models[0] as ModelInstance).node
	var start := node.global_position
	CoreActivation.pick_post_melee(_t.main, unit, [3.0])
	assert_bool(_grab(node)).is_true()
	if _t.main.object_manager._is_dragging:
		await _drop(start)
	assert_vector(node.global_position).is_not_equal(start)
	assert_bool(CoreActivation.finish_replace_pick(true)).is_true()
	await _t.runner.simulate_frames(4)


func _confirm_next_round() -> void:
	var bar := _t.main.get_node("UI/HUD/TopBar") as TopBar
	var button: Button = bar.items()["next"]
	if not button.is_visible_in_tree() or button.disabled:
		fail("Next Round is unavailable")
		return
	button.pressed.emit()
	await _t.runner.simulate_frames(2)
	SoloHarness.action_confirm(_t.main).resolve(true)
	await _t.runner.simulate_frames(2)


func test_next_round_waits_for_a_standalone_dangerous_test() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var unit := _t.unit("gf", 1, "Guard", 1, 3, -6.0, 0.0)
	unit.is_activated = true
	_t.unit("gf", 2, "Scout", 1, 3, 6.0, 0.0).is_activated = true
	var round_no: int = _t.main.opr_army_manager.current_round
	var before := CoreActivation.dangerous_core_runs
	_roll_test(unit, "dangerous")
	await _wait(func() -> bool: return _rolling or _done)
	assert_bool(_rolling and not _done).is_true()
	await _confirm_next_round()
	assert_bool(_done).is_false()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(round_no)
	_notice("Finish the Dangerous terrain test first.")
	SoloHarness.instant(_t.main)
	await _wait(func() -> bool: return _done)
	assert_int(CoreActivation.dangerous_core_runs).is_equal(before + 1)
	await _t.runner.simulate_frames(8)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(round_no)
	await _confirm_next_round()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(round_no + 1)
