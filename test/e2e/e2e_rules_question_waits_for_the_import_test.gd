extends GdUnitTestSuite
## A question card stands below the army import. While the import is open it would open unseen behind it and take every key,
## so the rules question waits until the import is closed: the host's start question and the guest's confirm card.
## Real: the main scene, the import sheet's own link field, key events through the viewport. The other table is a wire stub.

const SHEET_TEXT := KEY_A

var _t: SkirmishTable


func before_test() -> void:
	RulesAutomation.ui_enabled_override = true


func after_test() -> void:
	RulesAutomation.ui_enabled_override = false
	if _t != null:
		_t.teardown()
	_t = null


## This table in an online room whose other player is seated, Manual, with the army import open and its link field focused.
func _room_with_the_import_open() -> LineEdit:
	_t = await SkirmishTable.boot(self, "O")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var peers: Array[int] = [2]
	_t.net.connected_peers = peers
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
