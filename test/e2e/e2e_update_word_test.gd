extends GdUnitTestSuite
## The main menu as the game shows it looks at what an earlier update has left.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _menu: Node
var _root_before: Array
var _scene_before: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	UpdateChecker.set_enabled(false)
	(load("res://scripts/self_updater.gd") as GDScript).set("_menu_was_there", false)
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	UpdateRecord.lock_port = server.get_local_port()
	server.stop()
	_root_before = E2EBoot.root_children(get_tree())
	_scene_before = get_tree().current_scene


func after_test() -> void:
	_menu.queue_free()
	await get_tree().process_frame
	get_tree().current_scene = _scene_before
	_menu = null
	UpdateRecord.free_lock()
	UpdateRecord.new(SelfUpdater.place_of(OS.get_executable_path())).close()
	InstallSwap.remove(ProjectSettings.globalize_path("user://_update_word"))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


# The update that laid this version here is not waited for any more, and every file is the new one.
func test_the_menu_looks_at_what_an_update_has_left() -> void:
	var home := ProjectSettings.globalize_path("user://_update_word")
	var place := home.path_join("Niemandsland.app")
	var record := UpdateRecord.new(SelfUpdater.place_of(OS.get_executable_path()))
	assert_bool(record.begin("the version before", {place: {"new": {}, "old": {"/old": "gone"}}})).is_true()
	assert_bool(DirAccess.dir_exists_absolute(record.home.get_base_dir().path_join("niemandsland-update-" + record.id))).is_false()
	await _open_menu()
	assert_str(record.state()).is_empty()


func _open_menu() -> void:
	_menu = load("res://scenes/startup_menu.tscn").instantiate()
	get_tree().root.add_child(_menu)
	get_tree().current_scene = _menu   # as in the game: only the current scene speaks for it
	await E2EBoot.settle(get_tree())
