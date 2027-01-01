extends GdUnitTestSuite
## Online, two humans: the activation fact names the unit, and its joined Hero acts with it (GF / AoF 3.6.1, Hero: "part of
## that unit"). The other table marks both, so the check behind the fact finds nothing to report, and the host does not wait
## for the Hero alone at the end of the round. A real difference is still reported.
## Real: the main scene, the card's Activate and End, the real receive doors; only the transport is the recording WireNet.

const INCH := 0.0254
const PEER := 2

var _t: SkirmishTable
var _guards: GameUnit
var _captain: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## An agreed Automatic room, this table the host or the guest; `owner`'s Guards with the joined Captain, and two more units
## per side so no round ends.
func _room(sys: String, as_host: bool, owner := 1, others := true) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.net.is_host = as_host
	_t.net.peer_to_slot[PEER] = 2
	_guards = _t.unit(sys, owner, "Guards", 2, 1, -12.0, 0.0)
	_captain = _t.unit(sys, owner, "Captain", 1, 3, -13.0, 0.0)
	_guards.unit_properties["attached_heroes"] = [_captain]
	_captain.unit_properties["attached_to"] = _guards
	if others:
		_t.unit(sys, 1, "Rifles", 1, 1, -12.0, 12.0)
		_t.unit(sys, 2, "Foes", 1, 1, 12.0, 0.0)
		_t.unit(sys, 2, "Foes2", 1, 1, 12.0, 12.0)


func _rpcs(method: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "rpc" and str(f["p"]["m"]) == method)


func _commands(type: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == type)


## The Guards act on this table through the card. Then the table is wound back and changes its seat: it is now the other
## table as it stood before the two frames came. Returns them: {"fact": Array, "check": Dictionary}.
func _acted(sys: String, by_host: bool) -> Dictionary:
	await _room(sys, by_host)
	assert_bool(await _t.start(_guards)).is_true()
	await _t.end(_guards)
	var facts := _rpcs("sync_unit_activation")
	var checks := _commands("activation_check")
	assert_int(facts.size()).override_failure_message("one fact: %s" % [_t.net.wire]).is_equal(1)
	assert_int(checks.size()).override_failure_message("one check: %s" % [_t.net.wire]).is_equal(1)
	if facts.is_empty() or checks.is_empty():
		return {}
	assert_array(checks[0]["p"]["units"]).contains([_guards.unit_id, _captain.unit_id])
	_guards.deactivate()
	_t.net.is_host = not by_host
	_t.main._apply_turn_token(1)
	_t.net.wire.clear()
	return {"fact": facts[0]["p"]["a"], "check": checks[0]["p"]}


func _receive(frames: Dictionary) -> void:
	_t.net.callv("sync_unit_activation", frames["fact"])
	_t.net.command_received.emit("activation_check", frames["check"], PEER)


@warning_ignore("unused_parameter")
func test_the_other_table_agrees_about_a_unit_with_a_joined_hero(sys: String, by_host: bool, test_parameters := [
		["gf", true], ["gf", false], ["aof", true], ["aof", false]]) -> void:
	var frames := await _acted(sys, by_host)
	if frames.is_empty():
		return
	var agreed := CoreActivation.checks_ok
	_receive(frames)
	assert_bool(_guards.is_activated).is_true()
	assert_bool(_captain.is_activated).override_failure_message("the joined Hero acted with its unit").is_true()
	assert_int(_captain.activation_round).is_equal(1)
	assert_array(_commands("activation_mismatch")).is_empty()
	assert_int(CoreActivation.checks_ok).is_equal(agreed + 1)


## The check still finds a wound or a place that differs: one notice to the table that acted.
@warning_ignore("unused_parameter")
func test_a_real_difference_is_still_reported(what: String, test_parameters := [["wound"], ["place"]]) -> void:
	var frames := await _acted("gf", true)
	if frames.is_empty():
		return
	if what == "wound":
		(_captain.models[0] as ModelInstance).wounds_current = 2
	else:
		(_guards.models[0] as ModelInstance).node.global_position.x += 3.0 * INCH
	_receive(frames)
	var notes := _commands("activation_mismatch")
	assert_int(notes.size()).override_failure_message("%s" % [_t.net.wire]).is_equal(1)
	if not notes.is_empty():
		assert_int(int(notes[0]["to"])).is_equal(PEER)


## The host counts each living unit that has not acted: the Hero of the last unit must not keep the round open alone.
@warning_ignore("unused_parameter")
func test_the_last_unit_of_a_round_with_a_joined_hero_ends_it(sys: String, last: String, test_parameters := [
		["gf", "guest"], ["aof", "guest"], ["gf", "host"], ["aof", "host"]]) -> void:
	var owner := 2 if last == "guest" else 1
	await _room(sys, true, owner, false)
	_t.unit(sys, 3 - owner, "Rifles", 1, 1, 12.0, 0.0).activate(1)
	_t.main._apply_turn_token(owner)
	if last == "guest":
		_t.net.sync_unit_activation(_guards.unit_id, true, 1)
	else:
		assert_bool(await _t.start(_guards)).is_true()
		await _t.end(_guards)
	await _t.runner.simulate_frames(6)
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("%s" % [_t.lines]).is_equal(2)
	assert_int(_t.count("P%d has no units left" % (3 - owner))).is_zero()


## A Hero that outlived his unit still has to act: another unit's activation leaves him free, the round waits for him, and the
## start on his card ends it. It is the unit's activation, and the other table hears of the unit.
@warning_ignore("unused_parameter")
func test_a_hero_that_outlived_his_unit_still_has_to_act(owner: String, test_parameters := [["guest"], ["host"]]) -> void:
	var pid := 2 if owner == "guest" else 1
	await _room("gf", true, pid, false)
	for m: ModelInstance in _guards.models:
		m.wounds_current = 0
		m.is_alive = false
	_t.unit("gf", 3 - pid, "Rifles", 1, 1, 12.0, 0.0).activate(1)
	var last := _t.unit("gf", pid, "Scouts", 1, 1, -12.0, 12.0)
	_t.main._apply_turn_token(pid)
	for acting: GameUnit in [last, _captain]:
		assert_int(_t.main.opr_army_manager.current_round).is_equal(1)
		assert_bool(_captain.is_activated).is_false()
		assert_str(_t.main.hotseat_turn_refusal(pid)).is_empty()
		if owner == "guest":
			_t.net.sync_unit_activation(CoreActivation.acting(acting).unit_id, true, 1)
		else:
			assert_bool(await _t.start(acting)).is_true()
			await _t.end(acting)
		await _t.runner.simulate_frames(6)
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("%s" % [_t.lines]).is_equal(2)


## An activation that is taken back frees the Hero too.
func test_an_undone_activation_frees_the_joined_hero() -> void:
	await _room("gf", false, 2)
	_guards.activate(1)
	_t.net.sync_unit_activation(_guards.unit_id, false, 0)
	assert_bool(_guards.is_activated).is_false()
	assert_bool(_captain.is_activated).is_false()
	assert_int(_captain.activation_round).is_zero()


## The host refuses a fact that comes out of turn: neither the unit nor its Hero stays spent.
func test_a_refused_activation_leaves_the_joined_hero_free() -> void:
	await _room("gf", true, 2)
	_t.net.sync_unit_activation(_guards.unit_id, true, 1)
	await _t.runner.simulate_frames(2)
	assert_bool(_guards.is_activated).is_false()
	assert_bool(_captain.is_activated).is_false()
	var facts := _rpcs("sync_unit_activation")
	assert_array(facts[-1]["p"]["a"] if not facts.is_empty() else []).is_equal([_guards.unit_id, false, 0, _t.main.opr_army_manager.current_round])


## A room without rules automation sends no check, so nothing would correct the mark later.
func test_a_manual_room_marks_the_joined_hero() -> void:
	await _room("gf", false, 2)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_t.net.sync_unit_activation(_guards.unit_id, true, 1)
	assert_bool(_captain.is_activated).is_true()
	assert_array(_commands("activation_mismatch")).is_empty()


## A guest's joined unit is set down, before it moves (Ethereal) or at its End (Teleport). At the guest's table only who has the rule goes. The
## host's table hears it from the real frames, and the check behind the activation finds nothing to report.
func test_a_guests_landing_moves_the_same_members_at_both_tables(bearer: String, rule: String, book: String, test_parameters := [
		["Captain", "Ethereal", "shadow_stalkers"], ["Guards", "Ethereal", "shadow_stalkers"], ["Guards", "Teleport", "halflings"]]) -> void:
	await _room("aof", false, PEER)
	_t.net.my_slot = PEER   # this table is the guest's, the Guards are his
	_t.main._apply_turn_token(PEER)
	_t.need_epoch(AiActRecorder.EPOCH_JOINED_EXTRA_MOVES)
	_t.use_wire_net_on_objects()
	var early := rule == "Ethereal"
	var members := [_guards, _captain]
	var models: Array = _guards.models + _captain.models
	for m: ModelInstance in models:
		m.node.reparent(_t.main.object_manager)
	_captain.models[0].node.global_position = Vector3(-13.5, 0.0, 0.0) * INCH
	for u: GameUnit in members:
		u.unit_properties.merge({"faction_folder": book, "special_rules": [rule] if u.get_name() == bearer else []}, true)
	var places := func() -> Array: return models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var home: Array = places.call()
	var dx := 0.2 if bearer == "Captain" else 0.4
	assert_bool(await _t.start_and_land(_guards, dx)).override_failure_message("the ring at the start:\n%s" % [_t.lines]).is_equal(early)
	if not early:
		_t.main.object_manager.set_movement_cap(CoreActivation.CAP_RUSH)
		_t._land_when_asked.call_deferred({"came": false, "over": false}, dx)
	await _t.end(_guards)
	var there: Array = places.call()
	assert_array(models.filter(func(m: ModelInstance) -> bool: return there[models.find(m)] != home[models.find(m)]).map(
		func(m: ModelInstance) -> String: return m.unit.get_name())).is_equal(["Captain"] if bearer == "Captain" else ["Guards", "Guards"])
	var frames := _t.net.wire.duplicate(true)
	# this table is the host's now, as it stood before the guest's unit began
	for i in models.size():
		models[i].node.global_position = home[i]
	for u: GameUnit in members:
		u.deactivate()
		for key in ["teleport_used_this_activation", "teleport_activation", "teleport_to", "start_landing", "activation_started_round"]:
			u.unit_properties.erase(key)
	CoreActivation.reset_all(_t.main)
	_t.net.is_host = true
	_t.net.my_slot = 1
	_t.main._apply_turn_token(PEER)
	_t.net.wire.clear()
	var agreed := CoreActivation.checks_ok
	for f: Dictionary in frames:
		_t.net._on_raw_command(PEER, MPCommand.encode(str(f["t"]), 0, f["p"], _t.net.table_number.wire()))
	assert_array(_guards.unit_properties.get("start_landing", {}).get("who", [])).is_equal(
		[] if not early else [_captain.unit_id if bearer == "Captain" else _guards.unit_id])
	assert_array(places.call()).is_equal(there)
	assert_array(_commands("activation_mismatch")).is_empty()
	assert_int(CoreActivation.checks_ok).is_equal(agreed + 1)


## The mark of a landing is taken from the unit's own player alone, with members of this unit and two spots.
func test_a_forged_landing_mark_is_not_taken() -> void:
	await _room("aof", true)
	var right := {"round": 1, "from": [0.0, 0.0], "to": [0.1, 0.0], "who": [_captain.unit_id]}
	var stranger := _t.unit("aof", 1, "Scouts", 1, 1, 0.0, -12.0)
	var taken := func(mark: Variant, slot := 1, kept: Variant = null, told_in := 1) -> Variant:
		_guards.unit_properties.erase("start_landing")
		if kept != null:
			_guards.unit_properties["start_landing"] = kept
		_t.net._command_sender = PEER
		_t.net._command_slot = slot
		_t.net.sync_unit_property(_guards.unit_id, "start_landing", mark, told_in)
		_t.net._command_sender = 0
		return _guards.unit_properties.get("start_landing")
	assert_dict(taken.call(right)).is_equal(right)
	assert_dict(taken.call({"round": 1, "from": [0.0, 0.0], "to": [0.1, 0.0]})).is_not_empty()   # the unit as a whole
	assert_that(taken.call(null, 1, right)).is_null()
	assert_that(taken.call(right, 2)).override_failure_message("told by the other player").is_null()
	assert_that(taken.call(null, 2, right)).override_failure_message("wiped by the other player").is_equal(right)
	for wrong: Variant in [right.merged({"who": [stranger.unit_id]}, true), right.merged({"who": "Captain"}, true), right.merged({"to": [NAN, 0.0]}, true),
			right.merged({"from": [0.0]}, true), right.merged({"from": null}, true), right.merged({"round": "1"}, true), "landed", {}]:
		assert_that(taken.call(wrong)).override_failure_message(str(wrong)).is_null()
	assert_that(taken.call(right, 2, null, 2)).is_null()   # a refused mark of a later round
	assert_that(taken.call(right)).override_failure_message("the refused one stands in the way of the right one").is_equal(right)
