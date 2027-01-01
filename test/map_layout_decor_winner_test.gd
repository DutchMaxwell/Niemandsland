extends GdUnitTestSuite
## S32: decoration derived from a map piece comes only from the piece that wins the cell for the rules
## (the last placed_pieces entry covering it; a piece beats a painted free_cells cell). Two derived
## wall segments at the same geometric place become one. Source pieces stay untouched, so Undo brings
## the earlier piece's decoration and walls back.

const SCENE := preload("res://scenes/map_layout.tscn")
const RUINS := 1
const FOREST := 2

var _ed: Control


func before_test() -> void:
	_ed = auto_free(SCENE.instantiate())
	add_child(_ed)
	await get_tree().process_frame


func after_test() -> void:
	_ed = null


func _objects_for(prefab_key: String, origin: Vector2i, seed_value: int) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return TerrainPrefabs.decoration_for(prefab_key, origin, rng, 0, false)


func _object_sig(obj: Dictionary) -> String:
	var cell: Vector2i = obj.get("cell", Vector2i.ZERO)
	var offset: Vector2 = obj.get("offset", Vector2.ZERO)
	return "%s|%d,%d|%.4f,%.4f" % [str(obj.get("object_type", "")), cell.x, cell.y,
		offset.x, offset.y]


func _wall_place(wall: Dictionary) -> String:
	var cell: Vector2i = wall.get("edge_cell", Vector2i.ZERO)
	var side: int = int(wall.get("edge_side", 0))
	var a := cell
	var b := cell
	match side:
		0:
			b = cell + Vector2i(1, 0)
		1:
			a = cell + Vector2i(1, 0)
			b = cell + Vector2i(1, 1)
		2:
			a = cell + Vector2i(0, 1)
			b = cell + Vector2i(1, 1)
		3:
			b = cell + Vector2i(0, 1)
	if a.x > b.x or (a.x == b.x and a.y > b.y):
		var swap := a
		a = b
		b = swap
	return "%d,%d|%d,%d|%d|%d" % [a.x, a.y, b.x, b.y,
		roundi(float(wall.get("length_inches", 3.0)) * 1000.0), int(wall.get("sub_position", 0))]


func test_a_later_ruin_wins_the_shared_cells_and_the_forest_keeps_only_its_won_trees() -> void:
	_ed.place_prefab("wald_9x9", Vector2i(2, 2), 0, false, false)
	var forest: Dictionary = _ed.placed_pieces[0]
	var all_trees := _objects_for("wald_9x9", Vector2i(2, 2), int(forest["seed"]))
	_ed.place_prefab("ruine_9x9", Vector2i(4, 2), 0, false, false)
	for y in range(2, 5):
		assert_int(int(_ed.grid_cells.get(Vector2i(4, y), -1))).is_equal(RUINS)
		assert_int(int(_ed.grid_cells.get(Vector2i(3, y), -1))).is_equal(FOREST)
	var kept := all_trees.filter(func(o: Dictionary) -> bool: return (o["cell"] as Vector2i).x != 4)
	assert_int(all_trees.size() - kept.size()).override_failure_message(
		"the seed placed no tree on the lost cells").is_greater(0)
	var got: Array = _ed.placed_objects.map(func(o: Dictionary) -> String: return _object_sig(o))
	var want: Array = kept.map(func(o: Dictionary) -> String: return _object_sig(o))
	assert_array(got).is_equal(want)
	assert_int(got.size()).override_failure_message("the forest lost every tree").is_greater(0)
	assert_int(_ed.wall_segments.size()).is_equal(8)
	for wall: Dictionary in _ed.wall_segments:
		assert_int(_ed._piece_index_at_cell(wall["edge_cell"])).is_equal(1)


func test_two_ruins_sharing_an_edge_draw_that_wall_once() -> void:
	_ed.place_prefab("ruine_9x9", Vector2i(2, 2), 0, false, false)
	_ed.place_prefab("ruine_9x9", Vector2i(5, 2), 0, false, false)
	assert_int(_ed.wall_segments.size()).is_equal(15)
	var unique := {}
	for wall: Dictionary in _ed.wall_segments:
		unique[_wall_place(wall)] = true
	assert_int(unique.size()).override_failure_message(
		"two derived walls still share one geometric place").is_equal(15)
	var shared: Array = _ed.wall_segments.filter(func(w: Dictionary) -> bool:
		return w["edge_cell"] == Vector2i(4, 3) and int(w["edge_side"]) == 1)
	assert_int(shared.size()).is_equal(1)
	assert_bool(_ed.wall_segments.any(func(w: Dictionary) -> bool:
		return w["edge_cell"] == Vector2i(5, 3) and int(w["edge_side"]) == 3)).is_false()


func test_a_wall_whose_cell_a_later_piece_wins_is_gone() -> void:
	_ed.place_prefab("ruine_9x9", Vector2i(2, 2), 0, false, false)
	_ed.place_prefab("wald_9x9", Vector2i(4, 2), 0, false, false)
	assert_int(_ed.wall_segments.size()).is_equal(5)
	for wall: Dictionary in _ed.wall_segments:
		assert_int(_ed._piece_index_at_cell(wall["edge_cell"])).is_equal(0)
	assert_bool(_ed.wall_segments.any(func(w: Dictionary) -> bool:
		return w["edge_cell"] == Vector2i(4, 3))).is_false()
	assert_bool(_ed.wall_segments.any(func(w: Dictionary) -> bool:
		return w["edge_cell"] == Vector2i(4, 4))).is_false()


func test_decoration_on_a_cell_won_by_another_piece_is_dropped() -> void:
	_ed.place_prefab("blocker_6x3", Vector2i(2, 2), 0, false, false)
	_ed.place_prefab("wald_9x9", Vector2i(2, 2), 0, false, false)
	assert_bool(_ed.placed_objects.any(func(o: Dictionary) -> bool:
		return o.get("object_type") == "container")).is_false()
	_ed.place_prefab("blocker_6x3", Vector2i(8, 2), 0, false, false)
	_ed.place_prefab("wald_9x9", Vector2i(9, 2), 0, false, false)
	var containers: Array = _ed.placed_objects.filter(func(o: Dictionary) -> bool:
		return o.get("object_type") == "container")
	assert_int(containers.size()).is_equal(1)
	assert_int(_ed._piece_index_at_cell(containers[0]["cell"])).is_equal(2)
	_ed.place_prefab("dangerous_9x6", Vector2i(14, 2), 0, false, false)
	var dangerous_idx: int = int(_ed.placed_pieces.size()) - 1
	var dangerous: Dictionary = _ed.placed_pieces[dangerous_idx]
	var all_mines := _objects_for("dangerous_9x6", Vector2i(14, 2), int(dangerous["seed"]))
	_ed.place_prefab("wald_9x9", Vector2i(16, 2), 0, false, false)
	var kept := all_mines.filter(func(o: Dictionary) -> bool:
		return _ed._piece_index_at_cell(o["cell"]) == dangerous_idx)
	assert_int(kept.size()).is_greater(0)
	assert_int(kept.size()).is_less(all_mines.size())
	var got_mines: Array = _ed.placed_objects.filter(func(o: Dictionary) -> bool:
		return o.get("object_type") in ["mine", "warning_sign"])
	assert_array(got_mines.map(func(o: Dictionary) -> String: return _object_sig(o))).is_equal(
		kept.map(func(o: Dictionary) -> String: return _object_sig(o)))


func test_undo_brings_the_earlier_pieces_decoration_and_walls_back() -> void:
	_ed.place_prefab("ruine_9x9", Vector2i(2, 2), 0, false, false)
	var before_walls: Array = _ed.wall_segments.duplicate(true)
	assert_int(before_walls.size()).is_equal(8)
	_ed.place_prefab("wald_9x9", Vector2i(4, 2), 0, false, false)
	assert_int(_ed.wall_segments.size()).is_equal(5)
	_ed.undo()
	assert_array(_ed.wall_segments).is_equal(before_walls)
	assert_bool(_ed.placed_objects.is_empty()).is_true()
	_ed.redo()
	assert_int(_ed.wall_segments.size()).is_equal(5)
	assert_int(_ed.placed_objects.size()).is_greater(0)


func test_free_wall_and_loaded_map_object_stay_as_they_are() -> void:
	var cells := {Vector2i(20, 20): FOREST}
	var tree := {"object_key": "tree", "cell": Vector2i(20, 20), "offset": Vector2(0.4, 0.6),
		"object_type": "tree"}
	_ed.apply_synced_layout(cells, [], [tree], 0.0, Vector2(6, 4))
	_ed.free_walls.append({"edge_cell": Vector2i(20, 20), "edge_side": 0, "wall_key": "w",
		"length_inches": 3.0, "sub_position": 0})
	_ed._rebuild_derived()
	_ed.place_prefab("ruine_9x9", Vector2i(2, 2), 0, false, false)
	_ed.place_prefab("wald_9x9", Vector2i(4, 2), 0, false, false)
	assert_int(_ed.wall_segments.filter(func(w: Dictionary) -> bool:
		return w.get("wall_key") == "w").size()).is_equal(1)
	assert_int(_ed.placed_objects.filter(func(o: Dictionary) -> bool:
		return o.get("cell") == Vector2i(20, 20) and o.get("object_type") == "tree").size()).is_equal(1)
	assert_int(int(_ed.grid_cells.get(Vector2i(20, 20), -1))).is_equal(FOREST)
	assert_int(int(_ed.grid_cells.get(Vector2i(4, 3), -1))).is_equal(FOREST)
