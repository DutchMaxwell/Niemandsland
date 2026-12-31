extends GdUnitTestSuite
## What left the table is asked for nothing any more. A Regiments block: after Clear Table, a load of another game, a deletion
## and a guest's return, Activate still notes every unit, so a Cancel gives back all that was spent. A selected figure or
## mission marker: the movement row still finds the unit that is selected.
## Real: the main scene, the lists through the import door, Clear Table's action, the Load dialog's hand-over, the Delete
## key's action, the card's Activate and Cancel, the once-per-game move bonus from its own door.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const SAVE := "user://gone_from_the_table.nml"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _row(id: String, called: String, items: Array = []) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": 5, "cost": 100, "quality": 4, "defense": 5, "rules": [],
		"items": items, "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 1, "count": 5, "specialRules": []}] + items}


## Both lists of `system` on the table, the game started, player 1's units at z = 12 in, player 2's at -12 in.
func _game(system: String) -> void:
	_t.main.set_table_system(system, "the test")
	var runners := _row("a", "Runners", [{"name": "Banner", "label": "Banner (Speed Feat Aura)", "type": "ArmyBookItem", "count": 1,
		"content": [{"id": "sf", "name": "Speed Feat Aura", "type": "ArmyBookRule"}]}])
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": system, "specialRules": [], "units": [runners, _row("c", "Others")]}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": system, "specialRules": [], "units": [_row("b", "Foes")]}, 2)
	_play()
	_unit("Runners").unit_properties["faction_folder"] = "orc_marauders"   # the core knows the bonus by its faction
	if system == "aofr":   # the blocks are ranked after the drop onto the tray
		var until := Time.get_ticks_msec() + 10000
		while _blocks().keys().filter(func(id: String) -> bool: return _t.main.opr_army_manager.game_units.has(id)).size() < 3 and Time.get_ticks_msec() < until:
			await _t.runner.simulate_frames(2)
		assert_int(_blocks().size()).override_failure_message("fixture: no blocks on the table").is_greater_equal(3)
	for place: Array in [["Runners", -10.0, 12.0], ["Others", 10.0, 12.0], ["Foes", 0.0, -12.0]]:
		var u := _unit(place[0])
		var at := Vector3(place[1], 0.0, place[2]) * SkirmishTable.INCH
		var block: Regiment = _blocks().get(u.unit_id)
		if block != null:
			block.tray.global_position = at
			continue
		for i in u.models.size():
			(u.models[i] as ModelInstance).node.global_position = at + Vector3(1.4 * i * SkirmishTable.INCH, 0.0, 0.0)
	await _t.runner.simulate_frames(3)


func _blocks() -> Dictionary:
	return _t.main.opr_army_manager.regiments


func _play() -> void:
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


func _clear() -> void:
	await _t.main._do_clear_all()
	await E2EBoot.settle(get_tree())


## Activate: the note of the start holds every unit. In Grimdark Future also: spend the move bonus, Cancel, and nothing of
## the bonus is left.
func _start_spend_cancel() -> void:
	var u := _unit("Runners")
	assert_bool(await _t.start(u)).override_failure_message("fixture: the activation did not start").is_true()
	var noted: Dictionary = CoreActivation._sessions[u.unit_id]["journal"].get("all", {})
	for other: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		assert_bool(noted.has(other.get_instance_id())).override_failure_message("the start did not note %s" % other.get_name()).is_true()
	if u.unit_properties["game_system"] == "gf":
		_t.main.solo_spend_speed_feat(u)
		assert_array(_t.main._solo_spell_mods.get(u.get_instance_id(), [])).override_failure_message("fixture: the bonus was not spent").is_not_empty()
	assert_bool(await _t.press(u, "Cancel")).override_failure_message("fixture: the card shows no Cancel").is_true()
	assert_array(_t.main._solo_spell_mods.get(u.get_instance_id(), [])).override_failure_message("the bonus stays on the unit after the Cancel").is_empty()
	assert_bool(u.unit_properties.has("spell_move_mod")).override_failure_message("the unit still moves with the bonus after the Cancel").is_false()


func test_a_cleared_regiments_table_leaves_nothing_behind(next: String, test_parameters := [["gf"], ["aofr"]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _game("aofr")
	await _clear()
	assert_int(_blocks().size()).override_failure_message("the cleared table still lists its blocks").is_equal(0)
	await _game(next)
	await _start_spend_cancel()


func test_another_game_loaded_over_a_regiments_table(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _game("gf")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await _clear()
	await _game("aofr")
	await _t.main._on_load_file_selected(SAVE)
	await E2EBoot.settle(get_tree())
	assert_int(_blocks().size()).override_failure_message("the loaded table still lists the blocks of the one before").is_equal(0)
	_play()
	await _start_spend_cancel()


func test_a_deleted_block_in_the_same_game(way: String, test_parameters := [["Delete key"], ["wheel"]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _game("aofr")
	var gone := _unit("Others")
	var block: Regiment = _blocks()[gone.unit_id]
	if way == "Delete key":
		_t.main.object_manager._deselect_all()
		_t.main.object_manager._add_to_selection(block.tray)
		_t.main._delete_selected_objects()
	else:
		_t.main.radial_menu_controller._delete_unit({"game_unit": gone})
	await E2EBoot.settle(get_tree())
	assert_int(gone.get_alive_count()).override_failure_message("fixture: the block was not deleted").is_equal(0)
	await _start_spend_cancel()



## The figure that was clicked for the wheel's Delete stays selected although it is gone: the movement row still finds the
## unit that is selected next, and its Rush button works.
func test_the_movement_row_after_a_deleted_block(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _game("aofr")
	var gone := _unit("Others")
	var figure: Node3D = (gone.models[0] as ModelInstance).node
	_t.main.object_manager._deselect_all()
	_t.main.object_manager._add_to_selection(figure)
	_t.main.radial_menu_controller._delete_unit({"game_unit": gone})
	await E2EBoot.settle(get_tree())
	assert_bool(is_instance_valid(figure)).override_failure_message("fixture: the clicked figure still stands").is_false()
	_select_next_and_rush()


## A mission marker that was right-clicked stays selected while the map editor, on closing, lays all markers anew: the
## movement row must live with the marker that is gone. Every game system.
func test_the_movement_row_after_the_map_editor_was_closed(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _game("gf")
	await _marker_selected_and_laid_anew()
	_select_next_and_rush()


## The movement row also looks at the selection by itself, when any activation ends.
func test_an_activation_ends_with_a_replaced_marker_selected(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _game("gf")
	var u := _unit("Runners")
	assert_bool(await _t.start(u)).override_failure_message("fixture: the activation did not start").is_true()
	await _marker_selected_and_laid_anew()
	await _t.end(u)
	assert_bool(u.is_activated).override_failure_message("the activation did not end").is_true()
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("the activation is still open").is_false()


func _marker_selected_and_laid_anew() -> void:
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_t.main.map_layout_btn.pressed.emit()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.map_layout_editor.point_symmetry_enabled = false
	_t.main.map_layout_editor._toggle_objective_at_position(Vector2(30.0, 24.0))
	var marker: Node3D = _t.main.terrain_overlay.objective_meshes[0]
	_t.main.object_manager._deselect_all()
	_t.main.object_manager._add_to_selection(marker)
	_t.main._on_map_layout_closed()
	await E2EBoot.settle(get_tree())
	assert_bool(is_instance_valid(marker)).override_failure_message("fixture: the marker was not laid anew").is_false()


## Another unit joins what is selected, then the Rush button of the movement row is pressed.
func _select_next_and_rush() -> void:
	var next := _unit("Runners")
	var block: Regiment = _blocks().get(next.unit_id)
	_t.main.object_manager._add_to_selection(block.tray if block != null else (next.models[0] as ModelInstance).node)
	assert_object(_t.main._selected_acting_unit()).override_failure_message("the movement row does not find the selected unit").is_same(next)
	(_t.main._movement_cap_buttons[ObjectManager.MovementCap.RUSH] as Button).pressed.emit()
	assert_int(_t.main.object_manager._movement_cap).override_failure_message("the Rush button did nothing").is_equal(ObjectManager.MovementCap.RUSH)


## The guest's link breaks and comes back: its table is cleared and built again from the host's, which holds no tray for
## the blocks of the guest.
func test_a_guest_whose_table_was_built_again(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "O")
	await _game("aofr")
	_t.seat_guest(30.0)
	ArmyImportFlow.send_state(_t.main, 2)
	_t.net.is_host = false
	var state: Dictionary = {}
	for f: Dictionary in _t.net.wire:
		if str(f["t"]) == "sync_game_state":
			state = bytes_to_var(var_to_bytes(f["p"]["state"]))
	assert_dict(state).override_failure_message("fixture: the host sent no table").is_not_empty()
	_drop_blocks(state)
	_t.net.command_received.emit.call_deferred("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": ""}, 1)
	await ArmyImportFlow.join(_t.main, state)
	await _t.runner.simulate_frames(10)
	assert_int(_blocks().size()).override_failure_message("the table built again still lists its old blocks").is_equal(0)
	await _start_spend_cancel()


## Takes every block's tray out of a sent table, wherever it is written.
func _drop_blocks(part: Variant) -> void:
	if part is Dictionary:
		(part as Dictionary).erase("regiment")
		(part as Dictionary).values().map(_drop_blocks)
	elif part is Array:
		(part as Array).map(_drop_blocks)
