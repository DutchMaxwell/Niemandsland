extends GdUnitTestSuite
## F5 (Map editor plan, bug B4): a client editor that received the host's layout must keep every
## piece through its next _rebuild_derived() (any click rebuilds). main.gd used to write the derived
## grid_cells directly, which the rebuild then wiped.

const SCENE := preload("res://scenes/map_layout.tscn")


func _adopt(ed: Control, cells: Dictionary, walls: Array[Dictionary]) -> void:
	if ed.has_method("apply_synced_layout"):
		ed.call("apply_synced_layout", cells, walls, [], 0.0)
	else:  # pre-F5 main.gd path: derived fields written directly
		ed.grid_cells = cells
		ed.wall_segments = walls


func test_synced_layout_survives_a_rebuild() -> void:
	var ed: Control = SCENE.instantiate()
	add_child(ed)
	auto_free(ed)
	var cells := {Vector2i(4, 4): ed.TerrainType.RUINS, Vector2i(5, 4): ed.TerrainType.RUINS, Vector2i(9, 9): ed.TerrainType.FOREST}
	var walls: Array[Dictionary] = [{"edge_cell": Vector2i(4, 4), "edge_side": 0, "wall_key": "w", "length_inches": 3.0, "sub_position": 0}]
	_adopt(ed, cells, walls)
	ed._rebuild_derived()
	assert_int(ed.grid_cells.size()) \
		.override_failure_message("F5 — the client editor lost the synced terrain on its next rebuild") \
		.is_equal(3)
	assert_int(ed.wall_segments.size()).is_equal(1)


func test_synced_layout_is_replaced_by_the_next_sync_not_merged() -> void:
	var ed: Control = SCENE.instantiate()
	add_child(ed)
	auto_free(ed)
	if not ed.has_method("apply_synced_layout"):
		fail("F5 — no apply_synced_layout seam on the editor")
		return
	ed.apply_synced_layout({Vector2i(1, 1): ed.TerrainType.RUINS}, [], [], 0.0)
	ed.apply_synced_layout({Vector2i(2, 2): ed.TerrainType.FOREST}, [], [], 0.0)
	ed._rebuild_derived()
	assert_bool(ed.grid_cells.has(Vector2i(1, 1))).is_false()
	assert_bool(ed.grid_cells.has(Vector2i(2, 2))).is_true()


## The host's trees come with the map: they stay through a rebuild while the terrain under them does, and go with it.
func test_synced_trees_survive_a_rebuild_and_go_with_their_terrain() -> void:
	var ed: Control = SCENE.instantiate()
	add_child(ed)
	auto_free(ed)
	var trees: Array[Dictionary] = []
	for x: int in [4, 5]:
		trees.append({"object_key": "tree", "object_type": "tree", "cell": Vector2i(x, 4), "offset": Vector2(0.3, 0.7)})
	ed.apply_synced_layout({Vector2i(4, 4): ed.TerrainType.FOREST, Vector2i(5, 4): ed.TerrainType.FOREST}, [], trees, 0.0)
	ed._rebuild_derived()
	assert_array(ed.placed_objects).is_equal(trees)
	ed.free_cells[Vector2i(4, 4)] = ed.TerrainType.RUINS
	ed._rebuild_derived()
	assert_array(ed.placed_objects).override_failure_message("a tree stands on the ruins").is_equal([trees[1]])
	ed.apply_synced_layout({Vector2i(5, 4): ed.TerrainType.FOREST}, [], [], 0.0)
	ed._rebuild_derived()
	assert_array(ed.placed_objects).override_failure_message("a tree of the map before this one").is_empty()


## Another table size wipes the host's map with its trees: the same terrain painted later grows none of them.
func test_a_new_table_size_drops_the_synced_trees() -> void:
	var ed: Control = SCENE.instantiate()
	add_child(ed)
	auto_free(ed)
	var tree := {"object_key": "tree", "object_type": "tree", "cell": Vector2i(9, 9), "offset": Vector2(0.3, 0.7)}
	ed.apply_synced_layout({Vector2i(9, 9): ed.TerrainType.FOREST}, [], [tree], 0.0)
	ed.set_table_size(Vector2(4, 4))
	assert_dict(ed.grid_cells).is_empty()
	ed.free_cells[Vector2i(9, 9)] = ed.TerrainType.FOREST
	ed._rebuild_derived()
	assert_array(ed.placed_objects).is_empty()


## A map of walls alone is a map too: Auto-Generate replaces it.
func test_auto_generate_replaces_a_synced_map_of_walls() -> void:
	var ed: Control = SCENE.instantiate()
	add_child(ed)
	auto_free(ed)
	var wall := {"edge_cell": Vector2i(0, 0), "edge_side": 0, "wall_key": "w", "length_inches": 3.0, "sub_position": 0}
	ed.apply_synced_layout({}, [wall], [], 0.0)
	ed._on_autogen_pressed()
	assert_array(ed.wall_segments.filter(func(w: Dictionary) -> bool: return w.wall_key == "w")).is_empty()
