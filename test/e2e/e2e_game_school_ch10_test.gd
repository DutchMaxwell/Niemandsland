extends GdUnitTestSuite
## E2E walk of Game School chapter 10 (S-10, the finale) over the real scenes/main.tscn:
## boot the live-AI finale, assert the gentlest grade and a playing (not holding) AI, then run the
## real game-end path — the single step completes the chapter, and an idle boot stays unfinished.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const TEST_CFG := "user://test_game_school_ch10.cfg"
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
	ProjectSettings.set_setting("niemandsland/scenario_path", Spielschule.chapter("S-10").scenario)
	ProjectSettings.set_setting("niemandsland/scenario_chapter", "S-10")
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	_main._lesson_progress_path = TEST_CFG
	await _main.save_manager.load_completed
	_lesson = _main.get_node("LessonRunner") as LessonRunner
	SoloHarness.fast(_main)
	SoloHarness.instant(_main)


func after_test() -> void:
	for flag in FLAGS:
		ProjectSettings.set_setting(flag, _saved[flag])
	if FileAccess.file_exists(TEST_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CFG))
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _wait_index(target: int) -> bool:
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		if _lesson.current_index() == target:
			return true
		await get_tree().process_frame
	return false


func test_assistance_is_clear_before_the_first_activation(timeout := 60000) -> void:
	var chapter := Spielschule.chapter("S-10")
	assert_str(chapter.title).contains("Assisted first game")
	assert_str(chapter.goal).contains("smaller forces")
	var intro := _main.get_node("UI/LessonCard/Content/StepText") as Label
	for detail in ["assisted first game", "smaller forces", "more points", "easiest"]:
		assert_str(intro.text.to_lower()).contains(detail)
	assert_int(_lesson.current_index()).is_equal(0)


func test_casualty_notice_clears_the_lesson_card(timeout := 60000) -> void:
	await Boot.settle(get_tree())
	var card := _main.get_node("UI/LessonCard") as LessonCard
	var target: GameUnit = _main.opr_army_manager.get_game_units_for_player(1)[0]
	var outcome := CoreActivation.volley_outcome(target, 2, 1, 1)
	SoloHarness.show_explanation(_main, outcome)
	await Boot.settle(get_tree())
	var notice := _main.get_node("UI/SoloActionToast") as Label
	assert_bool(card.is_visible_in_tree() and notice.is_visible_in_tree()).is_true()
	assert_str(notice.text).is_equal(outcome)
	assert_float(notice.get_global_rect().position.y).is_greater(card.get_global_rect().end.y)
	card.hide()
	SoloHarness.show_explanation(_main, outcome)
	assert_float(notice.position.y).is_equal(float(_main.STATUS_LANE_TOAST))


func test_finale_card_names_each_result_from_the_players_side(timeout := 60000) -> void:
	var card := _main.get_node("UI/LessonCard") as LessonCard
	for owner in [1, 2, 0]:
		for marker in 3:
			_main.terrain_overlay.set_objective_owner(marker, owner)
		_lesson.chapter_completed.emit("S-10")
		var expected: String = ["Draw", "Victory", "Defeat"][owner]
		assert_str(card.get_node("Content/StepText").text).is_equal("Chapter complete ✓\n" + expected)


func test_s10_one_step_completes(timeout := 120000) -> void:
	assert_int(_lesson.current_index()).is_equal(0)
	assert_str(_main._solo_interactive_grade).is_equal("daemmerung")
	assert_object(_main.solo_controller).is_not_null()
	assert_bool(_main.solo_controller.lesson_hold).override_failure_message(
		"the finale must play for real, not hold").is_false()

	# The real game-end path the 4th round end takes: the buzzer sounds, the summary runs and
	# _solo_game_finished flips — the single lesson step gates on exactly that.
	_main.opr_army_manager.current_round = _main._solo_total_rounds()
	_main._solo_end_round()
	assert_bool(_main._solo_game_finished).is_true()

	var progress := SpielschuleProgress.new(TEST_CFG)
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		progress.load_from_disk()
		if progress.is_completed("S-10"):
			break
		await get_tree().process_frame
	assert_bool(progress.is_completed("S-10")) \
		.override_failure_message("S-10 not completed: index=%d" % _lesson.current_index()) \
		.is_true()
	var card := _main.get_node_or_null("UI/LessonCard") as LessonCard
	assert_object(card).is_not_null()
	if card != null:
		var txt := String((card.get_node("Content/StepText") as Label).text)
		assert_bool(txt.begins_with("Chapter complete ✓")).override_failure_message(
			"finale card complete state missing: %s" % txt).is_true()
		assert_bool(txt.contains("Victory") or txt.contains("Defeat") or txt.contains("Draw")) \
			.override_failure_message("finale card must name the mission verdict: %s" % txt).is_true()
	await Boot.settle(get_tree())


func test_idle_s10_stays_unfinished(timeout := 60000) -> void:
	await get_tree().create_timer(3.0).timeout
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_array(SpielschuleLessons.steps_for("S-10")).is_not_empty()
	assert_bool(progress.is_completed("S-10")).is_false()
	await Boot.settle(get_tree())


func test_skipping_the_only_step_does_not_award_a_result(timeout := 60000) -> void:
	var card := _main.get_node("UI/LessonCard") as LessonCard
	var skip := card.get_node("Content/SkipButton") as Button
	await Boot.settle(get_tree(), 5)
	assert_bool(skip.is_visible_in_tree()).is_true()
	var center := skip.get_global_rect().get_center()
	Boot.motion_canvas(_main.get_viewport(), center)
	Boot.click_canvas(_main.get_viewport(), center, true)
	Boot.click_canvas(_main.get_viewport(), center, false)
	await Boot.settle(get_tree())
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_bool(progress.is_completed("S-10")).is_false()
	assert_bool(progress.is_skipped("S-10")).is_true()
	assert_str(card.get_node("Content/StepText").text).contains("Chapter skipped")
	assert_bool(card.get_node("Content/ChapterListButton").is_visible_in_tree()).is_true()


func test_finale_starts_in_play_with_zones_hidden_but_still_toggleable(timeout := 60000) -> void:
	var overlay = _main.terrain_overlay
	var toggle: CheckBox = _main.deployment_zone_check
	assert_bool(_main.opr_army_manager.is_deployment_phase()).is_false()
	assert_int(overlay.deployment_zone_meshes.size()).is_greater(0)
	assert_bool(overlay.deployment_zones_visible).is_false()
	assert_bool(toggle.button_pressed).is_false()
	for showing in [true, false]:
		toggle.button_pressed = showing
		await Boot.settle(get_tree())
		assert_bool(overlay.deployment_zones_visible).is_equal(showing)
		for mesh in overlay.deployment_zone_meshes:
			assert_bool(mesh.visible).is_equal(showing)
	assert_int(_lesson.current_index()).is_equal(0)


func test_ai_reply_returns_the_players_view(timeout := 60000) -> void:
	# Fix the opening reply and resolve saves without waiting on a player dialog.
	_main.seed_tray_rng(7)
	_main.solo_controller._rng.seed = 7
	SoloHarness.auto_saves(_main)
	var pivot: Node3D = _main.camera_pivot
	var centre := pivot.global_position + Vector3.RIGHT * 0.05
	pivot.focus_on(centre)
	await get_tree().process_frame
	var zoom: float = pivot.get_zoom()
	assert_object(await SoloHarness.activate_one_ai(_main)).is_not_null()
	await get_tree().process_frame
	assert_bool(pivot.global_position.is_equal_approx(centre)).override_failure_message(
		"AI reply left the view at %s instead of %s" % [pivot.global_position, centre]).is_true()
	assert_float(pivot.get_zoom()).is_equal_approx(zoom, 0.001)


func test_player_pan_during_the_reply_takes_priority(timeout := 60000) -> void:
	var pivot: Node3D = _main.camera_pivot
	var restore: Callable = pivot.focus_for_reply(Vector3.FORWARD * 0.3)
	await get_tree().process_frame
	assert_bool(pivot.global_position.is_equal_approx(Vector3.FORWARD * 0.3)).is_true()
	var chosen := Vector3.RIGHT * 0.15
	pivot.focus_on(chosen)
	restore.call()
	await get_tree().process_frame
	assert_bool(pivot.global_position.is_equal_approx(chosen)).is_true()


func test_table_warning_clears_the_lesson_even_after_the_card_grows(timeout := 60000) -> void:
	await Boot.settle(get_tree())
	var card := _main.get_node("UI/LessonCard") as LessonCard
	var warning := "Destroyers stand too close to the enemy. Move them beyond the ring."
	SoloHarness.show_notice(_main, warning)
	var notice: Label
	for child in _main.get_node("UI").get_children():
		if child is Label and child.text == warning:
			notice = child
	assert_bool(is_instance_valid(notice) and notice.is_visible_in_tree()).is_true()
	assert_float(notice.get_global_rect().position.y).is_greater(card.get_global_rect().end.y)
	card.custom_minimum_size.y = card.size.y + 48.0
	await Boot.settle(get_tree())
	assert_float(notice.get_global_rect().position.y).is_greater(card.get_global_rect().end.y)
