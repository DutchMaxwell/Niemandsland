extends GdUnitTestSuite
## A panel closed before its next-frame follow-up must not resume a method on the freed node.
## Each case starts the follow-up and closes the panel in the same frame. On the old code the engine
## writes "Resumed function ... after await, but class instance is gone" to the run log;
## the proof is a grep for that line, not only the case colour.

const DIALOG_SCRIPT := "res://scripts/whats_new_dialog.gd"
const STATE := "user://closed_panels_resume_test.cfg"


func after_test() -> void:
	DirAccess.remove_absolute(STATE)


func _frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


## A process_frame callback runs before the coroutine waiting on that same signal resumes.
func _close_on_next_frame(node: Node) -> void:
	get_tree().process_frame.connect(func() -> void: node.free(), CONNECT_ONE_SHOT)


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
