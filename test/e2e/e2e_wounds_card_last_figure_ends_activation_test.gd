extends GdUnitTestSuite
## E2E — a unit whose last figure falls by the wounds card during its own activation has nobody left who can end it.
## The table that takes the figure ends the activation once the card is closed; Plus while it is open gives the figure back.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _t: SkirmishTable
var _pending_key: RefCounted = null
var _spell_toasts := 0


func after_test() -> void:
	if _pending_key != null:
		CoreActivation._pending_results.erase(_pending_key)
		_pending_key = null
	if _t != null:
		_t.teardown()
	_t = null


func _card() -> WoundsDialog:
	return _t.main.radial_menu_controller.wounds_dialog


func test_closing_the_card_on_the_fallen_last_figure_ends_the_activation(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var gu := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 10.0, 0.0)
	assert_bool(await _t.start(gu)).override_failure_message("fixture: the activation did not start").is_true()
	_t.main.radial_menu_controller.card_open_wounds(gu)
	var card := _card()
	assert_bool(card.visible).override_failure_message("fixture: the wounds card is not open").is_true()
	card.kill_button.pressed.emit()
	assert_bool(gu.is_destroyed()).override_failure_message("fixture: the last figure still stands").is_true()
	assert_bool(gu.is_activated).override_failure_message("ended under the open card").is_false()
	card.close()
	var ended := false
	for i in 6:
		await _t.runner.simulate_frames(1)
		if gu.is_activated:
			ended = true
			break
	assert_bool(ended).override_failure_message("the fallen unit has nobody who can end it:\n%s" % "\n".join(_t.lines)).is_true()
	assert_bool(CoreActivation.session_open(gu.unit_id)).is_false()


func test_plus_in_the_open_card_gives_the_last_figure_back_and_keeps_the_activation() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var gu := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	assert_bool(await _t.start(gu)).is_true()
	_t.main.radial_menu_controller.card_open_wounds(gu)
	var card := _card()
	card.kill_button.pressed.emit()
	card.plus_button.pressed.emit()
	card.close()
	await _t.runner.simulate_frames(6)
	assert_bool(gu.is_destroyed()).override_failure_message("fixture: Plus did not give the figure back").is_false()
	assert_bool(gu.is_activated).override_failure_message("a living unit's activation was ended").is_false()
	assert_bool(CoreActivation.session_open(gu.unit_id)).is_true()


func test_a_dead_unit_with_no_open_activation_is_not_marked_activated() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var gu := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.main.radial_menu_controller.card_open_wounds(gu)
	_card().kill_button.pressed.emit()
	_card().close()
	await _t.runner.simulate_frames(6)
	assert_bool(gu.is_destroyed()).is_true()
	assert_bool(gu.is_activated).override_failure_message("a unit that had not started was marked spent").is_false()
	assert_bool(CoreActivation.session_open(gu.unit_id)).is_false()


func test_online_the_units_own_player_ends_it_and_a_foreign_table_does_not() -> void:
	_t = await SkirmishTable.boot(self, "O")
	var mine := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	var theirs := _t.unit("aof", 2, "Theirs", 1, 1, 10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 20.0, 0.0)
	assert_bool(await _t.start(mine)).override_failure_message("fixture: my activation did not start").is_true()
	CoreActivation._told_starts[2] = {"unit": theirs.unit_id, "nr": 1, "round": _t.main.opr_army_manager.current_round,
		"table": _t.net.table_number.wire()}
	for gu: GameUnit in [theirs, mine]:
		_t.main.radial_menu_controller.card_open_wounds(gu)
		_card().kill_button.pressed.emit()
		_card().close()
		await _t.runner.simulate_frames(6)
	assert_bool(theirs.is_activated).override_failure_message("the host ended the other player's unit").is_false()
	assert_bool(CoreActivation.told_start(2).is_empty()).override_failure_message("the host forgot the other player's open activation").is_false()
	assert_bool(mine.is_activated).override_failure_message("the owner's table did not end its own fallen unit").is_true()
	assert_bool(CoreActivation.session_open(mine.unit_id)).is_false()


func test_the_lost_connection_settlement_keeps_its_seat() -> void:
	_t = await SkirmishTable.boot(self, "O")
	var gu := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	assert_bool(await _t.start(gu)).is_true()
	CoreActivation.settling[1] = CoreActivation.THERE
	_t.main.radial_menu_controller.card_open_wounds(gu)
	_card().kill_button.pressed.emit()
	_card().close()
	await _t.runner.simulate_frames(6)
	assert_bool(gu.is_activated).override_failure_message("the wound card decided a seat that the cut settlement owns").is_false()
	assert_bool(CoreActivation.session_open(gu.unit_id)).is_true()
	CoreActivation.settling.erase(1)

func test_online_the_other_players_table_ends_my_fallen_unit_by_a_received_wound_edit() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	var mine := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 10.0, 0.0)
	assert_bool(await _t.start(mine)).override_failure_message("fixture: my activation did not start").is_true()
	# The other player's card kill and hand delete both arrive as this wound edit.
	_t.net._deliver(2, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [mine.unit_id, 0, 0, false]}})
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_destroyed()).override_failure_message("fixture: the received edit did not kill the figure").is_true()
	assert_bool(mine.is_activated).override_failure_message("the owner's table left its fallen unit's activation open").is_true()
	assert_bool(CoreActivation.session_open(mine.unit_id)).is_false()


func test_online_a_received_kill_waits_for_my_open_wounds_card() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	var mine := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 10.0, 0.0)
	assert_bool(await _t.start(mine)).is_true()
	_t.main.radial_menu_controller.card_open_wounds(mine)
	_t.net._deliver(2, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [mine.unit_id, 0, 0, false]}})
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_activated).override_failure_message("the received kill ended the activation under my open card").is_false()
	_card().close()
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_activated).override_failure_message("closing my card did not end the fallen unit's activation").is_true()


func test_online_a_received_kill_waits_for_a_pending_result() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	var mine := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 10.0, 0.0)
	assert_bool(await _t.start(mine)).is_true()
	_pending_key = RefCounted.new()
	CoreActivation._pending_results[_pending_key] = "shot"
	_t.net._deliver(2, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [mine.unit_id, 0, 0, false]}})
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_activated).override_failure_message("the received kill ended the activation while a result was pending").is_false()
	CoreActivation._pending_results.erase(_pending_key)
	_pending_key = null
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_activated).override_failure_message("the end was lost while the result was pending").is_true()

func _count_spell_toast(node: Node) -> void:
	if node is Label and (node as Label).text.contains("Finish the spell first."):
		_spell_toasts += 1


func _activation_log_lines(unit_name := "Mine") -> int:
	var count := 0
	for line in _t.lines:
		if str(line).contains(unit_name + " activated"):
			count += 1
	return count


func test_online_a_received_kill_while_casting_is_silent_and_waits() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	var mine := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 10.0, 0.0)
	assert_bool(await _t.start(mine)).is_true()
	assert_bool(CoreActivation._sessions.has(mine.unit_id)).override_failure_message("fixture: no open session").is_true()
	CoreActivation._sessions[mine.unit_id]["casting"] = {"token": 1}
	_spell_toasts = 0
	_t.main.get_node("UI").child_entered_tree.connect(_count_spell_toast)
	_t.net._deliver(2, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [mine.unit_id, 0, 0, false]}})
	await _t.runner.simulate_frames(6)
	assert_int(_spell_toasts).override_failure_message("the waiting end filled the screen with the spell toast").is_equal(0)
	assert_bool(mine.is_activated).override_failure_message("the received kill ended the activation while a spell was open").is_false()
	CoreActivation._sessions[mine.unit_id]["casting"] = {}
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_activated).override_failure_message("the end was lost after the spell closed").is_true()


func test_online_settling_waits_then_ends_the_still_open_unit_once() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	var mine := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 10.0, 0.0)
	assert_bool(await _t.start(mine)).is_true()
	CoreActivation.settling[1] = CoreActivation.THERE
	_t.net._deliver(2, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [mine.unit_id, 0, 0, false]}})
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_activated).override_failure_message("the end skipped the settlement wait").is_false()
	CoreActivation.settling.erase(1)
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_activated).override_failure_message("the still-open fallen unit was left without an end").is_true()
	assert_int(_activation_log_lines()).override_failure_message("the settlement end was logged more than once").is_equal(1)


func test_two_received_edits_end_the_fallen_unit_once() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	var mine := _t.unit("aof", 1, "Mine", 1, 1, 0.0, 0.0)
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 10.0, 0.0)
	assert_bool(await _t.start(mine)).is_true()
	for i in 2:
		_t.net._deliver(2, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [mine.unit_id, 0, 0, false]}})
	await _t.runner.simulate_frames(6)
	assert_bool(mine.is_activated).override_failure_message("two edits did not end the fallen unit").is_true()
	assert_int(_activation_log_lines()).override_failure_message("two edits ended the unit more than once").is_equal(1)

func test_online_a_received_kill_waits_for_the_open_card_of_a_joined_hero() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.human_slots = [2]
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.slot_to_peer = {1: 1, 2: 2}
	var squad := _t.unit("aof", 1, "Squad", 1, 1, 0.0, 0.0)
	var leader := _t.unit("aof", 1, "Leader", 1, 3, 0.0, 2.0, {}, ["Hero"])
	_t.unit("aof", 1, "Other", 1, 1, -10.0, 0.0)
	_t.unit("aof", 2, "Foe", 1, 1, 10.0, 0.0)
	EquipmentDistributor.attach_hero_to_unit(leader, squad)
	assert_bool(await _t.start(squad)).is_true()
	_t.net._deliver(2, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [squad.unit_id, 0, 0, false]}})
	await _t.runner.simulate_frames(4)
	assert_bool(squad.is_activated).override_failure_message("fixture: the host's fall already ended the activation").is_false()
	_t.main.radial_menu_controller.card_open_wounds(leader)
	_t.net._deliver(2, {"t": "rpc", "p": {"m": "sync_model_wounds", "a": [leader.unit_id, 0, 0, false]}})
	await _t.runner.simulate_frames(6)
	assert_bool(squad.is_activated).override_failure_message("the received kill ended the activation under the joined Hero's open card").is_false()
	_card().close()
	await _t.runner.simulate_frames(6)
	assert_bool(squad.is_activated).override_failure_message("closing the joined Hero's card did not end the fallen unit's activation").is_true()
	assert_int(_activation_log_lines("Squad")).override_failure_message("the joined Hero's end was logged more than once").is_equal(1)
