extends "res://test/support/real_clicks_suite.gd"
## Rule cards and wheel entries opened with real pointer events on every table kind (S solo, H hotseat, O online).


func test_reckless_piercing_roll_and_skip(seat: String, test_parameters := SEATS) -> void:
	await _test_reckless(seat, true)
	await _reset_case()
	await _test_reckless(seat, false)


func test_push_yes_and_no(seat: String, test_parameters := SEATS) -> void:
	await _run_push(seat, true)
	await _reset_case()
	await _run_push(seat, false)


func test_blast_split_option_button(seat: String, test_parameters := SEATS) -> void:
	await _blast_run(seat, "mates")
	await _reset_case()
	await _blast_run(seat, "auto")


func test_tag_target_picker_boxes_ok_cancel_and_greyed(seat: String, test_parameters := SEATS) -> void:
	await _tag_run(seat, false, true)
	await _reset_case()
	await _tag_run(seat, true, false)


func test_second_wind_wheel_entry(seat: String, test_parameters := [["S1"], ["S2"]]) -> void:
	await _second_wind_run(seat)
