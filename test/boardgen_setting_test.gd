extends GdUnitTestSuite
## The world round a generated board's table (openspec/specs/boardgen/table-surroundings/spec.md step 3): chosen by the board's theme, a plinth, a floor
## and the backdrop root, no collider, gone with the board, shown at High / Ultra only, the town's plank surround hidden while it shows.

const FIXTURE := "res://test/fixtures/boardgen/layout_42.txt"   # a Tiefwerk layout


class StubTable extends Node3D:   # what a board reads of table.gd: the size in feet and the resize signal
	signal table_resized(size_feet: Vector2)
	var table_size := Vector2(4, 4)


func _town() -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	return core.boardgen_layout_themed(7, "ruintown") if core != null and core.has_method("boardgen_layout_themed") else {}


func _board(layout: Dictionary) -> Node3D:
	var table: StubTable = auto_free(StubTable.new())
	add_child(table)
	return BoardgenGreybox.attach(table, layout)


func _assert_setting(board: Node3D, kind: String) -> void:
	var s := board.get_node_or_null("TableSetting")
	assert_object(s).override_failure_message("a %s board stands in the void: no TableSetting" % kind).is_not_null()
	if s == null:
		return
	assert_str(str(s.get("kind"))).is_equal(kind)
	for part in ["Plinth", "Floor", "Backdrop"]:
		assert_object(s.get_node_or_null(part)).override_failure_message("the setting has no " + part).is_not_null()
	assert_int(s.find_children("*", "CollisionObject3D", true, false).size()).override_failure_message("a collider in a display-only setting").is_zero()
	var plinth := s.get_node_or_null("Plinth") as MeshInstance3D
	if plinth != null:
		assert_float((plinth.mesh as BoxMesh).size.x).is_greater(4 * 0.3048)


func test_the_setting_follows_the_board_theme() -> void:
	assert_str(BoardgenSetting.kind_for(BoardgenTheme.DEEPWORKS)).is_equal(BoardgenSetting.UNDERCITY)
	assert_str(BoardgenSetting.kind_for(BoardgenTheme.RUIN_TOWN)).is_equal(BoardgenSetting.TOWN)
	assert_str(BoardgenSetting.kind_for("temperate_grassland")).is_empty()


func test_shown_at_high_and_ultra_on_forward_plus_only() -> void:
	assert_bool(BoardgenSetting.shown_at(3, "forward_plus")).is_true()
	assert_bool(BoardgenSetting.shown_at(4, "forward_plus")).is_true()
	assert_bool(BoardgenSetting.shown_at(2, "forward_plus")).is_false()
	assert_bool(BoardgenSetting.shown_at(4, "gl_compatibility")).is_false()


func test_a_tiefwerk_board_stands_in_the_undercity_hall_and_takes_it_along() -> void:
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	_assert_setting(board, "undercity_hall")
	var table := board.get_parent()
	table.remove_child(board)
	board.free()
	assert_int(table.find_children("TableSetting", "", true, false).size()).is_zero()


func test_a_town_board_stands_on_the_town_square_and_its_planks_give_way() -> void:
	var layout := _town()
	if layout.is_empty():
		return   # (no NmlCore binding in this run)
	var board := _board(layout)
	_assert_setting(board, "town_square")
	var s := board.get_node_or_null("TableSetting") as Node3D
	var surround := board.get_node_or_null("Surround") as Node3D
	if s != null and surround != null:
		assert_bool(surround.visible).override_failure_message("planks and the square at once").is_equal(not s.visible)
	board.get_parent().remove_child(board)
	board.free()


func test_the_setup_preview_lays_the_board_without_its_setting() -> void:
	var table: StubTable = auto_free(StubTable.new())
	add_child(table)
	var board: Node3D = await BoardgenGreybox.preview(table, str_to_var(FileAccess.get_file_as_string(FIXTURE)), "tiefwerk", func() -> bool: return true, 10.0)
	assert_object(board).override_failure_message("the preview laid no board").is_not_null()
	if board == null:
		return
	assert_object(board.get_node_or_null("TableSetting")).override_failure_message("the setup preview builds the hall round its board").is_null()
	table.remove_child(board)
	board.free()


func test_the_undercity_hall_plan_is_seeded_and_stays_off_the_table_and_inside_the_floor() -> void:
	var a := BoardgenSettingUndercity.plan(42)
	assert_str(var_to_str(a)).override_failure_message("the hall moves between two builds of one board").is_equal(var_to_str(BoardgenSettingUndercity.plan(42)))
	assert_int(a.size()).override_failure_message("one MultiMesh per module: over the draw-call budget").is_less_equal(20)
	var table_half := 4.0 * 0.3048 * 0.5 + 0.5
	for module: String in a:
		for item: Dictionary in a[module]:
			var p: Vector3 = (item["xf"] as Transform3D).origin
			assert_bool(absf(p.x) > table_half or absf(p.z) > table_half).override_failure_message("%s on the table" % module).is_true()
			assert_float(Vector2(p.x, p.z).length()).is_less(BoardgenSetting.FLOOR_HALF_M * 0.5)


func test_the_hall_stands_under_the_backdrop_with_no_collider() -> void:
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	var backdrop := board.get_node_or_null("TableSetting/Backdrop")
	assert_int(backdrop.get_child_count() if backdrop != null else 0).override_failure_message("an empty hall").is_greater(5)
	board.get_parent().remove_child(board)
	board.free()


func test_the_town_square_plan_is_seeded_and_stays_off_the_table_and_inside_the_floor() -> void:
	var a := BoardgenSettingTown.plan(7)
	assert_str(var_to_str(a)).override_failure_message("the square moves between two builds of one board").is_equal(var_to_str(BoardgenSettingTown.plan(7)))
	assert_int(a.size()).override_failure_message("one MultiMesh per module: over the draw-call budget").is_less_equal(20)
	var table_half := 4.0 * 0.3048 * 0.5 + 0.5
	for module: String in a:
		assert_bool(module.begins_with("dr_")).override_failure_message("%s is no dressing-kit module" % module).is_true()
		for item: Dictionary in a[module]:
			var p: Vector3 = (item["xf"] as Transform3D).origin
			assert_bool(absf(p.x) > table_half or absf(p.z) > table_half).override_failure_message("%s on the table" % module).is_true()
			assert_float(Vector2(p.x, p.z).length()).is_less(BoardgenSetting.FLOOR_HALF_M * 0.5)


func test_the_square_stands_under_the_backdrop_with_no_collider() -> void:
	var layout := _town()
	if layout.is_empty():
		return   # (no NmlCore binding in this run)
	var board := _board(layout)
	var backdrop := board.get_node_or_null("TableSetting/Backdrop")
	assert_int(backdrop.find_children("*", "MultiMeshInstance3D", false, false).size() if backdrop != null else 0).override_failure_message("an empty square").is_greater(5)
	assert_int(backdrop.find_children("*", "CollisionObject3D", true, false).size() if backdrop != null else 0).is_zero()
	board.get_parent().remove_child(board)
	board.free()
