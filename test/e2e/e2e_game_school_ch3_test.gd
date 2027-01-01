extends GdUnitTestSuite
## E2E walk of Game School chapter 3 (S-03, Bring Your Army) over the real scenes/main.tscn:
## the four state steps (menu, offline army import, deploy into the zone, start the game) complete
## the chapter, and an idle boot stays on step 0 and uncompleted.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const TEST_CFG := "user://test_game_school_ch3.cfg"
const FLAGS := ["niemandsland/scenario_mode", "niemandsland/scenario_path",
	"niemandsland/scenario_chapter", "niemandsland/pending_load_path"]
const PRACTICE_ARMY := "res://assets/tutorial/tutorial_army_p1.json"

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
	ProjectSettings.set_setting("niemandsland/scenario_path", Spielschule.chapter("S-03").scenario)
	ProjectSettings.set_setting("niemandsland/scenario_chapter", "S-03")
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	_main._lesson_progress_path = TEST_CFG
	await _main.save_manager.load_completed
	_lesson = _main.get_node("LessonRunner") as LessonRunner


func after_test() -> void:
	for flag in FLAGS:
		ProjectSettings.set_setting(flag, _saved[flag])
	if FileAccess.file_exists(TEST_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CFG))
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _wait_index(target: int) -> bool:
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		if _lesson.current_index() == target:
			return true
		await get_tree().process_frame
	return false


func _wait_panel_hidden(timeout_ms: int = 2000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if not _main.left_panel_scroll.visible:
			return true
		await get_tree().process_frame
	return not _main.left_panel_scroll.visible


func _move_unit_to(unit: GameUnit, spot: Vector3) -> void:
	var nodes: Array[Node3D] = []
	var centre := Vector3.ZERO
	for model in unit.models:
		if is_instance_valid(model.node):
			nodes.append(model.node)
			centre += model.node.global_position
	if nodes.is_empty():
		return
	var delta := spot - centre / nodes.size()
	delta.y = 0.0
	for node in nodes:
		node.global_position += delta


func _import_practice_army() -> void:
	_main.hamburger_button.pressed.emit()
	assert_bool(await _wait_index(1)).is_true()
	await _main._on_lesson_action(PRACTICE_ARMY)
	assert_bool(await _wait_index(2)).is_true()


func test_s03_four_state_steps_complete_and_persist(timeout := 60000) -> void:
	assert_int(_lesson.current_index()).is_equal(0)
	await _import_practice_army()
	assert_bool(await _wait_panel_hidden()).override_failure_message("Practice import left the tray covered").is_true()
	for unit in _main.opr_army_manager.get_game_units_for_player(1):
		_move_unit_to(unit, Vector3(0.0, 0.0, -18.0 * 0.0254))
	assert_bool(await _wait_index(3)).is_true()
	var prompt := _main.get_node("UI/LessonCard/Content/StepText") as Label
	assert_str(prompt.text).contains("top-left menu")
	_main.hamburger_button.pressed.emit()
	await get_tree().create_timer(0.3).timeout
	var start := _main.left_panel_scroll.find_child("StartGameButton", true, false) as Button
	assert_bool(start.is_visible_in_tree()).is_true()
	_main.opr_army_manager.set_game_phase(1)
	var progress := SpielschuleProgress.new(TEST_CFG)
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		progress.load_from_disk()
		if progress.is_completed("S-03"):
			break
		await get_tree().process_frame
	assert_bool(progress.is_completed("S-03")).is_true()
	assert_str((_main.get_node("UI/LessonCard") as LessonCard).get_node("Content/StepText").text).contains("Chapter complete")
	await Boot.settle(get_tree())


func test_idle_s03_stays_unfinished(timeout := 60000) -> void:
	assert_bool(_main.terrain_overlay.deployment_zones_visible).is_true()
	await get_tree().create_timer(3.0).timeout
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_int(_lesson.current_index()).is_equal(0)
	assert_bool(progress.is_completed("S-03")).is_false()
	await Boot.settle(get_tree())


func test_deployment_starts_clear_and_dice_remain_reachable(timeout := 60000) -> void:
	await Boot.settle(get_tree())
	var rail := _main.get_node("UI/HUD/ToolRail") as ToolRail
	var dice := rail.button(&"dice")
	assert_bool(dice.is_visible_in_tree()).is_true()
	assert_bool(rail.panel(&"dice").visible).is_false()
	for opening in [true, false]:
		var at := dice.get_global_rect().get_center()
		Boot.motion_canvas(dice.get_viewport(), at)
		Boot.click_canvas(dice.get_viewport(), at, true)
		Boot.click_canvas(dice.get_viewport(), at, false)
		await Boot.settle(get_tree())
		assert_bool(rail.panel(&"dice").visible).is_equal(opening)
	RollLog.lay(_main, [2, 5])
	await Boot.settle(get_tree())
	assert_bool(rail.panel(&"dice").is_visible_in_tree()).is_true()
	assert_int(_lesson.current_index()).is_equal(0)


func test_practice_army_keeps_scout_label_inside_deployment_view(timeout := 60000) -> void:
	await _import_practice_army()
	_main.opr_army_manager.settle_spawn_drop()
	await Boot.settle(get_tree())
	var tray: Node3D = _main.opr_army_manager.army_trays[1]
	var label := tray.get_node("AmbushScoutLabel_Scout") as Label3D
	assert_bool(label.is_visible_in_tree()).is_true()
	var bounds := label.get_aabb()
	assert_float(bounds.size.x).is_greater(0.0)
	# Project the shipped widescreen view even when headless uses a square viewport.
	var camera := _main.get_viewport().get_camera_3d() as Camera3D
	var lens := Projection.create_perspective(camera.fov, 16.0 / 9.0, camera.near, camera.far)
	var view := camera.global_transform.affine_inverse()
	var whole := true
	for i in 8:
		var p := view * label.to_global(bounds.get_endpoint(i))
		var clip := lens * Vector4(p.x, p.y, p.z, 1.0)
		whole = whole and maxf(absf(clip.x), absf(clip.y)) < clip.w
	assert_bool(whole).override_failure_message("Scout label crosses the deployment view edge").is_true()
