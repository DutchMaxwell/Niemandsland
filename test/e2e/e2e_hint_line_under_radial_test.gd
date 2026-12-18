extends GdUnitTestSuite
## E2E - the hover hint line never draws across the radial wheel (acceptance 0.3.16). A wheel opened low on the
## screen sat under the bottom hint line ("Drag: move · R (hold) …") and lost its upper wedges. Real: main.tscn's
## hint line and radial wheel and their wiring; constructed: the hovered node and the wheel's two items.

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
	_main = null
	_runner = null


func test_a_wheel_opened_low_hides_the_hint_line() -> void:
	var hints := _main.get_node("ControlHintsController") as ControlHintsController
	var line := hints.get_node("ControlHints") as PanelContainer
	var wheel: RadialMenu = _main.radial_menu_controller.radial_menu
	assert_object(wheel).is_not_null()
	var obj: Node3D = auto_free(Node3D.new())
	obj.add_to_group("selectable")
	add_child(obj)
	hints.on_hover_changed(obj)
	await get_tree().create_timer(ControlHintsController.DWELL_SEC + 0.1).timeout
	assert_bool(line.visible).is_true()
	var items: Array[RadialMenu.RadialMenuItem] = [
		RadialMenu.RadialMenuItem.new("a", "Activate"), RadialMenu.RadialMenuItem.new("b", "Info")]
	var low := Vector2(get_viewport().get_visible_rect().size.x * 0.5, get_viewport().get_visible_rect().size.y - 40.0)
	wheel.open(low, items)
	await _runner.simulate_frames(2)
	assert_bool(line.visible).override_failure_message("the hint line draws across the open wheel").is_false()
	hints.on_hover_changed(obj)   # the cursor still rests on the unit under the wheel
	await get_tree().create_timer(ControlHintsController.DWELL_SEC + 0.1).timeout
	assert_bool(line.visible).override_failure_message("the hint line came back over the open wheel").is_false()
	wheel.close()
