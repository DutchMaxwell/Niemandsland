extends GdUnitTestSuite
## A Ready vote counts for the table it was given on. Two main scenes; the messages are
## carried over by hand, so a late one can be planted.
## Real: both main scenes, the Ready button's own handler, the host's gate, the load's end of the old table, NmlCore.
## Constructed: the units, the wire between the two tables.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const RedeployFacade := preload("res://test/support/redeploy_facade.gd")
const PLAYING := OPRArmyManager.GamePhase.PLAYING

var _root_before: Array[Node]
var _main: Node3D      # the host's table
var _second: Node3D    # the guest's table
var _host: Node
var _guest: Node
var _starts: Array


class Seat extends "res://scripts/network_manager.gd":
	var my_slot := 1
	var linked := true
	var wire: Array = []
	func is_multiplayer_active() -> bool:
		return linked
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
	net.on_the_way_back = table.network_manager.on_the_way_back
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


## The guest's connection is lost in deployment, just before the host presses Ready or just after it (`ready_first`): the
## battle waits until the guest is back and has pressed Ready too, 25 seconds at the most. Then those who are there count.
func test_the_start_waits_for_a_player_who_is_away(back: bool, ready_first: bool,
		test_parameters := [[true, false], [false, false], [true, true], [false, true]]) -> void:
	if ready_first:
		_press(_main)
	Import.peer_lost(_host, 2)
	if not ready_first:
		_press(_main)
	assert_array(_starts).override_failure_message("the battle began without the guest").is_empty()
	assert_str(_label(_main)).is_equal("Waiting for P2: the connection is lost")
	if back:
		Import.table_stands(_main, 2, _back())
		assert_array(_starts).override_failure_message("the guest has not pressed Ready").is_empty()
		assert_str(_label(_main)).is_equal("Waiting for other player (1/2)")
		_press(_second)
		_carry(_guest, _host)
		assert_array(_starts).is_equal([[1, PLAYING]])
	else:
		await Import.time_passes(get_tree(), 12.0)
		var early := _starts.duplicate()
		await Import.time_passes(get_tree(), 26.0)
		assert_array(early).override_failure_message("the time was not over yet").is_empty()
		assert_array(_starts).override_failure_message("the guest stays away, the game stands still").is_equal([[1, PLAYING]])


## The link to the guest stands again and the host sends it the table. Returns that table's attempt.
func _back() -> int:
	_host.connected_peers.append(2)
	_host.validated_peers[2] = true
	_host.peer_to_slot[2] = 2
	_host.slot_to_peer[2] = 2
	return _host.table_number.sent_to([2])


## "My table stands" names the table it answers. One that comes late, while the guest is lost again or builds a newer table,
## leaves the start waiting.
func test_an_old_report_does_not_settle_the_seat() -> void:
	Import.peer_lost(_host, 2)
	_press(_main)
	var first := _back()
	Import.peer_lost(_host, 2)
	Import.table_stands(_main, 2, first)
	assert_array(_host.seats_away.keys()).override_failure_message("an old report, and the guest is lost again").is_equal([2])
	assert_array(_starts).override_failure_message("the battle began without the guest").is_empty()
	var second := _back()
	Import.table_stands(_main, 2, first)
	assert_array(_host.seats_away.keys()).override_failure_message("an old report, and the guest builds the newer table").is_equal([2])
	Import.table_stands(_main, 2, second)
	assert_array(_host.seats_away.keys()).is_empty()


## An old connection whose ID equals a real seat, but which no longer holds a seat in peer_to_slot,
## must not settle that seat or end its grace period — neither on table_stands nor on build timeout.
func test_unmapped_peer_report_and_timeout_leave_away_seat_untouched(by_timeout: bool, test_parameters := [[false], [true]]) -> void:
	var old_attempt: int = int(_host.table_number.sent_to([2]))
	_host.peer_to_slot.erase(2)
	_host.connected_peers.append(42)
	_host.validated_peers[42] = true
	_host.peer_to_slot[42] = 2
	_host.slot_to_peer[2] = 42
	if by_timeout:
		_host.seats_away[2] = Time.get_ticks_msec()
		_host.table_number.sent_to([42])
		_press(_main)
		assert_array(_host.seats_away.keys()).is_equal([2])
		CoreActivation.wait_for_table(_main, 2, old_attempt)
		await Import.time_passes(get_tree(), 65.0)
	else:
		Import.peer_lost(_host, 42)
		_press(_main)
		assert_array(_host.seats_away.keys()).is_equal([2])
		Import.table_stands(_main, 2, old_attempt)
	assert_array(_host.seats_away.keys()).override_failure_message(
		"Unmapped peer matching seat 2 must leave seat 2 away").is_equal([2])
	assert_array(_starts).override_failure_message(
		"Unmapped peer must not let the battle start while seat 2 is still away").is_empty()


## Unmapped peers sending activation_start or attack_record must not overwrite seat 1 or a remapped seat 2.
func test_unmapped_peer_cannot_overwrite_activation_start_or_attack_record() -> void:
	CoreActivation.AttackRecord.forget()
	var tbl: Array = _host.table_number.wire()
	_host.peer_to_slot[1] = 1
	_host.slot_to_peer[1] = 1
	_host.peer_to_slot.erase(2)
	_host.connected_peers.append(42)
	_host.validated_peers[42] = true
	_host.peer_to_slot[42] = 2
	_host.slot_to_peer[2] = 42
	Import.host_command(_main, "activation_start", {"table": tbl, "unit": "real_p1", "round": 1}, 1)
	Import.host_command(_main, "activation_start", {"table": tbl, "unit": "real_p2", "round": 1}, 42)
	assert_str(str(CoreActivation.told_start(1).get("unit", ""))).is_equal("real_p1")
	assert_str(str(CoreActivation.told_start(2).get("unit", ""))).is_equal("real_p2")
	for bogus_peer in [2, 99]:
		Import.host_command(_main, "activation_start", {"table": tbl, "unit": "spoof_u", "round": 1}, bogus_peer)
		Import.host_command(_main, "attack_record", {
			"table": tbl, "attack": 7, "unit": "spoof_u", "charge": false,
			"board": PackedByteArray([1]), "models": [],
		}, bogus_peer)
		Import.host_command(_main, "attack_record", {
			"table": tbl, "attack": 7, "tape": [], "hit": {}, "rest": {}, "pools": {},
			"owing": [], "probes": [], "given": {"enforce": false, "spot": {}},
			"printed": 0, "fallen": 0, "attacked": true,
		}, bogus_peer)
	assert_str(str(CoreActivation.told_start(1).get("unit", ""))).override_failure_message(
		"Unmapped peer must not overwrite host activation_start").is_equal("real_p1")
	assert_str(str(CoreActivation.told_start(2).get("unit", ""))).override_failure_message(
		"Unmapped peer matching seat 2 must not overwrite seat 2 activation_start").is_equal("real_p2")
	assert_int(CoreActivation.AttackRecord.open_attack(_main, 1)).override_failure_message(
		"Unmapped peer must not record an attack for seat 1").is_equal(0)
	assert_int(CoreActivation.AttackRecord.open_attack(_main, 2)).override_failure_message(
		"Unmapped peer matching seat 2 must not record an attack for seat 2").is_equal(0)
	Import.host_command(_main, "attack_record", {
		"table": tbl, "attack": 9, "unit": "real_p2", "charge": false,
		"board": PackedByteArray([1]), "models": [],
	}, 42)
	Import.host_command(_main, "attack_record", {
		"table": tbl, "attack": 9, "tape": [], "hit": {}, "rest": {}, "pools": {},
		"owing": [], "probes": [], "given": {"enforce": false, "spot": {}},
		"printed": 0, "fallen": 0, "attacked": true,
	}, 42)
	assert_int(CoreActivation.AttackRecord.open_attack(_main, 2)).is_equal(9)
	CoreActivation.AttackRecord.forget()
	CoreActivation.on_start_told(_main, {"table": tbl}, 1)
	CoreActivation.on_start_told(_main, {"table": tbl}, 2)


## The link is back within the 25 seconds and the table takes longer to build: the start waits for it, 60 seconds at the most.
## Lost once more after the 25: nobody is there and the time is over.
func test_a_slow_table_is_waited_for(lost_again: bool, test_parameters := [[false], [true]]) -> void:
	Import.peer_lost(_host, 2)
	_press(_main)
	var attempt := _back()
	CoreActivation.wait_for_table(_main, 2, attempt)
	await Import.time_passes(get_tree(), 40.0)
	var early: Array = _host.seats_away.keys()
	if lost_again:
		_host.seats_away[2] = Time.get_ticks_msec() - 40000   # this clock knows no time scale
		Import.peer_lost(_host, 2)
		await Import.time_passes(get_tree(), 2.0)
	else:
		await Import.time_passes(get_tree(), 30.0)
	assert_array(early).override_failure_message("the guest is there and builds its table").is_equal([2])
	assert_array(_host.seats_away.keys()).override_failure_message("the game stands still").is_empty()
	if not lost_again:
		assert_array(_starts).override_failure_message("the guest is there and has not pressed Ready").is_empty()
		_press(_second)
		_carry(_guest, _host)
	assert_array(_starts).is_equal([[1, PLAYING]])


## The guest is back, and the host loads another deployment before the guest's table stands. The newer table has a minute of its
## own, and when it does not stand by then the game does not wait for it any longer.
func test_a_game_loaded_meanwhile_is_waited_for_no_longer_than_a_minute() -> void:
	Import.peer_lost(_host, 2)
	_press(_main)
	_back()
	await Import.time_passes(get_tree(), 20.0)
	_host_loads()
	Import.send_loaded(_main)
	await Import.time_passes(get_tree(), 50.0)
	assert_array(_host.seats_away.keys()).override_failure_message("the old minute counted for the newer table").is_equal([2])
	await Import.time_passes(get_tree(), 12.0)
	assert_array(_host.seats_away.keys()).override_failure_message("the game waits without an end").is_empty()
	Import.table_stands(_main, 2, _attempt())   # it was slow, that is all: the guest plays on
	assert_bool(_host.table_number.given_up(2)).is_false()
	_press(_main)
	_press(_second)
	_carry(_guest, _host)
	assert_array(_starts).override_failure_message("the slow guest's Ready does not count").is_equal([[1, PLAYING]])


## The attempt of the full table the host has sent last.
func _attempt() -> int:
	return int(_host.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "sync_game_state").back()["p"]["state"]["attempt"])



## The guest is lost, and the host's own link breaks as well. On its way back into the room this table begins no battle alone.
func test_nobody_starts_alone_on_the_way_back(broken: bool, test_parameters := [[true], [false]]) -> void:
	Import.peer_lost(_host, 2)
	_host.linked = false
	if broken:
		Import.link_lost(_main)
	_press(_main)
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("a table without a room starts, one on its way back does not").is_equal(broken)
	if broken:
		assert_str(RedeployFacade.last_toast(_main)).is_equal("Wait until the connection is back.")


## The host has pressed Ready, and the time of a lost guest ends while the host's own link is broken. The battle begins once,
## when that link is back. With a third player who was there it waits for them: the relay has not named them yet.
func test_the_time_of_a_guest_ends_while_the_host_is_away(third: bool, test_parameters := [[false], [true]]) -> void:
	if third:
		_host.connected_peers.append(3)
		_host.validated_peers[3] = true
		_host.peer_to_slot[3] = 3
		_host.slot_to_peer[3] = 3
		_host._host_record_ready(3, true)
	_press(_main)
	Import.peer_lost(_host, 2)
	Import.link_lost(_main)
	await Import.time_passes(get_tree(), 27.0)
	assert_array(_host.seats_away.keys()).override_failure_message("fixture: the guest's time is over").is_empty()
	assert_array(_starts).override_failure_message("the battle began on the way back").is_empty()
	Import.link_is_back(_main)
	if third:
		assert_array(_starts).override_failure_message("nobody knows yet whether the third player is there").is_empty()
		Import.peer_lost(_host, 3)
		await Import.time_passes(get_tree(), 27.0)
	assert_array(_starts).is_equal([[1, PLAYING]])


func test_a_seat_that_returns_votes_anew() -> void:
	_host.token_to_slot["guest"] = 2
	_host._ready_by_slot[2] = true   # Ready, the link is lost, withdrawn while away
	_host._resolve_slot_for_token("guest", 7)
	assert_bool(_host.is_slot_ready(2)).is_false()


## Round 7 find 3: with the host's unit back on its tray, the guest's Ready stays when the host's Ready is taken back.
func test_round7_only_the_hosts_ready_returns_when_a_host_unit_is_on_the_tray() -> void:
	var host_unit := Boot.make_unit(_main, 1, "HostTray", [Vector3(0.2, 0.0, -0.45)])
	_main.opr_army_manager.game_units[host_unit.unit_id] = host_unit
	_press(_main)
	assert_str(_button(_main)).is_equal("Cancel Ready")
	Boot.place_unit_at(host_unit, Vector3(3.0, 0.0, 0.0))
	_press(_second)
	_carry(_guest, _host)
	_carry(_host, _guest)
	assert_array(_starts).override_failure_message("the battle began with a host unit on the tray").is_empty()
	assert_str(_button(_main)).override_failure_message("the host's Ready stayed").is_equal("Ready")
	assert_str(_button(_second)).override_failure_message("the guest's Ready was taken back too").is_equal("Cancel Ready")


## Round 7 find 4: the host's zone warning is written once when its Ready completes the votes.
func test_round7_the_zone_warning_is_written_once_for_one_ready() -> void:
	var host_unit := Boot.make_unit(_main, 1, "HostOut", [Vector3(0.0, 0.0, 0.0)])
	_main.opr_army_manager.game_units[host_unit.unit_id] = host_unit
	_press(_second)
	_carry(_guest, _host)
	var before: int = _main.battle_log.entries().size()
	_press(_main)
	_carry(_host, _guest)
	var lines := ""
	for entry in _main.battle_log.entries().slice(before):
		lines += str((entry as Dictionary)["text"]) + "\n"
	assert_int(lines.count("⚠ HostOut stands")).override_failure_message(
		"the warning count was not one: %s" % lines).is_equal(1)
	assert_array(_starts).override_failure_message("the battle did not begin after the host's Ready").is_equal([[1, PLAYING], [2, PLAYING]])
