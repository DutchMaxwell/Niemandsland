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
	t.net.command_received.emit("ambush_turn_done", {"slot": 2}, GUEST)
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
	assert_bool(SoloController.unit_in_reserve(now)).override_failure_message("the reserve has not arrived").is_false()
	assert_int(_sent("ambush_turn_done")).is_equal(1)
