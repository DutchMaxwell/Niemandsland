extends GdUnitTestSuite
## PR-4 (act doors B6 range leg, B9): a unit's Quick Shot and Versatile Reach range inches come from the rules core
## (`CoreActivation.shoot_flags` over `NmlCore.shoot_flags`), read with no board; a spell-granted Quick Shot still counts
## (`CoreActivation.quick_shot` folds `AiSpell.granted_rules_of`).


func _unit(system: String, faction: String, rules: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "flags_%s_%s" % [faction, "_".join(rules)]
	u.unit_properties = {"game_system": system, "faction_folder": faction, "special_rules": rules}
	return u


func test_quick_shot_is_the_book_rule() -> void:
	assert_bool(CoreActivation.quick_shot(_unit("aof", "wood_elves", ["Quick Shot"]), null)).is_true()
	# The book does not define it for this faction: carried but not live.
	assert_bool(CoreActivation.quick_shot(_unit("gf", "battle_brothers", ["Quick Shot"]), null)).is_false()
	assert_bool(CoreActivation.quick_shot(_unit("aof", "wood_elves", []), null)).is_false()
	assert_bool(CoreActivation.quick_shot(null, null)).is_false()


func test_the_versatile_reach_range_half_is_four_inches() -> void:
	assert_float(float(CoreActivation.shoot_flags(_unit("gf", "battle_brothers", ["Versatile Reach"]))["versatile_reach_range_in"])) \
		.is_equal(4.0)
	assert_float(float(CoreActivation.shoot_flags(_unit("aof", "wood_elves", ["Versatile Reach"]))["versatile_reach_range_in"])) \
		.is_equal(0.0)
	assert_bool(bool(CoreActivation.shoot_flags(_unit("gf", "battle_brothers", ["Versatile Reach"]))["quick_shot"])).is_false()
