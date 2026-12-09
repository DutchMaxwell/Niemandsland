extends GdUnitTestSuite
## Rules 3.6 wave, row SHO-18b: the offensive Surge/Shred alias families fire only on a
## CHARGE from over 6"; below EPOCH_73_V36 the old unconditional read stays. A non-charging
## strike-back pays nothing from 73 (SHO-18b-fix). The Rust twin covers the dice
## (the table's hit and save seams that rolled them here are deleted); this file keeps the gate case.


var _epoch_before := 0


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before


## The shared gate: a charge needs over 6", a non-charging strike-back pays nothing at 73.
func test_the_family_gate_is_six_inches_charging_from_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var main: Node = auto_free(preload("res://scripts/main.gd").new())
	assert_bool(main._solo_alias_charge_over(true, 7.0)) \
		.override_failure_message("a 7\" charge clears the 6\" gate").is_true()
	assert_bool(main._solo_alias_charge_over(true, 3.0)) \
		.override_failure_message("a 3\" charge stays inside the 6\" gate").is_false()
	assert_bool(main._solo_alias_charge_over(false, 0.0)) \
		.override_failure_message("a non-charging strike-back pays nothing from 73").is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(main._solo_alias_charge_over(true, 3.0)) \
		.override_failure_message("below 73 the old unconditional read stays").is_true()
