extends GdUnitTestSuite
## A file saved when the computer is the next to act is loaded: the computer takes its turn, once, and only when it really is next.
## Real: the main scene, the file through the Load dialog's hand-over. `fresh` = a table that has not played yet, as after the game's start.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SAVE := "user://owed_activation.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _unit(called: String) -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == called)[0]


## Round 2: Mine and two units of the computer's, too far apart to fight.
func _board(player_done: bool, rules: Array = [], sys := "gf") -> GameUnit:
	_t = await SkirmishTable.boot(self, "S")
	for i in 2:
		_t.unit(sys, 2, "Foe%d" % i, 1, 12, 20.0, 12.0 * i, BLADE)
	var mine := _t.unit(sys, 1, "Mine", 1, 12, -20.0, 0.0, BLADE, rules)
	mine.is_activated = player_done
	_t.main.opr_army_manager.current_round = 2
	return mine


## The models stand where a file's models stand, so that the save holds them.
func _stand() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")


## `replies` below zero: the file of an older version, which does not say what the computer owes.
func _save(replies: int) -> void:
	_stand()
	_t.main.opr_army_manager.rule_state["pending_replies"] = replies
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	if replies < 0:
		var file: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
		assert_bool(file.game_state.rule_state.erase("pending_replies")).is_true()
		FileAccess.open(SAVE, FileAccess.WRITE).store_string(JSON.stringify(file))
	_t.main.opr_army_manager.rule_state["pending_replies"] = 0


## Returns how many lines the log held before the load.
func _load(fresh := false, instant := true) -> int:
	if fresh:
		_t.teardown()
		_t = await SkirmishTable.boot(self, "H", false)
		assert_object(_t.main.solo_controller).is_null()
	var said := _t.lines.size()
	if not instant:   # an instant table asks nobody who acts next
		SoloHarness.instant(_t.main, false)
	await SoloHarness.load_file(_t.main, SAVE)
	return said


func _foes_done() -> int:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return u.get_name().begins_with("Foe") and u.is_activated).size()


func _until(ready: Callable, limit_ms := 12000) -> bool:
	var end := Time.get_ticks_msec() + limit_ms
	while not ready.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return ready.call()


## `replies` = what the computer still owes. The player has a unit left: one reply. The player is done: the computer plays all it has left,
## and only then round 3 begins.
func test_the_computer_takes_the_turn_that_is_due(fresh: bool, player_done: bool, replies: int, test_parameters := [
		[false, false, 1], [true, false, 1], [false, true, 1], [true, true, 1], [false, true, 0], [true, true, 0], [true, true, -1]]) -> void:
	await _board(player_done)
	_save(replies)
	var said := await _load(fresh)
	var text := func() -> String: return "\n".join(_t.lines.slice(said))
	if not player_done:
		assert_bool(await _until(func() -> bool: return _foes_done() > 0)).override_failure_message("the computer never plays:\n" + text.call()).is_true()
		await get_tree().create_timer(2.0).timeout
		assert_int(_foes_done()).override_failure_message("one reply:\n" + text.call()).is_equal(1)
		assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
		return
	assert_bool(await _until(func() -> bool: return _t.main.opr_army_manager.current_round == 3)) \
		.override_failure_message("the round never ends:\n" + text.call()).is_true()
	var acted := []
	for line: String in _t.lines.slice(said):
		if line.begins_with("Round 3 begins"):
			break
		for foe in ["Foe0", "Foe1"]:
			if line.begins_with(foe + " ") and foe not in acted:
				acted.append(foe)
	assert_int(acted.size()).override_failure_message("both act in round 2:\n" + text.call()).is_equal(2)


## It is the player's turn, or the player is asked where its last unit arrives, or the armies still deploy, or the last round is played out: nobody acts by itself, and no round is settled again.
func test_a_load_starts_no_turn_that_is_not_due(when: String, fresh: bool, test_parameters := [
		["own turn", false], ["own turn", true], ["old file", true], ["arrival asked", false], ["arrival asked", true], ["deploying", false], ["deploying", true], ["game over", false], ["game over", true]]) -> void:
	var mine := await _board(when in ["deploying", "game over"])
	if when == "arrival asked":
		mine.unit_properties["ambush_reserve"] = true
	if when == "deploying":
		_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	elif when == "game over":
		_t.main.opr_army_manager.current_round = 4
		for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
			unit.is_activated = true
	_save(-1 if when == "old file" else 0)
	var done := _foes_done()
	var said := await _load(fresh)
	await get_tree().create_timer(3.0).timeout
	assert_int(_foes_done()).is_equal(done)
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool:   # the opponent's name and the list of rules may be told
		return not l.begins_with("NACHTMAHR (") and not l.begins_with("Rules the engine applies"))).is_empty()
	assert_str(_t.main.next_round_btn.text).is_equal("End Round 4" if when == "game over" else "Next Round → 3")


## The player kept its last unit waiting and the computer has begun: the rest of the round is the computer's.
func test_a_unit_that_keeps_waiting_does_not_hold_the_computer() -> void:
	var mine := await _board(false)
	mine.unit_properties["ambush_reserve"] = true
	_unit("Foe0").is_activated = true
	_save(0)
	var said := await _load()
	assert_bool(await _until(func() -> bool: return _t.main.opr_army_manager.current_round == 3)) \
		.override_failure_message("the computer stops:\n" + "\n".join(_t.lines.slice(said))).is_true()


## Coordinate: the unit that was handed the turn acts before the computer replies, also when the file is loaded in between.
func test_the_coordinated_unit_acts_first(fresh: bool, test_parameters := [[false], [true]]) -> void:
	var mine := await _board(false, ["Coordinate"], "gff")
	mine.unit_properties["faction_folder"] = "human_defense_force"
	var friend := _t.unit("gff", 1, "Friend", 1, 12, -20.0, 6.0, BLADE)
	_t.unit("gff", 1, "Other", 1, 12, -20.0, -12.0, BLADE)   # the player has a turn left afterwards: one reply, not the rest of the army
	SoloHarness.instant(_t.main, false)   # an instant table lets the hand-off go unused
	await _t.prepare_pick(friend)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == mine)) \
		.override_failure_message("no offer: %s" % [_t.lines]).is_true()
	assert_bool(await SoloHarness.click_target(_t.main, friend)).is_true()
	assert_bool(friend.was_activated_via_coordinate()).is_true()
	assert_int(_foes_done()).is_zero()
	SoloHarness.instant(_t.main)
	_save(1)
	var said := await _load(fresh)
	await get_tree().create_timer(3.0).timeout
	assert_int(_foes_done()).override_failure_message("the computer acts first:\n" + "\n".join(_t.lines.slice(said))).is_zero()
	friend = _unit("Friend")
	assert_bool(await _t.start(friend)).is_true()
	(func() -> void: await _t.end(friend)).call()
	assert_bool(await _until(func() -> bool: return _foes_done() > 0)).override_failure_message("no reply:\n" + "\n".join(_t.lines.slice(said))).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("one reply:\n" + "\n".join(_t.lines.slice(said))).is_equal(1)


## The player takes the unit that handed the turn on back before the chosen one begins, also in a loaded game: the hand-off is gone and
## the computer owes nothing for it. Then both units act as any other, with one reply each.
func test_a_hand_off_taken_back_is_gone(loaded: bool, test_parameters := [[false], [true]]) -> void:
	var mine := await _board(false, ["Coordinate"], "gff")
	mine.unit_properties["faction_folder"] = "human_defense_force"
	var friend := _t.unit("gff", 1, "Friend", 1, 12, -20.0, 6.0, BLADE)
	_t.unit("gff", 1, "Other", 1, 12, -20.0, -12.0, BLADE)
	SoloHarness.instant(_t.main, false)
	await _t.prepare_pick(friend)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == mine)) \
		.override_failure_message("no offer: %s" % [_t.lines]).is_true()
	assert_bool(await SoloHarness.click_target(_t.main, friend)).is_true()
	SoloHarness.instant(_t.main)
	if loaded:
		_save(1)
		await _load()
		mine = _unit("Mine")
		friend = _unit("Friend")
	assert_bool(friend.was_activated_via_coordinate()).is_true()

	_t.main.radial_menu_controller.card_toggle_activation(mine)
	await get_tree().create_timer(2.0).timeout
	assert_bool(mine.is_activated).is_false()
	assert_bool(friend.was_activated_via_coordinate()).override_failure_message("the mark stays").is_false()
	assert_int(_foes_done()).override_failure_message("a reply to nothing:\n" + "\n".join(_t.lines)).is_zero()
	for unit: GameUnit in [friend, mine]:
		var done := _foes_done()
		assert_bool(await _t.start(unit)).is_true()
		(func() -> void: await _t.end(unit)).call()
		await _until(func() -> bool: return _foes_done() > done)
		await get_tree().create_timer(2.0).timeout
		assert_int(_foes_done()).override_failure_message("one reply to %s:\n%s" % [unit.get_name(), "\n".join(_t.lines)]).is_equal(done + 1)
	assert_int(_t.count("Coordinate: hand-off cancelled")).is_equal(1)


## Players 1 and 2 against the computer. Player 1 is done and player 2 has a unit left: the computer plays what it owes and no more, and
## the round stays open. "play": player 1's last unit acts at the table. "spent": the same, with the computer's units all done.
## With both players done it plays all it has left, and round 3 begins.
func test_the_computer_waits_for_the_second_player(how: String, second_done: bool, owed: int, test_parameters := [
		["load", false, 0], ["load", false, 1], ["fresh", false, 0], ["fresh", false, 1], ["play", false, 1], ["spent", false, 0], ["load", true, 0]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3])
	_t.seat_guest(20.0)
	for i in 3:
		_t.unit("gf", 3, "Foe%d" % i, 1, 12, 20.0, 12.0 * i, BLADE).is_activated = how == "spent"
	var first := _t.unit("gf", 1, "First", 1, 12, -20.0, 0.0, BLADE)
	_t.unit("gf", 2, "Second", 1, 12, -20.0, 12.0, BLADE).is_activated = second_done
	_t.main.opr_army_manager.current_round = 2
	var done := _foes_done()
	var said := _t.lines.size()
	if how in ["play", "spent"]:
		await SoloHarness.human_activation(_t.main, first)
	else:
		first.is_activated = true
		_save(owed)
		if how == "fresh":
			_t.teardown()
			_t = await SkirmishTable.boot(self, "O", false)
			_t.seat_guest(20.0)
		said = await _load()
	if second_done:
		assert_bool(await _until(func() -> bool: return _t.main.opr_army_manager.current_round == 3)) \
			.override_failure_message("the round never ends:\n" + "\n".join(_t.lines.slice(said))).is_true()
		return
	await _until(func() -> bool: return _foes_done() > done, 6000 if owed > 0 else 0)
	await get_tree().create_timer(3.0).timeout
	var text := "\n".join(_t.lines.slice(said))
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the round closes over player 2:\n" + text).is_equal(2)
	assert_int(_foes_done() - done).override_failure_message("the computer owes %d:\n%s" % [owed, text]).is_equal(owed)
	assert_str(text).override_failure_message("player 2 has a unit on the table:\n" + text).not_contains("Only embarked passengers")


## Co-op: the host said yes to the other player's Coordinate, and the file is saved and loaded before that player's next unit acts. The
## computer waits for that unit and then replies once.
func test_the_other_players_coordinated_unit_acts_first(fresh: bool, test_parameters := [[false], [true]]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3])
	_t.seat_guest(20.0)
	for i in 3:
		_t.unit("gff", 3, "Foe%d" % i, 1, 12, 20.0, 12.0 * i, BLADE)
	for i in 2:   # each player has a turn left afterwards: one reply, not the rest of the army
		_t.unit("gff", 1 + i, "Other%d" % i, 1, 12, -20.0, -12.0 * (i + 1), BLADE)
	var bearer := _t.unit("gff", 2, "Bearer", 1, 12, -20.0, 0.0, BLADE, ["Coordinate"])
	bearer.unit_properties["faction_folder"] = "human_defense_force"
	var friend := _t.unit("gff", 2, "Friend", 1, 12, -20.0, 6.0, BLADE)
	_t.main.opr_army_manager.current_round = 2
	_t.net.command_received.emit("coordinate_activation", {"unit": bearer.unit_id, "receiver": friend.unit_id, "round": 2}, 2)
	await _t.runner.simulate_frames(10)
	assert_bool(friend.was_activated_via_coordinate()).override_failure_message("fixture: the host says no: %s" % [_t.lines]).is_true()
	assert_int(_foes_done()).override_failure_message("fixture: %s" % [_t.lines]).is_zero()
	_stand()
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	if fresh:
		_t.teardown()
		_t = await SkirmishTable.boot(self, "O", false)
		_t.seat_guest(20.0)
	var said := await _load()
	await get_tree().create_timer(3.0).timeout
	assert_int(_foes_done()).override_failure_message("the computer acts first:\n" + "\n".join(_t.lines.slice(said))).is_zero()
	_t.net._on_raw_command(2, MPCommand.encode("rpc", 1, {"m": "sync_unit_activation", "a": [_unit("Friend").unit_id, true, 2]}, _t.net.table_number.wire()))
	assert_bool(await _until(func() -> bool: return _foes_done() > 0)).override_failure_message("no reply:\n" + "\n".join(_t.lines.slice(said))).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("one reply:\n" + "\n".join(_t.lines.slice(said))).is_equal(1)


## Coordinate on the computer's side: the file is saved while the unit that was handed the turn acts. After the load that unit acts, once,
## and the player's next unit gets its reply.
func test_the_computers_coordinated_unit_acts_again_once(fresh: bool, test_parameters := [[false], [true]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	for i in 3:   # whichever of the first two acts first hands over to the other
		var foe := _t.unit("gff", 2, "Foe%d" % i, 1, 12, 20.0, [0.0, 2.5, 30.0][i], BLADE, ["Coordinate"] if i < 2 else [])
		foe.unit_properties["faction_folder"] = "human_defense_force"
		foe.is_shaken = i == 2   # it acts last
	for i in 3:
		_t.unit("gff", 1, "Mine%d" % i, 1, 12, -20.0, 12.0 * i, BLADE)
	_t.main.opr_army_manager.current_round = 2
	_stand()
	var saved := [""]
	_t.main.battle_log.entry_added.connect(func(_e: Variant) -> void:
		var acting := str(_t.main.save_manager.activation_unit)
		if saved[0] == "" and acting != "" and _unit(acting).was_activated_via_coordinate():
			saved[0] = acting
			assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK))
	await SoloHarness.human_activation(_t.main, _unit("Mine0"))
	assert_str(saved[0]).override_failure_message("no hand-over: %s" % [_t.lines]).is_not_empty()
	assert_int(_foes_done()).is_equal(2)
	var said := await _load(fresh)
	assert_bool(await _until(func() -> bool: return _unit(saved[0]).is_activated)) \
		.override_failure_message("the computer waits for its own unit:\n" + "\n".join(_t.lines.slice(said))).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("\n".join(_t.lines.slice(said))).is_equal(2)
	assert_int(_t.lines.slice(said).filter(func(l: String) -> bool: return l.begins_with(saved[0] + ": the activation restarts")).size()).is_equal(1)
	await SoloHarness.human_activation(_t.main, _unit("Mine1"))
	assert_bool(await _until(func() -> bool: return _foes_done() == 3)).override_failure_message("\n".join(_t.lines.slice(said))).is_true()


## Online the host's computer plays what it owes. The guest never runs the computer locally (0 replies, 1 End sent to
## the host); delivering that End to a host table with the same loaded state earns 1 reply and no second one for 2 s.
## Without host-owned computer replies, half (b) yields 0 host replies because the host ignored a guest's End.
func test_the_guest_does_not_pay_the_hosts_reply_again() -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3])
	_t.seat_guest(20.0)
	for i in 3:
		_t.unit("gf", 3, "Foe%d" % i, 1, 12, 20.0, 12.0 * i, BLADE)
	for i in 3:   # seat 1 has a second unit left: with none the computer would play out its army
		_t.unit("gf", 1 + i % 2, "Mine%d" % i, 1, 12, -20.0, 12.0 * i, BLADE)
	_t.main.opr_army_manager.current_round = 2
	_save(1)
	_t.net.wire.clear()
	var said := await _load()
	assert_bool(await _until(func() -> bool: return _foes_done() > 0)) \
		.override_failure_message("the host's computer never plays:\n" + "\n".join(_t.lines.slice(said))).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).is_equal(1)
	var sent := _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "sync_game_state")
	assert_int(sent.size()).is_equal(1)
	var state: Variant = bytes_to_var(var_to_bytes(sent[0].p))   # as the wire carries it
	# (a) Guest table: receives host's loaded state, ends its own unit -> 0 local replies and 1 End to the host.
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3])
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.my_peer = 2
	_t.net.command_received.emit("sync_game_state", state, 1)
	assert_bool(await _until(func() -> bool: return _t.net.wire.any(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m == "sync_peer_busy" and f.p.a == [false]))).is_true()
	await _t.runner.simulate_frames(6)
	assert_int(_foes_done()).is_zero()
	_t.net.wire.clear()
	var mine := _unit("Mine1")
	assert_bool(await _t.start(mine)).is_true()
	await _t.end(mine)
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("the guest ran the computer locally:\n" + "\n".join(_t.lines)).is_zero()
	var ends := _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m == "sync_unit_activation" and f.p.a[0] == mine.unit_id and bool(f.p.a[1]))
	assert_int(ends.size()).override_failure_message("the guest did not send one End to the host").is_equal(1)
	var end_args: Array = (ends[0].p.a as Array).duplicate(true)
	# (b) Host table with the same loaded state: plays its owed reply on load (1), then answers the guest's End once (2)
	# and stays at 2 for 2 s. Without host-owned replies, the host ignores the guest's End and stays at 1.
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3])
	_t.seat_guest(20.0)
	await _load()
	assert_bool(await _until(func() -> bool: return _foes_done() > 0)).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).is_equal(1)
	_t.net.callv("sync_unit_activation", end_args)
	assert_bool(await _until(func() -> bool: return _foes_done() >= 2)) \
		.override_failure_message("the host did not answer the guest's End:\n" + "\n".join(_t.lines)).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("two replies to one activation:\n" + "\n".join(_t.lines)).is_equal(2)


## Mine has acted, and its player is asked who acts next: Friend may, Other is too far away.
func _asked() -> GameUnit:
	var mine := await _board(false, ["Coordinate"], "gff")
	mine.unit_properties["faction_folder"] = "human_defense_force"
	var friend := _t.unit("gff", 1, "Friend", 1, 12, -20.0, 6.0, BLADE)
	_t.unit("gff", 1, "Other", 1, 12, -20.0, -12.0, BLADE)   # a turn left afterwards: one reply, not the rest of the army
	SoloHarness.instant(_t.main, false)
	await _t.prepare_pick(friend)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == mine)) \
		.override_failure_message("fixture: no offer: %s" % [_t.lines]).is_true()
	return mine


## Coordinate: the file is saved while the player still chooses who acts next. After the load the choice is open again. The computer waits
## for it and replies once: after the chosen unit, or after a no.
func test_the_open_choice_stands_again(fresh: bool, picks: bool, test_parameters := [[false, true], [true, true], [false, false], [true, false]]) -> void:
	var mine := await _asked()
	_save(0)
	var said := await _load(fresh, false)
	mine = _unit("Mine")
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("the computer acts before the choice:\n" + "\n".join(_t.lines.slice(said))).is_zero()
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("the choice is gone:\n" + "\n".join(_t.lines.slice(said))).is_same(mine)
	if SoloHarness.targeting_unit(_t.main) == null:
		return
	if picks:
		var friend := _unit("Friend")
		await _t.prepare_pick(friend)
		assert_bool(await SoloHarness.click_target(_t.main, friend)).is_true()
		assert_bool(await _t.start(friend)).override_failure_message("\n".join(_t.lines.slice(said))).is_true()
		assert_int(_foes_done()).is_zero()
		(func() -> void: await _t.end(friend)).call()
	else:
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		(func() -> void: await SoloHarness.targeting_input(_t.main, esc)).call()
	assert_bool(await _until(func() -> bool: return _foes_done() > 0)).override_failure_message("no reply:\n" + "\n".join(_t.lines.slice(said))).is_true()
	await get_tree().create_timer(3.0).timeout
	assert_int(_foes_done()).override_failure_message("one reply:\n" + "\n".join(_t.lines.slice(said))).is_equal(1)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)


## The file was saved under the choice, and the computer owed a reply from before. The player takes the activation back after the load: the
## choice is over, the reply that was owed comes, and no other.
func test_an_undo_after_the_load_lets_the_owed_reply_come(fresh: bool, test_parameters := [[false], [true]]) -> void:
	await _asked()
	_save(1)
	var said := await _load(fresh, false)
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("the computer acts before the choice:\n" + "\n".join(_t.lines.slice(said))).is_zero()
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("fixture: the choice is not open again").is_same(_unit("Mine"))
	await _t.main.radial_menu_controller.card_toggle_activation(_unit("Mine"))
	assert_bool(await _until(func() -> bool: return _foes_done() > 0)).override_failure_message("no reply:\n" + "\n".join(_t.lines.slice(said))).is_true()
	await get_tree().create_timer(3.0).timeout
	assert_int(_foes_done()).override_failure_message("one reply:\n" + "\n".join(_t.lines.slice(said))).is_equal(1)
	assert_bool(_unit("Mine").is_activated).is_false()
	assert_object(SoloHarness.targeting_unit(_t.main)).is_null()


## A file from before the choice is loaded while the choice is open: nothing of it is left on the loaded table.
func test_a_file_from_before_the_choice_ends_it() -> void:
	await _asked()
	_save(0)
	var file: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	assert_bool(file.game_state.erase("choosing")).is_true()
	FileAccess.open(SAVE, FileAccess.WRITE).store_string(JSON.stringify(file))
	var said := await _load(false, false)
	assert_object(_unit("Friend")).is_not_null()
	assert_object(SoloHarness.targeting_unit(_t.main)).is_null()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	(func() -> void: await SoloHarness.targeting_input(_t.main, esc)).call()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("a reply to a choice that is over:\n" + "\n".join(_t.lines.slice(said))).is_zero()


## The unit whose player chose has fallen by the time of the save. After the load its activation has ended, and the computer replies once.
func test_a_fallen_unit_leaves_no_choice(fresh: bool, test_parameters := [[false], [true]]) -> void:
	var mine := await _board(false, ["Coordinate"], "gff")
	mine.unit_properties["faction_folder"] = "human_defense_force"
	_t.unit("gff", 1, "Friend", 1, 12, -20.0, 6.0, BLADE)
	SoloHarness.instant(_t.main, false)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == mine)) \
		.override_failure_message("fixture: no offer: %s" % [_t.lines]).is_true()
	(mine.models[0] as ModelInstance).apply_damage(12)
	assert_int(mine.get_alive_count()).is_zero()
	_save(0)
	await _one_reply_and_no_choice(await _load(fresh, false))


## Players 1 and 2 against the computer at one table, saved while player 2 chooses. The host loads the file with player 2 in the room: it does
## not choose for them. The log says so, and the computer replies once.
func test_the_host_does_not_choose_for_the_second_player() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.active = false
	SoloHarness.start(_t.main, [3])
	for i in 2:
		_t.unit("gff", 3, "Foe%d" % i, 1, 12, 20.0, 12.0 * i, BLADE)
	_t.unit("gff", 1, "First", 1, 12, -20.0, -12.0, BLADE)
	var second := _t.unit("gff", 2, "Second", 1, 12, -20.0, 0.0, BLADE, ["Coordinate"])
	second.unit_properties["faction_folder"] = "human_defense_force"
	_t.unit("gff", 2, "Friend", 1, 12, -20.0, 6.0, BLADE)
	_t.main.opr_army_manager.current_round = 2
	SoloHarness.instant(_t.main, false)
	assert_bool(await _t.start(second)).is_true()
	(func() -> void: await _t.end(second)).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == second)) \
		.override_failure_message("fixture: no offer: %s" % [_t.lines]).is_true()
	_save(0)
	_t.net.active = true
	_t.seat_guest(20.0)
	var said := await _load(false, false)
	await _one_reply_and_no_choice(said)
	assert_int(_t.lines.slice(said).filter(func(l: String) -> bool: return l.begins_with("Coordinate: Second: who acts next was still open in the save")).size()) \
		.override_failure_message("\n".join(_t.lines.slice(said))).is_equal(1)


## The same file with player 1's choice: it is open again at the host's table, and until it is over player 2 begins nothing.
func test_the_second_player_waits_for_the_loaded_choice() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.active = false
	SoloHarness.start(_t.main, [3])
	for i in 2:
		_t.unit("gff", 3, "Foe%d" % i, 1, 12, 20.0, 12.0 * i, BLADE)
	var first := _t.unit("gff", 1, "First", 1, 12, -20.0, 0.0, BLADE, ["Coordinate"])
	first.unit_properties["faction_folder"] = "human_defense_force"
	_t.unit("gff", 1, "Friend", 1, 12, -20.0, 6.0, BLADE)
	_t.unit("gff", 2, "Second", 1, 12, -20.0, -12.0, BLADE)
	_t.main.opr_army_manager.current_round = 2
	SoloHarness.instant(_t.main, false)
	assert_bool(await _t.start(first)).is_true()
	(func() -> void: await _t.end(first)).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == first)) \
		.override_failure_message("fixture: no offer: %s" % [_t.lines]).is_true()
	_save(0)
	_t.net.active = true
	_t.seat_guest(20.0)
	await _load(false, false)
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("fixture: the choice is gone").is_same(_unit("First"))
	_t.net.wire.clear()
	_t.net.command_received.emit("activation_ask", {"nr": 1, "unit": _unit("Second").unit_id, "round": 2, "table": _t.net.table_number.wire()}, 2)
	var answers := _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "activation_answer").map(func(f: Dictionary) -> String: return str(f["p"]["no"]))
	assert_int(answers.size()).is_equal(1)
	assert_str(str(answers[0])).ends_with("is playing First.")
	assert_int(_foes_done()).is_zero()


func _one_reply_and_no_choice(said: int) -> void:
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("somebody chooses:\n" + "\n".join(_t.lines.slice(said))).is_null()
	await _until(func() -> bool: return _foes_done() > 0)
	await get_tree().create_timer(3.0).timeout
	assert_int(_foes_done()).override_failure_message("one reply:\n" + "\n".join(_t.lines.slice(said))).is_equal(1)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)


## The rest of round 2 after Mine hands the turn on to Friend: Friend walks, Other acts, the computer answers each and ends the round. `cut`:
## what comes in between while the player is asked ("asked") or Friend is named ("named"): a save and its load, in this table or in a
## program started again, or Mine taken back and played again. Returns what the table and the log say at the end.
func _round_with_a_break(cut: String) -> Dictionary:
	var mine := await _board(false, ["Coordinate"], "gff")
	mine.unit_properties["faction_folder"] = "human_defense_force"
	_t.unit("gff", 1, "Friend", 1, 12, -20.0, 6.0, BLADE)
	_t.unit("gff", 1, "Other", 1, 12, -20.0, -12.0, BLADE)
	_t.unit("gff", 2, "Foe2", 1, 12, 20.0, -12.0, BLADE)
	_stand()
	await _hands_on()
	if cut.ends_with("asked"):
		await _break(cut)
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == _unit("Mine"))) \
		.override_failure_message("%s: nobody is asked: %s" % [cut, _t.lines]).is_true()
	await _t.prepare_pick(_unit("Friend"))
	assert_bool(await SoloHarness.click_target(_t.main, _unit("Friend"))).is_true()
	if cut.ends_with("named"):
		await _break(cut)
		if cut.begins_with("taken back"):
			await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == _unit("Mine"))
			await _t.prepare_pick(_unit("Friend"))
			assert_bool(await SoloHarness.click_target(_t.main, _unit("Friend"))).is_true()
	assert_bool(_unit("Friend").was_activated_via_coordinate()).is_true()
	assert_int(_foes_done()).override_failure_message("%s: the computer acts first: %s" % [cut, _t.lines]).is_zero()
	_t.main.seed_tray_rng(23)   # a file holds no dice: from here on the same ones fall
	SoloHarness.instant(_t.main)
	var said := _t.lines.size()
	assert_bool(await _t.start(_unit("Friend"))).override_failure_message("%s: %s" % [cut, _t.lines]).is_true()
	await _t.walk(_unit("Friend"), 4.0, 0.0, CoreActivation.CAP_ADVANCE)
	(func() -> void: await _t.end(_unit("Friend"))).call()
	assert_bool(await _until(func() -> bool: return _foes_done() == 1)).override_failure_message("%s: no reply: %s" % [cut, _t.lines]).is_true()
	await get_tree().create_timer(1.0).timeout
	assert_int(_foes_done()).override_failure_message("%s: one reply: %s" % [cut, _t.lines]).is_equal(1)
	assert_bool(await _t.start(_unit("Other"))).override_failure_message("%s: %s" % [cut, _t.lines]).is_true()
	(func() -> void: await _t.end(_unit("Other"))).call()
	assert_bool(await _until(func() -> bool: return _t.main.opr_army_manager.current_round == 3)) \
		.override_failure_message("%s: the round never ends: %s" % [cut, _t.lines]).is_true()
	await get_tree().create_timer(1.5).timeout
	var units: Array = _t.main.opr_army_manager.get_all_game_units()
	units.sort_custom(func(a: GameUnit, b: GameUnit) -> bool: return a.get_name() < b.get_name())
	var end := {"units": units.map(func(u: GameUnit) -> Array: return [u.get_name(), CoreActivation.rows([u])[0].slice(1),
			u.was_activated_via_coordinate()]), "owed": int(_t.main.opr_army_manager.rule_state["pending_replies"]),
			"hold": SoloHarness.coordinate_hold(_t.main), "log": _t.lines.slice(said)}
	_t.teardown()
	_t = null
	return end


func _hands_on() -> void:
	SoloHarness.instant(_t.main, false)   # an instant table lets the hand-off go unused
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(str(_t.lines)).is_true()
	(func() -> void: await _t.end(_unit("Mine"))).call()
	assert_bool(await _until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == _unit("Mine"))) \
		.override_failure_message("no offer: %s" % [_t.lines]).is_true()


func _break(cut: String) -> void:
	if cut.begins_with("taken back"):
		_t.main.radial_menu_controller.card_toggle_activation(_unit("Mine"))
		await _t.runner.simulate_frames(5)
		assert_bool(_unit("Mine").is_activated).is_false()
		await _hands_on()
		return
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await _load(cut.begins_with("started again"), false)
	await _t.runner.simulate_frames(4)


## A break between the hand-off and the chosen unit changes nothing: every unit, what the computer owes and every line of the log are at the
## end of the round what they are without it. "": the same round played twice without a break, so that a difference is the break's.
func test_a_hand_off_with_a_break_ends_the_same(cut: String, test_parameters := [[""], ["loaded asked"], ["loaded named"],
		["started again asked"], ["started again named"], ["taken back asked"], ["taken back named"]]) -> void:
	var whole := await _round_with_a_break("")
	var broken := await _round_with_a_break(cut)
	assert_int(whole.log.size()).override_failure_message("fixture: nothing happened").is_greater(4)
	for part: String in whole:
		assert_array([broken[part]]).override_failure_message("%s, %s:\n%s\nwithout a break:\n%s" % [cut, part, broken[part], whole[part]]) \
			.is_equal([whole[part]])
