extends GdUnitTestSuite
## New board online (maintainer ruling 29.11.): "New board" needs both players. The table that presses it sends the drawn board
## (record + its layout) as the live command `propose_new_board` and keeps its own board until the other table answers;
## the other table checks it may (no unit deployed), asks its player, lays the record through the join's door (the
## digest check, the layout fallback) and answers `confirm_new_board` with the digest it laid; the proposer then lays
## its record and compares the digests. "Not now" (or a refusal) answers `decline_new_board`: both boards stay.
## Real: the main scene on the online seat (the WireNet transport, the command door), the board's release door, the core.

const BOARD := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "O")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(_t.main.apply_generated_board(BOARD)).override_failure_message("seed 42's board is laid").is_true()


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _sent(type: String) -> Array:
	return _t.net.wire.filter(func(c: Dictionary) -> bool: return str(c["t"]) == type)


func _code() -> String:
	return GeneratedBoard.code(_t.main.generated_board())


## A board record of another seed, as a proposing table sends it.
func _other() -> Dictionary:
	var rec := GeneratedBoard.resolve("tiefwerk", 913825)
	rec["layout"] = str(_t.main.generated_board().get("layout", ""))   # any carried layout; the digest check decides
	return rec


## A guest whose link is down is told and lays no board; the table stays.
@warning_ignore('unused_parameter')
func test_a_guest_without_a_link_is_told_and_lays_no_board(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	_t.net.is_host = false
	_t.net.table_number.open_room()
	_t.net.active = false
	var before := _code()
	_t.net.wire.clear()
	assert_bool(_t.main.new_board()).override_failure_message("the guest with a broken link laid a board").is_false()
	assert_str(_code()).override_failure_message("the guest laid a board").is_equal(before)
	assert_array(_sent("propose_new_board")).override_failure_message("the guest asked with its link down").is_empty()
	assert_bool(_t.toast_shows("Only the host edits the map.")).override_failure_message("nobody told the player: " + _t.toast_text()).is_true()


@warning_ignore('unused_parameter')
func test_the_press_asks_and_the_confirm_lays(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var button := _t.main.find_child("NewBoardButton", true, false) as Button
	assert_bool(button != null and button.visible).override_failure_message("New board shows online too").is_true()
	assert_bool(_t.main.new_board()).is_true()
	var asked := _sent("propose_new_board")
	assert_int(asked.size()).override_failure_message("one proposal on the wire").is_equal(1)
	if asked.is_empty():
		return
	var rec: Dictionary = (asked[0]["p"] as Dictionary)["board"]
	assert_str(str(rec.get("layout", ""))).override_failure_message("the proposal carries its layout").is_not_empty()
	assert_str(_code()).override_failure_message("nothing changes before the answer").is_equal("TW-1-42")
	_t.net.command_received.emit("confirm_new_board", {"digest": str(rec["digest"])}, 2)
	assert_str(_code()).is_equal(GeneratedBoard.code(rec))
	assert_int(_t.count("New board: %s (agreed by both players)" % GeneratedBoard.code(rec))).is_equal(1)


@warning_ignore('unused_parameter')
func test_a_confirm_with_another_digest_is_named(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	_t.main.new_board()
	_t.net.command_received.emit("confirm_new_board", {"digest": "0000000000000000"}, 2)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.begins_with("⚠ New board") and l.contains("0000000000000000")).size()) \
		.override_failure_message("the mismatch is named: %s" % [_t.lines]).is_equal(1)


@warning_ignore('unused_parameter')
func test_agreeing_lays_the_proposed_board_and_confirms(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var rec := _other()
	_t.main.answer_new_board(true, rec, 2)
	assert_str(_code()).is_equal(GeneratedBoard.code(rec))
	assert_str(str(_t.main.generated_board().get("digest", ""))).is_equal(str(rec["digest"]))
	var ok := _sent("confirm_new_board")
	assert_int(ok.size()).is_equal(1)
	if not ok.is_empty():
		assert_str(str((ok[0]["p"] as Dictionary)["digest"])).is_equal(str(rec["digest"]))


@warning_ignore('unused_parameter')
func test_not_now_keeps_both_boards(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	_t.main.answer_new_board(false, _other(), 2)
	assert_str(_code()).is_equal("TW-1-42")
	assert_int(_sent("decline_new_board").size()).is_equal(1)
	_t.main.new_board()
	_t.net.command_received.emit("decline_new_board", {"why": "Bea did not agree"}, 2)
	assert_str(_code()).is_equal("TW-1-42")
	assert_int(_t.count("Bea did not agree — the board stays")).override_failure_message("%s" % [_t.lines]).is_equal(1)


@warning_ignore('unused_parameter')
func test_a_proposal_after_deployment_began_is_declined_unasked(timeout := 120000, do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 18.0)   # a unit on the table
	_t.net.command_received.emit("propose_new_board", {"board": _other()}, 2)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main.get_children().any(func(c: Node) -> bool: return c is PromptCard)) \
		.override_failure_message("nobody is asked").is_false()
	var no := _sent("decline_new_board")
	assert_int(no.size()).is_equal(1)
	if not no.is_empty():
		assert_str(str((no[0]["p"] as Dictionary)["why"])).contains("before any unit is deployed")
	assert_str(_code()).is_equal("TW-1-42")
