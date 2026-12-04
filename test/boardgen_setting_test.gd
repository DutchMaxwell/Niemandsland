extends GdUnitTestSuite
## The venue round a generated board's table (openspec/changes/small-tables-in-venues task 2.1): chosen by the board's theme, the room box, the long
## table, unshaded and shadowless, no collider, gone with the board, shown at High / Ultra only, the town's plank surround hidden while it shows.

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
	for part in ["Room/Floor", "Room/Ceiling", "Room/WallHero", "Room/WallEntrance", "Room/WallLeft", "Room/WallRight", "Table/Top"]:
		assert_object(s.get_node_or_null(part)).override_failure_message("the venue has no " + part).is_not_null()
	assert_int(s.find_children("*", "CollisionObject3D", true, false).size()).override_failure_message("a collider in a display-only venue").is_zero()
	for mesh: Node in s.find_children("*", "GeometryInstance3D", true, false):
		var g := mesh as GeometryInstance3D
		var mat := g.material_override as BaseMaterial3D
		assert_bool(mat != null and mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED).override_failure_message("%s takes the game's light" % g.name).is_true()
		assert_int(g.cast_shadow).override_failure_message("%s casts a shadow on the board" % g.name).is_equal(GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	var top := s.get_node_or_null("Table/Top") as MeshInstance3D
	if top != null:   # one table for the board and both 32 in trays beside it (x +-1.477)
		assert_vector((top.mesh as BoxMesh).size).is_equal(Vector3(3.40, 0.075, 1.60))
		assert_float(top.position.y + 0.0375).is_equal_approx(-0.010, 0.0005)
	var floor_box := s.get_node_or_null("Room/Floor") as MeshInstance3D
	if floor_box != null:
		assert_float(floor_box.position.y + (floor_box.mesh as BoxMesh).size.y * 0.5).is_equal_approx(-0.80, 0.0005)


func test_the_setting_follows_the_board_theme() -> void:
	assert_str(BoardgenSetting.kind_for(BoardgenTheme.DEEPWORKS)).is_equal(BoardgenSetting.FOUNDRY_VAULT)
	assert_str(BoardgenSetting.kind_for(BoardgenTheme.RUIN_TOWN)).is_equal(BoardgenSetting.WATCHMANS_INN)
	assert_str(BoardgenSetting.kind_for("temperate_grassland")).is_empty()


func test_shown_at_high_and_ultra_on_forward_plus_only() -> void:
	assert_bool(BoardgenSetting.shown_at(3, "forward_plus")).is_true()
	assert_bool(BoardgenSetting.shown_at(4, "forward_plus")).is_true()
	assert_bool(BoardgenSetting.shown_at(2, "forward_plus")).is_false()
	assert_bool(BoardgenSetting.shown_at(4, "gl_compatibility")).is_false()


func test_a_tiefwerk_board_stands_in_the_foundry_vault_and_takes_it_along() -> void:
	var board := _board(str_to_var(FileAccess.get_file_as_string(FIXTURE)))
	_assert_setting(board, "foundry_vault")
	var table := board.get_parent()
	table.remove_child(board)
	board.free()
	assert_int(table.find_children("TableSetting", "", true, false).size()).is_zero()


func test_a_town_board_stands_in_the_watchmans_inn_and_its_planks_give_way() -> void:
	var layout := _town()
	if layout.is_empty():
		return   # (no NmlCore binding in this run)
	var board := _board(layout)
	_assert_setting(board, "watchmans_inn")
	var s := board.get_node_or_null("TableSetting") as Node3D
	var surround := board.get_node_or_null("Surround") as Node3D
	if s != null and surround != null:
		assert_bool(surround.visible).override_failure_message("planks and the inn at once").is_equal(not s.visible)
	board.get_parent().remove_child(board)
	board.free()


func test_the_setup_preview_lays_the_board_without_its_setting() -> void:
	var table: StubTable = auto_free(StubTable.new())
	add_child(table)
	var board: Node3D = await BoardgenGreybox.preview(table, str_to_var(FileAccess.get_file_as_string(FIXTURE)), "tiefwerk", func() -> bool: return true, 10.0)
	assert_object(board).override_failure_message("the preview laid no board").is_not_null()
	if board == null:
		return
	assert_object(board.get_node_or_null("TableSetting")).override_failure_message("the setup preview builds the vault round its board").is_null()
	table.remove_child(board)
	board.free()


func test_the_room_box_holds_the_table_and_the_trays() -> void:
	var size := BoardgenSetting.ROOM_MAX - BoardgenSetting.ROOM_MIN
	assert_vector(size).is_equal_approx(Vector2(6.80, 6.00), Vector2(0.001, 0.001))
	assert_float(BoardgenSetting.TABLE_TOP_M.x * 0.5).override_failure_message("the trays (x +-1.477) hang over the table's ends").is_greater(1.477)
	assert_float(BoardgenSetting.ROOM_MIN.x).is_less(-BoardgenSetting.TABLE_TOP_M.x * 0.5 - 1.0)
	assert_float(BoardgenSetting.ROOM_MAX.x).is_greater(BoardgenSetting.TABLE_TOP_M.x * 0.5 + 1.0)
