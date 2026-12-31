class_name RoundHarness
## Test facade for round-end e2e suites across all seat types (solo, both-AI, hotseat Automatic,
## online Automatic), keeping direct accesses to main.gd privates inside test/support/.


## Holds the AI seat's reply back from the next `moment` on, a signal with one argument:
## `activation_committed` (the player's activation) or `round_advanced`. Until then the player can
## act; while the AI acts the table takes no action of the player.
static func hold_ai_reply_from(main: Node, moment: Signal) -> void:
	moment.connect(
		func(_what: Variant) -> void: main._solo_ai_busy = true, CONNECT_ONE_SHOT
	)


## Waits, as a player does, until the AI seat has played its reply; `limit_ms` at the most.
static func ai_reply_played(main: Node, limit_ms := 20000) -> void:
	var start := Time.get_ticks_msec()
	while main._solo_ai_busy and Time.get_ticks_msec() - start < limit_ms:
		await main.get_tree().process_frame


## Whether the last notice on screen tells the player to wait for the computer. A case that
## expects a refusal by a rule checks that it was not this one.
static func ai_wait_shown(main: Node) -> bool:
	var notice: Label = main._plain_toast as Label if is_instance_valid(main._plain_toast) else null
	return notice != null and notice.text.begins_with("Wait for the computer")


## Remove any existing SoloController on `main` so a test starts with either a null controller or a
## fresh core instance whose `_core_header_done` is false.
static func clear_controller(main: Node) -> void:
	if main.solo_controller != null:
		main.remove_child(main.solo_controller)
		main.solo_controller.free()
		main.solo_controller = null


static func reset_round_state(main: Node) -> void:
	main._hotseat_turn = null
	main._solo_both_ai = false
	main._solo_game_finished = false
	main._solo_ai_took_last_activation = false
	main._solo_pending_replies = 0
	main.solo_round_done = Callable()


static func set_ai_took_last(main: Node, took_last: bool) -> void:
	main._solo_ai_took_last_activation = took_last


static func finish_match(main: Node) -> void:
	main._finish_match_once()


static func set_game_finished(main: Node, finished: bool) -> void:
	main._solo_game_finished = finished


static func is_game_finished(main: Node) -> bool:
	return bool(main._solo_game_finished)


## The host's tick on a computer seat of the Solo panel.
static func set_ai_seat(main: Node, pressed: bool, slot: int) -> void:
	main._on_solo_ai_toggled(pressed, slot)


static func is_alternation_active(main: Node) -> bool:
	return bool(main._solo_alternation_active())


## The solo round-end check, as the alternation runs it after an activation (it may wait on a prompt).
static func network_command(main: Node, type: String, payload: Dictionary, from_peer: int) -> void:
	main._on_network_command(type, payload, from_peer)


static func set_online_wait_bound(main: Node, seconds: float) -> void:
	main._ambush_turn_timeout_s = seconds


static func remote_round_advanced(main: Node) -> void:
	main._on_remote_round_advanced()


static func peer_session_ended(main: Node, peer: int) -> void:
	main._on_peer_session_ended(peer, main._peer_display_name(peer))


## The table setup's Cancel.
static func cancel_table_setup(main: Node) -> void:
	main._on_table_setup_cancelled()


## The way out of a lesson, on a table that holds one.
static func leave_lesson(main: Node) -> void:
	main._scenario_loader = ScenarioLoader.new()
	main._scenario_loader.setup(main.save_manager, null, null, main.opr_army_manager)
	main._leave_lesson()


## A player's move-through strike that has to wait for the dice on the tray.
static func strike_behind_the_dice(main: Node, moves: Array) -> void:
	main._solo_tray_busy = true
	await CoreActivation.human_strafing(main, moves)


static func turn_token(main: Node, slot: int) -> void:
	main._on_turn_state_received(slot)


## The host owns the token: set it locally, as the host does after an activation.
static func apply_turn_token(main: Node, slot: int) -> void:
	main._apply_turn_token(slot)


static func network_disconnected(main: Node) -> void:
	main._on_network_disconnected()


static func after_activation(main: Node) -> void:
	await main._solo_after_activation()


## What the other table sends reaches this one as in a room; `net` stands in for the connection.
static func hear_the_other_table(main: Node, net: Node) -> void:
	for door: Array in SkirmishTable.RECEIVE_DOORS + [["remote_unit_visibility_updated", "_on_remote_unit_visibility_updated"]]:
		if net.has_signal(door[0]) and main.has_method(door[1]):
			net.connect(door[0], Callable(main, door[1]))


static func hotseat_side_on_turn(main: Node) -> int:
	return int(main._hotseat_side_on_turn())


static func end_solo_round(main: Node) -> void:
	await main._solo_end_round()


static func run_both_ai(main: Node, first_opener := 1) -> void:
	await main._solo_run_both_ai_game(first_opener)


## One round of the both-AI driver; returns the side that acted last (next round's opener).
static func run_both_ai_round(main: Node, opener: int) -> int:
	return await main._solo_run_both_ai_round(opener)


static func core_header_done(main: Node) -> bool:
	return main.solo_controller != null and bool(main.solo_controller._core_header_done)


static func core_live_handles(main: Node) -> int:
	if main.solo_controller == null:
		return -1
	var core: Object = main.solo_controller._core_node_ready()
	return int(core.live_handles()) if core != null else -1


static func core_round_end(main: Node) -> int:
	return int(main._solo_core_round_end())


static func release_core_handle(main: Node, h: int) -> void:
	if h > 0 and main.solo_controller != null:
		var core: Object = main.solo_controller._core_node_ready()
		if core != null:
			core.release(h)


static func book_round_end(main: Node) -> int:
	var h := int(main._solo_core_round_end())
	if h == 0:
		push_error("RoundHarness.book_round_end: NmlCore refused round_end")
		assert(false, "RoundHarness.book_round_end: NmlCore refused round_end")
	release_core_handle(main, h)
	return h


## Evaluate objective seize on lightweight test unit dicts through `NmlCore.round_end`, returning
## `{"owners": Array[int], "changes": Array[{index, owner}]}`.
static func seize(unit_infos: Array, objectives: Array, owners: Array, markers: Array = []) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	core.set_repo_root(CoreAssets.root())
	var units := {}
	for idx in range(unit_infos.size()):
		var d := unit_infos[idx] as Dictionary
		var uid := str(d.get("unit_id", "u_%d" % idx))
		var pos_in: Array = d.get("positions", [])
		var pos_out: Array = []
		var radii_in: Array = d.get("radii", [])
		var radii_out: Array = []
		var wounds: Array = []
		for pi in range(pos_in.size()):
			var v := pos_in[pi] as Vector3
			pos_out.append([v.x, v.y, v.z])
			radii_out.append(float(radii_in[pi]) if pi < radii_in.size() else 0.0)
			wounds.append(1)
		units[uid] = {"player": int(d.get("player", 0)), "alive": pos_out.size(), "wounds": wounds,
			"radii": radii_out, "positions": pos_out, "in_cover": false, "shaken": bool(d.get("shaken", false)),
			"fatigued": false, "activated": false, "casts": 0, "morale_bonus": 0,
			"aircraft": bool(d.get("aircraft", false)), "dormant": false,
			"ambush_arrived_round": (1 if bool(d.get("ambush_locked", false)) else -1),
			"earliest_arrival_round": -1, "wound_frac": 0.0, "mods": {}, "mods_base": {},
			"bands": {"advance": 6.0, "rush": 12.0},
			"profile": {"unit_id": uid, "name": uid, "quality": 4, "defense": 4, "tough": 1,
				"wounds_max": wounds, "model_count": pos_out.size(), "caster_value": 0, "base_radius": 0.0,
				"game_system": "gf", "faction_folder": "test", "special_rules": [], "item_grants": [],
				"attached_hero_rules": [], "move_bands": {"advance": 6.0, "rush": 12.0}, "weapons": []}}
	var objs: Array = []
	for i in range(objectives.size()):
		var o := objectives[i] as Vector3
		objs.append({"pos": [o.x, o.y, o.z], "owner": int(owners[i]) if i < owners.size() else 0})
	var plain := {"round": 1, "rounds_total": 4, "scoring": "", "units": units, "objectives": objs}
	if not markers.is_empty():
		plain["markers_meta"] = markers
	var h := int(core.capture_plain(plain))
	if h == 0:
		push_error("RoundHarness.seize: capture_plain returned 0 (%s)" % str(core.last_error()))
		assert(false, "RoundHarness.seize: capture_plain returned 0")
		return {}
	var res: Dictionary = core.round_end(h, {})
	core.release(int(res.get("handle", 0)))
	core.release(h)
	if not res.has("handle") or not res.has("owners"):
		push_error("RoundHarness.seize: NmlCore.round_end refused (%s)" % [res])
		assert(false, "RoundHarness.seize: NmlCore.round_end refused")
		return {}
	var new_owners: Array = []
	var changes: Array = []
	var raw_owners: Array = res["owners"]
	for i in range(objectives.size()):
		var cur := int(owners[i]) if i < owners.size() else 0
		var nxt := int(raw_owners[i]) if i < raw_owners.size() else cur
		new_owners.append(nxt)
		if nxt != cur:
			changes.append({"index": i, "owner": nxt})
	return {"owners": new_owners, "changes": changes}


## Two players: `slot` took the last activation of the round, and nobody is on turn.
static func last_to_act(main: Node, slot: int) -> void:
	main._hotseat_turn = TwoHumanTurn.new()
	main._hotseat_turn.from_save([TwoHumanTurn.NONE, slot])


## The Next Round button read again, as after a change of the table's rules.
static func update_round_button(main: Node) -> void:
	main._update_round_button()

