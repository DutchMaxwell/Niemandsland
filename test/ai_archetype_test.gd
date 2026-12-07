extends GdUnitTestSuite
## Solo-AI: AiArchetype weapon range queries. Weapons given as {range_value, attacks, special_rules}.


func _w(rng: int, atk: int, ap: int = 0) -> Dictionary:
	return {"range_value": rng, "attacks": atk, "special_rules": (["AP(%d)" % ap] if ap > 0 else [])}


func test_max_range_inches() -> void:
	assert_int(AiArchetype.max_range_inches([_w(0, 2), _w(18, 1), _w(24, 1)])).is_equal(24)
	assert_int(AiArchetype.max_range_inches([_w(0, 2)])).is_equal(0)
