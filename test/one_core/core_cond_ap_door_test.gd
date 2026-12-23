extends GdUnitTestSuite
## Code Red d1 PR 3: the AI estimate's conditional AP (Shatter, Tear, Slayer, Disintegrate, Piercing Hunter, ...) comes
## from the rules core. The specs are the core's own stamp (`NmlCore.combat_cond_ap_stamp`, `UnitStatic::build_for`),
## the bonus and the re-roll window's target test are `combat::conditional_ap_bonus_vs` and `combat::cond_met`
## (`combat_conditional_ap_bonus`, `combat_cond_met`), not the deleted AiCombatMath / AiEv twins.
## PARITY_ROWS hold the answers the deleted `AiCombatMath.conditional_ap_bonus` gave on origin/main, in the spelling the
## core stamps (from EPOCH_73_V36 the Slayer gate is `hold_or_charge`); every row must give the same number. CORE_ROWS
## are the shapes where the old twin priced differently and the core's answer now stands (the lead's ruling).

var core: Object
var _epoch: int


func before_test() -> void:
	core = CoreActivation.rules_core()
	_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiEv.core = core
	AiActRecorder.rules_epoch = _epoch


## [spec, tough, defense, charging, dist_in, melee, target, the twin's answer]
const PARITY_ROWS := [
	# Piercing Hunter: shooting from over 9" only; an unknown distance (-1) stays shut.
	[{"ap_bonus": 1, "condition": "ranged_over", "over_in": 9.0}, 1, 4, false, 12.0, false, {}, 1],
	[{"ap_bonus": 1, "condition": "ranged_over", "over_in": 9.0}, 1, 4, false, 8.0, false, {}, 0],
	[{"ap_bonus": 1, "condition": "ranged_over", "over_in": 9.0}, 1, 4, false, 12.0, true, {}, 0],
	[{"ap_bonus": 1, "condition": "ranged_over", "over_in": 9.0}, 1, 4, false, -1.0, false, {}, 0],
	# Slayer from EPOCH_73_V36: vs Tough(3)+, on a Hold shot or a charge.
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "hold_or_charge", "over_in": 9.0}, 3, 4, false, 12.0, false, {"held": true}, 2],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "hold_or_charge", "over_in": 9.0}, 3, 4, false, 12.0, false, {}, 0],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "hold_or_charge", "over_in": 9.0}, 3, 4, true, -1.0, true, {}, 2],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "hold_or_charge", "over_in": 9.0}, 3, 4, false, 6.0, false, {"held": true}, 2],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "hold_or_charge", "over_in": 9.0}, 1, 4, false, 12.0, false, {"held": true}, 0],
	# Point-Blank Piercing: within 12" inclusive; unknown distance, melee and an unstamped cap stay shut.
	[{"ap_bonus": 1, "condition": "ranged_within", "within_in": 12.0}, 1, 4, false, 8.0, false, {}, 1],
	[{"ap_bonus": 1, "condition": "ranged_within", "within_in": 12.0}, 1, 4, false, 12.0, false, {}, 1],
	[{"ap_bonus": 1, "condition": "ranged_within", "within_in": 12.0}, 1, 4, false, 12.5, false, {}, 0],
	[{"ap_bonus": 1, "condition": "ranged_within", "within_in": 12.0}, 1, 4, false, -1.0, false, {}, 0],
	[{"ap_bonus": 1, "condition": "ranged_within", "within_in": 12.0}, 1, 4, false, 12.0, true, {}, 0],
	[{"ap_bonus": 1, "condition": "ranged_within"}, 1, 4, false, 6.0, false, {}, 0],
	# Target properties: Shatter / Tear (vs Tough), Melee Slayer (charge only), Disintegrate (vs good armour).
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3}, 3, 4, false, -1.0, false, {}, 2],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3}, 2, 4, false, -1.0, false, {}, 0],
	[{"ap_bonus": 4, "condition": "vs_tough_ge", "threshold": 9}, 9, 2, false, -1.0, false, {}, 4],
	[{"ap_bonus": 4, "condition": "vs_tough_ge", "threshold": 9}, 6, 2, false, -1.0, false, {}, 0],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "charge_only": true}, 3, 4, true, -1.0, false, {}, 2],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "charge_only": true}, 3, 4, false, -1.0, false, {}, 0],
	[{"ap_bonus": 2, "condition": "vs_armor", "threshold": 3}, 1, 3, false, -1.0, false, {}, 2],
	[{"ap_bonus": 2, "condition": "vs_armor", "threshold": 3}, 1, 4, false, -1.0, false, {}, 0],
	# Piercing Assault: charging only; no bonus / no params: inert.
	[{"ap_bonus": 1, "condition": "on_charge"}, 1, 5, true, -1.0, false, {}, 1],
	[{"ap_bonus": 1, "condition": "on_charge"}, 9, 2, false, -1.0, false, {}, 0],
	[{}, 9, 2, true, -1.0, false, {}, 0],
	# Rules 3.6 arms.
	[{"ap_bonus": 1, "condition": "def_5_6"}, 1, 5, false, -1.0, false, {}, 1],
	[{"ap_bonus": 1, "condition": "def_5_6"}, 1, 4, false, -1.0, false, {}, 0],
	[{"ap_bonus": 1, "condition": "def_4_6"}, 1, 4, false, -1.0, false, {}, 1],
	[{"ap_bonus": 2, "condition": "over_half_range"}, 1, 5, false, 13.0, false, {"weapon_range_in": 24.0}, 2],
	[{"ap_bonus": 2, "condition": "over_half_range"}, 1, 5, false, 12.0, false, {"weapon_range_in": 24.0}, 0],
	[{"ap_bonus": 1, "condition": "above_half_strength"}, 1, 5, false, -1.0, false, {"above_half_strength": true}, 1],
	[{"ap_bonus": 1, "condition": "above_half_strength"}, 1, 5, false, -1.0, false, {}, 0],
	[{"ap_bonus": 1, "condition": "shaken_or_fatigued"}, 1, 5, false, -1.0, false, {"shaken_or_fatigued": true}, 1],
	[{"ap_bonus": 1, "condition": "near_terrain"}, 1, 5, false, -1.0, false, {"near_terrain": true}, 1],
	[{"ap_bonus": 1, "condition": "closest"}, 1, 5, false, 12.0, false, {"attacker_closest": true}, 1],
	[{"ap_bonus": 1, "condition": "closest"}, 1, 5, false, 0.0, true, {"attacker_closest": true}, 0],
	[{"ap_bonus": 1, "condition": "closest"}, 1, 5, true, 0.0, true, {"attacker_closest": true}, 1],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "ranged_over", "over_in": 9.0}, 1, 4, false, 12.0, false, {}, 0],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "ranged_over", "over_in": 9.0}, 3, 4, false, 12.0, false, {}, 2],
	[{"ap_bonus": 1, "condition": "always"}, 1, 4, false, -1.0, true, {}, 1],
	[{"ap_bonus": 1, "condition": "ranged_over", "over_in": -1.0}, 1, 4, false, 0.0, false, {}, 1],
	[{"ap_bonus": 1, "condition": "ranged_over", "over_in": -1.0}, 1, 4, false, -1.0, false, {}, 0]]

## [spec, tough, defense, charging, dist_in, melee, target, the core's answer, the twin's answer]: the shapes the twin
## priced on its own: it skipped a `ranged_over` gate beside a condition (exactly 9" and melee went through; the core
## reads the gate), and its raw `in_melee` / `ranged` arms are not core conditions: the core states those rules through named
## stamps (Piercing Fighter: `always` on the melee profiles; Piercing Shooter: `ranged_over` from -1"). The stamp door
## below pins the rest: the core keeps a gate-only Ranged Slayer entry's Tough(3), which the twin's stamp dropped.
const CORE_ROWS := [
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "ranged_over", "over_in": 9.0}, 3, 4, false, 9.0, false, {}, 0, 2],
	[{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "gate": "ranged_over", "over_in": 9.0}, 3, 4, false, 12.0, true, {}, 0, 2],
	[{"ap_bonus": 1, "condition": "in_melee"}, 1, 4, false, -1.0, true, {}, 0, 1],
	[{"ap_bonus": 1, "condition": "ranged"}, 1, 4, false, 8.0, false, {}, 0, 1]]


func _bonus(r: Array) -> int:
	return int(core.combat_conditional_ap_bonus(r[0], r[1], r[2], r[3], r[4], r[5], r[6]))


func test_the_bonus_door_gives_the_twins_answer() -> void:
	for r: Array in PARITY_ROWS:
		assert_int(_bonus(r)).override_failure_message("row %s" % [r]).is_equal(r[7])


func test_the_bonus_door_gives_the_cores_answer_where_the_twin_priced_its_own() -> void:
	for r: Array in CORE_ROWS:
		assert_int(_bonus(r)).override_failure_message("row %s" % [r]).is_equal(r[7])


func test_the_reroll_window_door_is_the_cores_target_test() -> void:
	assert_bool(core.combat_cond_met("def_5_6", 0, 1, 5, false, -1.0, false, {})).is_true()
	assert_bool(core.combat_cond_met("def_5_6", 0, 1, 4, false, -1.0, false, {})).is_false()
	assert_bool(core.combat_cond_met("over_half_range", 0, 1, 4, false, 13.0, false, {"weapon_range_in": 24.0})).is_true()
	assert_bool(core.combat_cond_met("over_half_range", 0, 1, 4, false, 10.0, false, {"weapon_range_in": 24.0})).is_false()
	assert_bool(core.combat_cond_met("vs_tough_ge", 3, 3, 4, false, -1.0, false, {})).is_true()
	assert_bool(core.combat_cond_met("vs_tough_ge", 3, 2, 4, false, -1.0, false, {})).is_false()
	assert_bool(core.combat_cond_met("shaken_or_fatigued", 0, 1, 4, false, -1.0, false, {"shaken_or_fatigued": true})).is_true()
	assert_bool(core.combat_cond_met("", 0, 9, 2, true, 12.0, false, {})).is_false()


func _unit(faction: String, rules: Array, system := "gf") -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "condap_%s" % faction
	u.unit_properties = {"player_id": 2, "name": "U", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": faction}
	var m := ModelInstance.new()
	m.is_alive = true
	m.wounds_max = 1
	m.wounds_current = 1
	u.models.append(m)
	return u


func _profile(name: String, range_in: int, rules: Array) -> Dictionary:
	return {"name": name, "attacks": 4, "count": 1, "ap": 0, "range": range_in, "rules": rules}


func _stamp(u: GameUnit, profiles: Array) -> Array:
	core.combat_cond_ap_stamp(BattleSim._unit_profile(u), profiles, AiActRecorder.rules_epoch)
	return profiles


func test_the_stamp_door_marks_the_weapon_that_carries_the_rule() -> void:
	var profs := _stamp(_unit("blood_prime_brothers", []), [_profile("Rifle", 24, ["Shatter"]), _profile("Pistol", 12, [])])
	var specs: Array = (profs[0] as Dictionary).get("cond_ap", [])
	assert_int(specs.size()).is_equal(1)
	if specs.size() != 1:
		return
	assert_int(int((specs[0] as Dictionary).get("ap_bonus", 0))).is_equal(2)
	assert_str(str((specs[0] as Dictionary).get("condition", ""))).is_equal("vs_tough_ge")
	assert_int(int((specs[0] as Dictionary).get("threshold", 0))).is_equal(3)
	assert_bool((profs[1] as Dictionary).has("cond_ap")).is_false()


func test_the_stamp_door_gives_ranged_slayer_its_tough_gate_on_shots_only() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS - 1   # below it "over 9in" replays
	var profs := _stamp(_unit("dao_union", ["Ranged Slayer"]), [_profile("Rifle", 24, []), _profile("Blade", 0, [])])
	var specs: Array = (profs[0] as Dictionary).get("cond_ap", [])
	assert_int(specs.size()).is_equal(1)
	if specs.size() != 1:
		return
	var spec := specs[0] as Dictionary
	assert_int(int(spec.get("ap_bonus", 0))).is_equal(2)
	assert_str(str(spec.get("gate", ""))).is_equal("ranged_over")
	assert_int(int(core.combat_conditional_ap_bonus(spec, 3, 4, false, 12.0, false, {}))).is_equal(2)
	assert_int(int(core.combat_conditional_ap_bonus(spec, 1, 4, false, 12.0, false, {}))).is_equal(0)
	assert_bool((profs[1] as Dictionary).has("cond_ap")).is_false()
	# Army books 3.6.1: "when using Hold actions and shooting", at any distance.
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS
	var now := _stamp(_unit("dao_union", ["Ranged Slayer"]), [_profile("Rifle", 24, []), _profile("Blade", 0, [])])
	assert_str(str(((now[0] as Dictionary).get("cond_ap", [{}])[0] as Dictionary).get("gate", ""))).is_equal("hold_shot")
	assert_bool((now[1] as Dictionary).has("cond_ap")).is_false()


func test_the_stamp_door_prices_piercing_fighter_on_strikes_only() -> void:
	var profs := _stamp(_unit("battle_brothers", ["Piercing Fighter"]), [_profile("Rifle", 24, []), _profile("Blade", 0, [])])
	var melee_ap := 0
	for c in (profs[1] as Dictionary).get("cond_ap", []):
		melee_ap += int(core.combat_conditional_ap_bonus(c, 1, 4, false, 0.0, true, {}))
	var shot_ap := 0
	for c in (profs[0] as Dictionary).get("cond_ap", []):
		shot_ap += int(core.combat_conditional_ap_bonus(c, 1, 4, false, 12.0, false, {}))
	assert_int(melee_ap).is_equal(1)
	assert_int(shot_ap).is_equal(0)


func test_the_stamp_door_carries_the_on6_ap() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var profs := _stamp(_unit("robot_legions", []), [_profile("Gauss", 24, ["Shatter"])])
	assert_int(int((profs[0] as Dictionary).get("on6_ap", 0))).is_equal(3)
	assert_bool((profs[0] as Dictionary).has("cond_ap")).is_false()


## Snapshot pins of profile_ev with a stamped spec (origin/main's answers for the shapes the core prices the same way).
func test_the_estimate_prices_the_stamped_spec_as_before() -> void:
	var shatter := {"attacks": 10, "range": 24, "ap": 0, "cond_ap": [{"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3}]}
	var plain := {"attacks": 10, "range": 24, "ap": 0}
	var tough := {"defense": 3, "tough": 3, "models": 5}
	assert_float(AiEv.profile_ev(shatter, {"quality": 4}, tough, 12.0, false)).is_equal_approx(3.3333333333333335, 1e-12)
	assert_float(AiEv.profile_ev(plain, {"quality": 4}, tough, 12.0, false)).is_equal_approx(1.6666666666666667, 1e-12)
	var hunter := {"attacks": 10, "range": 24, "ap": 0, "cond_ap": [{"ap_bonus": 1, "condition": "ranged_over", "over_in": 9.0}]}
	assert_float(AiEv.profile_ev(hunter, {"quality": 4}, tough, 12.0, false)).is_equal_approx(2.5, 1e-12)
	assert_float(AiEv.profile_ev(hunter, {"quality": 4}, tough, 6.0, false)).is_equal_approx(1.6666666666666667, 1e-12)
