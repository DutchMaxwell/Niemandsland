extends GdUnitTestSuite
## E02: the estimate context's rule reads (`AiEv.ctx_for`) come from one core fn through the
## `NmlCore.ev_estimate_ctx` door: Banner/Armor/Artillery/Furious and the shared unit/rule facts.

const E72 := 72
const E73 := 73


func _core() -> Object:
	return ClassDB.instantiate("NmlCore")


func _view(rules: Array, defense: int = 4, alive: int = 3, weapons: Array = [], heroes: Array = []) -> Dictionary:
	return {"unit_id": "u", "name": "U", "quality": 4, "defense": defense, "alive": alive,
		"special_rules": rules, "item_grants": [], "game_system": "gf", "faction_folder": "",
		"weapons": weapons, "limited_used": [], "book_empty": false, "fatigued": false,
		"shaken": false, "heroes": heroes}


func test_the_estimate_ctx_door_answers_the_rule_facts() -> void:
	var core := _core()
	var view := _view(["Banner", "Armor(2)", "Artillery", "Furious", "Fearless", "Tough(3)"], 5, 3)
	var got: Dictionary = core.ev_estimate_ctx(view, E73)
	assert_int(int(got["defense"])).is_equal(2)
	assert_int(int(got["tough"])).is_equal(3)
	assert_int(int(got["morale_bonus"])).is_equal(1)
	assert_bool(got["artillery"]).is_true()
	assert_bool(got["furious"]).is_true()
	assert_bool(got["fearless"]).is_true()
	assert_float(float(got["artillery_shooter_over_in"])).is_equal_approx(12.0, 0.0001)
	assert_bool(got["artillery_shooter_needs_hold"]).is_true()
	assert_float(float(got["artillery_target_over_in"])).is_equal_approx(12.0, 0.0001)
	assert_int(int(got["artillery_target_hit_penalty_v36"])).is_equal(1)
	assert_bool(got["artillery_target_most_models"]).is_true()
	assert_float(float(got["guarded_charge_over_in"])).is_equal_approx(6.0, 0.0001)
	var old: Dictionary = core.ev_estimate_ctx(view, E72)
	assert_int(int(old["defense"])).is_equal(2)
	assert_int(int(old["morale_bonus"])).is_equal(1)
	assert_float(float(old["artillery_shooter_over_in"])).is_equal_approx(0.0, 0.0001)
	assert_bool(old["artillery_shooter_needs_hold"]).is_false()
	assert_float(float(old["artillery_target_over_in"])).is_equal_approx(0.0, 0.0001)
	assert_int(int(old["artillery_target_hit_penalty_v36"])).is_equal(0)
	assert_bool(old["artillery_target_most_models"]).is_false()
	assert_float(float(old["guarded_charge_over_in"])).is_equal_approx(0.0, 0.0001)


func test_the_estimate_ctx_door_counts_counter_and_joined_heroes() -> void:
	var core := _core()
	var sword := {"name": "Sword", "range": 0, "attacks": 2, "count": 3, "rules": ["Counter"]}
	var counter: Dictionary = core.ev_estimate_ctx(_view([], 4, 3, [sword]), E73)
	assert_bool(counter["counter_strikes_first"]).is_true()
	var hero := _view(["Banner"], 4, 1)
	var host := _view([], 4, 3, [], [hero])
	assert_int(int(core.ev_estimate_ctx(host, E73)["morale_bonus"])).is_equal(1)
	assert_int(int(core.ev_estimate_ctx(host, E72)["morale_bonus"])).is_equal(0)
