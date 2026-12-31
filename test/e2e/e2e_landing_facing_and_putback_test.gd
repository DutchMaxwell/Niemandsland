extends GdUnitTestSuite
## Accepted landings carry both centre and facing (even when every mid-gesture preview is lost),
## locking a held piece puts back what the hand holds on both tables, and an accepted landing
## stays put if locked while R is still held.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")


class WiredNet extends "res://scripts/network_manager.gd":
	var peers_by_id: Dictionary = {}
	var my_peer: int = 1
	var my_slot: int = 1
	var _remote_sender: int = 0
	var connected: bool = true
	var drop_previews: bool = false
	var sent_methods: Array[String] = []

	func is_multiplayer_active() -> bool:
		return connected

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func _get_sender() -> int:
		return _remote_sender

	func _object_manager() -> Node:
		return get_parent().get_node_or_null("ObjectManager") if get_parent() != null else null

	func _remote_call(method: String, args: Array = [], target_peer: int = 0) -> void:
		if not connected:
			return
		sent_methods.append(method)
		if drop_previews and method in ["move_objects_batch_networked", "rotate_objects_batch_networked"]:
			return
		var targets: Array = [target_peer] if target_peer > 0 else peers_by_id.keys()
		for pid in targets:
			if int(pid) == my_peer:
				continue
			var raw: Variant = peers_by_id.get(int(pid))
			if not is_instance_valid(raw) or not (raw as WiredNet).connected:
				continue
			var dst := raw as WiredNet
			var prev := dst._remote_sender
			dst._remote_sender = my_peer
			dst.callv(method, args)
			dst._remote_sender = prev

	func _remote_call_unreliable(_method: String, _args: Array = [], _target_peer: int = 0) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _next_net_id: int = 7600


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


func _boot_room() -> Dictionary:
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
	hnet.connected_peers.assign([42])
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.table_number.open_room()
	hnet.table_number.raise()
	gnet.is_host = false
	gnet.host_seat = 1
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.army_manager = gmain.opr_army_manager
	gnet.peer_to_slot = hnet.peer_to_slot.duplicate()
	gnet.slot_to_peer = hnet.slot_to_peer.duplicate()
	gnet.table_number.take_over(hnet.table_number.wire())
	var peer_map := {1: hnet, 42: gnet}
	hnet.peers_by_id = peer_map.duplicate()
	gnet.peers_by_id = peer_map.duplicate()
	await hrun.simulate_frames(4)
	for entry in [[hmain, hnet], [gmain, gnet]]:
		var m: Node = entry[0]
		var n: WiredNet = entry[1]
		var real_net: Node = m.network_manager
		m.add_child(n)
		m.network_manager = n
		m.radial_menu_controller.network_manager = n
		m.object_manager._network_manager = n
		_tables.append({"main": m, "net": n, "real_net": real_net})
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		m.opr_army_manager.model_library = null
	return {"hmain": hmain, "hnet": hnet, "gmain": gmain, "gnet": gnet, "hrun": hrun, "grun": grun}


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


func _spawn_loose_pair(hmain: Node, gmain: Node, p1: Vector3, p2: Vector3) -> Dictionary:
	var nid1 := _next_net_id
	var nid2 := _next_net_id + 1
	_next_net_id += 2
	var hgu := E2EBoot.make_unit(hmain, 2, "LoosePair", [p1, p2])
	var ggu := E2EBoot.make_unit(gmain, 2, "LoosePair", [p1, p2])
	var hm1: Node3D = (hgu.models[0] as ModelInstance).node
	var hm2: Node3D = (hgu.models[1] as ModelInstance).node
	var gm1: Node3D = (ggu.models[0] as ModelInstance).node
	var gm2: Node3D = (ggu.models[1] as ModelInstance).node
	for row in [[hm1, nid1, hmain, p1], [hm2, nid2, hmain, p2], [gm1, nid1, gmain, p1], [gm2, nid2, gmain, p2]]:
		var nd: Node3D = row[0]
		nd.set_meta("network_id", int(row[1]))
		if nd.get_parent() != row[2].object_manager:
			nd.reparent(row[2].object_manager)
		nd.global_position = row[3]
		nd.rotation.y = 0.0
	return {"hm1": hm1, "hm2": hm2, "gm1": gm1, "gm2": gm2}


func _wait_until(runner: GdUnitSceneRunner, done: Callable, max_frames: int = 120) -> void:
	for _i in range(max_frames):
		if done.call():
			return
		await runner.simulate_frames(1, 16)


## 1. Dropping every mid-gesture preview message on the wire: both tables still show the exact same
##    centre and facing after a moved drop with turn, a click-turn drop, a turn alone, and Shift+R.
func test_dropping_every_preview_still_lands_identical_tables() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var orig_pos := Vector3(0.0, 0.0, 0.15)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var htray := _spawn_regiment(hmain, 2, "DropTurnBlock", orig_pos, tray_nid)
	var gtray := _spawn_regiment(gmain, 2, "DropTurnBlock", orig_pos, tray_nid)
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	# (a) Moved drop with a turn: drop every mid-gesture frame, deliver only the final landing.
	gnet.drop_previews = true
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
	gnet.drop_previews = false
	gmain.object_manager.call("_stop_dragging")
	assert_float(htray.global_position.distance_to(Vector3(land_pos.x, 0.0, land_pos.z))).is_less(0.005)
	assert_float(absf(angle_difference(htray.rotation.y, gtray.rotation.y))).override_failure_message(
		"Moved drop with turn must carry its accepted facing even if every preview was dropped").is_less(0.001)
	assert_float(absf(htray.rotation.y)).is_greater(0.5)

	# (b) Click-drag with a turn in place (unmoved landing).
	gnet.drop_previews = true
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	var prev_rot := gtray.rotation.y
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(land_pos + Vector3(0.0, 0.0, -0.25)))
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return absf(angle_difference(gtray.rotation.y, prev_rot)) > 0.3)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	gnet.drop_previews = false
	gmain.object_manager.call("_stop_dragging")
	assert_float(absf(angle_difference(htray.rotation.y, gtray.rotation.y))).override_failure_message(
		"Click-turn landing must carry its accepted facing even if every preview was dropped").is_less(0.001)

	# (c) Turn alone (R without drag) on a loose model.
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.10, 0.0, 0.15)
	var pair := _spawn_loose_pair(hmain, gmain, p1, p2)
	var hm1: Node3D = pair["hm1"]
	var hm2: Node3D = pair["hm2"]
	var gm1: Node3D = pair["gm1"]
	var gm2: Node3D = pair["gm2"]
	gnet.drop_previews = true
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(p1 + Vector3(0.25, 0.0, 0.0)))
	gmain.object_manager.select_objects([gm1])
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return absf(gm1.rotation.y) > 0.5)
	gnet.drop_previews = false
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	assert_float(absf(angle_difference(hm1.rotation.y, gm1.rotation.y))).override_failure_message(
		"Standalone R release must carry accepted facing even if every preview was dropped").is_less(0.001)
	assert_float(absf(hm1.rotation.y)).is_greater(0.5)

	# (d) Shift+R on two loose models.
	gnet.drop_previews = true
	gmain.object_manager.select_objects([gm1, gm2])
	var skey := InputEventKey.new()
	skey.physical_keycode = KEY_R
	skey.keycode = KEY_R
	skey.shift_pressed = true
	skey.pressed = true
	gmain.call("_unhandled_key_input", skey)
	gmain.call("_process", 0.15)
	gnet.drop_previews = false
	skey.pressed = false
	gmain.call("_unhandled_key_input", skey)
	assert_float(hm2.global_position.distance_to(gm2.global_position)).override_failure_message(
		"Shift+R release must carry moved model's accepted centre even if every preview was dropped").is_less(0.001)
	assert_float(absf(angle_difference(hm1.rotation.y, gm1.rotation.y))).is_less(0.001)
	assert_float(absf(angle_difference(hm2.rotation.y, gm2.rotation.y))).is_less(0.001)


## 2. Locking a piece during plain R or Shift+R puts back every held piece to its resting centre
##    and facing on both tables without sending a turn afterward.
func test_lock_during_r_and_shift_r_puts_back_rest_pose_on_both_tables() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.10, 0.0, 0.15)
	var pair := _spawn_loose_pair(hmain, gmain, p1, p2)
	var hm1: Node3D = pair["hm1"]
	var hm2: Node3D = pair["hm2"]
	var gm1: Node3D = pair["gm1"]
	var gm2: Node3D = pair["gm2"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	# (a) Plain R on one loose model, then press L before releasing R.
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(p1 + Vector3(0.25, 0.0, 0.0)))
	gmain.object_manager.select_objects([gm1])
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool: return absf(gm1.rotation.y) > 0.5 and absf(hm1.rotation.y) > 0.5)
	assert_float(absf(gm1.rotation.y)).is_greater(0.5)
	assert_float(absf(hm1.rotation.y)).is_greater(0.5)
	gmain.object_manager.set_object_locked(gm1, true, true)
	gnet.sent_methods.clear()
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	assert_float(absf(gm1.rotation.y)).override_failure_message(
		"Locking during R must restore the model's resting facing on the local table").is_less(0.001)
	assert_float(absf(hm1.rotation.y)).override_failure_message(
		"Locking during R must restore the model's resting facing on the partner table").is_less(0.001)
	assert_bool(gnet.sent_methods.has("rotate_objects_batch_networked")).is_false()
	gmain.object_manager.set_object_locked(gm1, false, true)

	# (b) Shift+R on two loose models, then press L before releasing Shift+R.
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
	gmain.object_manager.set_object_locked(gm1, true, true)
	gnet.sent_methods.clear()
	skey.pressed = false
	gmain.call("_unhandled_key_input", skey)
	assert_float(gm2.global_position.distance_to(p2)).override_failure_message(
		"Locking during Shift+R must restore the second model's resting position locally").is_less(0.001)
	assert_float(hm2.global_position.distance_to(p2)).override_failure_message(
		"Locking during Shift+R must restore the second model's resting position on the partner table").is_less(0.001)
	assert_float(absf(gm1.rotation.y)).override_failure_message(
		"Locking during Shift+R must restore the first model's resting facing locally").is_less(0.001)
	assert_float(absf(hm1.rotation.y)).override_failure_message(
		"Locking during Shift+R must restore the first model's resting facing on the partner table").is_less(0.001)
	assert_float(absf(gm2.rotation.y)).override_failure_message(
		"Locking during Shift+R must restore the second model's resting facing locally").is_less(0.001)
	assert_float(absf(hm2.rotation.y)).override_failure_message(
		"Locking during Shift+R must restore the second model's resting facing on the partner table").is_less(0.001)
	assert_bool(gnet.sent_methods.has("rotate_objects_batch_networked")).is_false()


## 3. Drag partway, press and hold R, drag farther on clear ground, release mouse first, wait to
##    settle, press L while still holding R, then release R: both loose figures and regiment trays
##    keep their accepted ground landing and facing on both tables (with or without previews).
func test_lock_after_accepted_landing_with_r_held_keeps_landed_pose(
	as_tray: bool, drop_previews: bool,
	test_parameters := [[false, false], [true, false], [false, true], [true, true]]
) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var start_pos := Vector3(-0.12, 0.0, 0.12)
	var hpiece: Node3D
	var gpiece: Node3D
	if as_tray:
		var nid := _next_net_id
		_next_net_id += 1
		hpiece = _spawn_regiment(hmain, 2, "LandedTray", start_pos, nid)
		gpiece = _spawn_regiment(gmain, 2, "LandedTray", start_pos, nid)
	else:
		var pair := _spawn_loose_pair(hmain, gmain, start_pos, start_pos + Vector3(0.06, 0.0, 0.0))
		hpiece = pair["hm1"]
		gpiece = pair["gm1"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	gnet.drop_previews = drop_previews
	gmain.object_manager.select_objects([gpiece])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(start_pos))
	var mid_pos := start_pos + Vector3(0.08, 0.0, 0.0)
	gmain.object_manager.call("_update_drag", gcam.unproject_position(mid_pos))
	assert_float(gpiece.global_position.y).is_greater(0.01)

	# Press and hold R while lifted partway through the drag.
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(mid_pos + Vector3(0.25, 0.0, 0.0)))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await _wait_until(grun, func() -> bool:
		return absf(gpiece.rotation.y) > 0.5 and (drop_previews or absf(hpiece.rotation.y) > 0.5)
	)

	# Drag farther on clear ground, then release mouse first while R stays held.
	var end_pos := start_pos + Vector3(0.20, 0.0, -0.06)
	gmain.object_manager.call("_update_drag", gcam.unproject_position(end_pos))
	gnet.drop_previews = false
	gmain.object_manager.call("_stop_dragging")
	var landed_pos := Vector3(end_pos.x, 0.0, end_pos.z)
	var landed_rot := gpiece.rotation.y
	await get_tree().create_timer(0.28).timeout
	await grun.simulate_frames(2)

	assert_float(gpiece.global_position.distance_to(landed_pos)).is_less(0.005)
	assert_float(hpiece.global_position.distance_to(landed_pos)).is_less(0.005)

	# Press L while R is still held, then release R: the accepted landing must stay put on both tables.
	gmain.object_manager.set_object_locked(gpiece, true, true)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	await grun.simulate_frames(2)

	assert_float(absf(gpiece.global_position.y)).override_failure_message(
		"Locking after an accepted landing while R is held must not lift the piece back above the board").is_less(0.005)
	assert_float(gpiece.global_position.distance_to(landed_pos)).override_failure_message(
		"Locking after an accepted landing while R is held must keep the accepted centre locally").is_less(0.005)
	assert_float(hpiece.global_position.distance_to(landed_pos)).override_failure_message(
		"Locking after an accepted landing while R is held must keep the accepted centre on the partner table").is_less(0.005)
	assert_float(absf(angle_difference(gpiece.rotation.y, landed_rot))).override_failure_message(
		"Locking after an accepted landing while R is held must keep the accepted facing locally").is_less(0.001)
	assert_float(absf(angle_difference(hpiece.rotation.y, landed_rot))).override_failure_message(
		"Locking after an accepted landing while R is held must keep the accepted facing on the partner table").is_less(0.001)


## 4. Pressing R about 0.05 s after an accepted mouse-up (during the 0.2 s lowering) finishes the
##    landing before capturing, so locking after settle keeps ground height on both tables.
func test_r_during_lowering_then_lock_keeps_ground_height(
	as_tray: bool, test_parameters := [[false], [true]]
) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var start_pos := Vector3(-0.12, 0.0, 0.12)
	var hpiece: Node3D
	var gpiece: Node3D
	if as_tray:
		var nid := _next_net_id
		_next_net_id += 1
		hpiece = _spawn_regiment(hmain, 2, "SinkTray", start_pos, nid)
		gpiece = _spawn_regiment(gmain, 2, "SinkTray", start_pos, nid)
	else:
		var pair := _spawn_loose_pair(hmain, gmain, start_pos, start_pos + Vector3(0.06, 0.0, 0.0))
		hpiece = pair["hm1"]
		gpiece = pair["gm1"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	gmain.object_manager.select_objects([gpiece])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(start_pos))
	var end_pos := start_pos + Vector3(0.18, 0.0, -0.04)
	gmain.object_manager.call("_update_drag", gcam.unproject_position(end_pos))
	gmain.object_manager.call("_stop_dragging")
	var landed_rot := gpiece.rotation.y
	await get_tree().create_timer(0.05).timeout
	assert_float(gpiece.global_position.y).is_greater(0.005)

	# Press R during descent, hold until past the 0.2 s lowering window, then press L and release R.
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(end_pos + Vector3(0.0, 0.0, 0.25)))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await get_tree().create_timer(0.22).timeout
	await grun.simulate_frames(4)
	gmain.object_manager.set_object_locked(gpiece, true, true)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	await grun.simulate_frames(2)

	var landed_pos := Vector3(end_pos.x, 0.0, end_pos.z)
	assert_float(absf(gpiece.global_position.y)).override_failure_message(
		"Pressing R 0.05 s after drop then locking must not restore a mid-descent height locally").is_less(0.005)
	assert_float(gpiece.global_position.distance_to(landed_pos)).is_less(0.005)
	assert_float(hpiece.global_position.distance_to(landed_pos)).is_less(0.005)
	assert_float(absf(angle_difference(gpiece.rotation.y, landed_rot))).is_less(0.001)
	assert_float(absf(angle_difference(hpiece.rotation.y, landed_rot))).is_less(0.001)


## 5. Pressing Shift+R on two figures 0.05 s after drop finishes lowering before orbiting, so the
##    partner never sees a raised second figure and locking puts both back at ground level.
func test_shift_r_during_lowering_keeps_ground_height_on_partner_table() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var p1 := Vector3(-0.18, 0.0, 0.14)
	var p2 := Vector3(-0.10, 0.0, 0.14)
	var pair := _spawn_loose_pair(hmain, gmain, p1, p2)
	var hm1: Node3D = pair["hm1"]
	var hm2: Node3D = pair["hm2"]
	var gm1: Node3D = pair["gm1"]
	var gm2: Node3D = pair["gm2"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	gmain.object_manager.select_objects([gm1, gm2])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(p1))
	var delta := Vector3(0.14, 0.0, -0.04)
	gmain.object_manager.call("_update_drag", gcam.unproject_position(p1 + delta))
	gmain.object_manager.call("_stop_dragging")
	var landed_p1 := Vector3(p1.x + delta.x, 0.0, p1.z + delta.z)
	var landed_p2 := Vector3(p2.x + delta.x, 0.0, p2.z + delta.z)
	var landed_rot1 := gm1.rotation.y
	var landed_rot2 := gm2.rotation.y
	await get_tree().create_timer(0.05).timeout
	assert_float(gm2.global_position.y).is_greater(0.005)

	var skey := InputEventKey.new()
	skey.physical_keycode = KEY_R
	skey.keycode = KEY_R
	skey.shift_pressed = true
	skey.pressed = true
	gmain.call("_unhandled_key_input", skey)
	gmain.call("_process", 0.15)
	assert_float(absf(gm2.global_position.y)).override_failure_message(
		"Shift+R during lowering must settle the second figure to ground height locally").is_less(0.005)
	assert_float(absf(hm2.global_position.y)).override_failure_message(
		"Shift+R during lowering must not send a raised second figure to the partner table").is_less(0.005)
	assert_float(hm2.global_position.distance_to(landed_p2)).is_greater(0.005)

	gmain.object_manager.set_object_locked(gm1, true, true)
	skey.pressed = false
	gmain.call("_unhandled_key_input", skey)
	await grun.simulate_frames(2)
	assert_float(gm1.global_position.distance_to(landed_p1)).is_less(0.005)
	assert_float(hm1.global_position.distance_to(landed_p1)).is_less(0.005)
	assert_float(gm2.global_position.distance_to(landed_p2)).is_less(0.005)
	assert_float(hm2.global_position.distance_to(landed_p2)).is_less(0.005)
	assert_float(absf(angle_difference(hm1.rotation.y, landed_rot1))).is_less(0.001)
	assert_float(absf(angle_difference(hm2.rotation.y, landed_rot2))).is_less(0.001)


## 6. Holding R across an accepted mouse-up hands the turn on from the landed pose: moving the
##    cursor keeps aiming both loose figures and trays, and locking restores the accepted landing.
func test_r_held_across_mouse_up_keeps_aiming_from_landed_pose(
	as_tray: bool, test_parameters := [[false], [true]]
) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var start_pos := Vector3(-0.12, 0.0, 0.12)
	var hpiece: Node3D
	var gpiece: Node3D
	if as_tray:
		var nid := _next_net_id
		_next_net_id += 1
		hpiece = _spawn_regiment(hmain, 2, "AimTray", start_pos, nid)
		gpiece = _spawn_regiment(gmain, 2, "AimTray", start_pos, nid)
	else:
		var pair := _spawn_loose_pair(hmain, gmain, start_pos, start_pos + Vector3(0.06, 0.0, 0.0))
		hpiece = pair["hm1"]
		gpiece = pair["gm1"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	gmain.object_manager.select_objects([gpiece])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(start_pos))
	var mid_pos := start_pos + Vector3(0.08, 0.0, 0.0)
	gmain.object_manager.call("_update_drag", gcam.unproject_position(mid_pos))

	# Hold R while dragging to end_pos, then release mouse while R stays down.
	var end_pos := start_pos + Vector3(0.18, 0.0, -0.04)
	gmain.object_manager.call("_update_drag", gcam.unproject_position(end_pos))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	gmain.object_manager.call("_process", 0.1)
	assert_float(absf(gpiece.rotation.y)).is_greater(0.5)
	gmain.object_manager.call("_stop_dragging")
	var landed_rot := gpiece.rotation.y
	var landed_pos := Vector3(end_pos.x, 0.0, end_pos.z)
	assert_float(absf(gpiece.global_position.y)).is_less(0.005)

	# Aim the table cursor to a different direction while R is still held: piece must follow from its landed pose.
	var cam2 := Camera3D.new()
	cam2.fov = 30.0
	gmain.add_child(cam2)
	cam2.global_position = Vector3(4.0, 3.0, 4.0)
	cam2.look_at(Vector3(4.0, 0.0, 3.5), Vector3.UP)
	cam2.make_current()
	await grun.simulate_frames(1)
	gmain.object_manager.call("_process", 0.1)
	var aimed_rot := gpiece.rotation.y
	assert_float(absf(angle_difference(aimed_rot, landed_rot))).override_failure_message(
		"Holding R across mouse-up must keep aiming the piece toward the cursor after landing").is_greater(0.4)
	assert_float(absf(angle_difference(hpiece.rotation.y, aimed_rot))).is_less(0.05)

	# Locking now puts back to the accepted landing (ground centre + landed facing) on both tables.
	gmain.object_manager.set_object_locked(gpiece, true, true)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	await grun.simulate_frames(2)
	gcam.make_current()
	cam2.free()
	assert_float(gpiece.global_position.distance_to(landed_pos)).is_less(0.005)
	assert_float(hpiece.global_position.distance_to(landed_pos)).is_less(0.005)
	assert_float(absf(angle_difference(gpiece.rotation.y, landed_rot))).is_less(0.001)
	assert_float(absf(angle_difference(hpiece.rotation.y, landed_rot))).is_less(0.001)


## 7. Saving (or autosaving / snapshotting) a formed regiment tray 0.05 s into its drop descent
##    settles all running lowerings first, so reloading keeps tray and models on the ground.
func test_save_and_reload_sinking_regiment_tray_stands_on_ground() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var hrun: GdUnitSceneRunner = room["hrun"]
	var start_pos := Vector3(-0.10, 0.0, 0.14)
	var nid := _next_net_id
	_next_net_id += 6
	var htray := _spawn_regiment(hmain, 1, "SinkSaveTray", start_pos, nid)
	var gu0: GameUnit = hmain.opr_army_manager.get_all_game_units()[0]
	for i in range(gu0.models.size()):
		var nd: Node3D = (gu0.models[i] as ModelInstance).node
		nd.add_to_group("opr_unit")
		nd.add_to_group("selectable")
		nd.set_meta("game_unit", gu0)
		nd.set_meta("model_index", i)
		nd.set_meta("network_id", nid + 1 + i)
	var hcam: Camera3D = hmain.get_viewport().get_camera_3d()
	hcam.make_current()

	hmain.object_manager.select_objects([htray])
	hmain.object_manager.call("_start_dragging", hcam.unproject_position(start_pos))
	var end_pos := start_pos + Vector3(0.16, 0.0, -0.05)
	hmain.object_manager.call("_update_drag", hcam.unproject_position(end_pos))
	hmain.object_manager.call("_stop_dragging")
	await get_tree().create_timer(0.05).timeout
	assert_float(htray.global_position.y).override_failure_message(
		"Fixture: tray must still be mid-descent 0.05 s after mouse-up").is_greater(0.005)

	var save_path := "user://_test_sinking_tray_save.nml"
	var err: Error = hmain.save_manager.save_game(save_path)
	assert_int(err).is_equal(OK)
	var load_err: Error = await hmain.save_manager.load_game(save_path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	assert_int(load_err).is_equal(OK)
	await hrun.simulate_frames(2)

	var found_tray: RegimentTray = null
	var found_unit: GameUnit = null
	for gu: GameUnit in hmain.opr_army_manager.get_all_game_units():
		if gu.get_name() == "SinkSaveTray":
			found_unit = gu
			if not gu.models.is_empty():
				found_tray = RegimentTray.host_tray((gu.models[0] as ModelInstance).node)
			break
	assert_object(found_unit).is_not_null()
	assert_object(found_tray).is_not_null()
	assert_float(absf(found_tray.global_position.y)).override_failure_message(
		"Reloaded regiment tray saved mid-descent must stand on the ground").is_less(0.005)
	for mi: ModelInstance in found_unit.models:
		assert_float(absf(mi.node.global_position.y)).override_failure_message(
			"Reloaded regiment model saved mid-descent must stand on the ground").is_less(0.005)


## 8. Pressing Ctrl+Z (or Ctrl+Y) while plain R is still held after a drop ends the held turn
##    first; a turn with no angle change leaves no undo row, so Undo returns both tables to A and
##    locking before releasing R keeps both tables at A.
func test_undo_while_r_held_after_drop_ends_turn_and_lock_keeps_both_tables_at_start() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var pos_a := Vector3(-0.18, 0.0, 0.14)
	var pair := _spawn_loose_pair(hmain, gmain, pos_a, pos_a + Vector3(0.08, 0.0, 0.0))
	var hm1: Node3D = pair["hm1"]
	var gm1: Node3D = pair["gm1"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	gmain.object_manager.select_objects([gm1])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(pos_a))
	var pos_b := pos_a + Vector3(0.22, 0.0, -0.04)
	gmain.object_manager.call("_update_drag", gcam.unproject_position(pos_b))
	var r_key := InputEventKey.new()
	r_key.physical_keycode = KEY_R
	r_key.keycode = KEY_R
	r_key.pressed = true
	gmain.object_manager.call("_unhandled_input", r_key)
	gmain.object_manager.call("_stop_dragging")
	assert_float(gm1.global_position.distance_to(pos_b)).is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_b)).is_less(0.005)

	# Press Ctrl+Z while R is still held (no further rotation after mouse-up), then press L.
	var undo_key := InputEventKey.new()
	undo_key.physical_keycode = KEY_Z
	undo_key.keycode = KEY_Z
	undo_key.ctrl_pressed = true
	undo_key.pressed = true
	gmain.call("_unhandled_key_input", undo_key)
	undo_key.pressed = false
	gmain.call("_unhandled_key_input", undo_key)
	assert_float(gm1.global_position.distance_to(pos_a)).is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_a)).is_less(0.005)

	var lock_key := InputEventKey.new()
	lock_key.physical_keycode = KEY_L
	lock_key.keycode = KEY_L
	lock_key.pressed = true
	gmain.call("_unhandled_key_input", lock_key)
	r_key.pressed = false
	gmain.object_manager.call("_unhandled_input", r_key)
	await grun.simulate_frames(2)
	assert_float(gm1.global_position.distance_to(pos_a)).override_failure_message(
		"Locking while R is held after Ctrl+Z must keep the local model at A").is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_a)).override_failure_message(
		"Locking while R is held after Ctrl+Z must keep the partner model at A").is_less(0.005)

	# Redo guard: unlock, hold R with no turn, press Ctrl+Y, then press L -> both stay at B.
	gmain.object_manager.set_object_locked(gm1, false, true)
	gmain.object_manager.select_objects([gm1])
	r_key.pressed = true
	gmain.object_manager.call("_unhandled_input", r_key)
	var redo_key := InputEventKey.new()
	redo_key.physical_keycode = KEY_Y
	redo_key.keycode = KEY_Y
	redo_key.ctrl_pressed = true
	redo_key.pressed = true
	gmain.call("_unhandled_key_input", redo_key)
	gmain.call("_unhandled_key_input", lock_key)
	r_key.pressed = false
	gmain.object_manager.call("_unhandled_input", r_key)
	await grun.simulate_frames(2)
	assert_float(gm1.global_position.distance_to(pos_b)).override_failure_message(
		"Locking while R is held after Ctrl+Y must keep the local model at B").is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_b)).override_failure_message(
		"Locking while R is held after Ctrl+Y must keep the partner model at B").is_less(0.005)


## 9. Guard: Ctrl+Z after a real turn while R is still held commits that turn and takes back the
##    turn first, leaving the piece at B until a second Ctrl+Z takes back the move.
func test_undo_after_real_turn_with_r_held_takes_back_turn_first() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var pos_a := Vector3(-0.14, 0.0, 0.14)
	var pair := _spawn_loose_pair(hmain, gmain, pos_a, pos_a + Vector3(0.08, 0.0, 0.0))
	var hm1: Node3D = pair["hm1"]
	var gm1: Node3D = pair["gm1"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	gmain.object_manager.select_objects([gm1])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(pos_a))
	var pos_b := pos_a + Vector3(0.20, 0.0, -0.04)
	gmain.object_manager.call("_update_drag", gcam.unproject_position(pos_b))
	var r_key := InputEventKey.new()
	r_key.physical_keycode = KEY_R
	r_key.keycode = KEY_R
	r_key.pressed = true
	gmain.object_manager.call("_unhandled_input", r_key)
	gmain.object_manager.call("_process", 0.1)
	gmain.object_manager.call("_stop_dragging")
	var landed_rot := gm1.rotation.y

	# Turn further to a new angle while R stays held.
	var cam2 := Camera3D.new()
	cam2.fov = 30.0
	gmain.add_child(cam2)
	cam2.global_position = Vector3(4.0, 3.0, 4.0)
	cam2.look_at(Vector3(4.0, 0.0, 3.5), Vector3.UP)
	cam2.make_current()
	await grun.simulate_frames(1)
	gmain.object_manager.call("_process", 0.1)
	var turned_rot := gm1.rotation.y
	assert_float(absf(angle_difference(turned_rot, landed_rot))).is_greater(0.4)

	# First Ctrl+Z must undo only the real turn (piece stays at B at landed_rot).
	var undo_key := InputEventKey.new()
	undo_key.physical_keycode = KEY_Z
	undo_key.keycode = KEY_Z
	undo_key.ctrl_pressed = true
	undo_key.pressed = true
	gmain.call("_unhandled_key_input", undo_key)
	assert_float(gm1.global_position.distance_to(pos_b)).override_failure_message(
		"First Ctrl+Z after a real turn must leave the piece at B").is_less(0.005)
	assert_float(absf(angle_difference(gm1.rotation.y, landed_rot))).override_failure_message(
		"First Ctrl+Z after a real turn must restore the pre-turn facing").is_less(0.001)
	assert_float(absf(angle_difference(hm1.rotation.y, landed_rot))).is_less(0.001)

	# Second Ctrl+Z now takes back the move to A.
	gmain.call("_unhandled_key_input", undo_key)
	r_key.pressed = false
	gmain.object_manager.call("_unhandled_input", r_key)
	gcam.make_current()
	cam2.free()
	assert_float(gm1.global_position.distance_to(pos_a)).is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_a)).is_less(0.005)


## 10. Arranging rows (key 2) while R is held ends the held turn first so locking before releasing
##     R keeps both tables on the arranged row instead of snapping the local figures back.
func test_row_arrange_while_r_held_ends_turn_and_lock_keeps_both_tables_aligned() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var p1 := Vector3(-0.20, 0.0, 0.15)
	var p2 := Vector3(-0.10, 0.0, 0.15)
	var pair := _spawn_loose_pair(hmain, gmain, p1, p2)
	var hm1: Node3D = pair["hm1"]
	var hm2: Node3D = pair["hm2"]
	var gm1: Node3D = pair["gm1"]
	var gm2: Node3D = pair["gm2"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	gmain.object_manager.select_objects([gm1, gm2])
	var r_key := InputEventKey.new()
	r_key.physical_keycode = KEY_R
	r_key.keycode = KEY_R
	r_key.pressed = true
	gmain.object_manager.call("_unhandled_input", r_key)
	gmain.object_manager.call("_process", 0.1)
	assert_float(absf(gm1.rotation.y)).is_greater(0.4)

	var k2 := InputEventKey.new()
	k2.physical_keycode = KEY_2
	k2.keycode = KEY_2
	k2.pressed = true
	gmain.call("_unhandled_key_input", k2)
	var row_p1 := gm1.global_position
	var row_p2 := gm2.global_position
	assert_float(hm1.global_position.distance_to(row_p1)).is_less(0.001)
	assert_float(hm2.global_position.distance_to(row_p2)).is_less(0.001)

	var l_key := InputEventKey.new()
	l_key.physical_keycode = KEY_L
	l_key.keycode = KEY_L
	l_key.pressed = true
	gmain.call("_unhandled_key_input", l_key)
	r_key.pressed = false
	gmain.object_manager.call("_unhandled_input", r_key)
	await grun.simulate_frames(2)
	assert_float(gm1.global_position.distance_to(row_p1)).override_failure_message(
		"Locking after row arrange while R was held must keep guest figures on the arranged row").is_less(0.001)
	assert_float(gm2.global_position.distance_to(row_p2)).is_less(0.001)
	assert_float(hm1.global_position.distance_to(row_p1)).is_less(0.001)
	assert_float(hm2.global_position.distance_to(row_p2)).is_less(0.001)


## 11. Undo (Ctrl+Z) and Redo (Ctrl+Y) do nothing while the mouse holds a piece in a live drag:
##     the history stays intact, locking mid-drag returns both tables to the pickup spot, and
##     Ctrl+Z / Ctrl+Y after release still take back / redo the prior move.
func test_undo_and_redo_do_nothing_during_live_drag_and_preserve_history() -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var grun: GdUnitSceneRunner = room["grun"]
	var pos_a := Vector3(-0.18, 0.0, 0.14)
	var pos_b := pos_a + Vector3(0.22, 0.0, -0.04)
	var pair := _spawn_loose_pair(hmain, gmain, pos_a, pos_a + Vector3(0.08, 0.0, 0.0))
	var hm1: Node3D = pair["hm1"]
	var gm1: Node3D = pair["gm1"]
	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()

	# First move: A -> B.
	gmain.object_manager.select_objects([gm1])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(pos_a))
	gmain.object_manager.call("_update_drag", gcam.unproject_position(pos_b))
	gmain.object_manager.call("_stop_dragging")
	await get_tree().create_timer(0.25).timeout
	assert_float(gm1.global_position.distance_to(pos_b)).is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_b)).is_less(0.005)

	# Pick up again at B, hold R, press Ctrl+Z with mouse still down, then press L before mouse-up.
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(pos_b))
	var r_key := InputEventKey.new()
	r_key.physical_keycode = KEY_R
	r_key.keycode = KEY_R
	r_key.pressed = true
	gmain.object_manager.call("_unhandled_input", r_key)
	gmain.object_manager.call("_process", 0.1)

	var z_key := InputEventKey.new()
	z_key.physical_keycode = KEY_Z
	z_key.keycode = KEY_Z
	z_key.ctrl_pressed = true
	z_key.pressed = true
	gmain.call("_unhandled_key_input", z_key)
	assert_bool(gmain.undo_manager.can_undo_for(42)).override_failure_message(
		"Ctrl+Z during a live drag must not consume the previous move from undo history").is_true()

	var l_key := InputEventKey.new()
	l_key.physical_keycode = KEY_L
	l_key.keycode = KEY_L
	l_key.pressed = true
	gmain.call("_unhandled_key_input", l_key)
	r_key.pressed = false
	gmain.object_manager.call("_unhandled_input", r_key)
	await grun.simulate_frames(2)
	assert_float(gm1.global_position.distance_to(pos_b)).is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_b)).is_less(0.005)
	assert_bool(gmain.undo_manager.can_undo_for(42)).is_true()

	# Unlock and press Ctrl+Z after release -> takes the first move back to A on both tables.
	gmain.object_manager.set_object_locked(gm1, false, true)
	gmain.call("_unhandled_key_input", z_key)
	await grun.simulate_frames(2)
	assert_float(gm1.global_position.distance_to(pos_a)).override_failure_message(
		"Ctrl+Z after release must take the preserved first move back to A locally").is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_a)).override_failure_message(
		"Ctrl+Z after release must take the preserved first move back to A on host").is_less(0.005)
	assert_bool(gmain.undo_manager.can_redo_for(42)).is_true()

	# Same for Ctrl+Y during a live drag at A: must do nothing and preserve Redo history.
	gmain.object_manager.select_objects([gm1])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(pos_a))
	r_key.pressed = true
	gmain.object_manager.call("_unhandled_input", r_key)
	gmain.object_manager.call("_process", 0.1)
	var y_key := InputEventKey.new()
	y_key.physical_keycode = KEY_Y
	y_key.keycode = KEY_Y
	y_key.ctrl_pressed = true
	y_key.pressed = true
	gmain.call("_unhandled_key_input", y_key)
	assert_bool(gmain.undo_manager.can_redo_for(42)).override_failure_message(
		"Ctrl+Y during a live drag must not consume the redo history").is_true()
	gmain.call("_unhandled_key_input", l_key)
	r_key.pressed = false
	gmain.object_manager.call("_unhandled_input", r_key)
	await grun.simulate_frames(2)
	assert_float(gm1.global_position.distance_to(pos_a)).is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_a)).is_less(0.005)

	gmain.object_manager.set_object_locked(gm1, false, true)
	gmain.call("_unhandled_key_input", y_key)
	await grun.simulate_frames(2)
	assert_float(gm1.global_position.distance_to(pos_b)).override_failure_message(
		"Ctrl+Y after release must re-apply the preserved move to B locally").is_less(0.005)
	assert_float(hm1.global_position.distance_to(pos_b)).override_failure_message(
		"Ctrl+Y after release must re-apply the preserved move to B on host").is_less(0.005)
