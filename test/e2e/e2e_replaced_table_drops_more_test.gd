extends GdUnitTestSuite
## A table that is loaded over or cleared also takes the computer's peeked unit and the Vanguard placement with it. Real: the main scene, the Load dialog's hand-over, the menu's Clear Table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SAVE := "user://replaced_table_more.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOTH := [["load"], ["clear"]]

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## Mine (player 1) and the computer's Foe 8 in apart, saved to SAVE.
func _table() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


func _drop(how: String) -> void:
	if how == "load":
		await SoloHarness.load_file(_t.main, SAVE)
	else:
		SoloHarness.clear_table(_t.main)
	await E2EBoot.settle(get_tree())


func test_the_peeked_unit_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table()
	assert_object(_t.main.solo_controller.peek_next_ai_unit()).is_not_null()
	await _drop(how)
	assert_bool(_t.main.solo_controller._peeked_unit == null).override_failure_message("the computer holds a unit of the old table").is_true()


func test_the_vanguard_placement_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table()
	var old := SoloHarness.vanguard(_t.main)
	await _drop(how)
	assert_bool(SoloHarness.vanguard(_t.main) == old).override_failure_message("the old placement stays").is_false()
