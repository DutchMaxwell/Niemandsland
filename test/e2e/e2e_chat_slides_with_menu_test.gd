extends GdUnitTestSuite
## The in-game chat panel sits in the bottom-left corner while the side menu is closed, slides right of the
## menu (gap kept) while it opens, slides back while it closes, and never overlaps the menu or the dice
## window, at UI scale 1.0 and 2.0.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

## The HUD panels' outer margin and the gap between neighbouring panels (canvas units).
const MARGIN := 10.0
const GAP := 10.0
## Frames that outlast the menu's fade (0.2 s in, 0.15 s out) at the runner's 1/60 s step.
const SETTLE_FRAMES := 30

var _root_before: Array
var _scale_before: float


func before_test() -> void:
	_root_before = E2EBoot.root_children(get_tree())
	_scale_before = get_tree().root.content_scale_factor


func after_test() -> void:
	get_tree().root.content_scale_factor = _scale_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func test_the_chat_follows_the_side_menu_and_overlaps_nothing() -> void:
	E2EBoot.arm_harness_mode()
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	await runner.simulate_frames(4)
	var chat: Control = main._chat_panel
	var menu: Control = main.left_panel_scroll
	var dice: Control = main._dice_panel
	chat.visible = true
	for ui_scale: float in [1.0, 2.0]:
		get_tree().root.content_scale_factor = ui_scale
		await runner.simulate_frames(SETTLE_FRAMES, 17)
		var tag := "UI scale %s" % ui_scale
		assert_bool(menu.visible).override_failure_message(tag + ": the menu starts closed").is_false()
		_assert_clear_of(chat, dice, tag + ", menu closed")
		assert_float(chat.get_global_rect().position.x).override_failure_message(
			tag + ": closed menu, chat left edge %.1f" % chat.get_global_rect().position.x).is_equal_approx(MARGIN, 0.5)

		main._on_hamburger_pressed()
		await runner.simulate_frames(3, 17)
		var moving := chat.get_global_rect().position.x
		var open_left := menu.get_global_rect().end.x + GAP
		assert_float(moving).override_failure_message(tag + ": opening, the chat is at %.1f, not on its way to %.1f"
			% [moving, open_left]).is_between(MARGIN + 0.5, open_left - 0.5)
		await runner.simulate_frames(SETTLE_FRAMES, 17)
		assert_float(chat.get_global_rect().position.x).override_failure_message(
			tag + ": open menu, chat left edge %.1f" % chat.get_global_rect().position.x).is_equal_approx(open_left, 0.5)
		_assert_clear_of(chat, menu, tag + ", menu open")
		_assert_clear_of(chat, dice, tag + ", menu open")

		main._on_hamburger_pressed()
		await runner.simulate_frames(3, 17)
		moving = chat.get_global_rect().position.x
		assert_float(moving).override_failure_message(tag + ": closing, the chat is at %.1f" % moving) \
			.is_between(MARGIN + 0.5, open_left - 0.5)
		await runner.simulate_frames(SETTLE_FRAMES, 17)
		assert_float(chat.get_global_rect().position.x).override_failure_message(
			tag + ": closed again, chat left edge %.1f" % chat.get_global_rect().position.x).is_equal_approx(MARGIN, 0.5)


func _assert_clear_of(chat: Control, other: Control, where: String) -> void:
	var a := chat.get_global_rect()
	var b := other.get_global_rect()
	assert_bool(a.intersects(b)).override_failure_message("%s: chat %s overlaps %s %s" % [where, a, other.name, b]) \
		.is_false()
