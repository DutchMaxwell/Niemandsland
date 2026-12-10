extends GdUnitTestSuite
## Code Red d3: a unit's weapon profiles come from the rules core (`NmlCore.weapon_profiles`, `unit::table_profiles`;
## the rule readers `weapon_has_rule` / `weapon_rating`), not from AiShooting's own builder. Every expectation below is
## the answer the deleted GDScript builder gave on the base (the suite passes there unchanged): the dictionary shape and
## key order, the per-copy merge, the Assault melee copy and the Imprecise gate at EPOCH_73_V36, the Strafing list, the
## absent-field fallbacks and the weapon's own rule array.

var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch


func _w(name: String, range_in: int, attacks: int, count: int, rules: Array) -> Dictionary:
	return {"name": name, "range_value": range_in, "attacks": attacks, "count": count, "special_rules": rules}


func _obj(name: String, range_in: int, attacks: int, count: int, rules: Array[String]) -> OPRApiClient.OPRWeapon:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = name
	w.range_value = range_in
	w.attacks = attacks
	w.count = count
	w.special_rules = rules
	return w


const KEYS := ["name", "attacks", "count", "ap", "hazardous", "deadly", "relentless", "blast", "reliable", "strafing",
	"ignores_cover", "precise", "imprecise", "surge", "rending", "bane", "thrust", "unstoppable", "counter",
	"destructive", "shred", "indirect", "limited", "takedown", "range", "rules"]


func test_a_profile_has_the_tables_keys_in_order() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var p: Array = AiShooting.profiles_in_range([_w("Gun", 24, 2, 3, ["AP(1)", "Deadly(3)", "Blast(3)", "Rending",
		"Lacerate", "Hazardous", "Imprecise", "Indirect", "Shred", "Reliable"])], 12.0)
	assert_int(p.size()).is_equal(1)
	if p.size() != 1:
		return
	var d := p[0] as Dictionary
	assert_array(d.keys()).is_equal(KEYS)
	assert_dict(d).is_equal({"name": "Gun", "attacks": 6, "count": 3, "ap": 4, "hazardous": true, "deadly": 3,
		"relentless": false, "blast": 3, "reliable": true, "strafing": false, "ignores_cover": false, "precise": false,
		"imprecise": true, "surge": false, "rending": true, "bane": true, "thrust": false, "unstoppable": false,
		"counter": false, "destructive": false, "shred": true, "indirect": true, "limited": false, "takedown": false,
		"range": 24, "rules": ["AP(1)", "Deadly(3)", "Blast(3)", "Rending", "Lacerate", "Hazardous", "Imprecise",
		"Indirect", "Shred", "Reliable"]})


func test_imprecise_counts_from_the_3_6_epoch() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36 - 1
	var old := AiShooting.profiles_in_range([_w("Gun", 24, 1, 1, ["Imprecise"])], 0.0)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var now := AiShooting.profiles_in_range([_w("Gun", 24, 1, 1, ["Imprecise"])], 0.0)
	assert_bool(bool((old[0] as Dictionary)["imprecise"])).is_false()
	assert_bool(bool((now[0] as Dictionary)["imprecise"])).is_true()


func test_identical_weapons_merge_only_with_the_same_attacks_per_copy() -> void:
	var p := AiShooting.melee_profiles([_w("Bash", 0, 2, 1, []), _w("Bash", 0, 1, 2, []), _w("Bash", 0, 2, 3, [])])
	assert_int(p.size()).is_equal(2)
	if p.size() != 2:
		return
	assert_int(int(p[0]["attacks"])).is_equal(8)
	assert_int(int(p[0]["count"])).is_equal(4)
	assert_int(int(p[1]["attacks"])).is_equal(2)
	assert_int(int(p[1]["count"])).is_equal(2)


func test_limited_and_takedown_never_merge_and_reach_and_attacks_gate_the_list() -> void:
	var limited := _w("Plasma", 24, 1, 1, ["AP(4)", "Limited"])
	assert_int(AiShooting.profiles_in_range([limited, limited, limited], 0.0).size()).is_equal(3)
	assert_int(AiShooting.melee_profiles([_w("Knife", 0, 1, 1, ["Takedown"]), _w("Knife", 0, 1, 1, ["Takedown"])]).size()).is_equal(2)
	assert_int(AiShooting.profiles_in_range([_w("Gun", 12, 1, 1, [])], 12.0).size()).is_equal(1)
	assert_int(AiShooting.profiles_in_range([_w("Gun", 12, 1, 1, [])], 12.5).size()).is_equal(0)
	assert_int(AiShooting.profiles_in_range([_w("Gun", 12, 0, 3, [])], 0.0).size()).is_equal(0)
	assert_int(AiShooting.melee_profiles([_w("Gun", 12, 1, 1, [])]).size()).is_equal(0)


func test_assault_strikes_and_crossing_strike_does_not_from_the_3_6_epoch() -> void:
	var ws := [_w("Pistol", 12, 1, 1, ["Assault"]), _w("Wing", 0, 2, 1, ["Crossing Strike"]), _w("Blade", 0, 1, 1, [])]
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36 - 1
	var old := AiShooting.melee_profiles(ws)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var now := AiShooting.melee_profiles(ws)
	assert_array(old.map(func(p): return p["name"])).is_equal(["Wing", "Blade"])
	assert_array(now.map(func(p): return p["name"])).is_equal(["Pistol", "Blade"])
	assert_int(int(now[0]["range"])).is_equal(0)
	assert_int(int(now[0]["printed_range"])).is_equal(12)
	assert_bool((now[1] as Dictionary).has("printed_range")).is_false()


func test_strafing_weapons_fire_only_through_their_own_list() -> void:
	var ws := [_w("Wing", 6, 2, 1, ["Strafing"]), _w("Wing", 6, 2, 1, ["Strafing"]), _w("Gun", 24, 1, 1, [])]
	assert_array(AiShooting.profiles_in_range(ws, 0.0).map(func(p): return p["name"])).is_equal(["Gun"])
	var straf := AiShooting.strafing_profiles(ws)
	assert_int(straf.size()).is_equal(2)
	assert_bool(bool(straf[0]["strafing"])).is_true()
	assert_int(int(straf[0]["range"])).is_equal(6)


func test_an_absent_field_reads_the_tables_fallback() -> void:
	var p := AiShooting.profiles_in_range([{"range_value": 12}], 0.0)
	assert_int(p.size()).is_equal(1)
	if p.size() != 1:
		return
	assert_str(str(p[0]["name"])).is_equal("Weapon")
	assert_int(int(p[0]["attacks"])).is_equal(1)
	assert_int(int(p[0]["count"])).is_equal(1)
	assert_array(p[0]["rules"]).is_empty()


func test_an_oprweapon_answers_like_its_dictionary_and_keeps_its_own_rule_array() -> void:
	var rules: Array[String] = ["AP(2)", "Rending"]
	var w := _obj("Rifle", 18, 2, 2, rules)
	var from_obj := AiShooting.profiles_in_range([w], 0.0)
	var typed: Array[String] = ["AP(2)", "Rending"]
	var from_dict := AiShooting.profiles_in_range([_w("Rifle", 18, 2, 2, typed)], 0.0)
	assert_str(var_to_str(from_obj)).is_equal(var_to_str(from_dict))
	assert_bool(is_same(from_obj[0]["rules"], w.special_rules)).is_true()


func test_the_rule_readers() -> void:
	var rules: Array[String] = ["AP(+2)", "Deadly(3)", "Rending Mark", " Bane "]
	var w := _obj("Rifle", 18, 2, 2, rules)
	assert_int(AiShooting._ap_of(w)).is_equal(2)
	assert_int(AiShooting._rating_of(w, "Deadly")).is_equal(3)
	assert_int(AiShooting._rating_of(w, "Blast")).is_equal(0)
	assert_bool(AiShooting._has_rule(w, "Rending")).is_false()
	assert_bool(AiShooting._has_rule(w, "Bane")).is_true()
	assert_bool(AiShooting._has_rule({"special_rules": ["Brace(2)"]}, "Brace")).is_true()
	assert_int(AiShooting._rating_of({"special_rules": ["Brace(2)"]}, "Brace")).is_equal(2)
	assert_bool(AiShooting._has_rule({}, "Brace")).is_false()


func test_a_units_typed_weapon_array_reads_like_an_untyped_one() -> void:
	var r1: Array[String] = ["AP(1)", "Assault"]
	var r2: Array[String] = ["Rending"]
	var r3: Array[String] = ["Strafing"]
	var typed: Array[OPRApiClient.OPRWeapon] = [_obj("Rifle", 18, 2, 2, r1), _obj("Blade", 0, 1, 1, r2),
		_obj("Wing", 6, 2, 1, r3)]
	var plain: Array = [typed[0], typed[1], typed[2]]
	var got := AiShooting.profiles_in_range(typed, 0.0)
	assert_int(got.size()).is_equal(1)
	assert_str(var_to_str(got)).is_equal(var_to_str(AiShooting.profiles_in_range(plain, 0.0)))
	assert_str(var_to_str(AiShooting.melee_profiles(typed))).is_equal(var_to_str(AiShooting.melee_profiles(plain)))
	assert_str(var_to_str(AiShooting.strafing_profiles(typed))).is_equal(
		var_to_str(AiShooting.strafing_profiles(plain)))
	assert_int(AiShooting.strafing_profiles(typed).size()).is_equal(1)
