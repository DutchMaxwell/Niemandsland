extends GdUnitTestSuite
## Online co-op army-list lock during guided deployment (refuse Deploy while loading, else start
## at once; crossing import refused and host pushes state again to every peer).
## Real main.tscn tables, real MPCommand -> _on_raw_command -> _hold -> _hand_out_held queue,
## real sync_army_header/unit/complete receiver and real _send_join_state resync.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SoloHarness := preload("res://test/support/solo_harness.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const WayIn := preload("res://test/support/coop_wayin_facade.gd")
const Flow := preload("res://test/support/army_import_flow.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var peers_by_id: Dictionary = {}
	var sent: Array = []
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
			if is_instance_valid(other):
				(other as WiredNet).call_deferred("_on_raw_command", my_peer, frame)
		return true

	func move_objects_batch_networked(batch: Array, _preview := false) -> void:
		if owner_main == null or owner_main.object_manager == null:
			return
		var id_to_node: Dictionary = owner_main.object_manager.pieces_by_number()
		var i := 0
		while i + 3 < batch.size():
			var node: Node3D = id_to_node.get(int(batch[i]))
			if node != null:
				node.global_position = Vector3(float(batch[i + 1]), float(batch[i + 2]), float(batch[i + 3]))
			i += 4

	func send_game_meta(_system: String, _factions: Array) -> void:
		pass

	func rotate_objects_batch_networked(_batch: Array, _preview := false) -> void:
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
			if t["main"].solo_controller != null:
				t["main"].solo_controller.network_manager = t["real_net"]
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
	n.seat_held_by_ai = func(s: int) -> bool: return s == 3 and m.is_coop_table() and m.solo_ai_slots.has(3)
	n.seat_is_watcher = func(s: int) -> bool: return m.is_coop_table() and s > 3
	Facade.wire_net_signals(m, n)
	m.network_manager = n
	m.radial_menu_controller.network_manager = n
	m.object_manager._network_manager = n
	if m.solo_controller != null:
		m.solo_controller.network_manager = n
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
		m.solo_coop_table = true
		m.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		for s in [1, 2, 3]:
			var a := OPRApiClient.OPRArmy.new()
			a.id = "army_%d" % s
			a.name = "Army %d" % s
			a.game_system = "gf"
			m.opr_army_manager.armies[s] = a
		SoloHarness.start(m, [3], 1)
		var real_net := _attach_net(m, n)
		Facade.set_fast_batch(m)
		_tables.append({"main": m, "net": n, "real_net": real_net})
	return {"runs": runs, "mains": mains, "nets": nets}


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
		gu.unit_properties["faction_folder"] = "battle_brothers"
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


func _build_p2_replacement(gmain: Node, prefix := "u_p2_new") -> Dictionary:
	gmain.opr_army_manager.retire_army(2)
	var units: Array[Dictionary] = []
	var objects: Array[Array] = []
	for idx in [1, 2]:
		var uid := "%s_%d" % [prefix, idx]
		var gu := E2EBoot.make_unit(gmain, 2, "NewPartner%d" % idx, [Vector3(0.25 + 0.1 * idx, 0.0, 0.4)])
		gmain.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		gu.unit_properties["unit_id"] = uid
		gu.unit_properties["player_id"] = 2
		gu.unit_properties["unit_name"] = "NewPartner%d" % idx
		gu.unit_properties["game_system"] = "gf"
		gmain.opr_army_manager.game_units[uid] = gu
		var mi: ModelInstance = gu.models[0]
		mi.model_index = 0
		var nid: int = 2 * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 50 + idx
		mi.node.set_meta("network_id", nid)
		mi.node.set_meta("game_unit", gu)
		mi.node.set_meta("model_index", 0)
		mi.node.set_meta("player_id", 2)
		mi.node.add_to_group("selectable")
		mi.node.add_to_group("opr_unit")
		if mi.node.get_parent() != gmain.object_manager:
			mi.node.reparent(gmain.object_manager)
		var udict := gu.to_dict()
		udict["model_positions"] = [{"position": [mi.node.global_position.x, 0.0, mi.node.global_position.z], "rotation": [0.0, 0.0, 0.0], "visible": true}]
		var odict: Dictionary = gmain.save_manager._serialize_object(mi.node)
		odict["type"] = "opr_unit"
		odict["player_id"] = 2
		odict["model_index"] = 0
		odict["network_id"] = nid
		odict["game_unit_id"] = uid
		units.append(udict)
		objects.append([odict])
	return {"units": units, "objects": objects}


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


func _count_full_states_to(hnet: WiredNet, target_peer: int) -> int:
	return hnet.sent.filter(func(e: Dictionary) -> bool:
		return str(e.get("t", "")) == "sync_game_state" and int(e.get("to", -1)) in [0, target_peer]).size()


## 1. Deploy refused while a stream is running; pressing Deploy again after it finishes starts
##    at once and all three tables (host, partner, watcher) share identical P2 rosters.
func test_deploy_refused_while_stream_runs_then_starts_with_equal_rosters() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	var rep := _build_p2_replacement(gmain)
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "New Army 2", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)

	Facade.clear_toast(hmain)
	Facade.start_deploy_pressed(hmain)
	await _settle(room, 4)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Deploy must be refused while an army stream is still loading").is_empty()
	assert_str(Facade.toast_text(hmain)).contains("still loading")

	# Stream finishes -> pressing Deploy again starts at once with equal rosters on every table.
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	await _settle(room, 10)

	Facade.start_deploy_pressed(hmain)
	await _settle(room, 6)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("rolloff")
	assert_str(str(Facade.deploy_fsm(gmain).get("phase", ""))).is_equal("rolloff")
	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_p2_new_1", "u_p2_new_2"])
	assert_array(_unit_ids_for(gmain, 2)).is_equal(["u_p2_new_1", "u_p2_new_2"])
	assert_array(_unit_ids_for(wmain, 2)).is_equal(["u_p2_new_1", "u_p2_new_2"])


## 2. Crossing import on an occupied seat while guide runs (with one unit already placed):
##    refused at host with log line, at most one push per peer, host guide keeps phase/turn/placed
##    unit, trailing batches from sender do not bring refused units back, all tables match host.
func test_crossing_import_refused_pushes_once_preserves_guide_and_ignores_trailing_batches() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.45))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	await Facade.deploy_begin_side(hmain, "north", false)
	Facade.mark_human_placed(hmain, "u_h1")
	Facade.broadcast_room_state(hmain)
	await _settle(room, 6)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")
	assert_bool(bool(Facade.deploy_fsm(hmain).get("human_turn", false))).is_true()

	# Partner starts sending a crossing army: header is refused at host and host pushes state.
	hnet.sent.clear()
	Facade.clear_log(hmain)
	var rep := _build_p2_replacement(gmain)
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Crossing Army 2", 2, 1]}, 0)
	await _settle(room, 10)

	# Trailing batches continue from the sender AFTER the host's state push already reached them.
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	await _settle(room, 10)

	# Point 1: at most two full states per peer (1 to P2, 1..2 to P4).
	assert_int(_count_full_states_to(hnet, 42)).override_failure_message(
		"Host must push at most 2 full states to partner on a refused stream").is_less_equal(2)
	assert_int(_count_full_states_to(hnet, 42)).is_greater_equal(1)
	assert_int(_count_full_states_to(hnet, 44)).override_failure_message(
		"Host must push at most 2 full states to watcher on a refused stream").is_less_equal(2)
	assert_int(_count_full_states_to(hnet, 44)).is_greater_equal(1)
	assert_str(Facade.log_text(hmain)).contains("Armies are locked once deployment starts")

	# Point 2: host's own guide continues untouched, partners read the same phase and turn.
	var hfsm := Facade.deploy_fsm(hmain)
	assert_str(str(hfsm.get("phase", ""))).is_equal("main")
	assert_bool(bool(hfsm.get("human_turn", false))).is_true()
	assert_bool((hfsm.get("human_placed", {}) as Dictionary).has("u_h1")).is_true()
	assert_str(str(Facade.deploy_fsm(gmain).get("phase", ""))).is_equal("main")
	assert_str(str(Facade.deploy_fsm(wmain).get("phase", ""))).is_equal("main")

	# Point 3: refused units never come back on sender, host, or watcher.
	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(gmain, 2)).override_failure_message(
		"Partner roster must match host after resync and trailing batches").is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(wmain, 2)).is_equal(["u_p2_old"])


## 3. Crossing import on an EMPTY seat: refused at host and resynced back to empty on partner.
func test_crossing_import_on_empty_seat_refused_and_resynced_empty() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))
	hmain.opr_army_manager.armies.erase(2)
	gmain.opr_army_manager.armies.erase(2)

	Facade.start_deploy_pressed(hmain)
	await _settle(room, 6)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("rolloff")

	# Partner imports on empty seat 2 and sends header across Deploy start.
	var rep := _build_p2_replacement(gmain, "u_empty_cross")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Late Empty Army", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	await _settle(room, 10)

	assert_array(_unit_ids_for(hmain, 2)).is_empty()
	assert_array(_unit_ids_for(gmain, 2)).override_failure_message(
		"Partner's empty seat must match host (empty) after crossing import refusal").is_empty()


## 4. An accepted AI-list download at host finishing after Deploy is refused and old list stays.
func test_accepted_ai_download_ending_after_deploy_refused_and_keeps_old_list() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "OldAI", Vector3(0.0, 0.0, -0.4))

	Facade.start_deploy_pressed(hmain)
	await _settle(room, 6)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("rolloff")

	var new_ai := OPRApiClient.OPRArmy.new()
	new_ai.id = "new_ai_list"
	new_ai.name = "New AI"
	new_ai.player_id = 3
	new_ai.game_system = "gf"
	Facade.clear_log(hmain)
	var admitted := await Facade.import_army_handoff(hmain, new_ai, 3, true)
	assert_bool(admitted).override_failure_message(
		"Host AI download finishing after Deploy must be refused").is_false()
	assert_str(Facade.log_text(hmain)).contains("Armies are locked once deployment starts")
	assert_array(_unit_ids_for(hmain, 3)).is_equal(["u_ai1"])


## 5. Empty start (only dead human unit): refused immediately, guide does not start.
func test_empty_start_refused_with_no_living_human_unit() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))
	_add_unit(room, 1, "u_dead", "DeadHost", Vector3(-0.3, 0.0, 0.4))
	for m: Node in [hmain, gmain]:
		var dead_gu: GameUnit = m.opr_army_manager.get_game_unit_by_id("u_dead")
		(dead_gu.models[0] as ModelInstance).is_alive = false

	Facade.clear_toast(hmain)
	Facade.start_deploy_pressed(hmain)
	await _settle(room, 4)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_empty()
	assert_str(Facade.toast_text(hmain)).contains("human army")


## 6. Stream timed out at co-op host pushes host state so sender converges back to host's truth.
func test_timed_out_stream_at_host_resyncs_sender_back_to_host_truth() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	var rep := _build_p2_replacement(gmain, "u_timeout")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Stalled Army 2", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)
	assert_array(_unit_ids_for(gmain, 2)).is_equal(["u_timeout_1", "u_timeout_2"])

	# Host times out the stalled stream -> pushes host state -> sender restores host's old roster.
	Facade.abort_import_await(hmain, 2)
	await _settle(room, 10)
	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(gmain, 2)).override_failure_message(
		"Sender must converge back to host roster after host aborts timed-out stream").is_equal(["u_p2_old"])


## 7. Locked empty seat during guide refuses Import button with deployment-lock text (no "replace"),
##    and stays locked on an offline host.
func test_locked_empty_seat_refuses_import_button_and_survives_offline_host() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var hnet: WiredNet = room["nets"][1]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))
	hmain.opr_army_manager.armies.erase(2)
	gmain.opr_army_manager.armies.erase(2)

	Facade.start_deploy_pressed(hmain)
	await _settle(room, 6)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("rolloff")

	Facade.clear_toast(gmain)
	Facade.import_opr_army(gmain)
	assert_str(Facade.toast_text(gmain)).contains("Armies are locked once deployment starts")
	assert_str(Facade.toast_text(gmain).to_lower()).not_contains("replace")
	assert_bool(Facade.army_import_allowed(gmain, 2)).is_false()
	assert_bool(Facade.army_import_allowed(hmain, 1)).is_false()

	hnet.connected = false
	assert_bool(Facade.army_import_allowed(hmain, 1)).is_false()
	assert_bool(Facade.army_import_allowed(hmain, 2)).override_failure_message(
		"Empty seat 2 must stay locked on offline host during active guide").is_false()


## 8. Watcher rebuilding the same table with P2's full refused stream held in
##    _held_frames must drop those held army frames on corrective sync_game_state (armies_locked)
##    so the refused army does not replay after correction.
func test_watcher_rebuilding_drops_held_refused_stream_on_locked_correction() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.45))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	await Facade.deploy_begin_side(hmain, "north", false)
	Facade.broadcast_room_state(hmain)
	await _settle(room, 6)

	# Watcher P4 is rebuilding the same table when P2's entire replacement stream queues on P4.
	var hold_gen: int = await wmain.save_manager.begin_restore(SaveManager.Restore.TABLE)
	var rep := _build_p2_replacement(gmain, "u_held_replay")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Held Replay", 2, 1]}, 44)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 44)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 44)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 44)
	await _settle(room, 4)

	# Now P2's header hits host -> host refuses and pushes locked correction to P2 and P4 BEFORE drain.
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Held Replay", 2, 1]}, 1)
	await _settle(room, 4)
	wmain.save_manager.end_restore(hold_gen)
	await _settle(room, 14)

	assert_str(str(Facade.deploy_fsm(wmain).get("phase", ""))).is_equal("main")
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Watcher must drop held refused stream on locked correction and keep host's old roster").is_equal(["u_p2_old"])


## 9. On a locked state push, held army frames fall while a non-army frame from another
##    guest written for a table still arriving here (_place_of == 1) survives.
func test_locked_state_drops_held_army_frames_but_keeps_future_table_guest_frame() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	var wnet: WiredNet = room["nets"][44]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.45))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	await Facade.deploy_begin_side(hmain, "north", false)
	Facade.broadcast_room_state(hmain)
	await _settle(room, 6)

	# Watcher P4 is behind by one table number when a non-army command from P2 for the newer
	# table (_place_of == 1) AND a refused P2 army header both queue on P4.
	var cur_num: Array = hnet.table_number.wire()
	var next_num: Array = [cur_num[0], int(cur_num[1]) + 1]
	var future_frame: PackedByteArray = MPCommand.encode("redeploy_step", 901, {"ping": 1}, next_num)
	var army_frame: PackedByteArray = MPCommand.encode("rpc", 902, {"m": "sync_army_header", "a": [2, "Refused", 1, 1]}, next_num)
	var hold_gen: int = await wmain.save_manager.begin_restore(SaveManager.Restore.TABLE)
	wnet._on_raw_command(42, future_frame)
	wnet._on_raw_command(42, army_frame)
	assert_int(wnet._held_frames.size()).is_equal(2)

	# Host pushes a locked full state for the arriving table (next_num): drops army_frame only.
	hnet.table_number.raise()
	await hmain.call("_send_join_state", 44)
	await _settle(room, 3)
	var held_names: Array = wnet._held_frames.map(func(f: Array) -> String: return wnet._name_of(f[1]))
	assert_bool(held_names.has("redeploy_step")).override_failure_message(
		"Non-army frame from another guest for arriving table (_place_of == 1) must survive locked state").is_true()
	assert_bool(held_names.has("sync_army_header")).override_failure_message(
		"Held army frame must be dropped on locked state").is_false()
	wmain.save_manager.end_restore(hold_gen)
	await _settle(room, 8)
	assert_array(_unit_ids_for(wmain, 2)).is_equal(["u_p2_old"])


## 10. Remap clears existing busy and ignores a late sync_peer_busy(true) from retired peer 42
##     delivered through the command channel after remap to 52, so Deploy starts cleanly.
func test_busy_peer_remapped_and_late_busy_from_retired_id_does_not_block_deploy() -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var hnet: WiredNet = room["nets"][1]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	hnet._set_remote_peer_busy(42, true)
	assert_bool(hnet.is_any_remote_peer_busy()).is_true()

	# Direct remap 42 -> 52 with no disconnect, then a late sync_peer_busy(true) from retired 42.
	hnet._rpc_remap_peer(42, 52, 2)
	var late_busy: PackedByteArray = MPCommand.encode("rpc", 999, {"m": "sync_peer_busy", "a": [true]}, [])
	hnet._on_raw_command(42, late_busy)
	hnet._set_remote_peer_busy(52, false)
	assert_bool(hnet.is_any_remote_peer_busy()).override_failure_message(
		"Late sync_peer_busy(true) from retired peer 42 must be ignored after remap to 52").is_false()

	Facade.start_deploy_pressed(hmain)
	await _settle(room, 4)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"Deploy must start after remapped peer is idle despite late busy from retired id").is_equal("rolloff")


## 11. Host timeout before Deploy while existing watcher P4 rebuilds -> unlocked correction names
##     the refused seat and import number, so P4 drops held frames of that refusal and all three
##     tables stay on old P2.
func test_pre_deploy_host_timeout_drops_held_refused_stream_on_rebuilding_watcher() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.45))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	# Leave guide idle. Hold P4's same-table restore, broadcast P2 header + first unit to all.
	var hold_gen: int = await wmain.save_manager.begin_restore(SaveManager.Restore.TABLE)
	var rep := _build_p2_replacement(gmain, "u_pre_to")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "PreDeployTimeout", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)

	# Host times out P2's stream and pushes unlocked correction with army_refused = [2, 1];
	# P2's second unit + complete cross the correction while P4 still holds the restore.
	hmain.call("_abort_import_await", 2)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	await _settle(room, 4)
	wmain.save_manager.end_restore(hold_gen)
	await _settle(room, 14)

	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(gmain, 2)).is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Watcher must drop refused pre-deploy stream named by army_refused and match host/P2").is_equal(["u_p2_old"])


## 12. P2 re-imports (number 2) right after pre-deploy refusal (number 1) while P4 still rebuilds ->
##     P4 drops number 1, keeps number 2, and the new army stands on all three tables.
func test_pre_deploy_reimport_after_refusal_survives_on_rebuilding_watcher_across_all_three() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.45))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	var hold_gen: int = await wmain.save_manager.begin_restore(SaveManager.Restore.TABLE)
	var rep1 := _build_p2_replacement(gmain, "u_ref1")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Refused1", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep1["units"][0], rep1["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)

	# Host times out number 1 (sends correction with army_refused = [2, 1]).
	hmain.call("_abort_import_await", 2)
	await _settle(room, 4)

	# P2 immediately sends a brand-new import (number 2) while P4 is still holding restore!
	var rep2 := _build_p2_replacement(gmain, "u_fresh2")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Fresh2", 2, 2]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep2["units"][0], rep2["objects"][0], 2, 2]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep2["units"][1], rep2["objects"][1], 2, 2]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 2]}, 0)
	await _settle(room, 4)
	wmain.save_manager.end_restore(hold_gen)
	await _settle(room, 16)

	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_fresh2_1", "u_fresh2_2"])
	assert_array(_unit_ids_for(gmain, 2)).is_equal(["u_fresh2_1", "u_fresh2_2"])
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Newer import (number 2) must survive army_refused=[2,1] on rebuilding watcher").is_equal(["u_fresh2_1", "u_fresh2_2"])


## 13. Pending-join overlap: P1 is restoring while P4's push already waits in _pending_joins;
##     P2 times out -> refusal is remembered per peer and carried when P4's waiting push builds
##     state, so P4 drops P2's held stream and matches host.
func test_pending_join_carries_refusal_recorded_while_host_restore_waits() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var wmain: Node = room["mains"][44]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.45))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))

	# Hold P1's restore AND P4's restore; start a join push to P4 so P4 is in _pending_joins.
	var h_gen: int = await hmain.save_manager.begin_restore(SaveManager.Restore.TABLE)
	var w_gen: int = await wmain.save_manager.begin_restore(SaveManager.Restore.TABLE)
	hmain.call("_send_join_state", 44)
	await _settle(room, 2)

	# P2 starts streaming, then host times out P2 while P4's push is still waiting; tail crosses.
	var rep := _build_p2_replacement(gmain, "u_pj_to")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "PendingJoinTimeout", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)
	hmain.call("_abort_import_await", 2)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][1], rep["objects"][1], 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	await _settle(room, 4)

	# Release host restore so P4's waiting push builds & sends state carrying {2: 1}, then release P4.
	hmain.save_manager.end_restore(h_gen)
	await _settle(room, 4)
	wmain.save_manager.end_restore(w_gen)
	await _settle(room, 14)

	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(gmain, 2)).is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Waiting join push must carry per-peer refusal recorded while host restore waited").is_equal(["u_p2_old"])


## 14. Two seats refused while one push waits: both seat 2 and seat 3 time out while P4's push
##     waits -> single built state carries {2: 1, 3: 1} and P4 drops both refused streams.
func test_two_seats_refused_while_one_push_waits_both_dropped_on_watcher() -> void:
	var room := await _boot_room({42: 2, 43: 3, 44: 4})
	var hmain: Node = room["mains"][1]
	var g2main: Node = room["mains"][42]
	var g3main: Node = room["mains"][43]
	var wmain: Node = room["mains"][44]
	var g2net: WiredNet = room["nets"][42]
	var g3net: WiredNet = room["nets"][43]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.45))
	_add_unit(room, 2, "u_p2_old", "OldP2", Vector3(0.2, 0.0, 0.4))
	_add_unit(room, 3, "u_p3_old", "OldP3", Vector3(0.4, 0.0, 0.4))

	var h_gen: int = await hmain.save_manager.begin_restore(SaveManager.Restore.TABLE)
	var w_gen: int = await wmain.save_manager.begin_restore(SaveManager.Restore.TABLE)
	hmain.call("_send_join_state", 44)
	await _settle(room, 2)

	var rep2 := _build_p2_replacement(g2main, "u_two2")
	var rep3 := _build_p2_replacement(g3main, "u_two3")
	for i in range(rep3["units"].size()):
		(rep3["units"][i] as Dictionary)["unit_properties"]["player_id"] = 3
		(rep3["objects"][i][0] as Dictionary)["player_id"] = 3
		(rep3["objects"][i][0] as Dictionary)["network_id"] = 3 * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 50 + i + 1
	g2net.send_command("rpc", {"m": "sync_army_header", "a": [2, "Two2", 2, 1]}, 0)
	g2net.send_command("rpc", {"m": "sync_army_unit", "a": [rep2["units"][0], rep2["objects"][0], 2, 1]}, 0)
	g3net.send_command("rpc", {"m": "sync_army_header", "a": [3, "Two3", 2, 1]}, 0)
	g3net.send_command("rpc", {"m": "sync_army_unit", "a": [rep3["units"][0], rep3["objects"][0], 3, 1]}, 0)
	await _settle(room, 4)

	hmain.call("_abort_import_await", 2)
	hmain.call("_abort_import_await", 3)
	g2net.send_command("rpc", {"m": "sync_army_unit", "a": [rep2["units"][1], rep2["objects"][1], 2, 1]}, 0)
	g2net.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	g3net.send_command("rpc", {"m": "sync_army_unit", "a": [rep3["units"][1], rep3["objects"][1], 3, 1]}, 0)
	g3net.send_command("rpc", {"m": "sync_army_complete", "a": [3, {}, [], 1]}, 0)
	await _settle(room, 4)

	hmain.save_manager.end_restore(h_gen)
	await _settle(room, 4)
	wmain.save_manager.end_restore(w_gen)
	await _settle(room, 14)

	assert_array(_unit_ids_for(wmain, 2)).override_failure_message(
		"Watcher must drop refused seat 2 stream from combined refusal dictionary").is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(wmain, 3)).override_failure_message(
		"Watcher must drop refused seat 3 stream from combined refusal dictionary").is_equal(["u_p3_old"])


## 15. A refused army, against the computer and between people: its sender reads why, gets the host's table exactly once,
##     and both tables hold the same armies again.
func test_the_sender_of_a_refused_army_reads_why(way: String, word: String, computer: bool, test_parameters := [
		["incomplete", "arrived incomplete", true], ["incomplete", "arrived incomplete", false],
		["timeout", "did not arrive in time", true], ["timeout", "did not arrive in time", false],
		["locked", "Armies are locked once deployment starts", true]]) -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var hnet: WiredNet = room["nets"][1]
	var gnet: WiredNet = room["nets"][42]
	if not computer:
		_without_computer(room)
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	if way == "locked":
		_add_unit(room, 3, "u_ai1", "Nacht1", Vector3(0.0, 0.0, -0.4))
		Facade.start_deploy_pressed(hmain)
		await _settle(room, 6)
	hnet.sent.clear()
	Facade.clear_toast(gmain)

	var rep := _build_p2_replacement(gmain, "u_refused")
	gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Refused", 2, 1]}, 0)
	gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)
	if way == "timeout":
		Facade.abort_import_await(hmain, 2)
	else:
		gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	await _settle(room, 12)

	assert_str(Facade.toast_text(gmain)).override_failure_message(
		"The sender does not read why, it reads: " + Facade.toast_text(gmain)).contains(word)
	assert_str(Facade.toast_text(gmain)).contains("The host's table is loaded again.")
	assert_int(_count_full_states_to(hnet, 42)).override_failure_message("The sender got the table more or less than once").is_equal(1)
	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(gmain, 2)).is_equal(["u_p2_old"])


## 16. The host gives seat 3 to the computer while the list of seat 4 is under way, so that seat only watches by now: it reads
##     so and gets the host's table. Its Ready for the refused list counts for nothing, a new one counts once it plays again.
func test_a_list_of_a_seat_that_only_watches_by_now_is_refused_with_a_word() -> void:
	var room := await _boot_room({42: 2, 44: 4})
	var hmain: Node = room["mains"][1]
	var wmain: Node = room["mains"][44]
	var hnet: WiredNet = room["nets"][1]
	var wnet: WiredNet = room["nets"][44]
	_without_computer(room)
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.45))
	_add_unit(room, 2, "u_p2", "Partner", Vector3(0.3, 0.0, 0.4))
	_add_unit({"mains": {44: wmain}}, 4, "u_late", "LateUnit", Vector3(0.0, 0.0, 0.3))
	hnet.sent.clear()

	Facade.toggle_ai_seat(hmain, 3, true)
	assert_bool(hmain.is_coop_table()).is_true()
	wnet.set("_my_army", 7)
	wnet.send_command("rpc", {"m": "sync_army_header", "a": [4, "Late", 1, 7]}, 0)
	wnet.set_local_ready(true)
	await _settle(room, 12)

	assert_str(Facade.toast_text(wmain)).override_failure_message(
		"The sender does not read why, it reads: " + Facade.toast_text(wmain)).contains("You are watching.")
	assert_int(_count_full_states_to(hnet, 44)).override_failure_message("The sender got the table more or less than once").is_equal(1)
	for main: Node in (room["mains"] as Dictionary).values():   # the partner's table refuses the list too, only the host writes it down
		assert_int(Facade.log_text(main).count("You are watching.")).override_failure_message(Facade.log_text(main)).is_equal(1)
	assert_array(_unit_ids_for(wmain, 4)).override_failure_message("The sender keeps an army the host does not have").is_empty()
	assert_array(_unit_ids_for(wmain, 2)).is_equal(["u_p2"])
	assert_bool(WayIn.ready_for_slot(hnet, 4)).is_false()

	Facade.toggle_ai_seat(hmain, 3, false)
	await _settle(room, 4)
	assert_bool(wmain.is_coop_table()).is_false()
	wnet.set_local_ready(true)
	await _settle(room, 4)
	assert_bool(WayIn.ready_for_slot(hnet, 4)).override_failure_message(
		"The new Ready of the sender does not count: it still names the refused army").is_true()


## 17. The next import of the sender waits for the host's yes when the host's table comes in: the table ends that wait. A reason on the
##     screen stays there; without one the player reads what has become of the import. `held`: an army still builds at the sender, so
##     the host's table waits there for its turn.
func test_the_hosts_table_ends_a_waiting_import_and_the_reason_stays(refused: bool, held: bool, test_parameters := [
		[true, false], [false, false], [true, true], [false, true]]) -> void:
	var room := await _boot_room({42: 2})
	var hmain: Node = room["mains"][1]
	var gmain: Node = room["mains"][42]
	var gnet: WiredNet = room["nets"][42]
	_add_unit(room, 1, "u_h1", "HostUnit", Vector3(-0.3, 0.0, 0.4))
	_add_unit(room, 2, "u_p2_old", "OldPartner", Vector3(0.3, 0.0, 0.4))
	if refused:
		var rep := _build_p2_replacement(gmain, "u_refused")
		gnet.send_command("rpc", {"m": "sync_army_header", "a": [2, "Refused", 2, 1]}, 0)
		gnet.send_command("rpc", {"m": "sync_army_unit", "a": [rep["units"][0], rep["objects"][0], 2, 1]}, 0)
	await _settle(room, 4)
	Facade.clear_toast(gmain)

	var host: WiredNet = gnet.peers_by_id[1]
	gnet.peers_by_id.erase(1)   # the question of the next import is still on a slow line
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Next"
	army.player_id = 2
	army.game_system_abbrev = "gf"
	var done := [false]
	(func() -> void:
		await WayIn.import_army(gmain, army, 2, false)
		done[0] = true).call()
	assert_bool(gnet.awaiting_army_withdrawal()).override_failure_message("fixture: the next import does not wait").is_true()
	gnet.peers_by_id[1] = host
	var build := -1
	if held:
		build = await gmain.save_manager.begin_restore()
	if refused:
		gnet.send_command("rpc", {"m": "sync_army_complete", "a": [2, {}, [], 1]}, 0)
	else:
		gnet.ask_for_the_table()
	await _settle(room, 12)
	if held:
		gmain.save_manager.end_restore(build)
		await _settle(room, 12)

	assert_bool(done[0]).override_failure_message("the import still waits").is_true()
	assert_str(Flow.toast(gmain)).override_failure_message("the player reads a wrong reason").not_contains("Army unchanged")
	assert_bool(Facade.toast_shown(gmain)).override_failure_message("the reason is gone from the screen").is_equal(refused)
	if refused:
		assert_str(Facade.toast_text(gmain)).contains("arrived incomplete")
	else:
		assert_str(Flow.toast(gmain)).is_equal("The host's table has changed meanwhile. Import your army again.")
	assert_array(_unit_ids_for(hmain, 2)).is_equal(["u_p2_old"])
	assert_array(_unit_ids_for(gmain, 2)).is_equal(["u_p2_old"])


func _without_computer(room: Dictionary) -> void:
	for main: Node in (room["mains"] as Dictionary).values():
		main.solo_ai_slots.clear()
		main.solo_coop_table = false
