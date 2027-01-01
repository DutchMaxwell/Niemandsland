extends GdUnitTestSuite
## A guest's list is on its way, the guest presses Ready, and the list never arrives in full: the host must not count that
## Ready, it was pressed at a table with an army nobody else has.
## Real: the main scene, the network manager with its receivers and the queue, main's three ways out. Constructed: the frames.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const FLOW := preload("res://test/support/army_import_flow.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const PresenceFrames := preload("res://test/support/presence_frames.gd")
const GUEST := 2
const ROOM := "a room"
const OLD := 5   # numbers of two imports
const NEW := 6
const HOST := 1
const PLAYING := OPRArmyManager.GamePhase.PLAYING


class Guest extends "res://scripts/network_manager.gd":
	var wire: Array = []   # [type, payload, to]
	func is_multiplayer_active() -> bool:
		return true
	func get_my_player_slot() -> int:
		return 2
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append([type, payload, target_peer])
		return true


var _root_before: Array
var _runner: GdUnitSceneRunner


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


## The import is over without an army, then the guest presses Ready again: still no vote, the host has another army than they
## play with. It counts for the import that came through, or once the guest plays with the host's whole table.
func test_a_later_ready_waits_for_an_army_too(way: String, cure: String,
		test_parameters := [["timeout", "list"], ["refused", "list"], ["refused", "table"]]) -> void:
	var main := await _host()
	var nm: Node = main.network_manager
	_comes(nm, "Old", OLD)
	await _ends(main, "stands", OLD)
	_comes(nm, "List", NEW, 2 if way == "refused" else 1)
	await _ends(main, way, NEW)
	_send(nm, "_rpc_report_ready", [true, 0, NEW])
	assert_bool(nm.is_slot_ready(2)).override_failure_message("%s: counted without the army" % way).is_false()
	if cure == "list":
		_comes(nm, "List", NEW + 1)
		await _ends(main, "stands", NEW + 1)
	else:
		FLOW.send_state(main, GUEST)
	_send(nm, "_rpc_report_ready", [true, 0, NEW + 1 if cure == "list" else 0])
	assert_bool(nm.is_slot_ready(2)).override_failure_message("%s: never counts again" % cure).is_true()


## Two imports wait one behind the other for the table. The end of the first one is not the end of the second: the Ready for
## the second counts when that one stands.
func test_ready_waits_for_the_second_of_two_waiting_imports() -> void:
	var main := await _host()
	var nm: Node = main.network_manager
	var names: Array = []
	nm.ready_state_changed.connect(func(_all: bool, _count: int, _total: int) -> void:
		names.append([nm.is_slot_ready(2), FLOW.remote_army_name(main, 2)]))
	var lock: int = await main.save_manager.begin_restore()
	for import: Array in [["Old", OLD], ["New", NEW]]:
		_comes(nm, import[0], import[1])
		_send(nm, "sync_army_complete", [2, {}, [], import[1]])
	_send(nm, "_rpc_report_ready", [true, 0, NEW])
	assert_array(names).is_empty()
	main.save_manager.end_restore(lock)
	var until := Time.get_ticks_msec() + 10000
	while names.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _runner.simulate_frames(4)
	assert_array(names).is_equal([[true, "New"]])


func test_ready_goes_with_the_army_that_never_came(way: String, counts: bool,
		test_parameters := [["timeout", false], ["refused", false], ["left", false], ["stands", true]]) -> void:
	var main := await _host()
	var nm: Node = main.network_manager
	_send(nm, "sync_army_header", [2, "List", 1 if way == "refused" else 0, NEW])
	assert_dict(nm.armies_on_their_way).override_failure_message("fixture: the header was refused").is_equal({2: GUEST})
	_send(nm, "_rpc_report_ready", [true, 1, NEW])
	await _runner.simulate_frames(2)
	assert_bool(bool(nm._ready_by_slot.get(2, false))).override_failure_message("counted before the army stood").is_false()
	await _ends(main, way, NEW)
	assert_array(nm._held_frames).is_empty()
	assert_bool(bool(nm._ready_by_slot.get(2, false))).override_failure_message("%s: Ready counted %s" % [way, not counts]).is_equal(counts)


## The host clears the table while its own army is still going out, and sends no more of it. The guest hears the clear at once
## or while it still builds something: then its table is empty and the loading panel closed, nobody waits for the rest.
func test_the_hosts_clear_ends_its_own_unfinished_army(building: bool, test_parameters := [[false], [true]]) -> void:
	var main := await _host()
	var nm: Node = main.network_manager
	nm.is_host = false
	nm.table_number.take_over([ROOM, 3])
	var cleared: Array = []
	nm.remote_table_cleared.connect(func() -> void: cleared.append(nm.table_number.wire()))
	var lock: int = (await main.save_manager.begin_restore()) if building else 0
	_send(nm, "sync_army_header", [1, "Long", 3, NEW], HOST, 3)
	_send(nm, "clear_objects_networked", [[ROOM, 4], true], HOST, 4)
	if building:
		assert_array(cleared).override_failure_message("cleared under the restore").is_empty()
		main.save_manager.end_restore(lock)
	await _runner.simulate_frames(4)
	assert_array(cleared).override_failure_message("the clear waits for the army").is_equal([[ROOM, 4]])
	assert_bool(FLOW.army_syncing(main)).override_failure_message("the panel waits for the army").is_false()
	assert_dict(nm.armies_on_their_way).is_empty()
	_comes(nm, "Next", NEW + 1, 1, HOST)
	await _ends(main, "stands", NEW + 1, HOST)
	assert_str(FLOW.remote_army_name(main, 1)).is_equal("Next")


## The host puts a new army in place of its own, the guest is Ready, the host starts, and that army does not come through at
## the guest. The guest does not play with the old one: it asks for the host's whole table, and the start comes with that.
func test_a_guest_waits_for_the_table_of_an_army_that_never_came(way: String, asked: int,
		test_parameters := [["timeout", 1], ["refused", 1], ["stands", 0]]) -> void:
	var main := await _host()
	var nm := _guest(main)
	_comes(nm, "New", OLD - 1, 1, HOST)
	await _ends(main, "stands", OLD - 1, HOST)
	var table: Dictionary = main.save_manager.serialize_game_state()   # the host's table, the new army on it
	_comes(nm, "Old", OLD, 1, HOST)
	await _ends(main, "stands", OLD, HOST)
	assert_array(_names(main, 1)).is_equal(["Old"])
	table.merge({"_host_version": nm.get_game_version(), "table_number": [ROOM, 1], "attempt": 9}, true)
	(table["game_state"] as Dictionary)["game_phase"] = PLAYING
	nm.set_local_ready(true)
	_comes(nm, "New", NEW, 2 if way == "refused" else 1, HOST)
	_send(nm, "_rpc_set_game_phase", [PLAYING], HOST)
	await _ends(main, way, NEW, HOST)
	assert_int(main.opr_army_manager.game_phase).override_failure_message("%s: which army does the guest play against" % way) \
		.is_equal(PLAYING if asked == 0 else OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_array(nm.wire.filter(func(f: Array) -> bool: return f[0] == "request_game_state")).has_size(asked)
	var locks: Array = []
	nm.session_busy_changed.connect(func(busy: bool) -> void: locks.append(busy))
	for host_loads: bool in [true, false]:   # the host builds the guest's army before it answers
		_send(nm, "sync_peer_busy", [host_loads], HOST)
		assert_bool(nm.is_any_remote_peer_busy()).override_failure_message("a move made now would be on one table only") \
			.is_equal(asked == 1 or host_loads)
	if asked == 1:
		assert_array(locks).override_failure_message("the lock was open in between").is_empty()
		nm._on_raw_command(HOST, MPCommand.encode("sync_game_state", 1, {"state": table}))
		await _until(func() -> bool: return main.opr_army_manager.game_phase == PLAYING)
	assert_int(main.opr_army_manager.game_phase).is_equal(PLAYING)
	assert_array(_names(main, 1)).override_failure_message("the battle is played against another army").is_equal(["New"])
	assert_bool(nm.is_any_remote_peer_busy()).is_false()
	assert_array(locks).is_equal([false] if asked == 1 else [true, false])
	assert_array(nm._held_frames).is_empty()


## The host loads a game while a guest waits for its table: the table alone does not open the lock, the host's word does. The
## end of the session opens it too.
func test_the_lock_has_two_reasons() -> void:
	var nm: Node = auto_free(Guest.new())
	nm.ask_for_the_table()
	nm._set_remote_peer_busy(HOST, true)
	nm.drop_held_frames()
	assert_bool(nm.is_any_remote_peer_busy()).override_failure_message("the host still loads").is_true()
	nm._set_remote_peer_busy(HOST, false)
	assert_bool(nm.is_any_remote_peer_busy()).is_false()
	nm.ask_for_the_table()
	assert_bool(nm.is_any_remote_peer_busy()).is_true()
	nm._clear_all_busy_peers()
	assert_bool(nm.is_any_remote_peer_busy()).override_failure_message("locked after the session").is_false()


## The host answers a guest that has passed the handshake, once its own table stands, and nobody else.
func test_the_host_sends_its_table_again(peer: int, sent: int, test_parameters := [[GUEST, 1], [GUEST + 1, 0]]) -> void:
	var main := await _host()
	var nm := _guest(main)
	nm.is_host = true
	nm.validated_peers[GUEST] = true
	var lock: int = await main.save_manager.begin_restore()
	nm._on_raw_command(peer, MPCommand.encode("request_game_state", 1, {}))
	await _runner.simulate_frames(3)
	var stray: Array = PresenceFrames.without_presence(nm.wire)
	assert_array(stray).override_failure_message("half a table went out (something other than presence): %s" % str(stray)).is_empty()
	main.save_manager.end_restore(lock)
	await _runner.simulate_frames(3)
	assert_array(nm.wire.filter(func(f: Array) -> bool: return f[0] == "sync_game_state").map(func(f: Array) -> int: return f[2])) \
		.is_equal([peer] if sent == 1 else [])


## A guest's army never stands at the host: the host tells that sender, so they can recover instead of keeping an army the
## host does not have.
func test_the_host_tells_the_sender_when_its_army_never_stands(way: String,
		test_parameters := [["timeout"], ["refused"]]) -> void:
	var main := await _host()
	var nm := _guest(main)
	nm.is_host = true
	nm.table_number.take_over([ROOM, NEW])
	_comes(nm, "List", NEW, 2 if way == "refused" else 1)
	await _ends(main, way, NEW)
	await _runner.simulate_frames(2)
	var told: Array = nm.wire.filter(func(f: Array) -> bool: return f[0] == "army_transfer_failed")
	assert_array(told).override_failure_message("%s: the sender was not told" % way).has_size(1)
	if told.is_empty():
		return
	assert_int(int(told[0][2])).override_failure_message("the wrong peer was told").is_equal(GUEST)
	assert_int(int((told[0][1] as Dictionary).get("slot", 0))).override_failure_message("the failure named another seat") \
		.is_equal(2)


## A sender told that its army failed asks the host for the whole table instead of playing on with an army the host lacks.
func test_a_sender_told_its_army_failed_asks_for_the_hosts_table() -> void:
	var main := await _host()
	var nm := _guest(main)
	nm.table_number.take_over([ROOM, 3])
	nm._on_raw_command(HOST, MPCommand.encode("army_transfer_failed", 1,
		{"slot": 2, "why": "It did not arrive in time."}, [ROOM, 3]))
	await _runner.simulate_frames(2)
	var asked: Array = nm.wire.filter(func(f: Array) -> bool: return f[0] == "request_game_state")
	assert_array(asked).override_failure_message("the sender did not ask for the host's table").has_size(1)
	if asked.is_empty():
		return
	assert_int(int(asked[0][2])).override_failure_message("the request went to the wrong peer").is_equal(HOST)
	assert_bool(nm.is_any_remote_peer_busy()).override_failure_message("the sender played on without the host's table").is_true()
	assert_str(Facade.toast_text(main)).override_failure_message("the sender was not told").contains("host's table")


## The guest's side: a network manager that writes down what it sends, wired to the table as the real one.
func _guest(main: Node) -> Node:
	var nm := Guest.new()
	nm.army_manager = main.opr_army_manager
	nm.table_rebuilding = main.network_manager.table_rebuilding
	nm.peer_to_slot = {HOST: 1, GUEST: 2}
	main.network_manager = nm
	main.add_child(nm)
	FLOW.wire_army_receivers(main, nm)
	FLOW.wire_ready(main, nm)
	nm.command_received.connect(main._on_network_command)
	return nm


func _names(main: Node, seat: int) -> Array:
	return main.opr_army_manager.get_game_units_for_player(seat).map(func(u: GameUnit) -> String: return u.get_name())


func _until(done: Callable) -> void:
	var until := Time.get_ticks_msec() + 10000
	while not done.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _runner.simulate_frames(4)


func _host() -> Node:
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = _runner.scene()
	await _runner.simulate_frames(4)
	main.network_manager.is_host = true
	main.network_manager.peer_to_slot = {1: 1, GUEST: 2}
	main.network_manager.slot_to_peer = {1: 1, 2: GUEST}
	return main


## An import begins to arrive: its header, which names `count` units, and the first of them. The number tells them apart too.
func _comes(nm: Node, title: String, number: int, count := 1, from := GUEST) -> void:
	var seat := 1 if from == HOST else 2
	_send(nm, "sync_army_header", [seat, title, count, number], from)
	_send(nm, "sync_army_unit", [{"unit_id": title + str(number), "unit_properties": {"player_id": seat, "name": title},
		"models": [{"properties": {"player_id": seat}}]}, [{"type": "opr_unit", "game_unit_id": title + str(number), "model_index": 0,
		"network_id": seat * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + number}], seat, number], from)


## The list on its way to the host comes to its end.
func _ends(main: Node, way: String, number := 0, from := GUEST) -> void:
	var nm: Node = main.network_manager
	match way:
		"timeout":
			FLOW.wait_runs_out(main, 1 if from == HOST else 2)
		"left":
			main._drop_streams(true, GUEST)
		_:
			_send(nm, "sync_army_complete", [1 if from == HOST else 2, {}, [], number], from)
	await _until(func() -> bool: return nm.armies_on_their_way.is_empty())
	assert_dict(nm.armies_on_their_way).is_empty()


## A message of `from`, for the table that stands here or for the host's table `count`.
func _send(nm: Node, method: String, args: Array, from := GUEST, count := -1) -> void:
	var number: Array = nm.table_number.wire() if count < 0 else [ROOM, count]
	nm._on_raw_command(from, MPCommand.encode("rpc", 1, {"m": method, "a": args}, number))
