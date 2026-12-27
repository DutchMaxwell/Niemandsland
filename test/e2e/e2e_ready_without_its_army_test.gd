extends GdUnitTestSuite
## A guest's list is on its way, the guest presses Ready, and the list never arrives in full: the host must not count that
## Ready, it was pressed at a table with an army nobody else has.
## Real: the main scene, the network manager with its receivers and the queue, main's three ways out. Constructed: the frames.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const FLOW := preload("res://test/support/army_import_flow.gd")
const GUEST := 2
const OLD := 5   # numbers of two imports
const NEW := 6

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
	_send(nm, "sync_army_header", [2, "List", 1 if way == "refused" else 0])
	assert_dict(nm.armies_on_their_way).override_failure_message("fixture: the header was refused").is_equal({2: GUEST})
	_send(nm, "_rpc_report_ready", [true])
	await _runner.simulate_frames(2)
	assert_bool(bool(nm._ready_by_slot.get(2, false))).override_failure_message("counted before the army stood").is_false()
	await _ends(main, way)
	assert_array(nm._held_frames).is_empty()
	assert_bool(bool(nm._ready_by_slot.get(2, false))).override_failure_message("%s: Ready counted %s" % [way, not counts]).is_equal(counts)


func _host() -> Node:
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = _runner.scene()
	await _runner.simulate_frames(4)
	main.network_manager.is_host = true
	main.network_manager.peer_to_slot = {1: 1, GUEST: 2}
	return main


## An import begins to arrive: its header, which names `count` units, and the first of them. The number tells them apart too.
func _comes(nm: Node, title: String, number: int, count := 1) -> void:
	_send(nm, "sync_army_header", [2, title, count, number])
	_send(nm, "sync_army_unit", [{"unit_id": title + str(number), "unit_properties": {"player_id": 2, "name": title},
		"models": [{"properties": {"player_id": 2}}]}, [{"type": "opr_unit", "game_unit_id": title + str(number), "model_index": 0,
		"network_id": 2 * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + number}], 2, number])


## The list on its way to the host comes to its end.
func _ends(main: Node, way: String, number := 0) -> void:
	var nm: Node = main.network_manager
	match way:
		"timeout":
			FLOW.wait_runs_out(main, 2)
		"left":
			main._drop_streams(true, GUEST)
		_:
			_send(nm, "sync_army_complete", [2, {}, [], number])
	var until := Time.get_ticks_msec() + 10000
	while not nm.armies_on_their_way.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _runner.simulate_frames(4)
	assert_dict(nm.armies_on_their_way).is_empty()


func _send(nm: Node, method: String, args: Array) -> void:
	nm._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": method, "a": args}))
