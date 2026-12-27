extends GdUnitTestSuite
## E2E walk of Game School chapter 2 (S-02, Build the Table) over the real scenes/main.tscn:
## the three state steps (scenery pieces, auto-layout, deployment type) complete the chapter, and
## an idle boot stays on step 0 and uncompleted. The table size and biome are picked in the table
## setup only (no in-game control changes them), so the chapter never asks for them.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const TEST_CFG := "user://test_game_school_ch2.cfg"
const ORDINARY_SAVE := "user://test_ch2_ordinary.nml"
const FLAGS := ["niemandsland/scenario_mode", "niemandsland/scenario_path",
	"niemandsland/scenario_chapter", "niemandsland/pending_load_path"]

var _saved: Dictionary = {}
var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _lesson: LessonRunner


func before_test() -> void:
	_root_before = Boot.root_children(get_tree())
	for flag in FLAGS:
		_saved[flag] = ProjectSettings.get_setting(flag)
	if FileAccess.file_exists(TEST_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CFG))
	ProjectSettings.set_setting("niemandsland/scenario_mode", true)
	ProjectSettings.set_setting("niemandsland/scenario_path", Spielschule.chapter("S-02").scenario)
	ProjectSettings.set_setting("niemandsland/scenario_chapter", "S-02")
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	_main._lesson_progress_path = TEST_CFG
	await _main.save_manager.load_completed
	_lesson = _main.get_node("LessonRunner") as LessonRunner


func after_test() -> void:
	for flag in FLAGS:
		ProjectSettings.set_setting(flag, _saved[flag])
	for path: String in [TEST_CFG, ORDINARY_SAVE]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The toolbox keeps a column free for the card. The card goes with the lesson, and the column with it.
func test_s02_loading_an_ordinary_save_gives_the_toolbox_its_column_back(timeout := 60000) -> void:
	var content: Node = _main.map_layout_editor.get_node("MarginContainer/VBox/MainContent")
	assert_bool(content.has_node("LessonCardSpace")).override_failure_message("fixture: no column for the card").is_true()
	assert_int(_main.save_manager.save_game(ORDINARY_SAVE)).is_equal(OK)
	_main.load_game_dialog.file_selected.emit(ORDINARY_SAVE)
	await Boot.settle(get_tree(), 30)

	assert_bool(content.has_node("LessonCardSpace")).override_failure_message("the empty column stayed").is_false()
	# The toolbox opens and closes as before, with no card left to move.
	_main.map_layout_editor.visible = true
	_main.map_layout_editor.visible = false


func _wait_index(target: int) -> bool:
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		if _lesson.current_index() == target:
			return true
		await get_tree().process_frame
	return false


func _place_three_pieces_one_forest() -> void:
	# I2 draft gate: >=3 scenery pieces, at least one a FOREST. Place through the shelf so the
	# spawned nodes carry their real prop_kind meta (the fact reads that meta).
	var shelf: SandboxTerrainShelf = _main._sandbox_shelf
	shelf.open()
	shelf._refresh_list()
	var placed := 0
	var forest_placed := false
	for i in shelf._list.item_count:
		var entry: Dictionary = shelf._list.get_item_metadata(i)
		var is_forest := int(entry.get("kind", -1)) == ObjectManager.SandboxPropKind.FOREST
		if is_forest and forest_placed:
			continue
		shelf._on_item_activated(i)
		placed += 1
		if is_forest:
			forest_placed = true
		if placed >= 3 and forest_placed:
			break
	assert_int(placed).is_greater_equal(3)
	assert_bool(forest_placed).is_true()


func test_s02_three_state_steps_complete_and_persist(timeout := 60000) -> void:
	assert_int(_lesson.current_index()).is_equal(0)
	_place_three_pieces_one_forest()
	assert_bool(await _wait_index(1)).is_true()
	_main.map_layout_editor._generate_terrain_layout()
	_main.map_layout_editor._rebuild_derived()
	assert_bool(await _wait_index(2)).is_true()
	_main.map_layout_editor.deployment_type = 1
	_main.map_layout_editor.deployment_type_changed.emit(1)
	var progress := SpielschuleProgress.new(TEST_CFG)
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		progress.load_from_disk()
		if progress.is_completed("S-02"):
			break
		await get_tree().process_frame
	assert_bool(progress.is_completed("S-02")).is_true()
	assert_str((_main.get_node("UI/LessonCard") as LessonCard).get_node("Content/StepText").text).contains("Chapter complete")
	await Boot.settle(get_tree())


func test_idle_s02_stays_unfinished(timeout := 60000) -> void:
	await get_tree().create_timer(3.0).timeout
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_int(_lesson.current_index()).is_equal(0)
	assert_bool(progress.is_completed("S-02")).is_false()
	await Boot.settle(get_tree())


func test_layout_instructions_leave_the_grid_and_toolbox_clear(timeout := 60000) -> void:
	_place_three_pieces_one_forest()
	assert_bool(await _wait_index(1)).is_true()
	var editor: Control = _main.map_layout_editor
	var lesson := _main.get_node("UI/LessonCard") as LessonCard
	var original := lesson.position
	editor.show()
	await Boot.settle(get_tree())
	var grid := editor.grid_container as Control
	var generate := editor.autogen_button as Button
	assert_bool(generate.is_visible_in_tree()).is_true()
	assert_bool(lesson.get_global_rect().intersects(generate.get_global_rect())).is_false()
	assert_bool(lesson.get_global_rect().intersects(grid.get_global_rect())).override_failure_message(
		"The instructions obscure the terrain grid").is_false()
	generate.pressed.emit()
	assert_bool(await _wait_index(2)).is_true()
	(editor.find_child("TabDeploymentButton", true, false) as Button).pressed.emit()
	await Boot.settle(get_tree())
	var deployment := editor.deployment_type_option as Control
	assert_bool(deployment.is_visible_in_tree()).is_true()
	assert_bool(lesson.get_global_rect().intersects(deployment.get_global_rect())).is_false()
	assert_bool(lesson.get_global_rect().intersects(grid.get_global_rect())).is_false()
	assert_bool(_main.get_viewport().get_visible_rect().encloses(lesson.get_global_rect())).is_true()
	var reserved_width := grid.size.x
	lesson.hide()
	await Boot.settle(get_tree())
	assert_float(grid.size.x).is_greater(reserved_width)
	lesson.show()
	await Boot.settle(get_tree())
	assert_float(grid.size.x).is_equal_approx(reserved_width, 1.0)
	editor.hide()
	await Boot.settle(get_tree())
	assert_vector(lesson.position).is_equal(original)
