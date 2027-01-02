extends GdUnitTestSuite
## Ctrl+Z belongs to the table whose figures the action holds: a load, Clear Table or a new list for one seat must not let
## the key take back a move of the old table. A new list for ONE seat keeps the other seat's history. Real: main scene,
## the real drag, SaveManager load, the menu's Clear Table, the army import door and UndoManager.undo_for (the key's path).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://undo_history_ends_with_table.nml"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _figures_on_the_table() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")


func _unit(called: String) -> GameUnit:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == called:
			return unit
	return null


func _node(unit: GameUnit) -> Node3D:
	return (unit.models[0] as ModelInstance).node


func _undo() -> String:
	return _t.main.undo_manager.undo_for(_t.main.network_manager.get_my_peer_id())


func _has_line(part: String) -> bool:
	return _t.lines.any(func(line: Variant) -> bool: return str(line).contains(part))


func _rotate(node: Node3D, radians: float) -> void:
	_rotate_many([node], radians)


func _rotate_many(nodes: Array[Node3D], radians: float) -> void:
	var objects: ObjectManager = _t.main.object_manager
	objects.select_objects(nodes)
	objects.begin_rotation_capture()
	for node in nodes:
		node.rotation.y += radians
	objects.commit_rotation_capture()


func _drag_many(nodes: Array[Node3D], dx_in: float) -> void:
	var om: ObjectManager = _t.main.object_manager
	om.set_movement_cap(CoreActivation.CAP_ADVANCE)
	om.select_objects(nodes)
	var start: Vector3 = nodes[0].global_position
	var cam := _t.main.get_viewport().get_camera_3d()
	om._start_dragging(cam.unproject_position(Vector3(start.x, 0.0, start.z)))
	om._update_drag(cam.unproject_position(Vector3(start.x + dx_in * 0.0254, 0.0, start.z)))
	await _t.runner.simulate_frames(1)
	om._stop_dragging()
	await _t.runner.simulate_frames(3)
	await get_tree().create_timer(0.3).timeout


func _list(title: String, unit_name: String) -> Dictionary:
	return {"id": title, "name": title, "gameSystem": "gf", "specialRules": [],
		"units": [{"id": unit_name, "selectionId": unit_name + "s", "name": unit_name, "size": 1, "cost": 100,
			"quality": 4, "defense": 4, "rules": [], "items": [], "upgrades": [], "selectedUpgrades": [],
			"weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": unit_name + "w", "name": "Rifle",
				"range": 24, "attacks": 1, "count": 1, "specialRules": []}]}]}


func test_ctrl_z_restores_the_spot_vanguard_measures_from() -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var u := _t.unit("gff", 1, "Raiders", 1, 3, 0.0, 0.0, {}, ["Vanguard"])
	u.unit_properties["faction_folder"] = "dark_brothers"
	_figures_on_the_table()
	var n := _node(u)
	var z := -12.0 * 0.0254 - SoloController.model_base_radius_m(u.models[0])
	await _t.drop(u.models[0], Vector3(0, 0, z), absf(z) / 0.0254)
	var deployed: Array = u.unit_properties[VanguardPlacement.FROM]
	await _drag_many([n], 8.0)
	assert_array(u.unit_properties[VanguardPlacement.FROM]).is_not_equal(deployed)
	assert_str(_undo()).contains("Take back")
	assert_array(u.unit_properties[VanguardPlacement.FROM]).is_equal(deployed)
	# Six inches forward from the first deployment, over ten from the second.
	await _t.drop(u.models[0], n.global_position + Vector3(0, 0, 6.0 * 0.0254), 6.0)
	assert_bool(_has_line("Vanguard: Raiders takes its free")).override_failure_message(_t.toast_text()).is_true()


func test_ctrl_z_after_a_load_leaves_the_loaded_table_alone() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var mine := _t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0)
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0)
	_figures_on_the_table()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	await _t.walk(mine, 3.0, 0.0, CoreActivation.CAP_ADVANCE)
	var saved_at := _node(mine).global_position
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	await E2EBoot.settle(get_tree())
	var loaded := _unit("Mine")
	assert_object(loaded).is_not_null()
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message("the old table's history survived the load").is_false()
	assert_str(_undo()).override_failure_message("Ctrl+Z took back a move of the old table").is_equal("")
	assert_bool(_has_line("takes back its move")).override_failure_message("\n".join(_t.lines)).is_false()
	assert_vector(_node(loaded).global_position).override_failure_message("the loaded unit's move was undone").is_equal_approx(saved_at, Vector3.ONE * 0.001)


func test_ctrl_z_after_clear_table_and_a_new_list_leaves_the_new_table_alone() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var mine := _t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0)
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0)
	_figures_on_the_table()
	assert_bool(await _t.start(mine)).is_true()
	await _t.walk(mine, 3.0, 0.0, CoreActivation.CAP_ADVANCE)
	await ReplacedTable.clear_table(_t.main)
	await E2EBoot.settle(get_tree())
	await _t.import_data(_list("New", "NewMine"), 1)
	var fresh := _unit("NewMine")
	assert_object(fresh).override_failure_message("fixture: no model for the new list").is_not_null()
	var fresh_at := _node(fresh).global_position
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message("the cleared table's history survived the new list").is_false()
	assert_str(_undo()).override_failure_message("Ctrl+Z took back a move of the cleared table").is_equal("")
	assert_bool(_has_line("takes back its move")).override_failure_message("\n".join(_t.lines)).is_false()
	assert_vector(_node(fresh).global_position).override_failure_message("the new list's figure moved").is_equal_approx(fresh_at, Vector3.ONE * 0.001)


func test_replacing_one_list_keeps_the_other_seats_history() -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.import_data(_list("One", "Mine"), 1)
	await _t.import_data(_list("Two", "Foe"), 2)
	await E2EBoot.settle(get_tree())
	var mine := _unit("Mine")
	var foe := _unit("Foe")
	assert_object(mine).is_not_null()
	assert_object(foe).is_not_null()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_node(mine).global_position = Vector3.ZERO
	_node(foe).global_position = Vector3(8.0 * 0.0254, 0.0, 0.0)
	await _t.walk(mine, 3.0, 0.0, CoreActivation.CAP_ADVANCE)
	var turned_from := _node(foe).rotation.y
	_rotate(_node(foe), PI * 0.5)
	var turned_to := _node(foe).rotation.y
	await _t.import_data(_list("New", "NewMine"), 1)
	await E2EBoot.settle(get_tree())
	assert_str(_undo()).override_failure_message("the other seat's history was lost with the replaced list").is_equal("Rotate 1 object(s)")
	assert_float(_node(foe).rotation.y).override_failure_message("the other seat's turn was not undone").is_equal_approx(turned_from, 0.0001)
	assert_bool(turned_to != turned_from).override_failure_message("fixture: the foe did not turn").is_true()
	assert_str(_undo()).override_failure_message("Ctrl+Z took back a move of the replaced list").is_equal("")
	assert_bool(_has_line("takes back its move")).override_failure_message("\n".join(_t.lines)).is_false()


func test_start_keeps_the_deployed_facing_but_a_wood_can_still_turn_back() -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var mine := _t.unit("gf", 1, "Mine", 1, 12, 0.0, -15.0)
	_t.unit("gf", 2, "Foe", 1, 12, 0.0, 15.0)
	_figures_on_the_table()
	var wood: Node3D = _t.main.object_manager.spawn_sandbox_terrain(
		"forest_small", ObjectManager.SandboxPropKind.FOREST, Vector3.ZERO, false)
	var before := wood.rotation.y
	_rotate(wood, 0.3)
	var figure := _node(mine)
	_rotate(figure, 0.6)
	var facing := figure.rotation.y
	_rotate(figure, 0.2)
	assert_str(_undo()).starts_with("Rotate")
	assert_float(figure.rotation.y).is_equal_approx(facing, 0.0001)
	assert_bool(_t.main.undo_manager.can_redo()).is_true()
	await _t.press_start()
	assert_int(_t.main.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(_t.main.undo_manager.can_redo()).is_false()
	assert_str(_undo()).starts_with("Rotate")
	assert_float(figure.rotation.y).is_equal_approx(facing, 0.0001)
	assert_float(wood.rotation.y).is_equal_approx(before, 0.0001)


func test_a_mixed_rotation_keeps_the_survivor_when_one_army_is_replaced() -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.import_data(_list("One", "Mine"), 1)
	await _t.import_data(_list("Two", "Foe"), 2)
	await E2EBoot.settle(get_tree())
	var mine := _unit("Mine")
	var foe := _unit("Foe")
	assert_object(mine).is_not_null()
	assert_object(foe).is_not_null()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_figures_on_the_table()
	var mine_node := _node(mine)
	var foe_node := _node(foe)
	mine_node.global_position = Vector3.ZERO
	foe_node.global_position = Vector3(8.0 * 0.0254, 0.0, 0.0)
	var turned_from := foe_node.rotation.y
	var nodes: Array[Node3D] = [mine_node, foe_node]
	_rotate_many(nodes, PI * 0.5)
	var turned_to := foe_node.rotation.y
	assert_bool(turned_to != turned_from)\
		.override_failure_message("fixture: the foe did not turn").is_true()
	await _t.import_data(_list("New", "NewMine"), 1)
	await E2EBoot.settle(get_tree())
	assert_str(_undo())\
		.override_failure_message("the mixed rotation was dropped with the replaced army")\
		.is_equal("Rotate 2 object(s)")
	assert_float(foe_node.rotation.y)\
		.override_failure_message("the surviving figure's turn was not undone")\
		.is_equal_approx(turned_from, 0.0001)
	assert_bool(not is_instance_valid(mine_node) or mine_node.is_queued_for_deletion()) \
		.override_failure_message("the replaced army's figure came back").is_true()


func test_a_mixed_move_keeps_the_survivor_when_one_army_is_replaced() -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.import_data(_list("One", "Mine"), 1)
	await _t.import_data(_list("Two", "Foe"), 2)
	await E2EBoot.settle(get_tree())
	var mine := _unit("Mine")
	var foe := _unit("Foe")
	assert_object(mine).is_not_null()
	assert_object(foe).is_not_null()
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_figures_on_the_table()
	var mine_node := _node(mine)
	var foe_node := _node(foe)
	mine_node.global_position = Vector3.ZERO
	foe_node.global_position = Vector3(8.0 * 0.0254, 0.0, 0.0)
	var foe_from := foe_node.global_position
	var nodes: Array[Node3D] = [mine_node, foe_node]
	await _drag_many(nodes, 3.0)
	var foe_moved := foe_node.global_position.distance_to(foe_from)
	assert_float(foe_moved)\
		.override_failure_message("fixture: the foe did not move").is_greater(0.01)
	await _t.import_data(_list("New", "NewMine"), 1)
	await E2EBoot.settle(get_tree())
	assert_str(_undo()).contains("Take back")
	assert_vector(foe_node.global_position)\
		.override_failure_message("the surviving figure's move was not undone")\
		.is_equal_approx(foe_from, Vector3.ONE * 0.001)
	assert_bool(not is_instance_valid(mine_node) or mine_node.is_queued_for_deletion()) \
		.override_failure_message("the replaced army's figure came back").is_true()
