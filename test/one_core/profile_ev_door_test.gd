extends GdUnitTestSuite
## AI move: the AI estimate's save and Versatile math (AiEv.block_chance, block_chance_from, versatile_best_mode)
## asks the core. The NmlCore doors and the AiEv forwarders give every answer the GDScript AiEv gave on the table
## before the move (test/fixtures/ai_estimate_math_vectors.json). Floats compare to EPS: Godot's JSON reader can
## drop the last bit of a 17-digit float (the core's own witness test reads the same file exactly).
## AiEv.profile_ev asks the core too (`ai_profile_ev`): door and forwarder give the GDScript answer on every seeded
## row of test/fixtures/ai_profile_ev_vectors.json (epochs 60-148) to PROFILE_EPS (the core's witness test: exact).
## So do the side totals (AiEv.shoot_ev, melee_ev, ravage_ev, impact_ev) on test/fixtures/ai_ev_totals_vectors.json.

const VECTORS := "res://test/fixtures/ai_estimate_math_vectors.json"
const EPS := 1e-15
const DOORS := ["ai_block_chance", "ai_block_chance_from", "ai_versatile_best_mode"]
const PROFILE_VECTORS := "res://test/fixtures/ai_profile_ev_vectors.json"
const PROFILE_EPS := 1e-12
const TOTAL_VECTORS := "res://test/fixtures/ai_ev_totals_vectors.json"
const TOTAL_DOORS := ["ai_shoot_ev", "ai_melee_ev", "ai_ravage_ev", "ai_impact_ev"]

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _rows(key: String) -> Array:
	return (JSON.parse_string(FileAccess.get_file_as_string(VECTORS)) as Dictionary)[key]


func _doors_present() -> bool:
	for door: String in DOORS:
		assert_bool(_core != null and ClassDB.class_has_method("NmlCore", door)) \
			.override_failure_message("NmlCore has no %s door" % door).is_true()
	return _core != null and DOORS.all(func(d: String) -> bool: return ClassDB.class_has_method("NmlCore", d))


func test_block_chance_doors_match_the_frozen_script_answers() -> void:
	if not _doors_present():
		return
	for r: Array in _rows("block_chance"):
		var want := float(r[3])
		assert_float(_core.call("ai_block_chance", int(r[0]), int(r[1]), bool(r[2]))).is_equal_approx(want, EPS)
		assert_float(AiEv.block_chance(int(r[0]), int(r[1]), bool(r[2]))).is_equal_approx(want, EPS)
	for r: Array in _rows("block_chance_from"):
		var want := float(r[4])
		assert_float(_core.call("ai_block_chance_from", int(r[0]), int(r[1]), bool(r[2]), int(r[3]))).is_equal_approx(want, EPS)
		assert_float(AiEv.block_chance_from(int(r[0]), int(r[1]), bool(r[2]), int(r[3]))).is_equal_approx(want, EPS)


func test_versatile_door_matches_the_frozen_script_answers() -> void:
	if not _doors_present():
		return
	for r: Array in _rows("versatile_best_mode"):
		var want := {"hit_mod": int(r[4]), "ap": int(r[5])}
		assert_dict(_core.call("ai_versatile_best_mode", int(r[0]), int(r[1]), int(r[2]), bool(r[3]))).is_equal(want)
		assert_dict(AiEv.versatile_best_mode(int(r[0]), int(r[1]), int(r[2]), bool(r[3]))).is_equal(want)


func test_profile_ev_door_matches_the_frozen_script_answers() -> void:
	assert_bool(_core != null and ClassDB.class_has_method("NmlCore", "ai_profile_ev")) \
		.override_failure_message("NmlCore has no ai_profile_ev door").is_true()
	if _core == null or not ClassDB.class_has_method("NmlCore", "ai_profile_ev"):
		return
	var rows: Array = JSON.parse_string(FileAccess.get_file_as_string(PROFILE_VECTORS))
	assert_int(rows.size()).is_equal(1200)
	var epoch_before := AiActRecorder.rules_epoch
	for r: Dictionary in rows:
		var want := float(r["ev"])
		var epoch := int(r["epoch"])
		assert_float(_core.call("ai_profile_ev", r["profile"], r["att"], r["def"], float(r["dist_in"]),
			bool(r["charging"]), epoch)).is_equal_approx(want, PROFILE_EPS)
		AiActRecorder.rules_epoch = epoch
		assert_float(AiEv.profile_ev(r["profile"], r["att"], r["def"], float(r["dist_in"]), bool(r["charging"]))) \
			.is_equal_approx(want, PROFILE_EPS)
	AiActRecorder.rules_epoch = epoch_before


func test_side_total_doors_match_the_frozen_script_answers() -> void:
	var present := _core != null
	for door: String in TOTAL_DOORS:
		var has: bool = _core != null and ClassDB.class_has_method("NmlCore", door)
		assert_bool(has).override_failure_message("NmlCore has no %s door" % door).is_true()
		present = present and has
	if not present:
		return
	var rows: Array = JSON.parse_string(FileAccess.get_file_as_string(TOTAL_VECTORS))
	assert_int(rows.size()).is_equal(800)
	var epoch_before := AiActRecorder.rules_epoch
	for r: Dictionary in rows:
		var epoch := int(r["epoch"])
		var charging := bool(r["charging"])
		var dist := float(r["dist_in"])
		var gap := float(r["charge_dist_in"])
		assert_float(_core.call("ai_shoot_ev", r["profiles"], r["att"], r["def"], dist, epoch)) \
			.is_equal_approx(float(r["shoot_ev"]), PROFILE_EPS)
		assert_float(_core.call("ai_melee_ev", r["profiles"], r["att"], r["def"], charging, gap, epoch)) \
			.is_equal_approx(float(r["melee_ev"]), PROFILE_EPS)
		assert_float(_core.call("ai_ravage_ev", r["att"], r["def"], epoch)).is_equal_approx(float(r["ravage_ev"]), PROFILE_EPS)
		assert_float(_core.call("ai_impact_ev", r["att"], r["def"], epoch)).is_equal_approx(float(r["impact_ev"]), PROFILE_EPS)
		AiActRecorder.rules_epoch = epoch
		assert_float(AiEv.shoot_ev(r["profiles"], r["att"], r["def"], dist)).is_equal_approx(float(r["shoot_ev"]), PROFILE_EPS)
		assert_float(AiEv.melee_ev(r["profiles"], r["att"], r["def"], charging, gap)) \
			.is_equal_approx(float(r["melee_ev"]), PROFILE_EPS)
		assert_float(AiEv.ravage_ev(r["att"], r["def"])).is_equal_approx(float(r["ravage_ev"]), PROFILE_EPS)
		assert_float(AiEv.impact_ev(r["att"], r["def"])).is_equal_approx(float(r["impact_ev"]), PROFILE_EPS)
	AiActRecorder.rules_epoch = epoch_before
