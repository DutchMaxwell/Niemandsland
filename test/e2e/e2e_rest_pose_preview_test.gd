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


func _is_previewed(om: Node, piece: Node3D) -> bool:
	var live_pos := piece.global_position
	var live_rot := piece.rotation.y
	var rest: Array = om.read_at_rest(func() -> Array: return [piece.global_position, piece.rotation.y])
	return (rest[0] as Vector3).distance_to(live_pos) > 0.0005 or absf(angle_difference(float(rest[1]), live_rot)) > 0.0005


func _wait_until(runner: GdUnitSceneRunner, done: Callable, max_frames: int = 120) -> void:
	for _i in range(max_frames):
		if done.call():
			return
		await runner.simulate_frames(1, 16)


## 1. read_at_rest reads both resting position and resting facing for remotely previewed pieces,
##    then restores the live display pose.
func test_enter_rest_reads_local_and_remote_position_and_angle() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gnet: WiredNet = room["gnet"]
	var remote_pos := Vector3(0.20, 0.0, 0.10)
	var nid_remote := _next_net_id
	_next_net_id += 1
	var rtray := _spawn_regiment(hmain, 2, "RemoteBlock", remote_pos, nid_remote)
	var gmain: Node = room["gmain"]
	_spawn_regiment(gmain, 2, "RemoteBlock", remote_pos, nid_remote)

	gnet.broadcast_move_preview_batch([nid_remote, remote_pos.x + 0.12, 0.0, remote_pos.z + 0.06])
	rtray.rotation.y = -0.9

	var seen_at_rest: Array = hmain.object_manager.read_at_rest(func() -> Array: return [rtray.global_position, rtray.rotation.y])
	assert_float((seen_at_rest[0] as Vector3).distance_to(remote_pos)).is_less(0.001)
	assert_float(absf(float(seen_at_rest[1]))).is_less(0.001)
	assert_float(rtray.global_position.distance_to(remote_pos + Vector3(0.12, 0.0, 0.06))).is_less(0.001)
	assert_float(absf(angle_difference(rtray.rotation.y, -0.9))).is_less(0.001)
	hmain.object_manager.restore_remote_previews(42)


## 2. Turning before moving notes centre AND facing at the first sign of the foreign hand, so
##    a later position preview, releasing R mid-drag, and link loss all restore the original pose.
func test_turn_before_move_notes_original_facing_and_restores_on_link_loss() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var block_pos := Vector3(0.0, 0.0, 0.20)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "TurnFirstBlock", block_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "TurnFirstBlock", block_pos, tray_nid)

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(block_pos + Vector3(0.25, 0.0, 0.0)))
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return absf(htray.rotation.y) > 0.5)

	assert_float(absf(htray.rotation.y)).override_failure_message(
		"Host must already show guest's held rotation before any position preview").is_greater(0.5)
	assert_bool(_is_previewed(hmain.object_manager, htray)).override_failure_message(
		"Host must note the remote preview on the very first turn frame").is_true()
	var rest_rot: float = float(hmain.object_manager.read_at_rest(func() -> float: return htray.rotation.y))
	assert_float(absf(rest_rot)).override_failure_message(
		"read_at_rest must see original facing after turn-first preview").is_less(0.001)

	# Releasing R while still dragging must keep the preview note alive until the drag finishes.
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_true()

	# A later position preview must not overwrite the saved original facing; link loss restores both.
	gnet.broadcast_move_preview_batch([tray_nid, block_pos.x + 0.05, 0.0, block_pos.z])
	hmain.object_manager.restore_remote_previews(42)
	assert_float(htray.global_position.distance_to(block_pos)).is_less(0.001)
	assert_float(absf(htray.rotation.y)).override_failure_message(
		"Link loss after turn-before-move must restore original facing").is_less(0.001)
	gmain.object_manager.call("_cancel_drag")


## 3. Standalone hold-R turn without dragging: preview clears on R release and restores on link loss.
func test_standalone_turn_preview_clears_on_release_and_restores_on_link_loss() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var block_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "StandaloneTurn", block_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "StandaloneTurn", block_pos, tray_nid)
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gtray])

	# (a) Hold R -> preview noted -> release R -> accepted turn clears preview and keeps new angle.
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(block_pos + Vector3(0.25, 0.0, 0.0)))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return _is_previewed(hmain.object_manager, htray))
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_true()
	var turned_yaw: float = gtray.rotation.y
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	assert_bool(_is_previewed(hmain.object_manager, htray)).override_failure_message(
		"Releasing standalone R must clear the guest's preview note").is_false()
	assert_float(absf(angle_difference(htray.rotation.y, turned_yaw))).is_less(0.001)

	# (b) Hold R again toward a second angle -> lose link before releasing R -> restores turned_yaw.
	var cam2 := Camera3D.new()
	cam2.fov = 30.0
	gmain.add_child(cam2)
	cam2.global_position = Vector3(4.0, 3.0, 4.0)
	cam2.look_at(Vector3(4.0, 0.0, 3.5), Vector3.UP)
	cam2.make_current()
	await grun.simulate_frames(1)
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return _is_previewed(hmain.object_manager, htray))
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_true()
	hmain.object_manager.restore_remote_previews(42)
	assert_float(absf(angle_difference(htray.rotation.y, turned_yaw))).override_failure_message(
		"Link loss mid standalone turn must restore the previously accepted angle").is_less(0.001)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	gcam.make_current()
	cam2.free()


## 4. Local accepted moves and turns rewrite the resting pose cleanly so a partner's later
##    disconnect never rolls back the accepted facing or adopts the partner's preview centre.
func test_host_accepted_move_and_turn_survives_guest_disconnect() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var half_z := float(hmain.table.table_size.y) * 0.3048 * 0.5
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "SharedBlock", orig_pos, tray_nid)
	_spawn_regiment(gmain, 2, "SharedBlock", orig_pos, tray_nid)

	# (a) Guest holds preview; host moves and turns and commits both; guest leaves.
	gnet.broadcast_move_preview_batch([tray_nid, 0.08, 0.0, 0.15])
	var host_pos := Vector3(-0.12, 0.0, 0.10)
	var host_rot := 0.9
	htray.global_position = host_pos
	hnet.broadcast_move_batch([tray_nid, host_pos.x, host_pos.y, host_pos.z])
	htray.rotation.y = host_rot
	hnet.broadcast_rotation_batch([tray_nid, host_rot])
	hmain.object_manager.restore_remote_previews(42)
	assert_float(htray.global_position.distance_to(host_pos)).is_less(0.001)
	assert_float(absf(angle_difference(htray.rotation.y, host_rot))).override_failure_message(
		"Host accepted facing must survive guest disconnect").is_less(0.001)

	# (b) Guest holds a real turn preview; host sends a place-only move without turning; guest leaves.
	#     Place-only move must NOT confirm the guest's preview angle.
	var grun: GdUnitSceneRunner = room["grun"]
	var gtray: RegimentTray = gmain.object_manager.find_by_network_id(tray_nid)
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gtray])
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(angle_difference(htray.rotation.y, host_rot)) > 0.4)
	assert_float(absf(angle_difference(htray.rotation.y, host_rot))).is_greater(0.4)
	var host_pos_2 := Vector3(-0.05, 0.0, 0.12)
	htray.global_position = host_pos_2
	hnet.broadcast_move_batch([tray_nid, host_pos_2.x, host_pos_2.y, host_pos_2.z])
	hmain.object_manager.restore_remote_previews(42)
	assert_float(htray.global_position.distance_to(host_pos_2)).is_less(0.001)
	assert_float(absf(angle_difference(htray.rotation.y, host_rot))).override_failure_message(
		"Place-only move must preserve resting facing and never confirm guest's preview angle").is_less(0.001)
	gnet.connected = false
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)
	gnet.connected = true

	# (c) Guest hovers off-table; host only turns in place; guest leaves.
	gnet.broadcast_move_preview_batch([tray_nid, 0.0, 0.0, half_z + 0.20])
	var host_rot_3 := 0.4
	htray.rotation.y = host_rot_3
	hnet.broadcast_rotation_batch([tray_nid, host_rot_3])
	hmain.object_manager.restore_remote_previews(42)
	assert_float(htray.global_position.distance_to(host_pos_2)).override_failure_message(
		"Host turn alone must not commit guest's off-table preview centre").is_less(0.001)
	assert_float(absf(angle_difference(htray.rotation.y, host_rot_3))).override_failure_message(
		"Host turn alone must keep accepted facing on guest disconnect").is_less(0.001)


## 5. Wire compatibility: a 1-argument rotate_objects_batch_networked (without the preview flag)
##    is read as an accepted turn, never creating a lingering preview entry.
func test_legacy_one_arg_rotation_frame_is_treated_as_accepted() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "LegacyTurn", orig_pos, tray_nid)
	_spawn_regiment(gmain, 2, "LegacyTurn", orig_pos, tray_nid)

	# (a) Plain 1-arg turn frame creates no preview entry.
	hnet._remote_sender = 42
	hnet.rotate_objects_batch_networked([tray_nid, 0.65])
	hnet._remote_sender = 0
	assert_float(absf(angle_difference(htray.rotation.y, 0.65))).is_less(0.001)
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_false()
	hmain.object_manager.restore_remote_previews(42)
	assert_float(absf(angle_difference(htray.rotation.y, 0.65))).is_less(0.001)

	# (b) 1-arg turn frame from the peer holding a preview clears that peer's preview entry.
	gnet.broadcast_move_preview_batch([tray_nid, 0.05, 0.0, 0.15])
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_true()
	hnet._remote_sender = 42
	hnet.rotate_objects_batch_networked([tray_nid, 1.05])
	hnet._remote_sender = 0
	assert_float(absf(angle_difference(htray.rotation.y, 1.05))).is_less(0.001)
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_false()


## 6. Shift+R while dragging sends a preview angle (never an accepted turn), so disconnecting
##    after the group broadcast restores both the original resting centre and original facing.
func test_shift_r_during_drag_keeps_preview_until_release_and_restores_on_disconnect() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "ShiftRBlock", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "ShiftRBlock", orig_pos, tray_nid)

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	var moved_pos := orig_pos + Vector3(0.14, 0.0, -0.06)
	gtray.global_position = moved_pos
	gnet.broadcast_move_preview_batch([tray_nid, moved_pos.x, moved_pos.y, moved_pos.z])
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_true()

	# Hold Shift+R and aim sideways until the 100 ms group broadcast fires.
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(moved_pos + Vector3(0.25, 0.0, 0.0)))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.shift_pressed = true
	key.pressed = true
	gmain.call("_unhandled_key_input", key)
	gmain.call("_process", 0.12)
	await grun.simulate_frames(2)

	assert_float(absf(htray.rotation.y)).override_failure_message(
		"Host must show the live Shift+R rotation during the drag").is_greater(0.5)
	assert_bool(_is_previewed(hmain.object_manager, htray)).override_failure_message(
		"Shift+R group broadcast during a drag must not commit and erase the preview note").is_true()

	# Guest loses the link before releasing Shift+R or the drag.
	hnet.call("_on_peer_disconnected", 42)
	assert_float(htray.global_position.distance_to(orig_pos)).override_failure_message(
		"Disconnect after Shift+R mid-drag must restore original centre").is_less(0.001)
	assert_float(absf(htray.rotation.y)).override_failure_message(
		"Disconnect after Shift+R mid-drag must restore original facing").is_less(0.001)
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_false()
	key.pressed = false
	gmain.call("_unhandled_key_input", key)
	gmain.object_manager.call("_cancel_drag")


## 7. A queued rotation preview waiting behind a table/army build is dropped when its sender
##    leaves, and a preview note is never written for a peer who is not connected.
func test_queued_turn_preview_dropped_on_disconnect_and_absent_peer_never_noted() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "QueuedTurnBlock", orig_pos, tray_nid)
	_spawn_regiment(gmain, 2, "QueuedTurnBlock", orig_pos, tray_nid)

	# Hold frames behind an incoming army build for peer 42, queue a turn preview, then disconnect 42.
	hnet.armies_on_their_way[2] = 42
	var frame: PackedByteArray = MPCommand.encode(
		"rpc", 1, {"m": "rotate_objects_batch_networked", "a": [[tray_nid, 1.1], true]}, hnet.table_number.wire()
	)
	hnet.call("_on_raw_command", 42, frame)
	assert_float(absf(htray.rotation.y)).override_failure_message(
		"Fixture: turn preview must wait behind the army build").is_less(0.001)

	hnet.call("_on_peer_disconnected", 42)
	hnet.army_is_over(2, true)
	hnet.call("_hand_out_held")
	assert_float(absf(htray.rotation.y)).override_failure_message(
		"Queued turn preview from a departed peer must be dropped and never applied").is_less(0.001)
	htray.rotation.y = 0.3
	hmain.object_manager.restore_remote_previews(42)
	assert_float(absf(angle_difference(htray.rotation.y, 0.3))).override_failure_message(
		"Departed peer must not be registered as holding a piece after build completes").is_less(0.001)
	htray.rotation.y = 0.0

	# A stray preview arriving after disconnect or direct note_move_preview for an absent peer is ignored.
	hnet._remote_sender = 42
	hnet.rotate_objects_batch_networked([tray_nid, 0.9], true)
	hnet.move_objects_batch_networked([tray_nid, 0.25, 0.0, 0.25], true)
	hnet._remote_sender = 0
	hmain.object_manager.note_move_preview(tray_nid, htray, 42)
	assert_float(htray.global_position.distance_to(orig_pos)).is_less(0.001)
	assert_float(absf(htray.rotation.y)).is_less(0.001)
	htray.rotation.y = 0.3
	hmain.object_manager.restore_remote_previews(42)
	assert_float(absf(angle_difference(htray.rotation.y, 0.3))).override_failure_message(
		"A preview note must never be written for a peer who is not connected").is_less(0.001)


## 8. Locking a loose model while R is held stops preview renewals so the remote preview lease
##    expires after 3 s and restores the resting facing without leaving the host waiting.
func test_lock_while_r_held_expires_remote_preview_after_lease() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var spot := Vector3(0.0, 0.0, 0.15)
	var nid := _next_net_id
	_next_net_id += 1
	var hgu := E2EBoot.make_unit(hmain, 2, "LooseLock", [spot])
	var ggu := E2EBoot.make_unit(gmain, 2, "LooseLock", [spot])
	var hnode: Node3D = (hgu.models[0] as ModelInstance).node
	var gnode: Node3D = (ggu.models[0] as ModelInstance).node
	hnode.set_meta("network_id", nid)
	gnode.set_meta("network_id", nid)
	if hnode.get_parent() != hmain.object_manager:
		hnode.reparent(hmain.object_manager)
	if gnode.get_parent() != gmain.object_manager:
		gnode.reparent(gmain.object_manager)
	hnode.global_position = spot
	gnode.global_position = spot
	hnode.rotation.y = 0.0
	gnode.rotation.y = 0.0

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(spot + Vector3(0.25, 0.0, 0.0)))
	gmain.object_manager.select_objects([gnode])
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return _is_previewed(hmain.object_manager, hnode))
	assert_bool(_is_previewed(hmain.object_manager, hnode)).is_true()

	# Lock & deselect while R is still held, then release R (no accepted turn goes out).
	gmain.object_manager.set_object_locked(gnode, true)
	gmain.object_manager.deselect_object(gnode)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	for _i in range(7):
		hmain.object_manager.call("_process", 0.5)
	assert_float(absf(gnode.rotation.y)).override_failure_message(
		"Locking during R must put the piece back to its resting angle on the guest table too").is_less(0.001)
	assert_float(absf(hnode.rotation.y)).override_failure_message(
		"Lease expiry after lock-while-turning must restore original facing").is_less(0.001)
	assert_bool(_is_previewed(hmain.object_manager, hnode)).override_failure_message(
		"Lease expiry after lock-while-turning must clear the waiting peer").is_false()

	# (b) Shift+R on two loose models + press L -> both models return to original pos & rot on BOTH tables.
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.10, 0.0, 0.15)
	var nid1 := _next_net_id
	var nid2 := _next_net_id + 1
	_next_net_id += 2
	var hgu2 := E2EBoot.make_unit(hmain, 2, "ShiftLockPair", [p1, p2])
	var ggu2 := E2EBoot.make_unit(gmain, 2, "ShiftLockPair", [p1, p2])
	var hm1: Node3D = (hgu2.models[0] as ModelInstance).node
	var hm2: Node3D = (hgu2.models[1] as ModelInstance).node
	var gm1: Node3D = (ggu2.models[0] as ModelInstance).node
	var gm2: Node3D = (ggu2.models[1] as ModelInstance).node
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
	gmain.object_manager.set_object_locked(gm1, true)
	skey.pressed = false
	gmain.call("_unhandled_key_input", skey)
	for _i in range(7):
		hmain.object_manager.call("_process", 0.5)
	assert_float(gm2.global_position.distance_to(p2)).override_failure_message(
		"Locking during Shift+R must put the second model back to its resting place on guest").is_less(0.001)
	assert_float(hm2.global_position.distance_to(p2)).is_less(0.001)
	assert_float(absf(gm1.rotation.y)).is_less(0.001)
	assert_float(absf(hm1.rotation.y)).is_less(0.001)


## 9. Rejoining under a new peer id before the old peer disconnects: the old peer's abandoned
##    preview expires after 3 s and restores the resting pose.
func test_rejoin_under_new_peer_before_old_disconnect_expires_old_preview() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "RejoinTurn", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "RejoinTurn", orig_pos, tray_nid)

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(orig_pos + Vector3(0.25, 0.0, 0.0)))
	gmain.object_manager.select_objects([gtray])
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return _is_previewed(hmain.object_manager, htray))
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_true()

	# Seat 2 is rebound to peer 99 before peer 42's disconnect arrives.
	hnet.connected_peers.erase(42)
	hnet.connected_peers.append(99)
	hnet.peer_to_slot.erase(42)
	hnet.peer_to_slot[99] = 2
	hnet.slot_to_peer[2] = 99
	for _i in range(7):
		hmain.object_manager.call("_process", 0.5)
	assert_float(absf(htray.rotation.y)).override_failure_message(
		"Abandoned preview from superseded peer must restore resting angle after lease").is_less(0.001)
	assert_bool(_is_previewed(hmain.object_manager, htray)).override_failure_message(
		"Abandoned preview from superseded peer must clear after lease").is_false()
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)


## 10. A piece held completely still for 10 seconds renews its preview every second and must NOT
##     snap back to rest.
func test_piece_held_completely_still_for_ten_seconds_stays_held() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "StillHoldBlock", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "StillHoldBlock", orig_pos, tray_nid)

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	var held_pos := orig_pos + Vector3(0.12, 0.0, -0.05)
	gtray.global_position = held_pos
	gtray.rotation.y = 0.8
	gnet.broadcast_move_preview_batch([tray_nid, held_pos.x, held_pos.y, held_pos.z])
	gnet.broadcast_rotation_batch([tray_nid, 0.8])
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_true()

	# Hold completely still for 10 full seconds (no mouse motion, only 1 s keepalives).
	for _i in range(20):
		gmain.object_manager.call("_process", 0.5)
		hmain.object_manager.call("_process", 0.5)
	assert_float(htray.global_position.distance_to(held_pos)).override_failure_message(
		"Piece held still for 10 s must stay at its held position").is_less(0.001)
	assert_float(absf(angle_difference(htray.rotation.y, 0.8))).override_failure_message(
		"Piece held still for 10 s must stay at its held facing").is_less(0.001)
	assert_bool(_is_previewed(hmain.object_manager, htray)).override_failure_message(
		"Piece held still for 10 s must remain noted as held").is_true()
	gmain.object_manager.call("_cancel_drag")


## 11. A guest behind a 5-second table build: an old abandoned preview is dropped when the build
##     finishes, while a live hold renewed every second survives the 5-second build.
func test_guest_behind_five_second_table_build_drops_stale_and_keeps_live_hold() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	gnet.via_raw = true
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "BuildHoldBlock", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "BuildHoldBlock", orig_pos, tray_nid)

	# (a) Guest sends one preview then stops while host builds for 5 s -> stale preview is dropped.
	hnet.armies_on_their_way[2] = 42
	var stale_frame: PackedByteArray = MPCommand.encode(
		"rpc", 1, {"m": "rotate_objects_batch_networked", "a": [[tray_nid, 1.0], true]}, hnet.table_number.wire()
	)
	hnet.call("_on_raw_command", 42, stale_frame)
	for _i in range(10):
		hmain.object_manager.call("_process", 0.5)
	hnet.army_is_over(2, true)
	hnet.call("_hand_out_held")
	assert_float(absf(htray.rotation.y)).override_failure_message(
		"5-second-old queued preview with no renewals must be dropped when the build finishes").is_less(0.001)
	htray.rotation.y = 0.3
	hmain.object_manager.restore_remote_previews(42)
	assert_float(absf(angle_difference(htray.rotation.y, 0.3))).is_less(0.001)
	htray.rotation.y = 0.0

	# (b) Guest holds the piece continuously across a 5 s build -> fresh 1 s keepalives survive.
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	var held_pos := orig_pos + Vector3(-0.10, 0.0, 0.05)
	gtray.global_position = held_pos
	gtray.rotation.y = 0.7
	hnet.armies_on_their_way[2] = 42
	for _i in range(10):
		gmain.object_manager.call("_process", 0.5)
		hmain.object_manager.call("_process", 0.5)
	hnet.army_is_over(2, true)
	hnet.call("_hand_out_held")
	assert_float(htray.global_position.distance_to(held_pos)).override_failure_message(
		"Live hold renewed every second during a 5 s build must appear when build ends").is_less(0.001)
	assert_float(absf(angle_difference(htray.rotation.y, 0.7))).override_failure_message(
		"Live held angle renewed during a 5 s build must appear when build ends").is_less(0.001)
	assert_bool(_is_previewed(hmain.object_manager, htray)).is_true()
	gmain.object_manager.call("_cancel_drag")


## 12. A regiment dragged, turned with R, released R, and landed behind a 5-second army build
##     keeps both its accepted centre AND its accepted facing once the build finishes.
func test_completed_regiment_drop_with_turn_behind_five_second_build_keeps_facing() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	gnet.via_raw = true
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "DropBehindBuild", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "DropBehindBuild", orig_pos, tray_nid)

	hnet.armies_on_their_way[2] = 42
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(orig_pos + Vector3(0.25, 0.0, 0.0)))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return absf(gtray.rotation.y) > 0.5)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	var land_pos := orig_pos + Vector3(-0.12, 0.0, 0.06)
	gtray.global_position = land_pos
	gmain.object_manager.call("_stop_dragging")
	var expected_rot: float = gtray.rotation.y
	assert_float(absf(expected_rot)).is_greater(0.5)

	# More than 3 seconds of the build remain after the drop -> queued preview turns age out.
	for _i in range(8):
		hmain.object_manager.call("_process", 0.5)
	hnet.army_is_over(2, true)
	hnet.call("_hand_out_held")
	assert_float(htray.global_position.distance_to(Vector3(land_pos.x, 0.0, land_pos.z))).override_failure_message(
		"Host must land the regiment at its accepted centre after the build").is_less(0.005)
	assert_float(absf(angle_difference(htray.rotation.y, expected_rot))).override_failure_message(
		"Host must keep the regiment's accepted facing even when queued preview turns aged out").is_less(0.001)


## 13. Dropping EVERY preview message on the wire: both tables still match after a drop with a
##     turn (moved and click-in-place), a turn alone, and Shift+R on two loose models.
func test_dropping_every_preview_still_lands_identical_tables() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	gnet.drop_previews = true
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "NoPreviewBlock", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "NoPreviewBlock", orig_pos, tray_nid)
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	# (a) Drop with a turn (moved).
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(orig_pos + Vector3(0.25, 0.0, 0.0)))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return absf(gtray.rotation.y) > 0.5)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	var land_pos := orig_pos + Vector3(0.12, 0.0, -0.05)
	gtray.global_position = land_pos
	gmain.object_manager.call("_stop_dragging")
	assert_float(htray.global_position.distance_to(Vector3(land_pos.x, 0.0, land_pos.z))).is_less(0.005)
	assert_float(absf(angle_difference(htray.rotation.y, gtray.rotation.y))).override_failure_message(
		"Drop with turn must match facing on both tables even when all previews were dropped").is_less(0.001)
	assert_float(absf(htray.rotation.y)).is_greater(0.5)

	# (b) Click-drag with a turn in place (unmoved drop).
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	var prev_rot := gtray.rotation.y
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(land_pos + Vector3(0.0, 0.0, -0.25)))
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return absf(angle_difference(gtray.rotation.y, prev_rot)) > 0.3)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	gmain.object_manager.call("_stop_dragging")
	assert_float(absf(angle_difference(htray.rotation.y, gtray.rotation.y))).override_failure_message(
		"Click-turn drop must match facing on both tables even when all previews were dropped").is_less(0.001)

	# (c) Turn alone (R without drag) on a loose model.
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.10, 0.0, 0.15)
	var nid1 := _next_net_id
	var nid2 := _next_net_id + 1
	_next_net_id += 2
	var hgu := E2EBoot.make_unit(hmain, 2, "NoPreviewLoose", [p1, p2])
	var ggu := E2EBoot.make_unit(gmain, 2, "NoPreviewLoose", [p1, p2])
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
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(p1 + Vector3(0.25, 0.0, 0.0)))
	gmain.object_manager.select_objects([gm1])
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return absf(gm1.rotation.y) > 0.5)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	assert_float(absf(angle_difference(hm1.rotation.y, gm1.rotation.y))).override_failure_message(
		"Turn alone must match facing on both tables even when all previews were dropped").is_less(0.001)
	assert_float(absf(hm1.rotation.y)).is_greater(0.5)

	# (d) Shift+R on two loose models.
	gmain.object_manager.select_objects([gm1, gm2])
	var skey := InputEventKey.new()
	skey.physical_keycode = KEY_R
	skey.keycode = KEY_R
	skey.shift_pressed = true
	skey.pressed = true
	gmain.call("_unhandled_key_input", skey)
	gmain.call("_process", 0.15)
	skey.pressed = false
	gmain.call("_unhandled_key_input", skey)
	assert_float(hm2.global_position.distance_to(gm2.global_position)).override_failure_message(
		"Shift+R on two models must match moved position even when all previews were dropped").is_less(0.001)
	assert_float(absf(angle_difference(hm1.rotation.y, gm1.rotation.y))).is_less(0.001)
	assert_float(absf(angle_difference(hm2.rotation.y, gm2.rotation.y))).is_less(0.001)


## 14. Revoking host_free_move mid Shift+R puts the guest's held figures back immediately with
##     zero messages sent, and the host's preview lease expires after 3 s to restore both too.
func test_revoking_free_move_during_shift_r_puts_back_guest_and_expires_host_lease() -> void:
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
	assert_bool(_is_previewed(hmain.object_manager, hm2)).is_true()

	# Host revokes free move: guest puts back silently (0 wire messages) and host restores after 3 s.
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
	for _i in range(7):
		hmain.object_manager.call("_process", 0.5)
	assert_float(hm1.global_position.distance_to(p1)).override_failure_message(
		"Host lease expiry after revoking host_free_move must restore first figure").is_less(0.001)
	assert_float(hm2.global_position.distance_to(p2)).override_failure_message(
		"Host lease expiry after revoking host_free_move must restore second figure").is_less(0.001)
	assert_float(absf(hm1.rotation.y)).is_less(0.001)
	assert_float(absf(hm2.rotation.y)).is_less(0.001)
	assert_bool(_is_previewed(hmain.object_manager, hm2)).is_false()


## 15. A place-only row arrangement by host while guest holds R on a host model must NEVER confirm
##     the guest's preview angle on either the host or a third watcher table when guest disconnects.
func test_row_arrange_never_confirms_guest_preview_angle_on_host_or_watcher() -> void:
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var wmain: Node = room["wmain"]
	var hnet: WiredNet = room["hnet"]
	var wnet: WiredNet = room["wnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	hmain.object_manager.host_free_move = true
	gmain.object_manager.host_free_move = true
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.08, 0.0, 0.25)
	var nid1 := _next_net_id
	var nid2 := _next_net_id + 1
	_next_net_id += 2
	var hgu := E2EBoot.make_unit(hmain, 1, "RowPreviewUnit", [p1, p2])
	var ggu := E2EBoot.make_unit(gmain, 1, "RowPreviewUnit", [p1, p2])
	var wgu := E2EBoot.make_unit(wmain, 1, "RowPreviewUnit", [p1, p2])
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

	# Guest holds R on hm1 until both host and watcher see the live preview angle.
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gm1])
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(hm1.rotation.y) > 0.4 and absf(wm1.rotation.y) > 0.4)
	assert_float(absf(hm1.rotation.y)).is_greater(0.4)
	assert_float(absf(wm1.rotation.y)).is_greater(0.4)

	# Host arranges [hm1, hm2] in 1 row (centres only), then guest link drops without releasing R.
	hmain.object_manager.select_objects([hm1, hm2])
	hmain.object_manager.arrange_selected_in_rows(1)
	var arranged_p1 := hm1.global_position
	var gnet: WiredNet = room["gnet"]
	gnet.connected = false
	hnet.call("_on_peer_disconnected", 42)
	wnet.call("_on_peer_disconnected", 42)
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)

	assert_float(hm1.global_position.distance_to(arranged_p1)).is_less(0.001)
	assert_float(wm1.global_position.distance_to(arranged_p1)).is_less(0.001)
	assert_float(absf(hm1.rotation.y)).override_failure_message(
		"Host must restore resting facing 0.0 after row arrange and guest disconnect").is_less(0.001)
	assert_float(absf(wm1.rotation.y)).override_failure_message(
		"Watcher must restore resting facing 0.0 after row arrange and guest disconnect").is_less(0.001)


## 16. Arranging rows (key 2) while holding plain R ends the held turn first so the arranged row
##     goes out as accepted; pressing L before releasing R keeps both tables on the arranged row.
func test_row_arrange_while_r_held_ends_turn_so_lock_keeps_both_tables_aligned() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.10, 0.0, 0.15)
	var nid1 := _next_net_id
	var nid2 := _next_net_id + 1
	_next_net_id += 2
	var hgu := E2EBoot.make_unit(hmain, 2, "ArrangeWhileR", [p1, p2])
	var ggu := E2EBoot.make_unit(gmain, 2, "ArrangeWhileR", [p1, p2])
	var hm1: Node3D = (hgu.models[0] as ModelInstance).node
	var hm2: Node3D = (hgu.models[1] as ModelInstance).node
	var gm1: Node3D = (ggu.models[0] as ModelInstance).node
	var gm2: Node3D = (ggu.models[1] as ModelInstance).node
	for entry in [[hm1, nid1, hmain, p1], [hm2, nid2, hmain, p2], [gm1, nid1, gmain, p1], [gm2, nid2, gmain, p2]]:
		var nd: Node3D = entry[0]
		nd.set_meta("network_id", int(entry[1]))
		if nd.get_parent() != entry[2].object_manager:
			nd.reparent(entry[2].object_manager)
		nd.global_position = entry[3]
		nd.rotation.y = 0.0

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gm1, gm2])
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(gm1.rotation.y) > 0.4)
	assert_float(absf(gm1.rotation.y)).is_greater(0.4)

	# Press 2 while R is still held -> ends turn first, arranges in 2 rows as accepted places.
	var k2 := InputEventKey.new()
	k2.physical_keycode = KEY_2
	k2.keycode = KEY_2
	k2.pressed = true
	gmain.call("_unhandled_key_input", k2)
	var row_p1 := gm1.global_position
	var row_p2 := gm2.global_position
	assert_float(hm1.global_position.distance_to(row_p1)).is_less(0.001)
	assert_float(hm2.global_position.distance_to(row_p2)).is_less(0.001)

	# Press L before releasing R -> both tables must stay at the arranged row (no local snapback).
	var lkey := InputEventKey.new()
	lkey.physical_keycode = KEY_L
	lkey.keycode = KEY_L
	lkey.pressed = true
	gmain.call("_unhandled_key_input", lkey)
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)
	assert_float(gm1.global_position.distance_to(row_p1)).override_failure_message(
		"Guest must keep arranged row position after L while R was held").is_less(0.001)
	assert_float(gm2.global_position.distance_to(row_p2)).is_less(0.001)
	assert_float(hm1.global_position.distance_to(row_p1)).is_less(0.001)
	assert_float(hm2.global_position.distance_to(row_p2)).is_less(0.001)


## 17. Two hands on one block: guest aims with R, host starts R while seeing that preview angle,
##     guest loses link, host presses L still holding R -> host restores resting angle 0.0.
func test_two_hands_on_one_block_host_lock_restores_resting_facing_not_guest_preview() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	hmain.object_manager.host_free_move = true
	gmain.object_manager.host_free_move = true
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 1, "TwoHandsBlock", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 1, "TwoHandsBlock", orig_pos, tray_nid)

	# Guest aims with R until host sees the preview angle.
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gtray])
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(htray.rotation.y) > 0.5)
	assert_float(absf(htray.rotation.y)).is_greater(0.5)

	# Host starts R while seeing guest's preview angle, then guest disconnects, then host presses L.
	hmain.object_manager.select_objects([htray])
	hmain.object_manager.call("_unhandled_input", rkey)
	hnet.call("_on_peer_disconnected", 42)
	var lkey := InputEventKey.new()
	lkey.physical_keycode = KEY_L
	lkey.keycode = KEY_L
	lkey.pressed = true
	hmain.call("_unhandled_key_input", lkey)
	rkey.pressed = false
	hmain.object_manager.call("_unhandled_input", rkey)
	gmain.object_manager.call("_unhandled_input", rkey)

	assert_float(absf(htray.rotation.y)).override_failure_message(
		"Host locking after guest disconnect must restore original resting facing 0.0, not vanished guest preview").is_less(0.001)


## 18. Ordinary drop guard + undo while aiming with R: an ordinary drag-with-turn drop lands both
##     place and facing on both tables; pressing Ctrl+Z while holding R commits/undoes cleanly so
##     disconnecting before releasing R never adopts the pre-undo preview angle on host.
func test_ordinary_drop_and_undo_while_aiming_keep_host_and_guest_agreed() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var pos_a := Vector3(-0.18, 0.0, 0.14)
	var pos_b := pos_a + Vector3(0.22, 0.0, -0.04)
	var nid := _next_net_id
	_next_net_id += 1
	var hgu := E2EBoot.make_unit(hmain, 2, "UndoAimUnit", [pos_a])
	var ggu := E2EBoot.make_unit(gmain, 2, "UndoAimUnit", [pos_a])
	var hm1: Node3D = (hgu.models[0] as ModelInstance).node
	var gm1: Node3D = (ggu.models[0] as ModelInstance).node
	for entry in [[hm1, hmain], [gm1, gmain]]:
		var nd: Node3D = entry[0]
		nd.set_meta("network_id", nid)
		if nd.get_parent() != entry[1].object_manager:
			nd.reparent(entry[1].object_manager)
		nd.global_position = pos_a
		nd.rotation.y = 0.0

	# Ordinary drag from A to B lands both place and facing on both tables.
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gm1])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(pos_a))
	gmain.object_manager.call("_update_drag", gcam.unproject_position(pos_b))
	gmain.object_manager.call("_stop_dragging")
	var landed_rot := gm1.rotation.y
	assert_float(hm1.global_position.distance_to(pos_b)).is_less(0.005)
	assert_float(absf(angle_difference(hm1.rotation.y, landed_rot))).is_less(0.001)

	# Hold R at B until host sees a different angle, then Ctrl+Z twice (turn then move) and disconnect.
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(angle_difference(hm1.rotation.y, landed_rot)) > 0.4)
	var aimed_rot := hm1.rotation.y
	assert_float(absf(angle_difference(aimed_rot, landed_rot))).is_greater(0.4)

	var zkey := InputEventKey.new()
	zkey.physical_keycode = KEY_Z
	zkey.keycode = KEY_Z
	zkey.ctrl_pressed = true
	zkey.pressed = true
	gmain.call("_unhandled_key_input", zkey)
	gmain.call("_unhandled_key_input", zkey)
	var gnet: WiredNet = room["gnet"]
	gnet.connected = false
	hnet.call("_on_peer_disconnected", 42)
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)

	assert_float(hm1.global_position.distance_to(pos_a)).is_less(0.005)
	assert_float(absf(angle_difference(hm1.rotation.y, landed_rot))).override_failure_message(
		"Host must keep pre-R facing at A after undo while aiming and guest disconnect").is_less(0.001)
	assert_float(absf(angle_difference(hm1.rotation.y, gm1.rotation.y))).is_less(0.001)


## 19. Revoking host_free_move while a connected guest still holds R after the host arranged the
##     row must keep the guest on the host's arranged row (matching host and watcher), never the
##     pre-arrange centre.
func test_revoking_free_move_after_host_row_arrange_keeps_guest_on_new_row() -> void:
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
	var hgu := E2EBoot.make_unit(hmain, 1, "RevokeRowUnit", [p1, p2])
	var ggu := E2EBoot.make_unit(gmain, 1, "RevokeRowUnit", [p1, p2])
	var wgu := E2EBoot.make_unit(wmain, 1, "RevokeRowUnit", [p1, p2])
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
	await _wait_until(grun, func() -> bool: return absf(hm1.rotation.y) > 0.4)
	assert_float(absf(hm1.rotation.y)).is_greater(0.4)

	# Host arranges row while guest still holds R; guest receives new centre, then free move is turned off.
	hmain.object_manager.select_objects([hm1, hm2])
	hmain.object_manager.arrange_selected_in_rows(1)
	var arranged_p1 := hm1.global_position
	assert_float(gm1.global_position.distance_to(arranged_p1)).is_less(0.001)

	hmain.object_manager.host_free_move = false
	gmain.object_manager.host_free_move = false
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)
	for _i in range(7):
		hmain.object_manager.call("_process", 0.5)
		wmain.object_manager.call("_process", 0.5)

	assert_float(gm1.global_position.distance_to(arranged_p1)).override_failure_message(
		"Connected guest must stay on the host's arranged row when free move is revoked mid-R").is_less(0.001)
	assert_float(hm1.global_position.distance_to(arranged_p1)).is_less(0.001)
	assert_float(wm1.global_position.distance_to(arranged_p1)).is_less(0.001)
	assert_float(absf(gm1.rotation.y)).is_less(0.001)
	assert_float(absf(hm1.rotation.y)).is_less(0.001)
	assert_float(absf(wm1.rotation.y)).is_less(0.001)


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
	await _wait_until(grun, func() -> bool: return absf(gm1.rotation.y) > 0.2 and absf(hm1.rotation.y) > 0.2)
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
	await _wait_until(grun, func() -> bool: return absf(gm1.rotation.y) > 0.2 and absf(hm1.rotation.y) > 0.2)
	var first_rot := gm1.rotation.y
	assert_float(absf(first_rot)).is_greater(0.2)

	# Buffer both directions independently: host arranges to B, guest refreshes old A before hearing B.
	hnet.queue_outgoing = true
	gnet.queue_outgoing = true
	hmain.object_manager.select_objects([hm1, hm2])
	hmain.object_manager.arrange_selected_in_rows(1)
	var arranged_p1 := hm1.global_position
	assert_float(arranged_p1.distance_to(p1)).is_greater(0.01)

	gmain.object_manager.call("_process", 1.1)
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


## 23. Mirror: an accepted centre with null angle arriving from the preview owner while a turn
##     preview is shown ends the preview whole and restores the remembered rest facing.
func test_accepted_centre_with_null_angle_restores_remembered_facing_on_preview_end() -> void:
	var room := await _boot_room(false)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	hmain.object_manager.host_free_move = true
	gmain.object_manager.host_free_move = true
	var orig_pos := Vector3(-0.12, 0.0, 0.14)
	var orig_rot := 0.35
	var nid := _next_net_id
	_next_net_id += 1
	var hgu := E2EBoot.make_unit(hmain, 1, "NullAngleUnit", [orig_pos])
	var ggu := E2EBoot.make_unit(gmain, 1, "NullAngleUnit", [orig_pos])
	var hm1: Node3D = (hgu.models[0] as ModelInstance).node
	var gm1: Node3D = (ggu.models[0] as ModelInstance).node
	for entry in [[hm1, hmain], [gm1, gmain]]:
		var nd: Node3D = entry[0]
		nd.set_meta("network_id", nid)
		if nd.get_parent() != entry[1].object_manager:
			nd.reparent(entry[1].object_manager)
		nd.global_position = orig_pos
		nd.rotation.y = orig_rot

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	gmain.object_manager.select_objects([gm1])
	var rkey := InputEventKey.new()
	rkey.physical_keycode = KEY_R
	rkey.keycode = KEY_R
	rkey.pressed = true
	gmain.object_manager.call("_unhandled_input", rkey)
	await _wait_until(grun, func() -> bool: return absf(angle_difference(hm1.rotation.y, orig_rot)) > 0.2)
	assert_float(absf(angle_difference(hm1.rotation.y, orig_rot))).is_greater(0.2)

	# Owner sends an accepted centre with null angle (e.g. single move without a rotation batch).
	var new_pos := Vector3(0.22, 0.0, -0.09)
	gnet._remote_call("move_objects_batch_networked", [[nid, new_pos.x, new_pos.y, new_pos.z]], 1)

	assert_float(hm1.global_position.distance_to(new_pos)).is_less(0.001)
	assert_float(absf(angle_difference(hm1.rotation.y, orig_rot))).override_failure_message(
		"Accepted centre with null angle must restore the remembered rest facing when ending a turn preview").is_less(0.001)
	gnet.connected = false
	rkey.pressed = false
	gmain.object_manager.call("_unhandled_input", rkey)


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
