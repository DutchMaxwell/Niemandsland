extends "res://test/support/loaded_deployment_suite.gd"
## A save taken while the computer still has units to drop: the load goes on with its own queue.


## Where the computer's units stand that are off their tray, by unit id (millimetres).
func _computer_spots() -> Dictionary:
	var out := {}
	var half: Vector2 = _main.table.table_size * 0.3048 / 2.0
	for unit: GameUnit in _main.opr_army_manager.get_game_units_for_player(2):
		var at := unit.models[0].node.global_position as Vector3
		if absf(at.x) <= half.x and absf(at.z) <= half.y:
			out[unit.unit_id] = Vector2(snappedf(at.x, 0.001), snappedf(at.z, 0.001))
	return out


## One drop of the player in the guide: the unit of `column` stands on its side and is handed over.
func _human_drop(column: int) -> void:
	var side := 1.0 if SoloController.ai_deploy_edge == "neg_z" else -1.0
	_stand(_main.opr_army_manager.get_game_units_for_player(1)[column], column, side)
	Facade.new(_main).human_done_one()
	await _runner.simulate_frames(2)


func _hand_over_until_the_computer_drops() -> void:
	for column in range(1, _main.opr_army_manager.get_game_units_for_player(1).size()):
		if not _computer_spots().is_empty():
			return
		await _human_drop(column)


func test_a_deployment_half_done_goes_on_after_a_load(winner_is_ai: bool, test_parameters := [[true], [false]]) -> void:
	await _start_the_guide(winner_is_ai)
	await _human_drop(0)
	assert_int(SoloHarness.controller(_main).deploy_pending()).is_greater(1)
	_save(SAVE)
	var placed := _computer_spots()
	await _human_drop(1)
	var without_the_save := _computer_spots()
	assert_int(without_the_save.size()).is_greater(placed.size())   # a unit brings its joined Hero along

	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_str(Facade.new(_main).solo_phase()).override_failure_message("no new roll-off").is_equal("main")
	assert_dict(_computer_spots()).override_failure_message("a placed unit moved").is_equal(placed)
	await _human_drop(1)
	assert_dict(_computer_spots()).override_failure_message("the next drop").is_equal(without_the_save)


func test_a_queued_unit_that_is_gone_is_skipped_with_a_line() -> void:
	await _start_the_guide(false)
	await _human_drop(0)
	var pending := SoloHarness.controller(_main).deploy_pending()
	_save(SAVE, func(state: Dictionary) -> void:
		var queue: Dictionary = state["setup"]["queue"]
		queue["all"][int(queue["main"][0])] = "gone")
	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_int(SoloHarness.controller(_main).deploy_pending()).is_equal(pending - 1)
	assert_int(_log_count("it is skipped")).is_equal(1)


## A computer drop is one call, so the drop's log line is the first moment anything else can run.
func test_a_save_taken_inside_a_computer_drop_has_that_unit_down() -> void:
	await _start_the_guide(false)
	_main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:
		if str(entry["text"]).begins_with("NACHTMAHR deploys ") and not FileAccess.file_exists(SAVE):
			_save(SAVE))
	await _human_drop(0)
	assert_bool(FileAccess.file_exists(SAVE)).override_failure_message("no drop was saved").is_true()
	var pending := SoloHarness.controller(_main).deploy_pending()
	var placed := _computer_spots()
	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_dict(_computer_spots()).is_equal(placed)
	assert_int(SoloHarness.controller(_main).deploy_pending()).is_equal(pending)
	assert_bool(bool(Sides.fsm(_main)["human_turn"])).override_failure_message("the turn is nobody's").is_true()


## Ambush, saved while the defender places and the whole attack still waits: the player is the defender.
func test_an_attack_and_defend_queue_goes_on_after_a_load() -> void:
	await _start_the_guide(true, "ambush")
	await _human_drop(0)
	var pending := SoloHarness.controller(_main).deploy_pending()
	assert_int(pending).is_greater(0)
	_save(SAVE)
	await _hand_over_until_the_computer_drops()
	var without_the_save := _computer_spots()
	assert_dict(without_the_save).is_not_empty()

	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_int(SoloHarness.controller(_main).deploy_pending()).is_equal(pending)
	assert_dict(_computer_spots()).is_empty()
	await _hand_over_until_the_computer_drops()
	assert_dict(_computer_spots()).override_failure_message("the attack").is_equal(without_the_save)
