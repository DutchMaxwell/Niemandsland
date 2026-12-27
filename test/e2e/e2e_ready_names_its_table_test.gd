extends GdUnitTestSuite
## A Ready vote counts for the table it was given on. Two main scenes; the messages are
## carried over by hand, so a late one can be planted.
## Real: both main scenes, the Ready button's own handler, the host's gate, the load's end of the old table, NmlCore.
## Constructed: the units, the wire between the two tables.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const PLAYING := OPRArmyManager.GamePhase.PLAYING

var _root_before: Array[Node]
var _main: Node3D      # the host's table
var _second: Node3D    # the guest's table
var _host: Node
var _guest: Node
var _starts: Array


class Seat extends "res://scripts/network_manager.gd":
	var my_slot := 1
	var wire: Array = []
	func is_multiplayer_active() -> bool:
		return true
	func get_my_player_slot() -> int:
		return my_slot
	func send_command(type: String, payload: Variant = {}, _target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "n": number_for(type, payload)})
		return true


func before_test() -> void:
	_root_before = Boot.root_children(get_tree())
	var runner := scene_runner(Boot.MAIN_SCENE)
	_main = runner.scene()
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	_main.add_child(viewport)
	_second = (load(Boot.MAIN_SCENE) as PackedScene).instantiate()
	viewport.add_child(_second)
	await Boot.settle(get_tree(), 6)
	_starts = []
	_host = _seat(_main, 1)
	_guest = _seat(_second, 2)
	_host.connected_peers.append(2)
	_host.validated_peers[2] = true
	_host.peer_to_slot[2] = 2
	_host.slot_to_peer[2] = 2
	_host.table_number.open_room()
	_guest.table_number.take_over(_host.table_number.wire())


func after_test() -> void:
	for table: Node3D in [_main, _second]:
		table.network_manager = table.get_meta("real_net")
	Boot.free_stray_root_nodes(get_tree(), _root_before)


func _seat(table: Node3D, slot: int) -> Node:
	var net := Seat.new()
	net.my_slot = slot
	net.is_host = slot == 1
	table.set_meta("real_net", table.network_manager)
	table.add_child(net)
	net.army_manager = table.opr_army_manager
	net.undeployed_seats = table.network_manager.undeployed_seats
	table.network_manager = net
	net.ready_taken_back.connect(table._on_ready_taken_back)
	Import.wire_ready(table, net)
	net.remote_game_phase_changed.connect(func(phase: int) -> void: _starts.append([slot, phase]))
	return net


## The Ready button of a table.
func _press(table: Node3D) -> void:
	table._on_start_game_pressed()


## Carries what `from` sent to `to`, in order.
func _carry(from: Node, to: Node) -> void:
	var frames: Array = from.wire.duplicate()
	from.wire.clear()
	for f: Dictionary in frames:
		if f["t"] == "rpc" and f["p"]["m"] in ["_rpc_report_ready", "_rpc_ready_withdrawn", "_rpc_ready_taken_back", "_rpc_set_game_phase"]:
			to._on_raw_command(from.my_slot, MPCommand.encode(f["t"], 1, f["p"], f["n"]))


## The host loads another game that is still in deployment; the guest receives it.
func _host_loads() -> void:
	Import.table_is_replaced(_main)
	if _guest.table_number.take_over(_host.table_number.wire()):
		Import.table_is_replaced(_second)


func _label(table: Node3D) -> String:
	return table._game_phase_status_label.text if table._game_phase_status_label.visible else ""


func _button(table: Node3D) -> String:
	return table._start_game_button.text


func test_ready_then_another_game_is_loaded() -> void:
	_press(_main)
	assert_str(_button(_main)).is_equal("Cancel Ready")
	_host_loads()
	assert_str(_button(_main)).is_equal("Ready")
	assert_str(_label(_main)).is_equal("The table has changed. Press Ready again.")
	_press(_second)
	_carry(_guest, _host)
	assert_array(_starts).override_failure_message("the battle began on the old vote").is_empty()
	_press(_main)
	_carry(_host, _guest)
	assert_array(_starts).is_equal([[1, PLAYING], [2, PLAYING]])
	assert_str(_label(_main)).is_empty()


func test_a_vote_for_the_old_table_arrives_after_the_load() -> void:
	_press(_second)   # still on its way
	_host_loads()
	_carry(_guest, _host)
	assert_bool(_host.is_slot_ready(2)).override_failure_message("a vote for a table that is gone was counted").is_false()
	assert_str(_button(_second)).is_equal("Ready")
	assert_str(_label(_second)).is_equal("The table has changed. Press Ready again.")
	_press(_main)
	assert_array(_starts).is_empty()
	_press(_second)
	_carry(_guest, _host)
	_carry(_host, _guest)
	assert_array(_starts).is_equal([[1, PLAYING], [2, PLAYING]])


func test_a_vote_without_a_number_is_not_counted() -> void:
	_host._on_raw_command(2, MPCommand.encode("rpc", 1, {"m": "_rpc_report_ready", "a": [true]}))
	assert_bool(_host.is_slot_ready(2)).is_false()


func test_ready_and_cancel_ready_in_a_hurry() -> void:
	_press(_second)
	_press(_second)
	_carry(_guest, _host)
	_press(_main)
	assert_bool(_host.is_slot_ready(2)).is_false()
	assert_str(_button(_second)).is_equal("Ready")
	assert_array(_starts).is_empty()


## The guest pressed Ready and takes a unit off the table again: the host's table shows it on the tray.
func test_a_unit_on_the_tray_takes_its_owners_vote_back() -> void:
	var waiting: Array = [2]
	_host.undeployed_seats = func() -> Array: return waiting
	_press(_second)
	_carry(_guest, _host)
	_press(_main)
	_carry(_host, _guest)
	assert_array(_starts).override_failure_message("the battle began with a unit on the tray").is_empty()
	assert_str(_label(_second)).is_equal("The table has changed. Press Ready again.")
	assert_str(_button(_second)).is_equal("Ready")
	assert_str(_button(_main)).override_failure_message("the host's own vote stays").is_equal("Cancel Ready")
	waiting.clear()
	_press(_second)
	_carry(_guest, _host)
	_carry(_host, _guest)
	assert_array(_starts).is_equal([[1, PLAYING], [2, PLAYING]])


## The guest plays with an import that never came through at the host: their Ready does not count and they read why. With the
## army of the host's table it counts.
func test_a_ready_for_an_army_that_never_arrived_is_taken_back() -> void:
	_guest._my_army = 77
	_press(_main)
	_press(_second)
	_carry(_guest, _host)
	_carry(_host, _guest)
	assert_array(_starts).override_failure_message("the battle began against another army").is_empty()
	assert_str(_label(_second)).is_equal("Your army did not reach the host. Import it again.")
	assert_str(_button(_second)).is_equal("Ready")
	_host.armies_here[2] = 77
	_press(_second)
	_carry(_guest, _host)
	_carry(_host, _guest)
	assert_array(_starts).is_equal([[1, PLAYING], [2, PLAYING]])


## The host takes both votes back; the guest has meanwhile withdrawn, set the unit down and pressed Ready again.
func test_a_late_notice_leaves_the_newer_vote_alone() -> void:
	var waiting: Array = [1, 2]
	_host.undeployed_seats = func() -> Array: return waiting
	_press(_second)
	_carry(_guest, _host)
	_press(_main)   # the notice to the guest stays on its way
	_press(_second)
	waiting.clear()
	_press(_second)
	_carry(_guest, _host)
	assert_bool(_host.is_slot_ready(2)).override_failure_message("fixture: the newer vote was not counted").is_true()
	_carry(_host, _guest)
	assert_str(_button(_second)).override_failure_message("counted at the host, taken back at its owner").is_equal("Cancel Ready")
	_press(_main)
	_carry(_host, _guest)
	assert_array(_starts).is_equal([[1, PLAYING], [2, PLAYING]])


func test_a_seat_that_returns_votes_anew() -> void:
	_host.token_to_slot["guest"] = 2
	_host._ready_by_slot[2] = true   # Ready, the link is lost, withdrawn while away
	_host._resolve_slot_for_token("guest", 7)
	assert_bool(_host.is_slot_ready(2)).is_false()
