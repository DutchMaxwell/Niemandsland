extends GdUnitTestSuite
## The Objectives tab's status line counts the objectives the editor draws. Every path that replaces the objective
## list wholesale refreshes it: a mission's or the overlay's markers (set_objectives_from_table_inches), a loaded
## layout file (load_layout) and a table-size change that clears the list (set_table_size). Before, only the
## clicks (place, remove, clear) and undo/redo refreshed it, so the tab read "No objectives placed" while the grid
## drew three rings.

const SCENE := preload("res://scenes/map_layout.tscn")
const SAVED := "user://map_layout_objectives_label_test.json"

var _ed: Control


func before_test() -> void:
	_ed = auto_free(SCENE.instantiate())
	add_child(_ed)
	await get_tree().process_frame


func after_test() -> void:
	_ed = null
	if FileAccess.file_exists(SAVED):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVED))


func _label() -> String:
	var label: Label = _ed.get("_objectives_status_label")
	assert_object(label).override_failure_message("the Objectives tab has no status line").is_not_null()
	return label.text if label != null else ""


func test_markers_set_in_table_inches_are_counted_by_the_tab() -> void:
	assert_str(_label()).is_equal("No objectives placed")
	_ed.set_objectives_from_table_inches([Vector2(-16, 2), Vector2.ZERO, Vector2(16, 2)])
	assert_int(_ed.mission_objectives.size()).is_equal(3)
	assert_str(_label()).override_failure_message("three rings drawn, the tab reads '%s'" % _label()) \
		.is_equal("3 objectives placed")
	_ed.set_objectives_from_table_inches([])
	assert_str(_label()).is_equal("No objectives placed")


func test_a_loaded_layout_is_counted_by_the_tab() -> void:
	_ed._toggle_objective_at_position(Vector2(30, 24))
	_ed._toggle_objective_at_position(Vector2(42, 24))
	_ed.save_layout(SAVED)
	_ed._on_objectives_clear()
	assert_str(_label()).is_equal("No objectives placed")
	assert_bool(_ed.load_layout(SAVED)).is_true()
	assert_int(_ed.mission_objectives.size()).is_equal(2)
	assert_str(_label()).override_failure_message("two rings loaded, the tab reads '%s'" % _label()) \
		.is_equal("2 objectives placed")


func test_a_table_size_change_that_clears_the_objectives_is_counted_by_the_tab() -> void:
	_ed._toggle_objective_at_position(Vector2(30, 24))
	assert_str(_label()).is_equal("1 objective placed")
	_ed.set_table_size(Vector2(4, 4))
	assert_int(_ed.mission_objectives.size()).is_equal(0)
	assert_str(_label()).override_failure_message("the objectives were cleared, the tab reads '%s'" % _label()) \
		.is_equal("No objectives placed")


func _click(ed: Control, at: Vector2) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = at
	click.global_position = at
	ed._input(click)


## A slow first opening: the click on "Deploy Objectives" and the next one into the grid arrive before the grid has its size.
## It has no place on the table then; before, it became an objective at infinity that was counted and saved but never seen.
func test_a_click_before_the_grid_has_its_size_places_nothing() -> void:
	var ed: Control = auto_free(SCENE.instantiate())
	add_child(ed)   # no frame passes: the containers have not laid the grid out
	assert_vector(ed.grid_container.size).is_equal(Vector2.ZERO)
	ed._objectives_toggle_btn.button_pressed = true
	_click(ed, Vector2(700, 500))
	assert_array(ed.mission_objectives).override_failure_message("placed at %s" % [ed.mission_objectives]).is_empty()
	assert_str(ed._objectives_status_label.text).is_equal("No objectives placed")
	await get_tree().process_frame
	_click(ed, ed.grid_container.get_global_rect().get_center())
	assert_int(ed.mission_objectives.size()).is_equal(1)
	assert_bool(ed._is_valid_inch_pos(ed.objective_inches(ed.mission_objectives[0], true))).is_true()
