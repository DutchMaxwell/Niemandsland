extends GdUnitTestSuite
## Solo opponent picker model: only NACHTMAHR is selectable, saved lower grades are refused and
## raised on load, the one-line description keeps the truthful Erlkönig fallback warning, and
## only a solo player or co-op host sees the picker.

const CFG := "user://test_solo_grade_picker.cfg"


func before_test() -> void:
	ProjectSettings.set_setting(SoloGrade.CFG_OVERRIDE_SETTING, CFG)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))


func after_test() -> void:
	ProjectSettings.set_setting(SoloGrade.CFG_OVERRIDE_SETTING, "")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))


func test_only_nachtmahr_is_saved_and_retired_grades_are_refused() -> void:
	SoloGrade.save("nachtmahr")
	assert_str(SoloGrade.load_saved()).is_equal("nachtmahr")
	for retired in ["daemmerung", "zwielicht", "finsternis", "albtraum"]:
		SoloGrade.save(retired)
		assert_str(SoloGrade.load_saved()) \
			.override_failure_message("retired grade '%s' overwrote saved choice" % retired) \
			.is_equal("nachtmahr")


func test_nachtmahr_has_a_one_line_description_without_grade_names() -> void:
	assert_str(SoloGrade.description("nachtmahr", false)).is_equal("Erlkönig: thinks several moves ahead")
	assert_str(SoloGrade.description("nachtmahr", true)).is_equal("Erlkönig did not load; plays the core search")
	for g in SoloGrade.GRADES:
		var line := SoloGrade.description(g, true)
		assert_str(line).override_failure_message("%s has no description" % g).is_not_empty()
		assert_bool(line.contains("\n")).is_false()
		for forbidden in ["Dämmerung", "Zwielicht", "Finsternis", "Albtraum", "coming"]:
			assert_str(line).not_contains(forbidden)


func test_fallback_warning_appears_only_when_erlkoenig_is_missing() -> void:
	assert_str(SoloGrade.description("nachtmahr", true)).is_equal("Erlkönig did not load; plays the core search")
	assert_str(SoloGrade.description("nachtmahr", false)).is_equal("Erlkönig: thinks several moves ahead")
	assert_str(SoloGrade.description("zwielicht", true)).is_equal("Erlkönig did not load; plays the core search")


func test_only_a_solo_player_or_the_host_picks_the_opponent() -> void:
	assert_bool(SoloGrade.picker_visible(false, false)).is_true()   # solo, no room
	assert_bool(SoloGrade.picker_visible(true, true)).is_true()     # co-op host
	assert_bool(SoloGrade.picker_visible(true, false)).is_false()   # co-op guest
