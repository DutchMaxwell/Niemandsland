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
	_t.net.peer_to_slot[1] = 1 if host else 2
	_t.net.peer_to_slot[GUEST] = 2
	_t.net.human_slots = [2]
	_t.unit("gff", 1, "Squad 1", 1, 1, -12, 0)
	_t.unit("gff", 2, "Squad 2", 1, 1, 12, 0)


func _receive(type: String, payload: Dictionary = {}) -> void:
	_t.net.command_received.emit(type, payload, GUEST if _t.net.is_host else 1)
	await _t.runner.simulate_frames(3)


func _assert_next_round(live: bool, when: String) -> void:
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("fixture: the level %s" % when) \
		.is_equal(MANUAL if live else AUTOMATIC)
	assert_bool(_t.main.next_round_btn.disabled).override_failure_message(
		"Next Round is %s %s" % ["grey" if live else "live", when]).is_equal(not live)


func test_next_round_follows_the_level_at_either_table(timeout := 180000) -> void:
	for host: bool in [true, false]:
		var seat := "at the host's table" if host else "at the guest's table"
		await _room(host)
		assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
		_assert_next_round(true, "%s, switched off there" % seat)
		assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).is_true()
		var asked: Dictionary = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "propose_rules_automation").back()
		await _receive("confirm_rules_automation", {"id": asked.p.get("id", 0)})
		_assert_next_round(false, "%s, its own proposal agreed" % seat)
		await _receive("sync_rules_automation", {"level": MANUAL})
		_assert_next_round(true, "%s, switched off at the other table" % seat)
		await _receive("propose_rules_automation")
		for card: Node in _t.main.get_children().filter(func(n: Node) -> bool: return n is PromptCard and n.title == "Turn on automatic rules?"):
			(card as PromptCard).ok_button.pressed.emit()
		await _t.runner.simulate_frames(3)
		_assert_next_round(false, "%s, the other player's proposal agreed" % seat)
		_t.teardown()
		_t = null
