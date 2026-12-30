extends GdUnitTestSuite
## Card .538: a peer (watcher or guest) joining between batches of an in-flight army stream
## missed sync_army_header and its army number, so remaining batches were ignored and the peer
## kept the old roster. Verifies convergence across all three timings plus stale-complete control.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const ImportFlow := preload("res://test/support/army_import_flow.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var peers_by_id: Dictionary = {}
	var sent: Array = []
	var held: Array = []
	var hold_commands: Array[String] = []
	var connected := true
	var owner_main: Node = null

	func is_multiplayer_active() -> bool:
		return connected

	func _is_session_host() -> bool:
		return is_host and connected

	func _validate_rpc_ready(_operation_name: String = "") -> bool:
		return connected

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func is_peer_validated(peer_id: int) -> bool:
		return validated_peers.get(peer_id, false)

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		if not connected:
			return false
		sent.append({"t": type, "p": payload, "to": target_peer})
		_command_seq += 1
		var frame: PackedByteArray = MPCommand.encode(type, _command_seq, payload, number_for(type, payload))
		for pid in peers_by_id:
			if pid == my_peer or (target_peer != 0 and pid != target_peer):
				continue
			var other: Variant = peers_by_id[pid]
			if not is_instance_valid(other):
				continue
			if hold_commands.has(type):
				held.append({"other": other, "frame": frame, "from": my_peer})
			else:
				(other as WiredNet).call_deferred("_on_raw_command", my_peer, frame)
		return true

	func flush_held() -> void:
		var items := held.duplicate()
		held.clear()
		for item in items:
			if is_instance_valid(item["other"]):
				(item["other"] as WiredNet).call_deferred("_on_raw_command", int(item["from"]), item["frame"])

	func send_game_meta(_system: String, _factions: Array) -> void:
		pass

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func sync_rulers_to_peer(_peer_id: int) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _next_net_id := 5100


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	_next_net_id = 5100


func after_test() -> void:
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].connected = false
			t["net"].peers_by_id.clear()
			if t["net"].get_parent() != null:
				t["net"].get_parent().remove_child(t["net"])
			t["net"].free()
	_tables.clear()
	ActionReservation.reset()
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _attach_net(m: Node, n: WiredNet) -> Node:
	var real_net: Node = m.network_manager
	m.add_child(n)
	n.table_rebuilding = func() -> bool: return m.save_manager != null and m.save_manager.is_restore_in_flight()
	Facade.wire_net_signals(m, n)
	ImportFlow.wire_army_receivers(m, n)
	m.network_manager = n
	m.radial_menu_controller.network_manager = n
	m.object_manager._network_manager = n
	return real_net


func _boot_room(peers: Dictionary = {42: 2}) -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var runs := {1: hrun}
	var mains := {1: hmain}
	var nets := {}
	var hnet := WiredNet.new()
	hnet.is_host = true
	hnet.host_seat = 1
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.owner_main = hmain
	hnet.peer_to_slot = {1: 1}
	hnet.slot_to_peer = {1: 1}
	hnet.army_manager = hmain.opr_army_manager
	hnet.table_number.open_room()
	hnet.table_number.raise()
	nets[1] = hnet
	for pid in peers:
		var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
		var gmain: Node = grun.scene()
		runs[pid] = grun
		mains[pid] = gmain
		var gnet := WiredNet.new()
		gnet.is_host = false
		gnet.host_seat = 1
		gnet.my_slot = int(peers[pid])
		gnet.my_peer = int(pid)
		gnet.owner_main = gmain
		gnet.army_manager = gmain.opr_army_manager
		gnet.table_number.take_over(hnet.table_number.wire())
		nets[pid] = gnet
		hnet.connected_peers.append(int(pid))
		hnet.validated_peers[int(pid)] = true
		hnet.peer_to_slot[int(pid)] = int(peers[pid])
		hnet.slot_to_peer[int(peers[pid])] = int(pid)
	await hrun.simulate_frames(4)
	for pid in nets:
		var n: WiredNet = nets[pid]
		n.peers_by_id = nets.duplicate()
		n.peer_to_slot = hnet.peer_to_slot.duplicate()
		n.slot_to_peer = hnet.slot_to_peer.duplicate()
		var m: Node = mains[pid]
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		for s in [1, 2, 3]:
			var a := OPRApiClient.OPRArmy.new()
			a.id = "army_%d" % s
			a.name = "Army %d" % s
			a.game_system = "gf"
			m.opr_army_manager.armies[s] = a
		var real_net := _attach_net(m, n)
		_tables.append({"main": m, "net": n, "real_net": real_net})
	return {"runs": runs, "mains": mains, "nets": nets}


func _spawn_late_watcher(room: Dictionary, peer_id := 44, slot := 4) -> Dictionary:
	var hnet: WiredNet = room["nets"][1]
	var wrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var wmain: Node = wrun.scene()
	await wrun.simulate_frames(4)
	var wnet := WiredNet.new()
	wnet.is_host = false
	wnet.host_seat = 1
	wnet.my_slot = slot
	wnet.my_peer = peer_id
	wnet.owner_main = wmain
	wnet.army_manager = wmain.opr_army_manager
	wnet.await_first_table()
	hnet.connected_peers.append(peer_id)
	hnet.validated_peers[peer_id] = true
	hnet.peer_to_slot[peer_id] = slot
	hnet.slot_to_peer[slot] = peer_id
	for pid in room["nets"]:
		(room["nets"][pid] as WiredNet).peers_by_id[peer_id] = wnet
		(room["nets"][pid] as WiredNet).peer_to_slot[peer_id] = slot
	wnet.peers_by_id = hnet.peers_by_id.duplicate()
	wnet.peer_to_slot = hnet.peer_to_slot.duplicate()
	wnet.slot_to_peer = hnet.slot_to_peer.duplicate()
	var wreal := _attach_net(wmain, wnet)
	_tables.append({"main": wmain, "net": wnet, "real_net": wreal})
	room["runs"][peer_id] = wrun
	room["mains"][peer_id] = wmain
	room["nets"][peer_id] = wnet
	return {"run": wrun, "main": wmain, "net": wnet}


func _add_unit(room: Dictionary, pid: int, uid: String, title: String, pos: Vector3) -> void:
	var base_net := _next_net_id
	_next_net_id += 3
	for peer_id in (room["mains"] as Dictionary):
		var m: Node = room["mains"][peer_id]
		var gu := E2EBoot.make_unit(m, pid, title, [pos])
		m.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		gu.unit_properties["unit_id"] = uid
		gu.unit_properties["player_id"] = pid
		gu.unit_properties["unit_name"] = title
		gu.unit_properties["game_system"] = "gf"
		m.opr_army_manager.game_units[uid] = gu
		var mi: ModelInstance = gu.models[0]
		mi.model_index = 0
		mi.node.set_meta("network_id", base_net)
		mi.node.set_meta("game_unit", gu)
		mi.node.set_meta("model_index", 0)
		mi.node.set_meta("player_id", pid)
		mi.node.add_to_group("selectable")
		mi.node.add_to_group("opr_unit")
		if m.object_manager != null and mi.node.get_parent() != m.object_manager:
			mi.node.reparent(m.object_manager)


func _build_replacement(gmain: Node, slot: int, prefix := "u_p2_new") -> Dictionary:
	gmain.opr_army_manager.retire_army(slot)
	var units: Array[Dictionary] = []
	var objects: Array[Array] = []
	for idx in [1, 2]:
		var uid := "%s_%d" % [prefix, idx]
		var gu := E2EBoot.make_unit(gmain, slot, "NewSeat%d_%d" % [slot, idx], [Vector3(0.25 + 0.1 * idx, 0.0, 0.4)])
		gmain.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		gu.unit_properties["unit_id"] = uid
		gu.unit_properties["player_id"] = slot
		gu.unit_properties["unit_name"] = "NewSeat%d_%d" % [slot, idx]
		gu.unit_properties["game_system"] = "gf"
		gmain.opr_army_manager.game_units[uid] = gu
		var mi: ModelInstance = gu.models[0]
		mi.model_index = 0
		var nid: int = slot * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 50 + idx
		mi.node.set_meta("network_id", nid)
		mi.node.set_meta("game_unit", gu)
		mi.node.set_meta("model_index", 0)
		mi.node.set_meta("player_id", slot)
		mi.node.add_to_group("selectable")
		mi.node.add_to_group("opr_unit")
		if mi.node.get_parent() != gmain.object_manager:
			mi.node.reparent(gmain.object_manager)
		var udict := gu.to_dict()
		udict["model_positions"] = [{"position": [mi.node.global_position.x, 0.0, mi.node.global_position.z], "rotation": [0.0, 0.0, 0.0], "visible": true}]
		var odict: Dictionary = gmain.save_manager._serialize_object(mi.node)
		odict["type"] = "opr_unit"
		odict["player_id"] = slot
		odict["model_index"] = 0
		odict["network_id"] = nid
		odict["game_unit_id"] = uid
		units.append(udict)
		objects.append([odict])
	return {"units": units, "objects": objects}


func _build_p2_replacement(gmain: Node, prefix := "u_p2_new") -> Dictionary:
	return _build_replacement(gmain, 2, prefix)


func _request_count(net: WiredNet) -> int:
	return net.sent.filter(func(e: Dictionary) -> bool: return str(e.get("t", "")) == "request_game_state").size()


func _settle(room: Dictionary, frames := 8) -> void:
	for _i in range(2):
		for pid in (room["runs"] as Dictionary):
			await (room["runs"][pid] as GdUnitSceneRunner).simulate_frames(frames)


func _unit_ids_for(main: Node, seat: int) -> Array[String]:
	var ids: Array[String] = []
	for gu in main.opr_army_manager.get_game_units_for_player(seat):
		ids.append(str((gu as GameUnit).unit_id))
	ids.sort()
	return ids


## 1. Watcher joins between batch 1 and batch 2 of P2's army stream, finishes restoring old P2,
##    then P2 sends batch 2 + complete -> watcher must converge to P2's new roster.
func test_watcher_joining_between_batches_receives_new_army_after_stream_completes() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))

	# P2 begins sending header + first unit BEFORE watcher joins.
	var rep := _build_p2_replacement(gmain)
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "New Army 2", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)

	# Watcher joins mid-stream and finishes restoring old P2 before P2 sends the rest.
	var w := await _spawn_late_watcher(room, 44, 4)
	var wmain: Node = w["main"]
	await hmain.call("_send_join_state", 44)
	await _settle(room, 10)
	assert_array(_unit_ids_for(wmain, 2)).is_equal(["u_p2_old"])

	# P2 sends the second unit and complete.
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	await _settle(room, 14)

	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_p2_new_1", "u_p2_new_2"])
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Watcher joining between stream batches must converge to host's new P2 roster").is_equal(["u_p2_new_1", "u_p2_new_2"])


## 2. Watcher's join snapshot arrives AFTER P2's complete (drop_held_frames(true) keeps another
##    guest's held army frames, and the provisional snapshot triggers one request_game_state held
##    behind host's armies_on_their_way until P2 stands).
func test_watcher_whose_complete_arrives_before_join_snapshot_still_converges() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))

	var rep := _build_p2_replacement(gmain, "u_drop")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Drop Race Army", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)

	var w := await _spawn_late_watcher(room, 44, 4)
	var wmain: Node = w["main"]
	var wnet: WiredNet = w["net"]
	# Hold host's first sync_game_state while P2's complete arrives at watcher first.
	hnet.hold_commands = ["sync_game_state"]
	await hmain.call("_send_join_state", 44)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 44)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 44)
	await _settle(room, 4)

	# Deliver the provisional join snapshot (drop_held_frames(true) keeps P2's army frames);
	# watcher must ask ONCE for the table while host still awaits P2's completion.
	hnet.hold_commands.clear()
	hnet.flush_held()
	await _settle(room, 8)
	assert_int(_request_count(wnet)).override_failure_message(
		"Watcher must send exactly one request_game_state after provisional snapshot").is_equal(1)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 1)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 1)
	await _settle(room, 14)

	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_drop_1", "u_drop_2"])
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Watcher must converge via held request_game_state once host finishes P2").is_equal(["u_drop_1", "u_drop_2"])
	assert_int(_request_count(wnet)).override_failure_message(
		"Watcher must not send a second request_game_state while one is owed").is_equal(1)


## 3. Two-socket race: watcher receives P2's complete and requests the table BEFORE host receives
##    P2's complete -> host holds request_game_state until P2's army stands, then sends new roster.
func test_late_joiner_request_beating_senders_complete_still_gets_new_army() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))

	# Only host receives header + unit 0 (simulating watcher missed header).
	var rep := _build_p2_replacement(gmain, "u_race")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Race Army", 2, 1]}, 1)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 1)
	await _settle(room, 4)

	# Watcher receives P2's complete FIRST -> sends request_game_state BEFORE host gets complete!
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 44)
	await _settle(room, 6)
	assert_array(_unit_ids_for(wmain, 2)).is_equal(["u_p2_old"])

	# Now host receives P2's unit 1 + complete -> finishes building, then answers held request.
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 1)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 1)
	await _settle(room, 14)

	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_race_1", "u_race_2"])
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Host must hold request_game_state behind armies_on_their_way so watcher gets new roster").is_equal(["u_race_1", "u_race_2"])


## 4. Control: a stale sync_army_complete from an older superseded import (number < army_numbers)
##    must NOT trigger ask_for_the_table().
func test_stale_complete_from_superseded_import_does_not_trigger_resync() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var gnet: WiredNet = room["nets"][42]
	var wnet: WiredNet = room["nets"][44]
	wnet.army_numbers[2] = 2
	wnet.sent.clear()

	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 44)
	await _settle(room, 6)
	var asked: bool = wnet.sent.any(func(e: Dictionary) -> bool: return str(e.get("t", "")) == "request_game_state")
	assert_bool(asked).override_failure_message(
		"Stale complete from superseded import must not request full table").is_false()


## 5 (b). P2 and P3 both start before watcher joins; P2 succeeds, P3 falls silent and times out ->
##        host releases watcher's held request_game_state once P3 aborts and watcher lands on host's table.
func test_mixed_outcome_p2_completes_p3_times_out_watcher_converges_to_host_table() -> void:
	var room := await _boot_room({42: 2, 43: 3})
	var hmain: Node = room["mains"][1]
	var g2main: Node = room["mains"][42]
	var g3main: Node = room["mains"][43]
	var g2net: WiredNet = room["nets"][42]
	var g3net: WiredNet = room["nets"][43]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldP2", Vector3(0.2, 0.0, 0.4))
	_add_unit(room, 3, "u_p3_old", "OldP3", Vector3(0.4, 0.0, 0.4))

	var rep2 := _build_replacement(g2main, 2, "u_mix2")
	var rep3 := _build_replacement(g3main, 3, "u_mix3")
	g2net.send_command("rpc", {"m": "sync_army_header", "a": [2, "Mix P2", 2, 1]}, 0)
	g2net.send_command("rpc", {"m": "sync_army_unit", "a": [rep2["units"][0], rep2["objects"][0], 2, 1]}, 0)
	g3net.send_command("rpc", {"m": "sync_army_header", "a": [3, "Mix P3", 2, 1]}, 0)
	g3net.send_command("rpc", {"m": "sync_army_unit", "a": [rep3["units"][0], rep3["objects"][0], 3, 1]}, 0)
	await _settle(room, 4)

	var w := await _spawn_late_watcher(room, 44, 4)
	var wmain: Node = w["main"]
	var wnet: WiredNet = w["net"]
	await hmain.call("_send_join_state", 44)
	await _settle(room, 10)
	assert_int(_request_count(wnet)).override_failure_message(
		"Provisional snapshot must trigger one request_game_state").is_equal(1)

	# P2 finishes while P3 stays silent.
	g2net.send_command("rpc", {"m": "sync_army_unit", "a": [rep2["units"][1], rep2["objects"][1], 2, 1]}, 1)
	g2net.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 1)
	await _settle(room, 10)
	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_mix2_1", "u_mix2_2"])
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Request must wait while P3 is still on its way").is_equal(["u_p2_old"])

	# P3 times out on host -> host releases the held request and watcher lands on host's table.
	hmain.call("_abort_import_await", 3)
	await _settle(room, 14)
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Watcher must receive P2's new army after P3 times out").is_equal(["u_mix2_1", "u_mix2_2"])
	assert_array(_unit_ids_for(wmain, 3)).override_failure_message(
		"Watcher must keep host's old P3 after P3 times out").is_equal(["u_p3_old"])
	assert_int(_request_count(wnet)).is_equal(1)


## 6 (c). P2 disconnects after watcher received P2's complete and before watcher plays it ->
##        seat check rejects complete, yet provisional snapshot still brings watcher to host's table.
func test_sender_disconnects_before_held_complete_replays_watcher_still_converges() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))

	var rep := _build_p2_replacement(gmain, "u_dc")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "DC Army", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)

	var w := await _spawn_late_watcher(room, 44, 4)
	var wmain: Node = w["main"]
	var wnet: WiredNet = w["net"]
	hnet.hold_commands = ["sync_game_state"]
	await hmain.call("_send_join_state", 44)
	# P2 finishes on BOTH host and watcher (watcher holds complete while waiting for first snapshot).
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	await _settle(room, 10)
	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_dc_1", "u_dc_2"])

	# P2 leaves and loses its seat binding BEFORE watcher drains its held complete.
	hnet.peer_to_slot.erase(42)
	hnet.slot_to_peer.erase(2)
	wnet.peer_to_slot.erase(42)
	wnet.slot_to_peer.erase(2)

	hnet.hold_commands.clear()
	hnet.flush_held()
	await _settle(room, 16)
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Watcher must converge to host's new P2 even after P2 disconnected before replay").is_equal(["u_dc_1", "u_dc_2"])
	assert_int(_request_count(wnet)).is_equal(1)


## 7 (d). Quiet room (no army on its way): join snapshot is final and triggers NO request_game_state.
func test_join_with_no_army_in_flight_sends_no_second_request() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))

	var w := await _spawn_late_watcher(room, 44, 4)
	var wmain: Node = w["main"]
	var wnet: WiredNet = w["net"]
	await hmain.call("_send_join_state", 44)
	await _settle(room, 12)
	assert_array(_unit_ids_for(wmain, 2)).is_equal(["u_p2_old"])
	assert_int(_request_count(wnet)).override_failure_message(
		"Final snapshot with no army in flight must not send request_game_state").is_equal(0)


## 8. One outstanding request: P4 joins while P2 is in flight (asks once), then P3's header reaches
##    both P1 and P4 and P3 stalls -> _abort_import_await(3) runs on BOTH P1 and P4; P4 must NOT
##    send a second request_game_state while its first is still owed, and must still converge after P2.
func test_abort_on_guest_while_table_already_owed_does_not_send_second_request() -> void:
	var room := await _boot_room({42: 2, 43: 3})
	var hmain: Node = room["mains"][1]
	var g2main: Node = room["mains"][42]
	var g3main: Node = room["mains"][43]
	var g2net: WiredNet = room["nets"][42]
	var g3net: WiredNet = room["nets"][43]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldP2", Vector3(0.2, 0.0, 0.4))
	_add_unit(room, 3, "u_p3_old", "OldP3", Vector3(0.4, 0.0, 0.4))

	# P2 starts before P4 joins; P4 restores provisional snapshot and asks once.
	var rep2 := _build_replacement(g2main, 2, "u_dedup2")
	g2net.send_command("rpc", {"m": "sync_army_header", "a": [2, "Dedup P2", 2, 1]}, 0)
	g2net.send_command("rpc", {"m": "sync_army_unit", "a": [rep2["units"][0], rep2["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)

	var w := await _spawn_late_watcher(room, 44, 4)
	var wmain: Node = w["main"]
	var wnet: WiredNet = w["net"]
	await hmain.call("_send_join_state", 44)
	await _settle(room, 10)
	assert_int(_request_count(wnet)).is_equal(1)

	# P3's header + unit 0 now reach BOTH P1 and P4 while P2 is still in flight; P3 stalls on both.
	var rep3 := _build_replacement(g3main, 3, "u_dedup3")
	g3net.send_command("rpc", {"m": "sync_army_header", "a": [3, "Dedup P3", 2, 1]}, 0)
	g3net.send_command("rpc", {"m": "sync_army_unit", "a": [rep3["units"][0], rep3["objects"][0], 3, 1]}, 0)
	await _settle(room, 4)
	hmain.call("_abort_import_await", 3)
	wmain.call("_abort_import_await", 3)
	await _settle(room, 6)
	assert_int(_request_count(wnet)).override_failure_message(
		"Guest abort while a table is already owed must not send a second request_game_state").is_equal(1)

	# P2 completes -> host releases the single held request -> watcher lands on host's table.
	g2net.send_command("rpc", {"m": "sync_army_unit", "a": [rep2["units"][1], rep2["objects"][1], 2, 1]}, 1)
	g2net.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 1)
	await _settle(room, 14)
	assert_array(_unit_ids_for(wmain, 2)).is_equal(["u_dedup2_1", "u_dedup2_2"])
	assert_array(_unit_ids_for(wmain, 3)).is_equal(["u_p3_old"])
	assert_int(_request_count(wnet)).override_failure_message(
		"Total request_game_state count must remain 1 after P2 finishes").is_equal(1)
