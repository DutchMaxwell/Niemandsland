extends GdUnitTestSuite
## one-core-deploy D6 J1+J2: the order of a hand-placed deployment is judged by the rules core.
## main._table_warn_deploy_order asks NmlCore.deploy_order_break (one unit each in turn from the roll-off winner, which
## may stand one unit ahead; Scouts after all other units). The table's old law is frozen below as the witness: the core
## answers the same on a sweep of every count, side and Scout case.


## The table's law before this door (main._table_warn_deploy_order), frozen as the parity witness: "" | "scout_early" |
## "out_of_turn".
static func _witness(scout: bool, waiting: int, slot: int, first: int, mine: int, theirs: int, other_waiting: bool) -> String:
	if scout:
		return "scout_early" if waiting > 0 else ""
	var ahead := 1 if slot == first else 0
	return "out_of_turn" if mine > theirs + ahead and other_waiting else ""


static func _ask(scout: bool, waiting: int, slot: int, first: int, mine: int, theirs: int, other_waiting: bool) -> Dictionary:
	var q := {"scout": scout, "waiting_non_scouts": waiting, "slot": slot, "first_slot": first, "mine": mine,
		"theirs": theirs, "other_waiting": other_waiting}
	return (ClassDB.instantiate("NmlCore") as Object).call("deploy_order_break", JSON.stringify(q))


func test_the_core_answers_the_tables_old_law_on_every_case() -> void:
	var n := 0
	var bad: Array = []
	for scout in [false, true]:
		for waiting in range(0, 4):
			for slot in [1, 2]:
				for first in [1, 2]:
					for mine in range(0, 5):
						for theirs in range(0, 5):
							for other in [false, true]:
								var want := _witness(scout, waiting, slot, first, mine, theirs, other)
								var got := str(_ask(scout, waiting, slot, first, mine, theirs, other).get("kind", "<none>"))
								n += 1
								if got != want:
									bad.append([scout, waiting, slot, first, mine, theirs, other, want, got])
	assert_int(n).is_equal(1600)
	assert_array(bad).override_failure_message("core vs table law: %s" % [bad.slice(0, 8)]).is_empty()


func test_the_answer_carries_the_counts_the_warning_names() -> void:
	var late := _ask(false, 3, 2, 1, 2, 1, true)
	assert_str(str(late.get("kind"))).is_equal("out_of_turn")
	assert_int(int(late.get("mine", -1))).is_equal(2)
	assert_int(int(late.get("theirs", -1))).is_equal(1)
	var early := _ask(true, 4, 1, 1, 0, 0, true)
	assert_str(str(early.get("kind"))).is_equal("scout_early")
	assert_int(int(early.get("waiting", -1))).is_equal(4)


## The roll-off decides who is first, not who placed first: the loser's first unit before the winner's is out of turn.
func test_the_roll_off_loser_placing_first_is_out_of_turn() -> void:
	assert_str(str(_ask(false, 6, 2, 1, 1, 0, true).get("kind"))).is_equal("out_of_turn")
	assert_str(str(_ask(false, 6, 1, 1, 1, 0, true).get("kind"))).is_equal("")
