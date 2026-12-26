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
	_main._autosave_controller.set_lesson_paused(true)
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
	_main._apply_turn_token(my_slot)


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


func _present(gu: GameUnit) -> void:
	_main.unit_dock.present_unit(gu)
	await E2EBoot.settle(get_tree())


func _button(text: String = "Activate") -> Button:
	for n: Node in _main.unit_dock.find_children("*", "Button", true, false):
		if (n as Button).text == text and (n as Button).is_visible_in_tree():
			return n as Button
	return null


func _press(text: String = "Activate") -> void:
	var b := _button(text)
	if b != null:
		b.pressed.emit()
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
	_main._apply_turn_token(2)
	await _present(mine)
	assert_object(_button()).override_failure_message("guest's own unit lost its Activate button").is_not_null()
	await _press()
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("guest's own unit did not start").is_true()


func test_host_cannot_start_the_guests_unit(timeout := 120000) -> void:
	_room(true, 1, {1: 1, GUEST_PEER: 2})
	_plain(1, "HostRifles", 0.0)
	var theirs := _plain(2, "GuestGuards", 12.0)
	_main._apply_turn_token(2)
	await _present(theirs)
	assert_object(_button()).override_failure_message("the host sees Activate on the guest's unit").is_null()
	_net.wire.clear()
	await _main.radial_menu_controller.card_start_activation(theirs)
	assert_bool(CoreActivation.session_open(theirs.unit_id)).override_failure_message("the guest's unit opened a session").is_false()
	assert_bool(theirs.is_activated).override_failure_message("the host marked the guest's unit activated").is_false()
	assert_int(_net.wire.size()).override_failure_message("the refused start sent frames: %s" % [_net.wire]).is_equal(0)
	assert_int(_main._hotseat_side_on_turn()).override_failure_message("the refused start changed the turn").is_equal(2)


func test_guest_cannot_start_the_hosts_unit(timeout := 120000) -> void:
	_room(true, 2, {1: 1, GUEST_PEER: 2})
	var theirs := _plain(1, "HostRifles", 0.0)
	_plain(2, "GuestGuards", 12.0)
	_main._apply_turn_token(1)
	await _present(theirs)
	assert_object(_button()).override_failure_message("the guest sees Activate on the host's unit").is_null()
	_net.wire.clear()
	await _main.radial_menu_controller.card_start_activation(theirs)
	assert_bool(CoreActivation.session_open(theirs.unit_id)).override_failure_message("the host's unit opened a session").is_false()
	assert_bool(theirs.is_activated).override_failure_message("the guest marked the host's unit activated").is_false()
	assert_int(_net.wire.size()).override_failure_message("the refused start sent frames: %s" % [_net.wire]).is_equal(0)
	assert_int(_main._hotseat_side_on_turn()).override_failure_message("the refused start changed the turn").is_equal(1)


func test_hotseat_still_offers_both_sides(timeout := 120000) -> void:
	_room(false, 1, {})
	var p1 := _plain(1, "Rifles", 0.0)
	var p2 := _plain(2, "Guards", 12.0)
	_main._apply_turn_token(2)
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
