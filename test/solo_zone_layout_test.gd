extends GdUnitTestSuite
## The table's twin of the core's zone layout: a deployed loose unit (`_place_unit_at`'s `checked` leg) stands on the
## footprint the placer checked (`_deploy_footprint_offsets`) from `PENDING_EPOCH_ZONE_LAYOUT`; below it, and on every
## unchecked placement, the fixed 5-per-rank, 4 cm grid stays. Real: the main scene, the solo controller, a 16-model unit.
## RED: the `checked` leg dropped -> the 113 placement is the fixed grid (5 per rank, 20 cm wide).

const SPOT := Vector2(0.1, -0.4)

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _xs_at(epoch: int, checked: bool) -> Array:
	AiActRecorder.rules_epoch = epoch
	var sc: SoloController = SoloHarness.start(_t.main)
	var u := _t.unit("gf", 2, "Mob", 16, 1, 0.0, 0.0)
	sc._place_unit_at(u, SPOT, checked)
	var at: Array = u.get_alive_models().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z))
	var want: Array = sc._deploy_footprint_offsets(u).map(func(o: Vector2) -> Vector2: return SPOT + o)
	return [at, want]


func test_a_deployed_unit_stands_on_its_checked_footprint_from_the_zone_layout_epoch() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var e: int = AiActRecorder.PENDING_EPOCH_ZONE_LAYOUT
	var r: Array = _xs_at(e, true)
	assert_int(r[0].size()).is_equal(16)
	for i in 16:
		assert_float((r[0][i] as Vector2).distance_to(r[1][i])).override_failure_message(
			"model %d at %s, checked footprint %s" % [i, r[0][i], r[1][i]]).is_less(1e-5)
	var width := func(ps: Array) -> float:
		var xs: Array = ps.map(func(p: Vector2) -> float: return p.x)
		return float(xs.max()) - float(xs.min())
	assert_float(width.call(r[0])).override_failure_message("a 4-wide grid at 4 cm is 12 cm wide").is_equal_approx(0.12, 1e-4)
	assert_float(width.call(_xs_at(e - 1, true)[0])).override_failure_message("below %d: the fixed 5-wide grid" % e) \
		.is_equal_approx(0.16, 1e-4)
	assert_float(width.call(_xs_at(e, false)[0])).override_failure_message("an unchecked placement keeps the fixed grid") \
		.is_equal_approx(0.16, 1e-4)
