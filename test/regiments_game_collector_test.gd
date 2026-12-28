extends GdUnitTestSuite
## The campaign collector must count one real engine difference once, never its own RESULT line.

const GameSuite := preload("res://test/e2e/e2e_aofr_whole_regiments_game_test.gd")


func test_one_engine_error_and_its_own_result_line_count_once() -> void:
	var rows: Array = [
		{"line": "CoreActivation.land_delta: Change Acolyte Chanters.moved_round differs (table 2, core 1)", "round": 2},
		{"line": "RESULT seed=361004 round=2 unit=Change Acolyte Chanters action=activation field=land_delta:moved_round table=2 core=1", "round": 2},
	]
	var seen := {}
	var got: Array = GameSuite.collect_land_deltas(rows, 1, "advances", seen)
	assert_int(got.size()).override_failure_message("one engine error plus its own RESULT line must count once").is_equal(1)
	assert_str(str(got[0].get("unit", ""))).is_equal("Change Acolyte Chanters")
	assert_str(str(got[0].get("field", ""))).is_equal("land_delta:moved_round")
	var again: Array = GameSuite.collect_land_deltas(rows, 1, "advances", seen)
	assert_int(again.size()).override_failure_message("the same difference in the same activation must be deduplicated").is_equal(0)
