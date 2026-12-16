extends GdUnitTestSuite
## The desert's sand ribbons (reference_sand_streams.gd) lie 0.7-2.9 mm over the table's ground: on a generated board (the
## table's "scatter_keepout", BoardgenGreybox._scatter_off) they showed through its 1 mm floor. No ribbon is laid over the keepout.

const Streams := preload("res://scripts/visual/reference_sand_streams.gd")
const TABLE_M := Vector2(1.2192, 1.2192)   # a 4 x 4 ft table, metres


class FakeOverlay extends Node3D:
	func get_wall_segments_world() -> Array:
		return []


class FakeMain extends Node:
	var object_manager := Node.new()
	var terrain_overlay := FakeOverlay.new()


func _main(keepout: Rect2) -> FakeMain:
	var main: FakeMain = auto_free(FakeMain.new())
	auto_free(main.object_manager)
	auto_free(main.terrain_overlay)
	var table := Node3D.new()
	table.name = "Table"
	table.set_meta("scatter_keepout", keepout)
	main.add_child(table)
	return main


func _ground() -> ShaderMaterial:
	var ground := ShaderMaterial.new()
	ground.set_shader_parameter("drift_points", PackedVector4Array())
	ground.set_shader_parameter("drift_count", 0)
	return ground


func _vertices(streams: MeshInstance3D) -> PackedVector3Array:
	var mesh := streams.mesh as ArrayMesh
	if mesh == null or mesh.get_surface_count() == 0:
		return PackedVector3Array()
	return mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]


func test_no_sand_ribbon_lies_over_a_generated_boards_ground() -> void:
	var free_table: MeshInstance3D = auto_free(Streams.build(_main(Rect2()), _ground(), TABLE_M))
	assert_int(_vertices(free_table).size()).override_failure_message("no ribbons on a bare desert table").is_greater(0)
	var keepout := Rect2(-0.4, -0.4, 0.8, 0.8)   # a board on the middle of the table
	var on_board := 0
	for v: Vector3 in _vertices(auto_free(Streams.build(_main(keepout), _ground(), TABLE_M))):
		if keepout.has_point(Vector2(v.x, v.z)):
			on_board += 1
	assert_int(on_board).override_failure_message("%d sand ribbon vertices over the board's floor" % on_board).is_equal(0)
