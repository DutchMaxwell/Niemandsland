extends GdUnitTestSuite
## The table's twin of the core's arrival layout: a unit arriving from reserve (`_finish_reserve_arrival`) stands on the
## footprint its arrival spot was checked with (`NmlCore.deploy_footprint`) from `EPOCH_114_ARRIVAL_LAYOUT`; below it
## the fixed 5-per-rank, 4 cm grid stays. Parity: the same unit at the same spot lands where the core's arrival lands it
## (`NmlCore.arrival_layout`). Real: the main scene, the solo controller, a 16-model unit per system.
## RED: `_finish_reserve_arrival` unchecked -> the 114 arrival is the fixed grid (5 per rank, 16 cm wide).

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


func _arrive(system: String, epoch: int) -> Array:
	AiActRecorder.rules_epoch = epoch
	var sc: SoloController = SoloHarness.start(_t.main)
	var u := _t.unit(system, 2, "Mob", 16, 1, 0.0, 0.0)
	sc._finish_reserve_arrival(u, SPOT, [], sc._deploy_footprint_radius(u), 2)
	var at: Array = u.get_alive_models().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z))
	var base_r: float = SoloController.model_base_radius_m(u.get_alive_models()[0])
	return [at, base_r]


func _width(ps: Array) -> float:
	var xs: Array = ps.map(func(p: Vector2) -> float: return p.x)
	return float(xs.max()) - float(xs.min())


func test_an_arriving_unit_stands_on_its_checked_footprint_and_where_the_core_lands_it() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var e: int = AiActRecorder.EPOCH_114_ARRIVAL_LAYOUT
	var core: Object = ClassDB.instantiate("NmlCore")
	for system in ["gf", "gff"]:
		var r: Array = _arrive(system, e)
		var want: PackedVector2Array = core.call("arrival_layout", SPOT, 16, float(r[1]), e)
		assert_int(want.size()).is_equal(16)
		for i in 16:
			assert_float((r[0][i] as Vector2).distance_to(want[i])).override_failure_message(
				"%s model %d: table %s, core %s" % [system, i, r[0][i], want[i]]).is_less(1e-5)
		assert_float(_width(r[0])).override_failure_message("%s: the checked 4-wide footprint" % system).is_less(0.16 - 1e-3)
	assert_float(_width(_arrive("gf", AiActRecorder.EPOCH_113_ZONE_LAYOUT)[0])) \
		.override_failure_message("at 113 the arrival keeps the fixed 5-wide grid (as recorded)").is_equal_approx(0.16, 1e-4)
