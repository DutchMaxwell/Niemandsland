extends GdUnitTestSuite
## GEN-3: a generated board as data - the record a table, a save and a peer share, its code and the silent re-roll.
## Red before the step: there is no res://scripts/generated_board.gd.

const SCRIPT := "res://scripts/generated_board.gd"


## A stand-in for NmlCore.boardgen_tiers: seeds in `bad` have a problem, every other seed is accepted. It makes the
## generator versions 1 ..= `current`; a version's board has its own digest.
class StubCore:
	extends RefCounted
	var bad: Array = []
	var asked: Array = []
	var current := 1

	func boardgen_tiers(seed_value: int, theme: String) -> Dictionary:
		return boardgen_tiers_versioned(seed_value, theme, current)

	func boardgen_tiers_versioned(seed_value: int, theme: String, version: int) -> Dictionary:
		asked.append(seed_value)
		var problems: Array = ["unreachable"] if bad.has(seed_value) else []
		if version < 1 or version > current:
			problems.append("unknown generator version")
			version = current
		return {"tiers": {}, "solid_cells": [], "cells": [], "version": version,
			"digest": "%016x" % (seed_value * 31 + theme.length() + 1000 * version), "problems": problems}


func _gb() -> GDScript:
	assert_bool(ResourceLoader.exists(SCRIPT)).override_failure_message("no generated board script").is_true()
	return load(SCRIPT) if ResourceLoader.exists(SCRIPT) else null


func test_a_code_round_trips() -> void:
	var gb := _gb()
	if gb == null:
		return
	var rec: Dictionary = gb.call("resolve", "tiefwerk", 1234, StubCore.new())
	assert_dict(rec).contains_key_value("seed", 1234).contains_key_value("theme", "deepworks") \
		.contains_key_value("id", "tiefwerk").contains_key_value("version", 1)
	var code: String = gb.call("code", rec)
	assert_str(code).is_equal("TW-1-1234")
	var back: Dictionary = gb.call("parse", code, 1)
	assert_dict(back).contains_key_value("id", "tiefwerk").contains_key_value("seed", 1234)
	assert_str(gb.call("code", gb.call("resolve", "ruined_town", 7, StubCore.new()))).is_equal("RT-1-7")


func test_a_foreign_version_is_refused_with_its_reason() -> void:
	var gb := _gb()
	if gb == null:
		return
	var back: Dictionary = gb.call("parse", "TW-2-1234", 1)
	assert_bool(back.has("seed")).is_false()
	assert_str(str(back.get("reason", ""))).contains("another version")
	assert_bool((gb.call("parse", "XX-1-5", 1) as Dictionary).has("seed")).is_false()
	assert_bool((gb.call("parse", "TW-1-abc", 1) as Dictionary).has("seed")).is_false()


func test_a_problem_seed_is_silently_rerolled_to_the_next() -> void:
	var gb := _gb()
	if gb == null:
		return
	var core := StubCore.new()
	core.bad = [500, 501]
	var rec: Dictionary = gb.call("resolve", "tiefwerk", 500, core)
	assert_int(int(rec.get("seed", -1))).is_equal(502)
	assert_array(core.asked).is_equal([500, 501, 502])
	core.bad = range(900, 950)
	assert_dict(gb.call("resolve", "tiefwerk", 900, core)).is_empty()
	assert_dict(gb.call("resolve", "castle", 1, StubCore.new())).is_empty()


## GEN-11: a stored record is checked against this build's board of the same seed - equal digest and version = "",
## else the reason names both board codes; a record without a digest (the dev door's) is not checked.
func test_a_stored_board_is_checked_against_this_builds() -> void:
	var gb := _gb()
	if gb == null:
		return
	var core := StubCore.new()
	var rec: Dictionary = gb.call("resolve", "tiefwerk", 77, core)
	assert_str(gb.call("verify", rec, core)).is_empty()
	var planted := rec.duplicate()
	planted["digest"] = "0000000000000000"
	assert_str(gb.call("verify", planted, core)).contains("TW-1-77").contains("does not match")
	var older := rec.duplicate()
	older["version"] = 0
	assert_str(gb.call("verify", older, core)).contains("board version 0").contains("this build makes version 1")
	assert_str(gb.call("verify", {"seed": 7, "theme": ""}, core)).is_empty()


## Town square plan: a code of an older generator version is laid as that version made it (version 1 keeps the centre
## fountain); a newer one is refused.
func test_an_older_version_code_lays_that_versions_board() -> void:
	var gb := _gb()
	if gb == null:
		return
	var back: Dictionary = gb.call("parse", "RT-1-7", 2)
	assert_dict(back).contains_key_value("version", 1).contains_key_value("seed", 7).contains_key_value("id", "ruined_town")
	for newer in ["RT-3-7", "RT-0-7"]:
		assert_str(str((gb.call("parse", newer, 2) as Dictionary).get("reason", ""))).contains("another version")
	var core := StubCore.new()
	core.current = 2
	var old: Dictionary = gb.call("resolve", "ruined_town", 7, core, 1)
	assert_str(gb.call("code", old)).is_equal("RT-1-7")
	assert_str(str(old["digest"])).is_not_equal(str((gb.call("resolve", "ruined_town", 7, core) as Dictionary)["digest"]))
	assert_str(gb.call("verify", old, core)).is_empty()
	var planted := old.duplicate()
	planted["version"] = 3
	assert_str(gb.call("verify", planted, core)).contains("board version 3")


## The real core: RT-1-42 is the board it always was (the frozen version-1 digest), the current version another one.
func test_the_core_lays_rt_1_42_as_it_always_was() -> void:
	var rec := GeneratedBoard.resolve("ruined_town", 42, null, 1)
	assert_str(str(rec.get("digest", ""))).is_equal("acda780062931af3")
	assert_str(GeneratedBoard.code(rec)).is_equal("RT-1-42")
	assert_str(GeneratedBoard.verify(rec)).is_empty()
	assert_str(str(GeneratedBoard.resolve("ruined_town", 42).get("digest", ""))).is_not_equal("acda780062931af3")


## Startup already refused a missing core. Each lookup must still reach the generator.
func test_board_records_do_not_repeat_the_startup_check() -> void:
	var source := FileAccess.get_file_as_string(SCRIPT)
	for method in ["resolve", "tiers", "layout", "_core_version", "verify"]:
		var body := source.get_slice("static func %s(" % method, 1).get_slice("\nstatic func ", 0)
		assert_str(body).override_failure_message("%s lost its core lookup" % method).contains('instantiate("NmlCore")')
		assert_bool(body.contains('class_exists("NmlCore")')).override_failure_message(
			"%s checks for the core after startup" % method).is_false()


func test_missing_seed_gives_no_tiers() -> void:
	assert_dict(GeneratedBoard.tiers({"theme": "deepworks"})).is_empty()
