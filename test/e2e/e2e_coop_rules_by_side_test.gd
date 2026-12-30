extends GdUnitTestSuite
## E2E proof for co-op rules by side (C6: BattleSim, CoreActivation, SoloController):
## - Hostile probes (Breath Attack, Push, Mind Control, _engine_enemy) target AI seat 3, never partner P2.
## - Skirmish Blast spill probes, cast wound probes, and core blast_split include nearby partner P2.
## - Friendly spells, Spell Conduit, and caster boost/accumulator auras reach partner P2; hostile spells exclude P2.
## - AI enemy proximity (nearest_human_unit) and objective control (_units_controlling) count both P1 and P2.
## - Owner-retained invariants: Second Wind ledger reads real owner slots into core sides, core human_seats maps
##   to side [1] (never marking AI side 2 as human), and P1/P2 heroes sharing a selection_id do not collide.
## - Non-co-op 2-seat control stays unchanged.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RulesFacade := preload("res://test/support/coop_rules_facade.gd")
const INCH := 0.0254
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}


class FakeNet extends "res://scripts/network_manager.gd":
	var my_slot := 1
	var my_peer := 1
	var active := true
	var human_slots: Array[int] = [1, 2]
	var sent: Array = []

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func slot_has_human_peer(slot: int) -> bool:
		return human_slots.has(slot)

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
	_fake.peer_to_slot = {1: 1, 42: 2}
	_fake.player_names = {1: "Host", 42: "Guest"}
	_fake.army_manager = _main.opr_army_manager
	_main.network_manager = _fake
	_main.radial_menu_controller.network_manager = _fake
	_main.object_manager._network_manager = _fake
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	RulesFacade.set_game_finished(_main, false)
	_main.solo_ai_slots = {3: true}
	_main.solo_coop_table = true
	SoloHarness.start(_main, [3], 1)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	AiActRecorder.rules_epoch = 199


func after_test() -> void:
	if is_instance_valid(_main):
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_net
		_main.object_manager._network_manager = _real_net
	AiActRecorder.rules_epoch = _epoch_before
	SoloController.mission_reset("end", {})
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _make(pid: int, uname: String, x_in: float, z_in: float, rules: Array = [],
		sys := "gff", faction := "saurian_starhost", models := 1, tough := 1,
		weapon: Dictionary = {}) -> GameUnit:
	var u := ParityTable._make_unit(_main, {
		"player": pid, "name": uname, "models": models, "tough": tough,
		"quality": 4, "defense": 4, "x_in": x_in, "z_step_in": 1.2,
		"game_system": sys, "faction_folder": faction, "rules": rules,
	}, weapon)
	for k in u.models.size():
		var m := u.models[k] as ModelInstance
		m.node.global_position = Vector3(x_in * INCH, 0.0, (z_in + k * 1.5) * INCH)
		m.node.set_meta("model_instance", m)
		m.node.set_meta("model_index", k)
	return u


func test_breath_attack_push_and_mind_control_target_ai_never_partner() -> void:
	_main.seed_tray_rng(5)
	var breather := _make(1, "Breather", 0.0, 0.0, ["Breath Attack"], "gff", "saurian_starhost", 1, 1, RIFLE)
	var psyker := _make(1, "Psyker", 0.0, 2.0, ["Mind Control"], "gff", "jackals", 1, 1, RIFLE)
	var p2 := _make(2, "P2 Partner", 3.0, 0.0, [], "gff", "battle_brothers", 1, 1, RIFLE)
	var p3 := _make(3, "P3 Enemy", 4.0, 0.0, [], "gff", "battle_brothers", 1, 1, RIFLE)

	assert_bool(RulesFacade.engine_enemy(_main, breather, p2)).override_failure_message(
		"partner P2 must never be an engine enemy of P1 in co-op").is_false()
	assert_bool(RulesFacade.engine_enemy(_main, breather, p3)).is_true()

	var surp := CoreActivation.surprise_alloc_probes(_main, breather, [])
	assert_bool(surp.has("wound_alloc:%s:%s:breath" % [breather.unit_id, p2.unit_id])).override_failure_message(
		"Breath/surprise alloc probes must exclude partner P2").is_false()

	var mc_probes := CoreActivation.mind_control_probes(_main, psyker, [{"t": "intent"}])
	assert_bool(mc_probes.has("mind_control:%s:%s" % [psyker.unit_id, p2.unit_id])).override_failure_message(
		"Mind Control probes must not target partner P2").is_false()
	assert_bool(mc_probes.has("mind_control:%s:%s" % [psyker.unit_id, p3.unit_id])).is_true()

	var push_probes := RulesFacade.push_probes(_main, breather)
	assert_bool(push_probes.has("push:%s:%s" % [breather.unit_id, p2.unit_id])).override_failure_message(
		"Push probes must not target partner P2").is_false()
	assert_bool(push_probes.has("push:%s:%s" % [breather.unit_id, p3.unit_id])).is_true()

	var opened: bool = await E2EBoot.start_activation(_main, breather)
	assert_bool(opened).is_true()
	await RulesFacade.finish_activation_via_radial(_main, breather)
	await E2EBoot.settle(get_tree(), 8)
	assert_int(p2.get_alive_count()).override_failure_message(
		"P1's Breath Attack must not harm partner P2").is_equal(1)


func test_skirmish_blast_and_cast_blast_spread_to_nearby_partner() -> void:
	var gun := {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Blast(3)"]}
	var shooter := _make(3, "P3 Gunner", 0.0, 0.0, [], "aofs", "robot_legions", 1, 1, gun)
	shooter.unit_properties["quality"] = 2
	shooter.unit_properties["defense"] = 6
	var squad := _make(1, "P1 Squad", 12.0, 0.0, [], "aofs", "robot_legions", 2, 1)
	squad.unit_properties["quality"] = 2
	squad.unit_properties["defense"] = 6
	var mates := _make(2, "P2 Mates", 12.0, 4.0, [], "aofs", "robot_legions", 2, 1)
	mates.unit_properties["quality"] = 2
	mates.unit_properties["defense"] = 6

	var spill_probes := RulesFacade.blast_spill_probes(_main, shooter, squad)
	assert_bool(spill_probes.has("wound_alloc:%s:%s:blast:0" % [shooter.unit_id, mates.unit_id])).override_failure_message(
		"Skirmish Blast spill probes must include nearby partner unit").is_true()

	var cast_probes := CoreActivation.cast_wound_probes(_main, [{"t": "cast", "seq": 0, "caster": shooter.unit_id, "targets": [squad.unit_id]}])
	assert_bool(cast_probes.has("wound_alloc:%s:%s:cast:0" % [shooter.unit_id, mates.unit_id])).override_failure_message(
		"Skirmish cast Blast probes must include nearby partner unit").is_true()

	var transcript := [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": squad.unit_id},
		{"t": "faces", "faces": [6]}]
	var pending := CoreActivation.pending_choices(_main, shooter, transcript)
	var has_split := pending.any(func(c: Variant) -> bool: return str(c).begins_with("blast_split:"))
	assert_bool(has_split).override_failure_message(
		"Skirmish Blast(3) on P1 with P2 within 3\" must offer Blast spill onto P2").is_true()


func test_friendly_spell_conduit_and_boost_reach_partner_while_hostile_excludes_partner() -> void:
	var caster := _make(1, "P1 Caster", 0.0, 0.0, ["Caster(2)"], "aof", "dwarves")
	caster.casts_current = 2
	var ally := _make(2, "P2 Ally", 6.0, 0.0, ["Caster(2)", "Spell Conduit"], "aof", "dwarves")
	ally.casts_current = 2
	var foe := _make(3, "P3 Foe", 10.0, 0.0, [], "aof", "dwarves")

	var buff_spell := {"name": "Shield Wall", "threshold": 1, "range_in": 12, "needs_los": false, "target": {"side": "friendly", "count": 1}}
	var zap_spell := {"name": "Bolt", "threshold": 1, "range_in": 12, "needs_los": false, "target": {"side": "enemy", "count": 1}}

	var buff_cands: Array = _main.solo_controller.spell_candidates(caster, buff_spell, 1, 3)
	assert_bool(buff_cands.has(ally)).override_failure_message(
		"friendly buff spell must include partner P2 unit").is_true()
	assert_bool(buff_cands.has(foe)).is_false()

	var zap_cands: Array = _main.solo_controller.spell_candidates(caster, zap_spell, 1, 3)
	assert_bool(zap_cands.has(foe)).is_true()
	assert_bool(zap_cands.has(ally)).override_failure_message(
		"hostile spell must exclude partner P2 unit").is_false()

	var cond: Dictionary = _main.solo_controller.caster_conduit(caster)
	assert_object(cond.get("unit")).override_failure_message(
		"partner P2 Spell Conduit must be usable by P1 caster").is_same(ally)

	var boosters := RulesFacade.aura_casters(_main.solo_controller, 1, caster, caster)
	assert_bool(boosters.any(func(e: Dictionary) -> bool: return e.get("unit") == ally)).override_failure_message(
		"P1's own boost pool must never include partner P2's caster tokens unasked").is_false()


func _choice_frames() -> Array:
	var out: Array = []
	for f in _fake.sent:
		if f is Array and str(f[0]) == "request_roll" and f[1] is Dictionary:
			var p: Dictionary = f[1]
			if p.get("ask", {}) is Dictionary and (p["ask"] as Dictionary).has("choice"):
				out.append({"to": int(f[2]), "p": p})
	return out


func _boost_card() -> PromptCard:
	for n in _main.get_children():
		if n is InterferenceDialog and not n.is_queued_for_deletion():
			for c in n.get_children():
				if c is PromptCard and (c as PromptCard).title == "Boost your cast?":
					return c
	return null


func _log_since(start: int) -> String:
	var t := ""
	for e in _main.battle_log.entries().slice(start):
		t += str((e as Dictionary)["text"]) + "\n"
	return t


func test_ai_shooting_fires_at_p2_when_p1_is_out_of_range(timeout := 120000) -> void:
	_fake.active = false
	_main.seed_tray_rng(7)
	var heavy_rifle := {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []}
	var p3 := _make(3, "P3 Gunner", 0.0, 0.0, [], "gf", "robot_legions", 1, 1, heavy_rifle)
	p3.unit_properties["quality"] = 2
	var p1 := _make(1, "P1 OutOfRange", 40.0, 0.0, [], "gf", "robot_legions", 3, 1, RIFLE)
	p1.unit_properties["defense"] = 6
	var p2 := _make(2, "P2 InRange", 12.0, 0.0, [], "gf", "robot_legions", 5, 1, RIFLE)
	p2.unit_properties["defense"] = 6
	var since: int = _main.battle_log.entries().size()
	var report := {"unit": p3, "moved": false, "action": AiDecision.Action.HOLD}
	_main._solo_core_ai_h = CoreActivation.capture(_main)
	await _main._run_ai_shooting(report)
	if _main._solo_core_ai_h != 0:
		_main.solo_controller._core_node_ready().release(_main._solo_core_ai_h)
		_main._solo_core_ai_h = 0
	var text := _log_since(since)
	assert_bool(bool(report.get("volley_fired", false))).override_failure_message(
		"AI seat 3 must fire at in-range partner P2 when P1 is out of range:\n%s" % text).is_true()
	assert_int(p2.get_alive_count()).override_failure_message(
		"partner P2 should take casualties from AI seat 3's volley:\n%s" % text).is_less(5)
	assert_int(p1.get_alive_count()).is_equal(3)


func test_ai_cast_asks_only_p2_once_and_declining_leaves_tokens_untouched(timeout := 120000) -> void:
	_main.seed_tray_rng(11)
	var p1 := _make(1, "P1 Grunt", 10.0, 0.0, [], "aof", "dwarves", 1, 1)
	var p2 := _make(2, "P2 Seer", 10.0, 4.0, ["Caster(2)"], "aof", "dwarves", 1, 1)
	p2.casts_current = 2
	var ai := _make(3, "P3 Mystic", 0.0, 0.0, ["Caster(2)"], "aof", "dwarves", 1, 1, RIFLE)
	ai.casts_current = 2
	var h := CoreActivation.capture(_main)
	ai.spend_caster_points(1)
	var spell := {"name": "Rune of Spite", "threshold": 1, "range_in": 18, "needs_los": false,
		"target": {"side": "enemy", "count": 1}, "effect": {"kind": "hits", "hits": 2}}
	var cast := {"caster": ai, "caster_unit": ai, "spell": spell, "name": "Rune of Spite",
		"targets": [p1], "boost": 0, "interference": 0, "base_target": 4, "threshold": 1,
		"boost_sources": [], "interference_sources": [], "pools": [], "interference_open": true}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast]}
	var since: int = _main.battle_log.entries().size()
	var out := {}
	(func() -> void:
		out.merge(await SoloHarness.ai_cast_slot(_main, ai, report, h))).call()
	var answered := {}
	var waited := 0.0
	while not out.has("r") and waited < 20.0:
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			if not answered.has(int(p["req"])):
				answered[int(p["req"])] = true
				SoloHarness.owner_roll_result(_main, int(p["req"]), ["0"])
		await get_tree().create_timer(0.05).timeout
		waited += 0.05
	var text := _log_since(since)
	assert_bool(out.has("r")).override_failure_message(
		"AI cast did not finish within 20s:\n%s" % text).is_true()
	assert_bool(bool(out.get("r", false))).override_failure_message(
		"AI cast did not resolve through core:\n%s" % text).is_true()
	var asked := _choice_frames()
	var ids: Array = asked.map(func(f: Dictionary) -> String: return str(((f["p"] as Dictionary)["ask"]["choice"] as Dictionary)["id"]))
	assert_array(ids).override_failure_message(
		"only P2 holds a caster, so P2 must be asked exactly once (never twice or for P1): %s" % str(ids)) \
		.is_equal(["interference:0:%s:2" % ai.unit_id])
	assert_int(p2.casts_current).override_failure_message(
		"declining interference must leave P2's tokens untouched").is_equal(2)
	assert_bool(text.contains("no caster of P1")).override_failure_message(
		"P1 has no caster tokens, so P1 must not log 'no caster of P1':\n%s" % text).is_false()


func test_p1_cast_boost_and_price_never_offer_or_spend_p2_tokens(timeout := 120000) -> void:
	_main.seed_tray_rng(13)
	var p1 := _make(1, "P1 Seer", 0.0, 0.0, ["Caster(1)"], "aof", "dwarves", 1, 1)
	p1.casts_current = 1
	var p2_caster := _make(2, "P2 Ally", 4.0, 0.0, ["Caster(2)"], "aof", "dwarves", 1, 1)
	p2_caster.casts_current = 2
	var p2_battery := _make(2, "P2 Battery", 4.0, 2.0, ["Spell Accumulator"], "aof", "dwarves", 1, 1)
	p2_battery.casts_current = 2
	var p3 := _make(3, "P3 Foe", 10.0, 0.0, [], "aof", "dwarves", 1, 1)

	# Mandatory price: P1 holds 1 token and must NOT draw from partner P2's Spell Accumulator for a threshold-2 spell.
	var price2: Array = CoreActivation.cast_payers(_main.solo_controller, p1, [2]).get(2, [])
	assert_array(price2).override_failure_message(
		"P1's mandatory spell price must not draw from partner P2's Spell Accumulator: %s" % str(price2)).is_empty()

	# Boost: P1 casts a threshold-1 spell with 0 own spare tokens; P2 has spare tokens nearby -> no boost card for P1,
	# and when P2 declines their own partner-boost prompt, P2's tokens stay untouched.
	var boost_opened := false
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [p3])
		done[0] = true).call()
	var answered := {}
	for _i in 300:
		if done[0]:
			break
		var card := _boost_card()
		if card != null:
			boost_opened = true
			card.resolve(0)
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			if not answered.has(int(p["req"])):
				answered[int(p["req"])] = true
				SoloHarness.owner_roll_result(_main, int(p["req"]), ["0"])
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("P1's cast did not resolve").is_true()
	assert_bool(boost_opened).override_failure_message(
		"P1 must not be offered a boost card when only partner P2 has spare tokens").is_false()
	assert_int(p2_caster.casts_current).is_equal(2)
	assert_int(p2_battery.casts_current).is_equal(2)


func test_delayed_action_and_crossed_plain_see_partner_p2() -> void:
	var p1 := _make(1, "P1 Done", 24.0, 0.0, [], "gff", "battle_brothers", 1, 1, RIFLE)
	p1.is_activated = true
	var p2 := _make(2, "P2 Threat", 10.0, 0.0, [], "gff", "battle_brothers", 1, 1, RIFLE)
	p2.is_activated = false
	var p3 := _make(3, "P3 Waiter", 0.0, 0.0, ["Delayed Action"], "gff", "battle_brothers", 1, 1, RIFLE)
	var p3_other := _make(3, "P3 Done", 0.0, 4.0, [], "gff", "battle_brothers", 1, 1, RIFLE)
	p3_other.is_activated = true
	# Only P2 is unactivated (1 human left vs 1 AI left: no surplus yet), add a second P2 unactivated unit -> 2 vs 1 surplus!
	var p2b := _make(2, "P2 Threat B", 12.0, 2.0, [], "gff", "battle_brothers", 1, 1, RIFLE)
	p2b.is_activated = false
	var da: Dictionary = _main.solo_controller.delayed_action_pass_choice()
	assert_int(int(da.get("opponent_left", 0))).override_failure_message(
		"Delayed Action must count partner P2's unactivated units (2), got %s" % str(da)).is_equal(2)
	assert_object(da.get("unit")).override_failure_message(
		"AI Delayed Action should see partner P2 threat and pass: %s" % str(da)).is_same(p3)

	# crossed_plain: an AI flight chord crossing a non-plain P2 unit (missing statline) must return false.
	var p2_exotic := _make(2, "P2 Exotic", 5.0, 0.0, [], "gff", "battle_brothers", 1, 1)
	p2_exotic.unit_properties["quality"] = 0
	var chords := [[Vector3(0.0, 0.0, 0.0), Vector3(10.0 * INCH, 0.0, 0.0)]]
	assert_bool(CoreActivation.crossed_plain(_main, p3, chords)).override_failure_message(
		"crossed_plain must check partner P2 units along AI flight chords (%s)" % p2_exotic.unit_id).is_false()


func test_ai_proximity_objective_count_and_owner_retained_second_wind_ledger() -> void:
	var p1 := _make(1, "P1 Far", 24.0, 0.0, [], "gff", "battle_brothers", 1, 1, RIFLE)
	var p2 := _make(2, "P2 Near", 6.0, 0.0, [], "gff", "battle_brothers", 1, 1, RIFLE)
	var p3 := _make(3, "P3 AI", 0.0, 0.0, [], "gff", "battle_brothers", 1, 1, RIFLE)

	var nearest: GameUnit = _main.solo_controller.nearest_human_unit(p3)
	assert_object(nearest).override_failure_message(
		"AI seat 3 must see closer partner P2 as nearest enemy, not only P1").is_same(p2)

	# Place both P1 and P2 within 3" of origin: human side holds 2 controlling units.
	(p1.models[0] as ModelInstance).node.global_position = Vector3(1.0 * INCH, 0.0, 0.0)
	(p2.models[0] as ModelInstance).node.global_position = Vector3(-1.0 * INCH, 0.0, 0.0)
	assert_int(RulesFacade.units_controlling(_main.solo_controller, Vector3.ZERO, 1)).override_failure_message(
		"human-side objective count must sum P1 and P2 units").is_equal(2)

	# Second Wind ledger maps owner slots into core sides without reading P2's uses as AI side 2.
	_main.opr_army_manager.rule_state["second_wind_round_uses"] = {"1:1": 1, "1:2": 0, "1:3": 2}
	var st: Dictionary = _main.solo_controller.capture_board()
	assert_int(int(st["units"][p1.unit_id]["player"])).is_equal(1)
	assert_int(int(st["units"][p2.unit_id]["player"])).is_equal(1)
	assert_int(int(st["units"][p3.unit_id]["player"])).override_failure_message(
		"co-op capture must map AI seat 3 to core side 2").is_equal(2)
	var plain := BattleSim.state_to_plain(st)
	RulesFacade.stamp_step_ledger(st, plain, _main.solo_controller)
	assert_int(int(plain["second_wind"]["by_player"].get(3, -1))).override_failure_message(
		"AI seat 3 Second Wind uses must stay keyed under owner slot 3 (2), not overwritten by P2 (0)").is_equal(2)
	assert_int(int(plain["second_wind"]["by_player"].get(2, -1))).is_equal(0)
	assert_int(int(plain["second_wind"]["by_player"].get(1, -1))).is_equal(1)
	assert_array(RulesFacade.human_sides(_main)).override_failure_message(
		"core human_seats in co-op must map to side [1] only, never AI side 2").is_equal([1])
	assert_array(CoreActivation.human_seats(_main)).contains_exactly_in_any_order([1, 2])


func test_non_coop_two_seat_control_keeps_p1_and_p2_as_enemies() -> void:
	_main.solo_coop_table = false
	_main.solo_ai_slots = {2: true}
	SoloHarness.start(_main, [2], 1)
	var p1 := _make(1, "P1", 0.0, 0.0, ["Mind Control"], "gff", "jackals", 1, 1, RIFLE)
	var p2 := _make(2, "P2", 4.0, 0.0, [], "gff", "battle_brothers", 1, 1, RIFLE)
	assert_bool(RulesFacade.engine_enemy(_main, p1, p2)).is_true()
	var mc := CoreActivation.mind_control_probes(_main, p1, [{"t": "intent"}])
	assert_bool(mc.has("mind_control:%s:%s" % [p1.unit_id, p2.unit_id])).is_true()


func _run_planned_cast_and_answer(ai: GameUnit, answer: String) -> Dictionary:
	var h := CoreActivation.capture(_main)
	var casts := RulesFacade.plan_casts(_main.solo_controller, ai)
	assert_array(casts).override_failure_message("real planner produced no cast for %s" % ai.get_name()).is_not_empty()
	if casts.is_empty():
		_main.solo_controller._core_node_ready().release(h)
		return {"casts": [], "out": {}, "asked": [], "log": ""}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": casts}
	var since: int = _main.battle_log.entries().size()
	var out := {}
	(func() -> void:
		out.merge(await SoloHarness.ai_cast_slot(_main, ai, report, h))).call()
	var answered := {}
	var waited := 0.0
	while not out.has("r") and waited < 20.0:
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			if not answered.has(int(p["req"])):
				answered[int(p["req"])] = true
				SoloHarness.owner_roll_result(_main, int(p["req"]), [answer])
		await get_tree().create_timer(0.05).timeout
		waited += 0.05
	var text := _log_since(since)
	assert_bool(out.has("r")).override_failure_message("planned cast did not finish within 20s:\n%s" % text).is_true()
	return {"casts": casts, "out": out, "asked": _choice_frames(), "log": text}


func test_real_planner_asks_p2_once_when_p1_has_no_caster_in_reach(timeout := 120000) -> void:
	_main.seed_tray_rng(17)
	var _p1 := _make(1, "P1 Grunt", 10.0, 0.0, [], "aof", "dwarves", 1, 1)
	var p2 := _make(2, "P2 Seer", 10.0, 4.0, ["Caster(2)"], "aof", "dwarves", 1, 1)
	p2.casts_current = 2
	var ai := _make(3, "P3 Mystic", 0.0, 0.0, ["Caster(2)"], "aof", "dwarves", 1, 1, RIFLE)
	ai.casts_current = 2
	var res := await _run_planned_cast_and_answer(ai, "0")
	var asked: Array = res["asked"]
	var ids: Array = asked.map(func(f: Dictionary) -> String: return str(((f["p"] as Dictionary)["ask"]["choice"] as Dictionary)["id"]))
	assert_array(ids).override_failure_message(
		"real planner with P1 lacking casters and P2 in reach must ask P2 once: %s\n%s" % [str(ids), str(res["log"])]) \
		.is_equal(["interference:0:%s:2" % ai.unit_id])
	if not asked.is_empty():
		assert_int(int(asked[0]["to"])).is_equal(42)
	assert_int(p2.casts_current).is_equal(2)


func test_real_planner_asks_p2_when_only_p2_has_units_left(timeout := 120000) -> void:
	_main.seed_tray_rng(19)
	var p2 := _make(2, "P2 Lone Seer", 10.0, 0.0, ["Caster(2)"], "aof", "dwarves", 1, 1)
	p2.casts_current = 2
	var ai := _make(3, "P3 Mystic", 0.0, 0.0, ["Caster(2)"], "aof", "dwarves", 1, 1, RIFLE)
	ai.casts_current = 2
	var res := await _run_planned_cast_and_answer(ai, "0")
	var asked: Array = res["asked"]
	var ids: Array = asked.map(func(f: Dictionary) -> String: return str(((f["p"] as Dictionary)["ask"]["choice"] as Dictionary)["id"]))
	assert_array(ids).override_failure_message(
		"when only P2 has units left, real planner must still ask P2 once: %s\n%s" % [str(ids), str(res["log"])]) \
		.is_equal(["interference:0:%s:2" % ai.unit_id])
	if not asked.is_empty():
		assert_int(int(asked[0]["to"])).is_equal(42)
	assert_int(p2.casts_current).is_equal(2)


func test_token_drain_interference_cap_matches_between_core_and_table(timeout := 120000) -> void:
	# Pick a seed whose cast die fails (< 5+) so only the 1 spent interference token changes balances.
	var fail_seed := 1
	var rng := RandomNumberGenerator.new()
	for s in range(1, 200):
		rng.seed = s
		if rng.randi_range(1, 6) < 4:
			fail_seed = s
			break
	_main.seed_tray_rng(fail_seed)
	var _p1 := _make(1, "P1 Far", 40.0, 0.0, [], "gf", "blessed_sisters", 1, 1)
	# 14" / 16": inside 18" aura & Burn the Heretic (18"), outside Eternal Flame (12"), so the real planner always picks Burn the Heretic.
	var p2_target := _make(2, "P2 Target", 14.0, 0.0, ["Caster(1)"], "gf", "change_disciples", 1, 1)
	p2_target.casts_current = 1
	var p2_free := _make(2, "P2 Free", 16.0, 0.0, ["Caster(1)"], "gf", "change_disciples", 1, 1)
	p2_free.casts_current = 1
	var ai := _make(3, "P3 Sister", 0.0, 0.0, ["Caster(1)"], "gf", "blessed_sisters", 1, 1, RIFLE)
	ai.casts_current = 1
	var res := await _run_planned_cast_and_answer(ai, "1")
	var casts: Array = res["casts"]
	var text := str(res["log"])
	assert_int(casts.size()).override_failure_message("real planner produced wrong cast count:\n%s" % text).is_equal(1)
	if not casts.is_empty():
		assert_str(str((casts[0] as Dictionary).get("name", ""))).override_failure_message(
			"real planner must choose Burn the Heretic, got %s" % str(casts[0])).is_equal("Burn the Heretic")
		assert_array((casts[0] as Dictionary).get("targets", [])).contains([p2_target])
	assert_bool(bool((res["out"] as Dictionary).get("r", false))).override_failure_message(
		"Burn the Heretic cast failed to resolve:\n%s" % text).is_true()
	assert_int(p2_target.casts_current).override_failure_message(
		"target's 1 at-risk token must NOT be spent as interference by table or core:\n%s" % text).is_equal(1)
	assert_int(p2_free.casts_current).override_failure_message(
		"second caster's 1 free token must be spent by both core and table:\n%s" % text).is_equal(0)
