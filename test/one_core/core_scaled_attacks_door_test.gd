extends GdUnitTestSuite
## Core door proof for `SoloController.scaled_attacks_report` -> `NmlCore.combat_scaled_attacks_report`
## (`sim::count_living_bearers` + `sim::bearer_scaled_attacks_report`): per-copy division, duplicate
## weapon names keyed by (name, per_copy), sighted cap, default count, missing-loadout ratio fallback
## vs zero living bearers, explicit silence causes, and the dead-weapon honesty alarm.

var _alarms: Array = []


func before_test() -> void:
	_alarms.clear()
	SoloController.honesty_sink = func(tag: String, detail: String) -> void:
		_alarms.append({"tag": tag, "detail": detail})


func after_test() -> void:
	SoloController.honesty_sink = Callable()
	_alarms.clear()


func _unit_with_loadouts(unit_name: String, per_model_weapons: Array) -> GameUnit:
	var gu: GameUnit = auto_free(GameUnit.new())
	gu.unit_id = unit_name.to_lower().replace(" ", "_")
	gu.unit_properties = {"player_id": 1, "name": unit_name}
	for ws in per_model_weapons:
		var mi := ModelInstance.new()
		mi.is_alive = true
		mi.unit = gu
		mi.properties = {"weapons": ws} if ws != null else {}
		gu.models.append(mi)
	return gu


func test_duplicate_weapon_names_split_report_and_alarm_by_per_copy_attacks() -> void:
	var bash_a2 := {"name": "Bash", "attacks": 2}
	var bash_a1 := {"name": "Bash", "attacks": 1}
	var gu := _unit_with_loadouts("Storm Ogres", [[bash_a2], [], [], [], [bash_a1], [bash_a1]])
	(gu.models[0] as ModelInstance).is_alive = false
	var dead_a2 := SoloController.scaled_attacks_report(gu, {"name": "Bash", "attacks": 2, "count": 1}, 5, 6)
	assert_int(int(dead_a2["attacks"])).is_equal(0)
	assert_str(str(dead_a2["silent"])).is_equal("no living bearers")
	assert_int(_alarms.size()).is_equal(1)
	assert_str(str(_alarms[0]["tag"])).is_equal("dead-weapon volley")
	assert_str(str(_alarms[0]["detail"])).contains("Storm Ogres").contains("'Bash'")
	_alarms.clear()
	var live_a1 := SoloController.scaled_attacks_report(gu, {"name": "Bash", "attacks": 2, "count": 2}, 5, 6)
	assert_int(int(live_a1["attacks"])).is_equal(2)
	assert_str(str(live_a1["silent"])).is_equal("")
	assert_int(_alarms.size()).is_equal(0)
	# Sighted cap binds when fewer models can see than living bearers.
	var capped := SoloController.scaled_attacks_report(gu, {"name": "Bash", "attacks": 2, "count": 2}, 1, 6)
	assert_int(int(capped["attacks"])).is_equal(1)
	assert_str(str(capped["silent"])).is_equal("")


func test_missing_loadout_falls_back_to_ratio_without_dead_weapon_alarm() -> void:
	var bare := _unit_with_loadouts("Bare Squad", [null, null, null])
	# Missing count defaults to 1 (< max_models 3), so missing loadout must take the ratio path, not zero bearers.
	var rep := SoloController.scaled_attacks_report(bare, {"name": "Plasma", "attacks": 6}, 2, 3)
	assert_int(int(rep["attacks"])).is_equal(4)
	assert_str(str(rep["silent"])).is_equal("")
	assert_int(_alarms.size()).is_equal(0)
	# Empty weapon name also falls back to ratio without alarming even when models have loadouts.
	var loaded := _unit_with_loadouts("Loaded Squad", [[{"name": "Rifle", "attacks": 1}], [{"name": "Rifle", "attacks": 1}]])
	var unnamed := SoloController.scaled_attacks_report(loaded, {"name": "", "attacks": 4, "count": 1}, 1, 2)
	assert_int(int(unnamed["attacks"])).is_equal(2)
	assert_str(str(unnamed["silent"])).is_equal("")
	assert_int(_alarms.size()).is_equal(0)
	# Null member falls back to ratio without crashing or alarming.
	var null_rep := SoloController.scaled_attacks_report(null, {"name": "Plasma", "attacks": 4, "count": 1}, 1, 2)
	assert_int(int(null_rep["attacks"])).is_equal(2)
	assert_str(str(null_rep["silent"])).is_equal("")
	assert_int(_alarms.size()).is_equal(0)


func test_no_sight_and_zero_attacks_preserve_silence_precedence_and_alarm_rules() -> void:
	var gu := _unit_with_loadouts("Spec Squad", [
		[{"name": "Fusion", "attacks": 2}],
		[{"name": "Rifle", "attacks": 1}, {"name": "NullGun", "attacks": 0}],
		[{"name": "Rifle", "attacks": 1}],
	])
	# Living bearer with zero sight -> silent "no models in range or sight", NO dead-weapon alarm.
	var blind_spec := SoloController.scaled_attacks_report(gu, {"name": "Fusion", "attacks": 2, "count": 1}, 0, 3)
	assert_int(int(blind_spec["attacks"])).is_equal(0)
	assert_str(str(blind_spec["silent"])).is_equal("no models in range or sight")
	assert_int(_alarms.size()).is_equal(0)
	# Living bearer with zero per-copy attacks and sight > 0 -> silent "no attacks", NO alarm.
	var zero_per_copy := SoloController.scaled_attacks_report(gu, {"name": "NullGun", "attacks": 1, "count": 2}, 2, 3)
	assert_int(int(zero_per_copy["attacks"])).is_equal(0)
	assert_str(str(zero_per_copy["silent"])).is_equal("no attacks")
	assert_int(_alarms.size()).is_equal(0)
	# Ratio path with zero attacks and sight > 0 -> silent "no attacks", NO alarm.
	var zero_ratio := SoloController.scaled_attacks_report(gu, {"name": "Rifle", "attacks": 0, "count": 3}, 2, 3)
	assert_int(int(zero_ratio["attacks"])).is_equal(0)
	assert_str(str(zero_ratio["silent"])).is_equal("no attacks")
	assert_int(_alarms.size()).is_equal(0)
	# Dead specialist even with sighted == 0 -> "no living bearers" takes precedence and fires alarm.
	(gu.models[0] as ModelInstance).is_alive = false
	var dead_blind := SoloController.scaled_attacks_report(gu, {"name": "Fusion", "attacks": 2, "count": 1}, 0, 3)
	assert_int(int(dead_blind["attacks"])).is_equal(0)
	assert_str(str(dead_blind["silent"])).is_equal("no living bearers")
	assert_int(_alarms.size()).is_equal(1)
	assert_str(str(_alarms[0]["tag"])).is_equal("dead-weapon volley")


func test_direct_core_door_matches_all_silence_codes_and_ratio_fallback() -> void:
	var core: Object = CoreActivation.rules_core()
	var dead: Dictionary = core.combat_scaled_attacks_report(2, 1, 2, 3, "Fusion", true, PackedStringArray(["Rifle"]), PackedInt64Array([1]))
	assert_int(int(dead["attacks"])).is_equal(0)
	assert_str(str(dead["silence"])).is_equal("no_living_bearers")
	var miss: Dictionary = core.combat_scaled_attacks_report(4, 1, 1, 2, "Fusion", false, PackedStringArray(), PackedInt64Array())
	assert_int(int(miss["attacks"])).is_equal(2)
	assert_str(str(miss["silence"])).is_equal("")
	var blind: Dictionary = core.combat_scaled_attacks_report(4, 2, 0, 5, "Fusion", true, PackedStringArray(["Fusion"]), PackedInt64Array([2]))
	assert_int(int(blind["attacks"])).is_equal(0)
	assert_str(str(blind["silence"])).is_equal("no_sighted")
	var zero_atk: Dictionary = core.combat_scaled_attacks_report(0, 3, 2, 3, "Rifle", false, PackedStringArray(), PackedInt64Array())
	assert_int(int(zero_atk["attacks"])).is_equal(0)
	assert_str(str(zero_atk["silence"])).is_equal("no_attacks")
