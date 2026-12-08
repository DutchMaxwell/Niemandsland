extends GdUnitTestSuite
## Rules 3.6 wave, row SHO-18b: the offensive Surge/Shred alias families fire only on a
## CHARGE from over 6"; below EPOCH_73_V36 the old unconditional read stays. A non-charging
## strike-back pays nothing from 73 (SHO-18b-fix). The Rust twin covers the dice; here the
## real _solo_hits and _solo_save_batch seams run with a fixed tray.

class Probe extends "res://scripts/main.gd":
	var faces: Array = []

	func _solo_tray_roll(_count: int, _target: int, _owner: String, _kind: String = "attack",
			_purpose: String = "") -> Array:
		return faces


var _epoch_before := 0


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before


func _unit(name: String, models: int, rules: Array, faction: String = "war_disciples") -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "sho18b_%s" % name
	u.unit_properties = {"player_id": 2, "name": name, "quality": 4, "defense": 4,
		"special_rules": rules, "game_system": "gf", "faction_folder": faction}
	for i in models:
		var m := ModelInstance.new()
		m.is_alive = true
		u.models.append(m)
	return u


func _shred_wounds(epoch: int, charge_in: float) -> int:
	AiActRecorder.rules_epoch = epoch
	var main: Probe = auto_free(Probe.new())
	main.battle_log = auto_free(BattleLog.new())
	main.faces = [1]
	var striker := _unit("Warbound", 1, ["Warbound"])
	var target := _unit("Target", 1, [])
	var profile := {"shred": true, "_shred_alias": "Warbound", "range": 0, "rules": []}
	return await main._solo_save_batch(striker, target, "Warbound", 1, 4, 0, profile,
		false, false, true, false, {}, -1.0, charge_in)


## The shared gate: a charge needs over 6", a non-charging strike-back pays nothing at 73.
func test_the_family_gate_is_six_inches_charging_from_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var main: Node = auto_free(preload("res://scripts/main.gd").new())
	assert_bool(main._solo_alias_charge_over(true, 7.0)) \
		.override_failure_message("a 7\" charge clears the 6\" gate").is_true()
	assert_bool(main._solo_alias_charge_over(true, 3.0)) \
		.override_failure_message("a 3\" charge stays inside the 6\" gate").is_false()
	assert_bool(main._solo_alias_charge_over(false, 0.0)) \
		.override_failure_message("a non-charging strike-back pays nothing from 73").is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(main._solo_alias_charge_over(true, 3.0)) \
		.override_failure_message("below 73 the old unconditional read stays").is_true()


## RED on main: Warbound's Shred fires on a 7" charge and not on a 3" charge.
func test_warbound_shreds_over_six_inches_charging_and_not_inside_at_epoch_73() -> void:
	assert_int(await _shred_wounds(AiActRecorder.EPOCH_73_V36, 7.0)) \
		.override_failure_message("the 7\" charge shreds the failed save 1").is_equal(2)
	assert_int(await _shred_wounds(AiActRecorder.EPOCH_73_V36, 3.0)) \
		.override_failure_message("the 3\" charge keeps the bare wound").is_equal(1)
	assert_int(await _shred_wounds(AiActRecorder.EPOCH_72_PLAYTEST_RULES, 3.0)) \
		.override_failure_message("below 73 the 3\" charge still shreds").is_equal(2)
