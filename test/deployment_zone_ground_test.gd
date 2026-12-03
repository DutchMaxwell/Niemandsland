extends GdUnitTestSuite
## The deployment zones lie ON the ground, whatever ground the table carries. A generated board (ruin town, Tiefwerk) lays a 1 mm
## level-0 skin over the table (BoardgenGreybox.SKIN_IN); the zones sat at a fixed 0.6 mm over the bare table plane, under that skin,
## so on a town table they only showed as glowing slits along the house walls (03.12.). The board tells the table its skin top
## (Table.set_ground_lift) and the overlay draws the zones over it; a bare table keeps its 0.6 mm (issue #71: under the base bodies).

const FIXTURE := "res://test/fixtures/boardgen/layout_42.txt"
const Overlay := preload("res://scripts/terrain_overlay.gd")
const TABLE_FEET := Vector2(6.0, 4.0)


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
	if not theme.is_empty():
		layout["theme"] = theme
	return layout


## World Y of every deployment-zone vertex.
func _zone_ys(overlay: Node) -> Array[float]:
	var out: Array[float] = []
	for mesh: MeshInstance3D in overlay.deployment_zone_meshes:
		var faces := mesh.mesh.get_faces()
		for v in faces:
			out.append((mesh.global_transform * v).y)
	return out


## World Y of the highest level-0 ground skin box of the board (street, yard, garden, rubble ...: every box no taller than the skin).
func _skin_top(board: BoardgenGreybox, layout: Dictionary) -> float:
	var top := -INF
	for box: Dictionary in BoardgenGreybox.plan(layout):
		var hi: Vector3 = box["hi"]
		if hi.y <= BoardgenGreybox.SKIN_IN + 0.0001:
			top = maxf(top, board.global_position.y + hi.y * BoardgenGreybox.INCHES_TO_METERS)
	return top


func _assert_zones_over_the_skin(theme: String, zones_first: bool) -> void:
	var table := _table()
	var overlay: Node = table.get_node("TerrainOverlay")
	var layout := _layout(theme)
	if zones_first:
		overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	var board := BoardgenGreybox.attach(table, layout)
	if not zones_first:
		overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	var skin := _skin_top(board, layout)
	assert_float(skin).is_greater(0.0)
	var ys := _zone_ys(overlay)
	assert_bool(ys.is_empty()).is_false()
	for y in ys:
		assert_float(y).override_failure_message("%s: a zone vertex at %.5f m lies under the board's ground skin at %.5f m" % [theme, y, skin]) \
			.is_greater(skin)
	table.remove_child(board)
	board.free()
	for y in _zone_ys(overlay):   # the board left: back on the bare table
		assert_float(y).is_equal_approx(Overlay.DEPLOYMENT_ZONE_WORLD_Y, 0.00001)


func test_on_a_town_board_the_zones_lie_over_its_ground() -> void:
	_assert_zones_over_the_skin(BoardgenTheme.RUIN_TOWN, false)


func test_zones_drawn_before_the_board_arrives_move_up_onto_it() -> void:
	_assert_zones_over_the_skin(BoardgenTheme.RUIN_TOWN, true)


func test_on_a_tiefwerk_board_the_zones_lie_over_its_ground() -> void:
	_assert_zones_over_the_skin(BoardgenTheme.DEEPWORKS, false)


func test_custom_polygon_zones_lie_over_the_board_too() -> void:
	var table := _table()
	var overlay: Node = table.get_node("TerrainOverlay")
	var layout := _layout(BoardgenTheme.RUIN_TOWN)
	var board := BoardgenGreybox.attach(table, layout)
	overlay.custom_zone_player1 = [Vector3(-0.3, 0, -0.5), Vector3(0.3, 0, -0.5), Vector3(0.0, 0, -0.2)] as Array[Vector3]
	overlay.set_deployment_zones(Overlay.DeploymentType.CUSTOM)
	var skin := _skin_top(board, layout)
	for y in _zone_ys(overlay):
		assert_float(y).is_greater(skin)


func test_a_bare_table_keeps_the_zones_at_their_height_under_the_bases() -> void:
	var table := _table()
	var overlay: Node = table.get_node("TerrainOverlay")
	overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	var ys := _zone_ys(overlay)
	assert_bool(ys.is_empty()).is_false()
	for y in ys:
		assert_float(y).is_equal_approx(Overlay.DEPLOYMENT_ZONE_WORLD_Y, 0.00001)
