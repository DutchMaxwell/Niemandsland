extends GdUnitTestSuite
## A guest resolves an action. Replay its frames on a peer without the local writes, then rejoin
## from that peer's same-round full state. Only the transport is fake.

var t: SkirmishTable


func after_test() -> void:
	if t != null:
		t.teardown()


func _online(coop: bool) -> void:
	t = await SkirmishTable.boot(self, "O", not coop)
	if coop:
		SoloHarness.start(t.main, [2], 1)
	t.net.is_host = false


func _replay(u: GameUnit, keys: Array) -> Array:
	return t.net.replay_on_host(u, keys)


func _rejoin(u: GameUnit) -> void:
	var state: Dictionary = JSON.parse_string(JSON.stringify(t.main.save_manager.serialize_game_state()))
	t.main.opr_army_manager.rule_state = state.game_state.rule_state
	t.net.is_host = false
	for row in state.game_units:
		if row.unit_id == u.unit_id:
			u.unit_properties = GameUnit.from_dict(row).unit_properties
			return
	fail("The host snapshot omitted the unit")


func _carrier(rule: String, slot := 1) -> GameUnit:
	var u := t.unit("gf", slot, "Runner", 1, 3, 0, 0, {}, [rule])
	u.unit_properties["faction_folder"] = "custodian_brothers"
	return u


func test_a_charged_unit_keeps_its_step_when_the_owner_acts(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := _carrier("Hit & Run Fighter", 2)
	u.unit_properties["faction_folder"] = "orc_marauders"
	t.unit("gf", 1, "Attacker", 1, 3, 10, 0)
	var row := {"unit": u.unit_id, "unknown": false, "shaken": false, "alive": 1,
		"stamps": {"hit_and_run_round": 1, "moved_round": 1}}
	CoreActivation.land_delta(t.main, [row], [], {})
	CoreActivation.land_delta(t.main, [row], [], {})
	assert_int(u.unit_properties.hit_and_run_round).is_equal(1)
	assert_array(_replay(u, ["hit_and_run_round"])).is_equal(["hit_and_run_round"])
	assert_bool(CoreActivation.hit_and_run(t.main.solo_controller, u, false)).is_false()
	_rejoin(u)
	assert_int(int(u.unit_properties.get("hit_and_run_round", -1))).is_equal(1)


func test_post_shot_drag_is_spent_across_tables(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := _carrier("Hit & Run Shooter")
	t.unit("gf", 1, "Waiting", 1, 3, -16, 10)   # keeps the round open when the computer has replied
	var foe := t.unit("gf", 2, "Enemy", 1, 18, 4, 0)   # on the table before the Start: the core shoots at the board it took there
	assert_bool(await t.start(u)).is_true()
	await t.shoot(u, foe)
	assert_int(int(u.unit_properties.get("shot_round", -1))).override_failure_message("no shot: %s" % [t.lines]).is_equal(1)
	await t.walk(u, 0.0, 2.0, CoreActivation.CAP_ADVANCE)
	await t.end(u)
	assert_int(int(u.unit_properties.get("hit_and_run_round", -1))).is_equal(1)
	assert_array(_replay(u, ["hit_and_run_round"])).is_equal(["hit_and_run_round"])
	await RoundHarness.ai_reply_played(t.main)
	_rejoin(u)
	assert_bool(t.main.attacked_unit_drag_refused(u, 1.0)).is_true()
	assert_bool(RoundHarness.ai_wait_shown(t.main)).override_failure_message("held by the wait, not by the rule").is_false()


func test_end_cannot_reopen_dash_on_the_other_table(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := _carrier("Dash")
	var target := t.unit("gf", 2, "Target", 1, 3, 12, 0)
	assert_bool(CoreActivation.open_session(t.main, u)).is_true()
	u.unit_properties["shot_round"] = 1
	CoreActivation.last_target = target
	assert_bool(await CoreActivation.end(t.main, u)).is_true()
	assert_bool(CoreActivation.last_move_open(u)).is_true()
	assert_bool(await CoreActivation.end(t.main, u)).is_false()
	CoreActivation.close_session(t.main, u.unit_id)
	assert_array(_replay(u, ["dash_round"])).is_equal(["dash_round"])
	_rejoin(u)
	assert_bool(CoreActivation.open_session(t.main, u)).is_true()
	CoreActivation.last_target = target
	assert_bool(await CoreActivation.end(t.main, u)).is_false()
	assert_bool(CoreActivation.last_move_open(u)).is_false()


func test_core_dash_is_shared_once(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := _carrier("Dash")
	var row := {"unit": u.unit_id, "unknown": false, "shaken": false, "alive": 1,
		"stamps": {"dash_round": 1, "moved_round": 1}}
	CoreActivation.land_delta(t.main, [row], [], {})
	CoreActivation.land_delta(t.main, [row], [], {})
	assert_int(u.unit_properties.dash_round).is_equal(1)
	assert_array(_replay(u, ["dash_round"])).is_equal(["dash_round"])
	assert_int(int(u.unit_properties.get("dash_round", -1))).is_equal(1)


func test_automatic_steps_follow_the_computer_to_its_next_table(dash: bool, test_parameters := [[false], [true]]) -> void:
	await _online(true)
	var u := _carrier("Dash" if dash else "Hit & Run Shooter", 2)
	t.unit("gf", 1, "Target", 1, 3, 12, 0)
	u.unit_properties["shot_round"] = 1
	var sc: SoloController = t.main.solo_controller
	if dash:
		assert_dict(CoreActivation.dash_step(sc, u)).is_not_empty()
		assert_array(_replay(u, ["dash_round"])).is_equal(["dash_round"])
		assert_dict(CoreActivation.dash_step(sc, u)).is_empty()
	else:
		assert_bool(CoreActivation.hit_and_run(sc, u, true)).is_true()
		assert_array(_replay(u, ["hit_and_run_round"])).is_equal(["hit_and_run_round"])
		assert_bool(CoreActivation.hit_and_run(sc, u, true)).is_false()


func test_crossing_strike_on_a_human_drop(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var gun := {"name": "Cannon", "range_in": 24, "attacks": 2, "count": 1, "rules": ["Crossing Strike"]}
	var u := t.unit("gf", 1, "Flyer", 1, 3, 6, 0, gun)
	t.unit("gf", 2, "Target", 1, 3, 3, 0)
	var path := PackedVector2Array([Vector2.ZERO, Vector2.RIGHT * 6.0 * SkirmishTable.INCH])
	await CoreActivation.human_strafing(t.main, [{"node": u.models[0].node, "inches": 6.0, "path": path}])
	if not coop:
		assert_bool(u.unit_properties.has("strafe_round")).is_false()
		return
	assert_int(int(u.unit_properties.get("strafe_round", -1))).is_equal(1)
	assert_array(_replay(u, ["strafe_round"])).is_equal(["strafe_round"])
	_rejoin(u)
	var trails := [[Vector3.ZERO, Vector3.RIGHT * 6.0 * SkirmishTable.INCH]]
	assert_bool(CoreActivation.strafing_pick(t.main, u, trails).is_empty()).is_true()


func test_coordinate_pick_reaches_the_other_player(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	SoloHarness.instant(t.main, false)
	var leader := t.unit("gff", 1, "Leader", 1, 1, -6, 0, {}, ["Coordinate"])
	var friend := t.unit("gff", 1, "Scout", 1, 1, -2, 0, {}, ["Coordinate"])
	for u in [leader, friend]:
		u.unit_properties["faction_folder"] = "human_defense_force"
	var third := t.unit("gff", 1, "Third", 1, 1, 1, 0)
	t.unit("gff", 2, "Enemy", 1, 1, 12, 0)
	await t.prepare_pick(friend)
	await t.start(leader)
	t.end(leader)
	await t.runner.simulate_frames(3)
	assert_object(SoloHarness.targeting_unit(t.main)).is_same(leader)
	assert_bool(await SoloHarness.click_target(t.main, friend)).is_true()
	assert_bool(friend.was_activated_via_coordinate()).is_true()
	# The host validates this request before it grants the extra activation, and marks the unit itself: a guest's own word could come after Next Round.
	assert_bool(t.net.wire.any(func(f): return f.t == "coordinate_activation" and f.to == 1)).is_true()
	assert_array(_replay(friend, ["activated_via_coordinate"])).is_empty()
	if not coop:
		return
	friend.mark_activated_via_coordinate()   # the host's
	_rejoin(friend)
	assert_bool(friend.was_activated_via_coordinate()).is_true()
	assert_str(SoloController.coordinate_refusal(true, friend.was_activated_via_coordinate(), 1)).is_equal("chain")
	SoloHarness.hold_ai_reply(t.main)
	await SoloHarness.human_activation(t.main, third)
	assert_bool(friend.was_activated_via_coordinate()).is_false()
	friend.mark_activated_via_coordinate()   # the peer still has the hand-off
	assert_array(t.net.replay_on_host(friend, ["activated_via_coordinate"], true)).is_equal(["activated_via_coordinate"])
	assert_bool(friend.was_activated_via_coordinate()).is_false()


func _agent(slot: int, x_in: float) -> GameUnit:
	var u := t.unit("gff", slot, "Agent %d" % int(x_in), 1, 3, x_in, 0, {}, ["Inquisitorial Agent"])
	u.unit_properties["faction_folder"] = "human_inquisition"
	u.is_activated = true
	return u


func test_second_wind_cap_follows_the_army(coop: bool, slot: int,
		test_parameters := [[false, 1], [true, 1], [true, 2]]) -> void:
	await _online(coop)
	t.net.is_host = true
	var a := _agent(slot, -4)
	var b := _agent(slot, 4)
	a.unit_properties["shot_round"] = 1
	a.mark_activated_via_coordinate()
	var sc: SoloController = t.main.solo_controller
	assert_int(sc.second_wind_eligible(slot).size()).is_equal(2)
	if slot == 1:
		t.main.solo_begin_second_wind(a)
		var card := t.main.get_node_or_null(SecondWindPrompt.CARD_NAME) as PromptCard
		assert_object(card).is_not_null()
		if card == null:
			return
		card.ok_button.pressed.emit()
		await t.runner.simulate_frames(3)
	else:
		assert_str(sc.spend_second_wind(a)).is_not_empty()
	assert_bool(a.is_activated).is_false()
	var spends := t.net.wire.filter(func(f): return f.t == "second_wind_spent").duplicate(true)
	assert_int(spends.size()).is_equal(1)
	t.main.opr_army_manager.rule_state.erase("second_wind_round_uses")
	a.unit_properties.erase("second_wind_used")
	a.unit_properties["shot_round"] = 1
	a.mark_activated_via_coordinate()
	var keys := ["second_wind_used", "shot_round", "activated_via_coordinate"]
	var sent := t.net.replay_on_host(a, keys, true)
	keys.sort()
	sent.sort()
	assert_array(sent).is_equal(keys)
	assert_bool(a.unit_properties.has("shot_round")).is_false()
	assert_bool(a.was_activated_via_coordinate()).is_false()
	t.net.is_host = false
	a.is_activated = true
	a.is_fatigued = true
	for f in spends:
		t.net.command_received.emit(f.t, f.p, 1)
		assert_bool(a.is_activated).is_false()
		assert_bool(a.is_fatigued).is_false()
		if coop:
			a.is_activated = true   # already finished the extra activation before a duplicate arrived
			t.net.command_received.emit(f.t, f.p, 1)
			assert_bool(a.is_activated).is_true()
	assert_bool(a.unit_properties.get("second_wind_used", false)).is_true()
	assert_bool(sc.second_wind_eligible(slot).is_empty()).is_true()
	_rejoin(a)
	assert_int(SoloController.second_wind_uses(t.main.opr_army_manager.rule_state, 1, slot, 2)).is_equal(1)
	assert_str(sc.spend_second_wind(b)).is_empty()
	t.main.opr_army_manager.current_round = 2
	if coop:
		for f in spends:
			t.net.command_received.emit(f.t, f.p, 1)
	assert_str(sc.spend_second_wind(b)).is_not_empty()


func test_pass_follows_the_passer(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := _carrier("Delayed Action")
	SoloHarness.settle_pass(t.main, 1, u)
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_true()
	var key := SoloController.DELAYED_ACTION_STAMP
	assert_array(_replay(u, [key])).is_equal([key])
	_rejoin(u)
	assert_bool(SoloController.delayed_action_used_this_round(u, 1)).is_true()


func test_attack_picks_and_stamps_follow_the_actor(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := _carrier("Versatile Attack")
	var row := {"unit": u.unit_id, "unknown": false, "shaken": false, "alive": 1,
		"versatile_pick_mode": 2, "stamps": {"versatile_pick_round": 1, "spot_round": 1,
		"vs_mark_round": 1, "piercing_spot_round": 1, "reckless_rolled_round": 1}}
	t.land_beats(u, row)
	t.land_beats(u, row)
	var keys := ["versatile_pick", "versatile_pick_round", "spotted_round", "vs_mark_round",
		"piercing_spot_round", "reckless_rolled_round"]
	for key in keys:
		assert_bool(u.unit_properties.has(key)).is_true()
	var sent := _replay(u, keys)
	sent.sort()
	keys.sort()
	assert_array(sent).is_equal(keys)
	_rejoin(u)
	for key in keys:
		if key == "versatile_pick":
			assert_dict(u.unit_properties.get(key, {})).is_equal({"hit_mod": 0.0, "ap": 1.0})
		else:
			assert_int(int(u.unit_properties.get(key, -1))).is_equal(1)


func test_shot_closes_the_other_players_move(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	if coop:
		RoundHarness.hold_ai_reply_from(t.main, t.main.radial_menu_controller.activation_committed)
	var u := t.unit("gff", 1, "Agent", 1, 3, -4, 0)
	t.unit("gff", 1, "Waiting", 1, 3, -16, 10)
	var foe := t.unit("gff", 2, "Enemy", 1, 18, 4, 0)
	foe.is_activated = true
	assert_bool(await t.start(u)).is_true()
	await t.shoot(u, foe)
	assert_int(int(u.unit_properties.get("shot_round", -1))).is_equal(1)
	assert_array(_replay(u, ["shot_round"])).is_equal(["shot_round"])
	_rejoin(u)
	if coop:
		SoloHarness.hold_ai_reply(t.main, false)
	assert_bool(t.main.attacked_unit_drag_refused(u, 1.0)).is_true()
	assert_bool(RoundHarness.ai_wait_shown(t.main)).override_failure_message("held by the wait, not by the rule").is_false()


func _fallen_bot(coop := false) -> GameUnit:
	await _online(coop)
	var u := t.unit("gf", 1, "Bots", 2, 1, 0, 0, {}, ["Reanimation"])
	var dead := u.models[1] as ModelInstance
	dead.wounds_current = 0
	dead.is_alive = false
	assert_bool(SkirmishTable.next_dice(t.main, [6])).is_true()
	t.net.wire.clear()
	return u


func _assert_one_return(u: GameUnit) -> void:
	assert_bool(u.models[1].is_alive).is_true()
	assert_int(int(u.unit_properties.get("reanimated_round", -1))).is_equal(1)
	assert_int(int(u.unit_properties.get("activation_started_round", -1))).is_equal(1)
	var sent := t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_reanimation")
	assert_array(sent).has_size(1)
	if not sent.is_empty():
		assert_int(sent[0].p.a[1]).is_equal(1)


func test_the_partner_advances_the_round_during_the_guests_roll() -> void:
	var u := await _fallen_bot(true)
	t.main.dice_roller_control.roll_started.connect(func() -> void: t.net.sync_round_advance(false), CONNECT_ONE_SHOT)
	await t.main.radial_menu_controller.card_start_activation(u)
	assert_int(t.main.opr_army_manager.current_round).is_equal(2)
	assert_bool(u.models[1].is_alive).is_false()
	assert_int(u.models[1].wounds_current).is_zero()
	assert_bool(u.unit_properties.has("reanimated_round")).is_false()
	assert_bool(u.unit_properties.has("activation_started_round")).is_false()
	assert_bool(CoreActivation.start_running(t.main, u)).is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	assert_bool(t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_reanimation")).is_false()
	assert_int(t.count("Bots cannot finish its activation start because the round changed")).is_equal(1)


func test_a_guest_losing_the_link_during_the_roll_can_start_again() -> void:
	var u := await _fallen_bot()
	t.main.dice_roller_control.roll_started.connect(func() -> void: t.net.active = false, CONNECT_ONE_SHOT)
	await t.main.begin_activation(u)
	assert_bool(t.net.active).is_false()
	assert_bool(u.models[1].is_alive).is_false()
	assert_int(u.models[1].wounds_current).is_zero()
	assert_bool(u.unit_properties.has("reanimated_round")).is_false()
	assert_bool(u.unit_properties.has("activation_started_round")).is_false()
	assert_bool(CoreActivation.start_running(t.main, u)).is_false()

	t.net.active = true
	assert_bool(SkirmishTable.next_dice(t.main, [6])).is_true()
	assert_bool(await t.main.begin_activation(u)).is_true()
	_assert_one_return(u)


func test_reanimation_travels_with_the_unit(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := t.unit("gf", 1, "Bots", 2, 1, 0, 0, {}, ["Reanimation"])
	var dead := u.models[1] as ModelInstance
	dead.wounds_current = 0
	dead.is_alive = false
	dead.node.set_meta("network_id", 4242)
	dead.node.global_position += Vector3.RIGHT
	var parked := dead.node.global_position
	assert_bool(SkirmishTable.next_dice(t.main, [6])).is_true()
	t.net.wire.clear()
	await t.main.begin_activation(u)
	assert_bool(dead.is_alive).is_true()
	var returned := dead.node.global_position
	assert_bool(returned.is_equal_approx(parked)).is_false()
	var frames := t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m in ["sync_unit_property", "sync_model_wounds", "move_object_networked", "sync_reanimation"])

	# On the host the line drops just after the first write to the unit.
	u.unit_properties.erase("reanimated_round")
	u.unit_properties.erase("activation_started_round")
	dead.wounds_current = 0
	dead.is_alive = false
	dead.node.global_position = parked
	t.net.is_host = true
	t.net.peer_to_slot[2] = 1
	assert_array(frames).has_size(1)
	if frames.is_empty():
		return
	t.net._on_raw_command(2, MPCommand.encode("rpc", 1, frames[0].p, frames[0].n))
	assert_int(int(u.unit_properties.get("reanimated_round", -1))).is_equal(1)
	assert_int(u.get_alive_count()).is_equal(2)
	assert_int(dead.wounds_current).is_equal(1)
	assert_bool(dead.node.global_position.is_equal_approx(returned)).is_true()
	_rejoin(u)
	assert_int(int(u.unit_properties.get("reanimated_round", -1))).is_equal(1)
	assert_int(int(u.unit_properties.get("activation_started_round", -1))).is_equal(1)


func test_disembark_blocks_the_return_on_the_peer(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var truck := t.unit("gf", 1, "Truck", 1, 3, 0, 0, {}, ["Transport(6)"])
	var u := t.unit("gf", 1, "Riders", 1, 1, 1.6, 0)
	assert_bool(t.main.opr_army_manager.set_unit_embarked(u, truck, true)).is_true()
	t.disembark(u)
	assert_int(int(u.unit_properties.get("disembarked_round", -1))).is_equal(1)
	assert_array(_replay(u, ["disembarked_round"])).is_equal(["disembarked_round"])
	_rejoin(u)
	assert_int(int(u.unit_properties.get("disembarked_round", -1))).is_equal(1)


func test_cancel_restores_the_previous_reanimation_stamp(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := _carrier("Reanimation")
	var before: Variant = 0 if coop else null
	u.unit_properties["reanimated_round"] = 1   # the start runs before the session opens
	assert_bool(CoreActivation.open_session(t.main, u, before)).is_true()
	CoreActivation.cancel(t.main, u)
	assert_bool(u.unit_properties.get("reanimated_round") == before).is_true()
	u.unit_properties["reanimated_round"] = 1
	assert_array(t.net.replay_on_host(u, ["reanimated_round"], true)).is_equal(["reanimated_round"])
	assert_bool(u.unit_properties.get("reanimated_round") == before).is_true()


func test_activation_undo_clears_the_coordinate_mark_on_the_peer(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	var u := _carrier("Coordinate")
	u.activate(1, true)
	t.net.sync_unit_activation(u.unit_id, true, 1)
	assert_bool(u.was_activated_via_coordinate()).is_true()
	t.net.sync_unit_activation(u.unit_id, false, 0)
	assert_bool(u.is_activated).is_false()
	assert_bool(u.was_activated_via_coordinate()).is_false()


func test_second_activation_frees_both_spell_drain_marks(coop: bool, test_parameters := [[false], [true]]) -> void:
	await _online(coop)
	t.net.is_host = not coop
	var host := _agent(1, -4)
	var hero := _agent(1, -3)
	_agent(1, 4)
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	for u: GameUnit in [host, hero]:
		u.unit_properties["vs_mark_round"] = 1
	assert_str(t.main.solo_controller.spend_second_wind(host)).is_not_empty()
	var frames := t.net.wire.duplicate(true)
	for u: GameUnit in [host, hero]:
		assert_bool(u.unit_properties.has("vs_mark_round")).is_false()
		u.unit_properties["vs_mark_round"] = 1   # the peer already used the first activation
		t.net.wire.assign(frames)
		assert_array(t.net.replay_on_host(u, ["vs_mark_round"], true)).is_equal(["vs_mark_round"])
		assert_bool(u.unit_properties.has("vs_mark_round")).is_false()


func test_guest_full_strength_start_survives_host_save_and_rejoin() -> void:
	await _online(false)
	var u := t.unit("gf", 1, "Bots", 1, 3, 0, 0, {}, ["Reanimation"])
	await t.main.begin_activation(u)
	var marks := ["activation_started_round"]
	assert_array(_replay(u, marks)).is_equal(marks)
	u.models[0].wounds_current = 2
	_rejoin(u)
	assert_bool(await t.main.begin_activation(u)).is_false()
	t.main.opr_army_manager.current_round += 1
	assert_bool(await t.main.begin_activation(u)).is_true()
