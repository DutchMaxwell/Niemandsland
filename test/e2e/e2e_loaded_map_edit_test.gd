extends GdUnitTestSuite
## A loaded table keeps its terrain when the map is edited: the saved game is loaded through the save manager, the editor is
## opened with its button and the grid is clicked with the mouse. Before the fix the first stroke rebuilt the map from the
## editor's own lists, which a load left empty (or full of the table before it): every cell, wall and tree was gone and Undo
## led to an empty map.
## Real: the main scene, the save file, the editor's buttons and mouse, the 3D overlay that shows the map.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const MapPieceData := preload("res://scripts/map_piece_data.gd")
const BOARD := "res://assets/tutorial/tutorial_board.nml"   # 107 cells, 32 walls, 80 trees, containers, mines and signs
const PLAIN := "user://test_loaded_map_plain.nml"
const MAP_FILE := "user://test_loaded_map.json"
const RUINS := 1
const FOREST := 2


## The real network manager as the host of a room; what it would send is kept.
class Room extends "res://scripts/network_manager.gd":
	var sent: Array = []
	func is_multiplayer_active() -> bool:
		return true
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:
		sent.append([method, bytes_to_var(var_to_bytes(args))])
	func get_my_peer_id() -> int:
		return 1
	func get_my_player_slot() -> int:
		return 1


var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _ed: Control


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	_ed = _main.map_layout_editor
	await Boot.settle(get_tree(), 6)


func after_test() -> void:
	for p: String in [PLAIN, MAP_FILE]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_ed = null


func _load(path: String) -> void:
	assert_int(await _main.save_manager.load_game(path)).is_equal(OK)
	await Boot.settle(get_tree())


func _open() -> void:
	(_main.find_child("MapLayoutBtn", true, false) as Button).pressed.emit()
	await Boot.settle(get_tree())
	assert_bool(_ed.visible).is_true()


func _press(button: String) -> void:
	var b := _ed.find_child(button, true, false) as Button
	if b == null:
		for n: Node in _ed.find_children("*", "Button", true, false):
			if (n as Button).text == button:
				b = n
	assert_object(b).override_failure_message("no button '%s'" % button).is_not_null()
	b.pressed.emit()


## The middle of a grid cell on the canvas; `edge` moves the point toward an edge of the cell (in cells).
func _spot(cell: Vector2i, edge := Vector2.ZERO) -> Vector2:
	var rect: Rect2 = _ed._get_zoomed_grid_rect()
	var size: Vector2 = rect.size / (_ed.table_size_feet * 12.0) * 3.0
	var from_centre: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5) + edge - Vector2(_ed._calculate_grid_dimensions()) / 2.0) * size
	var local := rect.get_center() + from_centre.rotated(deg_to_rad(_ed.grid_rotation_degrees))
	return (_ed.grid_container as Control).get_global_transform_with_canvas() * local


## Moves the mouse; without a screen the grid asks the engine's Input where it is.
func _point_at(at: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = _main.get_viewport().get_screen_transform() * at
	move.global_position = move.position
	Input.parse_input_event(move)
	Input.flush_buffered_events()
	Boot.motion_canvas(_main.get_viewport(), at)


func _click(cell: Vector2i, edge := Vector2.ZERO) -> void:
	var at := _spot(cell, edge)
	_point_at(at)
	assert_that(_ed._get_cell_at_screen_pos(at)).override_failure_message("the mouse is not over the cell").is_equal(cell)
	Boot.click_canvas(_main.get_viewport(), at, true)
	Boot.click_canvas(_main.get_viewport(), at, false)
	await get_tree().process_frame


func _button_centre(button: String) -> Vector2:
	var b := _ed.find_child(button, true, false) as Button
	assert_object(b).override_failure_message("no button '%s'" % button).is_not_null()
	if b == null:
		return Vector2.ZERO
	return b.get_global_rect().get_center()


func _click_at(at: Vector2) -> void:
	_point_at(at)
	Boot.click_canvas(_main.get_viewport(), at, true)
	Boot.click_canvas(_main.get_viewport(), at, false)
	await Boot.settle(get_tree(), 2)


func _middle_button(at: Vector2, pressed: bool) -> void:
	var vp := _main.get_viewport()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_MIDDLE
	ev.pressed = pressed
	ev.position = vp.get_screen_transform() * at
	ev.global_position = ev.position
	vp.push_input(ev)


## Shifts the grid until the Cancel button's centre is near a free cell edge, so a Walls press would add a wall.
func _aim_at_free_wall_edge(at: Vector2) -> void:
	var base: Vector2 = _ed.pan_offset
	for dy in range(-18, 19):
		for dx in range(-18, 19):
			_ed.pan_offset = base + Vector2(dx, dy) * 2.0
			_point_at(at)
			var edge: Vector3i = _ed._get_edge_at_screen_pos(at)
			if edge.x < 0:
				continue
			var cell := Vector2i(edge.x, edge.y)
			if not _ed._is_valid_cell(cell):
				continue
			if _ed.free_walls.any(func(w: Dictionary) -> bool: return w["edge_cell"] == cell and w["edge_side"] == edge.z):
				continue
			return
	fail("no free cell edge under the Cancel button")


## One stroke of the brush: the mode, the terrain, the mouse.
func _paint(terrain: String, cell: Vector2i) -> void:
	_press("ModePaintButton")
	_press(terrain)
	await _click(cell)


## An empty cell of the table with nothing around it.
func _free_cell() -> Vector2i:
	for y in range(8, 22):
		for x in range(4, 26):
			var near := range(-1, 2).any(func(dx: int) -> bool: return range(-1, 2).any(func(dy: int) -> bool:
				return _ed.grid_cells.has(Vector2i(x + dx, y + dy))))
			if not near:
				return Vector2i(x, y)
	fail("no empty cell")
	return Vector2i.ZERO


func _objects(kind := "") -> Array:
	return _ed.placed_objects.filter(func(o: Dictionary) -> bool: return kind == "" or o.object_type == kind)


func _objects_at(cell: Vector2i) -> Array:
	return _ed.placed_objects.filter(func(o: Dictionary) -> bool: return o.cell == cell)


## The map as plain text, whatever order the lists have.
func _map() -> String:
	var rows: Array = _ed.grid_cells.keys().map(func(c: Vector2i) -> String: return "cell %s %d" % [c, _ed.grid_cells[c]])
	rows.append_array(_walls())
	rows.append_array(_ed.placed_objects.map(func(o: Dictionary) -> String:
		return "object %s %s %.3v" % [o.object_type, o.cell, o.offset]))
	rows.sort()
	return "\n".join(rows)


func _walls() -> Array:
	var rows: Array = _ed.wall_segments.map(func(w: Dictionary) -> String: return "wall %s side %d %s role %s taper %d" % [
		w.edge_cell, w.edge_side, w.wall_key, w.get("role", "full"), w.get("taper_dir", -1)])
	rows.sort()
	return rows


## The 3D table shows the editor's map.
func _table_shows_it() -> void:
	assert_dict(_main.terrain_overlay.grid_cells).is_equal(_ed.grid_cells)
	assert_int((_main.terrain_overlay._last_wall_segments as Array).size()).is_equal(_ed.wall_segments.size())
	assert_int((_main.terrain_overlay._last_objects as Array).size()).is_equal(_ed.placed_objects.size())


func test_the_first_open_shows_the_loaded_maps_counts() -> void:
	await _load(BOARD)
	await _open()
	assert_str((_ed._modular_status_label as Label).text).override_failure_message(
		"the first opening says the loaded map has no walls or objects").is_equal("Walls: 32 | Objects: 80")


## `before`: what the editor held when the game was loaded.
func test_the_first_stroke_keeps_the_loaded_map(before: String, test_parameters := [["nothing"], ["another map"]]) -> void:
	if before == "another map":
		await _open()
		_press("ModePlaceButton")
		await _click(Vector2i(10, 10))
		assert_int(_ed.placed_pieces.size()).is_equal(1)
		_press("Close")
	await _load(BOARD)
	assert_array([_ed.grid_cells.size(), _ed.wall_segments.size(), _objects().size()]).is_equal([107, 32, 80])
	await _open()
	var loaded := _map()
	var cell := _free_cell()
	await _paint("Ruins", cell)
	assert_int(int(_ed.grid_cells.get(cell, 0))).override_failure_message("the stroke painted nothing").is_equal(RUINS)
	assert_array([_ed.grid_cells.size(), _ed.wall_segments.size(), _objects().size()]) \
		.override_failure_message("cells, walls, objects after one stroke: %s" % [[_ed.grid_cells.size(), _ed.wall_segments.size(), _objects().size()]]) \
		.is_equal([108, 32, 80])
	_table_shows_it()
	_press("↶ Undo")
	assert_str(_map()).override_failure_message("Undo does not bring the loaded map back").is_equal(loaded)
	_table_shows_it()
	assert_bool((_ed._undo_btn as Button).disabled).override_failure_message("a step from before the load is left").is_true()


## A tree, a container or a mine stands on its terrain: it goes when its cell is painted over or erased, and only it.
func test_an_object_goes_with_the_terrain_under_it(kind: String, terrain: String, test_parameters := [
		["tree", "Ruins"], ["tree", "Erase"], ["mine", "Forest"], ["container", "Erase"]]) -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	var cell: Vector2i = _objects(kind)[0].cell
	var there := _objects_at(cell).size()
	await _paint(terrain, cell)
	assert_int(_objects_at(cell).size()).override_failure_message("a %s stands on the %s" % [kind, terrain]).is_equal(0)
	assert_int(_objects().size()).override_failure_message("other objects went too").is_equal(80 - there)
	assert_int(_ed.wall_segments.size()).is_equal(32)
	_press("↶ Undo")
	assert_str(_map()).is_equal(loaded)


## The corners of the blockers on the 3D table, in millimetres: the rectangle that stops moves and sight.
func _corners() -> Array:
	var rows: Array = _main.terrain_overlay._blocker_edges.map(func(edge: Array) -> Vector2i: return Vector2i((edge[0] * 1000.0).round()))
	rows.sort()
	return rows


## A blocker turned with R stands the same after a load, on the other player's table and after the next stroke there. Before,
## its turn was neither saved nor sent: it lay across, and moves and sight were measured against another rectangle.
func test_a_turned_blocker_keeps_its_turn(way: String, test_parameters := [["saved and loaded"], ["sent to the other player"]]) -> void:
	await _open()
	_press("ModePlaceButton")
	_ed.selected_prefab_key = "blocker_6x3"
	await _click(Vector2i(14, 10))
	var across := _corners()
	_press("↶ Undo")
	var turn := InputEventKey.new()
	turn.keycode = KEY_R
	turn.pressed = true
	_main.get_viewport().push_input(turn)
	await _click(Vector2i(14, 10))
	var placed := _corners()
	assert_int(placed.size()).is_equal(4)
	assert_array(placed).override_failure_message("R did not turn it").is_not_equal(across)
	if way == "saved and loaded":
		_press("Close")
		assert_int(_main.save_manager.save_game(PLAIN)).is_equal(OK)
		await _load(BOARD)
		await _load(PLAIN)
	else:
		var net: Node = _main.network_manager
		var room: Room = auto_free(Room.new())
		room.army_manager = _main.opr_army_manager
		room.is_host = true
		_main.network_manager = room
		_press("Close")
		_main.network_manager = net
		var maps := room.sent.filter(func(s: Array) -> bool: return s[0] == "sync_table_settings" and s[1][0].has("terrain_layout"))
		assert_int(maps.size()).is_equal(1)
		await _load(BOARD)
		net.remote_table_settings_changed.emit(maps[0][1][0])
		await Boot.settle(get_tree())
	assert_array(_corners()).override_failure_message("it lies across: %s, placed as %s" % [_corners(), placed]).is_equal(placed)
	await _open()
	await _paint("Forest", Vector2i(8, 12))
	assert_array(_corners()).is_equal(placed)


## A container covers two cells and is stored at the first: painting over the second takes it as well.
func test_a_container_goes_with_its_second_cell() -> void:
	await _load(BOARD)
	await _open()
	var cell: Vector2i = _objects("container")[0].cell
	await _paint("Erase", cell + Vector2i(1, 0))
	assert_int(_objects_at(cell).size()).override_failure_message("half a container stands on bare ground").is_equal(0)
	assert_int(_objects("container").size()).is_equal(3)


## S32 round four reader blocker: after save and reload, a visible piece object equal to the loaded
## container it replaced must not be taken for it; painting under the piece keeps its box.
func test_a_piece_object_equal_to_a_loaded_container_survives_a_stroke() -> void:
	await _load(BOARD)
	await _open()
	_ed.point_symmetry_enabled = false
	_press("ModePlaceButton")
	_ed.selected_prefab_key = "blocker_6x3"
	await _click(Vector2i(11, 15))
	_press("Close")
	assert_int(_main.save_manager.save_game(PLAIN)).is_equal(OK)
	await _load(BOARD)
	await _load(PLAIN)
	await _open()
	var before := _map()
	assert_int(_objects_at(Vector2i(11, 15)).size()).override_failure_message(
		"the blocker's own container is gone after the load").is_equal(1)
	await _paint("Ruins", Vector2i(12, 15))
	assert_str(_map()).override_failure_message(
		"painting under the piece took its container").is_equal(before)


## S32 round four: a loaded container stands on its anchor and its second cell. A piece covering the
## second cell takes it at once; a stroke elsewhere leaves it gone; Undo restores each step.
func test_a_piece_on_a_loaded_containers_second_cell_takes_it() -> void:
	await _load(BOARD)
	await _open()
	_ed.point_symmetry_enabled = false
	var container: Dictionary = _objects("container").filter(func(o: Dictionary) -> bool:
		return o.cell == Vector2i(11, 15))[0]
	assert_int(_objects("container").size()).is_equal(4)
	var before := _map()
	_press("ModePlaceButton")
	_ed.selected_prefab_key = "wald_9x9"
	await _click(Vector2i(12, 15))
	assert_bool(_ed.placed_objects.has(container)).override_failure_message(
		"the loaded container stayed under the forest's second cell").is_false()
	assert_int(_objects("container").size()).is_equal(3)
	var after_piece := _map()
	var objects_after_piece: Array = _objects().map(func(o: Dictionary) -> String: return str(o))
	objects_after_piece.sort()
	await _paint("Ruins", Vector2i(20, 16))
	var objects_now: Array = _objects().map(func(o: Dictionary) -> String: return str(o))
	objects_now.sort()
	assert_array(objects_now).override_failure_message(
		"a stroke on another empty cell changed the loaded objects").is_equal(objects_after_piece)
	assert_bool(_ed.placed_objects.has(container)).is_false()
	_press("↶ Undo")
	assert_str(_map()).override_failure_message(
		"Undo of the distant stroke did not restore the state before it").is_equal(after_piece)
	_press("↶ Undo")
	assert_str(_map()).override_failure_message(
		"Undo of the forest did not restore the loaded map").is_equal(before)


## Painting the terrain that is already there changes nothing.
func test_painting_the_same_terrain_keeps_its_trees() -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	await _paint("Forest", _objects("tree")[0].cell)
	assert_str(_map()).is_equal(loaded)


## A battle saved before the winner rule: a ruin at (12,12) whose last cell column a forest covers,
## with the eight flattened walls and trees it was saved with.
func _old_overlap_table() -> Dictionary:
	var pieces := [
		{"id": 1, "prefab_key": "ruine_9x9", "origin": Vector2i(12, 12), "rotation": 0,
			"flip": false, "seed": 1},
		{"id": 2, "prefab_key": "wald_9x9", "origin": Vector2i(14, 12), "rotation": 0,
			"flip": false, "seed": 2},
	]
	var old_walls: Array = []
	for w: Dictionary in TerrainPrefabs.wall_segments_for("ruine_9x9", Vector2i(12, 12), 0, false):
		old_walls.append({
			"edge_cell_x": w["edge_cell"].x, "edge_cell_y": w["edge_cell"].y,
			"edge_side": int(w["edge_side"]), "wall_key": str(w["wall_key"]),
			"length_inches": float(w["length_inches"]), "sub_position": int(w["sub_position"]),
			"role": str(w.get("role", "full")), "taper_dir": int(w.get("taper_dir", -1)),
		})
	var tree_rng := RandomNumberGenerator.new()
	tree_rng.seed = 2
	var old_objects: Array = []
	for o: Dictionary in TerrainPrefabs.decoration_for("wald_9x9", Vector2i(14, 12), tree_rng, 0, false):
		var cell: Vector2i = o["cell"]
		var offset: Vector2 = o["offset"]
		old_objects.append({
			"object_key": str(o["object_key"]), "cell_x": cell.x, "cell_y": cell.y,
			"offset_x": offset.x, "offset_y": offset.y,
			"object_type": str(o["object_type"]), "angle_deg": float(o.get("angle_deg", 0.0)),
		})
	return {
		"size_feet": [6, 4],
		"grid_rotation": 0.0,
		"deployment_type": 0,
		"grid_cells": {},
		"wall_segments": old_walls,
		"placed_objects": old_objects,
		"map_model": MapPieceData.encode(pieces, {}, [], {}),
	}


## A battle saved before the winner rule keeps its eight flattened walls through a deployment-zone
## change and Undo; closing the editor sends all eight to the guest.
func test_undo_after_a_zone_change_sends_the_old_battles_eight_walls() -> void:
	_main.save_manager._deserialize_map_layout(_old_overlap_table(), Vector2(6, 4))
	await Boot.settle(get_tree())
	await _open()
	assert_int(_ed.wall_segments.size()).override_failure_message("the old save lost its eight walls at load").is_equal(8)
	_ed._on_deployment_type_selected(1)
	_press("↶ Undo")
	assert_int(_ed.wall_segments.size()).override_failure_message("Undo after a zone change dropped the old battle's walls").is_equal(8)
	var sent_updates: Array = []
	_ed.layout_updated.connect(func(_cells: Dictionary, _size: Vector2, _rot: float, _walls: Array, _objects: Array) -> void:
		sent_updates.append(true))
	await _paint("Erase", _free_cell())
	assert_int(_ed.wall_segments.size()).override_failure_message("erasing an empty cell dropped the old battle's walls").is_equal(8)
	assert_int(_ed._redo_stack.size()).override_failure_message("erasing an empty cell discarded Redo").is_equal(1)
	assert_bool((_ed._redo_btn as Button).disabled).override_failure_message("erasing an empty cell disabled Redo").is_false()
	assert_int(sent_updates.size()).override_failure_message("erasing an empty cell sent an update").is_equal(0)
	var net: Node = _main.network_manager
	var room: Room = auto_free(Room.new())
	room.army_manager = _main.opr_army_manager
	room.is_host = true
	_main.network_manager = room
	_press("Close")
	_main.network_manager = net
	var maps := room.sent.filter(func(s: Array) -> bool:
		return s[0] == "sync_table_settings" and s[1][0].has("terrain_layout"))
	assert_int(maps.size()).is_equal(1)
	assert_int((maps[0][1][0]["terrain_layout"]["wall_segments"] as Array).size()).override_failure_message(
		"the guest was sent fewer than the old battle's eight walls").is_equal(8)


## A piece set on the loaded map brings its own trees; nothing else changes, and Undo takes only the piece.
func test_a_placed_piece_keeps_the_rest() -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	var tree: Vector2i = _objects("tree")[0].cell
	_press("ModePlaceButton")
	_ed.selected_prefab_key = "wald_9x9"
	await _click(tree)
	assert_int(_ed.placed_pieces.size()).is_equal(1)
	assert_int(_ed.wall_segments.size()).is_equal(32)
	var covered: Array = TerrainPrefabs.footprint_cells("wald_9x9", tree)
	var rng := RandomNumberGenerator.new()
	rng.seed = _ed.placed_pieces[0].seed
	assert_int(_objects().filter(func(o: Dictionary) -> bool: return covered.has(o.cell)).size()) \
		.override_failure_message("two sets of trees in one place") \
		.is_equal(TerrainPrefabs.decoration_for("wald_9x9", tree, rng).size())
	_press("↶ Undo")
	assert_str(_map()).is_equal(loaded)


func test_a_wall_taken_away_is_one_wall() -> void:
	await _load(BOARD)
	await _open()
	var wall: Dictionary = _ed.wall_segments[0]
	var toward: Vector2 = [Vector2(0, -0.45), Vector2(0.45, 0), Vector2(0, 0.45), Vector2(-0.45, 0)][wall.edge_side]
	var others := _walls()
	_press("ModeWallsButton")
	await _click(wall.edge_cell, toward)   # a click on a wall removes it
	assert_int(_ed.wall_segments.size()).is_equal(31)
	assert_array([_ed.grid_cells.size(), _objects().size()]).is_equal([107, 80])
	_press("↶ Undo")
	assert_array(_walls()).is_equal(others)


## Clear terrain asks and clears a loaded table; Save writes the map; a map file brings back the same cells and walls.
func test_clear_save_and_load_of_a_map_file() -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	var cells: Dictionary = _ed.grid_cells.duplicate()
	var walls := _walls()
	_ed.save_file_dialog.file_selected.emit(MAP_FILE)
	_ed.load_file_dialog.file_selected.emit(MAP_FILE)   # straight over the loaded table
	_press("ConfirmLoadButton")
	assert_dict(_ed.grid_cells).is_equal(cells)
	assert_array(_walls()).is_equal(walls)
	assert_str(_map()).override_failure_message("a map file loses the loaded map's trees").is_equal(loaded)
	_press("↶ Undo")
	assert_str(_map()).is_equal(loaded)
	_press("Clear terrain")
	assert_object(_ed.get_node_or_null("ClearConfirm")).override_failure_message("Clear terrain does not ask").is_not_null()
	if _ed.get_node_or_null("ClearConfirm") == null:
		return
	_press("ConfirmClearButton")
	assert_str(_map()).is_empty()
	_table_shows_it()
	_press("↶ Undo")
	assert_str(_map()).is_equal(loaded)
	_press("↷ Redo")
	assert_str(_map()).is_empty()
	_ed.load_file_dialog.file_selected.emit(MAP_FILE)
	if _ed.get_node_or_null("LoadConfirm") != null:
		_press("ConfirmLoadButton")
	assert_dict(_ed.grid_cells).is_equal(cells)
	assert_array(_walls()).is_equal(walls)
	assert_str(_map()).override_failure_message("a map file loses the cleared map's trees").is_equal(loaded)


## A saved game without terrain leaves nothing of the table before it, also not after the first stroke.
func test_a_game_without_terrain_leaves_an_empty_map(before: String, test_parameters := [["a placed piece"], ["a loaded map"]]) -> void:
	assert_int(_main.save_manager.save_game(PLAIN)).is_equal(OK)
	if before == "a loaded map":
		await _load(BOARD)
	await _open()
	if before == "a placed piece":
		_press("ModePlaceButton")
		await _click(Vector2i(10, 10))
	_press("Close")
	await _load(PLAIN)
	assert_str(_map()).is_empty()
	await _open()
	await _paint("Forest", Vector2i(12, 12))
	assert_dict(_ed.grid_cells).override_failure_message("the table before the load is back: %s" % [_ed.grid_cells]).is_equal({Vector2i(12, 12): FOREST})
	assert_array([_ed.wall_segments.size(), _objects().size()]).is_equal([0, 0])
	_press("↶ Undo")
	assert_str(_map()).is_empty()


## The host's map arrives while the guest holds a stroke: the stroke ends there. Its undo step was the map that is gone, and
## closing the editor would have sent that one back to the host.
func test_a_held_stroke_does_not_bring_the_replaced_map_back() -> void:
	await _load(BOARD)
	await _open()
	_press("ModePaintButton")
	_press("Ruins")
	var at := _spot(_free_cell())
	_point_at(at)
	Boot.click_canvas(_main.get_viewport(), at, true)
	assert_int(_ed.grid_cells.size()).is_equal(108)
	_main.network_manager.remote_table_settings_changed.emit({"terrain_layout": {"table_size": [6, 4], "grid_rotation": 0.0,
		"grid_cells": {"9,9": 2}, "wall_segments": [], "placed_objects": []}})
	_point_at(_spot(Vector2i(20, 10)))   # the mouse moves on, the button still down
	Boot.click_canvas(_main.get_viewport(), _spot(Vector2i(20, 10)), false)
	assert_bool((_ed._undo_btn as Button).disabled).override_failure_message("the replaced map is an undo step").is_true()
	_press("↶ Undo")
	assert_dict(_ed.grid_cells).is_equal({Vector2i(9, 9): FOREST})
	await _paint("Ruins", Vector2i(20, 10))
	_press("↶ Undo")
	assert_dict(_ed.grid_cells).is_equal({Vector2i(9, 9): FOREST})


## Auto-Generate makes a new map: the loaded one goes, and Undo brings it back.
func test_auto_generate_replaces_the_loaded_map() -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	_press("Auto-Generate Layout")
	var made := {}
	for p: Dictionary in _ed.placed_pieces:
		for c: Vector2i in TerrainPrefabs.footprint_cells(p.prefab_key, p.origin, p.rotation, p.flip):
			made[c] = true
	assert_array(_ed.grid_cells.keys().filter(func(c: Vector2i) -> bool: return not made.has(c))) \
		.override_failure_message("cells of the loaded map under the new one").is_empty()
	_press("↶ Undo")
	assert_str(_map()).is_equal(loaded)


## The guest got the table from the host: a table of another size than the editor's first one, with walls and trees. The
## guest opens the editor and paints; the host gets the whole map back, not the one cell.
func test_a_guests_stroke_keeps_the_hosts_map() -> void:
	_main.network_manager.remote_table_settings_changed.emit({"table_size": [4, 4]})
	_main.network_manager.remote_table_settings_changed.emit({"terrain_layout": {"table_size": [4, 4], "grid_rotation": 0.0,
		"grid_cells": {"11,11": 2, "12,11": 2, "7,8": 1},
		"wall_segments": [{"edge_cell_x": 7, "edge_cell_y": 8, "edge_side": 0, "wall_key": "__proc__", "length_inches": 3.0,
			"sub_position": 0, "role": "crumble_a", "taper_dir": 1}],
		"placed_objects": [{"object_key": "tree", "object_type": "tree", "cell_x": 11, "cell_y": 11, "offset_x": 0.4, "offset_y": 0.6}]}})
	await Boot.settle(get_tree())
	var synced := _map()
	assert_int(_ed.grid_cells.size()).is_equal(3)
	await _open()
	assert_str(_map()).override_failure_message("opening the editor wiped the host's map").is_equal(synced)
	await _paint("Ruins", Vector2i(9, 13))
	assert_array([_ed.grid_cells.size(), _ed.wall_segments.size(), _objects().size()]).is_equal([4, 1, 1])
	_table_shows_it()
	_press("↶ Undo")
	assert_str(_map()).is_equal(synced)


## A press on a question's Cancel button must not paint the map beneath it; the first map press after Cancel paints again.
func test_cancel_of_a_question_does_not_paint_the_map(question: String, tool: String, test_parameters := [
		["Clear", "Place"], ["Clear", "Walls"], ["Load", "Place"], ["Load", "Walls"]]) -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	_press("Mode%sButton" % tool)
	if question == "Clear":
		_press("Clear terrain")
	else:
		_ed.load_file_dialog.file_selected.emit(MAP_FILE)
	var sheet_name := "%sConfirm" % question
	assert_object(_ed.get_node_or_null(sheet_name)).override_failure_message("%s does not ask" % question).is_not_null()
	if _ed.get_node_or_null(sheet_name) == null:
		return
	await Boot.settle(get_tree(), 2)
	var at := _button_centre("Cancel%sButton" % question)
	if tool == "Walls":
		_aim_at_free_wall_edge(at)
	else:
		_point_at(at)
		assert_bool(_ed._is_valid_cell(_ed._get_cell_at_screen_pos(at))).override_failure_message("the Cancel button is not over a table cell").is_true()
	await _click_at(at)
	assert_object(_ed.get_node_or_null(sheet_name)).override_failure_message("Cancel did not close the question").is_null()
	assert_str(_map()).override_failure_message("Cancel left the %s tool's mark on the map" % tool).is_equal(loaded)
	assert_int(_ed.placed_pieces.size()).is_equal(0)
	assert_bool((_ed._undo_btn as Button).disabled).override_failure_message("Cancel left an undo step").is_true()
	if tool == "Place":
		await _click(_free_cell())
		assert_int(_ed.placed_pieces.size()).override_failure_message("the map stays deaf after Cancel").is_equal(1)


## A press on a question's Confirm button must not leave a piece from the press in the undo history; one Ctrl+Z brings
## the map back whole, and the next map press paints at once.
func test_confirm_of_a_question_leaves_no_extra_piece_in_undo() -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	_press("ModePlaceButton")
	_press("Clear terrain")
	assert_object(_ed.get_node_or_null("ClearConfirm")).override_failure_message("Clear terrain does not ask").is_not_null()
	if _ed.get_node_or_null("ClearConfirm") == null:
		return
	await Boot.settle(get_tree(), 2)
	var at := _button_centre("ConfirmClearButton")
	_point_at(at)
	assert_bool(_ed._is_valid_cell(_ed._get_cell_at_screen_pos(at))).override_failure_message("the Confirm button is not over a table cell").is_true()
	await _click_at(at)
	assert_object(_ed.get_node_or_null("ClearConfirm")).override_failure_message("Confirm did not close the question").is_null()
	assert_str(_map()).override_failure_message("the map is not clear after Confirm").is_empty()
	assert_int(_ed._undo_stack.size()).override_failure_message("Confirm left more than one undo step").is_equal(1)
	var undo := InputEventKey.new()
	undo.keycode = KEY_Z
	undo.ctrl_pressed = true
	undo.pressed = true
	_main.get_viewport().push_input(undo)
	var up := InputEventKey.new()
	up.keycode = KEY_Z
	up.ctrl_pressed = true
	up.pressed = false
	_main.get_viewport().push_input(up)
	await Boot.settle(get_tree(), 2)
	assert_str(_map()).override_failure_message("one Ctrl+Z brought an extra piece back").is_equal(loaded)
	assert_int(_ed._undo_stack.size()).override_failure_message("the extra press left an undo step").is_equal(0)
	_table_shows_it()
	await _click(_free_cell())
	assert_int(_ed.placed_pieces.size()).override_failure_message("the map stays deaf after Confirm").is_equal(1)


## An open question ends a held middle-button pan: after its release is lost under the question, moving the
## mouse without a button must not slide the map.
func test_a_held_pan_ends_when_a_question_opens(question: String, test_parameters := [["Clear"], ["Load"]]) -> void:
	await _load(BOARD)
	await _open()
	if question == "Load":
		_ed.save_file_dialog.file_selected.emit(MAP_FILE)
	var vp := _main.get_viewport()
	var from := _spot(Vector2i(12, 12))
	var mid := from + Vector2(40.0, 20.0)
	_point_at(from)
	_middle_button(from, true)
	Boot.motion_canvas(vp, mid)
	var panned: Vector2 = _ed.pan_offset
	assert_bool(panned != Vector2.ZERO).override_failure_message("fixture: the middle drag did not pan the map").is_true()
	if question == "Clear":
		_press("Clear terrain")
	else:
		_ed.load_file_dialog.file_selected.emit(MAP_FILE)
	var sheet_name := "%sConfirm" % question
	assert_object(_ed.get_node_or_null(sheet_name)).override_failure_message("%s does not ask" % question).is_not_null()
	if _ed.get_node_or_null(sheet_name) == null:
		return
	await Boot.settle(get_tree(), 2)
	var cancel := _button_centre("Cancel%sButton" % question)
	_middle_button(cancel, false)
	_press("Cancel%sButton" % question)
	await Boot.settle(get_tree(), 2)
	var closed_at: Vector2 = _ed.pan_offset
	Boot.motion_canvas(vp, mid + Vector2(80.0, 30.0))
	assert_that(_ed.pan_offset).override_failure_message("the map kept sliding after the question closed").is_equal(closed_at)


## A held paint stroke ends with exactly one undo step when a question opens; the release under the question
## must not leave the stroke running.
func test_a_held_stroke_ends_with_one_undo_when_a_question_opens(question: String, test_parameters := [["Clear"], ["Load"]]) -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	if question == "Load":
		_ed.save_file_dialog.file_selected.emit(MAP_FILE)
	_press("ModePaintButton")
	_press("Ruins")
	var undo_before: int = _ed._undo_stack.size()
	var at := _spot(_free_cell())
	_point_at(at)
	Boot.click_canvas(_main.get_viewport(), at, true)
	assert_bool(_ed.is_painting).override_failure_message("fixture: the press started no paint stroke").is_true()
	if question == "Clear":
		_press("Clear terrain")
	else:
		_ed.load_file_dialog.file_selected.emit(MAP_FILE)
	var sheet_name := "%sConfirm" % question
	assert_object(_ed.get_node_or_null(sheet_name)).override_failure_message("%s does not ask" % question).is_not_null()
	if _ed.get_node_or_null(sheet_name) == null:
		return
	await Boot.settle(get_tree(), 2)
	Boot.click_canvas(_main.get_viewport(), _button_centre("Cancel%sButton" % question), false)
	_press("Cancel%sButton" % question)
	await Boot.settle(get_tree(), 2)
	assert_int(_ed._undo_stack.size()).override_failure_message("the stroke did not end with one undo step").is_equal(undo_before + 1)
	assert_str(_map()).override_failure_message("Cancel did not keep the finished stroke").is_not_equal(loaded)
	_press("↶ Undo")
	assert_str(_map()).override_failure_message("one Undo did not take the whole stroke back").is_equal(loaded)
	assert_int(_ed._undo_stack.size()).is_equal(undo_before)
