extends GdUnitTestSuite
## A ruin wall a few cm from the table edge got its moss decals (foot + face) like any other wall, and their
## projection boxes reached past the board edge into the table frame: a decal paints every surface inside its box,
## so the frame's outer face showed a smeared moss patch and vertical green streaks from a low camera.
## Every wall moss decal must stay inside the board; walls away from the edge keep theirs.
const Reference := preload("res://scripts/visual/grassland_reference.gd")
const TABLE_FEET := Vector2(6, 4)


class FakeTable extends Node3D:
	var table_size := TABLE_FEET


class FakeOverlay extends Node3D:
	var segments: Array = []

	func get_wall_segments_world() -> Array:
		return segments


class Host extends Node3D:
	var object_manager := Node3D.new()
	var terrain_overlay := FakeOverlay.new()


func _decal_box(decal: Decal) -> AABB:
	return decal.transform * AABB(-decal.size * 0.5, decal.size)


func test_wall_moss_decals_never_reach_past_the_board_edge() -> void:
	var main: Host = auto_free(Host.new())
	var table := FakeTable.new()
	table.name = "Table"
	main.add_child(table)
	main.add_child(main.object_manager)
	main.add_child(main.terrain_overlay)
	var half: Vector2 = TABLE_FEET * 0.3048 * 0.5
	# Walls 3.5 cm inside the south edge and on the east edge (both directions, as the reported board had them),
	# and one in the middle of the table.
	main.terrain_overlay.segments = [
		[Vector2(-0.30, half.y - 0.035), Vector2(0.0, half.y - 0.035)],
		[Vector2(half.x, 0.3), Vector2(half.x, 0.5)],
		[Vector2(half.x, -0.3), Vector2(half.x, -0.5)],
		[Vector2(-0.30, 0.0), Vector2(0.0, 0.0)],
	]
	var reference: Node3D = auto_free(Reference.new())
	reference.set("_main", main)
	reference.call("_dress_decals")
	var decals: Array[Decal] = []
	for child in reference.get_children():
		if child is Decal:
			decals.append(child)
	assert_int(decals.size()).is_greater(0)
	var interior := 0
	for decal in decals:
		var box := _decal_box(decal)
		assert_float(box.end.z).override_failure_message("moss decal reaches past the south edge: %s" % box).is_less_equal(half.y)
		assert_float(box.position.z).is_greater_equal(-half.y)
		assert_float(box.end.x).is_less_equal(half.x)
		assert_float(box.position.x).is_greater_equal(-half.x)
		if absf(decal.position.z) < 0.1 and absf(decal.position.x) < 0.5:
			interior += 1
	# The middle wall keeps its foot and face moss (2 decals per wall sample, 2 samples on a 30 cm wall).
	assert_int(interior).is_equal(4)
	reference.set("_main", null)


## The foot moss decal projects straight down through a 1.8 cm box, so a container or another terrain piece standing
## beside the wall got vertical green streaks on its face. Its normal fade must leave vertical faces (90 deg) unpainted
## while the near-flat ground keeps the moss.
func test_foot_moss_decals_skip_vertical_faces() -> void:
	var main: Host = auto_free(Host.new())
	var table := FakeTable.new()
	table.name = "Table"
	main.add_child(table)
	main.add_child(main.object_manager)
	main.add_child(main.terrain_overlay)
	main.terrain_overlay.segments = [[Vector2(-0.30, 0.0), Vector2(0.0, 0.0)]]
	var reference: Node3D = auto_free(Reference.new())
	reference.set("_main", main)
	reference.call("_dress_decals")
	var feet := 0
	for child in reference.get_children():
		if child is Decal and is_equal_approx((child as Decal).size.y, 0.018):
			feet += 1
			# A container face beside the wall (here 3 cm off it) lies inside the foot decal's box ...
			var box := _decal_box(child)
			assert_bool(box.intersects(AABB(Vector3(-0.2, 0.0, 0.03), Vector3(0.1, 0.05, 0.001)))).is_true()
			# ... so the fade decides: Godot scales by smoothstep(normal_fade, 1, dot(n, up) * 0.5 + 0.5); a vertical face is 0.5.
			assert_float((child as Decal).normal_fade).override_failure_message("foot moss paints vertical faces").is_greater_equal(0.5)
	assert_int(feet).is_equal(2)
	reference.set("_main", null)
