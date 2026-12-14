extends GdUnitTestSuite
## Exercise the Classic overlay on the actual table without writing player progress.

const Boot := preload("res://test/e2e/e2e_boot.gd")

var _before: Array
var _runner: GdUnitSceneRunner


func before_test() -> void:
	_before = Boot.root_children(get_tree())
	Boot.arm_harness_mode()
	_runner = scene_runner(Boot.MAIN_SCENE)
	await Boot.settle(get_tree())


func after_test() -> void:
	Boot.free_stray_root_nodes(get_tree(), _before)
	_runner = null


func test_trails_reveals_start_and_keeps_exits_clear_of_round_controls(timeout := 60000) -> void:
	var main := _runner.scene()
	var panel := main.get_node("UI/HUD/LeftPanelScroll") as ScrollContainer
	panel.show()
	var start := panel.find_child("StartGameButton", true, false) as Button
	assert_object(start).is_not_null()
	if start == null:
		return
	var director: TutorialDirector = auto_free(TutorialDirector.new())
	main.add_child(director)
	director.setup({"left_panel": panel, "start_game_button": start})
	await Boot.settle(get_tree())
	# Reproduce the long menu on a populated table even with the empty test harness.
	var spacer: Control = auto_free(Control.new())
	spacer.custom_minimum_size.y = panel.size.y
	var column := start.get_parent()
	column.add_child(spacer)
	column.move_child(spacer, start.get_index())
	await Boot.settle(get_tree())
	panel.scroll_vertical = 0
	assert_bool(panel.get_global_rect().intersects(start.get_global_rect())).is_false()
	director.begin(null, "W7")
	await Boot.settle(get_tree())
	var coach := director.get_node("TutorialCoachMark") as TutorialCoachMark
	assert_bool(start.is_visible_in_tree()).is_true()
	assert_bool(panel.get_global_rect().encloses(start.get_global_rect())).is_true()
	var exits := coach.find_children("*", "Button", true, false)
	assert_int(exits.size()).is_equal(2)
	var round_buttons: Array[Button] = []
	var round_presses: Array[String] = []
	for control: Button in main.find_children("*", "Button", true, false):
		if control.is_visible_in_tree() and control.text.begins_with("Next Round"):
			round_buttons.append(control)
			control.pressed.connect(func() -> void: round_presses.append("pressed"))
	assert_array(round_buttons).is_not_empty()
	for exit_button: Button in exits:
		assert_bool(exit_button.is_visible_in_tree()).is_true()
		var rect := exit_button.get_global_rect()
		assert_bool(main.get_viewport().get_visible_rect().encloses(rect)).is_true()
		for control in round_buttons:
			assert_bool(rect.intersects(control.get_global_rect())).is_false()
		if exit_button.text == "END TUTORIAL":
			Boot.click_canvas(main.get_viewport(), rect.get_center(), true)
			Boot.click_canvas(main.get_viewport(), rect.get_center(), false)
	assert_bool(coach.visible).is_false()
	assert_array(round_presses).is_empty()


func test_trails_from_closed_menu_guides_the_player_to_start(timeout := 60000) -> void:
	var main := _runner.scene()
	var panel := main.get_node("UI/HUD/LeftPanelScroll") as ScrollContainer
	var menu := main.get_node("UI/HUD/HamburgerButton") as Button
	var start := panel.find_child("StartGameButton", true, false) as Button
	var director: TutorialDirector = auto_free(TutorialDirector.new())
	main.add_child(director)
	director.setup({"hamburger": menu, "left_panel": panel, "start_game_button": start})
	panel.hide()
	director.begin(null, "W7")
	await Boot.settle(get_tree())
	var coach := director.get_node("TutorialCoachMark") as TutorialCoachMark
	var prompt := coach.find_children("*", "Label", true, false).back() as Label
	assert_bool(start.is_visible_in_tree()).is_false()
	assert_str(prompt.text.to_lower()).contains("menu")
	var center := menu.get_global_rect().get_center()
	Boot.click_canvas(main.get_viewport(), center, true)
	Boot.click_canvas(main.get_viewport(), center, false)
	await Boot.settle(get_tree())
	assert_bool(start.is_visible_in_tree()).is_true()
	assert_bool(panel.get_global_rect().encloses(start.get_global_rect())).is_true()
	assert_str(prompt.text).contains("Start Game")
