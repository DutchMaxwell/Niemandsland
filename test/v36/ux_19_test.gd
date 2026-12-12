extends GdUnitTestSuite
## Rules 3.6 wave, row UX-19 (F10, ruling D-PERMODEL): the Hit & Run family's post-attack step needs EVERY
## model of the activating unit to carry the rule, joined heroes included. Below EPOCH_73_V36 the host's own
## rules decide alone, exactly as before. A unit where only some models carry it stays put and leaves one
## battle-log line naming the rule. The verdict is the core's: the body's tail reads the door
## `NmlCore.hit_and_run_answer` (`sim::hit_and_run_answer`) instead of deciding it. The core's twin is
## core/nml-core/src/tests/sim/v36_ux_19.rs.

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	SoloController.fast_planner = false
	SoloController.fast_planner_guard = SoloController.FAST_PLANNER_GUARD


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests - restore


## The core's answer for a host carrying `host_rules` with one joined hero carrying `hero_rules`
## (gf/orc_marauders: the book fields Hit & Run, so the registry gate answers yes).
func _answer(host_rules: Array, hero_rules: Array) -> Dictionary:
	var profile := {"unit_id": "u", "name": "Raiders", "quality": 4, "defense": 4, "tough": 1,
		"wounds_max": [1], "model_count": 1, "weapons": [], "game_system": "gf",
		"faction_folder": "orc_marauders", "special_rules": host_rules, "attached_hero_rules": [hero_rules]}
	return (ClassDB.instantiate("NmlCore") as Object).call("hit_and_run_answer", profile, true, AiActRecorder.rules_epoch)


func test_host_with_hit_and_run_and_a_joined_hero_without_it_still_steps_at_epoch_72() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var answer := _answer(["Hit & Run"], [])
	assert_bool(bool(answer["carries"])).override_failure_message("below the 3.6 epoch the host alone decides, as before").is_true()
	assert_bool(bool(answer["mixed"])).is_false()
	assert_str(str(answer["note"])).is_empty()


func test_host_with_hit_and_run_and_a_joined_hero_without_it_stays_put_and_says_why_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var answer := _answer(["Hit & Run"], [])
	assert_bool(bool(answer["mixed"])).override_failure_message("the hero lacks the rule, so the unit may not step").is_true()
	assert_str(str(answer["note"])).is_equal("Hit & Run: Raiders stays put - not every model in the unit has the rule")


func test_hit_and_run_on_the_joined_hero_alone_stays_silent_at_epoch_72() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var answer := _answer([], ["Hit & Run"])
	assert_bool(bool(answer["carries"])).is_false()
	assert_bool(bool(answer["mixed"])).is_false()
	assert_str(str(answer["note"])).is_empty()


func test_hit_and_run_on_the_joined_hero_alone_stays_put_and_says_why_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var answer := _answer([], ["Hit & Run"])
	assert_bool(bool(answer["mixed"])).override_failure_message("rules-must-log: one carrier among the models leaves no line today").is_true()
	assert_str(str(answer["note"])).is_equal("Hit & Run: Raiders stays put - not every model in the unit has the rule")


func test_hit_and_run_steps_when_every_model_carries_it_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var answer := _answer(["Hit & Run"], ["Hit & Run"])
	assert_bool(bool(answer["carries"])).is_true()
	assert_bool(bool(answer["mixed"])).is_false()
	assert_str(str(answer["note"])).is_empty()