extends GdUnitTestSuite
## The slide-out game menu's scrollbar sits centred in the gap between the menu lines' right edge and the
## panel's outer edge: the same space on both sides of the drawn bar, at UI scale 1.0 and 2.0, and the
## menu lines keep the width they had when the bar sat against them.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

## Allowed difference between the two gaps, in screen pixels.
const TOLERANCE_PX := 1.0
## The column's height for the test, in canvas units: shorter than the menu, so the scrollbar shows.
const SHORT_COLUMN_HEIGHT := 300.0
## A column taller than the whole menu (canvas units), so no scrollbar shows.
const TALL_COLUMN_HEIGHT := 3000

var _root_before: Array
var _scale_before: float


func before_test() -> void:
	_root_before = E2EBoot.root_children(get_tree())
	_scale_before = get_tree().root.content_scale_factor


func after_test() -> void:
	get_tree().root.content_scale_factor = _scale_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func test_the_scrollbar_is_centred_between_the_lines_and_the_panel_edge() -> void:
	E2EBoot.arm_harness_mode()
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	await runner.simulate_frames(4)
	var column: ScrollContainer = main.left_panel_scroll
	column.visible = true
	column.modulate.a = 1.0
	# A short window: the headless window is tall enough for the whole menu at UI scale 1.0, and a menu that
	# fits shows no scrollbar. The column keeps its width; only its height (canvas units) shrinks.
	column.anchor_bottom = 0.0
	column.offset_bottom = column.offset_top + SHORT_COLUMN_HEIGHT
	for ui_scale: float in [1.0, 2.0]:
		get_tree().root.content_scale_factor = ui_scale
		await runner.simulate_frames(4)
		var bar := column.get_v_scroll_bar()
		assert_bool(bar.visible).override_failure_message(
			"the menu does not overflow at UI scale %s, so there is no scrollbar to measure" % ui_scale).is_true()
		var line: Button = main.import_opr_btn
		var panel := column.get_theme_stylebox(&"panel")
		var drawn := _drawn_grabber(bar)
		var gap_lines := (drawn.position.x - line.get_global_rect().end.x) * ui_scale
		var gap_edge := (column.get_global_rect().end.x - drawn.end.x) * ui_scale
		assert_float(gap_lines).override_failure_message(
			"UI scale %s: the bar touches the menu lines (gap %.1f px)" % [ui_scale, gap_lines]).is_greater(TOLERANCE_PX)
		assert_float(absf(gap_lines - gap_edge)).override_failure_message(
			"UI scale %s: gap to the lines %.1f px, gap to the panel edge %.1f px" % [ui_scale, gap_lines, gap_edge]
		).is_less_equal(TOLERANCE_PX)
		# The lines keep their width: the panel's left padding on both sides plus the drawn bar.
		var pad := panel.get_margin(SIDE_LEFT)
		assert_float(line.size.x).override_failure_message("UI scale %s: the menu lines changed width" % ui_scale) \
			.is_equal_approx(column.size.x - 2.0 * pad - drawn.size.x, 0.5)


## The part of the vertical scrollbar the grabber is drawn on, in canvas units: the bar's rect grown by the
## grabber's expand margins (a negative margin draws the grabber inside its rect).
func _drawn_grabber(bar: VScrollBar) -> Rect2:
	var rect := bar.get_global_rect()
	var grabber := bar.get_theme_stylebox(&"grabber")
	if grabber is StyleBoxFlat:
		var g := grabber as StyleBoxFlat
		rect = rect.grow_individual(g.expand_margin_left, 0.0, g.expand_margin_right, 0.0)
	return rect


func test_a_menu_that_fits_keeps_the_same_padding_on_both_sides() -> void:
	E2EBoot.arm_harness_mode()
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	await runner.simulate_frames(4)
	var column: ScrollContainer = main.left_panel_scroll
	column.visible = true
	column.modulate.a = 1.0
	# A window taller than the menu: the column shows no scrollbar, so no padding is lent to one.
	column.anchor_bottom = 0.0
	column.offset_bottom = column.offset_top + TALL_COLUMN_HEIGHT
	await runner.simulate_frames(4)
	assert_bool(column.get_v_scroll_bar().visible).override_failure_message(
		"the menu overflows a %d px column, so this case has a scrollbar" % TALL_COLUMN_HEIGHT).is_false()
	var line: Rect2 = (main.import_opr_btn as Button).get_global_rect()
	var box := column.get_global_rect()
	assert_float(box.end.x - line.end.x).override_failure_message("right padding %.1f, left padding %.1f"
		% [box.end.x - line.end.x, line.position.x - box.position.x]).is_equal_approx(line.position.x - box.position.x, 0.5)
