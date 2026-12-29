extends GdUnitTestSuite
## One activation at a time: the host judges every start before it throws, spends or marks anything, its own as well.
## Real: the main scene, the start through its door, the messages through the receive doors, the lost link, the replaced table.
## Constructed: the other table. Its messages are written by the test, and this table's are read from the wire.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const GUEST := 2   # the guest's peer number and seat

var _t: SkirmishTable
var _done: Array = []


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## Two players on one side against the computer in seat 3: both may act. Mine and Other are the host's, Theirs is the guest's.
func _table() -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3], 1)
	_t.unit("gf", 1, "Mine", 3, 1, 0.0, 12.0, {}, [])
	_t.unit("gf", 1, "Other", 3, 1, 10.0, 12.0, {}, [])
	_t.unit("gf", 2, "Theirs", 3, 1, -10.0, 12.0, {}, [])
	_t.unit("gf", 3, "Foe", 3, 1, 0.0, -12.0, {}, [])
	_t.seat_guest(30.0)
	_t.net.player_names = {1: "Ada", GUEST: "Bo"}
	_done = []
	await _t.runner.simulate_frames(3)
	_t.net.wire.clear()


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


## A unit that is asked for its landing at the start of its activation.
func _phantom(player: int) -> GameUnit:
	var u := _t.unit("aof", player, "Phantom", 1, 1, -20.0, 12.0)
	u.unit_properties.merge({"faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}, true)
	return u


## The computer's seat is given up and the rules are the players' again.
func _by_hand() -> void:
	_t.main.solo_ai_slots = {}
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL


func _press(called: String) -> void:
	_done.append([called, await _t.main.core_activation_start(_unit(called))])


func _sent(type: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == type).map(func(f: Dictionary) -> Dictionary: return f["p"])


func _asks(nr: int, called: String, peer := GUEST) -> String:
	_t.net.wire.clear()
	_t.net.command_received.emit("activation_ask", {"nr": nr, "unit": _unit(called).unit_id, "round": _t.main.opr_army_manager.current_round,
		"table": _t.net.table_number.wire()}, peer)
	var answers := _sent("activation_answer")
	assert_int(answers.size()).override_failure_message("the host answers once").is_equal(1)
	assert_int(int(answers[0]["nr"])).is_equal(nr)
	return str(answers[0]["no"])


func _gives_back(nr: int, peer := GUEST) -> void:
	_t.net.command_received.emit("activation_ask", {"over": nr}, peer)


func _untouched(called: String) -> void:
	var u := _unit(called)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("%s is being played" % called).is_false()
	assert_bool(u.is_activated).is_false()
	assert_bool(u.unit_properties.has("activation_started_round")).override_failure_message("%s has used its start" % called).is_false()
	assert_array(_sent("activation_start")).is_empty()


## No activation can be opened once the start is made (the table went back to deployment under an open landing question): the
## press is handled all the same, and the unit is not marked as activated.
func test_a_start_that_opens_nothing_marks_nothing() -> void:
	await _table()
	var phantom := _phantom(1)
	_t.main.radial_menu_controller.card_start_activation(phantom)
	await _t.runner.simulate_frames(3)
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("fixture: no landing is asked\n" + "\n".join(_t.lines)).is_true()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	SoloHarness.press_deploy_ui_button(_t.main, "Later")
	await _t.runner.simulate_frames(3)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	assert_bool(CoreActivation.session_open(phantom.unit_id)).is_false()
	assert_bool(phantom.is_activated).is_false()
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "rpc" and f["p"]["m"] == "sync_unit_activation")).is_empty()
	assert_str(_asks(7, "Theirs")).override_failure_message("its grant still holds the others").is_empty()


## The seat of a player goes over to their new connection before the old one is seen to end: a start granted to the old one
## holds nobody, and what the old one still asks counts for nothing.
func test_a_grant_goes_with_the_connection_it_was_given_to() -> void:
	await _table()
	_t.net.peer_remapped.connect(Callable(_t.main, "_on_peer_remapped"))
	assert_str(_asks(7, "Theirs")).is_empty()
	_t.net._rpc_remap_peer(GUEST, 4, 2)
	assert_str(_asks(8, "Theirs", 4)).override_failure_message("the old connection still holds the start").is_empty()
	_gives_back(8, 4)
	_t.net.wire.clear()
	_t.net.command_received.emit("activation_ask", {"nr": 9, "unit": _unit("Theirs").unit_id, "round": _t.main.opr_army_manager.current_round,
		"table": _t.net.table_number.wire()}, GUEST)
	assert_array(_sent("activation_answer")).is_empty()
	await _press("Mine")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).is_true()


## Both press in the same moment: the host's table has recorded its own start first, or the guest's.
func test_two_starts_in_one_moment_are_one(host_first: bool, test_parameters := [[true], [false]]) -> void:
	await _table()
	if host_first:
		await _press("Mine")
		assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).is_true()
		assert_str(_asks(7, "Theirs")).is_equal("Wait. Ada is playing Mine.")
		await _t.main.radial_menu_controller.card_end_activation(_unit("Mine"))
	else:
		assert_str(_asks(7, "Theirs")).is_empty()
		await _press("Mine")
		assert_bool(_t.toast_shows("Wait. Bo is playing Theirs.")).is_true()
		_untouched("Mine")
		_t.net.command_received.emit("activation_start", {"unit": _unit("Theirs").unit_id, "nr": 1, "round": _t.main.opr_army_manager.current_round,
			"table": _t.net.table_number.wire()}, GUEST)
		_gives_back(7)
		await _press("Mine")   # told by now: it is still being played
		_untouched("Mine")
		_t.net.command_received.emit("activation_start", {"over": 1, "table": _t.net.table_number.wire()}, GUEST)
		await _press("Mine")
		assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).override_failure_message("it is over").is_true()


## What is given back late, twice or by somebody else ends no other start.
func test_only_its_own_return_frees_a_start() -> void:
	await _table()
	assert_str(_asks(7, "Theirs")).is_empty()
	_gives_back(7)
	assert_str(_asks(8, "Theirs")).is_empty()
	for late: Array in [[7, GUEST], [8, 3]]:
		_gives_back(late[0], late[1])
		await _press("Mine")
		_untouched("Mine")
	_gives_back(8)
	await _press("Mine")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).is_true()


## The host's Next Round waits for a start that is granted and not told yet: before the question, and once more when the
## question is answered. It goes on as soon as the start is given back or its player is lost.
func test_the_hosts_next_round_waits_for_a_granted_start(lost: bool, test_parameters := [[false], [true]]) -> void:
	await _table()
	_t.main._on_next_round()
	var card: Node = _t.main._action_confirm_card
	assert_bool(is_instance_valid(card)).override_failure_message("fixture: Next Round asks nothing").is_true()
	assert_str(_asks(7, "Theirs")).is_empty()
	card.resolve(true)
	await _t.runner.simulate_frames(5)
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the round is gone under a granted start").is_equal(1)
	assert_bool(_t.toast_shows("Wait. Bo is playing Theirs.")).is_true()
	_t.main._on_next_round()
	assert_bool(is_instance_valid(_t.main._action_confirm_card)).override_failure_message("it asks although it cannot go on").is_false()
	if lost:
		_t.guest_leaves()
		await _t.runner.simulate_frames(3)
	else:
		_gives_back(7)
	_t.main._on_next_round()
	assert_bool(is_instance_valid(_t.main._action_confirm_card)).override_failure_message("the round is held for good").is_true()


## Granted, and the guest is lost before the start is told: nothing has happened, and it holds nobody. The same with the room,
## the table, the round and the host's own link.
func test_a_granted_start_goes_with_its_player_and_its_table(what: String, test_parameters := [["player"], ["room"], ["table"],
		["round"], ["link"]]) -> void:
	await _table()
	assert_str(_asks(7, "Theirs")).is_empty()
	if what == "player":
		_t.guest_leaves()
	elif what == "room":
		_t.main.disconnect_button.pressed.emit()
		_t.net.table_number.open_room()   # another one is opened at the same table
	elif what == "round":
		_t.main.opr_army_manager.advance_round()
	elif what == "link":
		ReplacedTable.link_drops(_t.main)
	else:
		CoreActivation.reset_all(_t.main)
	await _t.runner.simulate_frames(3)
	assert_bool(CoreActivation.work_is_open()).override_failure_message("it still holds the autosave").is_false()
	if what in ["round", "link"]:   # the guest is still there, or there again
		assert_str(_asks(8, "Theirs")).is_empty()
		_gives_back(8)
		_t.main._on_next_round()
		assert_object(SoloHarness.action_confirm(_t.main)).override_failure_message("Next Round is held").is_not_null()
	await _press("Mine")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).is_true()


## A guest's first rolls reach the host before the start itself: from its grant on, the host's autosave waits for that start.
func test_a_granted_start_holds_the_hosts_autosave() -> void:
	await _table()
	assert_bool(CoreActivation.work_is_open()).is_false()
	assert_str(_asks(7, "Theirs")).is_empty()
	assert_bool(CoreActivation.work_is_open()).override_failure_message("a save may be written into the first rolls").is_true()
	_gives_back(7)
	assert_bool(CoreActivation.work_is_open()).is_false()


## The start asks for a landing and a player is lost: it ends there, and its grant holds nobody.
func test_a_start_that_is_cut_short_gives_its_grant_back() -> void:
	await _table()
	_phantom(1)
	_press("Phantom")
	await _t.runner.simulate_frames(3)
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("fixture: no landing is asked\n" + "\n".join(_t.lines)).is_true()
	assert_str(_asks(7, "Theirs")).is_not_empty()
	_t.net.player_disconnected.emit(9)
	await _t.runner.simulate_frames(3)
	assert_array(_done).is_equal([["Phantom", true]])
	assert_str(_asks(8, "Theirs")).override_failure_message("the start that is over still holds the others").is_empty()


## A start whose End the host never heard does not hold the rest of the game: spent, gone or of a round before, it is over.
func test_a_told_start_that_nobody_ends_holds_nobody_for_good(why: String, test_parameters := [["spent"], ["gone"], ["round"]]) -> void:
	await _table()
	_t.net.command_received.emit("activation_start", {"unit": _unit("Theirs").unit_id, "nr": 1, "round": _t.main.opr_army_manager.current_round,
		"table": _t.net.table_number.wire()}, GUEST)
	await _press("Mine")
	_untouched("Mine")
	match why:
		"spent": _unit("Theirs").is_activated = true
		"gone": _t.main.opr_army_manager.game_units.erase(_unit("Theirs").unit_id)
		"round": _t.main.opr_army_manager.current_round += 1
	await _press("Mine")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).is_true()


## Nobody is there to end it: the player reads that, and not that somebody without a name plays on.
func test_a_start_whose_player_was_lost_says_so() -> void:
	await _table()
	_t.net.command_received.emit("activation_start", {"unit": _unit("Theirs").unit_id, "nr": 1, "round": _t.main.opr_army_manager.current_round,
		"table": _t.net.table_number.wire()}, GUEST)
	_t.guest_leaves()
	await _press("Mine")
	_untouched("Mine")
	assert_bool(_t.toast_shows("Wait. Theirs: its player is away.")).override_failure_message(_t.toast_text()).is_true()


## The host's word cannot leave its table: what it granted is free again.
func test_a_word_that_cannot_be_sent_grants_nothing() -> void:
	await _table()
	_t.net.sends = false
	assert_str(_asks(7, "Theirs")).is_empty()
	_t.net.sends = true
	await _press("Mine")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).override_failure_message("it holds the host").is_true()


## A round that closes still throws and asks: nothing is granted from its first wait until the next one stands. `how` it
## closes: Next Round while a morale test is still owed for wounds taken off by hand, or the question about Second Wind once the
## last unit is through, against the computer and between two players (by itself, and by Next Round).
func test_nothing_begins_while_a_round_closes(how: String, test_parameters := [["wounds"], ["last unit"], ["two players"], ["two press"]]) -> void:
	await _table()
	SoloHarness.instant(_t.main, false)   # its dice take their time
	var all := ["Mine", "Other", "Theirs", "Foe"].map(_unit)
	if how == "wounds":
		all[3].unit_properties["hand_wounds"] = [3, 3]
		for i in 2:
			all[3].models[i].is_alive = false
	else:
		for u: GameUnit in all:
			u.is_activated = true
		all[0].unit_properties.merge({"special_rules": ["Inquisitorial Agent"], "faction_folder": "human_inquisition"}, true)
	if how.begins_with("two"):
		_t.main.solo_ai_slots = {}
	match how:
		"last unit": RoundHarness.after_activation(_t.main)
		"two players": _t.main.hotseat_record_activation(1)
		_: assert_bool(await _t.confirm_next_round()).override_failure_message("fixture: Next Round cannot be pressed").is_true()
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("fixture: it closed without a wait").is_equal(1)
	assert_str(_asks(7, "Theirs")).is_equal("Wait until the next round has begun.")
	_gives_back(7)
	if how == "wounds":
		await _press("Mine")
		_untouched("Mine")
	else:
		_t.main.get_node("SecondWindCard").resolve("")
	var until := Time.get_ticks_msec() + 20000
	while (_t.main.opr_army_manager.current_round == 1 or ReplacedTable.round_flow(_t.main) > 0) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_str(_asks(8, "Theirs")).override_failure_message("the next round holds everybody").not_contains("the next round")


## The host judges the start as its own table stands when it looks at it.
func test_the_host_refuses_what_may_not_start(what: String, test_parameters := [["not theirs"], ["spent"], ["gone"], ["computer"],
		["match over"], ["coordinate"], ["reserve"], ["round"], ["by hand"]]) -> void:
	await _table()
	match what:
		"not theirs":
			assert_str(_asks(7, "Mine")).is_not_empty()
		"spent":
			_unit("Theirs").is_activated = true
			assert_str(_asks(7, "Theirs")).is_not_empty()
		"reserve":
			_unit("Theirs").unit_properties["ambush_reserve"] = true
			assert_str(_asks(7, "Theirs")).is_not_empty()
		"round":   # asked in the round before, and heard in this one: when nobody plays, while it opens, while the computer plays
			var late := {"nr": 7, "unit": _unit("Theirs").unit_id, "table": _t.net.table_number.wire(),
				"round": _t.main.opr_army_manager.current_round - 1}
			_t.net.command_received.emit("activation_ask", late, GUEST)
			var through := [false]
			TableLeaving.counted(_t.main, func() -> void:
				while not through[0]:
					await get_tree().process_frame)
			_t.net.command_received.emit("activation_ask", late, GUEST)
			through[0] = true
			await _t.runner.simulate_frames(3)
			_t.main._solo_ai_busy = true
			_t.net.command_received.emit("activation_ask", late, GUEST)
			_t.main._solo_ai_busy = false
			assert_array(_sent("activation_answer").map(func(p: Dictionary) -> String: return p["no"])) \
				.is_equal(["This unit cannot be activated now.", "This unit cannot be activated now.", "This unit cannot be activated now."])
		"by hand":
			var computer: Dictionary = _t.main.solo_ai_slots
			_by_hand()
			assert_str(_asks(7, "Theirs")).is_not_empty()
			_t.main.solo_ai_slots = computer
		"match over":
			_t.main._solo_game_finished = true
			assert_str(_asks(7, "Theirs")).is_not_empty()
			_t.main._solo_game_finished = false
		"coordinate":   # another unit is the next one to act
			_t.main._solo_coordinate_hold_id = _unit("Other").get_instance_id()
			assert_str(_asks(7, "Theirs")).is_not_empty()
			_t.main._solo_coordinate_hold_id = 0
		"computer":
			_t.main._solo_ai_busy = true
			assert_str(_asks(7, "Theirs")).is_equal("Wait for the computer to finish its activation.")
			_t.main._solo_ai_busy = false
		"gone":
			var old: Array = _t.net.table_number.wire()
			_t.net.table_number.raise()
			_t.net.command_received.emit("activation_ask", {"nr": 7, "unit": _unit("Theirs").unit_id, "table": old}, GUEST)
			assert_array(_sent("activation_answer")).is_empty()
	await _press("Mine")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).override_failure_message("a refused start holds the host").is_true()


## A table that nobody else plays on asks nobody.
func test_alone_nothing_is_asked() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _t.unit("gf", 1, "Mine", 3, 1, 0.0, 12.0, {}, [])
	assert_bool(await _t.main.core_activation_start(u)).is_true()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_true()
