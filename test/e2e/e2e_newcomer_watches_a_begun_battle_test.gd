extends GdUnitTestSuite
## Online, one player against the computer: whoever comes new after the first Deploy, or in the battle, watches. The computer
## keeps its seat and its controller, and the player goes on alone. Before Deploy a newcomer still takes the computer's seat,
## and a player who comes back always gets their own. Nobody waits for who watches, and who comes while a file is loading sits where
## somebody sits who comes after it.
## Real: scenes/main.tscn, the seat the NetworkManager gives a token, main's handler of a guest who passed the handshake, the
## Deploy and Ready buttons' own handlers. Constructed: the units; the guests are peers without a table of their own.

const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const WayIn := preload("res://test/support/coop_wayin_facade.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const HostSeat := preload("res://test/support/host_seat_facade.gd")
const SAVE := "user://newcomer_watches_a_begun_battle_test.json"
const DEPLOYMENT := OPRArmyManager.GamePhase.DEPLOYMENT
const PLAYING := OPRArmyManager.GamePhase.PLAYING
const NEWCOMER := 42

var _t: SkirmishTable
var _main: Node


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	DirAccess.remove_absolute(SAVE)


## The host's table before Deploy: P1 here, an army of one unit in every seat of `seats`, the computer in seat `ai` (0: nobody).
func _room(ai := 2, seats: Array = [1, 2]) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_main = _t.main
	Import.wire_ready(_main, _t.net)
	for door: StringName in [&"guided_running", &"undeployed_seats", &"seat_is_watcher", &"seat_held_by_ai", &"armies_of_people",
			&"newcomer_watches", &"file_is_loading"]:   # what main gave its own manager
		_t.net.set(door, _t.real_net().get(door))
	_t.net.table_number.open_room()
	_t.net.peer_to_slot = {1: 1}
	_t.net.slot_to_peer = {1: 1}
	for seat: int in seats:
		_t.unit("gf", seat, "Unit%d" % seat, 1, 1, -20.0 + 10.0 * seat, 18.0 if seat != ai else -18.0)
	_main.opr_army_manager.game_phase = DEPLOYMENT
	if ai > 0:
		_the_computer_plays(ai)


func _the_computer_plays(seat: int) -> void:
	var computer: Array[int] = [seat]
	SoloHarness.start(_main, computer, 1)
	WayIn.pin_coop_from_host_setup(_main)


## Somebody passes the handshake with `token`; returns the seat they sit in.
func _join(token: String, peer := NEWCOMER) -> int:
	_t.net.connected_peers.append(peer)
	_t.net.validated_peers[peer] = true
	var seat := WayIn.resolve_token_slot(_t.net, token, peer)
	_t.net.human_slots.append(seat)
	WayIn.peer_version_validated(_main, peer)
	return seat


## The newcomer sits in seat 4 and nothing of the game has changed: the computer plays seat 2, the player is alone in it.
func _watches(seat: int, computer: SoloController) -> void:
	assert_int(seat).override_failure_message("the newcomer sits in seat %d" % seat).is_equal(4)
	assert_array(_main.solo_ai_slots.keys()).override_failure_message("the computer lost its seat").is_equal([2])
	assert_object(_main.solo_controller).override_failure_message("the computer was taken down").is_same(computer)
	assert_array(_t.net.seated_slots()).override_failure_message("the battle waits for the one who watches").is_equal([1])
	assert_bool(WayIn.army_import_allowed(_main, seat)).is_false()
	assert_str(Facade.toast_text(_main)).is_equal("This game against NACHTMAHR has no free seat. You are watching.")


## Start Deployment, a newcomer in the roll-off: the deployment goes on, and the player begins the battle alone.
func test_a_newcomer_in_the_deployment_watches() -> void:
	await _room()
	Facade.start_deploy_pressed(_main)
	var computer: SoloController = _main.solo_controller
	_watches(_join("new"), computer)
	assert_str(str(Facade.deploy_fsm(_main).get("phase"))).is_equal("rolloff")
	Facade.set_deploy_fsm(_main, {"phase": "done"})
	Facade.start_game_pressed(_main)
	assert_int(_main.opr_army_manager.game_phase).is_equal(PLAYING)


func test_a_newcomer_in_the_battle_watches() -> void:
	await _room()
	_main.opr_army_manager.game_phase = PLAYING
	var computer: SoloController = _main.solo_controller
	_watches(_join("new"), computer)


func test_before_deploy_a_newcomer_takes_the_computers_seat() -> void:
	await _room()
	assert_int(_join("new")).is_equal(2)
	assert_dict(_main.solo_ai_slots).is_empty()
	assert_array(_t.net.seated_slots()).is_equal([1, 2])


## Clear Table ends the begun game: the next newcomer is a player again.
func test_after_clear_table_a_newcomer_plays_again() -> void:
	await _room()
	Facade.start_deploy_pressed(_main)
	await ReplacedTable.clear_table(_main)
	assert_int(_join("new")).is_equal(2)


## The guest's link breaks in the battle, the host lets the computer play their army meanwhile, the guest comes back.
func test_a_player_who_comes_back_gets_their_own_seat() -> void:
	await _room(0)
	assert_int(_join("friend")).is_equal(2)
	_main.opr_army_manager.game_phase = PLAYING
	_t.net.human_slots = []
	Facade.peer_disconnected(_t.net, NEWCOMER)
	_t.net.seat_is_settled(2)
	Facade.toggle_ai_seat(_main, 2, true)
	assert_array(_main.solo_ai_slots.keys()).is_equal([2])
	assert_int(_join("friend", 43)).is_equal(2)
	assert_dict(_main.solo_ai_slots).override_failure_message("the computer keeps the army of a player who is back").is_empty()
	assert_array(_t.net.seated_slots()).is_equal([1, 2])


## A begun game of two players against the computer with only the host in the room (a loaded one): the second player's army is free.
func test_a_newcomer_takes_an_army_of_a_person_that_nobody_plays() -> void:
	await _room(3, [1, 2, 3])
	_main.opr_army_manager.game_phase = PLAYING
	assert_int(_join("new")).is_equal(2)
	assert_array(_main.solo_ai_slots.keys()).is_equal([3])


## Who watches loses the link while the armies are placed. The players close the deployment, or press Ready, and the battle
## begins at once, also when the one who watches has come back meanwhile.
func test_the_battle_does_not_wait_for_who_watches(people: int, guided: bool, back: bool, _test_parameters := [
		[1, true, false], [1, true, true], [2, true, false], [1, false, false], [2, false, true]]) -> void:
	await _room(people + 1, range(1, people + 2))
	_main.add_child(_t.net)   # the wait for a lost player is a timer of the tree
	if people == 2:
		assert_int(_join("friend", 43)).is_equal(2)
	Facade.start_deploy_pressed(_main)
	assert_int(_join("new")).is_equal(4)
	_t.net.human_slots.erase(4)
	Facade.peer_disconnected(_t.net, NEWCOMER)
	if back:
		assert_int(_join("new", 44)).is_equal(4)
	if guided:
		await Facade.deploy_begin_side(_main, "neg_z", false)
		for seat: int in range(1, people + 1):
			assert_str(Facade.close_seat(_main, seat)).is_empty()
		await _t.runner.simulate_frames(5)
		assert_str(str(Facade.deploy_fsm(_main).get("phase"))).is_equal("done")
	else:
		Facade.set_deploy_fsm(_main, {"phase": "done"})
		Facade.start_game_pressed(_main)
	if people == 2:
		HostSeat.votes_ready(_t.net, 2)
	assert_int(_main.opr_army_manager.game_phase).override_failure_message("the battle waits for somebody who only watches").is_equal(PLAYING)


func _list(id: String) -> Dictionary:
	return {"id": id, "name": id, "gameSystem": "gf", "specialRules": [], "units": [{"id": id, "selectionId": id + "s",
		"name": id + " unit", "size": 1, "cost": 100, "quality": 4, "defense": 4, "rules": [], "items": [], "upgrades": [],
		"selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w", "name": "Rifle", "range": 24,
		"attacks": 1, "count": 1, "specialRules": []}]}]}


## The whole handshake of `peer`, as the manager hears it.
func _announces(token: String, peer: int) -> void:
	_t.net.connected_peers.append(peer)
	for word: Array in [["_rpc_announce_rules_version", [_t.net.get_rules_version()]],
			["_rpc_announce_version", [_t.net.get_game_version(), token]]]:
		_t.net._on_raw_command(peer, MPCommand.encode("rpc", 1, {"m": word[0], "a": word[1]}))
	_t.net.human_slots = _t.net.peer_to_slot.values()


## What main connected its own manager to goes to the one of this suite too.
func _the_real_handshake() -> void:
	_main.add_child(_t.net)
	_t.net.peer_version_validated.connect(func(peer: int) -> void: WayIn.peer_version_validated(_main, peer))
	_t.net.slot_table_synced.connect(func() -> void: _t.net.human_slots = _t.net.peer_to_slot.values())   # as the real one answers
	for listener: Dictionary in _main.save_manager.load_ended.get_connections():
		_main.save_manager.load_ended.connect(Callable(_t.net, listener["callable"].get_method()))


## An open room with a table of `armies` armies, one of them the computer's, and a file of it. `they_come` is called while the
## models of the file are built.
func _load_while(armies: int, computer: int, phase: int, they_come: Callable, before := Callable()) -> void:
	await _room(0, [])
	_the_real_handshake()
	for seat: int in [1, 2]:
		await _t.import_data(_list("army%d" % seat), seat)
	if armies == 3:
		await HostSeat.third_army(_t, _list("army3"))
	assert_array(_main.opr_army_manager.get_game_units_for_player(armies)).override_failure_message("fixture: an army is missing").is_not_empty()
	if before.is_valid():
		before.call()
	_main.solo_ai_slots = {computer: true}
	_main.solo_coop_table = true
	_main.opr_army_manager.game_phase = phase
	_main.save_manager.save_game(SAVE)
	var came := []
	var in_the_load := func() -> void:
		await get_tree().process_frame
		they_come.call()
		came.append(_main.save_manager.loads > 0)
	_main.save_manager.table_replacing.connect(in_the_load, CONNECT_ONE_SHOT)
	await HostSeat.load_file(_main, SAVE)
	assert_array(came).override_failure_message("fixture: nobody came during the load").is_equal([true])


## A file against the computer comes into the open room, and the guests pass the handshake while its models are built. In a begun
## battle the first who came gets a person's army that is free, wherever the computer sits, and the others watch; before Deploy the
## computer's seat goes to them. A player who only comes back keeps their own seat, whatever the file says. Whoever loses the link
## after that sits in the same seat again. Until the file stands nobody new has a seat.
func test_who_comes_during_a_load_sits_as_after_it(armies: int, computer: int, phase: int, tokens: Array, seats: Array, _test_parameters := [
		[2, 2, PLAYING, ["a"], [4]], [2, 2, DEPLOYMENT, ["a"], [2]], [3, 3, PLAYING, ["a", "b"], [2, 4]],
		[3, 2, PLAYING, ["a", "b"], [3, 4]], [2, 2, PLAYING, ["friend"], [2]]]) -> void:
	var the_friend_was_here := func() -> void:
		_announces("friend", 43)
		Facade.peer_disconnected(_t.net, 43)
		_t.net.seat_is_settled(2)
	var they_come := func() -> void:
		for i in tokens.size():
			_announces(tokens[i], NEWCOMER + 10 + i)
			assert_int(_t.net.peer_to_slot.get(NEWCOMER + 10 + i, 0)).is_equal(2 if tokens[i] == "friend" else 0)
	await _load_while(armies, computer, phase, they_come, the_friend_was_here if tokens.has("friend") else Callable())
	assert_array(range(tokens.size()).map(func(i: int) -> int: return _t.net.peer_to_slot.get(NEWCOMER + 10 + i, 0))).is_equal(seats)
	assert_array(_main.solo_ai_slots.keys()).is_equal([] if seats.has(computer) else [computer])
	for i in seats.size():
		var told: Array = _t.net.wire.filter(func(c: Dictionary) -> bool:
			return c["t"] == "rpc" and c["p"]["m"] == "_rpc_assign_slot" and c["to"] == NEWCOMER + 10 + i)
		assert_array(told.back()["p"]["a"]).override_failure_message("the guest was told another seat").is_equal([seats[i]])
		Facade.peer_disconnected(_t.net, NEWCOMER + 10 + i)
		_announces(tokens[i], NEWCOMER + 20 + i)
		assert_int(_t.net.peer_to_slot[NEWCOMER + 20 + i]).override_failure_message("another seat after the way back").is_equal(seats[i])


## The same, but the newcomer's link breaks before the file is loaded, and nobody waits for them. They come back while the file still
## loads or when it stands: the computer keeps its army in a begun battle, before Deploy it goes to them.
func test_who_is_gone_again_before_the_load_ends(phase: int, how: String, seat: int, _test_parameters := [
		[PLAYING, "back after it", 4], [PLAYING, "back in it", 4], [DEPLOYMENT, "back after it", 2]]) -> void:
	var they_come := func() -> void:
		_announces("a", 52)
		assert_bool(_t.net.peer_to_slot.has(52)).override_failure_message("a seat before anybody knows whose armies the file holds").is_false()
		Facade.peer_disconnected(_t.net, 52)
		if how == "back in it":
			_announces("a", 53)
	await _load_while(2, 2, phase, they_come)
	assert_dict(_t.net.seats_away).override_failure_message("the table waits for somebody who never played").is_empty()
	if how != "back in it":
		assert_array(_main.solo_ai_slots.keys()).is_equal([2])
		assert_array(_t.net.token_to_slot.keys()).override_failure_message("a seat is kept for somebody who never had one").not_contains(["a"])
		_announces("a", 53)
	assert_int(_t.net.peer_to_slot.get(53, 0)).is_equal(seat)
	assert_array(_main.solo_ai_slots.keys()).is_equal([2] if seat != 2 else [])


## The host's link breaks while the file loads, and who had come is new again. Back in the room, before the relay has named who is
## still there, the end of the load gives nobody a seat: a free army is there for the next one who comes. Whoever stayed announces
## themselves again, in the load or after it, and gets the army once.
func test_who_waited_is_new_again_after_the_hosts_link_broke(how: String, _test_parameters := [["left"], ["stays"], ["stays, late"], ["the link is still down"]]) -> void:
	var here_again := func() -> void:
		_t.net.active = true
		Import.link_is_back(_main)
	var they_come := func() -> void:
		_announces("a", 52)
		_t.net.active = false
		Import.link_lost(_main)
		if how != "the link is still down":
			here_again.call()
		if how == "stays":
			Facade.peer_disconnected(_t.net, 52)   # the relay names everybody anew
			_announces("a", 52)
	await _load_while(3, 2, PLAYING, they_come)
	if how != "stays":
		assert_array(_t.net.token_to_slot.keys()).override_failure_message("a seat for somebody nobody has seen since").not_contains(["a"])
		if how == "the link is still down":
			here_again.call()
		Facade.peer_disconnected(_t.net, 52)   # named anew, or missing in the room
	if how == "left":
		_announces("b", 53)
	elif how != "stays":
		_announces("a", 52)
	var peer := 53 if how == "left" else 52
	assert_int(_t.net.peer_to_slot.get(peer, 0)).is_equal(3)
	assert_int(_t.net.wire.filter(func(c: Dictionary) -> bool: return c["t"] == "rpc" and c["p"]["m"] == "_rpc_assign_slot").size()
	).override_failure_message("a seat was given more than once").is_equal(1)
	assert_dict(_t.net.seats_away).is_empty()
	assert_array(_main.solo_ai_slots.keys()).is_equal([2])


## Says at once that this table is another host's: a load that asks it is refused, also when its file was good.
class AnotherHosts extends Node:
	func follows_a_host() -> bool:
		return true


## The file is good, but the load breaks off before the old table goes. Nobody waits for ever: whoever came meanwhile is let in at the
## old table, as if there had been no load.
func test_who_came_is_let_in_when_the_load_fails(seat: int, _test_parameters := [[2], [4]]) -> void:
	await _room()
	_the_real_handshake()
	if seat == 4:
		_main.opr_army_manager.game_phase = PLAYING
	_main.save_manager.save_game(SAVE)
	var saves_net: Node = _main.save_manager.network_manager
	var it_breaks_off := func(_state: Dictionary) -> void:
		_announces("a", 52)
		await get_tree().process_frame
		assert_bool(_t.net.peer_to_slot.has(52)).is_false()
		_main.save_manager.network_manager = auto_free(AnotherHosts.new())
	assert_int(await _main.save_manager.load_game(SAVE, it_breaks_off)).is_equal(ERR_UNAUTHORIZED)
	_main.save_manager.network_manager = saves_net
	assert_int(_t.net.peer_to_slot.get(52, 0)).override_failure_message("the newcomer still waits").is_equal(seat)
	assert_array(_main.solo_ai_slots.keys()).is_equal([2] if seat == 4 else [])
	assert_int(_main.opr_army_manager.get_all_game_units().size()).override_failure_message("fixture: the table was replaced").is_equal(2)
