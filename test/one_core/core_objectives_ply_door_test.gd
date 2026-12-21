extends GdUnitTestSuite
## The two doors for placing objectives in turns: `NmlCore.objectives_ai_ply` (one marker of the
## solo opponent, by the Solo & Co-op procedure from its rules epoch) and
## `NmlCore.objectives_spot_check` (why a spot is refused, by the gate every marker passes).

const RULE := "Solo & Co-op: Objectives Set Up"
## acts.rs `PENDING_EPOCH_SOLO_OBJECTIVE_SQUARES`.
const SQUARES_EPOCH := 187
const FRONT_LINE := {
	"zones": {
		"1": [[[-36.0, -24.0], [36.0, -24.0], [36.0, -12.0], [-36.0, -12.0]]],
		"2": [[[-36.0, 12.0], [36.0, 12.0], [36.0, 24.0], [-36.0, 24.0]]],
	}
}


func _core() -> Object:
	assert_bool(ClassDB.class_exists("NmlCore")).override_failure_message("core not loaded").is_true()
	return ClassDB.instantiate("NmlCore")


func _ply(epoch: int) -> Dictionary:
	return _core().objectives_ai_ply(JSON.stringify({
		"seed": 11, "ply": 1, "placer": 2, "placed": [[-20, 2]], "style": FRONT_LINE,
		"cells": [], "n": 30, "table_in": [72.0, 48.0], "rules_epoch": epoch}))


func _check(x: float, z: float, placed: Array) -> Dictionary:
	return _core().objectives_spot_check(JSON.stringify({
		"x": x, "z": z, "placed": placed, "style": FRONT_LINE, "cells": [], "n": 30}))


func test_the_ai_ply_names_the_rule_from_its_epoch() -> void:
	var at: Dictionary = _ply(SQUARES_EPOCH)
	assert_bool(at.has("pos")).is_true()
	assert_str(str(at["log"])).starts_with(RULE)
	assert_str(str(_ply(SQUARES_EPOCH - 1)["log"])).is_empty()


func test_the_spot_check_names_the_reason_and_the_blocker() -> void:
	assert_dict(_check(-10.0, 2.0, [[-20, 2]])).is_empty()
	var near: Dictionary = _check(-11.0, 2.0, [[-30, 2], [-20, 2]])
	assert_str(str(near["reason"])).is_equal("too_close")
	assert_int(int(near["index"])).is_equal(1)
	assert_float(float(near["dist_in"])).is_equal(9.0)
	assert_str(str(_check(0.0, 20.0, [])["reason"])).is_equal("in_zone")
