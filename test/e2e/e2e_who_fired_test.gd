extends GdUnitTestSuite
## In a joined unit the rules core notes which member fired: only he has the step after his own shot (Harassing, AoF army book v3.6.1;
## Hit & Run, GF army book v3.6.1). The table keeps that note, hands it back with every question, sends it and saves it.
## Real: the main scene, the card's Activate and End, the shot, the core's answer for each member, the wire, the Load dialog's file.

const SAVE := "user://who_fired.nml"

var _t: SkirmishTable
var _squad: GameUnit
var _hero: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## Squad and Hero stand 12" from the enemy, one of them with a gun that reaches him. [squad, Hero] each time.
func test_the_note_stays_with_who_fired(seat: String, sys: String, rule: String, faction: String, hero_fires: bool, epoch: int, test_parameters := [
		["H", "gf", "Hit & Run", "custodian_brothers", true, 249], ["O", "aof", "Harassing", "dark_elves", false, 249],
		["S", "aof", "Harassing", "dark_elves", true, 249], ["H", "gf", "Hit & Run", "custodian_brothers", true, 248]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(epoch)
	var gun := func(far: bool) -> Dictionary: return {"name": "Rifle", "range_in": 24 if far else 6, "attacks": 4, "count": 1, "rules": []}
	_squad = _t.unit(sys, 1, "Squad", 1, 9, 0.0, 0.0, gun.call(not hero_fires), [rule])
	_hero = _t.unit(sys, 1, "Captain", 1, 3, 0.0, 1.5, gun.call(hero_fires), [rule])
	for u: GameUnit in [_squad, _hero]:
		u.unit_properties["faction_folder"] = faction
	EquipmentDistributor.attach_hero_to_unit(_hero, _squad)
	var guard := _t.unit(sys, 2, "Guard", 1, 18, 12.0, 0.0)
	_t.unit(sys, 1, "Spare", 1, 3, -16.0, 10.0)
	_stand_as_spawned()
	var splits := CoreActivation.stamp_splits
	assert_bool(await _t.start(_squad)).override_failure_message(_said()).is_true()
	await _t.shoot(_squad, guard)
	assert_int(int(_squad.unit_properties.get("shot_round", -1))).override_failure_message("no shot:\n" + _said()).is_equal(1)
	assert_int(CoreActivation.stamp_splits).override_failure_message("the table takes the core's note for an error").is_equal(splits)
	var fired := [not hero_fires, hero_fires].map(func(yes: bool) -> int: return 1 if yes and epoch == 249 else -1)
	assert_array(_marks()).override_failure_message(_said()).is_equal(fired)
	var may := [rule, rule] if epoch < 249 else [rule if not hero_fires else "", rule if hero_fires else ""]
	assert_array(_may_step()).override_failure_message(_said()).is_equal(may)
	if seat == "O":   # the other table writes down what this one sent
		var shooter := _hero if hero_fires else _squad
		assert_array(_t.net.replay_on_host(shooter, ["fired_round"])).is_equal(["fired_round"])
		assert_array(_marks()).is_equal(fired)
	if seat == "S":
		return   # the computer has answered by now
	if CoreActivation.last_move_open(_squad):
		assert_bool(await _t.press(_squad, "End activation")).is_true()
	await _t.runner.simulate_frames(5)
	await _save_and_load()
	assert_array(_marks()).override_failure_message("after a load").is_equal(fired)
	assert_array(_may_step()).override_failure_message("after a load").is_equal(may)


func _said() -> String:
	return "\n".join(_t.lines)


func _marks() -> Array:
	return [_squad, _hero].map(func(u: GameUnit) -> int: return int(u.unit_properties.get("fired_round", -1)))


## The rule the core gives each of them for a step of 2" now, "" = none.
func _may_step() -> Array:
	return [_squad, _hero].map(func(u: GameUnit) -> String: return str(_t.main.hit_and_run_proposal(u, 2.0).get("rule", "no answer")))


## Only models that stand as spawned ones do are saved.
func _stand_as_spawned() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")


func _save_and_load() -> void:
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(10)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == "Squad":
			_squad = unit
		elif unit.get_name() == "Captain":
			_hero = unit
