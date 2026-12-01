extends GdUnitTestSuite
## The pool clock knob reaches the Rust core through the game header
## (`AiActRecorder._header_line`'s `knobs`, read by plain.rs `knobs_of`) ONLY when
## NML_POOL_WALL_MS is set: an unset game writes the header it always did.


func _reset() -> void:
	OS.set_environment("NML_POOL_WALL_MS", "")
	AiPlanner.clock_knob_stamp = {}
	AiPlanner._ck_env = false


func before_test() -> void:
	_reset()


func after_test() -> void:
	_reset()


func _header_knobs() -> Dictionary:
	return AiActRecorder._header_line({"units": {}}, Callable())["knobs"] as Dictionary


func test_env_unset_stamps_nothing_and_the_header_is_todays() -> void:
	assert_dict(AiPlanner.clock_knobs()).is_empty()
	assert_bool(_header_knobs().has("pool_wall_ms")).is_false()


func test_env_set_stamps_a_clamped_value_into_the_header() -> void:
	OS.set_environment("NML_POOL_WALL_MS", "99999")
	assert_dict(AiPlanner.clock_knobs()).is_equal({"pool_wall_ms": 60000})
	var knobs := _header_knobs()
	assert_int(int(knobs.get("pool_wall_ms", -1))).is_equal(60000)
	assert_bool(knobs.has("top_k")).is_true()   # the stamp is additive, never a replacement
