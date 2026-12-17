extends GdUnitTestSuite
## The AI estimate's small weapon-rule facts ask the core (`NmlCore.estimate_*`): the GDScript
## wrappers pack the profile/unit view and apply the core's answer; these tests exercise the doors
## directly, including a probe book whose lookup reaches the core through `Callable`.

const E73 := 73
const E72 := 72


func _core() -> Object:
	return ClassDB.instantiate("NmlCore")


func test_lacerate_only_and_over_in_gate_doors_follow_the_epoch() -> void:
	var core := _core()
	assert_bool(core.estimate_lacerate_only({"rules": ["Lacerate"]}, E72)).is_true()
	assert_bool(core.estimate_lacerate_only({"rules": ["Lacerate"]}, E72 - 1)).is_false()
	assert_bool(core.estimate_lacerate_only({"rules": ["Bane"]}, E73)).is_false()
	assert_float(core.estimate_over_in_gate({"over_in": 0}, E72)).is_equal_approx(9.0, 0.0001)
	assert_float(core.estimate_over_in_gate({"over_in": 0}, E73)).is_equal_approx(-1.0, 0.0001)


func test_takedown_door_reads_the_supplied_lookup() -> void:
	var entries := {
		"Takedown when Shooting": {"primitive": "Takedown", "params": {"shooting_only": true}},
	}
	var read := func(n: String) -> Dictionary: return entries.get(n, {})
	var view := {"special_rules": ["Takedown when Shooting"], "item_grants": [], "alive": 2, "book_empty": false}
	var core := _core()
	assert_str(str(core.estimate_takedown_rule(view, 12, read))).is_equal("Takedown when Shooting")
	assert_str(str(core.estimate_takedown_rule(view, 0, read))).is_equal("")
