extends GdUnitTestSuite
## The Counter facts door (`CoreActivation.counter_facts`, the rules core's `unit::table_counter_facts`): every table
## caller asks it - the strike-back prompt, its log line, the AI's activation overlay and estimate. GF / AoF 3.6.1 p.2
## Counter "May strike first with this weapon when charged, unless this unit is Fatigued"; p.1 Shaken "may strike back
## counting as Fatigued". Constructed units, no board.

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0


func _unit(rules: Array, weapons: Array, alive := 3) -> GameUnit:
	var u := GameUnit.new()
	u.unit_properties = {"player_id": 1, "name": "Squad", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": "gf", "faction_folder": "battle_brothers"}
	for i in alive:
		var m := ModelInstance.new()
		m.is_alive = true
		u.models.append(m)
	var opr := OPRApiClient.OPRUnit.new()
	for w in weapons:
		var ow := OPRApiClient.OPRWeapon.new()
		ow.name = str(w[0])
		ow.range_value = int(w[1])
		ow.attacks = 1
		ow.count = int(w[3])
		ow.special_rules.assign(w[2])
		opr.weapons.append(ow)
	u.source_type = "opr"
	u.source_data = opr
	return u


func test_a_joined_heros_counter_is_the_units_and_a_dead_hero_carries_nothing() -> void:
	var host := _unit([], [["CCW", 0, [], 3]])
	var hero := _unit(["Hero"], [["Spear", 0, ["Counter"], 1]], 1)
	host.unit_properties["attached_heroes"] = [hero]
	assert_bool(bool(CoreActivation.counter_facts(host)["has_counter"])).is_true()
	(hero.models[0] as ModelInstance).is_alive = false
	assert_bool(bool(CoreActivation.counter_facts(host)["has_counter"])).override_failure_message("a dead hero").is_false()


func test_the_rule_and_its_aliases_count_and_a_grant_label_does_not() -> void:
	for yes in ["Counter", "Counter (spell)", "Counter-Attack", "Counter in Melee"]:
		assert_bool(bool(CoreActivation.counter_facts(_unit([yes], []))["has_counter"])) \
			.override_failure_message("%s is the rule or its alias" % yes).is_true()
	for no in ["Counter in Melee Aura", "Counter in Melee Buff", "Counter-Attack Aura", "Countermeasure"]:
		assert_bool(bool(CoreActivation.counter_facts(_unit([no], []))["has_counter"])) \
			.override_failure_message("%s only labels a grant" % no).is_false()
	assert_bool(bool(CoreActivation.counter_facts(_unit([], [["Pistol", 12, ["Counter"], 3]]))["has_counter"])) \
		.override_failure_message("a ranged weapon never counters").is_false()


func test_a_fatigued_shaken_or_spent_unit_never_strikes_first_from_rules_36() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var u := _unit([], [["Spear", 0, ["Counter", "Limited"], 3]])
	var fresh := CoreActivation.counter_facts(u)
	u.is_fatigued = true
	var fatigued := CoreActivation.counter_facts(u)
	u.is_fatigued = false
	u.is_shaken = true
	var shaken := CoreActivation.counter_facts(u)
	u.is_shaken = false
	u.unit_properties["limited_used"] = ["Spear"]
	var spent := CoreActivation.counter_facts(u)
	assert_bool(bool(fresh["strikes_first"])).is_true()
	assert_bool(bool(fatigued["strikes_first"])).override_failure_message("Fatigued").is_false()
	assert_bool(bool(shaken["strikes_first"])).override_failure_message("Shaken counts as Fatigued").is_false()
	assert_bool(bool(spent["strikes_back"]) or bool(spent["strikes_first"])) \
		.override_failure_message("a fired Limited weapon leaves nothing to strike with").is_false()


func test_counter_models_read_the_exact_weapon_name_below_rules_36_only() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	for row in [[["Counter"], 3], [["Counter in Melee Aura"], 0], [["Counter in Melee Buff"], 0]]:
		assert_int(CoreActivation.counter_models(_unit([], [["Spear", 0, row[0], 3]]))) \
			.override_failure_message("a melee weapon carrying %s" % [row[0]]).is_equal(row[1])
	assert_int(CoreActivation.counter_models(_unit([], [["Spear", 0, ["Counter"], 5]], 2))) \
		.override_failure_message("capped at the living models").is_equal(2)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	assert_int(CoreActivation.counter_models(_unit(["Counter"], []))).override_failure_message("rules 3.6: no cut").is_equal(0)
