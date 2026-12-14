extends GdUnitTestSuite
## Code Red d4: the spell records one role reads come from the rules core (`NmlCore.spell_mods_for`,
## `mods::table_matches`), not from AiSpell's own role match. Every expectation below is the answer the deleted
## GDScript filter gave on the base (the suite passes there unchanged): the order, the very dictionaries handed in,
## the beneficiary and scope splits, the table's own Defense / Speed / spell-hit arms, float knobs, absent keys and
## an unknown role.


func _r(spell: String, extra: Dictionary) -> Dictionary:
	var d := {"spell": spell, "scope": "", "beneficiary": "", "duration": "once"}
	d.merge(extra, true)
	return d


func _names(rs: Array) -> Array:
	return rs.map(func(r): return str((r as Dictionary)["spell"]))


func _records() -> Array:
	return [
		_r("Own Hit", {"hit_mod": 1}),
		_r("Vs Melee", {"hit_mod": 1, "scope": "melee", "beneficiary": "attackers"}),
		_r("Own Shot", {"hit_mod": -1, "scope": "shooting"}),
		_r("Charge Only", {"hit_mod": 1, "scope": "charging"}),
		_r("Def Buff", {"def_mod": 1}),
		_r("Def Debuff Raw", {"defense_mod": -1}),
		_r("Melee Ward", {"def_mod": 1, "scope": "melee"}),
		_r("Attack Ward", {"def_mod": 1, "scope": "attacking"}),
		_r("Hex", {"casting_mod": -3, "beneficiary": "attackers"}),
		_r("Courage", {"morale_mod": 1}),
		_r("Rune", {"range_in": 6, "scope": "shooting"}),
		_r("Freeze", {"advance_in": -2, "rush_in": -4, "beneficiary": "attackers"}),
		_r("Haste", {"rush_in": 2}),
		_r("Fury", {"grants_rule": "Furious"}),
		_r("Mark", {"grants_rule": "Bane", "beneficiary": "attackers"}),
		_r("Half", {"hit_mod": 0.5, "def_mod": -0.9}),
		_r("Float", {"hit_mod": 2.0}),
		{"spell": "Bare"},
	]


func test_each_role_reads_the_tables_records_in_order() -> void:
	var rs := _records()
	var want := {
		"attacker_own|false": ["Own Hit", "Own Shot", "Float"],
		"attacker_own|true": ["Own Hit", "Float"],
		"vs_target|true": ["Vs Melee"],
		"vs_target|false": [],
		"defense|false": ["Def Buff", "Attack Ward"],
		"defense|true": ["Def Buff", "Melee Ward", "Attack Ward"],
		"casting|false": ["Hex"],
		"morale|true": ["Courage"],
		"range|false": ["Rune"],
		"range|true": [],
		"speed|false": ["Freeze", "Haste"],
		"grant|false": ["Fury"],
		"grant_vs|false": ["Mark"],
		"ap|false": [],
		"Defense|false": [],
	}
	for key in want:
		var parts := str(key).split("|")
		var got := AiSpell.mods_for(rs, parts[0], parts[1] == "true")
		assert_array(_names(got)).override_failure_message("%s: %s" % [key, _names(got)]).is_equal(want[key])


func test_a_spell_hit_read_drops_the_attack_scoped_records() -> void:
	var rs := _records()
	for melee in [false, true]:
		var got := AiSpell.mods_for(rs, "defense", melee, "spell")
		assert_array(_names(got)).is_equal(["Def Buff", "Attack Ward"])
	assert_array(_names(AiSpell.mods_for(rs, "attacker_own", true, "spell"))) \
		.is_equal(["Own Hit", "Float"])
	# Any other source keeps the attack filter.
	assert_array(_names(AiSpell.mods_for(rs, "defense", true, "melee"))) \
		.is_equal(["Def Buff", "Melee Ward", "Attack Ward"])


func test_the_answer_holds_the_very_dictionaries_handed_in() -> void:
	var rs := _records()
	var got := AiSpell.mods_for(rs, "grant", false)
	assert_int(got.size()).is_equal(1)
	assert_bool(is_same(got[0], rs[13])).is_true()
	(got[0] as Dictionary)["used"] = true
	assert_bool(bool((rs[13] as Dictionary).get("used", false))).is_true()


func test_a_typed_record_array_reads_like_an_untyped_one() -> void:
	var typed: Array[Dictionary] = []
	for r in _records():
		typed.append(r)
	assert_array(_names(AiSpell.mods_for(typed, "speed", false))).is_equal(["Freeze", "Haste"])
	assert_array(AiSpell.mods_for([], "defense", false)).is_empty()


# === the grant readers (`spell_bridge_flag`, `spell_grants_vs`, `spell_grant_source`, `spell_granted_rules`) ===

func test_a_bridge_flag_is_named_by_the_rule_or_its_scoped_name() -> void:
	for pair in [["Bane", "bane"], [" Bane in Melee ", "bane"], ["Indirect when Shooting", "indirect"],
			["Unstoppable", "unstoppable"], ["Relentless", "relentless"], ["", ""], ["Banes", ""], ["Bane(1)", ""],
			["Quick Shot", ""], ["Indirect Aura", ""], ["bane", ""]]:
		assert_str(AiSpell.bridge_flag_for(str(pair[0]))).override_failure_message(str(pair)).is_equal(str(pair[1]))


func test_the_attackers_side_grants_and_their_source() -> void:
	var rs: Array = [_r("Own", {"grants_rule": "Furious"}),
		_r("Mark", {"grants_rule": "Relentless", "scope": "shooting", "beneficiary": "attackers"}),
		_r("Hex", {"hit_mod": -1, "beneficiary": "attackers"}),
		_r("Veil", {"grants_rule": "Slayer", "scope": "melee", "beneficiary": "attackers"}),
		_r("Mark 2", {"grants_rule": "relentless", "beneficiary": "attackers"}), "not a record"]
	assert_array(Array(AiSpell.attacker_grants_from_target(rs))).is_equal(["Relentless", "Slayer", "relentless"])
	assert_str(AiSpell.attacker_grant_source(rs, "RELENTLESS")).is_equal("Mark")
	assert_str(AiSpell.attacker_grant_source(rs, "Furious")).is_empty()
	assert_str(AiSpell.attacker_grant_source(rs, "")).is_empty()


func test_granted_rules_read_own_then_target_scoped_cut_and_deduped() -> void:
	var attacker := GameUnit.new()
	var target := GameUnit.new()
	attacker.unit_properties["spell_records"] = [_r("a", {"grants_rule": "Quick Shot"}),
		_r("b", {"grants_rule": "Bane in Melee", "scope": "melee"}),
		_r("c", {"grants_rule": "Mark Me", "beneficiary": "attackers"}),
		_r("d", {"grants_rule": "Furious (spell)", "scope": "shooting"})]
	target.unit_properties["spell_records"] = [_r("e", {"grants_rule": "Slayer", "beneficiary": "attackers"}),
		_r("f", {"grants_rule": "Quick Shot", "beneficiary": "attackers"}),
		_r("g", {"grants_rule": "Indirect when Shooting", "scope": "shooting", "beneficiary": "attackers"}),
		_r("h", {"grants_rule": "Fear"})]
	assert_array(Array(AiSpell.granted_rules_of(attacker, target, true))).is_equal(["Quick Shot", "Furious", "Slayer", "Indirect"])
	assert_array(Array(AiSpell.granted_rules_of(attacker, target, false))).is_equal(["Quick Shot", "Bane", "Slayer"])
	assert_array(Array(AiSpell.granted_rules_of(attacker, attacker, true))).is_equal(["Quick Shot", "Furious"])
	assert_array(Array(AiSpell.granted_rules_of(null, target, true))).is_equal(["Slayer", "Quick Shot", "Indirect"])
	target.unit_properties["spell_records"] = null
	assert_array(Array(AiSpell.granted_rules_of(null, target, true))).is_empty()


# === the cast numbers (`spell_cast_target`, `spell_cast_success_chance`, `spell_plan_interference`) ===

func test_the_cast_numbers() -> void:
	assert_int(AiSpell.cast_target(0, 0)).is_equal(4)
	assert_int(AiSpell.cast_target(1, 0)).is_equal(3)
	assert_int(AiSpell.cast_target(0, 1)).is_equal(5)
	assert_int(AiSpell.cast_target(9, 0)).is_equal(2)
	assert_int(AiSpell.cast_target(0, 9)).is_equal(6)
	assert_int(AiSpell.cast_target(-2, -2, 3)).is_equal(3)
	assert_float(AiSpell.cast_success_chance(0, 0)).is_equal_approx(0.5, 1e-12)
	assert_float(AiSpell.cast_success_chance(1, 0)).is_equal_approx(4.0 / 6.0, 1e-12)
	assert_float(AiSpell.cast_success_chance(0, 9, 2)).is_equal_approx(1.0 / 6.0, 1e-12)
	assert_int(AiSpell.plan_interference(3.0, 4)).is_equal(2)
	assert_int(AiSpell.plan_interference(3.0, 9, 2)).is_equal(4)
	assert_int(AiSpell.plan_interference(0.0, 4)).is_equal(0)
	assert_int(AiSpell.plan_interference(3.0, 9, 0, 3)).is_equal(3)
	assert_int(AiSpell.plan_interference(3.0, 9, 0, 6)).is_equal(0)


func test_spell_defaults_and_the_boost_planners_optional_target() -> void:
	assert_int(AiSpell.plan_boost(2.0, 8)).is_equal(2)
	assert_int(AiSpell.plan_boost(2.0, 8, 0, 5)).is_equal(3)
	assert_bool(AiEv.core.has_method("spell_defaults")).is_true()
	if AiEv.core.has_method("spell_defaults"):
		var defaults: Dictionary = AiEv.core.call("spell_defaults")
		assert_int(defaults["cast_target"]).is_equal(4)
		assert_float(defaults["aura_in"]).is_equal(18.0)
