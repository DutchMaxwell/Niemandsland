extends GdUnitTestSuite
## A save named when the program starts opens once; a return to the menu stays on the menu.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const MENU := "res://scenes/startup_menu.tscn"
const MAIN := "res://scenes/main.tscn"
const SAVE := "user://start_file_once_test.nml"


class StartFileProbe extends "res://scripts/startup_menu.gd":
	func _get_save_from_cmdline(user_args = PackedStringArray(), args = PackedStringArray()) -> String:
		return "user://start_file_once_test.nml" if FileAccess.file_exists("user://start_file_once_test.nml") else ""

	func _maybe_check_for_updates() -> void:
		pass


var _roots: Array
var _scene_before: Node
var _pending: Variant
var _harness: Variant


func before_test() -> void:
	_pending = ProjectSettings.get_setting("niemandsland/pending_load_path", null)
	_harness = ProjectSettings.get_setting("niemandsland/harness_mode", null)
	_roots = E2EBoot.root_children(get_tree())
	_scene_before = get_tree().current_scene
	E2EBoot.arm_harness_mode()
	var state := {"version": SaveManager.SAVE_VERSION, "rules_version": OPRApiClient.rules_core_version("gf"),
		"table": {}, "game_units": [], "objects": []}
	FileAccess.open(SAVE, FileAccess.WRITE).store_string(JSON.stringify(state))
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")


func after_test() -> void:
	ProjectSettings.set_setting("niemandsland/pending_load_path", _pending)
	ProjectSettings.set_setting("niemandsland/harness_mode", _harness)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	var scene := get_tree().current_scene
	if scene != null and scene != _scene_before:
		scene.queue_free()
		await get_tree().process_frame
	get_tree().current_scene = _scene_before
	E2EBoot.free_stray_root_nodes(get_tree(), _roots)
	var script = load("res://scripts/startup_menu.gd")
	script.set("_start_file_opened", false)


func _scene_is(path: String) -> bool:
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path.ends_with(path)


func test_the_start_save_opens_the_table_once_and_the_next_menu_stands(timeout := 90000) -> void:
	var first: Node = load(MENU).instantiate()
	first.set_script(StartFileProbe)
	get_tree().root.add_child(first)
	get_tree().current_scene = first
	await E2EBoot.settle(get_tree())
	var deadline := Time.get_ticks_msec() + 30000
	while not _scene_is(MAIN) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(_scene_is(MAIN)).override_failure_message("the start file did not open the table").is_true()
	if not _scene_is(MAIN):
		return
	await E2EBoot.settle(get_tree())
	var main_scene := get_tree().current_scene
	main_scene.queue_free()
	await get_tree().process_frame
	E2EBoot.free_stray_root_nodes(get_tree(), _roots)
	get_tree().current_scene = null

	var second: Node = load(MENU).instantiate()
	second.set_script(StartFileProbe)
	get_tree().root.add_child(second)
	get_tree().current_scene = second
	await E2EBoot.settle(get_tree())
	assert_bool(_scene_is(MENU)).override_failure_message("the start file reopened the table instead of the menu").is_true()
	assert_object(second.find_child("MenuButtons", true, false)).override_failure_message("the menu did not stand on the second entry").is_not_null()
	assert_str(str(ProjectSettings.get_setting("niemandsland/pending_load_path", ""))).is_equal("")
