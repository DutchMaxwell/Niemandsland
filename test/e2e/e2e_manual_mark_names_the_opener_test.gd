extends "res://test/support/real_clicks_suite.gd"
## GF and AoF Core Rules v3.6.1 p. 1, Playing the Game: the player who finished activating first opens the next round. A table of
## two people that is played by hand for a while counts those activations too, whoever marks them: real clicks in the wheel, and
## online the mark that comes from the guest.

const RoundHarness := preload("res://test/support/round_harness.gd")


func _mark(label: String, unit: GameUnit) -> void:
	var pid := int(unit.unit_properties["player_id"])
	if _base_seat(label) == "O" and pid != _local(label):
		_guest.sync_unit_activation(unit.unit_id, true, _t.main.opr_army_manager.current_round)
		await _t.runner.simulate_frames(6)
	for i in 2:   # Automatic: the first click starts the activation, the second ends it
		if unit.is_activated:
			break
		assert_bool(await _right_click_model(unit.models[0].node)).override_failure_message("no wheel on %s" % unit.get_name()).is_true()
		assert_bool(await _pick("toggle_activate")).override_failure_message("no Activate for %s" % unit.get_name()).is_true()
		await _t.runner.simulate_frames(6)
	assert_bool(unit.is_activated).override_failure_message("%s is not activated:\n%s" % [unit.get_name(), "\n".join(_t.lines)]).is_true()


func _automatic(label: String) -> void:
	if _base_seat(label) == "O":
		if _local(label) == 1:
			_t.main._rules_room.yes = {"tok-1": true, "tok-2": true}
			_t.main._settle_rules_room("Rules automation: Automatic (agreed by P1 and P2)")
		else:
			_guest.command_received.emit("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2],
				"line": "Rules automation: Automatic (agreed by P1 and P2)", "line_number": 1}, 1)
	else:
		assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.AUTOMATIC, "Player 1")).is_true()
	await _t.runner.simulate_frames(6)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(RulesAutomation.Level.AUTOMATIC)


func _next_round() -> void:
	var button: Button = (_t.main.get_node("UI/HUD/TopBar") as TopBar).items()["next"]
	assert_bool(button.disabled).override_failure_message("Next Round waits").is_false()
	button.pressed.emit()
	await _t.runner.simulate_frames(2)
	SoloHarness.action_confirm(_t.main).resolve(true)
	await _t.runner.simulate_frames(20)


func test_who_finished_first_opens_after_a_mark_by_hand(label: String, sys: String, first: int, both_by_hand: bool, test_parameters := [
		["H1", "gf", 1, false], ["H1", "aof", 2, false], ["H1", "gf", 2, true],
		["O1", "aof", 1, false], ["O1", "gf", 2, false], ["O1", "aof", 2, true]]) -> void:
	await _boot(label)
	var units := {}
	for pid in [1, 2]:
		units[pid] = _clickable_unit(pid, "Unit %d" % pid, -4.0 if pid == 1 else 4.0, 0.0)
		units[pid].unit_properties["game_system"] = sys
	await _t.runner.simulate_frames(4)
	SoloHarness.turn_to(_t.main, first)
	if not both_by_hand:
		await _mark(label, units[first])
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.MANUAL, "Player 1")).is_true()
	await _t.runner.simulate_frames(4)
	if both_by_hand:
		await _mark(label, units[first])
	await _mark(label, units[3 - first])
	await _automatic(label)
	await _next_round()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).override_failure_message("P%d finished first:\n%s" % [
		first, "\n".join(_t.lines)]).is_equal(first)


## A table in Manual with one unit for each player.
func _by_hand(label: String, sys: String) -> Dictionary:
	await _boot(label)
	var units := {}
	for pid in [1, 2]:
		units[pid] = _clickable_unit(pid, "Unit %d" % pid, -4.0 if pid == 1 else 4.0, 0.0)
		units[pid].unit_properties["game_system"] = sys
	await _t.runner.simulate_frames(4)
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.MANUAL, "Player 1")).is_true()
	SoloHarness.no_autosave(_t.main)
	await _t.runner.simulate_frames(4)
	return units


func _assert_on_turn(pid: int, why: String) -> void:
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).override_failure_message("%s:\n%s" % [why, "\n".join(_t.lines)]).is_equal(pid)


## Back in Automatic in the middle of a round: the player who did not act last is on turn.
func test_after_a_mark_by_hand_the_other_player_is_on_turn(label: String, sys: String, marks: int, test_parameters := [
		["H1", "gf", 1], ["H1", "aof", 2], ["O1", "aof", 1], ["O1", "gf", 2]]) -> void:
	var units := await _by_hand(label, sys)
	for pid in [1, 2]:   # both can still act, so nobody is passed over
		_unit(pid, "Second %d" % pid, 1, -4.0 if pid == 1 else 4.0, 12.0, sys)
	await _mark(label, units[marks])
	await _automatic(label)
	_assert_on_turn(3 - marks, "P%d has acted" % marks)


## Next Round pressed while the table is still played by hand, Automatic only after it.
func test_who_finished_first_opens_a_round_begun_by_hand(label: String, sys: String, first: int, test_parameters := [
		["H1", "gf", 1], ["H1", "aof", 2], ["O1", "aof", 1], ["O1", "gf", 2]]) -> void:
	var units := await _by_hand(label, sys)
	await _mark(label, units[first])
	await _mark(label, units[3 - first])
	await _next_round()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	await _automatic(label)
	_assert_on_turn(first, "P%d finished first" % first)


## A mark that is taken back is no activation: that player is on turn again, whichever table took it back.
func test_a_mark_taken_back_does_not_pass_the_turn(label: String, marks: int, test_parameters := [["H1", 1], ["O1", 1], ["O1", 2]]) -> void:
	var units := await _by_hand(label, "gf")
	var unit: GameUnit = units[marks]
	await _mark(label, unit)
	if label == "O1" and marks == 2:
		_guest.sync_unit_activation(unit.unit_id, false, 0)
	else:
		assert_bool(await _right_click_model(unit.models[0].node)).is_true()
		assert_bool(await _pick("toggle_activate")).is_true()
	await _t.runner.simulate_frames(6)
	assert_bool(unit.is_activated).is_false()
	await _automatic(label)
	_assert_on_turn(marks, "P%d took the mark back" % marks)


## Against the computer nobody asks who acted last, and a computer seat given up later finds no note.
func test_a_table_with_a_computer_seat_keeps_no_note() -> void:
	await _boot("S1")
	var unit := _clickable_unit(1, "Unit 1", -4.0, 0.0)
	_unit(1, "Waiting", 1, -4.0, 12.0)
	var claws := {"name": "Claws", "range_in": 0, "attacks": 1, "count": 1, "rules": []}   # out of reach: nobody falls, the round stays
	_unit(2, "Foe", 1, 20.0, 12.0, "gff", "robot_legions", [], 1, 4, 4, claws)
	await _t.runner.simulate_frames(4)
	SoloHarness.no_autosave(_t.main)
	await _mark("S1", unit)
	SoloHarness.start(_t.main, [])   # the seat is given up
	assert_array(_t.main.save_manager.table_turn_getter.call()).is_equal([TwoHumanTurn.NONE, TwoHumanTurn.NONE])
