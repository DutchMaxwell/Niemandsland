extends GdUnitTestSuite
## PENDING_EPOCH_TRAY_FATIGUE_TEST: a cast's failed morale test (Terrifying Fury, Searing Heat) fatigues its target in the core;
## the table lands that fatigue from the delta as the core's outcome. `CoreActivation._cast_aimed_at` is the guard's question:
## did a cast of this activation aim at the unit?


func test_only_a_cast_target_counts_as_aimed_at() -> void:
	var target: GameUnit = auto_free(GameUnit.new())
	var bystander: GameUnit = auto_free(GameUnit.new())
	var done := {"cx": {"casts": [{"name": "Terrifying Fury", "targets": [target]}]}}
	assert_bool(CoreActivation._cast_aimed_at(done, target)).is_true()
	assert_bool(CoreActivation._cast_aimed_at(done, bystander)).is_false()
	assert_bool(CoreActivation._cast_aimed_at({}, target)).is_false()
