extends GdUnitTestSuite
## Whoever opens a save as host chooses which of the armies they play, before the room opens or, in an open room, before the
## saved table replaces the old one. The other player gets the seat that is left.
## Real: the main scene, its question and keys, save and load, the book of seats, the roll-off, the Ready gate, setup answers.
## Constructed: the room. The relay is not asked, and what the guest gets is read from the wire.

const ArmyChoice := preload("res://scripts/hud/army_choice.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const HostSeat := preload("res://test/support/host_seat_facade.gd")
const SAVE := "user://host_chooses_an_army_test.json"
const REDEPLOY := "redeploy_step"
const PLAYING := OPRArmyManager.GamePhase.PLAYING

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	DirAccess.remove_absolute(SAVE)


func _list(id: String, called: String) -> Dictionary:
	return {"id": id, "name": called, "gameSystem": "gf", "specialRules": [], "units": [{"id": id, "selectionId": id + "s",
		"name": called + " unit", "size": 5, "cost": 100, "quality": 4, "defense": 4, "rules": [], "items": [], "upgrades": [],
		"selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w", "name": "Rifle", "range": 24,
		"attacks": 1, "count": 5, "specialRules": []}]}]}


## A table with the armies One (Player 1) and Two (Player 2, the computer's when `computer`).
func _table(seat: String, computer := false) -> void:
	_t = await SkirmishTable.boot(self, seat)
	await _t.import_data(_list("a", "One"), 1)
	await _t.import_data(_list("b", "Two"), 2, computer)
	await _t.runner.simulate_frames(5)


## A third person's army beside the computer at the first or second seat. Older files hold such tables; a new game offers the
## third seat to the computer only, so it does not come through the import.
func _third_army() -> void:
	var client := OPRApiClient.new()
	var army := client.build_army_offline(_list("c", "Three"))
	client.free()
	army.player_id = 3
	_t.main.opr_army_manager.armies[3] = army
	await _t.main.opr_army_manager.spawn_army(army)
	_t.main.opr_army_manager.settle_spawn_drop()
	await _t.runner.simulate_frames(5)
	assert_array(_t.main.opr_army_manager.get_game_units_for_player(3)).override_failure_message("fixture: no third army").is_not_empty()


func _question() -> PromptCard:
	for i in 60:
		var card := HostSeat.question(_t.main)
		if card != null:
			return card
		await get_tree().process_frame
	return null


func _key(code: Key) -> void:
	_t.runner.simulate_key_pressed(code)
	await _t.runner.simulate_frames(5)


func test_who_is_asked(names: Dictionary, computer: Array, units: Array, expected: Dictionary, test_parameters := [
		[{"1": "One", "2": "Two"}, [], [], {1: "One", 2: "Two"}],
		[{"2": "Two", "1": "One"}, [2.0], [], {1: "One"}],
		[{"1": "One", "2": "Two", "3": "Three"}, [2], [], {1: "One", 3: "Three"}],
		[{}, [], [2.0, 1.0, 0.0], {1: "", 2: ""}],
		[{}, [], [], {}]]) -> void:
	var state := {"army_names": names, "solo_ai_slots": computer,
		"game_units": units.map(func(pid: float) -> Dictionary: return {"unit_properties": {"player_id": pid}})}
	assert_dict(ArmyChoice.armies_of_people(state)).is_equal(expected)


## Open the save, then the room. The room opens after the answer, and the first guest gets the other army.
func test_open_the_save_then_the_room(pick_second: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H")
	var net: Node = _t.main.network_manager
	var lobby := HostSeat.start_hosting(_t.main)
	var card := await _question()
	assert_object(card).override_failure_message("nobody asked").is_not_null()
	var choices := card.rows.get_children()
	assert_array(choices.map(func(b: Button) -> String: return b.text)).is_equal(["Player 1: One", "Player 2: Two"])
	assert_array(choices.map(func(b: Button) -> bool: return HouseStyle.is_selected(b))) \
		.override_failure_message("Player 1 is not preselected").is_equal([true, false])
	assert_array(lobby.opened).override_failure_message("the room opened before the answer").is_empty()
	if pick_second:
		(choices[1] as Button).pressed.emit()
	await _key(KEY_ENTER)
	assert_array(lobby.opened).has_size(1)
	HostSeat.room_opens(_t.main)
	assert_int(net.get_my_player_slot()).is_equal(2 if pick_second else 1)
	assert_int(HostSeat.seat_of_a_new_player(net, 7, "guest")).is_equal(1 if pick_second else 2)
	assert_int(HostSeat.seat_of_a_new_player(net, 8, "third")).is_equal(3)
	net.disconnect_game()
	assert_int(net.host_seat).override_failure_message("the choice outlived its room").is_equal(1)


## The save of a game against the computer, opened before the room: the computer's army is not offered. One person is not
## asked and is Player 1; with two people the card holds their two armies only.
func test_open_a_save_with_the_computer_then_the_room(people: int, test_parameters := [[1], [2]]) -> void:
	await _table("H", true)
	if people == 2:
		await _third_army()
	_t.main.save_manager.save_game(SAVE)
	assert_int(await Import.load_save(_t.main, SAVE)).is_equal(OK)
	assert_dict(_t.main.solo_ai_slots).is_equal({2: true})
	var lobby := HostSeat.start_hosting(_t.main)
	if people == 2:
		var card := await _question()
		assert_object(card).override_failure_message("nobody asked").is_not_null()
		assert_array(card.rows.get_children().map(func(b: Button) -> String: return b.text)) \
			.is_equal(["Player 1: One", "Player 3: Three"])
		await _key(KEY_ENTER)
	else:
		await _t.runner.simulate_frames(10)
		assert_object(HostSeat.question(_t.main)).override_failure_message("asked about the computer's army").is_null()
	assert_array(lobby.opened).has_size(1)
	HostSeat.room_opens(_t.main)
	var net: Node = _t.main.network_manager
	assert_int(net.get_my_player_slot()).is_equal(1)
	assert_int(HostSeat.seat_of_a_new_player(net, 7, "guest")).override_failure_message("the guest does not get the other person's army") \
		.is_equal(3 if people == 2 else 2)


## Two people and the computer. A guest who is already in the room gets the other person's army, wherever they sat before, and
## the computer keeps its own.
func test_a_guest_in_the_room_gets_the_other_persons_army(computer: int, seats: Array, guest: int, test_parameters := [
		[2, [1, 2], 3], [3, [3, 1], 2], [3, [1, 2], 2], [1, [1, 2], 3]]) -> void:
	await _table("O")
	await _third_army()
	_t.seat_guest(30.0)
	_t.main.solo_ai_slots = {computer: true}
	_t.main.save_manager.save_game(SAVE)
	_t.net.armies_of_people = _t.real_net().armies_of_people
	_t.net.host_seat = seats[0]
	_t.net.peer_to_slot = {1: seats[0], 2: seats[1]}
	_t.net.slot_to_peer = {seats[0]: 1, seats[1]: 2}
	_t.net.slot_table_synced.connect(func() -> void: _t.net.human_slots = _t.net.peer_to_slot.values())   # as the real one answers
	assert_bool(await _load_and_take_the_first()).override_failure_message("nobody asked").is_true()
	assert_dict(_t.net.peer_to_slot).is_equal({1: 2 if computer == 1 else 1, 2: guest})
	assert_dict(_t.main.solo_ai_slots).override_failure_message("a person plays the computer's army").is_equal({computer: true})


## Saves the table as a file of an older version, which does not name the computer's seats.
func _older_save(more := {}) -> void:
	_t.main.save_manager.save_game(SAVE)
	var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	state.erase("solo_ai_slots")
	FileAccess.open(SAVE, FileAccess.WRITE).store_string(JSON.stringify(state.merged(more)))


## Loads SAVE and gives the first army to the host who is asked. True: they were asked.
func _load_and_take_the_first() -> bool:
	var done := [ERR_BUSY]
	(func() -> void: done[0] = await Import.load_save(_t.main, SAVE)).call()
	var asked := await _question() != null
	if asked:
		await _key(KEY_ENTER)
	for i in 600:
		if done[0] != ERR_BUSY:
			break
		await get_tree().process_frame
	assert_int(done[0]).is_equal(OK)
	return asked


## An older file leaves the computer the seats it has: its army is not offered. A file that names none has none.
func test_an_older_file_leaves_the_computer_its_army(more: Dictionary, asks: bool, test_parameters := [
		[{}, false], [{"solo_ai_slots": []}, true]]) -> void:
	await _table("O")
	_t.main.solo_ai_slots = {2: true}
	_older_save(more)
	assert_bool(await _load_and_take_the_first()).override_failure_message("nobody asked" if asks else "the computer's army is offered") \
		.is_equal(asks)
	assert_dict(_t.main.solo_ai_slots).is_equal({} if asks else {2: true})


## The host is alone with the computer at the second seat and loads an older file with a third army. A new player comes in
## after the old table is gone and before the first model of the new one stands: they play the third army, not the computer's.
func test_who_joins_during_an_older_load_leaves_the_computer_its_army() -> void:
	await _table("O")
	await _third_army()
	_t.main.solo_ai_slots = {2: true}
	_older_save()
	_t.net.peer_to_slot = {1: 1}   # the room is open, the host sits at the first seat
	_t.net.slot_to_peer = {1: 1}
	_t.net.armies_of_people = _t.real_net().armies_of_people
	_t.net.slot_table_synced.connect(func() -> void: _t.net.human_slots = _t.net.peer_to_slot.values())   # as the real one answers
	var fallback := [0]
	_t.main.save_manager.table_replacing.connect(func() -> void:
		await get_tree().process_frame
		_t.net.connected_peers.append(7)
		_t.net.validated_peers[7] = true
		fallback[0] = HostSeat.seat_of_a_new_player(_t.net, 7, "guest")
		HostSeat.has_joined(_t.main, 7), CONNECT_ONE_SHOT)
	assert_bool(await _load_and_take_the_first()).is_true()
	assert_int(fallback[0]).override_failure_message("fixture: no army stands yet when they come in").is_equal(2)
	assert_dict(_t.net.peer_to_slot).is_equal({1: 1, 7: 3})
	assert_dict(_t.main.solo_ai_slots).override_failure_message("a person plays the computer's army").is_equal({2: true})


## What the host did before the room was open cannot be taken back in it, nor done again: the model may be somebody else's now.
func test_a_turn_of_the_time_before_the_room_stands(redo: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H")
	var model: Node3D = _t.main.opr_army_manager.get_all_game_units()[0].models[0].node
	var before := model.rotation.y
	_t.main.object_manager._deselect_all()
	_t.main.object_manager._add_to_selection(model)
	var turn := InputEventKey.new()
	turn.physical_keycode = KEY_R
	for pressed: bool in [true, false]:
		turn.pressed = pressed
		_t.main.object_manager._unhandled_input(turn)
		await _t.runner.simulate_frames(4)
	var stands := model.rotation.y
	assert_float(absf(stands - before)).override_failure_message("fixture: R did not turn it").is_greater(0.01)
	if redo:
		_t.runner.simulate_key_pressed(KEY_Z, false, true)
		await _t.runner.simulate_frames(4)
		stands = model.rotation.y
		assert_float(stands).override_failure_message("fixture: Ctrl+Z before the room").is_equal_approx(before, 0.001)
	HostSeat.start_hosting(_t.main)
	await _question()
	await _key(KEY_ENTER)
	HostSeat.room_opens(_t.main)
	_t.runner.simulate_key_pressed(KEY_Y if redo else KEY_Z, false, true)
	await _t.runner.simulate_frames(4)
	assert_float(model.rotation.y).override_failure_message("the key turned it in the room").is_equal_approx(stands, 0.001)


## Open the room, then load. The guest who sits on the chosen army hears of the other seat before the new table arrives.
func test_open_the_room_then_the_save(pick_second: bool, test_parameters := [[false], [true]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	_t.main.save_manager.save_game(SAVE)
	_t.net.wire.clear()
	var done := [ERR_BUSY]
	(func() -> void: done[0] = await Import.load_save(_t.main, SAVE)).call()
	var card := await _question()
	assert_object(card).override_failure_message("nobody asked").is_not_null()
	assert_int(_t.net.get_my_player_slot()).is_equal(1)
	if pick_second:
		(card.rows.get_child(1) as Button).pressed.emit()
	await _key(KEY_ENTER)
	for i in 300:
		if done[0] != ERR_BUSY:
			break
		await get_tree().process_frame
	assert_int(done[0]).is_equal(OK)
	assert_int(_t.net.get_my_player_slot()).is_equal(2 if pick_second else 1)
	assert_dict(_t.net.peer_to_slot).is_equal({1: 2, 2: 1} if pick_second else {1: 1, 2: 2})
	assert_dict(_t.net.slot_to_peer).is_equal({1: 2, 2: 1} if pick_second else {1: 1, 2: 2})
	assert_array([1, 2].map(HostSeat.unnamed.bind(_t.main))).override_failure_message("a player without a name has the number of the army") \
		.is_equal(["Player 2", "Player 1"] if pick_second else ["Player 1", "Player 2"])
	var said: Array = _t.net.wire.map(func(f: Dictionary) -> String:
		return str(f["p"]["m"]) + str(f["p"]["a"]) if f["t"] == "rpc" else str(f["t"]))
	assert_bool(said.has("sync_game_state")).is_true()
	assert_bool(said.has("_rpc_assign_slot[1]")).is_equal(pick_second)
	if pick_second:
		assert_int(said.find("_rpc_assign_slot[1]")).override_failure_message(str(said)).is_less(said.find("sync_game_state"))


## A save with one army for people asks nothing, and its host plays that army, whatever seat they had before.
func test_one_army_asks_nothing(computer: int, test_parameters := [[2], [1]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	_t.net.take_seat(computer)
	_t.main.solo_ai_slots = {computer: true}
	_t.main.save_manager.save_game(SAVE)
	assert_int(await Import.load_save(_t.main, SAVE)).is_equal(OK)
	assert_object(HostSeat.question(_t.main)).is_null()
	assert_dict(_t.net.peer_to_slot).is_equal({1: 1, 2: 2} if computer == 2 else {1: 2, 2: 1})


## The same when the room is opened at the running table: the computer is Player 1, the host plays Player 2's army.
func test_the_room_of_a_table_whose_first_army_is_the_computers() -> void:
	await _table("H")
	_t.main.solo_ai_slots = {1: true}
	var lobby := HostSeat.start_hosting(_t.main)
	await _t.runner.simulate_frames(10)
	assert_object(HostSeat.question(_t.main)).is_null()
	assert_array(lobby.opened).has_size(1)
	HostSeat.room_opens(_t.main)
	assert_int(_t.main.network_manager.get_my_player_slot()).is_equal(2)


## The die of the host's side is never thrown by a guest, whichever side that is.
func test_nobody_throws_for_the_other_side(host_side: int, test_parameters := [[1], [2]]) -> void:
	var table := DeploymentRollOffFlow.new(func(_type: String, _payload: Dictionary, _to: int) -> bool: return true,
		func() -> bool: return true, func(_result: Dictionary) -> void: pass, Callable(), func() -> int: return host_side)
	table.seed_with(7)
	table.on_command(DeploymentRollOff.CMD_REQUEST, {"side": host_side}, 2)
	assert_array(table.shown).override_failure_message("the guest threw the host's die").is_empty()
	if host_side == 2:
		table.on_command(DeploymentRollOff.CMD_REQUEST, {"side": 1}, 2)
	table.press()
	assert_array(table.shown.map(func(d: Dictionary) -> int: return d["side"])).is_equal([1, 2] if host_side == 2 else [1])


## The battle starts when both are Ready, the host at the second seat and the guest at the first.
func test_both_votes_count_at_the_other_seats() -> void:
	await _table("O")
	_t.seat_guest(30.0)
	_t.net.validated_peers = {2: true}
	_t.net.take_seat(2)
	var starts: Array = []
	_t.net.remote_game_phase_changed.connect(func(phase: int) -> void: starts.append(phase))
	assert_array(_t.net.seated_slots()).is_equal([1, 2])
	HostSeat.votes_ready(_t.net, 1)
	assert_array(starts).override_failure_message("the guest's vote counted for the host").is_empty()
	_t.net.set_local_ready(true)
	assert_array(starts).is_equal([PLAYING])


## The guest is away while the host changes the seat, or while a save gives their old seat to the computer. The start waits for
## them at their new seat, no longer than before, and they come back to it.
func test_who_is_away_comes_back_to_the_other_seat(host: int, armies: Array, seat: int, test_parameters := [
		[2, [1, 2], 1], [1, [1, 3], 3]]) -> void:
	await _table("H")
	HostSeat.room_opens(_t.main)
	var net: Node = _t.main.network_manager
	net.armies_of_people = func() -> Array: return armies
	assert_int(HostSeat.seat_of_a_new_player(net, 7, "guest")).is_equal(2 if armies.has(2) else 3)
	net.token_to_slot["guest"] = 2
	net.slot_to_peer = {1: 1, 2: 7}
	net.peer_to_slot = {1: 1, 7: 2}
	HostSeat.is_sent_away(net, 7)
	HostSeat.wait_for(net, 2, CoreActivation.CUT_WAIT_S)
	net.take_seat(host)
	assert_array(net.seats_away.keys()).is_equal([seat])
	await _t.runner.simulate_frames(5)
	assert_array(net.seats_away.keys()).override_failure_message("the start waits without an end").is_empty()
	assert_int(HostSeat.seat_of_a_new_player(net, 9, "guest")).is_equal(seat)
	assert_int(HostSeat.seat_of_a_new_player(net, 9, "guest")).override_failure_message("sent to another seat").is_equal(seat)
	assert_dict(net.peer_to_slot).is_equal({1: host, 9: seat})


## Over a player without a name stands the number of the seat, also after the seat has changed.
func test_the_number_over_a_player_follows_the_seat() -> void:
	await _table("H")
	var net: Node = _t.main.network_manager
	HostSeat.seat_of_a_new_player(net, 7, "guest")
	assert_str(HostSeat.name_over(_t.main, 7)).is_equal("Player 2")
	net.take_seat(2)
	assert_str(HostSeat.name_over(_t.main, 7)).is_equal("Player 1")


## A setup answer counts for the army its player plays. Here the host plays the second one.
func test_a_setup_answer_counts_for_the_army_of_its_player(for_seat: int, counts: bool, test_parameters := [[2, true], [1, false]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	_t.net.is_host = false
	_t.net.my_slot = 1
	_t.net.peer_to_slot = {1: 2, 2: 1}
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	HostSeat.receive(_t.main, REDEPLOY, {"pid": for_seat, "unit": ""}, 1)
	assert_bool(_t.count("Re-Deployment: P%d passes" % for_seat) == 1).is_equal(counts)
