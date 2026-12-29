extends GdUnitTestSuite
## The standing wish of one online room: Automatic means everybody in the room wants it. The host keeps
## client tokens, decides on every change and sends the whole state. There is no proposal and no clock.

const MANUAL := RulesAutomation.Level.MANUAL
const AUTOMATIC := RulesAutomation.Level.AUTOMATIC
const P2 := 2
const P3 := 3

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _host(level := MANUAL, peers: Array = [P2]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = true
	_t.net.my_slot = 1
	_t.net.connected_peers.assign(peers)
	_t.net.validated_peers.clear()
	for peer: int in peers:
		_t.net.validated_peers[peer] = true
	_t.net.peer_to_slot = {1: 1}
	_t.net.slot_to_peer = {1: 1}
	_t.net.token_to_slot = {"tok-1": 1}
	for peer: int in peers:
		_t.net.peer_to_slot[peer] = peer
		_t.net.slot_to_peer[peer] = peer
		_t.net.token_to_slot["tok-%d" % peer] = peer
	_t.net.human_slots = peers.duplicate()
	_t.main.opr_army_manager.rules_automation = level
	_t.main._rules_room.open_room("tok-1", level == AUTOMATIC)
	_t.main._rules_start_asked = true
	_t.main._add_rules_toggle()


func _guest(level := MANUAL, slot := 2) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = false
	_t.net.my_slot = slot
	_t.net.connected_peers.assign([1])
	_t.net.peer_to_slot = {1: 1, slot: slot}
	_t.net.slot_to_peer = {1: 1, slot: slot}
	_t.net.token_to_slot = {"tok-1": 1, "tok-%d" % slot: slot}
	_t.net.human_slots = [slot]
	_t.main.opr_army_manager.rules_automation = level
	_t.main._rules_start_asked = true
	_t.main._add_rules_toggle()


func _cards() -> Array:
	return _t.main.get_children().filter(func(n: Node) -> bool:
		return n is PromptCard and (n as PromptCard).title == "Turn on automatic rules?" and not n.is_queued_for_deletion())


func _wait_cards(count: int) -> void:
	var until := Time.get_ticks_msec() + 5000
	while _cards().size() != count and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _t.runner.simulate_frames(2)


func _states() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f.get("t", "")) == "rules_state").map(
		func(f: Dictionary) -> Dictionary: return f["p"])


func _lines(part: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(part)).size()


func _last_state() -> Dictionary:
	var states := _states()
	return states.back() if not states.is_empty() else {}


func _guest_returns(peer := P2, token := "tok-2", seat := 2) -> void:
	var rejoin: bool = _t.net.token_to_slot.has(token)
	_t.net.peer_to_slot[peer] = seat
	_t.net.slot_to_peer[seat] = peer
	_t.net.token_to_slot[token] = seat
	_t.net.connected_peers.append(peer)
	_t.net.validated_peers[peer] = true
	_t.net._rejoined_peers[peer] = rejoin
	_t.main._on_peer_version_validated(peer)
	await _t.runner.simulate_frames(2)


## Case 1: a returning guest whose seat is not bound yet cannot supply the host's Yes.
func test_a_returning_guest_cannot_supply_the_hosts_yes_before_its_seat_is_bound() -> void:
	await _host(MANUAL, [])
	_t.net.token_to_slot["tok-2"] = 2
	_t.net.validated_peers.clear()
	_t.net.peer_to_slot = {1: 1}
	_t.main._on_rules_wish(P2, {"on": true})
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_dict(_t.main._rules_room.yes).is_empty()
	assert_array(_states()).is_empty()
	# Once the seat is bound, the same wish counts for that guest's own token, never for the host's.
	_t.net.peer_to_slot[P2] = 2
	_t.net.slot_to_peer[2] = P2
	_t.net.validated_peers[P2] = true
	_t.main._on_rules_wish(P2, {"on": true})
	assert_bool(_t.main._rules_room.wants("tok-2")).is_true()
	assert_bool(_t.main._rules_room.wants("tok-1")).is_false()


## Case 2: a short visit during an import cannot split the two tables.
func test_a_short_visit_during_an_import_leaves_a_table_manual_on_both_sides() -> void:
	await _host(AUTOMATIC, [P2])
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	var restore: int = await _t.main.save_manager.begin_restore()
	_t.net.validated_peers[P3] = true
	_t.net.peer_to_slot[P3] = 3
	_t.net.slot_to_peer[3] = P3
	_t.net.token_to_slot["tok-3"] = 3
	_t.net.connected_peers.append(P3)
	_t.main._on_peer_version_validated(P3)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
	var states := _states()
	assert_int(int(states.back()["level"])).is_equal(MANUAL)
	assert_array(states.back()["wants"]).is_empty()
	# The visitor leaves before the import ends: the host stays Manual and no state is lost.
	_t.net.connected_peers.erase(P3)
	_t.net.validated_peers.erase(P3)
	_t.net.seats_away[3] = Time.get_ticks_msec()
	_t.net.seat_is_settled(3)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_int(int(_last_state()["level"])).is_equal(MANUAL)
	_t.main.save_manager.end_restore(restore)


## Case 3: a leaving player no longer decides by a clock.
func test_a_leaving_player_does_not_decide_by_a_clock() -> void:
	await _host(MANUAL, [P2, P3])
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	_t.main._settle_rules_room()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	_t.net.seats_away[P3] = Time.get_ticks_msec()
	_t.main._settle_rules_room()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("the lost player still belongs to the room").is_equal(MANUAL)
	_t.net.connected_peers.erase(P3)
	_t.net.validated_peers.erase(P3)
	_t.net.seat_is_settled(P3)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("the room of P1 and P2 agreed").is_equal(AUTOMATIC)
	assert_str(str(_last_state()["line"])).is_equal("Rules automation: Automatic (agreed by P1 and P2)")
	assert_int(_lines("rules stay manual")).is_zero()


## Case 4: host recovery sends the room state again and loses no yes.
func test_host_recovery_keeps_the_room_state_and_sends_it_again() -> void:
	await _host(MANUAL, [P2, P3])
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	_t.net.wire.clear()
	_t.main._on_relay_connection_lost()
	_t.main._on_host_rejoined()
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_array(_last_state()["wants"]).is_equal([1, 2])
	assert_bool(_t.net.is_host).is_true()
	_t.net.connected_peers.erase(P3)
	_t.net.validated_peers.erase(P3)
	_t.net.seats_away[P3] = Time.get_ticks_msec()
	_t.net.seat_is_settled(P3)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)


## Case 5: the start card is not asked when somebody already wants it, and Not now sends nothing.
func test_the_start_card_respects_a_standing_yes_and_not_now_sends_nothing() -> void:
	await _host(MANUAL, [P2])
	_t.main._rules_start_asked = false
	_t.main._rules_room.yes = {"tok-1": true}
	_t.main._settle_rules_room()
	assert_bool(_t.main._rules_start_question_due()).is_false()
	_t.main._rules_room.yes.clear()
	_t.main._settle_rules_room()
	assert_bool(_t.main._rules_start_question_due()).is_true()
	_t.main._ask_rules_start_question()
	await _t.runner.simulate_frames(6)
	var start := _t.main.get_children().filter(func(n: Node) -> bool:
		return n is PromptCard and (n as PromptCard).title == "Play with rules automation?")
	assert_int(start.size()).is_equal(1)
	_t.net.wire.clear()
	((start[0] as PromptCard).cancel_button as Button).pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_array(_states()).override_failure_message("Not now sent a room state").is_empty()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)


## Case 6: a guest's card closes with its link and never opens while offline.
func test_a_guest_card_closes_with_the_link_and_never_opens_offline() -> void:
	await _guest(MANUAL, 2)
	_t.net.command_received.emit("rules_state", {"level": MANUAL, "wants": [1], "line": ""}, 1)
	await _wait_cards(1)
	assert_int(_cards().size()).is_equal(1)
	_t.main._on_relay_reconnect_failed("room gone")
	await _wait_cards(0)
	assert_array(_cards()).is_empty()
	assert_array(_t.main._room_wants).is_empty()
	# A covered waiter opens nothing after the link has gone.
	_t.teardown()
	await _guest(MANUAL, 2)
	_t.main.opr_import_dialog.show()
	await _t.runner.simulate_frames(4)
	_t.net.command_received.emit("rules_state", {"level": MANUAL, "wants": [1], "line": ""}, 1)
	await _t.runner.simulate_frames(4)
	assert_array(_cards()).is_empty()
	_t.main._on_relay_reconnect_failed("room gone")
	_t.main.opr_import_dialog.hide()
	await _t.runner.simulate_frames(6)
	assert_array(_cards()).override_failure_message("a card opened offline").is_empty()


## Case 7: the switch is drawn from the room, never from the local press.
func test_the_switch_moves_with_the_room_and_not_your_own_press() -> void:
	await _host(MANUAL, [P2])
	assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).is_true()
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.button_pressed).is_true()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	_t.net.command_received.emit("rules_wish", {"on": false}, P2)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.button_pressed).is_false()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	# A guest whose link is down cannot write a local level.
	_t.teardown()
	await _guest(AUTOMATIC, 2)
	_t.main._is_reconnecting = true
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_false()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_bool(_t.main._rules_switch.disabled).is_true()


## Case 8: two ask at the same moment -> Automatic at once, no card stays.
func test_two_wishes_at_the_same_moment_agree_without_a_card() -> void:
	await _host(MANUAL, [P2])
	_t.main.set_rules_automation(AUTOMATIC, "P1")
	_t.net.command_received.emit("rules_wish", {"on": true}, P2)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_int(_lines("Automatic (agreed by P1 and P2)")).is_equal(1)
	assert_array(_cards()).is_empty()


## Case 9: three people, one Not now -> Manual at three, no card, one line.
func test_one_not_now_stops_three_people_with_one_line_and_no_card() -> void:
	await _host(MANUAL, [P2, P3])
	_t.net.command_received.emit("rules_wish", {"on": true}, P2)
	_t.net.command_received.emit("rules_wish", {"on": true}, P3)
	await _wait_cards(1)
	assert_int(_cards().size()).is_equal(1)
	_t.net.wire.clear()
	(_cards()[0] as PromptCard).cancel_button.pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_array(_cards()).is_empty()
	assert_int(int(_last_state()["level"])).is_equal(MANUAL)
	assert_array(_last_state()["wants"]).is_empty()
	assert_int(_lines("did not agree — rules stay manual")).is_equal(1)


func test_three_people_agree_in_any_order() -> void:
	await _host(MANUAL, [P2, P3])
	_t.net.command_received.emit("rules_wish", {"on": true}, P2)
	_t.net.command_received.emit("rules_wish", {"on": true}, P3)
	await _wait_cards(1)
	(_cards()[0] as PromptCard).ok_button.pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_str(str(_last_state()["line"])).is_equal("Rules automation: Automatic (agreed by P1, P2 and P3)")
	assert_int(_lines("Automatic (agreed by P1, P2 and P3)")).is_equal(1)
	assert_array(_cards()).is_empty()


## Case 10: a guest away for a while keeps the room Automatic; a newcomer makes it Manual and gets the card.
func test_a_returning_guest_keeps_the_room_automatic_and_a_newcomer_gets_the_card() -> void:
	await _host(AUTOMATIC, [P2])
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	_t.main._settle_rules_room()
	_t.net.wire.clear()
	_t.net.connected_peers.clear()
	_t.net.validated_peers.erase(P2)
	_t.net.seats_away[2] = Time.get_ticks_msec()
	_t.main._settle_rules_room()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	_t.net.seats_away.clear()
	await _guest_returns(P2, "tok-2", 2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_int(_lines("Rules automation")).is_zero()
	# Gone for good: the host plays on Automatic.
	_t.net.connected_peers.erase(P2)
	_t.net.validated_peers.erase(P2)
	_t.net.seats_away[2] = Time.get_ticks_msec()
	_t.net.seat_is_settled(2)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	# A new person sits down: Manual, and the room wants host seat one.
	await _guest_returns(P3, "tok-3", 3)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_bool(_states().any(func(s: Dictionary) -> bool: return str(s["line"]).contains("Rules automation: Manual (P3 joined)"))).is_true()
	assert_int(_lines("Rules automation: Manual (P3 joined)")).is_equal(1)
	assert_array(_last_state()["wants"]).is_equal([1])
	assert_array(_cards()).is_empty()   # the host is in the wants list
	_t.teardown()
	await _guest(MANUAL, 3)
	_t.net.command_received.emit("rules_state", {"level": MANUAL, "wants": [1], "line": "Rules automation: Manual (P3 joined)"}, 1)
	await _wait_cards(1)
	assert_int(_cards().size()).is_equal(1)
	assert_bool(_t.main._rules_switch.button_pressed).is_false()
	assert_str(_t.main._rules_chip.text).is_equal("Asking the other player…")
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("P3 joined")).size()).is_equal(1)


## Case 11: an agreed room stays agreed over a load; Manual pressed while the host clears stays Manual.
func test_an_agreed_room_stays_agreed_over_a_load_and_manual_stays_manual_over_a_clear() -> void:
	await _host(AUTOMATIC, [P2])
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	_t.main.solo_ai_slots = {2: true}
	_t.net.human_slots = [2]
	_t.main._settle_room_after_load()
	await _t.runner.simulate_frames(2)
	assert_dict(_t.main.solo_ai_slots).is_empty()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("a swapped human army broke the agreement").is_equal(AUTOMATIC)
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
	_t.net.wire.clear()
	_t.main._settle_room_after_load()
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("the clear took Manual back").is_equal(MANUAL)
	assert_int(int(_last_state()["level"])).is_equal(MANUAL)
	assert_array(_last_state()["wants"]).is_empty()


## Case 12: a computer seat keeps the stored level; unticking the last one decides again; a person takes its seat.
func test_computer_seats_keep_the_level_and_a_person_taking_the_seat_counts_as_new() -> void:
	await _host(AUTOMATIC, [P2])
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	_t.main._on_solo_ai_toggled(true, P3)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main.solo_ai_slots.has(3)).is_true()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_bool(_t.main._rules_room.wants("tok-2")).is_true()
	_t.net.command_received.emit("rules_wish", {"on": false}, P2)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("a computer seat must keep the stored level").is_equal(AUTOMATIC)
	assert_dict(_t.main._rules_room.yes).is_empty()
	_t.main._on_solo_ai_toggled(false, P3)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("unticking the last computer seat decides again").is_equal(MANUAL)
	_t.main._on_solo_ai_toggled(true, P3)
	await _t.runner.simulate_frames(2)
	_t.main.opr_army_manager.rules_automation = AUTOMATIC
	await _guest_returns(P3, "tok-3", 3)
	assert_dict(_t.main.solo_ai_slots).override_failure_message("the person's seat is no computer seat").is_empty()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_bool(_states().any(func(s: Dictionary) -> bool: return str(s["line"]).contains("Rules automation: Manual (P3 joined)"))).is_true()
	assert_int(_lines("Rules automation: Manual (P3 joined)")).is_equal(1)
	assert_array(_last_state()["wants"]).is_empty()
