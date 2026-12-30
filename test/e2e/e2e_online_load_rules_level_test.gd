extends GdUnitTestSuite
## The host loads a game in an online room. Afterwards both tables play the room's level: Automatic when every person had agreed
## to it before, else Manual; the loaded file's own level does not overrule the room. A load that leaves the room Manual asks the
## host's start question again. Real: the main scene of each seat, one after the other; the guest's table gets the host's frames.

const RoundHarness := preload("res://test/support/round_harness.gd")
const SAVE := "user://online_rules_level.nml"
const MANUAL := RulesAutomation.Level.MANUAL
const AUTOMATIC := RulesAutomation.Level.AUTOMATIC
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const QUESTION := "Play with rules automation?"
const PROPOSAL := "Turn on automatic rules?"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _seat(host: bool, level: int) -> void:
	if _t != null:
		_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(20.0)
	_t.net.is_host = host
	_t.net.my_slot = 1 if host else 2
	_t.net.human_slots = [2 if host else 1]
	if host:
		_t.net.validated_peers[2] = true
	var wants: Array = [1, 2] if level == AUTOMATIC else []
	if host:
		_t.seed_room(wants, level)
	_t.main._apply_rules_state(level, wants, "")


func _level() -> int:
	return _t.main.opr_army_manager.rules_automation


func _unit(called: String) -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == called)[0]


## A file of a game with the units Mine (seat 1) and Theirs (seat 2) at `level`; the computer plays the seats `computer`.
func _file(level: int, computer: Array[int] = []) -> void:
	for seat in 2:
		var unit := _t.unit("gf", seat + 1, ["Mine", "Theirs"][seat], 1, 12, -20.0 + 40.0 * seat, 0.0, BLADE)
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	var before := _level()
	if not computer.is_empty():
		SoloHarness.start(_t.main, computer)
	_t.main.opr_army_manager.rules_automation = level
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.main.opr_army_manager.rules_automation = before
	_t.main.solo_ai_slots = {}


func _lines(part: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(part)).size()


func _cards(title: String) -> Array:
	return _t.main.get_children().filter(func(n: Node) -> bool: return n is PromptCard and (n as PromptCard).title == title and not n.is_queued_for_deletion())


## The frames this table sent since `from`, as the wire carries them.
func _frames(from := 0) -> Array:
	return _t.net.wire.slice(from).filter(func(f: Dictionary) -> bool: return f.t != "rpc").map(func(f: Dictionary) -> Dictionary:
		return {"t": f.t, "p": bytes_to_var(var_to_bytes(f.p))})


func _receive(frames: Array, from_peer: int) -> void:
	for f: Dictionary in frames:
		_t.net.command_received.emit(f.t, f.p, from_peer)


## The guest holds `rules_state` while its table is rebuilt, so the room state lands after the rebuild.
func _receive_built(frames: Array, from_peer: int) -> void:
	_receive(frames.filter(func(f: Dictionary) -> bool: return f.t != "rules_state"), from_peer)
	assert_bool(await _rebuilt()).is_true()
	_receive(frames.filter(func(f: Dictionary) -> bool: return f.t == "rules_state"), from_peer)
	await _t.runner.simulate_frames(2)


func _rebuilt() -> bool:
	var end := Time.get_ticks_msec() + 12000
	while Time.get_ticks_msec() < end:
		if _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_peer_busy" and f.p.a == [false]).size() >= 1:
			await _t.runner.simulate_frames(6)
			return true
		await get_tree().process_frame
	return false


func _turn_frames() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_turn_state").map(
		func(f: Dictionary) -> int: return int(f.p.a[0]))


func _guest_returns() -> void:
	_t.seat_guest(20.0)
	_t.net.validated_peers[2] = true
	_t.net._rejoined_peers[2] = true
	if not _t.net.peer_version_validated.is_connected(Callable(_t.main, "_on_peer_version_validated")):
		_t.net.peer_version_validated.connect(Callable(_t.main, "_on_peer_version_validated"))
	_t.net.peer_version_validated.emit(2)
	await _t.runner.simulate_frames(4)


func _wishes() -> Array:
	return _frames().filter(func(f: Dictionary) -> bool: return f.t == "rules_state")


## `guest`: "here" or "away" (comes back after the load). Whatever the file says: both tables play the room's level, and at the end
## both play Automatic and each side activates a unit in turn.
@warning_ignore("unused_parameter")
func test_both_tables_play_by_the_same_level(agreed: bool, file_level: int, guest: String, test_parameters := [
		[true, AUTOMATIC, "here"], [true, AUTOMATIC, "away"], [false, AUTOMATIC, "here"], [false, AUTOMATIC, "away"],
		[true, MANUAL, "here"], [true, MANUAL, "away"], [false, MANUAL, "here"]]) -> void:
	var before := AUTOMATIC if agreed else MANUAL
	var after := AUTOMATIC if agreed else MANUAL
	await _seat(true, before)
	_file(file_level)
	if guest == "away":
		_t.guest_leaves()
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_int(_level()).override_failure_message("the host's level: %s" % [_t.lines]).is_equal(after)
	if guest == "away":
		assert_array(_cards(QUESTION)).override_failure_message("nobody is there to agree").is_empty()
		await _guest_returns()
		assert_int(_level()).is_equal(after)
	assert_int(_cards(QUESTION).size()).override_failure_message("the start question").is_equal(0 if after == AUTOMATIC else 1)
	if after == MANUAL:
		(_cards(QUESTION)[0] as PromptCard).ok_button.pressed.emit()
		await _t.runner.simulate_frames(2)
		_receive([{"t": "rules_wish", "p": {"on": true}}], 2)
		await _t.runner.simulate_frames(2)
	assert_int(_level()).is_equal(AUTOMATIC)
	var mine := _unit("Mine")
	assert_bool(await _t.start(mine)).is_true()
	await _t.end(mine)
	assert_array(_turn_frames()).override_failure_message("the host passes the turn on: %s" % [_t.lines]).contains([2])
	var frames := _frames()

	await _seat(false, before)
	await _receive_built(frames, 1)
	assert_int(_level()).override_failure_message("the guest's level: %s" % [_t.lines]).is_equal(AUTOMATIC)
	assert_array(_cards(PROPOSAL)).override_failure_message("an agreed room leaves no card").is_empty()
	var theirs := _unit("Theirs")
	assert_bool(await _t.start(theirs)).override_failure_message("the guest acts before its turn").is_false()
	_t.net.turn_state_received.emit(2)
	assert_bool(await _t.start(theirs)).override_failure_message("the guest's turn never comes: %s" % [_t.lines]).is_true()


## The room is Manual and the host has not answered the start question yet: a load does not ask it a second time.
func test_an_open_start_question_is_asked_once() -> void:
	await _seat(true, MANUAL)
	_file(AUTOMATIC)
	SoloHarness.ask_rules_start_question(_t.main)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_int(_level()).is_equal(MANUAL)
	assert_int(_cards(QUESTION).size()).is_equal(1)


func _wait_cards(title: String, count: int) -> void:
	var until := Time.get_ticks_msec() + 5000
	while _cards(title).size() != count and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _t.runner.simulate_frames(2)


## A start question already waiting behind a covering window does not open twice across a load.
func test_a_covered_start_question_opens_once_after_a_load() -> void:
	await _seat(true, MANUAL)
	_file(MANUAL)
	_t.main.opr_import_dialog.show()
	await _t.runner.simulate_frames(4)
	SoloHarness.ask_rules_start_question(_t.main)
	await _t.runner.simulate_frames(4)
	assert_array(_cards(QUESTION)).is_empty()
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_array(_cards(QUESTION)).override_failure_message("a card opened under the cover").is_empty()
	_t.main.opr_import_dialog.hide()
	await _wait_cards(QUESTION, 1)
	assert_int(_cards(QUESTION).size()).override_failure_message("the load left two start questions").is_equal(1)


## The covering window goes while the load is reading: the waiting question and the load's own agree on one card.
func test_a_covered_start_question_and_a_finishing_load_leave_one_card() -> void:
	await _seat(true, MANUAL)
	_file(MANUAL)
	_t.main.opr_import_dialog.show()
	await _t.runner.simulate_frames(4)
	SoloHarness.ask_rules_start_question(_t.main)
	await _t.runner.simulate_frames(4)
	_t.main.opr_import_dialog.hide()
	await SoloHarness.load_file(_t.main, SAVE)
	await _wait_cards(QUESTION, 1)
	assert_int(_cards(QUESTION).size()).override_failure_message("the load left two start questions").is_equal(1)


## The question does not outlive the load when nobody can agree any more: the file names a computer seat, or the guest has left. A player
## who joins while the file is read can open it once more, before the file's computer seats are known.
func test_an_open_start_question_goes_when_nobody_can_agree(why: String, test_parameters := [
		["a computer seat"], ["a computer seat, a player joins during the load"], ["the guest left"]]) -> void:
	await _seat(true, MANUAL)
	var computer: Array[int] = []
	if why != "the guest left":
		computer = [3]
	_file(AUTOMATIC, computer)
	if why.ends_with("during the load"):
		_t.net.validated_peers[3] = true
		_t.net.connected_peers.append(3)
		_t.net.peer_version_validated.connect(Callable(_t.main, "_on_peer_version_validated"))
		_t.main.save_manager.table_replacing.connect(func() -> void: _t.net.peer_version_validated.emit(3))
	else:
		SoloHarness.ask_rules_start_question(_t.main)
		assert_int(_cards(QUESTION).size()).is_equal(1)
	if why == "the guest left":
		_t.guest_leaves()
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_array(_cards(QUESTION)).override_failure_message("the old question stands").is_empty()
	assert_array(_cards(PROPOSAL)).override_failure_message("no automatic-rules card yet").is_empty()
	if why == "the guest left":
		await _guest_returns()
		assert_int(_cards(QUESTION).size()).override_failure_message("asked at the return").is_equal(1)


## A guest who left is not asked through the start card on return when the host's standing yes is already waiting: the guest gets the
## ordinary automatic-rules card. A computer seat closes the start card and records no wish.
func test_a_late_yes_keeps_the_wish(why: String, test_parameters := [["the guest left"], ["a computer seat"]]) -> void:
	await _seat(true, MANUAL)
	SoloHarness.ask_rules_start_question(_t.main)
	if why == "the guest left":
		_t.guest_leaves()
		_t.net.seats_away[2] = Time.get_ticks_msec()
		(_cards(QUESTION)[0] as PromptCard).ok_button.pressed.emit()
		await _t.runner.simulate_frames(2)
		assert_int(_level()).is_equal(MANUAL)
		assert_array(_cards(PROPOSAL)).is_empty()
		await _guest_returns()
		assert_array(_cards(QUESTION)).is_empty()
		var state: Dictionary = _wishes().back().p
		assert_array(state.wants).is_equal([1])
		assert_int(_level()).is_equal(MANUAL)
	else:
		_t.main._on_solo_ai_toggled(true, 3)
		await _t.runner.simulate_frames(2)
		assert_array(_cards(QUESTION)).is_empty()
		assert_array(_wishes().filter(func(f: Dictionary) -> bool: return not f.p.wants.is_empty())).is_empty()


## The file of a solo game, loaded while a friend holds the computer's seat: the friend plays it, on both tables.
func test_a_seat_a_player_holds_is_no_computer_seat(agreed: bool, test_parameters := [[true], [false]]) -> void:
	await _seat(true, AUTOMATIC if agreed else MANUAL)
	_file(AUTOMATIC, [2])
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_dict(_t.main.solo_ai_slots).is_empty()
	assert_int(_level()).is_equal(AUTOMATIC if agreed else MANUAL)
	assert_int(_cards(QUESTION).size()).is_equal(0 if agreed else 1)
	if not agreed:
		(_cards(QUESTION)[0] as PromptCard).ok_button.pressed.emit()
		await _t.runner.simulate_frames(2)
		_receive([{"t": "rules_wish", "p": {"on": true}}], 2)
		await _t.runner.simulate_frames(2)
	var mine := _unit("Mine")
	assert_bool(await _t.start(mine)).override_failure_message("%s" % [_t.lines]).is_true()
	await _t.end(mine)
	assert_array(_turn_frames()).override_failure_message("the friend's turn: %s" % [_t.lines]).contains([2])
	var frames := _frames()
	await _seat(false, AUTOMATIC if agreed else MANUAL)
	await _receive_built(frames, 1)
	assert_dict(_t.main.solo_ai_slots).is_empty()
	assert_int(_level()).override_failure_message("a Manual table lets anybody start").is_equal(AUTOMATIC)
	_t.net.turn_state_received.emit(2)
	assert_bool(await _t.start(_unit("Theirs"))).override_failure_message("%s" % [_t.lines]).is_true()


## While the host's file is being read, a new player joins who never agreed, or the guest switches to Manual: the file does not bring
## Automatic back.
func test_a_change_during_the_load_counts(how: String, test_parameters := [["a new player joins"], ["the guest switches to Manual"]]) -> void:
	await _seat(true, AUTOMATIC)
	_file(AUTOMATIC)
	_t.net.peer_version_validated.connect(Callable(_t.main, "_on_peer_version_validated"))
	_t.main.save_manager.table_replacing.connect(func() -> void:
		if how == "a new player joins":
			_t.net.validated_peers[3] = true
			_t.net.connected_peers.append(3)
			_t.net.peer_version_validated.emit(3)
		else:
			_receive([{"t": "rules_wish", "p": {"on": false}}], 2))
	var before := _t.net.wire.size()
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_int(_level()).override_failure_message("%s" % [_t.lines]).is_equal(MANUAL)
	assert_array(_frames(before).filter(func(f: Dictionary) -> bool: return f.t == "restore_rules_automation")).is_empty()
	assert_int(_cards(QUESTION).size()).override_failure_message("somebody already wants Automatic" if how == "a new player joins" else "the room is Manual").is_equal(0 if how == "a new player joins" else 1)


## The players take the level back while the guest's table is still being built: it stays Manual.
func test_manual_during_the_rebuild_stays_manual() -> void:
	await _seat(true, AUTOMATIC)
	_file(AUTOMATIC)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	_receive([{"t": "rules_wish", "p": {"on": false}}], 2)
	await _t.runner.simulate_frames(2)
	var frames := _frames()
	await _seat(false, AUTOMATIC)
	await _receive_built(frames, 1)
	assert_int(_level()).is_equal(MANUAL)


## The file names its own computer seats: the guest's table has to know them too, or its player waits for a turn that never comes.
func test_the_guest_learns_the_computer_seats_of_the_file() -> void:
	await _seat(true, AUTOMATIC)
	_file(AUTOMATIC, [3])
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_array(_t.main.solo_ai_slots.keys()).is_equal([3])
	assert_array(_cards(QUESTION)).is_empty()
	var frames := _frames()
	await _seat(false, AUTOMATIC)
	_receive(frames, 1)
	assert_bool(await _rebuilt()).is_true()
	assert_array(_t.main.solo_ai_slots.keys()).is_equal([3])


## The host loads a second file while the guest still builds the first one: only the second is built, and its computer seats count.
func test_the_second_of_two_loads_names_the_computer_seats() -> void:
	await _seat(true, AUTOMATIC)
	_file(AUTOMATIC, [3])
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	var first: Dictionary = _frames().filter(func(f: Dictionary) -> bool: return f.t == "sync_game_state")[0]
	assert_array(first.p.state.solo_ai_slots).has_size(1)
	var second := first.duplicate(true)
	second.p.state.merge({"solo_ai_slots": [], "game_units": [], "objects": [], "attempt": first.p.state.attempt + 1}, true)
	second.p.state.table_number[1] += 1
	await _seat(false, AUTOMATIC)
	_receive([first, second], 1)
	assert_bool(await _rebuilt()).is_true()   # said once: the older table is given up, only the newest one is built
	assert_dict(_t.main.solo_ai_slots).is_empty()


## A guest comes back while nobody is on turn yet (the round start is still open at the host's table): it does not take seat 1 for the
## side on turn.
func test_a_returning_guest_sees_that_nobody_is_on_turn() -> void:
	await _seat(true, AUTOMATIC)
	_file(AUTOMATIC)
	await _guest_returns()
	var frames := _frames()
	for f: Dictionary in frames:
		if f.t == "sync_game_state":
			f.p.state.turn_state = 0
	await _seat(false, AUTOMATIC)
	_receive(frames, 1)
	assert_bool(await _rebuilt()).is_true()
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).is_zero()


## A failed return leaves the table as a copy. The player stays, opens a local game, and the switch works again.
func test_a_failed_return_then_a_local_load_has_a_live_switch() -> void:
	await _seat(false, MANUAL)
	_t.main._add_rules_toggle()
	_file(MANUAL)
	_t.main.internet_lobby.host_paused.emit()
	_t.main._on_relay_reconnect_failed("room gone")
	var until := Time.get_ticks_msec() + 5000
	while not _t.press_button("Stay") and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _t.runner.simulate_frames(4)
	assert_bool(_t.main.copy_refuses()).override_failure_message("the failed return left no copy to stay on: %s" % [_t.lines]).is_true()
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_bool(_t.main._rules_switch.disabled).override_failure_message("the switch stayed disabled after a local load").is_false()
	assert_bool(_t.main.set_rules_automation(AUTOMATIC, "P1")).override_failure_message("a local game could not turn rules automation on").is_true()
	assert_int(_level()).is_equal(AUTOMATIC)


## Two numbered full-table pushes: the wish result held in the first is superseded by the second, then the host's later
## settlement arrives. One line, Manual, no wants; without carry-forward on the later settlement the line is lost.
func test_a_later_settlement_carries_the_line_past_two_numbered_pushes() -> void:
	await _seat(true, AUTOMATIC)
	_file(MANUAL)
	_t.net.command_received.emit("rules_wish", {"on": false}, 2)
	await _t.runner.simulate_frames(2)
	var wish_state: Dictionary = _frames().filter(func(f: Dictionary) -> bool: return f.t == "rules_state").back().p.duplicate(true)
	assert_str(str(wish_state["line"])).is_equal("Rules automation: Manual (changed by P2)")
	assert_int(int(wish_state["line_number"])).is_equal(1)
	var from := _t.net.wire.size()
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	var first: Dictionary = _frames(from).filter(func(f: Dictionary) -> bool: return f.t == "sync_game_state")[0]
	var second_state: Dictionary = first.p.state.duplicate(true)
	second_state["attempt"] = int(second_state.get("attempt", 0)) + 1
	second_state["table_number"] = [str(second_state["table_number"][0]), int(second_state["table_number"][1]) + 1]
	var second := {"t": "sync_game_state", "p": {"state": second_state}}
	var settled_from := _t.net.wire.size()
	_t.main._settle_rules_room()
	var later: Dictionary = _frames(settled_from).filter(func(f: Dictionary) -> bool: return f.t == "rules_state").back()

	await _seat(false, AUTOMATIC)
	_t.net.table_rebuilding = _t.main.save_manager.is_restore_in_flight
	_t.net._on_raw_command(1, MPCommand.encode("sync_game_state", 1, first.p))
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 2, wish_state))
	_t.net._on_raw_command(1, MPCommand.encode("sync_game_state", 3, second.p))
	_t.net._on_raw_command(1, MPCommand.encode("rules_state", 4, later.p))
	assert_bool(await _rebuilt()).is_true()
	_t.net.hand_out_held()
	await _t.runner.simulate_frames(4)
	assert_int(_level()).is_equal(MANUAL)
	assert_array(_t.main._room_wants).is_empty()
	assert_int(_lines("Rules automation:")).override_failure_message("the later settlement lost the one line: %s" % [_t.lines]).is_equal(1)
	assert_int(_lines("Rules automation: Manual (changed by P2)")).override_failure_message("the later settlement lost the line: %s" % [_t.lines]).is_equal(1)


## Player 2 was handed the turn by Coordinate when the host saved. `computer`: both play against the computer — the host
## holds the pair's reply behind player 2's receiver; at the guest ending that receiver gives 0 local replies and sends 1
## End, and delivering that End to the host with the same loaded state gives 1 reply (and none for 2 s), after which player
## 1's own activation earns its reply. Without host-owned replies, half (b) gives 0 host replies. Without a computer player
## 2's unit is next on both tables. `rejoin`: no load, player 2's link was lost after the hand-off and the host sends its table again.
func test_the_second_players_hand_off_survives(computer: bool, rejoin: bool, test_parameters := [[true, false], [false, false], [false, true]]) -> void:
	await _seat(true, AUTOMATIC)
	if computer:
		_foes_and_later()
	if rejoin:
		_t.unit("gf", 2, "Third", 1, 12, 26.0, 12.0, BLADE)
	_unit_file_with_hand_off("Theirs", computer)
	if rejoin:
		await _guest_returns()
	else:
		await SoloHarness.load_file(_t.main, SAVE)
		await _t.runner.simulate_frames(4)
	var frames := _frames()
	if computer:
		assert_int(_foes_done()).override_failure_message("the host answered before the hand-off: %s" % [_t.lines]).is_zero()
		assert_bool(_unit("Theirs").was_activated_via_coordinate()).override_failure_message("the hand-off lapsed: %s" % [_t.lines]).is_true()
	elif not rejoin:
		assert_bool(await _t.start(_unit("Mine"))).override_failure_message("player 1 acts before the hand-off: %s" % [_t.lines]).is_false()

	await _seat(false, AUTOMATIC)
	_t.net.human_slots = [] if computer else [1]
	_receive(frames, 1)
	assert_bool(await _rebuilt()).is_true()
	if computer:
		# (a) Guest table: 0 local replies and 1 End to the host.
		_t.net.wire.clear()
		var theirs := _unit("Theirs")
		assert_bool(await _t.start(theirs)).is_true()
		await _t.end(theirs)
		await get_tree().create_timer(2.0).timeout
		assert_int(_foes_done()).override_failure_message("the guest ran the computer locally: %s" % [_t.lines]).is_zero()
		var ends := _t.net.wire.filter(func(f: Dictionary) -> bool:
			return f.t == "rpc" and f.p.m == "sync_unit_activation" and f.p.a[0] == theirs.unit_id and bool(f.p.a[1]))
		assert_int(ends.size()).override_failure_message("the guest did not send one End to the host").is_equal(1)
		var end_args: Array = (ends[0].p.a as Array).duplicate(true)
		# (b) Host table with the same loaded state: delivering the guest's End earns 1 reply for the pair (none for 2 s),
		# and player 1's own activation afterwards earns 1 more. Without host-owned replies, half (b) gives 0 replies.
		await _seat(true, AUTOMATIC)
		await SoloHarness.load_file(_t.main, SAVE)
		await _t.runner.simulate_frames(4)
		assert_int(_foes_done()).is_zero()
		_t.net.callv("sync_unit_activation", end_args)
		assert_bool(await _until(func() -> bool: return _foes_done() > 0)) \
			.override_failure_message("the host did not answer the pair: %s" % [_t.lines]).is_true()
		await get_tree().create_timer(2.0).timeout
		assert_int(_foes_done()).override_failure_message("the reply to the pair: %s" % [_t.lines]).is_equal(1)
		await SoloHarness.human_activation(_t.main, _unit("Mine"))
		assert_int(_foes_done()).override_failure_message("the reply to player 1: %s" % [_t.lines]).is_equal(2)
	else:
		if rejoin:
			_t.net.turn_state_received.emit(2)
			assert_bool(await _t.start(_unit("Third"))).override_failure_message("another unit goes first: %s" % [_t.lines]).is_false()
		assert_bool(await _t.start(_unit("Theirs"))).override_failure_message("player 2 waits for its own turn: %s" % [_t.lines]).is_true()


## The same, but the hand-off is player 1's: the returning guest waits for that unit, and then has its own turn.
func test_a_returning_guest_waits_for_player_1s_hand_off() -> void:
	await _seat(true, AUTOMATIC)
	_unit_file_with_hand_off("Mine", false)
	await _guest_returns()
	var frames := _frames()
	await _seat(false, AUTOMATIC)
	_receive(frames, 1)
	assert_bool(await _rebuilt()).is_true()
	assert_bool(await _t.start(_unit("Theirs"))).override_failure_message("the guest acts first: %s" % [_t.lines]).is_false()
	_t.net.sync_unit_activation(_unit("Mine").unit_id, true, _t.main.opr_army_manager.current_round)
	_t.net.turn_state_received.emit(2)
	assert_bool(await _t.start(_unit("Theirs"))).override_failure_message("the hand-off never ends: %s" % [_t.lines]).is_true()


## Player 2's unit was handed the turn and has acted: its mark is still there, but the computer owes nothing for it.
## (a) Guest ends Later -> 0 local replies and 1 End to the host. (b) Delivering that End to the host with the same loaded
## state earns 1 reply (not 2) and none for 2 s. Without host-owned replies, half (b) gives 0 host replies.
func test_a_receiver_that_has_acted_adds_no_reply() -> void:
	await _seat(true, AUTOMATIC)
	_foes_and_later()
	_unit_file_with_hand_off("Theirs", true)
	_unit("Theirs").is_activated = true
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	var frames := _frames()
	await _seat(false, AUTOMATIC)
	_t.net.human_slots = []
	_receive(frames, 1)
	assert_bool(await _rebuilt()).is_true()
	assert_bool(_unit("Theirs").was_activated_via_coordinate()).is_true()
	_t.net.wire.clear()
	var later := _unit("Later")
	assert_bool(await _t.start(later)).is_true()
	await _t.end(later)
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("the guest ran the computer locally: %s" % [_t.lines]).is_zero()
	var ends := _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m == "sync_unit_activation" and f.p.a[0] == later.unit_id and bool(f.p.a[1]))
	assert_int(ends.size()).override_failure_message("the guest did not send one End to the host").is_equal(1)
	var end_args: Array = (ends[0].p.a as Array).duplicate(true)
	await _seat(true, AUTOMATIC)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)
	assert_int(_foes_done()).is_zero()
	_t.net.callv("sync_unit_activation", end_args)
	assert_bool(await _until(func() -> bool: return _foes_done() > 0)) \
		.override_failure_message("the host did not answer: %s" % [_t.lines]).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("the replies to one activation: %s" % [_t.lines]).is_equal(1)


## Player 2 picked, lost its link and is back. It takes its bearer's activation back: the hand-off is gone at both tables.
func test_a_returning_guests_undo_cancels_its_hand_off() -> void:
	await _seat(true, AUTOMATIC)
	for i in 3:
		var unit := _t.unit("gff", 2, ["Leader", "Scout", "Third"][i], 1, 1, 20.0 + 4.0 * i, 12.0, BLADE, ["Coordinate"] if i == 0 else [])
		unit.unit_properties["faction_folder"] = "human_defense_force"
	_unit("Third").is_activated = true
	_file(AUTOMATIC)
	_stand()
	SoloHarness.turn_token(_t.main, 2)
	_receive([{"t": "coordinate_activation", "p": {"unit": _unit("Leader").unit_id, "receiver": _unit("Scout").unit_id, "round": 1}}], 2)
	assert_bool(_unit("Scout").was_activated_via_coordinate()).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	await _guest_returns()
	var frames := _frames()
	_t.net.sync_unit_activation(_unit("Leader").unit_id, false, 0)   # what the guest's undo sends
	assert_array([SoloHarness.coordinate_hold(_t.main), _unit("Scout").was_activated_via_coordinate()]).is_equal([0, false])

	await _seat(false, AUTOMATIC)
	_receive(frames, 1)
	assert_bool(await _rebuilt()).is_true()
	_t.main.radial_menu_controller.card_toggle_activation(_unit("Third"))
	assert_int(SoloHarness.coordinate_hold(_t.main)).override_failure_message("another unit's undo: %s" % [_t.lines]).is_not_zero()
	_t.main.radial_menu_controller.card_toggle_activation(_unit("Leader"))
	assert_array([SoloHarness.coordinate_hold(_t.main), _unit("Scout").was_activated_via_coordinate()]).override_failure_message("the bearer's undo: %s" % [_t.lines]).is_equal([0, false])


func _foes_and_later() -> void:
	for i in 3:   # 20" from everybody: their replies reach nobody
		_t.unit("gf", 3, "Foe%d" % i, 1, 12, 0.0, 12.0 * i - 12.0, BLADE)
	_t.unit("gf", 2, "Later", 1, 12, 20.0, 12.0, BLADE)


func _stand() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			if model.node.get_parent() != _t.main.object_manager:
				model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")


func _unit_file_with_hand_off(called: String, computer: bool) -> void:
	_file(AUTOMATIC)
	_unit(called).mark_activated_via_coordinate()
	_stand()
	if computer:
		SoloHarness.start(_t.main, [3])
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


func _foes_done() -> int:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return u.get_name().begins_with("Foe") and u.is_activated).size()


func _until(ready: Callable, limit_ms := 12000) -> bool:
	var end := Time.get_ticks_msec() + limit_ms
	while not ready.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return ready.call()
