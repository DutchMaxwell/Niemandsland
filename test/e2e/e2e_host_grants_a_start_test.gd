extends GdUnitTestSuite
## One activation at a time: a start asks the host before it throws, spends or marks anything.
## Real: the main scene, the start through its door, the messages through the receive doors, the lost link, the replaced table.
## Constructed: the other table. Its messages are written by the test, and this table's are read from the wire.

const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const GUEST := 2   # the guest's peer number and seat

var _t: SkirmishTable
var _done: Array = []


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## Two players on one side against the computer in seat 3: both may act. Mine and Other are the host's, Theirs is the guest's.
func _table(guest: bool) -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3], 1)
	_t.unit("gf", 1, "Mine", 3, 1, 0.0, 12.0, {}, [])
	_t.unit("gf", 1, "Other", 3, 1, 10.0, 12.0, {}, [])
	_t.unit("gf", 2, "Theirs", 3, 1, -10.0, 12.0, {}, [])
	_t.unit("gf", 3, "Foe", 3, 1, 0.0, -12.0, {}, [])
	_t.seat_guest(30.0)
	_t.net.player_names = {1: "Ada", GUEST: "Bo"}
	_t.net.host_grants = false
	if guest:
		_t.net.is_host = false
		_t.net.my_slot = GUEST
		_t.net.my_peer = GUEST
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


## Foe has lost two of three models by hand, and its morale test is still owed.
func _wounded_by_hand() -> void:
	_unit("Foe").unit_properties["hand_wounds"] = [3, 3]
	for i in 2:
		_unit("Foe").models[i].is_alive = false


## The computer's seat is given up and the rules are the players' again.
func _by_hand() -> void:
	_t.main.solo_ai_slots = {}
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL


func _press(called: String) -> void:
	_done.append([called, await _t.main.core_activation_start(_unit(called))])


func _sent(type: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == type).map(func(f: Dictionary) -> Dictionary: return f["p"])


func _asks(nr: int, called: String, peer := GUEST, any_time := false) -> String:
	_t.net.wire.clear()
	_t.net.command_received.emit("activation_ask", {"nr": nr, "unit": _unit(called).unit_id, "round": _t.main.opr_army_manager.current_round,
		"table": _t.net.table_number.wire(), "any_time": any_time}, peer)
	var answers := _sent("activation_answer")
	assert_int(answers.size()).override_failure_message("the host answers once").is_equal(1)
	assert_int(int(answers[0]["nr"])).is_equal(nr)
	return str(answers[0]["no"])


func _gives_back(nr: int, peer := GUEST) -> void:
	_t.net.command_received.emit("activation_ask", {"over": nr}, peer)


func _answer(no: String, nr := -1) -> void:
	_t.net.command_received.emit("activation_answer", {"nr": int(_sent("activation_ask")[0]["nr"]) if nr < 0 else nr, "no": no}, 1)


func _untouched(called: String) -> void:
	var u := _unit(called)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("%s is being played" % called).is_false()
	assert_bool(u.is_activated).is_false()
	assert_bool(u.unit_properties.has("activation_started_round")).override_failure_message("%s has used its start" % called).is_false()
	assert_array(_sent("activation_start")).is_empty()


func test_nothing_begins_before_the_host_has_answered() -> void:
	await _table(true)
	_press("Theirs")
	await _t.runner.simulate_frames(5)
	assert_array(_done).is_empty()
	_untouched("Theirs")
	assert_int(_sent("activation_ask").size()).is_equal(1)
	assert_bool(_t.toast_shows("Waiting for the host")).override_failure_message("a quick answer needs no notice").is_false()
	_press("Theirs")   # a second press begins nothing and asks nothing
	await _t.runner.simulate_frames(3)
	assert_array(_done).is_equal([["Theirs", true]])
	assert_int(_sent("activation_ask").size()).is_equal(1)
	await get_tree().create_timer(1.2).timeout
	assert_bool(_t.toast_shows("Waiting for the host")).is_true()
	_untouched("Theirs")
	_answer("")
	await _t.runner.simulate_frames(5)
	assert_array(_done).has_size(2)
	assert_bool(CoreActivation.session_open(_unit("Theirs").unit_id)).override_failure_message("granted and not begun").is_true()
	var told := _t.net.wire.map(func(f: Dictionary) -> String: return "over" if f["t"] == "activation_ask" and f["p"].has("over") else str(f["t"]))
	assert_int(told.count("over")).is_equal(1)
	assert_int(told.find("activation_start")).override_failure_message("the host has to know the start before it is given back") \
		.is_between(0, told.find("over"))


## Refused: the press is handled, so it does not go on to an End or a mark, and the player reads why.
func test_a_refused_start_changes_nothing() -> void:
	await _table(true)
	_t.main.radial_menu_controller.card_start_activation(_unit("Theirs"))
	await _t.runner.simulate_frames(3)
	_answer("Wait. Ada is playing Mine.")
	await _t.runner.simulate_frames(3)
	_untouched("Theirs")
	assert_bool(_t.toast_shows("Wait. Ada is playing Mine.")).is_true()
	_t.net.wire.clear()
	_press("Theirs")   # it can be asked again at once
	await _t.runner.simulate_frames(3)
	assert_int(_sent("activation_ask").size()).is_equal(1)
	_answer("")


## The link or the table goes while the start waits: it is void. A grant that comes all the same is given back, so that it holds
## nobody.
func test_a_waiting_start_goes_with_the_link_and_the_table(what: String, test_parameters := [["link"], ["table"]]) -> void:
	await _table(true)
	_press("Theirs")
	await _t.runner.simulate_frames(3)
	var nr := int(_sent("activation_ask")[0]["nr"])
	if what == "link":
		ArmyImportFlow.link_lost(_t.main)
	else:
		CoreActivation.reset_all(_t.main)
	await _t.runner.simulate_frames(3)
	assert_array(_done).is_equal([["Theirs", true]])
	_t.net.wire.clear()
	_answer("", nr)
	await _t.runner.simulate_frames(3)
	_untouched("Theirs")
	assert_array(_sent("activation_ask")).is_equal([{"over": nr}])


## The host ends the room while the question waits, and the guest stays at the copy: nobody answers any more, so nothing waits.
func test_a_question_ends_with_the_room(what: String, test_parameters := [["start"], ["reinforcement"]]) -> void:
	await _table(true)
	var theirs := _unit("Theirs")
	if what == "start":
		_press("Theirs")
	else:
		theirs.unit_properties["special_rules"] = ["Reinforcement"]
		theirs.is_shaken = true
		_t.main.radial_menu_controller.radial_menu.action_selected.emit("reinforce", {"game_unit": theirs})
	await _t.runner.simulate_frames(3)
	assert_int(_sent("activation_ask").size()).override_failure_message("fixture: the host is not asked").is_equal(1)
	RoundHarness.peer_session_ended(_t.main, 1)
	await _t.runner.simulate_frames(4)
	assert_bool(_t.press_button("Stay")).override_failure_message("fixture: the guest was not told").is_true()
	await get_tree().create_timer(1.3).timeout
	assert_bool(_t.toast_shows("Waiting for the host")).override_failure_message("it waits for a host who has left").is_false()
	assert_array(_done).override_failure_message("the start still waits").is_equal([["Theirs", true]] if what == "start" else [])
	assert_int(theirs.get_alive_count()).is_equal(3)
	_untouched("Theirs")


## What the start needs is gone while it waits: the unit is marked, it is back in reserve, the match ends, the next round has
## begun, the players apply the rules by hand now. The host's Yes comes too late, and it is given back. Nothing is thrown for
## the wounds a player has taken off by hand.
func test_a_grant_that_comes_too_late_begins_nothing(what: String, test_parameters := [["marked"], ["reserve"], ["match over"],
		["round"], ["by hand"]]) -> void:
	await _table(true)
	_wounded_by_hand()
	_press("Theirs")
	await _t.runner.simulate_frames(3)
	match what:
		"marked": _unit("Theirs").is_activated = true
		"reserve": _unit("Theirs").unit_properties["ambush_reserve"] = true
		"match over": _t.main._solo_game_finished = true
		"round": _t.main.opr_army_manager.advance_round()
		"by hand": _by_hand()
	_answer("")
	await _t.runner.simulate_frames(5)
	assert_bool(_unit("Foe").unit_properties.has("hand_wounds")).override_failure_message("a void start takes a morale test").is_true()
	assert_array(_done).is_equal([["Theirs", true]])
	assert_bool(CoreActivation.session_open(_unit("Theirs").unit_id)).is_false()
	assert_bool(_unit("Theirs").unit_properties.has("activation_started_round")).override_failure_message("it has used its start").is_false()
	assert_int(_sent("activation_ask").filter(func(p: Dictionary) -> bool: return p.has("over")).size()).is_equal(1)
	_t.main._solo_game_finished = false


## The same through the button: a start that is void is no mark of an activation, here or on the other tables.
func test_a_void_start_marks_nothing() -> void:
	await _table(true)
	_t.main.radial_menu_controller.card_start_activation(_unit("Theirs"))
	await _t.runner.simulate_frames(3)
	assert_int(_sent("activation_ask").size()).is_equal(1)
	_by_hand()
	_answer("")
	await _t.runner.simulate_frames(5)
	_untouched("Theirs")
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "rpc" and f["p"]["m"] == "sync_unit_activation")).is_empty()


## The link is broken and the table has not seen it yet: nothing waits, the player hears why and can press again.
func test_a_start_that_cannot_be_sent_does_not_wait() -> void:
	await _table(true)
	_t.net.sends = false
	_press("Theirs")
	await _t.runner.simulate_frames(3)
	assert_array(_done).is_equal([["Theirs", true]])
	_untouched("Theirs")
	assert_bool(_t.toast_shows("The host cannot be reached")).is_true()
	_t.net.sends = true
	_t.net.wire.clear()
	_press("Theirs")
	await _t.runner.simulate_frames(3)
	_answer("")
	await _t.runner.simulate_frames(5)
	assert_bool(CoreActivation.session_open(_unit("Theirs").unit_id)).is_true()


## No activation can be opened once the start is made (the table went back to deployment under an open landing question): the
## press is handled all the same, and the unit is not marked as activated.
func test_a_start_that_opens_nothing_marks_nothing() -> void:
	await _table(false)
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


## The host is away while the start asks for its landing: the question closes, and no activation opens on the closed table.
func test_a_landing_closes_when_the_host_is_away() -> void:
	await _table(true)
	var phantom := _phantom(GUEST)
	_press("Phantom")
	await _t.runner.simulate_frames(3)
	_answer("")
	await _t.runner.simulate_frames(3)
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("fixture: no landing is asked\n" + "\n".join(_t.lines)).is_true()
	_t.main._on_host_paused()
	await _t.runner.simulate_frames(3)
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("it can still be answered").is_false()
	assert_array(_done).is_equal([["Phantom", true]])
	assert_bool(CoreActivation.session_open(phantom.unit_id)).is_false()
	assert_array(_sent("activation_start")).is_empty()


## The link breaks while the start still throws: the host's link at a guest, the own link at the host. What was thrown stays
## thrown, but nothing is opened and nothing is told. The same unit and the others can start once the link is back.
func test_a_start_ends_when_the_link_breaks_during_its_rolls(guest: bool, test_parameters := [[true], [false]]) -> void:
	await _table(guest)
	var u := _t.unit("gf", GUEST if guest else 1, "Fallen", 3, 1, -20.0, 12.0, {}, ["Reanimation"])
	(u.models[2] as ModelInstance).apply_damage(1)
	SoloHarness.instant(_t.main, false)
	_press("Fallen")
	await _t.runner.simulate_frames(3)
	if guest:
		_answer("")
	var until := Time.get_ticks_msec() + 5000
	while not _t.main._solo_tray_busy and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(_t.main._solo_tray_busy).override_failure_message("fixture: nothing is thrown\n" + "\n".join(_t.lines)).is_true()
	assert_array(_done).is_empty()
	if guest:
		_t.main._on_host_paused()
	else:
		ReplacedTable.link_drops(_t.main)
	until = Time.get_ticks_msec() + 15000
	while _done.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(_done).is_equal([["Fallen", true]])
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("it plays on without the others").is_false()
	assert_array(_sent("activation_start")).is_empty()
	if not guest:
		assert_str(_asks(7, "Theirs")).override_failure_message("the void start still holds the others").is_empty()
		_gives_back(7)
		await _press("Fallen")
		assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("it cannot start again").is_true()


## The seat of a player goes over to their new connection before the old one is seen to end: a start granted to the old one
## holds nobody, and what the old one still asks counts for nothing.
func test_a_grant_goes_with_the_connection_it_was_given_to() -> void:
	await _table(false)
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
	await _table(false)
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
	await _table(false)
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
	await _table(false)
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
	await _table(false)
	assert_str(_asks(7, "Theirs")).is_empty()
	if what == "player":
		_t.guest_leaves()
	elif what == "room":
		_t.main.disconnect_button.pressed.emit()
		_t.net.table_number.open_room()   # another one is opened at the same table
		_t.net.is_host = true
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
	await _table(false)
	assert_bool(CoreActivation.work_is_open()).is_false()
	assert_str(_asks(7, "Theirs")).is_empty()
	assert_bool(CoreActivation.work_is_open()).override_failure_message("a save may be written into the first rolls").is_true()
	_gives_back(7)
	assert_bool(CoreActivation.work_is_open()).is_false()


## The start asks for a landing and a player is lost: it ends there, and its grant holds nobody.
func test_a_start_that_is_cut_short_gives_its_grant_back() -> void:
	await _table(false)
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
	await _table(false)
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


## A guest is back whose unit has ended but still chooses who acts next (Coordinate): its activation goes on, so nobody else
## begins, and a table that is sent once more still names it. One that does not choose begins anew, and holds nobody.
func test_a_choice_that_came_back_holds_the_others(still: bool, test_parameters := [[true], [false]]) -> void:
	await _table(false)
	_t.unit("gf", 4, "Allied", 3, 1, -16.0, 12.0, {}, [])   # a second guest
	_t.net.peer_to_slot[4] = 4
	_t.net.slot_to_peer[4] = 4
	_t.net.connected_peers.append(4)
	_t.net.command_received.emit("activation_start", {"unit": _unit("Theirs").unit_id, "nr": 1, "round": 1,
		"table": _t.net.table_number.wire()}, GUEST)
	for i in 2:
		_t.net.command_received.emit("table_stands", {"attempt": _t.net.table_number.sent_to([GUEST]),
			"choosing": _unit("Theirs").unit_id if still else ""}, GUEST)
		await _t.runner.simulate_frames(3)
		assert_str(str(CoreActivation.told_start(GUEST).get("unit", ""))).is_equal(_unit("Theirs").unit_id if still else "")
	var no := _asks(1, "Allied", 4)
	if still:
		assert_str(no).contains("Theirs")
	else:
		assert_str(no).is_empty()
		_gives_back(1, 4)
	await _press("Mine")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).override_failure_message(_t.toast_text()).is_not_equal(still)
	if still:
		_untouched("Mine")
		assert_bool(_t.toast_shows("Theirs")).override_failure_message(_t.toast_text()).is_true()


## `called` has ended its activation, and its player is asked who acts next (Coordinate). `Friend` stands beside Theirs.
func _chooses(called: String, alone := false) -> void:
	await _table(called == "Theirs")
	_t.unit("gf", 2, "Friend", 3, 1, -16.0, 12.0, {}, [])
	SoloHarness.instant(_t.main, false)
	_t.net.host_grants = true
	_t.net.active = not alone
	_unit(called).unit_properties.merge({"faction_folder": "human_defense_force", "special_rules": ["Coordinate"]}, true)
	assert_bool(await _t.start(_unit(called))).is_true()
	(func() -> void: await _t.end(_unit(called))).call()
	await _t.runner.simulate_frames(10)
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("fixture: no choice\n" + "\n".join(_t.lines)).is_same(_unit(called))
	_t.net.wire.clear()


## The host still chooses who acts next. Nobody else begins, and the computer does not reply: a partner would act in between, and the
## computer with them. A no ends the choice: one reply, and the partner may begin.
func test_nobody_begins_while_the_host_chooses_who_acts_next() -> void:
	await _chooses("Mine")
	for any_time in [false, true]:
		assert_str(_asks(1, "Theirs", GUEST, any_time)).is_equal("Wait. Ada is playing Mine.")
	await _t.runner.simulate_frames(60)
	assert_bool(_unit("Foe").is_activated).override_failure_message("the computer acts before the choice").is_false()
	var replies: Array = []
	_t.main.solo_activation_done = func(_done_by: Variant) -> void: replies.append(1)
	_no()
	var until := Time.get_ticks_msec() + 15000
	while (replies.is_empty() or _t.main._solo_ai_busy) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(replies.size()).override_failure_message("one reply:\n" + "\n".join(_t.lines)).is_equal(1)
	assert_str(_asks(2, "Theirs")).is_empty()


func _no() -> void:
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	(func() -> void: await SoloHarness.targeting_input(_t.main, esc)).call()


## What the computer's units have done, each with whether `other` had acted by then.
func _replies_seeing(other: GameUnit) -> Array:
	var foes: Array = []
	_t.main.solo_activation_done = func(_done_by: Variant) -> void: foes.append(other.is_activated)
	return foes


func _until_replied(foes: Array) -> void:
	var until := Time.get_ticks_msec() + 15000
	while (foes.is_empty() or _t.main._solo_ai_busy) and Time.get_ticks_msec() < until:
		await get_tree().process_frame


## A reply the computer still owes waits for the choice: the pick, the no or the undo calls it, and the chosen unit goes first. The undo
## adds none.
func test_a_reply_that_is_owed_waits_for_the_choice(how: String, test_parameters := [["no"], ["yes"], ["undone"]]) -> void:
	await _chooses("Mine")
	_t.main._solo_pending_replies = 1
	var other := _unit("Other")
	var foes := _replies_seeing(other)
	_t.main._solo_pump()
	await get_tree().create_timer(1.5).timeout
	assert_array(foes).override_failure_message("the computer acts before the choice").is_empty()
	if how == "yes":
		await _t.prepare_pick(other)
		assert_bool(await SoloHarness.click_target(_t.main, other)).is_true()
		await get_tree().create_timer(1.5).timeout
		assert_array(foes).override_failure_message("the computer acts before the chosen unit").is_empty()
		assert_bool(await _t.start(other)).override_failure_message("\n".join(_t.lines)).is_true()
		(func() -> void: await _t.end(other)).call()
	elif how == "no":
		_no()
	else:
		await _t.main.radial_menu_controller.card_toggle_activation(_unit("Mine"))
	await _until_replied(foes)
	assert_array(foes).override_failure_message("the computer's only unit, after the choice:\n" + "\n".join(_t.lines)).is_equal([how == "yes"])
	if how == "undone":
		assert_bool(_unit("Mine").is_activated).is_false()
		assert_int(_t.main._solo_pending_replies).override_failure_message("the undo has added a reply").is_zero()


## The activation is taken back and the table is replaced before the frame ends: the reply that was owed there is not played on the new one.
func test_an_owed_reply_does_not_reach_another_table() -> void:
	await _chooses("Mine", true)
	_t.main._solo_pending_replies = 1
	var foes := _replies_seeing(_unit("Other"))
	_t.main.radial_menu_controller.card_toggle_activation(_unit("Mine"))
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("fixture: the choice is not over yet").is_null()
	_t.main._table_generation += 1
	await get_tree().create_timer(3.0).timeout
	assert_array(foes).override_failure_message("a reply on another table:\n" + "\n".join(_t.lines)).is_empty()
	assert_int(_t.main._solo_pending_replies).is_equal(1)


## The unit whose player chooses is destroyed, or taken back to its army tray: nobody is left who could choose, and that is a no. The
## computer replies once, the partner may begin, and nothing is handed on, also when the player clicks a unit on offer in the same frame.
func test_a_unit_that_is_gone_hands_on_nothing(how: String, alone: bool, clicks: bool, test_parameters := [["destroyed", false, false],
		["destroyed", true, false], ["tray", true, false], ["destroyed", true, true], ["tray", true, true]]) -> void:
	await _chooses("Mine", alone)
	var mine := _unit("Mine")
	var other := _unit("Other")
	await _t.prepare_pick(other)
	var foes := _replies_seeing(other)
	if how == "tray":
		var tray := Node3D.new()
		tray.set_meta("tray_size", Vector2(1.0, 1.0))
		_t.main.add_child(tray)
		tray.global_position = Vector3(3.0, 0.0, 0.0)
		_t.main.opr_army_manager.army_trays[1] = tray
		for m: ModelInstance in mine.models:
			m.node.global_position = tray.global_position
	else:
		for m: ModelInstance in mine.models:
			m.apply_damage(9)
	if clicks:
		assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("fixture: a frame went by before the click").is_same(mine)
		assert_bool(await SoloHarness.click_target(_t.main, other)).is_true()
	await _until_replied(foes)
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("the choice stands:\n" + "\n".join(_t.lines)).is_null()
	assert_array(foes).override_failure_message("one reply:\n" + "\n".join(_t.lines)).is_equal([false])
	assert_bool(other.was_activated_via_coordinate()).is_false()
	assert_int(_t.main._solo_pending_replies).is_zero()
	if not alone:
		assert_str(_asks(1, "Theirs")).is_empty()


## The mark of the unit whose player chooses is taken back, or the round goes on: the choice is over. Esc finds nothing, the computer
## owes nothing for it, and the next unit begins; the unit itself begins anew and is asked again.
func test_the_choice_ends_with_its_activation(alone: bool, how: String, test_parameters := [[false, "undone"], [true, "undone"], [true, "again"], [false, "round"], [true, "round"]]) -> void:
	await _chooses("Mine", alone)
	var mine := _unit("Mine")
	var other := _unit("Other")
	var foes := _replies_seeing(other)
	if how == "round":
		_t.main._do_next_round()
	else:
		await _t.main.radial_menu_controller.card_toggle_activation(mine)
	await _t.runner.simulate_frames(10)
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("the choice stands:\n" + "\n".join(_t.lines)).is_null()
	assert_int(_t.count("Coordinate: hand-off cancelled — " + ("round ended" if how == "round" else "activation undone"))).is_equal(1)
	_no()
	await get_tree().create_timer(1.5).timeout
	assert_int(_t.count("Coordinate: Mine declines the hand-off — its activation ends here")).override_failure_message("Esc answers a choice that is over").is_zero()
	if how == "round":
		assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
		return
	assert_array(foes).override_failure_message("a reply to nothing:\n" + "\n".join(_t.lines)).is_empty()
	var next := mine if how == "again" else other
	assert_bool(await _t.start(next)).override_failure_message("\n".join(_t.lines)).is_true()
	(func() -> void: await _t.end(next)).call()
	await _t.runner.simulate_frames(10)
	assert_object(SoloHarness.targeting_unit(_t.main)).is_same(mine if how == "again" else null)
	_no()
	await _until_replied(foes)
	assert_array(foes).override_failure_message("one reply:\n" + "\n".join(_t.lines)).is_equal([how != "again"])


## The player who chooses starts no other unit meanwhile either: at the host's table, at a guest's, and alone against the computer.
func test_the_player_who_chooses_begins_nothing_else(called: String, alone: bool, test_parameters := [["Mine", false], ["Theirs", false], ["Mine", true]]) -> void:
	await _chooses(called, alone)
	var other := "Friend" if called == "Theirs" else "Other"
	_press(other)
	await _t.runner.simulate_frames(10)
	_untouched(other)
	assert_array(_sent("activation_ask")).override_failure_message("the host is asked for a second start").is_empty()
	assert_int(_t.count("Coordinate: choose a friendly unit or decline first")).is_equal(1)
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("the choice is gone").is_same(_unit(called))


## The room went to manual rules while the guest was choosing. Its End comes after that, and nothing stays reserved here.
func test_an_end_after_the_switch_to_manual_rules_frees_the_start() -> void:
	await _table(false)
	_t.main.solo_ai_slots = {}
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var theirs := _unit("Theirs")
	_t.net.command_received.emit("activation_start", {"unit": theirs.unit_id, "nr": 1, "round": 1, "table": _t.net.table_number.wire()}, GUEST)
	_t.net.command_received.emit("table_stands", {"attempt": _t.net.table_number.sent_to([GUEST]), "choosing": theirs.unit_id}, GUEST)
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.MANUAL, "Ada")).is_true()
	assert_str(str(CoreActivation.told_start(GUEST).get("unit", ""))).is_equal(theirs.unit_id)
	_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": "sync_unit_activation", "a": [theirs.unit_id, true, 1, 1]},
		_t.net.table_number.wire()))
	await _t.runner.simulate_frames(3)
	assert_bool(theirs.is_activated).is_true()
	assert_dict(CoreActivation.told_start(GUEST)).is_empty()


## Nobody is there to end it: the player reads that, and not that somebody without a name plays on.
func test_a_start_whose_player_was_lost_says_so() -> void:
	await _table(false)
	_t.net.command_received.emit("activation_start", {"unit": _unit("Theirs").unit_id, "nr": 1, "round": _t.main.opr_army_manager.current_round,
		"table": _t.net.table_number.wire()}, GUEST)
	_t.guest_leaves()
	await _press("Mine")
	_untouched("Mine")
	assert_bool(_t.toast_shows("Wait. Theirs: its player is away.")).override_failure_message(_t.toast_text()).is_true()


## The host's word cannot leave its table: what it granted is free again.
func test_a_word_that_cannot_be_sent_grants_nothing() -> void:
	await _table(false)
	_t.net.sends = false
	assert_str(_asks(7, "Theirs")).is_empty()
	_t.net.sends = true
	await _press("Mine")
	assert_bool(CoreActivation.session_open(_unit("Mine").unit_id)).override_failure_message("it holds the host").is_true()


## A round that closes still throws and asks: nothing is granted from its first wait until the next one stands. `how` it
## closes: Next Round while a morale test is still owed for wounds taken off by hand, or the question about Second Wind once the
## last unit is through, against the computer and between two players (by itself, and by Next Round).
func test_nothing_begins_while_a_round_closes(how: String, test_parameters := [["wounds"], ["last unit"], ["two players"], ["two press"]]) -> void:
	await _table(false)
	SoloHarness.instant(_t.main, false)   # its dice take their time
	var all := ["Mine", "Other", "Theirs", "Foe"].map(_unit)
	if how == "wounds":
		_wounded_by_hand()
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


## The computer's next unit waits for a player's granted start and then acts: it does not pass and forgets nothing.
func test_the_computer_waits_for_a_granted_start() -> void:
	await _table(false)
	assert_str(_asks(7, "Theirs")).is_empty()
	var ended: Array = []
	ReplacedTable.computer_activation(_t.main, ended)
	await get_tree().create_timer(1.0).timeout
	assert_array(ended).override_failure_message("the computer acted or passed").is_empty()
	assert_bool(_unit("Foe").is_activated).is_false()
	_gives_back(7)
	var until := Time.get_ticks_msec() + 20000
	while ended.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(_unit("Foe").is_activated).override_failure_message("the computer's unit never acted").is_true()
	assert_str(_asks(8, "Theirs")).override_failure_message("the computer is done").is_empty()


## Two units of the computer near each other. Both carry Coordinate: whichever it picks first hands over, and there it ends.
## Nobody is in reach of their weapons, so no player is asked for dice.
func _two_that_hand_over() -> Array:
	_unit("Foe").is_activated = true
	return [0.0, 5.0].map(func(x: float) -> GameUnit:
		var u := _t.unit("gf", 3, "Herald %d" % int(x), 3, 1, x, -16.0,
			{"name": "Pistol", "range_in": 2, "attacks": 1, "count": 3, "rules": []}, ["Coordinate"])
		u.unit_properties["faction_folder"] = "human_defense_force"   # the book that has the rule
		return u)


func _until(ended: Array) -> void:
	var until := Time.get_ticks_msec() + 15000
	while ended.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame


## A unit of the computer hands over by Coordinate: its friend acts in the same turn and on the same grant, which goes back
## once, after both. If the friend asked for its own, the computer would wait for itself.
func test_the_computer_hands_over_on_one_grant(guest: bool, test_parameters := [[false], [true]]) -> void:
	await _table(guest)
	var two := _two_that_hand_over()
	var ended: Array = []
	ReplacedTable.computer_activation(_t.main, ended)
	if guest:
		await _t.runner.simulate_frames(3)
		_answer("")
	await _until(ended)
	assert_array(ended).override_failure_message("the computer waits for itself\n" + "\n".join(_t.lines)).is_equal([true])
	assert_int(_t.count("Coordinate: ")).override_failure_message("\n".join(_t.lines)).is_greater(0)
	assert_array(two.map(func(u: GameUnit) -> bool: return u.is_activated)).is_equal([true, true])
	if guest:
		var asks := _sent("activation_ask")
		assert_int(asks.size()).override_failure_message(str(asks)).is_equal(2)
		assert_int(int(asks[1].get("over", 0))).override_failure_message("the grant is not given back").is_equal(int(asks[0]["nr"]))
	else:
		assert_dict(ActionReservation.open_grant).is_empty()
		assert_str(_asks(8, "Theirs")).override_failure_message("the computer is done").is_empty()


## The link breaks while a guest's table plays the computer's unit: that turn is void, so it hands over to nobody.
func test_a_void_turn_of_the_computer_hands_over_to_nobody() -> void:
	await _table(true)
	var two := _two_that_hand_over()
	var ended: Array = []
	SoloHarness.instant(_t.main, false)   # its unit acts one frame after the host's word
	ReplacedTable.computer_activation(_t.main, ended)
	await _t.runner.simulate_frames(3)
	_answer("")
	SoloHarness.instant(_t.main)
	_t.main._on_host_paused()
	assert_array(ended).override_failure_message("fixture: the turn is over before the link").is_empty()
	await _until(ended)
	assert_array(ended).is_equal([true])
	assert_int(two.filter(func(u: GameUnit) -> bool: return u.is_activated).size()).override_failure_message("\n".join(_t.lines)).is_equal(1)


## A guest's table plays the computer's reply and waits for the host. The round goes on, or the host's link breaks: the reply is
## void and is not asked for in the next round. While somebody else plays it is asked for again.
func test_a_guests_computer_turn_does_not_outlive_its_round(what: String, test_parameters := [["round"], ["link"], ["nothing"]]) -> void:
	await _table(true)
	var ended: Array = []
	ReplacedTable.computer_activation(_t.main, ended)
	await _t.runner.simulate_frames(3)
	assert_int(_sent("activation_ask").size()).is_equal(1)
	_answer("Wait. Ada is playing Mine.")
	if what == "round":
		_t.main.opr_army_manager.advance_round()
	elif what == "link":
		_t.main._on_host_paused()
	_t.net.wire.clear()
	await get_tree().create_timer(1.3).timeout
	assert_bool(_unit("Foe").is_activated).is_false()
	if what == "nothing":
		assert_array(ended).is_empty()
		assert_int(_sent("activation_ask").size()).override_failure_message("it does not ask again").is_greater(0)
	else:
		assert_array(ended).override_failure_message("it still waits").is_equal([true])
		assert_array(_sent("activation_ask")).override_failure_message("it asks for a turn of the next round").is_empty()


## The battle ends while the computer of the host's or of a guest's table still waits for its turn: it stops asking.
func test_a_waiting_computer_ends_with_the_battle(guest: bool, test_parameters := [[false], [true]]) -> void:
	await _table(guest)
	if not guest:
		assert_str(_asks(7, "Theirs")).is_empty()
	var ended: Array = []
	ReplacedTable.computer_activation(_t.main, ended)
	await _t.runner.simulate_frames(3)
	if guest:
		_answer("Wait. Ada is playing Mine.")
	assert_array(ended).override_failure_message("fixture: it does not wait").is_empty()
	_t.main._solo_game_finished = true
	await get_tree().create_timer(1.3).timeout
	var stopped := ended.duplicate()
	_t.main._solo_game_finished = false
	assert_array(stopped).override_failure_message("it asks for ever").is_equal([true])
	assert_bool(_unit("Foe").is_activated).is_false()


## The computer's ask of a guest's table comes one round late: refused, and it holds nobody. The new round's own turn of the
## computer is played once.
func test_a_computers_ask_of_the_round_before_is_refused() -> void:
	await _table(false)
	_t.unit("gf", 3, "Second", 3, 1, 10.0, -12.0, {}, [])
	RoundHarness.set_ai_took_last(_t.main, false)   # a player had the last activation: the computer opens the next round
	var late := {"nr": 7, "unit": "", "round": 1, "table": _t.net.table_number.wire()}
	assert_bool(await _t.confirm_next_round()).is_true()
	_t.net.wire.clear()
	_t.net.command_received.emit("activation_ask", late, GUEST)
	assert_str(str(_sent("activation_answer")[0]["no"])).is_not_empty()
	var until := Time.get_ticks_msec() + 20000
	while (ReplacedTable.round_flow(_t.main) > 0 or _t.main._solo_ai_busy) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	_t.net.command_received.emit("activation_ask", late, GUEST)   # and once more when nobody plays
	assert_str(str(_sent("activation_answer")[-1]["no"])).is_not_empty()
	assert_dict(ActionReservation.open_grant).is_empty()
	await _t.runner.simulate_frames(30)
	assert_int([_unit("Foe"), _unit("Second")].filter(func(u: GameUnit) -> bool: return u.is_activated).size()) \
		.override_failure_message("the computer opens the round once\n" + "\n".join(_t.lines)).is_equal(1)


## The computer of the host's table still waits for its turn: Next Round waits for it, so no reply reaches into the next round.
func test_next_round_waits_for_the_computers_turn() -> void:
	await _table(false)
	_t.net.command_received.emit("activation_start", {"unit": _unit("Theirs").unit_id, "nr": 1, "round": 1,
		"table": _t.net.table_number.wire()}, GUEST)
	_t.main._solo_ai_busy = true
	assert_bool(await _t.confirm_next_round()).is_false()
	assert_bool(_t.toast_shows("Wait for the computer to finish its activation.")).is_true()
	_t.main._solo_ai_busy = false
	assert_bool(await _t.confirm_next_round()).is_true()


## The host judges the start as its own table stands when it looks at it.
func test_the_host_refuses_what_may_not_start(what: String, test_parameters := [["not theirs"], ["spent"], ["gone"], ["computer"],
		["match over"], ["coordinate"], ["reserve"], ["round"], ["by hand"]]) -> void:
	await _table(false)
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


## The open question after an End, or null.
func _redeploy_card() -> PromptCard:
	for c in _t.main.get_children():
		if c is PromptCard and (c as PromptCard).title == "Ambush Re-Deployment":
			return c
	return null


## After an End the player may still be asked whether the unit leaves for Ambush. Until that is answered nobody else begins,
## against the computer as between two players: the unit would go while somebody already plays.
func test_nobody_begins_while_a_guest_is_asked_after_the_end(leaves: bool, test_parameters := [[false], [true]]) -> void:
	await _table(true)
	SoloHarness.instant(_t.main, false)   # a batch table asks no question
	var theirs := _unit("Theirs")
	theirs.unit_properties["special_rules"] = ["Ambush", "Ambush Re-Deployment"]
	_press("Theirs")
	await _t.runner.simulate_frames(3)
	_answer("")
	await _t.runner.simulate_frames(5)
	assert_bool(CoreActivation.session_open(theirs.unit_id)).override_failure_message("fixture: it is not played").is_true()
	_t.net.wire.clear()
	_t.main.radial_menu_controller.card_end_activation(theirs)
	await _t.runner.simulate_frames(10)
	var marks := func() -> int:
		return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "rpc" and f["p"]["m"] == "sync_unit_activation").size()
	assert_object(_redeploy_card()).override_failure_message("fixture: nothing is asked\n" + "\n".join(_t.lines)).is_not_null()
	assert_int(marks.call()).override_failure_message("the host hears of the End while the question is open").is_equal(0)
	_redeploy_card().resolve(leaves)
	await _t.runner.simulate_frames(10)
	assert_int(marks.call()).override_failure_message("\n".join(_t.lines)).is_equal(1)
	assert_object(_redeploy_card()).override_failure_message("asked twice").is_null()
	assert_bool(SoloController.unit_in_reserve(theirs)).is_equal(leaves)
	var asked := _sent("activation_ask").filter(func(p: Dictionary) -> bool: return p.get("unit") == "")
	assert_int(asked.size()).override_failure_message("the host drives the computer:\n" + "\n".join(_t.lines)).is_equal(0)


## The same for the host's own unit: a guest's start is refused as long as the question is open.
func test_nobody_begins_while_the_host_is_asked_after_the_end() -> void:
	await _table(false)
	SoloHarness.instant(_t.main, false)   # a batch table asks no question
	var mine := _unit("Mine")
	mine.unit_properties["special_rules"] = ["Ambush", "Ambush Re-Deployment"]
	await _press("Mine")
	_t.main.radial_menu_controller.card_end_activation(mine)
	await _t.runner.simulate_frames(10)
	assert_object(_redeploy_card()).override_failure_message("fixture: nothing is asked\n" + "\n".join(_t.lines)).is_not_null()
	assert_str(_asks(7, "Theirs")).contains("is playing Mine")
	_redeploy_card().resolve(false)
	await _t.runner.simulate_frames(3)
	assert_bool(CoreActivation.session_open(mine.unit_id)).is_false()


## Reinforcement takes a Shaken unit off the table at any time, also a spent one and on the other side's turn, but not while
## somebody plays: its models would go in the middle of an attack on them.
func test_a_unit_leaves_for_its_reinforcement_when_nobody_plays() -> void:
	await _table(true)
	var theirs := _unit("Theirs")
	theirs.unit_properties["special_rules"] = ["Reinforcement"]
	theirs.is_shaken = true
	theirs.activate(1)
	_t.main.radial_menu_controller.radial_menu.action_selected.emit("reinforce", {"game_unit": theirs})
	await _t.runner.simulate_frames(3)
	assert_int(_sent("activation_ask").size()).override_failure_message("the host is not asked").is_equal(1)
	assert_int(theirs.get_alive_count()).override_failure_message("gone before the host has answered").is_equal(3)
	_answer("Wait. Ada is playing Mine.")
	await _t.runner.simulate_frames(3)
	assert_int(theirs.get_alive_count()).is_equal(3)
	assert_bool(_t.toast_shows("Wait. Ada is playing Mine.")).is_true()
	_t.net.wire.clear()
	_t.main.radial_menu_controller.radial_menu.action_selected.emit("reinforce", {"game_unit": theirs})
	await _t.runner.simulate_frames(3)
	_answer("")
	await _t.runner.simulate_frames(10)
	assert_int(theirs.get_alive_count()).override_failure_message("\n".join(_t.lines)).is_equal(0)
	assert_array(_sent("activation_ask").back().keys()).override_failure_message("its grant still holds the others").contains(["over"])


## The same at the host: what a start may not do (a spent unit) is no reason here, but who plays is.
func test_the_host_lets_a_unit_leave_when_nobody_plays() -> void:
	await _table(false)
	_unit("Theirs").activate(1)
	assert_str(_asks(5, "Theirs")).override_failure_message("fixture: a spent unit may start").is_not_empty()
	await _press("Mine")
	assert_str(_asks(6, "Theirs", GUEST, true)).contains("is playing Mine")
	CoreActivation.reset_all(_t.main)   # without an End: the computer does not answer it
	assert_str(_asks(7, "Theirs", GUEST, true)).is_empty()
	_gives_back(7)
	assert_str(_asks(8, "Mine", GUEST, true)).override_failure_message("it is not their unit").is_not_empty()
