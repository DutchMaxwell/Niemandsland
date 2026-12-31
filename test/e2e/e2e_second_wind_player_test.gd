extends GdUnitTestSuite
## A PLAYER gets Second Wind (Inquisitorial Agent / Martial Prowess) too. The second activation was offered to the
## computer's units only; a human carrier was never asked, so the round closed without it. At the point the round
## would close, each human seat with an open pool is asked on a prompt card: pick a carrier, or "Not this round".
## Real: scenes/main.tscn, the SoloController's Second Wind bookkeeping (the rules core's pool), the card's buttons,
## the battle log, the round end. Constructed: the units (an army import needs the network).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const AutosaveRecorder := preload("res://test/support/autosave_recorder.gd")

const P1_LINE := Vector3(-0.30, 0.0, 0.20)
const P2_LINE := Vector3(0.30, 0.0, -0.20)

var _runner: GdUnitSceneRunner
var _main: Node
var _ring_titles := {}   # id -> label of the last ring `_ring` read
var _ring_drawn := {}    # id -> the text its wedge shows (lines joined)
var _root_before: Array
var _real_net: Node
var _net: Node

const GUEST_PEER := 42


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager


func after_test() -> void:
	CoreActivation.reset_all(_main)
	_main.network_manager = _real_net
	_net = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at, at + Vector3(0.03, 0.0, 0.0)])
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A carrier of "Inquisitorial Agent" (GF Human Inquisition), already activated this round.
func _carrier(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := _unit(pid, unit_name, at)
	u.unit_properties["special_rules"] = ["Inquisitorial Agent"]
	u.unit_properties["faction_folder"] = "human_inquisition"
	u.is_activated = true
	return u


func _table(ai_slots: Array[int]) -> void:
	SoloHarness.start(_main, ai_slots, 1)
	SoloHarness.no_autosave(_main)   # a round's end writes into the player's own save slots
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	if ai_slots.is_empty():
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC


func _card() -> PromptCard:
	for n in _main.find_children("*", "CanvasLayer", true, false):
		if n is PromptCard and not n.is_queued_for_deletion():
			return n
	return null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func _wait_for_card() -> PromptCard:
	for _i in 120:
		if _card() != null:
			return _card()
		await get_tree().process_frame
	return _card()


func _press_unit(card: PromptCard, unit_name: String) -> void:
	for b in card.find_children("*", "Button", true, false):
		if (b as Button).text.contains(unit_name):
			(b as Button).pressed.emit()
			return
	assert_bool(false).override_failure_message("the card offers no button for %s" % unit_name).is_true()


func test_against_the_computer_a_human_carrier_is_asked_and_may_activate_again(timeout := 120000) -> void:
	_table([2])
	var carrier := _carrier(1, "Missionary", P1_LINE)
	_unit(2, "Grenzer", P2_LINE).is_activated = true

	RoundHarness.after_activation(_main)   # not awaited: it waits on the card
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no Second Wind prompt for the human carrier:\n" + _log_text()).is_not_null()
	if card == null:
		return
	_press_unit(card, "Missionary")
	await _runner.simulate_frames(10)

	assert_bool(carrier.is_activated).override_failure_message("the carrier is still spent").is_false()
	assert_bool(bool(carrier.unit_properties.get("second_wind_used", false))).is_true()
	assert_int(_main.opr_army_manager.current_round).override_failure_message("the round closed").is_equal(1)
	assert_str(_log_text()).contains("Missionary activates a SECOND time this round")


func test_a_declined_second_wind_is_logged_and_the_round_goes_on(timeout := 120000) -> void:
	_table([2])
	var carrier := _carrier(1, "Missionary", P1_LINE)
	_unit(2, "Grenzer", P2_LINE).is_activated = true

	RoundHarness.after_activation(_main)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no Second Wind prompt:\n" + _log_text()).is_not_null()
	if card == null:
		return
	card.cancel_button.pressed.emit()
	await _runner.simulate_frames(30)

	assert_bool(bool(carrier.unit_properties.get("second_wind_used", false))).is_false()
	assert_str(_log_text()).contains("P1 keeps Second Wind")
	assert_int(_main.opr_army_manager.current_round).override_failure_message("the round did not go on").is_equal(2)


func test_two_players_at_one_table_are_asked_before_the_round_closes(timeout := 120000) -> void:
	_table([])
	var carrier := _carrier(1, "Missionary", P1_LINE)
	_unit(2, "Grenzer", P2_LINE).is_activated = true

	_main.hotseat_record_activation(1)   # P1 is on turn: the round's last activation
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no Second Wind prompt at the two-player table:\n" + _log_text()).is_not_null()
	if card == null:
		return
	_press_unit(card, "Missionary")
	await _runner.simulate_frames(10)

	assert_bool(carrier.is_activated).override_failure_message("the carrier is still spent").is_false()
	assert_int(_main.opr_army_manager.current_round).override_failure_message("the round closed").is_equal(1)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message("the turn did not go to the carrier's side").is_equal(1)


## The last End is made and Second Wind is still offered: an autosave that is due now is written once that is answered.
func test_an_autosave_waits_for_the_answer(timeout := 120000) -> void:
	_table([])
	var carrier := _carrier(1, "Missionary", P1_LINE)
	_unit(2, "Grenzer", P2_LINE).is_activated = true
	var saves := AutosaveRecorder.attach(_main, func() -> bool: return carrier.is_activated)
	_main.hotseat_record_activation(1)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("fixture: nobody is asked:\n" + _log_text()).is_not_null()
	if card == null:
		return
	saves.tick()
	await _runner.simulate_frames(5)
	assert_array(saves.written).override_failure_message("written under the open question").is_empty()
	_press_unit(card, "Missionary")
	await _runner.simulate_frames(10)
	assert_array(saves.written).override_failure_message("not once, or before the second activation was given").is_equal([false])


## The ids on the ring the player gets when they select `unit` and open it.
func _ring(unit: GameUnit) -> Array:
	var nodes: Array = unit.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	_main.radial_menu_controller.open_menu(Vector2(400, 300), nodes)
	await _runner.simulate_frames(2)
	var ids: Array = _main.radial_menu_controller.radial_menu._items.map(func(i) -> String: return i.id)
	_ring_titles = {}
	for i in _main.radial_menu_controller.radial_menu._items:
		_ring_titles[i.id] = i.label
	var menu: Node = _main.radial_menu_controller.radial_menu
	var drawn: Array = menu.call("_label_layout", menu.get("_font"))
	_ring_drawn = {}
	for k in ids.size():
		_ring_drawn[ids[k]] = str(drawn[k][0]).replace("\n", " ")
	_main.radial_menu_controller.radial_menu.close()
	return ids


## The book lets the unit activate again in place of another one, so a player may also start a spent carrier on their
## own turn: a "Second Wind" entry on its ring, a confirmation, then it is open (and no longer Fatigued).
func test_on_their_turn_a_player_starts_a_spent_carrier_again(timeout := 120000) -> void:
	_table([2])
	var carrier := _carrier(1, "Missionary", P1_LINE)
	carrier.is_fatigued = true
	_unit(2, "Grenzer", P2_LINE)
	var ring: Array = await _ring(carrier)
	assert_array(ring).override_failure_message("the spent carrier's ring offers no Second Wind: %s" % [ring]) \
		.contains(["solo_second_wind"])
	assert_str(_ring_titles.get("toggle_activate", "")).override_failure_message("two entries read alike: %s" % [_ring_titles]) \
		.is_equal("Undo activation")
	assert_str(_ring_drawn.get("toggle_activate", "")).override_failure_message("the wedge cuts the word: %s" % [_ring_drawn]) \
		.is_equal("Undo activation")
	if not _main.has_method("solo_begin_second_wind"):
		return

	_main.solo_begin_second_wind(carrier)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no confirmation:\n" + _log_text()).is_not_null()
	if card == null:
		return
	card.ok_button.pressed.emit()
	await _runner.simulate_frames(10)

	assert_bool(carrier.is_activated).is_false()
	assert_bool(carrier.is_fatigued).override_failure_message("still Fatigued").is_false()
	assert_str(_log_text()).contains("Missionary activates a SECOND time this round")


func test_off_turn_a_second_wind_is_refused(timeout := 120000) -> void:
	_table([])
	var carrier := _carrier(2, "Missionary", P2_LINE)   # P1 is on turn at a fresh two-player table
	_unit(1, "Grenzer", P1_LINE)
	if not _main.has_method("solo_begin_second_wind"):
		assert_bool(false).override_failure_message("the table has no Second Wind door").is_true()
		return
	_main.solo_begin_second_wind(carrier)
	await _runner.simulate_frames(10)
	assert_object(_card()).override_failure_message("asked off turn").is_null()
	assert_bool(carrier.is_activated).is_true()


## A manual table keeps its units: nothing is asked and nothing is offered there (the players do it by hand).
func test_a_manual_table_is_not_asked(timeout := 120000) -> void:
	_table([])
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var carrier := _carrier(1, "Missionary", P1_LINE)
	_unit(2, "Grenzer", P2_LINE).is_activated = true
	assert_array(await _ring(carrier)).not_contains(["solo_second_wind"])
	_main.hotseat_record_activation(1)
	await _runner.simulate_frames(20)
	assert_object(_card()).is_null()
	assert_bool(carrier.is_activated).is_true()


## Nobody has attacked yet at this table, so it has no SoloController: the question still comes.
func test_a_table_without_a_controller_is_asked_at_the_round_close(timeout := 120000) -> void:
	_table([])
	RoundHarness.clear_controller(_main)
	var carrier := _carrier(1, "Missionary", P1_LINE)
	_unit(2, "Grenzer", P2_LINE).is_activated = true
	_main.hotseat_record_activation(1)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no prompt without a controller:\n" + _log_text()).is_not_null()


## A card left open when its table goes away (a load, a new game) must not stop the next round from closing.
func test_an_unanswered_card_does_not_block_the_next_question(timeout := 120000) -> void:
	_table([])
	var carrier := _carrier(1, "Missionary", P1_LINE)
	_unit(2, "Grenzer", P2_LINE).is_activated = true
	_main.hotseat_record_activation(1)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).is_not_null()
	if card == null:
		return
	card.get_parent().remove_child(card)   # the table is torn down with the question unanswered
	card.free()
	assert_bool(carrier.is_activated).is_true()
	_main.hotseat_record_activation(1)
	assert_object(await _wait_for_card()).override_failure_message("no second question:\n" + _log_text()).is_not_null()


## The book's cap is a third of ONE army's carriers per round: one side's use takes nothing from the other side.
func _one_use_leaves_the_other_side_its_own(ai_slots: Array[int], first: int) -> void:
	_table(ai_slots)
	var carriers := {1: _carrier(1, "Missionary", P1_LINE), 2: _carrier(2, "Retinue", P2_LINE)}
	var sc: SoloController = SoloHarness.controller(_main)
	assert_str(sc.spend_second_wind(carriers[first])).is_not_empty()
	var other := 3 - first
	assert_array(sc.second_wind_eligible(other)).override_failure_message("P%d's use closed P%d's allowance" % [first, other]) \
		.contains([carriers[other]])
	if other in ai_slots:
		assert_object(sc.second_wind_candidate()).override_failure_message("the computer lost its own use") \
			.is_same(carriers[other])
	assert_str(sc.spend_second_wind(carriers[other])).is_not_empty()


func test_two_players_count_their_own_uses_p1_first() -> void:
	_one_use_leaves_the_other_side_its_own([], 1)


func test_two_players_count_their_own_uses_p2_first() -> void:
	_one_use_leaves_the_other_side_its_own([], 2)


func test_the_players_use_leaves_the_computer_its_own() -> void:
	_one_use_leaves_the_other_side_its_own([2], 1)


func test_the_computers_use_leaves_the_player_its_own() -> void:
	_one_use_leaves_the_other_side_its_own([2], 2)


func test_after_p1_used_it_p2_is_still_asked_at_the_round_close(timeout := 120000) -> void:
	_table([])
	var mine := _carrier(1, "Missionary", P1_LINE)
	_carrier(2, "Retinue", P2_LINE)
	_main.hotseat_record_activation(1)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no first question:\n" + _log_text()).is_not_null()
	if card == null:
		return
	_press_unit(card, "Missionary")
	await _runner.simulate_frames(10)
	mine.is_activated = true   # the second activation is over: the round would close again
	_main.hotseat_record_activation(1)
	card = await _wait_for_card()
	assert_object(card).override_failure_message("P2 is not asked any more:\n" + _log_text()).is_not_null()
	if card != null:
		assert_str(card.title).contains("P2")


## A save from before the key named the side holds the computer's count under the plain round.
func test_an_old_saves_plain_count_is_the_computers() -> void:
	_table([2])
	var mine := _carrier(1, "Missionary", P1_LINE)
	_carrier(2, "Retinue", P2_LINE)
	_main.opr_army_manager.rule_state["second_wind_round_uses"] = {"1": 1}
	assert_object(_main.solo_controller.second_wind_candidate()).is_null()
	assert_array(_main.solo_controller.second_wind_eligible(1)).contains([mine])


# === online (the host judges and books, the guest asks, answers and mirrors) ===

## An agreed Automatic room with a REAL NetworkManager and only the transport swapped out: the host on slot 1, the
## guest (peer 42) on slot 2; every command this machine sends is recorded.
func _session(host: bool) -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\nvar my_slot := 1\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn my_slot\n" \
		+ "func disconnect_game() -> void:\n\tpass\n" \
		+ "func _validate_rpc_ready(_context: String = \"\") -> bool:\n\treturn true\n" \
		+ "func _remote_call(_method: String, _args: Array, _target_peer: int = 0) -> void:\n\tpass\n" \
		+ "func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append({\"cmd\": type, \"p\": payload, \"to\": target_peer})\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	_table([])
	_net = auto_free(src.new())   # owned by the case: a bare instance outside the tree counts as an orphan (exit 101)
	_net.is_host = host
	_net.my_slot = 1 if host else 2
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_main.network_manager = _net
	_main.opr_army_manager.current_round = 2


func _sent(type: String) -> Array:
	return _net.sent.filter(func(c: Dictionary) -> bool: return c.cmd == type)


func _command(type: String, payload: Dictionary, from_peer: int) -> void:
	RoundHarness.network_command(_main, type, payload, from_peer)
	await _runner.simulate_frames(4)


func _used(unit: GameUnit) -> bool:
	return bool(unit.unit_properties.get("second_wind_used", false))


func test_online_the_host_asks_its_own_seat_first_then_the_guest(timeout := 120000) -> void:
	_session(true)
	_carrier(1, "Missionary", P1_LINE)
	var theirs := _carrier(2, "Retinue", P2_LINE)
	_main.hotseat_record_activation(1)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("the host's seat was not asked:\n" + _log_text()).is_not_null()
	if card == null:
		return
	assert_str(card.title).contains("P1")
	assert_array(_sent("second_wind_request")).is_empty()   # the same seat order as at one table
	card.cancel_button.pressed.emit()
	await _runner.simulate_frames(10)
	var asked := _sent("second_wind_request")
	assert_int(asked.size()).override_failure_message("the guest was not asked:\n" + _log_text()).is_equal(1)
	assert_int(asked[0].to).is_equal(GUEST_PEER)
	assert_array(asked[0].p.units).contains([theirs.unit_id])

	await _command("second_wind_done", {"round": 2, "unit_id": theirs.unit_id}, GUEST_PEER)
	await _runner.simulate_frames(20)
	assert_bool(theirs.is_activated).override_failure_message("the guest's carrier is still spent").is_false()
	assert_bool(_used(theirs)).is_true()
	assert_int(int(_sent("second_wind_spent")[0].p.uses["2:2"])).is_equal(1)
	assert_int(_main.opr_army_manager.current_round).is_equal(2)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(2)


func test_no_answer_ends_the_round_and_a_late_one_is_refused(timeout := 120000) -> void:
	_session(true)
	var theirs := _carrier(2, "Retinue", P2_LINE)
	_unit(1, "Grenzer", P1_LINE).is_activated = true
	RoundHarness.set_online_wait_bound(_main, 0.3)
	_main.hotseat_record_activation(1)
	for _i in 600:
		if _main.opr_army_manager.current_round == 3:
			break
		await get_tree().process_frame
	assert_int(_main.opr_army_manager.current_round).override_failure_message("the round hung:\n" + _log_text()).is_equal(3)
	assert_int(_sent("second_wind_close").size()).is_equal(1)
	await _command("second_wind_done", {"round": 2, "unit_id": theirs.unit_id}, GUEST_PEER)
	assert_bool(_used(theirs)).override_failure_message("a late answer was booked").is_false()
	assert_str(_log_text()).contains("answered Second Wind too late — refused")


func test_a_loaded_table_ends_the_hosts_wait_without_closing_the_round(timeout := 120000) -> void:
	_session(true)
	var theirs := _carrier(2, "Retinue", P2_LINE)
	_unit(1, "Grenzer", P1_LINE).is_activated = true
	_main.hotseat_record_activation(1)
	await _runner.simulate_frames(10)
	assert_int(_sent("second_wind_request").size()).override_failure_message("not asked:\n" + _log_text()).is_equal(1)
	_main.opr_army_manager.armies_cleared.emit()   # a load or a cleared table under the open question
	await _runner.simulate_frames(20)
	assert_int(_main.opr_army_manager.current_round).override_failure_message("the loaded round was closed").is_equal(2)
	await _command("second_wind_done", {"round": 2, "unit_id": theirs.unit_id}, GUEST_PEER)
	assert_bool(_used(theirs)).override_failure_message("booked on the loaded table").is_false()
	assert_str(_log_text()).contains("too late — refused")


func test_the_guest_answers_and_its_card_closes_when_the_table_moves_on(timeout := 120000) -> void:
	_session(false)
	var mine := _carrier(2, "Retinue", P2_LINE)
	var ask := {"slot": 2, "round": 2, "units": [mine.unit_id]}
	await _command("second_wind_request", ask, 1)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("the guest got no card").is_not_null()
	if card == null:
		return
	_press_unit(card, "Retinue")
	await _runner.simulate_frames(4)
	assert_str(str(_sent("second_wind_done")[0].p.unit_id)).is_equal(mine.unit_id)
	assert_bool(mine.is_activated).override_failure_message("the guest booked it itself").is_true()

	_net.sent.clear()
	var closers := {
		"timeout": func() -> void: RoundHarness.network_command(_main, "second_wind_close", {}, 1),
		"new round": func() -> void: RoundHarness.remote_round_advanced(_main),
		"cleared or loaded table": func() -> void: _main.opr_army_manager.armies_cleared.emit(),
		"lost server": func() -> void: RoundHarness.network_disconnected(_main),
		"host left": func() -> void: RoundHarness.peer_session_ended(_main, 1),
	}
	for what: String in closers:
		_main.network_manager = _net
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		await _command("second_wind_request", ask, 1)
		assert_object(_main.get_node_or_null("SecondWindCard")).override_failure_message("%s: no card to close" % what).is_not_null()
		closers[what].call()
		await _runner.simulate_frames(6)
		assert_object(_main.get_node_or_null("SecondWindCard")).override_failure_message("%s: the card stayed" % what).is_null()
	assert_array(_sent("second_wind_done")).is_empty()


func test_the_guests_ring_closes_on_a_new_round_and_its_own_turn_asks_the_host(timeout := 120000) -> void:
	_session(false)
	var mine := _carrier(2, "Retinue", P2_LINE)
	var theirs := _carrier(1, "Missionary", P1_LINE)
	assert_array(await _ring(theirs)).override_failure_message("the guest is offered the host's unit") \
		.not_contains(["solo_second_wind"])
	assert_array(await _ring(mine)).contains(["solo_second_wind"])
	_main.radial_menu_controller.open_menu(Vector2(400, 300), mine.models.map(func(m: ModelInstance) -> Node3D: return m.node))
	await _runner.simulate_frames(2)
	assert_bool(_main.radial_menu_controller.radial_menu.is_open()).is_true()
	RoundHarness.remote_round_advanced(_main)
	await _runner.simulate_frames(2)
	assert_bool(_main.radial_menu_controller.radial_menu.is_open()).override_failure_message("the ring stayed").is_false()

	RoundHarness.turn_token(_main, 1)
	_main.solo_begin_second_wind(mine)   # off turn: refused with a line, no card
	await _runner.simulate_frames(4)
	assert_object(_card()).is_null()
	assert_str(_log_text()).contains("It is P1's turn")
	RoundHarness.turn_token(_main, 2)
	_main.solo_begin_second_wind(mine)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no confirmation on the guest:\n" + _log_text()).is_not_null()
	if card == null:
		return
	card.ok_button.pressed.emit()
	await _runner.simulate_frames(4)
	assert_str(str(_sent("second_wind_ask")[0].p.unit_id)).is_equal(mine.unit_id)
	assert_bool(mine.is_activated).override_failure_message("the guest booked it itself").is_true()


func test_the_guest_books_once_and_the_host_refuses_a_request_off_turn(timeout := 120000) -> void:
	_session(false)
	var mine := _carrier(2, "Retinue", P2_LINE)
	mine.unit_properties["second_wind_used"] = true   # the state push arrived first
	var booked := {"unit_id": mine.unit_id, "uses": {"2:2": 1}}
	await _command("second_wind_spent", booked, 1)
	await _command("second_wind_spent", booked, 1)
	assert_bool(mine.is_activated).is_false()
	assert_int(int(_main.opr_army_manager.rule_state["second_wind_round_uses"]["2:2"])).is_equal(1)

	_net.is_host = true
	_net.my_slot = 1
	mine.is_activated = true
	mine.unit_properties.erase("second_wind_used")
	_main.opr_army_manager.rule_state.erase("second_wind_round_uses")
	_main.hotseat_record_activation(2)   # not P2's turn any more once P1 is on turn
	await _command("second_wind_ask", {"unit_id": mine.unit_id}, GUEST_PEER)
	assert_bool(_used(mine)).override_failure_message("booked off turn").is_false()


func test_online_the_hosts_question_replaces_the_guests_own_confirmation(timeout := 120000) -> void:
	_session(false)
	var mine := _carrier(2, "Retinue", P2_LINE)
	RoundHarness.turn_token(_main, 2)
	_main.solo_begin_second_wind(mine)
	var own: PromptCard = await _wait_for_card()
	assert_object(own).override_failure_message("the guest's ring did not ask:\n" + _log_text()).is_not_null()
	await _command("second_wind_request", {"slot": 2, "round": 2, "units": [mine.unit_id]}, 1)
	await _runner.simulate_frames(30)
	var card := _card()
	assert_object(card).override_failure_message("the host's question never showed:\n" + _log_text()).is_not_null()
	if card == null:
		return
	assert_str(card.title).contains("P2")
	_press_unit(card, "Retinue")
	await _runner.simulate_frames(6)   # the card answers on the next frame
	assert_array(_sent("second_wind_done")).has_size(1)
	assert_array(_sent("second_wind_ask")).override_failure_message("the closed confirmation still asked the host").is_empty()


func test_second_wind_reopens_start_even_after_a_reanimation_roll() -> void:
	_table([])
	var u := _carrier(1, "Agent", Vector3.ZERO)
	u.unit_properties["activation_started_round"] = 1
	u.unit_properties["reanimated_round"] = 1
	assert_str(SoloHarness.controller(_main).spend_second_wind(u)).is_not_empty()
	assert_bool(u.unit_properties.has("activation_started_round")).is_false()
	assert_bool(u.unit_properties.has("reanimated_round")).is_false()
	SoloHarness.instant(_main)
	u.unit_properties["special_rules"] = ["Reanimation"]
	u.unit_properties["faction_folder"] = "robot_legions"
	u.models[0].wounds_max = 3
	u.models[0].wounds_current = 2
	assert_bool(await _main.begin_activation(u)).is_true()


## The Hero of the empty unit "Henchmen", both spent this round. Only the Hero carries the rule. `standing` = the unit still lives.
func _hero_alone(pid: int, at: Vector3, standing := false) -> GameUnit:
	var host := _unit(pid, "Henchmen", at + Vector3(0.0, 0.0, 0.05))
	var hero := _carrier(pid, "Inquisitor", at)
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	host.is_activated = true
	hero.is_fatigued = true
	for m: ModelInstance in host.models:
		m.is_alive = standing
	return hero


## GF Human Inquisition v3.6.1, Inquisitorial Agent; GF Core Rules v3.6.1 p. 2, Hero: the Hero that is all that is left of its unit
## is the unit. Its player is asked by its name, and it starts again.
func test_a_hero_alone_is_asked_at_the_round_close(timeout := 120000) -> void:
	_table([2])
	var hero := _hero_alone(1, P1_LINE)
	var host := hero.get_attached_to() as GameUnit
	host.unit_properties["activation_started_round"] = 1
	_unit(2, "Grenzer", P2_LINE).is_activated = true
	RoundHarness.after_activation(_main)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no Second Wind prompt for the Hero alone:\n" + _log_text()).is_not_null()
	if card == null:
		return
	_press_unit(card, "Inquisitor")
	await _runner.simulate_frames(10)
	assert_bool(_used(hero)).is_true()
	assert_bool(hero.is_activated or hero.is_fatigued).is_false()
	assert_str(_log_text()).contains("Inquisitor activates a SECOND time this round")
	assert_int(_main.opr_army_manager.current_round).is_equal(1)
	assert_bool(host.is_activated or host.unit_properties.has("activation_started_round")).is_false()


## On its player's own turn the ring offers it too. While its unit lives, the unit without the rule decides: no entry.
@warning_ignore("unused_parameter")
func test_the_ring_of_a_hero_alone_offers_it(standing: bool, test_parameters := [[false], [true]]) -> void:
	_table([2])
	var hero := _hero_alone(1, P1_LINE, standing)
	_unit(2, "Grenzer", P2_LINE)
	assert_bool("solo_second_wind" in await _ring(hero)).is_equal(not standing)
	if standing:
		return
	_main.solo_begin_second_wind(hero)
	var card: PromptCard = await _wait_for_card()
	assert_object(card).override_failure_message("no confirmation:\n" + _log_text()).is_not_null()
	if card == null:
		return
	card.ok_button.pressed.emit()
	await _runner.simulate_frames(10)
	assert_bool(_used(hero) and not hero.is_activated).override_failure_message(_log_text()).is_true()


## Once per game is per unit: used before the unit's last model fell, it is gone for its Hero.
func test_a_hero_alone_does_not_use_it_after_its_unit() -> void:
	_table([2])
	var hero := _hero_alone(1, P1_LINE)
	hero.get_attached_to().unit_properties["second_wind_used"] = true
	assert_array(SoloHarness.controller(_main).second_wind_eligible(1)).is_empty()
	hero.get_attached_to().unit_properties.erase("second_wind_used")
	assert_array(SoloHarness.controller(_main).second_wind_eligible(1)).is_equal([hero])


## The computer's Hero alone takes it at the round's close and plays its second activation.
func test_the_computers_hero_alone_activates_again(timeout := 120000) -> void:
	_table([2])
	SoloHarness.fast(_main)
	var hero := _hero_alone(2, P2_LINE)
	_unit(1, "Grenzer", P1_LINE).is_activated = true
	await RoundHarness.after_activation(_main)
	assert_bool(_used(hero)).override_failure_message(_log_text()).is_true()
	assert_str(_log_text()).contains("Inquisitor activates a SECOND time this round")
	assert_object(SoloHarness.controller(_main).last_report.get("unit")).is_same(hero)


## Online the guest asks for its Hero alone, the host books it, and the guest's table opens the Hero and its empty unit.
func test_online_the_guests_hero_alone_is_booked_on_both_tables(timeout := 120000) -> void:
	_session(true)
	SoloHarness.controller(_main)
	var hero := _hero_alone(2, P2_LINE)
	_unit(1, "Grenzer", P1_LINE)
	_unit(2, "Second", P2_LINE + Vector3(0.0, 0.0, -0.2))   # P2 is on turn because it has a unit left
	_main.hotseat_record_activation(1)
	await _command("second_wind_ask", {"unit_id": hero.unit_id}, GUEST_PEER)
	assert_bool(_used(hero) and not hero.is_activated).override_failure_message(_log_text()).is_true()
	var booked: Array = _sent("second_wind_spent")
	assert_array(booked).has_size(1)
	if booked.is_empty():
		return
	_net.is_host = false
	_net.my_slot = 2
	_main.opr_army_manager.rule_state.erase("second_wind_round_uses")
	for u: GameUnit in [hero, hero.get_attached_to()]:
		u.is_activated = true
	await _command("second_wind_spent", booked[0].p, 1)
	assert_bool(hero.is_activated or (hero.get_attached_to() as GameUnit).is_activated).is_false()


## How many status tokens of this kind lie on the table.
func _tokens(marker: String) -> int:
	return _main.find_children(marker, "", true, false).size()


## The unit is open and rested again, so its Activated and Fatigued tokens leave the table: of a whole unit, of a Hero alone, and on
## the guest's table when the host booked it.
@warning_ignore("unused_parameter")
func test_no_status_token_stays_after_second_wind(alone: bool, guest: bool, test_parameters := [
		[false, false], [true, false], [false, true], [true, true]]) -> void:
	if guest:
		_session(false)
	else:
		_table([2])
	var pid := 2 if guest else 1
	var unit := _hero_alone(pid, P1_LINE) if alone else _carrier(pid, "Missionary", P1_LINE)
	unit.is_fatigued = true
	_unit(3 - pid, "Grenzer", P2_LINE)
	await _runner.simulate_frames(10)   # the units stand with their outlines, as in a game
	_main.radial_menu_controller.initialize_status_markers_for_unit(unit)
	assert_array([_tokens("ActivatedMarker"), _tokens("FatiguedMarker")]).override_failure_message("fixture: no tokens").is_equal([1, 1])
	if guest:
		await _command("second_wind_spent", {"unit_id": unit.unit_id, "uses": {"2:2": 1}}, 1)
	else:
		_main.solo_begin_second_wind(unit)
		var card: PromptCard = await _wait_for_card()
		assert_object(card).override_failure_message("no confirmation:\n" + _log_text()).is_not_null()
		if card == null:
			return
		card.ok_button.pressed.emit()
		await _runner.simulate_frames(10)
	assert_bool(unit.is_activated or unit.is_fatigued).is_false()
	assert_array([_tokens("ActivatedMarker"), _tokens("FatiguedMarker")]).is_equal([0, 0])


## The computer's unit too: its Hero is rested as well when it starts again, and no token of the first activation stays. Read at the
## line that names the rule: the round's end behind the second activation would hide it.
func test_the_computers_unit_rests_with_its_hero(timeout := 120000) -> void:
	_table([2])
	SoloHarness.fast(_main)
	var unit := _carrier(2, "Retinue", P2_LINE)
	var hero := _carrier(2, "Inquisitor", P2_LINE + Vector3(0.0, 0.0, 0.05))   # every model needs the rule
	EquipmentDistributor.attach_hero_to_unit(hero, unit)
	unit.is_fatigued = true
	hero.is_fatigued = true
	_unit(1, "Grenzer", P1_LINE).is_activated = true
	await _runner.simulate_frames(10)   # the units stand with their outlines, as in a game
	_main.radial_menu_controller.initialize_status_markers_for_unit(unit)
	var seen: Array = []
	_main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:
		if "Retinue activates a SECOND time this round" in entry.text:
			seen.append([unit.is_activated, unit.is_fatigued, hero.is_activated, hero.is_fatigued, _tokens("FatiguedMarker")]))
	await RoundHarness.after_activation(_main)
	assert_array(seen).override_failure_message("unit activated/fatigued, Hero activated/fatigued, tokens: %s\n%s" % [seen, _log_text()]) \
		.is_equal([[false, false, false, false, 0]])


## A new activation starts clean on the unit and on its Hero: the shot, the start, the Reanimation, the rolled inches, the landing and the
## Mark of the first one are forgotten. That they moved stays, for the rules that ask for it (Shrouded, Entrenched) speak of the round.
@warning_ignore("unused_parameter")
func test_nothing_of_the_first_activation_stays_on_the_hero(who: String, test_parameters := [["player"], ["computer"], ["guest"]]) -> void:
	if who == "guest":
		_session(false)
	else:
		_table([2])
	SoloHarness.fast(_main)
	var pid := 1 if who == "player" else 2
	var round_no: int = _main.opr_army_manager.current_round
	var unit := _carrier(pid, "Retinue", P1_LINE)
	var hero := _carrier(pid, "Inquisitor", P1_LINE + Vector3(0.0, 0.0, 0.05))
	EquipmentDistributor.attach_hero_to_unit(hero, unit)
	_unit(3 - pid, "Grenzer", P2_LINE).is_activated = who == "computer"
	var gone := ["shot_round", "activation_started_round", "reanimated_round", "bounding_roll", "start_landing"]
	if who != "guest":
		gone.append("vs_mark_round")   # the host sends this one by itself
	var shapes := {"bounding_roll": {"round": round_no, "in": 2.0, "rule": "Bounding"}, "start_landing": {"round": round_no, "from": [0.0, 0.0], "to": [0.1, 0.0]}}
	for u: GameUnit in [unit, hero]:
		for mark: String in gone:
			u.unit_properties[mark] = shapes.get(mark, round_no)
		for mark in ["moved_round", "act_moved_round"]:
			u.unit_properties[mark] = round_no
	var seen: Array = []
	var read := func() -> void:
		seen.append([unit, hero].map(func(u: GameUnit) -> Array: return [gone.filter(func(m: String) -> bool: return u.unit_properties.has(m)),
			u.unit_properties.get("moved_round"), u.unit_properties.get("act_moved_round")]))
	_main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:
		if "Retinue activates a SECOND time this round" in entry.text:
			read.call())
	match who:
		"guest":
			await _command("second_wind_spent", {"unit_id": unit.unit_id, "uses": {"%d:2" % round_no: 1}}, 1)
			read.call()
		"computer":
			await RoundHarness.after_activation(_main)
		"player":
			_main.solo_begin_second_wind(unit)
			var card: PromptCard = await _wait_for_card()
			assert_object(card).override_failure_message("no confirmation:\n" + _log_text()).is_not_null()
			if card == null:
				return
			card.ok_button.pressed.emit()
			await _runner.simulate_frames(10)
	assert_array(seen).override_failure_message("left on unit and Hero: %s\n%s" % [seen, _log_text()]) \
		.is_equal([[[[], round_no, round_no], [[], round_no, round_no]]])
