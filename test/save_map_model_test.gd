extends GdUnitTestSuite
## The game save carries the map editor's source model beside the flattened map. A valid model restores
## the pieces, cells, free walls and loaded map so they stay editable; an older save, an invalid model
## or an unknown piece falls back to the flattened map; a guest stays on that flat route.

const SCENE := preload("res://scenes/map_layout.tscn")
const FOREST := 2
const MapPieceData := preload("res://scripts/map_piece_data.gd")


class FakeNet extends "res://test/support/presence_stub_net.gd":
	var is_host := false
	func is_multiplayer_active() -> bool:
		return true


class FakeOverlay extends Node3D:
	var walls: Array = []
	var objects: Array = []

	func update_overlay(_cells: Dictionary, _size: Vector2, _rot: float) -> void:
		pass

	func update_wall_models(segments: Array, _size: Vector2, _rot: float) -> void:
		walls = segments

	func update_placed_objects(items: Array, _size: Vector2, _rot: float) -> void:
		objects = items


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


## An old battle saved before the winner rule: a ruin whose last cell column a forest covers, with
## the flattened walls and trees it was saved with (three walls and the trees on the covered cells
## no longer derive from the source model).
func _old_overlap_save() -> Dictionary:
	var pieces := [
		{"id": 1, "prefab_key": "ruine_9x9", "origin": Vector2i(2, 2), "rotation": 0,
			"flip": false, "seed": 1},
		{"id": 2, "prefab_key": "wald_9x9", "origin": Vector2i(4, 2), "rotation": 0,
			"flip": false, "seed": 2},
	]
	var old_walls: Array = []
	for w: Dictionary in TerrainPrefabs.wall_segments_for("ruine_9x9", Vector2i(2, 2), 0, false):
		old_walls.append({
			"edge_cell_x": w["edge_cell"].x, "edge_cell_y": w["edge_cell"].y,
			"edge_side": int(w["edge_side"]), "wall_key": str(w["wall_key"]),
			"length_inches": float(w["length_inches"]), "sub_position": int(w["sub_position"]),
			"role": str(w.get("role", "full")), "taper_dir": int(w.get("taper_dir", -1)),
		})
	var tree_rng := RandomNumberGenerator.new()
	tree_rng.seed = 2
	var old_objects: Array = []
	for o: Dictionary in TerrainPrefabs.decoration_for("wald_9x9", Vector2i(4, 2), tree_rng, 0, false):
		var cell: Vector2i = o["cell"]
		var offset: Vector2 = o["offset"]
		old_objects.append({
			"object_key": str(o["object_key"]), "cell_x": cell.x, "cell_y": cell.y,
			"offset_x": offset.x, "offset_y": offset.y,
			"object_type": str(o["object_type"]), "angle_deg": float(o.get("angle_deg", 0.0)),
		})
	var cells := {}
	for x in range(2, 7):
		for y in range(2, 5):
			cells["%d,%d" % [x, y]] = FOREST if x >= 4 else 1
	return {
		"old_walls": old_walls,
		"old_objects": old_objects,
		"table_data": {
			"size_feet": [6, 4],
			"grid_rotation": 0.0,
			"deployment_type": 0,
			"grid_cells": cells,
			"wall_segments": old_walls,
			"placed_objects": old_objects,
			"map_model": MapPieceData.encode(pieces, {}, [], {}),
		},
	}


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


## S32 round four: a loaded container whose two cells lie on both sides of a piece edge follows the
## piece: placing over its second cell takes it, Undo brings it back, Redo takes it again, and
## deleting the piece brings it back.
func test_a_loaded_container_across_a_piece_edge_goes_and_returns() -> void:
	var ed := await _editor()
	var container := {"object_key": "container", "object_type": "container", "cell": Vector2i(20, 20),
		"offset": Vector2(1.0, 0.5), "angle_deg": 0.0}
	ed.apply_synced_layout({Vector2i(20, 20): FOREST, Vector2i(21, 20): FOREST}, [], [container], 0.0, Vector2(6, 4))
	ed.place_prefab("ruine_9x9", Vector2i(21, 20), 0, false, false)
	assert_int(ed.placed_objects.size()).override_failure_message(
		"a loaded container across the piece edge stayed").is_equal(0)
	ed.undo()
	assert_int(ed.placed_objects.size()).override_failure_message(
		"Undo of the piece did not bring the loaded container back").is_equal(1)
	ed.redo()
	assert_int(ed.placed_objects.size()).override_failure_message(
		"Redo of the piece did not take the loaded container again").is_equal(0)
	ed.editor_mode = ed.EditorMode.MOVE_PIECES
	ed._selected_piece_id = int(ed.placed_pieces[0]["id"])
	ed._delete_selected_piece()
	assert_int(ed.placed_objects.size()).override_failure_message(
		"removing the piece did not bring the loaded container back").is_equal(1)


## S32: a battle saved before the winner rule keeps the walls and objects it was saved with, not the
## newly derived ones. The old save has both the source model and the flattened arrays; the model is
## restored editable, but the running battle keeps the flattened walls (including those of a piece
## whose cell a later piece won) on the editor and on the 3D overlay the rules read.
func test_an_old_battle_save_keeps_the_walls_it_was_saved_with() -> void:
	var ed := await _editor()
	var sm := _save_manager(ed)
	var overlay := FakeOverlay.new()
	add_child(overlay)
	auto_free(overlay)
	sm.terrain_overlay = overlay
	var fixture := _old_overlap_save()
	var old_walls: Array = fixture["old_walls"]
	var old_objects: Array = fixture["old_objects"]
	var restored: Dictionary = JSON.parse_string(JSON.stringify(fixture["table_data"]))
	sm._deserialize_map_layout(restored, Vector2(6, 4))
	var wall_sig := func(items: Array) -> Array:
		return items.map(func(w: Dictionary) -> String:
			return "%d,%d|%d|%s|%d" % [w["edge_cell"].x, w["edge_cell"].y, int(w["edge_side"]),
				str(w["wall_key"]), int(w["sub_position"])])
	assert_int(old_walls.size()).is_equal(8)
	assert_int(old_objects.size()).is_greater(0)
	assert_bool(old_objects.any(func(o: Dictionary) -> bool: return int(o["cell_x"]) == 4)).is_true()
	assert_int(ed.placed_pieces.size()).is_equal(2)
	assert_int(ed.wall_segments.size()).override_failure_message(
		"the loaded battle lost the walls it was saved with").is_equal(old_walls.size())
	assert_int(overlay.walls.size()).override_failure_message(
		"the 3D overlay did not get the saved walls").is_equal(old_walls.size())
	assert_array(wall_sig.call(ed.wall_segments)).is_equal(wall_sig.call(overlay.walls))
	var lost_cell_walls: Array = ed.wall_segments.filter(func(w: Dictionary) -> bool:
		return w["edge_cell"] in [Vector2i(4, 3), Vector2i(4, 4)])
	assert_int(lost_cell_walls.size()).is_equal(3)
	assert_int(ed.placed_objects.size()).is_equal(old_objects.size())
	assert_bool(ed.placed_objects.any(func(o: Dictionary) -> bool:
		return o["cell"] == Vector2i(4, 3))).is_true()


## Undo after a change that is not a piece change must put back the walls and objects exactly as
## they stood, also when the loaded battle predates the winner rule and kept flattened arrays.
func test_undo_after_a_zone_change_keeps_the_old_battles_walls() -> void:
	var ed := await _editor()
	var sm := _save_manager(ed)
	var overlay := FakeOverlay.new()
	add_child(overlay)
	auto_free(overlay)
	sm.terrain_overlay = overlay
	var fixture := _old_overlap_save()
	var old_walls: Array = fixture["old_walls"]
	var old_objects: Array = fixture["old_objects"]
	sm._deserialize_map_layout(JSON.parse_string(JSON.stringify(fixture["table_data"])), Vector2(6, 4))
	var emitted_walls: Array = []
	ed.layout_updated.connect(func(_cells: Dictionary, _size: Vector2, _rot: float, walls: Array, _objects: Array) -> void:
		emitted_walls.clear()
		emitted_walls.append_array(walls))
	ed._on_deployment_type_selected(1)
	ed.undo()
	assert_int(ed.deployment_type).is_equal(0)
	assert_int(ed.wall_segments.size()).override_failure_message(
		"Undo after a zone change dropped the old battle's walls").is_equal(old_walls.size())
	assert_int(ed.placed_objects.size()).is_equal(old_objects.size())
	assert_int(emitted_walls.size()).override_failure_message(
		"the guest was sent fewer walls after Undo").is_equal(old_walls.size())
	var saved: Dictionary = sm._serialize_table()
	assert_int((saved["wall_segments"] as Array).size()).override_failure_message(
		"the save recorded fewer walls after Undo").is_equal(old_walls.size())
	assert_int((saved["placed_objects"] as Array).size()).is_equal(old_objects.size())


## An unrelated piece changes only its own cells; the old battle keeps its walls through Undo and Redo.
func test_undo_after_placing_an_unrelated_piece_keeps_the_old_battles_walls() -> void:
	var ed := await _editor()
	var sm := _save_manager(ed)
	var fixture := _old_overlap_save()
	var old_walls: Array = fixture["old_walls"]
	sm._deserialize_map_layout(JSON.parse_string(JSON.stringify(fixture["table_data"])), Vector2(6, 4))
	ed.place_prefab("blocker_6x3", Vector2i(20, 20), 0, false, false)
	assert_int(ed.wall_segments.size()).override_failure_message(
		"placing an unrelated piece changed the old battle's walls").is_equal(old_walls.size())
	ed.undo()
	assert_int(ed.wall_segments.size()).override_failure_message(
		"Undo of an unrelated piece dropped the old battle's walls").is_equal(old_walls.size())
	ed.redo()
	assert_int(ed.wall_segments.size()).override_failure_message(
		"Redo of an unrelated piece dropped the old battle's walls").is_equal(old_walls.size())
	assert_int((sm._serialize_table()["wall_segments"] as Array).size()).is_equal(old_walls.size())


## A free wall elsewhere is added to the state; the old battle's saved walls stay through Undo and Redo.
func test_a_free_wall_elsewhere_keeps_the_old_battles_walls() -> void:
	var ed := await _editor()
	var sm := _save_manager(ed)
	var fixture := _old_overlap_save()
	var old_walls: Array = fixture["old_walls"]
	sm._deserialize_map_layout(JSON.parse_string(JSON.stringify(fixture["table_data"])), Vector2(6, 4))
	ed.add_wall_segment(Vector2i(20, 20), 0, TerrainPrefabs.PROC_WALL_KEY)
	assert_int(ed.wall_segments.size()).override_failure_message(
		"adding a free wall dropped the old battle's walls").is_equal(old_walls.size() + 1)
	assert_bool(ed.wall_segments.any(func(w: Dictionary) -> bool:
		return w["edge_cell"] == Vector2i(20, 20) and int(w["edge_side"]) == 0)).is_true()
	ed.undo()
	assert_int(ed.wall_segments.size()).override_failure_message(
		"Undo of the free wall did not restore the old battle's walls").is_equal(old_walls.size())
	ed.redo()
	assert_int(ed.wall_segments.size()).override_failure_message(
		"Redo of the free wall dropped the old battle's walls").is_equal(old_walls.size() + 1)
	assert_int((sm._serialize_table()["wall_segments"] as Array).size()).is_equal(old_walls.size() + 1)


## Removing one overlapping piece changes only the cells it covered; an old saved wall elsewhere stays.
func test_removing_an_overlapping_piece_changes_only_its_cells() -> void:
	var ed := await _editor()
	var sm := _save_manager(ed)
	var fixture := _old_overlap_save()
	var old_walls: Array = fixture["old_walls"]
	var old_objects: Array = fixture["old_objects"]
	old_walls.append({"edge_cell_x": 20, "edge_cell_y": 20, "edge_side": 0,
		"wall_key": "__proc__", "length_inches": 3.0, "sub_position": 0})
	sm._deserialize_map_layout(JSON.parse_string(JSON.stringify(fixture["table_data"])), Vector2(6, 4))
	assert_int(ed.wall_segments.size()).is_equal(old_walls.size())
	ed.editor_mode = ed.EditorMode.MOVE_PIECES
	ed._selected_piece_id = 2
	ed._delete_selected_piece()
	assert_int(ed.placed_pieces.size()).is_equal(1)
	assert_int(ed.wall_segments.size()).override_failure_message(
		"removing the forest dropped a wall on a cell it did not cover").is_equal(old_walls.size())
	assert_bool(ed.wall_segments.any(func(w: Dictionary) -> bool:
		return w["edge_cell"] == Vector2i(20, 20) and int(w["edge_side"]) == 0)).is_true()
	assert_int(ed.placed_objects.size()).is_equal(0)
	ed.undo()
	assert_int(ed.wall_segments.size()).is_equal(old_walls.size())
	assert_int(ed.placed_objects.size()).is_equal(old_objects.size())
	ed.redo()
	assert_int(ed.wall_segments.size()).override_failure_message(
		"Redo of the forest removal dropped a wall on a cell it did not cover").is_equal(old_walls.size())
	assert_int(ed.placed_objects.size()).is_equal(0)
