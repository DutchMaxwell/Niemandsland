extends GdUnitTestSuite
## The way from the main menu to the table, with code of the menu still waiting for the next frame: the other direction of
## e2e_back_to_menu_test.gd. The menu watches the table's load frame by frame and changes the scene when it is through.
##
## Real: scenes/startup_menu.tscn as the current scene, its own hand-over, the real table scene.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const BackToMenu := preload("res://test/e2e/e2e_back_to_menu_test.gd")
const MENU_SCENE := "res://scenes/startup_menu.tscn"

var _menu: Node
var _root_before: Array
var _scene_before: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	UpdateChecker.set_enabled(false)
	_root_before = E2EBoot.root_children(get_tree())
	_scene_before = get_tree().current_scene
	_menu = load(MENU_SCENE).instantiate()
	get_tree().root.add_child(_menu)
	get_tree().current_scene = _menu   # as in the game: only the current scene is taken away
	await E2EBoot.settle(get_tree())


func after_test() -> void:
	var scene := get_tree().current_scene
	if scene != null and scene != _scene_before:
		scene.queue_free()
	await get_tree().process_frame
	get_tree().current_scene = _scene_before
	_menu = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


@warning_ignore("unused_parameter")
func test_no_code_of_the_menu_goes_on_without_a_tree(timeout := 120000) -> void:
	await _leave_for_the_table()


## The table's scene can still be loaded when the menu asks for it: then the menu leaves in the same frame, without a wait of its own.
@warning_ignore("unused_parameter")
func test_nor_when_the_table_is_loaded_already(timeout := 120000) -> void:
	var held: PackedScene = load(E2EBoot.MAIN_SCENE)
	await _leave_for_the_table()
	assert_object(held).is_not_null()


func _leave_for_the_table() -> void:
	var seen := {"turns": 0, "without_tree": 0}
	_wait_in_the_menu(seen)   # before the hand-over and with one turn behind it, so the count is never empty
	await get_tree().process_frame
	_menu.call("_transition_to_game")
	_wait_in_the_menu(seen)   # after the menu's own wait, so its turn comes after the menu's in every frame
	var deadline := Time.get_ticks_msec() + 60000
	while not _at_the_table() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(_at_the_table()).override_failure_message("the table did not come").is_true()
	await E2EBoot.settle(get_tree())
	assert_bool(is_instance_valid(_menu)).override_failure_message("the menu is still there").is_false()
	assert_int(seen.turns).override_failure_message("the wait in the menu never had a turn").is_greater(0)
	assert_int(seen.without_tree).override_failure_message("code of the menu went on after the menu had left the tree").is_equal(0)


func _wait_in_the_menu(seen: Dictionary) -> void:
	var wait := BackToMenu.LateWait.new()
	wait.seen = seen
	_menu.add_child(wait)
	wait.run()


func _at_the_table() -> bool:
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path == E2EBoot.MAIN_SCENE
