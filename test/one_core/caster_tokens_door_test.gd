extends GdUnitTestSuite
## Spell tokens are the rules core's (`NmlCore.caster_tokens`, core caster_tokens.rs; the core's own round start refills
## through the same `refill`). GF / AoF Core Rules v3.6.1, Caster(X): gain X spell tokens at each round start, with a cap
## of 6 held at once. Army books v3.6.1, Caster Group: X is the count of models in this unit carrying the rule, and all
## unspent spell tokens are lost at round end. Spell Accumulator(X): X per round, at
## most 6. The table's GameUnit shows the core's numbers at the start, at every round-start refill and after a save/load.
## RED on main: the table parsed and refilled on its own, and a unit with both Caster(2) and Caster Group refilled to 2
## where the core's round start resets to the living models (3).


func _unit(rules: Array, models: int, dead: int = 0, system: String = "gf") -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "u"
	u.unit_properties = {"player_id": 1, "name": "u", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": "battle_brothers"}
	for i in models:
		var m := ModelInstance.new()
		m.is_alive = i >= dead
		u.models.append(m)
	u.initialize_caster_points()
	return u


func _refilled(u: GameUnit, held: int) -> int:
	u.casts_current = held
	u.add_round_caster_points()
	return u.casts_current


func test_a_caster_starts_with_x_and_refills_up_to_six() -> void:
	var u := _unit(["Caster(2)"], 1)
	assert_int(u.casts_current).is_equal(2)
	assert_int(u.get_caster_value()).is_equal(2)
	assert_int(_refilled(u, 1)).is_equal(3)
	assert_int(_refilled(u, 5)).is_equal(6)


func test_a_caster_group_with_a_dead_member_resets_to_its_living_models() -> void:
	var u := _unit(["Caster Group"], 4, 1)
	assert_int(u.casts_current).is_equal(3)
	assert_int(_refilled(u, 1)).is_equal(3)
	assert_int(u.casts_per_round).is_equal(3)


func test_a_spell_accumulator_banks_x_up_to_six() -> void:
	var u := _unit(["Spell Accumulator(2)"], 1)
	assert_int(u.casts_current).is_equal(2)
	assert_int(_refilled(u, 5)).is_equal(6)


func test_caster_and_caster_group_refill_as_the_cores_round_start() -> void:
	var u := _unit(["Caster(2)", "Caster Group"], 3)
	assert_int(u.get_caster_value()).is_equal(2)
	assert_int(_refilled(u, 1)).override_failure_message("the core's round start resets a Caster Group to its living models") \
		.is_equal(3)


func test_the_tokens_survive_a_save_and_load_and_refill_alike() -> void:
	for rules in [["Caster(2)"], ["Caster Group"], ["Spell Accumulator(2)"]]:
		var u := _unit(rules, 4, 1)
		u.casts_current = 4
		var back := GameUnit.from_dict(JSON.parse_string(JSON.stringify(u.to_dict())))
		assert_int(back.casts_current).is_equal(4)
		assert_int(back.casts_per_round).is_equal(u.casts_per_round)
		assert_int(_refilled(back, 4)).override_failure_message(str(rules)).is_equal(_refilled(u, 4))


func test_a_skirmish_caster_group_counts_as_caster_one_and_keeps_unspent_tokens() -> void:
	for system in ["gff", "aofs"]:
		var u := _unit(["Caster Group"], 3, 0, system)
		assert_int(u.casts_current).override_failure_message(system).is_equal(1)
		assert_int(u.get_caster_value()).override_failure_message(system).is_equal(1)
		assert_str(str(UnitDock.retired_card_lines(u)["casts"])).override_failure_message(system).is_equal("Casts 1/6")
		assert_int(_refilled(u, 0)).override_failure_message(system).is_equal(1)
		assert_str(str(UnitDock.retired_card_lines(u)["casts"])).override_failure_message(system).is_equal("Casts 1/6")
		assert_int(_refilled(u, 1)).override_failure_message(system).is_equal(2)
		assert_str(str(UnitDock.retired_card_lines(u)["casts"])).override_failure_message(system).is_equal("Casts 2/6")
		assert_int(_refilled(u, 5)).override_failure_message(system).is_equal(6)


func test_the_mass_battle_books_keep_the_group_form() -> void:
	for system in ["gf", "aof", "aofr"]:
		var u := _unit(["Caster Group"], 4, 1, system)
		assert_int(u.casts_current).override_failure_message(system).is_equal(3)
		assert_int(_refilled(u, 1)).override_failure_message(system).is_equal(3)
		assert_int(u.casts_per_round).override_failure_message(system).is_equal(3)


func test_caster_group_eligibility_is_one_question_for_the_three_books() -> void:
	var saved := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 246
	for system in ["gf", "aof", "aofr"]:
		assert_bool(_unit(["Caster Group"], 3, 0, system).caster_group_eligible()).override_failure_message(system).is_true()
	for system in ["gff", "aofs"]:
		assert_bool(_unit(["Caster Group"], 3, 0, system).caster_group_eligible()).override_failure_message(system).is_false()
	assert_bool(_unit(["Caster(2)"], 1).caster_group_eligible()).is_false()
	AiActRecorder.rules_epoch = saved


func test_ten_carriers_keep_rating_ten_and_pool_six_from_the_caster_group_epoch() -> void:
	var saved := AiActRecorder.rules_epoch
	for system in ["gf", "aof", "aofr"]:
		AiActRecorder.rules_epoch = 246
		var u := _unit(["Caster Group"], 10, 0, system)
		var rating := u.get_caster_value()
		var starting := u.casts_current
		var per_round := u.casts_per_round
		var refilled := _refilled(u, 6)
		AiActRecorder.rules_epoch = saved
		assert_int(rating).override_failure_message(system).is_equal(10)
		assert_int(starting).override_failure_message(system).is_equal(6)
		assert_int(per_round).override_failure_message(system).is_equal(6)
		assert_int(refilled).override_failure_message(system).is_equal(6)
