extends GdUnitTestSuite
## Map edit history, first cut: a load and one grid rotation gesture are one undo step each; Undo / Redo
## restore the grid angle, terrain sources and markers together. A remote marker list reaches the editor and
## each stored step in its own grid, so Undo/Redo cannot drop, duplicate or resurrect a marker.

const SCENE := preload("res://scenes/map_layout.tscn")
const FILE_A := "user://map_history_a.json"
const FILE_B := "user://map_history_b.json"
const STATE_FILE := "user://map_history_state.json"

var _ed: Control


func before_test() -> void:
	_ed = auto_free(SCENE.instantiate())
	add_child(_ed)
	await get_tree().process_frame


func after_test() -> void:
	for p: String in [FILE_A, FILE_B, STATE_FILE]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	_ed = null


func _layout(rotation: float, deployment: int, p1: Array, origin: Vector2i, rotation_piece: int,
		objectives: Array) -> Dictionary:
	var points: Array = []
	for v: Vector2 in p1:
		points.append({"x": v.x, "y": v.y})
	var objs: Array = []
	for v: Vector2 in objectives:
		objs.append({"x": v.x, "y": v.y})
	return {
		"version": "1.7",
		"table_size": {"x": 6.0, "y": 4.0},
		"grid_rotation": rotation,
		"deployment_type": deployment,
		"custom_zones": {"player1": points, "player2": []},
		"mission_objectives": objs,
		"placed_pieces": [{"prefab_key": "ruine_9x9", "origin_x": origin.x, "origin_y": origin.y,
			"rotation": rotation_piece, "flip": false, "seed": 1}],
		"free_cells": {},
		"free_walls": [],
	}


func _write(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


func _saved(ed: Control) -> Dictionary:
	ed.save_layout(STATE_FILE)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(STATE_FILE))
	return parsed if parsed is Dictionary else {}


func _state(ed: Control) -> Dictionary:
	var walls: Array = ed.wall_segments.map(func(w: Dictionary) -> Array:
		return [w["edge_cell"], int(w["edge_side"]), str(w["wall_key"]), float(w["length_inches"]),
			int(w["sub_position"]), str(w.get("role", "")), int(w.get("taper_dir", -1))])
	walls.sort()
	var cells: Array = ed.grid_cells.keys().map(func(c: Vector2i) -> Array: return [c, int(ed.grid_cells[c])])
	cells.sort()
	var objectives: Array = ed.mission_objectives.map(func(p: Vector2) -> Array: return [p.x, p.y])
	return {
		"label": ed.rotation_label.text,
		"slider": ed.rotation_slider.value,
		"rotation": ed.grid_rotation_degrees,
		"deployment": ed.deployment_type,
		"choice": ed.deployment_type_option.selected,
		"zones": [ed.custom_zone_vertices_p1.duplicate(), ed.custom_zone_vertices_p2.duplicate()],
		"objectives": objectives,
		"walls": walls,
		"cells": cells,
		"table": ed.table_size_feet,
		"data": _saved(ed),
	}


func _reference(path: String) -> Dictionary:
	var ed: Control = auto_free(SCENE.instantiate())
	add_child(ed)
	assert_bool(ed.load_layout(path)).is_true()
	ed.rotation_label.text = "Grid Rotation: %.0f°" % ed.grid_rotation_degrees
	var state := _state(ed)
	remove_child(ed)
	return state


func test_load_undo_redo_turn_undo_restores_label_slider_walls_zones_and_data() -> void:
	_write(FILE_A, _layout(0.0, 2, [Vector2(10, 10), Vector2(20, 10), Vector2(20, 20)],
		Vector2i(3, 3), 0, [Vector2(12, 18)]))
	_write(FILE_B, _layout(30.0, 2, [Vector2(30, 30), Vector2(40, 30), Vector2(40, 40)],
		Vector2i(12, 8), 90, [Vector2(6, 6), Vector2(24, 18)]))
	assert_bool(_ed.load_layout(FILE_A)).is_true()
	_ed._undo_stack.clear()
	_ed._redo_stack.clear()
	_ed._update_undo_redo_buttons()
	var expect_a := _reference(FILE_A)
	var expect_b := _reference(FILE_B)

	var deployed: Array = []
	var objectives_sent: Array = []
	_ed.deployment_type_changed.connect(func(t: int) -> void: deployed.append(t))
	_ed.objectives_changed.connect(func(o: Array) -> void: objectives_sent.append(o.duplicate()))

	assert_bool(_ed.load_layout(FILE_B)).is_true()
	assert_int(_ed._undo_stack.size()).override_failure_message("one load added more than one step").is_equal(1)
	assert_dict(_state(_ed)).override_failure_message("load B at 30 degrees").is_equal(expect_b)
	assert_float(_ed.grid_rotation_degrees).is_equal(30.0)
	assert_float(_ed.rotation_slider.value).is_equal(30.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 30°")
	assert_int(_ed.deployment_type_option.selected).is_equal(2)
	assert_int(_ed.wall_segments.size()).is_greater(0)

	deployed.clear(); objectives_sent.clear()
	_ed.undo()
	assert_dict(_state(_ed)).override_failure_message("Undo did not restore A at 0 degrees").is_equal(expect_a)
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)
	assert_float(_ed.rotation_slider.value).is_equal(0.0)
	assert_str(_ed.rotation_label.text).override_failure_message("Undo left the wrong angle on the label").is_equal("Grid Rotation: 0°")
	assert_int(_ed.deployment_type).is_equal(2)
	assert_int(_ed.deployment_type_option.selected).override_failure_message("Undo left the wrong deployment choice").is_equal(2)
	assert_array([deployed, objectives_sent.size()]).override_failure_message("Undo did not tell the table by the load signals").is_equal([[2], 1])

	deployed.clear(); objectives_sent.clear()
	_ed.redo()
	assert_dict(_state(_ed)).override_failure_message("Redo did not restore B at 30 degrees").is_equal(expect_b)
	assert_float(_ed.grid_rotation_degrees).is_equal(30.0)
	assert_float(_ed.rotation_slider.value).is_equal(30.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 30°")
	assert_int(_ed.deployment_type_option.selected).is_equal(2)
	assert_array([deployed, objectives_sent.size()]).override_failure_message("Redo did not tell the table by the load signals").is_equal([[2], 1])

	_ed.rotation_slider.value = 45.0
	assert_int(_ed._undo_stack.size()).is_equal(2)
	var expect_turned := _state(_ed)
	assert_float(_ed.grid_rotation_degrees).is_equal(45.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 45°")
	_ed.undo()
	assert_dict(_state(_ed)).override_failure_message("Undo did not take back the grid turn").is_equal(expect_b)
	assert_float(_ed.grid_rotation_degrees).is_equal(30.0)
	assert_float(_ed.rotation_slider.value).is_equal(30.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 30°")
	_ed.undo()
	assert_dict(_state(_ed)).override_failure_message("second Undo did not restore A at 0 degrees").is_equal(expect_a)
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)
	assert_float(_ed.rotation_slider.value).is_equal(0.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 0°")
	assert_float(float(expect_turned["data"].get("grid_rotation", 0.0))).is_equal(45.0)


func test_a_drag_through_five_values_is_one_step_and_a_return_to_start_adds_none() -> void:
	assert_int(_ed._undo_stack.size()).is_equal(0)
	_ed.rotation_slider.drag_started.emit()
	for v: float in [6.0, 12.0, 18.0, 24.0, 30.0]:
		_ed.rotation_slider.value = v
	_ed.rotation_slider.drag_ended.emit(true)
	assert_float(_ed.grid_rotation_degrees).is_equal(30.0)
	assert_float(_ed.rotation_slider.value).is_equal(30.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 30°")
	assert_int(_ed._undo_stack.size()).override_failure_message("a drag over five values added more than one step").is_equal(1)
	_ed.undo()
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)
	assert_float(_ed.rotation_slider.value).is_equal(0.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 0°")
	_ed.redo()
	assert_float(_ed.grid_rotation_degrees).is_equal(30.0)
	assert_float(_ed.rotation_slider.value).is_equal(30.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 30°")

	var steps: int = _ed._undo_stack.size()
	_ed.rotation_slider.drag_started.emit()
	for v: float in [24.0, 18.0, 30.0]:
		_ed.rotation_slider.value = v
	_ed.rotation_slider.drag_ended.emit(true)
	assert_int(_ed._undo_stack.size()).override_failure_message("a drag that ended at its starting angle added a step").is_equal(steps)
	assert_float(_ed.grid_rotation_degrees).is_equal(30.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 30°")

	_ed.rotation_slider.value += _ed.rotation_slider.step
	assert_float(_ed.grid_rotation_degrees).is_equal(31.0)
	assert_int(_ed._undo_stack.size()).override_failure_message("an arrow or wheel step added not exactly one step").is_equal(steps + 1)
	_ed.undo()
	assert_float(_ed.grid_rotation_degrees).is_equal(30.0)
	_ed.undo()
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)


func test_undo_while_the_slider_is_held_adds_no_stale_step_on_release() -> void:
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	assert_int(_ed._undo_stack.size()).is_equal(1)
	_ed.rotation_slider.drag_started.emit()
	_ed.rotation_slider.value = 10.0
	_ed.rotation_slider.value = 20.0
	_ed.undo()
	assert_int(_ed._undo_stack.size()).is_equal(0)
	assert_int(_ed.placed_pieces.size()).is_equal(0)
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)
	assert_float(_ed.rotation_slider.value).is_equal(0.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 0°")
	_ed.rotation_slider.drag_ended.emit(true)
	assert_int(_ed._undo_stack.size()).override_failure_message("release after Undo added a stale step").is_equal(0)
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)
	assert_float(_ed.rotation_slider.value).is_equal(0.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 0°")
	_ed.redo()
	assert_int(_ed.placed_pieces.size()).is_equal(1)
	assert_float(_ed.grid_rotation_degrees).is_equal(20.0)


func _table_inches(points: Array) -> Array:
	var valid_range: Rect2i = _ed._get_valid_cell_range()
	var center := Vector2((valid_range.position.x + valid_range.size.x / 2.0) * 3.0,
		(valid_range.position.y + valid_range.size.y / 2.0) * 3.0)
	var rotate := deg_to_rad(_ed.grid_rotation_degrees)
	var out: Array = []
	for p: Vector2 in points:
		out.append((p - center).rotated(rotate))
	return out


func test_host_undo_leaves_an_outside_marker_list_untouched_and_later_steps_store_markers_again() -> void:
	_ed._toggle_objective_at_position(Vector2(30, 24))
	var host_points: Array[Vector2] = []
	host_points.assign(_ed.mission_objectives)
	assert_int(host_points.size()).override_failure_message("host marker was not placed").is_greater(0)
	assert_int(_ed._undo_stack.size()).is_equal(1)
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	assert_int(_ed._undo_stack.size()).is_equal(2)

	var remote_b := Vector2(60, 24)
	var all_points: Array = []
	all_points.append_array(host_points)
	all_points.append(remote_b)
	_ed.set_objectives_from_table_inches(_table_inches(all_points))
	assert_int(_ed.mission_objectives.size()).is_equal(host_points.size() + 1)
	assert_int(_ed._undo_stack.size()).override_failure_message("a remote edit added an undo step").is_equal(2)

	_ed.undo()
	assert_int(_ed.placed_pieces.size()).is_equal(0)
	assert_int(_ed.mission_objectives.size()).override_failure_message("Undo of the paint dropped the outside marker list").is_equal(host_points.size() + 1)

	_ed.undo()
	assert_int(_ed.mission_objectives.size()).override_failure_message("Undo touched the outside marker list").is_equal(host_points.size() + 1)

	_ed._toggle_objective_at_position(Vector2(10, 10))
	assert_int(_ed._undo_stack.size()).is_equal(1)
	_ed.undo()
	assert_int(_ed.mission_objectives.size()).override_failure_message("A step made after the outside list no longer stored markers").is_equal(host_points.size() + 1)


func test_redo_does_not_bring_back_a_remote_marker_a_guest_removed() -> void:
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	var remote_b := Vector2(60, 24)
	_ed.set_objectives_from_table_inches(_table_inches([remote_b]))
	assert_int(_ed.mission_objectives.size()).is_equal(1)
	_ed.undo()
	assert_int(_ed.placed_pieces.size()).is_equal(0)
	assert_int(_ed.mission_objectives.size()).is_equal(1)
	_ed.set_objectives_from_table_inches([])
	assert_int(_ed.mission_objectives.size()).is_equal(0)
	_ed.redo()
	assert_int(_ed.placed_pieces.size()).is_equal(1)
	assert_int(_ed.mission_objectives.size()).override_failure_message("Redo brought back the removed guest marker").is_equal(0)


func test_a_remote_marker_reaches_an_open_paint_stroke_and_an_open_turn() -> void:
	_ed._begin_stroke()
	_ed.free_cells[Vector2i(1, 1)] = 1
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0)])
	_ed._end_stroke()
	assert_int(_ed._undo_stack.size()).is_equal(1)
	_ed.undo()
	assert_int(_ed.free_cells.size()).is_equal(0)
	assert_int(_ed.mission_objectives.size()).is_equal(1)
	_ed.rotation_slider.drag_started.emit()
	_ed.rotation_slider.value = 30.0
	_ed.set_objectives_from_table_inches([Vector2(12.0, 0.0), Vector2(0.0, 12.0)])
	var standing: Array = _ed.mission_objectives.duplicate()
	_ed.rotation_slider.drag_ended.emit(true)
	assert_int(_ed._undo_stack.size()).is_equal(1)
	_ed.undo()
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)
	assert_array(_ed.mission_objectives).override_failure_message("Undo of the turn changed the outside marker list").is_equal(standing)


func test_choosing_another_deployment_type_is_one_step_and_clears_redo() -> void:
	assert_int(_ed._undo_stack.size()).is_equal(0)
	_ed._on_deployment_type_selected(1)
	assert_int(_ed.deployment_type).is_equal(1)
	assert_int(_ed.deployment_type_option.selected).is_equal(1)
	assert_bool(_ed.show_deployment_zones).is_true()
	assert_int(_ed._undo_stack.size()).is_equal(1)
	_ed._on_deployment_type_selected(1)
	assert_int(_ed._undo_stack.size()).override_failure_message("choosing the same type added a step").is_equal(1)
	_ed.undo()
	assert_int(_ed.deployment_type).is_equal(0)
	assert_int(_ed.deployment_type_option.selected).is_equal(0)
	assert_bool(_ed.show_deployment_zones).is_false()
	assert_int(_ed._undo_stack.size()).is_equal(0)
	assert_int(_ed._redo_stack.size()).is_equal(1)
	_ed.redo()
	assert_int(_ed.deployment_type).is_equal(1)
	assert_int(_ed.deployment_type_option.selected).is_equal(1)
	assert_int(_ed._undo_stack.size()).is_equal(1)
	_ed.undo()
	_ed._on_deployment_type_selected(2)
	assert_int(_ed.deployment_type).is_equal(2)
	assert_int(_ed.deployment_type_option.selected).is_equal(2)
	assert_int(_ed._undo_stack.size()).is_equal(1)
	assert_int(_ed._redo_stack.size()).override_failure_message("a new choice left Redo alive").is_equal(0)
	_ed.undo()
	assert_int(_ed.deployment_type).is_equal(0)
	assert_int(_ed.deployment_type_option.selected).is_equal(0)


func test_a_programmatic_deployment_choice_adds_no_step() -> void:
	_ed._on_deployment_type_selected(1, false)
	assert_int(_ed.deployment_type).is_equal(1)
	assert_int(_ed._undo_stack.size()).override_failure_message("a programmatic deployment choice added a step").is_equal(0)


func test_clear_custom_zones_is_one_step_and_undo_restores_the_polygon_with_its_signal() -> void:
	var p1 := [Vector2(20, 30), Vector2(40, 30), Vector2(40, 50)]
	var p2 := [Vector2(60, 50), Vector2(40, 50), Vector2(40, 30)]
	_ed._on_deployment_type_selected(2)
	_ed.custom_zone_vertices_p1.assign(p1)
	_ed.custom_zone_vertices_p2.assign(p2)
	_ed._undo_stack.clear()
	_ed._redo_stack.clear()
	var seen: Array = []
	_ed.deployment_type_changed.connect(func(t: int) -> void:
		var zones: Dictionary = _ed.get_custom_zone_data()
		seen.append([t, zones["player1_world"].size(), zones["player2_world"].size()]))
	_ed._on_custom_zone_clear()
	assert_int(_ed.custom_zone_vertices_p1.size()).is_equal(0)
	assert_int(_ed.custom_zone_vertices_p2.size()).is_equal(0)
	assert_int(_ed._undo_stack.size()).is_equal(1)
	assert_array(seen).override_failure_message("Clear did not tell the table with empty zones").is_equal([[2, 0, 0]])
	seen.clear()
	_ed.undo()
	assert_array(_ed.custom_zone_vertices_p1).is_equal(p1)
	assert_array(_ed.custom_zone_vertices_p2).is_equal(p2)
	assert_array(seen).override_failure_message("Undo did not tell the table with the restored polygon").is_equal([[2, 3, 3]])
	_ed.redo()
	assert_int(_ed.custom_zone_vertices_p1.size()).is_equal(0)
	assert_array(seen).is_equal([[2, 3, 3], [2, 0, 0]])
	_ed.undo()
	assert_int(_ed._undo_stack.size()).is_equal(0)
	assert_int(_ed._redo_stack.size()).is_equal(1)
	_ed._on_custom_zone_clear()
	assert_int(_ed._undo_stack.size()).is_equal(1)
	assert_int(_ed._redo_stack.size()).override_failure_message("Clear after Undo left Redo alive").is_equal(0)


func test_history_steps_carry_the_deployment_type_both_ways() -> void:
	_ed._on_deployment_type_selected(1)
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	_ed._on_deployment_type_selected(0)
	assert_int(_ed._undo_stack.size()).is_equal(3)
	_ed.undo()
	assert_int(_ed.deployment_type).override_failure_message("Undo did not bring the deployment type stored with the step").is_equal(1)
	assert_int(_ed.deployment_type_option.selected).is_equal(1)
	assert_int(_ed.placed_pieces.size()).is_equal(1)
	_ed.undo()
	assert_int(_ed.deployment_type).is_equal(1)
	assert_int(_ed.placed_pieces.size()).is_equal(0)
	_ed.redo()
	assert_int(_ed.deployment_type).is_equal(1)
	assert_int(_ed.placed_pieces.size()).is_equal(1)
	_ed.undo()
	_ed.undo()
	assert_int(_ed.deployment_type).is_equal(0)
	assert_int(_ed.deployment_type_option.selected).is_equal(0)


func test_undo_of_a_terrain_piece_keeps_hidden_zones_and_says_nothing_about_deployment() -> void:
	_ed._on_deployment_type_selected(1)
	_ed.deployment_check.button_pressed = false
	assert_bool(_ed.show_deployment_zones).is_false()
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	var seen: Array = []
	_ed.deployment_type_changed.connect(func(t: int) -> void: seen.append(t))
	_ed.undo()
	assert_int(_ed.placed_pieces.size()).is_equal(0)
	assert_bool(_ed.show_deployment_zones).override_failure_message("Undo switched the hidden zones back on").is_false()
	assert_bool(_ed.deployment_check.button_pressed).override_failure_message("Undo ticked the hidden zone box").is_false()
	assert_array(seen).override_failure_message("Undo spoke about deployment that did not change").is_empty()


func test_undo_and_redo_end_a_drawing_that_has_begun() -> void:
	_ed._on_deployment_type_selected(2)
	_ed._on_custom_zone_start()
	assert_bool(_ed.custom_zone_editing).is_true()
	_ed.undo()
	assert_bool(_ed.custom_zone_editing).override_failure_message("Undo left a drawing open").is_false()
	_ed._handle_custom_zone_click(Vector2(30, 30))
	assert_int(_ed.custom_zone_vertices_p1.size()).override_failure_message("a click after Undo added a hidden vertex").is_equal(0)
	_ed._on_custom_zone_start()
	assert_bool(_ed.custom_zone_editing).is_true()
	_ed.redo()
	assert_bool(_ed.custom_zone_editing).override_failure_message("Redo left a drawing open").is_false()
	_ed._handle_custom_zone_click(Vector2(30, 30))
	assert_int(_ed.custom_zone_vertices_p1.size()).override_failure_message("a click after Redo added a hidden vertex").is_equal(0)


func test_undo_restores_a_drawn_polygon_closed_when_a_new_drawing_had_begun() -> void:
	var p1 := [Vector2(20, 30), Vector2(40, 30), Vector2(40, 50)]
	var p2 := [Vector2(60, 50), Vector2(40, 50), Vector2(40, 30)]
	_ed._on_deployment_type_selected(2)
	_ed.custom_zone_vertices_p1.assign(p1)
	_ed.custom_zone_vertices_p2.assign(p2)
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	_ed._on_custom_zone_start()
	assert_bool(_ed.custom_zone_editing).is_true()
	_ed.undo()
	assert_bool(_ed.custom_zone_editing).override_failure_message("Undo left the new drawing open").is_false()
	assert_int(_ed._custom_zone_current_count()).is_equal(3)
	assert_array(_ed.custom_zone_vertices_p1).is_equal(p1)
	assert_bool(_ed._custom_zone_confirm_btn.disabled).override_failure_message("the restored polygon was still taking vertices").is_true()
	_ed._handle_custom_zone_click(Vector2(50, 50))
	assert_int(_ed.custom_zone_vertices_p1.size()).override_failure_message("the restored closed polygon still took a vertex").is_equal(3)


func test_redo_while_the_slider_is_held_adds_no_stale_step_on_release() -> void:
	_ed.place_prefab("ruine_9x9", Vector2i(3, 3), 0, false, false)
	_ed.undo()
	assert_int(_ed._undo_stack.size()).is_equal(0)
	assert_int(_ed._redo_stack.size()).is_equal(1)
	_ed.rotation_slider.drag_started.emit()
	_ed.rotation_slider.value = 15.0
	_ed.redo()
	assert_int(_ed.placed_pieces.size()).is_equal(1)
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)
	assert_float(_ed.rotation_slider.value).is_equal(0.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 0°")
	var steps: int = _ed._undo_stack.size()
	_ed.rotation_slider.drag_ended.emit(true)
	assert_int(_ed._undo_stack.size()).override_failure_message("release after Redo added a stale step").is_equal(steps)
	assert_float(_ed.grid_rotation_degrees).is_equal(0.0)
	assert_str(_ed.rotation_label.text).is_equal("Grid Rotation: 0°")
