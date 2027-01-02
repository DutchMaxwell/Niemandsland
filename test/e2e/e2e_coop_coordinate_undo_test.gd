extends GdUnitTestSuite
## Coordinate with two players against the computer: who may be named, who plays the named unit, and what an undo takes back at every table.
## Real: main.tscn, the card's Activate, End and undo, the rings, and the frames of the other player as they arrive.

const GUEST := 2
const SAVE := "user://coop_coordinate.nml"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _table(guest: bool) -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.start(_t.main, [3], 1)
	_t.unit("gf", 1, "Mine", 1, 1, 0.0, 12.0, {}, [])
	_t.unit("gf", 1, "Other", 1, 1, 10.0, 12.0, {}, [])
	_t.unit("gf", 2, "Theirs", 1, 1, -10.0, 12.0, {}, [])
	_t.unit("gf", 2, "Friend", 1, 1, -16.0, 12.0, {}, [])
	_t.unit("gf", 3, "Foe", 1, 1, 0.0, -12.0, {}, [])
	_t.seat_guest(30.0)
	_t.net.player_names = {1: "Ada", GUEST: "Bo"}
	_t.net.host_grants = true
	if guest:
		_t.net.is_host = false
		_t.net.my_slot = GUEST
		_t.net.my_peer = GUEST
	await _t.runner.simulate_frames(3)
	_t.net.wire.clear()


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


func _open_offer(called: String) -> GameUnit:
	var bearer := _unit(called)
	bearer.unit_properties.merge({"faction_folder": "human_defense_force", "special_rules": ["Coordinate"]}, true)
	SoloHarness.instant(_t.main, false)
	assert_bool(await _t.start(bearer)).is_true()
	(func() -> void: await _t.end(bearer)).call()
	await _t.runner.simulate_frames(10)
	assert_object(SoloHarness.targeting_unit(_t.main)).override_failure_message("no offer").is_same(bearer)
	assert_int(_t.main._table_coordinate_bearer_id) \
		.override_failure_message("the offer with a computer seat did not register its bearer").is_equal(bearer.get_instance_id())
	_t.net.wire.clear()
	return bearer


func _undo_after_offer(called: String, guest: bool) -> void:
	await _table(guest)
	var bearer := await _open_offer(called)
	var receiver := _unit("Friend" if called == "Theirs" else "Other")
	await _t.main.radial_menu_controller.card_toggle_activation(bearer)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.main._solo_target_mode.has("coordinate")) \
		.override_failure_message("the rings stay after undo").is_false()
	assert_int(_t.count("Coordinate: hand-off cancelled — activation undone")).is_equal(1)
	await SoloHarness.click_target(_t.main, receiver)
	await _t.runner.simulate_frames(10)
	assert_int(_t.main._solo_coordinate_hold_id).override_failure_message("a hand-off was booked after undo").is_zero()
	assert_bool(receiver.was_activated_via_coordinate()).is_false()
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "coordinate_activation").size()) \
		.override_failure_message("the partner was asked for a hand-off after undo").is_zero()


func test_host_undo_after_offer_removes_rings() -> void:
	await _undo_after_offer("Mine", false)


func test_guest_undo_after_offer_removes_rings() -> void:
	await _undo_after_offer("Theirs", true)


func _side_of_two(guest: bool) -> void:
	await _table(guest)
	_t.main.solo_coop_table = true
	_t.main.object_manager._network_manager = _t.net   # who owns a unit is asked there


## A real click on the ring of `unit`.
func _name_next(unit: GameUnit) -> bool:
	await _t.prepare_pick(unit)
	var clicked: bool = await SoloHarness.click_target(_t.main, unit)
	await _t.runner.simulate_frames(5)
	return clicked


func _sent_marks(unit: GameUnit) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f).contains("activated_via_coordinate") and str(f).contains(unit.unit_id))


## The turn belongs to the team (AoF: Skirmish Advanced Rules v3.6.1 p.50, Team Games): a unit of the partner is a friend as well. The host names it, the host
## cannot play it, its own player can, and the computer answers the pair once.
func test_the_host_hands_on_to_the_partners_unit() -> void:
	await _side_of_two(false)
	var bearer := await _open_offer("Mine")
	var partners := _unit("Theirs")
	assert_bool(await _name_next(partners)).override_failure_message("the click finds nobody").is_true()
	assert_array([bearer.is_activated, partners.was_activated_via_coordinate(), SoloHarness.coordinate_hold(_t.main)]) \
		.is_equal([true, true, partners.get_instance_id()])
	assert_array(_sent_marks(partners)).override_failure_message("the partner's table does not hear of it").is_not_empty()
	assert_bool(await _t.start(partners)).override_failure_message("the host plays a unit of the partner").is_false()
	assert_int(_t.main._solo_pending_replies).is_equal(1)
	SoloHarness.hold_ai_reply(_t.main)   # its answer is only counted
	_t.net.sync_unit_activation(partners.unit_id, true, 1)
	await _t.runner.simulate_frames(5)
	assert_array([SoloHarness.coordinate_hold(_t.main), _t.main._solo_pending_replies]).is_equal([0, 1])   # held, answers owed


## A guest names a unit of the host: its own table asks the host, and the host says yes.
func test_a_guest_hands_on_to_the_hosts_unit() -> void:
	await _side_of_two(true)
	await _open_offer("Theirs")
	var hosts := _unit("Mine")
	assert_bool(await _name_next(hosts)).override_failure_message("the click finds nobody").is_true()
	var asks := _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "coordinate_activation")
	assert_int(asks.size()).override_failure_message("the host is not asked").is_equal(1)
	if asks.is_empty():
		return
	var ask: Dictionary = asks[0]["p"]
	_t.teardown()
	await _side_of_two(false)
	var theirs := _unit("Theirs")
	theirs.unit_properties.merge({"faction_folder": "human_defense_force", "special_rules": ["Coordinate"]}, true)
	_t.net.command_received.emit("coordinate_activation", ask.merged({"unit": theirs.unit_id, "receiver": _unit("Mine").unit_id}, true), GUEST)
	await _t.runner.simulate_frames(5)
	assert_array([theirs.is_activated, _unit("Mine").was_activated_via_coordinate(), SoloHarness.coordinate_hold(_t.main)]) \
		.override_failure_message("the host says no").is_equal([true, true, _unit("Mine").get_instance_id()])
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message("the host cannot play its own unit").is_true()


## The bearer's activation is taken back before the partner has begun: the partner's table hears that its unit is not next any more. `by`: the host
## takes back its own bearer, or a guest its own.
func test_an_undo_takes_the_mark_from_the_partners_unit(by: String, test_parameters := [["host"], ["guest"]]) -> void:
	await _side_of_two(false)
	var bearer: GameUnit
	var named := _unit("Theirs" if by == "host" else "Mine")
	if by == "host":
		bearer = await _open_offer("Mine")
		await _name_next(named)
	else:
		bearer = _unit("Theirs")
		bearer.unit_properties.merge({"faction_folder": "human_defense_force", "special_rules": ["Coordinate"]}, true)
		_t.net.command_received.emit("coordinate_activation", {"nr": 1, "unit": bearer.unit_id, "receiver": named.unit_id, "round": 1}, GUEST)
	await _t.runner.simulate_frames(5)
	assert_bool(named.was_activated_via_coordinate()).override_failure_message("fixture: nothing was handed on").is_true()
	_t.net.wire.clear()
	if by == "host":
		await _t.main.radial_menu_controller.card_toggle_activation(bearer)
	else:
		_t.net.sync_unit_activation(bearer.unit_id, false, 0)
	await _t.runner.simulate_frames(5)
	assert_array([named.was_activated_via_coordinate(), SoloHarness.coordinate_hold(_t.main), _t.main._solo_pending_replies]) \
		.override_failure_message("mark, held, answers owed").is_equal([false, 0, 0])
	assert_array(_sent_marks(named)).override_failure_message("the other tables keep the mark").is_not_empty()


## The partner has left before its unit began: nobody is stuck, the host goes on with a unit of its own and the hand-off lapses.
func test_the_side_goes_on_when_the_partner_has_left() -> void:
	await _side_of_two(false)
	await _open_offer("Mine")
	await _name_next(_unit("Theirs"))
	assert_bool(_unit("Theirs").was_activated_via_coordinate()).override_failure_message("fixture: nothing was handed on").is_true()
	_t.guest_leaves()
	assert_bool(await _t.start(_unit("Other"))).is_true()
	RoundHarness.hold_ai_reply_from(_t.main, _t.main.radial_menu_controller.activation_committed)   # held earlier it would refuse the End
	await _t.end(_unit("Other"))
	assert_array([_unit("Other").is_activated, _unit("Theirs").was_activated_via_coordinate(), SoloHarness.coordinate_hold(_t.main)]).is_equal([true, false, 0])
	assert_int(_t.count("Coordinate: the hand-off to Theirs lapses")).is_equal(1)


## What this table has told the others of units and turns.
func _heard() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f["t"] == "rpc" and str(f["p"]["m"]) in ["sync_unit_property", "sync_unit_activation", "sync_turn_state"]).map(func(f: Dictionary) -> Dictionary: return f["p"])


## The same words arrive at the table that stands here now. After each of them a save would be sound: no mark without the unit that gave it.
func _hear(told: Array) -> void:
	for call: Dictionary in told:
		_t.net.callv(call["m"], call["a"])
		for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
			assert_bool(unit.was_activated_via_coordinate() and not unit.unit_properties.has("coordinate_bearer")) \
				.override_failure_message("after %s: %s is marked and nobody has marked it" % [call, unit.get_name()]).is_false()


## Saves this table and opens the file at a new host's.
func _the_host_opens_this_tables_file() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:   # a file holds what stands on the table
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.teardown()
	await _side_of_two(false)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(4)


## The host hands on to the guest's unit, and the game goes on from the file the guest has saved: the host takes its bearer back, and the
## hand-off, its mark and the computer's answer go with it.
func test_the_guests_file_knows_who_handed_on() -> void:
	await _side_of_two(false)
	await _open_offer("Mine")
	await _name_next(_unit("Theirs"))
	var told := _heard()
	_t.teardown()
	await _side_of_two(true)
	_t.net.sync_unit_activation(_unit("Mine").unit_id, true, 1)   # the host tells the End before it asks who is next
	_hear(told)
	var guest := _hand_off_state()
	await _the_host_opens_this_tables_file()
	assert_object(_unit("Mine")).override_failure_message("fixture: the file is empty").is_not_null()
	var loaded := _hand_off_state()
	assert_array(loaded).override_failure_message("fixture: loaded %s, at the guest %s, told %s\n%s" % [loaded, guest, told, "\n".join(_t.lines)]).is_equal([true, true, true, 1])
	await _t.main.radial_menu_controller.card_toggle_activation(_unit("Mine"))
	await _t.runner.simulate_frames(5)
	var after := _hand_off_state()
	assert_array(after).override_failure_message("bearer spent, mark, held, answers owed: %s" % [after]).is_equal([false, false, false, 0])
	assert_bool(await _t.start(_unit("Other"))).override_failure_message("the host can start nothing else").is_true()


## Mine spent, Theirs marked, somebody held, answers owed.
func _hand_off_state() -> Array:
	return [_unit("Mine").is_activated, _unit("Theirs").was_activated_via_coordinate(), SoloHarness.coordinate_hold(_t.main) != 0, _t.main._solo_pending_replies]


## A guest's pick, agreed by the host. What the guest's table sends while it carries out the yes reaches the host only after Next Round: the
## host's unit begins that round without a mark.
func test_a_guests_late_word_marks_nobody_in_the_next_round() -> void:
	await _side_of_two(true)
	await _open_offer("Theirs")
	await _name_next(_unit("Mine"))
	var asks := _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "coordinate_activation")
	assert_int(asks.size()).override_failure_message("fixture: the host is not asked").is_equal(1)   # and the net has answered yes
	assert_array([_unit("Mine").was_activated_via_coordinate(), _unit("Mine").unit_properties.get("coordinate_bearer")]) \
		.override_failure_message("the guest's own table: marked, by whom").is_equal([true, _unit("Theirs").unit_id])
	var late := _heard()
	_t.teardown()
	await _side_of_two(false)
	var theirs := _unit("Theirs")
	theirs.unit_properties.merge({"faction_folder": "human_defense_force", "special_rules": ["Coordinate"]}, true)
	_t.net.command_received.emit("coordinate_activation", {"nr": 1, "unit": theirs.unit_id, "receiver": _unit("Mine").unit_id, "round": 1}, GUEST)
	await _t.runner.simulate_frames(5)
	assert_bool(_unit("Mine").was_activated_via_coordinate()).override_failure_message("fixture: the host says no").is_true()
	RoundHarness.hold_ai_reply_from(_t.main, _t.main.opr_army_manager.round_advanced)
	assert_bool(await _t.confirm_next_round()).override_failure_message("fixture: Next Round is refused").is_true()
	assert_array([_t.main.opr_army_manager.current_round, _unit("Mine").was_activated_via_coordinate()]).override_failure_message("fixture: round, mark").is_equal([2, false])
	_hear(late)
	assert_bool(_unit("Mine").was_activated_via_coordinate()).override_failure_message("marked in the next round, and nobody takes it away").is_false()


func _foes_done() -> int:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return u.get_name().begins_with("Foe") and u.is_activated).size()


func _until(ready: Callable, limit_ms := 20000) -> bool:
	var end := Time.get_ticks_msec() + limit_ms
	while not ready.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return ready.call()


## While the partner's unit is open the host presses F11 (the computer plays its whole side) or passes its turn (Delayed Action): it reads who
## plays, and the computer does not wait to begin in between. The partner ends that unit and names Friend: nobody acts before Friend, the
## host's table lets Friend begin, and the pair earns one reply. Or it names nobody: the reply comes at once. Then the host may do either.
func test_the_computer_does_not_wait_into_a_partners_hand_off(passes: bool, names: bool,
		test_parameters := [[false, true], [true, true], [false, false], [true, false]]) -> void:
	await _side_of_two(false)
	for i in (5 if passes else 2):
		_t.unit("gf", 3, "Foe%d" % i, 1, 1, 8.0 * i - 20.0, -12.0, {}, [])
	_t.unit("gf", 1, "Guard", 1, 12, 14.0, 14.0, {}, ["Delayed Action"])   # the computer's reply does not kill it
	var bearer := _unit("Theirs")
	var friend := _unit("Friend")
	bearer.unit_properties.merge({"faction_folder": "human_defense_force", "special_rules": ["Coordinate"]}, true)
	_guest_says("activation_start", bearer, 1)
	_ends_the_hosts_turn(passes)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.toast_shows("Wait. Bo is playing Theirs.")).override_failure_message("nothing says why: %s" % _t.toast_text()).is_true()
	if names:
		await _names_and_plays(bearer, friend)
	else:
		_t.net.sync_unit_activation(bearer.unit_id, true, 1)
	assert_bool(await _until(func() -> bool: return _foes_done() == 1)).override_failure_message("no reply:\n" + "\n".join(_t.lines)).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("one reply to the pair:\n" + "\n".join(_t.lines)).is_equal(1)
	_ends_the_hosts_turn(passes)
	assert_bool(await _until(func() -> bool: return _foes_done() == (2 if passes else 3), 45000)).override_failure_message("now it may:\n" + "\n".join(_t.lines)).is_true()


func _names_and_plays(bearer: GameUnit, friend: GameUnit) -> void:
	_t.net.command_received.emit("coordinate_activation", {"nr": 1, "unit": bearer.unit_id, "receiver": friend.unit_id, "round": 1}, GUEST)
	await _t.runner.simulate_frames(5)
	assert_bool(friend.was_activated_via_coordinate()).override_failure_message("fixture: no hand-off: %s" % [_t.lines]).is_true()
	await get_tree().create_timer(4.0).timeout
	assert_int(_foes_done()).override_failure_message("the computer plays under the hand-off:\n" + "\n".join(_t.lines)).is_zero()
	_ends_the_hosts_turn(false)
	await _t.runner.simulate_frames(5)
	assert_str(_t.toast_text()).is_equal("Coordinate: Friend activates next")   # only the partner can undo Theirs
	_t.net.wire.clear()
	_guest_says("activation_ask", friend, 2)
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "activation_answer").map(func(f: Dictionary) -> String: return f["p"]["no"])) \
		.override_failure_message("Friend may not begin: %s" % [_t.net.wire]).is_equal([""])
	_guest_says("activation_start", friend, 2)
	_t.net.command_received.emit("activation_ask", {"over": 2, "table": _t.net.table_number.wire()}, GUEST)   # and gives its grant back
	_t.net.sync_unit_activation(friend.unit_id, true, 1)


func _guest_says(word: String, unit: GameUnit, nr: int) -> void:
	_t.net.command_received.emit(word, {"unit": unit.unit_id, "nr": nr, "round": 1, "table": _t.net.table_number.wire()}, GUEST)


func _ends_the_hosts_turn(passes: bool) -> void:
	if passes:
		await _t.main.solo_begin_pass(_unit("Guard"))
		return
	var key := InputEventKey.new()
	key.keycode = KEY_F11
	key.pressed = true
	_t.main.get_viewport().push_input(key)
