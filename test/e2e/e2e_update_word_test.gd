extends GdUnitTestSuite
## The main menu as the game shows it answers the game that waits for an update, and looks at what an earlier one has left.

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
	if _menu != null:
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


# The whole game as a second program, started as an update starts it: its menu answers the game that waits for this try.
func test_the_menu_answers_the_game_that_waits() -> void:
	var record := UpdateRecord.new(SelfUpdater.place_of(OS.get_executable_path()))
	assert_bool(record.begin("the version before", {})).is_true()
	var game := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		SelfUpdater.AFTER_UPDATE + record.id])
	var until := Time.get_ticks_msec() + 60_000
	while record.state() == UpdateRecord.OPEN and Time.get_ticks_msec() < until:
		await get_tree().create_timer(0.25).timeout
	assert_str(record.state()).is_equal(UpdateRecord.STARTED)
	assert_bool(OS.is_process_running(game)).is_true()
	OS.kill(game)


func _open_menu() -> void:
	_menu = load("res://scenes/startup_menu.tscn").instantiate()
	get_tree().root.add_child(_menu)
	get_tree().current_scene = _menu   # as in the game: only the current scene speaks for it
	await E2EBoot.settle(get_tree())
