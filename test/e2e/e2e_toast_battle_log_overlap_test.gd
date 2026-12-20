extends GdUnitTestSuite
## E2E: a table notice or an AI explanation sits in the status lane at 124 px. With the Battle Log open
## that lane lies on the log's own control row (filter, Export, Copy), so the player could not read or
## click the row until the notice went away. The notice moves below the open log; closed, it keeps its lane.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const LANE_TOAST_PX := 124.0   # main.gd STATUS_LANE_TOAST, the lane with the log closed

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _window_before: Vector2i


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_window_before = get_tree().root.size
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	get_tree().root.size = _window_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func test_a_notice_leaves_the_open_logs_control_row_uncovered() -> void:
	await _open_log()
	SoloHarness.show_notice(_main, "x".repeat(40))
	await _runner.simulate_frames(2)
	_assert_row_clear(SoloHarness.notice_label(_main), "a notice")


func test_an_explanation_leaves_export_clickable_with_the_log_open() -> void:
	await _open_log()
	SoloHarness.show_explanation(_main, "NACHTMAHR: " + "y".repeat(40))
	await _runner.simulate_frames(2)
	_assert_row_clear(_explanation(), "an explanation")
	var panel: BattleLogPanel = _main.battle_log_panel
	var exports := [0]
	var copies := [0]
	panel.export_requested.connect(func() -> void: exports[0] += 1)
	panel.copy_requested.connect(func() -> void: copies[0] += 1)
	await _click(_button(panel, "Export"))
	assert_int(exports[0]).override_failure_message("the Export click did not reach the button").is_equal(1)
	SoloHarness.show_explanation(_main, "NACHTMAHR: " + "y".repeat(40))
	await _runner.simulate_frames(2)
	await _click(_button(panel, "Copy"))
	assert_int(copies[0]).override_failure_message("the Copy click did not reach the button").is_equal(1)
	SoloHarness.show_explanation(_main, "NACHTMAHR: " + "y".repeat(40))
	await _runner.simulate_frames(2)
	var filter := _filter(panel)
	await _click(filter)
	assert_bool(filter.get_popup().visible).override_failure_message("the filter click did not open its list").is_true()
	filter.get_popup().hide()


func test_opening_the_log_under_a_standing_notice_moves_the_notice() -> void:
	SoloHarness.show_explanation(_main, "NACHTMAHR: " + "y".repeat(40))
	await _runner.simulate_frames(2)
	await _open_log()
	_assert_row_clear(_explanation(), "a standing explanation")


func test_the_row_stays_clear_in_a_small_window() -> void:
	get_tree().root.size = Vector2i(1280, 720)
	await _runner.simulate_frames(2)
	await _open_log()
	SoloHarness.show_notice(_main, "x".repeat(40))
	await _runner.simulate_frames(2)
	_assert_row_clear(SoloHarness.notice_label(_main), "a notice at 1280x720")


func test_the_lane_is_unchanged_with_the_log_closed() -> void:
	assert_bool(_main.battle_log_panel.is_open()).is_false()
	SoloHarness.show_notice(_main, "x".repeat(40))
	await _runner.simulate_frames(2)
	assert_float(SoloHarness.notice_label(_main).position.y).is_equal(LANE_TOAST_PX)
	SoloHarness.show_explanation(_main, "NACHTMAHR: " + "y".repeat(40))
	await _runner.simulate_frames(2)
	assert_float(_explanation().position.y).is_equal(LANE_TOAST_PX)


func _open_log() -> void:
	_main.battle_log_panel.set_open(true)
	await _runner.simulate_frames(2)


func _explanation() -> Label:
	return _main.get_node_or_null("UI/SoloActionToast") as Label


func _assert_row_clear(toast: Label, what: String) -> void:
	assert_bool(toast != null and toast.is_visible_in_tree()).override_failure_message("%s is not on screen" % what).is_true()
	if toast == null:
		return
	var row := _button(_main.battle_log_panel, "Export").get_parent() as Control
	var t := toast.get_global_rect()
	var r := row.get_global_rect()
	assert_bool(t.intersects(r)) \
		.override_failure_message("%s %s covers the Battle Log control row %s" % [what, t, r]) \
		.is_false()


## Clicks the lower edge of a control: on main the notice covered the row's lower 10 px, so a click there
## is where a covered button lost its press.
func _click(c: Control) -> void:
	var r := c.get_global_rect()
	var at := Vector2(r.get_center().x, r.end.y - 4.0)
	E2EBoot.click_canvas(_main.get_viewport(), at, true)
	E2EBoot.click_canvas(_main.get_viewport(), at, false)
	await _runner.simulate_frames(2)


func _button(node: Node, text: String) -> Button:
	for c in node.find_children("*", "Button", true, false):
		if (c as Button).text == text and not c is OptionButton:
			return c as Button
	return null


func _filter(node: Node) -> OptionButton:
	var found := node.find_children("*", "OptionButton", true, false)
	return found[0] as OptionButton if not found.is_empty() else null
