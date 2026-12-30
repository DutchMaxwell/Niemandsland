extends GdUnitTestSuite
## The standing wish of one online room: Automatic means everybody in the room wants it. The host keeps
## client tokens, decides on every change and sends the whole state. There is no proposal and no clock.

const MANUAL := RulesAutomation.Level.MANUAL
const AUTOMATIC := RulesAutomation.Level.AUTOMATIC
const P2 := 2
const P3 := 3
const SAVE := "user://rules_agreement_room.nml"
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const RulesStateFrame := preload("res://test/support/rules_state_frame.gd")

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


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
	_t.net.command_received.emit("rules_state", {"level": level, "wants": [], "line": ""}, 1)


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


## Case 1: a validated peer whose connection number is another player's seat cannot supply a Yes.
func test_a_returning_guest_cannot_supply_the_hosts_yes_before_its_seat_is_bound() -> void:
	await _host(MANUAL, [])
	_t.net.token_to_slot = {"tok-1": 1, "tok-30": 2}
	_t.net.slot_to_peer = {1: 1, 2: 30}
	_t.net.peer_to_slot = {1: 1, 30: 2}
	_t.net.validated_peers = {P2: true, 30: true}
	_t.main._on_rules_wish(P2, {"on": true})
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_dict(_t.main._rules_room.yes).is_empty()
	assert_array(_states()).is_empty()
	# Once the seat is bound, the same wish counts for that guest's own token, never for the host's or another's.
	_t.net.token_to_slot["tok-2"] = 3
	_t.net.peer_to_slot[P2] = 3
	_t.net.slot_to_peer[3] = P2
	_t.main._on_rules_wish(P2, {"on": true})
	assert_bool(_t.main._rules_room.wants("tok-2")).is_true()
	assert_bool(_t.main._rules_room.wants("tok-1")).is_false()
	assert_bool(_t.main._rules_room.wants("tok-30")).is_false()


## A validated peer that is still unbound is not named as a seat in the joined line.
func test_an_unbound_peer_gets_no_joined_line_for_another_players_seat() -> void:
	await _host(MANUAL, [])
	_t.net.token_to_slot = {"tok-1": 1, "tok-30": 2}
	_t.net.slot_to_peer = {1: 1, 2: 30}
	_t.net.peer_to_slot = {1: 1, 30: 2}
	_t.net.connected_peers.assign([P2])
	_t.net.validated_peers = {P2: true, 30: true}
	_t.main._on_peer_version_validated(P2)
	await _t.runner.simulate_frames(2)
	assert_bool(_states().any(func(s: Dictionary) -> bool: return str(s.get("line", "")).contains("P2 joined"))).override_failure_message("an unbound peer spoke for rest of the table").is_false()


func _card_text(card: PromptCard) -> String:
	return card.find_children("*", "Label", true, false).reduce(func(text: String, label: Label) -> String:
		return text + label.text, "")


## A watching seat gets no card, has no live switch, and the host drops its wish.
func test_a_watching_seat_gets_no_card_no_switch_and_its_wish_is_dropped() -> void:
	await _host(MANUAL, [P2])
	_t.net.connected_peers.append(4)
	_t.net.validated_peers[4] = true
	_t.net.peer_to_slot[4] = 4
	_t.net.slot_to_peer[4] = 4
	_t.net.token_to_slot["tok-4"] = 4
	_t.net.seat_is_watcher = func(s: int) -> bool: return s == 4
	_t.net._on_raw_command(4, MPCommand.encode("rules_wish", 1, {"on": true}))
	await _t.runner.simulate_frames(2)
	assert_dict(_t.main._rules_room.yes).override_failure_message("the host took a watcher's wish").is_empty()
	assert_array(_states()).is_empty()
	_t.teardown()
	await _guest(MANUAL, 4)
	_t.net.seat_is_watcher = func(s: int) -> bool: return s == 4
	_t.main._add_rules_toggle()
	_t.net.command_received.emit("rules_state", {"level": MANUAL, "wants": [1], "line": "", "line_number": 0}, 1)
	await _t.runner.simulate_frames(2)
	assert_array(_cards()).override_failure_message("a watcher was asked to agree").is_empty()
	assert_bool(_t.main._rules_switch.disabled).override_failure_message("a watcher has a live switch").is_true()
	_t.net.wire.clear()
	assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).override_failure_message("a watcher sent a wish").is_false()
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f.get("t", "")) == "rules_wish")).is_empty()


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
	_t.main._on_relay_connection_lost()
	_t.net.wire.clear()
	_t.main._on_host_rejoined()
	await _t.runner.simulate_frames(2)
	assert_bool(_states().any(func(s: Dictionary) -> bool: return s.has("level") and s.has("wants"))) \
		.override_failure_message("the host's return sent no rules_state to its guests").is_true()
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
## The open card follows the first seat that still wants it; the answer already possible is not lost.
func test_the_open_card_names_the_first_wanting_seat_that_still_stands() -> void:
	await _host(MANUAL, [P2, P3])
	_t.net.command_received.emit("rules_wish", {"on": true}, P2)
	await _wait_cards(1)
	assert_str(_card_text(_cards()[0] as PromptCard)).contains("P2")
	_t.net.command_received.emit("rules_wish", {"on": true}, P3)
	await _t.runner.simulate_frames(2)
	assert_int(_cards().size()).is_equal(1)
	_t.net.connected_peers.erase(P2)
	_t.net.validated_peers.erase(P2)
	_t.net.seats_away[2] = Time.get_ticks_msec()
	_t.net.seat_is_settled(2)
	await _t.runner.simulate_frames(2)
	var cards := _cards()
	assert_int(cards.size()).is_equal(1)
	assert_str(_card_text(cards[0] as PromptCard)).override_failure_message("the card still names the player whose time is over").contains("P3")
	assert_bool(_card_text(cards[0] as PromptCard).contains("P2")).override_failure_message("the card still names P2").is_false()
	(cards[0] as PromptCard).ok_button.pressed.emit()
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_array(_cards()).is_empty()


## A player who returns after their time was over gets a named line; no room change says only the generic one.
func test_a_player_back_after_their_time_is_named_and_no_generic_line_is_used() -> void:
	await _host(MANUAL, [P2])
	_t.main._rules_room.yes = {"tok-1": true}
	_t.main._settle_rules_room()
	_t.net.connected_peers.erase(P2)
	_t.net.validated_peers.erase(P2)
	_t.net.seats_away[2] = Time.get_ticks_msec()
	_t.main._settle_rules_room()
	_t.net.seat_is_settled(2)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("P1 alone goes Automatic").is_equal(AUTOMATIC)
	await _guest_returns(P2, "tok-2", 2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("the returned guest makes the room Manual").is_equal(MANUAL)
	assert_str(str(_last_state()["line"])).is_equal("Rules automation: Manual (P2 is back)")
	assert_int(_lines("Rules automation: Manual (P2 is back)")).is_equal(1)
	assert_int(_lines("changed by the rules room")).is_zero()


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
	_t.net.command_received.emit("rules_state", {"level": MANUAL, "wants": [1], "line": "Rules automation: Manual (P3 joined)", "line_number": 1}, 1)
	await _wait_cards(1)
	assert_int(_cards().size()).is_equal(1)
	assert_bool(_t.main._rules_switch.button_pressed).is_false()
	assert_str(_t.main._rules_chip.text).is_equal("Asking the other player…")
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("P3 joined")).size()).is_equal(1)


## Case 11: the host loads a file whose computer army is seat 1 and takes the human army on seat 2. Tokens and peers
## reverse, the agreement survives, a one-sided wish follows its owner, and Clear Table really goes out on the wire.
func test_a_real_seat_swap_follows_the_wish_owner_and_a_clear_is_sent() -> void:
	await _host(AUTOMATIC, [P2])
	_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
	for seat in [1, 2]:
		var unit := _t.unit("gf", seat, ["Computer's", "Human's"][seat - 1], 1, 12, -20.0 + 40.0 * (seat - 1), 0.0)
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	SoloHarness.start(_t.main, [1], 2)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.net.slot_table_synced.connect(func() -> void: _t.net.human_slots = _t.net.peer_to_slot.values())
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(2)
	assert_dict(_t.main.solo_ai_slots).override_failure_message("the computer army on seat 1 stayed").is_empty()
	assert_int(_t.net.host_seat).override_failure_message("the host did not take the human army's seat").is_equal(2)
	assert_dict(_t.net.token_to_slot).is_equal({"tok-1": 2, "tok-2": 1})
	assert_dict(_t.net.peer_to_slot).is_equal({1: 2, 2: 1})
	assert_dict(_t.net.slot_to_peer).is_equal({1: 2, 2: 1})
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("the agreed room broke on the seat swap").is_equal(AUTOMATIC)
	_t.net.command_received.emit("rules_wish", {"on": false}, P2)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_str(str(_last_state()["line"])).override_failure_message("the wish named the wrong seat").is_equal("Rules automation: Manual (changed by P1)")
	assert_array(_last_state()["wants"]).is_empty()
	assert_int(_lines("changed by P1")).is_equal(1)
	assert_int(_lines("changed by P2")).is_zero()
	_t.net.command_received.emit("rules_wish", {"on": true}, P2)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(MANUAL)
	assert_bool(_t.main._rules_room.wants("tok-2")).override_failure_message("the wish did not follow its owner's token").is_true()
	assert_bool(_t.main._rules_room.wants("tok-1")).is_false()
	assert_array(_last_state()["wants"]).is_equal([1])
	_t.net.command_received.emit("rules_wish", {"on": false}, P2)
	await _t.runner.simulate_frames(2)
	assert_array(_last_state()["wants"]).is_empty()
	_t.net.wire.clear()
	await ReplacedTable.clear_table(_t.main)
	await _t.runner.simulate_frames(2)
	var clears := _t.net.wire.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "rpc" and f.p is Dictionary and str(f.p.get("m", "")) == "clear_objects_networked")
	assert_int(clears.size()).override_failure_message("the clear was not seen on the wire").is_equal(1)
	assert_bool(bool(clears[0]["p"]["a"][1])).is_true()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("the clear took Manual back").is_equal(MANUAL)
	for state: Dictionary in _states():
		assert_int(int(state["level"])).override_failure_message("the clear sent another level").is_equal(MANUAL)
		assert_array(state["wants"]).is_empty()


func _assert_state_after_table(peer: int, message: String) -> void:
	var table_at := RulesStateFrame.table_index(_t.net.wire, peer)
	assert_int(table_at).override_failure_message(message + ": no full table reached peer %d" % peer).is_greater_equal(0)
	if table_at < 0:
		return
	var state_at := RulesStateFrame.state_index_after_table(_t.net.wire, peer)
	assert_int(state_at).override_failure_message(message + ": no rules_state reached peer %d after its full table" % peer).is_greater(table_at)


## .311: a guest rejoining a co-op table with a computer seat keeps the stored Automatic level and announces no Manual line.
## Does not cover disconnect, token reclaim, guest restore, or a post-snapshot rules_state; it starts behind the reconnect.
func test_a_coop_rejoin_keeps_the_room_automatic() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(20.0)
	_t.main.solo_coop_table = true
	SoloHarness.start(_t.main, [3], 1)
	_t.main.opr_army_manager.rules_automation = AUTOMATIC
	_t.net._rejoined_peers[2] = true
	_t.net.validated_peers[2] = true
	if not _t.net.peer_version_validated.is_connected(_t.main._on_peer_version_validated):
		_t.net.peer_version_validated.connect(_t.main._on_peer_version_validated)
	_t.net.peer_version_validated.emit(2)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.net.wire.any(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "sync_game_state" and int(f.get("to", 0)) == 2)) \
		.override_failure_message("the rejoin did not push the table to the guest").is_true()
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(AUTOMATIC)
	assert_int(_lines("Manual")).override_failure_message("the co-op rejoin announced Manual:\n%s" % "\n".join(_t.lines)).is_zero()


## The host sends its whole room state to a guest on the guest's first join and on the guest's own return, both on the old and
## on a new peer number.
func test_the_host_sends_its_state_on_a_first_join_and_on_both_guest_returns() -> void:
	await _host(MANUAL, [])
	_t.net.wire.clear()
	await _guest_returns(P2, "tok-2", 2)
	_assert_state_after_table(P2, "first join")
	_t.guest_leaves()
	_t.net.wire.clear()
	await _guest_returns(P2, "tok-2", 2)
	_assert_state_after_table(P2, "return on the old peer number")
	_t.guest_leaves()
	_t.net.wire.clear()
	await _guest_returns(4, "tok-2", 2)
	_assert_state_after_table(4, "return on a new peer number")


## Case 11b: the same seat swap when ONLY tok-2 wanted Automatic before it. Right after the swap, before any new wish, the room
## is Manual, tok-2 alone still wants it, and the state names its new seat [1].
func test_a_one_sided_wish_crosses_the_seat_swap_before_any_new_wish() -> void:
	await _host(AUTOMATIC, [P2])
	_t.main._rules_room.yes = {"tok-2": true}
	for seat in [1, 2]:
		var unit := _t.unit("gf", seat, ["Computer's", "Human's"][seat - 1], 1, 12, -20.0 + 40.0 * (seat - 1), 0.0)
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	SoloHarness.start(_t.main, [1], 2)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.net.slot_table_synced.connect(func() -> void: _t.net.human_slots = _t.net.peer_to_slot.values())
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(2)
	assert_int(_t.net.host_seat).override_failure_message("the host did not take the human army's seat").is_equal(2)
	assert_dict(_t.net.token_to_slot).is_equal({"tok-1": 2, "tok-2": 1})
	assert_int(int(_t.main.opr_army_manager.rules_automation)).override_failure_message("a one-sided wish kept the room Automatic").is_equal(MANUAL)
	assert_dict(_t.main._rules_room.yes).override_failure_message("the seat swap dropped or copied the wish").is_equal({"tok-2": true})
	assert_bool(_t.main._rules_room.wants("tok-2")).is_true()
	assert_bool(_t.main._rules_room.wants("tok-1")).is_false()
	assert_array(_last_state()["wants"]).override_failure_message("the state did not name the wish's new seat").is_equal([1])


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
