extends GdUnitTestSuite
## Rules 3.6 wave, row SHO-18: the offensive Surge/Shred alias families (Brutal, Violent,
## Warbound, Ferocious and their siblings) fire only from a shot over 9". Below
## EPOCH_73_V36 the old unconditional read stays. The Rust twin covers the dice; here the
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
	u.unit_id = "sho18_%s" % name
	u.unit_properties = {"player_id": 2, "name": name, "quality": 4, "defense": 4,
		"special_rules": rules, "game_system": "gf", "faction_folder": faction}
	for i in models:
		var m := ModelInstance.new()
		m.is_alive = true
		u.models.append(m)
	return u


func _shred_wounds(epoch: int, dist_in: float) -> int:
	AiActRecorder.rules_epoch = epoch
	var main: Probe = auto_free(Probe.new())
	main.battle_log = auto_free(BattleLog.new())
	main.faces = [1]
	var striker := _unit("Warbound", 1, ["Warbound"])
	var target := _unit("Target", 1, [])
	var profile := {"shred": true, "_shred_alias": "Warbound", "range": 0, "rules": []}
	return await main._solo_save_batch(striker, target, "Warbound", 1, 4, 0, profile,
		false, false, true, false, {}, dist_in)


## The shared gate: a shot needs over 9", and 72 keeps the old read.
func test_the_family_gate_is_nine_inches_shooting_from_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var main: Node = auto_free(preload("res://scripts/main.gd").new())
	assert_bool(main._solo_alias_family_over(10.0)) \
		.override_failure_message("a 10\" shot clears the 9\" gate").is_true()
	assert_bool(main._solo_alias_family_over(7.0)) \
		.override_failure_message("a 7\" shot stays inside the 9\" gate").is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(main._solo_alias_family_over(7.0)) \
		.override_failure_message("below 73 the old unconditional read stays").is_true()


## RED on main: Warbound's Shred fires on a 10" shot and not on a 7" shot.
func test_warbound_shreds_over_nine_inches_shooting_and_not_inside_at_epoch_73() -> void:
	assert_int(await _shred_wounds(AiActRecorder.EPOCH_73_V36, 10.0)) \
		.override_failure_message("the 10\" shot shreds the failed save 1").is_equal(2)
	assert_int(await _shred_wounds(AiActRecorder.EPOCH_73_V36, 7.0)) \
		.override_failure_message("the 7\" shot keeps the bare wound").is_equal(1)
	assert_int(await _shred_wounds(AiActRecorder.EPOCH_72_PLAYTEST_RULES, 7.0)) \
		.override_failure_message("below 73 the 7\" shot still shreds").is_equal(2)
