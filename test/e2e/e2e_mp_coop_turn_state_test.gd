extends GdUnitTestSuite
## Online co-op (two humans, slots 1 and 2, and a computer seat, slot 3) turn-state ownership:
## the host owns the round advance and its opener/owed-reply state, and a guest's Pass goes to the
## host, which checks it against the unit's own owner slot.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const RoundHarness := preload("res://test/support/round_harness.gd")
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gff",
	"faction_folder": "dwarf_guilds", "rules": []}
const RULE := "Infiltrate Aura"

const RECEIVE_DOORS := [["remote_activation_updated", "_on_remote_activation_updated"],
	["turn_state_received", "_on_turn_state_received"], ["command_received", "_on_network_command"],
	["remote_wounds_updated", "_on_remote_wounds_updated"], ["remote_round_advanced", "_on_remote_round_advanced"],
	["remote_log_event_received", "_on_remote_log_event"], ["player_disconnected", "_on_player_left"]]


class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	func is_multiplayer_active() -> bool:
		return active
	func _validate_rpc_ready(_context: String = "") -> bool:
		return active
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true
	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		sent.append({"t": "rpc", "p": {"m": method, "a": args}, "to": target_peer})
	func slot_has_human_peer(slot: int) -> bool:
		return slot == 1 or slot == 2
	func get_my_peer_id() -> int:
		return my_peer
	func get_my_player_slot() -> int:
		return my_slot
	func push_roster_to_peer(_peer_id: int) -> void:
		pass
	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_epoch_before = AiActRecorder.rules_epoch
	_tables.clear()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	_close_tables()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _close_tables() -> void:
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["fake"]):
			t["fake"].free()
	_tables.clear()


func _boot_table(slot: int, host: bool) -> Dictionary:
	var runner: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	await runner.simulate_frames(4)
	var real_net: Node = main.network_manager
	var fake := FakeNet.new()
	fake.my_slot = slot
	fake.my_peer = 1 if slot == 1 else 42
	fake.is_host = host
	fake.army_manager = main.opr_army_manager
	fake.peer_to_slot = {1: 1, 42: 2}
	main.network_manager = fake
	main.radial_menu_controller.network_manager = fake
	main.object_manager._network_manager = fake
	for pair in RECEIVE_DOORS:
		if fake.has_signal(pair[0]) and main.has_method(pair[1]):
			fake.connect(pair[0], Callable(main, pair[1]))
	SoloHarness.start(main, [3])
	var table := {"runner": runner, "main": main, "fake": fake, "real_net": real_net, "units": {}}
	_tables.append(table)
	return table


func _add_units(t: Dictionary) -> void:
	var main: Node = t["main"]
	AiActRecorder.rules_epoch = 197
	main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var rows := [
		["Bearer", 1, [RULE], 50, 0.0],
		["Veteran", 1, [], 60, 4.0],
		["Warrior", 1, [], 35, 8.0],
		["Elite", 1, [], 60, 12.0],
		["Captain", 2, [RULE], 45, 16.0],
		["Foe", 2, [], 90, 20.0],
		["Raider", 2, [], 55, 24.0],
		["AI Bearer", 3, [RULE], 50, 28.0],
		["Drone", 3, [], 40, 32.0],
		["Brute", 3, [], 70, 36.0],
	]
	for row in rows:
		var u: GameUnit = ParityTable._make_unit(main, SIDE.merged({"player": row[1], "name": row[0],
			"x_in": row[4], "rules": row[2]}, true), RIFLE)
		u.unit_properties["cost"] = row[3]
		t["units"][row[0]] = u


func _rpc_frames(t: Dictionary, method: String) -> Array:
	return t["fake"].sent.filter(func(f: Dictionary) -> bool:
		var p: Variant = f.get("p", {})
		return str(f.get("t", "")) == "rpc" and p is Dictionary and str((p as Dictionary).get("m", "")) == method)


func _wait(cond: Callable) -> void:
	for _i in 240:
		if cond.call():
			return
		await get_tree().process_frame


func _log_text(main: Node) -> String:
	var out := ""
	for e in main.battle_log.entries():
		out += str((e as Dictionary)["text"]) + "\n"
	return out


## Replay recorded RPC frames into the other table's fake NetworkManager (the real receiver methods).
func _replay_into(fake: Node, frames: Array) -> void:
	for f in frames:
		var p: Variant = (f as Dictionary).get("p", {})
		if str((f as Dictionary).get("t", "")) != "rpc" or not (p is Dictionary):
			continue
		var method := str((p as Dictionary).get("m", ""))
		var args: Array = (p as Dictionary).get("a", [])
		if method in ["sync_round_advance", "sync_turn_state", "sync_unit_property"]:
			fake.callv(method, args)


func test_a_guest_next_round_requests_the_host_and_lands_the_hosts_opener_and_replies(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		RoundHarness.hold_ai_reply_from(main, main.opr_army_manager.round_advanced)   # its opener is not played
		main._solo_batch = true
		main.opr_army_manager.rule_state["pending_replies"] = 0
	# The host took the last activation of round 1; the guest still holds the stale default.
	a["main"]._solo_ai_took_last_activation = false
	b["main"]._solo_ai_took_last_activation = true
	a["fake"].sent.clear()
	b["fake"].sent.clear()

	await b["main"]._do_next_round(1)

	assert_int(b["main"].opr_army_manager.current_round) \
		.override_failure_message("the guest advanced its own round instead of asking the host") \
		.is_equal(1)
	var requests: Array = b["fake"].sent.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "request_next_round")
	assert_int(requests.size()).override_failure_message(
		"the guest's Next Round sent no request_next_round to the host").is_equal(1)
	if requests.is_empty():
		return
	var req: Dictionary = requests.front()
	a["fake"].command_received.emit("request_next_round", req["p"], 42)
	await _wait(func() -> bool: return a["main"].opr_army_manager.current_round == 2 \
		and not _rpc_frames(a, "sync_turn_state").is_empty())
	assert_int(a["main"].opr_army_manager.current_round) \
		.override_failure_message("the host did not advance on the guest's request").is_equal(2)
	var advances := _rpc_frames(a, "sync_round_advance")
	assert_int(advances.size()).override_failure_message(
		"the host sent no sync_round_advance").is_equal(1)
	if advances.is_empty():
		return
	_replay_into(b["fake"], advances)
	await E2EBoot.settle(get_tree())

	assert_int(b["main"].opr_army_manager.current_round) \
		.override_failure_message("the guest did not apply the host's round advance").is_equal(2)
	var turns := _rpc_frames(a, "sync_turn_state")
	assert_int(turns.size()).override_failure_message(
		"the host sent no sync_turn_state with the owed-reply state").is_equal(1)
	if turns.is_empty():
		return
	_replay_into(b["fake"], turns)
	await E2EBoot.settle(get_tree())

	assert_int(b["main"]._solo_pending_replies) \
		.override_failure_message("the guest's owed-reply state did not learn the host's opener (%d vs host %d)" % [
			b["main"]._solo_pending_replies, a["main"]._solo_pending_replies]) \
		.is_equal(a["main"]._solo_pending_replies)
	assert_bool(b["main"]._solo_ai_took_last_activation) \
		.override_failure_message("the guest's last-activation opener state differs from the host's (%s vs host %s)" % [
			str(b["main"]._solo_ai_took_last_activation), str(a["main"]._solo_ai_took_last_activation)]) \
		.is_equal(a["main"]._solo_ai_took_last_activation)
	assert_int(a["main"]._solo_pending_replies) \
		.override_failure_message("fixture: the host's opener is an AI activation (pending 1)").is_equal(1)
	assert_int(_rpc_frames(b, "sync_round_advance").size()) \
		.override_failure_message("the guest echoed a round advance").is_zero()
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_a_guests_pass_goes_to_the_host_and_is_checked_against_the_units_owner_slot(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		main._solo_ai_busy = true
		main._solo_batch = true
		main._solo_pending_replies = 1
		for name in ["Bearer", "Veteran", "Warrior", "Elite", "Foe", "Raider"]:
			t["units"][name].is_activated = true
		t["units"]["Captain"].unit_properties["special_rules"] = ["Delayed Action"]
		t["units"]["Captain"].is_activated = false
	a["fake"].sent.clear()
	b["fake"].sent.clear()

	var carrier: GameUnit = b["units"]["Captain"]
	await b["main"].solo_begin_pass(carrier)

	assert_bool(SoloController.delayed_action_used_this_round(carrier, 1)) \
		.override_failure_message("the guest applied the pass locally before the host validated it").is_false()
	assert_int(b["main"]._solo_pending_replies) \
		.override_failure_message("the guest changed its own owed-reply debt on a pass the host owns").is_equal(1)
	var requests: Array = b["fake"].sent.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "request_delayed_action" and int(f.get("to", 0)) == 1)
	assert_int(requests.size()).override_failure_message(
		"the guest's Pass sent no request_delayed_action to the host").is_equal(1)
	if requests.is_empty():
		return
	var req: Dictionary = requests.front()
	a["fake"].command_received.emit("request_delayed_action", req["p"], 42)
	await _wait(func() -> bool: return SoloController.delayed_action_used_this_round(a["units"]["Captain"], 1))
	assert_bool(SoloController.delayed_action_used_this_round(a["units"]["Captain"], 1)) \
		.override_failure_message("the host did not apply the guest's legal pass").is_true()
	assert_int(a["main"]._solo_pending_replies) \
		.override_failure_message("the host did not book the reply owed for the pass").is_equal(2)
	var text := _log_text(a["main"])
	assert_str(text).override_failure_message("the host logged the pass against slot 1, not the unit's owner slot 2:\n%s" % text) \
		.contains("you have 1 (")
	assert_str(text).override_failure_message("the host never logged the guest's pass:\n%s" % text) \
		.contains("Delayed Action: Captain passes the turn")
	var prop_frames := _rpc_frames(a, "sync_unit_property")
	assert_bool(prop_frames.any(func(f: Dictionary) -> bool:
		var args: Array = (f["p"] as Dictionary)["a"]
		return args.size() >= 3 and str(args[1]) == SoloController.DELAYED_ACTION_STAMP \
			and str(args[0]) == carrier.unit_id and int(args[2]) == 1)) \
		.override_failure_message("the host's pass stamp did not travel to the guest's table").is_true()
	for frame in prop_frames:
		var args: Array = (frame["p"] as Dictionary)["a"]
		b["fake"].callv("sync_unit_property", args)
	assert_bool(SoloController.delayed_action_used_this_round(carrier, 1)) \
		.override_failure_message("the guest's carrier carries no pass stamp after the host's frame").is_true()
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_a_guest_round_and_caster_points_advance_before_the_ambush_placement(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		RoundHarness.hold_ai_reply_from(main, main.opr_army_manager.round_advanced)   # its opener is not played
		main._solo_batch = true
		var caster: GameUnit = t["units"]["AI Bearer"]
		caster.unit_properties["special_rules"] = ["Caster(2)"]
		caster.casts_per_round = 2
		caster.casts_current = 0
	# The host's Ambush reserve still waits for its placement when round 2 starts.
	var ambusher: GameUnit = ParityTable._make_unit(a["main"], SIDE.merged({"player": 1, "name": "Ambusher",
		"x_in": 120.0, "rules": ["Ambush"]}, true), RIFLE)
	ambusher.unit_properties["ambush_reserve"] = true
	a["main"].solo_controller.ambush_reserve = [ambusher]
	Reserve.set_arrival_objective(a["main"], Vector2.ZERO)
	a["fake"].sent.clear()
	b["fake"].sent.clear()

	a["main"]._do_next_round(1)   # stops inside the Ambush placement prompt
	await _wait(func() -> bool: return not _rpc_frames(a, "sync_round_advance").is_empty())
	var advances := _rpc_frames(a, "sync_round_advance")
	assert_int(advances.size()).override_failure_message(
		"the host sent no round advance while the Ambush prompt stood").is_equal(1)
	if not advances.is_empty():
		_replay_into(b["fake"], advances)
	await E2EBoot.settle(get_tree())

	assert_int(b["main"].opr_army_manager.current_round) \
		.override_failure_message("the guest stayed in the old round during the Ambush placement") \
		.is_equal(2)
	assert_int((b["units"]["AI Bearer"] as GameUnit).casts_current) \
		.override_failure_message("the guest's caster did not receive the new round's tokens during the Ambush placement") \
		.is_equal(2)
	Reserve.keep_waiting(a["main"])
	await E2EBoot.settle(get_tree())
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_a_table_loaded_at_pending_round_start_keeps_the_guest_in_the_files_round(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 2
		main._solo_ai_busy = true
		main._solo_batch = true
	# The file already holds round 2 and only its round-start beats are owed.
	a["main"].opr_army_manager.rule_state["pending_round_start"] = 2
	a["fake"].sent.clear()
	b["fake"].sent.clear()

	await a["main"]._on_load_completed(0)
	await E2EBoot.settle(get_tree())
	var advances := _rpc_frames(a, "sync_round_advance")
	assert_int(advances.size()).override_failure_message(
		"the host sent a round advance for a file that already holds the new round").is_zero()
	_replay_into(b["fake"], a["fake"].sent)
	await E2EBoot.settle(get_tree())
	assert_int(b["main"].opr_army_manager.current_round) \
		.override_failure_message("the guest advanced past the round of the loaded file").is_equal(2)
	assert_int(a["main"].opr_army_manager.current_round).is_equal(2)
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()


func _deliver_frames(from_t: Dictionary, to_t: Dictionary, peer: int) -> void:
	for f in from_t["fake"].sent:
		var frame: Dictionary = f as Dictionary
		if str(frame.get("t", "")) == "rpc":
			var p: Dictionary = frame.get("p", {})
			var method := str(p.get("m", ""))
			if method in ["sync_round_advance", "sync_turn_state", "sync_log_event", "sync_unit_property", "sync_unit_activation"]:
				to_t["fake"].callv(method, p.get("a", []))
		else:
			to_t["fake"].command_received.emit(str(frame.get("t", "")), frame.get("p", {}), peer)


func test_a_guests_last_activation_ends_the_round_through_the_host_once(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		main._solo_ai_busy = false
		main._solo_batch = true
		main._solo_pending_replies = 0
		for name in ["Bearer", "Veteran", "Warrior", "Elite", "Foe", "Captain", "AI Bearer", "Drone", "Brute"]:
			t["units"][name].is_activated = true
		t["units"]["Raider"].is_activated = false
	# The host's own opener flag is stale; the guest took the last activation and knows it was human.
	a["main"]._solo_ai_took_last_activation = true
	a["fake"].sent.clear()
	b["fake"].sent.clear()
	var last: GameUnit = b["units"]["Raider"]
	last.is_activated = true
	await b["main"]._solo_finish_human_activation(last)
	await E2EBoot.settle(get_tree())
	var requests: Array = b["fake"].sent.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "request_next_round")
	assert_int(requests.size()).override_failure_message("the guest did not ask the host to end its round").is_equal(1)
	_deliver_frames(b, a, 42)
	await _wait(func() -> bool: return a["main"].opr_army_manager.current_round == 2 \
		and not _rpc_frames(a, "sync_turn_state").is_empty())
	await E2EBoot.settle(get_tree())
	_deliver_frames(a, b, 1)
	await E2EBoot.settle(get_tree())

	assert_int(a["main"].opr_army_manager.current_round).is_equal(2)
	assert_int(b["main"].opr_army_manager.current_round).is_equal(2)
	var total_adv := _rpc_frames(a, "sync_round_advance").size() + _rpc_frames(b, "sync_round_advance").size()
	assert_int(total_adv).override_failure_message("the round advanced more than once").is_equal(1)
	assert_int(_rpc_frames(b, "sync_round_advance").size()).override_failure_message("the guest echoed a round advance").is_zero()
	assert_bool(a["main"]._solo_ai_took_last_activation).override_failure_message(
		"opener flag differs: host %s guest %s" % [str(a["main"]._solo_ai_took_last_activation), str(b["main"]._solo_ai_took_last_activation)]) \
		.is_equal(b["main"]._solo_ai_took_last_activation)
	assert_int(a["main"]._solo_pending_replies).override_failure_message(
		"owed replies differ: host %d guest %d" % [a["main"]._solo_pending_replies, b["main"]._solo_pending_replies]) \
		.is_equal(b["main"]._solo_pending_replies)
	var opener_a := _rpc_frames(a, "sync_unit_activation").filter(func(f: Dictionary) -> bool:
		return str(((f["p"] as Dictionary)["a"] as Array)[0]).contains("AI Bearer"))
	var opener_b := _rpc_frames(b, "sync_unit_activation").filter(func(f: Dictionary) -> bool:
		return str(((f["p"] as Dictionary)["a"] as Array)[0]).contains("AI Bearer"))
	assert_int(opener_a.size()).override_failure_message("the host did not play the AI opener once").is_equal(1)
	assert_int(opener_b.size()).override_failure_message("the guest played the AI opener itself").is_zero()
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_a_hosts_next_round_pressed_with_the_guests_last_activation_advances_once(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		main._solo_ai_busy = false
		main._solo_batch = true
		main._solo_pending_replies = 0
		main._solo_ai_took_last_activation = false
		for name in ["Bearer", "Veteran", "Warrior", "Elite", "Foe", "Captain", "AI Bearer", "Drone", "Brute"]:
			t["units"][name].is_activated = true
		t["units"]["Raider"].is_activated = false
	a["fake"].sent.clear()
	b["fake"].sent.clear()
	var last: GameUnit = b["units"]["Raider"]
	last.is_activated = true
	await b["main"]._solo_finish_human_activation(last)
	await E2EBoot.settle(get_tree())
	var requests: Array = b["fake"].sent.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "request_next_round")
	assert_int(requests.size()).override_failure_message("the guest sent no request for its last activation").is_equal(1)
	if requests.is_empty():
		return
	a["main"]._do_next_round(1)
	a["fake"].command_received.emit("request_next_round", (requests.front() as Dictionary)["p"], 42)
	await _wait(func() -> bool: return a["main"].opr_army_manager.current_round == 2 \
		and not _rpc_frames(a, "sync_turn_state").is_empty())
	await E2EBoot.settle(get_tree())
	_deliver_frames(a, b, 1)
	await E2EBoot.settle(get_tree())
	assert_int(a["main"].opr_army_manager.current_round).is_equal(2)
	assert_int(b["main"].opr_army_manager.current_round).is_equal(2)
	var total_adv := _rpc_frames(a, "sync_round_advance").size() + _rpc_frames(b, "sync_round_advance").size()
	assert_int(total_adv).override_failure_message("the simultaneous host press and guest request advanced twice").is_equal(1)
	assert_int(_rpc_frames(b, "sync_round_advance").size()).override_failure_message("the guest echoed a round advance").is_zero()
	var opener_a := _rpc_frames(a, "sync_unit_activation").filter(func(f: Dictionary) -> bool:
		return str(((f["p"] as Dictionary)["a"] as Array)[0]).contains("AI Bearer"))
	var opener_b := _rpc_frames(b, "sync_unit_activation").filter(func(f: Dictionary) -> bool:
		return str(((f["p"] as Dictionary)["a"] as Array)[0]).contains("AI Bearer"))
	assert_int(opener_a.size()).override_failure_message("the host did not play the AI opener once").is_equal(1)
	assert_int(opener_b.size()).override_failure_message("the guest played the AI opener itself").is_zero()
	assert_int(a["main"]._solo_pending_replies).is_equal(b["main"]._solo_pending_replies)
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_a_guests_last_activation_ending_the_final_round_tells_the_guest(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main._ensure_solo_controller()
		main.solo_controller.game_rounds = 1
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		main._solo_ai_busy = false
		main._solo_batch = true
		main._solo_pending_replies = 0
		main._solo_ai_took_last_activation = false
		for name in ["Bearer", "Veteran", "Warrior", "Elite", "Foe", "Captain", "AI Bearer", "Drone", "Brute"]:
			t["units"][name].is_activated = true
		t["units"]["Raider"].is_activated = false
	a["fake"].sent.clear()
	b["fake"].sent.clear()
	var last: GameUnit = b["units"]["Raider"]
	last.is_activated = true
	await b["main"]._solo_finish_human_activation(last)
	await E2EBoot.settle(get_tree())
	var requests: Array = b["fake"].sent.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "request_next_round")
	assert_int(requests.size()).override_failure_message("the guest sent no request for its final activation").is_equal(1)
	if requests.is_empty():
		return
	_deliver_frames(b, a, 42)
	await _wait(func() -> bool: return a["main"]._solo_game_finished)
	await E2EBoot.settle(get_tree())
	_deliver_frames(a, b, 1)
	await E2EBoot.settle(get_tree())
	assert_bool(a["main"]._solo_game_finished).override_failure_message("the host did not finish the match on the final round").is_true()
	assert_bool(b["main"]._solo_game_finished).override_failure_message(
		"the guest never learned the final round ended the match").is_true()
	assert_str(str(b["main"]._match_words)).override_failure_message("the guest shows no result text").is_not_empty()
	assert_str(str(b["main"]._match_words)).is_equal(str(a["main"]._match_words))
	_close_tables()


func test_a_refused_pass_asked_by_a_guest_shows_its_reason_on_both_screens(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		main._solo_ai_busy = true
		main._solo_batch = true
		main._solo_pending_replies = 1
		for name in ["Bearer", "Veteran", "Warrior", "Elite", "Foe", "Raider", "AI Bearer", "Drone", "Brute"]:
			t["units"][name].is_activated = true
		t["units"]["Captain"].unit_properties["special_rules"] = ["Delayed Action"]
		t["units"]["Captain"].is_activated = false
	a["fake"].sent.clear()
	b["fake"].sent.clear()

	var carrier: GameUnit = b["units"]["Captain"]
	await b["main"].solo_begin_pass(carrier)
	var requests: Array = b["fake"].sent.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "request_delayed_action" and int(f.get("to", 0)) == 1)
	assert_int(requests.size()).override_failure_message(
		"the guest's refused Pass sent no request_delayed_action to the host").is_equal(1)
	if requests.is_empty():
		return
	a["fake"].command_received.emit("request_delayed_action", (requests.front() as Dictionary)["p"], 42)
	await _wait(func() -> bool: return _log_text(a["main"]).contains("Delayed Action: Captain may not pass"))
	var host_text := _log_text(a["main"])
	assert_str(host_text).override_failure_message("the host never wrote the refused pass line:\n%s" % host_text) \
		.contains("Delayed Action: Captain may not pass")
	assert_int(a["fake"].sent.filter(func(f: Dictionary) -> bool:
		var p: Variant = f.get("p", {})
		return str(f.get("t", "")) == "rpc" and p is Dictionary \
			and str((p as Dictionary).get("m", "")) == "sync_log_event" \
			and str(((p as Dictionary).get("a", []) as Array)[1]).contains("Delayed Action: Captain may not pass")).size()) \
		.override_failure_message("the host's refusal line never left for the guest").is_equal(1)
	for frame in a["fake"].sent:
		var p: Variant = (frame as Dictionary).get("p", {})
		if str((frame as Dictionary).get("t", "")) == "rpc" and p is Dictionary \
				and str((p as Dictionary).get("m", "")) == "sync_log_event":
			b["fake"].callv("sync_log_event", (p as Dictionary).get("a", []))
	await E2EBoot.settle(get_tree())
	var guest_text := _log_text(b["main"])
	assert_str(guest_text).override_failure_message("the guest never received the refused pass reason:\n%s" % guest_text) \
		.contains("Delayed Action: Captain may not pass")
	assert_bool(SoloController.delayed_action_used_this_round(carrier, 1)) \
		.override_failure_message("a refused pass stamped the guest's carrier").is_false()
	assert_int(a["main"]._solo_pending_replies).is_equal(1)
	assert_int(b["main"]._solo_pending_replies).is_equal(1)
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()


func _open_radial_for(main: Node, u: GameUnit) -> void:
	var nodes: Array = []
	for m in u.models:
		var mi := m as ModelInstance
		if mi.node == null or not is_instance_valid(mi.node):
			continue
		if not mi.node.has_meta("model_instance"):
			mi.node.set_meta("model_instance", mi)
			mi.node.set_meta("model_index", mi.model_index)
		nodes.append(mi.node)
	main.object_manager.context_menu_requested.emit(Vector2(960, 520), nodes)
	await _wait(func() -> bool: return main.radial_menu_controller.radial_menu.is_open())
	await get_tree().process_frame
	await get_tree().process_frame


func _radial_reach(m: RadialMenu, id: String) -> Vector2:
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


func _click_radial_item(main: Node, id: String) -> void:
	var m: RadialMenu = main.radial_menu_controller.radial_menu
	if m == null or not m.is_open():
		return
	var tier = m.get("_tier")
	if tier != null:
		for it in (tier as Array):
			if (it as RadialMenu.RadialMenuItem).id == id:
				E2EBoot.motion_canvas(m.get_viewport(), _radial_reach(m, "more"))
				await get_tree().process_frame
				break
	var at := _radial_reach(m, id)
	if at == Vector2.INF:
		return
	E2EBoot.motion_canvas(m.get_viewport(), at)
	await get_tree().process_frame
	E2EBoot.click_canvas(m.get_viewport(), at, true)
	E2EBoot.click_canvas(m.get_viewport(), at, false)
	await E2EBoot.settle(get_tree())


func test_the_host_cannot_pass_a_guest_units_delayed_action(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		main._solo_ai_busy = true
		main._solo_batch = true
		main._solo_pending_replies = 0
		t["units"]["Captain"].unit_properties["special_rules"] = ["Delayed Action"]
		for name in ["Foe", "Raider"]:
			t["units"][name].is_activated = true
		for name in ["Captain", "AI Bearer", "Drone", "Brute"]:
			t["units"][name].is_activated = false
	a["fake"].sent.clear()
	b["fake"].sent.clear()

	var host: Node = a["main"]
	var carrier: GameUnit = a["units"]["Captain"]
	await _open_radial_for(host, carrier)
	var menu: RadialMenu = host.radial_menu_controller.radial_menu
	var item: RadialMenu.RadialMenuItem = null
	for it in menu._items:
		if (it as RadialMenu.RadialMenuItem).id == "solo_pass":
			item = it
	assert_object(item).override_failure_message("the host's wheel offers no Pass on the guest's Delayed Action unit").is_not_null()
	if item == null:
		menu.close()
		return
	await _click_radial_item(host, "solo_pass")
	assert_bool(SoloController.delayed_action_used_this_round(carrier, 1)) \
		.override_failure_message("the host passed the guest's Delayed Action unit").is_false()
	assert_bool(SoloController.delayed_action_used_this_round(b["units"]["Captain"], 1)) \
		.override_failure_message("the guest's table received a pass for its unit").is_false()
	var host_text := _log_text(host)
	assert_str(host_text).override_failure_message("the host logged a pass for the guest's unit:\n%s" % host_text) \
		.not_contains("passes the turn")
	assert_int(_rpc_frames(a, "sync_turn_state").size()) \
		.override_failure_message("the refused pass broadcast a turn change: %s" % [_rpc_frames(a, "sync_turn_state")]).is_zero()
	assert_bool(item.enabled).override_failure_message("the wheel's Pass on the guest's unit is still enabled").is_false()
	assert_str(item.tooltip).override_failure_message("the greyed Pass does not name the other player: %s" % item.tooltip) \
		.is_equal("Captain belongs to the other player")
	menu.close()
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()


func _toggle_entry(main: Node) -> RadialMenu.RadialMenuItem:
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	for it in menu._items:
		if (it as RadialMenu.RadialMenuItem).id == "toggle_activate":
			return it as RadialMenu.RadialMenuItem
	var tier: Variant = menu.get("_tier")
	for it in (tier if tier != null else []):
		if (it as RadialMenu.RadialMenuItem).id == "toggle_activate":
			return it as RadialMenu.RadialMenuItem
	return null


func test_a_guest_takes_back_the_hosts_spent_mark_and_both_tables_clear(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	for t in [a, b]:
		var main: Node = t["main"]
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		main._solo_ai_busy = true
		main._solo_batch = true
		main._solo_pending_replies = 0
		for name in ["Bearer", "Veteran", "Warrior", "Elite"]:
			t["units"][name].is_activated = true
		t["units"]["Captain"].is_activated = false
		SoloHarness.turn_token(main, 2)
	var host: Node = a["main"]
	var guest: Node = b["main"]
	var on_host: GameUnit = a["units"]["Veteran"]
	var on_guest: GameUnit = b["units"]["Veteran"]
	a["fake"].sent.clear()
	b["fake"].sent.clear()
	await _open_radial_for(guest, on_guest)
	var item := _toggle_entry(guest)
	assert_object(item).override_failure_message("the guest's wheel offers no Activated entry on the host's spent unit").is_not_null()
	if item == null:
		guest.radial_menu_controller.radial_menu.close()
		_close_tables()
		return
	assert_bool(item.enabled).override_failure_message("the guest may not take back the host's spent mark").is_true()
	await _click_radial_item(guest, "toggle_activate")
	assert_bool(on_guest.is_activated).override_failure_message("the guest's own table kept the host unit marked").is_false()
	var frames := _rpc_frames(b, "sync_unit_activation")
	assert_int(frames.size()).override_failure_message("taking the mark back sent no activation frame: %s" % [frames]).is_equal(1)
	if frames.is_empty():
		_close_tables()
		return
	var wire: Dictionary = (frames.front() as Dictionary)["p"] as Dictionary
	a["fake"]._deliver(42, {"t": "rpc", "p": wire})
	await E2EBoot.settle(get_tree())
	assert_bool(on_host.is_activated).override_failure_message("the host dropped the guest's take-back and kept its own unit spent").is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(host)).override_failure_message("taking the mark back passed the host's turn").is_equal(2)
	assert_int(RoundHarness.hotseat_side_on_turn(guest)).override_failure_message("taking the mark back passed the guest's turn").is_equal(2)
	assert_int(_rpc_frames(b, "sync_turn_state").size()).override_failure_message("taking the mark back broadcast a turn change").is_zero()
	assert_int(_rpc_frames(a, "sync_turn_state").size()).override_failure_message("taking the mark back echoed a turn change").is_zero()
	b["fake"].sent.clear()
	await _open_radial_for(guest, on_guest)
	var again := _toggle_entry(guest)
	assert_object(again).is_not_null()
	if again != null:
		assert_bool(again.enabled).override_failure_message("setting the host's mark again was not refused").is_false()
		assert_str(again.tooltip).is_equal("Veteran belongs to the other player")
	guest.radial_menu_controller.radial_menu.close()
	await guest.radial_menu_controller.card_start_activation(on_guest)
	assert_bool(on_guest.is_activated).override_failure_message("the guest set the host's mark again").is_false()
	assert_bool(on_host.is_activated).override_failure_message("the host learned a refused mark").is_false()
	assert_int(_rpc_frames(b, "sync_unit_activation").size()).override_failure_message("the refused mark sent an activation frame").is_zero()
	a["main"]._solo_ai_busy = false
	b["main"]._solo_ai_busy = false
	await E2EBoot.settle(get_tree())
	_close_tables()
