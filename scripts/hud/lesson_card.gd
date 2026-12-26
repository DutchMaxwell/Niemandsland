class_name LessonCard
extends PanelContainer
## One instruction at a time, below the top bar or beside the open Battle Log.

signal continue_pressed
signal skip_pressed
signal leave_pressed
signal stay_pressed
signal retry_pressed
signal action_pressed(fixture: String)

var chapter_title := ""
var _header: Label
var _battle_log: BattleLogPanel
var _beside_grid := false
var _step_text: Label
var _rule: Label
var _progress: Label
var _action: Button
var _action_fixture := ""
var _continue: Button
var _skip: Button
var _leave: Button
var _chapter_list: Button
var _stay: Button
var _retry: Button


func _ready() -> void:
	HouseStyle.apply(self)
	set_beside_grid(false)
	offset_top = 72
	offset_bottom = 72
	grow_vertical = Control.GROW_DIRECTION_END
	mouse_filter = Control.MOUSE_FILTER_STOP
	var content := VBoxContainer.new()
	content.name = "Content"
	content.add_theme_constant_override(&"separation", HouseStyle.GAP_ROW)
	add_child(content)
	var header_row := HouseStyle.panel_header("TRIAL BY FIRE · " + chapter_title, true)
	_header = header_row.get_child(0) as Label
	(header_row.get_node("CloseButton") as Button).pressed.connect(func() -> void: leave_pressed.emit())
	content.add_child(header_row)
	_step_text = HouseStyle.label("", HouseStyle.BODY)
	_step_text.name = "StepText"
	_step_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_step_text.custom_minimum_size.x = 380
	content.add_child(_step_text)
	_rule = HouseStyle.label("", HouseStyle.CAPTION)
	_rule.name = "Rule"
	content.add_child(_rule)
	_progress = HouseStyle.label("", HouseStyle.SMALL)
	_progress.name = "Progress"
	content.add_child(_progress)
	_action = _add_button(content, "ActionButton", "", HouseStyle.BUTTON)
	_continue = _add_button(content, "ContinueButton", "Continue", HouseStyle.PRIMARY)
	_skip = _add_button(content, "SkipButton", "Skip step", HouseStyle.BUTTON)
	_leave = _add_button(content, "LeaveButton", "Leave lesson", HouseStyle.BUTTON)
	_retry = _add_button(content, "RetryButton", "Try again", HouseStyle.PRIMARY)
	_chapter_list = _add_button(content, "ChapterListButton", "Chapter list", HouseStyle.PRIMARY)
	_stay = _add_button(content, "StayButton", "Stay on the table", HouseStyle.BUTTON)
	_continue.pressed.connect(func() -> void: continue_pressed.emit())
	_skip.pressed.connect(func() -> void: skip_pressed.emit())
	_leave.pressed.connect(func() -> void: leave_pressed.emit())
	_chapter_list.pressed.connect(func() -> void: leave_pressed.emit())
	_stay.pressed.connect(func() -> void: stay_pressed.emit())
	_retry.pressed.connect(func() -> void: retry_pressed.emit())
	_action.pressed.connect(func() -> void: action_pressed.emit(_action_fixture))
	_continue.hide()
	_action.hide()
	_chapter_list.hide()
	_stay.hide()


func _add_button(parent: Control, node_name: String, text: String, variant: StringName) -> Button:
	var button := HouseStyle.button(text, variant)
	button.name = node_name
	parent.add_child(button)
	return button


## Move the lesson beside the open log so the player can read both. The grid already
## gives the card a dedicated column on the right.
func bind_battle_log(panel: BattleLogPanel) -> void:
	_battle_log = panel
	panel.open_changed.connect(func(_open: bool) -> void: set_beside_grid(_beside_grid))
	set_beside_grid(_beside_grid)


## The editor's last column ends 20 px from the right edge, below its header.
func set_beside_grid(beside: bool) -> void:
	_beside_grid = beside
	anchor_left = 1.0 if beside else 0.5
	anchor_right = anchor_left
	offset_right = -20 if beside else 210
	if not beside and is_instance_valid(_battle_log) and _battle_log.is_open():
		offset_right = _battle_log.offset_left - HouseStyle.GAP_ROW
	offset_left = offset_right - 420


func show_step(index: int, total: int, step: Dictionary) -> void:
	_retry.hide()
	_header.text = ("TRIAL BY FIRE · " + chapter_title).to_upper()
	_step_text.text = String(step.get("text", ""))
	var rule := String(step.get("rule", ""))
	_rule.text = "Rules " + OPRApiClient._display_version(OPRApiClient.rules_core_version("gf"))
	_rule.visible = not rule.is_empty()
	_progress.text = "Step %d of %d" % [index + 1, total]
	_progress.show()
	var checks: Array = step.get("all", [])
	_continue.visible = checks.any(func(entry: Dictionary) -> bool:
		return entry.get("check") == "counter_grew" and entry.get("args", {}).get("key") == "continue"
	)
	var action: Dictionary = step.get("action", {})
	_action_fixture = String(action.get("fixture", ""))
	_action.text = String(action.get("label", ""))
	_action.visible = not action.is_empty()
	_skip.show()
	_leave.show()
	_chapter_list.hide()
	_stay.hide()


func show_complete(title: String, verdict := "") -> void:
	_show_result(title, "Chapter complete ✓" if verdict.is_empty() else "Chapter complete ✓\n%s" % verdict)


func show_skipped() -> void:
	_show_result(chapter_title, "Chapter skipped. You can try it again from the chapter list.")


## The chapter's squad is gone: no further step, only a new try or the chapter list.
func show_lost() -> void:
	_show_result(chapter_title, "Your squad was wiped out, so this lesson cannot go on. Try again starts the lesson over.")
	_stay.hide()
	_retry.show()


func _show_result(title: String, message: String) -> void:
	_retry.hide()
	_header.text = ("TRIAL BY FIRE · " + title).to_upper()
	_step_text.text = message
	_rule.hide()
	_progress.hide()
	_continue.hide()
	_action.hide()
	_skip.hide()
	_leave.hide()
	_chapter_list.show()
	_stay.show()
