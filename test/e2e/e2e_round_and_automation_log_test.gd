extends GdUnitTestSuite
## A round advance writes one round header, and rules automation announces only a real change. A room restored into a
## computer game (an AI seat is ticked, so the level is locked Automatic) does not clamp to Manual or announce it.

const MANUAL := RulesAutomation.Level.MANUAL
const AUTOMATIC := RulesAutomation.Level.AUTOMATIC
const GUEST := 2

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## The frames this table sent since `from`, as the wire carries them.
func _frames(from := 0) -> Array:
	var out: Array = []
	for f: Dictionary in _t.net.wire.slice(from):
		if f.t != "rpc":
			out.append({"t": f.t, "p": JSON.parse_string(JSON.stringify(f.p))})
	return out


func _rebuilt(times := 1) -> bool:
	var end := Time.get_ticks_msec() + 12000
	while Time.get_ticks_msec() < end:
		var done := 0
		for f: Dictionary in _t.net.wire:
			if f.t == "rpc" and f.p.m == "sync_peer_busy" and f.p.a == [false]:
				done += 1
		if done >= times:
			await _t.runner.simulate_frames(6)
			return true
		await get_tree().process_frame
	return false


## A guest's table of a computer game (host slot 1, guest slot 2, AI slot 3) at Automatic, ready to be pushed.
func _computer_game_state() -> Dictionary:
	var state: Dictionary = _t.main.save_manager.serialize_game_state()
	state["_host_version"] = _t.net.get_game_version()
	state["turn_state"] = 1
	state["solo_ai_slots"] = [3]
	state["game_state"]["rules_automation"] = AUTOMATIC
	return state


func test_a_round_advance_writes_one_round_header() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t._real_net.sync_round_advance()  # the host's broadcast arrives at this table
	await _t.runner.simulate_frames(4)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	var headers := _t.lines.filter(func(l: String) -> bool: return l == "— Round 2 —").size()
	assert_int(headers).override_failure_message("the round header, once: %s" % [_t.lines]).is_equal(1)


func test_a_computer_game_rejoin_stays_automatic_and_announces_nothing() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = true
	_t.net.peer_to_slot[1] = 1
	_t.net.peer_to_slot[GUEST] = 2
	_t.net.human_slots = [2]
	_t.main.solo_ai_slots = {3: true}
	_t.main.opr_army_manager.rules_automation = AUTOMATIC
	_t.net.peer_version_validated.connect(Callable(_t.main, "_on_peer_version_validated"))
	_t.net._rejoined_peers[GUEST] = true
	_t.net.peer_version_validated.emit(GUEST)
	await _t.runner.simulate_frames(4)
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("the level: %s" % [_t.lines]).is_equal(AUTOMATIC)
	assert_int(_t.count("Rules automation: Manual")).override_failure_message("the announcements: %s" % [_t.lines]).is_zero()
	var syncs := _frames().filter(func(f: Dictionary) -> bool: return f.t == "sync_rules_automation")
	assert_array(syncs).override_failure_message("the sync commands: %s" % [_t.net.wire]).is_empty()


func test_two_computer_game_rejoins_on_the_guest_announce_no_manual() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.human_slots = [1]
	_t.unit("gff", 1, "Mine", 1, 1, -12, 0)
	_t.unit("gff", 2, "Theirs", 1, 1, 12, 0)
	_t.main.solo_ai_slots = {}
	_t.main.opr_army_manager.rules_automation = MANUAL
	var state := _computer_game_state()
	for rejoin in 2:
		_t.net.command_received.emit("sync_game_state", {"state": state.duplicate(true)}, 1)
		assert_bool(await _rebuilt(rejoin + 1)).override_failure_message("the table is never built").is_true()
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("the level: %s" % [_t.lines]).is_equal(AUTOMATIC)
	assert_array(_t.main.solo_ai_slots.keys()).is_equal([3])
	assert_int(_t.count("Rules automation: Manual")).override_failure_message("the announcements: %s" % [_t.lines]).is_zero()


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
	_t.net.command_received.emit("restore_rules_automation", {}, 1)
	await _t.runner.simulate_frames(2)
	_t.net.command_received.emit("restore_rules_automation", {}, 1)
	await _t.runner.simulate_frames(2)
	assert_int(_t.main.opr_army_manager.rules_automation).is_equal(AUTOMATIC)
	assert_int(_t.count("Rules automation: Automatic (agreed by P1 and P2)")).is_equal(1)
