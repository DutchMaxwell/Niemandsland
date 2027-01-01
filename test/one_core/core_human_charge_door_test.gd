extends GdUnitTestSuite
## Human charge door tests: every human melee charge (solo, hotseat, online, Auto, after cast)
## runs through the rules core's step path with placed CHARGE, owner-routed melee choices (strike-back, wound allocation,
## post-melee drag consolidation / 1" pull-back), single merged `paid` at t[1], and peer-drop timeout + replay safety.
## Real: the main scene, NmlCore, CoreActivation, human charge door, OwnerRequests.
## Constructed: OPR units (ParityTable) on a clear board, FakeNet transport double for MP tests.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const IN2M := 0.0254
const GUEST_PEER := 42
const SIDE := {"quality": 3, "defense": 4, "tough": 1, "z_step_in": 1.3, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 5, "rules": []}

## Real NetworkManager with only the wire transport swapped out; every outbound packet is recorded.
class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return my_slot

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func slot_has_human_peer(_slot: int) -> bool:
		return false

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true

	func broadcast_log_event(_category: int, _text: String, _ai: bool = false, _detail: String = "") -> void:
		pass

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: FakeNet
var _next_nid := 900


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, true)
	SoloHarness.auto_saves(_main, true)
	SoloHarness.fast(_main, true)
	SoloHarness.lesson_paused(_main, true)
	CoreActivation.reset_all(_main)
	var ca: Variant = CoreActivation
	if ca.get("human_charges") != null:
		ca.set("human_charges", 0)
	CoreActivation.legacy.clear()
	_next_nid = 900


func after_test() -> void:
	CoreActivation.finish_replace_pick(false)
	CoreActivation._choice_on = {}
	CoreActivation._charge_landing = false
	CoreActivation.reset_all(_main)
	if _main != null:
		SoloHarness.set_owner_timeout(_main, 30.0)
		_main.network_manager = _real_net
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_net = null
	_main = null
	_runner = null


func _human_charges() -> int:
	var ca: Variant = CoreActivation
	var v: Variant = ca.get("human_charges")
	return int(v) if v != null else -1


func _unit(pid: int, uname: String, models: int, x_in: float, attacks := 2, tough := 1, extra_side: Dictionary = {}, extra_w: Dictionary = {}) -> GameUnit:
	var side := SIDE.merged({"player": pid, "name": uname, "models": models, "x_in": x_in, "tough": tough}, true).merged(extra_side, true)
	var weapon := BLADE.merged({"count": models, "attacks": attacks}, true).merged(extra_w, true)
	var u := ParityTable._make_unit(_main, side, weapon)
	for m in u.models:
		_next_nid += 1
		(m as ModelInstance).node.set_meta("network_id", _next_nid)
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


func _start_charge(att: GameUnit) -> void:
	# Each charge stands alone: the computer's reply to the one before is dropped, the reply to this one held back.
	SoloHarness.hold_ai_reply(_main, false)
	RoundHarness.hold_ai_reply_from(_main, _main.radial_menu_controller.activation_committed)
	CoreActivation.last_target = null
	assert_bool(CoreActivation.open_session(_main, att)).override_failure_message("open_session failed for %s" % att.get_name()).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)


## Moves `att` along X to `gap_in` edge-to-edge from `foe` and registers the placement in the core session.
func _place_charge(att: GameUnit, foe: GameUnit, gap_in := 0.0) -> Dictionary:
	var r_att := SoloController.model_base_radius_m(att.models[0] as ModelInstance)
	var r_foe := SoloController.model_base_radius_m(foe.models[0] as ModelInstance)
	var foe_x: float = (foe.models[0] as ModelInstance).node.global_position.x
	var want_x: float = foe_x - (r_att + r_foe + gap_in * IN2M)
	var dx: float = want_x - (att.models[0] as ModelInstance).node.global_position.x
	for m in att.get_alive_models():
		(m as ModelInstance).node.global_position.x += dx
	return CoreActivation.place(_main, att, 3, {})


func _session(peers: Dictionary, my_slot := 1) -> void:
	_net = auto_free(FakeNet.new())
	_net.my_slot = my_slot
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = peers
	_main.network_manager = _net


func _log_from(n: int) -> String:
	var text := ""
	for i in range(n, _main.battle_log.entries().size()):
		text += str((_main.battle_log.entries()[i] as Dictionary)["text"]) + "\n"
	return text


func _prompt_cards() -> Array:
	var out: Array = []
	for node: Node in _main.get_tree().root.find_children("*", "", true, false):
		if node is PromptCard and not node.is_queued_for_deletion() and (node as PromptCard)._outcome.is_empty():
			out.append(node)
	return out


## R1 solo manual charge: human_charges == 1, core lines logged, legacy table melee never runs.
func test_r1_solo_manual_charge_runs_through_core() -> void:
	var att := _unit(1, "Charger", 5, 0.0, 2, 1)
	var foe := _unit(2, "Defender", 5, 6.0, 1, 1)
	var anchor := _unit(1, "Anchor", 1, -20.0, 1, 1)
	_start_charge(att)
	var pr := _place_charge(att, foe, 0.0)
	assert_bool(bool(pr.get("ok", false))).override_failure_message("charge placement refused: %s" % str(pr)).is_true()
	_main.seed_tray_rng(1)
	var n: int = _main.battle_log.entries().size()
	var session_open_at_emit: Array = []
	var on_resolved := func(_a: GameUnit, _m: bool) -> void: session_open_at_emit.append(CoreActivation.session_open(att.unit_id))
	_main.human_attack_resolved.connect(on_resolved)
	await SoloHarness.human_charge(_main, att, foe, false)
	_main.human_attack_resolved.disconnect(on_resolved)
	var text := _log_from(n)
	assert_int(_human_charges()).override_failure_message("R1: human_charge did not run in core:\n" + text).is_equal(1)
	assert_bool(CoreActivation.resolved_by_core(_main, att)).override_failure_message("R1: unit not marked resolved_by_core").is_true()
	assert_bool(att.is_activated).override_failure_message("R1: charger was not activated").is_true()
	assert_bool(CoreActivation.session_open(att.unit_id)).override_failure_message("R1: session left open after charge").is_false()
	assert_array(session_open_at_emit).override_failure_message("R1: close_session must run before human_attack_resolved.emit").is_equal([false])
	assert_int(text.count("Melee result: ")).override_failure_message("R1: missing core Melee result line:\n" + text).is_equal(1)
	assert_dict(CoreActivation.legacy.get("human_charge", {})).is_empty()
	RosterSweep.free_units(_main, [att, foe, anchor])


## A charge before Start must spend no dice and leave the charger available.
func test_r12_a_charge_before_start_is_refused_without_a_roll() -> void:
	var att := _unit(1, "Charger", 5, 0.0, 2, 1)
	var foe := _unit(2, "Defender", 5, 1.3, 1, 1)
	var anchor := _unit(1, "Anchor", 1, -20.0, 1, 1)   # keeps the round open: a round end would clear the activation flag
	_main.seed_tray_rng(1)
	var n: int = _main.battle_log.entries().size()
	await SoloHarness.human_charge(_main, att, foe, true)
	var text := _log_from(n)
	var held: Dictionary = CoreActivation.legacy.get("human_charge_held", {})
	assert_int(text.count("Activate Charger first.")).override_failure_message(text).is_equal(1)
	assert_dict(held).is_empty()
	assert_int(text.count("Melee result") + text.count(" rolls ")).override_failure_message("R12: a table melee resolved the charge:\n" + text).is_equal(0)
	assert_int(att.get_alive_count() + foe.get_alive_count()).override_failure_message("R12: a strike landed:\n" + text).is_equal(10)
	assert_bool(att.is_activated).override_failure_message("R12: a refused charge must not activate the charger").is_false()
	assert_int(_human_charges()).is_equal(0)
	RosterSweep.free_units(_main, [att, foe, anchor])


## R13 the charged AI defender's Hit & Run step (the core's own from rules epoch 117, M4a): with a player's charge
## a Hit & Run defender steps once (line + round stamp); a defender without the rule does not.
func test_r13_ai_defender_hit_and_run_step_follows_the_core_charge() -> void:
	for with_rule: bool in [true, false]:
		var att := _unit(1, "Charger", 1, 0.0, 1, 1)
		var foe := _unit(2, "Raiders", 3, 6.0, 1, 3, {"defense": 2, "faction_folder": "custodian_brothers",   # a book that fields Hit & Run
			"rules": ["Hit & Run"] if with_rule else []})
		var anchor := _unit(1, "Anchor", 1, -20.0, 1, 1)
		_start_charge(att)
		assert_bool(bool(_place_charge(att, foe, 0.0).get("ok", false))).is_true()
		_main.seed_tray_rng(1)
		var n: int = _main.battle_log.entries().size()
		var before := _human_charges()
		await SoloHarness.human_charge(_main, att, foe, false)
		var text := _log_from(n)
		assert_int(_human_charges() - before).override_failure_message("R13: the charge did not run in the core:\n" + text).is_equal(1)
		assert_int(text.count("Raiders steps up to 3\" out of the melee")).override_failure_message(
			"R13 (Hit & Run %s): defender step lines:\n%s" % [with_rule, text]).is_equal(1 if with_rule else 0)
		assert_bool(int(foe.unit_properties.get("hit_and_run_round", -1)) == int(_main.opr_army_manager.current_round)).override_failure_message(
			"R13 (Hit & Run %s): the once-per-round stamp" % with_rule).is_equal(with_rule)
		RosterSweep.free_units(_main, [att, foe, anchor])
		CoreActivation.reset_all(_main)


## R2 hotseat: human defender is asked strike-back once through the core door.
func test_r2_hotseat_human_defender_asked_strike_back_once() -> void:
	_main.solo_ai_slots = {}
	var att := _unit(1, "Charger", 3, 0.0, 1, 3)
	var foe := _unit(2, "Defender", 3, 6.0, 1, 3)
	_start_charge(att)
	assert_bool(bool(_place_charge(att, foe, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(1)
	var n: int = _main.battle_log.entries().size()
	var done: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att, foe, false)
		done.append(true)).call()
	var asked := 0
	for _i in 1200:
		if not done.is_empty():
			break
		for card in _prompt_cards():
			asked += 1
			(card as PromptCard).resolve(true)
		await get_tree().process_frame
	var text := _log_from(n)
	assert_bool(done.is_empty()).override_failure_message("R2: hotseat charge did not finish").is_false()
	assert_int(_human_charges()).override_failure_message("R2: hotseat charge did not run in core:\n" + text).is_equal(1)
	assert_int(asked).override_failure_message("R2: human defender must be asked strike-back once:\n" + text).is_equal(1)
	assert_int(text.count("Melee result: ")).override_failure_message(text).is_equal(1)
	RosterSweep.free_units(_main, [att, foe])


## R3 online (FakeNet): remote defender's strike-back and wound allocation reach the owner peer once,
## the owner's slot pick lands on the table, and the announced digest matches the local table digest.
func test_r3_online_remote_defender_choices_and_digest() -> void:
	_main.solo_ai_slots = {}
	_session({GUEST_PEER: 2}, 1)
	var att := _unit(1, "Charger", 2, 0.0, 1, 3, {"quality": 2})
	var foe := _unit(2, "Defender", 2, 6.0, 1, 3, {"defense": 6})
	_start_charge(att)
	assert_bool(bool(_place_charge(att, foe, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(7)
	var done: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att, foe, false)
		done.append(true)).call()
	var seen_idx := 0
	var strike_back_reqs := 0
	var wound_alloc_reqs := 0
	for _i in 1200:
		if not done.is_empty():
			break
		while seen_idx < _net.sent.size():
			var pkt: Dictionary = _net.sent[seen_idx]
			seen_idx += 1
			if str(pkt["t"]) != "request_roll":
				continue
			var p: Dictionary = pkt["p"]
			var req := int(p["req"])
			var ask: Dictionary = p.get("ask", {})
			if ask.has("choice"):
				var cid := str((ask["choice"] as Dictionary).get("id", ""))
				if cid.begins_with("strike_back:"):
					strike_back_reqs += 1
					SoloHarness.owner_roll_result(_main, req, ["strike"])
				elif cid.begins_with("wound_alloc:") and cid.ends_with(":melee:strike"):
					wound_alloc_reqs += 1
					SoloHarness.owner_roll_result(_main, req, ["slot:1,slot:1"])
				else:
					SoloHarness.owner_roll_result(_main, req, [""])
			else:
				var cnt := int(p.get("count", 1))
				var kind := str(p.get("kind", ""))
				var face := 1 if kind == "defense" else 6
				var faces: Array = []
				for _k in cnt:
					faces.append(face)
				SoloHarness.owner_roll_result(_main, req, faces)
		await get_tree().process_frame
	assert_bool(done.is_empty()).override_failure_message("R3: online charge did not finish").is_false()
	assert_int(_human_charges()).override_failure_message("R3: online charge did not run in core").is_equal(1)
	assert_int(strike_back_reqs).override_failure_message("R3: remote strike_back must reach owner peer once").is_equal(1)
	assert_int(wound_alloc_reqs).override_failure_message("R3: remote melee wound_alloc must reach owner peer once").is_equal(1)
	# Model 1 (slot:1) took the picked wounds instead of automatic slot:0.
	var m0_w := int((foe.models[0] as ModelInstance).wounds_current)
	var m1_w := int((foe.models[1] as ModelInstance).wounds_current)
	assert_int(m0_w).override_failure_message("R3: slot:0 should be untouched (m0=%d m1=%d)" % [m0_w, m1_w]).is_equal(3)
	assert_int(m1_w).override_failure_message("R3: slot:1 must take picked wounds (m0=%d m1=%d)" % [m0_w, m1_w]).is_less(3)
	var digests := _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "activation_check")
	assert_int(digests.size()).override_failure_message("R3: activation_check digest must be announced").is_greater_equal(1)
	if not digests.is_empty():
		var touched: Array = CoreActivation.touched_units(_main, att, foe)
		assert_str(str((digests.back()["p"] as Dictionary).get("digest", ""))).is_equal(CoreActivation.digest(touched))
	RosterSweep.free_units(_main, [att, foe])


## R4 Auto charge (player Auto Charge verb) resolves through the core door.
func test_r4_auto_charge_runs_through_core() -> void:
	var att := _unit(1, "AutoCharger", 5, 0.0, 2, 1)
	var foe := _unit(2, "Defender", 5, 6.0, 1, 1)
	var anchor := _unit(1, "Anchor4", 1, -20.0, 1, 1)
	_start_charge(att)
	_main.seed_tray_rng(2)
	var n: int = _main.battle_log.entries().size()
	await SoloHarness.auto_verb(_main, att, AiDecision.Action.CHARGE, foe)
	var text := _log_from(n)
	assert_int(_human_charges()).override_failure_message("R4: Auto charge did not run in core:\n" + text).is_equal(1)
	assert_bool(CoreActivation.resolved_by_core(_main, att)).override_failure_message("R4: Auto charge not marked resolved_by_core").is_true()
	assert_bool(att.is_activated).is_true()
	assert_int(text.count("Melee result: ")).override_failure_message(text).is_equal(1)
	RosterSweep.free_units(_main, [att, foe, anchor])


## R5 caster charge (cast then charge): casts a real book spell through the core cast door then charges through core (not refused as cast_this_activation).
func test_r5_caster_charge_after_cast_uses_core_with_pre_melee() -> void:
	var att := _unit(1, "SeerCharger", 5, 0.0, 2, 1, {"faction_folder": "alien_hives", "rules": ["Caster(3)"]})
	var foe := _unit(2, "Defender", 5, 6.0, 1, 1, {"faction_folder": "alien_hives"})
	var anchor := _unit(1, "Anchor5", 1, -20.0, 1, 1)
	att.casts_current = 3
	_start_charge(att)
	var casts_before: int = CoreActivation.human_casts
	var spell := {"name": "Infuse Bloodthirst", "threshold": 3, "range_in": 12,
		"target": {"side": "enemy", "count": 3, "kind": "unit"},
		"effect": {"kind": "debuff", "grants_rule": "Unpredictable Fighter", "duration": "once", "beneficiary": "attackers"}}
	await SoloHarness.cast(_main, att, spell, [foe])
	assert_bool(CoreActivation.human_casts > casts_before or CoreActivation.cast_this_activation(att)).override_failure_message("fixture: cast did not resolve").is_true()
	assert_bool(bool(_place_charge(att, foe, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(3)
	var n: int = _main.battle_log.entries().size()
	await SoloHarness.human_charge(_main, att, foe, false)
	var text := _log_from(n)
	assert_int(_human_charges()).override_failure_message("R5: caster charge did not run in core:\n" + text).is_equal(1)
	assert_bool(CoreActivation.resolved_by_core(_main, att)).is_true()
	assert_bool(att.is_activated).is_true()
	assert_bool(text.contains("cast_this_activation")).override_failure_message("R5: melee must not refuse after cast:\n" + text).is_false()
	RosterSweep.free_units(_main, [att, foe, anchor])


## R9 post_melee drag on the table: winner's legal drag lands, over-allowance is refused & re-asked,
## cancelled drag falls back to core goal + battle-log line, and loser-charger 1" pull-back is a 1" drag.
func test_r9_post_melee_winner_drag_refusal_fallback_and_loser_pullback() -> void:
	SoloHarness.instant(_main, false)
	# (a) Winner consolidation: drag 5" -> refused & re-asked, then drag 2" -> lands at +2" Z.
	var att := _unit(1, "Winner", 1, 0.0, 12, 3, {"quality": 2}, {"rules": ["AP(4)"]})
	var foe := _unit(2, "Fragile", 1, 6.0, 0, 1, {"defense": 6})
	var spare := _unit(2, "FarFoe", 1, 20.0, 0, 1)
	spare.is_activated = true
	(spare.models[0] as ModelInstance).node.global_position.z = 12.0 * IN2M
	_start_charge(att)
	assert_bool(bool(_place_charge(att, foe, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(4)
	var done: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att, foe, false)
		done.append(true)).call()
	var tries := 0
	var base_pos := Vector3.ZERO
	var want_z := 0.0
	for _i in 1200:
		if not done.is_empty():
			break
		if not CoreActivation.replace_pick.is_empty():
			tries += 1
			var m0 := (att.models[0] as ModelInstance).node
			if tries == 1:
				base_pos = m0.global_position
				m0.global_position.z = base_pos.z + 5.0 * IN2M   # illegal > 3"
				CoreActivation.finish_replace_pick(true)
			else:
				want_z = base_pos.z + 2.0 * IN2M   # legal 2"
				m0.global_position.z = want_z
				CoreActivation.finish_replace_pick(true)
		await get_tree().process_frame
	assert_bool(done.is_empty()).override_failure_message("R9a: winner consolidation did not finish").is_false()
	assert_int(tries).override_failure_message("R9a: over-allowance consolidation must refuse and re-ask (tries=%d)" % tries).is_equal(2)
	var end_z: float = (att.models[0] as ModelInstance).node.global_position.z
	assert_float(absf(end_z - want_z)).override_failure_message("R9a: winner did not land at dragged +2\" spot (got %.4f want %.4f)" % [end_z, want_z]).is_less(0.005)
	RosterSweep.free_units(_main, [att, foe, spare])

	# (b) No answer (cancel Esc): core's automatic goal moves winner AND logs one fallback line.
	CoreActivation.reset_all(_main)
	var att_b := _unit(1, "WinnerB", 1, 0.0, 12, 3, {"quality": 2}, {"rules": ["AP(4)"]})
	var foe_b := _unit(2, "FragileB", 1, 6.0, 0, 1, {"defense": 6})
	var spare_b := _unit(2, "FarFoeB", 1, 20.0, 0, 1)
	spare_b.is_activated = true
	(spare_b.models[0] as ModelInstance).node.global_position.z = 12.0 * IN2M
	_start_charge(att_b)
	assert_bool(bool(_place_charge(att_b, foe_b, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(4)
	var n_b: int = _main.battle_log.entries().size()
	var done_b: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att_b, foe_b, false)
		done_b.append(true)).call()
	var cancelled := false
	for _i in 1200:
		if not done_b.is_empty():
			break
		if not CoreActivation.replace_pick.is_empty():
			cancelled = true
			CoreActivation.finish_replace_pick(false)
		await get_tree().process_frame
	var text_b := _log_from(n_b)
	assert_bool(done_b.is_empty()).is_false()
	assert_bool(cancelled).override_failure_message("R9b: post_melee drag did not open").is_true()
	assert_str(text_b).contains("moves automatically (").not_contains("chooses the automatic move") \
		.not_contains("no answer to the post-melee move")
	assert_float((att_b.models[0] as ModelInstance).node.global_position.z).override_failure_message("R9b: core goal must move winner toward FarFoeB").is_greater(0.5 * IN2M)
	RosterSweep.free_units(_main, [att_b, foe_b, spare_b])

	# (c) Loser-charger 1" pull-back: band is 1.0", dragged 1" back lands where dragged.
	# Tough(12) vs max 5 wounds guarantees LoserCharger ends > half strength (7+/12), so it can never die or rout regardless of 3D dice.
	CoreActivation.reset_all(_main)
	var att_c := _unit(1, "LoserCharger", 1, 0.0, 0, 12, {"quality": 2, "defense": 6})
	var foe_c := _unit(2, "Wall", 1, 6.0, 5, 6, {"quality": 2}, {"rules": ["AP(4)"]})
	foe_c.is_activated = true
	_start_charge(att_c)
	assert_bool(bool(_place_charge(att_c, foe_c, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(5)
	var done_c: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att_c, foe_c, false)
		done_c.append(true)).call()
	var pull_band := -1.0
	var want_x := 0.0
	for _i in 1200:
		if not done_c.is_empty():
			break
		if not CoreActivation.replace_pick.is_empty():
			pull_band = float(CoreActivation.replace_pick.get("band", -1.0))
			var m0 := (att_c.models[0] as ModelInstance).node
			want_x = m0.global_position.x - 1.0 * IN2M
			m0.global_position.x = want_x
			CoreActivation.finish_replace_pick(true)
		await get_tree().process_frame
	assert_bool(done_c.is_empty()).override_failure_message("R9c: pull-back charge did not finish").is_false()
	assert_float(pull_band).override_failure_message("R9c: loser pull-back must open 1\" drag band").is_equal_approx(1.0, 0.01)
	assert_float(absf((att_c.models[0] as ModelInstance).node.global_position.x - want_x)).is_less(0.005)
	await _runner.simulate_frames(2)   # Let pending battle-log scrolls finish before disposing of the panel.
	RosterSweep.free_units(_main, [att_c, foe_c])


func test_compulsory_pullback_after_failed_morale_is_not_a_shaken_drag() -> void:
	var att := _unit(1, "Runner", 1, 0.0, 0, 12, {"quality": 6, "defense": 6})
	var foe := _unit(2, "Wall", 1, 6.0, 1, 6, {"quality": 2}, {"rules": ["AP(4)"]})
	foe.is_activated = true
	_start_charge(att)
	assert_bool(att.is_shaken).is_false()
	assert_bool(bool(_place_charge(att, foe).get("ok", false))).is_true()
	var n: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(972)
	_main.battle_log.entry_added.connect(func(entry) -> void:
		if "fails morale" in entry.text:
			SoloHarness.instant(_main, false))
	var done: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att, foe)
		done.append(true)).call()
	var deadline := Time.get_ticks_msec() + 30000
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		if CoreActivation.replacing(att):
			CoreActivation.finish_replace_pick(false)   # Esc chooses automatic separation
		await get_tree().process_frame
	var text := _log_from(n)
	assert_array(done).is_equal([true])
	assert_bool(att.is_activated).is_true()
	assert_bool(att.is_shaken).override_failure_message(text).is_true()
	assert_str(text).contains("Runner fails morale").contains("Consolidation: Runner moves automatically (").contains("Runner moves back 1\"")
	assert_str(text).not_contains("moved while Shaken")
	await E2EBoot.settle(get_tree())
	RosterSweep.free_units(_main, [att, foe])


func test_end_during_pullback_keeps_the_charge_and_both_fatigue_flags() -> void:
	SoloHarness.instant(_main, false)
	var att := _unit(1, "First", 1, 0.0, 1, 12)
	var foe := _unit(2, "Wall", 1, 6.0, 1, 12)
	var spare := _unit(1, "Second", 1, 12.0, 1, 12)
	foe.is_activated = true
	# Never acts: with a player unit still open the second charge does not end round 1, so no computer turn can run into free_units.
	var rest := _unit(1, "Rest", 1, -24.0)
	_start_charge(att)
	assert_bool(bool(_place_charge(att, foe).get("ok", false))).is_true()
	_main.seed_tray_rng(5)
	var n: int = _main.battle_log.entries().size()
	var done: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att, foe)
		done.append(true)).call()
	var attempted := false
	# Non-batch dice and pace holds run in real time, independent of headless frame rate.
	var deadline := Time.get_ticks_msec() + 30000
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		if not attempted and CoreActivation.replacing(att):
			attempted = true
			await _main.radial_menu_controller.card_end_activation(att)
			assert_bool(att.is_activated).is_false()
			assert_bool(CoreActivation.session_open(att.unit_id)).is_true()
			if not att.is_activated:
				await _main.radial_menu_controller.card_start_activation(spare)
				assert_bool(CoreActivation.session_open(spare.unit_id)).is_false()
				await preload("res://test/support/arrival_facade.gd").next_round(_main)
				assert_int(_main.opr_army_manager.current_round).is_equal(1)
			CoreActivation.finish_replace_pick(false)
		await get_tree().process_frame
	assert_bool(attempted).override_failure_message("Missing pullback prompt:\n" + _log_from(n)).is_true()
	assert_array(done).is_equal([true])
	assert_bool(CoreActivation.finish_replace_pick(true)).is_false()
	assert_int(_human_charges()).is_equal(1)
	assert_bool(att.is_activated).is_true()
	assert_bool(CoreActivation.session_open(att.unit_id)).is_false()
	assert_bool(att.is_fatigued).is_true()
	assert_bool(foe.is_fatigued).is_true()
	for fighter: GameUnit in [att, foe]:
		assert_bool((fighter.models[0] as ModelInstance).node.has_node("FatiguedMarker")).is_true()
	var text := _log_from(n)
	assert_str(text).not_contains("unknown handle")
	assert_int(text.count("Melee result: ")).is_equal(1)
	if _human_charges() == 1:
		# A fresh attacker engages the same defender from the opposite side.
		SoloHarness.instant(_main, true)
		_start_charge(spare)
		var second := spare.models[0] as ModelInstance
		var wall := foe.models[0] as ModelInstance
		var contact := SoloController.model_base_radius_m(wall) + SoloController.model_base_radius_m(second)
		second.node.global_position.x = wall.node.global_position.x + contact
		assert_bool(bool(CoreActivation.place(_main, spare, 3, {}).get("ok", false))).is_true()
		n = _main.battle_log.entries().size()
		await SoloHarness.human_charge(_main, spare, foe)
		assert_str(_between(_log_from(n), "Second strikes with Blade", "Wall strikes with Blade")).contains("(6+)\n")
	await _runner.simulate_frames(2)
	RosterSweep.free_units(_main, [att, foe, spare, rest])


func test_loading_during_a_pullback_discards_the_old_positions() -> void:
	var att := _unit(1, "Charger", 1, 0.0)
	var replies: Array = []
	(func() -> void:
		replies.append(await CoreActivation.pick_post_melee(_main, att, ["1", "pullback"]))).call()
	assert_bool(CoreActivation.replacing(att)).is_true()
	CoreActivation.reset_all(_main)
	var model := att.models[0] as ModelInstance
	model.node.global_position.x = 2.0 * IN2M
	await _runner.simulate_frames(2)
	assert_array(replies).is_equal([""])
	assert_bool(CoreActivation.finish_replace_pick(true)).is_false()
	assert_float(model.node.global_position.x).is_equal_approx(2.0 * IN2M, 0.0001)
	RosterSweep.free_units(_main, [att])


## R10 lifecycle: refused charge keeps Cancel open; first die closes Cancel; REANIM t[1] paid entry merges cleanly (one paid).
func test_r10_lifecycle_cancel_and_single_merged_paid() -> void:
	# (a) Refused charge (no base contact) rolls nothing and keeps session + Cancel open.
	var att := _unit(1, "Charger", 3, 0.0, 2, 3)
	var foe := _unit(2, "Defender", 3, 6.0, 1, 3)
	_start_charge(att)
	assert_bool(bool(_place_charge(att, foe, 2.5).get("ok", false))).is_true()   # 2.5" short of contact
	var n: int = _main.battle_log.entries().size()
	await SoloHarness.human_charge(_main, att, foe, false)
	var text := _log_from(n)
	assert_bool(att.is_activated).override_failure_message("R10a: refused charge must not activate unit").is_false()
	assert_bool(CoreActivation.session_open(att.unit_id)).override_failure_message("R10a: refused charge must keep session open").is_true()
	assert_bool(CoreActivation.can_cancel(att.unit_id)).override_failure_message("R10a: refused charge must keep Cancel open").is_true()
	assert_bool(text.contains("base contact")).override_failure_message("R10a: refusal must explain base contact:\n" + text).is_true()

	# (b) First die closes Cancel: switch to hotseat so the charge pauses at defender strike_back AFTER charger's attack roll.
	_main.solo_ai_slots = {}
	assert_bool(bool(_place_charge(att, foe, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(1)
	var done: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att, foe, false)
		done.append(true)).call()
	var cancel_mid := true
	var paused := false
	for _i in 1200:
		if not done.is_empty():
			break
		var cards := _prompt_cards()
		if not cards.is_empty():
			paused = true
			cancel_mid = CoreActivation.can_cancel(att.unit_id)
			(cards[0] as PromptCard).resolve(true)
		await get_tree().process_frame
	assert_bool(paused).override_failure_message("R10b: hotseat charge did not pause on strike_back").is_true()
	assert_bool(cancel_mid).override_failure_message("R10b: Cancel must be closed after first charge die").is_false()
	assert_bool(done.is_empty()).is_false()
	RosterSweep.free_units(_main, [att, foe])

	# (c) REANIM t[1] paid entry ({start:true, surprise:false}) + cast recapture merges into ONE paid entry (never two -> order_check OK).
	_main.solo_ai_slots = {2: true}
	CoreActivation.reset_all(_main)
	var ca: Variant = CoreActivation
	if ca.get("human_charges") != null:
		ca.set("human_charges", 0)
	var att_r := _unit(1, "ReanimCharger", 3, 0.0, 2, 1, {"rules": ["Caster(1)"]})
	var foe_r := _unit(2, "DefenderR", 3, 6.0, 1, 1)
	var anchor_r := _unit(1, "AnchorR", 1, -20.0, 1, 1)
	att_r.casts_current = 1
	_start_charge(att_r)
	# Seed a REANIM-style paid entry at t[1] in the open session (open_session may already have seeded the start's paid
	# entry), then cast so human_charge must merge pre_melee/dangerous/beats into that one paid entry (never two).
	var tr_r: Array = CoreActivation._sessions[att_r.unit_id]["transcript"]
	if tr_r.size() > 1 and str((tr_r[1] as Dictionary).get("t", "")) == "paid":
		tr_r[1] = {"t": "paid", "start": true, "surprise": false}
	else:
		tr_r.insert(1, {"t": "paid", "start": true, "surprise": false})
	await SoloHarness.cast(_main, att_r, {"name": "Bolt", "threshold": 1}, [foe_r])
	CoreActivation.note_cast(att_r)   # force recapture path so _merge_paid merges into pre-existing t[1] paid entry
	assert_bool(bool(_place_charge(att_r, foe_r, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(6)
	var n_r: int = _main.battle_log.entries().size()
	await SoloHarness.human_charge(_main, att_r, foe_r, false)
	var text_r := _log_from(n_r)
	assert_int(_human_charges()).override_failure_message("R10c: charge with pre-existing t[1] paid must resolve in core:\n" + text_r).is_equal(1)
	assert_bool(att_r.is_activated).override_failure_message("R10c: unit must activate cleanly (no double-paid order_check refusal):\n" + text_r).is_true()
	assert_int(text_r.count("Melee result: ")).is_equal(1)
	RosterSweep.free_units(_main, [att_r, foe_r, anchor_r])


## R11 MP peer drop mid-choice (FakeNet): remote owner timeout mid-strike-back falls back to automatic + line
## (no hang, digest announced); a re-sent choice request replays the stored answer once without re-prompting.
func test_r11_mp_peer_drop_mid_choice_timeout_and_replay() -> void:
	_main.solo_ai_slots = {}
	_session({GUEST_PEER: 2}, 1)
	SoloHarness.set_owner_timeout(_main, 0.25)
	var att := _unit(1, "Charger", 2, 0.0, 1, 3, {"quality": 2})
	var foe := _unit(2, "Defender", 2, 6.0, 1, 3, {"defense": 6})
	_start_charge(att)
	assert_bool(bool(_place_charge(att, foe, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(8)
	var n: int = _main.battle_log.entries().size()
	var done: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att, foe, false)
		done.append(true)).call()
	var seen_idx := 0
	var dropped_strike_back := false
	for _i in 1200:
		if not done.is_empty():
			break
		while seen_idx < _net.sent.size():
			var pkt: Dictionary = _net.sent[seen_idx]
			seen_idx += 1
			if str(pkt["t"]) != "request_roll":
				continue
			var p: Dictionary = pkt["p"]
			var req := int(p["req"])
			var ask: Dictionary = p.get("ask", {})
			if ask.has("choice"):
				var cid := str((ask["choice"] as Dictionary).get("id", ""))
				if cid.begins_with("strike_back:"):
					dropped_strike_back = true   # peer drops here: never reply -> timeout fallback
					continue
				SoloHarness.owner_roll_result(_main, req, [""])
			else:
				var cnt := int(p.get("count", 1))
				var faces: Array = []
				for _k in cnt:
					faces.append(1 if str(p.get("kind", "")) == "defense" else 6)
				SoloHarness.owner_roll_result(_main, req, faces)
		await get_tree().process_frame
	var text := _log_from(n)
	assert_bool(done.is_empty()).override_failure_message("R11a: charge hung on peer drop mid-choice").is_false()
	assert_bool(dropped_strike_back).override_failure_message("R11a: strike_back choice was never sent to remote owner").is_true()
	assert_int(_human_charges()).is_equal(1)
	assert_int(text.count("no answer to the strike-back choice")).override_failure_message("R11a: timeout fallback line missing:\n" + text).is_equal(1)
	var digests := _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "activation_check")
	assert_int(digests.size()).is_greater_equal(1)
	if not digests.is_empty():
		var touched: Array = CoreActivation.touched_units(_main, att, foe)
		assert_str(str((digests.back()["p"] as Dictionary).get("digest", ""))).is_equal(CoreActivation.digest(touched))

	# (b) Rejoin replay: re-sending a choice request replays the stored answer once, opening no second prompt.
	_net.sent.clear()
	var rq := {"req": 77, "rs": "s", "unit": att.unit_id,
		"ask": {"choice": {"id": "strike_back:%s:%s" % [foe.unit_id, att.unit_id], "options": ["strike", "hold"]}}}
	(func() -> void: await SoloHarness.owner_request_roll(_main, rq, GUEST_PEER)).call()
	var answered := false
	for _i in 200:
		var cards := _prompt_cards()
		if not cards.is_empty():
			answered = true
			(cards[0] as PromptCard).resolve(false)   # "hold"
			break
		await get_tree().process_frame
	assert_bool(answered).override_failure_message("R11b: local strike_back prompt did not open").is_true()
	for _i in 60:
		if not _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result").is_empty():
			break
		await get_tree().process_frame
	var res1 := _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")
	assert_int(res1.size()).is_equal(1)
	assert_array((res1[0]["p"] as Dictionary)["faces"]).is_equal(["hold"])
	# Re-send the same request (peer rejoin resend): stored answer replays immediately with NO second prompt.
	await SoloHarness.owner_request_roll(_main, rq, GUEST_PEER)
	var res2 := _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")
	assert_int(res2.size()).override_failure_message("R11b: stored answer was not replayed").is_equal(2)
	assert_array((res2[1]["p"] as Dictionary)["faces"]).is_equal(["hold"])
	assert_array(_prompt_cards()).override_failure_message("R11b: replay opened a second prompt").is_empty()
	RosterSweep.free_units(_main, [att, foe])


## R8 reverse direction (defender prompted): when a human defender strikes back into a charger carrying
## Retaliate or Deathstrike, the defender IS prompted for `wound_alloc:<charger>:<defender>:melee:{retaliate|deathstrike}`
## and the defender's slot pick lands on the table.
func test_r8_human_defender_prompted_for_charger_retaliate_and_deathstrike() -> void:
	_main.solo_ai_slots = {}
	_session({GUEST_PEER: 2}, 1)
	# (a) Retaliate on Charger -> defender strikes back -> wound_alloc:<att>:<foe>:melee:retaliate asked of defender.
	var att_r := _unit(1, "SpinyCharger", 2, 0.0, 0, 3, {"faction_folder": "goblin_reclaimers", "rules": ["Retaliate(1)"], "defense": 6})
	var foe_r := _unit(2, "HumanDefR", 2, 6.0, 1, 3, {"quality": 2, "defense": 6})
	_start_charge(att_r)
	assert_bool(bool(_place_charge(att_r, foe_r, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(9)
	var done_r: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att_r, foe_r, false)
		done_r.append(true)).call()
	var seen_idx := 0
	var ret_reqs := 0
	for _i in 1200:
		if not done_r.is_empty():
			break
		while seen_idx < _net.sent.size():
			var pkt: Dictionary = _net.sent[seen_idx]
			seen_idx += 1
			if str(pkt["t"]) != "request_roll":
				continue
			var p: Dictionary = pkt["p"]
			var req := int(p["req"])
			var ask: Dictionary = p.get("ask", {})
			if ask.has("choice"):
				var cid := str((ask["choice"] as Dictionary).get("id", ""))
				if cid.begins_with("strike_back:"):
					SoloHarness.owner_roll_result(_main, req, ["strike"])
				elif cid == "wound_alloc:%s:%s:melee:retaliate" % [att_r.unit_id, foe_r.unit_id]:
					ret_reqs += 1
					SoloHarness.owner_roll_result(_main, req, ["slot:1,slot:1"])
				else:
					SoloHarness.owner_roll_result(_main, req, [""])
			else:
				var cnt := int(p.get("count", 1))
				var face := 1 if str(p.get("kind", "")) == "defense" else 6
				var faces: Array = []
				for _k in cnt:
					faces.append(face)
				SoloHarness.owner_roll_result(_main, req, faces)
		await get_tree().process_frame
	assert_bool(done_r.is_empty()).override_failure_message("R8a: retaliate charge did not finish").is_false()
	assert_int(ret_reqs).override_failure_message("R8a: human defender must be asked melee:retaliate once").is_equal(1)
	assert_int(int((foe_r.models[0] as ModelInstance).wounds_current)).override_failure_message("R8a: slot:0 must stay untouched").is_equal(3)
	assert_int(int((foe_r.models[1] as ModelInstance).wounds_current)).override_failure_message("R8a: slot:1 must take picked retaliate wounds").is_less(3)
	RosterSweep.free_units(_main, [att_r, foe_r])

	# (b) Deathstrike on Charger -> defender strikes back killing 1 model -> wound_alloc:<att>:<foe>:melee:deathstrike asked of defender.
	CoreActivation.reset_all(_main)
	_net.sent.clear()
	var att_d := _unit(1, "BombCharger", 2, 0.0, 0, 1, {"faction_folder": "goblin_reclaimers", "rules": ["Deathstrike(1)"], "defense": 6})
	var foe_d := _unit(2, "HumanDefD", 2, 6.0, 1, 3, {"quality": 2, "defense": 6})
	_start_charge(att_d)
	assert_bool(bool(_place_charge(att_d, foe_d, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(10)
	var done_d: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att_d, foe_d, false)
		done_d.append(true)).call()
	seen_idx = 0
	var ds_reqs := 0
	for _i in 1200:
		if not done_d.is_empty():
			break
		while seen_idx < _net.sent.size():
			var pkt: Dictionary = _net.sent[seen_idx]
			seen_idx += 1
			if str(pkt["t"]) != "request_roll":
				continue
			var p: Dictionary = pkt["p"]
			var req := int(p["req"])
			var ask: Dictionary = p.get("ask", {})
			if ask.has("choice"):
				var cid := str((ask["choice"] as Dictionary).get("id", ""))
				if cid.begins_with("strike_back:"):
					SoloHarness.owner_roll_result(_main, req, ["strike"])
				elif cid == "wound_alloc:%s:%s:melee:deathstrike" % [att_d.unit_id, foe_d.unit_id]:
					ds_reqs += 1
					SoloHarness.owner_roll_result(_main, req, ["slot:1,slot:1"])
				else:
					SoloHarness.owner_roll_result(_main, req, [""])
			else:
				var cnt := int(p.get("count", 1))
				var face := 1 if str(p.get("kind", "")) == "defense" else 6
				var faces: Array = []
				for _k in cnt:
					faces.append(face)
				SoloHarness.owner_roll_result(_main, req, faces)
		await get_tree().process_frame
	assert_bool(done_d.is_empty()).override_failure_message("R8b: deathstrike charge did not finish").is_false()
	assert_int(ds_reqs).override_failure_message("R8b: human defender must be asked melee:deathstrike once").is_equal(1)
	assert_int(int((foe_d.models[0] as ModelInstance).wounds_current)).override_failure_message("R8b: slot:0 must stay untouched").is_equal(3)
	assert_int(int((foe_d.models[1] as ModelInstance).wounds_current)).override_failure_message("R8b: slot:1 must take picked deathstrike wounds").is_less(3)
	RosterSweep.free_units(_main, [att_d, foe_d])


## R4b Auto charge post-melee log: when the core places a consolidation or 1" pull-back on an Auto charge,
## it writes one battle-log line per move naming unit, exact distance in inches, and why (Auto charge).
func test_r4_auto_charge_logs_core_placed_consolidation_and_pullback() -> void:
	# (a) Winner consolidation on Auto charge: AutoWinner wipes AutoFragile and consolidates toward AutoFarFoe.
	var att := _unit(1, "AutoWinner", 1, 0.0, 6, 3, {"quality": 2})
	var foe := _unit(2, "AutoFragile", 1, 6.0, 0, 1, {"defense": 6})
	var spare := _unit(2, "AutoFarFoe", 1, 20.0, 0, 1)
	spare.is_activated = true
	(spare.models[0] as ModelInstance).node.global_position.z = 12.0 * IN2M
	var anchor := _unit(1, "AnchorA", 1, -20.0, 1, 1)
	_start_charge(att)
	_main.seed_tray_rng(4)
	var n_a: int = _main.battle_log.entries().size()
	await SoloHarness.auto_verb(_main, att, AiDecision.Action.CHARGE, foe)
	var text_a := _log_from(n_a)
	assert_int(_human_charges()).override_failure_message("R4b-a: Auto consolidation did not run in core:\n" + text_a).is_equal(1)
	assert_float((att.models[0] as ModelInstance).node.global_position.z).override_failure_message("R4b-a: core must move AutoWinner toward AutoFarFoe").is_greater(0.5 * IN2M)
	var cons_re := RegEx.create_from_string("Consolidation: AutoWinner consolidates \\d+\\.\\d\" \\(Auto charge — enemy destroyed")
	assert_int(cons_re.search_all(text_a).size()).override_failure_message("R4b-a: missing Auto charge consolidation log line (unit, distance, why):\n" + text_a).is_equal(1)
	RosterSweep.free_units(_main, [att, foe, spare, anchor])

	# (b) 1" pull-back on Auto charge: both sides survive -> core pulls AutoPuller back 1.0".
	CoreActivation.reset_all(_main)
	var ca: Variant = CoreActivation
	ca.set("human_charges", 0)
	var att_b := _unit(1, "AutoPuller", 1, 0.0, 0, 3, {"quality": 2, "defense": 2})
	var foe_b := _unit(2, "AutoWall", 1, 6.0, 1, 3, {"quality": 2, "defense": 2})
	foe_b.is_activated = true
	var anchor_b := _unit(1, "AnchorB", 1, -20.0, 1, 1)
	_start_charge(att_b)
	_main.seed_tray_rng(5)
	var n_b: int = _main.battle_log.entries().size()
	await SoloHarness.auto_verb(_main, att_b, AiDecision.Action.CHARGE, foe_b)
	var text_b := _log_from(n_b)
	assert_int(_human_charges()).override_failure_message("R4b-b: Auto pull-back did not run in core:\n" + text_b).is_equal(1)
	assert_int(text_b.count("Consolidation: AutoPuller pulls back 1.0\" (Auto charge — charger separates")).override_failure_message(
		"R4b-b: missing Auto charge pull-back log line (unit, distance, why):\n" + text_b).is_equal(1)
	RosterSweep.free_units(_main, [att_b, foe_b, anchor_b])


# ===== The rule cases the deleted table melee pinned, proven on the door (one fight each, tray seed 7) =====

## One Auto charge of `att` at `foe` through the door; the battle log lines it wrote.
func _fight(att: GameUnit, foe: GameUnit) -> String:
	_unit(1, "Anchor", 1, -20.0)   # both sides keep a unit, so no wipe ends the game mid-fight
	_unit(2, "Anchor2", 1, 40.0)
	_start_charge(att)
	assert_bool(bool(_place_charge(att, foe, 0.0).get("ok", false))).is_true()
	_main.seed_tray_rng(7)
	var n: int = _main.battle_log.entries().size()
	await SoloHarness.human_charge(_main, att, foe, true)
	assert_int(_human_charges()).override_failure_message("the charge did not run in the core").is_equal(1)
	return _log_from(n)


## `text` between the first `from` and the first `to` after it ("" when `from` is missing; to the end when `to` is).
func _between(text: String, from: String, to: String) -> String:
	var a := text.find(from)
	if a < 0:
		return ""
	var b := text.find(to, a + from.length())
	return text.substr(a) if b < 0 else text.substr(a, b - a)


func test_r14_impact_hits_take_no_unit_melee_ap_and_the_weapon_strike_does() -> void:
	var att := _unit(1, "Att", 2, 0.0, 3, 1, {"faction_folder": "orc_marauders", "rules": ["Impact(6)", "Piercing Fighter"]})
	var foe := _unit(2, "Def", 2, 6.0, 2, 9, {"faction_folder": "orc_marauders"})
	var text := await _fight(att, foe)
	var impact := _between(text, "Impact(6) rolls 12 dice", "Att strikes with Blade")
	assert_str(impact).override_failure_message("Impact saves must be plain:\n%s" % text).contains("Def saves on 4+\n")
	assert_str(impact).not_contains("Piercing Fighter")
	var strike := _between(text, "Att strikes with Blade", "Def strikes with Blade")
	assert_str(strike).contains("Piercing Fighter: AP(+1) against Def")
	assert_str(strike).contains("Def saves on 5+ (Def 4+, AP 1)")


func test_r15_retaliate_and_deathstrike_hits_take_no_unit_melee_ap() -> void:
	var att := _unit(1, "Att", 1, 0.0, 30, 30, {"faction_folder": "orc_marauders"})
	var foe := _unit(2, "Def", 2, 6.0, 2, 9, {"faction_folder": "blood_prime_brothers", "defense": 6, "rules": ["Retaliate(2)", "Piercing Fighter"]})
	var text := await _fight(att, foe)
	var lash := _between(text, "Retaliate: Def lashes back", "Def strikes with Blade")
	assert_str(lash).override_failure_message("Retaliate hits must be saved plainly:\n%s" % text).contains("Att saves on 4+\n")
	assert_str(lash).not_contains("Piercing Fighter")
	assert_str(_between(text, "Def strikes with Blade", "Melee result")).contains("Att saves on 5+ (Def 4+, AP 1)")


func test_r16_deathstrike_hits_take_no_unit_melee_ap() -> void:
	var att := _unit(1, "Att", 1, 0.0, 30, 30, {"faction_folder": "orc_marauders"})
	var foe := _unit(2, "Def", 2, 6.0, 2, 1, {"faction_folder": "infected_colonies", "defense": 6, "rules": ["Deathstrike(2)", "Piercing Fighter"]})
	var text := await _fight(att, foe)
	var dying := _between(text, "Deathstrike: Def's dying models lash out", "Melee result")
	assert_str(dying).override_failure_message("Deathstrike hits must be saved plainly:\n%s" % text).contains("Att saves on 4+\n")
	assert_str(dying).not_contains("Piercing Fighter")
	assert_str(text).contains("Melee result: Att took 0, Def took")   # a wiped defender is no loser with a morale test


func test_r17_impact_hits_take_neither_bane_nor_the_chargers_unstoppable() -> void:
	var att := _unit(1, "Att", 1, 0.0, 20, 1, {"faction_folder": "orc_marauders", "rules": ["Bane", "Unstoppable", "Impact(30)"]})
	var foe := _unit(2, "Def", 2, 6.0, 2, 30, {"faction_folder": "orc_marauders", "rules": ["Regeneration"]})
	var text := await _fight(att, foe)
	var impact := _between(text, "Impact(30) rolls 30 dice", "Att strikes with Blade")
	assert_str(impact).override_failure_message("Impact wounds must meet Regeneration:\n%s" % text).contains("regeneration dice")
	assert_str(impact).not_contains("Bane:")
	var strike := _between(text, "Att strikes with Blade", "Def strikes with Blade")
	assert_str(strike).contains("Bane: Def re-rolls")
	assert_str(strike).contains("wounds ignore Regeneration — no regeneration roll")


func test_r18_impact_hits_take_no_piercing_mark_grant() -> void:
	var att := _unit(1, "Att", 2, 0.0, 3, 1, {"rules": ["Impact(6)"]})
	var foe := _unit(2, "Def", 2, 6.0, 2, 9)
	SoloHarness.record_spell_mod(_main, foe, "Piercing Fighting Mark", {"grants_rule": "AP(+1) in melee",
		"beneficiary": "attackers", "duration": "once", "scope": "melee", "no_live_grant": true})
	var text := await _fight(att, foe)
	assert_str(_between(text, "Impact(6) rolls 12 dice", "Att strikes with Blade")).override_failure_message(
		"Impact saves must be plain:\n%s" % text).contains("Def saves on 4+\n")
	assert_str(_between(text, "Att strikes with Blade", "Def strikes with Blade")).contains("Def saves on 5+ (Def 4+, AP 1)")


func test_r19_a_deadly_weapon_triggers_retaliate_with_its_multiplied_wounds() -> void:
	var att := _unit(1, "Att", 1, 0.0, 20, 30, {}, {"rules": ["Deadly(3)"]})
	var foe := _unit(2, "Def", 6, 6.0, 2, 3, {"faction_folder": "alien_hives", "rules": ["Retaliate(3)"]})
	var text := await _fight(att, foe)
	assert_str(text).contains("Deadly(3): 6 unsaved ×3, no carry-over → 18 wounds dealt (Blade)")
	assert_str(text).contains("Retaliate: Def lashes back — 54 hits (Def: 18 wounds × 3)")


func test_r20_thrust_works_on_the_charge_and_not_on_the_strike_back() -> void:
	var att := _unit(1, "Att", 2, 0.0, 4, 3, {"quality": 4}, {"rules": ["Thrust"]})
	var foe := _unit(2, "Def", 2, 6.0, 2, 3, {"quality": 4}, {"rules": ["Thrust"]})
	var text := await _fight(att, foe)
	var strike := _between(text, "Att charges Def", "Att strikes with Blade")
	assert_str(strike).override_failure_message("a charging Thrust weapon hits one better:\n%s" % text).contains("hits (3+)")
	assert_str(_between(text, "Att strikes with Blade", "Def strikes with Blade")).contains("Def saves on 5+ (Def 4+, AP 1)")
	var back := _between(text, "Def takes", "Melee result")
	assert_str(back).override_failure_message("the strike back rolls plain quality:\n%s" % text).contains("(4+)\nDef strikes with Blade")
	assert_str(back).contains("Att saves on 4+\n")


func test_r21_a_granted_thrust_works_on_the_charge_and_not_on_the_strike_back() -> void:
	var att := _unit(1, "Att", 2, 0.0, 4, 3, {"quality": 4})
	var foe := _unit(2, "Def", 2, 6.0, 2, 3, {"quality": 4})
	for u: GameUnit in [att, foe]:
		SoloHarness.record_spell_mod(_main, u, "Lance Drill", {"grants_rule": "Thrust", "beneficiary": "", "scope": "melee", "duration": "round"})
	var text := await _fight(att, foe)
	assert_str(_between(text, "Att charges Def", "Att strikes with Blade")).override_failure_message(
		"a granted Thrust hits one better on the charge:\n%s" % text).contains("hits (3+)")
	assert_str(_between(text, "Att strikes with Blade", "Def strikes with Blade")).contains("Def saves on 5+ (Def 4+, AP 1)")
	assert_str(_between(text, "Def takes", "Melee result")).contains("(4+)\nDef strikes with Blade")


func test_r22_versatile_picks_on_its_own_charge_and_never_on_the_strike_back() -> void:
	var att := _unit(1, "Att", 2, 0.0, 2, 3)
	var foe := _unit(2, "Def", 2, 6.0, 2, 3, {"rules": ["Versatile Expert"]})
	var text := await _fight(att, foe)
	assert_str(text).contains("Def strikes with Blade")
	assert_str(text).override_failure_message("a strike back must not pick:\n%s" % text).not_contains(" picks ")
	CoreActivation.reset_all(_main)
	CoreActivation.human_charges = 0
	_main.opr_army_manager.current_round += 1
	var expert := _unit(1, "Experts", 2, 0.0, 2, 3, {"z_step_in": 1.3, "rules": ["Versatile Expert"]})
	for m in expert.models:
		(m as ModelInstance).node.global_position.z += 12.0 * IN2M
	var grunts := _unit(2, "Grunts", 2, 6.0, 2, 3)
	for m in grunts.models:
		(m as ModelInstance).node.global_position.z += 12.0 * IN2M
	_start_charge(expert)
	assert_bool(bool(_place_charge(expert, grunts, 0.0).get("ok", false))).is_true()
	var n: int = _main.battle_log.entries().size()
	await SoloHarness.human_charge(_main, expert, grunts, true)
	assert_str(_log_from(n)).contains("Versatile Expert: Experts picks ")


func test_r23_counter_and_its_counter_attack_alias_strike_first_exactly_once() -> void:
	var att := _unit(1, "Att", 2, 0.0, 2, 3)
	var foe := _unit(2, "Def", 2, 6.0, 2, 3, {"game_system": "aof", "faction_folder": "ratmen", "rules": ["Counter-Attack"]})
	var text := await _fight(att, foe)
	assert_int(text.count("Counter: Def strikes first")).override_failure_message(text).is_equal(1)
	assert_int(text.count("Def strikes with Blade")).override_failure_message("the alias must not strike twice:\n%s" % text).is_equal(1)
	assert_bool(text.find("Def strikes with Blade") < text.find("Att strikes with Blade")).is_true()


func test_r24_a_unit_without_counter_strikes_back_after_the_charger() -> void:
	var att := _unit(1, "Att", 2, 0.0, 2, 3)
	var foe := _unit(2, "Def", 2, 6.0, 2, 3)
	var text := await _fight(att, foe)
	assert_str(text).not_contains("strikes first")
	assert_bool(text.find("Att strikes with Blade") < text.find("Def strikes with Blade")).is_true()


func test_r25_a_shaken_defender_strikes_back_as_fatigued() -> void:
	var att := _unit(1, "Att", 2, 0.0, 2, 3)
	var foe := _unit(2, "Def", 3, 6.0, 2, 3)
	foe.is_shaken = true
	var text := await _fight(att, foe)
	assert_str(text).contains("Shaken: Def strikes back counting as fatigued (6+)")
	assert_str(_between(text, "Shaken: Def strikes back", "Def strikes with Blade")).contains("(6+)\n")


func test_r26_a_limited_assault_weapon_is_spent_by_its_melee() -> void:
	var att := _unit(1, "Att", 1, 0.0, 2, 3, {}, {"name": "Assault Pistol", "range_in": 12, "rules": ["Assault", "Limited"]})
	var foe := _unit(2, "Def", 3, 6.0, 2, 3)
	var text := await _fight(att, foe)
	assert_str(text).contains("Assault: Assault Pistol also strikes in melee")
	assert_int(text.count("Assault Pistol (Limited) is used up in melee")).is_equal(1)


func test_r27_unstoppable_strips_evasive_in_melee_printed_and_granted() -> void:
	var att := _unit(1, "Att", 2, 0.0, 4, 3, {"quality": 4}, {"rules": ["Unstoppable"]})
	var foe := _unit(2, "Def", 2, 6.0, 2, 3, {"rules": ["Evasive"]})
	var text := await _fight(att, foe)
	assert_str(text).contains("Unstoppable: negative to-hit modifiers ignored")
	assert_str(_between(text, "Att charges Def", "Att strikes with Blade")).contains("hits (4+)")


func test_r28_a_plain_strike_pays_evasive_and_a_spell_granted_unstoppable_does_not() -> void:
	var att := _unit(1, "Att", 2, 0.0, 4, 3, {"quality": 4})
	var foe := _unit(2, "Def", 2, 6.0, 2, 3, {"rules": ["Evasive"]})
	SoloHarness.record_spell_mod(_main, att, "Drain Spirit", {"grants_rule": "Unstoppable", "beneficiary": "", "scope": "melee", "duration": "once"})
	var text := await _fight(att, foe)
	assert_str(_between(text, "Att charges Def", "Att strikes with Blade")).override_failure_message(text).contains("hits (4+)")
	assert_str(_between(text, "Att strikes with Blade", "Melee result")).override_failure_message(
		"the control: the plain strike back pays nothing, the charger's Evasive-free roll is the grant:\n%s" % text).contains("(3+)\nDef strikes with Blade")


func test_r29_ravage_rolls_its_pool_once_before_the_strike() -> void:
	var att := _unit(1, "Att", 2, 0.0, 2, 3, {"game_system": "aof", "faction_folder": "beastmen", "rules": ["Ravage(2)"]})
	var foe := _unit(2, "Def", 3, 6.0, 2, 3)
	var text := await _fight(att, foe)
	assert_int(text.count("Ravage(2): Att rolls 4 dice")).override_failure_message(text).is_equal(1)


func test_r29b_regenerative_strength_rolls_its_tokens_once_and_stamps_the_round() -> void:
	var att := _unit(1, "Att", 1, 0.0, 1, 3, {"faction_folder": "alien_hives", "rules": ["Regenerative Strength"], "ledger": {"growth_regenerative_strength": 3}})
	var foe := _unit(2, "Def", 6, 6.0, 1, 3)
	var text := await _fight(att, foe)
	assert_int(text.count("Regenerative Strength: Att rolls 3 dice")).override_failure_message(text).is_equal(1)
	assert_int(int(att.unit_properties.get("regenerative_strength_round", -1))).override_failure_message(
		"the once-per-round stamp must come back onto the unit").is_equal(1)


func test_r30_parry_cuts_strike_hits_and_no_impact_hit() -> void:
	var att := _unit(1, "Att", 2, 0.0, 6, 3, {"rules": ["Impact(3)"]})
	var foe := _unit(2, "Def", 3, 6.0, 2, 9, {"rules": ["Parry(1)"]})
	var text := await _fight(att, foe)
	assert_str(_between(text, "Impact(3) rolls 6 dice", "Att strikes with Blade")).not_contains("Parry")
	assert_int(text.count("Parry: Def rolls 3 dice")).override_failure_message(text).is_equal(1)


func test_r32_the_survivor_that_cannot_move_still_logs_its_consolidation() -> void:
	var att := _unit(1, "Att", 1, 0.0, 20, 1, {"rules": ["Impact(30)"]})
	var foe := _unit(2, "Def", 2, 6.0, 2, 30)
	var text := await _fight(att, foe)
	assert_str(text).contains("Att destroyed")
	assert_int(text.count("onsolidat")).override_failure_message("every applied rule logs:\n%s" % text).is_greater_equal(1)
	assert_str(text).override_failure_message("a wiped charger takes no morale test:\n%s" % text).not_contains("Att passes morale")


func test_r33_a_spell_defense_buff_is_named_on_the_melee_save() -> void:
	var att := _unit(1, "Att", 2, 0.0, 4, 3)
	var foe := _unit(2, "Def", 2, 6.0, 2, 3)
	SoloHarness.record_spell_mod(_main, foe, "Warding Chant", {"kind": "buff", "modifier": {"def_mod": 1}, "duration": "round"})
	var text := await _fight(att, foe)
	var save := _between(text, "Att strikes with Blade", "Def strikes with Blade")
	assert_str(save).override_failure_message("the buff must be named on the save:\n%s" % text).contains("Warding Chant")
	assert_str(save).contains("saves on 3+")


## Moved from the source scan of the table's two consolidation lines: both door lines (the pull-back and the survivor's
## consolidation) name the step outside the rules citation in parentheses.
func test_r34_every_consolidation_line_names_it_outside_the_citation() -> void:
	var text := await _fight(_unit(1, "Att", 2, 0.0, 2, 3), _unit(2, "Def", 2, 6.0, 2, 3))
	CoreActivation.reset_all(_main)
	CoreActivation.human_charges = 0
	_main.opr_army_manager.current_round += 1
	var killer := _unit(1, "Killer", 1, 0.0, 20, 30, {}, {"rules": ["Deadly(3)"]})
	var prey := _unit(2, "Prey", 2, 6.0, 2, 1)
	for u: GameUnit in [killer, prey]:
		for m in u.models:
			(m as ModelInstance).node.global_position.z += 12.0 * IN2M
	_start_charge(killer)
	assert_bool(bool(_place_charge(killer, prey, 0.0).get("ok", false))).is_true()
	var n: int = _main.battle_log.entries().size()
	await SoloHarness.human_charge(_main, killer, prey, true)
	text += _log_from(n)
	var cite := RegEx.create_from_string("\\([^()]*\\)")
	var checked := 0
	for line in text.split("\n"):
		if not line.contains("3.6") or not line.to_lower().contains("consolidat") and not line.contains("pulls back"):
			continue
		checked += 1
		assert_bool(cite.sub(line, "", true).to_lower().contains("consolidat")).override_failure_message(
			"this line names the consolidation only inside the citation: '%s'" % line).is_true()
	assert_int(checked).override_failure_message("no consolidation line with a citation:\n%s" % text).is_greater_equal(2)



## Two Impact(2) Lancers with a joined Impact(3) hero charge: the Impact line of the player's charge at `epoch`.
func _hero_impact_line(epoch: int) -> String:
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var att := _unit(1, "Lancers", 2, 0.0, 1, 1, {"rules": ["Impact(2)"]})
	var hero := _unit(1, "Captain", 1, 0.0, 1, 3, {"rules": ["Hero", "Impact(3)"]})
	(hero.models[0] as ModelInstance).node.global_position.z = -1.3 * IN2M
	hero.unit_properties["attached_to"] = att
	att.unit_properties["attached_heroes"] = [hero]
	var foe := _unit(2, "Def", 3, 6.0, 1, 9)
	var text := await _fight(att, foe)
	AiActRecorder.rules_epoch = epoch0   # statics leak across gdUnit tests: restore
	for line in text.split("\n"):
		if line.contains("Impact(") and line.contains(" rolls "):
			return line
	return "no Impact line in:\n" + text


## R35 (rules 3.6 Impact + Hero, rules epoch 116): Impact is rolled per model that carries it and a joined hero is a
## model of the unit, so the player's charge rolls the hero's own Impact dice with the unit's: 2 x 2 + 3 = 7.
func test_r35_a_joined_heros_own_impact_dice_are_rolled_with_the_units() -> void:
	assert_str(await _hero_impact_line(116)).contains("Impact(2) rolls 7 dice")


## R35 old leg: a game recorded before rules epoch 116 replays with the unit's own models only, 2 x 2 = 4 dice.
func test_r35_before_epoch_116_only_the_units_own_models_roll_impact() -> void:
	assert_str(await _hero_impact_line(115)).contains("Impact(2) rolls 4 dice")


## Use the seeded blade rolls so Def cannot fail morale and lose the step under test.
func _interactive_after_melee() -> void:
	_main.battle_log.entry_added.connect(func(entry) -> void:
		if entry.text.begins_with("Melee result:"):
			SoloHarness.instant(_main, false))


## Either charger can leave a human defender choosing who takes a wound before the post-melee step.
func _answer_charge_prompts(result: Array, def: GameUnit) -> void:
	for _i in 2400:
		if not result.is_empty():
			break
		if CoreActivation.replacing(def):
			CoreActivation.finish_replace_pick(false)
		if SoloHarness.wound_prompt_unit(_main) == def:  # Def can fail its 2+ save
			SoloHarness.wound_pick(_main, def, -1)  # auto-allocate the rest
		for card in _prompt_cards():
			(card as PromptCard).resolve(true)
		await get_tree().process_frame


## M4a fixture: Att (1 model, Tough 9) charges Def (2 models, Tough 9, Hit & Run Fighter); nobody can die, so the charged
## unit is alive for its step. Returns [battle log of the charge, Def].
func _charge_a_hit_and_run_unit(def_rules: Array = ["Hit & Run Fighter"]) -> Array:
	var att := _unit(1, "Att", 1, 0.0, 1, 9)
	var def := _unit(2, "Def", 2, 6.0, 1, 9, {"faction_folder": "orc_marauders", "rules": def_rules, "defense": 2})
	CoreActivation.held_defender_steps = 0
	var out: Array = []
	(func() -> void: out.append(await _fight(att, def))).call()
	await _answer_charge_prompts(out, def)
	assert_bool(out.is_empty()).override_failure_message("the charge did not finish").is_false()
	return [str(out[0]) if not out.is_empty() else "", def]


## M4a (rules epoch 117): the charged AI unit's once-per-round Hit & Run step is the core's - one line in the table's
## words, the models land from the core's delta, the round stamp is on the unit, nothing is counted as held.
func test_m4a_a_charged_ai_hit_and_run_unit_steps_out_of_the_melee() -> void:
	var got := await _charge_a_hit_and_run_unit()
	var text := str(got[0])
	var def := got[1] as GameUnit
	assert_int(text.count("Hit & Run Fighter: Def steps up to 3\" out of the melee")).override_failure_message(
		"exactly one step line:\n%s" % text).is_equal(1)
	assert_int(int(def.unit_properties.get("hit_and_run_round", -1))).override_failure_message(
		"the step stamps its round on the unit").is_equal(_main.opr_army_manager.current_round)
	var gap: float = CoreActivation.melee_gap_in(def, _main.opr_army_manager.game_units.values().filter(
		func(u: GameUnit) -> bool: return u.get_name() == "Att")[0])
	assert_float(gap).override_failure_message("the step moves the unit out of the melee (gap %.2f\")" % gap).is_greater(1.5)
	assert_int(CoreActivation.held_defender_steps).override_failure_message("a step is not a hold").is_equal(0)


## M4a: a player's own charged unit is the player's to move - the core takes no step, keeps the round's use open and
## says so once; that is the normal rule, not a hold.
func test_m4a_a_players_charged_hit_and_run_unit_is_the_players_to_move() -> void:
	_main.solo_ai_slots = {}   # hotseat: seat 2 is a player's
	_interactive_after_melee()
	var got := await _charge_a_hit_and_run_unit()
	var text := str(got[0])
	assert_int(text.count("Hit & Run Fighter: Def stays put")).override_failure_message(
		"exactly one line:\n%s" % text).is_equal(1)
	assert_str(text).not_contains("steps up to 3\" out of the melee")
	assert_int(int((got[1] as GameUnit).unit_properties.get("hit_and_run_round", -1))).override_failure_message(
		"the round's use stays open for the drag").is_not_equal(_main.opr_army_manager.current_round)
	assert_int(CoreActivation.held_defender_steps).override_failure_message("the player's own move is not a hold").is_equal(0)


## M4a: a refusal is said and counted - a unit whose joined hero does not carry the rule stays put (UX-19).
func test_m4a_a_refused_step_is_said_once_and_counted() -> void:
	var att := _unit(1, "Att", 1, 0.0, 1, 9)
	var def := _unit(2, "Def", 2, 6.0, 1, 9, {"faction_folder": "orc_marauders", "rules": ["Hit & Run Fighter"]})
	var hero := _unit(2, "Boss", 1, 6.0, 1, 9, {"faction_folder": "orc_marauders", "rules": ["Hero"]})
	(hero.models[0] as ModelInstance).node.global_position.z = -1.3 * IN2M
	hero.unit_properties["attached_to"] = def
	def.unit_properties["attached_heroes"] = [hero]
	CoreActivation.held_defender_steps = 0
	var text := await _fight(att, def)
	assert_int(text.count("Hit & Run: Def stays put - not every model in the unit has the rule")).override_failure_message(
		"exactly one refusal line:\n%s" % text).is_equal(1)
	assert_int(CoreActivation.held_defender_steps).override_failure_message("a refusal counts once").is_equal(1)


## M4a: the step is every charge's - an AI charger's target steps too (both seats AI), and an AI charging a player's
## unit leaves the step to its player.
func test_m4a_an_ai_charge_gives_the_charged_unit_its_step_too() -> void:
	_interactive_after_melee()
	for both_ai: bool in [true, false]:
		SoloHarness.instant(_main, true)
		_main.solo_ai_slots = {1: true, 2: true} if both_ai else {1: true}
		var att := _unit(1, "Att", 1, 0.0, 1, 9)
		var def := _unit(2, "Def", 2, 1.2, 1, 9, {"faction_folder": "orc_marauders", "rules": ["Hit & Run Fighter"], "defense": 2})
		_main.seed_tray_rng(7)
		var n: int = _main.battle_log.entries().size()
		var took: Array = []
		(func() -> void: took.append(await SoloHarness.ai_charge(_main, att, {"target": def}))).call()
		await _answer_charge_prompts(took, def)
		var text := _log_from(n)
		assert_array(took).override_failure_message("both seats AI = %s: the charge did not finish:\n%s" % [both_ai, text]).is_equal([true])
		assert_int(text.count("Hit & Run Fighter: Def steps up to 3\" out of the melee")).override_failure_message(
			"both seats AI = %s:\n%s" % [both_ai, text]).is_equal(1 if both_ai else 0)
		assert_int(text.count("Hit & Run Fighter: Def stays put")).override_failure_message(
			"both seats AI = %s:\n%s" % [both_ai, text]).is_equal(0 if both_ai else 1)
		RosterSweep.free_units(_main, [att, def])
		CoreActivation.reset_all(_main)


## M4a, the banner form (the stock orc lists): a joined hero's Hit & Run Fighter Aura grants the rule to its unit and
## itself, so every model carries it and the charged unit steps like one that has the rule by name.
func test_m4a_a_unit_under_a_hit_and_run_aura_steps_too() -> void:
	var att := _unit(1, "Att", 1, 0.0, 1, 9)
	var def := _unit(2, "Def", 2, 6.0, 1, 9, {"faction_folder": "orc_marauders"})
	var hero := _unit(2, "Boss", 1, 6.0, 1, 9, {"faction_folder": "orc_marauders", "rules": ["Hero", "Hit & Run Fighter Aura"]})
	(hero.models[0] as ModelInstance).node.global_position.z = -1.3 * IN2M
	hero.unit_properties["attached_to"] = def
	def.unit_properties["attached_heroes"] = [hero]
	CoreActivation.held_defender_steps = 0
	var text := await _fight(att, def)
	assert_int(text.count("Def steps up to 3\" out of the melee")).override_failure_message(
		"the aura-granted rule must reach the charged unit's step:\n%s" % text).is_equal(1)
	assert_int(int(def.unit_properties.get("hit_and_run_round", -1))).is_equal(_main.opr_army_manager.current_round)
	assert_int(CoreActivation.held_defender_steps).is_equal(0)


const STRIKER := {"game_system": "aof", "faction_folder": "dark_elves", "rules": ["Harassing", "Retreating Strike(6)"]}


## The wounds the one Retreating Strike line in `text` says it dealt (-1 when there is not exactly one such line).
func _strike_wounds(text: String, on: String) -> int:
	var re := RegEx.create_from_string("strikes while retreating — \\d+ dice → (\\d+) wounds? on %s " % on)
	var hits := re.search_all(text)
	return int((hits[0] as RegExMatch).get_string(1)) if hits.size() == 1 else -1


## A Retreating Strike's wounds reach the TABLE (the door lands wounds only from the core's landings) - the acting
## unit's own strike after its Hit & Run step (an AI charger: the core takes its step): the struck one-model unit shows
## exactly the wounds the strike line says.
func test_m4a_the_chargers_own_retreating_strike_marks_its_wounds_on_the_table() -> void:
	_main.solo_ai_slots = {1: true, 2: true}
	var att := _unit(1, "Att", 3, 0.0, 0, 9, STRIKER)
	CoreActivation.stamp_splits = 0
	var def := _unit(2, "Def", 1, 1.2, 1, 30, {"game_system": "aof", "faction_folder": "dark_elves"})
	_main.seed_tray_rng(7)  # unseeded, the 18-dice 6+ strike can roll 0 wounds
	var n: int = _main.battle_log.entries().size()
	var took: Array = []
	(func() -> void: took.append(await SoloHarness.ai_charge(_main, att, {"target": def}))).call()
	for _i in 2400:
		if not took.is_empty():
			break
		await get_tree().process_frame
	var text := _log_from(n)
	assert_array(took).override_failure_message("the charge did not finish:\n%s" % text).is_equal([true])
	var w := _strike_wounds(text, "Def")
	assert_int(w).override_failure_message("fixture: one strike line with wounds:\n%s" % text).is_greater(0)
	var m := def.models[0] as ModelInstance
	assert_int(m.wounds_max - m.wounds_current).override_failure_message(
		"the table shows the strike's %d wounds on the struck model:\n%s" % [w, text]).is_equal(w)
	# The core is the first writer of the strike's round stamp on a charge it resolved: no split is counted (the counter
	# and the "differs" push_error are one statement pair in `_land_stamps`).
	assert_int(CoreActivation.stamp_splits).override_failure_message("the strike's stamp is not a core/table split").is_equal(0)


## The rules epoch from which the charger's mandatory pullback separates by 1" (the core's
## `EPOCH_146_POST_MELEE_SEPARATION`, acts.rs; GF/AoF 3.6.1 p.1 "chargers must move back and separate by 1"").
const POST_MELEE_SEPARATION_EPOCH := 146
## Retreating Strike's reach in inches (army book: "ends its move within 3\" of enemy units"; the core's
## `RETREATING_STRIKE_REACH_IN`).
const RETREATING_STRIKE_REACH_IN := 3.0


## The charged unit's Retreating Strike fixture at `epoch`: a one-model Tough(30) charger and a three-model striker that
## steps after the melee. Returns [battle log of the charge, the charger, the striker].
func _charged_unit_strike(epoch: int) -> Array:
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var att := _unit(1, "Att", 1, 0.0, 1, 30, {"game_system": "aof", "faction_folder": "dark_elves"})
	var def := _unit(2, "Def", 3, 6.0, 0, 9, STRIKER)
	CoreActivation.stamp_splits = 0
	var text := await _fight(att, def)
	AiActRecorder.rules_epoch = epoch0   # statics leak across gdUnit tests: restore
	return [text, att, def]


## ... and the charged unit's strike after its step (M4a): the struck one-model charger shows exactly the wounds the
## strike line says. Pinned below the separation epoch, where the charger's pullback leaves the stepped striker in reach.
func test_m4a_the_charged_units_retreating_strike_marks_its_wounds_on_the_table() -> void:
	var got := await _charged_unit_strike(POST_MELEE_SEPARATION_EPOCH - 1)
	var text := str(got[0])
	var att := got[1] as GameUnit
	var w := _strike_wounds(text, "Att")
	assert_int(w).override_failure_message("fixture: one strike line with wounds:\n%s" % text).is_greater(0)
	var m := att.models[0] as ModelInstance
	assert_int(m.wounds_max - m.wounds_current).override_failure_message(
		"the table shows the strike's %d wounds on the struck model:\n%s" % [w, text]).is_equal(w)
	# The core is the first writer of the strike's round stamp on a charge it resolved: no split is counted (the counter
	# and the "differs" push_error are one statement pair in `_land_stamps`).
	assert_int(CoreActivation.stamp_splits).override_failure_message("the strike's stamp is not a core/table split").is_equal(0)


## From the separation epoch the charger first pulls back to 1" and the striker then steps up to 3" away: its move ends
## beyond 3" of every enemy, so the book's condition fails and no strike is rolled - and no wound reaches the table.
func test_m4a_from_the_separation_epoch_the_charged_unit_strikes_nothing_when_its_step_ends_beyond_3_inches() -> void:
	var got := await _charged_unit_strike(POST_MELEE_SEPARATION_EPOCH)
	var text := str(got[0])
	var att := got[1] as GameUnit
	var def := got[2] as GameUnit
	assert_str(text).override_failure_message("fixture: the charger pulls back:\n%s" % text).contains("Consolidation: Att pulls back")
	var gap := CoreActivation.own_base_gap_in(def, att)
	assert_float(gap).override_failure_message("fixture: the striker's step ends beyond 3\":\n%s" % text).is_greater(RETREATING_STRIKE_REACH_IN)
	assert_str(text).override_failure_message("no strike beyond its reach:\n%s" % text).not_contains("strikes while retreating")
	var m := att.models[0] as ModelInstance
	assert_int(m.wounds_max - m.wounds_current).override_failure_message("no strike, no wound:\n%s" % text).is_equal(0)


func test_defenders_are_in_place_when_the_first_dice_roll() -> void:
	await _check_pile_in(false)


func test_counter_strikes_from_the_piled_in_positions() -> void:
	await _check_pile_in(true)


func _check_pile_in(counter: bool) -> void:
	var att := _unit(1, "Att", 1, 0.0, 5, 12)
	var foe := _unit(2, "Def", 4, 6.0, 1, 1, {"rules": ["Counter"] if counter else []})
	var rear: ModelInstance = foe.models[2]
	var start := rear.node.global_position
	var at_roll: Array[Vector3] = []
	var first := {}
	var watch := func() -> void:
		if first.is_empty():
			for m: ModelInstance in foe.get_alive_models():
				first[m] = m.node.global_position
		if rear.is_alive:
			at_roll.append(rear.node.global_position)
	_main.dice_roller_control.roll_started.connect(watch)
	var text := await _fight(att, foe)
	_main.dice_roller_control.roll_started.disconnect(watch)
	assert_int(text.count("pile in up to")).override_failure_message(text).is_equal(1)
	assert_int(text.count("Counter: Def strikes first")).override_failure_message(text).is_equal(int(counter))
	assert_array(at_roll).is_not_empty()
	if at_roll.is_empty():
		return
	var moved := start.distance_to(at_roll[0]) / IN2M
	assert_float(moved).override_failure_message(text).is_greater(0.1)
	assert_float(moved).is_less_equal(3.001)
	for pos in at_roll:
		assert_float(pos.distance_to(at_roll[0])).is_less(0.000001)
	assert_str(text).contains("Att strikes with Blade at Def — %d hits" % (3 if counter else 4))
	assert_str(text).contains("Def strikes with Blade at Att — %d hits" % (3 if counter else 2))
	assert_int(foe.get_alive_models().size()).override_failure_message(text).is_equal(2)
	for survivor: ModelInstance in foe.get_alive_models():
		assert_float(survivor.node.global_position.distance_to(first[survivor])).is_less(0.000001)


func test_charged_step_dead_charger_harassing() -> void:
	await _player_retreat("hotseat", false, false, "Harassing", true)


func test_charged_step_dead_charger_ready_strike() -> void:
	await _player_retreat("hotseat", false, false, "", true)


func test_charged_step_hotseat_escape() -> void:
	await _player_retreat("hotseat", false, true, "Hit & Run")


func test_charged_step_against_computer() -> void:
	await _player_retreat("solo", false, false, "Enhanced Harassing")


func test_charged_step_online() -> void:
	await _player_retreat("online", false, false, "Hit & Run")


func test_charged_step_online_no_answer() -> void:
	await _player_retreat("online", false, true, "Enhanced Harassing")


func test_player_retreat_hotseat() -> void:
	await _player_retreat("hotseat")


func test_player_retreat_solo() -> void:
	await _player_retreat("solo")


func test_player_retreat_online() -> void:
	await _player_retreat("online")


func test_player_retreat_owner_picks_farther_enemy() -> void:
	await _player_retreat("online", true)


func test_player_retreat_declined_step_restores_position() -> void:
	await _player_retreat("hotseat", false, true)


func _drag_back(def: GameUnit, inches: float) -> void:
	var model := (def.models[0] as ModelInstance).node
	var cam := _main.get_viewport().get_camera_3d()
	var om: Object = _main.object_manager
	var origin := model.global_position
	if _net != null:
		_net.my_slot = 2
	om.call("select_objects", [model])
	om.call("_start_dragging", cam.unproject_position(origin))
	om.call("_update_drag", cam.unproject_position(origin + Vector3.RIGHT * inches * IN2M))
	om.call("_stop_dragging")
	if _net != null:
		_net.my_slot = 1


func _answer_retreat(req: int, ask: Dictionary, def: GameUnit) -> void:
	var reply := await SoloHarness.choice_local(_main, def, str(ask.id), ask.options, ask.get("ctx", {}))   # as the owner's machine gets it
	SoloHarness.owner_roll_result(_main, req, [reply])


func _answer_retreat_requests(seen: int, owner: GameUnit, remote: Array, drop_step := false) -> int:
	while _net != null and seen < _net.sent.size():
		var pkt: Dictionary = _net.sent[seen]
		seen += 1
		if pkt.t != "request_roll":
			continue
		var p: Dictionary = pkt.p
		var choice: Dictionary = p.get("ask", {}).get("choice", {})
		if str(choice.get("id", "")).begins_with("post_melee:"):
			remote.append(str(choice.id).get_slice(":", 2) if str(choice.id).count(":") > 1 else "move")
			if drop_step and str(choice.id).ends_with(":step"):
				continue
			_answer_retreat(int(p.req), choice, owner)
		elif not choice.is_empty():
			SoloHarness.owner_roll_result(_main, int(p.req), ["hold"])
		else:
			if str(p.get("kind", "")) == "ravage":
				remote.append("dice")
			var faces: Array = []
			faces.resize(int(p.count))
			faces.fill(6)
			SoloHarness.owner_roll_result(_main, int(p.req), faces)
	return seen


func _player_retreat(mode: String, pick_other := false, decline := false, rule := "", kill_charger := false) -> void:
	_interactive_after_melee()
	_main.solo_ai_slots = {1: true} if mode == "solo" else {}
	if mode == "online":
		_session({GUEST_PEER: 2})
	var dropped := mode == "online" and decline
	if dropped:
		SoloHarness.set_owner_timeout(_main, 0.25)
	var side := {"game_system": "aofs", "faction_folder": "dark_elves"}
	if not rule.is_empty():
		side = {"game_system": "gf", "faction_folder": "custodian_brothers" if rule == "Hit & Run" else "dark_elf_raiders"}
	if kill_charger:
		_unit(1, "Anchor", 1, -18.0, 0, 9, side)
	var att := _unit(1, "Att", 1, 0.0, 1, 1 if kill_charger else 30, side)
	var rules: Array = STRIKER.rules if rule.is_empty() else [rule]
	if rule == "Enhanced Harassing":
		rules.append("Harassing")
	var def := _unit(2, "Def", 1, 1.2 if mode == "solo" else 6.0, 8 if kill_charger else 0, 9, side.merged({"rules": rules, "defense": 2}))
	var model := def.models[0] as ModelInstance
	var charger := att.models[0] as ModelInstance
	var start := model.node.global_position
	var other: GameUnit
	if pick_other:
		other = _unit(1, "Other", 1, 7.0, 0, 30, {"game_system": "aofs", "faction_folder": "dark_elves"})
		(other.models[0] as ModelInstance).node.global_position.z += 3.8 * IN2M
	if mode != "solo":
		_start_charge(att)
		assert_bool(bool(_place_charge(att, def).get("ok", false))).is_true()
	_main.seed_tray_rng(7)
	var n: int = _main.battle_log.entries().size()
	var done: Array = []
	(func() -> void:
		if mode == "solo":
			done.append(await SoloHarness.ai_charge(_main, att, {"target": def}))
		else:
			await SoloHarness.human_charge(_main, att, def, false)
			done.append(true)).call()
	var seen := 0
	var asked := 0
	var remote: Array = []
	var picked := 0
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		if not done.is_empty():
			break
		seen = _answer_retreat_requests(seen, def, remote, dropped)
		for card in _prompt_cards():
			var take := kill_charger
			if pick_other:
				for row in (card as PromptCard).rows.get_children():
					if row is CheckBox and row.get_meta("target_id", "") == other.unit_id:
						row.button_pressed = true
						take = true
						picked += 1
			(card as PromptCard).resolve(take)
		if CoreActivation.replacing(def):
			asked += 1
			# Let the game consolidate after a wipe, then drag from that landing for Harassing.
			var step := asked == (2 if kill_charger else 1)
			if step:
				if kill_charger:
					start = model.node.global_position
				_drag_back(def, 5.0 if rule == "Enhanced Harassing" else 1.0)
			CoreActivation.finish_replace_pick(step and not decline)
		elif CoreActivation.replacing(att):
			CoreActivation.finish_replace_pick(false)
		await get_tree().process_frame
	# The drop animates height for 0.2 s, which may outlast a seeded fight.
	if model.node.has_meta("drop_tween"):
		var drop := model.node.get_meta("drop_tween") as Tween
		if drop != null and drop.is_running():
			await drop.finished
	await _runner.simulate_frames(3)
	var text := _log_from(n)
	if kill_charger:
		assert_array(done).is_equal([true])
		assert_array(att.get_alive_models()).override_failure_message(text).is_empty()
		assert_int(asked).override_failure_message(text).is_equal(2)
		assert_float((model.node.global_position.x - start.x) / IN2M).is_between(0.98, 1.02)
		assert_int(text.count("Harassing: Def steps up to")).is_equal(1)
		assert_int(int(def.unit_properties.get("hit_and_run_round", -1))).is_equal(1)
		return
	var gap := (model.node.global_position.distance_to(charger.node.global_position) - SoloController.model_base_radius_m(model) - SoloController.model_base_radius_m(charger)) / IN2M
	assert_array(done).is_equal([true])
	assert_int(asked).override_failure_message(text).is_equal(0 if dropped else 1)
	if not rule.is_empty():
		assert_array(remote).is_equal(["step"] if mode == "online" else [])
		assert_str(text).not_contains("its player moves it").not_contains("Retreating Strike")
		assert_bool(int(def.unit_properties.get("hit_and_run_round", -1)) == 1).is_equal(not decline)
		if decline:
			assert_float(model.node.global_position.distance_to(start)).is_less(0.00001)
			assert_str(text).contains(rule + ": Def stays put")
		else:
			var expected := 6.0 if rule == "Enhanced Harassing" else 2.0
			assert_float(gap).is_between(expected - 0.02, expected + 0.02)
			assert_int(text.count(rule + ": Def steps up to")).is_equal(1)
		return
	if decline:
		assert_float(model.node.global_position.distance_to(start)).is_less(0.00001)
		assert_str(text).contains("Retreating Strike: Def stays put").not_contains("strikes while retreating")
		assert_int(int(def.unit_properties.get("retreating_strike_round", -1))).is_not_equal(1)
		return
	assert_float(gap).is_between(1.98, 2.02)
	assert_int(text.count("Harassing: Def steps up to 3\"")).is_equal(1)
	assert_int(picked).is_equal(1 if pick_other else 0)
	if mode == "online":
		assert_array(remote).is_equal(["step", "target", "dice"] if pick_other else ["step", "dice"])
		var markers := _net.sent.filter(func(frame: Dictionary) -> bool:
			return frame.t == "rpc" and frame.p.m == "sync_unit_property" and frame.p.a == [def.unit_id, "retreating_strike_round", 1, 1])
		assert_int(markers.size()).override_failure_message("Send the spent Retreating Strike to the peer once").is_equal(1)
	var struck := (other.models[0] as ModelInstance) if pick_other else charger
	var w := _strike_wounds(text, "Other" if pick_other else "Att")
	assert_int(w).override_failure_message(mode + " strike missing: " + text).is_greater_equal(0)
	assert_int(struck.wounds_max - struck.wounds_current).is_equal(w)
	if mode == "online":
		assert_int(w).is_equal(6)
	if pick_other:
		assert_int(charger.wounds_current).is_equal(charger.wounds_max)
	assert_int(int(def.unit_properties.get("retreating_strike_round", -1))).is_equal(1)


func _own_retreating_strike(destroyed: bool, mode: String) -> void:
	_main.solo_ai_slots = {2: true} if mode in ["solo", "auto"] else {}
	var side := {"game_system": "aofs", "faction_folder": "dark_elves"}
	var att := _unit(1, "Att", 1, 0.0, 12 if destroyed else 1, 9,
		side.merged({"rules": ["Retreating Strike(6)"], "quality": 2}), {"rules": ["AP(4)"]})
	var foe := _unit(2, "Def", 1, 6.0, 0, 1 if destroyed else 30, side.merged({"defense": 6}))
	var other := _unit(2, "Other", 1, 4.0, 0, 30, side)
	var mark := other.models[0] as ModelInstance
	mark.node.global_position.z += (5.0 if destroyed else 3.8) * IN2M
	_unit(1, "Anchor", 1, -18.0, 0, 9, side)
	if mode == "online":
		var near := _unit(2, "Near", 1, 7.0, 0, 30, side)
		(near.models[0] as ModelInstance).node.global_position.z += 3.4 * IN2M
		near.is_activated = true
	foe.is_activated = true
	other.is_activated = true
	if mode == "online":
		# The host receives the guest's placement without a local movement session.
		_session({GUEST_PEER: 1}, 2)
		var unit := att.models[0] as ModelInstance
		var target := foe.models[0] as ModelInstance
		unit.node.global_position.x = target.node.global_position.x - SoloController.model_base_radius_m(unit) - SoloController.model_base_radius_m(target)
	else:
		_start_charge(att)
		if mode != "auto":
			assert_bool(bool(_place_charge(att, foe).get("ok", false))).is_true()
	# Seed the blade roll, then let the owner handle movement and targeting.
	_main.seed_tray_rng(7)
	_main.battle_log.entry_added.connect(func(entry) -> void:
		if entry.text.begins_with("Melee result:"):
			SoloHarness.instant(_main, false))
	var n: int = _main.battle_log.entries().size()
	var done: Array = []
	(func() -> void:
		if mode == "auto":
			await SoloHarness.auto_verb(_main, att, AiDecision.Action.CHARGE, foe)
		else:
			await SoloHarness.human_charge(_main, att, foe, false)
		done.append(true)).call()
	var seen := 0
	var remote: Array = []
	var moves := 0
	var picks := 0
	var deadline := Time.get_ticks_msec() + 30000
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		seen = _answer_retreat_requests(seen, att, remote)
		if CoreActivation.replacing(att):
			moves += 1
			if moves == 1:
				(att.models[0] as ModelInstance).node.global_position += (Vector3.BACK * 2.0 if destroyed else Vector3.LEFT) * IN2M
			CoreActivation.finish_replace_pick(moves == 1)
		for card in _prompt_cards():
			var take := false
			for row in (card as PromptCard).rows.get_children():
				if row is CheckBox and row.get_meta("target_id", "") == other.unit_id:
					row.button_pressed = true
					take = true
					picks += 1
			(card as PromptCard).resolve(take)
		await get_tree().process_frame
	await _runner.simulate_frames(3)
	var text := _log_from(n)
	assert_array(done).is_equal([true])
	assert_int(moves).is_equal(0 if mode == "auto" else 1)
	assert_bool(text.contains("Def destroyed")).is_equal(destroyed)
	var pullback := "pulls back 1.0\"" if mode == "auto" else "moves back 1\""
	assert_str(text).contains("consolidates up to" if destroyed else pullback).not_contains("free roll")
	assert_int(picks).override_failure_message(text).is_equal(0 if mode == "hotseat" else 1)
	var wounds := _strike_wounds(text, "Other")
	# A miss still has to name the chosen enemy. Other rolls demonstrate actual damage.
	assert_int(wounds).override_failure_message(text).is_greater_equal(0)
	if not destroyed:
		assert_int((foe.models[0] as ModelInstance).wounds_current).override_failure_message(text).is_equal(29)
	if mode == "online":
		assert_array(remote).is_equal(["move", "target", "dice"])
		assert_int(wounds).is_equal(6)
	assert_int(mark.wounds_max - mark.wounds_current).is_equal(wounds)
	assert_int(text.count("strikes while retreating")).is_equal(1)
	assert_int(int(att.unit_properties.get("retreating_strike_round", -1))).is_equal(1)


func test_player_retreating_strike_picks_the_farther_enemy_after_pullback() -> void:
	await _own_retreating_strike(false, "solo")


func test_player_retreating_strike_auto_charge_still_picks_a_target() -> void:
	await _own_retreating_strike(false, "auto")


func test_player_retreating_strike_reaches_another_enemy_after_consolidation() -> void:
	await _own_retreating_strike(true, "hotseat")


func test_player_retreating_strike_online_charger_picks_after_consolidation() -> void:
	await _own_retreating_strike(true, "online")


## The host resolves the guest's charge: the guest's machine is asked for the step after the move back; no answer = the unit stays.
func test_charger_step_online_is_asked_of_its_owner(answered: bool, test_parameters := [[true], [false]]) -> void:
	_interactive_after_melee()
	_main.solo_ai_slots = {}
	var side := {"game_system": "gf", "faction_folder": "custodian_brothers"}
	var att := _unit(1, "Att", 1, 0.0, 1, 30, side.merged({"rules": ["Hit & Run"]}))
	var foe := _unit(2, "Def", 1, 6.0, 0, 30, side)
	_unit(1, "Anchor", 1, -18.0, 0, 9, side)
	foe.is_activated = true
	_session({GUEST_PEER: 1}, 2)
	var piece := (att.models[0] as ModelInstance).node
	piece.global_position.x = (foe.models[0] as ModelInstance).node.global_position.x \
		- SoloController.model_base_radius_m(att.models[0]) - SoloController.model_base_radius_m(foe.models[0])
	var contact := piece.global_position.x
	_main.seed_tray_rng(7)
	var n: int = _main.battle_log.entries().size()
	var done: Array = []
	(func() -> void:
		await SoloHarness.human_charge(_main, att, foe, false)
		done.append(true)).call()
	var seen := 0
	var remote: Array = []
	var deadline := Time.get_ticks_msec() + 30000
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		if not answered and remote == ["move"]:
			SoloHarness.set_owner_timeout(_main, 0.25)
		seen = _answer_retreat_requests(seen, att, remote, not answered)
		if CoreActivation.replacing(att):
			if remote == ["move", "step"]:
				piece.global_position += Vector3.LEFT * 2.0 * IN2M
			CoreActivation.finish_replace_pick(remote == ["move", "step"])
		await get_tree().process_frame
	await _runner.simulate_frames(3)
	var text := _log_from(n)
	assert_array(done).override_failure_message(text).is_equal([true])
	assert_array(remote).override_failure_message(text).is_equal(["move", "step"])
	assert_float((contact - piece.global_position.x) / IN2M).override_failure_message(text).is_equal_approx(3.0 if answered else 1.0, 0.05)
	assert_int(text.count("Hit & Run: Att steps up to 3\"")).override_failure_message(text).is_equal(1 if answered else 0)
	assert_bool(int(att.unit_properties.get("hit_and_run_round", -1)) == 1).is_equal(answered)
