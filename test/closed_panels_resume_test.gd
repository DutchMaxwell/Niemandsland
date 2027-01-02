extends GdUnitTestSuite
## A panel closed before its next-frame follow-up must not resume a method on the freed node.
## Each case starts the follow-up and closes the panel in the same frame. On the old code the engine
## writes "Resumed function ... after await, but class instance is gone" to the run log;
## the proof is a grep for that line, not only the case colour.

const RollLog := preload("res://test/support/roll_log_facade.gd")
const DIALOG_SCRIPT := "res://scripts/whats_new_dialog.gd"
const STATE := "user://closed_panels_resume_test.cfg"


func _unit(id: String, rules: Array) -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_id = id
	unit.unit_properties = {"name": id, "cost": 100, "quality": 4, "defense": 4, "special_rules": rules}
	var model := ModelInstance.new()
	model.is_alive = true
	unit.models = [model]
	return unit


func after_test() -> void:
	DirAccess.remove_absolute(STATE)


func _frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


## A process_frame callback runs before the coroutine waiting on that same signal resumes.
func _close_on_next_frame(node: Node) -> void:
	get_tree().process_frame.connect(func() -> void: node.free(), CONNECT_ONE_SHOT)


## Start the wait without awaiting it here, so it works whether answer() is a coroutine (main)
## or returns an awaitable signal (this branch).
func _answer_into(card: PromptCard, answers: Array) -> void:
	answers.append(await card.answer())


func test_battle_log_panel_closed_after_its_scroll_pin_started() -> void:
	var log_node: BattleLog = auto_free(BattleLog.new())
	log_node.log_event(BattleLog.Category.GENERAL, "one entry")
	var panel := BattleLogPanel.new()
	add_child(panel)
	_close_on_next_frame(panel)
	panel.bind(log_node)  # _rebuild -> _pin_to_newest awaits the next frame
	await _frames(2)


func test_prompt_card_closed_after_answer_wait_started() -> void:
	var card := PromptCard.new("Question", "Body", "Yes", "No")
	add_child(card)
	_close_on_next_frame(card)
	card.answer()  # waits for an answer across frames
	await _frames(2)


func test_prompt_card_closed_after_fade_started() -> void:
	var card := PromptCard.new("Question", "Body", "Yes", "No")
	card.animate = true
	_close_on_next_frame(card)
	add_child(card)  # _ready -> _fade(true) awaits the next frame
	await _frames(2)


func test_whats_new_dialog_closed_after_fit_started() -> void:
	DirAccess.remove_absolute(STATE)
	var dialog: WhatsNewDialog = load(DIALOG_SCRIPT).new()
	dialog.state_path = STATE
	_close_on_next_frame(dialog)
	add_child(dialog)
	dialog.open()  # -> _fit_to_cards awaits the next frame
	await _frames(2)


func test_unit_dock_closed_after_presented_fit_started() -> void:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var unit := GameUnit.new()
	unit.unit_id = "resume_unit"
	unit.unit_properties = {"name": "Resume Unit", "cost": 100, "quality": 4, "defense": 4}
	var model := ModelInstance.new()
	model.is_alive = true
	unit.models = [model]
	army.game_units[unit.unit_id] = unit
	var dock := UnitDock.new()
	add_child(dock)
	dock.setup(army, null, null, null, null)
	_close_on_next_frame(dock)
	dock.present_unit(unit)  # -> _resize_presented_to_fit awaits two frames
	await _frames(3)


func test_three_log_lines_in_one_frame() -> void:
	var log_node: BattleLog = auto_free(BattleLog.new())
	var panel: BattleLogPanel = auto_free(BattleLogPanel.new())
	add_child(panel)
	panel.bind(log_node)
	for i in 3:
		log_node.log_event(BattleLog.Category.GENERAL, "entry %d" % i)
	await _frames(3)


func test_the_newest_card_is_measured_when_two_are_built_in_one_frame() -> void:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var small := _unit("small_unit", [])
	var big := _unit("big_unit", ["Tough(3)", "Fast", "Fearless", "Furious", "Regeneration", "Strider", "Scout", "Ambush", "Stealth", "Relentless", "Impact(3)"])
	for u: GameUnit in [small, big]:
		army.game_units[u.unit_id] = u
	var dock: UnitDock = auto_free(UnitDock.new())
	add_child(dock)
	dock.setup(army, null, null, null, null)
	dock.present_unit(small)
	await _frames(6)
	dock.present_unit(big)
	dock.present_unit(small)
	dock.present_unit(big)
	await _frames(6)
	var want: float = dock._presented_height(dock._presented_content)
	assert_float(absf(want - dock._presented.size.y)).is_less_equal(1.0)


func test_prompt_card_freed_while_fading_out_still_answers() -> void:
	var card := PromptCard.new("Question", "Body", "Yes", "No")
	card.animate = true
	add_child(card)
	var answers: Array = []
	_answer_into(card, answers)
	await _frames(1)
	card.ok_button.pressed.emit()
	_close_on_next_frame(card)
	await _frames(10)
	assert_array(answers).contains_exactly([true])


func test_prompt_card_freed_without_an_answer_ends_the_caller_silently() -> void:
	var card := PromptCard.new("Question", "Body", "Yes", "No")
	card.animate = true
	add_child(card)
	var answers: Array = []
	_answer_into(card, answers)
	await _frames(1)
	_close_on_next_frame(card)
	await _frames(10)
	assert_array(answers).is_empty()


func test_close_during_combat_card_hold() -> void:
	var stage := CombatStage.new()
	stage.force_for_tests = true
	stage.hold_s = 1.0
	add_child(stage)
	stage.activation_begin("Fight")
	stage.collect("One hit")
	await assert_error(func() -> void:
		_close_on_next_frame(stage)
		stage.phase("Attack")
		await _frames(2)
	).is_success()


func test_close_during_unit_tooltip_layout() -> void:
	var tip: OPRStatsTooltip = preload("res://scenes/opr_stats_tooltip.tscn").instantiate()
	add_child(tip)
	await assert_error(func() -> void:
		_close_on_next_frame(tip)
		tip.show_unit(OPRApiClient.OPRUnit.new(), null, true)
		await _frames(3)
	).is_success()


func test_close_table_with_log_scrolls_and_push_pending() -> void:
	const Boot := preload("res://test/e2e/e2e_boot.gd")
	var harness: Variant = ProjectSettings.get_setting("niemandsland/harness_mode")
	Boot.arm_harness_mode()
	var before := Boot.root_children(get_tree())
	var main: Node = load(Boot.MAIN_SCENE).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	var unit := _unit("target", [])
	unit.models[0].node = Node3D.new()
	main.add_child(unit.models[0].node)
	await assert_error(func() -> void:
		_close_on_next_frame(main)
		RollLog.add_line(main, "P1", [6], 4)
		main.network_manager.remote_chat_message.emit(2, "Hello")
		CoreActivation.pick_push_spot(main, unit)
		await _frames(3)
	).is_success()
	ProjectSettings.set_setting("niemandsland/harness_mode", harness)
	Boot.free_stray_root_nodes(get_tree(), before)
	assert_bool(CoreActivation.push_pick.is_empty()).is_true()


func test_close_menu_during_answer_fade_discards_the_reply() -> void:
	var menu := Node.new()
	add_child(menu)
	var card := PromptCard.new("Quit?", "", "Yes", "No")
	card.animate = true
	menu.add_child(card)
	var answers: Array = []
	_answer_into(card, answers)
	await _frames(1)
	card.ok_button.pressed.emit()
	_close_on_next_frame(menu)
	await _frames(10)
	assert_array(answers).is_empty()


func _pick_into(card, main: Node, answers: Array) -> void:
	answers.append(await card.pick(main, {}))


func test_block_card_returns_after_one_frame(click_away: bool, test_parameters := [[true], [false]]) -> void:
	const Boot := preload("res://test/e2e/e2e_boot.gd")
	const Block := preload("res://scripts/hud/block_choice.gd")
	var harness: Variant = ProjectSettings.get_setting("niemandsland/harness_mode")
	Boot.arm_harness_mode()
	var before := Boot.root_children(get_tree())
	var main: Node = load(Boot.MAIN_SCENE).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	var tray := RegimentTray.new()
	main.add_child(tray)
	var card := Block.new(_unit("turn", []), tray, true)
	var answers: Array = []
	main._solo_owner_active_key = "turn"
	_pick_into(card, main, answers)
	main.remove_child(card)
	if click_away:
		card.cancel_button.pressed.emit()
	await _frames(1)
	assert_array(answers).is_empty()
	main.add_child(card)
	if not click_away:
		await _frames(1)
		card.cancel_button.pressed.emit()
	await _frames(3)
	assert_array(answers).contains_exactly(["pivot:0.0"])
	assert_bool(main._solo_owner_cancel.has("turn")).is_false()
	assert_bool(CoreActivation.replace_pick.is_empty()).is_true()
	assert_bool(tray.preview.is_empty()).is_true()
	main.free()
	ProjectSettings.set_setting("niemandsland/harness_mode", harness)
	Boot.free_stray_root_nodes(get_tree(), before)


func test_menu_gets_yes_only_after_it_returns() -> void:
	var menu := Node.new()
	add_child(menu)
	var card := PromptCard.new("Quit?", "", "Yes", "No")
	menu.add_child(card)
	var answers: Array = []
	_answer_into(card, answers)
	card.ok_button.pressed.emit()
	remove_child(menu)
	await _frames(1)
	assert_array(answers).is_empty()
	add_child(menu)
	await _frames(3)
	assert_array(answers).contains_exactly([true])
	menu.free()


func test_card_freed_before_first_frame_cancels_recorded_yes() -> void:
	var card := PromptCard.new("Quit?", "", "Yes", "No")
	add_child(card)
	var answers: Array = []
	_answer_into(card, answers)
	card.ok_button.pressed.emit()
	assert_array(card._outcome).contains_exactly([true])
	card.free()
	await _frames(2)
	assert_array(answers).is_empty()
