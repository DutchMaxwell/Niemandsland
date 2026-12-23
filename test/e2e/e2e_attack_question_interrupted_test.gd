extends GdUnitTestSuite
## An attack waits for its own player (a question card) or for another table (its saves). When the round ends meanwhile, or
## the host's whole table replaces the guest's, the attack ends with it: the card closes, the log says why in plain words,
## nothing lands, and the unit can act again.

const ROUND := 2
const TOUGH := 18

var t: SkirmishTable
var shooter: GameUnit
var foe: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


func _card() -> PromptCard:
	for c in t.main.get_children():
		if c is PromptCard and not c.is_queued_for_deletion():
			return c
	return null


func _asked(type: String) -> Array:
	return t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == type)


func _wait_until(done: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < 8000:
		await get_tree().process_frame


## The guest's table: it owns the shooter, the host the target.
func _setup(rules: Array) -> void:
	t = await SkirmishTable.boot(self, "O")
	SoloHarness.instant(t.main, false)   # the headless batch asks nobody
	t.net.is_host = false
	t.net.peer_to_slot[1] = 2
	t.net.peer_to_slot[2] = 2
	t.net.human_slots = [2]
	t.main.opr_army_manager.current_round = ROUND
	shooter = t.unit("gff", 1, "Leader", 1, 3, -6, 0, {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []}, rules)
	shooter.unit_properties["quality"] = 2
	shooter.unit_properties["faction_folder"] = "battle_brothers"
	foe = t.unit("gff", 2, "Enemy", 1, TOUGH, 8, 0)


## The host's whole table, saved in `round_no`.
func _host_table(round_no := ROUND) -> Dictionary:
	t.main.opr_army_manager.current_round = round_no
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones are sent
		for m: ModelInstance in unit.models:
			m.node.reparent(t.main.object_manager)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")
	var state: Dictionary = t.main.save_manager.serialize_game_state()
	state["_host_version"] = t.net.get_game_version()
	state["turn_state"] = 1
	t.main.opr_army_manager.current_round = ROUND
	return state


func _table_for(event: String) -> Dictionary:
	return _host_table(ROUND + 1 if event == "later table" else ROUND)


## What the old table still tells the host after `sent` frames.
func _assert_silent_since(sent: int) -> void:
	var after: Array = t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m in ["sync_unit_activation", "sync_unit_visible", "sync_log_event"])
	assert_array(after).override_failure_message("the old table still speaks to the host: %s" % [after]).is_empty()


func _interrupt(event: String, table: Dictionary) -> void:
	if event == "round":
		t.net.sync_round_advance()   # the host pressed Next Round
	elif event == "activation":
		CoreActivation.close_session(t.main, shooter.unit_id)
	else:
		t.net.command_received.emit("sync_game_state", {"state": JSON.parse_string(JSON.stringify(table))}, 1)
		await _wait_until(func() -> bool: return t.net.wire.any(
			func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_peer_busy" and f.p.a == [false]))
		t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC   # the host sends the agreed level after its table
	await t.runner.simulate_frames(6)


func _assert_attack_is_over(event: String, sent: int) -> void:
	await t.runner.simulate_frames(20)
	var why: String = {"round": "its round is over", "activation": "its activation is over"}.get(event, "the table was loaded anew")
	if why == "the table was loaded anew":
		_assert_silent_since(sent)
	else:
		assert_int(t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool:
			return f.t == "rpc" and f.p.m == "sync_log_event" and str(f.p.a[1]).ends_with(why)).size()) \
			.override_failure_message("the other player does not read why the attack ended").is_equal(1)
	assert_int(t.count("Leader's action is cut short and has no effect: %s" % why)) \
		.override_failure_message("no plain line says why: %s" % [t.lines.slice(-6)]).is_equal(1)
	assert_bool(t.lines.has("unknown handle")).override_failure_message("the player reads an internal text").is_false()
	assert_int(t.lines.filter(func(l: String) -> bool: return l.begins_with("Enemy takes")).size()) \
		.override_failure_message("wounds are named that no table has").is_zero()
	var now: GameUnit = t.main.opr_army_manager.get_game_unit_by_id(shooter.unit_id)
	assert_int((t.main.opr_army_manager.get_game_unit_by_id(foe.unit_id).models[0] as ModelInstance).wounds_current).is_equal(TOUGH)
	assert_bool(now.is_activated).is_false()
	assert_bool(await t.start(now)).override_failure_message("the unit acts again").is_true()


func test_the_attack_question_closes(event: String, test_parameters := [["round"], ["table"], ["later table"]]) -> void:
	await _setup(["Versatile Attack"])
	var table := _table_for(event)
	await t.start(shooter)
	SoloHarness.fire(t.main, shooter, foe)
	await _wait_until(func() -> bool: return _card() != null)
	assert_object(_card()).override_failure_message("the attack question stands").is_not_null()
	var sent: int = t.net.wire.size()
	await _interrupt(event, table)
	assert_object(_card()).override_failure_message("the old question still stands").is_null()
	if _card() != null:
		_card().resolve(true)
	assert_array(_asked("request_roll")).override_failure_message("the dead attack goes on").is_empty()
	await _assert_attack_is_over(event, sent)


func test_the_wait_for_saves_ends(event: String, test_parameters := [["round"], ["activation"], ["table"], ["later table"]]) -> void:
	await _setup([])
	var table := _table_for(event)
	await t.start(shooter)
	SoloHarness.fire(t.main, shooter, foe)
	await _wait_until(func() -> bool: return not _asked("request_roll").is_empty())
	assert_int(_asked("request_roll").size()).is_equal(1)
	var ask: Dictionary = _asked("request_roll")[0].p
	var sent: int = t.net.wire.size()
	await _interrupt(event, table)
	var ones: Array = []
	ones.resize(int(ask.count))
	ones.fill(1)
	SoloHarness.owner_roll_result(t.main, int(ask.req), ones)   # the host's dice still come in
	await _assert_attack_is_over(event, sent)


## The host asks for the wounds of a unit, then its whole table arrives: the models to click are gone, so the pick closes.
func test_a_wound_pick_for_the_other_table_goes_with_its_models() -> void:
	await _setup([])
	var table := _host_table()
	SoloHarness.owner_request_roll(t.main, {"req": 7, "rs": "host", "unit": shooter.unit_id, "kind": "choice", "count": 0, "target": 0,
		"purpose": "wounds", "ask": {"choice": {"id": "wound_alloc:%s:%s:0" % [foe.unit_id, shooter.unit_id], "options": ["slot:0"], "wounds": 2, "ctx": {}}}}, 1)
	await _wait_until(func() -> bool: return SoloHarness.model_pick_open(t.main))
	assert_bool(SoloHarness.model_pick_open(t.main)).override_failure_message("the wounds are asked").is_true()
	await _interrupt("table", table)
	assert_bool(SoloHarness.model_pick_open(t.main)).override_failure_message("the pick of the old models still stands").is_false()


## A question another table waits for is not this table's own: the host's push on a rejoin leaves it open, so it is answered.
func test_a_question_from_the_other_table_survives_the_push() -> void:
	await _setup([])
	SoloHarness.auto_saves(t.main, false)
	var table := _host_table()
	SoloHarness.owner_request_roll(t.main, {"req": 7, "rs": "host", "unit": shooter.unit_id, "kind": "save", "count": 2,
		"target": 4, "purpose": "Leader saves", "ask": {"weapon": "Rifle", "defense": 4, "ap": 0, "striker": "Enemy"}}, 1)
	await _wait_until(func() -> bool: return _card() != null)
	assert_object(_card()).override_failure_message("the saves are asked").is_not_null()
	await _interrupt("table", table)
	assert_object(_card()).override_failure_message("the host's question was closed").is_not_null()
	_card().resolve(true)
	await _wait_until(func() -> bool: return not _asked("roll_result").is_empty())
	assert_int(_asked("roll_result").size()).is_equal(1)
