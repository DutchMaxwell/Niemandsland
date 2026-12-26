extends "res://test/support/real_clicks_suite.gd"
## Online entry cards and the online seats' rule-card and repair pointers.


func test_rules_start_question_yes_and_not_now(timeout := 120000) -> void:
	await _rules_start_run(false)
	await _reset_case()
	await _rules_start_run(true)


func test_turn_on_automatic_rules_agree_and_not_now(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _rules_proposal_run(seat, false)
	await _reset_case()
	await _rules_proposal_run(seat, true)


func test_host_left_stay_and_back_to_menu(timeout := 120000) -> void:
	await _boot("OG2")
	_guest.command_received.emit("session_ended", {}, 1)
	var card: PromptCard = await _wait_card("Host left")
	assert_object(card).override_failure_message("Host left card did not open").is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Back to menu") != null).is_true()
	assert_bool(_button(card, "Stay") != null).is_true()
	await _press_card(card, "Stay")
	assert_bool(await _wait_until(func() -> bool: return _card("Host left") == null)).is_true()
	assert_bool(_guest.active).override_failure_message("Stay left the session active").is_false()
	_guest.command_received.emit("session_ended", {}, 1)
	card = await _wait_card("Host left")
	assert_object(card).override_failure_message("Host left card did not open a second time").is_not_null()
	if card == null:
		return
	await _press_card(card, "Back to menu")
	assert_bool(await _wait_until(func() -> bool:
		return get_tree().current_scene != null and str(get_tree().current_scene.scene_file_path).ends_with("scenes/startup_menu.tscn"))).override_failure_message(
			"Back to menu did not switch to the menu scene").is_true()
	var menu := get_tree().current_scene
	if menu != null:
		menu.queue_free()
	await get_tree().process_frame
	_t.main = null


func test_lay_a_new_board_agree_and_not_now(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _new_board_run(seat, false)
	await _reset_case()
	await _new_board_run(seat, true)


func test_cancel_ready_online(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _cancel_ready_run(seat)


func test_redeployment_pass_and_redeploy(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _redeploy_press(seat, false)
	await _reset_case()
	await _redeploy_press(seat, true)


func test_second_wind_wheel_entry(seat: String, test_parameters := [["H1"], ["H2"], ["O1"], ["OG2"]]) -> void:
	await _second_wind_run(seat)


func test_embarked_wedges_disembark_and_stay(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _embarked_menu(seat, false)
	await _reset_case()
	await _embarked_menu(seat, true)


func test_place_the_rest_hotseat_and_online(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _place_rest_run(seat, false)
	await _reset_case()
	await _place_rest_run(seat, true)


func test_revive_radial_entries(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _boot(seat)
	var local := _local(seat)
	await _revive_dead_case(local)
	await _reset_case()
	await _revive_unit_dead_case(local)
	await _reset_case()
	await _revive_selected_case(local)
	await _reset_case()
	await _revive_fallen_case(local)


func test_return_unit_from_army_tray(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _return_unit_run(seat)


func test_objective_owner_radial_entries(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _objective_owner_run(seat)


func test_radial_delete_terrain_and_generic_object(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _delete_terrain_and_generic(seat)


func test_sort_table_ok_confirm(seat: String, test_parameters := [["O1"], ["OG2"]]) -> void:
	await _sort_table_run(seat)
