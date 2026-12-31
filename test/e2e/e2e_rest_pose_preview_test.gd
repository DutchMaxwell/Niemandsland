extends GdUnitTestSuite
## Resting-place tracking (position and facing together) across remote previews, local drags,
## turn-before-move previews, accepted local moves/turns, and backward-compatible 1-arg turns.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")


class WiredNet extends "res://scripts/network_manager.gd":
	var peers_by_id: Dictionary = {}
	var my_peer: int = 1
	var my_slot: int = 1
	var _remote_sender: int = 0
	var connected: bool = true
	var via_raw: bool = false
	var drop_previews: bool = false
	var queue_outgoing: bool = false
	var queued: Array = []
	var sent_count: int = 0

	func is_multiplayer_active() -> bool:
		return connected

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func _get_sender() -> int:
		return _command_sender if _command_sender > 0 else _remote_sender

	func _object_manager() -> Node:
		return get_parent().get_node_or_null("ObjectManager") if get_parent() != null else null

	func send_command(cmd_type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		if not connected:
			return false
		var targets: Array = [target_peer] if target_peer > 0 else peers_by_id.keys()
		for pid in targets:
			if int(pid) == my_peer:
				continue
			var raw: Variant = peers_by_id.get(int(pid))
			if is_instance_valid(raw) and (raw as WiredNet).connected:
				(raw as WiredNet).command_received.emit(cmd_type, payload, my_peer)
		return true

	func _remote_call(method: String, args: Array = [], target_peer: int = 0) -> void:
		if not connected:
			return
		sent_count += 1
		if drop_previews and method in ["move_objects_batch_networked", "rotate_objects_batch_networked"] \
				and args.size() > 1 and is_same(args[1], true):
			return
		var targets: Array = [target_peer] if target_peer > 0 else peers_by_id.keys()
		for pid in targets:
			if int(pid) == my_peer:
				continue
			var raw: Variant = peers_by_id.get(int(pid))
			if not is_instance_valid(raw) or not (raw as WiredNet).connected:
				continue
			if queue_outgoing:
				queued.append([raw, method, args.duplicate(true)])
				continue
			_deliver_to(raw as WiredNet, method, args)

	func flush() -> void:
		var batch := queued.duplicate()
		queued.clear()
		for item in batch:
			var dst: WiredNet = item[0]
			if is_instance_valid(dst) and dst.connected:
				_deliver_to(dst, str(item[1]), item[2] as Array)

	func _deliver_to(dst: WiredNet, method: String, args: Array) -> void:
		if via_raw:
			var frame: PackedByteArray = MPCommand.encode("rpc", 1, {"m": method, "a": args}, dst.table_number.wire())
			dst.call("_on_raw_command", my_peer, frame)
			return
		var prev := dst._remote_sender
		dst._remote_sender = my_peer
		dst.callv(method, args)
		dst._remote_sender = prev

	func _remote_call_unreliable(_method: String, _args: Array = [], _target_peer: int = 0) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _next_net_id: int = 7400


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	ActionReservation.reset()
	SoloController.mission_reset("end", {})


func after_test() -> void:
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].connected = false
			t["net"].peers_by_id.clear()
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["net"]):
			if t["net"].get_parent() != null:
				t["net"].get_parent().remove_child(t["net"])
			t["net"].free()
	_tables.clear()
	ActionReservation.reset()
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _boot_room(with_watcher := false) -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var gmain: Node = grun.scene()
	var hnet := WiredNet.new()
	var gnet := WiredNet.new()
	hnet.is_host = true
	hnet.host_seat = 1
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.army_manager = hmain.opr_army_manager
	hnet.connected_peers.assign([42, 99] if with_watcher else [42])
	hnet.validated_peers = {42: true, 99: true} if with_watcher else {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2, 99: 0} if with_watcher else {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.table_number.open_room()
	hnet.table_number.raise()
	gnet.is_host = false
	gnet.host_seat = 1
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.army_manager = gmain.opr_army_manager
	gnet.connected_peers.assign([1, 99] if with_watcher else [1])
	gnet.peer_to_slot = hnet.peer_to_slot.duplicate()
	gnet.slot_to_peer = hnet.slot_to_peer.duplicate()
	gnet.table_number.take_over(hnet.table_number.wire())
	var peer_map := {1: hnet, 42: gnet}
	var pairs: Array = [[hmain, hnet], [gmain, gnet]]
	var out := {"hmain": hmain, "hnet": hnet, "gmain": gmain, "gnet": gnet, "hrun": hrun, "grun": grun}
	if with_watcher:
		var wrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
		var wmain: Node = wrun.scene()
		var wnet := WiredNet.new()
		wnet.is_host = false
		wnet.host_seat = 1
		wnet.my_slot = 0
		wnet.my_peer = 99
		wnet.army_manager = wmain.opr_army_manager
		wnet.connected_peers.assign([1, 42])
		wnet.peer_to_slot = hnet.peer_to_slot.duplicate()
		wnet.slot_to_peer = hnet.slot_to_peer.duplicate()
		wnet.table_number.take_over(hnet.table_number.wire())
		peer_map[99] = wnet
		pairs.append([wmain, wnet])
		out["wmain"] = wmain
		out["wnet"] = wnet
		out["wrun"] = wrun
	for entry in pairs:
		(entry[1] as WiredNet).peers_by_id = peer_map.duplicate()
	await hrun.simulate_frames(4)
	for entry in pairs:
		var m: Node = entry[0]
		var n: WiredNet = entry[1]
		var real_net: Node = m.network_manager
		m.add_child(n)
		n.table_rebuilding = func() -> bool: return m.save_manager != null and m.save_manager.is_restore_in_flight()
		Facade.wire_net_signals(m, n)
		m.network_manager = n
		m.radial_menu_controller.network_manager = n
		m.object_manager._network_manager = n
		_tables.append({"main": m, "net": n, "real_net": real_net})
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		m.opr_army_manager.model_library = null
	return out


func _spawn_regiment(m: Node, slot: int, unit_name: String, block_pos: Vector3, nid: int) -> RegimentTray:
	var positions: Array = []
	for i in range(5):
		positions.append(block_pos + Vector3(-0.05 + i * 0.025, 0.0, 0.0))
	var gu := E2EBoot.make_unit(m, slot, unit_name, positions)
	gu.unit_properties["game_system"] = "aofr"
	gu.unit_properties["regiment_mode"] = true
	gu.unit_properties["base_width_mm"] = 25
	gu.unit_properties["base_depth_mm"] = 25
	for mi in gu.models:
		(mi as ModelInstance).node.add_to_group("miniature")
	m.opr_army_manager.game_units[gu.unit_id] = gu
	var reg: Regiment = m.opr_army_manager.form_regiment(gu)
	assert_object(reg).is_not_null()
	var rtray: RegimentTray = reg.tray
	rtray.set_meta("network_id", nid)
	if rtray.get_parent() != m.object_manager:
		rtray.reparent(m.object_manager)
	rtray.global_position = block_pos
	rtray.rotation.y = 0.0
	return rtray


func _wait_until(runner: GdUnitSceneRunner, done: Callable, max_frames: int = 120) -> void:
	for _i in range(max_frames):
		if done.call():
			return
		await runner.simulate_frames(1, 16)


## 24. Dragging a figure, then holding R during the drag so a turn preview arrives, then
##     disconnecting before drop must NOT erase the pickup rest pose: host restores the pickup centre.
func test_mid_drag_turn_preview_does_not_erase_pickup_rest_pose_on_disconnect() -> void:
	var room := await _boot_room(false)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var pickup := Vector3(-0.18, 0.0, 0.16)
	var nid := _next_net_id
	_next_net_id += 1
	var hgu := E2EBoot.make_unit(hmain, 2, "MidDragTurnUnit", [pickup])
	var ggu := E2EBoot.make_unit(gmain, 2, "MidDragTurnUnit", [pickup])
	var hm1: Node3D = (hgu.models[0] as ModelInstance).node
	var gm1: Node3D = (ggu.models[0] as ModelInstance).node
	for entry in [[hm1, hmain], [gm1, gmain]]:
		var nd: Node3D = entry[0]
		nd.set_meta("network_id", nid)
		if nd.get_parent() != entry[1].object_manager:
			nd.reparent(entry[1].object_manager)
		nd.global_position = pickup
		nd.rotation.y = 0.0

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gm1])
	var start_px := gcam.unproject_position(pickup)
	gmain.object_manager.call("_start_dragging", start_px)
	gm1.global_position = Vector3(0.24, 0.05, -0.10)
	gmain.object_manager._held_unsent = true
	gmain.object_manager.call("_process", 0.1)
	assert_float(hm1.global_position.distance_to(pickup)).is_greater(0.1)

	# Hold R while dragging so a turn preview arrives at the host, then disconnect without dropping.
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(hm1.rotation.y) > 0.2)
	assert_float(absf(hm1.rotation.y)).is_greater(0.2)

	gnet.connected = false
	hnet.call("_on_peer_disconnected", 42)
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)
	gmain.object_manager.put_down(true)

	assert_float(hm1.global_position.distance_to(pickup)).override_failure_message(
		"Mid-drag turn preview must keep the pickup rest pose so disconnect restores it on the host").is_less(0.001)


## 21. Guard: a held R turn that continues after the host moves the piece keeps turning at the new
##     place and lands at that new place with the released facing on all three tables.
func test_held_turn_continuing_after_host_move_ends_at_new_place_on_all_three_tables() -> void:
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var wmain: Node = room["wmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	hmain.object_manager.host_free_move = true
	gmain.object_manager.host_free_move = true
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.08, 0.0, 0.25)
	var nid1 := _next_net_id
	var nid2 := _next_net_id + 1
	_next_net_id += 2
	var hgu := E2EBoot.make_unit(hmain, 1, "ContinueTurnUnit", [p1, p2])
	var ggu := E2EBoot.make_unit(gmain, 1, "ContinueTurnUnit", [p1, p2])
	var wgu := E2EBoot.make_unit(wmain, 1, "ContinueTurnUnit", [p1, p2])
	var hm1: Node3D = (hgu.models[0] as ModelInstance).node
	var hm2: Node3D = (hgu.models[1] as ModelInstance).node
	var gm1: Node3D = (ggu.models[0] as ModelInstance).node
	var gm2: Node3D = (ggu.models[1] as ModelInstance).node
	var wm1: Node3D = (wgu.models[0] as ModelInstance).node
	var wm2: Node3D = (wgu.models[1] as ModelInstance).node
	for entry in [
		[hm1, nid1, hmain, p1], [hm2, nid2, hmain, p2],
		[gm1, nid1, gmain, p1], [gm2, nid2, gmain, p2],
		[wm1, nid1, wmain, p1], [wm2, nid2, wmain, p2],
	]:
		var nd: Node3D = entry[0]
		nd.set_meta("network_id", int(entry[1]))
		if nd.get_parent() != entry[2].object_manager:
			nd.reparent(entry[2].object_manager)
		nd.global_position = entry[3]
		nd.rotation.y = 0.0

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gm1])
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(gm1.rotation.y) > 0.2)
	var first_rot := gm1.rotation.y
	assert_float(absf(first_rot)).is_greater(0.2)

	# Host moves the models via row arrange while guest keeps holding R and aims to a new angle.
	hmain.object_manager.select_objects([hm1, hm2])
	hmain.object_manager.arrange_selected_in_rows(1)
	var arranged_p1 := hm1.global_position
	var cam2 := Camera3D.new()
	cam2.fov = 30.0
	gmain.add_child(cam2)
	cam2.global_position = Vector3(4.0, 3.0, 4.0)
	cam2.look_at(Vector3(4.0, 0.0, 3.5), Vector3.UP)
	cam2.make_current()
	await _wait_until(grun, func() -> bool: return absf(angle_difference(gm1.rotation.y, first_rot)) > 0.1)
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)
	gcam.make_current()
	cam2.free()
	var final_rot := gm1.rotation.y
	assert_float(absf(angle_difference(final_rot, first_rot))).is_greater(0.1)

	for nd in [gm1, hm1, wm1]:
		assert_float((nd as Node3D).global_position.distance_to(arranged_p1)).is_less(0.001)
		assert_float(absf(angle_difference((nd as Node3D).rotation.y, final_rot))).is_less(0.001)


## 22. Host arranges a figure to B while the guest holds R at A; the guest's older keepalive
##     preview A arrives at the host after B, then B reaches the guest, who aims further and
##     releases plain R (angle-only). Both tables must stand at B with the new changed angle.
func test_plain_r_release_after_late_keepalive_preview_restores_host_to_arranged_place() -> void:
	var room := await _boot_room(false)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	hmain.object_manager.host_free_move = true
	gmain.object_manager.host_free_move = true
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.08, 0.0, 0.25)
	var nid1 := _next_net_id
	var nid2 := _next_net_id + 1
	_next_net_id += 2
	var hgu := E2EBoot.make_unit(hmain, 1, "LatePreviewUnit", [p1, p2])
	var ggu := E2EBoot.make_unit(gmain, 1, "LatePreviewUnit", [p1, p2])
	var hm1: Node3D = (hgu.models[0] as ModelInstance).node
	var hm2: Node3D = (hgu.models[1] as ModelInstance).node
	var gm1: Node3D = (ggu.models[0] as ModelInstance).node
	var gm2: Node3D = (ggu.models[1] as ModelInstance).node
	for entry in [
		[hm1, nid1, hmain, p1], [hm2, nid2, hmain, p2],
		[gm1, nid1, gmain, p1], [gm2, nid2, gmain, p2],
	]:
		var nd: Node3D = entry[0]
		nd.set_meta("network_id", int(entry[1]))
		if nd.get_parent() != entry[2].object_manager:
			nd.reparent(entry[2].object_manager)
		nd.global_position = entry[3]
		nd.rotation.y = 0.0

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gm1])
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(gm1.rotation.y) > 0.2)
	var first_rot := gm1.rotation.y
	assert_float(absf(first_rot)).is_greater(0.2)

	# Buffer both directions independently: host arranges to B, guest refreshes old A before hearing B.
	hnet.queue_outgoing = true
	gnet.queue_outgoing = true
	hmain.object_manager.select_objects([hm1, hm2])
	hmain.object_manager.arrange_selected_in_rows(1)
	var arranged_p1 := hm1.global_position
	assert_float(arranged_p1.distance_to(p1)).is_greater(0.01)

	gnet._remote_call("move_objects_batch_networked", [[nid1, p1.x, p1.y, p1.z], true], 1)
	# Deliver guest's late preview A to host first (host displays A while remembering B).
	gnet.flush()
	assert_float(hm1.global_position.distance_to(p1)).is_less(0.001)
	# Now deliver host's B to guest.
	hnet.flush()
	assert_float(gm1.global_position.distance_to(arranged_p1)).is_less(0.001)
	hnet.queue_outgoing = false
	gnet.queue_outgoing = false

	# Guest keeps aiming to a new angle and releases plain R before the next keepalive refresh.
	var cam2 := Camera3D.new()
	cam2.fov = 30.0
	gmain.add_child(cam2)
	cam2.global_position = Vector3(4.0, 3.0, 4.0)
	cam2.look_at(Vector3(4.0, 0.0, 3.5), Vector3.UP)
	cam2.make_current()
	await _wait_until(grun, func() -> bool: return absf(angle_difference(gm1.rotation.y, first_rot)) > 0.1)
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)
	gcam.make_current()
	cam2.free()
	var final_rot := gm1.rotation.y
	assert_float(absf(angle_difference(final_rot, first_rot))).is_greater(0.1)

	assert_float(gm1.global_position.distance_to(arranged_p1)).is_less(0.001)
	assert_float(hm1.global_position.distance_to(arranged_p1)).override_failure_message(
		"Plain R release with null centre must restore the remembered arranged place B on the host").is_less(0.001)
	assert_float(absf(angle_difference(hm1.rotation.y, final_rot))).is_less(0.001)


## 20. Accepted sync_regiment_pose with a new facing while a guest holds an R preview on a third
##     table must record the new facing on the observer so guest disconnect keeps the accepted yaw.
func test_sync_regiment_pose_records_accepted_facing_on_third_table_across_guest_disconnect() -> void:
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var wmain: Node = room["wmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var wnet: WiredNet = room["wnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	hmain.object_manager.host_free_move = true
	gmain.object_manager.host_free_move = true
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 1, "RegPoseThird", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 1, "RegPoseThird", orig_pos, tray_nid)
	var wtray := _spawn_regiment(wmain, 1, "RegPoseThird", orig_pos, tray_nid)
	var uid: String = (hmain.opr_army_manager.get_all_game_units()[0] as GameUnit).unit_id
	for m in [gmain, wmain]:
		var gu: GameUnit = m.opr_army_manager.get_all_game_units()[0]
		var reg: Regiment = m.opr_army_manager.regiments[gu.unit_id]
		m.opr_army_manager.regiments.erase(gu.unit_id)
		m.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		m.opr_army_manager.game_units[uid] = gu
		m.opr_army_manager.regiments[uid] = reg

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gtray])
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(wtray.rotation.y) > 0.4)
	assert_float(absf(wtray.rotation.y)).is_greater(0.4)

	# Host applies and broadcasts an accepted regiment pose with a new centre and facing.
	var moved_pos := Vector3(0.18, 0.0, -0.06)
	var new_yaw := 1.25
	htray.global_position = moved_pos
	htray.rotation.y = new_yaw
	hnet.broadcast_regiment_pose(uid, moved_pos, new_yaw, htray.member_offsets())

	# Guest disconnects without releasing R: both host and watcher must keep moved_pos AND new_yaw.
	gnet.connected = false
	hnet.call("_on_peer_disconnected", 42)
	wnet.call("_on_peer_disconnected", 42)
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)

	assert_float(htray.global_position.distance_to(moved_pos)).is_less(0.001)
	assert_float(wtray.global_position.distance_to(moved_pos)).is_less(0.001)
	assert_float(absf(angle_difference(htray.rotation.y, new_yaw))).is_less(0.001)
	assert_float(absf(angle_difference(wtray.rotation.y, new_yaw))).override_failure_message(
		"Observer must keep the accepted sync_regiment_pose facing after guest disconnects").is_less(0.001)


## 5. Revoking host_free_move mid Shift+R puts the guest's held figures back immediately with
##    zero messages sent so guest and host rest pose stay agreed.
func test_revoking_free_move_during_shift_r_puts_back_guest_silently() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	hmain.object_manager.host_free_move = true
	gmain.object_manager.host_free_move = true
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.10, 0.0, 0.15)
	var nid1 := _next_net_id
	var nid2 := _next_net_id + 1
	_next_net_id += 2
	var hgu := E2EBoot.make_unit(hmain, 1, "FreeMoveHostUnit", [p1, p2])
	var ggu := E2EBoot.make_unit(gmain, 1, "FreeMoveHostUnit", [p1, p2])
	var hm1: Node3D = (hgu.models[0] as ModelInstance).node
	var hm2: Node3D = (hgu.models[1] as ModelInstance).node
	var gm1: Node3D = (ggu.models[0] as ModelInstance).node
	var gm2: Node3D = (ggu.models[1] as ModelInstance).node
	for pair_node in [[hm1, nid1, hmain, p1], [hm2, nid2, hmain, p2], [gm1, nid1, gmain, p1], [gm2, nid2, gmain, p2]]:
		var nd: Node3D = pair_node[0]
		nd.set_meta("network_id", int(pair_node[1]))
		if nd.get_parent() != pair_node[2].object_manager:
			nd.reparent(pair_node[2].object_manager)
		nd.global_position = pair_node[3]
		nd.rotation.y = 0.0

	gmain.object_manager.select_objects([gm1, gm2])
	var skey := InputEventKey.new()
	skey.physical_keycode = KEY_R
	skey.keycode = KEY_R
	skey.shift_pressed = true
	skey.pressed = true
	gmain.call("_unhandled_key_input", skey)
	gmain.call("_process", 0.15)
	assert_float(gm2.global_position.distance_to(p2)).is_greater(0.005)
	assert_float(hm2.global_position.distance_to(p2)).is_greater(0.005)

	var sent_before := gnet.sent_count
	hmain.object_manager.host_free_move = false
	gmain.object_manager.host_free_move = false
	assert_int(gnet.sent_count).override_failure_message(
		"Revoking host_free_move must put back on guest silently without sending wire frames").is_equal(sent_before)
	assert_float(gm1.global_position.distance_to(p1)).is_less(0.001)
	assert_float(gm2.global_position.distance_to(p2)).is_less(0.001)
	assert_float(absf(gm1.rotation.y)).is_less(0.001)
	assert_float(absf(gm2.rotation.y)).is_less(0.001)

	skey.pressed = false
	gmain.call("_unhandled_key_input", skey)
	assert_float(gm1.global_position.distance_to(p1)).is_less(0.001)
	assert_float(gm2.global_position.distance_to(p2)).is_less(0.001)
	assert_float(hmain.object_manager.rest_of(hm2).distance_to(p2)).is_less(0.001)
