extends GdUnitTestSuite
## Rules 3.6 wave, row SHO-17: the Guarded family's charge leg reads the shared 6" charge gate from
## EPOCH_73_V36 on (Guarded, Versatile Defense, Sturdy); below it the old over-9" reading stays.
## The shot leg keeps its over-9" gate at every epoch and is covered by the Rust twin. Here the
## Impact seam runs for real, with the tray and the save batch as the two probe seams.

class Probe extends "res://scripts/main.gd":
	var faces: Array = []
	var defense_seen := -1

	func _solo_tray_roll(_count: int, _target: int, _owner: String, _kind: String = "attack",
			_purpose: String = "") -> Array:
		return faces

	func _solo_resolve_saves(_striker: GameUnit, _defender: GameUnit, _weapon: String, _faces: Array,
			_hits: int, base_defense: int, _profile: Dictionary, _human: bool, _melee: bool,
			_deadly: bool = true, _charging: bool = false, _dist: float = -1.0,
			_solo: Dictionary = {}, _shooting: bool = false) -> int:
		defense_seen = base_defense
		return 0


var _epoch_before := 0


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before


## `rules` go on the unit's own special rules; the game system/faction are the shipped gf books the
## registry resolves the Guarded family through.
func _unit(name: String, models: int, rules: Array, faction: String = "blessed_sisters") -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "sho17_%s" % name
	u.unit_properties = {"player_id": 2, "name": name, "quality": 4, "defense": 4,
		"special_rules": rules, "game_system": "gf", "faction_folder": faction}
	for i in models:
		var m := ModelInstance.new()
		m.is_alive = true
		u.models.append(m)
	return u


func _log_text(main: Node) -> String:
	var text := ""
	for e in main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func test_the_guarded_charge_gate_is_six_inches_at_epoch_73_and_nine_below_it() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var main: Node = auto_free(preload("res://scripts/main.gd").new())
	assert_float(float(main._solo_guarded_charge_gate())) \
		.override_failure_message("rules 3.6: the shared 6\" charge gate").is_equal_approx(6.0, 1e-6)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_float(float(main._solo_guarded_charge_gate())) \
		.override_failure_message("below 73 the old over-9\" reading").is_equal_approx(9.0, 1e-6)
