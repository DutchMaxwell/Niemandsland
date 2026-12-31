extends GdUnitTestSuite
## New board online: everybody at the table is asked, and the host settles the proposal once for all of them. A guest's
## proposal and every answer go to the host (`propose_new_board`, `answer_new_board`); the host asks (`ask_new_board`) and
## gives its word (`settle_new_board`): one No and the board stays, the last Yes and it is laid, first at the host.
## Real: the main scene on the online seat (the WireNet transport, the command door), the question, the board's release door,
## the core. Constructed: the other players, who send their commands by hand.

const HostSeat := preload("res://test/support/host_seat_facade.gd")
const BOARD := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}
const OLD := "TW-1-42"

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


## The players `others` are at the table beside the host.
func _host(others: Array) -> void:
	_t.net.connected_peers.assign(others)
	for peer: int in others:
		_t.net.validated_peers[peer] = true
		_t.net.peer_to_slot[peer] = peer


## This table is a guest's.
func _guest() -> void:
	_t.net.is_host = false
	_t.net.my_peer = 2
	_t.net.my_slot = 2
	_t.net.table_number.take_over(["room", 1])


func _sent(type: String) -> Array:
	return _t.net.wire.filter(func(c: Dictionary) -> bool: return str(c["t"]) == type).map(func(c: Dictionary) -> Variant: return c["p"])


func _says(peer: int, type: String, payload: Dictionary) -> void:
	_t.net.command_received.emit(type, payload, peer)
	await _t.runner.simulate_frames(3)


func _code() -> String:
	return GeneratedBoard.code(_t.main.generated_board())


## A board record of another seed, as a table that proposes it sends it.
func _other(number := 913825) -> Dictionary:
	var rec := GeneratedBoard.resolve("tiefwerk", number)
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


## The open questions about a board; the host's question about the rules also comes when somebody joins.
func _cards() -> Array:
	return _t.main.get_children().filter(func(c: Node) -> bool:
		return c is PromptCard and c.title == "Lay a new board?" and not c.is_queued_for_deletion())


func test_the_last_yes_lays_the_board(others: Array, test_parameters := [[[2]], [[2, 3]], [[]]]) -> void:
	_host(others)
	var button := _t.main.find_child("NewBoardButton", true, false) as Button
	assert_bool(button != null and button.visible).override_failure_message("New board shows online too").is_true()
	assert_bool(_t.main.new_board()).is_true()
	assert_array(_cards()).override_failure_message("who proposes is not asked").is_empty()
	for peer: int in others:
		assert_str(_code()).override_failure_message("laid before player %d has answered" % peer).is_equal(OLD)
		assert_array(_sent("settle_new_board")).is_empty()
		await _says(peer, "answer_new_board", {"id": _sent("ask_new_board")[0]["id"], "why": ""})
	var word := _sent("settle_new_board")
	assert_int(word.size()).override_failure_message("the host gives its word once").is_equal(1)
	assert_str(str(word[0]["why"])).is_empty()
	assert_str(str(word[0]["board"].get("layout", ""))).override_failure_message("the word carries the layout").is_not_empty()
	assert_str(_code()).is_equal(GeneratedBoard.code(word[0]["board"]))
	assert_str(_code()).is_not_equal(OLD)
	assert_int(_t.count("New board: %s (agreed by all players" % _code())).is_equal(1)


## One No ends it for everybody, and a Yes that comes later lays nothing.
func test_one_no_ends_it_for_everybody() -> void:
	_host([2, 3])
	_t.main.new_board()
	var id: int = _sent("ask_new_board")[0]["id"]
	await _says(3, "answer_new_board", {"id": id, "why": "Bea did not agree"})
	await _says(2, "answer_new_board", {"id": id, "why": ""})
	assert_str(_code()).is_equal(OLD)
	assert_array(_sent("settle_new_board").map(func(w: Dictionary) -> String: return w["why"])).is_equal(["Bea did not agree"])
	assert_int(_t.count("Bea did not agree — the board stays")).override_failure_message("%s" % [_t.lines]).is_equal(1)


## A player answers one proposal, once. A late Yes to the older one leaves the newer one open.
func test_an_answer_counts_for_its_own_proposal() -> void:
	_host([2, 3])
	_t.main.new_board()
	_t.main.new_board()
	var asked := _sent("ask_new_board")
	assert_int(asked.size()).is_equal(2)
	for id: int in [asked[0]["id"], asked[1]["id"]]:
		await _says(2, "answer_new_board", {"id": id, "why": ""})
		await _says(2, "answer_new_board", {"id": id, "why": ""})
	await _says(3, "answer_new_board", {"id": asked[0]["id"], "why": ""})
	assert_str(_code()).is_equal(OLD)
	await _says(3, "answer_new_board", {"id": asked[1]["id"], "why": ""})
	assert_str(_code()).is_equal(GeneratedBoard.code(asked[1]["board"]))


## A guest proposes. The host asks its own player and the third one, and counts both.
func test_a_guests_proposal_goes_through_the_host(agree: bool, test_parameters := [[true], [false]]) -> void:
	_host([2, 3])
	await _says(2, "propose_new_board", {"board": _other()})
	assert_array(_sent("ask_new_board").map(func(q: Dictionary) -> int: return q["by"])).is_equal([2])
	assert_int(_cards().size()).override_failure_message("the host is not asked").is_equal(1)
	assert_bool(_t.press_button("Agree" if agree else "Not now")).is_true()
	await _t.runner.simulate_frames(3)
	assert_str(_code()).is_equal(OLD)
	assert_int(_sent("settle_new_board").size()).is_equal(0 if agree else 1)
	await _says(3, "answer_new_board", {"id": _sent("ask_new_board")[0]["id"], "why": ""})
	assert_str(_code()).is_equal(GeneratedBoard.code(_other()) if agree else OLD)
	assert_int(_sent("settle_new_board").size()).is_equal(1)


## Two guests propose at the same time: one question stands, for the newer board.
func test_a_newer_proposal_takes_the_older_questions_place(host: bool, test_parameters := [[true], [false]]) -> void:
	if host:
		_host([2, 3])
	else:
		_guest()
	for number: int in [913825, 77]:
		var board := _other(number)
		if host:
			await _says(2 if number == 77 else 3, "propose_new_board", {"board": board})
		else:
			await _says(1, "ask_new_board", {"id": number, "board": board, "by": 3})
	var cards := _cards()
	assert_int(cards.size()).is_equal(1)
	assert_str((cards[0] as PromptCard).find_children("*", "Label", true, false).reduce(func(text: String, label: Label) -> String:
		return text + label.text, "")).contains(GeneratedBoard.code(_other(77)))


## A proposal is for the players who are at the table. Somebody goes, or comes: it ends at once, also on the host's screen, and
## nobody waits for a player who is gone.
func test_it_ends_when_somebody_leaves_or_joins(how: String, test_parameters := [["leaves"], ["joins"]]) -> void:
	_host([2, 3])
	await _says(2, "propose_new_board", {"board": _other()})
	assert_int(_cards().size()).is_equal(1)
	if how == "leaves":
		HostSeat.is_sent_away(_t.net, 3)
	else:
		_joins(4)
	await _t.runner.simulate_frames(3)
	assert_array(_cards()).override_failure_message("the question still stands").is_empty()
	assert_int(_sent("settle_new_board").size()).is_equal(1)
	await _says(3, "answer_new_board", {"id": _sent("ask_new_board")[0]["id"], "why": ""})
	assert_str(_code()).is_equal(OLD)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.ends_with("— the board stays")).size()).is_equal(1)


func _joins(peer: int) -> void:
	_t.net.connected_peers.append(peer)
	_t.net.validated_peers[peer] = true
	_t.net.peer_to_slot[peer] = peer
	_t.net.slot_to_peer[peer] = peer
	HostSeat.has_joined(_t.main, peer)


## A game against the computer: who sits in seat 4 only watches.
func _against_the_computer(seat: int) -> void:
	_t.main.solo_ai_slots = {seat: true}
	_t.main.solo_coop_table = true
	_t.net.seat_is_watcher = _t.real_net().seat_is_watcher


## Who watches is not asked, their No counts nowhere, and nobody waits for them: they come and leave while a proposal is open, and
## it stands. The board is laid for everybody with the last Yes of the players, at once when nobody else plays.
func test_who_watches_has_no_say(others: Array, computer: int, away: bool, test_parameters := [
		[[2], 3, true], [[], 2, true], [[], 2, false]]) -> void:
	_t.main.add_child(_t.net)   # the wait for a lost player is a timer of the tree
	_against_the_computer(computer)
	_host(others + [4])
	_t.net.slot_to_peer[4] = 4   # both ways, or a lost link is nobody's
	if away:
		HostSeat.is_sent_away(_t.net, 4)
	assert_bool(_t.main.new_board()).is_true()
	if not others.is_empty():
		var id: int = _sent("ask_new_board")[0]["id"]
		_joins(4)
		await _says(4, "answer_new_board", {"id": id, "why": "Cem did not agree"})
		await _says(4, "propose_new_board", {"board": _other(77)})
		HostSeat.is_sent_away(_t.net, 4)
		await _t.runner.simulate_frames(3)
		assert_array(_sent("settle_new_board")).override_failure_message("somebody who only watches ended it").is_empty()
		assert_int(_sent("ask_new_board").size()).override_failure_message("somebody who only watches put their board in its place").is_equal(1)
		assert_str(_code()).is_equal(OLD)
		await _says(2, "answer_new_board", {"id": id, "why": ""})
	assert_array(_sent("settle_new_board").map(func(w: Dictionary) -> String: return w["why"])).is_equal([""])
	assert_str(_code()).is_not_equal(OLD)


## At the table of who watches: no question and no answer, a word at the button, and the board with the host's word.
func test_the_board_comes_to_who_watches() -> void:
	_guest()
	_t.net.my_slot = 4
	_against_the_computer(2)
	await _says(1, "ask_new_board", {"id": 5, "board": _other(), "by": 1})
	assert_array(_cards()).override_failure_message("somebody who only watches is asked").is_empty()
	assert_array(_sent("answer_new_board")).is_empty()
	assert_bool(_t.main.new_board()).is_false()
	assert_bool(_t.toast_shows("you are watching")).override_failure_message("the button does not say why").is_true()
	assert_array(_sent("propose_new_board")).is_empty()
	await _says(1, "settle_new_board", {"why": "", "board": _other(), "by": 1})
	assert_str(_code()).is_equal(GeneratedBoard.code(_other()))


## Nobody is asked while a player is on the way back, and nobody lays a board alone while their own connection is.
func test_no_board_without_a_player_who_comes_back(own: bool, test_parameters := [[false], [true]]) -> void:
	_host([] if own else [2])
	_t.net.active = not own
	HostSeat.is_on_the_way_back(_t.main, own)
	_t.net.seats_away = {3: Time.get_ticks_msec()}
	assert_bool(_t.main.new_board()).is_equal(not own)
	assert_array(_sent("ask_new_board")).is_empty()
	assert_str(_code()).is_equal(OLD)


## A unit stands on the table: the player is not asked, and the table says why it lays no board.
func test_a_table_with_a_deployed_unit_is_not_asked(host: bool, test_parameters := [[true], [false]]) -> void:
	_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 18.0)
	if host:
		_host([2, 3])
		await _says(2, "propose_new_board", {"board": _other()})
	else:
		_guest()
		await _says(1, "ask_new_board", {"id": 5, "board": _other(), "by": 1})
	assert_array(_cards()).override_failure_message("the player is asked").is_empty()
	var no := _sent("settle_new_board" if host else "answer_new_board")
	assert_int(no.size()).is_equal(1)
	assert_str(str(no[0]["why"])).contains("before any unit is deployed")
	assert_str(_code()).is_equal(OLD)


## At a guest: the answer goes to the host and changes nothing here. The host's word does.
func test_a_guest_lays_the_board_on_the_hosts_word(agree: bool, test_parameters := [[true], [false]]) -> void:
	_guest()
	await _says(1, "ask_new_board", {"id": 5, "board": _other(), "by": 3})
	assert_bool(_t.press_button("Agree" if agree else "Not now")).is_true()
	await _t.runner.simulate_frames(3)
	assert_array(_sent("answer_new_board").map(func(a: Dictionary) -> Array: return [a["id"], str(a["why"]).is_empty()])).is_equal([[5, agree]])
	assert_str(_code()).override_failure_message("laid before the host's word").is_equal(OLD)
	await _says(3, "settle_new_board", {"why": "", "board": _other(), "by": 3})
	assert_str(_code()).override_failure_message("another guest gives no word").is_equal(OLD)
	await _says(1, "settle_new_board", {"why": "" if agree else "Bea did not agree", "board": _other(), "by": 3})
	assert_str(_code()).is_equal(GeneratedBoard.code(_other()) if agree else OLD)


## The host's table is still being built at a guest: the question waits for it, and no No goes out because no board lies there yet.
func test_the_question_waits_for_the_table() -> void:
	var build_ends := await _asked_while_it_builds()
	await build_ends.call()
	assert_int(_cards().size()).is_equal(1)
	assert_array(_sent("answer_new_board")).is_empty()


## The host is lost while the question still waits for this table: the proposal is over, and nobody is asked any more.
func test_a_waiting_question_goes_with_the_hosts_link() -> void:
	var build_ends := await _asked_while_it_builds()
	_t.main.internet_lobby.host_paused.emit()
	await build_ends.call()
	assert_array(_cards()).is_empty()
	assert_array(_sent("answer_new_board")).is_empty()


## The host's own link is lost while its board question stands: the question and the open vote go with it.
func test_the_hosts_own_lost_link_forgets_its_board_question() -> void:
	_host([2, 3])
	await _says(2, "propose_new_board", {"board": _other()})
	assert_int(_cards().size()).is_equal(1)
	var id: int = int(_sent("ask_new_board")[0]["id"])
	_t.main._on_relay_connection_lost()
	await _t.runner.simulate_frames(3)
	assert_array(_cards()).override_failure_message("the board question outlived the host's link").is_empty()
	assert_dict(_t.main._board_vote._open).override_failure_message("a late answer still counts").is_empty()
	await _says(2, "answer_new_board", {"id": id, "why": ""})
	await _says(3, "answer_new_board", {"id": id, "why": ""})
	assert_array(_sent("settle_new_board")).override_failure_message("an answer after the loss settled the board").is_empty()


## The host asks a guest whose table is still being built. Returns what ends the build.
func _asked_while_it_builds() -> Callable:
	_guest()
	var builds := [true]
	_t.net.table_rebuilding = func() -> bool: return builds[0]
	_t.net._on_raw_command(1, MPCommand.encode("ask_new_board", 1, {"id": 5, "board": _other(), "by": 3}, _t.net.table_number.wire()))
	await _t.runner.simulate_frames(3)
	assert_array(_cards()).override_failure_message("asked on a half-built table").is_empty()
	return func() -> void:
		builds[0] = false
		_t.net.hand_out_held()
		await _t.runner.simulate_frames(3)


## The host's word is a Yes, but this table cannot lay that board: its log does not say that a board was laid.
func test_a_board_that_is_refused_is_not_logged_as_laid() -> void:
	_guest()
	var strange := _other()
	strange["digest"] = "another build"
	strange.erase("layout")
	await _says(1, "settle_new_board", {"why": "", "board": strange, "by": 1})
	assert_str(_code()).override_failure_message("fixture: it was laid").is_not_equal(GeneratedBoard.code(strange))
	assert_int(_t.count("New board: ")).is_equal(0)


## A guest who presses New board sends it to the host and waits. The others' question closes with the host's word.
func test_a_guest_proposes_to_the_host_and_a_word_closes_the_question() -> void:
	_guest()
	assert_bool(_t.main.new_board()).is_true()
	assert_array(_t.net.wire.filter(func(c: Dictionary) -> bool: return c["t"] == "propose_new_board").map(
		func(c: Dictionary) -> int: return c["to"])).is_equal([1])
	await _says(1, "ask_new_board", {"id": 1, "board": _other(), "by": 2})
	assert_array(_cards()).override_failure_message("who proposes is asked").is_empty()
	await _says(1, "ask_new_board", {"id": 2, "board": _other(), "by": 3})
	assert_int(_cards().size()).is_equal(1)
	await _says(1, "settle_new_board", {"why": "A player has left", "board": _other(), "by": 3})
	assert_array(_cards()).override_failure_message("the question outlives the proposal").is_empty()
	assert_array(_sent("answer_new_board")).is_empty()
