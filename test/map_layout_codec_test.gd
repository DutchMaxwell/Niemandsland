extends GdUnitTestSuite
## The map file is read through one codec: placed pieces with pose and seed, painted cells and free walls with
## role and taper direction. Strict validation refuses a malformed model or a piece this build does not know
## without touching the editor's map; an older map file still loads with the defaults of its missing fields.

const SCENE := preload("res://scenes/map_layout.tscn")
const FILE := "user://map_layout_codec_test.json"
const FOREST := 2
const REFUSED := "This layout file cannot be read. Nothing was changed."


func _ed() -> Control:
	var ed: Control = auto_free(SCENE.instantiate())
	add_child(ed)
	await get_tree().process_frame
	return ed


func _state(ed: Control) -> Dictionary:
	var pieces: Array = ed.placed_pieces.map(func(p: Dictionary) -> Array:
		return [p["prefab_key"], p["origin"], int(p["rotation"]), bool(p["flip"]), int(p["seed"])])
	var walls: Array = ed.free_walls.map(func(w: Dictionary) -> Array:
		return [w["edge_cell"], int(w["edge_side"]), str(w["wall_key"]), float(w["length_inches"]), int(w["sub_position"]),
			str(w["role"]), int(w["taper_dir"])])
	var objects: Array = ed.placed_objects.map(func(o: Dictionary) -> Array:
		return [str(o["object_type"]), o["cell"], o["offset"], float(o.get("angle_deg", 0.0))])
	pieces.sort()
	walls.sort()
	objects.sort()
	return {"pieces": pieces, "cells": ed.free_cells.duplicate(true), "walls": walls, "objects": objects}


func _write(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


func _notice(ed: Control) -> Label:
	return ed.find_child("TableSizeNotice", true, false) as Label


func _map_1_6() -> Dictionary:
	return {
		"version": "1.6",
		"table_size": {"x": 6.0, "y": 4.0},
		"grid_rotation": 0.0,
		"deployment_type": 0,
		"custom_zones": {"player1": [], "player2": []},
		"mission_objectives": [],
		"placed_pieces": [{"prefab_key": "ruine_9x9", "origin_x": 3, "origin_y": 3, "rotation": 0, "flip": false, "seed": 1}],
		"free_cells": {},
		"free_walls": [],
	}


func test_a_map_file_round_trips_a_tapered_wall_a_seeded_piece_and_a_turned_container_twice() -> void:
	var first := await _ed()
	first.free_cells[Vector2i(4, 4)] = FOREST
	first.place_prefab("wald_9x9", Vector2i(12, 12), 90, true, false)
	first.placed_pieces[0]["seed"] = 4242
	first.place_prefab("blocker_6x3", Vector2i(3, 12), 90, false, false)
	first.free_walls.append({"edge_cell": Vector2i(4, 4), "edge_side": 2, "wall_key": "__proc__",
		"length_inches": 3.0, "sub_position": 0, "role": "crumble_steep", "taper_dir": 2})
	first._rebuild_derived()
	var expected := _state(first)
	assert_bool(expected["objects"].any(func(o: Array) -> bool: return o[0] == "container" and is_equal_approx(float(o[3]), 90.0))) \
		.override_failure_message("the turned container has no 90 degree angle").is_true()
	first.save_layout(FILE)
	var second := await _ed()
	assert_bool(second.load_layout(FILE)).is_true()
	assert_dict(_state(second)).override_failure_message("first reopen").is_equal(expected)
	second.save_layout(FILE)
	var third := await _ed()
	assert_bool(third.load_layout(FILE)).is_true()
	assert_dict(_state(third)).override_failure_message("second reopen").is_equal(expected)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))


func test_a_turned_map_keeps_a_marker_on_its_table_place_and_writes_the_grid_frame() -> void:
	var path := "user://map_layout_codec_objective_turned.json"
	var ed := await _ed()
	ed.grid_rotation_degrees = 30.0
	ed.set_objectives_from_table_inches([Vector2(10.0, 0.0)])
	ed.save_layout(path)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_str(str(saved.get("version", ""))).is_equal("1.6")
	var marker: Dictionary = saved.mission_objectives[0]
	var grid_marker := Vector2(45.0, 45.0) + Vector2(10.0, 0.0).rotated(-deg_to_rad(30.0))
	assert_float(float(marker.x)).is_equal_approx(grid_marker.x, 0.0001)
	assert_float(float(marker.y)).is_equal_approx(grid_marker.y, 0.0001)
	var second := await _ed()
	assert_bool(second.load_layout(path)).is_true()
	assert_float(second.grid_rotation_degrees).is_equal(30.0)
	assert_vector(second.mission_objectives[0]).is_equal_approx(Vector2(10.0, 0.0), Vector2.ONE * 0.0001)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_a_1_3_file_reads_its_grid_cells_even_with_an_extra_free_cells() -> void:
	var path := "user://map_layout_codec_1_3.json"
	_write(path, {"version": "1.3", "table_size": {"x": 6, "y": 4}, "grid_rotation": 0.0, "deployment_type": 0,
		"grid_cells": {"4,4": FOREST}, "custom_zones": {"player1": [], "player2": []},
		"mission_objectives": [], "free_cells": {}})
	var ed := await _ed()
	assert_bool(ed.load_layout(path)).is_true()
	assert_int(int(ed.free_cells.get(Vector2i(4, 4), -1))).is_equal(FOREST)
	assert_int(ed.free_cells.size()).is_equal(1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_a_saved_map_file_is_version_1_6_with_the_source_model_fields() -> void:
	var ed := await _ed()
	ed.free_cells[Vector2i(4, 4)] = FOREST
	ed.place_prefab("wald_9x9", Vector2i(12, 12), 90, true, false)
	ed.placed_pieces[0]["seed"] = 4242
	ed.free_walls.append({"edge_cell": Vector2i(4, 4), "edge_side": 2, "wall_key": "__proc__",
		"length_inches": 3.0, "sub_position": 0, "role": "crumble_steep", "taper_dir": 2})
	ed._rebuild_derived()
	ed.save_layout(FILE)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	assert_str(str(saved.get("version", ""))).is_equal("1.6")
	var piece: Dictionary = saved.get("placed_pieces", [])[0]
	assert_dict(piece).contains_keys(["prefab_key", "origin_x", "origin_y", "rotation", "flip", "seed"])
	assert_str(str(piece.get("prefab_key", ""))).is_equal("wald_9x9")
	assert_int(int(piece.get("seed", 0))).is_equal(4242)
	assert_bool(bool(piece.get("flip", false))).is_true()
	var wall: Dictionary = saved.get("free_walls", [])[0]
	assert_str(str(wall.get("role", ""))).is_equal("crumble_steep")
	assert_int(int(wall.get("taper_dir", -1))).is_equal(2)
	assert_bool((saved.get("free_cells", {}) as Dictionary).has("4,4")).is_true()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))


func test_an_older_map_file_loads_with_wall_defaults() -> void:
	var path := "user://map_layout_codec_old.json"
	_write(path, {
		"version": "1.5", "table_size": {"x": 6, "y": 4}, "grid_rotation": 0.0, "deployment_type": 0,
		"placed_pieces": [{"prefab_key": "ruine_9x9", "origin_x": 9, "origin_y": 9, "rotation": 0, "flip": false, "seed": 7}],
		"free_cells": {"9,9": 1},
		"free_walls": [{"edge_cell_x": 14, "edge_cell_y": 9, "edge_side": 2, "wall_key": "__proc__",
			"length_inches": 3.0, "sub_position": 0}],
	})
	var ed := await _ed()
	assert_bool(ed.load_layout(path)).is_true()
	assert_int(ed.placed_pieces.size()).is_equal(1)
	assert_int(int(ed.placed_pieces[0]["seed"])).is_equal(7)
	assert_array(ed.free_walls).has_size(1)
	assert_array([ed.free_walls[0]["role"], int(ed.free_walls[0]["taper_dir"])]).is_equal(["full", -1])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_a_map_file_with_an_unknown_piece_or_bad_field_is_refused_and_changes_nothing() -> void:
	var ed := await _ed()
	ed.place_prefab("wald_9x9", Vector2i(12, 12), 0, false, false)
	ed._rebuild_derived()
	var before := _state(ed)
	ed.save_layout(FILE)
	for fault: Dictionary in [
			{"placed_pieces": [{"prefab_key": "piece_from_the_future", "origin_x": 4, "origin_y": 4, "rotation": 0,
				"flip": false, "seed": 1}]},
			{"free_walls": [{"edge_cell_x": 4, "edge_cell_y": 4, "edge_side": 2, "wall_key": "__proc__",
				"length_inches": -3.0, "sub_position": 0}]},
			{"free_cells": {"four,four": FOREST}}]:
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FILE))
		data.merge(fault, true)
		_write(FILE, data)
		assert_bool(ed.load_layout(FILE)).override_failure_message("a bad map file was loaded: %s" % [fault]).is_false()
		assert_dict(_state(ed)).override_failure_message("a refused load changed the map: %s" % [fault]).is_equal(before)
		var notice := _notice(ed)
		assert_bool(notice != null and notice.visible and notice.text == REFUSED) \
			.override_failure_message("the player is not told the file was refused: %s" % [fault]).is_true()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))


func test_a_1_6_file_with_a_missing_section_is_refused_and_changes_nothing() -> void:
	var ed := await _ed()
	ed.place_prefab("wald_9x9", Vector2i(12, 12), 0, false, false)
	ed._rebuild_derived()
	var before := _state(ed)
	var missing_cases: Array = [
		["placed_pieces"], ["free_cells"], ["free_walls"],
		["placed_pieces", "free_cells", "free_walls"],
	]
	for missing: Array in missing_cases:
		var data := _map_1_6()
		for key: String in missing:
			data.erase(key)
		_write(FILE, data)
		assert_bool(ed.load_layout(FILE)).override_failure_message("a 1.6 file without %s was loaded" % [missing]).is_false()
		assert_dict(_state(ed)).override_failure_message("a refused load changed the map: %s" % [missing]).is_equal(before)
		var notice := _notice(ed)
		assert_bool(notice != null and notice.visible and notice.text == REFUSED) \
			.override_failure_message("no refusal line for a 1.6 file without %s" % [missing]).is_true()
	var empty := _map_1_6()
	empty.placed_pieces = []
	_write(FILE, empty)
	assert_bool(ed.load_layout(FILE)).override_failure_message("an intentionally empty 1.6 map was refused").is_true()
	assert_int(ed.placed_pieces.size()).is_equal(0)
	assert_bool(ed.free_cells.is_empty()).is_true()
	assert_int(ed.free_walls.size()).is_equal(0)
	assert_int(ed.placed_objects.size()).is_equal(0)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))


func test_an_unknown_version_or_missing_terrain_section_is_refused_and_keeps_undo_and_redo() -> void:
	var ed := await _ed()
	ed.place_prefab("ruine_9x9", Vector2i(2, 2), 0, false, false)
	ed.place_prefab("wald_9x9", Vector2i(12, 12), 0, false, false)
	ed._rebuild_derived()
	ed.undo()
	var before := _state(ed)
	var undo_before: Array = ed._undo_stack.duplicate(true)
	var redo_before: Array = ed._redo_stack.duplicate(true)
	assert_int(undo_before.size()).override_failure_message("the test needs an undo step").is_greater(0)
	assert_int(redo_before.size()).override_failure_message("the test needs a redo step").is_greater(0)
	var missing_1_5 := {
		"version": "1.5", "table_size": {"x": 6, "y": 4}, "grid_rotation": 0.0, "deployment_type": 0,
		"placed_pieces": [], "free_cells": {}, "free_walls": [],
	}
	missing_1_5.erase("free_walls")
	var broken_1_3 := {"version": "1.3", "table_size": {"x": 6, "y": 4}, "grid_cells": null, "free_cells": {}}
	for data: Dictionary in [{}, {"version": "1.7", "terrain": []}, missing_1_5, broken_1_3]:
		_write(FILE, data)
		assert_bool(ed.load_layout(FILE)).override_failure_message("a non-map was loaded: %s" % [data]).is_false()
		assert_dict(_state(ed)).override_failure_message("a refused load changed the map: %s" % [data]).is_equal(before)
		assert_array(ed._undo_stack).override_failure_message("a refused load changed undo: %s" % [data]).is_equal(undo_before)
		assert_array(ed._redo_stack).override_failure_message("a refused load changed redo: %s" % [data]).is_equal(redo_before)
		var notice := _notice(ed)
		assert_bool(notice != null and notice.visible and notice.text == REFUSED) \
			.override_failure_message("no refusal line for %s" % [data]).is_true()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))


func test_a_broken_objective_is_refused_before_any_change() -> void:
	var ed := await _ed()
	ed.grid_rotation_degrees = 90.0
	ed.rotation_slider.set_value_no_signal(90.0)
	ed.custom_zone_vertices_p1.assign([Vector2(1, 1), Vector2(10, 1), Vector2(10, 10)])
	ed.custom_zone_vertices_p2.assign([Vector2(20, 20), Vector2(30, 20), Vector2(30, 30)])
	ed.mission_objectives.assign([Vector2(6, 6), Vector2(24, 24)])
	ed.place_prefab("ruine_9x9", Vector2i(2, 2), 0, false, false)
	ed._rebuild_derived()
	var before := _state(ed)
	var rotation_before: float = ed.grid_rotation_degrees
	var slider_before: float = ed.rotation_slider.value
	var objectives_before: Array[Vector2] = ed.mission_objectives.duplicate()
	var zones_before: Array = [ed.custom_zone_vertices_p1.duplicate(), ed.custom_zone_vertices_p2.duplicate()]
	var undo_before: int = ed._undo_stack.size()
	var redo_before: int = ed._redo_stack.size()
	var data := _map_1_6()
	data.grid_rotation = 180.0
	data.mission_objectives = [null]
	_write(FILE, data)
	assert_bool(ed.load_layout(FILE)).override_failure_message("a broken objective was loaded").is_false()
	assert_dict(_state(ed)).override_failure_message("the refused load changed the board").is_equal(before)
	assert_float(ed.grid_rotation_degrees).override_failure_message("the refused load changed the board rotation").is_equal(rotation_before)
	assert_float(ed.rotation_slider.value).override_failure_message("the refused load changed the rotation control").is_equal(slider_before)
	assert_array(ed.mission_objectives).override_failure_message("the refused load changed the objectives").is_equal(objectives_before)
	assert_array([ed.custom_zone_vertices_p1.duplicate(), ed.custom_zone_vertices_p2.duplicate()]) \
		.override_failure_message("the refused load changed the zones").is_equal(zones_before)
	assert_int(ed._undo_stack.size()).override_failure_message("the refused load changed the undo history").is_equal(undo_before)
	assert_int(ed._redo_stack.size()).override_failure_message("the refused load changed the redo history").is_equal(redo_before)
	var notice := _notice(ed)
	assert_bool(notice != null and notice.visible and notice.text == REFUSED) \
		.override_failure_message("the player is not told the broken file was refused").is_true()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))
