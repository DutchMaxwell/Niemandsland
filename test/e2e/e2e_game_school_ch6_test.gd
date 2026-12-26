extends GdUnitTestSuite
## E2E walk of Game School chapter 6 (S-06, Melee) over the real scenes/main.tscn:
## move alpha into contact, resolve the melee (the defender piles in, strikes back and consolidates)
## — the six steps complete the chapter, and an idle boot stays on step 0 and uncompleted.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Flow := preload("res://test/e2e/school_flow.gd")
const MenuWays := preload("res://test/e2e/e2e_back_to_menu_test.gd")
const INCH := 0.0254
const TEST_CFG := "user://test_game_school_ch6.cfg"
const ORDINARY_SAVE := "user://test_ch6_ordinary.nml"
const FLAGS := ["niemandsland/scenario_mode", "niemandsland/scenario_path",
	"niemandsland/scenario_chapter", "niemandsland/pending_load_path", "niemandsland/open_game_school"]

var _saved: Dictionary = {}
var _root_before: Array
var _scene_before: Node
var _runner: GdUnitSceneRunner
var _main: Node
var _lesson: LessonRunner
var _pump: Timer


func before_test() -> void:
	UpdateChecker.set_enabled(false)   # the menu must not reach the network from a test
	_root_before = Boot.root_children(get_tree())
	_scene_before = get_tree().current_scene
	for flag in FLAGS:
		_saved[flag] = ProjectSettings.get_setting(flag)
	if FileAccess.file_exists(TEST_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CFG))
	ProjectSettings.set_setting("niemandsland/scenario_mode", true)
	ProjectSettings.set_setting("niemandsland/scenario_path", Spielschule.chapter("S-06").scenario)
	ProjectSettings.set_setting("niemandsland/scenario_chapter", "S-06")
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	_main._lesson_progress_path = TEST_CFG
	await _main.save_manager.load_completed
	_lesson = _main.get_node("LessonRunner") as LessonRunner
	SoloHarness.fast(_main)
	SoloHarness.instant(_main)   # headless melee: instant fair dice + the consolidation board prompt auto-answered
	_arm_save_pump()


func after_test() -> void:
	for flag in FLAGS:
		ProjectSettings.set_setting(flag, _saved[flag])
	for path: String in [TEST_CFG, ORDINARY_SAVE]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	get_tree().current_scene = _scene_before
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## _run_human_melee awaits the human's OWN save confirmation for the AI's strike-back ("Incoming
## fire!" PromptCard) — no headless run can click it, so a repeating timer answers it.
func _arm_save_pump() -> void:
	_pump = Timer.new()
	_pump.name = "MeleeSavePump"
	_pump.wait_time = 0.02
	_pump.one_shot = false
	get_tree().root.add_child(_pump)
	_pump.timeout.connect(_answer_save_prompt)
	_pump.start()


func _answer_save_prompt() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	for c in _main.get_children():
		var card := c as PromptCard
		if card != null and card.title == "Incoming fire!":
			card.ok_button.pressed.emit()


func _find(tag: String) -> GameUnit:
	for unit in _main.opr_army_manager.get_all_game_units():
		if unit is GameUnit and String(unit.unit_properties.get("lesson_tag", "")) == tag:
			return unit
	return null


func _unit_centre_in(unit: GameUnit) -> Vector2:
	var sum := Vector2.ZERO
	var n := 0
	for model in unit.models:
		var mi := model as ModelInstance
		if mi != null and not mi.is_alive:
			continue   # parked casualties sit on the dead tray, far from the fight
		if is_instance_valid(model.node):
			sum += Vector2(model.node.global_position.x, model.node.global_position.z)
			n += 1
	return sum / float(n) / INCH if n > 0 else Vector2.ZERO


func _wait_index(target: int) -> bool:
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		if _lesson.current_index() == target:
			return true
		await get_tree().process_frame
	return false


## Click one Continue press and wait (bounded) until the runner leaves `from_index` — either it advanced
## or the chapter completed. Never fire two Continue presses back-to-back without this wait.
func _continue_and_wait(from_index: int) -> bool:
	if not await Flow.click_continue(_main):
		return false
	var progress := SpielschuleProgress.new(TEST_CFG)
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		if _lesson.current_index() > from_index:
			return true
		progress.load_from_disk()
		if progress.is_completed("S-06"):
			return true
		await get_tree().process_frame
	return false


func _suppression_count() -> int:
	var count := 0
	for entry in _main.battle_log.entries():
		if String(entry.get("text", "")).contains("Game over suppressed"):
			count += 1
	return count


func test_s06_six_steps_complete(timeout := 60000) -> void:
	await _complete_s06(2)
	assert_int(_suppression_count()).is_equal(0)


## Tray seed 47 wipes Alpha Squad out in the fight.
func test_s06_a_wiped_squad_is_told_and_offered_a_new_try(timeout := 60000) -> void:
	var alpha := _find("alpha")
	await _charge_and_fight(alpha, _find("target"), 47)
	assert_int(alpha.get_alive_count()).override_failure_message("fixture: the seed no longer wipes the squad").is_equal(0)
	await Boot.settle(get_tree())

	var card := _main.get_node("UI/LessonCard") as LessonCard
	var retry := card.find_child("RetryButton", true, false) as Button
	assert_object(retry).override_failure_message("the card offers no new try").is_not_null()
	if retry == null:
		return
	assert_bool(retry.is_visible_in_tree()).is_true()
	assert_str((card.find_child("StepText", true, false) as Label).text).contains("wiped out").contains("starts the lesson over")
	assert_bool((card.find_child("ContinueButton", true, false) as Button).visible).is_false()
	assert_bool((card.find_child("ChapterListButton", true, false) as Button).visible).is_true()
	assert_bool(card.get_signal_connection_list("retry_pressed").is_empty()).override_failure_message("Try again leads nowhere").is_false()
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_bool(progress.is_completed("S-06")).is_false()

	# The table stays open behind the card, however many rounds it is asked to end.
	await RoundHarness.end_solo_round(_main)
	assert_bool(RoundHarness.is_game_finished(_main)).is_false()
	assert_bool(_main.has_node("GameOverLayer")).is_false()


## The loss card must not outlive the lesson: the player loads a game of their own behind it.
func test_s06_loading_an_ordinary_save_retires_the_lesson_card(timeout := 60000) -> void:
	await _lose_the_squad()
	await _load_ordinary_save()

	assert_object(_main.get_node_or_null("UI/LessonCard")).override_failure_message("the lesson card stayed on the loaded game").is_null()
	assert_object(_main.get_node_or_null("LessonRunner")).override_failure_message("the lesson still runs on the loaded game").is_null()


## A press that reaches the card after the load must not throw the loaded game away.
func test_s06_a_stale_try_again_is_refused(timeout := 60000) -> void:
	await _lose_the_squad()
	var card := _main.get_node("UI/LessonCard") as LessonCard
	assert_int(_main.save_manager.save_game(ORDINARY_SAVE)).is_equal(OK)
	_main.load_game_dialog.file_selected.emit(ORDINARY_SAVE)
	card.retry_pressed.emit()

	assert_bool(ProjectSettings.get_setting("niemandsland/scenario_mode", false)) \
		.override_failure_message("the stale Try again armed the lesson again").is_false()
	await Boot.settle(get_tree())
	assert_array(_new_scenes()).override_failure_message("the stale Try again opened a new table").is_empty()


## Two exits pressed before the first one has finished: only the first counts.
func test_s06_one_way_out_is_taken_once(timeout := 60000) -> void:
	await _lose_the_squad()
	var card := _main.get_node("UI/LessonCard") as LessonCard
	card.leave_pressed.emit()
	card.retry_pressed.emit()
	for _frame in 600:
		if not _new_scenes().is_empty():
			break
		await get_tree().process_frame
	for _frame in 30:
		await get_tree().process_frame

	assert_array(_new_scenes()).override_failure_message("Leave was chosen first: the menu, and nothing after it") \
		.contains_exactly(["res://scenes/startup_menu.tscn"])


## Try again takes the table away. Table code still waiting for the next frame must have had its turn first.
func test_s06_try_again_opens_a_fresh_table_after_the_waits(timeout := 90000) -> void:
	get_tree().current_scene = _main   # as in the game: only the current scene is taken away
	await _lose_the_squad()
	var old_table := _main.get_instance_id()
	var seen := {"turns": 0, "without_tree": 0}
	await get_tree().physics_frame
	var late := MenuWays.LateWait.new()
	late.seen = seen
	_main.add_child(late)
	late.run()
	(_main.get_node("UI/LessonCard").find_child("RetryButton", true, false) as Button).pressed.emit()
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		var scene := get_tree().current_scene
		if scene != null and scene.get_instance_id() != old_table and scene.has_node("LessonRunner"):
			break
		await get_tree().process_frame

	assert_int(seen.turns).override_failure_message("the wait on the table never had a turn").is_greater(0)
	assert_int(seen.without_tree).override_failure_message("code of the table went on after the table had left the tree").is_equal(0)
	_main = get_tree().current_scene
	assert_bool(_main != null and _main.get_instance_id() != old_table and _main.has_node("LessonRunner")) \
		.override_failure_message("no fresh lesson table came").is_true()
	if _main == null or not _main.has_node("LessonRunner"):
		return
	_lesson = _main.get_node("LessonRunner") as LessonRunner
	assert_int(_lesson.current_index()).is_equal(0)
	assert_int(_find("alpha").get_alive_count()).override_failure_message("Alpha Squad is not back").is_greater(0)


func _lose_the_squad() -> void:
	var alpha := _find("alpha")
	await _charge_and_fight(alpha, _find("target"), 47)
	assert_int(alpha.get_alive_count()).override_failure_message("fixture: the seed no longer wipes the squad").is_equal(0)
	await Boot.settle(get_tree())


func _load_ordinary_save() -> void:
	assert_int(_main.save_manager.save_game(ORDINARY_SAVE)).is_equal(OK)
	_main.load_game_dialog.file_selected.emit(ORDINARY_SAVE)
	await _main.save_manager.load_completed
	await Boot.settle(get_tree())


## Tables and start menus opened under the root since the test began, the booted table itself not counted.
func _new_scenes() -> Array:
	return get_tree().root.get_children().filter(func(node: Node) -> bool:
		return node != _main and not _root_before.has(node) \
			and node.scene_file_path in [Boot.MAIN_SCENE, "res://scenes/startup_menu.tscn"]) \
		.map(func(node: Node) -> String: return node.scene_file_path)


func test_charge_ruler_reads_above_the_bases_then_clears(timeout := 60000) -> void:
	await _charge_into_contact(_find("alpha"), _find("target"))
	var hint: SeparationVisualizer = _main.separation_visualizer
	var label := hint.get_node("SeparationRetreatRulerLabel") as Label3D
	var line := hint.get_node("SeparationRetreatRuler") as MeshInstance3D
	assert_bool(label.is_visible_in_tree()).is_true()
	assert_str(label.text).ends_with(' / 1.0"')
	assert_int(label.billboard).is_equal(BaseMaterial3D.BILLBOARD_ENABLED)
	# Clear both ranks of one-inch bases at the lesson camera.
	assert_float(label.offset.y * label.pixel_size).is_greater(2.0 * INCH)
	await get_tree().create_timer(1.5).timeout
	assert_bool(label.is_visible_in_tree()).is_false()
	assert_bool(line.is_visible_in_tree()).is_false()
	assert_bool(hint.is_visible_in_tree()).override_failure_message("the warning wall should remain").is_true()


func _charge_into_contact(alpha: GameUnit, target: GameUnit) -> void:
	# Activate on the card, Charge in the Movement row, then a real drag into base contact.
	Flow.select(_main, alpha)
	assert_bool(Flow.press(_main, "Activate")).override_failure_message("no Activate button on Alpha's card").is_true()
	assert_bool(await _wait_index(1)).override_failure_message("index=%d" % _lesson.current_index()).is_true()   # activation open
	Flow.set_mode(_main, ObjectManager.MovementCap.CHARGE)
	var toward := _unit_centre_in(target) - _unit_centre_in(alpha)
	await Flow.drag(_main, get_tree(), alpha, toward.x, toward.y + 2.0)
	assert_bool(await _wait_index(2)).override_failure_message("charge reached contact: index=%d gap=%s" % [
		_lesson.current_index(), str(_lesson._facts.snapshot().tags.get("alpha", {}).get("enemy_gap_in"))]).is_true()   # charge reached contact


func _charge_and_fight(alpha: GameUnit, target: GameUnit, tray_seed: int) -> void:
	await _charge_into_contact(alpha, target)
	_main.seed_tray_rng(tray_seed)
	await _main._run_human_attack(alpha, target, true)


func _complete_s06(tray_seed: int) -> void:
	assert_int(_lesson.current_index()).is_equal(0)
	var alpha := _find("alpha")
	assert_object(alpha).is_not_null()
	var target := _find("target")
	assert_object(target).is_not_null()

	await _charge_and_fight(alpha, target, tray_seed)

	# The whole melee resolves inside that one call: pile-in, strike-back and consolidation all
	# happened, so the last three steps (each "then press Continue") need three Continue presses.
	# Each press waits (bounded) for the runner to leave the step, so no two land back-to-back.
	assert_bool(await _wait_index(3)).is_true()   # the fight resolved, pile-in step is current
	assert_bool(RoundHarness.is_game_finished(_main)).is_false()
	assert_bool(_main.has_node("GameOverLayer")).override_failure_message("Game over covers Continue at the pile-in step").is_false()
	assert_bool(await _continue_and_wait(3)).is_true()   # pile-in read
	assert_bool(await _continue_and_wait(4)).is_true()   # strike-back read
	var card := _main.get_node("UI/LessonCard") as LessonCard
	var panel := _main.battle_log_panel as BattleLogPanel
	var initial := card.get_global_rect()
	panel.set_open(true)
	await Boot.settle(get_tree())
	assert_bool(panel.is_visible_in_tree()).is_true()
	assert_bool(card.is_visible_in_tree()).is_true()
	assert_bool(card.get_global_rect().intersects(panel.get_global_rect())).override_failure_message(
		"Lesson %s covers the open Battle Log %s" % [card.get_global_rect(), panel.get_global_rect()]).is_false()
	assert_bool(card.get_viewport_rect().encloses(card.get_global_rect())).is_true()
	panel.set_open(false)
	await Boot.settle(get_tree())
	assert_bool(card.get_global_rect().is_equal_approx(initial)).is_true()
	assert_bool(await _continue_and_wait(5)).is_true()   # the last read; the chapter completes

	var progress := SpielschuleProgress.new(TEST_CFG)
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		progress.load_from_disk()
		if progress.is_completed("S-06"):
			break
		await get_tree().process_frame
	assert_bool(progress.is_completed("S-06")) \
		.override_failure_message("S-06 not completed: index=%d counters=%s base=%s" % [
			_lesson.current_index(), _lesson._facts.snapshot().counters, _lesson._base.get("counters", {})]) \
		.is_true()
	await Boot.settle(get_tree())


func test_drag_advice_leaves_the_lesson_clear_and_retires_on_activate(timeout := 60000) -> void:
	var alpha := _find("alpha")
	Flow.select(_main, alpha)
	_main.core_drag_refused(alpha, true)
	await Boot.settle(get_tree())
	var card := _main.get_node("UI/LessonCard") as LessonCard
	var advice: Label
	for child in _main.get_node("UI").get_children():
		if child is Label and child.text == "Activate Alpha Squad first." and child.is_visible_in_tree():
			advice = child
	assert_object(advice).is_not_null()
	if advice == null:
		return
	assert_bool(card.is_visible_in_tree()).is_true()
	assert_bool(card.get_global_rect().intersects(advice.get_global_rect())).is_false()
	assert_bool(Flow.press(_main, "Activate")).is_true()
	assert_bool(await _wait_index(1)).is_true()
	assert_bool(is_instance_valid(advice) and advice.is_visible_in_tree()).is_false()


func test_activate_preserves_a_newer_notice_for_another_unit(timeout := 60000) -> void:
	var alpha := _find("alpha")
	Flow.select(_main, alpha)
	_main.core_drag_refused(alpha, true)
	_main.core_drag_refused(_find("target"), true)
	var notice := _main.get_node("UI/SoloActionToast") as Label
	var replacement := notice.text
	assert_str(replacement).is_not_equal("Activate Alpha Squad first.")
	assert_bool(Flow.press(_main, "Activate")).is_true()
	assert_bool(await _wait_index(1)).is_true()
	assert_str(notice.text).is_equal(replacement)
	assert_bool(notice.is_visible_in_tree()).is_true()


func test_idle_s06_stays_unfinished(timeout := 60000) -> void:
	await get_tree().create_timer(3.0).timeout
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_array(SpielschuleLessons.steps_for("S-06")).is_not_empty()
	assert_int(_lesson.current_index()).is_equal(0)
	assert_bool(progress.is_completed("S-06")).is_false()
	await Boot.settle(get_tree())
