extends GdUnitTestSuite
## Display-only facing helpers and the measure tool's labels on a rotated tray.

const Arc := RegimentFacingVisualizer.ArcQuadrant
const HALF := PI / 2.0  # 90° half-angle -> the forward 180° half-plane (the "front")


# ===== forward half-plane (90° half-angle) =====


func test_point_directly_ahead_is_front() -> void:
	# Facing +Z, point straight ahead.
	var inside := RegimentFacingVisualizer.front_arc_contains(
		Vector2(0, 1), Vector2.ZERO, Vector2(0, 5), HALF)
	assert_bool(inside).is_true()


func test_point_directly_behind_is_not_front() -> void:
	var inside := RegimentFacingVisualizer.front_arc_contains(
		Vector2(0, 1), Vector2.ZERO, Vector2(0, -5), HALF)
	assert_bool(inside).is_false()


func test_point_dead_abeam_is_on_the_boundary_and_counts_as_front() -> void:
	# Exactly 90° off facing: cos = 0 >= cos(90°) = 0, so the boundary is inclusive.
	var inside := RegimentFacingVisualizer.front_arc_contains(
		Vector2(0, 1), Vector2.ZERO, Vector2(5, 0), HALF)
	assert_bool(inside).is_true()


func test_point_just_behind_the_beam_is_flank_rear() -> void:
	var inside := RegimentFacingVisualizer.front_arc_contains(
		Vector2(0, 1), Vector2.ZERO, Vector2(5, -0.1), HALF)
	assert_bool(inside).is_false()


# ===== apex offset + arbitrary facing =====


func test_uses_the_apex_not_the_origin() -> void:
	# Apex at (10, 10) facing +X; a point further along +X is in front...
	assert_bool(RegimentFacingVisualizer.front_arc_contains(
		Vector2(1, 0), Vector2(10, 10), Vector2(15, 10), HALF)).is_true()
	# ...and a point back toward -X from the apex is behind.
	assert_bool(RegimentFacingVisualizer.front_arc_contains(
		Vector2(1, 0), Vector2(10, 10), Vector2(5, 10), HALF)).is_false()


func test_diagonal_facing_classifies_by_angle() -> void:
	var facing := Vector2(1, 1)  # 45° between +X and +Z
	# A point along the facing diagonal is front.
	assert_bool(RegimentFacingVisualizer.front_arc_contains(
		facing, Vector2.ZERO, Vector2(3, 3), HALF)).is_true()
	# A point along the opposite diagonal is rear.
	assert_bool(RegimentFacingVisualizer.front_arc_contains(
		facing, Vector2.ZERO, Vector2(-3, -3), HALF)).is_false()


# ===== degenerate inputs =====


func test_point_at_apex_counts_as_front() -> void:
	assert_bool(RegimentFacingVisualizer.front_arc_contains(
		Vector2(0, 1), Vector2(2, 2), Vector2(2, 2), HALF)).is_true()


func test_zero_facing_is_never_front() -> void:
	assert_bool(RegimentFacingVisualizer.front_arc_contains(
		Vector2.ZERO, Vector2.ZERO, Vector2(0, 5), HALF)).is_false()


# ===== narrower arc =====


func test_narrow_arc_excludes_wide_angles() -> void:
	var quarter := PI / 4.0  # 45° half-angle -> 90° total front cone
	# 60° off facing is outside a 45° half-angle cone...
	var p := Vector2(sin(deg_to_rad(60.0)), cos(deg_to_rad(60.0))) * 5.0
	assert_bool(RegimentFacingVisualizer.front_arc_contains(
		Vector2(0, 1), Vector2.ZERO, p, quarter)).is_false()
	# ...but 30° off is inside it.
	var q := Vector2(sin(deg_to_rad(30.0)), cos(deg_to_rad(30.0))) * 5.0
	assert_bool(RegimentFacingVisualizer.front_arc_contains(
		Vector2(0, 1), Vector2.ZERO, q, quarter)).is_true()


# ===== classify_arc (AoF:R v3.6.1 p.5, Unit Facing) =====


func _block(ranks: int) -> RegimentTray:
	var tray: RegimentTray = auto_free(RegimentTray.new())
	add_child(tray)
	var models := []
	var bases := []
	for i in 5 * ranks:
		var model := Node3D.new()
		add_child(model)
		models.append(model)
		bases.append(Vector2(0.025, 0.025))
	tray.form(models, bases, 5)
	tray.position = Vector3(0.3, 0.0, -0.2)
	tray.rotation.y = deg_to_rad(70.0)
	return tray


func test_front_corner_rays_belong_to_front_on_both_sides() -> void:
	var tray := _block(2)
	# 50 mm beyond each corner of a 125 x 50 mm block.
	for side: float in [-1.0, 1.0]:
		var flank := Arc.FLANK_LEFT if side > 0 else Arc.FLANK_RIGHT
		var ray := Vector3(side * 0.1125, 0.0, 0.075)
		assert_int(tray.classify_arc(tray.to_global(ray))).is_equal(Arc.FRONT)
		assert_int(tray.classify_arc(tray.to_global(ray + Vector3.FORWARD * 0.0001))).is_equal(flank)


func test_rear_corner_rays_belong_to_flanks_until_strictly_behind() -> void:
	var tray := _block(4)
	# The deeper block moves each rear corner back another 25 mm.
	for side: float in [-1.0, 1.0]:
		var flank := Arc.FLANK_LEFT if side > 0 else Arc.FLANK_RIGHT
		var ray := Vector3(side * 0.1125, 0.0, -0.100)
		assert_int(tray.classify_arc(tray.to_global(ray))).is_equal(flank)
		assert_int(tray.classify_arc(tray.to_global(ray + Vector3.FORWARD * 0.0001))).is_equal(Arc.REAR)


func test_last_rank_keeps_the_starting_width_as_depth_shrinks() -> void:
	var tray := _block(2)
	var target := tray.to_global(Vector3(0.1125, 0.0, 0.07))
	assert_int(tray.classify_arc(target)).is_equal(Arc.FLANK_LEFT)
	var survivors := tray.get_children().filter(func(n): return n.has_meta(RegimentTray.MEMBER_META)).slice(0, 3)
	var base := Vector2(0.025, 0.025)
	tray.reform(survivors, [base, base, base])
	assert_int(tray.classify_arc(target)).is_equal(Arc.FRONT)


func test_classify_arc_ahead_is_front() -> void:
	# Facing +Z, point straight ahead.
	var q := RegimentFacingVisualizer.classify_arc(Vector2(0, 1), Vector2.ZERO, Vector2(0, 5))
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.FRONT)


func test_classify_arc_behind_is_rear() -> void:
	var q := RegimentFacingVisualizer.classify_arc(Vector2(0, 1), Vector2.ZERO, Vector2(0, -5))
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.REAR)


func test_classify_arc_minus_x_is_the_right_flank_when_facing_plus_z() -> void:
	# Facing +Z in Godot (+Y up), the unit's own right hand (facing x up) is -X.
	var q := RegimentFacingVisualizer.classify_arc(Vector2(0, 1), Vector2.ZERO, Vector2(-5, 0))
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.FLANK_RIGHT)


func test_classify_arc_plus_x_is_the_left_flank_when_facing_plus_z() -> void:
	# Facing +Z in Godot (+Y up), the unit's own left hand is +X.
	var q := RegimentFacingVisualizer.classify_arc(Vector2(0, 1), Vector2.ZERO, Vector2(5, 0))
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.FLANK_LEFT)


func test_classify_arc_30_deg_off_is_still_front() -> void:
	# 30° off facing is within the 45° half-angle front cone.
	var p := Vector2(sin(deg_to_rad(30.0)), cos(deg_to_rad(30.0))) * 5.0
	var q := RegimentFacingVisualizer.classify_arc(Vector2(0, 1), Vector2.ZERO, p)
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.FRONT)


func test_classify_arc_positive_60_deg_off_is_left_flank() -> void:
	# +60° from +Z toward +X (the unit's own left) is past the 45° boundary -> left flank.
	var p := Vector2(sin(deg_to_rad(60.0)), cos(deg_to_rad(60.0))) * 5.0
	var q := RegimentFacingVisualizer.classify_arc(Vector2(0, 1), Vector2.ZERO, p)
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.FLANK_LEFT)


func test_classify_arc_negative_60_deg_off_is_right_flank() -> void:
	# -60° from +Z toward -X (the unit's own right) is past the 45° boundary -> right flank.
	var p := Vector2(sin(deg_to_rad(-60.0)), cos(deg_to_rad(-60.0))) * 5.0
	var q := RegimentFacingVisualizer.classify_arc(Vector2(0, 1), Vector2.ZERO, p)
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.FLANK_RIGHT)


func test_classify_arc_plus_x_facing_puts_plus_z_on_right_flank() -> void:
	# Facing +X; +X is front, and +Z is the unit's own right hand (+X x +Y = +Z).
	var front := RegimentFacingVisualizer.classify_arc(Vector2(1, 0), Vector2.ZERO, Vector2(5, 0))
	assert_int(front).is_equal(RegimentFacingVisualizer.ArcQuadrant.FRONT)
	var right := RegimentFacingVisualizer.classify_arc(Vector2(1, 0), Vector2.ZERO, Vector2(0, 5))
	assert_int(right).is_equal(RegimentFacingVisualizer.ArcQuadrant.FLANK_RIGHT)


func test_a_point_on_the_trays_right_hand_reads_right_flank() -> void:
	var tray: RegimentTray = auto_free(RegimentTray.new())
	add_child(tray)
	tray.rotation.y = deg_to_rad(70.0)
	var right := tray.facing_dir().cross(Vector3.UP).normalized()
	assert_int(tray.classify_arc(tray.global_position + right * 0.3)) \
		.is_equal(RegimentFacingVisualizer.ArcQuadrant.FLANK_RIGHT)
	assert_int(tray.classify_arc(tray.global_position - right * 0.3)) \
		.is_equal(RegimentFacingVisualizer.ArcQuadrant.FLANK_LEFT)


func test_classify_arc_at_apex_is_front() -> void:
	var q := RegimentFacingVisualizer.classify_arc(Vector2(0, 1), Vector2(2, 2), Vector2(2, 2))
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.FRONT)


func test_classify_arc_zero_facing_is_front() -> void:
	# Degenerate facing falls back to FRONT (no crash).
	var q := RegimentFacingVisualizer.classify_arc(Vector2.ZERO, Vector2.ZERO, Vector2(0, 5))
	assert_int(q).is_equal(RegimentFacingVisualizer.ArcQuadrant.FRONT)


func test_quadrant_labels_are_human_readable() -> void:
	assert_str(RegimentFacingVisualizer.quadrant_label(RegimentFacingVisualizer.ArcQuadrant.FRONT)).is_equal("Front")
	assert_str(RegimentFacingVisualizer.quadrant_label(RegimentFacingVisualizer.ArcQuadrant.FLANK_RIGHT)).is_equal("Right Flank")
	assert_str(RegimentFacingVisualizer.quadrant_label(RegimentFacingVisualizer.ArcQuadrant.FLANK_LEFT)).is_equal("Left Flank")
	assert_str(RegimentFacingVisualizer.quadrant_label(RegimentFacingVisualizer.ArcQuadrant.REAR)).is_equal("Rear")
