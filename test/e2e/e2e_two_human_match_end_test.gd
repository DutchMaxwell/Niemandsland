extends GdUnitTestSuite
## Two humans: "After 4 rounds have been played, the game ends" (GF / AoF Advanced Rules 3.6.1, Ending the Game). The table
## that runs the round end shows the result; online the other table hears it, shows the same words and stops too. After it
## nobody opens a fifth round.
## Real: the main scene, the card's Activate, End and Activated chip, the round button with its question, the real receive
## doors; only the transport is the recording WireNet.

const PEER := 2

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A table in its last round with one unit of player 1 left to act. `seat`: "H" the hot-seat table, "O" an online room.
func _last_round(sys: String, seat: String) -> GameUnit:
	_t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_t.net.is_host = true
		_t.net.peer_to_slot[PEER] = 2
	var om: OPRArmyManager = _t.main.opr_army_manager
	om.current_round = 4
	_t.unit(sys, 2, "Foes", 1, 1, 12.0, 0.0).activate(4)
	return _t.unit(sys, 1, "Rifles", 1, 1, -12.0, 0.0)


func _end_the_match(sys: String, seat: String) -> void:
	var last := await _last_round(sys, seat)
	_t.main._apply_turn_token(1)
	assert_bool(await _t.start(last)).is_true()
	await _t.end(last)
	await _t.runner.simulate_frames(6)
	assert_int(_t.count("=== GAME OVER")).override_failure_message("%s" % [_t.lines]).is_equal(1)


func _phase_label() -> String:
	var bar: Node = _t.main.get_node("UI/HUD/TopBar")
	return (bar.items().state.get_node("Row/Text") as Label).text


func test_top_bar_tracks_the_last_activation(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	var last := await _last_round("gff", seat)
	SoloHarness.turn_to(_t.main, 1)
	_t.main.unit_dock.present_unit(last)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.press_button("Activate")).is_true()
	await _t.runner.simulate_frames(4)
	assert_str(_phase_label()).is_equal("PLAYING")
	assert_bool(_t.press_button("End activation")).is_true()
	await _t.runner.simulate_frames(6)
	assert_int(_t.count("=== GAME OVER")).is_equal(1)
	assert_str(_phase_label()).is_equal("GAME OVER")


func _summary() -> String:
	return "" if _panels().is_empty() else (_panels()[0].find_child("Summary", true, false) as Label).text


## The open result panels, known by their content: Godot renames a second layer of the same name.
func _panels() -> Array:
	return _t.main.get_children().filter(func(n: Node) -> bool:
		return n is CanvasLayer and n.layer == GameOverPanel.LAYER and n.find_child("Summary", true, false) != null)


## A player presses Next Round and answers its question. The seat panel is refreshed first (an army import does that):
## the button must not come back to life with it.
func _press_next_round() -> void:
	_t.main._refresh_solo_panel()
	if _t.main.next_round_btn.disabled:
		return
	_t.main.next_round_btn.pressed.emit()
	await _t.runner.simulate_frames(3)
	SoloHarness.action_confirm(_t.main).resolve(true)
	await _t.runner.simulate_frames(6)


func _ends() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "match_over")


## No fifth round: not by this table's button, not by the guest's request.
@warning_ignore("unused_parameter")
func test_no_round_opens_after_the_result(sys: String, seat: String, by: String, test_parameters := [
		["gff", "H", "button"], ["aofs", "H", "button"], ["gff", "O", "button"], ["aofs", "O", "button"],
		["gff", "O", "guest"], ["aofs", "O", "guest"]]) -> void:
	await _end_the_match(sys, seat)
	if by == "guest":
		_t.net.command_received.emit("request_next_round", {"round": 4}, PEER)
	await _t.runner.simulate_frames(6)
	if by == "button":
		await _press_next_round()
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("a round after the result").is_equal(4)
	assert_bool(_t.main.next_round_btn.disabled).is_true()
	assert_str(_t.main.next_round_btn.text).is_equal("Game over")


## The guest's table hears the end once and shows the host's words. A unit that has acted stays spent: no Activated chip,
## no Activate and no Next Round brings the match back.
@warning_ignore("unused_parameter")
func test_the_guest_reads_the_result_and_stops(sys: String, test_parameters := [["gff"], ["aofs"], ["gf"], ["aof"]]) -> void:
	await _end_the_match(sys, "O")
	var words := _summary()
	var ends := _ends()
	assert_str(words).contains("4 rounds played")
	assert_int(ends.size()).override_failure_message("the end goes over the wire once: %s" % [_t.net.wire]).is_equal(1)
	_t.teardown()
	var mine := await _last_round(sys, "O")   # the other table as it stood
	mine.activate(4)
	_t.net.is_host = false
	_t.main._apply_turn_token(1)
	assert_str(_summary()).is_empty()
	if not ends.is_empty():
		_t.net.command_received.emit("match_over", ends[0]["p"], 1)
	await _t.runner.simulate_frames(2)
	assert_str(_summary()).is_equal(words)
	assert_str(_phase_label()).is_equal("GAME OVER")
	assert_int(_t.count("=== GAME OVER")).override_failure_message("the host's log line already came over the wire").is_zero()
	await _t.main.radial_menu_controller.card_toggle_activation(mine)
	await _t.main.radial_menu_controller.card_start_activation(mine)
	await _t.runner.simulate_frames(4)
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("an activation after the result").is_false()
	assert_bool(mine.is_activated).is_true()
	await _press_next_round()
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_next_round")).is_empty()
	assert_bool(_t.main.next_round_btn.disabled).is_true()
	assert_str(_t.main.next_round_btn.text).is_equal("Game over")


## Before the result nothing changes: the round button waits for the last unit, and a guest cannot end the host's match.
func test_a_guest_cannot_end_the_match() -> void:
	await _last_round("gff", "O")
	_t.net.command_received.emit("match_over", {"text": "I win"}, PEER)
	await _t.runner.simulate_frames(2)
	assert_str(_summary()).is_empty()
	assert_str(_t.main.next_round_btn.text).is_not_equal("Game over")


## A guest who was away while the match ended gets the result with the host's table.
func test_a_guest_who_returns_after_the_end_reads_the_result() -> void:
	await _end_the_match("gff", "O")
	var words := _summary()
	_t.net.wire.clear()
	_t.main._sync_state_to_peer(PEER)
	var pushes: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")
	assert_int(pushes.size()).is_equal(1)
	_t.teardown()
	await _last_round("gff", "O")
	_t.net.is_host = false
	for time in 2:   # away twice, the first panel still open: one panel
		await _t.main._rpc_sync_game_state(pushes[0]["p"]["state"])
		await _t.runner.simulate_frames(2)
		assert_str(_summary()).is_equal(words)
		assert_int(_panels().size()).is_equal(1)
	assert_bool(_t.main._solo_game_finished).is_true()


## A cleared table is a new match, on the table that clears it and on the one that hears of it.
@warning_ignore("unused_parameter")
func test_a_cleared_table_plays_again(by_wire: bool, test_parameters := [[false], [true]]) -> void:
	await _end_the_match("gff", "O")
	if by_wire:
		_t.main.object_manager.clear_all_objects(false)   # what `clear_objects_networked` runs on the other table
	else:
		_t.main._do_clear_all()
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._solo_game_finished).is_false()


## The host loads an earlier round after the result: the guest's table plays on with it.
func test_an_earlier_table_from_the_host_plays_again() -> void:
	await _last_round("aofs", "O")
	_t.main._sync_state_to_peer(PEER)
	var push: Dictionary = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")[0]
	_t.teardown()
	await _last_round("aofs", "O")
	_t.net.is_host = false
	_t.net.command_received.emit("match_over", {"text": "4 rounds played"}, 1)
	await _t.runner.simulate_frames(2)
	assert_str(_summary()).is_equal("4 rounds played")
	await _t.main._rpc_sync_game_state(push["p"]["state"])
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main._solo_game_finished).is_false()
	assert_str(_t.main.next_round_btn.text).is_not_equal("Game over")


## A Manual table has no result of its own: its players open the next round by hand, also after a match that ended before.
@warning_ignore("unused_parameter")
func test_a_manual_table_stays_open(seat: String, ended_before: bool, test_parameters := [
		["H", false], ["O", false], ["H", true], ["O", true]]) -> void:
	if ended_before:
		await _end_the_match("gff", seat)
	else:
		await _last_round("gff", seat)
	if seat == "O":
		_t.net.wire.clear()
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	await _press_next_round()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(5)
	assert_str(_phase_label()).is_equal("PLAYING")
	if seat == "O":
		assert_array(_ends()).is_empty()
