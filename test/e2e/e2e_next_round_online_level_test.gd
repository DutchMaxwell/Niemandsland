extends GdUnitTestSuite
## E2E - Next Round follows the rules level of an online room, on both tables and in both directions: an Automatic room holds
## the button until every unit has acted, a Manual one leaves it to the players. The button must not wait for the next
## activation or the next load to learn of the change.

const MANUAL := RulesAutomation.Level.MANUAL
const AUTOMATIC := RulesAutomation.Level.AUTOMATIC
const GUEST := 2

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A room of two players mid-round, nobody has acted; this table is the host's or the guest's.
func _room(host: bool) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = host
	_t.net.my_slot = 1 if host else 2
	_t.net.peer_to_slot = {1: 1, GUEST: 2}
	_t.net.slot_to_peer = {1: 1, 2: GUEST}
	_t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_t.net.human_slots = [2]
	_t.net.connected_peers.assign([GUEST] if host else [1])
	if host:
		_t.net.validated_peers[GUEST] = true
	_t.unit("gff", 1, "Squad 1", 1, 1, -12, 0)
	_t.unit("gff", 2, "Squad 2", 1, 1, 12, 0)
	_t.main._update_round_button()   # as an army import does once the units are on the table


func _receive(type: String, payload: Dictionary = {}) -> void:
	_t.net.command_received.emit(type, payload, GUEST if _t.net.is_host else 1)
	await _t.runner.simulate_frames(3)


func _card() -> PromptCard:
	for card: Node in _t.main.get_children():
		if card is PromptCard and (card as PromptCard).title == "Turn on automatic rules?" and not card.is_queued_for_deletion():
			return card as PromptCard
	return null


func _assert_next_round(live: bool, when: String) -> void:
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("fixture: the level %s" % when) \
		.is_equal(MANUAL if live else AUTOMATIC)
	assert_bool(_t.main.next_round_btn.disabled).override_failure_message(
		"Next Round is %s %s" % ["grey" if live else "live", when]).is_equal(not live)


func _state(level: int, wants: Array = []) -> Dictionary:
	return {"level": level, "wants": wants, "line": ""}


func test_next_round_follows_the_level_at_either_table(timeout := 180000) -> void:
	for host: bool in [true, false]:
		var seat := "at the host's table" if host else "at the guest's table"
		await _room(host)
		if not host:
			await _receive("rules_state", _state(AUTOMATIC))
		assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
		if not host:
			_assert_next_round(false, "%s, its wish is still with the host" % seat)
			await _receive("rules_state", _state(MANUAL))
		_assert_next_round(true, "%s, switched off there" % seat)
		assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).is_true()
		if host:
			assert_int(_t.main.opr_army_manager.rules_automation).is_equal(MANUAL)
			await _receive("rules_wish", {"on": true})
		else:
			await _receive("rules_state", _state(MANUAL, [1]))
			var card := _card()
			assert_object(card).is_not_null()
			if card != null:
				card.ok_button.pressed.emit()
			await _t.runner.simulate_frames(3)
			assert_bool(_t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "rules_wish" and bool(f.p.get("on", false)))).is_true()
			await _receive("rules_state", _state(AUTOMATIC, [1, 2]))
		_assert_next_round(false, "%s, Automatic agreed" % seat)
		if host:
			await _receive("rules_wish", {"on": false})
		else:
			await _receive("rules_state", _state(MANUAL))
		_assert_next_round(true, "%s, switched off at the other table" % seat)
		if host:
			assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).is_true()
			assert_int(_t.main.opr_army_manager.rules_automation).is_equal(MANUAL)
			await _receive("rules_wish", {"on": true})
		else:
			await _receive("rules_state", _state(MANUAL, [1]))
			var card := _card()
			assert_object(card).is_not_null()
			if card != null:
				card.ok_button.pressed.emit()
			await _t.runner.simulate_frames(3)
			await _receive("rules_state", _state(AUTOMATIC, [1, 2]))
		_assert_next_round(false, "%s, the other player's wish agreed" % seat)
		_t.teardown()
		_t = null
