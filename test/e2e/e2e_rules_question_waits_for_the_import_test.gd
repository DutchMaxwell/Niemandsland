extends GdUnitTestSuite
## The room's "Turn on automatic rules?" card and the host's start card stand below an open army import
## and the LOADING ARMY panel. The card follows the room state, never a question number or a clock.

const SHEET_TEXT := KEY_A
const RulesStateFrame := preload("res://test/support/rules_state_frame.gd")

var _t: SkirmishTable


func before_test() -> void:
	RulesAutomation.ui_enabled_override = true


func after_test() -> void:
	RulesAutomation.ui_enabled_override = false
	if _t != null:
		_t.teardown()
	_t = null


func _room() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_t.main._rules_start_asked = false
	_t.net.is_host = true
	_t.net.my_slot = 1
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	_t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_t.net.human_slots = [2]
	_t.net.connected_peers.assign([2])
	_t.net.validated_peers[2] = true
	_t.main._rules_room.open_room("tok-1", false)


func _room_with_the_import_open() -> LineEdit:
	await _room()
	_t.main.opr_import_dialog.show()
	await _t.runner.simulate_frames(4)
	var link: LineEdit = _t.main.opr_import_dialog.share_link_input
	link.text = ""
	link.grab_focus()
	await _t.runner.simulate_frames(2)
	return link


func _cards(title: String) -> Array:
	return _t.main.get_children().filter(func(n: Node) -> bool:
		return n is PromptCard and (n as PromptCard).title == title and not n.is_queued_for_deletion())


func _wait_cards(title: String, count: int) -> void:
	var until := Time.get_ticks_msec() + 5000
	while _cards(title).size() != count and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _t.runner.simulate_frames(2)


func _type(key: Key, unicode := 0) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.physical_keycode = key
		event.unicode = unicode if pressed else 0
		event.pressed = pressed
		_t.main.get_viewport().push_input(event)
	await _t.runner.simulate_frames(2)


func _sent(type: String) -> int:
	return _t.net.wire.filter(func(s: Dictionary) -> bool: return str(s["t"]) == type).size()


func test_the_hosts_start_question_waits_for_the_import(timeout := 120000) -> void:
	var link := await _room_with_the_import_open()
	_t.main._on_peer_version_validated(2)
	await _t.runner.simulate_frames(6)
	assert_array(_cards("Play with rules automation?")).is_empty()
	await _type(SHEET_TEXT, "a".unicode_at(0))
	assert_str(link.text).is_equal("a")
	await _type(KEY_ENTER)
	assert_int(_sent("rules_wish")).is_equal(0)
	_t.main.opr_import_dialog.hide()
	await _wait_cards("Play with rules automation?", 1)
	await _type(KEY_ENTER)
	await _t.runner.simulate_frames(20)
	assert_int(_sent("rules_state")).is_greater(0)


func test_the_guests_card_waits_for_the_import(timeout := 120000) -> void:
	var link := await _room_with_the_import_open()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [1], "line": ""}, 1)
	await _t.runner.simulate_frames(6)
	assert_array(_cards("Turn on automatic rules?")).is_empty()
	await _type(SHEET_TEXT, "a".unicode_at(0))
	assert_str(link.text).is_equal("a")
	await _type(KEY_ENTER)
	assert_int(_sent("rules_wish")).is_equal(0)
	_t.main.opr_import_dialog.hide()
	await _wait_cards("Turn on automatic rules?", 1)


func test_the_room_state_closes_the_guests_card_and_a_late_key_answers_nothing(timeout := 120000) -> void:
	await _room()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [1], "line": ""}, 1)
	await _wait_cards("Turn on automatic rules?", 1)
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [], "line": "P2 did not agree — rules stay manual", "line_number": 1}, 1)
	await _wait_cards("Turn on automatic rules?", 0)
	_t.net.wire.clear()
	await _type(KEY_ENTER)
	assert_int(_sent("rules_wish")).is_equal(0)
	assert_int(_t.main.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)


func test_the_room_wants_no_second_card_for_another_player(timeout := 120000) -> void:
	var link := await _room_with_the_import_open()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [1], "line": ""}, 1)
	await _t.runner.simulate_frames(6)
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [3], "line": ""}, 1)
	await _t.runner.simulate_frames(6)
	_t.main.opr_import_dialog.hide()
	await _wait_cards("Turn on automatic rules?", 1)
	var cards := _cards("Turn on automatic rules?")
	assert_bool(cards[0].find_children("*", "Label", true, false).any(
		func(l: Node) -> bool: return (l as Label).text.contains("P3"))).is_true()
	assert_bool(cards[0].find_children("*", "Label", true, false).any(
		func(l: Node) -> bool: return (l as Label).text.contains("P1"))).is_false()
	assert_str(link.text).is_equal("")


func test_the_hosts_pause_closes_the_guests_card_without_an_answer(timeout := 120000) -> void:
	var early: Dictionary = await RulesStateFrame.record_host_state(self, RulesAutomation.Level.MANUAL, [1])
	var returned: Dictionary = await RulesStateFrame.record_host_state(self, RulesAutomation.Level.AUTOMATIC, [1, 2])
	await _room()
	_t.net.table_number.open_room()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.main._add_rules_toggle()
	RulesStateFrame.deliver(_t.net, early)
	await _wait_cards("Turn on automatic rules?", 1)
	_t.main.internet_lobby.host_paused.emit()
	await _wait_cards("Turn on automatic rules?", 0)
	assert_bool(_t.main._rules_switch.disabled).override_failure_message("the switch stays live while the host is paused").is_true()
	_t.net.wire.clear()
	await _type(KEY_ENTER)
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.AUTOMATIC, "P2")).override_failure_message("a wish went to the paused host").is_false()
	assert_int(_sent("rules_wish")).is_equal(0)
	assert_array(_t.main._room_wants).is_empty()
	# The host is back: no state of its has reached this table on the new link yet, so the switch stays closed.
	var restore: int = await _t.main.save_manager.begin_restore()
	var offline_peer: MultiplayerPeer = _t.main.get_tree().get_multiplayer().multiplayer_peer
	var guest_peer := ENetMultiplayerPeer.new()
	assert_int(guest_peer.create_client("127.0.0.1", 54321)).is_equal(OK)
	_t.main.get_tree().get_multiplayer().multiplayer_peer = guest_peer
	_t.net.is_host = false
	_t.main.internet_lobby.host_rejoined.emit()
	_t.main.get_tree().get_multiplayer().multiplayer_peer = offline_peer
	guest_peer.close()
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.disabled).override_failure_message("the switch opened before a state of the returned host arrived").is_true()
	_t.net.wire.clear()
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.AUTOMATIC, "P2")).override_failure_message("a wish went to a host not heard yet").is_false()
	assert_int(_sent("rules_wish")).is_equal(0)
	# The table is rebuilt, and the host's state arrives over the wire: now the switch follows the room.
	_t.main.save_manager.end_restore(restore)
	RulesStateFrame.deliver(_t.net, returned)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._rules_switch.disabled).override_failure_message("the switch stayed disabled after the host's state arrived").is_false()
	assert_bool(_t.main._rules_switch.button_pressed).is_true()
	_t.net.wire.clear()
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.MANUAL, "P2")).override_failure_message("a wish could not go out to the returned host").is_true()
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f.get("t", "")) == "rules_wish").map(func(f: Dictionary) -> Dictionary: return f["p"])).is_equal([{"on": false}])


func test_the_card_waits_while_an_army_loads(timeout := 120000) -> void:
	await _room_with_the_import_open()
	_t.net.is_host = false
	_t.net.my_slot = 2
	var restore: int = await _t.main.save_manager.begin_restore()
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [1], "line": ""}, 1)
	await _t.runner.simulate_frames(6)
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Loading list"
	army.game_system_abbrev = "gff"
	army.player_id = 2
	_t.main.opr_army_manager.table_system = ""
	_t.main.opr_import_dialog.hide()
	_t.main._on_opr_army_imported(army, 2)
	await _t.runner.simulate_frames(6)
	assert_bool(is_instance_valid(_t.main._army_panel.overlay)).override_failure_message("the import did not open its panel").is_true()
	assert_array(_cards("Turn on automatic rules?")).override_failure_message("a card opened under LOADING ARMY").is_empty()
	await _type(KEY_ENTER)
	assert_int(_sent("rules_wish")).is_equal(0)
	_t.main.save_manager.end_restore(restore)
	await _wait_cards("Turn on automatic rules?", 1)
