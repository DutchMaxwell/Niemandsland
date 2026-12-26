extends GdUnitTestSuite
## A human chooses the immediate follow-up before the other seat gets its turn.

const SAVE := "user://table_coordinate.nml"

var t: SkirmishTable
var bearer: GameUnit
var friend: GameUnit
var other: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _setup(sys: String, seat: String) -> void:
	t = await SkirmishTable.boot(self, seat)
	if seat == "":
		t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		assert_object(t.main.solo_controller).is_null()
	SoloHarness.instant(t.main, false)
	bearer = t.unit(sys, 1, "Leader", 1, 1, -6, 0, {}, ["Coordinate"])
	friend = t.unit(sys, 1, "Scout", 1, 1, -2, 0, {}, ["Coordinate"])
	for u in [bearer, friend]:
		u.unit_properties["faction_folder"] = "human_empire" if sys.begins_with("ao") else "human_defense_force"
	other = t.unit(sys, 1, "Third", 1, 1, 1, 0)
	t.unit(sys, 2, "Enemy", 1, 1, 12, 0)


func _offer() -> bool:
	await t.prepare_pick(friend)
	await t.start(bearer)
	t.end(bearer)
	await t.runner.simulate_frames(3)
	if t.net != null:
		assert_bool(t.net.wire.any(func(f): return f.t == "activation_check")).is_false()
	assert_object(SoloHarness.targeting_unit(t.main)).is_same(bearer)
	assert_str(t.main.hotseat_turn_refusal(1)).is_empty()
	return SoloHarness.targeting_unit(t.main) == bearer


func test_handoff_keeps_turn_only_for_the_receiver(sys: String, test_parameters := [
		["gff"], ["aofs"]]) -> void:
	await _setup(sys, "")
	if not await _offer():
		return
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	assert_bool(friend.was_activated_via_coordinate()).is_true()
	assert_int(t.count("Coordinate: Leader hands off to Scout")).is_equal(1)
	assert_str(t.main.hotseat_turn_refusal(1)).is_empty()
	assert_bool(await t.start(other)).is_false()
	await t.start(friend)
	await t.end(friend)
	assert_int(t.count("Coordinate: Scout was itself activated")).is_equal(1)
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_str(t.main.hotseat_turn_refusal(2)).is_empty()


func test_withdrawn_bearer_cannot_offer_coordinate() -> void:
	await _setup("gff", "")
	bearer.unit_properties["special_rules"] = ["Coordinate", "Ambush Re-Deployment"]
	t.main.child_entered_tree.connect(func(node: Node) -> void:
		if node is PromptCard:
			node.call_deferred("resolve", true))
	await t.prepare_pick(friend)
	await t.start(bearer)
	await t.end(bearer)
	assert_bool(SoloController.unit_in_reserve(bearer)).is_true()
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_int(t.count("Coordinate: Leader may hand")).is_zero()
	assert_str(t.main.hotseat_turn_refusal(2)).is_empty()


func test_decline_hands_over_immediately() -> void:
	await _setup("aofs", "O")
	if not await _offer():
		return
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	await SoloHarness.targeting_input(t.main, esc)
	assert_int(t.count("Coordinate: Leader declines")).is_equal(1)
	assert_str(t.main.hotseat_turn_refusal(2)).is_empty()
	assert_bool(friend.was_activated_via_coordinate()).is_false()
	assert_bool(t.net.wire.any(func(f): return f.t == "rpc" and f.p.m == "sync_turn_state" and f.p.a == [2])).is_true()


func test_manual_does_not_offer_with_a_controller() -> void:
	await _setup("gff", "H")
	t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	await t.end(bearer)
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_int(t.count("Coordinate:")).is_zero()


func test_host_rechecks_guest_choice_before_allowing_the_extra_activation() -> void:
	await _setup("gff", "O")
	t.net.is_host = false
	if not await _offer():
		return
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	var requests := t.net.wire.filter(func(f): return f.t == "coordinate_activation" and f.to == 1)
	assert_int(requests.size()).is_equal(1)
	if requests.is_empty():
		return
	assert_bool(t.net.wire.any(func(f): return f.t == "activation_check")).is_true()
	var request: Dictionary = requests.front().p
	# Replay on a fresh host board, before the bearer has been marked spent.
	t.teardown()
	await _setup("gff", "O")
	t.net.peer_to_slot[2] = 2
	t.net.command_received.emit("coordinate_activation", request, 2)
	assert_bool(bearer.is_activated).is_false()
	t.net.peer_to_slot[2] = 1
	t.net.command_received.emit("coordinate_activation", request.merged({"receiver": bearer.unit_id}, true), 2)
	assert_bool(bearer.was_activated_via_coordinate()).is_false()
	t.net.command_received.emit("coordinate_activation", request, 2)
	assert_bool(bearer.is_activated).is_true()
	assert_bool(friend.was_activated_via_coordinate()).is_true()
	assert_str(t.main.hotseat_turn_refusal(1)).is_empty()
	t.net.sync_unit_activation(friend.unit_id, true, 1)
	assert_str(t.main.hotseat_turn_refusal(2)).is_empty()


func test_interrupt_coordinate(seat: String, picked: bool, undo: bool, test_parameters := [
		["H", false, false], ["H", true, false], ["H", false, true], ["H", true, true],
		["O", false, false], ["O", true, false], ["O", false, true], ["O", true, true]]) -> void:
	await _setup("gff", seat)
	if not await _offer():
		return
	if picked:
		assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
		assert_bool(friend.was_activated_via_coordinate()).is_true()
	if undo:
		t.main.radial_menu_controller.card_toggle_activation(bearer)
		assert_bool(bearer.is_activated).is_false()
	else:
		t.main.opr_army_manager.advance_round()
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_int(SoloHarness.coordinate_hold(t.main)).is_zero()
	assert_bool(friend.was_activated_via_coordinate()).is_false()
	assert_int(t.count("Coordinate: hand-off cancelled")).is_equal(1)
	assert_bool(await t.start(other)).is_true()


func _loaded(called: String) -> GameUnit:
	return t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == called)[0]


## Two people at one table, saved after player `seat` handed the turn to Scout. After the load Scout is still the only unit that may be
## started, whoever was on turn at the table before; then the other player follows. `fresh`: the game was started again in between.
func test_the_hand_off_survives_a_load(seat: int, fresh: bool, test_parameters := [[1, false], [1, true], [2, false], [2, true]]) -> void:
	await _setup("gff", "H")
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		if seat == 2:
			unit.unit_properties["player_id"] = 3 - int(unit.unit_properties["player_id"])
		for model: ModelInstance in unit.models:
			model.node.reparent(t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	bearer.is_activated = true
	friend.mark_activated_via_coordinate()
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	if fresh:
		t.teardown()
		t = await SkirmishTable.boot(self, "H")
	await SoloHarness.load_file(t.main, SAVE)
	await t.runner.simulate_frames(4)
	assert_bool(await t.start(_loaded("Third"))).override_failure_message("another unit of the side: %s" % [t.lines]).is_false()
	assert_bool(await t.start(_loaded("Enemy"))).override_failure_message("the other player: %s" % [t.lines]).is_false()
	assert_bool(await t.start(_loaded("Scout"))).override_failure_message("nobody may act: %s" % [t.lines]).is_true()
	await t.end(_loaded("Scout"))
	assert_bool(await t.start(_loaded("Enemy"))).override_failure_message("the other player's turn: %s" % [t.lines]).is_true()


## A real pick, saved and loaded. Taking back another unit's activation changes nothing; taking back the bearer's cancels the hand-off.
func test_the_bearers_undo_cancels_a_loaded_hand_off(fresh: bool, test_parameters := [[false], [true]]) -> void:
	await _setup("gff", "H")
	if not await _offer():
		return
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	other.is_activated = true
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	if fresh:
		t.teardown()
		t = await SkirmishTable.boot(self, "H")
	await SoloHarness.load_file(t.main, SAVE)
	await t.runner.simulate_frames(4)
	t.main.radial_menu_controller.card_toggle_activation(_loaded("Third"))
	assert_bool(_loaded("Third").is_activated).is_false()
	assert_int(SoloHarness.coordinate_hold(t.main)).override_failure_message("another unit's undo: %s" % [t.lines]).is_not_zero()
	assert_bool(await t.start(_loaded("Third"))).is_false()
	t.main.radial_menu_controller.card_toggle_activation(_loaded("Leader"))
	assert_int(SoloHarness.coordinate_hold(t.main)).override_failure_message("the bearer's undo: %s" % [t.lines]).is_zero()
	assert_bool(_loaded("Scout").was_activated_via_coordinate()).is_false()
	assert_int(t.count("Coordinate: hand-off cancelled")).is_equal(1)
	assert_bool(await t.start(_loaded("Third"))).is_true()


## A mark whose unit can no longer act: it holds nobody, gives nobody the turn and hides no real hand-off (`and_real`).
func test_a_mark_without_a_turn_does_nothing(why: String, and_real: bool, test_parameters := [["destroyed", false], ["in reserve", false], ["destroyed", true]]) -> void:
	await _setup("gff", "H")
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		unit.unit_properties["player_id"] = 3 - int(unit.unit_properties["player_id"])   # the marks are player 2's
		for model: ModelInstance in unit.models:
			model.node.reparent(t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	other.mark_activated_via_coordinate()
	if why == "destroyed":
		for model: ModelInstance in other.models:
			model.is_alive = false
	else:
		other.unit_properties["ambush_reserve"] = true
	if and_real:
		friend.mark_activated_via_coordinate()
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(t.main, SAVE)
	await t.runner.simulate_frames(4)
	assert_bool(await t.start(_loaded("Enemy"))).override_failure_message("player 1, on turn as after every load: %s" % [t.lines]).is_equal(not and_real)
	if and_real:
		assert_bool(await t.start(_loaded("Leader"))).override_failure_message("another unit of the side: %s" % [t.lines]).is_false()
		assert_bool(await t.start(_loaded("Scout"))).override_failure_message("the real hand-off: %s" % [t.lines]).is_true()


## The loaded hand-off ends with its round, like one of the running game.
func test_a_loaded_hand_off_ends_with_the_round() -> void:
	await _setup("gff", "H")
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	bearer.is_activated = true
	friend.mark_activated_via_coordinate()
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(t.main, SAVE)
	await t.runner.simulate_frames(4)
	assert_int(SoloHarness.coordinate_hold(t.main)).is_not_zero()
	t.main.opr_army_manager.advance_round()
	assert_int(SoloHarness.coordinate_hold(t.main)).is_zero()
	assert_int(t.count("Coordinate: hand-off cancelled")).is_equal(1)
	assert_bool(await t.start(_loaded("Third"))).override_failure_message("%s" % [t.lines]).is_true()


## In the books only Heroes carry Coordinate, and a Hero usually joins a unit: the Leader unit loses the rule and a
## joined Captain carries it instead.
func _join_carrier(sys: String) -> GameUnit:
	bearer.unit_properties["special_rules"] = []
	var hero := t.unit(sys, 1, "Captain", 1, 3, -6, 1, {}, ["Hero", "Coordinate"])
	hero.unit_properties["faction_folder"] = "human_empire" if sys.begins_with("ao") else "human_defense_force"
	bearer.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = bearer
	return hero


func test_a_joined_heros_coordinate_is_offered_at_end(sys: String, seat: String, test_parameters := [
		["gf", ""], ["aof", "H"], ["gf", "O"]]) -> void:
	await _setup(sys, seat)
	_join_carrier(sys)
	if not await _offer():
		return
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	assert_bool(friend.was_activated_via_coordinate()).is_true()
	assert_int(t.count("Coordinate: Leader hands off to Scout")).is_equal(1)
	await t.start(friend)
	await t.end(friend)
	assert_int(t.count("Coordinate: Scout was itself activated")).is_equal(1)


func test_a_guest_may_use_a_joined_heros_coordinate() -> void:
	await _setup("gf", "O")
	_join_carrier("gf")
	t.net.is_host = false
	if not await _offer():
		return
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	var requests := t.net.wire.filter(func(f): return f.t == "coordinate_activation" and f.to == 1)
	assert_int(requests.size()).is_equal(1)
	if requests.is_empty():
		return
	var request: Dictionary = requests.front().p
	t.teardown()
	await _setup("gf", "O")   # the host's own board, before the Leader has been marked spent
	_join_carrier("gf")
	t.net.peer_to_slot[2] = 1
	t.net.command_received.emit("coordinate_activation", request, 2)
	assert_bool(bearer.is_activated).is_true()
	assert_bool(friend.was_activated_via_coordinate()).is_true()


## A dead carrier is no carrier: the unit lives on and passes nothing on, and says nothing about the rule.
func test_a_dead_joined_carrier_passes_nothing_on() -> void:
	await _setup("gf", "")
	var hero := _join_carrier("gf")
	(hero.models[0] as ModelInstance).is_alive = false
	await t.prepare_pick(friend)
	await t.start(bearer)
	await t.end(bearer)
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_int(t.count("Coordinate:")).is_zero()
	assert_bool(friend.was_activated_via_coordinate()).is_false()


func test_a_shaken_unit_with_a_joined_carrier_passes_nothing_on() -> void:
	await _setup("gf", "")
	_join_carrier("gf")
	bearer.is_shaken = true
	await t.prepare_pick(friend)
	await t.start(bearer)
	await t.end(bearer)
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_int(t.count("Coordinate: Leader started its activation Shaken")).is_equal(1)
