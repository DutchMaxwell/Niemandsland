extends GdUnitTestSuite
## A file loaded in the middle of a computer's charge ends that charge for the loaded game: a core step that is not legal is not
## landed and says so, and a difference between core and table is reported again. A push spot that was still asked ends with its
## table too: its rings go and the first Esc is free.
## Real: the main scene, the computer's own charge, the file through the Load dialog's hand-over.
## RED before: the reset of an old table left the open charge and the open push spot standing.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SAVE := "user://left_in_a_charge.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## A table of Mine (player 1) and Foe (player 2) 8 in apart, saved to SAVE.
func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones do are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


func _unit(called: String) -> GameUnit:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == called:
			return unit
	return null


## The core moves Mine onto a spot it may not stand on and reports a mark the table does not hold.
func _assert_the_loaded_game_lands_by_the_book() -> void:
	var mine := _unit("Mine")
	var model: ModelInstance = mine.models[0]
	var at: Vector3 = model.node.global_position
	var row := {"unit": mine.unit_id, "unknown": false, "alive": 1, "shaken": false, "moved": true, "removed": [], "stamps": {}, "pools": {},
		"positions": [at + Vector3(0.1, 0.0, 0.0)], "piercing_tag_used": true}
	await assert_error(func() -> void: CoreActivation.land_delta(_t.main, [row], [{"model": model}], {}, [{"unit": mine.unit_id, "kind": "overlap"}])) \
		.is_push_error("CoreActivation.land_delta: Mine.piercing_tag_used differs (table false, core true)")
	assert_float(model.node.global_position.distance_to(at)).override_failure_message("the illegal step was landed").is_less(0.001)
	assert_int(_t.count("Mine stays where it is - the step would not be legal (overlap)")).is_equal(1)


func test_a_computer_charge_ends_with_its_table() -> void:
	await _table("S")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.end(_unit("Mine"))
	var until := Time.get_ticks_msec() + 20000
	while _t.count("Foe charges Mine") == 0 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(_t.count("Foe charges Mine")).override_failure_message("\n".join(_t.lines)).is_equal(1)
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	await _assert_the_loaded_game_lands_by_the_book()


func test_a_push_spot_ends_with_its_table() -> void:
	await _table("H")
	var answer := []
	(func() -> void: answer.append(await CoreActivation.pick_push_spot(_t.main, _unit("Foe")))).call()
	var rings: Array = (CoreActivation.push_pick["rings"] as Array).duplicate()
	assert_int(rings.size()).is_equal(1)
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	assert_array(answer).is_equal(["skip"])
	assert_bool(is_instance_valid(rings[0])).override_failure_message("the old ring stands on the new table").is_false()
	assert_bool(CoreActivation.skip_push_pick()).override_failure_message("the old question takes the first Esc").is_false()
