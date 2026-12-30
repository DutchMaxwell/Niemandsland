extends GdUnitTestSuite
## Proof for C6-core NeedChoice.payers + _land_interference (GEM_COOP_C6_CURE2.md):
## Both multi-cast cases go through the REAL planner (_plan_casts -> SoloHarness.ai_cast_slot)
## and inspect both balances right after each answer, BEFORE the activation ends:
## (1) Burn the Heretic as the 2nd spell with A=3, B=1 (1st answer drops A 3->2; 2nd reserves A's 2 -> B pays 1->0).
## (2) Two ordinary spells with A=1, B=1 (1st answer drops A 1->0; 2nd must debit B 1->0 on both table and core).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const PayersFacade := preload("res://test/support/interference_payers_facade.gd")
const INCH := 0.0254
const GUEST_PEER := 42
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}


class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var cast_updates: Array = []
	var battle_log: BattleLog = null

	func is_multiplayer_active() -> bool:
		return true

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func get_my_peer_id() -> int:
		return 1

	func get_my_player_slot() -> int:
		return 0

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append([type, payload, target_peer])
		return true

	func broadcast_unit_casts(unit: GameUnit) -> void:
		if unit != null:
			var rolls := 0
			if battle_log != null:
				for e in battle_log.entries():
					if str((e as Dictionary).get("text", "")).contains("casting attempt"):
						rolls += 1
			cast_updates.append([unit.unit_id, unit.casts_current, rolls])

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
	_fake.peer_to_slot = {GUEST_PEER: 1}
	_fake.player_names = {GUEST_PEER: "P1"}
	_fake.army_manager = _main.opr_army_manager
	_fake.battle_log = _main.battle_log
	_main.network_manager = _fake
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {2: true}
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	var d0 := SoloDifficulty.new()
	d0.rule_exploitation = 0.0
	_main.solo_controller.difficulty_by_slot[2] = d0
	CoreActivation._choice_on = {"interference": true}
	AiActRecorder.rules_epoch = 199


func after_test() -> void:
	CoreActivation._choice_on = {}
	if is_instance_valid(_main):
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.solo_ai_slots = {}
	AiActRecorder.rules_epoch = _epoch_before
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _make(pid: int, uname: String, x_in: float, z_in: float, rules: Array,
		sys: String, faction: String, tokens: int, weapon: Dictionary = {}) -> GameUnit:
	var u := ParityTable._make_unit(_main, {
		"player": pid, "name": uname, "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": x_in, "z_step_in": 1.2,
		"game_system": sys, "faction_folder": faction, "rules": rules,
	}, weapon)
	(u.models[0] as ModelInstance).node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)
	u.casts_current = tokens
	return u


func _choice_frames() -> Array:
	var out: Array = []
	for f in _fake.sent:
		if f is Array and str(f[0]) == "request_roll" and f[1] is Dictionary:
			var p: Dictionary = f[1]
			if p.get("ask", {}) is Dictionary and (p["ask"] as Dictionary).has("choice"):
				out.append({"to": int(f[2]), "p": p})
	return out


func _failing_seed_twice(max_excl: int) -> int:
	var rng := RandomNumberGenerator.new()
	for s in range(1, 500):
		rng.seed = s
		var d1 := rng.randi_range(1, 6)
		var d2 := rng.randi_range(1, 6)
		if d1 < max_excl and d2 < max_excl:
			return s
	return 1


func _log_since(start: int) -> String:
	var t := ""
	for e in _main.battle_log.entries().slice(start):
		t += str((e as Dictionary)["text"]) + "\n"
	return t


func test_two_ordinary_spells_debit_first_then_second_caster_right_after_each_answer(timeout := 120000) -> void:
	_main.seed_tray_rng(_failing_seed_twice(4))
	var host := _make(2, "AI Host", 0.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1, RIFLE)
	var hero := _make(2, "AI Hero", 0.0, 1.5, ["Hero", "Caster(1)"], "aof", "dwarves", 1, RIFLE)
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	var caster_a := _make(1, "Caster A", 8.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1)
	var caster_b := _make(1, "Caster B", 12.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1)

	var h := CoreActivation.capture(_main)
	var casts := PayersFacade.plan_casts(_main.solo_controller, host)
	assert_int(casts.size()).override_failure_message("real planner must produce 2 casts for host+hero").is_equal(2)
	_fake.cast_updates.clear()
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": casts}
	var since: int = _main.battle_log.entries().size()
	var out := {}
	(func() -> void:
		out.merge(await SoloHarness.ai_cast_slot(_main, host, report, h))).call()

	var answered := {}
	var after_first: Array = []
	var sent_after_first: Array = []
	var waited := 0.0
	while not out.has("r") and waited < 20.0:
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			var req := int(p["req"])
			if not answered.has(req):
				if answered.size() == 1:
					# Right after 1st answer, before 2nd cast resolves / activation ends:
					after_first = [caster_a.casts_current, caster_b.casts_current]
					sent_after_first = _fake.cast_updates.duplicate(true)
				answered[req] = true
				SoloHarness.owner_roll_result(_main, req, ["1"])
		await get_tree().create_timer(0.05).timeout
		waited += 0.05

	var text := _log_since(since)
	assert_bool(out.has("r")).override_failure_message("activation did not finish within 20s:\n%s" % text).is_true()
	assert_bool(bool(out.get("r", false))).override_failure_message("core did not take activation:\n%s" % text).is_true()
	assert_int(answered.size()).override_failure_message("expected 2 interference prompts:\n%s" % text).is_equal(2)
	assert_array(after_first).override_failure_message("after 1st answer, A=0 and B=1 before activation ends").is_equal([0, 1])
	assert_array(sent_after_first).override_failure_message(
		"1st debit must be broadcast immediately after 1st answer (before 1st cast roll): %s\n%s" % [str(sent_after_first), text]) \
		.is_equal([[caster_a.unit_id, 0, 0]])
	assert_array(_fake.cast_updates).override_failure_message(
		"_land_interference must debit A before roll 1 and B before roll 2 (not in land_delta): %s\n%s" % [str(_fake.cast_updates), text]) \
		.is_equal([[caster_a.unit_id, 0, 0], [caster_b.unit_id, 0, 1]])
	assert_int(caster_a.casts_current).is_equal(0)
	assert_int(caster_b.casts_current).is_equal(0)


func test_burn_the_heretic_as_second_spell_reserves_a_and_debits_b_right_after_answer(timeout := 120000) -> void:
	_main.seed_tray_rng(_failing_seed_twice(4))
	var host := _make(2, "AI Host", 0.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1, RIFLE)
	var hero := _make(2, "AI Sister", 0.0, 1.5, ["Hero", "Caster(1)"], "gf", "blessed_sisters", 1, RIFLE)
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	# 14" / 16": inside 18" aura & Burn the Heretic (18"), outside Eternal Flame (12"), so the real planner always picks Burn the Heretic.
	var caster_a := _make(1, "Caster A", 14.0, 0.0, ["Caster(3)"], "gf", "change_disciples", 3)
	var caster_b := _make(1, "Caster B", 16.0, 0.0, ["Caster(1)"], "gf", "change_disciples", 1)

	var h := CoreActivation.capture(_main)
	var casts := PayersFacade.plan_casts(_main.solo_controller, host)
	assert_int(casts.size()).override_failure_message("real planner must produce 2 casts for host+hero").is_equal(2)
	if casts.size() >= 2:
		assert_str(str((casts[1] as Dictionary).get("name", ""))).override_failure_message(
			"second planned spell must be Burn the Heretic, got %s" % str(casts[1])).is_equal("Burn the Heretic")
	_fake.cast_updates.clear()
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": casts}
	var since: int = _main.battle_log.entries().size()
	var out := {}
	(func() -> void:
		out.merge(await SoloHarness.ai_cast_slot(_main, host, report, h))).call()

	var answered := {}
	var after_first: Array = []
	var sent_after_first: Array = []
	var waited := 0.0
	while not out.has("r") and waited < 20.0:
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			var req := int(p["req"])
			if not answered.has(req):
				if answered.size() == 1:
					# Right after 1st answer (A dropped 3->2, B=1), before 2nd cast (Burn the Heretic) resolves:
					after_first = [caster_a.casts_current, caster_b.casts_current]
					sent_after_first = _fake.cast_updates.duplicate(true)
				answered[req] = true
				SoloHarness.owner_roll_result(_main, req, ["1"])
		await get_tree().create_timer(0.05).timeout
		waited += 0.05

	var text := _log_since(since)
	assert_bool(out.has("r")).override_failure_message("activation did not finish within 20s:\n%s" % text).is_true()
	assert_bool(bool(out.get("r", false))).override_failure_message("core did not take activation:\n%s" % text).is_true()
	assert_int(answered.size()).override_failure_message("expected 2 interference prompts:\n%s" % text).is_equal(2)
	assert_array(after_first).override_failure_message("after 1st answer, A=2 and B=1 before 2nd spell").is_equal([2, 1])
	assert_array(sent_after_first).override_failure_message(
		"1st debit must be broadcast immediately after 1st answer (before 1st cast roll): %s\n%s" % [str(sent_after_first), text]) \
		.is_equal([[caster_a.unit_id, 2, 0]])
	assert_array(_fake.cast_updates).override_failure_message(
		"Burn the Heretic reserves A's 2 remaining tokens so 2nd answer must debit B before roll 2 (not in land_delta): %s\n%s" % [str(_fake.cast_updates), text]) \
		.is_equal([[caster_a.unit_id, 2, 0], [caster_b.unit_id, 0, 1]])
	assert_int(caster_a.casts_current).is_equal(2)
	assert_int(caster_b.casts_current).is_equal(0)


func _run_stale_first_payer(mutate_first: Callable) -> Dictionary:
	_main.seed_tray_rng(_failing_seed_twice(4))
	var host := _make(2, "AI Host", 0.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1, RIFLE)
	var caster_a := _make(1, "Caster A", 8.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1)
	var caster_b := _make(1, "Caster B", 12.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1)
	var h := CoreActivation.capture(_main)
	var casts := PayersFacade.plan_casts(_main.solo_controller, host)
	assert_int(casts.size()).is_equal(1)
	_fake.cast_updates.clear()
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": casts}
	var since: int = _main.battle_log.entries().size()
	var out := {}
	(func() -> void:
		out.merge(await SoloHarness.ai_cast_slot(_main, host, report, h))).call()
	var answered := {}
	var waited := 0.0
	while not out.has("r") and waited < 20.0:
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			var req := int(p["req"])
			if not answered.has(req):
				answered[req] = true
				mutate_first.call(caster_a)
				SoloHarness.owner_roll_result(_main, req, ["1"])
		await get_tree().create_timer(0.05).timeout
		waited += 0.05
	return {"out": out, "text": _log_since(since), "a": caster_a, "b": caster_b}


func test_removed_first_payer_while_card_open_falls_back_to_zero_and_keeps_both(timeout := 120000) -> void:
	var res := await _run_stale_first_payer(func(a: GameUnit) -> void:
		_main.opr_army_manager.game_units.erase(a.unit_id))
	var text := str(res["text"])
	assert_bool((res["out"] as Dictionary).has("r")).override_failure_message("did not finish:\n%s" % text).is_true()
	assert_bool(bool((res["out"] as Dictionary).get("r", false))).override_failure_message("core rejected:\n%s" % text).is_true()
	assert_str(text).contains("The caster no longer has the spell tokens: nobody interferes.")
	assert_str(text).contains("casting attempt (4+)")
	assert_int((res["b"] as GameUnit).casts_current).override_failure_message("second payer must keep its token:\n%s" % text).is_equal(1)
	assert_array(_fake.cast_updates).override_failure_message("no cast debit should be broadcast:\n%s" % text).is_empty()


func test_spent_first_payer_while_card_open_falls_back_to_zero_and_keeps_both(timeout := 120000) -> void:
	var res := await _run_stale_first_payer(func(a: GameUnit) -> void:
		a.spend_caster_points(1))
	var text := str(res["text"])
	assert_bool((res["out"] as Dictionary).has("r")).override_failure_message("did not finish:\n%s" % text).is_true()
	assert_bool(bool((res["out"] as Dictionary).get("r", false))).override_failure_message("core rejected:\n%s" % text).is_true()
	assert_str(text).contains("Caster A no longer has the spell tokens: nobody interferes.")
	assert_str(text).contains("casting attempt (4+)")
	assert_int((res["a"] as GameUnit).casts_current).is_equal(0)
	assert_int((res["b"] as GameUnit).casts_current).override_failure_message("second payer must keep its token:\n%s" % text).is_equal(1)
	assert_array(_fake.cast_updates).override_failure_message("no cast debit should be broadcast:\n%s" % text).is_empty()


## Its last model falls while the card is open: the unit stays registered with its tokens, but it gives none.
func test_fallen_first_payer_while_card_open_falls_back_to_zero_and_keeps_both(timeout := 120000) -> void:
	var res := await _run_stale_first_payer(func(a: GameUnit) -> void:
		a.models[0].wounds_current = 0
		a.models[0].is_alive = false)
	var text := str(res["text"])
	assert_bool(bool((res["out"] as Dictionary).get("r", false))).override_failure_message("core rejected:\n%s" % text).is_true()
	assert_str(text).contains("Caster A no longer has the spell tokens: nobody interferes.")
	assert_str(text).contains("casting attempt (4+)")
	assert_array([(res["a"] as GameUnit).casts_current, (res["b"] as GameUnit).casts_current]).override_failure_message(text).is_equal([1, 1])
	assert_array(_fake.cast_updates).override_failure_message("no cast debit should be broadcast:\n%s" % text).is_empty()


func test_payer_gone_short_list_returns_reason_without_error() -> void:
	var caster_a := _make(1, "Caster A", 8.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1)
	assert_str(CoreActivation.payer_gone(_main, [[caster_a.unit_id, 1]], 1)).is_empty()
	assert_str(CoreActivation.payer_gone(_main, [[caster_a.unit_id, 1]], 2)).is_equal("The caster")
	assert_str(CoreActivation.payer_gone(_main, [], 1)).is_equal("The caster")
