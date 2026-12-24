extends "res://test/support/real_clicks_suite.gd"
## Repair entries, the local seats' remaining rule-card pointers and a real right-click wheel opening per table kind.


func test_redeployment_pass_and_redeploy(seat: String, test_parameters := [["S1"], ["S2"], ["H1"], ["H2"]]) -> void:
	await _redeploy_press(seat, false)
	await _reset_case()
	await _redeploy_press(seat, true)


func test_embarked_wedges_disembark_and_stay(seat: String, test_parameters := [["S1"], ["S2"], ["H1"], ["H2"]]) -> void:
	await _embarked_menu(seat, false)
	await _reset_case()
	await _embarked_menu(seat, true)


func test_place_the_rest_hotseat_and_online(seat: String, test_parameters := [["H1"], ["H2"]]) -> void:
	await _place_rest_run(seat, false)
	await _reset_case()
	await _place_rest_run(seat, true)


func test_revive_radial_entries(seat: String, test_parameters := [["S1"], ["S2"], ["H1"], ["H2"]]) -> void:
	await _boot(seat)
	var local := _local(seat)
	await _revive_dead_case(local)
	await _reset_case()
	await _revive_unit_dead_case(local)
	await _reset_case()
	await _revive_selected_case(local)
	await _reset_case()
	await _revive_fallen_case(local)


func test_return_unit_from_army_tray(seat: String, test_parameters := [["S1"], ["S2"], ["H1"], ["H2"]]) -> void:
	await _return_unit_run(seat)


func test_objective_owner_radial_entries(seat: String, test_parameters := [["S1"], ["S2"], ["H1"], ["H2"]]) -> void:
	await _objective_owner_run(seat)


func test_radial_delete_terrain_and_generic_object(seat: String, test_parameters := [["S1"], ["S2"], ["H1"], ["H2"]]) -> void:
	await _delete_terrain_and_generic(seat)


func test_sort_table_ok_confirm(seat: String, test_parameters := [["S1"], ["S2"], ["H1"], ["H2"]]) -> void:
	await _sort_table_run(seat)


func test_solo_saves_checkbutton(seat: String, test_parameters := [["S1"], ["S2"]]) -> void:
	await _solo_saves_run(seat)


func test_real_right_click_opens_the_wheel(seat: String, test_parameters := [["S1"], ["H1"], ["O1"]]) -> void:
	await _boot(seat)
	var u := _clickable_unit(_local(seat), "Clicked", 0.0, 0.0)
	var node: Node3D = (u.models[0] as ModelInstance).node
	await _t.runner.simulate_frames(2)
	assert_bool(await _right_click_model(node)).override_failure_message(
		"a real right click on the model did not open the wheel for %s" % seat).is_true()
	assert_bool(_menu().is_open()).is_true()
	assert_int(_menu()._items.size()).override_failure_message("the wheel opened empty for %s" % seat).is_greater(0)
	_menu().close()
	await _t.runner.simulate_frames(1)
