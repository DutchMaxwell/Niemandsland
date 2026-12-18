extends GdUnitTestSuite
## menu-pages-fit-ui-scale 3.1: Settings at the table draws above the HUD's panels. With the Dice Roller open at UI
## scale 1.5 the Settings sheet overlaps it; where they overlap the pointer is on the sheet, and a click on the top bar
## outside the sheet still reaches the top bar. Real: booted main.tscn, real HUD, real pointer events.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SETTLE_FRAMES := 30

var _root_before: Array
var _scale_before: float


func before_test() -> void:
	_root_before = E2EBoot.root_children(get_tree())
	_scale_before = get_tree().root.content_scale_factor


func after_test() -> void:
	get_tree().root.content_scale_factor = _scale_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


## The control the pointer is on at `at` (canvas units).
func _under(vp: Viewport, at: Vector2) -> Control:
	E2EBoot.motion_canvas(vp, at)
	return vp.gui_get_hovered_control()


func test_settings_covers_the_open_dice_roller_and_the_top_bar_stays_clickable() -> void:
	E2EBoot.arm_harness_mode()
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	await runner.simulate_frames(4)
	get_tree().root.content_scale_factor = 1.5
	var dice := main.get_node("UI/HUD/DiceRollerPanel") as Control
	dice.visible = true
	await runner.simulate_frames(SETTLE_FRAMES, 17)
	var settings: CanvasLayer = main.lighting_panel
	settings.show()
	await runner.simulate_frames(SETTLE_FRAMES, 17)
	var sheet := settings.get("_sheet") as Control
	var overlap := sheet.get_global_rect().intersection(dice.get_global_rect())
	assert_bool(overlap.has_area()).override_failure_message("at UI scale 1.5 the sheet %s must overlap the Dice Roller %s" % [
		sheet.get_global_rect(), dice.get_global_rect()]).is_true()
	var vp := main.get_viewport()
	var on := _under(vp, overlap.get_center())
	assert_bool(on != null and sheet.is_ancestor_of(on)).override_failure_message("where they overlap the pointer is on %s, not the sheet" % [
		on.get_path() if on != null else "nothing"]).is_true()

	var burger := main.get_node("UI/HUD/HamburgerButton") as Button
	var at := burger.get_global_rect().get_center()
	assert_bool(sheet.get_global_rect().has_point(at)).override_failure_message("the top bar button lies outside the sheet").is_false()
	var hits := [0]
	burger.pressed.connect(func() -> void: hits[0] += 1)
	assert_object(_under(vp, at)).override_failure_message("outside the sheet the pointer reaches the top bar").is_same(burger)
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await runner.simulate_frames(3)
	assert_int(hits[0]).override_failure_message("the top bar takes the click").is_equal(1)
	settings.hide()
