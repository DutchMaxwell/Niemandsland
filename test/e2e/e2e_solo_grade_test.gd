extends GdUnitTestSuite
## E2E — solo opponent menu and start line: the solo menu offers only NACHTMAHR at the strongest shipped
## preset, with no difficulty grade names anywhere (picker, tooltip, start text). Any saved lower grade is
## raised to the strongest preset on load; the Erlkönig fallback warning stays truthful.
##
## Real: scenes/main.tscn with its real _ready(), the real SoloController and BattleLog, the real
## game-phase seam (OPRArmyManager.start_game -> game_phase_changed). Constructed: the saved setting
## file, under a test path (never the player's own user://solo.cfg).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const CFG := "user://e2e_solo_grade_test.cfg"
const OVERRIDE := "niemandsland/solo_cfg_override"
const RETIRED_NAMES := ["Dämmerung", "Zwielicht", "Finsternis", "Albtraum", "coming"]

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func _boot(saved_grade: String) -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
	if not saved_grade.is_empty():
		var cfg := ConfigFile.new()
		cfg.set_value("solo", "solo_grade", saved_grade)
		cfg.save(CFG)
	ProjectSettings.set_setting(OVERRIDE, CFG)
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	await _mount()


## Mount a fresh scenes/main.tscn — the second call in one test is a game RESTART (same saved file).
func _mount() -> void:
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	ProjectSettings.set_setting(OVERRIDE, "")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
	_main = null
	_runner = null


func _grade_lines() -> Array:
	var out: Array = []
	for e in _main.battle_log.entries():
		var t := str((e as Dictionary)["text"])
		if t.begins_with("NACHTMAHR (") or t.begins_with("NACHTMAHR — "):
			out.append(t)
	return out


func _seat_ai() -> SoloDifficulty:
	SoloHarness.start(_main, [2])
	return _main.solo_controller.difficulty_by_slot.get(2, null)


func _expected_start_line(d: SoloDifficulty) -> String:
	var missing := SoloGrade.erlkoenig_missing(_main.solo_controller.shipped_brain_ready())
	return ("NACHTMAHR (core search — Erlkönig did not load)" if missing else "NACHTMAHR (Erlkönig)") \
		if d.planner else "NACHTMAHR (decision tree — Erlkönig did not load)"


func _assert_no_grade_names(text: String, where: String) -> void:
	for word in RETIRED_NAMES:
		assert_str(text) \
			.override_failure_message("%s leaked retired grade text '%s': %s" % [where, word, text]) \
			.not_contains(word)


## Fresh setup (no saved file): plays the strongest shipped preset and logs NACHTMAHR with no grade name.
func test_fresh_setup_plays_strongest_shipped_preset_and_logs_without_grade_name(timeout := 120000) -> void:
	await _boot("")
	assert_str(_main._solo_interactive_grade).is_equal("nachtmahr")
	var d := _seat_ai()
	var ran := SoloDifficulty.preset_for_nachtmahr(_main.solo_controller.shipped_brain_ready())
	assert_str(d.grade_name).is_equal(ran)
	var want := _expected_start_line(d)
	_main.opr_army_manager.start_game()
	await E2EBoot.settle(get_tree())
	var lines := _grade_lines()
	assert_array(lines).contains_exactly([want])
	_assert_no_grade_names(str(lines[0]), "fresh start line")


## Saved lower grade: raised to the strongest shipped preset on load, logs once with no grade name.
func test_a_saved_lower_grade_is_raised_to_strongest_on_load(timeout := 120000) -> void:
	await _boot("zwielicht")
	assert_str(_main._solo_interactive_grade).is_equal("nachtmahr")
	var d := _seat_ai()
	var ran := SoloDifficulty.preset_for_nachtmahr(_main.solo_controller.shipped_brain_ready())
	assert_str(d.grade_name if d != null else "none").is_equal(ran)
	assert_bool(d != null and d.planner) \
		.override_failure_message("saved lower grade was not raised to the planner").is_true()
	assert_array(_grade_lines()).override_failure_message("logged before the game started").is_empty()
	_main.opr_army_manager.start_game()
	await E2EBoot.settle(get_tree())
	var want := _expected_start_line(d)
	var lines := _grade_lines()
	assert_array(lines).contains_exactly([want])
	_assert_no_grade_names(str(lines[0]), "raised start line")
	_main._solo_apply_difficulty()   # a mid-game re-apply (controller rebuild) does not repeat it
	assert_int(_grade_lines().size()).is_equal(1)


## Start Game without guided deployment: a saved lower grade still raises to NACHTMAHR on arrival.
func test_a_game_started_before_nachtmahr_sits_down_logs_it_on_arrival(timeout := 120000) -> void:
	await _boot("finsternis")
	_main.solo_ai_slots = {2: true}
	_main.opr_army_manager.start_game()
	await E2EBoot.settle(get_tree())
	assert_array(_grade_lines()).is_empty()
	SoloHarness.controller(_main)
	var d: SoloDifficulty = _main.solo_controller.difficulty_by_slot.get(2, null)
	var lines := _grade_lines()
	assert_array(lines).contains_exactly([_expected_start_line(d)])
	_assert_no_grade_names(str(lines[0]), "arrival start line")


# === Side menu picker in the AI row of the real left-menu solo panel ===

func _ai_checkbox(pid: int) -> CheckButton:
	for c in _main.solo_panel_box.get_children():
		if c is CheckButton and (c as CheckButton).text.begins_with("AI plays P%d" % pid):
			return c
	return null


func _grade_option() -> OptionButton:
	for c in _main.solo_panel_box.get_children():
		if c is OptionButton and (c as OptionButton).item_count > 0 and str((c as OptionButton).get_item_metadata(0)) == "nachtmahr":
			return c
	return null


## Two imported armies, the player ticks "AI plays P2" (the panel rebuilds deferred).
func _panel_with_ai_on_p2() -> void:
	_main.opr_army_manager.armies = {1: null, 2: null}
	_main._refresh_solo_panel()
	var cb := _ai_checkbox(2)
	if cb != null:
		cb.button_pressed = true
	await E2EBoot.settle(get_tree())


func test_the_ai_row_offers_only_nachtmahr_with_no_grade_names(timeout := 120000) -> void:
	await _boot("")
	await _panel_with_ai_on_p2()
	var opt := _grade_option()
	assert_object(opt).override_failure_message("no NACHTMAHR picker in the solo panel").is_not_null()
	if opt == null:
		return
	assert_int(opt.get_index()).override_failure_message("the picker is not in P2's AI row").is_equal(_ai_checkbox(2).get_index() + 1)
	var desc := SoloGrade.description("nachtmahr", _main._solo_erlkoenig_missing())
	var texts: Array = []
	for i in opt.item_count:
		texts.append(opt.get_item_text(i))
	assert_array(texts).contains_exactly(["NACHTMAHR — " + desc])
	assert_bool(opt.is_item_disabled(0)).override_failure_message("NACHTMAHR must be selectable").is_false()
	assert_int(opt.selected).is_equal(0)
	assert_str(opt.text).is_equal("NACHTMAHR")
	assert_str(opt.tooltip_text).contains(desc)
	assert_str(opt.tooltip_text).not_contains("difficulty grade")
	_assert_no_grade_names(opt.text, "picker button text")
	_assert_no_grade_names(opt.tooltip_text, "picker tooltip")
	_assert_no_grade_names(opt.get_item_text(0), "picker item text")


func test_saved_low_grade_shows_nachtmahr_in_picker_and_survives_restart(timeout := 180000) -> void:
	await _boot("daemmerung")
	await _panel_with_ai_on_p2()
	var opt := _grade_option()
	assert_object(opt).override_failure_message("no NACHTMAHR picker in the solo panel").is_not_null()
	if opt == null:
		return
	assert_int(opt.selected).is_equal(0)
	assert_str(opt.text).is_equal("NACHTMAHR")
	opt.item_selected.emit(0)
	SoloHarness.controller(_main)
	var d: SoloDifficulty = _main.solo_controller.difficulty_by_slot.get(2, null)
	var ran := SoloDifficulty.preset_for_nachtmahr(_main.solo_controller.shipped_brain_ready())
	assert_str(d.grade_name if d != null else "none").is_equal(ran)
	_main.opr_army_manager.start_game()
	await E2EBoot.settle(get_tree())
	assert_array(_grade_lines()).contains_exactly([_expected_start_line(d)])
	# Restart: a fresh main.tscn on the same saved file stays on NACHTMAHR.
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	await _mount()
	assert_str(_main._solo_interactive_grade).is_equal("nachtmahr")
	await _panel_with_ai_on_p2()
	var again := _grade_option()
	assert_int(again.selected if again != null else -1).is_equal(0)
	assert_str(again.text if again != null else "").is_equal("NACHTMAHR")
