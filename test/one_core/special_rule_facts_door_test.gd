extends GdUnitTestSuite
## The special-rule facts the table asks of the rules core (`CoreActivation` over `NmlCore`, the core's `unit::*`,
## `acts::climb_on` and `spell::draw_aura_tokens`): the joined-chain rule read (GF/AoF Core Rules 3.6.1 p.2 Hero:
## a joined hero is part of the unit), Flying ("May move through units and terrain..."), the AI climb from epoch 70,
## the teleport rule name, the once-per-game shot-feat latch (p.2 Limited "May only be used once per game") and the
## ordered Caster(X) helper token draw. Hashes-free constructed units, no board.

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0


func _core() -> Object:
	return ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _ca(method: String) -> bool:
	return CoreActivation.new().has_method(method)


func _call_ca(method: String, args: Array = []) -> Variant:
	return CoreActivation.new().callv(method, args)


func _unit(system: String, faction: String, rules: Array, grants: Array = []) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "u"
	u.unit_properties = {"player_id": 1, "name": "Unit", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": faction,
		"item_grants": {"Upgrade": grants} if not grants.is_empty() else {}}
	return u


func test_the_core_and_its_door_answer_every_special_rule_fact() -> void:
	var core := _core()
	assert_object(core).override_failure_message("NmlCore is missing").is_not_null()
	if core == null:
		return
	for m in ["climb_on", "flies_through_units", "rules_chain_has", "teleport_rule_name", "shot_feat_spent", "aura_token_draw"]:
		assert_bool(core.has_method(m)).override_failure_message("NmlCore.%s is missing" % m).is_true()
	for m in ["climb_on", "flies_through_units", "chain_has_special_rule", "teleport_rule_name", "shot_feat_spent", "draw_aura_tokens"]:
		assert_bool(_ca(m)).override_failure_message("CoreActivation.%s is missing" % m).is_true()


func test_chain_flying_and_climb_answer_the_table_rules_at_their_epochs() -> void:
	if not _ca("chain_has_special_rule") or not _ca("flies_through_units") or not _ca("climb_on"):
		assert_bool(false).override_failure_message("special-rule doors are missing").is_true()
		return
	var host := _unit("gf", "battle_brothers", ["Hero"])
	var hero := _unit("gf", "battle_brothers", ["Dangerous Terrain (spell)"])
	host.unit_properties["attached_heroes"] = [hero]
	assert_bool(bool(_call_ca("chain_has_special_rule", [host, "Dangerous Terrain"]))).is_true()
	assert_bool(bool(_call_ca("chain_has_special_rule", [_unit("gf", "battle_brothers", []), "Dangerous Terrain"]))).is_false()

	var flier := _unit("gf", "battle_brothers", ["Flying"])
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_75_TABLE_FIXES - 1
	assert_bool(bool(_call_ca("flies_through_units", [flier]))).override_failure_message("below 75").is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_75_TABLE_FIXES
	assert_bool(bool(_call_ca("flies_through_units", [flier]))).override_failure_message("from 75").is_true()
	assert_bool(bool(_call_ca("flies_through_units", [_unit("gf", "battle_brothers", ["Flying Aura"])]))).is_false()

	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_70_TRAY_EXACT - 1
	assert_bool(bool(_call_ca("climb_on"))).override_failure_message("below 70").is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_70_TRAY_EXACT
	assert_bool(bool(_call_ca("climb_on"))).override_failure_message("from 70").is_true()


func test_teleport_name_and_spent_shot_feat_ask_the_core() -> void:
	if not _ca("teleport_rule_name") or not _ca("shot_feat_spent"):
		assert_bool(false).override_failure_message("special-rule doors are missing").is_true()
		return
	assert_str(str(_call_ca("teleport_rule_name", [_unit("gf", "daemons_of_change", ["Teleport"])]))).is_equal("Teleport")
	assert_str(str(_call_ca("teleport_rule_name", [_unit("aof", "ghostly_undead", ["Ethereal"])]))).is_equal("Ethereal")
	assert_str(str(_call_ca("teleport_rule_name", [_unit("gf", "battle_brothers", ["Teleport"])]))).is_equal("")
	assert_str(str(_call_ca("teleport_rule_name", [_unit("gf", "battle_brothers", [])]))).is_equal("")

	var feat := _unit("gf", "battle_brothers", [])
	var entry := {"name": "Precision Feat", "params": {"uses_per_game": 1}}
	assert_bool(bool(_call_ca("shot_feat_spent", [feat, entry]))).override_failure_message("unspent").is_false()
	feat.unit_properties[SoloController.shot_feat_flag("Precision Feat")] = true
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	assert_bool(bool(_call_ca("shot_feat_spent", [feat, entry]))).override_failure_message("spent from 73").is_true()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(bool(_call_ca("shot_feat_spent", [feat, entry]))).override_failure_message("below 73").is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	assert_bool(bool(_call_ca("shot_feat_spent", [feat, {"name": "Precision Feat", "params": {}}]))) \
		.override_failure_message("no uses_per_game").is_false()


func test_aura_draw_keeps_order_and_the_moved_table_helpers_are_gone() -> void:
	if not _ca("draw_aura_tokens"):
		assert_bool(false).override_failure_message("aura draw door is missing").is_true()
		return
	var a := _unit("gf", "battle_brothers", [])
	var b := _unit("gf", "battle_brothers", [])
	var c := _unit("gf", "battle_brothers", [])
	var pool := [{"unit": a, "tokens": 1}, {"unit": b, "tokens": 2}, {"unit": c, "tokens": 2}]
	var paid: Array = _call_ca("draw_aura_tokens", [pool, 4])
	assert_array(paid.map(func(d: Dictionary) -> Array: return [(d["unit"] as GameUnit).unit_id, int(d["tokens"])])) \
		.is_equal([["u", 1], ["u", 2], ["u", 1]])
	assert_int(paid.size()).is_equal(3)

	var src := FileAccess.get_file_as_string("res://scripts/solo/solo_controller.gd")
	for fn in ["climb_on", "flies_through_units", "_chain_has_special_rule", "_draw_aura_tokens",
			"shot_feat_spent", "teleport_rule_name", "unit_carries_rule"]:
		assert_bool(src.contains("func %s(" % fn)).override_failure_message("%s still in solo_controller.gd" % fn).is_false()
