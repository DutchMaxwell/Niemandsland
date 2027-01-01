extends GdUnitTestSuite
## E2E — the confirm questions, row 22 of the UI inventory (uimenus step 10): Clear Table, Sort Table, Next Round
## (names the round it moves ONTO and warns that the final solo round ends the game) and End Battle. Each asks
## first with its title, its words and a named OK; OK runs today's action, cancel runs nothing. Real main.tscn.
## test_inventory_check_names_a_missing_line proves the presence check can fail.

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


# === how today's question is read and answered (the one place that knows the window kind) =========

## The open question (Clear / Sort / Next Round / End Battle share one card), or {}.
func _asked(_kind: String) -> Dictionary:
	var c: Variant = _main._action_confirm_card
	if not is_instance_valid(c) or c.is_queued_for_deletion():
		return {}
	var labels: Array[Node] = c.find_children("*", "Label", true, false)
	return {"title": c.title, "text": (labels[1] as Label).text if labels.size() > 1 else "", "ok": c.ok_button.text,
		"press_ok": func() -> void: c.ok_button.pressed.emit(),
		"press_cancel": func() -> void: c.cancel_button.pressed.emit()}


## Whether confirming End Battle goes back to the main menu (pressing it would leave the scene).
func _end_battle_is_wired() -> bool:
	return _main._pending_confirm_action == Callable(_main, &"_on_end_battle_confirmed")


func _missing(q: Dictionary, title: String, words: String, ok: String) -> Array:
	var missing: Array = []
	if q.is_empty():
		return ["question"]
	if q["title"] != title:
		missing.append("title: %s" % title)
	if not str(q["text"]).contains(words):
		missing.append("line: %s" % words)
	if q["ok"] != ok:
		missing.append("button: %s" % ok)
	return missing


# === tests ======================================================================================

func test_clear_table_asks_first_and_clears_only_on_ok() -> void:
	var unit := E2EBoot.make_unit(_main.object_manager, 1, "Victim", [Vector3.ZERO])
	var node: Node = (unit.models[0] as ModelInstance).node
	_main._on_clear_all()
	await _runner.simulate_frames(2)
	var q := _asked("action")
	assert_array(_missing(q, "Clear Table", "Remove all models, armies, markers, loose table pieces and mission objectives?", "Clear Table")).is_empty()
	assert_bool(str(q["text"]).contains("cannot be undone")).is_true()
	q["press_cancel"].call()
	await _runner.simulate_frames(2)
	assert_bool(is_instance_valid(node) and not node.is_queued_for_deletion()).override_failure_message("cancel cleared the table").is_true()
	_main._on_clear_all()
	await _runner.simulate_frames(2)
	_asked("action")["press_ok"].call()
	await _runner.simulate_frames(3)
	assert_bool(not is_instance_valid(node) or node.is_queued_for_deletion()).override_failure_message("OK did not clear the table").is_true()


func test_sort_table_asks_first_and_runs_the_sort_on_ok() -> void:
	_main._on_sort_table()
	await _runner.simulate_frames(2)
	var q := _asked("action")
	assert_array(_missing(q, "Sort Table", "Sort the whole table?", "Sort Table")).is_empty()
	assert_bool(str(q["text"]).contains("starting positions")).is_true()
	assert_bool(_main._pending_confirm_action == Callable(_main, &"_do_sort_table")).override_failure_message("OK does not run the sort").is_true()
	q["press_cancel"].call()


func test_next_round_names_the_round_it_moves_onto_and_advances_on_ok() -> void:
	var before: int = _main.opr_army_manager.current_round
	var label: String = _main.next_round_button_label(before, false)
	_main._on_next_round()
	await _runner.simulate_frames(2)
	var q := _asked("action")
	assert_array(_missing(q, label, _main.next_round_confirm_body(before, false), label)).is_empty()
	q["press_cancel"].call()
	await _runner.simulate_frames(2)
	assert_int(_main.opr_army_manager.current_round).override_failure_message("cancel advanced the round").is_equal(before)
	_main._on_next_round()
	await _runner.simulate_frames(2)
	_asked("action")["press_ok"].call()
	await _runner.simulate_frames(4)
	assert_int(_main.opr_army_manager.current_round).is_equal(before + 1)


func test_final_solo_round_says_plainly_that_advancing_ends_the_game() -> void:
	var body: String = _main.next_round_confirm_body(4, true)
	assert_str(body).is_not_equal(_main.next_round_confirm_body(4, false))
	assert_bool(body.to_lower().contains("game")).is_true()


func test_end_battle_asks_first_and_goes_back_to_the_main_menu_on_ok() -> void:
	_main._on_end_battle_pressed()
	await _runner.simulate_frames(2)
	var q := _asked("end")
	assert_array(_missing(q, "End Battle", "Really quit to main menu?", "Yes, Exit")).is_empty()
	assert_bool(str(q["text"]).contains("All unsaved progress will be lost.")).is_true()
	assert_bool(_end_battle_is_wired()).override_failure_message("confirming End Battle no longer returns to the main menu").is_true()
	q["press_cancel"].call()


func test_the_question_is_one_house_card_that_keeps_the_table_out_of_reach() -> void:
	_main._on_sort_table()
	await _runner.simulate_frames(2)
	var card: PromptCard = _main._action_confirm_card
	assert_bool(card is PromptCard and card.is_inside_tree()).is_true()
	assert_int((card.get_node("Shield") as Control).mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_object((card.get_node("Shield") as Control).theme).is_same(HouseStyle.theme())
	_main._on_clear_all()
	assert_object(_main._action_confirm_card).override_failure_message("a second question replaced the first").is_same(card)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	card._input(esc)
	await _runner.simulate_frames(3)
	assert_bool(not is_instance_valid(card) or card.is_queued_for_deletion()).override_failure_message("Esc did not cancel").is_true()
	assert_bool(_main._pending_confirm_action.is_null()).is_true()


func test_inventory_check_names_a_missing_line() -> void:
	_main._on_sort_table()
	await _runner.simulate_frames(2)
	var q := _asked("action")
	assert_array(_missing(q, "Sort Table", "Sort the whole table?", "Sort Table")).is_empty()
	assert_array(_missing(q, "Sort Table", "Sort the whole table?", "Do it")).contains_exactly(["button: Do it"])
	q["press_cancel"].call()


func _load_round(slots: Array, automation: int, round_no := 4, mission := "") -> void:
	var state: Dictionary = _main.save_manager.serialize_game_state()
	state.solo_ai_slots = slots
	state.game_state.current_round = round_no
	state.game_state.solo_mission.id = mission
	state.game_state.game_phase = OPRArmyManager.GamePhase.PLAYING
	state.game_state[RulesAutomation.SAVE_KEY] = automation
	state.game_state.match_over = ""   # the file is a running battle, whatever the table it is taken from has played
	var path := "user://round_action_%d.nml" % Time.get_ticks_usec()
	assert_int(_main.save_manager.save_state_to_file(state, path)).is_equal(OK)
	assert_int(await _main.save_manager.load_game(path)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await _runner.simulate_frames(4)


func test_loaded_solo_final_round_offers_the_summary_exactly_once(timeout := 60000) -> void:
	await _load_round([2], RulesAutomation.Level.AUTOMATIC)
	var button: Button = _main.next_round_btn
	var bar := _main.find_child("TopBar", true, false) as TopBar
	var next: Button = bar.items()["next"]
	assert_str(next.text).is_equal("End Round 4")
	assert_str(next.tooltip_text).contains("the game ends")
	assert_str(button.text).is_equal("End Round 4")
	assert_bool(button.disabled).is_false()
	for side in [1, 2]:
		var unit := E2EBoot.make_unit(_main, side, "Squad", [Vector3(0.1 * side, 0, 0)])
		_main.opr_army_manager.game_units[unit.unit_id] = unit
	button.pressed.emit()
	await _runner.simulate_frames(2)
	var q := _asked("action")
	assert_array(_missing(q, "End Round 4", "the game ends", "End Round 4")).is_empty()
	q["press_ok"].call()
	await _runner.simulate_frames(6)
	var panel := _main.get_node("GameOverLayer")
	(panel.find_child("OkButton", true, false) as Button).pressed.emit()
	await _runner.simulate_frames(4)
	assert_int(_main.opr_army_manager.current_round).is_equal(4)
	assert_bool(button.disabled).is_true()
	assert_str(button.text).is_equal("Game over")
	assert_bool(next.disabled).is_true()
	assert_str(next.text).is_equal("Game over")
	button.pressed.emit()   # a second press already queued before the button became disabled
	await _runner.simulate_frames(2)
	assert_dict(_asked("action")).is_empty()
	await _load_round([2], RulesAutomation.Level.AUTOMATIC)
	assert_bool(button.disabled).is_false()
	assert_str(button.text).is_equal("End Round 4")


func test_only_automatic_settles_the_final_round_without_an_ai_seat() -> void:
	for mode in [RulesAutomation.Level.AUTOMATIC, RulesAutomation.Level.MANUAL]:
		await _load_round([], mode)
		assert_bool(_main.next_round_btn.disabled).is_false()
		assert_str(_main.next_round_btn.text).is_equal("End Round 4" if mode == RulesAutomation.Level.AUTOMATIC else "Next Round → 5")


func test_cold_ambush_load_ends_at_six_and_plays_on_after_four(timeout := 60000) -> void:
	var button: Button = _main.next_round_btn
	await _load_round([2], RulesAutomation.Level.AUTOMATIC, 6, "ambush")
	assert_object(_main.solo_controller).is_not_null()   # the load asks whose turn it is
	assert_str(button.text).is_equal("End Round 6")
	assert_str(button.tooltip_text).contains("the game ends")
	await _load_round([2], RulesAutomation.Level.AUTOMATIC, 4, "ambush")
	assert_str(button.text).is_equal("Next Round → 5")
	assert_str(button.tooltip_text).not_contains("the game ends")
	for side in [1, 2]:
		var unit := E2EBoot.make_unit(_main, side, "Squad", [Vector3(0.1 * side, 0, 0)])
		_main.opr_army_manager.game_units[unit.unit_id] = unit
	button.pressed.emit()
	await _runner.simulate_frames(2)
	var q := _asked("action")
	assert_array(_missing(q, "Next Round → 5", "Move on to Round 5?", "Next Round → 5")).is_empty()
	q["press_ok"].call()
	await _runner.simulate_frames(6)
	assert_int(_main.opr_army_manager.current_round).is_equal(5)
	assert_str(button.text).is_equal("Next Round → 6")
