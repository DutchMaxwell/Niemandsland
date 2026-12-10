extends GdUnitTestSuite
## Code Red d4 PR 1: the spell records one role reads come from the rules core (`NmlCore.spell_mods_for`,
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
		var got := AiSpell.mods_for(rs, "defense", melee, AiCombatMath.HIT_SOURCE_SPELL)
		assert_array(_names(got)).is_equal(["Def Buff", "Attack Ward"])
	assert_array(_names(AiSpell.mods_for(rs, "attacker_own", true, AiCombatMath.HIT_SOURCE_SPELL))) \
		.is_equal(["Own Hit", "Float"])
	# Any other source keeps the attack filter.
	assert_array(_names(AiSpell.mods_for(rs, "defense", true, AiCombatMath.HIT_SOURCE_MELEE))) \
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
