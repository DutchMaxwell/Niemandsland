extends GdUnitTestSuite
## The bundled tutorial board carries the three objective markers lesson T-06 asks the player
## to own, placed clear of terrain, models and both deployment zones, and the board builder
## writes the same list on a rebuild.

const BOARD := "res://assets/tutorial/tutorial_board.nml"
const BUILDER_PATH := "res://tools/tutorial_board_builder.gd"
const INCH := 0.0254
const GRID_INCHES := 3.0
const MIN_CLEARANCE_IN := 3.0
const MIN_SIDE_OFFSET_IN := 18.0
const MAX_SIDE_OFFSET_IN := 24.0
const MIN_SEPARATION_IN := 9.0
const FRONT_LINE_ZONE_IN := 12.0
const EPS := 0.001


func _board() -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(BOARD))
	return parsed if parsed is Dictionary else {}


func _markers(board: Dictionary) -> Array:
	var out: Array = []
	var table: Dictionary = board.get("table", {})
	for obj in table.get("mission_objectives", []):
		if obj is Dictionary:
			out.append(Vector2(float(obj.get("x", 0.0)), float(obj.get("y", 0.0))))
	return out


func _valid_center_and_size(board: Dictionary) -> Dictionary:
	var table: Dictionary = board.get("table", {})
	var feet: Array = table.get("size_feet", [6.0, 4.0])
	var table_in := Vector2(float(feet[0]) * 12.0, float(feet[1]) * 12.0)
	var grid := int(ceil(table_in.length() / GRID_INCHES))
	if grid % 2 != 0:
		grid += 1
	var half := int(grid / 2)
	var side_x := floori(float(feet[0]) * 6.0 / GRID_INCHES + 0.0001)
	var side_y := floori(float(feet[1]) * 6.0 / GRID_INCHES + 0.0001)
	var min_x := maxi(0, half - side_x)
	var min_y := maxi(0, half - side_y)
	return {
		"center": Vector2((min_x + side_x) * GRID_INCHES, (min_y + side_y) * GRID_INCHES),
		"size_in": table_in,
	}


func _rect_distance(p: Vector2, rect: Rect2) -> float:
	var dx := maxf(maxf(rect.position.x - p.x, 0.0), p.x - rect.end.x)
	var dy := maxf(maxf(rect.position.y - p.y, 0.0), p.y - rect.end.y)
	return Vector2(dx, dy).length()


func test_every_lesson_step_needing_an_objective_marker_finds_one_on_its_board() -> void:
	var markers := _markers(_board())
	var needing: Array[String] = []
	for lesson in TutorialFlow.build_tool_track():
		for step in lesson.get("steps", []):
			if int(step.get("event", TutorialFlow.Event.NONE)) == TutorialFlow.Event.OBJECTIVE_SET:
				needing.append("%s/%s" % [String(lesson.get("id", "")), String(step.get("id", ""))])
	assert_bool(needing.is_empty()) \
		.override_failure_message("fixture: no lesson step requires an objective marker").is_false()
	for id in needing:
		assert_bool(markers.is_empty()) \
			.override_failure_message("%s asks for an objective marker, but its board carries none" % id) \
			.is_false()


func test_the_three_markers_sit_on_the_middle_line_clear_of_terrain_models_and_zones() -> void:
	var board := _board()
	var markers := _markers(board)
	assert_int(markers.size()) \
		.override_failure_message("the tutorial board needs three objective markers, found %d" % markers.size()) \
		.is_equal(3)
	if markers.size() != 3:
		return
	var table: Dictionary = board.get("table", {})
	var geo := _valid_center_and_size(board)
	var center: Vector2 = geo["center"]
	var table_in: Vector2 = geo["size_in"]
	for i in markers.size():
		var entries: Array = table.get("mission_objectives", [])
		var owner := int((entries[i] as Dictionary).get("owner", -1))
		assert_int(owner) \
			.override_failure_message("marker %d starts with owner %d, not 0" % [i + 1, owner]) \
			.is_equal(0)

	var sorted := markers.duplicate()
	sorted.sort_custom(func(a, b) -> bool: return (a as Vector2).x < (b as Vector2).x)
	var left: Vector2 = sorted[0]
	var middle: Vector2 = sorted[1]
	var right: Vector2 = sorted[2]
	assert_bool(absf(left.y - center.y) <= MIN_CLEARANCE_IN + EPS) \
		.override_failure_message("left marker %s leaves the middle line band" % str(left)).is_true()
	assert_float(middle.distance_to(center)) \
		.override_failure_message("middle marker %s is not near the centre %s" % [str(middle), str(center)]) \
		.is_less_equal(1.0)
	assert_bool(absf(right.y - center.y) <= MIN_CLEARANCE_IN + EPS) \
		.override_failure_message("right marker %s leaves the middle line band" % str(right)).is_true()
	var left_offset := center.x - left.x
	var right_offset := right.x - center.x
	for side in [["left", left_offset], ["right", right_offset]]:
		var offset := float(side[1])
		assert_bool(offset >= MIN_SIDE_OFFSET_IN - EPS and offset <= MAX_SIDE_OFFSET_IN + EPS) \
			.override_failure_message("%s marker sits %.1f in from the centre (wanted %.0f..%.0f)" % [
				side[0], offset, MIN_SIDE_OFFSET_IN, MAX_SIDE_OFFSET_IN]).is_true()

	var cells: Array[Rect2] = []
	var grid_cells: Dictionary = table.get("grid_cells", {})
	for key in grid_cells:
		var parts := str(key).split(",")
		if parts.size() != 2:
			continue
		var ix := int(parts[0])
		var iy := int(parts[1])
		cells.append(Rect2(ix * GRID_INCHES, iy * GRID_INCHES, GRID_INCHES, GRID_INCHES))
	var models: Array[Vector2] = []
	for obj in board.get("objects", []):
		if obj is Dictionary and str(obj.get("type", "")) == "opr_unit":
			var pos: Array = obj.get("position", [0, 0, 0])
			models.append(Vector2(float(pos[0]) / INCH + center.x, float(pos[2]) / INCH + center.y))
	assert_bool(cells.is_empty()).override_failure_message("fixture: the board has no terrain cells").is_false()
	assert_bool(models.is_empty()).override_failure_message("fixture: the board has no models").is_false()

	var low_zone_end := center.y - table_in.y / 2.0 + FRONT_LINE_ZONE_IN
	var high_zone_start := center.y + table_in.y / 2.0 - FRONT_LINE_ZONE_IN
	for i in markers.size():
		var marker: Vector2 = markers[i]
		var min_terrain := INF
		for rect in cells:
			min_terrain = minf(min_terrain, _rect_distance(marker, rect))
		var min_model := INF
		for model in models:
			min_model = minf(min_model, marker.distance_to(model))
		print("TUTORIAL_OBJECTIVES marker %d at %s: terrain %.3f in, model %.3f in" % [
			i + 1, str(marker), min_terrain, min_model])
		assert_float(min_terrain) \
			.override_failure_message("marker %d at %s is %.2f in from a terrain cell" % [i + 1, str(marker), min_terrain]) \
			.is_greater_equal(MIN_CLEARANCE_IN - EPS)
		assert_float(min_model) \
			.override_failure_message("marker %d at %s is %.2f in from a model" % [i + 1, str(marker), min_model]) \
			.is_greater_equal(MIN_CLEARANCE_IN - EPS)
		assert_bool(marker.y > low_zone_end + EPS and marker.y < high_zone_start - EPS) \
			.override_failure_message("marker %d at %s sits in a deployment zone (%.0f..%.0f / %.0f..%.0f)" % [
				i + 1, str(marker), center.y - table_in.y / 2.0, low_zone_end,
				high_zone_start, center.y + table_in.y / 2.0]).is_true()

	for i in markers.size():
		for j in range(i + 1, markers.size()):
			var gap: float = (markers[i] as Vector2).distance_to(markers[j] as Vector2)
			assert_float(gap) \
				.override_failure_message("markers %d and %d are only %.2f in apart" % [i + 1, j + 1, gap]) \
				.is_greater(MIN_SEPARATION_IN)


func test_the_board_builder_writes_the_same_three_markers() -> void:
	var script: Script = load(BUILDER_PATH)
	var constants: Dictionary = script.get_script_constant_map()
	var configured: Variant = constants.get("OBJECTIVE_MARKERS_INCHES", [])
	var built: Array = []
	for v in (configured if configured is Array else []):
		built.append(Vector2((v as Vector2).x, (v as Vector2).y))
	var board := _board()
	var board_markers := _markers(board)
	assert_int(board_markers.size()) \
		.override_failure_message("the tutorial board carries no objective markers") \
		.is_equal(3)
	# The shipped board predates table-centred markers (migrated on load); compare in that frame.
	var geo := _valid_center_and_size(board)
	var center: Vector2 = geo["center"]
	var table: Dictionary = board.get("table", {})
	var turn := deg_to_rad(float(table.get("grid_rotation", 0.0)))
	var expected: Array = []
	for marker: Vector2 in board_markers:
		expected.append((marker - center).rotated(turn))
	assert_array(built) \
		.override_failure_message("the board builder's objective list is missing or differs from the board") \
		.is_equal(expected)
