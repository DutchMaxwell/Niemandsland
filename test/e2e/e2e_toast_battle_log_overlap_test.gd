extends GdUnitTestSuite
## V3 — the status toast must leave the open Battle Log's control row reachable.
## The panel sits top-centre at 54 px; a toast at 124 px lands on the All / Export / Copy row,
## so a plain notice hides it and a sticky explanation swallows the click.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const EXPLANATION := (
	"NACHTMAHR: the Battle Tank holds the centre and waits for the next round "
	+ "before it advances"
)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _persist_before: bool = true
var _window_before: Vector2i
var _written: Array[String] = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_persist_before = GraphicsSettings.ai_explain_persistent
	GraphicsSettings.ai_explain_persistent = true
	_window_before = get_tree().root.size
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	GraphicsSettings.ai_explain_persistent = _persist_before
	get_tree().root.size = _window_before
	for p in _written:
		DirAccess.remove_absolute(p)
	_written.clear()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _notice_label(text: String) -> Label:
	for n: Node in _main.get_node("UI").find_children("*", "Label", true, false):
		if (
			(n as Label).text == text
			and (n as Label).is_visible_in_tree()
			and not n.is_queued_for_deletion()
		):
			return n as Label
	return null


func _find_button(node: Node, text: String) -> Button:
	if node == null:
		return null
	if node is Button and (node as Button).text == text:
		return node as Button
	for child in node.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


func _find_option(node: Node) -> OptionButton:
	if node == null:
		return null
	if node is OptionButton:
		return node as OptionButton
	for child in node.get_children():
		var found := _find_option(child)
		if found != null:
			return found
	return null


func _controls_row(panel: BattleLogPanel) -> Control:
	var export := _find_button(panel, "Export")
	return export.get_parent() as Control if export != null else null


func _click_control(control: Control) -> void:
	var centre := control.get_global_rect().get_center()
	E2EBoot.click_canvas(_main.get_viewport(), centre, true)
	E2EBoot.click_canvas(_main.get_viewport(), centre, false)


func _track_exported_log_file() -> void:
	if _main == null or _main.battle_log == null:
		return
	for entry in _main.battle_log.entries():
		var text := str((entry as Dictionary)["text"])
		if text.begins_with("Battle Log exported → "):
			var path := text.trim_prefix("Battle Log exported → ")
			if not path.is_empty() and not _written.has(path):
				_written.append(path)


func _assert_notice_clear_of_controls(panel: BattleLogPanel, toast: Label) -> void:
	var row := _controls_row(panel)
	(
		assert_object(row)
		. override_failure_message("the Battle Log panel has no controls row")
		. is_not_null()
	)
	if row == null or toast == null:
		return
	var t := toast.get_global_rect()
	var r := row.get_global_rect()
	(
		assert_bool(t.intersects(r))
		. override_failure_message("toast %s covers the Battle Log control row %s" % [t, r])
		. is_false()
	)


func test_a_notice_leaves_the_open_logs_control_row_uncovered() -> void:
	var panel: BattleLogPanel = _main.battle_log_panel
	panel.set_open(true)
	await _runner.simulate_frames(1)
	var text := "x".repeat(40)
	SoloHarness.show_notice(_main, text)
	await _runner.simulate_frames(1)
	var toast := _notice_label(text)
	assert_object(toast).is_not_null()
	if toast != null:
		_assert_notice_clear_of_controls(panel, toast)


func test_an_explanation_leaves_export_clickable_with_the_log_open() -> void:
	var panel: BattleLogPanel = _main.battle_log_panel
	panel.set_open(true)
	await _runner.simulate_frames(1)
	var row := _controls_row(panel)
	assert_object(row).is_not_null()
	if row == null:
		return
	var export_btn := _find_button(row, "Export")
	var copy_btn := _find_button(row, "Copy")
	var filter := _find_option(row)
	assert_object(export_btn).is_not_null()
	assert_object(copy_btn).is_not_null()
	assert_object(filter).is_not_null()
	if export_btn == null or copy_btn == null or filter == null:
		return
	var export_hits := [0]
	var copy_hits := [0]
	panel.export_requested.connect(func() -> void: export_hits[0] += 1)
	panel.copy_requested.connect(func() -> void: copy_hits[0] += 1)

	SoloHarness.show_explanation(_main, EXPLANATION)
	await _runner.simulate_frames(2)
	_click_control(export_btn)
	await _runner.simulate_frames(2)
	_track_exported_log_file()
	(
		assert_int(export_hits[0])
		. override_failure_message(
			"the Export button did not receive the click under the explanation"
		)
		. is_equal(1)
	)

	SoloHarness.show_explanation(_main, EXPLANATION)
	await _runner.simulate_frames(2)
	_click_control(filter)
	await _runner.simulate_frames(2)
	(
		assert_bool(filter.get_popup().visible)
		. override_failure_message(
			"the Battle Log filter button did not open its popup under the explanation"
		)
		. is_true()
	)
	filter.get_popup().hide()
	await _runner.simulate_frames(1)

	SoloHarness.show_explanation(_main, EXPLANATION)
	await _runner.simulate_frames(2)
	_click_control(copy_btn)
	await _runner.simulate_frames(2)
	(
		assert_int(copy_hits[0])
		. override_failure_message(
			"the Copy button did not receive the click under the explanation"
		)
		. is_equal(1)
	)


func test_opening_the_log_under_a_standing_notice_moves_the_notice() -> void:
	var panel: BattleLogPanel = _main.battle_log_panel
	panel.set_open(false)
	await _runner.simulate_frames(1)
	var text := "x".repeat(40)
	SoloHarness.show_notice(_main, text)
	await _runner.simulate_frames(1)
	var toast := _notice_label(text)
	assert_object(toast).is_not_null()
	if toast == null:
		return
	panel.set_open(true)
	await _runner.simulate_frames(1)
	_assert_notice_clear_of_controls(panel, toast)


func test_the_row_stays_clear_in_a_small_window() -> void:
	get_tree().root.size = Vector2i(1280, 720)
	await _runner.simulate_frames(2)
	var panel: BattleLogPanel = _main.battle_log_panel
	panel.set_open(true)
	await _runner.simulate_frames(1)
	var text := "x".repeat(40)
	SoloHarness.show_notice(_main, text)
	await _runner.simulate_frames(1)
	var toast := _notice_label(text)
	assert_object(toast).is_not_null()
	if toast != null:
		_assert_notice_clear_of_controls(panel, toast)


func test_the_lane_is_unchanged_with_the_log_closed() -> void:
	var panel: BattleLogPanel = _main.battle_log_panel
	panel.set_open(false)
	await _runner.simulate_frames(1)
	SoloHarness.show_explanation(_main, "NACHTMAHR: the lane stays at 124")
	await _runner.simulate_frames(1)
	var toast := _main.get_node_or_null("UI/SoloActionToast") as Label
	assert_object(toast).is_not_null()
	if toast != null:
		assert_float(toast.position.y).is_equal(124.0)
