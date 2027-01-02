extends GdUnitTestSuite
## Decoration derived from a map piece comes only from the piece that wins the cell for the rules
## (the last placed_pieces entry covering it; a piece beats a painted free_cells cell). Two derived
## wall segments at the same geometric place become one. Source pieces stay untouched, so Undo brings
## the earlier piece's decoration and walls back.

const SCENE := preload("res://scenes/map_layout.tscn")
const OverlayScript := preload("res://scripts/terrain_overlay.gd")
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


## Ruin walls are MOVEMENT blockers, never sight blockers (test/overlay_sight_test.gd:77); a ray
## across an edge still proves whether the wall segment is there.
func _overlay(walls: Array) -> Node3D:
	var o: Node3D = auto_free(OverlayScript.new())
	o.table_size_feet = Vector2(6, 4)
	o.update_wall_models(walls, Vector2(6, 4), 0.0)
	return o


func _ray_hits_wall(walls: Array, world_segment: Array) -> bool:
	var a: Vector2 = world_segment[0]
	var b: Vector2 = world_segment[1]
	var mid := (a + b) * 0.5
	var along := (b - a).normalized()
	var normal := Vector2(-along.y, along.x)
	var o := _overlay(walls)
	return (o.get_wall_segments_world() as Array).any(func(w: Array) -> bool:
		return Geom2D.segments_cross(mid - normal * 0.1, mid + normal * 0.1, w[0], w[1]))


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
	assert_bool(_ed.placed_objects.any(func(o: Dictionary) -> bool:
		return o.get("object_type") == "container")).is_false()
	_ed.undo()
	_ed.place_prefab("wald_9x9", Vector2i(11, 2), 0, false, false)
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


func _container_count() -> int:
	var n := 0
	for o: Dictionary in _ed.placed_objects:
		if o.get("object_type") == "container":
			n += 1
	return n


func test_a_two_cell_blocker_under_a_forest_returns_on_delete_and_leaves_on_undo() -> void:
	_ed.place_prefab("blocker_6x3", Vector2i(8, 2), 0, false, false)
	assert_int(_container_count()).override_failure_message("fixture: the blocker derived no container").is_equal(1)
	_ed.place_prefab("wald_9x9", Vector2i(9, 2), 0, false, false)
	assert_int(_container_count()).override_failure_message(
		"the blocker's two-cell container stayed under the forest's winning cell").is_equal(0)
	_ed.editor_mode = _ed.EditorMode.MOVE_PIECES
	_ed._selected_piece_id = int(_ed.placed_pieces[1]["id"])
	_ed._delete_selected_piece()
	assert_int(_container_count()).override_failure_message(
		"deleting the forest did not bring the blocker's container back").is_equal(1)
	_ed.undo()
	assert_int(_container_count()).override_failure_message(
		"Undo brought the forest back and the blocker's container stayed under it").is_equal(0)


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


## The old ruin+forest overlap loses three walls on the forest-covered cells. A ray across one lost
## edge hit the old wall and no longer hits a wall after the filter; the shared edge of two ruins
## keeps its one wall and the ray still hits it.
func test_a_ray_across_a_lost_edge_no_longer_hits_a_wall() -> void:
	var old_walls: Array = TerrainPrefabs.wall_segments_for("ruine_9x9", Vector2i(12, 12), 0, false)
	assert_int(old_walls.size()).is_equal(8)
	var lost_idx := -1
	for i in range(old_walls.size()):
		if old_walls[i]["edge_cell"] in [Vector2i(14, 13), Vector2i(14, 14)]:
			lost_idx = i
			break
	assert_int(lost_idx).override_failure_message("no ruin wall sits on a covered cell").is_greater(-1)
	var lost_world: Array = _overlay(old_walls).get_wall_segments_world()[lost_idx]
	_ed.place_prefab("ruine_9x9", Vector2i(12, 12), 0, false, false)
	_ed.place_prefab("wald_9x9", Vector2i(14, 12), 0, false, false)
	assert_int(_ed.wall_segments.size()).is_equal(5)
	assert_bool(_ray_hits_wall(old_walls, lost_world)).override_failure_message(
		"fixture: the lost edge was no wall to begin with").is_true()
	assert_bool(_ray_hits_wall(_ed.wall_segments, lost_world)).override_failure_message(
		"a ray still hits the lost edge's wall").is_false()


func test_a_ray_across_a_shared_edge_still_hits_the_one_wall() -> void:
	_ed.place_prefab("ruine_9x9", Vector2i(12, 12), 0, false, false)
	_ed.place_prefab("ruine_9x9", Vector2i(15, 12), 0, false, false)
	assert_int(_ed.wall_segments.size()).is_equal(15)
	var shared: Array = _ed.wall_segments.filter(func(w: Dictionary) -> bool:
		return w["edge_cell"] == Vector2i(14, 13) and int(w["edge_side"]) == 1)
	assert_int(shared.size()).is_equal(1)
	var world: Array = _overlay(_ed.wall_segments).get_wall_segments_world()
	assert_int(world.size()).is_equal(15)
	var shared_world: Array = []
	for i in range(_ed.wall_segments.size()):
		if _wall_place(_ed.wall_segments[i]) == _wall_place(shared[0]):
			shared_world = world[i]
			break
	assert_array(shared_world).is_not_empty()
	assert_bool(_ray_hits_wall(_ed.wall_segments, shared_world)).override_failure_message(
		"a ray across the shared edge passes through the remaining wall").is_true()
