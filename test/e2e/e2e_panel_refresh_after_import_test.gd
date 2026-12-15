extends GdUnitTestSuite
## Bug: the left-panel section holding the "Rules automation" switch never appeared after a real import.
## _on_opr_army_imported refreshed the panel deferred, BEFORE armies[player_id] was stored, so the refresh saw
## an empty dict and hid the section; the remote army stream never refreshed it at all.
##
## Real: scenes/main.tscn, the real import handler _on_opr_army_imported and the real remote-army handlers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _switch() -> CheckButton:
	for c in _main.rules_panel_box.get_children():
		if c is CheckButton and (c as CheckButton).text == "Rules automation":
			return c
	return null


func _assert_section_with_switch(what: String) -> void:
	assert_bool(_main.rules_panel_box.visible) \
		.override_failure_message("%s: the Rules section is hidden" % what).is_true()
	assert_object(_switch()) \
		.override_failure_message("%s: the Rules automation switch is missing" % what).is_not_null()


func test_one_local_import_shows_the_section_and_the_switch() -> void:
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Test Army"
	await _main._on_opr_army_imported(army, 1, false)
	await E2EBoot.settle(get_tree())
	_assert_section_with_switch("after one local import")


func test_a_remote_army_alone_shows_the_section_and_the_switch() -> void:
	_main._on_remote_army_header(2, "Remote Army", 0)
	await _main._on_remote_army_complete(2, {})
	await E2EBoot.settle(get_tree())
	_assert_section_with_switch("after the remote army stream")


func _ai_row(player_id: int) -> CheckButton:
	for c in _main.solo_panel_box.get_children():
		if c is CheckButton and (c as CheckButton).text.begins_with("AI plays P%d" % player_id):
			return c
	return null


func test_a_remote_army_row_names_the_army_it_arrived_with() -> void:
	_main._on_remote_army_header(2, "Synthetic Guest Host", 0)
	await _main._on_remote_army_complete(2, {})
	await E2EBoot.settle(get_tree())
	var row := _ai_row(2)
	assert_object(row).override_failure_message("no AI row for P2").is_not_null()
	assert_str(row.text).override_failure_message("row says '%s'" % row.text).is_equal("AI plays P2 — Synthetic Guest Host")


func _list_for(slot: int, title: String, groups: int, count: int) -> OPRApiClient.OPRArmy:
	var army := OPRApiClient.OPRArmy.new()
	army.player_id = slot
	army.name = title
	army.game_system_abbrev = "gf"
	for i in groups:
		var squad := OPRApiClient.OPRUnit.new()
		squad.name = "%s %d" % [title, i]
		squad.size = count
		army.units.append(squad)
	return army


func test_replacing_one_army_retires_its_models_and_its_deployment_debt(timeout := 120000) -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	var mgr: OPRArmyManager = _main.opr_army_manager
	var old := _list_for(1, "First", 6, 5)
	var other := _list_for(2, "Opponent", 1, 1)
	await flow.accept(_main, old)
	await flow.accept(_main, other)
	var retired := mgr.get_game_unit(old.units[0])
	var observer := mgr.get_game_unit(other.units[0])
	_main.object_manager.select_objects([retired.models[0].node])
	var refused := _list_for(1, "Wrong system", 1, 1)
	refused.game_system_abbrev = "aof"
	await flow.accept(_main, refused)
	assert_object(mgr.get_game_unit(old.units[0])).is_same(retired)
	assert_int(flow.waiting(_main, 1).size()).is_equal(6)
	var replacement := _list_for(1, "Second", 4, 6)
	await flow.accept(_main, replacement)
	await E2EBoot.settle(get_tree())
	assert_int(mgr.get_game_units_for_player(1).size()).is_equal(4)
	assert_int(flow.waiting(_main, 1).size()).is_equal(4)
	assert_int(mgr.model_to_unit.size()).is_equal(25)
	assert_int(mgr.unit_to_models.size()).is_equal(5)
	assert_object(mgr.get_game_unit(old.units[0])).is_null()
	assert_bool(is_instance_valid(retired.models[0].node)).is_false()
	assert_array(_main.object_manager.get_selected_objects()).is_empty()
	assert_object(mgr.get_game_unit(other.units[0])).is_same(observer)
	assert_bool(is_instance_valid(observer.models[0].node)).is_true()
