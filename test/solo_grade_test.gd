extends GdUnitTestSuite
## Solo opponent selection: the solo menu offers only NACHTMAHR at the strongest shipped preset, with no
## difficulty grade names anywhere in the picker, start text or labels. Saved lower grades are raised to
## NACHTMAHR on load; tutorial opponents keep their own in-memory Dämmerung preset.

const CFG := "user://test_solo_grade.cfg"
const HARNESS := "niemandsland/harness_mode"


func before_test() -> void:
	ProjectSettings.set_setting(SoloGrade.CFG_OVERRIDE_SETTING, CFG)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))


func after_test() -> void:
	ProjectSettings.set_setting(SoloGrade.CFG_OVERRIDE_SETTING, "")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))


func test_only_nachtmahr_is_offered_and_selectable() -> void:
	assert_array(SoloGrade.GRADES).contains_exactly(["nachtmahr"])
	assert_str(SoloGrade.DEFAULT).is_equal("nachtmahr")
	assert_bool(SoloGrade.selectable("nachtmahr")).is_true()
	assert_str(SoloGrade.display_name("nachtmahr")).is_equal("NACHTMAHR")
	for retired in ["daemmerung", "zwielicht", "finsternis", "albtraum", "kriegsherr", ""]:
		assert_bool(SoloGrade.selectable(retired)).override_failure_message("%s must not be selectable" % retired).is_false()
		assert_str(SoloGrade.sanitize(retired)).is_equal("nachtmahr")
		assert_str(SoloGrade.display_name(retired)).is_equal("NACHTMAHR")
	assert_str(SoloGrade.sanitize(" NACHTMAHR ")).is_equal("nachtmahr")


func test_every_solo_grade_maps_to_the_strongest_shipped_preset() -> void:
	for g in ["nachtmahr", "albtraum", "finsternis", "zwielicht", "daemmerung"]:
		assert_str(SoloGrade.base_preset(g)).is_equal("nachtmahr")
		assert_str(SoloGrade.preset_for(g, true)).is_equal("planner_v0")
		assert_str(SoloGrade.preset_for(g, false)).is_equal("planner_v0")


## The tutorial opponent keeps its gentle tree preset; ordinary solo NACHTMAHR reaches the planner.
func test_tutorial_preset_stays_off_planner_while_nachtmahr_activates_it() -> void:
	var sc: SoloController = auto_free(SoloController.new())
	sc.ai_slot = 2
	sc.set_difficulty(2, SoloDifficulty.for_grade("daemmerung"))
	assert_bool(sc._planner_active()).override_failure_message("tutorial daemmerung activated the planner").is_false()
	sc.set_difficulty(2, SoloDifficulty.for_grade(SoloGrade.preset_for("nachtmahr", true)))
	assert_bool(sc._planner_active()).is_true()


func _assert_knobs(g: String, noise: float, exploit: float, focus: float, coord: float, persist: float) -> void:
	var d := SoloDifficulty.for_grade(g)
	assert_float(d.ev_noise).override_failure_message("%s ev_noise" % g).is_equal(noise)
	assert_float(d.rule_exploitation).override_failure_message("%s rule_exploitation" % g).is_equal(exploit)
	assert_float(d.mission_focus).override_failure_message("%s mission_focus" % g).is_equal(focus)
	assert_float(d.coordination).override_failure_message("%s coordination" % g).is_equal(coord)
	assert_float(d.persistence).override_failure_message("%s persistence" % g).is_equal(persist)
	assert_bool(d.lookahead or d.avoid_overkill or d.endgame_convergence).override_failure_message("%s carries a ceiling-only knob" % g).is_false()


func test_lower_tree_presets_remain_intact_for_tutorials_and_legacy_aliases() -> void:
	_assert_knobs("daemmerung", 0.40, 0.0, 0.35, 0.0, 0.0)   # tutorial opponent
	_assert_knobs("zwielicht", 0.15, 0.5, 0.70, 0.60, 0.5)
	_assert_knobs("finsternis", 0.0, 1.0, 1.0, 1.0, 1.0)
	assert_str(SoloDifficulty.for_grade("kriegsherr").grade_name).is_equal("nachtmahr")


func _write(grade: String) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("solo", "solo_grade", grade)
	cfg.save(CFG)


func test_saved_lower_grades_are_raised_to_nachtmahr_on_load() -> void:
	assert_str(SoloGrade.load_saved()).is_equal("nachtmahr")   # fresh setup, no file yet
	for saved in ["daemmerung", "zwielicht", "finsternis", "albtraum", "nachtmahr", "kriegsherr"]:
		_write(saved)
		assert_str(SoloGrade.load_saved()) \
			.override_failure_message("saved '%s' was not raised to nachtmahr" % saved) \
			.is_equal("nachtmahr")


func test_harness_mode_without_an_override_never_touches_the_players_file() -> void:
	var was: bool = bool(ProjectSettings.get_setting(HARNESS, false))
	ProjectSettings.set_setting(SoloGrade.CFG_OVERRIDE_SETTING, "")
	ProjectSettings.set_setting(HARNESS, true)
	var path := SoloGrade._path()
	ProjectSettings.set_setting(HARNESS, was)
	assert_str(path).is_empty()


func test_start_line_omits_grade_names_and_keeps_truthful_fallback() -> void:
	assert_str(SoloGrade.start_line({"engine": "erlkoenig", "id": "onnx", "hash": "ab"}, false)) \
		.is_equal("NACHTMAHR (Erlkönig)")
	assert_str(SoloGrade.start_line({"engine": "erlkoenig", "id": "hand", "hash": ""}, true)) \
		.is_equal("NACHTMAHR (core search — Erlkönig did not load)")
	assert_str(SoloGrade.start_line({"engine": "classic", "id": "nachtmahr", "hash": ""}, false)) \
		.is_equal("NACHTMAHR (decision tree)")
	assert_str(SoloGrade.start_line({"engine": "classic", "id": "nachtmahr", "hash": ""}, true)) \
		.is_equal("NACHTMAHR (decision tree — Erlkönig did not load)")
	# Tutorial opponent keeps its dedicated in-memory lesson line.
	assert_str(SoloGrade.start_line({"engine": "classic", "id": "daemmerung", "hash": ""}, false)) \
		.is_equal("NACHTMAHR — Dämmerung (decision tree)")
	assert_str(SoloGrade.start_line({"engine": "classic", "id": "zwielicht", "hash": ""}, true)).is_empty()
	assert_str(SoloGrade.start_line({"engine": "classic", "id": "finsternis", "hash": ""}, false)).is_empty()
	assert_str(SoloGrade.start_line({}, false)).is_empty()


## A brain that loaded but does not play this game system (an AoF: Regiments table) is named as off, not as missing; a
## brain that really did not load still says so.
func test_start_line_names_a_brain_routed_off_for_the_game_system() -> void:
	var off := {"engine": "erlkoenig", "id": "hand", "hash": "", "off_for_system": true}
	assert_str(SoloGrade.start_line(off, false)).is_equal("NACHTMAHR (core search — Erlkönig is off for this game system)")
	assert_str(SoloGrade.start_line(off, true)).override_failure_message("really missing wins") \
		.is_equal("NACHTMAHR (core search — Erlkönig did not load)")
	assert_str(SoloGrade.start_line({"engine": "classic", "id": "veteran", "hash": ""}, false)).is_empty()
