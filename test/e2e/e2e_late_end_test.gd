extends GdUnitTestSuite
## A guest ends an activation while the host already begins the next round: that End belongs to the round before.
## Real: the main scene, Next Round through its button, the message as the table that acts sends it, the receive door.
## Constructed: both tables are this one. It sends the End as the guest, then goes on as the host.

const GUEST := 2

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## `how`: the players apply the rules themselves, the game applies them, or both play against the computer.
func _table(how: String) -> GameUnit:
	_t = await SkirmishTable.boot(self, "O")
	if how == "computer":
		SoloHarness.start(_t.main, [3], 1)
		_t.unit("gf", 3, "Foe", 3, 1, 0.0, -20.0, {}, [])
	elif how == "by hand":
		_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_t.unit("gf", 1, "Mine", 3, 1, 0.0, 20.0, {}, [])
	var theirs := _t.unit("gf", GUEST, "Theirs", 3, 1, -10.0, 20.0, {}, [])
	_t.seat_guest(30.0)
	return theirs


## What the guest's table tells when `gu` ends. Afterwards this is the host's table again, and it has heard nothing.
func _told_by_the_guest(gu: GameUnit) -> Dictionary:
	_t.net.is_host = false
	_t.net.wire.clear()
	gu.activate(1)
	_t.net.broadcast_unit_activation(gu)
	gu.reset_activation()
	_t.net.is_host = true
	var told: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "rpc" and f["p"]["m"] == "sync_unit_activation")
	assert_int(told.size()).is_equal(1)
	return told[0].duplicate(true)


## Through the door every message of another table comes in.
func _arrives(told: Dictionary) -> void:
	_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, told["p"], told["n"]))


func test_an_end_of_the_round_before_spends_nothing(how: String, test_parameters := [["by hand"], ["computer"]]) -> void:
	var theirs := await _table(how)
	var told := _told_by_the_guest(theirs)
	assert_bool(await _t.confirm_next_round()).override_failure_message("fixture: Next Round is refused").is_true()
	var until := Time.get_ticks_msec() + 15000
	while _t.main.opr_army_manager.current_round == 1 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await RoundHarness.ai_reply_played(_t.main)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	_arrives(told)
	await _t.runner.simulate_frames(10)
	assert_bool(theirs.is_activated).override_failure_message("the End of round 1 spends the unit in round 2\n" + "\n".join(_t.lines)).is_false()


## Two people with automatic rules: the round waits for every unit, so no End can come too late.
func test_with_rules_the_round_waits_for_the_end() -> void:
	await _table("rules")
	assert_bool(await _t.confirm_next_round()).override_failure_message("the round ended before the guest's End").is_false()


## In its own round it counts as before.
func test_an_end_of_this_round_counts(how: String, test_parameters := [["by hand"], ["rules"], ["computer"]]) -> void:
	var theirs := await _table(how)
	if how == "rules":
		RoundHarness.apply_turn_token(_t.main, GUEST)
	_arrives(_told_by_the_guest(theirs))
	await _t.runner.simulate_frames(10)
	assert_bool(theirs.is_activated).override_failure_message("\n".join(_t.lines)).is_true()
