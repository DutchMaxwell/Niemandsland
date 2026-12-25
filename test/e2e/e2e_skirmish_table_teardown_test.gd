extends GdUnitTestSuite
## SkirmishTable.teardown restores the rules version and mission statics even when gdUnit has freed
## the scene before after_test (a table booted in the body). The second case follows the first.

var _t: SkirmishTable
var _live_epoch := 0


func before() -> void:
	_live_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
		_t = null


func test_a_a_table_booted_in_the_body_leaves_a_pinned_rules_version_and_mission_statics() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(_live_epoch - 1)
	SoloController.mission_scoring = "escort"
	SoloController.mission_markers = [{"id": "centre"}]
	SoloController.mission_vp = [3, 4]
	SoloController.mission_vp_memo = {"round": 2}
	SoloController.mission_vp_flavour = {"side": "blue"}
	(
		assert_int(AiActRecorder.rules_epoch)
		. override_failure_message("the pin did not stand")
		. is_equal(_live_epoch - 1)
	)


func test_b_the_next_case_starts_at_the_live_rules_version_and_clean_mission_statics() -> void:
	(
		assert_int(AiActRecorder.rules_epoch)
		. override_failure_message("teardown left the pinned rules version behind")
		. is_equal(_live_epoch)
	)
	assert_str(SoloController.mission_scoring).is_equal("end")
	assert_array(SoloController.mission_markers).is_empty()
	assert_array(SoloController.mission_vp).is_equal([0, 0])
	assert_bool(SoloController.mission_vp_memo.is_empty()).is_true()
	assert_bool(SoloController.mission_vp_flavour.is_empty()).is_true()
