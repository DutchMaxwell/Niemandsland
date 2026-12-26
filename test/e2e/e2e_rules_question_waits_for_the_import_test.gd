extends GdUnitTestSuite
## A question card stands below the army import and below the "LOADING ARMY" panel. It would open unseen behind them and take
## every key, so the rules question waits until they are gone: the host's start question and the guest's confirm card.
## A proposal whose other side leaves (or whose session ends) is over: no card, no answer, the rules stay as they were.
## Real: the main scene, the import sheet's own link field, the import door, key events through the viewport. The other
## table is a wire stub.

const SHEET_TEXT := KEY_A

var _t: SkirmishTable


func before_test() -> void:
	RulesAutomation.ui_enabled_override = true


func after_test() -> void:
	RulesAutomation.ui_enabled_override = false
	if _t != null:
		_t.teardown()
	_t = null


## This table in an online room whose other player is seated, Manual.
func _room() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_seat([2])


func _seat(ids: Array) -> void:
	var peers: Array[int] = []
	peers.assign(ids)
	_t.net.connected_peers = peers


## The same room with the army import open and its link field focused.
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


## Typing and Enter stay with the import; nothing is asked and nothing answered while it is open.
func _assert_the_import_keeps_the_keys(link: LineEdit, title: String) -> void:
	assert_array(_cards(title)).override_failure_message("'%s' opened behind the open army import" % title).is_empty()
	await _type(SHEET_TEXT, "a".unicode_at(0))
	assert_str(link.text).override_failure_message("the key press did not reach the link field: '%s'" % link.text).is_equal("a")
	await _type(KEY_ENTER)


func test_the_hosts_start_question_waits_for_the_import(timeout := 120000) -> void:
	var link := await _room_with_the_import_open()
	_t.main._on_peer_version_validated(2)   # a player joins: the table goes out, then the host is asked
	await _t.runner.simulate_frames(6)
	await _assert_the_import_keeps_the_keys(link, "Play with rules automation?")
	assert_int(_sent("propose_rules_automation")).override_failure_message("Enter answered a question nobody saw").is_equal(0)
	_t.main.opr_import_dialog.hide()
	await _t.runner.simulate_frames(6)
	assert_int(_cards("Play with rules automation?").size()).override_failure_message("the question did not follow the closed import").is_equal(1)
	await _type(KEY_ENTER)
	await _t.runner.simulate_frames(20)
	assert_int(_sent("propose_rules_automation")).is_equal(1)


func test_the_guests_confirm_card_waits_for_the_import(timeout := 120000) -> void:
	var link := await _room_with_the_import_open()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.main._on_network_command("propose_rules_automation", {}, 1)
	await _t.runner.simulate_frames(6)
	await _assert_the_import_keeps_the_keys(link, "Turn on automatic rules?")
	assert_int(_sent("confirm_rules_automation")).override_failure_message("Enter answered a question nobody saw").is_equal(0)
	_t.main.opr_import_dialog.hide()
	await _t.runner.simulate_frames(6)
	assert_int(_cards("Turn on automatic rules?").size()).override_failure_message("the question did not follow the closed import").is_equal(1)


func _log_count(part: String) -> int:
	return (_t.main.battle_log.entries() as Array).filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(part)).size()


## Nothing was answered and nothing changed, with one line that says why.
func _assert_the_proposal_is_over(why: String) -> void:
	assert_array(_cards("Turn on automatic rules?")).override_failure_message("the card of a proposal that is over stands").is_empty()
	assert_int(_sent("confirm_rules_automation") + _sent("decline_rules_automation")).is_equal(0)
	assert_int(_t.main.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_int(_log_count(why + " — rules stay manual")).override_failure_message("no line says why the question is gone").is_equal(1)


func test_a_proposer_who_leaves_takes_the_waiting_question_along(timeout := 120000) -> void:
	await _room_with_the_import_open()
	_t.main._on_network_command("propose_rules_automation", {}, 2)
	await _t.runner.simulate_frames(6)
	_seat([])
	_t.main._on_player_left(2)
	await _t.runner.simulate_frames(6)
	_t.main.opr_import_dialog.hide()
	await _t.runner.simulate_frames(6)
	_assert_the_proposal_is_over("The other player left before the rules question was answered")


func test_a_proposer_who_leaves_closes_the_open_card(timeout := 120000) -> void:
	await _room()
	_t.main._on_network_command("propose_rules_automation", {}, 2)
	await _t.runner.simulate_frames(6)
	assert_int(_cards("Turn on automatic rules?").size()).is_equal(1)
	_seat([])
	_t.main._on_player_left(2)
	await _t.runner.simulate_frames(60)   # the card fades out
	await _type(KEY_ENTER)
	_assert_the_proposal_is_over("The other player left before the rules question was answered")


func test_a_rejoin_in_the_same_frame_keeps_the_question(timeout := 120000) -> void:
	await _room()
	_t.main._on_network_command("propose_rules_automation", {}, 2)
	await _t.runner.simulate_frames(6)
	_t.main._on_player_left(2)   # the peer is still seated one frame later: no leave (#1882)
	await _t.runner.simulate_frames(20)
	assert_int(_cards("Turn on automatic rules?").size()).override_failure_message("a rejoin closed the question").is_equal(1)


func test_the_proposer_stops_waiting_when_the_host_is_gone(timeout := 120000) -> void:
	await _room()
	_t.net.is_host = false
	_t.net.my_slot = 2
	assert_bool(_t.main.propose_rules_automation()).is_true()
	_seat([])
	_t.main._on_network_disconnected()
	await _t.runner.simulate_frames(6)
	assert_bool(_t.main._rules_proposal_pending).override_failure_message("still waiting for a host that is gone").is_false()
	assert_int(_log_count("The connection ended before the rules question was answered — rules stay manual")).is_equal(1)
	_t.main._on_network_command("confirm_rules_automation", {}, 1)   # a late frame changes nothing
	await _t.runner.simulate_frames(6)
	assert_int(_t.main.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)


## The real import door with its own panel; the table's restore lock holds it there (the test downloads no models).
func test_the_question_waits_while_an_army_loads(timeout := 120000) -> void:
	await _room_with_the_import_open()
	_t.main._on_network_command("propose_rules_automation", {}, 2)
	var restore: int = await _t.main.save_manager.begin_restore()
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Loading list"
	army.game_system_abbrev = "gff"
	army.player_id = 1
	_t.main.opr_army_manager.table_system = ""
	_t.main.opr_import_dialog.hide()   # as the form does it: hide, then hand the list to the table, no frame between
	_t.main._on_opr_army_imported(army, 1)
	await _t.runner.simulate_frames(6)
	assert_bool(is_instance_valid(_t.main._army_panel.overlay)).override_failure_message("the import did not open its panel").is_true()
	assert_array(_cards("Turn on automatic rules?")).override_failure_message("a card opened under LOADING ARMY").is_empty()
	await _type(KEY_ENTER)
	assert_int(_sent("confirm_rules_automation")).override_failure_message("Enter answered a question nobody saw").is_equal(0)
	_t.main.save_manager.end_restore(restore)
	var until := Time.get_ticks_msec() + 20000   # the panel is let go at once and still fades out after that
	while _cards("Turn on automatic rules?").is_empty() and Time.get_ticks_msec() < until:
		await _t.runner.simulate_frames(10)
	assert_int(_cards("Turn on automatic rules?").size()).override_failure_message("the question did not follow the panel").is_equal(1)


func _says(card: Node, part: String) -> bool:
	return not card.find_children("*", "Label", true, false).filter(
		func(l: Node) -> bool: return (l as Label).text.contains(part)).is_empty()


## Two proposals under one cover: the first player's waiter must not put its card up for the second player's request.
func test_an_old_waiter_does_not_ask_for_a_new_proposer(timeout := 120000) -> void:
	await _room_with_the_import_open()
	_t.net.player_names = {2: "Anna", 3: "Ben"}
	_seat([2, 3])
	_t.main._on_network_command("propose_rules_automation", {}, 2)
	await _t.runner.simulate_frames(6)
	_seat([3])
	_t.main._on_player_left(2)
	await _t.runner.simulate_frames(6)
	_t.main._on_network_command("propose_rules_automation", {}, 3)
	await _t.runner.simulate_frames(6)
	_t.main.opr_import_dialog.hide()
	await _t.runner.simulate_frames(10)
	var cards := _cards("Turn on automatic rules?")
	assert_int(cards.size()).is_equal(1)
	assert_bool(_says(cards[0], "Ben")).override_failure_message("the card does not name the player who is asking now").is_true()
	assert_bool(_says(cards[0], "Anna")).override_failure_message("the card of the player who left").is_false()


## The relay keeps the guest and pauses the host: the guest's own disconnect handler never runs (the real lobby signal).
func _host_pauses() -> void:
	_t.main.internet_lobby.host_paused.emit()
	await _t.runner.simulate_frames(60)   # an open card fades out


func test_the_hosts_pause_ends_the_guests_own_proposal(timeout := 120000) -> void:
	await _room()
	_t.net.is_host = false
	_t.net.my_slot = 2
	assert_bool(_t.main.propose_rules_automation()).is_true()
	await _host_pauses()
	assert_bool(_t.main._rules_proposal_pending).override_failure_message("still waiting for a paused host").is_false()
	_t.main._on_network_command("confirm_rules_automation", {}, 1)
	await _t.runner.simulate_frames(6)
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("a late confirmation switched the guest alone").is_equal(RulesAutomation.Level.MANUAL)
	assert_int(_log_count("The host's connection dropped before the rules question was answered — rules stay manual")).is_equal(1)


func test_the_hosts_pause_closes_the_guests_card(timeout := 120000) -> void:
	await _room()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.main._on_network_command("propose_rules_automation", {}, 1)
	await _t.runner.simulate_frames(6)
	assert_int(_cards("Turn on automatic rules?").size()).is_equal(1)
	await _host_pauses()
	await _type(KEY_ENTER)
	_assert_the_proposal_is_over("The host's connection dropped before the rules question was answered")
