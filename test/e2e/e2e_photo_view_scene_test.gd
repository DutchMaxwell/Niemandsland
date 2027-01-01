extends GdUnitTestSuite
## Photo view and leaving the table: F9 in the frame before a deferred scene change must not hide the next menu,
## and taking the table out of the tree while the view is on must put the masks and windows back.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Replaced := preload("res://test/support/replaced_table_facade.gd")
const MENU := "scenes/startup_menu.tscn"

var _main: Node
var _root_before: Array
var _scene_before: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	UpdateChecker.set_enabled(false)
	_root_before = E2EBoot.root_children(get_tree())
	_scene_before = get_tree().current_scene
	_main = load(E2EBoot.MAIN_SCENE).instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await E2EBoot.settle(get_tree())


func after_test() -> void:
	var scene := get_tree().current_scene
	if scene != null and scene != _scene_before:
		scene.queue_free()
	await get_tree().process_frame
	get_tree().current_scene = _scene_before
	_main = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _view_on() -> bool:
	var v := _main.get_node_or_null("PhotoView")
	return v != null and bool(v.call("is_on"))


func _key(code: Key, pressed := true) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = pressed
	get_tree().root.push_input(key)


func _tap(code: Key) -> void:
	_key(code, true)
	_key(code, false)


func _in_menu() -> bool:
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path.ends_with(MENU)


func test_end_battle_then_f9_before_the_deferred_scene_change_keeps_the_next_menu_visible() -> void:
	var root := get_tree().root
	var full := root.canvas_cull_mask
	_tap(KEY_F9)
	await get_tree().create_timer(1.7).timeout
	assert_bool(_view_on()).is_true()
	_tap(KEY_F9)
	await get_tree().process_frame
	assert_bool(_view_on()).is_false()
	Replaced.end_battle_confirmed(_main)
	_key(KEY_F9)
	_key(KEY_F9, false)
	assert_bool(_view_on()).override_failure_message("F9 entered while the table was being left").is_false()
	assert_int(root.canvas_cull_mask).override_failure_message("the root mask was left hidden during the scene change").is_equal(full)
	var deadline := Time.get_ticks_msec() + 30000
	while not _in_menu() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(_in_menu()).override_failure_message("the main menu did not come").is_true()
	assert_int(root.canvas_cull_mask).override_failure_message("the next menu would be invisible").is_equal(full)


func test_taking_the_table_out_of_the_tree_restores_the_view() -> void:
	var root := get_tree().root
	var full := root.canvas_cull_mask
	_tap(KEY_F9)
	await get_tree().create_timer(1.7).timeout
	assert_bool(_view_on()).is_true()
	assert_int(root.canvas_cull_mask).is_equal(0)
	var parent := _main.get_parent()
	parent.remove_child(_main)
	assert_int(root.canvas_cull_mask).override_failure_message("the root mask stayed hidden after the table left the tree").is_equal(full)
	parent.add_child(_main)
	get_tree().current_scene = _main
