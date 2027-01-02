extends GdUnitTestSuite
## Online only the host edits the map. A guest has no editing rights in the map editor, and a guest's closing editor never
## replaces the host's map. Real: the main scene, the map button, the editor's mouse and questions, the real NetworkManager
## command door. The role is the recording WireNet with the guest seat ("G": peer 2, slot 2).

const Boot := preload("res://test/e2e/e2e_boot.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")
const PresenceFrames := preload("res://test/support/presence_frames.gd")
const NET_PORT := 47931
const TOOLTIP := "Only the host edits the map."
const TOAST := "Only the host edits the map."
const MAP_FILE := "user://test_host_only_map.nml"
const TURNED_MAP := "user://test_turned_map.json"
const PLAY_SAVE := "user://test_host_only_play.nml"
const MAP_FIXTURE := "res://test/fixtures/setup_layout/three_pieces_6x4.json"


class WireNet extends "res://scripts/network_manager.gd":
	var active := true
	var sent: Array = []
	var peer_id := 2
	var slot := 2
	func is_multiplayer_active() -> bool:
		return active
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:
		sent.append([method, bytes_to_var(var_to_bytes(args))])
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append([type, bytes_to_var(var_to_bytes(payload)), target_peer])
		return true
	func get_my_peer_id() -> int:
		return peer_id
	func get_my_player_slot() -> int:
		return slot
	func announce_version_to_host() -> void:
		pass
	func await_first_table() -> void:   # this suite models an established guest; the first-table gate has its own suite
		_set_table_is_owed(false)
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
var _ed: Control
var _real_net: Node
var _real_save_net: Node
var _real_radial_net: Node
var _wire: WireNet
var _client: ENetMultiplayerPeer


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	_ed = _main.map_layout_editor
	await Boot.settle(get_tree(), 6)
	_real_net = _main.network_manager
	_real_save_net = _main.save_manager.network_manager
	_real_radial_net = _main.radial_menu_controller.network_manager


func after_test() -> void:
	DeploymentCatalog.reset_cache()   # a defender's pick registers a zone style at run time
	SoloController.mission_markers = []
	_offline_peer()
	if _main != null and is_instance_valid(_main):
		_main.network_manager = _real_net
		_main.save_manager.network_manager = _real_save_net
		if _main.radial_menu_controller != null:
			_main.radial_menu_controller.network_manager = _real_radial_net
	if FileAccess.file_exists(MAP_FILE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(MAP_FILE))
	if FileAccess.file_exists(TURNED_MAP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TURNED_MAP))
	if FileAccess.file_exists(PLAY_SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PLAY_SAVE))
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_ed = null
	_wire = null


func _guest_wire(host := false) -> WireNet:
	var wire: WireNet = auto_free(WireNet.new())
	wire.active = true
	wire.is_host = host
	wire.peer_id = 1 if host else 2
	wire.slot = 1 if host else 2
	wire.army_manager = _main.opr_army_manager
	_wire = wire
	MapHost.install(_main, wire)
	return wire


## A client transport makes the tree's multiplayer API answer "not server" for the guest role.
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


func _open_offline() -> void:
	_main.map_layout_btn.pressed.emit()
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).is_true()


func _press(button: String) -> void:
	var b := _ed.find_child(button, true, false) as Button
	if b == null:
		for n: Node in _ed.find_children("*", "Button", true, false):
			if (n as Button).text == button:
				b = n
	assert_object(b).override_failure_message("no button '%s'" % button).is_not_null()
	if b != null:
		b.pressed.emit()


## The middle of a grid cell on the canvas.
func _spot(cell: Vector2i) -> Vector2:
	var rect: Rect2 = _ed._get_zoomed_grid_rect()
	var size: Vector2 = rect.size / (_ed.table_size_feet * 12.0) * 3.0
	var from_centre: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5) - Vector2(_ed._calculate_grid_dimensions()) / 2.0) * size
	var local := rect.get_center() + from_centre.rotated(deg_to_rad(_ed.grid_rotation_degrees))
	return (_ed.grid_container as Control).get_global_transform_with_canvas() * local


func _click_table_spot(x_in: float, z_in: float) -> void:
	var inch: Vector2 = _ed._relic_world_to_inch(Vector3(x_in * 0.0254, 0.0, z_in * 0.0254))
	var at: Vector2 = (_ed.grid_container as Control).get_global_transform() * _ed._inch_to_screen_pos(inch)
	_point_at(at)
	Boot.click_canvas(_main.get_viewport(), at, true)
	Boot.click_canvas(_main.get_viewport(), at, false)
	await get_tree().process_frame


func _point_at(at: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = _main.get_viewport().get_screen_transform() * at
	move.global_position = move.position
	Input.parse_input_event(move)
	Input.flush_buffered_events()
	Boot.motion_canvas(_main.get_viewport(), at)


func _click(cell: Vector2i) -> void:
	var at := _spot(cell)
	_point_at(at)
	assert_that(_ed._get_cell_at_screen_pos(at)).override_failure_message("the mouse is not over the cell").is_equal(cell)
	Boot.click_canvas(_main.get_viewport(), at, true)
	Boot.click_canvas(_main.get_viewport(), at, false)
	await get_tree().process_frame


func _paint(terrain: String, cell: Vector2i) -> void:
	_press("ModePaintButton")
	_press(terrain)
	await _click(cell)


func _real_click(control: Control) -> void:
	assert_object(control).override_failure_message("no control to press").is_not_null()
	if control == null:
		return
	var at := control.get_global_rect().get_center()
	_point_at(at)
	Boot.click_canvas(_main.get_viewport(), at, true)
	Boot.click_canvas(_main.get_viewport(), at, false)
	await get_tree().process_frame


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


func _right_click_at(at: Vector2) -> void:
	_point_at(at)
	var vp := _main.get_viewport()
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_RIGHT
		ev.pressed = pressed
		ev.position = vp.get_screen_transform() * at
		ev.global_position = ev.position
		vp.push_input(ev)
	await get_tree().process_frame


func _wheel_at(at: Vector2, up := true) -> void:
	_point_at(at)
	var vp := _main.get_viewport()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	ev.pressed = true
	ev.position = vp.get_screen_transform() * at
	ev.global_position = ev.position
	vp.push_input(ev)
	await get_tree().process_frame


func _middle_drag(from: Vector2, delta: Vector2) -> void:
	_point_at(from)
	var vp := _main.get_viewport()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_MIDDLE
	press.pressed = true
	press.position = vp.get_screen_transform() * from
	press.global_position = press.position
	vp.push_input(press)
	var to := from + delta
	var motion := InputEventMouseMotion.new()
	motion.position = vp.get_screen_transform() * to
	motion.global_position = motion.position
	motion.relative = vp.get_screen_transform() * delta
	vp.push_input(motion)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_MIDDLE
	release.pressed = false
	release.position = motion.position
	release.global_position = release.position
	vp.push_input(release)
	await get_tree().process_frame


func _edge_spot(cell: Vector2i, side: int) -> Vector2:
	var rect: Rect2 = _ed._get_zoomed_grid_rect()
	var size: Vector2 = rect.size / (_ed.table_size_feet * 12.0) * 3.0
	var from_centre: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5) - Vector2(_ed._calculate_grid_dimensions()) / 2.0) * size
	match side:
		0: from_centre += Vector2(0.0, -0.5 * size.y)
		1: from_centre += Vector2(0.5 * size.x, 0.0)
		2: from_centre += Vector2(0.0, 0.5 * size.y)
		3: from_centre += Vector2(-0.5 * size.x, 0.0)
	var local := rect.get_center() + from_centre.rotated(deg_to_rad(_ed.grid_rotation_degrees))
	return (_ed.grid_container as Control).get_global_transform_with_canvas() * local


func _lockable(control: Control) -> bool:
	return control is BaseButton or control is Slider or control is SpinBox or control is LineEdit


func _left_controls() -> Array[Control]:
	var out: Array[Control] = []
	var panel := _ed.get_node_or_null("MarginContainer/VBox/MainContent/LeftPanelContainer/LeftPanelScroll/LeftPanel")
	if panel == null:
		return out
	for n: Node in panel.find_children("*", "Control", true, false):
		if _lockable(n as Control):
			out.append(n as Control)
	return out


func _is_locked(control: Control) -> bool:
	if control is BaseButton:
		return (control as BaseButton).disabled
	if control is Slider:
		return not (control as Slider).editable
	if control is SpinBox:
		return not (control as SpinBox).editable
	if control is LineEdit:
		return not (control as LineEdit).editable
	return false


func _assert_controls_locked() -> void:
	for b: Button in [_ed.save_button, _ed.load_button, _ed.clear_button]:
		assert_bool(b.disabled).override_failure_message("guest control %s is enabled" % b.name).is_true()
		assert_str(b.tooltip_text).override_failure_message("guest control %s has no notice" % b.name).is_equal(TOOLTIP)
	var controls := _left_controls()
	assert_array(controls).override_failure_message("the left panel has no controls").is_not_empty()
	for c: Control in controls:
		assert_bool(_is_locked(c)).override_failure_message("guest left-panel control %s is enabled" % c.name).is_true()
		assert_str(c.tooltip_text).override_failure_message("guest left-panel control %s has no notice" % c.name).is_equal(TOOLTIP)
	assert_bool(_ed.close_button.disabled).override_failure_message("the guest cannot close the editor").is_false()


func _guest_pick(kind: String, tab := "") -> WireNet:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2.ZERO])
	_ed._update_objectives_status()
	if tab != "":
		await _real_click(_ed.find_child("Tab%sButton" % tab, true, false) as Control)
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, kind)
	await Boot.settle(get_tree())
	return wire


func _objectives_sent(wire: WireNet) -> Array:
	return _settings_sent(wire).filter(func(s: Dictionary) -> bool: return s.has("objectives"))


func _objective_edits(wire: WireNet) -> Array:
	var out: Array = []
	for s in wire.sent:
		if str(s[0]) == "objective_edit" and s[1] is Dictionary:
			out.append(s)
	return out


func _set_objectives_local(inches: Array, owners: Array = []) -> void:
	_ed.set_objectives_from_table_inches(inches)
	_ed.grid_container.queue_redraw()
	var world: Array = _ed.get_objectives_for_overlay()
	_main.terrain_overlay.update_objectives(world, owners)


func _has_objective(world: Array, target: Vector3) -> bool:
	for obj in world:
		if (obj as Vector3).distance_to(target) < 0.001:
			return true
	return false


func _map_text() -> String:
	var rows: Array = _ed.grid_cells.keys().map(func(c: Vector2i) -> String: return "cell %s %d" % [c, _ed.grid_cells[c]])
	rows.append_array(_ed.wall_segments.map(func(w: Dictionary) -> String:
		return "wall %s side %d %s" % [w.edge_cell, w.edge_side, w.wall_key]))
	rows.append_array(_ed.placed_objects.map(func(o: Dictionary) -> String: return "object %s %s" % [o.object_type, o.cell]))
	rows.sort()
	return "\n".join(rows)


func _layout(cell: Vector2i, terrain := 1) -> Dictionary:
	return {"table_size": [6, 4], "grid_rotation": 0.0,
		"grid_cells": {"%d,%d" % [cell.x, cell.y]: terrain}, "wall_segments": [], "placed_objects": []}


func _settings_sent(wire: WireNet) -> Array:
	var out: Array = []
	for s in wire.sent:
		if str(s[0]) != "sync_table_settings":
			continue
		var args: Array = s[1]
		if not args.is_empty() and args[0] is Dictionary:
			out.append(args[0])
	return out


func _terrain_sent(wire: WireNet) -> Array:
	var out: Array = []
	for settings in _settings_sent(wire):
		if (settings as Dictionary).has("terrain_layout"):
			out.append((settings as Dictionary)["terrain_layout"])
	return out


## The fault: as a guest the button opened the editor, a stroke and Close replaced the host's map.
func test_a_guest_never_opens_or_sends_the_map() -> void:
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	var btn: Button = _main.map_layout_btn
	assert_bool(btn.disabled).override_failure_message("the map button is usable by a guest").is_true()
	assert_str(btn.tooltip_text).is_equal(TOOLTIP)
	btn.pressed.emit()
	await Boot.settle(get_tree())
	if _ed.visible:   # the old flow: the guest opens, paints and closes
		await _paint("Ruins", Vector2i(10, 10))
		_press("Close")
		await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the guest's editor stayed open").is_false()
	assert_array(_terrain_sent(wire)).override_failure_message("a guest sent terrain_layout").is_empty()
	assert_str(MapHost.toast(_main)).is_equal(TOAST)


## The join arrives while the editor (and possibly its question) is open: it closes, nothing is sent, the notice says why.
func test_the_editor_closes_when_a_join_arrives(question: String, test_parameters := [["none"], ["clear"], ["load"]]) -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	if question == "clear":
		_press("Clear terrain")
		assert_object(_ed.get_node_or_null("ClearConfirm")).override_failure_message("Clear terrain did not ask").is_not_null()
	elif question == "load":
		_ed.load_file_dialog.file_selected.emit(MAP_FIXTURE)
		assert_object(_ed.get_node_or_null("LoadConfirm")).override_failure_message("Load did not ask").is_not_null()
	var before := _map_text()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the guest editor stayed open").is_false()
	assert_object(_ed.get_node_or_null("ClearConfirm")).override_failure_message("the clear question outlived the join").is_null()
	assert_object(_ed.get_node_or_null("LoadConfirm")).override_failure_message("the load question outlived the join").is_null()
	assert_str(MapHost.toast(_main)).override_failure_message("no notice that only the host edits the map").is_equal(TOAST)
	assert_array(_terrain_sent(wire)).override_failure_message("the closing guest sent terrain_layout").is_empty()
	assert_str(_map_text()).is_equal(before)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_array(_terrain_sent(wire)).override_failure_message("closing again sent terrain_layout").is_empty()


## A rejoin closes a plain open editor the same way (both rejoin paths).
func test_a_rejoin_closes_an_open_editor(rejoin: String, test_parameters := [["guest_reconnected"], ["host_rejoined"]]) -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	var wire := _guest_wire(false)
	_guest_peer()
	if rejoin == "guest_reconnected":
		MapHost.guest_reconnected(_main)
	else:
		MapHost.host_rejoined(_main)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the editor stayed open at %s" % rejoin).is_false()
	assert_str(MapHost.toast(_main)).is_equal(TOAST)
	assert_array(_terrain_sent(wire)).is_empty()
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_array(_terrain_sent(wire)).is_empty()


## A mission pick that is open at a rejoin keeps today's behaviour: it stays open and says nothing.
func test_a_mission_pick_open_at_a_rejoin_stays_open(kind: String, test_parameters := [["vip"], ["relic"], ["secret"], ["defender"]]) -> void:
	MapHost.set_pick(_main, kind)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).is_true()
	var wire := _guest_wire(false)
	_guest_peer()
	MapHost.guest_reconnected(_main)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the %s pick closed at the rejoin" % kind).is_true()
	assert_bool(MapHost.pick_open(_main)).is_true()
	assert_bool(_main.map_layout_btn.disabled).override_failure_message("the guest's map button is usable").is_true()
	assert_str(MapHost.toast(_main)).is_equal("")
	assert_array(_terrain_sent(wire)).is_empty()


## The four mission picks still open for a guest. A defender marker, a reload drop and a secret pick go through
## their question; the VIP pick ends by a real click in an edge band and takes its spot.
func test_the_four_mission_picks_still_reach_the_host(kind: String, test_parameters := [["vip"], ["relic"], ["secret"], ["defender"]]) -> void:
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, kind)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("a guest cannot open the %s pick" % kind).is_true()
	assert_bool(MapHost.pick_open(_main)).is_true()
	if kind == "vip":
		await _click_table_spot(10.0, -21.0)
		await Boot.settle(get_tree())
		assert_bool(MapHost.pick_open(_main)).override_failure_message("the VIP pick did not end with a real click").is_false()
		assert_bool(_ed.visible).override_failure_message("the VIP pick stayed open after the click").is_false()
		assert_array(_main.terrain_overlay.get_objectives()).override_failure_message("the VIP click set no marker").is_not_empty()
	elif kind == "defender":
		await _click(Vector2i(10, 10))
		await Boot.settle(get_tree())
		assert_array(_objective_edits(wire)).override_failure_message("the defender pick did not reach the host").is_not_empty()
	else:
		MapHost.objectives_changed(_main, [])
		await Boot.settle(get_tree())
		assert_array(_objectives_sent(wire)).override_failure_message("the %s pick sent a full objectives list from a guest" % kind).is_empty()
		assert_array(_objective_edits(wire)).override_failure_message("the %s pick sent an empty objective edit" % kind).is_empty()
	assert_array(_terrain_sent(wire)).override_failure_message("a mission pick sent terrain_layout").is_empty()


## A host that receives a terrain_layout from a peer keeps its map (no player text); the host's own is applied.
func test_a_host_ignores_a_guests_terrain_and_keeps_its_own() -> void:
	_main.network_manager.is_host = true
	var before: Dictionary = _ed.grid_cells.duplicate()
	MapHost.deliver_terrain(_main, 2, _layout(Vector2i(9, 9), 2))
	await Boot.settle(get_tree())
	assert_dict(_ed.grid_cells).override_failure_message("a guest replaced the host's map").is_equal(before)
	assert_str(MapHost.toast(_main)).is_equal("")
	MapHost.deliver_terrain(_main, 1, _layout(Vector2i(10, 10), 1))
	await Boot.settle(get_tree())
	assert_dict(_ed.grid_cells).override_failure_message("the host's own map was not applied").is_equal({Vector2i(10, 10): 1})


## Every way into and out of a room leaves the map button in the right state; offline and at the host it still opens.
func test_the_map_button_follows_every_way_in_and_out() -> void:
	var btn: Button = _main.map_layout_btn
	assert_bool(btn.disabled).is_false()
	assert_str(btn.tooltip_text).is_equal("")
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).override_failure_message("join by dialog left the button usable").is_true()
	assert_str(btn.tooltip_text).is_equal(TOOLTIP)
	MapHost.disconnect_pressed(_main)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).override_failure_message("disconnect did not give the button back").is_false()
	assert_str(btn.tooltip_text).is_equal("")
	wire = _guest_wire(false)
	_guest_peer()
	MapHost.joined_by_link(_main)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).override_failure_message("join by link left the button usable").is_true()
	MapHost.host_paused(_main)
	assert_bool(btn.disabled).override_failure_message("a paused host gave the guest editing rights").is_true()
	MapHost.reconnect_failed(_main)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).override_failure_message("a failed rejoin left the button disabled").is_false()
	assert_str(btn.tooltip_text).is_equal("")
	_offline_peer()
	wire = _guest_wire(false)
	_guest_peer()
	MapHost.joined_by_link(_main)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).is_true()
	MapHost.guest_reconnected(_main)
	assert_bool(btn.disabled).override_failure_message("a guest's rejoin gave editing rights").is_true()
	MapHost.host_rejoined(_main)
	assert_bool(btn.disabled).override_failure_message("the host's return gave the guest editing rights").is_true()
	MapHost.internet_disconnected(_main)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).override_failure_message("internet disconnect left the button disabled").is_false()
	assert_str(btn.tooltip_text).is_equal("")
	_offline_peer()
	wire = _guest_wire(true)
	MapHost.host_room_ready(_main)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).override_failure_message("hosting an own room disabled the host's map button").is_false()
	btn.pressed.emit()
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the host cannot open the map editor").is_true()
	_press("Close")
	await Boot.settle(get_tree())


## Clear Table and loading a save leave the role alone: offline usable, as a guest still disabled.
func test_clear_table_and_a_loaded_save_leave_the_role_alone() -> void:
	var btn: Button = _main.map_layout_btn
	assert_bool(btn.disabled).is_false()
	await MapHost.clear_table(_main)
	assert_bool(btn.disabled).is_false()
	assert_int(_main.save_manager.save_game(MAP_FILE)).is_equal(OK)
	assert_int(await _main.save_manager.load_game(MAP_FILE)).is_equal(OK)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).is_false()
	assert_str(btn.tooltip_text).is_equal("")
	_guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	assert_bool(btn.disabled).override_failure_message("join by dialog left the button usable").is_true()
	await MapHost.clear_table(_main)
	assert_bool(btn.disabled).override_failure_message("Clear Table gave the guest the map button").is_true()
	assert_int(await _main.save_manager.load_game(MAP_FILE)).is_equal(ERR_UNAUTHORIZED)
	assert_bool(btn.disabled).override_failure_message("loading a save gave the guest the map button").is_true()


## While a pick is open on a guest, the header and left-panel controls stay disabled and real presses change nothing.
func test_a_guest_pick_locks_the_map_controls(kind: String, test_parameters := [["vip"], ["relic"], ["secret"], ["defender"]]) -> void:
	var wire: WireNet = await _guest_pick(kind)
	var before_text := _map_text()
	var before_objs: Array = _ed.mission_objectives.duplicate()
	var before_rot: float = _ed.grid_rotation_degrees
	if kind == "defender":
		await _real_click(_ed._objectives_clear_btn)
	else:
		await _real_click(_ed.autogen_button)
		await _real_click(_ed.rotation_slider)
	await _real_click(_ed.clear_button)
	var confirm := _ed.get_node_or_null("ClearConfirm")
	if confirm != null:
		await _real_click(confirm.find_child("ConfirmClearButton", true, false) as Control)
	await _real_click(_ed.load_button)
	await _real_click(_ed.save_button)
	await Boot.settle(get_tree())
	assert_bool(_ed.save_file_dialog.visible).override_failure_message("%s opened the save dialog" % kind).is_false()
	assert_bool(_ed.load_file_dialog.visible).override_failure_message("%s opened the load dialog" % kind).is_false()
	assert_object(_ed.get_node_or_null("ClearConfirm")).override_failure_message("%s opened the clear question" % kind).is_null()
	assert_str(_map_text()).override_failure_message("%s changed the guest's terrain" % kind).is_equal(before_text)
	assert_array(_ed.mission_objectives).override_failure_message("%s changed the guest's objectives" % kind).is_equal(before_objs)
	assert_float(_ed.grid_rotation_degrees).override_failure_message("%s turned the guest's grid" % kind).is_equal(before_rot)
	assert_array(_objectives_sent(wire)).override_failure_message("%s sent objectives to the host" % kind).is_empty()
	assert_array(_terrain_sent(wire)).override_failure_message("%s sent terrain to the host" % kind).is_empty()
	_assert_controls_locked()


## On the Objectives tab, a real press on Clear does not clear the guest's markers or send them to the host.
func test_a_guest_pick_locks_the_objective_controls(kind: String, test_parameters := [["vip"], ["relic"], ["secret"]]) -> void:
	var wire: WireNet = await _guest_pick(kind, "Objectives")
	var before_text := _map_text()
	var before_objs: Array = _ed.mission_objectives.duplicate()
	await _real_click(_ed._objectives_clear_btn)
	await Boot.settle(get_tree())
	assert_array(_ed.mission_objectives).override_failure_message("%s cleared the guest's objectives" % kind).is_equal(before_objs)
	assert_str(_map_text()).override_failure_message("%s changed the guest's terrain" % kind).is_equal(before_text)
	assert_array(_objectives_sent(wire)).override_failure_message("%s sent objectives to the host" % kind).is_empty()
	_assert_controls_locked()


## The Deployment tab's controls are locked too: a real press neither toggles the zones nor opens the type menu.
func test_a_guest_pick_locks_the_deployment_controls() -> void:
	await _guest_pick("vip", "Deployment")
	var before_show: bool = _ed.show_deployment_zones
	var before_type: int = _ed.deployment_type
	await _real_click(_ed.deployment_check)
	await _real_click(_ed.deployment_type_option)
	await Boot.settle(get_tree())
	assert_bool(_ed.show_deployment_zones).override_failure_message("the guest toggled the deployment zones").is_equal(before_show)
	assert_int(_ed.deployment_type).override_failure_message("the guest changed the deployment type").is_equal(before_type)
	assert_bool(_ed.deployment_type_option.get_popup().visible).override_failure_message("the guest opened the deployment menu").is_false()
	_assert_controls_locked()


## A FileDialog open offline is hidden when the player joins as a guest, and a late file pick reaches nobody.
func test_a_guest_join_hides_an_open_file_dialog(which: String, test_parameters := [["load"], ["save"]]) -> void:
	await _open_offline()
	var button: Control = _ed.load_button if which == "load" else _ed.save_button
	await _real_click(button)
	await get_tree().process_frame
	var dialog: FileDialog = _ed.load_file_dialog if which == "load" else _ed.save_file_dialog
	assert_bool(dialog.visible).override_failure_message("the %s dialog did not open offline" % which).is_true()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the guest editor stayed open").is_false()
	assert_bool(_ed.save_file_dialog.visible).override_failure_message("the save dialog outlived the join").is_false()
	assert_bool(_ed.load_file_dialog.visible).override_failure_message("the load dialog outlived the join").is_false()
	if which == "load":
		var before := _map_text()
		_ed.load_file_dialog.file_selected.emit(MAP_FIXTURE)
		await Boot.settle(get_tree())
		assert_str(_map_text()).override_failure_message("a late file pick loaded the guest map").is_equal(before)
		assert_array(_objectives_sent(wire)).override_failure_message("a late file pick sent objectives to the host").is_empty()
		assert_array(_terrain_sent(wire)).override_failure_message("a late file pick sent terrain to the host").is_empty()


## While a guest is in a pick, a real Ctrl+Z stays out of the editor: the guest's terrain and markers do not move.
func test_a_guest_pick_blocks_editor_keys() -> void:
	var wire: WireNet = await _guest_pick("vip")
	var before := _map_text()
	await _key(KEY_Z, true)
	await Boot.settle(get_tree())
	assert_str(_map_text()).override_failure_message("a guest's Ctrl+Z changed the map").is_equal(before)
	assert_array(_objectives_sent(wire)).override_failure_message("a guest's Ctrl+Z sent objectives to the host").is_empty()


## A host closing after a grid turn sends the terrain first and the markers neutral after it; a guest ends on the same turn and places.
func test_host_close_sends_the_markers_with_the_terrain() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	var wire := _guest_wire(true)
	var host_inches: Array = _ed.mission_objectives.duplicate()
	var host_world: Array = _ed.get_objectives_for_overlay().duplicate()
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("host close left the editor open").is_false()
	var packets := _settings_sent(wire)
	var terrain_settings: Dictionary = {}
	var objectives_settings: Dictionary = {}
	for packet: Dictionary in packets:
		if packet.has("terrain_layout"):
			terrain_settings = packet
		if packet.has("objectives"):
			objectives_settings = packet
	assert_bool(not terrain_settings.is_empty()).override_failure_message("host close sent no terrain_layout").is_true()
	assert_bool(not objectives_settings.is_empty()).override_failure_message("host close sent no markers after the terrain").is_true()
	var sent_objectives: Array = objectives_settings.get("objectives", [])
	assert_int(sent_objectives.size()).override_failure_message("host close sent %d markers" % sent_objectives.size()).is_equal(1)
	if sent_objectives.size() == 1:
		var wire_obj: Array = sent_objectives[0]
		var want: Vector3 = host_world[0]
		assert_int(wire_obj.size()).override_failure_message("host close sent no neutral owner").is_equal(4)
		assert_float(float(wire_obj[0])).is_equal_approx(want.x, 0.0001)
		assert_float(float(wire_obj[2])).is_equal_approx(want.z, 0.0001)
		if wire_obj.size() == 4:
			assert_int(int(wire_obj[3])).override_failure_message("host close sent a held marker").is_equal(0)
	var shown: Array = _main.terrain_overlay.get_objectives()
	assert_bool(_has_objective(shown, host_world[0])).override_failure_message("host close moved the host marker").is_true()

	# The guest still holds the old map and turn; the close's packets put its marker where the host has it.
	wire.is_host = false
	_ed.apply_synced_layout({}, [], [], 0.0, Vector2(6, 4))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay())
	for packet: Dictionary in packets:
		MapHost.remote_table_settings(_main, packet)
	await Boot.settle(get_tree())
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the guest kept the old grid turn").is_equal_approx(30.0, 0.001)
	assert_int(_ed.mission_objectives.size()).override_failure_message("the guest lost the marker").is_equal(1)
	if _ed.mission_objectives.size() == 1:
		assert_vector(_ed.mission_objectives[0]).override_failure_message("the guest moved the marker in its editor").is_equal_approx(host_inches[0], Vector2.ONE * 0.0001)
	var guest_world: Array = _main.terrain_overlay.get_objectives()
	assert_int(guest_world.size()).override_failure_message("the guest view lost the marker").is_equal(1)
	if guest_world.size() == 1:
		assert_bool((guest_world[0] as Vector3).is_equal_approx(host_world[0])).override_failure_message("the guest view moved the marker").is_true()


func _marker_state(kind: String) -> Dictionary:
	match kind:
		"carried_relic": return {"secret": "relic", "revealed": true, "carried_by": "carrier"}
		"spent_trap": return {"secret": "trap", "revealed": true, "carried_by": "", "destroyed": true}
		"dropped_relic": return {"secret": "relic", "revealed": true, "carried_by": ""}
		"spent_empty": return {"secret": "", "revealed": true, "carried_by": "", "destroyed": true}
	return {}


func _assert_marker_visibility(who: String, hidden: bool) -> void:
	var overlay: Node = _main.terrain_overlay
	assert_int(overlay.objective_meshes.size()).override_failure_message("%s lost the marker" % who).is_equal(1)
	if overlay.objective_meshes.size() == 1:
		assert_bool(overlay.objective_meshes[0].visible).override_failure_message("%s showed the wrong token state" % who).is_equal(not hidden)
		assert_bool(overlay.objective_ring_meshes[0].visible).override_failure_message("%s showed the wrong ring state" % who).is_equal(not hidden)


## An in-play open (markers already in play) closes leaving the markers alone: no rebuild, no marker packet, owners and
## positions stay.
func test_a_close_while_markers_are_in_play_leaves_both_tables_alone() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var host_before: Vector3 = _ed.get_objectives_for_overlay()[0]
	_main.terrain_overlay.update_objectives([host_before], [0])
	_main.terrain_overlay.set_objective_owner(0, 2)
	await _open_offline()
	var wire := _guest_wire(true)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var close_settings: Dictionary = _settings_sent(wire)[0]
	assert_bool(close_settings.has("objectives")).override_failure_message("an in-play close sent markers").is_false()
	assert_int(_main.terrain_overlay.get_objective_owner(0)).override_failure_message("an in-play close dropped the host owner").is_equal(2)
	assert_bool((_main.terrain_overlay.get_objectives()[0] as Vector3).is_equal_approx(host_before)).override_failure_message("an in-play close moved the host marker").is_true()

	_ed.apply_synced_layout({}, [], [], 30.0, Vector2(6, 4))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [2])
	var guest_before: Vector3 = _main.terrain_overlay.get_objectives()[0]
	wire.is_host = false
	MapHost.remote_table_settings(_main, close_settings)
	await Boot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objective_owner(0)).override_failure_message("the guest lost its owner on an in-play close").is_equal(2)
	assert_bool((_main.terrain_overlay.get_objectives()[0] as Vector3).is_equal_approx(guest_before)).override_failure_message("the guest marker moved on an in-play close").is_true()


## A live marker publish followed by a turn back sends the final positions on close.
func test_turning_back_after_a_live_marker_publish_sends_the_final_positions() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	var wire := _guest_wire(true)
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	MapHost.objectives_changed(_main, _ed.mission_objectives)
	await Boot.settle(get_tree())
	var turned: Vector3 = _ed.get_objectives_for_overlay()[0]
	_ed.rotation_slider.value = 0.0
	await get_tree().process_frame
	var host_final: Vector3 = _ed.get_objectives_for_overlay()[0]
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the test did not turn the grid back").is_equal(0.0)
	assert_bool(host_final.is_equal_approx(turned)).override_failure_message("turning the grid back moved the marker").is_true()
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var close_settings: Dictionary = _settings_sent(wire)[-1]
	var sent: Array = close_settings.get("objectives", [])
	assert_int(sent.size()).override_failure_message("the close after a turn back sent no markers").is_equal(1)
	if sent.size() == 1:
		var item: Array = sent[0] as Array
		assert_int(item.size()).override_failure_message("the close packet carries a neutral owner").is_equal(4)
		if item.size() == 4:
			assert_int(int(item[3])).override_failure_message("the close packet kept an owner").is_equal(0)

	_ed.apply_synced_layout({}, [], [], 30.0, Vector2(6, 4))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives([turned])
	wire.is_host = false
	MapHost.remote_table_settings(_main, close_settings)
	await Boot.settle(get_tree())
	assert_bool((_main.terrain_overlay.get_objectives()[0] as Vector3).is_equal_approx(host_final)).override_failure_message("the guest kept the old turned position").is_true()


func _assert_markers_on_table(world: Array, why: String) -> void:
	var shown: Array = _main.terrain_overlay.get_objectives()
	assert_int(shown.size()).override_failure_message("%s: marker count %d" % [why, shown.size()]).is_equal(world.size())
	for i in range(mini(shown.size(), world.size())):
		assert_bool((shown[i] as Vector3).is_equal_approx(world[i] as Vector3)).override_failure_message(
			"%s: marker %d moved from %s to %s" % [why, i, str(world[i]), str(shown[i])]).is_true()


## Turning the grid without touching the markers keeps them on their table place: on the editor's drawing,
## through open and close untouched, with one piece placed, and with one Undo.
func test_turning_the_grid_leaves_the_markers_on_the_table() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0), Vector2(-14.0, 8.0)])
	_ed._update_objectives_status()
	var before: Array = _ed.get_objectives_for_overlay().duplicate()
	_main.terrain_overlay.update_objectives(before)
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	var drawn: Array = _ed.get_objectives_for_overlay()
	for i in range(before.size()):
		assert_bool((drawn[i] as Vector3).is_equal_approx(before[i] as Vector3)).override_failure_message(
			"the turn moved marker %d on the editor's drawing" % i).is_true()
		var grid_inch: Vector2 = _ed.table_to_grid_inches(_ed.mission_objectives[i])
		assert_float(grid_inch.distance_to(_ed._relic_world_to_inch(before[i] as Vector3))).override_failure_message(
			"the drawing frame of marker %d disagrees with the table" % i).is_less(0.001)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	_assert_markers_on_table(before, "turn and close")
	MapHost.open_map(_main)
	await Boot.settle(get_tree())
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	_assert_markers_on_table(before, "reopen and close untouched")
	MapHost.open_map(_main)
	await Boot.settle(get_tree())
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	_assert_markers_on_table(before, "one piece placed")
	MapHost.open_map(_main)
	await Boot.settle(get_tree())
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	_ed.undo()
	await get_tree().process_frame
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	_assert_markers_on_table(before, "one Undo")


## A click on the turned grid places the marker at the clicked table spot (the one frame change there and back).
func test_a_click_on_the_turned_grid_places_the_marker_at_the_clicked_table_spot() -> void:
	await _open_offline()
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	_ed._objectives_toggle_btn.button_pressed = true
	var grid_inch := Vector2(57.0, 51.0)
	var spot_in: Vector2 = _ed.grid_to_table_inches(grid_inch)
	var at: Vector2 = (_ed.grid_container as Control).get_global_transform() * _ed._inch_to_screen_pos(grid_inch)
	_point_at(at)
	Boot.click_canvas(_main.get_viewport(), at, true)
	Boot.click_canvas(_main.get_viewport(), at, false)
	await get_tree().process_frame
	var world: Array = _ed.get_objectives_for_overlay()
	assert_int(world.size()).override_failure_message("the click on the turned grid placed %d markers" % world.size()).is_equal(1)
	if world.size() == 1:
		assert_bool((world[0] as Vector3).is_equal_approx(Vector3(spot_in.x * 0.0254, 0.0, spot_in.y * 0.0254))).override_failure_message(
			"the click on the turned grid placed %s, expected %s in" % [str(world[0]), str(spot_in)]).is_true()


## A close after an in-play open (markers already in play) keeps each marker state as it stands, on both tables,
## without rebuilding.
func test_a_close_keeps_each_marker_state_as_it_stands_on_both_tables(kind: String, test_parameters := [["carried_relic"], ["spent_trap"], ["dropped_relic"], ["spent_empty"]]) -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	SoloController.mission_markers = [_marker_state(kind)]
	var hidden: bool = kind != "dropped_relic"
	var host_before: Vector3 = _ed.get_objectives_for_overlay()[0]
	_main.terrain_overlay.update_objectives([host_before], [0])
	_main.terrain_overlay.set_objective_carried(0, hidden)
	await _open_offline()
	var wire := _guest_wire(true)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var close_settings: Dictionary = _settings_sent(wire)[0]
	assert_bool(close_settings.has("objectives")).override_failure_message("%s: an in-play close sent markers" % kind).is_false()
	_assert_marker_visibility("%s host after close" % kind, hidden)
	assert_bool((_main.terrain_overlay.get_objectives()[0] as Vector3).is_equal_approx(host_before)).override_failure_message("%s: host marker moved" % kind).is_true()

	_ed.apply_synced_layout({}, [], [], 30.0, Vector2(6, 4))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [0])
	_main.terrain_overlay.set_objective_carried(0, hidden)
	wire.is_host = false
	MapHost.remote_table_settings(_main, close_settings)
	await Boot.settle(get_tree())
	_assert_marker_visibility("%s guest after close" % kind, hidden)


## Removing a spent marker in play leaves the survivor visible at both tables with stale metadata still there.
func test_removing_a_spent_marker_keeps_the_surviving_marker_visible_on_both_tables() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0), Vector2(24.0, 12.0)])
	_ed._update_objectives_status()
	SoloController.mission_markers = [_marker_state("spent_trap"), {"secret": "relic", "revealed": false, "carried_by": ""}]
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [0, 0])
	_main.terrain_overlay.set_objective_carried(0, true)
	var wire := _guest_wire(true)
	var before: Array = _ed.get_objectives_for_overlay().duplicate()
	var survivor_inches := Vector2((before[1] as Vector3).x, (before[1] as Vector3).z) / 0.0254
	var spent_inches := Vector2((before[0] as Vector3).x, (before[0] as Vector3).z) / 0.0254
	_ed.set_objectives_from_table_inches([survivor_inches])
	_ed._update_objectives_status()
	MapHost.objectives_changed(_main, _ed.mission_objectives)
	await Boot.settle(get_tree())
	var published := _settings_sent(wire)
	assert_int(published.size()).override_failure_message("the live removal sent no settings").is_greater(0)
	var live_settings: Dictionary = published[-1] if not published.is_empty() else {}
	assert_bool((_main.terrain_overlay.get_objectives()[0] as Vector3).is_equal_approx(before[1])).override_failure_message("the host survivor moved").is_true()
	_assert_marker_visibility("host survivor", false)

	_ed.set_objectives_from_table_inches([spent_inches, survivor_inches])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(before, [0, 0])
	_main.terrain_overlay.set_objective_carried(0, true)
	wire.is_host = false
	MapHost.remote_table_settings(_main, live_settings)
	await Boot.settle(get_tree())
	assert_bool((_main.terrain_overlay.get_objectives()[0] as Vector3).is_equal_approx(before[1])).override_failure_message("the guest survivor moved").is_true()
	_assert_marker_visibility("guest survivor", false)


## Rotation is locked in play and asked again on the next opening; Undo in the locked editor leaves the grid alone.
func test_rotation_locks_in_play_and_unlocks_on_a_fresh_table() -> void:
	await _open_offline()
	assert_bool(_ed.rotation_slider.editable).override_failure_message("the fresh table locked rotation").is_true()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 6.0)])
	_ed._update_objectives_status()
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	await _open_offline()
	assert_bool(_ed.rotation_slider.editable).override_failure_message("the in-play rotation slider is enabled").is_false()
	assert_str(_ed.rotation_label.text).override_failure_message("the locked row does not say why").is_equal("The grid turns only before the battle.")
	_ed.rotation_slider.value = 0.0
	await get_tree().process_frame
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the slider turned the grid in play").is_equal_approx(30.0, 0.001)
	_ed.undo()
	assert_float(_ed.grid_rotation_degrees).override_failure_message("Undo turned the grid in play").is_equal_approx(30.0, 0.001)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	await Boot.settle(get_tree())
	await _open_offline()
	assert_bool(_ed.rotation_slider.editable).override_failure_message("the fresh table kept the lock").is_true()
	assert_str(_ed.rotation_label.text).override_failure_message("the unlocked label kept the lock sentence").is_equal("Grid Rotation: 30°")


## When the battle begins while the editor is open, the normal close runs first and the phase change goes on after it.
func test_the_battle_start_closes_an_open_editor_through_the_normal_close() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [0])
	var wire := _guest_wire(true)
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the battle start left the editor open").is_false()
	assert_int(_terrain_sent(wire).size()).override_failure_message("the normal close sent no terrain").is_equal(1)
	assert_int(_objectives_sent(wire).size()).override_failure_message("the normal close sent no neutral marker list").is_equal(1)


## The relic pick is asked in play: the locked grid keeps its drop centre intact.
func test_a_relic_pick_in_play_cannot_turn_the_grid() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "relic")
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the relic pick did not open the editor").is_true()
	assert_bool(_ed.rotation_slider.editable).override_failure_message("the relic pick in play can turn the grid").is_false()
	assert_str(_ed.rotation_label.text).override_failure_message("the relic pick does not say why the grid is locked").is_equal("The grid turns only before the battle.")
	var before: float = _ed.grid_rotation_degrees
	var centre: Vector2 = _ed.relic_drop_centre
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the relic pick turned the grid").is_equal_approx(before, 0.001)
	assert_vector(_ed.relic_drop_centre).override_failure_message("the relic pick lost the drop point it began with").is_equal_approx(centre, Vector2.ONE * 0.0001)

## A mission pick owns the map: the history keys leave the host's map and markers alone.
func test_a_mission_pick_blocks_history_keys(kind: String, test_parameters := [["vip"], ["relic"], ["secret"], ["defender"]]) -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	_ed.undo()
	var wire := _guest_wire(true)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var before_text := _map_text()
	var before_rot: float = _ed.grid_rotation_degrees
	var before_objs: Array = _ed.mission_objectives.duplicate()
	var terrain_before := _terrain_sent(wire).size()
	var objectives_before := _objectives_sent(wire).size()
	MapHost.set_pick(_main, kind)
	await Boot.settle(get_tree())
	await _key(KEY_Z, true)
	await _key(KEY_Y, true)
	await _key(KEY_Z, true, true)
	await Boot.settle(get_tree())
	assert_str(_map_text()).override_failure_message("%s: history keys changed the host terrain" % kind).is_equal(before_text)
	assert_float(_ed.grid_rotation_degrees).override_failure_message("%s: history keys turned the host grid" % kind).is_equal(before_rot)
	assert_array(_ed.mission_objectives).override_failure_message("%s: history keys changed the host markers" % kind).is_equal(before_objs)
	assert_bool(MapHost.pick_open(_main)).override_failure_message("%s: history keys closed the pick" % kind).is_true()
	assert_int(_terrain_sent(wire).size()).override_failure_message("%s: history keys sent terrain" % kind).is_equal(terrain_before)
	assert_int(_objectives_sent(wire).size()).override_failure_message("%s: history keys sent objectives" % kind).is_equal(objectives_before)


## While a guest is in a pick, a real right click neither removes a wall nor reaches the host.
func test_a_guest_pick_blocks_right_click() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.add_wall_segment(Vector2i(10, 10), 0, TerrainPrefabs.PROC_WALL_KEY)
	_press("ModeWallsButton")
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "vip")
	await Boot.settle(get_tree())
	var before := _map_text()
	assert_str(before).override_failure_message("the test wall was not placed").contains("wall")
	var at := _edge_spot(Vector2i(10, 10), 0)
	_point_at(at)
	assert_that(_ed._get_edge_at_screen_pos(at)).override_failure_message("the mouse is not over the wall edge").is_equal(Vector3i(10, 10, 0))
	await _right_click_at(at)
	await Boot.settle(get_tree())
	assert_str(_map_text()).override_failure_message("a guest's right click removed the wall").is_equal(before)
	assert_array(_objectives_sent(wire)).override_failure_message("a guest's right click sent objectives to the host").is_empty()


## The guest lock leaves the view and the way out alone: zoom, middle-button pan and Close still work.
func test_a_guest_pick_still_zooms_pans_and_closes() -> void:
	await _guest_pick("vip")
	var at := _spot(Vector2i(10, 10))
	var before_zoom: float = _ed.zoom_level
	await _wheel_at(at, true)
	assert_float(_ed.zoom_level).override_failure_message("a guest cannot zoom in the pick").is_greater(before_zoom)
	var before_pan: Vector2 = _ed.pan_offset
	await _middle_drag(at, Vector2(40, 0))
	assert_bool(_ed.pan_offset.is_equal_approx(before_pan)).override_failure_message("a guest cannot pan the pick").is_false()
	await _real_click(_ed.close_button)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("a guest cannot close the pick").is_false()
	assert_bool(MapHost.pick_open(_main)).override_failure_message("closing the pick left it open").is_false()


## Ending the room gives the host/offline controls their states and tooltips back.
func test_the_guest_lock_ends_with_the_role() -> void:
	await _open_offline()
	var snapshot: Array = []
	for c: Control in [_ed.save_button, _ed.load_button, _ed.clear_button, _ed.close_button] + _left_controls():
		var locked := _is_locked(c)
		snapshot.append({"control": c, "locked": locked, "tooltip": c.tooltip_text})
	_guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "vip")
	await Boot.settle(get_tree())
	_assert_controls_locked()
	MapHost.drop_open_choices(_main)
	MapHost.disconnect_pressed(_main)
	await Boot.settle(get_tree())
	for entry: Dictionary in snapshot:
		var c: Control = entry["control"]
		assert_bool(_is_locked(c)).override_failure_message("%s stayed disabled after the role ended" % c.name).is_equal(bool(entry["locked"]))
		assert_str(c.tooltip_text).override_failure_message("%s kept the guest notice" % c.name).is_equal(str(entry["tooltip"]))


## The defender pick itself still works for a guest: a real map click places a marker and tells the host.
func test_a_guest_defender_pick_still_places_a_marker() -> void:
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "defender")
	await Boot.settle(get_tree())
	var before: int = _ed.mission_objectives.size()
	await _click(Vector2i(10, 10))
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("the guest defender pick placed no marker").is_equal(before + 1)
	var edits := _objective_edits(wire)
	assert_int(edits.size()).override_failure_message("the defender pick did not send one edit").is_equal(1)
	assert_int(int(edits[0][2])).override_failure_message("the edit did not go to the host only").is_equal(1)
	var edit: Dictionary = edits[0][1]
	assert_int((edit.get("add", []) as Array).size()).is_equal(1)
	assert_array(edit.get("remove", [])).is_empty()
	assert_array(_objectives_sent(wire)).override_failure_message("the guest sent a full objectives list").is_empty()


## A guest's defender marker stays on both tables through a rejoin: the host keeps it in its editor too.
func test_a_guest_defender_marker_survives_a_rejoin_on_both_tables() -> void:
	await _open_offline()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "defender")
	await Boot.settle(get_tree())
	await _click(Vector2i(8, 8))
	await Boot.settle(get_tree())
	var edits := _objective_edits(wire)
	assert_int(edits.size()).override_failure_message("the guest defender pick sent no edit").is_equal(1)
	var edit: Dictionary = edits[0][1]
	assert_int((edit.get("add", []) as Array).size()).is_equal(1)
	assert_array(_objectives_sent(wire)).override_failure_message("the guest sent a full objectives list").is_empty()
	var guest_obj: Vector3 = _main.terrain_overlay.get_objectives()[0]

	_set_objectives_local([])
	wire.is_host = true
	var lists_before := _objectives_sent(wire).size()
	MapHost.deliver_objective_edit(_main, 2, edit)
	await Boot.settle(get_tree())
	assert_int(_objectives_sent(wire).size() - lists_before).override_failure_message("the host did not send one full list after the edit").is_equal(1)
	assert_int(_ed.mission_objectives.size()).override_failure_message("the host editor did not keep the guest's marker").is_equal(1)
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("the host view lost the guest's marker").is_equal(1)

	var table: Dictionary = _main.save_manager._serialize_table()
	var host_objs: Array = table.get("mission_objectives", [])
	assert_int(host_objs.size()).override_failure_message("the host's rejoin state has no marker").is_equal(1)

	_set_objectives_local([])
	wire.is_host = false
	_main.save_manager._deserialize_table(table)
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("the rejoin lost the marker in the guest editor").is_equal(1)
	var guest_after: Array = _main.terrain_overlay.get_objectives()
	assert_int(guest_after.size()).override_failure_message("the rejoin lost the marker on the guest table").is_equal(1)
	if not guest_after.is_empty():
		assert_bool((guest_after[0] as Vector3).is_equal_approx(guest_obj)).override_failure_message("the rejoin moved the marker").is_true()


## A host marker added during a guest pick survives the guest's next click: both tables, the save and a rejoin hold A, B and C.
func test_a_host_marker_added_during_a_guest_pick_survives_the_next_guest_click() -> void:
	await _open_offline()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "defender")
	await Boot.settle(get_tree())
	await _click(Vector2i(8, 8))
	await Boot.settle(get_tree())
	var a_world: Vector3 = _main.terrain_overlay.get_objectives()[0]
	var a_in := Vector2(a_world.x, a_world.z) / 0.0254

	# Host has A and adds B; its [A, B] packet is delayed.
	_set_objectives_local([a_in])
	wire.is_host = true
	var b_in := Vector2(1.5, 1.5)
	_ed.set_objectives_from_table_inches([a_in, b_in])
	_ed.grid_container.queue_redraw()
	MapHost.objectives_changed(_main, _ed.mission_objectives)
	await Boot.settle(get_tree())
	var host_packets := _objectives_sent(wire)
	assert_array(host_packets).override_failure_message("the host did not send A and B").is_not_empty()
	var host_packet: Array = (host_packets.back() as Dictionary)["objectives"]
	assert_int(host_packet.size()).is_equal(2)
	var b_world: Vector3 = _main.terrain_overlay.get_objectives()[1]

	# The guest still has only A (the delayed host packet has not arrived), and clicks C.
	wire.is_host = false
	_set_objectives_local([a_in])
	var edits_before := _objective_edits(wire).size()
	var lists_before := _objectives_sent(wire).size()
	await _click(Vector2i(16, 8))
	await Boot.settle(get_tree())
	assert_int(_objective_edits(wire).size() - edits_before).override_failure_message("the guest click sent no edit").is_equal(1)
	assert_int(_objectives_sent(wire).size() - lists_before).override_failure_message("the guest click sent a full list").is_equal(0)
	var guest_edit: Dictionary = _objective_edits(wire).back()[1]
	assert_int((guest_edit.get("add", []) as Array).size()).is_equal(1)
	assert_array(guest_edit.get("remove", [])).is_empty()
	assert_int(_ed.mission_objectives.size()).override_failure_message("the guest did not see C at once").is_equal(2)
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(2)
	var c_world: Vector3 = _main.terrain_overlay.get_objectives().back()

	# Host still holds A and B; it applies the guest's edit and sends A, B, C.
	wire.is_host = true
	_set_objectives_local([a_in, b_in])
	var host_lists_before := _objectives_sent(wire).size()
	var host_edits_before := _objective_edits(wire).size()
	MapHost.deliver_objective_edit(_main, 2, guest_edit)
	await Boot.settle(get_tree())
	assert_int(_objectives_sent(wire).size() - host_lists_before).override_failure_message("the host did not send one full list after the edit").is_equal(1)
	assert_int(_objective_edits(wire).size() - host_edits_before).override_failure_message("the host echoed the edit").is_equal(0)
	assert_int(_ed.mission_objectives.size()).override_failure_message("the host editor lost a marker after the guest's edit").is_equal(3)
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("the host view lost a marker after the guest's edit").is_equal(3)
	var host_world: Array = _main.terrain_overlay.get_objectives()
	assert_bool(_has_objective(host_world, a_world)).override_failure_message("the host lost A").is_true()
	assert_bool(_has_objective(host_world, b_world)).override_failure_message("the host lost B").is_true()
	assert_bool(_has_objective(host_world, c_world)).override_failure_message("the host lost C").is_true()
	var host_follow_packet: Array = (_objectives_sent(wire).back() as Dictionary)["objectives"]
	assert_int(host_follow_packet.size()).is_equal(3)
	var host_table: Dictionary = _main.save_manager._serialize_table()
	assert_int((host_table.get("mission_objectives", []) as Array).size()).override_failure_message("the host save lost a marker").is_equal(3)

	# The delayed [A, B] then the host's [A, B, C] leave the guest with A, B, C and no echo.
	wire.is_host = false
	_set_objectives_local([a_in])
	var guest_lists_before := _objectives_sent(wire).size()
	var guest_edits_before := _objective_edits(wire).size()
	MapHost.deliver_objectives(_main, 1, host_packet)
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("the delayed host packet did not reach the guest").is_equal(2)
	MapHost.deliver_objectives(_main, 1, host_follow_packet)
	await Boot.settle(get_tree())
	assert_int(_objectives_sent(wire).size() - guest_lists_before).override_failure_message("the guest echoed the host list").is_equal(0)
	assert_int(_objective_edits(wire).size() - guest_edits_before).override_failure_message("the guest echoed an edit").is_equal(0)
	assert_int(_ed.mission_objectives.size()).override_failure_message("the guest table lost a marker").is_equal(3)
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("the guest view lost a marker").is_equal(3)
	var guest_world: Array = _main.terrain_overlay.get_objectives()
	assert_bool(_has_objective(guest_world, a_world)).override_failure_message("the guest lost A").is_true()
	assert_bool(_has_objective(guest_world, b_world)).override_failure_message("the guest lost B").is_true()
	assert_bool(_has_objective(guest_world, c_world)).override_failure_message("the guest lost C").is_true()
	var table: Dictionary = _main.save_manager._serialize_table()
	assert_int((table.get("mission_objectives", []) as Array).size()).override_failure_message("the save lost a marker").is_equal(3)
	_set_objectives_local([])
	_main.save_manager._deserialize_table(table)
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("the rejoin lost a marker").is_equal(3)
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("the rejoin lost a marker on the table").is_equal(3)


## A guest removing A while the host adds B keeps B and removes A on both tables.
func test_a_guest_removing_a_marker_keeps_a_host_marker_added_at_the_same_time() -> void:
	await _open_offline()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "defender")
	await Boot.settle(get_tree())
	await _click(Vector2i(8, 8))
	await Boot.settle(get_tree())
	var a_world: Vector3 = _main.terrain_overlay.get_objectives()[0]
	var a_in := Vector2(a_world.x, a_world.z) / 0.0254

	# Host has A and adds B; its [A, B] packet is delayed.
	_set_objectives_local([a_in])
	wire.is_host = true
	var b_in := Vector2(1.5, 1.5)
	_ed.set_objectives_from_table_inches([a_in, b_in])
	_ed.grid_container.queue_redraw()
	MapHost.objectives_changed(_main, _ed.mission_objectives)
	await Boot.settle(get_tree())
	var host_packet: Array = (_objectives_sent(wire).back() as Dictionary)["objectives"]
	assert_int(host_packet.size()).is_equal(2)
	var b_world: Vector3 = _main.terrain_overlay.get_objectives()[1]

	# The guest still has only A and removes it.
	wire.is_host = false
	_set_objectives_local([a_in])
	var edits_before := _objective_edits(wire).size()
	await _click(Vector2i(8, 8))
	await Boot.settle(get_tree())
	var edits := _objective_edits(wire)
	assert_int(edits.size() - edits_before).override_failure_message("the guest removal sent no edit").is_equal(1)
	var edit: Dictionary = edits.back()[1]
	assert_array(edit.get("add", [])).is_empty()
	assert_int((edit.get("remove", []) as Array).size()).is_equal(1)
	assert_int(_ed.mission_objectives.size()).override_failure_message("the guest did not remove A at once").is_equal(0)

	# Host still holds A and B; applying the remove leaves only B and broadcasts it.
	wire.is_host = true
	_set_objectives_local([a_in, b_in])
	MapHost.deliver_objective_edit(_main, 2, edit)
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("the host did not remove A").is_equal(1)
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(1)
	var host_world: Array = _main.terrain_overlay.get_objectives()
	assert_bool(_has_objective(host_world, b_world)).override_failure_message("the host lost B").is_true()
	assert_bool(_has_objective(host_world, a_world)).override_failure_message("the host kept A").is_false()
	var host_follow: Array = (_objectives_sent(wire).back() as Dictionary)["objectives"]
	assert_int(host_follow.size()).is_equal(1)

	# The delayed [A, B] then the host's [B] leave the guest with only B.
	wire.is_host = false
	_set_objectives_local([a_in])
	MapHost.deliver_objectives(_main, 1, host_packet)
	MapHost.deliver_objectives(_main, 1, host_follow)
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("the guest kept A or lost B").is_equal(1)
	var guest_world: Array = _main.terrain_overlay.get_objectives()
	assert_bool(_has_objective(guest_world, b_world)).override_failure_message("the guest lost B").is_true()
	assert_bool(_has_objective(guest_world, a_world)).override_failure_message("the guest kept A").is_false()


## A full objectives list from a guest, empty or not, is dropped at the network door and wipes nothing.
func test_an_empty_objectives_list_from_a_guest_wipes_nothing() -> void:
	await _open_offline()
	_set_objectives_local([Vector2(-10.0, 0.0), Vector2(10.0, 0.0)])
	var wire := _guest_wire(true)
	var lists_before := _objectives_sent(wire).size()
	MapHost.deliver_objectives(_main, 2, [])
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("a guest's empty list wiped the host editor").is_equal(2)
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("a guest's empty list wiped the host view").is_equal(2)
	MapHost.deliver_objectives(_main, 2, [[1.0, 0.0, 2.0, 0]])
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("a guest's list replaced the host editor").is_equal(2)
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("a guest's list replaced the host view").is_equal(2)
	assert_int(_objectives_sent(wire).size() - lists_before).override_failure_message("the host echoed a dropped list").is_equal(0)


## An unfinished custom-zone drawing ends when the editor closes or the player becomes a guest: the defender click
## places a marker and reaches the host; neither vertex list changes.
func test_a_guest_defender_marker_does_not_continue_an_unfinished_zone_drawing() -> void:
	await _open_offline()
	_ed._on_deployment_type_selected(2)
	_ed.point_symmetry_enabled = true
	_press("Start Drawing")
	await Boot.settle(get_tree())
	assert_bool(_ed.custom_zone_editing).override_failure_message("the custom zone drawing did not start").is_true()
	_press("Close")
	await Boot.settle(get_tree())
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "defender")
	await Boot.settle(get_tree())
	var p1_before: Array = _ed.custom_zone_vertices_p1.duplicate()
	var p2_before: Array = _ed.custom_zone_vertices_p2.duplicate()
	var before: int = _ed.mission_objectives.size()
	await _click(Vector2i(10, 10))
	await Boot.settle(get_tree())
	assert_int(_ed.mission_objectives.size()).override_failure_message("the guest defender pick placed no marker").is_greater(before)
	assert_array(_ed.custom_zone_vertices_p1).override_failure_message("the defender click drew a P1 zone vertex").is_equal(p1_before)
	assert_array(_ed.custom_zone_vertices_p2).override_failure_message("the defender click drew a P2 zone vertex").is_equal(p2_before)
	assert_array(_objective_edits(wire)).override_failure_message("the defender pick did not reach the host").is_not_empty()


## A Clear or Load question open when the player joins is closed even while the editor is hidden, and its Yes
## does nothing for a guest.
func test_a_question_open_at_a_hidden_join_closes_and_its_yes_does_nothing(question: String, test_parameters := [["clear"], ["load"]]) -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	if question == "clear":
		_press("Clear terrain")
	else:
		_ed.load_file_dialog.file_selected.emit(MAP_FIXTURE)
	await get_tree().process_frame
	var node_name := "ClearConfirm" if question == "clear" else "LoadConfirm"
	var yes_name := "ConfirmClearButton" if question == "clear" else "ConfirmLoadButton"
	var asked := _ed.get_node_or_null(node_name)
	assert_object(asked).override_failure_message("the %s question did not open" % question).is_not_null()
	var yes: Button = null
	if asked != null:
		yes = asked.find_child(yes_name, true, false) as Button
	_press("Close")
	await Boot.settle(get_tree())
	var before := _map_text()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	if is_instance_valid(yes):
		yes.pressed.emit()
	await Boot.settle(get_tree())
	assert_object(_ed.get_node_or_null("ClearConfirm")).override_failure_message("the clear question outlived the join").is_null()
	assert_object(_ed.get_node_or_null("LoadConfirm")).override_failure_message("the load question outlived the join").is_null()
	assert_str(_map_text()).override_failure_message("the %s Yes changed the guest map" % question).is_equal(before)
	assert_array(_terrain_sent(wire)).override_failure_message("the %s question sent terrain_layout" % question).is_empty()


## A question open at a join is closed even when a mission pick keeps the editor open.
func test_a_question_open_at_a_join_closes_while_a_pick_stays_open() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_press("Clear terrain")
	assert_object(_ed.get_node_or_null("ClearConfirm")).is_not_null()
	MapHost.set_pick(_main, "vip")
	await Boot.settle(get_tree())
	assert_bool(MapHost.pick_open(_main)).is_true()
	var before := _map_text()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	assert_object(_ed.get_node_or_null("ClearConfirm")).override_failure_message("the clear question outlived the join").is_null()
	assert_bool(MapHost.pick_open(_main)).override_failure_message("the join closed the VIP pick").is_true()
	assert_bool(_ed.visible).override_failure_message("the join hid the editor during the VIP pick").is_true()
	assert_str(_map_text()).override_failure_message("the join changed the guest map").is_equal(before)
	assert_array(_terrain_sent(wire)).override_failure_message("the join sent terrain_layout").is_empty()


## A forced guest close leaves the 3D view as the host sent it, not the guest editor's own map or objectives.
func test_a_forced_guest_close_leaves_the_host_view_alone() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(6, 6)])
	_ed._update_objectives_status()
	MapHost.deliver_terrain(_main, 1, _layout(Vector2i(2, 2), 2))
	MapHost.deliver_objectives(_main, 1, [[1.0, 0.0, 2.0, 0]])
	await Boot.settle(get_tree())
	var overlay_cells: Dictionary = _main.terrain_overlay.grid_cells.duplicate(true)
	var overlay_objs: Array = _main.terrain_overlay.get_objectives().duplicate()
	assert_bool(not overlay_objs.is_empty()).override_failure_message("the host objective did not reach the view").is_true()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	assert_dict(_main.terrain_overlay.grid_cells).override_failure_message("the forced close changed the guest view's terrain").is_equal(overlay_cells)
	assert_array(_main.terrain_overlay.get_objectives()).override_failure_message("the forced close changed the guest view's objectives").is_equal(overlay_objs)
	assert_array(_terrain_sent(wire)).override_failure_message("the forced close sent terrain_layout").is_empty()


## A guest removal written for the old table does not touch the marker and holder of the save the host loaded.
func test_a_guest_removal_for_an_old_table_leaves_the_loaded_marker_and_holder() -> void:
	await _open_offline()
	var wire := _guest_wire(true)
	wire.table_number.open_room()
	var old_number := wire.table_number.wire()
	var a_in := Vector2.ZERO
	_set_objectives_local([a_in], [1])
	var a_world: Vector3 = _main.terrain_overlay.get_objectives()[0]
	assert_int(_main.terrain_overlay.get_objective_owners()[0]).override_failure_message("the host marker has no holder").is_equal(1)
	assert_int(_main.save_manager.save_game(MAP_FILE)).is_equal(OK)
	assert_int(await _main.save_manager.load_game(MAP_FILE)).is_equal(OK)
	await Boot.settle(get_tree())
	assert_bool(wire.table_number.wire() != old_number).override_failure_message("the host load did not raise the table number").is_true()
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("the load lost the marker").is_equal(1)
	assert_int(_main.terrain_overlay.get_objective_owners()[0]).override_failure_message("the load lost the holder").is_equal(1)

	# The guest's removal names the table that stood before the load.
	var lists_before := _objectives_sent(wire).size()
	MapHost.deliver_objective_edit(_main, 2, {"add": [], "remove": [[a_world.x, a_world.y, a_world.z]]}, old_number)
	await Boot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("the old table's removal reached the loaded table").is_equal(1)
	assert_bool(_has_objective(_main.terrain_overlay.get_objectives(), a_world)).override_failure_message("the loaded marker is gone").is_true()
	assert_int(_main.terrain_overlay.get_objective_owners()[0]).override_failure_message("the loaded marker lost its holder").is_equal(1)
	assert_int(_ed.mission_objectives.size()).override_failure_message("the old table's removal cleared the editor marker").is_equal(1)
	assert_int(_objectives_sent(wire).size() - lists_before).override_failure_message("the host echoed the dropped edit").is_equal(0)


## A guest's Clear Table is refused: it sends nothing, clears nothing and says only the host may clear.
func test_a_guests_clear_table_is_refused_without_an_objective_edit() -> void:
	await _open_offline()
	var wire := _guest_wire(false)
	wire.table_number.open_room()
	_set_objectives_local([Vector2.ZERO])
	var edits_before := _objective_edits(wire).size()
	var sent_before := wire.sent.size()
	await MapHost.clear_table(_main)
	assert_int(_objective_edits(wire).size() - edits_before).override_failure_message("the guest's Clear Table sent an objective edit").is_equal(0)
	var stray: Array = PresenceFrames.without_presence(wire.sent.slice(sent_before))
	assert_array(stray).override_failure_message("the guest's Clear Table sent something other than presence: %s" % str(stray)).is_empty()
	assert_str(MapHost.toast(_main)).override_failure_message("the guest was not told").is_equal("Only the host clears the table.")
	assert_int(_ed.mission_objectives.size()).override_failure_message("the guest cleared its own table").is_equal(1)


## A guest's objective edit waits behind that same guest's arriving army: the capture lands first, then the removal.
func test_a_guest_objective_edit_waits_behind_the_same_guests_arriving_army() -> void:
	await _open_offline()
	var wire := _guest_wire(true)
	wire.peer_to_slot = {1: 1, 2: 2}
	wire.slot_to_peer = {1: 1, 2: 2}
	var a_in := Vector2.ZERO
	var b_in := Vector2(2.0, 0.0)
	var c_in := Vector2(4.0, 0.0)
	_set_objectives_local([a_in, b_in, c_in], [0, 0, 0])
	var world: Array = _main.terrain_overlay.get_objectives()
	assert_int(world.size()).override_failure_message("fixture: three markers").is_equal(3)
	var a_world: Vector3 = world[0]
	var b_world: Vector3 = world[1]
	var c_world: Vector3 = world[2]

	MapHost.deliver_army_header(_main, 2, 2)
	MapHost.deliver_objective_owner(_main, 2, 1, 2)
	MapHost.deliver_objective_edit(_main, 2, {"add": [], "remove": [[a_world.x, a_world.y, a_world.z]]})
	await Boot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("the removal overtook the arriving army").is_equal(3)
	assert_array(_objectives_sent(wire)).override_failure_message("the host published before the army stood").is_empty()

	MapHost.army_stands(_main, 2)
	await Boot.settle(get_tree())
	var host_world: Array = _main.terrain_overlay.get_objectives()
	var host_owners: Array = _main.terrain_overlay.get_objective_owners()
	assert_int(host_world.size()).override_failure_message("the host did not keep [B, C]").is_equal(2)
	assert_bool(_has_objective(host_world, a_world)).is_false()
	assert_bool(_has_objective(host_world, b_world)).override_failure_message("the host lost B").is_true()
	assert_bool(_has_objective(host_world, c_world)).override_failure_message("the host lost C").is_true()
	assert_array(host_owners).override_failure_message("the host gave the wrong marker to P2").is_equal([2, 0])
	var lists := _objectives_sent(wire)
	assert_int(lists.size()).override_failure_message("the host did not send one list after the army stood").is_equal(1)
	var packet: Array = (lists.back() as Dictionary).get("objectives", [])
	assert_int(packet.size()).override_failure_message("the guest did not get [B, C]").is_equal(2)
	assert_int(int((packet[0] as Array)[3])).override_failure_message("the guest's B has the wrong holder").is_equal(2)
	assert_int(int((packet[1] as Array)[3])).override_failure_message("the guest's C was given to P2").is_equal(0)


## A new guest marker travels without a holder and starts neutral at the host.
func test_a_new_guest_marker_starts_neutral_and_travels_without_an_owner() -> void:
	await _open_offline()
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "defender")
	await Boot.settle(get_tree())
	await _click(Vector2i(8, 8))
	await Boot.settle(get_tree())
	var edits := _objective_edits(wire)
	assert_int(edits.size()).override_failure_message("the guest defender pick sent no edit").is_equal(1)
	var added: Array = (edits[0][1] as Dictionary).get("add", [])
	assert_int(added.size()).is_equal(1)
	assert_int((added[0] as Array).size()).override_failure_message("the guest's new marker carries a holder").is_equal(3)

	wire.is_host = true
	_set_objectives_local([])
	var marker: Array = added[0]
	var forged := {"add": [[float(marker[0]), float(marker[1]), float(marker[2]), 2]], "remove": []}
	MapHost.deliver_objective_edit(_main, 2, forged)
	await Boot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objectives().size()).override_failure_message("the host did not add the marker").is_equal(1)
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the guest gave the new marker a holder").is_equal([0])
	assert_int(_ed.mission_objectives.size()).override_failure_message("the host editor did not add the marker").is_equal(1)


## A layout file on disk at `rotation` degrees for the 6 x 4 table, with one ruin and the given table-centred markers.
func _write_turned_map(rotation: float, cell: Vector2i = Vector2i(20, 20), table_inches: Array = []) -> void:
	var objs: Array = []
	for v: Vector2 in table_inches:
		var g := v.rotated(-deg_to_rad(rotation)) + Vector2(45.0, 45.0)
		objs.append({"x": g.x, "y": g.y})
	var data := {
		"version": "1.6",
		"table_size": {"x": 6.0, "y": 4.0},
		"grid_rotation": rotation,
		"deployment_type": 0,
		"custom_zones": {"player1": [], "player2": []},
		"mission_objectives": objs,
		"placed_pieces": [{"prefab_key": "ruine_9x9", "origin_x": cell.x, "origin_y": cell.y,
			"rotation": 0, "flip": false, "seed": 1}],
		"free_cells": {},
		"free_walls": [],
	}
	var file := FileAccess.open(TURNED_MAP, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


## In play the grid does not turn: loading a map made at another turn is refused with one sentence before any of it is
## taken (map, markers, history stay), while a map at the same turn loads as before.
func test_a_turned_map_is_refused_while_the_grid_is_locked() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	var before_text := _map_text()
	var before_objs: Array = _ed.mission_objectives.duplicate()
	var before_undo: int = _ed._undo_stack.size()
	_write_turned_map(30.0, Vector2i(20, 20), [Vector2(6.0, 6.0)])
	assert_bool(_ed.load_layout(TURNED_MAP)).override_failure_message("a map turned 30 degrees loaded into the locked grid").is_false()
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the refused load turned the locked grid").is_equal_approx(0.0, 0.001)
	assert_str(_ed.rotation_label.text).override_failure_message("the locked label changed").is_equal("The grid turns only before the battle.")
	assert_str(_ed._table_notice.text if _ed._table_notice != null else "").override_failure_message("the refusal did not say why").is_equal("This map is turned. The grid turns only before the battle.")
	assert_str(_map_text()).override_failure_message("the refused load changed the map").is_equal(before_text)
	assert_array(_ed.mission_objectives).override_failure_message("the refused load changed the markers").is_equal(before_objs)
	assert_int(_ed._undo_stack.size()).override_failure_message("the refused load added a history step").is_equal(before_undo)

	_write_turned_map(0.0, Vector2i(20, 20), [])
	assert_bool(_ed.load_layout(TURNED_MAP)).override_failure_message("a map at the same turn was refused").is_true()
	assert_float(_ed.grid_rotation_degrees).is_equal_approx(0.0, 0.001)
	assert_bool(_ed._undo_stack.is_empty()).override_failure_message("the same-turn locked load left a history step").is_true()


## No stored step can turn the locked grid: Undo and Redo restore the map without its old angle.
func test_a_stored_step_cannot_turn_the_locked_grid() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	await _open_offline()
	var snap: Dictionary = _ed._snapshot()
	snap["rotation"] = 30.0
	_ed._apply_snapshot(snap)
	assert_float(_ed.grid_rotation_degrees).override_failure_message("a stored step turned the locked grid").is_equal_approx(0.0, 0.001)
	assert_str(_ed.rotation_label.text).is_equal("The grid turns only before the battle.")


## Removing one marker and adding one keeps the neutral markers that stayed on their spots neutral, even at the same count.
func test_removing_and_adding_a_marker_does_not_hand_a_removed_owner_to_a_neutral_marker() -> void:
	var overlay = _main.terrain_overlay
	var a := Vector3(0.1, 0.0, 0.1)
	var b := Vector3(0.5, 0.0, 0.5)
	var c := Vector3(0.9, 0.0, 0.9)
	var d := Vector3(1.3, 0.0, 1.3)
	overlay.update_objectives([a, b, c], [2, 0, 0])
	overlay.update_objectives_keeping_owners([b, c, d])
	assert_array(overlay.get_objective_owners()).override_failure_message("a neutral marker that kept its spot took the removed marker's owner").is_equal([0, 0, 0])


## Reopening in play keeps the steps of this battle: a painted cell can still be undone after close and reopen.
func test_reopening_in_play_keeps_the_current_battle_history() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	assert_bool(_ed.grid_cells.has(Vector2i(10, 10))).override_failure_message("the cell was not painted").is_true()
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	await _open_offline()
	assert_bool(_ed._undo_stack.is_empty()).override_failure_message("reopening discarded the battle's steps").is_false()
	_ed.undo()
	assert_bool(_ed.grid_cells.has(Vector2i(10, 10))).override_failure_message("Undo after reopening kept the painted cell").is_false()


## Find 1: a capture that arrives during an unlocked open is dropped at both tables on close, with one log line.
func test_find_1_a_capture_during_an_unlocked_open_is_dropped_at_both_tables() -> void:
	await _open_offline()
	_ed.set_objectives_from_table_inches([Vector2(20.0, 0.0), Vector2(17.0, 10.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [0, 0])
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	var wire := _guest_wire(true)
	MapHost.deliver_objective_owner(_main, 2, 1, 2)
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the capture did not land before close").is_equal([0, 2])
	var log_before: int = _main.battle_log.entries().size()
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var host_world: Array = _main.terrain_overlay.get_objectives().duplicate()
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the host kept a capture from during the open").is_equal([0, 0])
	assert_int(_main.battle_log.entries().size() - log_before).override_failure_message("dropping a capture wrote no single log line").is_equal(1)
	if _main.battle_log.entries().size() > log_before:
		var last_line: Dictionary = _main.battle_log.entries().back()
		assert_str(str(last_line.get("text", ""))).override_failure_message("the dropped-capture line does not name the map change").is_equal("The map was changed: captured markers are neutral again.")
	var packets := _settings_sent(wire)
	var obj_packets := _objectives_sent(wire)
	assert_bool(packets.any(func(s: Dictionary) -> bool: return s.has("terrain_layout"))).is_true()
	assert_int(obj_packets.size()).override_failure_message("the close sent %d marker lists" % obj_packets.size()).is_equal(1)
	var sent: Array = (obj_packets[-1] as Dictionary).get("objectives", []) if not obj_packets.is_empty() else []
	assert_int(sent.size()).is_equal(2)
	for item in sent:
		assert_int((item as Array).size()).override_failure_message("the close sent no neutral owner").is_equal(4)
		if (item as Array).size() >= 4:
			assert_int(int(item[3])).override_failure_message("the close kept a capture").is_equal(0)

	# The guest had the old turn and the capture; the close's packets put it on the same neutral markers.
	wire.is_host = false
	_ed.apply_synced_layout({}, [], [], 0.0, Vector2(6, 4))
	_ed.set_objectives_from_table_inches([Vector2(20.0, 0.0), Vector2(17.0, 10.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [0, 2])
	for packet in packets:
		MapHost.remote_table_settings(_main, packet)
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the guest kept a capture the host dropped").is_equal([0, 0])
	var guest_world: Array = _main.terrain_overlay.get_objectives()
	assert_int(guest_world.size()).is_equal(2)
	if guest_world.size() == 2:
		for i in range(2):
			assert_bool((guest_world[i] as Vector3).is_equal_approx(host_world[i])).override_failure_message("the guest marker %d moved differently" % i).is_true()


## Find 2: undo in a locked editor gives back terrain only; a capture that arrived after the stroke stays at both tables.
func test_find_2_undo_in_a_locked_editor_gives_back_terrain_only() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	await _open_offline()
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [0])
	await _paint("Ruins", Vector2i(10, 10))
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var wire := _guest_wire(true)
	MapHost.deliver_objective_owner(_main, 2, 0, 2)
	await Boot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objective_owner(0)).override_failure_message("the capture did not land").is_equal(2)
	await _open_offline()
	assert_bool(_ed.grid_cells.has(Vector2i(10, 10))).is_true()
	_ed.undo()
	await Boot.settle(get_tree())
	assert_bool(_ed.grid_cells.has(Vector2i(10, 10))).override_failure_message("undo did not give back the terrain").is_false()
	assert_int(_main.terrain_overlay.get_objective_owner(0)).override_failure_message("undo in a locked editor erased the host capture").is_equal(2)
	var undo_packets := _objectives_sent(wire)
	assert_bool(undo_packets.is_empty()).override_failure_message("the locked undo published the old owner").is_true()

	# The guest keeps the capture too: any old-owner packet from the undo would be the only way it could lose it.
	wire.is_host = false
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [2])
	for packet in undo_packets:
		MapHost.remote_table_settings(_main, packet)
	await Boot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objective_owner(0)).override_failure_message("undo in a locked editor erased the guest capture").is_equal(2)


## Find 3: the lock is asked once at the opening and holds when the last owner is released; the close leaves the grid and marker.
func test_find_3_the_lock_asked_at_the_opening_holds_when_the_last_owner_is_released() -> void:
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [2])
	var marker_world: Vector3 = _main.terrain_overlay.get_objectives()[0]
	MapHost.open_map(_main)
	await Boot.settle(get_tree())
	assert_bool(_ed.rotation_slider.editable).override_failure_message("a captured marker did not lock the opening").is_false()
	MapHost.deliver_objective_owner(_main, 2, 0, 0)
	await Boot.settle(get_tree())
	assert_bool(_ed.rotation_slider.editable).override_failure_message("releasing the last owner unlocked the open editor").is_false()
	var wire := _guest_wire(true)
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the open editor turned after the lock was asked").is_equal_approx(0.0, 0.001)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_bool(_objectives_sent(wire).is_empty()).override_failure_message("a close after a locked opening sent markers").is_true()
	assert_int(_main.terrain_overlay.get_objective_owner(0)).override_failure_message("the close changed the owner").is_equal(0)
	assert_bool((_main.terrain_overlay.get_objectives()[0] as Vector3).is_equal_approx(marker_world)).override_failure_message("the close moved the marker").is_true()
	assert_bool((_ed.get_objectives_for_overlay()[0] as Vector3).is_equal_approx(marker_world)).override_failure_message("the editor and the table disagree on the marker place").is_true()


## Find 4: a same-turn replacement map does not inherit a capture on an unrelated marker and leaves no locked history.
func test_find_4_a_same_turn_replacement_map_does_not_inherit_a_capture() -> void:
	_ed.set_objectives_from_table_inches([Vector2(-12.0, 0.0)])
	_ed._update_objectives_status()
	var west_raw: Vector2 = _ed.mission_objectives[0]
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [2])
	var wire := _guest_wire(true)
	MapHost.open_map(_main)
	await Boot.settle(get_tree())
	_write_turned_map(0.0, Vector2i(20, 20), [west_raw])
	assert_bool(_ed.load_layout(TURNED_MAP)).override_failure_message("the same-turn replacement map was refused").is_true()
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the replacement marker inherited the old capture").is_equal([0])
	assert_bool(_ed._undo_stack.is_empty()).override_failure_message("the locked load left a history step that can mix the old marker with the new").is_true()
	var sent := _objectives_sent(wire)
	assert_bool(sent.is_empty()).override_failure_message("the load published no marker list").is_false()
	if not sent.is_empty():
		var packet: Array = (sent[-1] as Dictionary).get("objectives", [])
		assert_int(packet.size()).is_equal(1)
		if packet.size() == 1:
			var item: Array = packet[0] as Array
			assert_int(item.size()).is_equal(4)
			if item.size() == 4:
				assert_int(int(item[3])).override_failure_message("the published replacement marker inherited the old capture").is_equal(0)


## The relic pick in play refuses a turned map before taking anything; its drop centre and angle stay as they were.
func test_a_relic_pick_refuses_a_turned_map_and_keeps_its_place() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "relic")
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the relic pick did not open").is_true()
	var angle_before: float = _ed.grid_rotation_degrees
	var centre_before: Vector2 = _ed.relic_drop_centre
	var objs_before: Array = _ed.mission_objectives.duplicate()
	_write_turned_map(30.0, Vector2i(10, 10), [Vector2.ZERO])
	assert_bool(_ed.load_layout(TURNED_MAP)).override_failure_message("the relic pick loaded a turned map").is_false()
	assert_str(_ed._table_notice.text if _ed._table_notice != null else "").override_failure_message("the refusal did not say why").is_equal("This map is turned. The grid turns only before the battle.")
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the refusal turned the grid").is_equal_approx(angle_before, 0.001)
	assert_vector(_ed.relic_drop_centre).override_failure_message("the refusal moved the drop centre").is_equal_approx(centre_before, Vector2.ONE * 0.0001)
	assert_array(_ed.mission_objectives).override_failure_message("the refusal changed the markers").is_equal(objs_before)
	var chosen: Array = []
	_ed.relic_drop_chosen.connect(func(p: Vector3) -> void: chosen.append(p))
	MapHost.clear_picks(_main)   # the scene has no solo controller; the pick's own landing is what is checked here
	assert_bool(_ed.try_relic_drop(centre_before + Vector2(1.0, 0.0))).override_failure_message("the pick refused a legal click after the refused load").is_true()
	assert_int(chosen.size()).is_equal(1)
	if chosen.size() == 1:
		assert_bool((chosen[0] as Vector3).is_equal_approx(Vector3(1.0 * 0.0254, 0.0, 0.0))).override_failure_message("the relic landed at the wrong place").is_true()


func _objective_captures(wire: WireNet) -> Array:
	var out: Array = []
	for s in wire.sent:
		if str(s[0]) == "objective_capture" and s[1] is Dictionary:
			out.append(s)
	return out


func _owner_updates(wire: WireNet) -> Array:
	var out: Array = []
	for s in wire.sent:
		if str(s[0]) == "sync_objective_owner" and s[1] is Array:
			out.append(s)
	return out


func _capture_context_at(token: Node3D) -> Dictionary:
	_main.radial_menu_controller.open_menu(Vector2(200, 150), [token])
	var context: Dictionary = (_main.radial_menu_controller.radial_menu._context as Dictionary).duplicate(true)
	_main.radial_menu_controller.close_menu()
	return context


func _assert_guest_capture_resolves_b(a_in: Vector2, b_in: Vector2, c_in: Vector2, host_after: Array) -> void:
	await _open_offline()
	var wire := _guest_wire(false)
	wire.table_number.open_room()
	_set_objectives_local([a_in, b_in, c_in], [0, 0, 0])
	var b_world: Vector3 = _main.terrain_overlay.get_objectives()[1]
	var token_b: Node3D = _main.terrain_overlay.objective_meshes[1]
	var context := _capture_context_at(token_b)
	assert_int(int(context.get("objective_index", -1))).override_failure_message("fixture: B is index 1 on the guest's old list").is_equal(1)
	var before := _objective_captures(wire).size()
	_main.radial_menu_controller._on_action_selected("set_owner_2", context)
	var captures := _objective_captures(wire)
	assert_int(captures.size() - before).override_failure_message("the guest capture did not ask the host to resolve the clicked marker").is_equal(1)
	if captures.size() <= before:
		return
	var capture: Array = captures.back()
	assert_int(int(capture[2])).override_failure_message("the capture did not go to the host only").is_equal(1)

	wire.is_host = true
	var host_points: Array = host_after.duplicate()
	var host_owners: Array = []
	for _i in range(host_points.size()):
		host_owners.append(0)
	var expected_owners: Array = [2] if host_after.size() == 1 else [2, 0]
	_set_objectives_local(host_points, host_owners)
	var updates_before := _owner_updates(wire).size()
	var number: Array = wire.table_number.wire()
	var frame := MPCommand.encode("objective_capture", 1, capture[1], number)
	_main.network_manager._on_raw_command(2, frame)
	await Boot.settle(get_tree())
	var world: Array = _main.terrain_overlay.get_objectives()
	assert_bool(_has_objective(world, b_world)).override_failure_message("the host lost B").is_true()
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the host changed another marker instead of B").is_equal(expected_owners)
	var updates := _owner_updates(wire)
	assert_int(updates.size() - updates_before).override_failure_message("the host did not send the resolved holder").is_equal(1)
	if updates.size() <= updates_before:
		return
	var args: Array = updates.back()[1]
	assert_array(args).override_failure_message("the host published the guest's stale index").is_equal([0, 2])

	wire.is_host = false
	_set_objectives_local(host_points, host_owners)
	MapHost.deliver_objective_owner(_main, 1, int(args[0]), int(args[1]), number)
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the guest did not apply the host's resolved holder").is_equal(expected_owners)


## A guest with [A, B, C] still open captures B after the host removed A: B alone changes on both tables.
func test_a_guest_capture_resolves_the_clicked_marker_after_a_marker_is_removed() -> void:
	await _assert_guest_capture_resolves_b(Vector2.ZERO, Vector2(2.0, 0.0), Vector2(4.0, 0.0), [Vector2(2.0, 0.0), Vector2(4.0, 0.0)])


## A guest with [A, B] still open captures B after the host removed A: the capture is not lost and B changes.
func test_a_guest_capture_still_lands_when_the_stale_index_is_now_out_of_range() -> void:
	await _assert_guest_capture_resolves_b(Vector2.ZERO, Vector2(2.0, 0.0), Vector2(4.0, 0.0), [Vector2(2.0, 0.0)])


## The host's own open menu on B holds index 1 after A is removed: the host must change B, not C.
func test_a_host_open_menu_captures_the_clicked_marker_not_its_stale_index() -> void:
	await _open_offline()
	var wire := _guest_wire(true)
	wire.table_number.open_room()
	var a_in := Vector2.ZERO
	var b_in := Vector2(2.0, 0.0)
	var c_in := Vector2(4.0, 0.0)
	_set_objectives_local([a_in, b_in, c_in], [0, 0, 0])
	var b_world: Vector3 = _main.terrain_overlay.get_objectives()[1]
	var token_b: Node3D = _main.terrain_overlay.objective_meshes[1]
	var context := _capture_context_at(token_b)
	_set_objectives_local([b_in, c_in], [0, 0])
	var updates_before := _owner_updates(wire).size()
	_main.radial_menu_controller._on_action_selected("set_owner_2", context)
	var world: Array = _main.terrain_overlay.get_objectives()
	assert_bool(_has_objective(world, b_world)).override_failure_message("the host lost B").is_true()
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the host gave the stale index to C instead of B").is_equal([2, 0])
	var updates := _owner_updates(wire)
	assert_int(updates.size() - updates_before).override_failure_message("the host did not publish the resolved marker").is_equal(1)
	if updates.size() > updates_before:
		assert_array(updates.back()[1]).override_failure_message("the host published index 1").is_equal([0, 2])


## Capture first, then the host removes A: B keeps its holder on both tables and C stays neutral.
func test_a_capture_then_removal_keeps_only_b_captured() -> void:
	await _open_offline()
	var wire := _guest_wire(true)
	wire.table_number.open_room()
	var a_in := Vector2.ZERO
	var b_in := Vector2(2.0, 0.0)
	var c_in := Vector2(4.0, 0.0)
	_set_objectives_local([a_in, b_in, c_in], [0, 0, 0])
	var world: Array = _main.terrain_overlay.get_objectives()
	var a_world: Vector3 = world[0]
	var b_world: Vector3 = world[1]
	var b_token: Node3D = _main.terrain_overlay.objective_meshes[1]
	var context := _capture_context_at(b_token)
	var updates_before := _owner_updates(wire).size()
	_main.radial_menu_controller._on_action_selected("set_owner_2", context)
	var updates := _owner_updates(wire)
	assert_int(updates.size() - updates_before).override_failure_message("the host capture did not publish").is_equal(1)
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the host capture did not change B").is_equal([0, 2, 0])
	var lists_before := _objectives_sent(wire).size()
	MapHost.deliver_objective_edit(_main, 2, {"add": [], "remove": [[a_world.x, a_world.y, a_world.z]]}, wire.table_number.wire())
	await Boot.settle(get_tree())
	var host_world: Array = _main.terrain_overlay.get_objectives()
	assert_bool(_has_objective(host_world, b_world)).override_failure_message("the host lost B").is_true()
	assert_int(host_world.size()).override_failure_message("the host did not remove A").is_equal(2)
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the removal changed the wrong holder").is_equal([2, 0])
	var lists := _objectives_sent(wire)
	assert_int(lists.size() - lists_before).override_failure_message("the host did not publish the new list").is_equal(1)
	if lists.size() > lists_before:
		var packet: Array = (lists.back() as Dictionary).get("objectives", [])
		assert_int(packet.size()).is_equal(2)
		assert_int(int((packet[0] as Array)[3])).override_failure_message("the published B lost its holder").is_equal(2)
		assert_int(int((packet[1] as Array)[3])).override_failure_message("the published C changed").is_equal(0)


## Round six find 1 (order one): capture, paint, close (drops once), reopen and undo the paint: the capture stays gone.
func test_round6_undo_after_a_close_does_not_bring_a_capture_back() -> void:
	await _open_offline()
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [0])
	var wire := _guest_wire(true)
	MapHost.deliver_objective_owner(_main, 2, 0, 2)
	await Boot.settle(get_tree())
	await _paint("Ruins", Vector2i(10, 10))
	var log_before: int = _main.battle_log.entries().size()
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the close kept the capture").is_equal([0])
	await _open_offline()
	var lists_before := _objectives_sent(wire).size()
	_ed.undo()
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("undo brought the dropped capture back").is_equal([0])
	var lists := _objectives_sent(wire)
	if lists.size() > lists_before:
		var packet: Array = (lists.back() as Dictionary).get("objectives", [])
		assert_int(packet.size()).is_equal(1)
		if packet.size() == 1:
			assert_int(int((packet[0] as Array)[3])).override_failure_message("undo published the old holder").is_equal(0)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_int(_main.battle_log.entries().size() - log_before).override_failure_message("the dropped capture was logged %d times" % (_main.battle_log.entries().size() - log_before)).is_equal(1)


## Round six find 1 (order two): paint, capture, undo, close: the undo drops the capture with its one log line.
func test_round6_undo_after_a_capture_drops_it_with_one_line() -> void:
	await _open_offline()
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	_main.terrain_overlay.update_objectives(_ed.get_objectives_for_overlay(), [0])
	_guest_wire(true)
	await _paint("Ruins", Vector2i(10, 10))
	MapHost.deliver_objective_owner(_main, 2, 0, 2)
	await Boot.settle(get_tree())
	assert_int(_main.terrain_overlay.get_objective_owner(0)).override_failure_message("the capture did not land").is_equal(2)
	var log_before: int = _main.battle_log.entries().size()
	_ed.undo()
	await Boot.settle(get_tree())
	assert_bool(_ed.grid_cells.has(Vector2i(10, 10))).override_failure_message("undo did not remove the painted cell").is_false()
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("undo kept the capture").is_equal([0])
	assert_int(_main.battle_log.entries().size() - log_before).override_failure_message("undo dropped the capture without one log line").is_equal(1)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_int(_main.battle_log.entries().size() - log_before).override_failure_message("the close logged the dropped capture again").is_equal(1)


## Round six find 2: F11 refuses while the defender's marker pick is incomplete, offline and online.
func test_round6_f11_refuses_while_the_defender_marker_pick_is_open() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, "defender")
	await Boot.settle(get_tree())
	await MapHost.run_ai_turn(_main)
	await Boot.settle(get_tree())
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("offline F11 started the battle with the defender pick open").is_true()
	assert_str(MapHost.toast(_main)).override_failure_message("offline F11 did not name the open pick").contains("defender")
	_guest_wire(true)
	await MapHost.run_ai_turn(_main)
	await Boot.settle(get_tree())
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("online F11 started the battle with the defender pick open").is_true()
	assert_str(MapHost.toast(_main)).override_failure_message("online F11 did not name the open pick").contains("defender")


## Round six find 2: the online host's start refuses while the defender's marker pick is incomplete.
func test_round6_online_host_start_refuses_while_a_pick_is_open() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	await Boot.settle(get_tree())
	var wire := _guest_wire(true)
	MapHost.set_pick(_main, "defender")
	await Boot.settle(get_tree())
	wire.sent.clear()
	MapHost.start_game(_main)
	await Boot.settle(get_tree())
	assert_str(MapHost.toast(_main)).override_failure_message("the host ready did not name the open pick").contains("defender")
	for s in wire.sent:
		assert_str(str(s[0])).override_failure_message("the host start sent %s with the pick open" % s[0]).is_not_equal("_rpc_set_game_phase")


## Round six find 3: the locked load confirmation does not promise Ctrl+Z.
func test_round6_locked_load_confirmation_does_not_promise_undo() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	_write_turned_map(0.0, Vector2i(20, 20), [])
	_ed._on_load_file_selected(TURNED_MAP)
	await Boot.settle(get_tree())
	var confirm := _ed.get_node_or_null("LoadConfirm")
	assert_object(confirm).override_failure_message("loading onto a non-empty map did not ask").is_not_null()
	var text := ""
	if confirm != null:
		for label: Node in confirm.find_children("*", "Label", true, false):
			if (label as Label).text.contains("Loading replaces"):
				text = (label as Label).text
				break
	assert_str(text).override_failure_message("the locked load question promised Ctrl+Z").is_equal("Loading replaces the map you are editing. The old map does not come back.")


## Round 6B (a): Deploy/Stop in a locked editor keeps a captured marker and its owner at the host and sends it to the guest.
func test_round6b_a_locked_deploy_toggle_keeps_the_capture() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	_set_objectives_local([Vector2(12.0, 0.0)], [2])
	var marker_world: Vector3 = _main.terrain_overlay.get_objectives()[0]
	var wire := _guest_wire(true)
	MapHost.open_map(_main)
	await Boot.settle(get_tree())
	assert_bool(_ed.rotation_slider.editable).override_failure_message("a captured marker did not lock the opening").is_false()
	_ed._objectives_toggle_btn.button_pressed = true
	_ed._objectives_toggle_btn.button_pressed = false
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the deploy toggle dropped the capture at the host").is_equal([2])
	assert_bool((_main.terrain_overlay.get_objectives()[0] as Vector3).is_equal_approx(marker_world)).override_failure_message("the deploy toggle moved the marker").is_true()
	var sent := _objectives_sent(wire)
	assert_bool(sent.is_empty()).override_failure_message("the deploy toggle sent no marker list").is_false()
	if not sent.is_empty():
		var packet: Array = (sent[-1] as Dictionary).get("objectives", [])
		assert_int(packet.size()).is_equal(1)
		if packet.size() == 1:
			assert_int(int((packet[0] as Array)[3])).override_failure_message("the deploy toggle sent a neutral owner").is_equal(2)


## Round 6B (b): adding and removing one marker in a locked editor keeps the capture of the marker that stays.
func test_round6b_locked_marker_add_and_remove_keep_the_capture() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	_set_objectives_local([Vector2(12.0, 0.0)], [2])
	var wire := _guest_wire(true)
	MapHost.open_map(_main)
	await Boot.settle(get_tree())
	var added_pos: Vector2 = _ed.mission_objectives[0] + Vector2(12.0, 0.0)
	_ed._toggle_objective_at_position(added_pos)
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("adding a marker in a locked editor wiped the capture").is_equal([2, 0])
	var sent := _objectives_sent(wire)
	assert_bool(sent.is_empty()).override_failure_message("adding a marker sent no marker list").is_false()
	_ed._toggle_objective_at_position(_ed.mission_objectives[1])
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("removing a marker in a locked editor wiped the capture").is_equal([2])


## Round 6B (c): loading the same map at the same turn in a locked editor keeps the captured marker's owner.
func test_round6b_a_locked_same_turn_load_keeps_the_capture() -> void:
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	_set_objectives_local([Vector2(12.0, 0.0)], [2])
	var marker_raw: Vector2 = _ed.mission_objectives[0]
	var wire := _guest_wire(true)
	MapHost.open_map(_main)
	await Boot.settle(get_tree())
	_write_turned_map(0.0, Vector2i(20, 20), [marker_raw])
	assert_bool(_ed.load_layout(TURNED_MAP)).override_failure_message("a same-turn map was refused in the locked editor").is_true()
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("loading the same map in a locked editor wiped the capture").is_equal([2])
	var sent := _objectives_sent(wire)
	assert_bool(sent.is_empty()).override_failure_message("the locked load sent no marker list").is_false()
	if not sent.is_empty():
		var packet: Array = (sent[-1] as Dictionary).get("objectives", [])
		assert_int(packet.size()).is_equal(1)
		if packet.size() == 1:
			assert_int(int((packet[0] as Array)[3])).override_failure_message("the locked load sent a neutral owner").is_equal(2)


## Round 6B never-opened: a map load and close with the editor never opened keeps an owner that was already restored.
func test_round6b_a_map_load_with_the_editor_never_opened_keeps_a_restored_owner() -> void:
	_set_objectives_local([Vector2(12.0, 0.0)], [2])
	var marker_raw: Vector2 = _ed.mission_objectives[0]
	assert_bool(_ed.visible).override_failure_message("fixture: the editor is not open").is_false()
	_write_turned_map(0.0, Vector2i(20, 20), [marker_raw])
	assert_bool(_ed.load_layout(TURNED_MAP)).override_failure_message("the map did not load").is_true()
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("a map load without an open editor wiped the restored owner").is_equal([2])
	_ed._on_close_pressed()
	await Boot.settle(get_tree())
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("a close without an open editor wiped the restored owner").is_equal([2])


## Round 8: an open Load map question belongs to the table it was asked on. A loaded PLAYING game puts the old editor away,
## retires its question, keeps the capture and its own terrain; the question is gone when the editor opens again.
func test_round8_a_loaded_playing_game_retires_the_load_question_and_keeps_its_map() -> void:
	await _open_offline()
	await _paint("Ruins", Vector2i(10, 10))
	var loaded_map := _map_text()
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await Boot.settle(get_tree())
	_set_objectives_local([Vector2(12.0, 0.0)], [2])
	assert_int(_main.save_manager.save_game(PLAY_SAVE)).override_failure_message("fixture: the game did not save").is_equal(OK)
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	await Boot.settle(get_tree())
	_set_objectives_local([], [])
	await _open_offline()
	await _paint("Ruins", Vector2i(9, 9))
	_ed.load_file_dialog.file_selected.emit(MAP_FIXTURE)
	assert_object(_ed.get_node_or_null("LoadConfirm")).override_failure_message("Load did not ask").is_not_null()
	var wire := _guest_wire(true)
	wire.sent.clear()
	assert_int(await _main.save_manager.load_game(PLAY_SAVE)).override_failure_message("the saved game did not load").is_equal(OK)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("the old table's editor stayed open over the loaded game").is_false()
	assert_object(_ed.get_node_or_null("LoadConfirm")).override_failure_message("the old table's load question survived the loaded game").is_null()
	assert_array(_main.terrain_overlay.get_objective_owners()).override_failure_message("the loaded game's capture was erased").is_equal([2])
	assert_array(_terrain_sent(wire)).override_failure_message("putting the old editor away sent its layout").is_empty()
	await _open_offline()
	assert_object(_ed.get_node_or_null("LoadConfirm")).override_failure_message("the old load question came back when the editor reopened").is_null()
	assert_str(_map_text()).override_failure_message("the loaded game's terrain was replaced").is_equal(loaded_map)
	_ed.load_file_dialog.file_selected.emit(MAP_FIXTURE)
	assert_object(_ed.get_node_or_null("LoadConfirm")).override_failure_message("fixture: Load did not ask").is_not_null()
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_object(_ed.get_node_or_null("LoadConfirm")).override_failure_message("the load question outlived the normal close").is_null()


## Round 550: while a secret pick is open the grid is held on both tables; before and after the pick it turns and the guest follows.
func test_round550_a_secret_pick_holds_the_grid_and_turns_again_after_it() -> void:
	await _open_offline()
	_ed.set_objectives_from_table_inches([Vector2.ZERO, Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	var wire := _guest_wire(true)
	_ed.rotation_slider.value = 15.0
	await get_tree().process_frame
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the grid did not turn before the pick").is_equal_approx(15.0, 0.001)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var first := _terrain_sent(wire)
	assert_int(first.size()).override_failure_message("the ordinary close before the pick sent no terrain").is_equal(1)
	assert_float(float((first[0] as Dictionary).get("grid_rotation", -1.0))).override_failure_message("the ordinary close sent the old angle").is_equal_approx(15.0, 0.001)
	wire.is_host = false
	MapHost.remote_table_settings(_main, {"terrain_layout": first[0]})
	await Boot.settle(get_tree())
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the guest did not follow before the pick").is_equal_approx(15.0, 0.001)
	wire.is_host = true
	SoloController.mission_markers = [{"secret": "", "revealed": false}, {"secret": "", "revealed": false}]
	MapHost.set_pick(_main, "secret")
	await Boot.settle(get_tree())
	assert_bool(_ed.rotation_slider.editable).override_failure_message("the secret pick left the slider free").is_false()
	assert_str(_ed.rotation_label.text).override_failure_message("the locked pick row does not say why").is_equal("The grid turns again after the pick.")
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the secret pick turned the host grid").is_equal_approx(15.0, 0.001)
	assert_int(_terrain_sent(wire).size()).override_failure_message("turning during the secret pick sent the map").is_equal(1)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	assert_int(_terrain_sent(wire).size()).override_failure_message("closing the secret pick sent the map").is_equal(1)
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the secret pick changed the host angle").is_equal_approx(15.0, 0.001)
	assert_float(float((_terrain_sent(wire)[-1] as Dictionary).get("grid_rotation", -1.0))).override_failure_message("the guest table lost its angle").is_equal_approx(15.0, 0.001)
	await _open_offline()
	assert_bool(_ed.rotation_slider.editable).override_failure_message("the slider stayed locked after the secret pick").is_true()
	assert_str(_ed.rotation_label.text).override_failure_message("the label stayed locked after the secret pick").is_equal("Grid Rotation: 15°")
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the grid did not turn after the pick").is_equal_approx(30.0, 0.001)
	MapHost.close_editor(_main)
	await Boot.settle(get_tree())
	var last := _terrain_sent(wire)
	assert_int(last.size()).override_failure_message("the ordinary close after the pick sent no terrain").is_equal(2)
	assert_float(float((last[-1] as Dictionary).get("grid_rotation", -1.0))).override_failure_message("the close after the pick sent the old angle").is_equal_approx(30.0, 0.001)
	wire.is_host = false
	MapHost.remote_table_settings(_main, {"terrain_layout": last[-1]})
	await Boot.settle(get_tree())
	assert_float(_ed.grid_rotation_degrees).override_failure_message("the guest did not follow after the pick").is_equal_approx(30.0, 0.001)


## Round 550: every pick holds the grid; dropping it frees the grid again.
func test_round550_every_pick_holds_the_grid_and_drop_frees_it(kind: String, test_parameters := [["vip"], ["relic"], ["secret"], ["defender"]]) -> void:
	await _open_offline()
	_ed.set_objectives_from_table_inches([Vector2.ZERO, Vector2(12.0, 0.0)])
	_ed._update_objectives_status()
	if kind == "secret" or kind == "defender":
		SoloController.mission_markers = [{"secret": "", "revealed": false}, {"secret": "", "revealed": false}]
	MapHost.set_pick(_main, kind)
	await Boot.settle(get_tree())
	assert_bool(_ed.rotation_slider.editable).override_failure_message("%s left the slider free" % kind).is_false()
	assert_str(_ed.rotation_label.text).override_failure_message("%s did not say why the grid is held" % kind).is_equal("The grid turns again after the pick.")
	_ed.rotation_slider.value = 30.0
	await get_tree().process_frame
	assert_float(_ed.grid_rotation_degrees).override_failure_message("%s turned the grid" % kind).is_equal_approx(0.0, 0.001)
	MapHost.drop_open_choices(_main)
	await Boot.settle(get_tree())
	await _open_offline()
	assert_bool(_ed.rotation_slider.editable).override_failure_message("%s: dropping kept the slider locked" % kind).is_true()
	assert_str(_ed.rotation_label.text).override_failure_message("%s: dropping kept the lock sentence" % kind).is_equal("Grid Rotation: 0°")
