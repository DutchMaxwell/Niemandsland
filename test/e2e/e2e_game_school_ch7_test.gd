extends GdUnitTestSuite
## E2E walk of Game School chapter 7 (S-07, Morale) over the real scenes/main.tscn:
## the pre-Shaken squad idles to recover, then Alpha shoots the half-strength enemy and the morale
## outcome is read — the four steps complete the chapter, and an idle boot stays on step 0.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Flow := preload("res://test/e2e/school_flow.gd")
const TEST_CFG := "user://test_game_school_ch7.cfg"
const FLAGS := ["niemandsland/scenario_mode", "niemandsland/scenario_path",
	"niemandsland/scenario_chapter", "niemandsland/pending_load_path"]

var _saved: Dictionary = {}
var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _lesson: LessonRunner


func before_test() -> void:
	CoreActivation._env = 1   # the explicit activation (the lesson teaches it)
	_root_before = Boot.root_children(get_tree())
	for flag in FLAGS:
		_saved[flag] = ProjectSettings.get_setting(flag)
	if FileAccess.file_exists(TEST_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CFG))
	ProjectSettings.set_setting("niemandsland/scenario_mode", true)
	ProjectSettings.set_setting("niemandsland/scenario_path", Spielschule.chapter("S-07").scenario)
	ProjectSettings.set_setting("niemandsland/scenario_chapter", "S-07")
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	_main._lesson_progress_path = TEST_CFG
	await _main.save_manager.load_completed
	_lesson = _main.get_node("LessonRunner") as LessonRunner
	SoloHarness.fast(_main)


func after_test() -> void:
	CoreActivation._env = -1
	for flag in FLAGS:
		ProjectSettings.set_setting(flag, _saved[flag])
	if FileAccess.file_exists(TEST_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CFG))
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _find(tag: String) -> GameUnit:
	for unit in _main.opr_army_manager.get_all_game_units():
		if unit is GameUnit and String(unit.unit_properties.get("lesson_tag", "")) == tag:
			return unit
	return null


func _wait_index(target: int) -> bool:
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		if _lesson.current_index() == target:
			return true
		await get_tree().process_frame
	return false


func test_s07_four_steps_complete(timeout := 60000) -> void:
	assert_int(_lesson.current_index()).is_equal(0)

	var shaken := _find("shaken")
	assert_object(shaken).is_not_null()
	assert_bool(shaken.is_shaken).is_true()   # the table starts it Shaken

	var target := _find("target")
	assert_object(target).is_not_null()
	var target_alive := 0
	for model in target.models:
		if (model as ModelInstance).is_alive:
			target_alive += 1
	assert_int(target_alive).is_equal(5)   # half of the 10-model formation is parked dead

	var tough := _find("tough")
	assert_object(tough).is_not_null()
	assert_int((tough.models[0] as ModelInstance).wounds_current).is_equal(1)   # Tough(3) with 2 wounds

	assert_bool(await Flow.click_continue(_main)).is_true()
	assert_bool(await _wait_index(1)).is_true()   # read the S token

	# An early press cannot replace inspecting the leader.
	assert_bool(await Flow.click_continue(_main)).is_true()
	await Boot.settle(get_tree())
	assert_int(_lesson.current_index()).is_equal(1)
	_main.unit_dock.present_unit(tough)
	assert_bool(await _wait_index(2)).is_true()   # read the half-strength Tough model card

	# Charlie is Shaken: Activate, then End activation (it idles); the S token is removed from the menu.
	Flow.select(_main, shaken)
	assert_bool(Flow.press(_main, "Activate")).override_failure_message("no Activate button on Charlie's card").is_true()
	assert_bool(Flow.press(_main, "End activation")).override_failure_message("no End activation button").is_true()
	assert_bool(shaken.is_activated).is_true()
	if shaken.is_shaken:
		_main.radial_menu_controller.card_toggle_shaken(shaken)
	# Recovery alone cannot replace a press on this step.
	await Boot.settle(get_tree())
	assert_int(_lesson.current_index()).is_equal(2)
	assert_bool(await Flow.click_continue(_main)).is_true()
	assert_bool(await _wait_index(3)).is_true()   # idled, activated and recovered

	var alpha := _find("alpha")
	assert_object(alpha).is_not_null()
	Flow.select(_main, alpha)
	assert_bool(Flow.press(_main, "Activate")).override_failure_message("no Activate button on Alpha's card").is_true()
	await _main._run_human_attack(alpha, target, false)
	assert_bool(await _wait_index(4)).is_true()   # the volley forced the morale test

	assert_bool(await Flow.click_continue(_main)).is_true()
	var progress := SpielschuleProgress.new(TEST_CFG)
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		progress.load_from_disk()
		if progress.is_completed("S-07"):
			break
		await get_tree().process_frame
	assert_bool(progress.is_completed("S-07")) \
		.override_failure_message("S-07 not completed: index=%d" % _lesson.current_index()) \
		.is_true()
	# The step gate is the SHOT, not the morale outcome: the volley may wipe the half-strength squad
	# (no morale test) or miss, and the chapter must still complete for every dice outcome.
	await Boot.settle(get_tree())


func test_idle_s07_stays_unfinished(timeout := 60000) -> void:
	await get_tree().create_timer(3.0).timeout
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_array(SpielschuleLessons.steps_for("S-07")).is_not_empty()
	assert_int(_lesson.current_index()).is_equal(0)
	assert_bool(progress.is_completed("S-07")).is_false()
	await Boot.settle(get_tree())


func test_opening_keeps_tray_labels_whole_or_outside_the_view(timeout := 60000) -> void:
	await Boot.settle(get_tree())
	var camera := _main.get_viewport().get_camera_3d() as Camera3D
	# Use the shipped 16:9 view even on a headless display with a square render target.
	var lens := Projection.create_perspective(camera.fov, 16.0 / 9.0, camera.near, camera.far)
	var view := camera.global_transform.affine_inverse()
	for pid in [1, 2]:
		var tray: Node3D = _main.opr_army_manager.army_trays[pid]
		for tag in ["ArmyNameLabel", "AmbushScoutLabel_Scout", "AmbushScoutLabel_Ambush"]:
			var label := tray.get_node(tag) as Label3D
			assert_bool(label.is_visible_in_tree()).is_true()
			var bounds := label.get_aabb()
			assert_float(bounds.size.x).is_greater(0.0)
			var whole := true
			var outside := true
			for i in 8:
				var p := view * label.to_global(bounds.get_endpoint(i))
				var clip := lens * Vector4(p.x, p.y, p.z, 1.0)
				whole = whole and maxf(absf(clip.x), absf(clip.y)) < clip.w
				# Every corner must be beyond the same edge to count as outside.
				outside = outside and (-clip.x if pid == 1 else clip.x) > clip.w
			assert_bool(whole or outside) \
				.override_failure_message("Tray %d clips %s on lesson entry" % [pid, label.text]).is_true()
	assert_int(_lesson.current_index()).is_equal(0)
