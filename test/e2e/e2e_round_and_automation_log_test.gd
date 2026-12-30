extends GdUnitTestSuite
## A round advance writes one round header, and rules automation announces only a real change.

const MANUAL := RulesAutomation.Level.MANUAL
const AUTOMATIC := RulesAutomation.Level.AUTOMATIC

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func test_a_round_advance_writes_one_round_header() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t._real_net.sync_round_advance()  # the host's broadcast arrives at this table
	await _t.runner.simulate_frames(4)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	var headers := _t.lines.filter(func(l: String) -> bool: return l == "— Round 2 —").size()
	assert_int(headers).override_failure_message("the round header, once: %s" % [_t.lines]).is_equal(1)


func test_an_automation_change_announces_once_and_a_repeat_announces_nothing() -> void:
	_t = await SkirmishTable.boot(self, "H")
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
	assert_int(_t.count("Rules automation: Manual (changed by P1)")).is_equal(1)
	assert_bool(_t.main.set_rules_automation(MANUAL, "P1")).is_true()
	assert_int(_t.count("Rules automation: Manual (changed by P1)")).is_equal(1)
	assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).is_true()
	assert_int(_t.count("Rules automation: Automatic (changed by P1)")).is_equal(1)
	assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).is_true()
	assert_int(_t.count("Rules automation: Automatic (changed by P1)")).is_equal(1)


func test_an_agreed_automatic_level_announces_once() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = false
	_t.main.opr_army_manager.rules_automation = MANUAL
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": "Rules automation: Automatic (agreed by P1 and P2)", "line_number": 1}, 1)
	await _t.runner.simulate_frames(2)
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": ""}, 1)
	await _t.runner.simulate_frames(2)
	assert_int(_t.main.opr_army_manager.rules_automation).is_equal(AUTOMATIC)
	assert_int(_t.count("Rules automation: Automatic (agreed by P1 and P2)")).is_equal(1)
