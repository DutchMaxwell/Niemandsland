extends GdUnitTestSuite
## A human chooses the immediate follow-up before the other seat gets its turn.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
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


## A file of two people at one table, saved while player `seat` still chooses who acts next. With `gone` nobody is left to choose from.
func _file_with_an_open_choice(seat: int, gone := false) -> void:
	await _setup("gff", "H")
	if seat == 2:
		for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
			unit.unit_properties["player_id"] = 3 - int(unit.unit_properties["player_id"])
		RoundHarness.apply_turn_token(t.main, 2)
	await t.prepare_pick(friend)
	assert_bool(await t.start(bearer)).is_true()
	t.end(bearer)
	await t.runner.simulate_frames(3)
	assert_object(SoloHarness.targeting_unit(t.main)).override_failure_message("fixture: no offer: %s" % [t.lines]).is_same(bearer)
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		if gone and unit in [friend, other]:
			unit.is_activated = unit == friend
			if unit == other:   # it may still act, but stands too far off to be chosen
				other.models[0].node.position.x += 0.6
		for model: ModelInstance in unit.models:
			model.node.reparent(t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)


## Two people at one table: after the load the choice is open again and nobody else may begin; after the no it is the other player's turn.
## With `gone` it is the other player's turn at once.
func test_the_open_choice_survives_a_load(seat: int, fresh: bool, gone: bool, test_parameters := [
		[1, false, false], [1, true, false], [2, false, false], [2, true, false], [1, true, true]]) -> void:
	await _file_with_an_open_choice(seat, gone)
	if fresh:
		t.teardown()
		t = await SkirmishTable.boot(self, "H")
	SoloHarness.instant(t.main, false)
	var said := t.lines.size()
	await SoloHarness.load_file(t.main, SAVE)
	await t.runner.simulate_frames(4)
	var text := "\n".join(t.lines.slice(said))
	if not gone:
		assert_object(SoloHarness.targeting_unit(t.main)).override_failure_message("the choice is gone:\n" + text).is_same(_loaded("Leader"))
		assert_bool(await t.start(_loaded("Third"))).override_failure_message("another unit of the side:\n" + text).is_false()
		assert_bool(await t.start(_loaded("Enemy"))).override_failure_message("the other player:\n" + text).is_false()
		if SoloHarness.targeting_unit(t.main) == null:
			return
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		await SoloHarness.targeting_input(t.main, esc)
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_bool(await t.start(_loaded("Third"))).override_failure_message("the side acts twice:\n" + text).is_false()
	assert_bool(await t.start(_loaded("Enemy"))).override_failure_message("the other player's turn:\n" + text).is_true()


## The host loads such a file into an online room. Under rules agreed before, it chooses again for its own unit. Nobody chooses for the guest's
## unit, nor in a room whose rules are agreed only later, with a guest who comes after the load. The log says so, and the other player is next.
func test_the_open_choice_is_loaded_into_a_room(seat: int, agreed: bool, test_parameters := [[1, true], [2, true], [1, false], [2, false]]) -> void:
	await _file_with_an_open_choice(seat)
	t.teardown()
	t = await SkirmishTable.boot(self, "O")
	t.seat_guest(20.0)
	if agreed:
		t.seed_room([1, 2], RulesAutomation.Level.AUTOMATIC)
	else:
		t.seed_room([], RulesAutomation.Level.MANUAL)
		t.guest_leaves()
	SoloHarness.instant(t.main, false)
	await SoloHarness.load_file(t.main, SAVE)
	await t.runner.simulate_frames(4)
	var asks := agreed and seat == 1
	assert_object(SoloHarness.targeting_unit(t.main)).override_failure_message("who chooses at the host's table:\n" + "\n".join(t.lines)) \
		.is_same(_loaded("Leader") if asks else null)
	assert_int(t.count("Coordinate: Leader: who acts next was still open in the save")).override_failure_message("\n".join(t.lines)).is_equal(0 if asks else 1)
	if asks:
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		await SoloHarness.targeting_input(t.main, esc)
	if not agreed:
		t.seat_guest(20.0)
		t.net.validated_peers[2] = true
		if not t.net.peer_version_validated.is_connected(Callable(t.main, "_on_peer_version_validated")):
			t.net.peer_version_validated.connect(Callable(t.main, "_on_peer_version_validated"))
		t.net.peer_version_validated.emit(2)
		await t.runner.simulate_frames(4)
		var cards := t.main.get_children().filter(func(n: Node) -> bool: return n is PromptCard and (n as PromptCard).title == "Play with rules automation?")
		assert_int(cards.size()).override_failure_message("fixture: the host is not asked").is_equal(1)
		(cards[0] as PromptCard).ok_button.pressed.emit()
		await t.runner.simulate_frames(2)
		t.net.command_received.emit("rules_wish", {"on": true}, 2)
	assert_int(t.main.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.AUTOMATIC)
	assert_str(t.main.hotseat_turn_refusal(3 - seat)).override_failure_message("the other player is next:\n" + "\n".join(t.lines)).is_empty()
	assert_str(t.main.hotseat_turn_refusal(seat)).override_failure_message("the side acts twice:\n" + "\n".join(t.lines)).is_not_empty()
	var told := t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_turn_state")
	assert_bool(not told.is_empty() and told.back().p.a == [3 - seat]).override_failure_message("the guest hears: %s" % [told]).is_true()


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


## The host's word reaches this guest.
func _answer(request: Dictionary, yes: bool) -> void:
	t.net.command_received.emit("coordinate_answer", request.merged({"yes": yes}, true), 1)
	await t.runner.simulate_frames(3)


func _asks() -> Array:
	return t.net.wire.filter(func(f): return f.t == "coordinate_activation" and f.to == 1)


## The guest has clicked Scout and waits. Another click and Esc ask nothing and end nothing.
func _asked_for_scout() -> Dictionary:
	await _setup("gff", "O")
	t.net.is_host = false
	if not await _offer():
		return {}
	t.net.host_grants = false   # the host's word comes from the case
	await t.prepare_pick(other)
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	assert_bool(await SoloHarness.click_target(t.main, other)).is_true()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	await SoloHarness.targeting_input(t.main, esc)
	await t.runner.simulate_frames(3)
	assert_int(_asks().size()).override_failure_message("a pick is asked once").is_equal(1)
	assert_object(SoloHarness.targeting_unit(t.main)).is_same(bearer)
	assert_int(SoloHarness.coordinate_hold(t.main)).is_zero()
	assert_bool(friend.was_activated_via_coordinate()).override_failure_message("marked before the host's word").is_false()
	assert_int(t.count("Coordinate: Leader hands off")).is_zero()
	assert_int(t.count("Coordinate: Leader declines")).is_zero()
	return _asks()[0].p if not _asks().is_empty() else {}


func _ends_told() -> int:
	return t.net.wire.filter(func(f): return f.t == "rpc" and f.p.m == "sync_unit_activation").size()


## The host says no: the rings stand again, around whoever can still be chosen, and the next click asks again.
func test_a_guest_chooses_again_after_a_no() -> void:
	var request := await _asked_for_scout()
	if request.is_empty():
		return
	friend.activate(1)   # what the host has seen first
	await _answer(request, false)
	assert_object(SoloHarness.targeting_unit(t.main)).is_same(bearer)
	assert_int(_ends_told()).override_failure_message("the End was told before the choice").is_zero()
	await SoloHarness.click_target(t.main, friend)
	assert_int(_asks().size()).override_failure_message("a spent unit can be chosen").is_equal(1)
	assert_bool(await SoloHarness.click_target(t.main, other)).is_true()
	assert_int(_asks().size()).is_equal(2)
	if _asks().size() < 2:
		return
	await _answer(_asks()[1].p, true)
	assert_int(SoloHarness.coordinate_hold(t.main)).is_equal(other.get_instance_id())
	assert_int(t.count("Coordinate: Leader hands off to Third")).is_equal(1)


## The host has said yes, but the chosen unit is another one here meanwhile (its table was built anew), or it is gone. The host has
## ended the activation already: the pick counts all the same, or the activation ends here too. Nothing waits any more.
func test_a_yes_counts_for_what_stands_here_now(what: String, test_parameters := [["another"], ["gone"]]) -> void:
	var request := await _asked_for_scout()
	if request.is_empty():
		return
	var units: Dictionary = t.main.opr_army_manager.game_units
	units.erase(friend.unit_id)
	var fresh: GameUnit = null
	if what == "another":
		fresh = t.unit("gff", 1, "Scout", 1, 1, -2, 0, {}, ["Coordinate"])
		units.erase(fresh.unit_id)
		fresh.unit_id = friend.unit_id
		units[fresh.unit_id] = fresh
	await _answer(request, true)
	assert_object(SoloHarness.targeting_unit(t.main)).override_failure_message("the choice still waits").is_null()
	assert_int(SoloHarness.coordinate_hold(t.main)).is_equal(fresh.get_instance_id() if fresh != null else 0)
	assert_int(t.count("Coordinate: Leader hands off to Scout")).is_equal(1 if fresh != null else 0)
	assert_int(_ends_told()).override_failure_message("the End of the unit that hands over to nobody").is_equal(0 if fresh != null else 1)


## The player wants the activation back while the host looks at the pick. The host's yes and its word on the End are under way
## already, so it waits like a click and Esc do. Both tables hold the same: Leader has ended, and Scout is next.
func test_the_bearer_cannot_be_taken_back_under_the_ask() -> void:
	var request := await _asked_for_scout()
	if request.is_empty():
		return
	t.main.radial_menu_controller.card_toggle_activation(bearer)
	await t.runner.simulate_frames(3)
	var told := t.net.wire.filter(func(f): return f.t == "rpc" and f.p.m == "sync_unit_activation")
	await _answer(request, true)
	t.net.sync_unit_activation(bearer.unit_id, true, 1)
	await t.runner.simulate_frames(3)
	var here := _who_is_next()
	t.teardown()
	await _setup("gff", "O")   # the host, which hears the ask and then whatever else the guest has told
	t.net.peer_to_slot[2] = 1
	t.net.command_received.emit("coordinate_activation", request, 2)
	for f: Dictionary in told:
		t.net.callv("sync_unit_activation", f.p.a)
	await t.runner.simulate_frames(3)
	assert_array(here).override_failure_message("[Leader spent, Scout reserved]: guest %s, host %s" % [here, _who_is_next()]).is_equal(_who_is_next())
	assert_array(here).is_equal([true, true])


func _who_is_next() -> Array:
	return [bearer.is_activated, SoloHarness.coordinate_hold(t.main) == friend.get_instance_id() and friend.was_activated_via_coordinate()]


## Every ask has its number: the word on an earlier one says nothing about the one that is open now.
func test_only_the_answer_to_this_ask_counts() -> void:
	var request := await _asked_for_scout()
	if request.is_empty():
		return
	await _answer(request, false)
	assert_bool(await SoloHarness.click_target(t.main, other)).is_true()
	assert_int(_asks().size()).is_equal(2)
	if _asks().size() < 2:
		return
	await _answer(request, true)
	assert_int(SoloHarness.coordinate_hold(t.main)).override_failure_message("the answer to the earlier ask was taken").is_zero()
	assert_bool(friend.was_activated_via_coordinate()).is_false()
	await _answer(_asks()[1].p, true)
	assert_int(SoloHarness.coordinate_hold(t.main)).is_equal(other.get_instance_id())


## A choice that cannot be sent waits for nobody: the player reads it and clicks again.
func test_a_choice_that_does_not_leave_is_free_again() -> void:
	await _setup("gff", "O")
	t.net.is_host = false
	if not await _offer():
		return
	t.net.host_grants = false
	t.net.sends = false
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	assert_bool(t.toast_shows(ActionReservation.UNREACHED)).override_failure_message("the player reads nothing").is_true()
	assert_int(_asks().size()).is_equal(1)
	t.net.sends = true
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	assert_int(_asks().size()).override_failure_message("it waits for an answer that cannot come").is_equal(2)
	await _answer(_asks().back().p, true)
	assert_int(SoloHarness.coordinate_hold(t.main)).is_equal(friend.get_instance_id())


## After a no there is nobody left: the activation ends like any other.
func test_a_no_with_nobody_left_ends_the_activation() -> void:
	var request := await _asked_for_scout()
	if request.is_empty():
		return
	friend.activate(1)
	other.activate(1)
	await _answer(request, false)
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_int(_ends_told()).is_equal(1)


## The host answers whatever it is asked, and a no changes nothing at its table.
func test_the_host_answers_every_pick(why: String, test_parameters := [["fine"], ["shaken"], ["spent"], ["old round"]]) -> void:
	await _setup("gff", "O")
	t.net.peer_to_slot[2] = 1
	match why:
		"shaken": bearer.is_shaken = true
		"spent": friend.activate(1)
	var request := {"unit": bearer.unit_id, "receiver": friend.unit_id, "round": 0 if why == "old round" else 1}
	t.net.command_received.emit("coordinate_activation", request, 2)
	await t.runner.simulate_frames(3)
	var said := t.net.wire.filter(func(f): return f.t == "coordinate_answer" and f.to == 2)
	assert_array(said.map(func(f): return f.p.yes)).is_equal([why == "fine"])
	assert_bool(bearer.is_activated).is_equal(why == "fine")
	assert_int(SoloHarness.coordinate_hold(t.main)).is_equal(friend.get_instance_id() if why == "fine" else 0)


## The host saves after its yes, before the next unit begins: the guest's activation is over, so the file holds where it ended
## and not where it began.
func test_a_save_after_the_hosts_yes_keeps_the_bearers_way() -> void:
	await _setup("gff", "O")
	t.net.peer_to_slot[2] = 1
	t.net.command_received.emit("activation_start", {"unit": bearer.unit_id, "nr": 1, "round": 1, "told": 1,
		"table": t.net.table_number.wire()}, 2)
	assert_dict(CoreActivation.told_start(1)).override_failure_message("fixture: the host knows of no start").is_not_empty()
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():   # what a file holds
		for model: ModelInstance in unit.models:
			model.node.reparent(t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	var node: Node3D = bearer.models[0].node
	node.global_position.z += 5.0 * 0.0254
	var here := node.global_position.z
	t.net.command_received.emit("coordinate_activation", {"unit": bearer.unit_id, "receiver": friend.unit_id, "round": 1}, 2)
	await t.runner.simulate_frames(3)
	assert_bool(bearer.is_activated).is_true()
	assert_dict(CoreActivation.told_start(1)).is_empty()
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(t.main, SAVE)
	await t.runner.simulate_frames(4)
	assert_float((_loaded("Leader").models[0] as ModelInstance).node.global_position.z) \
		.override_failure_message("the file holds the start of an activation that is over").is_equal_approx(here, 0.001)


## A Hero joined to Scout whose own models have fallen: offered as the Hero, played as Scout. The figure gets the click
## body a spawned one has.
func _lone_hero(sys: String, rules: Array = ["Hero"]) -> GameUnit:
	var hero := t.unit(sys, 1, "Captain", 1, 3, -2, 4, {}, rules)
	hero.unit_properties["faction_folder"] = friend.unit_properties["faction_folder"]
	EquipmentDistributor.attach_hero_to_unit(hero, friend)
	for m: ModelInstance in friend.models:
		m.is_alive = false
		m.wounds_current = 0
	await t.main._solo_remove_dead_models(friend, friend.models, 1)
	var body := StaticBody3D.new()   # the click's ray hits this
	body.set_meta("game_unit", hero)
	var shape := CollisionShape3D.new()
	shape.shape = CylinderShape3D.new()
	(shape.shape as CylinderShape3D).radius = 0.016
	(shape.shape as CylinderShape3D).height = 0.032
	body.add_child(shape)
	body.position = Vector3(0.0, 0.016, 0.0)
	(hero.models[0] as ModelInstance).node.add_child(body)
	await t.runner.simulate_frames(3)
	return hero


func test_a_lone_heros_ring_takes_a_real_click(sys: String, test_parameters := [["gf"], ["aof"]]) -> void:
	await _setup(sys, "")
	var hero := await _lone_hero(sys, ["Hero", "Coordinate"])
	if not await _offer():
		return
	var node: Node3D = (hero.models[0] as ModelInstance).node
	var at: Vector2 = t.main.get_viewport().get_camera_3d().unproject_position(node.global_position + Vector3(0.0, 0.016, 0.0))
	E2EBoot.click_canvas(t.main.get_viewport(), at, true)
	E2EBoot.click_canvas(t.main.get_viewport(), at, false)
	await t.runner.simulate_frames(5)
	assert_int(SoloHarness.coordinate_hold(t.main)).override_failure_message("\n".join(t.lines)).is_equal(friend.get_instance_id())
	assert_bool(await t.start(hero)).override_failure_message("\n".join(t.lines)).is_true()
	await t.end(hero)
	assert_bool(hero.is_activated).override_failure_message("\n".join(t.lines)).is_true()
	assert_int(SoloHarness.coordinate_hold(t.main)).is_zero()
	# The Hero was itself handed the turn, so their Coordinate hands it on no further.
	assert_object(SoloHarness.targeting_unit(t.main)).is_null()
	assert_int(t.count("Coordinate: Scout was itself activated")).is_equal(1)


func test_the_host_lets_a_guest_start_the_lone_hero_they_picked() -> void:
	await _setup("gff", "O")
	var hero := await _lone_hero("gff")
	t.net.peer_to_slot[2] = 1
	t.net.command_received.emit("coordinate_activation", {"nr": 1, "unit": bearer.unit_id, "receiver": hero.unit_id, "round": 1}, 2)
	await t.runner.simulate_frames(3)
	# The pick has to be granted and held first: after a refused pick an ordinary start of Scout would pass as well.
	var granted := t.net.wire.filter(func(f): return f.t == "coordinate_answer" and f.to == 2)
	assert_array(granted.map(func(f): return f.p.yes)).is_equal([true])
	assert_int(SoloHarness.coordinate_hold(t.main)).is_equal(friend.get_instance_id())
	t.net.command_received.emit("activation_ask", {"nr": 2, "unit": friend.unit_id, "round": 1, "table": t.net.table_number.wire()}, 2)
	await t.runner.simulate_frames(3)
	var said := t.net.wire.filter(func(f): return f.t == "activation_answer" and f.to == 2)
	assert_array(said.map(func(f): return f.p.no)).override_failure_message("\n".join(t.lines)).is_equal([""])


func test_a_lone_heros_hand_off_survives_a_load() -> void:
	await _setup("gff", "H")
	var hero := await _lone_hero("gff")
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	if not await _offer():
		return
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	assert_int(t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(t.main, SAVE)
	await t.runner.simulate_frames(4)
	assert_bool(await t.start(_loaded("Third"))).override_failure_message("another unit of the side: %s" % [t.lines]).is_false()
	assert_bool(await t.start(_loaded("Captain"))).override_failure_message("nobody may act: %s" % [t.lines]).is_true()


## Alone against the computer: its four units stand far off, the player has Leader, Scout, Third and Fourth.
func _against_the_computer() -> void:
	t = await SkirmishTable.boot(self, "S")
	SoloHarness.instant(t.main, false)
	for i in 4:
		t.unit("gff", 2, "Foe%d" % i, 1, 12, 20.0, 9.0 * i - 14.0)
	bearer = t.unit("gff", 1, "Leader", 1, 1, -20, 0, {}, ["Coordinate"])
	bearer.unit_properties["faction_folder"] = "human_defense_force"
	friend = t.unit("gff", 1, "Scout", 1, 1, -16, 0)
	other = t.unit("gff", 1, "Third", 1, 1, -20, 8)
	t.unit("gff", 1, "Fourth", 1, 1, -20, -8)
	await t.prepare_pick(friend)


func _foes_done() -> int:
	return t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return u.get_name().begins_with("Foe") and u.is_activated).size()


func _until(ready: Callable, limit_ms := 20000) -> bool:
	var end := Time.get_ticks_msec() + limit_ms
	while not ready.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return ready.call()


func _key(code: Key) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	t.main.get_viewport().push_input(key)


func _ends(unit: GameUnit) -> void:
	assert_bool(await t.start(unit)).override_failure_message("fixture: %s cannot start: %s" % [unit.get_name(), t.lines]).is_true()
	(func() -> void: await t.end(unit)).call()
	await t.runner.simulate_frames(3)


## Leader ends, and the player is asked who goes next; with `picked` they have named Scout.
func _hands_on(picked: bool) -> void:
	await _ends(bearer)
	assert_object(SoloHarness.targeting_unit(t.main)).override_failure_message("fixture: no offer: %s" % [t.lines]).is_same(bearer)
	if picked:
		assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()


## The player's units end while the computer plays: a reply is owed, and Leader hands on. No further unit of the computer starts before the
## choice and before the chosen unit has acted, nor does the round end. Afterwards it plays what it owes, no more. `by_key`: F11 plays its
## whole side; `answer`: the hand-off is named at once, or only after the computer has stopped, or the player says no.
func test_the_computer_starts_no_unit_under_a_hand_off(by_key: bool, answer: String, owed: int, test_parameters := [
		[false, "named", 2], [false, "named later", 2], [false, "no", 2], [true, "named", 1], [true, "no", 1]]) -> void:
	await _against_the_computer()
	var met := [false]
	t.main.solo_activation_done = func(_unit: Variant) -> void:   # the computer's loop waits for this between two units
		if met[0]:
			return
		met[0] = true
		if not by_key:
			await _ends(other)
		await _hands_on(answer == "named")
	if by_key:
		_key(KEY_F11)
	else:
		_ends(_loaded("Fourth"))
	assert_bool(await _until(func() -> bool: return bearer.is_activated)).override_failure_message("fixture: %s" % [t.lines]).is_true()
	await get_tree().create_timer(3.0).timeout
	assert_int(_foes_done()).override_failure_message("a unit of the computer in between:\n" + "\n".join(t.lines)).is_equal(1)
	if answer == "no":
		_key(KEY_ESCAPE)
	else:
		if answer == "named later":
			assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
			await get_tree().create_timer(3.0).timeout
			assert_int(_foes_done()).override_failure_message("before the named unit:\n" + "\n".join(t.lines)).is_equal(1)
		assert_int(t.main.opr_army_manager.current_round).is_equal(1)
		await _ends(friend)
	assert_bool(await _until(func() -> bool: return _foes_done() == 1 + owed)).override_failure_message("the computer stops:\n" + "\n".join(t.lines)).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("more than it owes:\n" + "\n".join(t.lines)).is_equal(1 + owed)


## Against the computer as at a table of two people: the named unit goes next and no other. The refusal says so and names the two ways out:
## Leader's "Undo activation" and the round button. Both free the others, and so does the end of the named unit.
func test_the_named_unit_goes_first_against_the_computer_too(way: String, test_parameters := [["its end"], ["undo"], ["round"]]) -> void:
	await _against_the_computer()
	await _hands_on(true)
	assert_bool(await t.start(other)).override_failure_message("a third unit: %s" % [t.lines]).is_false()
	assert_int(t.count("Coordinate: Scout activates next (or \"Undo activation\" on Leader, or end the round)")).is_equal(1)
	assert_array(RadialMenu.create_model_menu(bearer.models[0]).map(func(i: Variant) -> String: return i.label)).contains(["Undo activation"])
	assert_bool(friend.was_activated_via_coordinate()).is_true()
	assert_int(_foes_done()).is_zero()
	if way == "undo":
		t.main.radial_menu_controller.card_toggle_activation(bearer)
	elif way == "round":
		assert_bool(await t.confirm_next_round()).override_failure_message("no round button: %s" % [t.lines]).is_true()
		assert_bool(await _until(func() -> bool: return t.main.opr_army_manager.current_round == 2)).override_failure_message("the round stays: %s" % [t.lines]).is_true()
		await _until(func() -> bool: return _foes_done() == 1, 4000)   # the computer may open the new round
	else:
		await _ends(friend)
		assert_bool(await _until(func() -> bool: return _foes_done() == 1)).override_failure_message("no reply: %s" % [t.lines]).is_true()
	assert_bool(await t.start(other)).override_failure_message("nobody may act: %s" % [t.lines]).is_true()
	assert_int(t.count("Coordinate: the hand-off to")).is_zero()


## F11 plays the computer's whole side: not between the question or the hand-off and the unit that goes next, and the player reads why.
func test_f11_waits_for_the_hand_off(picked: bool, says: String, test_parameters := [
		[false, "Coordinate: choose a friendly unit or decline first"], [true, "Coordinate: Scout activates next (or \"Undo activation\" on Leader, or end the round)"]]) -> void:
	await _against_the_computer()
	await _hands_on(picked)
	_key(KEY_F11)
	await t.runner.simulate_frames(10)
	assert_bool(t.toast_shows(says)).override_failure_message("nothing says why: %s" % t.toast_text()).is_true()
	await get_tree().create_timer(2.0).timeout
	assert_int(_foes_done()).override_failure_message("the computer's side began:\n" + "\n".join(t.lines)).is_zero()
	if picked:
		await _ends(friend)
	else:
		_key(KEY_ESCAPE)
	assert_bool(await _until(func() -> bool: return _foes_done() == 1)).override_failure_message("no reply: %s" % [t.lines]).is_true()
	await get_tree().create_timer(1.0).timeout
	_key(KEY_F11)
	assert_bool(await _until(func() -> bool: return _foes_done() == 4)).override_failure_message("F11 is dead: %s" % [t.lines]).is_true()
