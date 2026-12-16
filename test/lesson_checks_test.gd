extends GdUnitTestSuite
## Unit tests for LessonChecks: each check gets a RED case (now == base, must not pass) and a GREEN
## case (now shows the goal), proving the check can actually fail before it can pass.


func _step(check_name: String, args: Dictionary) -> Dictionary:
	return {"all": [{"check": check_name, "args": args}]}


func test_camera_turned() -> void:
	var step := _step("camera_turned", {"deg": 20})
	var base := {"yaw": 0.0}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"yaw": deg_to_rad(25.0)}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_camera_zoomed() -> void:
	var step := _step("camera_zoomed", {"ratio": 0.18})
	var base := {"cam_dist": 10.0}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"cam_dist": 15.0}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_camera_panned() -> void:
	var step := _step("camera_panned", {"m": 0.15})
	var base := {"pivot": Vector3.ZERO}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"pivot": Vector3(0.2, 0.0, 0.0)}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_counter_grew() -> void:
	var step := _step("counter_grew", {"key": "measure"})
	var base := {"counters": {"measure": 0}}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"counters": {"measure": 1}}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_counter_at_least() -> void:
	# Absolute (not delta): an event that fires DURING a step's action can only be gated once the
	# counter already sits in the step's own base snapshot.
	var step := _step("counter_at_least", {"key": "log:pile_in", "n": 1})
	assert_bool(LessonChecks.passes(step, {"counters": {}}, {"counters": {}})).is_false()
	assert_bool(LessonChecks.passes(step, {"counters": {"log:pile_in": 1}}, {"counters": {"log:pile_in": 1}})).is_true()


func test_flag() -> void:
	var step := _step("flag", {"key": "ready"})
	var base := {"ready": false}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"ready": true}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_at_least() -> void:
	var step := _step("at_least", {"key": "units_p1", "n": 1})
	var base := {"units_p1": 0}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"units_p1": 1}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_value_changed() -> void:
	var step := _step("value_changed", {"key": "biome"})
	var base := {"biome": "grassland"}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"biome": "desert"}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_value_is() -> void:
	var step := _step("value_is", {"key": "phase", "value": 1})
	var base := {"phase": 0}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"phase": 1}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_all_of_one_failing_entry_fails_the_step() -> void:
	var step := {"all": [
		{"check": "flag", "args": {"key": "a"}},
		{"check": "flag", "args": {"key": "b"}},
	]}
	var base := {"a": false, "b": false}
	var now := {"a": true, "b": false}
	assert_bool(LessonChecks.passes(step, now, base)).is_false()
	var now_both := {"a": true, "b": true}
	assert_bool(LessonChecks.passes(step, now_both, base)).is_true()


func test_unknown_check_fails() -> void:
	var step := _step("no_such_check", {})
	assert_bool(LessonChecks.passes(step, {}, {})).is_false()


func test_unit_selected_whole() -> void:
	var step := _step("unit_selected_whole", {"tag": "alpha"})
	var base := {"tags": {"alpha": {"selected_whole": false}}}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"tags": {"alpha": {"selected_whole": true}}}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_unit_moved() -> void:
	var step := _step("unit_moved", {"tag": "alpha", "inches": 3.0})
	var base := {"tags": {"alpha": {"centroid_in": Vector2(0.0, 12.0)}}}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"tags": {"alpha": {"centroid_in": Vector2(0.0, 8.0)}}}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()


func test_bravo_rush_requires_more_than_six_inches() -> void:
	var step: Dictionary = SpielschuleLessons.steps_for("S-04")[6]
	assert_str(step.id).is_equal("rush_bravo")
	var base := {"tags": {"bravo": {"centroid_in": Vector2(5, 15)}}}
	var now := {"round": 2, "move_mode": ObjectManager.MovementCap.RUSH,
		"tags": {"bravo": {"centroid_in": Vector2(5, 9)}}}
	assert_bool(LessonChecks.passes(step, now, base)).is_false()
	now.tags.bravo.centroid_in = Vector2(5, 8.75)
	assert_bool(LessonChecks.passes(step, now, base)).is_true()
	now.move_mode = ObjectManager.MovementCap.ADVANCE
	assert_bool(LessonChecks.passes(step, now, base)).is_false()


func test_tag_flag() -> void:
	var step := _step("tag_flag", {"key": "activated", "tag": "alpha", "value": true})
	var base := {"tags": {"alpha": {"activated": false}}}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"tags": {"alpha": {"activated": true}}}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()
	# A tag the snapshot does not carry can never satisfy the check.
	assert_bool(LessonChecks.passes(step, {"tags": {}}, base)).is_false()


func test_gap_at_most() -> void:
	var step := _step("gap_at_most", {"tag": "target", "inches": 1.0})
	var base := {"tags": {"target": {"enemy_gap_in": 8.0}}}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"tags": {"target": {"enemy_gap_in": 0.5}}}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()
	# A tag the snapshot does not carry can never satisfy the check.
	assert_bool(LessonChecks.passes(step, {"tags": {}}, base)).is_false()


func test_obj_within() -> void:
	var step := _step("obj_within", {"tag": "alpha", "index": 0, "inches": 3.0})
	var base := {"tags": {"alpha": {"obj_dist_in": [8.0, 12.0, 20.0]}}}
	assert_bool(LessonChecks.passes(step, base, base)).is_false()
	var now := {"tags": {"alpha": {"obj_dist_in": [2.5, 9.0, 18.0]}}}
	assert_bool(LessonChecks.passes(step, now, base)).is_true()
	# A tag or index the snapshot does not carry can never satisfy the check.
	assert_bool(LessonChecks.passes(step, {"tags": {}}, base)).is_false()
	var oob := _step("obj_within", {"tag": "alpha", "index": 5, "inches": 3.0})
	assert_bool(LessonChecks.passes(oob, now, base)).is_false()


func test_missing_tag_is_false_for_unit_checks() -> void:
	var base := {"tags": {}}
	var now := {"tags": {}}
	assert_bool(LessonChecks.passes(_step("unit_selected_whole", {"tag": "alpha"}), now, base)).is_false()
	assert_bool(LessonChecks.passes(_step("unit_moved", {"tag": "alpha", "inches": 1.0}), now, base)).is_false()
	assert_bool(LessonChecks.passes(_step("gap_at_most", {"tag": "alpha", "inches": 1.0}), now, base)).is_false()
