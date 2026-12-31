extends GdUnitTestSuite
## E2E — Online Re-Deployment: Ready never stalls when the only player holding Re-Deployment has
## left the room (while still waiting if that player is connected or reserved for rejoin).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Setup := preload("res://test/support/redeploy_facade.gd")


class StubNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1

	func is_multiplayer_active() -> bool:
		return true

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func get_my_peer_id() -> int:
		return 1

	func get_my_player_slot() -> int:
		return my_slot

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true

	func _remote_call(_method: String, _args: Array, _target_peer: int = 0) -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _real_net: Node
var _net: StubNet
var _root_before: Array
var _asked: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_net = auto_free(StubNet.new())
	_net.is_host = true
	_net.host_seat = 1
	_net.my_slot = 1
	_net.peer_to_slot = {1: 1, 7: 2}
	_net.slot_to_peer = {1: 1, 2: 7}
	_net.army_manager = _main.opr_army_manager
	_main.network_manager = _net
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.child_entered_tree.connect(_on_prompt)
	_asked = []


func after_test() -> void:
	if is_instance_valid(_main):
		_main.network_manager = _real_net
	if is_instance_valid(_net):
		_net.free()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _on_prompt(node: Node) -> void:
	if node is PromptCard and (node as PromptCard).title == "Re-Deployment":
		_asked.append((node as PromptCard).title)
		node.call_deferred("resolve", false)


func _unit(pid: int, unit_name: String, at: Vector3, rules: Array = []) -> GameUnit:
	var u: GameUnit = E2EBoot.make_unit(_main, pid, unit_name, [at])
	u.unit_properties.merge({"special_rules": rules, "game_system": "gff", "faction_folder": "battle_brothers"}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _count(needle: String) -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(needle)).size()


func test_departed_sole_carrier_is_passed_so_ready_does_not_stall(timeout := 120000) -> void:
	_unit(1, "HostGuard", Vector3(-0.3, 0, 0))
	_unit(2, "GuestCarrier", Vector3(0.3, 0, 0), ["Re-Deployment"])
	var phases: Array = []
	_net.remote_game_phase_changed.connect(func(p: int) -> void: phases.append(p))

	# Connected P2 -> Ready waits for P2.
	Setup.press_start(_main)
	await _runner.simulate_frames(4)
	assert_bool(_net.is_local_ready()).override_failure_message(
		"Connected P2 carrier must still hold Ready").is_false()
	assert_str(Setup.last_toast(_main)).contains("waiting for P2")

	# Temporarily disconnected P2 still reserved in seats_away -> Ready still waits.
	_net.peer_to_slot = {1: 1}
	_net.slot_to_peer = {1: 1, 2: 0}
	_net.seats_away = {2: true}
	Setup.press_start(_main)
	await _runner.simulate_frames(4)
	assert_bool(_net.is_local_ready()).override_failure_message(
		"Reserved P2 carrier in seats_away must still hold Ready").is_false()

	# P2 leaves permanently (gone from peer_to_slot and seats_away) -> passed over, Ready opens and game starts.
	_net.seats_away.clear()
	_net.slot_to_peer = {1: 1}
	Setup.press_start(_main)
	await _runner.simulate_frames(4)
	assert_bool(phases.has(OPRArmyManager.GamePhase.PLAYING)).override_failure_message(
		"Departed sole carrier P2 must be passed over so Ready starts the game").is_true()
	assert_int(_count("Re-Deployment: P2 passes")).is_equal(1)
	assert_bool(_net.sent.any(func(m: Dictionary) -> bool:
		return str(m["t"]) == "redeploy_step" and int((m["p"] as Dictionary).get("pid", 0)) == 2 and str((m["p"] as Dictionary).get("unit", "x")).is_empty())).is_true()


func test_departed_opponent_passed_while_present_host_carrier_still_gets_turn(timeout := 120000) -> void:
	_unit(1, "HostCarrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	_unit(2, "GuestCarrier", Vector3(0.3, 0, 0), ["Re-Deployment"])
	Setup.turn_to(_main, 2)
	_net.peer_to_slot = {1: 1}
	_net.slot_to_peer = {1: 1}
	_net.seats_away.clear()
	var phases: Array = []
	_net.remote_game_phase_changed.connect(func(p: int) -> void: phases.append(p))

	# P2 would open, but has left -> P2 is passed over and host P1 is prompted for its own turn.
	Setup.press_start(_main)
	await _runner.simulate_frames(6)
	assert_int(_count("Re-Deployment: P2 passes")).is_equal(1)
	assert_int(_asked.size()).override_failure_message("Present P1 carrier must still be asked").is_equal(1)
	assert_int(_count("Re-Deployment: P1 passes")).is_equal(1)
	assert_bool(phases.has(OPRArmyManager.GamePhase.PLAYING)).is_false()

	# Pressing Ready again after P1 passed opens the game cleanly.
	Setup.press_start(_main)
	await _runner.simulate_frames(4)
	assert_bool(phases.has(OPRArmyManager.GamePhase.PLAYING)).is_true()


## Point 1: Only the host knows seats_away and may pass an absent side; a guest table pressing Ready
## while another seat is missing from its peer_to_slot sends nothing, logs nothing, and waits.
func test_guest_table_never_passes_absent_side_when_pressing_ready(timeout := 120000) -> void:
	_unit(1, "HostGuard", Vector3(-0.3, 0, 0))
	_unit(2, "MissingCarrier", Vector3(0.3, 0, 0), ["Re-Deployment"])
	_net.is_host = false
	_net.my_slot = 3
	_net.peer_to_slot = {1: 1, 9: 3}
	_net.slot_to_peer = {1: 1, 3: 9}
	_net.seats_away.clear()
	_net.sent.clear()

	Setup.press_start(_main)
	await _runner.simulate_frames(4)
	assert_bool(_net.is_local_ready()).override_failure_message(
		"Guest must wait and never pass an absent side locally").is_false()
	assert_int(_count("Re-Deployment: P2 passes")).override_failure_message(
		"Guest must not log a pass for a missing seat").is_equal(0)
	assert_bool(_net.sent.any(func(m: Dictionary) -> bool: return str(m["t"]) == "redeploy_step")).override_failure_message(
		"Guest must not send redeploy_step for a missing seat").is_false()


## Point 2: The host's empty pass counts by itself even while the leaver still stands in the
## receiver's older peer_to_slot.
func test_host_empty_pass_accepted_even_while_leaver_still_in_receivers_peer_list(timeout := 120000) -> void:
	_unit(1, "HostGuard", Vector3(-0.3, 0, 0))
	_unit(2, "LeaverCarrier", Vector3(0.3, 0, 0), ["Re-Deployment"])
	_net.is_host = false
	_net.my_slot = 3
	_net.peer_to_slot = {1: 1, 7: 2, 9: 3}
	_net.slot_to_peer = {1: 1, 2: 7, 3: 9}

	Setup.remote_answer(_main, {"pid": 2, "unit": ""}, 1)
	assert_int(_count("Re-Deployment: P2 passes")).override_failure_message(
		"Host's empty pass must be accepted even while seat 2 is still in receiver's peer_to_slot").is_equal(1)

	Setup.remote_answer(_main, {"pid": 3, "unit": ""}, 1)
	assert_int(_count("Re-Deployment: P3 passes")).override_failure_message(
		"Host's empty pass must never count for this table's own seat").is_equal(0)
