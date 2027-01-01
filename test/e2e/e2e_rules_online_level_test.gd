extends GdUnitTestSuite
## Online rules are one host-owned standing wish: a guest only sends a wish, the host decides and
## sends the whole room state. Nothing is applied at a guest before the host's state says so.

const MANUAL := RulesAutomation.Level.MANUAL
const AUTOMATIC := RulesAutomation.Level.AUTOMATIC
const GUEST := 2
const RulesStateFrame := preload("res://test/support/rules_state_frame.gd")

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _host(level := MANUAL) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = true
	_t.net.my_slot = 1
	_t.net.peer_to_slot = {1: 1, GUEST: 2}
	_t.net.slot_to_peer = {1: 1, 2: GUEST}
	_t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_t.net.validated_peers[GUEST] = true
	_t.net.human_slots = [GUEST]
	_t.net.connected_peers.assign([GUEST])
	_t.main.opr_army_manager.rules_automation = level
	_t.main._rules_room.open_room("tok-1", level == AUTOMATIC)
	_t.main._rules_start_asked = true


func _guest(level := MANUAL) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.peer_to_slot = {1: 1, GUEST: 2}
	_t.net.slot_to_peer = {1: 1, 2: GUEST}
	_t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_t.net.human_slots = [GUEST]
	_t.net.connected_peers.assign([1])
	_t.main.opr_army_manager.rules_automation = level
	_t.main._rules_start_asked = true
	_t.net.command_received.emit("rules_state", _state(level), 1)


func _state(level: int, wants: Array = [], line := "", line_number := 0) -> Dictionary:
	return {"level": level, "wants": wants, "line": line, "line_number": line_number}


func _wire(type: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f.get("t", "")) == type)


func _lines(part: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(part)).size()


func _cards() -> Array:
	return _t.main.get_children().filter(func(n: Node) -> bool:
		var card := n as PromptCard
		return card != null and card.title == "Turn on automatic rules?" \
			and not n.is_queued_for_deletion())


func _wait_cards(count: int) -> void:
	var until := Time.get_ticks_msec() + 5000
	while _cards().size() != count and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _t.runner.simulate_frames(2)


func test_guest_manual_is_only_a_wish_until_the_host_answers() -> void:
	await _guest(AUTOMATIC)
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message(
		"the guest applied Manual itself").is_equal(AUTOMATIC)
	var wishes := _wire("rules_wish")
	assert_int(wishes.size()).is_equal(1)
	assert_dict(wishes[0]["p"]).is_equal({"on": false})
	assert_int(int(wishes[0]["to"])).is_equal(1)
	_t.net.command_received.emit("rules_state",
		_state(MANUAL, [], "Rules automation: Manual (changed by P2)", 1), 1)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_int(_lines("Manual (changed by P2)")).is_equal(1)
	_t.net.command_received.emit("rules_state", _state(MANUAL), 1)
	await _t.runner.simulate_frames(2)
	assert_int(_lines("Manual (changed by P2)")).is_equal(1)


func test_a_wish_lost_with_the_link_is_pressed_again() -> void:
	await _guest(AUTOMATIC)
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
	assert_int(_wire("rules_wish").size()).is_equal(1)
	_t.net.wire.clear()
	_t.net.command_received.emit("rules_state", _state(AUTOMATIC, [1, 2]), 1)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
	assert_int(_wire("rules_wish").size()).is_equal(1)
	_t.net.command_received.emit("rules_state",
		_state(MANUAL, [], "Rules automation: Manual (changed by P2)", 1), 1)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)


## The guest's own link breaks, the host breaks while it is away, and the guest returns to the
## preserved room. The poll stops right after room_joined, before the heartbeat reply can infer
## the missing host:
## the guest has not heard the host on this link, so the switch stays closed and no wish goes out;
## the host's state later opens it and the wish reaches the host.
func test_a_guest_back_before_the_host_is_confirmed_stays_closed_until_a_state_arrives() -> void:
	var state: Dictionary = await RulesStateFrame.record_host_state(self, AUTOMATIC, [1, 2])
	await _guest(AUTOMATIC)
	_t.main._add_rules_toggle()
	RulesStateFrame.deliver(_t.net, state)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.disabled).is_false()
	_t.main._on_relay_connection_lost()
	_t.main.internet_lobby.room_code = "ROOM-ONE"
	_t.main.internet_lobby.internet_connected.emit(GUEST)
	_t.net.is_host = false
	_t.net.wire.clear()
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.disabled).override_failure_message(
		"the switch opened before the host was heard on this link").is_true()
	assert_bool(_t.main.set_rules_automation(MANUAL, "P2")).override_failure_message(
		"a wish went to a host not heard yet").is_false()
	assert_array(_wire("rules_wish")).is_empty()
	RulesStateFrame.deliver(_t.net, state)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.disabled).override_failure_message(
		"the switch stayed closed after the host's state arrived").is_false()
	_t.net.wire.clear()
	assert_bool(_t.main.set_rules_automation(MANUAL, "P2")).is_true()
	var wishes := _wire("rules_wish")
	assert_int(wishes.size()).is_equal(1)
	assert_dict(wishes[0]["p"]).is_equal({"on": false})
	assert_int(int(wishes[0]["to"])).is_equal(1)


func test_a_guest_wish_frame_changes_the_hosts_yes_list() -> void:
	await _guest(MANUAL)
	assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P2")).is_true()
	var wishes := _wire("rules_wish")
	assert_int(wishes.size()).is_equal(1)
	var wish: Dictionary = wishes[0].duplicate(true)
	_t.teardown()
	_t = null
	await _host(MANUAL)
	assert_dict(_t.main._rules_room.yes).is_empty()
	_t.net.wire.clear()
	_t.net._on_raw_command(GUEST, MPCommand.encode("rules_wish", 1, wish["p"], wish.get("n", [])))
	await _t.runner.simulate_frames(2)
	assert_dict(_t.main._rules_room.yes).is_equal({"tok-2": true})
	assert_bool(_t.main._rules_room.wants("tok-2")).is_true()
	var states := _wire("rules_state")
	assert_int(states.size()).is_equal(1)
	assert_array(states[0]["p"]["wants"]).is_equal([2])
	assert_int(int(states[0]["p"]["level"])).is_equal(MANUAL)


func test_host_manual_empties_the_yes_and_sends_one_state() -> void:
	await _host(AUTOMATIC)
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	_t.net.command_received.emit("rules_wish", {"on": false}, GUEST)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_dict(_t.main._rules_room.yes).is_empty()
	var states := _wire("rules_state")
	assert_int(states.size()).is_equal(1)
	var p: Dictionary = states[0]["p"]
	assert_int(int(p["level"])).is_equal(MANUAL)
	assert_array(p["wants"]).is_empty()
	assert_str(str(p["line"])).contains("Manual (changed by P2)")
	assert_int(_lines("Manual (changed by P2)")).is_equal(1)


func test_host_automatic_adds_only_the_host_and_the_guest_yes_agrees() -> void:
	await _host(MANUAL)
	assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).is_true()
	var states := _wire("rules_state")
	assert_int(states.size()).is_equal(1)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_array(states[0]["p"]["wants"]).is_equal([1])
	_t.net.command_received.emit("rules_wish", {"on": true}, GUEST)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	states = _wire("rules_state")
	assert_int(states.size()).is_equal(2)
	var done: Dictionary = states[1]["p"]
	assert_int(int(done["level"])).is_equal(AUTOMATIC)
	assert_array(done["wants"]).is_equal([1, 2])
	assert_str(str(done["line"])).is_equal("Rules automation: Automatic (agreed by P1 and P2)")
	assert_int(_lines("Automatic (agreed by P1 and P2)")).is_equal(1)


func test_a_host_alone_who_wants_it_plays_automatic() -> void:
	await _host(MANUAL)
	_t.net.connected_peers.clear()
	_t.main._rules_room.open_room("tok-1", false)
	assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).is_true()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_str(str(_wire("rules_state").back()["p"]["line"])).is_equal(
		"Rules automation: Automatic (agreed by P1)")


func test_guest_card_follows_wants_and_each_answer_is_only_a_wish() -> void:
	await _guest(MANUAL)
	_t.net.command_received.emit("rules_state", _state(MANUAL, [1]), 1)
	await _wait_cards(1)
	assert_int(_cards().size()).is_equal(1)
	_t.net.wire.clear()
	(_cards()[0] as PromptCard).ok_button.pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_array(_wire("rules_wish").map(
		func(f: Dictionary) -> Dictionary: return f["p"])).is_equal([{"on": true}])
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	_t.net.command_received.emit("rules_state", _state(MANUAL, [1]), 1)
	await _wait_cards(1)
	_t.net.wire.clear()
	(_cards()[0] as PromptCard).cancel_button.pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_array(_wire("rules_wish").map(
		func(f: Dictionary) -> Dictionary: return f["p"])).is_equal([{"on": false}])
	_t.net.command_received.emit("rules_state",
		_state(MANUAL, [], "P2 did not agree — rules stay manual", 1), 1)
	await _wait_cards(0)
	assert_array(_cards()).is_empty()
	assert_int(_lines("rules stay manual")).is_equal(1)


func test_guest_switch_and_chip_are_drawn_from_the_hosts_state() -> void:
	await _guest(MANUAL)
	_t.main._add_rules_toggle()
	_t.net.command_received.emit("rules_state", _state(MANUAL, [1]), 1)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.button_pressed).is_false()
	assert_str(_t.main._rules_chip.text).is_equal("Asking the other player…")
	_t.net.command_received.emit("rules_state", _state(AUTOMATIC, [1, 2]), 1)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.button_pressed).is_true()
	assert_str(_t.main._rules_chip.text).contains("AUTOMATIC")
	_t.net.command_received.emit("rules_state", _state(MANUAL, []), 1)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.button_pressed).is_false()
	assert_str(_t.main._rules_chip.text).contains("MANUAL")


## Two actual numbered host pushes with a guest's wish between them: each table logs the change
## once, also when the state repeats.
func test_numbered_pushes_with_a_wish_between_write_one_line_per_table() -> void:
	await _host(AUTOMATIC)
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	_t.net.wire.clear()
	_t.main._settle_rules_room()
	var first: Dictionary = _wire("rules_state")[0]["p"].duplicate(true)
	_t.net._on_raw_command(GUEST, MPCommand.encode("rules_wish", 1, {"on": false}))
	await _t.runner.simulate_frames(2)
	var states := _wire("rules_state")
	assert_int(states.size()).is_greater_equal(2)
	var second: Dictionary = states.back()["p"].duplicate(true)
	_t.main._settle_rules_room()
	_t.main._settle_rules_room()
	await _t.runner.simulate_frames(2)
	assert_int(_lines("Rules automation: Manual (changed by P2)")).override_failure_message(
		"the host wrote the numbered line twice: %s" % [_t.lines]).is_equal(1)
	assert_int(int(second["line_number"])).is_greater(int(first["line_number"]))
	_t.teardown()
	await _guest(AUTOMATIC)
	_t.net.command_received.emit("rules_state", first, 1)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
	_t.net.wire.clear()
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, second))
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, second))
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_array(_t.main._room_wants).is_empty()
	assert_int(_lines("Rules automation: Manual (changed by P2)")).override_failure_message(
		"the guest wrote the numbered line twice: %s" % [_t.lines]).is_equal(1)


## A guest loses its own link and comes back to the SAME room: the host repeats the last numbered
## state and the line stands once. Another room has its own number, so line 1 there is written.
func test_a_guest_returning_to_the_same_room_writes_the_last_line_once() -> void:
	await _guest(MANUAL)
	_t.main.internet_lobby.room_code = "ROOM-ONE"
	_t.main.internet_lobby.internet_connected.emit(GUEST)
	_t.net.is_host = false
	var state := _state(MANUAL, [], "Rules automation: Manual (changed by P2)", 2)
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, state))
	await _t.runner.simulate_frames(2)
	assert_int(_lines("Manual (changed by P2)")).is_equal(1)
	_t.main._on_relay_reconnecting()
	_t.main.internet_lobby.internet_connected.emit(GUEST)
	_t.net.is_host = false
	_t.main.internet_lobby.relay_reconnected.emit()
	_t.net.is_host = false
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, state))
	await _t.runner.simulate_frames(2)
	assert_int(_lines("Manual (changed by P2)")).override_failure_message(
		"the returning guest wrote the numbered line twice: %s" % [_t.lines]).is_equal(1)
	_t.main.internet_lobby.room_code = "ROOM-TWO"
	_t.main.internet_lobby.internet_connected.emit(GUEST)
	_t.net.is_host = false
	_t.main.internet_lobby.relay_reconnected.emit()
	_t.net.is_host = false
	state = _state(MANUAL, [], "Rules automation: Manual (changed by P1)", 1)
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 1, state))
	await _t.runner.simulate_frames(2)
	assert_int(_lines("Manual (changed by P1)")).override_failure_message(
		"line 1 of another room was not written: %s" % [_t.lines]).is_equal(1)


func test_a_wish_from_an_unvalidated_or_unbound_peer_is_dropped() -> void:
	await _host(MANUAL)
	_t.net.validated_peers.clear()
	_t.main._on_rules_wish(GUEST, {"on": true})
	_t.net.validated_peers[GUEST] = true
	_t.net.token_to_slot.clear()
	_t.main._on_rules_wish(GUEST, {"on": true})
	_t.main._on_rules_wish(GUEST, {"on": "yes"})
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_dict(_t.main._rules_room.yes).is_empty()
	assert_array(_wire("rules_state")).is_empty()


func test_malformed_and_non_host_states_are_ignored() -> void:
	await _guest(MANUAL)
	_t.net.command_received.emit("rules_state", _state(AUTOMATIC, [1, 2]), 2)
	_t.net.command_received.emit("rules_state", {"level": "Automatic", "wants": []}, 1)
	_t.net.command_received.emit("rules_state", {"level": AUTOMATIC, "wants": "2"}, 1)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_array(_cards()).is_empty()


func test_a_full_state_follows_the_whole_table_on_a_join_push() -> void:
	await _host(AUTOMATIC)
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	_t.main._on_peer_version_validated(GUEST)
	await _t.runner.simulate_frames(2)
	var types: Array = _t.net.wire.map(func(f: Dictionary) -> String: return str(f.get("t", "")))
	var table_at := types.find("sync_game_state")
	assert_int(table_at).is_greater(-1)
	assert_int(types.filter(
		func(t: String) -> bool: return t == "rules_state").size()).is_greater_equal(2)
	var states := _wire("rules_state")
	assert_int(types.rfind("rules_state")).is_greater(types.rfind("sync_game_state"))
	assert_int(int(states.back()["p"]["level"])).is_equal(AUTOMATIC)
	assert_array(states.back()["p"]["wants"]).is_equal([1, 2])
