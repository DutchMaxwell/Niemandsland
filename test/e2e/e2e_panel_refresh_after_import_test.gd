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


func test_busy_army_stays_but_an_empty_seat_can_import(playing: bool, test_parameters := [[true], [false]]) -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	var mgr: OPRArmyManager = _main.opr_army_manager
	var old := _list_for(1, "Original", 1, 2)
	await flow.accept(_main, old)
	var original := mgr.get_game_unit(old.units[0])
	if playing:
		mgr.start_game()
	else:
		preload("res://test/support/roll_off_facade.gd").new(_main).set_solo_fsm({"phase": "rolloff"})
	await flow.accept(_main, _list_for(1, "Replacement", 1, 1))
	var reason := "Armies are locked once deployment starts. Start a new game to change armies."
	var refusals := 0
	for entry in _main.battle_log.entries():
		if entry["text"] == reason:
			refusals += 1
	assert_int(refusals).is_equal(1)
	var notices := _main.get_node("UI").get_children().filter(func(c): return c is Label and c.visible and c.text == reason)
	assert_int(notices.size()).is_equal(1)
	assert_object(mgr.armies[1]).is_same(old)
	assert_object(mgr.get_game_unit(old.units[0])).is_same(original)
	assert_bool(is_instance_valid(original.models[0].node)).is_true()
	var second := _list_for(2, "New seat", 1, 1)
	await flow.accept(_main, second)
	assert_object(mgr.armies.get(2)).is_same(second)
	assert_int(mgr.get_game_units_for_player(2).size()).is_equal(1)


func test_replacing_a_host_retires_its_joined_hero_too() -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	var mgr: OPRArmyManager = _main.opr_army_manager
	var old := _list_for(1, "Host", 2, 5)
	old.units[0].selection_id = "host"
	old.units[1].size = 1
	old.units[1].join_to_unit = "host"
	old.units[1].special_rules.append("Hero")
	await flow.accept(_main, old)
	var hero := mgr.get_game_unit(old.units[1])
	assert_object(hero.get_attached_to()).is_same(mgr.get_game_unit(old.units[0]))
	await flow.accept(_main, _list_for(1, "Replacement", 1, 1))
	await E2EBoot.settle(get_tree())
	assert_bool(is_instance_valid(hero.models[0].node)).is_false()
	assert_object(mgr.get_game_unit_by_id(hero.unit_id)).is_null()
	assert_int(mgr.model_to_unit.size()).is_equal(1)


func test_a_complete_remote_replacement_retires_only_the_previous_seat() -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	var mgr: OPRArmyManager = _main.opr_army_manager
	var local := _list_for(1, "Local", 1, 1)
	await flow.accept(_main, local)
	var observer := mgr.get_game_unit(local.units[0])
	await flow.receive(_main, "First", 2000001)
	var retired := mgr.get_game_unit_by_id("First")
	assert_object(retired).is_not_null()
	if retired == null:
		return
	_main.object_manager.select_objects([retired.models[0].node])
	await flow.receive(_main, "Second", 2000002)
	await E2EBoot.settle(get_tree())
	assert_array(mgr.get_game_units_for_player(2)).has_size(1)
	assert_object(mgr.get_game_unit_by_id("First")).is_null()
	assert_bool(is_instance_valid(retired.models[0].node)).is_false()
	assert_array(_main.object_manager.get_selected_objects()).is_empty()
	assert_object(mgr.get_game_unit(local.units[0])).is_same(observer)
	assert_bool(is_instance_valid(mgr.get_game_unit_by_id("Second").models[0].node)).is_true()


func test_an_incomplete_or_locked_remote_replacement_keeps_the_old_army_and_tray(
		mode: String, test_parameters := [["partial"], ["missing model"], ["playing"], ["deploying"]]) -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	var mgr: OPRArmyManager = _main.opr_army_manager
	await flow.receive(_main, "First", 2000001)
	var tray: Node3D = mgr.army_trays[2]
	var kept := mgr.get_game_unit_by_id("First")
	if mode == "playing":
		mgr.start_game()
	elif mode == "deploying":
		preload("res://test/support/roll_off_facade.gd").new(_main).set_solo_fsm({"phase": "rolloff"})
	await flow.receive(_main, "Second", 2000002, 2 if mode == "partial" else 1, mode == "missing model")
	await E2EBoot.settle(get_tree())
	assert_bool(is_instance_valid(tray) and tray == mgr.army_trays[2]).is_true()
	assert_object(mgr.get_game_unit_by_id("First")).is_same(kept)
	assert_object(mgr.get_game_unit_by_id("Second")).is_null()
	assert_str(mgr.army_trays[2].get_meta("army_name")).is_equal("First")


func test_a_repeat_delivery_leaves_one_live_model_even_with_the_same_network_id() -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	var mgr: OPRArmyManager = _main.opr_army_manager
	await flow.receive(_main, "Repeated", 2000001)
	await flow.receive(_main, "Repeated", 2000001)
	await E2EBoot.settle(get_tree())
	assert_array(mgr.get_game_units_for_player(2)).has_size(1)
	var model: Node3D = mgr.get_game_unit_by_id("Repeated").models[0].node
	assert_bool(is_instance_valid(model)).is_true()
	assert_object(_main.object_manager.find_by_network_id(2000001)).is_same(model)


func _answer_tray_prompt(replace: bool, questions: Array) -> void:
	for child in get_tree().root.get_children():
		if child is PromptCard and not child.is_queued_for_deletion():
			for label in child.find_children("*", "Label", true, false):
				if "Player 2" in label.text:
					questions.append(label.text)
			(child.ok_button if replace else child.cancel_button).pressed.emit()
			return


func test_a_departed_guests_models_need_confirmation(replace: bool, test_parameters := [[false], [true]]) -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	var mgr: OPRArmyManager = _main.opr_army_manager
	await flow.receive(_main, "Departed", 2000001)
	var old := mgr.get_game_unit_by_id("Departed")
	var tray: Node3D = mgr.army_trays[2]
	assert_object(mgr.armies[2]).is_null()
	var questions: Array = []
	_answer_tray_prompt.call_deferred(replace, questions)
	var local := _list_for(2, "Local", 1, 2)
	await flow.accept(_main, local)
	await E2EBoot.settle(get_tree())
	assert_array(questions).is_equal(["Player 2 already has 1 model. Replace it?"])
	assert_array(mgr.get_game_units_for_player(2)).has_size(1)
	if replace:
		assert_object(mgr.armies[2]).is_same(local)
		assert_bool(is_instance_valid(old.models[0].node)).is_false()
		assert_int(mgr.get_game_unit(local.units[0]).models.size()).is_equal(2)
	else:
		assert_object(mgr.armies[2]).is_null()
		assert_object(mgr.army_trays[2]).is_same(tray)
		assert_object(mgr.get_game_unit_by_id("Departed")).is_same(old)
		assert_bool(is_instance_valid(old.models[0].node)).is_true()


func _receive_before_answering(questions: Array) -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	await flow.receive(_main, "New guest", 2000002)
	_answer_tray_prompt(true, questions)


func test_replace_cannot_remove_a_different_army_that_arrived_during_the_prompt() -> void:
	var flow := preload("res://test/support/army_import_flow.gd")
	var mgr: OPRArmyManager = _main.opr_army_manager
	await flow.receive(_main, "Departed", 2000001)
	var questions: Array = []
	_receive_before_answering.call_deferred(questions)
	await flow.accept(_main, _list_for(2, "Local", 1, 2))
	await E2EBoot.settle(get_tree())
	assert_array(questions).has_size(1)
	assert_array(mgr.get_game_units_for_player(2)).has_size(1)
	assert_object(mgr.get_game_unit_by_id("New guest")).is_not_null()
	assert_object(mgr.armies[2]).is_null()
