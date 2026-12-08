extends GdUnitTestSuite
## E2E — S1-01 (wave-2 audit): Thrust ("When charging, gets +1 to hit rolls and AP(+1) in melee",
## GF/AoF v3.5.1 p.14) applied its +1 to hit on EVERY melee strike. The strike phase handed the weapon's
## Thrust flag to AiCombatMath.thrust_to_hit as `is_charging`, so the strike-back of a charged unit
## (charging = false) hit one better than the book says — and the rule was never logged.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## A striker whose OPR source carries one MELEE weapon (range 0) with the given weapon rules
## (mirrors _melee_armed in e2e_unstoppable_melee_test.gd).
func _melee_armed(pid: int, unit_name: String, pos: Vector3, weapon_rules: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [pos])
	(u.models[0] as ModelInstance).model_index = 0
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Lance"
	w.range_value = 0
	w.attacks = 2
	w.count = 1
	var rules: Array[String] = []
	for r in weapon_rules:
		rules.append(str(r))
	w.special_rules = rules
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = [w]
	u.source_type = "opr"
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _plain_foe() -> GameUnit:
	var foe := E2EBoot.make_unit(_main, 2, "Grunts", [Vector3(0.5 * INCH, 0, -0.5 * INCH),
		Vector3(0.5 * INCH, 0, 0.5 * INCH)])
	_main.opr_army_manager.game_units[foe.unit_id] = foe
	return foe


# ===== a Thrust GRANT (unit-level record) must reach the charge like the printed weapon rule =====

## The shape of an own-store grant record: `grants_rule` names the rule, the optional scope and
## beneficiary come from `extra`. The fixture guard proves the record really landed on the unit.
func _grant_thrust(u: GameUnit, extra: Dictionary = {}) -> void:
	var effect := {"grants_rule": "Thrust in Melee", "beneficiary": "", "scope": "", "duration": "round"}
	effect.merge(extra, true)
	_main._solo_record_spell_mod(u, "Lance Drill", effect)
	assert_array(u.unit_properties.get("spell_records", [])) \
		.override_failure_message("fixture: the grant record must be stored on the bearer") \
		.has_size(1)


func test_a_granted_thrust_reaches_a_melee_profile() -> void:
	var striker := _melee_armed(1, "Lancers", Vector3.ZERO, [])
	_grant_thrust(striker)
	var profile := {"range": 0, "rules": []}
	var bridged: Dictionary = _main._solo_bridge_granted_flags(striker, profile, null)
	assert_bool(bool(bridged.get("thrust", false))) \
		.override_failure_message("a live Thrust grant must set the thrust flag (bridged profile: %s)" % str(bridged)) \
		.is_true()
	assert_bool(profile.has("thrust")) \
		.override_failure_message("the bridge must work on a copy, never mutate the input profile") \
		.is_false()


func test_an_attackers_side_record_arms_no_thrust_on_the_bearer() -> void:
	var striker := _melee_armed(1, "Lancers", Vector3.ZERO, [])
	_grant_thrust(striker, {"beneficiary": "attackers"})
	var bridged: Dictionary = _main._solo_bridge_granted_flags(striker, {"range": 0, "rules": []}, null)
	assert_bool(bool(bridged.get("thrust", false))) \
		.override_failure_message("a record for whoever attacks the bearer is not the bearer's own Thrust (profile: %s)" % str(bridged)) \
		.is_false()


func test_a_shooting_scoped_thrust_grant_stays_out_of_a_melee_profile() -> void:
	var striker := _melee_armed(1, "Lancers", Vector3.ZERO, [])
	_grant_thrust(striker, {"scope": "shooting"})
	var bridged: Dictionary = _main._solo_bridge_granted_flags(striker, {"range": 0, "rules": []}, null)
	assert_bool(bool(bridged.get("thrust", false))) \
		.override_failure_message("a shooting-scoped grant must not arm a melee profile (profile: %s)" % str(bridged)) \
		.is_false()


func test_an_already_set_thrust_flag_and_no_grant_leave_the_profile_untouched() -> void:
	var striker := _melee_armed(1, "Lancers", Vector3.ZERO, [])
	var plain := {"range": 0, "rules": []}
	assert_bool(is_same(_main._solo_bridge_granted_flags(striker, plain, null), plain)) \
		.override_failure_message("no grant: the very same profile object must come back").is_true()
	_grant_thrust(striker)
	var printed := {"range": 0, "rules": [], "thrust": true}
	assert_bool(is_same(_main._solo_bridge_granted_flags(striker, printed, null), printed)) \
		.override_failure_message("flag already set: the very same profile object must come back").is_true()
