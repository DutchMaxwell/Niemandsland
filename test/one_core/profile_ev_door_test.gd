extends GdUnitTestSuite
## AI move: the AI estimate's save and Versatile math (AiEv.block_chance, block_chance_from, versatile_best_mode)
## asks the core. The NmlCore doors and the AiEv forwarders give every answer the GDScript AiEv gave on the table
## before the move (test/fixtures/ai_estimate_math_vectors.json). Floats compare to EPS: Godot's JSON reader can
## drop the last bit of a 17-digit float (the core's own witness test reads the same file exactly).

const VECTORS := "res://test/fixtures/ai_estimate_math_vectors.json"
const EPS := 1e-15
const DOORS := ["ai_block_chance", "ai_block_chance_from", "ai_versatile_best_mode"]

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
