extends GdUnitTestSuite
## Online only the host edits terrain. A guest selects terrain never: box and click pass the one selection door, so a
## held turn, snap and drag act on its regiment alone and name no terrain number. A guest with its link down is still a
## guest (terrain mode, shelf and spawns refuse), and the host ignores raw guest terrain writes without an answer.
## Real: main.tscn, a formed regiment tray, ObjectManager, UndoManager, NetworkManager's command door.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const TerrainHost := preload("res://test/support/terrain_host_facade.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")
const PresenceFrames := preload("res://test/support/presence_frames.gd")
const HOST := 1
const GUEST := 2
const LINE := "Only the host edits the map."
const RUIN := "ruin_small_1f"
const RUIN_KIND := ObjectManager.SandboxPropKind.RUIN
const ROOM := ["terrain room", 1]
const LOAD_SAVE := "user://e2e_host_only_terrain_online_test.nml"
const NET_PORT := 47932

var _t: SkirmishTable
var _client: ENetMultiplayerPeer


func after_test() -> void:
	_offline_peer()
	if FileAccess.file_exists(LOAD_SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LOAD_SAVE))
	if _t != null:
		_done()


func _done() -> void:
	if _t != null:
		_t.main.object_manager._network_manager = _t.real_net()
		_t.main.save_manager.network_manager = _t.real_net()
		_t.teardown()
		_t = null


func _guest_peer() -> void:
	_offline_peer()
	_client = ENetMultiplayerPeer.new()
	assert_int(_client.create_client("127.0.0.1", NET_PORT)).is_equal(OK)
	multiplayer.multiplayer_peer = _client


func _offline_peer() -> void:
	if _client != null:
		_client.close()
		_client = null
	if is_inside_tree():
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _boot(seat := "O") -> void:
	_t = await SkirmishTable.boot(self, seat)
	if _t.net != null:
		_t.main.add_child(_t.net)
		if not _t.net.session_busy_changed.is_connected(_t.main._on_session_busy_changed):
			_t.net.session_busy_changed.connect(_t.main._on_session_busy_changed)
	TerrainHost.install(_t.main, _t.net if _t.net != null else _t.real_net())


func _as_host(active := true) -> void:
	_t.net.is_host = true
	_t.net.my_slot = 1
	_t.net.active = active
	_t.net.table_number.take_over(ROOM)
	_t.main._apply_turn_token(1)
	TerrainHost.install(_t.main, _t.net)
	TerrainHost.apply_room_role(_t.main, true)


func _as_guest(active := true) -> void:
	_t.seat_guest(5.0)
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.active = active
	_t.net.table_number.take_over(ROOM)
	_t.main._apply_turn_token(2)
	TerrainHost.install(_t.main, _t.net)
	TerrainHost.apply_room_role(_t.main, false)


func _terrain(pos := Vector3.ZERO, net_id := 555, broadcast := false) -> Node3D:
	return _t.main.object_manager.spawn_sandbox_terrain(RUIN, RUIN_KIND, pos, broadcast, net_id)


func _count_terrain() -> int:
	return _t.main.object_manager.get_children().filter(func(n: Node) -> bool:
		return n is Node3D and UnitUtils.is_terrain(n as Node3D)).size()


func _top_camera(at: Vector3, size := 1.2) -> Camera3D:
	var camera := Camera3D.new()
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_t.main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = size
	camera.global_position = Vector3(at.x, 2.0, at.z)
	camera.rotation.x = -PI / 2
	camera.make_current()
	return camera


func _form_tray(player := 2, with_hill := true, tray_first := true) -> Array:
	var block := _t.unit("aofr", player, "Block", 10, 1, 0.0, 0.0, {})
	block.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	var tray: RegimentTray = null
	var hill: Node3D = null
	if tray_first:
		tray = _t.main.opr_army_manager.form_regiment(block).tray
		tray.global_position = Vector3(-0.2, 0.0, 0.0)
		if with_hill:
			hill = _terrain(Vector3(0.2, 0.0, 0.0), 555)
	else:
		if with_hill:
			hill = _terrain(Vector3(0.2, 0.0, 0.0), 555)
		tray = _t.main.opr_army_manager.form_regiment(block).tray
		tray.global_position = Vector3(-0.2, 0.0, 0.0)
	return [block, tray, hill]


func _box(camera: Camera3D, objects: Array) -> void:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for obj: Node3D in objects:
		var p := camera.unproject_position(obj.global_position)
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	lo -= Vector2(24.0, 24.0)
	hi += Vector2(24.0, 24.0)
	var om: ObjectManager = _t.main.object_manager
	om._start_box_selection(lo, false)
	om._update_box_selection(hi)
	om._finish_box_selection(false)


func _raw(from_peer: int, method: String, args: Array) -> void:
	var frame := MPCommand.encode("rpc", 1, {"m": method, "a": args}, ROOM)
	_t.net._on_raw_command(from_peer, frame)


func _host_frame(method: String, args: Array) -> void:
	_raw(HOST, method, args)


func _frame_args(frame: Dictionary) -> Array:
	return (frame.get("p", {}) as Dictionary).get("a", [])


func _frame_ids(method: String, args: Array) -> Array:
	var ids: Array = []
	if method in ["move_objects_batch_networked", "rotate_objects_batch_networked"]:
		var batch: Array = args[0] if not args.is_empty() and args[0] is Array else []
		var step := 4 if method == "move_objects_batch_networked" else 2
		for i in range(0, batch.size(), step):
			ids.append(int(batch[i]))
	elif method in ["move_object_networked", "rotate_object_networked"] and not args.is_empty():
		ids.append(int(args[0]))
	return ids


func _frames_mentioning(net_id: int) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool:
		if str(f.get("t", "")) != "rpc":
			return false
		var method := str((f.get("p", {}) as Dictionary).get("m", ""))
		if method not in ["move_objects_batch_networked", "rotate_objects_batch_networked",
				"move_object_networked", "rotate_object_networked"]:
			return false
		return int(net_id) in _frame_ids(method, _frame_args(f)))


func _host_state() -> Dictionary:
	var state: Dictionary = _t.main.save_manager.serialize_game_state()
	state["_host_version"] = _t.net.get_game_version()
	state["table_number"] = ROOM
	state["attempt"] = 1
	state["turn_state"] = 2
	return state


func _join_as_guest(by_dialog := false) -> void:
	_t.main._join_a_new_table()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.active = true
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	_t.net.connected_peers.assign([2])
	if by_dialog:
		MapHost.joined_by_dialog(_t.main)
	else:
		TerrainHost.apply_room_role(_t.main, false)


func _deliver_first_table(state: Dictionary, old_piece: Node = null, unit_id := "") -> GameUnit:
	var before: int = _t.main._states_arrived
	var old_id := old_piece.get_instance_id() if old_piece != null else 0
	_t.net._on_raw_command(HOST, MPCommand.encode("sync_game_state", 1, {"state": state}, []))
	for _i in 600:
		await get_tree().process_frame
		var piece: Node3D = _t.main.object_manager.find_by_network_id(555)
		var joined: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(unit_id) if not unit_id.is_empty() else null
		if _t.main._states_arrived > before and piece != null and (old_id == 0 or piece.get_instance_id() != old_id) \
				and _t.main._full_table_build == -1 and not _t.main.save_manager.is_restore_in_flight() \
				and not _t.net.is_any_remote_peer_busy() and (unit_id.is_empty() or joined != null):
			break
	await _t.runner.simulate_frames(2)
	_t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [],
		"line": "", "line_number": 0}, 1)
	await _t.runner.simulate_frames(2)
	return _t.main.opr_army_manager.get_game_unit_by_id(unit_id) if not unit_id.is_empty() else null


func _key(keycode: Key, ctrl := false, shift := false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	ev.ctrl_pressed = ctrl
	ev.shift_pressed = shift
	_t.main.get_viewport().push_input(ev)
	var up := ev.duplicate() as InputEventKey
	up.pressed = false
	_t.main.get_viewport().push_input(up)
	await get_tree().process_frame


func _right_click(canvas_pos: Vector2) -> void:
	var vp: Viewport = _t.main.get_viewport()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = true
	ev.position = vp.get_screen_transform() * canvas_pos
	ev.global_position = ev.position
	vp.push_input(ev)
	await get_tree().process_frame


func _pick_canvas(camera: Camera3D, piece: Node3D) -> Vector2:
	for child in piece.find_children("*", "CollisionShape3D", true, false):
		var shape := child as CollisionShape3D
		var at := camera.unproject_position(shape.global_position)
		if _t.main.object_manager._get_object_at_position(at, true) == piece:
			return at
	return camera.unproject_position(piece.global_position)


func _set_shift(down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_SHIFT
	ev.physical_keycode = KEY_SHIFT
	ev.pressed = down
	Input.parse_input_event(ev)
	Input.flush_buffered_events()
	await get_tree().process_frame


# === Guest selection and gestures =============================================================

func test_a_guest_box_selects_only_its_regiment_in_either_order(tray_first: bool,
		test_parameters := [[true], [false]]) -> void:
	await _boot()
	_as_guest(true)
	var made := _form_tray(2, true, tray_first)
	var block: GameUnit = made[0]
	var tray: RegimentTray = made[1]
	var hill: Node3D = made[2]
	assert_bool(await _t.start(block)).override_failure_message("fixture: the guest's activation did not open").is_true()
	_t.net.wire.clear()
	var camera := _top_camera(Vector3(0.0, 0.0, 0.0), 1.0)
	_box(camera, [tray, hill])
	assert_array(_t.main.object_manager.get_selected_objects()).override_failure_message(
		"the guest's box selected the hill as well").is_equal([tray])
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("a box selection spoke").is_empty()
	await _key(KEY_L)
	assert_bool(hill.get_meta("locked", false)).override_failure_message("L locked the guest's terrain").is_false()
	assert_str(TerrainHost.toast(_t.main)).is_empty()
	_done()


func test_a_guest_turns_to_the_cursor_snaps_drags_and_names_no_terrain_number(tray_first: bool,
		test_parameters := [[true], [false]]) -> void:
	await _boot()
	_as_guest(true)
	var made := _form_tray(2, true, tray_first)
	var block: GameUnit = made[0]
	var tray: RegimentTray = made[1]
	var hill: Node3D = made[2]
	assert_bool(await _t.start(block)).override_failure_message("fixture: the guest's activation did not open").is_true()
	_t.net.wire.clear()
	var camera := _top_camera(Vector3(0.0, 0.0, 0.0), 1.2)
	_box(camera, [tray, hill])
	assert_array(_t.main.object_manager.get_selected_objects()).override_failure_message(
		"fixture: the regiment alone was not selected").is_equal([tray])

	# Shift+R: a regiment selection follows the cursor and no frame carries the hill.
	var om: ObjectManager = _t.main.object_manager
	var tray_id := int(tray.get_meta("network_id"))
	var aim := Vector3(0.4, 0.0, 0.25)
	Boot.motion_canvas(_t.main.get_viewport(), camera.unproject_position(aim))
	var press := InputEventKey.new()
	press.keycode = KEY_R
	press.physical_keycode = KEY_R
	press.shift_pressed = true
	press.pressed = true
	_t.main._unhandled_key_input(press)
	await get_tree().create_timer(0.22).timeout
	assert_array(_frames_mentioning(tray_id)).override_failure_message(
		"the held turn sent no tray row before the key went up").is_not_empty()
	assert_array(_frames_mentioning(555)).override_failure_message(
		"a held turn sent the terrain number before the key went up").is_empty()
	press.pressed = false
	_t.main._unhandled_key_input(press)
	await get_tree().process_frame
	var cursor: Vector3 = om.get_cursor_table_position()
	var want := ObjectManager.facing_rotation_to(tray.global_position.x, tray.global_position.z, cursor.x, cursor.z)
	assert_float(absf(angle_difference(tray.rotation.y, want))).override_failure_message(
		"the held turn did not aim the tray at the cursor").is_less(0.05)
	assert_array(_frames_mentioning(555)).override_failure_message(
		"a held turn sent the terrain number").is_empty()
	# The turn ended with the key; the world lies still on the hill.
	assert_vector(hill.global_position).is_equal_approx(Vector3(0.2, 0.0, 0.0), Vector3.ONE * 0.0001)
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("a held turn spoke").is_empty()

	# Ctrl+R snaps the tray, silently, and leaves the hill alone.
	tray.rotation.y = 0.4
	var hill_yaw := hill.rotation.y
	_t.main._solo_hide_toast()
	await _key(KEY_R, true)
	assert_float(absf(angle_difference(tray.rotation.y, RegimentTray.nearest_quarter_turn(0.4)))).is_less(0.001)
	assert_float(hill.rotation.y).is_equal_approx(hill_yaw, 0.0001)
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("the snap spoke").is_empty()

	# Shift-drag projects the walk onto the facing, with the tray as the anchor.
	tray.rotation.y = 0.0
	var start := tray.global_position
	var at := camera.unproject_position(start)
	await _set_shift(true)
	om._start_dragging(at)
	assert_bool(om._is_dragging).override_failure_message("fixture: the tray was not lifted").is_true()
	om._update_drag(camera.unproject_position(start + Vector3(0.12, 0.0, 0.12)))
	var moved := tray.global_position - start
	await _set_shift(false)
	om._cancel_drag()
	assert_float(absf(moved.x)).override_failure_message("the shift-drag kept sideways drift").is_less(0.01)
	assert_float(moved.z).override_failure_message("the shift-drag did not walk along the facing").is_greater(0.05)
	assert_vector(hill.global_position).is_equal_approx(Vector3(0.2, 0.0, 0.0), Vector3.ONE * 0.0001)
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("the drag spoke").is_empty()
	_done()


func test_a_guest_with_link_down_cannot_open_arm_spawn_or_select_terrain() -> void:
	await _boot()
	_as_guest(false)
	var piece := _terrain(Vector3.ZERO, 555)
	var btn := TerrainHost.terrain_button(_t.main)
	btn.button_pressed = true
	await get_tree().process_frame
	assert_bool(btn.button_pressed).override_failure_message("the offline-link guest pressed Terrain Mode").is_false()
	assert_bool(TerrainHost.terrain_mode(_t.main)).is_false()
	assert_bool(TerrainHost.shelf(_t.main).visible).is_false()
	assert_str(TerrainHost.toast(_t.main)).is_equal(LINE)

	_t.main._solo_hide_toast()
	TerrainHost.open_shelf(_t.main)
	assert_bool(TerrainHost.shelf(_t.main).visible).override_failure_message("the shelf opened to a guest").is_false()
	assert_bool(TerrainHost.arm_ghost(_t.main)).override_failure_message("the guest armed a terrain ghost").is_false()
	var before := _count_terrain()
	assert_object(_t.main.object_manager.spawn_terrain(Vector3(0.4, 0.0, 0.4), true, 700)).is_null()
	assert_object(_terrain(Vector3(0.4, 0.0, 0.4), 701, true)).is_null()
	assert_int(_count_terrain()).is_equal(before)
	assert_array(_frames_mentioning(701)).is_empty()
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("a spawn or shelf spoke").is_empty()

	var camera := _top_camera(piece.global_position, 0.8)
	_box(camera, [piece])
	assert_array(_t.main.object_manager.get_selected_objects()).override_failure_message(
		"the link-down guest selected terrain").is_empty()
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("a left selection spoke").is_empty()
	_done()


func test_a_guest_left_click_keeps_selection_and_right_click_only_speaks() -> void:
	await _boot()
	_as_guest(true)
	var hill := _terrain(Vector3.ZERO, 555)
	var unit: Node3D = _t.main.object_manager.spawn_miniature(Vector3(-0.35, 0.0, 0.0), false, 777)
	assert_object(unit).is_not_null()
	_t.main.object_manager.select_objects([unit])
	var camera := _top_camera(hill.global_position, 0.8)
	await get_tree().physics_frame
	var at := _pick_canvas(camera, hill)
	assert_bool(_t.main.object_manager._get_object_at_position(at, true) == hill).override_failure_message(
		"fixture: the hill is not under the pointer").is_true()

	_t.main._solo_hide_toast()
	Boot.click_canvas(_t.main.get_viewport(), at, true)
	Boot.click_canvas(_t.main.get_viewport(), at, false)
	await get_tree().process_frame
	assert_array(_t.main.object_manager.get_selected_objects()).override_failure_message(
		"a left click replaced the selection with terrain").is_equal([unit])
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("a left click spoke").is_empty()

	var menus: Array = []
	var tap := func(pos: Vector2, objs: Array) -> void: menus.append(objs)
	var om: ObjectManager = _t.main.object_manager
	om.context_menu_requested.connect(tap)
	await _right_click(at)
	om.context_menu_requested.disconnect(tap)
	assert_array(menus).override_failure_message("the terrain menu opened to a guest").is_empty()
	assert_array(om.get_selected_objects()).override_failure_message("a right click selected the terrain").is_equal([unit])
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("a right click on terrain did not speak").is_equal(LINE)
	_done()


# === Network door =============================================================================

func test_raw_guest_terrain_frames_change_nothing_and_get_no_answer() -> void:
	await _boot()
	_as_host(true)
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	piece.rotation.y = 0.4
	_t.net.wire.clear()
	_raw(GUEST, "move_objects_batch_networked", [[555, 9.0, 0.0, 9.0, 999, 9.0, 0.0, 9.0]])
	_raw(GUEST, "rotate_objects_batch_networked", [[555, 1.2, 999, 1.2]])
	_raw(GUEST, "sync_object_visibility", [555, false])
	_raw(GUEST, "sync_object_visibility", [999, false])
	_raw(GUEST, "spawn_object_networked", ["terrain", 4.0, 0.0, 4.0, 744])
	_raw(GUEST, "spawn_sandbox_terrain_networked", [RUIN, RUIN_KIND, 4.0, 0.0, 4.0, 745])
	_raw(GUEST, "spawn_object_data_networked", [{"type": "sandbox_terrain", "network_id": 746, "prop_id": RUIN,
		"prop_kind": RUIN_KIND, "position": [4.0, 0.0, 4.0], "rotation": [0.0, 0.0, 0.0], "visible": true}])
	await get_tree().process_frame
	assert_vector(piece.global_position).override_failure_message("a guest moved the host terrain").is_equal_approx(
		Vector3(0.1, 0.0, 0.2), Vector3.ONE * 0.0001)
	assert_float(piece.rotation.y).override_failure_message("a guest turned the host terrain").is_equal_approx(0.4, 0.0001)
	assert_bool(piece.visible).override_failure_message("a guest hid the host terrain").is_true()
	assert_int(_count_terrain()).override_failure_message("a guest spawned terrain on the host").is_equal(1)
	var answered: Array = PresenceFrames.without_presence(_t.net.wire)
	assert_array(answered).override_failure_message("the host answered a guest terrain frame with something other than presence: %s" % str(answered)).is_empty()
	_done()


func test_a_guest_spawn_is_refused_on_both_receive_paths_and_a_host_spawn_stands() -> void:
	await _boot()
	_as_host(true)
	_t.net.wire.clear()
	_raw(GUEST, "spawn_sandbox_terrain_networked", [RUIN, RUIN_KIND, 4.0, 0.0, 4.0, 745])
	assert_object(_t.main.object_manager.find_by_network_id(745)).override_failure_message(
		"a guest spawned terrain through the command door").is_null()
	_t.net._command_sender = GUEST
	_t.net.spawn_sandbox_terrain_networked(RUIN, RUIN_KIND, 4.0, 0.0, 4.0, 746)
	_t.net._command_sender = 0
	assert_object(_t.main.object_manager.find_by_network_id(746)).override_failure_message(
		"a guest spawned terrain through the handler itself").is_null()

	_raw(HOST, "spawn_sandbox_terrain_networked", [RUIN, RUIN_KIND, 0.2, 0.0, 0.3, 747])
	await get_tree().process_frame
	assert_object(_t.main.object_manager.find_by_network_id(747)).override_failure_message(
		"the host's spawn through the command door did not stand").is_not_null()
	_t.net._command_sender = HOST
	_t.net.spawn_sandbox_terrain_networked(RUIN, RUIN_KIND, 0.4, 0.0, 0.5, 748)
	_t.net._command_sender = 0
	assert_object(_t.main.object_manager.find_by_network_id(748)).override_failure_message(
		"the host's spawn through the handler itself did not stand").is_not_null()
	assert_int(_count_terrain()).is_equal(2)
	_done()


func test_a_guest_batch_moves_a_real_tray_and_leaves_a_ruin_in_either_row_order(tray_row_first: bool,
		test_parameters := [[true], [false]]) -> void:
	await _boot()
	_as_host(true)
	var made := _form_tray(2, true, true)
	var tray: RegimentTray = made[1]
	var hill: Node3D = made[2]
	var tray_id := int(tray.get_meta("network_id"))
	tray.global_position = Vector3(-0.4, 0.0, -0.3)
	hill.global_position = Vector3(0.4, 0.0, 0.3)
	hill.rotation.y = 0.2
	_t.net.wire.clear()
	var tray_move := [tray_id, 0.9, 0.0, 0.8]
	var ruin_move := [555, 9.0, 0.0, 9.0]
	var tray_turn := [tray_id, 1.1]
	var ruin_turn := [555, 1.3]
	_raw(GUEST, "move_objects_batch_networked", [
		(tray_move + ruin_move) if tray_row_first else (ruin_move + tray_move)])
	_raw(GUEST, "rotate_objects_batch_networked", [
		(tray_turn + ruin_turn) if tray_row_first else (ruin_turn + tray_turn)])
	await get_tree().process_frame
	assert_vector(tray.global_position).override_failure_message(
		"the guest's batch left the real tray in place").is_equal_approx(Vector3(0.9, 0.0, 0.8), Vector3.ONE * 0.0001)
	assert_float(tray.rotation.y).override_failure_message(
		"the guest's rotate batch left the real tray at its old yaw").is_equal_approx(1.1, 0.0001)
	assert_vector(hill.global_position).override_failure_message(
		"the guest's batch moved the ruin").is_equal_approx(Vector3(0.4, 0.0, 0.3), Vector3.ONE * 0.0001)
	assert_float(hill.rotation.y).override_failure_message(
		"the guest's rotate batch turned the ruin").is_equal_approx(0.2, 0.0001)
	var answered: Array = PresenceFrames.without_presence(_t.net.wire)
	assert_array(answered).override_failure_message("the host answered a guest batch with something other than presence: %s" % str(answered)).is_empty()
	_done()


func test_guest_applies_host_spawn_move_turn_hide_and_paste_frames() -> void:
	await _boot()
	_as_guest(true)
	var piece := _terrain(Vector3(0.5, 0.0, 0.6), 555)
	_host_frame("spawn_sandbox_terrain_networked", [RUIN, RUIN_KIND, 0.2, 0.0, 0.3, 556])
	await get_tree().process_frame
	var spawned: Node3D = _t.main.object_manager.find_by_network_id(556)
	assert_object(spawned).override_failure_message("the guest saw no host terrain spawn").is_not_null()
	_host_frame("move_objects_batch_networked", [[555, 1.0, 0.0, 1.2]])
	_host_frame("rotate_objects_batch_networked", [[555, 0.7]])
	_host_frame("sync_object_visibility", [555, false])
	await get_tree().process_frame
	assert_vector(piece.global_position).override_failure_message("the guest did not take the host move").is_equal_approx(
		Vector3(1.0, 0.0, 1.2), Vector3.ONE * 0.0001)
	assert_float(piece.rotation.y).override_failure_message("the guest did not take the host turn").is_equal_approx(0.7, 0.0001)
	assert_bool(piece.visible).override_failure_message("the guest did not take the host hide").is_false()
	_host_frame("sync_object_visibility", [555, true])
	var data: Dictionary = _t.main.save_manager._serialize_object(piece)
	data["network_id"] = 557
	data["position"] = [2.0, 0.0, 2.0]
	data["visible"] = true
	_host_frame("spawn_object_data_networked", [data])
	await get_tree().process_frame
	await get_tree().process_frame
	assert_object(_t.main.object_manager.find_by_network_id(557)).override_failure_message(
		"the guest saw no host terrain paste").is_not_null()
	assert_bool(piece.visible).override_failure_message("the guest did not take the host undo").is_true()
	_done()


# === Host, offline, hotseat ===================================================================

func test_the_host_can_place_move_rotate_copy_paste_delete_and_undo_terrain() -> void:
	await _boot()
	_as_host(true)
	var btn := TerrainHost.terrain_button(_t.main)
	btn.button_pressed = true
	await get_tree().process_frame
	assert_bool(TerrainHost.terrain_mode(_t.main)).is_true()
	assert_bool(TerrainHost.shelf(_t.main).visible).is_true()
	assert_bool(TerrainHost.arm_ghost(_t.main)).override_failure_message("fixture: no host ghost armed").is_true()
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555, true)
	assert_object(piece).is_not_null()
	var spawns := _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.get("t") == "rpc" and f.get("p", {}).get("m") == "spawn_sandbox_terrain_networked")
	assert_int(spawns.size()).override_failure_message("the host's spawn did not reach peers").is_equal(1)

	_t.main.object_manager.select_objects([piece])
	var camera := _top_camera(piece.global_position, 0.8)
	var start := piece.global_position
	var om: ObjectManager = _t.main.object_manager
	om._start_dragging(camera.unproject_position(start))
	om._update_drag(camera.unproject_position(start + Vector3(0.15, 0.0, 0.05)))
	om._stop_dragging()
	await get_tree().create_timer(0.25).timeout
	assert_float(piece.global_position.distance_to(start)).override_failure_message("the host did not move terrain").is_greater(0.05)
	var moves := _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.get("t") == "rpc" and f.get("p", {}).get("m") == "move_objects_batch_networked")
	assert_array(moves).override_failure_message("the host's move did not reach peers").is_not_empty()

	om.select_objects([piece])
	piece.rotation.y = 0.1
	assert_bool(om.snap_selected_rotation()).is_true()
	var turns := _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.get("t") == "rpc" and f.get("p", {}).get("m") == "rotate_objects_batch_networked")
	assert_array(turns).override_failure_message("the host's turn did not reach peers").is_not_empty()
	om.copy_to_clipboard()
	om.paste_from_clipboard(Vector3(1.0, 0.0, 1.0))
	assert_int(_count_terrain()).override_failure_message("the host paste built no piece").is_equal(2)
	var pastes := _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.get("t") == "rpc" and f.get("p", {}).get("m") == "spawn_object_data_networked")
	assert_int(pastes.size()).override_failure_message("the host's paste did not reach peers").is_equal(1)
	om.select_objects([piece])
	await _key(KEY_DELETE)
	assert_bool(piece.visible).override_failure_message("the host could not delete terrain").is_false()
	await _key(KEY_Z, true)
	assert_bool(piece.visible).override_failure_message("the host could not undo its terrain delete").is_true()
	_done()


func test_offline_and_hotseat_edit_terrain_without_a_network(seat: String,
		test_parameters := [["O"], ["H"]]) -> void:
	await _boot(seat)
	if _t.net != null:
		_t.net.active = false
		_t.net.is_host = true
		TerrainHost.install(_t.main, _t.net)
	else:
		TerrainHost.install(_t.main, _t.real_net())
	var btn := TerrainHost.terrain_button(_t.main)
	btn.button_pressed = true
	await get_tree().process_frame
	assert_bool(TerrainHost.terrain_mode(_t.main)).override_failure_message("%s: terrain mode refused" % seat).is_true()
	assert_bool(TerrainHost.shelf(_t.main).visible).is_true()
	assert_bool(TerrainHost.arm_ghost(_t.main)).override_failure_message("%s: no ghost armed" % seat).is_true()
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555, true)
	assert_object(piece).override_failure_message("%s: the piece did not spawn" % seat).is_not_null()
	var om: ObjectManager = _t.main.object_manager
	om.select_objects([piece])
	piece.rotation.y = 0.1
	assert_bool(om.snap_selected_rotation()).override_failure_message("%s: snap refused" % seat).is_true()
	om.copy_to_clipboard()
	om.paste_from_clipboard(Vector3(1.0, 0.0, 1.0))
	assert_int(_count_terrain()).override_failure_message("%s: paste built nothing" % seat).is_equal(2)
	om.select_objects([piece])
	await _key(KEY_DELETE)
	assert_bool(piece.visible).override_failure_message("%s: delete refused" % seat).is_false()
	await _key(KEY_Z, true)
	assert_bool(piece.visible).override_failure_message("%s: undo refused" % seat).is_true()
	if _t.net != null:
		assert_array(_t.net.wire).override_failure_message("offline terrain editing sent a frame").is_empty()
	_done()


func test_clear_all_objects_clears_clipboard_and_keeps_ghost_cancelled() -> void:
	await _boot()
	_as_host(false)
	var btn := TerrainHost.terrain_button(_t.main)
	btn.button_pressed = true
	await get_tree().process_frame
	assert_bool(TerrainHost.arm_ghost(_t.main)).is_true()
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	_t.main.object_manager.select_objects([piece])
	_t.main.object_manager.copy_to_clipboard()
	assert_bool(TerrainHost.clipboard(_t.main).is_empty()).is_false()
	_t.main.object_manager.clear_all_objects(false)
	assert_array(TerrainHost.clipboard(_t.main)).override_failure_message(
		"the clipboard kept freed terrain nodes").is_empty()
	assert_bool(TerrainHost.ghost_armed(_t.main)).override_failure_message("the clear kept the ghost armed").is_false()
	await get_tree().process_frame
	assert_int(_count_terrain()).is_equal(0)
	_done()


func test_a_full_table_join_clears_offline_terrain_history() -> void:
	await _boot()
	_as_host(false)
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	_t.main.object_manager.select_objects([piece])
	piece.rotation.y = 0.1
	assert_bool(_t.main.object_manager.snap_selected_rotation()).override_failure_message(
		"fixture: the offline snap did not run").is_true()
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message("fixture: no history was recorded").is_true()
	piece.rotation.y = 0.6
	var state: Dictionary = _t.main.save_manager.serialize_game_state()
	state["_host_version"] = _t.net.get_game_version()
	state["table_number"] = ROOM
	state["attempt"] = 1
	state["turn_state"] = 2
	_t.main._join_a_new_table()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.active = true
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	_t.net.connected_peers.assign([2])
	_t.net.table_number.take_over(ROOM)
	_t.main._apply_turn_token(2)
	TerrainHost.apply_room_role(_t.main, false)
	await _t.main._rpc_sync_game_state(state)
	await get_tree().process_frame
	var joined: Node3D = _t.main.object_manager.find_by_network_id(555)
	assert_object(joined).override_failure_message("the join brought no terrain piece").is_not_null()
	assert_float(joined.rotation.y).is_equal_approx(0.6, 0.0001)
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message(
		"the join kept the offline terrain history").is_false()
	_t.main._solo_hide_toast()
	await _key(KEY_Z, true)
	assert_float(joined.rotation.y).override_failure_message("Ctrl+Z moved the host's joined piece").is_equal_approx(0.6, 0.0001)
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("Ctrl+Z spoke after the join").is_empty()
	_done()


## A connected guest with the host's table standing cannot copy a selected piece or undo the terrain edit it brought.
func test_a_connected_guest_copies_no_piece_and_undoes_no_terrain_edit() -> void:
	await _boot()
	_as_host(false)
	var hill := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	var om: ObjectManager = _t.main.object_manager
	om.select_objects([hill])
	hill.rotation.y = 0.1
	assert_bool(om.snap_selected_rotation()).override_failure_message("fixture: the offline turn did not run").is_true()
	hill.rotation.y = 0.6
	var state := _host_state()
	_join_as_guest(false)
	await _deliver_first_table(state, hill)
	assert_bool(_t.net.is_any_remote_peer_busy()).override_failure_message("the first table left the gate closed").is_false()
	var joined_hill: Node3D = om.find_by_network_id(555)
	assert_object(joined_hill).override_failure_message("the first table brought no ruin").is_not_null()
	assert_float(joined_hill.rotation.y).override_failure_message(
		"the first table did not bring the host's terrain turn").is_equal_approx(0.6, 0.0001)
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message(
		"the connected guest kept the old table's terrain history").is_false()
	var camera := _top_camera(joined_hill.global_position, 0.8)
	await get_tree().physics_frame
	_box(camera, [joined_hill])
	assert_array(om.get_selected_objects()).override_failure_message(
		"the connected guest selected the host's piece").is_empty()
	_t.net.wire.clear()
	await _key(KEY_C, true)
	assert_array(TerrainHost.clipboard(_t.main)).override_failure_message(
		"Ctrl+C copied the host's piece").is_empty()
	await _key(KEY_V, true)
	assert_int(_count_terrain()).override_failure_message("Ctrl+V built a piece from the clipboard").is_equal(1)
	await _key(KEY_Z, true)
	assert_float(joined_hill.rotation.y).override_failure_message(
		"Ctrl+Z undid the host's terrain turn").is_equal_approx(0.6, 0.0001)
	_done()


func test_a_joining_guest_gates_old_gestures_until_the_host_table_arrives() -> void:
	await _boot()
	_as_host(false)
	var made := _form_tray(2, true, true)
	var old_block: GameUnit = made[0]
	var unit_id: String = old_block.unit_id
	for i in old_block.models.size():
		var member: Node3D = (old_block.models[i] as ModelInstance).node
		member.add_to_group("selectable")
		member.add_to_group("opr_unit")
		member.set_meta("game_unit", old_block)
		member.set_meta("model_index", i)
	var hill: Node3D = made[2]
	var om: ObjectManager = _t.main.object_manager
	hill.global_position = Vector3(0.1, 0.0, 0.2)
	hill.rotation.y = 0.6
	var state := _host_state()
	hill.global_position = Vector3(0.25, 0.0, 0.15)
	hill.rotation.y = 0.3
	var start := hill.global_position

	om.select_objects([hill])
	om.copy_to_clipboard()
	_t.main.radial_menu_controller.open_menu(Vector2(400.0, 300.0), [hill])
	assert_bool(_t.main.is_radial_menu_open()).override_failure_message("fixture: no radial menu opened").is_true()
	var btn := TerrainHost.terrain_button(_t.main)
	btn.button_pressed = true
	await get_tree().process_frame
	assert_bool(TerrainHost.arm_ghost(_t.main)).override_failure_message("fixture: no shelf preview armed").is_true()
	var camera := _top_camera(hill.global_position, 0.8)
	om._start_dragging(camera.unproject_position(start))
	assert_bool(om._is_dragging).override_failure_message("fixture: no drag was held").is_true()
	om._update_drag(camera.unproject_position(start + Vector3(0.15, 0.0, 0.10)))
	assert_float(hill.global_position.distance_to(start)).override_failure_message(
		"fixture: the held drag did not move the ruin").is_greater(0.02)
	await _key(KEY_L)
	assert_bool(hill.get_meta("locked", false)).override_failure_message("fixture: L did not lock the ruin").is_true()
	assert_array(om.get_selected_objects()).override_failure_message("fixture: L kept the selection").is_empty()
	assert_bool(om._is_dragging).override_failure_message("fixture: L kept the drag").is_false()
	assert_vector(hill.global_position).override_failure_message(
		"L did not put the dragged ruin back").is_equal_approx(start, Vector3.ONE * 0.0001)
	var dragged := _terrain(Vector3(-0.3, 0.0, 0.1), 556)
	var dragged_start := dragged.global_position
	om.select_objects([dragged])
	om._start_dragging(camera.unproject_position(dragged_start))
	assert_bool(om._is_dragging).override_failure_message("fixture: no second drag was held").is_true()
	om._update_drag(camera.unproject_position(dragged_start + Vector3(0.15, 0.0, 0.10)))
	assert_float(dragged.global_position.distance_to(dragged_start)).override_failure_message(
		"fixture: the second dragged ruin did not move").is_greater(0.02)
	_t.net.wire.clear()

	_join_as_guest(false)
	assert_bool(_t.net.is_any_remote_peer_busy()).override_failure_message("the guest role did not arm the gate").is_true()
	assert_object(_t.main._peer_busy_banner).override_failure_message("the guest role showed no busy banner").is_not_null()
	assert_bool(om._is_dragging).override_failure_message("the guest role kept the held drag").is_false()
	assert_bool(om.turn_is_held()).override_failure_message("the guest role kept a held turn").is_false()
	assert_vector(dragged.global_position).override_failure_message(
		"the gate did not put the dragged ruin back").is_equal_approx(dragged_start, Vector3.ONE * 0.0001)
	assert_bool(dragged.has_meta("drag_lift")).override_failure_message("the gate left the ruin lifted").is_false()
	assert_vector(hill.global_position).override_failure_message(
		"the gate moved the locked ruin").is_equal_approx(start, Vector3.ONE * 0.0001)
	assert_float(hill.rotation.y).override_failure_message("the guest role changed the ruin's facing").is_equal_approx(0.3, 0.0001)
	assert_bool(_t.main.is_radial_menu_open()).override_failure_message(
		"the guest role left the radial menu open").is_false()
	assert_bool(TerrainHost.shelf(_t.main).visible).override_failure_message(
		"the guest role left the shelf open").is_false()
	assert_bool(TerrainHost.ghost_armed(_t.main)).override_failure_message(
		"the guest role left the shelf preview armed").is_false()
	assert_bool(TerrainHost.terrain_mode(_t.main)).override_failure_message(
		"the guest role kept terrain mode on").is_false()
	var before := _count_terrain()
	_t.net.wire.clear()

	await _key(KEY_V, true)
	await _key(KEY_D, true)
	await _key(KEY_L)
	await _key(KEY_DELETE)
	var press := InputEventKey.new()
	press.keycode = KEY_R
	press.physical_keycode = KEY_R
	press.shift_pressed = true
	press.pressed = true
	_t.main._unhandled_key_input(press)
	await get_tree().create_timer(0.15).timeout
	press.pressed = false
	_t.main._unhandled_key_input(press)
	await get_tree().process_frame
	var mouse_up := InputEventMouseButton.new()
	mouse_up.button_index = MOUSE_BUTTON_LEFT
	mouse_up.pressed = false
	mouse_up.position = Vector2(100.0, 100.0)
	_t.main.get_viewport().push_input(mouse_up)
	await get_tree().process_frame
	assert_int(_count_terrain()).override_failure_message("an old edit key built or removed a ruin").is_equal(before)
	assert_bool(hill.get_meta("locked", false)).override_failure_message("L unlocked the old ruin past the gate").is_true()
	assert_bool(hill.visible).override_failure_message("Delete hid the old ruin").is_true()
	assert_float(hill.rotation.y).override_failure_message("Shift+R turned the old ruin").is_equal_approx(0.3, 0.0001)
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message(
		"an old edit key made undo history").is_false()
	var old_frames: Array = PresenceFrames.without_presence(_t.net.wire)
	assert_array(old_frames).override_failure_message("an old edit key sent something other than presence: %s" % [old_frames]).is_empty()

	var joined: GameUnit = await _deliver_first_table(state, hill, unit_id)
	assert_object(joined).override_failure_message("the first table brought no unit to drag").is_not_null()
	assert_array(_t.net._held_frames).override_failure_message(
		"the first table was held by _army_is_coming").is_empty()
	assert_bool(_t.net.is_any_remote_peer_busy()).override_failure_message(
		"the first table did not open the gate").is_false()
	assert_object(_t.main._peer_busy_banner).override_failure_message(
		"the first table left the busy banner").is_null()
	var joined_hill: Node3D = _t.main.object_manager.find_by_network_id(555)
	assert_object(joined_hill).override_failure_message("the first table brought no ruin").is_not_null()
	assert_float(joined_hill.rotation.y).override_failure_message(
		"the first table did not replace the old ruin").is_equal_approx(0.6, 0.0001)
	await _t.main.radial_menu_controller.card_start_activation(joined)
	assert_bool(joined.is_activated).override_failure_message(
		"fixture: the joined unit did not activate").is_true()
	var joined_tray: RegimentTray = (_t.main.opr_army_manager.regiments[unit_id] as Regiment).tray
	assert_object(joined_tray).override_failure_message("the first table brought no tray to drag").is_not_null()
	om._deselect_all()
	om.select_objects([joined_tray])
	joined_tray.global_position = Vector3(-0.2, 0.0, 0.0)
	var after_camera := _top_camera(joined_tray.global_position, 1.2)
	var unit_start := joined_tray.global_position
	_t.net.wire.clear()
	om._start_dragging(after_camera.unproject_position(unit_start))
	assert_bool(om._is_dragging).override_failure_message("the next unit drag did not start").is_true()
	await get_tree().create_timer(0.2).timeout
	var tray_id := int(joined_tray.get_meta("network_id"))
	assert_array(_frames_mentioning(tray_id)).override_failure_message(
		"a fresh pickup resting sent a move of its own").is_empty()
	om._update_drag(after_camera.unproject_position(unit_start + Vector3(0.12, 0.0, 0.10)))
	om._stop_dragging()
	await get_tree().process_frame
	assert_float(joined_tray.global_position.distance_to(unit_start)).override_failure_message(
		"the next unit drag did not move the tray").is_greater(0.05)
	_done()


func test_a_held_turn_at_the_guest_role_reaches_no_host_table_or_log() -> void:
	await _boot()
	_as_host(false)
	var hill := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	var host_position := hill.global_position
	var host_yaw := 0.3
	hill.rotation.y = host_yaw
	var om: ObjectManager = _t.main.object_manager
	om.select_objects([hill])
	om.begin_rotation_capture()
	om._is_rotating = true
	hill.rotation.y = 0.9
	assert_bool(om.turn_is_held()).override_failure_message("fixture: no turn was held").is_true()
	_t.net.wire.clear()

	_join_as_guest(false)
	assert_bool(om.turn_is_held()).override_failure_message("end_held_input did not commit the held turn").is_false()
	assert_bool(om._is_rotating).override_failure_message("the guest role kept the turn active").is_false()
	var gesture: Array = _t.net.wire.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "rpc" and str((f.get("p", {}) as Dictionary).get("m", "")) \
				in ["move_objects_batch_networked", "rotate_objects_batch_networked"])
	assert_array(gesture).override_failure_message("the committed turn sent no frame to check").is_not_empty()
	assert_bool(gesture.all(func(f: Dictionary) -> bool: return (f.get("n", []) as Array).is_empty())).override_failure_message(
		"a held turn named a table before the first one arrived").is_true()

	_t.net._clear_all_busy_peers()
	_t.net.is_host = true
	_t.net.my_slot = 1
	_t.net.active = true
	_t.net.table_number.take_over(ROOM)
	hill.global_position = host_position
	hill.rotation.y = host_yaw
	_t.lines.clear()
	for frame: Dictionary in gesture:
		_t.net._on_raw_command(GUEST, MPCommand.encode(str(frame["t"]), 1, frame["p"], frame["n"]))
	assert_float(hill.rotation.y).override_failure_message(
		"a held turn without a table number turned the host's ruin").is_equal_approx(host_yaw, 0.0001)
	assert_vector(hill.global_position).override_failure_message(
		"a held turn without a table number moved the host's ruin").is_equal_approx(host_position, Vector3.ONE * 0.0001)
	assert_array(_t.lines).override_failure_message(
		"a held turn without a table number reached the host's battle log").is_empty()
	_done()


func test_a_host_rejoin_keeps_the_gate_owed_while_the_whole_table_was_asked_for() -> void:
	await _boot()
	_as_host(false)
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	_as_guest(true)
	_t.net.wire.clear()
	_t.net.ask_for_the_table()
	assert_bool(_t.net.is_any_remote_peer_busy()).override_failure_message(
		"fixture: asking for the table did not close the gate").is_true()
	assert_bool(_t.net.table_number.known()).override_failure_message(
		"fixture: the guest knows no table").is_true()
	_guest_peer()
	MapHost.host_rejoined(_t.main)
	await get_tree().process_frame
	assert_bool(_t.net.is_any_remote_peer_busy()).override_failure_message(
		"the host rejoin opened the gate before the asked-for table arrived").is_true()
	assert_object(_t.main._peer_busy_banner).override_failure_message(
		"the host rejoin left no busy banner").is_not_null()
	await _deliver_first_table(_host_state(), piece)
	assert_bool(_t.net.is_any_remote_peer_busy()).override_failure_message(
		"the first table did not open the gate after the rejoin").is_false()
	_done()


func test_the_first_table_gate_opens_when_the_session_ends(path: String,
		test_parameters := [["host_left"], ["version_refused"], ["session_over"]]) -> void:
	await _boot()
	_as_host(false)
	_join_as_guest(false)
	assert_bool(_t.net.is_any_remote_peer_busy()).override_failure_message("fixture: the gate was not armed").is_true()
	match path:
		"host_left":
			_t.net._on_server_disconnected()
		"version_refused":
			_t.main._on_version_rejected("other", "mine")
		"session_over":
			_t.main._on_disconnect_pressed()
	await get_tree().process_frame
	assert_bool(_t.net.is_any_remote_peer_busy()).override_failure_message(
		"%s kept the first-table gate shut" % path).is_false()
	assert_object(_t.main._peer_busy_banner).override_failure_message(
		"%s left the busy banner" % path).is_null()
	_done()


func test_link_down_guest_load_is_refused_at_the_button_and_file() -> void:
	await _boot()
	_as_host(false)
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	assert_int(_t.main.save_manager.save_game(LOAD_SAVE)).is_equal(OK)
	_as_guest(false)
	_t.main.load_game_dialog.hide()
	_t.main._solo_hide_toast()
	_t.main._on_load_game()
	await get_tree().process_frame
	assert_bool(_t.main.load_game_dialog.visible).override_failure_message(
		"the link-down guest opened the load dialog").is_false()
	assert_str(TerrainHost.toast(_t.main)).override_failure_message("the link-down guest heard no refusal").is_equal(
		"Only the host can load a saved game")
	var failures: Array = []
	var completed: Array = []
	_t.main.save_manager.load_failed.connect(func(msg: String) -> void: failures.append(msg))
	_t.main.save_manager.load_completed.connect(func(n: int) -> void: completed.append(n))
	var err: Variant = await _t.main.save_manager.load_game(LOAD_SAVE)
	assert_int(err).override_failure_message("the link-down guest's file load was not refused").is_equal(ERR_UNAUTHORIZED)
	assert_array(failures).override_failure_message("no load_failed message was emitted").is_not_empty()
	assert_array(completed).override_failure_message("a refused load reported completion").is_empty()
	assert_int(_count_terrain()).override_failure_message("the refused load changed the table").is_equal(1)
	assert_bool(is_instance_valid(piece) and not piece.is_queued_for_deletion()).override_failure_message(
		"the refused load freed the ruin").is_true()
	_done()


func test_a_load_chosen_after_the_role_changed_with_the_dialog_open_is_refused() -> void:
	await _boot()
	_as_host(false)
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	assert_int(_t.main.save_manager.save_game(LOAD_SAVE)).is_equal(OK)
	_t.main._on_load_game()
	await get_tree().process_frame
	assert_bool(_t.main.load_game_dialog.visible).override_failure_message("fixture: the load dialog did not open").is_true()
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.active = false
	_t.net.human_slots = [2]
	TerrainHost.apply_room_role(_t.main, false)
	var failures: Array = []
	var completed: Array = []
	_t.main.save_manager.load_failed.connect(func(msg: String) -> void: failures.append(msg))
	_t.main.save_manager.load_completed.connect(func(n: int) -> void: completed.append(n))
	_t.main.load_game_dialog.file_selected.emit(LOAD_SAVE)
	for _i in 30:
		if not failures.is_empty():
			break
		await get_tree().process_frame
	assert_array(failures).override_failure_message("the pending dialog load was not refused").is_not_empty()
	assert_array(completed).override_failure_message("the pending dialog load replaced the table").is_empty()
	assert_int(_count_terrain()).override_failure_message("the pending dialog load changed the table").is_equal(1)
	assert_bool(is_instance_valid(piece) and not piece.is_queued_for_deletion()).override_failure_message(
		"the pending dialog load freed the ruin").is_true()
	_t.main.load_game_dialog.hide()
	_done()


func test_a_load_that_crosses_into_the_guest_role_while_it_waits_is_refused() -> void:
	await _boot()
	_as_host(false)
	var piece := _terrain(Vector3(0.1, 0.0, 0.2), 555)
	assert_int(_t.main.save_manager.save_game(LOAD_SAVE)).is_equal(OK)
	var failures: Array = []
	var completed: Array = []
	var leaving: Array = []
	var real_hook: Callable = _t.main.save_manager.before_table_replaced
	_t.main.save_manager.before_table_replaced = func() -> void:
		leaving.append(true)
		await real_hook.call()
	_t.main.save_manager.load_failed.connect(func(msg: String) -> void: failures.append(msg))
	_t.main.save_manager.load_completed.connect(func(n: int) -> void: completed.append(n))
	var prepare := func(_state: Dictionary) -> void:
		_t.net.is_host = false
		_t.net.my_slot = 2
		_t.net.active = false
		_t.net.human_slots = [2]
		TerrainHost.apply_room_role(_t.main, false)
	var err: Variant = await _t.main.save_manager.load_game(LOAD_SAVE, prepare)
	assert_int(err).override_failure_message("a load crossing into the guest role was not refused").is_equal(ERR_UNAUTHORIZED)
	assert_array(leaving).override_failure_message("the unauthorized load entered the leaving hook").is_empty()
	assert_array(failures).override_failure_message("the crossing load emitted no load_failed").is_not_empty()
	assert_array(completed).override_failure_message("the crossing load reported completion").is_empty()
	assert_int(_count_terrain()).override_failure_message("the crossing load changed the table").is_equal(1)
	assert_bool(is_instance_valid(piece) and not piece.is_queued_for_deletion()).override_failure_message(
		"the crossing load freed the ruin").is_true()
	_done()
