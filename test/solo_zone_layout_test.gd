extends GdUnitTestSuite
## The zone layout through the table's drop: a deployed loose unit (`_place_unit_at`'s "deploy" leg, the core's
## `NmlCore.place_models`) stands on the footprint the placer checked (`NmlCore.deploy_footprint`) from
## `EPOCH_113_ZONE_LAYOUT`; below it, and on every unchecked placement, the fixed 5-per-rank, 4 cm grid stays. Real: the
## main scene, the solo controller, a 16-model unit. RED: the "deploy" leg dropped -> the 113 placement is the fixed grid.

const SPOT := Vector2(0.1, -0.4)

var _t: SkirmishTable
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	if _t != null:
		_t.teardown()
	_t = null


func _xs_at(epoch: int, checked: bool) -> Array:
	AiActRecorder.rules_epoch = epoch
	var sc: SoloController = SoloHarness.start(_t.main)
	var u := _t.unit("gf", 2, "Mob", 16, 1, 0.0, 0.0)
	sc._place_unit_at(u, SPOT, "deploy" if checked else "")
	var at: Array = u.get_alive_models().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z))
	var fp: PackedVector2Array = ClassDB.instantiate("NmlCore").call("deploy_footprint", 16,
		sc._deploy_base_radius(sc._deploy_models(u)), "gf", epoch)
	var want: Array = Array(fp).map(func(o: Vector2) -> Vector2: return SPOT + o)
	return [at, want]


func test_a_deployed_unit_stands_on_its_checked_footprint_from_the_zone_layout_epoch() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var e: int = AiActRecorder.EPOCH_113_ZONE_LAYOUT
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
