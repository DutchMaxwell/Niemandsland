extends GdUnitTestSuite
## Unit tests for Geom2D (pure 2D segment, wall-clearance and polyline helpers moved verbatim from the
## retired GDScript movement planner, one-core-move MV-14).


func test_segments_cross_basic_cases() -> void:
	assert_bool(Geom2D.segments_cross(Vector2(0, 0), Vector2(4, 4), Vector2(0, 4), Vector2(4, 0))).is_true()
	assert_bool(Geom2D.segments_cross(Vector2(0, 0), Vector2(4, 0), Vector2(0, 2), Vector2(4, 2))).is_false()
	assert_bool(Geom2D.segments_cross(Vector2(0, 0), Vector2(4, 0), Vector2(2, 0), Vector2(2, 3))).is_true()
	assert_bool(Geom2D.segments_cross(Vector2(0, 0), Vector2(4, 0), Vector2(2, 0), Vector2(6, 0))).is_true()
	assert_bool(Geom2D.segments_cross(Vector2(0, 0), Vector2(4, 0), Vector2(5, 0), Vector2(9, 0))).is_false()


func test_path_crosses_wall_through_gap_and_corner() -> void:
	var walls := [[Vector2(10, 20), Vector2(14, 20)], [Vector2(18, 20), Vector2(22, 20)]]
	assert_bool(Geom2D.path_crosses_wall(Vector2(16, 15), Vector2(16, 25), walls)).is_false()
	assert_bool(Geom2D.path_crosses_wall(Vector2(12, 15), Vector2(12, 25), walls)).is_true()
	assert_bool(Geom2D.path_crosses_wall(Vector2(14, 15), Vector2(14, 25), walls)).is_true()
	assert_bool(Geom2D.path_crosses_wall(Vector2(0, 0), Vector2(48, 48), [])).is_false()


func test_point_and_segment_distances() -> void:
	assert_float(Geom2D.point_seg_distance(Vector2(2, 3), Vector2(0, 0), Vector2(4, 0))).is_equal_approx(3.0, 1e-6)
	assert_float(Geom2D.point_seg_distance(Vector2(6, 0), Vector2(0, 0), Vector2(4, 0))).is_equal_approx(2.0, 1e-6)
	assert_float(Geom2D.seg_seg_distance(Vector2(0, 0), Vector2(4, 4), Vector2(0, 4), Vector2(4, 0))).is_equal_approx(0.0, 1e-6)
	assert_float(Geom2D.seg_seg_distance(Vector2(0, 0), Vector2(4, 0), Vector2(0, 2), Vector2(4, 2))).is_equal_approx(2.0, 1e-6)


func test_wall_blocks_enforces_clearance_and_allows_escape() -> void:
	var wa := Vector2(0, 5)
	var wb := Vector2(10, 5)
	assert_bool(Geom2D.wall_blocks(Vector2(5, 2), Vector2(5, 4.5), wa, wb, 1.0)).is_true()
	assert_bool(Geom2D.wall_blocks(Vector2(5, 2), Vector2(5, 3.5), wa, wb, 1.0)).is_false()
	assert_bool(Geom2D.wall_blocks(Vector2(5, 4.5), Vector2(5, 3.0), wa, wb, 1.0)).is_false()
	assert_bool(Geom2D.wall_blocks(Vector2(5, 4.5), Vector2(5, 4.8), wa, wb, 1.0)).is_true()


func test_polyline_length_supports_vec2_and_vec3() -> void:
	assert_float(Geom2D.polyline_length([Vector2(0, 0), Vector2(3, 0), Vector2(3, 4)])).is_equal_approx(7.0, 1e-6)
	assert_float(Geom2D.polyline_length([Vector3(0, 0, 0), Vector3(3, 0, 0), Vector3(3, 0, 4)])).is_equal_approx(7.0, 1e-6)
	assert_float(Geom2D.polyline_length([Vector2(1, 1)])).is_equal_approx(0.0, 1e-6)
