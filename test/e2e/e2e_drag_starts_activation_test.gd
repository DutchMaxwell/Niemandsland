extends GdUnitTestSuite
## openspec change drag-starts-activation: in a rules-automated game, dragging a unit that lacks only its Start starts the
## activation, and the move belongs to it. A click starts nothing, and every other refusal stands as before.
## Real: the main scene, the core, the drag machine, the pointer's motion, letting go, Escape and the right button.
## Constructed: plain units; the press is the drag machine's own door (`_start_dragging` on the selection), as a click on
## the figure calls it.

const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A table in `seat` with one unit of three figures per name, P1 at z = 0 and the foe far away.
func _table(seat := "S", names: Array = ["Rifles", "Spare"], sys := "gf") -> Array:
	_t = await SkirmishTable.boot(self, seat)
	var out: Array = []
	for i in names.size():
		out.append(_t.unit(sys, 1, names[i], 3, 1, -12.0 + 12.0 * i, 0.0))
	_t.unit(sys, 2, "Foe", 3, 1, 0.0, -20.0)
	await _t.runner.simulate_frames(3)
	return out


func _nodes(u: GameUnit) -> Array:
	return u.models.map(func(m: ModelInstance) -> Node3D: return m.node)


func _screen(at: Vector3) -> Vector2:
	return _t.main.get_viewport().get_camera_3d().unproject_position(Vector3(at.x, 0.0, at.z))


## The press of a player on `nodes[0]` with all of `nodes` selected: the drag machine's door.
func _press(nodes: Array) -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	for n in nodes:
		om._add_to_selection(n)
	om._start_dragging(_screen((nodes[0] as Node3D).global_position))


## One motion of the pointer to `px`; `held` = the left button is down.
func _motion(px: Vector2, held := true) -> void:
	E2EBoot.motion_canvas(_t.main.get_viewport(), px, Vector2.ZERO, MOUSE_BUTTON_MASK_LEFT if held else 0)


## The held pointer carried `dz_in` inches over the table from where `node` stood at the press, in steps.
func _carry(from: Vector3, dz_in: float) -> Vector2:
	var px := _screen(from)
	for i in 8:
		px = _screen(from + Vector3(0.0, 0.0, dz_in * INCH * (i + 1) / 8.0))
		_motion(px)
		await _t.runner.simulate_frames(2)
	return px


func _release(px: Vector2) -> void:
	E2EBoot.click_canvas(_t.main.get_viewport(), px, false)
	await _t.runner.simulate_frames(4)
	await get_tree().create_timer(0.4).timeout   # the drop tween


## Press on `nodes`, carry `dz_in`, let go.
func _drag(nodes: Array, dz_in: float) -> void:
	var from: Vector3 = (nodes[0] as Node3D).global_position
	_press(nodes)
	await _release(await _carry(from, dz_in))


func _began(u: GameUnit) -> int:
	return _t.count("%s begins its activation." % u.get_name())


func _moved_in(u: GameUnit, from: Vector3) -> float:
	return Vector2((u.models[0] as ModelInstance).node.global_position.x - from.x,
		(u.models[0] as ModelInstance).node.global_position.z - from.z).length() / INCH


func _at(u: GameUnit) -> Vector3:
	return (u.models[0] as ModelInstance).node.global_position


func _says() -> String:
	return "\n".join(_t.lines.slice(-6))


## Nothing started and nothing moved.
func _assert_untouched(u: GameUnit, from: Vector3) -> void:
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("an activation opened:\n" + _says()).is_false()
	assert_int(_began(u)).is_equal(0)
	assert_float(_moved_in(u, from)).override_failure_message("the unit moved:\n" + _says()).is_less(0.05)
	assert_bool(_t.main.object_manager._is_dragging).is_false()


func test_a_drag_starts_the_activation_and_moves_the_unit() -> void:
	var rifles: GameUnit = (await _table())[0]
	var from := _at(rifles)
	await _drag(_nodes(rifles), 4.0)
	assert_int(_began(rifles)).override_failure_message("no activation started by the drag:\n" + _says()).is_equal(1)
	assert_bool(CoreActivation.session_open(rifles.unit_id)).is_true()
	assert_float(_moved_in(rifles, from)).override_failure_message("the unit did not follow the pointer:\n" + _says()) \
		.is_between(3.5, 4.5)


func test_a_click_starts_nothing() -> void:
	var rifles: GameUnit = (await _table())[0]
	var from := _at(rifles)
	_press(_nodes(rifles))
	await _release(await _carry(from, 0.3))
	_assert_untouched(rifles, from)
	assert_int(_t.count("Activate Rifles first.")).override_failure_message("a click was refused:\n" + _says()).is_equal(0)


func test_escape_before_the_threshold_calls_the_drag_off() -> void:
	var rifles: GameUnit = (await _table())[0]
	var from := _at(rifles)
	_press(_nodes(rifles))
	await _carry(from, 0.3)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	_t.main.get_viewport().push_input(esc)
	await _release(await _carry(from, 4.0))
	_assert_untouched(rifles, from)


func test_the_right_button_before_the_threshold_calls_the_drag_off() -> void:
	var rifles: GameUnit = (await _table())[0]
	var from := _at(rifles)
	_press(_nodes(rifles))
	var px := await _carry(from, 0.3)
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	right.position = _t.main.get_viewport().get_screen_transform() * px
	_t.main.get_viewport().push_input(right)
	await _release(await _carry(from, 4.0))
	_assert_untouched(rifles, from)


func test_a_regiments_block_starts_by_its_tray() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var block := _t.unit("aofr", 1, "Brutes", 10, 1, 0.0, 0.0)
	_t.unit("aofr", 2, "Foe", 5, 1, 0.0, -20.0)
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		for m: ModelInstance in u.models:
			m.node.add_to_group("miniature")
		for key in ["base_size_round", "base_width_mm", "base_depth_mm"]:
			u.unit_properties[key] = 25
	block.unit_properties["regiment_mode"] = true
	var tray := _t.main.opr_army_manager.form_regiment(block).tray as RegimentTray
	await _t.runner.simulate_frames(4)
	var from := tray.global_position
	await _drag([tray], 4.0)
	assert_int(_began(block)).override_failure_message("no activation started by the tray:\n" + _says()).is_equal(1)
	assert_float(Vector2(tray.global_position.x - from.x, tray.global_position.z - from.z).length() / INCH) \
		.override_failure_message("the block did not follow:\n" + _says()).is_between(3.5, 4.5)


func test_a_joined_hero_starts_the_squad() -> void:
	var squad: GameUnit = (await _table())[0]
	var hero := _t.unit("gf", 1, "Captain", 1, 1, -12.0, 3.0, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	await _t.runner.simulate_frames(3)
	var from := _at(hero)
	await _drag(_nodes(hero), 2.0)
	assert_int(_began(squad)).override_failure_message("the squad did not start:\n" + _says()).is_equal(1)
	assert_float(_moved_in(hero, from)).override_failure_message("the Hero did not follow:\n" + _says()).is_between(1.5, 2.5)


func test_two_units_dragged_together_start_nothing() -> void:
	var units := await _table()
	var from := _at(units[0])
	await _drag(_nodes(units[0]) + _nodes(units[1]), 4.0)
	_assert_untouched(units[0], from)
	assert_int(_t.count("Activate Rifles first.")).override_failure_message(_says()).is_equal(1)


func test_another_open_activation_refuses_as_before() -> void:
	var units := await _table()
	assert_bool(await _t.start(units[1])).is_true()
	var from := _at(units[0])
	await _drag(_nodes(units[0]), 4.0)
	_assert_untouched(units[0], from)


func test_the_side_not_on_turn_starts_nothing() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.unit("gf", 1, "Mine", 3, 1, -12.0, 0.0)
	var theirs := _t.unit("gf", 2, "Theirs", 3, 1, 12.0, 0.0)
	await _t.runner.simulate_frames(3)
	var from := _at(theirs)
	await _drag(_nodes(theirs), 4.0)
	_assert_untouched(theirs, from)


func test_a_table_without_rules_automation_drags_as_before() -> void:
	var rifles: GameUnit = (await _table())[0]
	_t.main.solo_ai_slots = {}
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var from := _at(rifles)
	await _drag(_nodes(rifles), 4.0)
	assert_int(_began(rifles)).is_equal(0)
	assert_float(_moved_in(rifles, from)).override_failure_message("a hand-run table lost its drag:\n" + _says()) \
		.is_between(3.5, 4.5)


func test_a_guest_drags_waits_for_the_host_and_drags_again() -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3], 1)
	_t.unit("gf", 1, "Host", 3, 1, -12.0, 0.0)
	var mine := _t.unit("gf", 2, "Guest", 3, 1, 12.0, 0.0)
	_t.unit("gf", 3, "Foe", 3, 1, 0.0, -20.0)
	_t.seat_guest(30.0)
	_t.net.player_names = {1: "Ada", 2: "Bo"}
	_t.net.host_grants = false
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.my_peer = 2
	await _t.runner.simulate_frames(3)
	_t.net.wire.clear()
	var from := _at(mine)
	_press(_nodes(mine))
	var px := await _carry(from, 2.0)
	var asks: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "activation_ask")
	assert_int(asks.size()).override_failure_message("the guest's drag did not ask the host:\n" + _says()).is_equal(1)
	assert_float(_moved_in(mine, from)).override_failure_message("moved before the host's word").is_less(0.05)
	_t.main._on_network_command("activation_answer", {"nr": asks[0]["p"]["nr"], "no": ""}, 1)
	await _t.runner.simulate_frames(6)
	await _release(await _carry(from, 4.0))
	assert_int(_began(mine)).override_failure_message("the host's yes started nothing:\n" + _says()).is_equal(1)
	assert_float(_moved_in(mine, from)).override_failure_message("lifted after the wait, without a new drag").is_less(0.05)
	await _drag(_nodes(mine), 4.0)
	assert_float(_moved_in(mine, from)).override_failure_message("the guest's unit did not follow:\n" + _says()).is_between(3.5, 4.5)


## A guest on turn with one own unit and one of the host's.
func _guest_table() -> Array:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3], 1)
	var theirs := _t.unit("gf", 1, "Host", 3, 1, -12.0, 0.0)
	var mine := _t.unit("gf", 2, "Guest", 3, 1, 12.0, 0.0)
	_t.unit("gf", 3, "Foe", 3, 1, 0.0, -20.0)
	_t.seat_guest(30.0)
	_t.net.player_names = {1: "Ada", 2: "Bo"}
	_t.net.host_grants = false
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.my_peer = 2
	await _t.runner.simulate_frames(3)
	_t.net.wire.clear()
	return [mine, theirs]


func _asks() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "activation_ask")


func test_a_motion_without_the_button_drops_the_press() -> void:
	var rifles: GameUnit = (await _table())[0]
	var from := _at(rifles)
	_press(_nodes(rifles))
	_motion(_screen(from + Vector3(0.0, 0.0, 4.0 * INCH)), false)   # the release was lost: nothing is held
	await _t.runner.simulate_frames(4)
	await _release(await _carry(from, 4.0))
	_assert_untouched(rifles, from)


func test_a_press_that_misses_the_table_keeps_none() -> void:
	var rifles: GameUnit = (await _table())[0]
	var om: Node3D = _t.main.object_manager
	var from := _at(rifles)
	var sky := Vector2(_screen(from).x, -100000.0)
	assert_bool(om._get_table_position_at_screen(sky) == Vector3.INF).is_true()
	om._deselect_all()
	for n in _nodes(rifles):
		om._add_to_selection(n)
	om._start_dragging(sky)
	_motion(_screen(from))
	await _t.runner.simulate_frames(4)
	assert_int(_began(rifles)).override_failure_message(_says()).is_equal(0)


func test_another_seats_unit_in_the_selection_keeps_todays_refusal() -> void:
	var units := await _guest_table()
	var om: Node3D = _t.main.object_manager
	om._network_manager = _t.net   # the drag machine's own view of the seats
	_press(_nodes(units[1]) + _nodes(units[0]))
	assert_int(om._movable_selection(true).size()).override_failure_message("the host's unit is not foreign here").is_equal(3)
	await _release(await _carry(_at(units[1]), 4.0))
	assert_int(_asks().size()).override_failure_message("the press on the host's unit started mine:\n" + _says()).is_equal(0)


func test_a_focused_text_field_holds_the_drag() -> void:
	var rifles: GameUnit = (await _table())[0]
	var from := _at(rifles)
	var field := LineEdit.new()
	_t.main.add_child(field)
	_press(_nodes(rifles))
	field.grab_focus()
	var px := await _carry(from, 4.0)
	await _release(px)
	field.release_focus()
	field.queue_free()
	_motion(_screen(from + Vector3(0.0, 0.0, 5.0 * INCH)), false)
	await _t.runner.simulate_frames(4)
	_assert_untouched(rifles, from)


func test_a_unit_locked_during_the_press_does_not_start() -> void:
	var rifles: GameUnit = (await _table())[0]
	var from := _at(rifles)
	_press(_nodes(rifles))
	for n in _nodes(rifles):
		_t.main.object_manager.set_object_locked(n, true)
	await _release(await _carry(from, 4.0))
	_assert_untouched(rifles, from)


func test_a_yes_within_the_same_frame_lifts_nothing() -> void:
	var mine: GameUnit = (await _guest_table())[0]
	var from := _at(mine)
	_press(_nodes(mine))
	_motion(_screen(from + Vector3(0.0, 0.0, 2.0 * INCH)))
	assert_int(_asks().size()).override_failure_message("the guest's drag did not ask the host:\n" + _says()).is_equal(1)
	_t.main._on_network_command("activation_answer", {"nr": _asks()[0]["p"]["nr"], "no": ""}, 1)
	await _t.runner.simulate_frames(6)
	await _release(await _carry(from, 4.0))
	assert_int(_began(mine)).override_failure_message("the host's yes started nothing:\n" + _says()).is_equal(1)
	assert_float(_moved_in(mine, from)).override_failure_message("lifted after the wait, without a new drag").is_less(0.05)


func test_a_new_press_after_a_lost_release_drops_the_kept_one() -> void:
	var rifles: GameUnit = (await _table())[0]
	var from := _at(rifles)
	_press(_nodes(rifles))
	var ruler := InputEventMouseButton.new()   # Shift+left: the ruler, pressed with no release of the unit's press seen
	ruler.button_index = MOUSE_BUTTON_LEFT
	ruler.pressed = true
	ruler.shift_pressed = true
	var vp := _t.main.get_viewport()
	ruler.position = vp.get_screen_transform() * _screen(from)
	ruler.global_position = ruler.position
	vp.push_input(ruler)
	await _release(await _carry(from, 3.0))
	_assert_untouched(rifles, from)
