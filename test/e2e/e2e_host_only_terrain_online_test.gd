extends GdUnitTestSuite
## Online only the host edits terrain. A guest selects terrain never: box and click pass the one selection door, so a
## held turn, snap and drag act on its regiment alone and name no terrain number. A guest with its link down is still a
## guest (terrain mode, shelf and spawns refuse), and the host ignores raw guest terrain writes without an answer.
## Real: main.tscn, a formed regiment tray, ObjectManager, UndoManager, NetworkManager's command door.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const TerrainHost := preload("res://test/support/terrain_host_facade.gd")
const HOST := 1
const GUEST := 2
const LINE := "Only the host edits the map."
const RUIN := "ruin_small_1f"
const RUIN_KIND := ObjectManager.SandboxPropKind.RUIN
const ROOM := ["terrain room", 1]

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_done()


func _done() -> void:
	if _t != null:
		_t.main.object_manager._network_manager = _t.real_net()
		_t.main.save_manager.network_manager = _t.real_net()
		_t.teardown()
		_t = null


func _boot(seat := "O") -> void:
	_t = await SkirmishTable.boot(self, seat)
	if _t.net != null:
		_t.main.add_child(_t.net)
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


func _frames_mentioning(net_id: int) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool:
		if str(f.get("t", "")) != "rpc":
			return false
		var method := str((f.get("p", {}) as Dictionary).get("m", ""))
		if method not in ["move_objects_batch_networked", "rotate_objects_batch_networked",
				"move_object_networked", "rotate_object_networked"]:
			return false
		for a in _frame_args(f):
			var vals: Array = a if a is Array else [a]
			for v in vals:
				if int(v) == net_id:
					return true
		return false)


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
	var aim := Vector3(0.4, 0.0, 0.25)
	Boot.motion_canvas(_t.main.get_viewport(), camera.unproject_position(aim))
	var press := InputEventKey.new()
	press.keycode = KEY_R
	press.physical_keycode = KEY_R
	press.shift_pressed = true
	press.pressed = true
	_t.main._unhandled_key_input(press)
	await get_tree().create_timer(0.22).timeout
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
	assert_array(_t.net.wire).override_failure_message("the host answered a guest terrain frame").is_empty()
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
