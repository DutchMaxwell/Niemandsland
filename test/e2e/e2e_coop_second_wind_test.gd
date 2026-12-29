extends GdUnitTestSuite
## E2E proof for co-op C6c (Second Wind per owner):
## - P1 and P2 each field one Second Wind carrier; after P1 spends theirs, round close still offers P2
##   (both hotseat local and online co-op over second_wind_request to P2's peer).
## - Live step and planner both carry per-owner second_wind.by_player without folding P1 and P2 under side 1.
## - Non-co-op solo control keeps existing behavior unchanged.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RulesFacade := preload("res://test/support/coop_rules_facade.gd")
const P1_AT := Vector3(-0.30, 0.0, 0.20)
const P2_AT := Vector3(-0.10, 0.0, 0.20)
const P3_AT := Vector3(0.30, 0.0, -0.20)
const HOST_PEER := 1
const GUEST_PEER := 42
const AI_SLOT := 3


class FakeNet extends "res://scripts/network_manager.gd":
	var my_slot := 1
	var my_peer := HOST_PEER
	var active := false
	var sent: Array = []

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append([type, payload, target_peer])
		return true

	func _remote_call(_method: String, _args: Array, _target_peer: int = 0) -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _real_net: Node
var _fake: FakeNet
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_epoch_before = AiActRecorder.rules_epoch
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_fake = auto_free(FakeNet.new())
	_fake.is_host = true
	_fake.peer_to_slot = {HOST_PEER: 1, GUEST_PEER: 2}
	_fake.player_names = {HOST_PEER: "Host", GUEST_PEER: "Guest"}
	_fake.army_manager = _main.opr_army_manager
	_main.network_manager = _fake
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {AI_SLOT: true}
	_main.solo_coop_table = true
	SoloHarness.start(_main, [AI_SLOT], 1)
	SoloHarness.no_autosave(_main)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main)
	AiActRecorder.rules_epoch = 199


func after_test() -> void:
	if is_instance_valid(_main):
		SecondWindPrompt.close(_main)
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
	AiActRecorder.rules_epoch = _epoch_before
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _carrier(pid: int, uname: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, uname, [at, at + Vector3(0.03, 0.0, 0.0)])
	u.unit_properties["special_rules"] = ["Inquisitorial Agent"]
	u.unit_properties["faction_folder"] = "human_inquisition"
	u.is_activated = true
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _card() -> PromptCard:
	for n in _main.find_children("*", "CanvasLayer", true, false):
		if n is PromptCard and not n.is_queued_for_deletion():
			return n
	return null


func _press_unit(card: PromptCard, unit_name: String) -> bool:
	for b in card.find_children("*", "Button", true, false):
		if (b as Button).text.contains(unit_name):
			(b as Button).pressed.emit()
			return true
	return false


func test_p2_gets_closing_second_wind_offer_after_p1_uses_theirs(timeout := 120000) -> void:
	var p1 := _carrier(1, "P1 Agent", P1_AT)
	var p2 := _carrier(2, "P2 Agent", P2_AT)
	var _ai := E2EBoot.make_unit(_main, AI_SLOT, "P3 AI", [P3_AT])
	_ai.is_activated = true
	_main.opr_army_manager.game_units[_ai.unit_id] = _ai
	SoloController.capture_second_wind_start(_main.opr_army_manager)

	# P1 spends its own Second Wind grant and finishes its second activation.
	assert_str(_main.solo_controller.spend_second_wind(p1)).is_not_empty()
	p1.is_activated = true

	var done := [false]
	(func() -> void:
		await RulesFacade.after_activation(_main)
		done[0] = true).call()
	var saw_p2_card := false
	for _i in 120:
		if done[0]:
			break
		var card := _card()
		if card != null and card.title == "Second Wind — P2":
			saw_p2_card = true
			assert_bool(_press_unit(card, "P2 Agent")).is_true()
			break
		await get_tree().process_frame
	for _i in 60:
		if done[0]:
			break
		await get_tree().process_frame
	assert_bool(saw_p2_card).override_failure_message(
		"round close must offer Second Wind to partner P2 after P1 used theirs (round=%d)" % _main.opr_army_manager.current_round).is_true()
	assert_bool(p2.is_activated).override_failure_message("P2 Agent must reopen after accepting Second Wind").is_false()
	assert_int(_main.opr_army_manager.current_round).is_equal(1)


func test_online_coop_host_sends_closing_second_wind_request_to_p2_guest(timeout := 120000) -> void:
	_fake.active = true
	var p1 := _carrier(1, "P1 Agent", P1_AT)
	var p2 := _carrier(2, "P2 Agent", P2_AT)
	var _ai := E2EBoot.make_unit(_main, AI_SLOT, "P3 AI", [P3_AT])
	_ai.is_activated = true
	_main.opr_army_manager.game_units[_ai.unit_id] = _ai
	SoloController.capture_second_wind_start(_main.opr_army_manager)
	assert_str(_main.solo_controller.spend_second_wind(p1)).is_not_empty()
	p1.is_activated = true
	_fake.sent.clear()

	var done := [false]
	(func() -> void:
		await RulesFacade.after_activation(_main)
		done[0] = true).call()
	var asked_guest := false
	for _i in 120:
		if done[0]:
			break
		for f in _fake.sent:
			if f is Array and str(f[0]) == "second_wind_request" and int(f[2]) == GUEST_PEER:
				asked_guest = true
				SecondWindPrompt.on_command(_main, "second_wind_done", {"round": 1, "unit_id": p2.unit_id}, GUEST_PEER)
				break
		if asked_guest:
			break
		await get_tree().process_frame
	for _i in 60:
		if done[0]:
			break
		await get_tree().process_frame
	assert_bool(asked_guest).override_failure_message(
		"online co-op host must send second_wind_request to P2 guest peer %d: %s" % [GUEST_PEER, str(_fake.sent)]).is_true()
	assert_bool(p2.is_activated).is_false()
	assert_int(_main.opr_army_manager.current_round).is_equal(1)


func test_live_step_second_wind_uses_are_keyed_by_owner_seat() -> void:
	var _p1 := _carrier(1, "P1 Agent", P1_AT)
	var _p2 := _carrier(2, "P2 Agent", P2_AT)
	var _p3 := _carrier(AI_SLOT, "P3 Agent", P3_AT)
	_main.opr_army_manager.rule_state["second_wind_round_uses"] = {"1:1": 1, "1:2": 0, "1:3": 2}
	var st: Dictionary = _main.solo_controller.capture_board()
	var plain := BattleSim.state_to_plain(st)
	RulesFacade.stamp_step_ledger(st, plain, _main.solo_controller)
	var bp: Dictionary = plain["second_wind"]["by_player"]
	assert_int(int(bp.get(1, -1))).is_equal(1)
	assert_int(int(bp.get(2, -1))).override_failure_message(
		"P2's own Second Wind uses must stay keyed under owner 2 (0), not overwritten by AI seat 3: %s" % str(bp)).is_equal(0)
	assert_int(int(bp.get(3, -1))).override_failure_message(
		"AI seat 3's Second Wind uses must stay keyed under owner 3 (2): %s" % str(bp)).is_equal(2)


func test_non_coop_solo_second_wind_unchanged(timeout := 120000) -> void:
	_main.solo_coop_table = false
	_main.solo_ai_slots = {2: true}
	SoloHarness.start(_main, [2], 1)
	SoloHarness.no_autosave(_main)
	var p1 := _carrier(1, "P1 Agent", P1_AT)
	var ai := E2EBoot.make_unit(_main, 2, "P2 AI", [P3_AT])
	ai.is_activated = true
	_main.opr_army_manager.game_units[ai.unit_id] = ai
	SoloController.capture_second_wind_start(_main.opr_army_manager)

	var done := [false]
	(func() -> void:
		await RulesFacade.after_activation(_main)
		done[0] = true).call()
	var saw_p1 := false
	for _i in 120:
		if done[0]:
			break
		var card := _card()
		if card != null and card.title == "Second Wind — P1":
			saw_p1 = true
			assert_bool(_press_unit(card, "P1 Agent")).is_true()
			break
		await get_tree().process_frame
	for _i in 60:
		if done[0]:
			break
		await get_tree().process_frame
	assert_bool(saw_p1).is_true()
	assert_bool(p1.is_activated).is_false()


func test_solo_ai_core_plan_does_not_count_on_second_wind_after_round_cap_spent() -> void:
	_main.solo_coop_table = false
	_main.solo_ai_slots = {2: true}
	_main.opr_army_manager.current_round = 4
	SoloHarness.start(_main, [2], 1)
	var sc: SoloController = _main.solo_controller
	sc.game_rounds = 4
	sc.objectives_provider = func() -> Array: return [Vector3.ZERO]
	sc.objective_owner_of = func(_i: int) -> int: return 0
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var p1 := ParityTable._make_unit(_main, {
		"player": 1, "name": "P1 Far", "models": 2, "tough": 1,
		"quality": 4, "defense": 4, "x_in": -24.0, "z_step_in": 1.2,
		"game_system": "gff", "faction_folder": "human_inquisition", "rules": [],
	}, {})
	p1.is_activated = true
	var agent_a := ParityTable._make_unit(_main, {
		"player": 2, "name": "AI Agent A", "models": 2, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 24.0, "z_step_in": 1.2,
		"game_system": "gff", "faction_folder": "human_inquisition", "rules": ["Inquisitorial Agent"],
	}, {})
	# 16" from the sole objective at (0,0): one 12" Rush stops 4" short; a Second Wind Rush reaches it and wins round 4.
	var agent_b := ParityTable._make_unit(_main, {
		"player": 2, "name": "AI Agent B", "models": 2, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 16.0, "z_step_in": 1.2,
		"game_system": "gff", "faction_folder": "human_inquisition", "rules": ["Inquisitorial Agent"],
	}, {})
	agent_a.is_activated = true
	agent_a.unit_properties["second_wind_used"] = true
	agent_b.is_activated = false
	for u: GameUnit in [p1, agent_a, agent_b]:
		u.unit_properties["cost"] = 100
	# Omit second_wind_start so the round-cap count travels strictly via _core_plan's plain["second_wind"] bridge.
	_main.opr_army_manager.rule_state.erase("second_wind_start")

	# Control: 0 Second Wind uses recorded -> after Agent B's Rush closes round 4, the search grants it a Second Wind
	# to reach the objective, so it picks Rush and scores strictly higher than when the round cap is already spent.
	_main.opr_army_manager.rule_state["second_wind_round_uses"] = {}
	var st_fresh: Dictionary = sc.capture_board()
	var pick_fresh: Dictionary = sc._core_plan(st_fresh, 2)
	assert_bool(bool(pick_fresh.get("used", false))).is_true()

	# Once AI seat 2 has spent its 1 Second Wind grant this round, _core_plan must NOT count on another.
	_main.opr_army_manager.rule_state["second_wind_round_uses"] = {"4:2": 1}
	var st_spent: Dictionary = sc.capture_board()
	var pick_spent: Dictionary = sc._core_plan(st_spent, 2)
	assert_bool(bool(pick_spent.get("used", false))).is_true()
	assert_int(int((pick_fresh["action"] as Dictionary).get("kind", -1))).is_equal(AiDecision.Action.RUSH)
	# Under the onnx leaf evaluator a spent Rush (stopping 4" short) can still outscore HOLD, while the
	# unspent Second Wind rollout reaches the objective and scores strictly higher under any evaluator.
	var fresh_after := float((pick_fresh["expectation"] as Dictionary)["after"])
	var spent_after := float((pick_spent["expectation"] as Dictionary)["after"])
	assert_float(fresh_after).override_failure_message(
		"unspent Second Wind rollout (%.4f) must value the extra activation strictly higher than spent (%.4f):\nfresh=%s\nspent=%s" % [
			fresh_after, spent_after, str(pick_fresh), str(pick_spent)]).is_greater(spent_after)
