extends GdUnitTestSuite
## Online, during deployment, nobody starts the battle alone: the battle starts only through the shared
## start (both Ready). The wheel's activation verbs are disabled with a reason and the handler refuses
## again before anything is marked — host and guest, with and without a computer seat. Offline (solo,
## two people on one screen) everything stays as today.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Deploy := preload("res://test/support/deployment_sides_facade.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const INCH := 0.0254
const NOT_STARTED := "The battle has not started yet. Press Ready when your army is deployed."

var _t: SkirmishTable
var _second: Node3D
var _second_net: SkirmishTable.WireNet


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "O")


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_second = null
	_second_net = null


func _plain(pid: int, uname: String, x_in: float) -> GameUnit:
	return _plain_on(_t.main, pid, uname, x_in)


func _plain_on(main_node: Node, pid: int, uname: String, x_in: float, rules: Array = [], models := 2) -> GameUnit:
	var u := ParityTable._make_unit(main_node, {"player": pid, "name": uname, "models": models, "x_in": x_in, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": rules},
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": models, "rules": []})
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
	await get_tree().process_frame
	await get_tree().process_frame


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
	var tier = m.get("_tier")
	if tier != null:
		for it in (tier as Array):
			if (it as RadialMenu.RadialMenuItem).id == id:
				E2EBoot.motion_canvas(m.get_viewport(), _radial_reach("more"))
				await _t.runner.simulate_frames(1)
				break
	var at := _radial_reach(id)
	if at == Vector2.INF:
		return
	E2EBoot.motion_canvas(m.get_viewport(), at)
	await _t.runner.simulate_frames(1)
	E2EBoot.click_canvas(m.get_viewport(), at, true)
	E2EBoot.click_canvas(m.get_viewport(), at, false)
	await E2EBoot.settle(get_tree())
	await get_tree().process_frame
	await get_tree().process_frame


func _toast() -> String:
	var t := _t.main.get_node_or_null("UI/SoloActionToast") as Label
	return "" if t == null else t.text


func _clear_toast() -> void:
	var t := _t.main.get_node_or_null("UI/SoloActionToast") as Label
	if t != null:
		t.text = ""


## Frames that could change the match; a mouse pointer or camera sync from clicking is not one.
func _sent() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool:
		var m := str(f.get("p", {}).get("m", "")) if f.get("t") == "rpc" else ""
		return m not in ["sync_cursor_position", "sync_camera_position", "sync_camera_direction"])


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
	# Spot, Speed Feat and Second Wind refuse themselves too, with the same reason and no side effect.
	for verb in ["spot", "speed_feat", "second_wind"]:
		_clear_toast()
		_t.net.wire.clear()
		match verb:
			"spot": _t.main.solo_begin_spot(own)
			"speed_feat": _t.main.solo_spend_speed_feat(own)
			"second_wind": await _t.main.solo_begin_second_wind(own)
		assert_bool(own.is_activated).override_failure_message("%s marked the unit activated in deployment" % verb).is_false()
		assert_int(_t.main.opr_army_manager.game_phase) \
			.override_failure_message("%s started the battle on this table alone" % verb).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
		assert_int(_sent().size()).override_failure_message("the refused %s sent frames: %s" % [verb, _sent()]).is_equal(0)
		assert_str(_toast()).override_failure_message("the %s refusal toast is missing: '%s'" % [verb, _toast()]).is_equal(NOT_STARTED)
		assert_str(_guide_phase()).override_failure_message("the %s moved the deployment guide" % verb).is_equal(guide)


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


# ===== Transport loading is a deployment step =====

func _wire_table(table: Node3D, net: SkirmishTable.WireNet, slot: int, host: bool, fresh: bool) -> void:
	net.active = true
	net.is_host = host
	net.my_slot = slot
	net.human_slots = [1, 2]
	net.peer_to_slot = {1: 1, 2: 2}
	net.slot_to_peer = {1: 1, 2: 2}
	net.connected_peers.assign([3 - slot])
	net.validated_peers[3 - slot] = true
	net.army_manager = table.opr_army_manager
	net.wire.clear()
	if table.network_manager != net:
		table.set_meta("real_net", table.network_manager)
		table.network_manager = net
	table.radial_menu_controller.network_manager = net
	if fresh:
		for pair in SkirmishTable.RECEIVE_DOORS:
			if net.has_signal(pair[0]) and table.has_method(pair[1]):
				net.connect(pair[0], Callable(table, pair[1]))
	net.ready_taken_back.connect(table._on_ready_taken_back)
	Import.wire_ready(table, net)
	table.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	table.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	table.opr_army_manager.current_round = 1
	table.solo_ai_slots = {}
	table._solo_rapid_round_one_done = true
	SoloHarness.instant(table)
	SoloHarness.fast(table)
	SoloHarness.auto_saves(table)
	SoloHarness.lesson_paused(table)
	SoloHarness.controller(table)
	SoloHarness.turn_token(table, slot)


func _two_tables(actor_slot: int) -> Array:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	_t.main.add_child(viewport)
	_second = (load(E2EBoot.MAIN_SCENE) as PackedScene).instantiate()
	viewport.add_child(_second)
	await E2EBoot.settle(get_tree(), 6)
	_second_net = auto_free(SkirmishTable.WireNet.new())
	_wire_table(_t.main, _t.net, actor_slot, actor_slot == 1, false)
	_wire_table(_second, _second_net, 3 - actor_slot, actor_slot == 2, true)
	var host_net: SkirmishTable.WireNet = _t.net if actor_slot == 1 else _second_net
	var guest_net: SkirmishTable.WireNet = _second_net if actor_slot == 1 else _t.net
	host_net.table_number.open_room()
	guest_net.table_number.take_over(host_net.table_number.wire())
	host_net.reset_ready_state()
	guest_net.reset_ready_state()
	var own := {}
	var other := {}
	for table in [_t.main, _second]:
		var cargo := _plain_on(table, actor_slot, "OwnRifles", 0.0)
		_plain_on(table, 3 - actor_slot, "OtherGuards", 12.0)
		var truck := _plain_on(table, actor_slot, "Truck", 0.04, ["Transport(6)"], 1)
		var reserve := _plain_on(table, actor_slot, "ReserveTruck", 20.0, ["Transport(6)"], 1)
		reserve.unit_properties["ambush_reserve"] = true
		var entry := {"cargo": cargo, "truck": truck, "reserve": reserve}
		if table == _t.main:
			own = entry
		else:
			other = entry
	return [actor_slot, own, other, _t.net, _second_net]


func _find_radial(needle: String, reserve: bool) -> RadialMenu.RadialMenuItem:
	var m := _menu()
	for it in m._items:
		var ri := it as RadialMenu.RadialMenuItem
		if ri.id.begins_with("embark_") and bool(str(ri.label).contains("(reserve)")) == reserve \
				and str(ri.label).contains(needle):
			return ri
	var tier = m.get("_tier")
	for it in (tier if tier != null else []):
		var ri := it as RadialMenu.RadialMenuItem
		if ri.id.begins_with("embark_") and bool(str(ri.label).contains("(reserve)")) == reserve \
				and str(ri.label).contains(needle):
			return ri
	return null


func _relay_embarks(from: SkirmishTable.WireNet, to: SkirmishTable.WireNet) -> int:
	var sent := 0
	var frames: Array = from.wire.duplicate(true)
	from.wire.clear()
	for f: Dictionary in frames:
		var m := str(f.get("p", {}).get("m", "")) if f.get("t") == "rpc" else ""
		if m == "sync_unit_embark":
			to._on_raw_command(from.my_slot, MPCommand.encode(f["t"], 1, f["p"], f.get("n", [])))
			sent += 1
	return sent


func _carry_ready(from: SkirmishTable.WireNet, to: SkirmishTable.WireNet) -> void:
	var frames: Array = from.wire.duplicate(true)
	from.wire.clear()
	for f: Dictionary in frames:
		var m := str(f.get("p", {}).get("m", "")) if f.get("t") == "rpc" else ""
		if m in ["_rpc_report_ready", "_rpc_ready_withdrawn", "_rpc_ready_taken_back", "_rpc_set_game_phase"]:
			to._on_raw_command(from.my_slot, MPCommand.encode(f["t"], 1, f["p"], f.get("n", [])))


func _load_transport(slot: int) -> void:
	var tables: Array = await _two_tables(slot)
	var own: Dictionary = tables[1]
	var other: Dictionary = tables[2]
	var actor_net: SkirmishTable.WireNet = tables[3]
	var other_net: SkirmishTable.WireNet = tables[4]
	var cargo := own["cargo"] as GameUnit
	var truck := own["truck"] as GameUnit
	var reserve := own["reserve"] as GameUnit
	var other_cargo := other["cargo"] as GameUnit
	var other_truck := other["truck"] as GameUnit
	var other_reserve := other["reserve"] as GameUnit
	var other_phase: int = _second.opr_army_manager.game_phase

	await _present(cargo)
	await _open_radial(cargo)
	var beside_item := _find_radial("Truck", false)
	assert_object(beside_item).override_failure_message("the deployment wheel hides loading beside a transport").is_not_null()
	if beside_item == null:
		return
	assert_bool(beside_item.enabled).override_failure_message("loading beside a transport is greyed in online deployment").is_true()
	actor_net.wire.clear()
	await _click_radial(beside_item.id)
	assert_object(_t.main.opr_army_manager.transport_of(cargo)) \
		.override_failure_message("embark beside a transport was refused in online deployment (item=%s open=%s toast=%s lines=%s)" % [
			beside_item.id, str(_menu() != null and _menu().is_open()), _toast(), str(_t.lines)]).is_equal(truck)
	assert_bool(cargo.is_activated).override_failure_message("loading in deployment spent the activation").is_false()
	assert_int(_t.main.opr_army_manager.game_phase) \
		.override_failure_message("loading started this table's battle").is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_str(_toast()).override_failure_message("loading in deployment showed a start refusal: %s" % _toast()) \
		.is_empty()
	assert_int(_relay_embarks(actor_net, other_net)).override_failure_message("embark sent no sync frame").is_equal(1)
	await E2EBoot.settle(get_tree(), 2)
	assert_object(_second.opr_army_manager.transport_of(other_cargo)) \
		.override_failure_message("the other table did not show the unit aboard").is_equal(other_truck)
	assert_int(other_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)

	await _present(truck)
	await _open_radial(truck)
	var unload := _radial_item("unload_cargo_0")
	assert_object(unload).override_failure_message("the wheel hides unloading during online deployment").is_not_null()
	if unload == null:
		return
	assert_bool(unload.enabled).override_failure_message("unloading is greyed in online deployment").is_true()
	actor_net.wire.clear()
	await _click_radial("unload_cargo_0")
	assert_object(_t.main.opr_army_manager.transport_of(cargo)) \
		.override_failure_message("unload was refused in online deployment").is_null()
	assert_bool(cargo.is_activated).override_failure_message("unload in deployment started an activation").is_false()
	assert_str(_toast()).override_failure_message("unload in deployment showed a start refusal: %s" % _toast()) \
		.is_empty()
	assert_int(_relay_embarks(actor_net, other_net)).override_failure_message("unload sent no sync frame").is_equal(1)
	await E2EBoot.settle(get_tree(), 2)
	assert_object(_second.opr_army_manager.transport_of(other_cargo)) \
		.override_failure_message("the other table still shows the unit aboard").is_null()

	await _present(cargo)
	await _open_radial(cargo)
	var reserve_item := _find_radial("ReserveTruck", true)
	assert_object(reserve_item).override_failure_message("the deployment wheel hides loading into Ambush reserve").is_not_null()
	if reserve_item == null:
		return
	assert_bool(reserve_item.enabled).override_failure_message("loading into Ambush reserve is greyed online").is_true()
	actor_net.wire.clear()
	await _click_radial(reserve_item.id)
	assert_object(_t.main.opr_army_manager.transport_of(cargo)) \
		.override_failure_message("loading into Ambush reserve was refused online").is_equal(reserve)
	assert_int(_t.main.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_int(_relay_embarks(actor_net, other_net)).override_failure_message("reserve embark sent no sync frame").is_equal(1)
	await E2EBoot.settle(get_tree(), 2)
	assert_object(_second.opr_army_manager.transport_of(other_cargo)) \
		.override_failure_message("the other table did not show the unit aboard the reserve transport").is_equal(other_reserve)
	assert_int(_second.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)

	var host_table: Node = _t.main if slot == 1 else _second
	var guest_table: Node = _second if slot == 1 else _t.main
	var host_net: SkirmishTable.WireNet = _t.net if slot == 1 else _second_net
	var guest_net: SkirmishTable.WireNet = _second_net if slot == 1 else _t.net
	host_net.wire.clear()
	guest_net.wire.clear()
	guest_table._on_start_game_pressed()
	await E2EBoot.settle(get_tree(), 2)
	_carry_ready(guest_net, host_net)
	host_table._on_start_game_pressed()
	await E2EBoot.settle(get_tree(), 2)
	_carry_ready(host_net, guest_net)
	await E2EBoot.settle(get_tree(), 4)
	assert_int(_t.main.opr_army_manager.game_phase) \
		.override_failure_message("this table's battle did not start after both pressed Ready").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_int(_second.opr_army_manager.game_phase) \
		.override_failure_message("the other table's battle did not start after both pressed Ready").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_object(_t.main.opr_army_manager.transport_of(cargo)) \
		.override_failure_message("the battle started without the unit aboard its reserve transport").is_equal(reserve)
	assert_object(_second.opr_army_manager.transport_of(other_cargo)) \
		.override_failure_message("the other table started without the unit aboard its reserve transport").is_equal(other_reserve)


func test_host_loads_transports_before_the_battle(timeout := 120000) -> void:
	await _load_transport(1)


func test_guest_loads_transports_before_the_battle(timeout := 120000) -> void:
	await _load_transport(2)


func _shared_start() -> bool:
	if not _t.net.remote_game_phase_changed.is_connected(_t.main._on_remote_game_phase_changed):
		Import.wire_ready(_t.main, _t.net)
	_t.net.validated_peers[2] = true
	_t.net._host_record_ready(2, true)
	_t.main._on_start_game_pressed()
	for _i in 20:
		if _t.main.opr_army_manager.game_phase == OPRArmyManager.GamePhase.PLAYING:
			return true
		await get_tree().process_frame
	return _t.main.opr_army_manager.game_phase == OPRArmyManager.GamePhase.PLAYING


func _cast_window_cards() -> Array:
	var out: Array = []
	for n in _t.main.find_children("*", "PromptCard", true, false):
		if not n.is_queued_for_deletion() and (n as PromptCard).visible and str((n as PromptCard).title) == "Cast window":
			out.append(n)
	return out


func _aof_table(own: GameUnit, rules: Array) -> void:
	for gu in _t.main.opr_army_manager.game_units.values():
		var u := gu as GameUnit
		if u != null:
			u.unit_properties["game_system"] = "aof"
			u.unit_properties["faction_folder"] = "orcs"
	own.unit_properties["special_rules"] = rules


func test_speed_feat_refuses_while_reconnecting_then_spends_after_shared_start(timeout := 120000) -> void:
	var own: GameUnit = await _deployment(1, false)
	_aof_table(own, ["Speed Feat"])
	_t.net.active = false
	_t.main._is_reconnecting = true
	_clear_toast()
	_t.main.solo_spend_speed_feat(own)
	assert_str(_toast()).override_failure_message("reconnect refusal toast: '%s'" % _toast()).is_equal(NOT_STARTED)
	assert_bool(own.unit_properties.has("speed_feat_used_speed_feat")) \
		.override_failure_message("the feat was spent while the link was down").is_false()
	assert_bool(own.unit_properties.has("spell_move_mod")) \
		.override_failure_message("the movement modifier landed while the link was down").is_false()
	_t.net.active = true
	_t.main._is_reconnecting = false
	_clear_toast()
	_t.main.solo_spend_speed_feat(own)
	assert_str(_toast()).override_failure_message("still-deployment toast: '%s'" % _toast()).is_equal(NOT_STARTED)
	assert_bool(own.unit_properties.has("speed_feat_used_speed_feat")) \
		.override_failure_message("the feat was spent before the shared start").is_false()
	assert_bool(own.unit_properties.has("spell_move_mod")) \
		.override_failure_message("the movement modifier landed before the shared start").is_false()
	assert_bool(await _shared_start()).override_failure_message("the shared start did not begin the battle").is_true()
	await _t.main.core_activation_start(own)
	_t.main.solo_spend_speed_feat(own)
	assert_bool(bool(own.unit_properties.get("speed_feat_used_speed_feat", false))) \
		.override_failure_message("the feat did not spend after the shared start").is_true()
	assert_bool(own.unit_properties.has("spell_move_mod")) \
		.override_failure_message("the movement modifier did not land after the shared start").is_true()
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("spends its once-per-game move bonus"))) \
		.override_failure_message("no Speed Feat line: %s" % [_t.lines]).is_true()


func test_direct_rush_does_not_ask_the_cast_window_in_deployment_then_asks_once_after_start(timeout := 120000) -> void:
	var own: GameUnit = await _deployment(1, false)
	_aof_table(own, ["Caster(2)"])
	own.casts_current = 2
	_clear_toast()
	var lines_before := _t.lines.size()
	var done := [false]
	(func() -> void:
		await _t.main.solo_begin_auto(own, AiDecision.Action.RUSH)
		done[0] = true).call()
	for _i in 4:
		await get_tree().process_frame
	var cards := _cast_window_cards()
	assert_int(cards.size()).override_failure_message("deployment opened the Cast window card").is_equal(0)
	assert_bool(done[0]).override_failure_message("the refused Rush did not return before the cast window").is_true()
	assert_bool(_t.main._solo_cast_asked.has(own.get_instance_id())) \
		.override_failure_message("a refused deployment Rush used up the round's cast-window reminder").is_false()
	assert_int(_t.lines.size()).override_failure_message("the refused deployment Rush wrote battle-log lines: %s" % [_t.lines.slice(lines_before)]).is_equal(lines_before)
	assert_str(_toast()).override_failure_message("deployment Rush toast: '%s'" % _toast()).is_equal(NOT_STARTED)
	if not cards.is_empty():
		(cards[0] as PromptCard).resolve(false)
		for _i in 120:
			if done[0]:
				break
			await get_tree().process_frame
	assert_bool(await _shared_start()).override_failure_message("the shared start did not begin the battle").is_true()
	await _t.main.core_activation_start(own)
	_clear_toast()
	done[0] = false
	(func() -> void:
		await _t.main.solo_begin_auto(own, AiDecision.Action.RUSH)
		done[0] = true).call()
	for _i in 120:
		if not _cast_window_cards().is_empty():
			break
		await get_tree().process_frame
	cards = _cast_window_cards()
	assert_int(cards.size()).override_failure_message("after the start the Rush did not ask the Cast window once").is_equal(1)
	if cards.is_empty():
		return
	assert_bool(done[0]).override_failure_message("the Rush returned before the Cast window was answered").is_false()
	(cards[0] as PromptCard).resolve(false)
	for _i in 240:
		if done[0]:
			break
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("the Rush did not continue after the Cast window answer").is_true()
	assert_bool(_t.main._solo_cast_asked.has(own.get_instance_id())) \
		.override_failure_message("the Cast window answer was not recorded").is_true()
	_t.main._solo_end_targeting()
	await _t.main.solo_begin_auto(own, AiDecision.Action.RUSH)
	assert_int(_cast_window_cards().size()).override_failure_message("the same round asked the Cast window a second time").is_equal(0)
	_t.main._solo_end_targeting()
