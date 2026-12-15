extends GdUnitTestSuite
## R1 (Map editor plan): the mode is four visible segments (Paint / Walls / Place / Move), the current one
## gold - no more cycle button. The editor opens in Place mode (what the 3D table renders) and the eraser
## ("Erase", formerly "None") is never pre-selected.

const SCENE := preload("res://scenes/map_layout.tscn")
const NAMES := ["ModePaintButton", "ModeWallsButton", "ModePlaceButton", "ModeMoveButton"]

var _ed: Control


func before_test() -> void:
	_ed = auto_free(SCENE.instantiate())
	add_child(_ed)
	await get_tree().process_frame


func after_test() -> void:
	_ed = null


func _btn(n: String) -> Button:
	return _ed.find_child(n, true, false) as Button


func _selected() -> Array:
	return NAMES.filter(func(n): return _btn(n) != null and HouseStyle.is_selected(_btn(n)))


func test_r1_four_mode_segments_exactly_one_selected() -> void:
	for n in NAMES:
		var b := _btn(n)
		assert_object(b).override_failure_message("R1 — %s missing" % n).is_not_null()
		if b != null:
			assert_str(String(b.theme_type_variation).trim_suffix(HouseStyle.SELECTED_SUFFIX)).is_equal(String(HouseStyle.SEGMENT))
	assert_array(_selected()).contains_exactly(["ModePlaceButton"])


func test_r1_each_segment_sets_its_mode_and_moves_the_gold() -> void:
	var expect := {"ModePaintButton": _ed.EditorMode.PAINT_CELLS, "ModeWallsButton": _ed.EditorMode.PLACE_WALLS,
		"ModePlaceButton": _ed.EditorMode.PLACE_PREFAB, "ModeMoveButton": _ed.EditorMode.MOVE_PIECES}
	for n in ["ModeMoveButton", "ModePaintButton", "ModeWallsButton", "ModePlaceButton"]:  # Move -> Paint is ONE click
		if _btn(n) != null:
			_btn(n).pressed.emit()
		assert_int(_ed.editor_mode).is_equal(expect[n])
		assert_array(_selected()).contains_exactly([n])


func test_r1_old_cycle_button_is_gone() -> void:
	for b: Node in _ed.find_children("*", "Button", true, false):
		assert_bool((b as Button).text.begins_with("Mode:")).override_failure_message("R1 — the old 'Mode: ...' cycle button is still there").is_false()
	assert_bool(_ed.has_method("_on_editor_mode_toggled")).is_false()


func test_r1_opens_in_place_mode_with_the_eraser_not_selected() -> void:
	assert_int(_ed.editor_mode).is_equal(_ed.EditorMode.PLACE_PREFAB)
	assert_bool(_ed.selected_terrain_type != _ed.TerrainType.NONE).is_true()
	assert_object(_ed.terrain_buttons.get_children().filter(func(b): return b.text == "None").front() if _ed.terrain_buttons.get_children().any(func(b): return b.text == "None") else null).is_null()
	var erase: Array = _ed.terrain_buttons.get_children().filter(func(b): return b.text == "Erase")
	assert_int(erase.size()).override_failure_message("R1 — no 'Erase' terrain button").is_equal(1)
	if erase.size() == 1:
		assert_bool((erase[0] as Button).button_pressed).is_false()


## Headless has no OS pointer to warp. Slide the whole editor under its pointer
## so the event, the clicked control and the grid's local mouse position agree.
func _left_at(point: Vector2, down: bool) -> void:
	var mouse := _ed.get_global_mouse_position()
	_ed.global_position += mouse - point
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	event.position = mouse
	event.global_position = mouse
	_ed._input(event)


func test_deployment_tab_inside_expanded_grid_cannot_place_a_ruin() -> void:
	_ed.set_table_size(Vector2(4, 4))
	_ed.zoom_level = 2.0
	var tab := _btn("TabDeploymentButton")
	_left_at(tab.get_global_rect().get_center(), true)
	var mouse := _ed.get_global_mouse_position()
	assert_bool(tab.get_global_rect().has_point(mouse)).is_true()
	assert_bool(_ed.grid_container.get_global_rect().has_point(mouse)).is_false()
	assert_bool(_ed._is_valid_cell(_ed._get_cell_at_screen_pos(mouse))).is_true()
	assert_int(_ed.placed_pieces.size()).override_failure_message(
		"Terrain pieces added by Deployment press: %d" % _ed.placed_pieces.size()).is_zero()


func _place_at_corners(rotation: float, pan: Vector2) -> void:
	_ed.set_table_size(Vector2(4, 4))
	_ed.zoom_level = 2.0
	_ed.pan_offset = pan
	_ed.grid_rotation_degrees = rotation
	var grid: Control = _ed.grid_container
	for corner: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE]:
		var inner := grid.get_global_rect().grow(-4.0)
		var count: int = _ed.placed_pieces.size()
		_left_at(inner.position + inner.size * corner, true)
		assert_int(_ed.placed_pieces.size()).override_failure_message(
			"Lost corner %s at rotation %s and pan %s" % [corner, rotation, pan]).is_equal(count + 1)
		_left_at(_ed.get_global_mouse_position(), false)


func test_all_four_corners_accept_terrain_when_zoomed() -> void:
	_place_at_corners(0.0, Vector2.ZERO)


func test_all_four_corners_accept_terrain_when_panned() -> void:
	_place_at_corners(0.0, Vector2(35, -25))


func test_all_four_corners_accept_terrain_at_45_degrees() -> void:
	_place_at_corners(45.0, Vector2(35, -25))


func test_all_four_corners_accept_terrain_at_90_degrees() -> void:
	_place_at_corners(90.0, Vector2(35, -25))


func test_paint_release_outside_grid_still_ends_the_stroke() -> void:
	_btn("ModePaintButton").pressed.emit()
	_left_at(_ed.grid_container.get_global_rect().get_center(), true)
	assert_bool(_ed.is_painting).is_true()
	_left_at(_btn("TabDeploymentButton").get_global_rect().get_center(), false)
	assert_bool(_ed.is_painting).is_false()


func test_toolbar_press_cannot_start_a_paint_stroke_when_zoomed() -> void:
	_btn("ModePaintButton").pressed.emit()
	_ed.zoom_level = 2.0
	_left_at(_btn("TabDeploymentButton").get_global_rect().get_center(), true)
	assert_bool(_ed.is_painting).is_false()
	assert_int(_ed.free_cells.size()).is_zero()


func test_move_drag_released_over_the_toolbox_stays_released() -> void:
	var grid: Control = _ed.grid_container
	_left_at(grid.get_global_rect().get_center(), true)
	_left_at(_ed.get_global_mouse_position(), false)
	_btn("ModeMoveButton").pressed.emit()
	_left_at(grid.get_global_rect().get_center(), true)
	assert_bool(_ed._dragging_piece).is_true()
	_left_at(_btn("TabDeploymentButton").get_global_rect().get_center(), false)
	assert_bool(_ed._dragging_piece).is_false()
