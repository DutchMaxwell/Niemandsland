extends GdUnitTestSuite
## Online only the host edits terrain. A guest is refused at Terrain Mode, at the edit keys, paste and undo, and a raw
## guest terrain frame leaves the host table alone and answers the guest with the host's position, rotation and visibility.
## Real main.tscn, ObjectManager, UndoManager, the real NetworkManager command door and the stamped raw frame sender.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")
const TerrainHost := preload("res://test/support/terrain_host_facade.gd")
const HOST := 1
const GUEST := 2
const LINE := "Only the host edits the map."
const RUIN := "ruin_small_1f"
const RUIN_KIND := ObjectManager.SandboxPropKind.RUIN


class WireNet extends "res://scripts/network_manager.gd":
	var active := true
	var sent: Array = []
	var peer_id := GUEST
	var slot := 2
	func is_multiplayer_active() -> bool:
		return active
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		sent.append({"m": method, "a": bytes_to_var(var_to_bytes(args)), "to": target_peer})
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": bytes_to_var(var_to_bytes(payload)), "to": target_peer})
		return true
	func get_my_peer_id() -> int:
		return peer_id
	func get_my_player_slot() -> int:
		return slot
	func announce_version_to_host() -> void:
		pass
	func seed_host_identity() -> void:
		pass
	func disconnect_game() -> void:
		active = false
		is_host = false
		connected_peers.clear()
		peer_to_slot.clear()
		slot_to_peer.clear()


var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _wire: WireNet
var _real_net: Node


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)
	_real_net = _main.network_manager


func after_test() -> void:
	if _main != null and is_instance_valid(_main):
		_main.network_manager = _real_net
		_main.object_manager._network_manager = _real_net
		_main.save_manager.network_manager = _real_net
		if _main.radial_menu_controller != null:
			_main.radial_menu_controller.network_manager = _real_net
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_wire = null


func _wire_up(host: bool, active := true) -> WireNet:
	var wire: WireNet = auto_free(WireNet.new())
	_main.add_child(wire)
	wire.is_host = host
	wire.active = active
	wire.peer_id = HOST if host else GUEST
	wire.slot = HOST if host else 2
	wire.army_manager = _main.opr_army_manager
	wire._bind_command_channel()
	_wire = wire
	TerrainHost.install(_main, wire)
	return wire


func _guest_peer() -> void:
	_main.network_manager.is_host = false
	TerrainHost.apply_room_role(_main, false)


func _host_peer() -> void:
	_main.network_manager.is_host = true
	TerrainHost.apply_room_role(_main, true)


func _terrain(pos := Vector3.ZERO, net_id := 555, broadcast := false) -> Node3D:
	return _main.object_manager.spawn_sandbox_terrain(RUIN, RUIN_KIND, pos, broadcast, net_id)


func _key(keycode: Key, ctrl := false, shift := false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	ev.ctrl_pressed = ctrl
	ev.shift_pressed = shift
	_main.get_viewport().push_input(ev)
	var up := ev.duplicate() as InputEventKey
	up.pressed = false
	_main.get_viewport().push_input(up)
	await get_tree().process_frame


func _raw(from_peer: int, method: String, args: Array) -> void:
	var frame := MPCommand.encode("rpc", 1, {"m": method, "a": args})
	_main.network_manager._on_raw_command(from_peer, frame)


func _answers(method := "terrain_state_networked") -> Array:
	return _wire.sent.filter(func(f: Dictionary) -> bool: return str(f.get("m", "")) == method)


func _frame(method: String) -> Array:
	return _wire.sent.filter(func(f: Dictionary) -> bool:
		return str(f.get("m", "")) == method or str(f.get("t", "")) == method)


func _count_terrain() -> int:
	return _main.object_manager.get_children().filter(func(n: Node) -> bool:
		return n is Node3D and UnitUtils.is_terrain(n as Node3D)).size()


# === Red first: guest local doors ==============================================================

func test_a_guest_cannot_open_terrain_mode_or_arm_a_piece() -> void:
	_wire_up(false)
	_guest_peer()
	var btn := TerrainHost.terrain_button(_main)
	btn.button_pressed = true
	await get_tree().process_frame
	assert_bool(btn.button_pressed).override_failure_message("the guest's Terrain Mode button stayed pressed").is_false()
	assert_bool(TerrainHost.terrain_mode(_main)).override_failure_message("the guest entered terrain edit mode").is_false()
	assert_bool(TerrainHost.shelf(_main).visible).override_failure_message("the guest opened the terrain shelf").is_false()
	assert_str(TerrainHost.toast(_main)).is_equal(LINE)


func test_a_guest_delete_key_keeps_the_host_piece() -> void:
	var piece := _terrain(Vector3(0.1, 0, 0.2))
	_main.object_manager.select_objects([piece])
	_wire_up(false)
	_guest_peer()
	_main.object_manager.select_objects([piece])
	await _key(KEY_DELETE)
	assert_bool(piece.visible).override_failure_message("the guest's Delete key hid the terrain").is_true()
	assert_bool(bool(piece.get_meta("deleted", false))).override_failure_message("the guest deleted the terrain locally").is_false()
	assert_str(TerrainHost.toast(_main)).is_equal(LINE)
	assert_array(_frame("sync_object_visibility")).override_failure_message("the guest sent a terrain delete").is_empty()


func test_a_guest_paste_skips_a_terrain_piece_copied_offline() -> void:
	var piece := _terrain(Vector3(0.1, 0, 0.2))
	_main.object_manager.select_objects([piece])
	_main.object_manager.copy_to_clipboard()
	_wire_up(false)
	_guest_peer()
	_main.object_manager.deselect_all()
	var before := _count_terrain()
	await _key(KEY_V, true)
	assert_int(_count_terrain()).override_failure_message("the guest pasted terrain").is_equal(before)
	assert_str(TerrainHost.toast(_main)).is_equal(LINE)
	assert_array(_frame("spawn_object_data_networked")).override_failure_message("the guest broadcast a terrain paste").is_empty()


func test_a_guest_undo_key_keeps_the_host_rotation() -> void:
	var wire := _wire_up(false, false)
	var piece := _terrain(Vector3(0.1, 0, 0.2))
	piece.rotation.y = 0.1
	_main.object_manager.select_objects([piece])
	assert_bool(_main.object_manager.snap_selected_rotation()).override_failure_message("fixture: the offline snap did not run").is_true()
	TerrainHost.undo(_main)
	TerrainHost.redo(_main)
	var host_yaw := piece.rotation.y
	wire.active = true
	_guest_peer()
	_main.object_manager.select_objects([piece])
	await _key(KEY_Z, true)
	assert_float(piece.rotation.y).override_failure_message("the guest's undo moved the host piece").is_equal_approx(host_yaw, 0.0001)
	assert_str(TerrainHost.toast(_main)).is_equal(LINE)
	assert_array(_frame("rotate_objects_batch_networked")).override_failure_message("the guest broadcast a terrain rotation").is_empty()


# === Red first: the network door ==============================================================

func test_a_host_refuses_a_guest_raw_terrain_frame_and_answers_with_host_state() -> void:
	_wire_up(true)
	_host_peer()
	var piece := _terrain(Vector3(0.1, 0, 0.2), 555)
	piece.rotation.y = 0.4
	_wire.sent.clear()
	_raw(GUEST, "move_objects_batch_networked", [[555, 9.0, 0.0, 9.0]])
	_raw(GUEST, "rotate_objects_batch_networked", [[555, 1.2]])
	_raw(GUEST, "sync_object_visibility", [555, false])
	assert_vector(piece.global_position).override_failure_message("a guest moved the host terrain").is_equal_approx(Vector3(0.1, 0, 0.2), Vector3.ONE * 0.0001)
	assert_float(piece.rotation.y).override_failure_message("a guest rotated the host terrain").is_equal_approx(0.4, 0.0001)
	assert_bool(piece.visible).override_failure_message("a guest hid the host terrain").is_true()
	var answers := _answers()
	assert_int(answers.size()).override_failure_message("the host sent no terrain state back").is_equal(3)
	for a in answers:
		assert_int(int(a["to"])).override_failure_message("the state went to everyone instead of the sender").is_equal(GUEST)
		var args: Array = a["a"]
		assert_int(int(args[0])).is_equal(555)
		assert_bool(bool(args[1])).is_true()
		assert_float(float(args[2])).is_equal_approx(0.1, 0.0001)
		assert_float(float(args[3])).is_equal_approx(0.0, 0.0001)
		assert_float(float(args[4])).is_equal_approx(0.2, 0.0001)
		assert_float(float(args[5])).is_equal_approx(0.4, 0.0001)
		assert_bool(bool(args[6])).is_true()
	_raw(GUEST, "spawn_object_networked", ["terrain", 4.0, 0.0, 4.0, 744])
	assert_int(_count_terrain()).override_failure_message("a guest spawned terrain on the host").is_equal(1)
	var gone := _answers()
	assert_array(gone[gone.size() - 1]["a"]).override_failure_message("an unknown piece did not answer 'gone' only").is_equal([744, false])


func test_a_guest_applies_the_host_state_or_gone_answer() -> void:
	_wire_up(false)
	_guest_peer()
	var piece := _terrain(Vector3(0.5, 0, 0.6), 555)
	_raw(HOST, "terrain_state_networked", [555, true, 3.0, 0.0, 4.0, 0.7, false])
	assert_vector(piece.global_position).override_failure_message("the guest did not take the host position").is_equal_approx(Vector3(3.0, 0.0, 4.0), Vector3.ONE * 0.0001)
	assert_float(piece.rotation.y).override_failure_message("the guest did not take the host rotation").is_equal_approx(0.7, 0.0001)
	assert_bool(piece.visible).override_failure_message("the guest did not take the host visibility").is_false()
	_raw(HOST, "terrain_state_networked", [555, false])
	await get_tree().process_frame
	assert_object(_main.object_manager.find_by_network_id(555)).override_failure_message("the guest kept a piece the host said is gone").is_null()


func test_a_guest_with_a_ghost_loses_it_on_join_and_gets_it_back_offline() -> void:
	var btn := TerrainHost.terrain_button(_main)
	btn.button_pressed = true
	await get_tree().process_frame
	assert_bool(TerrainHost.shelf(_main).visible).override_failure_message("fixture: offline shelf did not open").is_true()
	assert_bool(TerrainHost.arm_ghost(_main)).override_failure_message("fixture: no ghost armed").is_true()
	_wire_up(false)
	MapHost.joined_by_dialog(_main)
	await get_tree().process_frame
	assert_bool(TerrainHost.shelf(_main).visible).override_failure_message("the joining guest kept the shelf").is_false()
	assert_bool(TerrainHost.ghost_armed(_main)).override_failure_message("the joining guest kept the placement ghost").is_false()
	assert_bool(TerrainHost.terrain_mode(_main)).override_failure_message("the joining guest stayed in terrain edit mode").is_false()
	assert_bool(btn.button_pressed).override_failure_message("the Terrain Mode button stayed pressed").is_false()
	MapHost.disconnect_pressed(_main)
	await get_tree().process_frame
	btn.button_pressed = true
	await get_tree().process_frame
	assert_bool(TerrainHost.shelf(_main).visible).override_failure_message("the table did not reopen terrain mode offline").is_true()
	assert_bool(TerrainHost.terrain_mode(_main)).is_true()


# === Green: host, offline, own army ===========================================================

func test_the_host_can_place_rotate_copy_paste_delete_and_undo_terrain() -> void:
	_wire_up(true)
	_host_peer()
	var piece := _terrain(Vector3(0.1, 0, 0.2), 555, true)
	assert_object(piece).is_not_null()
	assert_int(_frame("spawn_sandbox_terrain_networked").size()).override_failure_message("the host's spawn did not reach peers").is_equal(1)
	_main.object_manager.select_objects([piece])
	_main.object_manager.copy_to_clipboard()
	_main.object_manager.paste_from_clipboard(Vector3(1.0, 0, 1.0))
	assert_int(_count_terrain()).override_failure_message("the host paste built no piece").is_equal(2)
	assert_int(_frame("spawn_object_data_networked").size()).override_failure_message("the host's paste did not reach peers").is_equal(1)
	_main.object_manager.select_objects([piece])
	piece.rotation.y = 0.1
	assert_bool(_main.object_manager.snap_selected_rotation()).is_true()
	assert_int(_frame("rotate_objects_batch_networked").size()).override_failure_message("the host's turn did not reach peers").is_equal(1)
	await _key(KEY_DELETE)
	assert_bool(piece.visible).override_failure_message("the host could not delete terrain").is_false()
	assert_int(_frame("sync_object_visibility").size()).override_failure_message("the host's delete did not reach peers").is_equal(1)
	await _key(KEY_Z, true)
	assert_bool(piece.visible).override_failure_message("the host could not undo its terrain delete").is_true()
	_main.object_manager.select_objects([piece])
	var movable := TerrainHost.movable_selection(_main)
	assert_bool(movable.has(piece)).override_failure_message("the host selection is not movable").is_true()


func test_offline_terrain_editing_sends_nothing_and_a_guest_own_unit_still_moves() -> void:
	TerrainHost.terrain_button(_main).button_pressed = true
	await get_tree().process_frame
	assert_bool(TerrainHost.terrain_mode(_main)).is_true()
	assert_bool(TerrainHost.shelf(_main).visible).is_true()
	var piece := _terrain(Vector3(0.1, 0, 0.2))
	var unit: Node3D = _main.object_manager.spawn_miniature(Vector3(0.5, 0, 0.5), false, 777)
	unit.set_meta("opr_player_id", 2)
	_wire_up(false)
	_guest_peer()
	var piece_yaw := piece.rotation.y
	_main.object_manager.select_objects([piece, unit])
	assert_bool(TerrainHost.movable_selection(_main).has(unit)).override_failure_message("a guest's own unit was locked with the terrain").is_true()
	_main.object_manager.rotate_selected_group(30.0)
	assert_bool(absf(unit.rotation.y) > 0.0001).override_failure_message("the guest's own unit did not turn").is_true()
	assert_float(piece.rotation.y).override_failure_message("the guest's mixed selection turned the terrain").is_equal_approx(piece_yaw, 0.0001)
