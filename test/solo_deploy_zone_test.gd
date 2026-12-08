extends GdUnitTestSuite
## Missions wave M2b — the deploy machinery accepts an ARBITRARY deployment
## zone as a probe callable (DeploymentCatalog.zone_test): outside the
## polygon counts as blocked ground for the spot search. An invalid callable
## is today's rect-only path — the parity fixture pins byte-identical
## placement; the half-zone fixture pins the constraint actually binding.

const IN2M := 0.0254
## 72" x 12" band on negative z — today's front-line AI zone in world metres.
const ZONE := Rect2(Vector2(-36.0 * IN2M, -24.0 * IN2M), Vector2(72.0 * IN2M, 12.0 * IN2M))


func _unit(pid: int, count: int, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"special_rules": []}
	for _i in range(count):
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = Vector3.ZERO
		m.node = n
		u.models.append(m)
	return u


func _controller(units: Array) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var gu := {}
	for u in units:
		gu[(u as GameUnit).unit_id] = u
	army.game_units = gu
	army.current_round = 1
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)
	return sc


## Deploy a fresh 2-unit AI army inside `shapes` (catalog polygons in table inches, [] = the
## rect) and return every model position.
func _deployed_positions(shapes: Array, tag: String) -> Array:
	var units: Array = [_unit(2, 3, "A_" + tag), _unit(2, 3, "B_" + tag)]
	var sc := _controller(units)
	sc.deploy_army(ZONE, [Vector2(0.0, 0.0)], Callable(), Callable(), 11, Callable(), {}, shapes)
	var out: Array = []
	for u in units:
		for m in (u as GameUnit).models:
			out.append((m as ModelInstance).node.global_position)
	return out


## Parity: a shape that covers the whole zone must reproduce the rect-only path EXACTLY —
## the shape may not perturb a single position when it never binds.
func test_a_shape_that_never_binds_is_byte_identical_to_rect_path() -> void:
	var plain := _deployed_positions([], "plain")
	var probed := _deployed_positions([[[-36, -24], [36, -24], [36, 24], [-36, 24]]], "probed")
	assert_int(probed.size()).is_equal(plain.size())
	for i in range(plain.size()):
		assert_that(probed[i]).is_equal(plain[i])


## The shape BINDS: a zone cut to the x>0 half must keep every deployed
## base out of the left half (the rules core places inside the shape, the repair keeps it there).
func test_a_shape_confines_deployment_to_the_allowed_half() -> void:
	var positions := _deployed_positions([[[0, -24], [36, -24], [36, -12], [0, -12]]], "half")
	assert_int(positions.size()).is_equal(6)
	for p in positions:
		assert_float((p as Vector3).x).is_greater(0.0)


## DeploymentCatalog.zone_test speaks WORLD METRES: a point 18" inside
## player 1's front-line band passes, the mirror point in the enemy band
## fails (the inches conversion happens inside the closure).
func test_catalog_zone_test_probes_world_metres() -> void:
	var probe := DeploymentCatalog.zone_test("front_line", 1)
	assert_bool(probe.call(Vector2(0.0, -18.0 * IN2M))).is_true()
	assert_bool(probe.call(Vector2(0.0, 18.0 * IN2M))).is_false()


## NML-1010 D5: a non-rectangular zone (the Attack & Defend 12" disc) — the AI deploys a whole army
## inside it (zone rect = the disc's bounding square, the probe = the catalog's disc test). Every
## model must stand in the disc: no section strip, cleanup reshift or fallback may leave it.
func test_a_12_inch_disc_zone_holds_every_model_of_a_crowded_army() -> void:
	var disc_rect := Rect2(Vector2(-12.0 * IN2M, -12.0 * IN2M), Vector2(24.0 * IN2M, 24.0 * IN2M))
	var units: Array = []
	for i in range(7):
		units.append(_unit(2, 5, "D%d" % i))
	var sc := _controller(units)
	sc.deploy_army(disc_rect, [Vector2(0.0, 0.0)], Callable(), Callable(), 11, Callable(), {},
		DeploymentCatalog.zone_shapes("centre_disc_12", 2))
	var outside := 0
	var spots := {}
	for u in units:
		for m in (u as GameUnit).models:
			var p: Vector3 = (m as ModelInstance).node.global_position
			spots[Vector2(snappedf(p.x, 0.001), snappedf(p.z, 0.001))] = true
			if Vector2(p.x, p.z).length() > 12.0 * IN2M + 0.001:
				outside += 1
	assert_int(spots.size()).override_failure_message("units were not placed").is_greater(20)
	assert_int(outside).override_failure_message("%d models outside the disc" % outside).is_equal(0)


## The cleanup's own zone checks read the catalog SHAPE through the rules core's zone door, with
## no probe handed in: a formation inside the bounding rect but outside the shape is out of zone,
## and the re-shift walks it back in.
func test_the_cleanup_judges_the_zone_shape_without_a_probe() -> void:
	var units: Array = [_unit(2, 3, "S_a"), _unit(2, 3, "S_b")]
	var sc := _controller(units)
	sc.deploy_begin(ZONE, [Vector2(0.0, 0.0)], Callable(), Callable(), 11, Callable(), {},
		[[[0, -24], [36, -24], [36, -12], [0, -12]]])
	sc.deploy_remaining()
	var unit := units[0] as GameUnit
	var left: Array = []
	for i in range(3):
		left.append(Vector3(-0.50 + 0.04 * i, 0.0, -0.45))
	assert_bool(sc._deploy_cfg_in_zone(unit, unit.models, left)) \
		.override_failure_message("a formation left of the shape counts as inside the zone").is_false()
	var shift: Vector2 = sc._deploy_zone_reshift(unit, unit.models, left)
	assert_float(left[0].x + shift.x) \
		.override_failure_message("the re-shift left the formation outside the shape").is_greater(0.0)


## GF / AoF 3.6 p.6 "fully within": the WHOLE base, not its centre. In the 12" disc (zone rect =
## its bounding square), a formation whose centres stand inside the disc but whose first base sticks
## 2 mm over the rim is out of zone, and the re-shift brings every base in.
func test_the_cleanup_judges_the_whole_base_not_the_centre() -> void:
	var units: Array = [_unit(2, 3, "W_a"), _unit(2, 3, "W_b")]
	var sc := _controller(units)
	var square := Rect2(Vector2(-12.0 * IN2M, -12.0 * IN2M), Vector2(24.0 * IN2M, 24.0 * IN2M))
	sc.deploy_begin(square, [Vector2(0.0, 0.0)], Callable(), Callable(), 11, Callable(), {},
		DeploymentCatalog.zone_shapes("centre_disc_12", 2))
	sc.deploy_remaining()
	var unit := units[0] as GameUnit
	var r := SoloController.model_base_radius_m(unit.models[0] as ModelInstance)
	var diag := Vector2(1.0, 1.0).normalized()
	var cfg: Array = []
	for i in range(3):   # along the diagonal: the first base 2 mm over the rim, its centre inside
		var at := diag * (12.0 * IN2M - r + 0.002 - 0.03 * i)
		cfg.append(Vector3(at.x, 0.0, at.y))
	assert_bool(sc._deploy_cfg_in_zone(unit, unit.models, cfg)) \
		.override_failure_message("a base over the disc's rim counts as inside").is_false()
	var shift: Vector2 = sc._deploy_zone_reshift(unit, unit.models, cfg)
	for q in cfg:
		var c := Vector2((q as Vector3).x, (q as Vector3).z) + shift
		assert_float(c.length() + r) \
			.override_failure_message("a base sticks out of the disc").is_less_equal(12.0 * IN2M + 0.0001)


## The zone door's edge on the real front-line band and the 12" disc: a base 0.5 mm inside an edge
## stands inside, 0.5 mm over it does not - on all four sides of the band and all round the disc.
func test_the_zone_door_edge_is_the_base_edge_on_every_side() -> void:
	var r := 0.0125
	var e := 0.0005
	var band := DeploymentCatalog.zone_shapes("front_line", 1)
	assert_str(str(band)).is_equal("[[[-36.0, -24.0], [36.0, -24.0], [36.0, -12.0], [-36.0, -12.0]]]")
	var zc := -18.0 * IN2M
	# [base centre 0.5 mm inside the edge, base centre 0.5 mm over it] for left, right, back, front
	var cases: Array = [
		[Vector2(-36.0 * IN2M + r + e, zc), Vector2(-36.0 * IN2M + r - e, zc)],
		[Vector2(36.0 * IN2M - r - e, zc), Vector2(36.0 * IN2M - r + e, zc)],
		[Vector2(0.0, -24.0 * IN2M + r + e), Vector2(0.0, -24.0 * IN2M + r - e)],
		[Vector2(0.0, -12.0 * IN2M - r - e), Vector2(0.0, -12.0 * IN2M - r + e)]]
	for c in cases:
		assert_bool(SoloController.base_in_deploy_zone(band, c[0], r)) \
			.override_failure_message("a base 0.5 mm inside the edge is refused: %s" % str(c[0])).is_true()
		assert_bool(SoloController.base_in_deploy_zone(band, c[1], r)) \
			.override_failure_message("a base 0.5 mm over the edge is admitted: %s" % str(c[1])).is_false()
	var disc := DeploymentCatalog.zone_shapes("centre_disc_12", 2)
	for a in range(8):
		var dir := Vector2.from_angle(TAU * float(a) / 8.0)
		assert_bool(SoloController.base_in_deploy_zone(disc, dir * (12.0 * IN2M - r - e), r)).is_true()
		assert_bool(SoloController.base_in_deploy_zone(disc, dir * (12.0 * IN2M - r + e), r)).is_false()
