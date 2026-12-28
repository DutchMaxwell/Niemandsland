extends GdUnitTestSuite
## The game save carries the map editor's source model beside the flattened map. A valid model restores
## the pieces, cells, free walls and loaded map so they stay editable; an older save, an invalid model
## or an unknown piece falls back to the flattened map; a guest stays on that flat route.

const SCENE := preload("res://scenes/map_layout.tscn")
const FOREST := 2


class FakeNet extends "res://test/support/presence_stub_net.gd":
	var is_host := false
	func is_multiplayer_active() -> bool:
		return true


func _editor() -> Control:
	var ed: Control = auto_free(SCENE.instantiate())
	add_child(ed)
	await get_tree().process_frame
	return ed


func _table() -> Node3D:
	var script := GDScript.new()
	script.source_code = "extends Node3D\nvar table_size := Vector2(6, 4)\nvar biome := \"temperate_grassland\"\n"
	script.reload()
	var table := Node3D.new()
	table.set_script(script)
	add_child(table)
	auto_free(table)
	return table


func _save_manager(ed: Control) -> SaveManager:
	var sm: SaveManager = auto_free(SaveManager.new())
	add_child(sm)
	sm.map_layout_editor = ed
	sm.table = _table()
	return sm


func test_a_saved_game_keeps_a_piece_editable_after_load() -> void:
	var ed := await _editor()
	ed.free_cells[Vector2i(4, 4)] = FOREST
	ed.place_prefab("wald_9x9", Vector2i(12, 12), 90, true, false)
	ed.placed_pieces[0]["seed"] = 4242
	ed.free_walls.append({"edge_cell": Vector2i(4, 4), "edge_side": 2, "wall_key": "__proc__",
		"length_inches": 3.0, "sub_position": 0, "role": "crumble_steep", "taper_dir": 2})
	ed._rebuild_derived()
	var sm := _save_manager(ed)
	var table_data: Dictionary = sm._serialize_table()
	assert_bool(table_data.has("map_model")).override_failure_message("the save has no map model").is_true()
	var restored: Dictionary = JSON.parse_string(JSON.stringify(table_data))
	var second := await _editor()
	sm.map_layout_editor = second
	sm._deserialize_map_layout(restored, Vector2(6, 4))
	assert_int(second.placed_pieces.size()).is_equal(1)
	assert_str(str(second.placed_pieces[0]["prefab_key"])).is_equal("wald_9x9")
	assert_int(int(second.placed_pieces[0]["rotation"])).is_equal(90)
	assert_bool(bool(second.placed_pieces[0]["flip"])).is_true()
	assert_int(int(second.placed_pieces[0]["seed"])).is_equal(4242)
	assert_int(int(second.free_cells.get(Vector2i(4, 4), -1))).is_equal(FOREST)
	assert_int(second.free_walls.size()).is_equal(1)
	assert_str(str(second.free_walls[0]["role"])).is_equal("crumble_steep")
	assert_int(int(second.free_walls[0]["taper_dir"])).is_equal(2)
	second.editor_mode = second.EditorMode.MOVE_PIECES
	second._selected_piece_id = int(second.placed_pieces[0]["id"])
	second._rotate_active()
	assert_int(int(second.placed_pieces[0]["rotation"])).is_equal(180)
	second._delete_selected_piece()
	assert_int(second.placed_pieces.size()).is_equal(0)
	second.undo()
	assert_int(second.placed_pieces.size()).is_equal(1)
	assert_int(int(second.placed_pieces[0]["rotation"])).is_equal(180)
	second.undo()
	assert_int(int(second.placed_pieces[0]["rotation"])).is_equal(90)


func test_an_old_save_without_the_model_uses_the_flat_map_and_clears_the_editor() -> void:
	var ed := await _editor()
	ed.place_prefab("wald_9x9", Vector2i(12, 12), 0, false, false)
	ed._rebuild_derived()
	var sm := _save_manager(ed)
	var flat := {
		"size_feet": [6, 4],
		"grid_rotation": 0.0,
		"deployment_type": 0,
		"grid_cells": {"4,4": FOREST},
		"wall_segments": [{"edge_cell_x": 4, "edge_cell_y": 4, "edge_side": 1,
			"wall_key": "__proc__", "length_inches": 3.0, "sub_position": 0}],
		"placed_objects": [{"object_key": "tree", "object_type": "tree", "cell_x": 4, "cell_y": 4,
			"offset_x": 0.4, "offset_y": 0.6}],
	}
	sm._deserialize_map_layout(flat, Vector2(6, 4))
	assert_int(ed.placed_pieces.size()).is_equal(0)
	assert_int(int(ed.grid_cells.get(Vector2i(4, 4), -1))).is_equal(FOREST)
	assert_int(ed.wall_segments.size()).is_equal(1)
	assert_int(ed.placed_objects.size()).is_equal(1)
	assert_bool(ed._undo_stack.is_empty()).is_true()


func test_an_unknown_piece_in_the_model_falls_back_to_the_flat_map() -> void:
	var ed := await _editor()
	var sm := _save_manager(ed)
	var table_data := {
		"size_feet": [6, 4],
		"grid_rotation": 0.0,
		"deployment_type": 0,
		"grid_cells": {"5,5": 1},
		"wall_segments": [],
		"placed_objects": [],
		"map_model": {
			"placed_pieces": [{"prefab_key": "not_a_piece", "origin_x": 9, "origin_y": 9,
				"rotation": 0, "flip": false, "seed": 1}],
			"free_cells": {},
			"free_walls": [],
			"loaded_map": {},
		},
	}
	sm._deserialize_map_layout(table_data, Vector2(6, 4))
	assert_int(ed.placed_pieces.size()).is_equal(0)
	assert_int(int(ed.grid_cells.get(Vector2i(5, 5), -1))).is_equal(1)
	assert_int(ed.grid_cells.size()).is_equal(1)


func test_a_guest_stays_on_the_flat_layout() -> void:
	var ed := await _editor()
	var sm := _save_manager(ed)
	var guest := FakeNet.new()
	add_child(guest)
	auto_free(guest)
	sm.network_manager = guest
	var table_data := {
		"size_feet": [6, 4],
		"grid_rotation": 0.0,
		"deployment_type": 0,
		"grid_cells": {"5,5": 1},
		"wall_segments": [],
		"placed_objects": [],
		"map_model": {
			"placed_pieces": [{"prefab_key": "wald_9x9", "origin_x": 12, "origin_y": 12,
				"rotation": 0, "flip": false, "seed": 7}],
			"free_cells": {"4,4": FOREST},
			"free_walls": [],
			"loaded_map": {},
		},
	}
	sm._deserialize_map_layout(table_data, Vector2(6, 4))
	assert_int(ed.placed_pieces.size()).is_equal(0)
	assert_int(int(ed.grid_cells.get(Vector2i(5, 5), -1))).is_equal(1)
	assert_bool(ed.grid_cells.has(Vector2i(4, 4))).is_false()


func test_a_loaded_maps_objects_survive_a_save_and_load_with_the_model() -> void:
	var ed := await _editor()
	var tree := {"object_key": "tree", "object_type": "tree", "cell": Vector2i(4, 4),
		"offset": Vector2(0.4, 0.6), "angle_deg": 0.0}
	ed.apply_synced_layout({Vector2i(4, 4): FOREST}, [], [tree], 0.0, Vector2(6, 4))
	ed.place_prefab("wald_9x9", Vector2i(12, 12), 0, false, false)
	ed._rebuild_derived()
	var sm := _save_manager(ed)
	var restored: Dictionary = JSON.parse_string(JSON.stringify(sm._serialize_table()))
	var second := await _editor()
	sm.map_layout_editor = second
	sm._deserialize_map_layout(restored, Vector2(6, 4))
	assert_int(second.placed_pieces.size()).is_equal(1)
	assert_bool(second.placed_objects.any(func(o: Dictionary) -> bool:
		return o.object_type == "tree" and o.cell == Vector2i(4, 4))).is_true()
	assert_bool(second.placed_objects.size() > 1).is_true()
