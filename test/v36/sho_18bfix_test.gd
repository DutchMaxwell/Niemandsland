extends GdUnitTestSuite
## Rules 3.6 wave, row SHO-18b-fix: the Surge/Shred alias families pay on a charge over 6"
## and on a shot over 9", never on a non-charging melee strike-back. Below EPOCH_73_V36
## the old unconditional read stays. The Rust twin covers the dice (the table's hit and
## save seams that rolled them here are deleted); this file keeps the gate case.


var _epoch_before := 0


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before


## The shared gate: a strike-back pays nothing at 73; the shot and charge bands stay.
func test_the_family_gate_is_charge_or_shot_only_from_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var main: Node = auto_free(preload("res://scripts/main.gd").new())
	assert_bool(main._solo_alias_charge_over(true, 7.0)) \
		.override_failure_message("a 7\" charge clears the 6\" gate").is_true()
	assert_bool(main._solo_alias_charge_over(true, 3.0)) \
		.override_failure_message("a 3\" charge stays inside the 6\" gate").is_false()
	assert_bool(main._solo_alias_charge_over(false, 0.0)) \
		.override_failure_message("a strike-back pays no charge bonus").is_false()
	assert_bool(main._solo_alias_family_over(0.0)) \
		.override_failure_message("a melee strike-back pays no alias bonus").is_false()
	assert_bool(main._solo_alias_family_over(7.0)) \
		.override_failure_message("a 7\" shot stays inside the 9\" gate").is_false()
	assert_bool(main._solo_alias_family_over(10.0)) \
		.override_failure_message("a 10\" shot clears the 9\" gate").is_true()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(main._solo_alias_charge_over(false, 0.0)) \
		.override_failure_message("below 73 the old unconditional read stays").is_true()
	assert_bool(main._solo_alias_family_over(0.0)) \
		.override_failure_message("below 73 melee keeps the old read").is_true()
