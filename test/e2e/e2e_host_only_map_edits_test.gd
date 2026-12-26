extends GdUnitTestSuite
## Online only the host edits the map. A guest has no editing rights in the map editor, and a guest's closing editor never
## replaces the host's map. Real: the main scene, the map button, the editor's mouse and questions, the real NetworkManager
## command door. The role is the recording WireNet with the guest seat ("G": peer 2, slot 2).

const Boot := preload("res://test/e2e/e2e_boot.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")
const NET_PORT := 47931
const TOOLTIP := "Only the host edits the map."
const TOAST := "Only the host edits the map."
const MAP_FILE := "user://test_host_only_map.nml"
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
	_offline_peer()
	if _main != null and is_instance_valid(_main):
		_main.network_manager = _real_net
		_main.save_manager.network_manager = _real_save_net
		if _main.radial_menu_controller != null:
			_main.radial_menu_controller.network_manager = _real_radial_net
	if FileAccess.file_exists(MAP_FILE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(MAP_FILE))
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


## The four mission picks still open for a guest and still reach the host.
func test_the_four_mission_picks_still_reach_the_host(kind: String, test_parameters := [["vip"], ["relic"], ["secret"], ["defender"]]) -> void:
	var wire := _guest_wire(false)
	MapHost.joined_by_dialog(_main)
	await Boot.settle(get_tree())
	MapHost.set_pick(_main, kind)
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).override_failure_message("a guest cannot open the %s pick" % kind).is_true()
	assert_bool(MapHost.pick_open(_main)).is_true()
	MapHost.objectives_changed(_main, [])
	await Boot.settle(get_tree())
	var objectives := _settings_sent(wire).filter(func(s: Dictionary) -> bool: return s.has("objectives"))
	assert_array(objectives).override_failure_message("the %s pick did not reach the host" % kind).is_not_empty()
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
