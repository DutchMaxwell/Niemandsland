extends GdUnitTestSuite
## Two people at one computer with rules Automatic: transport moves spend the unit's activation,
## hand the turn over once, and a unit that left a transport may not board again in the same round.
## Real: main.tscn, the card's Activate/End buttons, the radial wheel's real pointer click, the
## hotseat turn record. Manual hotseat, against the computer and online stay as they were.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const OPEN_AT := Vector2(960, 520)

var _t: SkirmishTable
var _picked: Array = []


func before_test() -> void:
	await _reboot("H")


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _reboot(seat: String) -> void:
	if _t != null:
		_t.teardown()
	_t = await SkirmishTable.boot(self, seat)
	_connect_menu()


func _connect_menu() -> void:
	var menu: RadialMenu = _t.main.radial_menu_controller.radial_menu
	if not menu.action_selected.is_connected(_on_action):
		menu.action_selected.connect(_on_action)


func _on_action(id: String, _context: Dictionary) -> void:
	_picked.append(id)


func _menu() -> RadialMenu:
	return _t.main.radial_menu_controller.radial_menu


func _nodes(unit: GameUnit) -> Array:
	var out: Array = []
	for m in unit.models:
		out.append((m as ModelInstance).node)
	return out


func _log_text() -> String:
	return "\n".join(_t.lines)


func _wait_until(cond: Callable, ms := 5000) -> bool:
	var deadline := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < deadline:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


## A transport and its passenger for `pid`, plus a foe on the other side so the turn has somewhere to go.
func _setup(pid := 1, aboard := true) -> Array:
	var truck := _t.unit("gff", pid, "Truck", 1, 6, -8.0, 0.0, {}, ["Transport(6)"])
	var cargo := _t.unit("gff", pid, "Riders", 1, 1, -6.5, 0.0)
	var foe_pid := 2 if pid == 1 else 1
	var foe := _t.unit("gff", foe_pid, "Foes", 1, 3, 7.0, 0.0)
	if aboard:
		assert_bool(_t.main.opr_army_manager.set_unit_embarked(cargo, truck, true)) \
			.override_failure_message("fixture: the passenger could not board").is_true()
	else:
		assert_bool(bool(_t.main.opr_army_manager.can_embark(cargo, truck).get("ok", false))) \
			.override_failure_message("fixture: the passenger is not in reach").is_true()
	return [truck, cargo, foe]


## Press a real card button (`Activate`, `End activation`) of `unit`'s presented card.
func _press_card(unit: GameUnit, text: String) -> bool:
	_t.main.unit_dock.present_unit(unit)
	await _t.runner.simulate_frames(2)
	for b in _t.main.unit_dock.find_children("*", "Button", true, false):
		var button := b as Button
		if button.text == text and button.is_visible_in_tree() and not button.disabled \
				and not button.is_queued_for_deletion():
			button.pressed.emit()
			await _t.runner.simulate_frames(6)
			return true
	return false


## Open the real right-click menu on `unit` and wait out its opening animation.
func _open_menu(unit: GameUnit) -> void:
	_t.main.object_manager.context_menu_requested.emit(OPEN_AT, _nodes(unit))
	await get_tree().create_timer(0.2).timeout
	await _t.runner.simulate_frames(2)


func _tier_ids() -> Array:
	var out: Array = []
	var tier = _menu().get("_tier")
	for it in (tier if tier != null else []):
		out.append(str((it as RadialMenu.RadialMenuItem).id))
	return out


## Where the player points to pick `id` in the open wheel (canvas coordinates), as the hit test reads it.
func _reach_point(id: String) -> Vector2:
	var m := _menu()
	var k := _tier_ids().find(id)
	if k >= 0:
		return m.get_global_transform_with_canvas() * (m.get("_pills")[k] as Rect2).get_center()
	var n := m._items.size()
	for i in n:
		if (m._items[i] as RadialMenu.RadialMenuItem).id == id:
			var a := -PI / 2.0 + i * TAU / n
			var local := m._center_pos + Vector2(cos(a), sin(a)) * (m.menu_radius + m.center_radius) / 2.0
			return m.get_global_transform_with_canvas() * local
	return Vector2.INF


## A real pointer move onto the wheel entry and a real left click. True when the menu handed `id` to the pipe.
func _pick(id: String) -> bool:
	var vp := _menu().get_viewport()
	if _tier_ids().has(id):
		E2EBoot.motion_canvas(vp, _reach_point("more"))
		await _t.runner.simulate_frames(1)
	var at := _reach_point(id)
	if at == Vector2.INF:
		return false
	_picked.clear()
	E2EBoot.motion_canvas(vp, at)
	await _t.runner.simulate_frames(1)
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _t.runner.simulate_frames(5)
	return _picked == [id]


## Open the menu on `unit` and click the wheel entry `id`.
func _click(unit: GameUnit, id: String) -> bool:
	await _open_menu(unit)
	var ok := await _pick(id)
	if not ok:
		_menu().close()
		await _t.runner.simulate_frames(2)
	return ok


func test_stay_aboard_spends_the_activation_and_passes_the_turn_once() -> void:
	var tc := _setup(1, true)
	var cargo: GameUnit = tc[1]
	assert_bool(await _press_card(cargo, "Activate")) \
		.override_failure_message("the card offered no Activate").is_true()
	assert_bool(CoreActivation.session_open(cargo.unit_id)).is_true()
	assert_bool(await _click(cargo, "stay_embarked")) \
		.override_failure_message("the wheel offered no Stay aboard").is_true()
	assert_bool(await _wait_until(func() -> bool: return cargo.is_activated)) \
		.override_failure_message("staying aboard did not spend the activation: %s" % _log_text()).is_true()
	assert_bool(CoreActivation.session_open(cargo.unit_id)) \
		.override_failure_message("the activation stayed open after staying aboard").is_false()
	assert_int(_t.main._hotseat_side_on_turn()) \
		.override_failure_message("the turn did not pass to the other side: %s" % _log_text()).is_equal(2)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l == "P2 to activate").size()) \
		.override_failure_message("the turn was handed over more than once: %s" % _log_text()).is_equal(1)
	assert_str(_log_text()).contains("spends its activation to stay aboard")


func test_embark_spends_the_activation_and_passes_the_turn_once() -> void:
	var tc := _setup(1, false)
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	assert_bool(await _press_card(cargo, "Activate")) \
		.override_failure_message("the card offered no Activate").is_true()
	assert_bool(await _click(cargo, "embark_0")) \
		.override_failure_message("the wheel offered no Embark").is_true()
	assert_bool(await _wait_until(func() -> bool: return cargo.is_activated)) \
		.override_failure_message("embarking did not spend the activation: %s" % _log_text()).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(cargo)).is_equal(truck)
	assert_int(_t.main._hotseat_side_on_turn()) \
		.override_failure_message("the turn did not pass to the other side: %s" % _log_text()).is_equal(2)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l == "P2 to activate").size()) \
		.override_failure_message("the turn was handed over more than once: %s" % _log_text()).is_equal(1)
	assert_str(_log_text()).contains("spends its activation to embark")


func test_both_seats_spend_their_transport_move_and_pass_the_turn() -> void:
	var truck1 := _t.unit("gff", 1, "Truck One", 1, 6, -8.0, 0.0, {}, ["Transport(6)"])
	var cargo1 := _t.unit("gff", 1, "Riders One", 1, 1, -6.5, 0.0)
	_t.unit("gff", 1, "Spare One", 1, 1, -4.0, 3.0)
	var truck2 := _t.unit("gff", 2, "Truck Two", 1, 6, 4.0, 0.0, {}, ["Transport(6)"])
	var cargo2 := _t.unit("gff", 2, "Riders Two", 1, 1, 2.5, 0.0)
	_t.unit("gff", 2, "Spare Two", 1, 1, 2.0, 3.0)
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(cargo1, truck1, true)).is_true()
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(cargo2, truck2, true)).is_true()

	assert_bool(await _press_card(cargo1, "Activate")).is_true()
	assert_bool(await _click(cargo1, "stay_embarked")).is_true()
	assert_bool(await _wait_until(func() -> bool: return cargo1.is_activated)).is_true()
	assert_int(_t.main._hotseat_side_on_turn()).override_failure_message("P2 did not get the turn").is_equal(2)

	assert_bool(await _press_card(cargo2, "Activate")).is_true()
	assert_bool(await _click(cargo2, "stay_embarked")).is_true()
	assert_bool(await _wait_until(func() -> bool: return cargo2.is_activated)).is_true()
	assert_int(_t.main._hotseat_side_on_turn()).override_failure_message("P1 did not get the turn back").is_equal(1)
	assert_bool(cargo1.is_activated and cargo2.is_activated).is_true()
	assert_int(_t.lines.filter(func(l: String) -> bool: return l == "P2 to activate").size()).is_equal(1)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l == "P1 to activate").size()).is_equal(1)


func test_disembark_blocks_reembark_in_the_same_round() -> void:
	var tc := _setup(1, true)
	var cargo: GameUnit = tc[1]
	assert_bool(await _press_card(cargo, "Activate")).is_true()
	assert_bool(await _click(cargo, "disembark")) \
		.override_failure_message("the wheel offered no Disembark").is_true()
	assert_bool(await _wait_until(func() -> bool: return _t.main.opr_army_manager.transport_of(cargo) == null)) \
		.override_failure_message("the passenger did not leave the transport: %s" % _log_text()).is_true()
	assert_int(int(cargo.unit_properties.get("disembarked_round", -1))) \
		.override_failure_message("the exit round was not stamped: %s" % _log_text()).is_equal(1)
	assert_str(_log_text()).contains("may still shoot this activation")
	assert_bool(cargo.is_activated).is_false()
	assert_bool(await _click(cargo, "embark_0")).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(cargo)) \
		.override_failure_message("the passenger boarded again in the same round: %s" % _log_text()).is_null()
	assert_str(_log_text()).contains("can't embark again")
	assert_int(_t.main._hotseat_side_on_turn()).is_equal(1)


func test_unload_blocks_reembark_in_the_same_round() -> void:
	var tc := _setup(1, true)
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	assert_bool(await _press_card(cargo, "Activate")).is_true()
	assert_bool(await _click(truck, "unload_cargo_0")) \
		.override_failure_message("the transport offered no Unload").is_true()
	assert_bool(await _wait_until(func() -> bool: return _t.main.opr_army_manager.transport_of(cargo) == null)) \
		.override_failure_message("the cargo did not leave the transport: %s" % _log_text()).is_true()
	assert_int(int(cargo.unit_properties.get("disembarked_round", -1))) \
		.override_failure_message("the exit round was not stamped: %s" % _log_text()).is_equal(1)
	assert_bool(await _click(cargo, "embark_0")).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(cargo)) \
		.override_failure_message("the cargo boarded again in the same round: %s" % _log_text()).is_null()
	assert_str(_log_text()).contains("can't embark again")


func test_manual_hotseat_keeps_transport_moves_free() -> void:
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var tc := _setup(1, true)
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	assert_bool(await _click(cargo, "stay_embarked")).is_true()
	assert_bool(cargo.is_activated).override_failure_message("Manual spent the activation").is_false()
	assert_int(_t.main._hotseat_side_on_turn()).is_equal(1)
	assert_str(_log_text()).contains("stays aboard")
	assert_str(_log_text()).not_contains("spends its activation")

	assert_bool(await _click(cargo, "disembark")).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(cargo)).is_null()
	assert_bool(cargo.is_activated).is_false()
	assert_bool(cargo.unit_properties.has("disembarked_round")).is_false()
	assert_bool(await _click(cargo, "embark_0")).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(cargo)).is_equal(truck)
	assert_bool(cargo.is_activated).is_false()
	assert_int(_t.main._hotseat_side_on_turn()).is_equal(1)


func test_a_round_ends_when_the_last_unit_stays_aboard() -> void:
	var tc := _setup(1, true)
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	var foe: GameUnit = tc[2]
	truck.is_activated = true
	foe.is_activated = true
	assert_bool(await _press_card(cargo, "Activate")).is_true()
	assert_bool(await _click(cargo, "stay_embarked")).is_true()
	assert_bool(await _wait_until(func() -> bool: return _t.main.opr_army_manager.current_round == 2)) \
		.override_failure_message("the round did not end after the last unit stayed aboard: %s" % _log_text()).is_true()
	assert_bool(cargo.is_activated).override_failure_message("the new round did not reset the activation").is_false()
	assert_str(_log_text()).contains("Round 2 begins")
	assert_int(_t.main._hotseat_side_on_turn()) \
		.override_failure_message("the wrong side opens round 2").is_equal(2)


func test_deployment_loading_spends_nothing() -> void:
	var tc := _setup(1, false)
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	assert_bool(await _click(cargo, "embark_0")).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(cargo)).is_equal(truck)
	assert_bool(cargo.is_activated).override_failure_message("deployment loading spent the activation").is_false()
	assert_int(_t.main._hotseat_side_on_turn()).is_equal(1)
	assert_str(_log_text()).not_contains("spends its activation")


func test_against_the_computer_unchanged() -> void:
	await _reboot("S")
	RoundHarness.hold_ai_reply_from(_t.main, _t.main.radial_menu_controller.activation_committed)
	var tc := _setup(1, false)
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	assert_bool(_t.main.radial_menu_controller._activation_economy_on()).is_true()
	assert_bool(await _press_card(cargo, "Activate")).is_true()
	assert_bool(await _click(cargo, "embark_0")).is_true()
	assert_bool(await _wait_until(func() -> bool: return cargo.is_activated)) \
		.override_failure_message("embarking did not spend against the computer").is_true()
	assert_object(_t.main.opr_army_manager.transport_of(cargo)).is_equal(truck)
	assert_str(_log_text()).contains("spends its activation to embark")


func test_online_unchanged() -> void:
	await _reboot("O")
	var tc := _setup(1, false)
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	assert_bool(_t.main.radial_menu_controller._activation_economy_on()).is_true()
	assert_bool(await _press_card(cargo, "Activate")).is_true()
	assert_bool(await _click(cargo, "embark_0")).is_true()
	assert_bool(await _wait_until(func() -> bool: return cargo.is_activated)) \
		.override_failure_message("embarking did not spend online").is_true()
	assert_object(_t.main.opr_army_manager.transport_of(cargo)).is_equal(truck)
	assert_str(_log_text()).contains("spends its activation to embark")
