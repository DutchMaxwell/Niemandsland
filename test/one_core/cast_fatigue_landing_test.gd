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


## The core's failed test fatigues the target's whole joined chain (`sim::fatigue_test_on` with joined heroes), while a cast
## lists only the picked unit: a Hero joined to the target, and the host of a targeted Hero, count as aimed at too.
func test_the_targets_joined_chain_counts_as_aimed_at() -> void:
	var host: GameUnit = auto_free(GameUnit.new())
	var hero: GameUnit = auto_free(GameUnit.new())
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	assert_bool(CoreActivation._cast_aimed_at({"cx": {"casts": [{"targets": [host]}]}}, hero)).is_true()
	assert_bool(CoreActivation._cast_aimed_at({"cx": {"casts": [{"targets": [hero]}]}}, host)).is_true()
	var other: GameUnit = auto_free(GameUnit.new())
	assert_bool(CoreActivation._cast_aimed_at({"cx": {"casts": [{"targets": [host]}]}}, other)).is_false()
