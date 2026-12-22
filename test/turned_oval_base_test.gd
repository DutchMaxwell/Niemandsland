extends GdUnitTestSuite
## An oval base that stands at an angle is measured and drawn the way it stands, from PENDING_EPOCH_TURNED_OVAL_BASE (240):
## the table's checker against Godot's own basis, and the table against the rules core on both sides of the epoch. Below it
## both take the opposite turn, as every older game did. GF/AoF Advanced Rulebook v3.6.0 p.5, Measuring Distances: distances run
## from the closest point of the bases.

const TerrainOverlayScript := preload("res://scripts/terrain_overlay.gd")
const NEW_EPOCH := 240
const SHORT_M := 0.035
const LONG_M := 0.0525
const ANGLES := [30.0, 45.0, -60.0, 120.0]

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0


## A unit of one 70 x 105 mm base standing at `deg` in `at` (world x, z).
func _oval_unit(at: Vector2, deg: float) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "Oval %s" % at
	u.unit_properties = {"player_id": 1, "name": "Oval", "base_is_oval": true, "base_width_mm": 70, "base_depth_mm": 105,
		"base_size_round": 105, "special_rules": []}
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	m.node = auto_free(Node3D.new())
	add_child(m.node)
	m.node.global_position = Vector3(at.x, 0.0, at.y)
	m.node.rotation.y = deg_to_rad(deg)
	u.models.append(m)
	return u


func _shape(u: GameUnit) -> SeparationChecker.BaseShape:
	return SeparationChecker.shape_for_model(u.models[0])


## The world direction (x, z) the base's long end points to: Godot's own answer.
func _long_end(u: GameUnit) -> Vector2:
	var tip: Vector3 = (u.models[0] as ModelInstance).node.global_basis * Vector3(0, 0, 1)
	return Vector2(tip.x, tip.z)


func test_the_checker_turns_an_oval_as_its_model_stands() -> void:
	for deg: float in ANGLES:
		var u := _oval_unit(Vector2.ZERO, deg)
		var dir := _long_end(u)
		AiActRecorder.rules_epoch = NEW_EPOCH
		assert_float(SeparationChecker._support_extent(_shape(u), dir)).override_failure_message("%s along" % deg).is_equal_approx(LONG_M, 1e-5)
		assert_float(SeparationChecker._support_extent(_shape(u), dir.orthogonal())).is_equal_approx(SHORT_M, 1e-5)
		AiActRecorder.rules_epoch = NEW_EPOCH - 1
		assert_float(SeparationChecker._support_extent(_shape(u), dir)).override_failure_message("%s below" % deg).is_less(LONG_M - 0.004)


## Both drawings follow the long end: the 1" zone, and the Scout and Ambush no-go rim 9" outside the base.
func test_the_drawn_zone_and_the_no_go_rim_reach_the_long_end() -> void:
	const RIM_M := 9.0 * 0.0254
	for epoch: int in [NEW_EPOCH, NEW_EPOCH - 1]:
		AiActRecorder.rules_epoch = epoch
		var u := _oval_unit(Vector2.ZERO, 45.0)
		var far := func(poly: PackedVector2Array) -> float:
			return Array(poly).map(func(p: Vector2) -> float: return p.dot(_long_end(u))).max()
		var reach := LONG_M if epoch == NEW_EPOCH else SHORT_M
		assert_float(far.call(SeparationZone.polygon_for_shape(_shape(u), 180))).override_failure_message("zone %d" % epoch).is_equal_approx(reach, 1e-4)
		assert_float(far.call(TerrainOverlayScript.exclusion_contour_for_shape(_shape(u), RIM_M, 360))).override_failure_message(
			"rim %d" % epoch).is_equal_approx(reach + RIM_M, 1e-4)


## A regiment's tray is a turned rectangle and takes the same turn: its zone's corners, its no-go rim, its reach
## and its gap to a round base and to other trays stand where Godot draws the tray.
func test_a_turned_tray_is_measured_and_drawn_where_it_stands() -> void:
	const HALF := Vector2(0.0625, 0.025)
	const GAP_M := 0.03
	const RIM_M := 9.0 * 0.0254
	for deg: float in ANGLES:
		var basis := Basis(Vector3.UP, deg_to_rad(deg))
		var at := func(x: float, z: float) -> Vector2:
			var p := basis * Vector3(x, 0.0, z)
			return Vector2(p.x, p.z)
		var tray := func(center: Vector2) -> SeparationChecker.BaseShape:
			return SeparationChecker.BaseShape.make_rect(center, deg_to_rad(deg), HALF.x, HALF.y)
		var one: SeparationChecker.BaseShape = tray.call(Vector2.ZERO)
		var beside: SeparationChecker.BaseShape = tray.call(at.call(2.0 * HALF.x + GAP_M, 0.0))
		# a corner of a tray turned 45 degrees further, 10 mm off this tray's short side: only this tray's own axis parts the two
		var corner := SeparationChecker.BaseShape.make_rect(at.call(HALF.x + 0.01 + (HALF.x + HALF.y) * sqrt(0.5), -HALF.y),
			deg_to_rad(deg + 45.0), HALF.x, HALF.y)
		var disc := SeparationChecker.BaseShape.make_round(at.call(HALF.x + GAP_M + SHORT_M, 0.0), SHORT_M)
		var along: Vector2 = at.call(1.0, 0.0)
		for epoch: int in [NEW_EPOCH, NEW_EPOCH - 1]:
			AiActRecorder.rules_epoch = epoch
			var off := 0.0
			for p: Vector2 in SeparationZone.polygon_for_shape(one):
				var corners := [at.call(HALF.x, HALF.y), at.call(-HALF.x, HALF.y), at.call(-HALF.x, -HALF.y), at.call(HALF.x, -HALF.y)]
				off = maxf(off, corners.map(func(c: Vector2) -> float: return c.distance_to(p)).min())
			var rim: float = Array(TerrainOverlayScript.exclusion_contour_for_shape(one, RIM_M, 360)).map(func(p: Vector2) -> float: return p.dot(along)).max()
			var stands := {
				"zone": off < 1e-5,
				"rim": absf(rim - HALF.x - RIM_M) < 1e-4,
				"reach": absf(SeparationChecker._support_extent(one, along) - HALF.x) < 1e-5,
				"round": absf(SeparationChecker.edge_distance(one, disc) * 0.0254 - GAP_M) < 1e-5,
				"tray": absf(SeparationChecker.edge_distance(one, beside) * 0.0254 - GAP_M) < 1e-5,
				"corner": absf(SeparationChecker.edge_distance(one, corner) * 0.0254 - 0.01) < 1e-5,
				"corner first": absf(SeparationChecker.edge_distance(corner, one) * 0.0254 - 0.01) < 1e-5,
			}
			for reader: String in stands:
				assert_bool(stands[reader]).override_failure_message("%s at %s degrees, epoch %d" % [reader, deg, epoch]).is_equal(epoch == NEW_EPOCH)


## The core's doors and the table's checker give the same gap for two ovals at an angle, on both sides of the epoch, and the
## epoch changes it: 2.06" as the two stand, 3.34" at the opposite turns.
func test_the_table_and_the_core_agree_on_both_sides_of_the_epoch() -> void:
	var a := _oval_unit(Vector2.ZERO, 45.0)
	var b := _oval_unit(Vector2(0.10, 0.12), 30.0)
	var seen := []
	for epoch: int in [NEW_EPOCH, NEW_EPOCH - 1]:
		AiActRecorder.rules_epoch = epoch
		var table := SeparationChecker.edge_distance(_shape(a), _shape(b))
		assert_float(float(CoreActivation.melee_gap(a, b, false)["gap_in"])).override_failure_message("melee %d" % epoch).is_equal_approx(table, 1e-4)
		assert_float(float(CoreActivation.nearest_pair(a, b)["gap"])).override_failure_message("pair %d" % epoch).is_equal_approx(table, 1e-4)
		seen.append(table)
	assert_float(float(seen[0])).is_equal_approx(2.0629, 1e-3)
	assert_float(float(seen[1])).is_equal_approx(3.3427, 1e-3)


## Coherency reads the same turn: two ovals end to end along their long axes link at 1" from the epoch on; at the opposite
## turn they stood 1.4" too far apart.
func test_coherency_links_two_ovals_by_their_long_ends() -> void:
	var u := _oval_unit(Vector2.ZERO, 45.0)
	var second := _oval_unit(_long_end(u) * (2.0 * LONG_M + 0.9 * 0.0254), 45.0).models[0] as ModelInstance
	second.unit = u
	u.models.append(second)
	AiActRecorder.rules_epoch = NEW_EPOCH
	assert_bool(CoherencyChecker.check_unit_coherency(u).valid).is_true()
	AiActRecorder.rules_epoch = NEW_EPOCH - 1
	assert_bool(CoherencyChecker.check_unit_coherency(u).valid).is_false()
