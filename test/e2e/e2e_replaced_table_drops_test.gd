extends GdUnitTestSuite
## A table that is loaded over or cleared takes its open picks, proposals, actions and questions with it, without a word
## in the old rule's name. Real: the main scene, the Load dialog's hand-over, the menu's Clear Table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const OwnerResend := preload("res://test/support/owner_resend_harness.gd")
const SAVE := "user://replaced_table.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOTH := [["load"], ["clear"]]
const BOARD := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}

var _t: SkirmishTable


func after_test() -> void:
	CommandPicks.picking = null
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## A table of Mine (player 1) and Foe (player 2) 8 in apart, saved to SAVE.
func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_t.unit("gf", 1, "Mine", 1, 12, 0.0, 0.0, BLADE)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


func _unit(called: String) -> GameUnit:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == called:
			return unit
	return null


func _drop(how: String) -> void:
	if how == "load":
		await SoloHarness.load_file(_t.main, SAVE)
	elif how == "remote":
		ReplacedTable.remote_clear(_t)
	elif how == "host load" or how == "rejoin":
		await ReplacedTable.receive_table(_t.main, how == "host load")
	else:
		await ReplacedTable.clear_table(_t.main)
	await E2EBoot.settle(get_tree())


func _said() -> String:
	return "\n".join(_t.lines)


func test_a_command_pick_ends_with_its_table(how: String, test_parameters := [["load"], ["clear"], ["remote"]]) -> void:
	await _table("H")
	CommandPicks.picking = _unit("Mine")
	await _drop(how)
	assert_bool(CommandPicks.picking == null).override_failure_message("the pick holds a unit of the old table").is_true()


func test_an_open_target_pick_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table("H")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.main.solo_begin_targeting(_unit("Mine"), true)
	assert_bool(SoloHarness.targeting_unit(_t.main) != null).override_failure_message("no pick is open:\n" + _said()).is_true()
	await _drop(how)
	assert_bool(SoloHarness.targeting_unit(_t.main) == null).override_failure_message("the pick is still open").is_true()


func test_a_new_board_question_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	ReplacedTable.set_new_board_asked(_t.main, {"seed": 7})
	await _drop(how)
	assert_dict(ReplacedTable.new_board_asked(_t.main)).override_failure_message("a late yes would lay the old board").is_empty()


func test_a_rules_proposal_ends_with_its_table(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	assert_bool(_t.main.propose_rules_automation()).is_true()
	await _drop(how)
	assert_bool(ReplacedTable.rules_proposal_pending(_t.main)).override_failure_message("a late yes would switch this table").is_false()


## The records whose rule grant was revoked are noted beside the spell list; they belong to the table they were played on.
func test_the_ended_records_leave_with_the_table(how: String, test_parameters := BOTH) -> void:
	await _table("H")
	ReplacedTable.note_ended_record(_t.main, {"grants_rule": "Furious", "spell": "Blessing"})
	await _drop(how)
	assert_array(ReplacedTable.ended_records(_t.main)).override_failure_message("records of the old table are kept").is_empty()


## The other table's question card is open when the table goes: the card goes with it, and that is no answer: nothing is
## sent, nothing changes, no line on the new table.
func test_the_other_tables_question_closes_with_its_table(question: String, how: String, test_parameters := [
		["rules", "load"], ["rules", "clear"], ["rules", "remote"], ["rules", "host load"], ["board", "load"], ["board", "clear"],
		["board", "remote"], ["board", "host load"]]) -> void:
	await _table("O")
	if question == "rules":
		ReplacedTable.receive_rules_proposal(_t.main, 2)
	else:
		await _t.table_feet(Vector2(4, 4))
		_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
		assert_bool(_t.main.apply_generated_board(BOARD)).override_failure_message("no board on the table").is_true()
		for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
			for model: ModelInstance in unit.models:
				model.node.global_position.x = 40.0   # a new board is asked for only while nothing stands on the table
		var rec := GeneratedBoard.resolve("tiefwerk", 913825)
		rec["layout"] = str(_t.main.generated_board().get("layout", ""))
		_t.net.command_received.emit("propose_new_board", {"board": rec}, 2)
	await E2EBoot.settle(get_tree())
	var cards := func() -> Array:
		return _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion())
	assert_int((cards.call() as Array).size()).override_failure_message("no question is open:\n" + _said()).is_equal(1)
	var sent: int = _t.net.wire.size()
	var said := _t.lines.size()
	await _drop(how)
	assert_array(cards.call()).override_failure_message("the old question is still open").is_empty()
	assert_array(_t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool: return str(f["t"]).contains("rules") or str(f["t"]).contains("new_board"))) \
		.override_failure_message("closing it answered the other table").is_empty()
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.contains("board stays") or l.contains("stay manual"))) \
		.override_failure_message("closing it wrote a line").is_empty()


## The computer's action waits for its player's answer when the table is cleared: the question goes, one line says why the
## action was cut, and nothing of it follows.
@warning_ignore("unused_parameter")
func test_clear_table_ends_a_computer_action_that_waits(action: String, test_parameters := [["shot"], ["charge"], ["card"]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 6.0 if action == "charge" else 14.0, 0.0,
		{"name": "Weapon", "range_in": 0 if action == "charge" else 24, "attacks": 8, "count": 1, "rules": []})
	foe.unit_properties["quality"] = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0, {}, ["Versatile Defense"] if action == "card" else [])
	mine.unit_properties["defense"] = 6
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var open := func() -> bool: return _card("Versatile Defense") != null if action == "card" else SoloHarness.model_pick_open(_t.main)
	var until := Time.get_ticks_msec() + 30000
	while not open.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(open.call()).override_failure_message("the player is asked: %s" % [_t.lines]).is_true()
	await _drop("clear")   # the computer's action is over on its own table before it goes
	var said := _t.lines.size()
	until = Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(open.call()).override_failure_message("the old question stands on the cleared table").is_false()
	var after: Array = _t.lines.slice(said)
	assert_array(after).override_failure_message("after Clear Table: %s" % [after]).is_empty()


func _card(title: String) -> PromptCard:
	for card in _t.main.find_children("*", "PromptCard", false, false):
		if (card as PromptCard).title == title and not card.is_queued_for_deletion():
			return card
	return null


## Online the guest is asked for its saves when the table goes: the released question ends in silence.
func test_a_released_save_roll_is_silent(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var owner := OwnerResend.new(_t.main)
	var faces := [null]
	(func() -> void: faces[0] = await owner.owner_roll(_unit("Foe"), 3, 4, "defense", "defense", {"what": "3 saves"})).call()
	await get_tree().process_frame
	var said := _t.lines.size()
	await _drop(how)
	for _i in 60:
		await get_tree().process_frame
	assert_array(faces[0]).override_failure_message("the old roll answered: %s\n%s" % [faces, _said()]).is_empty()
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.contains("Foe") or l.contains("no answer"))) \
		.override_failure_message("the old rule speaks:\n" + _said()).is_empty()


func test_a_released_choice_is_silent(how: String, test_parameters := BOTH) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var picked := [null]
	(func() -> void: picked[0] = await SoloHarness.owner_choice(_t.main, _unit("Foe"), "wound_alloc:a:b:0", ["x", "y"], {})).call()
	await get_tree().process_frame
	await _drop(how)
	for _i in 60:
		await get_tree().process_frame
	assert_str(str(picked[0])).is_equal("")
	assert_bool(_said().contains("no answer")).override_failure_message("the old rule speaks:\n" + _said()).is_false()


## The host comes back after an outage and sends the same table again: it is not replaced, so the question the other
## table still waits on stays open and its answer still counts.
func test_a_rejoin_of_the_host_keeps_the_waiting_requests() -> void:
	await _table("O")
	_t.seat_guest(30.0)
	ReplacedTable.receive_rules_proposal(_t.main, 2)
	var picked := [null]
	(func() -> void: picked[0] = await SoloHarness.owner_choice(_t.main, _unit("Foe"), "wound_alloc:a:b:0", ["x", "y"], {})).call()
	await get_tree().process_frame
	var asked: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")
	assert_int(asked.size()).override_failure_message("the guest is asked").is_equal(1)
	await _drop("rejoin")
	assert_int(_t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion()).size()) \
		.override_failure_message("the other table's question is gone:\n" + _said()).is_equal(1)
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_cancelled")) \
		.override_failure_message("the waiting request was cancelled").is_empty()
	_t.answer_owner(int((asked[0]["p"] as Dictionary)["req"]), ["y"])
	for _i in 60:
		await get_tree().process_frame
	assert_str(str(picked[0])).override_failure_message("the answer after the rejoin is lost:\n" + _said()).is_equal("y")


## An incoming save has no model rings. A rejoin keeps it open, but even a replacement
## without request_cancelled must close the card before any roll or reply.
func test_a_guest_keeps_the_save_card_only_until_the_host_loads() -> void:
	await _table("O")
	_t.seat_guest(30.0)
	_t.net.is_host = false
	_t.net.my_slot = 2
	SoloHarness.auto_saves(_t.main, false)
	var owner := OwnerResend.new(_t.main)
	var cards := func() -> int:
		return _t.main.find_children("*", "PromptCard", true, false).filter(func(c: PromptCard) -> bool:
			return c.visible and c.title.to_lower().contains("incoming fire")).size()
	owner.owner_receives({"req": 4, "rs": "game", "unit": _unit("Foe").unit_id, "kind": "defense",
		"count": 2, "target": 4, "ask": {"weapon": "Rifles", "striker": "Raiders", "defense": 4, "ap": 0}}, 1)
	await _t.runner.simulate_frames(3)
	assert_int(cards.call()).is_equal(1)
	await _drop("rejoin")
	assert_int(cards.call()).is_equal(1)
	await _drop("host load")
	assert_int(cards.call()).is_zero()
	assert_int(owner.dice_log_count()).is_zero()
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")).is_empty()


## Only the host's load marks its table as a new one; a join or rejoin sends the same table.
func test_the_host_says_whether_its_table_is_a_new_one(after_load: bool, test_parameters := [[true], [false]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	ReplacedTable.send_table(_t.main, after_load)
	var frames: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")
	assert_int(frames.size()).is_equal(1)
	assert_bool(bool(((frames[0]["p"] as Dictionary)["state"] as Dictionary).get("table_replaced", false))).is_equal(after_load)


## The other table's Clear Table cannot be waited for. The shot that wakes after it takes no further step, and the core
## is not asked about a unit that is gone.
func test_an_attack_that_wakes_after_the_table_is_gone_takes_no_step() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var foe := _t.unit("gf", 2, "Foe", 1, 12, 14.0, 0.0, {"name": "Weapon", "range_in": 24, "attacks": 8, "count": 1, "rules": []})
	foe.unit_properties["quality"] = 2
	var mine := _t.unit("gf", 1, "Mine", 3, 3, 0.0, 0.0)
	mine.unit_properties["defense"] = 6
	SoloHarness.instant(_t.main, false)
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	assert_bool(await _t.start(mine)).is_true()
	(func() -> void: await _t.end(mine)).call()
	var until := Time.get_ticks_msec() + 30000
	while not SoloHarness.model_pick_open(_t.main) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(SoloHarness.model_pick_open(_t.main)).override_failure_message("the player is asked: %s" % [_t.lines]).is_true()
	await assert_error(func() -> void: await _clear_from_the_other_table()).is_success()


func _clear_from_the_other_table() -> void:
	ReplacedTable.remote_clear(_t)
	await get_tree().create_timer(3.0).timeout


func _asked() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")


## Start a throw or a question for the guest's unit; `result` gets what the waiting rule is told.
func _ask_the_guest(asks: String, result: Array) -> void:
	if asks == "roll":
		var owner := OwnerResend.new(_t.main)
		result[0] = await owner.owner_roll(_unit("Foe"), 3, 4, "defense", "defense", {"what": "3 saves"})
	else:
		result[0] = await SoloHarness.owner_choice(_t.main, _unit("Foe"), "wound_alloc:a:b:0", ["x", "y"], {})


## Nothing of the old rule follows: no answer for it, no throw in the guest's name, no line.
func _assert_silent(result: Array, said: int) -> void:
	assert_bool(str(result[0]) in ["", "[]"]).override_failure_message("the old rule got: %s\n%s" % [result, _said()]).is_true()
	assert_array(_t.lines.slice(said).filter(func(l: String) -> bool: return l.contains("rolled their") or l.contains("no answer") \
		or l.contains("AI (Foe)") or l.contains("Waiting for"))).override_failure_message("the old rule speaks:\n" + _said()).is_empty()


## The guest leaves, the link is lost or its answer arrives, and before the waiting rule wakes the table is cleared.
func test_what_happens_just_before_a_clear_starts_nothing(asks: String, before: String, test_parameters := [["roll", "leaves"],
		["roll", "link lost"], ["roll", "answers"], ["choice", "leaves"], ["choice", "link lost"], ["choice", "answers"]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var result := [null]
	_ask_the_guest(asks, result)
	await get_tree().process_frame
	assert_int(_asked().size()).override_failure_message("the guest is asked").is_equal(1)
	var said := _t.lines.size()
	match before:
		"leaves":
			_t.guest_leaves()   # no frame in between: the waiting rule is released one frame later
		"link lost":
			ReplacedTable.lose_the_link(_t.main, "rejoin fails")
		"answers":
			_t.answer_owner(int((_asked()[0]["p"] as Dictionary)["req"]), [6, 6, 6] if asks == "roll" else ["y"])
	await ReplacedTable.clear_table(_t.main)
	for _i in 90:
		await get_tree().process_frame
	_assert_silent(result, said)
	assert_int(_asked().size()).is_equal(1)


## The returning guest has no seat yet, so the request waits for one. The table is cleared meanwhile: nothing is sent to
## the guest who gets the seat back, and nothing is thrown for one who does not.
func test_a_request_that_waits_for_a_seat_ends_with_its_table(asks: String, seated_again: bool, test_parameters := [
		["roll", true], ["roll", false], ["choice", true], ["choice", false]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	_t.net.peer_to_slot.erase(2)
	var result := [null]
	_ask_the_guest(asks, result)
	await get_tree().process_frame
	assert_int(_asked().size()).override_failure_message("nobody is seated to ask").is_equal(0)
	var said := _t.lines.size()
	await ReplacedTable.clear_table(_t.main)
	if seated_again:
		_t.net.peer_to_slot[2] = 2
	await get_tree().create_timer(5.0).timeout   # past the bounded wait for a seat
	assert_int(_asked().size()).override_failure_message("the old request is sent after all:\n" + _said()).is_equal(0)
	_assert_silent(result, said)


## The control: laid again after the host's rejoin the table is the same one, and the waiting rule gets its answer.
func test_a_rejoin_keeps_the_waiting_request(asks: String, test_parameters := [["roll"], ["choice"]]) -> void:
	await _table("O")
	_t.seat_guest(30.0)
	var result := [null]
	_ask_the_guest(asks, result)
	await get_tree().process_frame
	ReplacedTable.lay_the_same_table(_t.main)
	_t.answer_owner(int((_asked()[0]["p"] as Dictionary)["req"]), [6, 6, 6] if asks == "roll" else ["y"])
	for _i in 30:
		await get_tree().process_frame
	assert_str(str(result[0])).override_failure_message("the answer is lost:\n" + _said()).is_equal("[6, 6, 6]" if asks == "roll" else "y")
