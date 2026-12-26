extends GdUnitTestSuite
## Whoever frees a selectable thing takes it out of the selection first: what was freed is no longer selected, what still
## stands stays selected. Real: the main scene, the lists through the import door, the wheel's Delete, the delete received
## from the other table, the map editor's close.

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _row(id: String, called: String) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": 5, "cost": 100, "quality": 4, "defense": 5, "rules": [],
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 1, "count": 5, "specialRules": []}]}


func _game(system: String) -> void:
	_t.main.set_table_system(system, "the test")
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": system, "specialRules": [], "units": [_row("a", "Runners")]}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": system, "specialRules": [], "units": [_row("b", "Foes")]}, 2)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	if system == "aofr":   # the blocks are ranked after the drop onto the tray
		var until := Time.get_ticks_msec() + 10000
		while _t.main.opr_army_manager.regiments.size() < 2 and Time.get_ticks_msec() < until:
			await _t.runner.simulate_frames(2)
		assert_int(_t.main.opr_army_manager.regiments.size()).override_failure_message("fixture: no blocks").is_greater_equal(2)


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


func _figure(called: String) -> Node3D:
	return (_unit(called).models[0] as ModelInstance).node


func _select(things: Array) -> void:
	_t.main.object_manager.deselect_all()
	for thing: Node3D in things:
		_t.main.object_manager._add_to_selection(thing)
	assert_int(_selected().size()).override_failure_message("fixture: not all selected").is_equal(things.size())


func _selected() -> Array:
	return _t.main.object_manager.get_selected_objects()


func test_the_wheels_delete_of_a_block_deselects_its_figure(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _game("aofr")
	var stays := _figure("Runners")
	_select([_figure("Foes"), stays])
	_t.main.radial_menu_controller._delete_unit({"game_unit": _unit("Foes")})
	assert_array(_selected()).override_failure_message("a deleted figure stays selected").contains_exactly([stays])


func test_a_delete_from_the_other_table_deselects_the_figure(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "O")
	await _game("aofr")
	var stays := _figure("Runners")
	_select([_figure("Foes"), stays])
	_t.net.sync_unit_delete(_unit("Foes").unit_id)
	assert_array(_selected()).override_failure_message("a figure the other player deleted stays selected") \
		.contains_exactly([stays])


func test_markers_laid_anew_leave_the_selection(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _game("gf")
	_t.main.map_layout_editor.point_symmetry_enabled = false
	_t.main.map_layout_editor._toggle_objective_at_position(Vector2(30.0, 24.0))
	var stays := _figure("Runners")
	_select([_t.main.terrain_overlay.objective_meshes[0], stays])
	_t.main._on_map_layout_closed()
	assert_array(_selected()).override_failure_message("a replaced mission marker stays selected").contains_exactly([stays])
