extends GdUnitTestSuite
## A save in which the computer owes a reply is loaded: it plays it, also when the player has no unit left to activate.
## Real: the main scene, the file through the Load dialog's hand-over.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Loaded := preload("res://test/support/owed_activation_facade.gd")
const SAVE := "user://owed_activation.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _unit(called: String) -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == called)[0]


func test_the_owed_activation_is_played_after_a_load(player_done: bool, test_parameters := [[true], [false]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	var mine := _t.unit("gf", 1, "Mine", 1, 12, -8.0, 0.0, BLADE)
	mine.is_activated = player_done
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	_t.main.opr_army_manager.current_round = 2
	Loaded.set_pending_replies(_t.main, 1)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	Loaded.set_pending_replies(_t.main, 0)
	var said := _t.lines.size()
	await SoloHarness.load_file(_t.main, SAVE)
	# The computer's line, not the unit's flag: with nobody left the round ends at once and clears the flag.
	var played := func() -> bool: return _t.lines.slice(said).any(func(l: String) -> bool: return l.begins_with("Foe "))
	var until := Time.get_ticks_msec() + 15000
	while not played.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(played.call()).override_failure_message("the computer never plays: %s" % [_t.lines.slice(said)]).is_true()


## A save taken while deploying is loaded: nobody takes a turn yet, also when the player has nothing left to activate.
func test_a_load_while_deploying_starts_no_turn(player_done: bool, test_parameters := [[false], [true]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	var mine := _t.unit("gf", 1, "Mine", 1, 12, -8.0, 0.0, BLADE)
	mine.is_activated = player_done
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	var said := _t.lines.size()
	await SoloHarness.load_file(_t.main, SAVE)
	await get_tree().create_timer(5.0).timeout
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.begins_with("Foe "))) \
		.override_failure_message("the computer acts while deploying: %s" % [_t.lines.slice(said)]).is_empty()
