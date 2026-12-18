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


func test_parry_alias_gate_and_bane_doors_answer_from_the_core() -> void:
	var core := _core()
	assert_float(core.estimate_parry_cancels({"parry_dice": 1, "models": 2}, 100.0, E73)).is_equal_approx(2.0 / 6.0, 0.000001)
	assert_float(core.estimate_parry_cancels({"parry_dice": 1, "models": 2}, 100.0, E72)).is_equal_approx(0.0, 0.000001)
	assert_bool(core.estimate_alias_gate_fires(false, 9.0, E73)).is_false()
	assert_bool(core.estimate_alias_gate_fires(false, 9.001, E73)).is_true()
	assert_bool(core.estimate_alias_gate_fires(true, 6.0, E73)).is_false()
	assert_bool(core.estimate_alias_gate_fires(false, 0.0, E72)).is_true()
	var profile := {"range": 12, "bane_condition": {"condition": "above_half_strength", "threshold": 0}}
	assert_bool(core.estimate_bane_applies(profile, 3, 5, 7.0, false, {"above_half_strength": true})).is_true()
	assert_bool(core.estimate_bane_applies(profile, 3, 5, 7.0, false, {})).is_false()
	assert_bool(core.estimate_bane_applies({"range": 12, "bane": true}, 3, 5, 7.0, false, {})).is_true()


func test_ai_ev_gates_are_thin_core_callers() -> void:
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = E73
	assert_float(AiEv._parry_cancels({"parry_dice": 2, "models": 3}, 4.0)).is_equal_approx(2.0 / 3.0, 0.000001)
	assert_bool(AiEv._alias_gate_fires(false, 9.5)).is_true()
	assert_bool(AiEv.bane_applies({"range": 12, "bane_condition": {"condition": "near_terrain", "threshold": 0}},
		3, 5, 7.0, false, {"near_terrain": true})).is_true()
	AiActRecorder.rules_epoch = epoch0


func test_stamp_alias_doors_mutate_the_profile_and_keep_other_fields() -> void:
	var core := _core()
	var entries := {
		"Reap": {"primitive": "Bane", "params": {"reroll_save_sixes": true,
			"condition": "shaken_or_fatigued", "threshold": 0, "reroll_save_low": 5, "over_in": 0}},
		"Anti-Cover": {"primitive": "Indirect", "params": {"cover_only": true, "ignores_cover": true}},
	}
	var read := func(n: String) -> Dictionary: return entries.get(n, {})
	var profile := {"range": 24, "bane": false, "bypass_regen": false, "rules": ["Reap"], "untouched": 7}
	core.estimate_stamp_weapon_bane_alias(profile, E73, read)
	assert_bool(profile["bane"]).is_true()
	assert_str(str(profile["bane_alias"])).is_equal("Reap")
	assert_dict(profile["bane_condition"]).is_equal({"condition": "shaken_or_fatigued", "threshold": 0})
	assert_int(int(profile["bane_low"])).is_equal(5)
	assert_float(float(profile["bane_over_in"])).is_equal_approx(-1.0, 0.0001)
	assert_int(int(profile["untouched"])).is_equal(7)
	var cover := {"range": 24, "rules": ["Anti-Cover"], "bane": false}
	core.estimate_stamp_map_cover_regen(cover, {"special_rules": [], "item_grants": [], "alive": 1}, read)
	assert_bool(cover["ignores_cover"]).is_true()
	assert_str(str(cover["cover_rule"])).is_equal("Anti-Cover")
	assert_bool(cover["bane"]).is_false()


func test_ai_ev_stamp_helpers_are_thin_core_callers() -> void:
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = E73
	var u := GameUnit.new()
	u.unit_properties = {"game_system": "gf", "faction_folder": "rebel_guerrillas",
		"special_rules": [], "item_grants": {}}
	u.models.append(ModelInstance.new())
	var p := {"range": 24, "bane": false, "rules": ["Reap"]}
	AiEv._stamp_weapon_bane_alias(p, u)
	assert_str(str(p.get("bane_alias", ""))).is_equal("Reap")
	var cover := {"range": 24, "rules": ["Anti-Cover"], "bane": false}
	AiEv._stamp_map_cover_regen(cover, u)
	assert_bool(cover.get("ignores_cover", false)).is_true()
	AiActRecorder.rules_epoch = epoch0


func test_stamp_profile_basics_door_stamps_the_leading_facets() -> void:
	var core := _core()
	var entries := {
		"Takedown": {"primitive": "Takedown", "params": {}},
		"Versatile Expert": {"primitive": "Versatile Attack", "params": {"no_gate_v36": true}},
	}
	var read := func(n: String) -> Dictionary: return entries.get(n, {})
	var view := {"special_rules": ["Takedown", "Versatile Expert", "Ferocious"],
		"item_grants": [], "alive": 2}
	var profiles := [
		{"range": 24, "destructive": true, "rules": []},
		{"range": 0, "rules": []},
	]
	core.estimate_stamp_profile_basics(view, profiles, E73, true, read)
	assert_bool(profiles[0].has("destructive")).is_false()
	assert_bool(profiles[0]["takedown"]).is_true()
	assert_array(profiles[0]["rules"]).is_equal(["Takedown"])
	assert_bool(profiles[0]["versatile_attack"]).is_true()
	assert_bool(profiles[0]["versatile_no_gate"]).is_true()
	assert_bool(profiles[1]["surge"]).is_true()
	assert_bool(profiles[1]["surge_alias"]).is_true()
	assert_bool(profiles[1]["takedown"]).is_true()


func test_stamp_profile_surge_door_stamps_the_surge_family() -> void:
	var core := _core()
	var entries := {
		"Devout": {"primitive": "Surge", "params": {"bonus_hits_per_six": 1}},
		"Enhanced Devout": {"primitive": "Surge", "params": {"upgrades": "Devout", "over_in": 0}},
	}
	var read := func(n: String) -> Dictionary: return entries.get(n, {})
	var view := {"special_rules": ["Devout", "Enhanced Devout"], "item_grants": [], "alive": 1}
	var profiles := [{"range": 24, "attacks": 4, "rules": []}]
	core.estimate_stamp_profile_surge(view, profiles, E73, read)
	assert_bool(profiles[0]["surge"]).is_true()
	assert_bool(profiles[0]["surge_alias"]).is_true()
	assert_int(int(profiles[0]["bonus_hits_per_six"])).is_equal(1)
	assert_int(int(profiles[0]["surge_low"])).is_equal(6)
	assert_float(float(profiles[0]["surge_over_in"])).is_equal_approx(-1.0, 0.0001)


func test_stamp_profile_tail_door_stamps_the_remaining_sergeant_passes() -> void:
	var core := _core()
	var entries := {
		"Sergeant": {"primitive": "Sergeant", "params": {"ap_bonus": 1}},
		"Rending in Melee": {"primitive": "Rending", "params": {"melee_only": true}},
	}
	var read := func(n: String) -> Dictionary: return entries.get(n, {})
	var view := {"special_rules": ["Rending in Melee", "Sergeant"], "item_grants": [], "alive": 5, "book_empty": false}
	var profiles := [{"range": 0, "attacks": 5, "rules": []}]
	core.estimate_stamp_profile_tail(view, profiles, E72, read)
	assert_bool(profiles[0]["rending"]).is_true()
	assert_int(int(profiles[0]["sergeant_attacks"])).is_equal(1)
