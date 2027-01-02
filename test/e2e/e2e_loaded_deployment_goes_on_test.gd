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


## No model of another unit stands within 12 cm of `unit`'s first one.
func _clear_of_others(unit: GameUnit) -> bool:
	var at := unit.models[0].node.global_position as Vector3
	return _main.opr_army_manager.get_all_game_units().all(func(other: GameUnit) -> bool:
		return other == unit or other.models.all(func(m: ModelInstance) -> bool: return m.node.global_position.distance_to(at) > 0.12))


## The player's next unit that still waits on its tray stands where the gates and its zone admit it, and is handed over.
func _human_drop_next() -> void:
	var half: Vector2 = _main.table.table_size * 0.3048 / 2.0
	var roll := Facade.new(_main)
	var side := 1.0 if SoloController.ai_deploy_edge == "neg_z" else -1.0
	for unit: GameUnit in _main.opr_army_manager.get_game_units_for_player(1):
		var at := unit.models[0].node.global_position as Vector3
		if unit.is_attached() or (absf(at.x) <= half.x and absf(at.z) <= half.y):
			continue
		for spot in 14:
			for i in unit.models.size():
				(unit.models[i] as ModelInstance).node.global_position = Vector3(
					-0.85 + (spot % 7) * 0.24 + (i % 5) * 0.045, 0.0, side * (0.5 - (spot / 7) * 0.08 + (i / 5) * 0.045))
			if _clear_of_others(unit) and roll.human_gate_violation(unit) == "" and roll.phase_zone_violation(unit) == "":
				break
		roll.human_done_one()
		await _runner.simulate_frames(2)
		return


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


## The queue the file carries, for the ids it names.
func _saved_queue(path: String) -> Dictionary:
	return (JSON.parse_string(FileAccess.get_file_as_string(path)) as Dictionary)["setup"]["queue"]


func _queued_ids(queue: Dictionary) -> Array:
	return (queue["main"] as Array).map(func(i: float) -> String: return queue["all"][int(i)])


## The file only orders the queue: who is still to be set up is what the loaded table says.
func test_the_table_decides_who_is_still_to_drop(how: String, test_parameters := [["gone"], ["dead"], ["aboard"], ["twice"]]) -> void:
	await _start_the_guide(false)
	await _human_drop(0)
	var pending := SoloHarness.controller(_main).deploy_pending()
	_save(SAVE)
	var queued := _queued_ids(_saved_queue(SAVE))
	var next: GameUnit = _main.opr_army_manager.get_game_unit_by_id(queued[0])
	if how == "dead":
		for model: ModelInstance in next.models:
			model.is_alive = false
	elif how == "aboard":
		next.unit_properties["embarked_in"] = queued[1]
	_save(SAVE, func(state: Dictionary) -> void:
		var queue: Dictionary = state["setup"]["queue"]
		if how == "gone":
			queue["all"][int(queue["main"][0])] = "gone"
		elif how == "twice":
			queue["main"][1] = queue["main"][0])
	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	# "gone": the file's id names nothing; the unit it stood for is still waiting and joins at the end
	var still := pending if how in ["gone", "twice"] else pending - 1
	assert_int(SoloHarness.controller(_main).deploy_pending()).is_equal(still)
	assert_int(_log_count("it is skipped")).is_equal(0 if how == "twice" else 1)
	_save(NEXT)   # the next save holds the same queue, each unit once
	var again := _queued_ids(_saved_queue(NEXT))
	assert_int(again.size()).is_equal(still)
	for id: String in queued.slice(1):
		assert_int(again.count(id)).is_equal(1)


## Attack and Defend, the computer attacks: its Scout of the Scout stage lands in the zone the running phase left live.
func test_a_computer_scout_after_the_phases_lands_as_without_the_save() -> void:
	await _arm_the_table()
	for pid: int in [1, 2]:
		var own: Array = _main.opr_army_manager.get_game_units_for_player(pid).filter(func(u: GameUnit) -> bool: return not u.is_attached())
		for unit: GameUnit in own.slice(own.size() - (1 if pid == 1 else 3)):   # one Scout of the player's, three of the computer's
			unit.unit_properties["special_rules"] = ["Scout"]
			for model: ModelInstance in unit.models:
				model.properties["special_rules"] = ["Scout"]
	await _pick_the_side(true, "ambush")
	for i in 8:
		if Facade.new(_main).solo_phase() != "scout":
			await _human_drop_next()
	assert_str(Facade.new(_main).solo_phase()).is_equal("scout")
	assert_int(SoloHarness.controller(_main).deploy_scouts_pending()).is_greater(0)
	_save(SAVE)
	var placed := _computer_spots()
	await _human_drop_next()
	var without_the_save := _computer_spots()
	assert_int(without_the_save.size()).is_greater(placed.size())

	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	await _human_drop_next()
	assert_dict(_computer_spots()).override_failure_message("the Scout's spot").is_equal(without_the_save)


## An earlier build's file of a computer with nobody left to drop carries no queue: the winner of the roll-off stays.
func test_a_finished_queue_of_an_earlier_save_keeps_the_winner() -> void:
	await _start_the_guide(false)
	await _human_drop(0)
	_save(SAVE, func(state: Dictionary) -> void:
		state["setup"].erase("queue")
		state["setup"]["computer_left"] = 0)
	await Sides.clear_table(_main)
	await _open(SAVE)
	assert_bool(Sides.loaded_guide_lost(_main)).override_failure_message("no new roll-off").is_false()
	assert_bool(Facade.new(_main).solo_winner_is_ai()).is_false()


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


## The roll-off seed that lets `winner` (1 = the player, 2 = the computer) win on the first pair.
func _seed_won_by(winner: int) -> int:
	for seed_value in range(1, 200):
		var r := DeploymentRollOff.from_seed(seed_value + 7)
		var p := DeploymentRollOffTable.outcome(r["pairs"], int(r["winner"]), 0)
		if int(p["winner"]) == winner and not bool(p["tie"]):
			return seed_value
	return -1


func test_a_save_before_the_first_drop_keeps_the_winner(winner: int, mission: String, test_parameters := [[1, ""], [2, ""], [1, "ambush"]]) -> void:
	await _arm_the_table()
	var roll := Facade.new(_main)
	if not mission.is_empty():
		roll.arm_mission(mission)
	await roll.press_start_deployment()
	Sides.fsm(_main)["seed"] = _seed_won_by(winner)
	var save_at_the_roll_off := func(entry: Dictionary) -> void:
		if str(entry["text"]).contains("The winner chooses a table edge"):
			_save(SAVE)
	_main.battle_log.entry_added.connect(save_at_the_roll_off)
	roll.press_strip()
	for i in 600:
		if not roll.solo_phase() in ["rolloff", "rolling"]:
			break
		await get_tree().process_frame
	await get_tree().create_timer(1.0).timeout
	_main.battle_log.entry_added.disconnect(save_at_the_roll_off)
	var asked := roll.strip_text()

	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 1.0).timeout
	var loaded := Facade.new(_main)
	assert_bool(Sides.loaded_guide_lost(_main)).override_failure_message("no new roll-off").is_false()
	assert_bool(loaded.solo_winner_is_ai() == true).is_equal(winner == 2)
	if winner == 1:
		assert_str(loaded.solo_phase()).is_equal("side")
		assert_str(loaded.strip_text()).override_failure_message("the winner's question").is_equal(asked)
		assert_dict(_computer_spots()).is_empty()
		for i in 2:   # "Attack" first where the mission asks for it, then the table edge
			if loaded.solo_phase() == "side":
				await loaded.press_strip()
				await get_tree().create_timer(1.0).timeout
	assert_str(loaded.solo_phase()).is_equal("main")
	if winner == 2:
		assert_dict(_computer_spots()).override_failure_message("the winner deploys first").is_not_empty()


## The real roll-off on an armed table, won by `winner`, up to the winner's question.
func _roll_off_won_by(winner: int, mission := "") -> void:
	var roll := Facade.new(_main)
	if not mission.is_empty():
		roll.arm_mission(mission)
	await roll.press_start_deployment()
	Sides.fsm(_main)["seed"] = _seed_won_by(winner)
	roll.press_strip()
	for i in 600:
		if not roll.solo_phase() in ["rolloff", "rolling"]:
			break
		await get_tree().process_frame
	await get_tree().create_timer(1.0).timeout


func _load_again() -> void:
	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 1.0).timeout


## Markers edited while the winner's question is open stay as they are: a load lays nothing out again.
func test_a_load_leaves_the_edited_markers_alone(mission: String, spots: Array, test_parameters := [
		["seize_ground", [Vector2(20, 20), Vector2(50, 24)]], ["relic_hunt", []]]) -> void:
	await _arm_the_table()
	await _roll_off_won_by(1, mission)
	_main.map_layout_btn.pressed.emit()
	var editor: Control = _main.map_layout_editor
	editor.clear_objectives_and_history()
	for spot: Vector2 in spots:
		editor._add_objective(spot)
	editor._on_close_pressed()
	await _runner.simulate_frames(4)
	var edited: Array = _main.terrain_overlay.get_objectives()
	assert_int(edited.size()).override_failure_message("fixture: the edit %s" % str(edited)).is_equal(spots.size())
	_save(SAVE)
	await _load_again()
	assert_array(_main.terrain_overlay.get_objectives()).override_failure_message("the saved markers").is_equal(edited)
	var loaded := Facade.new(_main)
	assert_str(loaded.solo_phase()).is_equal("side")
	await loaded.press_strip()
	await get_tree().create_timer(1.0).timeout
	assert_str(loaded.solo_phase()).is_equal("main")
	assert_array(_main.terrain_overlay.get_objectives()).is_equal(edited)
	assert_int((Sides.computer_memory(_main)[0] as Array).size()).is_equal(edited.size())


## The winner had chosen already: a load goes on at the aura picks, with that edge and no second swap.
func test_a_save_at_the_aura_picks_keeps_the_chosen_edge() -> void:
	await _arm_the_table()
	var mine: Array = _main.opr_army_manager.get_game_units_for_player(1)
	(mine[0] as GameUnit).unit_properties.merge(
		{"special_rules": ["Infiltrate Aura"], "faction_folder": "dwarf_guilds", "game_system": "gff"}, true)
	await _roll_off_won_by(1)
	var dragged: GameUnit = mine[1]
	_stand(dragged, 1, 1.0)   # into the far band before the first choice
	var stood: Vector3 = (dragged.models[0] as ModelInstance).node.global_position
	Facade.new(_main).press_other()
	await get_tree().create_timer(1.0).timeout
	assert_object(_main.get_node_or_null("AuraPickPanel")).override_failure_message("fixture: no aura panel").is_not_null()
	var edge := SoloController.ai_deploy_edge
	var flipped: bool = _main.terrain_overlay.deployment_colors_flipped
	assert_str(edge).is_equal("neg_z")
	_save(SAVE)
	await _load_again()
	assert_str(SoloController.ai_deploy_edge).is_equal(edge)
	assert_bool(_main.terrain_overlay.deployment_colors_flipped).is_equal(flipped)
	var panel: Node = _main.get_node_or_null("AuraPickPanel")
	assert_object(panel).override_failure_message("the open picks, not the question").is_not_null()
	if panel == null:
		return
	for button: String in ["Confirm", "Continue"]:
		(panel.get_node("%" + button) as Button).pressed.emit()
	await get_tree().create_timer(1.0).timeout
	assert_str(Facade.new(_main).solo_phase()).is_equal("main")
	assert_str(SoloController.ai_deploy_edge).is_equal(edge)
	assert_bool(_main.terrain_overlay.deployment_colors_flipped).is_equal(flipped)
	var now: GameUnit = _main.opr_army_manager.game_units[dragged.unit_id]
	assert_vector((now.models[0] as ModelInstance).node.global_position).is_equal_approx(stood, Vector3(0.01, 0.05, 0.01))
	await _human_drop_next()
	await get_tree().create_timer(1.0).timeout
	var theirs := _computer_spots()
	assert_dict(theirs).is_not_empty()
	for spot: Vector2 in theirs.values():
		assert_float(spot.y).override_failure_message("the computer's band").is_less(0.0)


## Two players at one screen: no computer, Automatic rules, every unit set down by hand.
func _set_up_by_two_players() -> void:
	_main.table.setup_table(Vector2(6, 4))
	for pid in [1, 2]:
		await _spawn_practice(pid)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	for pid in [1, 2]:
		for unit: GameUnit in _main.opr_army_manager.get_game_units_for_player(pid):
			for spot in 21:   # the first free spot of the player's half
				for i in unit.models.size():
					(unit.models[i] as ModelInstance).node.global_position = Vector3(-0.85 + (spot % 7) * 0.24 + (i % 5) * 0.045,
						0.0, (-1.0 if pid == 1 else 1.0) * (0.4 - (spot / 7) * 0.14 + (i / 5) * 0.045))
				if _clear_of_others(unit):
					break


## Notes every Re-Deployment card in `asked` and presses the next of `answers` on it; without one the card stays open.
func _card_listener(asked: Array, answers: Array) -> Callable:
	return func(node: Node) -> void:
		if node is PromptCard and (node as PromptCard).title == "Re-Deployment":
			asked.append(node)
			if not answers.is_empty():
				node.call_deferred("resolve", answers.pop_front())


## One of the carrier's Re-Deployments used, the next question open, then the save.
func _save_with_one_answer_used(computer: bool, edit: Callable = Callable()) -> GameUnit:
	if computer:
		await _start_the_guide(false)
	else:
		await _set_up_by_two_players()
	var carrier: GameUnit = _main.opr_army_manager.get_game_units_for_player(1)[0]
	carrier.unit_properties["special_rules"] = ["Re-Deployment"]
	for model: ModelInstance in carrier.models:
		model.properties["special_rules"] = ["Re-Deployment"]
	for i in 8 if computer else 0:
		await _human_drop_next()
	var answers := [true]   # "Redeploy a unit" once, the next card stays open
	var asked: Array = []
	var on_card := _card_listener(asked, answers)
	_main.child_entered_tree.connect(on_card)
	var roll := Facade.new(_main)
	roll.press_start_game()
	await _runner.simulate_frames(10)
	assert_int(asked.size()).override_failure_message("fixture: no Re-Deployment card; %s" % roll.toast_text()).is_equal(1)
	carrier.models.map(func(m: ModelInstance) -> void: m.node.global_position += Vector3(0.1, 0, 0))
	roll.press_start_game()
	await _runner.simulate_frames(10)
	assert_int(asked.size()).override_failure_message("fixture: the second question; %s" % roll.toast_text()).is_equal(2)
	_save(SAVE, edit)
	_main.child_entered_tree.disconnect(on_card)
	return carrier


## Re-Deployment, against the computer and between two players: an answer given before the save is not asked again.
func test_only_the_open_re_deployment_questions_are_asked_after_a_load(computer: bool, test_parameters := [[true], [false]]) -> void:
	var carrier: GameUnit = await _save_with_one_answer_used(computer)
	await Sides.clear_table(_main)
	await _open(SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var answers := [true]   # the one unit that is left
	var asked: Array = []
	var on_card := _card_listener(asked, answers)
	_main.child_entered_tree.connect(on_card)
	var second: GameUnit = _main.opr_army_manager.get_game_units_for_player(1).filter(func(u: GameUnit) -> bool:
		return u.unit_id != carrier.unit_id and not u.is_attached() and not SoloController.unit_in_reserve(u))[0]
	Facade.new(_main).press_start_game()
	await _runner.simulate_frames(10)
	assert_int(asked.size()).override_failure_message("the open question").is_equal(1)
	second = _main.opr_army_manager.game_units[second.unit_id]
	second.models.map(func(m: ModelInstance) -> void: m.node.global_position += Vector3(0.1, 0, 0))
	var removed_before := _log_count("removes")   # the log comes back with the file
	Facade.new(_main).press_start_game()
	await _runner.simulate_frames(10)
	assert_int(_log_count("removes")).override_failure_message("fixture: the second unit").is_equal(removed_before + 1)
	assert_int(asked.size()).override_failure_message("both answers are used, no further question").is_equal(1)
