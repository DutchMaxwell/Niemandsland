extends GdUnitTestSuite
## Round-end core routing across all four seat types: solo, both-AI/arena, hotseat Automatic, and
## online Automatic (host + guest guard). Each seat routes plain-mission round end and round begin
## through NmlCore, releases every handle (including on the final round), and checks fixed
## expectations for objective owners, VP, vp_memo, battle-log lines, opener, and network
## broadcasts.
## Real: scenes/main.tscn, NmlCore, _solo_end_round, _solo_run_both_ai_game, _hotseat_end_round,
## terrain_overlay, battle_log. Constructed: minimal two-objective layouts and a transport stub for
## online rooms.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": [], "models": 3}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	SoloHarness.lesson_paused(_main, true)


func after_test() -> void:
	_end_session()
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	SoloController.mission_scoring = "end"
	SoloController.mission_markers = []
	SoloController.mission_vp = [0, 0]
	SoloController.mission_vp_memo = {}
	SoloController.mission_vp_flavour = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _clear_units() -> void:
	for u in _main.opr_army_manager.game_units.values():
		for m in (u as GameUnit).models:
			(m as ModelInstance).node.queue_free()
	_main.opr_army_manager.game_units.clear()


func _clear_game_over_layers() -> void:
	for child in _main.get_children():
		if child.name == "GameOverLayer":
			_main.remove_child(child)
			child.free()


func _fake_session(my_slot: int, host: bool) -> void:
	_end_session()
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn %d\n" % my_slot \
		+ "func _validate_rpc_ready(_context: String = \"\") -> bool:\n\treturn true\n" \
		+ "func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:\n" \
		+ "\tsent.append({\"m\": method, \"a\": args})\n" \
		+ "func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append({\"cmd\": type, \"a\": [payload, target_peer]})\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	_net = src.new()
	_net.is_host = host
	_net.army_manager = _main.opr_army_manager
	_main.network_manager = _net


func _end_session() -> void:
	if _main != null and _real_net != null:
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null


func _rpcs(kind: String) -> Array:
	var out: Array = []
	if _net == null:
		return out
	for e in _net.sent:
		if str((e as Dictionary).get("m", "")) == kind:
			out.append((e as Dictionary).get("a", []))
	return out


## Stage a deterministic two-objective board with every unit already activated so no activation step
## runs before round end: P1 holds Objective 1 (-4", 0), Objective 2 (+4", 0) is contested (both sides
## within 3", starts owned by P2 so it flips to neutral), and P1 also has an Ambush-locked unit near
## Objective 2 so lock reasons are exercised.
func _stage_board(round_no: int) -> Dictionary:
	_clear_units()
	_clear_game_over_layers()
	CoreActivation.reset_all(_main)
	RoundHarness.reset_round_state(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = round_no
	SoloController.mission_scoring = "round_vp"
	SoloController.mission_markers = []
	SoloController.mission_vp = [1, 2]
	SoloController.mission_vp_memo = {}
	SoloController.mission_vp_flavour = {}
	var p1_seizer: GameUnit = ParityTable._make_unit(_main, SIDE.merged(
		{"player": 1, "name": "P1Seizer", "x_in": -4.0}), RIFLE)
	var p1_contest: GameUnit = ParityTable._make_unit(_main, SIDE.merged(
		{"player": 1, "name": "P1Contest", "x_in": 3.0}), RIFLE)
	var p1_ambush: GameUnit = ParityTable._make_unit(_main, SIDE.merged(
		{"player": 1, "name": "P1Ambush", "x_in": 4.2}), RIFLE)
	p1_ambush.unit_properties["ambush_arrived_round"] = round_no
	var p2_hold: GameUnit = ParityTable._make_unit(_main, SIDE.merged(
		{"player": 2, "name": "P2Hold", "x_in": 5.0}), RIFLE)
	for u in [p1_seizer, p1_contest, p1_ambush, p2_hold]:
		(u as GameUnit).activate(round_no)
	_main.terrain_overlay.update_objectives([Vector3(-4.0 * INCH, 0.0, 0.0), Vector3(4.0 * INCH, 0.0, 0.0)], [0, 2])
	return {"p2": p2_hold}


func _count_lines(lines: Array, exact: String) -> int:
	var n := 0
	for l in lines:
		if str(l).ends_with("|" + exact):
			n += 1
	return n


func _run_solo(round_no: int) -> Dictionary:
	_end_session()
	RoundHarness.clear_controller(_main)
	_stage_board(round_no)
	SoloHarness.start(_main, [2], 1)
	_main.solo_controller.game_rounds = 4
	RoundHarness.set_ai_took_last(_main, true)   # human opens next round: no AI pump
	var lines: Array = []
	var on_entry := func(e: Dictionary) -> void: lines.append("%d|%s" % [int(e["category"]), str(e["text"])])
	_main.battle_log.entry_added.connect(on_entry)
	await RoundHarness.end_solo_round(_main)
	_main.battle_log.entry_added.disconnect(on_entry)
	return {
		"owners": _main.terrain_overlay.get_objective_owners(),
		"vp": SoloController.mission_vp.duplicate(),
		"memo": SoloController.mission_vp_memo.duplicate(),
		"lines": lines,
		"round": _main.opr_army_manager.current_round,
		"finished": RoundHarness.is_game_finished(_main),
		"core_used": RoundHarness.core_header_done(_main),
		"handles": RoundHarness.core_live_handles(_main),
	}


func _run_both_ai(round_no: int) -> Dictionary:
	_end_session()
	RoundHarness.clear_controller(_main)
	_stage_board(round_no)
	_main.set_both_ai(true)
	SoloHarness.controller(_main)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	_main.solo_controller.game_rounds = 4
	if round_no < 4:
		_main.solo_round_done = func(_done_round: int) -> void:
			RoundHarness.set_game_finished(_main, true)
	var lines: Array = []
	var on_entry := func(e: Dictionary) -> void: lines.append("%d|%s" % [int(e["category"]), str(e["text"])])
	_main.battle_log.entry_added.connect(on_entry)
	await RoundHarness.run_both_ai(_main, 1)
	_main.battle_log.entry_added.disconnect(on_entry)
	return {
		"owners": _main.terrain_overlay.get_objective_owners(),
		"vp": SoloController.mission_vp.duplicate(),
		"memo": SoloController.mission_vp_memo.duplicate(),
		"lines": lines,
		"round": _main.opr_army_manager.current_round,
		"finished": RoundHarness.is_game_finished(_main),
		"core_used": RoundHarness.core_header_done(_main),
		"handles": RoundHarness.core_live_handles(_main),
	}


func _run_hotseat(round_no: int, with_controller: bool) -> Dictionary:
	_end_session()
	RoundHarness.clear_controller(_main)
	var units := _stage_board(round_no)
	var p2: GameUnit = units["p2"]
	p2.reset_activation()
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	if with_controller:
		SoloHarness.controller(_main)
		_main.solo_controller.game_rounds = 4
	await _main.hotseat_record_activation(1)   # P1 ends its last unit -> hands turn to P2
	var lines: Array = []
	var on_entry := func(e: Dictionary) -> void: lines.append("%d|%s" % [int(e["category"]), str(e["text"])])
	_main.battle_log.entry_added.connect(on_entry)
	p2.activate(round_no)
	await _main.hotseat_record_activation(2)   # P2 took the round's last activation -> P1 opens next
	_main.battle_log.entry_added.disconnect(on_entry)
	return {
		"owners": _main.terrain_overlay.get_objective_owners(),
		"vp": SoloController.mission_vp.duplicate(),
		"memo": SoloController.mission_vp_memo.duplicate(),
		"lines": lines,
		"round": _main.opr_army_manager.current_round,
		"opener": RoundHarness.hotseat_side_on_turn(_main),
		"finished": RoundHarness.is_game_finished(_main),
		"alternation": RoundHarness.is_alternation_active(_main),
		"core_used": RoundHarness.core_header_done(_main),
		"handles": RoundHarness.core_live_handles(_main),
	}


func _run_online(round_no: int, host: bool, with_controller: bool) -> Dictionary:
	RoundHarness.clear_controller(_main)
	var units := _stage_board(round_no)
	var p2: GameUnit = units["p2"]
	p2.reset_activation()
	_fake_session(1 if host else 2, host)
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	if with_controller:
		SoloHarness.controller(_main)
		_main.solo_controller.game_rounds = 4
	await _main.hotseat_record_activation(1)   # P1 ends its last unit -> hands turn to P2
	_net.sent.clear()
	var lines: Array = []
	var on_entry := func(e: Dictionary) -> void: lines.append("%d|%s" % [int(e["category"]), str(e["text"])])
	_main.battle_log.entry_added.connect(on_entry)
	p2.activate(round_no)
	await _main.hotseat_record_activation(2)
	_main.battle_log.entry_added.disconnect(on_entry)
	var out := {
		"owners": _main.terrain_overlay.get_objective_owners(),
		"vp": SoloController.mission_vp.duplicate(),
		"memo": SoloController.mission_vp_memo.duplicate(),
		"lines": lines,
		"round": _main.opr_army_manager.current_round,
		"opener": RoundHarness.hotseat_side_on_turn(_main),
		"finished": RoundHarness.is_game_finished(_main),
		"alternation": RoundHarness.is_alternation_active(_main),
		"core_used": RoundHarness.core_header_done(_main),
		"handles": RoundHarness.core_live_handles(_main),
		"rpc_owners": _rpcs("sync_objective_owner"),
		"rpc_advance": _rpcs("sync_round_advance"),
		"rpc_turn": _rpcs("sync_turn_state"),
	}
	_end_session()
	return out


## P1 alone seizes the first marker. The second is contested even without the locked arrival.
## From [1, 2] that adds one point to P1, plus the majority bonus in the last round.
func _assert_round(seat: String, round_no: int, got: Dictionary) -> void:
	var last := round_no == 4
	# Snapshot pin: log wording read from the rules core on main (docs/adr/0005-snapshot-pins.md).
	var lines := [
		"0|Objective 1 seized by P1",
		"0|Objective 2 contested — goes neutral — P1Ambush arrived from Ambush this round and cannot seize or contest (GF 3.6)",
		"0|Mission VP after round %d: P1 %d — P2 2" % [round_no, 3 if last else 2],
	]
	if last:
		lines.append("0|=== GAME OVER — 4 rounds played ===")
		match seat:
			"solo":
				lines.append_array(["0|Objectives — you: 1 · NACHTMAHR: 0 · neutral: 1",
					"0|Mission VP (decides) — you: 3 · NACHTMAHR: 2", "0|You win — NACHTMAHR yields."])
			"both_ai":
				lines.append_array(["0|Objectives — P2: 0 · P1: 1 · neutral: 1",
					"0|Mission VP (decides) — P2: 2 · P1: 3", "0|P1 wins"])
			_:
				lines.append_array(["0|Objectives — P1: 1 · P2: 0 · neutral: 1",
					"0|Mission VP (decides) — P1: 3 · P2: 2", "0|P1 wins"])
	else:
		lines.append_array(["0|— Round 2 —", "0|Round 2 begins"])
	# The arena callback stops the game after one round even when the mission continues.
	var want := {"owners": [1, 0], "vp": [3 if last else 2, 2], "memo": {}, "lines": lines,
		"round": 4 if last else 2, "finished": last or seat == "both_ai"}
	if seat in ["hotseat", "online"]:
		want["opener"] = 1
		want["alternation"] = false
	if seat == "online":
		want["rpc_owners"] = [[0, 1], [1, 0]]
		want["rpc_advance"] = [] if last else [[]]
		want["rpc_turn"] = [] if last else [[1]]
	for key in want:
		assert_that(got[key]).override_failure_message("%s r%d %s: got %s, expected %s" % [
			seat, round_no, key, got[key], want[key]]).is_equal(want[key])


func test_solo_round_end_routes_through_core_and_matches_the_board(timeout := 120000) -> void:
	for round_no in [1, 4]:
		var core := await _run_solo(round_no)
		assert_bool(bool(core["core_used"])).override_failure_message(
			"solo round %d did not route through NmlCore" % round_no).is_true()
		assert_int(int(core["handles"])).override_failure_message(
			"solo round %d leaked core handle(s)" % round_no).is_equal(0)
		_assert_round("solo", round_no, core)
		if round_no == 1:
			assert_int(_count_lines(core["lines"], "Round 2 begins")).is_equal(1)
	await E2EBoot.settle(get_tree())


func test_both_ai_round_end_routes_through_core_and_matches_the_board(timeout := 120000) -> void:
	for round_no in [1, 4]:
		var core := await _run_both_ai(round_no)
		assert_bool(bool(core["core_used"])).override_failure_message(
			"both-AI round %d bypassed NmlCore" % round_no).is_true()
		assert_int(int(core["handles"])).override_failure_message(
			"both-AI round %d leaked core handle(s)" % round_no).is_equal(0)
		_assert_round("both_ai", round_no, core)
		if round_no == 1:
			assert_int(_count_lines(core["lines"], "Round 2 begins")).is_equal(1)
		else:
			assert_array(core["vp"]).is_equal([3, 2])   # round VP + end-of-game majority bonus
	await E2EBoot.settle(get_tree())


func test_hotseat_round_end_routes_through_core_and_matches_the_board(timeout := 120000) -> void:
	# Zero prior attacks (solo_controller starts null): core round end still builds the geometry
	# controller, seizes objectives, books VP, advances the round, and keeps AI alternation off.
	var fresh := await _run_hotseat(1, false)
	assert_bool(bool(fresh["core_used"])).override_failure_message(
		"hotseat round 1 without prior controller bypassed NmlCore").is_true()
	assert_int(int(fresh["handles"])).override_failure_message(
		"hotseat round 1 leaked core handle(s)").is_equal(0)
	assert_bool(bool(fresh["alternation"])).override_failure_message(
		"hotseat round end must not arm AI alternation").is_false()
	assert_array(fresh["owners"]).is_equal([1, 0])
	assert_array(fresh["vp"]).is_equal([2, 2])
	assert_int(int(fresh["round"])).is_equal(2)
	assert_int(int(fresh["opener"])).is_equal(1)
	assert_int(_count_lines(fresh["lines"], "Round 2 begins")).is_equal(1)

	for round_no in [1, 4]:
		var core := await _run_hotseat(round_no, true)
		assert_bool(bool(core["core_used"])).override_failure_message(
			"hotseat round %d bypassed NmlCore" % round_no).is_true()
		assert_int(int(core["handles"])).override_failure_message(
			"hotseat round %d leaked core handle(s)" % round_no).is_equal(0)
		_assert_round("hotseat", round_no, core)
	await E2EBoot.settle(get_tree())


func test_online_automatic_host_round_end_routes_through_core_and_broadcasts(timeout := 120000) -> void:
	# Host with no prior controller (zero attacks in round 1).
	var fresh := await _run_online(1, true, false)
	assert_bool(bool(fresh["core_used"])).override_failure_message(
		"online Automatic host round 1 without prior controller bypassed NmlCore").is_true()
	assert_int(int(fresh["handles"])).override_failure_message(
		"online Automatic host round 1 leaked core handle(s)").is_equal(0)
	assert_bool(bool(fresh["alternation"])).is_false()
	assert_array(fresh["owners"]).is_equal([1, 0])
	assert_array(fresh["rpc_owners"]).is_equal([[0, 1], [1, 0]])
	assert_int((fresh["rpc_advance"] as Array).size()).is_equal(1)
	assert_array(fresh["rpc_turn"]).is_equal([[1]])
	assert_int(_count_lines(fresh["lines"], "Round 2 begins")).is_equal(1)

	for round_no in [1, 4]:
		var core := await _run_online(round_no, true, true)
		assert_bool(bool(core["core_used"])).override_failure_message(
			"online Automatic host round %d bypassed NmlCore" % round_no).is_true()
		assert_int(int(core["handles"])).override_failure_message(
			"online Automatic host round %d leaked core handle(s)" % round_no).is_equal(0)
		_assert_round("online", round_no, core)

	# Guest never advances or runs round end locally.
	var guest := await _run_online(1, false, false)
	assert_bool(bool(guest["core_used"])).is_false()
	assert_int(int(guest["round"])).is_equal(1)
	assert_array(guest["rpc_owners"]).is_empty()
	assert_array(guest["rpc_advance"]).is_empty()
	await E2EBoot.settle(get_tree())


func _assert_mixed_expired(seat: String, unit: GameUnit) -> void:
	assert_array(RoundSpellHelper.spell_names_of(_main, unit)) \
		.override_failure_message("%s: round buff must expire while once and game survive" % seat) \
		.is_equal(["Once Buff", "Precision Target"])
	assert_array(RoundSpellHelper.token_names_of(_main, unit)) \
		.override_failure_message("%s: round token must expire while once token survives" % seat) \
		.is_equal(["Once Buff"])
	assert_bool((unit.unit_properties.get("special_rules", []) as Array).has("Poison (spell)")).is_false()
	assert_bool((unit.unit_properties.get("special_rules", []) as Array).has("Shred (spell)")).is_true()
	assert_bool(unit.unit_properties.has("spell_range_mod")).is_false()
	assert_bool(unit.unit_properties.has("spell_move_mod")).is_true()
	assert_int(RoundHarness.core_live_handles(_main)) \
		.override_failure_message("%s: leaked core handle(s)" % seat).is_equal(0)


func test_all_four_seats_expire_round_spell_records_and_keep_once_and_game(timeout := 120000) -> void:
	CoreActivation._env = 1
	# 1. Solo
	_end_session()
	RoundHarness.clear_controller(_main)
	var u_solo: GameUnit = _stage_board(1)["p2"]
	SoloHarness.start(_main, [2], 1)
	_main.solo_controller.game_rounds = 4
	RoundHarness.set_ai_took_last(_main, true)
	RoundSpellHelper.place_mixed_records(_main, u_solo)
	await RoundHarness.end_solo_round(_main)
	_assert_mixed_expired("solo", u_solo)
	# 2. Both-AI / Arena
	_end_session()
	RoundHarness.clear_controller(_main)
	var u_ai: GameUnit = _stage_board(1)["p2"]
	_main.set_both_ai(true)
	SoloHarness.controller(_main)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	_main.solo_controller.game_rounds = 4
	_main.solo_round_done = func(_done_round: int) -> void:
		RoundHarness.set_game_finished(_main, true)
	RoundSpellHelper.place_mixed_records(_main, u_ai)
	await RoundHarness.run_both_ai(_main, 1)
	_assert_mixed_expired("both-AI", u_ai)
	# 3. Hotseat Automatic
	_end_session()
	RoundHarness.clear_controller(_main)
	var u_hot: GameUnit = _stage_board(1)["p2"]
	u_hot.reset_activation()
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	await _main.hotseat_record_activation(1)
	RoundSpellHelper.place_mixed_records(_main, u_hot)
	u_hot.activate(1)
	await _main.hotseat_record_activation(2)
	_assert_mixed_expired("hotseat", u_hot)
	# 4. Online Automatic (host)
	RoundHarness.clear_controller(_main)
	var u_net: GameUnit = _stage_board(1)["p2"]
	u_net.reset_activation()
	_fake_session(1, true)
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	await _main.hotseat_record_activation(1)
	RoundSpellHelper.place_mixed_records(_main, u_net)
	u_net.activate(1)
	await _main.hotseat_record_activation(2)
	_assert_mixed_expired("online host", u_net)
	_end_session()
	await E2EBoot.settle(get_tree())
