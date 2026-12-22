extends GdUnitTestSuite
## A PLAYER gets Second Wind (Inquisitorial Agent / Martial Prowess) too. The second activation was offered to the
## computer's units only; a human carrier was never asked, so the round closed without it. At the point the round
## would close, each human seat with an open pool is asked on a prompt card: pick a carrier, or "Not this round".
## Real: scenes/main.tscn, the SoloController's Second Wind bookkeeping (the rules core's pool), the card's buttons,
## the battle log, the round end. Constructed: the units (an army import needs the network).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

const P1_LINE := Vector3(-0.30, 0.0, 0.20)
const P2_LINE := Vector3(0.30, 0.0, -0.20)

var _runner: GdUnitSceneRunner
var _main: Node
var _ring_titles := {}   # id -> label of the last ring `_ring` read
var _ring_drawn := {}    # id -> the text its wedge shows (lines joined)
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	CoreActivation.reset_all(_main)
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


## The online part is not in yet: an online room's ring offers nothing it could not carry out.
func test_an_online_rooms_ring_offers_no_second_wind_yet(timeout := 120000) -> void:
	_table([])
	var carrier := _carrier(1, "Missionary", P1_LINE)
	var real: Node = _main.network_manager
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn 1\n"
	assert_int(src.reload()).is_equal(OK)
	var net: Node = src.new()
	net.is_host = true
	net.army_manager = _main.opr_army_manager
	_main.network_manager = net
	var ring: Array = await _ring(carrier)
	_main.network_manager = real
	net.free()
	assert_array(ring).override_failure_message("an online room offers it: %s" % [ring]).not_contains(["solo_second_wind"])
