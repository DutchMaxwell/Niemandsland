extends GdUnitTestSuite
## On a generated board (town, Tiefwerk) a deployment zone is a glowing rim along its outline plus a faint tint (alpha <= 0.12),
## so the cobbles stay readable; a bare biome table keeps its 0.3 fill and no rim (maintainer decision 03.12.).

const FIXTURE := "res://test/fixtures/boardgen/layout_42.txt"
const Overlay := preload("res://scripts/terrain_overlay.gd")
const TABLE_FEET := Vector2(6.0, 4.0)
const MAX_BOARD_ALPHA := 0.12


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


func _board(table: Node3D, theme: String) -> BoardgenGreybox:
	var layout: Dictionary = str_to_var(FileAccess.get_file_as_string(FIXTURE))
	layout["theme"] = theme
	return BoardgenGreybox.attach(table, layout)


func _alpha(zone: MeshInstance3D) -> float:
	return (zone.material_override as StandardMaterial3D).albedo_color.a


func _rim(zone: MeshInstance3D) -> MeshInstance3D:
	return zone.get_node_or_null("Rim") as MeshInstance3D


func _assert_board_look(overlay: Node, what: String) -> void:
	assert_int(overlay.deployment_zone_meshes.size()).override_failure_message("%s: no zones drawn" % what).is_greater(0)
	for zone: MeshInstance3D in overlay.deployment_zone_meshes:
		assert_float(_alpha(zone)).override_failure_message("%s: the zone fill is %.2f opaque" % [what, _alpha(zone)]).is_less_equal(MAX_BOARD_ALPHA)
		var rim := _rim(zone)
		assert_object(rim).override_failure_message("%s: the zone has no rim line" % what).is_not_null()
		if rim == null:
			continue
		assert_int(rim.mesh.get_faces().size()).is_greater(0)
		assert_float((rim.material_override as StandardMaterial3D).albedo_color.a).is_equal(1.0)


func _assert_bare_look(overlay: Node) -> void:
	assert_int(overlay.deployment_zone_meshes.size()).is_greater(0)
	for zone: MeshInstance3D in overlay.deployment_zone_meshes:
		assert_float(_alpha(zone)).is_equal_approx(0.3, 0.001)
		assert_object(_rim(zone)).is_null()


func test_front_line_zones_on_a_town_board_are_a_rim_and_a_faint_tint() -> void:
	var table := _table()
	var overlay: Node = table.get_node("TerrainOverlay")
	_board(table, BoardgenTheme.RUIN_TOWN)
	overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	_assert_board_look(overlay, "town front line")


func test_style_and_custom_zones_on_a_tiefwerk_board_get_the_rim_too() -> void:
	var table := _table()
	var overlay: Node = table.get_node("TerrainOverlay")
	_board(table, BoardgenTheme.DEEPWORKS)
	overlay.set_style_zones(DeploymentCatalog.get_style("centre_disc_12"))
	_assert_board_look(overlay, "tiefwerk disc style")
	overlay.custom_zone_player1 = [Vector3(-0.3, 0, -0.5), Vector3(0.3, 0, -0.5), Vector3(0.0, 0, -0.2)] as Array[Vector3]
	overlay.set_deployment_zones(Overlay.DeploymentType.CUSTOM)
	_assert_board_look(overlay, "tiefwerk custom")


func test_zones_drawn_before_the_board_switch_to_the_rim_and_back_when_it_leaves() -> void:
	var table := _table()
	var overlay: Node = table.get_node("TerrainOverlay")
	overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	_assert_bare_look(overlay)
	var board := _board(table, BoardgenTheme.RUIN_TOWN)
	_assert_board_look(overlay, "town, zones first")
	table.remove_child(board)
	board.free()
	_assert_bare_look(overlay)


func test_a_bare_biome_table_keeps_the_fill_and_no_rim() -> void:
	var overlay: Node = _table().get_node("TerrainOverlay")
	overlay.set_deployment_zones(Overlay.DeploymentType.FRONT_LINE)
	_assert_bare_look(overlay)
