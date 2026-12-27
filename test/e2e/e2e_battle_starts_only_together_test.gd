extends GdUnitTestSuite
## Online, during deployment, nobody starts the battle alone: the battle starts only through the shared
## start (both Ready). The wheel's activation verbs are disabled with a reason and the handler refuses
## again before anything is marked — host and guest, with and without a computer seat. Offline (solo,
## two people on one screen) everything stays as today.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Deploy := preload("res://test/support/deployment_sides_facade.gd")
const INCH := 0.0254
const NOT_STARTED := "The battle has not started yet. Press Ready when your army is deployed."

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "O")


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _plain(pid: int, uname: String, x_in: float) -> GameUnit:
	var u := ParityTable._make_unit(_t.main, {"player": pid, "name": uname, "models": 2, "x_in": x_in, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": []},
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 2, "rules": []})
	for i in u.models.size():
		(u.models[i] as ModelInstance).model_index = i
		(u.models[i] as ModelInstance).node.set_meta("network_id", 900 + 10 * pid + i)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
	return u


func _wait_until(cond: Callable, ms := 5000) -> bool:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _present(gu: GameUnit) -> void:
	_t.main.unit_dock.present_unit(gu)
	await _wait_until(func() -> bool:
		var cv := _t.main.unit_dock.get("_presented") as CardVisual
		return _t.main.unit_dock.get_presented_unit() == gu and (cv == null or not cv.is_processing()))
	await E2EBoot.settle(get_tree())


func _button(text: String = "Activate") -> Button:
	for n: Node in _t.main.unit_dock.find_children("*", "Button", true, false):
		if (n as Button).text == text and (n as Button).is_visible_in_tree():
			return n as Button
	return null


func _menu() -> RadialMenu:
	return _t.main.radial_menu_controller.radial_menu


func _nodes(u: GameUnit) -> Array:
	var out: Array = []
	for m in u.models:
		out.append((m as ModelInstance).node)
	return out


func _open_radial(u: GameUnit) -> void:
	_t.main.object_manager.context_menu_requested.emit(Vector2(960, 520), _nodes(u))
	await _wait_until(func() -> bool:
		var m := _menu()
		if m == null or not m.is_open():
			return false
		var tw := m.get("_tween") as Tween
		return tw == null or not tw.is_running())
	await _t.runner.simulate_frames(2)


func _radial_item(id: String) -> RadialMenu.RadialMenuItem:
	for it in _menu()._items:
		if (it as RadialMenu.RadialMenuItem).id == id:
			return it
	var tier = _menu().get("_tier")
	for it in (tier if tier != null else []):
		if (it as RadialMenu.RadialMenuItem).id == id:
			return it
	return null


func _radial_reach(id: String) -> Vector2:
	var m := _menu()
	var tier = m.get("_tier")
	if tier != null:
		for k in (tier as Array).size():
			if (tier[k] as RadialMenu.RadialMenuItem).id == id:
				return m.get_global_transform_with_canvas() * (m.get("_pills")[k] as Rect2).get_center()
	var n := m._items.size()
	for i in n:
		if (m._items[i] as RadialMenu.RadialMenuItem).id == id:
			var a := -PI / 2.0 + i * TAU / n
			var local := m._center_pos + Vector2(cos(a), sin(a)) * (m.menu_radius + m.center_radius) / 2.0
			return m.get_global_transform_with_canvas() * local
	return Vector2.INF


func _click_radial(id: String) -> void:
	var m := _menu()
	if m == null or not m.is_open():
		return
	var at := _radial_reach(id)
	if at == Vector2.INF:
		return
	E2EBoot.motion_canvas(m.get_viewport(), at)
	await _t.runner.simulate_frames(1)
	E2EBoot.click_canvas(m.get_viewport(), at, true)
	E2EBoot.click_canvas(m.get_viewport(), at, false)
	await E2EBoot.settle(get_tree())


func _toast() -> String:
	var t := _t.main.get_node_or_null("UI/SoloActionToast") as Label
	return "" if t == null else t.text


## Frames that could change the match; a mouse pointer sync from clicking is not one.
func _sent() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool:
		var m := str(f.get("p", {}).get("m", "")) if f.get("t") == "rpc" else ""
		return m != "sync_cursor_position")


func _guide_phase() -> String:
	return str(Deploy.fsm(_t.main).get("phase", ""))


## Deployment table for seat `slot` (1 host, 2 guest); `with_ai` adds a computer seat 3 and its guide.
func _deployment(slot: int, with_ai: bool) -> GameUnit:
	_t.seat_guest(5.0)
	_t.net.my_slot = slot
	_t.net.is_host = slot == 1
	_t.net.wire.clear()
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	if with_ai:
		SoloHarness.start(_t.main, [3], slot)
		await Deploy.press_start_deployment(_t.main)
	else:
		_t.main.solo_ai_slots = {}
		SoloHarness.controller(_t.main)
	var own := _plain(slot, "OwnRifles", 0.0)
	_plain(3 - slot, "OtherGuards", 12.0)
	if with_ai:
		_plain(3, "Drone", 20.0)
	SoloHarness.turn_token(_t.main, slot)
	return own


func _assert_refused(slot: int, with_ai: bool) -> void:
	var own: GameUnit = await _deployment(slot, with_ai)
	var guide := _guide_phase()
	await _present(own)
	await _open_radial(own)
	var item := _radial_item("toggle_activate")
	assert_object(item).override_failure_message("the wheel offers no Activate entry on the own unit").is_not_null()
	if item == null:
		return
	_t.net.wire.clear()
	await _click_radial("toggle_activate")
	assert_bool(item.enabled).override_failure_message("the wheel's Activate is still enabled in online deployment").is_false()
	assert_str(item.tooltip).override_failure_message("the greyed Activate does not give the reason: %s" % item.tooltip) \
		.is_equal(NOT_STARTED)
	assert_bool(own.is_activated).override_failure_message("the wheel marked the unit activated in deployment").is_false()
	assert_bool(CoreActivation.session_open(own.unit_id)) \
		.override_failure_message("the wheel started the unit's activation in deployment").is_false()
	assert_int(_t.main.opr_army_manager.game_phase) \
		.override_failure_message("the wheel started the battle on this table alone").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_int(_sent().size()).override_failure_message("the refused wheel entry sent frames: %s" % [_sent()]).is_equal(0)
	assert_str(_guide_phase()).override_failure_message("the deployment guide moved").is_equal(guide)
	_menu().close()
	# The handler refuses again before anything is marked (a stale wheel, the card's Activate button).
	await _present(own)
	_t.net.wire.clear()
	await _t.main.radial_menu_controller.card_start_activation(own)
	assert_bool(own.is_activated).override_failure_message("the handler marked the unit activated in deployment").is_false()
	assert_bool(CoreActivation.session_open(own.unit_id)) \
		.override_failure_message("the handler started the unit's activation in deployment").is_false()
	assert_int(_t.main.opr_army_manager.game_phase) \
		.override_failure_message("the handler started the battle on this table alone").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_int(_sent().size()).override_failure_message("the refused handler sent frames: %s" % [_sent()]).is_equal(0)
	assert_str(_guide_phase()).override_failure_message("the deployment guide moved").is_equal(guide)
	assert_str(_toast()).override_failure_message("the refusal toast is missing: '%s'" % _toast()).is_equal(NOT_STARTED)
	# The pass verb is refused the same way.
	_t.net.wire.clear()
	await _t.main.solo_begin_pass(own)
	assert_bool(own.is_activated).override_failure_message("the pass marked the unit activated in deployment").is_false()
	assert_int(_t.main.opr_army_manager.game_phase) \
		.override_failure_message("the pass started the battle on this table alone").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_int(_sent().size()).override_failure_message("the refused pass sent frames: %s" % [_sent()]).is_equal(0)
	assert_str(_toast()).override_failure_message("the pass refusal toast is missing: '%s'" % _toast()).is_equal(NOT_STARTED)
	assert_str(_guide_phase()).override_failure_message("the deployment guide moved").is_equal(guide)


func test_host_wheel_activation_in_online_deployment_is_refused(timeout := 120000) -> void:
	await _assert_refused(1, false)


func test_guest_wheel_activation_in_online_deployment_is_refused(timeout := 120000) -> void:
	await _assert_refused(2, false)


func test_host_wheel_activation_in_online_deployment_is_refused_with_a_computer_seat(timeout := 120000) -> void:
	await _assert_refused(1, true)


func test_guest_wheel_activation_in_online_deployment_is_refused_with_a_computer_seat(timeout := 120000) -> void:
	await _assert_refused(2, true)


func test_offline_deployment_still_starts_the_battle(timeout := 120000) -> void:
	_t.net.active = false
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_t.main.solo_ai_slots = {}
	SoloHarness.controller(_t.main)
	var mine := _plain(1, "Rifles", 0.0)
	SoloHarness.turn_token(_t.main, 1)
	await _present(mine)
	await _open_radial(mine)
	var item := _radial_item("toggle_activate")
	assert_object(item).is_not_null()
	if item == null:
		return
	assert_bool(item.enabled).override_failure_message("offline deployment lost its wheel Activate").is_true()
	await _click_radial("toggle_activate")
	assert_int(_t.main.opr_army_manager.game_phase) \
		.override_failure_message("offline deployment no longer starts the battle").is_equal(OPRArmyManager.GamePhase.PLAYING)
