extends GdUnitTestSuite
## A loaded position or two armies in reserve can leave nobody to end the round by acting.

const SAVE := "user://spent_round_test.json"
var _t: SkirmishTable
var _mission: Dictionary


func before_test() -> void:
	_mission = SoloController.mission_state_to_dict("")


func after_test() -> void:
	_t.teardown()
	SoloController.mission_state_from_dict(_mission)
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _setup(seat: String, round_no := 1, reserve := false) -> GameUnit:
	_t = await SkirmishTable.boot(self, seat)
	var om: OPRArmyManager = _t.main.opr_army_manager
	om.current_round = round_no
	var first := _t.unit("gff", 1, "Guards", 1, 1, -6.0, 0)
	var other := _t.unit("gff", 2, "Raiders", 1, 1, 6.0, 0)
	for unit in [first, other]:
		if reserve:
			unit.unit_properties["ambush_reserve"] = true
		else:
			unit.activate(round_no)
	_t.main._apply_turn_token(1)
	return first


func _round_button() -> Button:
	_t.main._refresh_solo_panel()
	var bar := _t.main.get_node("UI/HUD/TopBar") as TopBar
	bar.refresh()
	return bar.items()["next"] as Button


func _confirm() -> void:
	var button := _round_button()
	assert_bool(button.is_visible_in_tree() and not button.disabled).is_true()
	if not button.is_visible_in_tree() or button.disabled:
		return
	button.pressed.emit()
	await _t.runner.simulate_frames(2)
	var prompt := SoloHarness.action_confirm(_t.main)
	assert_object(prompt).is_not_null()
	if prompt != null:
		prompt.ok_button.pressed.emit()
	await _t.runner.simulate_frames(8)


func test_close_an_already_spent_round(seat: String, reserve: bool,
		test_parameters := [["H", false], ["H", true], ["O", false], ["O", true]]) -> void:
	await _setup(seat, 1, reserve)
	if seat == "H" and not reserve:
		for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
			for model: ModelInstance in unit.models:
				model.node.reparent(_t.main.object_manager)
				model.node.add_to_group("selectable")
				model.node.add_to_group("opr_unit")
		assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
		await SoloHarness.load_file(_t.main, SAVE)
		await _t.runner.simulate_frames(4)
		assert_int(_t.main.opr_army_manager.game_units.size()).is_equal(2)
	if seat == "O" and not reserve:
		_t.main._hotseat_turn.after_activation(1, {})
	SoloController.mission_reset("round_vp", {})
	_t.main.terrain_overlay.update_objectives([Vector3(-6.0 * SkirmishTable.INCH, 0, 0)], [0])
	await _confirm()
	if seat == "O":
		_t.net.command_received.emit("request_next_round", {"round": 1}, 2)
		await _t.runner.simulate_frames(3)
		if not reserve:
			assert_int(_t.main._hotseat_side_on_turn()).is_equal(2)
	assert_array(SoloController.mission_vp).is_equal([0 if reserve else 1, 0])
	assert_int(_t.count("Mission VP after round 1")).override_failure_message(str(_t.lines)).is_equal(1)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)


func test_final_round_ends_the_game(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _setup(seat, 4)
	await _confirm()
	assert_int(_t.count("=== GAME OVER")).is_equal(1)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(4)
	assert_bool(_round_button().disabled).is_true()


func test_another_activation_before_scoring(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	var unit := await _setup(seat)
	unit.unit_properties["special_rules"] = ["Inquisitorial Agent"]
	unit.unit_properties["faction_folder"] = "human_inquisition"
	await _confirm()
	assert_bool(_t.press_button("Activate Guards again")).is_true()
	await _t.runner.simulate_frames(4)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(1)
	assert_bool(unit.is_activated).is_false()
	assert_bool(_round_button().disabled).is_true()


func test_no_round_to_close_before_play(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _setup(seat, 1, true)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	assert_bool(_round_button().disabled).is_true()


func test_wait_for_the_only_side_that_can_act(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	var unit := await _setup(seat)
	unit.reset_activation()
	assert_bool(_round_button().disabled).is_true()


func test_host_still_scores_after_guest_leaves() -> void:
	await _setup("O")
	_t.net.connected_peers.append(2)
	_t.net.peer_to_slot[2] = 2
	_t.net.slot_to_peer[2] = 2
	_t.main._apply_turn_token(2)
	_t.net._on_peer_disconnected(2)
	await _t.runner.simulate_frames(2)
	SoloController.mission_reset("round_vp", {})
	_t.main.terrain_overlay.update_objectives([Vector3(-6.0 * SkirmishTable.INCH, 0, 0)], [0])
	await _confirm()
	assert_array(SoloController.mission_vp).is_equal([1, 0])
	assert_int(_t.count("Mission VP after round 1")).is_equal(1)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
