extends GdUnitTestSuite
## A lava crater stays on the same mine after two save/load cycles and a distant terrain stroke.
## The table is loaded from the tutorial board, a blocker is placed over a mine and deleted in Move
## Pieces, then the battle is saved, reloaded, saved and reloaded again. Painting an empty cell far
## away must not rebuild the loaded objects in another order and move the visible crater.
## Real: the main scene, the save file, the editor's buttons and mouse, the 3D overlay.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const MapPieceData := preload("res://scripts/map_piece_data.gd")
const BOARD := "res://assets/tutorial/tutorial_board.nml"
const PLAIN := "user://test_loaded_map_crater.nml"
const RUINS := 1
const MINE_A := {"cell": Vector2i(3, 15), "offset": Vector2(0.71045, 0.22755)}
const MINE_B := {"cell": Vector2i(4, 15), "offset": Vector2(0.27665, 0.33051)}
const DISTANT := Vector2i(20, 16)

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
	if FileAccess.file_exists(PLAIN):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PLAIN))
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


func _spot(cell: Vector2i, edge := Vector2.ZERO) -> Vector2:
	var rect: Rect2 = _ed._get_zoomed_grid_rect()
	var size: Vector2 = rect.size / (_ed.table_size_feet * 12.0) * 3.0
	var from_centre: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5) + edge - Vector2(_ed._calculate_grid_dimensions()) / 2.0) * size
	var local := rect.get_center() + from_centre.rotated(deg_to_rad(_ed.grid_rotation_degrees))
	return (_ed.grid_container as Control).get_global_transform_with_canvas() * local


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


func _paint(terrain: String, cell: Vector2i) -> void:
	_press("ModePaintButton")
	_press(terrain)
	await _click(cell)


func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	_main.get_viewport().push_input(ev)
	await Boot.settle(get_tree(), 2)


func _mine_index(mark: Dictionary) -> int:
	var want_cell: Vector2i = mark["cell"]
	var want_offset: Vector2 = mark["offset"]
	for i in _ed.placed_objects.size():
		var o: Dictionary = _ed.placed_objects[i]
		if o.get("object_type", "") != "mine" or o.get("cell", Vector2i.ZERO) != want_cell:
			continue
		if (o.get("offset", Vector2.ZERO) as Vector2).distance_to(want_offset) < 0.01:
			return i
	return -1


func _crater_at(mark: Dictionary) -> bool:
	var overlay: Node3D = _main.terrain_overlay
	var dims: Vector2i = overlay._calculate_grid_dims(_main.table.table_size)
	var cell_size: float = overlay.GRID_SIZE_INCHES * overlay.INCHES_TO_METERS
	var cell: Vector2i = mark["cell"]
	var offset: Vector2 = mark["offset"]
	var local_x: float = (cell.x - dims.x / 2.0 + offset.x) * cell_size
	var local_z: float = (cell.y - dims.y / 2.0 + offset.y) * cell_size
	var rot: float = deg_to_rad(float(overlay._last_obj_rotation))
	var pos := Vector2(local_x * cos(rot) - local_z * sin(rot), local_x * sin(rot) + local_z * cos(rot))
	return (overlay._crater_positions as Array).any(func(p: Vector2) -> bool: return p.distance_to(pos) < 0.0001)


func test_a_distant_stroke_keeps_the_lava_crater_after_two_loads() -> void:
	await _load(BOARD)
	_main.terrain_overlay.set_biome("volcanic_ash")
	await Boot.settle(get_tree())
	_ed.point_symmetry_enabled = false
	await _open()
	_press("ModePlaceButton")
	_ed.selected_prefab_key = "blocker_6x3"
	await _key(KEY_R)
	await _click(Vector2i(3, 15))
	assert_int(_ed.placed_pieces.size()).override_failure_message("fixture: the blocker did not stand").is_equal(1)
	var blocker_cells: Array = _ed._piece_cells(_ed.placed_pieces[0])
	assert_array(blocker_cells).override_failure_message("fixture: the turned blocker does not cover both cells").contains_exactly([
		Vector2i(3, 15), Vector2i(3, 16)])
	_press("ModeMoveButton")
	await _click(Vector2i(3, 15))
	await _key(KEY_DELETE)
	assert_int(_ed.placed_pieces.size()).override_failure_message("fixture: the blocker stayed").is_equal(0)
	assert_int(_mine_index(MINE_A)).override_failure_message("fixture: mine A is gone").is_not_equal(-1)
	assert_int(_mine_index(MINE_B)).override_failure_message("fixture: mine B is gone").is_not_equal(-1)
	_press("Close")
	assert_int(_main.save_manager.save_game(PLAIN)).is_equal(OK)
	await _load(BOARD)
	await _load(PLAIN)
	assert_int(_main.save_manager.save_game(PLAIN)).is_equal(OK)
	await _load(BOARD)
	await _load(PLAIN)
	var before: Array = (_main.terrain_overlay._crater_positions as Array).duplicate()
	var crater_on_a_before := _crater_at(MINE_A)
	var crater_on_b_before := _crater_at(MINE_B)
	assert_bool(crater_on_a_before != crater_on_b_before).override_failure_message(
		"fixture: neither or both of the two nearby mines carry the crater").is_true()
	await _open()
	await _paint("Ruins", DISTANT)
	assert_int(int(_ed.grid_cells.get(DISTANT, 0))).override_failure_message("the distant stroke painted nothing").is_equal(RUINS)
	await Boot.settle(get_tree(), 2)
	assert_array(_main.terrain_overlay._crater_positions as Array).override_failure_message(
		"a distant stroke moved the lava crater (before A=%s B=%s, after A=%s B=%s)" % [
			crater_on_a_before, crater_on_b_before, _crater_at(MINE_A), _crater_at(MINE_B)]) \
		.is_equal(before)


func test_an_old_battle_keeps_a_saved_object_a_piece_does_not_derive_when_a_piece_is_placed_elsewhere() -> void:
	var pieces := [{"id": 1, "prefab_key": "wald_9x9", "origin": Vector2i(2, 2), "rotation": 0,
		"flip": false, "seed": 1}]
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var saved_objects: Array = []
	var derived: Array = TerrainPrefabs.decoration_for("wald_9x9", Vector2i(2, 2), rng, 0, false)
	for i in range(derived.size()):
		if i == 1:
			continue
		var o: Dictionary = derived[i]
		var offset: Vector2 = o["offset"] + (Vector2(0.03, 0.03) if i == 2 else Vector2.ZERO)
		saved_objects.append({"object_key": str(o["object_key"]), "cell_x": o["cell"].x, "cell_y": o["cell"].y,
			"offset_x": offset.x, "offset_y": offset.y, "object_type": str(o["object_type"]), "angle_deg": 0.0})
	saved_objects.append({"object_key": "mine", "cell_x": 10, "cell_y": 10, "offset_x": 0.5, "offset_y": 0.5,
		"object_type": "mine", "angle_deg": 0.0})
	var table := {"size_feet": [6, 4], "grid_rotation": 0.0, "deployment_type": 0, "grid_cells": {},
		"wall_segments": [], "placed_objects": saved_objects,
		"map_model": MapPieceData.encode(pieces, {}, [], {})}
	_main.save_manager._deserialize_map_layout(table, Vector2(6, 4))
	await Boot.settle(get_tree())
	var before: Array = _ed.placed_objects.duplicate(true)
	assert_int(before.size()).override_failure_message("fixture: the old saved objects did not load").is_equal(saved_objects.size())
	await _open()
	_ed.point_symmetry_enabled = false
	_press("ModePlaceButton")
	_ed.selected_prefab_key = "ruine_9x9"
	await _click(Vector2i(12, 13))
	assert_int(_ed.placed_pieces.size()).override_failure_message("fixture: the distant piece did not stand").is_equal(2)
	assert_array(_ed.placed_objects).override_failure_message(
		"a distant piece dropped or moved an object of the old battle").is_equal(before)
