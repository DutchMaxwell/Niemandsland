extends GdUnitTestSuite
## A save made during the set-up, on the REAL scenes/main.tscn: the list total of each seat comes back with the file, and
## no save writes a mission choice that is still open (objective markers, secret markers, VIP spot, dropped relic).

const Boot := preload("res://test/e2e/e2e_boot.gd")
const MapHost := preload("res://test/support/map_host_facade.gd")
const SoloHarness := preload("res://test/support/solo_harness.gd")
const SaveFacade := preload("res://test/support/save_facade.gd")
const PRACTICE_ARMY := "res://assets/tutorial/tutorial_army_p1.json"
## The `listPoints` of that list.
const PRACTICE_POINTS := 875
const DIR := "user://e2e_setup_save"
const FILE := DIR + "/manual.nml"
const AUTO_DIR := DIR + "/auto"

var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	DirAccess.make_dir_recursive_absolute(AUTO_DIR)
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
	for dir: String in [DIR, AUTO_DIR]:
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(f))


func _import_army() -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(PRACTICE_ARMY))
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	await Boot.settle(get_tree(), 4)


func test_the_list_total_comes_back_with_the_file(timeout := 90000) -> void:
	await _import_army()
	assert_int(SaveFacade.list_points(_main, 1)).is_equal(PRACTICE_POINTS)
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)
	_main.object_manager.clear_all_objects()
	await Boot.settle(get_tree(), 4)
	assert_int(SaveFacade.list_points(_main, 1)).override_failure_message("a cleared table has no list").is_equal(0)
	await SoloHarness.load_file(_main, FILE)
	assert_int(SaveFacade.list_points(_main, 1)).is_equal(PRACTICE_POINTS)
	# and it survives the next save of the loaded game
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)
	await SoloHarness.load_file(_main, FILE)
	assert_int(SaveFacade.list_points(_main, 1)).is_equal(PRACTICE_POINTS)


func test_a_file_without_list_totals_says_nothing(timeout := 90000) -> void:
	await _import_army()
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	(saved["game_state"] as Dictionary).erase("list_points")
	FileAccess.open(FILE, FileAccess.WRITE).store_string(JSON.stringify(saved))
	await SoloHarness.load_file(_main, FILE)
	assert_int(SaveFacade.list_points(_main, 1)).is_equal(0)


func test_an_autosave_waits_for_the_open_choice(kind: String, test_parameters := [["vip"], ["relic"], ["secret"], ["defender"]]) -> void:
	await _import_army()
	SoloHarness.autosave(_main).test_slot_dir = DIR
	MapHost.set_pick(_main, kind)
	for round_no in [2, 3]:   # the next one that is due waits as well
		_main.opr_army_manager.round_advanced.emit(round_no)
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
	SaveFacade.save_file(_main, FILE)
	assert_bool(FileAccess.file_exists(FILE)).is_false()
	assert_str(MapHost.toast(_main)).is_equal("Finish the current deployment step first.")
	MapHost.clear_picks(_main)
	SaveFacade.save_file(_main, FILE)
	assert_bool(FileAccess.file_exists(FILE)).is_true()


func test_a_replaced_table_drops_the_open_choice_its_clock_and_its_save(timeout := 90000) -> void:
	await _import_army()
	var overlay: Node3D = _main.terrain_overlay
	_main.map_layout_editor.mission_objectives.assign([Vector2(30.0, 24.0)])   # the file's marker, in the editor's inches
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)   # the table that replaces this one
	SoloHarness.autosave(_main).test_slot_dir = AUTO_DIR
	overlay.update_objectives([Vector3(0.1, 0.0, 0.1)], [0])
	SaveFacade.prompt_marker_move(_main, Vector3(0.4, 0.0, 0.4))
	_main.opr_army_manager.round_advanced.emit(2)
	await SoloHarness.load_file(_main, FILE)
	await Boot.settle(get_tree(), 6)
	assert_bool(MapHost.pick_open(_main)).is_false()
	assert_bool(_main.map_layout_editor.visible).is_false()
	assert_bool(_main.object_manager.selection_enabled).is_true()
	var stands: Array = overlay.get_objectives()
	assert_array(stands).has_size(1)
	await get_tree().create_timer(21.0).timeout   # the old clock runs out
	assert_array(overlay.get_objectives()).is_equal(stands)
	assert_array(Array(DirAccess.get_files_at(AUTO_DIR))).is_empty()


func test_a_restore_does_not_use_up_the_waiting_autosave() -> void:
	await _import_army()
	SoloHarness.autosave(_main).test_slot_dir = AUTO_DIR
	MapHost.set_pick(_main, "secret")
	_main.opr_army_manager.round_advanced.emit(2)
	await _main.save_manager.begin_restore()   # the same table is being rebuilt
	MapHost.clear_picks(_main)
	await Boot.settle(get_tree(), 4)
	assert_array(Array(DirAccess.get_files_at(AUTO_DIR))).is_empty()
	_main.save_manager.end_restore()
	await Boot.settle(get_tree(), 4)
	assert_array(Array(DirAccess.get_files_at(AUTO_DIR))).is_equal(["autosave_1.nml"])


func test_a_bad_list_total_is_skipped_and_the_good_ones_stay(timeout := 90000) -> void:
	await _import_army()
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	saved["game_state"]["list_points"] = {"1": [], "2": "900", "x": 5, "3": 500}
	FileAccess.open(FILE, FileAccess.WRITE).store_string(JSON.stringify(saved))
	await SoloHarness.load_file(_main, FILE)
	assert_array([1, 2, 3].map(func(slot: int) -> int: return SaveFacade.list_points(_main, slot))).is_equal([0, 0, 500])
	assert_int(_main.opr_army_manager.get_all_game_units().size()).is_equal(4)


func test_a_dropped_defender_question_leaves_the_editor_as_it_found_it(was_editing: bool,
		test_parameters := [[false], [true]]) -> void:
	await _import_army()
	assert_int(_main.save_manager.save_game(FILE)).is_equal(OK)   # the table that replaces this one
	var editor: Control = _main.map_layout_editor
	var toggle: Button = editor._objectives_toggle_btn
	SaveFacade.open_map_editor(_main)
	toggle.button_pressed = was_editing
	SaveFacade.prompt_defender_markers(_main, 3)
	assert_bool(editor.objectives_editing).is_true()
	await SoloHarness.load_file(_main, FILE)
	await Boot.settle(get_tree(), 6)
	assert_bool(editor.objectives_editing).is_equal(was_editing)
	assert_bool(toggle.button_pressed).is_equal(was_editing)
	if was_editing:
		return
	# the next click on the ordinary editor's grid is not for a marker
	SaveFacade.open_map_editor(_main)
	await Boot.settle(get_tree(), 4)
	var told := [0]
	editor.objectives_changed.connect(func(_o: Array) -> void: told[0] += 1)
	var before: Array = editor.mission_objectives.duplicate()
	var at: Vector2 = editor.grid_container.get_global_rect().get_center()
	Boot.motion_canvas(get_viewport(), at)
	Boot.click_canvas(get_viewport(), at, true)
	Boot.click_canvas(get_viewport(), at, false)
	await Boot.settle(get_tree(), 2)
	assert_array(editor.mission_objectives).is_equal(before)
	assert_int(told[0]).is_equal(0)

