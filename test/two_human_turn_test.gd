extends GdUnitTestSuite
## Pure two-human turn state (plan 2.T1): alternation, TAIL, round end, opener rule, refusal.

const TT := preload("res://scripts/two_human_turn.gd")


func _fresh(opener: int, counts: Dictionary):
	var t = TT.new(1, 2)
	t.start_round(opener, counts)
	return t


func test_alternates_one_two_one_two() -> void:
	var t = _fresh(1, {1: 2, 2: 2})
	assert_int(t.side_on_turn).is_equal(1)
	assert_int(t.after_activation(1, {1: 1, 2: 2})).is_equal(2)
	assert_int(t.after_activation(2, {1: 1, 2: 1})).is_equal(1)
	assert_int(t.after_activation(1, {1: 0, 2: 1})).is_equal(2)


func test_tail_when_other_side_runs_dry() -> void:
	var t = _fresh(1, {1: 3, 2: 1})
	assert_int(t.after_activation(1, {1: 2, 2: 1})).is_equal(2)
	assert_int(t.after_activation(2, {1: 2, 2: 0})).is_equal(1)
	assert_int(t.after_activation(1, {1: 1, 2: 0})).is_equal(1)
	assert_bool(t.can_activate(2)).is_false()


func test_next_opener_is_side_that_did_not_activate_last() -> void:
	var t = _fresh(1, {1: 1, 2: 2})
	t.after_activation(1, {1: 0, 2: 2})
	t.after_activation(2, {1: 0, 2: 1})
	t.after_activation(2, {1: 0, 2: 0})
	assert_int(t.next_round_opener()).is_equal(1)
	var t2 = _fresh(1, {1: 1, 2: 1})
	t2.after_activation(1, {1: 0, 2: 1})
	t2.after_activation(2, {1: 0, 2: 0})
	assert_int(t2.next_round_opener()).is_equal(1)
	t2.start_round(t2.next_round_opener(), {1: 2, 2: 2})
	assert_int(t2.side_on_turn).is_equal(1)


func test_out_of_turn_activation_is_refused() -> void:
	var t = _fresh(1, {1: 2, 2: 2})
	assert_bool(t.can_activate(2)).is_false()
	assert_int(t.after_activation(2, {1: 2, 2: 1})).is_equal(1)
	assert_int(t.side_on_turn).is_equal(1)
	assert_int(t.next_round_opener()).is_equal(TT.NONE)


## The wiped opener yields through the rules core: start_round asks `first_turn` (after the
## round-start arrivals); nobody is on turn when neither side has a unit. RED: the table's own
## yield, first turn or alternation back in two_human_turn.gd.
func test_wiped_opener_yields() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_int(int(core.call("first_turn", 1, false, true))).is_equal(2)
	assert_int(int(core.call("first_turn", 1, false, false))).is_equal(0)
	assert_int(int(core.call("first_turn", 2, true, false))).is_equal(2)
	assert_int(_fresh(1, {1: 0, 2: 2}).side_on_turn).is_equal(2)
	assert_int(_fresh(2, {1: 1, 2: 0}).side_on_turn).is_equal(1)
	assert_int(_fresh(1, {1: 0, 2: 0}).side_on_turn).is_equal(TT.NONE)
	var src := FileAccess.get_file_as_string("res://scripts/two_human_turn.gd")
	var asks := src.contains('"next_on_turn"')
	assert_bool(asks).override_failure_message("the alternation does not ask the core").is_true()
	var own_rule := src.contains("elif _count(")
	assert_bool(own_rule).override_failure_message("the table's own alternation is back").is_false()
