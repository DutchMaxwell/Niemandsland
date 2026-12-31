extends GdUnitTestSuite
## Online co-op against the computer: two humans (slots 1 and 2) and NACHTMAHR (slot 3).
## The aura_ready / aura_picks frames must reach the aura panel even though the AI seat makes
## _online_turn_room() false, and a frame that arrives before the panel is open must open it.
## The same frame-first case must hold in a plain two-human room. Both tables reveal the same picks.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const RulesRoomFacade := preload("res://test/support/rules_room_facade.gd")
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gff",
	"faction_folder": "dwarf_guilds", "rules": []}
const RULE := "Infiltrate Aura"

const RECEIVE_DOORS := [["remote_activation_updated", "_on_remote_activation_updated"],
	["turn_state_received", "_on_turn_state_received"], ["command_received", "_on_network_command"],
	["remote_wounds_updated", "_on_remote_wounds_updated"], ["remote_round_advanced", "_on_remote_round_advanced"],
	["player_disconnected", "_on_player_left"]]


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
	func deliver(from_peer: int, type: String, payload: Variant) -> void:
		_on_raw_command(from_peer, MPCommand.encode(type, 1, payload))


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


func _boot_table(slot: int, host: bool, ai_seat := true) -> Dictionary:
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
	if ai_seat:
		SoloHarness.start(main, [3], slot)
	else:
		main.solo_ai_slots = {}
		main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var table := {"runner": runner, "main": main, "fake": fake, "real_net": real_net, "units": {}}
	_tables.append(table)
	return table


func _add_units(t: Dictionary, ai_seat := true, p2_aura := true, p1_aura := true) -> void:
	var main: Node = t["main"]
	AiActRecorder.rules_epoch = 197
	main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL if ai_seat else RulesAutomation.Level.AUTOMATIC
	var rows := [
		["Bearer", 1, [RULE] if p1_aura else [], 50, 0.0],
		["Veteran", 1, [], 60, 4.0],
		["Warrior", 1, [], 35, 8.0],
		["Elite", 1, [], 60, 12.0],
		["Captain", 2, [RULE] if p2_aura else [], 45, 16.0],
		["Foe", 2, [], 90, 20.0],
		["Raider", 2, [], 55, 24.0],
		["AI Bearer", 3, [RULE], 50, 28.0],
		["Drone", 3, [], 40, 32.0],
		["Brute", 3, [], 70, 36.0],
	]
	for row in rows:
		if not ai_seat and row[1] == 3:
			continue
		var u: GameUnit = ParityTable._make_unit(main, SIDE.merged({"player": row[1], "name": row[0],
			"x_in": row[4], "rules": row[2]}, true), RIFLE)
		u.unit_properties["cost"] = row[3]
		t["units"][row[0]] = u


func _panel(t: Dictionary) -> Node:
	return t["main"].get_node_or_null("AuraPickPanel")


func _pick(t: Dictionary, unit_name: String) -> void:
	var panel := _panel(t)
	for row in panel.get_node("%Rows").get_children():
		if row.get_meta("unit_id", "") == t["units"][unit_name].unit_id:
			row.pressed.emit()
			return
	fail("no row for %s" % unit_name)


func _press(t: Dictionary, button: String) -> void:
	var b: Button = _panel(t).get_node("%" + button)
	b.pressed.emit()


func _army_state(t: Dictionary) -> Dictionary:
	var out := {}
	for key in t["units"]:
		var u: GameUnit = t["units"][key]
		out[key] = {
			"aura_picks": (u.unit_properties.get("aura_picks", {}) as Dictionary).duplicate(true),
			"aura_picks_fixed": (u.unit_properties.get("aura_picks_fixed", []) as Array).duplicate(),
			"special_rules": (u.unit_properties.get("special_rules", []) as Array).duplicate(),
		}
	return out


func _exchange_aura(a: Dictionary, b: Dictionary) -> void:
	var next_a := 0
	var next_b := 0
	for _round in 8:
		var moved := false
		var sent_a: Array = a["fake"].sent
		while next_a < sent_a.size():
			var f: Dictionary = sent_a[next_a]
			next_a += 1
			if str(f["t"]) in ["aura_ready", "aura_picks"]:
				b["fake"].deliver(1, str(f["t"]), f["p"])
				moved = true
		var sent_b: Array = b["fake"].sent
		while next_b < sent_b.size():
			var f: Dictionary = sent_b[next_b]
			next_b += 1
			if str(f["t"]) in ["aura_ready", "aura_picks"]:
				a["fake"].deliver(42, str(f["t"]), f["p"])
				moved = true
		await get_tree().process_frame
		if not moved:
			return


func _deliver_aura(from_t: Dictionary, to_t: Dictionary, from_peer: int) -> void:
	for f in from_t["fake"].sent:
		if str(f["t"]) in ["aura_ready", "aura_picks"]:
			to_t["fake"].deliver(from_peer, str(f["t"]), f["p"])


func _assert_pick(t: Dictionary, bearer: String, target: String) -> void:
	var picks: Array = (t["units"][bearer].unit_properties.get("aura_picks", {}) as Dictionary).get(RULE, [])
	assert_array(picks).is_equal([t["units"][target].unit_id])


## A third player joins without agreeing: the room falls to Manual with the cards already open on
## both tables. The cards stay open and both players finish the draft, reveal, and land the same
## grants; the start gate still names the open card in Manual and ends after both Continue.
func test_third_player_keeps_the_open_cards_and_both_reveal_in_manual(timeout := 120000) -> void:
	var a := await _boot_table(1, true, false)
	var b := await _boot_table(2, false, false)
	_add_units(a, false)
	_add_units(b, false)
	SoloHarness.aura_picks_before_deployment(a["main"])
	SoloHarness.aura_picks_before_deployment(b["main"])
	var card_a := _panel(a)
	var card_b := _panel(b)
	assert_object(card_a).override_failure_message("A has no aura panel").is_not_null()
	assert_object(card_b).override_failure_message("B has no aura panel").is_not_null()
	var host_net: FakeNet = a["fake"]
	host_net.connected_peers = [42, 43]
	host_net.validated_peers = {42: true, 43: true}
	host_net.peer_to_slot = {1: 1, 42: 2, 43: 3}
	host_net.slot_to_peer = {1: 1, 2: 42, 3: 43}
	host_net.token_to_slot = {"tok-1": 1, "tok-2": 2, "tok-3": 3}
	RulesRoomFacade.open(a["main"], true, ["tok-2"])
	RulesRoomFacade.settle(a["main"], "Rules automation: Manual (P3 joined)")
	assert_int(a["main"].opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_object(_panel(a)).override_failure_message("the host closes its card in Manual").is_same(card_a)
	RulesRoomFacade.receive_state(b["main"], RulesAutomation.Level.MANUAL, [1, 2],
		"Rules automation: Manual (P3 joined)", 1)
	assert_int(b["main"].opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_object(_panel(b)).override_failure_message("the guest closes its card in Manual").is_same(card_b)

	var gate := RollOffFacade.new(a["main"])
	assert_bool(gate.start_gate_refuses()).override_failure_message(
		"the start gate admits a start with an open card in Manual").is_true()
	assert_str(gate.toast_text()).contains("Finish aura picks before starting the game.")
	_pick(a, "Veteran")
	_press(a, "Confirm")
	_pick(b, "Foe")
	_press(b, "Confirm")
	await _exchange_aura(a, b)
	assert_bool(bool(_panel(a).get("_revealed"))).override_failure_message(
		"A never revealed in Manual").is_true()
	assert_bool(bool(_panel(b).get("_revealed"))).override_failure_message(
		"B never revealed in Manual").is_true()
	assert_bool(_army_state(a) == _army_state(b)).override_failure_message(
		"the two tables did not land the same aura picks in Manual").is_true()
	for t in [a, b]:
		_assert_pick(t, "Bearer", "Veteran")
		_assert_pick(t, "Captain", "Foe")
	_press(a, "Continue")
	_press(b, "Continue")
	assert_object(_panel(a)).override_failure_message("A's card stays after both confirmed").is_null()
	assert_object(_panel(b)).override_failure_message("B's card stays after both confirmed").is_null()
	assert_bool(gate.start_gate_refuses()).override_failure_message(
		"the start gate still refuses after both confirmed and closed").is_false()
	await E2EBoot.settle(get_tree())
	_close_tables()


func _third_player_joins(a: Dictionary, b: Dictionary) -> void:
	var host_net: FakeNet = a["fake"]
	host_net.connected_peers = [42, 43]
	host_net.validated_peers = {42: true, 43: true}
	host_net.peer_to_slot = {1: 1, 42: 2, 43: 3}
	host_net.slot_to_peer = {1: 1, 2: 42, 3: 43}
	host_net.token_to_slot = {"tok-1": 1, "tok-2": 2, "tok-3": 3}
	RulesRoomFacade.open(a["main"], true, ["tok-2"])
	RulesRoomFacade.settle(a["main"], "Rules automation: Manual (P3 joined)")
	RulesRoomFacade.receive_state(b["main"], RulesAutomation.Level.MANUAL, [1, 2],
		"Rules automation: Manual (P3 joined)", 1)


## A one-sided opening: only P1's card stands before P3 joins and the room falls to Manual.
## P1's ready frame opens P2's card in Manual; both finish and land the same grants.
func test_one_sided_manual_card_opens_on_the_partners_ready_frame(timeout := 120000) -> void:
	var a := await _boot_table(1, true, false)
	var b := await _boot_table(2, false, false)
	_add_units(a, false)
	_add_units(b, false)
	SoloHarness.aura_picks_before_deployment(a["main"])
	assert_object(_panel(a)).override_failure_message("A has no aura panel").is_not_null()
	assert_object(_panel(b)).override_failure_message("B opened a card before any frame arrived").is_null()
	_third_player_joins(a, b)
	assert_int(a["main"].opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_int(b["main"].opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_object(_panel(b)).override_failure_message("Manual opened B's card by itself").is_null()
	SoloHarness.aura_picks_before_deployment(b["main"])
	assert_object(_panel(b)).override_failure_message("Manual opened B's card on its own Ready press").is_null()
	_pick(a, "Veteran")
	_press(a, "Confirm")
	assert_object(_panel(b)).override_failure_message("B opened a card before P1's frame arrived").is_null()
	_deliver_aura(a, b, 1)
	await get_tree().process_frame
	assert_object(_panel(b)).override_failure_message(
		"B did not open its card on P1's ready frame in Manual").is_not_null()
	if _panel(b) == null:
		await E2EBoot.settle(get_tree())
		_close_tables()
		return
	a["fake"].sent.clear()
	_pick(b, "Foe")
	_press(b, "Confirm")
	await _exchange_aura(a, b)
	assert_bool(bool(_panel(a).get("_revealed"))).override_failure_message("A never revealed in Manual").is_true()
	assert_bool(bool(_panel(b).get("_revealed"))).override_failure_message("B never revealed in Manual").is_true()
	assert_bool(_army_state(a) == _army_state(b)).override_failure_message(
		"the two tables did not land the same aura picks in Manual").is_true()
	for t in [a, b]:
		_assert_pick(t, "Bearer", "Veteran")
		_assert_pick(t, "Captain", "Foe")
	await E2EBoot.settle(get_tree())
	_close_tables()


## A guest without a choice still gets the opened card from the partner's frame in Manual and
## reveals the partner's picks without any confirmation of its own.
func test_one_sided_manual_card_opens_for_a_guest_without_a_choice(timeout := 120000) -> void:
	var a := await _boot_table(1, true, false)
	var b := await _boot_table(2, false, false)
	_add_units(a, false, false)
	_add_units(b, false, false)
	SoloHarness.aura_picks_before_deployment(a["main"])
	assert_object(_panel(b)).override_failure_message("B opened a card before any frame arrived").is_null()
	_third_player_joins(a, b)
	assert_object(_panel(b)).override_failure_message("Manual opened B's card by itself").is_null()
	_pick(a, "Veteran")
	_press(a, "Confirm")
	_deliver_aura(a, b, 1)
	await get_tree().process_frame
	assert_object(_panel(b)).override_failure_message(
		"B's card did not open on the host's frames in Manual").is_not_null()
	if _panel(b) == null:
		await E2EBoot.settle(get_tree())
		_close_tables()
		return
	assert_bool(bool(_panel(b).get("_revealed"))).override_failure_message(
		"B did not reveal the partner's picks without a choice").is_true()
	assert_bool(_army_state(a) == _army_state(b)).override_failure_message(
		"the two tables did not land the same aura picks in Manual").is_true()
	for t in [a, b]:
		_assert_pick(t, "Bearer", "Veteran")
	await E2EBoot.settle(get_tree())
	_close_tables()


## The player without a choice opens a card first and must tell the partner. The partner's card
## opens in Manual, both reveal the same grants, and the cards close before the Ready vote counts.
func _no_choice_opens_first(host_without_choice: bool) -> void:
	var a := await _boot_table(1, true, false)
	var b := await _boot_table(2, false, false)
	_add_units(a, false, host_without_choice, not host_without_choice)
	_add_units(b, false, host_without_choice, not host_without_choice)
	var opener := a if host_without_choice else b
	var picker := b if host_without_choice else a
	var opener_peer := 1 if host_without_choice else 42
	var picker_peer := 42 if host_without_choice else 1
	assert_object(_panel(opener)).override_failure_message("the no-choice opener has no card").is_null()
	RollOffFacade.new(opener["main"]).press_start_game()
	assert_object(_panel(opener)).override_failure_message(
		"Ready did not open the no-choice card").is_not_null()
	var opener_frames: Array = opener["fake"].sent.filter(
		func(f: Dictionary) -> bool: return str(f["t"]) in ["aura_ready", "aura_picks"])
	assert_array(opener_frames).override_failure_message(
		"the no-choice opener told the partner nothing").has_size(1)
	assert_str(str(opener_frames[0]["t"]) if not opener_frames.is_empty() else "").is_equal("aura_ready")
	_third_player_joins(a, b)
	assert_int(a["main"].opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_int(b["main"].opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_object(_panel(picker)).override_failure_message(
		"the partner's card opened before the no-choice frame arrived").is_null()
	_deliver_aura(opener, picker, opener_peer)
	await get_tree().process_frame
	assert_object(_panel(picker)).override_failure_message(
		"the no-choice opener's frame did not open the partner's card in Manual").is_not_null()
	if _panel(picker) == null:
		await E2EBoot.settle(get_tree())
		_close_tables()
		return
	RollOffFacade.new(picker["main"]).press_start_game()
	_pick(picker, "Foe" if host_without_choice else "Veteran")
	_press(picker, "Confirm")
	_deliver_aura(picker, opener, picker_peer)
	await get_tree().process_frame
	for t in [a, b]:
		assert_bool(bool(_panel(t).get("_revealed"))).override_failure_message(
			"a table did not reveal after the no-choice opener's partner confirmed").is_true()
	assert_bool(_army_state(a) == _army_state(b)).override_failure_message(
		"the two tables did not land the same aura picks").is_true()
	var bearer := "Captain" if host_without_choice else "Bearer"
	var target := "Foe" if host_without_choice else "Veteran"
	for t in [a, b]:
		_assert_pick(t, bearer, target)
	_press(a, "Continue")
	_press(b, "Continue")
	assert_object(_panel(a)).override_failure_message("A's card stayed after Continue").is_null()
	assert_object(_panel(b)).override_failure_message("B's card stayed after Continue").is_null()
	assert_bool(RollOffFacade.new(a["main"]).start_gate_refuses()).override_failure_message(
		"the host start gate still refuses after the cards closed").is_false()
	assert_bool(RollOffFacade.new(b["main"]).start_gate_refuses()).override_failure_message(
		"the guest start gate still refuses after the cards closed").is_false()
	RollOffFacade.new(a["main"]).press_start_game()
	RollOffFacade.new(b["main"]).press_start_game()
	assert_bool(a["main"].network_manager.is_local_ready()).override_failure_message(
		"the host could not press Ready after the cards closed").is_true()
	assert_bool(b["main"].network_manager.is_local_ready()).override_failure_message(
		"the guest could not press Ready after the cards closed").is_true()
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_no_choice_guest_opens_first_and_the_host_follows_in_manual(timeout := 120000) -> void:
	await _no_choice_opens_first(false)


func test_no_choice_host_opens_first_and_the_guest_follows_in_manual(timeout := 120000) -> void:
	await _no_choice_opens_first(true)


## Both cards are open under Automatic, P3 joins to Manual, P1 confirms, then P2 reconnects
## before the grace period ends. The host's repeated ready frame opens P2's card again in Manual.
func test_reconnect_in_manual_opens_the_guest_card_again_and_both_reveal(timeout := 120000) -> void:
	var a := await _boot_table(1, true, false)
	var b := await _boot_table(2, false, false)
	_add_units(a, false)
	_add_units(b, false)
	SoloHarness.aura_picks_before_deployment(a["main"])
	SoloHarness.aura_picks_before_deployment(b["main"])
	var host_card := _panel(a)
	var guest_card := _panel(b)
	assert_object(host_card).override_failure_message("A has no aura panel").is_not_null()
	assert_object(guest_card).override_failure_message("B has no aura panel").is_not_null()
	_third_player_joins(a, b)
	assert_int(a["main"].opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_int(b["main"].opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_object(_panel(a)).override_failure_message("A closed its open card in Manual").is_same(host_card)
	assert_object(_panel(b)).override_failure_message("B closed its open card in Manual").is_same(guest_card)
	_pick(a, "Veteran")
	_press(a, "Confirm")
	_deliver_aura(a, b, 1)
	await get_tree().process_frame
	var host_net: FakeNet = a["fake"]
	host_net.peer_to_slot.erase(42)
	host_net.seats_away[2] = Time.get_ticks_msec()
	assert_bool(bool(_panel(a).get("_revealed"))).override_failure_message(
		"A revealed while the guest was still within the grace period").is_false()
	RollOffFacade.new(b["main"]).close_aura_picks()
	await E2EBoot.settle(get_tree())
	assert_object(_panel(a)).override_failure_message("A lost its open card while waiting").is_same(host_card)
	assert_object(_panel(b)).override_failure_message("B's restored card did not close").is_null()
	host_net.peer_to_slot[42] = 2
	var attempt := host_net.table_number.sent_to([42])
	a["main"].aura_attempt = attempt
	b["main"].aura_attempt = attempt
	a["fake"].sent.clear()
	RollOffFacade.new(a["main"]).deliver("table_stands", {"attempt": attempt}, 42)
	await get_tree().process_frame
	assert_object(_panel(b)).override_failure_message(
		"B's card opened before the host's repeated frame arrived").is_null()
	_deliver_aura(a, b, 1)
	await get_tree().process_frame
	assert_object(_panel(b)).override_failure_message(
		"B's card did not open on the host's repeated ready frame in Manual").is_not_null()
	if _panel(b) == null:
		await E2EBoot.settle(get_tree())
		_close_tables()
		return
	_pick(b, "Foe")
	_press(b, "Confirm")
	await _exchange_aura(a, b)
	assert_bool(bool(_panel(a).get("_revealed"))).override_failure_message("A never revealed after the reconnect").is_true()
	assert_bool(bool(_panel(b).get("_revealed"))).override_failure_message("B never revealed after the reconnect").is_true()
	assert_bool(_army_state(a) == _army_state(b)).override_failure_message(
		"the two tables did not land the same aura picks after the reconnect").is_true()
	for t in [a, b]:
		_assert_pick(t, "Bearer", "Veteran")
		_assert_pick(t, "Captain", "Foe")
	await E2EBoot.settle(get_tree())
	_close_tables()


## Control: in Manual no table opens an aura card on its own; only a partner's frame may.
func test_manual_does_not_open_an_aura_card_by_itself(timeout := 120000) -> void:
	var a := await _boot_table(1, true, false)
	var b := await _boot_table(2, false, false)
	_add_units(a, false)
	_add_units(b, false)
	for t in [a, b]:
		t["main"].opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
		SoloHarness.aura_picks_before_deployment(t["main"])
		assert_object(_panel(t)).override_failure_message("Manual opened a card by itself").is_null()
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_third_human_seat_in_a_people_only_room_is_a_watcher_without_aura_card(timeout := 120000) -> void:
	var c := await _boot_table(3, false, false)
	c["fake"].my_peer = 43
	c["fake"].peer_to_slot = {1: 1, 42: 2, 43: 3}
	c["fake"].slot_to_peer = {1: 1, 2: 42, 3: 43}
	_add_units(c, false)
	SoloHarness.aura_picks_before_deployment(c["main"])
	assert_object(_panel(c)).override_failure_message(
		"seat 3 at a people-only table opened a private aura card").is_null()
	for key in ["Bearer", "Captain"]:
		assert_array(c["units"][key].unit_properties.get("aura_picks_fixed", [])).override_failure_message(
			"the watcher seat fixed aura picks locally").is_empty()
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_coop_aura_frames_reach_the_open_panels_and_both_armies_match(timeout := 120000) -> void:
	var a := await _boot_table(1, true)
	var b := await _boot_table(2, false)
	_add_units(a)
	_add_units(b)
	SoloHarness.aura_picks_before_deployment(a["main"])
	SoloHarness.aura_picks_before_deployment(b["main"])
	assert_object(_panel(a)).override_failure_message("A has no aura panel").is_not_null()
	assert_object(_panel(b)).override_failure_message("B has no aura panel").is_not_null()
	assert_bool(a["main"]._online_turn_room()).override_failure_message(
		"fixture: the AI seat must make _online_turn_room() false").is_false()
	_pick(a, "Veteran")
	_press(a, "Confirm")
	_pick(b, "Foe")
	_press(b, "Confirm")
	await get_tree().process_frame
	assert_bool(bool(_panel(a).get("_revealed"))).override_failure_message("A revealed before the other seat answered").is_false()
	assert_bool(bool(_panel(b).get("_revealed"))).override_failure_message("B revealed before the other seat answered").is_false()
	await _exchange_aura(a, b)
	assert_bool(bool(_panel(a).get("_revealed"))).override_failure_message(
		"A never revealed: the aura frames did not reach the open panel").is_true()
	assert_bool(bool(_panel(b).get("_revealed"))).override_failure_message(
		"B never revealed: the aura frames did not reach the open panel").is_true()
	assert_bool(_army_state(a) == _army_state(b)).override_failure_message(
		"the two tables did not land the same aura picks").is_true()
	for t in [a, b]:
		_assert_pick(t, "Bearer", "Veteran")
		_assert_pick(t, "Captain", "Foe")
	await E2EBoot.settle(get_tree())
	_close_tables()


func _assert_frame_first_opens_the_panel(ai_seat: bool) -> void:
	var a := await _boot_table(1, true, ai_seat)
	var b := await _boot_table(2, false, ai_seat)
	_add_units(a, ai_seat)
	_add_units(b, ai_seat)
	SoloHarness.aura_picks_before_deployment(a["main"])
	assert_object(_panel(a)).override_failure_message("A has no aura panel").is_not_null()
	assert_object(_panel(b)).override_failure_message("B opened the panel before any frame arrived").is_null()
	_pick(a, "Veteran")
	_press(a, "Confirm")
	_deliver_aura(a, b, 1)
	await get_tree().process_frame
	assert_object(_panel(b)).override_failure_message(
		"B did not open the aura panel when the frame arrived first").is_not_null()
	if _panel(b) == null:
		await E2EBoot.settle(get_tree())
		_close_tables()
		return
	_pick(b, "Foe")
	_press(b, "Confirm")
	await _exchange_aura(a, b)
	assert_bool(bool(_panel(a).get("_revealed"))).override_failure_message("A never revealed").is_true()
	assert_bool(bool(_panel(b).get("_revealed"))).override_failure_message("B never revealed").is_true()
	assert_bool(_army_state(a) == _army_state(b)).override_failure_message(
		"the two tables did not land the same aura picks").is_true()
	for t in [a, b]:
		_assert_pick(t, "Bearer", "Veteran")
		_assert_pick(t, "Captain", "Foe")
	await E2EBoot.settle(get_tree())
	_close_tables()


func test_coop_frame_first_opens_the_panel_and_reveals(timeout := 120000) -> void:
	await _assert_frame_first_opens_the_panel(true)


func test_two_human_room_frame_first_opens_the_panel_and_reveals(timeout := 120000) -> void:
	await _assert_frame_first_opens_the_panel(false)


func test_third_person_in_a_people_only_room_receives_the_chosen_aura_grants(timeout := 120000) -> void:
	var a := await _boot_table(1, true, false)
	var b := await _boot_table(2, false, false)
	var c := await _boot_table(3, false, false)
	var host_net: FakeNet = a["fake"]
	host_net.connected_peers = [42, 43]
	host_net.validated_peers = {42: true, 43: true}
	host_net.peer_to_slot = {1: 1, 42: 2, 43: 3}
	host_net.slot_to_peer = {1: 1, 2: 42, 3: 43}
	host_net.token_to_slot = {"tok-1": 1, "tok-2": 2, "tok-3": 3}
	c["fake"].my_peer = 43
	c["fake"].peer_to_slot = {1: 1, 42: 2, 43: 3}
	c["fake"].slot_to_peer = {1: 1, 2: 42, 3: 43}
	for t in [a, b, c]:
		_add_units(t, false)
	SoloHarness.aura_picks_before_deployment(a["main"])
	SoloHarness.aura_picks_before_deployment(b["main"])
	SoloHarness.aura_picks_before_deployment(c["main"])
	assert_object(_panel(c)).override_failure_message(
		"the third person opened a private aura card").is_null()
	_pick(a, "Elite")
	_press(a, "Confirm")
	_pick(b, "Raider")
	_press(b, "Confirm")
	await _exchange_aura(a, b)
	for t in [a, b]:
		assert_bool(bool(_panel(t).get("_revealed"))).override_failure_message(
			"a player did not reveal after both confirmed").is_true()
	assert_bool(_army_state(a) == _army_state(b)).override_failure_message(
		"the two players did not land the same aura picks").is_true()
	for f in a["fake"].sent:
		if str(f["t"]) != "rpc":
			c["fake"].deliver(1, str(f["t"]), f["p"])
	await get_tree().process_frame
	assert_bool(_army_state(c) == _army_state(a)).override_failure_message(
		"the third person missed the chosen aura grants and picks").is_true()
	for t in [a, c]:
		_assert_pick(t, "Bearer", "Elite")
		_assert_pick(t, "Captain", "Raider")
	await E2EBoot.settle(get_tree())
	_close_tables()
