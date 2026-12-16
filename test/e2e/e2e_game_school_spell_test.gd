extends GdUnitTestSuite
## E2E walk of the Game School spell lesson (S-SPELL) over the real scenes/main.tscn:
## show a spell range preview, cast the Archivist's first affordable spell at the enemy squad, read
## the token outcome — the three steps complete the chapter, and an idle boot stays on step 0.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Flow := preload("res://test/e2e/school_flow.gd")
const TEST_CFG := "user://test_game_school_spell.cfg"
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
	ProjectSettings.set_setting("niemandsland/scenario_path", Spielschule.chapter("S-SPELL").scenario)
	ProjectSettings.set_setting("niemandsland/scenario_chapter", "S-SPELL")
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


## The dock's spell rule link for the presented card (RuleLink sets meta "rule_meta" = "spell:<name>").
func _find_spell_link() -> Button:
	var dock: Node = _main.unit_dock
	if dock == null:
		return null
	for node in dock.find_children("*", "Button", true, false):
		var b := node as Button
		if b != null and b.has_meta("rule_meta") and str(b.get_meta("rule_meta")).begins_with("spell:"):
			return b
	return null


func test_s_spell_five_steps_complete(timeout := 120000) -> void:
	assert_int(_lesson.current_index()).is_equal(0)
	var alpha := _find("alpha")
	var target := _find("target")
	assert_object(alpha).is_not_null()
	assert_object(target).is_not_null()
	assert_int(alpha.casts_current).is_greater(0)
	# Leave the token beside the lone model legible all the way around its base.
	var ring := _lesson.find_child("SquadPulse_alpha", true, false) as MeshInstance3D
	assert_object(ring).is_not_null()
	if ring != null:
		var base := SoloController.model_base_radius_m(alpha.get_alive_models()[0])
		var clearance := ring.get_aabb().size.x * 0.5 - base
		assert_float(clearance).is_greater(2.0 * RadialMenuController.TOKEN_RADIUS + 0.002)

	# The card/hover seam the player uses: select the Archivist so the dock builds its card, then
	# hover the spell link — the very mouse_entered the pointer fires, so broken hover wiring is RED.
	_main.object_manager.select_objects([alpha.models[0].node])
	await get_tree().process_frame
	var link := _find_spell_link()
	assert_object(link).override_failure_message(
		"the Archivist's card has no spell link to hover").is_not_null()
	if link != null:
		link.mouse_entered.emit()
	assert_bool(await _wait_index(1)).is_true()   # the range preview shows

	# The caster's first affordable ENEMY spell that the game's own candidate filter offers on the
	# enemy squad — the same seam the Cast flow uses to decide legal targets. Leave exactly the spell cost, one
	# token so the post-spend boost pool is empty — the boost dialog is an interactive prompt that
	# cannot be answered headless, and this lesson teaches the base cast, not boosting.
	# Rules 3.6 re-export: the Archivist's one-token enemy spell (Psychic Terror) reaches 6 inches, the squad
	# stands about 15 inches away, so the test spends the lesson's own two tokens on a two-token spell.
	Flow.select(_main, alpha)
	assert_bool(Flow.press(_main, "Activate")).override_failure_message("no Activate button on the Archivist's card").is_true()
	assert_bool(await _wait_index(2)).override_failure_message("index=%d" % _lesson.current_index()).is_true()   # activation open
	await _check_spell_list(alpha, target)
	await _check_spell_refusal(alpha)
	alpha.casts_current = 2
	var entry: Dictionary = {}
	for sp in SpellsRegistry.spells_for_unit(alpha):
		var e := sp as Dictionary
		if int(e.get("threshold", 99)) > alpha.casts_current:
			continue
		var cands: Array = _main.solo_controller.spell_candidates(alpha, e,
			_main.solo_controller.human_slot, _main.solo_controller.ai_slot)
		if target in cands:
			entry = e
			break
	assert_bool(entry.is_empty()).override_failure_message(
		"the Archivist has no affordable enemy spell on the target squad").is_false()
	await _main._run_human_cast(alpha, alpha, entry, [target])
	assert_bool(await _wait_index(3)).is_true()   # the spell resolved; the activation stays open
	assert_bool(Flow.press(_main, "End activation")).override_failure_message("no End activation button after the cast").is_true()
	assert_bool(await _wait_index(4)).override_failure_message("index=%d" % _lesson.current_index()).is_true()   # the Archivist has acted

	(_main.get_node("UI/LessonCard") as LessonCard).continue_pressed.emit()
	var progress := SpielschuleProgress.new(TEST_CFG)
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		progress.load_from_disk()
		if progress.is_completed("S-SPELL"):
			break
		await get_tree().process_frame
	assert_bool(progress.is_completed("S-SPELL")) \
		.override_failure_message("S-SPELL not completed: index=%d" % _lesson.current_index()) \
		.is_true()
	await Boot.settle(get_tree())


func test_idle_s_spell_stays_unfinished(timeout := 60000) -> void:
	await get_tree().create_timer(3.0).timeout
	var progress := SpielschuleProgress.new(TEST_CFG)
	progress.load_from_disk()
	assert_array(SpielschuleLessons.steps_for("S-SPELL")).is_not_empty()
	assert_int(_lesson.current_index()).is_equal(0)
	assert_bool(progress.is_completed("S-SPELL")).is_false()
	await Boot.settle(get_tree())


func _check_spell_refusal(caster: GameUnit) -> void:
	var tokens := caster.casts_current
	_main.solo_begin_cast(caster)
	await Boot.settle(get_tree())
	var choice: Button
	for button in _main.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.begins_with("Psychic Terror  ("):
			choice = button
			break
	assert_object(choice).is_not_null()
	if choice == null:
		return
	assert_bool(choice.disabled).is_false()
	choice.pressed.emit()
	await Boot.settle(get_tree())
	assert_int(_lesson.current_index()).is_equal(2)
	assert_int(caster.casts_current).is_equal(tokens)
	var notice := _main.get_node_or_null("UI/SoloActionToast") as Label
	assert_object(notice).override_failure_message("No visible explanation after choosing an out-of-range spell").is_not_null()
	if notice != null:
		assert_bool(notice.is_visible_in_tree()).is_true()
		var reason := "no legal target for Psychic Terror in 6\""
		assert_str(notice.text).contains(reason)
		assert_bool(_main.battle_log.entries().any(func(line: Dictionary) -> bool:
			return reason in String(line.get("text", "")))).is_true()
		assert_str(notice.text).contains("Cast again")
		var card := _main.get_node("UI/LessonCard") as Control
		assert_bool(card.get_global_rect().intersects(notice.get_global_rect())).is_false()


func _check_spell_list(caster: GameUnit, target: GameUnit) -> void:
	_main.solo_begin_cast(caster)
	await Boot.settle(get_tree())
	var prompt: PromptCard
	for child in _main.get_children():
		if child is SpellPickerDialog:
			prompt = child.get_child(0) as PromptCard
	assert_object(prompt).is_not_null()
	if prompt == null:
		return
	var rect := (prompt.find_child("Card", true, false) as Control).get_global_rect()
	var shield := prompt.get_node("Shield") as Control
	var viewport := _main.get_viewport()
	assert_bool(shield.get_global_rect().is_equal_approx(viewport.get_visible_rect())).is_true()
	assert_int(shield.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_bool(viewport.get_visible_rect().encloses(rect)).is_true()
	assert_bool(rect.intersects((_main.get_node("UI/LessonCard") as Control).get_global_rect())).is_false()
	var rail := _main.find_child("Rail", true, false) as Control
	assert_bool(rect.intersects(rail.get_global_rect())).override_failure_message(
		"Spell list overlaps the tools").is_false()
	var hidden := 0
	for unit in [caster, target]:
		for model in unit.get_alive_models():
			var point := viewport.get_camera_3d().unproject_position(model.node.global_position)
			if rect.has_point(point):
				hidden += 1
	prompt.cancel_button.pressed.emit()
	await Boot.settle(get_tree())
	assert_int(hidden).override_failure_message("Spell list covers %d models" % hidden).is_zero()
