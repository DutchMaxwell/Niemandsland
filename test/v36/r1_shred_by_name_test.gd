extends GdUnitTestSuite
## R-1 (A2): a weapon's own Shred and a differently named unit-level extra-wound rule (the Warbound family)
## are two rules and each pays its extra wounds; the table used to fold them into one flag. The case left
## runs the real `_solo_attack_groups` profile build; the save-flow cases went with the table save batch.

class Probe extends "res://scripts/main.gd":
	var faces: Array = []

	func _solo_tray_roll(_count: int, _target: int, _owner: String, _kind: String = "attack",
			_purpose: String = "") -> Array:
		return faces


const SHOTS := 60

var _epoch_before := 0


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before


func _unit(unit_name: String, weapons: Array, rules: Array = ["Warbound"], faction: String = "war_disciples") -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "r1shred_%s" % unit_name
	u.unit_properties = {"player_id": 2, "name": unit_name, "quality": 4, "defense": 4,
		"special_rules": rules, "game_system": "gf", "faction_folder": faction}
	var m := ModelInstance.new()
	m.is_alive = true
	u.models.append(m)
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wd in weapons:
		var d := wd as Dictionary
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str(d.get("name", "Gun"))
		w.range_value = int(d.get("range", 0))
		w.attacks = int(d.get("attacks", 1))
		w.count = 1
		var rs: Array[String] = []
		for r in d.get("rules", []):
			rs.append(str(r))
		w.special_rules = rs
		ws.append(w)
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = ws
	u.source_type = "opr"
	u.source_data = src
	return u


func _probe() -> Probe:
	var main: Probe = auto_free(Probe.new())
	main.battle_log = auto_free(BattleLog.new())
	main.faces = []
	for i in SHOTS:
		main.faces.append(1)
	return main


## The striker the cases share: a unit rule `rules` plus a rifle that prints Shred itself.
func _striker(rules: Array) -> GameUnit:
	return _unit("Shredders", [{"name": "Rifle", "range": 24, "attacks": 2, "rules": ["Shred"]}], rules)


func _profile(main: Probe, striker: GameUnit, dist_in: float, melee: bool = false) -> Dictionary:
	var groups: Array = main._solo_attack_groups(striker, 0.0 if melee else dist_in, melee, null)
	assert_int(groups.size()).override_failure_message("the table built no attack group").is_equal(1)
	if groups.is_empty():
		return {}
	var profiles: Array = (groups[0] as Dictionary).get("profiles", [])
	assert_int(profiles.size()).override_failure_message("the table built no profile").is_equal(1)
	if profiles.is_empty():
		return {}
	var prof := profiles[0] as Dictionary
	assert_bool(bool(prof.get("shred", false))) \
		.override_failure_message("fixture broken: no Shred reached the profile").is_true()
	return prof


## (a) RED on main: the profile build folds the weapon's own Shred into the unit grant and keeps no trace.
func test_the_profile_marks_a_weapons_own_shred_beside_the_unit_rule_name() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var prof := _profile(_probe(), _striker(["Warbound"]), 12.0)
	assert_bool(bool(prof.get("_shred_own", false))) \
		.override_failure_message("the profile does not say the weapon prints Shred itself").is_true()
	assert_str(str(prof.get("_shred_alias", ""))).is_equal("Warbound")
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var old := _profile(_probe(), _striker(["Warbound"]), 12.0)
	assert_bool(old.has("_shred_own")) \
		.override_failure_message("below rules 3.6 the profile must carry no own-Shred mark").is_false()
