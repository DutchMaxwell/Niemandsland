extends GdUnitTestSuite
## A physical resize is a history boundary: it says in one line what was cleared and clears both history
## stacks, so Undo and Redo cannot bring back the old table size or the map that stood on it.

const SCENE := preload("res://scenes/map_layout.tscn")

var _ed: Control


func before_test() -> void:
	_ed = auto_free(SCENE.instantiate())
	add_child(_ed)
	await get_tree().process_frame


func after_test() -> void:
	_ed = null


func _notice() -> Label:
	return _ed.find_child("TableSizeNotice", true, false) as Label


func test_r7_size_change_says_what_was_cleared_and_clears_the_history() -> void:
	_ed.place_prefab(TerrainPrefabs.keys()[0], Vector2i(10, 10), 0, false, false)
	_ed.mission_objectives.assign([Vector2(30, 40), Vector2(50, 40)])
	_ed.set_table_size(Vector2(4, 4))
	assert_int(_ed.placed_pieces.size()).is_equal(0)
	assert_int(_ed.mission_objectives.size()).is_equal(0)
	assert_object(_notice()).override_failure_message("R7 — no notice label").is_not_null()
	if _notice() != null:
		assert_bool(_notice().visible).is_true()
		(
			assert_str(_notice().text)
			. contains("Table size changed")
			. contains("1 piece")
			. contains("2 objectives")
			. not_contains("Ctrl+Z")
		)
	(
		assert_int(_ed._undo_stack.size())
		. override_failure_message("resize left an undo step")
		. is_equal(0)
	)
	assert_int(_ed._redo_stack.size()).is_equal(0)
	_ed.undo()
	(
		assert_int(_ed.placed_pieces.size())
		. override_failure_message("Undo brought the old terrain back")
		. is_equal(0)
	)
	assert_int(_ed.mission_objectives.size()).is_equal(0)
	(
		assert_vector(_ed.table_size_feet)
		. override_failure_message("Undo restored the old table size")
		. is_equal(Vector2(4, 4))
	)


func test_r7_changing_the_size_of_an_empty_map_is_silent_and_adds_no_undo_step() -> void:
	_ed.set_table_size(Vector2(4, 4))
	assert_bool(_notice() == null or not _notice().visible).is_true()
	assert_int(_ed._undo_stack.size()).is_equal(0)


func test_r7_a_resize_clears_the_redo_stack_of_a_cleared_map() -> void:
	_ed.place_prefab(TerrainPrefabs.keys()[0], Vector2i(10, 10), 0, false, false)
	_ed.undo()
	assert_int(_ed._redo_stack.size()).is_equal(1)
	_ed.set_table_size(Vector2(4, 4))
	assert_int(_ed._redo_stack.size()).override_failure_message("resize kept a redo step").is_equal(
		0
	)
	assert_int(_ed._undo_stack.size()).is_equal(0)


func test_a_resize_cancels_a_held_paint_stroke_without_a_step() -> void:
	_ed.point_symmetry_enabled = false
	_ed._begin_stroke()
	_ed.is_painting = true
	_ed._paint_cell(Vector2i(4, 4))
	_ed.set_table_size(Vector2(4, 4))
	assert_bool(_ed.is_painting).override_failure_message("a resize left the paint stroke in flight").is_false()
	_ed._end_stroke()
	assert_int(_ed._undo_stack.size()).override_failure_message("releasing after a resize added a step").is_equal(0)
	assert_bool(_ed.free_cells.has(Vector2i(5, 5))).override_failure_message(
		"the stroke kept painting on the new table").is_false()


func test_a_resize_ends_a_half_drawn_custom_zone_without_a_step() -> void:
	_ed.deployment_type = _ed.DeploymentType.CUSTOM
	_ed.custom_zone_editing = true
	_ed.custom_zone_current_player = 1
	_ed.custom_zone_vertices_p1.assign([Vector2(10, 10), Vector2(20, 10)])
	_ed.set_table_size(Vector2(4, 4))
	assert_bool(_ed.custom_zone_editing).override_failure_message(
		"a resize left the half drawn zone open").is_false()
	assert_int(_ed._undo_stack.size()).is_equal(0)


func test_a_resize_clears_the_rotation_gesture_with_its_snapshot() -> void:
	_ed.rotation_slider.drag_started.emit()
	_ed.rotation_slider.value = 30.0
	_ed.set_table_size(Vector2(4, 4))
	assert_bool(_ed._rotation_gesture_active).override_failure_message(
		"a resize kept the rotation gesture active").is_false()
	_ed.rotation_slider.value = 90.0
	assert_int(_ed._undo_stack.size()).override_failure_message(
		"slider motion after a resize rotated without a history step").is_equal(1)
	_ed.rotation_slider.drag_ended.emit(true)
	assert_int(_ed._undo_stack.size()).is_equal(1)


## (d) Main clears the markers and says so when the table size changes; the table-centred marker on
## a turned grid is cleared by the same boundary, with no undo step.
func test_a_size_change_clears_a_table_centred_marker_on_a_turned_grid() -> void:
	_ed.grid_rotation_degrees = 30.0
	_ed.set_objectives_from_table_inches([Vector2(10.0, 5.0)])
	_ed.set_table_size(Vector2(4, 4))
	assert_int(_ed.mission_objectives.size()).is_equal(0)
	assert_int(_ed._undo_stack.size()).is_equal(0)
	assert_object(_notice()).override_failure_message("no resize notice").is_not_null()
	if _notice() != null:
		assert_bool(_notice().visible).is_true()
		(
			assert_str(_notice().text)
			. contains("Table size changed")
			. contains("1 objective")
			. not_contains("Ctrl+Z")
		)
