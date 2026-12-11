extends GdUnitTestSuite
## The roll-off winner of one pair of dice and the first Re-Deployment side are the rules core's
## (`NmlCore.roll_off_winner`, `NmlCore.redeploy_first_side`). Book text: GF / AoF Advanced Rulebook v3.6.0 p.4
## ROLL-OFFS ("The player with the highest result wins the roll-off, and in the event of a tie the players must re-roll
## until there is a winner"), p.7 ("On the first round of the game, the player that won the deployment roll-off gets the
## first turn"); army books 3.6.1 Re-Deployment ("Players alternate in placing Re-Deployment units, starting with the
## player that activates next").
##
## The witnesses compare the core with the table code it replaces, frozen here verbatim from the last tree that held it
## (scripts/deployment_roll_off.gd `_valid`, scripts/main.gd `_solo_run_redeployment`), over every input shape, and
## prove the comparison can fail: the same sweep with one rule inverted (the lower die wins / the loser goes first) must
## report differences.


## The guest's check of the host's wire result before the door, verbatim.
static func _frozen_valid(p: Dictionary) -> bool:
	var a := int(p.get("p1", 0))
	var b := int(p.get("p2", 0))
	return clampi(a, 1, 6) == a and clampi(b, 1, 6) == b and a != b and int(p.get("winner", 0)) == (1 if a > b else 2)


## The planted fault: the same check with the rule inverted (the lower die wins).
static func _planted_valid(p: Dictionary) -> bool:
	var a := int(p.get("p1", 0))
	var b := int(p.get("p2", 0))
	return clampi(a, 1, 6) == a and clampi(b, 1, 6) == b and a != b and int(p.get("winner", 0)) == (1 if a < b else 2)


## The table's first Re-Deployment side and the hint's wording before the door, verbatim (fsm = _solo_deploy_fsm).
static func _frozen_first(opener: int, fsm: Dictionary, ai_slot: int, human_slot: int) -> Array:
	var winner_is_ai := bool(fsm.get("winner_is_ai", true))
	var first: int = opener if opener == 1 or opener == 2 else (ai_slot if winner_is_ai else human_slot)
	return [first, "the AI" if winner_is_ai else "you"]


## The adapter after the door: the roll-off winner as a FACT, the core names the side (scripts/main.gd).
static func _door_first(core: Object, opener: int, fsm: Dictionary, ai_slot: int, human_slot: int) -> Array:
	var winner: int = opener if opener == 1 or opener == 2 \
		else (ai_slot if bool(fsm.get("winner_is_ai", true)) else human_slot)
	var first := int(core.call("redeploy_first_side", winner))
	return [first, "the AI" if first == ai_slot else "you"]


func _wire_results() -> Array:
	var out: Array = [{}, {"p1": 4}, {"p2": 3, "winner": 2}, {"p1": "5", "p2": "2", "winner": "1"}, {"p1": 5.0, "p2": 2.0, "winner": 1.0}]
	for a in range(-1, 9):
		for b in range(-1, 9):
			for w in range(-1, 4):
				out.append({"p1": a, "p2": b, "winner": w})
	return out


func test_the_core_names_the_roll_off_winner_and_the_first_re_deployment_side() -> void:
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	for door in ["roll_off_winner", "redeploy_first_side"]:
		assert_bool(core != null and core.has_method(door)).override_failure_message("NmlCore has no %s" % door).is_true()
	if core == null or not core.has_method("roll_off_winner") or not core.has_method("redeploy_first_side"):
		return
	assert_int(int(core.call("roll_off_winner", 6, 1))).is_equal(1)
	assert_int(int(core.call("roll_off_winner", 2, 3))).is_equal(2)
	assert_int(int(core.call("roll_off_winner", 4, 4))).override_failure_message("a tie names no winner").is_equal(0)
	assert_int(int(core.call("roll_off_winner", 7, 1))).override_failure_message("7 is no die result").is_equal(0)
	assert_int(int(core.call("redeploy_first_side", 1))).is_equal(1)
	assert_int(int(core.call("redeploy_first_side", 2))).is_equal(2)
	assert_int(int(core.call("redeploy_first_side", 0))).is_equal(0)


## Witness: the guest's check through the door accepts exactly the wire results the frozen table check accepted; the
## planted inversion (lower die wins) differs, so the sweep is not blind.
func test_the_guest_check_is_the_old_table_check() -> void:
	if not ClassDB.class_exists("NmlCore") or not (ClassDB.instantiate("NmlCore") as Object).has_method("roll_off_winner"):
		fail("NmlCore has no roll_off_winner")
		return
	var cases := _wire_results()
	var diffs: Array = []
	var planted := 0
	var accepted := 0
	for p: Dictionary in cases:
		var door := DeploymentRollOff._valid(p)
		if door != _frozen_valid(p):
			diffs.append(p)
		if door != _planted_valid(p):
			planted += 1
		accepted += int(door)
	prints("ROLL-OFF WINNER SWEEP cases=%d accepted=%d diff=%d planted_diff=%d" % [cases.size(), accepted, diffs.size(), planted])
	assert_int(accepted).override_failure_message("the sweep holds no accepted result: it is blind").is_greater(0)
	assert_array(diffs).override_failure_message("the door differs from the old table check: %s" % str(diffs.slice(0, 5))).is_empty()
	assert_int(planted).override_failure_message("the planted lower-die rule is not caught: the sweep is blind").is_greater(0)


## Witness: the first Re-Deployment side (and the hint's "the AI" / "you") through the door is the frozen table's for
## every opener, roll-off record and seat layout; the planted inversion (the loser goes first) differs.
func test_the_first_re_deployment_side_is_the_old_table_side() -> void:
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	if core == null or not core.has_method("redeploy_first_side"):
		fail("NmlCore has no redeploy_first_side")
		return
	var n := 0
	var diffs: Array = []
	var planted := 0
	for opener in [-1, 0, 1, 2, 3]:
		for fsm: Dictionary in [{}, {"winner_is_ai": true}, {"winner_is_ai": false}]:
			for slots: Array in [[1, 2], [2, 1]]:
				# The hint is shown only on a solo table (opener 0: the guided deployment); a both-AI game (the only caller
				# that hands an opener) holds both slots in solo_ai_slots (main.set_both_ai), so it never shows the hint.
				var old := _frozen_first(opener, fsm, slots[0], slots[1])
				var got := _door_first(core, opener, fsm, slots[0], slots[1])
				n += 1
				if got[0] != old[0] or (opener == 0 and got[1] != old[1]):
					diffs.append([opener, fsm, slots, old, got])
				if got[0] != 3 - int(old[0]):
					planted += 1
	prints("REDEPLOY FIRST SIDE SWEEP cases=%d diff=%d planted_diff=%d" % [n, diffs.size(), planted])
	assert_array(diffs).override_failure_message("the door differs from the old table side: %s" % str(diffs.slice(0, 5))).is_empty()
	assert_int(planted).override_failure_message("the planted loser-first rule is not caught: the sweep is blind").is_equal(n)
