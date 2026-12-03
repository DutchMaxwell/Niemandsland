extends GdUnitTestSuite
## The flat terrain tiles, the objective seize rings and the objective tokens lie ON the ground, like the deployment zones
## (test/boardgen_zone_ground_test.gd). A generated board (ruin town, Tiefwerk) lays a 1 mm level-0 skin over the table
## (BoardgenGreybox.SKIN_IN); the tiles (1 mm) and the rings (0.6 mm) sat at fixed heights over the bare table plane, under or
## inside that skin. They follow the table's ground lift (Table.ground_lift_m); a bare table keeps the old heights (issue #71/#72).

const FIXTURE := "res://test/fixtures/boardgen/layout_42.txt"
const Overlay := preload("res://scripts/terrain_overlay.gd")
const TABLE_FEET := Vector2(6.0, 4.0)
const TOKEN_HALF_M := 0.0015   # the 3 mm token, centre-anchored
const CELLS := {Vector2i(14, 14): Overlay.TerrainType.RUINS, Vector2i(16, 12): Overlay.TerrainType.FOREST}
const OBJECTIVES := [Vector3(0.0, 0.0, 0.0), Vector3(0.4, 0.0, -0.2)]


class QuietTable extends "res://scripts/table.gd":   # the real ground-lift hook without the biome build of _ready
	func _ready() -> void:
		pass


func _table() -> Node3D:
	var table: Node3D = auto_free(QuietTable.new())
	add_child(table)
	var overlay: Node3D = Overlay.new()
	overlay.name = "TerrainOverlay"
	table.add_child(overlay)
	overlay.table_size_feet = TABLE_FEET
	return table


func _layout(theme: String) -> Dictionary:
	var layout: Dictionary = str_to_var(FileAccess.get_file_as_string(FIXTURE))
	layout["theme"] = theme
	return layout


func _draw(overlay: Node) -> void:
	overlay.set_overlay_mode(Overlay.OverlayMode.FLAT)
	overlay.update_overlay(CELLS, TABLE_FEET, 0.0)
	overlay.update_objectives(OBJECTIVES)


## World Y of the LOWEST point of every tile, ring and token: {"tile": [..], "ring": [..], "token": [..]}.
func _bottoms(overlay: Node) -> Dictionary:
	var out := {"tile": [], "ring": [], "token": []}
	for m: Node3D in overlay.overlay_meshes:
		out["tile"].append(m.global_position.y)
	for m: Node3D in overlay.objective_ring_meshes:
		out["ring"].append(m.global_position.y - Overlay.SEIZE_RING_HEIGHT / 2.0)
	for m: Node3D in overlay.objective_meshes:
		out["token"].append(m.global_position.y - TOKEN_HALF_M)
	return out


## World Y of the highest level-0 ground skin box of the board.
func _skin_top(board: BoardgenGreybox, layout: Dictionary) -> float:
	var top := -INF
	for box: Dictionary in BoardgenGreybox.plan(layout):
		var hi: Vector3 = box["hi"]
		if hi.y <= BoardgenGreybox.SKIN_IN + 0.0001:
			top = maxf(top, board.global_position.y + hi.y * BoardgenGreybox.INCHES_TO_METERS)
	return top


func _assert_on_the_board(theme: String, drawn_first: bool) -> void:
	var table := _table()
	var overlay: Node = table.get_node("TerrainOverlay")
	var bare := {}
	if drawn_first:
		_draw(overlay)
		bare = _bottoms(overlay)
	var layout := _layout(theme)
	var board := BoardgenGreybox.attach(table, layout)
	if not drawn_first:
		_draw(overlay)
	var skin := _skin_top(board, layout)
	var on_board := _bottoms(overlay)
	for kind: String in on_board:
		assert_int((on_board[kind] as Array).size()).override_failure_message("%s: no %s drawn" % [theme, kind]).is_greater(0)
		for y: float in on_board[kind]:
			assert_float(y).override_failure_message("%s: a %s at %.5f m lies under the board's ground skin at %.5f m" % [theme, kind, y, skin]) \
				.is_greater(skin)
	table.remove_child(board)
	board.free()
	if drawn_first:   # the board left: every layer back where it was on the bare table
		assert_dict(_bottoms(overlay)).is_equal(bare)


func test_on_a_town_board_tiles_rings_and_tokens_lie_over_its_ground() -> void:
	_assert_on_the_board(BoardgenTheme.RUIN_TOWN, false)


func test_layers_drawn_before_the_board_arrives_move_up_onto_it_and_back_down_when_it_leaves() -> void:
	_assert_on_the_board(BoardgenTheme.RUIN_TOWN, true)


func test_on_a_tiefwerk_board_tiles_rings_and_tokens_lie_over_its_ground() -> void:
	_assert_on_the_board(BoardgenTheme.DEEPWORKS, false)


func test_a_bare_table_keeps_the_old_heights() -> void:
	var overlay: Node = _table().get_node("TerrainOverlay")
	_draw(overlay)
	var got := _bottoms(overlay)
	for y: float in got["tile"]:
		assert_float(y).is_equal_approx(Overlay.TERRAIN_TILE_WORLD_Y, 0.00001)
	for y: float in got["ring"]:
		assert_float(y).is_equal_approx(Overlay.SEIZE_RING_WORLD_Y, 0.00001)
	for y: float in got["token"]:
		assert_float(y).is_equal_approx(Overlay.OBJECTIVE_WORLD_Y + Overlay.SEIZE_RING_HEIGHT, 0.00001)
