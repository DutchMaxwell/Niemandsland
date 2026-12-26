extends GdUnitTestSuite
## A loaded table keeps its terrain when the map is edited: the saved game is loaded through the save manager, the editor is
## opened with its button and the grid is clicked with the mouse. Before the fix the first stroke rebuilt the map from the
## editor's own lists, which a load left empty (or full of the table before it): every cell, wall and tree was gone and Undo
## led to an empty map.
## Real: the main scene, the save file, the editor's buttons and mouse, the 3D overlay that shows the map.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const BOARD := "res://assets/tutorial/tutorial_board.nml"   # 107 cells, 32 walls, 80 trees, containers, mines and signs
const PLAIN := "user://test_loaded_map_plain.nml"
const MAP_FILE := "user://test_loaded_map.json"
const RUINS := 1
const FOREST := 2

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


func _click(cell: Vector2i, edge := Vector2.ZERO) -> void:
	var at := _spot(cell, edge)
	var move := InputEventMouseMotion.new()   # without a screen the grid asks the engine's Input where the mouse is
	move.position = _main.get_viewport().get_screen_transform() * at
	move.global_position = move.position
	Input.parse_input_event(move)
	Input.flush_buffered_events()
	assert_that(_ed._get_cell_at_screen_pos(at)).override_failure_message("the mouse is not over the cell").is_equal(cell)
	Boot.motion_canvas(_main.get_viewport(), at)
	Boot.click_canvas(_main.get_viewport(), at, true)
	Boot.click_canvas(_main.get_viewport(), at, false)
	await get_tree().process_frame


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


## A container covers two cells and is stored at the first: painting over the second takes it as well.
func test_a_container_goes_with_its_second_cell() -> void:
	await _load(BOARD)
	await _open()
	var cell: Vector2i = _objects("container")[0].cell
	await _paint("Erase", cell + Vector2i(1, 0))
	assert_int(_objects_at(cell).size()).override_failure_message("half a container stands on bare ground").is_equal(0)
	assert_int(_objects("container").size()).is_equal(3)


## Painting the terrain that is already there changes nothing.
func test_painting_the_same_terrain_keeps_its_trees() -> void:
	await _load(BOARD)
	await _open()
	var loaded := _map()
	await _paint("Forest", _objects("tree")[0].cell)
	assert_str(_map()).is_equal(loaded)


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
	assert_array(_objects()).override_failure_message("a map file has no trees: these are the cleared map's").is_empty()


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
