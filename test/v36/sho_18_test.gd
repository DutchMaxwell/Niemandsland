extends GdUnitTestSuite
## Rules 3.6 wave, row SHO-18: the offensive Surge/Shred alias families (Brutal, Violent,
## Warbound, Ferocious and their siblings) fire only from a shot over 9". Below
## EPOCH_73_V36 the old unconditional read stays. The Rust twin covers the dice
## (the table's hit and save seams that rolled them here are deleted); this file keeps the gate case.


var _epoch_before := 0


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before


## The shared gate: a shot needs over 9", and 72 keeps the old read.
func test_the_family_gate_is_nine_inches_shooting_from_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var main: Node = auto_free(preload("res://scripts/main.gd").new())
	assert_bool(main._solo_alias_family_over(10.0)) \
		.override_failure_message("a 10\" shot clears the 9\" gate").is_true()
	assert_bool(main._solo_alias_family_over(7.0)) \
		.override_failure_message("a 7\" shot stays inside the 9\" gate").is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(main._solo_alias_family_over(7.0)) \
		.override_failure_message("below 73 the old unconditional read stays").is_true()
