extends GdUnitTestSuite
## A guest ends an activation, or walks, while the host already begins the next round: that End, and that way, belong to the round before.
## Real: the main scene, Next Round through its button, the message as the table that acts sends it, the receive door.
## Constructed: both tables are this one. It sends the End or the walk as the guest, then goes on as the host.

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


## What the guest's table tells of a walk of 5" in round `walked_in`. Afterwards the figure stands where it went, as the guest told while it walked, and
## this is the host's table again: it knows nothing of the way.
func _walked_by_the_guest(gu: GameUnit, walked_in: int) -> Array:
	var node := (gu.models[0] as ModelInstance).node as Node3D
	var from := node.global_position
	var to := from + Vector3(5.0 * SkirmishTable.INCH, 0.0, 0.0)
	_t.net.is_host = false
	_t.net.wire.clear()
	_t.main.opr_army_manager.current_round = walked_in
	await SoloHarness.glide(_t.main, [{"model": gu.models[0], "path": [from, to], "end": to, "radius_m": 0.0125}])
	var told: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "rpc" and f["p"]["m"] in ["sync_unit_property", "sync_move_trails"]) \
		.duplicate(true)
	assert_array(told.map(func(f: Dictionary) -> String: return f["p"]["m"])).is_equal(["sync_unit_property", "sync_move_trails"])
	assert_int(int(told[1]["p"]["a"][3])).is_equal(walked_in)
	_t.main.move_trails.undo_drop(GUEST, gu.unit_id, int(told[1]["p"]["a"][4]))
	gu.unit_properties.erase("moved_round")
	_t.main.opr_army_manager.current_round = 1
	_t.net.is_host = true
	assert_float(node.global_position.distance_to(to)).is_less(0.001)
	assert_float(_t.main.object_manager.spent_move_inches(node)).is_zero()
	return told


## The inches that the rings of a figure show, as key M draws them.
func _rings(node: Node3D) -> Array:
	var rings: MovementRangeController = _t.main.movement_range_controller
	rings.toggle([node])
	var shown: Array = rings._active[node].find_children("*", "Label3D", true, false).map(func(l: Label3D) -> String: return l.text)
	rings.clear(node)
	return shown


## A walk that reaches the host after Next Round takes nothing from the new round: its rings are whole, no way is booked or drawn, and the unit's next
## activation begins where the figure stands. In its own round it counts as before, and also when the host is the one behind.
func test_a_walk_counts_in_its_own_round_only(how: String, walked_in: int, arrives_in: int, test_parameters := [
		["by hand", 1, 2], ["computer", 1, 2], ["by hand", 1, 1], ["computer", 1, 1], ["by hand", 2, 1]]) -> void:
	var theirs := await _table(how)
	_t.main.add_child(_t.net)   # the message looks for the chalk in the tree
	var node := (theirs.models[0] as ModelInstance).node as Node3D
	var whole := _rings(node)
	assert_array(whole).is_not_empty()
	var told: Array = await _walked_by_the_guest(theirs, walked_in)
	var stands := node.global_position
	if arrives_in == 2:
		assert_bool(await _t.confirm_next_round()).override_failure_message("fixture: Next Round is refused").is_true()
		var until := Time.get_ticks_msec() + 15000
		while _t.main.opr_army_manager.current_round == 1 and Time.get_ticks_msec() < until:
			await get_tree().process_frame
		await RoundHarness.ai_reply_played(_t.main)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(arrives_in)
	for message: Dictionary in told:
		_arrives(message)
	await _t.runner.simulate_frames(4)
	var counts := arrives_in <= walked_in
	var ledger: MoveLedger = _t.main.move_trails.ledger
	assert_array([ledger.entries_for_unit(theirs.unit_id).size(), _rings(node) == whole]) \
		.override_failure_message("booked %s, rings %s, whole %s" % [ledger.entries_for_unit(theirs.unit_id), _rings(node), whole]).is_equal([int(counts), not counts])
	assert_float(_t.main.object_manager.spent_move_inches(node)).is_equal_approx(5.0 if counts else 0.0, 0.01)
	assert_vector(node.global_position).is_equal(stands)
	if not counts:
		assert_dict(ledger.round_starts_for_unit(theirs.unit_id, arrives_in)).is_empty()
		assert_bool(CoreActivation.unit_held(theirs, arrives_in)).is_true()
	if how == "computer" and not counts:   # its player begins with it
		_t.net.is_host = false
		_t.net.my_slot = GUEST
		assert_bool(CoreActivation.open_session(_t.main, theirs)).is_true()
		assert_vector(CoreActivation.session_of(theirs).start_pos[0]).is_equal_approx(stands, Vector3.ONE * 0.001)
