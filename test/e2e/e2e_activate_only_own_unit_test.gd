extends GdUnitTestSuite
## Online, both players see the gold Activate button only on their own units; the other player's unit
## card offers no start. Hot-seat, one-person, computer and guest-left tables keep their old behaviour.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const GUEST_PEER := 7

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _real_om_net: Node
var _real_rmc_net: Node
var _net: WireNet
var _next_id := 900


class WireNet extends "res://scripts/network_manager.gd":
	var wire: Array = []
	var online := true
	var my_slot := 1
	const PRESENCE := ["sync_cursor_position", "sync_camera_direction", "sync_camera_position"]
	func is_multiplayer_active() -> bool:
		return online
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		if type == "rpc" and PRESENCE.has(str((payload as Dictionary)["m"])):
			return true
		wire.append({"t": type, "p": payload, "to": target_peer})
		return true
	func slot_has_human_peer(slot: int) -> bool:
		return online and slot > 0 and peer_to_slot.values().has(slot)
	func get_my_peer_id() -> int:
		return 1 if my_slot == 1 else GUEST_PEER
	func get_my_player_slot() -> int:
		return my_slot


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_real_om_net = _main.object_manager._network_manager
	_real_rmc_net = _main.radial_menu_controller.network_manager
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main, true)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {}
	_net = auto_free(WireNet.new())
	_net.army_manager = _main.opr_army_manager
	_main.network_manager = _net
	_main.radial_menu_controller.network_manager = _net
	_main.object_manager._network_manager = _net
	SoloHarness.controller(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	if _main != null:
		_main.object_manager.host_free_move = false
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_rmc_net
		_main.object_manager._network_manager = _real_om_net
	_net = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _room(online: bool, my_slot: int, peer_to_slot: Dictionary) -> void:
	_net.online = online
	_net.my_slot = my_slot
	_net.is_host = online and my_slot == 1
	_net.peer_to_slot = peer_to_slot.duplicate()
	SoloHarness.turn_token(_main, my_slot)


func _plain(pid: int, uname: String, x_in: float) -> GameUnit:
	var u := ParityTable._make_unit(_main, {"player": pid, "name": uname, "models": 2, "x_in": x_in, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": []},
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 2, "rules": []})
	for i in u.models.size():
		(u.models[i] as ModelInstance).model_index = i
		(u.models[i] as ModelInstance).node.set_meta("network_id", _next_id)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
		_next_id += 1
	return u


func _wait_until(cond: Callable, ms := 5000) -> bool:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _present(gu: GameUnit) -> void:
	_main.unit_dock.present_unit(gu)
	await _wait_until(func() -> bool:
		var cv := _main.unit_dock.get("_presented") as CardVisual
		return _main.unit_dock.get_presented_unit() == gu and (cv == null or not cv.is_processing()))
	await E2EBoot.settle(get_tree())


func _button(text: String = "Activate") -> Button:
	for n: Node in _main.unit_dock.find_children("*", "Button", true, false):
		if (n as Button).text == text and (n as Button).is_visible_in_tree():
			return n as Button
	return null


func _click_control(c: Control) -> void:
	if c == null:
		return
	var vp := _main.get_viewport()
	var at := c.get_global_rect().get_center()
	var w := c.get_window()
	if w != null and w != vp:
		at += Vector2(w.position)
	E2EBoot.motion_canvas(vp, at)
	await _runner.simulate_frames(1)
	var under := vp.gui_get_hovered_control()
	assert_bool(under == c or (under != null and c.is_ancestor_of(under))).override_failure_message(
		"'%s' is covered at %s by %s" % [c.name, at, under.get_path() if under != null else "nothing"]).is_true()
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await E2EBoot.settle(get_tree())


func _press(text: String = "Activate") -> void:
	var b := _button(text)
	if b != null:
		await _click_control(b)
	else:
		await E2EBoot.settle(get_tree())


func _menu() -> RadialMenu:
	return _main.radial_menu_controller.radial_menu


func _nodes(u: GameUnit) -> Array:
	var out: Array = []
	for m in u.models:
		out.append((m as ModelInstance).node)
	return out


func _open_radial(u: GameUnit) -> void:
	_main.object_manager.context_menu_requested.emit(Vector2(960, 520), _nodes(u))
	await _wait_until(func() -> bool:
		var m := _menu()
		if m == null or not m.is_open():
			return false
		var tw := m.get("_tween") as Tween
		return tw == null or not tw.is_running())
	await _runner.simulate_frames(2)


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
				await _runner.simulate_frames(1)
				break
	var at := _radial_reach(id)
	if at == Vector2.INF:
		return
	E2EBoot.motion_canvas(m.get_viewport(), at)
	await _runner.simulate_frames(1)
	E2EBoot.click_canvas(m.get_viewport(), at, true)
	E2EBoot.click_canvas(m.get_viewport(), at, false)
	await E2EBoot.settle(get_tree())


func test_host_own_unit_still_offers_and_starts(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	var mine := _plain(1, "HostRifles", 0.0)
	_plain(2, "GuestGuards", 12.0)
	await _present(mine)
	assert_object(_button()).override_failure_message("host's own unit lost its Activate button").is_not_null()
	await _press()
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("host's own unit did not start").is_true()


func test_guest_own_unit_still_offers_and_starts(timeout := 120000) -> void:
	_room(true, 2, {1: 1, GUEST_PEER: 2})
	_plain(1, "HostRifles", 0.0)
	var mine := _plain(2, "GuestGuards", 12.0)
	SoloHarness.turn_token(_main, 2)
	await _present(mine)
	assert_object(_button()).override_failure_message("guest's own unit lost its Activate button").is_not_null()
	await _press()
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("guest's own unit did not start").is_true()


func test_host_cannot_start_the_guests_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	_plain(1, "HostRifles", 0.0)
	var theirs := _plain(2, "GuestGuards", 12.0)
	SoloHarness.turn_token(_main, 2)
	await _present(theirs)
	assert_object(_button()).override_failure_message("the host sees Activate on the guest's unit").is_null()
	_net.wire.clear()
	await _main.radial_menu_controller.card_start_activation(theirs)
	assert_bool(CoreActivation.session_open(theirs.unit_id)).override_failure_message("the guest's unit opened a session").is_false()
	assert_bool(theirs.is_activated).override_failure_message("the host marked the guest's unit activated").is_false()
	assert_int(_net.wire.size()).override_failure_message("the refused start sent frames: %s" % [_net.wire]).is_equal(0)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message("the refused start changed the turn").is_equal(2)


func test_guest_cannot_start_the_hosts_unit(timeout := 120000) -> void:
	_room(true, 2, {1: 1, GUEST_PEER: 2})
	var theirs := _plain(1, "HostRifles", 0.0)
	_plain(2, "GuestGuards", 12.0)
	SoloHarness.turn_token(_main, 1)
	await _present(theirs)
	assert_object(_button()).override_failure_message("the guest sees Activate on the host's unit").is_null()
	_net.wire.clear()
	await _main.radial_menu_controller.card_start_activation(theirs)
	assert_bool(CoreActivation.session_open(theirs.unit_id)).override_failure_message("the host's unit opened a session").is_false()
	assert_bool(theirs.is_activated).override_failure_message("the guest marked the host's unit activated").is_false()
	assert_int(_net.wire.size()).override_failure_message("the refused start sent frames: %s" % [_net.wire]).is_equal(0)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message("the refused start changed the turn").is_equal(1)


func test_hotseat_still_offers_both_sides(timeout := 120000) -> void:
	_room(false, 1, {})
	var p1 := _plain(1, "Rifles", 0.0)
	var p2 := _plain(2, "Guards", 12.0)
	SoloHarness.turn_token(_main, 2)
	await _present(p2)
	assert_object(_button()).override_failure_message("hot-seat P2 lost Activate").is_not_null()
	await _press()
	assert_bool(CoreActivation.session_open(p2.unit_id)).override_failure_message("hot-seat P2 did not start").is_true()
	await _present(p1)
	assert_object(_button()).override_failure_message("hot-seat P1 lost Activate").is_not_null()


func test_a_table_for_one_person_still_starts_its_unit(timeout := 120000) -> void:
	_room(false, 1, {})
	var mine := _plain(1, "Rifles", 0.0)
	await _present(mine)
	assert_object(_button()).override_failure_message("the one-person table lost Activate").is_not_null()
	await _press()
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("the one-person unit did not start").is_true()


func test_a_table_against_the_computer_still_starts_the_humans_unit(timeout := 120000) -> void:
	_room(false, 1, {})
	_main.solo_ai_slots = {2: true}
	var mine := _plain(1, "Rifles", 0.0)
	var ai := _plain(2, "Nachtmahr", 12.0)
	await _present(mine)
	assert_object(_button()).override_failure_message("the human unit lost Activate against the computer").is_not_null()
	await _press()
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("the human unit did not start against the computer").is_true()
	await _present(ai)
	assert_object(_button()).override_failure_message("a computer unit gained the Activate button").is_null()


func test_a_room_after_the_other_player_left_still_starts_own_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1})
	var mine := _plain(1, "HostRifles", 0.0)
	_plain(2, "GoneGuards", 12.0)
	await _present(mine)
	assert_object(_button()).override_failure_message("the host lost Activate after the guest left").is_not_null()
	await _press()
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("the host's unit did not start after the guest left").is_true()


func test_the_activated_chip_still_corrects_the_other_players_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	_plain(1, "HostRifles", 0.0)
	var theirs := _plain(2, "GuestGuards", 12.0)
	theirs.activate(1)
	await _present(theirs)
	await _press("Activated")
	assert_bool(theirs.is_activated).override_failure_message("the Activated chip no longer corrects the guest's unit").is_false()


func test_the_wheel_greys_activate_on_the_other_players_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	_plain(1, "HostRifles", 0.0)
	var theirs := _plain(2, "GuestGuards", 12.0)
	SoloHarness.turn_token(_main, 2)
	await _open_radial(theirs)
	var item := _radial_item("toggle_activate")
	assert_object(item).override_failure_message("the wheel offers no Activate entry on the guest's unit").is_not_null()
	if item == null:
		return
	_net.wire.clear()
	await _click_radial("toggle_activate")
	assert_bool(CoreActivation.session_open(theirs.unit_id)) \
		.override_failure_message("the wheel started the guest's activation on the host's table").is_false()
	assert_bool(theirs.is_activated) \
		.override_failure_message("the wheel marked the guest's unit activated on the host's table").is_false()
	assert_int(_net.wire.size()).override_failure_message("the refused wheel entry sent frames: %s" % [_net.wire]).is_equal(0)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message("the refused wheel entry changed the turn").is_equal(2)
	assert_bool(item.enabled).override_failure_message("the wheel's Activate on the guest's unit is still enabled").is_false()
	assert_str(item.tooltip).override_failure_message("the greyed Activate does not name the other player: %s" % item.tooltip) \
		.is_equal("GuestGuards belongs to the other player")
	_menu().close()


func test_the_activated_chip_does_not_mark_the_other_players_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	_plain(1, "HostRifles", 0.0)
	var theirs := _plain(2, "GuestGuards", 12.0)
	SoloHarness.turn_token(_main, 2)
	await _present(theirs)
	assert_object(_button("Activated")).override_failure_message("the guest's card lost its Activated chip").is_not_null()
	_net.wire.clear()
	await _press("Activated")
	assert_bool(theirs.is_activated) \
		.override_failure_message("the host marked the guest's unit activated through its chip").is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)) \
		.override_failure_message("the refused chip handed the turn on").is_equal(2)
	assert_int(_net.wire.size()).override_failure_message("the refused chip sent frames: %s" % [_net.wire]).is_equal(0)


func test_the_activated_chip_still_marks_the_owners_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	var mine := _plain(1, "HostRifles", 0.0)
	_plain(1, "HostSecond", 4.0)
	_plain(2, "GuestGuards", 12.0)
	SoloHarness.turn_token(_main, 1)
	await _present(mine)
	await _press("Activated")
	assert_bool(CoreActivation.session_open(mine.unit_id) or mine.is_activated) \
		.override_failure_message("the owner's Activated chip no longer starts or marks its own unit").is_true()


func test_free_move_grants_no_activation_rights(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	_main.object_manager.host_free_move = true
	_plain(1, "HostRifles", 0.0)
	var theirs := _plain(2, "GuestGuards", 12.0)
	SoloHarness.turn_token(_main, 2)
	await _open_radial(theirs)
	var item := _radial_item("toggle_activate")
	assert_object(item).override_failure_message("free move removed the guest's Activate entry from the wheel").is_not_null()
	if item == null:
		return
	_net.wire.clear()
	await _click_radial("toggle_activate")
	assert_bool(item.enabled).override_failure_message("free move unlocked the wheel's Activate on the guest's unit").is_false()
	assert_str(item.tooltip).override_failure_message("free move changed the refusal reason: %s" % item.tooltip) \
		.is_equal("GuestGuards belongs to the other player")
	_menu().close()
	await _main.radial_menu_controller.card_start_activation(theirs)
	assert_bool(CoreActivation.session_open(theirs.unit_id)) \
		.override_failure_message("free move let the host start the guest's activation").is_false()
	assert_bool(theirs.is_activated) \
		.override_failure_message("free move let the host mark the guest's unit").is_false()
	assert_int(_net.wire.size()).override_failure_message("free move sent frames for the guest's unit: %s" % [_net.wire]).is_equal(0)


func test_a_pending_slot_zero_grants_no_activation_rights(timeout := 120000) -> void:
	_room(true, 0, {1: 1, GUEST_PEER: 2})
	_net.is_host = false
	var mine := _plain(1, "HostRifles", 0.0)
	_plain(2, "GuestGuards", 12.0)
	SoloHarness.turn_token(_main, 1)
	await _open_radial(mine)
	var item := _radial_item("toggle_activate")
	assert_object(item).override_failure_message("a pending slot removed the unit's Activate entry from the wheel").is_not_null()
	if item == null:
		return
	_net.wire.clear()
	await _click_radial("toggle_activate")
	assert_bool(item.enabled).override_failure_message("a pending slot unlocked the wheel's Activate").is_false()
	assert_str(item.tooltip).override_failure_message("a pending slot changed the refusal reason: %s" % item.tooltip) \
		.is_equal("HostRifles belongs to the other player")
	_menu().close()
	await _main.radial_menu_controller.card_start_activation(mine)
	assert_bool(CoreActivation.session_open(mine.unit_id)) \
		.override_failure_message("a pending slot let the unit start its activation").is_false()
	assert_bool(mine.is_activated).override_failure_message("a pending slot let the unit be marked").is_false()
	assert_int(_net.wire.size()).override_failure_message("a pending slot sent frames: %s" % [_net.wire]).is_equal(0)


func _guest_truck_and_cargo() -> Array:
	var truck := _plain(2, "GuestTruck", 0.0)
	truck.unit_properties["special_rules"] = ["Transport(6)"]
	var cargo := _plain(2, "GuestRiders", 0.04)
	assert_bool(bool(_main.opr_army_manager.can_embark(cargo, truck).get("ok", false))) \
		.override_failure_message("fixture: the guest's cargo cannot embark into its truck").is_true()
	return [truck, cargo]


func test_the_host_cannot_embark_the_guests_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	_plain(1, "HostRifles", 12.0)
	var tc := _guest_truck_and_cargo()
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	SoloHarness.turn_token(_main, 2)
	await _open_radial(cargo)
	var item := _radial_item("embark_0")
	assert_object(item).override_failure_message("the wheel offers no Embark entry on the guest's unit").is_not_null()
	if item == null:
		return
	_net.wire.clear()
	await _click_radial("embark_0")
	assert_bool(item.enabled).override_failure_message("the wheel's Embark on the guest's unit is still enabled").is_false()
	assert_str(item.tooltip).override_failure_message("the greyed Embark does not name the other player: %s" % item.tooltip) \
		.is_equal("GuestRiders belongs to the other player")
	_menu().close()
	await _main.radial_menu_controller._embark_unit({"game_unit": cargo, "embark_target": truck})
	assert_object(_main.opr_army_manager.transport_of(cargo)) \
		.override_failure_message("the host embarked the guest's unit").is_null()
	assert_bool(cargo.is_activated).override_failure_message("the host spent the guest's activation on embark").is_false()
	assert_int(_net.wire.size()).override_failure_message("the refused embark sent frames: %s" % [_net.wire]).is_equal(0)


func test_the_host_cannot_disembark_the_guests_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	_plain(1, "HostRifles", 12.0)
	var tc := _guest_truck_and_cargo()
	var truck: GameUnit = tc[0]
	var cargo: GameUnit = tc[1]
	assert_bool(_main.opr_army_manager.set_unit_embarked(cargo, truck, true)) \
		.override_failure_message("fixture: the guest's cargo could not board its truck").is_true()
	SoloHarness.turn_token(_main, 2)
	await _open_radial(cargo)
	var item := _radial_item("disembark")
	assert_object(item).override_failure_message("the wheel offers no Disembark entry on the guest's cargo").is_not_null()
	if item == null:
		return
	_net.wire.clear()
	await _click_radial("disembark")
	assert_bool(item.enabled).override_failure_message("the wheel's Disembark on the guest's cargo is still enabled").is_false()
	assert_str(item.tooltip).override_failure_message("the greyed Disembark does not name the other player: %s" % item.tooltip) \
		.is_equal("GuestRiders belongs to the other player")
	_menu().close()
	await _main.radial_menu_controller._on_action_selected("disembark", {"disembark_unit": cargo})
	assert_object(_main.opr_army_manager.transport_of(cargo)) \
		.override_failure_message("the host disembarked the guest's cargo").is_equal(truck)
	assert_bool(cargo.is_activated).override_failure_message("the host spent the guest's activation on disembark").is_false()
	assert_int(_net.wire.size()).override_failure_message("the refused disembark sent frames: %s" % [_net.wire]).is_equal(0)


func _regiment(pid: int, uname: String, x_in: float) -> Array:
	var u := _plain(pid, uname, x_in)
	u.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	var tray: RegimentTray = _main.opr_army_manager.form_regiment(u).tray
	return [u, tray]


func test_a_guest_cannot_activate_the_hosts_regiment_through_its_tray(timeout := 120000) -> void:
	_room(true, 2, {1: 1, GUEST_PEER: 2})
	var host := _regiment(1, "HostBlock", 0.0)
	var own := _regiment(2, "GuestBlock", 12.0)
	var host_tray: RegimentTray = host[1]
	var own_tray: RegimentTray = own[1]
	assert_bool(_main.object_manager._activation_owner_refused(host_tray)) \
		.override_failure_message("the host's block tray is not refused to the guest").is_true()
	assert_bool(_main.object_manager._activation_owner_refused(own_tray)) \
		.override_failure_message("the guest's own block tray is refused").is_false()
	await _open_radial(host[0])
	var item := _radial_item("toggle_activate")
	assert_object(item).override_failure_message("the wheel offers no Activate entry on the host's block").is_not_null()
	if item == null:
		return
	assert_bool(item.enabled).override_failure_message("the wheel's Activate on the host's block is still enabled").is_false()
	assert_str(item.tooltip).override_failure_message("the greyed Activate does not name the other player: %s" % item.tooltip) \
		.is_equal("HostBlock belongs to the other player")
	_menu().close()
	await _open_radial(own[0])
	var own_item := _radial_item("toggle_activate")
	assert_object(own_item).override_failure_message("the wheel offers no Activate entry on the guest's own block").is_not_null()
	if own_item == null:
		return
	assert_bool(own_item.enabled).override_failure_message("the guest's own block lost its Activate entry").is_true()
	await _click_radial("toggle_activate")
	assert_bool(CoreActivation.session_open((own[0] as GameUnit).unit_id)) \
		.override_failure_message("the guest's own block did not start").is_true()
