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
const RollLog := preload("res://test/support/roll_log_facade.gd")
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


## A button reading `text` in row `row_name` of the dice panel, or null.
func _row_button(row_name: String, text: String) -> Button:
	var row := _t.main.find_child(row_name, true, false)
	if row == null:
		return null
	for n in row.find_children("*", "Button", true, false):
		if (n as Button).text == text:
			return n as Button
	return null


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

## A hand reroll keeps the kind of the roll it belongs to, on the sender's table and in the
## broadcast the peer's table reads; a fresh hand throw behind it is an attack again.
func test_a_hand_reroll_keeps_the_kind_of_its_roll(timeout := 240000) -> void:
	_t.teardown()
	_t = await SkirmishTable.boot(self, "O")
	_t.net.player_names[PEER] = PEER_NAME
	_t.lines.clear()

	await _press_target(4)
	var two := _row_button("DiceCountSelector", "2")
	(
		assert_object(two)
			. override_failure_message("no quick-pick 2 button in the dice panel")
			. is_not_null()
	)
	two.pressed.emit()
	await _t.runner.simulate_frames(1)

	# A local defense roll (2 dice at 4+, one six) reads as a block.
	await RollLog.show_faces_of_kind(_t.main, [6, 3], 4, "You", "defense", "Defense save: Grunts")
	assert_str(_last_line()).is_equal("You defend: 6 3 → 1 block (4+)")

	var chip := _row_button("RerollRow", "6s")
	(
		assert_object(chip)
			. override_failure_message("no 6s reroll button in the dice panel")
			. is_not_null()
	)
	assert_bool(chip.disabled).override_failure_message("the 6s reroll button is disabled after a roll with a six").is_false()
	var lines_before := _t.lines.size()
	chip.pressed.emit()
	var deadline := Time.get_ticks_msec() + 30000
	while _t.lines.size() <= lines_before and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	(
		assert_int(_t.lines.size())
			. override_failure_message("the reroll never wrote a battle-log line")
			. is_greater(lines_before)
	)
	var local_line := _last_line()
	(
		assert_bool(local_line.begins_with("You defend: ") and local_line.contains(" block") and not local_line.contains(" hit"))
			. override_failure_message("the defense reroll reads as hits: " + local_line)
			. is_true()
	)

	# The broadcast of the reroll carries the defense kind; the peer's table words it as blocks.
	var wire_args: Array = []
	for i in range(_t.net.wire.size() - 1, -1, -1):
		var frame: Dictionary = _t.net.wire[i]
		if str(frame.get("t", "")) == "rpc" and str((frame.get("p", {}) as Dictionary).get("m", "")) == "sync_dice_roll":
			wire_args = (frame.get("p", {}) as Dictionary).get("a", [])
			break
	(
		assert_int(wire_args.size())
			. override_failure_message("the reroll did not broadcast a dice roll")
			. is_equal(3)
	)
	var results: Array = wire_args[0]
	var context: Dictionary = (wire_args[1] as Dictionary).duplicate(true)
	var tags: Array = wire_args[2]
	assert_str(str(context.get(DiceRules.CTX_ROLL_KIND, ""))).is_equal("defense")
	_t.real_net().remote_dice_rolled.emit(PEER, results, context.duplicate(true), tags)
	await _t.runner.simulate_frames(2)
	var peer_line := _last_line()
	(
		assert_bool(peer_line.begins_with("%s defends: " % PEER_NAME) and peer_line.contains(" block") and not peer_line.contains(" hit"))
			. override_failure_message("the peer's table reads the reroll as hits: " + peer_line)
			. is_true()
	)

	# A fresh hand throw behind the reroll is an attack again.
	var quick := _row_button("ButtonRow", "Quick")
	(
		assert_object(quick)
			. override_failure_message("no Quick button in the dice panel")
			. is_not_null()
	)
	lines_before = _t.lines.size()
	quick.pressed.emit()
	deadline = Time.get_ticks_msec() + 30000
	while _t.lines.size() <= lines_before and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	var fresh_line := _last_line()
	(
		assert_bool(fresh_line.begins_with("You: ") and fresh_line.contains(" hit") and not fresh_line.contains("defend") and not fresh_line.contains("block"))
			. override_failure_message("a fresh hand throw after a defense reroll does not read as hits: " + fresh_line)
			. is_true()
	)
