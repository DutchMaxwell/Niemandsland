extends GdUnitTestSuite
## A save made during the set-up, on the REAL scenes/main.tscn: the list total of each seat comes back with the file, and
## no save writes a mission choice that is still open (objective markers, secret markers, VIP spot, dropped relic).

const Boot := preload("res://test/e2e/e2e_boot.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")
const SoloHarness := preload("res://test/support/solo_harness.gd")
const PRACTICE_ARMY := "res://assets/tutorial/tutorial_army_p1.json"
## The `listPoints` of that list.
const PRACTICE_POINTS := 875
const DIR := "user://e2e_setup_save"
const FILE := DIR + "/manual.nml"

var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	DirAccess.make_dir_recursive_absolute(DIR)
	_cleanup_files()
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)


func after_test() -> void:
	MapHost.clear_picks(_main)
	_cleanup_files()
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _cleanup_files() -> void:
	for f in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR.path_join(f))


func _import_army() -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(PRACTICE_ARMY))
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	await Boot.settle(get_tree(), 4)


func test_the_list_total_comes_back_with_the_file(timeout := 90000) -> void:
	await _import_army()
	assert_int(_main._solo_army_points(1)).is_equal(PRACTICE_POINTS)
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)
	_main.object_manager.clear_all_objects()
	await Boot.settle(get_tree(), 4)
	assert_int(_main._solo_army_points(1)).override_failure_message("a cleared table has no list").is_equal(0)
	await _main._on_load_file_selected(FILE)
	assert_int(_main._solo_army_points(1)).is_equal(PRACTICE_POINTS)
	# and it survives the next save of the loaded game
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)
	await _main._on_load_file_selected(FILE)
	assert_int(_main._solo_army_points(1)).is_equal(PRACTICE_POINTS)


func test_a_file_without_list_totals_says_nothing(timeout := 90000) -> void:
	await _import_army()
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	(saved["game_state"] as Dictionary).erase("list_points")
	FileAccess.open(FILE, FileAccess.WRITE).store_string(JSON.stringify(saved))
	await _main._on_load_file_selected(FILE)
	assert_int(_main._solo_army_points(1)).is_equal(0)


func test_an_autosave_waits_for_the_open_choice(kind: String, test_parameters := [["vip"], ["relic"], ["secret"], ["defender"]]) -> void:
	await _import_army()
	SoloHarness.autosave(_main).test_slot_dir = DIR
	MapHost.set_pick(_main, kind)
	if kind == "relic":
		_main._solo_relic_drop_active.merge({"name": "Courier", "reason": "Shaken"})   # what its close logs
	_main.opr_army_manager.round_advanced.emit(2)
	await Boot.settle(get_tree(), 4)
	assert_array(Array(DirAccess.get_files_at(DIR))).is_empty()
	if kind in ["secret", "relic"]:
		_main.map_layout_editor._on_close_pressed()   # the player closes the prompt: the default is taken
	else:
		MapHost.clear_picks(_main)
	await Boot.settle(get_tree(), 4)
	assert_array(Array(DirAccess.get_files_at(DIR))).is_equal(["autosave_1.nml"])


func test_a_manual_save_is_refused_while_a_choice_is_open() -> void:
	await _import_army()
	MapHost.set_pick(_main, "secret")
	_main._on_save_file_selected(FILE)
	assert_bool(FileAccess.file_exists(FILE)).is_false()
	assert_str(MapHost.toast(_main)).is_equal("Finish the current deployment step first.")
	MapHost.clear_picks(_main)
	_main._on_save_file_selected(FILE)
	assert_bool(FileAccess.file_exists(FILE)).is_true()
