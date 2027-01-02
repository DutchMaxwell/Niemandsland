extends GdUnitTestSuite
## Online the host asks the guest for its Ambush arrival and waits for the answer. When the line drops meanwhile, the guest
## gets the host's whole table on its return: the question it had open, and an answer given during the outage, are gone. The
## host asks again, and the guest is asked on the new table.

const Reserve := preload("res://test/support/reserve_facade.gd")
const ROUND := 2
const GUEST := 2

var t: SkirmishTable
var reserve: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


func _setup(host: bool) -> void:
	t = await SkirmishTable.boot(self, "O")
	t.net.is_host = host
	t.net.peer_to_slot[1] = 1 if host else 2   # the peer that plays slot 1 is the host's own table
	t.net.peer_to_slot[GUEST] = 2
	t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	t.net.human_slots = [2]
	if host:
		t.seed_room([1, 2], RulesAutomation.Level.AUTOMATIC)
	t.main.opr_army_manager.current_round = ROUND
	reserve = t.unit("gff", 2 if host else 1, "Reserve", 1, 1, 60, 0, {}, ["Ambush"])
	reserve.unit_properties["ambush_reserve"] = true
	t.unit("gff", 1, "Leader", 1, 1, -6, 0)
	t.unit("gff", 2, "Enemy", 1, 1, 12, 0)


func _sent(type: String) -> int:
	return t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == type).size()


## The guest is back in its seat: the host's own door for a returning player.
func _guest_returns() -> void:
	t.net.peer_version_validated.emit(GUEST)
	await t.runner.simulate_frames(2)


func test_the_host_asks_the_returning_guest_again() -> void:
	await _setup(true)
	t.net._rejoined_peers[GUEST] = true
	t.net.peer_version_validated.connect(Callable(t.main, "_on_peer_version_validated"))
	Reserve.online_ambush_arrivals(t.main, ROUND, 2)
	await t.runner.simulate_frames(4)
	assert_int(_sent("request_ambush_turn")).is_equal(1)
	await _guest_returns()
	assert_int(_sent("request_ambush_turn")).override_failure_message("the host never asks again").is_equal(2)
	var types: Array = t.net.wire.map(func(f: Dictionary) -> String: return f.t)
	assert_int(types.rfind("request_ambush_turn")).override_failure_message("asked before the room is automatic again") \
		.is_greater(types.rfind("rules_state"))
	t.net.command_received.emit("ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(t.main)}, GUEST)
	await get_tree().create_timer(0.3).timeout
	await _guest_returns()
	assert_int(_sent("request_ambush_turn")).override_failure_message("an answered question is asked again").is_equal(2)


## The guest was away for most of the host's waiting time: asked again, it has the whole time to place its unit.
func test_the_returning_guest_has_the_whole_time_again() -> void:
	await _setup(true)
	t.net._rejoined_peers[GUEST] = true
	t.net.peer_version_validated.connect(Callable(t.main, "_on_peer_version_validated"))
	t.main.set("_ambush_turn_timeout_s", 2.0)
	Reserve.online_ambush_arrivals(t.main, ROUND, 2)
	await get_tree().create_timer(1.5).timeout
	await _guest_returns()
	await get_tree().create_timer(1.5).timeout
	assert_int(t.count("P2 Ambush (round 2): no answer")).override_failure_message("the time the guest was away counted against it").is_zero()
	await get_tree().create_timer(1.5).timeout
	assert_int(t.count("P2 Ambush (round 2): no answer")).override_failure_message("the host waits for ever").is_equal(1)


## "Move all models" goes along with the table, on or off: a guest who was away has not heard that the host ended it.
func test_the_returning_guest_hears_whether_all_models_are_free(free: bool, test_parameters := [[true], [false]]) -> void:
	await _setup(true)
	t.main.object_manager.host_free_move = free
	t.net._rejoined_peers[GUEST] = true
	t.net.peer_version_validated.connect(Callable(t.main, "_on_peer_version_validated"))
	await _guest_returns()
	var told: Array = t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_table_settings" \
			and f.p.a[0].has("free_move")).map(func(f: Dictionary) -> bool: return f.p.a[0]["free_move"])
	assert_array(told).is_equal([free])


## Every newcomer makes the host tell it to all: only a change is written into the battle log.
func test_free_moving_is_logged_when_it_changes() -> void:
	await _setup(false)
	t.net.remote_table_settings_changed.connect(Callable(t.main, "_on_remote_table_settings_changed"))
	for told: Array in [[false, 0], [true, 1], [true, 1], [false, 2], [false, 2]]:
		t.net.remote_table_settings_changed.emit({"free_move": told[0]})
		assert_bool(t.main.object_manager.host_free_move).is_equal(told[0])
		assert_int(t.count("Free-move")).override_failure_message("\n".join(t.lines)).is_equal(told[1])


func test_the_guest_is_asked_on_its_new_table() -> void:
	await _setup(false)
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones are sent
		for m: ModelInstance in unit.models:
			m.node.reparent(t.main.object_manager)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")
	var state: Dictionary = t.main.save_manager.serialize_game_state()
	state["_host_version"] = t.net.get_game_version()
	state["turn_state"] = 1
	var ask := {"round": ROUND, "slot": 1}
	t.net.command_received.emit("request_ambush_turn", ask, 1)
	await t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(t.main)).is_true()
	# The line drops and comes back: the host's table, the agreed rules level, the question again.
	t.net.command_received.emit("sync_game_state", {"state": JSON.parse_string(JSON.stringify(state))}, 1)
	t.net.command_received.emit("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": ""}, 1)
	t.net.command_received.emit("request_ambush_turn", ask, 1)
	for i in 600:
		if t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_peer_busy" and f.p.a == [false]):
			break
		await get_tree().process_frame
	await t.runner.simulate_frames(6)
	var now: GameUnit = t.main.opr_army_manager.get_game_unit_by_id(reserve.unit_id)
	assert_object(now).is_not_null().is_not_same(reserve)
	assert_bool(Reserve.prompt_open(t.main)).override_failure_message("the guest is not asked on the new table").is_true()
	var node: Node3D = (now.models[0] as ModelInstance).node
	assert_bool(t.main.object_manager.is_object_locked(node)).override_failure_message("the reserve cannot be placed").is_false()
	assert_int(_sent("ambush_turn_done")).override_failure_message("the old question answered for the player").is_zero()
	node.global_position = Vector3(-24 * 0.0254, node.global_position.y, 12 * 0.0254)
	Reserve.unit_placed(t.main)
	await t.runner.simulate_frames(10)
	assert_array(_answers()).override_failure_message("the answer does not name the reserve").is_equal([[now.unit_id]])


## The units each answer of this guest named.
func _answers() -> Array:
	return t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "ambush_turn_done").map(
		func(f: Dictionary) -> Array: return f.p.get("units", []))


## What the host gets from the guest, through the real receiver.
func _from_guest(type: String, payload: Dictionary, peer := GUEST) -> void:
	t.net._on_raw_command(peer, MPCommand.encode(type, 1, payload, t.net.table_number.wire()))


## The end of the guest's drag, then its one answer, as they follow each other on the wire.
func _guest_places(moved: Array, named: Array, peer := GUEST) -> void:
	_guest_moves(moved, peer)
	_from_guest("ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(t.main),
		"units": named.map(func(u: GameUnit) -> String: return u.unit_id)}, peer)


func _guest_moves(moved: Array, peer := GUEST) -> void:
	var batch: Array = []
	for unit: GameUnit in moved:
		for m: ModelInstance in unit.models:
			batch.append_array([m.node.get_meta("network_id"), -24.0 * SkirmishTable.INCH, 0.0, (12.0 + 2.0 * batch.size()) * SkirmishTable.INCH])
	_from_guest("rpc", {"m": "move_objects_batch_networked", "a": [batch]}, peer)


## What the host told everybody about `unit`: its marks and whether it is there.
func _told_of(unit: GameUnit) -> Array:
	return t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m in ["sync_unit_property", "sync_unit_visible"] \
			and f.p.a[0] == unit.unit_id).map(func(f: Dictionary) -> Array: return f.p.a.slice(1, 3))


const TOO_LATE := "Reserve does not arrive: P2's answer did not come in time. It "


## What the log says about the future of `unit`: that it is lost, or that it may come later.
func _words_about(unit: GameUnit) -> Array:
	return t.lines.filter(func(l: String) -> bool: return l.begins_with(unit.get_name() + " ") and (l.contains("is lost") or l.contains("next round")))


## A Hero joined to the reserve, and the return date of a unit that was taken off the table: both belong to its arrival.
func _asked_with_a_hero(timeout_s := 20.0) -> GameUnit:
	await _setup(true)
	var hero := t.unit("gff", 2, "Hero", 1, 3, 60, 2)
	EquipmentDistributor.attach_hero_to_unit(hero, reserve)
	reserve.unit_properties["ambush_return_round"] = ROUND
	for m: ModelInstance in reserve.models + hero.models:
		m.node.reparent(t.main.object_manager)
		m.node.add_to_group("selectable")
		m.node.add_to_group("opr_unit")
	t.main.set("_ambush_turn_timeout_s", timeout_s)
	Reserve.online_ambush_arrivals(t.main, ROUND, 2)
	await t.runner.simulate_frames(4)
	assert_int(_sent("request_ambush_turn")).override_failure_message("fixture: the guest is not asked").is_equal(1)
	t.net.wire.clear()
	return hero


func test_an_answer_in_time_lets_the_unit_arrive_whole_and_once() -> void:
	var hero := await _asked_with_a_hero()
	_guest_places([reserve, hero], [reserve])
	assert_bool(SoloController.unit_in_reserve(reserve)).override_failure_message("\n".join(t.lines)).is_false()
	assert_bool(SoloController.unit_in_reserve(hero)).is_false()
	assert_int(int(reserve.unit_properties.get("ambush_arrived_round", 0))).is_equal(ROUND)
	assert_bool(reserve.unit_properties.has("ambush_return_round")).is_false()
	var told := _told_of(reserve)
	assert_array(told).override_failure_message("the host did not tell the whole arrival: %s" % str(told)) \
		.contains_exactly_in_any_order([["ambush_arrived_round", ROUND], ["ambush_return_round", null], [true, false]])
	_guest_places([reserve, hero], [reserve])
	assert_array(_told_of(reserve)).override_failure_message("the same answer was written twice").is_equal(told)
	await get_tree().create_timer(0.3).timeout
	assert_int(t.count("Reserve does not arrive")).is_zero()
	assert_int(t.count("P2 Ambush (round 2): no answer")).is_zero()
	assert_int(_sent("request_ambush_turn")).is_zero()


## The limit ran out while the answer was on its way: no part of the arrival counts at any table, the guest is told, no table
## is sent again, the unit waits on its tray again and is offered in the next round. So is one that had to come back in this
## round (Ambush Re-Deployment).
func test_an_answer_after_the_limit_changes_nothing(returns: bool, test_parameters := [[false], [true]]) -> void:
	var hero := await _asked_with_a_hero(0.3)
	if not returns:
		reserve.unit_properties.erase("ambush_return_round")
	await get_tree().create_timer(0.8).timeout
	assert_int(t.count("P2 Ambush (round 2): no answer")).override_failure_message("fixture: the question is still open").is_equal(1)
	assert_array(_told_of(reserve)).is_equal([["ambush_return_round", ROUND + 1]] if returns else [])
	var refused: Array = t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "ambush_placing" and f.p.has("refused"))
	assert_array(refused.map(func(f: Dictionary) -> int: return f.to)).override_failure_message("the guest is not told").is_equal([GUEST])
	t.net.wire.clear()
	_guest_places([reserve, hero], [reserve])
	assert_bool(SoloController.unit_in_reserve(reserve)).override_failure_message("the late arrival counts").is_true()
	assert_bool(reserve.unit_properties.has("ambush_arrived_round")).is_false()
	assert_array(_told_of(reserve)).is_empty()
	assert_int(t.count("P2 Ambush: the answer came after the time limit, nothing of it counts")).is_equal(1)
	assert_array(_words_about(reserve)).is_equal([TOO_LATE + "stays in reserve, P2 is asked again next round."])
	assert_int(_sent("sync_game_state") + _sent("request_ambush_turn")).is_zero()
	assert_float(absf(reserve.models[0].node.global_position.x)).override_failure_message(
		"the late unit still stands on the table").is_greater(t.main.table.table_size.x * 0.3048 * 0.5)

	t.main.opr_army_manager.current_round = ROUND + 1
	Reserve.online_ambush_arrivals(t.main, ROUND + 1, 2)
	await t.runner.simulate_frames(4)
	assert_int(_sent("request_ambush_turn")).override_failure_message("the reserve is not offered again").is_equal(1)
	_guest_places([reserve, hero], [reserve])
	assert_int(int(reserve.unit_properties.get("ambush_arrived_round", 0))).override_failure_message(
		"the unit that stands on the table cannot arrive in the next round").is_equal(ROUND + 1)


## The drop was still on its way when the clock ran out and no word followed it: the host parks the unit as the move
## lands, so a guest who comes back gets it on its tray.
func test_a_drop_that_lands_after_the_limit_is_not_handed_to_the_returning_guest() -> void:
	var hero := await _asked_with_a_hero(0.3)
	t.net._rejoined_peers[GUEST] = true
	t.net.peer_version_validated.connect(Callable(t.main, "_on_peer_version_validated"))
	await get_tree().create_timer(0.8).timeout
	t.net.wire.clear()
	_guest_moves([reserve, hero])
	await _guest_returns()
	assert_int(_sent("sync_game_state")).override_failure_message("fixture: the guest got no table").is_equal(1)
	assert_float(absf(reserve.models[0].node.global_position.x)).override_failure_message(
		"the late drop stays on the host's table").is_greater(t.main.table.table_size.x * 0.3048 * 0.5)


## There is no round after the last one: the one line does not promise one, and no date is moved.
func test_the_clock_in_the_last_round_says_once_that_the_unit_is_lost() -> void:
	var hero := await _asked_with_a_hero(0.3)
	t.main.opr_army_manager.current_round = 4
	await get_tree().create_timer(0.8).timeout
	_guest_places([reserve, hero], [reserve])
	assert_array(_told_of(reserve)).is_empty()
	assert_array(_words_about(reserve)).override_failure_message("\n".join(t.lines)).is_equal([TOO_LATE + "is lost, this is the last round."])


## Who places nothing says so, and it is the player's own word, even for a unit that stands on the table: no date is moved.
func test_an_answer_that_names_nothing_moves_no_date(returns: bool, word: String, test_parameters := [
		[true, "is lost, it could return in this round only."], [false, "stays in reserve, P2 is asked again next round."]]) -> void:
	var hero := await _asked_with_a_hero()
	if not returns:
		reserve.unit_properties.erase("ambush_return_round")
	_guest_places([reserve, hero], [])
	assert_array(_words_about(reserve)).override_failure_message("told while the arrivals still run").is_empty()
	await get_tree().create_timer(0.3).timeout
	assert_bool(Reserve.awaiting_answer(t.main)).is_false()
	assert_array(_words_about(reserve)).override_failure_message("\n".join(t.lines)).is_equal(["Reserve " + word])
	assert_array(_told_of(reserve)).is_empty()
	assert_bool(t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "ambush_placing" and f.p.has("refused"))) \
		.override_failure_message("the player decided it, nobody refused").is_false()


## The answer never comes, or the guest is gone before it could place: the clock and the line cost nobody a unit. It is told once, also when
## the answer comes in later.
func test_a_question_without_an_answer_keeps_the_chance(way: String, test_parameters := [["the clock"], ["the line"], ["nobody to ask"]]) -> void:
	if way == "nobody to ask":
		await _setup(true)
		reserve.unit_properties["ambush_return_round"] = ROUND
		t.net.peer_to_slot.erase(GUEST)
		Reserve.online_ambush_arrivals(t.main, ROUND, 2)
	else:
		await _asked_with_a_hero(0.3 if way == "the clock" else 20.0)
		if way == "the line":
			t.net.peer_to_slot.erase(GUEST)
	await get_tree().create_timer(0.8).timeout
	t.net.peer_to_slot[GUEST] = 2
	assert_bool(Reserve.awaiting_answer(t.main)).is_false()
	assert_array(_told_of(reserve)).is_equal([["ambush_return_round", ROUND + 1]])
	var line: String = (TOO_LATE if way == "the clock" else "Reserve does not arrive: the connection to P2 was lost. It ") + "stays in reserve, P2 is asked again next round."
	assert_array(_words_about(reserve)).override_failure_message("\n".join(t.lines)).is_equal([line])
	_guest_places([], [reserve])
	assert_bool(SoloController.unit_in_reserve(reserve)).is_true()
	assert_array(_words_about(reserve)).override_failure_message("told twice").is_equal([line])
	assert_int(_told_of(reserve).size()).is_equal(1)


## The guest's answer names a unit that stands on the table but was not offered, for it may only come in the next round.
func test_only_what_was_offered_arrives() -> void:
	var hero := await _asked_with_a_hero()
	var later := t.unit("gff", 2, "Later", 1, 1, 0, 14)
	later.unit_properties["ambush_reserve"] = true
	later.unit_properties["ambush_return_round"] = ROUND + 1
	_guest_places([reserve, hero], [reserve, later])
	assert_bool(SoloController.unit_in_reserve(reserve)).is_false()
	assert_bool(SoloController.unit_in_reserve(later)).override_failure_message("a unit arrived a round early").is_true()
	assert_int(int(later.unit_properties.get("ambush_return_round", 0))).is_equal(ROUND + 1)
	assert_array(_told_of(later)).is_empty()


## The host looks at its own table: a unit of the guest, in reserve here, and it stands whole where the guest has put it.
func test_the_host_takes_only_a_reserve_that_stands_here(way: String, told: bool, test_parameters := [
		["on its tray", true], ["without its hero", true], ["a unit of another seat", false], ["another player answers", false]]) -> void:
	var hero := await _asked_with_a_hero()
	var leader: GameUnit = t.main.opr_army_manager.get_game_units_for_player(1)[0]
	leader.unit_properties["ambush_reserve"] = way == "a unit of another seat"
	match way:
		"on its tray":
			_guest_places([], [reserve])
		"without its hero":
			_guest_places([reserve], [reserve])
		"a unit of another seat":
			_guest_places([reserve, hero], [leader])
		"another player answers":
			t.net.peer_to_slot[3] = 3
			_guest_places([reserve, hero], [reserve], 3)
	assert_bool(SoloController.unit_in_reserve(reserve)).override_failure_message("\n".join(t.lines)).is_true()
	assert_bool(SoloController.unit_in_reserve(leader)).is_equal(way == "a unit of another seat")
	assert_array(_words_about(reserve)).override_failure_message("told while the arrivals still run").is_empty()
	await get_tree().create_timer(0.3).timeout
	assert_array(_told_of(reserve) + _told_of(leader)).is_equal([["ambush_return_round", ROUND + 1]] if told else [])
	assert_array(_words_about(reserve) + _words_about(leader)).override_failure_message("\n".join(t.lines)).is_equal(
		["Reserve does not arrive: it does not stand whole on the host's table. It stays in reserve, P2 is asked again next round."] if told else [])
	assert_bool(Reserve.awaiting_answer(t.main)).override_failure_message("the answer of another player ended the question") \
		.is_equal(way == "another player answers")


## The guest writes nothing of its arrival itself: one answer names the unit, and the host's word makes it arrive here too.
func test_the_guest_names_its_unit_and_waits_for_the_host() -> void:
	await _setup(false)
	t.net.remote_unit_visibility_updated.connect(Callable(t.main, "_on_remote_unit_visibility_updated"))
	reserve.unit_properties["ambush_return_round"] = ROUND
	var later := t.unit("gff", 1, "Later", 1, 1, -24, 16)   # stands there for the next round and is not offered
	later.unit_properties["ambush_reserve"] = true
	later.unit_properties["ambush_return_round"] = ROUND + 1
	Reserve.online_owner_turn(t.main, ROUND, 1)
	await t.runner.simulate_frames(4)
	assert_bool(Reserve.prompt_open(t.main)).is_true()
	(reserve.models[0] as ModelInstance).node.global_position = Vector3(-24 * SkirmishTable.INCH, 0, 12 * SkirmishTable.INCH)
	Reserve.unit_placed(t.main)
	await t.runner.simulate_frames(10)
	assert_array(_answers()).is_equal([[reserve.unit_id]])
	assert_array(_told_of(reserve)).override_failure_message("the guest wrote a part of the arrival itself").is_empty()
	assert_bool(SoloController.unit_in_reserve(reserve)).is_true()
	assert_bool(reserve.unit_properties.has("ambush_arrived_round")).is_false()
	assert_int(t.count("You deploy Reserve from Ambush reserve")).override_failure_message("told before the host has taken it").is_zero()
	for word: Array in [["sync_unit_property", ["ambush_arrived_round", ROUND]], ["sync_unit_property", ["ambush_return_round", null]],
			["sync_unit_visible", [true, false]]]:
		t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": word[0], "a": [reserve.unit_id] + word[1]}, t.net.table_number.wire()))
	assert_bool(SoloController.unit_in_reserve(reserve)).is_false()
	assert_int(int(reserve.unit_properties.get("ambush_arrived_round", 0))).is_equal(ROUND)
	assert_bool(reserve.unit_properties.has("ambush_return_round")).is_false()
	assert_int(t.count("You deploy Reserve from Ambush reserve")).is_equal(1)


func test_a_refused_arrival_is_on_the_guests_screen() -> void:
	await _setup(false)
	t.net.command_received.emit("ambush_placing", {"slot": 0, "refused": "Reserve does not arrive: too late."}, 1)
	assert_str(t.toast_text()).is_equal("Reserve does not arrive: too late.")
