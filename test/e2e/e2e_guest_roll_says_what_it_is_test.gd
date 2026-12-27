extends GdUnitTestSuite
## E2E — the dice a peer sends over the wire keep the kind of roll they were on the sender's table.
##
## THE DEFECT. A roll's wording in the battle log ("blocks" for a save, "passed/failed" for a
## morale test, "casting attempt" for a cast) came from the local pending kind on the receiving
## table, which is normally "attack". Every roll of the other player therefore read as an attack,
## even a successful save. The sender's context carried target, modifier and purpose but not the
## roll kind. The guest must also keep its own pending kind separate: a local roll between two
## peer rolls still reads as its own kind.
##
## The suite delivers the real peer signal on the REAL main.tscn and its real NetworkManager and
## reads the real battle log and tray purpose label.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const PEER := 2
const PEER_NAME := "Bea"

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.real_net().player_names[PEER] = PEER_NAME
	_t.lines.clear()


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## The real success-target button of the dice panel (the UI a player presses).
func _press_target(target: int) -> void:
	var want := "Count rolls of %d+" % target
	var found: Button = null
	for n in _t.main.find_children("*", "Button", true, false):
		var b := n as Button
		if b != null and b.tooltip_text.begins_with(want):
			found = b
			break
	(
		assert_object(found)
		. override_failure_message("no success target button for %d+" % target)
		. is_not_null()
	)
	found.pressed.emit()
	await _t.runner.simulate_frames(1)


## One roll as the peer's table sends it: the context carries the sender's kind under "roll_kind".
func _peer_roll(faces: Array, kind: String, target: int, purpose: String) -> void:
	var context := {
		DiceRules.CTX_TARGET: target,
		DiceRules.CTX_MODIFIER: 0,
		DiceRules.CTX_REROLL_MODE: DiceRules.REROLL_NONE,
		DiceRules.CTX_REROLL_COUNT: 0,
		DiceRules.CTX_PURPOSE: purpose,
		"roll_kind": kind,
	}
	_t.real_net().remote_dice_rolled.emit(PEER, faces, context, [])
	await _t.runner.simulate_frames(2)


func _last_line() -> String:
	(
		assert_int(_t.lines.size())
		. override_failure_message("no battle-log line was written")
		. is_greater(0)
	)
	return str(_t.lines[_t.lines.size() - 1])


## Guest sees saves, morale and casting in the sender's words, with the sender's purpose and
## threshold; a local hit between them still reads as a local attack.
func test_guest_rolls_say_what_they_are(timeout := 120000) -> void:
	# A defense roll from the peer: one save, three misses against 4+.
	await _peer_roll([6, 3, 2, 1], "defense", 4, "Defense save: Grunts")
	assert_str(_last_line()).is_equal("%s defends: 6 3 2 1 → 1 block (4+)" % PEER_NAME)
	assert_str(_t.main.roll_purpose_label.text).is_equal("Defense save: Grunts")

	# A local hit between two peer rolls: the peer's defense kind must not leak into it.
	await _press_target(2)
	seed(20261227)
	_t.main.quick_roll_button.pressed.emit()
	await _t.runner.simulate_frames(2)
	var local_line := _last_line()
	(
		assert_bool(local_line.begins_with("You: "))
		. override_failure_message("local roll line: " + local_line)
		. is_true()
	)
	(
		assert_bool(local_line.contains(" → ") and local_line.contains(" hit"))
		. override_failure_message("local hit reads wrong: " + local_line)
		. is_true()
	)
	(
		assert_bool(not local_line.contains("defend") and not local_line.contains("block"))
		. override_failure_message(
			"the peer's save wording leaked into the local roll: " + local_line
		)
		. is_true()
	)

	# A morale test from the peer: one passed die against 6+.
	await _peer_roll([2, 6], "morale", 6, "Morale test: Grunts")
	assert_str(_last_line()).is_equal("%s: 6 2 → passed (6+)" % PEER_NAME)
	assert_str(_t.main.roll_purpose_label.text).is_equal("Morale test: Grunts")

	# A cast from the peer: the casting line, not hits.
	await _peer_roll([5, 1], "cast", 4, "Cast: Fireball")
	assert_str(_last_line()).is_equal("%s: 5 1 → casting attempt (4+)" % PEER_NAME)
	assert_str(_t.main.roll_purpose_label.text).is_equal("Cast: Fireball")

	# A plain attack from the peer keeps the hit wording.
	await _peer_roll([4, 1], "attack", 4, "Shooting: Rifle")
	assert_str(_last_line()).is_equal("%s: 4 1 → 1 hit (4+)" % PEER_NAME)
	assert_str(_t.main.roll_purpose_label.text).is_equal("Shooting: Rifle")
